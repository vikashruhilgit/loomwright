<!-- bump: minor -->
`/review-pr` drains take, renew and release the PR claim, and stand down when someone else holds it
Every `/review-pr` run now holds the CLAIM.md v1 PR claim while it works a PR, through `pr-claim.sh`. The
`--until-mergeable` driver (`review-heal-next-step.sh`) asks `pr-claim.sh scope` first. Out of scope (the repo
owner is not in `LOOMWRIGHT_CLAIM_OWNERS`, or there is no `gh`) the run is unchanged apart from one
`claim: skipped_<reason>` result line. In scope it resolves the holder once (`--claim-holder`, else the session's
`LOOMWRIGHT_CLAIM_HOLDER`), checks the session carries it, and takes the claim before any round. Another holder's
live claim ends the run `ESCALATED` `claimed` with nothing pushed or posted. An unreadable claim ends it
`claim_unreadable`, and a session without the holder ends it `claim_holder_not_in_session` before any claim read
or write. While it holds the claim, every call that advances a step renews it when under half the lease is
left, and a full renew runs right before each fix worker. The fix worker runs `pr-claim.sh assert` immediately
before its push. A lost claim ends the run `claim_lost`, and the run releases the claim once at its end. Under
the new `--claim-outer` flag, for a caller that already holds the claim, the run never releases it. The new
result field `claim` records the outcome in both schema versions. None of the four claim exits posts a PR
comment. The detached dispatch (`dispatch-pr-review.sh`) generates one holder per dispatch and puts it in the
runner's env. The runner forwards it as `--claim-holder`, and the allowlist gains exactly seven
`scripts/adapters/pr-claim.sh` rules, each anchored to the plugin's own path: `assert`, `scope`, `holder`,
`session-check`, `take`, `renew-if-due` and `release`. Any other subcommand, a same-named script at another
path, and raw `gh api` stay denied. That path is a vendor-neutral entry point that runs the adapter's
helper, so core code and prompts name no vendor directory. A new drain run over a finished one never takes the
finished run's holder. The default `/review-pr` loop follows the same rules in `skills/review-heal/SKILL.md`
Step 1 and Step 2.
