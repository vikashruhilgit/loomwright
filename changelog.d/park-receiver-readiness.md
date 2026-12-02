<!-- bump: minor -->
The Orca park asks the merge bot whether it accepts work before handing it the claim
`pr-claim.sh release --parked` now runs loomwright-orca's `claim-step.js receiver --to <merge bot>` before the
handover and hands the claim over only when it exits 0. When the merge bot is not accepting (exit 11), unknown
(exit 20) or unavailable (exit 2, any other code, or a watchdog timeout), or the handover itself is refused
`not-accepting`, the park releases the claim, adds `loomwright:parked` and sends the `loomwright-handoff v1` body
as a status message to a stand-in bot (the merge-bot setting, else a valid dev bot, else nobody), so a parked PR
is never stranded with a bot that is not taking work and is never silently forgotten. The result line gains
`stand_in=<bot|none>` before `reason=` (reasons `not_accepting`, `receiver_unknown`, `receiver_unavailable`,
`timeout`), the driver's Progress line reads e.g. `claim released (handover: skipped, parked label: added,
handoff: sent not_accepting)`, and every other park outcome is unchanged.
