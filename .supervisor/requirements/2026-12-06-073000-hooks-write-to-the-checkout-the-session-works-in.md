# Hooks write to the checkout the session works in, not the one it was launched from

## Status: approved (owner, 2026-12-06)

Source: session a1b33d90 (2026-12-05, branch `feature/routed-write-seats-run-or-say-blocked`, PR #1115), reproduced 2026-12-06 in session c38cbe77.

**As an** owner running a Supervisor build from a linked worktree (`.claude/worktrees/<name>/`, an Orca workspace),
**I want** the plugin's hooks and its gates to use the same checkout's `.supervisor/`,
**so that** FINALIZE sees the workers that finished, the publish guard judges this run and not a different one, and this session's id never ends up in another run's state.

### What happens (checked on main 0465b26)

1. Claude Code runs every hook process in the session's LAUNCH directory (`CLAUDE_PROJECT_DIR`). In a desktop worktree session that is the MAIN checkout, while the Bash tool (where the driver and gates run) sits in the worktree. Evidence:
   - Every row in the main checkout's `.supervisor/logs/a1b33d90-….jsonl` (51 + 40 `agent_lifecycle`, 17 `agent_identity`, 12 `token_ledger`, 3 `subtask_complete`) carries the MAIN checkout's branch — first `main`, then `feature/usage-budget-b-…` after the main checkout switched mid-session — never the worktree's branch. The worktree's own `.supervisor/logs/` holds only the driver's `finalize-gate` and `supervisor-next-step.json`.
   - This session (c38cbe77, in worktree `intelligent-babbage-6fc001`): its first lifecycle row landed in the main checkout's log, stamped `feature/usage-budget-b-record-launch-pad-review-pr`; no log exists in the worktree.
2. The hook-side writers resolve the run root from the hook process's cwd: `lw_run_root` with no argument in `emit-progress-event.sh`, `emit-token-ledger.sh`, `emit-lifecycle.sh`, `emit-agent-identity.sh`, `build-state.sh`, `reproject-state-on-terminal.sh`, `seed-run-owner.sh`, `close-stranded-run.sh`, `session-resume.sh`, `hook-dispatch-on-pr-create.sh`, `send-telemetry.sh`. The guards use `${CLAUDE_PROJECT_DIR:-$PWD}`: `guard-finalize-publish.sh` (SESSION_ROOT), `guard-arm.sh`, `guard-test-integrity.sh`, `guard-backstop.sh`.
3. The readers run from the Bash tool and resolve the worktree: `supervisor-next-step.sh` (`git rev-parse --show-toplevel`), `check-children-settled.sh --log .supervisor/logs/<id>.jsonl` (cwd-relative).
4. Results: FINALIZE reported both workers unsettled (their rows were in the other checkout); `guard-finalize-publish.sh` took the main checkout as the session root and denied the worktree's `git push` with `automate_run_unrun` on behalf of an unrelated `/automate` run there (automate-2026-12-05-155414), whose next-step file had recorded this worktree session's id as "the session seen at the spawn" — because this session's lifecycle rows were landing in that checkout's logs.

Every hook payload carries the session's real working directory as `.cwd` (already read by `guard-finalize-publish.sh` for the push target, `notify-desktop.sh`, `worktree-audit.sh`, `guard-backstop.sh`, `guard-lane-wait-armed.sh`). The writers ignore it.

### Fix

One rule in `run-root.sh`, used by every hook-side resolver:

`lw_session_dir <payload> [fallback]` — the payload's `.cwd` when it is an absolute existing directory inside the SAME repository (same `--git-common-dir`) as the fallback (default: the hook process's own dir); otherwise the fallback, unchanged. The run root is then `lw_run_root` of that dir, exactly as today, so a Supervisor worker worktree or review-drain worktree still lands in the run it was linked to (`run-root.sh mark`).

- Same-repository only: a session that `cd`s into an unrelated repo keeps writing where it writes today; nothing moves across repositories.
- No `.cwd`, a relative one, a missing dir, or a dir outside any repo: the fallback, byte-identical to today.

## Acceptance Criteria

**Happy path**
- [ ] Given a primary checkout P and a linked worktree W of the same repo, a hook run with process cwd P and payload `.cwd` W: a worker `SubagentStop` through `emit-progress-event.sh` writes its `subtask_complete` row to `W/.supervisor/logs/<id>.jsonl`, and `emit-agent-identity.sh` / `emit-token-ledger.sh` / `emit-lifecycle.sh` write theirs there too; nothing is written under `P/.supervisor/`.
- [ ] From W, `check-children-settled.sh --log .supervisor/logs/<id>.jsonl` reports the child settled after the hook ran with process cwd P.
- [ ] `guard-finalize-publish.sh` with process cwd / `CLAUDE_PROJECT_DIR` = P and payload `.cwd` W takes W as the session root: a live `/automate` run in P does not deny a `git push` whose target is W (`automate_run_unrun` no longer fires for P's run).
- [ ] The `branch` field the emitters stamp is W's branch.

**Unchanged**
- [ ] Payload `.cwd` absent, relative, missing, outside any repo, or in a DIFFERENT repository ⇒ the hook resolves exactly as today (process cwd / `CLAUDE_PROJECT_DIR`).
- [ ] A payload `.cwd` inside a worker worktree marked with `run-root.sh mark` resolves to the linked run root; a dangling link still writes nothing (emitters) / denies `run_root_link_dangling` (guard).
- [ ] An unknown publish target is still in scope of every live run in the repo (owner rule 2026-11-29) — only the SESSION root changes.
- [ ] Every emitter still exits 0 on every path; the fail-CLOSED guards keep their deny paths.

**Prevention**
- [ ] `run-root.sh`'s header names the rule: a hook's dir is `lw_session_dir`, never the bare process cwd. A static check fails CI when a hook-invoked script (a `scripts/*.sh` named in `hooks/hooks.json`) calls `lw_run_root` with no argument or reads `${CLAUDE_PROJECT_DIR:-$PWD}` as its session dir.

## Non-goals
- Changing the readers (`supervisor-next-step.sh`, `check-children-settled.sh`): they already read the checkout the session works in.
- Moving an existing log across checkouts, or merging split logs from before the fix.
- Host mode (`LOOMWRIGHT_HOST_MODE=1`) state dir resolution beyond passing it the new dir.
- The driver's `git checkout <base>` acquire failure and the publish guard's quoted-paren denial (separate traps in the same memory note).

## Owner decisions
- 2026-12-06 D1: payload `.cwd` wins only inside the same repository.
- 2026-12-06 D2: full scope — every hook-side resolver listed in "What happens" §2.

## Validation (must pass before merge)
1. **New test** `loomwright/scripts/test-hook-session-dir.sh`: builds a temp repo + `git worktree add`, runs the hooks with process cwd = primary and payload `.cwd` = worktree, asserts the rows land in the worktree, `check-children-settled.sh` from the worktree says settled, and the publish guard's session root is the worktree (a live run seeded in the primary does not deny); plus the four "Unchanged" fallbacks.
2. **Static:** `bash loomwright/scripts/test-run-root.sh` and the existing emitter / guard suites pass.
3. **Pre-push:** `bash scripts/ci-local.sh --affected` passes.

## Priority: MVP

**Rationale:** every Supervisor build run from a worktree hits it (seven sightings in the 'Supervisor in a linked worktree' memory note), each costing a manual log copy or a hand-written marker, and it lets one session's id corrupt another run's state.

## Depends on
none

## Touches
loomwright/scripts/run-root.sh
loomwright/scripts/emit-progress-event.sh
loomwright/scripts/emit-token-ledger.sh
loomwright/scripts/emit-lifecycle.sh
loomwright/scripts/emit-agent-identity.sh
loomwright/scripts/guard-finalize-publish.sh
loomwright/scripts/build-state.sh
loomwright/scripts/reproject-state-on-terminal.sh
loomwright/scripts/seed-run-owner.sh
loomwright/scripts/close-stranded-run.sh
loomwright/scripts/session-resume.sh
loomwright/scripts/hook-dispatch-on-pr-create.sh
loomwright/scripts/send-telemetry.sh
loomwright/scripts/guard-arm.sh
loomwright/scripts/guard-test-integrity.sh
loomwright/scripts/guard-backstop.sh
loomwright/scripts/test-hook-session-dir.sh
loomwright/docs/HOOKS.md
changelog.d/hooks-write-to-the-session-checkout.md

<!-- loomwright:requirement-closeout -->
## Status: done
- **Completed:** 2026-12-19T05:38:38Z
- **Brief:** unknown
- **PR:** https://github.com/vikashruhilgit/loomwright/pull/1118
