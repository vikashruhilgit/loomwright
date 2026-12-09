if [ "${BASH_SOURCE[0]}" = "$0" ]; then exec "${BASH:-bash}" "$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)/test-automate-next-step.sh" --part 05-fresh-phases; fi
echo "-- F. fresh phase sessions (automate-speed/09): the default, without --inline-phases"
LEG_MSG=""
if leg_fresh_walk "$DRIVER"; then ok "F1 (AC1): PICK (phase-check ok) → three fresh spawns — launch-pad, supervisor, drain, in that order — each a runnable phase-launch line (BLOCKED, exit 3, without an owner command); ONE session_id <sid> (<item>) phase=<phase> line per phase, three distinct ids (the Supervisor one from state.md), plus ONE session_id coord-1 (<item>) phase=driver line for the coordinator itself (the --inline-phases goldens write none)"
else no "F1: $LEG_MSG"; fi
LEG_MSG=""
if leg_fresh_unavailable "$DRIVER"; then ok "F2 (AC3): phase-check unavailable (no --permission-prompt-tool) / a session id phase-launch cannot carry ⇒ the phase_relay_unavailable park at phase-guard: no picked line, no current-set, no spawn, no RECONCILE, the run lock released"
else no "F2: $LEG_MSG"; fi
LEG_MSG=""
if leg_fresh_plan_mapping "$DRIVER"; then ok "F3 (AC7): LAUNCH_PAD_RESULT discarded / blocked / aborted / *_non_interactive / malformed / rubric dropped / a died phase ⇒ the no-PR line with /autonomous PLAN step 4's status_reason, no Supervisor spawn, no suppress; saved (and a malformed block or a died phase + ONE new brief) ⇒ the Supervisor phase spawn; a died phase + two new briefs ⇒ concurrent_session_detected"
else no "F3: $LEG_MSG"; fi
if leg_fresh_state_stale "$DRIVER"; then ok "F3b (review fixes): a stale .supervisor/state.md (older than the Supervisor phase spawn) + phase_died ⇒ the REPORTED session id on the phase=supervisor line (none reported ⇒ no line); a state.md naming the coordinator is not the phase's; an open PR on a FRESH state.md's branch is named on the no-PR line, a stale one's never — nor one the run file already records (exact URL, never a prefix), nor on a gh failure; GNU and BSD stat both read the mtime, garbage fails closed"
else no "F3b: $LEG_MSG"; fi
LEG_MSG=""
if leg_fresh_died_adopt "$DRIVER"; then ok "F3d (phase_died + PR): a Supervisor phase that opened its PR then died is ADOPTED, never re-planned — live: OPEN ⇒ current-set + the owned drain spawn (a bare call re-prints it); MERGED ⇒ SYNC closeout + check-off, no drain; no PR ⇒ the no-PR line, done/stopped, pr: null; --resume on an older driver's run file (the phase left PR <url> open on <branch>, pr: null) ⇒ RECONCILE adopts it: OPEN ⇒ the owned drain, no second picked line; MERGED ⇒ closeout, check-off, PICK moves on"
else no "F3d: $LEG_MSG"; fi
adopt_mutant() { # <name> <anchor> <replacement> — each adoption branch is load-bearing: its mutant turns F3d red
  local m
  if m="$(build_mutant "adopt-$1" "$2" "$3" 2>"$WORK/adopt.err")"; then
    LEG_MSG=""
    if leg_fresh_died_adopt "$m"; then no "F3d-M ($1): the mutant still passes F3d — the pin is vacuous"
    else ok "F3d-M ($1): the mutant turns F3d red (${LEG_MSG:0:120})"; fi
  else no "F3d-M ($1): mutant not built: $(cat "$WORK/adopt.err")"; fi
}
if [ "${NS_SKIP_MUTANTS:-}" != 1 ]; then
  adopt_mutant live-off '      if [ -n "$dpr" ]; then' '      if false; then'
  adopt_mutant reconcile-off 'if ! dl="$(ns_died_line_pr)"; then' 'if true; then'
  adopt_mutant merged-drains 'if [ "$(st adopted_merged)" = true ]; then NEXT=sync; else NEXT=drain; fi' 'NEXT=drain'
fi
LEG_MSG=""
if leg_fresh_died_head_adopt "$DRIVER"; then ok "F3e (phase_died, no annotation): --resume adopts the ONE open PR on the checkout's feature/ branch (also after a bare re-pick) ⇒ the owned drain, never a re-plan; zero or two open PRs ⇒ no adoption (two named on one line), the re-pick's Launch Pad; the checkout on main ⇒ no lookup"
else no "F3e: $LEG_MSG"; fi
LEG_MSG=""
if leg_fresh_died_continue "$DRIVER"; then ok "F4d (phase_died + in-progress brief): a re-pick continues the died Supervisor run (--continue task: <saved brief>), no Launch Pad; the brief in done/ ⇒ the Launch Pad spawn"
else no "F4d: $LEG_MSG"; fi
died_mutant() { # <name> <leg> <case> <anchor> <replacement> — each new phase_died resume guard is load-bearing; the
  # mutant runs only the one case its guard decides
  local m
  if m="$(build_mutant "died-$1" "$4" "$5" 2>"$WORK/died.err")"; then
    LEG_MSG=""
    if "$2" "$m" "$3"; then no "F3e/F4d-M ($1): the mutant still passes $2 — the pin is vacuous"
    else ok "F3e/F4d-M ($1): the mutant turns $2 red (${LEG_MSG:0:120})"; fi
  else no "F3e/F4d-M ($1): mutant not built: $(cat "$WORK/died.err")"; fi
}
if [ "${NS_SKIP_MUTANTS:-}" != 1 ]; then
  died_mutant head-off leg_fresh_died_head_adopt one 'dl="$(ns_died_head_pr)" || hrc=$?' 'hrc=1'
  died_mutant guess-between leg_fresh_died_head_adopt two 'if [ "$n" -ge 2 ]; then printf' 'if false; then printf'
  died_mutant any-branch leg_fresh_died_head_adopt on-main 'case "$br" in feature/?*) ;; *) return 1 ;; esac' ':'
  died_mutant continue-off leg_fresh_died_continue inprogress 'index(last, "ran /autonomous — no PR: phase_died (") != 1)) exit' '1)) exit'
fi
if leg_fresh_owner_session "$DRIVER"; then ok "F3c (review fixes): a re-printed fresh launch line is rebuilt from the re-printing session's identity — coord-1's re-print byte for byte; coord-2's re-print, the bare re-print after it and the bare --result's Supervisor spawn carry --coordinator-session coord-2 and no owner command (or coord-2's own when it gave one); coord-1 and coord-2 each get ONE phase=driver line, the re-prints none"
else no "F3c: $LEG_MSG"; fi
if leg_fresh_checkpoint "$DRIVER"; then ok "F4 (wave 7, L23): a re-pick (--start pick) / --start run of an item whose last RUN checkpointed, its brief still in .supervisor/jobs/in-progress/ ⇒ the Supervisor phase spawn /loomwright:supervisor --continue task: <id> (the line's id, else the brief saved before it), no Launch Pad spawn; no in-progress brief ⇒ the Launch Pad spawn; a newer saved brief after the checkpoint ⇒ that brief"
else no "F4: $LEG_MSG"; fi
LEG_MSG=""
if leg_no_pr_stop "$DRIVER"; then ok "F4n (no_pr_stop): an owner's no-PR stop parks with the requirement's fingerprint and a bare call re-prints it; --resume on the unchanged requirement parks again (also after a PICK-time park overwrote pause_reason); an edit or a # skipped: check-off moves it on; a gate's stop re-picks on --resume; phase_died and a malformed block stay done/stopped, unparked"
else no "F4n (no_pr_stop): $LEG_MSG"; fi
npm_mutant() { # <name> <anchor> <replacement>
  local m
  if m="$(build_mutant "noprstop-$1" "$2" "$3" 2>"$WORK/npm.err")"; then
    LEG_MSG=""
    if leg_no_pr_stop "$m"; then no "F4n-M ($1): the mutant still passes F4n — the pin is vacuous"
    else ok "F4n-M ($1): the mutant turns F4n red (${LEG_MSG:0:120})"; fi
  else no "F4n-M ($1): mutant not built: $(cat "$WORK/npm.err")"; fi
}
npm_mutant no-park 'launch_pad_blocked|user_discarded_at_phase_6|' 'user_discarded_at_phase_6|'
npm_mutant no-guard 'if held="$(ns_no_pr_stop_unchanged)"; then' 'if false; then'
npm_mutant fallback-is-owner 'if [ -z "$fb" ] || [ "$sr" != user_discarded_at_phase_6 ]; then' 'if true; then'
if leg_inline_checkpoint "$DRIVER"; then ok "F4i (--inline-phases): an inline checkpoint RUN report (supervisor_checkpoint, its SUPERVISOR_RESULT's task_id) writes the no-PR line with --continue task: <id>; the re-pick / --start run with the brief in .supervisor/jobs/in-progress/ ⇒ the inline /loomwright:supervisor --continue task: <id> spawn (--non-interactive / --cheap / --max-tokens forwarded, --notify dropped), then asking for the SUPERVISOR_RESULT; no in-progress brief ⇒ the /autonomous spawn"
else no "F4i: $LEG_MSG"; fi
if leg_lane_cheap "$DRIVER"; then ok "F4j (lanes): inside a lane, lane.json \"cheap\": true puts --cheap on the RUN spawn with no --cheap given; a lane.json without it, or no lane.json (a sequential run), gets none"
else no "F4j (lanes): lane.json cheap ⇒ --cheap on the RUN spawn — $LEG_MSG"; fi
if leg_lane_scope_hold "$DRIVER"; then ok "F4k (lane-scope-regate B1/B3/B7): lane.json parallel: 2 ⇒ the launch-pad saved line, then the scope_hold park (## Status: paused, item still running, no Supervisor spawn); held ⇒ --start run refused, a bare call re-prints the park; released ⇒ a bare call is the Supervisor phase on the saved brief (no second Launch Pad); a revise release ⇒ a new Launch Pad phase naming the files to keep off; parallel: 1 / no lane.json ⇒ straight to the Supervisor phase"
else no "F4k (lane scope_hold): $LEG_MSG"; fi
# The brief's Pin mutations for the hold: each one-line driver edit turns F4k red.
lsh_mutant() { # <name> <anchor> <replacement>
  local m
  if m="$(build_mutant "scopehold-$1" "$2" "$3" 2>"$WORK/lsh.err")"; then
    LEG_MSG=""
    if leg_lane_scope_hold "$m"; then no "F4k-M ($1): the mutant still passes F4k — the pin is vacuous"
    else ok "F4k-M ($1): the mutant turns F4k red (${LEG_MSG:0:120})"; fi
  else no "F4k-M ($1): mutant not built: $(cat "$WORK/lsh.err")"; fi
}
lsh_mutant nohold 'if ns_scope_hold_due; then' 'if false; then'
lsh_mutant ge1 '[ "$n" -gt 1 ]' '[ "$n" -ge 1 ]'
lsh_mutant nosegbrief 'brief="$(st plan_brief)"; [ -n "$brief" ] || brief="$(ns_segment_brief)"' 'brief="$(st plan_brief)"'
