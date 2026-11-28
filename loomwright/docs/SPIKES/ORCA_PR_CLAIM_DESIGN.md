# Orca PR claim support: design note

Status: proposed, not implemented (2026-11-28). Requirement set: `.supervisor/requirements/orca-claim/` (three stories plus `_BACKLOG-…-orca-pr-claim.md`; these are gitignored and travel on the metadata branch). Contract: `vikashruhilgit/loomwright-orca` `docs/CLAIM.md` v1; reference implementation `src/claim.ts`.

## The contract in one paragraph

A claim is one PR issue comment whose body holds `<!-- loomwright-claim v1 holder=<id> kind=<orca-bot|loomwright> lease_until=<ISO Z> -->`, plus the label `loomwright:claimed`, which is for search only. Only comments by OWNER/MEMBER/COLLABORATOR count. The holder is the earliest-created live marker (ties go to the lower comment id). **take** posts a marker and then re-reads; if it lost the race it deletes its own marker. **renew** edits the comment in place and never revives an expired marker. **release** deletes every marker you own and removes the label when no other live marker remains.

## Park signal: the `loomwright:parked` label

`release` **deletes** the marker comment, so a `reason=parked` field on the marker would disappear at the moment it is needed. The contract also lets readers ignore everything except the marker's four fields, so a fifth field may be dropped by strict parsers (the reference regex would still match, but nothing promises that). A label survives release, can be searched (`label:loomwright:parked`), lets a bot list candidates the way it already lists `loomwright:claimed`, and costs one REST call (the add-labels endpoint creates a label the repo lacks). Order: **release first, then add the label**, so a bot woken by the label finds the PR free. A later Loomwright `take` removes `loomwright:parked`, and so should the merge bot when it takes the PR. Only a `gate-eval` `PARK:` sets the label (the loop's gate and `--merge-parked`). Safe-mode `awaiting_merge` parks, escalated parks and `MERGE` do a plain release.

## Fail mode

- **Fail-OPEN (no-op):** the repo owner is not in `LOOMWRIGHT_CLAIM_OWNERS` (default `vikashruhilgit`, the same knob `claim-guard` uses), or there is no `gh` on PATH. No GitHub call is made, and `claim: skipped_*` is recorded. Outside scope nobody honours the claim, so taking one only costs API calls. Without `gh`, the drain's own reads already fail and it escalates, so a claim gate would add nothing.
- **Fail-CLOSED in scope:** the claim cannot be read or written (`unreadable`), so the drain does not work the PR (`ESCALATED claim_unreadable`, or `/automate` parks `claimed`). A claim is a mutual-exclusion gate, and CLAUDE.md's bimodal invariant says correctness gates fail closed: a fail-safe reader feeding a gate reads as "clean". Also, `claim-guard` already fails closed in the same scope, so a fail-open drain would just have its push refused halfway through a round.
- **`release` is fail-SAFE** (always exit 0): if it fails, lease expiry frees the PR. If adding the parked label fails, the failure is recorded (`parked label: failed`) and is not fatal.

## Holder id, lease, cadence

- Holder: `$LOOMWRIGHT_CLAIM_HOLDER` if it is set and valid, else `loomwright@<hostname -s>`. It stays the same per machine, so the `/automate` coordinator, its fresh-session drain and a `--resume` all count as the same holder, and taking again is a renew. Using the same env var as `claim-guard` lets the guard admit Loomwright's own direct `gh` and `git push` calls once the owner sets it in the session env.
- Lease: **60 min** (the contract's plugin default is 30). Renewal happens on driver calls, not in a heartbeat process, and the longest gap between driver calls is one fix-worker spawn (these have run 30–44 min). Each driver call does `renew-if-due` (renew when under half the lease remains), and a full renew runs just before every fix-worker spawn. The fix worker runs `pr-claim.sh assert` right before `git push`. If the lease ran out during a fix that took longer than the lease, the result is `claim_lost`, not an unclaimed push. The cost: a crashed holder locks the PR for up to 60 min.

## Where take / renew / release hook in

| Surface | take | renew / re-check | release |
|---|---|---|---|
| `review-heal-next-step.sh` (until-mergeable driver, all entry paths) | `start` step. `held` ⇒ ESCALATED `termination_reason: claimed`, summary `claimed by <holder>` | every call `renew-if-due`; full renew before the `fix worker` spawn; worker asserts before push | `finish`, on every terminal path, only when it took the claim itself (no `--claim-outer`) |
| default `/review-pr` loop (`skills/review-heal/SKILL.md` Step 1/2, model-run) | Step 1 | per iteration + pre-push assert | every exit |
| `dispatch-pr-review.sh` (detached) | — | — | — (exports `LOOMWRIGHT_CLAIM_HOLDER`, allowlists `pr-claim.sh assert`) |
| `automate-next-step.sh` | `drain` step before the owned-drain spawn (passes `--claim-outer`); fix-now re-drain, RECONCILE, `--merge-parked`. `held` ⇒ park `pause_reason: claimed` | the `gate-eval` step asserts before calling `gate-eval` | after `MERGE` / safe / escalated park: plain. After `PARK:`: `--parked` |

`automate-helpers.sh gate_eval()` is not changed (pinned by a body-hash test). The claim check runs in its caller, so the seven conditions and the single merge executor keep their current behaviour.

## Race handling

`take` follows contract step 4: post, re-read, and if the earliest live counting marker is not ours, delete ours and return `held … reason=lost-race`, which is treated like `held`. Resolution is recomputed on every read, so a loser that briefly believed it had won finds out at its next renew or assert. Both of those run before every push and before the merge.

## Files

New: `scripts/pr-claim.sh` (subcommands `take|renew|renew-if-due|assert|release [--parked]|check`, exits 0 ok/skipped · 10 held · 11 expired · 12 unreadable · 2 usage; reads via `${LOOMWRIGHT_GH_BIN:-gh}`, so tests can stub it), `scripts/test-pr-claim.sh`, `scripts/fixtures/pr-claim-contract-v1.json` (the reference's marker strings and regex cases, for parity). Changed: `review-heal-next-step.sh`, `dispatch-pr-review.sh`, `automate-next-step.sh`, `skills/review-heal/SKILL.md`, `commands/review-pr.md` (`--claim-outer`), `agents/review-pr.md`, the `skills/automate-loop/` per-item, merge-gate, run-file and resume docs, `docs/result-schemas/{review-heal-result,review-heal-next-step,automate-run}.md` (new `claim` field, the `claimed`/`claim_unreadable`/`claim_lost` termination reasons, `pause_reason: claimed`), plus token budgets and a `changelog.d/` fragment for each PR.

## Tests to add

- `test-pr-claim.sh` (stub gh with a comment store and a call log): marker format and regex parity; association filter; v1/kind/holder/lease validation; earliest-live and id-tiebreak; expired ignored; take free/held/self-renew/lost-race (the stub injects an earlier rival between create and re-read); renew-expired refused; release deletes only our markers and keeps the label while another live marker exists; `--parked` ordering (release calls logged before the label call); out-of-scope and no-gh make **zero** gh calls; API error ⇒ exit 12, while release stays 0; invalid holder or lease ⇒ exit 2.
- `test-review-heal-next-step.sh` legs: `claimed`, `claim_unreadable`, `claim_lost` before the fix spawn, release on READY/ESCALATED/error, `--claim-outer` never releases, out-of-scope output byte-identical apart from the `claim` field; prompt-lint for the pre-push assert sentence.
- `test-dispatch-pr-review.sh`: env export and the one new allowlist entry; still no raw `gh api`.
- `test-automate-next-step*`: drain-step take plus `--claim-outer` in the invocation; `claimed` park; `--parked` after `PARK:` (gate and merge-park); plain release after MERGE/safe/escalated; `gate_eval()` body hash unchanged; the `gh pr merge --squash` invariant grep unchanged.
- Live: the `studio-sandbox` round trip (each story's Validation).

## Open questions for orca-plugin-dev / the owner

1. **Park signal in the contract.** `loomwright:parked` is not in CLAIM.md. Add it, saying who sets it (Loomwright, after release), who clears it (the merge bot when it takes the PR; Loomwright on its next take), and whether the reason should also be posted (Loomwright keeps the reason in its run file and posts nothing).
2. **Which parks wake the merge bot?** As proposed, only `--auto-merge` gate `PARK:`s. A safe-mode `awaiting_merge` park means "the owner merges", and an escalated park means "a human must look", so neither gets the label. Confirm.
3. **Lease length.** Is a 60-min Loomwright lease acceptable (the contract names a 30-min default only for the Orca plugin)? Is there a maximum?
4. **Guard and holder id.** `claim-guard` admits a write only when the live holder equals the declared holder. Could it also accept `kind=loomwright holder=loomwright@<this host>` without the env var? If not, the owner must set `LOOMWRIGHT_CLAIM_HOLDER` in settings for every session where the guard is installed.
5. **One holder per machine.** Two Loomwright processes on one host would share a holder. Loomwright's single-drain invariant keeps that from happening on one PR. Is per-host holder granularity acceptable to the bot side?
6. **Claimed PRs on resume.** A `claimed` park waits for the owner's `--resume`, and Loomwright does not poll for the claim to free up. Should the bot instead release with a signal Loomwright watches?
7. **Review comments count as a destructive step** in the contract ("push, merge, review"). The drain's own marker and escalation comments are posted inside driver calls that renew first. Confirm that this is enough, and that no separate assert is needed per comment.
