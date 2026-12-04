# Usage budget A — `/automate` checks the budget before it starts an item, defers what does not fit, and marks every spawn

## Status: pending

Request: 2026-11-30, from the Orca coordinator for `orca-plugin-dev` (metadata only); revised the same day with orca-plugin-dev's binding answers to Q1-Q5 (Owner decisions). Contract: `vikashruhilgit/loomwright-orca` `docs/requirements/usage-budget.md` at `7f3a39a`, stories S3 (the unattended marker), S7 (fail open), S10 (the `budget` query contract) and S11 (start what fits). Loomwright is the "planner" the contract names as lw-dev's side. Set: A (this story: estimate, fit and defer at PICK and wave launch, plus the spawn markers) → B (record actual usage, plus the Launch Pad and standalone `/review-pr` checks).

**As** the owner running `/automate` loops on one Claude subscription,
**I want** `/automate` (sequential and `--parallel`) to ask the usage-budget CLI before it starts each Queue item, start only what fits today in queue order, leave the rest queued with a clear reason and a next-day resume hint, and mark every session it spawns so Orca's gate can tell a running item's next step from new work,
**so that** one day's unattended work cannot spend most of the weekly limit, and no item already running is ever cut off.

## Terms (from the contract; not restated beyond what the ACs need)
- **budget CLI**: `node <checkout>/cli/lib/cli/src/budget.js <command>` in loomwright-orca's checkout (contract S10; path confirmed by orca-plugin-dev, Q5). JSON on stdout; exit `0` fits / success, `10` does-not-fit (or paused), `20` unknown (stale, missing or disabled), `2` caller misuse; any other exit is a crash, read as unknown.
- **start boundary (in `/automate`)**: PICK of a new Queue item, and the `--parallel` wave launch (each lane is a new item). An item is fit-checked once, at its start, as one unit. Its phase launches (launch-pad → supervisor → drain), its fix-now re-drain and its heal rounds are **running steps** and are never checked (orca-plugin-dev Q1).
- **size bucket**: the contract's `S` (≤ 3 files), `M` (4-10), `L` (> 10).

## Acceptance Criteria

**Part A1 — resolving the CLI (one adapter, vendor-neutral entry point)**

- [ ] A new adapter `scripts/adapters/orca/usage-budget.sh` is the ONLY code in `loomwright/` that runs `budget.js`. Core code and prompts call the vendor-neutral shim `scripts/adapters/usage-budget.sh` (an `exec` shim like `scripts/adapters/pr-claim.sh`), so no file outside `adapters/` names Orca (`test-orca-mirror.sh` leg L stays green, with the new adapter added to whatever it enumerates).
- [ ] The CLI resolves exactly as `pr-claim.sh` resolves `claim-step.js`, through the SAME resolver (extracted or sourced from `pr-claim.sh`, never copied): `<checkout>` is `$LOOMWRIGHT_ORCA_CHECKOUT` when non-empty (`source=env`), else the path before `/hooks/claim-guard/` in the installed claim-guard hook entry in the Claude Code user settings (`source=claim_guard`), else none (`source=none`, no CLI ⇒ unknown). The CLI is `<checkout>/cli/lib/cli/src/budget.js`. Its relative path lives in ONE constant, printed by the adapter's `seams` query beside `claim_step_rel`. There is **no extra env name** for the CLI (Q5). A path that is not a regular file, or no `node`, counts as no CLI. The checkout is read-only: never built, written, `git`'d or `npm`'d. A test shows `pr-claim.sh` and the adapter resolve the same checkout from the same env and settings fixture.
- [ ] Every CLI call runs under a watchdog (default 20 s, `LOOMWRIGHT_BUDGET_WATCHDOG_S`, no `timeout(1)`); a timeout is read as unknown with reason `timeout`.
- [ ] **One source, no fallback.** `budget.js` is the only budget source. There is no `usage-ok.sh` fallback: the adapter never reads `~/.local/share/usage-budget/` or `USAGE_BUDGET_DIR`, and a test asserts no file in `loomwright/` outside the test's own fixtures names either. No CLI resolvable (`source=none`) ⇒ unknown ⇒ the fail-open rule (Part A4).
- [ ] **Kill switch.** `LOOMWRIGHT_BUDGET=off` in the coordinator's start environment skips every check, with one `budget: off (LOOMWRIGHT_BUDGET=off)` Progress line per run (the contract's owner-set kill switch). It never removes the spawn markers (Part A5).
- [ ] The adapter prints one normalized line per query, e.g. `verdict=fits|does-not-fit|unknown|error fit_count=<n> binding=<b|null> resume_at=<iso|null> source=env|claim_guard|none reason=<one line>`, and always exits 0 (a fail-SAFE reader). Each caller is tested for its empty-output case, which it reads as unknown.

**Part A2 — estimates (contract S10 `budget estimate`)**

- [ ] For each Queue item about to start, the engine calls `budget estimate --kind automate-item --size <bucket> --repo <owner/repo>`. `<bucket>` comes from the item's Touches count: `automate-helpers.sh right-size --json`'s file count, mapped to the contract's `S`/`M`/`L` thresholds, never to right-size's own `small`/`ok`/`large` labels.
- [ ] **No estimate** (a Touches-unknown item has no bucket, or `confidence: none` / `estimatePct: null`): the engine asks the cheap check `budget fit --estimate 0` (valid input, Q4). Exit `10` ⇒ defer, as in Part A3. Exit `0` or `20` ⇒ the fail-open one-unit rule (Part A4), because there is no estimate to size a batch by. A size is never guessed.
- [ ] The estimate, its `confidence` and its `samples` are written on the item's Progress line at PICK, e.g. `<ts> budget: estimate 0.8% (M, medium, 12 samples) — fits (remaining today 3.1%)`.

**Part A3 — fit and defer at the start boundaries (contract S10 `budget fit`, S11 rules 1-4)**

- [ ] **Sequential PICK.** Before PICK writes `picked` for the next item, the engine calls `budget fit --estimate <estimatePct>`. `fits` ⇒ the item is picked as today. `does-not-fit` ⇒ nothing is picked: the run parks with `pause_reason: budget_deferred`, the run lock is released, there is no `picked` line, and the park message is `budget: <binding> — <item> and <k> more queued; resumes <resumeAt in the run's local time> — run /automate --resume <run_id> then`. Queue order is kept: a later, smaller item never jumps ahead of a deferred one (contract S11 rule 2 starts the first `fitCount` in priority order).
- [ ] **`--parallel N` wave launch.** Before `lane-launch`, the coordinator estimates the wave's candidate items in Queue order and asks `budget fit --estimate <sum of the first k estimates>` for the largest prefix that fits (one call per prefix length, stopping at the first does-not-fit). It launches only that prefix (at most N lanes). The rest stay queued for the next wave or day, with the same reason line. A prefix of zero parks the coordinator run `budget_deferred`, as in the sequential case.
- [ ] **`budget plan`.** Each deferral also runs `budget plan --run <run_id> --queued <item>… --reason "budget: <binding>, resumes <resumeAt>"` (contract S11 rule 5), fail-safe: a non-zero exit writes one `budget plan failed (<exit>)` Progress line and changes nothing else.
- [ ] **Running steps are never checked** (Q1). No budget call runs at a phase launch, the fix-now re-drain, a heal round, or inside any running phase, session or worker. A test flips the stub CLI from `0` to `10` after PICK: the item's later phase launches and its fix-now re-drain still run, and only the next item's PICK defers. A test also asserts that no `budget` argv appears in the capture log between an item's `picked` line and its pass's end.
- [ ] **Next-day resume.** `--resume` of a `budget_deferred` run asks `fit` again before PICK, whatever the clock says: the reading decides, not `resumeAt`. `fits` resumes in Queue order, and `does-not-fit` re-parks with the new `resumeAt`. Nothing schedules the resume; the hint names when it is worth running (a `/loop` driver or Orca automation can run it). The Status line and `## Current` of a deferred run show the reason and resume time.

**Part A4 — the fail-open rule (contract S7 + S10 `unknown`), exactly**

- [ ] On `unknown` (exit `20`, any exit other than `0`/`10`/`2`, a timeout, empty adapter output, no CLI, no estimate with `fit --estimate 0` answering `0` or `20`), the engine follows the contract's planner policy (confirmed by orca-plugin-dev): **start at most one unit, then ask again**. Sequential: it picks the one next item. `--parallel`: it launches at most one lane in that wave. Each unknown writes one Progress line, `<ts> budget: unknown (<reason>; source=<src>) — fail-open, starting 1`, and one session-log row `{"event":"budget_check","verdict":"unknown","reason":…,"source":…}`.
- [ ] **Exit `2` is caller misuse** (Q3). It is logged loudly as an error: a Progress line `<ts> budget: ERROR cli rejected Loomwright's call (exit 2): <first stderr line> — treating this start as unknown`, a session-log row `{"event":"budget_check","verdict":"error",…}`, and the same line on the coordinator's stderr. That boundary is then handled as unknown (the one-unit rule). The run never stops on it.
- [ ] The budget check is a fail-SAFE emitter, never a correctness gate: no budget answer ever fails a run, aborts INIT or changes `heal_decision` / `gate-eval`. Only `does-not-fit` defers, and each deferral is a park the owner resumes.

**Part A5 — the spawn markers (contract S3; orca-plugin-dev Q1, Q2)**

- [ ] **`LOOMWRIGHT_RUN_ID`.** From PICK on, every session or process the engine spawns for the item carries `LOOMWRIGHT_RUN_ID=<run_id>` in its environment, either as an env prefix on the spawn command or inherited from a launch env that sets it. That covers every fresh phase (`phase-launch`: launch-pad, supervisor, drain), the fix-now re-drain, and every detached dispatch made inside the run. In a `--parallel` wave, every lane, and every phase a lane spawns, carries the **coordinator's** `run_id`, the run that fit-checked the wave. Each lane's own run file and `run_id` are unchanged. Orca's `PreToolUse` gate allows a spawn whose run id equals the spawning session's own and gates any other as new work. So a spawn that is missing the variable, or carries a different id, is a bug that the gate would refuse over the cap.
- [ ] **`LOOMWRIGHT_UNATTENDED`.** Every session Loomwright spawns carries `LOOMWRIGHT_UNATTENDED=<kind>`: `launch-pad` for a Launch Pad phase session; `automate` for the supervisor and drain phase sessions and for each lane session; `worker` for a detached drain (`dispatch-pr-review.sh`) or postmortem (`dispatch-pr-postmortem.sh`) session. Task subagents inherit their parent session's marker; nothing sets one per subagent. A session the owner starts (the `/automate` coordinator itself, a typed `/review-pr`) is never marked by Loomwright.
- [ ] **Never unset.** No Loomwright script or printed instruction unsets or blanks `LOOMWRIGHT_UNATTENDED` or `LOOMWRIGHT_RUN_ID` (`unset`, `env -u`, `VAR=`): orca-plugin-dev's guard refuses such a line. A static test greps `loomwright/` for those forms and fails on any hit outside the test's own fixtures.
- [ ] The markers are set even when the budget is off (`LOOMWRIGHT_BUDGET=off`) or there is no CLI. They describe the session, not the budget answer.
- [ ] Tests capture the launch env of each spawn path (`phase-launch` for each phase, `lane-launch`, a lane's phase, the fix-now re-drain, `dispatch-pr-review.sh`, `dispatch-pr-postmortem.sh`). They assert `LOOMWRIGHT_RUN_ID` equals the coordinator run's `run_id` and `LOOMWRIGHT_UNATTENDED` equals the kind above, and that a session the engine did not spawn gets neither.

**Part A6 — contracts, enumerations and docs**

- [ ] `pause_reason: budget_deferred` is added to the run-file template's list, `docs/result-schemas/automate-run.md`, and every surface that restates the enum, in the same change (house rule: a restated list is updated with its authority).
- [ ] The pinned Progress lines above are documented in `docs/result-schemas/automate-run.md` and the `automate-loop` skill (`per-item-loop.md` for PICK and the running-step rule; `lanes.md` for the wave launch and the lanes' `LOOMWRIGHT_RUN_ID`; `resume.md` for the deferred resume).
- [ ] **Docs.** The adapter's header is the authority for the env vars it reads (`LOOMWRIGHT_ORCA_CHECKOUT`, reused; `LOOMWRIGHT_BUDGET_WATCHDOG_S`; `LOOMWRIGHT_BUDGET`). `docs/ARCHITECTURE_CONTRACTS.md` names the two markers Loomwright sets (`LOOMWRIGHT_RUN_ID`, `LOOMWRIGHT_UNATTENDED` and its kinds) beside the claim holder's env contract. `commands/automate.md` points to both. `docs/HOOKS.md` gets no row, because no hook is added. Phase and lane launchers pass `LOOMWRIGHT_BUDGET` through when the coordinator has them (as they already do for the Orca claim settings), and never pass a derived checkout path.

## Non-goals
- Building the `budget` CLI, the probe, the cache or the Orca-side hooks and guard (loomwright-orca's S1-S10).
- Budget checks at phase launch, fix-now or heal rounds (running steps, Q1).
- Recording actual usage, the standalone Launch Pad check and the standalone `/review-pr` check (story B).
- Scheduling the next-day resume automatically.
- Re-ordering the Queue to fit more items (smaller-first packing).

## Owner decisions
- 2026-11-30 (coordinator, relaying `orca-plugin-dev`): running items and phases are never cut off; `unknown` or no CLI follows the contract's fail-open rule exactly and is logged; the pause reason is `budget_deferred` with a next-day resume hint; keep `usage-ok.sh` (exit 0/1) as a temporary fallback signal *(superseded 2026-12-02, below)*.
- 2026-11-30 (coordinator): the dependency on the not-yet-shipped CLI is accepted *(the CLI shipped; see 2026-12-02)*. The requirement is written now, and the live V-step waits for the CLI (Validation below). This stands in for the Assumption Check's "Proceed anyway" on the prerequisite flag.
- 2026-11-30 (orca-plugin-dev, binding, via the coordinator):
  - **Q1:** a phase launch for an already-picked item is a running step. The item is fit-checked once, at PICK, as a unit, and fix-now inside a running item is also a running step. Loomwright exports `LOOMWRIGHT_RUN_ID=<run_id>` at PICK, and every phase or wave spawn carries the same id, as an env prefix or inherited. Their `PreToolUse` gate allows a spawn whose run id equals the spawning session's own and gates any other.
  - **Q2:** Loomwright sets `LOOMWRIGHT_UNATTENDED=<automate|launch-pad|worker>` on every session it spawns. Building it is Loomwright's (Part A5), and their guard refuses unsetting it.
  - **Q3:** exit `2` is caller misuse: log it loudly as an error and treat that boundary as unknown (the one-unit rule); never stop the run.
  - **Q4:** `budget status` exits `0` allow, `10` paused (daily cap or weekly floor), `20` unknown (stale or disabled). `fit --estimate 0` is valid and answers `0` unless paused (`10`) or stale (`20`), as a cheap "may I start anything?" check.
  - **Q5:** the CLI is `node <checkout>/cli/lib/cli/src/budget.js <command>`, with the checkout resolved exactly as for `claim-step.js`, and no extra env name. Reuse `pr-claim.sh`'s resolver; never duplicate it.
  - The fail-open rule "start at most one, then ask again" matches their doc.
- 2026-12-02 (Tony for the owner, via the Orca coordinator): **drop the `usage-ok.sh` fallback.** That script is retired and always exits 0; loomwright-orca's `budget.js` (`docs/BUDGET.md` v1, live) is the only source. No CLI resolvable ⇒ unknown ⇒ the fail-open one-unit rule. Supersedes the 2026-11-30 "keep `usage-ok.sh`" decision; no follow-up removal item is needed.

## Priority: MVP
**Rationale:** the contract's planner rule (S11) only shapes the day once a planner follows it; `/automate` is the largest unattended spender. Without the markers, Orca's gate would treat a running item's own phase spawns as new work.

## Assumptions
- The contract's JSON shapes (`fit`, `estimate`, all `v:1`) and the exit codes confirmed above are final, and `docs/BUDGET.md` will pin them. The stub in the tests is written from that text.
- The `/automate` coordinator is the owner's own session, so its first fit check at PICK is the boundary. Orca's gate does not gate the coordinator's spawns, because they carry the run's id.

## Dependencies
- Depends on: the loomwright-orca `budget` CLI (contract S10, S11's `budget plan`) shipping on loomwright-orca `main`, and its `PreToolUse` gate honouring `LOOMWRIGHT_RUN_ID` for the live marker check. It is now live (`docs/BUDGET.md` v1: `fit`, `estimate`, `plan`). Part A5's markers can be built and tested by launch-env capture without the gate.
- Blocks: story B (it reuses this story's adapter and markers).

## Risks
- The contract's estimates start with no history, so `confidence: none` falls back to the `fit --estimate 0` check plus the one-unit rule. For the first days the budget throttles `/automate` only when the budget is already paused. This is expected and shows in the Progress lines.
- A spawn path that misses `LOOMWRIGHT_RUN_ID` would be gated as new work over the cap, which would cut off a running item from Orca's side. Each spawn path has its own launch-env test leg.
- A second copy of the checkout resolver would drift. The AC requires one shared resolver and a same-answer test.

## Validation (must pass before merge)
1. **Static — adapter, engine and launchers with a stub CLI:** a new `scripts/adapters/orca/test-usage-budget.sh`, a new `scripts/test-automate-next-step.d/17-usage-budget.sh` and a `test-automate-lanes.d/06-phase-sessions.sh` leg pass. They use a stub `cli/lib/cli/src/budget.js` under a temp checkout named by `LOOMWRIGHT_ORCA_CHECKOUT`, or by a settings fixture's claim-guard entry (`source=claim_guard`). The stub prints the contract's pinned `v:1` JSON and exits `0` / `10` / `20` / `2` / `7` (crash) / hangs (watchdog). Further legs cover: no CLI (`source=none` ⇒ unknown, starts one); and `LOOMWRIGHT_BUDGET=off`. They assert:
   - PICK picks, or parks `budget_deferred` with the pinned park message and no `picked` line;
   - a `--parallel 3` wave with a `fitCount` stub of 2 launches exactly lanes 1-2 in Queue order;
   - no-estimate items call `fit --estimate 0` and defer on `10`;
   - unknown starts exactly one item or lane, with the pinned line and session-log row;
   - exit `2` writes the ERROR line and starts one;
   - no `budget` call between `picked` and the pass's end, even when the stub flips to `10`;
   - the next-day leg (a stub clock seam past `resumeAt`, stub flipped to `0`) resumes in Queue order;
   - `budget plan` argv is captured;
   - every spawn path's launch env carries the coordinator's `LOOMWRIGHT_RUN_ID` and the right `LOOMWRIGHT_UNATTENDED`;
   - the no-unset grep passes;
   - no file in `loomwright/` outside test fixtures names `usage-ok.sh` or `USAGE_BUDGET_DIR`;
   - `pr-claim.sh` and the adapter resolve the same checkout.
   `test-orca-mirror.sh`, `scripts/check-doc-currency.sh` and `bash scripts/ci-local.sh --affected` are green.
2. **Running system — the real CLI and markers, before merge:** on this Mac, with the installed claim guard naming the loomwright-orca checkout (or `LOOMWRIGHT_ORCA_CHECKOUT`), a `/automate` run on a sandbox repo calls the live `budget.js`. Its Progress lines show `source=claim_guard` (or `source=env`) and the live `fit` verdict. With the contract's temp store (`LOOMWRIGHT_GUARD_STORE`) set over the cap, PICK parks `budget_deferred` with the pinned park message, and the real store is unchanged. In the item's supervisor phase session, `env` shows `LOOMWRIGHT_RUN_ID=<run_id>` and `LOOMWRIGHT_UNATTENDED=automate`.
3. **Running system — Orca's gate (when loomwright-orca's S3 gate honours `LOOMWRIGHT_RUN_ID` on `main`):** with the temp store set over the cap after PICK, the item's next phase launch still runs (Orca's gate allows the matching run id). If that gate has not shipped, this step is recorded as pending in the evidence file and does not hold the merge of the static and step-2 proof. Evidence goes to `docs/evidence/usage-budget-live.md`.

## Depends on
none

## Touches
loomwright/scripts/adapters/usage-budget.sh
loomwright/scripts/adapters/orca/usage-budget.sh
loomwright/scripts/adapters/orca/test-usage-budget.sh
loomwright/scripts/adapters/orca/pr-claim.sh
loomwright/scripts/adapters/orca/test-pr-claim.sh
loomwright/scripts/adapters/orca/test-orca-mirror.sh
loomwright/scripts/automate-next-step.sh
loomwright/scripts/test-automate-next-step.sh
loomwright/scripts/test-automate-next-step.d/17-usage-budget.sh
loomwright/scripts/automate-lanes.d/wave.sh
loomwright/scripts/automate-lanes.d/launch.sh
loomwright/scripts/automate-lanes.d/phase.sh
loomwright/scripts/test-automate-lanes.d/06-phase-sessions.sh
loomwright/scripts/dispatch-pr-review.sh
loomwright/scripts/test-dispatch-pr-review.sh
loomwright/scripts/dispatch-pr-postmortem.sh
loomwright/scripts/test-dispatch-pr-postmortem.sh
loomwright/skills/automate-loop/per-item-loop.md
loomwright/skills/automate-loop/lanes.md
loomwright/skills/automate-loop/resume.md
loomwright/skills/automate-loop/run-file.md
loomwright/docs/result-schemas/automate-run.md
loomwright/commands/automate.md
loomwright/docs/prompt-token-budgets.json
loomwright/docs/ARCHITECTURE_CONTRACTS.md
docs/evidence/usage-budget-live.md
changelog.d

<!-- loomwright:requirement-closeout -->
## Status: done_with_escalation
- **Completed:** 2026-12-04T14:54:28Z
- **Brief:** unknown
- **PR:** https://github.com/vikashruhilgit/loomwright/pull/1072
- **Owed:** AC27 live legs: Validation 2 over-cap PICK park against the real budget.js and the markers inside a real phase session (owner-run; commands in docs/evidence/usage-budget-live.md section 3); Validation 3 Orca gate honouring LOOMWRIGHT_RUN_ID (pending until it ships); fix-now re-drain under a flipped stub CLI not driven end to end
