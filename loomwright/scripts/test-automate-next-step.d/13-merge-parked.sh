# test-automate-next-step.d/13-merge-parked.sh — part of test-automate-next-step.sh (TNS_PARTS / TNS_GROUPS / its
# `pg_want 13-merge-parked` line): `automate-next-step.sh --merge-parked` (merge ONE parked awaiting_merge item
# through the existing gate, then stop), the durable `- ready_sha:` READY record and `--resume --auto-merge`'s
# park message. Sourced by the runner (its setup, helpers and counters); run directly — e.g. by
# run-pin-mutations.sh — it re-enters the runner for this part alone.
if [ "${BASH_SOURCE[0]}" = "$0" ]; then
  exec "${BASH:-bash}" "$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)/test-automate-next-step.sh" --part 13-merge-parked
fi
#
# THE CASE: reconcile-closeout-merged's run (item 39a parked awaiting_merge after a READY drain, safe mode, two
# undecided dismissed drafts), its ## Current given a `- ready_sha:` line at the scratch checkout's HEAD. `gh`
# is the table stub plus a call log; `automate-helpers.sh` is a SPY beside the driver (every call passes through
# to the real one except two): `gate-eval` records its argv and a copy of the ctx and prints MP_GATE_OUT
# (default MERGE) — the real gate is unchanged and has its own suites; `closeout` records its argv and does what
# a clean real closeout does to the run file (queue-checkoff, ## Current done / awaiting_go), or prints one
# leftover (MP_CLOSEOUT_LEFTOVER). Honest limit: the real gate-eval and the real closeout are not run here.
# LEGS (each names the acceptance criterion it pins; PIN turns each red under the brief's Pin mutations rows):
#   AC1/AC2/AC4  MERGE ⇒ gate-eval once, closeout once WITH its trail (no --no-trail, --session-id), one check-off,
#         items remain ⇒ paused awaiting_go with the entry's own message, no picked line, no spawn, mode: safe
#   AC3   no items remain ⇒ the done termination (## Status: done, its trail-pr line)
#   AC5   --resume first (the sidecar wiped), then the entry: the ctx carries the recorded ready_sha, READY, tr
#   AC6/AC24  drain-result: a fix-now re-drain rewrites the line in place (its sha + tr); a READY report with no
#         ready_sha is refused at --result (exit 2, no line); an item-form current-set that changes the item drops it
#         (runfile.sh)
#   PEND  (pending-decisions brief AC1/AC5) two items: item 1's ## Current with `- pending_decisions: … |
#         fix_now_reentered: true`, then the PICK write of item 2 + its picked line ⇒ the line is gone (ready_sha too);
#         a same-item current-set keeps it (runfile.sh)
#   AC7–AC10, AC15  the guard parks (head moved, late feedback, behind_by, checkout off the head, no line), never
#         calling gate-eval; a comment 1 s before ready_at does not park
#   AC11  the run lock is held across gate-eval (a lock-less acquire — a merge watcher's closeout — is refused
#         then), one closeout, one check-off, the lock free and ## Current done afterwards
#   AC12  a park keeps awaiting_merge + one PARK line, releases the lock, arms a watcher only when none is live;
#         a gate PARK never reruns the decision step
#   AC13  undecided per-finding drafts stay undecided after MERGE     AC14  --resume --auto-merge on the parked open PR
#   AC16/AC17  refusals: exit 2, .supervisor/ byte-unchanged, no lock      AC18  MERGED / CLOSED at entry
#   LEFT  a closeout leftover kept ⇒ the entry's tail (awaiting_go)        HOST  LOOMWRIGHT_HOST_STATE_DIR untouched
#   UNREAD  the fail-CLOSED reads (PR head, feedback, compare) park; a held run lock refuses (exit 2, nothing written)
#   RACE  a merge watcher's closeout finishing while the lock is taken ⇒ released, refused by name, no gate, no closeout
# The fixture and leg functions live in 13-merge-parked-lib.sh; the PIN rows run as their own part,
# 13b-merge-parked-pins.sh, so the two run in separate pool groups.
echo "-- MP. --merge-parked: one parked item through the existing gate, the durable READY record"
. "$TNS_D/13-merge-parked-lib.sh"

for mp_leg in "AC1:mp_ac1:MERGE ⇒ gate-eval once, closeout once WITH its trail + --session-id, one check-off, items remain ⇒ awaiting_go (the entry's message), no pick, no spawn, mode: safe" \
  "AC3:mp_ac3:no items remain ⇒ the done termination, trail included" \
  "AC5:mp_ac5:--resume first, then the entry ⇒ the ctx carries the recorded ready_sha, READY and termination_reason" \
  "AC6:mp_ac6:a fix-now re-drain rewrites the ready line in place (its sha and termination_reason, one line)" \
  "AC24:mp_ac24:a READY re-drain report without ready_sha ⇒ exit 2 naming ready_sha, no line; an item change drops it, a same-item current-set keeps it" \
  "PEND:mp_pend:the PICK write of item 2 drops item 1's pending_decisions line (fix_now_reentered: true) and its ready_sha; a same-item current-set keeps it" \
  "AC7:mp_ac7:the live head is not ready_sha ⇒ PARK: head_sha_moved, a person must decide, no gate-eval" \
  "AC8:mp_ac8:a comment / review after ready_at ⇒ ready_stale_feedback, no gate-eval (a comment 1 s before does not park — AC1)" \
  "AC9:mp_ac9:compare behind_by > 0 ⇒ base_moved_since_ready, no gate-eval" \
  "AC10:mp_ac10:the checkout is off the PR head ⇒ checkout_not_on_pr_head naming the branch, HEAD and the tree unchanged" \
  "AC15:mp_ac15:no recorded ready_sha ⇒ ready_sha_missing, the live head never substituted" \
  "AC11:mp_ac11:the run lock is held across gate-eval (a watcher's lock-less acquire refused), one closeout, one check-off, the lock free after" \
  "AC12:mp_ac12:a park keeps awaiting_merge + one PARK line, releases the lock, one watcher (none armed beside a live one); a gate PARK reruns no decision step" \
  "AC13:mp_ac13:undecided per-finding dismissed drafts stay undecided after MERGE (pending_decisions recorded)" \
  "AC14:mp_ac14:--resume --auto-merge on the parked open PR names --merge-parked, keeps no flag_mode; plain --resume unchanged" \
  "AC16:mp_ac16:## Current not awaiting_merge after READY ⇒ refused by status, nothing written" \
  "AC17:mp_ac17:a lane / a --parallel parent ⇒ refused by name, nothing written" \
  "AC18:mp_ac18:MERGED at entry ⇒ closeout with no gate; CLOSED ⇒ RECONCILE's report, never checked off" \
  "LEFT:mp_left:a closeout leftover kept ⇒ the entry's own tail (awaiting_go)" \
  "HOST:mp_host:LOOMWRIGHT_HOST_STATE_DIR set ⇒ nothing written under it; the run file and sidecar under the automate dir" \
  "UNREAD:mp_unread:an unreadable PR head / review-comment / compare read parks (fail CLOSED), a late review comment parks, a held run lock refuses with nothing written" \
  "RACE:mp_race:## Current moved while the run lock was taken ⇒ the lock released, merge_parked_state_changed, no gate, no second closeout" \
  "USAGE:mp_usage:--merge-parked with --resume / --start / --result ⇒ exit 2, nothing written; the driver names no pr merge"; do
  LEG_MSG=""; mp_id="${mp_leg%%:*}"; mp_rest="${mp_leg#*:}"; mp_fn="${mp_rest%%:*}"; mp_what="${mp_rest#*:}"
  if "$mp_fn" "$DRIVER"; then ok "MP $mp_id: $mp_what"; else no "MP $mp_id: $LEG_MSG"; fi
done
