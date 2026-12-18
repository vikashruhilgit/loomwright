# A run never builds an item another run already finished

## Status: pending

**As an** owner who queues the same requirement in more than one `/automate` plan (on purpose, or from a client such as
Loomwright Studio's requirement list),
**I want** a run to check at pick time whether the item is already done or in flight in another run, and to skip or hold it
instead of building it again,
**so that** one requirement gets one PR, and the other run's queue says where it was done.

## Problem

`automate-next-step.sh` picks the first `- [ ]` row of `## Queue` (`ns_next_item`, line 1885 on `main`, 2026-12-18) with no check
of the item's state elsewhere. `closeout-others` (`skills/automate-loop/per-item-loop.md` "Other runs' merged items") closes
another run's *current* item when its PR merged, but not a still-queued row in that run. Folder intake skips items already
stamped done (`skills/automate-loop/intake.md`), but only when the run is created. So run B, created before run A merged the
item, looks like it will pick the item and build it a second time. That is read from the code, not yet seen in a run, hence
Part A.

## Parts

### Part A — probe: does a run pick an item another run finished?

#### Acceptance Criteria
- [ ] Given a fixture with two run files over the same requirement, run A having merged it (its `## Progress` closeout line and
  a merged PR in the backlog engine's merged read) and run B having it as its next `- [ ]` row, when the driver reaches run B's
  PICK, then a test records whether run B picks it. The result (picked or not) is written in the PR body with the command that
  showed it.
- [ ] Given the probe shows run B does NOT pick it (something else already prevents it), then Parts B and C are dropped, and
  the PR adds only the probe as a regression test and names the mechanism that prevents it.

### Part B — skip an item already done elsewhere (only if Part A shows the pick)

#### Acceptance Criteria
- [ ] Given the next `- [ ]` row is an item `item-state` reads `done` with evidence from another run or a merged PR, when PICK
  runs, then the driver checks it off with the existing writer (`queue-checkoff <runfile> <item> "done in <run_id>, PR #<n>"
  skipped`), appends one `## Progress` line naming that run and PR, cuts no branch, and moves to the next row.
- [ ] Given that skip, then `backlog --json` for run B's item reads the same `done` state as today, and run B's row shows the
  `# skipped: done in <run_id>, PR #<n>` comment a client can read.
- [ ] Given the skip leaves no `- [ ]` row, then the run finalises `done` exactly as when the last item is checked off.

### Part C — hold an item another run is building (only if Part A shows the pick)

#### Acceptance Criteria
- [ ] Given the next row's item is claimed in flight by another unfinished run or lane (`backlog --json` `in_flight` or
  `pr_open` naming a different run), when PICK runs, then this run parks with a new `pause_reason: claimed_elsewhere`, naming
  the claiming run, and releases the run lock (it holds nothing being built). It cuts no branch.
- [ ] Given that park, when the claiming run's PR merges and this run resumes, then Part B's skip applies. When the claiming run
  is retired instead, then resume picks the item normally.
- [ ] Given `pause_reason: claimed_elsewhere`, then it is added wherever the pause-reason enum is defined and documented
  (result schemas, `/backlog`'s `run_pause_reason`), additively.

**Edge cases:**
- [ ] Given `item-state` can't read the item's state (unreadable source), then PICK proceeds as today. It fails toward building,
  never toward silently skipping work, and logs one Progress line saying the check couldn't read.
- [ ] Given a `--parallel` run, then `plan-waves` leaves out an item `item-state` reads `done` when it plans a wave, with the same
  skip line in the coordinator's run file.
- [ ] Given the item is done only by its own `## Status: done` stamp with no run or PR evidence, then it is skipped with
  "stamped done" as the reason.

## Non-goals
- Any Loomwright Studio code. Studio shows the skip in its own requirement
  (`lw-requirements/2026-12-18-182433-rl4-a-requirement-in-more-than-one-run-shows-where-else.md`, Studio repo).
- Catching two runs that are both already past PICK on the same item (honest limit).
- Changing item states or their precedence in `backlog.sh`.

## Owner decisions
- 2026-12-18 (Studio session): when one requirement is done in one run, it should close in the other. A requirement may be in
  several plans, and the first merge wins.
- 2026-12-18: write this as a probe first (PO-DEFECT: "Write it as a probe").

## Priority: MVP
**Rationale:** It decides whether a requirement in two plans costs two PRs and a wasted run.

## Assumptions
- Defect evidence: read, unverified — `automate-next-step.sh` `ns_next_item` (first `- [ ]` row, no state check), read on
  `main` 2026-12-18; not seen in a run.
- `item-state <item> --json` is cheap enough to run once per PICK.
- A skip through `queue-checkoff … skipped` keeps every reader of `## Queue` working (they already handle `# skipped:`).

## Dependencies
- Depends on: none.
- Blocks: Studio `lw-requirements` rl4's "Skipped: done in …" entry.

## Risks
- A new pause reason that a reader treats as unknown. Every consumer of the pause-reason enum must be updated in the same change
  (house rule: a restated list is updated with its authority).
- A false `done` read skips real work. Mitigated by requiring run or PR evidence for a cross-run skip, and naming it in Progress.

## Validation (must pass before merge)
1. **Static — the probe:** a fixture test under `scripts/test-automate-next-step.sh` (or its `fixtures/automate-golden/`) with two
   run files over one item; its result is pasted in the PR.
2. **Static — driver and backlog tests:** cases for the skip, the skip that ends the run, the `claimed_elsewhere` park and its
   resume both ways, the unreadable-state fallthrough, a `--parallel` wave plan, and a stamped-done skip; R12 still passes.
3. **Static — repo gates:** `bash scripts/ci-local.sh --affected` passes, with `check-*.sh` run from both `scripts/` and
   `loomwright/scripts/`.
4. **Running system — two plans, one item:** on a throwaway repo, queue one item in two plans, run and merge it in the first,
   then run the second. It shows the skip line and opens no PR. Both run files are pasted in the PR.

## Depends on
none

## Touches
loomwright/scripts/automate-next-step.sh
loomwright/scripts/automate-helpers.d/backlog.sh
loomwright/scripts/automate-helpers.sh
loomwright/scripts/test-automate-next-step.sh
loomwright/skills/automate-loop/per-item-loop.md
loomwright/skills/automate-loop/resume.md
loomwright/docs/result-schemas/automate-run.md
