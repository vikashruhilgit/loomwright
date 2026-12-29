<!-- bump: minor -->
feat(reports): show what PR review found after self-review passed, and how many review rounds each PR needed
Two read-only reports a host can show without scoring anything itself. `build-self-review-misses.sh` joins each run's
self-review and PR review results and says how often a pass was followed by a confirmed problem, per month, with
escalated runs, after-merge results and the ledger's own miss counts each shown apart. `build-review-rounds.sh` counts
rounds per PR and their causes from the review ledger, and says how many merged PRs have no record and how many rounds
have no known cause. In both, "did not run", "switched off", "no data" and "not enough runs" are words, never 0, and
each run has the same short id as in the feature scorecard. They read local files and git only: no network, no model
call and no change to any run. Published as `self-review-misses` and `review-rounds` in `capabilities.json`.
