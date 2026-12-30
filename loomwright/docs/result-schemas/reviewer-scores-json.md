## REVIEWER_SCORES_JSON

What `scripts/reviewer-score.sh report --json [--root <dir>]` prints: both self-heal reviewers scored over every recorded run of this checkout and its parallel lanes, so the owner can see whether the second one helps. The script's header is the authority for the records it reads (`.supervisor/reviewer-scores/<run_id>.jsonl`), the counting rules and how a missing figure arises; this page is the output contract. `capabilities.json` declares it as the `reviewer-scores` report.

> **Not a hook-validated result block.** This is a script's stdout. It is measurement only: nothing in the plugin gates, routes or switches a reviewer on or off from it.

**Fail-SAFE.** Always exits 0, prints one JSON object on one line and writes nothing. When `jq` is missing or the records cannot be evaluated it prints `{"schema_version":1,"error":"<reason>"}`.

**Missing is never 0.** A figure nobody measured is the string `"unknown"`. A number is always a real count, `0` included.

**Versioning.** `schema_version: 1`. A new key is additive; a breaking change bumps it. A client ignores keys it does not know.

| Key | Type | Meaning |
|---|---|---|
| `schema_version` | integer | Always `1` |
| `status` | string | `ok` · `no_data` (nothing recorded) · `unreadable` (records exist, none could be read) |
| `setting` | string | `on` · `off` · `unknown`: this checkout's `.supervisor/config.json` `multi_voter_heal`. A single run's flag can override it, so records can exist while it reads `off` |
| `unreadable_files`, `skipped_records` | integer | Files and lines left out of every figure below |
| `same_problem` | object | `{rule, limit}`: how two findings are matched, and what that misses, as sentences to show |
| `notes` | string[] | Sentences to show with the figures, such as what `survived` does not prove |
| `runs`, `rounds` | object | `{recorded, both_ran, second_did_not_run}`; each `"unknown"` unless `status` is `ok`. A run counts as `second_did_not_run` when the second reviewer ran in none of its rounds |
| `verdict` | object | The second reviewer over all providers, below |
| `reviewers` | array | One row per reviewer, provider and model; `[]` unless `status` is `ok` |

### `verdict`

`{status, runs, min_runs, runs_with_added_problems, text}`. `status` is `no_data`, `not_enough_runs` (fewer than `min_runs` runs where both ran: no verdict, and `runs_with_added_problems` is `null`), `added_problems` (at least one problem that only the second reviewer raised, that survived the check and was fixed) or `added_nothing`. `text` is the sentence to show.

### `reviewers[]`

| Key | Type | Meaning |
|---|---|---|
| `role` | string | `first` (the reviewer that gates) or `second` |
| `provider`, `model` | string | What actually ran, or `"unknown"`. A provider that never ran is the one that was asked for |
| `runs` | integer | Runs with a round where both reviewers ran and this row held the seat. A run whose seat changed hands counts under the last one |
| `rounds_ran`, `rounds_did_not_run` | integer | Rounds this reviewer ran or did not run |
| `did_not_run_reasons` | object | `{<reason code>: <rounds>}` |
| `raised`, `survived`, `refuted`, `not_checked`, `fixed` | integer or `"unknown"` | Problems, each counted once per run. `survived`, `refuted` and `not_checked` are the other reviewer's verdict |
| `only_this_reviewer` | integer or `"unknown"` | Problems the other reviewer did not raise in the run |
| `only_survived_and_fixed` | integer or `"unknown"` | Those that also survived and were fixed. On the `second` row this is the main figure |
| `average_per_run` | object | The seven counts above, divided by `runs` |
| `tokens`, `seconds` | object | `{total, rounds_known, rounds}`: `total` is the sum over the `rounds_known` rounds that reported a figure, or `"unknown"` when none did |
| `verdict` | object | `second` rows only: the verdict for this provider and model alone, with the same minimum |

Counts, tokens and seconds cover only rounds where both reviewers ran; a row with `runs: 0` has `"unknown"` counts.
