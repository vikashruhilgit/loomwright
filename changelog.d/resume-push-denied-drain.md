A resumed /automate item retries a drain push the publish guard refused
A drain whose fix push was refused (a publish-guard deny, a rejected push) used to end ESCALATED with
`escalation_cause: other`, and `--resume` treated that park as final: the fix commit stayed on the lane's checkout
and the PR never got it (run automate-2026-12-09-005520, lane L1, PR #1130). `review-heal-next-step.sh` now records
`escalation_cause: push_failed` for exactly that exit (a claim loss, a write-seat failure and a refold refusal stay
as before), and RECONCILE's new `push-retry` step treats such a park as unfinished when the checkout is on the item's
branch with HEAD strictly ahead of the open PR's head: it takes the claim, sets the item running and spawns one
`push retry` — the fix worker's guarded push lines, then the drain's next round. A refused retry re-parks escalated
`push_failed` with the unpushed sha. A park recorded as `other` before this release is retried only when the drain's
own state file records `esc_reason: push_failed`. A review escalation stays terminal. No second merge watcher is
armed while one of the run is live for the PR, and the first push_failed park's notification says not to merge the
PR without the unpushed commit.
