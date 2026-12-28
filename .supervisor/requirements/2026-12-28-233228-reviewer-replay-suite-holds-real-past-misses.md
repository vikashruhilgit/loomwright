# The reviewer replay suite holds real past misses

## Status: pending

> Finishes what `2026-11-01-092115-phase-4-5-reviewer-replays-its-own-past-misses.md` (PR #783) left for the owner.

**As a** plugin owner who changes the reviewer's prompt, protocol or model routing,
**I want** the replay suite to hold real misses I have confirmed, with a baseline score,
**so that** a change that weakens the reviewer is seen before it ships.

## Evidence (measured 2026-12-28 on origin/main a2b346d5; re-verify)

1. `docs/evidence/phase45-reviewer-corpus.tsv` holds two rows, both clean controls (#651, #770), and no miss.
2. `docs/evidence/phase45-reviewer-replay.md` records the agreed minimum, at least 5 owner-confirmed misses and 2
   controls, with the misses to be added by the owner on PR #783 before it closed. It merged without them.
3. `build-reviewer-replay-case.sh --list --since 2026-10-15` lists more than 40 miss candidates. Many are weak: the
   proposed file is a changelog or evidence file, or a wave PR has dozens of later commits.

## Scope
- Prepare a shortlist of 10 to 15 strong candidates in `docs/evidence/phase45-reviewer-shortlist.md`. For each: the PR,
  what the later commit fixed in one plain sentence, whether that fault was already visible in the diff the reviewer
  saw, the proposed file and severity floor, and a recommendation.
- Leave out candidates whose fault came in after the reviewed diff, whose fix was only a release or evidence edit, or
  whose cause cannot be told from the commits. List them with the reason.
- The owner confirms each case. Confirmed cases are written with the existing builder.
- Run the suite once on the current reviewer and commit the baseline.

## Acceptance Criteria

**Happy path**
- [ ] Given the shortlist, when the owner reads one entry, then they can accept or reject it without opening the PR.
- [ ] Given the owner's confirmations, when the cases are written, then the corpus holds exactly the confirmed cases and
      at least 5 misses and 2 controls.
- [ ] Given the filled corpus, when the documented command runs, then the committed evidence shows caught out of total,
      per-case results, noise on the controls, model, turns and cost.

**Edge cases**
- [ ] Given a confirmed case that cannot be staged, when the suite runs, then it reads `UNSTAGEABLE`, stays out of the
      denominator, and is named in the evidence.
- [ ] Given the reviewer catches every miss or none, when the baseline is recorded, then the evidence says the suite
      cannot yet separate a better reviewer from a worse one.

**Error scenarios**
- [ ] Given fewer than 5 confirmed misses, when the item would finish, then it parks and names the shortfall. It never
      merges as done and never fills the gap with invented cases.
- [ ] Given no owner is there to confirm, when the run reaches that step, then it stops with the shortlist ready and
      confirms nothing itself.

## Non-goals
- Any change to the reviewer, its prompt, the graders or the severity floors to raise the score.
- Making the score a merge gate, or running the suite in CI or on a schedule.
- Loomwright confirming its own cases.

## Owner decisions
- 2026-11-01: at least 5 owner-confirmed misses and at least 2 clean controls; the owner confirms each case.
- 2026-12-28: a story of its own, separate from the lessons work.

## Priority
- [x] MVP: without real misses, no later change to the reviewer can be shown to help or hurt.

### Assumptions
- At least 5 of the listed candidates are true misses, visible in the diff the reviewer saw.
- One baseline run is affordable. It spends the owner's Claude credential, one reviewer per case.

### Dependencies
- Depends on: none
- Blocks: self-proposed reviewer changes (not queued)

### Risks
- Reviewer output varies between runs, so one case changing is not a signal.
- The cases come only from this repo and say little about other projects.

## Validation (must pass before merge)
1. **Static — suite selftest:** `bash loomwright/evals/phase45-reviewer/lib/selftest.sh` and
   `bash loomwright/scripts/test-build-reviewer-replay-case.sh` pass, and the corpus has at least 5 `miss` rows.
2. **Running system — baseline:** one full model-backed run of `bash loomwright/evals/phase45-reviewer/lib/run.sh`, its
   output committed in `docs/evidence/phase45-reviewer-baseline.md`.

## Depends on
none

## Touches
loomwright/evals/phase45-reviewer
docs/evidence/phase45-reviewer-corpus.tsv
docs/evidence/phase45-reviewer-replay.md
docs/evidence/phase45-reviewer-shortlist.md
docs/evidence/phase45-reviewer-baseline.md
changelog.d/reviewer-replay-real-misses.md
