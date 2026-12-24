# The PR claim — v1

This is the spec of Loomwright's PR claim. It is the authority: the implementation is
`loomwright/scripts/pr-claim.sh` (its header restates the rules it runs), the suite is
`loomwright/scripts/test-pr-claim.sh`, and the format fixtures are
`loomwright/scripts/fixtures/pr-claim/pr-claim-contract-v1.json` and `…/lease-until-vectors.json`. When this
file and the code disagree, the code is the bug.

A claim says "one automation is working this PR; everyone else keep off". It needs only GitHub: one issue
comment on the PR carrying a marker, plus a label for search. Any tool that writes and reads the marker the
way this file says shares the claim with Loomwright.

## Marker format

One issue comment on the PR whose body carries:

```
<!-- loomwright-claim v1 holder=<id> kind=<kind> lease_until=<YYYY-MM-DDTHH:MM:SSZ> -->
```

- `holder` matches `^[A-Za-z0-9._:@/+-]{1,100}$` (HOLDER_RE).
- `kind` is one of the v1 kinds: `loomwright` (what Loomwright writes) or `orca-bot` (written by another tool
  that follows v1; read the same way). Any other kind never counts.
- `lease_until` is UTC with second precision and a `Z`: see "Liveness".
- Fields are separated by exactly one space. The first match of
  `<!-- loomwright-claim v1 holder=(\S+) kind=(\S+) lease_until=(\S+) -->` in the body (MARKER_RE) is the
  marker; a later match in the same comment is ignored.
- The comment's second line is human text ending in `Contract: <link to this file>`; readers ignore it.
- The `loomwright:claimed` label is added on a take and removed when no live marker is left. It exists for
  search only: no decision is ever made from it.

## Who counts

A marker counts only when its comment's author is trusted:

- `author_association` is `OWNER`, `MEMBER` or `COLLABORATOR`; or
- `user.login` equals one login listed in `LOOMWRIGHT_CLAIM_TRUSTED_BOTS` exactly (case-sensitive) **and**
  `user.type` is `Bot`.

A GitHub App always comments as `CONTRIBUTOR` and can never be a collaborator, so a run that writes as an App
needs its exact login listed. Each listed entry must be `<name>[bot]` with only letters, digits and hyphens in
`<name>`: `[bot]` is the suffix GitHub reserves for Apps, so a person cannot hold such a login. Any other entry
(no suffix, the bare suffix, a space or a line break in it) is ignored, and the helper writes one
`pr-claim: trusted_bot_invalid value=<v>` line on stderr per such entry per run. A
listed login on a `User`-typed comment never counts, nor does a login that only contains a listed one (as a
prefix or suffix), nor a different case. With the setting unset or empty, only the three associations count.

## Liveness

A counting marker is live while `now < lease_until`. `lease_until` counts only in the one form above,
`YYYY-MM-DDTHH:MM:SSZ`, and only when it is a real UTC time: its epoch seconds, formatted back the same way,
give the same string. So `2026-02-30…`, hour `24`, second `60`, a fraction (`.000Z`), any offset (even
`+00:00`), a lowercase `z` or `t`, a date alone or a time without seconds never count. A marker with such a
lease is not a claim at all. A writer always writes whole seconds in that form.

A lease is at most 120 minutes past the time it is written.

## The holder

The holder of a PR is the **earliest-created live counting marker** (by the comment's `created_at`, then the
lower comment id). An expired marker never holds, even when it is the earliest. Everyone else is "held by
another".

Loomwright's own holder ids start with `loomwright@`: `--holder <id>`, else `LOOMWRIGHT_CLAIM_HOLDER` from the
session env, else (only the `holder` query, given `--run-id`) a generated `loomwright@<host>/<run-id>`. A
value that is not `loomwright@…` or fails HOLDER_RE is refused, never rewritten. The holder travels in the
session env only: no printed instruction or prompt carries a `LOOMWRIGHT_CLAIM_HOLDER=` command prefix.

## A dead holder on this machine

A drain that is killed (`kill -9` runs no trap), crashes or loses its session never runs `release`, so its
marker would stay live until its lease ran out. So `take`, `renew` and `renew-if-due` (also when not due) record, in a file of
this machine (`LOOMWRIGHT_CLAIM_LOCAL_DIR`), the process the claim lives as long as: `LOOMWRIGHT_HOLDER_PID`
when it names a live process, else the harness's own session pid (the one `run-lock.sh` records as `claude_pid`), else nothing. The record holds the
holder id, the host, the pid and the pid's start time (`env TZ=UTC0 LC_ALL=C ps -o lstart=`, as `run-lock.sh`
records it).

When a `take` on the same host finds the PR held by a holder with such a record, and that process is not
running (`kill -0` fails, or the pid now belongs to a process with another start time), it releases that
holder on its behalf: it deletes every marker of that holder (a failed delete answers `held`, exit 10) and
then takes the PR as a free one, adding ` reclaimed_dead=<holder>` to its `taken` line and one
`pr-claim: reclaimed holder=…` stderr line. The holder rule itself is unchanged: once those markers are gone
the PR is free by the rule above, for every reader. A holder with no record here (another machine, a bot, a
session that named no process) is never judged: its lease decides. `release`, and a park the on-park hook
took over, delete our record.

## Operations

Every operation that takes a `<pr_url>` (`https://github.com/<owner>/<repo>/pull/<n>`) checks the scope
first (see "Scope"): out of scope it prints `skipped reason=out_of_scope`, makes no GitHub call and exits 0.

| Operation | What it does | Result line, exit |
|---|---|---|
| `take` | Held by a holder whose recorded process on this host is gone: release it first (see "A dead holder on this machine"). Free PR: delete expired markers (best effort), post our marker, re-read; we hold it only if ours is now the holder (a rival created earlier that shows up late wins: ours is deleted). Ours already live: a renew. Adds `loomwright:claimed`, removes `loomwright:parked`. | `taken …` / `renewed …` 0; `held … [reason=lost-race]` 10; `unreadable …` 12 |
| `renew` | Our claim live: edit our marker in place with a fresh lease, delete our duplicates. Never revives an expired claim. | `renewed …` 0; `held …` 10; `expired` / `not_held` 11 |
| `renew-if-due` | `renew`, only when under half the lease is left. | `not_due …` or `renewed …` 0; 10; 11 |
| `assert` | 0 only when we hold it with at least 5 minutes left. Writes nothing. | `asserted …` 0; 10; `expiring` / `expired` / `not_held` 11 |
| `release` | Delete every marker of ours; remove `loomwright:claimed` when no live marker is left. Fail-SAFE. | `released removed=<n> label=<…>` or `release_failed …`, always 0 |
| `release --parked` | The park (below). Fail-SAFE. | always 0 |
| `scope` | The scope check alone: no holder, lease, clock or GitHub call. | `in_scope` or `skipped reason=…`, 0 |
| `holder` | Print the resolved holder. | the id, 0; 2 when none resolves |
| `session-check <holder>` | 0 when the session's `LOOMWRIGHT_CLAIM_HOLDER` is `<holder>`. | 0; `session_mismatch …` 13 |
| `probe-url <checkout>` | The scope probe URL of the checkout's `origin` (`…/pull/1`). | the URL, 0; nothing, 1 |

Exit 2 is a usage error (bad arguments, a bad `<pr_url>`, an invalid holder, a lease setting outside 10–120),
except under `release`, which prints `release_failed reason=…` and exits 0. Exit 12 (`unreadable reason=<first
error line>`) is a read or write that failed in scope: fail CLOSED. A transient GitHub error (a connection
error or an HTTP 5xx) on a read or an idempotent write is tried again (`LOOMWRIGHT_CLAIM_NET_RETRY_DELAYS`); a
create (POST) is tried once, so a lost answer can never post a second marker. A failed label add or removal
never undoes a take: it is reported on the result line (`claimed_label=add_failed`,
`parked_label=remove_failed`) and on stderr.

## Scope

The claim is opt-in. It runs only on a repo whose owner is listed in `LOOMWRIGHT_CLAIM_OWNERS` (comma or space
separated, case-insensitive). Unset or empty lists no owner: every repo is out of scope and every operation
above is a no-op (`skipped reason=out_of_scope`, no GitHub call, exit 0). With no `gh` binary, an in-scope call
prints `skipped reason=gh_unavailable`, exit 0. The scope check runs before the holder and lease are
validated, so an out-of-scope call is a total no-op.

## The park — `release --parked [--reason <text>]`

The park ends a run's work on a PR it hands back to a person (a gate park). It frees the claim or hands it to
another tool, then adds `loomwright:parked`. It exits 0 on every path. Out of scope or without `gh` it prints
the `skipped reason=…` line and calls nothing.

1. **No hook** (`LOOMWRIGHT_CLAIM_ON_PARK` unset or empty): the fallback (4) with `handover=skipped
   reason=no_hook`. No head read, no hook, no other process, no settings file read.
2. **The hook** must resolve (`command -v`) to an executable regular file, else `skipped
   reason=hook_not_executable`. Then one live head read (`gh pr view <n> -R <owner/repo> --json headRefOid`),
   lowercased, must be 40 hex characters, else `skipped reason=head_unreadable` (without `jq` the head cannot
   be read, so this is the reason).
3. **Run the hook once** under the watchdog (`LOOMWRIGHT_CLAIM_WATCHDOG_S`), as the leader of its own process
   group. A hook past the watchdog is killed with its whole process tree **and** everything left in its process
   group, so a process it backgrounded before it hung dies too, even one re-parented out of its tree. So is a hook
   still running when `pr-claim.sh` itself is ended. A hook that **exits on its own**, with any exit code, has
   nothing signalled: a process it backgrounded and left running (a handover such as `nohup worker &`) is the
   hook's to own and outlives `pr-claim.sh`. A hook that must not leave work behind cleans up after itself. A
   process that left the group (`setsid`) is out of reach on every path, and a SIGKILL to `pr-claim.sh` runs no
   cleanup, so then a running hook outlives it. The hook runs as

   ```
   env repo=<owner/repo> pr=<n> holder=<holder> head=<sha> reason=<one line, at most 200 chars> <hook>
   ```

   with stdin `/dev/null` and no arguments (`reason` is `--reason` collapsed to one line, else `unspecified`).
   Only **exit 0 with exactly one JSON object on stdout whose top-level `ok` is the boolean `true`** is a
   takeover. The hook then owns every marker on the PR, Loomwright's included, so Loomwright deletes nothing
   and only adds the parked label: `released parked=added|failed handover=done`.
   Anything else is refused, and the fallback runs with `handover=refused` and one reason:
   `timeout` (killed by the watchdog, which reports exit 124), `hook_failed` (a non-zero exit, or a kill the
   watchdog did not report as 124), `hook_no_answer` (exit 0, no output), or
   `hook_not_ok` (exit 0 with any other output: `{"ok":"true"}`, `{}`, text, two objects, an array).
4. **Fallback:** the plain release FIRST (every marker of this holder deleted), THEN the parked label:
   `released parked=added|failed handover=skipped|refused reason=<reason>[ release_failed=…| delete_failed=<n>]`.
   The PR is never left with two holders.

The closed reason list: `no_hook`, `hook_not_executable`, `head_unreadable` (`skipped`: the hook did not
run); `hook_failed`, `hook_not_ok`, `hook_no_answer`, `timeout` (`refused`: it ran). Every park except an
out-of-scope one and `handover=done` writes one stderr line
`pr-claim: park handover=<h> reason=<r> pr=<owner/repo>#<n>`.

The hook is how another tool takes a parked PR over (its own merge bot, a queue): that tool ships the hook in
its own repo, and the owner names it in `LOOMWRIGHT_CLAIM_ON_PARK`. Loomwright reads no other tool's settings.

## Settings

All settings are env, read from the session that runs the claim; launchers pass them to children by plain
inheritance, never as a command prefix inside a prompt.

| Setting | Meaning | Default |
|---|---|---|
| `LOOMWRIGHT_CLAIM_OWNERS` | Repo owners the claim runs on (comma or space separated, case-insensitive). | unset: no repo (the claim is off) |
| `LOOMWRIGHT_CLAIM_TRUSTED_BOTS` | Exact bot logins (comma separated, each ending `[bot]`) whose `Bot`-typed comments count. | unset: only OWNER / MEMBER / COLLABORATOR |
| `LOOMWRIGHT_CLAIM_ON_PARK` | The executable the park runs to hand the PR over. | unset: no handover; the park releases |
| `LOOMWRIGHT_CLAIM_HOLDER` | This session's holder id (`loomwright@…`). | none: `take` and its kin need it |
| `LOOMWRIGHT_CLAIM_LEASE_MIN` | Lease length in whole minutes, 10–120. | 60 |
| `LOOMWRIGHT_CLAIM_WATCHDOG_S` | The on-park hook's watchdog, whole seconds 1–999 (any other value: the default). | 20 |
| `LOOMWRIGHT_CLAIM_LOCAL_DIR` | Where this machine's holder records live (see "A dead holder on this machine"). | `pr-claim-holders` under `LOOMWRIGHT_MACHINE_STATE_DIR` (`~/.local/state/loomwright/machine`) |
| `LOOMWRIGHT_HOLDER_PID` | The process a claim taken from this session lives as long as. | unset: the harness's session pid, else no record |
| `LOOMWRIGHT_CLAIM_NET_RETRY_DELAYS` | Seconds to wait before each retry of a transient GitHub error; empty is no retry. | `5 15 30 60` |

Test seams, not settings: `LOOMWRIGHT_GH_BIN` (the `gh` binary) and `LOOMWRIGHT_CLAIM_NOW` (epoch seconds
standing in for the clock).

## Changing this spec

The marker format, the lease rules, the holder rule and the exit codes are v1 and shared with every tool that
reads the marker: change them only with a new marker version. Who counts, the scope and the park are
Loomwright's own and change here, in the helper and in its suite in the same change.
