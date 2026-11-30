# Supervisor Job: Remove the dead orca-mirror.sh adapter and keep its core-cleanliness guard

## Environment
- **Project:** ~/orca/workspaces/ai-agent-manager/orca-status-json
- **CLAUDE.md:** ✓ Found (fresh)
- **Git:** clean (0 files), branch: vikashruhilgit/orca-status-json
- **GitHub CLI:** ✓ Authenticated
- **Blockers:** 0 | **Warnings:** 1 (prunable orphaned worktree in the shared worktree list; does not affect this run)
- **Source requirement:** .supervisor/requirements/2026-11-30-184835-remove-dead-orca-mirror-adapter.md
- **Base commit:** b0c78a1ab232442f3833c9bfd65766360e90b483

## Feasibility

| # | Check | Verdict | Detail |
|---|-------|---------|--------|
| 1 | Tech Stack Compatibility | GO | Bash scripts + Markdown docs only; the existing stack |
| 2 | Dependency Availability | GO | No new dependency; git + grep already used by the guard being moved |
| 3 | Architecture Fit | GO | Keeps the CLAUDE.md core/adapter rule; the guard stays under `loomwright/scripts/adapters/orca/` |
| 4 | Scope vs Supervisor Capability | GO | 2 deletes, 2 creates, 4 small modifies — one worker |
| 5 | Hard Blockers | GO | `git grep -n orca-mirror` at base shows no caller (comments + one doc paragraph only); the guard passes at base (`test-orca-mirror.sh`: 35 passed, 0 failed, L/L2a/L2b/L2c ok) |

**Overall Verdict:** GO

## Task
**Goal:** Delete `loomwright/scripts/adapters/orca/orca-mirror.sh` and `test-orca-mirror.sh`, moving the suite's core-cleanliness guard (leg L + L2) into a new surviving suite `loomwright/scripts/adapters/orca/test-adapter-core-cleanliness.sh` with a mutation control, and repoint every comment and doc reference at the survivor.

**Problem Statement:**
A Loomwright maintainer needs the unused Orca mirror gone without losing the core-cleanliness check, because the mirror calls `orca --workspace-status <state>` — not an Orca CLI form (on Orca 1.4.277 it prints the top-level usage and exits 0) — and nothing calls it.
Currently the only guard keeping every non-doc file under `loomwright/` outside `adapters/` free of the Orca name lives inside the dead adapter's own suite (`test-orca-mirror.sh` leg L/L2), and the vendor-coupling manifest counts no `orca` token. Deleting the suite outright would silently drop that guard.
Success looks like: the two files are gone, the guard runs from a new suite under the same directory (picked up by the `adapters/*/test-*.sh` glob in `run-self-tests.sh`, `ci-local.sh` and CI's shards), and the guard provably goes red on a planted offender.

## Acceptance Criteria
- [ ] AC1 — Given main, when this lands, then `loomwright/scripts/adapters/orca/orca-mirror.sh` and `loomwright/scripts/adapters/orca/test-orca-mirror.sh` no longer exist, and `git grep -n "orca-mirror" -- loomwright scripts` prints nothing outside `CHANGELOG.md`.
- [ ] AC2 — Given the removed suite's leg L and L2 (the `core_orca_hits` enumeration over `git ls-files --cached --others --exclude-standard -- loomwright`, and its fixture-repo proof that an ignored hit is NOT reported while a tracked or untracked hit IS), when CI runs, then the same checks run from the new `loomwright/scripts/adapters/orca/test-adapter-core-cleanliness.sh` (matched by `run-self-tests.sh`'s `loomwright/scripts/adapters/*/test-*.sh` glob) with the same assertions (L, L2a, L2b, L2c — `core_orca_hits` copied verbatim, including the `orca-derived|orca-03` known-citation exclusion, the `*/loomwright/docs/*` carve-out and the non-git-top-level `grep -rl` fallback) AND a mutation-control leg L3: on a fixture repo, planting a non-doc file naming orca outside `adapters/` (e.g. `loomwright/scripts/planted.sh` containing `orca worktree set`) makes the leg-L verdict FAIL — asserted by the suite, so the guard is proven able to turn red.
- [ ] AC3 — Given `loomwright/docs/ARCHITECTURE_CONTRACTS.md` §"Portability" (the "First example: the Orca adapter" paragraph and the probe-once paragraph that uses `orca-mirror.sh` as its example), when this lands, then the paragraph records the removal (dead adapter, invalid CLI form `orca --workspace-status`, the Orca Runs panel polls the status JSON instead — owner decision 2026-11-30), the directory's surviving content (`pr-claim.sh` + `test-pr-claim.sh`) stays described, the probe-once contract is kept as a stated convention with no example that names a deleted file, the "every adapter's own test suite is expected to assert (see the Orca example below)" sentence and the "Known false-positive in the literal core-cleanliness grep" paragraph name `test-adapter-core-cleanliness.sh` as the guard's home, and the "Second example: the provider-lens adapter" paragraph no longer says the Orca adapter mirrors the lifecycle. The removal record (and the new suite's header, which says where the guard came from) describes the removed files in words — e.g. "the former Orca status-mirror adapter and its suite" — never spelling `orca-mirror`, so AC1's `git grep` stays empty; the removed file names appear only in the `changelog.d/` fragment (outside AC1's `loomwright scripts` scope).
- [ ] AC4 — Given the comments in `loomwright/scripts/adapters/pr-claim.sh` (`test-orca-mirror.sh leg L`), `loomwright/scripts/adapters/providers/lens-run.sh` (`mirrors orca-mirror.sh`) and `loomwright/scripts/adapters/providers/test-lens-run.sh` (`test-orca-mirror.sh` twice: the stub-on-PATH convention and `run_mirror`), when this lands, then each cites the surviving suite or the convention by name (e.g. `test-adapter-core-cleanliness.sh` leg L; the stub-on-PATH convention of `test-pr-claim.sh`'s stub gh / `test-webhook.sh`'s curl stub), never a deleted file.
- [ ] AC5 — Given `scripts/check-doc-currency.sh`, `loomwright/scripts/test-citation-drift.sh`, `scripts/check-vendor-coupling.sh` and `scripts/check-test-hermetic.sh`, when run, then all pass (no dangling citation to the removed files; the new suite's first executable line is the self-resolving `hermetic-test-env.sh` source line), and `bash scripts/ci-local.sh --affected` passes.
- [ ] AC6 — Given the release rule, when this lands, then `changelog.d/remove-dead-orca-mirror.md` exists in the fragment format (`changelog.d/README.md`), no version file is hand-edited, and `bash scripts/check-version-bump.sh` passes.

## Executable Acceptance
- corpus-task: doc-currency-green
- corpus-task: version-consistent

## House Rules
> Advisory house rules — subordinate to CLAUDE.md (on conflict, CLAUDE.md wins)
- A count or version claim lives in exactly ONE authoritative machine-readable place (plugin.json, hooks.json, or the agents/commands/skills directories themselves). Every other surface either derives it at read time or omits the number entirely — prose says 'see hooks.json', never restating a literal count (a literal here would itself become a live claim needing maintenance, which is the trap this rule names). A sync-checking CI gate is the LAST resort, kept only where a consumer genuinely needs a second static copy.
  - id: process-a-count-or-version-claim-lives-in-exactly-one-authoritative-machine-readable-place-plugin-json-hooks-json-or-the-agents-commands-skills-directories-themselves-every-other-surface-either-derives-it-at-read-time-or-omits-the-number-entirely-prose-says-see-hooks-json-never-restating-a-literal-count-a-literal-here-would-itself-become-a-live-claim-needing-maintenance-which-is-the-trap-this-rule-names-a-sync-checking-ci-gate-is-the-last-resort-kept-only-where-a-consumer-genuinely-needs-a-second-static-copy
  - enforcement: advisory
  - category: process
  - check (data only, NOT executed by this reader): (none)
- When one surface restates a list, table or enumeration owned by another, the restating copy is updated in the SAME change as its authority, or it is replaced by a pointer to that authority — a second copy that drifts silently is the defect, not the drift.
  - id: process-when-one-surface-restates-a-list-table-or-enumeration-owned-by-another-the-restating-copy-is-updated-in-the-same-change-as-its-authority-or-it-is-replaced-by-a-pointer-to-that-authority-a-second-copy-that-drifts-silently-is-the-defect-not-the-drift
  - enforcement: advisory
  - category: process
  - check (data only, NOT executed by this reader): (none)

## File Impact Map

| Group | Files to Modify (lines at base) | Files to Create | Files to Delete | Confidence |
|-------|---------------------------------|-----------------|-----------------|------------|
| orca-adapter | `loomwright/scripts/adapters/pr-claim.sh` (7) | `loomwright/scripts/adapters/orca/test-adapter-core-cleanliness.sh` | `loomwright/scripts/adapters/orca/orca-mirror.sh` (307), `loomwright/scripts/adapters/orca/test-orca-mirror.sh` (369) | HIGH |
| provider-lens comments | `loomwright/scripts/adapters/providers/lens-run.sh` (577 — one comment clause only, no new responsibility), `loomwright/scripts/adapters/providers/test-lens-run.sh` (797 — two comment lines only, no new responsibility) | — | — | HIGH |
| docs | `loomwright/docs/ARCHITECTURE_CONTRACTS.md` (1050 — §"Portability" paragraphs rewritten in place; the single authority for the adapter contract) | `changelog.d/remove-dead-orca-mirror.md` | — | HIGH |

**Module layout:** the one new responsibility (hosting the moved guard) gets its own CREATE module, `test-adapter-core-cleanliness.sh`, instead of appending to `test-pr-claim.sh` (1095 lines, past the 500-line threshold, and a separate concern — the claim helper). No helper is copied: `core_orca_hits` moves (its only definition is deleted with `test-orca-mirror.sh`), so no third copy exists. The new suite carries its own small `ok`/`no`/`assert_eq` helpers in the same idiom `test-orca-mirror.sh` uses (every adapter suite defines its own; there is no shared adapter test lib).

> **Validator-owned surfaces:** `scripts/check-doc-currency.sh` scans `loomwright/docs/ARCHITECTURE_CONTRACTS.md` (in the map); `scripts/check-test-hermetic.sh` covers `loomwright/scripts/adapters/*/test-*.sh` (the new suite must comply); `loomwright/scripts/test-citation-drift.sh` scans committed prose for `file:N` citations — write anchors descriptively, never a bare `file.sh:<N>`.

**Not changed (deliberately):** `loomwright/scripts/adapters/orca/test-pr-claim.sh` (listed in Touches as an alternative home; not used), `loomwright/scripts/adapters/orca/pr-claim.sh` and `fixtures/` (pr-claim behaviour is a non-goal), `CHANGELOG.md` history entries (frozen), `.supervisor/memory/LESSONS.md` (gitignored, outside Touches — see Risk Assessment).

## Touched-file invariants

> Grounded at base `b0c78a1ab232442f3833c9bfd65766360e90b483`. Every worker re-checks the entries for the files in its lanes before hand-back.

- **`loomwright/scripts/adapters/pr-claim.sh`** — keep: the exec line verbatim, `exec bash "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/orca/pr-claim.sh" "$@"` (callers reach the claim only through this path; `test-automate-next-step.d/16-pr-claim.sh`, `test-dispatch-pr-review.sh`, `test-review-heal-next-step.sh` and `test-automate-lanes.d/06-phase-sessions.sh` exercise it); change only the header comment clause `(test-orca-mirror.sh leg L)`; the header must still state that `no file outside adapters/ names a vendor`.
- **`loomwright/scripts/adapters/providers/lens-run.sh`** — keep: the DEGRADATION header's outcome list and the `provider_unavailable` ordering text `Checked BEFORE any other work (cheapest` … `gate first` — change only the trailing `mirrors orca-mirror.sh` clause; no code line changes (the `# ---- cheapest gate first: allowlist NAME, then the provider-table file, then the CLI` block is untouched).
- **`loomwright/scripts/adapters/providers/test-lens-run.sh`** — keep: its first executable line `. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/../../hermetic-test-env.sh"` and `set -uo pipefail`; change only the two comment mentions (`repo's stub-on-PATH testing convention (test-orca-mirror.sh)` and `the same way test-orca-mirror.sh's` / `run_mirror honors them`); no assertion changes.
- **`loomwright/scripts/adapters/orca/test-adapter-core-cleanliness.sh`** (new, but it inherits the moved guard's invariants) — mirror exactly from `test-orca-mirror.sh`: the enumeration `ls-files -z --cached --others --exclude-standard -- loomwright`, the adapters skip `case "/$f/" in */adapters/*) continue ;; esac`, the symlink/regular-file test `[ -f "$root/$f" ] && [ ! -L "$root/$f" ]`, the doc carve-out `*/loomwright/docs/*) continue ;;`, the known-citation count `grep -oE 'orca-derived|orca-03'`, the fallback `grep -rl orca "$root/loomwright" --exclude-dir=adapters`, and the work-tree-top-level test comparing `pwd -P`; REPO_ROOT resolves as `"$(cd "$HERE/../../../.." && pwd)"`; first executable line is the hermetic source `. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/../../hermetic-test-env.sh"` (pinned by `scripts/check-test-hermetic.sh`); ends with `RESULT: $pass passed, $fail failed` and exit 0 iff `fail` is 0 (the `run-self-tests.sh` convention). bash 3.2 safe (no `mapfile`, no GNU-only flags).

## Pin mutations

| Pin | Mutation (one line, applied to the code the pin protects) |
|-----|-------------------------------------------------------------|
| `test-adapter-core-cleanliness.sh` — L2a (ignored hit not reported) | flip `--cached --others --exclude-standard` → `--cached --others` in `loomwright/scripts/adapters/orca/test-adapter-core-cleanliness.sh` |
| `test-adapter-core-cleanliness.sh` — L2c (untracked-unignored hit reported) | flip `--cached --others --exclude-standard` → `--cached --exclude-standard` in `loomwright/scripts/adapters/orca/test-adapter-core-cleanliness.sh` |
| `test-adapter-core-cleanliness.sh` — L + L2a (adapters/ hit not reported; on the real repo leg L sees the adapters' own orca hits) | flip `*/adapters/*) continue` → `*/no-such-dir/*) continue` in `loomwright/scripts/adapters/orca/test-adapter-core-cleanliness.sh` |
| `test-adapter-core-cleanliness.sh` — L2b + L3 (a tracked or planted non-doc offender IS reported; L3 = the mutation control) | flip `-gt "$known"` → `-gt 999999` in `loomwright/scripts/adapters/orca/test-adapter-core-cleanliness.sh` |

**Mutation-applicability rule:** `run-pin-mutations.sh` replaces the ONE occurrence of each `<A>` literal, so in the new suite each of `--cached --others --exclude-standard`, `*/adapters/*) continue` and `-gt "$known"` must appear exactly once, in code — comments describe the enumeration in other words (e.g. "tracked plus untracked-unignored"). Verify with `grep -cF` = 1 for each before hand-back.

## Subtask Structure

| # | Title | Acceptance Criteria Subset | Est. Files (modify/create) | Skills | Status |
|---|-------|---------------------------|---------------------------|--------|--------|
| 1 | Move the core-cleanliness guard, delete the dead adapter, repoint references | all | 4 modify, 2 create, 2 delete | `skills/quality-checklist/SKILL.md` | LAUNCHABLE |

### Subtask Contracts

```yaml
# Subtask 1
provides:
  - {kind: "file", path: "loomwright/scripts/adapters/orca/test-adapter-core-cleanliness.sh"}
  - {kind: "symbol", path: "loomwright/scripts/adapters/orca/test-adapter-core-cleanliness.sh", name: "core_orca_hits"}
  - {kind: "symbol", path: "loomwright/docs/ARCHITECTURE_CONTRACTS.md", name: "test-adapter-core-cleanliness.sh"}
  - {kind: "file", path: "changelog.d/remove-dead-orca-mirror.md"}
requires: []
lanes:
  - "loomwright/scripts/adapters/orca/orca-mirror.sh"
  - "loomwright/scripts/adapters/orca/test-orca-mirror.sh"
  - "loomwright/scripts/adapters/orca/test-adapter-core-cleanliness.sh"
  - "loomwright/scripts/adapters/pr-claim.sh"
  - "loomwright/scripts/adapters/providers/lens-run.sh"
  - "loomwright/scripts/adapters/providers/test-lens-run.sh"
  - "loomwright/docs/ARCHITECTURE_CONTRACTS.md"
  - "changelog.d/remove-dead-orca-mirror.md"
external_requires: []
```

## Parallelism Analysis

single-agent (no fan-out)

### Batch Plan
- **Recommended workers:** 1

## Skill References

| Subtask | Skills |
|---------|--------|
| 1 | `skills/quality-checklist/SKILL.md` |

## Risk Assessment

| Risk | Impact | Mitigation |
|------|--------|------------|
| The guard is lost silently (deleted, or moved but never run) | HIGH | AC2's L3 mutation control asserts a planted offender turns the verdict red; the new file sits under `adapters/orca/` so the `adapters/*/test-*.sh` glob in `run-self-tests.sh`, `ci-local.sh` and CI's shard split picks it up with no wiring change — confirm by listing it in `bash scripts/ci-local.sh --affected` output |
| Leg L goes red locally on gitignored `loomwright/sdk-spike/node_modules` (lesson 55534238) | LOW | The moved enumeration keeps `--exclude-standard`; the lesson's environment caveat is from before v15.119.2's fix. Judge a red leg L against a clean base worktree before calling it a regression |
| `.supervisor/memory/LESSONS.md` lesson 55534238 still names `test-orca-mirror.sh` leg L after the delete | LOW | Gitignored and outside Touches; AC1's `git grep` scope (`loomwright scripts`) excludes it. Note it in the PR body as a follow-up for `/dreaming` to re-word |
| A rewritten §"Portability" paragraph drops the probe-once contract or the `orca-derived`/`orca-03` false-positive explanation that the guard still implements | MEDIUM | AC3 keeps both; the guard's exclusion is unchanged, so the doc must still explain it |

## Configuration
- **Workers:** 1
- **Mode:** single-agent
- **Estimated batches:** 1
- **Base Branch:** main

## Handoff
```
/supervisor job: .supervisor/jobs/pending/2026-12-01-remove-dead-orca-mirror-adapter.md
```


## Outcome
- **Status:** completed
- **Completed:** 2026-11-30T19:19:13Z
- **PR:** https://github.com/vikashruhilgit/loomwright/pull/1063
- **Branch:** feature/remove-dead-orca-mirror-adapter
- **Files changed:** 8
- **Heal loop ran:** true
- **Heal decision:** PASS
- **Heal iterations:** 0
- **Red team advisory:** disabled
- **Until-mergeable dispatched:** false
- **Test guard:** armed
- **Summary:** Deleted the dead Orca status-mirror adapter and its suite; moved the core-cleanliness guard (legs L/L2, verbatim) into test-adapter-core-cleanliness.sh with a mutation-control leg L3; repointed the §"Portability" docs and three comments; added a changelog.d fragment. Phase 4.5 review PASS on round 1 (2 LOW findings dismissed: LESSONS.md stale lesson, pre-existing bash 3.2 parse issue). Ground truth 2/2, pin mutations 4/4 held.

## Not verified
- **GitHub CI shard split picking up test-adapter-core-cleanliness.sh** — observed locally only (subtask 1)
- **loomwright-orca Runs panel polling the status JSON (issue #1002)** — owner-decision claim from the source requirement; no Orca runtime to observe (subtask 1)
