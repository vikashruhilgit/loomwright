<!-- bump: minor -->
lane-status reports run state as JSON, lists coordinator runs, and gives --inbox and --resources a --json form
The Orca status panel needs run state, a run list, the inbox and the resource readings as JSON, and could not get
them without parsing `.supervisor/` files: `lane-status --json` carried no run-level state, `--list` was refused as
an unknown flag, and `--inbox` / `--resources` printed text only. `lane-status --json` now appends `run_status` (the
coordinator run file's `## Status` when `running`, `done` or `paused`, else `null`), `active` (true exactly when
running) and `park_reason` (`## Current`'s `pause_reason` while paused, else `null`) after `lanes`, on the lane-table
document and the no-lane-table one; every earlier key keeps its value and position. `lane-status --list [--json]
[--root <dir>] [--all]` lists every coordinator run file under `<root>/.supervisor/automate/` (an `# Automate Run:`
title and a `- parallel:` line in `## Run Config`) as `{parent_run_id, run_file, status, run_started_at}`, newest
first, running and paused only unless `--all`; `run_started_at` comes from the same helper the status document uses,
`_lanes_run_started_at`, extracted from `_lanes_status_doc`. `--inbox --json` and `--resources --json` read the text
views' own sources (`_lanes_inbox_rows`, extracted from `_lanes_inbox`, and the same lane-key test and peak rule as
`_lanes_resources`). Every text view is byte-identical to before. A new test part `09-status-json.sh` compares each
output with goldens under `scripts/fixtures/lane-status-json/` and runs a `_lanes_bundle` mutant with `run_status`
hard-coded to `running` (the paused and done cases go red). The shapes are documented in the new
`docs/result-schemas/lane-status-json.md`, logged in `schema-versioning.md`, and named in the `automate-loop`
skill's `lanes.md`; running-system evidence is in `docs/evidence/lane-status-json-run-status.md`.
