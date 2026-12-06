# The per-repo automation profile

One setting per repo for how `/automate` may merge that repo's PRs, owned by Loomwright and set by the owner. A host such as Loomwright Studio reads and edits it only through the surfaces declared in `capabilities.json`, so Studio and Loomwright never hold two copies of the setting.

**Code:** `scripts/automation-profile.sh`. Its header is the authority. This page is the summary a host reads.

## Where it lives

- The files live in the user-scope Loomwright directory, `~/.claude/loomwright/`, written `<scope>` below. `automation-profile.sh path` prints it.
- `<scope>/automation.json` holds `{"schema_version": 1, "repos": {"<owner>/<repo>": {…}}}`.
- It lives in user scope, keyed by the GitHub `owner/repo` slug and never by checkout path. This is the same rule as `egress.json`: a repo-relative file could let a repo grant itself a merge.
- Slugs are stored lowercased.
- Only `automation-profile.sh set` writes the file. It writes under a lock, through a temp file and rename, with mode 600.
- Every change appends one line to `<scope>/automation-log.jsonl`: `{ts, repo, key, old, new, by, entry_sha256}`.
  - `by` is `setup`, `studio` or `owner`.
  - If the line cannot be appended, the profile is put back as it was. A change that is not logged does not happen.

## Keys (`schema_version: 1`)

| Key | Values | Default | Effect |
|---|---|---|---|
| `merge` | `never` \| `ask` \| `auto` | `ask` | `ask`: a READY item parks `awaiting_merge`, and a later `/automate --merge-parked <run_id>` merges it through `gate-eval`. Starting that command is the owner's answer, whether the owner or the owner's host runs it. `never`: `--merge-parked` refuses (`merge_disabled_by_profile`, exit 2, nothing written), and `gate-eval` parks with the same reason, so `--auto-merge` cannot merge that repo either. `auto`: not available yet (see below). |
| `required_reviews` | integer 0–10 | `0` | `gate-eval` condition 3 also requires N distinct accounts, neither the PR's author nor a bot, whose latest review is `APPROVED` on the live head commit. Otherwise it parks `required_reviews_unmet <have>/<N>`. An unreadable review list or PR author parks `reviews_unreadable`. It only adds a requirement: GitHub's `reviewDecision` and branch protection still apply. |
| `trust_unprotected` | bool | `false` | Same as `--trust-unprotected`: `gate-eval` condition 4 holds on a base with no enforceable protection. It covers condition 4 only, so a high-risk diff (condition 6) still parks. |

A key this version does not know is tolerated on read: the report lists it under `ignored_keys`. `set` refuses unknown keys.

**`merge: auto` waits for #700.** Merging without asking is safe only once "green" means every check at the head, not just the required ones (vikashruhilgit/loomwright#700, requirement 2026-12-05-093301). Until the PR that lands it sets `AP_MERGE_AUTO_ALLOWED=1`:
- `set … merge auto` exits 1 with `merge_auto_unavailable`;
- a hand-written `auto` reads as `ask` everywhere: `report` and `get` show source `profile_capped`, and `gate-read` (the gate and `--merge-parked`) prints `ask`;
- the report says so in `merge_auto: {allowed: false, blocked_by: "…"}`.

**A host's own run mode is never raised by the profile.** A run started with `--mode safe` parks at READY under every `merge` value. The profile never changes how a run starts; a merge always happens only in `gate-eval`.

## Reading it: the `automation-profile` report

`automation-profile.sh report --json` is read-only and always exits 0. It prints:

```json
{
  "schema_version": 1,
  "file": {"state": "ok", "path": "<scope>/automation.json", "schema_version": 1},
  "log": {"state": "ok", "path": "<scope>/automation-log.jsonl"},
  "defaults": {"merge": "ask", "required_reviews": 0, "trust_unprotected": false},
  "merge_auto": {"allowed": false, "blocked_by": "all_checks_green — …#700…"},
  "repos": [
    {"repo": "owner/repo", "state": "ok",
     "effective": {"merge": {"value": "ask", "source": "profile"},
                   "required_reviews": {"value": 0, "source": "default"},
                   "trust_unprotected": {"value": false, "source": "default"}},
     "stored": {"merge": "ask"}, "ignored_keys": [],
     "changes": [{"ts": "…", "repo": "owner/repo", "key": "merge", "old": null, "new": "ask", "by": "studio", "entry_sha256": "…"}],
     "log_matches_profile": true}
  ]
}
```

Fields:
- `file.state` is one of:
  - `absent`;
  - `ok`;
  - `unreadable`: not exactly one JSON object with an integer `schema_version` and an object `repos`;
  - `schema_unknown`: a `schema_version` other than 1.

  Anything but `ok` or `absent` gives every row its file state and the defaults. A host should read that as "safe mode", never as a setting.
- A row's `state` is `ok`, `absent` (no entry), `invalid` (a known key with a bad value), or the file's state.
- `source` is one of:
  - `profile`;
  - `default`;
  - `profile_capped`: a stored `auto` read as `ask`.
- `changes` holds the last 100 log lines for that repo.
- `log_matches_profile` is `false` when the repo's entry differs from what its last logged change wrote: a hand edit, or a deleted entry. It is `true` when they agree, or when there is neither an entry nor a log line. It is `null` when the file is unreadable. A row is listed if the repo is in the file **or** in the log, so a hand-deleted entry still shows up.

`automation-profile.sh get --repo <owner/repo> [--key <k>]` prints the same envelope for one repo, or one key's effective value. `--root <checkout>` resolves the slug from `origin`.

## Writing it: the `automation-profile-set` action

The action runs `automation-profile.sh set --repo <repo> --key <key> --value <value> --by studio`. It is declared `manual_only`, with effect `local-write`.

It prints one JSON object: `{ok, changed, repo, key, old, new, by, ts}`. Setting a key to the value it already has gives `changed: false` and logs nothing.

It refuses with exit 1 and writes nothing for:
- an unknown key or value;
- a slug that is not `owner/repo`;
- a `--by` other than setup, studio or owner;
- `merge=auto` while it is unavailable;
- a profile file it cannot read (it never overwrites one);
- a lock held by another writer.

## What the merge gate does with it

`gate-eval` reads the profile itself, keyed by the PR URL's `owner/repo`, through `automation-profile.sh gate-read`. That is the one parser, and no caller can hand the gate a value (`required_reviews` in `ctx.json` is a refused gate-owned key).

| Profile read | Gate behaviour |
|---|---|
| The read fails: reader absent, malformed file, unknown schema, invalid entry | Parks `profile_unreadable` |
| `merge: never` | Parks `merge_disabled_by_profile` before condition 1 |
| `required_reviews: N` (N > 0), fewer than N qualifying approvals on the live head | Parks `required_reviews_unmet <have>/<N>` (condition 3) |
| `required_reviews: N` (N > 0), the review list or PR author unreadable | Parks `reviews_unreadable` (condition 3) |
| `trust_unprotected: true` | Condition 4 holds on an unprotected base, as with `--trust-unprotected`; condition 6 still parks |
| No file, no entry for this repo, or HOME unset (no user scope) | Today's gate, unchanged |

The seven conditions, `--auto-merge`'s opt-in and the single executor are unchanged: `skills/automate-loop/modes-and-merge-gate.md` §10.

## Limits stated plainly

Anything running as the owner can still write `<scope>/automation.json` directly. The single writer and its log make such a change visible (`log_matches_profile: false`); they do not make it impossible.

Not yet in the profile:
- `after_merge`
- `cleanup`
- `ignore_checks`
- `required_checks`
- the `/setup automate` module

They stay in requirement 2026-12-05-093304, and `merge: auto` waits for 093301.
