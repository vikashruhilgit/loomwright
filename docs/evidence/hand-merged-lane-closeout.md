# Evidence — hand-merged lane closes out, Validation 5 (NOT RUN)

**Status: not run.** Validation 5 of `2026-11-21-052813-lane-with-hand-merged-pr-closes-out` is a running-system
check. It needs a sandbox GitHub repo, `/automate --parallel 2` run until one lane parks `escalated`, the owner
merging that lane's PR by hand on GitHub, and then `/automate --resume`. That run did not happen while this change
was built. The implementing worker ran inside a `--parallel` lane clone, with no sandbox repo it may open PRs in or
merge into, and merging a PR by hand is the owner's action: nothing in this change, and no worker, merges a PR.
This file therefore has **no verdict line**. The `/automate` validation gate reads the step as unrun, and the owner
either runs it or waives it (`AUT-WAIVE`). Nothing below replaces the run.

## What the owner runs

In a disposable GitHub repo the owner controls, with a `## Queue` of two small, independent items, one of which can
be made to park `escalated` (for example, a Validation step left unrun with nobody to waive it):

```
/automate --parallel 2 --folder <dir>
# wait until lane-status reads one lane `escalated` (with an open PR) and the other `ready_for_release`
# merge the escalated lane's PR by hand on GitHub (web UI or `gh pr merge` typed by the owner)
/automate --resume <run_id>
```

Expected output from `fleet-closeout` on the resume (and later resumes, once the other lane's wave PR merges):

1. `lane-status <parent_runfile>` reads the escalated lane `merged`, with the reason `PR merged outside the run while
   parked escalated — the next fleet-closeout closes the lane out`.
2. `fleet-closeout: hand-merged — L<n> was parked escalated; the owner merged <pr> outside the run — closing it out`
   (with `; dismissed findings recorded: <n>` appended when the lane's ledger holds any), then the lane's
   `lane-convert-ready … --hand-merged` close-out, `fleet-closeout: check-off — L<n> <item>` (and the parent
   `## Progress` line `fleet closeout: L<n> <item> done (PR <url>)`) and the lane's removal.
3. Once the other lane is closed out too and the Queue is empty: `fleet-closeout: wave closed — lock released`.

To record a PASS, the owner adds the commands and that output in a fenced block under the verdict line for this item
and Validation 5 (the declared form `skills/automate-loop/modes-and-merge-gate.md` §9 names: column 0, outside any
fence, above the fenced output), and links this file from the PR body.

## What was run instead (supporting, hermetic, not Validation 5)

`bash loomwright/scripts/test-automate-lanes.sh --group 4` runs part `04-fleet-closeout-to-optout` with `gh`
stubbed: no real repo, no real PR and no real merge. Its `HM` cases close out lanes parked `escalated`, `failed` and
`drain_died`, a died lane and a stalled one whose PR is adopted from its branch, then hold a lane whose merged head
leaves a commit out (`AUT-MERGED`), salvage it with `lane-handmerge-decide close` and release the wave lock. Its `HN`
cases show that an OPEN or CLOSED PR, the metadata markers and an owner's `keep` keep today's output. The case
lines from the run made while this change was built (group 4 total: `passed: 355  failed: 0`):

```
ok   - HM1 L1 parked escalated + PR merged by hand ⇒ merged, reason names the park and the next fleet-closeout
ok   - HM1 L2 parked failed + PR merged by hand ⇒ merged, reason names the park and the next fleet-closeout
ok   - HM1 L3 parked drain_died + PR merged by hand ⇒ merged, reason names the park and the next fleet-closeout
ok   - HM1b L4 died mid-phase, its recorded PR merged ⇒ merged, reason names the dead state
ok   - HM1c L5 stalled, the PR adopted from its branch merged ⇒ merged
ok   - HM1d no lane reads 'a human checks it'
ok   - HM2 exit 0
ok   - HM2b L1 (AC1): ONE hand-merged line naming the park, the PR and the dismissed findings recorded
ok   - HM2c L2 failed
ok   - HM2d L3 drain_died
ok   - HM2e L4 died (AC2): the line names the dead state, and its running run file ends ## Status: done
ok   - HM2f … L4's backstop finalized it
ok   - HM2g L5 stalled: the adopted PR closes it out
ok   - HM2h … L5's backstop finalized it
ok   - HM2i L1 removed
ok   - HM2i L2 removed
ok   - HM2i L3 removed
ok   - HM2i L4 removed
ok   - HM2i L5 removed
ok   - HM2j the adopted PR was recorded in L5's run file (its salvage) through current-set --pr
ok   - HM2k L4's salvaged run file reads ## Status: done
ok   - HM3 L6 held: the AUT-MERGED human line
ok   - HM3b … no hand-merged line, no backstop for L6
ok   - HM3c … L6 kept, its Queue row unchecked, the hold marker in the lanes root (never the lane)
ok   - HM3d reqs/a.md checked off once, the lock kept for L6
ok   - HM3e lane-status (a run that cannot ask): merged, the reason is the hold's
ok   - HM3f a re-run asks again, still closes nothing
ok   - HM4 lane-handmerge-decide close: exit 0, the salvage line, the hold cleared
ok   - HM4b … the bundle sits under <primary>-lanes/<parent>/salvage/, verifies, and holds the left-out tip
ok   - HM4c … one parent Progress line records the decision (no absolute path)
ok   - HM4d L6 closes out
ok   - HM4e … its backstop finalized it
ok   - HM4f … checked off and removed
ok   - HM4g … removed
ok   - HM4h … closeout kept feature/hm6, so it was dropped (its commits in the verified bundle) and closeout ran once more
ok   - HM5 wave end: Queue empty, parent done, lock released
ok   - HM5b the bundle outlives the lane
ok   - HM5c (AC9) the gh calls were reads only
ok   - HN1 (AC8) escalated + PR OPEN ⇒ today's waiting line
ok   - HN2 (AC8) escalated + PR CLOSED unmerged ⇒ today's gone line
ok   - HN3 (AC6) a meta-push-failed marker beats the MERGED PR
ok   - HN4 (AC6) a closeout leftover marker beats the MERGED PR
ok   - HN5 every lane kept, nothing checked off
ok   - HN6 L5 held (one commit left out)
ok   - HN7 lane-handmerge-decide keep: exit 0, no bundle
ok   - HN8 a kept lane waits
ok   - HN9 lane-status names the keep
ok   - HN10 lane-handmerge-decide with no hold to answer is refused, nothing written
ok   - HN11 lane-convert-ready without --hand-merged still refuses an escalated lane (not ready_for_release)
ok   - HN12 lane-convert-ready --hand-merged on an OPEN PR refuses (fail CLOSED), the run file untouched
```

These show the script logic against a stubbed `gh`. They do not show GitHub's real `MERGED` state and `headRefOid`
after a merge made in the web UI, a real coordinator `--resume` session, or the real run-lock release in a live
primary. Validation 5 exists to show those.
