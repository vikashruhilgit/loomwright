<!-- bump: minor -->
Launch Pad reads each phase section of its prompt only at the phase that uses it
`loomwright/agents/launch-pad.md` is now an index: it keeps the frontmatter, the shared contract, the principles and
rules, Phases 1, 2, 2.7 and 7, the flags, the output format and the checklists, and holds Phases 2.5, 3, 4, 5, 5.5
and 6 only as a heading plus one `See` line each. Those six sections moved, byte for byte, into
`loomwright/skills/supervisor-readiness/launch-pad/{feasibility,analyze,decompose,package,plan-review,refine-save}.md`,
and a read table in the index tells the run to `Read` each file on entering its phase, the Phase 5.5 FAIL re-plan
and the Phase 6 lane hold included. Nothing moved under `agents/`, so the agent and skill counts are unchanged, and
nothing was reworded. The new `loomwright/scripts/test-launch-pad-split.sh` checks that the index assembles
(`fixtures/automate-loop-split/assemble.sh`) to the base file byte for byte, that every block names exactly its
file's headings, that no section file is orphaned and that the read table names every file. Every reader of the
moved text follows it: `build-capabilities.sh` retires its `launch-pad PLAN_REVIEW_RESULT` exception (the line now
sits in a file its `agents/` scan does not read; `capabilities.json` is unchanged), `resolve-routing.sh seats`
names `plan-review.md` as the `plan_reviewer` seat's home, the launch-pad loop inventory and `test-loop-inventory.sh`
list the six section files and re-point every moved row, `POINTER_AUDIT.md` rows 7/7b/7c cite `plan-review.md`,
and the tests that read the moved text read the assembled prompt or the section file. Prose citations of
`agents/launch-pad.md` Phase N elsewhere stay as they are and resolve through the index's heading entries. The
token budgets are re-baselined. Evidence from one real Launch Pad phase: `docs/evidence/launch-pad-split-context.md`.
