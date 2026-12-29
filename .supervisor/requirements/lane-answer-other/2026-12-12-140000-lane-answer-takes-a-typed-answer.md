# `lane-answer` takes a typed answer ("Other") for a lane question

## Status: pending

**As an** owner answering a parallel `/automate` lane's question from a client app (Loomwright Studio's lane card, messaging gateway D77),
**I want** to type my own answer instead of picking one of the offered options,
**so that** "Other" works wherever I answer (Studio ruling C5), the same as it does in Claude Code's own question box.

## Problem

`automate-lanes.sh lane-answer` validates the owner's answer with `_lanes_validate_answers` (`scripts/automate-lanes.d/relay.sh`), which accepts only the question's own option labels, one per question. Loomwright 18.17.0's tests pin that (K1, W6c). So a host cannot pass the owner's own words to a lane: Studio PR #458 adds "Other" for run questions, but lane cards cannot offer it. Claude Code's `AskUserQuestion` itself accepts free text as an answer ("Other"), so the lane's resumed session can already take it; only the relay refuses.

## Acceptance Criteria

**Happy path:**
- [ ] Given a lane parked on a question, when `lane-answer <lane> <id> --owner-command '<cmd>'` gets `{"other": {"0": "<text>"}}` on stdin, then it is accepted, the answer file's `answers["<question text>"]` is `<text>`, the file records the question in `typed`, and the lane resumes once.
- [ ] Given that answer file, when the lane's relay hook fires on the resumed session's retry, then `updatedInput.answers["<question text>"]` is `<text>`, exactly as a picked label is delivered (no extra wrapping, no annotation added for it).
- [ ] Given a call with two questions, when question 0 gets a picked label in `answers` and question 1 a typed answer in `other`, then both are accepted.
- [ ] Given a typed answer with control characters, when it is validated, then every control character except newline and tab is removed before it is stored and delivered.
- [ ] Given a typed answer whose resume admission HOLDS (exit 4) or is blocked on a missing gate opt-out, then the pending file keeps the typed answer and `--deliver-pending` delivers it, re-validated.

**Refusals (exit 1, nothing written into the lane, no resume):**
- [ ] A question answered in both `answers` and `other`.
- [ ] A typed answer that is empty or whitespace only (after control characters are removed).
- [ ] A typed answer longer than 2,000 characters (after control characters are removed).
- [ ] A typed answer that is not a string; an `other` that is not an object.
- [ ] A picked label that is not one of the question's labels (unchanged: K1, W6c).
- [ ] A note alone (unchanged: K2); a question with neither a pick nor a typed answer (unchanged: K4).
- [ ] `other` on a surface that does not take typed answers: `lane-answer <lane> scope_hold` (a scope decision is one of its labels), `phase-answer`, and the lane policy.

**Safety:**
- [ ] The typed text is untrusted data as far as the lane is concerned: it reaches the lane only as the answer value in `updatedInput.answers`; it never enters a command line, the resume prompt, a `## Progress` line or any shell interpolation.

## Non-goals
- Typed answers for `phase-answer` and `lane-answer … scope_hold` (follow-ups if the owner wants them).
- A command-line flag for the typed answer (PR #1169's `--answers-file` carries `other` once both land).
- Any Studio code.

## Owner decisions
- 2026-12-12: "Yes, file it", then "Yes, start it" (parent session `local_8584673c`).

## Priority: MVP
**Rationale:** Studio's D77 gateway ruling C5 needs "Other" on every answer surface; lane cards are the one surface Loomwright refuses.

## Dependencies
- Merges only after wave 3 of run `automate-2026-12-09-005520` merges (the live run uses `automate-lanes.sh` and the lane-answer scripts from the installed plugin).
- Overlaps PR #1169 (also edits `lanes_answer` in `relay.sh`).

## Validation (must pass before merge)
1. `test-automate-lanes.sh` (K1, AN14, W6c and the new typed-answer group) passes.
2. One end-to-end test: a lane answered with a typed answer resumes once, and the relay hook delivers the text as the question's answer.
3. `bash scripts/ci-local.sh --affected` static gates pass on the PR (CI).

<!-- loomwright:requirement-closeout -->
## Status: done
- **Completed:** 2026-12-29T14:43:39Z
- **Brief:** unknown
- **PR:** https://github.com/vikashruhilgit/loomwright/pull/1174
