# Orca panel status JSON + dead orca-mirror removal — plan doc (index document, not an implementable item)

## Status: done (index document — nothing to implement)

## Why now
Issues #1001 and #1002. The loomwright-orca status panel (read-only, owned by orca-plugin-dev) polls
`automate-lanes.sh lane-status --json` and `status-line.sh --root <dir>`; on 18.2.0 it cannot see run state,
list active runs, or read the inbox, resources or status line as JSON. `orca-mirror.sh` has no caller and uses
an Orca CLI form that does nothing.

## Owner decisions
none recorded

## Order
| Item | Delivers | Depends on | Can run in parallel with |
|---|---|---|---|
| 184835 | orca-mirror.sh removed, leg L guard kept | none | 184836, 184837 |
| 184836 | lane-status run_status/active/park_reason, --list, --inbox/--resources --json | none | 184835, 184837 |
| 184837 | status-line.sh --json | none | 184835, 184836 |

## Run
/automate --backlog .supervisor/requirements/_BACKLOG-2026-11-30-184838-orca-panel-status-json.md --auto-merge
Sequential (184836 and 184837 both add a link to RESULT_SCHEMAS.md and a schema-versioning.md line).

## Considered and not queued
- Wiring orca-mirror.sh to `orca worktree set --workspace-status`: the panel polls, a second state channel
  could disagree with the JSON, and the plugin cannot subscribe to workspace-status (orca-plugin-dev).

## Revisit when
The Orca panel needs a field these outputs do not carry, or Orca adds a subscribable status event.

## Checklist
- [ ] .supervisor/requirements/2026-11-30-184835-remove-dead-orca-mirror-adapter.md
- [ ] .supervisor/requirements/2026-11-30-184836-lane-status-json-run-status-list-inbox-resources.md
- [ ] .supervisor/requirements/2026-11-30-184837-status-line-json.md
