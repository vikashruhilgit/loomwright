# Phase and lane sessions start without unused connectors

## Status: done
- **PR:** https://github.com/vikashruhilgit/loomwright/pull/1090

**As the** owner running `/automate`,
**I want** the headless sessions `/automate` launches (Launch Pad, Supervisor and review phases, and parallel lanes) to start without my personal connectors,
**so that** every call in those sessions, and in every agent they spawn, stops carrying tool definitions and instructions nothing in the flow uses.

## Problem

Phase and lane sessions are launched by `_lanes_claude_flags` with no connector restriction, so they load every
connector configured for the owner (ClickUp, Slack, Atlassian, CircleCI, reverse-engineering tools and so on).
Each call then carries those tool names and instructions, and so does each helper agent the phase starts.
Nothing in Loomwright's phases calls them.

## Evidence — observed 2026-12-02/03 (transcripts)

- A session's on-demand tool list held 502 tool names, most from connectors Loomwright never calls; that list alone was ~11k tokens, plus ~4k of connector instructions.
- Phase sessions start at 78–98k context; ~550 calls per item each re-send that starting load (41% of all input in the Supervisor phase is starting load).

## Acceptance criteria

**Happy path**
- [ ] Given a fresh phase or a lane launched by `/automate`, when the session starts, then it loads no MCP connector from the owner's user, project or local configuration (`--strict-mcp-config` with an empty or project-named set).
- [ ] Given the owner names connectors phases need in a project-level setting, when a phase or lane starts, then exactly those connectors load and no others.
- [ ] Given a phase launched under the change, when the per-item report runs, then that phase's first-call context is lower than before the change on the same project.

**Edge cases**
- [ ] Given the named-connector setting is absent or empty, when a phase starts, then no connector loads and the phase runs to its normal result.
- [ ] Given the setting names a connector that does not exist, when a phase starts, then the phase still starts and the launch log names the missing connector.

**Error scenarios**
- [ ] Given a malformed setting, when the phase launch runs, then the launch refuses with a named reason before any session starts, never silently loading every connector.

## Non-goals

- No change to the owner's interactive sessions or their connector settings.
- No change to the permission flags, allowed tools or the question relay.
- Turning connectors off for the owner's own sessions (done by hand on 2026-12-02 for the reverse-engineering connector).

## Owner decisions

- 2026-12-03 (this /product-owner session): included in this batch ("Coordinator + connectors").
- 2026-12-02: the owner turned off the reverse-engineering connector for their own sessions.

## Validation (must pass before merge)

1. **Static — lanes suite:** `bash loomwright/scripts/test-automate-lanes.sh` passes, with cases asserting the launch flags carry the strict-connector form for phases and lanes, the named-connector set when configured, and the refusal on a malformed setting.
2. **Static — pre-push:** `bash scripts/ci-local.sh --affected` passes.
3. **Running system — one real phase:** one `/automate` item run after the change: its Launch Pad and Supervisor first-call context (per-item report) is lower than the baseline in the 2026-12-03 analysis (78–98k), and the item reaches its normal park.

## Priority: MVP

**Rationale:** smallest change with the widest effect: it lowers the starting load of every call in every phase and agent.

### Assumptions

- `claude --strict-mcp-config` (present in Claude Code 2.1.333's `--help`) skips user, project and local MCP servers; whether it also drops MCP servers bundled with a plugin loaded by `--plugin-dir` must be confirmed. Loomwright itself ships none.
- The same launch flags serve phases and lanes (`_lanes_claude_flags`), so both change together.

### Dependencies

- Depends on: per-item report story (its Validation reads first-call context)
- Blocks: none

### Risks

- A project that relies on a connector inside phases (for example a database connector for a worker) loses it until the owner names it. Mitigation: the named-connector setting, called out in the CHANGELOG fragment.

## Depends on

2026-12-03-104201-per-item-report-shows-model-calls-and-what-they-did.md

## Touches

loomwright/scripts/automate-lanes.d/launch.sh
loomwright/scripts/test-automate-lanes.sh
loomwright/scripts/test-automate-lanes.d
loomwright/skills/automate-loop/lanes.md
loomwright/skills/supervisor-config/SKILL.md

<!-- loomwright:requirement-closeout -->
## Status: done
- **Completed:** 2026-12-03T16:52:55Z
- **Brief:** .supervisor/jobs/done/2026-12-03-phase-lane-sessions-strict-mcp.md
- **PR:** https://github.com/vikashruhilgit/loomwright/pull/1090
