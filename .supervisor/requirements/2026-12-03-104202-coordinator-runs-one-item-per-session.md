# The /automate coordinator runs one item per session

## Status: done
- **PR:** https://github.com/vikashruhilgit/loomwright/pull/1081

**As the** owner running `/automate`,
**I want** the driver to refuse to start the next item in the same session that ran the previous one, unless I say otherwise,
**so that** the coordinator's context restarts small for every item instead of piling up across a run.

## Problem

In a sequential run the driver already stops after each merged item (`awaiting_go`) and releases the run lock. A
`/automate --resume` typed in that same session then picks the next item there, so the session keeps everything
from earlier items: reasoning, tool output, side work. The owner's rule "new coordinator session per item" exists
only as habit, and habit did not hold.

## Evidence — observed 2026-12-02 (coordinator transcripts)

- Coordinator sessions average ~270k context per turn (median of 147 sessions); the largest averaged ~500k and peaked at 650–830k.
- Session `5b482f82`: 1,100 calls and 4 compactions, of which only ~33 calls were loop steps.
- A clean single-item coordinator grows from ~120k to ~190k.

## Acceptance criteria

**Happy path**
- [ ] Given a sequential run whose last closed item's coordinator session id (its `session_id <sid> (<item>) phase=driver` Progress line) equals this call's `--session-id`, when the driver reaches PICK for the next item, then it prints the stopped instruction `{"do":"done","status":"stopped","stop":"same_session",…}` with a message telling the owner to start a new session and run `/automate --resume` there, and it picks nothing.
- [ ] Given the same situation and `--same-session` passed, when the driver reaches PICK, then it picks the next item as today and appends one Progress line recording that the owner chose to continue in the same session.
- [ ] Given a `--resume` from a different session id, when the driver reaches PICK, then it picks as today with no extra line.
- [ ] Given the refusal, when the run file is read, then `## Queue` and `## Current` are unchanged and the run lock is not held.

**Edge cases**
- [ ] Given the first item of a new run, when PICK runs, then no refusal happens.
- [ ] Given an item that parked without closing (escalated, no-PR stop, any park) and a resume in the same session that re-picks that same item, when PICK runs, then it proceeds; the rule applies only to starting a different item.
- [ ] Given a `--parallel` coordinator run, when the driver runs, then behaviour is unchanged (the existing `coordinator_run` stop already applies).
- [ ] Given `--same-session`, when the owner re-runs `--resume` later, then the flag is re-passed like the other per-invocation flags `## Run Config` does not keep.

**Error scenarios**
- [ ] Given no `phase=driver` session line for the last closed item (an older run file), when PICK runs, then it proceeds and appends one line saying the same-session check could not run.

## Non-goals

- No automatic start of a new session by the driver.
- No change to `--inline-phases`, the phase sessions or the merge gate.
- No size measurement in the driver: the rule is per item, not per token count.

## Owner decisions

- 2026-12-03 (this /product-owner session): refuse by default, with an explicit flag to continue in the same session ("Refuse, allow override").
- 2026-12-02: "yes these are fine" to the coordinator-per-item change.

## Validation (must pass before merge)

1. **Static — driver suite:** `bash loomwright/scripts/test-automate-next-step.sh` (and its numbered parts) passes, with cases for: same session refused, `--same-session` proceeds and records its line, different session proceeds, first item proceeds, same item re-pick proceeds, missing driver line proceeds with its line, parallel run unchanged.
2. **Static — pre-push:** `bash scripts/ci-local.sh --affected` passes, including the prompt token budget check if `commands/automate.md` grows.
3. **Running system — two items:** in a real two-item run, `/automate --resume` in the first item's session prints the `same_session` stop; the same command in a new session picks item 2.

## Priority: MVP

**Rationale:** the coordinator is the only long-lived session in the flow; this is the change the owner already agreed to.

### Assumptions

- The coordinator's `phase=driver` session line is written for every fresh-phase item (per `run-file.md`'s session_id line).
- A `/loop`-driven resume in the same session counts as same session and needs `--same-session`.

### Dependencies

- Depends on: none
- Blocks: none

### Risks

- Owners who drive runs with `/loop` in one session will be refused until they add the flag. Mitigation: the stop message names the flag.

## Depends on

none

## Touches

loomwright/scripts/automate-next-step.sh
loomwright/scripts/test-automate-next-step.sh
loomwright/scripts/test-automate-next-step.d
loomwright/skills/automate-loop/SKILL.md
loomwright/skills/automate-loop/resume.md
loomwright/commands/automate.md
loomwright/docs/result-schemas/automate-run.md
loomwright/docs/prompt-token-budgets.json
loomwright/docs/ARCHITECTURE_CONTRACTS.md

<!-- loomwright:requirement-closeout -->
## Status: done
- **Completed:** 2026-12-03T11:58:56Z
- **Brief:** .supervisor/jobs/done/2026-12-03-coordinator-runs-one-item-per-session.md
- **PR:** https://github.com/vikashruhilgit/loomwright/pull/1081
