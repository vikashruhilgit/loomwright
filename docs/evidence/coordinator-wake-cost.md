# Coordinator and lens sessions start without MCP servers

Captured 2026-12-24 on macOS, Claude Code CLI 2.1.355. Two launchers still started `claude -p` without
`--strict-mcp-config`: the default coordinator spawn in `scripts/automate-auto-resume.sh` and the `claude` entry of the
lens provider table, `scripts/adapters/providers/provider-claude.sh`. Lanes, phase sessions and the drain and postmortem
dispatchers already pass it.

## The coordinator needs no MCP server

- Transcripts of the last 7 days of one repo, read only: 136 sessions opened by `/loomwright:automate --resume <run>`,
  0 `mcp__*` tool calls.
- `skills/automate-loop/`, `commands/automate.md` and `scripts/automate-*.sh` name no `mcp__` tool.
- `AR_ALLOWED_TOOLS`, the spawn's own allowlist, names no MCP tool.

`--setting-sources` is deliberately not added: it would also drop the project's settings, a separate change. What the
flag saves was measured for the lane flag list in `phase-sessions-strict-mcp.md` (9,479 input tokens on the first call,
on one account with nine connectors). It was not measured again for a coordinator, since no coordinator was started.

## The tests read the argv a stub received

`test-automate-auto-resume.sh` group (sp) and `test-lens-run.sh` group N put a stub `claude` on `PATH` and compare what
it was given. On the unchanged launchers (base a092e11a):

```text
  FAIL: sp1 claude receives exactly the pinned argv, --strict-mcp-config included
  ok: sp2 no connector set and no settings filter is passed (project settings still load)
  ok: sp3 with the launcher seam set: its four arguments, and claude is never started
  FAIL: sp4 mutation: without the flag the argv differs from the pinned one (sp1 would fail)
  FAIL: N the claude argv starts no MCP server: --strict-mcp-config before the prompt, never --mcp-config (expected [-p|--output-format|json|--strict-mcp-config] got [-p|--output-format|json|Role: review])
```

(sp4 needs the flag to exist before it can delete it.) With the change all of them pass. sp3 passes on both, so
`LOOMWRIGHT_AUTO_RESUME_LAUNCHER` behaves as before.

## The lens provider: a reviewed commit could start its own server

`lens-run.sh` runs the CLI with its working directory in a checkout of the reviewed commit. The isolated HOME keeps the
user's servers out, but not that commit's own. Probe: a scratch repo whose `.mcp.json` names a script that writes a
marker file, and whose `.claude/settings.json` sets `enableAllProjectMcpServers`. Isolated HOME and environment, no
login, so no model call was possible.

| flag | `system/init` `mcp_servers` | marker written |
|---|---|---|
| none | `[{"name":"probe","status":"failed","source":"project"}]` | yes |
| `--strict-mcp-config` | `[]` | no |

`failed` only means the script is no MCP server: it was executed. **Not closed here:** a `SessionStart` hook committed in
the same `.claude/settings.json` ran in both rows. The flag does not cover hooks.
