## LANE_STATUS_JSON

The machine-readable outputs of `scripts/automate-lanes.sh lane-status`: the status document (`--json`), the run list (`--list --json`), the inbox (`--inbox --json`) and the resource readings (`--resources --json`). A client such as a status panel reads these instead of parsing `.supervisor/` files. The code is `scripts/automate-lanes.d/status.sh` (`lanes_status` and the JSON functions it names) and `scripts/automate-lanes.d/status-read.sh` (`_lanes_status_doc`, `_lanes_lane_json`); the flag list and the lane `state` list are in the `automate-lanes.sh` header, the one authority for both, and are not restated here. Every example below is copied from a committed golden under `scripts/fixtures/lane-status-json/` (the test part `scripts/test-automate-lanes.d/09-status-json.sh` compares each output with its golden; `<T>` is that part's normalised scratch root).

> **Not a hook-validated result block.** These are a script's stdout. No hook validates them, and nothing here is an agent result block.

**Fail-SAFE, like every lane-status reader.** An absent or unreadable source gives a `null`, an empty list or a `reason`, never a non-zero exit. The only non-zero exits are usage errors (exit 2, a line on stderr): an unknown flag, `--root` with no value, `--root` or `--all` without `--list`, and `--list` together with a `<parent_runfile>`.

**Versioning.** Every object document here carries `schema_version: 1`; the `--list` array carries none (it is a bare array). A new key is additive and keeps the version (`schema-versioning.md`, the `lane-status-json` entry). A client must ignore keys it does not know.

### Calls

```
lane-status [<parent_runfile>] --json
lane-status --list [--json] [--root <dir>] [--all]
lane-status [<parent_runfile>] --inbox --json
lane-status [<parent_runfile>] --resources --json
```

`--tokens` and `--leaks` have no JSON form: with a lane table they print their text views whether or not `--json` is given (with no lane table, `--tokens --json` falls through to the no-lane-table document below). `--list` is handled before any lane table is looked up, so it needs none.

### `--json` — the status document

With a lane table, the document is `_lanes_status_doc`'s object with four run-level keys appended after `lanes`. Every key before them is unchanged by their addition (same values, same order).

| Key | Type | Meaning and null rule |
|---|---|---|
| `schema_version` | integer | Always `1` |
| `parent_run_id` | string \| null | The coordinator run id (the lane table's name); `null` in the no-lane-table document |
| `primary` | string | Absolute path of the primary checkout |
| `generated_at` | string | UTC ISO 8601 time the document was built |
| `run_started_at` | string \| null | The time of the parent run file's first timestamped `## Progress` line (`_lanes_run_started_at`); when it has none, the earliest non-null `lanes[].started_at`; `null` when neither exists |
| `utc_offset_s` | integer \| null | The machine's local UTC offset in seconds; `null` when `date +%z` is unreadable |
| `waves` | array | One `{built_at, branch, pr, lanes, wave, state}` per `wave built` `## Progress` line, oldest first. `built_at` string \| null (the line's timestamp), `branch` string, `pr` URL string, `lanes` array of `L<n>` strings, `wave` integer \| null (from a `w<k>` branch suffix), `state` (a lane whose `hand_merged` is `held` or `kept` is not counted as merged) `"merged"` \| `"open"` \| `null` (`null` when the line names no lanes) |
| `wave_mode` | string \| null | `"off"` in per-PR mode (each lane parks on its own PR, no wave PR): `## Run Config` carries `- wave_mode: off`, which the run's first lane-create writes when the automation profile's `wave` key reads `off`. `null` when the run carries no such line — wave mode (one wave PR per wave), a sequential run, or single-lane mode. A hand-written `wave_mode: on` reads `"on"` |
| `next_wave` | object \| null | `{wave: integer, lanes: [L<n>…]}` — the live lanes no built wave names yet; `null` in single-lane mode, in per-PR mode (`wave_mode: "off"`), or when there are none |
| `machine` | object | `{state, load1, cpus, mem_pressure, keep_awake, keep_awake_lasting, keep_awake_holders}`. `state` string; `load1`, `cpus`, `mem_pressure` as `machine-load.sh --json` reports them, or the string `"unknown"`; `keep_awake` `"held"` \| `"not held"`, `keep_awake_lasting` boolean, `keep_awake_holders` array of `{pid, process, assertion, name, kind}` (`kind` `"caffeinate"` \| `"claude-app"` \| `"other"`) |
| `memory_pressure` | boolean | `true` while the run's memory-pressure trip is live (new launches held) |
| `keep_awake_suggestion` | string \| null | The suggested keep-awake command; `null` when there is none |
| `lanes` | array | One lane object per lane-table row (below); `[]` in the no-lane-table document |
| `run_status` | string \| null | The parent run file's `## Status` value when it is `"running"`, `"done"` or `"paused"`; `null` when the run file is missing or unreadable or its value is anything else. Never guessed |
| `active` | boolean | `true` exactly when `run_status` is `"running"` |
| `park_reason` | string \| null | `## Current`'s `pause_reason` when `run_status` is `"paused"`; `null` otherwise, and `null` when that pause_reason is absent, `-` or `null` |
| `hold` | object \| null | The run's hold under load (`automate-hold.sh`): `{state, by, since, reason, scope}`, the hold object of `automate-hold-json.md`; `null` when the run is not held, the run file is missing, or the hold cannot be read (fail-SAFE) |
| `fill` | object \| null | The run's last lane fill, as `automate-lanes.sh lane-fill --write` recorded it in `<primary>/.supervisor/automate/<parent_run_id>.fill.json`: why the fill runs fewer lanes than `--parallel N`. `null` when the run never recorded one, or the record cannot be read (fail-SAFE). Keys below |

**`fill`** (`scripts/automate-lanes.d/fill.sh`; a client shows `line`, or one row per `slots[]`). It is the RECORD of the last `--write`, and goes stale when a lane starts or stops without a fill being recorded; the same reading computed now, with a reason for every queued item, is `lane-fill <parent_runfile> --json` (`lane-fill-json.md`, the cockpit report `fill-plan`):

| Key | Type | Meaning |
|---|---|---|
| `fill.schema_version` | integer | Always `1` |
| `fill.parent_run_id` | string | The coordinator run id |
| `fill.at` | string | UTC ISO 8601 time of the fill |
| `fill.running` | integer | K: lanes in state `running`, `created` or `answer_pending` |
| `fill.max` | integer | N: `lane-fill --max`, else `## Run Config`'s `- parallel: N` |
| `fill.line` | string | The `## Progress` line without its timestamp: `fill: running K of N lanes[ — slot 1: <text> (fixable: <fix>); slot 2: <text> (clears when: <fix>) …][ — <W> more wait: <short item> — <reason>; …[; and <m> more (lane-fill --json lists every item)]]`. The tail names every other queued item that holds no lane and no slot, in Queue order, from lane-fill --json's `items[]` rows (at most 5 named, the rest counted); it is recorded only when the fill had a free slot to plan |
| `fill.slots` | array | One `{slot, kind, text, fixable, fix, item, lane, card}` per slot that runs no lane: first each lane that holds a slot but is not running, in lane order, then each free slot. `slot` integer from 1; `text` the plain-words reason; `fixable` boolean (true when a change or an owner action frees the slot now; false when it clears by itself); `fix` what frees it; `item`, `lane` (`L<n>`) and `card` (the unanswered question's id) string \| null |
| `fill.slots[].kind` | string | `hold` (held for load, under a hold, the usage budget, a paused run) · `owner_card` (an unanswered question, a PR waiting for the owner's merge or wave, a dependency parked for the owner or whose lane waits on the owner) · `closing` (merged; the next `fleet-closeout` frees it) · `lane_parked` (escalated, died, stalled, …) · `not_started` (the planner would start the item; no lane yet) · `same_files` (the next item shares a file with a running or starting item; the text names the companion rule or the declared directory behind it) · `waiting_on_item` (an unmerged dependency, a missing `## Depends on`, a dependency that never landed) · `deferred` (a scope re-gate deferred the item for sharing files with a lane that still holds its slot — the text names the defer, the files and that lane, or every one when several still hold their slots; not fixable, it clears when that lane (each of them) merges and is removed, or is abandoned) · `no_touches` (it, or a running item, has no usable `## Touches`, so it runs alone) · `few_items` (no item left to start). A client must show an unknown kind by its `text` |
| `fill.fills` | integer | How many distinct fills the run recorded |
| `fill.counts` | object | Per `kind`, how many slots over all those fills; the run-end `fill summary:` line reads it |
| `parallel` | integer \| null | The run's lane count now: `## Run Config`'s `- parallel: N`, read as the next fill reads it (`_lanes_fill_n`), so an owner's `lane-parallel` change shows at once. `null` when the run file is missing or unreadable or has no such line. Additive, schema version unchanged |

**Which run file the run-level keys read.** With a lane table: `<primary>/.supervisor/automate/<parent_run_id>.md`. Without one: the `<parent_runfile>` argument, when it was given, ends in `.md` and is readable; otherwise none, giving `run_status: null, active: false, park_reason: null, hold: null, fill: null`.

**The no-lane-table document** is `{schema_version: 1, parent_run_id: null, machine, lanes: [], run_status, active, park_reason, hold, fill, parallel}` — no other key.

**`run_status` is not `lanes[].run_status`.** The top-level key is the coordinator run's `## Status`. The per-lane key of the same name is the lane run file's `## Current` item `status` (below).

**Each `lanes[]` object** (`_lanes_lane_json`):

| Key | Type | Meaning and null rule |
|---|---|---|
| `lane` | string | `L<n>` |
| `path` | string | The lane clone's absolute path |
| `item` | string | The lane's requirement item; `""` when the table has none |
| `run_id` | string | The lane's own run id |
| `state` | string | The lane state, one of the `automate-lanes.sh` header's list (first match wins) |
| `reason` | string | Why the lane is in that state; `""` when there is nothing to say |
| `pid` | string \| null | The lane process id, as a string |
| `session_id` | string \| null | The lane session id |
| `last_launch_utc` | string \| null | When the lane was last launched |
| `run_status` | string \| null | The lane run file's `## Current` item `status` |
| `pause_reason` | string \| null | The lane run file's `## Current` `pause_reason` |
| `pr` | string \| null | The lane's PR URL: the run file's `## Current` `pr:`; while that is absent and the lane runs a verified live phase session, the newest PR `gh pr list --head <branch> --state all` finds for the item's branch that was created at or after the item's `picked` line (`pr_source` says which); `null` when neither has one |
| `pr_source` | string \| null | `"run_file"` \| `"live"` (the `gh` lookup above, cached in `<lanes root>/<lane>.live-pr`; a miss is re-asked after `LOOMWRIGHT_LANES_LIVE_PR_TTL_S` seconds, default 60) \| `null` when `pr` is `null` |
| `live_phase` | string \| null | The phase session running for a `running` lane: `"launch-pad"` \| `"supervisor"` \| `"drain"`, verified as `phase-wait` verifies it (the recorded pid lives with its recorded start and runs that phase's `_lane-run`); `null` when none runs or the lane is not `running`. It reaches its timeline step (Plan / Build / Drain) while the run file has no line for it yet |
| `hand_merged` | string \| null | For a lane reading `state` `merged` because the owner merged its PR by hand while it was parked `escalated` / `failed` / `drain_died` or dead (`died` / `stalled` / `lost_to_reset`): `"closing"` (the next `fleet-closeout` closes it out), `"held"` (the `AUT-MERGED` hold is open — it waits on the owner's `lane-handmerge-decide`) or `"kept"` (the owner answered keep — the lane stays open). `held` and `kept` are NOT landed: a reader must not draw them as finished or count them toward a merged wave. `null` for every other lane, a READY lane's merge included |
| `escalation` | object \| null | The lane run file's `## Current` `- escalation_cause:` line (automate-followups/31, 41): `{cause, check, sha, error}` — `cause` one of the run file's `escalation_cause` values, `check` the named check or (for `network`) the failing step, `sha` the recorded head, `error` the ` \| error:` field (`network` only, else `null`); every field `null` when its value is absent or `null`. `null` when there is no such line |
| `network_retry` | object \| null | For a lane parked `escalated` `network`, or running a re-drain whose newest `## Progress` line is a `network retry <k>:` line: `{used, max, state}` — `used` the `network retry` lines naming the lane's PR, `max` `LOOMWRIGHT_NETWORK_RETRY_MAX` (default 3), `state` `"retrying"` (running) \| `"waiting"` (parked, retries left: the next poll that reads GitHub re-drains it) \| `"exhausted"` (parked, none left: the owner re-drains by hand). `null` otherwise |
| `pr_state` | string \| null | The PR state read for a PR-carrying park (`merged`, `gone`, `awaiting_merge`); for a dead lane (`died`, `stalled`, `lost_to_reset`), whose recorded PR — or the one adoptable from its branch (the run file's `branch:`, else the branch checked out in the lane clone, never the base) — is read too, only `merged`; `null` when not read or, for a dead lane, not merged. A hand-merged lane (`merged` from an `escalated` / `failed` / `drain_died` park or a dead lane) reads `state` `merged` and its `reason` names what it was, or the `AUT-MERGED` hold or keep |
| `branch` | string \| null | `## Current`'s `branch:` field; while that is absent and a phase session runs, the Supervisor state's `## Session` `branch:` when that state's `session_id` is the phase session's, else the branch checked out in the lane clone during a supervisor or drain phase (never its default branch) |
| `last_progress` | string | The last `## Progress` line, without its `- `; `""` when none |
| `last_actions` | array of strings | The last three tool calls in the stream log |
| `last_message` | string | The last assistant text in the stream log (≤ 300 chars); `""` when none |
| `questions` | array | One `{id, asked_at, waiting_s, question, items}` per unanswered question call; `asked_at` / `waiting_s` / `question` may be `null`; `items` lists every question of the call as `{question, header, multiSelect, options: [{label, description}]}` |
| `ci_slot` | object | `{state, position, held}`; `state` `"holding"` \| `"waiting"` \| `"none"` \| `"unknown"` |
| `held_for_load` | string \| null | The load hold's reason |
| `readiness` | object \| null | `{score, summary, file}` from the lane's merge-readiness file |
| `policy` | object \| null | `{answered, first_at, last_at, last_gate, last_label}` over the lane's policy answers |
| `started_at` | string \| null | The timeline's `started_at`, else `last_launch_utc` |
| `ended_at` | string \| null | When a lane that no longer works stopped; `null` while it runs or waits |
| `outcome` | string \| null | `"done"` \| `"removed"` \| `"abandoned"` for a removed lane; `null` otherwise |
| `hold` | object \| null | The hold that applies to this lane (`automate-hold.sh hold-json`): its own lane hold, else the run's (`scope` says which); `null` when neither. A held lane's launch reads `HELD — <lane> — hold: <by> since <ts>` and the table state `held_for_load` |
| `scope_wait` | object \| null | A lane held `scope_hold` after its owner's `serialize --after L<m>` decision: `{after: "L<m>", ready: <bool>}`, `ready` once L<m>'s run file parks `ready_for_release`, `awaiting_merge` or `awaiting_go`, or reads status `done` with no park (closed out after its merge), the states `lane-scope-decide`'s serialize integrates from (read from that file, no `gh` call). Its `reason` then names the coordinator's next step, the `serialize` re-run, and that there is no owner question; the plain line gives the short form `scope_hold (waits for L<m> after Serialize, no owner question: …)`. `null` for every other lane, an undecided hold included |
| `timeline` | object \| null | The step timeline; its keys are listed in `_lanes_timeline`'s header comment in `status-read.sh`, the one authority for them |
| `end` | object \| null | Why a lane that left the run without landing ended, and what became of its item (`scripts/automate-lanes.d/ended.sh`, `_lanes_end_doc`). Set when the table `state` is `removed` or `abandoned` and `outcome` is not `"done"`; `null` for every other lane. Keys below. Added after every other key of each `lanes[]` object (with `--scope`, `scope` follows it); every earlier key keeps its value and position |
| `notes` | array \| null | The owner's notes to this lane, oldest first (`scripts/automate-lanes.d/notes.sh`): `{id, caller_id, queued_at, state, read_at, closed_at, holds_merge}`; `[]` when there are none, `null` when they cannot be read. `caller_id` is the id the caller passed to `lane-note --id`, else `null`. `state`: `"waiting"` (the lane has not been handed it) · `"read"` (the lane was handed it, at `read_at`: never that it did what the note asked) · `"closed_unread"` (the lane was removed, or closed out after its merge, at `closed_at`, before it was handed it). `holds_merge` `true` ⇒ the merge gate's condition 10 holds the lane's PR for it: waiting, or read and not reported back on yet. A removed lane's notes come from `<lanes root>/<lane>.notes.json`, written when it was removed. After `end` |

**`end`** — the reading a client shows instead of a bare `abandoned` (Studio's Lanes page: a deferred lane whose item a later lane finished is not dropped work). Read from the lane's end record, `<lanes root>/<lane>.ended.json`, which `lane-scope-decide defer` / `drop` and `lane-remove [--stop] [--abandon]` write when the lane ends; for a lane that ended before the record existed, from the parent run file's own lines (`lane abandoned: <lane> …`, `scope re-gate: <lane> defer to next wave — … (shared <files> with <lanes>)`, `scope re-gate: <lane> drop — …`), else from its salvaged run file's park. The blocker's PR and `cleared`, and `item_fate`, are read at each call from the run's other lanes and the parent's `## Queue`, so they stay true as the run moves on. Fail-SAFE: an unreadable record or run file gives the next fallback, never a missing lane.

| Key | Type | Meaning |
|---|---|---|
| `end.outcome` | string | `"deferred"` (left this wave by `lane-scope-decide defer`; its item stays queued for a later wave) · `"stopped"` (the owner's Stop: `drop`, `lane-remove --stop` of a running lane, `--abandon` of a lane whose PR was closed unmerged, or a removal while it read a state that is not a failure) · `"failed"` (removed while it read `escalated`, `failed`, `died`, `drain_died`, `lost_to_reset`, `stalled`, `missing` or `no_pr_stop`) · `"superseded"` (removed with no owner decision while another lane of the run landed the same item). A client must show an unknown value by `reason` |
| `end.reason_code` | string \| null | The gate or state that ended it: the question the owner answered (`"AUT-OVERLAP"`, `"LP-SCOPE"`, `"AUT-DRIFT"`), `"no_pr_stop"` (the defer or drop of a lane whose plan stopped with no PR), `"pr_closed"` (`--abandon` of a lane reading `gone`), `"owner_stop"` (`lane-remove --stop` stopped its process), else the lane state it read when removed; `null` when nothing records one. When one answer named several gates, `reason_code` is the most specific one (`"AUT-OVERLAP"`, then `"AUT-DRIFT"`, then `"LP-SCOPE"`). |
| `end.reason` | string | One plain-words line, e.g. `Deferred to a later wave: it changes the same files as L15 (loomwright/scripts/test-dispatch-pr-review.sh)`. It says why this lane ended; when it also names the item's fate (a drop's "checked off as skipped"), it follows `item_fate`, so a dropped lane whose item another lane landed reads `Stopped by the owner, but L43 finished the same item` |
| `end.blocker` | object \| null | What it clashed with: `{lanes: [{lane, pr}], paths: [string], cleared}` — `lane` `L<n>`, `pr` that lane's `pr` in this document (string \| null), `paths` the shared files, `cleared` `true` once every blocker lane has landed or left the run (`removed` / `abandoned`). `null` when nothing was shared |
| `end.item_fate` | object | `{state, lane, pr}`. `state`: `"requeued"` (its Queue row is still open; `lane` is the newest later lane of the run on the same item, live or ended, `null` while none has started) · `"done_by"` (another lane landed it: `lane` and its `pr`; both `null` when the Queue row was checked off with no lane of this run landing it) · `"dropped"` (a `drop` or `--abandon`, or its Queue row checked off `# skipped:` / `# abandoned:`). `done_by` with a lane (another lane landed it) wins over `dropped`, which wins over `done_by` with a `null` lane; a dropped or abandoned lane whose item another lane landed keeps `outcome` `"stopped"` |
| `end.clears_when` | string \| null | When the item can run again, worded as `lane-fill` words a shared-file wait: `it frees once L15 merges` (`L15 and L19 merge` for more); for a no-PR-stop defer, the owner's step; `null` otherwise |
| `end.salvage` | string \| null | The absolute path of the copy kept when the lane was removed; `null` when none is recorded |
| `end.source` | string | Where the reading came from: `"record"` (the end record) · `"progress"` (the parent run file's lines) · `"run_file"` (the salvaged run file's park, or nothing) |

**The end record** (`<primary>-lanes/<parent_run_id>/<lane>.ended.json`, beside `<lane>.died`) is `{schema_version: 1, lane, item, at, via, outcome, reason_code, blocker: {lanes, paths}, salvage}`, `via` one of `defer` · `drop` · `abandon` · `remove`. It is an input of `end`, not an output: a client reads `end`. A lane that landed (read `merged`, `awaiting_go` or `done` when removed) gets none.

**Example** — run automate-2026-12-17-202218's L20, deferred while L15's PR #1284 held a shared file; its item was retried as L21 (`test-lane-ended.sh` R1f, its scratch root shown as `<T>`; R1 to R7 pin each key):

```json
{"outcome":"deferred","reason_code":"AUT-OVERLAP","reason":"Deferred to a later wave: it changes the same files as L15 (loomwright/scripts/test-dispatch-pr-review.sh)","blocker":{"lanes":[{"lane":"L15","pr":"https://github.com/vikashruhilgit/loomwright/pull/1284"}],"paths":["loomwright/scripts/test-dispatch-pr-review.sh"],"cleared":true},"item_fate":{"state":"requeued","lane":"L21","pr":null},"clears_when":"it frees once L15 merges","salvage":"<T>/primary-lanes/automate-2026-12-17-202218/salvage/L20-deferred-20261223T000741Z-27394","source":"progress"}
```

**Example** — the run-level keys, the `{parent_run_id, run_status, active, park_reason}` projection of a full document whose parent run is paused (`run-paused.golden`):

```json
{"parent_run_id":"automate-2026-11-02-100002","run_status":"paused","active":false,"park_reason":"token_ceiling"}
```

The no-lane-table document read from a readable `<parent_runfile>`, same projection (`no-table.golden`):

```json
{"parent_run_id":null,"run_status":"paused","active":false,"park_reason":"limit_reached"}
```

### `--json --scope` — each lane's files

`--scope` (with `--json`) adds one key, `scope`, to every `lanes[]` object; nothing else in the document changes, and without the flag the document is byte-identical to the one above (the goldens). It is a separate flag because it runs the planner's `plan-waves --touches` once per live lane, which a frequent status poll should not pay for. Network-free (`automate-lanes.d/overlap.sh` `_lanes_ov_scope_doc`; the same reader `merge-overlap` uses, `MERGE_OVERLAP_JSON`).

| Key | Type | Meaning and null rule |
|---|---|---|
| `scope` | object \| null | `null` for a lane that is not live (removed, abandoned, its directory gone, or its run file `## Status: done`) |
| `scope.read` | string | `ok`, or `unreadable` when a part could not be read (the other parts are still filled) |
| `scope.why` | string \| null | What could not be read (`Touches unreadable (plan-waves --touches failed)`, `no merge-base with origin/<base>`, `brief … unreadable`); `null` when `read` is `ok` |
| `scope.base` | string \| null | The base branch the changed set is read against (the primary's, `resolve-base-branch.sh`) |
| `scope.declared` | array of strings | The item's Touches as the planner reserved them plus the saved brief's paths, `changelog.d/` exempt (`_lanes_sg_set`, the set `lane-scope-check` compares) |
| `scope.changed` | array of strings | The lane clone's commits since its merge-base with `origin/<base>` plus its uncommitted and untracked paths, without `changelog.d/`, `.supervisor/` and the local permission file (overlap.sh header) |

### `--list [--json]` — the run list

One JSON array (no wrapping object). One entry per **coordinator run file**: a `<root>/.supervisor/automate/*.md` that carries the `# Automate Run:` title and a `- parallel: <N>` line inside `## Run Config`. A sequential run file or a sidecar is never listed. `--root` defaults to the current directory.

| Key | Type | Meaning and null rule |
|---|---|---|
| `parent_run_id` | string | The run file's name without `.md` |
| `run_file` | string | Its absolute path (`pwd -P` form of `--root`) |
| `status` | string \| null | Its `## Status` value when `"running"`, `"done"` or `"paused"`; `null` for any other value or none |
| `run_started_at` | string \| null | The same helper as the status document's `run_started_at` (`_lanes_run_started_at`); `null` when the run file has no timestamped `## Progress` line. Unlike `--json`, `--list` has no lane table to fall back to, so a run with no such line reads `null` here while its `--json` may report a lane's `started_at` |

- **Filter:** without `--all`, only runs whose `status` is `"running"` or `"paused"`. `--all` lists every coordinator run, including `"done"` ones and those with `status: null`.
- **Order:** newest `run_started_at` first, `null` last, ties by `parent_run_id` descending (`sort_by(.run_started_at // "", .parent_run_id) | reverse`).
- **Empty:** no coordinator run, or no `.supervisor/automate/` directory, prints `[]`, exit 0 (`list-empty.golden`, `list-nodir.golden`).
- **Text form** (no `--json`): one line per run in the same order, `<parent_run_id> <status|-> <run_started_at|-> <run_file>`, and nothing at all when there are none.

**Example** (`list-all.golden`, `--list --all --json`):

```json
[{"parent_run_id":"automate-2026-11-06-090000","run_file":"<T>/sj/list/.supervisor/automate/automate-2026-11-06-090000.md","status":"done","run_started_at":"2026-11-06T09:00:00Z"},{"parent_run_id":"automate-2026-11-05-090000","run_file":"<T>/sj/list/.supervisor/automate/automate-2026-11-05-090000.md","status":"running","run_started_at":"2026-11-05T09:00:00Z"},{"parent_run_id":"automate-2026-11-04-090001","run_file":"<T>/sj/list/.supervisor/automate/automate-2026-11-04-090001.md","status":"paused","run_started_at":"2026-11-04T09:00:00Z"},{"parent_run_id":"automate-2026-11-04-090000","run_file":"<T>/sj/list/.supervisor/automate/automate-2026-11-04-090000.md","status":"paused","run_started_at":"2026-11-04T09:00:00Z"},{"parent_run_id":"automate-2026-11-07-090000","run_file":"<T>/sj/list/.supervisor/automate/automate-2026-11-07-090000.md","status":null,"run_started_at":null}]
```

The same runs as text (`list-all-text.golden`):

```
automate-2026-11-06-090000 done 2026-11-06T09:00:00Z <T>/sj/list/.supervisor/automate/automate-2026-11-06-090000.md
automate-2026-11-05-090000 running 2026-11-05T09:00:00Z <T>/sj/list/.supervisor/automate/automate-2026-11-05-090000.md
automate-2026-11-04-090001 paused 2026-11-04T09:00:00Z <T>/sj/list/.supervisor/automate/automate-2026-11-04-090001.md
automate-2026-11-04-090000 paused 2026-11-04T09:00:00Z <T>/sj/list/.supervisor/automate/automate-2026-11-04-090000.md
automate-2026-11-07-090000 - - <T>/sj/list/.supervisor/automate/automate-2026-11-07-090000.md
```

### `--inbox --json` — pending human questions

`{schema_version: 1, parent_run_id, questions}`. The rows are the text view's (`_lanes_inbox_rows`, the one row source of both views), in the text view's order (`sort_by(.at, .lane, .id)`), scope-hold lanes included.

| Key | Type | Meaning and null rule |
|---|---|---|
| `parent_run_id` | string \| null | The coordinator run id; `null` with no lane table |
| `questions` | array \| null | One entry per question (a call with several questions gives several entries sharing a `tool_use_id`); `[]` when none; `null` only when the rows as a whole could not be read — one malformed question never blanks the list (below) |
| `questions[].lane` | string | `L<n>` |
| `questions[].tool_use_id` | string | The question call's id; `"scope_hold"` for a lane held at the scope re-gate, `"no_pr_stop"` for a lane that stopped with no PR (both below) |
| `questions[].question` | string \| null | The question text; `null` for an unreadable question file, or when the file's `question` is not a string |
| `questions[].asked_at` | string \| null | When it was asked; `null` where the text view prints `unknown` |
| `questions[].header` | string \| null | The question's header; `null` where the text view prints `-`, or when the file's `header` is not a string |
| `questions[].options` | array of strings | The option labels; `[]` when it has none |
| `questions[].multiSelect` | boolean | `true` exactly when the question file's own `multiSelect` is the JSON `true` (the same reading as `--json`'s `items[].multiSelect`): answer it with several of `options` comma-joined in ONE value; `false` otherwise — absent, `false`, a non-boolean, an unreadable or malformed question, and every `scope_hold` or `no_pr_stop` entry. Appended after `options`, so no earlier key moves |
| `questions[].owner_only` | array of strings | The entry's `options` that no automatic answer may pick (a host's auto mode, a policy, an agent answering for the owner): the gate catalog's owner-only labels for this `header` (`lane-policy.sh catalog --json`, `(Recommended)` stripped before the lookup). `[]` for most gates and for an entry with no header; every option of `AUT-OPTOUT` (below). Appended after `multiSelect` |
| `questions[].option_ids` | array of (string \| null) | One fixed id per option, in `options` order: the catalog's id for that label, or `null` where the gate defines none (`[]` with no options). Only `AUT-OPTOUT` defines ids today. A host acts on the id, never on label text. Appended last |

**Answering an entry.** Every entry with options is answered by ONE verb, whatever asked it: `automate-lanes.sh lane-answer <lane path> <tool_use_id> --owner-command '<the owner's command>' [--via <client>] [--answered-by <who>]` and the answer given as `--answer "<one of options>"` (one-question calls; `--note-file <path>` adds the note from a file), or as `--answers-file <path>` naming a file holding `{"answers": {"0": "<one of options>"}, "note": "<optional>"}` (one key per question of the call, `"0"`, `"1"`, …), or as that same JSON on stdin when neither flag is given. Prefer a flag: a host whose command gate refuses pipes, here-strings and redirects can still answer with one. `--answer` with `--answers-file`, or `--note-file` without `--answer`, is refused (exit 1, nothing written). An entry with `options: []` is informational: no answer is accepted for it. The lane path is the lane's `path` in `lane-status --json`. `--answered-by` says who chose: `owner`, or the host's agent that answered (`manager, auto mode`; 1–48 of letters, digits, space and `_.,-` starting with a letter or digit). It is kept with the answer and the lane is told in those words; left out, the lane is told that who answered is not known, never that the owner did. `--deliver-pending` takes none: it hands on the kept one.

**Owner-only gates — `AUT-OPTOUT`, the test-integrity guard's opt-out.** A lane's driver asks it at RUN, before its Supervisor phase spawns, when the item's brief or Touches names a file the guard protects and the lane's launch lacks `LOOMWRIGHT_ALLOW_GATE_CONFIG_EDITS=1` (`scripts/automate-next-step.sh` `optout` step). Its entry reads `header: "AUT-OPTOUT"`, `owner_only` = all three options and these fixed `option_ids`:

| `option_ids` value | Label | What `lane-answer` does |
|---|---|---|
| `relaunch_with_optout` | `Relaunch with the opt-out` | Resumes the lane ONCE with `LOOMWRIGHT_ALLOW_GATE_CONFIG_EDITS=1` in that child process's environment only: never the caller's, never a file, never a `.gate-optout` fact, so the lane's next launch (a later answer, a stall `--continue`, a `--resume-run`) runs without it and is not `BLOCKED` for lacking it. Writes one coordinator `## Progress` line `gate opt-out: <lane> relaunched once with the opt-out (owner answered AUT-OPTOUT via <client>); not stored — a later resume runs without it`. Refused with `--without-gate-optout` (they contradict) |
| `go_on_without` | `Go on without it` | An ordinary answer: the lane builds without it and stops at the first denied edit |
| `abort_item` | `Abort the item` | An ordinary answer: the lane stops the item with no PR (`user_aborted_at_gate_optout`, parked `no_pr_stop`) |

Answer it with the usual verb and the label of the chosen id. `lane-answer` refuses (exit 1, nothing written, no resume) an answer on it without `--answered-by owner` (`AUT-OPTOUT is owner-only`) and a typed answer (`other`). A host must therefore never answer it from an auto mode: hold it for the owner. `lane-policy.sh` never answers it either (human-only: no policy, no `gate-auto.sh`).

**An AUT-DISMISS `Fix selected on this PR` answer carries its picks.** Give the draft numbers it fixes with `--selection "1,3"` beside `--answer` (or `"selection": [1, 3]` in the answer JSON); a numbers-only `note` (`"1, 3"`) is still taken as the picks when no `selection` is given. Each pick is checked against the lane driver's own pending AUT-DISMISS draft list (1..n), not the question text. A `Fix selected on this PR` with no picks, a pick outside 1..n, a `selection` on any other label, or a draft list that cannot be read is refused (exit 1, nothing written, no resume), so the lane is never resumed without them and never asks again. The answer file records `selection: {picks, drafts}` (`docs/result-schemas/automate-run/parallel-lanes.md`), and the lane driver reads the picks from there itself.

**A typed answer ("Other").** For a lane question entry (not `scope_hold` or `no_pr_stop`), a host may send the owner's own words instead of a label, in the answer JSON (`--answers-file` or stdin; `--answer` carries a label only): `{"other": {"<n>": "<text>"}}`, beside `answers` for the call's other questions (`{"answers": {"1": "A"}, "other": {"0": "teal"}}`). Each question takes a pick OR a typed answer: both for one question is refused. The text has every control character except newline and tab removed, and is then refused when blank or longer than 2,000 characters (exit 1, nothing written). The lane receives it exactly where a picked label goes (the answer file's `answers`, `typed` naming the question; `docs/result-schemas/automate-run/parallel-lanes.md`). A `scope_hold` or `no_pr_stop` entry takes only its labels.

**Scope re-gate entries (`tool_use_id: "scope_hold"`).** A lane held `scope_hold` after its Launch Pad save is ONE entry, built from a fresh check each time the inbox is read (the file-set check alone for a lane its driver parked on drift) (`scope.sh` `_lanes_sg_question` — the same builder `lane-answer <lane> scope_hold` validates against, so the listed labels are exactly the accepted ones); `asked_at` is when the lane was held. The `header` says which:

| `header` | When | `options` ⇒ the `lane-scope-decide` the answer runs |
|---|---|---|
| `LP-SCOPE` | the check is clear and the brief plans files outside the item's Touches (`- decision: pending-coordinator`); the question names them | `Extend Touches` ⇒ `continue` · `Revise plan` ⇒ `revise` · `Stop` ⇒ `drop` (the item checked off `# skipped:`), each `--gate LP-SCOPE` |
| `AUT-OVERLAP` | the lane shares files with another live lane of the wave, or a set cannot be read; the question names the lanes, the files or what was unreadable, and any pending widening | `Serialize` ⇒ `serialize --after <the other lane>` (offered only when exactly one other lane shares files) · `Continue in parallel` ⇒ `continue` · `Defer to next wave` ⇒ `defer` · `Revise` ⇒ `revise`, each `--gate AUT-OVERLAP` |
| `AUT-DRIFT` | the lane's requirement changed on the metadata branch since its brief was saved (or no version was recorded), or it cannot be read — found by the check, or the lane's driver parked it on drift at RUN (read from that hold line's text, never a fetch); takes precedence over the two rows above, whose overlap or widening the question then names | `Revise` ⇒ `revise` (the lane's requirement copy refreshed first) · `Continue anyway` ⇒ `continue` (with `--gate AUT-OVERLAP`, or `LP-SCOPE` for a widening alone, added when the question names one; refused while the requirement is unreadable) · `Defer` ⇒ `defer`, each `--gate AUT-DRIFT` |
| `scope_clear` | clear, no widening: no owner decision (the coordinator continues it) | `[]` |
| `scope_wait` | serialized: the lane waits for the lane its question names. No owner question: the text says so and names the coordinator's next step, the same `lane-scope-decide <lane> serialize --after <L<m>> --gate AUT-OVERLAP --owner-command <cmd>`, "now" once L<m>'s run file parks `ready_for_release`, `awaiting_merge` or `awaiting_go`, or reads status `done` (the `scope_wait.ready` states), else "once L<m> reads ready_for_release or closes out" | `[]` |

An `AUT-OVERLAP` entry with `options: []` is a held lane whose lane context cannot be read (nothing to answer on a guess). `lane-answer <lane path> scope_hold --answer "<label>"` (or `--answers-file`, or stdin, as above; `--without-gate-optout` is passed on to its relaunch) re-runs the check and accepts only a label the rebuilt question offers; it records on the coordinator run file `scope re-gate: <lane> owner answered <header>: <label> (via <client>)` when the host passes `--answered-by owner`, `scope re-gate: <lane> answered <header>: <label> (by <who>, via <client>)` when it names someone else (a host's agent answering for the owner, such as Studio's Manager in auto mode: `--answered-by "manager, auto mode"`), and `scope re-gate: <lane> answered <header>: <label> (via <client>)`, a claim for no one, when it passes nothing, so no reader takes another's choice for the owner's ruling (a malformed or empty `<who>` is refused, exit 1, nothing written; `--via` names the client only, never who chose) — then prints `lane-answer: <lane> <header> — <label> ⇒ lane-scope-decide <decision>` and `lane-scope-decide`'s own lines, and exits with its code (0 decided; 1 refused, nothing written — a label it does not offer, a lane no longer held, a serialized or clear one; 3 `BLOCKED` with no owner command). A `note` is not carried (a scope decision has no lane session to hand it to). The entry leaves the inbox once the decision is recorded.

**Stopped-lane entries (`tool_use_id: "no_pr_stop"`).** A lane whose run file parks `pause_reason: no_pr_stop` (its plan stopped on purpose with no PR, so it is never resumed), with no live process and no pending question of its own, is ONE entry (`stop-question.sh` `_lanes_stop_question`, the builder `lane-answer <lane> no_pr_stop` validates against): `header` `"AUT-NOPR"`, `options` `["Defer", "Drop"]`, `asked_at` when it stopped, and a `question` naming the lane, its item and what the stopped phase reported. `lane-answer <lane path> no_pr_stop --answer "<label>" --owner-command '<cmd>'` (or `--answers-file`, or stdin) runs `lane-scope-decide defer` (the item stays queued and is planned again as it is, possibly at once) or `drop` (checked off `# skipped:`), prints `lane-answer: <lane> AUT-NOPR — <label> ⇒ lane-scope-decide <decision>` and that command's own lines, and exits with its code (0 decided; 1 refused; 3 `BLOCKED` with no owner command). Once decided it records `no-PR stop: <lane> answered AUT-NOPR: <label> (via <client>)` on the coordinator run file: `owner answered` when the host passes `--answered-by owner`, `(by <who>, via <client>)` when it names another, and no claim either way when it passes nothing. A refused decision records no answer and the entry stays; a `note` is not carried. Nothing is decided without an answer: the entry stays, unchanged, until one is given, and leaves with the lane.

An unreadable question file (or one with no `questions` array) is ONE entry with `question: null, header: null, options: []` (the text view's `(question unreadable)` row). Each question fails on its own: one that is not an object is likewise ONE entry with `question: null, header: null, options: []` (its `asked_at` kept), a `question` or `header` that is not a string (a number, array or object) is `null` while the question's other fields are kept, an option that is not an object with a `label` is left out of `options`, and every other question, in that file or another lane's, is still listed. No lane table ⇒ `{"schema_version":1,"parent_run_id":null,"questions":[]}`, exit 0.

**Example** (`inbox.golden`: a scope-hold lane whose lane context cannot be read (no `lane.json`: an `AUT-OVERLAP` entry with no options), a call with two questions, an unreadable question file):

```json
{"schema_version":1,"parent_run_id":"automate-2026-11-03-100000","questions":[{"lane":"L2","tool_use_id":"scope_hold","question":"L2 is held before its Supervisor phase (scope_hold) and its lane context cannot be read: the owner decides with lane-scope-decide","asked_at":"2026-11-03T09:30:00Z","header":"AUT-OVERLAP","options":[],"multiSelect":false,"owner_only":[],"option_ids":[]},{"lane":"L1","tool_use_id":"toolu_a","question":"Which path?","asked_at":"2026-11-03T10:00:00Z","header":"Path","options":["A","B"],"multiSelect":false,"owner_only":[],"option_ids":[null,null]},{"lane":"L1","tool_use_id":"toolu_a","question":"Anything else?","asked_at":"2026-11-03T10:00:00Z","header":null,"options":[],"multiSelect":false,"owner_only":[],"option_ids":[]},{"lane":"L1","tool_use_id":"toolu_b","question":null,"asked_at":null,"header":null,"options":[],"multiSelect":false,"owner_only":[],"option_ids":[]}]}
```

A shape-malformed question file beside a readable lane (`inbox-malformed.golden`: L1's `toolu_s` asks `"questions":["not an object"]`, its `toolu_o` has options `["x",{"label":"Y"},7]`):

```json
{"schema_version":1,"parent_run_id":"automate-2026-11-03-110000","questions":[{"lane":"L1","tool_use_id":"toolu_s","question":null,"asked_at":"2026-11-03T11:00:00Z","header":null,"options":[],"multiSelect":false,"owner_only":[],"option_ids":[]},{"lane":"L1","tool_use_id":"toolu_o","question":"Plain options?","asked_at":"2026-11-03T11:01:00Z","header":"Opts","options":["Y"],"multiSelect":false,"owner_only":[],"option_ids":[null]},{"lane":"L2","tool_use_id":"toolu_r","question":"Ship it?","asked_at":"2026-11-03T11:02:00Z","header":"Ship","options":["Yes","No"],"multiSelect":false,"owner_only":[],"option_ids":[null,null]}]}
```

Non-string fields (`inbox-nonstring.golden`: questions `{"question":5,"header":["h"],"options":[{"label":"A"}]}`, `{"question":{"x":1},"header":{"a":1}}` and `{"question":"Kept?","header":7}`):

```json
{"schema_version":1,"parent_run_id":"automate-2026-11-03-120000","questions":[{"lane":"L1","tool_use_id":"toolu_n","question":null,"asked_at":"2026-11-03T12:00:00Z","header":null,"options":["A"],"multiSelect":false,"owner_only":[],"option_ids":[null]},{"lane":"L1","tool_use_id":"toolu_n","question":null,"asked_at":"2026-11-03T12:00:00Z","header":null,"options":[],"multiSelect":false,"owner_only":[],"option_ids":[]},{"lane":"L1","tool_use_id":"toolu_n","question":"Kept?","asked_at":"2026-11-03T12:00:00Z","header":null,"options":[],"multiSelect":false,"owner_only":[],"option_ids":[]}]}
```

### `--resources --json` — fleet readings

`{schema_version: 1, parent_run_id, latest, peak}`, read from `<primary>/.supervisor/automate/<parent_run_id>.fleet.log` and split exactly as the text view splits it.

| Key | Type | Meaning and null rule |
|---|---|---|
| `parent_run_id` | string \| null | The coordinator run id; `null` with no lane table |
| `latest` | object \| null | The last `fleet.log` line: `{ts, machine: {k: v}, lanes: {"L<n>": {k: v}}}`. `ts` is the line's first token. A key that matches the text view's lane-key test (`(^|[_.])L[0-9]+([_.]|$)`) goes under its `L<n>`, keeping its full key (`"L1": {"L1_rss": "200M"}`); every other key goes under `machine` |
| `peak` | object \| null | `{k: v}`, the text view's `peak:` line, computed by the same helper (`_lanes_resources_peak` in `status.sh`): for each key whose value starts with a number, the largest value over the whole log as awk compares them (`v + 0`, so `1e3` beats `2.5`) — same keys, same values |
| `reason` | string | Present only when `latest` and `peak` are `null`: `no fleet.log (<path>)` (no or empty log), `fleet.log unreadable (<path>)`, or `no lane table` |

**Values.** A value is a JSON number only when its text is a plain decimal: an optional `-`, then `0` or digits not starting with `0`, then an optional `.` and digits (`9`, `1.5`, `2.50`, `50.0`, `-3`). The rule reads the text, never how the installed jq prints a number, so a field has the same type on every jq. Every other value stays a string (`"200M"`, `"20%"`, `"unknown"`, `"1e3"`, `"007"`, `"nan"`, `"+4"`, `"1."`). The number is the same value on every jq, but jq 1.7 keeps the source digits (`2.50`) and jq 1.6 prints the shortest form (`2.5`); compare numbers by value, not by their printed text.

**Example** (`resources.golden`):

```json
{"schema_version":1,"parent_run_id":"automate-2026-11-03-100000","latest":{"ts":"2026-11-03T10:05:00Z","machine":{"load1":1.5,"mem":"unknown","cpus":8},"lanes":{"L1":{"L1_rss":"200M","L1_cpu":4},"L2":{"L2.cpu":3}}},"peak":{"load1":2.5,"mem":"20%","L1_rss":"200M","L1_cpu":5,"L2.cpu":9,"cpus":8}}
```

Values a plain-decimal reading gets wrong (`resources-sci.golden`: `load1=2.5 x=007 L1_c=1.5`, then `load1=1e3 x=5 L1_c=nan`; the text view prints `peak: load1=1e3 x=007 L1_c=1.5`):

```json
{"schema_version":1,"parent_run_id":"automate-2026-11-03-130000","latest":{"ts":"2026-11-03T13:05:00Z","machine":{"load1":"1e3","x":5},"lanes":{"L1":{"L1_c":"nan"}}},"peak":{"load1":"1e3","x":"007","L1_c":1.5}}
```

No `fleet.log` (`resources-none.golden`):

```json
{"schema_version":1,"parent_run_id":"automate-2026-11-02-100001","latest":null,"peak":null,"reason":"no fleet.log (<T>/sj/primary/.supervisor/automate/automate-2026-11-02-100001.fleet.log)"}
```
