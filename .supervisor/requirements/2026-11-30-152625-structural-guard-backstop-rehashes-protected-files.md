# A structural backstop re-hashes the protected files after every tool call and fails closed on any change

## Status: done
- **PR:** https://github.com/vikashruhilgit/loomwright/pull/1056

**Story: A structural backstop under the test-integrity guard — protected files are hashed at arm time and re-hashed after every tool call; any change outside the opt-out blocks and latches the session until restored** (type: story)

**As an** owner running Loomwright Supervisor, `/review-pr` and `/automate` runs,
**I want** a second, structural layer under the test-integrity guard's verb blocklist that notices a protected file changed — whatever command changed it — and fails closed,
**so that** each new shell-grammar gap in the blocklist stops being a silent bypass of the guard.

Source: owner request (Tony, via coordinator, 2026-11-30). GitHub issues #1028, #1029, #1031, #1032, #1052 (and the earlier #1023, fixed in #1026).

## Problem

`loomwright/scripts/guard-test-integrity.sh` (PreToolUse[Bash] and PreToolUse[Write|Edit]) is a verb blocklist: it parses the command text and denies known write shapes on protected paths. It keeps leaking, one shell-grammar gap at a time. Each leak below was reproduced by hand in a scratch clone with an armed marker and the opt-out unset (issue bodies):

| issue | bypass form | guard rc |
|---|---|---|
| #1028 | `git --git-dir .git apply <protected patch>`; `git --git-dir .git commit -n -m x` | 0 (allowed) |
| #1029 | `time rm -rf .husky`; `time git apply <protected patch>` | 0 |
| #1031 | `echo x & rm -rf .husky`; `true & git commit -n -m x` | 0 |
| #1032 | `$(rm -rf .husky)`; unquoted here-doc body line `$(rm -rf .husky)` | 0 |
| #1052 | `eval $(echo git push)` in a live run (finalize-publish guard) | 0 |

A text scanner cannot close this class: every fix closes one form, and the next form is found by the next review. The structural answer is to check the *result* — the protected files themselves — after the tool call runs.

## Runtime evidence — PostToolUse decision shape (probed 2026-11-30, Claude Code 2.1.332)

A throwaway `--plugin-dir` plugin registered a PostToolUse[Bash] `type: command` hook; a headless session ran `echo hi`:

- stdout `{"decision":"block","reason":"…"}` → the transcript records `hook_blocking_error`, and the reason is delivered to the model.
- stdout `{"ok":false,"reason":"…"}` → recorded as `hook_success`; ignored (the same trap as SubagentStop, `scripts/fixtures/subagentstop-decision-shape-probe.json`).
- PostToolUse payload keys: `cwd`, `duration_ms`, `effort`, `hook_event_name`, `permission_mode`, `prompt_id`, `scratchpad_dir`, `session_id`, `tool_input`, `tool_name`, `tool_response`, `tool_use_id`, `transcript_path`.

The PR commits this as `loomwright/scripts/fixtures/posttooluse-decision-shape-probe.json` in the subagentstop fixture's style (values sanitized, reproduction recipe included).

## Goal

Two layers. The blocklist stays the first line (it denies before the command runs). The backstop is structural: it compares the protected files against a manifest taken when the session was armed, after every tool call, and fails closed on any difference — naming the file and the restore command — whatever command made it.

## Acceptance criteria

**Manifest at arm time:**
- [ ] When `guard-arm.sh` arms a session (`arm` and `arm-from-payload`), it also writes a hash manifest of the protected state: every existing file the guard's protected-path predicate covers (protected basenames anywhere in `git ls-files -co --exclude-standard`, plus `.husky/**`, `.git/hooks/**`, `.claude/settings.json`, `.claude/settings.local.json`, a toplevel `conftest.py`, and `LOOMWRIGHT_GUARD_EXTRA_GLOBS`), an ABSENT entry for each fixed path that does not exist, and the effective `git config core.hooksPath` value.
- [ ] The backstop and the blocklist use ONE protected-path predicate, never a restated copy (a mutation that edits only one copy turns a test red).
- [ ] The manifest lives beside the marker in the resolved guard dir (`<gate dir>/guard/<sid>.manifest`, host-mode aware through the same `host-mode.sh` resolver), which is already a protected path. Next to it sits a restore snapshot of the arm-time bytes of each hashed file.
- [ ] Tamper-evident: the marker records the manifest's digest. For an armed session, a missing, unparseable or digest-mismatched manifest blocks (fail closed).
- [ ] Honest limit, stated in HOOKS.md: a same-uid process that rewrites marker, manifest and snapshot consistently defeats it. The backstop raises the bar from "a parser gap" to "deliberate forgery of the guard's own state".

**Re-hash after every tool call:**
- [ ] A new PostToolUse hook re-hashes the protected state after every tool call in an armed session: Bash, Write, Edit, MultiEdit, NotebookEdit and any other tool (the matcher covers all tools).
- [ ] Each of these counts as a change: a content change, a deletion, a new file with a protected basename, a changed `core.hooksPath`.
- [ ] (amended 2026-11-30, owner via coordinator) The two Claude Code settings files under `.claude/` are hashed as a normalised projection of only the disarm-relevant keys (`.env` minus `OTEL_RESOURCE_ATTRIBUTES`, `.hooks`, `.disableAllHooks`, `.allowManagedHooksOnly`), never `.permissions`; restore rewrites only those keys and keeps the rest of the file. `.husky/_/**` (Husky's generated internals) is excluded; `.husky/*` hook files and `core.hooksPath` stay hashed. The latch stays per session. Tests: every SessionStart leaf re-run in an armed scratch session with telemetry on, its value current and changed, does not latch; a "don't ask again" permission write does not latch. HOOKS.md documents the projection and the exclusion as a deliberate trade-off.
- [ ] Performance budget, measured and reported in the PR: the unarmed inert path uses no `jq` and no `git`, median ≤ 15 ms; the armed path median ≤ 100 ms, p95 ≤ 250 ms on this repo.

**A change blocks:**
- [ ] A change prints top-level `{"decision":"block","reason":…}`. The reason names each changed file and the exact restore command.
- [ ] The hook is `type: command` with NO `|| true` and `"onFailure": "block"`, so a crash fails closed.

**Tamper latch, with an escape hatch so a session can never be bricked:**
- [ ] After a mismatch, the PreToolUse guard denies every further Bash, Write and Edit call in that session, except the escape hatch below.
- [ ] (a) The restore command named in the reason is allowed and restores the arm-time bytes, or removes a newly created protected file.
- [ ] (b) Read-only tools stay allowed: Read, Grep and Glob are not matched, and Bash `git status`, `cat`, `ls`, and `git diff` / `git log` in the form `--no-ext-diff --no-textconv` are allowed (amended 2026-11-30, owner via coordinator: plain `git diff` runs repo-configured external diff drivers). The block reason names that exact allowed form. Every word of an allowed command must be in a safe character set: quotes, braces, globs, `~`, `$`, backticks and backslashes are refused before the flag checks.
- [ ] (c) The documented disarm path (session end → `disarm-session`) still works.
- [ ] (d) The latch clears itself as soon as the hashes match again.
- [ ] Each of (a)–(d) has a test.

**Opt-out and disarm:**
- [ ] A session whose hook process env has `LOOMWRIGHT_ALLOW_GATE_CONFIG_EDITS=1` is exempt: no block, no latch.
- [ ] After that session's legitimate edit, the manifest and snapshot are refreshed, so the edit becomes the new baseline (test).
- [ ] An inline `LOOMWRIGHT_ALLOW_GATE_CONFIG_EDITS=1 cmd` prefix in a command is NOT an opt-out (as in #1026).
- [ ] `disarm-session` removes the marker, manifest, snapshot and latch. An unarmed session is inert.

**Tests and mutations (new `loomwright/scripts/test-guard-backstop.sh`):**
- [ ] Each FILE-changing bypass form from #1028, #1029, #1031 and #1032 is shown CAUGHT by the backstop, even where the blocklist still allows it. Each test executes the command for real in a scratch repo, then drives the PostToolUse script with a payload.
- [ ] Each NON-file form is shown NOT caught by the backstop and listed in HOOKS.md §"Honest limits": `git --git-dir .git commit -n -m x`, `true & git commit -n -m x`, and #1052's `eval $(echo git push)`.
- [ ] Mutation controls in the suite's `mutant` style, each reporting `inconclusive` when its `sed` did not change the script: deletions ignored; new files ignored; `core.hooksPath` skipped; opt-out check removed; latch not consulted by PreToolUse; latch never clears; manifest digest not verified; a restated protected predicate.

**Docs and PR:**
- [ ] `loomwright/docs/HOOKS.md` documents the two layers (blocklist = first line, backstop = structural), the latch and its escape hatch, the performance budget and the honest limits, and has a new hook-table row.
- [ ] The new script's basename is added to the protected-basename table.
- [ ] The PR body explains the layering and how fail-closed is kept.

## Non-goals

- Fixing the blocklist's parser gaps (#1028, #1029, #1031 and #1032's grammar).
- Detecting publishes (`git push`, `gh pr create`), including the refs/remotes idea.
- Any change to `guard-finalize-publish.sh`.

## Owner decisions

- 2026-11-30 (owner via coordinator): Tony's design. Hash at arm time, re-hash in PostToolUse after every relevant tool call, fail closed with `decision: block` naming the file. The blocklist stays as the first line.
- 2026-11-30 (owner via coordinator): a file-hash backstop cannot catch forms that change no protected file. ACs are scoped to FILE-changing forms; non-file forms are shown NOT caught and documented.
- 2026-11-30 (owner via coordinator): the tamper latch is in scope, with an explicit, tested escape hatch: the restore command, read-only tools, the disarm path, and self-clearing once hashes match.
- 2026-11-30 issue disposition: #1029 and #1032 close as covered (every listed form changes a file). #1028 and #1031 close as covered for file tampering. Their non-file checks (`commit -n` / `--no-verify` behind global options, prefixes, a lone `&`, substitutions) move to ONE new consolidated issue. #1052 stays OPEN as a documented limit, because publishes are not files and PostToolUse runs after the push. refs/remotes publish detection is OUT of scope.
- 2026-11-30: protected-file edits (`hooks.json`, the guard scripts) are expected. If the test-integrity guard denies them, the run stops and reports. No opt-out without the owner's approval.

## Priority: MVP

**Rationale:** six leaks in two weeks through the same blocklist. Each one is a silent bypass of a fail-closed gate until a reviewer happens to find it.

### Assumptions
- Defect evidence: reproduced — each bypass form was run by hand against the guard in a scratch clone with an armed marker (issue bodies #1028, #1029, #1031, #1032, #1052). The PostToolUse block shape was probed live on 2026-11-30 (above).
- PostToolUse runs after the tool call, so it cannot undo a change; the latch plus the named restore command is what makes the failure closed.
- Hook processes inherit the Claude Code process env, so the opt-out is read the same way the blocklist reads it.
- Subagent tool calls carry the parent session's `session_id`, so one manifest per session covers them (as the marker does today).

### Dependencies
- Depends on: none.
- Blocks: the new consolidated non-file-checks issue's closure decision.

### Risks
- A matcher that covers all tools adds a fork to every tool call in every project. Hence the inert path must stay jq-free and git-free, with a stated budget.
- A false mismatch latches a live run. Hence the self-clearing latch, the read-only allowance and a restore command that the guard itself admits.
- Self-hosting: this change edits `hooks.json` and the guard scripts, which an armed worker session is denied (HOOKS.md "Self-hosting cost"). The run stops and reports if that happens.

### Handoff
Ready for: `/launch-pad goal: ".supervisor/requirements/2026-11-30-152625-structural-guard-backstop-rehashes-protected-files.md"`.

## Validation (must pass before merge)

1. **Static — suites:** `bash loomwright/scripts/test-guard-backstop.sh`, `bash loomwright/scripts/test-guard-test-integrity.sh` and `bash loomwright/scripts/test-guard-onfailure.sh` pass, and every mutation control reports its mutant red.
2. **Static — the repro:** each file-changing form from the Problem table is caught by the backstop, and each non-file form is shown not caught.
3. **Static — budget:** the PR reports the measured inert and armed timings against the budget.
4. **Static — CI:** `bash scripts/ci-local.sh --affected` passes locally, and GitHub's required `ci` check passes.
5. **Running system — fixture:** `loomwright/scripts/fixtures/posttooluse-decision-shape-probe.json` records the live probe (`decision: block` → `hook_blocking_error`; the `ok` shape → `hook_success`).

## Depends on
none

## Touches

loomwright/scripts/guard-backstop.sh
loomwright/scripts/test-guard-backstop.sh
loomwright/scripts/guard-arm.sh
loomwright/scripts/guard-test-integrity.sh
loomwright/scripts/test-guard-test-integrity.sh
loomwright/scripts/test-guard-onfailure.sh
loomwright/hooks/hooks.json
loomwright/scripts/fixtures/posttooluse-decision-shape-probe.json
loomwright/docs/HOOKS.md
changelog.d/structural-guard-backstop.md

<!-- loomwright:requirement-closeout -->
## Status: done
- **Completed:** 2026-11-30T14:30:18Z
- **Brief:** .supervisor/jobs/done/2026-11-30-structural-guard-backstop.md
- **PR:** https://github.com/vikashruhilgit/loomwright/pull/1056
