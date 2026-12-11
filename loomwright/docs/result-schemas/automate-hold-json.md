## AUTOMATE_HOLD_JSON

The machine-readable outputs of `scripts/automate-hold.sh`, the hold under load for an `/automate` run or one of its lanes (Studio decision D70): `status <parent_runfile> --json`, `hold-json <parent_runfile>`, and the rule file `rule set` writes. The protocol (what a hold stops, where each check sits, how a release comes back) is `skills/automate-loop/lanes.md` §"Hold under load"; the script's header is the code-level authority. A host's dashboard and its Manager watch read these documents; they never parse the run file's hold line themselves.

> **Not a hook-validated result block.** These are a script's stdout and one config file. No hook validates them.

**Fail-SAFE.** `status --json` and `hold-json` always exit 0. A path that is not a run file gives `{schema_version: 1, error: "not a run file", runfile}` (status) or `{"run": null, "lanes": {}}` (hold-json). A hold record that cannot be read is no hold, and a rule file that cannot be read is no rule: both fail toward NOT holding.

**Versioning.** `schema_version: 1`. A new key is additive and keeps the version (`schema-versioning.md`). A client must ignore keys it does not know.

### `status <parent_runfile> --json`

One JSON object, read-only (it takes one machine sample, `machine-health.sh --json --no-procs`, and writes nothing).

| Key | Type | Meaning and null rule |
|---|---|---|
| `schema_version` | integer | Always `1` |
| `run_id` | string | The run id (the run file's name without `.md`) |
| `runfile` | string | The run file's absolute path |
| `hold` | object \| null | The run's own hold (a hold object, below, `scope: "run"`); `null` when the run is not held |
| `lanes` | array | One `{lane, hold, admission}` per lane-table row; `[]` for a sequential run or a run with no lane table |
| `rule` | object \| null | This machine's rule (the rule file, below, normalised); `null` when there is none or it cannot be read |
| `streak` | object | The rule's running streak for this run: `{phase, since}` |
| `machine` | object \| null | `machine-health.sh`'s `admission` object verbatim (`machine-load.sh --json`); `null` when the sample could not be taken |
| `warnings` | array | `machine-health.sh`'s `warnings` (e.g. `disk_low / free=812MB below 10240MB`); `[]` when none. A warning never holds anything |

**A hold object** (in `hold`, in `lanes[].hold` and in `hold-json`):

| Key | Type | Meaning and null rule |
|---|---|---|
| `hold.state` | string | `"held"` — nothing new starts in its scope; `"releasing"` — a release is bringing held work back (the record stays until that way back ran) |
| `hold.by` | string | `"owner"` (the owner's own command) or `"rule"` (this machine's rule entered it, or `release --after-calm` handed an owner hold to it) |
| `hold.since` | string | UTC ISO 8601 time the hold began (kept across a hand-over to the rule) |
| `hold.reason` | string | The owner's reason, or the rule's (`rule: load 40/12 CPUs >= 3x for 600s`) |
| `hold.scope` | string | `"run"` — the run's hold (inherited by every lane); `"lane"` — that lane's own hold |

**Each `lanes[]` object:**

| Key | Type | Meaning and null rule |
|---|---|---|
| `lanes[].lane` | string | `L<n>` |
| `lanes[].hold` | object \| null | The hold that applies to the lane: its own hold when it has one, else the run's; `null` when neither |
| `lanes[].admission` | object | `{state, reason}` from the lane table: `state` the table's state column (e.g. `held_for_load` while a hold kept its launch back), `reason` its last column or `null` |

**`streak`:**

| Key | Type | Meaning and null rule |
|---|---|---|
| `streak.phase` | string \| null | `"enter"` — the rule's enter level has been met continuously since `since`; `"calm"` — a rule hold has been calm since `since`; `null` — no streak is running |
| `streak.since` | string \| null | UTC ISO 8601 start of that streak; `null` with `phase: null` |

### `hold-json <parent_runfile>`

`{run: <hold object> | null, lanes: {"L<n>": <hold object>}}` — the run's hold and, keyed by lane, every lane that is held (its own hold, else the run's). A lane that is not held has no key. `lane-status --json` embeds it: the document's run-level `hold` and each `lanes[].hold` (`lane-status-json.md`).

### The rule file

One per MACHINE, never per repo: `${XDG_CONFIG_HOME:-~/.config}/loomwright/hold-rule.json` (`LOOMWRIGHT_HOLD_RULE_FILE` overrides the path). **No rule ships** — without one nothing is held automatically. Its one writer is `automate-hold.sh rule set <json-file>`, which validates the whole rule and refuses a malformed one with exit 2, keeping the old rule; `rule clear` removes it; `rule show` prints it.

```json
{"schema_version": 1,
 "enter": {"load_per_cpu_at_least": 3},
 "enter_for_s": 600,
 "exit": {"load_per_cpu_at_least": 1.5},
 "calm_s": 900,
 "scope": "all_runs",
 "set_at": "2026-12-10T12:00:00Z"}
```

| Key | Type | Meaning |
|---|---|---|
| `enter` | object | When to hold: met when ANY of its keys is met (keys below). Non-empty |
| `enter_for_s` | integer ≥ 0 | How long `enter` must be met continuously before the hold |
| `exit` | object | The levels the machine must fall BELOW: calm when NONE of its keys is met. Non-empty |
| `calm_s` | integer ≥ 0 | How long it must be calm continuously before a rule hold is released |
| `scope` | string | `"all_runs"` (default) or `"parallel_runs"` (only runs with a `parallel:` Run Config line) |
| `set_at` | string | Written by `rule set` |

Condition keys (in `enter` and in `exit`): `load_per_cpu_at_least` (number > 0, load1 ÷ CPUs), `mem_pressure_at_least` (`"busy"` \| `"overloaded"`, the OS's own pressure level as `machine-load.sh` reads it), `swap_used_mb_at_least` (integer), `free_disk_mb_below` (integer, with `volume`: an absolute path; only a rule with this key holds on disk — otherwise low disk only warns). A reading that cannot be taken meets no key. An OWNER hold is never released by the rule.

### Where the hold is recorded

- **Run:** ONE `## Run Config` line on the parent run file, absent when there is no hold: `- hold: held|releasing | by: owner|rule | since: <ISO-8601 Z> | reason: <text>` (`automate-run.md`).
- **Lane:** `<primary>/.supervisor/automate/<parent_run_id>.<lane>.hold`, one line of the same shape without the `- hold: ` prefix.
- **`## Progress`:** `hold: entered — <by> — …`, `hold: released — <by> — …`, `hold: handed to the rule — …`, `hold: rule set — …`, `hold: rule cleared`; auto-resume's way back writes `auto-resume: hold_released — …`, one line per action.
- **Park:** a sequential run that meets a hold parks `## Current` `pause_reason: load_hold`.
- **Notifications:** gate types `run_hold_entered` and `run_hold_released`, once per crossing.
