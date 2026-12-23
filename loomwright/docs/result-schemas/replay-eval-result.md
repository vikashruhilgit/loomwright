## REPLAY_EVAL_RESULT

The one machine line `scripts/replay-eval.sh` prints after its short human report: `REPLAY_EVAL_RESULT: {…}`. The script replays the current repo's merged PRs through the trusted-merge gate's replay mode (`automate-helpers.sh merge-verdict <url> --replay --root <clone>`, `trusted-merge-verdict.md` §"Replay mode"), labels each PR with the post-merge labeler `scripts/outcome-label.sh`, and scores the verdicts with a confusion matrix and its coverage. The script header is the code-level authority for its flags, steps and seams; this file is the contract for the line, the per-PR rows, the two local files and the vocabulary they use.

> **Not a hook-validated result block.** A standalone script's stdout. No hook validates it.

**Advisory, local, never in CI.** The score measures the gate. It gates nothing, is never posted, commented, sent as telemetry or shown on a PR, and is never published in a README, a plugin description or a PR body. With `CI` or `GITHUB_ACTIONS` non-empty the script refuses (`status: "refused_ci"`) before any `gh` call or clone. Its `gh` calls are GET reads; it writes nothing outside `<project>/.supervisor/eval/` and its own temp dir. It never evaluates a gate condition itself (every verdict comes from `merge-verdict --replay`) and never labels a PR itself (every label comes from `outcome-label.sh`, which it sources).

**Fail-SAFE.** It always exits 0. When it cannot run (`jq` or `git` missing, `gh` failing, no base branch, a usage error) it prints one stderr line naming the cause and a result with `status: "unverified"`, zero counts and nothing appended to either local file. With `jq` missing the line is a constant with the same keys.

**Versioning.** `schema_version: 1`. A new field or a new reason is additive and keeps the version (`schema-versioning.md`). A client must ignore fields it does not know.

### Call

```
bash "<plugin root>/scripts/replay-eval.sh" [--since <YYYY-MM-DD>] [--limit N] [--window-days D] [--now <epoch>] [--no-record] [--project <dir>]
```

Defaults: `--limit 50`, `--window-days 14`, `--now` the current time, `--project` the git top-level of the current directory. `--now` fixes the label's "as of" time, so a run can be reproduced.

### The result line

<!-- fields:result:start -->
| Key | Type | Meaning and null rule |
|---|---|---|
| `schema_version` | number | Always `1` |
| `status` | string | `ok`, `unverified` or `refused_ci` (statuses below) |
| `reason` | string \| null | Why the status is not `ok` (reasons below); `null` on `ok` |
| `repo` | string \| null | `owner/name`, read from the first selected PR's URL; `null` when no PR was read |
| `base` | string \| null | The base branch `resolve-base-branch.sh` resolved; `null` before it was resolved |
| `window_days` | number \| null | The label window passed to `outcome-label.sh`; `null` on a usage error, and on `refused_ci` when the value given is not valid |
| `now` | string \| null | The label's "as of" time, UTC ISO-8601; `null` when not yet read |
| `since` | string \| null | `--since` as given; `null` when not given, or not a `YYYY-MM-DD` date on a `usage` / `refused_ci` line |
| `limit` | number \| null | How many merged PRs were asked for; `null` on a usage error, and on `refused_ci` when the value given is not valid |
| `plugin_version` | string \| null | The plugin's `plugin.json` `version`, part of the cache key |
| `helpers_hash` | string \| null | The cache key's content hash over the helpers (script header §"CACHE KEY"); `null` when a file could not be read (then nothing is cached) |
| `risk_policy_hash` | string \| null | The cache key's hash of the owner's risk policy as the helpers' own `automation-profile.sh get <project> risk_paths --value` prints it, its advisory included (script header §"CACHE KEY"); `null` when not yet read or not hashable (then nothing is cached) |
| `ignore_hash` | string \| null | `git hash-object` of the ignore list the labels used; `null` when it is unreadable |
| `selected` | number | PRs read from the list, every coverage bucket included |
| `replayed` | number | `merge-verdict --replay` calls this run made (cache misses that reached a clone) |
| `cache_hits` | number | PRs whose verdict came from the cache |
| `matrix` | object | `{tp, fp, fn, tn}` counts (scoring below) |
| `precision` | string | `"tp/(tp+fp)"` as a fraction with its counts, or `"n/a"` when the denominator is 0 — never `0` or `1` for an empty denominator |
| `recall` | string | `"tp/(tp+fn)"`, or `"n/a"` when the denominator is 0 |
| `coverage` | object | Where every selected PR went (fields below) |
| `prs` | array | One per-PR row per selected PR, newest merge first (fields below); `[]` when the status is not `ok` |
<!-- fields:result:end -->

**`coverage`:**

<!-- fields:coverage:start -->
| Key | Type | Meaning |
|---|---|---|
| `scored` | number | PRs in a matrix cell |
| `unscorable` | object | `{total, reasons}`: PRs whose verdict is `unscorable`, with a count per `replay_reason` |
| `pending` | number | PRs whose label window is still open |
| `unknown` | object | `{total, reasons}`: PRs whose label is `unknown`, with a count per label reason |
| `other_base` | number | PRs merged into a base other than `base`; neither labelled nor replayed |
| `sha_fixed` | number | Conditions with `replay_class` `sha_fixed`, summed over every verdict read this run (cache hits included) |
| `not_replayable` | number | Conditions with `status` `not_replayable`, summed the same way |
<!-- fields:coverage:end -->

**A per-PR row (`prs[]`):**

<!-- fields:pr-row:start -->
| Key | Type | Meaning and null rule |
|---|---|---|
| `pr` | number | The PR number |
| `coverage` | string | `scored`, `unscorable`, `pending`, `unknown` or `other_base` — the PR's one bucket |
| `cell` | string \| null | `tp`, `fp`, `fn` or `tn`; `null` unless `coverage` is `scored` |
| `label` | string \| null | The label (vocabulary below); `null` for `other_base` |
| `label_reason` | string \| null | The label's `reason` (only on `unknown`) |
| `by` | string \| null | `names_pr` or `line_overlap` (only on `follow_up_fix`) |
| `evidence_sha` | string \| null | The commit that decided `reverted` / `follow_up_fix` |
| `replay_conclusion` | string \| null | `would_pass`, `would_block` or `unscorable`; `null` for `other_base` |
| `replay_reason` | string \| null | Why the verdict is `unscorable` (reasons below) |
| `verdict_source` | string \| null | `replay` (this run's call), `cache` (a cache record) or `none` (the eval's own `unscorable`); `null` for `other_base` |
<!-- fields:pr-row:end -->

### Statuses and reasons

<!-- statuses:start -->
| Status | Meaning |
|---|---|
| `ok` | The run completed; the matrix and coverage are filled (an empty PR list is `ok` with zero counts) |
| `unverified` | The run could not happen; every count is 0 and nothing is appended |
| `refused_ci` | `CI` or `GITHUB_ACTIONS` is set: no `gh` call, no clone, nothing appended |
<!-- statuses:end -->

<!-- reasons:start -->
| Reason | Status | Meaning |
|---|---|---|
| `ci` | `refused_ci` | `CI` or `GITHUB_ACTIONS` is non-empty |
| `usage` | `unverified` | An unknown flag or a bad value |
| `jq_missing` | `unverified` | `jq` is not on PATH (the line is then a constant) |
| `git_missing` | `unverified` | `git` is not on PATH |
| `not_a_git_repository` | `unverified` | `--project` (or the current directory) is not in a git work tree |
| `base_branch_unresolved` | `unverified` | `resolve-base-branch.sh` gave no base |
| `base_ref_missing` | `unverified` | Neither `origin/<base>` nor `<base>` is a commit in the project |
| `helpers_missing` | `unverified` | The `merge-verdict` helpers file does not exist |
| `tmp_unavailable` | `unverified` | No temp dir could be made |
| `gh_failed` | `unverified` | The `gh pr list` read failed |
| `gh_output_unreadable` | `unverified` | The list read is not an array of PRs with the expected fields |
| `result_unbuildable` | `unverified` | `jq` could not build the result |
<!-- reasons:end -->

### Scoring

`would_block` predicts bad and `would_pass` predicts good. A label of `reverted` or `follow_up_fix` is bad; `stayed` is good.

| | label bad | label `stayed` |
|---|---|---|
| `would_block` | `tp` | `fp` |
| `would_pass` | `fn` | `tn` |

Each selected PR lands in exactly one coverage bucket, checked in this order: `other_base`, then `unscorable` (the verdict), then `unknown`, then `pending` (the label), else `scored`. **A PR that is `other_base`, `unscorable`, `unknown` or `pending` never lands in a matrix cell.** The buckets add up to `selected`. Only `sha_fixed` conditions decide a verdict (`trusted-merge-verdict.md` §"Replay mode"), so `would_pass` means "today's sha-fixed conditions pass", nothing about the `live_state` ones; `sha_fixed` and `not_replayable` in `coverage` show how thin that is.

**Local history only.** Labels read the project's own `origin/<base>` (else `<base>`), and every clone is fetched from the project's object store. A clone's `origin` URL is the project's own (so the slug-keyed automation profile, condition 6's owner `risk_paths`, reads as it does for the live gate), with `protocol.allow never` and `protocol.<name>.allow never` for each named transport (file, git, ssh, http, https, ftp, ftps, ext) set in the clone's local config after its own fetches, and `merge-verdict` run with `GIT_ALLOW_PROTOCOL`, `GIT_CONFIG_PARAMETERS` and `GIT_CONFIG_COUNT` cleared, so neither a user-level per-protocol key nor an environment override reopens a transport to it. A PR merged after the project's last `git fetch` therefore reads `unknown` / `landing_not_on_base` and, with no merge commit in the clone, an `unscorable` verdict that is not cached; fetch the project first to score it.

### Vocabulary

**Labels** (`label`), from `outcome-label.sh` (its header defines each rule):

<!-- labels:start -->
| Label | Meaning |
|---|---|
| `reverted` | A commit in the window reverts the PR's own landing (its body names the landing sha, or its subject is `Revert` of a subject that itself claims `#N`; a revert of another PR whose subject merely mentions `#N` does not count) |
| `follow_up_fix` | A fix-style commit in the window names the PR (`by: names_pr`) or rewrites a line the PR wrote outside the ignore list (`by: line_overlap`) |
| `stayed` | None of the above, and the window has closed |
| `pending` | None of the above, and the window is still open |
| `unknown` | The history is ambiguous or unreadable; `label_reason` says why |
<!-- labels:end -->

**Unknown reasons** (`label_reason`): `git_unavailable`, `ignore_list_unreadable`, `shallow_history`, `base_unresolved` (the base ref names no commit), `landing_not_found`, `ambiguous_landing`, `landing_not_on_base`, `landing_unclaimed` (the PR's `mergeCommit` is a non-merge commit whose subject does not claim `#N` — a rebase merge, whose earlier commits the label cannot attribute), `blame_failed`.

**Unscorable reasons** (`replay_reason`). The eval passes `merge-verdict`'s own reasons through unchanged; their closed list is the `<!-- replay-reasons:start -->` table in `trusted-merge-verdict.md` §"Replay mode", not restated here. The eval adds two of its own, which `merge-verdict` never emits:

<!-- eval-unscorable-reasons:start -->
| Reason | Meaning |
|---|---|
| `head_unavailable` | The PR has no head sha, or its head could not be put into the clone (not in the project's object store, and no `refs/pull/<N>/head` from the project's `origin`); `merge-verdict` is not called |
| `verdict_unreadable` | `merge-verdict` exited non-zero, or printed anything but one JSON object with a known `replay_conclusion` and a `conditions` array |
<!-- eval-unscorable-reasons:end -->

### Local files (never synced)

Both live under `<project>/.supervisor/eval/`, are built with `jq`, are appended best-effort (a failure never changes stdout or the exit code), and are written only on `status: "ok"` without `--no-record`. Neither is in meta-sync's managed set (`scripts/meta-sync.d/managed.sh` lists `.supervisor/eval/` files by exact path), so neither ever reaches the metadata branch.

**`replay-prs.jsonl` — the per-PR verdict cache**, one line per new verdict. The key is `(repo, pr, head_sha, plugin_version, helpers_hash, risk_policy_hash)` — the last so an edit to the owner's user-scope `risk_paths` (condition 6's policy) misses the cache; a line without `risk_policy_hash` never matches; the newest matching line wins, and a hit skips the clone and the `merge-verdict` call. A verdict is cached only when `merge-verdict` produced it, the clone held the merge commit, and it is not `unscorable` / `pr_state_unreadable` (a failed read, worth retrying). The eval's own `head_unavailable` / `verdict_unreadable` are never cached. Labels are not cached: they are recomputed every run, so a `pending` PR resolves without a new replay.

<!-- fields:cache-record:start -->
| Key | Type | Meaning |
|---|---|---|
| `schema_version` | number | Always `1` |
| `repo` | string | `owner/name` |
| `pr` | number | The PR number |
| `head_sha` | string | The PR's final head (`headRefOid`) |
| `plugin_version` | string | The plugin version when the verdict was made |
| `helpers_hash` | string | The helpers content hash when the verdict was made |
| `risk_policy_hash` | string | The risk-policy hash when the verdict was made |
| `replay_conclusion` | string | `merge-verdict`'s conclusion |
| `replay_reason` | string \| null | `merge-verdict`'s reason (on `unscorable`) |
| `merge_commit_sha` | string \| null | The verdict's `merge_commit_sha` |
| `conditions` | array | `{id, replay_class, status}` per condition, as `merge-verdict` gave them |
| `sha_fixed` | number | Conditions with `replay_class` `sha_fixed` |
| `not_replayable` | number | Conditions with `status` `not_replayable` |
| `recorded_at` | string | UTC ISO-8601 write time |
<!-- fields:cache-record:end -->

**`replay-results.jsonl` — the trend file**, one line per `ok` run: the result object without `prs`, plus `recorded_at` (UTC ISO-8601). So each line carries the plugin version, window, ignore-list hash, matrix, precision, recall and coverage of one run.
