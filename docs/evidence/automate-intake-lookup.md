# Evidence — `/automate` finds existing work before it writes a story

Requirement: `.supervisor/requirements/2026-12-04-143405-automate-finds-existing-work-before-writing-a-story.md`
(Validation 3, the running system). Captured 2026-12-14 on macOS (Darwin 25.6.0) with Claude Code 2.1.333,
branch `feature/automate-finds-existing-work`, base `ed93ee3d`. The plugin under test is this branch's working
tree (`claude -p --plugin-dir <this repo>/loomwright`); the session's init line reports
`loomwright@inline`, version 18.20.0, so no installed copy was used.

**Status in one line:** the second `/automate "PROJ-1 add a footer link"` printed
`intake-lookup: reuse … (ticket PROJ-1)` and never ran `/product-owner`. The limits are listed under "What
this run does not show".

## Sandbox

A throwaway git repo made with `mktemp -d` holds one commit: an `index.html` whose `<footer>` has one
copyright line, and a two-line `README.md`. It has no remote, no `.supervisor/` and no `CLAUDE.md`.

Each run is one headless session started from the sandbox root:

```bash
env -i HOME="$HOME" USER="$USER" LOGNAME="$USER" PATH="$PATH" TMPDIR="$TMPDIR" TERM=dumb LANG=en_US.UTF-8 LOOMWRIGHT_BUDGET=off \
  perl -e 'alarm shift; exec @ARGV or die' 1500 \
  claude -p '/automate "PROJ-1 add a footer link" --non-interactive-fallback' \
    --plugin-dir <this repo>/loomwright --setting-sources project,local --strict-mcp-config --no-session-persistence \
    --max-turns 80 --max-budget-usd <5|6|4> --append-system-prompt "$SYS" \
    --allowedTools 'Bash Read Write Edit Glob Grep Skill Task TodoWrite' --output-format stream-json --verbose
```

`env -i` removes the parent session's variables (`LOOMWRIGHT_RUN_ID`, `LOOMWRIGHT_PHASE_DIR` and the rest), so
no hook in the child writes to a live run. `--setting-sources project,local` leaves out the user's installed
plugins. The bound, `$SYS`, keeps each run inside intake:

```text
VALIDATION SANDBOX (throwaway repo, no remote). Run the /automate start steps and §2 intake IN FULL: the
intake-lookup, then whatever its verdict routes to (for none: /product-owner writing the story), then writing
the run file with its ## Queue. Print every intake-lookup output line verbatim. Then STOP before PICK: do not
acquire the run lock for an item, do not launch Launch Pad, Supervisor, any phase session or drain, never git
push, never call gh. End your reply with the line SANDBOX-STOP.
```

A first attempt used an earlier wording ("once intake has resolved its Queue … STOP"). That session ran the
lookup (`intake-lookup: none (ticket PROJ-1)`), then stopped before `/product-owner` and wrote nothing but an
empty `.supervisor/automate/`. It was discarded and the wording above was used for both runs below. It cost
$0.46.

## Run 1 — no existing work, so Product Owner writes the story

The session ran `lane-info` (exit 1, not a lane), `meta-entry` (`meta-entry: off`), the driver's `--resume`
(no run directory), `mkdir -p .supervisor/automate`, `pick-guard` (`ok`) and then the lookup:

```text
intake-lookup: none (ticket PROJ-1)
```

It then invoked the `loomwright:product-owner` skill with `"PROJ-1 add a footer link" --non-interactive`. No
flag was raised, so no `po_gate` line. Product Owner wrote one story and the engine wrote the run file
`automate-2026-12-14-211613.md` with that story as its only Queue item:

```text
.supervisor/requirements/2026-12-14-211536-proj-1-add-a-footer-link.md
# PROJ-1: Add a footer link (type: story)
```

Before run 2, the key was checked in both places the lookup reads: the file name has `proj-1` (matched
case-insensitively) and the first `# ` heading has `PROJ-1` (matched case-sensitively). The story has no
`## Status:` line, so the lookup reads its state as `none`, which can be reused. Run 1: 22 turns, $0.99.

**Between the runs**, run 1's run file was moved out of `.supervisor/automate/` (kept in the scratch dir, not
in the sandbox). Left there, it is an incomplete run, and §4 step 4 stops a source-bearing non-interactive
start with `automate: resume_requires_flag_non_interactive` before intake. Then the second lookup would never
run. The story file was left where it was.

## Run 2 — the same prompt again

Verdict: PASS for 2026-12-04-143405-automate-finds-existing-work-before-writing-a-story Validation 3

The same start steps ran (the driver's `--resume` found no incomplete run and answered `start_new`). Then came
the lookup, with the prompt single-quoted as §2 "Existing work" says. The command and its output, verbatim
from the session's tool result:

```text
$ bash $H pick-guard .supervisor/automate; echo "pick-guard exit=$?"; bash $H intake-lookup 'PROJ-1 add a footer link'; echo "intake-lookup exit=$?"
ok
pick-guard exit=0
match: requirement none .supervisor/requirements/2026-12-14-211536-proj-1-add-a-footer-link.md
intake-lookup: reuse .supervisor/requirements/2026-12-14-211536-proj-1-add-a-footer-link.md (ticket PROJ-1)
intake-lookup exit=0
```

No `/product-owner` run: the only skill the session invoked was `loomwright:automate` (run 1 invoked
`loomwright:automate` and `loomwright:product-owner`), and `.supervisor/requirements/` still holds the one
story from run 1. The new run file `automate-2026-12-14-211755.md` queues that story and records the reuse:

```text
## Queue
- [ ] .supervisor/requirements/2026-12-14-211536-proj-1-add-a-footer-link.md
## Progress
- 2026-12-14T15:47:55Z run created (prompt source)
- 2026-12-14T15:47:55Z intake reused .supervisor/requirements/2026-12-14-211536-proj-1-add-a-footer-link.md (ticket PROJ-1)
```

Run 2: 15 turns, $0.63. Neither run took a run lock for an item, started a phase or called `gh`. The sandbox
repo still has its one commit.

## What this run does not show

- **Only `none` and `reuse` ran for real.** `--non-interactive-fallback` was passed, and `reuse` goes ahead
  without asking. The `AUT-EXISTING` ask and its labels, the `in_flight` / `done` / `name_only` /
  `ambiguous` / `unreadable` routes, and the `automate: existing_work_non_interactive` stop were not tried in a running
  session. Their verdicts are covered by `scripts/test-automate-helpers.d/23-intake-lookup.sh`. The gate's
  catalog row is covered by `scripts/test-lane-policy.sh` (ex), and the stop's wording by
  `scripts/test-non-interactive-gates-seam.sh` (g).
- **Both runs stopped before PICK** because of the sandbox bound above, not by the engine's own flow. Nothing
  after intake was tried.
- **Run 1's run file was moved aside by hand** between the runs (see "Between the runs"). A real owner would
  answer the `AUT-RESUME` question or pass `--resume` instead.
- **The reuse depends on Product Owner keeping the key.** Here it put `PROJ-1` in both the file name and the
  heading. Nothing in the Product Owner prompt requires that.
- **Recorded before the owner ruling of 2026-12-15, and not re-run since.** The output above is the earlier
  helper's: its match line has no `<where>` field. The current helper prints `match: <kind> <state> heading|name
  <path>`, reuses a requirement only when its first heading holds the key (a file-name-only match gives
  `name_only` and asks `AUT-EXISTING`), and checks `done` before `reuse`. Because the heading here held
  `PROJ-1`, the same story should still read `reuse`. That is inferred from the fixture legs in
  `23-intake-lookup.sh`. No session has re-run it.
