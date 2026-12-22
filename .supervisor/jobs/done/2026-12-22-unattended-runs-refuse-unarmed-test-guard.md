# Supervisor Job: Unattended runs refuse to continue with the test-integrity guard unarmed

## Environment
- **Project:** loomwright-lanes/automate-2026-12-17-202218/L17 (lane clone of `loomwright`)
- **CLAUDE.md:** ✓ Found (fresh — last changed 2026-12-22)
- **Git:** clean (0 files), branch: main
- **GitHub CLI:** ✓ Authenticated
- **Blockers:** 0 | **Warnings:** 0
- **Source requirement:** .supervisor/requirements/archive-approved/07-unattended-runs-refuse-to-continue-with-the-test-integrity-guard-unarmed.md
- **Base commit:** 85ae3ca0c016499f88995125f3d08445f863fbdc

## Feasibility

| # | Check | Verdict | Detail |
|---|-------|---------|--------|
| 1 | Tech Stack Compatibility | GO | Bash 3.2 driver scripts + Markdown prompts; no new language or dependency |
| 2 | Dependency Availability | GO | Every helper exists: `guard-arm.sh arm`, `sn_test_guard`, `sn_job_fail`, `sn_ck_stop`, `rh_escalate_to`, the dispatcher's header-write teardown, `ns_cheap`'s persistence pattern |
| 3 | Architecture Fit | GO | Applies the CLAUDE.md bimodal invariant (correctness gate fails CLOSED unattended, explicit `--skip-*` escape) to three existing drivers |
| 4 | Scope vs Supervisor Capability | CAUTION | ~31 files across three drivers, their tests, prompts and docs: past one worker's context (`context-bound`), split into 3 parallel driver groups + 1 docs/release subtask |
| 5 | Hard Blockers | GO | None. Every arm point the requirement names was re-verified on main 85ae3ca0 (see Task) |

**Overall Verdict:** CAUTION

## Task
**Goal:** An unattended Supervisor, `--until-mergeable` drain or detached drain whose test-integrity guard did not arm stops with the named reason `test_guard_unarmed` before any worker or fix agent edits code. The only way past it is the explicit `--skip-test-guard` flag. Attended runs keep today's record-and-proceed.

**Problem Statement:**
The owner (Vikash) runs Supervisor, `/automate` phase sessions and detached review drains with nobody watching. He needs an unattended run whose guard failed to arm to stop with a named reason, because the guard that keeps workers off tests, lint config and hooks must be on whenever nobody is there to read the warning.
Currently every arm point treats a failed arm as "proceed". Re-verified on main 85ae3ca0:
1. `supervisor-next-step.sh` `sn_init` step 7: `# step 7: arm the test-integrity guard — a failed arm is recorded, never fatal`. The run continues to ACQUIRE/PLAN/Phase 3 even under `--non-interactive`/`--subagent`. `sn_test_guard` reports `unarmed (<reason>)` only at the Phase 4.5 handover, after the workers ran.
2. `dispatch-pr-review.sh`: `CLAUDE_PROJECT_DIR="$WT_PATH" bash "$GUARD_ARM_BIN" arm dispatcher --session-id "$GUARD_SESSION_ID" >/dev/null 2>&1 || true`, commented "this dispatcher never blocks a review drain on the guard". The durable marker (step ⑥) is written *before* this pre-arm.
3. `skills/review-heal/SKILL.md`: "proceed visibly unguarded … Never block loop entry on this." `review-heal-next-step.sh` (the `--until-mergeable` loop) runs no arm at all.
4. The `PreToolUse[Agent|Task]` backstop arms only `*:worker|*:execute-manager|*:supervisor-runner|*:review-pr-runner`. The drain's fix worker is a `general-purpose` agent.
5. `/automate`'s default fresh phases run the drain as its own headless session (`automate-lanes.d/phase.sh` exports `LOOMWRIGHT_PHASE_DIR`). Nothing deterministic arms it. `docs/HOOKS.md` §"Guard contract" claims the owned drain is "already covered by the Supervisor's own marker from the same session", which holds only under `--inline-phases`.
This causes the guard to fail open in exactly the runs nobody watches.
Success looks like this: each unattended driver path with a failing arm ends `test_guard_unarmed` before any worker, fix-worker or `claude` spawn; `--skip-test-guard` is the only override; attended runs and successful arms are byte-identical to today.

**"Unattended" is one rule per driver (carried verbatim from the requirement):**
- Supervisor driver: the sidecar's `non_interactive` flag is set (`--non-interactive`, or `--subagent`, which implies it), **or** `LOOMWRIGHT_PHASE_DIR` is non-empty (an `/automate` or lane phase session; `phase.sh` exports it).
- review-heal driver: `LOOMWRIGHT_PHASE_DIR` is non-empty.
- The detached dispatcher: always unattended.

## Acceptance Criteria

Fixtures (from the requirement): `test-supervisor-next-step.sh` with `SUPERVISOR_NEXT_STEP_GUARD_CMD` stubbed to fail (exit 3, `guard_arm_failed: no session id`) plus new `fixtures/supervisor-golden/` cases; a temp guard dir; `test-review-heal-next-step.sh` fixtures; `test-dispatch-pr-review.sh` with a stub `claude`. No network.

**Happy path**
- [ ] **AC1** — Given a driver-path Supervisor run with `--non-interactive` and a failing arm stub, when INIT runs, then the INIT Context-Keeper spawn still records `guard_armed: failed: guard_arm_failed: no session id`, and the next instruction is a `park` with `status: failed` and `error: test_guard_unarmed`, its message naming the reason and `--skip-test-guard`. The brief is moved to `failed/` (as `sn_preflight_fail_closed` does), and no `acquire`, branch, worktree, worker or execute-manager spawn is emitted. *(test-supervisor-next-step.sh, new golden case. The requirement's AC calls it `init-guard-unarmed-non-interactive` and its Touches calls it `init-test-guard-unarmed-park/`. This brief uses the Touches name `init-test-guard-unarmed-park` and adds it to `REQUIRED_CASES`.)*
- [ ] **AC2** — Given the same failing arm with `--subagent`, or with `LOOMWRIGHT_PHASE_DIR` set and no `--non-interactive`, then INIT parks the same way. *(test-supervisor-next-step.sh)*
- [ ] **AC3** — Given the same failing arm in an attended run (no `non_interactive`, no `LOOMWRIGHT_PHASE_DIR`), then INIT proceeds and records `guard_armed: failed: …` exactly as today (byte-identical golden output). *(test-supervisor-next-step.sh; the existing `init-flags-*` goldens and the B6 / `tg-guard-fail` cases stay unchanged)*
- [ ] **AC4** — Given an unattended driver-path run that armed at INIT and whose marker is gone before Phase 3, when the `execute` or `execute-resume` step runs, then the driver re-runs the idempotent arm and reads the marker the way `sn_test_guard` does. When that read is `unarmed (<reason>)`, it parks `status: checkpoint`, `error: test_guard_unarmed`, and emits no worker or execute-manager spawn. `armed` and `not_applicable` (host mode, where the guard denies everything) proceed. *(test-supervisor-next-step.sh)*
- [ ] **AC5** — Given `review-heal-next-step.sh <pr> --start drain` with `LOOMWRIGHT_PHASE_DIR` set and an arm that fails, when `start` runs, then the driver itself has run `guard-arm.sh arm review-heal`, and the run ends `decision: ESCALATED` before any `fix worker` or `validate findings` spawn. It follows the existing `fix_floor_invalid` precedent: `escalation_cause: other`, `test_guard_unarmed: <reason>` leading `summary`, the terminal PR comment and the notification. *(test-review-heal-next-step.sh)*
- [ ] **AC6** — Given the same arm failure without `LOOMWRIGHT_PHASE_DIR`, then the drain proceeds and records `guard_armed: failed: …`, as today's prose step does. Given an arm that succeeds, the instruction stream is unchanged apart from that record. *(test-review-heal-next-step.sh)*
- [ ] **AC7** — Given a detached-drain dispatch whose pre-arm fails, then the stub `claude` is never invoked. The worktree and lock are torn down and no dispatch marker is written, so a later dispatch after the cause is fixed is not blocked. The dispatcher log carries `refused: test_guard_unarmed (<reason>)`, the existing best-effort notification names it, and the script still exits 0. *(test-dispatch-pr-review.sh)*

**Override (explicit, flag-only)**
- [ ] **AC8** — Given `--skip-test-guard` on `supervisor-next-step.sh --job …` (from `/supervisor --skip-test-guard`) with a failing arm while unattended, then the run proceeds and the Decisions Log records `guard_armed: skipped_by_flag` (with the failure reason). The same holds for `review-heal-next-step.sh --start drain --skip-test-guard` (from `/review-pr --skip-test-guard`). *(test-supervisor-next-step.sh, test-review-heal-next-step.sh)*
- [ ] **AC9** — Given `/automate --skip-test-guard`, then `automate-next-step.sh` adds `--skip-test-guard` to every Supervisor invocation it builds (the fresh phase and the inline `--continue`), to its drain invocation (`/review-pr … --skip-test-guard`: owned drain inline and fresh, and every fix-now re-drain), and to `/autonomous --single-iteration`, which forwards it in its EXECUTE `/supervisor` forward set. Without the flag, none of these carry it. *(test-automate-next-step.d, new part `20-skip-test-guard`)*
- [ ] **AC10** — Given `LOOMWRIGHT_ALLOW_GATE_CONFIG_EDITS=1` in the driver's environment and a failing arm while unattended, then the park still fires: the env opt-out is not an override for this gate. *(test-supervisor-next-step.sh)*

**Error scenarios / mutation**
- [ ] **AC11** — Given a mutation that (a) makes `sn_init` ignore the failed arm when unattended, (b) drops the `execute` step's marker read, (c) restores `|| true` and the launch on the dispatcher pre-arm, (d) makes the review-heal `start` step skip the arm, or (e) lets the environment opt-out satisfy the gate, then at least one test fails for each. *(the tests above; each mutation is a row in `## Pin mutations`)*
- [ ] **AC12** — No config key or env var turns the gate off: `grep -rn "skip_test_guard\|SKIP_TEST_GUARD" loomwright/scripts loomwright/skills loomwright/agents loomwright/commands` finds no config read and no env read, only the CLI flag parsing, the durable record that flag writes for its own run (the Supervisor sidecar's `flags`, the review-heal sidecar, the `/automate` run's record), and their docs. *(test-supervisor-next-step.sh: one grep assertion keyed on what is FORBIDDEN, never on an allowlist of files, so Subtasks 2 and 3 cannot break it. The scan excludes the self-test files that hold the pattern or mutant text (`test-*.sh`, `test-*.d/`, `fixtures/`), so it never matches itself. It fails on a hit that reads `config.json` / `.supervisor/config` or an env var (`${…SKIP_TEST_GUARD…}`, `LOOMWRIGHT_*SKIP*`).)*

**Validation (carried forward from the requirement's `## Validation`)**
- [ ] **AC13** — Given a live headless `/supervisor job: <throwaway brief> --non-interactive` in a sandbox repo with the guard dir made unwritable, when it runs, then it ends `SUPERVISOR_RESULT status: failed` naming `test_guard_unarmed` before any worker spawn, and the same run with `--skip-test-guard` proceeds and logs `guard_armed: skipped_by_flag`. A committed evidence file `docs/evidence/unattended-runs-refuse-unarmed-test-guard.md` contains the declared line `Verdict: PASS for 07-unattended-runs-refuse-to-continue-with-the-test-integrity-guard-unarmed Validation 3` (column 0, outside any fence) above the fenced transcript excerpts and Decisions Log rows of both runs, and the PR body links to it.
- [ ] **AC14** — Given the finished branch, when the repo gates run, then `bash scripts/ci-local.sh --affected` passes, including `test-guard-test-integrity.sh`, `test-guard-onfailure.sh`, `check-token-budget.sh`, `check-doc-currency.sh`, `check-prompt-history-refs.sh`, `test-citation-drift.sh`, `test-loop-inventory.sh`, `test-non-interactive-gates-seam.sh` and `build-capabilities.sh --check`. The PR carries a `changelog.d/unattended-runs-refuse-unarmed-test-guard.md` fragment and never hand-edits a version file. This is an N > 1 lane, so the wave owns the bump, and `bash scripts/check-version-bump.sh` passes.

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

**How the rules apply here:** the `/autonomous` `/supervisor` forward set is today stated as "exactly four flags" in `skills/autonomous-loop/SKILL.md`, `commands/autonomous.md`, `test-non-interactive-gates-seam.sh` and three loop-inventory rows. Adding `--skip-test-guard` must not turn that into "exactly five". Each restatement becomes a pointer to the SKILL.md table ("the table below is the complete set"), and the seam test pins the table row, not a number.

## Scope widening
Paths this plan needs that are outside the requirement's `## Touches` (Launch Pad Phase 6 action 1a; `--parallel 5` lane, so recorded for the coordinator's re-gate, never asked here):
- `loomwright/capabilities.json` — generated by `build-capabilities.sh` from command frontmatter `flags:`. Adding `--skip-test-guard` to four commands makes the committed file stale, and CI's `--check` step fails until it is regenerated.
- `loomwright/scripts/test-non-interactive-gates-seam.sh` — pins the phrase `still exactly four flags` for the `/autonomous` forward set, which this change grows.
- `loomwright/docs/loop-inventory/launch-pad-autonomous.md` — rows LP-325, LP-362, LP-480 restate "four flags". `test-loop-inventory.sh` also keeps rows honest against edited prose in `skills/autonomous-loop/SKILL.md` and `commands/autonomous.md`.
- `loomwright/docs/loop-inventory/automate-loop.md` — only if `test-loop-inventory.sh` requires a row for the new `commands/automate.md` prose (MEDIUM confidence).
- `docs/evidence/unattended-runs-refuse-unarmed-test-guard.md` — the committed Validation 3 evidence file (AC13). The evidence rule forbids keeping it only in the PR body.
- accepted: LP-SCOPE 2026-12-22

## Touched-file invariants

> Grounded at base `85ae3ca0c016499f88995125f3d08445f863fbdc`. Every worker re-checks the entries for the files in its lanes before hand-back.

- **`loomwright/scripts/supervisor-next-step.sh`** — keep: one instruction per call, and a park is printed only after its Context-Keeper record. Reuse `sn_ck_stop` + an arm that runs `sn_stop`, exactly as `execute-stop) sn_stop execute-stop ;;` does: a new `init-stop` arm (or an equivalent) is a new `sn_dispatch` case arm and must join the header `STEPS` list and the schema doc's step table. Keep `sn_job_fail() {` as the only mover to `failed/`. Keep `sn_test_guard` a plain read: `never a guard-arm.sh subcommand`. The Phase 3 marker check reuses `sn_test_guard`'s output (`armed` / `not_applicable` / `unarmed (`) and never adds a `guard-arm.sh` subcommand. Keep `[ "$gc" -eq 0 ] || st_set guard_armed "$gd"` (sn_test_guard's fallback reason). Run flags persist only at `--job` in the `flags` object (`skip_preflight_sync: ($pf == 1)` is the pattern for `skip_test_guard`); `flag_given=1` keeps "run flags are given once, with --job". Decide the unattended answer once at `--job`/INIT (sidecar), so a later `execute` call does not depend on a re-read env. Never read `LOOMWRIGHT_ALLOW_GATE_CONFIG_EDITS`. Mirror: `docs/result-schemas/supervisor-result.md` §"supervisor next-step instruction" (`**`park`** carries `status` …` error list and the step table, pinned by test leg D). Fired by: `commands/supervisor.md` / `agents/supervisor.md` "Next-step driver" entry (`supervisor-next-step.sh --session-id <sid> --job <brief>`). Pinned by: `test-supervisor-next-step.sh` (`SUPERVISOR_NEXT_STEP_GUARD_CMD`, `REQUIRED_CASES=`).
- **`loomwright/scripts/test-supervisor-next-step.sh`** — keep: hermetic cases. The env scrub `unset LOOMWRIGHT_GH_BIN SUPERVISOR_NEXT_STEP_FROM SUPERVISOR_NEXT_STEP_GUARD_CMD LOOMWRIGHT_HOST_MODE CLAUDE_PROJECT_DIR` must also unset `LOOMWRIGHT_PHASE_DIR` and `LOOMWRIGHT_ALLOW_GATE_CONFIG_EDITS`. This suite runs inside `/automate` phase sessions where `LOOMWRIGHT_PHASE_DIR` is exported, and without the unset every existing failing-arm case would turn "unattended" and break AC3. Keep the B6 case's `decision: \"guard_armed: failed: exit 1\"` assertion (attended). New golden cases are added to `REQUIRED_CASES`. Every new mutant follows the leg-M rule ("each mutant gated non-empty + differs from the driver + `bash -n` (its anchor occurring exactly once)").
- **`loomwright/scripts/review-heal-next-step.sh`** — keep: the pre-loop refusal shape `rh_escalate_to fix_floor_invalid other 0` (ESCALATED, cause `other`, before `drain-rounds.sh init`, so no round opens and `postmortem_dispatched` stays false per the comment `fix_floor_invalid, pr_unreadable, a zero bound) read no review and changed nothing`). The arm goes in `rh_start` after `rh_claim_start` (`[ "$NEXT" = escalate ] && return 0`) and before the first `round`. No new `termination_reason` value. No new step: `start) rh_start ;;` stays the one arm (the leg-D/E closed `step` set). Add a stub seam in the existing `RH_*_CMD` style (`rh_escalation_call() { if [ -n "${RH_ESCALATION_CMD:-}" ]`), never an env skip. The `--skip-test-guard` flag joins the `--start drain` run flags (`run_flags=1`, persisted in the sidecar). Never add a key to the `REVIEW_HEAL_RESULT` block, whose key set is closed and checked by `automate-helpers.sh sidecar-check`. The `test_guard_unarmed: <reason>` text leads `summary`. Mirror: `docs/result-schemas/review-heal-next-step.md` `start` row (`| \`start\` | The PR claim (scope, holder, session-check, take — above), then \`fix-floor.sh resolve\` once.`). Pinned by: `test-review-heal-next-step.sh` legs G/I/E/D.
- **`loomwright/scripts/test-review-heal-next-step.sh`** — keep: the per-case env scrub (`unset LOOMWRIGHT_PR_IS_FORK` group) must also unset `LOOMWRIGHT_PHASE_DIR`. The golden leg G stubs the new arm seam to SUCCEED for every existing case, so `fixtures/review-heal-golden/*/expected.*` stay byte-identical. Record a successful arm in the sidecar only. A failed arm is visible in the instruction stream only on failure.
- **`loomwright/scripts/dispatch-pr-review.sh`** — keep: `the ONE caller allowed to pass an explicit --session-id to guard-arm.sh`. Keep the SessionStart-before-arm order: the OTEL leaf `( cd "$WT_PATH" 2>/dev/null && env -u CLAUDE_ENV_FILE bash "$OTEL_BIN" )` still runs before the arm. Move the pre-arm before `# ---- ⑥ write the durable marker (AC4a-ii — ONLY after worktree+header) ------` so a refusal writes no marker. Reuse the header-write teardown idiom (`tearing down worktree+lock, skipping (no marker)`): salvage first (`SALVAGE_OUT="$(bash "$SALVAGE_BIN" "$WT_PATH"`), then `git worktree remove --force`, then `rm -rf "$LOCK_DIR"`, `exit 0`. The notification uses the existing fail-safe `$NOTIFY_BIN` / `$WEBHOOK_BIN` (always exit 0). Drop the `|| true` on the arm only in the sense of acting on its exit code; the script still exits 0. Pinned by: `test-dispatch-pr-review.sh` (stub `claude`, "NEVER a real claude").
- **`loomwright/scripts/test-dispatch-pr-review.sh`** — keep: `NEVER spawns a real claude; the stub claude is` the only launcher, and the run must leave no worktree, lock or marker behind on the refusal leg. Make the pre-arm fail with an unwritable guard dir (or an equivalent), never by editing `guard-arm.sh`.
- **`loomwright/scripts/automate-next-step.sh`** — keep: every `--cheap` append site (`[ "$CHEAP" = 1 ] && inv="$inv --cheap"`) is where `--skip-test-guard` is appended too: the Supervisor fresh phase, inline `--continue`, `/autonomous --single-iteration`, owned drain inline and fresh, and each fix-now re-drain. Outside a lane, persist the flag for the run the way `ns_cheap() {` / its durable write do (`## Run Config`, read once per call, written only under the run lock). Inside a lane, do NOT copy `ns_cheap`'s lane branch (it reads only `.supervisor/lane.json`, which `lane-create` does not write for this flag): `--skip-test-guard` comes from the lane session's own command line (kept across `--continue` and answer resumes). Either way it comes from the CLI flag only, never from `.supervisor/config.json` or the env. Lane propagation through `lane-create` is out of scope; state the limit in the PR. `ns_no_pr_class() {` is unchanged: a Supervisor `test_guard_unarmed` failure maps to `supervisor_failed_other` (the empty class, lane `stalled`). Pinned by: `test-automate-next-step.sh` (`TNS_PARTS=`, `TNS_GROUPS=`, `pg_want 14-cheap-persist` lines: the new part needs all three).
- **`loomwright/scripts/test-non-interactive-gates-seam.sh`** (457) — keep: the `(g)` leg still proves the Launch Pad forward is separate from the `/supervisor` forward set. It holds three forward-set pins, and each one is handled: (1) `*'still exactly four flags'*` (on the SKILL.md Launch Pad forward paragraph) becomes count-free; (2) `*'exactly four flags to the inlined `/supervisor`'*` (on the SKILL.md `**Auto-forwarded flags (the complete `/supervisor` forward set):**` line) becomes count-free, for example pinning "the table below is the complete set" plus a `--skip-test-guard` table row; (3) the `commands/autonomous.md` `` `--cheap` interaction note`` pin (`*'**No other flag is forwarded to `/supervisor`.**'*'two forwards to Launch Pad'*…`) stays as it is, so the note's wording must keep those phrases. Only its count, if any, goes. House Rules above.

## Closed enumerations touched

> Sibling grep at base `85ae3ca0`: `grep -rnF 'preflight_overlap_detected' --exclude=CHANGELOG.md loomwright README.md CLAUDE.md` → 61 hits in 28 files.

- **`test_guard_unarmed`** (sibling: `preflight_overlap_detected`, a Supervisor fail-closed park error) — must be named in:
  - `loomwright/docs/result-schemas/supervisor-result.md` — the `park` error list (`**`park`** carries `status` (`failed` | `checkpoint`), `error` (a failed park: …`) — extend (both the `failed` INIT park and the `checkpoint` Phase 3 park).
  - `loomwright/scripts/supervisor-next-step.sh` — the header step docs and the new park sites — extend.
  - `loomwright/agents/supervisor.md` — the failure list (`Phase 1.5 PRE-FLIGHT SYNC fail-closed abort`) and the INIT stanza — extend.
  - `loomwright/commands/supervisor.md` — the flag table (`| \`--skip-preflight-sync\` | No |` row pattern) — extend with a `--skip-test-guard` row naming the error.
  - `loomwright/docs/loop-inventory/supervisor.md` — rows for the changed INIT/Phase 3 prose — extend.
  - `loomwright/docs/result-schemas/autonomous-run.md` — the `failed` status_reason row (`| \`failed\` | \`"supervisor_failed_other"\``) — no change to the enum. Add one sentence: a `test_guard_unarmed` Supervisor failure surfaces as `supervisor_failed_other` (the requirement adds no status_reason).
  - `loomwright/scripts/automate-next-step.sh` — `ns_no_pr_class` gate list (`launch_pad_cant_ask_non_interactive|non_interactive_without_fallback|preflight_overlap_detected|…`) — no change: it classifies AUTONOMOUS_RUN status_reasons, and no new one is added.
  - `loomwright/scripts/test-non-interactive-gates-seam.sh` — `for s in init_input_missing_non_interactive \` status list — no change: it lists can't-ask statuses of question gates, and this gate asks nothing.
  - `loomwright/docs/ARCHITECTURE_CONTRACTS.md` — Question-gate inventory (`| Supervisor Phase 1.5 OVERLAP / SUPERSEDED |`) — no change: not a question gate.
  - `loomwright/docs/FAILURE_ESCALATION.md`, `docs/result-schemas/schema-versioning.md`, `docs/result-schemas/agent-lifecycle-jsonl.md`, `skills/preflight-sync/SKILL.md`, `skills/autonomous-loop/multi-iteration.md`, `skills/automate-loop/per-item-loop.md`, `docs/rationale/launch-pad-autonomous.md`, `CLAUDE.md` — no change: Phase 1.5-specific prose, not lists every Supervisor error must join.
  - `loomwright/scripts/fixtures/supervisor-golden/preflight-overlap-*` — no change: fixtures of the sibling case.
- **`guard_armed: skipped_by_flag`** (siblings: `guard_armed: ok`, `guard_armed: failed: <reason>`, the INIT `record_decision` values). Grep at base: `grep -rnF 'guard_armed' --exclude=CHANGELOG.md loomwright` (excluding fixtures and `test-automate-lanes.d` state fixtures) finds `supervisor-next-step.sh`, `test-supervisor-next-step.sh`, `skills/supervisor-config/SKILL.md`, `skills/review-heal/SKILL.md`, `docs/HOOKS.md`, `docs/result-schemas/supervisor-result.md`, `docs/supervisor-legacy-phases.md` and `dispatch-pr-review.sh`'s comment:
  - `loomwright/scripts/supervisor-next-step.sh` — `sn_test_guard`'s fallback-reason case (`case "$reason" in "guard_armed: failed: "*)`) — no change, by this rule: `skipped_by_flag` goes to the Decisions Log ONLY (the Context-Keeper `record_decision` op). The sidecar `guard_armed` key keeps today's `guard_armed: failed: <reason>` value on a failed arm, skipped or not, so the handover's `test_guard` still reads `unarmed (<reason>)` for a skipped run.
  - `loomwright/docs/HOOKS.md` — §"Guard contract" `guard_armed: {ok | failed: <reason>}` — extend with `skipped_by_flag` (Subtask 4).
  - `loomwright/skills/supervisor-config/SKILL.md` steps 6–7 — extend (Subtask 1).
  - `loomwright/docs/result-schemas/supervisor-result.md` — the `spawn` `context-keeper` ops description — extend (Subtask 1).
  - `loomwright/skills/review-heal/SKILL.md` loop-entry arm paragraph — extend (Subtask 2). The review-heal sidecar likewise keeps the failure reason beside its skip record.
  - `loomwright/docs/supervisor-legacy-phases.md` step 7 — no change: the legacy path has no `--skip-test-guard` (a non-goal path); only a one-line note that the driver differs.
  - `loomwright/scripts/dispatch-pr-review.sh` comment — rewritten with the pre-arm move (Subtask 2); the dispatcher has no skip flag (always unattended).
- **`init-stop`** (sibling: `execute-stop`, a Supervisor driver step) — only if the implementer adds a new arm. Grep at base: `grep -rnF 'execute-stop' --exclude=CHANGELOG.md loomwright` → driver hits plus `docs/result-schemas/supervisor-result.md` (`**Common fields:** \`do\`, \`step\``):
  - `loomwright/scripts/supervisor-next-step.sh` — `sn_dispatch` case arms and the header `STEPS` rows (`#   execute-stop    after a Phase 3 stop's record: its park`) — extend.
  - `loomwright/docs/result-schemas/supervisor-result.md` — the step table that leg D compares to the `case` arms — extend.
- **`test_guard_unarmed`** in review-heal (sibling: `fix_floor_invalid`) — a `summary` lead token and escalation reason slug, not a `termination_reason` value:
  - `loomwright/docs/result-schemas/review-heal-next-step.md` — `done` ESCALATED `message` reason slugs (`e.g. \`fix_floor_invalid\``) and the `start` row — extend.
  - `loomwright/skills/review-heal/SKILL.md` — the loop-entry arm paragraph (`**Arm the test-integrity guard before the loop begins:**`) — extend.
  - `loomwright/docs/loop-inventory/review-heal.md` — RH-037 row — extend.
  - `loomwright/docs/result-schemas/review-heal-result.md`, `agents/review-pr.md`, `skills/review-heal/dispatch.md`, `fixtures/review-heal-golden/*` — no change: they name `fix_floor_invalid` only as its own case.
- **`--skip-test-guard`** (sibling: `--skip-children-check`, a closed command `flags:` frontmatter list; sibling `[--cheap] [--max-tokens N]` for the forward set) — must be named in:
  - `commands/supervisor.md`, `commands/review-pr.md`, `commands/automate.md`, `commands/autonomous.md` `flags: [...]` frontmatter — extend.
  - `loomwright/capabilities.json` — regenerate (`build-capabilities.sh`, never hand-edited).
  - `skills/autonomous-loop/SKILL.md` — the forward-set table (`**Auto-forwarded flags (the complete \`/supervisor\` forward set):**`) — extend with one row; and the EXECUTE step 1 invocation template (`/supervisor job: <current_brief_path> [--base-branch "$expected_base"] [--non-interactive] [--cheap] [--max-tokens N]`) — extend with `[--skip-test-guard]`.
  - `commands/supervisor.md` — the `--sdk-runner` row's forward-set sentence (`stays exactly four flags`, the source line of SV-269) — make count-free (Subtask 1).
  - `commands/autonomous.md` — the `` `--cheap` interaction note (and the complete `/supervisor` forward set)`` — extend / count-free (Subtask 3).
  - `docs/loop-inventory/supervisor.md` SV-269 and `docs/loop-inventory/launch-pad-autonomous.md` LP-325 / LP-362 / LP-480 — make count-free.

## Pin mutations

| Pin | Mutation (one line, applied to the code the pin protects) |
|-----|-------------------------------------------------------------|
| `test-supervisor-next-step.sh` — golden `init-test-guard-unarmed-park` + AC2 cases | (a) in `supervisor-next-step.sh`, make the unattended branch after the INIT arm fall through to `acquire` as today (`sn_ck init acquire "$ops"`) |
| `test-supervisor-next-step.sh` — AC4 marker-gone case | (b) in `supervisor-next-step.sh`, delete the `sn_test_guard` read in the `execute` pre-spawn check |
| `test-supervisor-next-step.sh` — AC10 env opt-out case | (e) in `supervisor-next-step.sh`, treat `LOOMWRIGHT_ALLOW_GATE_CONFIG_EDITS=1` as armed before the park |
| `test-supervisor-next-step.sh` — AC3 attended goldens | in `supervisor-next-step.sh`, drop the attended condition so every failed arm parks |
| `test-review-heal-next-step.sh` — AC5 case | (d) in `review-heal-next-step.sh`, delete the arm call from `rh_start` |
| `test-review-heal-next-step.sh` — AC8 override case | in `review-heal-next-step.sh`, ignore the persisted `--skip-test-guard` flag |
| `test-dispatch-pr-review.sh` — AC7 refusal leg | (c) in `dispatch-pr-review.sh`, restore `>/dev/null 2>&1 \|\| true` on the pre-arm line and fall through to the launch |
| `test-automate-next-step.d/20-skip-test-guard.sh` — AC9 | in `automate-next-step.sh`, delete the `--skip-test-guard` append on the fresh Supervisor-phase invocation |
| `test-supervisor-next-step.sh` — AC12 grep assertion | add a `.supervisor/config.json` `.skip_test_guard` read to `supervisor-next-step.sh` |
| `test-supervisor-next-step.sh` — AC8 Supervisor-half override case | in `supervisor-next-step.sh`, ignore `flags.skip_test_guard` so the unattended failed arm parks anyway |
| `test-review-heal-next-step.sh` — AC6 attended case | in `review-heal-next-step.sh`, drop the `LOOMWRIGHT_PHASE_DIR` test so an attended failed arm escalates |
| `test-non-interactive-gates-seam.sh` — rewritten count-free forward-set pins | in `skills/autonomous-loop/SKILL.md`, delete the `--skip-test-guard` row of the forward-set table |

## Subtask Structure

| # | Title | Acceptance Criteria Subset | Est. Files (modify/create) | Skills | Status |
|---|-------|---------------------------|---------------------------|--------|--------|
| 1 | Supervisor driver: unattended INIT park, Phase 3 marker check, `--skip-test-guard` | AC1, AC2, AC3, AC4, AC8 (Supervisor half), AC10, AC11 (a, b, e), AC12 | 8 modify, 1 create (golden dir) | `skills/unit-testing/SKILL.md`, `skills/error-handling/SKILL.md` | LAUNCHABLE |
| 2 | review-heal driver arm + detached-dispatcher refusal | AC5, AC6, AC7, AC8 (review-heal half), AC11 (c, d) | 8 modify | `skills/unit-testing/SKILL.md`, `skills/review-heal/SKILL.md` | LAUNCHABLE |
| 3 | `/automate` + `/autonomous` forward `--skip-test-guard` | AC9 | 9 modify, 1 create | `skills/unit-testing/SKILL.md`, `skills/automate-loop/SKILL.md` | LAUNCHABLE |
| 4 | Shared guard contract, budgets, capabilities, evidence, changelog | AC13, AC14 | 4 modify, 2 create | `skills/ci-cd/SKILL.md` | BLOCKED (by #1, #2, #3) |

**Per-subtask work (the checklist each worker satisfies):**

- **Subtask 1:** (`skipped_by_flag` is a Decisions Log record only; the sidecar `guard_armed` keeps `failed: <reason>` — see `## Closed enumerations touched`.) In `sn_init`, after the arm: unattended (sidecar `flags.non_interactive`, or `LOOMWRIGHT_PHASE_DIR` non-empty at `--job`), a failed arm, and no `flags.skip_test_guard` ⇒ keep every op of today's INIT Context-Keeper spawn (the `guard_armed: failed: …` record included), then park `failed` / `test_guard_unarmed` with the brief in `failed/` and nothing acquired. `--skip-test-guard` ⇒ record `guard_armed: skipped_by_flag` (with the failure reason) and proceed. In `sn_execute` and `sn_execute_resume`, before the spawn, for an unattended run without the flag: re-run the arm (same command and seam as INIT), read `sn_test_guard`, and on `unarmed (…)` record the decision and park `checkpoint` / `test_guard_unarmed`. Mirror the contract in `agents/supervisor.md` (INIT stanza, flag table, failure list), `commands/supervisor.md` (frontmatter `flags`, flag row, the "Entry (Phase 0)" flag list, and the `--sdk-runner` row's forward-set sentence `stays exactly four flags`, made count-free), `skills/supervisor-config/SKILL.md` steps 6–7, `docs/supervisor-legacy-phases.md` step 7 (legacy path keeps record-and-proceed; say the driver differs), `docs/result-schemas/supervisor-result.md`, and `docs/loop-inventory/supervisor.md`, where SV-269's "(forward set is four flags)" becomes count-free. The new golden case, the AC2/AC4/AC8/AC10 cases, mutants a/b/e and the AC12 grep go in the test.
- **Subtask 2:** In `rh_start`, after the claim and before `fix-floor.sh resolve`'s result opens a round: run `guard-arm.sh arm review-heal` through a new `RH_GUARD_CMD`-style seam. Failed + `LOOMWRIGHT_PHASE_DIR` non-empty + no `--skip-test-guard` ⇒ `rh_escalate_to test_guard_unarmed other 0 "test_guard_unarmed: <reason> — …"`, with `test_guard_unarmed: <reason>` leading `summary`, plus the PR comment and notification the `fix_floor_invalid` path already gets. Failed otherwise ⇒ record `guard_armed: failed: …` and proceed. Flag ⇒ `guard_armed: skipped_by_flag`. In `dispatch-pr-review.sh`, move the OTEL leaf + pre-arm before the marker write, then on a non-zero arm: teardown (salvage, worktree, lock), log `refused: test_guard_unarmed (<reason>)`, best-effort notify, `exit 0`. Update `skills/review-heal/SKILL.md`'s loop-entry arm paragraph (the default loop's prose arm follows the same unattended rule), `commands/review-pr.md` (frontmatter + flag row + the "driver runs the drain" flag list), `docs/result-schemas/review-heal-next-step.md`, and `docs/loop-inventory/review-heal.md` (RH-037 and any row for edited prose).
- **Subtask 3:** Parse `--skip-test-guard` in `automate-next-step.sh`, persist it for the run as `--cheap` is persisted (CLI-written only), and append it at every invocation site listed in the touched-file invariants. Add the part `test-automate-next-step.d/20-skip-test-guard.sh` and register it in `TNS_PARTS`, `TNS_GROUPS` and a `pg_want` line. Add `--skip-test-guard` to `commands/automate.md` and `commands/autonomous.md` (frontmatter + flag rows), and add one row to `skills/autonomous-loop/SKILL.md`'s `/supervisor` forward-set table plus `[--skip-test-guard]` to its EXECUTE step 1 invocation template. Make every "exactly four flags" restatement count-free (SKILL.md's forward-set line and Launch Pad forward paragraph, `commands/autonomous.md` `--cheap` interaction note, `test-non-interactive-gates-seam.sh`'s two count pins (its third pin, on the `--cheap` note's phrases, keeps passing), `docs/loop-inventory/launch-pad-autonomous.md` LP-325/362/480). Add the one `docs/result-schemas/autonomous-run.md` sentence.
- **Subtask 4:** `docs/HOOKS.md` §"Guard contract" "Arm points" paragraph: name the three driver arm points, the unattended rule per driver, `--skip-test-guard` as the only override, that `LOOMWRIGHT_ALLOW_GATE_CONFIG_EDITS` does not satisfy the gate, and correct the "already covered by the Supervisor's own marker from the same session" claim (true only under `--inline-phases`; the fresh drain phase is armed by `review-heal-next-step.sh start`). Re-measure and raise the edited prompts' entries in `docs/prompt-token-budgets.json` and their mirror rows in `ARCHITECTURE_CONTRACTS.md` §"Prompt Token Budgets" only where `check-token-budget.sh` needs it. Regenerate `loomwright/capabilities.json` with `bash loomwright/scripts/build-capabilities.sh`. Write `changelog.d/unattended-runs-refuse-unarmed-test-guard.md` (incident history goes here, never in a prompt). Run Validation 3 live in a scratch sandbox and commit `docs/evidence/unattended-runs-refuse-unarmed-test-guard.md` (AC13). State the `--inline-phases` lane assumption (attended when neither `--non-interactive` nor `LOOMWRIGHT_PHASE_DIR` is set) and the lane-propagation limit of the `/automate` flag in the evidence file. Then run `bash scripts/ci-local.sh --affected`.

### Subtask Contracts

```yaml
# Subtask 1 — Supervisor driver (LAUNCHABLE)
provides:
  - {kind: "file", path: "loomwright/scripts/supervisor-next-step.sh"}
  - {kind: "symbol", path: "loomwright/scripts/supervisor-next-step.sh", name: "test_guard_unarmed"}
  - {kind: "symbol", path: "loomwright/scripts/supervisor-next-step.sh", name: "skip_test_guard"}
  - {kind: "symbol", path: "loomwright/scripts/supervisor-next-step.sh", name: "guard_armed: skipped_by_flag"}
  - {kind: "file", path: "loomwright/scripts/fixtures/supervisor-golden/init-test-guard-unarmed-park/expected.out"}
  - {kind: "symbol", path: "loomwright/scripts/test-supervisor-next-step.sh", name: "init-test-guard-unarmed-park"}
  - {kind: "symbol", path: "loomwright/commands/supervisor.md", name: "--skip-test-guard"}
  - {kind: "symbol", path: "loomwright/docs/result-schemas/supervisor-result.md", name: "test_guard_unarmed"}
requires: []
lanes:
  - "loomwright/scripts/supervisor-next-step.sh"
  - "loomwright/scripts/test-supervisor-next-step.sh"
  - "loomwright/scripts/fixtures/supervisor-golden/init-test-guard-unarmed-park/**"
  - "loomwright/agents/supervisor.md"
  - "loomwright/commands/supervisor.md"
  - "loomwright/skills/supervisor-config/SKILL.md"
  - "loomwright/docs/supervisor-legacy-phases.md"
  - "loomwright/docs/result-schemas/supervisor-result.md"
  - "loomwright/docs/loop-inventory/supervisor.md"
external_requires:
  - "jq on PATH (the driver already requires it)"

# Subtask 2 — review-heal driver + detached dispatcher (LAUNCHABLE)
provides:
  - {kind: "symbol", path: "loomwright/scripts/review-heal-next-step.sh", name: "test_guard_unarmed"}
  - {kind: "symbol", path: "loomwright/scripts/review-heal-next-step.sh", name: "--skip-test-guard"}
  - {kind: "symbol", path: "loomwright/scripts/review-heal-next-step.sh", name: "guard-arm.sh"}
  - {kind: "symbol", path: "loomwright/scripts/dispatch-pr-review.sh", name: "refused: test_guard_unarmed"}
  - {kind: "symbol", path: "loomwright/scripts/test-review-heal-next-step.sh", name: "test_guard_unarmed"}
  - {kind: "symbol", path: "loomwright/scripts/test-dispatch-pr-review.sh", name: "test_guard_unarmed"}
  - {kind: "symbol", path: "loomwright/commands/review-pr.md", name: "--skip-test-guard"}
requires: []
lanes:
  - "loomwright/scripts/review-heal-next-step.sh"
  - "loomwright/scripts/test-review-heal-next-step.sh"
  - "loomwright/scripts/dispatch-pr-review.sh"
  - "loomwright/scripts/test-dispatch-pr-review.sh"
  - "loomwright/skills/review-heal/SKILL.md"
  - "loomwright/commands/review-pr.md"
  - "loomwright/docs/result-schemas/review-heal-next-step.md"
  - "loomwright/docs/loop-inventory/review-heal.md"
external_requires:
  - "git worktree (the dispatcher test builds a real repo; no network)"

# Subtask 3 — /automate + /autonomous forwarding (LAUNCHABLE)
provides:
  - {kind: "file", path: "loomwright/scripts/test-automate-next-step.d/20-skip-test-guard.sh"}
  - {kind: "symbol", path: "loomwright/scripts/automate-next-step.sh", name: "--skip-test-guard"}
  - {kind: "symbol", path: "loomwright/scripts/test-automate-next-step.sh", name: "20-skip-test-guard"}
  - {kind: "symbol", path: "loomwright/skills/autonomous-loop/SKILL.md", name: "--skip-test-guard"}
  - {kind: "symbol", path: "loomwright/commands/automate.md", name: "--skip-test-guard"}
  - {kind: "symbol", path: "loomwright/commands/autonomous.md", name: "--skip-test-guard"}
requires: []
lanes:
  - "loomwright/scripts/automate-next-step.sh"
  - "loomwright/scripts/test-automate-next-step.sh"
  - "loomwright/scripts/test-automate-next-step.d/20-skip-test-guard.sh"
  - "loomwright/commands/automate.md"
  - "loomwright/commands/autonomous.md"
  - "loomwright/skills/autonomous-loop/SKILL.md"
  - "loomwright/docs/result-schemas/autonomous-run.md"
  - "loomwright/scripts/test-non-interactive-gates-seam.sh"
  - "loomwright/docs/loop-inventory/launch-pad-autonomous.md"
  - "loomwright/docs/loop-inventory/automate-loop.md"
external_requires: []

# Subtask 4 — shared contract, budgets, capabilities, evidence, changelog (BLOCKED by #1, #2, #3)
provides:
  - {kind: "symbol", path: "loomwright/docs/HOOKS.md", name: "test_guard_unarmed"}
  - {kind: "symbol", path: "loomwright/docs/HOOKS.md", name: "--skip-test-guard"}
  - {kind: "symbol", path: "loomwright/capabilities.json", name: "--skip-test-guard"}
  - {kind: "file", path: "changelog.d/unattended-runs-refuse-unarmed-test-guard.md"}
  - {kind: "file", path: "docs/evidence/unattended-runs-refuse-unarmed-test-guard.md"}
  - {kind: "symbol", path: "docs/evidence/unattended-runs-refuse-unarmed-test-guard.md", name: "Verdict: PASS for 07-unattended-runs-refuse-to-continue-with-the-test-integrity-guard-unarmed Validation 3"}
requires:
  - {from: "1", kind: "symbol", path: "loomwright/scripts/supervisor-next-step.sh", name: "test_guard_unarmed"}
  - {from: "1", kind: "symbol", path: "loomwright/commands/supervisor.md", name: "--skip-test-guard"}
  - {from: "2", kind: "symbol", path: "loomwright/scripts/review-heal-next-step.sh", name: "test_guard_unarmed"}
  - {from: "2", kind: "symbol", path: "loomwright/commands/review-pr.md", name: "--skip-test-guard"}
  - {from: "3", kind: "symbol", path: "loomwright/commands/automate.md", name: "--skip-test-guard"}
  - {from: "3", kind: "symbol", path: "loomwright/commands/autonomous.md", name: "--skip-test-guard"}
lanes:
  - "loomwright/docs/HOOKS.md"
  - "loomwright/docs/ARCHITECTURE_CONTRACTS.md"
  - "loomwright/docs/prompt-token-budgets.json"
  - "loomwright/capabilities.json"
  - "changelog.d/unattended-runs-refuse-unarmed-test-guard.md"
  - "docs/evidence/unattended-runs-refuse-unarmed-test-guard.md"
external_requires:
  - "a headless `claude -p` for Validation 3, run in a scratch sandbox repo with the inherited LOOMWRIGHT_PHASE_DIR / LOOMWRIGHT_HOST_MODE / run-lock env removed (env -u)"
```

## Context Pack

### Pack 1
- check: bash loomwright/scripts/test-supervisor-next-step.sh
- loomwright/scripts/supervisor-next-step.sh:168-200 — flag parsing (`F_SKIP_PF` pattern for `--skip-test-guard`)
- loomwright/scripts/supervisor-next-step.sh:374-469 — `sn_init`, the step-7 arm and the INIT Context-Keeper ops
- loomwright/scripts/supervisor-next-step.sh:582-587 — `sn_preflight_fail_closed`, the fail-closed park + `failed/` precedent
- loomwright/scripts/supervisor-next-step.sh:673-699 — `sn_execute`, where the pre-spawn marker check goes
- loomwright/scripts/supervisor-next-step.sh:731-744 — `sn_ck_stop` / `sn_stop`, record-then-park
- loomwright/scripts/supervisor-next-step.sh:882-894 — `sn_execute_resume`, the second pre-spawn site
- loomwright/scripts/supervisor-next-step.sh:1275-1321 — `sn_test_guard`, the marker read to reuse
- loomwright/scripts/supervisor-next-step.sh:1343-1370 — `sn_dispatch` case arms
- loomwright/scripts/supervisor-next-step.sh:1383-1392 — the `--job` sidecar seed (`flags` object)
- loomwright/scripts/test-supervisor-next-step.sh:1-105 — case layout, legs, mutant rules
- loomwright/scripts/test-supervisor-next-step.sh:120 — `REQUIRED_CASES`
- loomwright/scripts/test-supervisor-next-step.sh:200-210 — per-case env scrub and the guard recorder
- loomwright/scripts/test-supervisor-next-step.sh:710-720 — B6, the attended failed-arm case that must stay green

### Pack 2
- check: bash loomwright/scripts/test-review-heal-next-step.sh && bash loomwright/scripts/test-dispatch-pr-review.sh
- loomwright/scripts/review-heal-next-step.sh:236-300 — `--start drain` run flags
- loomwright/scripts/review-heal-next-step.sh:454-461 — the `RH_*_CMD` stub-seam idiom
- loomwright/scripts/review-heal-next-step.sh:522-527 — `rh_escalate_to`
- loomwright/scripts/review-heal-next-step.sh:620-645 — `rh_start` and the `fix_floor_invalid` precedent
- loomwright/scripts/review-heal-next-step.sh:1350-1380 — `rh_escalate`, cause `other`
- loomwright/scripts/review-heal-next-step.sh:1544-1567 — `rh_dispatch` arms
- loomwright/scripts/test-review-heal-next-step.sh:1-60 — legs G/I/A/S/E/D/R
- loomwright/scripts/test-review-heal-next-step.sh:275-296 — per-case env scrub
- loomwright/scripts/dispatch-pr-review.sh:562-575 — notify/webhook bins and the pre-arm rationale
- loomwright/scripts/dispatch-pr-review.sh:895-930 — header-write teardown and the step-⑥ marker write
- loomwright/scripts/dispatch-pr-review.sh:1150-1172 — the OTEL leaf, pre-arm and launch
- loomwright/skills/review-heal/SKILL.md:119-128 — `fix_floor_invalid` stop and the loop-entry arm paragraph

### Pack 3
- check: bash loomwright/scripts/test-automate-next-step.sh --part 20-skip-test-guard && bash loomwright/scripts/test-non-interactive-gates-seam.sh
- loomwright/scripts/automate-next-step.sh:4198-4240 — `ns_cheap` and its durable write, the persistence pattern
- loomwright/scripts/automate-next-step.sh:4378-4425 — Supervisor fresh / inline `--continue` / `/autonomous` invocations
- loomwright/scripts/automate-next-step.sh:4745-4768 — owned drain fresh + inline invocations
- loomwright/scripts/automate-next-step.sh:5175-5178 — a fix-now re-drain invocation (also 2805-2810, 3117-3121, 3248-3252, 5264-5267, 5776-5779)
- loomwright/scripts/test-automate-next-step.sh:290-291 — `TNS_PARTS` / `TNS_GROUPS`
- loomwright/scripts/test-automate-next-step.sh:3421-3428 — `pg_want` part lines
- loomwright/scripts/test-automate-next-step.d/14-cheap-persist.sh:1-20 — the closest part to copy
- loomwright/skills/autonomous-loop/SKILL.md:261-270 — the `/supervisor` forward-set table
- loomwright/commands/autonomous.md:45-47 — the forward-set interaction notes
- loomwright/scripts/test-non-interactive-gates-seam.sh:320-330 — the four-flag pin

### Pack 4
- check: bash scripts/ci-local.sh --affected
- loomwright/docs/HOOKS.md:63-80 — §"Guard contract", the arm-points paragraph to rewrite
- loomwright/docs/prompt-token-budgets.json:1-83 — per-file budgets
- loomwright/docs/CAPABILITIES_CONTRACT.md:9-11 — regenerate, never hand-edit

## Parallelism Analysis

### Dependency Graph
```
Subtask 1 ──┐
Subtask 2 ──┼──→ Subtask 4
Subtask 3 ──┘
```

### File Overlap Matrix

| Group A | Group B | Overlapping Files | Serialize? |
|---------|---------|-------------------|------------|
| Subtask 1 | Subtask 2 | none | NO |
| Subtask 1 | Subtask 3 | none | NO |
| Subtask 2 | Subtask 3 | none | NO |
| Subtask 4 | Subtasks 1–3 | none (4 reads their outputs: budgets, capabilities, HOOKS) | YES (dependency, not overlap) |

### Batch Plan
- **Batch 1:** Subtask 1, Subtask 2, Subtask 3 (parallel — empty `requires`, disjoint lanes)
- **Batch 2:** Subtask 4 (after 1, 2, 3)
- **Recommended workers:** 3
- **Estimated batches:** 2

### File Impact Map

| Group | Files to Modify (lines at base) | Files to Create | Confidence |
|-------|----------------|-----------------|------------|
| 1 Supervisor | `loomwright/scripts/supervisor-next-step.sh` (1447 — the driver is the single authority for its steps; the gate reuses `sn_test_guard`/`sn_ck_stop`/`sn_job_fail` in place), `loomwright/scripts/test-supervisor-next-step.sh` (1471 — its golden registry, legs and mutant gate live here), `loomwright/agents/supervisor.md` (666 — the INIT/Phase 3 stanzas this gate amends), `loomwright/commands/supervisor.md` (244), `loomwright/skills/supervisor-config/SKILL.md` (93), `loomwright/docs/supervisor-legacy-phases.md` (370), `loomwright/docs/result-schemas/supervisor-result.md` (239), `loomwright/docs/loop-inventory/supervisor.md` (1346 — the inventory table is one file by contract) | `loomwright/scripts/fixtures/supervisor-golden/init-test-guard-unarmed-park/` (source, input/, next-step.results, expected/, expected.out) | HIGH |
| 2 review-heal | `loomwright/scripts/review-heal-next-step.sh` (1729 — `rh_start` is the one home of pre-loop refusals), `loomwright/scripts/test-review-heal-next-step.sh` (399), `loomwright/scripts/dispatch-pr-review.sh` (1172 — the pre-arm already lives here; the refusal reuses its own teardown), `loomwright/scripts/test-dispatch-pr-review.sh` (2312 — the dispatcher's one suite with the stub-claude harness), `loomwright/skills/review-heal/SKILL.md` (612 — the loop-entry arm paragraph is amended in place), `loomwright/commands/review-pr.md` (91), `loomwright/docs/result-schemas/review-heal-next-step.md` (115), `loomwright/docs/loop-inventory/review-heal.md` (424) | — | HIGH |
| 3 forwarding | `loomwright/scripts/automate-next-step.sh` (6742 — the flag must sit beside `ns_cheap`, whose persistence it mirrors, and the eleven append sites are here), `loomwright/scripts/test-automate-next-step.sh` (3444 — registry lines only; the cases go in a CREATE part), `loomwright/commands/automate.md` (139), `loomwright/commands/autonomous.md` (136), `loomwright/skills/autonomous-loop/SKILL.md` (435), `loomwright/docs/result-schemas/autonomous-run.md` (268), `loomwright/scripts/test-non-interactive-gates-seam.sh` (457; scope widening), `loomwright/docs/loop-inventory/launch-pad-autonomous.md` (1016 — the inventory table is one file by contract; scope widening), `loomwright/docs/loop-inventory/automate-loop.md` (846 — the inventory table is one file by contract; scope widening, MEDIUM) | `loomwright/scripts/test-automate-next-step.d/20-skip-test-guard.sh` | HIGH (MEDIUM for `automate-loop.md`) |
| 4 shared | `loomwright/docs/HOOKS.md` (160), `loomwright/docs/ARCHITECTURE_CONTRACTS.md` (1072 — budget mirror rows only, edited in place), `loomwright/docs/prompt-token-budgets.json` (83), `loomwright/capabilities.json` (2807 — generated, never hand-edited; scope widening) | `changelog.d/unattended-runs-refuse-unarmed-test-guard.md`, `docs/evidence/unattended-runs-refuse-unarmed-test-guard.md` (scope widening) | HIGH |

> **Validator-owned surfaces:** `check-doc-currency.sh`, `check-token-budget.sh`, `test-loop-inventory.sh`, `build-capabilities.sh --check` and `test-citation-drift.sh` scan the edited prompts and docs. Their owned files (`prompt-token-budgets.json`, `ARCHITECTURE_CONTRACTS.md` budget rows, the loop inventories, `capabilities.json`) are in the map above.

**No extract row:** the only marker reader is `sn_test_guard` (one copy). The review-heal driver needs only the arm's exit code (AC5/AC6), so no helper is copied into a second file.

**Total estimated files:** 29 modify + 4 create (one a fixture directory)

## Skill References

| Subtask | Skills |
|---------|--------|
| 1 | `skills/unit-testing/SKILL.md`, `skills/error-handling/SKILL.md` |
| 2 | `skills/unit-testing/SKILL.md`, `skills/review-heal/SKILL.md` |
| 3 | `skills/unit-testing/SKILL.md`, `skills/automate-loop/SKILL.md` |
| 4 | `skills/ci-cd/SKILL.md` |

## Risk Assessment

| Risk | Impact | Mitigation |
|------|--------|------------|
| Feasibility (Phase 2.5): ~31 files across three drivers, more than one worker's context | MEDIUM | Split `context-bound` into 3 lane-disjoint driver subtasks + 1 docs/release subtask |
| Feasibility (Phase 2.5): the plan needs 5 paths outside the requirement's Touches (`capabilities.json`, the seam test, two loop inventories, the evidence file) | MEDIUM | Listed in `## Scope widening` with `decision: pending-coordinator` for the coordinator's re-gate |
| The test suites run inside `/automate` phase sessions, which export `LOOMWRIGHT_PHASE_DIR`. Without an unset, every existing failing-arm case turns "unattended" and parks | HIGH | Each of the three suites unsets `LOOMWRIGHT_PHASE_DIR` (and the Supervisor suite `LOOMWRIGHT_ALLOW_GATE_CONFIG_EDITS`) in its per-case scrub. A case that wants it sets it explicitly |
| review-heal goldens churn: running a real `guard-arm.sh` in leg G (no `CLAUDE_CODE_SESSION_ID`) fails every arm and changes every `expected.*` | HIGH | A `RH_*_CMD`-style arm seam stubbed to succeed in leg G. A successful arm writes the sidecar only, so the instruction stream and `fixtures/review-heal-golden/*` stay byte-identical (AC6) |
| Dispatcher marker order: the durable marker (⑥) is written before today's pre-arm, so a refusal would leave a marker that blocks the next dispatch | HIGH | Move the OTEL leaf + pre-arm before ⑥, keeping their relative order. The AC7 leg asserts no marker, no worktree and no lock after the refusal |
| More parks on hosts where arming fails for an environmental reason (no `jq`, an unwritable guard dir) | MEDIUM | The park names the reason, and `--skip-test-guard` is the explicit escape |
| Honest limit: the existing test seams (`SUPERVISOR_NEXT_STEP_GUARD_CMD`, the new review-heal seam) can make an arm "succeed" without a marker | MEDIUM | The Supervisor's Phase 3 marker read (AC4) still parks on a missing marker. Name the seam limit in HOOKS.md's honest limits; AC12's grep covers only the skip names |
| Lane `--inline-phases` gap: a lane running Supervisor in its own session with neither `--non-interactive` nor `LOOMWRIGHT_PHASE_DIR` counts as attended | MEDIUM | Confirm and state it in the evidence file + PR (requirement Assumption 3). Closing it needs a `launch.sh` lane signal, which is out of scope |
| `/automate --skip-test-guard` inside a `--parallel` lane: `ns_cheap`'s lane branch reads only `lane.json`, and `lane-create` is out of scope | MEDIUM | Inside a lane, read the flag from the lane session's own command line (touched-file invariant for `automate-next-step.sh`) and state the lane-propagation limit in the PR. No config/env form (AC12) |
| Mirror drift across HOOKS.md, supervisor-config, review-heal SKILL, legacy phases and the loop inventories | MEDIUM | Each owning subtask edits its mirrors in the same change. `test-loop-inventory.sh` and the leg-D doc mirrors catch row drift |
| Prompt growth past declared token budgets | LOW | Subtask 4 re-measures and raises entries (+ the ARCHITECTURE_CONTRACTS mirror rows) only as `check-token-budget.sh` requires. Incident history goes in the changelog fragment only (`check-prompt-history-refs.sh`) |
| Item 08 (config integrity) also edits `sn_init` | LOW | The requirement serializes the two stories. This brief does not touch item 08's scope |

## Configuration
- **Workers:** 3
- **Mode:** parallel
- **Estimated batches:** 2
- **Base Branch:** main
- **Split reason:** context-bound

## Handoff
```
/supervisor job: .supervisor/jobs/pending/2026-12-22-unattended-runs-refuse-unarmed-test-guard.md
```

## Outcome
- **Status:** completed_with_escalation
- **Completed:** 2026-12-22T17:35:00Z
- **PR:** https://github.com/vikashruhilgit/loomwright/pull/1286
- **Branch:** feature/unattended-runs-refuse-unarmed-test-guard
- **Files changed:** 47
- **Heal loop ran:** true
- **Heal decision:** ESCALATED
- **Heal iterations:** 2
- **Heal reason:** needs_human
- **Heal remaining issues:** 1
- **Red team advisory:** disabled
- **Until-mergeable dispatched:** false
- **Test guard:** armed
- **Summary:** Unattended Supervisor / --until-mergeable drain / detached-drain runs whose test-integrity guard failed to arm now stop with test_guard_unarmed; --skip-test-guard is the only override, forwarded by /automate and /autonomous. Phase 4.5 fixed two MEDIUM findings (ca11ec2e: the Phase 3 stop now parks failed instead of a --continue-resumable checkpoint, and host-mode not_applicable is treated consistently) and one doc-limit finding (13c70b95). It escalated on one owner ruling: AC4 says the Phase 3 park is `checkpoint`; the code now parks `failed`.

## Not verified
- **bash scripts/ci-local.sh --affected** — not run by the worker itself; later passed in subtask 4 and after each fix (subtask 3)
- **/review-pr and /supervisor accepting the flag (Subtasks 1, 2)** — not exercised from subtask 3's lane (subtask 3)
- **live /automate and /autonomous sessions** — suites only (subtask 3)
- **build-capabilities --check** — owned by subtask 4 (subtask 1)
- **docs/HOOKS.md guard contract** — owned by subtask 4 (subtask 1)
- **live headless AC13** — owned by subtask 4 (subtask 1)
- **detached drain with a real claude** — stub claude only (subtask 2)
- **default /review-pr loop prose arm** — no live run (subtask 2)
- **review-heal and dispatcher live runs** — suites only (subtask 4)
- **PR body link to evidence file** — written at FINALIZE (subtask 4)
