<!-- bump: minor -->
lane-status shows a running lane's real step and PR, not only what its run file heard back
While a lane's Supervisor phase runs as its own session, the lane's run file learns its step and PR only when that
session hands back, so `lane-status --json` (and Studio's Lanes page) read "Build · INIT" with no PR for hours: run
automate-2026-12-09-005520 L7 showed that from 09:34Z while PR #1173 opened at 12:52Z and Phase 4.5 ran 3+ hours.
For a running lane, lane-status now reads the verified live phase session (`launch-pad` / `supervisor` / `drain`,
the same pid + start + command-line check `phase-wait` uses), trusts the Supervisor state whose `session_id` is that
phase session's, and looks the PR up with `gh pr list --head <branch>` (the state's branch, else the clone's
checked-out non-default branch). A PR created before the item's `picked` line never counts; a found PR is cached
in `<lanes root>/<lane>.live-pr`, a miss re-asked after `LOOMWRIGHT_LANES_LIVE_PR_TTL_S` (default 60) seconds;
anything unreadable reads as before. Each lane object gains `pr_source` (`run_file` | `live`) and `live_phase`.
