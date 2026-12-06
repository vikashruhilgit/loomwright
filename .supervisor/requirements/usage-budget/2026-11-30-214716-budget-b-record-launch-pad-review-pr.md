# Usage budget B — record actual usage, and check before standalone Launch Pad and `/review-pr`

## Status: done
- **PR:** https://github.com/vikashruhilgit/loomwright/pull/1116

Request: 2026-11-30, from the Orca coordinator for `orca-plugin-dev` (metadata only); revised the same day with orca-plugin-dev's binding answers to Q1-Q7 (Owner decisions). Contract: `vikashruhilgit/loomwright-orca` `docs/requirements/usage-budget.md` at `7f3a39a`, stories S9 (record what each unit cost), S10 (`budget estimate` / `fit` / `record`) and S7 (fail open). This story reuses story A's vendor-neutral shim (`scripts/adapters/usage-budget.sh`), its fail-open rule and its spawn markers unchanged.

**Generic, not vendor-specific (owner, 2026-12-04).** The budget is a generic Loomwright capability; loomwright-orca's `budget.js` is today's only *source*, reached through `adapters/orca/`. Every call in this story goes through the shim, never a vendor path, and no file outside `adapters/` names a vendor (`test-adapter-core-cleanliness.sh` leg L). `record` joins `fit` / `estimate` / `plan` as part of the adapter line contract any `adapters/<name>/usage-budget.sh` speaks (the shim's header). **No budget source configured** (the shim's `configured` probe answers `configured=no`, #1105) means **no budget**: nothing is checked, asked or recorded, and the run is exactly today's. Only a configured source that answers `unknown` follows the fail-open rule.

**As** the owner,
**I want** Loomwright to tell the budget what each finished unit of work really used, and to check the budget before a standalone Launch Pad or `/review-pr` starts,
**so that** estimates come from this machine's own history, and the units Loomwright starts outside `/automate` follow the same budget.

## Acceptance Criteria

**Part B1 — record actuals (contract S9 `budget record`)**

- [ ] **Only Loomwright's top-level units are recorded** (Q6), one `budget record` call per finished unit: `budget record --kind <k> --repo <o/r> --run <id> --session <id> [--session <id>…] --files <n> --phases <n> --ok true|false`. `--ok` is required (Q7). `--session` is repeatable and takes **top-level** Claude session ids only (transcript basenames under the Claude projects folder). The CLI includes subagent transcripts by itself, so Loomwright never passes one. The units:
  - `automate-item`: when an item's pass ends (closeout, or a terminal park: `awaiting_merge`, `escalated`, `ready_for_release`). It carries every top-level phase session id of the item (launch-pad, supervisor, drain), the PR's changed-file count, and the count of phases completed.
  - `launch-pad`: when a standalone `/launch-pad` ends (saved or aborted). It carries its session id and the brief's File Impact Map count (`--files` omitted when there is none). A Launch Pad phase inside `/automate` is part of its `automate-item`, and is not recorded twice.
  - `drain-round`: when each review→fix round of a standalone `/review-pr` or a detached drain (`dispatch-pr-review.sh`) ends. It carries the round's top-level session id and the PR's changed-file count. The owned drain inside `/automate` is part of its `automate-item`, and is not recorded twice.
- [ ] **Never recorded:** units another tool records itself (today: Orca orchestration workers, which the Orca plugin records, Q6), Supervisor workers or any other subagent as its own unit, and units that never started (a `budget_deferred` before PICK).
- [ ] **The outcome is part of the record.** A unit that failed, aborted or parked `escalated` is still recorded, with `--ok false`. A unit that reached its success state (merged, `READY`, a saved brief) is recorded with `--ok true`.
- [ ] **Exactly once.** One `automate-item` record per item pass, keyed by run id and item. A park followed by a later closeout of the same pass does not record it again. A test asserts the count.
- [ ] **Fail-safe.** No budget source configured (`configured=no`) ⇒ no `record` call and no line at all: there is no budget. A configured source whose `record` answers unknown (no runnable CLI, a timeout, a crash) ⇒ nothing is recorded, with one `budget record skipped (<reason>)` Progress line per run. Exit `2` is caller misuse: it is logged loudly, as one `budget record ERROR (exit 2): <first stderr line>` Progress line or session-log row plus a stderr line (Q3). Any other non-zero exit writes one `budget record failed (<exit>): <first stderr line>` line. Neither changes anything else. Recording never fails, delays or re-parks a run, and runs only after the unit's own result is written. `LOOMWRIGHT_BUDGET=off` skips it.
- [ ] Loomwright never writes the history file itself. Only the budget source does, through its adapter (contract S9: the store is written only by the plugin worker and `budget record`).
- [ ] **Through the shim only.** `record`, and the B2/B3 `fit` calls, run as `scripts/adapters/usage-budget.sh <command> …` and read its one normalized line; no core file, prompt or test outside `adapters/` names a vendor, a vendor path or `budget.js`. The shim's header lists `record` in the adapter line contract (its fields and the `verdict` an adapter answers for a recorded / rejected / unknown record), so a second source is one new adapter.

**Part B2 — standalone Launch Pad**

- [ ] **No source, no check.** Before any B2 or B3 check, the shim's `configured` probe; `configured=no` ⇒ no `fit` call, no question, no line: the run starts exactly as today.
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
- Story A's `/automate` boundaries, adapter and markers.
- A second budget adapter (the contract makes one possible; building one is its own item).
- The PR-claim shim's own hard-wired adapter (`adapters/pr-claim.sh`), the same shape as the budget shim had before #1105.

## Owner decisions
- 2026-11-30 (coordinator, relaying `orca-plugin-dev`): record actual usage when a unit finishes, in the contract's shape; Launch Pad and standalone `/review-pr` check before starting; `unknown` or no CLI follows the contract's fail-open rule exactly and is logged.
- 2026-11-30 (coordinator): the dependency on the not-yet-shipped CLI is accepted; the live V-step waits for the CLI (Validation below).
- 2026-11-30 (orca-plugin-dev, binding, via the coordinator):
  - **Q6:** `--session <id>` is repeatable and takes top-level Claude session ids; subagent transcripts are included automatically. Record only Loomwright's top-level units (`automate-item`, `launch-pad`, `drain-round`), never Orca orchestration workers, which the plugin records itself.
  - **Q7:** `--ok true|false` is required on `record`.
  - **Q1** (from story A): a spawn carrying the run's own `LOOMWRIGHT_RUN_ID` is a running step.
  - **Q3:** exit `2` is caller misuse, logged loudly; the boundary is treated as unknown.
- 2026-12-04 (owner): **the budget is generic, not Orca-specific.** No budget source configured is no budget (off), never an unknown reading — a user without a budget source is never throttled, asked or logged at. Supersedes the 2026-11-30 "no CLI follows the fail-open rule" for the no-source case; a configured source answering unknown still fails open. Shipped for story A's boundaries in #1105 (the `configured` probe, adapter selection by `LOOMWRIGHT_BUDGET_ADAPTER`).

## Priority: MVP
**Rationale:** without records, `budget estimate` stays at `confidence: none` and every planner check falls back to the one-unit rule (contract S9: "recording must start before anyone plans with it").

## Assumptions
- The `record` flags confirmed above are final, and `docs/BUDGET.md` will pin them at `v:1`.
- An attended session is one without `LOOMWRIGHT_UNATTENDED` in its start environment (contract D3/S3). Story A sets the marker on every session Loomwright spawns.

## Dependencies
- Depends on: story A (its shim, fail-open rule and markers) **and #1105 merged** (the `configured` probe and adapter selection this story builds on). The source's `record` command: loomwright-orca's `budget.js` ships it (`docs/BUDGET.md` §`budget record`; checked 2026-12-04 at `d5ce666`).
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
   - no budget source configured (`configured=no`) ⇒ no `record`, no `fit`, no question and no budget line on any path (automate-item, standalone `/launch-pad`, standalone `/review-pr`, a detached dispatch);
   - a configured source with no runnable CLI ⇒ the `budget record skipped (<reason>)` line;
   - no file outside `adapters/` names a vendor or `budget.js` (leg L stays green);
   - a record exit of `2` ⇒ the ERROR line, and of `7` ⇒ the failure line, with the run's result and exit unchanged in both cases;
   - standalone `/launch-pad` and `/review-pr` with exit `10`: attended ⇒ one `BUDGET` question; can't-ask ⇒ `budget_deferred` before any write;
   - a detached dispatch with exit `10` and no `LOOMWRIGHT_RUN_ID` ⇒ no drain spawned and the deferral recorded in the artifact;
   - the same dispatch with `LOOMWRIGHT_RUN_ID` set ⇒ no `fit` call;
   - exit `20` ⇒ starts, with the unknown line.
   The `REVIEW_HEAL_RESULT` enum mirror check, `scripts/check-doc-currency.sh` and `bash scripts/ci-local.sh --affected` are green.
2. **Running system — the real source (`record` ships in loomwright-orca's `budget.js`):** after one `/automate` item and one standalone `/review-pr` on a sandbox repo, `budget estimate --kind automate-item` and `--kind drain-round` on the live store each count one more sample, and the history lines name the item's top-level sessions. Recording into the owner's real store may need the owner to run it (Orca's settings guard refuses some budget commands from agent sessions, as in story A); if so, the PR records the exact commands and this step is the owner's. Evidence is appended to `docs/evidence/usage-budget-live.md`.

## Depends on
2026-11-30-214716-budget-a-automate-start-boundaries.md

## Touches
loomwright/scripts/adapters/usage-budget.sh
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

<!-- loomwright:requirement-closeout -->
## Status: done
- **Completed:** 2026-12-06T07:14:16Z
- **Brief:** .supervisor/jobs/done/2026-12-05-usage-budget-b-record-launch-pad-review-pr.md
- **PR:** https://github.com/vikashruhilgit/loomwright/pull/1116
