# One run root: state, logs and ledger follow the run's checkout, not the first listed worktree

## Status: done
- **PR:** https://github.com/vikashruhilgit/loomwright/pull/1016

> GitHub issue: https://github.com/vikashruhilgit/loomwright/issues/996. Part A1 of 2. Part A2:
> `2026-11-28-105408-every-first-worktree-caller-uses-the-run-root.md`.

## Why

On 2026-11-28 an `/automate` run lived in a linked git worktree (created by the host, not by Supervisor), with
its run file in that worktree's `.supervisor/automate/`. Its Supervisor phase (session `ca644240…`) read
`.supervisor/state.md` from the **primary** checkout, which held a different run's 2026-11-21 Worker
Results. That made its finalize gate report an unsettled child, and it replaced that file with its own state
(09:55 IST: `session_id: ca644240…`, `branch: main`, `status: failed`). Another run's state was overwritten.

Cause: the state, log and ledger writers pin their root to the first `git worktree list --porcelain` entry,
never `$PWD`: `build-state.sh`'s `MAIN_ROOT=` block ("never `$PWD`, never a $PWD fallback"),
`emit-progress-event.sh`, `emit-token-ledger.sh`, `emit-agent-identity.sh`, `emit-lifecycle.sh`,
`reproject-state-on-terminal.sh`, `seed-run-owner.sh`, `loom-log-owner.sh`, `close-stranded-run.sh`,
`read-token-ledger.sh` and `run-lock.sh`. That anchoring exists so Supervisor's worker worktrees report into
the run's checkout. But `/automate` keeps its run file in its own checkout, so a run started in a linked
worktree has two roots.

## Story

**As the** owner running Loomwright from a linked worktree (a host such as Orca creates one per task),
**I want** a run's state, logs, token ledger and run lock to live in the checkout where the run started,
**so that** a run never reads or overwrites another checkout's run state, and Supervisor's worker worktrees
still report to the run that created them.

## Acceptance criteria

**Happy path**
- [ ] Given a run started in a checkout (primary or linked), when any state, log, ledger, identity or
  run-lock writer listed in Touches runs from that checkout, then it writes under that checkout's
  `.supervisor/`, and nothing under any other checkout's `.supervisor/`.
- [ ] Given Supervisor creates a worker worktree for a subtask, when a writer runs from inside that worker
  worktree, then it writes under the run's checkout (the one that created the worktree), as today for a run
  in the primary. The link is recorded when the worktree is created, never inferred from list order.
- [ ] Given one resolver for "the run root" (a single function or script every writer in Touches calls),
  when the writers are grepped, then none of them reads `git worktree list --porcelain`'s first entry
  directly.
- [ ] Given a run in a linked worktree whose hooks wrote its session log under the run root, when
  Supervisor FINALIZE point 5 checks that every child settled (`supervisor-next-step.sh`'s
  `finalize-children` step and `guard-finalize-publish.sh`'s marker, both calling
  `check-children-settled.sh`), then the log they read is resolved through the same run-root resolver
  the writers use, so a child that ended reads settled. Today they read the worktree-relative
  `.supervisor/logs/<session>.jsonl`, which does not exist there, and report an unsettled child
  (2026-11-28, run automate-2026-11-28-081337, worker `a2da1c8f4d5ebaa41`: ended `completed` at
  09:21:12Z in the primary's log, reported unsettled at SUP-CHILDREN).

- [ ] Given the finalize-publish guard (`guard-finalize-publish.sh`), when a command publishes (`git push` /
  `gh pr create`) to one or more KNOWN target directories, then the guard checks every run root the publish
  touches: the session's own run root plus the run root of each target directory. Each root that holds a live
  run gets today's checks, exactly as `ROOT` gets them now. For a known target the guard never takes state from
  the repo's first listed worktree.
- [ ] Given a publish whose target the guard cannot work out (an UNKNOWN target: `cd -`, `popd`, `GIT_DIR=…`,
  `git --work-tree=…`, `env -C …`, a `cd` into a variable or a command substitution, a missing directory, and
  any target judged at the base directory), when the guard runs, then it **fails closed**: it checks the
  publish against EVERY live run in the repo (the run root of each entry of the full `git worktree list`, a
  full-list read and never the first entry alone) and denies when any of them is live or when it cannot tell.
  No push the guard denies today goes through.
- [ ] Given the 10 `UNKNOWN_CASES` legs in `test-guard-finalize-publish.sh` (`own session, unknown target [...]
  -> denied`, project dir and cwd both the unmarked foreign worktree `$FWT`, the live run in the primary
  `$RU`), when the suite runs after this change, then all 10 still expect and get a deny (exit 2), unchanged.
  A pin mutation that drops the unknown-target rule must turn those 10 legs red (allowed).
- [ ] Given the existing foreign-worktree legs of `test-guard-finalize-publish.sh` (`$FWT`, `$MWT`), when the
  suite runs, then they keep their worktrees unmarked and their expected results unchanged; in particular
  `own session: cd <run checkout> from a foreign worktree -> denied` stays denied (a host task worktree that
  `cd`s into a live run's checkout is still gated).

**Edge cases**
- [ ] Given a run in the primary checkout, when it runs end to end, then every path it writes is
  byte-for-byte the same as today (no behaviour change for the common case).
- [ ] Given a linked worktree with no run started in it and no worker-worktree link, when a hook fires there,
  then the writer resolves that worktree's own root (fail toward the local checkout, never toward another one).

**Error scenarios**
- [ ] Given a worker-worktree link that names a checkout that no longer exists, when a writer runs, then it
  writes nothing and logs one named line (fail-safe, exit 0, as these emitters do today).

## Non-goals

- The other first-worktree callers (meta-sync default root, the trail, lanes, sweep, janitor, guard-arm,
  host-mode, session-resume, telemetry): Part A2.
- The Supervisor ACQUIRE checkout failure in a linked worktree (#997).
- Recovering the overwritten 2026-11-21 state.md (a backup is in that session's scratchpad).

## Owner decisions

- 2026-11-28 (Vikash, PO-ASSUME): the rule is "root = the run's checkout": the checkout where the run started
  is the one root; Supervisor marks each worker worktree it creates with that root; nothing pins to the
  first listed worktree any more.
- 2026-11-28 (Vikash, via lw-dev): the readers of those logs are in scope too: FINALIZE's children-settled
  check (`check-children-settled.sh` and its two callers) must resolve the log through the same resolver (#996).
- 2026-11-29 (Vikash, LP-FAIL "Refine offline", A1 Launch Pad session `f9f25010`): pushes with an unknown
  target fail closed. The guard checks them against every live run in the repo and denies when in doubt, so no
  push the guard denies today goes through. The 10 `UNKNOWN_CASES` legs stay denied (AC above).
- 2026-11-28 (Vikash, standing rule): every defect gets a GitHub issue (#996), a linked requirement and a
  scratch-copy repro; fixes run in a later `/automate` run.

## Priority: MVP

**Rationale:** a run in a linked worktree overwrote another run's state on 2026-11-28; every host that runs
tasks in worktrees hits this.

## Assumptions

- Defect evidence: reproduced — 2026-11-28, in a scratch repo (`primary` on `main` plus a linked `linked`
  worktree), piping a SubagentStop payload into `emit-progress-event.sh` (origin/main `9a6a850`) from inside
  `linked` wrote `primary/.supervisor/logs/cc-uuid-1.jsonl` and nothing under `linked/.supervisor/`. The
  incident was observed the same day (`state.md` mtime 09:55 IST, the Supervisor phase's own result block).
- Supervisor creates worker worktrees in a known place (`agents/execute-manager.md`'s `git worktree add`
  steps), so it can write the link at creation.

## Dependencies

- Depends on: none.
- Blocks: Part A2 (it reuses the resolver).

## Risks

- Every hook-fired emitter changes its root logic. A test that runs each one from a primary, from a linked
  worktree and from a worker worktree is the guard.
- The guard's gate set changes (per-target run roots instead of one root from the first worktree). It is a
  fail-CLOSED `PreToolUse[Bash]` leaf: an unknown target must stay denied (the owner's 2026-11-29 rule) and a
  crash must block. Three plan reviews failed on this alone; the unknown-target ACs and their pin are the guard.
- Host mode (`host-mode.sh`) moves state to a host directory; the resolver must give the same answer it
  does today when host mode is on.

## Design notes (from the 2026-11-29 Launch Pad attempt; advisory, Launch Pad re-grounds them)

The A1 Launch Pad session `f9f25010` drafted a brief that the plan reviewer failed 3 times, each time on a
guard-scope gap. These notes keep the parts that held up across all three reviews, so the next plan starts from
them. They are a starting design, not a contract: the ACs above are the contract.

- **One resolver module, two rules.** A new sourceable `loomwright/scripts/run-root.sh` with:
  - `lw_run_root [dir]`: where `.supervisor/` lives. `T` = `git -C <dir> rev-parse --path-format=absolute
    --show-toplevel` (not a repo ⇒ print nothing, return 1). When `T` is a linked worktree whose per-worktree git
    dir (`git rev-parse --git-dir`, never inside the work tree) holds a link file `loomwright-run-root`, its one
    line is the run root `R`; print `R` when it is an existing checkout whose own toplevel is `R`, else print one
    stderr line `run_root_link_dangling: <R>` and return 3. Otherwise print `T`. The primary prints its own
    toplevel (the first list entry), so its paths stay byte-identical.
  - `lw_repo_main [dir]`: repo identity, never a state location: today's `loom_main_root` body moved unchanged
    (the first `git worktree list --porcelain` entry, accepted only when its own toplevel equals it).
    `loom_main_root` in `loom-log-owner.sh` becomes a one-line delegate.
  - Executed: `resolve [dir]`, `repo-main [dir]`, `mark <worktree> <root>`. `mark` refuses (exit 2, nothing
    written) the primary checkout (git dir equals common dir) and a root that is not a checkout.
  - Rejected: extending `loom_main_root` (that file owns session-log ownership); per-worktree git config
    (`extensions.worktreeConfig` changes every worktree of the user's repo).
- **Caller rules.** Emitters keep `exit 0`. `emit-token-ledger.sh`, `read-token-ledger.sh` and `run-lock.sh`
  keep their `$PWD` fallback and explicit-root overrides; they source `run-root.sh` only in the no-override
  branch, and a missing `run-root.sh` takes the `$PWD` fallback (standalone test copies that pass `--root` stay
  green). On return 3 a writer writes nothing and exits 0. Host mode is unchanged (`host-mode.sh` is Part A2's).
- **Marking at creation.** Execute Manager's worktree steps (`agents/execute-manager.md`: the per-subtask
  `git worktree add ../{project}-{subtask_id} feature/{subtask_id}` and the dep form
  `git worktree add ../<repo>-<sub>-dep feature/<task>-<sub>-dep`) and their mirror in
  `skills/async-orchestration/SKILL.md` each get a `run-root.sh mark` line. The skill's per-subtask lines are
  NOT the agent's form: they are `git worktree add ../{project}-BD-XXa feature/BD-XXa` and
  `git worktree add ../{project}-BD-XXc feature/BD-XXc` (plus the same dep form); mark after each. The
  review-drain worktree that `dispatch-pr-review.sh` creates (`git worktree add --detach`) is marked too, beside
  its `worktree-audit.sh note created` call, or the drain's token-ledger rows land in a deleted worktree.
- **Guard (`guard-finalize-publish.sh`).** `resolve_root` calls `lw_run_root` directly; return 3 denies
  `guard_unavailable: run_root_link_dangling` before the `ROOT="$PROJ"` fallback (kept for return 1 only); a
  missing `run-root.sh` denies `guard_unavailable: run-root.sh missing` by the existing `HELPER_OK` pattern.
  `publish_in_scope` judges a known target against that target's own run root; `run_spawn_gate` replaces
  `loom_main_root "$d"` with `lw_run_root "$d"`. Unknown targets: the fail-closed rule in the ACs. Keep: fail
  CLOSED leaf, no `|| true`, `"onFailure": "block"`, allow path exits exactly 0
  (`scripts/test-guard-onfailure.sh` stays green).
- **FINALIZE readers.** `supervisor-next-step.sh` `finalize-children` and the guard's `write-marker` pass
  `--log "<run root>/.supervisor/logs/<session>.jsonl"` (absolute, built from `lw_run_root`).
  `check-children-settled.sh` resolves a relative off-mode `--log` against `lw_run_root` and reads an absolute
  one as given; its closed status set and host-mode mapping stay. A dangling link takes the existing unsettled
  branch, never `settled`. `hook-dispatch-on-pr-create.sh`'s `emit_pr_created` and `emit-lifecycle.sh` move to
  `lw_run_root` (phase-timing reads `pr_created` from the run root's log).
- **Test fixtures that must change with it.** `cp` fixture lines in `test-check-permission-files.sh` and
  `test-guard-finalize-publish.sh` also copy `run-root.sh`. Legs that stand for a Supervisor worktree mark it:
  `test-progress-state.sh` case 11, F3's `$WT`, the review-drain siblings `$SIB` / `$SIB2` (mutant `m-f3c`), and
  **`$WT2` of mutant `m-f3a`** (it stands for a worker worktree; unmarked it already allows, so the mutant
  would kill nothing). `m-f3a` must be retargeted so its mutation removes run-root resolution for BOTH the
  session root and the per-target roots (e.g. `lw_run_root` returns the toplevel only), since with the
  per-target set a `ROOT=""` mutation still denies and the leg goes red for the wrong reason. Each mutant's
  `sed` needle is updated so it still matches (`changed=1`). The pin `main-worktree anchoring sources the shared
  loom_main_root rule (not restated)` moves to `lw_run_root` in both halves and keeps
  `! grep -q 'worktree list --porcelain' "$GUARD"`.
- **Parallel-subtask overlap to state in the plan.** `test-progress-state.sh` (writers' lane) also pins
  `hook-dispatch-on-pr-create.sh` (`DISPATCH_WRAPPER`, readers' lane). The plan must say whether any of its legs
  runs `emit_pr_created` / `emit-lifecycle.sh` from an unmarked linked worktree, and which subtask marks it, so a
  parallel landing cannot flip it.
- **Pin mutations the plan should carry** (each must turn its leg red): the resolver legs in
  `test-run-root.sh` (own-root, marked-root, dangling, `mark` refuses primary, each writer put back to the inline
  first-entry root); the guard's per-target roots dropped ⇒ the `$FWT` cd-into-run leg allows; per-target roots
  resolved with `lw_repo_main` ⇒ the unmarked-linked-worktree leg reads the primary's state; **the
  unknown-target rule dropped ⇒ the 10 `UNKNOWN_CASES` legs allow**; the dangling deny line deleted;
  `finalize-children` put back to the relative `--log`; `emit_pr_created` put back to `loom_main_root`.
- **Shape that held up.** Three subtasks: (1) resolver + `loom_main_root` delegate + marking + docs/changelog;
  (2) the state/log/ledger/lock writers + the incident-replay evidence; (3) the FINALIZE readers, the guard's
  scope and the lifecycle / `pr_created` writers. 2 and 3 run in parallel after 1.

## Validation (must pass before merge)

1. **Static — affected suites:** `bash scripts/ci-local.sh --affected` passes, with new legs that run each
   writer in Touches from a primary, a linked worktree and a Supervisor worker worktree in scratch repos and
   assert where it wrote.
2. **Static — the guard's denies hold:** `bash loomwright/scripts/test-guard-finalize-publish.sh` and
   `bash loomwright/scripts/test-guard-onfailure.sh` pass, with the 10 `UNKNOWN_CASES` legs still denied.
3. **Running system — the incident replayed:** in a scratch repo (primary on `main` plus a linked worktree),
   the `emit-progress-event.sh` pipe above writes under `linked/.supervisor/logs/` and nothing under
   `primary/.supervisor/`; the command and output are pasted in the PR.
4. **Running system — the run's own checkout:** in a scratch clone with a linked worktree, a run started in the
   linked worktree leaves `state.md`, its session log, the token ledger and the run lock under the linked
   worktree's `.supervisor/` and nothing under the primary's; the commands and listing are pasted in the PR.

## Depends on
none

## Touches
loomwright/scripts/build-state.sh
loomwright/scripts/emit-progress-event.sh
loomwright/scripts/emit-token-ledger.sh
loomwright/scripts/emit-agent-identity.sh
loomwright/scripts/emit-lifecycle.sh
loomwright/scripts/reproject-state-on-terminal.sh
loomwright/scripts/seed-run-owner.sh
loomwright/scripts/loom-log-owner.sh
loomwright/scripts/close-stranded-run.sh
loomwright/scripts/read-token-ledger.sh
loomwright/scripts/run-lock.sh
loomwright/scripts/run-root.sh
loomwright/scripts/check-children-settled.sh
loomwright/scripts/supervisor-next-step.sh
loomwright/scripts/guard-finalize-publish.sh
loomwright/scripts/dispatch-pr-review.sh
loomwright/scripts/hook-dispatch-on-pr-create.sh
loomwright/scripts/test-run-root.sh
loomwright/scripts/test-guard-finalize-publish.sh
loomwright/scripts/test-supervisor-next-step.sh
loomwright/scripts/test-hook-dispatch-on-pr-create.sh
loomwright/scripts/test-progress-state.sh
loomwright/scripts/test-host-mode.sh
loomwright/scripts/test-check-permission-files.sh
loomwright/agents/execute-manager.md
loomwright/skills/async-orchestration/SKILL.md
loomwright/docs/ARCHITECTURE_CONTRACTS.md
loomwright/docs/prompt-token-budgets.json
docs/evidence/one-run-root-incident-replay.md
changelog.d/one-run-root.md

<!-- loomwright:requirement-closeout -->
## Status: done
- **Completed:** 2026-11-28T23:52:30Z
- **Brief:** .supervisor/jobs/done/2026-11-29-one-run-root-state-logs-ledger.md
- **PR:** https://github.com/vikashruhilgit/loomwright/pull/1016
