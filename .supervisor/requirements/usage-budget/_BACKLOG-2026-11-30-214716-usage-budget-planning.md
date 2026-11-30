# Usage budget planning — plan doc (index document, not an implementable item)

## Status: done (index document — nothing to implement)

## Why now
The owner runs `/automate`, Launch Pad, `/review-pr` and Orca bots on one Claude subscription, and nothing stops one day from spending most of the weekly limit (2026-11-30: the weekly window was at 81% hours before the reset). loomwright-orca's contract `docs/requirements/usage-budget.md` at `7f3a39a` defines a `budget` CLI (`estimate`, `fit`, `status`, `record`, `plan`) and leaves the planner side, which starts what fits and records actual usage, to Loomwright. Until that CLI ships, a temporary `usage-ok.sh` (exit 0/1) is the only signal.

## Owner decisions
none recorded

## Order
| Item | Delivers | Depends on | Can run in parallel with |
|---|---|---|---|
| A | The usage-budget adapter (CLI resolution through `pr-claim.sh`'s resolver, `usage-ok.sh` fallback, fail-open); `/automate` estimate, fit and defer at PICK and the `--parallel` wave launch only (phase launch, fix-now and heal rounds are running steps); and the spawn markers `LOOMWRIGHT_RUN_ID` and `LOOMWRIGHT_UNATTENDED` (Part A5) | the loomwright-orca CLI (external) | none |
| B | `budget record` of actual usage per unit; budget checks before standalone Launch Pad and `/review-pr` | A; the CLI's `record` (external) | none |

## Run
/automate --backlog .supervisor/requirements/usage-budget/_BACKLOG-2026-11-30-214716-usage-budget-planning.md
Safe mode, sequential (N = 1): B reuses A's adapter, so the set is two waves of one. The one remaining gate is: **budget CLI shipped** (`budget.js` present at the resolved checkout, `<checkout>/cli/lib/cli/src/budget.js`). Do not start either item before then. Each item's live V-step needs it, and starting earlier leaves an open PR waiting. The contract questions Q1-Q7 are resolved: orca-plugin-dev's binding answers of 2026-11-30 are folded into both stories' Owner decisions. No hotspots beyond the shared `automate-next-step.sh` and the adapter, both owned by A first.

## Considered and not queued
- Removing the `usage-ok.sh` fallback code: a follow-up item once the temporary folder is removed (contract S8's removal plan). Until then it is the only live signal.
- Smaller-first packing of the Queue to fit more items: the contract's S11 starts the first `fitCount` in priority order.

## Revisit when
The budget CLI ships (`budget.js` present at the resolved checkout): the set becomes startable. Also when loomwright-orca publishes `docs/BUDGET.md` (`v:1`) with a shape that differs from the stories, and when the temporary usage-budget folder is removed (file the fallback-removal follow-up then).

## Checklist
- [ ] .supervisor/requirements/usage-budget/2026-11-30-214716-budget-a-automate-start-boundaries.md
- [ ] .supervisor/requirements/usage-budget/2026-11-30-214716-budget-b-record-launch-pad-review-pr.md
