# Evidence — a killed Supervisor phase resumes its saved brief (Validation 4)

Requirement: `.supervisor/requirements/2026-11-21-052813-killed-supervisor-phase-resumes-instead-of-replanning.md`, Validation 4.

**No verdict.** Validation 4 asks for a real killed Supervisor phase: `/automate` on a two-subtask item in a sandbox
repo, the Supervisor phase session killed after its first subtask, then `/automate --resume`. That was **not** run.
Producing it needs live headless `claude` phase sessions (a Launch Pad phase and a Supervisor phase, each spending
tokens) launched and killed from inside a worker session that cannot start them safely, so no live killed phase
exists here. This file therefore carries no PASS verdict line. What it does not show: that Supervisor's own
`--continue task: <id>` skips the finished first subtask. That part is Supervisor's existing resume, unchanged by
this change, and still needs a live run to observe.

## What was run instead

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

## Case 1 — brief in `.supervisor/jobs/in-progress/` (the phase died after Supervisor INIT)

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

## Case 2 — brief still in `.supervisor/jobs/pending/` (the phase died before Supervisor INIT)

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
