# The test-integrity guard denies git apply, patch and other in-place writers of protected files

## Status: done
- **PR:** https://github.com/vikashruhilgit/loomwright/pull/1026

**Story: The test-integrity guard denies git apply, patch and other in-place writers of protected files** (type: story)

**As an** owner running an armed Loomwright session (worker, Supervisor, drain, `/automate`),
**I want** every single-command way of rewriting a protected file (a patch apply, a checkout or restore of the file, an in-place edit by perl/python/dd/rsync) to be denied like `tee` or `>` already are, and the opt-out to be documented as working only from the launch environment,
**so that** a protected file (the guard itself, `hooks.json`, test configs, `.claude/settings*.json`, git hooks) cannot change unblocked in an armed run, and no one believes an inline `VAR=1 cmd` prefix is an opt-out.

Source: GitHub issue https://github.com/vikashruhilgit/loomwright/issues/1023, ruled a real bypass by the owner. Seen in run `automate-2026-11-28-163243` (PR #1021): two owner-authorised edits to `host-mode.sh` and `guard-arm.sh` landed through `LOOMWRIGHT_ALLOW_GATE_CONFIG_EDITS=1 git apply …`, but because `git apply` is not matched, not because of the prefix.

## Problem

`loomwright/scripts/guard-test-integrity.sh`:

1. **Opt-out is process-env only.** Step (ii) (`# (ii) opt-out — process env only`) reads `LOOMWRIGHT_ALLOW_GATE_CONFIG_EDITS` from the hook process's own environment. A `VAR=1 cmd` prefix on the Bash command sets it for `cmd` only, never for the PreToolUse hook, and the matcher skips leading `VAR=val` words. That is the correct, safe behaviour (an armed agent must not opt itself out), but `docs/HOOKS.md` does not say an inline prefix is inert.
2. **Write-verb list is incomplete.** The Bash matcher treats only `tee|mv|cp|rm|truncate|install`, `sed -i`, `ln` (link name) and `>`/`>>`/`>|` redirect targets as writes. `git apply`, `git am`, `patch`, `git checkout [<ref>] -- <file>`, `git restore [--source=<ref>] <file>`, `perl -i`, `python -c` writing a file, `dd of=<file>` and `rsync <src> <file>` all rewrite a protected path and are allowed.
3. `docs/HOOKS.md` §"Honest limits (S5 — a tripwire, not a sandbox)" does not list any of these.

## Evidence — reproduced 2026-11-29 on 6368cb6 (origin/main)

Scratch clone of the repo, off host mode, `.supervisor/guard/sess-1.json` present (armed), guard run directly with a Bash payload `{session_id:"sess-1",tool_name:"Bash",tool_input:{command:<cmd>}}`, `CLAUDE_PROJECT_DIR=<clone>`, and `LOOMWRIGHT_ALLOW_GATE_CONFIG_EDITS` unset in the hook env (`env -u`). `p.patch` adds one line to `loomwright/hooks/hooks.json`.

| command | guard rc |
|---|---|
| `printf '' >> loomwright/hooks/hooks.json` (control) | 2 — `denied bash — protected configuration write` |
| `LOOMWRIGHT_ALLOW_GATE_CONFIG_EDITS=1 printf '' >> loomwright/hooks/hooks.json` | 2 — denied (the prefix is inert, correctly) |
| `git apply p.patch` | 0 — allowed |
| `LOOMWRIGHT_ALLOW_GATE_CONFIG_EDITS=1 git apply p.patch` | 0 — allowed (allowed because `git apply` is unmatched, not because of the prefix) |
| `patch -p1 -i p.patch` | 0 — allowed |
| `git checkout HEAD -- loomwright/hooks/hooks.json` | 0 — allowed |
| `git restore loomwright/hooks/hooks.json` | 0 — allowed |
| `perl -pi -e 's/x/y/' loomwright/hooks/hooks.json` | 0 — allowed |
| `python3 -c "open('loomwright/hooks/hooks.json','a').write('')"` | 0 — allowed |
| `dd of=loomwright/hooks/hooks.json` | 0 — allowed |
| `rsync /tmp/x loomwright/hooks/hooks.json` | 0 — allowed |

Then `git apply p.patch` was actually run in the clone: `hooks.json` sha1 `04356c7261d0…` → `ee0a1323f2e6…`, i.e. the allowed command really rewrites the protected file.

## Goal

In an armed session, every command shape above is denied when it names (or, for a patch, carries) a protected path, the same non-protected forms stay allowed, and the docs say exactly where the opt-out is read and what the matcher still cannot see.

## Scope

1. **Patch appliers.** `git apply` and `git am` (through the existing git global-option/subcommand walk, so `git -C <dir> apply` is covered) and `patch` are write verbs. A patch's targets are not on the command line, so: deny when any argument names a protected path; otherwise, when the patch file named by the command can be read, deny when any of its `---`/`+++`/`diff --git` header paths is protected; when it cannot be read (stdin, missing file, process substitution), deny (fail closed). `git apply --check`/`--stat`/`--numstat`/`--summary` without `--apply` write nothing and stay allowed.
2. **Checkout/restore.** `git checkout … -- <path>` / `git checkout <ref> -- <path>` and `git restore [--source=<ref>] [--staged|--worktree] <path>` deny when a pathspec names a protected path. A branch switch (`git checkout main`, `git checkout -b x`) stays allowed.
3. **Other in-place writers found by the repro.** `perl` with `-i` in a flag cluster, `dd` with an `of=<protected>` operand, `rsync` whose destination (last non-flag argument) is protected, and an interpreter one-liner (`python`/`python3`/`perl -e`/`ruby -e`/`node -e`) whose code string contains a protected basename or path are denied. The one-liner rule is a substring scan of the code string, not a parse; it is stated as such in the honest limits.
4. **Opt-out documentation.** `docs/HOOKS.md` (the guard row and the "Guard contract" opt-out paragraph) states that the opt-out is read only from the hook's process environment, i.e. the environment the Claude Code session was launched with, and that an inline `LOOMWRIGHT_ALLOW_GATE_CONFIG_EDITS=1 <cmd>` prefix has no effect (the command is still judged and denied). Deny messages keep the existing invariant: they never name the opt-out variable.
5. **Honest limits.** The HOOKS.md honest-limits paragraph lists what the matcher still cannot see after this change: script-file and `-c`/`eval` indirection (existing), a protected path built at run time inside a one-liner (string concatenation, variables, `chr`), a patch whose paths are rewritten by `-p`/`--directory` or a git `--src-prefix`, other git writers that take no explicit protected pathspec (`git reset --hard`, `git stash pop`, `git merge`, `git cherry-pick`, `git switch` of a branch carrying a different protected file), and non-Bash command channels (existing).
6. **The guard row in HOOKS.md** lists the new write verbs next to the existing list, in the same change (restated enumeration, house rule).

## Non-goals

- Making the inline prefix work as an opt-out. An armed agent must never be able to opt itself out from a tool call; the process-env rule is kept as is.
- Naming the opt-out variable in any deny message (existing invariant at the script header).
- Parsing interpreter code; the one-liner rule is a substring tripwire.
- Covering `git reset --hard`, `git stash`, `git merge`, `git cherry-pick`, `git switch`, `git worktree`: they are listed as honest limits, not denied.
- Any change to the Write|Edit matcher, the marker lifecycle, `guard-arm.sh`, or host mode.

## Owner decisions

- 2026-11-29 (owner via coordinator, relaying the issue ruling): this is a real bypass; fix the matcher and document the opt-out as process-env only. Acceptance criteria below are the owner's list: deny git apply, patch, git checkout -- <protected>, git restore <protected> plus the other in-place writers found; opt-out from process env only, documented in HOOKS.md; HOOKS.md limits list what the matcher can't see; pin-mutation tests for each new verb; existing denials stay.
- Patch apply with an unreadable patch fails closed (deny), per the issue's own "or fail closed" option.

## Acceptance criteria

**The defect (each fails on today's code — the repro table):**
- [ ] Given an armed session, when the Bash command is `git apply <patch>` (also `git -C <dir> apply`, `git am`) and the patch's header paths include a protected path, then the guard exits 2 with `protected configuration write`.
- [ ] Given an armed session, when the command is `patch -p1 -i <patch>` or `patch <protected-file> <patch>` and the patch or an argument names a protected path, then it is denied.
- [ ] Given an armed session, when `git apply`/`git am`/`patch` reads its patch from stdin or an unreadable path, then it is denied (fail closed).
- [ ] Given an armed session, when the command is `git checkout -- <protected>`, `git checkout HEAD -- <protected>`, `git restore <protected>` or `git restore --source=HEAD~1 <protected>`, then it is denied.
- [ ] Given an armed session, when the command is `perl -pi -e … <protected>`, `dd of=<protected>`, `rsync <src> <protected>`, or `python3 -c "…<protected>…"`, then it is denied.

**Allowed (no false deny):**
- [ ] Given an armed session, when the same verbs target only non-protected paths (`git apply` a patch touching `README.md`, `git restore README.md`, `git checkout -- README.md`, `perl -pi -e … README.md`, `dd of=/tmp/x`, `rsync a /tmp/b`, `python3 -c "print(1)"`), then the guard allows (exit 0).
- [ ] Given an armed session, when the command is `git apply --check <protected-patch>` / `--stat` / `--numstat`, `git checkout main`, or `git checkout -b feature`, then it is allowed.
- [ ] Given an UNarmed session (no marker for the payload's session), when any command above runs, then it is allowed exactly as today.

**Opt-out:**
- [ ] Given an armed session and a hook env WITHOUT the opt-out, when the command carries an inline `LOOMWRIGHT_ALLOW_GATE_CONFIG_EDITS=1` prefix before any of the denied verbs (old or new), then it is still denied.
- [ ] Given a hook process env WITH `LOOMWRIGHT_ALLOW_GATE_CONFIG_EDITS=1`, when any denied command runs, then it is allowed (unchanged).
- [ ] `docs/HOOKS.md` states the opt-out is read only from the hook's process env (set when the session is launched) and that an inline prefix has no effect; no deny message names the variable.

**Existing denials stay:**
- [ ] Every existing case in `loomwright/scripts/test-guard-test-integrity.sh` and every existing mutation control still passes unchanged.

## Validation (must pass before merge)

1. **Static — guard suite:** `bash loomwright/scripts/test-guard-test-integrity.sh` passes with new deny and allow legs for each new verb (git apply, git am, patch, git checkout --, git restore, perl -i, dd of=, rsync, interpreter one-liner, stdin patch fail-closed, inline-prefix still denied), and each new verb has a pin-mutation control: a mutant copy of the guard with that verb's new match removed makes its deny leg fail.
2. **Static — the repro:** the repro table's allowed rows are re-run against the changed guard and all return exit 2; the control and the non-protected rows match the Allowed criteria.
3. **Static — CI:** `bash scripts/ci-local.sh --affected` passes locally, and GitHub's required `ci` check passes (doc currency, citation drift, token budgets).

## Priority: MVP

**Rationale:** a fail-closed guard that any armed agent can step around with a single ordinary command (`git apply`) is not a tripwire; this is the obvious way a handed-back patch gets applied.

### Assumptions
- Defect evidence: reproduced — guard run directly in a scratch clone on 6368cb6 with an armed marker (table above); `git apply` really changed `hooks.json`'s sha1.
- The existing `is_protected_path_arg` is the one protected-path predicate; the new verbs reuse it, never a second copy.
- Self-hosting: the Supervisor worker editing `guard-test-integrity.sh` (a protected basename) will be denied in an armed session. Per the owner's instruction, a denial is stopped and reported, never worked around with the opt-out or the git-apply gap.

### Dependencies
- Depends on: none.
- Blocks: none.

### Risks
- False denies on common git use (`git checkout <branch>`) if the `--` pathspec rule is too wide; covered by the allow legs.
- The patch-header read adds file I/O on the hook path; only past the inert path (armed session) and only for patch verbs.
- The guard is a fail-closed hook: the PR body must say how fail-closed is kept (every change adds deny paths; no allow path widens; an unreadable patch denies).

### Handoff
Ready for: `/launch-pad goal: ".supervisor/requirements/2026-11-29-101500-test-integrity-guard-denies-git-apply-patch-and-other-in-place-writers.md"`.

## Depends on
none

## Touches
loomwright/scripts/guard-test-integrity.sh
loomwright/scripts/test-guard-test-integrity.sh
loomwright/docs/HOOKS.md
changelog.d/guard-in-place-writers.md

<!-- loomwright:requirement-closeout -->
## Status: done
- **Completed:** 2026-11-29T07:31:31Z
- **Brief:** .supervisor/jobs/done/2026-11-29-guard-denies-git-apply-in-place-writers.md
- **PR:** https://github.com/vikashruhilgit/loomwright/pull/1026
