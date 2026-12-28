# Lessons are kept or retired on evidence, not age

## Status: pending

> From the 2026-12-26 review of mini-AGI: new parts start on trial, are
> dropped when nothing uses them, and are never judged by a signal the system itself shapes. Loomwright collects
> lessons but cannot say whether one was used or helped.

**As a** plugin owner who approves lessons,
**I want** each run to record which lessons it was given and which it cited, joined to what happened to its PR,
**so that** I can keep, fix or retire a lesson on evidence instead of losing it because it is old.

## Evidence (measured 2026-12-28; re-verify, main moves)

1. In the owner checkout's `.supervisor/logs/`, 1 of 58 `session_end` events since 2026-10-15 names a lesson in
   `knowledge_sources_used`; 40 of the 58 carry a PR URL. Lane clones keep their own logs, so this is a floor.
2. The tag vocabulary stops at `lessons:<category>`, so no record says which lesson was used.
3. `write-lessons.sh` evicts the oldest entry when a category already holds 3. `read-lessons.sh` hides a lesson
   after `LESSON_STALE_DAYS` (default 90); 3 were hidden on 2026-12-26. Neither looks at use.
4. `outcome-label.sh` already labels a merged PR as reverted, followed by a fix, or neither. Nothing joins it to lessons.

## Scope

### Part A: record use
- Each run that reads lessons records, by lesson ID, those it was **given** and those it **cited**. "Given" comes
  from what the reader actually emitted, never from the model's memory of it. "Cited" is the run's own statement.
- The record can be joined to the run's PR and survives the end of a parallel lane.

### Part B: report and propose
- A read-only report lists, per lesson: runs given, runs cited, last cited, and the outcome labels of the merged PRs
  of the runs that cited it, with the sample size beside every figure.
- Each lesson gets one suggestion: `keep`, `re-check`, `retire candidate`, or `not enough data`.
- `/dreaming` shows the report where the owner already approves lessons. When a category is full, it asks which
  lesson the new one replaces and shows each one's evidence, instead of letting the oldest go.

## Acceptance Criteria

**Happy path**
- [ ] Given a run that reads lessons, when it ends, then its record names the ID of every lesson the reader emitted
      to it, and separately each ID it cited.
- [ ] Given recorded runs with merged PRs, when the report runs, then each lesson shows given, cited, last cited and
      outcome-label counts, each with its sample size.
- [ ] Given a category that already holds the maximum, when the owner accepts a new lesson in `/dreaming`, then they
      choose which lesson it replaces, with evidence shown for each, and nothing is removed until they choose.
- [ ] Given a lesson suggested as `retire candidate`, when the owner does nothing, then the lesson stays exactly as it was.

**Edge cases**
- [ ] Given a lesson below the minimum sample, when the report runs, then it reads `not enough data`, never `keep`
      or `retire candidate`. The minimum is configurable and its default is stated in one place.
- [ ] Given a lesson that is hidden because it is past `LESSON_STALE_DAYS`, when the report runs, then it is listed
      as `re-check`, so a hidden lesson is visible to the owner.
- [ ] Given a lesson that every run is given, when the report runs, then "given" alone never produces `keep`.
- [ ] Given a PR whose outcome window is still open, when the report runs, then it counts as pending, not as good.
- [ ] Given log lines written before this change, when the report or `/insights` reads them, then they stay valid and
      count as "no lesson record", never as zero use.

**Error scenarios**
- [ ] Given an unreadable or malformed record, when the report runs, then it skips and counts it and still exits 0.
- [ ] Given the recorder fails, when a run is in progress, then the run's result, verdict and gates are unchanged.
- [ ] Given a cited ID that is not in the lesson store, when the report runs, then it is shown as unknown and is not
      credited to any lesson.

## Non-goals
- Automatic retirement, editing or adding of a lesson. Every change stays the owner's.
- Claiming that a lesson caused an outcome. The report shows association and says so.
- Any change to tests, merge gates, permissions, hooks that block, or the review verdict.
- Loomwright proposing changes to its own prompts (later, and only once the replay suite holds real misses).
- House rules in `.agent/rules/`, project memory and agent memory.
- Changing the writer's cap or the reader's 90-day limit.

## Owner decisions
- 2026-12-28: Loomwright and Studio should both evolve; each keeps its own lessons and evidence.
- 2026-12-28: split from the reviewer replay story; neither waits on the other.

## Priority
- [x] MVP: nothing about lessons can be judged until use is recorded.

### Assumptions
- Lessons are read in two places, Launch Pad's analysis phase and Supervisor's start. Confirm at planning.
- Lesson IDs are stable for an unchanged lesson, and a superseding lesson gets a new ID and starts its own record.
- At tens of PRs a month, the evidence can expose unused lessons and obvious harm, not small gains.

### Dependencies
- Depends on: none
- Blocks: self-proposed prompt changes (not queued)

### Risks
- Models may cite lessons to look diligent. "Given" and "cited" are therefore separate, and neither alone gives `keep`.
- A useful safety lesson may rarely be cited. Retirement is only ever a suggestion, with the text shown.

## Validation (must pass before merge)
1. **Static — tests and gates:** new suites cover the recorder, the join and all four suggestions, including a control
   where a lesson that is given but never cited must not read `keep`; `bash scripts/ci-local.sh --affected` and
   `bash scripts/check-version-bump.sh` pass.
2. **Running system — a real run leaves a record:** one real run that reads lessons is shown with its recorded IDs and
   the report's line for them, in `docs/evidence/lessons-kept-on-evidence.md`.

## Depends on
none

## Touches
loomwright/scripts/read-lessons.sh
loomwright/scripts/lesson-evidence.sh
loomwright/scripts/build-insights.sh
loomwright/scripts/test-read-lessons.sh
loomwright/scripts/test-lesson-evidence.sh
loomwright/scripts/test-insights.sh
loomwright/agents/supervisor.md
loomwright/skills/supervisor-readiness/launch-pad/analyze.md
loomwright/skills/self-heal-advisory/completion-tail.md
loomwright/docs/result-schemas/session-end-jsonl.md
loomwright/docs/result-schemas/supervisor-result.md
loomwright/docs/command-parts/dreaming/approval.md
loomwright/docs/command-parts/dreaming/report.md
loomwright/docs/command-parts/dreaming/workflow.md
loomwright/docs/loop-inventory/supervisor.md
loomwright/docs/loop-inventory/launch-pad-autonomous.md
docs/evidence/lessons-kept-on-evidence.md
changelog.d/lessons-kept-on-evidence.md
