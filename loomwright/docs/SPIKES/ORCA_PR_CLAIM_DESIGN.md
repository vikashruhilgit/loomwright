# Orca PR claim support: design note

Status: proposed, not implemented (2026-11-28; updated the same day with orca-plugin-dev's answers, the direct `pr-merge` handoff, and orca-plugin-dev's final answer: hand the claim over before the label, `dev-bot` from `LOOMWRIGHT_ORCA_DEV_BOT`, holder in the session env only). Requirement set: `.supervisor/requirements/orca-claim/` (three stories plus `_BACKLOG-…-orca-pr-claim.md`; these are gitignored and travel on the metadata branch). Contract: `vikashruhilgit/loomwright-orca` `docs/CLAIM.md` v1 (reference implementation `src/claim.ts`), `docs/HANDOFF.md` §1 and §5 (the park), `docs/GUARD.md` (who may merge and push). Counterpart already on loomwright-orca main: PR #7 (`a1de67b`: `claim-step.js handover`, the dev-bot side of the handoff) and PR #9 (`5ad9434`: the merge/push guard, `loomwright@*` merges on a `loomwright: true` project).

## The contract in one paragraph

A claim is one PR issue comment whose body holds `<!-- loomwright-claim v1 holder=<id> kind=<orca-bot|loomwright> lease_until=<ISO Z> -->`, plus the label `loomwright:claimed`, which is for search only. Only comments by OWNER/MEMBER/COLLABORATOR count. The holder is the earliest-created live marker (ties go to the lower comment id). **take** posts a marker and then re-reads; if it lost the race it deletes its own marker. **renew** edits the comment in place and never revives an expired marker. **release** deletes every marker you own and removes the label when no other live marker remains.

## Park signal: the `loomwright:parked` label

`release` **deletes** the marker comment, so a `reason=parked` field on the marker would disappear at the moment it is needed. The contract also lets readers ignore everything except the marker's four fields, so a fifth field may be dropped by strict parsers (the reference regex would still match, but nothing promises that). A label survives release, can be searched (`label:loomwright:parked`), lets a bot list candidates the way it already lists `loomwright:claimed`, and costs one REST call (the add-labels endpoint creates a label the repo lacks). Order on the main path: **hand the claim over to `pr-merge`, then add the label** (next section). Only the fallback releases, and then it releases first and labels second, so a reader that sees the label finds the PR free. The merge bot removes the label once it holds the claim (`claim-step.js unpark` after a handover, `take` on the fallback). **Any successful Loomwright take (fresh or a renew-by-take) also removes it**, and only after the race re-read shows we won, so a stale label never wakes the bot and a lost race changes nothing. Only a `gate-eval` `PARK:` sets the label (the loop's gate and `--merge-parked`). Safe-mode `awaiting_merge` parks, escalated parks and `MERGE` do a plain release. orca-plugin-dev agreed to all of this on 2026-11-28; CLAIM.md §"The parked label" now documents it.

## The park: hand the claim to `pr-merge`, label, send the handoff

The label alone does not wake the merge bot. Orca's `github.labeled` automation trigger ignores labels added by the owner's own GitHub account, and that is the account Loomwright's `gh` runs as (loomwright-orca `docs/bots/pr-merge.md` §"Wake-ups"). So a gate PARK follows HANDOFF.md §5, in this order:

1. **Hand the claim over** with the reference CLI, not a reimplementation:
   `LOOMWRIGHT_CLAIM_HOLDER=<holder> node <checkout>/cli/lib/cli/src/claim-step.js handover --repo <o/r> --pr <n> --to ${LOOMWRIGHT_ORCA_MERGE_BOT:-pr-merge} --lease-minutes 60`.
   `handover` posts pr-merge's marker before it deletes ours, so there is no gap and never two holders (HANDOFF.md §"Why this order"). The script is committed and compiled in loomwright-orca, so nothing is built. It prints JSON, and only `"ok": true` counts as done. Anything else (`ok: false`, no `ok`, not JSON, a non-zero exit, a timeout) is a refused handover and takes the fallback.

   **Where `<checkout>` comes from** (read-only, in this order; owner-confirmed 2026-11-28, location from orca-plugin-dev):
   1. `$LOOMWRIGHT_ORCA_CHECKOUT`, if set. It is used as given; a wrong path is not second-guessed.
   2. Otherwise, the installed claim guard: in the Claude Code user settings, the `PreToolUse` hook `command` ending in `# loomwright-claim-guard` (install.sh writes `'<node>' '<checkout>/hooks/claim-guard/lib/hooks/claim-guard/src/main.js' # loomwright-claim-guard`). The checkout is the path before `/hooks/claim-guard/`. On the owner's Mac it is `~/Documents/work/personal/loomwright-orca` (read 2026-11-28; its `claim-step.js` is present). No entry, conflicting entries or an unreadable file resolve nothing.
   3. Otherwise, no handover: release plus label.

   `<checkout>/cli/lib/cli/src/claim-step.js` must exist as a file before `node` runs, or the fallback runs with no `node` call. Loomwright never writes, builds or runs git in that checkout; the guard refuses an agent's edits and git commands there anyway (GUARD.md rule 3). The output names the source (`checkout=env|claim_guard|none`). `/automate` launchers pass `LOOMWRIGHT_ORCA_CHECKOUT` on only when the coordinator has it set; otherwise each park resolves the checkout itself, so a derived path is never copied into a session env.
2. **Add `loomwright:parked`.**
3. **Send the handoff:**

```sh
"${ORCA_CLI_COMMAND:-orca}" orchestration send --to bot:${LOOMWRIGHT_ORCA_MERGE_BOT:-pr-merge} \
  --type status --subject "loomwright-handoff <owner/repo>#<n>" --body-file -   # body on stdin
```

`--type status`, not `handoff`: Orca refuses `--type handoff` from a dispatched worker ("Giving the job away is the call of the bot that started you"), and `/automate` usually runs as one. `pr-merge` treats any message whose body starts with `loomwright-handoff v1` as its job, whatever the type; status rather than question because replies go to the dev bot named in the body, never to the sender (orca-plugin-dev's contract decision, 2026-11-29; loomwright#1035). Contract: [HANDOFF.md](https://github.com/vikashruhilgit/loomwright-orca/blob/main/docs/HANDOFF.md); status variant: [loomwright-orca#13](https://github.com/vikashruhilgit/loomwright-orca/pull/13), merged as [5fc2530](https://github.com/vikashruhilgit/loomwright-orca/commit/5fc2530).

The body is the HANDOFF.md v1 form, which `pr-merge` reads with `src/handoff.ts` `parseHandoff`:

```
loomwright-handoff v1
repo: <owner/repo>
pr: <n>
project: <repo name>
dev-bot: <$LOOMWRIGHT_ORCA_DEV_BOT, else none>
head: <40-char head SHA, read live with gh pr view --json headRefOid>
round: 1
reason: <gate-eval's PARK reason, whitespace collapsed to one line, max 200 chars>
holder: loomwright@<host>/<run_id>
```

- **`dev-bot` is an Orca bot, never the Loomwright run.** pr-merge sends its replies (`merged`, `fix-needed`, `waiting-owner`) to the handoff's `dev-bot` (`replyRecipient`), and a Loomwright run cannot act on a reply. So it comes from `LOOMWRIGHT_ORCA_DEV_BOT`, which whoever starts the run sets (`lw-dev` for loomwright, `studio-dev` for loomwright-studio). Unset, it is written `dev-bot: none`, which HANDOFF.md requires to be said rather than left out; pr-merge then answers the project's settings `devBot`, else the owner. A value that is `none`, fails `HOLDER_RE` or starts with `loomwright@` is written as `none` with a stderr note. The run's holder travels on the `holder:` line, which the parser skips, like `reason:`.
- **The fallback** (HANDOFF.md §5): a refused handover (`not-held`, `held`, `lost-race`, or no parseable answer), or any pre-check that makes the handover pointless (out of scope, `LOOMWRIGHT_ORCA_PARK_HANDOFF=0`, no Orca CLI, no checkout resolved, no `claim-step.js` in it, no `node`, an unreadable head), does release then label and sends nothing. The pre-checks run before the handover, so `pr-merge` is never handed a claim nobody will tell it about. A refusal whose `reason` is `not-accepting` is not this fallback: it takes the receiver fallback below.
- **Receiver readiness** (loomwright-orca `docs/HANDOFF.md` §"Receiver readiness"; loomwright#1065: on #1061 and #1063 the claim moved to a read-only `pr-merge`, nobody acted, and the owner released the claims by hand). After the pre-checks and before any GitHub write, the park asks `node <checkout>/cli/lib/cli/src/claim-step.js receiver --to <merge bot>` (the same watchdog, child env and holder as the handover, the same merge bot the handover names). Only exit 0 hands over; the park keys on the exit code, never on `accepting` alone. Exit 11 (`not_accepting`), 20 (`receiver_unknown`), 2 or any other code (`receiver_unavailable`) or a watchdog timeout (`timeout`) runs no handover and takes the **receiver fallback**: release first, then `loomwright:parked`, then ONE `--type status` send of the same `loomwright-handoff v1` body to a **stand-in** bot. A handover refused `not-accepting` (exit 11 or 20, one JSON object) takes the same fallback with `handover=refused` and its reason from the same exit-code mapping (`not_accepting` or `receiver_unknown`). The stand-in is `LOOMWRIGHT_ORCA_MERGE_BOT` when set and non-empty (it may be the non-accepting bot itself: a status message moves no claim), else the dev bot when it passes the `dev-bot:` rule above (one shared check, so `dev_bot_invalid` is said at most once per run), else none, which sends nothing (`handoff=skipped stand_in=none`). A failed send is not retried and nothing is handed back: the claim is already free. The result line is `released parked=added|failed handover=skipped|refused handoff=sent|failed|skipped stand_in=<bot|none> reason=<why>[ (<send's first error line>|timeout)] checkout=<src>`; `stand_in=` sits before `reason=`, so the driver reads `parked=`, `handover=`, `handoff=` and `reason=` unchanged, and the Progress line reads e.g. `claim released (handover: skipped, parked label: added, handoff: sent not_accepting)`. Every outcome of this fallback, sent included, writes the park's stderr line and a `pr_claim_handoff` session-log line.
- **A send that fails after the handover** (no such bot, Orca down, the 20 s watchdog): hand the claim back the same no-gap way, as loomwright-orca's `handoff-step` does (`handover --holder pr-merge --to <holder>`), then release. The label is already on. If the hand-back fails too, pr-merge's marker blocks the PR until its 60-minute lease ends (`restored=false`, said on stderr and in the Progress line).
- **What pr-merge then does** (HANDOFF.md §2 step 2): it holds the claim and the PR carries `loomwright:parked`, so it runs `claim-step.js unpark` and its decision table. On the fallback it finds the PR free with the label and takes it (a take removes the label).
- **Isolation.** All of this lives in `pr-claim.sh release --parked` (`scripts/adapters/orca/`). It is the only code in `loomwright/` that names `orchestration send`, `claim-step.js`, `ORCA_CLI_COMMAND`, `LOOMWRIGHT_ORCA_CHECKOUT` or `LOOMWRIGHT_ORCA_DEV_BOT`, and a test greps for that. `automate-next-step.sh` only passes `--parked --reason`.
- **Fail-SAFE, detected at runtime.** Loomwright is a general plugin, so the Orca CLI and the loomwright-orca checkout are optional. Every outcome is logged: on stderr, as a session-log `pr_claim_handoff` line, and on the park's Progress line `claim <handed to pr-merge|released> (handover: done|refused|skipped, parked label: added|failed, handoff: sent|skipped|failed[ <why>])` (`handoff: sent` with `handover: skipped|refused` is the receiver fallback above). The park is exactly what it was before: same `pause_reason`, message and exit. The run never fails because of a handover or a handoff.
- **Which parks.** A trusted-auto-merge `gate-eval` `PARK:` (the loop's gate and `--merge-parked`). Safe-mode `awaiting_merge`, `escalated`, `claimed`, `claim_holder_not_in_session` and `MERGE` do a plain release: no handover, no label, no send.
- **Why the body is not `repo=… from=… reason=…`.** The first request wrote the fields that way, but `parseHandoff` needs the header line and then `key: value` lines, and refuses a single `k=v` line.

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
- Cost: none where Loomwright launches the session (detached drains, fresh phases, lanes), because it sets the env there. Where it does not (an inline `/review-pr`, `--inline-phases`, the coordinator's fix-now re-drain), the owner's session must already carry `LOOMWRIGHT_CLAIM_HOLDER=loomwright@<host>/<label>`; the next section says what happens when it does not. The holder is recorded where the run's state lives (`## Run Config` `claim_holder:`, or the driver sidecar), so `--resume` renews its own live claim instead of being locked out until the lease expires.
- Resolution (`pr-claim.sh holder`): an explicit `--holder`/`--claim-holder` first, then `$LOOMWRIGHT_CLAIM_HOLDER`, then the generated id (generated only by the code that launches the session). A flag or env value must start with `loomwright@`, the form the guard's `loomwright@*` merger pattern matches.
- Sanitising:
  - `<host>` is `hostname -s` with a trailing `.local` stripped and other disallowed characters replaced by `-`, cut to 40 chars.
  - `<run-id>` gets the same character rule, and the whole id is cut to 100 chars.
  - The result must match `^[A-Za-z0-9._:@/+-]{1,100}$`; if not, it exits 2. An explicit value that fails this is refused, never rewritten.

## The holder must be in the session env (claim-guard)

The `claim-guard` hook is installed on this Mac (scope `vikashruhilgit`). For each tool call that writes to a PR (`gh pr comment|edit|merge|review…`, `gh api` non-GET to the PR, `git push` to its branch) it admits the call only when the writer is the live holder. It takes the writer's identity from the environment the Claude Code session was started with. When that is set, a `LOOMWRIGHT_CLAIM_HOLDER=<id>` command prefix is **ignored** for merges; when it is unset, a prefix is only an unauthenticated declaration (loomwright-orca `docs/GUARD.md` §"Who the session is", PR #9 `5ad9434`). So the earlier `write-prefix` design is dropped: **every Loomwright session that writes to a PR carries `LOOMWRIGHT_CLAIM_HOLDER=loomwright@<host>/<run_id>` in its env, and no instruction Loomwright prints carries a prefix.** The guard reads command text only, so writes made inside a script (`bash scripts/x.sh`) are not seen. Spawn paths:

| Path | Who issues the write | How the holder gets there |
|---|---|---|
| Detached drain (`dispatch-pr-review.sh`, also reached from the `gh pr create` PostToolUse backstop) | runner model + its Task fix workers (same process) | dispatcher generates the holder and puts it in the `claude -p` env, and passes the same value as `--claim-holder`. The pinned exact push allowlist entry is unchanged |
| `/automate` fresh phase sessions (`phase-launch`, `automate-lanes.d/phase.sh`) | phase session + Task fix workers | `LOOMWRIGHT_CLAIM_HOLDER=<claim_holder>` added to the launch `env`, plus the coordinator's `LOOMWRIGHT_ORCA_*`/`ORCA_CLI_COMMAND` values |
| `/automate --parallel` lanes (`automate-lanes.d/launch.sh`) | lane session(s) | same, with the lane's own holder |
| Inline `/review-pr`, `--inline-phases` drain, the coordinator's fix-now re-drain | the owner's own session, whose env Loomwright cannot set | the session must have been started with the holder. In scope, `pr-claim.sh session-check <holder>` runs before any claim read or write. Amended 2026-12-13: an inline `--until-mergeable` drain with no holder at all asks `pr-claim.sh guard`; when no claim-guard watches the session it generates a per-run holder (`review-<pr#>-<hex>`, as the detached drain does) instead of refusing. A mismatch fails closed: the drain ends `ESCALATED claim_holder_not_in_session`, `--inline-phases` stops at INIT, and a fresh-phase run withholds the fix-now re-drain (`fix-now unavailable: holder not in this session`; its findings are followed up) |
| Driver/engine internal `gh` calls (marker comments, labels, escalation comments) | scripts | not seen by the guard. The env is set on them anyway, for consistency |
| The merge (`gate-eval`'s `gh pr merge --squash`) | `automate-helpers.sh` (script) | not seen by the guard. It runs after the claim assert, with the env set. On a project set up with `loomwright: true`, GUARD.md rule 1 admits `loomwright@*` merges alongside `pr-merge`, so a direct merge as the holder would pass too. The model is never handed a merge command |

**No push to the base.** GUARD.md rule 2a refuses any push to a set-up project's base branch, `pr-merge` included. Loomwright's pushes already go to the PR branch, its own trail branch, a wave branch or the metadata branch; story 03 adds a test that fails on any engine push to `<base>`.

The tests capture each launch env and check that it names the holder. A test-local copy of the guard's admit rule (session env == live holder) runs over every write command the drivers emit, and a prompt-lint fails on any `LOOMWRIGHT_CLAIM_HOLDER=` prefix in a printed instruction. The live validation runs with the real hook installed.

## Lease, cadence

- Lease: **60 min** (the contract's plugin default is 30; orca-plugin-dev agreed to 60 with half-life renewal). The contract's **soft cap is 120 min**: `LOOMWRIGHT_CLAIM_LEASE_MIN` above 120 is refused, and a longer job renews instead. Renewal happens on driver calls, not in a heartbeat process, and the longest gap between driver calls is one fix-worker spawn (these have run 30–44 min). Each driver call does `renew-if-due` (renew when under half the lease remains), and a full renew runs just before every fix-worker spawn. The fix worker runs `pr-claim.sh assert` right before `git push`. If the lease ran out during a fix that took longer than the lease, the result is `claim_lost`, not an unclaimed push. The cost: a crashed holder locks the PR for up to 60 min.

## Where take / renew / release hook in

| Surface | take | renew / re-check | release |
|---|---|---|---|
| `review-heal-next-step.sh` (until-mergeable driver, all entry paths) | `start` step. `held` ⇒ ESCALATED `termination_reason: claimed`, summary `claimed by <holder>` | every call `renew-if-due`; full renew before the `fix worker` spawn; worker asserts before push | `finish`, on every terminal path, only when it took the claim itself (no `--claim-outer`) |
| default `/review-pr` loop (`skills/review-heal/SKILL.md` Step 1/2, model-run) | Step 1 | per iteration + pre-push assert | every exit |
| `dispatch-pr-review.sh` (detached) | — | — | — (generates the holder, puts it in the session env, passes `--claim-holder`, allowlists exactly seven path-anchored `pr-claim.sh` subcommands: `assert`, `scope`, `holder`, `session-check`, `take`, `renew-if-due`, `release`) |
| `automate-next-step.sh` | `drain` step before the owned-drain spawn (passes `--claim-outer --claim-holder <claim_holder>`); fix-now re-drain, RECONCILE, `--merge-parked`. `held` ⇒ park `pause_reason: claimed` | the `gate-eval` step asserts before calling `gate-eval` | after `MERGE` / safe / escalated / claimed park: plain. After `PARK:`: `--parked` (handover to `pr-merge`, label, handoff; release plus label as the fallback) |

`automate-helpers.sh gate_eval()` is not changed (pinned by a body-hash test). The claim check runs in its caller, so the seven conditions and the single merge executor keep their current behaviour.

## Race handling

`take` follows contract step 4: post, re-read, and if the earliest live counting marker is not ours, delete ours and return `held … reason=lost-race`, which is treated like `held`. Resolution is recomputed on every read, so a loser that briefly believed it had won finds out at its next renew or assert. Both of those run before every push and before the merge.

## Files

New, in the Orca adapter directory (it names the Orca CLI and its conventions, so it lives under `scripts/adapters/orca/`, never in core — `docs/ARCHITECTURE_CONTRACTS.md` §"Portability"): `scripts/adapters/orca/pr-claim.sh` (subcommands and exit codes: see the USAGE header of `scripts/adapters/orca/pr-claim.sh`; reads via `${LOOMWRIGHT_GH_BIN:-gh}`, so tests can stub it), `scripts/adapters/orca/test-pr-claim.sh`, `scripts/adapters/orca/fixtures/pr-claim-contract-v1.json` (the reference's marker strings and regex cases, for parity). Changed: `review-heal-next-step.sh`, `dispatch-pr-review.sh`, `automate-next-step.sh`, `skills/review-heal/SKILL.md`, `commands/review-pr.md` (`--claim-outer`, `--claim-holder`), `agents/review-pr.md`, `automate-lanes.d/{phase,launch}.sh` (holder in the launch env), the `skills/automate-loop/` per-item, merge-gate, run-file (`claim_holder:` in `## Run Config`), resume and lanes docs, `docs/result-schemas/{review-heal-result,review-heal-next-step,automate-run}.md` (new `claim` field, the `claimed`/`claim_unreadable`/`claim_lost`/`claim_holder_not_in_session` termination reasons, `pause_reason: claimed`), plus token budgets and a `changelog.d/` fragment for each PR.

## Tests to add

- `test-pr-claim.sh` (stub gh with a comment store and a call log): marker format and regex parity; association filter; v1/kind/holder/lease validation; earliest-live and id-tiebreak; expired ignored; take free/held/self-renew/lost-race (the stub injects an earlier rival between create and re-read); renew-expired refused; release deletes only our markers and keeps the label while another live marker exists; `--parked` ordering (handover, then label, then send; on the fallback, marker deletes before the label call); out-of-scope and no-gh make **zero** gh calls; API error ⇒ exit 12, while release stays 0; invalid holder or lease (over 120 min included) ⇒ exit 2; take (fresh and renew-by-take) removes `loomwright:parked` only after winning, and a lost race keeps it; `holder` sanitising (`.local` stripped, bad chars to `-`, 100-char cut, an invalid explicit value refused); `session-check` 0 iff the env equals the holder, else 13; a non-`loomwright@` explicit holder refused; `release --parked` with a stub orca (`ORCA_CLI_COMMAND`) and a stub `claim-step.js` (`LOOMWRIGHT_ORCA_CHECKOUT`): the exact handover and send argv, and a v1 body that a copy of `parseHandoff`'s rules accepts (`dev-bot` from `LOOMWRIGHT_ORCA_DEV_BOT` or `none`, `holder:` the run's holder, a reason with spaces on one line); handover refused ⇒ release then label, no send; the receiver asked first (exit 0 hands over; 11, 20, 2, any other code or a timeout ⇒ no handover, and with a `not-accepting` handover refusal the receiver fallback: release, label, one status send to the stand-in — the merge-bot setting, the dev bot or none — whose failure is not retried or handed back); orca or `claim-step.js` absent, disabled or head unreadable ⇒ no handover, release then label; send failure or watchdog timeout after a handover ⇒ hand-back then release (`restored=true|false`), exit 0; no `claim-step.js` or orca call out of scope or on a plain release; the one-place grep.
- `test-review-heal-next-step.sh` legs: `claimed`, `claim_unreadable`, `claim_lost` before the fix spawn, release on READY/ESCALATED/error, `--claim-outer` never releases, out-of-scope output byte-identical apart from the `claim` field; the per-run holder (two detached drains differ); `claim_holder_not_in_session` with the env unset or different; no prefix on any emitted write, checked by a test-local copy of the guard's admit rule; prompt-lint for the pre-push assert and against any `LOOMWRIGHT_CLAIM_HOLDER=` prefix.
- `test-dispatch-pr-review.sh`: the holder in the `DRY_RUN_DISPATCH` env and the same value as `--claim-holder`, the push entry unchanged, the one new allowlist entry; still no raw `gh api`.
- `test-automate-next-step*` / `test-automate-lanes*`: `claim_holder:` written once at INIT and kept across a resume; two lanes get distinct holders; the holder and the Orca settings in every phase and lane launch env; `--inline-phases` and the fix-now offer with the coordinator env unset; drain-step take plus `--claim-outer --claim-holder` in the invocation; `claimed` park; `--parked --reason` after `PARK:` (gate, merge-park, a lane) with one handover, the label, and one stub-orca send whose `holder:` is the run's holder, `dev-bot:` the env's bot or `none`, `reason:` the gate's; a refused handover ⇒ release, label, no send; empty `claim-step.js` and orca logs after MERGE/safe/escalated/claimed; orca absent or failing ⇒ the park block byte-identical, Progress `handover: …, handoff: skipped|failed`; no engine push to `<base>`; `gate_eval()` body hash unchanged; the `gh pr merge --squash` invariant grep unchanged.
- Live: the `studio-sandbox` round trip (each story's Validation).

## Resolved with orca-plugin-dev (2026-11-28)

1. **Park label:** agreed, and CLAIM.md now has it. Loomwright adds it on a trusted-auto-merge gate PARK (after the handover since item 6; after a release on the fallback). The merge bot removes it when it takes the claim, and any Loomwright take removes it too.
2. **Which parks:** only auto-merge gate PARKs. Safe-mode `awaiting_merge` and escalated parks never get it.
2a. **Wake-up (later the same day):** the label cannot wake `pr-merge`, because `github.labeled` ignores the owner's own labels. Keep the label and add the direct handoff above, on the same parks, in scope only and fail-safe (§"Park signal, part 2").
3. **Lease:** 60 min with half-life renewal is fine. The contract documents a 120-min soft cap.
4. **Holder:** must be 1–100 chars of `A-Z a-z 0-9 . _ : @ / + -`, so sanitise the host and validate/truncate the whole id. Granularity is per run (§"Holder id"). The command-prefix route this item first allowed is gone (item 6).
5. **Fail mode:** closed in scope, skipped outside scope or without `gh`. Agreed.
6. **Final answer (2026-11-28; the counterpart is on loomwright-orca main as PR #7 `a1de67b` and PR #9 `5ad9434`):**
   - The handoff body is the HANDOFF.md v1 form: the `loomwright-handoff v1` header, then `repo`, `pr`, `project`, `dev-bot`, `head` (the live 40-hex SHA) and `round: 1`, plus `reason:` and `holder: loomwright@<host>/<run_id>`, which the parser skips.
   - On a park: `claim-step handover --to pr-merge` (no gap, never two holders), then `loomwright:parked`, then the send. A refused handover falls back to release plus the label. pr-merge removes the label once it holds the claim. This replaces "release, then label".
   - `dev-bot` must be an Orca bot: `LOOMWRIGHT_ORCA_DEV_BOT`, set by whoever starts the run (`lw-dev` for loomwright, `studio-dev` for loomwright-studio), else `dev-bot: none`. Replies go to the dev bot, never to the Loomwright run. This closes the "Known limit" the earlier draft raised about `dev-bot: loomwright@…`.
   - Loomwright sessions carry `LOOMWRIGHT_CLAIM_HOLDER=loomwright@<host>/<run_id>` in their environment; a command prefix does not count. On a project set up with `loomwright: true` the guard allows merges by `loomwright@*` alongside `pr-merge`. Nobody pushes to a set-up project's base branch.

## Still open (not blocking)

- A PR parked `claimed` waits for the owner's `--resume`; Loomwright does not watch for the claim to free up.
- The drain's own marker and escalation comments are posted by scripts inside driver calls that renew first. The guard cannot see them, so no per-comment assert is planned.
- Inline runs need the owner to start Claude Code with `LOOMWRIGHT_CLAIM_HOLDER` set on in-scope repos. Loomwright refuses rather than guessing; whether `/setup` should offer to set it is a later question.
- The checkout derivation depends on install.sh's entry format. If loomwright-orca changes that format, step 2 resolves nothing and the park falls back to release plus label until `LOOMWRIGHT_ORCA_CHECKOUT` is set; it never guesses.

## Housekeeping

The requirement set lives in `.supervisor/requirements/orca-claim/` (gitignored; it belongs on the metadata branch). The local commit that force-adds it exists only so the worktree cannot lose it. **Drop that commit before any PR** and push the set with meta-sync instead.
