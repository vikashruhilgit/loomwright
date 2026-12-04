# Launch Pad loads only the parts of its prompt it needs

## Status: done
- **PR:** https://github.com/vikashruhilgit/loomwright/pull/1096

**As the** owner running `/automate`,
**I want** the Launch Pad phase to load each section of its instructions only at the step that uses it,
**so that** its ~46 calls stop re-sending the whole agent prompt.

## Problem

Launch Pad reads its full agent prompt, `agents/launch-pad.md` (~92k characters), in two chunks at the start, on top
of the command text and the readiness skill. That is ~40k tokens of instructions before it looks at the goal,
re-sent on every call of the phase. The Supervisor and `/automate` prompts were already split into sections read on
demand (`skills/automate-loop/` split files, `self-heal-advisory` split files); Launch Pad was not.

## Evidence — observed 2026-12-03 (Launch Pad phase transcripts)

- Every Launch Pad phase read `agents/launch-pad.md` in two chunks (~26k tokens) plus `supervisor-readiness/SKILL.md` (~13k).
- Launch Pad phase: median 46 calls, average ~197k context per call, ~12.5M input tokens per item.

## Acceptance criteria

**Happy path**
- [ ] Given a Launch Pad run, when it starts, then it loads only the core of its instructions (the steps every run needs) and reads each other section only at the step that names it.
- [ ] Given the split, when its sections are compared with today's `agents/launch-pad.md`, then the text is moved, not changed, and a test keeps the index and the section files in step (as `test-automate-loop-split.sh` does for the automate loop).
- [ ] Given a Launch Pad run after the change, when the per-item report runs, then the phase's average context per call is lower than the 2026-12-03 baseline.

**Edge cases**
- [ ] Given a Launch Pad run that needs a rarely used section (for example a re-plan or a lane hold), when it reaches that step, then it reads that section and the run completes as before.
- [ ] Given the section files, when the agent count is checked, then no new file appears under `agents/` (a file there is an agent).

## Non-goals

- No change to what Launch Pad decides, the brief format or Plan Reviewer's gate.
- No rewording of the moved text.

## Owner decisions

- 2026-12-03 (this /product-owner session): included in this batch ("Batching + read once").

## Validation (must pass before merge)

1. **Static — split test:** a new split test passes, proving every moved section is byte-identical to its source text and every section is named by the index.
2. **Static — budgets and doc currency:** `bash scripts/check-token-budget.sh` and `bash scripts/check-doc-currency.sh` pass, with budget entries and mirror rows updated in the same change.
3. **Static — pre-push:** `bash scripts/ci-local.sh --affected` passes.
4. **Running system — one real item:** a Launch Pad phase after the change saves a brief that Plan Reviewer passes, and the per-item report shows a lower average context per call than ~197k.

## Priority: Phase 2

**Rationale:** clear saving but a larger move-only change; the MVP stories cut more per unit of work.

### Assumptions

- Precedent for where split sections live: skill directories (`skills/automate-loop/`, `skills/self-heal-advisory/`). The exact home is the implementer's call; it must not be under `agents/`.

### Dependencies

- Depends on: per-item report story
- Blocks: the worker context-pack story (both touch `agents/launch-pad.md`)

### Risks

- A section that is needed but not read leaves Launch Pad without an instruction. Mitigation: the index names each section's step, and the running-system check covers a full item.

## Depends on

2026-12-03-104201-per-item-report-shows-model-calls-and-what-they-did.md

## Touches

loomwright/agents/launch-pad.md
loomwright/commands/launch-pad.md
loomwright/skills/SKILLS_INDEX.md
loomwright/docs/prompt-token-budgets.json
loomwright/docs/ARCHITECTURE_CONTRACTS.md

<!-- loomwright:requirement-closeout -->
## Status: done
- **Completed:** 2026-12-04T05:46:03Z
- **Brief:** .supervisor/jobs/done/2026-12-03-launch-pad-loads-prompt-parts-on-demand.md
- **PR:** https://github.com/vikashruhilgit/loomwright/pull/1096
