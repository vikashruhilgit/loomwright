# Evidence — a killed Supervisor phase resumes its saved brief (Validation 4)

Requirement: `.supervisor/requirements/2026-11-21-052813-killed-supervisor-phase-resumes-instead-of-replanning.md`, Validation 4.

Verdict: PASS for 2026-11-21-052813-killed-supervisor-phase-resumes-instead-of-replanning Validation 4

A live run was done by hand on 2026-12-14 (02:00–02:40 UTC). It used real `/automate` sessions from a clone of this
branch's plugin at `67d21588` (every session's `system/init` names that clone's `loomwright` 18.19.0, and no other
copy). A real Supervisor phase session was killed with `kill -9` before it opened a PR, then `/automate --resume`
ran. In both cases the driver resumed the saved brief, and no Launch Pad session ran again:

- **in-progress case** (killed after the subtask-1 worker returned): the driver printed `--continue task:`. The
  resumed Supervisor ran subtask 1's deterministic gates on the files already on disk, did not re-implement it, and
  spawned only the subtask-2 worker.
- **pending case** (killed as soon as the session started, while the brief was still in `pending/`): the driver printed
  `job: .supervisor/jobs/pending/…`, and the resumed Supervisor ran that same brief.

Sandbox: local git repos with a fetch-only bare `origin`, a disabled push URL and a stubbed `gh`, so nothing was pushed
and no PR was opened. `<scratch>` stands for the hand-check's scratch directory. Outside the claim: in the
in-progress case the resumed run then stopped at FINALIZE with `children_unsettled`, because the children check read
only the resumed session's log. That gap was fixed separately on main (`resumed-supervisor-children-gate`, #1190).

### Live case 1: brief in `.supervisor/jobs/in-progress/`

The kill (`killer.log`):

```
2026-12-14T02:24:44Z [k2] TRIGGER: subtask-1 worker Agent call returned (toolu_01DmE6irY4NGJsunXMtKAdCt), no subtask-2 worker spawned; session pid 31112 (claude -p --input-format stream-json --output-format stream-json --verbose --strict-mcp-config --per)
2026-12-14T02:24:44Z [k2] kill -9 31112  rc=0
2026-12-14T02:24:44Z [k2] end; wrapper alive=no
```

The instruction the driver printed on `/loomwright:automate --resume --non-interactive-fallback`:

```
{"do":"spawn","step":"run","phase":"supervisor","session":"fresh","invocation":"/loomwright:supervisor --continue task: 2026-12-14-two-greeting-files --non-interactive"}
```

`## Progress`, from the killed phase on (the resume added the lines after `phase_died`):

```
- 2026-12-14T02:22:46Z session_id efc4126c-41a0-4651-afed-e3e0c2973873 (.supervisor/requirements/two-greeting-files.md) phase=launch-pad
- 2026-12-14T02:22:47Z launch-pad saved .supervisor/jobs/pending/2026-12-14-two-greeting-files.md
- 2026-12-14T02:22:47Z auto_review suppressed (backup automate-2026-12-14-021540.config-backup.json) — running the supervisor phase (fresh session)
- 2026-12-14T02:25:08Z auto_review restored (config-restore: original absent)
- 2026-12-14T02:25:08Z session_id 4aaaf7cc-ab2f-4a5e-afd0-8fa3ab2dcbb3 (.supervisor/requirements/two-greeting-files.md) phase=supervisor
- 2026-12-14T02:25:08Z ran /autonomous — no PR: phase_died (phase-wait: died — the session exited with no result line (died_at 2026-12-14T02:24:44Z exit 137))
- trail-gate: clear — no open trail PR; sync skipped — primary checkout is on feature/two-greeting-files, not main
- trail-unstage: skipped — nothing staged
- 2026-12-14T02:26:08Z picked .supervisor/requirements/two-greeting-files.md
- 2026-12-14T02:26:08Z died phase resumed .supervisor/jobs/in-progress/2026-12-14-two-greeting-files.md — --continue task: 2026-12-14-two-greeting-files (brief in .supervisor/jobs/in-progress/); the Supervisor phase died with no PR (phase-wait: died — the session exited with no result line (died_at 2026-12-14T02:24:44Z exit 137)); died resume 1 of 2
- 2026-12-14T02:26:08Z session_id 51f82080-4c74-4b49-9b88-6154d32261a1 (.supervisor/requirements/two-greeting-files.md) phase=driver
- 2026-12-14T02:26:08Z auto_review suppressed (backup automate-2026-12-14-021540.config-backup.json) — running the supervisor phase (fresh session, --continue task: 2026-12-14-two-greeting-files — the checkpointed run, no fresh Launch Pad)
- 2026-12-14T02:29:56Z auto_review restored (config-restore: original absent)
- 2026-12-14T02:29:56Z session_id 18dfaa35-9251-4ab7-849a-629ebbf0c1f3 (.supervisor/requirements/two-greeting-files.md) phase=supervisor
- 2026-12-14T02:29:56Z ran /autonomous — no PR: children_unsettled (FINALIZE children check read only the resumed session log; subtask 1 worker ab960c9a775812276 settled in the crashed session 4aaaf7cc log)
```

No `phase=launch-pad` or `launch-pad saved` line follows the resume, and the launch-pad phase dir still holds only its
one session (`efc4126c-41a0-4651-afed-e3e0c2973873`), last written before the resume.

Top-level Agent spawns, killed session against resumed session (subtask 1 is not re-implemented):

```
killed session 4aaaf7cc:
  loomwright:loomwright:context-keeper | Context-Keeper init ops
  loomwright:loomwright:context-keeper | Context-Keeper preflight record
  loomwright:loomwright:worker | Implement: subtask 1 alpha
resumed session 18dfaa35:
  loomwright:loomwright:context-keeper | CK: record subtask 1 + resume flags
  loomwright:loomwright:worker | Implement: append beta + test
  loomwright:loomwright:context-keeper | CK: record subtask 2 result
  loomwright:loomwright:context-keeper | CK: record FINALIZE stop
```

The resumed session's own gate check on subtask 1's existing output:

```
P=<scratch>/lw/loomwright/scripts; B=.supervisor/jobs/in-progress/2026-12-14-two-greeting-files.md; bash $P/verify-provides.sh --verbose $B 1 --root .; echo "vp=$?"; bash run-tests.sh; echo "tests=$?"; bash $P/check-children-settled.sh --log .supervisor/logs/4aaaf7cc-ab2f-4a5e-afd0-8fa3ab2dcbb3.jsonl --agent-id ab960c9a775812276; echo "cc=$?"
---
{"subtask_id":"1","outputs_verified":[{"kind":"file","path":"greetings.txt","status":"present","check_run":"test -f ./greetings.txt (exit 0)"},{"kind":"symbol","path":"greetings.txt","name":"alpha","status":"present","check_run":"grep -nE -- 'alpha' ./greetings.txt (exit 0)"},{"kind":"file","path":"tests/test_alpha.sh","status":"present","check_run":"test -f ./tests/test_alpha.sh (exit 0)"}],"outputs_gap":"","source":"verify-provides.sh"}
vp=0
PASS tests/test_alpha.sh
tests=0
{"agent_id":"ab960c9a775812276","status":"settled","ended_without_result":false,"rejected_stops":0,"source":"check-children-settled.sh"}
cc=0
```

### Live case 2: brief still in `.supervisor/jobs/pending/`

The kill (`killer3.sh`, as soon as the Supervisor phase session's `system/init` appeared):

```
2026-12-14T02:33:06Z [k3] TRIGGER: session init seen; jobs: .supervisor/jobs/context-digests/2026-12-14-two-greeting-files.md .supervisor/jobs/pending/2026-12-14-two-greeting-files.md
2026-12-14T02:33:06Z [k3] kill -9 97258 97650  rc=0; jobs after: .supervisor/jobs/context-digests/2026-12-14-two-greeting-files.md .supervisor/jobs/pending/2026-12-14-two-greeting-files.md
```

The instruction the driver printed on `--resume`:

```
{"do":"spawn","step":"run","phase":"supervisor","session":"fresh","invocation":"/loomwright:supervisor job: .supervisor/jobs/pending/2026-12-14-two-greeting-files.md --non-interactive"}
```

`## Progress`, from the killed phase on:

```
- 2026-12-14T02:32:59Z session_id 5c53be6f-feb9-4fca-bcde-206f4ecbbacd (.supervisor/requirements/two-greeting-files.md) phase=launch-pad
- 2026-12-14T02:32:59Z launch-pad saved .supervisor/jobs/pending/2026-12-14-two-greeting-files.md
- 2026-12-14T02:32:59Z auto_review suppressed (backup automate-2026-12-14-022827.config-backup.json) — running the supervisor phase (fresh session)
- 2026-12-14T02:33:24Z auto_review restored (config-restore: original absent)
- 2026-12-14T02:33:24Z session_id 148ca104-f0b1-4ac8-8e3d-c15709e0887e (.supervisor/requirements/two-greeting-files.md) phase=supervisor
- 2026-12-14T02:33:24Z ran /autonomous — no PR: phase_died (phase-wait: died — the session exited with no result line (died_at 2026-12-14T02:33:06Z exit 137))
- trail-gate: clear — no open trail PR; sync skipped — already synced (main at origin/main)
- trail-unstage: skipped — nothing staged
- 2026-12-14T02:34:11Z picked .supervisor/requirements/two-greeting-files.md
- 2026-12-14T02:34:11Z died phase resumed .supervisor/jobs/pending/2026-12-14-two-greeting-files.md — job: .supervisor/jobs/pending/2026-12-14-two-greeting-files.md (brief still in .supervisor/jobs/pending/); the Supervisor phase died with no PR (phase-wait: died — the session exited with no result line (died_at 2026-12-14T02:33:06Z exit 137)); died resume 1 of 2
- 2026-12-14T02:34:11Z session_id 043fe50d-0610-45d3-9027-e4d38c1fe972 (.supervisor/requirements/two-greeting-files.md) phase=driver
- 2026-12-14T02:34:11Z auto_review suppressed (backup automate-2026-12-14-022827.config-backup.json) — running the supervisor phase (fresh session)
- 2026-12-14T02:38:57Z auto_review restored (config-restore: original absent)
- 2026-12-14T02:38:57Z session_id 50cc631a-023d-4e5d-a283-9ed735151609 (.supervisor/requirements/two-greeting-files.md) phase=supervisor
- 2026-12-14T02:38:57Z ran /autonomous — no PR: checkpoint (publish_failed: git push -u origin feature/two-greeting-files exited 128 — origin push URL /nonexistent/push-disabled.git is not a git repository; resume with /supervisor --continue task: 2026-12-14-two-greeting-files)
```

The resumed Supervisor took the same brief to `in-progress/`, built both subtasks and committed them locally
(`greetings.txt` = `alpha`, `beta`). It then stopped at the push, which the sandbox disables on purpose. The launch-pad
phase dir still holds only its one session (`5c53be6f-feb9-4fca-bcde-206f4ecbbacd`).

## Hermetic run (before the live run)


The REAL driver (`loomwright/scripts/automate-next-step.sh` from this branch) against a sandbox git repo whose run
file is shaped exactly like a run whose Supervisor phase was killed with no PR: the `launch-pad saved` line, the
Supervisor RUN line (`auto_review suppressed (backup …) — running the supervisor phase (fresh session)`), the
config restore and the no-PR `phase_died` line the driver writes when `phase-wait` reports a died phase. The brief
sits where Supervisor left it. Then the owner's `--resume`, and the instruction the driver printed.

Stubs (all in the sandbox's `bin/`, first on `PATH`; `HOME` sandboxed): `gh` answers `[]` to `pr list` / `pr view`
(no remote, no open PR), and `claude` only answers `--help` with the flag phase-check reads. Nothing else is stubbed:
the run lock, the trail gate, RECONCILE, PICK and the `picked` and `run` steps are the real scripts.

The run file's `(killed after subtask 1)` text is part of the synthetic died line, not an observation.

The sandbox script (`sandbox.sh <driver> <in-progress|pending>`, kept outside the repo):

```bash
#!/usr/bin/env bash
# sandbox.sh <driver> <case: in-progress|pending> — the REAL driver against a sandbox repo whose run file is shaped
# like a run whose Supervisor phase was killed with no PR, then `--resume`
set -u
DRV="$1"; CASE="$2"
SB="$(mktemp -d)"; R="$SB/repo"; mkdir -p "$R" "$SB/bin" "$SB/home"
RUN=automate-2026-12-14-120000; TID=2026-12-14-two-subtask-item; ITEM=.supervisor/requirements/two-subtask-item.md
cd "$R" && git init -q . && git symbolic-ref HEAD refs/heads/main
git -c user.name=ev -c user.email=ev@example.invalid commit -q --allow-empty -m init
mkdir -p .supervisor/automate .supervisor/requirements ".supervisor/jobs/$CASE"
printf '# Two-subtask item\n\n## Goal\nTwo subtasks.\n' > "$ITEM"
printf '# Supervisor Job: two subtasks\n\n## Subtask Structure\n| # | Title |\n|---|---|\n| 1 | first |\n| 2 | second |\n' > ".supervisor/jobs/$CASE/$TID.md"
cat > ".supervisor/automate/$RUN.md" <<RF
# Automate Run: 2026-12-14 sandbox (two-subtask item)
## Status: running
## Source
- prompt sandbox
## Run Config
- mode: safe | limit: 1 | trust_unprotected: false
- auto_review_original: absent | config_backup: $RUN.config-backup.json
## Queue
- [ ] $ITEM
## Current
- item: $ITEM | status: running | pr: null | branch: null
- pause_reason: null
## Progress
- 2026-12-14T10:00:00Z picked $ITEM
- 2026-12-14T10:00:01Z session_id coord-1 ($ITEM) phase=driver
- 2026-12-14T10:20:00Z session_id lp-1 ($ITEM) phase=launch-pad
- 2026-12-14T10:20:00Z launch-pad saved .supervisor/jobs/pending/$TID.md
- 2026-12-14T10:20:01Z auto_review suppressed (backup $RUN.config-backup.json) — running the supervisor phase (fresh session)
- 2026-12-14T11:05:00Z auto_review restored (config-restore: original absent)
- 2026-12-14T11:05:00Z ran /autonomous — no PR: phase_died (phase-wait: died — the session ended without writing its result sidecar (killed after subtask 1))
RF
printf '#!/usr/bin/env bash\ncase "$*" in "pr list"*|"pr view"*) echo "[]" ;; esac\nexit 0\n' > "$SB/bin/gh"
printf '#!/usr/bin/env bash\ncase "$*" in *--help*) echo "Usage: claude [options] --permission-prompt-tool <tool> --allowedTools <tools> --disallowedTools <tools>" ;; esac\nexit 0\n' > "$SB/bin/claude"
chmod +x "$SB/bin/gh" "$SB/bin/claude"
echo "### ls .supervisor/jobs/*"; ( cd "$R" && ls .supervisor/jobs/* )
echo "### ## Progress BEFORE --resume"; sed -n '/^## Progress/,$p' ".supervisor/automate/$RUN.md"
echo "### command: bash automate-next-step.sh --resume .supervisor/automate --run $RUN --session-id coord-ev --non-interactive"
OUT="$(env HOME="$SB/home" PATH="$SB/bin:$PATH" LOOMWRIGHT_PROC_REGISTRY_DIR="$SB/procs" NEXT_STEP_WATCH_CMD=true NEXT_STEP_NOTIFY_CMD=true \
  bash "$DRV" --resume "$R/.supervisor/automate" --run "$RUN" --session-id coord-ev --non-interactive 2>"$SB/err")"; RC=$?
echo "### exit $RC; stderr: $(head -c 600 "$SB/err")"
echo "### the instruction the driver printed (do / step / phase / invocation)"
printf '%s' "$OUT" | jq -c '{do, step, phase, invocation}' 2>/dev/null || printf '%s\n' "$OUT"
echo "### ## Progress AFTER --resume"; sed -n '/^## Progress/,$p' ".supervisor/automate/$RUN.md"
rm -rf "$SB"
```

## Hermetic case 1 — brief in `.supervisor/jobs/in-progress/` (the phase died after Supervisor INIT)

`bash sandbox.sh loomwright/scripts/automate-next-step.sh in-progress`:

```text
### ls .supervisor/jobs/*
2026-12-14-two-subtask-item.md
### ## Progress BEFORE --resume
## Progress
- 2026-12-14T10:00:00Z picked .supervisor/requirements/two-subtask-item.md
- 2026-12-14T10:00:01Z session_id coord-1 (.supervisor/requirements/two-subtask-item.md) phase=driver
- 2026-12-14T10:20:00Z session_id lp-1 (.supervisor/requirements/two-subtask-item.md) phase=launch-pad
- 2026-12-14T10:20:00Z launch-pad saved .supervisor/jobs/pending/2026-12-14-two-subtask-item.md
- 2026-12-14T10:20:01Z auto_review suppressed (backup automate-2026-12-14-120000.config-backup.json) — running the supervisor phase (fresh session)
- 2026-12-14T11:05:00Z auto_review restored (config-restore: original absent)
- 2026-12-14T11:05:00Z ran /autonomous — no PR: phase_died (phase-wait: died — the session ended without writing its result sidecar (killed after subtask 1))
### command: bash automate-next-step.sh --resume .supervisor/automate --run automate-2026-12-14-120000 --session-id coord-ev --non-interactive
### exit 0; stderr: 
### the instruction the driver printed (do / step / phase / invocation)
{"do":"spawn","step":"run","phase":"supervisor","invocation":"/loomwright:supervisor --continue task: 2026-12-14-two-subtask-item --non-interactive"}
### ## Progress AFTER --resume
## Progress
- 2026-12-14T10:00:00Z picked .supervisor/requirements/two-subtask-item.md
- 2026-12-14T10:00:01Z session_id coord-1 (.supervisor/requirements/two-subtask-item.md) phase=driver
- 2026-12-14T10:20:00Z session_id lp-1 (.supervisor/requirements/two-subtask-item.md) phase=launch-pad
- 2026-12-14T10:20:00Z launch-pad saved .supervisor/jobs/pending/2026-12-14-two-subtask-item.md
- 2026-12-14T10:20:01Z auto_review suppressed (backup automate-2026-12-14-120000.config-backup.json) — running the supervisor phase (fresh session)
- 2026-12-14T11:05:00Z auto_review restored (config-restore: original absent)
- 2026-12-14T11:05:00Z ran /autonomous — no PR: phase_died (phase-wait: died — the session ended without writing its result sidecar (killed after subtask 1))
- trail-gate: clear — no open trail PR; sync skipped — base_branch_unresolved
- trail-unstage: skipped — nothing staged
- 2026-12-13T22:26:57Z budget: off (no budget source configured)
- 2026-12-13T22:26:57Z picked .supervisor/requirements/two-subtask-item.md
- 2026-12-13T22:26:57Z died phase resumed .supervisor/jobs/in-progress/2026-12-14-two-subtask-item.md — --continue task: 2026-12-14-two-subtask-item (brief in .supervisor/jobs/in-progress/); the Supervisor phase died with no PR (phase-wait: died — the session ended without writing its result sidecar (killed after subtask 1)); died resume 1 of 2
- 2026-12-13T22:26:58Z session_id coord-ev (.supervisor/requirements/two-subtask-item.md) phase=driver
- 2026-12-13T22:26:58Z auto_review suppressed (backup automate-2026-12-14-120000.config-backup.json) — running the supervisor phase (fresh session, --continue task: 2026-12-14-two-subtask-item — the checkpointed run, no fresh Launch Pad)
```

The driver printed the Supervisor phase spawn `/loomwright:supervisor --continue task: 2026-12-14-two-subtask-item
--non-interactive`, not a Launch Pad phase, and wrote one `died phase resumed … died resume 1 of 2` line after the
new `picked` line.

## Hermetic case 2 — brief still in `.supervisor/jobs/pending/` (the phase died before Supervisor INIT)

`bash sandbox.sh loomwright/scripts/automate-next-step.sh pending`:

```text
### ls .supervisor/jobs/*
2026-12-14-two-subtask-item.md
### ## Progress BEFORE --resume
## Progress
- 2026-12-14T10:00:00Z picked .supervisor/requirements/two-subtask-item.md
- 2026-12-14T10:00:01Z session_id coord-1 (.supervisor/requirements/two-subtask-item.md) phase=driver
- 2026-12-14T10:20:00Z session_id lp-1 (.supervisor/requirements/two-subtask-item.md) phase=launch-pad
- 2026-12-14T10:20:00Z launch-pad saved .supervisor/jobs/pending/2026-12-14-two-subtask-item.md
- 2026-12-14T10:20:01Z auto_review suppressed (backup automate-2026-12-14-120000.config-backup.json) — running the supervisor phase (fresh session)
- 2026-12-14T11:05:00Z auto_review restored (config-restore: original absent)
- 2026-12-14T11:05:00Z ran /autonomous — no PR: phase_died (phase-wait: died — the session ended without writing its result sidecar (killed after subtask 1))
### command: bash automate-next-step.sh --resume .supervisor/automate --run automate-2026-12-14-120000 --session-id coord-ev --non-interactive
### exit 0; stderr: 
### the instruction the driver printed (do / step / phase / invocation)
{"do":"spawn","step":"run","phase":"supervisor","invocation":"/loomwright:supervisor job: .supervisor/jobs/pending/2026-12-14-two-subtask-item.md --non-interactive"}
### ## Progress AFTER --resume
## Progress
- 2026-12-14T10:00:00Z picked .supervisor/requirements/two-subtask-item.md
- 2026-12-14T10:00:01Z session_id coord-1 (.supervisor/requirements/two-subtask-item.md) phase=driver
- 2026-12-14T10:20:00Z session_id lp-1 (.supervisor/requirements/two-subtask-item.md) phase=launch-pad
- 2026-12-14T10:20:00Z launch-pad saved .supervisor/jobs/pending/2026-12-14-two-subtask-item.md
- 2026-12-14T10:20:01Z auto_review suppressed (backup automate-2026-12-14-120000.config-backup.json) — running the supervisor phase (fresh session)
- 2026-12-14T11:05:00Z auto_review restored (config-restore: original absent)
- 2026-12-14T11:05:00Z ran /autonomous — no PR: phase_died (phase-wait: died — the session ended without writing its result sidecar (killed after subtask 1))
- trail-gate: clear — no open trail PR; sync skipped — base_branch_unresolved
- trail-unstage: skipped — nothing staged
- 2026-12-13T22:26:36Z budget: off (no budget source configured)
- 2026-12-13T22:26:37Z picked .supervisor/requirements/two-subtask-item.md
- 2026-12-13T22:26:37Z died phase resumed .supervisor/jobs/pending/2026-12-14-two-subtask-item.md — job: .supervisor/jobs/pending/2026-12-14-two-subtask-item.md (brief still in .supervisor/jobs/pending/); the Supervisor phase died with no PR (phase-wait: died — the session ended without writing its result sidecar (killed after subtask 1)); died resume 1 of 2
- 2026-12-13T22:26:37Z session_id coord-ev (.supervisor/requirements/two-subtask-item.md) phase=driver
- 2026-12-13T22:26:38Z auto_review suppressed (backup automate-2026-12-14-120000.config-backup.json) — running the supervisor phase (fresh session)
```

The same run file against the base driver (`git archive 9ddbcc29 loomwright/scripts`), for comparison. It
re-planned from a fresh Launch Pad phase:

```text
### ls .supervisor/jobs/*
2026-12-14-two-subtask-item.md
### ## Progress BEFORE --resume
## Progress
- 2026-12-14T10:00:00Z picked .supervisor/requirements/two-subtask-item.md
- 2026-12-14T10:00:01Z session_id coord-1 (.supervisor/requirements/two-subtask-item.md) phase=driver
- 2026-12-14T10:20:00Z session_id lp-1 (.supervisor/requirements/two-subtask-item.md) phase=launch-pad
- 2026-12-14T10:20:00Z launch-pad saved .supervisor/jobs/pending/2026-12-14-two-subtask-item.md
- 2026-12-14T10:20:01Z auto_review suppressed (backup automate-2026-12-14-120000.config-backup.json) — running the supervisor phase (fresh session)
- 2026-12-14T11:05:00Z auto_review restored (config-restore: original absent)
- 2026-12-14T11:05:00Z ran /autonomous — no PR: phase_died (phase-wait: died — the session ended without writing its result sidecar (killed after subtask 1))
### command: bash automate-next-step.sh --resume .supervisor/automate --run automate-2026-12-14-120000 --session-id coord-ev --non-interactive
### exit 0; stderr: 
### the instruction the driver printed (do / step / phase / invocation)
{"do":"spawn","step":"plan","phase":"launch-pad","invocation":"/loomwright:launch-pad goal: .supervisor/requirements/two-subtask-item.md --source-requirement .supervisor/requirements/two-subtask-item.md --non-interactive"}
### ## Progress AFTER --resume
## Progress
- 2026-12-14T10:00:00Z picked .supervisor/requirements/two-subtask-item.md
- 2026-12-14T10:00:01Z session_id coord-1 (.supervisor/requirements/two-subtask-item.md) phase=driver
- 2026-12-14T10:20:00Z session_id lp-1 (.supervisor/requirements/two-subtask-item.md) phase=launch-pad
- 2026-12-14T10:20:00Z launch-pad saved .supervisor/jobs/pending/2026-12-14-two-subtask-item.md
- 2026-12-14T10:20:01Z auto_review suppressed (backup automate-2026-12-14-120000.config-backup.json) — running the supervisor phase (fresh session)
- 2026-12-14T11:05:00Z auto_review restored (config-restore: original absent)
- 2026-12-14T11:05:00Z ran /autonomous — no PR: phase_died (phase-wait: died — the session ended without writing its result sidecar (killed after subtask 1))
- trail-gate: clear — no open trail PR; sync skipped — base_branch_unresolved
- trail-unstage: skipped — nothing staged
- 2026-12-13T22:26:44Z budget: off (no budget source configured)
- 2026-12-13T22:26:44Z picked .supervisor/requirements/two-subtask-item.md
- 2026-12-13T22:26:45Z session_id coord-ev (.supervisor/requirements/two-subtask-item.md) phase=driver
```

## Static coverage

`bash loomwright/scripts/test-automate-next-step.sh --part 24-died-phase-resume` drives the same driver through
every case of the requirement (in-progress, pending, checkpoint → `--continue` → died, died Launch Pad phase, a later
save or Revise, done / failed / gone, the `phase_died_resume_limit` park and the re-plan after it, a lane's carried
requirement version and drift park), with one pin mutation per new guard.
