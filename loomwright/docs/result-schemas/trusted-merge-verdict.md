## TRUSTED_MERGE_VERDICT

The machine-readable output of `scripts/automate-helpers.sh merge-verdict <pr_url> [--ctx <ctx.json>] [--verify-run <dir>] [--root <checkout>]`: the trusted-merge gate's answer to "would you merge this PR head, and if not, why?", for any PR head, including one with no `/automate` drain behind it (a VS Code Judge winner). It runs the gate's OWN condition functions, the ones `gate-eval` runs, in the same order (`automate-helpers.sh`: the `_GE_CONDITION_IDS` list and the shared runner `_ge_run`), and reports every condition at once instead of stopping at the first failure.

> **Not a hook-validated result block.** This is a script's stdout. No hook validates it.

**Versioning.** `schema_version: 1`. A new key is additive and keeps the version (`schema-versioning.md`). A client must ignore keys it does not know.

### Read-only contract

`merge-verdict` never merges and never asks GitHub to change anything. It does not call the merge executor (`_ge_locked_merge`), does not take the per-base merge lock and writes no lock or `.holder` file. Its `gh` calls are reads only: `gh pr view`, `gh api` REST paths read with GET (no `--method` / `-X` other than `GET`, no `-f` / `-F` fields on a REST path), and the review-thread read `gh api graphql -f query=…`. GitHub serves that GraphQL read as an HTTP POST, but it carries a `query` and no `mutation`; no other POST is made. No `gh pr` subcommand that writes (`merge`, `edit`, `review`, `comment`, `close`, `ready`) is called. It runs no checkout, reset or other git write: condition 7's checkout pin reads `git rev-parse` / `git status` / `git ls-files` with no optional locks, exactly as `gate-eval` does, and the `--root` checkout's `HEAD` and `git status --porcelain -uall` are the same before and after. It writes nothing outside its own temp files.

**Condition 9 is a point-in-time read here.** Under `gate-eval`, condition 9 (the PR head contains the current base) is read inside the merge lock, right before the merge. `merge-verdict` reads the same compare without the lock, so another merge into the base can land after its read. The executor outcomes `merge_command_failed`, `merge_lock_busy` and `merge_lock_unavailable` are not conditions and are never a `park_reason` here.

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
