# config-integrity.d/hooks.sh — the settings `hook` leg of config-integrity.sh, and the hosts this check
# does not cover (Codex: `hosts.codex: not_covered`). Sourced by config-integrity.sh (listed by name
# there, never globbed); needs sources.sh and plugins.sh (`_ci_bad`, `_ci_settings_bad`). Defines
# functions only and runs nothing at source time. The leg contract is config-integrity.sh's header
# §LEGS; the sources it reads are its §SURFACE TABLE rows. It reads settings files and hashes the
# scripts they name: it never runs a hook and never runs `codex`.
#
# Bash 3.2 / BSD-safe: no namerefs, mapfile, associative arrays or GNU-only flags.

# ci_hook_jq_defs — the jq definitions of the hook leg.
#   hooksbad   the shape test of a settings `hooks` key (true = that source reads malformed)
#   body       the hashed command text (`command_sha256`): a command hook's `command` string as is
#              (shell form), or the compact JSON array `[command, args…]` (exec form, `args` set); any
#              other handler type, its compact JSON with keys sorted and `timeout` left out (the
#              timeout is never identity)
#   scriptword the file a command hook names: the first word, or for an interpreter (bash sh zsh dash
#              ksh python python3 node ruby perl) its first non-flag argument. Words split as a shell
#              would on blanks and quotes (never eval'd); `${CLAUDE_PROJECT_DIR}` / `$CLAUDE_PROJECT_DIR`
#              read as the project root and a leading `~/` as HOME
ci_hook_jq_defs() {
  printf '%s' '
def hooksbad: (.doc | has("hooks")) and ((.doc.hooks | type) != "object"
  or ([.doc.hooks[] | type != "array"
       or ([.[] | type != "object" or ((.matcher // "") | type) != "string" or ((.hooks // []) | type) != "array"
            or ([(.hooks // [])[] | type != "object" or ((.type // "command") | type) != "string"
                 or ((.type // "command") == "command"
                     and ((.command | type) != "string" or ((.args // []) | type) != "array"
                          or ([(.args // [])[] | type != "string"] | any)))] | any)] | any)] | any));
def body: if (.type // "command") == "command"
  then (if (.args | type) == "array" then ([.command] + .args | tojson) else .command end)
  else (del(.timeout) | to_entries | sort_by(.key) | from_entries | tojson) end;
def words: [scan("(?:\"[^\"]*\"|\u0027[^\u0027]*\u0027|[^\\s\"\u0027])+")
            | gsub("\"(?<a>[^\"]*)\"|\u0027(?<b>[^\u0027]*)\u0027"; "\(.a // .b // "")")];
def expand($root; $home): (if $root != "" then gsub("\\$\\{CLAUDE_PROJECT_DIR(:-[^}]*)?\\}|\\$CLAUDE_PROJECT_DIR"; $root) else . end)
  | if startswith("~/") and $home != "" then $home + .[1:] else . end;
def scriptword: (if (.args | type) == "array" then [.command] + .args else (.command | words) end) as $w
  | ($w[0] // "") as $c
  | if (["bash", "sh", "zsh", "dash", "ksh", "python", "python3", "node", "ruby", "perl"] | any(. == ($c | split("/") | last)))
    then ([$w[1:][] | select(startswith("-") | not)] | .[0])
    else $c end;
def basetok: if type == "string" and test("^[A-Za-z0-9._+-]{1,64}$") then . else "unprintable" end;
'
}

# ------------------------------------------------------------------------------------------- hook leg
# Every handler under `hooks.<event>[].hooks[]` in each settings file (config-integrity.sh
# §SURFACE TABLE `source` rows: user, project, project-local, managed). Item name
# `<event>:<script basename | handler type>:<12 hex of the handler key>`, the key being the SHA-256 of
# source, event, matcher, type and body joined by US — so the name carries no command text and two
# identical handlers in one file are one item. Record `{source, event, matcher, type, command_sha256,
# script: {path, sha256} | null}`; `script` is filled when the named file is an absolute path to a
# readable regular file (a symlink is resolved, then hashed); a path that names no file reads null, a
# present but unreadable one `unreadable`. Identity compared: command_sha256 + script. A hook in project
# or local settings, or whose script path comes from CLAUDE_PROJECT_DIR, is project-scoped
# (`repos.<repo-key>.hooks`). Plugin-bundled hooks are judged by their plugin's content hash, not here.
# Honest limit: `disableAllHooks` is not applied (a superset: it can only add refusals).
ci_leg_hooks_collect() {
  local root="$1" skip tmp rec out k n w r
  CI_LEG_ITEMS=""; CI_LEG_BAD=""
  ci_read_settings "$root"
  _ci_settings_bad "$(ci_jq_defs)$(ci_hook_jq_defs) hooksbad"; skip="$CI_SKIP"
  tmp="$(mktemp -d "${TMPDIR:-/tmp}/ci-hook.XXXXXX" 2>/dev/null)" || { _ci_bad tool mktemp failed; return 0; }
  rec="$tmp/rec"
  # One jq: the header record (the entries), then per entry its body, its key and its script path
  # (CI_RS-terminated). A body holding CI_RS or NUL is never emitted: that entry reads unreadable.
  if ! jq -j -n --argjson s "$CI_SETTINGS" --argjson skip "$skip" --arg root "$root" --arg home "${HOME:-}" \
      "$(ci_jq_defs)$(ci_hook_jq_defs)"'
    ($s | map(select(.source as $x | ($skip | any(. == $x)) | not))) as $ok
    | [$ok[] | .source as $src | (.doc.hooks // {}) | to_entries[] | .key as $ev | .value[]
        | (.matcher // null) as $m | (.hooks // [])[]
        | {src: $src, ev: $ev, m: $m, type: (.type // "command"), body: body,
           sw: (if (.type // "command") == "command" then (scriptword // null) else null end)}]
    | map(. + {bad: (.body | explode | any(. == 0 or . == 30)),
               key: ([.src, .ev, (.m // ""), .type, .body] | join("\u001f"))})
    | unique_by(.key)
    | map(. + {pd: ((.sw // "") | test("CLAUDE_PROJECT_DIR")),
               path: (if .sw == null then "" else (.sw | expand($root; $home)) end)}
             | . + {path: (if (.path | startswith("/")) | not then ""
                           elif .path | unsafe then "!" else .path end),
                    base: (if .sw == null then .type else (.sw | split("/") | last | basetok) end)})
    | (map(del(.body, .key)) | tojson + "\u001e"),
      (.[] | (if .bad then "" else .body end) + "\u001e", (if .bad then "" else .key end) + "\u001e",
             (if .bad then "" else .path end) + "\u001e")' > "$rec" 2>/dev/null; then
    rm -rf "$tmp"; _ci_bad source hooks malformed; return 0
  fi
  if ! ci_hash_stream "$rec" "$tmp" 3; then rm -rf "$tmp"; _ci_bad tool sha256 failed; return 0; fi
  rm -rf "$tmp"
  out="$(jq -r -n --argjson e "$CI_HS_HEAD" --argjson th "$CI_HS_TEXT" --argjson fh "$CI_HS_FILE" "$(ci_jq_defs)"'
    def evtok: if test("^[A-Za-z0-9._+-]{1,40}$") then . else "event" end;
    $e | to_entries[] | .key as $i | .value as $h
    | ($th[2 * $i]) as $bh | ($th[2 * $i + 1]) as $kh
    | if $h.bad or $fh[$i] == "!" then "B\thook\t" + ("\($h.ev | evtok):\($h.base)" | tok) + "\tunreadable"
      else "I\t" + ({name: "\($h.ev | evtok):\($h.base):\($kh[0:12])",
                     scope: (if $h.src == "claude_project_settings" or $h.src == "claude_local_settings" or $h.pd
                             then "repo" else "global" end),
                     cmp: ["command_sha256", "script"], hash_key: ["script", "sha256"],
                     out: {source: $h.src, command_sha256: $bh},
                     record: {source: $h.src, event: $h.ev, matcher: $h.m, type: $h.type, command_sha256: $bh,
                              script: (if $fh[$i] == null then null else {path: $h.path, sha256: $fh[$i]} end)}}
                    | tojson) end' 2>/dev/null)" || { _ci_bad tool jq failed; return 0; }
  while IFS="$CI_TAB" read -r k n w r; do
    case "$k" in
      B) _ci_bad "$n" "$w" "$r" ;;
      I) CI_LEG_ITEMS="${CI_LEG_ITEMS:+$CI_LEG_ITEMS,}$n" ;;
    esac
  done <<CI_EOF
$out
CI_EOF
  return 0
}

# ----------------------------------------------------------------------------------------- the hosts
# ci_hosts_detect — Codex is a host this check does not cover: when `~/.codex/` exists or `codex` is on
# PATH (a `command -v` lookup — codex never runs), `hosts` = {codex: not_covered} and one advisory
# line; it never refuses. Under HERMETIC_TEST_ENV=1 the PATH looked up is
# CONFIG_INTEGRITY_CODEX_PATH_SEAM (empty ⇒ none), so a self-test never sees the host's codex.
ci_hosts_detect() {
  local p="${PATH:-}"
  [ "${HERMETIC_TEST_ENV:-}" = 1 ] && p="${CONFIG_INTEGRITY_CODEX_PATH_SEAM:-}"
  if { [ -n "${HOME:-}" ] && [ -d "$HOME/.codex" ]; } \
     || { [ -n "$p" ] && ( PATH="$p"; command -v codex ) >/dev/null 2>&1; }; then
    CI_HOSTS='{"codex":"not_covered"}'
    CI_LEGS_ADV="${CI_LEGS_ADV}Codex found (~/.codex/ or codex on PATH): hosts.codex not_covered — this check reads no Codex config and never refuses for it
"
  fi
  return 0
}
