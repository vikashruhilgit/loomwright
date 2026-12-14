# wave-build conflict: integrated by the coordinator, or one AUT-CONFLICT card — evidence

Live case: `/automate` run `automate-2026-12-09-005520`, wave 5, 2026-12-14T02:19Z (Loomwright 18.18.0/18.19.0).
`wave-build` merged L13 (PR #1187) and L14 (PR #1188), then stopped:

```
wave-build: STOPPED — conflict merging L15 (PR #1189) in loomwright/skills/automate-loop/lanes.md — integrate by hand per wave-plan's conflict rules; worktree kept at /var/folders/…/automate-wave-automate-2026-12-09-005520-w5.3Lzrq7/wt
```

The conflict is the marker-only kind the conflict rules already let the integrator resolve. L14 changed the
`no_pr_stop` bullet and L15 changed the `died, lost_to_reset` bullet right under it, so both sides are kept. But step 9
said "hand the owner the printed worktree", so the coordinator ended its session on a free-text "Your decision:"
report. It raised no structured question, so Studio showed no card and its Manager could not act. The run sat paused
for about an hour. A later session that tried to integrate the conflict was refused by Studio's
`checkout_confinement`, because the kept worktree lies outside the coordinator's checkout.

## The failing test, written first

`loomwright/scripts/test-wave-build.sh` group W11 is the live shape distilled: two lanes each rewrite the same two
adjacent bullets of a markdown file. Before the fix: `passed: 114  failed: 16`. Every W11 check failed, and so did
nothing else. After the fix: `passed: 133  failed: 0`.

## Live-shape replay: the real PR heads on the real base

`docs/evidence/wave-build-conflict-pack/repro-wave5.sh <this checkout> <a clone holding pr1187/pr1188/pr1189>` merges
the real heads `f665ebcd` (#1187), `67d21588` (#1188) and `14efc5d2` (#1189) onto the real base `9ddbcc29` with this
branch's `wave-build`. The replay is hermetic: a local bare origin and a `gh` stub, with nothing on GitHub. The only
fixture commit adds the three items and a stub `scripts/ci-local.sh`, because the real local CI is not run here. The
release step is the real `bump-version.sh`. The "coordinator" step is scripted: for each conflicted line it keeps the
side that changed that line from the merge base. That is the judgment a model coordinator makes for this hunk. A
hunk whose sides differ in length is left to that judgment, and the script refuses it. Output (temporary paths
shortened to `<tmp>`):

```
=== 1. wave-build (as the coordinator ran it at 02:18Z) ===
wave-build: worktree — <tmp>/tmp/automate-wave-automate-2026-12-09-005520-w5.0ZPxmN/wt on wave/automate-2026-12-09-005520-w5 off origin/main 7e1a90ca597e
wave-build: merge — L13 (reqs/2026-12-03-190511-setup-status-report-and-base-branch-signal.md) PR #1187 f665ebcd4254
wave-build: merge — L14 (reqs/2026-11-21-052813-killed-supervisor-phase-resumes-instead-of-replanning.md) PR #1188 67d21588d1b1
wave-build: landed — main moved under L15: 1 commit(s) since its merge-base, none shares its files
wave-build: STOPPED — conflict merging L15 (PR #1189) in loomwright/skills/automate-loop/lanes.md — integrate it: edit each file under <tmp>/work/loomwright/.supervisor/wave-conflict/automate-2026-12-09-005520/files/ to keep both sides (wave-plan's conflict rules), then run wave-build <tmp>/work/loomwright/.supervisor/automate/automate-2026-12-09-005520.md --wave-branch wave/automate-2026-12-09-005520-w5 --resolved; if it cannot be resolved safely, ask the owner ONE AUT-CONFLICT question; worktree kept at <tmp>/tmp/automate-wave-automate-2026-12-09-005520-w5.0ZPxmN/wt
exit=2

=== 2. the conflict pack ===
lane	L15
pr	1189
sha	14efc5d2e5316c076a131f3afb875f4eafc437b9
item	reqs/2026-11-21-052813-lane-with-hand-merged-pr-closes-out.md
msg	Merge lane L15 (reqs/2026-11-21-052813-lane-with-hand-merged-pr-closes-out.md) PR #1189
branch	wave/automate-2026-12-09-005520-w5
worktree	<tmp>/tmp/automate-wave-automate-2026-12-09-005520-w5.0ZPxmN/wt
head	b41bb77c5bfc851addd35b2a8fe86afa6f7d2700
file	loomwright/skills/automate-loop/lanes.md
--- files/: ./loomwright/skills/automate-loop/lanes.md
--- parent ## Progress:
- 2026-12-14T03:47:15Z wave build stopped: conflict merging L15 (PR #1189) in loomwright/skills/automate-loop/lanes.md — conflict pack .supervisor/wave-conflict/automate-2026-12-09-005520

=== 3. the coordinator tries to end its turn without acting (Stop guard) ===
block: wave-build STOPPED on a merge conflict in automate-2026-12-09-005520 (L15 PR #1189: loomwright/skills/automate-loop/lanes.md) and its conflict pack is still open: <tmp>/work/loomwright/.supervisor/wave-conflict/automate-2026-12-09-005520. Integrate it: edit each file under <tmp>/work/loomwright/.supervisor/wave-conflict/automate-2026-12-09-005520/files/ to keep both lanes' changes, then run bash /private/tmp/claude-501/s/776538760597/scratchpad/lw/loomwright/scripts/automate-wave.sh wave-build <tmp>/work/loomwright/.supervisor/automate/automate-2026-12-09-005520.md --wave-branch wave/automate-2026-12-09-005520-w5 --resolved as a BACKGROUND command. Only when you cannot resolve it safely, ask the owner ONE question with header AUT-CONFLICT (Resolve with my note / Keep parked) (skills/automate-loop/lanes.md step 9). Never end the turn on a free-text report of the conflict; once the owner answered Keep parked, end the turn.

=== 4. the coordinator integrates the pack (both sides kept) ===
integrated loomwright/skills/automate-loop/lanes.md: 0 markers left

=== 5. wave-build --resolved ===
wave-build: worktree — <tmp>/tmp/automate-wave-automate-2026-12-09-005520-w5.0ZPxmN/wt on wave/automate-2026-12-09-005520-w5 (the stopped build's, at b41bb77c5bfc)
wave-build: merge — L13 (reqs/2026-12-03-190511-setup-status-report-and-base-branch-signal.md) PR #1187 f665ebcd4254 (already on wave/automate-2026-12-09-005520-w5)
wave-build: merge — L14 (reqs/2026-11-21-052813-killed-supervisor-phase-resumes-instead-of-replanning.md) PR #1188 67d21588d1b1 (already on wave/automate-2026-12-09-005520-w5)
wave-build: resolved — loomwright/skills/automate-loop/lanes.md merging L15 (PR #1189), integrated from the conflict pack
wave-build: merge — L15 (reqs/2026-11-21-052813-lane-with-hand-merged-pr-closes-out.md) PR #1189 14efc5d2e531
wave-build: ci — pass (ci-local: PASS (repro stub: the real local CI is not run here))
wave-build: release — v18.20.0 committed 2859b5559e01
wave-build: push — origin/wave/automate-2026-12-09-005520-w5 at 2859b5559e01
wave-build: record — automate-2026-12-09-005520 ## Progress: 2026-12-14T03:47:33Z wave built: wave/automate-2026-12-09-005520-w5 — PR https://github.com/o/r/pull/1999 (lanes: L13 PR #1187, L14 PR #1188, L15 PR #1189; ci pass; release v18.20.0; overlap 2 file(s) changed by 2+ lanes; integrated loomwright/skills/automate-loop/lanes.md (L15))
wave-build: cleanup — worktree removed (wave/automate-2026-12-09-005520-w5 kept, pushed)
wave-build: watch — auto-resume: wave watch not armed (LOOMWRIGHT_AUTO_RESUME_ARM=0)
wave-build: opened — https://github.com/o/r/pull/1999 (overlap: 2 file(s) changed by 2+ lanes of this wave — listed in the PR body; review them before merging)
exit=0

=== 6. result ===
merges on wave/automate-2026-12-09-005520-w5:
  2859b555 chore(release): v18.20.0 — fold wave 5 fragments (re/2026, re/2026, re/2026)
  b3e6ab20 Merge lane L15 (reqs/2026-11-21-052813-lane-with-hand-merged-pr-closes-out.md) PR #1189
  b41bb77c Merge lane L14 (reqs/2026-11-21-052813-killed-supervisor-phase-resumes-instead-of-replanning.md) PR #1188
  546ef1b6 Merge lane L13 (reqs/2026-12-03-190511-setup-status-report-and-base-branch-signal.md) PR #1187
L14's change kept: 1 · L15's change kept: 1
lanes.md: the L15 merge commit vs L15's own head:  1 file changed, 1 insertion(+), 1 deletion(-)
PR body integration line: - Integrated on a merge conflict (by the coordinator, from the conflict pack — review it before merging): loomwright/skills/automate-loop/lanes.md (L15)
record: wave built: wave/automate-2026-12-09-005520-w5 — PR https://github.com/o/r/pull/1999 (lanes: L13 PR #1187, L14 PR #1188, L15 PR #1189; ci pass; release v18.20.0; overlap 2 file(s) changed by 2+ lanes; integrated loomwright/skills/automate-loop/lanes.md (L15))
pack left: no · forbidden gh calls: 0
Stop guard after: {}
exit=0
```

Verdict: PASS. The STOP leaves a conflict pack inside the checkout and a `## Progress` line. The coordinator's bare
turn end is blocked once, and the block names the pack, `--resolved` and AUT-CONFLICT. `--resolved` keeps both L14's
and L15's change, finishes CI, the release fold, the push and the PR, and records the integration in the PR body and
on the `wave built:` line. The pack is gone afterwards, and the guard is clear.

Not exercised here: a model coordinator actually choosing between integrating and asking. That is the prose in
`skills/automate-loop/lanes.md` step 9 and the Stop guard. Also not exercised: Studio rendering the `AUT-CONFLICT`
card, which it does for any catalog `header` asked through the ask tool. Both get checked on the next live wave
conflict.
