## RUN_STEPS_JSON

The document `scripts/build-run-steps.sh --json` prints (cockpit report `run-steps`): the eight steps of an `/automate` run, in order, how each went over the runs in this checkout, and whether that is as expected under the rules in `docs/run-steps.json`. `scripts/run_steps.py`'s header is the code-level authority and names the record behind each outcome.

> **Not a hook-validated result block.** A script's stdout. No hook validates it, and nothing in a run reads it.

**Read-only and fail-SAFE.** It writes nothing, calls no model and always exits 0 with one valid object. A file it cannot read is skipped and counted in `coverage`.

**Unknown is never 0.** What was not recorded is a word (`no_data`, `unknown`) with `null` numbers beside it.

**Versioning.** `schema_version: 1`. A new key, answer or outcome word is additive (`schema-versioning.md`). A client must ignore keys it does not know.

**No content.** It holds counts, ids, dates and fixed words, plus the names of run files, items and PRs. It never holds the text of a finding, a question or a transcript.

| Key | Type | Meaning and null rule |
|---|---|---|
| `schema_version` | integer | Always `1` |
| `status` | string | `ok`, or `error` with `error` set, `rules` and `coverage` `null`, and empty `runs` and `steps` |
| `error` | string \| null | `python3_unavailable` or `report_failed` |
| `rules` | object | `{status, version, limits_are, min_runs}`. `status` is `ok` or `unreadable` (then every step has no rule). `limits_are: "judgement"` says the limits were chosen, not measured |
| `coverage` | object | How much was read: `run_files`, `run_files_without_dated_pick` (early files whose lines carry no time: their runs are not counted; the parent of parallel lanes is not one), `runs`, `sessions`, `sessions_without_transcript`, `measured_run_files` (the newest ones, whose time and tokens were read), `unreadable_run_files`, `unreadable_result_files`, `unreadable_transcripts`, `first_picked`, `last_picked` |
| `runs` | array | `{run_id, item, lane, pr, picked_at, record_id}`, oldest first. One run is one item picked in one run file; an item picked in a parallel lane counts in the lane only. `record_id` is the first 12 hex of the sha256 of the run's result record path below the state dir (`null` without one), the same in every checkout |
| `steps` | array | Always eight: `requirement`, `planning`, `plan_review`, `build`, `checks`, `self_review`, `pr_review`, `merge` |

### One step

| Key | Type | Meaning and null rule |
|---|---|---|
| `id`, `name`, `what_for` | string | `name` and `what_for` come from the rules file (`null` when it cannot be read) |
| `answer` | string | `as_expected`, `not_as_expected`, `not_enough_runs` (fewer judged runs than `min_runs`), `no_rule`, or `no_data` (no run left a record of this step) |
| `rule` | object \| null | `{expected, at_least, min_runs}`: at least this share of the judged runs must meet `expected` |
| `judged`, `met`, `share` | integer, integer \| null, number \| null | The runs the rule could judge, those that met it, and `met / judged` |
| `recorded` | integer | Runs that left a record of this step |
| `outcomes` | object | Runs per outcome (below). The first five are `null` when `recorded` is 0 |
| `repeats` | object | `{status, runs_with_record, runs_repeated, total}`. A step done twice in one run is one run and one repeat. For self-review a repeat is a fix round |
| `asked_owner` | object | `{status, runs_with_record, runs_that_asked, total}`: questions put to the owner in the step's own session, by question code. Checks, self-review, PR review and merge have no question code of their own, so they read `no_data` |
| `seconds` | object | `{status: recorded\|unknown, runs, median, total, includes}` over `runs` runs. `includes` names what the time also holds: other steps, or `owner_waits` |
| `tokens` | object | `{context, output}`, each `{status, runs, median, total}` |
| `runs` | array | The runs behind the row: `{run (index into the top-level runs), outcome, rule (met\|not_met\|not_judged), repeats, asked_owner, seconds, tokens}`. A run without a record is only counted |

**Outcomes:** `finished`, `failed`, `skipped` (the run says the step was skipped), `switched_off`, `waiting` (the PR is ready and waits for the owner), `in_progress`, `not_run` (the run ended before the step) and `no_data` (the step may have happened, and no record of it is left).

### Limits

- Time and tokens come from `read-token-ledger.sh --per-item --json` (`per-item-tokens-json.md`) for the newest 40 run files, fewer when the machine is slow; `runs` says how many counted. Plan review's time is read from its own transcripts, for every run that has them.
- Nothing records when the reading of the requirement, the checks or the merge began and ended, so their time and tokens read `unknown`. Reading the requirement is part of `planning`'s.
- "A question about what is meant" is a question asked under the code `LP-CLARIFY`. Design choices are asked under it too, so the count is on the high side. A run whose session asked a question without a code is not judged.
- Self-review has no question code in `docs/LANE_GATES.md`: it ends in a pass or an escalation and asks nothing. Any other `SUP-*` question of a build session, also one under a code that list does not have, counts under `build`.
- A run file keeps one result file, so of a run with several items only the last item's build, checks and self-review are on record. The earlier ones read `no_data`.
- A lane still working has its run file in its own clone, so it appears here after its close-out.
