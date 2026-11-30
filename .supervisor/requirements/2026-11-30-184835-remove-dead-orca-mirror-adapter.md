# Remove the dead orca-mirror.sh adapter and keep its core-cleanliness guard

## Status: done
- **PR:** https://github.com/vikashruhilgit/loomwright/pull/1063

Source: GitHub issue #1001 (vikashruhilgit/loomwright).

## Problem
`loomwright/scripts/adapters/orca/orca-mirror.sh` has no caller. On main at b0c78a1 (release 18.2.0) the only other
mentions are comments (`adapters/providers/lens-run.sh`, `adapters/providers/test-lens-run.sh`,
`adapters/pr-claim.sh`) and the Orca-adapter paragraph of `loomwright/docs/ARCHITECTURE_CONTRACTS.md`. It also calls
`orca --workspace-status <state>`, which is not an Orca CLI form: on Orca 1.4.277 that command prints the
top-level usage and exits 0, so even a caller would set nothing. The current form is
`orca worktree set --worktree <sel> --workspace-status <id>`.

## Goal
The dead adapter and its suite are gone, and the one guard inside that suite that protects the rest of the
plugin (leg L: no non-doc file under `loomwright/` outside `adapters/` names orca) still runs in CI.

**As a** Loomwright maintainer, **I want** the unused Orca mirror removed without losing the core-cleanliness
check, **so that** nobody wires a broken CLI form back in and the core stays vendor-free.

## Acceptance criteria
1. Given main, when this lands, then `loomwright/scripts/adapters/orca/orca-mirror.sh` and
   `loomwright/scripts/adapters/orca/test-orca-mirror.sh` no longer exist, and
   `git grep -n "orca-mirror" -- loomwright scripts` prints nothing outside `CHANGELOG.md`.
2. Given the removed suite's leg L and L2 (the `core_orca_hits` enumeration over
   `git ls-files --cached --others --exclude-standard -- loomwright`, and its fixture-repo proof that an
   ignored hit is NOT reported while a tracked or untracked hit IS), when CI runs, then the same checks run
   from a surviving suite under `loomwright/scripts/adapters/orca/` (a new `test-adapter-core-cleanliness.sh`,
   or moved into `test-pr-claim.sh`) that `run-self-tests.sh`'s `adapters/*/test-*.sh` glob picks up — with
   the same assertions and a mutation control: planting a non-doc file naming orca outside `adapters/` turns
   it red.
3. Given `ARCHITECTURE_CONTRACTS.md` §"Portability" (the "First example: the Orca adapter" paragraph and the
   probe-once paragraph that uses `orca-mirror.sh` as its example), when this lands, then the paragraph records
   the removal (dead adapter, invalid CLI form, the Orca panel polls the status JSON instead — owner decision
   below), the directory's surviving content (`pr-claim.sh`) stays described, and the core-cleanliness
   paragraph names the new home of the guard.
4. Given the comments in `adapters/pr-claim.sh`, `adapters/providers/lens-run.sh` and
   `adapters/providers/test-lens-run.sh` that cite `orca-mirror.sh` / `test-orca-mirror.sh`, when this lands,
   then each cites the surviving suite or the convention by name, never a deleted file.
5. Given `scripts/check-doc-currency.sh`, `scripts/test-citation-drift.sh` and the vendor-coupling gate, when
   run, then all pass (no dangling citation to the removed files).

## Non-goals
- Wiring Loomwright to `orca worktree set --workspace-status` (owner chose removal, below).
- Any change to `pr-claim.sh` behaviour.

## Owner decisions
- 2026-11-30, orca-plugin-dev (owner of the loomwright-orca status panel): "(b), remove orca-mirror.sh and
  test-orca-mirror.sh. The Runs panel polls and will read the #1002 JSON; a second state channel could disagree
  with it, and the plugin can't subscribe to workspace-status anyway. Note the removal in the adapters section
  of ARCHITECTURE_CONTRACTS.md (the Orca adapter example)."
- Keeping leg L/L2 alive in another suite is this requirement's own call: the vendor-coupling manifest counts
  no `orca` token, so deleting the suite outright would drop the only guard that keeps the core free of the
  Orca name.

## Priority: MVP

### Assumptions
- Defect evidence: observed — `git grep -n orca-mirror origin/main` shows no caller (comments only), and
  `orca --workspace-status in-progress` on Orca 1.4.277 prints the top-level usage and exits 0.

### Dependencies
- none

### Risks
- Losing leg L silently if the move is skipped; AC 2's mutation control catches it.

## Validation (must pass before merge)
1. **Static — the guard moved:** the surviving suite passes, and its mutation control (a planted non-doc
   orca-naming file outside `adapters/`) fails it.
2. **Static — repo gates:** `bash scripts/ci-local.sh --affected` passes, including `check-doc-currency.sh`,
   `test-citation-drift.sh` and `check-vendor-coupling.sh`.

## Depends on
none

## Touches
loomwright/scripts/adapters/orca/orca-mirror.sh
loomwright/scripts/adapters/orca/test-orca-mirror.sh
loomwright/scripts/adapters/orca/test-adapter-core-cleanliness.sh
loomwright/scripts/adapters/orca/test-pr-claim.sh
loomwright/scripts/adapters/pr-claim.sh
loomwright/scripts/adapters/providers/lens-run.sh
loomwright/scripts/adapters/providers/test-lens-run.sh
loomwright/docs/ARCHITECTURE_CONTRACTS.md
changelog.d/remove-dead-orca-mirror.md

<!-- loomwright:requirement-closeout -->
## Status: done
- **Completed:** 2026-11-30T20:05:16Z
- **Brief:** .supervisor/jobs/done/2026-12-01-remove-dead-orca-mirror-adapter.md
- **PR:** https://github.com/vikashruhilgit/loomwright/pull/1063
