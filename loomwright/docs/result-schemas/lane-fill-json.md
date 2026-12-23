## LANE_FILL_JSON

The machine-readable output of `scripts/automate-lanes.sh lane-fill <parent_runfile> [--max N] --json`, published as the cockpit report `fill-plan` (`docs/cockpit.json`, args `lane-fill <runfile> --json`, `needs_input: ["runfile"]`; `docs/CAPABILITIES_CONTRACT.md` §"Cockpit"). It answers, for a parallel `/automate` run, "how many lanes run now, and why does each queued item not run": the lanes running against `--parallel N`, one row per free slot, and one row per unchecked `## Queue` item with its current reason. The code-level authority is the `lane-fill --json` paragraph in `scripts/automate-lanes.d/fill.sh`.

> **Not a hook-validated result block.** This is a script's stdout. No hook validates it.

**Computed now, never read from the record.** `lane-status --json`'s `fill` (`lane-status-json.md`) is the record of the run's last `lane-fill --write`: it goes stale as soon as a lane starts or stops without a fill being recorded. This report runs the same reading the record was made from (the run's `lane-status --json` document and `plan-waves --fill`, the planner's own rules) at the moment it is asked, and does not read `<run_id>.fill.json`.

**Read-only.** Nothing is written: not the run file, not `## Progress`, not the `<run_id>.fill.json` sidecar, not any lane's state. `--json` is refused (usage, exit 1) with `--write` or `--starts`.

**Fail-SAFE.** Exit 0 for every state. A run file that is refused (not found, not under `<primary>/.supervisor/automate/`, a lane's own run file, an unfilled `<runfile>` placeholder), an unreadable `--max` or `- parallel: N`, an unreadable lane-status document, or a planner reading that fails prints ONE object with `status: "unknown"`, a `reason`, empty `slots`/`items`/`counts`, and `running`/`max` only when they were read before the failure. A client must never read `unknown` as "nothing waiting".

**Versioning.** `schema_version: 1`. A new key, or a new `kind`, is additive and keeps the version (`schema-versioning.md`). A client must ignore keys it does not know and show an unknown `kind` by its `text`.

### The document

| Key | Type | Meaning and null rule |
|---|---|---|
| `schema_version` | integer | Always `1` |
| `status` | string | `ok`, or `unknown` (see Fail-SAFE) |
| `reason` | string \| null | Why the report is `unknown` (`refused — …`, `lane-status --json was unreadable`, `plan-waves --fill … failed: …`); `null` when `ok` |
| `parent_run_id` | string \| null | The coordinator run id; `null` when the run file was refused |
| `at` | string \| null | UTC ISO 8601 time the report was computed |
| `running` | integer \| null | K: lanes in state `running`, `created` or `answer_pending` (the same K as `fill.running`) |
| `max` | integer \| null | N: `--max`, else `## Run Config`'s `- parallel: N` |
| `occupied` | integer \| null | Lanes that hold a slot: every lane not `removed` or `abandoned`, running or not |
| `free` | integer \| null | `max - occupied`, never below 0 |
| `queued` | integer \| null | Unchecked `## Queue` items, the length of `items` |
| `line` | string \| null | The line `--write` would record, without its timestamp: `fill: running K of N lanes[ — slot 1: <text> (fixable: <fix>); …][ — <K> more wait: <short item> — <reason>; …]`. The tail is built from this report's own `items[]` rows (every queued item with no lane and no slot row, Queue order, at most 5 named and the rest counted as `; and <m> more (lane-fill --json lists every item)`), only when the fill had a free slot to plan (a paused run, or one under a hold, has none even when `free` is above 0) |
| `slots` | array | One row per slot that runs no lane, exactly as `--write` records it in `fill.slots` (`lane-status-json.md`): `{slot, kind, text, fixable, fix, item, lane, card}`. First each lane that holds a slot but is not running, in lane order, then each free slot |
| `items` | array | One row per unchecked `## Queue` item, in Queue order (below) |
| `counts` | object | Per `kind`, how many `items` rows carry it (`{"running": 3, "same_files": 7, "waiting_on_item": 6, …}`) |

### `items[]`

| Key | Type | Meaning |
|---|---|---|
| `item` | string | The Queue row as written (a trailing `# …` note dropped) |
| `lane` | string \| null | The item's own lane (`L<n>`), when it holds one |
| `kind` | string | Its current reason (below) |
| `text` | string | The reason in plain words, the same words a slot row uses for the same reason |
| `fixable` | boolean | `true` when a change or an owner action frees it now; `false` when it clears by itself |
| `fix` | string | What frees it |
| `companion_lane` | string \| null | The OTHER lane the reason names: the running lane it shares files with (`same_files`), its dependency's lane (`waiting_on_item`, `owner_card`), the lane a deferred item shared files with (`deferred`), the lane whose item has no Touches (`no_touches`) |
| `card` | string \| null | The unanswered question's id, when the reason is an owner card |

**`items[].kind`:** the `fill.slots[].kind` values, read per item, plus three:

- An item that holds a lane: `running` (the lane is `running`, `created` or `answer_pending`), else the lane's own slot reason — `hold`, `owner_card`, `closing`, `lane_parked`.
- An item with no lane, from the planner's fill against the lanes that hold slots: `not_started` (this fill would start it), `hold` (the usage budget held it back, or the run is paused or under a hold: nothing starts), `same_files`, `waiting_on_item`, `owner_card`, `deferred` (a scope re-gate's `Defer to next wave` while the lane it shared files with still holds its slot; `companion_lane` is that lane, the first when several do, and `text`/`fix` name them all), `no_touches`.
- An item the planner reached only after every slot was taken (its `full` reading): a second reading, `plan-waves --fill --each`, checks it on its own against the running items plus the items this fill starts, so its reason never names an item that would only start in that same reading. It reads `same_files` / `no_touches` from that reading, or **`no_free_slot`**: nothing but a free slot keeps it.
- **`unknown`**: a row the reader could not word (a lane-holding item with no lane row, a planner reason this reader does not know). Never a whole-report failure; show its `text`.

A paused run or a run under a hold gives `hold` to every item that would otherwise start (`not_started`, `no_free_slot`); an item with its own reason (a dependency, a shared file) keeps that reason, which still holds once the run resumes.

**Honest limits.** A same-files reason against an item "which starts in this fill" assumes that item does start; under a budget hold or a paused run it may not. Item paths containing a comma are read as two items by the planner's `--running` list (a limit shared with `lane-fill` itself). The report reads lane state through `lane-status --json`, so it is as current as that document.

### Example

`scripts/fixtures/lane-fill-json/live-shape.golden` (the `at` stamp normalised) is the report on a fixture shaped on run `automate-2026-12-17-202218`: L11 runs an item that declares `docs/ARCHITECTURE_CONTRACTS.md`, L12 is held for load, items that declare the same file read `same_files` with `companion_lane: "L11"`, items waiting on L11's or another unmerged item read `waiting_on_item`. Test: `scripts/test-automate-lanes.sh` part `20-lane-fill` (legs LJ).
