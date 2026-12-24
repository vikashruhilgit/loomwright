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

On the Parallel Path, the Execute Manager (EM) waits for a background worker with `TaskOutput(block=true,
timeout=poll_interval)`. `poll_interval` starts at 2 s, doubles once `idle_streak >= 3` and is capped at 30 s. The
EM has a 60-call budget and exits with `EXECUTE_CHECKPOINT` at `tool_calls >= 55`.

**Poll schedule (computed).** With no other worker finishing, the idle polls wait 2, 2, 4, 8, 16 and then 30 s each
(the doubling starts at the third idle poll). The first six polls cover 62 s, and every later poll covers 30 s. So
`p` idle polls cover `62 + 30 × (p − 6)` seconds.

| EM calls spent before the routed worker's wait starts (`k`) | Idle polls left before the exit at 55 | Seconds of wait those polls cover | Covers the default 1800 s? | Covers the maximum 3600 s? |
|---|---|---|---|---|
| 0 (best case, computed) | 55 | 62 + 30 × 49 = 1532 s | **no** | no |
| 10 (an assumed init + one spawn, computed) | 45 | 62 + 30 × 39 = 1232 s | **no** | no |

Waiting out a full 1800 s edit needs `6 + ceil((1800 − 62) / 30) = 6 + 58 = 64` idle polls (computed), and 3600 s
needs `6 + ceil((3600 − 62) / 30) = 124`. **The DEFAULT limit alone already exceeds the EM's 60-call budget, not only
the 3600 s maximum.** A Parallel-path routed worker that uses most of its default bound drives the EM to
`EXECUTE_CHECKPOINT` while the worker is still waiting. The Sequential and Single-Agent paths have no EM poll loop
and are not affected. `loomwright/docs/PROVIDER_ROUTING.md` §"Honest limits (write seats)" states this limit.

**Follow-up implied (not built here; `agents/execute-manager.md` was outside this item's Touches).** Give the EM a
routed-worker wait budget, for example a longer poll cap (say 120 s) or a separate routed-wait call allowance while
a routed worker is running, sized from the same constants: about 1800 / 120 = 15 polls for the default bound. Until
that lands, an owner who routes the worker seat on the Parallel Path should expect a checkpoint-and-resume on long
edits, or set a smaller `write_cli_timeout_seconds`.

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
for every one of them (12 of 12).
