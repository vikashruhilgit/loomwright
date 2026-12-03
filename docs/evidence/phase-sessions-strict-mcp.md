# Evidence — phase and lane sessions start with only the named connectors

Requirement: `.supervisor/requirements/2026-12-03-104203-phase-and-lane-sessions-start-without-unused-connectors.md`
(AC3 of its brief). Captured 2026-12-03 on macOS (Darwin 25.6.0), Claude Code CLI `2.1.333 (Claude Code)`, branch
`feature/phase-lane-sessions-strict-mcp`, base `56a2b6a`, in this checkout. Real `claude` sessions on the owner's
account, so the owner's claude.ai connectors were live.

**Status in one line:** with the flags the changed launcher builds, a one-turn headless session loaded no MCP
server, 35 tools instead of 212, and its first call carried 60,496 input tokens instead of 69,975 (9,479 fewer,
13.5%). Both the owner's claude.ai connectors and an MCP server bundled with a plugin are dropped. The requirement's
Validation 3 (a full `/automate` item after the change) is NOT run here; it is the owner's post-install run.

## Method

1. **The two flag lists, from the launchers themselves.** A stub `claude` on `PATH` recorded its argv
   (NUL-separated). `phase-launch <probe run file> supervisor --owner-command '/automate --resume'
   --coordinator-session ac3probe -- 'reply ok'` was run once with this branch's
   `loomwright/scripts/automate-lanes.sh` and once with the base commit's copy (`git archive 56a2b6a loomwright`
   into a scratch dir). Both used this checkout as the run's checkout and `LOOMWRIGHT_ROOT=<this checkout>/loomwright`,
   so `--plugin-dir` names the same plugin tree. This checkout has no `.mcp.json` and its `.supervisor/config.json`
   has no `phase_mcp_servers`, so the changed list is the empty-set case. The probe run file and phase dir were
   removed afterwards. The two argv lists differ in exactly two words:

   ```text
   6a7
   > --strict-mcp-config
   20c21   (the --settings relay-hook JSON names each launcher's own automate-lanes.sh path)
   ```

2. **One real session per list.** For each list, from this checkout's root:

   ```bash
   jq -n -c '{type: "user", message: {role: "user", content: "reply ok"}}' > stdin.json
   env -u CLAUDECODE -u CLAUDE_PID CLAUDE_CODE_PRINT_BG_WAIT_CEILING_MS=0 \
     perl -e 'alarm shift; exec @ARGV' 240 claude <recorded argv> < stdin.json > <label>.jsonl
   ```

   The base list ran at 2026-12-03T13:18:16Z and the changed list at 2026-12-03T13:19:30Z. Both exited 0, one turn,
   answer `ok`, no tool call. The numbers are read from the `system/init` line and from the FIRST assistant message's
   `message.usage`.

## Results

| Run | `system/init` `mcp_servers` | tools | of which `mcp__*` | first call: input + cache-creation + cache-read |
|-----|-----------------------------|-------|-------------------|--------------------------------------------------|
| pre-change flag list | 9 servers (below) | 212 | 174 | 2 + 40,246 + 29,727 = **69,975** |
| changed flag list (`--strict-mcp-config`, no setting) | `[]` | 35 | 0 | 2 + 14,903 + 45,591 = **60,496** |

The changed run is lower by 9,479 input tokens on the first call. The split between cache-creation and cache-read
differs only because the base run, a minute earlier, had already cached the shared prefix. The sum is the context
size and does not depend on caching.

Pre-change `mcp_servers`, verbatim from the init line:

```json
[{"name":"claude.ai Claude Docs","status":"connected","source":"claudeai"},{"name":"claude.ai Atlassian MCP","status":"connected","source":"claudeai"},{"name":"claude.ai ClickUp","status":"connected","source":"claudeai"},{"name":"claude.ai CircleCI","status":"connected","source":"claudeai"},{"name":"claude.ai Slack","status":"connected","source":"claudeai"},{"name":"claude.ai n8n","status":"needs-auth","source":"claudeai"},{"name":"claude.ai Google Calendar","status":"needs-auth","source":"claudeai"},{"name":"claude.ai Gmail","status":"needs-auth","source":"claudeai"},{"name":"claude.ai Google Drive","status":"needs-auth","source":"claudeai"}]
```

Changed run `mcp_servers`: `[]`. Both runs loaded the same plugins (`loomwright`, `frontend-design`,
`loomwright-lanes`, `selvedge` and six `cc-plugin-*`), so the drop is connectors only.

## Are claude.ai connectors and plugin-bundled MCP servers dropped?

- **claude.ai connectors: dropped.** All nine (`source: "claudeai"`) are in the pre-change init line and none
  in the changed one.
- **Plugin-bundled MCP servers: dropped.** No plugin loaded in the two runs above bundles an MCP server, so a
  second probe used a scratch plugin (`.claude-plugin/plugin.json` plus a `.mcp.json` defining `probe-srv` with
  command `/usr/bin/true`), passed with `--plugin-dir`, prompt `reply ok`, `--model haiku`:

  ```text
  without --strict-mcp-config: mcp_servers = plugin:mcp-probe-plugin:probe-srv=failed, the nine claude.ai connectors
  with    --strict-mcp-config: mcp_servers = []   (plugins list still includes mcp-probe-plugin)
  ```

  `failed` only means `/usr/bin/true` is no MCP server. The server was loaded and tried without the flag, and was not
  loaded with it.
- **A named connector set loads exactly what it names (AC2 on the real CLI).** `claude -p --output-format
  stream-json --verbose --strict-mcp-config --mcp-config '{"mcpServers":{"db":{"command":"/usr/bin/true"}}}'
  --model haiku` (prompt `reply ok` on stdin) started with `mcp_servers = db=failed` and model `claude-haiku-5-5`.
  So only `db` was loaded, and the variadic `--mcp-config` did not swallow the `--model` flag after its value.

## Validation 3 — not run here

The requirement's Validation 3 is one real `/automate` item run after the change: its Launch Pad and Supervisor
first-call context, read from the per-item report, should be lower than the 78–98k baseline, and the item should
reach its normal park. That run has not happened, so this file records no Validation 3 result. It is the owner's
post-install run. The single-session numbers above only bound what that run should show: about 9.5k fewer tokens on
every call on this account.

## Limits

- One account and one machine. The saving depends on how many connectors the owner has: with nine claude.ai
  connectors it was 177 tools and 9,479 tokens per call.
- The permission relay (`--permission-prompt-tool stdio`) and the AskUserQuestion relay hook were not exercised
  under `--strict-mcp-config`. Both one-turn sessions used no tool. They are not MCP servers, so the flag should not
  affect them, but no session here proves it.
- `phase_mcp_servers` names only project-scope servers from the checkout's `.mcp.json`. A plugin-bundled server is
  dropped too, as shown above, and cannot be named back in. Widening the names to other scopes is a later item.
