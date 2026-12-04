# Right-sized /automate routing — plan doc (index document, not an implementable item)

## Status: done (index document — nothing to implement)

## Why now
On 2026-12-04, `/automate` of hub ENT-10442 (a button-label change: 3 source files, 5 test files) went through Launch Pad
(15 minutes, plan review 3/3) and Supervisor (still in EXECUTE more than an hour after PICK). Every item pays the same
fixed route. `right-size` and `classify-risk --paths` already measure size and risk, but neither changes the route.
Intake also runs `/product-owner` without first checking whether a requirement or job for the ticket already exists.

## Checklist
- [ ] .supervisor/requirements/2026-12-04-143405-automate-finds-existing-work-before-writing-a-story.md
- [ ] .supervisor/requirements/2026-12-04-143406-automate-routes-each-item-by-tier.md

## Owner decisions
none recorded

## Order
| Item | Delivers | Depends on | Can run in parallel with |
|---|---|---|---|
| 2026-12-04-143405 | `intake-lookup`: reuse / resume / report existing work before PO; new `AUT-EXISTING` gate | none | none (shares `commands/automate.md` and `intake.md` with 143406) |
| 2026-12-04-143406 | `tier` verdict (trivial / standard / risky) at PICK; one-phase trivial route; `--tier`; risky adds the red-team lens | 143405 | none |

## Run
/loomwright:automate --backlog .supervisor/requirements/_BACKLOG-2026-12-04-143407-automate-right-sized-routing.md

Safe mode, sequential (N = 1): 143405 first, then 143406.
- Hotspots: `loomwright/commands/automate.md` and `loomwright/skills/automate-loop/intake.md` (both items), and
  `loomwright/scripts/automate-next-step.sh` (143406).

## Considered and not queued
- **Size gate on `right-size` alone.** It counts tests like source, so ENT-10442 read `ok (8 files)`. The tier helper
  splits source and test entries instead.
- **An LLM judge for the tier.** It adds cost to every item and is not repeatable. A script verdict is testable and
  falls toward the fuller route when unsure.
- **Tiering inside `--parallel` lanes.** Deferred: lanes keep today's route until the sequential route is proven.
- **Matching prompts without a ticket key.** Fuzzy matching risks reusing the wrong story. Only an exact ticket key is matched.

## Revisit when
The `docs/evidence/automate-tier-routing.md` timings show the trivial route is not at least 3x faster than standard, or a
trivial item reaches a PR that the drain escalates for scope.
