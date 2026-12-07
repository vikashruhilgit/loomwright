<!-- bump: patch -->
The review drain no longer dispatches `/pr-postmortem` for a run that never opened a round
`review-heal-next-step.sh` read `decision == ESCALATED` as a postmortem trigger with no check that the run did
any work, so a start refusal such as `claim_holder_not_in_session` (round 0, no review read, nothing changed)
reported `postmortem_dispatched: true` and launched a detached `claude -p /loomwright:pr-postmortem` that had
nothing to categorize and appended an empty trend line. The driver now records a sticky `round_opened` flag when a
round passes the ledger check; a run without it reports `postmortem_dispatched: false` and makes no dispatcher
call, even when the block carries fix cycles from an earlier run. ESCALATED runs that opened a round still
dispatch as before. The golden cases for `claimed`, `claim_unreadable`, `claim_holder_not_in_session` and
`fix_floor_invalid` now pin the no-dispatch result, and `test-review-heal-next-step.sh` adds a round-0 refusal leg,
a carried-fix-cycles refusal leg and two ESCALATED controls.
