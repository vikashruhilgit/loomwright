# Supervisor Job: Every split test part is guarded against running on its own, and CI keeps it that way

## Environment
- **Project:** ~/orca/workspaces/ai-agent-manager/dolphin
- **CLAUDE.md:** ✓ Found (fresh)
- **Git:** clean (0 files), branch: automate/split-test-guard-b
- **GitHub CLI:** ✓ Authenticated
- **Blockers:** 0 | **Warnings:** 1 (orphaned/prunable worktrees in the shared repo, unrelated to this item)
- **Source requirement:** .supervisor/requirements/2026-11-28-092430-every-split-test-part-is-guarded-and-ci-keeps-it-that-way.md
- **Base commit:** f816e00cb20d84ffef48faf30ad484dc9530f41b

## Feasibility

| # | Check | Verdict | Detail |
|---|-------|---------|--------|
| 1 | Tech Stack Compatibility | GO | bash test scripts only, the repo's own stack |
| 2 | Dependency Availability | GO | no new dependency; git, awk, bash 3.2 already used by every suite |
| 3 | Architecture Fit | GO | the two guard forms and the cd-group scan already exist (Parts A #1004 and A2 #1007, both merged on the base) |
| 4 | Scope vs Supervisor Capability | GO | one worker: 17 one-line guard inserts, 2 cd-group edits, 1 new test, 1 changelog fragment |
| 5 | Hard Blockers | GO | Parts A and A2 (the stated dependencies) are merged: `f816e00` (#1007) and `1887fca` (#1004) are on `origin/main` = HEAD |

**Overall Verdict:** GO

## Task
**Goal:** Every tracked `loomwright/scripts/test-*.d/*.sh` part refuses to run standalone or re-execs its parent runner as its first command, and a new CI-run static test (`loomwright/scripts/test-split-part-guards.sh`) fails naming any part that does not.

**Problem Statement:**
The owner needs every split test part guarded, and CI to fail when one is not, because a part run with `bash <part>` runs with none of its parent runner's setup and can act on the real checkout (issue #994 deleted a live run file on 2026-11-28).
Currently, 11 parts in `test-automate-next-step.d/` (01–11) and all 6 in `test-setup-memory.d/` have no guard in their first 15 lines (grep at base `f816e00`), and the guard is a convention no check enforces. A grep of the same base found two fixture cd groups in `test-setup-memory.d/05-branch-mode-consent.sh` (`vb_snap`, `tree_sig`) that run on after a failed `cd`, and none in `test-automate-next-step.d/`.
Success looks like this: all 61 tracked parts are guarded, both suites report the same results as before, and the new test fails on an unguarded part, naming it.

**Design (grounded at base, no new mechanism):**
- **Guard forms.** This brief accepts the two forms that already exist in the repo, and no other:
  - *Re-exec form*, as in `test-automate-helpers.d/*` and `test-automate-next-step.d/12–15`.
  - *Refuse form*, as in `test-automate-lanes.d/*`, `test-automate-trail.d/*` and `test-meta-sync.d/*`.
- **next-step parts 01–11** take the re-exec form, because their runner already supports `--part` (`if [ "${1:-}" = --part ]; then` in `test-automate-next-step.sh`). Each guard is one line, so a pin mutation can delete it: `if [ "${BASH_SOURCE[0]}" = "$0" ]; then exec "${BASH:-bash}" "$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)/test-automate-next-step.sh" --part <stem>; fi`. The runner itself is not modified.
- **setup-memory parts 01–06** take the refuse form. Their runner has no `--part` and sources all six parts unconditionally, in order. The guard is `declare -F tsm_part >/dev/null && [ -n "${FIXTURE_ROOT:-}" ] && [ -d "$FIXTURE_ROOT" ] || { echo "${BASH_SOURCE[0]##*/}: run via test-setup-memory.sh, never standalone (its fixtures need the suite's \$FIXTURE_ROOT)" >&2; exit 2; }`. The runner is not modified. A pin that needs a setup-memory leg names `test-setup-memory.sh`, never a part: a refuse-form part run alone exits 2, which `run-pin-mutations.sh` reads as `unverified (pin_red_unmutated)`. That fails safe.
- **The two cd groups in setup-memory 05** become `(cd "${1:?}" || exit 1; …)`. `${1:?}` stops the subshell on an empty operand. That matters because macOS `/bin/bash` 3.2 runs `( cd "" || exit 1; x )` on into `x`, verified on this Mac: `RAN-empty-builtin`. `|| exit 1` stops it on a missing directory. This adds no fourth copy of the runners' empty-operand `cd()` function (it is already copied in the trail, meta-sync and helpers runners), and it touches no runner.
- **New test `loomwright/scripts/test-split-part-guards.sh`**, marked `# run-self-tests: early`. It is picked up by CI's `loomwright/scripts/test-*.sh` suite glob and by `ci-local.sh`'s early set, so `.github/workflows/ci.yml` needs no edit. It reads the part list from `git ls-files -- 'loomwright/scripts/test-*.d/*.sh'`, never a hand list or a filesystem glob, and fails closed when the list is empty. It reads the parent runner from the directory name (`test-X.d/` → `test-X.sh`). It reads the cd-group scan program from `test-automate-trail.sh` with the `sg_scan_of` idiom `test-meta-sync.sh` already uses, never a third copy, and fails closed when the extraction is empty. That idiom keeps the surrounding single quotes: `test-meta-sync.sh` only compares the text, it never runs it. So the new test strips the one leading and one trailing `'` before it passes the program to `awk`. It then proves the stripped program on the planted control lines of `test-automate-trail.sh`. Those are its `printf '%s\n' '( cd "$P" && git checkout -q -- README; rm -f stray.txt )'` … `> "$SGC"` span, read with `test-automate-helpers.d/20-standalone-guard.sh`'s `sg_span` idiom and written to a scratch file. The output must be exactly `control:1 control:2 control:3 control:4 control:8 control:12 control:14`, the list both of those files already assert. Only then does it trust the program on the parts. On a mismatch it fails closed.
- **Re-exec argument shape is per runner, derived, never listed.** A runner containing `"${1:-}" = --part` must be called with `--part <stem>`. Every other runner takes a bare `<stem>`, as `test-automate-helpers.sh` does. The static check and the stub replay both require the shape the part's own runner takes.

## Acceptance Criteria
- [ ] Given any tracked part under `loomwright/scripts/test-automate-next-step.d/` or `loomwright/scripts/test-setup-memory.d/`, when it is run directly with `bash <part>`, then before it runs any command it either re-execs its parent runner for that one part (`--part <stem>`, next-step) or exits non-zero with exactly one stderr line naming the parent runner (`run via test-setup-memory.sh`, setup-memory). The guard is the part's first non-blank, non-comment line within its first 15 lines.
- [ ] Given `test-automate-next-step.sh` and `test-setup-memory.sh`, when they run their parts as today (no arguments, and next-step's `--group`/`--all`), then every part still runs, and each suite's final pass/fail line equals the one recorded on base `f816e00` before any edit. The worker records both pairs of lines in its WORKER_RESULT.
- [ ] Given any tracked `loomwright/scripts/test-*.d/*.sh` part whose first command (non-blank, non-comment, within its first 15 lines) is not one of the accepted guards, when `bash loomwright/scripts/test-split-part-guards.sh` runs (CI's suite job and `ci-local.sh`'s early set run it), then it fails with a line naming that part's repo path. The accepted guards are:
  - the one-line or three-line re-exec form, exec'ing `bash` or `"${BASH:-bash}"` on `"$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)/<runner>.sh"`. The argument is `--part <stem>` when that runner contains `"${1:-}" = --part`, and a bare `<stem>` otherwise;
  - the refuse form `declare -F <fn> >/dev/null && [ -n "${<V>:-}" ] && [ -d "$<V>" ] || { echo "${BASH_SOURCE[0]##*/}: run via <runner>.sh, never standalone (…)" >&2; exit 2; }`.

  `<runner>` must be the part's own directory's runner and `<stem>` the part's own basename. For the refuse form, `<fn>()` must be defined in that runner. The test carries a control leg: in a scratch tree it plants (a) a part with no guard, (b) a part whose guard names another runner or another stem, (c) a part with a command before its guard, and (d) a re-exec guard with the wrong argument shape for its runner: a bare stem for next-step, or `--part <stem>` for helpers. It asserts the check fails naming each one and passes the unmodified copies.
- [ ] Given a fixture group `( cd "$X" && a; b; c )` in any part under `test-automate-next-step.d/` or `test-setup-memory.d/`, when `$X` is empty or not a directory, then none of `a`, `b`, `c` runs. `test-split-part-guards.sh` checks this two ways:
  - it runs the trail runner's cd-group scan over every tracked part in those two directories and fails naming `<part>:<line>` for any hit;
  - a runtime leg shows that `( cd "${X:?}" || exit 1; : > marker )` leaves no marker under `/bin/bash`-compatible bash when `X` is empty and when it names a missing directory.
- [ ] Given a scratch git checkout holding a sentinel `.supervisor/automate/sentinel-run.md`, copies of every tracked part (all six runners' directories) and a stub runner per directory that only appends its arguments to a log outside the checkout (all committed), when `test-split-part-guards.sh` runs each copy standalone (`cd` to the checkout root, `bash <copy> </dev/null`), then each copy either exits non-zero with its stub's log empty, or exits 0 with its stub's log exactly the argument its own runner takes: `--part <stem>` for a `--part` runner, `<stem>` otherwise. Afterwards the sentinel is byte-unchanged, and `git status --porcelain` and `git diff --quiet` in the checkout show nothing. A copy whose first command is not an accepted guard is reported red and never run.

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

How this brief honors them: the new test derives the part list (`git ls-files`), the runner name (the directory) and the cd-scan program (read from `test-automate-trail.sh`) at run time. It hard-codes no part count and keeps no second part list. The changelog fragment names no count.

## File Impact Map

| Group | Files to Modify (lines at base) | Files to Create | Confidence |
|-------|----------------|-----------------|------------|
| next-step parts (re-exec guard, one line at the top) | `loomwright/scripts/test-automate-next-step.d/01-golden-idem-gates.sh` (124), `…/02-branches.sh` (144), `…/03-run-drain.sh` (44), `…/04-pick-resume.sh` (195), `…/05-fresh-phases.sh` (64), `…/06-running-system.sh` (90), `…/07-doc-mirror.sh` (23), `…/08-coordinator-model.sh` (52), `…/09-mutants-tail.sh` (190), `…/10-mutants-pick-fresh.sh` (123), `…/11-mutants-cm.sh` (47) | — | HIGH |
| setup-memory parts (refuse guard; 05 also its two cd groups) | `loomwright/scripts/test-setup-memory.d/01-gitignore-paths.sh` (310), `…/02-meta-allowlist.sh` (535 — the guard has to be the part's own first command, so it cannot live elsewhere), `…/03-apply-safety-ledger-gate.sh` (621 — same reason), `…/04-verdicts-trail.sh` (400), `…/05-branch-mode-consent.sh` (569 — same reason; the two cd groups are edited in place), `…/06-config-containment.sh` (83) | — | HIGH |
| CI static check + replay | — | `loomwright/scripts/test-split-part-guards.sh` (new home for the cross-runner guard check: no existing suite owns all six part directories) | HIGH |
| release | — | `changelog.d/split-part-guards-ci-check.md` | HIGH |

Not modified, though in the item's Touches: `loomwright/scripts/test-automate-next-step.sh` (2939), `loomwright/scripts/test-setup-memory.sh` (372) and `.github/workflows/ci.yml`. The suite glob already runs a new `loomwright/scripts/test-*.sh`.

Reuse rows (no new copy):
- reuse the cd-group scan program `SG_SCAN` from `loomwright/scripts/test-automate-trail.sh`, via `sg_scan_of`'s awk, as `loomwright/scripts/test-meta-sync.sh` does;
- reuse the `# >>> sg1-control` / `# <<< sg1-control` blanking awk from `test-automate-helpers.d/20-standalone-guard.sh`, so that part's planted control lines are not read as hits. That matters only if the scan is ever widened; this brief scans just the two target directories;
- reuse the SG2 stub-runner replay shape from the same part.

**Total estimated files:** 17 modify + 2 create

## Touched-file invariants

> Grounded at base `f816e00cb20d84ffef48faf30ad484dc9530f41b`. Every worker re-checks the entries for the files in its lanes before hand-back.

- **`loomwright/scripts/test-automate-next-step.d/01…11-*.sh`** (shared invariants):
  - keep: each part is sourced by the runner (`pg_want 01-golden-idem-gates  && tns_part 01-golden-idem-gates  && . "$TNS_D/01-golden-idem-gates.sh"`), so the guard must not fire when sourced. `"${BASH_SOURCE[0]}" = "$0"` is false there. Everything below the guard stays byte-identical, including `09`–`11`'s opening `if [ "${NS_SKIP_MUTANTS:-}" != 1 ]; then`, which comes after the guard.
  - reuse: the sibling idiom in `12-dismissed-batch.sh`, `exec "${BASH:-bash}" "$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)/test-automate-next-step.sh" --part 12-dismissed-batch`, written on one line.
  - mirror: the runner's `--part` contract. It takes exactly two arguments (`[ "$#" = 2 ] || { echo "  FAIL: --part takes exactly one part name"; exit 1; }`), and the name must be in `TNS_PARTS`.
  - pinned by: the runner's `[ "$TNS_DONE" = "$PG_SEL" ] || no "parts sourced` check.
- **`loomwright/scripts/test-setup-memory.d/01…06-*.sh`** (shared invariants):
  - keep: the runner sources each part by name after `tsm_part() { [ -f "$TSM_D/$1.sh" ]`, with `FIXTURE_ROOT="$(mktemp -d 2>/dev/null)"` set earlier. The guard reads only those two, and is a no-op when sourced.
  - keep: the runner's `(sg)` setup-guard audit scans `"$0" "$TSM_D"/*.sh` for fail-on-exist setup calls. The guard line carries no `mkdir "`, `ln -s ` or `chmod 000`.
  - keep: `01-gitignore-paths.sh`'s `echo "== 0. script under test exists =="` stays its first command after the guard.
  - reuse: the refuse-form text of `test-meta-sync.d/01-sync-core.sh`, `run via test-meta-sync.sh, never standalone (its fixtures need the suite's \$TROOT)`, with the runner and variable swapped.
- **`loomwright/scripts/test-setup-memory.d/05-branch-mode-consent.sh`**:
  - keep: `vb_snap()` and `tree_sig()` print the same snapshot text for a real directory. Only their opening `(cd "$1" &&` becomes `(cd "${1:?}" || exit 1;`, and the rest of each line is unchanged.
  - pinned by: the suite's own branch-mode legs that compare `vb_snap` output before and after.
- **`loomwright/scripts/test-automate-trail.sh`** (read, not modified): the new test extracts its `SG_SCAN='!cont && /^[ \t]*#/ { next }` program with `sg_scan_of() { awk '/^[ \t]*SG_SCAN=\047/`. If that line moves or is renamed, the new test must fail closed, never pass on an empty program.

## Pin mutations

| Pin | Mutation (one line, applied to the code the pin protects) |
|-----|-------------------------------------------------------------|
| `loomwright/scripts/test-split-part-guards.sh` — first-command guard leg (next-step) | delete `--part 01-golden-idem-gates; fi` in `loomwright/scripts/test-automate-next-step.d/01-golden-idem-gates.sh` |
| `loomwright/scripts/test-split-part-guards.sh` — first-command guard leg (setup-memory) | delete `run via test-setup-memory.sh, never standalone` in `loomwright/scripts/test-setup-memory.d/03-apply-safety-ledger-gate.sh` |
| `loomwright/scripts/test-split-part-guards.sh` — guard must name its own stem | flip `--part 07-doc-mirror; fi` → `--part 08-coordinator-model; fi` in `loomwright/scripts/test-automate-next-step.d/07-doc-mirror.sh` |
| `loomwright/scripts/test-split-part-guards.sh` — cd-group scan leg | flip `vb_snap() { (cd "${1:?}" \|\| exit 1;` → `vb_snap() { (cd "${1:?}" &&` in `loomwright/scripts/test-setup-memory.d/05-branch-mode-consent.sh` |
| `loomwright/scripts/test-split-part-guards.sh` — fail closed on an empty `SG_SCAN` extraction | flip `SG_SCAN='!cont` → `SG_SCN='!cont` in `loomwright/scripts/test-automate-trail.sh` |
| `loomwright/scripts/test-split-part-guards.sh` — fail closed when the stripped program does not reproduce the trail control list | flip `if (tl ~ /^[ \t]*$/ \|\| tl ~ /^[ \t]*;/) bad = 1` → `if (tl ~ /^[ \t]*$/) bad = 1` in `loomwright/scripts/test-automate-trail.sh` |
| `loomwright/scripts/test-split-part-guards.sh` — refuse form's `<fn>()` must be defined in its runner | flip `tsm_part() {` → `tsm_partx() {` in `loomwright/scripts/test-setup-memory.sh` |
| `loomwright/scripts/test-split-part-guards.sh` — per-runner argument shape | flip `if [ "${1:-}" = --part ]; then` → `if [ "${1:-}" = --only ]; then` in `loomwright/scripts/test-automate-next-step.sh` |

Exempt (they protect no repo code, so no mutation of repo code applies): the empty-`git ls-files` fail-closed leg (it runs against a scratch tree with no parts), the runtime cd leg (it tests the `${X:?}` idiom itself) and the control legs (a)–(d), which plant their own mutants in a scratch tree.

## Subtask Structure

| # | Title | Acceptance Criteria Subset | Est. Files (modify/create) | Skills | Status |
|---|-------|---------------------------|---------------------------|--------|--------|
| 1 | Guard the 17 unguarded parts, fix the two cd groups, add the CI guard test + fragment | all | 17 modify, 2 create | `skills/unit-testing/SKILL.md` | LAUNCHABLE |

```yaml
# Subtask 1
provides:
  - {kind: "file", path: "loomwright/scripts/test-split-part-guards.sh"}
  - {kind: "symbol", path: "loomwright/scripts/test-split-part-guards.sh", name: "# run-self-tests: early"}
  - {kind: "symbol", path: "loomwright/scripts/test-automate-next-step.d/01-golden-idem-gates.sh", name: "--part 01-golden-idem-gates; fi"}
  - {kind: "symbol", path: "loomwright/scripts/test-automate-next-step.d/11-mutants-cm.sh", name: "--part 11-mutants-cm; fi"}
  - {kind: "symbol", path: "loomwright/scripts/test-setup-memory.d/01-gitignore-paths.sh", name: "run via test-setup-memory.sh, never standalone"}
  - {kind: "symbol", path: "loomwright/scripts/test-setup-memory.d/06-config-containment.sh", name: "run via test-setup-memory.sh, never standalone"}
  - {kind: "symbol", path: "loomwright/scripts/test-setup-memory.d/05-branch-mode-consent.sh", name: "tree_sig() { (cd \"${1:?}\" || exit 1;"}
  - {kind: "file", path: "changelog.d/split-part-guards-ci-check.md"}
requires: []
lanes:
  - "loomwright/scripts/test-automate-next-step.d/*.sh"
  - "loomwright/scripts/test-setup-memory.d/*.sh"
  - "loomwright/scripts/test-split-part-guards.sh"
  - "changelog.d/split-part-guards-ci-check.md"
external_requires:
  - "macOS /bin/bash 3.2 and Linux bash 5 (CI) — both must pass"
```

## Parallelism Analysis

single-agent (no fan-out)

### Batch Plan
- **Recommended workers:** 1

## Skill References

| Subtask | Skills |
|---------|--------|
| 1 | `skills/unit-testing/SKILL.md` |

## Risk Assessment

| Risk | Impact | Mitigation |
|------|--------|------------|
| The replay runs a real part (a re-exec guard reaching the real runner), which costs ~30 s per next-step part and would act outside the scratch tree | MEDIUM | Replay only copies, beside stub runners that log their arguments and exit 0, in a scratch checkout, as `test-automate-helpers.d/20-standalone-guard.sh` SG2 does. Never run a real part or runner from the new test. |
| A guard inserted above a part's leading comment block, or a comment re-flowed, shifts nothing that is pinned, but 09–11's `NS_SKIP_MUTANTS` wrapper must stay the first thing after the guard | LOW | The guard is a single line at the very top. The rest of the file stays byte-identical (`git diff` shows exactly one added line per part, plus the two 05 edits). |
| The new test passes on an empty input (no `git ls-files` hits, or an empty `SG_SCAN` extraction) and so reports clean | MEDIUM | Fail closed on zero listed parts and on an empty extracted program, each with its own named failure line (fail-SAFE-reader lesson `dba90cf3`). |
| bash 3.2 vs bash 5 divergence (`cd ""`, `${1:?}` in a subshell) | MEDIUM | The runtime cd leg runs under the invoking bash. Run the new test with `/bin/bash` (3.2) locally and let CI cover Linux bash 5. |
| A refuse-form setup-memory part cannot be a `run-pin-mutations.sh` pin target | LOW | Pins for setup-memory legs name `test-setup-memory.sh`. A part named as a pin reads `unverified (pin_red_unmutated)`, which fails safe and is never `held`. |

## Configuration
- **Workers:** 1
- **Mode:** single-agent
- **Estimated batches:** 1
- **Base Branch:** main

## Handoff
```
/supervisor job: .supervisor/jobs/pending/2026-11-28-split-part-guards-ci-check.md
```

## Outcome
- **Status:** completed
- **Completed:** 2026-11-28T14:40:00Z
- **PR:** https://github.com/vikashruhilgit/loomwright/pull/1008
- **Branch:** feature/split-part-guards-ci-check
- **Files changed:** 19
- **Heal loop ran:** true
- **Heal decision:** PASS
- **Heal iterations:** 0
- **Red team advisory:** disabled
- **Until-mergeable dispatched:** false
- **Test guard:** unknown (no_driver_handover)
- **Summary:** Guarded next-step parts 01-11 (re-exec --part <stem>) and setup-memory parts 01-06 (refuse form), fixed setup-memory 05's two cd groups, added early CI test test-split-part-guards.sh (static guard check, control legs, cd-group scan, stub replay). Suites unchanged vs base (setup-memory 589/0; next-step groups 99/96/54/63, 0 fail). Pin mutations 8/8 held. Phase 4.5 review PASS first round; one LOW pre-existing finding dismissed (runner --part 06/07 alone red via ns_cm_all_check). Driver acquire failed (main checked out in another worktree) so Phases 1-4 ran from the legacy prose.

## Not verified
- **next-step --all single-process run** — groups 1-4 cover every part; --all was not run as one process (subtask 1)
- **test-split-part-guards.sh under Linux bash 5 (CI)** — no local Linux runtime; ran macOS /bin/bash 3.2 and bash 5.3 (subtask 1)
