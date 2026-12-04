# Generic PR claim and usage budget — plan doc (index document, not an implementable item)

## Status: done (index document — nothing to implement)

## Why now
Loomwright is not one tool's plugin, but its PR claim and usage budget only work through one tool. Their rules live in that tool's repo, and their entry points `exec` that tool's adapter. On 2026-12-04, a Loomwright Studio run parked `claim_unreadable` on studio-sandbox PR #59 because the claim never counts a GitHub App's marker. This set makes both features Loomwright's own, with owner-set settings, and moves every vendor integration out to the vendor's repo.

## Owner decisions
none recorded

## Order
| Item | Delivers | Depends on | Can run in parallel with |
|---|---|---|---|
| 1 | The PR claim in core with its spec in Loomwright's docs, opt-in scope, `LOOMWRIGHT_CLAIM_TRUSTED_BOTS`, and the `LOOMWRIGHT_CLAIM_ON_PARK` hook in place of the built-in handover | none | none |
| 2 | The usage budget in core, answered by `LOOMWRIGHT_BUDGET_CMD` (`unknown` with none), and no checkout lookup | 1 | none |

## Run
/automate --backlog .supervisor/requirements/generic-claim-budget/_BACKLOG-2026-12-04-082908-generic-claim-and-budget.md
Safe mode, sequential: item 2 drops the shared seams item 1 changes. Both are breaking (the claim's default scope and the built-in park handover and budget lookup go away), so the release is a major version.

## Considered and not queued
- Turning the claim off for Loomwright Studio's repos only: not queued. The owner chose a generic claim with trusted bots instead.
- Keeping the built-in handover as a default: rejected. It runs another tool's script from its checkout, the coupling this set removes.
- A repo-file setting beside the env settings: deferred. Env matches how `LOOMWRIGHT_CLAIM_HOLDER` is set today.
- The other tool's park hook and budget command: out of scope here. They belong in that tool's repo.

## Revisit when
A second consumer needs the claim's settings from a committed file, or a marker field beyond v1 is needed.

## Checklist
- [ ] .supervisor/requirements/generic-claim-budget/2026-12-04-082908-the-pr-claim-is-loomwrights-own.md
- [ ] .supervisor/requirements/generic-claim-budget/2026-12-04-082908-the-usage-budget-answers-from-an-owner-set-command.md
