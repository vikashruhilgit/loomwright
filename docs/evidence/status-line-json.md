# Evidence — status-line.sh --json on a real checkout

Real output from this repository, captured 2026-12-02 (UTC, 02:05) in the worker checkout of branch
`feature/status-line-json` (base and HEAD `abb03cf`, with this change's `status-line.sh` applied as uncommitted
working-tree edits). Nothing in the fences is hand-written. The commands ran from the checkout root, so
`--root "$PWD"` is this checkout.

`run_state` is `"present"` because this checkout's `.supervisor/state.md` exists: it is the live state file of the
Supervisor run that made this change (`phase: INIT`, `status: running`). Its `- branch:` line names the run's
branch, which is why `branch` differs from the checked-out git branch — state.md's value wins over the read-only git
fallback, as on the plain line. Its `## Subtasks` table has no rows yet, so `subtasks` is `null`, matching the plain
line's missing `N/M` cell. `age_s` and `last_activity_at` come from the newest line of the run's session log. No
`.supervisor/review-dispatch/*.died` marker exists, so `drain_died` is `false`.

This is the requirement's Validation 3 (`.supervisor/requirements/2026-11-30-184837-status-line-json.md`
§"Validation" step 3), in the evidence-file form: the output piped through `jq -e .`, with jq's exit status.

Verdict: PASS for Validation 3

## The run

```
$ bash loomwright/scripts/status-line.sh --json --root "$PWD" | jq -e .
{
  "schema_version": 1,
  "run_state": "present",
  "phase": "INIT",
  "status": "running",
  "branch": "vikashruhilgit/orca-status-json-item-3-statusline",
  "subtasks": null,
  "age_s": 5,
  "last_activity_at": "2026-12-02T02:05:51Z",
  "drain_died": false
}
exit status: 0
$ bash loomwright/scripts/status-line.sh --json --root "$PWD"
{"schema_version": 1, "run_state": "present", "phase": "INIT", "status": "running", "branch": "vikashruhilgit/orca-status-json-item-3-statusline", "subtasks": null, "age_s": 5, "last_activity_at": "2026-12-02T02:05:51Z", "drain_died": false}
$ bash loomwright/scripts/status-line.sh --root "$PWD"
Loomwright · INIT · vikashruhilgit/orca-status-json-item-3-statusline · 5s ago
```

The raw `--json` line is one line with the key order and separators the schema names
(`loomwright/docs/result-schemas/status-line-json.md`), and every fact in it matches a cell of the plain line
run a moment later: `INIT`, the branch, the omitted `N/M`, and `5s ago` for `age_s: 5`. `status: "running"` is
present in the JSON and hidden on the line, which renders `status` only when it is not `running`.
