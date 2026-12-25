# A routed edit runs in the background and is waited on, with a configurable time limit

## Status: done
- **PR:** https://github.com/vikashruhilgit/loomwright/pull/1315

Source: Claude-vs-Grok A/B, 2026-12-05. Grok 4.7 (worker seat routed to `grok:grok-4.7`) hit `write_timeout` at the 480 s clamp on every real attempt; a Claude worker doing the same subtask has no such bound. Owner asked for this item the same day, to be written now and built later. Recorded as a non-goal of `2026-12-05-203000-routed-write-seats-run-or-say-blocked-and-the-provider-writes-the-code`.

**As an** owner routing a write seat (worker, heal_fix, drain_fix) to another AI CLI,
**I want** the routed edit to run in the background for as long as I allow, while the Claude task waits on it,
**so that** a slower provider gets a fair amount of time instead of being cut off at 8 minutes by how a single tool call is shaped.

### Problem (checked against origin/main, 0465b26)

1. `write-run.sh` runs the launch, the wait, the kill and the restore inside ONE Bash call made with `timeout: 600000`. To be sure the restore runs before the Bash tool kills the script (a SIGKILL skips the restore and leaves the provider's partial edits in the tree), the CLI bound `LOOMWRIGHT_WRITE_CLI_TIMEOUT` defaults to 420 s and is clamped to 480 s (header §ENV and §HONEST LIMITS; `docs/PROVIDER_ROUTING.md` §"Edit-step procedure" step 3).
2. The bound is set by the tool call's shape, not by what the owner wants or what the provider needs. There is no config key for it, only an env var that cannot go past 480.

## Acceptance Criteria

- [ ] `write-run.sh` gains a start/wait split. `--start` runs the same pre-launch refusals as today (they still answer at once, in the `--out` file, with no CLI started), then starts the launch-wait-restore in a detached runner (its own process group, surviving the caller's Bash call and the caller's exit) and returns at once with `{"write_status":"running","run_id":"…"}` written to `--out`. `--wait --out <json> [--max-wait <s>]` blocks up to `--max-wait` (default 540, never above 570) and exits 0 with the final result in `--out`, or exits 3 with `write_status: running` still there — the same "call again" contract as `scripts/ci-local.sh --wait`.
- [ ] The time limit is configurable: `.supervisor/config.json` key `write_cli_timeout_seconds` (positive integer), overridden by `LOOMWRIGHT_WRITE_CLI_TIMEOUT`. Default 1800 s, clamped to a hard maximum of 3600 s. The 480 s clamp is gone from the detached path. Invalid values fall back to the default, as today.
- [ ] The detached runner owns the whole post-launch path: the bound, the TERM→KILL of the provider's process group, the fingerprint check, the protected-path judge and the restore. The caller never restores a running launch; a caller that dies or is killed leaves a runner that still finishes, restores on a non-`ok` status, and writes its result.
- [ ] One launch per worktree at a time: `--start` while a runner is live for the same worktree refuses `write_launch_in_progress` (pre-launch, nothing started). A dead runner (pid gone, no result) is detected by `--wait` and reported `write_failed` with the tree restored, or `write_git_tampered` with `tree_restored: false` if the restore cannot be verified.
- [ ] The blocking single-call mode stays (same flags as today, same 480 s clamp) for callers that have not moved; the routed-seat procedure in `docs/PROVIDER_ROUTING.md` §"Edit-step procedure" step 3, `agents/worker.md` and the fix-seat homes (`skills/self-heal-advisory`, `skills/review-heal`) switch to `--start` then a `--wait` loop, each `--wait` one Bash call under the 600 s cap.
- [ ] Turn budgets: every `--wait` call is a tool call. The worker / fix-task prose budgets the wait (at 540 s per call, a 1800 s limit is at most 4 calls), and the Execute Manager's poll loop is unaffected (it waits on the worker, not on the provider). The item states the measured cost in tool calls for the default and the maximum limit.
- [ ] Tests (`test-write-run.sh`, stub providers): a stub that runs longer than one `--max-wait` finishes `ok` across two `--wait` calls; a hung stub under a short limit ends `write_timeout`, restored, reached through `--wait`; the caller's shell killed mid-wait leaves a runner that still restores (assert the tree is clean afterwards); `--start` twice → `write_launch_in_progress`; a killed runner → `--wait` reports it and the tree is restored; config key read, env override, default and 3600 clamp each pinned; a mutant that restores the 480 clamp on the detached path is red.

## Non-goals
- Changing what the provider may do (the pin, the isolated HOME, the refusals).
- Streaming the provider's progress to the owner.
- A per-provider default limit.

## Owner decisions
- 2026-12-05: written now, not built yet; build after `2026-12-05-203000-…` merges (it touches the same script).
- Open for the build: the default (1800 s proposed) and the hard maximum (3600 s proposed).

## Validation (must pass before merge)
- `bash scripts/ci-local.sh --affected` green, plus `bash loomwright/scripts/adapters/providers/test-write-run.sh`.
- Run once with the real Grok 4.7 on a subtask of the size that timed out in the A/B (4 files), recording the elapsed time and status in the PR body.
- `bash scripts/check-version-bump.sh` passes; token budgets bumped for any prompt that grows.

## Priority: MVP

## Depends on
2026-12-05-203000-routed-write-seats-run-or-say-blocked-and-the-provider-writes-the-code.md

## Touches
loomwright/scripts/adapters/providers/write-run.sh
loomwright/scripts/adapters/providers/test-write-run.sh
loomwright/docs/PROVIDER_ROUTING.md
loomwright/agents/worker.md
loomwright/skills/self-heal-advisory/SKILL.md
loomwright/skills/review-heal/SKILL.md
loomwright/skills/async-orchestration/SKILL.md
loomwright/skills/supervisor-config
loomwright/docs/prompt-token-budgets.json
loomwright/docs/ARCHITECTURE_CONTRACTS.md
changelog.d/routed-edit-background-wait.md

<!-- loomwright:requirement-closeout -->
## Status: done
- **Completed:** 2026-12-25T04:30:00Z
- **Brief:** .supervisor/jobs/done/2026-12-24-routed-edit-background-wait.md
- **PR:** https://github.com/vikashruhilgit/loomwright/pull/1315
