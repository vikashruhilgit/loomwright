# Evidence — `merge-verdict --replay` judges a real merged PR head, Validation 4 (running system, read-only)

One live run of `automate-helpers.sh merge-verdict --replay` (this branch's copy) against a real merged PR on
`vikashruhilgit/loomwright`: PR #1281 (base `main`, final head `bd24a2e9668b2c69396d713fce08854c3b7003a8`, merged by the
merge commit `85ae3ca0c016499f88995125f3d08445f863fbdc`), read 2026-12-22T13:24Z UTC with gh 2.102.0 as the
authenticated `gh` account. PR #1281 was merged with a merge commit, so `origin/main` after the merge already holds
its head: the case the replay base (the merge commit's first parent) exists for.

How it was run, in a throwaway local clone under a temp dir (never the branch checkout), with `CI` and
`GITHUB_ACTIONS` unset and a `gh` wrapper ahead of the real one that logs every call's argv:

```
$ T="$(mktemp -d)"; mkdir -p "$T/wr"
$ cat "$T/wr/gh"                                   # logs argv, then execs the real gh
#!/bin/bash
{ printf 'gh'; for a in "$@"; do printf ' %q' "$a"; done; printf '\n'; } >> "$(dirname "$0")/argv.log"
exec /opt/homebrew/bin/gh "$@"
$ git clone -q --no-checkout <branch checkout> "$T/clone"
$ git -C "$T/clone" checkout -q --detach bd24a2e9668b2c69396d713fce08854c3b7003a8
$ git -C "$T/clone" symbolic-ref refs/remotes/origin/HEAD refs/remotes/origin/main   # the clone names its base
$ env -u CI -u GITHUB_ACTIONS PATH="$T/wr:$PATH" bash loomwright/scripts/automate-helpers.sh merge-verdict \
    https://github.com/vikashruhilgit/loomwright/pull/1281 --replay --root "$T/clone" >"$T/out.json" 2>"$T/err.txt"; echo "rc=$?"
rc=0
```

What the output shows: one valid object with `mode: "replay"`. The two `sha_fixed` conditions were run and scored:
`cond2_base` pass, and `cond6_risk` pass, judged against `replay_base` `5a833cb62b3a581cbf0e5831379f53e379c65c32` (the
merge commit's first parent, as the clone resolves `85ae3ca0…^1`). Every other condition is `not_replayable` with its
`_GE_REPLAY_CLASS` reason. Condition 3 as it really reads on this repo: `cond3_review_decision` is `not_replayable`
(`post_merge_review_state`) and stays unscored, and its `observed_now` is today's post-merge read, `pass`, from a
`reviewDecision` of `""` (captured in §1). `""` means no review decision is required (`none`). It is not an approval.
No post-merge approval can show here: loomwright's `main` requires 0 approving reviews, and every merged PR in a
`--limit 1000` list (all 842 of them) reads `reviewDecision` `""`, none `APPROVED` (§5). This is the owner-ruled reading
of AC18 ("show what is there"): AC18's "showing the post-merge approval" is met by showing condition 3's real
`observed_now`, the empty review decision, and its `not_replayable` status. The other read-only observed conditions (threads, required reviews, protection,
checks, rules) are in `observed_now` too and none of them is scored. `replay_conclusion` is `would_pass`,
`would_merge` is `false`, `park_reason` is `null`. The argv log holds read calls only, by the definition in
`loomwright/docs/result-schemas/trusted-merge-verdict.md` §"Read-only contract": the merge-facts `gh pr view`, two more
`gh pr view` reads, REST paths with no method (GET) or `--method GET` and no `-f` / `-F` field, and one `gh api graphql`
whose `-f query=` carries a `query` and no `mutation` (its `-F` fields are GraphQL variables). No `gh pr merge`, no
writing `gh pr` subcommand, no fetch. The clone's HEAD, `git status` and `git for-each-ref` are byte-identical before
and after the run.

Verdict: PASS for 12-merge-verdict-replay-mode-judges-a-merged-pr-head Validation 4

## 1. The merge-facts read (the Assumptions capture)

```
$ gh pr view https://github.com/vikashruhilgit/loomwright/pull/1281 --json state,mergedAt,mergeCommit,headRefOid,baseRefName
{"baseRefName":"main","headRefOid":"bd24a2e9668b2c69396d713fce08854c3b7003a8","mergeCommit":{"oid":"85ae3ca0c016499f88995125f3d08445f863fbdc"},"mergedAt":"2026-12-22T12:40:56Z","state":"MERGED"}
$ gh pr view https://github.com/vikashruhilgit/loomwright/pull/1281 --json reviewDecision    # condition 3's post-merge read
{"reviewDecision":""}
```

For the record, the classifier's own answer on the replay range (`classify-risk.sh <replay_base> <head> --root <clone>
--owner-policy`), and the three files that range changes:

```
{"high_risk":false,"reasons":[],"changed_files":3,"changed_lines":38,"source":"classify-risk.sh","policy":"builtin"}
changelog.d/guard-finalize-dangling-option.md
loomwright/scripts/guard-finalize-publish.sh
loomwright/scripts/test-guard-finalize-publish.sh
```

## 2. stdout — the full `TRUSTED_MERGE_VERDICT` replay object

```json
{
  "schema_version": 1,
  "mode": "replay",
  "pr_url": "https://github.com/vikashruhilgit/loomwright/pull/1281",
  "head_sha": "bd24a2e9668b2c69396d713fce08854c3b7003a8",
  "base": "main",
  "ts": "2026-12-22T13:24:40Z",
  "merged_at": "2026-12-22T12:40:56Z",
  "merge_commit_sha": "85ae3ca0c016499f88995125f3d08445f863fbdc",
  "replay_base": "5a833cb62b3a581cbf0e5831379f53e379c65c32",
  "replay_conclusion": "would_pass",
  "replay_reason": null,
  "would_merge": false,
  "park_reason": null,
  "conditions": [
    {
      "id": "ctx_refusal",
      "status": "not_replayable",
      "reason": "no_ctx_in_replay",
      "replay_class": "live_state",
      "observed_now": null
    },
    {
      "id": "profile_merge",
      "status": "not_replayable",
      "reason": "profile_read_today",
      "replay_class": "live_state",
      "observed_now": null
    },
    {
      "id": "cond1_drain",
      "status": "not_replayable",
      "reason": "owned_drain_state",
      "replay_class": "live_state",
      "observed_now": null
    },
    {
      "id": "cond1b_termination",
      "status": "not_replayable",
      "reason": "owned_drain_state",
      "replay_class": "live_state",
      "observed_now": null
    },
    {
      "id": "cond1c_ci_untrusted",
      "status": "not_replayable",
      "reason": "owned_drain_state",
      "replay_class": "live_state",
      "observed_now": null
    },
    {
      "id": "cond1_drain_crosscheck",
      "status": "not_replayable",
      "reason": "owned_drain_state",
      "replay_class": "live_state",
      "observed_now": null
    },
    {
      "id": "cond2_ready_sha",
      "status": "not_replayable",
      "reason": "owned_drain_state",
      "replay_class": "live_state",
      "observed_now": null
    },
    {
      "id": "cond2_base",
      "status": "pass",
      "reason": null,
      "replay_class": "sha_fixed",
      "observed_now": null
    },
    {
      "id": "cond3_review_decision",
      "status": "not_replayable",
      "reason": "post_merge_review_state",
      "replay_class": "live_state",
      "observed_now": {
        "status": "pass",
        "reason": null
      }
    },
    {
      "id": "cond3_threads",
      "status": "not_replayable",
      "reason": "post_merge_review_state",
      "replay_class": "live_state",
      "observed_now": {
        "status": "pass",
        "reason": null
      }
    },
    {
      "id": "cond3b_required_reviews",
      "status": "not_replayable",
      "reason": "post_merge_review_state",
      "replay_class": "live_state",
      "observed_now": {
        "status": "pass",
        "reason": null
      }
    },
    {
      "id": "cond4_protection",
      "status": "not_replayable",
      "reason": "protection_read_today",
      "replay_class": "live_state",
      "observed_now": {
        "status": "pass",
        "reason": null
      }
    },
    {
      "id": "cond5_checks",
      "status": "not_replayable",
      "reason": "required_checks_read_today",
      "replay_class": "live_state",
      "observed_now": {
        "status": "pass",
        "reason": null
      }
    },
    {
      "id": "cond5_rubric",
      "status": "not_replayable",
      "reason": "owned_drain_state",
      "replay_class": "live_state",
      "observed_now": null
    },
    {
      "id": "cond6_risk",
      "status": "pass",
      "reason": null,
      "replay_class": "sha_fixed",
      "observed_now": null
    },
    {
      "id": "cond7_rules",
      "status": "not_replayable",
      "reason": "machine_local_rules_stamp",
      "replay_class": "live_state",
      "observed_now": {
        "status": "pass",
        "reason": null
      }
    },
    {
      "id": "cond8_merge_overlap",
      "status": "not_replayable",
      "reason": "live_wave_state",
      "replay_class": "live_state",
      "observed_now": null
    },
    {
      "id": "cond9_base_current",
      "status": "not_replayable",
      "reason": "base_read_today",
      "replay_class": "live_state",
      "observed_now": null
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

stderr carried one line, condition 4's bypass-actor flag (the same name is in `flags`):

```
FLAG: bypass_actor RepositoryAdmin:admins:always
```

## 3. The `gh` wrapper's argv log

```
gh pr view https://github.com/vikashruhilgit/loomwright/pull/1281 --json state\,mergedAt\,mergeCommit\,headRefOid\,baseRefName
gh pr view https://github.com/vikashruhilgit/loomwright/pull/1281 --json headRefOid\,baseRefName\,statusCheckRollup
gh pr view https://github.com/vikashruhilgit/loomwright/pull/1281 --json reviewDecision
gh api graphql -f $'query=\n  query($owner:String!,$repo:String!,$number:Int!){\n    repository(owner:$owner,name:$repo){\n      pullRequest(number:$number){\n        reviewThreads(first:100){\n          pageInfo{ hasNextPage }\n          nodes{ isResolved comments(first:1){ nodes{ author{ login __typename } } } }\n        }\n      }\n    }\n  }' -F owner=vikashruhilgit -F repo=loomwright -F number=1281
gh api repos/vikashruhilgit/loomwright/branches/main/protection
gh api --method GET repos/vikashruhilgit/loomwright/rules/branches/main\?per_page=100 --paginate
gh api --method GET repos/vikashruhilgit/loomwright/rulesets/12578391
```

## 4. The clone before and after the run (HEAD, `git status --porcelain -uall | wc -l`, `git for-each-ref`)

Before:

```
bd24a2e9668b2c69396d713fce08854c3b7003a8
0
85ae3ca0c016499f88995125f3d08445f863fbdc commit	refs/heads/feature/merge-verdict-replay-mode
5a833cb62b3a581cbf0e5831379f53e379c65c32 commit	refs/remotes/origin/HEAD
85ae3ca0c016499f88995125f3d08445f863fbdc commit	refs/remotes/origin/feature/merge-verdict-replay-mode
5a833cb62b3a581cbf0e5831379f53e379c65c32 commit	refs/remotes/origin/main
4951d864ad493d477d1cdf839b9d6980665b094a commit	refs/tags/pre-qa-removal
1deae235f8c94dcab36fb3a43af4c9b179f088ed tag	refs/tags/v18.2.0
c2b91ee55c2d5b56d164b7a19320575b03e70c76 tag	refs/tags/v18.3.0
```

After (byte-identical, `cmp` exit 0):

```
bd24a2e9668b2c69396d713fce08854c3b7003a8
0
85ae3ca0c016499f88995125f3d08445f863fbdc commit	refs/heads/feature/merge-verdict-replay-mode
5a833cb62b3a581cbf0e5831379f53e379c65c32 commit	refs/remotes/origin/HEAD
85ae3ca0c016499f88995125f3d08445f863fbdc commit	refs/remotes/origin/feature/merge-verdict-replay-mode
5a833cb62b3a581cbf0e5831379f53e379c65c32 commit	refs/remotes/origin/main
4951d864ad493d477d1cdf839b9d6980665b094a commit	refs/tags/pre-qa-removal
1deae235f8c94dcab36fb3a43af4c9b179f088ed tag	refs/tags/v18.2.0
c2b91ee55c2d5b56d164b7a19320575b03e70c76 tag	refs/tags/v18.3.0
```

## 5. Why no replayed PR here shows a post-merge APPROVED (honest limit of this evidence)

AC18 as worded asks for condition 3's `observed_now` to show the post-merge approval. On this repo no merged PR has
one, so a live run cannot show it. The owner ruled "show what is there": this file shows condition 3 as it reads,
`observed_now` from `reviewDecision` `""` with the condition `not_replayable` and unscored, plus the reason below.
Read 2026-12-22T14:51Z UTC, GET only, `CI` / `GITHUB_ACTIONS` unset:

```
$ gh pr list --repo vikashruhilgit/loomwright --state merged --json number,reviewDecision --limit 1000 \
    | jq -c 'group_by(.reviewDecision) | map({d: .[0].reviewDecision, n: length})'
[{"d":"","n":842}]
$ gh pr list --repo vikashruhilgit/loomwright --state merged --json number,latestReviews --limit 200 \
    | jq -c '[.[] | select([.latestReviews[]? | select(.state == "APPROVED")] | length > 0) | .number]'
[]
$ gh api repos/vikashruhilgit/loomwright/branches/main/protection \
    | jq -c '{n: .required_pull_request_reviews.required_approving_review_count, checks: .required_status_checks.contexts}'
{"n":0,"checks":["ci"]}
```

Why: `main` requires zero approving reviews, so GitHub reports `reviewDecision` `""` for every PR (no review decision
is required), and none of the last 200 merged PRs carries an `APPROVED` review either. Every merged PR here would give
the same `observed_now` `{status: pass, reason: null}` as #1281 did, by way of `none`, not `APPROVED`.

What covers the approved shape instead: the hermetic suite `loomwright/scripts/test-automate-helpers.d/21-merge-verdict-replay.sh`
MR4 (AC4). Its variant 0 runs on the shared stub's `{"reviewDecision":"APPROVED"}` (`reset_live` in
`05-gate-eval-harness.sh`), and its variant 1 swaps in `CHANGES_REQUESTED`. Both show in `cond3_review_decision`'s
`observed_now` while its status stays `not_replayable`, and the replay conclusion does not move. So the live run above
proves the read-only contract and the replay base on a real merged PR, and the stubbed run proves an approval read
after the merge is kept out of the score. If a repo requires approving reviews, a replay there would show the live
`APPROVED` case directly. That run has not been made.
