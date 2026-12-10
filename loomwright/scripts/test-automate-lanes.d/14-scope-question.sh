declare -F tal_pgrep >/dev/null && [ -n "${T:-}" ] && [ -d "$T" ] || { echo "${BASH_SOURCE[0]##*/}: run via test-automate-lanes.sh, never standalone (its kills need the suite's \$T)" >&2; exit 2; }
# test-automate-lanes.d/14-scope-question.sh — sourced by test-automate-lanes.sh (after 08-scope-regate: it reuses the
# SG fixture — sg_wave / sg_lane / sg_fx1 / sg_fx5, $SGR / $SGL / $SGP / $SGRF / $SGT / $SGH — and its launch stub).
#
# SQ — a scope re-gate decision the coordinator cannot ask is the OWNER's question (run automate-2026-12-09-005520,
# 2026-12-10 13:23Z: L6's `lane-scope-check` printed `clear` + 2 `widening` paths, the headless coordinator asked
# nothing and re-armed lane-wait, and L6 sat held 15 min with no question a host could show or answer). The held lane
# is listed by `lane-status --inbox` (text and --json) with the question's real header (LP-SCOPE for a widening alone,
# AUT-OVERLAP for an overlap or an unreadable set), its labels and the lane; `lane-answer <lane> scope_hold` records the
# owner's label and applies the matching `lane-scope-decide` with that --gate. A clear hold with no widening is no
# owner decision (`scope_clear`, no options, no answer accepted).
#
# LH — a HELD answer is delivered while the coordinator waits (L6, 13:42Z: `lane-answer` printed HELD — load busy, the
# answer stayed answer_pending, and lane-wait counted answer_pending as live, so it never woke the coordinator).
# lane-wait now reports `deliver <lane> <id>` once admission would let the delivery through.
echo "-- SQ. scope re-gate question for the owner; LH. held answer delivered while lane-wait runs"
sq_env() { LOOMWRIGHT_LANES_HELPERS="$SGH" LOOMWRIGHT_LANES_SCOPE_LAUNCH="bash $SGR/launch.sh" LOOMWRIGHT_GH_BIN="$SGR/bin/gh" "$@"; }
sq_inbox() { sq_env bash "$S" lane-status "$SGRF" --inbox --json 2>/dev/null | jq -c '[.questions[] | select(.lane == "L2")]' 2>/dev/null; }
sq_ans() { printf '%s' "$1" | sq_env bash "$S" lane-answer "$SGL/L2" scope_hold "${@:2}" 2>&1; }
sq_lrf="$SGL/L2/.supervisor/automate/$SGPAR-L2.md"
SQ_WIDEN='
## Scope widening
- src/c/new.ts — the new module
- src/c/other.ts — its helper
- decision: pending-coordinator'
# sq_fx_widen — the L6 shape: clear against the sibling, two pending-coordinator widening paths
sq_fx_widen() { sg_wave; sg_lane 1 reqs/x.md "$SG_B1" null; sg_lane 2 reqs/y.md '  - "src/b/two.ts"'; printf '%s\n' "$SQ_WIDEN" >> "$SGL/L2/.supervisor/jobs/pending/L2.md"; : > "$SGR/launch.log"; }

# SQ1 — the held lane is the owner's LP-SCOPE question in the inbox
sq_fx_widen
j="$(sq_inbox)"
check "SQ1 --inbox --json: a clear hold with widening is ONE LP-SCOPE question for the lane (id scope_hold)" \
  "$(jq -c '[length, .[0].tool_use_id, .[0].header, .[0].options]' <<<"$j" 2>&1)" '[1,"scope_hold","LP-SCOPE",["Extend Touches","Revise plan","Stop"]]'
has "SQ1b … whose question names the widening paths" "$(jq -r '.[0].question' <<<"$j")" "src/c/new.ts, src/c/other.ts"
hasnt "SQ1c … and is not an instruction to the coordinator" "$(jq -r '.[0].question' <<<"$j")" "run lane-scope-check"
has "SQ1d the text view lists it under LP-SCOPE with its labels" "$(sq_env bash "$S" lane-status "$SGRF" --inbox 2>&1)" "options: Extend Touches | Revise plan | Stop"

# SQ2 — refusals write nothing
sq_before="$(cksum < "$sq_lrf")$(cksum < "$SGL/L2/.supervisor/jobs/pending/L2.md")"
out="$(sq_ans '{"answers":{"0":"Serialize"}}' --owner-command "$OWN")"; rc=$?
check "SQ2 a label the question does not offer ⇒ refused exit 1, nothing written" \
  "$rc|$(cksum < "$sq_lrf")$(cksum < "$SGL/L2/.supervisor/jobs/pending/L2.md")|$(grep -c . "$SGR/launch.log" | tr -d ' ')" "1|$sq_before|0"
has "SQ2b … naming the label" "$out" '"Serialize" is not one of its options'
out="$(sq_ans '{"answers":{"0":"Extend Touches"}}')"; rc=$?
check "SQ2c no owner command ⇒ BLOCKED exit 3, nothing written" \
  "$rc|$(printf '%s\n' "$out" | head -1)|$(cksum < "$sq_lrf")$(cksum < "$SGL/L2/.supervisor/jobs/pending/L2.md")" \
  "3|lane-answer: BLOCKED — L2 — no owner-invoked command — need the owner|$sq_before"

# SQ3 — Extend Touches ⇒ lane-scope-decide continue --gate LP-SCOPE: widening accepted, released, relaunched
out="$(sq_ans '{"answers":{"0":"Extend Touches"}}' --owner-command "$OWN" --via studio)"; rc=$?
if [ "$rc" = 0 ] && grep -qx -- '- pause_reason: null' "$sq_lrf" && grep -q ' scope re-gate released (continue)$' "$sq_lrf" \
   && grep -qx -- "- accepted: LP-SCOPE $(date -u +%Y-%m-%d)" "$SGL/L2/.supervisor/jobs/pending/L2.md" \
   && grep -qF "LAUNCH $SGL/L2 --continue --owner-command $OWN" "$SGR/launch.log"; then
  ok "SQ3 Extend Touches ⇒ continue --gate LP-SCOPE: widening accepted, the hold released, lane-launch --continue"
else bad "SQ3 Extend Touches" "rc=$rc out=[$out] launch=[$(cat "$SGR/launch.log")]"; fi
has "SQ3b the parent run file records the owner's answer, its gate and client" "$(cat "$SGRF")" "scope re-gate: L2 owner answered LP-SCOPE: Extend Touches (via studio)"
check "SQ3c … and the inbox no longer lists the lane" "$(sq_inbox)" "[]"
out="$(sq_ans '{"answers":{"0":"Extend Touches"}}' --owner-command "$OWN")"; rc=$?
check "SQ3d answering again (no longer held) ⇒ refused exit 1" "$rc|$(printf '%s\n' "$out" | grep -c 'refused' | tr -d ' ')" "1|1"

# SQ4 — Stop ⇒ drop --gate LP-SCOPE: the lane leaves, its Queue row is checked off # skipped:
sq_fx_widen
out="$(sq_ans '{"answers":{"0":"Stop"}}' --owner-command "$OWN")"; rc=$?
check "SQ4 Stop ⇒ drop --gate LP-SCOPE: the lane removed, the item checked off skipped" \
  "$rc|$([ -d "$SGL/L2" ] && echo kept || echo removed)|$(grep -c '^- \[x\] reqs/y.md.*# skipped:' "$SGRF" | tr -d ' ')" "0|removed|1"

# SQ5 — an overlap is AUT-OVERLAP, Serialize offered (one other lane) and mapped to --after that lane
sg_fx1; : > "$SGR/launch.log"
j="$(sq_inbox)"
check "SQ5 an overlap ⇒ AUT-OVERLAP with the catalog's labels" \
  "$(jq -c '[.[0].header, .[0].options]' <<<"$j" 2>&1)" '["AUT-OVERLAP",["Serialize","Continue in parallel","Defer to next wave","Revise"]]'
has "SQ5b … the question names the shared file and the other lane" "$(jq -r '.[0].question' <<<"$j")" "src/shared.ts with L1"
out="$(sq_ans '{"answers":{"0":"Serialize"}}' --owner-command "$OWN")"; rc=$?
if [ "$rc" = 0 ] && grep -q ' scope re-gate: scope_wait L1 (serialize)$' "$sq_lrf" && grep -qx -- '- pause_reason: scope_hold' "$sq_lrf"; then
  ok "SQ5c Serialize ⇒ serialize --after L1 --gate AUT-OVERLAP: scope_wait L1 recorded, still held"
else bad "SQ5c Serialize" "rc=$rc out=[$out]"; fi
check "SQ5d … the inbox now shows the wait, with no options (nothing to answer)" "$(sq_inbox | jq -c '[.[0].header, .[0].options]')" '["scope_wait",[]]'
sg_fx1; : > "$SGR/launch.log"
out="$(sq_ans '{"answers":{"0":"Continue in parallel"}}' --owner-command "$OWN")"; rc=$?
has "SQ5e Continue in parallel ⇒ continue --gate AUT-OVERLAP (the parent line names the shared files)" "$rc|$(cat "$SGRF")" "scope re-gate: L2 continue in parallel — shares src/shared.ts with L1"
sg_fx1
out="$(sq_ans '{"answers":{"0":"Defer to next wave"}}' --owner-command "$OWN")"; rc=$?
check "SQ5f Defer to next wave ⇒ defer --gate AUT-OVERLAP: removed, table state abandoned, Queue row left open" \
  "$rc|$([ -d "$SGL/L2" ] && echo kept || echo removed)|$(awk -F'\t' '$1 == "L2" { s = $8 } END { print s }' "$SGT")|$(grep -c '^- \[ \] reqs/y.md' "$SGRF" | tr -d ' ')" "0|removed|abandoned|1"

# SQ6 — an unreadable set is AUT-OVERLAP with no lane to serialize after (Serialize not offered)
sg_fx5
check "SQ6 unreadable (no saved brief) ⇒ AUT-OVERLAP without Serialize" \
  "$(sq_inbox | jq -c '[.[0].header, .[0].options]')" '["AUT-OVERLAP",["Continue in parallel","Defer to next wave","Revise"]]'

# SQ7 — a clear hold with no widening is no owner decision
sg_wave; sg_lane 1 reqs/x.md "$SG_B1" null; sg_lane 2 reqs/y.md '  - "src/b/two.ts"'
check "SQ7 clear, no widening ⇒ scope_clear, no options" "$(sq_inbox | jq -c '[.[0].header, .[0].options]')" '["scope_clear",[]]'
out="$(sq_ans '{"answers":{"0":"Continue"}}' --owner-command "$OWN")"; rc=$?
check "SQ7b … and lane-answer refuses it (exit 1), still held" "$rc|$(grep -c '^- pause_reason: scope_hold' "$sq_lrf" | tr -d ' ')" "1|1"

# LH — lane-wait wakes the coordinator to deliver a HELD answer once load allows
sg_wave; sg_lane 1 reqs/x.md "$SG_B1" null; sg_lane 2 reqs/y.md '  - "src/b/two.ts"' null
awk -F'\t' -v OFS='\t' '$1 == "L1" { $8 = "removed" } $1 == "L2" { $8 = "held_for_load"; $10 = "load busy" } { print }' "$SGT" > "$SGT.t" && mv "$SGT.t" "$SGT"
mkdir -p "$SGL/L2/.supervisor/inbox/questions" "$SGL/L2/.supervisor/inbox/answers"
printf '{"id":"toolu_lh1","asked_at":"2026-11-04T10:10:00Z","questions":[{"question":"Ship it?","header":"Ship","options":[{"label":"Yes"},{"label":"No"}]}]}\n' \
  > "$SGL/L2/.supervisor/inbox/questions/toolu_lh1.json"
printf '{"type":"result","subtype":"success","stop_reason":"tool_deferred","session_id":"sess-lh","deferred_tool_use":{"id":"toolu_lh1"}}\n' > "$SGL/L2.stream.log"
printf '{"schema_version":1,"lane":"L2","tool_use_id":"toolu_lh1","answers":{"0":"Yes"},"note":null,"via":"cli","held_at":"2026-11-04T10:11:00Z"}\n' \
  > "$SGP/.supervisor/automate/$SGPAR.L2.answer-pending.json"
printf 'question L2 toolu_lh1\n' > "$SGP/.supervisor/automate/$SGPAR.lane-wait-seen"   # the question itself was relayed already
check "LH0 fixture: the lane reads answer_pending" \
  "$(sq_env bash "$S" lane-status "$SGRF" --json 2>/dev/null | jq -r '.lanes[] | select(.lane == "L2") | .state')" answer_pending
out="$(STUB_LOAD=overloaded sq_env bash "$S" lane-wait "$SGRF" --interval 1 --timeout 2 2>&1)"; rc=$?
check "LH1 load still holds the delivery ⇒ lane-wait keeps waiting (timeout, nothing reported)" "$rc|$out" "0|lane-wait: timeout after 2s — nothing new"
out="$(STUB_LOAD=ok sq_env bash "$S" lane-wait "$SGRF" --interval 1 --timeout 5 2>&1)"; rc=$?
has "LH2 load allows ⇒ lane-wait reports the held answer as deliverable" "$rc|$out" "0|lane-wait: deliver L2 toolu_lh1 — "
has "LH2b … naming the delivery command" "$out" "lane-answer $SGL/L2 --deliver-pending --owner-command"
has "LH2c … and a deliver hint line" "$(printf '%s\n' "$out" | tail -1)" "lane-wait: deliver — "
out="$(STUB_LOAD=ok sq_env bash "$S" lane-wait "$SGRF" --interval 1 --timeout 2 2>&1)"
check "LH3 reported once: the next watcher, nothing changed, times out" "$out" "lane-wait: timeout after 2s — nothing new"
out="$(STUB_LOAD=overloaded sq_env bash "$S" lane-wait "$SGRF" --interval 1 --timeout 2 2>&1)"
out="$(STUB_LOAD=ok sq_env bash "$S" lane-wait "$SGRF" --interval 1 --timeout 5 2>&1)"
has "LH4 a delivery held again (load busy in between) is reported again once load allows" "$out" "lane-wait: deliver L2 toolu_lh1 — "
rm -f "$SGP/.supervisor/automate/$SGPAR.L2.answer-pending.json" "$SGP/.supervisor/automate/$SGPAR.lane-wait-seen"

# SQ8 — the labels the builder offers (and maps) are lane-policy.sh catalog's for the two gates
check "SQ8 LP-SCOPE / AUT-OVERLAP labels equal the catalog's" \
  "$(bash "$HERE/lane-policy.sh" catalog 2>/dev/null | awk -F'\t' '$1 == "LP-SCOPE" || $1 == "AUT-OVERLAP" { print $1 "=" $3 }' | sort | tr '\n' ' ')" \
  "AUT-OVERLAP=Serialize|Continue in parallel|Defer to next wave|Revise LP-SCOPE=Extend Touches|Revise plan|Stop "

# SQ9 — --without-gate-optout on a scope answer reaches the relaunch (it was accepted and dropped)
sq_fx_widen
out="$(sq_ans '{"answers":{"0":"Extend Touches"}}' --owner-command "$OWN" --without-gate-optout)"; rc=$?
has "SQ9 a scope answer's --without-gate-optout is passed to lane-launch --continue" "$rc|$(cat "$SGR/launch.log")" \
  "0|LAUNCH $SGL/L2 --continue --owner-command $OWN --without-gate-optout"
sq_fx_widen
out="$(sq_ans '{"answers":{"0":"Extend Touches"}}' --owner-command "$OWN")"
hasnt "SQ9b … and never without it" "$(cat "$SGR/launch.log")" "--without-gate-optout"
