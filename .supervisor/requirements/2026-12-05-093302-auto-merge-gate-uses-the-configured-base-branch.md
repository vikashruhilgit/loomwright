# The auto-merge gate uses the configured base branch, not a literal `main`

## Status: done
- **PR:** https://github.com/vikashruhilgit/loomwright/pull/1154

Source: owner request, 2026-12-05 (auto-merge for repos configured for it), found while checking the gate.

**As an** owner whose repos use a base branch other than `main` (`Tray/hub`, `Tray/tray-pos-flutter` use `development`),
**I want** the `--auto-merge` gate to accept a PR whose base is the repo's resolved base branch,
**so that** auto-merge can fire on those repos at all.

### Problem (checked against origin/main, 8dc8bac)

1. `automate-helpers.sh` `gate_eval` condition 2 hard-codes the branch name: `if [ "$live_base" != "main" ]; then echo "PARK: base_not_main"`. On a `development`-based repo every auto-merge parks, whatever else holds.
2. Condition 6 already resolves the base the right way: it calls the sibling `resolve-base-branch.sh --repo <root>` and parks `base_branch_unresolved` / `base_branch_mismatch` when the live `baseRefName` is not the resolved base. So condition 2's literal check is redundant where the base is `main` and wrong everywhere else.

## Acceptance Criteria

**Happy path**
- [ ] Given a repo whose `resolve-base-branch.sh` resolves `development` and a PR into `development`, when `gate-eval` runs with every other condition holding, then condition 2 holds and the gate merges.
- [ ] Given a repo resolving `main` and a PR into `main`, when `gate-eval` runs, then the result is unchanged from today.

**Fail closed**
- [ ] Given a PR whose base is not the resolved base (a PR into a feature branch, or into `main` on a `development` repo), when `gate-eval` runs, then it parks with the existing named reason `base_branch_mismatch` before any merge.
- [ ] Given the base cannot be resolved (resolver absent, invalid config), when `gate-eval` runs, then it parks `base_branch_unresolved`. No fallback to `main`.
- [ ] Condition 2 resolves the base once and condition 6 reuses that value, so the two conditions can never disagree about the base.

**Must not change**
- [ ] The other six conditions, the `ctx_carries_gate_owned_key` refusal and `--match-head-commit` are unchanged.
- [ ] The `PARK: base_not_main` string is removed from code, docs and fixtures in the same change (grep the old value repo-wide).

## Non-goals
- Allowing auto-merge into any branch other than the resolved base (stacked PRs stay owner-merged).
- Lifting the `--parallel` refusal (`auto_merge_with_parallel`).

## Owner decisions
- 2026-12-05 (this session): auto-merge must work on repos configured for it, including `development`-based ones.

## Validation (must pass before merge)
1. **Static:** `bash loomwright/scripts/test-automate-helpers.sh` passes with fixtures: resolved `development` + PR into `development` ⇒ merge path; PR into `main` on a `development` repo ⇒ `base_branch_mismatch`; unresolved ⇒ `base_branch_unresolved`; resolved `main` ⇒ unchanged.
2. **Static — pre-push:** `bash scripts/ci-local.sh --affected` passes.

## Priority: MVP

**Rationale:** without it, merge automation is impossible on half the owner's repos; the fix is small and the safe check already exists.

### Dependencies
- Depends on: 2026-12-05-093301 (both edit `gate_eval` in `automate-helpers.sh`)
- Blocks: 2026-12-05-093304

## Depends on
2026-12-05-093301-ready-means-every-check-at-the-head-is-green.md

## Touches
loomwright/scripts/automate-helpers.sh
loomwright/scripts/test-automate-helpers.sh
loomwright/skills/automate-loop/modes-and-merge-gate.md
changelog.d/auto-merge-configured-base.md

<!-- loomwright:requirement-closeout -->
## Status: done
- **Completed:** 2026-12-11T18:59:32Z
- **Brief:** .supervisor/jobs/done/2026-12-10-auto-merge-gate-configured-base.md
- **PR:** https://github.com/vikashruhilgit/loomwright/pull/1154
