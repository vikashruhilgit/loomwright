# Evidence — `merge-verdict` judges a real PR head without merging, Validation 4 (running system, read-only)

One live run of `automate-helpers.sh merge-verdict` (this branch's copy) against the one open PR on
`vikashruhilgit/loomwright`, PR #1266 (base `main`, head `f9f241b2053ddc5750904086303ea8851f201079`), run
2026-12-21T22:27Z UTC with gh 2.102.0 as the authenticated `gh` account. The PR has no `/automate` drain behind it, so
no `--ctx` was given: it stands in for a Judge winner.

How it was run, without touching the branch checkout's tree or branch:

```
$ CO="$(mktemp -d)"; WR="$(mktemp -d)"            # throwaway checkout dir; gh wrapper dir
$ cat "$WR/gh"                                     # logs argv, then execs the real gh
#!/bin/bash
{ printf 'gh'; for a in "$@"; do printf ' %q' "$a"; done; printf '\n'; } >> "$WR/argv.log"
exec /opt/homebrew/bin/gh "$@"
$ git worktree add --detach "$CO/co" f9f241b2053ddc5750904086303ea8851f201079
$ PATH="$WR:$PATH" bash loomwright/scripts/automate-helpers.sh merge-verdict \
    https://github.com/vikashruhilgit/loomwright/pull/1266 --root "$CO/co" >"$WR/out.json" 2>"$WR/err.txt"; echo "rc=$?"
rc=0
$ git -C "$CO/co" rev-parse HEAD                   # before and after the run
f9f241b2053ddc5750904086303ea8851f201079
f9f241b2053ddc5750904086303ea8851f201079
$ git -C "$CO/co" status --porcelain -uall | wc -l # before and after the run
0
0
$ git worktree remove --force "$CO/co"; git worktree list   # back to the one branch checkout
```

The wrapper is prepended to `PATH`, so every `gh` call the verdict makes reaches it, the ones made by the sibling
scripts it reads (`classify-risk.sh`, `rules-gate-verdict.sh`, `automate-lanes.sh merge-overlap`) included.

What the output shows: every drain-backed condition (`cond1_drain`, `cond1b_termination`, `cond1c_ci_untrusted`,
`cond1_drain_crosscheck`, `cond2_ready_sha`, `cond5_rubric`) is `not_run` with the `no_owned_drain` reason; every live
condition was judged; `would_merge` is `false`; and `park_reason` is the first live failure in gate order, condition
6's `high_risk_diff` (the PR edits `loomwright/hooks/hooks.json`). The argv log holds read calls only, by the
definition in the schema doc's §"Read-only contract" (`loomwright/docs/result-schemas/trusted-merge-verdict.md`):
`gh pr view`; `gh api` REST paths with no method (GET) or `--method GET` and no `-f` / `-F` field; and one
`gh api graphql` call whose `-f query=` carries a `query` and no `mutation` (its `-F` fields are GraphQL variables).
No `gh pr merge`, no writing `gh pr` subcommand, no other POST. The run ended rc 0.

Verdict: PASS for 05-gate-verdict-mode-judges-any-pr-head-without-merging Validation 4

## 1. stdout — the full `TRUSTED_MERGE_VERDICT` object

```json
{
  "schema_version": 1,
  "pr_url": "https://github.com/vikashruhilgit/loomwright/pull/1266",
  "head_sha": "f9f241b2053ddc5750904086303ea8851f201079",
  "base": "main",
  "ts": "2026-12-21T22:27:10Z",
  "would_merge": false,
  "park_reason": "high_risk_diff (content: 2 changed line(s) matched *token*; content: 2 changed line(s) matched orchestration; path: loomwright/hooks/hooks.json matched hooks/)",
  "conditions": [
    {
      "id": "ctx_refusal",
      "status": "not_applicable",
      "reason": "no --ctx given: no ctx key to refuse"
    },
    {
      "id": "profile_merge",
      "status": "pass",
      "reason": null
    },
    {
      "id": "cond1_drain",
      "status": "not_run",
      "reason": "no_owned_drain (no --ctx given: this condition reads the owned drain's ctx)"
    },
    {
      "id": "cond1b_termination",
      "status": "not_run",
      "reason": "no_owned_drain (no --ctx given: this condition reads the owned drain's ctx)"
    },
    {
      "id": "cond1c_ci_untrusted",
      "status": "not_run",
      "reason": "no_owned_drain (no --ctx given: this condition reads the owned drain's ctx)"
    },
    {
      "id": "cond1_drain_crosscheck",
      "status": "not_run",
      "reason": "no_owned_drain (no --ctx given: this condition reads the owned drain's ctx)"
    },
    {
      "id": "cond2_ready_sha",
      "status": "not_run",
      "reason": "no_owned_drain (no --ctx given: this condition reads the owned drain's ctx)"
    },
    {
      "id": "cond2_base",
      "status": "pass",
      "reason": null
    },
    {
      "id": "cond3_review_decision",
      "status": "pass",
      "reason": null
    },
    {
      "id": "cond3_threads",
      "status": "pass",
      "reason": null
    },
    {
      "id": "cond3b_required_reviews",
      "status": "pass",
      "reason": null
    },
    {
      "id": "cond4_protection",
      "status": "pass",
      "reason": null
    },
    {
      "id": "cond5_checks",
      "status": "pass",
      "reason": null
    },
    {
      "id": "cond5_rubric",
      "status": "not_run",
      "reason": "no_owned_drain (no --ctx given: this condition reads the owned drain's ctx)"
    },
    {
      "id": "cond6_risk",
      "status": "fail",
      "reason": "high_risk_diff (content: 2 changed line(s) matched *token*; content: 2 changed line(s) matched orchestration; path: loomwright/hooks/hooks.json matched hooks/)"
    },
    {
      "id": "cond7_rules",
      "status": "pass",
      "reason": null
    },
    {
      "id": "cond8_merge_overlap",
      "status": "pass",
      "reason": null
    },
    {
      "id": "cond9_base_current",
      "status": "pass",
      "reason": null
    }
  ],
  "flags": [
    "RepositoryAdmin:admins:always"
  ],
  "verify": {
    "status": "not_run",
    "run_dir": null,
    "counts_row": null
  }
}
```

## 2. stderr

```
FLAG: bypass_actor RepositoryAdmin:admins:always
```

The `FLAG:` line is condition 4's bypass-actor notice; the same name is in `flags`. Condition 4 still reads `pass`:
`RepositoryAdmin:admins:always` is the classic protection's `enforce_admins.enabled: false` admin bypass, a human
actor, which `gate-ruleset-bypass.sh` puts in `RSB_FLAGS` and never in `RSB_PARK`.

## 3. The logged `gh` argv (every call, in order)

```
gh pr view https://github.com/vikashruhilgit/loomwright/pull/1266 --json headRefOid\,baseRefName\,statusCheckRollup
gh pr view https://github.com/vikashruhilgit/loomwright/pull/1266 --json reviewDecision
gh api graphql -f $'query=\n  query($owner:String!,$repo:String!,$number:Int!){\n    repository(owner:$owner,name:$repo){\n      pullRequest(number:$number){\n        reviewThreads(first:100){\n          pageInfo{ hasNextPage }\n          nodes{ isResolved comments(first:1){ nodes{ author{ login __typename } } } }\n        }\n      }\n    }\n  }' -F owner=vikashruhilgit -F repo=loomwright -F number=1266
gh api repos/vikashruhilgit/loomwright/branches/main/protection
gh api --method GET repos/vikashruhilgit/loomwright/rules/branches/main\?per_page=100 --paginate
gh api --method GET repos/vikashruhilgit/loomwright/rulesets/12578391
gh api repos/vikashruhilgit/loomwright/pulls/1266 --jq \[.base.ref\,\ .state\]\ \|\ @tsv
gh api --paginate repos/vikashruhilgit/loomwright/pulls/1266/files --jq .\[\]\ \|\ .filename\,\ \(.previous_filename\ //\ empty\)
gh api repos/vikashruhilgit/loomwright/compare/main...f9f241b2053ddc5750904086303ea8851f201079
```
