# Evidence — READY means every check at the head is green (Validation 5, owner-run)

Requirement: `2026-12-05-093301-ready-means-every-check-at-the-head-is-green`, Validation 5 (running system).

Validation 5 needs a real PR, real CI and a real `/review-pr --until-mergeable` drain. The owner approved the run
recorded under `## Run`, on 2026-12-10, and it passed.

## What the run must show

One `/review-pr --until-mergeable` drain on a real PR, in a repo with:

- a **required** fast check (listed by branch protection or a ruleset), and
- a **slower non-required** check (not listed by protection; it must still be running when the drain reaches its
  terminal round).

The drain's `REVIEW_HEAL_RESULT` must carry a `checks_waited` line that names the slow non-required check: the drain
waited for it before deciding, instead of declaring READY on the required check alone.

## Procedure

1. Pick (or create) a sandbox repo whose `main` requires one fast check, for example `ci`, and has a second workflow
   that is not required and takes a few minutes, for example `slow-e2e` with a `sleep 180` step.
2. Install this branch's plugin copy, then open a small PR in that repo (any harmless change).
3. Run, in an ordinary Claude Code session in that repo's checkout:

   ```text
   /review-pr <pr_url> --until-mergeable
   ```

4. When the drain finishes, copy its `REVIEW_HEAL_RESULT` block, at least the `decision`, `termination_reason` and
   `checks_waited` lines, into a fenced block under `## Run` below. Redact any absolute home path as `<path>`.
5. Confirm that `checks_waited` names the slow check (for example `slow-e2e`). If it does not, the validation failed:
   record what it printed and do not add the verdict line.
6. On success, add the verdict line below at column 0, outside any fence, directly under `## Verdict`. It is shown
   here inside a fence so this file does not claim a PASS before the run:

   ```text
   Verdict: PASS for 2026-12-05-093301-ready-means-every-check-at-the-head-is-green Validation 5
   ```

7. Commit this file on the PR branch and link it from the PR body.

## Run

Run on 2026-12-10, in a public sandbox repo, `vikashruhilgit/lw-v5-sandbox-2026-12-10`, against
[PR #1](https://github.com/vikashruhilgit/lw-v5-sandbox-2026-12-10/pull/1), a one-line README change at head `24642c4`.

**The repo.** `main` branch protection requires exactly one check, `ci` (`required_status_checks.contexts` = `["ci"]`).
A second workflow, `slow-e2e` (`sleep 180`), is not required.

**The plugin copy.** The drain ran in a headless session started from the sandbox checkout with
`claude -p "/loomwright:review-pr <pr_url> --until-mergeable" --plugin-dir <path>/loomwright`, where `<path>` is a
clone of this branch at `df8b6010`. The session's `system/init` event lists one `loomwright` plugin:
`path` = `<path>/loomwright`, `source` = `loomwright@inline`, `version` = `18.13.0`. Every drain script it called ran from
that path, for example `<path>/loomwright/scripts/review-heal-next-step.sh`. The installed plugin was not changed.

**The claim holder.** `--until-mergeable` needs `LOOMWRIGHT_CLAIM_HOLDER` in the session's environment. The session got
one from this branch's `scripts/adapters/pr-claim.sh holder`, the way `dispatch-pr-review.sh` sets it. An earlier
attempt without it ended at round 0 with `claim_holder_not_in_session` and did nothing.

**Timeline (UTC).** Both checks started at 07:24:15. `ci` finished at 07:24:19. The drain started at 07:25:00, while
`slow-e2e` was still running. Its first `review-heal-next-step.sh` call began at 07:25:14 and returned at about 07:27:36.
`slow-e2e` finished at 07:27:19. So the drain waited for the non-required check before it went on, then ran one
fallback review round (no findings) and finished READY at 07:28:10.

`REVIEW_HEAL_RESULT` (from the drain's result file):

`checks_waited` names `slow-e2e`, the slow non-required check.

## Verdict

Verdict: PASS for 2026-12-05-093301-ready-means-every-check-at-the-head-is-green Validation 5

```text
decision: READY
termination_reason: converged
checks_waited: [ci, slow-e2e]
```
