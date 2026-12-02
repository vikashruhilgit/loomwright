# Evidence: the park asks the merge bot's receiver readiness before handing the claim over

Requirement: `.supervisor/requirements/2026-12-02-023436-park-asks-the-merge-bot-whether-it-accepts-before-handing-the-claim-over.md`
(loomwright#1065). Contract: loomwright-orca `docs/HANDOFF.md` §"Receiver readiness" (`claim-step.js receiver`:
exit 0 accepting, 11 not accepting, 20 unknown, 2 bad input / old CLI; `handover` refused `not-accepting` with
exit 11 or 20). Code: `loomwright/scripts/adapters/orca/pr-claim.sh` `release --parked` (its PARK header, steps R
and 7). Recorded 2026-12-02 on the owner's machine.

## Validation 3 — the real `receiver` on this machine

The loomwright-orca checkout the claim-guard hook names (its `main` at `0bc9358`, node v24.11.1). The command
reads one file and writes nothing (HANDOFF.md §"Receiver readiness": "read-only: it reads that one file, starts
no process, writes nothing"):

```
$ node <loomwright-orca checkout>/cli/lib/cli/src/claim-step.js receiver --to pr-merge; echo exit=$?
{
  "v": 1,
  "receiver": "pr-merge",
  "accepting": true,
  "reason": "pr-merge accepts PR handoffs (switched on by the owner)",
  "since": "2026-12-02T02:01:01.789Z"
}
exit=0
```

Which park branch it selects today: **exit 0 ⇒ the handover path** (step 2: `handover --to pr-merge`, then
`loomwright:parked`, then the status send to `bot:pr-merge`; result line
`released parked=added handover=done handoff=sent checkout=<src>`). The owner switched `pr-merge` on at
2026-12-02T02:01:01Z, so a park on this machine now hands over exactly as before this change; had the switch
been off (exit 11) or the mirror missing (exit 20), the park would take the receiver fallback instead
(`handover=skipped`, release, label, one status send to the stand-in, `reason=not_accepting|receiver_unknown`).

Verdict: PASS for Validation 3

## Suites

- `bash loomwright/scripts/adapters/orca/test-pr-claim.sh` — 337 passed, 0 failed (Part B's B14 legs: receiver
  exit 11, 20, 2, 7, accepting:true with exit 11, timeout; handover refused `not-accepting` exit 11 and 20; `held`
  with exit 11 and `not-accepting` with exit 1 keep today's no-send fallback; stand-in = merge-bot setting, = dev
  bot, = none twice with an invalid dev bot and once with both settings unset; fallback send failing and timing
  out; fallback label failing). Existing B1/B8/B1(6)/watchdog/B12 legs now expect the receiver call first, with
  their full expected lists.
- `bash loomwright/scripts/test-automate-next-step.sh --part 16-pr-claim` — PASS 35, FAIL 0 (G2, G4, G7 pins
  unchanged; new G10).
- `bash loomwright/scripts/adapters/orca/test-adapter-core-cleanliness.sh` — 6 passed (leg L green: part 16 names
  no vendor string).

## Pin mutations — each row applied, its suite run, the named leg red

Rows are numbered as in the brief's `## Pin mutations` table. Each mutation was applied to a scratch copy of
`loomwright/` (the working tree untouched), the row's suite run, and the copy restored before the next row. Every
mutant passed `bash -n`. `scripts/run-pin-mutations.sh` on the brief reported rows 1–4, 6, 8, 9 and 11–13 `held`;
row 5 was first `unverified (invalid_mutant: bash -n)` (deleting the stand-in assignment left an empty `then`),
fixed by assigning `STAND_IN="$DEV_OK_BOT"` unconditionally (the variable is empty unless the dev bot passed the
rule) and re-checked below; rows 7 and 10 are `unverified (not_machine_applicable)` for the runner only because
their mutation cell carries "(the whole line)" between the literal and `in`, so they were applied by hand here.

| Row | Mutation | Suite | Leg(s) that turned red |
|-----|----------|-------|------------------------|
| 1 | delete the `claim_step receiver …` call | test-pr-claim.sh | "receiver exit 11 (not accepting) ⇒ handover=skipped, release then label then ONE status send …" (and the exit 20/2/7/timeout/stand-in legs) |
| 2 | flip `20) RCV_WHY=receiver_unknown ;;` → `20) RCV_WHY= ;;` | test-pr-claim.sh | "receiver exit 20 (unknown: no mirror) ⇒ … reason=receiver_unknown"; "receiver exit 0, then handover refused not-accepting exit 20"; "stand-in = none with both settings unset" |
| 3 | flip `*) RCV_WHY=receiver_unavailable ;;` → `*) RCV_WHY= ;;` | test-pr-claim.sh | "receiver exit 2 (bad input / old CLI, nothing printed) ⇒ … reason=receiver_unavailable"; "receiver exit 7 (an unexpected code)" |
| 4 | delete `release_for_park   # receiver fallback (a)` | test-pr-claim.sh | "receiver exit 11 (not accepting) ⇒ handover=skipped, release then label then ONE status send to bot:lw-dev" (its exact call list loses the marker DELETE before the label) and every other fallback leg pinning the call list |
| 5 | delete `STAND_IN="$DEV_OK_BOT"` | test-pr-claim.sh | "stand-in = the dev bot when the merge-bot setting is unset (send --to bot:lw-dev, stand_in=lw-dev)" (and every lw-dev fallback leg) |
| 6 | delete the `claim_step receiver …` call | test-pr-claim.sh | "order: head read, receiver --to pr-merge (accepting, exit 0), handover --to pr-merge, label add, orca send"; "the receiver and the handover children's LOOMWRIGHT_CLAIM_HOLDER is the run's holder"; "node ran <checkout>/cli/lib/cli/src/claim-step.js receiver …, then handover … exactly" |
| 7 | delete the `RCV_WHY=timeout` line | test-pr-claim.sh | "a receiver hung past the watchdog ⇒ reason=timeout, no handover, release, label, send" (it read `reason=receiver_unavailable`) |
| 8 | delete `park_receiver_fallback refused "$RCV_WHY"   # AC4: …` | test-pr-claim.sh | "receiver exit 0, then handover refused not-accepting exit 11"; "… exit 20" (both fell through to `handoff=skipped reason=not-accepting`) |
| 9 | delete `STAND_IN="${!ENV_MERGE_BOT_NAME}"` | test-pr-claim.sh | "stand-in = the merge-bot setting when set (receiver asked --to tony, send --to bot:tony, stand_in=tony)" |
| 10 | delete the `receiver_fallback_done skipped` guard line | test-pr-claim.sh | "stand-in = none (merge-bot setting unset, dev bot 'bad bot' invalid) ⇒ no send, handoff=skipped stand_in=none …"; the same with 'loomwright@x/y'; "stand-in = none with both settings unset" (a send to `bot:` ran) |
| 11 | flip `RCV_HANDOFF=failed   # …` → `RCV_HANDOFF=sent   # …` | test-pr-claim.sh | "the fallback send fails ⇒ handoff=failed, reason carries ' (<first error line>)', one send, no hand-back"; "the fallback send hangs past the watchdog ⇒ handoff=failed reason=not_accepting (timeout)" |
| 12 | delete `DEV_OK_CACHED=1` | test-pr-claim.sh | "stand-in = none (merge-bot setting unset, dev bot 'bad bot' invalid) ⇒ … ONE dev_bot_invalid line, body dev-bot: none"; the same with 'loomwright@x/y' |
| 13 | flip `11) RCV_WHY=not_accepting ;;` → `11) RCV_WHY= ;;` | test-automate-next-step.sh --part 16-pr-claim | "G10 (AC receiver, PIN not_accepting)" (a handover ran instead: `cs=handover --repo vikashruhilgit/loomwright --pr 555 --to pr-merge …`) |

## Honest limits

- No live park against a real PR was run for this change: the receiver fallback's send to a real stand-in bot,
  and a real `handover` refused `not-accepting`, are covered by the stubbed suites only (the stubs model the
  HANDOFF.md JSON shapes; Validation 3 above quotes the real `receiver` output).
- The machine's `pr-merge` is switched on, so a park here takes the unchanged handover path; the fallback branch
  is not exercised on this machine until the switch is off or the mirror is missing.
