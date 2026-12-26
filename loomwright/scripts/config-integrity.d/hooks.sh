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
#   hwords     a command hook's words: exec form `[command, args…]`, else the shell form split as a
#              shell would on blanks and quotes (never eval'd)
#   expand     `${CLAUDE_PROJECT_DIR}` / `$CLAUDE_PROJECT_DIR` read as the project root, `${HOME}` /
#              `$HOME` and a leading `~/` as HOME
#   cmds       the simple commands of a command hook, each a word array: exec form is one command; the
#              shell form is split at `|` `||` `&&` `;` `&` `|&` (and a word's trailing `;`), with each
#              redirection operator (`>` `>>` `2>` `&>` `<` …) and its target dropped and leading
#              `NAME=value` assignments dropped
#   flagkind   how an interpreter reads one of its option words: `b` (no value: a boolean, or a
#              `--x=<value>` / glued `-W<value>` form), `v` (the NEXT word is its value) or `t` (no script
#              operand follows: `-c` / `-m` / `-e` / `-p`). Each interpreter family lists the short letters
#              it knows; an unknown short letter or any long option (`--no-…` and a shell's known
#              booleans excepted) reads `v`, so a misread flag skips a word and never names it
#   operand    an interpreter command's script operand: its first word that is no option and no option's
#              value (`--` ends the options) — so `--api-key ab/K y.js` reads `y.js`, never `ab/K`
#   nameword   the word the item is named by: the command word, or for an interpreter its operand when
#              that expands to an absolute path or ends in a script extension (`scriptext`), else the
#              interpreter itself — never an option's value
#   scriptslot the `script` path: the command word, or an interpreter's operand, expanded ("" when not
#              absolute)
#   abswords   the OTHER files the hook runs, hashed into `files`, in order, once each: every later
#              command's command word (an interpreter word itself excepted) and interpreter operand, and
#              every other word (or `--x=<value>` value) that ends in a script extension — each when it
#              expands to an absolute path. A word that is only a data or output path (`tee -a
#              $HOME/hook.log`, `--log-file /x/run.log`, a redirection target) is never hashed, so a hook
#              that writes its own log never reads changed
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
def hwords: if (.args | type) == "array" then [.command] + .args else (.command | words) end;
def expand($root; $home): (if $root != "" then gsub("\\$\\{CLAUDE_PROJECT_DIR(:-[^}]*)?\\}|\\$CLAUDE_PROJECT_DIR"; $root) else . end)
  | if $home != "" then gsub("\\$\\{HOME\\}|\\$HOME(?![A-Za-z0-9_])"; $home) | (if startswith("~/") then $home + .[1:] else . end)
    else . end;
def scriptext: test("\\.(sh|bash|zsh|ksh|py|js|mjs|cjs|ts|rb|pl)$");
def cmds: if (.args | type) == "array" then [[.command] + .args]
  else (.command | words)
    | reduce .[] as $w ({cs: [[]], skip: false};
        if .skip then .skip = false
        elif $w == "|" or $w == "||" or $w == "&&" or $w == ";" or $w == "&" or $w == "|&" then .cs += [[]]
        elif $w | test("^([0-9]*|&)?(>>?|<|>\\||<<<?)$") then .skip = true
        else ($w | if endswith(";") and length > 1 then [.[:-1], true] else [., false] end) as [$x, $end]
          | ((.cs | length) - 1) as $n
          | (if (.cs[$n] | length) == 0 and ($x | test("^[A-Za-z_][A-Za-z0-9_]*=")) then . else .cs[$n] += [$x] end)
          | if $end then .cs += [[]] else . end end)
    | .cs | map(select(length > 0)) end;
def flagkind($b; $w):
  if ($w | startswith("--")) then
    (if ($w | contains("=")) or ($w | startswith("--no-")) then "b"
     elif ($b | IN("bash", "sh", "zsh", "dash", "ksh"))
          and ($w | IN("--norc", "--noprofile", "--login", "--posix", "--verbose", "--restricted", "--noediting", "--debugger"))
     then "b" else "v" end)
  else
    (if ($b | IN("bash", "sh", "zsh", "dash", "ksh")) then {t: "c", v: "oO", b: "abefhiklmnprstuvxBCEHPT"}
     elif ($b | IN("python", "python3")) then {t: "cm", v: "WXQ", b: "bBdEhiIOPqRsSuvVx"}
     elif $b == "node" then {t: "ep", v: "rC", b: "chiv"}
     elif $b == "ruby" then {t: "e", v: "rICEF", b: "acdlnpsvwWU"}
     else {t: "eE", v: "IMm", b: "acdlnpsStTuUvwWX"} end) as $s
    | ($w[1:] | explode | map([.] | implode)) as $l
    | first(range(0; $l | length) as $i | $l[$i] as $c
        | if ($s.t | contains($c)) then "t"
          elif ($s.v | contains($c)) then (if $i == ($l | length) - 1 then "v" else "b" end)
          elif ($s.b | contains($c)) then empty
          else "v" end) // "b" end;
def operand: (.[0] | split("/") | last) as $b
  | reduce .[1:][] as $w ({o: null, skip: false, stop: false, dd: false};
      if .o != null or .stop then .
      elif .skip then .skip = false
      elif .dd then .o = $w
      elif $w == "--" then .dd = true
      elif $w == "-" then .stop = true
      elif ($w | startswith("-")) then flagkind($b; $w) as $k
        | if $k == "t" then .stop = true elif $k == "v" then .skip = true else . end
      else .o = $w end)
  | .o;
def nameword($root; $home): (cmds[0] // [""]) as $c
  | if ($c[0] | isinterp) then ($c | operand) as $o
      | if $o != null and (($o | expand($root; $home) | startswith("/")) or ($o | scriptext)) then $o else $c[0] end
    else $c[0] end;
def scriptslot($root; $home): (cmds[0] // [""]) as $c
  | (if ($c[0] | isinterp) then ($c | operand) // "" else $c[0] end)
  | expand($root; $home) | if startswith("/") then . else "" end;
def abswords($root; $home):
  [cmds | to_entries[] | .key as $k | .value as $c | ($c[0] | isinterp) as $ip
   | (if $ip then ($c | operand) else null end) as $o
   | (if $k > 0 and ($ip | not) then $c[0] else empty end),
     ($o // empty),
     ($c[1:][] | select(. != $o) | if startswith("-") then (select(contains("=")) | sub("^[^=]*="; "")) else . end
      | select(scriptext))]
  | reduce .[] as $w ([]; ($w | expand($root; $home)) as $p
      | if ($p | startswith("/")) and (any(.[]; . == $p) | not) then . + [$p] else . end);
def basetok: if type == "string" and test("^[A-Za-z0-9._+-]{1,64}$") then . else "unprintable" end;
'
}

# ci_lane_file <root> — prints the project-local settings file's path relative to <root> and returns 0
# when that file is a lane's own: a regular file, one JSON document, and EXACTLY what `/automate` writes
# into a fresh lane (automate-lanes.d/common.sh `_lanes_merge_hooks` on an empty file: the ask relay on
# two events), naming THIS plugin root (a doubled `/` in its path aside), whose bytes the plugin leg
# judges. The whole file must match: one more key, hook or word, another matcher or another plugin root and
# it is judged like any other file.
ci_lane_file() {
  local root="$1" f a b
  [ -n "$root" ] || return 1
  f="$(ci_settings_files "$root" | sed -n "s/^claude_local_settings$CI_TAB//p")"
  [ -n "$f" ] && [ -f "$f" ] && [ ! -L "$f" ] || return 1
  a="$(cd "$CI_HERE/.." 2>/dev/null && pwd)" && b="$(cd "$CI_HERE/.." 2>/dev/null && pwd -P)" || return 1
  jq -e -s --arg a "$a" --arg b "$b" '
    def lane($r): [{matcher: "AskUserQuestion",
                    hooks: [{type: "command", command: "bash \"\($r)/scripts/automate-lanes.sh\" relay-hook"}]}] as $h
      | {hooks: {PreToolUse: $h, PermissionRequest: $h}};
    length == 1 and (.[0] | (.. | strings) |= gsub("/+"; "/") | . == lane($a) or . == lane($b))' "$f" >/dev/null 2>&1 || return 1
  printf '%s' "${f#"$root"/}"
}

# ------------------------------------------------------------------------------------------- hook leg
# Every handler under `hooks.<event>[].hooks[]` in each settings file (config-integrity.sh
# §SURFACE TABLE `source` rows: user, project, project-local, managed). Item name
# `<event>:<nameword basename | handler type>:<12 hex of the handler key>`, the key being the SHA-256 of
# source, event, matcher, type and body joined by US — so the name carries no command text and two
# identical handlers in one file are one item. Record `{source, event, matcher, type, command_sha256,
# script: {path, sha256} | null[, files: [{path, sha256}…]]}`: `script` is the `scriptslot` file and
# `files` every `abswords` path that names a regular file (the first CI_HOOK_NP - 1; the key left out
# when none). A path is hashed when it is absolute and names a readable regular file (a symlink is
# resolved, then hashed); a path that names no regular file is left out (`script` null), a present but
# unreadable one makes the hook `unreadable`. Identity compared: command_sha256 + script + files. A
# hook in project or local settings, or with a CLAUDE_PROJECT_DIR word, is project-scoped
# (`repos.<repo-key>.hooks`). Plugin-bundled hooks are judged by their plugin's content hash, not here.
# Honest limits: `disableAllHooks` is not applied (a superset: it can only add refusals); a `-c`
# string is one word, not parsed further (hashed only when it is one absolute script path); a data
# file a hook only reads (an absolute argument with no script extension, not in a command position) is
# not hashed, so a rewritten config file it reads still reads match; a script whose operand follows an
# option the table misreads as taking a value (`node --inspect /x/s.js`) is not the `script` but is
# still hashed into `files` when it ends in a script extension; `env node …` and other wrappers are
# commands, not interpreters.
CI_HOOK_NP=8
ci_leg_hooks_collect() {
  local root="$1" skip tmp rec out k n w r
  CI_LEG_ITEMS=""; CI_LEG_BAD=""
  ci_read_settings "$root"
  _ci_settings_bad "$(ci_jq_defs)$(ci_hook_jq_defs) hooksbad"; skip="$CI_SKIP"
  if ci_lane_file "$root" >/dev/null; then
    skip="$(jq -c '. + ["claude_local_settings"]' <<<"$skip" 2>/dev/null)" || skip="$CI_SKIP"
  fi
  tmp="$(mktemp -d "${TMPDIR:-/tmp}/ci-hook.XXXXXX" 2>/dev/null)" || { _ci_bad tool mktemp failed; return 0; }
  rec="$tmp/rec"
  # One jq: the header record (the entries), then per entry its body, its key and its CI_HOOK_NP paths
  # (CI_RS-terminated). A body holding CI_RS or NUL is never emitted: that entry reads unreadable.
  if ! jq -j -n --argjson s "$CI_SETTINGS" --argjson skip "$skip" --arg root "$root" --arg home "${HOME:-}" \
      --argjson np "$CI_HOOK_NP" --arg want "${CI_WANT_TEXT:-0}" "$(ci_jq_defs)$(ci_hook_jq_defs)"'
    ($s | map(select(.source as $x | ($skip | any(. == $x)) | not))) as $ok
    | [$ok[] | .source as $src | (.doc.hooks // {}) | to_entries[] | .key as $ev | .value[]
        | (.matcher // null) as $m | (.hooks // [])[]
        | ((.type // "command") == "command") as $cmd
        | {src: $src, ev: $ev, m: $m, type: (.type // "command"), body: body,
           nw: (if $cmd then nameword($root; $home) else null end),
           sw: (if $cmd then scriptslot($root; $home) else "" end),
           ab: (if $cmd then abswords($root; $home) else [] end),
           pd: ($cmd and (hwords | any(test("CLAUDE_PROJECT_DIR"))))}]
    | map(. + {bad: (.body | explode | any(. == 0 or . == 30)),
               key: ([.src, .ev, (.m // ""), .type, .body] | join("\u001f"))})
    | unique_by(.key)
    | map(. + {paths: ([.sw] + (.ab - [.sw]) + [range(0; $np) | ""])[0:$np]
                      | map(if . == "" then "" elif unsafe then "!" else . end),
               base: (if .nw == null then .type else (.nw | split("/") | last | basetok) end)}
          | del(.nw, .sw, .ab)
          | if $want == "1" and (.bad | not) then .show = .body else . end)
    | (map(del(.body, .key)) | tojson + "\u001e"),
      (.[] | (if .bad then "" else .body end) + "\u001e", (if .bad then "" else .key end) + "\u001e",
             (.bad as $b | .paths[] | (if $b then "" else . end) + "\u001e"))' > "$rec" 2>/dev/null; then
    rm -rf "$tmp"; _ci_bad source hooks malformed; return 0
  fi
  if ! ci_hash_stream "$rec" "$tmp" $((2 + CI_HOOK_NP)) "$CI_HOOK_NP"; then rm -rf "$tmp"; _ci_bad tool sha256 failed; return 0; fi
  rm -rf "$tmp"
  out="$(jq -r -n --argjson e "$CI_HS_HEAD" --argjson th "$CI_HS_TEXT" --argjson fh "$CI_HS_FILE" \
      --argjson np "$CI_HOOK_NP" "$(ci_jq_defs)"'
    def evtok: if test("^[A-Za-z0-9._+-]{1,40}$") then . else "event" end;
    $e | to_entries[] | .key as $i | .value as $h
    | ($th[2 * $i]) as $bh | ($th[2 * $i + 1]) as $kh | ($fh[$i * $np:($i + 1) * $np]) as $f
    | if $h.bad or ($f | any(. == "!")) then "B\thook\t" + ("\($h.ev | evtok):\($h.base)" | tok) + "\tunreadable"
      else ([range(1; $np) as $j | select($f[$j] != null) | {path: $h.paths[$j], sha256: $f[$j]}]) as $more
      | "I\t" + ({name: "\($h.ev | evtok):\($h.base):\($kh[0:12])",
                     scope: (if $h.src == "claude_project_settings" or $h.src == "claude_local_settings" or $h.pd
                             then "repo" else "global" end),
                     cmp: ["command_sha256", "script", "files"], hash_key: ["script", "sha256"],
                     out: {source: $h.src, command_sha256: $bh},
                     record: ({source: $h.src, event: $h.ev, matcher: $h.m, type: $h.type, command_sha256: $bh,
                               script: (if $f[0] == null then null else {path: $h.paths[0], sha256: $f[0]} end)}
                              + (if ($more | length) > 0 then {files: $more} else {} end))}
                    + (if $h.show == null then {} else {show: $h.show} end)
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
