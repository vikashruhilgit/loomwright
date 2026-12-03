# Reviewers and fixers batch their look-ups and read their rules once

## Status: done
- **PR:** https://github.com/vikashruhilgit/loomwright/pull/1089

**As the** owner running `/automate`,
**I want** the plan reviewer, the code reviewer and the Phase 4.5 fix tasks to batch independent look-ups into one call and not re-read files they already have, and Phase 4.5 to read its protocol once per phase,
**so that** these agents make fewer calls and carry less repeated text in each one.

## Problem

None of the plan-reviewer, code-reviewer or fix-task prompts says to issue independent reads and searches
together, so they go one per call. Agents also re-read files that have not changed. Phase 4.5's instructions say
to read the self-heal protocol "every iteration", so the Supervisor session loads the same ~18k of protocol text
two or more times.

## Evidence — observed 2026-12-03 (transcripts of the last 6–12 `/automate` items)

- 85% of all calls used one tool; 352 calls (9% of input) were a single look-up directly after another single look-up.
- Plan reviewer: 78% of its input went to look-ups; it was the largest re-reader of unchanged files (232k tokens over 12 items).
- 28% of all file reading (721k of 2.6M tokens) re-read a file unchanged since the agent's last read.
- Supervisor sessions read `self-heal-advisory/SKILL.md` and `on-entry.md` twice each (~37k).
- Phase 4.5 reviewers and fixers: ~27% of the Supervisor phase's input.

## Acceptance criteria

**Part A — batching and re-reads (plan reviewer, code reviewer, fix tasks)**
- [ ] Given the plan-reviewer, code-reviewer and fix-task prompts, when they are read, then each states: issue independent reads and searches together in one message, and do not re-read a file unchanged since your last read of it in this task.
- [ ] Given a plan review after the change, when the per-item report's call mix runs, then the plan reviewer's call count per review and its look-up share are lower than the 2026-12-03 baseline.

**Part B — Phase 4.5 protocol read once**
- [ ] Given a Phase 4.5 loop with more than one iteration, when the Supervisor runs it, then `self-heal-advisory/SKILL.md` and `on-entry.md` are read once at phase entry, not again each iteration.
- [ ] Given the session was compacted since the protocol was read, when the next iteration starts, then the protocol is read again (the one case that re-reads).
- [ ] Given `commands/supervisor.md` and `agents/supervisor.md`, when they state when the protocol is read, then both say the same thing in the same change.

**Edge cases**
- [ ] Given look-ups that depend on each other (the second needs the first's result), when an agent runs them, then it may run them in sequence; the rule covers independent ones only.
- [ ] Given a file the agent itself edited, when it needs the file again, then re-reading it is allowed.

## Non-goals

- No change to what the reviewers check or how findings are judged.
- No change to the heal-round limit or the re-review scope (`heal_review_scope` stays as shipped).
- Worker prompts (covered by the worker story in this set).

## Owner decisions

- 2026-12-03 (this /product-owner session): included in this batch ("Batching + read once").

## Validation (must pass before merge)

1. **Static — prompt budgets:** `bash scripts/check-token-budget.sh` passes, with `prompt-token-budgets.json` and the mirror rows in `ARCHITECTURE_CONTRACTS.md` updated in the same change.
2. **Static — pre-push:** `bash scripts/ci-local.sh --affected` passes.
3. **Running system — one real item:** after the change, the per-item report's call mix for one `/automate` item shows plan-reviewer and code-reviewer calls per spawn below the 2026-12-03 baseline, and the Supervisor transcript shows one read of the Phase 4.5 protocol files.

## Priority: MVP

**Rationale:** prompt-only change to three agents and one protocol rule; directly cuts the most frequent call kind.

### Assumptions

- Defect evidence: observed — transcripts of the `/automate` items run 2026-11-11 to 2026-11-21 (the 2026-12-03 analysis).
- The "every iteration" read exists to survive compaction; reading again only after a compaction keeps that safety.
- The fix-task prompt is the one built in `skills/self-heal-advisory/SKILL.md`'s heal loop.

### Dependencies

- Depends on: per-item report story (its Validation reads the call mix)
- Blocks: none

### Risks

- An agent may batch look-ups that were not independent and act on stale assumptions. Mitigation: the rule names independent look-ups only.

## Depends on

2026-12-03-104201-per-item-report-shows-model-calls-and-what-they-did.md

## Touches

loomwright/agents/plan-reviewer.md
loomwright/agents/code-reviewer.md
loomwright/skills/self-heal-advisory/SKILL.md
loomwright/commands/supervisor.md
loomwright/agents/supervisor.md
loomwright/docs/prompt-token-budgets.json
loomwright/docs/ARCHITECTURE_CONTRACTS.md

<!-- loomwright:requirement-closeout -->
## Status: done
- **Completed:** 2026-12-03T16:54:26Z
- **Brief:** .supervisor/jobs/done/2026-12-03-reviewers-batch-lookups-read-once.md
- **PR:** https://github.com/vikashruhilgit/loomwright/pull/1089
