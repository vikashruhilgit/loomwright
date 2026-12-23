declare -F tal_pgrep >/dev/null && [ -n "${T:-}" ] && [ -d "$T" ] || { echo "${BASH_SOURCE[0]##*/}: run via test-automate-lanes.sh, never standalone (its kills need the suite's \$T)" >&2; exit 2; }
# test-automate-lanes.d/16-typed-answer.sh — sourced by test-automate-lanes.sh (its own parent run and lane; needs only
# 00-shared's fixture, stubs and helpers).
#
# TA — a typed answer ("Other") for a lane question. A host (Loomwright Studio's lane card) passes the owner's own
# words as `{"other": {"<index>": "<text>"}}` beside or instead of `answers`; lane-answer accepts it for a question
# only when `answers` picks nothing for it, removes every control character but newline and tab, refuses a blank or
# a >2,000-character answer, and delivers the text exactly where a picked label goes (the answer file's `answers`,
# then relay-hook's updatedInput.answers). Every refusal writes nothing into the lane and resumes nothing. Every other
# surface that shares the validator (scope_hold, phase-answer, the lane policy) still refuses `other`.
echo "-- TA. a typed answer (Other) for a lane question"
: "${LOOMWRIGHT_LANES_RESOLVE_BASE:=$HERE/resolve-base-branch.sh}"; export LOOMWRIGHT_LANES_RESOLVE_BASE   # part 01 sets it; kept if already set
PARENTA=automate-2026-12-12-140000; RFA="$P/.supervisor/automate/$PARENTA.md"
printf '# Automate Run: %s\n\n## Progress\n' "$PARENTA" > "$RFA"
run lane-create "$RFA" "$(tal_item 1)" 1 --parallel 2 >/dev/null; LA="$T/work/primary-lanes/$PARENTA/L1"
STUB_MODE=defer LOOMWRIGHT_LANE_RECHECK_S=0 run lane-launch "$LA" --owner-command "$OWN" >/dev/null; wait_gone "$LA"
hook_in PreToolUse "$LA" toolu_q1 | bash "$S" relay-hook >/dev/null   # the lane's own hook records the question and defers
QFA="$LA/.supervisor/inbox/questions/toolu_q1.json"; AFA="$LA/.supervisor/inbox/answers/toolu_q1.json"
check "TA0 fixture: a launched lane parked on a recorded two-question call, not yet answered" \
  "$(jq -r '.questions | length' "$QFA" 2>/dev/null):$([ -e "$AFA" ] && echo answered || echo open)" "2:open"
ta() { printf '%s' "$1" | LOOMWRIGHT_LANE_RECHECK_S=0 bash "${TA_S:-$S}" lane-answer "$LA" toolu_q1 "${@:2}" 2>&1; }
# ta_va <input JSON> [typed] — the validator itself, sourced, on the recorded question
ta_va() { ( . "$S"; _lanes_validate_answers "$QFA" "$1" "${2:-}" ); }
LONG2000="$(awk 'BEGIN { while (n++ < 2000) printf "x" }')"

# TA1-TA9: every refusal — exit 1, its reason, nothing written into the lane, no resume
n0="$(claude_calls)"; SUMA="$(lane_sum "$LA")"
ta_refuse() { # <id> <what> <input> <reason>
  local out rc; out="$(ta "$3" --owner-command "$OWN")"; rc=$?
  check "$1 $2 ⇒ refused exit 1" "$rc" 1
  has "$1b … naming why" "$out" "$4"
}
ta_refuse TA1 "a picked label AND a typed answer for one question" '{"answers":{"0":"Red","1":"A"},"other":{"0":"teal"}}' \
  "question 1: both a picked label and a typed answer"
ta_refuse TA2 "an empty typed answer" '{"answers":{"1":"A"},"other":{"0":""}}' "question 1: the typed answer is empty"
ta_refuse TA3 "a whitespace-only typed answer" '{"answers":{"1":"A"},"other":{"0":"  \n\t "}}' "question 1: the typed answer is empty"
ta_refuse TA3c "a typed answer of control characters only (blank once they are removed)" '{"answers":{"1":"A"},"other":{"0":"\u0007\u001b\r"}}' \
  "question 1: the typed answer is empty"
ta_refuse TA4 "a typed answer of 2,001 characters" "{\"answers\":{\"1\":\"A\"},\"other\":{\"0\":\"${LONG2000}y\"}}" \
  "question 1: the typed answer is 2001 characters; at most 2000"
ta_refuse TA5 "a typed answer that is not text" '{"answers":{"1":"A"},"other":{"0":5}}' "question 1: a typed answer is text"
ta_refuse TA6 "an \"other\" that is not an object" '{"answers":{"1":"A"},"other":"teal"}' "\"other\" is an object of typed answers"
ta_refuse TA7 "a pick that is not a label, beside a typed answer" '{"answers":{"0":"Green"},"other":{"1":"none"}}' '"Green" is not one of its options'
ta_refuse TA8 "a typed answer for one of two questions only" '{"other":{"0":"teal"}}' "need exactly one answer for each of the 2 question(s)"
ta_refuse TA8c "a typed answer for a question the call does not have" '{"answers":{"0":"Red","1":"A"},"other":{"2":"x"}}' \
  "need exactly one answer for each of the 2 question(s)"
ta_refuse TA8e "a note alone, \"other\" empty" '{"other":{},"note":"whatever"}' "a note alone is never the decision"
check "TA9 the refusals wrote nothing into the lane and resumed nothing" "$(lane_sum "$LA"):$(( $(claude_calls) - n0 ))" "$SUMA:0"

# TA10-TA13: what the validator accepts and prints (sourced; no lane is touched)
check "TA10 typed answers for every question ⇒ the text is the value for each question" \
  "$(ta_va '{"other":{"0":"teal","1":"none of these"}}' typed)" '{"Which color?":"teal","Which extras?":"none of these"}'
check "TA10b a pick on one question, a typed answer on the other" \
  "$(ta_va '{"answers":{"1":"A,B"},"other":{"0":"teal"}}' typed)" '{"Which color?":"teal","Which extras?":"A,B"}'
check "TA11 every control character but newline and tab is removed (NUL, ESC, CR, DEL, C1)" \
  "$(ta_va '{"answers":{"1":"A"},"other":{"0":"a\u0000b\u001bc\rd\ne\tf\u007fg\u0085h"}}' typed | jq -c '.["Which color?"]')" '"abcd\ne\tfgh"'
check "TA12 exactly 2,000 characters is accepted" \
  "$(ta_va "{\"answers\":{\"1\":\"A\"},\"other\":{\"0\":\"$LONG2000\"}}" typed | jq -r '.["Which color?"] | length')" 2000
check "TA12b the cap counts the text after control characters are removed" \
  "$(ta_va "{\"answers\":{\"1\":\"A\"},\"other\":{\"0\":\"\\u0007\\u0007$LONG2000\"}}" typed | jq -r '.["Which color?"] | length')" 2000
check "TA12c a typed answer equal to a label is still the owner's text, accepted as typed" \
  "$(ta_va '{"answers":{"1":"A"},"other":{"0":"Red"}}' typed)" '{"Which color?":"Red","Which extras?":"A"}'
out="$(ta_va '{"answers":{"1":"A"},"other":{"0":"teal"}}')"; rc=$?
check "TA13 without the typed flag (scope_hold, phase-answer, the lane policy) \"other\" is refused" \
  "$rc:$(printf '%s' "$out" | grep -c 'a typed answer ("other") is not accepted here' | tr -d ' ')" "5:1"
check "TA13b … and only lane-answer's two validator calls pass the flag (phase.sh, scope.sh and the policy call do not)" \
  "$(cat "$HERE/automate-lanes.d/"*.sh | grep -c '_lanes_validate_answers "$qf" "$in" typed)' | tr -d ' '):$(grep -h '_lanes_validate_answers "' "$HERE/automate-lanes.d/phase.sh" "$HERE/automate-lanes.d/scope.sh" | grep -c typed | tr -d ' '):$(grep -c '_lanes_validate_answers "$q" "$ain")' "$HERE/automate-lanes.d/relay.sh" | tr -d ' ')" "2:0:1"

# TA14: mutation control — the bundle with lane-answer's typed flag removed refuses the same answer TA15 accepts
sed 's/_lanes_validate_answers "$qf" "$in" typed)" || die "lane-answer/_lanes_validate_answers "$qf" "$in")" || die "lane-answer/' "$SB" > "$MUT/lanes-ta.sh"
if ! cmp -s "$SB" "$MUT/lanes-ta.sh" && bash -n "$MUT/lanes-ta.sh"; then
  out="$(TA_S="$MUT/lanes-ta.sh" ta '{"answers":{"1":"A,B"},"other":{"0":"teal"}}' --owner-command "$OWN")"; rc=$?
  check "TA14 mutation control: without the flag lane-answer refuses a typed answer, nothing written" \
    "$rc:$(printf '%s' "$out" | grep -c 'is not accepted here' | tr -d ' '):$([ -e "$AFA" ] && echo answered || echo open)" "1:1:open"
else bad "TA14 typed-flag mutant not built"; fi

# TA15-TA18: end to end — accepted, written, resumed once, and relay-hook delivers the text as the answer
TXT='teal, like the logo
not too dark — and "quoted"; $(echo no) `nor this`'
n1="$(claude_calls)"
out="$(ta "$(jq -n -c --arg t "$TXT" '{answers: {"1": "A,B"}, other: {"0": $t}, note: "keep it small"}')" --owner-command "$OWN" --via studio)"; rc=$?
check "TA15 a typed answer beside a pick is accepted (exit 0)" "$rc" 0
check "TA15b the answer file carries the text as that question's answer, the pick, the note, and which question was typed" \
  "$(jq -c --arg t "$TXT" '[.answers["Which color?"] == $t, .answers["Which extras?"], .note, .source, .via, .typed]' "$AFA")" \
  '[true,"A,B","keep it small","human","studio",["Which color?"]]'
check "TA15c the lane resumed once, its own deferred session" "$(( $(claude_calls) - n1 )):$(grep '^ARGS' "$STUB_LOG" | tail -1 | grep -c '\[--resume\] \[sess-123\]' | tr -d ' ')" "1:1"
TA_LAST="$(awk '/^ARGS/ { b = "" } { b = b $0 "\n" } END { printf "%s", b }' "$STUB_LOG")"
check "TA15d the text is never in the resume's command line or prompt (data only): the last spawn's lines name the resume, not the text" \
  "$(printf '%s' "$TA_LAST" | grep -c '\[--resume\] \[sess-123\]' | tr -d ' '):$(printf '%s' "$TA_LAST" | grep -c 'teal' | tr -d ' ')" "1:0"
wait_gone "$LA"
out="$(hook_in PreToolUse "$LA" toolu_q1 | bash "$S" relay-hook)"
TA_HO="$(jq -c '.hookSpecificOutput' <<<"$out")"   # the hook's decision object, read once
check "TA16 relay-hook on the retry ⇒ allow, the typed text exactly as the question's answer, the pick beside it" \
  "$(jq -c --arg t "$TXT" '[.permissionDecision, .updatedInput.answers["Which color?"] == $t, .updatedInput.answers["Which extras?"]]' <<<"$TA_HO")" \
  '["allow",true,"A,B"]'
check "TA16b … delivered like a picked label: answers are plain strings, annotations carry only the note" \
  "$(jq -c '[(.updatedInput.answers | map_values(type) | [.[]] | unique), (.updatedInput.annotations | map_values(keys) | [.[]] | unique)]' <<<"$TA_HO")" \
  '[["string"],[["notes"]]]'
out="$(ta '{"other":{"0":"blue","1":"none"}}' --owner-command "$OWN")"; check "TA17 a second answer for the question is refused" "$?" 1
check "TA18 a picked-label answer file has no typed key (the pre-typed shape)" \
  "$(LA_AF="$T/ta-pick.json"; ( . "$S"; _lanes_answer_file_write "$LA_AF" '{"Which color?":"Red"}' "" cli ) && jq -c 'keys' "$LA_AF")" \
  '["answers","at","note","source","via"]'

# TA19-TA21: a HELD typed answer is kept, then delivered re-validated (its control characters removed at delivery)
zq "$LA" toolu_t2 sess-123
PFA="$P/.supervisor/automate/$PARENTA.L1.answer-pending.json"; AFA2="$LA/.supervisor/inbox/answers/toolu_t2.json"
n2="$(claude_calls)"
printf '%s' '{"answers":{"1":"C"},"other":{"0":"magenta\u001b[31m"}}' > "$T/ta-answers.json"
out="$(STUB_LOAD=busy bash "$S" lane-answer "$LA" toolu_t2 --owner-command "$OWN" --answers-file "$T/ta-answers.json" </dev/null 2>&1)"; rc=$?
check "TA19 a typed answer through --answers-file (a host's no-pipe form), load busy ⇒ HELD (exit 4); the pending file keeps the typed answer as given, nothing in the lane" \
  "$rc:$(jq -c '[.answers["1"], .other["0"]]' "$PFA" 2>/dev/null):$([ -e "$AFA2" ] && echo written || echo none):$(( $(claude_calls) - n2 ))" \
  '4:["C","magenta\u001b[31m"]:none:0'
out="$(LOOMWRIGHT_LANE_RECHECK_S=0 run lane-answer "$LA" --deliver-pending --owner-command "/automate --resume $PARENTA")"; rc=$?
check "TA20 --deliver-pending delivers it (exit 0, one resume, the pending file gone)" \
  "$rc:$(( $(claude_calls) - n2 )):$([ -e "$PFA" ] && echo kept || echo gone)" "0:1:gone"
check "TA21 … re-validated: the answer file holds the cleaned text and records the typed question" \
  "$(jq -c '[.answers["Which color?"], .answers["Which extras?"], .typed]' "$AFA2" 2>/dev/null)" '["magenta[31m","C",["Which color?"]]'
wait_gone "$LA"
