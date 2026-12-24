#!/usr/bin/env bash
# session-isolation-lib.sh — the ONE definition of the flags that start a detached headless session
# isolated from the checkout it runs in. SOURCED, never run: it sets one variable and defines nothing else.
#
#   LW_ISOLATION_FLAGS   --setting-sources user --strict-mcp-config
#
# `--setting-sources user` loads only the user's own settings, never the checkout's project or local
# settings (its hooks and permissions); `--strict-mcp-config` loads no MCP server the checkout or the user
# configured (never pair it with `--mcp-config` in these launchers). A launcher started from a drain's
# worktree, a checkout of the PR head, would otherwise run whatever hooks and MCP servers that PR committed.
#
# The value is word-split on purpose at each launch site (`$ISOLATION_FLAGS`, unquoted): no flag or value
# holds a space or a glob. Readers: dispatch-pr-postmortem.sh (the drain's postmortem session),
# dispatch-pr-review.sh (the review drain's runner), and any other launcher that starts an isolated
# session — each sources this file and never writes the flags itself.
# test-session-isolation-lib.sh fails when a launcher writes its own copy, stops sourcing this file, or prints
# flags that differ from this value. bash 3.2 safe.
LW_ISOLATION_FLAGS="--setting-sources user --strict-mcp-config"
