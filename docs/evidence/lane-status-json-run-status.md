# Evidence — lane-status JSON run state and run list on a real checkout (Validation 3)

Real output of `loomwright/scripts/automate-lanes.sh lane-status` run on this branch's own checkout on
2026-12-01, after commit `8cae84a` (the commit that adds `--list`, the run-level `--json` keys and the
`--inbox` / `--resources` JSON forms). The checkout's `.supervisor/automate/` holds the real coordinator run
files of earlier `/automate --parallel` runs (gitignored local state, not fixtures). Shell: GNU bash 5.3,
jq 1.7.1, macOS. Nothing below is hand-written except the prose and the headings. The only edit to the output
is path redaction: the home directory reads `~`.

Every command was run from the checkout root, and every one exited 0.

## `--list --json` — active runs only

```text
$ bash loomwright/scripts/automate-lanes.sh lane-status --list --json --root "$(pwd -P)"
[]
```

Every coordinator run in this checkout has finished (`## Status: done`), so the default filter (running or
paused) lists none. This is the expected result, not an empty read: the `--all` call below reads the same
directory and lists all of them.

## `--list --all --json` — every coordinator run

```text
$ bash loomwright/scripts/automate-lanes.sh lane-status --list --all --json --root "$(pwd -P)" | jq .
[
  {
    "parent_run_id": "automate-2026-11-06-131342",
    "run_file": "~/orca/workspaces/ai-agent-manager/orca-status-json/.supervisor/automate/automate-2026-11-06-131342.md",
    "status": "done",
    "run_started_at": "2026-11-06T07:43:42Z"
  },
  {
    "parent_run_id": "automate-2026-11-03-125828",
    "run_file": "~/orca/workspaces/ai-agent-manager/orca-status-json/.supervisor/automate/automate-2026-11-03-125828.md",
    "status": "done",
    "run_started_at": "2026-11-03T07:28:35Z"
  },
  {
    "parent_run_id": "automate-2026-11-02-173506",
    "run_file": "~/orca/workspaces/ai-agent-manager/orca-status-json/.supervisor/automate/automate-2026-11-02-173506.md",
    "status": "done",
    "run_started_at": "2026-11-02T12:05:13Z"
  },
  {
    "parent_run_id": "automate-2026-11-02-071559",
    "run_file": "~/orca/workspaces/ai-agent-manager/orca-status-json/.supervisor/automate/automate-2026-11-02-071559.md",
    "status": "done",
    "run_started_at": "2026-11-02T01:45:59Z"
  },
  {
    "parent_run_id": "automate-2026-11-01-195532",
    "run_file": "~/orca/workspaces/ai-agent-manager/orca-status-json/.supervisor/automate/automate-2026-11-01-195532.md",
    "status": "done",
    "run_started_at": "2026-11-01T14:25:32Z"
  },
  {
    "parent_run_id": "automate-2026-10-27-125907",
    "run_file": "~/orca/workspaces/ai-agent-manager/orca-status-json/.supervisor/automate/automate-2026-10-27-125907.md",
    "status": "done",
    "run_started_at": "2026-10-27T07:29:07Z"
  },
  {
    "parent_run_id": "automate-2026-10-22-123646",
    "run_file": "~/orca/workspaces/ai-agent-manager/orca-status-json/.supervisor/automate/automate-2026-10-22-123646.md",
    "status": "done",
    "run_started_at": "2026-10-22T07:06:46Z"
  },
  {
    "parent_run_id": "automate-2026-10-15-163325",
    "run_file": "~/orca/workspaces/ai-agent-manager/orca-status-json/.supervisor/automate/automate-2026-10-15-163325.md",
    "status": "done",
    "run_started_at": "2026-10-15T11:03:25Z"
  },
  {
    "parent_run_id": "automate-2026-10-14-041009",
    "run_file": "~/orca/workspaces/ai-agent-manager/orca-status-json/.supervisor/automate/automate-2026-10-14-041009.md",
    "status": "done",
    "run_started_at": "2026-10-14T04:10:09Z"
  },
  {
    "parent_run_id": "automate-2026-10-12-181635",
    "run_file": "~/orca/workspaces/ai-agent-manager/orca-status-json/.supervisor/automate/automate-2026-10-12-181635.md",
    "status": "done",
    "run_started_at": "2026-10-12T12:46:47Z"
  },
  {
    "parent_run_id": "automate-2026-10-11-182243",
    "run_file": "~/orca/workspaces/ai-agent-manager/orca-status-json/.supervisor/automate/automate-2026-10-11-182243.md",
    "status": "done",
    "run_started_at": "2026-10-11T12:52:43Z"
  },
  {
    "parent_run_id": "automate-2026-10-11-082328",
    "run_file": "~/orca/workspaces/ai-agent-manager/orca-status-json/.supervisor/automate/automate-2026-10-11-082328.md",
    "status": "done",
    "run_started_at": "2026-10-11T02:53:28Z"
  },
  {
    "parent_run_id": "automate-2026-10-10-194230",
    "run_file": "~/orca/workspaces/ai-agent-manager/orca-status-json/.supervisor/automate/automate-2026-10-10-194230.md",
    "status": "done",
    "run_started_at": "2026-10-10T14:12:38Z"
  },
  {
    "parent_run_id": "automate-2026-10-09-174540",
    "run_file": "~/orca/workspaces/ai-agent-manager/orca-status-json/.supervisor/automate/automate-2026-10-09-174540.md",
    "status": "done",
    "run_started_at": "2026-10-09T17:45:40Z"
  },
  {
    "parent_run_id": "automate-2026-10-08-033739",
    "run_file": "~/orca/workspaces/ai-agent-manager/orca-status-json/.supervisor/automate/automate-2026-10-08-033739.md",
    "status": "done",
    "run_started_at": "2026-10-08T03:37:46Z"
  }
]
```

Fifteen coordinator runs, newest `run_started_at` first. The directory holds 152 files with the
`# Automate Run:` title; the other 137 are sequential runs with no `- parallel:` line, and none of them is
listed. Neither is any per-run sidecar (`*.review-heal-result.md`, `*.supervisor-result.md`), which has no
title. The same order as text:

```text
$ bash loomwright/scripts/automate-lanes.sh lane-status --list --all --root "$(pwd -P)"
automate-2026-11-06-131342 done 2026-11-06T07:43:42Z ~/orca/workspaces/ai-agent-manager/orca-status-json/.supervisor/automate/automate-2026-11-06-131342.md
automate-2026-11-03-125828 done 2026-11-03T07:28:35Z ~/orca/workspaces/ai-agent-manager/orca-status-json/.supervisor/automate/automate-2026-11-03-125828.md
automate-2026-11-02-173506 done 2026-11-02T12:05:13Z ~/orca/workspaces/ai-agent-manager/orca-status-json/.supervisor/automate/automate-2026-11-02-173506.md
automate-2026-11-02-071559 done 2026-11-02T01:45:59Z ~/orca/workspaces/ai-agent-manager/orca-status-json/.supervisor/automate/automate-2026-11-02-071559.md
automate-2026-11-01-195532 done 2026-11-01T14:25:32Z ~/orca/workspaces/ai-agent-manager/orca-status-json/.supervisor/automate/automate-2026-11-01-195532.md
automate-2026-10-27-125907 done 2026-10-27T07:29:07Z ~/orca/workspaces/ai-agent-manager/orca-status-json/.supervisor/automate/automate-2026-10-27-125907.md
automate-2026-10-22-123646 done 2026-10-22T07:06:46Z ~/orca/workspaces/ai-agent-manager/orca-status-json/.supervisor/automate/automate-2026-10-22-123646.md
automate-2026-10-15-163325 done 2026-10-15T11:03:25Z ~/orca/workspaces/ai-agent-manager/orca-status-json/.supervisor/automate/automate-2026-10-15-163325.md
automate-2026-10-14-041009 done 2026-10-14T04:10:09Z ~/orca/workspaces/ai-agent-manager/orca-status-json/.supervisor/automate/automate-2026-10-14-041009.md
automate-2026-10-12-181635 done 2026-10-12T12:46:47Z ~/orca/workspaces/ai-agent-manager/orca-status-json/.supervisor/automate/automate-2026-10-12-181635.md
automate-2026-10-11-182243 done 2026-10-11T12:52:43Z ~/orca/workspaces/ai-agent-manager/orca-status-json/.supervisor/automate/automate-2026-10-11-182243.md
automate-2026-10-11-082328 done 2026-10-11T02:53:28Z ~/orca/workspaces/ai-agent-manager/orca-status-json/.supervisor/automate/automate-2026-10-11-082328.md
automate-2026-10-10-194230 done 2026-10-10T14:12:38Z ~/orca/workspaces/ai-agent-manager/orca-status-json/.supervisor/automate/automate-2026-10-10-194230.md
automate-2026-10-09-174540 done 2026-10-09T17:45:40Z ~/orca/workspaces/ai-agent-manager/orca-status-json/.supervisor/automate/automate-2026-10-09-174540.md
automate-2026-10-08-033739 done 2026-10-08T03:37:46Z ~/orca/workspaces/ai-agent-manager/orca-status-json/.supervisor/automate/automate-2026-10-08-033739.md
```

## `--json` run state of a real coordinator run file

The newest run above, `automate-2026-11-06-131342` (a `- parallel: 2` run):

```text
$ bash loomwright/scripts/automate-lanes.sh lane-status "$(pwd -P)/.supervisor/automate/automate-2026-11-06-131342.md" --json | jq '{run_status, active, park_reason}'
{
  "run_status": "done",
  "active": false,
  "park_reason": null
}
```

The run file itself reads `## Status: done` and `- pause_reason: null` in `## Current`, and its first
timestamped `## Progress` line is `- 2026-11-06T07:43:42Z run started …`, the `run_started_at` `--list` printed.
This checkout holds no `<run_id>.lanes` table for it (none for any run), so the document is the no-lane-table
one, with the three keys read from the `<parent_runfile>` argument:

```text
$ bash loomwright/scripts/automate-lanes.sh lane-status "$(pwd -P)/.supervisor/automate/automate-2026-11-06-131342.md" --json | jq -c 'keys_unsorted, {parent_run_id, lanes}'
["schema_version","parent_run_id","machine","lanes","run_status","active","park_reason"]
{"parent_run_id":null,"lanes":[]}
```

The new keys come after `lanes`, and the keys before them are the no-lane-table document's existing ones in
their existing order.

## Limits

- No coordinator run in this checkout is `running` or `paused`, so the default `--list` filter and a non-null
  `park_reason` were not seen on real files here. Both are pinned by the goldens in
  `loomwright/scripts/fixtures/lane-status-json/` (`list-active`, `run-running`, `run-paused`), which
  `loomwright/scripts/test-automate-lanes.d/09-status-json.sh` compares on every run.
- No lane table exists in this checkout, so the lane-table `--json` document and the `--inbox --json` /
  `--resources --json` outputs with a table were not run on real files. The goldens cover them.

Verdict: PASS for Validation 3
