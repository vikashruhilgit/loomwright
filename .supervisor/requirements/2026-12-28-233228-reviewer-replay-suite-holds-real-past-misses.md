# The reviewer replay suite holds real past misses, picked from evidence and locked

## Status: pending

> Finishes what `2026-11-01-092115-phase-4-5-reviewer-replays-its-own-past-misses.md` (PR #783) left open, without
> asking the owner to confirm cases by hand.

**As a** plugin owner who wants Loomwright to get better and never quietly worse,
**I want** the replay suite filled automatically with proven past misses, then locked,
**so that** every later change to the reviewer is scored against a yardstick that Loomwright cannot move.

## Evidence (measured 2026-12-29 on origin/main a2b346d5; re-verify)

1. `docs/evidence/phase45-reviewer-corpus.tsv` holds two rows, both clean controls (#651, #770), and no miss.
2. Of 310 merged PRs since 2026-10-14, 77 have a Phase 4.5 fix commit, so the diff the reviewer last saw is known.
   `outcome-label.sh` labels those 77: 47 `follow_up_fix`, 0 `reverted`, 21 `stayed`, 9 `pending`.
3. That label is not proof of a miss. All 47 are by line overlap, and one broad clean-up commit marks several PRs. The 47
   point at 44 distinct fix commits, of which 43 also change a test file.
4. Control #770 is itself labelled `follow_up_fix`, so it may not be a clean example.

## Scope

### Part A: pick from evidence
- A case is picked only when all of these hold, each checked by a script:
  1. the PR is labelled `reverted` or `follow_up_fix`;
  2. the faulty lines were already in the diff the reviewer last saw;
  3. a test that came with the fix fails on that reviewed code and passes with the fix.
- The expected file is a non-test source file the fix changed, never a changelog, evidence or generated file.
- One fix commit gives at most one case. Take 10 to 15, spread across areas of the plugin.
- Controls must be labelled `stayed`. Re-check the two existing ones and replace any that fails.
- `docs/evidence/phase45-reviewer-selection.md` lists each pick with its proof, and each candidate left out with the reason.

### Part B: lock
- Once merged, the cases, the expected answers, the graders and the selection rule are locked. A check in the required CI
  compares them with the base branch and fails any PR that changes or removes them.

### Part C: baseline and comparison
- Run the suite three times on the current reviewer and commit the baseline with its run-to-run spread.
- A comparison command scores a later run against the baseline and answers `better`, `same`, `worse` or `inconclusive`.

## Acceptance Criteria

**Happy path**
- [ ] Given the merged history, when the picker runs, then it writes the cases without asking anyone, and running it
      again on the same commit gives the same cases.
- [ ] Given a picked case, when its evidence is read, then it names the fix commit, the test, and that test's failing and
      passing results.
- [ ] Given the filled suite, when it is merged, then it holds at least 5 misses and 2 controls that pass the rule.
- [ ] Given a later run that catches fewer misses or raises more false alarms than the baseline's spread allows, when it
      is compared, then the answer is `worse`.

**Edge cases**
- [ ] Given a broad clean-up that merely touches a PR's lines, when the picker runs, then it is left out with the reason.
- [ ] Given a fault that came in after the reviewed diff, when the picker runs, then it is left out.
- [ ] Given a difference inside the baseline's own spread, when runs are compared, then the answer is `same` or
      `inconclusive`, never `better`.
- [ ] Given the reviewer catches or misses a candidate, when cases are picked, then that result plays no part: picking
      finishes before the reviewer is run.

**Error scenarios**
- [ ] Given fewer than 5 candidates pass the rule, when picking ends, then the evidence says the suite is not ready and
      names the count, no baseline is claimed, and the rule is not loosened.
- [ ] Given a PR that edits or deletes a locked case, answer or grader, when CI runs, then it fails and names the file.
- [ ] Given a test that gives different results on repeated runs, when the picker checks it, then the candidate is left out.
- [ ] Given a case that cannot be staged, when the suite runs, then it reads `UNSTAGEABLE` and is not counted.

## Non-goals
- Any change to the reviewer, its prompt or its model.
- Loomwright proposing or merging changes to itself.
- Running the model-backed suite in CI or on a schedule. Only the lock check runs in CI.
- Asking the owner to confirm cases.

## Owner decisions
- 2026-12-29: no confirmation by hand. Cases come only from hard evidence and are then locked. This replaces the
  2026-11-01 decision that the owner confirms each case; its minimum of 5 misses and 2 controls stays.
- 2026-12-29: the aim is that Loomwright only improves. A change that scores worse must not ship.

## Priority
- [x] MVP: without a fixed yardstick, no later change can be shown to help or hurt.

### Assumptions
- At least 5 candidates pass rule 3. Not yet tested; the counts above are only an upper bound.
- Three baseline runs are affordable. Each uses the owner's Claude credential, one reviewer per case.

### Dependencies
- Depends on: none
- Blocks: self-proposed reviewer changes (not queued)

### Risks
- A fix's test can fail on old code because behaviour was added, not because the reviewer missed a fault. The selection
  file shows the proof so this can be spotted.
- The suite only holds faults that were found later and tested, all from this repo. A good score is not proof of a good
  reviewer elsewhere.
- The lock stops accidental and automated edits through a PR. It cannot stop someone who can change the required check.

## Validation (must pass before merge)
1. **Static — picker, lock and comparison:** tests include a broad clean-up that must be refused, an edited locked case
   that must fail, and a worse score that must read `worse`; the suite selftest
   `bash loomwright/evals/phase45-reviewer/lib/selftest.sh`, `bash scripts/ci-local.sh --affected` and
   `bash scripts/check-version-bump.sh` pass.
2. **Running system — baseline:** three full runs of `bash loomwright/evals/phase45-reviewer/lib/run.sh`, their output
   committed in `docs/evidence/phase45-reviewer-baseline.md`.

## Depends on
none

## Touches
loomwright/evals/phase45-reviewer
loomwright/scripts/build-reviewer-replay-case.sh
loomwright/scripts/test-build-reviewer-replay-case.sh
loomwright/scripts/check-reviewer-replay-lock.sh
loomwright/scripts/test-check-reviewer-replay-lock.sh
docs/evidence/phase45-reviewer-corpus.tsv
docs/evidence/phase45-reviewer-replay.md
docs/evidence/phase45-reviewer-selection.md
docs/evidence/phase45-reviewer-baseline.md
changelog.d/reviewer-replay-real-misses.md
