# lane-status JSON for the Orca panel: run_status, an active-run list, and --json for --inbox and --resources

## Status: done
- **PR:** https://github.com/vikashruhilgit/loomwright/pull/1066

Source: GitHub issue #1002, parts 1–3 (vikashruhilgit/loomwright). Part 4 (`status-line.sh --json`) is its own
requirement, `2026-11-30-184837-status-line-json.md`.

## Problem
The Orca status panel (the read-only loomwright-orca plugin; its parser is `src/loomwright.ts` in that repo)
renders `automate-lanes.sh lane-status --json` without parsing `.supervisor/` files. On main at b0c78a1
(release 18.2.0):
- `lane-status --json` carries no run-level state: the panel cannot tell a running wave from a paused or
  finished one, and derives `active` itself.
- There is no way to find the active parent runs without already naming a run file (`--list` is refused as
  `unknown flag`).
- `--inbox` and `--resources` print text only (`_lanes_inbox`, `_lanes_resources` in
  `automate-lanes.d/status-read.sh`).

**As** the Orca status panel (and anyone scripting over lane-status), **I want** run state, a run list, the
inbox and the resource readings as JSON, **so that** I can render them without reading Loomwright's files.

## Goal
Additive JSON only: every existing text output, and every existing key of `lane-status --json`, is
byte-for-byte unchanged; each new JSON output carries `schema_version: 1`.

## Acceptance criteria
Field names below were confirmed by orca-plugin-dev (Owner decisions); they are the contract.

1. **run_status, active, park_reason.** Given `lane-status [<parent_runfile>] --json`, when the parent run file
   (`<primary>/.supervisor/automate/<parent_run_id>.md`, or the `<parent_runfile>` argument) is readable, then
   the document gains three top-level keys: `run_status` = its `## Status` value (`running` | `done` |
   `paused`), `active` = `true` iff `run_status == "running"`, and `park_reason` = `## Current`'s `pause_reason` when
   `run_status == "paused"`, else `null`. An unreadable or missing run file, or a `## Status` value outside the
   enum, gives `run_status: null`, `active: false`, `park_reason: null` — never guessed. The no-lane-table
   document (`{schema_version: 1, parent_run_id: null, machine, lanes: []}`) gains the same three keys
   (read from `<parent_runfile>` when one was given and is readable, else all null/false).
2. **The run list.** Given `lane-status --list --json [--root <dir>] [--all]`, then stdout is one JSON array
   of `{"parent_run_id", "run_file", "status", "run_started_at"}`, one per coordinator run file (a run file —
   `# Automate Run:` title — whose `## Run Config` carries `- parallel: N`) under
   `<root>/.supervisor/automate/` (`--root` default `$PWD`), with `run_file` an absolute path, `status` its
   `## Status`, `run_started_at` an ISO-8601 UTC string (the same value `lane-status --json` reports as
   `run_started_at`) or `null` when unreadable, sorted newest `run_started_at` first. By default only
   `running` and `paused` runs are listed; `--all` adds `done` runs with `status: "done"`. No runs ⇒ `[]`.
   No `.supervisor/automate/` ⇒ `[]`, exit 0. `--list` without `--json` prints one line per run
   (`<parent_run_id> <status> <run_started_at|-> <run_file>`). `--list` with a `<parent_runfile>` argument
   exits 2 with a usage message.
3. **Inbox JSON.** Given `lane-status [<parent_runfile>] --inbox --json`, then stdout is
   `{"schema_version": 1, "parent_run_id": <id|null>, "questions": [...]}`, one entry per pending question
   in the same order and from the same source as the text view (scope-hold rows included), each
   `{"lane", "tool_use_id", "question", "asked_at"}` plus the additive `header` and `options` (array of label
   strings) the text view already prints. An unreadable question file gives one entry with `question: null`
   (the text view's "question unreadable" row). No lane table ⇒ `questions: []`.
4. **Resources JSON.** Given `lane-status [<parent_runfile>] --resources --json`, then stdout is
   `{"schema_version": 1, "parent_run_id": <id|null>, "latest": {...}|null, "peak": {...}|null}` where
   `latest` = `{"ts", "machine": {k: v}, "lanes": {"L<n>": {k: v}}}` from the last `fleet.log` line and `peak`
   = `{k: v}` (the per-key maximum the text view prints). Values that parse as numbers are JSON numbers, others
   strings. No `fleet.log` ⇒ `latest: null, peak: null`, plus `"reason"` with the text view's reason.
5. **Unchanged text.** Given the existing golden/byte tests of `lane-status` (plain, `--verbose`, `--inbox`,
   `--resources`, `--json`), when this lands, then every one still passes unmodified, except an added key
   assertion for `--json`.
6. **Schema doc.** A new `loomwright/docs/result-schemas/lane-status-json.md` documents every key of
   `lane-status --json` (existing and new), `--list --json`, `--inbox --json` and `--resources --json`, with
   types, null rules and one example each; `RESULT_SCHEMAS.md` links it and `result-schemas/schema-versioning.md`
   logs the additive change. The `automate-lanes.sh` header usage lines and
   `skills/automate-loop/lanes.md`'s lane-status paragraph name the new flags.
7. **Golden fixtures.** Tests compare each new JSON output against committed golden files under
   `loomwright/scripts/fixtures/lane-status-json/` (timestamps and absolute paths normalised), covering:
   running, paused (with `park_reason`), done, and unreadable run file; `--list` with running + paused + done
   runs, with and without `--all`, and the empty case; `--inbox --json` with one readable and one unreadable
   question; `--resources --json` with and without `fleet.log`. Mutation control: hard-coding `run_status`
   to `"running"` fails the paused and done cases.

## Non-goals
- Any change to the text views or to existing JSON keys.
- `--tokens --json`, `--leaks --json` (not asked for).
- Listing sequential (non-coordinator) `/automate` runs in `--list` — those are `status-line.sh --json`'s job.

## Owner decisions
- 2026-11-30, orca-plugin-dev confirmed the field names: `run_status` "running" | "done" | "paused" | null plus
  `active` (bool); ALSO `park_reason` (string, or null when not paused) — the panel shows "parked: <reason>".
  "paused" is the right word.
- `--list --json`: active only (running + paused) by default; each entry also carries `run_started_at` (ISO)
  so the panel can sort newest first; optional `--all` includes done runs with status "done".
- Inbox and resources shapes confirmed as written; keep `schema_version: 1` on every new JSON output and bump
  it only on a breaking change. The panel ignores unknown keys.

## Priority: MVP

### Assumptions
- A "parent run" is a coordinator run file (`- parallel: N` in `## Run Config`), the same file
  `lane-status` resolves today.
- `## Current`'s `pause_reason` is the park reason (`docs/result-schemas/automate-run.md`).

### Dependencies
- none

### Risks
- Byte goldens of the existing views break if the new code touches the renderers; AC 5 guards it.

## Validation (must pass before merge)
1. **Static — goldens:** the new golden-fixture tests and their mutation control pass/fail as AC 7 says, and
   every existing `lane-status` test passes unmodified.
2. **Static — repo gates:** `bash scripts/ci-local.sh --affected` passes (doc currency, citation drift, token
   budgets).
3. **Running system — real run file:** `lane-status --list --json --root <this checkout>` and
   `lane-status <a real coordinator run file> --json | jq '{run_status, active, park_reason}'` output pasted in
   the PR body.

## Depends on
none

## Touches
loomwright/scripts/automate-lanes.sh
loomwright/scripts/automate-lanes.d/status.sh
loomwright/scripts/automate-lanes.d/status-read.sh
loomwright/scripts/test-automate-lanes.sh
loomwright/scripts/test-automate-lanes.d
loomwright/scripts/fixtures/lane-status-json
loomwright/docs/result-schemas/lane-status-json.md
loomwright/docs/RESULT_SCHEMAS.md
loomwright/docs/result-schemas/schema-versioning.md
loomwright/skills/automate-loop/lanes.md
loomwright/docs/command-parts/agent-help/ops.md
loomwright/docs/prompt-token-budgets.json
changelog.d/lane-status-json-run-status.md

<!-- loomwright:requirement-closeout -->
## Status: done
- **Completed:** 2026-11-30T23:57:36Z
- **Brief:** .supervisor/jobs/done/2026-12-01-lane-status-json-run-status-list-inbox.md
- **PR:** https://github.com/vikashruhilgit/loomwright/pull/1066
