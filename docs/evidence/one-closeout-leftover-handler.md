# Evidence — one close-out leftover handler: the merge watcher on a stale local branch

Requirement: `.supervisor/requirements/2026-12-05-093303-one-close-out-leftover-handler-for-every-path.md`
(Validation 4). Captured 2026-12-12 on macOS (Darwin 25.6.0), bash 3.2, in the Subtask 3 worktree of the
`one-close-out-leftover-handler-for-every-path` job (base `fe51649c`, the watcher change uncommitted at capture).

Verdict: PASS for 2026-12-05-093303-one-close-out-leftover-handler-for-every-path Validation 4
Scope: stubbed gh, scripted run of the real automate-merge-watch.sh — a live hand-merge is still pending (the owner's first hand-merge after release; the coordinator is told at re-gate)

## What ran

Each run builds the shared fixture case `stale-branch` with
`loomwright/scripts/fixtures/closeout-leftover/make-state.sh stale-branch <dir>`: a bare origin, the primary
clone, the PR head branch `feature/x` pushed at A, a fix commit B pushed on top from a second clone, and the PR
squash-merged into `origin/main` (merged headRefOid = B). The primary's local `feature/x` stays at A — an
ancestor of the merged head, so closeout's own tip == merged head rule keeps it (`closeout: skipped — local tip
… != merged head …`). The `gh` on the seam (`LOOMWRIGHT_GH_BIN`) is the fixture's stub: `pr view` answers the
PR `MERGED` with that headRefOid. Everything else is the real code: `automate-merge-watch.sh` from the worktree,
the real `automate-helpers.sh` closeout and `closeout-settle` beside it, real git. `HOME` and the process
registry pointed into the scratch dir and `LOOMWRIGHT_DESKTOP_NOTIFICATIONS=0`, so the watcher's notify sent
nothing out. One MERGED poll (`LOOMWRIGHT_MERGE_WATCH_INTERVAL=0`) runs the closeout, the settle and the
notify, then the watcher exits.

The capture script substitutes `$SCRATCH` for the mktemp dir and `<repo>` for the worktree path; nothing else
in the output is edited. A `<TAB>` in the marker listing is a literal tab.

## Run 1 — `--cleanup auto`: the stale branch is cleaned

The branch is gone, the run file carries one `closeout: cleaned branch feature/x — …` line, and no marker is
written (the settle ended `complete`).

```text
$ git -C $SCRATCH/auto/primary branch --list feature/x   # before
  feature/x
$ git -C $SCRATCH/auto/primary merge-base --is-ancestor feature/x 3b2fd69285840e8a8411c9badbcd2bb44416d139 && echo ancestor
ancestor
$ (cd $SCRATCH/auto/primary && LOOMWRIGHT_GH_BIN=$SCRATCH/auto/bin/gh LOOMWRIGHT_MERGE_WATCH_INTERVAL=0 bash <repo>/loomwright/scripts/automate-merge-watch.sh .supervisor/automate/automate-2026-01-01-000000.md .supervisor/requirements/f/01-a.md https://github.com/acme/widgets/pull/7 --cleanup auto)
merge-watch: started pid=99633 pr=https://github.com/acme/widgets/pull/7 interval=0s cap=259200s
brief-repair: skipped — no in-progress brief matches .supervisor/requirements/f/01-a.md
closeout: skipped — already removed (no worktree on feature/x)
closeout: synced — main at cdd31a7
closeout: skipped — local tip eb424cdc2204 != merged head 3b2fd6928584 (feature/x kept)
closeout: stamped — .supervisor/requirements/f/01-a.md (## Status: done, brief .supervisor/jobs/done/brief-a.md)
closeout: checked — - [x] .supervisor/requirements/f/01-a.md
closeout: reconciled — ## Current .supervisor/requirements/f/01-a.md status done, pause_reason awaiting_go
trail-pr: skipped — trail already up to date
closeout-settle: cleaned branch feature/x — tip eb424cdc2204 is an ancestor of merged head 3b2fd6928584, checked out nowhere
complete
merge-watch: closeout done
exit 0
$ git -C $SCRATCH/auto/primary branch --list feature/x   # after
(0 branch line(s))
$ grep -E 'closeout: cleaned|merge-watch: closeout leftover' $SCRATCH/auto/primary/.supervisor/automate/automate-2026-01-01-000000.md
- 2026-12-12T11:11:06Z closeout: cleaned branch feature/x — tip eb424cdc2204 is an ancestor of merged head 3b2fd6928584, checked out nowhere
$ cat $SCRATCH/auto/primary/.supervisor/automate/automate-2026-01-01-000000.closeout-leftover
cat: $SCRATCH/auto/primary/.supervisor/automate/automate-2026-01-01-000000.closeout-leftover: No such file or directory
```

## Run 2 — `--cleanup ask` (the default): the stale branch is kept and listed

Nothing is cleaned: the branch is still there, the settle prints the row `[safe] would run: git branch -D
feature/x`, the watcher writes one `## Progress` line naming it, and the `<run_id>.closeout-leftover` marker
lists it (line 1 the human summary, then the 8-column row). The next `--resume` RECONCILE reads that marker.

```text
$ git -C $SCRATCH/ask/primary branch --list feature/x   # before
  feature/x
$ git -C $SCRATCH/ask/primary merge-base --is-ancestor feature/x 60c80c92ce92fb1bb59150937d7fb4d59fd299ec && echo ancestor
ancestor
$ (cd $SCRATCH/ask/primary && LOOMWRIGHT_GH_BIN=$SCRATCH/ask/bin/gh LOOMWRIGHT_MERGE_WATCH_INTERVAL=0 bash <repo>/loomwright/scripts/automate-merge-watch.sh .supervisor/automate/automate-2026-01-01-000000.md .supervisor/requirements/f/01-a.md https://github.com/acme/widgets/pull/7 --cleanup ask)
merge-watch: started pid=3199 pr=https://github.com/acme/widgets/pull/7 interval=0s cap=259200s
brief-repair: skipped — no in-progress brief matches .supervisor/requirements/f/01-a.md
closeout: skipped — already removed (no worktree on feature/x)
closeout: synced — main at d6c6181
closeout: skipped — local tip 6fa3a520fd60 != merged head 60c80c92ce92 (feature/x kept)
closeout: stamped — .supervisor/requirements/f/01-a.md (## Status: done, brief .supervisor/jobs/done/brief-a.md)
closeout: checked — - [x] .supervisor/requirements/f/01-a.md
closeout: reconciled — ## Current .supervisor/requirements/f/01-a.md status done, pause_reason awaiting_go
trail-pr: skipped — trail already up to date
leftover	automate-2026-01-01-000000	.supervisor/requirements/f/01-a.md	https://github.com/acme/widgets/pull/7	branch	skipped — local tip 6fa3a520fd60 != merged head 60c80c92ce92 (feature/x kept)	safe	git branch -D feature/x
closeout-settle: marker written — $SCRATCH/ask/primary/.supervisor/automate/automate-2026-01-01-000000.closeout-leftover
merge-watch: closeout done
exit 0
$ git -C $SCRATCH/ask/primary branch --list feature/x   # after
  feature/x
(1 branch line(s))
$ grep -E 'closeout: cleaned|merge-watch: closeout leftover' $SCRATCH/ask/primary/.supervisor/automate/automate-2026-01-01-000000.md
- 2026-12-12T11:11:10Z merge-watch: closeout leftover for https://github.com/acme/widgets/pull/7: branch — skipped — local tip 6fa3a520fd60 != merged head 60c80c92ce92 (feature/x kept) [safe] would run: git branch -D feature/x; marker written — $SCRATCH/ask/primary/.supervisor/automate/automate-2026-01-01-000000.closeout-leftover
$ cat $SCRATCH/ask/primary/.supervisor/automate/automate-2026-01-01-000000.closeout-leftover
branch feature/x — safe, not cleaned under ask; to salvage: git branch -D feature/x
leftover<TAB>automate-2026-01-01-000000<TAB>.supervisor/requirements/f/01-a.md<TAB>https://github.com/acme/widgets/pull/7<TAB>branch<TAB>skipped — local tip 6fa3a520fd60 != merged head 60c80c92ce92 (feature/x kept)<TAB>safe<TAB>git branch -D feature/x
```

## The same outcome on the other paths

The same `stale-branch` case, and the six other `cases.tsv` rows, are asserted through the watcher by
`loomwright/scripts/test-automate-trail.d/07-closeout-settle-watcher.sh` (CW1, both `--cleanup` values) and
through `lane-convert-ready` by `loomwright/scripts/test-automate-lanes.d/15-closeout-settle.sh` (CL1): cleaned
under `auto` where `cases.tsv` says `cleaned`, otherwise recorded in the marker and named.

## Honest limits

- The `gh` is a stub; no GitHub PR was merged. A live hand-merge is the open check (Scope line above).
- The watcher's notify ran with desktop notifications opted out and no webhook configured, so its text is
  asserted by the CW1 legs (through a notify spy), not shown here.
