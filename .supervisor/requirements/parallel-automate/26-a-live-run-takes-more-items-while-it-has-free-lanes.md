# A live run takes more items while it has free lanes

## Status: pending

**As the** owner of a `/automate --parallel N` run that is live in a checkout,
**I want** one owner-only command that adds requirement items to that run's `## Queue`, which the run's own coordinator picks
at its next lane fill under the same planner rules,
**so that** free lanes fill with work I add, instead of a second plan waiting for the whole live run to finish (one run per
checkout, single drain).

## Problem

Live case (2026-12-19, read-only): run `automate-2026-12-17-202218` (vikashruhilgit/loomwright, `parallel: 5`,
`wave_mode: off (source: profile)`, `limit: 43`) has 21 Queue rows, and its latest fill reads `fill: running 3 of 5 lanes`. Its
slots are free for its own reasons. Slot 1 shares `loomwright/docs/ARCHITECTURE_CONTRACTS.md` with L5. Slot 2 depends on slot 1's
item. A second plan can't use those slots. A host such as Loomwright Studio queues it behind the live run, because the run lock
allows one driver per checkout (`run-lock.sh`). Today the only writers of a run's Queue are intake (at creation), `runfile-write`
and `queue-checkoff`. Nothing adds a row to a live run, and a host must never edit the run file itself.

The planner already fills past a blocked item. In `plan-waves --fill` (`automate-helpers.d/plan-waves.sh` `_pw_fill`, 18.29.0),
every unplaced item gets `start` or its own first `wait` reason, and the loop goes on to the next item. It was probed on
2026-12-19 with six items: blocked, waits-on-blocked, same files, independent, and no `## Depends on`. The independent item
started behind three waiting ones (probe in `planner-probe-2026-12-19.md` beside this draft). So no planner requirement is
needed for look-past. The same probe found two ways an added item can still be useless or harmful, and this command must refuse
both (Part A):
- An item with no `## Depends on` section **depends on every earlier item** (`depends_missing`). Appended at the end, it can't
  start until everything before it has merged.
- A `## Depends on` that doesn't resolve (`unknown dependency …`), or one that forms a cycle, makes `plan-waves` **exit 1 for the
  whole run**. Then `lane-fill` reports `unknown — plan-waves --fill failed` and starts nothing for any item. `plan-waves --lint`
  reads such an item as `Depends on ok`, so lint alone does not catch it.

A refill runs only when something wakes the coordinator. In per-PR mode, lanes.md "Refill" refills after `fleet-closeout` has
removed a lane. A new Queue row with nothing merging wakes nobody.

## Parts

### Part A — `queue-add`: the command, its contract and its refusals

`automate-queue.sh add <runfile> <item>… --by owner --owner-command <cmd> [--json]`. It is a new script, or an arm of an existing
one, whichever the house rules prefer. It is declared in `capabilities.json` `actions` as `automate-queue-add`, with
`manual_only: true` and `effect: local-write`, beside `automate-hold`. Its JSON goes in a new
`docs/result-schemas/automate-queue-add-json.md`.

#### Acceptance Criteria
- [ ] Given a `--parallel N` run (N > 1) whose `## Status:` is `running`, and items that pass every check below, when the owner
  runs `add`, then each item is appended as a `- [ ] <path>` row at the end of `## Queue`, in the order given, by a new
  `runfile.sh` writer (`queue-append`). It uses the same atomic temp-and-rename and the same validation as `runfile-write`. One
  Progress line is written per call (Part C). Exit 0.
- [ ] Given the write, then it happens only while the command holds the run's write exclusion. It takes
  `run-lock.sh acquire --owner automate-queue-add`, retrying for at most 60 s while a coordinator step holds the lock, and
  releases it at once. Or it uses the shorter run-file write claim, if one exists that every Queue writer already takes. The
  implementer names which, with the line that proves every Queue writer honours it. If the lock stays held past the bound, then
  it refuses `run_busy` (exit 3, nothing written), and the caller may retry. It never passes `--force-unlock`.
- [ ] Given any refusal below, then nothing is written to the run file, and the command prints one
  `queue-add: refused <code> — <item>: <plain words>` line per refused item. The JSON has `added: []` and `refused: [{item, code,
  words}]`, and the exit is 3. **All or nothing per call:** if one item is refused, none are added. A caller can drop the refused
  ones and call again.
- [ ] Refusals of the run (whole call):
  - `not_a_run_file`: not a run file.
  - `run_not_live`: `## Status:` is not `running`. That covers `done`, `paused`, a retired or stranded run, and a run under a
    hold, and the words name which one.
  - `not_parallel`: a sequential or `--parallel 1` run (owner, 2026-12-19: parallel runs only).
  - `wave_run`: the run is in wave mode (no `- wave_mode: off` line in `## Run Config`). Owner, 2026-12-19: wave runs are
    refused.
  - `owner_command_missing`: no owner command was given. It matches `automate-hold`'s empty-command refusal.
- [ ] Refusals of an item:
  - `item_missing`: not a regular `*.md` under the checkout.
  - `plan_doc`: a `_BACKLOG-*` plan doc, or a file with a `## Checklist` that intake would read as a backlog doc.
  - `not_ready`: `## Status: proposed|parked`, or a file under `proposed/` (`is_not_ready`).
  - `abandoned`: an ABANDONED stamp.
  - `already_done`: `is_done`, `done_with_escalation`, or `item-state` reads `done` with run or PR evidence.
  - `in_this_run`: already a row of this Queue, checked or not.
  - `in_other_run`: an unchecked row of another unfinished run file in this checkout, or claimed `in_flight` / `pr_open` by
    another run or lane (`backlog --json`).
  - `no_touches`: no usable `## Touches` (`plan-waves --lint` reads it `unknown`), which would run it alone and hold every
    other slot.
  - `no_depends_on`: no parseable `## Depends on` section, which would make it wait on every earlier item.
  - `plan_breaks`: a **dry fill** of this Queue plus the new items fails (`plan-waves <tmp copy> --max N --fill --running
    <lanes>` exits non-zero, for an unknown dependency or a cycle). The words quote the planner's first error line.
- [ ] Given an item that passes, when the dry fill reads it as `wait` (same files, waiting on an item, full), then it is still
  added, and the `queue-add:` line says what it waits on, in the planner's own reason words. Adding does not promise a start.
- [ ] Given `--json`, then the result has `schema_version: 1`, `run_id`, `added: [{item, fill: "start" | "wait", reason}]`,
  `refused: […]`, `limit: {value, processed, unchecked_after}` and `woke: <trigger outcome>`. The fields are additive-only from
  then on.
- [ ] Given a host-started session (`LOOMWRIGHT_HOST` set) whose owner command isn't the owner's, then nothing marks the action
  as callable by the brain. `manual_only: true` is the declaration a host reads. Studio enforces the rest on its side.

### Part B — dedupe at add time, and how it relates to the pick-time skip

#### Acceptance Criteria
- [ ] Given an item another run finished, then `queue-add` refuses it `already_done`, naming the run and PR it was done in.
  It reads the same `item-state` evidence the pick-time skip uses
  (`backlog-for-clients/2026-12-18-182433-a-run-never-builds-an-item-another-run-already-finished.md`, Part B).
- [ ] Given an item queued in another unfinished run, then it is refused `in_other_run`, naming that run. The owner retires it
  there first (owner, 2026-12-19: refuse, never move it).
- [ ] Given that the pick-time item has shipped, then an item that became done elsewhere after it was added is still skipped at
  PICK, or at the fill (its `--parallel` edge case). This requirement adds no second skip path.

### Part C — the `## Progress` record and how `--limit` counts added items

#### Acceptance Criteria
- [ ] Given a successful add, then exactly ONE `## Progress` line is appended through `progress-append`:
  `<ts> queue-add: added <k> item(s) by owner — <item1>, <item2>…; Queue now <n> rows (<u> to do); limit <L>, processed <p>`.
  `<ts>` is UTC (`date -u`). A refused call writes no Progress line.
- [ ] Given `--limit L`, then added items count like any other item: `--limit` still caps PROCESSED items (SKILL.md "--limit N
  caps PROCESSED items, NOT Queue size"), and the stored Queue holds the full list.
- [ ] Given `processed + unchecked rows after the add > L`, then the command still adds, and its line and JSON say how many items
  are past the limit: `<m> item(s) are past limit <L> and will not start in this run unless the limit is raised`. It raises
  nothing by itself (owner, 2026-12-19: add and say so; no refusal, no limit flag).
- [ ] Given that line, then `/backlog`, `lane-status --json` and the run's finalize summary still read the run correctly. Every
  reader of Progress tolerates the new `queue-add:` prefix, as every reader already tolerates `fill:`.

### Part D — the coordinator learns of new items without waiting for an unrelated event

#### Acceptance Criteria
- [ ] Given a successful add, then the command fires `automate-auto-resume.sh fire <runfile> --trigger queue_added` once,
  after releasing the lock. `queue_added` is a new trigger that resumes the coordinator. It obeys the same never-conditions as
  `wave_closed`: the run is held, it isn't `running`, `auto_resume: off`, the token ceiling is hit, an owner question is open,
  or another driver is live (`run-lock.sh probe`), and each of those writes its `auto-resume: held — …` line. It honours
  `LOOMWRIGHT_AUTO_RESUME_LAUNCHER`, so a host such as Studio launches the resume itself, under the claim. The trigger is added
  wherever the trigger enum is defined and documented, in the same change.
- [ ] Given a coordinator session that is live with `lane-wait` armed, then `lane-wait` reports a new event,
  `lane-wait: queue <k> added — <run_id>`. It is keyed by the Queue row count in its seen ledger and reported once. Then the
  live coordinator fills now, and a second coordinator never starts (one driver).
- [ ] Given a resumed coordinator in per-PR mode, then the refill (lanes.md "Refill") runs on every `--resume` that has free slots
  and unplaced `- [ ]` items, not only after `fleet-closeout` removed a lane. The fill ends with `lane-fill <parent_runfile>
  --write` as today.
- [ ] Given the fill, then the added items are planned by the unchanged `plan-waves --fill` with `--parallel`, `## Touches`,
  companions and `## Depends on`, and go through the usage-budget `fit` and the machine-load admission (`hold-for-load`) like any
  other item. Nothing in this requirement starts a lane outside the coordinator.

**Edge cases:**
- [ ] Given two `add` calls at once on one run, then the lock serialises them. The second reads the first's rows, so
  `in_this_run` catches a repeat.
- [ ] Given an add that lands while the coordinator is between `fleet-closeout` and `lane-create`, then the lock makes the add
  wait. The fill reads either the old Queue or the new one, never half of it.
- [ ] Given a run whose last row was checked off just before the add, and which finalized `done`, then the add is refused
  `run_not_live` and never reopens a done run.
- [ ] Given an item path given relative to the checkout or as an absolute path inside it, then the row is written in the same
  form intake writes (relative to the repo root). An absolute path outside the checkout is `item_missing`.
- [ ] Given branch mode (requirements on the meta branch), then `add` refuses an item that isn't on the meta branch's copy
  yet, with the words "push it to the metadata branch first". See the memory note "lane-create needs requirements on meta".

## Non-goals
- A second concurrent run on one checkout (it breaks single drain, and the files overlap blind).
- A host starting lanes itself. The coordinator is the only lane starter (Studio invariant 4; Loomwright single drain).
- Removing or reordering Queue rows of a live run. Retiring a row stays `queue-checkoff … abandoned` and the owner's existing
  routes.
- A sequential run (N = 1) taking items (owner, 2026-12-19).
- Wave-mode runs taking items (owner, 2026-12-19: refused).
- Any Studio code. Studio's control and decision are drafted separately (D156 draft).

## Owner decisions
- 2026-12-19 (Studio session): option A. Loomwright gets an owner-invoked add-to-live-run command. Studio offers it. The run's
  own coordinator picks the items. Rejected: a second run on the same checkout, and Studio starting lanes.
- 2026-12-06 (standing): Studio is a UI for Loomwright, and run logic lives in Loomwright.
- 2026-12-19 (owner, relayed by the Studio watch session): the draft's defaults are accepted. (1) Items past `--limit` are
  added, and the line says they will not start unless the limit is raised. (2) Wave runs are refused. (3) Parallel runs only.
  (4) An item in another unfinished run is refused, never moved. (5) The run lock with a bounded wait; no inbox. A single
  requirement from Studio's Requirements tab comes later, on the Studio side only.

## Priority: MVP
**Rationale:** On the live run, free slots sit empty while queued plans wait. Lanes are the throughput lever the owner is paying
for.

## Assumptions
- Verified, 18.29.0: `plan-waves --fill` fills past blocked, waiting and conflicting items (probe file). Verified: no
  `## Depends on` means it depends on every earlier item. Verified: an unresolvable dependency fails the whole plan, and `--lint`
  doesn't catch it.
- Read, not run: `lane-fill` re-reads the parent run file at each fill (`fill.sh`, `plan-waves "$rf"`), so a new row is
  planned at the next fill with no other change.
- Read, not run: lanes.md "Refill" is tied to a lane's removal. Part D's third criterion rests on this reading. The
  implementer confirms it with a failing test first.
- The run lock is the right write exclusion. Coordinator sessions are short in per-PR mode, so a 60 s bounded wait is usually
  enough. If a coordinator holds the lock for a whole wave, an inbox file the coordinator drains at each fill is the fallback.
  Owner, 2026-12-19: the run lock with a bounded wait; the inbox is not built.

## Dependencies
- Related: `backlog-for-clients/2026-12-18-182433-a-run-never-builds-an-item-another-run-already-finished.md`. This draft reuses
  its `item-state` evidence for `already_done` and does not need it to ship first.
- Blocks: Studio D156 ("Add to the running run").

## Risks
- **Top-up may not fill the slots that are free.** On the live run, the free slots are free because of the run's own shared
  files (`ARCHITECTURE_CONTRACTS.md`) and dependencies. Added items that touch the same hotspot files wait too. The dry fill's
  `wait` reason shows this at add time, so the owner sees it before the owner believes a lane will start.
- **A new trigger and a new lane-wait event are enum additions.** Every consumer must be updated in the same change: Studio's
  `coordinator-wake.ts` mirrors lane-wait's rule, and Studio's Progress readers. A restated list is updated with its authority.
- **Lock contention with a long-held coordinator lock** leads to `run_busy` refusals. The caller retries by hand.
- **`--limit` surprises.** An added item past the limit sits as `- [ ]` and never runs, unless the words make it plain.

## Validation (must pass before merge)
1. **Static, refusals:** one test per refusal code, against fixture run files and items. Include `plan_breaks` for an unknown
   dependency and for a cycle, and `no_depends_on`. Each asserts the run file is byte-unchanged.
2. **Static, happy path:** the add appends rows atomically. Its one Progress line matches the grammar. The dry-fill reason is
   reported. The JSON matches the new schema. The `capabilities.json` action is generated by `build-capabilities.sh`, and its
   check passes.
3. **Static, wake:** `automate-auto-resume.sh decide --trigger queue_added` holds under each never-condition and resumes
   otherwise. `lane-wait` reports `queue <k> added` once. The per-PR refill runs with no lane removed. That last test is written
   first, and it fails before the change.
4. **Static, repo gates:** `bash scripts/ci-local.sh --affected` passes, with `check-*.sh` run from both `scripts/` and
   `loomwright/scripts/`, and the root `test-*.sh` gates.
5. **Running system, live-case check:** on a throwaway repo, run a per-PR `--parallel 3` run whose Queue leaves a slot free:
   two items on the same file, plus one depending on the first. While it's live, `add` an independent item. The fill line goes
   from `running 2 of 3` to `running 3 of 3` with no lane merging. Paste both `fill:` lines and the `queue-add:` line into the
   PR. Then add an item that shares the hotspot file, and show that it's added with its `wait` reason. Then show `run_busy`
   while a coordinator holds the lock, and `run_not_live` on the run once it's done.

## Depends on
none

## Touches
loomwright/scripts/automate-queue.sh
loomwright/scripts/test-automate-queue.sh
loomwright/scripts/automate-helpers.d/runfile.sh
loomwright/scripts/automate-auto-resume.sh
loomwright/scripts/test-automate-auto-resume.sh
loomwright/scripts/automate-lanes.d/status.sh
loomwright/scripts/test-automate-lanes.sh
loomwright/skills/automate-loop/lanes.md
loomwright/skills/automate-loop/helpers.md
loomwright/docs/result-schemas/automate-queue-add-json.md
loomwright/docs/CAPABILITIES_CONTRACT.md
loomwright/capabilities.json
changelog.d/a-live-run-takes-more-items.md

<!-- loomwright:requirement-closeout -->
## Status: done
- **Completed:** 2026-12-29T05:48:35Z
- **Brief:** unknown
- **PR:** https://github.com/vikashruhilgit/loomwright/pull/1254
