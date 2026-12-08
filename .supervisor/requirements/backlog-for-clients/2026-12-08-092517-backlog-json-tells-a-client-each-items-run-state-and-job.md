# `/backlog --json` tells a client each item's run state and job

## Status: pending

**As an** owner watching my requirements from a client app (Loomwright Studio's per-project requirement list),
**I want** `/backlog --json` to say, for every item, what its claiming run is doing right now and which Supervisor job (brief) was made for it,
**so that** the client shows one correct row per requirement from one Loomwright read, instead of re-deriving state from run files and drifting from Loomwright every release.

## Problem

`automate-helpers.sh backlog --json` is Loomwright's one reader of an item's real state, but two things a row needs are missing (checked in the code on 2026-12-08, Loomwright 18.11.x):

1. **Run state.** A run-claimed item reads only `in_flight` or `pr_open` and names the run. It does not say whether that run's `## Current` item status is `running`, `awaiting_merge`, `escalated`, `failed`, …, nor its `pause_reason`. A client cannot tell "Running" (lock held) from "Waiting for merge" (lock released; another run may start beside it) from "Paused / escalated" (lock held until the owner acts).
2. **Job.** Under fresh phases the run file's `## Progress` gets the pinned `<ts> launch-pad saved <brief>` line. Under `--inline-phases` (what `/autonomous --single-iteration` runs inside `/automate`, and the mode Studio's kernel always uses) the run file records no brief at all (`skills/automate-loop/per-item-loop.md` step 2: "`--inline-phases` writes no such line"). `backlog --json` exposes neither.

## Parts

### Part A — the claiming run's state on each item

#### Acceptance Criteria

**Happy path:**
- [ ] Given an item claimed by an unfinished run whose `## Current` is `- item: <it> | status: awaiting_merge | …` with `pause_reason: awaiting_merge`, when `backlog --json` runs, then that item carries `run_item_status: "awaiting_merge"` and `run_pause_reason: "awaiting_merge"`.
- [ ] Given an item claimed by a running run (`status: running`, `pause_reason: null`), then it carries `run_item_status: "running"` and `run_pause_reason: null`.
- [ ] Given an item claimed through a lane (`lane-status --json`), then the two keys carry that lane's own current item status and pause reason, read from the lane's own state, not the coordinator's.

**Edge cases:**
- [ ] Given an item no run or lane claims (done, open, parked, proposed, unknown, …), then both keys are present and `null`.
- [ ] Given a claiming run file whose `## Current` line is unreadable or carries an off-enum status, then both keys are `null` and the item's `state` and `evidence` are exactly what they are today (the reader fails safe toward "not known", never toward a guessed status).
- [ ] Given any repo, the item `state` values, their precedence (the `backlog.sh` header) and every existing key's value and position are byte-for-byte unchanged; the text board (no `--json`) is unchanged.

### Part B — the job (brief) each item's run made

#### Acceptance Criteria

**Happy path:**
- [ ] Given an `--inline-phases` item whose `/autonomous --single-iteration` pass saved a brief, when the driver records the item's result, then the run file's `## Progress` holds one durable line naming that brief path for that item.
- [ ] Given that line, then it does NOT match the plan-end matcher (`scripts/progress-line-match.sh`'s `plan_end`): `read-token-ledger.sh --per-item` and the `/lanes` step timeline produce the same Launch Pad / Build spans for an inline run as they do today, and no scope hold fires (inline stays refused in N > 1 lanes, unchanged).
- [ ] Given its prefix, then it is registered in the driver's reserved Progress prefixes (`NS_RESERVED_PREFIXES` in `scripts/automate-next-step.sh`), so `test-automate-next-step.sh` R12 still passes.
- [ ] Given an item whose run recorded a brief in either mode (fresh: `launch-pad saved <brief>`; inline: Part B's line), when `backlog --json` runs, then the item carries `job: "<brief path as recorded>"` from the latest run that picked it.
- [ ] Given that item later reads `done`, then `job` still names that brief.

**Edge cases:**
- [ ] Given an item with no recorded brief yet (open, queued, Launch Pad still running, or a run that ended before a save), then `job` is present and `null`.
- [ ] Given an item picked by more than one run, then `job` names the brief of the most recent run that recorded one.
- [ ] Given an inline pass that ended with no brief (Launch Pad aborted or blocked), then no brief line is written and the existing `ran /autonomous — no PR: …` line is unchanged.

## Non-goals
- Any Loomwright Studio code (Studio adopts these keys in its own requirement).
- Changing any item state, the closed state set or its precedence.
- An edit guard on requirement files while a run uses them (Studio's Update lock owns that).
- Paging the single-page 1000-PR merged read (`backlog.sh` header's known honest limit).
- A `schema_version` bump: per `docs/result-schemas/schema-versioning.md`, additive keys keep the version (the `lane-status-json` `run_status` / `park_reason` precedent).

## Owner decisions
- 2026-12-08 (this session): Loomwright works out an item's real state; a client shows it. Studio reads `backlog --json` rather than re-deriving state from run files (`kernel/src/automate/run-history.ts` copies Loomwright's reader today).
- 2026-12-08: an edit guard on requirement files is out of scope for Loomwright.

## Priority: MVP
**Rationale:** Studio's requirement-list page needs both to show Running vs Waiting for merge vs Paused, and to show the job on the row before the run is done; without them Studio keeps a second, drifting copy of Loomwright's state logic.

## Assumptions
- The `/autonomous` pass reports its brief as `AUTONOMOUS_RUN`'s `brief_path` (`docs/result-schemas/autonomous-run.md`), and the inline driver step that writes `ran /autonomous → PR …` (`automate-next-step.sh` `run-record`) can read it. If it cannot, the brief is read from the pass's `LAUNCH_PAD_RESULT` `saved_brief_path` the driver already parses.
- A recorded brief path can move (`pending/` → `in-progress/` → `done/` or `failed/`); `job` names the path as recorded, and a client resolves the moved file by basename under `.supervisor/jobs/`.
- Run files that recorded the brief stay readable where `backlog` already reads them (this checkout, or the metadata branch in branch mode).
- Existing `backlog --json` readers (`scripts/build-floor.sh`, `scripts/session-resume.sh`) ignore unknown keys.

## Dependencies
- Depends on: none.
- Blocks: Studio's requirement-list rows (Studio-side requirement, written separately).

## Risks
- A new inline Progress line that a reader's own pattern matches by accident (the 2026-10-21 timeline drift); mitigated by the plan-end AC and R12.
- Two key names that read as run-level (`lane-status --json` already has run-level `run_status` / `park_reason`); the `run_item_` prefix keeps them distinct.

## Validation (must pass before merge)
1. **Static — backlog engine tests:** `scripts/test-automate-helpers.d/18-backlog.sh` gains cases for: an `awaiting_merge` claim, a `running` claim, a lane claim, an unclaimed item (both keys `null`), an unreadable `## Current` (keys `null`, `state` unchanged), `job` from a fresh-phase line, from an inline line, kept after `done`, latest-run wins, and `null` with no brief; and a byte-for-byte check that every pre-existing key and the text board are unchanged on the existing fixtures.
2. **Static — driver tests:** `scripts/test-automate-next-step.sh` gains an inline-phases case where the pass saved a brief (one brief line, right path) and one where it did not (no line); R12 passes with the new prefix; `scripts/test-read-token-ledger.sh` shows identical spans for an inline run file with the new line.
3. **Static — repo gates:** `bash scripts/ci-local.sh --affected` passes, including `check-doc-currency.sh`, `check-contract-parity.sh` and the `automate-helpers` help goldens.
4. **Running system — one real run:** on a throwaway repo, one `/automate --backlog <one-item plan> --inline-phases` run; while it is parked `awaiting_merge`, `automate-helpers.sh backlog --json` shows the item with `run_item_status: "awaiting_merge"`, `run_pause_reason: "awaiting_merge"` and `job` naming the saved brief; the output is pasted in the PR.

## Depends on
none

## Touches
loomwright/scripts/automate-helpers.d/backlog.sh
loomwright/scripts/automate-next-step.sh
loomwright/scripts/automate-helpers.d/runfile.sh
loomwright/scripts/test-automate-helpers.d/18-backlog.sh
loomwright/scripts/test-automate-next-step.sh
loomwright/scripts/test-read-token-ledger.sh
loomwright/scripts/fixtures/automate-helpers-help/backlog.golden
loomwright/commands/backlog.md
loomwright/skills/automate-loop/per-item-loop.md
loomwright/skills/automate-loop/run-file.md
loomwright/skills/automate-loop/helpers.md
loomwright/docs/result-schemas/automate-run.md
loomwright/docs/result-schemas/schema-versioning.md
changelog.d
