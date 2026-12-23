<!-- bump: minor -->
Headless /automate runs end with a named outcome at every question
A Product Owner `po_gate: needs_owner (<n> flags)` stop in `/automate "<prompt>"` intake now leaves no run file:
after Product Owner's own flags and draft stories (not re-printed), the run prints
`automate: po_needs_owner_non_interactive (<n> flags)` (`<n>` copied from Product Owner's line) as its last line
and stops, where it used to record a `## Status: done`, `remaining: 0` run file
that read like a finished run. A headless caller that relied on that `done` run file now reads the printed line
instead, and a `/loop /loomwright:automate "<prompt>"` driver stops on it rather than re-ticking. Intake passes
`--non-interactive` to `/product-owner` whenever the coordinator cannot ask, on `--non-interactive-fallback` or when
the ask tool is absent from its tool set. The Queue confirm `AUT-QUEUE` gains the same can't-ask branch:
`automate-helpers.sh queue-confirm --cant-ask flag|no_ask_tool` prints
`skip — cannot ask (<reason>), limit <limit> caps the run`, the engine records one
`skipped AUT-QUEUE: cannot ask (<reason>), limit <limit> caps the run` `## Progress` line and processes the Queue
capped by `--limit` (a lane on its own backlog keeps its lane skip); the interactive path is unchanged.
`AUT-QUEUE` now has a Question-gate inventory row, so it leaves `check-gate-headers.sh`'s G6 grandfather list.
New fixture `loomwright/scripts/fixtures/print-mode-ask-probe.json` records a live probe on Claude Code 2.1.353: a
plain `claude -p` session's `system/init` tool list holds no `AskUserQuestion`, the evidence the inventory cites
for print mode. `test-non-interactive-gates-seam.sh` gains the (p), (q) and (m3) legs; evidence:
`docs/evidence/headless-named-outcomes.md`.
