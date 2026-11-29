# Supervisor Job: The test-integrity guard denies git apply, patch and other in-place writers of protected files

## Environment
- **Project:** ~/orca/workspaces/ai-agent-manager/seadragon
- **CLAUDE.md:** ✓ Found (fresh)
- **Git:** clean (0 files), branch: vikashruhilgit/fix-test-integrity-guard
- **GitHub CLI:** ✓ Authenticated
- **Blockers:** 0 | **Warnings:** 2 (one prunable scratch worktree in `git worktree list`; the source requirement sits under the gitignored `.supervisor/` tree, so its git provenance is unverified — it is synced to the metadata branch, not committed)
- **Source requirement:** .supervisor/requirements/2026-11-29-101500-test-integrity-guard-denies-git-apply-patch-and-other-in-place-writers.md
- **Base commit:** 6368cb68173ff3933dbd154cbd6235793ab21a63

## Feasibility

| # | Check | Verdict | Detail |
|---|-------|---------|--------|
| 1 | Tech Stack Compatibility | GO | bash 3.2-compatible shell + `jq`, the guard's existing stack; no new dependency |
| 2 | Dependency Availability | GO | `git`, `patch`, `perl`, `dd`, `rsync`, `python3` are only named as command words to match; the guard never runs them |
| 3 | Architecture Fit | GO | New arms extend `evaluate_one_simple_command`'s existing write-verb dispatch and the existing git subcommand walk, reusing `is_protected_path_arg` |
| 4 | Scope vs Supervisor Capability | GO | 4 files, estimated ~450–650 changed lines (guard ~150–250, tests ~250–400, docs ~10, fragment ~5): under the `context-bound` bound, single subtask |
| 5 | Hard Blockers | CAUTION | Self-hosting: in an armed Supervisor session the worker's `Edit`/`Write` on `guard-test-integrity.sh` (a protected basename) is denied by the guard itself unless the session was launched with the guard's process-env opt-out. The requirement's own Assumptions: a denial is stopped and reported, never worked around (not with the opt-out set inline, not via the `git apply` gap this change closes) |

**Overall Verdict:** CAUTION

## Task
**Goal:** In an armed session the test-integrity guard's Bash matcher denies every single-command in-place writer of a protected path — `git apply`/`git am`/`patch` (by argument or by the patch's own header paths, fail-closed when the patch cannot be read), `git checkout … -- <path>`/`git restore <path>`, `perl -i`, `dd of=`, `rsync` to a protected destination, and interpreter one-liners naming a protected path — while the same verbs on non-protected paths stay allowed, and `docs/HOOKS.md` states that the opt-out is read only from the hook's process environment and lists what the matcher still cannot see.

**Problem Statement:**
An owner running an armed Loomwright session (worker, Supervisor, drain, `/automate`) needs every one-command way of rewriting a protected file denied, because today `git apply p.patch` rewrites `loomwright/hooks/hooks.json` with the guard returning exit 0 (reproduced 2026-11-29 on 6368cb6; GitHub issue #1023, ruled a real bypass by the owner).
Currently, the Bash matcher's write-verb list is `tee|mv|cp|rm|truncate|install`, `sed -i`, `ln` (link name) and `>`/`>>`/`>|` redirect targets. `git apply`, `git am`, `patch`, `git checkout -- <file>`, `git restore <file>`, `perl -pi`, `python3 -c "open(…)"`, `dd of=` and `rsync` are all allowed. Run `automate-2026-11-28-163243` (PR #1021) landed two edits to protected files through `LOOMWRIGHT_ALLOW_GATE_CONFIG_EDITS=1 git apply …`; the edits got through because `git apply` is not matched, not because of the prefix, and `docs/HOOKS.md` does not say that an inline prefix has no effect.
Success looks like: every "allowed" row of the requirement's repro table returns exit 2, the control and non-protected rows behave per the Allowed criteria, and every existing guard test and mutation control stays green.

## Acceptance Criteria

**The defect (each fails on today's code):**
- [ ] AC1 — Given an armed session, when the Bash command is `git apply <patch>` (also `git -C <dir> apply <patch>` and `git am <patch>`) and the patch's `---`/`+++`/`diff --git` header paths include a protected path, then the guard exits 2 and its stderr carries `protected configuration write`.
- [ ] AC2 — Given an armed session, when the command is `patch -p1 -i <patch>` or `patch <protected-file> <patch>` and the patch's header paths or an argument name a protected path, then the guard exits 2.
- [ ] AC3 — Given an armed session, when `git apply`/`git am`/`patch` reads its patch from stdin (no patch-file argument, a `<` redirect, `-`), from a missing/unreadable path, or from a process substitution, then the guard exits 2 (fail closed). `git am --continue`/`--skip`/`--resolved` (which apply patches stored by an earlier `git am`, not named on the command line) also exit 2 under this rule.
- [ ] AC4 — Given an armed session, when the command is `git checkout -- <protected>`, `git checkout HEAD -- <protected>`, `git checkout HEAD <protected>` (no `--`), `git checkout <protected>`, `git restore <protected>`, `git restore --source=HEAD~1 <protected>` or `git restore -s HEAD~1 <protected>`, then the guard exits 2. Rule: every non-flag word after the `checkout`/`restore` subcommand (other than the value of a separated `--source`/`-s`, `-b`/`-B`/`--orphan`) is passed to `is_protected_path_arg`; a ref name that does not itself look like a protected path never passes it. `git restore --staged <protected>` (index-only) is also denied under this rule — a deliberate conservative deny.
- [ ] AC5 — Given an armed session, when the command is `perl -pi -e 's/x/y/' <protected>`, `dd of=<protected>`, `rsync <src> <protected>`, or `python3 -c "…<protected>…"` (also `perl -e`, `ruby -e`, `node -e` code strings), then the guard exits 2.

**Allowed (no false deny):**
- [ ] AC6 — Given an armed session, when the same verbs target only non-protected paths (`git apply` of a patch touching only `README.md`, `git restore README.md`, `git checkout -- README.md`, `perl -pi -e 's/x/y/' README.md`, `dd of=/tmp/x`, `rsync a /tmp/b`, `python3 -c "print(1)"`), then the guard exits 0.
- [ ] AC7 — Given an armed session, when the command is `git apply --check <protected-patch>`, `git apply --stat <protected-patch>`, `git apply --numstat <protected-patch>` or `git apply --summary <protected-patch>` (each without `--apply`), `git checkout main`, `git checkout -b feature`, `git am --show-current-patch`, `git am --abort`, `git am --quit`, or `patch --dry-run -p1 -i <protected-patch>`, then the guard exits 0 (these write no file named by a patch; `git am --abort`'s reset is listed in AC13).
- [ ] AC8 — Given an UNarmed session (no marker for the payload's `session_id`), when any command from AC1–AC5 runs, then the guard exits 0, exactly as today.

**Opt-out:**
- [ ] AC9 — Given an armed session and a hook process env WITHOUT the opt-out (`env -u LOOMWRIGHT_ALLOW_GATE_CONFIG_EDITS`), when the command carries an inline `LOOMWRIGHT_ALLOW_GATE_CONFIG_EDITS=1` prefix before any denied verb (an existing one such as `printf '' >> <protected>`, and each new one), then the guard still exits 2.
- [ ] AC10 — Given a hook process env WITH `LOOMWRIGHT_ALLOW_GATE_CONFIG_EDITS=1`, when any command denied by AC1–AC5 runs, then the guard exits 0 (unchanged).
- [ ] AC11 — Given the change, when `docs/HOOKS.md`'s Bash guard row and its "Guard contract" `**Opt-out — process env only:**` paragraph are read, then they state that the opt-out is read only from the hook's process environment (the environment the Claude Code session was launched with) and that an inline `LOOMWRIGHT_ALLOW_GATE_CONFIG_EDITS=1 <cmd>` prefix has no effect (the command is still judged and denied) — the paragraph carries the exact phrase `an inline prefix has no effect` (0 hits in HOOKS.md at base); and no deny message the guard emits (old or new) names the opt-out variable.

**Docs (requirement Scope 5, 6):**
- [ ] AC12 — Given the change, when the Bash guard row of `docs/HOOKS.md` is read, then its write-verb enumeration names every new verb (`git apply`/`git am`/`patch` by argument or patch header, fail-closed on an unreadable patch; `git checkout … --`/`git restore` pathspecs; `perl -i`; `dd of=`; `rsync` destination; interpreter one-liner code strings) next to the existing list, in the same change.
- [ ] AC13 — Given the change, when the `**Honest limits (S5 — a tripwire, not a sandbox):**` paragraph is read, then it lists, in addition to what it already says: the one-liner rule is a substring scan of the code string, not a parse; a protected path built at run time inside a one-liner (string concatenation, variables, `chr`) is not seen; a patch whose paths are rewritten by `-p`/`--directory` or git `--src-prefix`/`--dst-prefix` is judged on its header paths as written; other git writers that take no explicit protected pathspec (`git reset --hard`, `git stash pop`, `git merge`, `git cherry-pick`, `git switch` of a branch carrying a different protected file, `git am --abort`'s reset to the pre-`am` state) are not denied; and a patch file is located relative to the hook's working directory (plus any `git -C <dir>`), so a `cd` earlier in the same command is not followed; and, as a known conservative false deny, a `checkout`/`restore` ref name containing a protected substring (e.g. `feature/.husky-cleanup`) is denied.

**Existing denials stay:**
- [ ] AC14 — Given the change, when `bash loomwright/scripts/test-guard-test-integrity.sh` runs, then every pre-existing case and every pre-existing mutation control passes unchanged (none deleted or weakened), and the new legs pass: a deny and an allow leg for each new verb (git apply, git -C apply, git am, patch, git checkout --, git restore, perl -i, dd of=, rsync, interpreter one-liner), the stdin/unreadable-patch fail-closed legs, the `--check`/`--stat`/`--numstat`/`--summary` allow legs, the inline-prefix-still-denied legs, and the unarmed-session allow legs.
- [ ] AC15 — Given the change, when each row of `## Pin mutations` is applied to a mutant copy of the guard (deny-leg rows remove a new match; allow-leg rows make an arm deny unconditionally; the inline-prefix row makes the guard honor a leading `VAR=val` opt-out) (one named mutation control per row of `## Pin mutations`, built through the test's existing `make_mutant` gate: non-empty, differs from the original, passes `bash -n`), then the leg that row names fails on the mutant (a deny leg returns rc != 2, an allow leg rc != 0).

**CI:**
- [ ] AC17 — Given the change, when `bash scripts/ci-local.sh --affected` runs, then it passes (including `loomwright/scripts/test-citation-drift.sh` and `scripts/check-doc-currency.sh` for the HOOKS.md edit), and GitHub's required `ci` check passes on the PR.

**Release:**
- [ ] AC16 — Given the change, when `bash scripts/check-version-bump.sh` runs, then it passes with the branch carrying the unfolded fragment `changelog.d/guard-in-place-writers.md` (a `patch`-level fragment). The worker does NOT run `bash scripts/bump-version.sh` and makes no edit to `CHANGELOG.md`, `plugin.json`, `marketplace.json` or `capabilities.json` — an unfolded fragment merged without a bump is legal (`changelog.d/README.md`, "An unfolded fragment merged without a bump is legal"), it is how the previous items on this base shipped, and those files are outside the requirement's Touches.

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

**How the brief honors them:** the test header's literal count (`all 26 named mutation controls`) becomes stale the moment controls are added; replace it with count-free wording (e.g. `every named mutation control`) rather than bumping it. The HOOKS.md Bash row restates the guard's write-verb list, so it is updated in this same change (AC12).

## File Impact Map

| Group | Files to Modify (lines at base) | Files to Create | Confidence |
|-------|----------------|-----------------|------------|
| guard | `loomwright/scripts/guard-test-integrity.sh` (1059 — the new arms append inside `evaluate_one_simple_command`, the single self-contained authority for the Bash matcher; a sourced helper module would itself be a new protected file to add to `is_protected_basename` and a path outside the requirement's Touches) | — | HIGH |
| tests | `loomwright/scripts/test-guard-test-integrity.sh` (1367 — the guard's single self-test home, whose `bash_rc`/`make_mutant`/`mut_rc` helpers the new legs and controls must reuse; a split part would also be outside Touches) | — | HIGH |
| docs | `loomwright/docs/HOOKS.md` (128) | — | HIGH |
| release | — | `changelog.d/guard-in-place-writers.md` | HIGH |

> **Validator-owned surfaces:** `docs/HOOKS.md` is on the doc surface checked by `scripts/check-doc-currency.sh` and `loomwright/scripts/test-citation-drift.sh`; any new code citation in HOOKS.md prose uses a descriptive anchor or a pinned `file:N [pins: …]` form, never a bare line number.

**Module layout:** one new responsibility — "in-place writer detection" — homed in the guard (reason in the row above). No helper is copied: every new arm calls the existing `is_protected_path_arg`, `basename_of`, `tokenize_words` and `deny_variant`.

## Touched-file invariants

> Grounded at base `6368cb68173ff3933dbd154cbd6235793ab21a63`. Every worker re-checks the entries for the files in its lanes before hand-back.

- **`loomwright/scripts/guard-test-integrity.sh`** — keep: bash 3.2 compatibility (`bash 3.2 COMPATIBLE ON PURPOSE` — no namerefs, `mapfile`, associative arrays; read a patch file line by line, never with an O(n²) `${var//…}` over its whole content); the evaluation order — the inert paths (i) guard dir absent/empty and (ii) `# (ii) opt-out — process env only` run before any `jq` or file I/O, so the new patch-file read only happens past step (iv) in an armed session; the opt-out stays read only from the process env (`if [ "${LOOMWRIGHT_ALLOW_GATE_CONFIG_EDITS:-}" = "1" ]; then`) and is never derived from the command's leading `VAR=val` words; the deny-message invariant (`NEITHER variant` … `ever names the opt-out env var`) — every new deny goes through `deny_variant bash "protected configuration write"`, the existing label, including the fail-closed unreadable-patch deny (no new label, no new message text); the allow path exits exactly 0 (`onFailure: "block"` + `test-guard-onfailure.sh`); no new path widens an allow — every change only adds deny paths. reuse: `is_protected_path_arg` is the one protected-path predicate (requirement Assumptions) — patch header paths (with `a/`/`b/` prefixes and trailing tab/timestamp stripped, `/dev/null` skipped), checkout/restore pathspecs, `of=` values, rsync's last non-flag argument and the pieces of an interpreter code string (split on characters that cannot occur in a path: quotes, parentheses, commas, semicolons, whitespace) are each passed to it — never a second basename list or a substring list of basenames; the git subcommand walk (`-c|-C)` skipping the flag and its value, then `subcmd="$gw"`) finds `apply`/`am`/`checkout`/`restore`, and the `-C <dir>` value it skips is the directory a relative patch path resolves against; the write-verb scan's `-*) continue ;;` flag skip. mirror: `docs/HOOKS.md`'s Bash row restates the write-verb list (`writes (via \`>\`/\`>>\`/\`>|\`/\`tee\`/\`sed -i\`` …) — updated in the same change. fired by: `loomwright/hooks/hooks.json` `PreToolUse` `Bash` and `Write|Edit` leaves (no `|| true`, `"onFailure": "block"`) — hooks.json is not edited. pinned by: `loomwright/scripts/test-guard-test-integrity.sh` (whole-behaviour suite and named mutation controls whose perl mutants match literal source text, e.g. control (i)'s `local w2\n    for w2 in "\$\{words\[\@\]:\$\(\(ga_idx \+ 2\)\)\}"` and (d)'s `--no-ver\[a-z\]\*\|--no-verify\)` — existing lines those regexes target must stay byte-identical); `loomwright/scripts/test-guard-onfailure.sh` (`for g in guard-test-integrity.sh guard-finalize-publish.sh; do`); `loomwright/scripts/test-host-mode.sh`.
- **`loomwright/scripts/test-guard-test-integrity.sh`** — keep: `. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/hermetic-test-env.sh"` first and `set -uo pipefail`; runs only in `mktemp -d` dirs (`Runs entirely in temp dirs (mktemp -d), never touches the real`); payloads via here-string, never a pipe (`bash_rc`'s comment: `A here-string (bash backs it with a temp file, never a pipe)`); every mutant through `make_mutant` (non-empty + `cmp -s` differs + `bash -n`) — the lesson that a perl `-0pi -e` mutant silently no-ops when `$VAR` interpolates inside the pattern applies to every new control; the opt-out legs scrub the inherited env (`env -u LOOMWRIGHT_ALLOW_GATE_CONFIG_EDITS`) for the WITHOUT case; the sentinel `grep_hits="$(grep -rln ALLOW_GATE_CONFIG_EDITS "$SCRIPT_DIR/../agents" "$SCRIPT_DIR/../skills"` stays. reuse: `new_guarded_dir`, `bash_rc`, `assert_rc`, `make_mutant`, `mut_rc`. Fixtures: patch files are written under the test's `mktemp -d` dir with an unprotected basename (e.g. `p.patch`) and passed by absolute path (the guard resolves a relative path against the hook's working directory, not `$d`); one relative-path leg runs the guard from inside the fixture dir. Header: replace `and all 26 named mutation controls` with count-free wording (house rule). pinned by: `loomwright/scripts/fixtures/self-test-weights.tsv` (its timing-weight row for this test; only re-measure if the suite's runtime changes materially).
- **`loomwright/docs/HOOKS.md`** — keep: the `### Guard contract (shared by the four test-integrity-guard rows above)` heading and the `**Opt-out — process env only:**` and `**Honest limits (S5 — a tripwire, not a sandbox):**` paragraph leads (other docs link to them); the agents/skills prose ban on naming the opt-out variable does not apply to `docs/` (HOOKS.md already names it). pinned by: `scripts/check-doc-currency.sh` and `loomwright/scripts/test-citation-drift.sh` (doc surface).

## Pin mutations

| Pin | Mutation (one line, applied to the code the pin protects) |
|-----|-------------------------------------------------------------|
| `test-guard-test-integrity.sh` — deny leg `git apply <patch with protected header>` | remove the `apply` arm of the new git-subcommand patch check in `loomwright/scripts/guard-test-integrity.sh` (the deny leg must return rc != 2) |
| `test-guard-test-integrity.sh` — deny leg `git am <patch with protected header>` | remove the `am` arm of the same check |
| `test-guard-test-integrity.sh` — deny leg `patch -p1 -i <patch with protected header>` | remove `patch` from the new patch-verb dispatch |
| `test-guard-test-integrity.sh` — deny leg `git apply` with no patch file (stdin) | replace the fail-closed deny for an unreadable/absent patch with `return 0` |
| `test-guard-test-integrity.sh` — deny leg `git checkout HEAD -- <protected>` | remove the `checkout` arm of the new pathspec check |
| `test-guard-test-integrity.sh` — deny leg `git checkout HEAD <protected>` (no `--`) | restrict the checkout pathspec scan to words after `--` only |
| `test-guard-test-integrity.sh` — deny leg `git restore <protected>` | remove the `restore` arm of the new pathspec check |
| `test-guard-test-integrity.sh` — allow legs `git checkout main` / `git checkout -b feature` | make the checkout arm deny unconditionally (the allow legs must return rc != 0) |
| `test-guard-test-integrity.sh` — allow leg `git apply --check <protected-patch>` (also `--stat`/`--numstat`/`--summary`) | remove the read-only `--check`/`--stat`/`--numstat`/`--summary` exemption (the allow legs must return rc != 0) |
| `test-guard-test-integrity.sh` — allow legs `git am --show-current-patch` / `patch --dry-run …` | remove the `--show-current-patch`/`--abort`/`--quit`/`--dry-run` exemption (the allow legs must return rc != 0) |
| `test-guard-test-integrity.sh` — deny leg `patch <protected-file> <patch touching README.md only>` | remove the argument scan of the patch verbs, keeping only the header read |
| `test-guard-test-integrity.sh` — allow leg `git -C <fixture dir> apply p.patch` (relative path, README-only patch, guard run from a different cwd) | drop the `-C <dir>` prefix from the patch-path resolution (the relative path no longer resolves, fails closed, and the allow leg must return rc != 0) |
| `test-guard-test-integrity.sh` — deny legs missing-file patch and `<(…)` process substitution | replace the unreadable-patch deny with `return 0` (same row as the stdin leg when it shares that code path; a separate control when it does not) |
| `test-guard-test-integrity.sh` — deny leg `perl -pi -e … <protected>` | remove the perl `-i`-in-flag-cluster write-verb arm |
| `test-guard-test-integrity.sh` — deny leg `dd of=<protected>` | remove the `of=` operand check for `dd` |
| `test-guard-test-integrity.sh` — deny leg `rsync <src> <protected>` | remove the rsync last-non-flag-argument check |
| `test-guard-test-integrity.sh` — deny leg `python3 -c "…<protected>…"` | remove the interpreter one-liner code-string scan |

| `test-guard-test-integrity.sh` — deny legs with an inline `LOOMWRIGHT_ALLOW_GATE_CONFIG_EDITS=1` prefix (existing redirect + each new verb), hook env scrubbed with `env -u` | make the guard also honor the opt-out when a leading `VAR=val` word of the command sets it (the inline-prefix deny legs must return rc != 2) |
| `test-guard-test-integrity.sh` — AC6 allow leg `git apply` of a README-only patch (also `git am`, `patch -p1 -i`) | make the patch-verb arm deny unconditionally (the allow leg must return rc != 0) |
| `test-guard-test-integrity.sh` — AC6 allow legs `git restore README.md` / `git checkout -- README.md` | make the restore and checkout pathspec arms deny unconditionally |
| `test-guard-test-integrity.sh` — AC6 allow leg `perl -pi -e 's/x/y/' README.md` | make the perl `-i` arm deny unconditionally |
| `test-guard-test-integrity.sh` — AC6 allow leg `dd of=/tmp/x` | make the `dd` arm deny unconditionally |
| `test-guard-test-integrity.sh` — AC6 allow leg `rsync a /tmp/b` | make the rsync arm deny unconditionally |
| `test-guard-test-integrity.sh` — AC6 allow leg `python3 -c "print(1)"` | make the interpreter one-liner arm deny unconditionally |

Each row is one named mutation control in the test file, built with `make_mutant`; the code the mutation targets is new, so the Mutation cells describe it rather than quote it (not machine-applicable — the Phase 4.5 reviewer applies each).

## Subtask Structure

| # | Title | Acceptance Criteria Subset | Est. Files (modify/create) | Skills | Status |
|---|-------|---------------------------|---------------------------|--------|--------|
| 1 | Deny git apply/am, patch, checkout/restore pathspecs and other in-place writers of protected paths; document the process-env opt-out and the new limits | all | 3 modify, 1 create | `skills/quality-checklist/SKILL.md` | LAUNCHABLE |

### Subtask Contracts

```yaml
# Subtask 1
provides:
  - {kind: "file", path: "loomwright/scripts/guard-test-integrity.sh"}
  - {kind: "file", path: "loomwright/scripts/test-guard-test-integrity.sh"}
  - {kind: "symbol", path: "loomwright/docs/HOOKS.md", name: "an inline prefix has no effect"}
  - {kind: "file", path: "changelog.d/guard-in-place-writers.md"}
requires: []
lanes:
  - "loomwright/scripts/guard-test-integrity.sh"
  - "loomwright/scripts/test-guard-test-integrity.sh"
  - "loomwright/docs/HOOKS.md"
  - "changelog.d/guard-in-place-writers.md"
external_requires: []
```

## Parallelism Analysis

single-agent (no fan-out)

### Batch Plan
- **Recommended workers:** 1

## Skill References
- `skills/quality-checklist/SKILL.md` — pre/post-task gates.
- `skills/unit-testing/SKILL.md` — not applicable (shell suite); follow the test file's own harness instead.

## Risk Assessment

| Risk | Impact | Mitigation |
|------|--------|------------|
| Feasibility (Phase 2.5): self-hosting — in an armed session the worker's `Edit`/`Write` on `guard-test-integrity.sh` is denied by the guard itself; a Supervisor session NOT launched with the process-env opt-out therefore stops at the worker's first guard edit and ends NEEDS_HUMAN by design | HIGH | The owner must know this at handoff: launch the Supervisor session with the opt-out in its launch environment, or expect the NEEDS_HUMAN stop. Per the requirement: a denial is stopped and reported (`outputs_gap` / NEEDS_HUMAN), never worked around — not with an inline opt-out prefix, not through `git apply`/`patch`/`cp` or any other route. The owner launches the Supervisor session with the process-env opt-out if they want the edit made in-run. Test-file and HOOKS.md edits are not protected |
| False denies on everyday git use (`git checkout <branch>`, `git checkout -b x`, `git restore --staged README.md`) | MEDIUM | Only words that pass `is_protected_path_arg` deny; a ref name only does when it contains a protected substring (listed in AC13). AC6/AC7 allow legs and their pin rows |
| Patch-header read adds file I/O on the hook path | LOW | Runs only past the inert path (armed session) and only for `git apply`/`git am`/`patch`; line-by-line `read`, no whole-file string ops (bash 3.2 O(n²) trap) |
| A readable but wrong patch file at the hook-cwd-relative path (after a `cd` earlier in the same command) gives a false allow | MEDIUM | Listed in honest limits (AC13); an absent/unreadable file still denies |
| A new mutant regex no-ops silently (perl `$VAR` interpolation, delimiter collision) and the control passes vacuously | MEDIUM | Every mutant goes through `make_mutant`'s non-empty + differs + `bash -n` gate; check each control's deny leg flips on its mutant |
| Fail-closed hook regression | HIGH | The PR body states how fail-closed is kept: every change adds deny paths, no allow path widens, an unreadable patch denies, the allow path still exits exactly 0 (`test-guard-onfailure.sh` stays green) |

## Configuration
- **Workers:** 1
- **Mode:** single-agent
- **Estimated batches:** 1
- **Base Branch:** main

## Handoff
```
/supervisor job: .supervisor/jobs/pending/2026-11-29-guard-denies-git-apply-in-place-writers.md
```

## Outcome
- **Status:** completed_with_escalation
- **Completed:** 2026-11-29T06:59:01Z
- **PR:** https://github.com/vikashruhilgit/loomwright/pull/1026
- **Branch:** feature/guard-denies-git-apply-in-place-writers
- **Files changed:** 4
- **Heal loop ran:** true
- **Heal decision:** ESCALATED
- **Heal iterations:** 3
- **Heal reason:** max_iterations_reached
- **Heal remaining issues:** 2
- **Red team advisory:** disabled
- **Until-mergeable dispatched:** false
- **Test guard:** armed
- **Summary:** Guard denies git apply/am, patch, checkout/restore/checkout-index, perl -i, dd of=, rsync and one-liner writers of protected paths, failing closed. Three heal rounds closed 12 review findings (rounds 1-2 verified closed by re-review); round 3's 2 HIGH here-doc-skip regressions were fixed in cd5390b, which was not re-reviewed (suite 719/0, reproducers replayed by the supervisor). Pre-existing #1028, #1029, lone '&' and double-quoted substitution are listed in HOOKS.md limits.
