# Supervisor Job: A structural backstop re-hashes the protected files after every tool call and fails closed on any change

## Environment
- **Project:** ~/orca/workspaces/ai-agent-manager/seafan
- **CLAUDE.md:** ✓ Found (fresh)
- **Git:** clean (0 files), branch: vikashruhilgit/structural-guard-backstop
- **GitHub CLI:** ✓ Authenticated
- **Blockers:** 0 | **Warnings:** 1 (one prunable orphaned worktree in the shared worktree list; unrelated to this change)
- **Source requirement:** .supervisor/requirements/2026-11-30-152625-structural-guard-backstop-rehashes-protected-files.md
- **Base commit:** 614cd287f9df32a270110ca21d506a34bbb9c0fd

## Feasibility

| # | Check | Verdict | Detail |
|---|-------|---------|--------|
| 1 | Tech Stack Compatibility | GO | Pure bash 3.2 + jq + git, the same stack as `guard-test-integrity.sh` / `guard-arm.sh`; hashing via `git hash-object` (already a dependency), no new tool |
| 2 | Dependency Availability | GO | No new dependency; PostToolUse `decision: block` shape was probed live on Claude Code 2.1.332 (requirement §"Runtime evidence") |
| 3 | Architecture Fit | CAUTION | A PostToolUse fail-CLOSED leaf is new (all PostToolUse leaves today are `\|\| true` emitters). PostToolUse runs after the tool, so "fail closed" is delivered by the latch, not by preventing the change |
| 4 | Scope vs Supervisor Capability | CAUTION | 19 files (14 modify, 5 create) > 12 → `context-bound` split into 2 ordered subtasks |
| 5 | Hard Blockers | CAUTION | Self-hosting: the change edits `hooks.json`, `guard-arm.sh`, `guard-test-integrity.sh` — protected basenames an armed worker session is denied (HOOKS.md guard contract). Owner decision: the run stops and reports if denied; no opt-out without owner approval |

**Overall Verdict:** CAUTION

## Task
**Goal:** Add a structural second layer under the test-integrity guard's verb blocklist: hash the protected files when a session is armed, re-hash them after every tool call, and on any difference block with a reason naming each changed file and the restore command, latching the session (with a tested escape hatch) until the hashes match again.

**Problem Statement:**
An owner running Loomwright Supervisor, `/review-pr` and `/automate` runs needs the test-integrity guard to notice a protected file changed whatever command changed it, because the blocklist (`loomwright/scripts/guard-test-integrity.sh`) is a command-text scanner that keeps leaking one shell-grammar gap at a time.
Currently, each form in #1028, #1029, #1031, #1032 (`git --git-dir .git apply <patch>`, `time rm -rf .husky`, `echo x & rm -rf .husky`, `$(rm -rf .husky)`, …) passes the guard with rc 0. This causes silent bypasses of a fail-CLOSED gate until a reviewer happens to find each one.
Success looks like: every FILE-changing bypass form is caught by the backstop after it runs (block + latch + named restore), the non-file forms are documented as honest limits, the inert path stays jq-free and git-free within budget, and a session can never be bricked.

## Design decisions
- decision: where the new backstop code and the ONE shared protected-path predicate live (T2 — new script `loomwright/scripts/guard-backstop.sh`)
  chosen: `guard-backstop.sh` is dual-use — sourced as a library (predicate table, fixed-path list, `LOOMWRIGHT_GUARD_EXTRA_GLOBS` matcher, manifest build/verify, latch read, restore) and executed as the PostToolUse hook leaf behind the repo's existing `if [ "${BASH_SOURCE[0]}" = "$0" ]; then … main …; fi` idiom; `guard-test-integrity.sh` and `guard-arm.sh` source it from their own dir, so the predicate has exactly one copy
  rejected: a new separate lib (e.g. `guard-protected-paths.sh`) — blast radius `no`: a further file outside Touches that must also join the protected-basename table, the capabilities writes table and the vendor-coupling manifest, for no behavioral gain
  rejected: keep the predicate inside `guard-test-integrity.sh` and source that file — reversibility `no` / blast radius `partial`: it is a 1992-line executable whose top level exits on the inert path (`allow` → `exit 0`), so sourcing it needs a restructure of its whole control flow
  evidence: `grep -n 'BASH_SOURCE\[0\]}" = "\$0"' loomwright/scripts/*.sh` → `run-root.sh`, `gate-auto.sh`, `lane-policy.sh` all use the sourced-or-executed idiom; `guard-test-integrity.sh` already sources a sibling the same way (`if . "$GUARD_HERE/host-mode.sh" 2>/dev/null; then`)
  revisit when: a third consumer of the predicate appears that is not a guard script, or `guard-backstop.sh` passes the 500-line module threshold
  status: confirmed

## Acceptance Criteria

**Manifest at arm time**
- [ ] AC1 — Given an armed-by-`arm` or armed-by-`arm-from-payload` session, when `guard-arm.sh` writes its marker, then it also writes `<guard dir>/<sid>.manifest` holding a hash of every existing file the protected-path predicate covers (protected basenames anywhere in `git ls-files -co --exclude-standard`, plus `.husky/**`, `.git/hooks/**`, `.claude/settings.json`, `.claude/settings.local.json`, a toplevel `conftest.py`, and `LOOMWRIGHT_GUARD_EXTRA_GLOBS`), an ABSENT entry for each fixed path that does not exist, and the effective `git config core.hooksPath` value.
- [ ] AC2 — Given the blocklist and the backstop, when either judges a path, then both call ONE protected-path predicate defined once in `guard-backstop.sh` (no restated basename table or fixed-path list in `guard-test-integrity.sh`); a mutation that edits only one copy turns a test red.
- [ ] AC3 — Given host mode on or off, when the manifest is written, then it lives beside the marker in the guard dir resolved through the same `host-mode.sh` resolver (`<gate dir>/guard/<sid>.manifest` under host mode), with a restore snapshot of the arm-time bytes of each hashed file next to it (names that never match the markers' `*.json` glob).
- [ ] AC4 — Given an armed session, when the backstop runs, then the marker records the manifest's digest, and a missing, unparseable or digest-mismatched manifest blocks (fail closed).
- [ ] AC5 — Given `loomwright/docs/HOOKS.md`, when read, then its honest-limits text states that a same-uid process rewriting marker, manifest and snapshot consistently defeats the backstop (it raises the bar from "a parser gap" to "deliberate forgery of the guard's own state").

**Re-hash after every tool call**
- [ ] AC6 — Given an armed session, when ANY tool call completes (Bash, Write, Edit, MultiEdit, NotebookEdit, any other — the PostToolUse matcher covers all tools), then a new PostToolUse leaf runs `guard-backstop.sh` and re-hashes the protected state.
- [ ] AC7 — Given the arm-time manifest, when a protected file's content changes, a protected file is deleted, a new file with a protected basename appears, or `core.hooksPath` changes, then each counts as a change.
- [ ] AC8 — Given this repo, when the backstop's timings are measured, then a committed evidence file `docs/evidence/structural-guard-backstop.md` records the measurement commands and values: the unarmed inert path runs no `jq` and no `git` with median ≤ 15 ms, and the armed path median ≤ 100 ms and p95 ≤ 250 ms; the PR body links to it.

**A change blocks**
- [ ] AC9 — Given a detected change, when the PostToolUse leaf finishes, then it prints top-level `{"decision":"block","reason":…}` whose reason names each changed file and the exact restore command.
- [ ] AC10 — Given `hooks.json`, when read, then the new leaf is `type: command`, its command carries NO `|| true`, and it carries `"onFailure": "block"`.

**Tamper latch with an escape hatch**
- [ ] AC11 — Given a session where the backstop recorded a mismatch, when the next Bash, Write or Edit call arrives, then the PreToolUse guard denies it, except the escape hatch below.
- [ ] AC12 — (a) Given a latched session, when the exact restore command named in the reason runs, then it is allowed and restores the arm-time bytes (or removes a newly created protected file); a test shows it.
- [ ] AC13 — (b) Given a latched session, when Read, Grep or Glob run they are not matched, and Bash `git status`, `git diff`, `git log`, `cat` and `ls` are allowed; a test shows it.
- [ ] AC14 — (c) Given a latched session, when the session ends, then the documented disarm path (`guard-arm.sh disarm-session`) still works; a test shows it.
- [ ] AC15 — (d) Given a latched session, when the hashes match again, then the latch clears itself; a test shows it.

**Opt-out and disarm**
- [ ] AC16 — Given the hook process env has `LOOMWRIGHT_ALLOW_GATE_CONFIG_EDITS=1`, when a protected file changes, then the backstop neither blocks nor latches.
- [ ] AC17 — Given that opted-out session made a legitimate edit, when the backstop runs, then manifest, snapshot and the marker's digest are refreshed so the edit becomes the new baseline (test).
- [ ] AC18 — Given a command with an inline `LOOMWRIGHT_ALLOW_GATE_CONFIG_EDITS=1 cmd` prefix, when it changes a protected file, then that is NOT an opt-out (as in #1026): the backstop blocks and latches.
- [ ] AC19 — Given `disarm-session`, when it runs, then it removes the marker, manifest, snapshot and latch; and an unarmed session is inert (no block, no latch, no jq, no git).

**Tests and mutations (new `loomwright/scripts/test-guard-backstop.sh`)**
- [ ] AC20 — Given a scratch repo with an armed marker and the opt-out unset, when each FILE-changing bypass form from #1028, #1029, #1031 and #1032 is executed for real and the PostToolUse script is then driven with a payload, then each is CAUGHT by the backstop, even where the blocklist still allows it.
- [ ] AC21 — Given the non-file forms `git --git-dir .git commit -n -m x`, `true & git commit -n -m x` and #1052's `eval $(echo git push)`, when run, then the suite shows each NOT caught, and HOOKS.md §"Honest limits" lists them.
- [ ] AC22 — Given the suite's `mutant` style, when it runs, then it carries one mutation control each for: deletions ignored; new files ignored; `core.hooksPath` skipped; opt-out check removed; latch not consulted by PreToolUse; latch never clears; manifest digest not verified; a restated protected predicate — each turns its leg red and reports `inconclusive` when its `sed` did not change the script.

**Docs and PR**
- [ ] AC23 — Given `loomwright/docs/HOOKS.md`, when read, then it documents the two layers (blocklist = first line, backstop = structural), the latch and its escape hatch, the performance budget and the honest limits, and has a new hook-table row (plus a host-mode table row for `guard-backstop.sh`).
- [ ] AC24 — Given the protected-basename table (now in `guard-backstop.sh`), when read, then it names `guard-backstop.sh`.
- [ ] AC25 — Given the committed evidence file `docs/evidence/structural-guard-backstop.md`, when read, then it explains the layering and how fail-closed is kept (latch + `onFailure: block` + digest check), and the PR body links to it.
- [ ] AC26 — Given `loomwright/scripts/fixtures/posttooluse-decision-shape-probe.json`, when read, then it records the 2026-11-30 live probe in the subagentstop fixture's style (`decision: block` → `hook_blocking_error`; the `ok` shape → `hook_success`; the observed payload keys; values sanitized; a `_how_to_reproduce` recipe).

**Gates this change must keep green (supporting work)**
- [ ] AC27 — Given the new hook leaf, when the doc and contract gates run, then `bash scripts/check-doc-currency.sh` (hook count in both manifest descriptions), `bash loomwright/scripts/build-capabilities.sh --check` (a `w` row for `guard-backstop.sh`, `guard-arm.sh`'s row extended to the manifest/snapshot paths, `capabilities.json` regenerated), `bash loomwright/scripts/test-build-capabilities.sh` (its blocking-leaf set), `bash scripts/check-vendor-coupling.sh` (measured allowances with reasons) and `bash loomwright/scripts/test-guard-onfailure.sh` all pass.
- [ ] AC28 — Given the owner's release rule for this PR (owner via coordinator, 2026-11-30: fragment only), when Subtask 2 finishes, then its worker has written and committed `changelog.d/structural-guard-backstop.md` (headline line starting `A structural backstop re-hashes the protected files after every tool call`) and has NOT run `bash scripts/bump-version.sh`: `CHANGELOG.md` is unchanged, and `git diff origin/main -- loomwright/.claude-plugin/plugin.json .claude-plugin/marketplace.json` changes no `version` field (only the hook count in the description); `bash scripts/check-version-bump.sh` passes. Checked by that diff before any push.
- [ ] AC29 — Given the finished change, when the suites run, then `bash loomwright/scripts/test-guard-backstop.sh`, `bash loomwright/scripts/test-guard-test-integrity.sh`, `bash loomwright/scripts/test-guard-onfailure.sh` and `bash loomwright/scripts/test-host-mode.sh` pass; every mutant in `test-guard-test-integrity.sh` still allows a benign command with rc 0 (so no control goes vacuous) and every mutation control reports its mutant red; `bash scripts/ci-local.sh --affected` passes locally; and the PR's required GitHub `ci` check passes.
- [ ] AC30 — Given a session whose tool call runs in a linked worktree (payload `cwd` resolves to a git toplevel other than the project dir's), when a protected file in that worktree changes, then the backstop catches it: manifests are kept per git toplevel in the session's guard dir; the arm-time manifest covers the project dir's toplevel, and the PreToolUse guard baselines a new toplevel before the first Bash/Write/Edit call that runs there; the PostToolUse re-hash compares the payload `cwd`'s toplevel against its own manifest. A worktree leg in `test-guard-backstop.sh` shows a worktree-side `rm -rf .husky` caught. HOOKS.md §"Honest limits" states the residual gap: a first call in a new worktree through a tool the PreToolUse guard does not match (MultiEdit, NotebookEdit) is baselined after it runs.
- [ ] AC31 — Given the latch can block every session on the machine, when the backstop is finished, then its escape hatch is shown in a LIVE scratch Claude session (owner condition, Tony via coordinator, 2026-11-30): a headless `claude -p --plugin-dir <this checkout's loomwright>` session in a scratch repo is armed, a protected file is tampered through a bypass form, the session's transcript shows the PostToolUse `hook_blocking_error` and the latch denying a later write, and recovery through the documented path (the named restore command, then the latch clearing) is shown; the transcript excerpt (sanitized) is recorded in `docs/evidence/structural-guard-backstop.md`. The installed plugin on this machine is NEVER refreshed onto this branch (only `--plugin-dir` in a scratch session).
- [ ] AC32 — Given an owner with only a plain terminal, when a session is latched, then `loomwright/docs/HOOKS.md` has a one-paragraph recovery procedure written for them: which file(s) to restore and how, where the latch/manifest live, how to clear the latch by hand, and that ending the session disarms it.
- [ ] AC33 — Given the opt-out allowlist (Tony, 2026-11-30), before EVERY push `git diff --name-only origin/main...HEAD` is checked: the only protected files it may name are `loomwright/scripts/guard-arm.sh`, `loomwright/scripts/guard-test-integrity.sh`, `loomwright/hooks/hooks.json` and `loomwright/scripts/guard-backstop.sh`; any other protected file (by `is_protected_basename` or the protected path set) changed ⇒ STOP, do not push, report. The backstop's own tests run in scratch repos, never against this checkout's live guard state.

## Scope widening
- .claude-plugin/marketplace.json
- docs/evidence/structural-guard-backstop.md
- loomwright/.claude-plugin/plugin.json
- loomwright/capabilities.json
- loomwright/docs/CORE_CONTRACT.md
- loomwright/docs/vendor-coupling-manifest.json
- loomwright/scripts/build-capabilities.sh
- loomwright/scripts/test-build-capabilities.sh
- accepted: LP-SCOPE 2026-11-30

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

| Group | Files to Modify (lines at base) | Files to Create | Confidence |
|-------|----------------|-----------------|------------|
| core (Subtask 1) | `loomwright/scripts/guard-arm.sh` (409), `loomwright/scripts/guard-test-integrity.sh` (1992 — consumes the moved predicate and adds one latch call; the logic itself lives in the CREATE), `loomwright/scripts/test-guard-test-integrity.sh` (1883 — only re-pointing its predicate mutants (r)/(s) and `make_mutant`'s sibling copy; new tests go in the CREATE) | `loomwright/scripts/guard-backstop.sh`, `loomwright/scripts/test-guard-backstop.sh` | HIGH |
| wiring, docs, gates (Subtask 2) | `loomwright/hooks/hooks.json` (345), `loomwright/scripts/test-guard-onfailure.sh` (182), `loomwright/docs/HOOKS.md` (128), `loomwright/docs/CORE_CONTRACT.md` (353 — gate table + consuming-seams list — the restating copy), `loomwright/scripts/build-capabilities.sh` (585 — one `w` row in its single writes-audit table), `loomwright/capabilities.json` (1227 — generated), `loomwright/scripts/test-build-capabilities.sh` (480), `loomwright/docs/vendor-coupling-manifest.json` (803 — measured allowances), `loomwright/.claude-plugin/plugin.json` (91), `.claude-plugin/marketplace.json` (137) | `loomwright/scripts/fixtures/posttooluse-decision-shape-probe.json`, `changelog.d/structural-guard-backstop.md`, `docs/evidence/structural-guard-backstop.md` | HIGH (MEDIUM for the exact vendor-coupling counts — measured by the gate at write time) |

**Module layout (`skills/supervisor-readiness/SKILL.md` §"Module layout"):** new responsibilities → homes: protected-path predicate (moved), manifest build/verify, snapshot/restore, latch state → `guard-backstop.sh` (CREATE, dual-use lib + hook); PostToolUse re-hash entry → `guard-backstop.sh` main; arm-time manifest write → `guard-arm.sh` (409, under threshold) calling the lib; PreToolUse latch deny and new-toplevel baseline (AC30) → two calls from `guard-test-integrity.sh` into the lib (1992 — the single PreToolUse deny point; appending only the two calls, all logic in `guard-backstop.sh`); backstop tests → `test-guard-backstop.sh` (CREATE). Extract row: extract `is_protected_basename` + the fixed-path suffix set + the `LOOMWRIGHT_GUARD_EXTRA_GLOBS` matcher from `guard-test-integrity.sh` into `guard-backstop.sh` (today `is_protected_path_arg` and `evaluate_write_edit` each restate the fixed-path set; after the extract both read the one definition).

> **Validator-owned surfaces (Phase 3 action 9):** `scripts/check-doc-currency.sh` (`check_count '[0-9]+ quality gate hooks'` → `plugin.json` / `marketplace.json` descriptions, 45 → 46), `build-capabilities.sh --check` (CI step "Check the capability contract is current") → `build-capabilities.sh` + `capabilities.json`, `test-build-capabilities.sh` (H) blocking-leaf literal, `scripts/check-vendor-coupling.sh` → `vendor-coupling-manifest.json`, `test-guard-onfailure.sh` (A) fail-CLOSED set. All folded into the map above.

## Scope note
Paths outside the source requirement's `## Touches` (all gate-owned or restating copies, no behavior beyond the requirement): `loomwright/scripts/build-capabilities.sh`, `loomwright/capabilities.json`, `loomwright/scripts/test-build-capabilities.sh`, `loomwright/docs/vendor-coupling-manifest.json`, `loomwright/.claude-plugin/plugin.json`, `.claude-plugin/marketplace.json`, `loomwright/docs/CORE_CONTRACT.md`, `docs/evidence/structural-guard-backstop.md`.

## Touched-file invariants

> Grounded at base `614cd287f9df32a270110ca21d506a34bbb9c0fd`. Every worker re-checks the entries for the files in its lanes before hand-back.

- **`loomwright/scripts/guard-test-integrity.sh`** — keep: the jq-free, exec-free inert path first (`(i) cheap: guard dir absent or empty -> allow, no jq`), counting only markers (`for f in "$GUARD_DIR"/*.json; do`), so manifest/snapshot/latch names must never end in `.json`; the process-env-only opt-out (`if [ "${LOOMWRIGHT_ALLOW_GATE_CONFIG_EDITS:-}" = "1" ]; then`); deny mechanics exit 2 + `"permissionDecision":"deny"`; the generic deny labels — `ever names the opt-out env var, the marker path` (the latch deny line obeys the same rule and points at "the restore command named in the backstop's block reason" instead of naming paths); `bash 3.2 COMPATIBLE ON PURPOSE`; the host-mode resolution through `lw_gate_state_dir_existing` (READER form, never creates). New: exactly two calls into `guard-backstop.sh` (latch check, new-toplevel baseline), logic in the lib; sourcing `guard-backstop.sh` happens past the inert path, and a sibling that fails to source must deny (`guard_unavailable`), never allow. reuse: `deny_variant`, `GUARD_HERE` sibling sourcing. fired by: `PreToolUse` `Bash` and `Write|Edit` leaves with `"onFailure": "block"`. pinned by: `loomwright/scripts/test-guard-test-integrity.sh` (`deny lines contain none of ALLOW_GATE/.json/settings/config.json/guard-arm`), `loomwright/scripts/test-guard-onfailure.sh`, `loomwright/scripts/test-host-mode.sh`.
- **`loomwright/scripts/guard-arm.sh`** — keep: `arm-from-payload` always exits 0 (`Always exits 0 (this leaf is`) and checks `subagent_type` BEFORE any file I/O; `write_marker` idempotence (`if [ -e "$marker" ]; then` → no-op, so a second worker spawn in the same session never re-baselines the manifest); `valid_session_id`; host-mode `umask 077` and the creating-vs-existing resolver split (`write_marker -> lw_gate_state_dir`); prune touches only files older than 7 days (`PRUNE_AGE_SECONDS=604800`) — a pruned marker's manifest/snapshot/latch go with it; the SKIP TRACE reason set is closed (`R is a closed set owned by this header:`) — a manifest-write failure must leave the session failing CLOSED (marker present + manifest missing ⇒ AC4 blocks), and if it adds a trace reason, extend that header set. `disarm-session` keeps exit 0 and now also removes manifest, snapshot, latch (today: `rm -f "$GUARD_DIR/$sid.json"`). Write order: manifest + snapshot first, then the marker carrying the digest. fired by: `PreToolUse` `Agent|Task` (`guard-arm.sh\" arm-from-payload || true`) and `SessionEnd` (`guard-arm.sh\" disarm-session || true`). pinned by: `loomwright/scripts/test-guard-test-integrity.sh`, `loomwright/scripts/test-host-mode.sh`.
- **`loomwright/scripts/test-guard-test-integrity.sh`** — keep: every mutant is a throwaway copy (`cp "$GUARD" "$out"`) in `MUT_D="$(mktemp -d)"` — once the guard sources `guard-backstop.sh` from its own dir, `make_mutant` (and the python-built mutants) must copy that sibling next to each mutant, or every mutant fails CLOSED and the controls go vacuous; mutants (r)/(s) match `is_protected_path_arg` text by regex (`is_protected_path_arg directory-suffix case block not found for mutation (r)`) — re-point them at wherever the fixed-path set now lives, never delete them. pinned by: itself (its own assertions must keep asserting `rc=0` on allow, never just "not 2").
- **`loomwright/hooks/hooks.json`** — keep: every fail-CLOSED leaf carries `"onFailure": "block"` and no `|| true`; every fail-SAFE leaf keeps `|| true`. The new leaf is a new PostToolUse group whose matcher covers all tools, separate from the existing `"matcher": "Bash"` / `"matcher": "Write|Edit"` PostToolUse emitter groups. mirror: `test-guard-onfailure.sh` (A) derives the fail-CLOSED set from this file; `test-build-capabilities.sh` (H) compares the blocking-leaf script set (`scripts/guard-finalize-publish.sh,scripts/guard-test-integrity.sh`) to it. pinned by: `loomwright/scripts/test-guard-onfailure.sh`, `loomwright/scripts/test-build-capabilities.sh`, `scripts/check-doc-currency.sh` (`[.hooks[][].hooks[]] | length`).
- **`loomwright/scripts/test-guard-onfailure.sh`** — keep: the leaf set is derived from hooks.json, never restated (`(no restated list)`); the guard-name loops `for g in guard-test-integrity.sh guard-finalize-publish.sh; do` gain `guard-backstop.sh`; (C)'s crash legs and (D)'s inert allow-exits-exactly-0 leg must hold for the backstop's PostToolUse leaf too (an inert PostToolUse payload exits exactly 0 with empty stdout).
- **`loomwright/scripts/build-capabilities.sh`** — keep: one `w <script> <path>` row per hook script's write (`w guard-arm.sh '.supervisor/guard/<session>.json'`); add rows for the manifest/snapshot/latch paths and a `w guard-backstop.sh …` row; regenerate `capabilities.json` with the script, never by hand. pinned by: `loomwright/scripts/test-build-capabilities.sh`, CI `build-capabilities.sh --check`.
- **`loomwright/.claude-plugin/plugin.json`, `.claude-plugin/marketplace.json`** — keep: the description is a summary — update `45 quality gate hooks` in place to the new count, never add a version clause; never hand-edit the `version` fields. pinned by: `scripts/check-doc-currency.sh` (`check_count '[0-9]+ quality gate hooks'`).
- **`loomwright/docs/HOOKS.md`, `loomwright/docs/CORE_CONTRACT.md`** — keep: HOOKS.md does not restate the hook count (`deliberately does not restate the totals`); a new leaf row plus its host-mode table row (`| \`guard-test-integrity.sh\` | redirects (gate) |` is the sibling); CORE_CONTRACT's gate table row form (`| Gate | \`guard-test-integrity.sh\` |`). No bare `file:N` citations (`test-citation-drift.sh`).

## Closed enumerations touched

> Sibling grep at base `614cd28`: `grep -rnF 'guard-arm.sh|hooks.json' --exclude=CHANGELOG.md .` → 1 hit in 1 file; `grep -rnF 'guard-finalize-publish.sh' --exclude=CHANGELOG.md --exclude-dir=.supervisor .` → 90+ hits (closed lists among them below; the rest are prose, fixtures and evidence that name only the finalize guard).

- **`guard-backstop.sh`** as a protected basename (sibling: `guard-arm.sh`) — must be named in:
  - `loomwright/scripts/guard-test-integrity.sh` — the `is_protected_basename` case arm (`guard-test-integrity.sh|guard-arm.sh|hooks.json|host-mode.sh)`) — extend, and MOVE the whole table into `guard-backstop.sh` (AC2, AC24).
- **`guard-backstop.sh`** as a fail-CLOSED blocking hook script (sibling: `guard-finalize-publish.sh`) — must be named in:
  - `loomwright/scripts/test-build-capabilities.sh` — the (H) blocking set literal (`scripts/guard-finalize-publish.sh,scripts/guard-test-integrity.sh`) — extend.
  - `loomwright/scripts/test-guard-onfailure.sh` — both `for g in guard-test-integrity.sh guard-finalize-publish.sh; do` loops — extend.
  - `loomwright/scripts/build-capabilities.sh` — the writes audit table (`w guard-finalize-publish.sh -`) — extend with a `w guard-backstop.sh` row.
  - `loomwright/docs/CORE_CONTRACT.md` — the gate table row and the consuming-seams guards list (`(\`guard-test-integrity.sh\`, \`guard-finalize-publish.sh\`)`) — extend (restating copy, house rule "updated in the SAME change").
  - `loomwright/docs/HOOKS.md` — hook table + host-mode table (`| \`guard-finalize-publish.sh\` | redirects (gate) |`) — extend.
  - `loomwright/docs/vendor-coupling-manifest.json` — per-path allowances (`"loomwright/scripts/guard-finalize-publish.sh": 8,`) — extend with measured rows + reasons for the new scripts; re-measure `guard-arm.sh` / `guard-test-integrity.sh` / tests.
  - `loomwright/scripts/test-host-mode.sh`, `loomwright/docs/supervisor-legacy-phases.md`, `loomwright/agents/supervisor.md`, `loomwright/scripts/fixtures/self-test-weights.tsv`, `docs/evidence/*` — no change: they name the finalize guard's own behavior (publish gate, write-marker), not the set of fail-CLOSED guards; `self-test-weights.tsv` gives an absent test the default weight ("it is never dropped").
- **latch / manifest file kinds in the guard dir** (sibling: `arm-skipped.jsonl`) — the inert count and prune read only `*.json`; new names (`<sid>.manifest`, `<sid>.snapshot/`, `<sid>.latch`) must stay outside that glob — no list to extend, a naming constraint (Touched-file invariants).

## Pin mutations

| Pin | Mutation (one line, applied to the code the pin protects) |
|-----|-------------------------------------------------------------|
| `test-guard-backstop.sh` — deletion leg | in `guard-backstop.sh`'s manifest compare, skip entries whose current state is absent (deletions ignored) → the `rm -rf .husky` leg (#1029/#1031/#1032) goes green-to-red |
| `test-guard-backstop.sh` — new-file leg | in `guard-backstop.sh`, compare only paths present in the arm-time manifest (new protected-basename files ignored) → the "new `jest.config.js` appears" leg goes red |
| `test-guard-backstop.sh` — hooksPath leg | in `guard-backstop.sh`, drop the `core.hooksPath` line from the computed state → the `git config core.hooksPath /dev/null` leg goes red |
| `test-guard-backstop.sh` — opt-out leg | in `guard-backstop.sh`, delete the `LOOMWRIGHT_ALLOW_GATE_CONFIG_EDITS` check → the opted-out edit leg blocks (red) |
| `test-guard-backstop.sh` — latch-consulted leg | in `guard-test-integrity.sh`, delete the call into the backstop latch check → the "latched session's next Bash write is denied" leg goes red |
| `test-guard-backstop.sh` — latch-clears leg | in `guard-backstop.sh`, delete the latch removal on a matching re-hash → the self-clear (d) leg goes red |
| `test-guard-backstop.sh` — digest leg | in `guard-backstop.sh`, skip the marker-digest vs manifest comparison → the "tampered manifest blocks" leg goes red |
| `test-guard-backstop.sh` — one-predicate leg | re-add a copy of `is_protected_basename` (or the fixed-path set) to `guard-test-integrity.sh` and edit only that copy → the one-predicate leg goes red |
| `test-guard-backstop.sh` — worktree leg (AC30) | in `guard-backstop.sh`, re-hash the project dir's toplevel instead of the payload `cwd`'s toplevel → the worktree-side `rm -rf .husky` leg goes red |
| `test-build-capabilities.sh` — (H) blocking set | append `\|\| true` to the new PostToolUse leaf's command in `hooks.json` → (H) reports the blocking set without `guard-backstop.sh` |
| `test-guard-onfailure.sh` — (A) `guard-backstop.sh is in the fail-CLOSED set` | delete `"onFailure": "block"` from the new leaf in `hooks.json` → (A) "fail-CLOSED leaf lacks onFailure block" |
| `test-guard-test-integrity.sh` — (r)/(s) re-pointed | narrow the fixed-path set in `guard-backstop.sh` to `.supervisor/guard` only → `echo x > .husky/pre-commit` allowed (r) stays red-on-mutant |

## Subtask Structure

| # | Title | Acceptance Criteria Subset | Est. Files (modify/create) | Skills | Status |
|---|-------|---------------------------|---------------------------|--------|--------|
| 1 | Backstop core: shared predicate lib, arm-time + per-worktree manifests, PostToolUse re-hash script, latch + escape hatch, tests and mutants | AC1–AC4, AC6 (script side), AC7, AC9, AC11–AC22, AC24, AC29 (suite half), AC30 | 3 modify, 2 create | `skills/quality-checklist/SKILL.md`, `skills/error-handling/SKILL.md` | LAUNCHABLE |
| 2 | Wiring, docs and gates: hooks.json leaf, fixture, HOOKS.md/CORE_CONTRACT, capabilities, vendor-coupling, manifest counts, timings evidence, changelog | AC5, AC6 (wiring), AC8, AC10, AC21 (docs half), AC23, AC25–AC28, AC29 (full run incl. `ci-local.sh --affected`), AC30 (HOOKS.md limit) | 11 modify, 3 create | `skills/ci-cd/SKILL.md`, `skills/quality-checklist/SKILL.md` | BLOCKED (by #1) |

### Subtask Contracts

```yaml
# Subtask 1
provides:
  - {kind: "file", path: "loomwright/scripts/guard-backstop.sh"}
  - {kind: "symbol", path: "loomwright/scripts/guard-backstop.sh", name: "is_protected_basename"}
  - {kind: "file", path: "loomwright/scripts/test-guard-backstop.sh"}
  - {kind: "symbol", path: "loomwright/scripts/guard-arm.sh", name: ".manifest"}
  - {kind: "symbol", path: "loomwright/scripts/guard-test-integrity.sh", name: "guard-backstop.sh"}
requires: []
lanes:
  - "loomwright/scripts/guard-backstop.sh"
  - "loomwright/scripts/test-guard-backstop.sh"
  - "loomwright/scripts/guard-arm.sh"
  - "loomwright/scripts/guard-test-integrity.sh"
  - "loomwright/scripts/test-guard-test-integrity.sh"
external_requires:
  - "jq and git on PATH (already required by the guard)"

# Subtask 2
provides:
  - {kind: "symbol", path: "loomwright/hooks/hooks.json", name: "guard-backstop.sh"}
  - {kind: "file", path: "loomwright/scripts/fixtures/posttooluse-decision-shape-probe.json"}
  - {kind: "symbol", path: "loomwright/docs/HOOKS.md", name: "guard-backstop.sh"}
  - {kind: "file", path: "docs/evidence/structural-guard-backstop.md"}
  - {kind: "symbol", path: "changelog.d/structural-guard-backstop.md", name: "A structural backstop re-hashes the protected files after every tool call"}
  - {kind: "symbol", path: "loomwright/scripts/build-capabilities.sh", name: "w guard-backstop.sh"}
requires:
  - {from: "1", kind: "file", path: "loomwright/scripts/guard-backstop.sh"}
  - {from: "1", kind: "file", path: "loomwright/scripts/test-guard-backstop.sh"}
lanes:
  - "loomwright/hooks/hooks.json"
  - "loomwright/scripts/test-guard-onfailure.sh"
  - "loomwright/scripts/fixtures/posttooluse-decision-shape-probe.json"
  - "loomwright/docs/HOOKS.md"
  - "loomwright/docs/CORE_CONTRACT.md"
  - "loomwright/scripts/build-capabilities.sh"
  - "loomwright/capabilities.json"
  - "loomwright/scripts/test-build-capabilities.sh"
  - "loomwright/docs/vendor-coupling-manifest.json"
  - "loomwright/.claude-plugin/plugin.json"
  - ".claude-plugin/marketplace.json"
  - "docs/evidence/structural-guard-backstop.md"
  - "changelog.d/structural-guard-backstop.md"
external_requires:
  - "Claude Code >= 2.1.295 for onFailure: block (older hosts ignore the key)"
```

## Parallelism Analysis

### Dependency Graph
```
Subtask 1 ──→ Subtask 2
```

### File Overlap Matrix

| Group A | Group B | Overlapping Files | Serialize? |
|---------|---------|-------------------|------------|
| Subtask 1 | Subtask 2 | none (Subtask 2 measures and documents Subtask 1's script) | YES (requires) |

### Batch Plan
- **Batch 1:** Subtask 1
- **Batch 2:** Subtask 2 (after Subtask 1)
- **Recommended workers:** 1
- **Estimated batches:** 2

## Skill References

| Subtask | Skills |
|---------|--------|
| 1 | `skills/quality-checklist/SKILL.md`, `skills/error-handling/SKILL.md` |
| 2 | `skills/ci-cd/SKILL.md`, `skills/quality-checklist/SKILL.md` |

## Risk Assessment

| Risk | Impact | Mitigation |
|------|--------|------------|
| Self-hosting: an armed worker is denied edits to `hooks.json`, `guard-arm.sh`, `guard-test-integrity.sh` (protected basenames) — Feasibility (Phase 2.5) | HIGH | Owner decision: if the test-integrity guard denies an edit, the run stops and reports (worker `outputs_gap` / NEEDS_HUMAN); no opt-out without owner approval. Do not route around the guard |
| A false mismatch latches a live run — Feasibility (Phase 2.5) | HIGH | Self-clearing latch (AC15), read-only allowance (AC13), restore command admitted by the guard itself (AC12), disarm path (AC14); each has a test |
| A PostToolUse leaf on every tool in every project adds a fork per call — Feasibility (Phase 2.5) | MEDIUM | Inert path mirrors the blocklist's: source + `*.json` count, no `jq`, no `git`; measured against the budget (AC8) |
| Mutants in `test-guard-test-integrity.sh` run from a temp dir; once the guard sources `guard-backstop.sh` they fail CLOSED and the controls go vacuous | MEDIUM | `make_mutant` and the python mutants copy `guard-backstop.sh` (and `host-mode.sh` if needed) next to each mutant; assert each mutant still allows a benign command (rc 0) |
| Which tree is hashed: both guard scripts resolve `GUARD_PROJ="${CLAUDE_PROJECT_DIR:-$PWD}"` (the main checkout), while Supervisor workers edit in linked worktrees — a project-dir-only manifest would never see a worker's tamper, and hashing the payload `cwd` against the main manifest would false-latch on untracked files | HIGH | AC30: per-toplevel manifests in the session's guard dir; PreToolUse baselines a new toplevel before its first Bash/Write/Edit call; PostToolUse compares the payload `cwd`'s toplevel against its own manifest; worktree test leg; residual MultiEdit/NotebookEdit-first gap documented |
| 19-file change (14 modify, 5 create) exceeds one worker's context — Feasibility (Phase 2.5) | MEDIUM | `context-bound` split into two ordered subtasks (core, then wiring/docs/gates) |
| In a linked worktree `.git` is a file, so a literal `.git/hooks/**` enumerates nothing | MEDIUM | Resolve the hooks dir via `git rev-parse --git-path hooks` (or `--git-common-dir`) when building the manifest; add a worktree leg to the suite |
| Restore command abuse: it writes protected files | LOW | It only writes the arm-time snapshot bytes (or removes a protected file created since arm); the snapshot is in the guard dir, itself a protected path |
| `onFailure: block` on PostToolUse cannot undo the change (the tool already ran) — Feasibility (Phase 2.5) | MEDIUM | Documented in HOOKS.md; the latch is what makes the failure closed |
| Non-file bypasses (#1028/#1031 `commit -n`, #1052 `eval $(echo git push)`) stay open | LOW | Out of scope by owner decision; shown NOT caught in the suite and listed in HOOKS.md §"Honest limits" |

## Configuration
- **Workers:** 1
- **Mode:** sequential
- **Estimated batches:** 2
- **Base Branch:** main
- **Split reason:** context-bound

## Handoff
```
/supervisor job: .supervisor/jobs/pending/2026-11-30-structural-guard-backstop.md
```

## Previous run (session 2a441501, stopped before Phase 3 — kept for history)
- **Status:** failed — stopped before Phase 3 (no worker, no edits, no commits, no PR)
- **Error:** guard_self_edit_denied
- **Why:** the session's test-integrity guard is armed and `LOOMWRIGHT_ALLOW_GATE_CONFIG_EDITS` is unset in the launch environment. A direct probe of the installed guard (`guard-test-integrity.sh`, an Edit payload per file) returned rc=2 (deny) for `loomwright/scripts/guard-arm.sh`, `loomwright/scripts/guard-test-integrity.sh` and `loomwright/hooks/hooks.json` — all three in this brief's lanes — and rc=0 for the new `guard-backstop.sh`. The owner was asked and chose "stop and report now", per the brief's Risk row (no opt-out without owner approval; the request goes to Tony).
- **Pre-flight:** CLEAR (base_tip 614cd28 == brief base, churn_since_brief=0, 0 open PRs).
- **Branch:** `feature/structural-guard-backstop` created at 614cd28 with no commits.
- **To re-run:** launch the session with `LOOMWRIGHT_ALLOW_GATE_CONFIG_EDITS=1` in its environment (owner approval required), move this brief back to `pending/`, then `/supervisor job:` it.
- heal_loop_ran: false

## Outcome
- **Status:** completed_with_escalation
- **Completed:** 2026-11-30T12:55:00Z
- **PR:** https://github.com/vikashruhilgit/loomwright/pull/1056
- **Branch:** feature/structural-guard-backstop
- **Files changed:** 21
- **Heal loop ran:** true
- **Heal decision:** ESCALATED
- **Heal reason:** needs_human
- **Heal iterations:** 1
- **Heal remaining issues:** 4
- **Red team advisory:** disabled
- **Until-mergeable dispatched:** false
- **Test guard:** armed
- **Summary:** This run is the owner-approved re-run with LOOMWRIGHT_ALLOW_GATE_CONFIG_EDITS=1. Subtask 1 (8b3b30e) built guard-backstop.sh, which holds the one protected-path predicate, the per-toplevel manifests and snapshot, the PostToolUse re-hash, and block + latch + restore. It also wired that script into guard-arm.sh and guard-test-integrity.sh. Subtask 2 (99f42d6, 1e99f86) added the hooks.json leaf, the docs, the gates, the timing and live-run evidence, and the changelog fragment (no version bump). Heal fix 1 (6e950b1) fixed four findings: the drain latching on the OTEL settings file, the hand-run re-baseline (now also needs a <sid>.optout record), the opt-out ordering, and the copied session-id check. The re-review escalated on four items. Two need owner rulings: the whole-session latch caused by tool-written hashed paths (.husky/_ and settings.local.json), and AC13 narrowed to `git diff/log --no-ext-diff --no-textconv`. Two are unfixed at the fix floor: a HIGH where quoted or brace-expanded flags bypass the latched read-only check, and a MEDIUM where the HOOKS.md limit (10) does not mention clean/process filters. Ground truth 2/2 pass; rules_audit clean. Required ci was pending when last read.

## Not verified
- **hooks.json PostToolUse leaf firing in a live Claude Code session** — Subtask 2 adds the leaf; here the script was driven with payloads only (subtask 1)
- **loomwright/docs/HOOKS.md predicate-home rows** — HOOKS.md is subtask 2's lane (subtask 1)
- **AC31 live headless latch + recovery transcript** — owned by subtask 2 (subtask 1)
- **review-drain dispatcher latch from the settings.local.json written by set-otel** — inferred from the code plus the live demo; no real drain run (subtask 2)
- **GitHub required ci check** — not pushed per instructions (subtask 2)
- **CAPABILITY_BASELINE.json and CLAUDE.md fail-CLOSED prose** — outside my lanes; not updated (subtask 2)
