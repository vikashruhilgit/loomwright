# Test-integrity guard: in-place writers of protected files (plan doc, not an implementable item)

## Status: pending (index document — nothing to implement)

## Why now
Issue #1023: an armed session can rewrite protected files with git apply, patch, git checkout --, git restore and other in-place writers; the inline opt-out prefix is inert and undocumented as such. Ruled a real bypass.

## Owner decisions
none recorded

## Order
| Item | Delivers | Depends on | Can run in parallel with |
|---|---|---|---|
| 2026-11-29-101500-test-integrity-guard-denies-git-apply-patch-and-other-in-place-writers | new deny verbs + HOOKS.md opt-out and limits | none | none |

## Run
/automate --backlog .supervisor/requirements/_BACKLOG-2026-11-29-101500-guard-in-place-writers.md --auto-merge

## Considered and not queued
none

## Revisit when
none

## Checklist
- [ ] .supervisor/requirements/2026-11-29-101500-test-integrity-guard-denies-git-apply-patch-and-other-in-place-writers.md
