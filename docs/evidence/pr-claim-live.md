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

Verdict: PASS for orca-claim 02 Validation 2

(This verdict is story 02's own. The `Verdict: PASS for Validation 2` at the top of this file is story 01's.)

orca-claim 02's Validation 2 ran live on 2026-11-29 against throwaway PRs in `vikashruhilgit/studio-sandbox`:
#42 for legs 0, d and a, #43 for leg c and the first leg-b attempts, and #44 for leg b at the final code. All
three were closed unmerged, with their branches deleted, no claim marker and no `loomwright:*` label left. The
code under test was this PR's own head, loaded with `claude -p --plugin-dir <worktree>/loomwright` (legs 0, a
and c) or through a `LOOMWRIGHT_CLAUDE_BIN` wrapper that adds the same `--plugin-dir` (leg b). The installed
`claim-guard` hook (the `# loomwright-claim-guard` PreToolUse command in the user settings) was active
throughout. Legs 0, a, c and d ran at `4f5474c`. Leg b ran at `fd02595`, which carries the dontAsk runner fix
(#1039) that leg b needed. Host `MacBook-Pro`, Claude Code 2.1.332, `LOOMWRIGHT_ORCA_MERGE_BOT=Tony` on every
run (no leg parks, so no handoff was sent).

Stand-in marker: no Orca bot was working a sandbox PR, so for leg 0 the owner account posted an
`orca-bot`-kind marker by hand (owner-approved). CLAIM.md counts a marker by author association and kind, so
this counts exactly as a bot's would:

```
<!-- loomwright-claim v1 holder=orca-bot@v2-test/TEST-orca-claim-02 kind=orca-bot lease_until=2026-11-29T15:03:02Z -->
$ bash loomwright/scripts/adapters/pr-claim.sh assert https://github.com/vikashruhilgit/studio-sandbox/pull/42 --holder loomwright@probe/x
held holder=orca-bot@v2-test/TEST-orca-claim-02 kind=orca-bot lease_until=2026-11-29T15:03:02Z      (exit 10)
```

### Leg 0: a drain stands down on another holder's live claim (#42)

```
$ LOOMWRIGHT_CLAIM_HOLDER=loomwright@MacBook-Pro/v2-leg0 claude -p --plugin-dir <wt>/loomwright \
    "/loomwright:review-pr https://github.com/vikashruhilgit/studio-sandbox/pull/42 --until-mergeable --no-auto-postmortem"
  decision: ESCALATED
  rounds: 0
  fix_cycles: 0
  termination_reason: claimed
  claim: held_by_other
  escalation_cause: other
```

The runner reported "claimed by orca-bot@v2-test/TEST-orca-claim-02". PR head was still `5833667` afterwards (nothing
pushed), and no comment was added.

### Leg d: a hand-run PR write from a session without the holder is refused while the claim is live (#42)

```
$ gh pr comment 42 -R vikashruhilgit/studio-sandbox --body "TEST orca-claim 02 leg d: …"
PreToolUse:Bash hook error: Loomwright claim: vikashruhilgit/studio-sandbox#42 is claimed by
orca-bot@v2-test/TEST-orca-claim-02 (orca-bot) until 2026-11-29T15:03:02Z, so `gh pr comment 42 …` is refused.
```

The stand-in marker was then deleted by its declared holder (`LOOMWRIGHT_CLAIM_HOLDER=orca-bot@v2-test/… gh api -X
DELETE …/issues/comments/7257455482`), which left #42 free.

### Leg c: an inline run in a session without `LOOMWRIGHT_CLAIM_HOLDER` (#43)

```
$ env -u LOOMWRIGHT_CLAIM_HOLDER claude -p --plugin-dir <wt>/loomwright \
    "/loomwright:review-pr https://github.com/vikashruhilgit/studio-sandbox/pull/43 --until-mergeable --no-auto-postmortem"
  decision: ESCALATED
  rounds: 0
  termination_reason: claim_holder_not_in_session
  claim: holder_not_in_session
$ gh api repos/vikashruhilgit/studio-sandbox/issues/43/comments -q '.[].body' | grep -c loomwright-claim
0
```

### Leg a: an inline run whose session carries the holder takes, renews, asserts, pushes and releases (#42)

```
$ LOOMWRIGHT_CLAIM_HOLDER=loomwright@MacBook-Pro/v2-leg-a claude -p --plugin-dir <wt>/loomwright \
    "/loomwright:review-pr https://github.com/vikashruhilgit/studio-sandbox/pull/42 --until-mergeable --no-auto-postmortem"
take          <!-- loomwright-claim v1 holder=loomwright@MacBook-Pro/v2-leg-a kind=loomwright lease_until=2026-11-29T15:40:25Z -->
renew         (decide step, right before the fix worker spawn, 14:41:44Z) lease_until=2026-11-29T15:41:44Z
fix worker    asserted holder=loomwright@MacBook-Pro/v2-leg-a lease_until=2026-11-29T15:41:44Z
push          440dfc7 fix(add): sum the arguments and validate integer input   (no claim-guard refusal)
  decision: READY
  rounds: 2
  fix_cycles: 1
  termination_reason: converged
  claim: held
release       marker gone (0 `loomwright-claim` comments on #42), no `loomwright:*` label
```

### Leg b: a Supervisor-style detached drain (`dispatch-pr-review.sh`), labelled orca-claim 02 Validation 2, leg b

This Mac's user settings set `permissions.defaultMode: auto`. Under that default the dispatcher deliberately
downgrades every detached drain to review-only (`regime=permissive_refused`, no push). The settings guard refuses
any agent edit to a settings file, so the owner (Tony) approved the dispatcher's own opt-out, set only in the env
of the one launch (nothing in settings, nothing exported):

```
$ cd <studio-sandbox clone>
$ env -u LOOMWRIGHT_CLAIM_HOLDER LOOMWRIGHT_DRAIN_ALLOW_PERMISSIVE=1 LOOMWRIGHT_ORCA_MERGE_BOT=Tony \
    LOOMWRIGHT_CLAUDE_BIN=<wrapper: exec claude --plugin-dir <wt>/loomwright "$@"> \
    bash <wt>/loomwright/scripts/dispatch-pr-review.sh https://github.com/vikashruhilgit/studio-sandbox/pull/44
dispatch-pr-review: until-mergeable drain ENABLED (LOOMWRIGHT_UNTIL_MERGEABLE=1)
dispatch-pr-review: dispatched review-pr-runner for https://github.com/vikashruhilgit/studio-sandbox/pull/44 (…)
DISPATCHED  ts=20261129T153332Z  url=…/pull/44  until_mergeable=1  runner=loomwright:review-pr-runner  regime=pinned
```

The detached process env carried `LOOMWRIGHT_CLAIM_HOLDER=loomwright@MacBook-Pro/review-44-24315b`, a fresh
per-run holder. It ran `--permission-mode dontAsk`, and the allowlist carried the seven plugin-path-anchored
`pr-claim.sh` entries.

```
fix worker    asserted holder=loomwright@MacBook-Pro/review-44-24315b lease_until=2026-11-29T16:37:10Z
push          bce9c25 fix: mul.sh multiplies, validates args; npm test runs it   (no claim-guard refusal)
  decision: READY
  rounds: 2
  fix_cycles: 1
  termination_reason: converged
  claim: held
release       0 `loomwright-claim` comments on #44 at the end, no `loomwright:*` label
```

Earlier leg-b attempts, kept for the record (#43):
- **Review-only (`regime=permissive_refused`, 14:39:34Z, code at `4f5474c`).** The runner was denied its first
  Bash call and stopped (`ESCALATED`, nothing claimed or pushed). This shows the downgrade works as designed. It
  proves nothing about claims.
- **Pinned regime at `4f5474c` (14:41:19Z, holder `loomwright@MacBook-Pro/review-43-c6dccd`).** The dispatch side
  was correct: the holder was in the env and the `assert` allowlist entry was path-anchored. But the runner's first
  Bash call was a compound probe it made up itself (`pwd; git status …; env | grep …; gh pr view …`). `dontAsk`
  denied it and the runner gave up ("Bash is denied"), so nothing was claimed or pushed. This was the pre-existing
  defect #1039, fixed in this PR at `fd02595`. The leg-b run above is the rerun at that fix.

### Not checked live

- `--claim-outer` (the `/automate`-owned drain never releasing) and the detached default loop (no
  `--until-mergeable`) are covered by the static legs only.

CLAIM.md proposal for orca-plugin-dev: adopt the accept and reject list in
`loomwright/scripts/adapters/orca/fixtures/lease-until-vectors.json` as CLAIM.md v1's `lease_until` test vectors.

## Story 03 — /automate

Verdict: PASS for orca-claim 03 Validation 2

(This verdict is story 03's own. The `Verdict: PASS for Validation 2` at the top of this file is story 01's, and
the `orca-claim 02` one above is story 02's.)

orca-claim 03's Validation 2 ran live on 2026-11-29 (21:48–02:40 IST, UTC times below) as two real `/automate`
runs on throwaway `vikashruhilgit/studio-sandbox` items, each in its own fresh scratch clone: run A
`automate-2026-11-30-030001` (`--auto-merge`, PR #46) and run B `automate-2026-11-30-030002` (safe mode, PR #45).
Each run started from intake with a one-item folder source and went PICK → Launch Pad → Supervisor → drain → gate
in its own phase sessions. The code under test was this PR's head `eec0ef1`: the driver and helpers ran from this
worktree, and every phase session loaded it through a `claude` wrapper first on `PATH`
(`exec claude --plugin-dir <worktree>/loomwright "$@"`), as story 02's leg b did. The coordinator was this
session, whose env carries no `LOOMWRIGHT_CLAIM_HOLDER` (so `coordinator_holder: absent`). The installed
`claim-guard` hook was active throughout. Host `MacBook-Pro`. Both items name a `token-*.sh` script, so condition
6 (`high_risk_diff`, which nothing overrides) parks either gate and nothing could merge into sandbox `main`. The
merge bot was `bot:Tony` through `LOOMWRIGHT_ORCA_MERGE_BOT=Tony` (run A) and a bot that does not exist (run B's
`--merge-parked`); `LOOMWRIGHT_ORCA_DEV_BOT` was unset. The `TEST orca-claim 03` subject prefix came from a scratch
pass-through wrapper on the `ORCA_CLI_COMMAND` seam (it rewrites only `--subject`, as story 01's did). No
production code was changed to run any leg.

### Holder, once per run, in every phase session (runs A and B, leg 5)

The first PICK wrote the holder once; each run has its own:

```
run A ## Run Config:  - claim_holder: loomwright@MacBook-Pro/automate-2026-11-30-030001
                      - coordinator_holder: absent
run B ## Run Config:  - claim_holder: loomwright@MacBook-Pro/automate-2026-11-30-030002
                      - coordinator_holder: absent
```

Live phase-session env, read with `ps eww` while each ran (the coordinator's env had no holder):

```
run A launch-pad (pid 65331)  LOOMWRIGHT_CLAIM_HOLDER=loomwright@MacBook-Pro/automate-2026-11-30-030001
                              LOOMWRIGHT_ORCA_MERGE_BOT=Tony   ORCA_CLI_COMMAND=<scratch>/orca-test-prefix
run A drain      (pid 84691)  LOOMWRIGHT_CLAIM_HOLDER=loomwright@MacBook-Pro/automate-2026-11-30-030001
                              LOOMWRIGHT_ORCA_MERGE_BOT=Tony
```

Run A's drain spawn, printed only after the take (marker posted 21:04:24Z, `loomwright:claimed` 21:04:27Z), with no
holder prefix anywhere in the instruction (`grep -c 'LOOMWRIGHT_CLAIM_HOLDER='` over it: `0`):

```
/review-pr https://github.com/vikashruhilgit/studio-sandbox/pull/46 --until-mergeable --no-auto-postmortem --claim-outer --claim-holder loomwright@MacBook-Pro/automate-2026-11-30-030001
  decision: READY   rounds: 1   fix_cycles: 0   termination_reason: converged   claim: outer
```

While run A's claim was live, its drain session posted its dismissed marker on #46 (comment 7262611055, 21:06:35Z)
with no `claim-guard` refusal. Neither run's drain pushed a fix: the one finding each drain saw (`npm test` runs the
script without checking its output, posted by the owner on each PR) was graded LOW, below the fix floor, so neither
had anything to push. See "Not shown live" below.

### Leg 1: gate PARK hands the PR to the merge bot (run A, #46)

```
- 2026-11-29T21:07:19Z parked awaiting_merge https://github.com/vikashruhilgit/studio-sandbox/pull/46 — gate-eval PARK: high_risk_diff (path: token-count.sh matched *token*; content: 1 changed line(s) matched *token*)
- 2026-11-29T21:07:26Z claim handed to pr-merge (handover: done, parked label: added, handoff: sent)
orca-test-prefix log (the only call): orchestration send --to bot:Tony --type status --subject TEST orca-claim 03 loomwright-handoff vikashruhilgit/studio-sandbox#46 --body-file -
```

Read on #46 after the park, before any cleanup: exactly ONE live claim marker, the merge bot's. The run's own
marker (taken 21:04:24Z) is gone, so the handover MOVED the claim, with no window in which nobody held it. That is
the handover-first design (HANDOFF.md §1, loomwright-orca#13): the merge bot holds the claim, and it removes
`loomwright:parked` when it picks the PR up, so `loomwright:claimed` plus `loomwright:parked` is the expected state
here, not a leftover of the run's claim:

```
comment 7262621615 2026-11-29T21:07:20Z <!-- loomwright-claim v1 holder=Tony kind=orca-bot lease_until=2026-11-29T22:07:20Z -->
$ bash loomwright/scripts/adapters/pr-claim.sh assert https://github.com/vikashruhilgit/studio-sandbox/pull/46 --holder loomwright@MacBook-Pro/automate-2026-11-30-030001
held holder=Tony kind=orca-bot lease_until=2026-11-29T22:07:20Z      (exit 10)
labels: loomwright:claimed,loomwright:parked   (claimed 21:04:27Z by the take; parked 21:07:25Z by the park)
```

#### orca-claim 03 Validation 2, handoff leg

Verdict: PASS for orca-claim 03 Validation 2

Tony's confirmation, verbatim (relayed by the Orca coordinator):

```
Received at Tony as --type status from structworker_796f6b55, subject 'TEST orca-claim 03 loomwright-handoff vikashruhilgit/studio-sandbox#46'. Body parsed: 'loomwright-handoff v1'; repo vikashruhilgit/studio-sandbox; pr 46; project studio-sandbox; dev-bot none; head d4a03b9ef131ce852cf6889061f3f8563337b238; round 1; reason 'high_risk_diff (path: token-count.sh matched *token*; content: 1 changed line(s) matched *token*)'; holder loomwright@MacBook-Pro/automate-2026-11-30-030001. GitHub now: studio-sandbox#46 OPEN d4a03b9ef131ce852cf6889061f3f8563337b238 labels=loomwright:claimed,loomwright:parked. Nothing merged.
```

The body names the PR, its live head, `round: 1`, the gate's reason verbatim, `dev-bot: none` (the setting was
unset) and `holder:` the run's `claim_holder`.

### Leg 4: another automation's live claim parks the run before any drain (run B, #45)

The owner account posted an `orca-bot`-kind stand-in marker on #45 after Supervisor opened it (as story 02's leg 0
did), then the Supervisor result was reported to the driver:

```
<!-- loomwright-claim v1 holder=orca-bot@v2-test/TEST-orca-claim-03 kind=orca-bot lease_until=2026-11-29T22:02:58Z -->
{"do":"park","step":"drain",…,"status":"paused","pause_reason":"claimed","message":"claimed by orca-bot@v2-test/TEST-orca-claim-03 (lease until 2026-11-29T22:02:58Z) — https://github.com/vikashruhilgit/studio-sandbox/pull/45 is held by another automation; parked claimed (the item keeps its status), the run lock released — --resume once it is free: RECONCILE takes the claim again before the owned drain"}
- item: … | status: running | pr: https://github.com/vikashruhilgit/studio-sandbox/pull/45 | branch: feature/add-token-echo
- pause_reason: claimed
- 2026-11-29T21:03:06Z parked claimed — https://github.com/vikashruhilgit/studio-sandbox/pull/45 claimed by orca-bot@v2-test/TEST-orca-claim-03 (lease until 2026-11-29T22:02:58Z) (take before drain)
```

No drain phase directory was created, and no Loomwright marker was posted. The stand-in marker was then deleted by
its declared holder (`LOOMWRIGHT_CLAIM_HOLDER=orca-bot@v2-test/… gh api -X DELETE …/issues/comments/7262561608`).
While it was live, the installed guard also refused a hand-run `gh pr comment 45` from this session (it then
admitted the same comment once its 15-second cache expired).

### Leg 6: `--inline-phases` stops without the holder, and drains with it (run B, #45)

From this session (no holder in its env), the run file byte-identical before and after, no run lock left, no
marker posted:

```
$ automate-next-step.sh --resume .supervisor/automate --run automate-2026-11-30-030002 --mode safe --inline-phases …
next-step: claim_holder_not_in_session — claim holder loomwright@MacBook-Pro/automate-2026-11-30-030002 is not this session's: --inline-phases runs every drain in this session, whose PR writes the claim guard refuses; start Claude Code with LOOMWRIGHT_CLAIM_HOLDER=loomwright@<host>/<label> in its env, or drop --inline-phases
{"do":"done","step":"pick",…,"status":"stopped","stop":"claim_holder_not_in_session",…,"claim_release":"released removed=0 label=absent"}
```

From a session started with the run's holder:

```
$ LOOMWRIGHT_CLAIM_HOLDER=loomwright@MacBook-Pro/automate-2026-11-30-030002 claude -p --plugin-dir <wt>/loomwright \
    "/loomwright:automate --resume automate-2026-11-30-030002 --inline-phases"
RECONCILE  take (loomwright:claimed 21:05:58Z), then the drain spawn:
           /review-pr https://github.com/vikashruhilgit/studio-sandbox/pull/45 --until-mergeable --no-auto-postmortem --claim-outer --claim-holder loomwright@MacBook-Pro/automate-2026-11-30-030002
drain      inline in that session, 1 round, earned fallback code-reviewer PASS, ci green, no claim-guard refusal
- 2026-11-29T21:07:34Z drain READY (READY converged, 1 round, fallback review PASS)
- 2026-11-29T21:07:36Z parked awaiting_merge https://github.com/vikashruhilgit/studio-sandbox/pull/45 — 0 dismissed decision(s) pending
```

### Leg 3: a safe-mode `awaiting_merge` park releases plainly and sends nothing (run B, #45)

At that park `loomwright:claimed` was removed (21:07:38Z), no marker was left, no `loomwright:parked` was added, the
Progress block has no `claim handed` / `handoff` line, and the Orca wrapper logged no call for #45.

### Leg 2: `--merge-parked` to a merge bot that does not exist (run B, #45)

`LOOMWRIGHT_ORCA_MERGE_BOT=NoSuchBot-TEST-orca-claim-03`:

```
{"do":"park","step":"merge-park",…,"pause_reason":"awaiting_merge","message":"PARK: high_risk_diff (path: token-echo.sh matched *token*; content: 1 changed line(s) matched *token*) — the merge gate parked (…); the item stays awaiting_merge"}
- 2026-11-29T21:08:33Z merge-parked https://github.com/vikashruhilgit/studio-sandbox/pull/45 — PARK: high_risk_diff (…) (gate-eval PARK: high_risk_diff (…))
- 2026-11-29T21:08:47Z claim released (handover: done, parked label: added, handoff: failed error: runtime_error: There is no bot named NoSuchBot-TEST-orca-claim-03 on this computer (its bots: bot:Tony, bot:lw-dev, bot:studio-dev, bot:orca-plugin-dev, bot:ad-hoc, bot:sys-keeper), so pick one)
orca-test-prefix log: orchestration send --to bot:NoSuchBot-TEST-orca-claim-03 --type status --subject TEST orca-claim 03 loomwright-handoff vikashruhilgit/studio-sandbox#45 --body-file -
session log: {"event":"pr_claim_handoff","handover":"done","handoff":"failed","reason":"error: runtime_error: There is no bot named NoSuchBot-TEST-orca-claim-03 …","pr":"https://github.com/vikashruhilgit/studio-sandbox/pull/45"}
```

Read on #45 afterwards: zero live claim markers (`assert` → `not_held`, exit 11) and labels `loomwright:parked` only.
`--merge-parked` took the claim before its gate (`loomwright:claimed` 21:08:29Z), the handover went through, the
send failed, and the claim was handed back and released (`loomwright:claimed` removed 21:08:47Z). This is the
send-failed fallback.

### Not shown live

- **A drain-pushed fix under the claim.** Neither drain found anything at or above the fix floor, so neither
  pushed. The live drains wrote to their PRs only through comments (run A's dismissed marker, under its live claim,
  admitted by the guard) and the claim calls. A drain fix push carrying the holder was shown live in story 02 (legs a
  and b, above). This story's change to that path is the holder in the drain session's env, shown live above, and
  hermetic legs D1/D2 and AN25.
- **The handover-REFUSED fallback** (`claim-step.js` lost-race ⇒ release, then the label only, no send). Not
  reproduced live; hermetic leg G4 covers it. The send-FAILED fallback ran live (leg 2).
- **A lane park** (`--parallel`) and **the fresh-phase fix-now offer** (`fix-now unavailable: holder not in this
  session`): no live run here parked with a per-finding draft or ran lanes; hermetic legs AN30/AN31 and F3 cover them.

### Cleanup

PRs #45 and #46 were closed unmerged and their branches deleted. Their claim markers and `loomwright:*` labels were
removed, and the two scratch clones (with the runs' `.supervisor/` state) were deleted.

### Hermetic evidence (what did run)

Commits under test: `f375979` (driver) and `24f62d9` (launchers), with stubbed `gh`, claim-step script and
merge-bot CLI. Every vendor string a stub needs comes from `pr-claim.sh seams`.

`bash loomwright/scripts/test-automate-next-step.sh --part 16-pr-claim`:

```
  ok: driver passes bash -n
  ok: H1 (AC Holder) fresh phases, session env unset: claim_holder generated loomwright@<host>/<run_id> once, coordinator_holder: absent
  ok: H2 (AC Holder) a later PICK with the holder in the session env refreshes coordinator_holder: present in place
  ok: H3 (AC Holder) an invalid session holder ⇒ stop claim_holder_not_in_session ('claim holder invalid: <helper stderr>'), run file unchanged, no lock, no sidecar
  ok: H4 (AC Holder, PIN inline stop) --inline-phases, session env unset ⇒ INIT stops claim_holder_not_in_session naming the fix, before any claim read or lock
  ok: H5 (AC Holder) --inline-phases with the holder in the session env ⇒ PICK goes on (no coordinator_holder line inline)
  ok: D1 (AC take, PIN --claim-outer) inline: pr-claim.sh take before the owned-drain spawn; its invocation carries --claim-outer --claim-holder <claim_holder>
  ok: D2 (AC take) fresh phases: the drain phase's invocation carries --claim-outer --claim-holder, the claim taken first
  ok: D3 (AC held, PIN claimed enum) held by another ⇒ run-level park claimed ('claimed by <holder> (lease until <ts>)'), item still running, lock released, no drain, no handover
  ok: D3b a take after the claim is free ⇒ the drain spawns and the run-level pause_reason claimed is cleared
  ok: D4 (AC unreadable) an unreadable claim (exit 12) ⇒ the same run-level park with claim_unreadable, no drain
  ok: O1 (AC out of scope) no GitHub origin / no claim_holder line ⇒ no claim call, today's drain invocation
  ok: G1 (AC Gate, PIN assert) no live claim of ours ⇒ the assert fails, parked claimed, gate-eval NOT called
  ok: E1 (AC MERGE) gate-eval runs with LOOMWRIGHT_CLAIM_HOLDER set to the run's holder in its env; MERGE ⇒ plain release, no handover, no send
  ok: G2 (AC Gate, PIN --parked) gate-eval PARK ⇒ one handover --to pr-merge, the label, ONE send (status, loomwright-handoff subject, body: dev-bot, holder, round 1, reason verbatim); Progress 'claim handed to pr-merge'
  ok: G3 (AC Gate) the dev-bot setting unset ⇒ body dev-bot: none
  ok: G4 (AC refused) the handover refused (lost-race) ⇒ release, label, NO send; Progress 'claim released (… refused … skipped lost-race)'; one pr_claim_handoff session-log line
  ok: G5 (AC no checkout) no checkout resolved ⇒ no node call; Progress 'handover: skipped, … handoff: skipped claim_step_unavailable'
  ok: G6 (AC CLI absent) no CLI ⇒ no handover, release then label; the park block and exit code identical to G2's; one pr_claim_handoff line
  ok: G7 (AC send fails) the CLI exits 1 ⇒ handover, label, send, hand-back, release; Progress 'handoff: failed <first stderr line>'
  ok: E2 (AC safe mode) a safe-mode awaiting_merge park ⇒ plain release, the claim-step and CLI logs empty
  ok: E3 (AC escalated) an escalated park ⇒ plain release, the claim-step and CLI logs empty
  ok: F1 (AC re-drain) the fix-now re-drain takes the claim first; its drain_invocation carries --claim-outer --claim-holder
  ok: F2 (AC re-drain held) held ⇒ parked claimed before the re-drain (the item keeps awaiting_merge), no spawn
  ok: F3 (AC fresh fix-now) fresh phases, coordinator_holder: absent ⇒ 'fix-now unavailable: holder not in this session', the findings followed up, no ask (control: present ⇒ the ask)
  ok: P1 (AC no push to base) the done termination's trail and SYNC's closeout under a push-logging git: 1 push(es), none to main / HEAD:main / refs/heads/main, no bare push from main
  ok: M1 (AC merge-parked) --merge-parked takes the claim before its gate; the gate's PARK ⇒ the same single handover + send
  ok: L1 (AC no prefix) prompt-lint: none of the 22 instructions this part printed carries a holder command prefix (the INIT stop's message names the env setting as the fix, nowhere a command)
PASS: 28 FAIL: 0 (part 16-pr-claim)
```

`bash loomwright/scripts/test-automate-next-step.sh --part 04-pick-resume` (the holder across a resume):

```
  ok: P19 (AC Holder): claim_holder written once by the first PICK, byte-identical across a --resume whose session env holds another holder (coordinator_holder: absent)
PASS: 29 FAIL: 0 (part 04-pick-resume)
```

`bash loomwright/scripts/adapters/orca/test-pr-claim.sh` (the `seams` leg and the totals):

```
== B12: seams — the setting names core tests read, each one the park actually uses ==
  ok: seams: exit 0, six lines, no GitHub call
  ok: seams: every value is a constant the park code reads
  ok: seams: the park run with ONLY the seams names set uses each one (cli, checkout, dev bot, merge bot, claim-step path)
  ok: seams: guard_marker — a settings hook command ending in it resolves the checkout
test-pr-claim: 313 passed, 0 failed
```

`bash loomwright/scripts/test-automate-lanes.sh` (part 06's claim legs and the suite total):

```
ok   - AN24 fixture: seams names the four settings, the claim-step path and the guard marker
ok   - AN25 phase env: LOOMWRIGHT_CLAIM_HOLDER is the run file's claim_holder, not the coordinator's
ok   - AN25b … the claim adapter's settings inherited with the same values (an unset one stays unset)
ok   - AN25c … and no holder command prefix in the session's prompt
ok   - AN26 a run file with no claim_holder ⇒ the env is today's (the coordinator's holder inherited)
ok   - AN26b the checkout setting unset in the coordinator ⇒ the phase env has none
ok   - AN26m mutation (the phase spawn's holder env word deleted) ⇒ the coordinator's holder reaches the phase
ok   - AN27 fixture: the two lanes' generated holders are valid and differ
ok   - AN27b two lanes of one wave: each lane's env carries its OWN holder, never the coordinator's
ok   - AN27c … the claim adapter's settings inherited with the same values
ok   - AN27m mutation (-u LOOMWRIGHT_CLAIM_HOLDER deleted) ⇒ the coordinator's holder reaches both lanes
ok   - AN28 a --resume-run re-uses the lane run file's claim_holder
ok   - AN29 out of the claim scope (a non-GitHub origin) ⇒ the coordinator's holder is stripped and none set
ok   - AN29b … the settings still inherited
ok   - AN30 lane gate PARK: the park in the lane's env hands over and sends (checkout from the inherited setting)
ok   - AN30b … the lane's launch env carried the dev-bot and checkout settings
ok   - AN30c … the handover ran as the LANE's holder
ok   - AN30d … one send, its body naming the lane's holder, the dev bot and the reason
ok   - AN31 the checkout setting unset in the coordinator ⇒ the lane env has none
ok   - AN31b … and the lane's park still resolves the checkout from the claim-guard settings entry
passed: 1360  failed: 0
```

### Not covered by the hermetic legs

- RECONCILE's drain route has no leg of its own: it reaches the same `drain` step, whose take legs D1-D4 cover it.
- A drain that ends `stopped` (no terminal block, PR not merged) or `drain_died` releases nothing, so the claim
  lapses at its lease end. The `claim_holder_not_in_session` stop makes no claim call on a fresh INIT; on a resume
  whose `## Current` names an open PR it releases the run's claim plainly, but only while the run lock is free (a
  held lock means a live session of this run owns the claim), so a stop beside a live run leaves its claim to lapse.
- The lane-coordinator push paths (`wave-build`, the metadata push) are not under part 16's push-logging leg,
  which covers the driver's done-termination trail and SYNC's closeout only.
