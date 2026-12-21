# Archive gaps: market-watch P1s with no story — plan doc (index document, not an implementable item)

## Status: done (index document — nothing to implement)

## Why now
A 2026-12-21 audit of `~/Documents/loomwright-archive` against origin/main (v18.32.2) found three market-watch P1 gaps with no requirement anywhere: the risk classifier parks nearly every PR on prose words (issue #1069), our public workflows run tag-pinned actions with Claude credentials, and nothing shows a review that couldn't read the diff is kept from passing. The 13 approved archive items already have stories in `archive-approved/` and are not repeated here.

## Owner decisions
none recorded

## Order
| Item | Delivers | Depends on | Can run in parallel with |
|---|---|---|---|
| 231601 classifier | Whole-word content matching for class (a); no exclude list | none | 231602, 231603 |
| 231602 action pins | SHA-pinned actions, explicit permissions, `@claude` actor guard, a pin check in CI | none | 231601, 231603 |
| 231603 stopped review | Probe; if a stopped review passes, it becomes NEEDS_HUMAN / ESCALATED | none | 231601, 231602 |

## Run
/automate --backlog .supervisor/requirements/archive-gaps-2026-12-21/_BACKLOG-2026-12-21-231606-archive-gaps-market-p1s.md --parallel 3
`plan-waves --explain`: one wave of three (no shared Touches; each PR adds its own `changelog.d/` fragment). No `--auto-merge`: 231601 changes the gate's own classifier and 231602 edits `claude-code-review.yml`, whose own review skips itself on that PR.

## Considered and not queued
- archive-approved 01–13: already stories; queue them from that folder.
- Batch I/J/K items (I1, J1, K1 receipt, K2, K3): no owner decision recorded; not chosen this session.
- Excluding changelog/docs lines from the classifier: rejected by the owner (no-exclude invariant).
- Review rules read from the base commit beyond Selvedge; CC 2.1.32x–2.1.353 compatibility gate: P1s not chosen this session.

## Revisit when
231603's probe shows the review lane already fails closed (close it with the regression test), or the classifier's MUST-match table misses a real credential change.

## Checklist
- [ ] .supervisor/requirements/archive-gaps-2026-12-21/2026-12-21-231601-risk-classifier-content-rules-match-whole-words-not-letters-inside-words.md
- [ ] .supervisor/requirements/archive-gaps-2026-12-21/2026-12-21-231602-github-actions-in-our-workflows-are-pinned-to-a-commit-and-a-check-keeps-them-pinned.md
- [ ] .supervisor/requirements/archive-gaps-2026-12-21/2026-12-21-231603-a-review-that-could-not-read-the-diff-never-counts-as-a-clean-pass.md
