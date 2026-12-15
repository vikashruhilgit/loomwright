# wave-build reclaims its own dead build; wave numbers stay unique — live-shape evidence

Run `automate-2026-12-09-005520` (the owner's primary), read only. Nothing under the primary was written.

## The live state (2026-12-15)

- `## Current` line 55: `- wave: 1 | items: …capabilities-declare-host-callable-reports-and-actions.md, …automate-finds-existing-work-before-writing-a-story.md`
  — the sixth wave, recorded as wave 1 by a re-plan (`## Progress` already has `wave built: wave/automate-2026-12-09-005520-w1-r2`, wave 1's).
- Local branch `wave/automate-2026-12-09-005520-w1` at `e17e210f`: `Merge lane L17 (…) PR #1195` on `Merge lane L16 (…) PR #1193` on `origin/main` `ed93ee3d`.
- Its worktree: `/private/var/folders/…/T/automate-wave-automate-2026-12-09-005520-w1.gWezcg/wt`, clean.
- `ci-local.log` there ends `run-self-tests: FAIL (exit 143, 12s)`: the build was killed in local CI.
- No `.wave-build.lock`, no `wave/automate-2026-12-09-005520-*` branch on origin, `gh pr list --head wave/automate-2026-12-09-005520-w1 --state all` ⇒ `[]`.
- Before this fix a re-run refuses at the local-branch check (`@branch_exists`) with `remove it (git worktree remove <path>; git branch -D …)`.

## The new check on that state (read-only probe)

`_wb_dead_check` from this branch's `automate-wave.sh`, sourced, with WV_ROWS built from the lane table and the two
lane PRs' live head shas (`gh pr view 1193|1195 --json headRefOid`), and the real `gh pr list` read:

```
DEAD: lanes=[L16 PR #1193, L17 PR #1195] wts=[/private/var/folders/jh/…/T/automate-wave-automate-2026-12-09-005520-w1.gWezcg/wt]
```

So a `wave-build` re-run on this code reclaims the dead build (its worktree and branch go, `wave build reclaimed:
wave/automate-2026-12-09-005520-w1 at e17e210f… — a dead build's (lane merges L16 PR #1193, L17 PR #1195)` is
appended to `## Progress`) and rebuilds from a fresh `origin/main`. The full rebuild was not run here: it writes the
primary and runs local CI, which is the parent session's call.

## Wave numbering

`current-wave` is the only writer of `- wave:`. With this fix, a re-plan that asks for `--wave 1` in this run is
written as `- wave: 6` (the highest built is `wave/…-w5`; `-w1-r2` and `-w2-r7` count as waves 1 and 2). The live
line already says `wave: 1`, and nothing rewrites it until the next plan, so the rebuilt sixth wave is still named
`…-w1` / "Wave 1" — no collision (`-w1-r2` is a different name, and the dead `-w1` is reclaimed, not suffixed).

## Hermetic tests

- `test-wave-build.sh` W12 (W12a–W12m) and W3g/W3g2: 11 failing before the fix, `passed: 150 failed: 0` after. W12k–l (a build stopped at the push, its release commit at the tip, is reclaimed) and W12m (a locked worktree is never reclaimed) are load-bearing: removing the release-tip allowance fails W12l alone, removing the locked check fails W12m alone.
- `test-automate-helpers.d/15-lane-seams.sh`: the re-plan renumbering test fails before the fix, passes after.
