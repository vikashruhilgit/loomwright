## No-arg flow — status dashboard

Run ONE command and derive every cell from its output (never guess; never re-derive a module's state by hand):

```bash
bash "${CLAUDE_PLUGIN_ROOT}/scripts/setup-status.sh" --json --network
```

`setup-status.sh` is the source of every module's rules: which read-only check it runs, when a row is `done` / `missing` / `partial` / `unknown`, the OTLP-endpoint and local-stack checks behind `observability`, the per-seat resolution behind `providers`. Its output contract is `docs/RESULT_SCHEMAS.md` §SETUP_STATUS_JSON. This file does not restate those rules — a cell that disagrees with the script is a bug in the cell. `--network` lets the base-branch, memory and automate checks use `gh` and git's remote transports; its only possible write is the base-branch resolver recording `refs/remotes/origin/HEAD` (offline, those rows read `unknown` with a `--network` fix).

- **Status cell:** for each row of `modules`, `<detail>` when `state` is `done`, else `<state> — <detail>`. Print `detail` as given: the script has already scrubbed every credential value, and the dashboard never prints one from anywhere else (no webhook URL, `DB_*` value, header value or telemetry destination).
- **Error object** (an `error` key, no `modules`): print its message once and make every cell `unknown (setup-status.sh: <message>)` — never a configured / not-configured claim.
- **observability:** a `done` local-stack row is liveness only (the collector's healthcheck proves the process is up, not that it is ingesting; only the `init` smoke test, Pattern 6, proves that), so never upgrade it to "ingesting"; a booting row is not a failure — say so, so a just-launched `init` in another pane does not read as broken.

Print the dashboard:

```
## /setup — module status

| Module        | Status                                  | Configure with        |
|---------------|-----------------------------------------|-----------------------|
| observability | <derived>                               | /setup observability  |
| telemetry     | <derived>                               | /setup telemetry      |
| notifications | active (built-in hooks)                 | /setup notifications  |
| webhook       | <derived>                               | /setup webhook        |
| beads         | <derived>                               | /setup beads          |
| mysql-mcp     | <derived, incl. pinned version>         | /setup mysql-mcp      |
| memory        | <derived>                               | /setup memory         |
| rules         | <derived>                               | /setup rules          |
| statusline    | <derived>                               | /setup statusline     |
| base-branch   | <derived>                               | /setup base-branch    |
| providers     | <derived>                               | /setup providers      |
| automate      | <derived>                               | /setup automate       |
```

Then use `AskUserQuestion`. **`AskUserQuestion` accepts at most 4 options**, so do NOT emit one option per unconfigured module (the registry holds more modules than the 4-option limit → an invalid call). The set below is FIXED at four and must NOT be grown when a module is added — a new module folds into an existing bucket or gets its own nested question, exactly as `memory`, `rules`, `statusline`, `base-branch` and `automate` do here:
- `question`: "Which would you like to configure now?"
- `header`: "Configure"
- `multiSelect`: true
- `options` (exactly these, in order; append each module's current status to its description):
  1. **Claude Code surfaces (observability · status line)** — the modules that write under your Claude Code config directory; selecting it asks ONE nested question (below) to pick which.
  2. **Repo stores & settings (memory in version control · portable rule seeds · base branch)** — the per-repo apply flows; selecting it asks ONE nested question (below) to pick which.
  3. **Other integrations (telemetry · webhook · Beads · MySQL MCP · providers · automate)** — print status + setup guidance / delegation for these (telemetry delegates to `/telemetry`; webhook offers a guided write of the user-scope URL, see its own module below; Beads · MySQL MCP are guidance-only; providers prints its status and points at `/setup providers apply` — the consent ask for a provider grant NEVER runs from this bundle; automate prints its status and points at `/setup automate` — its walk-through, and the `merge: auto` consent in it, NEVER run from this bundle; `notifications` is always-on and needs no action).
  4. **Nothing — just checking** — stop with the summary line.

**How to render the status on a BUNDLED option** (options 1, 2 and 3 each fold several modules behind one label, so "the module's status" is ambiguous): append the per-module statuses joined by ` · `, each prefixed with its module name — `observability: <status> · statusline: <status>` for option 1, `memory: <status> · rules: <status> · base-branch: <status>` for option 2, and `telemetry: <status> · webhook: <status> · beads: <status> · mysql-mcp: <status> · providers: <status> · automate: <status>` for option 3. Never collapse them into one aggregate word, and never pick one module's status to stand for the bundle. Option 4 is no-module and takes none. Truncate from the right if the description exceeds the option-description limit — drop whole `name: status` pairs, never a status string mid-word.

**Nested question — only when option 1 was selected** (also ≤4 options; never inline these into the set above):
- `question`: "Which Claude Code surface?"
- `header`: "Surfaces"
- `multiSelect`: true
- `options` (exactly these, in order; append each module's current status to its description):
  1. **observability** — full local-Langfuse / existing-endpoint / console init flow.
  2. **statusline** — wire the one-line run report (phase · branch · N/M subtasks · age of the last event) into the user-scope settings file. Backup-first and parse-gated. **If a status line you did not install is already configured it is PRESERVED and merely reported** — replacing it is a separate, explicit choice, and the previous value is recorded so `remove` restores it.
  3. **None — go back** — skip both and continue with the remaining selections.

**Nested question — only when option 2 was selected** (also ≤4 options; never inline these into the set above):
- `question`: "Which repo store or setting?"
- `header`: "Repo"
- `multiSelect`: true
- `options` (exactly these, in order; append each module's current status to its description):
  1. **memory** — put `.claude/agent-memory/` + `.supervisor/memory/` + the judgement trail (`.supervisor/requirements/`, `.supervisor/jobs/done/` + `failed/`, `.supervisor/automate/*.md` — v15.84.0) + the findings ledger `.supervisor/postmortem/results.jsonl` under version control IN PLACE (gitignore negation + repo allowlist). The ledger is GATED: it is un-ignored only while every record's `.repo` is inside the repo allowlist. Consent-bearing — the memory module's own Offer step states what becomes version-controlled before anything is written.
  2. **rules** — seed `.agent/rules/` with a small set of PORTABLE conventions (true of any repo) so a cold-start repo is not empty. They are labelled SEEDED, not learned: every one carries `provenance.source=setup:rules-seed`. Advisory only, no gate.
  3. **base-branch** — view or pin the base (integration) branch every stage branches from, targets and diffs against, in `.supervisor/config.json` (`.base_branch`). Backup-first; nothing is written without a choice.
  4. **None — go back** — skip all three and continue with the remaining selections.

Run the corresponding module flow (below) for each selection, in the order listed. For option 3, run the `telemetry` delegation block plus the `webhook`, `beads`, and `mysql-mcp` status/guidance blocks in turn, then print the `providers` status cell with the pointer `Configure with /setup providers apply` and the `automate` status cell with the pointer `Configure with /setup automate` (status + pointer only: do NOT run either module's apply flow or its consent ask from here). If "Nothing", stop with the summary line.

**Every module stays reachable as a direct jump regardless of this set** — `/setup memory` and `/setup rules` (and every other module name) go straight to that module's flow without touching the dashboard question. The ≤4-option set is a convenience for the no-arg dashboard, never the only route to a module.

