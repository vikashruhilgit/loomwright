# Evidence — gate condition 4 reads rulesets and flags bypass actors, Validation 4 (running system, read-only)

Read-only `GET` calls against GitHub, run 2026-12-19 with gh 2.102.0 as the authenticated `gh` account (a personal
account, `type: User`; `gh api --method GET user --jq .plan` prints `null`, so the plan is not readable with this
token). Every call below is `gh api --method GET …`; nothing was written to any repo. Two repos were read:

- **Ruleset-protected:** `vikashruhilgit/loomwright` (public), base `main`.
- **Private, GitHub Free:** one private repo owned by the same account, redacted to `<owner>/<private-repo>` below
  (its default branch is `master`). No other byte of its output is changed.

Verdict: PASS for 04-gate-condition-4-reads-rulesets-and-flags-bypass-actors Validation 4

What the reads confirm: `rules/branches/<base>` carries a numeric `ruleset_id` on every rule; `rulesets/<id>`
carries `enforcement` and `bypass_actors` for a caller with write access; the private Free repo answers the rules
read with the paid-plan 403 the gate already reads as "no rulesets"; and the Copilot app id pinned in
`loomwright/scripts/gate-ruleset-bypass.sh` (`RSB_COPILOT_APP_IDS="1143301"`) is the id GitHub returns.

## 1. Ruleset-protected repo — `rules/branches/main` (one `ruleset_id` per rule)

```
$ gh api --method GET 'repos/vikashruhilgit/loomwright/rules/branches/main?per_page=100' >rules.json 2>rules.err; echo rc=$?
rc=0
$ cat rules.err      # empty
$ jq -c '.[0] | keys' rules.json
["ruleset_id","ruleset_source","ruleset_source_type","type"]
$ jq -c '[.[] | {type, ruleset_id, ruleset_source_type, ruleset_source}]' rules.json
[{"type":"deletion","ruleset_id":12578391,"ruleset_source_type":"Repository","ruleset_source":"vikashruhilgit/loomwright"},{"type":"non_fast_forward","ruleset_id":12578391,"ruleset_source_type":"Repository","ruleset_source":"vikashruhilgit/loomwright"},{"type":"pull_request","ruleset_id":12578391,"ruleset_source_type":"Repository","ruleset_source":"vikashruhilgit/loomwright"}]
$ jq -c '.[] | {type, parameters}' rules.json
{"type":"deletion","parameters":null}
{"type":"non_fast_forward","parameters":null}
{"type":"pull_request","parameters":{"required_approving_review_count":0,"dismiss_stale_reviews_on_push":true,"required_reviewers":[],"require_code_owner_review":false,"require_last_push_approval":false,"required_review_thread_resolution":true,"require_extra_approval_for_unattributed_changes":false,"allowed_merge_methods":["merge","squash","rebase"]}}
```

## 2. Ruleset-protected repo — `rulesets/<id>` (`enforcement` and `bypass_actors` present)

```
$ gh api --method GET repos/vikashruhilgit/loomwright/rulesets/12578391 >ruleset.json 2>ruleset.err; echo rc=$?
rc=0
$ cat ruleset.err    # empty
$ jq -c 'keys' ruleset.json
["_links","bypass_actors","conditions","created_at","current_user_can_bypass","enforcement","id","name","node_id","rules","source","source_type","target","updated_at"]
$ jq -c '{id, name, target, enforcement, bypass_actors, current_user_can_bypass, rule_types: [.rules[].type]}' ruleset.json
{"id":12578391,"name":"PRs & conventional commits","target":"branch","enforcement":"active","bypass_actors":[{"actor_id":5,"actor_type":"RepositoryRole","bypass_mode":"always"}],"current_user_can_bypass":"always","rule_types":["deletion","non_fast_forward","pull_request"]}
```

The same repo's classic protection, read because the gate reads it first:

```
$ gh api --method GET repos/vikashruhilgit/loomwright/branches/main/protection >prot.json 2>prot.err; echo rc=$?
rc=0
$ jq -c '{required_status_checks: {contexts: .required_status_checks.contexts, checks: [.required_status_checks.checks[]?.context]}, required_approving_review_count: .required_pull_request_reviews.required_approving_review_count, bypass_pull_request_allowances: .required_pull_request_reviews.bypass_pull_request_allowances, enforce_admins: .enforce_admins.enabled}' prot.json
{"required_status_checks":{"contexts":["ci"],"checks":["ci"]},"required_approving_review_count":0,"bypass_pull_request_allowances":null,"enforce_admins":false}
```

## 3. Private GitHub Free repo — `rules/branches/<branch>` (the paid-plan 403)

```
$ gh api --method GET 'repos/<owner>/<private-repo>/rules/branches/master?per_page=100' >out.txt 2>err.txt; echo rc=$?
rc=1
$ cat out.txt        # 191 bytes, no trailing newline
{"message":"Upgrade to GitHub Pro or make this repository public to enable this feature.","documentation_url":"https://docs.github.com/rest/repos/rules#get-rules-for-a-branch","status":"403"}
$ cat err.txt        # 92 bytes
gh: Upgrade to GitHub Pro or make this repository public to enable this feature. (HTTP 403)
```

The same repo's `rulesets` list and classic protection answer the same refusal text (`documentation_url` differs
only by endpoint):

```
$ gh api --method GET repos/<owner>/<private-repo>/rulesets >rs.txt 2>&1; echo rc=$?
rc=1
$ cat rs.txt
{"message":"Upgrade to GitHub Pro or make this repository public to enable this feature.","documentation_url":"https://docs.github.com/rest/repos/rules#get-all-repository-rulesets","status":"403"}gh: Upgrade to GitHub Pro or make this repository public to enable this feature. (HTTP 403)
$ gh api --method GET repos/<owner>/<private-repo>/branches/master/protection >prot.txt 2>&1; echo rc=$?
rc=1
$ cat prot.txt
{"message":"Upgrade to GitHub Pro or make this repository public to enable this feature.","documentation_url":"https://docs.github.com/rest/branches/branch-protection#get-branch-protection","status":"403"}gh: Upgrade to GitHub Pro or make this repository public to enable this feature. (HTTP 403)
```

## 4. Copilot app-id source

```
$ gh api --method GET /apps/copilot-swe-agent --jq '{id, slug, name, owner: .owner.login}'
{"id":1143301,"name":"Copilot SWE Agent","owner":"github","slug":"copilot-swe-agent"}
```

## 5. The gate's own code on these captures

`rulesets_required_read` (`loomwright/scripts/required-checks-rulesets.sh`) and `rsb_judge` / `rsb_emit_flags`
(`loomwright/scripts/gate-ruleset-bypass.sh`), sourced from this branch, were run in a scratch directory against a
`gh` stand-in that replays the captures above byte for byte (any other call exits 9), with the classic body of
section 2 as the classic input:

```
== vikashruhilgit/loomwright main (classic enforceable: contexts [ci])
RSR_STATE=none RSR_RULES ruleset_ids=[12578391,12578391,12578391]
RSB_STATE=ok RSB_ENFORCEABLE=false RSB_CONTEXTS=[] RSB_PARK='' RSB_UNREADABLE=''
FLAG: bypass_actor RepositoryAdmin:admins:always
== <owner>/<private-repo> master (private, GitHub Free)
RSR_STATE=none RSR_RULES=[]
```

So on `vikashruhilgit/loomwright` condition 4 holds on the classic `ci` check, the ruleset's `pull_request` rule
(`required_approving_review_count: 0`) does not count toward enforceability, so the ruleset is not relied on and its
`RepositoryRole:5:always` actor is neither parked nor flagged, and classic `enforce_admins: false` is flagged as
`RepositoryAdmin:admins:always`. On the private Free repo the paid-plan 403 reads as no rulesets (`RSR_STATE=none`),
so the shipped `--trust-unprotected` path for a private Free repo is unchanged.

## Honest limits

- No live read covered a ruleset with a non-human bypass actor, an `evaluate` / `disabled` ruleset, or a ruleset
  detail without `bypass_actors` (a caller without write access). Those outcomes are covered by the stubbed cases in
  `loomwright/scripts/test-automate-helpers.d/05d-gate-eval-bypass.sh` and the mutants in `06-gate-eval-tail.sh`,
  not by a live merge.
- Only one Copilot app id was found (`gh api /apps/copilot-swe-agent`); the `copilot:` label is cosmetic, and every
  `Integration` actor is judged the same.
- No organisation-level ruleset was read. By the gate's code, a ruleset whose detail the token cannot read parks
  `ruleset_bypass_unreadable` when the gate would rely on it; that path was not observed live.
