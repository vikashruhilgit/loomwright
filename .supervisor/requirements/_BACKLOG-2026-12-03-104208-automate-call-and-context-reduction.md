# /automate call and context reduction — plan doc (index document, not an implementable item)

## Status: done (index document — nothing to implement)

## Why now
An `/automate` item costs ~80M input tokens over ~524 model calls at ~150k average context per call (analysis of
the items run 2026-11-11 to 2026-11-21, done 2026-12-02/03). Where it goes: Supervisor phase ~80% (workers 37%,
Phase 4.5 review rounds 21%, main session 19%), Launch Pad 16%, review drain 3%. 85% of calls use one tool;
look-ups are the most common call kind (~25% of input); 28% of file reading re-reads unchanged files; 41% of the
Supervisor phase's input is each call's starting load re-sent. The coordinator session averages ~270k per turn
because it keeps every item it ran. This set cuts the number of calls and the size of each.

## Owner decisions
none recorded

## Order
| Item | Delivers | Depends on | Can run in parallel with |
|---|---|---|---|
| 01 per-item report shows calls | calls, average and starting context, call mix per item/phase/agent | none | 02 |
| 02 coordinator one item per session | driver refuses a second item in the same session unless `--same-session` | none | 01 |
| 03 phases start without unused connectors | phase and lane sessions load no personal connectors | 01 | 04 |
| 04 reviewers and fixers batch, rules read once | fewer look-up calls; Phase 4.5 protocol read once | 01 | 03 |
| 05 Launch Pad loads its prompt in parts | Launch Pad prompt split into on-demand sections | 01 (and 04: shared budget files) | none |
| 06 workers start from a context pack | per-subtask pack, batched look-ups, one check, no polling | 01, 05 | none |
| 07 worker handover | a worker past a limit hands over to a fresh one | 06, 01 | none |

## Run
/automate --backlog .supervisor/requirements/_BACKLOG-2026-12-03-104208-automate-call-and-context-reduction.md --parallel 2
N = 2: the widest waves (1 and 2) hold two items with disjoint Touches; waves 3–5 hold one item each, and every item changes prompts or the driver, so a wave PR stays small enough to review.
wave 1: 01, 02
wave 2: 03, 04
wave 3: 05
wave 4: 06
wave 5: 07
Serialisations: 05 waits on 04: both edit `loomwright/docs/prompt-token-budgets.json` and `loomwright/docs/ARCHITECTURE_CONTRACTS.md`. 06 waits on 05: both edit `loomwright/agents/launch-pad.md`. 07 waits on 06: both edit `loomwright/agents/worker.md`.
Hotspots: `prompt-token-budgets.json` and `ARCHITECTURE_CONTRACTS.md` (owned by 02 in wave 1, 04 in wave 2); the existing `.agent/companions.json` rule for `loomwright/agents/*.md` already adds both, so no new companions rule is proposed. If 05 places its sections in a NEW skill directory, the existing new-skill companions rule adds the top-level docs (`CLAUDE.md`, `README.md`, …) to it.
Run rule: measure each later item with 01's report and record the before/after figures in its PR.

## Considered and not queued
- Narrow Phase 4.5 re-reviews to the last fix's files (switch `heal_review_scope` from `shadow` to `files`): already built ([#781](https://github.com/vikashruhilgit/loomwright/pull/781)); its shadow report on 2026-12-03 shows 17 of 46 findings outside the narrowed scope, so switching would drop real findings.
- Fewer context-keeper spawns: ~7 per item but ~1% of an item's input.
- Let `supervisor-next-step.sh` / `automate-next-step.sh` run several deterministic steps per call: ~9 driver calls per item of ~524.
- Built-in auto-compaction between phases: phases already run as separate sessions; the run file and brief are the hand-over.

## Revisit when
01's report shows calls per item or average context per call back at or above the 2026-12-03 baseline (~524 calls, ~150k per call), or Phase 4.5 keeps reaching its round limit on most items.

## Checklist
- [ ] .supervisor/requirements/2026-12-03-104201-per-item-report-shows-model-calls-and-what-they-did.md
- [ ] .supervisor/requirements/2026-12-03-104202-coordinator-runs-one-item-per-session.md
- [ ] .supervisor/requirements/2026-12-03-104203-phase-and-lane-sessions-start-without-unused-connectors.md
- [ ] .supervisor/requirements/2026-12-03-104204-reviewers-and-fixers-batch-look-ups-and-read-their-rules-once.md
- [ ] .supervisor/requirements/2026-12-03-104205-launch-pad-loads-only-the-parts-of-its-prompt-it-needs.md
- [ ] .supervisor/requirements/2026-12-03-104206-workers-start-from-a-context-pack-and-check-once.md
- [ ] .supervisor/requirements/2026-12-03-104207-a-long-running-worker-hands-over-to-a-fresh-one.md
