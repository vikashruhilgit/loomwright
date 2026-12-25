declare -F tal_pgrep >/dev/null && [ -n "${T:-}" ] && [ -d "$T" ] || { echo "${BASH_SOURCE[0]##*/}: run via test-automate-lanes.sh, never standalone (its kills need the suite's \$T)" >&2; exit 2; }
# test-automate-lanes.d/23-stop-question.sh — sourced by test-automate-lanes.sh (after 08-scope-regate and
# 14-scope-question: it reuses np_fx, whose lane the REAL driver parks `no_pr_stop`, and sq_env / sg_mut / np_red).
#
# NQ — a lane that stopped with no PR is a structured question, not a sentence (run automate-2026-12-17-202218, lane
# L27, 2026-12-24): parked no_pr_stop at 02:00Z, it stood until 09:30Z because the choice (defer it, or drop it) lived
# only in the coordinator's closing text. The 09:09Z pass named it under "there are no questions waiting on you" and
# the host saw nothing; the 09:29Z pass worded it as a question and the host answered within a second.
echo "-- NQ. a no_pr_stop lane's defer / drop choice is an AUT-NOPR question"
nq_inbox() { sq_env bash "${1:-$S}" lane-status "$SGRF" --inbox --json 2>/dev/null | jq -c '[.questions[] | select(.lane == "L2")]' 2>/dev/null; }
nq_ans() { local e="$S"; [ "${1:-}" != --entry ] || { e="$2"; shift 2; }; printf '%s' "$1" | sq_env bash "$e" lane-answer "$SGL/L2" no_pr_stop "${@:2}" 2>&1; }
nq_tr="$SGR/nq-transcript.jsonl"
nq_guard() { printf '{"session_id":"%s","cwd":"%s","transcript_path":"%s"}' "${2:-coord-s}" "$SGP" "$nq_tr" | bash "$1" 2>/dev/null; }
nq_lock() { mkdir -p "$SGP/.supervisor/run.lock"; printf 'pid\t1\nowner\tautomate-lanes:%s\nsession_id\tcoord-s\n' "$SGPAR" > "$SGP/.supervisor/run.lock/meta"; }
# the coordinator pass that recorded no question: it ends on free text (the 09:09Z pass's own opening)
nq_text_pass() { printf '%s\n' '{"type":"assistant","message":{"role":"assistant","content":[{"type":"text","text":"There are no questions waiting on you. L2 stopped at your decision: defer or drop."}]}}' > "$nq_tr"; }
nq_g="$HERE/guard-lane-wait-armed.sh"

# NQ1 — the reproduction: the lane is stopped, the pass ended on free text, and what a host reads must carry the choice
np_fx >/dev/null; nq_text_pass; nq_lock
check "NQ1 a pass that ended on free text still leaves the stop as ONE structured question a host reads" \
  "$(nq_inbox | jq -c 'map([.tool_use_id, .header, .options, .multiSelect])')" '[["no_pr_stop","AUT-NOPR",["Defer","Drop"],false]]'
has "NQ2 the coordinator's turn end is blocked until it raises that question" "$(nq_guard "$nq_g")" '"decision":"block"'
nq_rf="$SGL/L2/.supervisor/automate/$SGPAR-L2.md"
nq_sums() { cksum < "$nq_rf"; cksum < "$SGRF"; cksum < "$SGT"; }
nq_q="$(nq_inbox | jq -r '.[0].question')"
has "NQ1b the question names the lane, its item, the stop and what the phase reported" "$nq_q" "L2 (reqs/y.md) stopped with no PR: launch_pad_blocked (LAUNCH_PAD_RESULT blocked: Plan Review FAIL x3; owner chose Refine offline)."
has "NQ1c … and what Defer does to an unchanged item" "$nq_q" "planned again as it is, possibly at once: change its requirement first"
check "NQ1d its labels are the catalog's, which no automatic policy answers" \
  "$(bash "$HERE/lane-policy.sh" catalog | awk -F'\t' '$1 == "AUT-NOPR" { print $2 "|" $3 }')" "human-only|Defer|Drop"
check "NQ1e asked_at is when the lane stopped" "$(nq_inbox | jq -r '.[0].asked_at')" \
  "$(sed -n 's/^- \([^ ]*\) parked no_pr_stop — .*/\1/p' "$nq_rf" | tail -1)"
has "NQ1f the text view lists it too" "$(sq_env bash "$S" lane-status "$SGRF" --inbox 2>&1)" "L2 no_pr_stop AUT-NOPR — L2 (reqs/y.md) stopped with no PR"

# NQ2 — the turn-end block: what it says, and once per stop and session
nq_at="$(nq_inbox | jq -r '.[0].asked_at')"
out="$(nq_guard "$nq_g" | jq -r '.reason')"
has "NQ2b it names the stop" "$out" "[no-PR stop: L2 $nq_at]"
has "NQ2c … how to ask and how to record the answer" "$out" "lane-answer <lane_dir> no_pr_stop"
printf '%s\n' "$(jq -cn --arg r "$out" '{type: "user", message: {content: ("Stop hook feedback: " + $r)}}')" >> "$nq_tr"
check "NQ3 sent back once: the next turn end of the same session is not blocked again (nobody to ask, or the owner still thinking)" "$(nq_guard "$nq_g")" "{}"
nq_ask() { jq -cn --arg q "$1" '{type: "assistant", message: {content: [{type: "tool_use", name: "ask", input: {questions: [{header: "AUT-NOPR", question: $q, options: [{label: "Defer"}, {label: "Drop"}]}]}}]}}' > "$nq_tr"; }
nq_ask "$nq_q"
check "NQ3b a session that already asked it is not blocked" "$(nq_guard "$nq_g")" "{}"
nq_ask "${nq_q/#L2 /L21 }"
has "NQ3c … but asking about L21 does not count for L2" "$(nq_guard "$nq_g")" '"decision":"block"'
jq -cn --arg s "$(sq_env bash "$S" lane-status "$SGRF" --inbox --json 2>/dev/null)" '{type: "user", message: {content: [{type: "tool_result", content: $s}]}, toolUseResult: {stdout: $s}}' > "$nq_tr"
has "NQ3e … nor does having only read the inbox" "$(nq_guard "$nq_g")" '"decision":"block"'
nq_text_pass
check "NQ3d a session that is not the coordinator is never blocked" "$(nq_guard "$nq_g" other-s)" "{}"

# NQ4 — refusals: nothing written, the question stays
nq_before="$(nq_sums)"
out="$(nq_ans '{"answers":{"0":"Resume"}}' --owner-command "$OWN")"; rc=$?
check "NQ4 a label it does not offer ⇒ refused exit 1, nothing written" "$rc|$(nq_sums)" "1|$nq_before"
out="$(nq_ans '{"answers":{"0":"Drop"}}')"; rc=$?
check "NQ4b no owner command ⇒ BLOCKED exit 3, nothing written: never dropped" "$rc|$(nq_sums)" "3|$nq_before"
out="$(nq_ans '{"answers":{"0":"Drop"}}' --owner-command "$OWN" --answered-by 'manager; rm')"; rc=$?
check "NQ4c an answerer outside the allowed characters ⇒ refused exit 1, nothing written" "$rc|$(nq_sums)" "1|$nq_before"
out="$(nq_ans '{"answers":{"0":"Drop"}}' --owner-command "$OWN" --selection 1)"; rc=$?
check "NQ4d a draft selection ⇒ refused exit 1, nothing written" "$rc|$(nq_sums)" "1|$nq_before"
out="$(printf '%s' '{"answers":{"0":"Drop"}}' | sq_env bash "$S" lane-answer "$SGL/L1" no_pr_stop --owner-command "$OWN" 2>&1)"; rc=$?
check "NQ4e a lane that is not stopped has no such question ⇒ refused exit 1" "$rc|$([ -d "$SGL/L1" ] && echo kept)" "1|kept"

# NQ5 — nobody answers: a watcher pass and repeated reads decide nothing, list it once, and hold no other lane
nq_before="$(nq_sums)"
out="$(LOOMWRIGHT_GH_BIN="$SGR/bin/gh" bash "$S" lane-wait "$SGRF" --interval 1 --timeout 2 2>&1)"; rm -f "$SGP/.supervisor/automate/$SGPAR.lane-wait-seen"
has "NQ5 lane-wait's act line points at the structured question" "$out" "relay its AUT-NOPR question (Defer / Drop) from lane-status --inbox"
check "NQ5b unanswered ⇒ nothing decided, still ONE question" "$(nq_inbox | jq length)|$([ -d "$SGL/L2" ] && echo kept)|$(nq_sums)" "1|kept|$nq_before"
nq_doc="$SGR/nq-doc.json"; printf '{"schema_version":1,"lanes":[{"lane":"L1","item":"reqs/x.md","state":"running","reason":"","pr":null,"questions":[],"held_for_load":null,"hold":null},{"lane":"L2","item":"reqs/y.md","state":"no_pr_stop","reason":"launch_pad_blocked","pr":null,"questions":[],"held_for_load":null,"hold":null}],"run_status":"running","active":true,"park_reason":null,"hold":null}\n' > "$nq_doc"
out="$(LOOMWRIGHT_LANES_HELPERS="$HERE/automate-helpers.sh" LOOMWRIGHT_LANES_FILL_STATUS="$nq_doc" bash "$S" lane-fill "$SGRF" --max 2 2>&1)"
has "NQ5c the other lane still runs" "$out" "lane-fill: running 1 of 2 lanes"
has "NQ5d … and the stopped lane's slot says what frees it" "$out" "answer its Defer / Drop question (AUT-NOPR) — lane-status <parent_runfile> --inbox lists it"

# NQ6 — a lane whose own question is still unanswered is that question's, never a second row
mkdir -p "$SGL/L2/.supervisor/inbox/questions"
printf '{"tool_use_id":"toolu_nq","asked_at":"2026-11-04T10:09:00Z","questions":[{"question":"Which?","header":"X","options":[{"label":"A"},{"label":"B"}]}]}\n' > "$SGL/L2/.supervisor/inbox/questions/toolu_nq.json"
check "NQ6 a lane with its own pending question lists that one alone" "$(nq_inbox | jq -c 'map(.tool_use_id)')" '["toolu_nq"]'
rm -f "$SGL/L2/.supervisor/inbox/questions/toolu_nq.json"

# NQ7 — lane-scope-decide's refusals stand, and a decision that was not applied records no answer
printf 'x\n' > "$SGL/L2/nq-dirty.txt"; nq_before="$(cksum < "$SGRF")"
out="$(nq_ans '{"answers":{"0":"Drop"}}' --owner-command "$OWN")"; rc=$?
check "NQ7 Drop on a dirty tree ⇒ refused exit 1, no answer recorded, the lane kept, the question still listed" \
  "$rc|$(cksum < "$SGRF")|$([ -d "$SGL/L2" ] && echo kept)|$(nq_inbox | jq length)" "1|$nq_before|kept|1"
rm -f "$SGL/L2/nq-dirty.txt"

# NQ8 — Defer: applied, recorded, and the same stop is never asked again
printf 'refine it\n' > "$T/nq-note.txt"
mkdir -p "$SGL/L2/.supervisor/inbox/owner-notes"   # … and an owner note the lane never read
printf '{"schema_version":1,"id":"note-20261225T120000Z-00000002","run_id":"r","note":"a","at":"2026-12-25T12:00:00Z"}\n' > "$SGL/L2/.supervisor/inbox/owner-notes/note-20261225T120000Z-00000002.json"
out="$(sq_env bash "$S" lane-answer "$SGL/L2" no_pr_stop --answer Defer --note-file "$T/nq-note.txt" --owner-command "$OWN" --via studio </dev/null 2>&1)"; rc=$?
check "NQ8 Defer ⇒ lane-scope-decide defer: the lane removed, its Queue row left unchecked" \
  "$rc|$([ -d "$SGL/L2" ] && echo kept || echo removed)|$(awk -F'\t' '$1 == "L2" { print $8 }' "$SGT")|$(grep -cxF -- '- [ ] reqs/y.md' "$SGRF" | tr -d ' ')" "0|removed|abandoned|1"
check "NQ8a the deferred lane's unread owner note is kept as closed unread" "$(jq -r '.notes[0].state' "$SGL/L2.notes.json" 2>&1)" "closed_unread"
rm -f "$SGL/L2.notes.json"
has "NQ8b a note is named as not carried" "$out" "lane-answer: note not delivered"
has "NQ8c the parent records the answer and its client, claiming no owner nobody named" "$(cat "$SGRF")" "no-PR stop: L2 answered AUT-NOPR: Defer (via studio)"
check "NQ8d the end record still reads deferred / no_pr_stop" "$(jq -c '[.via, .outcome, .reason_code]' "$SGL/L2.ended.json" 2>&1)" '["defer","deferred","no_pr_stop"]'
nq_text_pass
check "NQ8e a decided stop is never asked again: no inbox row, no block" "$(nq_inbox)|$(nq_guard "$nq_g" | grep -c 'no-PR stop:' | tr -d ' ')" "[]|0"
out="$(nq_ans '{"answers":{"0":"Drop"}}' --owner-command "$OWN")"; rc=$?
check "NQ8f … and a late second answer is refused, the item still queued" "$rc|$(grep -cxF -- '- [ ] reqs/y.md' "$SGRF" | tr -d ' ')" "1|1"

# NQ9 — Drop, and who chose
np_fx >/dev/null
out="$(nq_ans '{"answers":{"0":"Drop"}}' --owner-command "$OWN" --via studio-manager --answered-by 'manager, auto mode')"; rc=$?
check "NQ9 Drop ⇒ lane-scope-decide drop: the lane removed, the item checked off skipped" \
  "$rc|$([ -d "$SGL/L2" ] && echo kept || echo removed)|$(grep -c '^- \[x\] reqs/y.md.*# skipped:' "$SGRF" | tr -d ' ')" "0|removed|1"
has "NQ9b the parent names who chose when it was not the owner" "$(cat "$SGRF")" "no-PR stop: L2 answered AUT-NOPR: Drop (by manager, auto mode, via studio-manager)"
has "NQ9c … and the trail step a drop leaves is printed" "$out" "trail-pr $SGRF --reason skipped"
np_fx >/dev/null; nq_ans '{"answers":{"0":"Defer"}}' --owner-command "$OWN" --answered-by owner >/dev/null
has "NQ9d --answered-by owner is recorded as the owner's" "$(cat "$SGRF")" "no-PR stop: L2 owner answered AUT-NOPR: Defer (via cli)"

# mutation controls
np_fx >/dev/null
nq_m="$(sg_mut nq-rows '$(_lanes_stop_inbox_rows "$1" 2>/dev/null)"' '"')"
np_red "NQ-M1 the inbox rows dropped turns NQ1 red" "$nq_m" 1 "$([ -n "$nq_m" ] && nq_inbox "$nq_m" | jq length)"
nq_m="$(sg_mut nq-rc '[ "$rc" = 0 ] || return "$rc"' ':')"; printf 'x\n' > "$SGL/L2/nq-dirty.txt"
[ -z "$nq_m" ] || nq_ans --entry "$nq_m" '{"answers":{"0":"Drop"}}' --owner-command "$OWN" >/dev/null
np_red "NQ-M2 an unapplied decision recorded as answered turns NQ7 red" "$nq_m" 0 "$(grep -c 'answered AUT-NOPR' "$SGRF" | tr -d ' ')"
nq_gmut() { # <name> <sed program> — a guard mutant beside the real helpers, or nothing
  local d="$T/nqmut/$1" e; mkdir -p "$d"
  for e in "$HERE"/*; do [ "${e##*/}" = guard-lane-wait-armed.sh ] || ln -s "$e" "$d/" 2>/dev/null; done
  sed "$2" "$nq_g" > "$d/guard-lane-wait-armed.sh"
  if ! cmp -s "$nq_g" "$d/guard-lane-wait-armed.sh" && bash -n "$d/guard-lane-wait-armed.sh"; then printf '%s' "$d/guard-lane-wait-armed.sh"; fi
}
np_fx >/dev/null; nq_text_pass
nq_blocks() { nq_guard "$1" | grep -c 'no-PR stop: L2' | tr -d ' '; }
nq_m="$(nq_gmut off 's/^  if \[ -n "\$STOPPED" \]; then$/  if false; then/')"
np_red "NQ-M3 the guard's no-PR stop condition disabled turns NQ2 red" "$nq_m" 1 "$([ -n "$nq_m" ] && nq_blocks "$nq_m")"
nq_guard "$nq_g" >> "$nq_tr"
nq_m="$(nq_gmut again 's/^      stop_raised "\$lane" "\$at" || /      /')"
np_red "NQ-M4 the once-per-stop check dropped turns NQ3 red" "$nq_m" 0 "$([ -n "$nq_m" ] && nq_blocks "$nq_m")"
rm -rf "$SGP/.supervisor/run.lock"; rm -f "$nq_tr"
