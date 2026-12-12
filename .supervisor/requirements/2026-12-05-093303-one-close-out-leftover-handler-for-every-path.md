# One close-out leftover handler for every path

## Status: done
- **PR:** https://github.com/vikashruhilgit/loomwright/pull/1173

Source: owner report, 2026-12-05 ("cleanup is not consistent"), and recurring telemetry issues vikashruhilgit/loomwright#1088, #928 (`closeout: leftover_branch`) and #871 (`closeout: leftover_sync`).

**As an** owner whose PRs get merged by me, by the merge watcher, or by auto-merge, in sequential runs or in lanes,
**I want** every close-out to classify and handle its leftovers the same way, cleaning up whatever is safe to clean without asking,
**so that** close-out behaves the same everywhere and only stops me for something that could lose work.

### Problem (checked against origin/main, 8dc8bac)

One script does the close-out (`automate-trail.d/closeout.sh`), but its callers handle the leftovers it reports in three different ways:

1. **Sequential SYNC, RECONCILE and `closeout-others`** run `closeout-classify` (`automate-helpers.d/resume.sh`, `CLOSEOUT_TABLE`) and send any leftover to `AUT-LEFTOVER` (Clean up now / Keep and continue / Stop), or to a `closeout_leftover` park when non-interactive. The owner answered "what is this?" on 3 of 7 recorded `AUT-LEFTOVER` asks.
2. **The merge watcher** (`automate-merge-watch.sh`, owner merged by hand) runs `closeout` without `closeout-classify`. It separates transient skips, terminal guard lines and success only, so a leftover branch or a refused sync is never classified or acted on there.
3. **Lanes** (`automate-lanes.d/remove.sh` `lane-convert-ready`) classify, then save a `<run_id>.closeout-leftover` marker; `fleet-closeout` (`automate-lanes.d/wave.sh`) prints "human — … fix by hand, then remove the marker", and `lane-remove` refuses. `AUT-LEFTOVER` is never asked.

Many leftovers are mechanically safe: a local branch whose tip is an ancestor of the merged head, a clean worktree at the merged head, a `git pull --ff-only` that failed only because the primary was on another clean branch.

## Acceptance Criteria

**One handler**
- [ ] A single helper, `automate-helpers.sh closeout-settle <runfile> <item> [--cleanup auto|ask]`, runs after every `closeout` call (sequential SYNC, RECONCILE, `closeout-others`, merge watcher, `--auto-merge` SYNC, `lane-convert-ready`) and is the only place leftovers are classified and acted on. The three handlers above are replaced by calls to it.
- [ ] Every leftover is classified into exactly one of two classes, from a table in one place:
  - **safe** — removing it cannot lose a commit or an uncommitted change (examples: a local branch whose tip is reachable from the merged head; a clean worktree whose HEAD is reachable from the merged head; a sync refused only because the primary is on another clean branch, settled by `git fetch` + `git branch -f <base> origin/<base>` when the base is not checked out).
  - **unsafe** — anything else (unpushed commits, a dirty tree, a tip not reachable from the merged head, an unreadable state).
- [ ] With `--cleanup auto`, safe leftovers are cleaned with no question and each gets one `## Progress` line `closeout: cleaned <kind> <name> — <why safe>`. With `--cleanup ask` (the default until item 093304 ships), today's `AUT-LEFTOVER` question is asked, now listing each leftover with its class and the exact command that would run.
- [ ] Unsafe leftovers are never cleaned automatically, under any setting. They produce one `AUT-LEFTOVER` question (interactive), or the `closeout_leftover` park (cannot ask), or, in a lane, the existing marker plus `fleet-closeout`'s `human —` line. The text names the leftover, why it is unsafe, and the command that would salvage it.

**Same result on every path**
- [ ] Given the same leftover state, when it is reached via sequential SYNC, the merge watcher, or a lane's `lane-convert-ready`, then the classification and the resulting action are identical (a shared fixture set runs through each caller).
- [ ] The merge watcher, which cannot ask, cleans safe leftovers under `--cleanup auto`, and otherwise records unsafe ones so the next `--resume` RECONCILE asks once. It never drops a leftover silently.

**Must not change**
- [ ] A worktree is still removed only after its salvage is verified (the existing salvage gate).
- [ ] Nothing in close-out merges, pushes a branch, or deletes a remote branch.

## Non-goals
- Closing out lanes whose PR was merged by hand while parked `escalated` / `failed` / `died`: that is item 03 of `_BACKLOG-2026-11-21-053300-lane-resume-and-closeout-gaps.md` (#964). This story makes the handler it will call.
- Where the `cleanup` setting comes from: item 093304 (the automation profile). Until then the flag defaults to `ask`.

## Owner decisions
- 2026-12-05 (this session): one way of handling leftovers everywhere; auto-clean only what cannot lose work; stop the owner only for unpushed or unreachable work.

## Validation (must pass before merge)
1. **Static — helper:** `bash loomwright/scripts/test-automate-helpers.sh` passes with one case per row of the classification table (safe and unsafe), under `auto` and `ask`.
2. **Static — callers:** `bash loomwright/scripts/test-automate-next-step.sh`, `bash loomwright/scripts/test-automate-trail.sh` and `bash loomwright/scripts/test-automate-lanes.sh` pass, each running the shared leftover fixtures through its own caller and asserting the same outcome.
3. **Static — pre-push:** `bash scripts/ci-local.sh --affected` passes.
4. **Running system:** one real `/automate` item, merged by hand, closes out through the watcher with a stale local branch left behind: it is cleaned under `auto` and listed under `ask`.

## Priority: MVP

**Rationale:** the leftover close-outs are the most frequent recurring telemetry issue and the gate the owner understood least.

### Dependencies
- Depends on: 2026-12-05-093302 (sequencing only; `automate-helpers.sh` is shared)
- Blocks: 2026-12-05-093304; and item 03 of the 2026-11-21 lane close-out backlog should run after this

## Depends on
2026-12-05-093302-auto-merge-gate-uses-the-configured-base-branch.md

## Touches
loomwright/scripts/automate-helpers.sh
loomwright/scripts/automate-helpers.d/resume.sh
loomwright/scripts/automate-trail.d/closeout.sh
loomwright/scripts/automate-merge-watch.sh
loomwright/scripts/automate-next-step.sh
loomwright/scripts/automate-lanes.d/remove.sh
loomwright/scripts/automate-lanes.d/wave.sh
loomwright/scripts/test-automate-helpers.sh
loomwright/scripts/test-automate-next-step.sh
loomwright/scripts/test-automate-trail.sh
loomwright/scripts/test-automate-lanes.sh
loomwright/skills/automate-loop/per-item-loop.md
loomwright/skills/automate-loop/lanes.md
loomwright/skills/automate-loop/helpers.md
loomwright/docs/LANE_GATES.md
loomwright/scripts/lane-policy.sh
changelog.d/one-closeout-leftover-handler.md

<!-- loomwright:requirement-closeout -->
## Status: done
- **Completed:** 2026-12-12T18:28:05Z
- **Brief:** .supervisor/jobs/done/2026-12-12-one-close-out-leftover-handler-for-every-path.md
- **PR:** https://github.com/vikashruhilgit/loomwright/pull/1173
