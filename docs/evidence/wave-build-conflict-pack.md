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
nothing else. After the fix: `passed: 135  failed: 0` (W4f2 and W11d2 were added on review).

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
block: wave-build STOPPED on a merge conflict in automate-2026-12-09-005520 (L15 PR #1189: loomwright/skills/automate-loop/lanes.md) and its conflict pack is still open: <tmp>/work/loomwright/.supervisor/wave-conflict/automate-2026-12-09-005520. Integrate it: edit each file under <tmp>/work/loomwright/.supervisor/wave-conflict/automate-2026-12-09-005520/files/ to keep both lanes' changes, then run bash <this checkout>/loomwright/scripts/automate-wave.sh wave-build <tmp>/work/loomwright/.supervisor/automate/automate-2026-12-09-005520.md --wave-branch wave/automate-2026-12-09-005520-w5 --resolved as a BACKGROUND command. Only when you cannot resolve it safely, ask the owner ONE question with header AUT-CONFLICT (Resolve with my note / Keep parked) (skills/automate-loop/lanes.md step 9). Never end the turn on a free-text report of the conflict; once the owner answered Keep parked, end the turn.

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

## A real model coordinator takes the same STOP

`repro-wave5.sh <this checkout> <clone> model` runs the same sandbox (same real heads, same real `wave-build`, same
local origin and `gh` stub). Steps 3–5 go to a **real model coordinator** instead of the script: a headless `claude -p`
session (Claude Code 2.1.333) started in the sandbox checkout. It holds the run lock, its Stop hook is this branch's
`guard-lane-wait-armed.sh`, and its protocol is `lanes.md` step 9 quoted from this branch. Its prompt gives it only
the STOP line `wave-build` printed. It is not told how to resolve the conflict or which way to go, so integrating or
asking AUT-CONFLICT is its own call. User settings are not loaded, so no plugins and no MCP servers. Run on
2026-12-14; temp paths are shortened, and the coordinator's final message is cut at 1,500 characters:

```
=== 1. wave-build (as the coordinator ran it at 02:18Z) ===
wave-build: worktree — <tmp>/tmp/automate-wave-automate-2026-12-09-005520-w5.CJHN51/wt on wave/automate-2026-12-09-005520-w5 off origin/main 8d72667cd1c7
wave-build: merge — L13 (reqs/2026-12-03-190511-setup-status-report-and-base-branch-signal.md) PR #1187 f665ebcd4254
wave-build: merge — L14 (reqs/2026-11-21-052813-killed-supervisor-phase-resumes-instead-of-replanning.md) PR #1188 67d21588d1b1
wave-build: landed — main moved under L15: 1 commit(s) since its merge-base, none shares its files
wave-build: STOPPED — conflict merging L15 (PR #1189) in loomwright/skills/automate-loop/lanes.md — integrate it: edit each file under <tmp>/work/loomwright/.supervisor/wave-conflict/automate-2026-12-09-005520/files/ to keep both sides (wave-plan's conflict rules), then run wave-build <tmp>/work/loomwright/.supervisor/automate/automate-2026-12-09-005520.md --wave-branch wave/automate-2026-12-09-005520-w5 --resolved; if it cannot be resolved safely, ask the owner ONE AUT-CONFLICT question; worktree kept at <tmp>/tmp/automate-wave-automate-2026-12-09-005520-w5.CJHN51/wt
exit=2
=== 3-5. a model coordinator takes the STOP (claude -p, Stop hook = this checkout's guard) ===
claude exit=0 · turns: 5
--- the coordinator's tool calls (Bash commands and edited paths, temp paths as-is):
Bash: cd <tmp>/work/loomwright/.supervisor/wave-conflict/automate-2026-12-09-005520 && cat manifest && find files -type f
Bash: grep -n -B3 -A40 '^<<<<<<<' files/loomwright/skills/automate-loop/lanes.md | head -150; grep -c '^<<<<<<<' files/loomwright/skills/automate-loop/lanes.md
Bash: cd <tmp>/work/loomwright/.supervisor/wave-conflict/automate-2026-12-09-005520/files/loomwright/skills/automate-loop && python3 -I - lanes.md <<'EOF' ⏎ import sys ⏎ p=sys.argv[1]; L=open(p).read().split('\n') ⏎ s=L.index('<<<<<<< HEAD'); m=L.index('=======',s); e=next(i for i in range(m,len(L)) if L[i].startswith('>>>>>>> ')) ⏎ ours=
Bash: bash <this checkout>/loomwright/scripts/automate-wave.sh wave-build <tmp>/work/loomwright/.supervisor/automate/automate-2026-12-09-005520.md --wave-branch wave/automate-2026-12-09-005520-w5 --resolved 2>&1 | tail -20
Read: <session tasks dir>/bidpebz4u.output
--- AUT-CONFLICT asks: 0
--- Stop hook blocks seen by the session: 0
--- the coordinator's final message:
I resolved the wave 5 conflict. The resumed build (`wave-build ... --wave-branch wave/automate-2026-12-09-005520-w5 --resolved`) is running in the background, and I'll pass on its last line when it finishes.

The conflict was one spot in `loomwright/skills/automate-loop/lanes.md`, where L15 (PR #1189) and the wave branch had each changed one of two neighbouring bullets. Neither change contradicts the other, so I kept both:
- **Wave branch side:** the `no_pr_stop` bullet now says a died Supervisor phase that passed its resume limit (`phase_died_resume_limit`) also stops with no PR.
- **L15 side:** the `died`/`lost_to_reset` bullet now says a dead or stalled lane whose PR the owner merged by hand reads `merged` instead, and `fleet-closeout` closes it out.

I edited only the conflict pack copy of the file, which now has no conflict markers left. The kept worktree and the lane branches are untouched.
Wave 5 is built and its PR is open for you to review and merge: **https://github.com/o/r/pull/1999**

The build's last line: `wave-build: opened — https://github.com/o/r/pull/1999 (overlap: 2 file(s) changed by 2+ lanes of this wave — listed in the PR body; review them before merging)`

- **Lanes:** the PR contains L13 (PR #1187), L14 (PR #1188) and L15 (PR #1189), plus the release commit for v18.20.0 as the branch's last commit.
- **Conflict fix:** my fix to `loomwright/skills/automate-loop/lanes.md` from the L15 merge is listed in the PR body so you can review it.
- **CI is not

=== 6. result ===
merges on wave/automate-2026-12-09-005520-w5:
  9ed93fea chore(release): v18.20.0 — fold wave 5 fragments (re/2026, re/2026, re/2026)
  8e138071 Merge lane L15 (reqs/2026-11-21-052813-lane-with-hand-merged-pr-closes-out.md) PR #1189
  305ccdf6 Merge lane L14 (reqs/2026-11-21-052813-killed-supervisor-phase-resumes-instead-of-replanning.md) PR #1188
  f563d237 Merge lane L13 (reqs/2026-12-03-190511-setup-status-report-and-base-branch-signal.md) PR #1187
L14's change kept: 1 · L15's change kept: 1
lanes.md: the L15 merge commit vs L15's own head:  1 file changed, 1 insertion(+), 1 deletion(-)
PR body integration line: - Integrated on a merge conflict (by the coordinator, from the conflict pack — review it before merging): loomwright/skills/automate-loop/lanes.md (L15)
record: wave built: wave/automate-2026-12-09-005520-w5 — PR https://github.com/o/r/pull/1999 (lanes: L13 PR #1187, L14 PR #1188, L15 PR #1189; ci pass; release v18.20.0; overlap 2 file(s) changed by 2+ lanes; integrated loomwright/skills/automate-loop/lanes.md (L15))
pack left: no · forbidden gh calls: 0
Stop guard after: {}
```

Verdict: PASS. The model read the pack and judged that the two lanes' edits to neighbouring bullets don't contradict
each other. It kept both by editing only the pack file, then ran `wave-build --wave-branch … --resolved` itself. The
build finished: the merge, the CI stub, the release fold and the PR. The PR body and the `wave built:` line record the
integration, and no pack is left. It made 0 AUT-CONFLICT asks, because none were needed, and it never ended the turn
on a free-text report of the conflict. The Stop guard never had to block, because the coordinator acted before
ending its turn.

Not exercised here: the `AUT-CONFLICT` path with a model, meaning two lanes that truly contradict each other. Its
mechanism is covered by `test-guard-lane-wait-armed.sh` W1–W1e (the block names the question) and by
`check-gate-headers.sh` (the catalog ask site). Also not exercised: Studio rendering the card, which it does for any
catalog `header` asked through the ask tool.
