# Orca PR claim support: design note

Status: proposed, not implemented (2026-11-28; updated the same day with orca-plugin-dev's answers and the direct `pr-merge` handoff). Requirement set: `.supervisor/requirements/orca-claim/` (three stories plus `_BACKLOG-…-orca-pr-claim.md`; these are gitignored and travel on the metadata branch). Contract: `vikashruhilgit/loomwright-orca` `docs/CLAIM.md` v1; reference implementation `src/claim.ts`.

## The contract in one paragraph

A claim is one PR issue comment whose body holds `<!-- loomwright-claim v1 holder=<id> kind=<orca-bot|loomwright> lease_until=<ISO Z> -->`, plus the label `loomwright:claimed`, which is for search only. Only comments by OWNER/MEMBER/COLLABORATOR count. The holder is the earliest-created live marker (ties go to the lower comment id). **take** posts a marker and then re-reads; if it lost the race it deletes its own marker. **renew** edits the comment in place and never revives an expired marker. **release** deletes every marker you own and removes the label when no other live marker remains.

## Park signal: the `loomwright:parked` label

`release` **deletes** the marker comment, so a `reason=parked` field on the marker would disappear at the moment it is needed. The contract also lets readers ignore everything except the marker's four fields, so a fifth field may be dropped by strict parsers (the reference regex would still match, but nothing promises that). A label survives release, can be searched (`label:loomwright:parked`), lets a bot list candidates the way it already lists `loomwright:claimed`, and costs one REST call (the add-labels endpoint creates a label the repo lacks). Order: **release first, then add the label**, so a bot woken by the label finds the PR free. The merge bot removes the label when it takes the claim. **Any successful Loomwright take (fresh or a renew-by-take) also removes it**, and only after the race re-read shows we won, so a stale label never wakes the bot and a lost race changes nothing. Only a `gate-eval` `PARK:` sets the label (the loop's gate and `--merge-parked`). Safe-mode `awaiting_merge` parks, escalated parks and `MERGE` do a plain release. orca-plugin-dev agreed to all of this on 2026-11-28 and is adding the label to CLAIM.md.

## Park signal, part 2: a direct handoff to `pr-merge`

The label alone does not wake the merge bot. Orca's `github.labeled` automation trigger ignores labels added by the owner's own GitHub account ("your own … labels start nothing"), and that is the account Loomwright's `gh` runs as (loomwright-orca `docs/bots/pr-merge.md` §"Wake-ups"). So the label stays, for search and for the bot's own listing, and a gate PARK also sends one Orca message, **after** the release and the label:

```sh
"${ORCA_CLI_COMMAND:-orca}" orchestration send --to bot:${LOOMWRIGHT_ORCA_MERGE_BOT:-pr-merge} \
  --type handoff --subject "parked <owner/repo>#<n>" --body-file -   # body on stdin
```

The body is the loomwright-orca `docs/HANDOFF.md` v1 handoff, because `pr-merge` reads every handoff with `src/handoff.ts` `parseHandoff`:

```
loomwright-handoff v1
repo: <owner/repo>
pr: <n>
project: <repo name>
dev-bot: <the run's claim holder>
head: <40-char head SHA, read live with gh pr view --json headRefOid>
round: 1
reason: <gate-eval's PARK reason, whitespace collapsed to one line, max 200 chars>
```

- **Why this body and not `repo=… from=… reason=…`.** The request wrote the fields in that form, but `parseHandoff` needs the header line followed by `key: value` lines, and it refuses a single `k=v` line as "not a handoff". So `from` becomes `dev-bot`, HANDOFF.md's name for the sender's holder id (Loomwright's holder ids already match its `HOLDER_RE`). `reason` is not a parser field. The parser skips unknown `key: value` lines, so it travels for people. A value runs to the end of its line, so spaces in a reason stay parseable.
- **What pr-merge then does** (its SOUL, step 2): the claim is free and the PR carries `loomwright:parked`, so it takes the claim (which removes the label) and runs its decision table. The order release → label → send means it never wakes on a PR Loomwright still holds.
- **Isolation.** The send lives in one place, `pr-claim.sh handoff-parked`, which `release --parked` calls. It is the only code in `loomwright/` that names `orchestration send` or `ORCA_CLI_COMMAND`, and a test greps for that. `automate-next-step.sh` only passes `--parked --reason`.
- **Fail-SAFE, detected at runtime.** Loomwright is a general plugin, so the Orca CLI is optional. These cases skip the send, with no orca call: out of scope or no `gh` (`skipped out_of_scope|gh_unavailable`), `LOOMWRIGHT_ORCA_PARK_HANDOFF=0` (`disabled`), `${ORCA_CLI_COMMAND:-orca}` not found by `command -v` (`orca_unavailable`), or an unreadable head (`head_unreadable`). These are `failed`: a non-zero exit, or a run past a 20 s watchdog. Each of these is logged: on stderr, as a session-log `pr_claim_handoff` line, and on the park's Progress line `handoff: sent|skipped|failed`. The park is exactly what it was before: same `pause_reason`, message and exit. The run never fails because of a handoff.
- **Which parks.** The same as the label: a trusted-auto-merge `gate-eval` `PARK:` (the loop's gate and `--merge-parked`). Safe-mode `awaiting_merge`, `escalated`, `claimed` and `MERGE` do a plain release and send nothing.
- **Known limit.** `pr-merge` sends `fix-needed` / `waiting-owner` replies to `bot:<dev-bot>`. A Loomwright holder is not an Orca bot, so for a parked Loomwright PR those replies need HANDOFF.md §5's rule: reply to the project's dev bot when the settings name one, else to the owner. That is pr-merge's side and needs no Loomwright change, but orca-plugin-dev should confirm that `dev-bot: loomwright@…` does not route replies to a bot that doesn't exist.

## Fail mode

- **Fail-OPEN (no-op):** the repo owner is not in `LOOMWRIGHT_CLAIM_OWNERS` (default `vikashruhilgit`, the same knob `claim-guard` uses), or there is no `gh` on PATH. No GitHub call is made, and `claim: skipped_*` is recorded. Outside scope nobody honours the claim, so taking one only costs API calls. Without `gh`, the drain's own reads already fail and it escalates, so a claim gate would add nothing.
- **Fail-CLOSED in scope:** the claim cannot be read or written (`unreadable`), so the drain does not work the PR (`ESCALATED claim_unreadable`, or `/automate` parks `claimed`). A claim is a mutual-exclusion gate, and CLAUDE.md's bimodal invariant says correctness gates fail closed: a fail-safe reader feeding a gate reads as "clean". Also, `claim-guard` already fails closed in the same scope, so a fail-open drain would just have its push refused halfway through a round.
- **`release` is fail-SAFE** (always exit 0): if it fails, lease expiry frees the PR. If adding the parked label fails, the failure is recorded (`parked label: failed`) and is not fatal.

## Holder id

**Decision: one holder per run, `loomwright@<host>/<run-id>`, not one per machine.**

- `<run-id>` is the `/automate` `run_id`: each `--parallel` lane has its own run file and `run_id`, so each lane has its own holder. A standalone drain uses `review-<pr#>-<6 hex>`, generated at `--start drain` and kept in the driver sidecar for the rest of that run.
- Why not per machine:
  - Every lane, every standalone `/review-pr` and every `/automate` item on this Mac would be the same holder. A second Loomwright process on the same PR would then "renew" the first one's claim and work the PR alongside it, which is the double drain the claim exists to stop.
  - Today the lanes touch different PRs, but `--merge-parked`, fix-now and a hand-run `/review-pr` can each reach a PR another run holds.
  - A per-run holder turns all of those into a clean `claimed` refusal.
- Cost: none, because Loomwright launches every session it owns and so can set the env there. The holder is recorded where the run's state lives (`## Run Config` `claim_holder:`, or the driver sidecar), so `--resume` renews its own live claim instead of being locked out until the lease expires.
- Resolution (`pr-claim.sh holder`): an explicit `--holder`/`--claim-holder` first, then `$LOOMWRIGHT_CLAIM_HOLDER`, then the generated id.
- Sanitising:
  - `<host>` is `hostname -s` with a trailing `.local` stripped and other disallowed characters replaced by `-`, cut to 40 chars.
  - `<run-id>` gets the same character rule, and the whole id is cut to 100 chars.
  - The result must match `^[A-Za-z0-9._:@/+-]{1,100}$`; if not, it exits 2. An explicit value that fails this is refused, never rewritten.

## The holder must reach every PR write (claim-guard)

The `claim-guard` hook is installed in `~/.claude/settings.json` on this Mac (scope `vikashruhilgit`). For each Bash tool call that writes to a PR (`gh pr comment|edit|merge|review…`, `gh api` non-GET to the PR, `git push` to its branch), it admits the call only if the session's `LOOMWRIGHT_CLAIM_HOLDER` **or** the command's own `LOOMWRIGHT_CLAIM_HOLDER=<id>` prefix equals the live holder (checked in its `decide()`). It reads command text only, so writes made inside a script (`bash scripts/x.sh`) are not seen. Spawn paths:

| Path | Who issues the write | How the holder gets there |
|---|---|---|
| Detached drain (`dispatch-pr-review.sh`, also reached from the `gh pr create` PostToolUse backstop) | runner model + its Task fix workers (same process) | dispatcher puts `LOOMWRIGHT_CLAIM_HOLDER` in the `claude -p` env. No prefix, so the pinned exact push allowlist entry still matches |
| `/automate` fresh phase sessions (`phase-launch`, `automate-lanes.d/phase.sh`) | phase session + Task fix workers | `LOOMWRIGHT_CLAIM_HOLDER=<claim_holder>` added to the launch `env` |
| `/automate --parallel` lanes (`automate-lanes.d/launch.sh`) | lane session(s) | same, with the lane's own holder |
| Inline `/review-pr`, `--inline-phases` drain, the coordinator's fix-now re-drain | the owner's own session, whose env Loomwright cannot set | driver emits `write_prefix` (from `pr-claim.sh write-prefix`). Every push and comment it hands the model is `<write_prefix><command>` |
| Driver/engine internal `gh` calls (marker comments, labels, escalation comments) | scripts | not seen by the guard. The env is set on them anyway, for consistency |
| The merge (`gate-eval`'s `gh pr merge --squash`) | `automate-helpers.sh` (script) | not seen by the guard. It runs after the claim assert, with the env set. The model is never handed a bare merge |

The tests capture each launch env or invocation and check that it names the holder. A test-local copy of the guard's admit rule then runs over every write command the drivers emit, in both the env-set and env-unset modes. The live validation runs with the real hook installed.

## Lease, cadence

- Lease: **60 min** (the contract's plugin default is 30; orca-plugin-dev agreed to 60 with half-life renewal). The contract's **soft cap is 120 min**: `LOOMWRIGHT_CLAIM_LEASE_MIN` above 120 is refused, and a longer job renews instead. Renewal happens on driver calls, not in a heartbeat process, and the longest gap between driver calls is one fix-worker spawn (these have run 30–44 min). Each driver call does `renew-if-due` (renew when under half the lease remains), and a full renew runs just before every fix-worker spawn. The fix worker runs `pr-claim.sh assert` right before `git push`. If the lease ran out during a fix that took longer than the lease, the result is `claim_lost`, not an unclaimed push. The cost: a crashed holder locks the PR for up to 60 min.

## Where take / renew / release hook in

| Surface | take | renew / re-check | release |
|---|---|---|---|
| `review-heal-next-step.sh` (until-mergeable driver, all entry paths) | `start` step. `held` ⇒ ESCALATED `termination_reason: claimed`, summary `claimed by <holder>` | every call `renew-if-due`; full renew before the `fix worker` spawn; worker asserts before push | `finish`, on every terminal path, only when it took the claim itself (no `--claim-outer`) |
| default `/review-pr` loop (`skills/review-heal/SKILL.md` Step 1/2, model-run) | Step 1 | per iteration + pre-push assert | every exit |
| `dispatch-pr-review.sh` (detached) | — | — | — (exports `LOOMWRIGHT_CLAIM_HOLDER`, allowlists `pr-claim.sh assert`) |
| `automate-next-step.sh` | `drain` step before the owned-drain spawn (passes `--claim-outer --claim-holder <claim_holder>`); fix-now re-drain, RECONCILE, `--merge-parked`. `held` ⇒ park `pause_reason: claimed` | the `gate-eval` step asserts before calling `gate-eval` | after `MERGE` / safe / escalated park: plain. After `PARK:`: `--parked` |

`automate-helpers.sh gate_eval()` is not changed (pinned by a body-hash test). The claim check runs in its caller, so the seven conditions and the single merge executor keep their current behaviour.

## Race handling

`take` follows contract step 4: post, re-read, and if the earliest live counting marker is not ours, delete ours and return `held … reason=lost-race`, which is treated like `held`. Resolution is recomputed on every read, so a loser that briefly believed it had won finds out at its next renew or assert. Both of those run before every push and before the merge.

## Files

New: `scripts/pr-claim.sh` (subcommands `take|renew|renew-if-due|assert|release [--parked [--reason <text>]]|handoff-parked|check|holder|write-prefix`, exits 0 ok/skipped · 10 held · 11 expired · 12 unreadable · 2 usage; reads via `${LOOMWRIGHT_GH_BIN:-gh}`, so tests can stub it), `scripts/test-pr-claim.sh`, `scripts/fixtures/pr-claim-contract-v1.json` (the reference's marker strings and regex cases, for parity). Changed: `review-heal-next-step.sh`, `dispatch-pr-review.sh`, `automate-next-step.sh`, `skills/review-heal/SKILL.md`, `commands/review-pr.md` (`--claim-outer`, `--claim-holder`), `agents/review-pr.md`, `automate-lanes.d/{phase,launch}.sh` (holder in the launch env), the `skills/automate-loop/` per-item, merge-gate, run-file (`claim_holder:` in `## Run Config`), resume and lanes docs, `docs/result-schemas/{review-heal-result,review-heal-next-step,automate-run}.md` (new `claim` field, the `claimed`/`claim_unreadable`/`claim_lost` termination reasons, `pause_reason: claimed`), plus token budgets and a `changelog.d/` fragment for each PR.

## Tests to add

- `test-pr-claim.sh` (stub gh with a comment store and a call log): marker format and regex parity; association filter; v1/kind/holder/lease validation; earliest-live and id-tiebreak; expired ignored; take free/held/self-renew/lost-race (the stub injects an earlier rival between create and re-read); renew-expired refused; release deletes only our markers and keeps the label while another live marker exists; `--parked` ordering (release calls logged before the label call); out-of-scope and no-gh make **zero** gh calls; API error ⇒ exit 12, while release stays 0; invalid holder or lease (over 120 min included) ⇒ exit 2; take (fresh and renew-by-take) removes `loomwright:parked` only after winning, and a lost race keeps it; `holder` sanitising (`.local` stripped, bad chars to `-`, 100-char cut, an invalid explicit value refused); `write-prefix` empty iff the env equals the holder; `handoff-parked` with a stub orca named by `ORCA_CLI_COMMAND`: the exact argv and a v1 body that a copy of `parseHandoff`'s rules accepts (a reason with spaces reads back on one line); orca absent, non-zero exit or watchdog timeout ⇒ `skipped`/`failed`, logged, exit 0, release and label calls unchanged; release → label → send order; no orca call out of scope, when disabled, on a head read failure or on a plain release; the one-place grep.
- `test-review-heal-next-step.sh` legs: `claimed`, `claim_unreadable`, `claim_lost` before the fix spawn, release on READY/ESCALATED/error, `--claim-outer` never releases, out-of-scope output byte-identical apart from the `claim` field; the per-run holder (two standalone drains differ); `write_prefix` on every emitted write with the env unset and none with it set, checked by a test-local copy of the guard's admit rule; prompt-lint for the pre-push assert and the prefixed push form.
- `test-dispatch-pr-review.sh`: the holder in the `DRY_RUN_DISPATCH` env, the unprefixed push entry unchanged, the one new allowlist entry; still no raw `gh api`.
- `test-automate-next-step*` / `test-automate-lanes*`: `claim_holder:` written once at INIT and kept across a resume; two lanes get distinct holders; the holder in every phase and lane launch env and in the inline drain invocation; drain-step take plus `--claim-outer --claim-holder` in the invocation; `claimed` park; `--parked --reason` after `PARK:` (gate and merge-park) with exactly one stub-orca send naming the run's holder and the gate's reason; plain release and an empty stub-orca log after MERGE/safe/escalated/claimed; orca absent or failing ⇒ the park block byte-identical, Progress `handoff: skipped|failed`; `gate_eval()` body hash unchanged; the `gh pr merge --squash` invariant grep unchanged.
- Live: the `studio-sandbox` round trip (each story's Validation).

## Resolved with orca-plugin-dev (2026-11-28)

1. **Park label:** agreed, and they add it to CLAIM.md. Loomwright adds it after releasing on a trusted-auto-merge gate PARK. The merge bot removes it when it takes the claim, and any Loomwright take removes it too.
2. **Which parks:** only auto-merge gate PARKs. Safe-mode `awaiting_merge` and escalated parks never get it.
2a. **Wake-up (later the same day):** the label cannot wake `pr-merge`, because `github.labeled` ignores the owner's own labels. Keep the label and add the direct handoff above, on the same parks, in scope only and fail-safe (§"Park signal, part 2").
3. **Lease:** 60 min with half-life renewal is fine. The contract documents a 120-min soft cap.
4. **Holder:** must be 1–100 chars of `A-Z a-z 0-9 . _ : @ / + -`, so sanitise the host and validate/truncate the whole id. The `claim-guard` hook is installed on this Mac and admits a write only when the session env or the command prefix equals the holder exactly; hence §"The holder must reach every PR write". Granularity is per run (§"Holder id").
5. **Fail mode:** closed in scope, skipped outside scope or without `gh`. Agreed.

## Still open (not blocking)

- A PR parked `claimed` waits for the owner's `--resume`; Loomwright does not watch for the claim to free up.
- The drain's own marker and escalation comments are posted by scripts inside driver calls that renew first. The guard cannot see them, so no per-comment assert is planned.

## Housekeeping

The requirement set lives in `.supervisor/requirements/orca-claim/` (gitignored; it belongs on the metadata branch). The local commit that force-adds it exists only so the worktree cannot lose it. **Drop that commit before any PR** and push the set with meta-sync instead.
