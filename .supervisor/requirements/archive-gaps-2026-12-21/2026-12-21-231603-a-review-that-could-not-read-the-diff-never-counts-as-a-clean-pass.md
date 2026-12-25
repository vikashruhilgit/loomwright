# A review that could not read the diff never counts as a clean pass (probe first)

## Status: done
- **PR:** https://github.com/vikashruhilgit/loomwright/pull/1320

**As the** owner who trusts `/review-pr` and Supervisor Phase 4.5 to say a PR is reviewed,
**I want** to know whether a review that stopped because it couldn't read the PR's diff can come back as PASS, and if it can, for it to come back as not reviewed instead,
**so that** a `gh` sign-in problem or a failed diff read never shows up as a green, reviewed PR.

## Acceptance Criteria

**Probe (first, decides the rest):**
- [ ] Given a test fixture where the diff read a review seat depends on fails (the command exits non-zero, or returns empty for a PR that has changed files), when the `/review-pr` review round and the Phase 4.5 integrated review are each driven through it, then the PR records what each yields today (decision, and the drain/heal outcome) — written in the PR description and pinned by a test.

**Only if the probe shows a PASS / clean outcome:**
- [ ] Given a review seat whose diff read failed, then its `CODE_REVIEW_RESULT` decision is `NEEDS_HUMAN` with a reason naming the unreadable diff — never `PASS`.
- [ ] Given that result in `/review-pr`, then the run ends `ESCALATED` (the existing mapping), never `READY`/`PASS`.
- [ ] Given that result in Phase 4.5, then `heal_decision` is not `PASS`, and the report says the PR was not reviewed.
- [ ] Given a review seat whose diff read succeeds, then behaviour is unchanged.

**If the probe shows it already fails closed:**
- [ ] The PR adds only the regression test that pins today's fail-closed outcome, and says so.

**Invariants:**
- [ ] No new `CODE_REVIEW_RESULT` decision value is added; `RESULT_SCHEMAS.md` changes only if the reason field's documented values change, in the same PR.
- [ ] The CI `claude-review` lens's existing "not actually reviewed" check is left as it is.

## Non-goals
- The CI `claude-review` workflow (it already fails a run that posted no review).
- The Loomwright Operator bot's Hub review routine (lives outside this repo).
- Retrying the diff read.

## Owner decisions
- 2026-12-21 (/product-owner session): the defect was only read, not seen — write it as a probe; fix ACs apply only to what the probe shows.

## Priority: MVP
**Rationale:** Market-watch P1 since 20 Nov (Claude Code 2.1.329 made `/code-review` stop on a failed diff read); a false green on review is the worst failure the review lane can have.

## Assumptions
- Defect evidence: read, unverified — market-watch W51 P1 row; a search of `/review-pr`, Phase 4.5 and `code-reviewer.md` on main found no handling for an unreadable diff, but no run has been seen passing on one.
- `NEEDS_HUMAN` → `ESCALATED` is the right existing outcome for "not reviewed" (terminal stop, merge-identical, a human looks).

## Dependencies
- Depends on: none
- Blocks: none

## Risks
- The probe may need a seam to inject a failing diff read into a spawned reviewer; if no seam exists, the probe drives the parsing/validation layer (`validate-code-review-result.py`, `review-heal-next-step.sh`) with a recorded stopped-review output instead, and says so.

## Validation (must pass before merge)
1. **Static — the probe test:** a new test reproduces the failed diff read and asserts the outcome (today's, or the fixed one).
2. **Static — existing suites:** `bash loomwright/scripts/test-validate-code-review-result.sh` and `bash loomwright/scripts/test-review-heal-next-step.sh` pass; `bash scripts/ci-local.sh --affected` passes.

## Depends on
none

## Touches
loomwright/agents/code-reviewer.md
loomwright/skills/review-heal/SKILL.md
loomwright/skills/self-heal-advisory/SKILL.md
loomwright/scripts/validate-code-review-result.py
loomwright/scripts/test-validate-code-review-result.sh
loomwright/scripts/review-heal-next-step.sh
loomwright/scripts/test-review-heal-next-step.sh
loomwright/docs/RESULT_SCHEMAS.md
loomwright/docs/prompt-token-budgets.json
loomwright/docs/ARCHITECTURE_CONTRACTS.md

<!-- loomwright:requirement-closeout -->
## Status: done
- **Completed:** 2026-12-25T13:08:25Z
- **Brief:** .supervisor/jobs/done/2026-12-25-unreadable-diff-never-clean-pass.md
- **PR:** https://github.com/vikashruhilgit/loomwright/pull/1320
