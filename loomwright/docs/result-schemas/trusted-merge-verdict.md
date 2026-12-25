## TRUSTED_MERGE_VERDICT

The machine-readable output of `scripts/automate-helpers.sh merge-verdict <pr_url> [--ctx <ctx.json>] [--verify-run <dir>] [--root <checkout>] [--replay]`: the trusted-merge gate's answer to "would you merge this PR head, and if not, why?", for any PR head, including one with no `/automate` drain behind it (a VS Code Judge winner). It runs the gate's OWN condition functions, the ones `gate-eval` runs, in the same order (`automate-helpers.sh`: the `_GE_CONDITION_IDS` list and the shared runner `_ge_run`), and reports every condition at once instead of stopping at the first failure.

> **Not a hook-validated result block.** This is a script's stdout. No hook validates it.

**Versioning.** `schema_version: 1`. A new key is additive and keeps the version (`schema-versioning.md`). A client must ignore keys it does not know.

### Read-only contract

`merge-verdict` never merges and never asks GitHub to change anything. It does not call the merge executor (`_ge_locked_merge`), does not take the per-base merge lock and writes no lock or `.holder` file. Its `gh` calls are reads only: `gh pr view` (under `--replay` also the merge-facts read `gh pr view <pr_url> --json state,mergedAt,mergeCommit,headRefOid,baseRefName`, made once, before any condition), `gh api` REST paths read with GET (no `--method` / `-X` other than `GET`, no `-f` / `-F` fields on a REST path), and the review-thread read `gh api graphql -f query=…`. GitHub serves that GraphQL read as an HTTP POST, but it carries a `query` and no `mutation`; no other POST is made. No `gh pr` subcommand that writes (`merge`, `edit`, `review`, `comment`, `close`, `ready`) is called. It runs no checkout, reset, fetch or other git write (under `--replay` every git read runs under an exported `GIT_NO_LAZY_FETCH=1` — the replay base's one `git rev-parse`, condition 6's `classify-risk.sh` diff and condition 7's reads alike — so a partial clone never fetches a missing object: that read fails and its condition is `unreadable`): condition 7's checkout pin reads `git rev-parse` / `git status` / `git ls-files` with no optional locks, exactly as `gate-eval` does, and the `--root` checkout's `HEAD` and `git status --porcelain -uall` are the same before and after. It writes nothing outside its own temp files.

**Condition 9 is a point-in-time read here.** Under `gate-eval`, condition 9 (the PR head contains the current base) is read inside the merge lock, right before the merge. `merge-verdict` reads the same compare without the lock, so another merge into the base can land after its read. Condition 10 (no open owner note for the PR's lane) is listed before it because `gate-eval` reads it before the lock, then once more inside it; here it is read once, for the lane checkout given as `--root`, else for the lane that checkout's lane tables (`.supervisor/automate/*.lanes`) name for the PR, and it is `not_applicable` when they name none. The executor outcomes `merge_command_failed`, `merge_lock_busy` and `merge_lock_unavailable` are not conditions and are never a `park_reason` here.

**Exit and failure.** Exit 0 whenever a verdict is printed, every `unreadable` read included. `jq` missing (or `LOOMWRIGHT_JQ_BIN` naming a binary that is not there) is checked before any read: one stderr line naming jq, empty stdout, exit 1. Empty output is never a verdict. A usage error, a `--ctx` path that does not exist (as `gate-eval` does for a missing ctx), or a `--ctx` file that parses as JSON but is not one JSON object (`[]`, `42`, `null`, two values) exits 1 with one stderr line and empty stdout. A `--ctx` file that does not parse at all is not an error: it is read as an unreadable ctx (below). `stderr` may also carry the `FLAG: bypass_actor <name>` lines `gate-eval` prints; the same names are in `flags`.

### The object

<!-- fields:top:start -->
| Key | Type | Meaning and null rule |
|---|---|---|
| `schema_version` | integer | Always `1` |
| `pr_url` | string | The PR URL as given |
| `head_sha` | string \| null | The live head the conditions judged (`gh pr view` `headRefOid`); `null` when that read failed |
| `base` | string \| null | The PR's live base branch (`baseRefName`); `null` when that read failed |
| `ts` | string | UTC time of the verdict, `YYYY-MM-DDTHH:MM:SSZ` |
| `would_merge` | boolean | `true` only when every condition is `pass` or `not_applicable`. Any `fail`, `unreadable` or `not_run` makes it `false` |
| `park_reason` | string \| null | The `reason` of the first condition in gate order whose status is `fail` or `unreadable`: the exact text `gate-eval` prints after `PARK: ` on the same inputs. When none is, the first `not_run` condition's reason. `null` when `would_merge` is `true` |
| `conditions` | array | One entry per condition, in gate order (below) |
| `flags` | array of strings | The bypass-actor names condition 4 flags (`gate-ruleset-bypass.sh` `RSB_FLAGS`: humans, and any actor in `pull_request` mode); `[]` when none, or when condition 4 parked before its ruleset judgement |
| `verify` | object | The advisory `/verify` row (below) |
<!-- fields:top:end -->

**Each `conditions[]` entry:**

<!-- fields:condition:start -->
| Key | Type | Meaning and null rule |
|---|---|---|
| `id` | string | The condition id (the list below) |
| `status` | string | One of the condition statuses below |
| `reason` | string \| null | `null` on `pass`. Otherwise the park text `gate-eval` would print after `PARK: ` for this condition (for `fail` and `unreadable`), what does not apply (`not_applicable`), or that the owned drain's ctx was not given (`not_run`) |
<!-- fields:condition:end -->

**Condition statuses** (`conditions[].status`):

<!-- condition-statuses:start -->
| Status | Meaning |
|---|---|
| `pass` | The condition holds |
| `fail` | The condition's reads succeeded and it does not hold |
| `unreadable` | A read the condition needs, its own or one it consumes (the first `gh pr view`'s live head, base and rollup; condition 4's required-check list; a readable ctx), failed or gave a shape the gate does not trust; or an upstream input it consumes did not hold, so it could not be judged (condition 6 classifies no diff when condition 2's base check did not hold: `high_risk_diff (not classified: the base check did not hold)`). `reason` stays the gate's own park text, which is not always an `*_unreadable` name: condition 2's head check reads `head_sha_moved` |
| `not_run` | A drain-backed condition with no `--ctx`: there is no owned drain to read |
| `not_applicable` | Nothing to judge: no `rubric_score` line in the SUPERVISOR_RESULT (condition 5's rubric), or no `--ctx` to refuse a key in |
<!-- condition-statuses:end -->

**The conditions, in gate order.** The authority is the `_GE_CONDITION_IDS` list in `scripts/automate-helpers.sh`; the per-condition rules and park reasons are `gate_eval()`'s header there. A drain-backed condition reads the owned drain's ctx; a live one reads GitHub, the `--root` checkout or the per-repo automation profile.

<!-- condition-ids:start -->
| Id | Part of | Reads | Park reasons |
|---|---|---|---|
| `ctx_refusal` | pre-check | the ctx | `ctx_unreadable`, `ctx_carries_gate_owned_key` |
| `profile_merge` | pre-check | the automation profile | `merge_disabled_by_profile` |
| `cond1_drain` | condition 1 | drain-backed | `drain_not_ready` |
| `cond1b_termination` | condition 1b | drain-backed | `sub_floor_not_merge_eligible` |
| `cond1c_ci_untrusted` | condition 1c | drain-backed | `ci_untrusted_not_merge_eligible` |
| `cond1_drain_crosscheck` | condition 1 cross-check | drain-backed | `review_heal_result_unreadable`, `drain_result_mismatch` |
| `cond2_ready_sha` | condition 2, head check | drain-backed | `ready_sha_missing`, `head_sha_moved` |
| `cond2_base` | condition 2, base check | live | `base_branch_unresolved`, `base_branch_mismatch` |
| `cond3_review_decision` | condition 3 | live | `review_decision_blocking`, `review_decision_unreadable` |
| `cond3_threads` | condition 3 | live | `unresolved_human_thread` |
| `cond3b_required_reviews` | condition 3b | live | `required_reviews_unmet <have>/<N>`, `reviews_unreadable` |
| `cond4_protection` | condition 4 | live | `protection_unreadable`, `rulesets_unreadable`, `ruleset_bypass_unreadable`, `unprotected_branch`, `protection_bypassable (…)` |
| `cond5_checks` | condition 5, checks | live | `checks_not_green[ — <names>]` |
| `cond5_rubric` | condition 5, rubric | drain-backed | `supervisor_result_unreadable`, `rubric_unsatisfied` |
| `cond6_risk` | condition 6 | live | `high_risk_diff (…)` |
| `cond7_rules` | condition 7 | live | `rules_gate_head_mismatch`, `rules_gate_dirty_tree`, `rules_check_failed (…)`, `rules_check_unresolved (…)`, `rules_unstamped (…)`, `rules_cmd_disabled`, `rules_gate_unreadable` |
| `cond8_merge_overlap` | condition 8 | live | `merge_overlap (…)` |
| `cond10_owner_notes` | condition 10 | live | `owner_note_unread (…)`, `owner_notes_unreadable (…)` |
| `cond9_base_current` | condition 9 | live | `base_not_current (…)`, `base_unreadable` |
<!-- condition-ids:end -->

**No ctx.** Without `--ctx`, every drain-backed condition is `not_run` and `would_merge` is `false`: a verdict of `true` always needs the owned drain's ctx, so a Judge winner with no drain is never `true`. The live conditions are still judged and reported, so `park_reason` names the first live failure when there is one. Condition 4 reads the ctx's `trust_unprotected` as `false`; the automation profile's `trust_unprotected` still ORs in, as in `gate-eval`. `ctx_refusal` is `not_applicable`. With `--ctx`, the ctx is read and refused exactly as `gate-eval` does; an unreadable one makes every drain-backed condition `unreadable` (`ctx_unreadable`), and one carrying a gate-owned key makes every drain-backed condition `unreadable` (`ctx_carries_gate_owned_key`). A refused ctx is never read by a later condition: condition 4 reads its `trust_unprotected` as `false`, as with no ctx.

### `verify` — the advisory `/verify` row

<!-- fields:verify:start -->
| Key | Type | Meaning and null rule |
|---|---|---|
| `status` | string | One of the verify statuses below |
| `run_dir` | string \| null | The run folder read; `null` when `not_run` |
| `counts_row` | string \| null | The first line of the run's `summary.md` that starts with `PASS: `, byte for byte (for example `PASS: 3 · FAIL: 0 · BLOCKED: 0 · NOT_VERIFIABLE: 1 · total: 4`); `null` when there is no such line or no run |
<!-- fields:verify:end -->

**Verify statuses** (`verify.status`):

<!-- verify-statuses:start -->
| Status | Meaning |
|---|---|
| `current` | A run whose `evidence.jsonl` `run_start` event carries `head_sha` equal to the judged `head_sha` |
| `stale` | Runs exist, none at the judged head (or the head is unknown): the newest one is shown |
| `not_run` | No run folder |
<!-- verify-statuses:end -->

The run folders read are `--verify-run <dir>` alone when it is given, else every `<root>/.supervisor/verify/<run>/`, newest first by modification time. The head is the `head_sha` of the first line of `<run>/evidence.jsonl` whose `event` is `run_start`. The row is advisory: it never changes `would_merge`, and `merge-verdict` never starts a `/verify` run.

**No current producer writes this folder.** `/verify` moved to the selvedge plugin, which writes `.selvedge/runs/<id>/` (`evidence.jsonl` and `verdict.json`, no `summary.md`) and records no head SHA in its `run_start`. So on a real repo `verify.status` reads `not_run` until a producer writes head-keyed runs in this format. This row is this verdict's own advisory read; `PR_SCORECARD` (`pr-scorecard.md`) still reports `/verify` as unavailable, and the two are separate reads.

### Replay mode — `--replay` on a merged PR

`merge-verdict <merged_pr_url> --replay [--root <checkout>]` asks the gate about a PR that already merged, to measure how often the gate is right. It runs the same condition functions through the same runner (`_ge_run replay`), with `--root` a checkout holding the PR's final head and its merge commit. It reads the merge facts first: a failed read or a shape it does not trust stops it with `replay_reason: "pr_state_unreadable"`, and a PR that is not `MERGED` (open, or closed without merging) or has no merge commit with `"pr_not_merged"`. Either way no condition is evaluated and `conditions` is `[]`.

Each condition has one replay class, kept in ONE place: the `_GE_REPLAY_CLASS` table in `scripts/automate-helpers.sh` (one line per id: the id, its class and its `not_replayable` reason). This doc does not restate it. A `sha_fixed` condition is fixed by the PR's final head and the merge commit's first parent, so the replay runs it and scores it. `cond2_base` is scored `sha_fixed` but compares the merged PR's base against `resolve-base-branch.sh`'s answer today, so a base branch renamed or reconfigured after the merge can make a replay report `base_branch_mismatch` / `base_branch_unresolved` for a PR that matched at merge time. A `live_state` condition reads today's drain, profile, GitHub, checkout or wave state, so the replay reports it `not_replayable` with the table's reason and never scores it. A few `live_state` conditions (the review decision and threads, required reviews, protection, required checks, the rules gate) are still run, read-only, and today's answer is shown apart in `observed_now`; the others are not called. The class is a different axis from the `Reads` column of the condition list above (`live` / `drain-backed`): a `live` condition can be `sha_fixed` (condition 6 reads the checkout's diff) or `live_state` (condition 4 reads today's protection).

Condition 6 is judged against `replay_base`, the merge commit's first parent (`<mergeCommit.oid>^1`), never against `origin/<base>`: on a merge-commit merge, `origin/<base>` already contains the head and its three-dot diff is empty. When the first parent is not in `--root`'s object store, condition 6 is `unreadable` with reason `replay_base_unavailable` and is not classified; nothing is fetched.

`--replay` is a local read. It is refused, before any read (one stderr line, empty stdout, exit 1, no `gh` call), with `--ctx` or `--verify-run` (in either order), and when `CI` or `GITHUB_ACTIONS` is set. No workflow runs it.

**A replay object** carries every key above plus these:

<!-- fields:replay-top:start -->
| Key | Type | Meaning and null rule |
|---|---|---|
| `mode` | string | Always `"replay"`. A non-replay object has no `mode` key |
| `merged_at` | string \| null | The merge facts' `mergedAt`; `null` when the replay stopped before reading it |
| `merge_commit_sha` | string \| null | The merge commit (`mergeCommit.oid`); `null` when the PR is not merged or the read failed |
| `replay_base` | string \| null | The merge commit's first parent, a full SHA, as `--root` resolves it; `null` when it is not in `--root`'s object store (condition 6 is then `replay_base_unavailable`) |
| `replay_conclusion` | string | One of the replay conclusions below. It reads only the `sha_fixed` conditions' own `status`, never `observed_now` |
| `replay_reason` | string \| null | Why the replay is `unscorable` (the replay reasons below); `null` for `would_pass` and `would_block` |
<!-- fields:replay-top:end -->

In a replay object `would_merge` is always `false` (a replay never merges), and `park_reason` is the `reason` of the first `sha_fixed` condition in gate order whose status is `fail` (the text `gate-eval` prints after `PARK: ` for that head and base), else `null`.

**Each replay `conditions[]` entry** carries the keys above plus:

<!-- fields:replay-condition:start -->
| Key | Type | Meaning and null rule |
|---|---|---|
| `replay_class` | string \| null | The id's class in `_GE_REPLAY_CLASS`; `null` for an id the table does not list (then `status` is `not_replayable` with reason `replay_class_missing`) |
| `observed_now` | object \| null | Today's read of a `live_state` condition the replay ran: `{status, reason}`, exactly as the condition function returned them (`reason` `null` on `pass`). `null` for a `sha_fixed` condition and for a `live_state` one the replay did not run |
<!-- fields:replay-condition:end -->

**Replay status** (a `conditions[].status` only a replay object carries; a `sha_fixed` condition keeps the statuses above):

<!-- replay-statuses:start -->
| Status | Meaning |
|---|---|
| `not_replayable` | A `live_state` condition (or an id with no class): the merged head does not fix its answer. `reason` is the table's reason, and today's read, when one was made, is in `observed_now` |
<!-- replay-statuses:end -->

**Replay conclusions** (`replay_conclusion`). The emitter checks them in this order: `unscorable` when the merge facts stopped the replay (`pr_state_unreadable` / `pr_not_merged`), then `would_block`, then the remaining `unscorable` cases, and `would_pass` last, by elimination:

<!-- replay-conclusions:start -->
| Conclusion | Meaning |
|---|---|
| `would_pass` | Every `sha_fixed` condition is `pass` (or `not_applicable`). It means "today's sha-fixed conditions pass", nothing about the `live_state` ones |
| `would_block` | A `sha_fixed` condition is `fail`; `park_reason` names the first |
| `unscorable` | The merged head could not be judged; `replay_reason` says why |
<!-- replay-conclusions:end -->

**Replay reasons** (`replay_reason`, only on `unscorable`):

<!-- replay-reasons:start -->
| Reason | Meaning |
|---|---|
| `pr_state_unreadable` | The merge-facts read failed or gave a shape the replay does not trust; no condition ran |
| `pr_not_merged` | The PR is open, or closed without merging, or has no merge commit; no condition ran |
| `replay_class_missing` | A condition id has no class in `_GE_REPLAY_CLASS` |
| `no_sha_fixed_condition` | No `sha_fixed` condition ran |
| `sha_fixed_not_judged` | A `sha_fixed` condition is `unreadable` or `not_run` (for example condition 6's `replay_base_unavailable`) |
<!-- replay-reasons:end -->

### Example

A Judge winner with no drain behind it (`--root` at its head), every live condition holding:

```json
{"schema_version":1,"pr_url":"https://github.com/acme/widgets/pull/42","head_sha":"3f1c…","base":"main","ts":"2026-12-21T10:00:00Z",
 "would_merge":false,"park_reason":"no_owned_drain (no --ctx given: this condition reads the owned drain's ctx)",
 "conditions":[{"id":"ctx_refusal","status":"not_applicable","reason":"no --ctx given: no ctx key to refuse"},
               {"id":"profile_merge","status":"pass","reason":null},
               {"id":"cond1_drain","status":"not_run","reason":"no_owned_drain (no --ctx given: this condition reads the owned drain's ctx)"},
               {"id":"cond2_base","status":"pass","reason":null},
               {"id":"cond6_risk","status":"pass","reason":null}],
 "flags":[],"verify":{"status":"not_run","run_dir":null,"counts_row":null}}
```

(Trimmed: a real object lists every condition id above.)
