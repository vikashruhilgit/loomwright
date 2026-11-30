<!-- bump: patch -->
A finished /automate run carries no park reason, and PICK waits briefly for the run's own merge closeout
`automate-next-step.sh`'s `## Status: done` exit never cleared `## Current`'s run-level `- pause_reason:`, so a run
whose last park was `run_lock_held` ended `## Status: done` + `- pause_reason: run_lock_held`, and boards and
`/backlog` reported a finished run as lock-parked (issue #1043). The done exit now writes `current-set <runfile>
--pause-reason null` (the run-level form) directly after `## Status: done` and before `trail-pr --reason done`, so
the pushed run file already reads null. That park itself came from PICK parking at once on a lock held for seconds by
this run's own merge-watcher closeout (`owner=automate-closeout:<run_id>`): PICK now retries the acquire up to 12
times, `NEXT_STEP_LOCK_RETRY_SECONDS` (default 5 s) apart, only while the refusal is exactly that holder, re-reading
it on each try; any other holder parks `run_lock_held` at once with no retry, and the own closeout still holding past
the bound parks as before. New golden case `termination-done-clears-pause-reason` (termination-queue-resolved seeded
with `run_lock_held`), `test-automate-next-step.sh` P20 legs for the wait, its bound and other holders, and mutant
pins MD, M8l and M8m. `per-item-loop.md` states the wait, the done reset and the item-labelled evidence verdict;
`run-file.md`'s current-set table gains the done-exit row.
