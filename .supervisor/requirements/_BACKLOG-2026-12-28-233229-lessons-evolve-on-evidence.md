# Lessons evolve on evidence — plan doc (index document, not an implementable item)

## Status: done (index document — nothing to implement)

## Why now
Loomwright collects lessons but records almost no use of them, and its reviewer replay suite holds no real miss. Until
both exist, a change to a lesson or a prompt cannot be shown to help.

## Owner decisions
- 2026-12-28: two separate stories; neither waits on the other.
- 2026-12-29: replay cases are picked from hard evidence and locked, with no confirmation by hand.
- 2026-12-29: the owner starts these from Loomwright Studio.
- 2026-12-29: Loomwright must only improve. Any later story that lets it change its own reviewer or prompts must reject a
  change that does not beat the locked suite, try an accepted one on real PRs, and undo it if results get worse.

## Order
1. Either story first; they share no files.
2. Neither story needs the owner partway through.

## Run
`/automate --backlog .supervisor/requirements/_BACKLOG-2026-12-28-233229-lessons-evolve-on-evidence.md --parallel 2`

Two lanes, because the stories share no files. Neither waits for the other.

- wave 1: .supervisor/requirements/2026-12-28-233227-lessons-are-kept-or-retired-on-evidence.md .supervisor/requirements/2026-12-28-233228-reviewer-replay-suite-holds-real-past-misses.md
- Remaining serialisation: none. Hotspots: none. Proposed companions rule: none.

## Considered and not queued
- Loomwright proposing its own prompt changes: needs the replay suite filled and a stable baseline first.
- Automatic retirement of lessons: every change stays the owner's.
- Training or running a model such as mini-AGI: too weak for coding work, and its learning cannot be read or undone.

## Revisit when
- The replay baseline is committed and at least one reviewer change has been scored against it.
- Several lessons have passed the minimum sample.

## Checklist
- [ ] .supervisor/requirements/2026-12-28-233227-lessons-are-kept-or-retired-on-evidence.md
- [ ] .supervisor/requirements/2026-12-28-233228-reviewer-replay-suite-holds-real-past-misses.md
