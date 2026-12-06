# Supervisor Job: Usage budget B — record what each finished top-level unit used, and check the budget before a standalone Launch Pad and `/review-pr`

## Environment
- **Project:** ~/Documents/work/AI/ai-agent-manager
- **CLAUDE.md:** ✓ Found (fresh)
- **Git:** dirty (2 untracked dirs: `reports/`, `research_notes/` — not touched), branch: main
- **GitHub CLI:** ✓ Authenticated
- **Blockers:** 0 | **Warnings:** 1 (untracked scratch dirs in the primary checkout)
- **Source requirement:** .supervisor/requirements/usage-budget/2026-11-30-214716-budget-b-record-launch-pad-review-pr.md
- **Base commit:** 0465b26a19b5083a2fd30c8855e0700da3add967

## Feasibility

| # | Check | Verdict | Detail |
|---|-------|---------|--------|
| 1 | Tech Stack Compatibility | GO | bash 3.2 + jq scripts and markdown prompts, the same stack story A used (`automate-budget.sh`, `adapters/usage-budget.sh`). |
| 2 | Dependency Availability | GO | Story A (#1072) and #1105 (the `configured` probe, `LOOMWRIGHT_BUDGET_ADAPTER`) are on `origin/main` (`git log origin/main`: `8dc8bac Merge pull request #1105`, `d80f013 Merge pull request #1072`). The source's `budget record` ships: the source checkout's `docs/BUDGET.md` §"`budget record --kind <k> --ok true\|false [--repo o/r] [--run <id>] [--session <id>]... [--files <n>] [--phases <n>] [--started <iso>] [--ended <iso>]`" at `d5ce666`. No new dependency. |
| 3 | Architecture Fit | GO | Every call goes through the vendor-neutral shim; the policy stays in the policy module (`automate-budget.sh`), call sites stay thin. |
| 4 | Scope vs Supervisor Capability | CAUTION | ~25 files across the driver, the dispatcher, the drain driver, two prompts and the result schema: over one worker's context, so a `context-bound` split (4 subtasks). |
| 5 | Hard Blockers | CAUTION | Needs files outside the requirement's `## Touches` (the policy module, the drain driver and its test, the gate catalog and its mirror, a new test part and its registration) — recorded in `## Scope widening` at Phase 6. The live Validation step 2 may need the owner to run it (the source's settings guard). |

**Overall Verdict:** CAUTION

## Task
**Goal:** Loomwright records one `budget record` line per finished top-level unit (`automate-item`, `launch-pad`, `drain-round`) through the vendor-neutral shim, and checks the budget once before a standalone `/launch-pad`, a standalone `/review-pr` and a detached drain dispatched outside `/automate`.

**Problem Statement:**
The owner needs estimates that come from this machine's own history, and units Loomwright starts outside `/automate` to follow the same budget, because today nothing is ever recorded: `budget estimate` stays at `confidence: none` (this very run's PICK line reads `budget: unknown (no estimate: confidence none, …) — fail-open, starting 1`) and every planner check falls back to the one-unit rule. Success looks like: after one `/automate` item and one standalone `/review-pr`, `budget estimate --kind automate-item` and `--kind drain-round` each count one more sample on the live store; with no budget source configured, every path is byte-for-byte today's.

## Design decisions
- decision: where the shared `record` / standalone `check` logic lives (T4 — one mechanism shared by four call sites: the `/automate` driver, Launch Pad Phase 7, the drain driver and the dispatcher)
  chosen: extend `loomwright/scripts/automate-budget.sh` (the usage-budget policy module, 289 lines) with two subcommands, `record` and `check`, beside `fit`
  rejected: a new module `scripts/budget-unit.sh` — test cost `partial` (a new harness and stub, where part 17's stub CLI harness already drives this module) and it would re-copy `size_of` / `repo_of` / `ask` (a second copy of each)
  rejected: inline logic at each call site — reversibility `no` (four copies of the verdict→line rules to keep in step) and test cost `partial` (every caller's suite repeats the matrix)
  evidence: `grep -n "^size_of\|^repo_of\|^ask()" loomwright/scripts/automate-budget.sh` → `size_of() {`, `repo_of() {`, `ask() { # <command> [flags…] — sets A_VERDICT …`; its header already names itself "the usage-budget policy"; `wc -l` = 289, so two subcommands stay under the 500-line §"Module layout" threshold
  revisit when: `automate-budget.sh` reaches 500 lines, or a second budget consumer outside `scripts/` needs the policy (then split `record`/`check` into their own module)
  status: confirmed

## Acceptance Criteria

**Part B1 — record actuals**
- [ ] AC1 — Given a finished top-level unit and a configured budget source, when it ends, then exactly one `scripts/adapters/usage-budget.sh record --kind <k> --repo <o/r> --run <id> --session <id> [--session <id>…] --files <n> --phases <n> --ok true|false` call is made (`--repo` / `--files` / `--phases` / `--run` omitted when unknown or not applicable, `--ok` always present), through `automate-budget.sh record`, and `--session` carries only top-level session ids (never an `agent-*` subagent transcript id; the subcommand refuses one, exit 2 usage).
- [ ] AC2 — `automate-item`: given an `/automate` item pass, when it ends at closeout (SYNC after a merge, `--merge-parked` close-out, RECONCILE finding the PR merged) or at a terminal park (`awaiting_merge`, `escalated`, `ready_for_release`), then the driver records it once with every distinct top-level session id of the pass's `session_id <sid> (<item>) phase=<launch-pad|supervisor|drain|driver>` `## Progress` lines (after its last `picked` line), the PR's changed-file count (`gh pr view <pr> --json changedFiles`; omitted when unreadable) and the count of phases completed (launch-pad, supervisor, drain — each counted once it reported a result in the pass). `--ok` by end: a merged closeout (SYNC, `--merge-parked`, RECONCILE-merged), an `awaiting_merge` park (the owned drain READY) and a `ready_for_release` park ⇒ `--ok true`; an `escalated` park (any cause, `validation_unrun` included) ⇒ `--ok false`. Part 19 has one leg per value.
- [ ] AC3 — `launch-pad`: given a standalone `/launch-pad` (no `LOOMWRIGHT_RUN_ID` in the environment), when Phase 7 runs `launch-pad-phase.sh 7 <status> …`, then one `launch-pad` record is made with `$CLAUDE_CODE_SESSION_ID`, `--files` = the brief's File Impact Map count when Launch Pad passes one (omitted when there is none), `--ok true` only when the status is `saved`; with `LOOMWRIGHT_RUN_ID` set (a Launch Pad phase inside `/automate`), or a Phase 7 verdict carrying `budget_deferred`, nothing is recorded. The marker line and the script's exit code are unchanged in every case.
- [ ] AC4 — `drain-round`: given a standalone `/review-pr --until-mergeable` or a detached drain (no `LOOMWRIGHT_RUN_ID`), when each round ends (`review-heal-next-step.sh` closes a round, or ends the run with a round open), then one `drain-round` record is made with the session's top-level id, the PR's changed-file count, `--started` / `--ended` = the round's own span (so a multi-round session is never attributed whole to each round), and `--ok false` for a round that ends the run `ESCALATED`; the default diff-only loop records one per iteration through the `review-heal` skill's Step 2 Bash call. With `LOOMWRIGHT_RUN_ID` set (the owned drain inside `/automate`), nothing is recorded.
- [ ] AC5 — Never recorded: `worker` (refused by `record`'s closed kind list), any subagent as its own unit, and a unit that never started (`budget_deferred` before PICK / before discovery / before the first round).
- [ ] AC6 — Exactly once: one `automate-item` record per item pass, keyed by run id + item + the pass's `picked` timestamp; a park followed by a later closeout of the same pass does not record again. Part 19 asserts the count is 1 after park → closeout.
- [ ] AC7 — Fail-safe: `configured=no` ⇒ no `record` call and no line. Kill switch `LOOMWRIGHT_BUDGET=off` ⇒ no call, no line. A configured source whose `record` answers unknown with no CLI exit (no runnable CLI, timeout) ⇒ one `budget record skipped (<reason>)` `## Progress` line per run; exit `2` ⇒ one `budget record ERROR (exit 2): <first stderr line>` line (Progress line in a run, stdout line for a standalone unit) plus the same on stderr; any other non-zero exit ⇒ one `budget record failed (<exit>): <first stderr line>` line. None changes the run's result, exit code, status or park; recording runs only after the unit's own result is written.
- [ ] AC8 — Loomwright never writes the history file; only `record` through the adapter does.
- [ ] AC9 — Through the shim only: `record`, and the B2/B3 `fit` calls, run as `scripts/adapters/usage-budget.sh <command> …`; no core file, prompt or test outside `adapters/` names a vendor, a vendor path or the CLI's file name (`test-adapter-core-cleanliness.sh` leg L green). The shim's header lists `record` in the adapter line contract: its fields and the verdict an adapter answers (`recorded` for exit 0, `error` for exit 2, `unknown` for anything else, with `exit=`).

**Part B2 — standalone Launch Pad**
- [ ] AC10 — No source, no check: `automate-budget.sh check` asks the shim's `configured` probe first; `configured=no` ⇒ `decision=start`, no `fit` call, no question, no line. `LOOMWRIGHT_RUN_ID` set ⇒ `decision=start` with no call (a running step, Q1).
- [ ] AC11 — Given a standalone `/launch-pad`, when it is about to start Phase 2 DISCOVER, then it runs `automate-budget.sh check --kind launch-pad [--requirement <path>]`, which calls `fit --estimate auto --kind launch-pad --size <S|M|L>` with the bucket from the requirement's Touches count, or `fit --estimate 0` when there is no requirement file or no count.
- [ ] AC12 — `does-not-fit`: an attended run (no `LOOMWRIGHT_UNATTENDED`, no `--cant-ask`) gets `decision=ask` and Launch Pad asks once with `header: "BUDGET"`, "Over today's budget (<reason>). Start anyway / Stop" (options `Start anyway` · `Stop`); `Start anyway` proceeds and is logged as one line; `Stop` ends with `status: aborted`, summary leading `budget_deferred`. A run that cannot ask (`--non-interactive`, a subagent, or `LOOMWRIGHT_UNATTENDED` set) gets `decision=defer` and stops before discovery with `status: aborted`, summary leading `budget_deferred: … resume after <resumeAt>`, saving nothing. `BUDGET` is a `human-only` row in `lane-policy.sh catalog` and `docs/LANE_GATES.md`; the can't-ask branch is a row in `docs/ARCHITECTURE_CONTRACTS.md` §"Question-gate inventory".
- [ ] AC13 — `unknown` (and exit `2`, with the ERROR line on stdout and stderr) ⇒ `decision=start` with the pinned `budget: unknown (<reason>; source=<src>) — fail-open, starting 1` line.

**Part B3 — standalone `/review-pr`**
- [ ] AC14 — Before a standalone `/review-pr` starts its first round, `commands/review-pr.md` runs `automate-budget.sh check --kind drain-round --pr <url>` (`fit --estimate auto --kind drain-round --size <PR changed-file bucket>`, `--estimate 0` when the count is unreadable); before `dispatch-pr-review.sh` takes its lock, it runs the same check with `--cant-ask` unless `LOOMWRIGHT_RUN_ID` is in its environment (then no `fit` call). Later rounds are never checked.
- [ ] AC15 — `does-not-fit`: an attended `/review-pr` asks `BUDGET` as in AC12; a run that cannot ask, or a detached dispatch, does not start and ends with `REVIEW_HEAL_RESULT` `decision: budget_deferred`, the PR untouched, the resume hint naming `/review-pr <url>` after `resumeAt`. The dispatcher writes the deferral to its own directory, `.supervisor/review-dispatch-deferred/<pr_hash>` (`pr_url=<url>`, `resume_at=`, `binding=`, `ts=` lines), never inside `.supervisor/review-dispatch/`, and NEVER the started marker `<pr_hash>`; it spawns nothing and exits 0 — so a later dispatch is not blocked by existing-marker-wins, and the whole-directory readers of `.supervisor/review-dispatch/` (`commands/supervisor.md`'s `awk … .supervisor/review-dispatch/*` until_mergeable_dispatched check, the same check in `skills/self-heal-advisory/completion-tail.md`, `scripts/build-insights.sh`'s missing-drain reconciliation) cannot take the PR as dispatched or drained.
- [ ] AC16 — `budget_deferred` is added to the `REVIEW_HEAL_RESULT` `decision` enum (both schema versions) in `docs/result-schemas/review-heal-result.md`, `docs/RESULT_SCHEMAS.md`, `skills/review-heal/SKILL.md` (its result-block enum line `# enum — exactly these two values` and a new sentence after the pinned `**Decision enum is exactly \`PASS | ESCALATED\`**` line), `commands/review-pr.md` and `agents/review-pr.md` (its result-block enum line and the "exactly `PASS | ESCALATED`" sentence) in the same change, each saying it is neither `READY` nor `ESCALATED`: a drain that never ran (CLAUDE.md "Two review lenses" — an absent review is not clean).
- [ ] AC17 — Docs: `commands/launch-pad.md` and `commands/review-pr.md` name the check, the attended/unattended split, the running-step exemption under `LOOMWRIGHT_RUN_ID`, and point at the adapter header for the env vars (in `commands/review-pr.md` beside the claim env vars). `docs/HOOKS.md` is not changed (no hook is added).

**Validation**
- [ ] AC18 — Static (stub CLI, built from `usage-budget.sh seams`, argv logged): the new legs in `scripts/adapters/orca/test-usage-budget.sh`, `scripts/test-automate-next-step.d/19-budget-record.sh`, `scripts/test-launch-pad-phase.sh`, `scripts/test-review-heal-next-step.sh` and `scripts/test-dispatch-pr-review.sh` assert every bullet of the requirement's Validation step 1 (one record per unit with its flags; one `automate-item` per pass and no `launch-pad`/`drain-round` inside it; no `worker`; `--ok false` on failure/escalation; `configured=no` ⇒ no `record`, no `fit`, no question, no budget line on all four paths; no runnable CLI ⇒ the skipped line; leg L green; record exit 2 ⇒ ERROR line, exit 7 ⇒ failed line, result and exit unchanged; check exit 10 attended ⇒ `decision=ask`, can't-ask ⇒ `decision=defer` before any write; detached dispatch exit 10 ⇒ no drain, the `.supervisor/review-dispatch-deferred/<pr_hash>` file and nothing new under `.supervisor/review-dispatch/` (so `commands/supervisor.md`'s awk check over `.supervisor/review-dispatch/*` finds no match for the PR); with `LOOMWRIGHT_RUN_ID` ⇒ no `fit`; exit 20 ⇒ start with the unknown line; a successful record (adapter `verdict=recorded`) ⇒ `outcome=recorded` and no skipped line; the enum mirror check: a leg in `test-review-heal-next-step.sh` greps every surface listed under `## Closed enumerations touched` → `budget_deferred` for the value). `bash scripts/check-gate-headers.sh`, `scripts/check-doc-currency.sh`, `scripts/check-token-budget.sh` and `bash scripts/ci-local.sh --affected` are green.
- [ ] AC19 — Running system: a committed evidence file `docs/evidence/usage-budget-live.md` gains a "Story B" section holding the exact commands for the live step (one `/automate` item and one standalone `/review-pr` on a sandbox repo, then `budget estimate --kind automate-item` / `--kind drain-round` showing one more sample, the history lines naming the item's top-level sessions) and, when the agent session could not run them against the owner's store, the line saying the step is the owner's; the PR body links to it.

## Scope widening
- loomwright/agents/review-pr.md
- loomwright/docs/LANE_GATES.md
- loomwright/scripts/automate-budget.sh
- loomwright/scripts/lane-policy.sh
- loomwright/scripts/review-heal-next-step.sh
- loomwright/scripts/test-automate-next-step.d/19-budget-record.sh
- loomwright/scripts/test-automate-next-step.sh
- loomwright/scripts/test-review-heal-next-step.sh
- accepted: LP-SCOPE 2026-12-05

## Executable Acceptance
- corpus-task: doc-currency-green
- corpus-task: version-consistent

## House Rules
> Advisory house rules — subordinate to CLAUDE.md (on conflict, CLAUDE.md wins)
- A count or version claim lives in exactly ONE authoritative machine-readable place (plugin.json, hooks.json, or the agents/commands/skills directories themselves). Every other surface either derives it at read time or omits the number entirely — prose says 'see hooks.json', never restating a literal count (a literal here would itself become a live claim needing maintenance, which is the trap this rule names). A sync-checking CI gate is the LAST resort, kept only where a consumer genuinely needs a second static copy.
  - id: process-a-count-or-version-claim-lives-in-exactly-one-authoritative-machine-readable-place-plugin-json-hooks-json-or-the-agents-commands-skills-directories-themselves-every-other-surface-either-derives-it-at-read-time-or-omits-the-number-entirely-prose-says-see-hooks-json-never-restating-a-literal-count-a-literal-here-would-itself-become-a-live-claim-needing-maintenance-which-is-the-trap-this-rule-names-a-sync-checking-ci-gate-is-the-last-resort-kept-only-where-a-consumer-genuinely-needs-a-second-static-copy
  - enforcement: advisory
  - category: process
  - check (data only, NOT executed by this reader): (none)
- When one surface restates a list, table or enumeration owned by another, the restating copy is updated in the SAME change as its authority, or it is replaced by a pointer to that authority — a second copy that drifts silently is the defect, not the drift.
  - id: process-when-one-surface-restates-a-list-table-or-enumeration-owned-by-another-the-restating-copy-is-updated-in-the-same-change-as-its-authority-or-it-is-replaced-by-a-pointer-to-that-authority-a-second-copy-that-drifts-silently-is-the-defect-not-the-drift
  - enforcement: advisory
  - category: process
  - check (data only, NOT executed by this reader): (none)

## File Impact Map

| Group | Files to Modify (lines at base) | Files to Create | Confidence |
|-------|----------------|-----------------|------------|
| budget core (subtask 1) | `loomwright/scripts/adapters/usage-budget.sh` (27), `loomwright/scripts/adapters/orca/usage-budget.sh` (175), `loomwright/scripts/adapters/orca/test-usage-budget.sh` (394), `loomwright/scripts/automate-budget.sh` (289 — home of `record` + `check`, see Design decisions), `loomwright/scripts/test-automate-next-step.sh` (3029 — 3 registration lines only: `TNS_PARTS`, `TNS_GROUPS` group 4, one `pg_want` source line — appended, the runner is the parts' single registry), `loomwright/scripts/lane-policy.sh` (477 — one `_lp_row BUDGET` line beside `LP-CLARIFY`), `loomwright/docs/LANE_GATES.md` (104) | `loomwright/scripts/test-automate-next-step.d/19-budget-record.sh` (new part: 17-usage-budget.sh is 357 lines and these legs would carry it past 500), `changelog.d/usage-budget-b-record-standalone-checks.md` | HIGH |
| automate-item record (subtask 2) | `loomwright/scripts/automate-next-step.sh` (4549 — one thin `ns_budget_record` step helper called from `ns_park`, `ns_sync`, `ns_merge_closeout`, `ns_reconcile_merged`; appended because the step functions are the single authority for where a pass ends, the policy stays in `automate-budget.sh`) | — (legs appended to subtask 1's part 19) | HIGH |
| standalone Launch Pad (subtask 3) | `loomwright/scripts/launch-pad-phase.sh` (100), `loomwright/scripts/test-launch-pad-phase.sh` (147), `loomwright/agents/launch-pad.md` (372), `loomwright/commands/launch-pad.md` (258), `loomwright/docs/ARCHITECTURE_CONTRACTS.md` (1058 — one Question-gate inventory row + token-budget mirror rows; the single home of both tables), `loomwright/docs/prompt-token-budgets.json` | — | HIGH |
| standalone /review-pr + dispatch (subtask 4) | `loomwright/scripts/dispatch-pr-review.sh` (1098 — one pinned step ①b; the pinned order is the single authority for pre-dispatch gating), `loomwright/scripts/test-dispatch-pr-review.sh` (2050 — appended: its DRY_RUN harness is the only seam that drives the dispatcher), `loomwright/scripts/review-heal-next-step.sh` (1418 — record at `rh_close_round` / `rh_result`; the round boundary lives only here), `loomwright/scripts/test-review-heal-next-step.sh` (1918 — appended, the driver's one suite), `loomwright/commands/review-pr.md` (74), `loomwright/skills/review-heal/SKILL.md` (599 — the loop and result authority), `loomwright/agents/review-pr.md` (restates the result enum), `loomwright/docs/RESULT_SCHEMAS.md` (132), `loomwright/docs/result-schemas/review-heal-result.md` (135), `loomwright/docs/ARCHITECTURE_CONTRACTS.md` (1058), `loomwright/docs/prompt-token-budgets.json`, `docs/evidence/usage-budget-live.md` (474 — the item's named evidence file) | — | MEDIUM |

> **Validator-owned surfaces:** `check-gate-headers.sh` (G2–G5 over `agents/`, `commands/`, `skills/` and the catalog), `check-token-budget.sh` (every grown prompt), `check-doc-currency.sh`, `test-adapter-core-cleanliness.sh` leg L (no vendor string outside `adapters/`), `test-review-heal-next-step.sh`'s `RH-*` pin table (pins `skills/review-heal/SKILL.md` text verbatim). Files those scan may need updates beyond the map; `docs/loop-inventory/review-heal.md` is checked by the worker of subtask 4 and joins its lane only if its pins require.

**Total estimated files:** 24 modify + 2 create

## Touched-file invariants

> Grounded at base `0465b26a19b5083a2fd30c8855e0700da3add967`. Every worker re-checks the entries for the files in its lanes before hand-back.

- **`loomwright/scripts/adapters/usage-budget.sh`** — keep: the exec passthrough `exec bash "$here/$name/usage-budget.sh" "$@"` (nothing added or rewritten) and the no-adapter answer `verdict=unknown fit_count=null`; a `record` question to a missing adapter answers that same unknown line; mirror: the adapter header's line contract.
- **`loomwright/scripts/adapters/orca/usage-budget.sh`** — keep: `exactly ONE stdout line and exit 0 on EVERY path`, `decided by the CLI's EXIT CODE, never by its JSON`, the watchdog `exit=124 reason=timeout` line and `reason=` last on the line; reuse: `emit` and `run_watched`; the `record` arm only changes the verdict word for exit 0 (`recorded`), exit 2 stays `error`, every other path stays `unknown`; pinned by: `test-usage-budget.sh`.
- **`loomwright/scripts/automate-budget.sh`** — keep: `A caller that reads no \`start=\` line treats the boundary as unknown`, `set -f   # no globbing`, exit 0 on every path but usage (exit 2); `fit`'s output byte-identical (`[ "${1:-}" = fit ] || ab_usage` becomes a subcommand dispatch, `fit` unchanged); reuse: `ask()` (its closed verdict `case "$A_VERDICT" in fits|does-not-fit|unknown|error)` gains `recorded`, else every successful record reads `unknown`), `size_of()`, `repo_of()`, `error_line()`; the two new subcommands are functions `ab_record()` and `ab_check()`; mirror: the shim's `configured=` probe rule — a reply with no `configured=` line asks as before.
- **`loomwright/scripts/automate-next-step.sh`** — keep: `ns_once` idempotency (a retried step never records twice), the park's write order (`ns_progress "$line" || return 1` before notify) and `ns_claim_finish "$gl"   # after the park writes, before the run-lock release`; the record never changes `NS_RC`, the emitted JSON or the park; reuse: `ns_pass_key()`, `ns_progress`, `ns_gh`, `ns_last_picked`; mirror: the pinned `session_id <sid> (<item>) phase=` lines it reads; pinned by: `test-automate-next-step.sh` goldens (the shared setup turns the budget off, so goldens stay byte-identical — `golden_budget_line`).
- **`loomwright/scripts/launch-pad-phase.sh`** — keep: the closed phase table `PHASES='1|VALIDATE` (no new phase id), the exit-2 refusal on a bad call, stdout = exactly the marker line (record output goes to stderr), the verdict limit (`the limit is 160`); pinned by: `test-launch-pad-phase.sh`.
- **`loomwright/scripts/dispatch-pr-review.sh`** — keep: `INVARIANT: ALWAYS exits 0`, `PINNED fail-safe order (do NOT reorder)` (the check is a new step after ① existing-marker-wins and before ② launchable, documented in that list), `marker present <=> a dispatch genuinely started` (a deferral never writes `$MARKER`), the spawn marker `env LOOMWRIGHT_UNATTENDED=worker`; mirror: every whole-directory reader of `.supervisor/review-dispatch/` — `commands/supervisor.md` (`$0 == url || $2 == url`), `skills/self-heal-advisory/completion-tail.md` (the same awk), `scripts/build-insights.sh` (`dispatch_dir=".supervisor/review-dispatch"`) — which is why the deferral lives in `.supervisor/review-dispatch-deferred/`, not beside `.died`; fired by: `loomwright/scripts/hook-dispatch-on-pr-create.sh` (`bash "$DISPATCHER" --pr-url "$PR_URL" || true`, run in the foreground of the `PostToolUse[Bash]` `gh pr create` hook) and Supervisor step 5.5 — the hook's `|| true` contract and `test-hook-dispatch-on-pr-create.sh` stay green, and the new step adds no wait when `configured=no`, the kill switch is set or `LOOMWRIGHT_RUN_ID` is set (no `fit`, no `gh pr view`); the runner's allowlist (`build_allowed_tools`) is unchanged — the drain's records run inside `review-heal-next-step.sh`, already allowlisted; pinned by: `test-dispatch-pr-review.sh`.
- **`loomwright/scripts/review-heal-next-step.sh`** — keep: one JSON instruction per call (`prints exactly` / `ONE JSON instruction for the model per call`), `rh_close_round() { [ "$(st round_open)" = true ] || return 0; rh_bump || return 1; st_del round_open; }` semantics, `rh_once` for side effects; the record never changes an instruction or the result block; pinned by: `test-review-heal-next-step.sh`.
- **`loomwright/scripts/lane-policy.sh`** — keep: `_lp_row LP-CLARIFY   human-only '(free text)'` row shape; mirror: `docs/LANE_GATES.md` catalog table (same change); pinned by: `check-gate-headers.sh` G2–G5, `test-lane-policy.sh`.
- **Test scripts** — `loomwright/scripts/test-automate-next-step.sh`: keep the registry trio in step — `TNS_PARTS="…"`, `TNS_GROUPS="…4=…"` and one `pg_want 19-budget-record … && . "$TNS_D/19-budget-record.sh"` line, or its guard `a TNS_PARTS entry has no source line` fails; the shared setup's budget-off rule (`golden_budget_line`) keeps goldens byte-identical, so part 19 turns the switch back on only for its own calls, as part 17 does. `loomwright/scripts/adapters/orca/test-usage-budget.sh`, `test-launch-pad-phase.sh`, `test-dispatch-pr-review.sh`, `test-review-heal-next-step.sh`: build the stub budget CLI from `usage-budget.sh seams` only (`The needles are built, so this file never contains them.` — no vendor string in a test outside `adapters/` beyond what the adapter's own test already uses), keep each suite's exit contract (`Exit 0 = all pass, 1 = any failure.`), drive the dispatcher through its DRY_RUN path (`DRY_RUN_DISPATCH:`), and never edit an existing `RH-*` pin row (`RH-013	skills/review-heal/SKILL.md	**Decision enum is exactly \`PASS | ESCALATED\`**`).
- **`loomwright/skills/review-heal/SKILL.md`** — keep verbatim: `**Decision enum is exactly \`PASS | ESCALATED\`**` (pinned as `RH-013` in `test-review-heal-next-step.sh`) — `budget_deferred` goes in a new sentence after it, never by editing that line.

## Closed enumerations touched

> Sibling grep at base `0465b26`: `grep -rnF 'PASS, ESCALATED, READY' --exclude=CHANGELOG.md loomwright` → 1 hit; `grep -rnF 'PASS|ESCALATED|READY' --exclude=CHANGELOG.md loomwright` → 2 hits; `grep -rnF 'PASS | ESCALATED' --exclude=CHANGELOG.md loomwright` → 6 hits.

- **`budget_deferred`** (sibling: `READY`) — `REVIEW_HEAL_RESULT.decision`, must be named in:
  - `loomwright/docs/result-schemas/review-heal-result.md` — `decision: enum [PASS, ESCALATED, READY]` and the v1 `decision: enum [PASS, ESCALATED]` — extend both.
  - `loomwright/skills/review-heal/SKILL.md` — the result block's `- decision: PASS | ESCALATED        # enum — exactly these two values` — extend; and the section after `**Decision enum is exactly \`PASS | ESCALATED\`**` — extend (new sentence; the pinned line itself unchanged).
  - `loomwright/commands/review-pr.md` — `decision: PASS | ESCALATED        # enum` — extend.
  - `loomwright/agents/review-pr.md` — `- decision: PASS | ESCALATED        # PASS|ESCALATED (default loop)` and `In the default loop \`decision\` is **exactly \`PASS | ESCALATED\`**` — extend both (the runner prompt restates the enum; the house rule wants the copy updated in the same change).
  - `loomwright/docs/RESULT_SCHEMAS.md` — `## REVIEW_HEAL_RESULT` entry — extend.
  - `loomwright/scripts/dispatch-pr-postmortem.sh` — `--decision PASS|ESCALATED|READY` — no change: a deferred drain dispatches no postmortem.
  - `loomwright/scripts/automate-next-step.sh` — `drain_result) case "$2" in READY|ESCALATED)` — no change: an owned drain is a running step and never defers; an unexpected value stays refused (fail closed).
  - `loomwright/docs/loop-inventory/review-heal.md`, `loomwright/docs/result-schemas/schema-versioning.md`, `loomwright/skills/autonomous-loop/multi-iteration.md` — history / example lines — no change (not closed lists).
- **`BUDGET`** (sibling: `LP-CLARIFY`) — gate catalog: `loomwright/scripts/lane-policy.sh` `_lp_row` list and `loomwright/docs/LANE_GATES.md` table — extend both.
- **`recorded`** (sibling: `does-not-fit`) — the adapter line's `verdict` values: `loomwright/scripts/adapters/orca/usage-budget.sh` header `verdict` field doc and its exit-code `case` — extend; `loomwright/scripts/adapters/usage-budget.sh` header — extend; `loomwright/scripts/automate-budget.sh` `ask()`'s `case "$A_VERDICT" in fits|does-not-fit|unknown|error)` — extend (add `recorded`); `fit`'s own branch on the verdict — no change (`fit` never sees `recorded`).
- **`automate-item | launch-pad | drain-round`** — the new closed kind list of `automate-budget.sh record` (anything else, `worker` included, exit 2 usage).

## Pin mutations

| Pin | Mutation (one line, applied to the code the pin protects) |
|-----|-------------------------------------------------------------|
| `19-budget-record.sh` — exactly one `automate-item` record after park → closeout | delete the pass-key dedup line in `ns_budget_record` in `loomwright/scripts/automate-next-step.sh` |
| `19-budget-record.sh` — `configured=no` ⇒ no `record` argv | delete the `configured=no` early return in the `record` arm of `loomwright/scripts/automate-budget.sh` |
| `19-budget-record.sh` — `--kind worker` refused | add `worker` to the kind `case` of the `record` arm in `loomwright/scripts/automate-budget.sh` |
| `19-budget-record.sh` — exit 7 ⇒ `budget record failed (7)` | flip `failed` → `skipped` in the `record` arm's line in `loomwright/scripts/automate-budget.sh` |
| `19-budget-record.sh` — record exit 0 ⇒ `outcome=recorded`, no skipped line | flip `fits|does-not-fit|unknown|error|recorded` → `fits|does-not-fit|unknown|error` in `loomwright/scripts/automate-budget.sh` |
| `test-dispatch-pr-review.sh` — deferral writes nothing under `.supervisor/review-dispatch/` | flip `review-dispatch-deferred` → `review-dispatch` in `loomwright/scripts/dispatch-pr-review.sh` |
| `test-usage-budget.sh` — record exit 0 ⇒ `verdict=recorded` | flip `recorded` → `fits` in `loomwright/scripts/adapters/orca/usage-budget.sh` |
| `test-launch-pad-phase.sh` — `LOOMWRIGHT_RUN_ID` set ⇒ no record argv | delete the `LOOMWRIGHT_RUN_ID` guard in `loomwright/scripts/launch-pad-phase.sh` |
| `test-dispatch-pr-review.sh` — check exit 10 ⇒ `.deferred` and no marker | delete the budget step's early `exit 0` in `loomwright/scripts/dispatch-pr-review.sh` |
| `test-dispatch-pr-review.sh` — `LOOMWRIGHT_RUN_ID` set ⇒ no `fit` argv | delete the `LOOMWRIGHT_RUN_ID` guard around the budget step in `loomwright/scripts/dispatch-pr-review.sh` |
| `test-review-heal-next-step.sh` — one `drain-round` record per closed round, none with `LOOMWRIGHT_RUN_ID` | delete the record call in `rh_close_round` in `loomwright/scripts/review-heal-next-step.sh` |

The exact literals are the worker's to pin once the code exists (a row's mutation must turn its pin red; Phase 4.5 runs them).

## Subtask Structure

| # | Title | Acceptance Criteria Subset | Est. Files (modify/create) | Skills | Status |
|---|-------|---------------------------|---------------------------|--------|--------|
| 1 | Budget core: shim/adapter `record`, `automate-budget.sh record` + `check`, `BUDGET` gate, test part 19, changelog | AC1, AC5, AC7, AC8, AC9, AC10, AC13, AC18 (adapter + module legs) | 7 modify, 2 create | `skills/unit-testing/SKILL.md` | LAUNCHABLE |
| 2 | `/automate` `automate-item` record at closeout and terminal parks | AC2, AC6, AC18 (automate-item legs) | 1 modify (+ part 19 legs) | `skills/automate-loop/SKILL.md` | BLOCKED (by #1) |
| 3 | Standalone Launch Pad: check before DISCOVER, record at Phase 7 | AC3, AC11, AC12, AC17 (launch-pad), AC18 (launch-pad legs) | 6 modify | `skills/supervisor-readiness/SKILL.md` | BLOCKED (by #1) |
| 4 | Standalone `/review-pr` + detached dispatch: check, `drain-round` record, `budget_deferred` decision, evidence | AC4, AC14, AC15, AC16, AC17 (review-pr), AC18 (drain + dispatch legs), AC19 | 12 modify | `skills/review-heal/SKILL.md` | BLOCKED (by #1, #3) |

### Subtask Contracts

```yaml
# Subtask 1 — Budget core (LAUNCHABLE)
provides:
  - {kind: "symbol", path: "loomwright/scripts/automate-budget.sh", name: "ab_record"}
  - {kind: "symbol", path: "loomwright/scripts/automate-budget.sh", name: "ab_check"}
  - {kind: "symbol", path: "loomwright/scripts/adapters/orca/usage-budget.sh", name: "recorded"}
  - {kind: "symbol", path: "loomwright/scripts/adapters/usage-budget.sh", name: "record"}
  - {kind: "symbol", path: "loomwright/scripts/lane-policy.sh", name: "BUDGET"}
  - {kind: "symbol", path: "loomwright/docs/LANE_GATES.md", name: "BUDGET"}
  - {kind: "file", path: "loomwright/scripts/test-automate-next-step.d/19-budget-record.sh"}
  - {kind: "symbol", path: "loomwright/scripts/test-automate-next-step.sh", name: "19-budget-record"}
  - {kind: "file", path: "changelog.d/usage-budget-b-record-standalone-checks.md"}
requires: []
lanes:
  - "loomwright/scripts/adapters/usage-budget.sh"
  - "loomwright/scripts/adapters/orca/usage-budget.sh"
  - "loomwright/scripts/adapters/orca/test-usage-budget.sh"
  - "loomwright/scripts/automate-budget.sh"
  - "loomwright/scripts/test-automate-next-step.sh"
  - "loomwright/scripts/test-automate-next-step.d/19-budget-record.sh"
  - "loomwright/scripts/lane-policy.sh"
  - "loomwright/docs/LANE_GATES.md"
  - "changelog.d/usage-budget-b-record-standalone-checks.md"
external_requires:
  - "the budget source's `budget record` command (v1 contract, docs/BUDGET.md in the source checkout) — exercised only through the stub CLI in tests"

# Subtask 2 — automate-item record (BLOCKED by #1)
provides:
  - {kind: "symbol", path: "loomwright/scripts/automate-next-step.sh", name: "ns_budget_record"}
requires:
  - {from: "1", kind: "symbol", path: "loomwright/scripts/automate-budget.sh", name: "ab_record"}
  - {from: "1", kind: "file", path: "loomwright/scripts/test-automate-next-step.d/19-budget-record.sh"}
lanes:
  - "loomwright/scripts/automate-next-step.sh"
  - "loomwright/scripts/test-automate-next-step.d/19-budget-record.sh"
external_requires: []

# Subtask 3 — standalone Launch Pad (BLOCKED by #1)
provides:
  - {kind: "symbol", path: "loomwright/scripts/launch-pad-phase.sh", name: "LOOMWRIGHT_RUN_ID"}
  - {kind: "symbol", path: "loomwright/agents/launch-pad.md", name: "BUDGET"}
  - {kind: "symbol", path: "loomwright/commands/launch-pad.md", name: "budget_deferred"}
  - {kind: "symbol", path: "loomwright/docs/ARCHITECTURE_CONTRACTS.md", name: "budget_deferred"}
requires:
  - {from: "1", kind: "symbol", path: "loomwright/scripts/automate-budget.sh", name: "ab_check"}
  - {from: "1", kind: "symbol", path: "loomwright/scripts/lane-policy.sh", name: "BUDGET"}
lanes:
  - "loomwright/scripts/launch-pad-phase.sh"
  - "loomwright/scripts/test-launch-pad-phase.sh"
  - "loomwright/agents/launch-pad.md"
  - "loomwright/commands/launch-pad.md"
  - "loomwright/docs/ARCHITECTURE_CONTRACTS.md"
  - "loomwright/docs/prompt-token-budgets.json"
external_requires: []

# Subtask 4 — standalone /review-pr + detached dispatch (BLOCKED by #1, #3)
provides:
  - {kind: "symbol", path: "loomwright/scripts/dispatch-pr-review.sh", name: "review-dispatch-deferred"}
  - {kind: "symbol", path: "loomwright/scripts/review-heal-next-step.sh", name: "--kind drain-round"}
  - {kind: "symbol", path: "loomwright/agents/review-pr.md", name: "budget_deferred"}
  - {kind: "symbol", path: "loomwright/docs/result-schemas/review-heal-result.md", name: "budget_deferred"}
  - {kind: "symbol", path: "loomwright/docs/RESULT_SCHEMAS.md", name: "budget_deferred"}
  - {kind: "symbol", path: "loomwright/skills/review-heal/SKILL.md", name: "budget_deferred"}
  - {kind: "symbol", path: "loomwright/commands/review-pr.md", name: "BUDGET"}
  - {kind: "symbol", path: "docs/evidence/usage-budget-live.md", name: "Story B"}
requires:
  - {from: "1", kind: "symbol", path: "loomwright/scripts/automate-budget.sh", name: "ab_check"}
  - {from: "1", kind: "symbol", path: "loomwright/scripts/automate-budget.sh", name: "ab_record"}
  - {from: "3", kind: "symbol", path: "loomwright/docs/ARCHITECTURE_CONTRACTS.md", name: "budget_deferred"}
lanes:
  - "loomwright/scripts/dispatch-pr-review.sh"
  - "loomwright/scripts/test-dispatch-pr-review.sh"
  - "loomwright/scripts/review-heal-next-step.sh"
  - "loomwright/scripts/test-review-heal-next-step.sh"
  - "loomwright/commands/review-pr.md"
  - "loomwright/skills/review-heal/SKILL.md"
  - "loomwright/agents/review-pr.md"
  - "loomwright/docs/RESULT_SCHEMAS.md"
  - "loomwright/docs/result-schemas/review-heal-result.md"
  - "loomwright/docs/ARCHITECTURE_CONTRACTS.md"
  - "loomwright/docs/prompt-token-budgets.json"
  - "docs/evidence/usage-budget-live.md"
external_requires: []
```

**Interfaces (subtask 1 owns them; 2–4 consume them as written):**
- `automate-budget.sh record --kind <automate-item|launch-pad|drain-round> --ok <true|false> [--run <id>] [--session <id>]… [--files <n>] [--phases <n>] [--started <iso>] [--ended <iso>] [--repo <o/r>] [--root <dir>] [--run-file <rf>] [--tag <text>]` → `key=value` lines: `outcome=<recorded|skipped|error|failed|off>`, at most one `progress=<line>` (a timestamped Progress line; `--run-file` given ⇒ a `skipped` line only when that run file has none yet), `stderr` gets the ERROR line too. The caller appends `progress=` through its own idempotent writer. `--tag` (the driver's `automate-item <item> (pass <picked-ts>)`) is appended to the line as ` — <tag>`, and is what the driver's exactly-once check greps. Exit 0 always but usage (exit 2: an unknown kind, `worker` included, a missing `--ok`, a session id outside `^[A-Za-z0-9_-]{1,128}$` or starting `agent-`).
- `automate-budget.sh check --kind <launch-pad|drain-round> [--requirement <path>] [--pr <url>] [--root <dir>] [--cant-ask]` → `decision=<start|ask|defer>`, optional `line=<one budget line>`, and for ask/defer `reason=`, `resume_at=`, `binding=`, `hint=` (`/review-pr <url>` or `/launch-pad …` after `<resumeAt>`). `ask` only when `LOOMWRIGHT_UNATTENDED` is unset and no `--cant-ask`. Exit 0 always but usage.

## Context Pack

### Pack 1
- check: bash loomwright/scripts/test-automate-next-step.sh --part 19-budget-record && bash loomwright/scripts/adapters/orca/test-usage-budget.sh
- loomwright/scripts/automate-budget.sh:13-80 — the policy contract `record`/`check` sit beside
- loomwright/scripts/automate-budget.sh:154-200 — `ask`, `size_of`, `repo_of` to reuse
- loomwright/scripts/adapters/orca/usage-budget.sh:12-30 — the normalized line and the verdict-by-exit rule
- loomwright/scripts/adapters/orca/usage-budget.sh:160-175 — the exit-code `case` the `record` arm extends
- loomwright/scripts/test-automate-next-step.d/17-usage-budget.sh:1-40 — the stub CLI built from `seams` to copy
- loomwright/scripts/lane-policy.sh:151-156 — `_lp_row` human-only rows

### Pack 2
- check: bash loomwright/scripts/test-automate-next-step.sh --part 19-budget-record
- loomwright/scripts/automate-next-step.sh:3837-3880 — `ns_park` (all three terminal parks)
- loomwright/scripts/automate-next-step.sh:3890-3902 — `ns_sync` closeout after a merge
- loomwright/scripts/automate-next-step.sh:4134-4148 — `ns_merge_closeout`
- loomwright/scripts/automate-next-step.sh:2163-2182 — `ns_reconcile_merged`
- loomwright/scripts/automate-next-step.sh:3063-3064 — `ns_pass_key` (the exactly-once key)

### Pack 3
- check: bash loomwright/scripts/test-launch-pad-phase.sh && bash loomwright/scripts/check-gate-headers.sh
- loomwright/scripts/launch-pad-phase.sh:15-60 — usage, exit codes, the closed phase table
- loomwright/commands/launch-pad.md:60-75 — Critical Rules' Can't-ask rule (gets `budget_deferred`)
- loomwright/docs/ARCHITECTURE_CONTRACTS.md:791-805 — Question-gate inventory table

### Pack 4
- check: bash loomwright/scripts/test-review-heal-next-step.sh && bash loomwright/scripts/test-dispatch-pr-review.sh && bash loomwright/scripts/test-hook-dispatch-on-pr-create.sh
- loomwright/scripts/dispatch-pr-review.sh:55-60 — the pinned fail-safe order
- loomwright/scripts/dispatch-pr-review.sh:558-600 — ① existing-marker-wins, where step ①b goes after
- loomwright/scripts/review-heal-next-step.sh:474-520 — `rh_start` / `rh_round` (round start time)
- loomwright/scripts/review-heal-next-step.sh:1040-1041 — `rh_close_round` (round end)
- loomwright/scripts/review-heal-next-step.sh:1139-1160 — `rh_result`
- loomwright/docs/result-schemas/review-heal-result.md:20-45 — the two `decision` enums
- loomwright/skills/review-heal/SKILL.md:121-200 — Step 2 default loop (per-iteration record call)

## Parallelism Analysis

### Dependency Graph
```
Subtask 1 ──→ Subtask 2
Subtask 1 ──→ Subtask 3 ──→ Subtask 4
```

### File Overlap Matrix

| Group A | Group B | Overlapping Files | Serialize? |
|---------|---------|-------------------|------------|
| Subtask 1 | Subtask 2 | `loomwright/scripts/test-automate-next-step.d/19-budget-record.sh` | YES (ordered by `requires`) |
| Subtask 3 | Subtask 4 | `loomwright/docs/ARCHITECTURE_CONTRACTS.md`, `loomwright/docs/prompt-token-budgets.json` | YES (ordered by `requires`) |
| Subtask 2 | Subtask 3 | none | NO |
| Subtask 2 | Subtask 4 | none | NO |

### Batch Plan
- **Batch 1:** Subtask 1
- **Batch 2:** Subtask 2, Subtask 3 (parallel)
- **Batch 3:** Subtask 4 (after Subtask 3)
- **Recommended workers:** 2
- **Estimated batches:** 3

## Skill References

| Subtask | Skills |
|---------|--------|
| 1 | `skills/unit-testing/SKILL.md` |
| 2 | `skills/automate-loop/SKILL.md` (per-item loop, terminal parks) |
| 3 | `skills/supervisor-readiness/SKILL.md` |
| 4 | `skills/review-heal/SKILL.md` |

## Risk Assessment

| Risk | Impact | Mitigation |
|------|--------|------------|
| Feasibility (Phase 2.5): ~25 files over one worker's context | MEDIUM | `context-bound` split into 4 subtasks with fixed interfaces owned by subtask 1. |
| Feasibility (Phase 2.5): files outside the requirement's Touches | MEDIUM | Listed in `## Scope widening`; each is the one home its change needs. |
| A new `REVIEW_HEAL_RESULT` value read as clean by a consumer | HIGH | Every enum surface updated together (Closed enumerations); `automate-next-step.sh` keeps refusing anything but `READY|ESCALATED` (fail closed); the deferral never writes the dispatch marker. |
| Double counting: an `automate-item` that also recorded its Launch Pad or drain rounds, or a park then closeout recording twice | HIGH | Every recorder skips under `LOOMWRIGHT_RUN_ID`; the driver's pass-key dedup; part 19 asserts one record per pass. |
| One session per standalone `/review-pr` carries several rounds; the CLI defaults `--started`/`--ended` to the whole transcript | MEDIUM | Each `drain-round` record passes the round's own `--started`/`--ended`. |
| The requirement says "`REVIEW_HEAL_RESULT` `status: budget_deferred`" but the block's status field is `decision` (uppercase values) | MEDIUM | Spelled exactly `budget_deferred` (the requirement's literal and story A's park name) as a `decision` value; no new key, so `validate`/sidecar key sets are unchanged. |
| The dispatcher's new check runs inside the foreground `PostToolUse[Bash]` `gh pr create` hook (`hook-dispatch-on-pr-create.sh`): one `gh pr view --json changedFiles` read plus one `fit` call bounded by the CLI watchdog (default 20 s, `LOOMWRIGHT_BUDGET_WATCHDOG_S`) | MEDIUM | Only when a source is configured, the kill switch is off and `LOOMWRIGHT_RUN_ID` is unset; otherwise zero added calls (a test leg asserts no `fit`/`gh` argv on those paths). The hook keeps its `|| true`, and `test-hook-dispatch-on-pr-create.sh` runs in the subtask's check. |
| The record call waits on the CLI watchdog (default 20 s) inside a park | LOW | It runs after the unit's result line is written and before notify; its failure changes nothing. |
| `claude --agent loomwright:review-pr-runner <url>` started by hand reads the agent prompt, not `commands/review-pr.md`, so it is not checked | LOW | Out of the requirement's named surfaces; the detached runner is checked by the dispatcher. Noted in the changelog fragment. |
| `/autonomous`'s Launch Pad has no `LOOMWRIGHT_RUN_ID`, so it counts as standalone (checked and recorded) | LOW | Correct per the requirement (only `/automate` exempts); stated in `commands/launch-pad.md`. |
| Live Validation step 2 may be refused by the source's settings guard from an agent session | MEDIUM | AC19: the evidence file records the exact commands and names the step as the owner's. |

## Configuration
- **Workers:** 2
- **Mode:** parallel
- **Estimated batches:** 3
- **Base Branch:** main
- **Split reason:** context-bound

## Handoff
```
/supervisor job: .supervisor/jobs/pending/2026-12-05-usage-budget-b-record-launch-pad-review-pr.md
```

## Outcome
- **Status:** completed
- **Completed:** 2026-12-06T04:26:11Z
- **PR:** https://github.com/vikashruhilgit/loomwright/pull/1116
- **Branch:** feature/usage-budget-b-record-launch-pad-review-pr
- **Files changed:** 29
- **Heal loop ran:** true
- **Heal decision:** PASS
- **Heal iterations:** 3
- **Red team advisory:** disabled
- **Until-mergeable dispatched:** false
- **Test guard:** unarmed (marker_missing)
- **Summary:** Usage budget story B — budget record per finished top-level unit (automate-item, launch-pad, drain-round) through the shim, and a pre-start budget check for standalone /launch-pad, /review-pr and the detached dispatch (budget_deferred decision, BUDGET gate). 4 subtasks merged; Phase 4.5 fixed 8 findings over 3 rounds (inline /automate steps now exempt via a same-session run-lock rule, gh read moved after the off guards, --phases and --session on inline passes); the final-fix verification passed. Pre-flight OVERLAP with open PRs #1111/#1112 (LANE_GATES.md, ARCHITECTURE_CONTRACTS.md tables) — owner chose proceed-anyway. Drain owned by /automate (auto_review false here).

## Not verified
- **live drain-round / automate-item record on the owner's budget store (AC19 owner step)** — the session ran inside /automate, so only the running-step exemption ran (subtask 4)
- **attended /review-pr BUDGET ask** — stub-CLI tests only (subtask 4)
- **real budget CLI record command** — exercised through the stub CLI only (subtask 1)
- **consumers of record/check before subtasks 2–4 merged** — covered afterwards on the merged tree (subtask 1)
- **live /automate item against a real budget source** — stub only (subtask 2)
- **live /launch-pad BUDGET ask and budget_deferred path** — stub only (subtask 3)
- **/autonomous PLAN reading the budget_deferred token** — not exercised (subtask 3)
