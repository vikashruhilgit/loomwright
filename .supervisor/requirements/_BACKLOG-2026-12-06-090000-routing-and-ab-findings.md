# Backlog: routed write seats, and what the Claude-vs-Grok A/B found

## Status: done (index document — nothing to implement)

One tracked list for every issue the 2026-12-05 Claude-vs-Grok A/B surfaced, so none of them stays only in a session transcript. The A/B ran in throwaway clones `../lw-ab-claude` and `../lw-ab-grok`; their logs are at `.supervisor/ab-log.md` in each.

## Order (run top to bottom)

- [x] .supervisor/requirements/2026-12-05-203000-routed-write-seats-run-or-say-blocked-and-the-provider-writes-the-code.md
- [ ] .supervisor/requirements/2026-12-06-073000-hooks-write-to-the-checkout-the-session-works-in.md
- [ ] .supervisor/requirements/2026-12-06-090001-review-loop-honours-the-repos-routing.md
- [ ] .supervisor/requirements/2026-12-06-090002-review-loop-can-read-ci-and-run-tests.md
- [ ] .supervisor/requirements/2026-12-05-203001-routed-edit-runs-in-the-background-with-a-configurable-time-limit.md
- [ ] .supervisor/requirements/2026-12-06-090003-routing-needs-a-real-end-to-end-run.md
- [ ] .supervisor/requirements/2026-12-06-090004-provider-check-gives-the-same-answer-twice.md

## Findings → item

| # | Finding | Caused by | Item | State (2026-12-06) |
|---|---|---|---|---|
| 1 | The telemetry hook's `.claude/settings.local.json` makes `write-run.sh` refuse every routed edit | Loomwright (two features clash) | 203000 | MERGED #1115 (a837750, v18.9.0, 2026-12-06) |
| 2 | The readiness check probes an empty temp folder, not the repo | Loomwright | 203000 | MERGED #1115 |
| 3 | No test runs the hook and the write check together | Loomwright | 203000 | MERGED #1115 |
| 4 | The Claude worker wrote the code and Grok pasted it | Loomwright (nothing enforced authorship) | 203000 (stated limits) | MERGED #1115 |
| 5 | Hooks write logs to the launch checkout, not the session's worktree, so false finalize alarms | Loomwright (not Grok-related) | 073000 | approved, building in its own session |
| 6 | The detached review-and-fix loop pushed Claude-written fixes onto the Grok PR | Loomwright | 090001 | pending |
| 7 | The review-and-fix loop's allowlist blocked CI reads and tests, so #1113 ended ESCALATED | Loomwright (not Grok-related) | 090002 | pending |
| 8 | A routed edit has a hard 8-minute cap, and Grok needed about 20 | Loomwright design limit; Grok is slower | 203001 | pending |
| 9 | The routed path was called supported with no real run | process ("a claim no check backs") | 090003 | pending |
| 10 | The write-usable rating flipped between two runs minutes apart | Loomwright check (flaky probe) | 090004 | pending |
| 11 | Plan reviewers ran all 3 rounds, and one ran out of turns | known | memory `subagents-hit-turn-limit-resume-via-sendmessage` | no new item |

## Test-only changes to undo after the A/B
- `~/.claude/settings.json` `env.CLAUDE_CODE_ENABLE_TELEMETRY` was set to `"0"`. Restore it from `~/.claude/settings.json.ab-telemetry-bak-20261205`; the owner does this from a terminal.
- `../lw-ab-grok/loomwright/scripts/adapters/providers/write-run.sh` has a 1500 s cap, marked `--skip-worktree`. Delete the clone when the A/B is finished, but only after the `lw-ab-grok-archive` worktree (branch `feature/automate-run-archive`, run-archive work from session "Loomwright run archival workflow") is merged or removed: that worktree lives on this clone's `.git`.
- User-scope Grok grants for `vikashruhilgit/loomwright`: remove with `bash loomwright/scripts/setup-routing.sh remove` from `../lw-ab-grok` if they are no longer wanted.

## After the fixes land
Re-run the A/B on the same 4 plans from a fresh base, with no test-only patches, telemetry on and the review-and-fix loop routed. That run is item 090003's first recorded smoke evidence.
