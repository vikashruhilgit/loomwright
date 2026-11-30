<!-- bump: minor -->
A structural backstop re-hashes the protected files after every tool call and latches the session on any change
The test-integrity guard's blocklist reads command text, and shell forms it had not seen kept getting past it
(#1028, #1029, #1031, #1032: `git --git-dir .git apply <patch>`, `time rm -rf .husky`, `echo x & rm -rf .husky`,
`$(rm -rf .husky)`). A second, structural layer now checks the result instead. When a session is armed,
`guard-arm.sh` records a manifest of every protected file (with their arm-time bytes) beside the marker, and the
marker records the manifest's digest. A new `PostToolUse` leaf, `guard-backstop.sh`, matching every tool, re-hashes
them after each tool call. On any change (a changed, deleted or new protected file, or a changed `core.hooksPath`)
it blocks with a reason naming each file and the exact restore command, and latches the session. While latched,
the `PreToolUse` guard denies Bash, Write and Edit except the restore command, read-only `cat`, `ls`, `git status`,
and exactly `git diff --no-ext-diff --no-textconv` / `git log --no-ext-diff --no-textconv` (a plain `git diff` is
denied, since it runs repo-named diff drivers), every word in a safe character set so quotes, braces, globs and
expansions cannot rebuild a refused flag; Read, Grep and Glob stay allowed, ending the session disarms, and the
latch clears itself once the hashes match again. So that ordinary writes do not latch a session, the two Claude
Code settings files are hashed as a projection of only the keys that can disarm the guard (`env` minus
`OTEL_RESOURCE_ATTRIBUTES`, `hooks`, `disableAllHooks`, `allowManagedHooksOnly`; never `permissions`, which a "don't
ask again" answer writes), restore rewrites only those keys, and Husky's generated `.husky/_/` is not hashed; what
that leaves unprotected is listed in `docs/HOOKS.md`. The leaf carries no `|| true` and
`"onFailure": "block"`; the protected-path predicate and the session-id rule now live once, in `guard-backstop.sh`,
for both layers. The process-env opt-out never blocks; it re-baselines only together with the session's
`<id>.optout` record, which the `PreToolUse` guard writes from the launch env, so an inline `VAR=1 cmd` prefix,
including a hand-run of the backstop itself, never opts out. Forms that change no protected file (`commit -n`
behind a global option or `&`, #1052's `eval $(echo git push)`) are not caught and are listed in `docs/HOOKS.md`'s
honest limits. The live run found that, with telemetry on, the plugin's own SessionStart leaf creates
`.claude/settings.local.json`, which latched a review drain armed before it ran; the dispatcher now runs that leaf
before its pre-arm, and the drain's allowlist admits the restore command (and no `guard-backstop.sh` at any other
path). Measured: the unarmed path runs no `jq` and no `git` (median 2.7–5.5 ms); the armed path median 61–78 ms,
p95 72–87 ms. Layering,
timings, the PostToolUse decision-shape probe and a live scratch-session transcript:
`docs/evidence/structural-guard-backstop.md`.
