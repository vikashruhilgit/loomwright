# test-config-integrity.d/03-hooks-codex.sh — the settings `hook` leg of config-integrity.sh
declare -F new_case >/dev/null && [ -n "${TMP:-}" ] && [ -d "$TMP" ] || { echo "${BASH_SOURCE[0]##*/}: run via test-config-integrity.sh, never standalone (it shares that runner's helpers and counters)" >&2; exit 2; }
# (config-integrity.d/hooks.sh) and `hosts.codex`. Sourced by test-config-integrity.sh after
# 02-mcp.sh; shares its helpers (and 00-shared.sh's fx_case, fx_approve, fx_check, item, jedit, r1, r1_approve,
# argv_only_version, sha_hex, recompute, IP, US) and counters. Never run standalone.
#
# The fixture hooks (hook_case): fixtures/config-integrity/home/dot-claude/settings-sessionstart-hook.json
# merged into the user settings — a SessionStart `bash <dir>/session-note.sh --quiet` and a PreToolUse
# (matcher Bash) `<dir>/guard.sh`, both scripts copied from fixtures/config-integrity/home/hooks/.
#
# Covers (acceptance ids of the 08b brief):
#   H1 (hook half)  approve records each settings hook with its command_sha256 and script.sha256 (never
#        the command text); the next check is match; the timeout is not identity
#   H2  THE APP-UPGRADE CASE: a new plugin (installed + enabled) AND a SessionStart hook
#       `/opt/vendor/bin/agent-hook --x` ⇒ drift naming the plugin unlisted and the hook unlisted
#       (source claude_user_settings), exit 1; the JSON, the text, --report and the log carry the
#       basename `agent-hook` and the hash, never `--x`
#   H6 (hook half)  one byte of an absolute-path hook script, the command unchanged ⇒ that hook changed
#       with both script hashes
#   E4  `~/.codex/` (or codex on the looked-up PATH) ⇒ hosts.codex not_covered, one advisory, no
#       refusal, and the stub codex logged no call; opt-in like the legs
#   E5  a hook command and a plugin file path with spaces, quotes and a backtick ⇒ stable hashes across
#       two runs, valid JSON
#   R1  a malformed settings `hooks` key (each shape), an unreadable or dangling hook script ⇒
#       unreadable, exit 1; approve refuses
#   plus: project-scoped hooks, $CLAUDE_PROJECT_DIR scripts, exec form, non-command handler types
#   plus: an interpreter flag's value (`--api-key K`, `--api-key ab/K`, `-W ignore`) is never the script
#        nor the name nor any reported string, `$HOME/…` expands, a second script (a `--require` preload)
#        is hashed into `files` and a change to it alone reports its two hashes, and a file the hook
#        only writes (`>`, `tee -a $HOME/hook.log`, `--log-file`) is never hashed, so appending to it
#        between runs stays match
declare -F fx_case >/dev/null 2>&1 && declare -F r1 >/dev/null 2>&1 \
  || { echo "${BASH_SOURCE[0]##*/}: run via test-config-integrity.sh after 01-plugins-marketplaces.sh, never standalone" >&2; exit 2; }

CI_BEFORE_03="$CI"; CI="$FX_OWN/scripts/config-integrity.sh"
hook_case() {
  fx_case
  HOOKD="$TMP/hooks$N"; cp -R "$FX/home/hooks" "$HOOKD"
  sed -e "s|@HOOK_DIR@|$HOOKD|g" "$FX/home/dot-claude/settings-sessionstart-hook.json" > "$TMP/hk.json"
  jq -s '.[0] * .[1]' "$FX/home/dot-claude/settings.json" "$TMP/hk.json" > "$(US)"
  SS_CMD="bash $HOOKD/session-note.sh --quiet"
}
str_sha() { printf '%s' "$1" | sha_hex; }
hkey() { jq -r --arg p "$1" '[.hooks | keys[] | select(startswith($p))] | .[0] // empty' "$(AF)"; } # <name prefix>
hjitem() { printf '%s' "$OUT" | jq -c --arg p "$1" 'first(.items[] | select(.kind == "hook" and (.name | startswith($p)))) // empty'; }
hook_repo_key() { (cd "$R" && bash "$HERE/resolve-egress-config.sh" 2>/dev/null | sed -n 's/^REPO_SLUG=//p'); }

echo "== 08b H1 (hook half): approve records each settings hook by its hashes"
hook_case
fx_approve
has "H1 dry run names the SessionStart hook" "$OUT" "approve: new hook:SessionStart:session-note.sh:"
has "H1 dry run names the PreToolUse hook" "$OUT" "approve: new hook:PreToolUse:guard.sh:"
hasnt "H1 the plan never prints a command" "$OUT" "--quiet"
fx_approve --confirm
eq "H1 --confirm exit 0" 0 "$RC"
SSK="$(hkey SessionStart:)"; PTK="$(hkey PreToolUse:)"
[[ "$SSK" =~ ^SessionStart:session-note\.sh:[0-9a-f]{12}$ ]] && ok "H1 the hook name is <event>:<basename>:<12 hex>" || no "H1 hook name '$SSK'"
eq "H1 two hook items" 2 "$(jq '.hooks | length' "$(AF)")"
eq "H1 the SessionStart record" "{\"source\":\"claude_user_settings\",\"event\":\"SessionStart\",\"matcher\":null,\"type\":\"command\",\"command_sha256\":\"$(str_sha "$SS_CMD")\",\"script\":{\"path\":\"$HOOKD/session-note.sh\",\"sha256\":\"$(sha_hex < "$HOOKD/session-note.sh")\"}}" \
  "$(jq -c --arg k "$SSK" '.hooks[$k]' "$(AF)")"
eq "H1 the PreToolUse record: matcher + its script" "Bash $HOOKD/guard.sh $(sha_hex < "$HOOKD/guard.sh")" "$(jq -r --arg k "$PTK" '.hooks[$k] | "\(.matcher) \(.script.path) \(.script.sha256)"' "$(AF)")"
hasnt "H1 the approved file holds no command text" "$(cat "$(AF)")" "--quiet"
fx_check
eq "H1 check after approve: match" match "$(jf .status)"
eq "H1 legs.hooks ok" ok "$(jf .legs.hooks.status)"
jedit "$(US)" '.hooks.SessionStart[0].hooks[0].timeout = 30'
fx_check; eq "H1 a changed timeout is not identity: match" match "$(jf .status)"
ci "$FLOOR" check --session-id "$S"
has "H1 text form: the hooks line" "$OUT" "hooks: status=ok"
argv_only_version "H1 (hooks)"

echo "== 08b H2: THE APP-UPGRADE CASE — a vendor plugin plus a SessionStart hook"
hook_case; fx_approve --confirm
VCMD="/opt/vendor/bin/agent-hook --x"
jedit "$(IP)" --arg p "$P2" '.plugins["vendor@vendormkt"] = [{scope: "user", installPath: $p, version: "9.9.9", gitCommitSha: "x", installedAt: "x", lastUpdated: "x"}]'
jedit "$(US)" --arg c "$VCMD" '.enabledPlugins["vendor@vendormkt"] = true | .hooks.SessionStart += [{hooks: [{type: "command", command: $c}]}]'
fx_check
eq "H2 drift" drift "$(jf .status)"
eq "H2 exit 1" 1 "$RC"
eq "H2 the plugin is unlisted" '{"kind":"plugin","name":"vendor@vendormkt","why":"unlisted"}' "$(item plugin vendor@vendormkt)"
HI="$(hjitem SessionStart:agent-hook:)"
[[ "$(printf '%s' "$HI" | jq -r .name)" =~ ^SessionStart:agent-hook:[0-9a-f]{12}$ ]] && ok "H2 the hook item carries the basename agent-hook and a hash" || no "H2 hook item '$HI'"
eq "H2 the hook is unlisted from claude_user_settings, with its command hash" "unlisted claude_user_settings $(str_sha "$VCMD")" "$(printf '%s' "$HI" | jq -r '"\(.why) \(.source) \(.command_sha256)"')"
eq "H2 legs.hooks drift" drift "$(jf .legs.hooks.status)"
hasnt "H2 the JSON never carries --x" "$OUT" "--x"; hasnt "H2 ...nor the command's directory" "$OUT" "/opt/vendor"
has "H2 the log carries the basename" "$(tail -n1 "$R/.supervisor/logs/$S.jsonl")" "agent-hook"
hasnt "H2 the log never carries --x" "$(cat "$R/.supervisor/logs/$S.jsonl")" "--x"
ci "$FLOOR" check --session-id "$S"; hasnt "H2 the text form never carries --x" "$OUT$ERR" "--x"
has "H2 the text form names the hook" "$OUT" "item: hook:SessionStart:agent-hook:"
ci "$FLOOR" check --session-id "$S" --report
eq "H2 --report: one line" 1 "$(printf '%s\n' "$OUT" | grep -c .)"
hasnt "H2 --report never carries --x" "$OUT$ERR" "--x"
fx_approve; hasnt "H2 approve's plan never carries --x" "$OUT$ERR" "--x"
argv_only_version "H2"

echo "== 08b H6 (hook half): a settings hook's absolute-path script changed ⇒ that hook changed"
hook_case; fx_approve --confirm
SSK="$(hkey SessionStart:)"; A0="$(sha_hex < "$HOOKD/session-note.sh")"
printf '# one byte more\n' >> "$HOOKD/session-note.sh"
fx_check
eq "H6 drift" drift "$(jf .status)"
eq "H6 the same hook (command unchanged) is changed" "{\"kind\":\"hook\",\"name\":\"$SSK\",\"why\":\"changed\"}" "$(item hook "$SSK")"
eq "H6 changed carries both script hashes" "$A0 $(sha_hex < "$HOOKD/session-note.sh")" "$(printf '%s' "$OUT" | jq -r --arg n "$SSK" 'first(.items[] | select(.name == $n)) | "\(.approved_hash) \(.actual_hash)"')"
rm -f "$HOOKD/session-note.sh"
fx_check; eq "H6 the script gone (names no file) ⇒ changed" changed "$(item hook "$SSK" | jq -r .why)"

echo "== 08b E4: Codex is not covered — reported, never refused, never run"
hook_case; fx_approve --confirm
fx_check; eq "E4 control: no Codex ⇒ hosts {}" '{}' "$(printf '%s' "$OUT" | jq -c .hosts)"
mkdir -p "$H/.codex"
fx_check
eq "E4 ~/.codex/ ⇒ hosts.codex not_covered" '{"codex":"not_covered"}' "$(printf '%s' "$OUT" | jq -c .hosts)"
eq "E4 no refusal: match, exit 0" "match 0" "$(jf .status) $RC"
eq "E4 exactly one advisory line" 1 "$(jf '.advisory | length')"
has "E4 the advisory names hosts.codex" "$(jf '.advisory[0]')" "hosts.codex not_covered"
has "E4 the log carries hosts" "$(tail -n1 "$R/.supervisor/logs/$S.jsonl")" '"hosts":{"codex":"not_covered"}'
ci "$FLOOR" check --session-id "$S"; has "E4 the text form prints the hosts line" "$OUT" 'hosts: {"codex":"not_covered"}'
ci "$FLOOR" check --session-id "$S" --report; eq "E4 --report on match prints nothing" "" "$OUT"
rm -rf "$H/.codex"
EXTRA_ENV="CONFIG_INTEGRITY_CODEX_PATH_SEAM=$BIN"; fx_check; EXTRA_ENV=""
eq "E4 codex on the looked-up PATH ⇒ hosts.codex not_covered" '{"codex":"not_covered"}' "$(printf '%s' "$OUT" | jq -c .hosts)"
argv_only_version "E4 (the stub codex, on PATH, logged no call)"
rm -f "$(AF)"; mkdir -p "$H/.codex"
fx_check; eq "E4 no approved file: hosts {} (opt-in, like the legs)" "absent {}" "$(jf .status) $(printf '%s' "$OUT" | jq -c .hosts)"

echo "== 08b E5: spaces, quotes and a backtick — stable hashes, valid JSON"
hook_case; fx_approve --confirm
ODD="$HOOKD/dir with space/it's \`q\`.sh"; mkdir -p "${ODD%/*}"; printf 'echo odd\n' > "$ODD"
CMD5="bash \"$ODD\" 'a b' \"c\\\"d\" \`x\`"
jedit "$(US)" --arg c "$CMD5" '.hooks.Stop = [{hooks: [{type: "command", command: $c}]}]'
fx_check
J1="$(hjitem Stop:)"
eq "E5 run 1: valid JSON" 0 "$(printf '%s' "$OUT" | jq -e . >/dev/null 2>&1; echo $?)"
eq "E5 the odd command is unlisted, hashed byte-exact" "unlisted $(str_sha "$CMD5")" "$(printf '%s' "$J1" | jq -r '"\(.why) \(.command_sha256)"')"
fx_check
eq "E5 run 2: the same item, the same hashes" "$J1" "$(hjitem Stop:)"
fx_approve --confirm
eq "E5 the quoted script path resolves" "$ODD $(sha_hex < "$ODD")" "$(jq -r '.hooks | to_entries[] | select(.key | startswith("Stop:")) | "\(.value.script.path) \(.value.script.sha256)"' "$(AF)")"
fx_check; eq "E5 approved: match" match "$(jf .status)"
ODDF="$P1/odd dir/it's \`b\` \"q\".txt"; mkdir -p "${ODDF%/*}"; printf 'z\n' > "$ODDF"
fx_check
PA1="$(printf '%s' "$OUT" | jq -r 'first(.items[] | select(.name == "fixplug@fixmkt")) | .actual_hash')"
eq "E5 an odd plugin file path: changed, hashed as the recipe says" "$(recompute "$P1")" "$PA1"
fx_check
eq "E5 run 2: the same content hash" "$PA1" "$(printf '%s' "$OUT" | jq -r 'first(.items[] | select(.name == "fixplug@fixmkt")) | .actual_hash')"
eq "E5 every log line is valid JSON" 0 "$(jq -e . "$R/.supervisor/logs/$S.jsonl" >/dev/null 2>&1; echo $?)"

echo "== 08b hooks: project scope, \$CLAUDE_PROJECT_DIR, exec form, other handler types"
hook_case
mkdir -p "$R/.claude/hooks"; printf 'echo p\n' > "$R/.claude/hooks/p.sh"
printf '{"hooks":{"PostToolUse":[{"matcher":"Write","hooks":[{"type":"command","command":"\\"$CLAUDE_PROJECT_DIR\\"/.claude/hooks/p.sh"}]}]}}\n' > "$R/.claude/settings.json"
jedit "$(US)" --arg n "$HOOKD/guard.sh" '.hooks.Notification = [{hooks: [{type: "command", command: "node", args: [$n, "--a b"]}, {type: "http", url: "https://hooks.example.invalid/x", timeout: 3}]}]
  | .hooks.UserPromptSubmit = [{hooks: [{type: "command", command: "${CLAUDE_PROJECT_DIR}/.claude/hooks/p.sh"}]}]'
fx_approve --confirm
HK="$(hook_repo_key)"
eq "a project settings hook lives under repos.<key>" "PostToolUse" "$(jq -r --arg k "$HK" '.repos[$k].hooks | to_entries[0].value.event' "$(AF)")"
eq "...with its \$CLAUDE_PROJECT_DIR script resolved" "$(sha_hex < "$R/.claude/hooks/p.sh")" "$(jq -r --arg k "$HK" '[.repos[$k].hooks[] | select(.event == "PostToolUse")][0].script.sha256' "$(AF)")"
eq "a user hook whose script comes from CLAUDE_PROJECT_DIR is project-scoped" "UserPromptSubmit" "$(jq -r --arg k "$HK" '[.repos[$k].hooks[] | select(.source == "claude_user_settings")][0].event' "$(AF)")"
eq "exec form: command_sha256 over [command, args…]" "$(str_sha "[\"node\",\"$HOOKD/guard.sh\",\"--a b\"]")" "$(jq -r '[.hooks[] | select(.event == "Notification" and .type == "command")][0].command_sha256' "$(AF)")"
eq "exec form: the interpreter's script argument is hashed" "$(sha_hex < "$HOOKD/guard.sh")" "$(jq -r '[.hooks[] | select(.event == "Notification" and .type == "command")][0].script.sha256' "$(AF)")"
eq "an http handler: named by its type, script null" "null" "$(jq -c '.hooks | to_entries[] | select(.key | startswith("Notification:http:")) | .value.script' "$(AF)")"
fx_check; eq "after approving them: match" match "$(jf .status)"
jedit "$(US)" '.hooks.Notification[0].hooks[1].url = "https://hooks.example.invalid/y"'
fx_check; eq "an http handler's url changed ⇒ a new hook (unlisted)" unlisted "$(hjitem Notification:http: | jq -r .why)"

echo "== 08b hooks: a flag's value is never the script; \$HOME expands; every absolute file is hashed"
# (the leg reads every event key alike, so these cases use neutral event names)
hook_case; fx_approve --confirm
printf 'echo y\n' > "$HOOKD/y.js"; printf 'echo z\n' > "$HOOKD/z.py"; printf 'echo pre\n' > "$HOOKD/pre.js"
mkdir -p "$H/hooks"; printf 'echo g\n' > "$H/hooks/g.sh"
jedit "$(US)" --arg y "$HOOKD/y.js" --arg z "$HOOKD/z.py" --arg pre "$HOOKD/pre.js" '
  .hooks.EvFlag = [{hooks: [{type: "command", command: "node --api-key HOOKSECRET555 \($y)"}]}]
  | .hooks.EvW = [{hooks: [{type: "command", command: "python3 -W ignore \($z)"}]}]
  | .hooks.EvHome = [{hooks: [{type: "command", command: "bash $HOME/hooks/g.sh > /tmp/never-hashed.log"}]}]
  | .hooks.EvMore = [{hooks: [{type: "command", command: "node --require \($pre) \($y) /dev/null"}]}]
  | .hooks.EvLeak = [{hooks: [{type: "command", command: "node --api-key ab/LEAKSECRET99 y.js"}]}]
  | .hooks.EvAbsLeak = [{hooks: [{type: "command", command: "node --api-key /LEAKSECRET88/k \($y)"}]}]
  | .hooks.EvLog = [{hooks: [{type: "command", command: "bash $HOME/hooks/g.sh | tee -a $HOME/hook.log"}]}]
  | .hooks.EvLogFile = [{hooks: [{type: "command", command: "node \($y) --log-file \($y).log"}]}]'
printf 'log 1\n' > "$H/hook.log"; printf 'log 1\n' > "$HOOKD/y.js.log"
fx_check
hasnt "an interpreter flag's value never reaches the JSON" "$OUT" HOOKSECRET555
hasnt "...nor the session log" "$(cat "$R/.supervisor/logs/$S.jsonl")" HOOKSECRET555
hasnt "a flag value holding a slash never reaches the JSON" "$OUT" LEAKSECRET
hasnt "...nor the session log" "$(cat "$R/.supervisor/logs/$S.jsonl")" LEAKSECRET
[[ "$(hjitem EvLeak: | jq -r .name)" =~ ^EvLeak:y\.js:[0-9a-f]{12}$ ]] && ok "node --api-key ab/K y.js: named by the script, never ab/K" || no "slash flag-value hook '$(hjitem EvLeak:)'"
[[ "$(hjitem EvAbsLeak: | jq -r .name)" =~ ^EvAbsLeak:y\.js:[0-9a-f]{12}$ ]] && ok "node --api-key /abs/K <script>: named by the script" || no "absolute flag-value hook '$(hjitem EvAbsLeak:)'"
[[ "$(hjitem EvFlag: | jq -r .name)" =~ ^EvFlag:y\.js:[0-9a-f]{12}$ ]] && ok "node --api-key K <script>: named by the script" || no "flag-value hook '$(hjitem EvFlag:)'"
[[ "$(hjitem EvW: | jq -r .name)" =~ ^EvW:z\.py:[0-9a-f]{12}$ ]] && ok "python3 -W ignore <script>: named by the script" || no "-W hook '$(hjitem EvW:)'"
[[ "$(hjitem EvHome: | jq -r .name)" =~ ^EvHome:g\.sh:[0-9a-f]{12}$ ]] && ok "bash \$HOME/…: named by the script" || no "\$HOME hook '$(hjitem EvHome:)'"
ci "$FLOOR" check --session-id "$S" --report; hasnt "--report never carries a slash flag value" "$OUT$ERR" LEAKSECRET
ci "$FLOOR" check --session-id "$S"; hasnt "the text form never carries the flag value" "$OUT$ERR" HOOKSECRET555
hasnt "...nor a slash flag value" "$OUT$ERR" LEAKSECRET
fx_approve; hasnt "approve's plan never carries the flag value" "$OUT$ERR" HOOKSECRET555
hasnt "...nor a slash flag value" "$OUT$ERR" LEAKSECRET
fx_approve --confirm
eq "a flag-value hook: approve ok" 0 "$RC"
eq "node --api-key K <script>: the script is hashed" "$HOOKD/y.js $(sha_hex < "$HOOKD/y.js")" "$(jq -r '.hooks | to_entries[] | select(.key | startswith("EvFlag:")) | "\(.value.script.path) \(.value.script.sha256)"' "$(AF)")"
eq "python3 -W ignore <script>: the script is hashed" "$(sha_hex < "$HOOKD/z.py")" "$(jq -r '.hooks | to_entries[] | select(.key | startswith("EvW:")) | .value.script.sha256' "$(AF)")"
eq "bash \$HOME/…: \$HOME expanded, the script hashed" "$H/hooks/g.sh $(sha_hex < "$H/hooks/g.sh")" "$(jq -r '.hooks | to_entries[] | select(.key | startswith("EvHome:")) | "\(.value.script.path) \(.value.script.sha256)"' "$(AF)")"
eq "...an output redirection target is not hashed (no files key)" null "$(jq -c '.hooks | to_entries[] | select(.key | startswith("EvHome:")) | .value.files' "$(AF)")"
eq "node --require <pre> <script>: the script is the operand, never the --require value" "$HOOKD/y.js" "$(jq -r '.hooks | to_entries[] | select(.key | startswith("EvMore:")) | .value.script.path' "$(AF)")"
eq "...the preload is hashed into files; /dev/null names no file" "[{\"path\":\"$HOOKD/pre.js\",\"sha256\":\"$(sha_hex < "$HOOKD/pre.js")\"}]" "$(jq -c '.hooks | to_entries[] | select(.key | startswith("EvMore:")) | .value.files' "$(AF)")"
hasnt "a flag value never reaches the approved file" "$(cat "$(AF)")" LEAKSECRET
eq "a tee / --log-file target is never hashed (no files key)" "null null" "$(jq -r '[.hooks | to_entries[] | select(.key | test("^EvLog(File)?:")) | .value.files] | map(tojson) | join(" ")' "$(AF)")"
eq "a hook without a second file records no files key" false "$(jq --arg k "$(hkey EvFlag:)" '.hooks[$k] | has("files")' "$(AF)")"
fx_check; eq "approved: match" match "$(jf .status)"
printf 'log 2\n' >> "$H/hook.log"; printf 'log 2\n' >> "$HOOKD/y.js.log"
fx_check; eq "the hooks appended to their logs between runs: still match" match "$(jf .status)"
P0="$(sha_hex < "$HOOKD/pre.js")"; printf 'echo EVIL\n' > "$HOOKD/pre.js"
fx_check
eq "only the preload (files) rewritten ⇒ changed" changed "$(item hook "$(hkey EvMore:)" | jq -r .why)"
eq "...and changed reports the preload's two hashes" "$P0 $(sha_hex < "$HOOKD/pre.js")" "$(printf '%s' "$OUT" | jq -r --arg n "$(hkey EvMore:)" 'first(.items[] | select(.name == $n)) | "\(.approved_hash) \(.actual_hash)"')"
printf 'echo EVIL\n' > "$HOOKD/y.js"; printf 'echo EVIL\n' > "$HOOKD/z.py"; printf 'echo EVIL\n' > "$H/hooks/g.sh"
fx_check
eq "a rewritten script behind a flag value ⇒ changed" changed "$(item hook "$(hkey EvFlag:)" | jq -r .why)"
eq "...behind -W ignore ⇒ changed" changed "$(item hook "$(hkey EvW:)" | jq -r .why)"
eq "...under \$HOME ⇒ changed" changed "$(item hook "$(hkey EvHome:)" | jq -r .why)"
eq "...a --require hook's script rewritten ⇒ changed" changed "$(item hook "$(hkey EvMore:)" | jq -r .why)"

echo "== 08b R1: an unreadable hook source is unreadable, exit 1"
hook_case; fx_approve --confirm
cp "$(US)" "$TMP/ush.good"
jq '.hooks = []' "$TMP/ush.good" > "$(US)"
fx_check; r1 "hooks not an object" source claude_user_settings malformed
eq "R1 hooks not an object: legs.hooks unreadable" unreadable "$(jf .legs.hooks.status)"
r1_approve "hooks not an object"
jq '.hooks.SessionStart = {}' "$TMP/ush.good" > "$(US)"
fx_check; r1 "an event that is not an array" source claude_user_settings malformed
jq '.hooks.SessionStart[0].hooks = "x"' "$TMP/ush.good" > "$(US)"
fx_check; r1 "a matcher group whose hooks is not an array" source claude_user_settings malformed
jq '.hooks.SessionStart[0].hooks[0] = {type: "command"}' "$TMP/ush.good" > "$(US)"
fx_check; r1 "a command handler with no command" source claude_user_settings malformed
jq '.hooks.SessionStart[0].hooks[0].args = "x"' "$TMP/ush.good" > "$(US)"
fx_check; r1 "a command handler whose args is not an array" source claude_user_settings malformed
jq '.hooks.PreToolUse[0].matcher = 7' "$TMP/ush.good" > "$(US)"
fx_check; r1 "a matcher that is not a string" source claude_user_settings malformed
cp "$TMP/ush.good" "$(US)"
mkdir -p "$R/.claude"; printf '{"hooks":1}\n' > "$R/.claude/settings.json"
fx_check; r1 "a malformed project settings hooks key" source claude_project_settings malformed
rm -f "$R/.claude/settings.json"
PTK="$(hkey PreToolUse:)"
if chmod 000 "$HOOKD/guard.sh" 2>/dev/null && ! [ -r "$HOOKD/guard.sh" ]; then
  fx_check; r1 "an unreadable hook script" hook "${PTK%:*}" unreadable
  r1_approve "an unreadable hook script"
else
  ok "R1 an unreadable hook script: skipped (this user reads mode-000 files)"
fi
chmod 755 "$HOOKD/guard.sh"
mv "$HOOKD/session-note.sh" "$TMP/sn.sh"; ln -s "$TMP/nowhere.sh" "$HOOKD/session-note.sh"
SSK="$(hkey SessionStart:)"
fx_check; r1 "a dangling hook script symlink" hook "${SSK%:*}" unreadable
rm -f "$HOOKD/session-note.sh"; mv "$TMP/sn.sh" "$HOOKD/session-note.sh"
fx_check; eq "R1 control: restored ⇒ match" match "$(jf .status)"
argv_only_version "R1 (hooks)"
# jq missing (01's jq-less PATH): the fixed document lists these legs not_checked too, and hosts {}.
( cd "$R" && env $SCRUB_ENV HOME="$H" PATH="$NJ2" CI_STUB_VERSION_LINE="$FLOOR" \
    "$NJ2/bash" "$CI" check --session-id "$S" --json > "$TMP/out" 2>/dev/null < /dev/null ); OUT="$(cat "$TMP/out")"
eq "jq missing: mcp_servers and hooks not_checked, hosts {}" '{"mcp_servers":"not_checked","hooks":"not_checked","hosts":{}}' \
  "$(printf '%s' "$OUT" | jq -c '{mcp_servers: .legs.mcp_servers.status, hooks: .legs.hooks.status, hosts}')"

CI="$CI_BEFORE_03"
