<!-- bump: minor -->
status-line.sh prints its run facts as one line of JSON with --json
The Orca status panel needs the facts of a sequential `/automate` or single `/supervisor` run as data, and could
only get them by parsing the human status line, whose cells are omitted when absent, or `.supervisor/state.md`.
`status-line.sh --json [--root <dir>]` now prints one line of JSON, `schema_version: 1`: `run_state` (`present`
or `none`), `phase`, `status`, `branch`, `subtasks` (`{done, total}`), `age_s`, `last_activity_at` and
`drain_died`. It is a second render of the variables the line is built from, so the two cannot disagree: a cell
the line omits is `null`, and with no state file every fact is `null`. The script still needs no `jq` — strings go
through one awk escaper under `LC_ALL=C` that escapes `\`, `"` and every control byte. Without `--json` the plain
line is byte-for-byte unchanged, and every other unknown flag is still ignored. `test-status-line.sh` gains group
(j): five goldens under `scripts/fixtures/status-line-json/`, a `jq -e .` check when `jq` is present, the null
rules for a future or unparseable `ts`, and a mutation control that flips the `.died` glob and turns the
drain-died golden red. The shape is documented in the new `docs/result-schemas/status-line-json.md` and logged in
`schema-versioning.md`; running-system evidence is in `docs/evidence/status-line-json.md`.
