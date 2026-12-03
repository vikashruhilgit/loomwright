<!-- bump: minor -->
The /automate coordinator runs one item per session
`automate-next-step.sh` no longer picks a different Queue item in the coordinator session that drove the previous
item to its close. The previous item is the last `picked` one; it counts as closed when its `## Queue` row is checked
(`# skipped:` / `# abandoned:` rows included), and its session is the last `session_id <sid> (<item>) phase=driver`
line. The driver now writes that line before a phase spawn and on taking the drain report whenever the item's last one names another session
(it used to write it once per session per item), so a session that returns after another drove the item is named
last again. When that session is this call's `--session-id`, PICK prints
`{"do":"done","status":"stopped","stop":"same_session",…}`, whose message tells the owner to start a new Claude Code
session and run `/automate --resume` there. At PICK entry the stop writes nothing and takes no lock. When the same
call's RECONCILE closes a human-merged item, the stop comes at the `budget` step: the close-out stands and the run
pauses `awaiting_go`. The new per-invocation flag `--same-session` picks anyway and writes one
`same-session: continuing …` line; it is never stored in `## Run Config`. An older run file with no driver line
proceeds with one `same-session check: skipped …` line. The first item of a run, a re-pick of a parked item, an
empty Queue, lanes, `--parallel` coordinator runs and `--inline-phases` (which writes no driver line) are not
checked. An unattended sequential run (`--mode auto-merge`, `/loop`) now stops after each item unless the owner
passes `--same-session`. New test part `test-automate-next-step.d/18-same-session.sh`; evidence in
`docs/evidence/coordinator-one-item-per-session.md`.
