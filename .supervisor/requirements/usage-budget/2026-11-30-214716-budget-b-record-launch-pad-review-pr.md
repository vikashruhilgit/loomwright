# Usage budget B — record actual usage, and check before standalone Launch Pad and `/review-pr`

## Status: pending

Request: 2026-11-30, from the Orca coordinator for `orca-plugin-dev` (metadata only). Contract: `vikashruhilgit/loomwright-orca` `docs/requirements/usage-budget.md` at `7f3a39a`, stories S9 (record what each unit cost), S10 (`budget estimate` / `fit` / `record`) and S7 (fail open). This story reuses story A's adapter (`scripts/adapters/usage-budget.sh`), its resolution order, its `usage-ok.sh` fallback and its fail-open rule unchanged.

**As** the owner,
**I want** Loomwright to tell the budget what each finished unit of work really used, and to check the budget before a standalone Launch Pad or `/review-pr` starts,
**so that** estimates come from this machine's own history, and the units Loomwright starts outside `/automate` follow the same budget.

## Acceptance Criteria

**Part B1 — record actuals (contract S9 `budget record`)**

- [ ] **What is recorded, and when.** One `budget record` call per finished unit, in the shape the contract defines (`--kind <k> --repo <o/r> --run <id> --session <id>… --files <n> --phases <n>`; the exact flags are whatever `docs/BUDGET.md` pins at `v:1`):
  - `automate-item`: when an item's pass ends (closeout, or a terminal park: `awaiting_merge`, `escalated`, `ready_for_release`, `budget_deferred` after a started phase). Every phase session id of the item, the PR's changed-file count, and the count of phases completed.
  - `launch-pad`: when a Launch Pad phase or a standalone `/launch-pad` ends (saved or aborted), with its session id and the brief's File Impact Map count (null when none).
  - `drain-round`: when each review→fix round of an owned drain or a standalone `/review-pr` ends, with its session id(s) and the PR's changed-file count.
  - `worker`: when a Supervisor worker finishes, in the form the contract settles for a subagent transcript (Contract questions Q6). Until that answer exists, workers are not recorded separately. Their tokens are already in the `automate-item` line's sessions.
- [ ] **The outcome is part of the record.** A unit that failed or aborted is still recorded, with the contract's `ok` field false, in the form `docs/BUDGET.md` pins (Q7).
- [ ] **Fail-safe.** No CLI (story A's `not available`) ⇒ nothing is recorded, with one `budget record skipped (no CLI)` Progress line per run; `usage-ok.sh` has no record and is never called for it. A non-zero exit (`2` included) writes one `budget record failed (<exit>): <first stderr line>` Progress line or session-log row, and changes nothing else. Recording never fails, delays or re-parks a run, and runs only after the unit's own result is written. `LOOMWRIGHT_BUDGET=off` skips it.
- [ ] Loomwright never writes the history file itself. Only the CLI does (contract S9: the store is written only by the plugin worker and `budget record`).

**Part B2 — standalone Launch Pad**

- [ ] Before a standalone `/launch-pad` starts discovery (the `/automate` Launch Pad phase is covered by story A's phase-launch check), it calls `budget fit --estimate auto --kind launch-pad --size <bucket>`, where `<bucket>` comes from the goal's requirement file's Touches count when it was given one, else no bucket (unknown).
- [ ] **The owner's own run is never blocked (contract D3).** An interactive, attended run (no `LOOMWRIGHT_UNATTENDED` in the session's start environment) that gets `does-not-fit` asks once, `header: "BUDGET"`: "Over today's budget (<reason>). Start anyway / Stop". `Start anyway` proceeds and is logged. A run that cannot ask (`--non-interactive`, a subagent, or an unattended marker) stops before discovery with the named status `budget_deferred` and the resume hint, saving nothing. This is its can't-ask branch, added to `docs/ARCHITECTURE_CONTRACTS.md` §"Question-gate inventory".
- [ ] `unknown` follows story A's fail-open rule (start, with the pinned unknown line).

**Part B3 — standalone `/review-pr`**

- [ ] Before a standalone `/review-pr` starts its first round, and before `dispatch-pr-review.sh` detaches a drain (Supervisor step 5.5 and the `PostToolUse[Bash]` `gh pr create` hook path), it calls `budget fit --estimate auto --kind drain-round --size <PR's changed-file bucket>`. Later rounds of a running loop are running steps and are never checked.
- [ ] `does-not-fit`: an interactive, attended `/review-pr` asks as in B2. A detached dispatch, or a run that cannot ask, does not start. It ends with `REVIEW_HEAL_RESULT` `status: budget_deferred` (the PR is left untouched, and the resume hint names `/review-pr <url>` after `resumeAt`). Its detached-dispatch artifact records the deferral, so the merge watcher and `/backlog` read it as "not drained yet", never as drained.
- [ ] `budget_deferred` is added to the `REVIEW_HEAL_RESULT` status enum in `docs/result-schemas/review-heal-result.md`, `docs/RESULT_SCHEMAS.md`, `skills/review-heal/SKILL.md` and every surface that restates it, in the same change. A consumer that sees it treats it like a drain that never ran: it is neither `READY` nor `ESCALATED` (CLAUDE.md "Two review lenses" — an absent review is not clean).
- [ ] **Docs.** `commands/launch-pad.md` and `commands/review-pr.md` name the check, the attended/unattended split and story A's adapter header for the env vars. `commands/review-pr.md` already documents the claim env vars, so the budget ones go beside them. `docs/HOOKS.md` gets no row, because no hook is added.

## Non-goals
- Exact per-unit usage, or Loomwright reading transcripts or pricing tokens itself (the CLI attributes usage, S9).
- Blocking the owner's own attended runs (D3): they get one question, never a refusal.
- Checks inside a running `/review-pr` loop or Launch Pad.
- Story A's `/automate` boundaries, adapter and fallback.

## Owner decisions
- 2026-11-30 (coordinator, relaying `orca-plugin-dev`): record actual usage on run, phase or worker finish in the contract's shape; Launch Pad and standalone `/review-pr` check before starting; `unknown` or no CLI follows the contract's fail-open rule exactly and is logged.
- 2026-11-30 (coordinator): the dependency on the not-yet-shipped CLI is accepted; the live V-step waits for the CLI (Validation below).

## Priority: MVP
**Rationale:** without records, `budget estimate` stays at `confidence: none` and every planner check is fail-open (contract S9: "recording must start before anyone plans with it").

## Assumptions
- The contract's `record` flags at `7f3a39a` are final enough to build against with a stub, and `docs/BUDGET.md` will pin them.
- An attended session is one without `LOOMWRIGHT_UNATTENDED` in its start environment (contract D3/S3). Loomwright reads that variable and never sets it here (Q2 in story A).

## Dependencies
- Depends on: story A (its adapter, resolution and fail-open rule), and the loomwright-orca `budget` CLI's `record` command shipping on loomwright-orca `main`.
- Blocks: contract S12 (today's plan in the Work panel) gets Loomwright's rows.

## Risks
- A new `REVIEW_HEAL_RESULT` status could be misread as clean by a consumer. The AC names it as not-drained, and the enum surfaces are updated together.
- Recording at a terminal park and again at closeout would double-count an item. The test asserts one `automate-item` record per item pass, keyed by run id and item.

## Contract questions for orca-plugin-dev
- **Q6:** How does `budget record --session` address a subagent transcript (`<session>/subagents/agent-<id>.jsonl`)? Should Loomwright record Supervisor workers as `worker` lines at all, given the `automate-item` line's sessions may already include their tokens?
- **Q7:** The S9 line has `ok`, but the `record` example shows no flag for it. Is it `--ok true|false`, or does the CLI derive it?

## Validation (must pass before merge)
1. **Static — stub CLI:** new legs in `scripts/adapters/orca/test-usage-budget.sh`, `scripts/test-automate-next-step.d/17-usage-budget.sh`, `scripts/test-launch-pad-phase.sh` and `scripts/test-dispatch-pr-review.sh` pass. They use a stub `budget.js` that logs argv. They assert: one `record` per finished unit with the contract's flags (item pass, Launch Pad, each drain round), and exactly one `automate-item` record per item pass; a failed unit is recorded with `ok` false; no CLI ⇒ the skip line and no fallback call; a record exit of `2` / `7` ⇒ the failure line, and the run's result and exit are unchanged; standalone `/launch-pad` and `/review-pr` with exit `10` attended ⇒ one `BUDGET` question, can't-ask ⇒ `budget_deferred` before any write; detached dispatch with exit `10` ⇒ no drain spawned and the deferral recorded in the artifact; exit `20` ⇒ starts, with the unknown line. The `REVIEW_HEAL_RESULT` enum mirror check, `scripts/check-doc-currency.sh` and `bash scripts/ci-local.sh --affected` are green.
2. **Running system — the real CLI (runs when loomwright-orca ships `budget.js` with `record`):** after one `/automate` item and one standalone `/review-pr` on a sandbox repo, `budget estimate --kind automate-item` and `--kind drain-round` on the live store each count one more sample, and the history lines name the item's sessions. Until the CLI exists this step cannot run: `/automate` does not pick this item before then. If it is built early, its PR stays open until this step passes. Evidence is appended to `docs/evidence/usage-budget-live.md`.

## Depends on
2026-11-30-214716-budget-a-automate-start-boundaries.md

## Touches
loomwright/scripts/adapters/orca/usage-budget.sh
loomwright/scripts/adapters/orca/test-usage-budget.sh
loomwright/scripts/automate-next-step.sh
loomwright/scripts/test-automate-next-step.d/17-usage-budget.sh
loomwright/scripts/launch-pad-phase.sh
loomwright/scripts/test-launch-pad-phase.sh
loomwright/scripts/dispatch-pr-review.sh
loomwright/scripts/test-dispatch-pr-review.sh
loomwright/commands/launch-pad.md
loomwright/agents/launch-pad.md
loomwright/commands/review-pr.md
loomwright/skills/review-heal/SKILL.md
loomwright/docs/RESULT_SCHEMAS.md
loomwright/docs/result-schemas/review-heal-result.md
loomwright/docs/ARCHITECTURE_CONTRACTS.md
loomwright/docs/prompt-token-budgets.json
docs/evidence/usage-budget-live.md
changelog.d
