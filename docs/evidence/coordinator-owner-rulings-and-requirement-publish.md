# The owner's reply survives coordinator sessions, and a lane's requirement amendment is published (run automate-2026-12-09-005520, 2026-12-15)

## What happened live (LW 18.21.1)

| UTC | Who | What it did |
|---|---|---|
| 10:23:50 | Studio, event `run_reply_sent` (queue 14869) | Sent the owner's reply as the prompt of coordinator session 619: "1. L17 (#1195) first: fix in the lane … 2. Then build wave 6 from L16 (#1193) and L17 (#1195) with wave-build --wave-branch wave/automate-2026-12-09-005520-w6. Leave the dead build's local branch …-w1 and its worktree alone." |
| 10:27:49 | coordinator 621 | Passed part 1 to L17 with `lane-launch --resume-run … --owner-note-file` (recorded on L17's Progress). Part 2 was written nowhere. |
| 10:29 | L17 | Amended its requirement's acceptance criteria in its own checkout (`.supervisor/requirements/2026-12-04-143405-…md`, mtime 10:29Z), then fixed the findings and pushed `b5b18807` to PR #1195. Its run file still reads `awaiting_merge` (converted at the wave end earlier). |
| 11:51 | coordinator 625 (woken when L17 parked) | Never saw the reply. Ran `wave-build` with no `--wave-branch`. The default branch is `…-w1` (the wave line reads `wave: 1`), so step 4a reclaimed the dead `-w1` and rebuilt it off `origin/main` (Progress 11:53:12Z). |

`loomwright-meta` still holds the 2026-12-04 text of the requirement (last change 1e26c9eb).

## Where an owner's reply was recorded

- Lane notes have a durable channel (`lane-launch --resume-run --owner-note-file` → one Progress line, handed once as `owner_notes`).
- A reply to the coordinator run had none. Studio's `run_reply_sent` puts it in one session's prompt only. The parent run file has no `## Notes`; `automate-next-step`'s `coordinator_run` stop read nothing from the owner. So a later coordinator entry could not know it.

## Where a lane's requirement edit is published

- `lane-convert-ready` pushes the lane's metadata at the wave end: the non-claim files by exact list, then `trail-pr`'s evidence-gated list, which carries the Queue item's requirement (no done claim, so it is kept).
- After the conversion, nothing pushes again until the post-merge close-out (`fleet-closeout` → `lane-convert-ready`). An edit made after the conversion stays local while the wave PR is built, reviewed and merged.

## The fix

- `run-owner-note <parent_runfile> --note-file <path>` records the reply verbatim (one JSON string) on the parent `## Progress`. A reply naming exactly one branch after `--wave-branch` also writes `owner ruling: wave_branch <branch>`.
- The wave resolver uses that ruling when no `--wave-branch` is passed, until the next `wave built:` line. `wave-build` names it on a `wave-build: branch — …` line. Both lines are matched at column 0, so note text can neither forge nor end a ruling.
- Every coordinator entry carries `owner_rulings` (`automate-next-step`), and its message names the exact `wave-build … --wave-branch` command. `run-owner-rulings` prints the same.
- `wave-build` (branch mode) refuses `requirement_unpublished` when a wave lane's item requirement reads `local_ahead` / `conflict` in `meta-sync status --paths`, naming `lane-convert-ready <lane_dir>`.

## Reproduced first (tests on unmodified 18.21.1)

- `test-wave-build.sh` W13c–W13i: a plain wave-build after the ruling reclaims the dead `…-w1` ("wave-build: reclaimed — wave/…-w1 at 68fc8e832ca4 …"); W14a: a lane requirement ahead of the metadata branch is built over (exit 0). 19 failures on 18.21.1, 0 with the fix.
- `test-automate-next-step.sh` P8c: on 18.21.1 there is no way to record the reply (`unknown subcommand: run-owner-note`), and the stop carries nothing.

## Check against the live run (read-only, on copies)

- The live parent run file and lane table copied to a scratch primary, L17's lane directory copied beside it (its `lane.json` re-pointed at the copy); nothing under the live checkout, lanes or Studio data was written.
- `wave-plan` on 18.21.1: `git checkout -b wave/automate-2026-12-09-005520-w1 origin/main`. After `run-owner-note` with the owner's 10:23 text (`.watch/wave6-coordinator-reply.txt`): `ruling — wave_branch wave/automate-2026-12-09-005520-w6` (the `-w1` and `-w1-r2` it only mentions are not rulings), and `wave-plan` prints `git checkout -b wave/automate-2026-12-09-005520-w6 origin/main`, then L16 at `a57f2d55` and L17 at `b5b18807`.
- `meta-sync status --paths` on the L17 copy: `local_ahead 4`, the requirement among them, so the fixed `wave-build` refuses L17 `requirement_unpublished`.
- `lane-convert-ready` on the L17 copy with a recording meta-sync stub (no push): `L17 already reads awaiting_merge — retrying the metadata push`, `closeout: skipped — pr not merged`, and the trail push list carries `.supervisor/requirements/2026-12-04-143405-automate-finds-existing-work-before-writing-a-story.md`. The named step publishes the amendment.

## Honest limits

- The reply still has to be recorded. The coordinator records it under lanes.md step 8b, and a host can call `run-owner-note` itself before it wakes the coordinator. Only the second is deterministic. Studio's `run_reply_sent` path does not call it yet.
- A ruling is only the one `--wave-branch` flag form. Other rulings in a note reach each coordinator entry as `owner_rulings` text (data), not as enforced settings.
- The requirement check is at `wave-build`, not at the in-lane park. The live L17 session made its edit and ended without a driver park step, so wave-build is the first deterministic point before the code ships.
- Recording the same reply twice writes it twice (no idempotency key).
