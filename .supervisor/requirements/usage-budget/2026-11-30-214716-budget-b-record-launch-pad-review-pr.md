# Usage budget B — record actual usage, and check before standalone Launch Pad and `/review-pr`

## Status: pending

Request: 2026-11-30, from the Orca coordinator for `orca-plugin-dev` (metadata only); revised the same day with orca-plugin-dev's binding answers to Q1-Q7 (Owner decisions). Contract: `vikashruhilgit/loomwright-orca` `docs/requirements/usage-budget.md` at `7f3a39a`, stories S9 (record what each unit cost), S10 (`budget estimate` / `fit` / `record`) and S7 (fail open). This story reuses story A's adapter (`scripts/adapters/usage-budget.sh`), its resolution, its `usage-ok.sh` fallback, its fail-open rule and its spawn markers unchanged.

**As** the owner,
**I want** Loomwright to tell the budget what each finished unit of work really used, and to check the budget before a standalone Launch Pad or `/review-pr` starts,
**so that** estimates come from this machine's own history, and the units Loomwright starts outside `/automate` follow the same budget.

## Acceptance Criteria

**Part B1 — record actuals (contract S9 `budget record`)**

- [ ] **Only Loomwright's top-level units are recorded** (Q6), one `budget record` call per finished unit: `budget record --kind <k> --repo <o/r> --run <id> --session <id> [--session <id>…] --files <n> --phases <n> --ok true|false`. `--ok` is required (Q7). `--session` is repeatable and takes **top-level** Claude session ids only (transcript basenames under the Claude projects folder). The CLI includes subagent transcripts by itself, so Loomwright never passes one. The units:
  - `automate-item`: when an item's pass ends (closeout, or a terminal park: `awaiting_merge`, `escalated`, `ready_for_release`). It carries every top-level phase session id of the item (launch-pad, supervisor, drain), the PR's changed-file count, and the count of phases completed.
  - `launch-pad`: when a standalone `/launch-pad` ends (saved or aborted). It carries its session id and the brief's File Impact Map count (`--files` omitted when there is none). A Launch Pad phase inside `/automate` is part of its `automate-item`, and is not recorded twice.
  - `drain-round`: when each review→fix round of a standalone `/review-pr` or a detached drain (`dispatch-pr-review.sh`) ends. It carries the round's top-level session id and the PR's changed-file count. The owned drain inside `/automate` is part of its `automate-item`, and is not recorded twice.
- [ ] **Never recorded:** Orca orchestration workers (the Orca plugin records those, Q6), Supervisor workers or any other subagent as its own unit, and units that never started (a `budget_deferred` before PICK).
- [ ] **The outcome is part of the record.** A unit that failed, aborted or parked `escalated` is still recorded, with `--ok false`. A unit that reached its success state (merged, `READY`, a saved brief) is recorded with `--ok true`.
- [ ] **Exactly once.** One `automate-item` record per item pass, keyed by run id and item. A park followed by a later closeout of the same pass does not record it again. A test asserts the count.
- [ ] **Fail-safe.** No CLI (story A's `source=none`) ⇒ nothing is recorded, with one `budget record skipped (no CLI)` Progress line per run. `usage-ok.sh` has no record and is never called for it. Exit `2` is caller misuse: it is logged loudly, as one `budget record ERROR (exit 2): <first stderr line>` Progress line or session-log row plus a stderr line (Q3). Any other non-zero exit writes one `budget record failed (<exit>): <first stderr line>` line. Neither changes anything else. Recording never fails, delays or re-parks a run, and runs only after the unit's own result is written. `LOOMWRIGHT_BUDGET=off` skips it.
- [ ] Loomwright never writes the history file itself. Only the CLI does (contract S9: the store is written only by the plugin worker and `budget record`).

**Part B2 — standalone Launch Pad**

- [ ] Before a standalone `/launch-pad` starts discovery, it calls `budget fit --estimate auto --kind launch-pad --size <bucket>`. The bucket comes from the Touches count of the requirement file it was given. When there is no file or no bucket, it calls `fit --estimate 0` instead (story A Part A2's no-estimate rule). A Launch Pad phase inside `/automate` is a running step and is never checked here (story A, Q1).
- [ ] **The owner's own run is never blocked (contract D3).** An interactive, attended run (no `LOOMWRIGHT_UNATTENDED` in the session's start environment) that gets `does-not-fit` asks once, `header: "BUDGET"`: "Over today's budget (<reason>). Start anyway / Stop". `Start anyway` proceeds and is logged. A run that cannot ask (`--non-interactive`, a subagent, or an unattended marker) stops before discovery with the named status `budget_deferred` and the resume hint, saving nothing. This is its can't-ask branch, added to `docs/ARCHITECTURE_CONTRACTS.md` §"Question-gate inventory".
- [ ] `unknown` (and exit `2`, logged loudly as an error) follows story A's fail-open rule: it starts, with the pinned unknown line.

**Part B3 — standalone `/review-pr`**

- [ ] Before a standalone `/review-pr` starts its first round, and before `dispatch-pr-review.sh` detaches a drain **outside** an `/automate` run, it calls `budget fit --estimate auto --kind drain-round --size <PR's changed-file bucket>`. The detached drain is dispatched from Supervisor step 5.5 or the `PostToolUse[Bash]` `gh pr create` hook path, when no `LOOMWRIGHT_RUN_ID` is in the dispatching session's env. A dispatch inside an `/automate` run (its env has `LOOMWRIGHT_RUN_ID`) is a running step and is not checked (Q1). Later rounds of a running loop are running steps and are never checked.
- [ ] `does-not-fit`: an interactive, attended `/review-pr` asks as in B2. A detached dispatch, or a run that cannot ask, does not start. It ends with `REVIEW_HEAL_RESULT` `status: budget_deferred`: the PR is left untouched, and the resume hint names `/review-pr <url>` after `resumeAt`. Its detached-dispatch artifact records the deferral, so the merge watcher and `/backlog` read it as "not drained yet", never as drained.
- [ ] `budget_deferred` is added to the `REVIEW_HEAL_RESULT` status enum in `docs/result-schemas/review-heal-result.md`, `docs/RESULT_SCHEMAS.md`, `skills/review-heal/SKILL.md` and every surface that restates it, in the same change. A consumer that sees it treats it like a drain that never ran: it is neither `READY` nor `ESCALATED` (CLAUDE.md "Two review lenses" — an absent review is not clean).
- [ ] **Docs.** `commands/launch-pad.md` and `commands/review-pr.md` name the check, the attended/unattended split, the running-step exemption under `LOOMWRIGHT_RUN_ID`, and story A's adapter header for the env vars. `commands/review-pr.md` already documents the claim env vars, so the budget ones go beside them. `docs/HOOKS.md` gets no row, because no hook is added.

## Non-goals
- Exact per-unit usage, or Loomwright reading transcripts or pricing tokens itself (the CLI attributes usage, S9).
- Recording Orca orchestration workers or Supervisor workers as their own units (Q6).
- Blocking the owner's own attended runs (D3): they get one question, never a refusal.
- Checks inside a running `/review-pr` loop or Launch Pad, or inside an `/automate` run.
- Story A's `/automate` boundaries, adapter, fallback and markers.

## Owner decisions
- 2026-11-30 (coordinator, relaying `orca-plugin-dev`): record actual usage when a unit finishes, in the contract's shape; Launch Pad and standalone `/review-pr` check before starting; `unknown` or no CLI follows the contract's fail-open rule exactly and is logged.
- 2026-11-30 (coordinator): the dependency on the not-yet-shipped CLI is accepted; the live V-step waits for the CLI (Validation below).
- 2026-11-30 (orca-plugin-dev, binding, via the coordinator):
  - **Q6:** `--session <id>` is repeatable and takes top-level Claude session ids; subagent transcripts are included automatically. Record only Loomwright's top-level units (`automate-item`, `launch-pad`, `drain-round`), never Orca orchestration workers, which the plugin records itself.
  - **Q7:** `--ok true|false` is required on `record`.
  - **Q1** (from story A): a spawn carrying the run's own `LOOMWRIGHT_RUN_ID` is a running step.
  - **Q3:** exit `2` is caller misuse, logged loudly; the boundary is treated as unknown.

## Priority: MVP
**Rationale:** without records, `budget estimate` stays at `confidence: none` and every planner check falls back to the one-unit rule (contract S9: "recording must start before anyone plans with it").

## Assumptions
- The `record` flags confirmed above are final, and `docs/BUDGET.md` will pin them at `v:1`.
- An attended session is one without `LOOMWRIGHT_UNATTENDED` in its start environment (contract D3/S3). Story A sets the marker on every session Loomwright spawns.

## Dependencies
- Depends on: story A (its adapter, resolution, fail-open rule and markers), and the loomwright-orca `budget` CLI's `record` command shipping on loomwright-orca `main`.
- Blocks: contract S12 (today's plan in the Work panel) gets Loomwright's rows.

## Risks
- A new `REVIEW_HEAL_RESULT` status could be misread as clean by a consumer. The AC names it as not-drained, and the enum surfaces are updated together.
- An `automate-item` that also recorded its own Launch Pad or drain rounds would double-count. The ACs fold both into the item, and a test asserts one record per unit.

## Validation (must pass before merge)
1. **Static — stub CLI:** new legs in `scripts/adapters/orca/test-usage-budget.sh`, `scripts/test-automate-next-step.d/17-usage-budget.sh`, `scripts/test-launch-pad-phase.sh` and `scripts/test-dispatch-pr-review.sh` pass. They use story A's stub `budget.js` under a temp checkout, logging argv. They assert:
   - one `record` per finished unit with `--kind`, the repeatable top-level `--session` ids (no subagent id), `--files`, `--phases` and `--ok`;
   - exactly one `automate-item` record per item pass, with no separate `launch-pad` or `drain-round` record inside it;
   - no `worker` record ever;
   - a failed or escalated unit is recorded with `--ok false`;
   - no CLI ⇒ the skip line and no fallback call;
   - a record exit of `2` ⇒ the ERROR line, and of `7` ⇒ the failure line, with the run's result and exit unchanged in both cases;
   - standalone `/launch-pad` and `/review-pr` with exit `10`: attended ⇒ one `BUDGET` question; can't-ask ⇒ `budget_deferred` before any write;
   - a detached dispatch with exit `10` and no `LOOMWRIGHT_RUN_ID` ⇒ no drain spawned and the deferral recorded in the artifact;
   - the same dispatch with `LOOMWRIGHT_RUN_ID` set ⇒ no `fit` call;
   - exit `20` ⇒ starts, with the unknown line.
   The `REVIEW_HEAL_RESULT` enum mirror check, `scripts/check-doc-currency.sh` and `bash scripts/ci-local.sh --affected` are green.
2. **Running system — the real CLI (runs when loomwright-orca ships `budget.js` with `record`):** after one `/automate` item and one standalone `/review-pr` on a sandbox repo, `budget estimate --kind automate-item` and `--kind drain-round` on the live store each count one more sample, and the history lines name the item's top-level sessions. Until the CLI exists this step cannot run, so `/automate` does not pick this item before then. If it is built early, its PR stays open until this step passes. Evidence is appended to `docs/evidence/usage-budget-live.md`.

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
