<!-- bump: minor -->
A drain that loses GitHub for a while retries, and a lane parked on the network resumes on its own
A GitHub call that fails with a transient network error no longer ends a drain at once (automate-followups/41;
run automate-2026-12-17-202218, lane L6, PR #1253, where one "error connecting to api.github.com" on the claim
renew parked the lane `escalated` `other` for about six hours until a person re-drained it). `pr-claim.sh` retries
its GET, PATCH and DELETE calls after 5, 15, 30 and 60 seconds (`LOOMWRIGHT_CLAIM_NET_RETRY_DELAYS`), never the POST
that creates a claim, and the drain's PR reads retry after 15, 30 and 60 seconds (`RH_NET_RETRY_DELAYS`). A claim
held by another holder (exit 10) is never retried and still stops at once, and nothing is pushed while the hold is
unconfirmed. The pattern that tells a network error from a refusal lives in one place, `scripts/net-transient.sh`.
A failure that outlasts the retries now parks with the new `escalation_cause: network`: `escalation_check` names the
failing step, and the new `escalation_error` field (and ` | error:` on the run file's park line, written by
`current-escalation --error`) carries the error line. The lane's merge watcher, on its next poll that reads the PR,
fires the new auto-resume trigger `network_back`, which relaunches the lane with `--resume-run`; its RECONCILE
retakes the claim and re-drains one round, the same single owned drain. The trigger runs at most three times per
PR (`LOOMWRIGHT_NETWORK_RETRY_MAX`), then notifies the owner once. A sequential run gets a `network back:` line and
an `automate_network_back` notify instead. RECONCILE also re-drains an older `other` park whose drain stopped on a
transient network error, and an owner's `--resume` is never bounded. `lane-status --json` gains each lane's
`escalation` and `network_retry` (`retrying`, `waiting` or `exhausted`).
