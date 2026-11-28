# Supervisor Job: One run root — state, logs, ledger and run lock follow the run's checkout, not the first listed worktree

## Environment
- **Project:** ~/orca/workspaces/ai-agent-manager/puffin
- **CLAUDE.md:** ✓ Found (fresh)
- **Git:** clean (0 files), branch: fix/one-run-root-state-logs-ledger
- **GitHub CLI:** ✓ Authenticated
- **Blockers:** 0 | **Warnings:** 1 (one prunable scratch worktree in `git worktree list`; not this run's)
- **Source requirement:** .supervisor/requirements/2026-11-28-105407-one-run-root-state-logs-and-ledger-follow-the-run-not-the-first-worktree.md
- **Base commit:** a755bbacb0c5c424f50c3a925a39023ec219ebbf

## Feasibility

| # | Check | Verdict | Detail |
|---|-------|---------|--------|
| 1 | Tech Stack Compatibility | GO | bash 3.2-safe shell scripts + markdown prompts, the stack every touched file already uses |
| 2 | Dependency Availability | GO | git, jq, python3 only — all already required by the touched scripts; no new dependency |
| 3 | Architecture Fit | GO | One sourceable helper replaces 11 inline copies of the same anchoring block; host-mode.sh stays the one state-dir resolver |
| 4 | Scope vs Supervisor Capability | CAUTION | 30 Touches paths + 1 doc outside them, ~15k lines across the modified files: needs the `context-bound` split (3 sequential subtasks) |
| 5 | Hard Blockers | GO | None; base `main` resolves, gh authenticated |

**Overall Verdict:** CAUTION

### CAUTION Findings (carried to Risk Assessment)
- Large change set (context-bound) — Impact: MEDIUM, Mitigation: three sequential subtasks with disjoint-by-order lanes.
- Needs a file outside Touches: `loomwright/docs/HOOKS.md` (the finalize-publish guard row and the run-owner-seed row state "`.supervisor/` is read from the MAIN worktree via `loom_main_root`", which this change makes false) — asked once at Phase 6 (`LP-SCOPE`).

## Task
**Goal:** Every state, log, ledger, identity and run-lock writer, and every reader of those files that FINALIZE and the finalize-publish guard use, resolves `.supervisor/` through ONE resolver — the run's own checkout (primary or linked), or for a Supervisor worker worktree the checkout that created it (a link recorded at creation) — and nothing pins to the first `git worktree list --porcelain` entry any more.

**Problem Statement:**
The owner, running Loomwright from a linked worktree that a host such as Orca created per task, needs a run's state, logs, token ledger and run lock to live in the checkout where the run started, because today 11 writers anchor on the repo's FIRST listed worktree.
Currently, an `/automate` run in a linked worktree keeps its run file there while its hooks write `state.md` and the session log into the primary checkout. On 2026-11-28 that made a Supervisor phase read another run's 2026-11-21 Worker Results, report an unsettled child at FINALIZE, and overwrite that run's `state.md` (#996).
Success looks like: a run in any checkout writes only under that checkout's `.supervisor/`; a worker worktree writes under the run that created it; a run in the primary is byte-for-byte unchanged; and the finalize-publish guard still denies everything it denies today for unknown targets.

### Design (binding; re-grounded from the requirement's Design notes at the base commit)

**D1 — the resolver: new sourceable + executable `loomwright/scripts/run-root.sh`.**
- `lw_run_root [dir]` — where `.supervisor/` lives. `T="$(git -C "${dir:-.}" rev-parse --path-format=absolute --show-toplevel)"`; not a repo ⇒ print nothing, return 1. If `T`'s per-worktree git dir (`git -C "$T" rev-parse --absolute-git-dir`; never a file inside the work tree) holds a file named `loomwright-run-root`, its one line is the run root `R`: print `R` and return 0 when `R` is an existing directory whose own `--show-toplevel` is `R` and whose `--git-common-dir` (absolute) equals `T`'s; otherwise print exactly one stderr line `run_root_link_dangling: <R>` and return 3. No link file ⇒ print `T`, return 0. The primary checkout has no per-worktree link (see `mark`), so it prints its own toplevel = today's first-entry path, byte-identical.
- `lw_repo_main [dir]` — repo IDENTITY, never a state location: today's `loom_main_root` body moved unchanged (first `worktree list --porcelain` entry, accepted only when its own toplevel equals it).
- `lw_repo_run_roots [dir]` — every run root in the repo, for the guard's fail-closed paths: reads the FULL `git worktree list --porcelain` (never the first entry alone), and for each listed path that exists as a directory prints `lw_run_root <path>` (deduplicated, one per line). A listed path that no longer exists (prunable) and a dangling-link entry print nothing for that entry (neither can hold a live run). The list command itself failing inside a repo ⇒ return 4 ("cannot tell").
- Executed form: `run-root.sh resolve [dir]`, `run-root.sh repo-main [dir]`, `run-root.sh repo-run-roots [dir]`, `run-root.sh mark <worktree> <dir>`. `mark` writes `lw_run_root <dir>` (always a RESOLVED root, so a link is one hop, never a chain) into `<worktree>`'s per-worktree git dir as `loomwright-run-root`; it refuses (exit 2, nothing written, one stderr line) when `<worktree>` is the primary checkout (its `--absolute-git-dir` equals its `--git-common-dir`), when `<worktree>` equals the resolved root, when `<dir>` does not resolve, or when the two are not worktrees of the same repository. The link file lives in `.git/worktrees/<name>/`, so `git worktree remove` / `prune` delete it with the worktree.
- `loom_main_root` in `loom-log-owner.sh` becomes a one-line delegate to `lw_repo_main` (sourcing `run-root.sh` from its own directory); its two callers that need a STATE location (`emit-lifecycle.sh`, `hook-dispatch-on-pr-create.sh`) move to `lw_run_root`.

**D2 — caller rules (every writer and reader in Touches).** Emitters keep `exit 0` on every path. A writer whose `lw_run_root` returns 3 writes nothing and exits 0 (the one stderr line is the named log line). Return 1 keeps each script's current not-a-repo behaviour. `read-token-ledger.sh` (`ROOTS`) and `run-lock.sh` (`--root`) keep their explicit-root overrides and source `run-root.sh` only in the no-override branch; `emit-token-ledger.sh` has no override, so it sources `run-root.sh` on every call. All three keep their `$PWD` fallback, and a missing `run-root.sh` takes it (standalone test copies stay green). `build-state.sh` keeps its `${2:-}` explicit-root argument. Host mode is unchanged: `host-mode.sh` already normalises any worktree root to the main worktree for the gate dir, so passing the run root gives the same gate dir as today.

**D3 — marking at creation.** Execute Manager's two worktree-add forms and their mirror in `skills/async-orchestration/SKILL.md` each get a `run-root.sh mark <new worktree> .` line right after the `git worktree add` (Execute Manager runs at the run root). The skill's per-subtask lines are its own forms (`git worktree add ../{project}-BD-XXa feature/BD-XXa`, `git worktree add ../{project}-BD-XXc feature/BD-XXc`) plus the dep form `git worktree add ../<repo>-<sub>-dep feature/<task>-<sub>-dep`; mark after each. For the dep step the mark line follows the WHOLE dep block (after both the two-step form and its "Equivalent one-shot form" `git worktree add -b feature/<task>-<sub>-dep ../<repo>-<sub>-dep <feature_branch>`), in both `agents/execute-manager.md` and `skills/async-orchestration/SKILL.md`, so it runs whichever form the agent picks; the `test-run-root.sh` prose pin asserts a `run-root.sh" mark` line after each worktree-add site, the one-shot form included. A non-zero `mark` exit is handled like a failed worktree creation: do not spawn that worker; record the error and checkpoint. `dispatch-pr-review.sh` marks its detached review-drain worktree beside its `worktree-audit.sh note created` call, fail-safe (`run-root.sh` missing or failing ⇒ one log line, dispatch continues), so the drain's token-ledger rows land in the run root rather than a worktree that is deleted afterwards. Execute Manager's `{session_log_path}` comment ("at the main checkout") is reworded to "under the run root (`run-root.sh resolve`)".

**D4 — the finalize-publish guard (`guard-finalize-publish.sh`), fail-CLOSED.** Terms: `SESSION_ROOT` = `lw_run_root "$PROJ"`; a publish dir is KNOWN or UNKNOWN exactly as the walk decides today (`UNK`, a missing dir, `PAREN_UNSURE`, no recorded dir).
1. Loading: `run-root.sh` is sourced by the existing `HELPER_OK` pattern beside `loom-log-owner.sh`; missing ⇒ every publish past step (i) is denied `guard_unavailable: run-root.sh missing` and write-marker refuses `helper_missing`. `SESSION_ROOT` return 3 ⇒ deny `guard_unavailable: run_root_link_dangling` (write-marker refuses `run_root_link_dangling`) BEFORE the `ROOT="$PROJ"` fallback, which is kept for return 1 only.
2. Step (ii) GATED (before jq, so a missing jq still denies everything it denies today): GATED=1 when `SESSION_ROOT` holds a live run or a pending spawn (`$SESSION_ROOT` / `$PROJ` sidecars, as today with `$ROOT`); otherwise, ONLY when `SESSION_ROOT` resolved as a checkout (return 0), GATED=1 when any root `lw_repo_run_roots` prints holds a live run or a pending spawn, or when it returns 4 (cannot tell). This is a superset of today's single first-entry check. A non-repo project dir (return 1, including no git on PATH) reads exactly as today, so the leg `inert path needs no jq (empty PATH) -> allowed` stays green.
3. `CHECK_ROOTS` (after the walk) = `SESSION_ROOT` ∪ `lw_run_root d` of every KNOWN publish dir that is inside a checkout ∪ (when ANY publish dir is UNKNOWN) every root of `lw_repo_run_roots "$BASE_DIR"` (falling back to `"$PROJ"` when `BASE_DIR` is not a checkout). A KNOWN dir whose `lw_run_root` returns 3 ⇒ deny `guard_unavailable: run_root_link_dangling`. An UNKNOWN target with `lw_repo_run_roots` returning 4 ⇒ deny `guard_unavailable: cannot list the repo's worktrees for an unknown publish target`. For a KNOWN target the guard never reads the first listed worktree.
4. Per root `R` in `CHECK_ROOTS`, in order, with `ROOT=R` and `resolve_root`'s path logic (host mode included) re-run for `R`: (iv-b) the run-spawn gate checks `R`'s sidecars (plus each known target's own toplevel, as today); `read_live_session` on `R`; not live ⇒ next `R`; live ⇒ (v) the session join names the publisher for the deny reason only; (vi) `publish_in_scope` judges EVERY publish dir against `R`: UNKNOWN ⇒ in scope, `HEAD_DIRS += BASE_DIR` (today's rule); KNOWN ⇒ in scope only when `lw_run_root d` = `R`, the detached-sibling rule (`top` ≠ `R` and no branch ⇒ out) and the branch rule (`R`'s `- branch:`) as today; none in scope ⇒ next `R`; otherwise `R`'s marker (`R`'s logs dir, `R`'s session id) must name `settled|no_identity_rows|skipped` and match the HEAD of every in-scope checkout, else deny. All roots pass ⇒ allow.
5. Consequence for unknown targets (owner rule 2026-11-29): an unknown target is in scope of EVERY live run in the repo, and is denied unless EACH of them holds a valid marker whose `head_sha` equals `BASE_DIR`'s HEAD — with two or more live runs that is a deny; a single live run gets exactly today's check (so the run's own `git commit -m "fix(x): y" && git push` after write-marker, a `PAREN_UNSURE` unknown, still passes as today). No push the guard denies today goes through: today's one root (the first entry) is always one of `lw_repo_run_roots`'s roots.
6. write-marker: `resolve_root create` anchors on `SESSION_ROOT`; `SESSION_LOG` stays `$LOG_DIR/$SESSION_ID.jsonl` (absolute, from the run root) and is passed to `check-children-settled.sh` as given. Kept: the hooks.json leaf has no `|| true` and carries `"onFailure": "block"`, the allow path exits exactly 0, deny = exit 2 + `permissionDecision: "deny"`, and no `worktree list --porcelain` text in the guard (it lives in `run-root.sh`).

**D5 — FINALIZE readers.** `supervisor-next-step.sh`'s `finalize-children` passes `--log "<lw_run_root "$ROOT">/.supervisor/logs/$SID.jsonl"` (absolute); a dangling link there takes the existing unsettled branch (`sn_children_unsettled`), never `settled`. `check-children-settled.sh` resolves a RELATIVE off-mode `--log` against `lw_run_root` of the current directory (return 1 ⇒ today's cwd-relative read; return 3 ⇒ `{"status":"unverifiable","reason":"run_root_link_dangling",…}`), reads an absolute one as given, and keeps its closed status set and host-mode mapping. This also covers the prose callers that pass `.supervisor/logs/{session_id}.jsonl` (`agents/supervisor.md`, `agents/execute-manager.md`). `sn_test_guard`'s first-entry read becomes `lw_repo_main` (guard-arm state is Part A2's; behaviour unchanged).

## Design decisions
- decision: where the one run-root rule lives (T2: a new script)
  chosen: a new sourceable + executable `loomwright/scripts/run-root.sh` (`lw_run_root`, `lw_repo_main`, `lw_repo_run_roots`, `mark`), with `loom_main_root` reduced to a delegate
  rejected: extend `loom_main_root` in `loom-log-owner.sh` — blast radius `partial`: that file's header names it THE session-log ownership rule, and the guard, `emit-lifecycle.sh` and `test-seed-run-owner.sh` read it for ownership, so a state-location rule there mixes two concerns every caller sources
  rejected: keep 11 inline copies and patch each — reversibility `no`: a third rule change would again need 11 edits (the inline copies are exactly how emit-progress-event.sh and emit-token-ledger.sh drifted from loom-log-owner.sh, per its own header)
  evidence: `grep -ln "worktree list --porcelain" loomwright/scripts/*.sh` lists 11 Touches writers carrying the same `sed -n '1s/^worktree //p'` block; loom-log-owner.sh header: "emit-progress-event.sh / emit-token-ledger.sh still carry byte-parallel inline copies"
  revisit when: Part A2 needs a rule `lw_run_root` cannot express (e.g. lanes needing a per-lane root distinct from the checkout)
  status: confirmed
- decision: how a worker worktree is linked to its run (T4: a mechanism many call sites share)
  chosen: a one-line `loomwright-run-root` file in the worktree's per-worktree git dir, written by `run-root.sh mark` at creation
  rejected: per-worktree git config (`extensions.worktreeConfig`) — reversibility `no`: enabling the extension changes config semantics for every worktree of the user's repo
  rejected: auto-mark from the `worktree-audit.sh` PostToolUse observer on any `git worktree add` — blast radius `no`: it would also mark worktrees a session creates for unrelated reasons (and hosts such as Orca create theirs outside Claude Code), and the requirement requires the link to be recorded by the creator, never inferred
  evidence: `git rev-parse --absolute-git-dir` in a linked worktree prints `.git/worktrees/<name>`, which `git worktree remove`/`prune` delete with the worktree; Execute Manager's `git worktree add ../{project}-{subtask_id} feature/{subtask_id}` is the known creation point (requirement Assumptions)
  revisit when: a worker worktree is ever created by a script rather than by Execute Manager / async-orchestration prose (then the script marks it)
  status: confirmed

## Acceptance Criteria

**Happy path**
- [ ] AC1 — Given a run started in a checkout (primary or linked), when any state, log, ledger, identity or run-lock writer listed in Touches runs from that checkout, then it writes under that checkout's `.supervisor/`, and nothing under any other checkout's `.supervisor/` (new `test-run-root.sh` legs run each writer from a primary, an unmarked linked worktree and a marked worker worktree in scratch repos and assert where it wrote).
- [ ] AC2 — Given Supervisor creates a worker worktree for a subtask, when a writer runs from inside that worker worktree, then it writes under the run's checkout (the one that created it), as today for a run in the primary. The link is recorded when the worktree is created (`run-root.sh mark` in `agents/execute-manager.md`, `skills/async-orchestration/SKILL.md` and `dispatch-pr-review.sh`), never inferred from list order.
- [ ] AC3 — Given one resolver for "the run root" (`loomwright/scripts/run-root.sh`'s `lw_run_root`, which every writer in Touches calls), when the writers are grepped, then none of them reads `git worktree list --porcelain`'s first entry directly, and none calls `loom_main_root` / `lw_repo_main` for a state location (a `test-run-root.sh` grep leg over the Touches writers, readers and the guard).
- [ ] AC4 — Given a run in a linked worktree whose hooks wrote its session log under the run root, when Supervisor FINALIZE point 5 checks that every child settled (`supervisor-next-step.sh`'s `finalize-children` step and `guard-finalize-publish.sh`'s marker, both calling `check-children-settled.sh`), then the log they read is resolved through the same run-root resolver the writers use, so a child that ended reads settled (a `test-supervisor-next-step.sh` leg and a `test-guard-finalize-publish.sh` write-marker leg, each with the run in a linked worktree).
- [ ] AC5 — Given the finalize-publish guard, when a command publishes (`git push` / `gh pr create`) to one or more KNOWN target directories, then the guard checks every run root the publish touches: the session's own run root plus the run root of each target directory; each root that holds a live run gets today's checks, exactly as `ROOT` gets them now; for a known target the guard never takes state from the repo's first listed worktree (Design D4.3–D4.4).
- [ ] AC6 — Given a publish whose target the guard cannot work out (an UNKNOWN target: `cd -`, `popd`, `GIT_DIR=…`, `git --work-tree=…`, `env -C …`, a `cd` into a variable or a command substitution, a missing directory, and any target judged at the base directory), when the guard runs, then it fails closed: it checks the publish against EVERY live run in the repo (`lw_repo_run_roots`: the run root of each entry of the full `git worktree list`, never the first entry alone) and denies when any of them is live without a valid marker for `BASE_DIR`'s HEAD, or when it cannot tell (Design D4.5); no push the guard denies today goes through.
- [ ] AC7 — Given the 10 `UNKNOWN_CASES` legs in `test-guard-finalize-publish.sh` (`own session, unknown target [...] -> denied`, project dir and cwd both the unmarked foreign worktree `$FWT`, the live run in the primary `$RU`), when the suite runs after this change, then all 10 still expect and get a deny (exit 2), unchanged; a pin mutation that drops the unknown-target rule turns those 10 legs red (allowed).
- [ ] AC8 — Given the existing foreign-worktree legs of `test-guard-finalize-publish.sh` (`$FWT`, `$MWT`), when the suite runs, then they keep their worktrees unmarked and their expected results unchanged; in particular `own session: cd <run checkout> from a foreign worktree -> denied` stays denied.

**Edge cases**
- [ ] AC9 — Given a run in the primary checkout, when it runs end to end, then every path it writes is byte-for-byte the same as today (every existing primary-checkout leg in the touched suites passes unchanged, and a `test-run-root.sh` leg asserts `lw_run_root` in the primary prints exactly what the old first-entry block printed).
- [ ] AC10 — Given a linked worktree with no run started in it and no worker-worktree link, when a hook fires there, then the writer resolves that worktree's own root (fail toward the local checkout, never toward another one).

**Error scenarios**
- [ ] AC11 — Given a worker-worktree link that names a checkout that no longer exists, when a writer runs, then it writes nothing and logs one named line (`run_root_link_dangling: <path>` on stderr), exit 0, as these emitters do today; the guard instead denies `guard_unavailable: run_root_link_dangling` and `check-children-settled.sh` reports `unverifiable`.

**Evidence and release**
- [ ] AC12 — Given Validation steps 3 and 4 (the incident replayed; a run started in a linked worktree), when they are run in scratch repos, then a committed evidence file `docs/evidence/one-run-root-incident-replay.md` contains each step's commands and fenced output, and the declared lines `Verdict: PASS for Validation 3` and `Verdict: PASS for Validation 4` (column 0, outside any fence), and the PR body links to it.
- [ ] AC13 — Given the PR carries `changelog.d/one-run-root.md`, when CI runs, then `bash scripts/check-version-bump.sh` passes, and `bash scripts/ci-local.sh --affected` passes plus each suite named under Subtask Structure that `--affected` does not cover.

## Scope widening
- loomwright/docs/HOOKS.md
- accepted: LP-SCOPE 2026-11-29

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
| resolver + marking (S1) | `loomwright/scripts/loom-log-owner.sh` (40), `loomwright/scripts/dispatch-pr-review.sh` (1038 — one fail-safe `mark` call beside the existing `worktree-audit.sh note created` line; no new concern), `loomwright/agents/execute-manager.md` (764 — two `mark` lines at the existing worktree-add steps, the one authority for them), `loomwright/skills/async-orchestration/SKILL.md` (426), `loomwright/docs/ARCHITECTURE_CONTRACTS.md` (1044 — one "Run root" contract paragraph in the existing contracts doc, its single home), `loomwright/docs/prompt-token-budgets.json` (82, only if a re-measure breaches) | `loomwright/scripts/run-root.sh`, `loomwright/scripts/test-run-root.sh`, `changelog.d/one-run-root.md` | HIGH |
| writers (S2) | `loomwright/scripts/build-state.sh` (584), `loomwright/scripts/emit-progress-event.sh` (441), `loomwright/scripts/emit-token-ledger.sh` (948), `loomwright/scripts/emit-agent-identity.sh` (146), `loomwright/scripts/emit-lifecycle.sh` (551), `loomwright/scripts/reproject-state-on-terminal.sh` (158), `loomwright/scripts/seed-run-owner.sh` (283), `loomwright/scripts/close-stranded-run.sh` (430), `loomwright/scripts/read-token-ledger.sh` (652), `loomwright/scripts/run-lock.sh` (533), `loomwright/scripts/hook-dispatch-on-pr-create.sh` (347), `loomwright/scripts/test-progress-state.sh` (1748), `loomwright/scripts/test-hook-dispatch-on-pr-create.sh` (588), `loomwright/scripts/test-host-mode.sh` (1181) — every large writer only swaps its existing anchoring block for a `lw_run_root` call (shrinks; no new responsibility); new legs go to the CREATE `test-run-root.sh`, never appended to the 1748-line suite beyond re-marking fixtures | `docs/evidence/one-run-root-incident-replay.md` | HIGH |
| FINALIZE readers + guard (S3) | `loomwright/scripts/check-children-settled.sh` (358), `loomwright/scripts/supervisor-next-step.sh` (1397 — one `--log` argument and one `lw_repo_main` call, no new concern), `loomwright/scripts/guard-finalize-publish.sh` (1050 — the single fail-CLOSED authority; restructures its existing (ii)/(iv-b)/(v)/(vi) steps into a per-root loop, resolver logic stays in `run-root.sh`), `loomwright/scripts/test-guard-finalize-publish.sh` (841), `loomwright/scripts/test-supervisor-next-step.sh` (1405 — one linked-worktree finalize-children leg beside its existing driver legs), `loomwright/scripts/test-check-permission-files.sh` (196), `loomwright/docs/HOOKS.md` (scope widening) | — | MEDIUM (guard) / HIGH (readers) |

**Module layout:** new responsibility "resolve the run root / link a worker worktree" → its one home is the CREATE `loomwright/scripts/run-root.sh`. **extract `main-worktree anchoring` into `loomwright/scripts/run-root.sh`**: the same first-entry block is copied in 11 sibling writers (`build-state.sh`, `emit-progress-event.sh`, `emit-token-ledger.sh`, `emit-agent-identity.sh`, `reproject-state-on-terminal.sh`, `seed-run-owner.sh`, `close-stranded-run.sh`, `read-token-ledger.sh`, `run-lock.sh`, `supervisor-next-step.sh`, and `loom-log-owner.sh`'s `loom_main_root`), all MODIFY rows above; no third copy. New test legs → the CREATE `test-run-root.sh`.

> **Validator-owned surfaces:** `scripts/check-doc-currency.sh` (doc surface: `agents/`, `skills/`, `docs/`), `scripts/check-token-budget.sh` (`execute-manager`, `async-orchestration` rows in `prompt-token-budgets.json` + the mirror rows in `ARCHITECTURE_CONTRACTS.md` §"Prompt Token Budgets"), `loomwright/scripts/test-citation-drift.sh` (pinned citations into `emit-token-ledger.sh`), `scripts/check-prompt-history-refs.sh` (no history refs added to the two prompt files), `scripts/test-check-mkdir-lock.sh` (scans `run-lock.sh` and the new `run-root.sh` for bare mkdir locks).

### File Overlap Detection

| Group A | Group B | Overlapping Files | Serialization Required |
|---------|---------|-------------------|----------------------|
| S1 | S2 | `loomwright/scripts/test-run-root.sh` (S1 resolver legs, S2 writer legs + the writer half of the AC3 grep leg) | YES (S2 after S1) |
| S2 | S3 | `loomwright/scripts/test-run-root.sh` (S3 adds the reader/guard half of the AC3 grep leg), `loomwright/scripts/test-host-mode.sh` (S2 writer legs; S3 its guard (c2) legs) | YES (S3 after S2) |
| S1 | S3 | `loomwright/scripts/test-run-root.sh` | YES (via S2) |

No test-progress-state.sh leg runs `hook-dispatch-on-pr-create.sh` (`DISPATCH_WRAPPER`, case 22) or `emit-lifecycle.sh` from a linked worktree (case 22 runs it from the primary `$REPO22`); both scripts and that suite are S2's, so no parallel landing can flip them.

### Relevant Skills

| Group | Skills |
|-------|--------|
| S1 | `skills/async-orchestration/SKILL.md`, `skills/quality-checklist/SKILL.md` |
| S2 | `skills/state-management/SKILL.md`, `skills/quality-checklist/SKILL.md` |
| S3 | `skills/async-orchestration/SKILL.md` (finalize.md point 5), `skills/quality-checklist/SKILL.md` |

## Touched-file invariants

> Grounded at base `a755bbacb0c5c424f50c3a925a39023ec219ebbf`. Every worker re-checks the entries for the files in its lanes before hand-back.

- **`loomwright/scripts/loom-log-owner.sh`** — keep: `loom_log_owner()` unchanged (UNKNOWN OWNER MEANS ADOPT: empty output, return 0) and "Sourcing has no side effects beyond defining the functions"; `loom_main_root` keeps its name and its output (`[ "$_top" = "$_m" ] || return 1` semantics) as a delegate to `lw_repo_main`; reuse: source `run-root.sh` from `${BASH_SOURCE[0]%/*}`, so a copy of loom-log-owner.sh beside no run-root.sh must still define `loom_log_owner` (callers fail-safe on `loom_main_root` returning 1); pinned by: `test-guard-finalize-publish.sh` (`grep -q 'loom_main_root' "$GUARD"` pin, which this change moves to `lw_run_root`).
- **`loomwright/scripts/build-state.sh`** — keep: `MAIN_ROOT="${2:-}"` explicit-root override and the fail-safe `[ "$TOP" = "$MAIN_ROOT" ] || exit 0`; the `loom_run_owner_seed` body `KEPT BYTE-IDENTICAL` to `close-stranded-run.sh` / `guard-finalize-publish.sh` (`test-seed-run-owner.sh` asserts all three match); host mode via `host-mode.sh` unchanged; fired by: `emit-progress-event.sh` and `reproject-state-on-terminal.sh` (`bash "$SCRIPT_DIR/build-state.sh" "$session_id" || true`).
- **`loomwright/scripts/emit-progress-event.sh`** — keep: `[ -n "$main_root" ] && [ -d "$main_root" ] || exit 0        # fail SAFE, never guess` and the session branch read from the ROOT, not the cwd (`session_branch="$(git -C "$main_root" branch --show-current` — case 11 asserts the SESSION branch, not the subtask branch); the citation `emit-token-ledger.sh:128 [pins: \`running|checkpoint)\`]` must still resolve; fired by: hooks.json `SubagentStop` matcher `loomwright:worker` (`payload=$(cat); … emit-progress-event.sh … || true`, always exit 0); pinned by: `test-progress-state.sh` cases 0, 11, 12.
- **`loomwright/scripts/emit-token-ledger.sh`** — keep: the `$PWD` fallback `[ -n "$main_root" ] || main_root="${PWD}"`; the line `    running|checkpoint) ;;` stays at line 128 ("(Sized so the pinned `running|checkpoint)` line below does not move.)") because `CLAUDE.md` (outside Touches) and `emit-progress-event.sh` pin `emit-token-ledger.sh:128` and `test-citation-drift.sh` scans `CLAUDE.md` — replace the anchoring block with one of exactly the same line count; host mode `lw_gate_state_dir_existing "$main_root"` unchanged; fired by: hooks.json `SubagentStop` leaves for every plugin agent matcher (`loomwright:worker`, `loomwright:execute-manager`, `loomwright:supervisor-runner`, … — one leaf per role); pinned by: `test-token-ledger.sh`, `test-progress-state.sh` case 12.
- **`loomwright/scripts/emit-agent-identity.sh`**, **`loomwright/scripts/close-stranded-run.sh`** — keep: the fail-safe `[ "$top" = "$main_root" ] || exit 0` direction (a resolver failure exits 0 and writes nothing); `close-stranded-run.sh`'s `loom_run_owner_seed` copy byte-identical (`KEPT BYTE-IDENTICAL`); fired by: hooks.json `PostToolUse` matcher `Task` (emit-agent-identity.sh) and `SessionEnd` matcher `logout|prompt_input_exit|other` (close-stranded-run.sh); pinned by: `test-close-stranded-run.sh`, `test-seed-run-owner.sh`.
- **`loomwright/scripts/emit-lifecycle.sh`** — keep: `. "${BASH_SOURCE[0]%/*}/loom-log-owner.sh" 2>/dev/null || exit 0` (ownership rule `MEANS ADOPT` from loom-log-owner.sh, never restated) and the fail-safe on root failure (`|| exit 0                     # fail SAFE, never guess`); only the root call moves from `loom_main_root` to `lw_run_root`; fired by: hooks.json `SubagentStop` (no matcher), `StopFailure`, `PreToolUse`/`PostToolUse` `AskUserQuestion`, `PostToolUse` `Bash`, `Write|Edit` and `Task`, and `Notification` (`permission_prompt|idle_prompt|…`); pinned by: `test-emit-lifecycle.sh`, `test-phase-timing.sh` (reads `pr_created` from the run root's log).
- **`loomwright/scripts/reproject-state-on-terminal.sh`** — keep: its off-mode default `STATE_MD=".supervisor/state.md"` is replaced by `<lw_run_root>/.supervisor/state.md` (and `LOG_BASE` likewise) so it reads the same file `build-state.sh` writes; host-mode branch (`STATE_MD="$(lw_state_md_read "$_main_root")"`) anchors on `lw_run_root`; `bash "$SCRIPT_DIR/build-state.sh" "$session_id" || true` stays; fired by: hooks.json `PostToolUse` matcher `Bash`.
- **`loomwright/scripts/seed-run-owner.sh`** — keep: both sides canonicalised (`main_root_p="$(cd "$main_root" 2>/dev/null && pwd -P)" || exit 0`) before matching the written path; the seed is written only when the written path is the RUN ROOT's `.supervisor/state.md`; exit 0 always; mirror: `docs/HOOKS.md` run-owner-seed row ("the MAIN worktree's") reworded in the same change (S3); fired by: hooks.json `PostToolUse` matcher `Write|Edit`; pinned by: `test-seed-run-owner.sh`.
- **`loomwright/scripts/read-token-ledger.sh`**, **`loomwright/scripts/run-lock.sh`** — keep: explicit overrides first (`if [ -z "$ROOTS" ]; then` / `if [ -z "$ROOT" ]; then`) and the `$PWD` fallback (`[ -n "$main_root" ] || main_root="$PWD"`); `run-root.sh` sourced only inside the no-override branch, absent ⇒ `$PWD`; run-lock's `# mkdir-ok:` justification lines untouched (`scripts/test-check-mkdir-lock.sh` copies run-lock.sh standalone); pinned by: `test-run-lock.sh`, `test-read-token-ledger.sh` (copies `read-token-ledger.sh` alone into `$PIM`/`$PIN`), `test-janitor-report.sh`, `test-migrate-branch-mode.sh` (`--root`).
- **`loomwright/scripts/hook-dispatch-on-pr-create.sh`** — keep: `emit_pr_created() (` is a subshell called as `emit_pr_created >/dev/null 2>&1 || true` — record only, it never changes the dispatch gate or the exit status; only `root="$(loom_main_root)" || exit 0` becomes `lw_run_root`; fired by: hooks.json `PostToolUse` matcher `Bash`; pinned by: `test-hook-dispatch-on-pr-create.sh`, `test-progress-state.sh` case 22 (`DISPATCH_WRAPPER`).
- **`loomwright/scripts/dispatch-pr-review.sh`** — keep: `bash "$(dirname "$0")/worktree-audit.sh" note created "$WT_PATH" 2>/dev/null || true` and every fail-safe teardown path; the new mark call is fail-safe the same way (missing `run-root.sh` ⇒ `log` one line, continue), because `test-worktree-salvage.sh` (`cp "$DISPATCH" "$NOTOOL/dispatch-pr-review.sh"`) and `test-dispatch-pr-review.sh` (`cp "$DISPATCH" "$MUTD46B/dispatch-pr-review.sh"`) run copies without it.
- **`loomwright/scripts/check-children-settled.sh`** — keep: the closed `--all` status set (`settled|unsettled|no_identity_rows` + `unverifiable`) and the host-mode block (`if [ "${LOOMWRIGHT_HOST_MODE:-}" = "1" ]; then`) mapping; an absolute `--log` read as given; mirror: `docs/result-schemas/agent-lifecycle-jsonl.md` `--all` shape is unchanged (reason values are additive); pinned by: `test-check-children-settled.sh`.
- **`loomwright/scripts/supervisor-next-step.sh`** — keep: `cd "$ROOT" 2>/dev/null || sn_die2` and `ROOT="$(pwd -P)"`; `finalize-children`'s `settled|no_identity_rows) st_set children_check "$s"; NEXT=finalize-merge ;;` arm; `sn_test_guard`'s `main_root` becomes `lw_repo_main` with identical output; reuse: `$HERE/run-root.sh`; pinned by: `test-supervisor-next-step.sh` (`build_mutant` symlinks every other script into the mutant dir, so `run-root.sh` resolves there).
- **`loomwright/scripts/guard-finalize-publish.sh`** — fired by: hooks.json `PreToolUse` matcher `Bash` (every Bash call); keep: fail-CLOSED leaf, hooks.json `"command": "bash \"${CLAUDE_PLUGIN_ROOT}/scripts/guard-finalize-publish.sh\""` with NO `|| true` and `"onFailure": "block"` (`test-guard-onfailure.sh`, `test-build-capabilities.sh` (H)); `allow() { exit 0; }` exactly; the cheap pre-filter `IFS= read -r -d '' PAYLOAD || true` before any fork; the `HELPER_OK` pattern (`. "$HERE/loom-log-owner.sh" 2>/dev/null && HELPER_OK=1`) and `deny "guard_unavailable: loom-log-owner.sh missing"`; the `loom_run_owner_seed` body `KEPT BYTE-IDENTICAL`; no `worktree list --porcelain` text in the file; every KNOWN LIMITS item stays listed; pinned by: `test-guard-finalize-publish.sh` (UNKNOWN_CASES, QUOTED_PAREN_CASES, F3/F4 mutants, `! grep -q 'worktree list --porcelain' "$GUARD"`), `test-host-mode.sh` (c2), `test-check-permission-files.sh` (`cp "$GUARD" "$HERE/loom-log-owner.sh" "$HERE/host-mode.sh" "$TMP/g/"` — must also copy `run-root.sh`).
- **`loomwright/agents/execute-manager.md`**, **`loomwright/skills/async-orchestration/SKILL.md`** — keep: the LITERAL worktree-add command forms ("write the LITERAL project name … never `$(basename $(pwd))`: the worktree audit observer parses the command string unexpanded") — the `mark` call is its own line after each add, never folded into the add command; no history reference added (`check-prompt-history-refs.sh` baseline may only go down); token budgets per `check-token-budget.sh`.
- **`loomwright/scripts/test-guard-finalize-publish.sh`**, **`test-progress-state.sh`**, **`test-host-mode.sh`**, **`test-check-permission-files.sh`**, **`test-supervisor-next-step.sh`**, **`test-hook-dispatch-on-pr-create.sh`** — keep: every existing leg's expected result; a fixture worktree that STANDS FOR a Supervisor/worker worktree is marked with `run-root.sh mark` (`test-progress-state.sh` case 11 `$WT11` and any case-12 worktree, `test-guard-finalize-publish.sh` F3's `$WT` / `$WT2` (mutant `m-f3a`) and the review-drain siblings `$SIB` / `$SIB2` (mutant `m-f3c`)); a fixture that stands for a host/foreign worktree (`$FWT`, `$MWT`, `test-host-mode.sh` (i)) stays UNMARKED; every `mutant` keeps `changed=1` (its `sed` needle updated to the new text).

## Closed enumerations touched

> Sibling grep at base `a755bba`: `grep -rnF 'gate_dir_unresolvable' --exclude=CHANGELOG.md --exclude-dir=.supervisor --exclude-dir=.git .` → 6 hits in 3 files; `grep -rnF 'host_gate_unresolvable' …` → 1 hit in 1 file.

- **`run_root_link_dangling`** (siblings: write-marker refusal `gate_dir_unresolvable`; `check-children-settled.sh` unverifiable reason `host_gate_unresolvable`) — must be named in:
  - `loomwright/scripts/guard-finalize-publish.sh` — the header's write-marker refusal list ("write-marker refuses `gate_dir_unresolvable`") — extend.
  - `loomwright/scripts/check-children-settled.sh` — the header's unverifiable reason list (`"reason":"bad_args"|"jq_missing"`) — extend with `run_root_link_dangling` AND the already-emitted but unlisted `host_gate_unresolvable`.
  - `loomwright/agents/supervisor.md` — "On `unverifiable` (`jq_missing`/`bad_args`): fail CLOSED" (the source SV-094 quotes) — no change: routed on status, the reasons are examples only.
  - `loomwright/docs/loop-inventory/supervisor.md` — row SV-685 ("`status: \"unverifiable\"` (`jq_missing`)") — no change: inventory quote routed on status.
  - `loomwright/docs/supervisor-legacy-phases.md` — the legacy point-5 text naming `unverifiable` reasons — no change: legacy-path text routed on status.
  - `loomwright/skills/async-orchestration/finalize.md` — step 1 point 5 (`unverifiable` ⇒ the SUP-CHILDREN ask / `children_unsettled`) — no change: routes on status, names no reason.
  - `loomwright/docs/HOOKS.md` — the finalize-publish guard row and the host-mode D1 paragraph (line naming `gate_dir_unresolvable`) — extend the guard row.
  - `loomwright/scripts/test-host-mode.sh` — asserts `gate_dir_unresolvable` text only — no change: not a list of reasons.
  - `loomwright/scripts/supervisor-next-step.sh` — passes any refusal reason through verbatim (`write-marker refused (${reason:-exit $rc})`) — no change: not a closed list.
  - `loomwright/agents/execute-manager.md` — the comment "`jq_missing` / `bad_args` — fail CLOSED; an unrun check is not a pass." under the per-subtask `check-children-settled.sh --agent-id` join — no change: it names examples of `unverifiable`, and the routing is on the status (`unverifiable` ⇒ fail CLOSED), which a new reason inherits.
  - `loomwright/docs/loop-inventory/supervisor.md` — row SV-094 ("On `unverifiable` (`jq_missing`/`bad_args`): fail CLOSED") — no change: an inventory row quoting `agents/supervisor.md` verbatim, routed on status; it is regenerated from that source, never hand-extended.
  - `loomwright/docs/HOOKS.md` line naming `jq_missing` in the arm-backstop row — no change: that row is the guard-arm (`guard-test-integrity.sh`) leaf, not `check-children-settled.sh`'s reason list.

## Pin mutations

| Pin | Mutation (one line, applied to the code the pin protects) |
|-----|-------------------------------------------------------------|
| `loomwright/scripts/test-run-root.sh` — own root: unmarked linked worktree resolves to itself | make `lw_run_root` print the first `worktree list --porcelain` entry instead of `T` in `loomwright/scripts/run-root.sh` ⇒ the leg reads the primary |
| `loomwright/scripts/test-run-root.sh` — marked worktree resolves to its run root | make `lw_run_root` skip reading the `loomwright-run-root` link file in `loomwright/scripts/run-root.sh` ⇒ prints the worker worktree |
| `loomwright/scripts/test-run-root.sh` — dangling link ⇒ return 3 + one `run_root_link_dangling:` line | delete the existence/toplevel/common-dir check of `R` in `loomwright/scripts/run-root.sh` ⇒ prints the missing path, return 0 |
| `loomwright/scripts/test-run-root.sh` — `mark` refuses the primary checkout (exit 2, nothing written) | delete the `--absolute-git-dir` = `--git-common-dir` refusal in `run-root.sh mark` ⇒ writes a link into the primary's `.git/` |
| `loomwright/scripts/test-run-root.sh` — per-writer location legs (one per writer in Touches) | put that writer's old inline first-entry block back (e.g. `main_root="$(git worktree list --porcelain 2>/dev/null \| sed -n '1s/^worktree //p')"` in `loomwright/scripts/emit-agent-identity.sh`) ⇒ its linked-worktree leg writes under the primary |
| `loomwright/scripts/test-run-root.sh` — dangling link: writer writes nothing, exit 0 | delete the return-3 `exit 0` branch in `loomwright/scripts/emit-progress-event.sh` ⇒ it writes under the worktree's own `.supervisor/` |
| `loomwright/scripts/test-guard-finalize-publish.sh` — the 10 `UNKNOWN_CASES` legs `own session, unknown target [...] -> denied` | drop the unknown-target `lw_repo_run_roots` union from `CHECK_ROOTS` in `loomwright/scripts/guard-finalize-publish.sh` ⇒ all 10 legs allowed (session root `$FWT` not live) |
| `loomwright/scripts/test-guard-finalize-publish.sh` — `own session: cd <run checkout> from a foreign worktree -> denied` | drop the per-target roots (`CHECK_ROOTS` = `SESSION_ROOT` only) in `loomwright/scripts/guard-finalize-publish.sh` ⇒ allowed |
| `loomwright/scripts/test-guard-finalize-publish.sh` — new leg: project dir = the PRIMARY (its own live run on another branch, so out of scope by the branch rule); the command is the KNOWN target `git -C <linked> push`, where the unmarked linked worktree holds its OWN live run on its checked-out branch ⇒ judged on the linked run's state (denied without the linked run's marker, allowed with it) | resolve per-target roots with `lw_repo_main` instead of `lw_run_root` in `loomwright/scripts/guard-finalize-publish.sh` ⇒ reads the primary's state (scoped out by branch ⇒ allowed without a marker) |
| `loomwright/scripts/test-guard-finalize-publish.sh` — new leg: session project dir is a worktree with a dangling link ⇒ denied `run_root_link_dangling` | delete the return-3 deny line in `resolve_root` of `loomwright/scripts/guard-finalize-publish.sh` ⇒ falls back to `$PROJ`, allowed |
| `loomwright/scripts/test-guard-finalize-publish.sh` — mutant `m-f3a` (retargeted) | a copy of `run-root.sh` beside the guard whose `lw_run_root` ignores the link (prints `T` only) ⇒ the marked `$WT2` push is allowed (rc 0); must remove resolution for BOTH the session root and the per-target roots, since both call `lw_run_root` |
| `loomwright/scripts/test-guard-finalize-publish.sh` — mutant `m-f3c` (needle updated) | delete the detached-sibling out-of-scope line (`top` ≠ `R` and empty branch ⇒ out) in `publish_in_scope` of `loomwright/scripts/guard-finalize-publish.sh` ⇒ the marked `$SIB2` push is denied |
| `loomwright/scripts/test-guard-finalize-publish.sh` — pin `main-worktree anchoring sources the shared … rule (not restated)` moved to `lw_run_root` in the guard and in `emit-lifecycle.sh`, keeping `! grep -q 'worktree list --porcelain' "$GUARD"` | paste a `git worktree list --porcelain` first-entry read into `loomwright/scripts/guard-finalize-publish.sh` ⇒ red |
| `loomwright/scripts/test-supervisor-next-step.sh` — new leg: the run lives in an unmarked linked worktree (driver `--root` = that worktree), its child ended in that worktree's log, and the primary holds no log for the session ⇒ the leg asserts `children_check` is exactly `settled` (not `no_identity_rows`) | build the absolute `--log` from `lw_repo_main "$ROOT"` instead of `lw_run_root "$ROOT"` in `finalize-children` of `loomwright/scripts/supervisor-next-step.sh` ⇒ reads the primary's missing log, so the result is not `settled` (`no_identity_rows` or unsettled) and the leg goes red |
| `loomwright/scripts/test-guard-finalize-publish.sh` — new write-marker leg: run in a linked worktree ⇒ marker written, `children_check: settled` | anchor `resolve_root` on `lw_repo_main` in `loomwright/scripts/guard-finalize-publish.sh` ⇒ `no_active_session` / `session_log_missing` |
| `loomwright/scripts/test-hook-dispatch-on-pr-create.sh` — new leg: `pr_created` lands in the linked run root's log | flip `lw_run_root` back to `loom_main_root` in `emit_pr_created` of `loomwright/scripts/hook-dispatch-on-pr-create.sh` ⇒ lands in the primary (or nowhere) |
| `loomwright/scripts/test-run-root.sh` — AC3 grep leg over the Touches writers/readers/guard | add a `loom_main_root` state-root call to `loomwright/scripts/emit-lifecycle.sh` ⇒ red |
| `loomwright/scripts/test-run-root.sh` — `lw_repo_run_roots` skips a prunable (deleted) entry and a dangling-link entry | drop the existing-directory test on each listed path in `lw_repo_run_roots` of `loomwright/scripts/run-root.sh` ⇒ the deleted path is printed |
| `loomwright/scripts/test-run-root.sh` — `lw_repo_run_roots` returns 4 when the list command fails inside a repo (stubbed `git` on PATH that fails only `worktree list`) | delete the return-4 branch of `lw_repo_run_roots` in `loomwright/scripts/run-root.sh` ⇒ returns 0 with no output |
| `loomwright/scripts/test-run-root.sh` — `mark` refuses a worktree equal to the resolved root, an unresolvable `<dir>`, and a worktree of another repository (exit 2, no link file) | delete each refusal in `run-root.sh mark` (one mutant per refusal) ⇒ a link file is written |
| `loomwright/scripts/test-run-root.sh` (S3 leg) — `check-children-settled.sh --all` with a RELATIVE `--log`, run from a marked worker worktree whose run root holds a settled log ⇒ `settled` | make `check-children-settled.sh` read a relative `--log` against the cwd instead of `lw_run_root` in `loomwright/scripts/check-children-settled.sh` ⇒ `no_identity_rows` (log missing in the worktree) |
| `loomwright/scripts/test-run-root.sh` (S3 leg) — `check-children-settled.sh` from a worktree with a dangling link ⇒ `unverifiable`, reason `run_root_link_dangling` | delete the return-3 branch in `loomwright/scripts/check-children-settled.sh` ⇒ reads the cwd-relative log (`no_identity_rows`) |
| `loomwright/scripts/test-guard-finalize-publish.sh` — new leg: unknown target with `lw_repo_run_roots` failing (stubbed `git` failing only `worktree list`) ⇒ denied `guard_unavailable: cannot list the repo's worktrees` | delete the return-4 deny line in `loomwright/scripts/guard-finalize-publish.sh` ⇒ allowed (session root not live) |
| `loomwright/scripts/test-guard-finalize-publish.sh` — new write-marker leg: project dir is a worktree with a dangling link ⇒ refuses `run_root_link_dangling`, no marker | delete the write-marker `refuse "run_root_link_dangling"` line in `loomwright/scripts/guard-finalize-publish.sh` ⇒ falls back to `$PROJ` and refuses `no_active_session` instead (reason assertion red) |
| `loomwright/scripts/test-guard-finalize-publish.sh` — new #937 leg: pending spawn in the primary, KNOWN-target push of its own branch from an unmarked foreign worktree session (project dir = that worktree) ⇒ allowed (deliberate change: the foreign worktree is its own run root, per AC5); and the same push with project dir = the primary ⇒ still denied `automate_run_unrun` (session root is the primary) | add the target's `lw_repo_main` back to the run-spawn roots in `run_spawn_gate` of `loomwright/scripts/guard-finalize-publish.sh` ⇒ the first leg is denied |

## Subtask Structure

| # | Title | Acceptance Criteria Subset | Est. Files (modify/create) | Skills | Status |
|---|-------|---------------------------|---------------------------|--------|--------|
| 1 | Resolver `run-root.sh` + `loom_main_root` delegate + marking at creation + contract doc + changelog | AC2 (marking half), AC3 (resolver exists), AC9 (resolver half), AC11 (resolver half), AC13 (fragment) | 6 modify, 3 create | `skills/async-orchestration/SKILL.md`, `skills/quality-checklist/SKILL.md` | LAUNCHABLE |
| 2 | State/log/ledger/identity/lock/lifecycle/pr_created writers on `lw_run_root` + location legs + incident-replay evidence | AC1, AC2 (writer half), AC3 (writer half of the grep leg), AC9, AC10, AC11 (writer half), AC12 | 14 modify, 1 create | `skills/state-management/SKILL.md`, `skills/quality-checklist/SKILL.md` | BLOCKED (by #1) |
| 3 | FINALIZE readers + finalize-publish guard per-root scope + HOOKS.md | AC3 (reader/guard half), AC4, AC5, AC6, AC7, AC8, AC11 (guard/reader half), AC13 | 9 modify, 0 create | `skills/async-orchestration/SKILL.md`, `skills/quality-checklist/SKILL.md` | BLOCKED (by #2) |

**Suites each subtask runs beyond `bash scripts/ci-local.sh --affected`:** S1 — `test-run-root.sh`, `test-check-mkdir-lock.sh`, `test-dispatch-pr-review.sh`, `test-worktree-salvage.sh`, `test-worktree-audit.sh`, `check-token-budget.sh`, `check-prompt-history-refs.sh`. S2 — `test-run-root.sh`, `test-progress-state.sh`, `test-token-ledger.sh`, `test-read-token-ledger.sh`, `test-run-lock.sh`, `test-seed-run-owner.sh`, `test-close-stranded-run.sh`, `test-emit-lifecycle.sh`, `test-phase-timing.sh`, `test-hook-dispatch-on-pr-create.sh`, `test-host-mode.sh`, `test-janitor-report.sh`, `test-migrate-branch-mode.sh`, `test-insights.sh`, `test-citation-drift.sh`, `test-check-mkdir-lock.sh`. S3 — `test-guard-finalize-publish.sh`, `test-guard-onfailure.sh`, `test-check-permission-files.sh`, `test-check-children-settled.sh`, `test-supervisor-next-step.sh`, `test-host-mode.sh`, `test-build-capabilities.sh`, `test-release-refold.sh`, `test-run-root.sh`, `scripts/check-doc-currency.sh`.

**Expected red between subtasks — Subtask 3 explicit work (owner decision, Launch Pad Phase 6, 2026-11-29):** after Subtask 1, `test-guard-finalize-publish.sh` (its `cp "$HERE/loom-log-owner.sh" …` fixture lines) and `test-check-permission-files.sh` (`cp "$GUARD" "$HERE/loom-log-owner.sh" "$HERE/host-mode.sh" "$TMP/g/"`) copy `loom-log-owner.sh` without `run-root.sh`. After Subtask 2, the pin `main-worktree anchoring sources the shared loom_main_root rule (not restated)` still greps `loom_main_root` in `emit-lifecycle.sh`. Subtasks 1 and 2 record these two suites as expected red, never as a deviation, and never edit them outside their lanes. Subtask 3 must: copy `run-root.sh` into every such fixture in both suites, and move that pin to `lw_run_root` in both halves (guard and `emit-lifecycle.sh`), keeping `! grep -q 'worktree list --porcelain' "$GUARD"`. Phase 4.5 must see both suites green on the integrated diff.

### Subtask Contracts

```yaml
# Subtask 1
provides:
  - {kind: "file", path: "loomwright/scripts/run-root.sh"}
  - {kind: "symbol", path: "loomwright/scripts/run-root.sh", name: "lw_run_root"}
  - {kind: "symbol", path: "loomwright/scripts/run-root.sh", name: "lw_repo_main"}
  - {kind: "symbol", path: "loomwright/scripts/run-root.sh", name: "lw_repo_run_roots"}
  - {kind: "symbol", path: "loomwright/scripts/run-root.sh", name: "run_root_link_dangling"}
  - {kind: "file", path: "loomwright/scripts/test-run-root.sh"}
  - {kind: "symbol", path: "loomwright/scripts/loom-log-owner.sh", name: "lw_repo_main"}
  - {kind: "symbol", path: "loomwright/agents/execute-manager.md", name: "run-root.sh"}
  - {kind: "symbol", path: "loomwright/skills/async-orchestration/SKILL.md", name: "run-root.sh"}
  - {kind: "symbol", path: "loomwright/scripts/dispatch-pr-review.sh", name: "run-root.sh"}
  - {kind: "file", path: "changelog.d/one-run-root.md"}
requires: []
lanes:
  - "loomwright/scripts/run-root.sh"
  - "loomwright/scripts/test-run-root.sh"
  - "loomwright/scripts/loom-log-owner.sh"
  - "loomwright/scripts/dispatch-pr-review.sh"
  - "loomwright/agents/execute-manager.md"
  - "loomwright/skills/async-orchestration/SKILL.md"
  - "loomwright/docs/ARCHITECTURE_CONTRACTS.md"
  - "loomwright/docs/prompt-token-budgets.json"
  - "changelog.d/one-run-root.md"
external_requires:
  - "git >= 2.31 (rev-parse --path-format=absolute, already used by the touched scripts)"

# Subtask 2
provides:
  - {kind: "symbol", path: "loomwright/scripts/build-state.sh", name: "lw_run_root"}
  - {kind: "symbol", path: "loomwright/scripts/emit-progress-event.sh", name: "lw_run_root"}
  - {kind: "symbol", path: "loomwright/scripts/emit-token-ledger.sh", name: "lw_run_root"}
  - {kind: "symbol", path: "loomwright/scripts/emit-agent-identity.sh", name: "lw_run_root"}
  - {kind: "symbol", path: "loomwright/scripts/emit-lifecycle.sh", name: "lw_run_root"}
  - {kind: "symbol", path: "loomwright/scripts/reproject-state-on-terminal.sh", name: "lw_run_root"}
  - {kind: "symbol", path: "loomwright/scripts/seed-run-owner.sh", name: "lw_run_root"}
  - {kind: "symbol", path: "loomwright/scripts/close-stranded-run.sh", name: "lw_run_root"}
  - {kind: "symbol", path: "loomwright/scripts/read-token-ledger.sh", name: "lw_run_root"}
  - {kind: "symbol", path: "loomwright/scripts/run-lock.sh", name: "lw_run_root"}
  - {kind: "symbol", path: "loomwright/scripts/hook-dispatch-on-pr-create.sh", name: "lw_run_root"}
  - {kind: "file", path: "docs/evidence/one-run-root-incident-replay.md"}
  - {kind: "symbol", path: "docs/evidence/one-run-root-incident-replay.md", name: "Verdict: PASS for Validation 3"}
  - {kind: "symbol", path: "docs/evidence/one-run-root-incident-replay.md", name: "Verdict: PASS for Validation 4"}
requires:
  - {from: "1", kind: "symbol", path: "loomwright/scripts/run-root.sh", name: "lw_run_root"}
  - {from: "1", kind: "file", path: "loomwright/scripts/test-run-root.sh"}
lanes:
  - "loomwright/scripts/build-state.sh"
  - "loomwright/scripts/emit-progress-event.sh"
  - "loomwright/scripts/emit-token-ledger.sh"
  - "loomwright/scripts/emit-agent-identity.sh"
  - "loomwright/scripts/emit-lifecycle.sh"
  - "loomwright/scripts/reproject-state-on-terminal.sh"
  - "loomwright/scripts/seed-run-owner.sh"
  - "loomwright/scripts/close-stranded-run.sh"
  - "loomwright/scripts/read-token-ledger.sh"
  - "loomwright/scripts/run-lock.sh"
  - "loomwright/scripts/hook-dispatch-on-pr-create.sh"
  - "loomwright/scripts/test-progress-state.sh"
  - "loomwright/scripts/test-hook-dispatch-on-pr-create.sh"
  - "loomwright/scripts/test-host-mode.sh"
  - "loomwright/scripts/test-run-root.sh"
  - "docs/evidence/one-run-root-incident-replay.md"
external_requires: []

# Subtask 3
provides:
  - {kind: "symbol", path: "loomwright/scripts/check-children-settled.sh", name: "lw_run_root"}
  - {kind: "symbol", path: "loomwright/scripts/supervisor-next-step.sh", name: "lw_run_root"}
  - {kind: "symbol", path: "loomwright/scripts/guard-finalize-publish.sh", name: "lw_repo_run_roots"}
  - {kind: "symbol", path: "loomwright/scripts/guard-finalize-publish.sh", name: "run_root_link_dangling"}
  - {kind: "symbol", path: "loomwright/scripts/test-guard-finalize-publish.sh", name: "UNKNOWN_CASES"}
  - {kind: "symbol", path: "loomwright/scripts/test-check-permission-files.sh", name: "run-root.sh"}
  - {kind: "symbol", path: "loomwright/docs/HOOKS.md", name: "run-root.sh"}
requires:
  - {from: "1", kind: "symbol", path: "loomwright/scripts/run-root.sh", name: "lw_repo_run_roots"}
  - {from: "2", kind: "symbol", path: "loomwright/scripts/emit-progress-event.sh", name: "lw_run_root"}
  - {from: "2", kind: "symbol", path: "loomwright/scripts/hook-dispatch-on-pr-create.sh", name: "lw_run_root"}
lanes:
  - "loomwright/scripts/check-children-settled.sh"
  - "loomwright/scripts/supervisor-next-step.sh"
  - "loomwright/scripts/guard-finalize-publish.sh"
  - "loomwright/scripts/test-guard-finalize-publish.sh"
  - "loomwright/scripts/test-supervisor-next-step.sh"
  - "loomwright/scripts/test-check-permission-files.sh"
  - "loomwright/scripts/test-host-mode.sh"
  - "loomwright/scripts/test-run-root.sh"
  - "loomwright/docs/HOOKS.md"
external_requires: []
```

## Parallelism Analysis

### Dependency Graph
```
Subtask 1 ──→ Subtask 2 ──→ Subtask 3
```

### File Overlap Matrix

| Group A | Group B | Overlapping Files | Serialize? |
|---------|---------|-------------------|------------|
| Subtask 1 | Subtask 2 | `loomwright/scripts/test-run-root.sh` | YES (2 requires 1) |
| Subtask 2 | Subtask 3 | `loomwright/scripts/test-run-root.sh`, `loomwright/scripts/test-host-mode.sh` | YES (3 requires 2) |
| Subtask 1 | Subtask 3 | `loomwright/scripts/test-run-root.sh` | YES (transitive) |

### Batch Plan
- **Batch 1:** Subtask 1
- **Batch 2:** Subtask 2 (after Subtask 1)
- **Batch 3:** Subtask 3 (after Subtask 2: its FINALIZE legs need the writers to put the log under the run root)
- **Recommended workers:** 1
- **Estimated batches:** 3

## Skill References

| Subtask | Skills |
|---------|--------|
| 1 | `skills/async-orchestration/SKILL.md`, `skills/quality-checklist/SKILL.md` |
| 2 | `skills/state-management/SKILL.md`, `skills/quality-checklist/SKILL.md` |
| 3 | `skills/async-orchestration/SKILL.md`, `skills/quality-checklist/SKILL.md` |

## Risk Assessment

| Risk | Impact | Mitigation |
|------|--------|------------|
| Feasibility (Phase 2.5): large change set across ~33 files | MEDIUM | `context-bound` split into 3 sequential subtasks; each runs its named suites plus `ci-local.sh --affected` |
| Feasibility (Phase 2.5): `loomwright/docs/HOOKS.md` is outside Touches but states the old main-worktree anchoring | MEDIUM | Asked once at Launch Pad Phase 6 (`LP-SCOPE`); on acceptance it is recorded in `## Scope widening`, and S3 rewrites the guard row's "Where" sentence and the run-owner-seed row |
| The finalize-publish guard is a fail-CLOSED `PreToolUse[Bash]` leaf; a regression either lets a publish through or blocks every push. Three earlier plan reviews failed on its scope alone | HIGH | Design D4 is binding and step-by-step; AC6–AC8 + the 10 `UNKNOWN_CASES` legs + the pin-mutation rows for the unknown-target union, per-target roots, `lw_repo_main` substitution and dangling deny; `test-guard-onfailure.sh` stays green |
| Step (ii) now reads the full worktree list when the session root holds no live run (every push/create payload in a linked worktree) | LOW | Only after the cheap `push`/`create` pre-filter; non-repo project dirs skip it (the empty-PATH inert leg pins that) |
| `run-lock.sh` per-checkout: two `/automate` runs in two worktrees of one repo no longer share one lock (they shared it only because both wrote into the primary) | MEDIUM | The owner rule is "root = the run's checkout"; each run now has its own state, so the shared lock no longer guards shared state. Stated in the changelog fragment and the ARCHITECTURE_CONTRACTS paragraph |
| A worker worktree that is not marked (a prose step skipped) writes into its own `.supervisor/` instead of the run's | MEDIUM | `mark` is its own command line after each add in both prose surfaces; a non-zero exit stops that worker's spawn; `test-run-root.sh` pins `run-root.sh` mentions at each worktree-add site in `execute-manager.md` and `async-orchestration/SKILL.md` |
| Standalone test copies of touched scripts (no `run-root.sh` beside them) change behaviour | MEDIUM | Ledger/lock fall back to `$PWD`; dispatch's mark is fail-safe; `test-check-permission-files.sh` and the guard suite copy `run-root.sh`; the copy-users are in the suite lists above |
| The `emit-token-ledger.sh:128` citation pin (in `CLAUDE.md`, outside Touches) drifts | MEDIUM | Touched-file invariant: the anchoring replacement keeps the same line count; `test-citation-drift.sh` in S2's suite list |
| Host mode gives a different answer | LOW | `host-mode.sh` (unchanged, Part A2) normalises any worktree root to the main worktree for the gate dir; `test-host-mode.sh` in S2 and S3 |
| Prior churn (postmortem ledger): `ARCHITECTURE_CONTRACTS.md` (87), `prompt-token-budgets.json` (40), `async-orchestration/SKILL.md` (22), `HOOKS.md` (15), `execute-manager.md` (14); `self_heal_miss` recurred | HIGH | Recurring classes `drain_churn`, `self_heal_churn`, `convention_mismatch`: keep doc edits minimal and anchored, re-measure token budgets in the same subtask, run `check-doc-currency.sh` and `check-token-budget.sh` before hand-back |

## Configuration
- **Workers:** 1
- **Mode:** sequential
- **Estimated batches:** 3
- **Base Branch:** main
- **Split reason:** context-bound

## Plan Review
- **Decision:** PASS (attempt 3/3); requirement_fit: fulfils. Attempts 1 and 2 were PASS with issues at the MEDIUM fix floor, refined each time.
- **Deferred (MEDIUM):** suites outside the earlier subtasks' lanes go red between subtasks (`test-guard-finalize-publish.sh`, `test-check-permission-files.sh`). Owner's direction at save: make it explicit Subtask 3 work. It is recorded above under Subtask Structure ("Expected red between subtasks"). This note was added after the 3rd review, at the owner's instruction, and was not re-reviewed.
- **Scope widening:** `loomwright/docs/HOOKS.md` accepted by the owner (`LP-SCOPE`).

## Handoff
```
/supervisor job: .supervisor/jobs/pending/2026-11-29-one-run-root-state-logs-ledger.md
```

## Outcome
- **Status:** completed_with_escalation
- **Completed:** 2026-11-28T22:53:44Z
- **PR:** https://github.com/vikashruhilgit/loomwright/pull/1016
- **Branch:** feature/one-run-root-state-logs-ledger
- **Files changed:** 32
- **Heal loop ran:** true
- **Heal decision:** ESCALATED
- **Heal iterations:** 1
- **Heal reason:** needs_human
- **Heal remaining issues:** 2
- **Red team advisory:** disabled
- **Until-mergeable dispatched:** false
- **Test guard:** unarmed (marker_missing)
- **Summary:** One run root: new run-root.sh (lw_run_root / lw_repo_main / lw_repo_run_roots / mark); 11 writers, the FINALIZE readers and guard-finalize-publish resolve .supervisor/ through it; worker worktrees marked at creation. Heal round 1 fixed 4 issues (8fc77f7), and round 2 confirmed the fixes. Escalated on 2 issues: the owner's sign-off on the guard rewrite (D4), and a MEDIUM about the async-orchestration mark-line path. children_check was skipped by the owner because the installed hooks wrote the session log to the primary checkout. The owner also authorised correcting the worktree state.md Session branch. The main checkout's state.md was overwritten by this session's hooks (branch main / status failed) and is stale.

## Not verified
- **Execute Manager / async-orchestration prose mark steps in a live Supervisor run** — needs a multi-step Supervisor flow; pinned by the test-run-root.sh prose leg only (subtask 1)
- **live /supervisor or /automate run started in a linked worktree** — only scripted hook-entry replays (evidence file) (subtask 2)
- **live /supervisor FINALIZE point 5 and the PreToolUse guard in a real linked-worktree run** — covered only by scratch-repo legs (subtask 3)
