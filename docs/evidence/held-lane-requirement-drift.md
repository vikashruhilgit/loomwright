# Evidence — held-lane requirement drift, Validation 5 partial sandbox run (unmet: no live coordinator or Launch Pad)

Validation 5 is NOT met: this is a partial sandbox run, not a full `/automate --parallel 2` run.
The `/automate --parallel 2` coordinator session and the Launch Pad model were stood in (see "What ran live, and what
stood in" below), so AC 13 is reported unmet. The brief's Risk Assessment rule applies: a partial sandbox run is never
presented as Validation 5 passing, so this file carries no Validation 5 verdict line. The item parks for the owner's
`AUT-WAIVE` or a live `/automate --parallel 2` run. The transcript below is kept as partial evidence.

Validation 5 calls for three things on a running system. The scripted part of all three came from the real scripts
in one sandbox run, made 2026-12-10 against this branch at `4fc32d57` (subtasks 1–3 combined):

- **(a) The drift line.** After the held lane's requirement changed on `origin/loomwright-meta`, `lane-scope-check`
  printed `drift — .supervisor/requirements/2026-12-10-y-report.md changed since the brief was saved
  (be5e4a72810d..f3f4d751581d)`, beside the file-overlap line and with no `clear` (transcript §4).
- **(b) The refused `continue`.** `lane-scope-decide L2 continue` was refused (`exit 1`, "continue needs the owner's
  AUT-DRIFT answer (--gate AUT-DRIFT); nothing written"), both bare and with only `--gate AUT-OVERLAP`. The
  checksums of the lane run file, the parent run file and the saved brief, and the side-effect log's line count,
  were the same before and after each attempt (transcript §5).
- **(c) Revise re-plans from the new text.** `lane-scope-decide L2 revise --gate AUT-DRIFT --gate AUT-OVERLAP` first
  refreshed the lane's copy with the real `meta-sync pull`. The lane's `## Goal` changed from "totals per day" to
  "totals per WEEK, and a CSV export" before the release line was written (§6). The lane's driver, called with no
  `--result` as the park message tells a continued lane to do, started a NEW Launch Pad phase on that item (§7). At
  that phase's save the driver wrote `requirement version f3f4d751581d planned from …`. It computed that version
  itself from the lane's own copy (`lane-req-version`), and it equals the `<new>` of the drift line in (a). So the file
  the new phase read was the new requirement when the phase saved. After the re-plan, `lane-req-drift` reads
  `same f3f4d751581d` and `lane-scope-check` prints only the overlap line.

The run also showed AC 7 on a live lane (§8). The owner released the revised brief (`continue --gate AUT-OVERLAP`,
no drift, so no AUT-DRIFT needed), then changed the requirement once more. The lane's next driver call started
nothing. It parked `scope_hold — requirement drift f3f4d751581d..3fc61ad372b6 (…)` with no config suppress and no
config backup, and `lane-status --inbox` listed L2 as an `AUT-DRIFT` row with `Revise | Continue anyway | Defer`.

## What ran live, and what stood in

The sandbox was offline: no network, and no Claude session of any kind.
- `origin.git` is a local bare repo under the session scratch dir.
- `gh` and `claude` are stubs first on `PATH`. Both log every call to `rec.log` and fail it. `claude --help` alone
  answers, so the driver's `phase-check` reads a pinnable CLI. §9 shows neither stub was called.

**Real (this branch's scripts, unmodified):**
- `setup-memory.sh apply --branch-mode loomwright-meta` turned branch mode on, so `setup-memory.sh mode` reads
  `on loomwright-meta`.
- `meta-sync.sh init` and `push` wrote the metadata branch: the requirements, and each owner edit. Their pushes go
  to the sandbox's bare origin only.
- `automate-lanes.sh lane-create` built both lanes (clone, origin, metadata pull, `lane.json`, lane table).
- The lanes' INIT and PICK writes went through `automate-helpers.sh` `runfile-write`, `current-set` and
  `progress-append`, the writers the in-lane `/automate` uses.
- `automate-next-step.sh` (the driver) ran in fresh-phase mode: the Launch Pad spawns, the saves, both
  `scope_hold` parks, and the RUN drift park.
- `automate-lanes.sh` ran `lane-req-version`, `lane-req-drift`, `lane-scope-check`, `lane-scope-decide` and
  `lane-status --inbox`.

**Stood in (no model and no session in an offline sandbox):**
- The `/automate --parallel 2` coordinator session did not run. Its steps were run by hand in the order
  `skills/automate-loop/lanes.md` step 8a gives: `lane-scope-check`, then the owner's answer through
  `lane-scope-decide`.
- The Launch Pad model did not run. The `launch_pad_stand_in` shell function took its place. It reads the requirement
  at the path the driver's plan spawn names, writes a brief that quotes that file's `## Goal`, and writes the
  `LAUNCH_PAD_RESULT` sidecar the spawn names. The driver's own version line at the save, not the stand-in, is what
  shows which requirement text the phase had (see (c)). A real Launch Pad model reading that file is existing
  behaviour and was not run here.
- `lane-scope-decide`'s relaunch went through its `LOOMWRIGHT_LANES_SCOPE_LAUNCH` seam to the recorder, not a
  headless `claude -p` lane session. The continued lane's next act was run by hand: its driver, called with no
  `--result`.
- `NEXT_STEP_NOTIFY_CMD` / `NEXT_STEP_WATCH_CMD` point at the recorder so no desktop notification or merge
  watcher could start. Neither was called (§9).

**Not a defect.** At §4 the held lane's `--inbox` row still reads `AUT-OVERLAP`. That hold is the save-time
`scope_hold`, and `--inbox` is network-free by design, so it cannot see a metadata-branch change. The drift reaches
the coordinator through `lane-scope-check`, which step 8a runs on every held lane. After the driver's RUN drift park,
the row reads `AUT-DRIFT` (§8).

## Reproduce

`bash drift-sandbox.sh <checkout> <sandbox dir>`. The script is in full under "The sandbox script" below. It prints
each command as `$ <command>`, then the command's output, then `[exit N]`. Two runs gave the same output apart from
timestamps, commit ids and checksums. The versions (`be5e4a72810d`, `f3f4d751581d`, `3fc61ad372b6`) are hashes of the
requirement text, so they repeat on every run.

In the transcript below the sandbox directory reads `<sandbox>` and this checkout reads `<checkout>`, so it records
no machine-local path. Nothing else was edited.

## Transcript

````text

## 0. sandbox: a local bare origin, a primary clone, branch mode on (metadata branch loomwright-meta)

$ bash "$S/setup-memory.sh" --root "$P" apply --branch-mode loomwright-meta | tail -n 3
not on this branch — there is nothing to commit for it here. Untracking run history ALREADY
committed on this branch is a separate operator step (migrate-branch-mode.sh plan), never this
helper. This helper never runs git add / git rm / git commit.
[exit 0]

$ bash "$S/setup-memory.sh" --root "$P" mode
on loomwright-meta
[exit 0]

## 0b. the two requirements (both Touch src/shared.ts), published to origin/loomwright-meta by the real meta-sync push

$ bash "$S/meta-sync.sh" init --branch loomwright-meta --root "$P"
meta_sync: initialised loomwright-meta at aa1c4cee1be1e2f51c4126a4ae2f6e8abdb0d312
[exit 0]

$ bash "$S/meta-sync.sh" push --branch loomwright-meta --root "$P" --paths-from "$SB/req-paths" --message "requirements x, y"
meta_sync: pushed 03e2676d770431b6fcb4dc3be51e4a7c4c5abc4a (2 path(s))
[exit 0]

$ git --git-dir="$SB/origin.git" ls-tree -r --name-only loomwright-meta
.supervisor/requirements/2026-12-10-x-greeting.md
.supervisor/requirements/2026-12-10-y-report.md
[exit 0]

## 0c. the coordinator's parent run (--parallel 2, wave 1 = x, y) and the two lanes (real lane-create, meta pull included)

$ bash "$S/automate-lanes.sh" lane-create "$PRF" "$IX" 1 --parallel 2
lane-create: L1 <sandbox>/primary-lanes/automate-2026-12-10-120000/L1 run_id=automate-2026-12-10-120000-L1 item=.supervisor/requirements/2026-12-10-x-greeting.md meta=loomwright-meta policy=none
[exit 0]

$ bash "$S/automate-lanes.sh" lane-create "$PRF" "$IY" 2 --parallel 2
lane-create: L2 <sandbox>/primary-lanes/automate-2026-12-10-120000/L2 run_id=automate-2026-12-10-120000-L2 item=.supervisor/requirements/2026-12-10-y-report.md meta=loomwright-meta policy=none
[exit 0]

## 1. both lanes: PICK, the Launch Pad phase spawn, the save — each parks scope_hold (N = 2) with its version recorded

$ drv "$L1" 1 --start run --session-id coord-1 --owner-command '/loomwright:automate --parallel 2' > "$SB/spawn-L1.json"; jqs < "$SB/spawn-L1.json"
{"do":"spawn","step":"plan","phase":"launch-pad","pause_reason":null,"sidecar":"automate-2026-12-10-120000-L1.launch-pad-result.md","prompt":"/loomwright:launch-pad goal: .supervisor/requirements/2026-12-10-x-greeting.md --source-requirement .supervisor/requirements/2026-12-10-x-greeting.md — If the requirement file at .supervisor/requirements/2026-12-10-x-greeting.md has an ## Outcomes Rubric section, copy it verbatim into the saved brief during Phase 5 (PACKAGE — Brief Assembly). Do not paraphrase, do not drop items, do not reformat. "}
[exit 0]

$ launch_pad_stand_in "$L1" 1 L1-brief.md 'src/a/one.ts src/shared.ts'
stand-in read .supervisor/requirements/2026-12-10-x-greeting.md (## Goal: Print a greeting banner at start-up.) -> wrote .supervisor/jobs/pending/L1-brief.md
[exit 0]

$ drv "$L1" 1 --result "$(jq -cn --arg f "$L1/.supervisor/automate/$(jq -r .sidecar "$SB/spawn-L1.json")" '{launch_pad_result_file: $f, session_id: "lp-L1"}')" --session-id coord-1 | jqs
{"do":"park","step":"plan-result","phase":null,"pause_reason":"scope_hold","sidecar":null,"prompt":""}
[exit 0]

$ drv "$L2" 2 --start run --session-id coord-1 --owner-command '/loomwright:automate --parallel 2' > "$SB/spawn-L2.json"; jqs < "$SB/spawn-L2.json"
{"do":"spawn","step":"plan","phase":"launch-pad","pause_reason":null,"sidecar":"automate-2026-12-10-120000-L2.launch-pad-result.md","prompt":"/loomwright:launch-pad goal: .supervisor/requirements/2026-12-10-y-report.md --source-requirement .supervisor/requirements/2026-12-10-y-report.md — If the requirement file at .supervisor/requirements/2026-12-10-y-report.md has an ## Outcomes Rubric section, copy it verbatim into the saved brief during Phase 5 (PACKAGE — Brief Assembly). Do not paraphrase, do not drop items, do not reformat. When L"}
[exit 0]

$ launch_pad_stand_in "$L2" 2 L2-brief.md 'src/b/two.ts src/shared.ts'
stand-in read .supervisor/requirements/2026-12-10-y-report.md (## Goal: Add a report endpoint that returns totals per day.) -> wrote .supervisor/jobs/pending/L2-brief.md
[exit 0]

$ drv "$L2" 2 --result "$(jq -cn --arg f "$L2/.supervisor/automate/$(jq -r .sidecar "$SB/spawn-L2.json")" '{launch_pad_result_file: $f, session_id: "lp-L2"}')" --session-id coord-1 | jqs
{"do":"park","step":"plan-result","phase":null,"pause_reason":"scope_hold","sidecar":null,"prompt":""}
[exit 0]

$ sed -n "/^## Progress/,\$p" "$L2/.supervisor/automate/$PAR-L2.md"
## Progress
- 2026-12-10T15:45:43Z run created
- 2026-12-10T15:45:43Z picked .supervisor/requirements/2026-12-10-y-report.md
- 2026-12-10T15:45:43Z session_id coord-1 (.supervisor/requirements/2026-12-10-y-report.md) phase=driver
- 2026-12-10T15:45:44Z session_id lp-L2 (.supervisor/requirements/2026-12-10-y-report.md) phase=launch-pad
- 2026-12-10T15:45:44Z launch-pad saved .supervisor/jobs/pending/L2-brief.md
- 2026-12-10T15:45:44Z requirement version be5e4a72810d planned from .supervisor/requirements/2026-12-10-y-report.md
- 2026-12-10T15:45:44Z scope_hold — .supervisor/jobs/pending/L2-brief.md saved; held before the Supervisor phase for the coordinator's scope re-gate (lane-scope-check)
[exit 0]

$ bash "$S/automate-lanes.sh" lane-req-version "$L2"
be5e4a72810d
[exit 0]

$ bash "$S/automate-lanes.sh" lane-req-drift "$L2"
same be5e4a72810d
[exit 0]

## 2. baseline: the coordinator's scope re-gate on L2 before any requirement change (no drift line)

$ bash "$S/automate-lanes.sh" lane-scope-check "$L2"
overlap — src/shared.ts shared with L1 (saved brief)
[exit 0]

## 3. the owner rewrites L2's requirement in the primary and publishes it to origin/loomwright-meta (real meta-sync push)

$ diff <(git --git-dir="$SB/origin.git" show "loomwright-meta:$IY") "$P/$IY"
6c6
< Add a report endpoint that returns totals per day.
---
> Add a report endpoint that returns totals per WEEK, and a CSV export of the same totals.
[exit 1]

$ bash "$S/meta-sync.sh" push --branch loomwright-meta --root "$P" --paths-from "$SB/req-paths" --message "y: weekly totals + CSV"
meta_sync: pushed 51a80c7bb9dd17eea15ebbeb7dae563408ce24f4 (1 path(s))
[exit 0]

$ git --git-dir="$SB/origin.git" show "loomwright-meta:$IY" | sed -n "/^## Goal/,/^\$/p"
## Goal
Add a report endpoint that returns totals per WEEK, and a CSV export of the same totals.

[exit 0]

$ sed -n "/^## Goal/,/^\$/p" "$L2/$IY"
## Goal
Add a report endpoint that returns totals per day.

[exit 0]

## 4. (a) the drift line: lane-req-drift and lane-scope-check on the held lane

$ bash "$S/automate-lanes.sh" lane-req-drift "$L2"
drift be5e4a72810d..f3f4d751581d
[exit 0]

$ bash "$S/automate-lanes.sh" lane-scope-check "$L2"
overlap — src/shared.ts shared with L1 (saved brief)
drift — .supervisor/requirements/2026-12-10-y-report.md changed since the brief was saved (be5e4a72810d..f3f4d751581d)
[exit 0]

$ bash "$S/automate-lanes.sh" lane-status "$PRF" --inbox
lane-status: inbox — 2 pending human question call(s), oldest first
2026-12-10T15:45:43Z L1 scope_hold AUT-OVERLAP — L1 is held before its Supervisor phase (scope_hold): run lane-scope-check L1 — clear ⇒ lane-scope-decide L1 continue; otherwise ask the owner
    options: Serialize | Continue in parallel | Defer to next wave | Revise
2026-12-10T15:45:44Z L2 scope_hold AUT-OVERLAP — L2 is held before its Supervisor phase (scope_hold): run lane-scope-check L2 — clear ⇒ lane-scope-decide L2 continue; otherwise ask the owner
    options: Serialize | Continue in parallel | Defer to next wave | Revise
[exit 0]

## 5. (b) continue refused: without any gate, and with only the overlap answer (--gate AUT-OVERLAP) — exit 1, nothing written

$ sums
3842190797 1097 3948559701 516 3404703320 253 0
[exit 0]

$ bash "$S/automate-lanes.sh" lane-scope-decide "$L2" continue --owner-command "/loomwright:automate --parallel 2"
lane-scope-decide: refused — L2 — the requirement re-check reads drift — .supervisor/requirements/2026-12-10-y-report.md changed since the brief was saved (be5e4a72810d..f3f4d751581d) — continue needs the owner's AUT-DRIFT answer (--gate AUT-DRIFT); nothing written
[exit 1]

$ sums
3842190797 1097 3948559701 516 3404703320 253 0
[exit 0]

$ bash "$S/automate-lanes.sh" lane-scope-decide "$L2" continue --gate AUT-OVERLAP --owner-command "/loomwright:automate --parallel 2"
lane-scope-decide: refused — L2 — the requirement re-check reads drift — .supervisor/requirements/2026-12-10-y-report.md changed since the brief was saved (be5e4a72810d..f3f4d751581d) — continue needs the owner's AUT-DRIFT answer (--gate AUT-DRIFT); nothing written
[exit 1]

$ sums
3842190797 1097 3948559701 516 3404703320 253 0
[exit 0]

$ drv "$L2" 2 --session-id coord-1 | jq -c "{do, step, pause_reason}"
{"do":"park","step":"plan-result","pause_reason":"scope_hold"}
[exit 0]

## 6. (c) the owner answers AUT-DRIFT Revise: the lane copy is refreshed from origin/loomwright-meta, then released

$ bash "$S/automate-lanes.sh" lane-scope-decide "$L2" revise --gate AUT-DRIFT --gate AUT-OVERLAP --owner-command "/loomwright:automate --parallel 2"
lane-scope-decide: released L2 (revise) — keep off: src/shared.ts
lane-scope-decide: relaunch — recorded: lane-launch <sandbox>/primary-lanes/automate-2026-12-10-120000/L2 --continue --owner-command /loomwright:automate --parallel 2
[exit 0]

$ sed -n "/^## Goal/,/^\$/p" "$L2/$IY"
## Goal
Add a report endpoint that returns totals per WEEK, and a CSV export of the same totals.

[exit 0]

$ sed -n "/^## Progress/,\$p" "$L2/.supervisor/automate/$PAR-L2.md" | tail -n 3
- 2026-12-10T15:45:44Z requirement version be5e4a72810d planned from .supervisor/requirements/2026-12-10-y-report.md
- 2026-12-10T15:45:44Z scope_hold — .supervisor/jobs/pending/L2-brief.md saved; held before the Supervisor phase for the coordinator's scope re-gate (lane-scope-check)
- 2026-12-10T15:45:48Z scope re-gate released (revise) — keep off: src/shared.ts
[exit 0]

$ tail -n 2 "$PRF"
- 2026-12-10T15:45:40Z run created
- 2026-12-10T15:45:48Z scope re-gate: L2 revise — re-runs its Launch Pad phase (AUT-DRIFT, AUT-OVERLAP) on the current requirement, .supervisor/requirements/2026-12-10-y-report.md from origin/loomwright-meta
[exit 0]

$ cat "$SB/rec.log"
lane-launch <sandbox>/primary-lanes/automate-2026-12-10-120000/L2 --continue --owner-command /loomwright:automate --parallel 2
[exit 0]

## 7. (c) the relaunched lane calls its driver with no --result (the park's own instruction): a NEW Launch Pad phase

$ drv "$L2" 2 --session-id coord-1 --owner-command "/loomwright:automate --parallel 2" > "$SB/spawn-L2.json"; jqs < "$SB/spawn-L2.json"
{"do":"spawn","step":"plan","phase":"launch-pad","pause_reason":null,"sidecar":"automate-2026-12-10-120000-L2.launch-pad-result.md","prompt":"/loomwright:launch-pad goal: .supervisor/requirements/2026-12-10-y-report.md --source-requirement .supervisor/requirements/2026-12-10-y-report.md — If the requirement file at .supervisor/requirements/2026-12-10-y-report.md has an ## Outcomes Rubric section, copy it verbatim into the saved brief during Phase 5 (PACKAGE — Brief Assembly). Do not paraphrase, do not drop items, do not reformat. When L"}
[exit 0]

$ launch_pad_stand_in "$L2" 2 L2-brief-r2.md "src/b/two.ts src/b/csv.ts"
stand-in read .supervisor/requirements/2026-12-10-y-report.md (## Goal: Add a report endpoint that returns totals per WEEK, and a CSV export of the same totals.) -> wrote .supervisor/jobs/pending/L2-brief-r2.md
[exit 0]

$ cat "$L2/.supervisor/jobs/pending/L2-brief-r2.md"
# Supervisor Job: L2-brief-r2.md

## Task
**Goal:** Add a report endpoint that returns totals per WEEK, and a CSV export of the same totals.

**Source requirement:** .supervisor/requirements/2026-12-10-y-report.md

## Subtask Contracts
```yaml
lanes:
  - "src/b/two.ts"
  - "src/b/csv.ts"
```
[exit 0]

$ drv "$L2" 2 --result "$(jq -cn --arg f "$L2/.supervisor/automate/$(jq -r .sidecar "$SB/spawn-L2.json")" "{launch_pad_result_file: \$f, session_id: \"lp-L2-r2\"}")" --session-id coord-1 | jqs
{"do":"park","step":"plan-result","phase":null,"pause_reason":"scope_hold","sidecar":null,"prompt":""}
[exit 0]

$ sed -n "/^## Progress/,\$p" "$L2/.supervisor/automate/$PAR-L2.md" | tail -n 4
- 2026-12-10T15:45:49Z session_id lp-L2-r2 (.supervisor/requirements/2026-12-10-y-report.md) phase=launch-pad
- 2026-12-10T15:45:49Z launch-pad saved .supervisor/jobs/pending/L2-brief-r2.md
- 2026-12-10T15:45:49Z requirement version f3f4d751581d planned from .supervisor/requirements/2026-12-10-y-report.md
- 2026-12-10T15:45:49Z scope_hold — .supervisor/jobs/pending/L2-brief-r2.md saved; held before the Supervisor phase for the coordinator's scope re-gate (lane-scope-check)
[exit 0]

$ bash "$S/automate-lanes.sh" lane-req-drift "$L2"
same f3f4d751581d
[exit 0]

$ bash "$S/automate-lanes.sh" lane-scope-check "$L2"
overlap — src/shared.ts shared with L1 (saved brief)
[exit 0]

## 8. AC 7 live: released on the revised brief, then the requirement changes again before the build — RUN parks on the drift

$ bash "$S/automate-lanes.sh" lane-scope-decide "$L2" continue --gate AUT-OVERLAP --owner-command "/loomwright:automate --parallel 2"
lane-scope-decide: released L2 (continue)
lane-scope-decide: relaunch — recorded: lane-launch <sandbox>/primary-lanes/automate-2026-12-10-120000/L2 --continue --owner-command /loomwright:automate --parallel 2
[exit 0]

$ bash "$S/meta-sync.sh" push --branch loomwright-meta --root "$P" --paths-from "$SB/req-paths" --message "y: UTC note"
meta_sync: pushed 020cbb802919b5c6dca032c25116e98c748ee838 (1 path(s))
[exit 0]

$ git --git-dir="$SB/origin.git" show "loomwright-meta:$IY" | tail -n 3

## Note
Totals are in UTC.
[exit 0]

$ drv "$L2" 2 --session-id coord-1 | jqs
{"do":"park","step":"run","phase":null,"pause_reason":"scope_hold","sidecar":null,"prompt":""}
[exit 0]

$ sed -n "/^## Progress/,\$p" "$L2/.supervisor/automate/$PAR-L2.md" | tail -n 2
- 2026-12-10T15:45:50Z scope re-gate released (continue)
- 2026-12-10T15:45:51Z scope_hold — requirement drift f3f4d751581d..3fc61ad372b6 (.supervisor/requirements/2026-12-10-y-report.md); held before the Supervisor phase for the coordinator's drift question (lane-scope-check)
[exit 0]

$ ls "$L2/.supervisor/config.json" "$L2/.supervisor/automate/$PAR-L2.config-backup.json" 2>&1
ls: <sandbox>/primary-lanes/automate-2026-12-10-120000/L2/.supervisor/automate/automate-2026-12-10-120000-L2.config-backup.json: No such file or directory
ls: <sandbox>/primary-lanes/automate-2026-12-10-120000/L2/.supervisor/config.json: No such file or directory
[exit 1]

$ bash "$S/automate-lanes.sh" lane-scope-check "$L2"
overlap — src/shared.ts shared with L1 (saved brief)
drift — .supervisor/requirements/2026-12-10-y-report.md changed since the brief was saved (f3f4d751581d..3fc61ad372b6)
[exit 0]

$ bash "$S/automate-lanes.sh" lane-status "$PRF" --inbox | grep -A1 " L2 "
2026-12-10T15:45:51Z L2 scope_hold AUT-DRIFT — L2 is held before its Supervisor phase: its requirement changed since the brief was saved (scope_hold — requirement drift): run lane-scope-check L2, then ask the owner — lane-scope-decide L2 revise | continue | defer --gate AUT-DRIFT
    options: Revise | Continue anyway | Defer
[exit 0]

## 9. side effects: every call the recorder and the gh / claude stubs saw (relaunches only; no notify, watch, gh or model session)

$ cat "$SB/rec.log"
lane-launch <sandbox>/primary-lanes/automate-2026-12-10-120000/L2 --continue --owner-command /loomwright:automate --parallel 2
lane-launch <sandbox>/primary-lanes/automate-2026-12-10-120000/L2 --continue --owner-command /loomwright:automate --parallel 2
[exit 0]
````

## The sandbox script

````bash
#!/usr/bin/env bash
# drift-sandbox.sh — Validation 5 sandbox for held-lane requirement drift.
# Runs the REAL scripts of the checkout under test (lane-create, the driver, lane-scope-check,
# lane-scope-decide, meta-sync, setup-memory) against a scratch repo with a local bare origin and a
# metadata branch (branch mode on). No network: origin is a local bare repo; `gh` and `claude` are
# offline stubs first on PATH. Every command is printed as `$ <command>` before its output and `[exit N]`.
set -u
CHECKOUT="${1:?usage: drift-sandbox.sh <checkout> <sandbox dir>}"
SB="${2:?usage: drift-sandbox.sh <checkout> <sandbox dir>}"
S="$CHECKOUT/loomwright/scripts"
rm -rf "$SB"; mkdir -p "$SB/home" "$SB/bin" "$SB/seed"
export HOME="$SB/home" GIT_CONFIG_NOSYSTEM=1 GIT_TERMINAL_PROMPT=0
export GIT_AUTHOR_NAME=sandbox GIT_AUTHOR_EMAIL=sandbox@example.invalid GIT_COMMITTER_NAME=sandbox GIT_COMMITTER_EMAIL=sandbox@example.invalid
unset LOOMWRIGHT_PHASE_DIR LOOMWRIGHT_GH_BIN LOOMWRIGHT_HOST_STATE_DIR CLAUDE_PROJECT_DIR 2>/dev/null
# offline stubs: gh fails every call; claude answers --help only (phase-check) and refuses any session
printf '#!/usr/bin/env bash\nprintf "gh %%s\\n" "$*" >> "%s/rec.log"\necho "gh: offline sandbox ($*)" >&2\nexit 1\n' "$SB" > "$SB/bin/gh"
printf '#!/usr/bin/env bash\ncase "$*" in *--help*) echo "Usage: claude [options] --permission-prompt-tool <tool> --allowedTools <tools> --disallowedTools <tools>"; exit 0 ;; esac\nprintf "claude %%s\\n" "$*" >> "%s/rec.log"\necho "claude: offline sandbox — no model session ($*)" >&2\nexit 1\n' "$SB" > "$SB/bin/claude"
# recorder for the side-effect commands (desktop notify, merge watcher, the lane relaunch)
printf '#!/usr/bin/env bash\nprintf "%%s\\n" "$*" >> "%s/rec.log"\necho "recorded: $*"\n' "$SB" > "$SB/bin/rec"
chmod +x "$SB/bin/gh" "$SB/bin/claude" "$SB/bin/rec"
export PATH="$SB/bin:$PATH"
export NEXT_STEP_NOTIFY_CMD="$SB/bin/rec notify" NEXT_STEP_WATCH_CMD="$SB/bin/rec watch"
export LOOMWRIGHT_LANES_SCOPE_LAUNCH="$SB/bin/rec lane-launch"
: > "$SB/rec.log"

r() { printf '\n$ %s\n' "$1"; eval "$1" 2>&1; printf '[exit %s]\n' "$?"; }
note() { printf '\n## %s\n' "$*"; }

PAR=automate-2026-12-10-120000
P="$SB/primary"; PRF="$P/.supervisor/automate/$PAR.md"
L1="$SB/primary-lanes/$PAR/L1"; L2="$SB/primary-lanes/$PAR/L2"
IX=.supervisor/requirements/2026-12-10-x-greeting.md
IY=.supervisor/requirements/2026-12-10-y-report.md
TS() { date -u +%Y-%m-%dT%H:%M:%SZ; }

note "0. sandbox: a local bare origin, a primary clone, branch mode on (metadata branch loomwright-meta)"
git init -q --bare "$SB/origin.git"; git --git-dir="$SB/origin.git" symbolic-ref HEAD refs/heads/main
( cd "$SB/seed" && git init -q . && git checkout -q -b main && mkdir -p src/a src/b \
  && echo a > src/a/one.ts && echo b > src/b/two.ts && echo s > src/shared.ts && printf '.supervisor/\n' > .gitignore \
  && git add -A && git commit -qm seed )
git --git-dir="$SB/origin.git" fetch -q "$SB/seed" main:main
git clone -q "$SB/origin.git" "$P"
r 'bash "$S/setup-memory.sh" --root "$P" apply --branch-mode loomwright-meta | tail -n 3'
rm -f "$P"/.gitignore.backup.*
( cd "$P" && git add .gitignore && git commit -qm "branch mode on" )
git --git-dir="$SB/origin.git" fetch -q "$P" main:main
r 'bash "$S/setup-memory.sh" --root "$P" mode'

note "0b. the two requirements (both Touch src/shared.ts), published to origin/loomwright-meta by the real meta-sync push"
mkdir -p "$P/.supervisor/requirements" "$P/.supervisor/automate"
cat > "$P/$IX" <<'EOF'
# X: greeting banner

## Status: open

## Goal
Print a greeting banner at start-up.

## Touches
src/a/
src/shared.ts

## Depends on
none
EOF
cat > "$P/$IY" <<'EOF'
# Y: report endpoint

## Status: open

## Goal
Add a report endpoint that returns totals per day.

## Touches
src/b/
src/shared.ts

## Depends on
none
EOF
printf '%s\n%s\n' "$IX" "$IY" > "$SB/req-paths"
r 'bash "$S/meta-sync.sh" init --branch loomwright-meta --root "$P"'
r 'bash "$S/meta-sync.sh" push --branch loomwright-meta --root "$P" --paths-from "$SB/req-paths" --message "requirements x, y"'
r 'git --git-dir="$SB/origin.git" ls-tree -r --name-only loomwright-meta'

note "0c. the coordinator's parent run (--parallel 2, wave 1 = x, y) and the two lanes (real lane-create, meta pull included)"
printf '# Automate Run: %s\n\n## Status: running\n\n## Run Config\n- mode: safe | limit: 5 | trust_unprotected: false\n- parallel: 2\n\n## Queue\n- [ ] %s\n- [ ] %s\n\n## Current\n- item: null | status: null | pr: null | branch: null\n- pause_reason: null\n\n## Progress\n- %s run created\n' \
  "$PAR" "$IX" "$IY" "$(TS)" | bash "$S/automate-helpers.sh" runfile-write "$PRF"
bash "$S/automate-helpers.sh" current-wave "$PRF" --wave 1 --items "$IX,$IY" >/dev/null
r 'bash "$S/automate-lanes.sh" lane-create "$PRF" "$IX" 1 --parallel 2'
r 'bash "$S/automate-lanes.sh" lane-create "$PRF" "$IY" 2 --parallel 2'
[ -f "$L1/.supervisor/lane.json" ] && [ -f "$L2/.supervisor/lane.json" ] || { echo "SANDBOX SETUP FAILED: lanes not created"; exit 1; }

# lane_init <lane dir> <lane n> <item> — the lane's INIT + PICK writes (what the in-lane /automate does
# through the same helpers): the run file from its lane backlog, ## Current set, the `picked` line
lane_init() {
  local d="$1" rf="$1/.supervisor/automate/$PAR-L$2.md"
  printf '# Automate Run: %s — lane L%s\n\n## Status: running\n\n## Source\n- backlog .supervisor/lane-backlog.md\n\n## Run Config\n- mode: safe | limit: 1 | trust_unprotected: false\n\n## Queue\n- [ ] %s\n\n## Current\n- item: null | status: null | pr: null | branch: null\n- pause_reason: null\n\n## Progress\n- %s run created\n' \
    "$PAR-L$2" "$2" "$3" "$(TS)" | bash "$S/automate-helpers.sh" runfile-write "$rf" \
  && bash "$S/automate-helpers.sh" current-set "$rf" --item "$3" --status running --pr null --branch null >/dev/null \
  && bash "$S/automate-helpers.sh" progress-append "$rf" "$(TS) picked $3" >/dev/null
}
# drv <lane dir> <lane n> <args…> — the REAL in-lane driver, run from the lane checkout
drv() { local d="$1" n="$2"; shift 2; ( cd "$d" && bash "$S/automate-next-step.sh" "$d/.supervisor/automate/$PAR-L$n.md" "$@" ); }
# launch_pad_stand_in <lane dir> <lane n> <brief name> <file list> — stands in for the Launch Pad MODEL (no
# model session in this sandbox): it reads the requirement at the path the driver's plan spawn names, writes a
# brief that quotes that file's ## Goal, and writes the LAUNCH_PAD_RESULT sidecar the spawn names
launch_pad_stand_in() {
  local d="$1" n="$2" b=".supervisor/jobs/pending/$3" item goal sc
  item="$(jq -r .prompt "$SB/spawn-L$n.json" | grep -oE '\.supervisor/requirements/[A-Za-z0-9._/-]+\.md' | head -n 1)"
  sc="$(jq -r .sidecar "$SB/spawn-L$n.json")"; case "$sc" in /*) ;; *) sc="$d/.supervisor/automate/$sc" ;; esac
  goal="$(awk '/^## Goal/ { g = 1; next } /^## / { g = 0 } g && NF' "$d/$item")"
  mkdir -p "$d/.supervisor/jobs/pending"
  { printf '# Supervisor Job: %s\n\n## Task\n**Goal:** %s\n\n**Source requirement:** %s\n\n## Subtask Contracts\n```yaml\nlanes:\n' "$3" "$goal" "$item"
    printf '%s\n' $4 | sed 's/.*/  - "&"/'; printf '```\n'; } > "$d/$b"
  printf 'LAUNCH_PAD_RESULT:\n  schema_version: 1\n  status: saved\n  saved_brief_path: %s\n  summary: PASS\n' "$b" > "$sc"
  echo "stand-in read $item (## Goal: $goal) -> wrote $b"
}
jqs() { jq -c '{do, step, phase, pause_reason, sidecar, prompt: (.prompt // "" | .[0:400])}'; }

note "1. both lanes: PICK, the Launch Pad phase spawn, the save — each parks scope_hold (N = 2) with its version recorded"
for n in 1 2; do
  [ "$n" = 1 ] && { d="$L1"; it="$IX"; files="src/a/one.ts src/shared.ts"; } || { d="$L2"; it="$IY"; files="src/b/two.ts src/shared.ts"; }
  lane_init "$d" "$n" "$it"
  r "drv \"\$L$n\" $n --start run --session-id coord-1 --owner-command '/loomwright:automate --parallel 2' > \"\$SB/spawn-L$n.json\"; jqs < \"\$SB/spawn-L$n.json\""
  r "launch_pad_stand_in \"\$L$n\" $n L$n-brief.md '$files'"
  r "drv \"\$L$n\" $n --result \"\$(jq -cn --arg f \"\$L$n/.supervisor/automate/\$(jq -r .sidecar \"\$SB/spawn-L$n.json\")\" '{launch_pad_result_file: \$f, session_id: \"lp-L$n\"}')\" --session-id coord-1 | jqs"
done
r 'sed -n "/^## Progress/,\$p" "$L2/.supervisor/automate/$PAR-L2.md"'
r 'bash "$S/automate-lanes.sh" lane-req-version "$L2"'
r 'bash "$S/automate-lanes.sh" lane-req-drift "$L2"'

note "2. baseline: the coordinator's scope re-gate on L2 before any requirement change (no drift line)"
r 'bash "$S/automate-lanes.sh" lane-scope-check "$L2"'

note "3. the owner rewrites L2's requirement in the primary and publishes it to origin/loomwright-meta (real meta-sync push)"
sed -i.bak 's/^Add a report endpoint that returns totals per day\.$/Add a report endpoint that returns totals per WEEK, and a CSV export of the same totals./' "$P/$IY"; rm -f "$P/$IY.bak"
r 'diff <(git --git-dir="$SB/origin.git" show "loomwright-meta:$IY") "$P/$IY"'
r 'bash "$S/meta-sync.sh" push --branch loomwright-meta --root "$P" --paths-from "$SB/req-paths" --message "y: weekly totals + CSV"'
r 'git --git-dir="$SB/origin.git" show "loomwright-meta:$IY" | sed -n "/^## Goal/,/^\$/p"'
r 'sed -n "/^## Goal/,/^\$/p" "$L2/$IY"'

note "4. (a) the drift line: lane-req-drift and lane-scope-check on the held lane"
r 'bash "$S/automate-lanes.sh" lane-req-drift "$L2"'
r 'bash "$S/automate-lanes.sh" lane-scope-check "$L2"'
r 'bash "$S/automate-lanes.sh" lane-status "$PRF" --inbox'

note "5. (b) continue refused: without any gate, and with only the overlap answer (--gate AUT-OVERLAP) — exit 1, nothing written"
sums() { cksum "$L2/.supervisor/automate/$PAR-L2.md" "$PRF" "$L2/.supervisor/jobs/pending/L2-brief.md" | awk '{ print $1, $2 }' | tr '\n' ' '; wc -l < "$SB/rec.log" | tr -d ' '; }
r 'sums'
r 'bash "$S/automate-lanes.sh" lane-scope-decide "$L2" continue --owner-command "/loomwright:automate --parallel 2"'
r 'sums'
r 'bash "$S/automate-lanes.sh" lane-scope-decide "$L2" continue --gate AUT-OVERLAP --owner-command "/loomwright:automate --parallel 2"'
r 'sums'
r 'drv "$L2" 2 --session-id coord-1 | jq -c "{do, step, pause_reason}"'

note "6. (c) the owner answers AUT-DRIFT Revise: the lane copy is refreshed from origin/loomwright-meta, then released"
r 'bash "$S/automate-lanes.sh" lane-scope-decide "$L2" revise --gate AUT-DRIFT --gate AUT-OVERLAP --owner-command "/loomwright:automate --parallel 2"'
r 'sed -n "/^## Goal/,/^\$/p" "$L2/$IY"'
r 'sed -n "/^## Progress/,\$p" "$L2/.supervisor/automate/$PAR-L2.md" | tail -n 3'
r 'tail -n 2 "$PRF"'
r 'cat "$SB/rec.log"'

note "7. (c) the relaunched lane calls its driver with no --result (the park's own instruction): a NEW Launch Pad phase"
r 'drv "$L2" 2 --session-id coord-1 --owner-command "/loomwright:automate --parallel 2" > "$SB/spawn-L2.json"; jqs < "$SB/spawn-L2.json"'
r 'launch_pad_stand_in "$L2" 2 L2-brief-r2.md "src/b/two.ts src/b/csv.ts"'
r 'cat "$L2/.supervisor/jobs/pending/L2-brief-r2.md"'
r 'drv "$L2" 2 --result "$(jq -cn --arg f "$L2/.supervisor/automate/$(jq -r .sidecar "$SB/spawn-L2.json")" "{launch_pad_result_file: \$f, session_id: \"lp-L2-r2\"}")" --session-id coord-1 | jqs'
r 'sed -n "/^## Progress/,\$p" "$L2/.supervisor/automate/$PAR-L2.md" | tail -n 4'
r 'bash "$S/automate-lanes.sh" lane-req-drift "$L2"'
r 'bash "$S/automate-lanes.sh" lane-scope-check "$L2"'

note "8. AC 7 live: released on the revised brief, then the requirement changes again before the build — RUN parks on the drift"
r 'bash "$S/automate-lanes.sh" lane-scope-decide "$L2" continue --gate AUT-OVERLAP --owner-command "/loomwright:automate --parallel 2"'
printf '\n## Note\nTotals are in UTC.\n' >> "$P/$IY"
r 'bash "$S/meta-sync.sh" push --branch loomwright-meta --root "$P" --paths-from "$SB/req-paths" --message "y: UTC note"'
r 'git --git-dir="$SB/origin.git" show "loomwright-meta:$IY" | tail -n 3'
r 'drv "$L2" 2 --session-id coord-1 | jqs'
r 'sed -n "/^## Progress/,\$p" "$L2/.supervisor/automate/$PAR-L2.md" | tail -n 2'
r 'ls "$L2/.supervisor/config.json" "$L2/.supervisor/automate/$PAR-L2.config-backup.json" 2>&1'
r 'bash "$S/automate-lanes.sh" lane-scope-check "$L2"'
r 'bash "$S/automate-lanes.sh" lane-status "$PRF" --inbox | grep -A1 " L2 "'

note "9. side effects: every call the recorder and the gh / claude stubs saw (relaunches only; no notify, watch, gh or model session)"
r 'cat "$SB/rec.log"'
````
