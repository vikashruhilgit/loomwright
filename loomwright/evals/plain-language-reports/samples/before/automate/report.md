Lane L8 has finished. PR #1166 has passed review and the lane is paused at `ready_for_release`, which is where a lane stops when it's done. Don't merge it on its own: it goes into the wave PR that the coordinator builds with `wave-build` once every lane in the wave is ready.

- **PR:** https://github.com/vikashruhilgit/loomwright/pull/1166, head `4c768c29`, all checks green. It adds the per-command `host_limit` / `host_limits` fields to `capabilities.json`, all decided by one pin rule in `build-capabilities.sh`.
- **Supervisor phase:** finished. Its self-review failed first, then two fix rounds fixed all 6 findings and the final review passed.
- **First review-and-fix pass:** passed with no fixes needed and 3 findings dismissed.
- **Your choice ("Fix selected", findings 1 and 3):** commit `4c768c29` fixes both.
  - Finding 1: `janitor-report.sh --root=/path` now gets the same limit as `--root /path` (none instead of `manual_only`). An equals-form flag that isn't on the read-only list still gets the stricter limit.
  - Finding 3: 4 of the rule parser's checks had no test that breaks the rule on purpose, so 4 were added. The other 10 were already covered.
  - The worker ran the affected suites (24/24 pass) and `test-build-capabilities.sh` (250/250 pass, under Homebrew bash because macOS bash 3.2 can't parse the generator; that problem predates this PR).
- **Second review pass on `4c768c29`:** passed in 2 rounds with nothing new to fix. All 4 review comments it read were dismissed, each citing the file line or commit that already answers it.
- **Finding 2 and the run-summary draft:** filed as follow-ups without a question. You can drop one with `automate-helpers.sh dismissed-decide .supervisor/automate/automate-2026-12-09-005520-L8.md <draft> drop`.

Things that didn't go to plan:
- **The fix worker didn't push.** The lane's own claim on the PR (its marker that this automation is working the PR) had expired while the session was paused. I checked nobody else held it, took it again under the lane's own holder, and confirmed it.
- **The first push was then refused** by the guard that blocks a push until its pre-push check has run on the current commit. I ran that check (`guard-finalize-publish.sh write-marker --if-live`); it found the child agents settled, and the push went through. This only fires in this lane's own checkout, and nothing was force-pushed.
- **Draft files vanished early.** The two draft files you picked were already gone from `proposed/` when I went to read them, so I gave the fix worker the finding text the driver had passed back.
- **The ready notification didn't reach you.** The desktop notification was suppressed or debounced, and no webhook is configured.
- **One progress-log line is malformed.** The "skipped AUT-QUEUE" line near the top of the run file starts with `- -`. The log is append-only, so it stays as written.

Nothing was auto-answered and nothing is still running in the background.
