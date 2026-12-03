# Host contract for Studio's action area — plan doc (index document, not an implementable item)

## Status: done (index document — nothing to implement)

## Why now
Loomwright Studio wants an action area with Manual / Ask / Auto modes, built from data Loomwright publishes rather than from parsing its files. The base capability contract exists (host-contract 01–03). Two direct-implementation attempts at the next layer were closed unmerged on 2026-12-03: #1078 (`setup-status.sh --json`) and #1079 (command detail plus a reports/actions/signals registry). Each went through two `/review-pr` runs and ended ESCALATED. Across six review rounds:
- a fixed denylist of trigger words was bypassed in every round;
- the endpoint check took a new case-by-case patch each round.

This set restarts the work requirement-first. The lessons are written into the acceptance criteria:
- pin entry points, not tokens;
- one shared pin rule;
- allowlisted shapes;
- resolver-derived status rows;
- a single anchored endpoint check;
- a mutant test per rule.

## Owner decisions
none recorded

## Order
| Item | Delivers | Depends on | Can run in parallel with |
|---|---|---|---|
| 190508 setup-status | `setup-status.sh --json`: a row per /setup module, never a guessed done | none | none (shares generated `capabilities.json` with 190509) |
| 190509 command detail | effect / needs / exclusive / subcommands / flags in `commands[]` | none | none (shares `capabilities.json` with 190508) |
| 190512 host limits | one entry-point pin rule; `host_limit` / `host_limits` per command | 190509 | none |
| 190510 host-surfaces registry | `reports[]`, `actions[]`, `signals[]`, allowlisted shapes, host obligations | 190512 | none |
| 190511 setup-status report | setup-status in `reports[]` plus the base-branch signal | 190508, 190510 | none |

## Run
/automate --backlog .supervisor/requirements/_BACKLOG-2026-12-03-190513-host-contract-action-area.md

Mode: safe (no `--auto-merge`); `main` requires an approving review. No `--parallel`, so N is 1.

Why N is 1: every item regenerates the generated `loomwright/capabilities.json`, either through its `result_schemas` list or through the commands and registry it publishes, so no two items can share a wave without colliding on that file. `plan-waves --explain` gives five waves:
- wave 1: 190508
- wave 2: 190509
- wave 3: 190512
- wave 4: 190510
- wave 5: 190511

Serialisations:
- 190509 waits on 190508 because both regenerate `loomwright/capabilities.json`.
- 190512 → 190510 → 190511 follow real dependencies: the shared pin rule in `build-capabilities.sh`, and the registry.

Hotspot: `loomwright/capabilities.json` is generated, never hand-edited. Each item regenerates it after rebasing on the previous merge.

Companions rule (proposed, for the owner to add, not written): `{"when": "loomwright/commands/*.md", "add": ["loomwright/capabilities.json"]}`, so a command-frontmatter change always declares the generated contract.

Run rules:
- Each item ships its own `changelog.d/<name>.md` fragment.
- Each new rule gets a mutant test that fails on the pre-change code.
- No new follow-up items unless the owner approves them.

## Considered and not queued
- `contract_schema_version` 2: every field is additive, so it stays 1.
- Keeping `/janitor` host-startable behind its two in-session confirmations: owner-only is consistent with the registry's owner-only force-unlock action.
- Reusing PR #1078 and PR #1079 as-is: each ended with an issue open, and the right fix for both is a design change (an anchored endpoint check; entry-point pins), not another patch. Their branches stay as prior art.
- Checking that a report only reads, or that an action's `effect` is true, against the script: the generator cannot prove either. Both are stated as honest limits.

## Revisit when
- Studio's action area needs a surface this set does not publish.
- A new script or command reaches a pinned entry point: the merge gate, the run lock, protected-file restore or guard disarm.

## Checklist
- [ ] .supervisor/requirements/2026-12-03-190508-one-machine-readable-setup-status.md
- [ ] .supervisor/requirements/2026-12-03-190509-command-detail-in-commands.md
- [ ] .supervisor/requirements/2026-12-03-190512-host-limits-from-one-entry-point-pin-rule.md
- [ ] .supervisor/requirements/2026-12-03-190510-host-surfaces-registry-reports-actions-signals.md
- [ ] .supervisor/requirements/2026-12-03-190511-setup-status-report-and-base-branch-signal.md
