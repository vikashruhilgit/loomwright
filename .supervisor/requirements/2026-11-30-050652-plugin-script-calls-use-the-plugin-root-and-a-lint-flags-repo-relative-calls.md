# Runtime prompts call plugin scripts through the plugin root, and a lint flags repo-relative calls

## Status: done
- **PR:** https://github.com/vikashruhilgit/loomwright/pull/1045

**Story: Runtime prompts call plugin scripts through the plugin root, and a lint flags repo-relative calls** (type: story)

**As an** owner running Loomwright in a user project (not the plugin's own checkout),
**I want** every runtime prompt line that runs a plugin-only script to call it through `${CLAUDE_PLUGIN_ROOT}/scripts/`, and CI to refuse a new repo-relative call,
**so that** these steps run instead of exiting 127, and the same bug class cannot come back a third time.

Source: GitHub issue https://github.com/vikashruhilgit/loomwright/issues/1019. Same class as #996, fixed for `run-root.sh mark` in PR #1016 (00f2069).

## Problem

Four runtime prompt lines on `main` call a script that exists only under `loomwright/scripts/` (not under the repo-root `scripts/`) by a repo-relative path. In a user project that path does not exist, so the call exits 127 (`No such file or directory`):

1. `loomwright/skills/async-orchestration/finalize.md`, step 4 prose: `bash scripts/worktree-audit.sh report`.
2. `loomwright/skills/supervisor-readiness/SKILL.md`, the hand-stamp sentence: `bash scripts/exec-acceptance-hash.sh <brief-path>`.
3. `loomwright/skills/workflow-management/SKILL.md`, the Phase 4 FINALIZE example: `bash scripts/worktree-salvage.sh ../{project}-BD-XXa --reason "FINALIZE step 4"`.
4. The same example, second line: `bash scripts/worktree-salvage.sh ../{project}-BD-XXc --reason "FINALIZE step 4"`.

CLAUDE.md: "Anything invoked by hooks, skills, or agents at *runtime* must reference `${CLAUDE_PLUGIN_ROOT}/...`." Nothing checks it, so each fix so far (#1016) has been one-off.

Two more hits in `finalize.md` are deliberate and stay: the step 4 `worktree-salvage.sh` line (`# protocol form (runtime form: agents/supervisor.md §Phase 4 gate 3)`) and the step 5.5 `release-refold.sh` line (`# protocol form — the runtime-resolvable form is …`).

## Evidence — reproduced 2026-11-30 on fa73610 (origin/main)

The issue's grep over `loomwright/{agents,commands,skills}` prints exactly 6 hits on fa73610: the 4 above plus the 2 annotated `protocol form` lines (line positions unchanged since the issue was filed). In a fresh scratch `git init` directory (a stand-in for a user project):

```
$ bash scripts/worktree-audit.sh report
bash: scripts/worktree-audit.sh: No such file or directory
rc=127
$ bash scripts/exec-acceptance-hash.sh x.md
bash: scripts/exec-acceptance-hash.sh: No such file or directory
rc=127
```

## Goal

No runtime prompt line runs a plugin-only script by a repo-relative path unless it says, on that line, that it is a protocol form; CI fails closed on any new one.

## Scope

1. **Fix the 4 lines** to `bash "${CLAUDE_PLUGIN_ROOT}/scripts/<x>.sh" …` (the shape 00f2069 used). `check-vendor-coupling.sh` counts that variable (`install_root` class), so raise `loomwright/docs/vendor-coupling-manifest.json`'s allowance for each changed file, each with its reason (the checker refuses a raise without one).
2. **Add a CI gate** `scripts/check-plugin-script-paths.sh`. It scans every `*.md` under `loomwright/agents`, `loomwright/commands` and `loomwright/skills` (split files included) for `bash scripts/<x>.sh` and `bash "scripts/<x>.sh"`, and flags a hit when `<x>` exists in `loomwright/scripts/` but not in the repo-root `scripts/`, unless that same line carries a `protocol form` annotation. The exemption is read from the line itself — no count, no list file — so a new bare call fails closed. Output names each offending `file:line` and the fix form; exit non-zero on any hit.
3. **Wire it** into CI's `static` job next to its self-test (the pattern `check-prompt-history-refs.sh` / `check-locale-prefix.sh` use), so `ci-local.sh` derives it into the early set; touch `scripts/ci-local.sh` only if the derivation does not pick it up.
4. **Self-test** `scripts/test-check-plugin-script-paths.sh` with fixture trees (scratch dirs or a fixtures dir).

## Non-goals

- Backtick prose mentions such as `` `scripts/build-state.sh` `` that are not `bash` invocations.
- Non-`bash` invocation forms (`sh`, `source`, `./scripts/…`, `python3 scripts/…`).
- Files outside `loomwright/agents`, `loomwright/commands`, `loomwright/skills` (hooks, docs, scripts).
- Rewriting the two annotated `protocol form` lines.

## Owner decisions

- 2026-11-30 (owner via coordinator): ACs are — the 4 calls use `${CLAUDE_PLUGIN_ROOT}/scripts/…`; a lint over runtime prompts flags repo-relative plugin-script calls, with an explicit `protocol form` annotation for intended protocol-form lines; tests; priority MVP.

## Acceptance criteria

**The defect (each fails on today's code):**
- [ ] Given `main` after this change, when the issue's grep runs over `loomwright/{agents,commands,skills}`, then it prints only lines that carry a `protocol form` annotation (today it prints 4 that do not).
- [ ] Given each of the 4 fixed lines, then it reads `bash "${CLAUDE_PLUGIN_ROOT}/scripts/<x>.sh" …` with its original arguments unchanged.
- [ ] Given the pre-fix tree (fa73610), when `scripts/check-plugin-script-paths.sh` runs, then it exits non-zero and names exactly the 4 offending `file:line`s.

**The gate:**
- [ ] Given a fixture prompt with a bare `bash scripts/<x>.sh` where `<x>` exists only under `loomwright/scripts/`, then the gate exits non-zero and names that `file:line`.
- [ ] Given the same call in the quoted form `bash "scripts/<x>.sh"`, then it is flagged too.
- [ ] Given the call as `bash "${CLAUDE_PLUGIN_ROOT}/scripts/<x>.sh"`, then the gate passes.
- [ ] Given a bare call whose line carries a `protocol form` annotation, then the gate passes.
- [ ] Given `bash scripts/ci-local.sh` (exists under the repo-root `scripts/`), then the gate passes.
- [ ] Given a bare call in a split file below a skill dir (e.g. `skills/<name>/<part>.md`), then it is flagged.
- [ ] Given the real tree after the fix, then the gate passes; and it runs in CI's `static` job (so `ci` fails on a new bare call).
- [ ] `vendor-coupling-manifest.json` allowances are raised only by the number of references added, each with a reason, and `check-vendor-coupling.sh` passes.

**Tests:**
- [ ] `scripts/test-check-plugin-script-paths.sh` covers every gate AC above, including one mutant/control leg (removing the annotation exemption or the plugin-only check turns a leg red).

## Priority: MVP
**Rationale:** each of these lines exits 127 in every user project; this is the second sighting of the class (#996 first), so the lint is the prevention, not just the patch.

### Assumptions
- Defect evidence: reproduced — exit 127 from `bash scripts/worktree-audit.sh report` and `bash scripts/exec-acceptance-hash.sh x.md` in a scratch `git init` dir on fa73610 (output above).
- Skill/agent/command text has `${CLAUDE_PLUGIN_ROOT}` substituted at load time; 109 existing runtime lines already use `bash "${CLAUDE_PLUGIN_ROOT}/scripts/…"`, so the fix form is established.
- `ci-local.sh` derives its early set from `ci.yml` gate lines, so wiring the gate in `ci.yml` places it there.

### Dependencies
- Depends on: none. Blocks: none.

## Validation (must pass before merge)
1. **Static — the new gate and its self-test:** `bash scripts/test-check-plugin-script-paths.sh` and `bash scripts/check-plugin-script-paths.sh` pass on the branch; the gate fails on fa73610's tree.
2. **Static — existing gates:** `bash scripts/check-vendor-coupling.sh`, `bash scripts/check-token-budget.sh`, `bash scripts/check-version-bump.sh` pass; `bash scripts/ci-local.sh --affected` green; GitHub `ci` green.

## Depends on
none

## Touches
loomwright/skills/async-orchestration/finalize.md
loomwright/skills/supervisor-readiness/SKILL.md
loomwright/skills/workflow-management/SKILL.md
scripts/check-plugin-script-paths.sh
scripts/test-check-plugin-script-paths.sh
scripts/fixtures/check-plugin-script-paths
.github/workflows/ci.yml
scripts/ci-local.sh
loomwright/docs/vendor-coupling-manifest.json
loomwright/docs/prompt-token-budgets.json
loomwright/docs/ARCHITECTURE_CONTRACTS.md
changelog.d/plugin-script-paths-lint.md

<!-- loomwright:requirement-closeout -->
## Status: done
- **Completed:** 2026-11-30T01:46:04Z
- **Brief:** .supervisor/jobs/done/2026-11-30-plugin-script-calls-plugin-root-lint.md
- **PR:** https://github.com/vikashruhilgit/loomwright/pull/1045
