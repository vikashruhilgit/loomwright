## REVIEW_ROUNDS_JSON

The one object `scripts/build-review-rounds.sh --json` prints: how many PR review rounds each change needed, what caused them, and how many merged PRs have no record at all. A host shows it as it is and scores nothing. Declared as the `review-rounds` report in `docs/cockpit.json`.

> **Not a hook-validated result block.** A script's stdout. No hook validates it.

**Read-only, fail-SAFE.** Exit 0 always. It reads the review ledger (`postmortem/results.jsonl`) and local git; no network, no model, no write.

**Versioning.** `schema_version: 1`. A new key is additive (`schema-versioning.md`); ignore keys you do not know.

**What a 0 means.** It was looked at and there were none. Otherwise a `state` says `no_data` or `not_enough_runs` (fewer than `rules.min_runs`: counts are given, averages and the most common cause are not) and the number is `null`. A merged PR with no ledger row counts under `merged.no_data`, never as 0 rounds.

**Which row counts.** Each PR once, by its newest row. A row named by a curation record is left out, as `read-postmortem.sh` does; its 180-day age limit is for planning hints and is not applied. `build-loop-evidence.sh` takes the highest count instead, so the two can differ only for the PRs in `records.prs_with_higher_earlier_count`.

| Key | Meaning |
|---|---|
| `status` | `ok` \| `no_data` (no PR on record) \| `unreadable`. When the report itself could not run, `schema_version` and `status` are the only keys |
| `project` | `owner/repo` in lower case, or `null` |
| `as_of`, `rules` | UTC time of the reading; `{min_runs}` |
| `history` | `{state, ref, newest_commit}`: the local history merged PRs were read from. Nothing is fetched, so a checkout that has not fetched shows fewer. It is a floor: a merge whose subject names no PR number is not seen |
| `records` | `{state, rows, prs, automatic, hand_made, not_merged_here, retracted_rows, unreadable_rows, other_project_rows, rows_without_pr, prs_with_higher_earlier_count}`. `not_merged_here`: PRs on record that the history does not show as merged |
| `merged` | `{state, prs, with_record, no_data, merged_in_group}`. `merged_in_group` PRs landed inside another PR; both are counted, as GitHub does |
| `rounds` | PR review rounds: `{state, prs, zero, one, two, three_or_more, total, average}` over every PR on record |
| `escalated` | `{state, prs, escalated, no_data}`: PRs whose PR review ended escalated. Only automatic rows say; the others are `no_data` |
| `self_review_rounds` | The same shape as `rounds` plus `no_data`. Shown apart; never add it to `rounds` |
| `causes` | `{state, rounds_with_cause, prs_with_cause, cause_unknown, by_cause, most_common, oldest, newest}`. `by_cause` holds the six causes of `postmortem-result.md`. An automatic row names none, so its rounds are `cause_unknown`. `most_common` is a list (a tie names each). `oldest` and `newest` date the rows that name a cause: old ones may not describe today |
| `by_month` | `[{month, merged, rounds, escalated, self_review_rounds, causes}]`, oldest first. The month is when the PR merged, else the date of its row. The months add up to the totals |
| `pr_list` | One `{id, run, item, pr, month, merged, rounds, self_rounds, escalated, automatic}` per PR on record. `run`, `item` and `id` are `null` for a row made by hand. `id` is the run's id in `self-review-misses-json.md`. A run of several items has one id, so count a PR once by `project` and `pr` |
| `merged_without_record` | The numbers of the merged PRs with no row |
