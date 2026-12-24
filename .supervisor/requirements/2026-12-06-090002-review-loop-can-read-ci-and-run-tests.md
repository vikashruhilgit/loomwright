# The review-and-fix loop can read CI results and run the tests it needs

## Status: done
- **PR:** https://github.com/vikashruhilgit/loomwright/pull/1312

Source: Claude-vs-Grok A/B, 2026-12-05 (clone `lw-ab-claude`, PR vikashruhilgit/loomwright#1113). This was a Claude-only run, so the issue is not Grok-related. Tracker: `_BACKLOG-2026-12-06-090000-routing-and-ab-findings.md`.

**As an** owner,
**I want** the detached review-and-fix loop to be able to read why CI failed and to run the PR's tests,
**so that** a red PR gets fixed or clearly explained, instead of ending ESCALATED because a command was not allowed.

### Problem (evidence: `lw-ab-claude/.supervisor/ab-log.md`)

1. On #1113, the `static` and `ci` checks failed at `a5949548`.
2. The drain ended `ESCALATED` after 1 round with 0 fixes. It judged the pre-fix head, and its command allowlist blocked `gh run view` and the test commands. The allowlist is the user-scope `~/.claude/loomwright/drain-allowlist.json`, plus the dispatcher's own list in `dispatch-pr-review.sh`.
3. So a drain cannot do the one thing a red PR needs: read the failure and reproduce it.

## Acceptance Criteria

- [ ] The exact commands the drain was refused are listed from its log in the PR body. The root cause is named: missing from the default allowlist, a wrong pattern shape, or the user file overriding the defaults.
- [ ] The drain's default allowlist includes the read-only CI reads it needs (`gh run view`, `gh pr checks`) and the repo's own test entry points (for this repo, `bash scripts/ci-local.sh --affected` and `bash loomwright/scripts/test-*.sh`), with no broadening beyond read-only `gh` and the declared test commands.
- [ ] When a needed command is still refused, the drain says which command and why in its ESCALATED result. It does not judge a stale head.
- [ ] Tests pin the new defaults and the named-refusal message.

## Non-goals
- Widening the drain to arbitrary shell. The allowlist stays an allowlist.

## Owner decisions
- 2026-12-06: required before the Claude-vs-Grok rerun (the owner's decision to fix every finding first).

## Assumptions
- Defect evidence: observed — `lw-ab-claude/.supervisor/ab-log.md` 2026-12-05T17:12:25Z (`drain_done ESCALATED`, allowlist blocked `gh run view` / tests) on PR #1113.
- It runs after 090001, because both change `dispatch-pr-review.sh` and `review-heal/SKILL.md`.

## Validation (must pass before merge)
1. `bash loomwright/scripts/test-dispatch-pr-review.sh`.
2. Pre-push: `bash scripts/ci-local.sh --affected`.

## Priority: MVP

## Depends on
2026-12-06-090001-review-loop-honours-the-repos-routing.md

## Touches
loomwright/scripts/dispatch-pr-review.sh
loomwright/scripts/test-dispatch-pr-review.sh
loomwright/skills/review-heal/SKILL.md
changelog.d/review-loop-reads-ci.md

<!-- loomwright:requirement-closeout -->
## Status: done
- **Completed:** 2026-12-24T15:15:54Z
- **Brief:** .supervisor/jobs/done/2026-12-24-review-loop-reads-ci-and-runs-tests.md
- **PR:** https://github.com/vikashruhilgit/loomwright/pull/1312
