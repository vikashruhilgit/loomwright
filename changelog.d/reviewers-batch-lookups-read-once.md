<!-- bump: patch -->
Reviewers and fixers batch their look-ups, and Phase 4.5 reads its protocol once
The plan reviewer, the code reviewer and the Phase 4.5 fix task now each state one rule: issue independent reads
and searches together in one message, and do not re-read a file unchanged since your last read of it in this task.
The rule names independent look-ups only, so a look-up that needs an earlier one's result still runs after it, and
the fix task, the only one of the three that edits, may re-read a file it changed. Supervisor reads
`self-heal-advisory/SKILL.md` and `on-entry.md` once at Phase 4.5 entry and again only after a compaction since that
read; the per-iteration steps in `SKILL.md` still run every iteration. `commands/supervisor.md`,
`agents/supervisor.md` and the skill's file index say the same thing, replacing the old per-iteration read wording.
The 2026-12-03 call-mix analysis motivated it: single look-ups ran one after another, about 28% of file reading
re-read unchanged files, and the plan reviewer spent most of its context on look-ups. A new pin test,
`loomwright/scripts/test-lookup-batching-pins.sh`, fails when the batching line leaves any of the three prompts or
the compaction clause leaves either Supervisor surface, and proves it with its own mutation control. The baseline,
the two measurement commands and the pending after-change measurement are in
`docs/evidence/reviewers-batch-lookups-read-once.md`.
