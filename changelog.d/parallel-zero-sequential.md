<!-- bump: minor -->
`--parallel 0` runs a single /automate run one item at a time, over the owner's default
On a repo whose automation profile sets a default for how many items run at once, a run could not opt back to one
item at a time, because `--parallel 0` was refused as out of range. Now `--parallel 0` means "one item at a time for
this run": `parallel-resolve --flag 0` prints `none — --parallel 0 asks for a sequential run (source: flag)` without
reading the profile, and `init-check --parallel 0` prints `sequential` (exit 0), so the run starts as a sequential
run with no `- parallel:` line. It shapes only a new run; a resumed run keeps its own Run Config. A host such as
Studio sends exactly the flag a person would type: `--parallel 0`, or `--parallel <N>` for N at once.
