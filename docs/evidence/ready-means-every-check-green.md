# Evidence — READY means every check at the head is green (Validation 5, owner-run)

Requirement: `2026-12-05-093301-ready-means-every-check-at-the-head-is-green`, Validation 5 (running system).

**This file carries no PASS verdict line yet, on purpose.** Validation 5 needs a real PR, real CI and a real
`/review-pr --until-mergeable` drain, so the owner runs it. Until the verdict line below is added, the `/automate`
validation gate parks this item `validation_unrun`, by design.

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

Not run yet.

## Verdict

Not run yet.
