## PER_ITEM_TOKENS_JSON

The document `scripts/read-token-ledger.sh --per-item <run file | run id> --json` prints: the per-item token table of one `/automate` run as ONE JSON object, so a report or a host can read it. The windows, the de-duplication and the numbers are the table's own (`docs/OBSERVABILITY.md` §"Per-item `/automate` cost"); the script's header is the code-level authority.

> **Not a hook-validated result block.** A script's stdout. No hook validates it.

**Fail-SAFE.** Exit 0 and one valid object on every reading. Exit 1 only on a usage error (`--json` outside `--per-item`, or with `--call-mix`). It writes nothing but its own temp dir. Reasons are also named on stderr, as for the table.

**Unknown is never 0.** A number that could not be read is `null`, and the `status` beside it says why in a word.

**Versioning.** `schema_version: 1`. A new key or a new `status` word is additive (`schema-versioning.md`). A client must ignore keys it does not know and treat an unknown `status` as "no numbers".

| Key | Type | Meaning and null rule |
|---|---|---|
| `schema_version` | integer | Always `1` |
| `status` | string | `ok`, or `error` with `error` set and `items: []` |
| `error` | string \| null | `run_file_unreadable`, `jq_unavailable`, `tmpdir_unavailable`, `run_root_unreadable` or `report_failed` |
| `run_id` | string \| null | The run file's name without `.md` |
| `items` | array | One object per item: every `## Queue` item, any picked item the Queue lacks, and each lane root's items |

### One item

| Key | Type | Meaning and null rule |
|---|---|---|
| `item` | string | The item as the run file names it |
| `lane` | string \| null | `L<n>` when the item came from a lane's `--root` |
| `status` | string | `recorded`; `not_recorded` (no usable window), `not_picked`, `picked_in_lane`, `no_transcripts`, `no_usage_in_window`, `phase_timing_unavailable`. Only `recorded` carries numbers |
| `picked_in_lane` | string \| null | The lane run that holds the figures, when `status` is `picked_in_lane` |
| `start`, `end` | string \| null | The item's window, UTC ISO 8601 |
| `window_note` | string \| null | Set when the window does not end at the first park |
| `wall_seconds` | integer \| null | Pick to first park; `null` when either is missing |
| `tokens` | object \| null | See below |
| `phases` | array | See below; `[]` unless `status` is `recorded` |
| `sessions` | array | The session ids tried, in order |
| `transcripts` | integer | How many transcript files were read |
| `logs` | string \| null | Where the item's session logs were found: `checkout`, `run_checkout`, `host_state`, `lane_copy` or `none` (`run_sessions.py` header); `null` when that was not looked up |

**One difference from the table.** A run writes its session logs beside its run file, so a run that worked in another checkout or a parallel lane left them elsewhere. The table reads the root's own logs only and prints `not recorded` for Build and Phase 4.5 there. `--json` reads them where `logs` says they are, so it can hold figures the table does not.

### One phase

`{step, status, start, end, wall_seconds, tokens}`. `step` is `launch_pad`, `build`, `phase_4_5`, `phase_4_5_iteration` (with `n`), `phase_4_5_wrap_up`, `drain` (with `n`, `result` `READY`\|`ESCALATED`\|`superseded_by_merge`\|null, and `fix_now`) or `decide`. `status` is `recorded`, `no_usage` (a known window with no usage in it: times but `tokens: null`) or `not_recorded` (a missing or inverted boundary: every number `null`). The iteration and wrap-up rows are parts of `phase_4_5`, so never add them to it. Phases need not add up to the item.

### `tokens`

`{context, context_main, output, output_main, turns_main, peak_context_main, calls, calls_main, by_agent_type}`: integers, main thread plus subagents, with the main thread's part in the `_main` keys. `peak_context_main` is `null` when the main thread made no call. `by_agent_type` is `[{agent_type, context, output}]`, subagents only, largest context first.
