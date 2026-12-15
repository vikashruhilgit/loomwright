# Wave conflict pack: every coordinator entry routes to it (run automate-2026-12-09-005520, 2026-12-15)

## What happened live (LW 18.21.0, Studio D95 kernel-hosted steps)

| UTC | Session | What it did |
|---|---|---|
| 07:50:41 | 68fe7197 | Ran `wave-build` in the background. The host denied it as `kernel_step` and ran it as its own step. The session ended its turn at 07:50:45, before the build stopped, so the Stop guard had no pack to see. |
| 07:50:51 | host step `…075041518Z-4a3a02` | Reclaimed the dead w1 build (#1197 worked), merged L16, then `STOPPED — conflict merging L17 (PR #1195) in loomwright/docs/LANE_GATES.md` (exit 2) and wrote the pack. The line went to the host's `output.log` only. |
| 07:52:20 | e956c275 (woken) | Its prompt was a plain `/loomwright:automate --resume automate-2026-12-09-005520`. `automate-next-step --resume` answered the generic `coordinator_run`, and `lane-status` said "wave 6 (not built yet)". Nothing named the pack, so it re-ran a plain `wave-build`. That ran as host step `…075259889Z-e0e289` and was refused `conflict_pack_open`, again in the host's log only. It ended telling the owner "the kernel is building the wave PR". Its Stop guard printed `{}`. |
| 07:54:27 | f58ec899 (woken) | The same generic route. It ran `fleet-closeout` and ended telling the owner to "merge those two PRs, then run `/automate --resume …` again". Those were the lane PRs. Its Stop guard printed `{}`. |
| 08:15:33 | cd2320e6 (woken) | It found the pack only by listing `.supervisor/wave-conflict/` itself, integrated it, and ran `--resolved`. That build is the one now in CI. |

## The three questions

1. **Does the coordinator see the STOPPED line when the host runs the step?** No. The output stays in the host's step log, and the woken session's only input is `/automate --resume <run_id>`. Before this fix, nothing on the resume path read the pack: not `automate-next-step` (its `coordinator_run` message is generic) and not `lane-status`.
2. **Does the guard's "block once while a pack is open" fire in a host-hosted session?** No. Condition 3 needs the payload `session_id` to equal the run lock's `session_id`. The lock was taken on 2026-12-10 by session 983b5bb9 (pid 59303, now dead), and no resumed session re-takes it. All four sessions printed `{}`.
3. **Is lanes.md step 9 actionable for a confined coordinator?** Yes, once the coordinator knows the pack is open. The pack sits inside the checkout, and session cd2320e6 edited it and ran `--resolved` with no confinement refusal. The gap was routing: step 9 assumes that the session running `wave-build` reads its last line.

## The fix

- `automate-next-step.sh`: while the pack is open (its manifest exists and its branch is still a local branch, the same condition as `conflict_pack_open`), every coordinator entry (`--resume --run`, a bare start's Continue, `--start pick`) answers `coordinator_run` with `next: "wave_conflict"` and a `wave_conflict` object. That object holds the files, the exact `--resolved` command and the `AUT-CONFLICT` question. Its message forbids a plain `wave-build` and any command or lane merge for the owner.
- `automate-wave.sh`: the `conflict_pack_open` refusal now states the whole step (lane, PR, files, `--resolved`, AUT-CONFLICT), because under a host it is the only line the coordinator may get.
- `guard-lane-wait-armed.sh`: the conflict-pack block also covers a host-woken coordinator: the lock holder is dead and the session's transcript opens with `/automate` for this run. It is skipped while a `wave-build` runs (a live lock holder or a background task) and once the pack is stale.

## Check against the live run (read-only)

The live pack was consumed by the 08:17Z `--resolved`. So it was rebuilt in a scratch clone of the live primary from the real objects: branch `wave/…-w1` at the manifest's head `7f8a2fb8`, `git merge --no-ff 888503f0` (L17's sha), which conflicts in `loomwright/docs/LANE_GATES.md` alone, as live. The manifest is the one the live session printed. The live run file, `.lanes` and `run.lock/meta` were copied.

- **18.21.0 `automate-next-step --resume`:** `{"stop":"coordinator_run","next":null}`, the generic message.
- **Fixed:** `next: "wave_conflict"`, lane L17, PR 1195, files `[loomwright/docs/LANE_GATES.md]`, `integrate` = `bash …/automate-wave.sh wave-build <rf> --wave-branch wave/automate-2026-12-09-005520-w1 --resolved`, and the AUT-CONFLICT question.
- **18.21.0 guard** with e956c275's real session id and transcript: `{}`. **Fixed:** `decision: block` with the integrate-or-ask reason (lock liveness `dead`).
- **Fixed plain `wave-build`:** `refused — … for L17 (PR #1195) in loomwright/docs/LANE_GATES.md — a plain wave-build cannot run while it is open; integrate it: … --resolved; if it cannot be resolved safely, ask the owner ONE AUT-CONFLICT question (Resolve with my note · Keep parked)`.

## Limits

- `Keep parked` is not recorded, so each new entry routes to the pack again and asks again.
- The host still doesn't hand the step's output to the woken session. That is Studio's companion card; this fix makes LW independent of it.
