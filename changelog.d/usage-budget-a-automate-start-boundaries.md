<!-- bump: minor -->
/automate checks the usage budget before it starts an item, defers what does not fit, and marks every spawn
Each `/automate` start boundary (the sequential PICK, a `--parallel` wave launch) now asks loomwright-orca's
usage-budget CLI first, through a new vendor-neutral shim `scripts/adapters/usage-budget.sh` and its Orca adapter
(the only caller of `budget.js`, sharing the checkout resolver and the CLI watchdog with `pr-claim.sh` through a new
sourced `orca-lib.sh`, extracted behaviour-preserving). A new `scripts/automate-budget.sh` sizes each item, asks for
its estimate, starts the largest Queue-order prefix that fits and parks the rest with the new run-level `pause_reason:
budget_deferred` (no `picked` line, the run lock released, `budget plan` told why; `## Current` carries a
`- budget_resume_at: <resumeAt> | binding: <binding>` line, written by `current-set`'s new `--resume-at` / `--binding`
flags and removed by any other pause_reason); an unknown answer or a CLI error — for any item of a wave, the
first or a later one — starts one unit (fail-open; a wave starts one lane, never the prefix fitted so far), `LOOMWRIGHT_BUDGET=off` skips the check, and running steps (phases, drains, heal rounds,
anything inside a lane) never ask. `/automate --resume <run_id>` asks again; nothing schedules it. Every session the
engine spawns now carries `LOOMWRIGHT_RUN_ID` (the coordinator run's id) and `LOOMWRIGHT_UNATTENDED` (`launch-pad`,
`automate` or `worker`). Contracts: `docs/result-schemas/automate-run.md` "The usage budget" and
`docs/ARCHITECTURE_CONTRACTS.md` §"Portability"; live evidence in `docs/evidence/usage-budget-live.md`.
