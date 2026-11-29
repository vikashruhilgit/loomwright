<!-- bump: minor -->
`pr-claim.sh` counts a claim's `lease_until` only in the strict UTC form, and gains a `scope` probe
`loomwright/scripts/adapters/orca/pr-claim.sh` now counts a marker's `lease_until` only when it is exactly
`YYYY-MM-DDTHH:MM:SSZ` and a real UTC time: the epoch it parses to, formatted back, must give the same string
(the new jq def `lease_epoch_strict`, matching loomwright-orca#14). Impossible dates and times such as 30 February,
29 February 2027, hour 24 and second 60 no longer count. Neither do fractional seconds, offsets (including
`+00:00`), a lowercase `z`, a date without a time, a time without seconds, a leading space or RFC 1123 dates. The
old truncation of a `.<digits>Z` fraction is gone, so the parity fixture's `.123Z` case now reads as not counting.
GitHub's `created_at` keeps its lenient parse, since it only orders markers. Every lease the helper writes is
already in the strict form. The accepted and rejected values are listed in the new fixture
`fixtures/lease-until-vectors.json`, and `test-pr-claim.sh` runs each one through the marker reader. The new
`pr-claim.sh scope <pr_url>` subcommand runs only the helper's own scope check. It prints `in_scope`, or
`skipped reason=out_of_scope|gh_unavailable`, and exits 0; a bad URL exits 2. It makes no GitHub call and checks
no holder or lease, so the review drains can ask it rather than copy the `LOOMWRIGHT_CLAIM_OWNERS` rule.
