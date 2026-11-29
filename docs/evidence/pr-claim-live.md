# pr-claim.sh: live round trip (Validation 2), 2026-11-29

Verdict: PASS for Validation 2

Every leg of Validation 2 ran live against throwaway PRs in `vikashruhilgit/studio-sandbox`: #39 for legs 1–6,
#40 for the `handoff=sent` leg and #41 for the leg-6 rerun. All three PRs were closed unmerged, with their
branches deleted and no claim marker left. Two parts are covered by something other than a direct live check.
Both are listed under "Not checked" below: the Orca panel display, and the claim guard's checkout commit.

Environment: macOS, `gh` signed in as the owner of `vikashruhilgit/studio-sandbox`, Orca CLI 1.4.277, `node`
v24.11.1. The loomwright-orca checkout comes from the installed claim-guard hook (`checkout=claim_guard`). The
runs came from an `/automate` session that is itself an **Orca-dispatched worker**, which turned out to matter
(leg 7). Holder `A` is `loomwright@MacBook-Pro/pr-claim-live-A` and holder `B` is
`loomwright@MacBook-Pro/pr-claim-live-B`. `state.sh` prints the PR's claim markers and `loomwright:*` labels.

## Contract change found by this run: the handoff goes out as `--type status`

The first `handoff=sent` attempt (leg 7a below, on the PR head as Supervisor shipped it, `57605fd`) sent
`--type handoff`. Orca refused the send. The refusal comes from the sender: a dispatched worker may not give a job
away, and the send inherits the session's Orca identity. The helper's fallback behaved as specified
(`handover=done handoff=failed restored=true`, the parked label on, exit 0). But an `/automate` run that is itself
an Orca worker could then never hand a parked PR to `pr-merge` (loomwright#1035). orca-plugin-dev chose the
contract fix: the send is now `--type status --subject "loomwright-handoff <o/r>#<n>"`, and `pr-merge` takes any
message whose body starts with `loomwright-handoff v1` as its job, whatever the type. Contract:
[HANDOFF.md](https://github.com/vikashruhilgit/loomwright-orca/blob/main/docs/HANDOFF.md); status variant:
[loomwright-orca#13](https://github.com/vikashruhilgit/loomwright-orca/pull/13), merged as [5fc2530](https://github.com/vikashruhilgit/loomwright-orca/commit/5fc2530). Leg 7b re-ran the leg on the fixed code, and the handoff arrived.

The default merge bot stays `pr-merge` (`MERGE_BOT="${LOOMWRIGHT_ORCA_MERGE_BOT:-pr-merge}"`). `bot:Tony` was
reached only through the test-time `LOOMWRIGHT_ORCA_MERGE_BOT=Tony` override. The `TEST orca-claim 01` subject
prefix was added by a scratch pass-through wrapper on the existing `ORCA_CLI_COMMAND` seam. The wrapper rewrites
only the `--subject` value and passes the body through unchanged; no production code was changed to do this.

## Legs 1–4: take on a stale `loomwright:parked`, refused second holder, renew, plain park (PR #39)

Leg 4 sets `LOOMWRIGHT_ORCA_PARK_HANDOFF=0`, so the park is the plain release-then-label with no bot messaged.

```
== before
labels: loomwright:parked
== 1. take (holder A) on a PR carrying a stale loomwright:parked
$ bash loomwright/scripts/adapters/orca/pr-claim.sh take https://github.com/vikashruhilgit/studio-sandbox/pull/39 --holder loomwright@MacBook-Pro/pr-claim-live-A
taken holder=loomwright@MacBook-Pro/pr-claim-live-A lease_until=2026-11-29T11:10:09Z comment=7254254129
exit=0
marker comment=7254254129 <!-- loomwright-claim v1 holder=loomwright@MacBook-Pro/pr-claim-live-A kind=loomwright lease_until=2026-11-29T11:10:09Z -->
labels: loomwright:claimed
== 2. a second holder's take is refused
$ bash loomwright/scripts/adapters/orca/pr-claim.sh take https://github.com/vikashruhilgit/studio-sandbox/pull/39 --holder loomwright@MacBook-Pro/pr-claim-live-B
held holder=loomwright@MacBook-Pro/pr-claim-live-A kind=loomwright lease_until=2026-11-29T11:10:09Z
exit=10
marker comment=7254254129 <!-- loomwright-claim v1 holder=loomwright@MacBook-Pro/pr-claim-live-A kind=loomwright lease_until=2026-11-29T11:10:09Z -->
labels: loomwright:claimed
== 3. renew (holder A)
$ bash loomwright/scripts/adapters/orca/pr-claim.sh renew https://github.com/vikashruhilgit/studio-sandbox/pull/39 --holder loomwright@MacBook-Pro/pr-claim-live-A
renewed holder=loomwright@MacBook-Pro/pr-claim-live-A lease_until=2026-11-29T11:10:16Z comment=7254254129
exit=0
marker comment=7254254129 <!-- loomwright-claim v1 holder=loomwright@MacBook-Pro/pr-claim-live-A kind=loomwright lease_until=2026-11-29T11:10:16Z -->
labels: loomwright:claimed
== 4. release --parked (handoff disabled: LOOMWRIGHT_ORCA_PARK_HANDOFF=0, so no bot is messaged)
$ LOOMWRIGHT_ORCA_PARK_HANDOFF=0 bash loomwright/scripts/adapters/orca/pr-claim.sh release https://github.com/vikashruhilgit/studio-sandbox/pull/39 --parked --reason 'live round trip leg 4' --holder loomwright@MacBook-Pro/pr-claim-live-A
released parked=added handover=skipped handoff=skipped reason=disabled checkout=none
pr-claim: park handover=skipped handoff=skipped reason=disabled pr=vikashruhilgit/studio-sandbox#39
exit=0
labels: loomwright:parked
```

## Legs 5–6: Orca missing (`orca_unavailable`), and a merge bot that does not exist (PR #39)

```
== 5. second take, then release --parked with ORCA_CLI_COMMAND pointed at a missing path
$ bash loomwright/scripts/adapters/orca/pr-claim.sh take https://github.com/vikashruhilgit/studio-sandbox/pull/39 --holder loomwright@MacBook-Pro/pr-claim-live-A
taken holder=loomwright@MacBook-Pro/pr-claim-live-A lease_until=2026-11-29T11:10:37Z comment=7254259301
exit=0
marker comment=7254259301 <!-- loomwright-claim v1 holder=loomwright@MacBook-Pro/pr-claim-live-A kind=loomwright lease_until=2026-11-29T11:10:37Z -->
labels: loomwright:claimed
$ env -u LOOMWRIGHT_ORCA_CHECKOUT -u LOOMWRIGHT_ORCA_DEV_BOT ORCA_CLI_COMMAND=/nonexistent/orca bash loomwright/scripts/adapters/orca/pr-claim.sh release https://github.com/vikashruhilgit/studio-sandbox/pull/39 --parked --reason 'live round trip leg 5' --holder loomwright@MacBook-Pro/pr-claim-live-A
released parked=added handover=skipped handoff=skipped reason=orca_unavailable checkout=claim_guard
pr-claim: park handover=skipped handoff=skipped reason=orca_unavailable pr=vikashruhilgit/studio-sandbox#39
exit=0
labels: loomwright:parked
== 6. take, then release --parked with the merge bot pointed at a bot that does not exist
$ bash loomwright/scripts/adapters/orca/pr-claim.sh take https://github.com/vikashruhilgit/studio-sandbox/pull/39 --holder loomwright@MacBook-Pro/pr-claim-live-A
taken holder=loomwright@MacBook-Pro/pr-claim-live-A lease_until=2026-11-29T11:10:48Z comment=7254261217
exit=0
marker comment=7254261217 <!-- loomwright-claim v1 holder=loomwright@MacBook-Pro/pr-claim-live-A kind=loomwright lease_until=2026-11-29T11:10:48Z -->
labels: loomwright:claimed
$ env -u LOOMWRIGHT_ORCA_CHECKOUT -u LOOMWRIGHT_ORCA_DEV_BOT -u ORCA_CLI_COMMAND LOOMWRIGHT_ORCA_MERGE_BOT=lw-no-such-bot-20261129 bash loomwright/scripts/adapters/orca/pr-claim.sh release https://github.com/vikashruhilgit/studio-sandbox/pull/39 --parked --reason 'live round trip leg 6' --holder loomwright@MacBook-Pro/pr-claim-live-A
released parked=added handover=done handoff=failed reason=error: runtime_error: There is no bot named lw-no-such-bot-20261129 on this computer (its bots: bot:Tony, bot:lw-dev, bot:studio-dev, bot:orca-plugin-dev, bot:ad-hoc, bot:sys-keeper), so pick one of t restored=true checkout=claim_guard
pr-claim: park handover=done handoff=failed reason=error: runtime_error: There is no bot named lw-no-such-bot-20261129 on this computer (its bots: bot:Tony, bot:lw-dev, bot:studio-dev, bot:orca-plugin-dev, bot:ad-hoc, bot:sys-keeper), so pick one of t pr=vikashruhilgit/studio-sandbox#39
exit=0
labels: loomwright:parked
```

Leg 6 rerun on the `--type status` code, on PR #41. Leg 6 is the only one of legs 1–6 whose path reaches the
changed send line; the fix changed nothing else on the paths legs 1–5 take.

```
== 6 (rerun on the --type status code, PR #41). take, then release --parked with the merge bot pointed at a bot that does not exist
$ bash loomwright/scripts/adapters/orca/pr-claim.sh take https://github.com/vikashruhilgit/studio-sandbox/pull/41 --holder loomwright@MacBook-Pro/pr-claim-live-A
taken holder=loomwright@MacBook-Pro/pr-claim-live-A lease_until=2026-11-29T11:16:43Z comment=7254327227
exit=0
marker comment=7254327227 <!-- loomwright-claim v1 holder=loomwright@MacBook-Pro/pr-claim-live-A kind=loomwright lease_until=2026-11-29T11:16:43Z -->
labels: loomwright:claimed
$ env -u LOOMWRIGHT_ORCA_CHECKOUT -u LOOMWRIGHT_ORCA_DEV_BOT LOOMWRIGHT_ORCA_MERGE_BOT=lw-no-such-bot-20261129 bash loomwright/scripts/adapters/orca/pr-claim.sh release https://github.com/vikashruhilgit/studio-sandbox/pull/41 --parked --reason 'live round trip leg 6' --holder loomwright@MacBook-Pro/pr-claim-live-A
released parked=added handover=done handoff=failed reason=error: runtime_error: There is no bot named lw-no-such-bot-20261129 on this computer (its bots: bot:Tony, bot:lw-dev, bot:studio-dev, bot:orca-plugin-dev, bot:ad-hoc, bot:sys-keeper), so pick one of t restored=true checkout=claim_guard
pr-claim: park handover=done handoff=failed reason=error: runtime_error: There is no bot named lw-no-such-bot-20261129 on this computer (its bots: bot:Tony, bot:lw-dev, bot:studio-dev, bot:orca-plugin-dev, bot:ad-hoc, bot:sys-keeper), so pick one of t pr=vikashruhilgit/studio-sandbox#41
exit=0
labels: loomwright:parked
```

## Leg 7a: `handoff=sent` attempt with `--type handoff`, refused by Orca (PR #39, pre-fix code)

The wrapper of this first attempt ran the real CLI's shim, which re-entered `$ORCA_CLI_COMMAND` once; the second
argv line shows that double prefix. The wrapper was fixed for leg 7b. Orca refused both calls, and nothing was
delivered.

```
== 7. take, then release --parked handed to bot:Tony (subject prefixed through the ORCA_CLI_COMMAND seam)
$ bash loomwright/scripts/adapters/orca/pr-claim.sh take https://github.com/vikashruhilgit/studio-sandbox/pull/39 --holder loomwright@MacBook-Pro/pr-claim-live-A
taken holder=loomwright@MacBook-Pro/pr-claim-live-A lease_until=2026-11-29T11:11:22Z comment=7254267571
exit=0
marker comment=7254267571 <!-- loomwright-claim v1 holder=loomwright@MacBook-Pro/pr-claim-live-A kind=loomwright lease_until=2026-11-29T11:11:22Z -->
labels: loomwright:claimed
$ env -u LOOMWRIGHT_ORCA_CHECKOUT -u LOOMWRIGHT_ORCA_DEV_BOT LOOMWRIGHT_ORCA_MERGE_BOT=Tony ORCA_CLI_COMMAND=<scratch>/orca-test-prefix bash loomwright/scripts/adapters/orca/pr-claim.sh release https://github.com/vikashruhilgit/studio-sandbox/pull/39 --parked --reason 'live round trip leg 7: TEST orca-claim 01, do not merge' --holder loomwright@MacBook-Pro/pr-claim-live-A
released parked=added handover=done handoff=failed reason=error: runtime_error: Giving the job away is the call of the bot that started you, so report to it, or send --type question or --type status if you only need an answer or want to inform. Orchestration restored=true checkout=claim_guard
pr-claim: park handover=done handoff=failed reason=error: runtime_error: Giving the job away is the call of the bot that started you, so report to it, or send --type question or --type status if you only need an answer or want to inform. Orchestration pr=vikashruhilgit/studio-sandbox#39
exit=0
labels: loomwright:parked
```

## Leg 7b: `handoff=sent` to `bot:Tony` with `--type status` (PR #40, fixed code)

```
== 7. take, then release --parked handed to bot:Tony (--type status; subject prefixed through the ORCA_CLI_COMMAND seam)
$ git rev-parse --short HEAD
57605fd
 loomwright/scripts/adapters/orca/pr-claim.sh | 11 +++++++----
 1 file changed, 7 insertions(+), 4 deletions(-)
$ bash loomwright/scripts/adapters/orca/pr-claim.sh take https://github.com/vikashruhilgit/studio-sandbox/pull/40 --holder loomwright@MacBook-Pro/pr-claim-live-A
taken holder=loomwright@MacBook-Pro/pr-claim-live-A lease_until=2026-11-29T11:14:44Z comment=7254305165
exit=0
marker comment=7254305165 <!-- loomwright-claim v1 holder=loomwright@MacBook-Pro/pr-claim-live-A kind=loomwright lease_until=2026-11-29T11:14:44Z -->
labels: loomwright:claimed
$ env -u LOOMWRIGHT_ORCA_CHECKOUT -u LOOMWRIGHT_ORCA_DEV_BOT LOOMWRIGHT_ORCA_MERGE_BOT=Tony ORCA_CLI_COMMAND=<scratch>/orca-test-prefix bash loomwright/scripts/adapters/orca/pr-claim.sh release https://github.com/vikashruhilgit/studio-sandbox/pull/40 --parked --reason 'TEST orca-claim 01: live handoff leg, do not merge' --holder loomwright@MacBook-Pro/pr-claim-live-A
released parked=added handover=done handoff=sent checkout=claim_guard
exit=0
marker comment=7254306192 <!-- loomwright-claim v1 holder=Tony kind=orca-bot lease_until=2026-11-29T11:14:51Z -->
labels: loomwright:claimed,loomwright:parked
```

The argv the real CLI received (the wrapper's log), then the body as sent on stdin:

```
argv: orchestration send --to bot:Tony --type status --subject TEST\ orca-claim\ 01\ loomwright-handoff\ vikashruhilgit/studio-sandbox#40 --body-file -
```

```
loomwright-handoff v1
repo: vikashruhilgit/studio-sandbox
pr: 40
project: studio-sandbox
dev-bot: none
head: ef6bb8af66377041a8888517adb780c0306285c1
round: 1
reason: TEST orca-claim 01: live handoff leg, do not merge
holder: loomwright@MacBook-Pro/pr-claim-live-A
```

Tony's confirmation, relayed by the coordinator, verbatim:

> Received at Tony as --type status from structworker_319ae628, subject 'TEST orca-claim 01 loomwright-handoff vikashruhilgit/studio-sandbox#40'. Body parsed: header 'loomwright-handoff v1'; repo vikashruhilgit/studio-sandbox; pr 40; project studio-sandbox; dev-bot none; head ef6bb8af66377041a8888517adb780c0306285c1; round 1; reason 'TEST orca-claim 01: live handoff leg, do not merge'; holder loomwright@MacBook-Pro/pr-claim-live-A. Checked on GitHub: studio-sandbox#40 is OPEN ef6bb8af66377041a8888517adb780c0306285c1, so head matches. Nothing merged.

## Cleanup

```
== 8. cleanup: release Tony's claim, close the PR, delete its branch
$ LOOMWRIGHT_CLAIM_HOLDER=Tony node <checkout>/cli/lib/cli/src/claim-step.js release --repo vikashruhilgit/studio-sandbox --pr 40
{
  "ok": true,
  "released": true,
  "removed": 1,
  "labelRemoved": true
}
exit=0
labels: loomwright:parked
✓ Closed pull request vikashruhilgit/studio-sandbox#40 (TEST orca-claim 01: throwaway for pr-claim.sh handoff leg (loomwright #1034))
✓ Deleted branch pr-claim-live-20261129c
state: CLOSED
{"message":"Branch not found","documentation_url":"https://docs.github.com/rest/branches/branches#get-a-branch","status":"404"}gh: Branch not found (HTTP 404)
#39 open=CLOSED markers=0
#40 open=CLOSED markers=0
cleanup #41: CLOSED, markers=0
```

PR #39 was closed and its branch deleted earlier: `gh pr close 39 -R vikashruhilgit/studio-sandbox --delete-branch`,
which returned `✓ Closed pull request …#39` and `✓ Deleted branch pr-claim-live-20261129b`. The earlier
branch `pr-claim-live-20261129`, from the first, guard-blocked attempt, was deleted before any PR was opened.

## Probes that ran before the live round trip (no effect on any PR)

These probes ran before the helper moved to `loomwright/scripts/adapters/orca/pr-claim.sh`, so their transcripts show the old path.

### 1. The real environment passes every park pre-check, and the checkout comes from the claim guard

The probe ran against PR number 99999 of `vikashruhilgit/studio-sandbox`, which does not exist
(`gh api …/issues/99999` returned `Not Found (HTTP 404)` first). `LOOMWRIGHT_ORCA_CHECKOUT`,
`LOOMWRIGHT_CLAUDE_SETTINGS` and `ORCA_CLI_COMMAND` were unset, so the helper read the real Claude Code user
settings file and the real `orca`. The Orca CLI, `claim-step.js` (a regular file in the resolved checkout) and
`node` all passed. The live head read then failed, so the helper took the fallback and exited 0. Its release
and label calls hit the missing PR's 404, which wrote nothing.

```
$ env -u LOOMWRIGHT_ORCA_CHECKOUT -u LOOMWRIGHT_CLAUDE_SETTINGS -u ORCA_CLI_COMMAND bash loomwright/scripts/pr-claim.sh release https://github.com/vikashruhilgit/studio-sandbox/pull/99999 --parked --reason "live probe" --holder loomwright@MacBook-Pro/pr-claim-live-probe
pr-claim: release: gh: Not Found (HTTP 404)
pr-claim: parked_label=add_failed pr=vikashruhilgit/studio-sandbox#99999: gh: Not Found (HTTP 404)
released parked=failed handover=skipped handoff=skipped reason=head_unreadable checkout=claim_guard release_failed=gh: Not Found (HTTP 404)
pr-claim: park handover=skipped handoff=skipped reason=head_unreadable pr=vikashruhilgit/studio-sandbox#99999
exit=0
```

### 2. The real `claim-step.js handover` accepts the helper's exact argv and answers in the shape the helper reads

The command is the helper's handover call, with the holder in the child's env. On the missing PR the
reference CLI's first read fails, so it answers `ok: false` with exit 2. The helper reads exactly that
answer as `handover=refused` and takes the fallback (stub leg B8 `{"ok":false,"error":…}` exit 2).

```
$ env LOOMWRIGHT_CLAIM_HOLDER=<holder> node ~/Documents/work/personal/loomwright-orca/cli/lib/cli/src/claim-step.js handover --repo vikashruhilgit/studio-sandbox --pr 99999 --to lw-claim-live-nobot --lease-minutes 60
{"ok":false,"error":"gh api --paginate --slurp failed: gh: Not Found (HTTP 404)"}
exit=2
```

### 3. The real `orca orchestration send` refuses a bot that does not exist

This is the helper's send line, with the v1 body on stdin, sent to a bot name that `orca bot list` does not
show. Orca refused it with exit 1, which is the `handoff=failed` path (hand-back, then release; stub leg
B11(e)). The list of bot names and the request id are elided below.

```
$ printf 'loomwright-handoff v1\nrepo: vikashruhilgit/studio-sandbox\npr: 99999\n…' | orca orchestration send --to bot:lw-claim-live-nobot --type handoff --subject "handoff vikashruhilgit/studio-sandbox#99999" --body-file -
error: runtime_error: There is no bot named lw-claim-live-nobot on this computer (its bots: …), so pick one of those or do the work yourself. One on a paired computer needs --on <computer> before --to. Orchestration mutation request ID: ….
exit=1
```

## Not checked

- **The Orca panel showing the claim while it is held.** This needs the owner's Orca window. Instead, the marker
  and labels were read back from GitHub after every step, and `claim-step.js release` (the reference reader)
  found and removed Tony's marker on #40 (`"removed": 1`).
- **The claim guard's checkout is at `a1de67b` or later.** `git` is never run in that checkout. Instead, its
  `claim-step.js` ran `handover` and `release` live above, and both answered in the shape the helper reads.

## Known divergence from the reference reader

The helper counts a `lease_until` only in the strict form `YYYY-MM-DDTHH:MM:SSZ` (UTC, whole seconds, no
fraction) that also round-trips to a real UTC time (the jq def `lease_epoch_strict`, matching loomwright-orca#14
`4fc7093`); a `.<digits>Z` fraction no longer counts. `src/claim.ts` reads it with `Date.parse`, which also counts
`+00:00` offsets, minute precision (`…T13:00Z`), local times with no Z and fractional seconds.
`fixtures/pr-claim-contract-v1.json` pins the first three forms as not counting, and its `.123Z` case now reads
`counts: false`; `fixtures/lease-until-vectors.json` lists every accept and reject case. The fix to the upstream
`claim.ts` is a follow-up the coordinator is reporting to loomwright-orca.

## Story 02 — drains

V2 status: unrun. Validation 2 for the drains (a `/review-pr <pr> --until-mergeable` run against a live
`orca-bot` marker ending `ESCALATED` `claimed by <holder>`; the inline and the detached drain each taking the
claim, pushing a fix with `claim-guard` active and releasing it; an inline run in a session without
`LOOMWRIGHT_CLAIM_HOLDER` ending `claim_holder_not_in_session`; a hand-run `gh pr comment` refused while the claim
is live) did not run in this change. Its first prerequisite was missing: `gh pr list -R
vikashruhilgit/studio-sandbox --state open` answered `[]` on 2026-11-29 (re-checked the same day at review iteration 1: still `[]`), so there was no live sandbox PR and no
live `orca-bot` marker on one. Writing a marker by hand would not be an Orca bot's claim, so none was made. The
`claim-guard` hook is installed in the user settings (one `# loomwright-claim-guard` command). Until a run with
all of the above is recorded here, this section carries no verdict, and story 01's verdict above is not this
story's evidence. The static legs (`test-review-heal-next-step.sh` K and the four claim golden cases,
`test-dispatch-pr-review.sh` 49, `test-automate-trail.d/01-sidecar-trail-pr.sh`) cover the same paths against the
pr-claim.sh stand-in and, for `claim_holder_not_in_session`, against the real `pr-claim.sh`.

CLAIM.md proposal for orca-plugin-dev (recorded here, not sent by this change): adopt the accept and reject list
in `loomwright/scripts/adapters/orca/fixtures/lease-until-vectors.json` as CLAIM.md v1's `lease_until` test vectors.
