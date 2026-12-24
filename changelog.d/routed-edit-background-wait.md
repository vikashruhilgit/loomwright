<!-- bump: minor -->
A routed edit runs in the background and is waited on, with a configurable time limit
`write-run.sh` gains a detached form. `--start` runs the same pre-launch refusals, then hands the launch to a runner
in its own process group that outlives the caller's Bash call and the caller itself. The runner owns the bound, the
TERM→KILL of the provider's group, the fingerprint, the protected-path judge and the restore, and it writes the result
to `--out` atomically. `--wait --out <json> [--max-wait <s>]` blocks at most 540 s (never above 570) and exits 0 with
the result, or 3 while the edit is still `running` (call it again), the same contract as `scripts/ci-local.sh --wait`.
A runner that dies with no result is recovered by the next `--wait`. It stops the process groups the runner recorded
(each id is kept with its start time, so an id another program has since reused is never signalled), restores from the runner's saved pre-launch state and reports `write_failed`, or `write_git_tampered` when it cannot
verify the restore. The detached bound is the `.supervisor/config.json` key `write_cli_timeout_seconds`, read from the
run root and overridden by `LOOMWRIGHT_WRITE_CLI_TIMEOUT`. It defaults to 1800 s and is clamped to 3600 s, and the 480 s
clamp no longer applies there. A second `--start` on a worktree with a live or unrecovered runner refuses
`write_launch_in_progress`, naming the live run's `--out`: the routed task waits on that run and never edits or
retries on a tree it owns. The blocking single-call form is unchanged (420 s default, 480 s clamp). The routed-seat
procedure (`docs/PROVIDER_ROUTING.md` step 3, `agents/worker.md`, the `heal_fix` and `drain_fix` seat paragraphs) now
prescribes `--start` and then a loop of `--wait` calls, each one Bash call, and budgets their tool calls.
