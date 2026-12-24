# Evidence — the until-mergeable drain ignored the repo's `drain_fix` routing (PR #1112)

Read back on 2026-12-24 from the drain's own artefacts in the Claude-vs-Grok A/B clone
(`~/Documents/work/AI/lw-ab-grok`), read-only. Home paths are written as `~/…`. Branch
`feature/review-loop-honours-the-repos-routing`, base `c9a13ca8`.

## What happened

PR vikashruhilgit/loomwright#1112 was opened in the clone, whose `.supervisor/config.json` routed every write
seat to Grok under `strict`:

```json
{"seats":{"worker":"grok:grok-4.7","heal_fix":"grok:grok-4.7","drain_fix":"grok:grok-4.7"},"on_unavailable":"strict"}
```

The `gh pr create` hook dispatched the detached drain. The first line of its RUN_LOG
(`~/Documents/work/AI/lw-ab-grok/.supervisor/logs/review-pr-dispatch-20261205T162825Z-af4029895414….log`):

```
DISPATCHED	ts=20261205T162825Z	url=https://github.com/vikashruhilgit/loomwright/pull/1112	until_mergeable=1	runner=loomwright:review-pr-runner	regime=permissive_refused
```

The drain still pushed three fix commits written by Claude, one per fix-worker subagent. Each of the three subagent
transcripts holds exactly one `git push origin HEAD:feature/gate-auto-never-auto-grok`:

| commit | subject |
|---|---|
| `3e452411` | fix(gate-auto): record also refuses a destructive auto label |
| `7ae6262d` | docs(gate-auto): destructive words do not include merge or push |
| `797ab5e2` | docs(gate-auto): point at the word lists instead of restating them |

## Root cause, with evidence

The runner's session transcript is
`~/.claude/projects/-Users-<name>-Documents-work-AI-lw-ab-grok-review-af4029895414/2403cbbd-2f04-4bb6-a0c0-4d2cd03ad9ec.jsonl`.
The plugin paths it ran are all `loomwright/18.8.0`.

1. **The drain never resolved the seat.** Its cwd was `~/Documents/work/AI/lw-ab-grok-review-af4029895414`, the
   sibling drain worktree. The transcript holds 18 Bash calls and none of them runs `resolve-routing.sh`. It
   spawns three Task/Agent prompts, and none carries a `Write seat:` line. The only `Write seat:` text in the
   transcript is a tool result: the runner reading the skill. The seat rule was prose
   (`skills/review-heal/SKILL.md` §"Seat routing (`drain_fix`)") that the runner read and skipped. The driver's
   `fix worker` step carried no seat.
2. **Had it resolved, it would have read no config.** `resolve-routing.sh` read
   `$REPO/.supervisor/config.json` with `REPO="."`. The clone's `.gitignore` line 85 is `.supervisor/*`, so
   no worktree holds that config. A reproduction with the base resolver (`c9a13ca8`) against a scratch
   checkout routing `drain_fix` to `grok:grok-4.7` under `strict`, plus a linked worktree:

   ```
   -- main:      PROVIDER=claude SOURCE=config REASON=provider_not_granted   (scratch HOME holds no grant)
   -- worktree:  PROVIDER=claude SOURCE=default REASON=
   ```

   From the worktree it answers `PROVIDER=claude`, `SOURCE=default`: the config it read was none. The
   dispatcher already linked the worktree to its run root (`run-root.sh mark`), but the resolver never read
   that link.
3. **The review-only regime pushed because the v18.8.0 driver ignored it.** `regime=permissive_refused` makes
   the dispatcher export `LOOMWRIGHT_PR_IS_FORK=1`. The v18.8.0 `review-heal-next-step.sh` recorded `fork` only
   from `isCrossRepository`, so that signal was never read. `ef751406` (2026-12-08, "fix(review-heal): drain
   driver honors the launcher's review-only signal") closed the gap in the driver. Even after it, only the
   driver's step choice stopped the push. The drain's `--allowedTools` still granted
   `Bash(git push origin HEAD:<ref>)`, `git commit` and `Edit(./**)` under a review-only regime.
4. **A resolved routed seat could not have run in a detached drain anyway.** The drain runs under
   `--permission-mode dontAsk` (a plain `printenv` was denied in this transcript), and `DRAIN_SCRIPTS`
   admitted neither `adapters/providers/write-run.sh` nor `adapters/providers/lens-run.sh`. The allowlist drift
   guard in `test-dispatch-pr-review.sh` leg 28 is `grep -ohE 'scripts/[a-z0-9_-]+\.(sh|py)'` over the review-heal
   skill and the runner agent. It cannot match a nested `scripts/adapters/providers/<x>.sh` path, which is why the
   missing rules went unnoticed. The explicit AC2c leg now pins them.

## The fix (this branch)

- `resolve-routing.sh` follows the run-root link (`lw_run_root`), so a marked drain worktree resolves the run
  root's config. Pinned by `test-resolve-routing.sh`.
- `dispatch-pr-review.sh` admits `write-run.sh` / `lens-run.sh` / `resolve-routing.sh`. It gives a routed
  drain one per-dispatch scratch dir (`LOOMWRIGHT_DRAIN_SEAT_DIR`, one `Edit(//<dir>/**)` rule). It strips every
  write rule from a review-only drain (`Edit(./**)`, `git add`/`commit`/`push`, `write-run.sh`, `release-refold.sh`,
  which commits and runs the checkout's `bump-version.sh`, and any double-declared test/lint runner, which runs the
  checkout's code) and denies `Bash(git push:*)`. It logs
  `seat_routing drain_fix provider=… source=… cwd=<worktree>` in the RUN_LOG header. Pinned by
  `test-dispatch-pr-review.sh`.
- `review-heal-next-step.sh` resolves `drain_fix` once at `start` through `RH_ROUTING_CMD` and prints the same
  `seat_routing drain_fix …` line on stderr. A routed seat's every `fix worker` step carries `write_seat`
  (`provider`, `model`, `on_unavailable`, `source`, `prompt_file`, `out_file`, `prompt_line`). A strict seat
  with an empty `PROVIDER` spawns no fix worker and ends ESCALATED through the existing `write_seat_failed:`
  branch. Pinned by `test-review-heal-next-step.d/18-drain-fix-seat.sh`, which also checks that a review-only
  routed drain leaves a fixture bare origin's head ref unchanged.

## Honest limits

- A normal drain now admits the exact `Bash(git rev-parse HEAD)`, the routed fix worker's pre-launch commit
  read (`docs/PROVIDER_ROUTING.md` §"Edit-step procedure" step 2, needed by step 5's `write-run.sh --restore`).
  Its admission under `dontAsk` is pinned only by the list shape (test 57b/57d plus two mutation controls);
  no live `dontAsk` probe of this rule was run, and `scripts/fixtures/drain-allowlist-probe.json` does not
  cover it. If a host denies it, the worker cannot name the restore sha.

- No live routed drain ran end to end here. A real Grok fix worker writing into the seat dir and launching
  `write-run.sh` under the real detached runner needs a live provider and a PR. The hermetic legs prove each
  hand-off (resolution, step field, allowlist, scratch dir), not the provider's edit.
- The runner can still choose not to follow the step's `prompt_line`. The hand-off is now mechanical (the
  driver emits it in the step JSON), but the drain's own result validators do not check that a routed run's
  fix commits were written by the provider.
- A routed reviewer seat (`drain_reviewer`, `fallback_reviewer`) most likely still falls back to a Claude review
  in a detached drain. `lens-run.sh` is admitted, but it needs `--diff`, `--prompt` and `--out` files. The runner
  has Write/Edit disallowed, the drain admits no `git diff` (only `gh pr diff`, to stdout), and a review-only
  drain has no Edit rule and no seat scratch dir. Whether a shell redirect of `gh pr diff` into a file passes
  `dontAsk` was not probed. If it does not, the runner has no admitted way to author those inputs, and the seat
  protocol's non-`ok` branch runs the Claude Task instead. Only the `drain_fix` write seat
  has a mechanical hand-off here.
