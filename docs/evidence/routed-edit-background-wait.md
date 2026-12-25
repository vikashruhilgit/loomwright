# Evidence: a routed edit runs in the background and is waited on, with a configurable time limit

Requirement: `.supervisor/requirements/2026-12-05-203001-routed-edit-runs-in-the-background-with-a-configurable-time-limit.md`
(the turn-budget requirement, and Validation 2). Captured 2026-12-24 on macOS (Darwin 25.6.0), branch
`feature/routed-edit-background-wait`, with this branch's working-tree `write-run.sh`. Every number below is
labelled **observed** (read off a real run) or **computed** (arithmetic from the constants in
`loomwright/scripts/adapters/providers/write-run.sh` and the poll loop in `loomwright/agents/execute-manager.md`).

## 1. What a routed edit costs in tool calls (the turn budget)

A routed task makes one `write-run.sh --start` call, then `--wait` calls until one exits 0. Each `--wait` blocks at
most `--max-wait`, which defaults to 540 s and is never above 570 s. The detached bound defaults to 1800 s and is
clamped to 3600 s. Formula:

    calls = 1 (--start) + ceil((bound + restore slack) / max-wait)

**Restore slack (computed estimate).** After the bound fires, the launcher's watchdog sends TERM, waits 2 s and
sends KILL. The launcher then gives any group member left up to 2 s (10 × 0.2 s). The runner then measures
`changed_files`, runs the fingerprint and resets and cleans the tree, which takes a few seconds on a small checkout.
That adds up to well under 60 s, and 60 s is used below as a generous margin. The call counts do not change for any
slack below 360 s at the default bound or below 180 s at the maximum, so the estimate does not have to be exact.

| Bound | `--wait` calls at `--max-wait` 540 | Total calls (with `--start`) | Label |
|---|---|---|---|
| 1800 s (default) | ceil((1800 + 60) / 540) = ceil(3.44) = 4 | **5** | computed |
| 3600 s (maximum) | ceil((3600 + 60) / 540) = ceil(6.78) = 7 | **8** | computed |
| an edit that ends inside the first `--wait` | 1 | **2** | observed (§3, the live Grok run: 254 s) |
| a stub that outlasts one `--max-wait 1` | 2 | **3** | observed (`test-write-run.sh` D1: first `--wait` exits 3, second exits 0) |

These counts are the worst case: a `--wait` returns as soon as the result is in `--out`, so an edit that ends early
costs fewer calls. They are the waiting calls only; the task's own prompt, test and result-block calls come on top.

## 2. The Execute Manager's poll budget against those waits (Parallel Path)

On the Parallel Path, the Execute Manager (EM) runs the Step 4 poll loop of `loomwright/agents/execute-manager.md`:
at most `max_iterations = 30` iterations, a 60-call budget, and an exit with `EXECUTE_CHECKPOINT` once
`tool_calls >= 55` (checked at the end of each iteration). An idle iteration (no worker finished) costs **two** tool
calls with one worker running: the non-blocking `TaskOutput(worker_id, block=false, …)` per running worker, then the
blocking `TaskOutput(earliest_pending, block=true, timeout=poll_interval)`. Only the blocking call waits.
`poll_interval` starts at 2 s, doubles once `idle_streak >= 3` and is capped at 30 s.

**Poll schedule (computed).** With no worker finishing, idle iteration `n` waits 2, 2, 4, 8, 16, then 30 s for every
later one (the doubling starts at the third). The first six cover 62 s, so `n` idle iterations cover
`62 + 30 × (n − 6)` seconds. With `k` calls spent before the routed worker's wait starts, the loop ends after
`n = min(30, ceil((55 − k) / 2))` idle iterations.

| EM calls spent before the wait starts (`k`) | Idle iterations before the exit | Seconds of wait they cover | Covers the default 1800 s? | Covers the maximum 3600 s? |
|---|---|---|---|---|
| 0 (a bound only: the worker's spawn costs calls, computed) | min(30, 28) = 28 | 62 + 30 × 22 = 722 s | **no** | no |
| 2 (the fewest real: one worktree Bash + one spawn Task, computed) | min(30, 27) = 27 | 62 + 30 × 21 = 692 s | **no** | no |
| 10 (an assumed init + one spawn, computed) | min(30, 23) = 23 | 62 + 30 × 17 = 572 s | **no** | no |

Even with no call budget at all, `max_iterations = 30` alone caps the wait at 62 + 30 × 24 = 782 s (computed). A
second running worker adds one more non-blocking call per iteration, so it only shortens these. Waiting out a full
1800 s edit needs `6 + ceil((1800 − 62) / 30) = 64` idle iterations (128 calls), and 3600 s needs `124` (248 calls),
both computed. **The DEFAULT limit alone already exceeds what the EM's loop can wait (at most about 692 s for any
real `k`), not only the 3600 s maximum.** A Parallel-path routed worker that runs much past ten minutes drives the EM
to `EXECUTE_CHECKPOINT` while the worker is still waiting. The Sequential and Single-Agent paths have no EM poll loop
and are not affected. `loomwright/docs/PROVIDER_ROUTING.md` §"Honest limits (write seats)" states this limit. None
of these numbers was observed in a live EM run.

**Follow-up implied (not built here; `agents/execute-manager.md` was outside this item's Touches).** Give the EM a
routed-worker wait budget, sized from the same constants (computed). A longer poll cap alone covers the default but
not the maximum: at a 120 s cap (ramp 2, 2, 4, 8, 16, 32, 64 = 128 s, then 120 s each) 1800 s takes
`7 + ceil(1672 / 120) = 21` idle iterations (42 calls), but 3600 s takes `7 + ceil(3472 / 120) = 36`, past both
`max_iterations = 30` and the 55-call exit. So the follow-up needs a separate routed-wait allowance (iterations and
calls) while a routed worker runs, or a cap near 300 s (3600 s in `8 + ceil(3344 / 300) = 20` iterations, 40 calls,
if `TaskOutput`'s timeout allows it). Until that lands, an owner who routes the worker seat on the Parallel Path
should expect a checkpoint-and-resume on edits longer than about ten minutes, or set a smaller
`write_cli_timeout_seconds`.

**Also open (named in `write-run.sh`'s HONEST LIMITS).** The detached runner is not registered in
`proc-registry.sh`, whose `--kind` set is closed, so `/janitor` and the SessionStart summary do not show it as the
plugin's. Its own bound and TERM→KILL still end it.

## 3. Validation 2: one real Grok 4.7 run (worker seat, `--start` + `--wait`)

No `Verdict:` line: the run was made once, but it **does not show what Validation 2 asks for**. It finished
`write_status: ok` in 254 s (observed), inside the old 420 s blocking default, so it never tested a run past the old
480 s clamp. And the provider changed **no file** (`changed_files: []`, the clone's `git status` empty afterwards,
and none of the four requested files anywhere on disk). The detached mechanics worked (`--start` returned at once
with `running`, one `--wait` returned the result, the runner removed its state dir and released the launch lock),
but a routed edit that does nothing is not a pass. Only one attempt was made, because it spends real provider money
(the vendor reported 618,795 tokens and USD 0.49377 for it). The provider's raw answer was not kept: the runner's
state dir, which holds it, is removed when the runner finishes, as the blocking form removes its raw output. So
**why** Grok edited nothing is not known from this run. The run needs a re-run with the raw answer kept before this
validation can pass.

**Setup.** A scratch `git clone` of this branch's base commit (`b4b7072d`) in `/tmp/wr-live/clone`, origin set to
`https://github.com/vikashruhilgit/loomwright.git`, so this user's existing `worker:grok` write grant for that repo
applied. The clone had no `.claude/settings.local.json`, and `write-run.sh --check-repo` said `{"repo_check":"ok"}`.
No `LOOMWRIGHT_WRITE_CLI_TIMEOUT` and no `.supervisor/config.json`, so the bound was the 1800 s default. `grok
1.0.97`. The prompt (outside the clone, no code block) asked for a four-file change: create
`loomwright/scripts/slug-lib.sh`, `loomwright/scripts/test-slug-lib.sh` and `changelog.d/slug-helper.md`, and append a
bullet to `loomwright/docs/PITFALLS.md`.

**Commands (one Bash call each):**

```bash
bash loomwright/scripts/adapters/providers/write-run.sh --start --provider grok:grok-4.7 --seat worker \
  --worktree /tmp/wr-live/clone --prompt /tmp/wr-live/prompt.txt --out /tmp/wr-live/out.json
bash loomwright/scripts/adapters/providers/write-run.sh --wait --out /tmp/wr-live/out.json
```

**Observed output.** `--start` exit 0 at 16:20:26 UTC, `--out` then:

```json
{"write_status":"running","provider":"grok","model":"grok-4.7","changed_files":[],"run_id":"wr-20261224215026-72804","cost":"unknown","usage":"unknown","notes":"running: call write-run.sh --wait --out /tmp/wr-live/out.json until it exits 0"}
```

The first `--wait` exited 0 at 254 s after `--start` (elapsed, observed), printing
`write-run.sh --wait: ok — the result is in /tmp/wr-live/out.json`, and `--out` then held:

```json
{"write_status":"ok","provider":"grok","model":"grok-4.7","changed_files":[],"tree_restored":false,"cost":"unknown","usage":{"shape":"envelope_v1","model":"grok-4.7-build","input_tokens":56750,"output_tokens":18045,"cache_read_input_tokens":544000,"cache_creation_input_tokens":0,"reasoning_tokens":16018,"total_tokens":618795,"vendor_reported_cost_usd":0.49377}}
```

Afterwards: `git -C /tmp/wr-live/clone status --porcelain --untracked-files=all` printed nothing,
`/tmp/wr-live/out.json.run` and the clone's `.git/loomwright-write-launch` did not exist, and none of the three
files the prompt asked Grok to create existed in the clone, under `/tmp` or under the user's home (`find`,
newer than the run's start).

## 4. What the stub suite pins (observed)

`bash loomwright/scripts/adapters/providers/test-write-run.sh` passes (blocks D, KD and MW are the detached form).
Each row of the brief's Pin mutations table was applied to a scratch copy of `loomwright/`, and the suite went red
for every one of them (12 of 12). The refusal row's literal `refuse "write_launch_in_progress"` appears exactly once in
code, in `launch_lock_refuse`, which both launch-lock checks call (the early check-only one and the last one, where
`--start` takes the lock), so deleting that one line turns both off. Two cases pin the last check on its own: D6 (a
live run's lock appears between the two checks) and D6b (two `--start` calls racing on one worktree: exactly one runs,
the other refuses naming the running one's `--out`). WR12 pins that a `--wait` recovery never signals a recorded id
now held by another program's group leader: each id is recorded with its `ps -o lstart=` start time, read in UTC and
the C locale. WR13 pins that a runner recording under one time zone and a `--wait` recovering under another still
read the same start time, so the recorded provider group is stopped.
