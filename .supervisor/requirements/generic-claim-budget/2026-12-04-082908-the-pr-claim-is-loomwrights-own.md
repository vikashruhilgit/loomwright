# The PR claim is Loomwright's own: core code, owner-set scope and trusted bots, and an on-park hook

## Status: done
- **PR:** https://github.com/vikashruhilgit/loomwright/pull/1275

**As the** owner running Loomwright on its own, under Loomwright Studio, or beside other agents,
**I want** the PR claim to be a Loomwright feature with settings I control, not a copy of one tool's protocol,
**so that** any agent I run can take the claim, a repo with no other agent skips it, and Loomwright names no vendor.

## Why
- **Observed, 2026-12-04:** a Loomwright Studio run (`vikashruhilgit/studio-sandbox` PR #59, run `2026-12-03-230008-studio-tickets`) parked `claim_unreadable` at the take before its drain. The `progress` line reads: "claim comment 7398449131 … did not read back as a counting marker (is the gh account an owner, member or collaborator of the repo?)". Studio writes as its GitHub App (`loomwright-studio-b92b3c[bot]`), whose `author_association` is always `CONTRIBUTOR`. Every bot comment on that repo reads `CONTRIBUTOR`, and an App can never be made a collaborator, so no Studio run can ever hold the claim.
- **Why the claim is not generic today:** `scripts/adapters/pr-claim.sh` is a neutral entry point, but its one line `exec`s `adapters/orca/pr-claim.sh`. The rules live in another repo's `docs/CLAIM.md` v1. The author rule is fixed at OWNER, MEMBER or COLLABORATOR. Scope defaults to every repo the owner holds (`LOOMWRIGHT_CLAIM_OWNERS`, default `vikashruhilgit`). `release --parked` hands the PR to one tool's merge bot by running a script found in that tool's checkout (`LOOMWRIGHT_ORCA_CHECKOUT`, `LOOMWRIGHT_ORCA_MERGE_BOT`, `LOOMWRIGHT_ORCA_DEV_BOT`, `LOOMWRIGHT_ORCA_PARK_HANDOFF`, the `# loomwright-claim-guard` settings read). The claim itself needs only GitHub.

## Acceptance Criteria

**Part A — the claim lives in core, and Loomwright owns its spec**
- [ ] The claim helper is core code at `loomwright/scripts/pr-claim.sh`. Its subcommands (`scope`, `holder`, `session-check`, `take`, `renew`, `renew-if-due`, `assert`, `release`), outputs and exit codes (0, 10, 11, 12, 13) are unchanged. `scripts/adapters/pr-claim.sh` either stays as a one-line `exec` of it, for callers that name the old path, or is removed in the same change with every caller moved over (one of the two, stated in the PR).
- [ ] The marker format is unchanged: `<!-- loomwright-claim v1 holder=<id> kind=<kind> lease_until=<YYYY-MM-DDTHH:MM:SSZ> -->`, kinds `loomwright` and `orca-bot`. A marker written by an older Loomwright, or by another tool that follows v1, reads the same as before (the existing contract fixtures still pass).
- [ ] Loomwright holds the claim's spec in its own docs: format, who counts, liveness, holder, operations, the settings below and the park. The helper's header and `docs/result-schemas/automate-run.md` "The PR claim" point at it. No Loomwright file calls another repo's document the authority.

**Part B — scope is opt-in, set by the owner**
- [ ] With `LOOMWRIGHT_CLAIM_OWNERS` unset or empty, every subcommand prints `skipped reason=out_of_scope`, makes no GitHub call (empty stub-gh log) and exits 0. The default `vikashruhilgit` is removed.
- [ ] With `LOOMWRIGHT_CLAIM_OWNERS=a,b` set, a repo owned by `a` or `b` is in scope and behaves as today. Test legs: unset, empty, a match, no match.

**Part C — the owner can trust exact bot logins**
- [ ] `LOOMWRIGHT_CLAIM_TRUSTED_BOTS` takes a comma-separated list of exact GitHub logins, each ending in `[bot]`. A marker counts when its author's `author_association` is OWNER, MEMBER or COLLABORATOR, or when its `user.login` equals one listed login exactly (case-sensitive) and its `user.type` is `Bot`.
- [ ] Unset or empty: only OWNER, MEMBER and COLLABORATOR count, as today.
- [ ] A listed login whose comment has `user.type` `User` never counts. Neither does a login that only contains a listed one (prefix or suffix). An entry not ending in `[bot]` is ignored, with one stderr line `pr-claim: trusted_bot_invalid value=<v>`.
- [ ] Test legs: a `CONTRIBUTOR` bot marker counts when listed and not when unlisted; the same marker from a `User`-typed account does not count; a lookalike login does not count; a `take` by a listed bot reads back as the holder and prints `taken …`, exit 0.

**Part D — the park handover is a hook, off by default**
- [ ] `release --parked` with no hook set: plain `release` (every marker of this holder deleted), then add `loomwright:parked`, then exit 0 with `released parked=added|failed handover=skipped reason=no_hook`. No `node` call, no other tool's CLI, no settings-file read.
- [ ] `LOOMWRIGHT_CLAIM_ON_PARK` names an executable. When set, the park runs it once under the existing watchdog, with `repo`, `pr`, `holder`, `head` (one live `gh pr view … headRefOid` read, 40 hex characters) and `reason` (collapsed to one line, at most 200 characters) passed as `KEY=VALUE` env words, and nothing on stdin or in argv. Only a stdout whose top-level `ok` is boolean `true`, with exit 0, means the hook took the PR over: then the label is added and Loomwright deletes none of the hook's markers. Anything else (non-zero exit, `ok` not `true`, unparseable or empty output, a timeout, a head that is not 40 hex) falls back to release then label, with `handover=refused|skipped reason=<why>`. Every path exits 0.
- [ ] No file in `loomwright/` reads `LOOMWRIGHT_ORCA_CHECKOUT`, `LOOMWRIGHT_ORCA_MERGE_BOT`, `LOOMWRIGHT_ORCA_DEV_BOT`, `LOOMWRIGHT_ORCA_PARK_HANDOFF`, `ORCA_CLI_COMMAND` or the `# loomwright-claim-guard` settings entry, and none runs `claim-step.js` or `orchestration send`. A grep test fails on any hit outside the changelog and docs history.
- [ ] Test legs: no hook; hook `ok: true`; hook `{"ok":false}` exit 1; hook `{"ok":"true"}`; hook with no output; hook past the watchdog (no child left behind, checked by a marker file); head read fails. Each asserts the label and marker order from a shared stub log.

**Part E — callers and gates**
- [ ] The callers (the `/review-pr` drains via `review-heal-next-step.sh` and `dispatch-pr-review.sh`, `automate-next-step.sh`, `automate-lanes.d/launch.sh`, `skills/review-heal/SKILL.md`, `skills/automate-loop/per-item-loop.md`) reach the claim at its core path and pass the new settings by inheritance only, never as a command prefix inside a prompt (the existing prompt-lint stays green).
- [ ] `docs/vendor-coupling-manifest.json` and `check-vendor-coupling.sh` pass with the claim counted as core. Every allowance lowered because a vendor token left a file carries its reason.

## Non-goals
- Changing the marker format, the lease rules, the holder rule or exit codes.
- The usage budget (its own story, `2026-12-04-082908-the-usage-budget-answers-from-an-owner-set-command.md`).
- Writing the hook another tool uses for the park. That tool supplies it from its own repo.
- A setting read from a repo file. The settings stay env, as `LOOMWRIGHT_CLAIM_HOLDER` is today.

## Owner decisions
- 2026-12-04: "Lw is not orca specific plugin". Make the PR claim generic, usable everywhere, not one tool's feature.
- 2026-12-04: "Yes, write them" to the plan: Loomwright owns the spec; the claim moves to core; scope is opt-in; trusted bot logins; an on-park hook, off by default; another tool's integration lives in that tool's repo.
- 2026-12-04: trust a listed bot rather than turning the claim off for Studio.

## Priority: MVP
**Rationale:** every Loomwright Studio run parks at this take, so phase 8's walk cannot pass the drain until a bot can hold the claim.

## Assumptions
- Defect evidence: observed — studio-sandbox PR #59, run `2026-12-03-230008-studio-tickets` `## Progress` line at 2026-12-04T01:59:12Z, plus every bot comment on that repo reading `author_association: CONTRIBUTOR`.
- GitHub's `[bot]` login suffix is reserved for Apps, so an exact login plus `user.type == "Bot"` cannot be taken by a person.
- A repo that relied on the default `vikashruhilgit` scope must set `LOOMWRIGHT_CLAIM_OWNERS`, and a park that relied on the built-in handover must set `LOOMWRIGHT_CLAIM_ON_PARK`. Both are breaking changes, so this ships as a major version.

## Risks
- Until the other tool's park hook exists, a park on a repo that used the built-in handover only labels the PR. The PR is never left with two holders.

## Validation (must pass before merge)
1. **Static — the claim suite:** the moved `test-pr-claim.sh`, with every leg in Parts B–D, passes; `test-adapter-core-cleanliness.sh` and `check-vendor-coupling.sh` pass; `bash scripts/ci-local.sh --affected` is green.
2. **Running system — a bot holds the claim:** a Loomwright Studio run with `LOOMWRIGHT_CLAIM_OWNERS=vikashruhilgit` and `LOOMWRIGHT_CLAIM_TRUSTED_BOTS=loomwright-studio-b92b3c[bot]` takes the claim on a studio-sandbox PR (`taken …`), and its drain starts.

## Depends on
none

## Touches
loomwright/scripts/pr-claim.sh
loomwright/scripts/adapters/pr-claim.sh
loomwright/scripts/adapters/orca/pr-claim.sh
loomwright/scripts/adapters/orca/test-pr-claim.sh
loomwright/scripts/adapters/orca/fixtures
loomwright/scripts/adapters/orca/orca-lib.sh
loomwright/scripts/adapters/orca/test-adapter-core-cleanliness.sh
loomwright/scripts/review-heal-next-step.sh
loomwright/scripts/dispatch-pr-review.sh
loomwright/scripts/automate-next-step.sh
loomwright/scripts/automate-lanes.d/launch.sh
loomwright/scripts/test-automate-next-step.d/16-pr-claim.sh
loomwright/scripts/test-review-heal-next-step.sh
loomwright/skills/review-heal/SKILL.md
loomwright/skills/automate-loop/per-item-loop.md
loomwright/docs/ARCHITECTURE_CONTRACTS.md
loomwright/docs/result-schemas/automate-run.md
loomwright/docs/vendor-coupling-manifest.json

<!-- loomwright:requirement-closeout -->
## Status: done
- **Completed:** 2026-12-22T11:24:59Z
- **Brief:** .supervisor/jobs/done/2026-12-22-pr-claim-generic-core.md
- **PR:** https://github.com/vikashruhilgit/loomwright/pull/1275
