## STATUS_LINE_JSON

The machine-readable form of `scripts/status-line.sh`: `status-line.sh --json [--root <dir>]` prints one line of JSON carrying the facts the human status line shows for a sequential `/automate` or single `/supervisor` run. A client such as a status panel reads it instead of parsing the display string or `.supervisor/state.md`. The JSON is a second render of the variables the line is built from, never a second read of any source, so the two cannot disagree. Every example below is copied from a committed golden under `scripts/fixtures/status-line-json/` (`scripts/test-status-line.sh` group (j) compares each output with its golden after one normaliser that replaces the `age_s` integer with `<AGE>`).

> **Not a hook-validated result block.** This is a script's stdout. No hook validates it, and nothing here is an agent result block.

**Fail-SAFE, like the plain line.** The script always exits 0. An absent or unreadable source gives a `null`, never an error. Without `--json` the plain line is unchanged; every other unknown flag is still ignored.

**Built without `jq`.** Strings go through one awk escaper (`json_str`, `LC_ALL=C`): `\` → `\\`, `"` → `\"`, newline, tab and carriage return → `\n` `\t` `\r`, every other byte 0x01–0x1F → `\u00XX`. Other bytes are copied unchanged.

**Versioning.** The document carries `schema_version: 1`. A new key is additive and keeps the version; a breaking change bumps it (`schema-versioning.md`, the `status-line-json` entry). A client must ignore keys it does not know.

### Keys

One object on one line, keys in this order, separators `", "` and `": "`.

| Key | Type | Meaning and null rule |
|---|---|---|
| `schema_version` | integer | Always `1` |
| `run_state` | `"present"` \| `"none"` | `"present"` when `<root>/.supervisor/state.md` exists, `"none"` when it does not. With `"none"` every fact below is `null` (and `drain_died` still reports the marker) |
| `phase` | string \| null | state.md's `- phase:` value, the phase cell of the line; `null` when absent or empty |
| `status` | string \| null | state.md's first `- status:` value (`## Session`'s, which `build-state.sh` writes first); `null` when absent. Reported even when it is `running`, which the line hides |
| `branch` | string \| null | The branch the line shows: state.md's `- branch:`, falling back to a read-only `git rev-parse --abbrev-ref HEAD` (a detached `HEAD` is `null`). `null` when neither resolves, and always `null` with `run_state: "none"` although the plain line still falls back to git there |
| `subtasks` | object \| null | `{"done": <int>, "total": <int>}` — the line's `N/M` from state.md's `## Subtasks` table (done = success-shaped terminal statuses only). `null` when the line omits the cell, i.e. total `0` (no table, no readable rows) |
| `age_s` | integer \| null | Seconds since the newest session-log line's own `ts` — the same delta the line ages. `null` exactly when the line omits its age cell: no log, an empty log, an unparseable `ts`, or a `ts` in the future. Always `null` with `run_state: "none"`, even when a session log exists |
| `last_activity_at` | string \| null | That `ts` string, as the log wrote it (ISO 8601 UTC). `null` exactly when `age_s` is |
| `drain_died` | boolean | `true` iff a `<root>/.supervisor/review-dispatch/*.died` marker exists — the line's `⚠ drain died` cell. Presence only, never which PR |

An empty string fact is `null`, never `""`. There is no live-role key: like the line, the document never infers what is running from log recency.

### Examples

`run_state: "present"` (`full.golden` — a state file with a Subtasks table and a session log):

```json
{"schema_version": 1, "run_state": "present", "phase": "EXECUTE", "status": "running", "branch": "feature/demo", "subtasks": {"done": 3, "total": 4}, "age_s": <AGE>, "last_activity_at": "2026-01-02T03:04:05Z", "drain_died": false}
```

`run_state: "none"` (`none.golden` — no state file, a session log present):

```json
{"schema_version": 1, "run_state": "none", "phase": null, "status": null, "branch": null, "subtasks": null, "age_s": null, "last_activity_at": null, "drain_died": false}
```

`<AGE>` is the normaliser's placeholder; the real output carries an integer there.
