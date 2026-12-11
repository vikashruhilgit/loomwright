# test-automate-next-step.d/13b-merge-parked-pins.sh — part of test-automate-next-step.sh (TNS_PARTS / TNS_GROUPS / its
# `pg_want 13b-merge-parked-pins` line): the PIN rows of 13-merge-parked.sh — each --merge-parked leg turns red under
# its own one-line driver (or runfile.sh) mutant. Split out of 13-merge-parked.sh verbatim (2026-12-11) so the legs
# and the pins run in separate pool groups; both source 13-merge-parked-lib.sh for the fixture and the legs.
if [ "${BASH_SOURCE[0]}" = "$0" ]; then
  exec "${BASH:-bash}" "$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)/test-automate-next-step.sh" --part 13b-merge-parked-pins
fi
echo "-- MP pins. --merge-parked: each leg red under its own mutant"
. "$TNS_D/13-merge-parked-lib.sh"

# PIN — each leg turns red under its own mutant (the brief's Pin mutations rows; every mutant gated on its anchor
# once, non-empty, differs, bash -n — build_mutant / build_rf_mutant)
if [ "${NS_SKIP_MUTANTS:-}" != 1 ]; then
  mp_pin() { # <name> <leg fn> <anchor> <replacement> <what>
    local m; LEG_MSG=""
    if m="$(build_mutant "mp$1" "$3" "$4")"; then
      if "$2" "$m"; then no "MP pin $1: the leg stayed green with $5"
      else ok "MP pin $1: $5 ⇒ the leg turns red (${LEG_MSG:0:120})"; fi
    else no "MP pin $1: mutant not built ($5)"; fi
  }
  mp_pin AC5s mp_ac5 '  rs="$(ns_kv "$l" ready_sha)"' '  rs="$(st ready_sha)"' 'ready_sha read from the sidecar'
  mp_pin AC5t mp_ac5 '  tr="$(ns_kv "$l" termination_reason)"' '  tr="$(st termination_reason)"' 'termination_reason read from the sidecar'
  mp_pin AC20 mp_ac6 '    ns_once once_dr_ready ns_current_line "- ready_sha:"' '    : ns_once once_dr_ready ns_current_line "- ready_sha:"' 'the drain-result ready line not written'
  mp_pin AC6k mp_ac6 '  if [ "$dec" = READY ] && [ -n "$rs" ]; then' '  if [ "$dec" = READY ] && [ "$kind" != fixnow ] && [ -n "$rs" ]; then' 'the ready line skipped for a fix-now re-drain'
  mp_pin AC6t mp_ac6 '| termination_reason: $tr" "- owned_drain_started:|- pending_decisions:"' '| termination_reason: $(st termination_reason)" "- owned_drain_started:|- pending_decisions:"' "the first drain's termination_reason written"
  mp_pin AC24 mp_ac24 '    ns_die2 "--result: a READY DRAIN report must carry ready_sha (the PR head the drain ended READY on) — nothing written"' '    :' 'the READY-needs-ready_sha refusal deleted'
  mp_pin AC8 mp_ac8 '    [ "$rc" != 0 ] || { ns_mp_due ready_stale_feedback' '    true || { ns_mp_due ready_stale_feedback' 'the newer-than-ready_at check deleted'
  mp_pin AC9 mp_ac9 '[ "$ba" -gt 0 ]' '[ "$ba" -gt 999 ]' 'behind_by compared with 999'
  mp_pin AC10 mp_ac10 '  [ "$cur" = "$live" ] || {' '  true || {' 'the HEAD-vs-live-head check deleted'
  mp_pin AC15 mp_ac15 '  ns_sha_ok "$rs" && ns_iso_ok "$ra" && [ -n "$tr" ] || { ns_mp_due ready_sha_missing' \
    '  ns_sha_ok "$rs" || rs="$(ns_pr_head "$PR")"; ns_iso_ok "$ra" || ra="$(ns_ts)"; [ -n "$tr" ] || tr=converged; false && { ns_mp_due ready_sha_missing' 'a missing ready_sha replaced by the live head'
  mp_pin AC2 mp_ac1 '  ns_awaiting_go "$m"' '  ns_terminate' 'the MERGE tail routed to ns_terminate (running)'
  mp_pin AC2m mp_ac1 '  ns_awaiting_go "$m"' '  ns_awaiting_go' "the superseded-drain default awaiting_go message"
  mp_pin AC12 mp_ac12 '  ns_release   # the merge-park releases the run lock' '  :' 'the guard park keeps the run lock'
  mp_pin AC12g mp_ac12 'the item stays awaiting_merge"; NEXT=merge-park ;;' 'the item stays awaiting_merge"; NEXT=dismissed ;;' "a gate PARK routed to ns_gate_eval's decision step"
  mp_pin AC14 mp_ac14 '    st_del flag_mode' '    :' 'flag_mode kept on the parked-open-PR --resume --auto-merge'
  mp_pin AC17 mp_ac17 '  ns_lane && { ns_mp_refuse "merge_parked_in_lane' '  false && { ns_mp_refuse "merge_parked_in_lane' 'the lane refusal deleted'
  mp_pin AC1 mp_ac1 '"$PR" ${SID:+--session-id "$SID"} 2>/dev/null)"   # WITH its trail' '"$PR" --no-trail ${SID:+--session-id "$SID"} 2>/dev/null)"   # WITH its trail' "the closeout run --no-trail (sync's)"
  mp_pin AC3 mp_ac3 '  [ "$n" = 0 ] && { ns_terminate; return; }' '  [ "$n" = 0 ] && { ns_awaiting_go; return; }' 'no items remain routed to awaiting_go'
  mp_pin AC4 mp_ac7 '  [ "$live" = "$rs" ] || { ns_mp_due head_sha_moved' '  [ "$live" = "$rs" ] || { NEXT=drain; return 0; ns_mp_due head_sha_moved' 'the head-moved branch routed to the drain'
  mp_pin AC7 mp_ac7 '  [ "$live" = "$rs" ] || { ns_mp_due head_sha_moved' '  true || { ns_mp_due head_sha_moved' 'the live-head-vs-ready_sha comparison deleted'
  mp_pin AC11 mp_ac11 '  ns_lock acquire || { ns_mp_refuse "run_lock_held' '  true || { ns_mp_refuse "run_lock_held' 'the run-lock acquire before gate-eval deleted'
  mp_pin RACE mp_race '  [ "$ITEM|$STATUS|$PR|$odr" = "$pre" ] || {' '  true || {' 'the re-read after the lock deleted'
  mp_pin AC13 mp_ac13 '  ns_dismissed || return 1' '  ns_dismissed || return 1; while IFS="$TAB" read -r _k _p; do [ -n "$_p" ] && bash "$H" dismissed-decide "$RF" "$_p" follow-up --auto >/dev/null 2>&1; done < <(ns_undecided)' 'undecided drafts followed up --auto after MERGE'
  mp_pin AC16 mp_ac16 '  [ "$STATUS" = awaiting_merge ] && [ "$odr" = READY ] || {' '  true || {' 'the status refusal deleted'
  mp_pin AC18c mp_ac18 "    *) # closed unmerged or vanished: RECONCILE's report — a human resolves it; never checked off" '    *) NEXT=merge-finish; return 0 ;; zz-never)' 'a CLOSED PR sent to the check-off'
  mp_pin AC18t mp_ac18 '  NEXT=merge-finish' '  ns_after_reconcile' "the MERGED tail routed to ns_after_reconcile (trail-gate)"
  mp_pin AC18g mp_ac18 '    merged) st_set mp_how already; NEXT=merge-closeout ;;' '    merged) st_set mp_how already; NEXT=merge-gate ;;' 'a MERGED PR sent to gate-eval first'
  mp_pin LEFT mp_left 'st_set leftovers "$cls"; st_set after_leftover merge-finish; NEXT=leftover' 'st_set leftovers "$cls"; NEXT=leftover' 'after_leftover left unset (checkoff → terminate → running)'
  LEG_MSG=""
  if mp_rfm="$(build_rf_mutant mp-rf '    c && dready == 1 && /^- ready_sha:/ { next }')"; then
    if mp_ac24 "$DRIVER" "$mp_rfm"; then no "MP pin AC24d: the leg stayed green with runfile.sh's - ready_sha: drop line deleted"
    else ok "MP pin AC24d: runfile.sh's - ready_sha: drop line deleted ⇒ the leg turns red (${LEG_MSG:0:120})"; fi
  else no "MP pin AC24d: runfile mutant not built"; fi
  LEG_MSG=""
  if mp_rfm="$(build_rf_mutant mp-rf-pend '    c && dpend == 1 && /^- pending_decisions:/ { next }')"; then
    if mp_pend "$DRIVER" "$mp_rfm"; then no "MP pin PEND: the leg stayed green with runfile.sh's - pending_decisions: drop line deleted"
    else ok "MP pin PEND: runfile.sh's - pending_decisions: drop line deleted ⇒ the leg turns red (${LEG_MSG:0:120})"; fi
  else no "MP pin PEND: runfile mutant not built"; fi
fi
