# A resumed Supervisor's FINALIZE children check reads the killed session's log: live evidence

PR: #1190. Date: 2026-12-14. Sandbox: a local repo with a fetch-only bare origin. Its push URL is
`/nonexistent/push-disabled.git`, and `gh` is a stub that answers `[]` to `pr list` / `pr view` and fails everything else.
Nothing was pushed, and no PR was opened anywhere.

## What ran

The plugin tree was #1188's head `67d21588` (the died-phase resume, not yet on main) plus this PR's diff. Every
session loaded it through `--plugin-dir`. The sequence:

1. `/loomwright:automate --folder .supervisor/requirements --limit 1 --non-interactive-fallback` ran one requirement
   with two sequential subtasks (`greetings.txt` = `alpha`, then append `beta`; split reason `file-conflict`).
2. A watcher ran `kill -9` on the Supervisor phase session `7b937b1e` once subtask 1's worker Agent call had returned
   and before any subtask-2 worker was spawned. Log: `TRIGGER: subtask-1 worker Agent call returned …; kill -9 33593 rc=0`.
   The driver recorded `no PR: phase_died (… exit 137)`.
3. `/loomwright:automate --resume --non-interactive-fallback` → `died phase resumed … --continue task:
   2026-12-14-two-greeting-lines … died resume 1 of 2`, and the Supervisor phase was resumed as session `e3a9578a`.

## Where each worker's rows are (the split this PR fixes)

| log | workers with `agent_identity` + `subtask_complete` |
|---|---|
| `7b937b1e….jsonl` (killed session) | subtask 1: `a4723eb54fd7b9fec` |
| `e3a9578a….jsonl` (resumed session) | subtask 2: `a10c37a0bf597cd47` |

## FINALIZE in the resumed session, without `--skip-children-check`

- **Point 5:** `check-children-settled.sh --log .supervisor/logs/e3a9578a-….jsonl --all --expect-id a4723eb54fd7b9fec --expect-id a10c37a0bf597cd47`
  returned `{"status":"settled",…,"job_logs":1}`.
- **write-marker:** `.supervisor/logs/e3a9578a-….finalize-gate` =
  `{"children_check":"settled","children_status":"settled","head_sha":"86c8acd…","ts":"2026-12-14T03:28:48Z"}`.
- **The run went on past FINALIZE:**
  - It committed `86c8acd feat(greetings): add greetings.txt with alpha and beta lines`.
  - Phase 4.5 code-reviewer returned PASS.
  - It stopped only at the push, which the sandbox refuses by design: `no PR: push_failed (git push refused — origin push URL is /nonexistent/push-disabled.git …)`, status `checkpoint`, brief kept in `in-progress/`.

The old live run (before this fix, same shape) stopped at that same point 5 with `children_unsettled: ab960c9a775812276`,
and its brief went to `failed/`.

## The same command on this run's logs, both checkers

- main `9ddbcc29`: `{"status":"unsettled","unsettled_agent_ids":["a4723eb54fd7b9fec"],…}`
- this PR's head `efbf9063`: `{"status":"settled",…,"job_logs":1}`

**Honest note:** the live session ran the PR's first commit. The second commit, which adds the `logs/` basename
guard and changes the header text, was copied into the plugin tree at 03:30, after FINALIZE ran at 03:28. That guard
cannot change this case, because the session log is in `.supervisor/logs/`. The head row above is the head checker
run afterwards on the run's own logs.
