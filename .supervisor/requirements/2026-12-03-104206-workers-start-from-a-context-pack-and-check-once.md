# Workers start from a context pack and check once

## Status: done
- **PR:** https://github.com/vikashruhilgit/loomwright/pull/1101

**As the** owner running `/automate`,
**I want** each worker to start with the exact files and line ranges its subtask needs, batch its look-ups, run one check command per batch of edits, and wait for long checks without polling,
**so that** workers, the largest cost in an item, make far fewer calls.

## Problem

Workers are ~46% of the Supervisor phase's input. They receive a context digest pointer but still spend ~18–25% of
their input looking things up, issue look-ups one per call, run individual test scripts after small edits, and
poll long-running checks with sleep loops.

## Evidence — observed 2026-12-03 (worker transcripts of the last ~7 `/automate` items)

- 2.2 workers per item, ~78 calls each, ~29M input tokens per item; starting at ~40k and peaking at ~205k.
- Worker input by call kind: test/check runs 22%, look-ups 18%, waiting/polling 9%.
- ~97 test or check runs per item across workers and fixers.
- The worker prompt has no rule to batch independent reads and searches.

## Acceptance criteria

**Part A — context pack**
- [ ] Given a brief with subtasks, when the context digest is built, then each subtask's section names the files, line ranges and short snippets that subtask needs, and the subtask's single check command.
- [ ] Given a subtask whose files cannot be named, when the digest is built, then that section says so and the worker falls back to looking things up.

**Part B — worker behaviour**
- [ ] Given the worker prompt, when it is read, then it says: start from your digest section; issue independent reads and searches together in one message; do not re-read a file unchanged since your last read; run your subtask's check command after a batch of edits, not after each edit.
- [ ] Given a check that runs longer than one tool call, when a worker waits for it, then it starts the check in the background and waits once for completion, rather than looping on sleep or output reads.

**Part C — measured**
- [ ] Given one `/automate` item after the change, when the per-item report's call mix runs, then calls per worker and the worker's look-up and wait/poll shares are lower than the 2026-12-03 baseline.

**Edge cases**
- [ ] Given a check command that fails, when the worker fixes the cause, then re-running the check is allowed (it is not a repeat of unchanged work).

## Non-goals

- No change to the deterministic `outputs_verified` gate or to what the worker must deliver.
- No change to how subtasks are decided.
- Handover between workers (its own story in this set).

## Owner decisions

- 2026-12-03 (this /product-owner session): included in this batch ("Worker efficiency").

## Validation (must pass before merge)

1. **Static — digest suite:** `bash loomwright/scripts/test-context-digest.sh` passes, with cases for per-subtask files, line ranges and check command, and the cannot-name fallback.
2. **Static — budgets:** `bash scripts/check-token-budget.sh` passes, with the worker budget and mirror row updated in the same change.
3. **Static — pre-push:** `bash scripts/ci-local.sh --affected` passes.
4. **Running system — one real item:** the per-item report for one item after the change shows fewer calls per worker than ~78 and lower look-up and wait/poll shares than 18% and 9%.

## Priority: Phase 2

**Rationale:** biggest single saving, but it changes the digest contract and the worker prompt together, so it follows the cheaper MVP stories.

### Assumptions

- The context digest (`build-context-digest.sh`, schema `docs/result-schemas/context-digest.md`) is the place a per-subtask pack belongs.
- Background checks finish with a completion notice that a worker agent can wait on in one call; if a subagent cannot receive one, Part B's waiting rule falls back to the existing `ci-local.sh --wait` exit-3 loop with a longer wait per call.

### Dependencies

- Depends on: per-item report story; Launch Pad prompt split story (both touch `agents/launch-pad.md`)
- Blocks: worker handover story (both touch `agents/worker.md`)

### Risks

- A stale or wrong pack sends a worker to the wrong lines. Mitigation: line ranges are hints; the worker may look up when the pack is wrong.

## Depends on

2026-12-03-104201-per-item-report-shows-model-calls-and-what-they-did.md
2026-12-03-104205-launch-pad-loads-only-the-parts-of-its-prompt-it-needs.md

## Touches

loomwright/agents/worker.md
loomwright/agents/launch-pad.md
loomwright/scripts/build-context-digest.sh
loomwright/scripts/test-context-digest.sh
loomwright/docs/result-schemas/context-digest.md
loomwright/skills/supervisor-readiness/SKILL.md
loomwright/docs/prompt-token-budgets.json
loomwright/docs/ARCHITECTURE_CONTRACTS.md

<!-- loomwright:requirement-closeout -->
## Status: done
- **Completed:** 2026-12-04T13:39:38Z
- **Brief:** .supervisor/jobs/done/2026-12-04-workers-start-from-a-context-pack.md
- **PR:** https://github.com/vikashruhilgit/loomwright/pull/1101
