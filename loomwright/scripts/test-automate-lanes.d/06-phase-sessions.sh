declare -F tal_pgrep >/dev/null && [ -n "${T:-}" ] && [ -d "$T" ] || { echo "${BASH_SOURCE[0]##*/}: run via test-automate-lanes.sh, never standalone (its kills need the suite's \$T)" >&2; exit 2; }
# ---- AN: phase sessions (automate-speed/09 — fresh session per phase) -----------------------------------
# A coordinator running INSIDE a lane clone (the hardest case for D2: the clone's own settings carry the
# lane relay hook, and a phase question must still never reach the lane inbox). The phase run file is the
# lane's own run file; the phase dir sits beside it.
PARENT9=automate-2026-10-19-090000; RF9="$P/.supervisor/automate/$PARENT9.md"
printf '# Automate Run: %s\n\n## Progress\n' "$PARENT9" > "$RF9"
for n in 1 2; do run lane-create "$RF9" "$(tal_item "$n")" "$n" --parallel 2 >/dev/null; done
L91="$T/work/primary-lanes/$PARENT9/L1"; L92="$T/work/primary-lanes/$PARENT9/L2"
check "AN0 fixture: two lanes of a fresh parent run" "$([ -s "$L91/.supervisor/lane.json" ] && [ -s "$L92/.supervisor/lane.json" ] && echo ok)" ok
# AN0b/AN0c (dismissed-05 F331): a suite started from inside a live phase session inherits both phase variables,
# and relay-hook then routes every relay leg's question into that session's real phase inbox. AN0b runs the
# runner's own suite-top `unset` line in a child that HAS both set, so dropping either name from that line is red
# in a plain CI run too (the variables are never ambient there). AN0c is the in-process half: it is only
# non-vacuous in a run started with them set, and then it catches any earlier part exporting one.
tal_unset="$(grep -m1 '^unset ' "$HERE/test-automate-lanes.sh")"
if [ -n "$tal_unset" ]; then
  check "AN0b the runner's suite-top unset clears an ambient LOOMWRIGHT_PHASE_DIR and LOOMWRIGHT_RUN_LOCK_SESSION_ID" \
    "$(env LOOMWRIGHT_PHASE_DIR="$T/ambient-phase/supervisor" LOOMWRIGHT_RUN_LOCK_SESSION_ID=sess-ambient \
        bash -c "$tal_unset"$'\n''printf "%s:%s" "${LOOMWRIGHT_PHASE_DIR-unset}" "${LOOMWRIGHT_RUN_LOCK_SESSION_ID-unset}"')" "unset:unset"
else bad "AN0b the runner's suite-top unset line was not found"; fi
check "AN0c neither phase variable is set in the suite's own shell when the AN group starts" \
  "${LOOMWRIGHT_PHASE_DIR-unset}:${LOOMWRIGHT_RUN_LOCK_SESSION_ID-unset}" "unset:unset"
RFL="$L91/.supervisor/automate/$PARENT9-L1.md"; mkdir -p "$(dirname "$RFL")"
printf '# Automate Run: %s-L1 — reqs/a.md\n\n## Progress\n' "$PARENT9" > "$RFL"
PHS="$L91/.supervisor/automate/$PARENT9-L1.phase/supervisor"
PHOWN='/automate --resume'
an_launch() { run phase-launch "$RFL" "$@"; }

# AN1-AN2: phase-check (AC3, the lane-machinery leg)
out="$(run phase-check)"; rc=$?
check "AN1 phase-check with a pinnable regime ⇒ ok, exit 0" "$rc:$out" "0:phase-check: ok"
out="$(STUB_NO_REGIME=1 run phase-check)"; rc=$?
check "AN2 phase-check, claude without --permission-prompt-tool ⇒ unavailable (exit 0)" \
  "$rc:$out" "0:phase-check: unavailable — CLI advertises no pinnable permission regime (--permission-prompt-tool, --allowedTools, --disallowedTools)"
sed '/phase-check: unavailable — CLI advertises no pinnable/d' "$SB" > "$MUT/automate-lanes.sh"
if [ -s "$MUT/automate-lanes.sh" ] && ! cmp -s "$SB" "$MUT/automate-lanes.sh" && bash -n "$MUT/automate-lanes.sh"; then
  check "AN2b mutation (phase-check skips _lanes_regime_ok) ⇒ the no-regime stub reads ok" \
    "$(STUB_NO_REGIME=1 bash "$MUT/automate-lanes.sh" phase-check 2>&1)" "phase-check: ok"
else bad "AN2b mutant not built"; fi
if [ -z "$(PATH=/usr/bin:/bin command -v claude)" ] && command -v jq >/dev/null 2>&1; then
  mkdir -p "$T/anbin"; ln -sf "$(command -v jq)" "$T/anbin/jq"
  check "AN2c no claude on PATH ⇒ unavailable" "$(PATH="$T/anbin:/usr/bin:/bin" bash "$S" phase-check 2>&1)" "phase-check: unavailable — no claude on PATH"
else ok "AN2c SKIP — a claude in /usr/bin or /bin (or no jq) leaves no PATH without one"; fi

# AN3-AN4: launch authority (AC5) + usage refusals
n0="$(claude_calls)"
out="$(an_launch supervisor --coordinator-session sess-coord -- '/loomwright:supervisor job: x')"; rc=$?
check "AN3 phase-launch without --owner-command ⇒ BLOCKED, exit 3" "$rc:$out" "3:phase-launch: BLOCKED — supervisor — no owner command — need the owner"
check "AN3b … no process started, no phase dir written" "$(claude_calls):$([ -e "$PHS" ] && echo dir || echo none)" "$n0:none"
sed '/phase-launch: BLOCKED — \$PH_PHASE — no owner command/d' "$SB" > "$MUT/automate-lanes.sh"
if [ -s "$MUT/automate-lanes.sh" ] && ! cmp -s "$SB" "$MUT/automate-lanes.sh" && bash -n "$MUT/automate-lanes.sh"; then
  out="$(bash "$MUT/automate-lanes.sh" phase-launch "$RFL" drain --coordinator-session sess-coord -- '/loomwright:review-pr x' 2>&1)"
  wait_gone "$L91"
  check "AN3c mutation (owner-command check deleted) ⇒ the stub sees a spawn and no BLOCKED line" \
    "$(claude_calls):$(printf '%s' "$out" | grep -c 'BLOCKED' | tr -d ' ')" "$((n0 + 1)):0"
else bad "AN3c mutant not built"; fi
out="$(an_launch reviewer --owner-command "$PHOWN" --coordinator-session sess-coord -- x)"; rc=$?
check "AN4 an unknown phase is refused (exit 1)" "$rc:$out" "1:automate-lanes: phase-launch: unknown phase 'reviewer' (launch-pad | supervisor | drain)"
out="$(an_launch supervisor --owner-command "$PHOWN" -- x)"; check "AN4b no --coordinator-session refused (exit 1)" "$?" 1
out="$(run phase-launch "$P/reqs/a.md" supervisor --owner-command "$PHOWN" --coordinator-session sess-coord -- x)"
check "AN4c a file outside .supervisor/automate/ is no run file" "$?" 1

# AN5-AN12: launch + a question (AC4)
QP='[{"question":"Proceed with the plan?","header":"SV-GO","multiSelect":false,"options":[{"label":"Proceed","description":"p"},{"label":"Stop","description":"s"}]}]'
HIN="$(hook_in PreToolUse "$L91" toolu_p1 "$QP")"
DLP="$(jq -n -c --argjson q "$QP" '{type: "result", subtype: "success", stop_reason: "tool_deferred", session_id: "sess-123", deferred_tool_use: {id: "toolu_p1", name: "AskUserQuestion", input: {questions: $q}}}')"
n0="$(claude_calls)"
PHSC="$L91/.supervisor/automate/$PARENT9-L1.supervisor-result.md"
printf 'SUPERVISOR_RESULT:\n  task_id: a-previous-item\n' > "$PHSC"   # a previous item's sidecar, left beside the run file
out="$(STUB_MODE=defer STUB_DEFER_LINE="$DLP" STUB_HOOK_INPUT="$HIN" LOOMWRIGHT_HOLDER_PID=4242 CLAUDECODE=1 CLAUDE_PID=4242 \
  an_launch supervisor --owner-command "$PHOWN" --coordinator-session sess-coord -- '/loomwright:supervisor job: .supervisor/jobs/pending/x.md')"; rc=$?
check "AN5 phase-launch launched (exit 0)" "$rc:$(printf '%s' "$out" | grep -c '^phase-launch: launched supervisor (pid [0-9]*, session sess-123) (launch)' | tr -d ' ')" "0:1"
wait_gone "$L91"
check "AN5b one process started" "$(claude_calls)" "$((n0 + 1))"
check "AN5s a fresh launch removed the previous item's result sidecar" "$([ -e "$PHSC" ] && echo stale || echo none)" none
pa="$(grep '^ARGS' "$STUB_LOG" | tail -1)"
for f in "[-p]" "[--permission-prompt-tool] [stdio]" "[--permission-mode] [acceptEdits]" \
         "[--allowedTools] [Bash,Read,Edit,Write,Glob,Grep,Task,Agent,AskUserQuestion]" "Bash(gh pr merge:*)" \
         "Bash(git push --force:*)" "Bash(git push origin main:*)" "[--append-system-prompt] [You are running as a HEADLESS lane"; do
  has "AN6 phase flag $f (the lane's own list)" "$pa" "$f"
done
has "AN6b --settings carries the relay hook" "$pa" "[--settings] [{\"hooks\":{\"PreToolUse\":[{\"matcher\":\"AskUserQuestion\",\"hooks\":[{\"type\":\"command\",\"command\":\"bash \\\"$S\\\" relay-hook\"}]}]"
hasnt "AN6c a fresh launch carries no --resume" "$pa" "[--resume]"
check "AN6d nothing written into the checkout's settings files (only the lane's own relay entry)" \
  "$(jq -c '[(.hooks.PreToolUse | length), (.hooks.PermissionRequest | length)]' "$L91/.claude/settings.local.json" 2>/dev/null):$(ls "$L91/.claude" | tr '\n' ' ')" "[1,1]:settings.local.json "
check "AN7 cwd = the run's checkout" "$(grep '^CWD' "$STUB_LOG" | tail -1)" "CWD $L91"
check "AN8 env: phase dir + the coordinator's run-lock session set" "$(grep '^PHASEENV' "$STUB_LOG" | tail -1)" "PHASEENV dir=$PHS lock=sess-coord"
has "AN8b env: ceiling 0, the runtime-identity vars unset" "$(grep '^ENV' "$STUB_LOG" | tail -1)" "CEIL=0 CC=unset PID=unset"
check "AN8c env: the coordinator's holder pin unset" "$(grep '^HOLDERENV' "$STUB_LOG" | tail -1)" "HOLDERENV unset"
has "AN9 the phase prompt is the session's first message" "$(grep '^STDIN' "$STUB_LOG" | tail -1)" "/loomwright:supervisor job: .supervisor/jobs/pending/x.md"
check "AN10 the hook (fired from --settings, in the phase env) defers" "$(grep '^HOOKOUT' "$STUB_LOG" | tail -1)" 'HOOKOUT {"hookSpecificOutput":{"hookEventName":"PreToolUse","permissionDecision":"defer"}}'
check "AN11 the question is recorded under the phase dir" \
  "$(jq -r '[.id, (.questions | length)] | map(tostring) | join(",")' "$PHS/inbox/questions/toolu_p1.json" 2>/dev/null)" "toolu_p1,1"
check "AN11b … and never in the lane inbox" "$(ls "$L91/.supervisor/inbox/questions" 2>/dev/null | tr '\n' ' ')" ""
check "AN11c phase dir files" "$(cd "$PHS" && for f in stream.log stdin.json session pid offset coordinator; do [ -s "$f" ] || printf 'missing:%s ' "$f"; done; cat session coordinator | tr '\n' ' ')" "sess-123 sess-coord "
out="$(run phase-wait "$RFL" supervisor --timeout 10)"; rc=$?
check "AN12 phase-wait ⇒ question (exit 5)" "$rc:$out" "5:phase-wait: question — toolu_p1 $PHS/inbox/questions/toolu_p1.json"

# AN13: the relay hook's phase branch, direct (a non-lane checkout: the primary)
PPD="$P/.supervisor/automate/$PARENT9.phase/drain"; mkdir -p "$PPD"
out="$(hook_in PreToolUse "$P" toolu_h1 "$QP" | LOOMWRIGHT_PHASE_DIR="$PPD" bash "$S" relay-hook)"
check "AN13 hook with a phase dir in a non-lane checkout ⇒ defer + question file" \
  "$(jq -r '.hookSpecificOutput.permissionDecision' <<<"$out"):$([ -s "$PPD/inbox/questions/toolu_h1.json" ] && echo file)" "defer:file"
awk '/# >>> phase-dir routing/ { skip = 1 } !skip { print } /# <<< phase-dir routing/ { skip = 0 }' "$SB" > "$MUT/automate-lanes.sh"
if [ -s "$MUT/automate-lanes.sh" ] && ! cmp -s "$SB" "$MUT/automate-lanes.sh" && bash -n "$MUT/automate-lanes.sh"; then
  out="$(hook_in PreToolUse "$P" toolu_h2 "$QP" | LOOMWRIGHT_PHASE_DIR="$PPD" bash "$MUT/automate-lanes.sh" relay-hook)"
  check "AN13b mutation (LOOMWRIGHT_PHASE_DIR branch deleted) ⇒ {} and no question file" \
    "$out:$([ -e "$PPD/inbox/questions/toolu_h2.json" ] && echo file || echo none)" "{}:none"
else bad "AN13b mutant not built"; fi
out="$(hook_in PreToolUse "$L91" toolu_h3 "$QP" | LOOMWRIGHT_PHASE_DIR="$T/not-a-phase-dir" bash "$S" relay-hook)"
check "AN13c a phase variable naming no phase dir ⇒ {}, nothing in the lane inbox" \
  "$out:$(ls "$L91/.supervisor/inbox/questions" 2>/dev/null | tr '\n' ' ')" "{}:"
out="$(hook_in PermissionRequest "$L91" toolu_h4 "$QP" | LOOMWRIGHT_PHASE_DIR="$PPD" bash "$S" relay-hook)"
check "AN13d a bundled call is still denied with a re-ask" "$(jq -r '.hookSpecificOutput.decision.behavior' <<<"$out")" deny

# AN14-AN17: phase-answer → the SAME session resumes → done
pans() { printf '%s' "$1" | bash "$S" phase-answer "$RFL" supervisor toolu_p1 "${@:2}" 2>&1; }
AFP="$PHS/inbox/answers/toolu_p1.json"
out="$(pans '{"answers":{"0":"Maybe"}}' --owner-command "$PHOWN")"; rc=$?
check "AN14 an unknown label is refused" "$rc:$(printf '%s' "$out" | grep -c '"Maybe" is not one of its options' | tr -d ' ')" "1:1"
out="$(pans '{"note":"your call"}' --owner-command "$PHOWN")"; check "AN14b a note alone is refused" "$?" 1
n1="$(claude_calls)"
out="$(pans '{"answers":{"0":"Proceed"}}')"; rc=$?
check "AN14c no --owner-command ⇒ BLOCKED exit 3, nothing written, no resume" \
  "$rc:$out:$([ -e "$AFP" ] && echo written || echo none):$(claude_calls)" "3:phase-answer: BLOCKED — supervisor — no owner command — need the owner:none:$n1"
HIN2="$(hook_in PreToolUse "$L91" toolu_p1 "$QP")"
printf '%s' '{"answers":{"0":"Maybe"}}' > "$T/an-bad.json"
out="$(pans '{"answers":{"0":"Proceed"}}' --owner-command "$PHOWN" --answered-by 'manager; rm')"; rc=$?
check "AN14f a malformed --answered-by ⇒ refused exit 1, nothing written" "$rc:$(printf '%s' "$out" | grep -c "phase-answer: refused — --answered-by" | tr -d ' '):$([ -e "$AFP" ] && echo written || echo none)" "1:1:none"
out="$(bash "$S" phase-answer "$RFL" supervisor toolu_p1 --answers-file "$T/an-bad.json" --owner-command "$PHOWN" </dev/null 2>&1)"; rc=$?
check "AN14d --answers-file is validated like stdin (an unknown label refused, nothing written)" "$rc:$(printf '%s' "$out" | grep -c '"Maybe" is not one of its options' | tr -d ' '):$([ -e "$AFP" ] && echo written || echo none)" "1:1:none"
out="$(bash "$S" phase-answer "$RFL" supervisor toolu_p1 --answer Proceed --answers-file "$T/an-bad.json" --owner-command "$PHOWN" </dev/null 2>&1)"; rc=$?
check "AN14e --answer with --answers-file ⇒ refused (phase-answer names itself)" "$rc:$(printf '%s' "$out" | grep -c 'phase-answer: refused — --answer and --answers-file are two answers' | tr -d ' ')" "1:1"
printf '%s' 'keep it small' > "$T/an-note.txt"
# AN15 takes the flag form, no pipe: a host gate that refuses pipes can answer a phase (the stdin form stays in AN14-AN14c)
out="$(STUB_HOOK_INPUT="$HIN2" bash "$S" phase-answer "$RFL" supervisor toolu_p1 --answer Proceed --note-file "$T/an-note.txt" --answered-by owner --owner-command "$PHOWN" </dev/null 2>&1)"; rc=$?
wait_gone "$L91"
check "AN15 a valid answer is accepted and resumes (exit 0)" "$rc:$(printf '%s' "$out" | grep -c '^phase-answer: resumed supervisor (pid [0-9]*, session sess-123) (after answer toolu_p1)' | tr -d ' ')" "0:1"
check "AN15b answer file (human, via phase-answer, note kept)" "$(jq -c '[.answers["Proceed with the plan?"], .note, .source, .via]' "$AFP")" '["Proceed","keep it small","human","phase-answer"]'
pa="$(grep '^ARGS' "$STUB_LOG" | tail -1)"
has "AN15c the resume carries --resume <the SAME session>" "$pa" "[--resume] [sess-123]"
has "AN15d … and the relay hook settings again" "$pa" "[--settings]"
check "AN15e … in the phase env, the coordinator session read back from the phase dir" "$(grep '^PHASEENV' "$STUB_LOG" | tail -1)" "PHASEENV dir=$PHS lock=sess-coord"
check "AN15f the re-fired hook answers with the owner's label + note" \
  "$(grep '^HOOKOUT' "$STUB_LOG" | tail -1 | sed 's/^HOOKOUT //' | jq -r '.hookSpecificOutput as $h | [$h.permissionDecision, $h.updatedInput.answers["Proceed with the plan?"], $h.updatedInput.annotations["Proceed with the plan?"].notes, $h.permissionDecisionReason] | join("|")')" \
  "allow|Proceed|keep it small|answered by the owner via automate-lanes.sh phase-answer"
cp "$AFP" "$T/an-owner.json"
an_told() { hso .additionalContext "$(hook_in PreToolUse "$L91" toolu_p1 "$QP" | LOOMWRIGHT_PHASE_DIR="$PHS" bash "$S" relay-hook)"; }
jq -c '.answered_by = "manager, auto mode"' "$T/an-owner.json" > "$AFP"
has "AN15g an answer another gave ⇒ the phase session is told so" "$(an_told)" "answered by manager, auto mode, not the owner, via automate-lanes.sh phase-answer"
jq -c 'del(.answered_by)' "$T/an-owner.json" > "$AFP"
has "AN15h nobody said who ⇒ the phase session is told it is not known" "$(an_told)" "who answered was not recorded"
cp "$T/an-owner.json" "$AFP"
out="$(run phase-wait "$RFL" supervisor --timeout 10)"; rc=$?
check "AN16a a result line but no result sidecar ⇒ died (exit 6), never done" "$rc:$out" \
  "6:phase-wait: died — the session ended without writing its result sidecar ($PHSC)"
printf 'SUPERVISOR_RESULT:\n  task_id: this-item\n' > "$PHSC"   # the phase session's own result block
out="$(run phase-wait "$RFL" supervisor --timeout 10)"; rc=$?
check "AN16 phase-wait ⇒ done, naming the session and the sidecar (exit 0)" "$rc:$out" \
  "0:phase-wait: done — session sess-123 result $L91/.supervisor/automate/$PARENT9-L1.supervisor-result.md"
out="$(pans '{"answers":{"0":"Stop"}}' --owner-command "$PHOWN")"; check "AN16b a second answer is refused" "$?" 1
check "AN17 the lane inbox stayed empty across the whole phase" "$(find "$L91/.supervisor/inbox" -type f 2>/dev/null | wc -l | tr -d ' ')" 0

# AN18-AN19: running (3) / already running / died (6)
STUB_MODE=sleep an_launch drain --owner-command "$PHOWN" --coordinator-session sess-coord -- '/loomwright:review-pr x' >/dev/null
out="$(run phase-wait "$RFL" drain --timeout 0)"; rc=$?
check "AN18 phase-wait on a live session ⇒ running (exit 3)" "$rc:$out" "3:phase-wait: running — session sess-123"
out="$(an_launch drain --owner-command "$PHOWN" --coordinator-session sess-coord -- x)"; rc=$?
check "AN18b a second launch of a running phase is refused" "$rc:$(printf '%s' "$out" | grep -c '^phase-launch: refused — drain — already running' | tr -d ' ')" "1:1"
kill -TERM "$(cut -f1 "$L91/.supervisor/automate/$PARENT9-L1.phase/drain/pid")" 2>/dev/null; wait_gone "$L91"
out="$(run phase-wait "$RFL" drain --timeout 5)"; rc=$?
check "AN18c a killed session ⇒ died (exit 6)" "$rc:$(printf '%s' "$out" | grep -c '^phase-wait: died — the session exited with no result line (died_at ' | tr -d ' ')" "6:1"
STUB_MODE=die an_launch launch-pad --owner-command "$PHOWN" --coordinator-session sess-coord -- x >/dev/null; wait_gone "$L91"
out="$(run phase-wait "$RFL" launch-pad --timeout 5)"; check "AN19 an exit with no result line ⇒ died (exit 6)" "$?" 6
out="$(run phase-wait "$RFL" launch-pad --timeout x)"; check "AN19b a non-numeric --timeout is a usage error" "$?" 1

# AN20: a lane spawn strips both phase variables (AC6) + one mutation each
n2="$(claude_calls)"
LOOMWRIGHT_RUN_LOCK_SESSION_ID=sess-coord LOOMWRIGHT_PHASE_DIR="$PHS" LOOMWRIGHT_LANE_RECHECK_S=0 \
  run lane-launch "$L92" --owner-command "$OWN" >/dev/null; wait_gone "$L92"
check "AN20 lane env: neither phase variable reaches a lane" "$(claude_calls):$(grep '^PHASEENV' "$STUB_LOG" | tail -1)" "$((n2 + 1)):PHASEENV dir=unset lock=unset"
for v in LOOMWRIGHT_RUN_LOCK_SESSION_ID LOOMWRIGHT_PHASE_DIR; do
  sed "s/-u $v\\([ )]\\)/\\1/" "$SB" > "$MUT/automate-lanes.sh"
  if [ -s "$MUT/automate-lanes.sh" ] && ! cmp -s "$SB" "$MUT/automate-lanes.sh" && bash -n "$MUT/automate-lanes.sh"; then
    LOOMWRIGHT_RUN_LOCK_SESSION_ID=sess-coord LOOMWRIGHT_PHASE_DIR="$PHS" LOOMWRIGHT_LANE_RECHECK_S=0 \
      bash "$MUT/automate-lanes.sh" lane-launch "$L92" --owner-command "$OWN" >/dev/null 2>&1; wait_gone "$L92"
    case "$v" in LOOMWRIGHT_RUN_LOCK_SESSION_ID) want="lock=sess-coord" ;; *) want="dir=$PHS" ;; esac
    has "AN20b mutation (-u $v dropped from envu) ⇒ the stub's env shows it" "$(grep '^PHASEENV' "$STUB_LOG" | tail -1)" "$want"
  else bad "AN20b mutant for $v not built"; fi
done

# AN21: a finished session whose result line is followed by more output than a pipe holds is NOT died (wave 7, lane
# L22: the wrapper's `tail | grep -q` under pipefail exited 141 when grep's early exit SIGPIPEd tail — a false .died,
# phase-wait exit 6 on a Supervisor phase that had opened its PR). The mutant restores that line and must write .died
PHD="$L91/.supervisor/automate/$PARENT9-L1.phase/launch-pad"; PHDS="$L91/.supervisor/automate/$PARENT9-L1.launch-pad-result.md"
STUB_MODE=flood an_launch launch-pad --owner-command "$PHOWN" --coordinator-session sess-coord -- x >/dev/null; wait_gone "$L91"
check "AN21 fixture: the result line is early in a stream larger than a pipe" \
  "$([ "$(grep -n '"type":"result"' "$PHD/stream.log" | tail -1 | cut -d: -f1)" -lt 5 ] && [ "$(wc -c < "$PHD/stream.log")" -gt 1000000 ] && echo ok)" ok
check "AN21b no .died marker for a session that wrote its result line" "$([ -e "$PHD/.died" ] && echo died || echo none)" none
printf 'LAUNCH_PAD_RESULT:\n  status: saved\n' > "$PHDS"
out="$(run phase-wait "$RFL" launch-pad --timeout 5)"; rc=$?
check "AN21c … and phase-wait reads it done (exit 0)" "$rc:$out" "0:phase-wait: done — session sess-123 result $PHDS"
# the old line is assembled from pieces (the pipe character in p) so this file never holds a literal pipe into
# grep -q itself — test-no-pipefail-grep-q.sh gates exactly that shape
awk -v q="'" -v p='|' '
  index($0, p " grep -c " q "\"type\": *\"result\"" q) { print "  if ! tail -c +\"$((off + 1))\" \"$log\" 2>/dev/null " p " grep -q " q "\"type\": *\"result\"" q "; then printf " q "died_at\\t%s\\nexit\\t%s\\n" q " \"$(now_utc)\" \"$rc\" > \"$died\"; fi"; skip = 1; next }
  skip && index($0, "case \"$n\" in") { skip = 0; next }
  { print }' "$SB" > "$MUT/automate-lanes.sh"
if [ -s "$MUT/automate-lanes.sh" ] && ! cmp -s "$SB" "$MUT/automate-lanes.sh" && bash -n "$MUT/automate-lanes.sh" \
   && grep -qF 'if ! tail -c +"$((off + 1))" "$log"' "$MUT/automate-lanes.sh"; then
  STUB_MODE=flood bash "$MUT/automate-lanes.sh" phase-launch "$RFL" launch-pad --owner-command "$PHOWN" --coordinator-session sess-coord -- x >/dev/null 2>&1; wait_gone "$L91"
  check "AN21d mutation (the old tail-into-grep -q pipe under pipefail) ⇒ the same stream writes a false .died (exit 0)" \
    "$(sed -n 's/^exit\t//p' "$PHD/.died" 2>/dev/null)" 0
else bad "AN21d mutant not built"; fi

# AN22 (af/39e AC15/AC16): phase-launch registers ONE `phase` entry for the phase wrapper, after the alive loop; the
# registration never invokes the stub claude; an unwritable registry changes neither the exit nor the output; a
# bundle copy minus phase.sh's ONE registration line registers nothing (beside an unmutated copy that does)
# phase_entries: the wrapper's entries (no owner_pid); phase_sessions: the session entry the wrapper writes (AN22e/f)
phase_entries() { { cat "$1"/*.json 2>/dev/null || true; } | jq -c -s '[.[] | select(.kind == "phase" and .owner_pid == null)]' 2>/dev/null; }
phase_sessions() { { cat "$1"/*.json 2>/dev/null || true; } | jq -c -s '[.[] | select(.kind == "phase" and .owner_pid != null)]' 2>/dev/null; }
PHDR="$L91/.supervisor/automate/$PARENT9-L1.phase/drain"
phase_reg_launch() { # <script> <registry dir> — a sleeping drain phase through <script>, then TERMed; sets PRL_OUT PRL_RC PRL_PID PRL_CLS PRL_SCLS
  PRL_OUT="$(STUB_MODE=sleep LOOMWRIGHT_PROC_REGISTRY_DIR="$2" bash "$1" phase-launch "$RFL" drain --owner-command "$PHOWN" --coordinator-session sess-coord -- '/loomwright:review-pr x' 2>&1)"; PRL_RC=$?
  PRL_PID="$(cut -f1 "$PHDR/pid" 2>/dev/null)"
  # the session registration is backgrounded with a bounded --expect wait: settle on it (bounded) before reading
  i=0; while [ "$(phase_sessions "$2" | jq length)" = 0 ] && [ "$i" -lt 40 ]; do sleep 0.1; i=$((i + 1)); done
  PRL_CLS="$(LOOMWRIGHT_PROC_REGISTRY_DIR="$2" bash "$HERE/proc-registry.sh" list | awk -F'\t' -v p="$PRL_PID" '$3 == p { print $5 }')"
  PRL_SCLS="$(LOOMWRIGHT_PROC_REGISTRY_DIR="$2" bash "$HERE/proc-registry.sh" list | awk -F'\t' -v p="$(phase_sessions "$2" | jq -r '.[0].pid // empty')" '$3 == p { print $5 }')"
  kill -TERM "$PRL_PID" 2>/dev/null; wait_gone "$L91"
}
n3="$(claude_calls)"
phase_reg_launch "$S" "$T/procs-phase"
check "AN22 phase-launch registers ONE phase entry: pid = the phase wrapper, the run file, the phase in purpose, the 6h default cap" \
  "$PRL_RC|$(phase_entries "$T/procs-phase" | jq -r '[length, (.[0].pid | tostring), .[0].runfile, ((.[0].purpose // "") | test("drain")), (.[0].max_lifetime_s | tostring)] | map(tostring) | join("|")')" \
  "0|1|$PRL_PID|$RFL|true|21600"
check "AN22b … hashed after the exec (the live wrapper classified running); the registration invoked no claude" "$PRL_CLS:$(claude_calls)" "running:$((n3 + 1))"
PH_OUT_OK="$(printf '%s\n' "$PRL_OUT" | sed 's/pid [0-9][0-9]*/pid N/')"
: > "$T/procs-phase-not-a-dir"
phase_reg_launch "$S" "$T/procs-phase-not-a-dir"
check "AN22c an unwritable registry still launches: exit and output unchanged" "$PRL_RC|$(printf '%s\n' "$PRL_OUT" | sed 's/pid [0-9][0-9]*/pid N/')" "0|$PH_OUT_OK"
pm_count="$(grep -c 'proc-registry.sh" register --pid "$pid" --kind phase' "$SB" | tr -d ' ')"
mkdir -p "$T/preg-ok" "$T/preg-mut"; ln -sf "$HERE/proc-registry.sh" "$T/preg-ok/proc-registry.sh"; ln -sf "$HERE/proc-registry.sh" "$T/preg-mut/proc-registry.sh"
cp "$SB" "$T/preg-ok/automate-lanes.sh"
grep -v 'proc-registry.sh" register --pid "$pid" --kind phase' "$SB" > "$T/preg-mut/automate-lanes.sh"
if [ "$pm_count" = 1 ] && [ -s "$T/preg-mut/automate-lanes.sh" ] && ! cmp -s "$SB" "$T/preg-mut/automate-lanes.sh" && bash -n "$T/preg-mut/automate-lanes.sh"; then
  phase_reg_launch "$T/preg-ok/automate-lanes.sh" "$T/procs-phase-ok"
  phase_reg_launch "$T/preg-mut/automate-lanes.sh" "$T/procs-phase-mut"
  check "AN22d mutation control: the unmutated bundle copy registers one phase entry, the copy minus the registration line none" \
    "$(phase_entries "$T/procs-phase-ok" | jq length):$(phase_entries "$T/procs-phase-mut" | jq length)" "1:0"
else bad "AN22d phase-registration mutant not built (registration lines in the bundle: $pm_count)"; fi
# AN22e/f (af/39e review 2): the _lane-run wrapper registers the phase's headless session as a SECOND phase entry —
# owner = the wrapper, repo = the checkout, hashed after env's exec (running); a bundle copy minus launch.sh's ONE
# registration call line (the _lanes_register helper's, which the session registration goes through) registers no
# session entry, while phase.sh's own line still writes the wrapper entry
phase_reg_launch "$S" "$T/procs-psess"
check "AN22e the wrapper registers its phase session: ONE phase entry, owner_pid = the wrapper, repo = the checkout, running" \
  "$(phase_sessions "$T/procs-psess" | jq -r '[length, (.[0].owner_pid | tostring), .[0].repo] | map(tostring) | join("|")')|$PRL_SCLS" \
  "1|$PRL_PID|$(phase_entries "$T/procs-psess" | jq -r '.[0].repo')|running"
ps_count="$(grep -c 'proc-registry.sh" register "$@"' "$SB" | tr -d ' ')"
mkdir -p "$T/psreg-mut"; ln -sf "$HERE/proc-registry.sh" "$T/psreg-mut/proc-registry.sh"
grep -v 'proc-registry.sh" register "$@"' "$SB" > "$T/psreg-mut/automate-lanes.sh"
if [ "$ps_count" = 1 ] && [ -s "$T/psreg-mut/automate-lanes.sh" ] && ! cmp -s "$SB" "$T/psreg-mut/automate-lanes.sh" && bash -n "$T/psreg-mut/automate-lanes.sh"; then
  phase_reg_launch "$T/psreg-mut/automate-lanes.sh" "$T/procs-psess-mut"
  check "AN22f mutation control: the copy minus launch.sh's registration call line writes the phase wrapper entry but no session entry" \
    "$(phase_entries "$T/procs-psess-mut" | jq length):$(phase_sessions "$T/procs-psess-mut" | jq length)" "1:0"
else bad "AN22f session-registration mutant not built (session registration lines in the bundle: $ps_count)"; fi

# AN23: the init line lands AFTER phase-launch's bounded init wait (it follows the SessionStart hooks in a real
# session). phase-launch then has no id, but phase-wait's running line must still name the session — read lazily
# from the log after the spawn offset and cached — never `unknown` for the whole phase. The mutant reverts
# _lanes_phase_sid to the session-file-only read and must say `unknown`.
an23_launch() { # <script> — a sleeping drain whose init line arrives 2 s late against a 1 s init wait
  STUB_MODE=sleep STUB_INIT_DELAY_S=2 LOOMWRIGHT_LANES_INIT_WAIT_S=1 bash "$1" phase-launch "$RFL" drain --owner-command "$PHOWN" --coordinator-session sess-coord -- '/loomwright:review-pr x' 2>&1
}
an23_settle() { local i=0; while ! grep -q '"subtype":"init"' "$PHDR/stream.log" 2>/dev/null && [ "$i" -lt 50 ]; do sleep 0.1; i=$((i + 1)); done; }
out="$(an23_launch "$S")"
check "AN23 fixture: the init line missed phase-launch's wait (session unknown, no session file)" \
  "$(printf '%s' "$out" | grep -c 'session unknown' | tr -d ' '):$([ -e "$PHDR/session" ] && echo file || echo none)" "1:none"
an23_settle
out="$(run phase-wait "$RFL" drain --timeout 1)"; rc=$?
check "AN23b phase-wait's running line names the late session id (exit 3)" "$rc:$out" "3:phase-wait: running — session sess-123"
check "AN23c … and caches it in the phase dir's session file" "$(sed -n 1p "$PHDR/session" 2>/dev/null)" sess-123
kill -TERM "$(cut -f1 "$PHDR/pid")" 2>/dev/null; wait_gone "$L91"
grep -v '_lanes_scan_init "$PH_LOG" "$off"' "$SB" > "$MUT/automate-lanes.sh"
if [ -s "$MUT/automate-lanes.sh" ] && ! cmp -s "$SB" "$MUT/automate-lanes.sh" && bash -n "$MUT/automate-lanes.sh"; then
  an23_launch "$MUT/automate-lanes.sh" >/dev/null; an23_settle
  check "AN23d mutation (no lazy log read) ⇒ the running line says unknown" \
    "$(bash "$MUT/automate-lanes.sh" phase-wait "$RFL" drain --timeout 1 2>&1)" "phase-wait: running — session unknown"
  kill -TERM "$(cut -f1 "$PHDR/pid")" 2>/dev/null; wait_gone "$L91"
else bad "AN23d mutant not built"; fi

# AN24-AN31 (pr-claim 03): every session the engine starts carries the run's claim holder in its env — a phase
# session the run file's `claim_holder:`, a lane its OWN holder (the coordinator's never) — and no command prefix;
# the claim's other settings travel by plain inheritance. They are core settings (docs/PR_CLAIM.md), so this file
# names them: the on-park hook (given per call), the trusted bots (set) and the lease (left unset).
CLM_SH="$HERE/pr-claim.sh"
CLM_HOOK=LOOMWRIGHT_CLAIM_ON_PARK; CLM_BOTS=LOOMWRIGHT_CLAIM_TRUSTED_BOTS; CLM_LEASE=LOOMWRIGHT_CLAIM_LEASE_MIN
check "AN24 fixture: the core claim helper documents the three settings it reads" \
  "$(grep -c -e "$CLM_HOOK" -e "$CLM_BOTS" -e "$CLM_LEASE" "$CLM_SH" | awk '$1 >= 3 { print "ok" }')" ok
CLM_NAMES="$T/claim-env-names"; printf '%s\n' "$CLM_HOOK" "$CLM_BOTS" "$CLM_LEASE" > "$CLM_NAMES"
CLB="$T/claimbin"; CLM_LOG="$T/claim.log"; mkdir -p "$CLB"; : > "$CLM_LOG"
CLM_COORD="loomwright@coord-host/coordinator-run"
# the coordinator's env: its own holder and the claim's settings — every setting first unset (an ambient one never
# leaks in), the lease left so; the hook setting is given per call (clm_env <value|-> , - = unset)
clm_env() { CLM_ENV=(-u "$CLM_HOOK" -u "$CLM_BOTS" -u "$CLM_LEASE" "LOOMWRIGHT_CLAIM_HOLDER=$CLM_COORD" "$CLM_BOTS=lw-studio[bot]" STUB_ENV_NAMES="$CLM_NAMES")
  [ "$1" = - ] || CLM_ENV+=("$CLM_HOOK=$1"); }
clm_env "$CLB/park-hook"
CLM_WANT_SET="$CLM_HOOK=$CLB/park-hook $CLM_BOTS=lw-studio[bot] $CLM_LEASE=unset"
clm_setenv() { grep '^SETENV ' "$STUB_LOG" | tail -n 3 | sed 's/^SETENV //' | tr '\n' ' ' | sed 's/ $//'; }
clm_claimenv() { grep '^CLAIMENV ' "$STUB_LOG" | tail -n 1; }

# AN25-AN26: phase-launch — the run file's claim_holder in the phase env (a prompt never carries it); no line ⇒ the
# env is today's (the coordinator's inherited); the settings are inherited unchanged, an unset one stays unset
RFC="$P/.supervisor/automate/automate-2026-11-29-100000.md"; RFN="$P/.supervisor/automate/automate-2026-11-29-100100.md"
CLM_RUNH="loomwright@an-host/automate-2026-11-29-100000"
printf '# Automate Run: automate-2026-11-29-100000\n\n## Run Config\n- mode: sequential\n- claim_holder: %s\n\n## Progress\n' "$CLM_RUNH" > "$RFC"
printf '# Automate Run: automate-2026-11-29-100100\n\n## Run Config\n- mode: sequential\n\n## Progress\n' > "$RFN"
n4="$(claude_calls)"
env "${CLM_ENV[@]}" bash "$S" phase-launch "$RFC" drain --owner-command "$PHOWN" --coordinator-session sess-coord -- '/loomwright:review-pr x' >/dev/null 2>&1; wait_gone "$P"
check "AN25 phase env: LOOMWRIGHT_CLAIM_HOLDER is the run file's claim_holder, not the coordinator's" "$(claude_calls):$(clm_claimenv)" "$((n4 + 1)):CLAIMENV $CLM_RUNH"
check "AN25b … the claim's settings inherited with the same values (an unset one stays unset)" "$(clm_setenv)" "$CLM_WANT_SET"
hasnt "AN25c … and no holder command prefix in the session's prompt" "$(grep '^STDIN' "$STUB_LOG" | tail -1)" "LOOMWRIGHT_CLAIM_HOLDER"
clm_env -
env "${CLM_ENV[@]}" bash "$S" phase-launch "$RFN" drain --owner-command "$PHOWN" --coordinator-session sess-coord -- '/loomwright:review-pr x' >/dev/null 2>&1; wait_gone "$P"
check "AN26 a run file with no claim_holder ⇒ the env is today's (the coordinator's holder inherited)" "$(clm_claimenv)" "CLAIMENV $CLM_COORD"
has "AN26b the hook setting unset in the coordinator ⇒ the phase env has none" "$(clm_setenv)" "$CLM_HOOK=unset"
clm_env "$CLB/park-hook"
# mutation (Pin mutations: the phase spawn's LOOMWRIGHT_CLAIM_HOLDER= env word deleted) ⇒ the coordinator's reaches it
awk 'skip { skip = 0; next } { print } index($0, "_lanes_rc_claim_holder \"$PH_AUTO/") { skip = 1 }' "$SB" > "$MUT/automate-lanes.sh"
if [ -s "$MUT/automate-lanes.sh" ] && ! cmp -s "$SB" "$MUT/automate-lanes.sh" && bash -n "$MUT/automate-lanes.sh" \
   && [ "$(grep -c 'envu+=("LOOMWRIGHT_CLAIM_HOLDER=$ch")' "$MUT/automate-lanes.sh")" = "$(( $(grep -c 'envu+=("LOOMWRIGHT_CLAIM_HOLDER=$ch")' "$SB") - 1 ))" ]; then
  env "${CLM_ENV[@]}" bash "$MUT/automate-lanes.sh" phase-launch "$RFC" drain --owner-command "$PHOWN" --coordinator-session sess-coord -- '/loomwright:review-pr x' >/dev/null 2>&1; wait_gone "$P"
  check "AN26m mutation (the phase spawn's holder env word deleted) ⇒ the coordinator's holder reaches the phase" "$(clm_claimenv)" "CLAIMENV $CLM_COORD"
else bad "AN26m phase holder mutant not built"; fi

# AN27-AN30: lane-launch — each lane its OWN holder (`pr-claim.sh holder --run-id <its run id>`, the coordinator's
# unset), in scope only; out of scope the coordinator's is stripped and none set; a --resume-run re-uses the lane run
# file's claim_holder. In scope = the lane clone's origin on github.com under an owner the claim scope lists.
CLM_URL="https://github.com/claimtest/lanes-x.git"; CLM_O1="$(git -C "$L91" remote get-url origin)"; CLM_O2="$(git -C "$L92" remote get-url origin)"
clm_scope() { git -C "$L91" remote set-url origin "$1"; git -C "$L92" remote set-url origin "$2"; }
clm_lane() { # <script> <lane dir> [extra env…] — one in-scope-capable lane launch from a coordinator env holding its own holder
  local sc="$1" ld="$2"; shift 2
  env "${CLM_ENV[@]}" LOOMWRIGHT_CLAIM_OWNERS=claimtest LOOMWRIGHT_LANE_RECHECK_S=0 "$@" bash "$sc" lane-launch "$ld" --owner-command "$OWN" >/dev/null 2>&1
  wait_gone "$ld"
}
CLM_W1="$(env -u LOOMWRIGHT_CLAIM_HOLDER bash "$CLM_SH" holder --run-id "$PARENT9-L1" 2>/dev/null)"
CLM_W2="$(env -u LOOMWRIGHT_CLAIM_HOLDER bash "$CLM_SH" holder --run-id "$PARENT9-L2" 2>/dev/null)"
check "AN27 fixture: the two lanes' generated holders are valid and differ" \
  "$(case "$CLM_W1:$CLM_W2" in loomwright@*/"$PARENT9"-L1:loomwright@*/"$PARENT9"-L2) echo ok ;; esac)" ok
clm_scope "$CLM_URL" "$CLM_URL"
clm_lane "$S" "$L91"; c1="$(clm_claimenv)"; s1="$(clm_setenv)"
clm_lane "$S" "$L92"; c2="$(clm_claimenv)"
check "AN27b two lanes of one wave: each lane's env carries its OWN holder, never the coordinator's" "$c1|$c2" "CLAIMENV $CLM_W1|CLAIMENV $CLM_W2"
check "AN27c … the claim's settings inherited with the same values" "$s1" "$CLM_WANT_SET"
# mutation (Pin mutations: `-u LOOMWRIGHT_CLAIM_HOLDER` deleted in launch.sh) ⇒ the coordinator's holder reaches both
sed 's/ -u LOOMWRIGHT_CLAIM_HOLDER//g' "$SB" > "$MUT/automate-lanes.sh"
# the mutant runs from $MUT, and its launcher asks the claim helper beside it (with the two libs it sources)
for f in pr-claim.sh run-watched-lib.sh net-transient.sh; do ln -sfn "$HERE/$f" "$MUT/$f"; done
if [ -s "$MUT/automate-lanes.sh" ] && ! cmp -s "$SB" "$MUT/automate-lanes.sh" && bash -n "$MUT/automate-lanes.sh"; then
  clm_lane "$MUT/automate-lanes.sh" "$L91"; m1="$(clm_claimenv)"
  clm_lane "$MUT/automate-lanes.sh" "$L92"; m2="$(clm_claimenv)"
  check "AN27m mutation (-u LOOMWRIGHT_CLAIM_HOLDER deleted) ⇒ the coordinator's holder reaches both lanes" "$m1|$m2" "CLAIMENV $CLM_COORD|CLAIMENV $CLM_COORD"
else bad "AN27m lane holder mutant not built"; fi
rm -f "$MUT/pr-claim.sh" "$MUT/run-watched-lib.sh" "$MUT/net-transient.sh"
RFL2="$L92/.supervisor/automate/$PARENT9-L2.md"; mkdir -p "${RFL2%/*}"
printf '# Automate Run: %s-L2 — reqs/a.md\n\n## Run Config\n- mode: sequential\n- claim_holder: loomwright@an-recorded/%s-L2\n\n## Progress\n' "$PARENT9" "$PARENT9" > "$RFL2"
env "${CLM_ENV[@]}" LOOMWRIGHT_CLAIM_OWNERS=claimtest LOOMWRIGHT_LANE_RECHECK_S=0 bash "$S" lane-launch "$L92" --owner-command "$OWN" --resume-run "$PARENT9-L2" >/dev/null 2>&1; wait_gone "$L92"
check "AN28 a --resume-run re-uses the lane run file's claim_holder" "$(grep '^ARGS' "$STUB_LOG" | tail -1 | grep -c '\[--resume\]' | tr -d ' '):$(clm_claimenv)" "1:CLAIMENV loomwright@an-recorded/$PARENT9-L2"
rm -f "$RFL2"
clm_scope "$CLM_O1" "$CLM_O2"
clm_lane "$S" "$L92"
check "AN29 out of the claim scope (a non-GitHub origin) ⇒ the coordinator's holder is stripped and none set" "$(clm_claimenv)" "CLAIMENV unset"
check "AN29b … the settings still inherited" "$(clm_setenv)" "$CLM_WANT_SET"

# AN30-AN31: a lane's gate PARK — the session (the stub standing in for its driver) runs the claim helper's park in
# the env its launch gave it: the on-park hook the coordinator's setting named runs as the LANE's holder, with the
# PR's head and the gate's reason as env words. With the hook setting unset in the coordinator the lane's park runs
# no hook: it releases and labels (handover=skipped reason=no_hook). Stubs: a claim gh (head read, comments, labels)
# and the hook, which logs its env words, argv count, stdin and the session's holder env.
cat > "$CLB/claim-gh" <<'GH'
#!/usr/bin/env bash
printf 'gh %s\n' "$*" >> "${CLM_LOG:?}"
if [ "${1:-}" = pr ] && [ "${2:-}" = view ]; then printf '{"headRefOid":"0123456789abcdef0123456789abcdef01234567"}\n'; exit 0; fi
echo '[]'
GH
cat > "$CLB/park-hook" <<'HOOK'
#!/usr/bin/env bash
printf 'hook holder=%s repo=%s pr=%s head=%s reason=%s argc=%s stdin=%s env-holder=%s\n' "${holder-unset}" "${repo-unset}" \
  "${pr-unset}" "${head-unset}" "${reason-unset}" "$#" "$(cat)" "${LOOMWRIGHT_CLAIM_HOLDER-unset}" >> "${CLM_LOG:?}"
printf '{"ok": true}\n'
HOOK
chmod +x "$CLB/claim-gh" "$CLB/park-hook"
CLM_PR="https://github.com/claimtest/lanes-x/pull/7"
clm_park() { # <hook setting value|-> — L91 launched in scope; its session parks PR 7 at its gate
  : > "$CLM_LOG"; clm_env "$1"
  clm_lane "$S" "$L91" PATH="$CLB:$PATH" CLM_LOG="$CLM_LOG" LOOMWRIGHT_GH_BIN="$CLB/claim-gh" LOOMWRIGHT_CLAIM_WATCHDOG_S=5 \
    STUB_PARK_PR="$CLM_PR" STUB_PARK_SH="$CLM_SH" STUB_PARK_REASON="checks pending (ci red)"
}
clm_scope "$CLM_URL" "$CLM_O2"
clm_park "$CLB/park-hook"
check "AN30 lane gate PARK: the park in the lane's env runs the inherited on-park hook, which takes the PR over" \
  "$(grep '^PARKOUT' "$STUB_LOG" | tail -1)" "PARKOUT released parked=added handover=done"
has "AN30b … the lane's launch env carried the hook and trusted-bots settings" "$(clm_setenv)" "$CLM_HOOK=$CLB/park-hook $CLM_BOTS=lw-studio[bot]"
check "AN30c … the hook ran once, as the LANE's holder (its holder env word and the session's holder env)" \
  "$(grep -c '^hook ' "$CLM_LOG" | tr -d ' '):$(grep '^hook ' "$CLM_LOG" | grep -cF " holder=$CLM_W1 " | tr -d ' '):$(grep '^hook ' "$CLM_LOG" | sed -n 's/.* env-holder=//p')" \
  "1:1:$CLM_W1"
check "AN30d … its other env words name the repo, the PR, the head read and the gate's reason; no argv, nothing on stdin" \
  "$(grep '^hook ' "$CLM_LOG" | sed -n 's/.* repo=\(.*\) env-holder=.*/\1/p')" \
  "claimtest/lanes-x pr=7 head=0123456789abcdef0123456789abcdef01234567 reason=checks pending (ci red) argc=0 stdin="
clm_park -
has "AN31 the hook setting unset in the coordinator ⇒ the lane env has none" "$(clm_setenv)" "$CLM_HOOK=unset"
check "AN31b … and the lane's park runs no hook: it releases, then labels (handover=skipped reason=no_hook)" \
  "$(grep '^PARKOUT' "$STUB_LOG" | tail -1):$(grep -c '^hook ' "$CLM_LOG" | tr -d ' '):$(grep -c '^gh pr view' "$CLM_LOG" | tr -d ' ')" \
  "PARKOUT released parked=added handover=skipped reason=no_hook:0:0"
clm_env "$CLB/park-hook"; clm_scope "$CLM_O1" "$CLM_O2"

# AN32-AN37 (usage budget A5): every session the engine spawns carries the two spawn markers as NAME=VALUE env words —
# LOOMWRIGHT_UNATTENDED (its kind: launch-pad | automate) and LOOMWRIGHT_RUN_ID (the COORDINATOR run's id, from
# durable state: a phase the run file's own id, or lane.json's parent_run_id inside a lane; a lane its parent_run_id).
# Every launch runs from a launcher env that carries FOREIGN marker values (and LOOMWRIGHT_BUDGET=off, AC21), so a
# marker read from the inherited env instead of the durable state reads foreign here. The stub logs both through
# STUB_ENV_NAMES (one SETENV line each, in the names file's order).
MK_NAMES="$T/marker-env-names"; printf '%s\n' LOOMWRIGHT_RUN_ID LOOMWRIGHT_UNATTENDED > "$MK_NAMES"
MK_FOREIGN=(LOOMWRIGHT_RUN_ID=automate-foreign-run LOOMWRIGHT_UNATTENDED=foreign-kind LOOMWRIGHT_BUDGET=off STUB_ENV_NAMES="$MK_NAMES")
mk_seen() { grep '^SETENV ' "$STUB_LOG" | tail -n 2 | sed 's/^SETENV //' | tr '\n' ' ' | sed 's/ $//'; }
mk_phase() { # <script> <runfile> <phase> <checkout> — one phase launch from the foreign launcher env
  env "${MK_FOREIGN[@]}" bash "$1" phase-launch "$2" "$3" --owner-command "$PHOWN" --coordinator-session sess-coord -- "/loomwright:x $3" >/dev/null 2>&1
  wait_gone "$4"
}
mk_lane() { # <script> <lane dir> — one fresh lane launch from the foreign launcher env
  env "${MK_FOREIGN[@]}" LOOMWRIGHT_LANE_RECHECK_S=0 bash "$1" lane-launch "$2" --owner-command "$OWN" >/dev/null 2>&1
  wait_gone "$2"
}
MK_RUNC="automate-2026-11-29-100000"   # RFC's own run id (a sequential run in the primary: no lane.json)
n5="$(claude_calls)"
mk_phase "$S" "$RFC" launch-pad "$P"; mk_lp="$(claude_calls):$(mk_seen)"
mk_phase "$S" "$RFC" supervisor "$P"; mk_sv="$(mk_seen)"
mk_phase "$S" "$RFC" drain "$P"; mk_dr="$(mk_seen)"
mk_phase "$S" "$RFC" drain "$P"; mk_fx="$(claude_calls):$(mk_seen)"   # the fix-now re-drain: a second drain launch
check "AN32 launch-pad phase: LOOMWRIGHT_RUN_ID = the run file's own id, LOOMWRIGHT_UNATTENDED=launch-pad (foreign env ignored)" \
  "$mk_lp" "$((n5 + 1)):LOOMWRIGHT_RUN_ID=$MK_RUNC LOOMWRIGHT_UNATTENDED=launch-pad"
check "AN32b supervisor phase: the run's id, kind automate" "$mk_sv" "LOOMWRIGHT_RUN_ID=$MK_RUNC LOOMWRIGHT_UNATTENDED=automate"
check "AN32c drain phase: the run's id, kind automate" "$mk_dr" "LOOMWRIGHT_RUN_ID=$MK_RUNC LOOMWRIGHT_UNATTENDED=automate"
check "AN32d the fix-now re-drain (a second drain launch): the run's id, kind automate" "$mk_fx" "$((n5 + 4)):LOOMWRIGHT_RUN_ID=$MK_RUNC LOOMWRIGHT_UNATTENDED=automate"
hasnt "AN32e … and no marker as a command prefix in the session's prompt" "$(grep '^STDIN' "$STUB_LOG" | tail -1)" "LOOMWRIGHT_"
# a lane's phase (RFL: the lane L1's own run file) carries the COORDINATOR's id — lane.json's parent_run_id
mk_phase "$S" "$RFL" supervisor "$L91"
check "AN33 a lane's phase: LOOMWRIGHT_RUN_ID = lane.json's parent_run_id (the coordinator's), never the lane's own run id" \
  "$(mk_seen)" "LOOMWRIGHT_RUN_ID=$PARENT9 LOOMWRIGHT_UNATTENDED=automate"
# a lane session: the coordinator's id (lane.json parent_run_id), kind automate; the lane's own run id is unchanged
n6="$(claude_calls)"
mk_lane "$S" "$L92"
check "AN34 lane-launch: LOOMWRIGHT_RUN_ID = the coordinator's run id, LOOMWRIGHT_UNATTENDED=automate" \
  "$(claude_calls):$(mk_seen)" "$((n6 + 1)):LOOMWRIGHT_RUN_ID=$PARENT9 LOOMWRIGHT_UNATTENDED=automate"
check "AN34b … the lane's own run id in lane.json is unchanged" "$(jq -r '.run_id' "$L92/.supervisor/lane.json")" "$PARENT9-L2"
hasnt "AN34c … and no marker in the command the lane receives" "$(grep '^STDIN' "$STUB_LOG" | tail -1)" "LOOMWRIGHT_"
# AN35: a launcher env built with env -i and an explicit whitelist (no marker at all, no budget setting) still sets both
env -i HOME="$HOME" PATH="$PATH" TMPDIR="${TMPDIR:-/tmp}" GIT_CONFIG_NOSYSTEM=1 LOOMWRIGHT_DESKTOP_NOTIFICATIONS=0 \
  STUB_LOG="$STUB_LOG" STUB_HOLD="$STUB_HOLD" STUB_ENV_NAMES="$MK_NAMES" LOOMWRIGHT_LANES_INIT_WAIT_S=5 \
  bash "$S" phase-launch "$RFC" drain --owner-command "$PHOWN" --coordinator-session sess-coord -- '/loomwright:x clean' >/dev/null 2>&1; wait_gone "$P"
check "AN35 a clean (env -i) launcher env: both markers still set from the run file" "$(mk_seen)" "LOOMWRIGHT_RUN_ID=$MK_RUNC LOOMWRIGHT_UNATTENDED=automate"
# AN36: one mutation control per marker word (each gated: the line occurs once in the bundle, the mutant differs, bash -n)
mk_mutant() { # <fixed-string line to delete> — $MUT/automate-lanes.sh = $SB minus that ONE line; 0 when built
  [ "$(grep -cF "$1" "$SB")" = 1 ] || return 1
  grep -vF "$1" "$SB" > "$MUT/automate-lanes.sh"
  [ -s "$MUT/automate-lanes.sh" ] && ! cmp -s "$SB" "$MUT/automate-lanes.sh" && bash -n "$MUT/automate-lanes.sh"
}
if mk_mutant 'envu+=("LOOMWRIGHT_UNATTENDED=$ph_kind")'; then
  mk_phase "$MUT/automate-lanes.sh" "$RFC" supervisor "$P"
  check "AN36 mutation (the phase spawn's LOOMWRIGHT_UNATTENDED word deleted) ⇒ the launcher's foreign kind reaches the phase" \
    "$(mk_seen)" "LOOMWRIGHT_RUN_ID=$MK_RUNC LOOMWRIGHT_UNATTENDED=foreign-kind"
else bad "AN36 phase kind mutant not built"; fi
if mk_mutant 'envu+=("LOOMWRIGHT_RUN_ID=$ph_run")'; then
  mk_phase "$MUT/automate-lanes.sh" "$RFC" drain "$P"
  check "AN36b mutation (the phase spawn's LOOMWRIGHT_RUN_ID word deleted) ⇒ the launcher's foreign run id reaches the phase" \
    "$(mk_seen)" "LOOMWRIGHT_RUN_ID=automate-foreign-run LOOMWRIGHT_UNATTENDED=automate"
else bad "AN36b phase run id mutant not built"; fi
if mk_mutant 'envu+=("LOOMWRIGHT_RUN_ID=$parent_run")'; then
  mk_lane "$MUT/automate-lanes.sh" "$L92"
  check "AN36c mutation (the lane spawn's LOOMWRIGHT_RUN_ID word deleted) ⇒ the launcher's foreign run id reaches the lane" \
    "$(mk_seen)" "LOOMWRIGHT_RUN_ID=automate-foreign-run LOOMWRIGHT_UNATTENDED=automate"
else bad "AN36c lane run id mutant not built"; fi
sed 's/case "\$p" in .*) ph_run="\$p" ;; esac/:/' "$SB" > "$MUT/automate-lanes.sh"
if [ -s "$MUT/automate-lanes.sh" ] && ! cmp -s "$SB" "$MUT/automate-lanes.sh" && bash -n "$MUT/automate-lanes.sh"; then
  mk_phase "$MUT/automate-lanes.sh" "$RFL" supervisor "$L91"
  check "AN36d mutation (the lane.json parent_run_id read dropped) ⇒ a lane's phase carries the lane's own run id" \
    "$(mk_seen)" "LOOMWRIGHT_RUN_ID=$PARENT9-L1 LOOMWRIGHT_UNATTENDED=automate"
else bad "AN36d lane-parent mutant not built"; fi

# AN37 (AC20, AC29(a)): no file under loomwright/ unsets or blanks either marker — the `unset NAME`, `env -u NAME` /
# array `-u NAME`, `--unset NAME` and empty `NAME=` forms. Files are what CI sees (git ls-files: tracked plus
# untracked-unignored; a root that is not a work-tree top falls back to a recursive grep). Every needle is built from
# pieces, so this file never holds a forbidden form itself; a doc states the rule in words, never as such a line.
nu_re() {
  local a=LOOMWRIGHT_ w nb='([^A-Za-z0-9_]|$)'
  w="(${a}UNATTENDED|${a}RUN_ID)"
  printf '%s' "(^|[^A-Za-z0-9_])unset([[:space:]]+-[fvn])*([[:space:]]+[A-Z_][A-Z0-9_]*)*[[:space:]]+$w$nb"
  printf '%s' "|(^|[^A-Za-z0-9_-])-u[[:space:]]*[\"']?$w$nb"
  printf '%s' "|--unset[=[:space:]]+[\"']?$w$nb"
  printf '%s' "|(^|[^A-Za-z0-9_])$w=(\"\"|''|\"|')?([[:space:];)|&]|$)"
}
nu_hits() { # <root> — one `<path>:<line>:<text>` per offending line under <root>/loomwright
  local root="$1" top re; re="$(nu_re)"
  top="$(git -C "$root" rev-parse --show-toplevel 2>/dev/null)" || top=""
  if [ -n "$top" ] && [ "$(cd "$top" && pwd -P)" = "$(cd "$root" && pwd -P)" ]; then
    (cd "$root" && git -c core.quotePath=false ls-files -z --cached --others --exclude-standard -- loomwright 2>/dev/null \
      | xargs -0 grep -nIE -- "$re" 2>/dev/null)
  else
    grep -rnIE -- "$re" "$root/loomwright" 2>/dev/null
  fi
  return 0
}
NU_ROOT="$(cd "$HERE/../.." && pwd -P)"
nu_out="$(nu_hits "$NU_ROOT")"
check "AN37 no file under loomwright/ unsets or blanks LOOMWRIGHT_UNATTENDED or LOOMWRIGHT_RUN_ID (tests use env -i + a whitelist)" "$nu_out" ""
check "AN37b the scan's enumeration covers the phase launcher (non-vacuous)" \
  "$(cd "$NU_ROOT" && { git ls-files -- loomwright 2>/dev/null || find loomwright -type f; } | grep -c 'automate-lanes.d/phase.sh$')" 1
# the forms, each planted in a fixture tree (not a work tree ⇒ the recursive branch), one hit each; a clean copy none
NU_FX="$T/nu-fixture"; nu_a=LOOMWRIGHT_
nu_plant() { rm -rf "$NU_FX"; mkdir -p "$NU_FX/loomwright/scripts"; printf '%s\n' "$1" > "$NU_FX/loomwright/scripts/x.sh"; nu_hits "$NU_FX" | wc -l | tr -d ' '; }
nu_forms=""
for f in "unset ${nu_a}UNATTENDED" "unset -v FOO ${nu_a}RUN_ID" "env -u ${nu_a}RUN_ID claude" "envu+=(-u ${nu_a}UNATTENDED)" \
         "env --unset=${nu_a}RUN_ID x" "export ${nu_a}UNATTENDED=" "${nu_a}RUN_ID= claude" "x=(\"${nu_a}RUN_ID=\")" "${nu_a}UNATTENDED=''"; do
  [ "$(nu_plant "$f")" = 1 ] || nu_forms="$nu_forms [$f]"
done
check "AN37c every forbidden form is caught (unset, unset -v, env -u, array -u, --unset=, empty NAME=, NAME='')" "$nu_forms" ""
nu_ok=""
for f in "envu+=(\"${nu_a}RUN_ID=\$ph_run\")" "env ${nu_a}UNATTENDED=worker \"\$b\"" "unset ${nu_a}RUN_ID_X" "-u ${nu_a}RUN_LOCK_SESSION_ID" "never unset or blank ${nu_a}RUN_ID"; do
  [ "$(nu_plant "$f")" = 0 ] || nu_ok="$nu_ok [$f]"
done
check "AN37d the allowed forms are not flagged (a set word, a longer name, prose)" "$nu_ok" ""
# mutation control = the brief's Pin mutations row for this leg: phase.sh with its kind word flipped to the array -u form
rm -rf "$NU_FX"; mkdir -p "$NU_FX/loomwright/scripts/automate-lanes.d"
cp "$HERE/automate-lanes.d/phase.sh" "$NU_FX/loomwright/scripts/automate-lanes.d/phase.sh"
nu_clean="$(nu_hits "$NU_FX" | wc -l | tr -d ' ')"
NU_FROM='envu+=("LOOMWRIGHT_UNATTENDED=$ph_kind")' NU_TO="envu+=(-u ${nu_a}UNATTENDED)" \
  awk 'n == 0 && (i = index($0, ENVIRON["NU_FROM"])) { $0 = substr($0, 1, i - 1) ENVIRON["NU_TO"] substr($0, i + length(ENVIRON["NU_FROM"])); n = 1 } { print }' \
  "$HERE/automate-lanes.d/phase.sh" > "$NU_FX/loomwright/scripts/automate-lanes.d/phase.sh"
if ! cmp -s "$HERE/automate-lanes.d/phase.sh" "$NU_FX/loomwright/scripts/automate-lanes.d/phase.sh"; then
  check "AN37m mutation (phase.sh's kind word flipped to the array -u form) ⇒ the scan reports it (a clean copy: none)" \
    "$nu_clean:$(nu_hits "$NU_FX" | wc -l | tr -d ' ')" "0:1"
else bad "AN37m no-unset mutant not built"; fi
rm -rf "$NU_FX"

# AN38 (drain refuses a trusted-root change, AC15): the drain phase session loads the user's settings only —
# its argv carries --setting-sources user and --strict-mcp-config, and still --plugin-dir and the relay --settings;
# the launch-pad and supervisor phases carry no --setting-sources (their flags, and every lane's, are unchanged).
# One mutation control each: the drain-only line deleted, and its drain gate dropped.
iso_args() { # <script> <phase> — the ARGS line of one fresh <phase> launch through <script>
  bash "$1" phase-launch "$RFC" "$2" --owner-command "$PHOWN" --coordinator-session sess-coord -- "/loomwright:x $2" >/dev/null 2>&1
  wait_gone "$P"
  grep '^ARGS' "$STUB_LOG" | tail -1
}
iso_drain_ok() { # <ARGS line> — 0 when the drain's isolation flags are all there
  case "$1" in *"[--setting-sources] [user]"*) ;; *) return 1 ;; esac
  case "$1" in *"[--strict-mcp-config]"*) ;; *) return 1 ;; esac
  case "$1" in *"[--plugin-dir] ["*) ;; *) return 1 ;; esac
  case "$1" in *"[--settings] [{\"hooks\":"*"relay-hook"*) ;; *) return 1 ;; esac
}
n38="$(claude_calls)"
iso_dr="$(iso_args "$S" drain)"; iso_lp="$(iso_args "$S" launch-pad)"; iso_sv="$(iso_args "$S" supervisor)"
check "AN38 three phase launches started three sessions" "$(claude_calls)" "$((n38 + 3))"
if iso_drain_ok "$iso_dr"; then ok "AN38b the drain phase argv carries --setting-sources user, --strict-mcp-config, --plugin-dir and the relay --settings"
else bad "AN38b drain phase isolation flags" "args [$(printf '%s' "$iso_dr" | head -c 600)]"; fi
hasnt "AN38c the launch-pad phase carries no --setting-sources" "$iso_lp" "[--setting-sources]"
hasnt "AN38d the supervisor phase carries no --setting-sources" "$iso_sv" "[--setting-sources]"
has "AN38e … and the supervisor phase still carries --strict-mcp-config (LN_FLAGS, unchanged)" "$iso_sv" "[--strict-mcp-config]"
ISO_LINE='[ "$PH_PHASE" = drain ] && flags+=(--setting-sources user)'
if mk_mutant "$ISO_LINE"; then
  if iso_drain_ok "$(iso_args "$MUT/automate-lanes.sh" drain)"; then bad "AN38m mutation (the drain-only --setting-sources line deleted) left the drain argv isolated"
  else ok "AN38m mutation (the drain-only --setting-sources line deleted) ⇒ the drain argv lacks --setting-sources user"; fi
else bad "AN38m drain-only line mutant not built"; fi
if [ "$(grep -cF "$ISO_LINE" "$SB")" = 1 ]; then
  AN="$ISO_LINE" RE='flags+=(--setting-sources user)' awk 'BEGIN { a = ENVIRON["AN"]; r = ENVIRON["RE"] } { i = index($0, a); if (i > 0) { $0 = substr($0, 1, i - 1) r substr($0, i + length(a)) } print }' "$SB" > "$MUT/automate-lanes.sh"
fi
if [ -s "$MUT/automate-lanes.sh" ] && ! cmp -s "$SB" "$MUT/automate-lanes.sh" && grep -qxF '  flags+=(--setting-sources user)' "$MUT/automate-lanes.sh" && bash -n "$MUT/automate-lanes.sh"; then
  has "AN38n mutation (the drain gate dropped) ⇒ the launch-pad phase now carries --setting-sources (AN38c goes red)" \
    "$(iso_args "$MUT/automate-lanes.sh" launch-pad)" "[--setting-sources] [user]"
else bad "AN38n drain-gate mutant not built"; fi

# AN-z: nothing this part started outlives it (AA-F12z closed part 05, before these launches)
for p in $(tal_pgrep "$T" "_lane-run "); do kill -TERM "$p" 2>/dev/null; done
i=0; while tal_pgrep "$T" "_lane-run " >/dev/null && [ "$i" -lt 50 ]; do sleep 0.1; i=$((i + 1)); done
check "AN-z no phase or lane wrapper of the suite survives" "$(tal_pgrep "$T" "_lane-run " | wc -l | tr -d ' ')" 0
