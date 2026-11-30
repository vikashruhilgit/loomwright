# Usage budget planning — plan doc (index document, not an implementable item)

## Status: done (index document — nothing to implement)

## Why now
The owner runs `/automate`, Launch Pad, `/review-pr` and Orca bots on one Claude subscription, and nothing stops one day from spending most of the weekly limit (2026-11-30: the weekly window was at 81% hours before the reset). loomwright-orca's contract `docs/requirements/usage-budget.md` at `7f3a39a` defines a `budget` CLI (`estimate`, `fit`, `status`, `record`, `plan`) and leaves the planner side, which starts what fits and records actual usage, to Loomwright. Until that CLI ships, a temporary `usage-ok.sh` (exit 0/1) is the only signal.

## Owner decisions
none recorded

## Order
| Item | Delivers | Depends on | Can run in parallel with |
|---|---|---|---|
| A | The usage-budget adapter (CLI resolution, `usage-ok.sh` fallback, fail-open), and `/automate` estimate, fit and defer at PICK, phase launch, wave launch and fix-now | the loomwright-orca CLI (external) | none |
| B | `budget record` of actual usage per unit; budget checks before standalone Launch Pad and `/review-pr` | A; the CLI's `record` (external) | none |

## Run
/automate --backlog .supervisor/requirements/usage-budget/_BACKLOG-2026-11-30-214716-usage-budget-planning.md
Safe mode, sequential (N = 1): B reuses A's adapter, so the set is two waves of one. Do not start either item before loomwright-orca ships `budget.js` on `main`. Each item's live V-step needs it, and starting earlier leaves an open PR waiting. No hotspots beyond the shared `automate-next-step.sh` and the adapter, both owned by A first.

## Considered and not queued
- Setting `LOOMWRIGHT_UNATTENDED` on Loomwright launches (contract S3, lw-dev's side): not in this request. Contract question Q2 asks whether it should be its own item.
- Removing the `usage-ok.sh` fallback code: a follow-up item once the temporary folder is removed (contract S8's removal plan). Until then it is the only live signal.
- Smaller-first packing of the Queue to fit more items: the contract's S11 starts the first `fitCount` in priority order.

## Revisit when
loomwright-orca publishes `docs/BUDGET.md` (`v:1`) or answers the contract questions Q1-Q7 in the two stories. Also when the temporary usage-budget folder is removed.

## Checklist
- [ ] .supervisor/requirements/usage-budget/2026-11-30-214716-budget-a-automate-start-boundaries.md
- [ ] .supervisor/requirements/usage-budget/2026-11-30-214716-budget-b-record-launch-pad-review-pr.md
