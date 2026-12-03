<!-- bump: minor -->
Phase and lane sessions start with only the connectors a project names
Every headless session `/automate` starts, a phase session (Launch Pad, Supervisor, drain) and a parallel lane, now
starts with `--strict-mcp-config`, so it no longer loads the owner's user, project, local or claude.ai connectors,
whose tool names and instructions were re-sent on every model call of the session and of every agent it spawned.
**A project that relies on a connector inside phases must now name it:** add
`"phase_mcp_servers": ["<name>", …]` to `.supervisor/config.json`, where each name is a server in the checkout's
project `.mcp.json` (`.mcpServers.<name>`); those definitions are passed inline with `--mcp-config`. Absent or `[]`
loads no connector. A name missing from `.mcp.json` is noted as `launch: mcp_connector_missing <name> (not in
.mcp.json)` in the session's stream log and on the launch output, and the session starts without it. A malformed
setting (a `config.json` that is not JSON, a value that is not an array of names, or names requested from a
`.mcp.json` that is not JSON) refuses the launch with `refused — <lane|phase> — mcp_setting_malformed: <detail>`
and starts no process. It never falls back to loading every connector. Contract: the "Connectors in phase and
lane sessions" paragraph of `loomwright/skills/automate-loop/lanes.md`; evidence:
`docs/evidence/phase-sessions-strict-mcp.md`.
