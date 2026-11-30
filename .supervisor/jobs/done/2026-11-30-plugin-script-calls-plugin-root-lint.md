# Supervisor Job: Runtime prompts call plugin scripts through the plugin root, and a lint flags repo-relative calls

## Environment
- **Project:** waspfish (git worktree of the loomwright marketplace repo)
- **CLAUDE.md:** ✓ Found (fresh)
- **Git:** clean (0 files), branch: fix/1019-plugin-script-paths
- **GitHub CLI:** ✓ Authenticated
- **Blockers:** 0 | **Warnings:** 1 (one prunable orphaned worktree in the shared worktree list; unrelated)
- **Source requirement:** .supervisor/requirements/2026-11-30-050652-plugin-script-calls-use-the-plugin-root-and-a-lint-flags-repo-relative-calls.md
- **Base commit:** fa736102e8fa7b3ab8e9a1f031db42b5078238a1

## Feasibility

| # | Check | Verdict | Detail |
|---|-------|---------|--------|
| 1 | Tech Stack Compatibility | GO | bash 3.2-safe gate + self-test, the same stack as every sibling `scripts/check-*.sh` |
| 2 | Dependency Availability | GO | no new dependency; git, awk, grep only |
| 3 | Architecture Fit | GO | CLAUDE.md "Repo path vs. runtime path" demands `${CLAUDE_PLUGIN_ROOT}/...` at runtime; the gate enforces that rule |
| 4 | Scope vs Supervisor Capability | GO | 5 modify + 3 create (incl. changelog fragment), well under the single-agent threshold |
| 5 | Hard Blockers | GO | none; the 6 grep hits reproduce on fa73610 exactly as the requirement states |

**Overall Verdict:** GO

## Task
**Goal:** No runtime prompt line under `loomwright/{agents,commands,skills}` runs a plugin-only script by a repo-relative `bash scripts/<x>.sh` path unless that same line says it is a `protocol form`; a new CI gate fails closed on any new one.

**Problem Statement:**
An owner running Loomwright in a user project needs every runtime prompt line that runs a plugin-only script to resolve, because in a user project `scripts/<x>.sh` does not exist and the call exits 127.
Currently, four lines on `main` (finalize.md step 4 prose `worktree-audit.sh report`; supervisor-readiness SKILL.md hand-stamp `exec-acceptance-hash.sh`; workflow-management SKILL.md's two `worktree-salvage.sh` example lines) call such a script repo-relatively, and nothing checks the CLAUDE.md rule, so each fix (#1016 for `run-root.sh mark`) has been one-off. This is the second sighting of the class (#996 first).
Success looks like: the 4 lines read `bash "${CLAUDE_PLUGIN_ROOT}/scripts/<x>.sh" …` with arguments unchanged, and `scripts/check-plugin-script-paths.sh` runs in CI's `static` job and fails on any new bare call.

## Design decisions
- decision: where the repo-relative plugin-script lint lives
  chosen: a new standalone gate `scripts/check-plugin-script-paths.sh` with its own self-test, shaped like `scripts/check-locale-prefix.sh` (`--root DIR`, git-mode enumeration, fail-closed on zero scanned files, `file:line` offenders + fix hint)
  rejected: fold the check into `scripts/check-prompt-history-refs.sh` (already in the repo, scans the same prompt dirs) — reversibility/lock-in `no` and blast radius `partial`: that gate is a baseline ratchet over a committed JSON count (`prompt-history-refs-baseline.json`), while the requirement forbids any count or list file — the exemption is read from the line itself, so merging the two would couple an unrelated ratchet's base-fetch contract to this rule
  rejected: extend `scripts/check-doc-currency.sh` — fits-stack `yes` but blast radius `no`: it verifies version/count claims across doc surfaces, a different concern, and is one of the most-edited gates
  evidence: `grep -n 'prompt-history-refs\|locale-prefix' .github/workflows/ci.yml` → both are separate `static` steps each running `bash scripts/test-check-<x>.sh` then `bash scripts/check-<x>.sh`; `scripts/check-locale-prefix.sh` header: `usage: check-locale-prefix.sh [--root DIR]`
  revisit when: a second "runtime path" rule (e.g. `python3 scripts/…` or `source scripts/…`) needs the same scan set, at which point one shared runtime-path gate is cheaper than two
  status: confirmed

## Acceptance Criteria

**The defect (each fails on today's code):**
- [ ] AC1 — Given `main` after this change, when the issue's grep (`grep -rnE 'bash "?scripts/[A-Za-z0-9._-]+\.sh' loomwright/agents loomwright/commands loomwright/skills`, filtered to scripts that exist under `loomwright/scripts/` but not under the repo-root `scripts/`) runs, then it prints only lines that carry a `protocol form` annotation (today it prints 4 that do not).
- [ ] AC2 — Given each of the 4 fixed lines (finalize.md step 4 prose `worktree-audit.sh report`; supervisor-readiness SKILL.md hand-stamp sentence `exec-acceptance-hash.sh <brief-path>`; workflow-management SKILL.md's Phase 4 FINALIZE example `worktree-salvage.sh ../{project}-BD-XXa …` and `../{project}-BD-XXc …`), then it reads `bash "${CLAUDE_PLUGIN_ROOT}/scripts/<x>.sh" …` with its original arguments byte-for-byte unchanged, and the two annotated `protocol form` lines in finalize.md (step 4 `worktree-salvage.sh`, step 5.5 `release-refold.sh`) are unchanged.
- [ ] AC3 — Given the pre-fix tree (fa73610), when `scripts/check-plugin-script-paths.sh --root <that tree>` runs, then it exits non-zero and names exactly the 4 offending `file:line`s (finalize.md step-4 prose line, supervisor-readiness SKILL.md hand-stamp line, the two workflow-management SKILL.md example lines) and not the 2 annotated lines. Evidence lives in the self-test: (a) an unconditional leg that builds a fixture tree reproducing fa73610's six matching lines verbatim at their fa73610 line numbers (other lines blank) plus stub scripts, and (b) an opportunistic leg that, when `git cat-file -e fa73610^{commit}` succeeds, extracts `git archive fa73610 -- loomwright scripts` into a scratch dir and asserts the same 4 names (prints a visible `skip:` line when the commit is absent, as in CI's depth-1 checkout).

**The gate:**
- [ ] AC4 — Given a fixture prompt with a bare `bash scripts/<x>.sh` where `<x>` exists only under `loomwright/scripts/`, then the gate exits non-zero and names that `file:line` plus the fix form `bash "${CLAUDE_PLUGIN_ROOT}/scripts/<x>.sh"`.
- [ ] AC5 — Given the same call in the quoted form `bash "scripts/<x>.sh"`, then it is flagged too.
- [ ] AC6 — Given the call as `bash "${CLAUDE_PLUGIN_ROOT}/scripts/<x>.sh"`, then the gate passes.
- [ ] AC7 — Given a bare call whose line carries a `protocol form` annotation, then the gate passes.
- [ ] AC8 — Given `bash scripts/ci-local.sh` (exists under the repo-root `scripts/`), then the gate passes.
- [ ] AC9 — Given a bare call in a split file below a skill dir (e.g. `skills/<name>/<part>.md`), then it is flagged.
- [ ] AC10 — Given the real tree after the fix, then the gate passes; and it runs in CI's `static` job (a `.github/workflows/ci.yml` step running `bash scripts/test-check-plugin-script-paths.sh` then `bash scripts/check-plugin-script-paths.sh`, no `|| true`), so `ci` fails on a new bare call and `bash scripts/ci-local.sh --list` shows the gate in its plan.
- [ ] AC11 — `loomwright/docs/vendor-coupling-manifest.json` allowances are raised only by the number of `CLAUDE_PLUGIN_ROOT` references added (finalize.md 0 → 1 new entry, supervisor-readiness/SKILL.md 0 → 1 new entry, workflow-management/SKILL.md 11 → 13), each with an added/changed `allowance_reasons` line, and `bash scripts/check-vendor-coupling.sh` passes.

**Tests:**
- [ ] AC12 — `scripts/test-check-plugin-script-paths.sh` covers every gate AC above (AC3–AC10), plus a green control leg for a bare `bash scripts/<y>.sh` whose `<y>` exists in NEITHER `loomwright/scripts/` nor the repo-root `scripts/` (the real-tree case `bash scripts/lint.sh` in `loomwright/skills/rules/SKILL.md` — must pass), including mutant/control legs: a copy of the gate with the `protocol form` exemption removed turns the AC7 leg red, and a copy with the plugin-only (`not under repo-root scripts/`) check removed turns the AC8 leg red; each mutant is gated on non-empty + differs-from-original + `bash -n` before its result is trusted. Every pin in `## Pin mutations` below must turn red on its mutant.

**Release and existing gates:**
- [ ] AC13 — Given the branch, then `bash scripts/check-token-budget.sh`, `bash scripts/check-version-bump.sh` and `bash scripts/ci-local.sh --affected` all pass (with AC10's GitHub `ci` and AC11's `check-vendor-coupling.sh`, this carries the requirement's Validation entry 2). The branch carries the `changelog.d/plugin-script-paths-lint.md` fragment only; the worker does NOT run `bash scripts/bump-version.sh` (changelog.d/README.md: "An unfolded fragment merged without a bump is legal"), which keeps the fragment on disk for the `outputs_verified` gate.

**Restated copies (owner decision, LP-RULE-OVR honor-rule, 2026-11-30):**
- [ ] AC14 — Given `loomwright/docs/loop-inventory/supervisor.md` after this change, then rows SV-695 and SV-751 no longer quote the removed text `bash scripts/worktree-audit.sh report`; each `q:` cell quotes a fragment that `grep -F` finds in the fixed finalize.md step-4 line and that does not contain the `CLAUDE_PLUGIN_ROOT` token (e.g. `` q: `/worktree-audit.sh" report` (read-only) lists recorded siblings ``), so no vendor-coupling allowance is raised for that file; every other cell of both rows is unchanged and `bash loomwright/scripts/test-loop-inventory.sh` passes.

## Scope widening
- loomwright/docs/loop-inventory/supervisor.md
- accepted: LP-SCOPE 2026-11-30 (the owner answered LP-RULE-OVR `honor-rule`: "extend Touches for descriptive docs; loop-inventory quotes are descriptive. Update SV-695/SV-751 in this PR.")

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

## Executable Acceptance
- corpus-task: doc-currency-green
- corpus-task: version-consistent

## File Impact Map

| Group | Files to Modify (lines at base) | Files to Create | Confidence |
|-------|----------------|-----------------|------------|
| prompt fixes | `loomwright/skills/async-orchestration/finalize.md` (100), `loomwright/skills/supervisor-readiness/SKILL.md` (567 — in-place edit of one existing line, no new responsibility), `loomwright/skills/workflow-management/SKILL.md` (442) | — | HIGH |
| restated copies | `loomwright/docs/loop-inventory/supervisor.md` (1338 — in-place edit of the `q:` cell in two existing rows, SV-695 and SV-751, no new responsibility) | — | HIGH |
| coupling ratchet | `loomwright/docs/vendor-coupling-manifest.json` (799 — the single authority for allowances; two new keys + one raised value with reasons) | — | HIGH |
| gate | `.github/workflows/ci.yml` (352 — one new `static` step beside the locale-prefix step) | `scripts/check-plugin-script-paths.sh`, `scripts/test-check-plugin-script-paths.sh` | HIGH |
| release | — | `changelog.d/plugin-script-paths-lint.md` | HIGH |

**Module layout:** the lint is one new responsibility with one home, the CREATE `scripts/check-plugin-script-paths.sh`; its tests live in the CREATE `scripts/test-check-plugin-script-paths.sh`, which builds its fixture trees in a `mktemp -d` scratch dir (no committed `scripts/fixtures/check-plugin-script-paths/` dir is needed; the requirement allows either). No helper is copied: the git-mode/walk enumeration and `ok`/`no` counters follow `scripts/check-locale-prefix.sh` / `scripts/test-check-locale-prefix.sh` as an idiom, and a third copy is not extracted because each sibling gate owns its own scan set.

**Not expected to change (verified, kept in Touches as contingencies):** `scripts/ci-local.sh` — its plan derives gates from ci.yml via `grep -oE 'bash (scripts/[A-Za-z0-9_.-]+\.sh( --self-test)?|…)'`, so the new ci.yml lines are picked up with no edit (confirm with `bash scripts/ci-local.sh --list`); `loomwright/docs/prompt-token-budgets.json` / `loomwright/docs/ARCHITECTURE_CONTRACTS.md` — `check-token-budget.sh` at base shows async-orchestration 122, supervisor-readiness 1101, workflow-management 434 proxy-token headroom, and each fix adds ~6 proxy tokens; edit them only if `check-token-budget.sh` turns red.

> **Validator-owned surfaces:** `check-vendor-coupling.sh` scans every tracked file under `loomwright/`, `scripts/` and `.claude-plugin/` (so the new gate and test count too — they must carry no `CLAUDE_PLUGIN_ROOT` literal, or need allowances; spell it assembled, e.g. `'${CLAUDE''_PLUGIN_ROOT}'`, or raise with a reason); `loomwright/scripts/test-citation-drift.sh` scans `scripts/*.sh` and `loomwright/skills/*.md` for bare `file.ext:<N>` citations (see Touched-file invariants); `check-test-hermetic.sh`, `check-mkdir-lock.sh` and `check-locale-prefix.sh` scan the two new scripts.

## Touched-file invariants

> Grounded at base `fa736102e8fa7b3ab8e9a1f031db42b5078238a1`. Every worker re-checks the entries for the files in its lanes before hand-back.

- **`loomwright/skills/async-orchestration/finalize.md`** — keep: the two annotated lines verbatim, `# protocol form (runtime form: agents/supervisor.md §Phase 4 gate 3)` and `# protocol form — the runtime-resolvable form is agents/supervisor.md §Phase 4 FINALIZE gate 5` (requirement non-goal; the gate's exemption depends on that literal `protocol form` text); only the backticked `` `bash scripts/worktree-audit.sh report` `` in the step 4 prose changes, to `` `bash "${CLAUDE_PLUGIN_ROOT}/scripts/worktree-audit.sh" report` ``; mirror: the runtime shape agents/supervisor.md already uses, `bash "${CLAUDE_PLUGIN_ROOT}/scripts/worktree-salvage.sh" ../{project}-{subtask_id} --reason "FINALIZE step 4"`; pinned by: `check-token-budget.sh` (async-orchestration dir has the least headroom of the three, 122 proxy tokens).
- **`loomwright/skills/supervisor-readiness/SKILL.md`** — keep: the rest of the hand-stamp sentence `review the bullets it covers, and paste the printed \`sha256:<hex>\` value`; change only `` `bash scripts/exec-acceptance-hash.sh <brief-path>` `` → `` `bash "${CLAUDE_PLUGIN_ROOT}/scripts/exec-acceptance-hash.sh" <brief-path>` ``; leave the other prose mentions `scripts/exec-acceptance-hash.sh <brief-path>` (no `bash`, a non-goal) alone; preloaded by: `agents/launch-pad.md` frontmatter `skills:` `- supervisor-readiness` (launch-pad budget 4728 headroom).
- **`loomwright/skills/workflow-management/SKILL.md`** — keep: both arguments verbatim, `../{project}-BD-XXa --reason "FINALIZE step 4"` and `../{project}-BD-XXc --reason "FINALIZE step 4"`, and the surrounding example's indentation; pinned by: `loomwright/scripts/test-worktree-salvage.sh` AC-11 (`every prose remove has a salvage line above`) — each salvage line stays a non-comment line containing `worktree-salvage.sh` directly above its `git worktree remove` (the same pin applies to finalize.md's step 4 block, which this change leaves untouched apart from the prose `worktree-audit.sh` call).
- **`loomwright/docs/vendor-coupling-manifest.json`** — keep: the reason convention, e.g. the precedent `raised by one-run-root (#996): 3 references added, the worktree mark lines call run-root.sh through the plugin install-root variable` (append a `raised by …` clause to workflow-management's existing reason; write new one-line reasons for the two new keys); mirror: `check-vendor-coupling.sh` `raise_check` (`allowance_reasons_note`: "The reason must be ADDED or CHANGED versus the base"); keys stay in the file's sorted position; allowance values are what the gate itself measures after the edit, never hand-typed (`allowances_note`: "never a hand-typed number").
- **`.github/workflows/ci.yml`** — keep: the sibling step shape `bash scripts/test-check-locale-prefix.sh` / `bash scripts/check-locale-prefix.sh` (self-test line first, gate line second, no `|| true`, a comment saying `Root scripts/test-*.sh are not globbed by run-self-tests.sh, hence the explicit self-test line`); the step goes in the `static` job beside the locale-prefix step; mirror: `scripts/ci-local.sh` derivation regex `grep -oE 'bash (scripts/[A-Za-z0-9_.-]+\.sh( --self-test)?|loomwright/scripts/[A-Za-z0-9_.-]+\.sh --check)'` — both new lines must match it, so write them as plain `bash scripts/<name>.sh`.
- **New `scripts/test-check-plugin-script-paths.sh` (create, but scanned by existing gates)** — first executable line must be `. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/../loomwright/scripts/hermetic-test-env.sh"` (`check-test-hermetic.sh`); no bare `path.ext:<digits>` literal in the file, because `test-citation-drift.sh` scans `'scripts/*.sh'` and fails a new bare citation — build expected offender strings from variables (`"$f:$n"`) or derive line numbers with `grep -n` on the fixture/archive; no `LC_ALL=C sort` temporary prefix (write `env LC_ALL=C sort`); no non-recursive `mkdir` lock (use `mkdir -p` or `mktemp -d`).

## Pin mutations

Each mutation edits the new gate `scripts/check-plugin-script-paths.sh` (in a scratch copy inside the test, or by the Phase 4.5 reviewer), never the test's own needle.

| Pin | Mutation (one line, applied to the code the pin protects) |
|-----|-------------------------------------------------------------|
| `scripts/test-check-plugin-script-paths.sh` — AC3 pre-fix reproduction leg (exactly 4 offenders named) | delete the `protocol form` exemption test in the gate — the 2 annotated lines are then also named (6 ≠ 4) |
| `scripts/test-check-plugin-script-paths.sh` — AC4 bare-call leg (`file:line` + fix hint) | delete the line that prints the `bash "${CLAUDE_PLUGIN_ROOT}/scripts/<x>.sh"` fix hint in the gate; separately, drop the line number from the offender output — each turns the leg red |
| `scripts/test-check-plugin-script-paths.sh` — AC5 quoted-form leg | drop the optional `"?` before `scripts/` in the gate's match pattern |
| `scripts/test-check-plugin-script-paths.sh` — AC6 plugin-root form passes | widen the match to any `scripts/<x>.sh` after `bash` (drop the `bash "?scripts/` anchoring), so `${CLAUDE_PLUGIN_ROOT}/scripts/` matches |
| `scripts/test-check-plugin-script-paths.sh` — AC7 annotated-line passes | delete the `protocol form` exemption test in the gate |
| `scripts/test-check-plugin-script-paths.sh` — AC8 repo-root script passes | delete the `not under repo-root scripts/` existence check in the gate |
| `scripts/test-check-plugin-script-paths.sh` — neither-tree control passes | delete the `exists under loomwright/scripts/` existence check in the gate (every bare call is flagged) |
| `scripts/test-check-plugin-script-paths.sh` — AC9 split-file leg | restrict the gate's enumeration to `*/SKILL.md` |
| `scripts/test-check-plugin-script-paths.sh` — AC10 real-tree green + zero-file guard | delete the zero-scanned-files fail-closed check in the gate, then run on an empty root (must stay red) |

## Subtask Structure

| # | Title | Acceptance Criteria Subset | Est. Files (modify/create) | Skills | Status |
|---|-------|---------------------------|---------------------------|--------|--------|
| 1 | Fix the 4 calls, add the plugin-script-path gate + self-test, wire into CI static, raise allowances, update the 2 loop-inventory quotes, changelog fragment (no bump) | all | 6 modify, 3 create | `skills/quality-checklist/SKILL.md`, `skills/ci-cd/SKILL.md` | LAUNCHABLE |

### Subtask Contracts

```yaml
# Subtask 1
provides:
  - {kind: "file", path: "scripts/check-plugin-script-paths.sh"}
  - {kind: "symbol", path: "scripts/check-plugin-script-paths.sh", name: "protocol form"}
  - {kind: "file", path: "scripts/test-check-plugin-script-paths.sh"}
  - {kind: "symbol", path: ".github/workflows/ci.yml", name: "bash scripts/check-plugin-script-paths.sh"}
  - {kind: "symbol", path: ".github/workflows/ci.yml", name: "bash scripts/test-check-plugin-script-paths.sh"}
  - {kind: "symbol", path: "loomwright/skills/async-orchestration/finalize.md", name: "scripts/worktree-audit.sh\" report"}
  - {kind: "symbol", path: "loomwright/skills/supervisor-readiness/SKILL.md", name: "scripts/exec-acceptance-hash.sh\" <brief-path>"}
  - {kind: "symbol", path: "loomwright/skills/workflow-management/SKILL.md", name: "scripts/worktree-salvage.sh\" ../{project}-BD-XXa"}
  - {kind: "symbol", path: "loomwright/docs/vendor-coupling-manifest.json", name: "loomwright/skills/async-orchestration/finalize.md"}
  - {kind: "file", path: "changelog.d/plugin-script-paths-lint.md"}
  - {kind: "symbol", path: "loomwright/docs/loop-inventory/supervisor.md", name: "/worktree-audit.sh\" report"}
requires: []
lanes:
  - "loomwright/docs/loop-inventory/supervisor.md"
  - "loomwright/skills/async-orchestration/finalize.md"
  - "loomwright/skills/supervisor-readiness/SKILL.md"
  - "loomwright/skills/workflow-management/SKILL.md"
  - "loomwright/docs/vendor-coupling-manifest.json"
  - ".github/workflows/ci.yml"
  - "scripts/check-plugin-script-paths.sh"
  - "scripts/test-check-plugin-script-paths.sh"
  - "changelog.d/plugin-script-paths-lint.md"
  - "scripts/ci-local.sh"
  - "loomwright/docs/prompt-token-budgets.json"
  - "loomwright/docs/ARCHITECTURE_CONTRACTS.md"
external_requires: []
```

## Parallelism Analysis

single-agent (no fan-out)

### Batch Plan
- **Recommended workers:** 1

## Skill References

| Subtask | Skills |
|---------|--------|
| 1 | `skills/quality-checklist/SKILL.md`, `skills/ci-cd/SKILL.md` |

## Risk Assessment

| Risk | Impact | Mitigation |
|------|--------|------------|
| The new test spells expected offenders as literal `finalize.md:45`-style strings and `test-citation-drift.sh` (scans `scripts/*.sh`) fails it as a new bare citation | MEDIUM | build offender strings from variables or `grep -n` output; run `bash loomwright/scripts/test-citation-drift.sh` before push |
| The gate or its test contains a literal `CLAUDE_PLUGIN_ROOT` token (fix hint, AC6 fixture), adding unbudgeted vendor-coupling references under `scripts/` | MEDIUM | assemble the token at runtime (`'${CLAUDE''_PLUGIN_ROOT}'`) or add allowances with reasons; `check-vendor-coupling.sh` must stay green on the staged tree (it scans tracked files only — `git add` the new files first) |
| A mutation control silently no-ops (sed delimiter collision / empty mutant) and the AC12 legs pass vacuously | MEDIUM | gate each mutant on non-empty + differs-from-original + `bash -n` (verified lesson `fa32a308`) |
| The fa73610 archive leg cannot run in CI (actions/checkout depth 1) | LOW | the unconditional reproduction leg carries AC3 in CI; the archive leg prints a visible `skip:` line, never a silent pass |
| The supervisor-readiness hand-stamp sentence is aimed at a human shell, where `${CLAUDE_PLUGIN_ROOT}` is unset | LOW | the requirement's owner decision fixes the form; skill text is substituted at load time, so the reader sees the resolved path |
| The loop-inventory `q:` rows SV-695/SV-751 restate finalize.md's step-4 prose, and `test-loop-inventory.sh` does not anchor-check `script:`/`rationale:` rows, so a stale quote would go unnoticed | LOW | AC14 updates both in this change (owner decision `honor-rule`); the worker greps the new `q:` fragment against the fixed finalize.md line before hand-back |
| `loomwright/scripts/session-resume.sh` prints `bash scripts/worktree-salvage.sh <path>` into session-start context in user projects (same exit-127 class) | LOW | out of scope (scripts are a requirement non-goal); the PR body lists it as a follow-up for the owner, nothing in this brief depends on it |
| Enumerating with `find` scans gitignored copies a CI checkout lacks | LOW | enumerate with `git ls-files --cached --others --exclude-standard` when the root is a work-tree top level, walk only for fixture roots (project memory `b2d8c93c`; the check-locale-prefix.sh pattern) |

## Configuration
- **Workers:** 1
- **Mode:** single-agent
- **Estimated batches:** 1
- **Base Branch:** main

## Handoff
```
/supervisor job: .supervisor/jobs/pending/2026-11-30-plugin-script-calls-plugin-root-lint.md
```

## Plan Review: PASS (attempt 3/3) — deferred issues (owner: worker tasks)

Plan Review passed on attempt 3/3 (requirement_fit: fulfils). No review attempt remained, so these reviewer issues were saved as `deferred`. The owner chose "Save and exit" and directed that the worker treat both MEDIUMs as explicit tasks, each checked before the drain:

- [ ] D1 (MEDIUM, AC14) — Write each new SV-695 / SV-751 `q:` value as a RAW substring of the fixed finalize.md step-4 line, with NO leading backtick: the whole text after `q: ` must be found by `grep -F` in that line (e.g. `q: /worktree-audit.sh" report` (read-only) lists recorded siblings`), be at least 12 characters, and contain no `CLAUDE_PLUGIN_ROOT` token. Verify it with `grep -F` against the fixed line. The example quote in AC14 above is superseded by this rule: its leading backtick fails its own test.
- [ ] D2 (MEDIUM, Touched-file invariants) — `loomwright/docs/loop-inventory/supervisor.md` is pinned by `loomwright/scripts/test-loop-inventory.sh` (row shape, ids, `## Counts`, gap list, q: minimum length). Keep every non-`q:` cell of SV-695 / SV-751, the row count, the `## Counts` and gap-list lines (SV-751 stays GAP) unchanged, and run `bash loomwright/scripts/test-loop-inventory.sh` green.
- D3 (LOW, cosmetic) — the Feasibility row 4 "5 modify + 3 create" reads 6 modify + 3 create after the scope widening; no action needed.

## Outcome
- **Status:** completed_with_escalation
- **Completed:** 2026-11-30T01:04:08Z
- **PR:** https://github.com/vikashruhilgit/loomwright/pull/1045
- **Branch:** feature/plugin-script-calls-plugin-root-lint
- **Files changed:** 10
- **Heal loop ran:** true
- **Heal decision:** ESCALATED
- **Heal iterations:** 3
- **Heal reason:** max_iterations_reached
- **Heal remaining issues:** 1
- **Red team advisory:** disabled
- **Until-mergeable dispatched:** false
- **Test guard:** armed
- **Summary:** The 4 repo-relative plugin-script calls now use the plugin-root form. New fail-closed gate scripts/check-plugin-script-paths.sh, with a 35-check self-test, runs in CI static. Heal rounds widened the scan set to docs/command-parts/, supervisor-legacy-phases.md and PROVIDER_ROUTING.md, and fixed the legacy file's 2 bare calls. All three reviews returned PASS, but each raised one MEDIUM finding at the floor. The round-3 fix (122bd52: amended the legacy-file frozen header) was not re-reviewed. Six LOW findings dismissed, including AC3's "exactly 4" count, which now reads 6 on fa73610 after the widening.

## Not verified
- **GitHub CI static job running the new step** — the worker does not push; ci-local.sh --list shows both new lines in the derived plan and --affected ran them green (subtask 1)
