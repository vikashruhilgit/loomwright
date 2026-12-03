# Supervisor Job: Phase and lane sessions start without unused connectors

## Environment
- **Project:** ~/Documents/work/AI/ai-agent-manager-lanes/automate-2026-12-03-052437/L3
- **CLAUDE.md:** ✓ Found (fresh)
- **Git:** clean (0 files), branch: main
- **GitHub CLI:** ✓ Authenticated
- **Blockers:** 0 | **Warnings:** 1 (source requirement is gitignored under `.supervisor/`, so its provenance is unverified)
- **Source requirement:** .supervisor/requirements/2026-12-03-104203-phase-and-lane-sessions-start-without-unused-connectors.md
- **Base commit:** 56a2b6aa7f4ed67581e7ed6571c479d4ded0d104

## Feasibility

| # | Check | Verdict | Detail |
|---|-------|---------|--------|
| 1 | Tech Stack Compatibility | GO | bash 3.2 + jq launcher code, the same stack as the rest of `automate-lanes.d/` |
| 2 | Dependency Availability | CAUTION | Relies on the CLI's `--strict-mcp-config` / `--mcp-config` (both in `claude --help` of Claude Code 2.1.333). Whether `--strict-mcp-config` also drops claude.ai connectors and MCP servers bundled with an installed plugin is not documented in `--help`; it must be observed in a real session |
| 3 | Architecture Fit | GO | `_lanes_claude_flags` is already THE one flag list for lanes and phase sessions (its own header comment), so one change covers both |
| 4 | Scope vs Supervisor Capability | GO | 4 modify + 3 create, well under the single-worker bound |
| 5 | Hard Blockers | CAUTION | The missing-connector log line and the named refusal need `loomwright/scripts/automate-lanes.d/phase.sh` (its call site of the flag builder), which is outside the requirement's Touches — recorded under `## Scope widening` for the coordinator's re-gate |

**Overall Verdict:** CAUTION

## Task
**Goal:** Every headless session `/automate` starts — a phase session (Launch Pad, Supervisor, drain) and a parallel lane — starts with `--strict-mcp-config`, loading only the connectors a project names in `.supervisor/config.json` `.phase_mcp_servers`, and none when it names none.

**Problem Statement:**
The owner running `/automate` needs phase and lane sessions to start without the owner's personal connectors because every model call in those sessions (and in every agent they spawn) re-sends those connectors' tool names and instructions, and nothing in Loomwright's phases calls them.
Currently, `_lanes_claude_flags` (in `loomwright/scripts/automate-lanes.d/launch.sh`) builds the flag list with no connector restriction, so a phase session loads every user, project, local and claude.ai connector — observed 502 on-demand tool names (~11k tokens) plus ~4k tokens of connector instructions, re-sent by ~550 calls per item. This causes phase sessions to start at 78–98k context.
Success looks like: the built flag list carries `--strict-mcp-config`; with no setting no connector loads; with the setting exactly the named project connectors load; a malformed setting refuses the launch with a named reason before any process starts.

**Design (settled here, so the worker does not re-decide it):**
- **Setting:** `.supervisor/config.json` key `phase_mcp_servers` in the session's checkout (`_lanes_claude_flags`'s `<checkout>` argument — the lane clone for a lane, which `lane-create` already gives a copy of the primary's `config.json`; the run's checkout for a phase). Value: a JSON array of connector names, each a non-empty string matching `^[A-Za-z0-9_.-]+$`. Key absent, or `[]` ⇒ empty set. Read with `has("phase_mcp_servers")`, never `// empty` (project memory: `// empty` collapses values).
- **Resolution:** each name is looked up in the checkout's project MCP file `.mcp.json` under `.mcpServers.<name>`; the found definitions are passed as one inline JSON object `{"mcpServers":{…}}` to `--mcp-config`, beside `--strict-mcp-config`. Only project-scope servers are nameable (the owner's user/local/claude.ai connectors are exactly what is being excluded); widening that is a later item.
- **Empty set:** `--strict-mcp-config` with no `--mcp-config` (the CLI then loads no MCP server).
- **Missing name:** the session still starts without it; the launcher writes the line `launch: mcp_connector_missing <name> (not in .mcp.json)` into that session's stream log (lane: its lane log; phase: the phase dir's `stream.log`) before the spawn and echoes it on its own output.
- **Malformed:** `config.json` present but not readable JSON, `phase_mcp_servers` present but not an array of valid names, or names requested while `.mcp.json` exists but is not readable JSON ⇒ the launch refuses, exit 1, no process: `lane-launch: refused — <lane> — mcp_setting_malformed: <detail>` / `phase-launch: refused — <phase> — mcp_setting_malformed: <detail>`. (An absent `.mcp.json` with names requested is not malformed: every name is then missing.) Never a fallback to loading every connector.

## Acceptance Criteria
- [ ] AC1 — Given a fresh phase (`phase-launch`) or a lane (`lane-launch`) launched by `/automate` with no `phase_mcp_servers` setting, when the session starts, then its `claude` argv carries `--strict-mcp-config` and no `--mcp-config`, so it loads no MCP connector from the owner's user, project or local configuration.
- [ ] AC2 — Given `.supervisor/config.json` `{"phase_mcp_servers": ["db"]}` and a checkout `.mcp.json` defining `db` and `other`, when a phase or a lane starts, then its argv carries `--strict-mcp-config` and `--mcp-config` whose JSON holds exactly the `db` definition (`.mcpServers | keys == ["db"]`) and no other.
- [ ] AC3 — Given the flags the changed launcher builds, when one real headless `claude -p` session is started with them and once with the pre-change flag list on the same checkout, then a committed evidence file `docs/evidence/phase-sessions-strict-mcp.md` contains, for both runs, the `system/init` line's `mcp_servers` list and tool count and the first call's input-token total (input + cache-creation + cache-read from the FIRST assistant message's `message.usage`, with a one-turn prompt that uses no tool, e.g. `reply ok`), showing the changed run lower, and the PR body links to it. It also records whether claude.ai connectors and plugin-bundled MCP servers were dropped. It carries NO `Verdict: PASS for … Validation 3` line unless a full `/automate` item was actually run after the change (the requirement's Validation 3 is the owner's post-install run otherwise, and the file says so).
- [ ] AC4 — Given the setting is absent, or `[]`, when a phase starts, then no `--mcp-config` is passed and the phase launches and runs to its normal result (the stub session's result line reached, `phase-wait` ⇒ done).
- [ ] AC5 — Given the setting names `ghost`, absent from `.mcp.json`, when a phase or lane starts, then the process still starts (one `claude` call) and the session's stream log and the launch output both carry `launch: mcp_connector_missing ghost (not in .mcp.json)`.
- [ ] AC6 — Given a malformed setting (`"phase_mcp_servers": "db"`, `[1]`, `["bad name"]`, or a `config.json` that is not JSON), when `phase-launch` or `lane-launch` runs, then it prints `… refused — … — mcp_setting_malformed: <detail>`, exits 1, and starts no process (the `claude` call count is unchanged) — never a launch that loads every connector.
- [ ] AC7 — `bash loomwright/scripts/test-automate-lanes.sh` passes, with new legs in `loomwright/scripts/test-automate-lanes.d/10-mcp-connectors.sh` asserting AC1, AC2, AC4, AC5 and AC6 for both a phase and a lane, each pin with its mutation control (§"Pin mutations"); and `bash scripts/ci-local.sh --affected` passes.
- [ ] AC8 — `loomwright/skills/automate-loop/lanes.md` documents the `phase_mcp_servers` setting (where it lives, `.mcp.json` resolution, empty default, the missing-name line, the refusal), and a `changelog.d/phase-sessions-strict-mcp.md` fragment calls out that a project relying on a connector inside phases must now name it.

## Scope widening
- docs/evidence/phase-sessions-strict-mcp.md
- loomwright/docs/ARCHITECTURE_CONTRACTS.md
- loomwright/docs/prompt-token-budgets.json
- loomwright/scripts/automate-lanes.d/phase.sh
- accepted: AUT-OVERLAP 2026-12-03

## House Rules
> Advisory house rules — subordinate to CLAUDE.md (on conflict, CLAUDE.md wins)
- A count or version claim lives in exactly ONE authoritative machine-readable place (plugin.json, hooks.json, or the agents/commands/skills directories themselves). Every other surface either derives it at read time or omits the number entirely — prose says 'see hooks.json', never restating a literal count (a literal here would itself become a live claim needing maintenance, which is the trap this rule names). A sync-checking CI gate is the LAST resort, kept only where a consumer genuinely needs a second static copy.
  - id: process-a-count-or-version-claim-lives-in-exactly-one-authoritative-machine-readable-place-plugin-json-hooks-json-or-the-agents-commands-skills-directories-themselves-every-other-surface-either-derives-it-at-read-time-or-omits-the-number-entirely-prose-says-see-hooks-json-never-restating-a-literal-count-a-literal-here-would-itself-become-a-live-claim-needing-maintenance-which-is-the-trap-this-rule-names-a-sync-checking-ci-gate-is-the-last-resort-kept-only-where-a-consumer-genuinely-needs-a-second-static-copy
  - enforcement: advisory
  - category: process
  - check (data only, NOT executed by this reader): (none)
- When one surface restates a list, table or enumeration owned by another, the restating copy is updated in the SAME change as its authority, or it is replaced by a pointer to that authority — a second copy that drifts silently is the defect, not the drift.
  - id: process-when-one-surface-restates-a-list-table-or-enumeration-owned-by-another-the-restating-copy-is-updated-in-the-same-change-as-its-authority-or-it-is-replaced-by-a-pointer-to-that-authority-a-second-copy-that-drifts-silently-is-the-defect-not-the-drift
  - enforcement: advisory
  - category: process
  - check (data only, NOT executed by this reader): (none)

## Executable Acceptance
- corpus-task: doc-currency-green
- corpus-task: version-consistent

## File Impact Map

| Group | Files to Modify (lines at base) | Files to Create | Confidence |
|-------|----------------|-----------------|------------|
| launcher | `loomwright/scripts/automate-lanes.d/launch.sh` (397 — `_lanes_claude_flags` is the single flag builder for lanes and phases; the connector resolution goes beside it as one helper, keeping the file under 500) · `loomwright/scripts/automate-lanes.d/phase.sh` (299 — its one `_lanes_claude_flags "$PH_CO"` call site: pass the phase log, print the named refusal) | — | HIGH |
| tests | `loomwright/scripts/test-automate-lanes.sh` (304 — one `tal_part 10-mcp-connectors` line after `tal_part 09-status-json`) | `loomwright/scripts/test-automate-lanes.d/10-mcp-connectors.sh` (new part: `06-phase-sessions.sh` is 540 lines, past the 500 threshold, so the new legs get their own part) | HIGH |
| docs | `loomwright/skills/automate-loop/lanes.md` (114) | `changelog.d/phase-sessions-strict-mcp.md` · `docs/evidence/phase-sessions-strict-mcp.md` | HIGH |

> **Validator-owned surfaces:** `lanes.md` is scanned by `scripts/check-doc-currency.sh` and counted by `scripts/check-token-budget.sh` under `.skills["automate-loop"]` in `loomwright/docs/prompt-token-budgets.json` (budget 65098, measured 59180 — a short paragraph fits; raise the budget + its `ARCHITECTURE_CONTRACTS.md` §"Prompt Token Budgets" mirror row in the same change only if the gate says so).

**Module layout:** new responsibility "resolve the connector set into flags" — home: `launch.sh` beside `_lanes_claude_flags` (397 lines, below 500; it is the single authority for the headless flag list, and phase.sh only calls it). New test legs — home: CREATE `test-automate-lanes.d/10-mcp-connectors.sh`. No helper is copied by 2+ siblings.

## Touched-file invariants

> Grounded at base `56a2b6aa7f4ed67581e7ed6571c479d4ded0d104`. Every worker re-checks the entries for the files in its lanes before hand-back.

- **`loomwright/scripts/automate-lanes.d/launch.sh`** — keep: the fail-closed builder contract `fail CLOSED: LN_FLAGS emptied, the status token on stderr, return 1 — a session is never started` (a malformed setting joins the base-branch refusal on this same path: `LN_FLAGS=()` and return 1 before any spawn); keep the one-list rule `One list for a lane (_lanes_spawn) and a phase session` — the connector flags are added INSIDE `_lanes_claude_flags`, never at one caller only; keep `--permission-prompt-tool stdio --permission-mode acceptEdits`, `--allowedTools "$LANE_ALLOWED_TOOLS"`, `--disallowedTools "$disallow"` unchanged (requirement non-goal: no change to permission flags, allowed tools or the question relay); `--mcp-config` is variadic (`--mcp-config <configs...>` in `claude --help`), so it is followed by another `--flag` in the list, never placed last; macOS bash 3.2: never expand an empty array under `set -u` (project memory) — the script runs `set -uo pipefail`; no `| grep -q` under pipefail (`loomwright/scripts/test-no-pipefail-grep-q.sh` scans for it); `_lanes_spawn`'s refusal line `lane-launch: refused — $LN_LANE — base branch unresolved` must name the actual reason once the builder can fail for two reasons. Pinned by: `test-automate-lanes.d/01-create-to-wait.sh` (`[--plugin-dir] [`, `[--append-system-prompt] [You are running as a HEADLESS lane`) and `06-phase-sessions.sh` (`phase flag $f (the lane's own list)`).
- **`loomwright/scripts/automate-lanes.d/phase.sh`** — keep: `nothing is written into the checkout's settings files` (the connector set travels as an inline `--mcp-config` JSON string — no `.mcp.json` or settings file is written into the checkout); keep `_lanes_claude_flags "$PH_CO"` as the only flag source, followed by `--settings "$settings"` (the relay hook); the missing-connector note goes into `$PH_LOG` before the offset is recorded (`printf '%s\n' "$off" > "$PH_DIR/offset"` reads the size after it), and stays a non-`{` line so `_lanes_scan_init`'s `grep '^{'` and the wrapper's `"type": *"result"` count ignore it. Pinned by: `06-phase-sessions.sh` (`AN6b --settings carries the relay hook`, `AN6d nothing written into the checkout's settings files`).
- **`loomwright/scripts/test-automate-lanes.sh`** — keep: parts are sourced `by name — never a glob` with `tal_part <name> && . "$HERE/test-automate-lanes.d/<name>.sh"`; the new part's first line refuses to run unless `tal_pgrep` is defined and `$T` is an existing dir (the same guard the other parts open with); the `claude` PATH stub logs argv as `ARGS [..] [..]` — the new legs read `--mcp-config`'s value from that line (or extend the stub, never the real CLI).

## Closed enumerations touched

> Sibling grep at base `56a2b6aa7f4ed67581e7ed6571c479d4ded0d104`: `grep -rnF 'base branch unresolved' --exclude=CHANGELOG.md .` → 2 hits in 2 files (plus the reviewer's `phase-launch: refused` grep: emitters in `phase.sh` and the AN18b pin only).

- **`mcp_setting_malformed`** (sibling: `base branch unresolved`, a launch-refusal reason) — must be named in:
  - `loomwright/scripts/automate-lanes.d/launch.sh` — the `_lanes_spawn` refusal echo (an emitter, free text) — no change: not a closed list; the new reason is emitted, not enumerated.
  - `loomwright/scripts/wait-for-checks.sh` — an unrelated log line — no change: not a closed list.
- **`mcp_connector_missing`** (a log-note token, no sibling) — no closed list of stream-log note tokens exists (`_lanes_scan_init` and the wrapper's result count read only `{`-lines) — no change.

## Pin mutations

| Pin | Mutation (one line, applied to the code the pin protects) |
|-----|-------------------------------------------------------------|
| `loomwright/scripts/test-automate-lanes.d/10-mcp-connectors.sh` — lane and phase argv carry `[--strict-mcp-config]` (AC1) | delete `--strict-mcp-config` in `loomwright/scripts/automate-lanes.d/launch.sh` (the literal appears on exactly one code line; comments say "strict-connector flag") |
| `loomwright/scripts/test-automate-lanes.d/10-mcp-connectors.sh` — named set passed as `--mcp-config` with keys `["db"]` (AC2) | delete `--mcp-config` in `loomwright/scripts/automate-lanes.d/launch.sh` (one code line) |
| `loomwright/scripts/test-automate-lanes.d/10-mcp-connectors.sh` — absent / `[]` setting ⇒ argv has no `[--mcp-config]` (AC4) | make the empty-set branch in `loomwright/scripts/automate-lanes.d/launch.sh` also append `--mcp-config '{"mcpServers":{}}'` (reviewer-applied) |
| `loomwright/scripts/test-automate-lanes.d/10-mcp-connectors.sh` — the argv token after `--mcp-config`'s value is a `--flag` (AC2, variadic guard) | move the connector flags to the end of `LN_FLAGS` in `loomwright/scripts/automate-lanes.d/launch.sh` (reviewer-applied) |
| `loomwright/scripts/test-automate-lanes.d/10-mcp-connectors.sh` — missing name logged, process still starts (AC5) | delete `mcp_connector_missing` in `loomwright/scripts/automate-lanes.d/launch.sh` (the one line emitting the note) |
| `loomwright/scripts/test-automate-lanes.d/10-mcp-connectors.sh` — malformed setting refused, no process (AC6) | delete `mcp_setting_malformed` in `loomwright/scripts/automate-lanes.d/launch.sh` (the one line that sets the refusal) |

## Subtask Structure

| # | Title | Acceptance Criteria Subset | Est. Files (modify/create) | Skills | Status |
|---|-------|---------------------------|---------------------------|--------|--------|
| 1 | Strict connector set for phase and lane sessions | all | 4 modify, 3 create | `skills/unit-testing/SKILL.md` | LAUNCHABLE |

### Subtask Contracts

```yaml
# Subtask 1
provides:
  - {kind: "symbol", path: "loomwright/scripts/automate-lanes.d/launch.sh", name: "--strict-mcp-config"}
  - {kind: "symbol", path: "loomwright/scripts/automate-lanes.d/launch.sh", name: "phase_mcp_servers"}
  - {kind: "symbol", path: "loomwright/scripts/automate-lanes.d/launch.sh", name: "mcp_setting_malformed"}
  - {kind: "symbol", path: "loomwright/scripts/automate-lanes.d/launch.sh", name: "mcp_connector_missing"}
  - {kind: "file", path: "loomwright/scripts/test-automate-lanes.d/10-mcp-connectors.sh"}
  - {kind: "symbol", path: "loomwright/scripts/test-automate-lanes.sh", name: "tal_part 10-mcp-connectors"}
  - {kind: "symbol", path: "loomwright/skills/automate-loop/lanes.md", name: "phase_mcp_servers"}
  - {kind: "file", path: "changelog.d/phase-sessions-strict-mcp.md"}
  - {kind: "file", path: "docs/evidence/phase-sessions-strict-mcp.md"}
requires: []
lanes:
  - "loomwright/scripts/automate-lanes.d/launch.sh"
  - "loomwright/scripts/automate-lanes.d/phase.sh"
  - "loomwright/scripts/test-automate-lanes.sh"
  - "loomwright/scripts/test-automate-lanes.d/10-mcp-connectors.sh"
  - "loomwright/skills/automate-loop/lanes.md"
  - "changelog.d/phase-sessions-strict-mcp.md"
  - "docs/evidence/phase-sessions-strict-mcp.md"
  - "loomwright/docs/prompt-token-budgets.json"
  - "loomwright/docs/ARCHITECTURE_CONTRACTS.md"
external_requires:
  - "Claude Code CLI >= 2.1.333 (--strict-mcp-config, --mcp-config)"
```

## Parallelism Analysis

single-agent (no fan-out)

### Batch Plan
- **Recommended workers:** 1

## Skill References

| Subtask | Skills |
|---------|--------|
| 1 | `skills/unit-testing/SKILL.md` |

## Risk Assessment

| Risk | Impact | Mitigation |
|------|--------|------------|
| Feasibility (Phase 2.5): `--strict-mcp-config` may not drop claude.ai connectors or plugin-bundled MCP servers (undocumented in `--help`) | MEDIUM | AC3's real-session probe records the `system/init` `mcp_servers` list with and without the flag; if claude.ai connectors survive, the evidence file says so and names the remaining lever (e.g. a CLI setting/env var) as a follow-up — never claim the drop without the init line |
| Feasibility (Phase 2.5): `phase.sh` is outside the requirement's Touches | MEDIUM | Recorded in `## Scope widening` (`pending-coordinator`); the change there is one call site plus the refusal/log lines |
| A project relying on a connector inside phases (e.g. a database connector for a worker) loses it until named | MEDIUM | `phase_mcp_servers` + the changelog fragment and `lanes.md` call it out; a missing name is logged, not silent |
| `--mcp-config` is variadic and could swallow a following argument | MEDIUM | It is always followed by another `--flag` in the list; AC2's leg asserts the next argv token is a flag |
| bash 3.2 empty-array expansion under `set -u` aborts the launcher | MEDIUM | Build the connector flags with a guarded append (`[ -n … ] && LN_FLAGS+=(…)`), never `"${empty[@]}"`; the AC1 (empty set) leg runs on the macOS bash |
| `.mcp.json` server definitions (possibly with `env` values) appear in the session's argv | LOW | Only project-scope `.mcp.json` entries (committed, normally `${VAR}` references) are passed, and only those the owner named |
| A CLI without `--strict-mcp-config` rejects every lane and phase spawn at startup (a session dying for no stated reason) | LOW | `external_requires` pins CLI >= 2.1.333; the evidence file records the CLI version probed. Extending `_lanes_regime_ok`'s `--help` probe is out of scope (the stub's `--help` would need it too) — a follow-up if an older CLI is ever seen |
| `lanes.md` growth trips the `automate-loop` token budget | LOW | Keep the paragraph short; raise budget + mirror row in the same change only if `check-token-budget.sh` fails |

## Configuration
- **Workers:** 1
- **Mode:** single-agent
- **Estimated batches:** 1
- **Base Branch:** main

## Handoff
```
/supervisor job: .supervisor/jobs/pending/2026-12-03-phase-lane-sessions-strict-mcp.md
```


## Outcome
- **Status:** completed
- **Completed:** 2026-12-03T15:12:00Z
- **PR:** https://github.com/vikashruhilgit/loomwright/pull/1090
- **Branch:** feature/phase-lane-sessions-strict-mcp
- **Files changed:** 8
- **Heal loop ran:** true
- **Heal decision:** PASS
- **Heal iterations:** 2
- **Red team advisory:** disabled
- **Until-mergeable dispatched:** false
- **Test guard:** armed
- **Summary:** Phase and lane sessions now start with --strict-mcp-config plus the .mcp.json servers named in .supervisor/config.json phase_mcp_servers (none by default). A missing name is noted in the stream log and the launch output, and a malformed setting refuses the launch by name. Real-session evidence: first call 69,975 -> 60,496 input tokens, 212 -> 35 tools. Phase 4.5 took 3 review rounds. Round 1 fixed a trailing-newline name-regex hole and added refusal legs. Round 2 fixed lane-scope-decide's relaunch summary, which the new note had displaced. Round 3 PASS, with 4 LOW findings dismissed as follow-ups. Lanes suite 1531/0; ground truth 2/2.

## Not verified
- **Permission relay (--permission-prompt-tool stdio) and the AskUserQuestion relay hook under --strict-mcp-config** — the real one-turn sessions used no tool, so neither relay fired (subtask 1)
- **Requirement Validation 3: a full /automate item after the change** — needs the owner's post-install run; the evidence file says so and has no Validation 3 result line (subtask 1)
- **Suites test-automate-lanes-modules/-standalone, test-wave-build, test-lanes-addon** — not run by ci-local --affected (subtask 1); the Supervisor ran them at the Phase 3 gate: 62/0, 76/0, 96/0, 12/0
