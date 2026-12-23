<!-- bump: patch -->
The drain's postmortem session now starts isolated, like the review session
`dispatch-pr-postmortem.sh` launches its detached `claude -p "/loomwright:pr-postmortem <url>"` with
`--plugin-dir <plugin root>` and `--setting-sources user --strict-mcp-config` (never `--mcp-config`). The drain
calls it from its PR-head worktree, where the session used to load that checkout's project settings (hooks,
permissions) and MCP config: a sandbox run of #1295's Validation 5 saw a base-committed `SessionStart` hook fire and
a project MCP server start from the postmortem, though the review runner itself loaded neither. `--plugin-dir` is
the folder above the dispatcher's own `scripts/`, the copy the drain runs from, so the session no longer loads the
installed copy; a real launch from a folder with no loomwright `.claude-plugin/plugin.json` now logs
`PLUGIN_ROOT_UNRESOLVED` and skips (exit 0, no marker). The session's permissions come from the user's settings
only, no longer from the checkout's project settings. The `DRY_RUN_DISPATCH` line prints the same flags.
`test-dispatch-pr-postmortem.sh` case 17 pins the DRY_RUN line, the real launch's argv, both refusals and two
mutation controls.
