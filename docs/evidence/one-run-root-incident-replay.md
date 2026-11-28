# Evidence: one run root — the 2026-11-28 incident replayed, and a run started in a linked worktree

Change: the state, log, ledger, identity, lifecycle, `pr_created` and run-lock writers resolve `.supervisor/`
through `loomwright/scripts/run-root.sh`'s `lw_run_root` (the run's own checkout, or for a marked worker
worktree the checkout that created it) instead of the repo's first `git worktree list --porcelain` entry.
Recorded 2026-11-29 on macOS (Darwin 25.6.0, git 2.55.0, GNU bash 5.3 on PATH) by the Supervisor's writers
worker (Subtask 2), over base `a755bba`.

Both steps ran in a fresh `mktemp -d` sandbox with `HOME` relocated into it and no system git config, never in
this checkout. Paths print relative to the sandbox as `<sb>`. Each step ran twice: once with the base commit's
scripts (`git archive a755bba loomwright/scripts`, to show the defect) and once with this branch's
`loomwright/scripts/`. The payloads are the hook payload shapes the writers read (SubagentStop,
`PostToolUse[Write]`, `PostToolUse[Task]`), piped in the way `hooks.json` pipes them. The replay driver was a
scratch script outside the repo, not committed. Its commands are shown inline before each output.

## Validation 3 — the incident replayed

A scratch repo, `primary` on `main` plus a linked worktree `linked` (a host-created worktree, never marked).
A SubagentStop payload is piped into `emit-progress-event.sh` from inside `linked`, as in the requirement's
defect reproduction.

**Base `a755bba` (the defect):** the event and the projected `state.md` land in the PRIMARY, and the linked
worktree, where the run lives, gets nothing.

```
$ git init primary && git -C primary commit --allow-empty -m init     # primary on main
$ git -C primary worktree add -b task ../linked                       # a host-created linked worktree
$ cd linked && printf <SubagentStop payload, session cc-uuid-1> | bash emit-progress-event.sh; echo "rc=$?"
rc=0
$ find primary/.supervisor linked/.supervisor
primary/.supervisor
primary/.supervisor/logs
primary/.supervisor/logs/cc-uuid-1.jsonl
primary/.supervisor/state.md
linked/.supervisor: (absent)
```

**This branch:** the event and the projected `state.md` land under `linked/.supervisor/`, and nothing is written
under `primary/.supervisor/`.

```
$ git init primary && git -C primary commit --allow-empty -m init     # primary on main
$ git -C primary worktree add -b task ../linked                       # a host-created linked worktree
$ cd linked && printf <SubagentStop payload, session cc-uuid-1> | bash emit-progress-event.sh; echo "rc=$?"
rc=0
$ find primary/.supervisor linked/.supervisor
primary/.supervisor: (absent)
linked/.supervisor
linked/.supervisor/logs
linked/.supervisor/logs/cc-uuid-1.jsonl
linked/.supervisor/state.md
```

Verdict: PASS for Validation 3

## Validation 4 — a run started in the linked worktree of a scratch clone

A scratch clone `primary` of a scratch origin, plus a linked worktree `linked`. The primary already holds
another run's live state (`other-run-2026-11-21`, `## Worker Results`), the shape the incident overwrote. A
run then starts in `linked/`. INIT acquires the run lock, and Context-Keeper writes `state.md`, which fires the
`seed-run-owner.sh` hook. Execute Manager, at the run root, creates the worker worktree `linked-1`, marks it
with `run-root.sh mark ../linked-1 .` (the line this change adds after each worktree-add site) and spawns the
worker, which fires `emit-agent-identity.sh`. The worker stops inside `linked-1/`, so its SubagentStop hooks
(progress event, token ledger, lifecycle) fire with that cwd. The run then reads its own ledger.

**This branch:** `state.md`, the session log (progress, ledger and lifecycle rows), the identity row, the owner
seed and the run lock are all under `linked/.supervisor/`. The worker worktree gets no `.supervisor/`, and the
primary's `.supervisor/` checksum is unchanged.

```
$ git clone origin primary && git -C primary worktree add -b task ../linked
# the primary already holds ANOTHER run's state (the 2026-11-28 incident: a 2026-11-21 run)
primary/.supervisor checksum before: 2807742850 95

# 1. the run starts in linked/: INIT acquires the run lock and Context-Keeper writes state.md
$ cd linked && bash run-lock.sh acquire --owner supervisor --session-id run-linked-1; echo "rc=$?"
rc=0
$ <PostToolUse[Write] payload for linked/.supervisor/state.md> | bash seed-run-owner.sh; echo "rc=$?"
rc=0

# 2. Execute Manager (at the run root, linked/) creates and marks a worker worktree, spawns the worker
$ git worktree add ../linked-1 feature/1 && bash run-root.sh mark ../linked-1 .
run_root_marked: <sb>/linked-1 -> <sb>/linked
$ <PostToolUse[Task] payload, agentId agent-1> | bash emit-agent-identity.sh; echo "rc=$?"
rc=0

# 3. the worker stops in linked-1/: progress event, token ledger, lifecycle (hooks fire with cwd = the worker worktree)
$ cd linked-1 && <SubagentStop payload, agent agent-1> | bash emit-progress-event.sh; echo "rc=$?"
rc=0
$ cd linked-1 && <SubagentStop payload, agent agent-1> | bash emit-token-ledger.sh; echo "rc=$?"
rc=0
$ cd linked-1 && <SubagentStop payload> | bash emit-lifecycle.sh ended; echo "rc=$?"
rc=0

# 4. the run reads its own ledger from linked/
$ cd linked && bash read-token-ledger.sh --session run-linked-1
INPUT=0 OUTPUT=0 CACHE_READ=0 CACHE_CREATE=0 TOTAL=0 EVENTS=1

# 5. listing
$ find primary/.supervisor linked/.supervisor linked-1/.supervisor
primary/.supervisor
primary/.supervisor/logs
primary/.supervisor/logs/other-run-2026-11-21.jsonl
primary/.supervisor/state.md
linked/.supervisor
linked/.supervisor/logs
linked/.supervisor/logs/cc-linked-1.jsonl
linked/.supervisor/logs/run-linked-1.jsonl
linked/.supervisor/logs/run-linked-1.owner
linked/.supervisor/run.lock
linked/.supervisor/run.lock/meta
linked/.supervisor/state.md
linked-1/.supervisor: (absent)
$ grep -c . linked/.supervisor/logs/run-linked-1.jsonl; jq -r .event linked/.supervisor/logs/run-linked-1.jsonl | sort | uniq -c
3
   1 agent_lifecycle
   1 subtask_complete
   1 token_ledger
$ sed -n "1,4p" linked/.supervisor/state.md
## Session
- session_id: run-linked-1
- branch: task
- status: running
primary/.supervisor checksum after:  2807742850 95
primary/.supervisor UNCHANGED
```

What the listing shows:
- `cc-linked-1.jsonl` is the identity row's log. `emit-agent-identity.sh` keys it by the Claude Code session id.
- The ledger reads `EVENTS=1` with zero token counts because the scratch transcript carries no real usage, so
  the emitter wrote a proxy (transcript-bytes) row. The count shows the reader found the linked run's ledger.
- `state.md`'s reordered header (`branch` before `status`) is `build-state.sh`'s projection, so the projector
  also wrote the linked run's file.

**Base `a755bba`, same driver (the defect):** the run lock and every row (identity, progress, ledger,
lifecycle) go to the PRIMARY. The other run's `state.md` there is overwritten with this run's projection
(`session_id: cc-linked-1`, `branch: main`), which is the incident's overwrite. The base `seed-run-owner.sh`
writes no owner seed at all, because it only reacts to a write of the first-entry checkout's `state.md`. The
linked run's own `state.md` is never projected.

```
$ find primary/.supervisor linked/.supervisor linked-1/.supervisor
primary/.supervisor
primary/.supervisor/logs
primary/.supervisor/logs/cc-linked-1.jsonl
primary/.supervisor/logs/other-run-2026-11-21.jsonl
primary/.supervisor/run.lock
primary/.supervisor/run.lock/meta
primary/.supervisor/state.md
linked/.supervisor
linked/.supervisor/state.md
linked-1/.supervisor: (absent)
$ jq -r '.event // .type' primary/.supervisor/logs/cc-linked-1.jsonl | sort | uniq -c
   1 agent_identity
   1 agent_lifecycle
   1 subtask_complete
   1 token_ledger
$ sed -n "1,3p" primary/.supervisor/state.md        # was: session_id other-run-2026-11-21
## Session
- session_id: cc-linked-1
- branch: main
primary/.supervisor checksum after:  2458506745 186
primary/.supervisor CHANGED
```

Verdict: PASS for Validation 4

## Honest limits

- These are scripted replays of the writers' hook entry points, not a live `/supervisor` session. The Execute
  Manager prose (`run-root.sh mark` after each worktree add) was represented by running the same command by
  hand. `loomwright/scripts/test-run-root.sh` §12 pins that prose, and no live agent run was observed here.
- The FINALIZE readers and the finalize-publish guard (Subtask 3) are not exercised by this file.
- The per-writer, per-checkout guarantee (primary, unmarked linked, marked worker of each, dangling link) is
  asserted for all eleven writers by `loomwright/scripts/test-run-root.sh` §14–§16. This file is the
  end-to-end replay the requirement's Validation steps 3 and 4 ask for.
