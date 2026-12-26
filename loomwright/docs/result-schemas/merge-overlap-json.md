## MERGE_OVERLAP_JSON

The machine-readable output of `scripts/automate-lanes.sh merge-overlap <pr> --json` (Loomwright Studio decision D80): whether merging one PR into its base branch touches files a live parallel `/automate` wave's lanes are working on. The merge guard (`scripts/guard-merge-overlap.sh`, `docs/HOOKS.md`) and a host's PR and Lanes surfaces read it; none of them compares files itself. The code-level authority is the header of `scripts/automate-lanes.d/overlap.sh`, which also says where the live-wave index and the per-repo policy live.

> **Not a hook-validated result block.** This is a script's stdout. No hook validates it.

**Read-only and bounded.** Nothing is written: a lane's conflict check runs `git merge-tree --write-tree` in a scratch bare repository that borrows the lane's objects. All network reads (the PR, its files, the PR head) share one budget (`--budget`, default `LOOMWRIGHT_MERGE_OVERLAP_BUDGET_S`, else 10 s). Exit 0 for every state; exit 1 only on usage.

**Versioning.** `schema_version: 1`. A new key is additive and keeps the version (`schema-versioning.md`). A client must ignore keys it does not know.

### The document

| Key | Type | Meaning and null rule |
|---|---|---|
| `schema_version` | integer | Always `1` |
| `pr` | integer | The PR number |
| `repo` | string \| null | `owner/name`: the PR URL's, else `--repo`, else the cwd checkout's `origin`; `null` when none reads |
| `base` | string \| null | The PR's base branch; `null` when the PR could not be read, or was not read because no wave was found (the check reads the live-wave index and `--root` tables first and makes no network read when there is none: `state` is then `no_live_wave`) |
| `state` | string | One of `conflict` (at least one lane reads `conflict: "yes"`), `overlap` (a shared file, no real conflict), `unreadable` (the check failed, or a lane could not be read and nothing overlapped), `clear` (waves were compared and nothing is shared), `own_wave` (every wave found owns this PR: a lane PR or the wave PR), `no_live_wave` |
| `check_failed` | boolean | `true` when the check itself could not run: the repo, the PR or its files unreadable, or the budget spent. A lane that cannot be read is NOT a failure: it is listed in `unreadable` |
| `why` | string \| null | What failed when `check_failed`; `null` otherwise |
| `policy` | object | `{mode, source, note, simple}`: the repo's mode (`warn` \| `refuse` \| `off`) as `merge-overlap-policy get` reads it; `source` `config` or `default`; `note` names an unreadable or not-understood policy file (read as `warn`), else `null`; `simple` `{max_files, max_hunks, max_hunk_lines}`, the owner's line for a simple conflict (default 2, 3, 20); `accept_pending` `true` when the owner's one-PR go-ahead for this PR (`merge-overlap-policy accept`) is recorded and not yet used by the merge guard |
| `conflict_grade` | string \| null | The worst lane grade: `complex` > `simple` > `unknown` > `clean`; `null` when no lane's conflict was read. The guard's `refuse` holds only `complex` |
| `waves` | array | One `{parent_run_id, primary, found_by, own_pr}` per live wave on the PR's base: `found_by` `index` (the live-wave index) or `root` (`--root`); `own_pr` `true` when the PR is one of that run's own (a lane's `## Current` pr or a `wave built` line's PR, by recorded number; or, before the lane's run file records it, a PR whose head is a branch of this same repository that the live lane pushed itself, never a fork's) — such a wave is not compared |
| `lanes` | array | One object per live lane that shares or regenerates a file (below) |
| `unreadable` | array | `{run, lane, why}` per wave (`lane: null`) or lane that could not be read |
| `stale` | array | `{parent_run_id, primary, why}` per live-wave index entry that is not live (`the primary checkout is gone`, `no parent run file`, `the run is done`, `no lane table`, `no live lane`); never compared |

**Each `lanes[]` object:**

| Key | Type | Meaning and null rule |
|---|---|---|
| `lane` | string | `L<n>` |
| `run` | string | The wave's parent run id |
| `primary` | string | The wave's primary checkout |
| `pr` | string \| null | The lane's PR URL from its run file's `## Current`; `null` before it has one |
| `shared` | array of strings | The PR's files inside the lane's declared set (Touches plus its saved brief) or changed set (its commits and uncommitted paths); `changelog.d/` is exempt |
| `regenerated` | array of strings | Shared paths listed in the wave primary's `.agent/generated-files.tsv`: `wave-build` regenerates them, so they never count as an overlap |
| `conflict` | string \| null | `yes`, `no` or `unknown` from `git merge-tree --write-tree` of the PR head and the lane head; `null` when `shared` is empty (not read) |
| `conflict_why` | string \| null | Why the conflict is `unknown` (the lane has no commit of its own yet, a failed or timed-out fetch, git older than 2.38); `null` otherwise |
| `conflict_grade` | string \| null | `clean` (conflict `no`), `unknown`, or for a real conflict `simple` (at most `policy.simple.max_files` files, `max_hunks` hunks in all, no hunk over `max_hunk_lines` lines, both sides counted) or `complex` (beyond any of those, or a conflicted file with no text hunk: binary, modify/delete); `null` when not read. A measure, not a verdict: one small hunk can still be a semantic clash |
| `conflict_files` | array \| null | For conflict `yes`: one `{path, hunks, max_hunk_lines}` per conflicted file, read from the conflict-marked blob `git merge-tree --write-tree` wrote; `null` otherwise |

**Example** (the D80 evidence case, PR #1150 against lane L6's head before it merged main; trimmed to two of its five conflicted files). Measured on the real heads, #1150 graded `complex` (5 files, 5 hunks, one of 65 lines in `scope.sh`), while #1157 graded `simple` against both L6 (1 file, 2 hunks, at most 5 lines) and #1152 (1 file, 1 hunk, 3 lines):

```json
{"schema_version":1,"pr":1150,"repo":"vikashruhilgit/loomwright","base":"main","state":"conflict","check_failed":false,"why":null,
 "policy":{"mode":"warn","source":"default","note":null,"accept_pending":false,"simple":{"max_files":2,"max_hunks":3,"max_hunk_lines":20}},
 "conflict_grade":"complex",
 "waves":[{"parent_run_id":"automate-2026-12-09-005520","primary":"/Users/me/studio-work/loomwright","found_by":"index","own_pr":false}],
 "lanes":[{"lane":"L6","run":"automate-2026-12-09-005520","primary":"/Users/me/studio-work/loomwright","pr":"https://github.com/vikashruhilgit/loomwright/pull/1155",
           "shared":["loomwright/scripts/automate-lanes.d/scope.sh","loomwright/scripts/automate-lanes.d/status.sh"],"regenerated":[],"conflict":"yes","conflict_why":null,
           "conflict_grade":"complex","conflict_files":[{"path":"loomwright/scripts/automate-lanes.d/scope.sh","hunks":1,"max_hunk_lines":65},
                                                       {"path":"loomwright/scripts/automate-lanes.d/status.sh","hunks":1,"max_hunk_lines":5}]}],
 "unreadable":[],"stale":[]}
```

### `merge-overlap-policy get --json`

`{schema_version: 1, repo, mode, source, note, simple}`, the same keys as `policy` above.
