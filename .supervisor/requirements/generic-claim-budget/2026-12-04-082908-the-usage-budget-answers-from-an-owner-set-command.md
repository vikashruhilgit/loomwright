# The usage budget answers from an owner-set command, not a vendor's checkout

## Status: done
- **PR:** https://github.com/vikashruhilgit/loomwright/pull/1284

**As the** owner running `/automate`,
**I want** the start-boundary usage check to ask a command I choose, or no command at all,
**so that** Loomwright's budget works with any usage source (another tool, Loomwright Studio's own limits, a script of mine) and names no vendor.

## Why
- `scripts/adapters/usage-budget.sh` looks neutral, but its one line `exec`s `adapters/orca/usage-budget.sh`. That file runs `node <checkout>/cli/lib/cli/src/budget.js` from one tool's checkout. It finds the checkout through the PR claim's seams (`pr-claim.sh seams` `env_checkout`, the `# loomwright-claim-guard` settings entry) and the shared `orca-lib.sh`.
- The policy side, `automate-budget.sh` (size, estimate, fit, the fail-open one-unit rule, `budget plan` on a deferral), is already vendor-neutral. Only where the answer comes from is fixed.

## Acceptance Criteria
- [ ] The budget reader is core code at `loomwright/scripts/usage-budget.sh`. Its normalized answer is unchanged: exactly one stdout line, `verdict=<v> fit_count=<n> binding=<b> resume_at=<iso> source=<src> estimate_pct=<p> confidence=<c>`, exit 0 on every path. `automate-budget.sh` reaches it at that path; `scripts/adapters/usage-budget.sh` is kept as a one-line `exec` or removed with its callers moved (stated in the PR).
- [ ] `LOOMWRIGHT_BUDGET_CMD` names an executable. When set, the reader runs it with the same subcommand and flags `automate-budget.sh` passes today (`fit`, `estimate`, `plan`, `status`, …, flags verbatim), under the existing watchdog (`LOOMWRIGHT_BUDGET_WATCHDOG_S`, default 20), and normalizes its output into the line above. Loomwright's spec for the command's input and output lives in Loomwright's docs.
- [ ] With `LOOMWRIGHT_BUDGET_CMD` unset or empty, or not an executable file, the answer is `verdict=unknown … source=none` with a `reason`, and every item starts (the existing fail-open rule).
- [ ] With the command failing (non-zero exit, unparseable output, a timeout), the answer is `verdict=unknown` with the reason, and no child is left behind.
- [ ] `LOOMWRIGHT_BUDGET=off` still skips any call, and the spawn markers (`LOOMWRIGHT_RUN_ID`, `LOOMWRIGHT_UNATTENDED`) are still set, unchanged.
- [ ] Nothing in `loomwright/` reads the claim's seams or a settings-file hook entry to find a budget source, and nothing names a vendor's checkout or CLI path (`BUDGET_REL`, `cli/lib/cli/src/budget.js`). `orca-lib.sh` is removed, or holds nothing the budget reads. A grep test fails on any hit outside the changelog and docs history.
- [ ] Test legs, with a stub command: a `fit` answer read back field for field; no command; a command that is not executable; exit 1; non-JSON output; past the watchdog; `LOOMWRIGHT_BUDGET=off` making no call.
- [ ] `docs/vendor-coupling-manifest.json` and `check-vendor-coupling.sh` pass with the reader counted as core.

## Non-goals
- Changing `automate-budget.sh`'s policy (size, estimate, fit, one-unit rule, deferral).
- Writing the command any particular tool supplies. That tool's repo provides it.
- Calling the budget from running steps. Only the start boundaries call it, as today.

## Owner decisions
- 2026-12-04: "Lw is not orca specific plugin". Make the usage budget generic.
- 2026-12-04: "Yes, write them" to the plan: the budget asks an owner-set command; with none, it answers `unknown` and the run proceeds.

## Priority: MVP
**Rationale:** it is the second place where Loomwright's behaviour depends on one vendor's checkout. It ships in the same release as the claim, because both read the same seams today.

## Assumptions
- An owner who relied on the built-in checkout lookup sets `LOOMWRIGHT_BUDGET_CMD` to the other tool's budget command once that tool provides one. Until then their runs answer `unknown` and proceed, which is today's behaviour with no checkout.

## Risks
- A command that prints a slightly different shape would read as `unknown` (fail-open), so a mis-set command can silently disable deferrals. The answer line's `reason` names it.

## Validation (must pass before merge)
1. **Static — the budget suite:** the moved `test-usage-budget.sh` with every leg above, `test-automate-next-step.d/17-usage-budget.sh`, `test-adapter-core-cleanliness.sh` and `check-vendor-coupling.sh` pass; `bash scripts/ci-local.sh --affected` is green.
2. **Running system — no source still runs:** an `/automate` run with `LOOMWRIGHT_BUDGET_CMD` unset records `verdict=unknown source=none` at its budget step and picks the item.

## Depends on
2026-12-04-082908-the-pr-claim-is-loomwrights-own.md

## Touches
loomwright/scripts/usage-budget.sh
loomwright/scripts/adapters/usage-budget.sh
loomwright/scripts/adapters/orca/usage-budget.sh
loomwright/scripts/adapters/orca/test-usage-budget.sh
loomwright/scripts/adapters/orca/orca-lib.sh
loomwright/scripts/automate-budget.sh
loomwright/scripts/test-automate-next-step.d/17-usage-budget.sh
loomwright/docs/ARCHITECTURE_CONTRACTS.md
loomwright/docs/result-schemas/automate-run.md
loomwright/docs/vendor-coupling-manifest.json

<!-- loomwright:requirement-closeout -->
## Status: done
- **Completed:** 2026-12-23T02:02:59Z
- **Brief:** .supervisor/jobs/done/2026-12-22-usage-budget-owner-command.md
- **PR:** https://github.com/vikashruhilgit/loomwright/pull/1284
