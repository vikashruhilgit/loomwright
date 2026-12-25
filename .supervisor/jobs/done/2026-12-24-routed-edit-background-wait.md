# Supervisor Job: A routed edit runs in the background and is waited on, with a configurable time limit

## Environment
- **Project:** loomwright (lane checkout `automate-2026-12-17-202218/L32`)
- **CLAUDE.md:** ✓ Found (fresh)
- **Git:** clean (0 files), branch: main
- **GitHub CLI:** ✓ Authenticated
- **Blockers:** 0 | **Warnings:** 1 (the source requirement lives under the gitignored `.supervisor/`, so its provenance is unverified)
- **Source requirement:** .supervisor/requirements/2026-12-05-203001-routed-edit-runs-in-the-background-with-a-configurable-time-limit.md
- **Base commit:** b4b7072dd1dc8161f34ec523fe5e050d8c714df1

## Feasibility

| # | Check | Verdict | Detail |
|---|-------|---------|--------|
| 1 | Tech Stack Compatibility | GO | Bash 3.2 + BSD userland, the same shell stack `write-run.sh` already uses; detaching reuses the perl `setpgrp` / python3 fallback idiom of `launch-provider-cli.sh` (`_lpc_exec`). |
| 2 | Dependency Availability | GO | No new dependency. The dependency item `2026-12-05-203000-routed-write-seats-run-or-say-blocked-…` is merged on `origin/main` (41619e2e, released in v18.9.0). |
| 3 | Architecture Fit | GO | Mirrors the existing "call again" contract of `scripts/ci-local.sh --wait` (exit 3 = still running) and the run-root config lookup of `resolve-routing.sh` (`lw_run_root`). |
| 4 | Scope vs Supervisor Capability | GO | One subtask: 8 modify + 2 create files, est. ~600–750 changed lines (under the context-bound bound). |
| 5 | Hard Blockers | CAUTION | The Execute Manager's poll loop has a 60-call budget with a 30 s back-off cap (`agents/execute-manager.md`, `poll_interval = min(poll_interval * 2, 30000)` and `if tool_calls >= 55:`). A routed Parallel-path worker that now waits up to 1800–3600 s on its provider can make the EM spend ~60–120 polls on that one worker, so the requirement's "the Execute Manager's poll loop is unaffected" premise is not true as stated. `agents/execute-manager.md` is outside Touches; this item measures and records it, it does not change the EM. Also: the evidence file `docs/evidence/routed-edit-background-wait.md` is outside Touches (Phase 6 `## Scope widening`). |

**Overall Verdict:** CAUTION

## Task
**Goal:** Give `write-run.sh` a `--start` / `--wait` split so a routed write seat's provider edit runs in a detached runner for an owner-configurable time (default 1800 s, hard maximum 3600 s), while the calling Claude task waits on it in a loop of bounded `--wait` calls; the blocking single-call mode stays as it is.

**Problem Statement:**
An owner routing a write seat (worker, heal_fix, drain_fix) to another AI CLI needs the routed edit to run for as long as the owner allows, because a slower provider (Grok 4.7 hit `write_timeout` at the 480 s clamp on every real attempt in the 2026-12-05 A/B) is cut off by how a single Bash tool call is shaped, not by any owner choice.
Currently, `write-run.sh` runs launch, wait, kill and restore inside ONE Bash call made with `timeout: 600000`, so its CLI bound `LOOMWRIGHT_WRITE_CLI_TIMEOUT` defaults to 420 s and is clamped to 480 s, and no config key exists. This causes every slow-provider edit to end `write_timeout`.
Success looks like a routed edit that runs up to the configured limit in a detached runner which owns the whole post-launch path (bound, TERM→KILL, fingerprint, protected-path judge, restore), survives its caller, and is reached by `--wait` calls of at most 570 s each.

## Design decisions
- decision: how a routed edit outlives one Bash tool call's 600 s cap (trigger T5 — a background-run-and-poll mechanism the harness partly provides)
  chosen: a detached runner inside `write-run.sh` (`--start` re-enters the script's own blocking mode in its own process group via the `_lpc_exec`-style perl `setpgrp` / python3 fallback; `--wait` polls the `--out` file with the `scripts/ci-local.sh --wait` exit-3 "call again" contract) — axes: stack yes, manifest yes, blast radius yes, test cost yes (the stub harness in `test-write-run.sh` covers it), reversibility yes
  rejected: the harness's Bash `run_in_background` around today's blocking call — it is tied to the calling session, so a routed worker / fix task / headless drain that ends or is killed takes the edit and its restore with it, which AC4 forbids (blast radius partial), and the stub suite cannot exercise harness behaviour (test cost no)
  rejected: a new shared detach library under `loomwright/scripts/` — a new module outside Touches for one caller (blast radius no, reversibility partial)
  evidence: `scripts/ci-local.sh` ("`--wait` … STILL-RUNNING … exit 3: call it again"); `loomwright/scripts/adapters/providers/launch-provider-cli.sh` `_lpc_exec` (`exec perl -e 'setpgrp; exec { $ARGV[0] } @ARGV or exit 127'`); the requirement's AC "surviving the caller's Bash call and the caller's exit"
  revisit when: the harness offers a background task that outlives the spawning subagent and is observable from a later session, or a second script needs the same detach-and-wait shape (then extract a shared lib)
  status: confirmed

## Acceptance Criteria
- [ ] AC1 — Given a worktree that passes every pre-launch refusal, when `write-run.sh --start` is run with today's write-mode flags, then it runs the same pre-launch refusals in the same order (a refusal still answers at once in the `--out` file, with no CLI started), otherwise starts the launch-wait-restore in a detached runner (its own process group, surviving the caller's Bash call and the caller's exit) and returns at once with `{"write_status":"running","run_id":"…"}` in `--out`, exit 0.
- [ ] AC2 — Given a started run, when `write-run.sh --wait --out <json> [--max-wait <s>]` is called, then it blocks up to `--max-wait` seconds (default 540; never above 570; an empty / non-numeric / zero value falls back to 540) and exits 0 with the final result in `--out`, or exits 3 with `write_status: running` still there — the same "call again" contract as `scripts/ci-local.sh --wait`; a usage error stays exit 2.
- [ ] AC3 — Given the detached path, when its CLI bound is resolved, then it reads `.supervisor/config.json` key `write_cli_timeout_seconds` (a positive integer) from the run root (`run-root.sh`'s `lw_run_root`, as `resolve-routing.sh` resolves it, falling back to the checkout itself), overridden by `LOOMWRIGHT_WRITE_CLI_TIMEOUT`; default 1800 s, clamped to a hard maximum of 3600 s; an invalid value (empty, non-numeric, zero, unparsable config) falls back to the default; the 480 s clamp does not apply on the detached path.
- [ ] AC4 — Given a running detached launch, when the caller dies or is killed (its shell SIGKILLed mid-`--wait`), then the runner still owns and runs the whole post-launch path — the bound, the TERM→KILL of the provider's process group, the fingerprint check, the protected-path judge and the restore on every non-`ok` status — and writes its result to `--out`; the caller never restores a running launch.
- [ ] AC5 — Given a runner is live for a worktree, when `--start` is run again for the same worktree, then it refuses `write_launch_in_progress` (a pre-launch refusal: nothing started, tree untouched, `changed_files: []`).
- [ ] AC6 — Given a runner that died with no result written (its pid gone), when `--wait` reads it, then `--wait` stops any provider process group the runner recorded, restores the tree from the runner's saved pre-launch state and reports `write_failed` with `tree_restored: true`, or `write_git_tampered` with `tree_restored: false` when the restore cannot be verified; exit 0.
- [ ] AC7 — Given a caller that has not moved, when it runs today's blocking single-call form (same flags, no `--start`/`--wait`), then behaviour is unchanged: the same 420 s default and 480 s clamp, exit 0 on every outcome.
- [ ] AC8 — Given the routed-seat prose, when a routed task follows it, then `docs/PROVIDER_ROUTING.md` §"Edit-step procedure" step 3 prescribes `--start`, then a loop of `--wait` calls, each ONE Bash call under the 600 s cap, until exit 0 (and reading `running` is never a final `write_status`); `agents/worker.md` §"Routed write seat", the `heal_fix` seat paragraph in `skills/self-heal-advisory/SKILL.md` and the `drain_fix` seat paragraph in `skills/review-heal/SKILL.md` point to that loop and budget its tool calls.
- [ ] AC9 — Given the turn-budget requirement, then a committed evidence file `docs/evidence/routed-edit-background-wait.md` contains the measured cost in tool calls of the default (1800 s) and maximum (3600 s) limits (one `--start` plus the `--wait` calls observed or computed at `--max-wait` 540, with the restore slack stated), the Execute Manager poll-budget arithmetic for a Parallel-path routed worker (its 60-call budget and 30 s poll cap against those wait times, stating explicitly that the DEFAULT limit already exceeds it, and the follow-up it implies), and the PR body links to it.
- [ ] AC10 — Given `test-write-run.sh` (stub providers), then it pins: a stub running longer than one `--max-wait` finishes `ok` across two `--wait` calls; a hung stub under a short limit ends `write_timeout`, restored, reached through `--wait`; the caller's shell killed mid-wait leaves a runner that still restores (the tree is clean afterwards); `--start` twice → `write_launch_in_progress`; a killed runner → `--wait` reports it and the tree is restored; the config key read, the env override, the 1800 default and the 3600 clamp each pinned; the `--max-wait` default and 570 clamp pinned; and a mutant that restores the 480 clamp on the detached path turns the suite red.
- [ ] AC11 — Given the live validation step, then a committed evidence file `docs/evidence/routed-edit-background-wait.md` contains one real Grok 4.7 run (worker seat, `--start` + `--wait`) on a subtask of the size that timed out in the A/B (4 files), with the elapsed time and the final `write_status`, under the line `Verdict: PASS for 2026-12-05-203001-routed-edit-runs-in-the-background-with-a-configurable-time-limit Validation 2` above its fenced output (or, if the run could not be made, the exact reason and no Verdict line), and the PR body links to it.
- [ ] AC12 — Given the release rules, then `bash scripts/check-version-bump.sh` passes with a `changelog.d/routed-edit-background-wait.md` fragment (no hand-edited version file), `bash scripts/check-token-budget.sh` passes with the budget rows of every prompt that grew bumped in `loomwright/docs/prompt-token-budgets.json` and mirrored in `loomwright/docs/ARCHITECTURE_CONTRACTS.md` §"Prompt Token Budgets", and `bash scripts/ci-local.sh --affected` plus `bash loomwright/scripts/adapters/providers/test-write-run.sh` are green.

**Evidence rule:** AC9 and AC11 put their evidence in the one committed evidence file, never only in the PR body.

## Scope widening
- docs/evidence/routed-edit-background-wait.md
- accepted: LP-SCOPE 2026-12-24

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

**How this brief honours them:** the limits (1800 / 3600 / 540 / 570) live as constants plus their header §ENV text in `write-run.sh` only; `PROVIDER_ROUTING.md`, `worker.md` and the two seat paragraphs point to that header for the numbers and state the wait loop and its cost formula (calls = ⌈(limit + restore slack) / max-wait⌉) without restating the constants. The measured counts live in the evidence file. The `write_status` closed list stays in `write-run.sh`'s header (`PROVIDER_ROUTING.md` already points there: "it is not restated here").

## Executable Acceptance
- corpus-task: doc-currency-green
- corpus-task: version-consistent

## Touched-file invariants

> Grounded at base `b4b7072dd1dc8161f34ec523fe5e050d8c714df1`. Every worker re-checks the entries for the files in its lanes before hand-back.

- **`loomwright/scripts/adapters/providers/write-run.sh`** — keep: the fail-safe exit contract `exit 0 on EVERY outcome, 2 on a usage error only` for write, `--restore` and `--check-repo` modes and the blocking form (the header's OUTPUT line gains ONLY `--wait`'s exit 3), `set +e   # FAIL-SAFE beyond usage errors`, `Bash 3.2 compatible; no jq needed (the JSON is built here).` (config parsing may use `WRITE_JQ="${LOOMWRIGHT_JQ_BIN:-jq}"` and must fall back to the default when jq is missing), the pre-launch refusal order (`provider_unavailable` … `write_prompt_carries_code`, header "checked in this order") with `write_launch_in_progress` appended LAST so no existing refusal changes answer, the blocking mode's `WRITE_CLI_TIMEOUT_DEFAULT=420` / `WRITE_CLI_TIMEOUT_MAX=480`, the isolated-only launch `launch_provider_cli isolated`, the result builder `write_json()` (the ONE JSON writer; the runner writes `--out` atomically — temp file in the same dir, then `mv` — so a `--wait` never reads a half-written object), the evaluate-and-restore `finish_post_launch()` (the runner and the dead-runner recovery both reach it; never a second restore path), `trap cleanup EXIT`, and the shared-baseline registry (`reg_others_live`, `loomwright-write-runs/`); reuse: the O_EXCL lock idiom of `reg_lock` (`( set -C; : > "$REG_DIR/lock" )`, "never the `mkdir` command") for the per-worktree launch lock, and `launch-provider-cli.sh`'s `_lpc_exec` perl-`setpgrp`/python3 pattern for putting the runner in its own process group; mirror: `scripts/ci-local.sh`'s `--wait` contract (`STILL-RUNNING`, `exit 3`, "call --wait again"), and the run-root config lookup in `loomwright/scripts/resolve-routing.sh` (`RR_ROOT="$(lw_run_root "$REPO")"`); fired by: the routed worker / heal_fix / drain_fix tasks (the drain's allowlist rule `Bash(bash ${DRAIN_SCRIPT_DIR}/${s} *)` in `loomwright/scripts/dispatch-pr-review.sh` already admits any argument list), and `setup-providers.sh` / `setup-routing.sh` through `--check-repo` (unchanged); pinned by: `loomwright/scripts/adapters/providers/test-write-run.sh` (`==== K: the timeout default and the 480 clamp ====`, `O1 default timeout 420`), `test-write-run-otel.sh`, `loomwright/scripts/test-provider-cli-single-launcher.sh` (its `wrapped` rule reds a `perl`/`nohup`/`setsid` line that also carries a provider CLI variable such as `$PROVIDER_CLI_NAME` — the runner re-exec line must carry none), `loomwright/scripts/test-mkdir-lock-false-win.sh` (lock idiom), `loomwright/scripts/test-dispatch-pr-review.sh` (pins `adapters/providers/write-run.sh` by name in `DRAIN_SCRIPTS` / `DRAIN_WRITE_SCRIPTS`).
- **`loomwright/scripts/adapters/providers/test-write-run.sh`** — keep: `. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/../../hermetic-test-env.sh"`, `RESULT: 0 passed, 1 failed` result-line shape, every per-run name carrying `RUN_TAG`, the EXIT-trap removal of its own `provider-<name>.sh` entries, and the per-scenario baked stub (the launcher scrubs env, so a stub is never steered by an env var); reuse: `run_write`, `mkstub`, `reset_wt`, `tree_state`, `jfc`, `assert_eq`; new detached cases must reap every runner they start (kill its process group in the EXIT trap) so no runner outlives the suite, and must wait on the `--out` file / exit code, never on `pgrep -f` of a pattern in their own command line; the `.supervisor/config.json` used by the config-key cases must be ignored in the scratch repo (e.g. `.supervisor/` in `info/exclude`) or the launch reads `write_tree_dirty`.
- **`loomwright/docs/prompt-token-budgets.json`** — keep: the JSON shape `{"budget": N, "measured": N, "note": "…"}` per row; mirror: each changed row's twin in `loomwright/docs/ARCHITECTURE_CONTRACTS.md` §"Prompt Token Budgets" (e.g. `| \`worker\`            | 8347  | 7588¹ | 0 |`); pinned by: `scripts/check-token-budget.sh`.

## Closed enumerations touched

> Sibling grep at base `b4b7072dd1dc8161f34ec523fe5e050d8c714df1`: `grep -rnF 'write_tree_dirty' --exclude=CHANGELOG.md . | grep -v '^./.supervisor'` → 16 hits in 7 files.

- **`write_launch_in_progress`** (sibling: `write_tree_dirty`) and **`running`** (a non-final `write_status` that only `--start` writes and only `--wait` exit 3 leaves in place) — must be named in:
  - `loomwright/scripts/adapters/providers/write-run.sh` — the header's closed list (`write_status — a CLOSED enum owned by this header`): `write_launch_in_progress` joins "Pre-launch refusals … checked in this order" as the last entry; `running` gets its own line stating it is never final — extend.
  - `loomwright/docs/PROVIDER_ROUTING.md` — names two refusals for the operator and says the closed list "is `write-run.sh`'s header; it is not restated here" — no change to that list; step 3/4 of §"Edit-step procedure" say `running` is never final — extend (prose, not a list).
  - `loomwright/agents/worker.md` — names `write_tree_dirty` as one refusal in §"Routed write seat"; `routed_edit.write_status` is "from --out, or not_launched" — no change to the list; the routed worker must record the FINAL status, never `running` — extend (one clause).
  - `loomwright/scripts/test-result-validators.sh` — a fixture value in a `routed_edit` line — no change: `validate-worker-result.py` does not check `write_status` against an enum.
  - `loomwright/scripts/adapters/providers/test-write-run.sh` / `test-write-run-otel.sh` — assertions of existing refusals — no change for the sibling; `test-write-run.sh` gains the new pins (Pin mutations).
  - `loomwright/skills/async-orchestration/SKILL.md` — prose naming `write_tree_dirty` as the reason handover is off on a routed seat — no change: not a closed list.

## Pin mutations

The new constants and literals are prescribed so each row is machine-applicable: `WRITE_BG_TIMEOUT_DEFAULT=1800`, `WRITE_BG_TIMEOUT_MAX=3600`, `WRITE_WAIT_DEFAULT=540`, `WRITE_WAIT_MAX=570`, the one config read `.write_cli_timeout_seconds`, the refusal line `refuse "write_launch_in_progress"`, and the dead-runner recovery's `finish_post_launch "write_failed" "the detached runner died` (each appearing exactly once in code). The effective detached bound is observable through the existing test-only hatch `LOOMWRIGHT_WRITE_DEBUG_TIMEOUT_FILE`, and the effective `--max-wait` through a new test-only hatch `LOOMWRIGHT_WRITE_DEBUG_WAIT_FILE` (same "never read by a decision" rule).

| Pin | Mutation (one line, applied to the code the pin protects) |
|-----|-------------------------------------------------------------|
| `loomwright/scripts/adapters/providers/test-write-run.sh` — detached clamp (9999 → 3600; 3601 → 3600; 3600 stays; 481 stays 481) | flip `WRITE_BG_TIMEOUT_MAX=3600` → `WRITE_BG_TIMEOUT_MAX=480` in `loomwright/scripts/adapters/providers/write-run.sh` |
| `loomwright/scripts/adapters/providers/test-write-run.sh` — detached default 1800 (no env, no config; and abc / 0 / empty env) | flip `WRITE_BG_TIMEOUT_DEFAULT=1800` → `WRITE_BG_TIMEOUT_DEFAULT=420` in `loomwright/scripts/adapters/providers/write-run.sh` |
| `loomwright/scripts/adapters/providers/test-write-run.sh` — config key read (config 900, no env → 900) | flip `.write_cli_timeout_seconds` → `.write_cli_timeout_secondz` in `loomwright/scripts/adapters/providers/write-run.sh` |
| `loomwright/scripts/adapters/providers/test-write-run.sh` — env overrides config (config 900, env 1200 → 1200) | swap the precedence so the config value wins over a set `LOOMWRIGHT_WRITE_CLI_TIMEOUT` (reviewer-applied) |
| `loomwright/scripts/adapters/providers/test-write-run.sh` — `--max-wait` default 540 and clamp 570 (9999 → 570) | flip `WRITE_WAIT_MAX=570` → `WRITE_WAIT_MAX=9999` in `loomwright/scripts/adapters/providers/write-run.sh` |
| `loomwright/scripts/adapters/providers/test-write-run.sh` — `--start` twice → `write_launch_in_progress` | delete `refuse "write_launch_in_progress"` in `loomwright/scripts/adapters/providers/write-run.sh` |
| `loomwright/scripts/adapters/providers/test-write-run.sh` — killed runner → `--wait` reports `write_failed`, tree restored | delete `finish_post_launch "write_failed" "the detached runner died` in `loomwright/scripts/adapters/providers/write-run.sh` |
| `loomwright/scripts/adapters/providers/test-write-run.sh` — caller's shell killed mid-wait → runner still restores (`write_timeout`, tree clean) | make the runner share the caller's process group (drop the `setpgrp` re-exec of the runner; reviewer-applied) |
| `loomwright/scripts/adapters/providers/test-write-run.sh` — a stub running longer than one `--max-wait` finishes `ok` across two `--wait` calls (first call exits 3 with `running`, second exits 0 with `ok`) | make `--wait` exit 0 at its deadline with the `running` object still in `--out` (drop the exit-3 branch; reviewer-applied) |
| `loomwright/scripts/adapters/providers/test-write-run.sh` — a hung stub under a short detached limit ends `write_timeout`, tree restored, reached through `--wait` | make the runner write `ok` on `LPC_TIMED_OUT` instead of calling `finish_post_launch "write_timeout"` (reviewer-applied) |
| `loomwright/scripts/adapters/providers/test-write-run.sh` — `--max-wait` default 540 (no flag, and abc / 0 / empty) | flip `WRITE_WAIT_DEFAULT=540` → `WRITE_WAIT_DEFAULT=570` in `loomwright/scripts/adapters/providers/write-run.sh` |
| `loomwright/scripts/adapters/providers/test-write-run.sh` — blocking mode unchanged (K block: 9999 / 481 → 480, default 420) | flip `WRITE_CLI_TIMEOUT_MAX=480` → `WRITE_CLI_TIMEOUT_MAX=3600` in `loomwright/scripts/adapters/providers/write-run.sh` |

## Subtask Structure

| # | Title | Acceptance Criteria Subset | Est. Files (modify/create) | Skills | Status |
|---|-------|---------------------------|---------------------------|--------|--------|
| 1 | write-run.sh `--start`/`--wait` detached runner, config limit, routed-seat prose and tests | all | 8 modify, 2 create | `skills/unit-testing/SKILL.md`, `skills/error-handling/SKILL.md` | LAUNCHABLE |

### File Impact Map

| Group | Files to Modify (lines at base) | Files to Create | Confidence |
|-------|----------------|-----------------|------------|
| runner | `loomwright/scripts/adapters/providers/write-run.sh` (1165 — append: `--start` and the dead-runner recovery reuse this file's in-process refusal chain, `write_json`, `tree_restore` and `finish_post_launch`, and the runner is this script's own blocking mode re-entered, so a split would first need those exported into a lib — a refactor outside this item) | — | HIGH |
| tests | `loomwright/scripts/adapters/providers/test-write-run.sh` (656 — append: the scratch HOME / grant / linked-worktree harness and the `run_write`/`mkstub`/`reset_wt` helpers the new cases need live only here; a new suite would be a third copy of that harness beside `test-write-run-otel.sh`'s) | — | HIGH |
| prose | `loomwright/docs/PROVIDER_ROUTING.md` (189), `loomwright/agents/worker.md` (281), `loomwright/skills/self-heal-advisory/SKILL.md` (528 — append one clause to the `heal_fix` seat paragraph, the seat's one home), `loomwright/skills/review-heal/SKILL.md` (631 — append one clause to the `drain_fix` seat paragraph, the seat's one home; the clause goes OUTSIDE the quoted `Write seat:` prompt line, whose live copy is built in `loomwright/scripts/review-heal-next-step.sh` (`prompt_line:`) and already defers to `PROVIDER_ROUTING.md` §"Write seats", so neither copy changes). The `heal_fix` clause likewise goes outside its quoted `Write seat:` line. | — | HIGH |
| budgets | `loomwright/docs/prompt-token-budgets.json` (83), `loomwright/docs/ARCHITECTURE_CONTRACTS.md` (1076 — mirror rows of the budget table only, its one home) | — | MEDIUM (only rows whose prompt grows past its budget change) |
| release + evidence | — | `changelog.d/routed-edit-background-wait.md`, `docs/evidence/routed-edit-background-wait.md` | HIGH |

**Module layout (`skills/supervisor-readiness/SKILL.md` §"Module layout"):** new responsibilities and their one home — (a) `--start`/`--wait`/runner modes, the per-worktree launch lock, the detached bound and the dead-runner recovery → `write-run.sh` (append, reason above); (b) the new pins → `test-write-run.sh` (append, reason above); (c) the wait-loop procedure and its cost formula → `PROVIDER_ROUTING.md` §"Edit-step procedure" (the procedure's one home; the three seat homes point to it); (d) measured costs → the evidence file. No helper is copied by 2+ siblings: the O_EXCL lock and the setpgrp exec are reused in place (`reg_lock`, `_lpc_exec`), not copied — the runner re-exec may call a small local wrapper but must not paste `_lpc_exec`'s body a second time if `launch-provider-cli.sh` (already sourced) can be reused.

**Not changed (in Touches, no edit needed):** `loomwright/skills/async-orchestration/SKILL.md` (its worker `Write seat:` line already delegates to `PROVIDER_ROUTING.md` §"Write seats"), `loomwright/skills/supervisor-config/SKILL.md` (Phase 0 INIT never reads `write_cli_timeout_seconds`; `write-run.sh` reads it itself). If either turns out to restate the one-call shape, update it in the same change (house rule above).

## Subtask Contracts

```yaml
# Subtask 1
provides:
  - {kind: "symbol", path: "loomwright/scripts/adapters/providers/write-run.sh", name: "write_launch_in_progress"}
  - {kind: "symbol", path: "loomwright/scripts/adapters/providers/write-run.sh", name: "WRITE_BG_TIMEOUT_MAX=3600"}
  - {kind: "symbol", path: "loomwright/scripts/adapters/providers/write-run.sh", name: "WRITE_WAIT_MAX=570"}
  - {kind: "symbol", path: "loomwright/scripts/adapters/providers/write-run.sh", name: "write_cli_timeout_seconds"}
  - {kind: "symbol", path: "loomwright/scripts/adapters/providers/test-write-run.sh", name: "write_launch_in_progress"}
  - {kind: "symbol", path: "loomwright/docs/PROVIDER_ROUTING.md", name: "--wait"}
  - {kind: "symbol", path: "loomwright/agents/worker.md", name: "--wait"}
  - {kind: "file", path: "changelog.d/routed-edit-background-wait.md"}
  - {kind: "file", path: "docs/evidence/routed-edit-background-wait.md"}
requires: []
lanes:
  - "loomwright/scripts/adapters/providers/write-run.sh"
  - "loomwright/scripts/adapters/providers/test-write-run.sh"
  - "loomwright/docs/PROVIDER_ROUTING.md"
  - "loomwright/agents/worker.md"
  - "loomwright/skills/self-heal-advisory/SKILL.md"
  - "loomwright/skills/review-heal/SKILL.md"
  - "loomwright/skills/async-orchestration/SKILL.md"
  - "loomwright/skills/supervisor-config/SKILL.md"
  - "loomwright/docs/prompt-token-budgets.json"
  - "loomwright/docs/ARCHITECTURE_CONTRACTS.md"
  - "changelog.d/routed-edit-background-wait.md"
  - "docs/evidence/routed-edit-background-wait.md"
external_requires:
  - "perl (setpgrp) or python3 (os.setpgrp) on PATH for the detached runner's own process group — the same fallback chain launch-provider-cli.sh already relies on"
  - "the real `grok` CLI (Grok 4.7) and this repo's user-scope worker:grok write grant, for the AC11 live run only"
```

## Context Pack

### Pack 1
- check: bash loomwright/scripts/adapters/providers/test-write-run.sh
- loomwright/scripts/adapters/providers/write-run.sh:9-60 — USAGE, ENV (the 420/480 rationale) and OUTPUT exit contract the new modes extend
- loomwright/scripts/adapters/providers/write-run.sh:62-140 — the closed `write_status` list (pre-launch order, post-launch statuses)
- loomwright/scripts/adapters/providers/write-run.sh:218-250 — HONEST LIMITS (SIGKILL skips the restore "hence the clamp"), test-only hatch, the timeout constants
- loomwright/scripts/adapters/providers/write-run.sh:262-280 — arg parser the new `--start` / `--wait` / `--max-wait` flags join
- loomwright/scripts/adapters/providers/write-run.sh:537-610 — `write_json`, `refuse`, the ordered pre-launch refusals
- loomwright/scripts/adapters/providers/write-run.sh:612-625 — the timeout resolution the detached path replaces with config/env/1800/3600
- loomwright/scripts/adapters/providers/write-run.sh:650-713 — registry lock idiom, `cleanup`, the EXIT/INT/TERM traps
- loomwright/scripts/adapters/providers/write-run.sh:1062-1165 — `finish_post_launch` and the launch tail the runner runs
- loomwright/scripts/adapters/providers/launch-provider-cli.sh:112-125 — `_lpc_exec` (perl setpgrp / python3 fallback)
- scripts/ci-local.sh:614-626 — the `--wait` "STILL-RUNNING … exit 3" contract to mirror
- loomwright/scripts/resolve-routing.sh:209-224 — run-root config lookup via `lw_run_root`
- loomwright/scripts/adapters/providers/test-write-run.sh:310-325 — O1 default-timeout pin (blocking mode, stays 420)
- loomwright/scripts/adapters/providers/test-write-run.sh:378-398 — T (hung stub) and K (clamp) blocks the detached cases parallel
- loomwright/docs/PROVIDER_ROUTING.md:150-158 — §"Edit-step procedure" steps 2–5 (step 3 becomes start + wait loop)
- loomwright/docs/PROVIDER_ROUTING.md:177 — the Honest-limits SIGKILL bullet to rewrite for the detached path
- loomwright/agents/worker.md:83-92 — §"Routed write seat"
- loomwright/skills/self-heal-advisory/SKILL.md:487 — `heal_fix` seat paragraph
- loomwright/skills/review-heal/SKILL.md:512 — `drain_fix` seat paragraph
- loomwright/agents/execute-manager.md:474-490 — EM poll back-off cap and 55-call exit (read-only, for the AC9 arithmetic)

## Parallelism Analysis

single-agent (no fan-out)

### Batch Plan
- **Recommended workers:** 1

## Skill References

| Subtask | Skills |
|---------|--------|
| 1 | `skills/unit-testing/SKILL.md`, `skills/error-handling/SKILL.md` |

## Risk Assessment

| Risk | Impact | Mitigation |
|------|--------|------------|
| Feasibility (Phase 2.5): the Execute Manager's 60-call budget with a 30 s poll cap cannot wait out a Parallel-path routed worker whose provider now runs 1800–3600 s (~60–120 polls), so the EM may hit `EXECUTE_CHECKPOINT` mid-wait; the requirement's "EM unaffected" premise does not hold as stated. | HIGH | The DEFAULT 1800 s already exceeds it (~60 idle polls at the 30 s cap vs the `tool_calls >= 55` exit), not only the 3600 s maximum: until the follow-up lands, a Parallel-path routed worker that uses its full default limit drives the EM to `EXECUTE_CHECKPOINT`. Out of Touches: do not edit `agents/execute-manager.md` here. State this explicitly and record the arithmetic and a named follow-up in the evidence file (AC9) and in the PR body's risks, so the owner decides (e.g. a longer EM poll cap for routed runs) in its own item. |
| A detached runner outlives a caller that also deletes the checkout (the drain wrapper's trap removes its worktree after the drain ends; a worker worktree removed at Execute Manager cleanup). | HIGH | The runner must fail safe when its worktree vanishes (stop the provider group, write `write_failed` to `--out`, never `git` against a missing dir); a `--wait` caller is told in the procedure never to end its task while a run is `running`. Name it in the header's HONEST LIMITS. |
| The runner is not registered in `proc-registry.sh` (its `--kind` set is closed and outside Touches), so `/janitor` and the SessionStart summary show it as not-the-plugin's. | MEDIUM | Name it in HONEST LIMITS and the evidence file as a follow-up; a runner is bounded by its own limit + TERM→KILL, so it cannot run unbounded. |
| SIGKILL of the runner itself still skips its restore. | MEDIUM | AC6: `--wait` detects the dead pid and restores from the runner's saved state (pre-launch sha, untracked snapshot, fingerprint, the provider's pgid), reporting `write_git_tampered` with `tree_restored: false` when it cannot verify. The saved state lives outside the checkout (beside `--out` or under the git dir), never in the tree. |
| The provider can write the runner's state files and the `--out` file (blast-radius reduction, not a sandbox — existing HONEST LIMITS). | MEDIUM | Same posture as today's snapshots: state files are trusted only for paths and pids the runner wrote, a pid is checked live before any signal, and `kill` only ever targets a recorded group that is not the caller's or 1 (`_lpc_kill`'s rule). |
| Two waits on one run, or a `--wait` racing the runner's final write, read a half-written result. | MEDIUM | Atomic write (temp + `mv` in the same dir); `--wait` re-reads after the runner's pid is gone before declaring it dead. |
| Detached-test flakiness / leaked runners on a loaded CI shard. | MEDIUM | Short limits (seconds), `--max-wait 1–2`, every runner reaped in the suite's EXIT trap, waits keyed on the `--out` file and exit code, never `pgrep -f` of the suite's own command text (machine-level lesson). |
| The owner's open decision: default 1800 s and hard maximum 3600 s are "proposed" in the requirement. | LOW | Built as proposed (the acceptance criteria state them); each is one constant in `write-run.sh`, so a retune is a one-line change. |
| The AC11 live Grok run spends real provider money and may still time out or be unavailable. | LOW | One run only, on a 4-file subtask; record the outcome honestly, with no Verdict line if it could not be made. |

## Configuration
- **Workers:** 1
- **Mode:** single-agent
- **Estimated batches:** 1
- **Base Branch:** main

## Handoff
```
/supervisor job: .supervisor/jobs/pending/2026-12-24-routed-edit-background-wait.md
```

## Outcome
- **Status:** completed
- **Completed:** 2026-12-24T19:47:36Z
- **PR:** https://github.com/vikashruhilgit/loomwright/pull/1315
- **Branch:** feature/routed-edit-background-wait
- **Files changed:** 11
- **Heal loop ran:** true
- **Heal decision:** PASS
- **Heal iterations:** 3
- **Red team advisory:** disabled
- **Until-mergeable dispatched:** false
- **Test guard:** armed
- **Summary:** write-run.sh gains --start/--wait (detached setpgrp runner owning bound, TERM->KILL, fingerprint, judge, restore; --wait 540/570, exit 3 = call again; dead-runner recovery; 1800/3600 config/env bound; write_launch_in_progress). Three heal rounds fixed 10 findings (live --out overwrite, AC5 masking, --wait overrun, usage_error-as-tamper, EM arithmetic, reused-pid signalling, write_launch_in_progress treated as restored tree, duplicate pin literal, TZ-dependent start-time match, 2 CI gates); final-fix verification PASS. AC11: one live Grok 4.7 run ended ok in 254 s with no edit — no Verdict line, Validation 2 unmet. CI was still pending at completion; the /automate owned drain reads it.

## Not verified
- **Execute Manager poll loop with a Parallel-path routed worker** — computed only (subtask 1)
- **a live routed edit running past 480 s** — the one paid Grok run ended in 254 s and made no edit (subtask 1)
- **heal_fix and drain_fix routed fix tasks following the new loop** — needs a routed Phase 4.5 / drain flow (subtask 1)
- **Linux CI for the D/KD/MW/WR cases** — run only on macOS (subtask 1)
