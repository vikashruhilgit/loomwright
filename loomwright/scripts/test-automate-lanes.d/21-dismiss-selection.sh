declare -F tal_pgrep >/dev/null && [ -n "${T:-}" ] && [ -d "$T" ] || { echo "${BASH_SOURCE[0]##*/}: run via test-automate-lanes.sh, never standalone (its kills need the suite's \$T)" >&2; exit 2; }
# test-automate-lanes.d/21-dismiss-selection.sh — sourced by test-automate-lanes.sh (its own parent run and lane; needs
# only 00-shared's fixture, stubs and helpers).
#
# DS — an AUT-DISMISS `Fix selected on this PR` answer carries its picks as a validated structured field (card #243,
# 2026-12-18: the owner picked Fix selected with no note, the lane had no draft numbers and asked again 14 s later).
# lane-answer takes `--selection "1,3"` (or `"selection": [1, 3]` in the answer JSON, or — Loomwright Studio's D152
# form — a numbers-only note), checks every pick against the lane driver's OWN pending ask (its next-step sidecar's
# AUT-DISMISS draft list, never the question text), and refuses a Fix selected with no picks: nothing written, no
# resume, so a second ask cannot happen. The answer file records {picks, drafts}; automate-next-step.sh reads it
# there (test-automate-next-step.d/12-dismissed-batch.sh AC11), and relay-hook annotates the picks when no note was
# given. Every refusal writes nothing into the lane and resumes nothing.
echo "-- DS. an AUT-DISMISS Fix selected answer carries its picks (lane-answer --selection)"
: "${LOOMWRIGHT_LANES_RESOLVE_BASE:=$HERE/resolve-base-branch.sh}"; export LOOMWRIGHT_LANES_RESOLVE_BASE   # part 01 sets it; kept if already set
PARENTD=automate-2026-12-18-090000; RFD="$P/.supervisor/automate/$PARENTD.md"
printf '# Automate Run: %s\n\n## Progress\n' "$PARENTD" > "$RFD"
run lane-create "$RFD" reqs/a.md 1 --parallel 2 >/dev/null; LD="$T/work/primary-lanes/$PARENTD/L1"
STUB_MODE=defer LOOMWRIGHT_LANE_RECHECK_S=0 run lane-launch "$LD" --owner-command "$OWN" >/dev/null; wait_gone "$LD"
DS_LBL='[{"label":"Fix none (follow-up all)"},{"label":"Fix all listed on this PR"},{"label":"Fix selected on this PR"}]'
DSQ="$(jq -n -c --argjson o "$DS_LBL" '[{question: "3 dismissed review finding(s) on this PR could still be fixed now: 1. \"a\" — draft d1.md; 2. \"b\" — draft d2.md; 3. \"c\" — draft d3.md",
  header: "AUT-DISMISS", multiSelect: false, options: $o}]')"
DS_DRAFTS='[".supervisor/requirements/proposed/d1.md",".supervisor/requirements/proposed/d2.md",".supervisor/requirements/proposed/d3.md"]'
# the lane driver's sidecar: its pending ask is the AUT-DISMISS question over the three drafts (as ns_emit_ask stores it)
DS_SC="$LD/.supervisor/automate/$PARENTD-L1.next-step.json"; mkdir -p "$(dirname "$DS_SC")"
jq -n -c --argjson d "$DS_DRAFTS" --argjson o "$DS_LBL" '{step: "decide", pending_text: ({do: "ask", step: "decide", gate: "AUT-DISMISS",
  questions: [{question: "…", header: "AUT-DISMISS", options: ($o | map(.label)), drafts: $d}]} | tojson)}' > "$DS_SC"
# dz <tool_use_id> <session> — a recorded AUT-DISMISS question the lane parked on (deferred)
dz() {
  jq -n -c --argjson q "$DSQ" --arg id "$1" '{id: $id, asked_at: "2026-12-18T09:00:00Z", questions: $q}' > "$LD/.supervisor/inbox/questions/$1.json"
  jq -n -c --argjson q "$DSQ" --arg id "$1" --arg s "$2" '{type: "result", subtype: "success", stop_reason: "tool_deferred", session_id: $s, deferred_tool_use: {id: $id, input: {questions: $q}}}' >> "$LD.stream.log"
}
mkdir -p "$LD/.supervisor/inbox/questions" "$LD/.supervisor/inbox/answers"
dz toolu_d1 sess-123
AFD="$LD/.supervisor/inbox/answers/toolu_d1.json"
ds() { LOOMWRIGHT_LANE_RECHECK_S=0 bash "$S" lane-answer "$LD" "${DS_ID:-toolu_d1}" --owner-command "$OWN" "$@" </dev/null 2>&1; }
dsj() { printf '%s' "$1" > "$T/ds-answers.json"; ds --answers-file "$T/ds-answers.json" "${@:2}"; }

# DS1-DS9: every refusal — exit 1, its reason, nothing written into the lane, no resume
n0="$(claude_calls)"; SUMD="$(lane_sum "$LD")"
ds_refuse() { # <id> <what> <reason> <lane-answer args…>
  local id="$1" what="$2" why="$3" out rc; shift 3
  out="$("$@")"; rc=$?
  check "$id $what ⇒ refused exit 1" "$rc" 1
  has "${id}b … naming why" "$out" "$why"
}
ds_refuse DS1 "card #243: Fix selected with no picks (no --selection, no note)" \
  "'Fix selected on this PR' needs the draft numbers to fix (1..3)" ds --answer "Fix selected on this PR"
ds_refuse DS2 "a pick outside the asked drafts (4 of 3)" '"selection" is a non-empty array of the draft numbers to fix, each 1..3' \
  ds --answer "Fix selected on this PR" --selection "1,4"
ds_refuse DS2c "a pick of 0" '"selection" is a non-empty array of the draft numbers to fix, each 1..3' ds --answer "Fix selected on this PR" --selection "0"
ds_refuse DS3 "--selection that is not numbers" "--selection is draft numbers separated by commas or spaces" \
  ds --answer "Fix selected on this PR" --selection "1;2"
ds_refuse DS3c "an empty --selection" "--selection needs draft numbers" ds --answer "Fix selected on this PR" --selection ""
ds_refuse DS4 "a selection on Fix none" "this answer picks no 'Fix selected on this PR'" ds --answer "Fix none (follow-up all)" --selection "1"
ds_refuse DS5 "a JSON selection that is not an array of whole numbers" '"selection" is a non-empty array' \
  dsj '{"answers":{"0":"Fix selected on this PR"},"selection":["1"]}'
ds_refuse DS5c "an empty JSON selection" '"selection" is a non-empty array' dsj '{"answers":{"0":"Fix selected on this PR"},"selection":[]}'
ds_refuse DS6 "a free-text note naming no numbers (the note is never the picks unless it is numbers only)" \
  "'Fix selected on this PR' needs the draft numbers" dsj '{"answers":{"0":"Fix selected on this PR"},"note":"fix the auth one"}'
ds_refuse DS6c "a numbers-only note outside 1..3" "the note names a draft outside 1..3" dsj '{"answers":{"0":"Fix selected on this PR"},"note":"2, 5"}'
ds_refuse DS7 "--selection without --answer" "--selection goes with --answer" dsj '{"answers":{"0":"Fix selected on this PR"}}' --selection "1"
mv "$DS_SC" "$DS_SC.away"
ds_refuse DS8 "the lane driver's pending AUT-DISMISS draft list unreadable (fail CLOSED)" "the lane's pending AUT-DISMISS draft list cannot be read" \
  ds --answer "Fix selected on this PR" --selection "1"
mv "$DS_SC.away" "$DS_SC"
check "DS9 the refusals wrote nothing into the lane and resumed nothing" "$(lane_sum "$LD"):$(( $(claude_calls) - n0 ))" "$SUMD:0"

# DS10: mutation control — the bundle with the selection check removed accepts DS1's answer (no picks)
sed 's/local sel; sel="$(_lanes_dismiss_selection "$qf" "$in")" || die "lane-answer: refused — $sel"/local sel=null/' "$SB" > "$MUT/lanes-ds.sh"
if ! cmp -s "$SB" "$MUT/lanes-ds.sh" && bash -n "$MUT/lanes-ds.sh"; then
  out="$(STUB_LOAD=busy bash "$MUT/lanes-ds.sh" lane-answer "$LD" toolu_d1 --owner-command "$OWN" --answer "Fix selected on this PR" </dev/null 2>&1)"; rc=$?
  check "DS10 mutation control: without the check a Fix selected with no picks is taken (held, exit 4)" "$rc" 4
  rm -f "$P/.supervisor/automate/$PARENTD.L1.answer-pending.json"
else bad "DS10 selection-check mutant not built"; fi

# DS11-DS13: accepted — --selection; the answer file records the picks and the asked drafts; relay-hook annotates them
n1="$(claude_calls)"
out="$(ds --answer "Fix selected on this PR" --selection "3, 1 3" --via studio)"; rc=$?
check "DS11 Fix selected --selection \"3, 1 3\" ⇒ accepted (exit 0), the lane resumed once" "$rc:$(( $(claude_calls) - n1 ))" "0:1"
has "DS11b … the picks are named" "$out" "Fix selected on this PR — drafts 1, 3 recorded"
check "DS12 the answer file: the label, no note, selection {picks ascending and unique, the driver's own draft list}" \
  "$(jq -c --argjson d "$DS_DRAFTS" '[.answers[], .note, .selection.picks, .selection.drafts == $d]' "$AFD")" \
  '["Fix selected on this PR",null,[1,3],true]'
wait_gone "$LD"
out="$(hook_in PreToolUse "$LD" toolu_d1 "$DSQ" | bash "$S" relay-hook)"
check "DS13 relay-hook ⇒ allow, the label as the answer, the picks annotated as a numbers-only note (no note was given)" \
  "$(jq -c '.hookSpecificOutput | [.permissionDecision, (.updatedInput.answers | [.[]]), (.updatedInput.annotations | [.[].notes])]' <<<"$out")" \
  '["allow",["Fix selected on this PR"],["1, 3"]]'

# DS14-DS15: Studio D152's form — a numbers-only note, no selection — still accepted, and recorded as the selection
DS_ID=toolu_d2; dz toolu_d2 sess-123; AFD2="$LD/.supervisor/inbox/answers/toolu_d2.json"
out="$(dsj '{"answers":{"0":"Fix selected on this PR"},"note":"2"}')"; rc=$?
check "DS14 a numbers-only note (Studio D152) ⇒ accepted (exit 0)" "$rc" 0
check "DS15 … the note kept as given, the picks recorded structurally" "$(jq -c '[.note, .selection.picks]' "$AFD2")" '["2",[2]]'
wait_gone "$LD"
# DS16: a JSON selection beside a free-text note — the note stays the owner's words, the selection carries the picks
DS_ID=toolu_d3; dz toolu_d3 sess-123; AFD3="$LD/.supervisor/inbox/answers/toolu_d3.json"
out="$(dsj '{"answers":{"0":"Fix selected on this PR"},"selection":[2,3],"note":"the auth ones"}')"; rc=$?
check "DS16 \"selection\": [2, 3] with a free-text note ⇒ accepted; note and picks each kept" "$rc:$(jq -c '[.note, .selection.picks]' "$AFD3")" '0:["the auth ones",[2,3]]'
wait_gone "$LD"
# DS17: another label answers as before — no selection key in the answer file (the pre-selection shape)
DS_ID=toolu_d4; dz toolu_d4 sess-123
out="$(ds --answer "Fix all listed on this PR")"; rc=$?
check "DS17 Fix all listed ⇒ accepted, the answer file has no selection key" "$rc:$(jq -c 'keys' "$LD/.supervisor/inbox/answers/toolu_d4.json")" \
  '0:["answers","at","note","source","via"]'
wait_gone "$LD"

# DS18-DS19: a HELD Fix selected keeps its picks pending and delivers them re-checked against the driver's draft list
DS_ID=toolu_d5; dz toolu_d5 sess-123; AFD5="$LD/.supervisor/inbox/answers/toolu_d5.json"; PFD="$P/.supervisor/automate/$PARENTD.L1.answer-pending.json"
out="$(STUB_LOAD=busy bash "$S" lane-answer "$LD" toolu_d5 --owner-command "$OWN" --answer "Fix selected on this PR" --selection "2" </dev/null 2>&1)"; rc=$?
check "DS18 load busy ⇒ HELD (exit 4); the pending file keeps the picks, nothing in the lane" \
  "$rc:$(jq -c '.selection' "$PFD" 2>/dev/null):$([ -e "$AFD5" ] && echo written || echo none)" '4:[2]:none'
out="$(LOOMWRIGHT_LANE_RECHECK_S=0 run lane-answer "$LD" --deliver-pending --owner-command "/automate --resume $PARENTD")"; rc=$?
check "DS19 --deliver-pending delivers it with the picks and the draft list (exit 0, the pending file gone)" \
  "$rc:$(jq -c '.selection.picks' "$AFD5" 2>/dev/null):$([ -e "$PFD" ] && echo kept || echo gone)" '0:[2]:gone'
wait_gone "$LD"
