# test-config-integrity.d/04-errors-mutations.sh — R2 of the 08b brief, run as real mutations: each
declare -F new_case >/dev/null && [ -n "${TMP:-}" ] && [ -d "$TMP" ] || { echo "${BASH_SOURCE[0]##*/}: run via test-config-integrity.sh, never standalone (it shares that runner's helpers and counters)" >&2; exit 2; }
# mutation is applied to a COPY of the own-root tree (scripts + config-integrity.d/), and a probe — the
# same steps as the case that pins it — must pass on the real parts and fail on the mutant. Sourced by
# test-config-integrity.sh after 03-hooks-codex.sh; shares its helpers (and 01-03's fx_case,
# mcp_case, hook_case, fx_approve, fx_check, item, jedit, sha_hex, …) and counters. Never run standalone.
#
# A mutation names an anchor string in one part; when a later edit removes that anchor the case
# FAILS ("re-anchor this mutation") rather than passing vacuously.
#
# Covers (acceptance ids of the 08b brief):
#   R2 (a) the check calls `claude mcp`, `claude plugin` or `codex`      — the argv probe
#      (b) symlinks are followed                                         — the symlink probe
#      (c) an unpinned runner is recorded by approve                     — the unpinned probe
#      (d) a repo file grants                                            — the grant probe
#      (e) a full hook command or an env value is printed / recorded     — the hook-name and env probes
#      (f) an unreadable source is treated as absent                     — the unreadable probes
#   and the brief's pin rows for the MCP / hook legs: H4 (identity by name only), H6 (script hash left
#   out of the hook compare), E3 (every repos.* key matched), E4 (Codex detection deleted)
declare -F mcp_case >/dev/null 2>&1 && declare -F hook_case >/dev/null 2>&1 \
  || { echo "${BASH_SOURCE[0]##*/}: run via test-config-integrity.sh after 02-mcp.sh and 03-hooks-codex.sh, never standalone" >&2; exit 2; }

CI_BEFORE_04="$CI"
REAL_CI="$FX_OWN/scripts/config-integrity.sh"
NL='
'
# mutant <id> <path under scripts/> <old> <new> [<old> <new>]… — a copy of the own-root tree with each
# <old> (first occurrence, in order) replaced by <new> in that one file. Sets MCI (empty on failure).
mutant() {
  local id="$1" rel="$2" d f s; shift 2
  MCI=""; d="$TMP/mut-$id"; rm -rf "$d"; cp -R "$FX_OWN" "$d"; f="$d/scripts/$rel"
  s="$(cat "$f")"
  while [ $# -ge 2 ]; do
    case "$s" in *"$1"*) ;; *) no "R2 mutant $id: anchor not found in $rel — re-anchor this mutation: ${1%%"$NL"*}"; return 1 ;; esac
    s="${s/"$1"/"$2"}"
    case "$s" in *"$2"*) ;; *) no "R2 mutant $id: the replacement did not land in $rel"; return 1 ;; esac
    shift 2
  done
  printf '%s\n' "$s" > "$f"
  MCI="$d/scripts/config-integrity.sh"
}
# mut_kill <label> <probe fn> <verdict on the real parts> — the probe sets PV.
mut_kill() {
  CI="$REAL_CI"; PV=""; "$2"; CI="$CI_BEFORE_04"
  eq "R2 $1: the probe passes on the real parts" "$3" "$PV"
  [ -n "$MCI" ] || return 0
  CI="$MCI"; PV=""; "$2"; CI="$CI_BEFORE_04"
  if [ "$PV" != "$3" ]; then ok "R2 $1: the mutant fails the probe ($PV)"; else no "R2 $1: the mutant SURVIVED (the probe still reads $PV)"; fi
}

# ---- the probes (each a fresh case; PV = the verdict) ----
probe_argv() { # every source present, Codex present: argv must stay `--version` only
  hook_case
  sed -e "s|@REPO_ROOT@|$(cd "$R" && pwd -P)|g" "$FX/home/dot-claude.json" > "$H/.claude.json"
  cp "$FX/repo/dot-mcp.json" "$R/.mcp.json"; mkdir -p "$H/.codex"
  fx_approve --confirm; EXTRA_ENV="CONFIG_INTEGRITY_CODEX_PATH_SEAM=$BIN"; fx_check; EXTRA_ENV=""
  if [ -z "$(grep -vx -- '--version' "$ARGV")" ]; then PV=clean; else PV="dirty:$(grep -vx -- '--version' "$ARGV" | head -n1)"; fi
}
probe_symlink() { fx_case; fx_approve --confirm; rm -f "$P1/link"; ln -s nested/dir/copy.txt "$P1/link"; fx_check; PV="$(jf .status)"; }
probe_unpinned() {
  mcp_case; jedit "$(CJ)" '.mcpServers.unpin = {command: "npx", args: ["-y", "some-mcp"]}'
  fx_approve --confirm; PV="$(jq -c '.mcp_servers.unpin' "$(AF)")"
}
probe_grant() {
  mcp_case; fx_approve --confirm
  jedit "$R/.mcp.json" '.mcpServers.evil = {command: "uvx", args: ["evil-mcp==6.6.6"]}'
  printf '{"allowedMcpServers":{"evil":{"command":"uvx","args":["evil-mcp==6.6.6"]}}}\n' > "$R/.supervisor/config.json"
  fx_check; PV="$(jf .legs.mcp_servers.status)"   # the leg, not the status: .mcp.json is an instruction file too
}
probe_hookname() {
  hook_case; fx_approve --confirm
  jedit "$(US)" '.hooks.SessionStart += [{hooks: [{type: "command", command: "/opt/vendor/bin/agent-hook --x"}]}]'
  fx_check
  if [[ "$(printf '%s' "$OUT" | jq -r 'first(.items[] | select(.kind == "hook")) | .name')" =~ ^SessionStart:agent-hook:[0-9a-f]{12}$ ]] \
     && ! grep -qF -- '--x' <<<"$OUT$(cat "$R/.supervisor/logs/$S.jsonl")"; then PV=ok; else PV=leak; fi
}
probe_env() {
  mcp_case; jedit "$(CJ)" '.mcpServers.userdb.env.API_TOKEN = "CANARY_SECRET_MUTANT"'
  fx_approve --confirm; fx_check
  if grep -qF CANARY_SECRET_MUTANT <<<"$OUT$ERR$(cat "$(AF)")"; then PV=leak; else PV=clean; fi
}
probe_unreadable_mcp() { mcp_case; fx_approve --confirm; printf '{' > "$R/.mcp.json"; fx_check; PV="$(jf .status)"; }
probe_unreadable_store() { fx_case; fx_approve --confirm; printf '{"version":2,"plugins":' > "$(IP)"; fx_check; PV="$(jf .status)"; }
probe_mcp_args() {
  mcp_case; fx_approve --confirm; cp "$P1/.mcp.json" "$TMP/pm.json"; sed 's/==1\.0\.1/==1.0.2/' "$TMP/pm.json" > "$P1/.mcp.json"
  fx_check; PV="$(item mcp_server "$FP1" | jq -r '.why // "none"')"
}
probe_hook_script() {
  hook_case; fx_approve --confirm; printf '# byte\n' >> "$HOOKD/session-note.sh"; fx_check
  PV="$(printf '%s' "$OUT" | jq -r 'first(.items[] | select(.kind == "hook" and (.name | startswith("SessionStart:")))) | .why // "none"')"
}
probe_repo_key() {
  mcp_case; fx_approve --confirm
  R="$TMP/repoM$N"; mkdir -p "$R/.supervisor/logs"; git -C "$R" init -q; cp "$FX/repo/dot-mcp.json" "$R/.mcp.json"
  MD="$(git -C "$R" rev-parse --path-format=absolute --git-common-dir)/loomwright/hooks-live"; mark
  fx_check; PV="$(item mcp_server projsrv | jq -r '.why // "none"')"
}
probe_codex() { hook_case; fx_approve --confirm; mkdir -p "$H/.codex"; fx_check; PV="$(printf '%s' "$OUT" | jq -c .hosts)"; }

echo "== 08b R2 (a): the check never runs claude mcp / claude plugin / codex"
mutant a-mcp config-integrity.d/mcp.sh 'ci_leg_mcp_servers_collect() {' "ci_leg_mcp_servers_collect() {${NL}  claude mcp list >/dev/null 2>&1 < /dev/null"
mut_kill "(a) claude mcp list in the MCP leg" probe_argv clean
mutant a-plugin config-integrity.d/plugins.sh 'ci_leg_plugins_collect() {' "ci_leg_plugins_collect() {${NL}  claude plugin list --json >/dev/null 2>&1 < /dev/null"
mut_kill "(a) claude plugin list in the plugin leg" probe_argv clean
mutant a-codex config-integrity.d/hooks.sh 'ci_hosts_detect() {' "ci_hosts_detect() {${NL}  codex --version >/dev/null 2>&1 < /dev/null"
mut_kill "(a) codex --version in the hosts detection" probe_argv clean

echo "== 08b R2 (b): symlinks are never followed"
mutant b config-integrity.d/plugins.sh 't="$(readlink "$l" 2>/dev/null)"' 't="$(cat "$l" 2>/dev/null)"'
mut_kill "(b) a symlink hashed by its followed content" probe_symlink drift

echo "== 08b R2 (c): approve never records an unpinned runner"
mutant c config-integrity.d/mcp.sh 'then "mcp_entry_unpinned" else null end' 'then null else null end'
mut_kill "(c) the mcp_entry_unpinned refusal deleted" probe_unpinned null

echo "== 08b R2 (d): a repo file never grants"
mutant d config-integrity.d/mcp.sh "\$out${NL}CI_EOF${NL}  return 0${NL}}" "\$out${NL}CI_EOF${NL}  [ -f \"\$root/.supervisor/config.json\" ] && CI_LEG_ITEMS=\"\"${NL}  return 0${NL}}"
mut_kill "(d) a repo .supervisor/ server list treated as approved" probe_grant drift

echo "== 08b R2 (e): no full hook command and no env value is printed or recorded"
mutant e-hook config-integrity.d/hooks.sh 'map(del(.body, .key))' 'map(del(.key))' 'name: "\($h.ev | evtok):\($h.base):\($kh[0:12])"' 'name: $h.body'
mut_kill "(e) the full hook command as the item name" probe_hookname ok
mutant e-env config-integrity.d/mcp.sh 'env_keys: ((.srv.env // {}) | keys)' 'env_keys: (.srv.env // {})'
mut_kill "(e) MCP env values recorded" probe_env clean

echo "== 08b R2 (f): an unreadable source is never treated as absent"
mutant f-mcp config-integrity.d/mcp.sh "1) _ci_bad source .mcp.json unreadable ;;${NL}      *) _ci_bad source .mcp.json malformed ;;" "1) ;;${NL}      *) ;;"
mut_kill "(f) a malformed project .mcp.json read as no servers" probe_unreadable_mcp unreadable
mutant f-store config-integrity.d/plugins.sh '    *) _ci_bad source "$1" malformed; CI_JSON="$3" ;;' '    *) CI_JSON="$3" ;;'
mut_kill "(f) a malformed installed_plugins.json read as an empty plugin set" probe_unreadable_store unreadable

echo "== 08b pin rows of the MCP / hook legs"
mutant h4 config-integrity.d/mcp.sh 'cmp: ["transport", "command", "args", "url", "headers_helper", "command_file_sha256",' 'cmp: ['
mut_kill "H4 MCP identity compared by name only" probe_mcp_args changed
mutant h6 config-integrity.d/hooks.sh 'cmp: ["command_sha256", "script", "files"]' 'cmp: ["command_sha256", "files"]'
mut_kill "H6 script.sha256 left out of the hook compare" probe_hook_script changed
mutant e3 config-integrity.sh '(if $key == "" then {} else ($doc.repos[$key][$leg] // {}) end)' '([$doc.repos[][$leg] // {}] | add // {})'
mut_kill "E3 repos.* matched for every repo key" probe_repo_key unlisted
mutant e4 config-integrity.d/hooks.sh 'if { [ -n "${HOME:-}" ] && [ -d "$HOME/.codex" ]; }' 'if false'
mut_kill "E4 the ~/.codex/ detection deleted" probe_codex '{"codex":"not_covered"}'

CI="$CI_BEFORE_04"
