# Usage budget A — `/automate` checks the budget at every start and defers what does not fit

## Status: pending

Request: 2026-11-30, from the Orca coordinator for `orca-plugin-dev` (metadata only). Contract: `vikashruhilgit/loomwright-orca` `docs/requirements/usage-budget.md` at `7f3a39a`, stories S7 (fail open), S9 (history), S10 (the `budget` query contract) and S11 (start what fits). Loomwright is the "planner" the contract names as lw-dev's side. Set: A (this story: estimate, fit and defer at the start boundaries) → B (record actual usage, plus the Launch Pad and standalone `/review-pr` checks).

**As** the owner running `/automate` loops on one Claude subscription,
**I want** `/automate` (sequential and `--parallel`) to ask the usage-budget CLI before it STARTS each item or phase, start only what fits today in queue order, and leave the rest queued with a clear reason and a next-day resume hint,
**so that** one day's unattended work cannot spend most of the weekly limit, and no work already running is ever cut off.

## Terms (from the contract; not restated beyond what the ACs need)
- **budget CLI**: `node <checkout>/cli/lib/cli/src/budget.js <command>` in loomwright-orca's stable checkout (contract S10). JSON on stdout; exit `0` fits / success, `10` does-not-fit, `20` unknown, `2` bad input; any other exit is a crash, read as unknown.
- **start boundary**: the only moments Loomwright asks — PICK of a new item, a fresh phase launch of a picked item, a `--parallel` wave launch, and the fix-now re-drain. Nothing is asked inside a running phase or session.
- **size bucket**: the contract's `S` (≤ 3 files), `M` (4-10), `L` (> 10).

## Acceptance Criteria

**Part A1 — resolving the CLI (one adapter, vendor-neutral entry point)**

- [ ] A new adapter `scripts/adapters/orca/usage-budget.sh` is the ONLY code in `loomwright/` that runs `budget.js` or `usage-ok.sh`. Core code and prompts call the vendor-neutral shim `scripts/adapters/usage-budget.sh` (an `exec` shim like `scripts/adapters/pr-claim.sh`), so no file outside `adapters/` names Orca (`test-orca-mirror.sh` leg L stays green, with the new adapter added to whatever it enumerates).
- [ ] The CLI resolves in this order, the same way `pr-claim.sh` resolves `claim-step.js`, reusing its checkout resolver rather than copying it: (1) `$LOOMWRIGHT_BUDGET_CLI` when non-empty (a path to `budget.js`; `source=env`); (2) `<checkout>/cli/lib/cli/src/budget.js`, where `<checkout>` is `$LOOMWRIGHT_ORCA_CHECKOUT`, else the path before `/hooks/claim-guard/` in the installed claim-guard hook entry (`source=claim_guard`); (3) otherwise `source=none`, meaning "not available". The relative path `cli/lib/cli/src/budget.js` lives in ONE constant (the contract says the path is not final), printed by the adapter's `seams` query. A path that is not a regular file, or no `node`, is `not available`. The checkout is read-only: never built, written, `git`'d or `npm`'d.
- [ ] Every CLI call runs under a watchdog (default 20 s, `LOOMWRIGHT_BUDGET_WATCHDOG_S`, no `timeout(1)`); a timeout is read as unknown with reason `timeout`.
- [ ] **Temporary fallback.** When the CLI is not available and `${USAGE_BUDGET_DIR:-$HOME/.local/share/usage-budget}/usage-ok.sh` is a regular file, the adapter runs it: exit `0` ⇒ fits (whole wave, no estimate), exit `1` ⇒ does-not-fit with binding `daily` and resume hint "the next local day", any other exit ⇒ unknown. Every answer it gives is marked `source=usage_ok`. When the CLI resolves, `usage-ok.sh` is never run. The fallback code stays until the temporary folder's removal (contract S8's removal plan); deleting the fallback code is a separate follow-up item filed when that removal happens, not part of this story. With the folder gone, the fallback is simply absent and the fail-open rule applies.
- [ ] **Kill switch.** `LOOMWRIGHT_BUDGET=off` in the coordinator's start environment skips every check and every fallback, with one `budget: off (LOOMWRIGHT_BUDGET=off)` Progress line per run (the contract's owner-set kill switch).
- [ ] The adapter prints one normalized line per query, e.g. `verdict=fits|does-not-fit|unknown fit_count=<n> binding=<b|null> resume_at=<iso|null> source=env|claim_guard|usage_ok|none reason=<one line>`, and always exits 0 (a fail-SAFE reader). Each caller is tested for its empty-output case, which it reads as unknown.

**Part A2 — estimates (contract S10 `budget estimate`)**

- [ ] For each Queue item about to start, the engine calls `budget estimate --kind automate-item --size <bucket> --repo <owner/repo>`. `<bucket>` comes from the item's Touches count (`automate-helpers.sh right-size --json`'s file count, mapped to the contract's `S`/`M`/`L` thresholds, never to right-size's own `small`/`ok`/`large` labels); once Launch Pad has saved a brief, its File Impact Map count replaces it for later boundaries of that item. A Touches-unknown item with no brief has no bucket, which makes the check `unknown` (fail-open rule below), never a guessed size.
- [ ] `confidence: none` (`estimatePct: null`) makes the fit answer unknown. The estimate, its `confidence` and its `samples` are written on the item's Progress line at PICK, e.g. `<ts> budget: estimate 0.8% (M, medium, 12 samples) — fits (remaining today 3.1%)`.

**Part A3 — fit and defer at the start boundaries (contract S10 `budget fit`, S11 rules 1-4)**

- [ ] **Sequential PICK.** Before PICK writes `picked` for the next item, the engine calls `budget fit --estimate <estimatePct>`. `fits` ⇒ the item is picked as today. `does-not-fit` ⇒ nothing is picked: the run parks with `pause_reason: budget_deferred`, the run lock is released, there is no `picked` line, and the park message is `budget: <binding> — <item> and <k> more queued; resumes <resumeAt in the run's local time> — run /automate --resume <run_id> then`. Queue order is kept: a later, smaller item never jumps ahead of a deferred one (contract S11 rule 2 starts the first `fitCount` in priority order).
- [ ] **`--parallel N` wave launch.** Before `lane-launch`, the coordinator estimates the wave's candidate items in Queue order and asks `budget fit --estimate <sum of the first k estimates>` for the largest prefix that fits (one call per prefix length, stopping at the first does-not-fit). It launches only that prefix (at most N lanes). The rest stay queued for the next wave or day, with the same reason line. A prefix of zero parks the coordinator run `budget_deferred`, as in the sequential case.
- [ ] **`budget plan`.** Each deferral also runs `budget plan --run <run_id> --queued <item>… --reason "budget: <binding>, resumes <resumeAt>"` (contract S11 rule 5), fail-safe: a non-zero exit writes one `budget plan failed (<exit>)` Progress line and changes nothing else.
- [ ] **Phase launch of a picked item** (fresh-phase mode: launch-pad → supervisor → drain). Before each `phase-launch`, the engine calls `budget status`. A `pause` verdict parks the item `budget_deferred` before that phase spawns (brief, branch and PR kept), and `--resume` re-checks and launches that same phase. `allow`, `warn` or `allow-stale` launches it. A phase that has started is never stopped (see Contract questions Q1).
- [ ] **Fix-now re-drain.** Before the owner-requested fix-now re-drain, the engine calls `budget fit --estimate auto --kind drain-round --size <PR's changed-file bucket>`. `does-not-fit` ⇒ the offer reads `fix-now deferred: budget (<binding>, resumes <resumeAt>)` and the findings take the existing follow-up path. The item's park is otherwise unchanged.
- [ ] **Never cut off running work.** No check runs inside a running phase, session, Supervisor worker or drain round. A test flips the stub CLI from `0` to `10` while a phase is running: the phase completes, its report is recorded, and only the next start boundary defers.
- [ ] **Next-day resume.** `--resume` of a `budget_deferred` run asks `fit` again before PICK, whatever the clock says: the reading decides, not `resumeAt`. `fits` resumes in Queue order, and `does-not-fit` re-parks with the new `resumeAt`. Nothing schedules the resume; the hint names when it is worth running (a `/loop` driver or Orca automation can run it). The Status line and `## Current` of a deferred run show the reason and resume time.

**Part A4 — the fail-open rule (contract S7 + S10 `unknown`), exactly**

- [ ] On `unknown` (exit `20`, any exit other than `0`/`10`/`2`, a timeout, empty adapter output, the CLI not available with no fallback, `confidence: none`, no size bucket), the engine follows the contract's recommended planner policy: **start at most one unit, then ask again**. Sequential: it picks the one next item. `--parallel`: it launches at most one lane in that wave. Phase launch and fix-now: they proceed. Each unknown writes one Progress line, `<ts> budget: unknown (<reason>; source=<src>) — fail-open, starting 1`, and one session-log row `{"event":"budget_check","verdict":"unknown","reason":…,"source":…}`.
- [ ] Exit `2` (bad input) is Loomwright's own bug. It is handled as unknown (fail-open, as above), and its Progress line says `budget: cli rejected input (exit 2): <first stderr line>`, so it is never silent (Contract questions Q3).
- [ ] The budget check is a fail-SAFE emitter, never a correctness gate: no budget answer ever fails a run, aborts INIT or changes `heal_decision` / `gate-eval`. Only `does-not-fit` and `pause` defer, and each deferral is a park the owner resumes.

**Part A5 — contracts and enumerations**

- [ ] `pause_reason: budget_deferred` is added to the run-file template's list, `docs/result-schemas/automate-run.md`, and every surface that restates the enum, in the same change (house rule: a restated list is updated with its authority).
- [ ] The pinned Progress lines above are documented in `docs/result-schemas/automate-run.md` and the `automate-loop` skill (`per-item-loop.md` for PICK, phase launch and fix-now; `lanes.md` for the wave launch; `resume.md` for the deferred resume).
- [ ] **Docs.** The adapter's header is the authority for its env vars (`LOOMWRIGHT_BUDGET_CLI`, `LOOMWRIGHT_ORCA_CHECKOUT` reused, `LOOMWRIGHT_BUDGET_WATCHDOG_S`, `LOOMWRIGHT_BUDGET`, `USAGE_BUDGET_DIR`), and `commands/automate.md` points to it. `docs/HOOKS.md` gets no row, because no hook is added. Phase and lane launchers pass `LOOMWRIGHT_BUDGET_CLI`, `LOOMWRIGHT_BUDGET` and `USAGE_BUDGET_DIR` through to launched sessions when the coordinator has them (as they already do for the Orca claim settings), and never pass a derived path.

## Non-goals
- Building the `budget` CLI, the probe, the cache or the Orca-side hooks (loomwright-orca's S1-S10).
- Setting `LOOMWRIGHT_UNATTENDED` on Loomwright launches (contract S3 names it as lw-dev's side; a separate item, see Contract questions Q2).
- Recording actual usage, the Launch Pad check and the standalone `/review-pr` check (story B).
- Scheduling the next-day resume automatically.
- Re-ordering the Queue to fit more items (smaller-first packing).

## Owner decisions
- 2026-11-30 (coordinator, relaying `orca-plugin-dev`): checks only at start boundaries (PICK, phase launch, fix-now re-drain, standalone `/review-pr` launch); running items and phases are never cut off; `unknown` or no CLI follows the contract's fail-open rule exactly and is logged; the pause reason is `budget_deferred` with a next-day resume hint; keep `usage-ok.sh` (exit 0/1) as a temporary fallback signal; resolve the CLI like `pr-claim.sh` resolves `claim-step.js` (env override, then the installed claim guard's checkout, then not available).
- 2026-11-30 (coordinator): the dependency on the not-yet-shipped CLI is accepted. The requirement is written now, and the live V-step waits for the CLI (Validation below). This stands in for the Assumption Check's "Proceed anyway" on the prerequisite flag.

## Priority: MVP
**Rationale:** the contract's planner rule (S11) only shapes the day once a planner follows it; `/automate` is the largest unattended spender.

## Assumptions
- The contract's JSON shapes (`fit`, `estimate`, `status`, all `v:1`) and exit codes are final as written at `7f3a39a`, and `docs/BUDGET.md` will pin them. The stub in the tests is written from that text.
- `budget status`'s JSON carries S1's `verdict` (`allow|pause|warn|allow-stale`). Its exit code is not relied on (Q4).
- The coordinator session of `/automate` counts as unattended for the contract's hooks. If Orca's `PreToolUse` gate later refuses `phase-launch`'s `claude -p` over the cap, the engine sees a failed launch, not a budget answer (Q1).

## Dependencies
- Depends on: the loomwright-orca `budget` CLI (contract S10, S11's `budget plan`) shipping on loomwright-orca `main`. Until then only the stub and the `usage-ok.sh` fallback can be exercised.
- Blocks: story B (it reuses this story's adapter).

## Risks
- The contract's estimates start with no history (`confidence: none` ⇒ unknown ⇒ fail-open), so for the first days the budget does not throttle `/automate` at all beyond the fallback. Expected, and visible in the Progress lines.
- Phase-launch deferral could be read as cutting off an item. It only stops a new phase from starting, with the brief and PR kept, but it differs from contract D4 (Q1). If orca-plugin-dev answers "running step", that AC is reduced to fix-now only.
- A second copy of the checkout resolver would drift. The AC requires reuse.

## Contract questions for orca-plugin-dev
- **Q1:** Contract D4 calls a heal round inside a running run a running step. Is a fresh phase launch of an already-picked `/automate` item (Launch Pad done → Supervisor session, Supervisor done → drain session) new work or a running step? Will Orca's `PreToolUse` gate refuse `phase-launch`'s `claude -p` spawn from an unattended coordinator over the cap? If so, that contradicts "never cut off a running item".
- **Q2:** The `LOOMWRIGHT_UNATTENDED=<kind>` marker on Loomwright launches (S3) is not in this request. Should it be its own Loomwright item?
- **Q3:** Exit `2` from Loomwright's call: should the planner fail open (this draft) or stop?
- **Q4:** Does `budget status` exit `10` on `pause`, and does it decide as unattended `new-work`? Or should a planner use `fit --estimate 0` for "is the budget paused"? Is `--estimate 0` valid input?
- **Q5:** What is the final CLI path, and will it be `cli/lib/cli/src/budget.js` beside `claim-step.js`?

## Validation (must pass before merge)
1. **Static — adapter and engine with a stub CLI:** a new `scripts/adapters/orca/test-usage-budget.sh` and a new `scripts/test-automate-next-step.d/17-usage-budget.sh` (plus a `test-automate-lanes.d` leg) pass. They use a stub `budget.js` named by `LOOMWRIGHT_BUDGET_CLI` that prints the contract's pinned `v:1` JSON and exits `0` / `10` / `20` / `2` / `7` (crash) / hangs (watchdog), plus legs for no CLI with a `usage-ok.sh` stub exiting `0` and `1`, no CLI and no fallback, a settings fixture whose claim-guard entry yields the checkout (`source=claim_guard`), and `LOOMWRIGHT_BUDGET=off`. They assert: the sequential PICK picks or parks `budget_deferred` with the pinned park message, and no `picked` line on defer; a `--parallel 3` wave with a `fitCount` stub of 2 launches exactly lanes 1-2 in Queue order; unknown starts exactly one item or lane, with the pinned Progress line and session-log row; the mid-phase flip leg (a running phase is not stopped); phase-launch `pause` parks before the spawn; fix-now `does-not-fit` withholds the re-drain; the next-day leg (a stub clock seam past `resumeAt`, stub flipped to `0`) resumes in Queue order; `budget plan` argv is captured. `test-orca-mirror.sh`, `scripts/check-doc-currency.sh` and `bash scripts/ci-local.sh --affected` are green.
2. **Running system — temporary fallback, before merge:** on this Mac with no CLI resolvable, a `/automate` run on a sandbox repo reads the real `~/.local/share/usage-budget/usage-ok.sh`. Its Progress line names `source=usage_ok` and the verdict. With `USAGE_BUDGET_DIR` pointed at a copy whose state is over the cap, it parks `budget_deferred` before PICK. The real folder's sha256s are unchanged.
3. **Running system — the real CLI (runs when loomwright-orca ships `budget.js` on `main`):** with `LOOMWRIGHT_BUDGET_CLI` unset and the installed claim guard naming the checkout, a `/automate` run's Progress lines show `source=claim_guard` and the live `fit` answer. With the contract's temp store set over the cap, PICK defers. Until the CLI exists, this step cannot run: the item is not picked by `/automate` before then. If it is built early, its PR stays open (`awaiting_merge`) until this step passes. Evidence goes to `docs/evidence/usage-budget-live.md`.

## Depends on
none

## Touches
loomwright/scripts/adapters/usage-budget.sh
loomwright/scripts/adapters/orca/usage-budget.sh
loomwright/scripts/adapters/orca/test-usage-budget.sh
loomwright/scripts/adapters/orca/pr-claim.sh
loomwright/scripts/adapters/orca/test-orca-mirror.sh
loomwright/scripts/automate-next-step.sh
loomwright/scripts/test-automate-next-step.sh
loomwright/scripts/test-automate-next-step.d/17-usage-budget.sh
loomwright/scripts/automate-lanes.d/wave.sh
loomwright/scripts/automate-lanes.d/launch.sh
loomwright/scripts/automate-lanes.d/phase.sh
loomwright/scripts/test-automate-lanes.d/06-phase-sessions.sh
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
