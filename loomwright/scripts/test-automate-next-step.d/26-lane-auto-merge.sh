# test-automate-next-step.d/26-lane-auto-merge.sh — part of test-automate-next-step.sh (TNS_PARTS / TNS_GROUPS / its
# `pg_want 26-lane-auto-merge` line): a lane that parks on its own PR (per-PR or single-lane mode) whose lane.json
# carries `auto_merge: true` (lane-create's record of the run's ONE merge setting) puts its READY park through the
# trusted gate. A gate MERGE parks the lane awaiting_merge with a `merged … through the merge gate` line — never the
# sequential SYNC / check-off (the lane closes out through its merge watcher or fleet-closeout) — and a lane without
# the key never reaches the gate, whatever the lane's own Run Config mode says. Reuses the gate-eval-merge golden.
if [ "${BASH_SOURCE[0]}" = "$0" ]; then
  exec "${BASH:-bash}" "$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)/test-automate-next-step.sh" --part 26-lane-auto-merge
fi
echo "-- LM. a per-PR lane with the run's merge setting on goes through the trusted gate"
LM_PR=https://github.com/vikashruhilgit/loomwright/pull/555
LM_READY="call: --non-interactive --result '{\"drain_result\":\"READY\",\"termination_reason\":\"converged\",\"ready_sha\":\"eb0e123e1584184cca438b53ed5145da79825acc\"}'"
lm_lane() { printf '%s' "file: \"\$ROOT/.supervisor/lane.json\" '$1'"; }
# (inline_run drives --inline-phases, which an N > 1 lane refuses, so the lane here is single-lane mode: it parks on
# its own PR exactly as a per-PR lane does — lane-park reads awaiting_merge for both — and takes the same route.)
# LM1 — single_lane + auto_merge ⇒ gate-eval MERGE, the lane's park (merged line, awaiting_merge), no SYNC, no check-off
inline_run gate-eval-merge "$(printf '%s\n' "$(lm_lane '{"lane":"L1","parallel":1,"single_lane":true,"auto_merge":true}')" "$LM_READY" "expect: park")"
if [ -z "$DRIVE_ERR" ] && in_order "$CASE_RF" "gate-eval: MERGE" "merged $LM_PR through the merge gate (gate-eval MERGE) — the lane closes out at its merge watcher or the next fleet-closeout" \
   && grep -q "^- item: .* | status: awaiting_merge " "$CASE_RF" \
   && ! grep -q "checked off " "$CASE_RF" && ! grep -q "closeout leftover" "$CASE_RF" \
   && grep -qxF -- '- [ ] .supervisor/requirements/automate-followups/39a-sweep-and-janitor.md' "$CASE_RF"; then
  ok "LM1: a lane parking on its own PR (single_lane) with auto_merge ⇒ gate-eval MERGE ⇒ the lane's awaiting_merge park with the merged line; no SYNC, no check-off (the lane closes out through its watcher)"
else no "LM1: lane MERGE route wrong: $DRIVE_ERR"; grep -E 'gate-eval|merged|parked|checked off|status:' "$CASE_RF" | sed 's/^/    /'; fi
# LM2 — the same lane WITHOUT auto_merge (its own Run Config still reads mode: auto-merge) ⇒ the gate is never called
inline_run gate-eval-merge "$(printf '%s\n' "$(lm_lane '{"lane":"L1","parallel":1,"single_lane":true}')" "$LM_READY" "expect: park")"
if [ -z "$DRIVE_ERR" ] && ! grep -q "gate-eval" "$CASE_RF" && grep -qF " parked awaiting_merge $LM_PR " "$CASE_RF"; then
  ok "LM2: a lane parking on its own PR without auto_merge (even with mode: auto-merge in its own Run Config) ⇒ no gate-eval, parked awaiting_merge for the owner"
else no "LM2: lane without the setting reached the gate or did not park: $DRIVE_ERR"; grep -E 'gate-eval|parked' "$CASE_RF" | sed 's/^/    /'; fi
# LM3 — a WAVE lane (neither per_pr nor single_lane) with auto_merge ⇒ never the gate: ready_for_release, its PR goes into the wave PR
inline_run gate-eval-merge "$(printf '%s\n' "$(lm_lane '{"lane":"L1","auto_merge":true}')" "$LM_READY" "expect: park")"
if [ -z "$DRIVE_ERR" ] && ! grep -q "gate-eval" "$CASE_RF" && grep -q " parked ready_for_release " "$CASE_RF"; then
  ok "LM3: a wave lane carrying auto_merge ⇒ no gate-eval, parked ready_for_release (the wave PR stays the owner's)"
else no "LM3: a wave lane reached the gate: $DRIVE_ERR"; grep -E 'gate-eval|parked' "$CASE_RF" | sed 's/^/    /'; fi
