# 41 — A temporary network failure retries, parks as `network`, and resumes on its own

## Status: pending

## Problem
Run `automate-2026-12-17-202218`, lane L6, PR #1253 (2026-12-19). The lane's owned drain
(`/review-pr … --until-mergeable`) started at 08:34Z. At about 09:16Z one routine claim renewal,
`pr-claim.sh renew-if-due`, exited 12 with `unreadable reason=error connecting to api.github.com`. GitHub was
briefly unreachable from this machine. `review-heal-next-step.sh` `rh_claim_keep` treats every non-zero renew as
the claim being gone, so the drain ended `ESCALATED`, `termination_reason: claim_lost`, and the lane parked
`escalated` with `escalation_cause: other`. Nothing retried it. The PR was healthy: the round's fix was pushed, and
both remaining review findings had been dismissed as already addressed. The lane sat for about six hours until a
person fixed the PR by hand.

Two defects:
- **No retry.** The claim adapter's GitHub calls are tried once. The drain's PR reads retry twice in about 7 s
  (`rh_read_retry`, `2 5`), which is too short for a network drop. A one-call blip ends the drain.
- **No way back.** The park's cause reads `other`, the owner's cause. No RECONCILE route, merge-watcher check or
  auto-resume trigger acts on it.

Power loss and process death are already handled (the host's watchdog and auto-resume). This item covers the
network only.

## Goal
A temporary GitHub or network failure inside the drain is retried for a few minutes. If it still fails, the park
says `network`, names the failing step and error line, and the lane is re-drained automatically once GitHub
answers. The automatic retries are bounded; after that, the owner decides. The single-drain claim rules are
unchanged: the claim is retaken before any push, and two drains never run on one PR.

## Scope
1. **One transient classifier.** A sourced helper (`scripts/net-transient.sh`) answers whether an error line is a
   temporary network or GitHub-side failure. It matches a connection error (`error connecting to`, connection
   refused, reset or timed out, could not resolve host, i/o timeout, TLS handshake timeout, network unreachable,
   unexpected EOF) or an HTTP 5xx (`HTTP 5nn`, bad gateway, service unavailable, gateway timeout). Nothing else
   matches: a 4xx, an auth error, a parse error or an empty line is not transient. The claim adapter and the drain
   both use this helper, and neither keeps its own copy of the pattern.
2. **Retry before failing.**
   - **Claim adapter** (`adapters/orca/pr-claim.sh`). A GitHub call that fails with a transient error is retried
     with backoff (default `5 15 30 60` s, about 2 min, `LOOMWRIGHT_CLAIM_NET_RETRY_DELAYS`). This applies to reads
     and to idempotent writes (GET, PATCH, DELETE). A POST, which creates a claim comment, is never retried inside
     one call: a retried POST could post a second marker. This covers `take`, `renew`, `renew-if-due` and `assert`
     for every caller, including the fix worker's pre-push assert. Exit codes are unchanged: 10 (held by another)
     and 11 (expired or not held) are answers, not errors, and are never retried. Exit 12 is still printed when
     the retries run out.
   - **Drain PR reads** (`rh_read_retry`). After the default retries, a transient last error gets the longer
     backoff (default `15 30 60` s, `RH_NET_RETRY_DELAYS`). A non-transient failure keeps today's two retries.
3. **The hold is never assumed.** Nothing is pushed while the claim is unconfirmed. Exit 10 from `take`, `renew` or
   `assert` stays an immediate stop (`claimed` / `claim_lost`, cause `other`) with no retry. A renew that is still
   unreadable after its retries ends the drain, as it does today.
4. **A new escalation cause, `network`.** When the drain still escalates on a GitHub read, and its detail line is
   transient (Scope 1), the result block's `escalation_cause` is `network`. This covers a claim exit 12, a PR read,
   the required-check read and the check wait. The block also carries `escalation_step` (the failing call, for
   example `pr-claim.sh renew-if-due`) and `escalation_error` (the error line). The park writes
   `- escalation_cause: network | check: <step> | … | error: <error line>` through `current-escalation`, which
   gains an optional `--error`. Every other cause's line is byte-identical to today's.
5. **Auto-resume.**
   - The **merge watcher** is already armed at the escalated park. While the PR is OPEN and the park is `network`,
     a successful poll means GitHub answers again. For a lane, the watcher then fires
     `automate-auto-resume.sh fire <parent> --trigger network_back --lane <L>`, once per park line. Anywhere else
     it writes one `## Progress` line and one notification naming `/automate --resume`.
   - The **`network_back` trigger** uses `checks_settled`'s gates: a `--parallel` run, running, auto_resume not
     off, no token ceiling, the lane not held, and no question open. It re-reads the facts itself: the lane is
     parked `escalated` with cause `network`, and ONE `gh pr view` reads the PR OPEN. It counts the earlier
     automatic retries, the `network retry` Progress lines for this PR in the lane's run file. Under
     `LOOMWRIGHT_NETWORK_RETRY_MAX` (default 3), it runs the lane's own resume:
     `lane-launch <lane> --resume-run <lane run>`. At the limit it holds. It writes one `network retries used up`
     Progress line and one owner notification naming the manual re-drain. That is how it asks the owner.
   - **RECONCILE** (`ns_network_redrain_due`) re-drains a network park when all of these hold: the checkout is on
     the item's branch, ONE `gh pr view` reads the PR OPEN, and its head equals the checkout's HEAD. A head that
     moved is not due, and the open-PR park stays for the owner. RECONCILE routes to the existing `settle` step,
     which retakes the claim (`ns_claim_gate settle take`: exit 10 stops, and no second drain starts), sets
     `## Current` back to running, and writes ONE `network retry <k>: <PR> …` Progress line. It then spawns the
     settle re-drain: the drain's next round, with its round ledger per PR, so the round bound carries on.
   - **Older parks.** A park recorded as `other` before this cause existed is due the same way when the drain's
     OWN state file for the PR records `esc_reason` `claim_lost`, `claim_unreadable` or `pr_unreadable` with a
     transient `esc_detail`. This follows the precedent of `ns_push_retry_due`'s `other`. L6's park is one of these.
   - The RECONCILE route has no bound of its own. The bound is on the automatic caller, so the owner's own resume
     (`lane-launch --resume-run`, the cockpit action `automate-lane-redrain`) always works.
6. **Status.** `lane-status --json` gives each lane `escalation`: `{cause, check, sha, error}` or null, and
   `network_retry`: `{used, max, state: retrying|waiting|exhausted}` or null. `lane-status` text and the
   `/automate` status show the cause and the retry state in plain words.

## Non-goals
- Retrying a POST inside one claim call.
- Treating exit 10 as anything but a stop.
- Retrying git push failures. `push_failed` already has `ns_push_retry_due`.
- Any automatic retry of a cause other than `network`.
- Power and process death, which the host already handles.
- Merging. Nothing here merges, approves, or changes the gate.

## Acceptance criteria
- L6's case replayed with a gh stub: renew-if-due fails twice with `error connecting to api.github.com` and then
  succeeds. The drain goes on and nothing escalates.
- The same failure, persisting: the drain ends ESCALATED `claim_lost` with `escalation_cause: network`,
  `escalation_step: pr-claim.sh renew-if-due`, and the error line. The park line carries them.
- That park, with GitHub answering: the watcher fires `network_back` once, the lane's RECONCILE retakes the claim
  and spawns one settle re-drain at the same head, and one `network retry 1` line is written.
- After `LOOMWRIGHT_NETWORK_RETRY_MAX` automatic retries, `network_back` holds and writes one exhausted line.
- Exit 10 on a renew still stops at once, with no retry and cause `other`.
- L6's real park (`other`, the drain state's `esc_reason` `claim_lost` with the transient detail) is due for the
  network re-drain after an install.

## Validation (must pass before merge)
1. `scripts/ci-local.sh --affected`, static and suite, green before every push.
2. Unchanged path: a READY drain, a findings escalation, check causes, and `push_failed` behave as before. No
   existing assertion is edited, and no golden changes for a non-network cause.
3. **Mutation controls:**
   - A classifier that counts any non-zero exit as transient must fail the exit-10 and HTTP 404 tests.
   - A `network_back` trigger with no retry count must fail the bound test.
4. Rollback: `git revert`.

## Evidence
- L6's run file, `.supervisor/automate/automate-2026-12-17-202218-L6.md`: Progress `09:18:49Z drain ESCALATED …
  termination claim_lost` and `09:19:36Z parked escalated … — other`.
- The drain result, `.supervisor/review-heal/4270a90bb457db80d29ea0121d0e8efb2b336166.review-heal-result.md`.
- The lane session transcript `4b009f23-5159-4a96-8501-7433b06f06fa`, whose driver output reads `claim_lost —
  pr-claim.sh renew-if-due exit 12: unreadable reason=error connecting to api.github.com; nothing more is pushed`.

## Depends on
none

## Touches
loomwright/scripts/net-transient.sh
loomwright/scripts/adapters/orca/pr-claim.sh
loomwright/scripts/review-heal-next-step.sh
loomwright/scripts/automate-next-step.sh
loomwright/scripts/automate-merge-watch.sh
loomwright/scripts/automate-auto-resume.sh
loomwright/scripts/automate-helpers.d/runfile.sh
loomwright/scripts/automate-lanes.d/status-read.sh
loomwright/skills/review-heal/SKILL.md
loomwright/skills/automate-loop/lanes.md

<!-- loomwright:requirement-closeout -->
## Status: done
- **Completed:** 2026-12-29T04:17:18Z
- **Brief:** unknown
- **PR:** https://github.com/vikashruhilgit/loomwright/pull/1258
