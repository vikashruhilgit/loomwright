<!-- bump: minor -->
A structural backstop re-hashes the protected files after every tool call and latches the session on any change
The test-integrity guard's blocklist reads command text, and shell forms it had not seen kept getting past it
(#1028, #1029, #1031, #1032: `git --git-dir .git apply <patch>`, `time rm -rf .husky`, `echo x & rm -rf .husky`,
`$(rm -rf .husky)`). A second, structural layer now checks the result instead. When a session is armed,
`guard-arm.sh` records a manifest of every protected file (with their arm-time bytes) beside the marker, and the
marker records the manifest's digest. A new `PostToolUse` leaf, `guard-backstop.sh`, matching every tool, re-hashes
them after each tool call. On any change (a changed, deleted or new protected file, or a changed `core.hooksPath`)
it blocks with a reason naming each file and the exact restore command, and latches the session. While latched,
the `PreToolUse` guard denies Bash, Write and Edit except the restore command, read-only `git status`/`diff`/`log`,
`cat` and `ls`; Read, Grep and Glob stay allowed, ending the session disarms, and the latch clears itself once the
hashes match again. The leaf carries no `|| true` and `"onFailure": "block"`; the protected-path predicate now
lives once, in `guard-backstop.sh`, for both layers. The process-env opt-out re-baselines instead of blocking, and
an inline `VAR=1 cmd` prefix still does not opt out. Forms that change no protected file (`commit -n` behind a
global option or `&`, #1052's `eval $(echo git push)`) are not caught and are listed in `docs/HOOKS.md`'s honest
limits, along with an open interaction found in the live run: with telemetry on, the plugin's own SessionStart
leaf creates `.claude/settings.local.json`, which latches a session that was armed before it ran. Measured: the
unarmed path runs no `jq` and no `git` (median 2.7–5.5 ms); the armed path median 61–74 ms, p95 72–82 ms. Layering,
timings, the PostToolUse decision-shape probe and a live scratch-session transcript:
`docs/evidence/structural-guard-backstop.md`.
