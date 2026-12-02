# Park asks the merge bot whether it accepts before handing the claim over

## Status: done
- **PR:** https://github.com/vikashruhilgit/loomwright/pull/1071

Source: GitHub issue vikashruhilgit/loomwright#1065 (design agreed with orca-plugin-dev 2026-11-30; counterpart
shipped as loomwright-orca#26, 6090fa7 — contract: loomwright-orca `docs/HANDOFF.md` §"Receiver readiness").

## Problem
`pr-claim.sh release --parked` (`loomwright/scripts/adapters/orca/pr-claim.sh`, `cmd_release_parked`) hands the
PR's claim to the merge bot (`${LOOMWRIGHT_ORCA_MERGE_BOT:-pr-merge}`) with `claim-step.js handover` without
asking whether that bot is taking work. On loomwright#1061 and #1063 the claim moved to `pr-merge` while
`pr-merge` was read-only: nobody acted, Loomwright's drain had stood down, and the owner released the claims by
hand. loomwright-orca now answers the question (`claim-step.js receiver --to <bot>`: exit 0 accepting, 11 not
accepting, 20 unknown, 2 bad input or an old CLI without the subcommand) and its `handover` refuses with
`reason: not-accepting` (exit 11 or 20) before any GitHub call, but Loomwright's park treats that refusal like
any other: release + label, and **no message to anyone**, so the parked PR is forgotten.

**As** the owner running `/automate --auto-merge` with Orca, **I want** a park to hand the claim over only to a
merge bot that accepts, and otherwise to free the PR, label it and tell a stand-in, **so that** no parked PR is
stranded with a bot that is not working and none is silently forgotten.

## Goal
The park asks `receiver` first and fails closed toward the fallback; the fallback for a non-accepting or unknown
receiver tells the stand-in. Every existing outcome not named below is byte-for-byte unchanged.

## Acceptance criteria
1. **Ask first.** Given every pre-check passes (today's step 1), when the park runs, then before `handover` it
   runs, under the same watchdog and the same child env, `node <checkout>/cli/lib/cli/src/claim-step.js receiver
   --to <merge bot>` (the merge bot is the same value `handover` gets). No GitHub write happens before it.
2. **Accepting ⇒ today.** Given `receiver` exits 0, when the park continues, then the handover, label, send and
   the send-failed hand-back (today's steps 2–4 and 6) run exactly as today, with today's result lines.
3. **Not accepting / unknown / unavailable ⇒ the receiver fallback.** Given `receiver` exits 11, 20, 2, any other
   non-zero code, or times out, then **no `handover` call runs** and the park takes the receiver fallback:
   (a) the plain release, (b) then `loomwright:parked`, (c) then one `"${ORCA_CLI_COMMAND:-orca}" orchestration
   send --to bot:<stand-in> --type status --subject "loomwright-handoff <o/r>#<n>" --body-file -` with today's
   `loomwright-handoff v1` body on stdin, under the watchdog. Order (a) → (b) → (c) is pinned by the shared call log.
   The `reason` is `not_accepting` (exit 11), `receiver_unknown` (exit 20), `receiver_unavailable` (exit 2, any
   other code, or `timeout` when the watchdog fired — reason reads `timeout`).
4. **Refused handover with not-accepting ⇒ the same fallback.** Given `receiver` exits 0 but `handover` then
   refuses with a single JSON object whose `reason` is `not-accepting` (exit 11 or 20, e.g. the switch flipped
   off between the two calls), then the park takes the receiver fallback of AC 3 with reason `not_accepting`
   (exit 11) or `receiver_unknown` (exit 20). Any other handover refusal (`held`, `not-held`, `lost-race`, …)
   keeps today's fallback (release, label, no send, `handover=refused handoff=skipped`).
5. **The stand-in.** The stand-in is `$LOOMWRIGHT_ORCA_MERGE_BOT` when it is set and non-empty (interim: `Tony`);
   else `$LOOMWRIGHT_ORCA_DEV_BOT` when it passes the same validity rule the body's `dev-bot:` line uses today
   (a human-run bot forwards it); else there is none and no send runs (`handoff=skipped`).
6. **Result line.** The receiver fallback prints
   `released parked=added|failed handover=refused|skipped handoff=sent|failed|skipped stand_in=<bot|none> reason=<why> checkout=<src>[ release note]`
   — `handover=skipped` when no handover ran (AC 3), `refused` when it was refused (AC 4); `handoff=failed`
   appends ` (<send's first error line>)` to the reason text; a failed send is not retried and needs no
   hand-back (the claim is already free). Every outcome of this fallback writes today's one
   `pr-claim: park handover= handoff= reason= pr=` stderr line. The line still starts `released parked=` and keeps
   the `handover=` / `handoff=` / `reason=` / `checkout=` tokens, so the /automate driver's parser
   (`automate-next-step.sh` `ns_claim_finish`) reads it unchanged; exit stays 0 on every path (fail-SAFE).
7. **Tests.** `loomwright/scripts/adapters/orca/test-pr-claim.sh` Part B gains legs, against the stub claim-step
   (taught the `receiver` subcommand, its exit and output set per leg) and the stub orca, for: receiver exit 0
   (today's handover path unchanged), 11, 20, 2, an unexpected code, a timeout; handover refused `not-accepting`
   with exit 11 and with exit 20; a `held` handover refusal (today's no-send fallback unchanged); stand-in =
   merge-bot env, = dev bot when the merge-bot env is unset, = none (no send); the fallback send failing.
   Each leg asserts the call order from the shared log (receiver before any gh write, no handover in AC 3,
   release → label → send) and the exact result line. **Mutations** (each must turn a named leg red, recorded in
   the PR body): skipping the receiver call; treating exit 20 as accepting; treating exit 2 as accepting; sending
   before the release; dropping the dev-bot stand-in branch.
8. **Docs.** The PARK section of `pr-claim.sh`'s header, the park section of
   `loomwright/docs/SPIKES/ORCA_PR_CLAIM_DESIGN.md`, and the PR-claim paragraph of
   `loomwright/docs/result-schemas/automate-run.md` (its `handoff:` / reason enumeration) describe the receiver
   step, the fallback, the stand-in rule and the new reason values, citing loomwright-orca `docs/HANDOFF.md`
   §"Receiver readiness". One `changelog.d/` fragment; no hand-edited version file.

## Non-goals
- Any change to loomwright-orca, `pr-merge`, or the receiver setting (owner-only, plugin-side).
- Making the receiver question for take / renew / assert or for the send-failed hand-back (only handover to the
  merge bot is checked, as in the contract).
- Rewording the driver's "claim handed to pr-merge" progress text when the merge bot is a stand-in.
- Setting `LOOMWRIGHT_ORCA_MERGE_BOT` anywhere persistent (it stays the run's own process env).

## Owner decisions
- 2026-11-30 (#1065): any `receiver` result other than 0, and a `not-accepting` handover refusal, take the
  fallback: release, then `loomwright:parked`, then a status HANDOFF v1 to the configured stand-in.
- 2026-12-02 (lw-dev task): the stand-in is the merge-bot env (interim Tony); with none set, send to the dev bot
  (`LOOMWRIGHT_ORCA_DEV_BOT`) so a human-run bot forwards it. Keep the existing send-failed fallback.

## Priority: MVP

### Assumptions
- Defect evidence: observed — loomwright#1061 and #1063 claims sat with a read-only `pr-merge` until the owner
  released them by hand (#1065 body and comments).
- `receiver` prints one JSON object `{v, receiver, accepting, reason, since}`; the park keys on the exit code only
  and does not trust `accepting` alone (exit 0 is the sole accept).
- Old loomwright-orca checkouts without `receiver` exit 2 ⇒ fallback (fail closed), as agreed.

### Dependencies
- loomwright-orca#26 (merged, 6090fa7).

### Risks
- A stand-in that equals the non-accepting merge bot (merge-bot env = Tony, Tony not switched on as a receiver)
  still gets the status message — intended: a status message moves no claim.
- Stub drift: the stub claim-step must model `receiver` and the `not-accepting` refusal shape exactly as the
  contract prints them.

## Validation (must pass before merge)
1. **Static — pr-claim suite:** `bash loomwright/scripts/adapters/orca/test-pr-claim.sh` passes with the AC 7
   legs, and each AC 7 mutation turns a named leg red (listed in the PR body).
2. **Static — repo gates:** `bash scripts/ci-local.sh --affected` passes (doc currency, citation drift, token
   budgets, core-cleanliness, version-bump check).
3. **Running system — real receiver:** the output of `node <loomwright-orca checkout>/cli/lib/cli/src/claim-step.js
   receiver --to pr-merge; echo exit=$?` on this machine, pasted in the PR body, showing which branch the park
   would take today.

## Depends on
none

## Touches
loomwright/scripts/adapters/orca/pr-claim.sh
loomwright/scripts/adapters/orca/test-pr-claim.sh
loomwright/scripts/adapters/orca/fixtures
loomwright/docs/SPIKES/ORCA_PR_CLAIM_DESIGN.md
loomwright/docs/result-schemas/automate-run.md
changelog.d

<!-- loomwright:requirement-closeout -->
## Status: done
- **Completed:** 2026-12-02T04:38:30Z
- **Brief:** .supervisor/jobs/done/2026-12-02-park-asks-merge-bot-receiver-readiness.md
- **PR:** https://github.com/vikashruhilgit/loomwright/pull/1071
