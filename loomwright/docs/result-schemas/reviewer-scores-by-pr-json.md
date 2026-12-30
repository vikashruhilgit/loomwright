## REVIEWER_SCORES_BY_PR_JSON

What `scripts/reviewer-score.sh prs <n>[,<n>…] --json [--root <dir>]` prints: what each of the two self-heal reviewers did on each PR asked for, so a client can show it beside the PR. The script's header is the authority for the records, where they are looked for and the counting; this page is the output contract. `capabilities.json` declares it as the `reviewer-scores-by-pr` report, and the host fills in `<prs>`: up to 100 PR numbers of this repository, joined with commas and no spaces.

> **Not a hook-validated result block.** This is a script's stdout. It is measurement only: nothing in the plugin gates, routes or switches a reviewer on or off from it.

**Fail-SAFE.** Exits 0, prints one JSON object on one line and writes nothing. Input that is not such a list, a missing `jq` or records that cannot be evaluated give `{"schema_version":1,"status":"unknown","reason":"<why>","prs":[]}`.

**Missing is never 0.** A figure nobody measured is the string `"unknown"`. A number is always a real count, `0` included.

**Versioning.** `schema_version: 1`. A new key is additive; a breaking change bumps it. A client ignores keys it does not know.

| Key | Type | Meaning |
|---|---|---|
| `schema_version` | integer | Always `1` |
| `status` | string | `ok` · `unknown` (see Fail-SAFE; only `reason` and an empty `prs` come with it) |
| `reason` | string or null | Why it is `unknown` |
| `unreadable_files`, `skipped_records` | integer | Files and lines left out |
| `same_problem` | object | `{rule, limit}`: how two findings are matched, and what that misses, as sentences to show |
| `notes` | string[] | Sentences to show with the figures |
| `prs` | array | One row per PR asked for, in that order, each once |

### `prs[]`

| Key | Type | Meaning |
|---|---|---|
| `pr` | integer | The PR number |
| `status` | string | `no_data` (nothing recorded) · `unknown` (nothing found, and some records could not be read) · `one_reviewer` (the second did not run) · `not_compared` (they never ran in the same round) · `added_problems` · `none_held` (it raised problems of its own, none of which held up and was fixed) · `added_nothing` |
| `line` | string | The status in a few words, for a folded row |
| `text` | string | The same as a plain sentence (no markdown), with the reason when the second reviewer did not run |
| `runs`, `rounds`, `rounds_both_ran` | integer or `"unknown"` | How many runs recorded this PR, their review rounds, and those where both ran |
| `reviewers` | array | The first reviewer, then the second; `[]` when nothing was found |

All runs recorded for one PR are read as one, so a problem that two of them saw counts once.

### `prs[].reviewers[]`

| Key | Type | Meaning |
|---|---|---|
| `role` | string | `first` or `second` |
| `providers` | array | `{provider, model}` of what ran, each a string or `"unknown"`; what was asked for when it never ran |
| `rounds_ran`, `rounds_did_not_run`, `did_not_run_reasons` | integer, integer, object | As in [reviewer-scores-json](reviewer-scores-json.md) |
| `raised`, `survived`, `refuted`, `not_checked`, `fixed` | integer or `"unknown"` | Problems over every round this reviewer ran |
| `only_this_reviewer`, `only_survived_and_fixed` | integer or `"unknown"` | Over rounds where both ran; `"unknown"` when there was none |
| `tokens`, `seconds` | object | `{total, rounds_known, rounds}` |

Records exist only for runs with the second reviewer switched on, so a PR built without it reads `no_data`.
