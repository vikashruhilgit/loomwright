## SELF_REVIEW_MISSES_JSON

The one object `scripts/build-self-review-misses.sh --json` prints: for every run of a checkout, what self-review decided and what PR review then confirmed. A host shows it as it is and scores nothing. Declared as the `self-review-misses` report in `docs/cockpit.json`.

> **Not a hook-validated result block.** A script's stdout. No hook validates it.

**Read-only, fail-SAFE.** Exit 0 always. It reads `automate/*.supervisor-result.md`, `automate/*.review-heal-result.md`, the review ledger (`postmortem/results.jsonl`) and local git; no network, no model, no write. It takes seconds to about a minute: nearly all of it is `outcome-label.sh`.

**Versioning.** `schema_version: 1`. A new key is additive (`schema-versioning.md`); ignore keys you do not know.

**What a 0 means.** It was looked at and there were none. Anything else is a word in a `state` (or a count of its own) with the number `null`: `no_data` (no record), `not_run` (there is a record and it did not run), `switched_off` (the run finished with self-review skipped on purpose), `not_enough_runs` (fewer than `rules.min_runs`: counts are given, shares are not).

**"Confirmed" is PR review's own judgement** (`findings_validated` above 0). It does not prove the problem was real, or that it was there when self-review looked: a later push can add one.

| Key | Meaning |
|---|---|
| `status` | `ok` \| `no_data` (no run on record) \| `unreadable`. When the report itself could not run, `schema_version` and `status` are the only keys |
| `project` | `owner/repo` in lower case, or `null` when neither the remote nor the ledger names one |
| `as_of` | UTC time of the reading |
| `rules` | `{min_runs, after_merge_days}` |
| `runs` | `{self_review_results, both_results, no_pr_review, no_self_review, unmatched, unreadable_files, prs_results_not_kept}`. `unmatched`: the two results of one run do not name the same PR, so they are not joined. `prs_results_not_kept`: PRs with an automatic ledger row but no result file; a run of several items keeps only its last result. `null` when there is no readable ledger |
| `self_review` | Runs per outcome: `pass`, `escalated`, `not_run`, `switched_off`, `not_finished` |
| `passed` | Self-review said pass. `meaning: "missed_by_self_review"`. The leading figure |
| `escalated` | Self-review ended `ESCALATED`: problems it knew of. `meaning: "known_leftovers"`. Never a miss |
| `ledger` | `{hand_made, automatic}`, each `{state, prs, prs_with_miss, misses}`: the ledger's own `self_heal_misses`, each PR once by its newest row. The two count different things. Never add them to each other or to the figures above |
| `by_month` | `[{month, passed, escalated}]`, oldest first, by the date in the run id. The months add up to the totals. `month: null` when the id has no date |
| `run_list` | One row per run with a self-review result |

**`passed` and `escalated`:** `{state, runs, no_data, not_run, runs_with_later_problem, share_percent, problems_confirmed, problems_fixed, after_merge}`. `runs` is the number behind every figure: runs of this outcome with a PR review count. `no_data` and `not_run` are the runs left out. In `by_month` there is no `after_merge`.

**`after_merge`:** `{state, settled, reverted, followed_by_fix, neither, pending, no_data, limit}` from `outcome-label.sh`. `pending` is still inside `after_merge_days` and is not a good result. `state` is `pending` when nothing has settled yet. `no_data` says why a PR has no answer: `merged_in_group` (landed inside another PR, so later commits cannot be tied to it), `not_merged_here` (not found on the base branch), `not_checked` (the time limit was reached), `unknown` (`outcome-label.sh` could not tell), `no_history` (no git history).

**A `run_list` row:** `{id, run, item, pr, month, self_review, pr_review, confirmed, fixed, after_merge}`. `pr_review` is `ran` \| `no_data` \| `not_run` \| `unmatched` \| `unreadable`. `item` is the run's task id. `id` is the first 12 hex of the sha256 of the record's path below the state folder, the same id `build-feature-scorecard.sh` gives that record, so one run has one id in every checkout of a repo: count an id once. `id` is always set. `run` or `item` prints as `null` when its name is not a plain word.
