# Architecture Contracts

> Single source of truth for agent capabilities, budgets, hooks, state ownership, and performance targets.
> Referenced by all agents and hooks. Consolidates rules currently spread across multiple files.

---

## Minimum Claude Code CLI version

**No manifest field exists for this (verified, red-team-hardening item 08):** `claude plugin validate --strict` on a probe manifest confirmed `minClaudeCodeVersion`, `engines`, and `requiresVersion` are all `"Unknown field … Claude Code ignores it at load time"` — the plugin-manifest schema (`name`/`version`/`description`/`author`/`license`/`keywords`) has no field the runtime enforces a floor against, so a manifest-level gate is not possible today. This is documented here (and in `README.md`'s Prerequisites) instead of inventing one.

**Practical floor:** Loomwright depends on hook payload fields the CLI does not document as stable (`agent_transcript_path`, `last_assistant_message`, `stop_hook_active`, `agent_id`, `agent_type` — see `docs/PITFALLS.md` and the `SubagentStop payload shape` memory lesson) and on the command-hook decision shape (`{"decision":"block","reason":"…"}` on Stop/SubagentStop/PostToolUse/UserPromptSubmit, `hookSpecificOutput.permissionDecision` on PreToolUse) probed live against **Claude Code v2.1.278** on 2026-09-21 (fixture: `loomwright/scripts/fixtures/subagentstop-decision-shape-probe.json`). That is the last version this plugin's hook contracts were empirically re-verified against, not a hard-enforced minimum — an older CLI may still work if its hook payload shape happens to match; there is no mechanism to detect a mismatch other than a hook silently no-op'ing (`loomwright/scripts/test-hook-payload-contract.sh` catches an upstream field RENAME once fixtures are re-recorded, not an old CLI missing a field it never had). **Recommendation: run a Claude Code release from 2026-09-21 or later.**

---

## Agent Capability Matrix

| Agent | Spawn | Write | Bash | Review | Tests | State | Model |
|-------|-------|-------|------|--------|-------|-------|-------|
| Supervisor | yes | yes | yes | no | no | via Context-Keeper | inherit |
| Execute Manager | yes | no | yes | no | no | via Context-Keeper | inherit |
| Worker | no | yes | yes (+ LSP) | no | yes | no | inherit |
| Code Reviewer | no | no | yes (+ LSP) | yes | no | no | inherit (effort: high, permissionMode: plan) |
| Context-Keeper | no | yes | no | no | no | sole writer (parallel path) | haiku |
| Launch Pad | yes (plan-reviewer only) | yes | yes (+ LSP) | no | no | jobs/pending/ | inherit |
| Product Owner | no | yes (observed effective — `memory: project` grant, not blocked) | yes | no | no | no | inherit |
| Orchestrator | no | no (control case — no `memory:`, so no grant; see `disallowedTools` section) | yes | no | no | no | inherit |
| Red Team Reviewer | no | yes (observed effective — `memory: project` grant, not blocked) | yes | no | no | no | inherit |
| Plan Reviewer | no | no | no | yes | no | no | inherit (effort: high) |
| Rubric Grader | no | no | yes (read-only git only) | yes (rubric scoring) | no | no | haiku |
| review-pr-runner | yes (code-reviewer + general-purpose fix worker) | yes (fix worker pushes the PR branch) | yes (`gh`/`git`) | yes (via code-reviewer) | no | no | inherit |

> **review-pr-runner is NEVER `Task`-spawned (AC9).** It must run only as the **main agent of its own session** (`claude --agent loomwright:review-pr-runner`, launched fresh from the plain-`/supervisor` completion tail) or **inline on the main thread** via `/review-pr <pr-url>`. It spawns its own children (`code-reviewer` for review, `general-purpose` for the bounded fix); the rule was written when subagents could not nest. Claude Code now allows nesting three layers deep by default (§"Subagent nesting"), so the rule is retained pending owner review; see agnostic-phase1/06. In the `/autonomous` EVALUATE sense, the review-heal *loop body* runs as a Task step that performs review-and-fix inline — it does NOT `Task`-spawn the `-runner` agent. Canonical contract: `skills/review-heal/SKILL.md`.

## disallowedTools (Defense-in-Depth)

These are **defense-in-depth** restrictions for accidental misuse, NOT security boundaries against adversarial scenarios.

**Since `.supervisor/requirements/final-state/12-4c-unified-tools-lists.md` (unified `tools:` superset across
all agents), every agent below carries a `tools:` allowlist that is byte-identical across the
plugin (`Read, Write, Edit, Glob, Grep, Bash, Task, TaskOutput, LSP, WebSearch, WebFetch`). Each
agent's per-row `disallowedTools` below is derived as `superset − observed effective toolset`, NOT
`superset − previously-declared tools` — Launch Pad, Product Owner and Red Team Reviewer
deliberately omit `Write`/`Edit` from their denylist because the harness's
`memory: project` grant gave them that capability effectively even though their prior declared
`tools:` never listed it; blocking it there would have removed a capability they actually have
today, not merely tidied a list.

> ⚠️ **PROVISIONAL — this row-set carries the weakest evidence in the table, and the hedge belongs
> here too.** The `memory: project` rows below that leave `Write`/`Edit` **unblocked**
> (`launch-pad`, `product-owner`, `red-team-reviewer`) rest on an **environment
> observation, not a CI-verifiable fact** — see `POINTER_AUDIT.md` §"The effective-toolset model, and
> the evidence for it" for the 14-row table and its method. `shared-agent-prefix.md` and
> `POINTER_AUDIT.md` both hedge this; **this table previously did not, and that inconsistency was the
> finding** — the unhedged version is what actually drives three agents' shipped `disallowedTools`.
> Two things remain genuinely open: (a) whether the grant is a *scoped memory-directory* capability
> rather than the general-purpose `Write`/`Edit` tools — different blast radii, and the observation
> of registered tool *names* does not settle it; and (b) whether the repo's fail-closed posture
> argues for blocking these three regardless, accepting a memory-write break as an observable
> regression to fix explicitly. **Treat the permissive choice as provisional pending real
> verification**, not as settled. `red-team-reviewer` audits untrusted input, which is what makes
> (a) worth resolving rather than assuming.

| Agent | disallowedTools | Rationale |
|-------|----------------|-----------|
| Code Reviewer | Write, Edit, NotebookEdit, Task, TaskOutput, WebSearch, WebFetch | Read-only diagnostic reviewer; keeps its pre-existing 3-item denylist, adds the newly-allowlisted spawn/network tools it never used |
| Context-Keeper | Task, TaskOutput, Bash, Glob, Grep, LSP, WebSearch, WebFetch | Sole agent writer of the state file; its `## Session` touch is `initialize`'s one-time seed (`scripts/build-state.sh` projects that block thereafter, and no Supervisor path writes it directly); must never spawn agents or explore |
| Execute Manager | Write, Edit, LSP, WebSearch, WebFetch | First denylist for this agent; non-memory agent, no observed Write/Edit grant |
| Launch Pad | TaskOutput, WebSearch, WebFetch | **`Write`/`Edit` deliberately NOT blocked** — observed effective (see box above) |
| Orchestrator | Write, Edit, Task, TaskOutput, LSP, WebSearch, WebFetch | Read-only planner; no `memory:` declared, so no Write/Edit grant — the control case that shows the grant is tied to `memory: project`, not to plugin agents generally |
| Plan Reviewer | Write, Edit, NotebookEdit, Task, Bash, TaskOutput, LSP, WebSearch, WebFetch | Read-only; no mutation via any path; keeps its pre-existing 5-item denylist |
| Product Owner | Task, TaskOutput, LSP | **`Write`/`Edit` deliberately NOT blocked** — observed effective (see box above) |
| Red Team Reviewer | Task, TaskOutput, LSP | **`Write`/`Edit` deliberately NOT blocked** — observed effective (see box above) |
| review-pr-runner | Write, Edit, TaskOutput, LSP, WebSearch, WebFetch | Non-memory; delegates edits to its `Task`-spawned `general-purpose` fix worker rather than writing itself |
| Rubric Grader | Write, Edit, NotebookEdit, Task, TaskOutput, LSP, WebSearch, WebFetch | Read-only Phase 4.5 grader; advisory only — must never mutate the diff it scores or spawn sub-agents; keeps its pre-existing 4-item denylist |
| Supervisor | LSP, WebSearch, WebFetch | Already declares `Write`/`Edit`/`Task`/`TaskOutput` directly; only the newly-allowlisted items need blocking |
| Worker | Task, TaskOutput, WebSearch, WebFetch | Keeps its pre-existing `Task` block — must never spawn subagents |

**Enforcement-model downgrade — recorded, not shipped silently (accepted for consistency and
canonical ordering, cost stated below).** Both this doc and `AGENT_GUIDELINES.md` describe
`disallowedTools` as defense-in-depth, NOT a security boundary — the `tools:` allowlist was meant to
be the real restriction. Unifying `tools:` to one superset across all agents moves the allowlist
half of enforcement to uniform-by-construction and leaves the denylist carrying the *entire*
restriction for every agent, not just the six that already relied on it. The honest scope split:

- **No change in enforcement strength:** `plan-reviewer`, `rubric-grader` — the denylist was already
  their surviving mechanism before this change (each already carried one, and each already denied
  `Task`). `code-reviewer` belongs here for `Write`/`Edit` (its pre-existing denylist covered them)
  but **not** for `Task`: its old denylist was `Write, Edit, NotebookEdit` only, so its
  subagent-spawn block was 100% allowlist-enforced before this change and is denylist-only after.
  Functionally a no-op — it could not spawn either way — but it is a real transition, and this
  paragraph exists to not understate scope.
- **A genuine reduction:** `orchestrator` and `execute-manager` had **no denylist at all** before this
  change and were 100% allowlist-enforced (both `Write: no` in the Capability Matrix above) — this is
  their first reliance on the denylist. `orchestrator` is the case where the tempting
  "`permissionMode` was already ignored for plugin agents, so the denylist was already the surviving
  mechanism" rationale does **not** even apply: it declares no `permissionMode` at all, so there was
  no dead mechanism to point to — the allowlist itself was live and is what changes here. `review-pr`
  is the same shape but a weaker case (effective `Write: yes` only via its delegated fix worker).
- **Wider than the three read-only roles above, but not uniformly 14-wide:** the downgrade also
  covers tools that were allowlist-excluded on *most*, not all, agents — `TaskOutput` moves from
  allowlist-exclusion to denylist on 12 agents (`supervisor` and `execute-manager` already declared
  it); `LSP` on 10 (`launch-pad`, `code-reviewer`, `worker` and one QA agent already declared it);
  `WebSearch`/`WebFetch` on 12 (`product-owner` and `red-team-reviewer` already declared them); and
  **`Task` on 9** — the five agents that already declared it (`supervisor`, `execute-manager`,
  `launch-pad`, `review-pr` and that same QA agent) are unaffected. `Task` is the most consequential of the
  five, since it governs subagent-spawn capability: of those 9, four (`code-reviewer`, `orchestrator`,
  `product-owner`, `red-team-reviewer`) carried **no prior `Task` denylist**, so their spawn block
  moves from allowlist to denylist here; the other five (`context-keeper`, `plan-reviewer`,
  `rubric-grader`, `worker` and a second QA agent) already denied it explicitly. The per-agent table above
  is the check: a row omits one of these five exactly when that agent already declared it before this
  change. The counts are as of that change; both QA agents have since moved out of the plugin (to
  Selvedge), so the table no longer carries their rows.

---

## Agent Invariants

> Relocated from `CLAUDE.md` §"The Agent Roles" in the v15.21.0 CLAUDE.md diet (content moved,
> never deleted — see `.supervisor/requirements/final-state/09-claude-md-diet-dreaming.md`). This is
> now the authoritative home for the full per-agent invariants, the `/autonomous` orchestration
> shell, the Shared Agent Contract, and the Parallel Execution Model; `CLAUDE.md` keeps only a
> compact name/type/one-line-purpose list plus a pointer here.

| Agent | Type | Spawned by | Codebase-relevant invariants |
|---|---|---|---|
| Launch Pad | user-facing | user | Phase 2.5 feasibility (GO/CAUTION/NO-GO); Phase 5.5 mandatory Plan Review (max 3 spawns per session); writes briefs to `.supervisor/jobs/pending/`. **Requirement-file input:** Phase 2 step 0 — when the `goal:`/`feature:`/`problem:` value is a path **under `.supervisor/requirements/`** to an existing `.md` (resolves via `test -f` against the project root, the Beads-absent Product Owner story target), Launch Pad reads it as the requirement source; any other value (including a bare repo file like `README.md`) stays a literal-string goal. Closes the PO→Launch Pad handoff gap in Beads-optional mode. Also stamps `source_requirement` provenance (`- **Source requirement:** {path}` under the brief `## Environment`) for requirement-file inputs |
| Supervisor | user-facing | user | v4 + **Phase 1.5 PRE-FLIGHT SYNC** (remote-state reconciliation between ACQUIRE and PLAN — classifies the requested work CLEAR/OVERLAP/SUPERSEDED, silent on CLEAR, soft-gate `AskUserQuestion` interactively, fails closed under `--non-interactive` with `error: "preflight_overlap_detected"`; bounded ≤6 calls; `--skip-preflight-sync` escape hatch) + Phase 4.5 self-heal — self-heal phase **always** runs; `--skip-self-heal` only short-circuits the loop; completion-tail relocates job-move + state-completed from FINALIZE; completion-tail writes nothing to the originating requirement file — its `## Status: done` close-out is stamped only post-merge by `automate-helpers.sh closeout` (evidence: PR `MERGED`; before automate-followups/37 the tail stamped it while the PR was open). **Phase 4.5 also offers an opt-in, default-OFF, NON-gating advisory red-team lens** (`--red-team` / `--no-red-team`, `.red_team_high_risk` config) that runs only on high-risk integrated diffs and records findings in `SUPERVISOR_RESULT.summary` + the job Outcome block — never blocks the PR or changes the `heal_decision`. **v15.8.0 opt-ins (both default OFF):** `--sdk-runner` (EXPERIMENTAL — Phase 3 shells out to the quarantined `sdk-spike/` runner; fail-closed `sdk_runner_unavailable` if node/built runner absent) and `--multi-voter-heal` (`.multi_voter_heal` config; Phase 4.5 spawns an independent red-team-reviewer verification vote + refute check — refuted findings logged, not fixed; gate shape unchanged; authority: `skills/self-heal-advisory/multi-voter.md`). **Phase protocol bodies live in skills (v15.4.0):** `preflight-sync` (Phase 1.5) / `supervisor-config` (Phase 0) / `self-heal-advisory` Part 2 (Phase 4.5) / `async-orchestration` Part 2 (Phase 4 FINALIZE + spawn contracts + worktree lifecycle) — Read at phase entry; gates and the completion-tail guard stay in `agents/supervisor.md`. **Never assert git merge/PR state ("on main", "in the PR", "already merged") without verifying via `git log` / `git branch --contains`.** |
| Product Owner | user-facing | user | Assumption Check (standard) + Reality Check (`--brainstorm`) cap Feasibility for NEEDS_FOUNDATION/BLOCKED ideas. **Beads-optional** (see Orchestrator row): when `beads_active` is false, stories persist as `.supervisor/requirements/*.md` and handoff is by file path, not `BD-XX` |
| Orchestrator | user-facing | user | Reads CLAUDE.md (+ Beads when active) → EPIC / TASK with skill references. Defaults to one task per `skills/supervisor-readiness/SKILL.md` §"Decomposition Threshold" (split only for a named reason); **no paired review subtask is generated at any threshold (Fix 7, v15.18.0)** — the deterministic `outputs_verified` gate plus tests/lint is the per-task gate throughout, and Phase 4.5's integrated review is the sole LLM gate — see `agents/orchestrator.md` §"Review Gate Policy". **Beads-optional:** a `## Persistence Mode` block branches on `beads_active` (probe `test -d .beads && bd --version`); when absent, skips all `bd` and writes the task tree to `.supervisor/requirements/{slug}-plan.md` — the no-per-subtask-review policy applies in both modes. Detection logic already lived in the shared `context-setup` skill; this wires output to it (matching Code Reviewer's long-standing Beads-optional pattern) |
| Code Reviewer | user-facing | user | LSP, read-only mode, schema_v3 (adds `drift` category, severity caps via hook). **Auto-expands to consistency audit** when diff touches `agents/`, `commands/`, `skills/`, `docs/`, or plugin metadata |
| Red Team Reviewer | user-facing | user | 6 attack vectors; persistent memory of past audits |
| Review-PR (`review-pr-runner`) | user-facing | user / Supervisor completion-tail / autonomous EVALUATE | `/review-pr <pr-url>` standalone review→fix→re-review loop against an existing PR; resolves PR-URL → head branch, spawns `code-reviewer` + `general-purpose` fix worker; **never auto-merges**; emits `REVIEW_HEAL_RESULT`. NEVER Task-spawned (subagents-cannot-spawn-subagents) — run inline via `/review-pr` or as `claude --agent …:review-pr-runner`. Authority is the `review-heal` skill. |
| Execute Manager | internal | Supervisor (Phase 3, Parallel Path — inline or runner) | Owns poll loop in isolated context, 60 tool-call budget; re-verifies each worker's `provides` ON DISK via `scripts/verify-provides.sh` (+1 Bash per subtask) — disk wins over the worker's self-report; runs `scripts/run-pin-mutations.sh` beside it (+1 Bash; a `not_held` earns one re-spawn, then is recorded and carried to Phase 4.5) |
| Context-Keeper | internal | Supervisor / Execute Manager | **Sole agent writer** of the state file — `## Session` is seeded once by `initialize` and projected thereafter by `scripts/build-state.sh`; no Supervisor path (inline or runner) writes it directly (`agents/supervisor.md`, `agents/context-keeper.md`); haiku model, batch updates, atomic writes |
| Worker | internal | Execute Manager / Supervisor | Above threshold: one subtask per worktree. Single-Agent Path (below threshold, the default): one worker executes ALL acceptance criteria in the project root, no worktree. No git ops either way, emits WORKER_RESULT + `.worker-summary.md`; self-verifies its `provides` via the same `scripts/verify-provides.sh` the consumer re-runs. Optionally records `deviations` — bounded plan-drift entries (`plan:`/`edge:`/`open:`/`test:`/`rule:`, the last emitted only by `scripts/worker-rule-selfcheck.sh` at Step 5) that survive worktree removal in `state.md`'s `## Worker Results` and reach the Phase 4.5 review lens as an advisory (`skills/self-heal-advisory/SKILL.md` step 1g) |
| Plan Reviewer | internal | Launch Pad | PLAN_REVIEW_RESULT decision gates the brief save — PASS saves; NEEDS_HUMAN saves only on explicit user override; FAIL never saves |
| Rubric Grader | internal | Supervisor (Phase 4.5, only when brief has `## Outcomes Rubric` and `heal_decision == PASS`) | Read-only Haiku scorer; runtime read-only enforcement comes from `disallowedTools: Write, Edit, Task, NotebookEdit` (the frontmatter-level enforcement that survives plugin distribution — `permissionMode: plan` is preserved for `~/.claude/agents/` compatibility but is silently ignored by Claude Code for plugin agents); emits per-item `ITEM N: PASS\|FAIL` lines + `rubric_score: N/M`; advisory only — never changes `heal_decision` or blocks the PR |

### `/autonomous` orchestration shell (v14.0.0)

`/autonomous` is **not a new agent.** It is an inline main-thread slash command (`loomwright/commands/autonomous.md`) governed by `loomwright/skills/autonomous-loop/SKILL.md`. The same execution model as `/launch-pad` and `/supervisor`: the slash command body is workflow instructions executed inline on the main thread. The main thread reads `commands/launch-pad.md` and `commands/supervisor.md` at Step 0 (to avoid prompt drift), then runs Launch Pad inline (which still Task-spawns `plan-reviewer`), then runs Supervisor inline (which still Task-spawns `orchestrator` / `execute-manager` / `code-reviewer` / `rubric-grader`).

**Default mode is now multi-iteration** (cap 10, default `--max-iterations 3`) with **stacked PRs**: iteration N+1 branches from `iterations[N].branch` so the chain is reviewable bottom-up. Reviewers MUST merge the bottom of the stack first; out-of-order merges leave higher iterations rebased against the wrong base. `--no-stacked-branches` opts out and restores v13's branch-from-integration-base cadence. `--max-iterations 1` reproduces v13's single-iteration default. `--notify` opts in to gate-event webhooks (rubric / adjudication / NO-GO / Plan Review FAIL × 3) — payloads built with **jq only** for injection safety, fire-and-forget POST, gated on `LOOMWRIGHT_WEBHOOK_URL`. `--non-interactive-fallback` enables a per-gate fail-closed policy for CI / stdin-not-tty: rubric gate aborts (`rubric_gate_closed_non_interactive`); no-rubric `completed` returns `done` with `no_rubric_in_non_interactive`; adjudication gate inherits Supervisor's `--non-interactive` policy if forwarded.

Re-iteration signals are the same as v13 (rubric_score N<M with user-merge confirmation; `failed + inter_subtask_gap` from Option C adjudication, anchored by `.supervisor/jobs/failed/{basename(current_brief_path)}` existence + `inter_subtask_gap` found in any of the failed brief / `SUPERVISOR_RESULT.error` / `SUPERVISOR_RESULT.summary`; `.supervisor/state.md` intentionally NOT consulted to avoid pre-rewrite stale-content false positives). The loop never auto-picks on adjudication — Supervisor's existing 4-option `AskUserQuestion` surfaces in-session as it does today; foreground-assisted automation, not fire-and-forget.

State writes are confined to `.supervisor/autonomous/{session_id}/` (the loop's own state), `.supervisor/requirements/` (the requirement files), and one append-only JSONL session log at `.supervisor/logs/{session_id}.jsonl` (matches the existing per-session log convention shared with `/supervisor`). Briefs in `.supervisor/jobs/` are moved by Supervisor and by the evidence-gated repair movers (`scripts/reconcile-jobs.sh --repair` / `--repair-merged`, `scripts/automate-helpers.sh brief-repair`) only; Supervisor remains the sole writer of `.supervisor/state.md` (through Context-Keeper and the `scripts/build-state.sh` projector) — autonomous-loop reads but never writes either. Context-Keeper gains atomic `set_flag` / `get_flag` / `clear_flag` operations writing under a new `## Phase Flags` section in `state.md` (consumed by autonomous-loop for stacked-branch handoff). `AUTONOMOUS_RUN` is at **schema_version 2** with nine new closed `status_reason` values; the autonomous-layer status enum (`done | paused_max_iterations | aborted | failed`) remains distinct from `SUPERVISOR_RESULT.status` to avoid schema collision; the summary is plain markdown plus a JSON sidecar (no hook validation, no resume contract in v1 of this loop — those remain future work).

### Shared Agent Contract

Every agent (full standard in `AGENT_GUIDELINES.md`):

- **Mission:** smallest correct thing that advances the objective
- **Output:** Context Read → Plan → Work → Results → Risks
- **Frontmatter:** `tools`, `model`, `maxTurns`, `color`, `disallowedTools`, `skills`, `memory`, per-agent `hooks`, `effort`, `permissionMode`
- **Safety:** no destructive actions without explicit approval; never invent files/APIs/paths; merge conflicts always escalate
- Language-agnostic; per-language standards in `AGENT_GUIDELINES.md`

**Self-heal pattern (v11.0.0):** Phase 4.5 SELF_HEAL runs Code Reviewer on the integrated feature-branch diff after FINALIZE creates the PR, then auto-fixes bounded `new` issues at or above the fix floor (`--fix-floor` / `.fix_floor`, default MEDIUM — the ONE severity threshold Launch Pad's plan-review save, Phase 4.5 and `/review-pr` share, `scripts/fix-floor.sh`) (up to `--heal-iterations`, default 3). Job-file move and `state.md` "completed" marker live in SELF_HEAL's completion tail — not FINALIZE — so the record captures heal outcome. `SUPERVISOR_RESULT` is validated by SubagentStop hook.

### Parallel Execution Model

- Supervisor v4 delegates Phase 3 to Execute Manager on the Parallel Path (more than one subtask, no `--sequential`) — per `agents/supervisor.md` Phase 3, whether Supervisor runs inline on the main thread or as `supervisor-runner`. Inline, that is two nesting layers (Supervisor → Execute Manager → worker), within Claude Code's default limit (§"Subagent nesting"). The Single-Agent and Sequential paths spawn workers directly
- Execute Manager owns the poll loop and worker lifecycle, Context-Keeper coordination
- Each worker runs in its own git worktree (no file conflicts)
- Workers write `.worker-summary.md` for lightweight result extraction
- Context-Keeper externalizes state; Supervisor uses tool-call budgets (50, including Phase 4.5) instead of percentage thresholds; Execute Manager has its own 60-call budget in isolated context
- Subtask branches merge sequentially into the feature branch with pre-merge validation
- **No per-subtask LLM reviewer is spawned at any threshold (Fix 7, v15.18.0)** — each worker's own deterministic `outputs_verified` gate plus tests/lint is the per-subtask gate; Supervisor's Phase 4.5 integrated review, run once holistically after FINALIZE, is the sole LLM gate. See `agents/orchestrator.md` §"Review Gate Policy".
- Single-Agent Path (exactly 1 subtask, the default below `skills/supervisor-readiness/SKILL.md` §"Decomposition Threshold"): skips worktrees and Execute Manager entirely, one worker executes all acceptance criteria in one context — Phase 4.5's holistic review is the single review, same as above

---

## Context Budget Guidelines

| Agent | Max Context | Rationale |
|-------|-------------|-----------|
| Supervisor | ~400 tokens | Pure orchestrator, everything else in state file |
| Execute Manager | ~2k tokens | Poll loop + worker tracking |
| Worker | ~6k tokens | Focused implementation |
| Code Reviewer | ~4k tokens | Read-only analysis |
| Context-Keeper | ~200 tokens | Atomic state ops, < 50 token responses |
| Launch Pad | ~5-7k tokens | Discovery + analysis + brief assembly + plan review (~5k typical, ~7k worst-case with 3 review cycles) |
| Product Owner | ~4k tokens | Domain analysis + story writing |
| Orchestrator | ~3k tokens | Task decomposition |
| Plan Reviewer | ~3k tokens | Focused brief validation |
| Rubric Grader | ~2k tokens output; input window scales with diff size (typically 5–50k tokens for a v12.x-style feature branch; larger PRs may need more) | One-shot diff read + per-item scoring; budget is intentionally output-side because the agent emits only N×short justifications plus a single `rubric_score: N/M` line. Input is `git diff origin/main...{branch}` — sized by the feature, not the grader. |
| Red Team Reviewer | ~6k tokens | Deep adversarial analysis |

---

## Hook Performance Rules

- **Prompt hooks:** Execution < 5 seconds, timeout 30 seconds. Only one remains (`TaskCompleted`) — reserve prompt hooks for genuine judgement; a mechanical check (presence, type, enum membership, cross-field invariants) belongs in a `type: command` script. Never put one on a `SubagentStop` matcher to judge a result block: the payload carries the subagent's recap, not its `SubagentHandback` report, so the model cannot see the block (the reason `code-reviewer`'s became `validate-code-review-result.py`). Never put one on `Stop` either: it fires at every main-thread turn end and its payload lists running children in `background_tasks[]`, which the model judged as the finishing session (the reason `Stop` became `validate-code-review-result.py --main-session`, keyed on the top-level `agent_type`).
- **Command hooks:** the default — every hook except the prompt hooks named above (`hooks.json` is the count; a number restated here drifted silently from 33-of-36 while the file grew to 43 leaves). Deterministic, zero model tokens. Every one is **exit-0-by-contract** — it signals via stdout JSON, never via exit status — which is what makes the `|| true` convention safe. The validators' stdout JSON is the documented command-hook decision (`{}` allow / `{"decision": "block", "reason": …}` block), NOT the prompt-hook `{"ok": …}` response schema — the latter is ignored by the runtime when a command hook prints it (probed 2026-09-21; `HOOKS.md` §"Command-validator decision shape"). A *blocking* gate must therefore never be written as a `type: command` hook carrying `|| true`.
- **Agent-based hooks:** Execution < 30 seconds (future)
- No network calls in prompt hooks
- No long file parsing — validate structure, not semantics
- Hooks validate output format, not code correctness

---

## Schema Validation

- **Location:** Per-agent SubagentStop hooks (hook execution layer)
- **Reference:** `docs/RESULT_SCHEMAS.md`
- **Per-agent hooks:** Worker, Execute Manager (SubagentStop in agent frontmatter), Code Reviewer (Stop in agent frontmatter)
- **Cross-cutting hooks:** Code Reviewer, Plan Reviewer (SubagentStop in `hooks.json`)
- **Dual-hook note:** Code Reviewer intentionally has both a per-agent `Stop` hook (validates CODE_REVIEW_RESULT block exists before finishing — completeness gate) AND a cross-cutting `SubagentStop` hook (validates output schema after completion — format gate). These are complementary: Stop catches incomplete reviews, SubagentStop validates structure.
- **Never duplicated** in Supervisor or plugin runtime

---

## State Ownership

| Resource | Owner | Access |
|----------|-------|--------|
| `.supervisor/state.md` | Context-Keeper (sole agent writer; `## Session` seeded once by its `initialize`, then projected by `scripts/build-state.sh`) | Supervisor, Execute Manager (read via CK query) |
| `.supervisor/jobs/pending/` | Launch Pad (create) | Supervisor (move to in-progress) |
| `.supervisor/jobs/in-progress/` | Supervisor (move from pending) | Supervisor (move to done/failed); `scripts/reconcile-jobs.sh --repair` (v15.39.0) as a **second, evidence-gated mover** — the completion tail's move is prompt-instructed, so an agent that dies before it strands the brief; the reconciler finishes only a `stranded_merged` / `stranded_closed` / `stranded_split` brief and never an `unknown` one (`stranded_split`: an Outcome-only file of the brief's name already in `done/` — the one existing destination it rejoins rather than refuses); the tail itself moves through the same script's `--finalize`, never a hand-rolled move; and `automate-helpers.sh brief-repair` (v15.65.0) as the **third mover**, which calls that same `--repair` with `--evidence` scoped to the engine's own item at `automate-loop` §6 RECONCILE / SYNC — evidence-positive (`gh pr view` says `MERGED`, or a non-empty `mergedAt`), fail-SAFE, ambiguity-refusing, and the only online repair path (runs outside the engine remain offline). It reads the brief's `- **Source requirement:**` pointer through the shared `scripts/brief-pointer.sh` extractor — bare, backtick/quote-wrapped, or followed by a whitespace-separated annotation, with any label case and with or without the leading `- ` — so a *styled* pointer no longer strands a brief; an annotation glued to the path with no whitespace stays unreadable by design |
| `.supervisor/jobs/done/` | Supervisor (move from in-progress); `scripts/reconcile-jobs.sh --repair` (v15.39.0); `session-resume.sh` via `reconcile-jobs.sh --repair-merged` at every SessionStart for a merge the disk proves (v15.84.0) | Read-only after move. Committed to version control once `/setup memory` is applied (v15.84.0: `done/` and `failed/` are part of the judgement trail; `pending/` and `in-progress/` stay ignored). `scripts/stamp-requirement-status.sh` READS this dir exclusively to close out the source requirement — which is why a brief stranded in `in-progress/` structurally blocks that reconciler too. It reads the pointer through the same shared `scripts/brief-pointer.sh` extractor and runs the same containment guards, so the two reconcilers cannot disagree about which requirement a brief names |
| `.supervisor/jobs/failed/` | Supervisor (move from in-progress) | Read-only after move |
| `.supervisor/logs/` | Supervisor, Execute Manager, Worker | Append-only JSONL. Also holds non-JSONL files written by hooks, none of them events: the dispatch transcripts, the telemetry logs/markers, and `<run_id>.owner` — the write-once run-owner seed (`scripts/seed-run-owner.sh`; see `docs/TELEMETRY.md` §"Run ownership"). Every consumer globs `*.jsonl` explicitly. Retention: see §"`.supervisor/` retention policy" below — the one directory with a *partial* exhaust rule |
| `.supervisor/history/` | Supervisor (create) | Read-only after creation |
| `.supervisor/worker-summaries/` | Worker (inline mode) | Execute Manager (read) |
| `.worker-summary.md` (in worktree) | Worker (parallel mode) | Execute Manager (read) |
| `.supervisor/twin/` | `scripts/write-system-contract.sh` (sole writer) | Readers via `scripts/read-system-contract.sh`; Context-Keeper is OUT of this path |

**Run root — `scripts/run-root.sh`.** Every `.supervisor/` path above is relative to the run root, and the run root has one resolver: `lw_run_root` (executed form `run-root.sh resolve`). It is the run's own checkout, primary or linked, never the repo's first listed worktree; a run in the primary therefore resolves exactly the path it always did. A Supervisor worker worktree and the review drain's worktree are linked to the checkout that created them by `run-root.sh mark <worktree> .`, run right after each `git worktree add` (Execute Manager Step 2a, `skills/async-orchestration/SKILL.md`, `dispatch-pr-review.sh`); the link is one line in the worktree's own git dir, so it goes when the worktree is removed, and it is never inferred from list order. A link naming a checkout that no longer exists is `run_root_link_dangling`: writers write nothing and exit 0, the finalize-publish guard denies every publish (a non-publish command still passes). One writer is exempt from the exit 0: `run-lock.sh acquire` exits 1 and takes no lock, because its exit 0 means the lock was taken; every other `run-lock.sh` subcommand exits 0 with nothing written. `lw_repo_main` (what `loom_main_root` delegates to) is repo identity, never a state location; `lw_repo_run_roots` lists every run root in the repo for fail-closed readers. One consequence: two runs in two checkouts of one repo each hold their own run lock, because each now has its own state. The function contracts and return codes are in the script's header.

---

## `.supervisor/` retention policy

One recorded verdict per directory (v15.68.0): **tracked** (committed; never touched), **guard** (durable by design; never aged out), **consumed** (an input to a named consumer; retained), **exhaust** (safe to age out). The verdict — not a file's age — decides its fate. `bash scripts/retention-sweep.sh` (plugin-relative; operator-invoked, never a hook) enforces exactly this table: **report-only by default**, deleting only under `--delete`, only files inside the two rows whose class carries `exhaust`, only older than `--older-than` (default 90 days, `find -mtime +N`), and only after the layered guards in its header (`git ls-files` says *not tracked* — asked when the candidate is listed and again at deletion time, `jq` and `git` present, the file is still a regular file, not a symlink, at deletion time). A directory on disk with no row here is reported `unclassified — not swept`; the top-level entries are never listed as candidates. This table and the script's `policy` output are held equal in both directions by `test-retention-sweep.sh` (AC-10) — edit them together. Deletion is **irreversible**: `.supervisor/` is gitignored and exists in exactly one place, which the tool prints as its first line in both modes.

| dir | class | consumers (what keeps it) | rule |
|---|---|---|---|
| `memory/` | tracked | 4 tracked files; `read-lessons.sh`, `read-project-memory.sh`, `/dreaming`, `build-vault.sh` | never |
| `postmortem/` | tracked | `results.jsonl` tracked; `read-postmortem.sh`, `curate-postmortem.sh`, `curation-status.sh` | never |
| `review-dispatch/` | guard | per-PR idempotency marker, `dispatch-pr-review.sh` | never (a PR-closed rule is a separate decision — out of scope) |
| `postmortem-dispatch/` | guard | per-PR at-most-once marker, `dispatch-pr-postmortem.sh` | never |
| `worktrees/` | consumed | no producer or reader in the plugin; a pre-sibling-worktree-era leftover of unknown provenance — retained (unknown provenance is not exhaust) | never |
| `salvage/` | consumed | the operator restoring rescued work (`worktree-salvage.sh`) | never — explicitly out of scope |
| `jobs/` | consumed | Supervisor lifecycle, `reconcile-jobs.sh`, `stamp-requirement-status.sh`, `automate-helpers.sh brief-repair`, `/dreaming`, floor/handoff | never |
| `requirements/` | consumed | user-authored intake; `/automate`, `stamp-requirement-status.sh`, `brief-pointer.sh` | never |
| `automate/` | consumed | `/automate` RESUME state, `reconcile-jobs.sh`, `build-floor.sh`, `build-handoff.sh`, `build-feature-scorecard.sh` | never |
| `autonomous/` | consumed | `session-resume.sh`, `build-handoff.sh`, `notify-desktop.sh`, `send-webhook.sh`, `hook-dispatch-on-pr-create.sh` | never |
| `twin/` | consumed | `read-system-contract.sh` (provenance-gated), `/dreaming`, `build-insights.sh` | never |
| `history/` | consumed | archive: `cp` copies of `state.md` at FINALIZE; no runtime reader — retained as provenance, read-only after creation | never |
| `insights/` | consumed | `curation-status.sh` (`dashboard.md` mtime IS the `/insights` watermark — deleting it resets pending to "every signal log"), `build-floor.sh` | never |
| `heal-signal/` | consumed | `build-insights.sh` confusion matrix, `build-loop-evidence.sh` | never |
| `eval/` | consumed | `build-insights.sh`, `run-eval.sh` | never |
| `floor/` | consumed | `/propose` reads it (`propose-work.sh`); rebuilt by `build-floor.sh` | never |
| `handoff/` | consumed | `/handoff` output; rebuilt by `build-handoff.sh` | never |
| `worker-summaries/` | consumed | Execute Manager, `/dreaming` (N most recent), `build-floor.sh`, `result_block_parser.py` | never |
| `scratch/` | consumed | spike outputs cited from memory/provenance; no runtime reader — retained as provenance | never |
| `agent-memory-proposals/` | consumed | surprise-only proposals written by agents under the `AGENT_GUIDELINES.md` proposal contract; `/dreaming` surfaces each as `PROMOTE PENDING PROPOSAL` (`write-agent-memory.sh --proposal` on Accept), `harvest-conventions.sh` reads the queue as corpus | never (a proposal leaves the queue only by `/dreaming` Accept or Reject) |
| `orientation-proposals/` | consumed | orientation memos proposed by the Supervisor Phase 4.5 completion tail (`skills/self-heal-advisory` §2.6); `/dreaming` promotes each via `add-orientation.sh` | never (a proposal leaves the queue only by `/dreaming` Accept or Reject) |
| `capability/` | consumed | `/capability-check --save` reports; no runtime reader — retained as provenance | never |
| `logs/` | consumed → partial exhaust | `curation-status.sh`, `build-insights.sh`, `build-floor.sh`, `build-handoff.sh`, `build-loop-evidence.sh`, `build-feature-scorecard.sh`, `session-resume.sh`, `status-line.sh`, telemetry | sweep ONLY: (a) `*.jsonl` older than threshold whose id is NOT in `curation-status.sh pending-ids` — the union of every log `/dreaming`'s set complement or `/insights`' watermark still counts, so `status --json` reports the same backlog before and after; (b) `pr-postmortem-dispatch-*.log` older than threshold (the postmortem dispatch transcript — nothing reads it). **`review-pr-dispatch-*.log` is CONSUMED and kept:** `build-insights.sh` reads it as the durable opt-out evidence of its "Missing-drain reconciliation" section, and deleting one would flip that PR from `opted_out` to `unknown_or_opted_out`. Everything else (`failures.log`, `memory.log`, `notifications.log`, `worktrees.log`, `*.owner`, `.notify-debounce`, the replay ledgers `.notified-ids` / `.lifecycle-asked-ids` (self-bounded to 200 ids each), telemetry markers, anything unrecognised) untouched |
| `drain-rounds/` | exhaust | `drain-rounds.sh` during a drain only (`init` resets at every drain start); `build-floor.sh` counts files | sweep `*.json` older than threshold |
| `check-wait/` | exhaust | `wait-for-checks.sh --call-max` during one scoped wait only (a first call writes the deadline — an unexpired one is kept unless `--restart` — and `SETTLED`/`ELAPSED` removes it); a leftover is a crashed wait's | sweep `*.json` older than threshold |
| `.` (top-level entries — EVERY non-directory entry directly under `.supervisor/`, dotfiles included: `config.json`, `curation-state.json`, `notify-config.json`, `state.md`, `.current-session`, `.current-session-id`, `.rules-nudge-shown`, `.curation-nudge-shown`, …) | consumed | Supervisor/engine state and config; the dotfiles are `session-resume.sh` markers | never (the tool never lists top-level files as candidates at all) |

**The corpus is conditional once `--delete` has run.** `curation-state.json`'s `consumed.logs` keeps the ids of deleted logs as inert members (harmless: the set is only ever complemented against what is on disk), and totals that iterate the whole corpus — `/insights`, `build-loop-evidence.sh` — shrink to the retained window. The two *pending* numbers do not move; that is the property the sweep preserves and `test-retention-sweep.sh` AC-5 asserts against `curation-status.sh` directly.

---

## Metadata branch

`scripts/meta-sync.sh` (`init` / `pull` / `push` / `status`, plus the read-only `scrub` / `list-managed`) moves run history — and, with the user-scope consent below, the learning stores — between a checkout's working folder and a dedicated metadata branch on `origin`. It never switches branches, never forces a push, and never touches the code branch's index, HEAD or working tree: the branch side is built entirely in git plumbing — a **separate index** (a per-run `GIT_INDEX_FILE` in the run's temp dir — never a fixed name in the shared gitdir — seeded from the remote tip's tree with `read-tree`, edited per path with `update-index --add --cacheinfo` / `--force-remove`), then `write-tree` → `commit-tree -p <remote tip>` → a refspec push. Its callers are `automate-helpers.sh meta-entry` (pull) and `automate-trail.sh trail-pr` (push `--paths-from`); both pass `--branch <the mode's branch>`. `.gitignore` is not changed by it.

**Which branch — the checkout's mode line.** With no `--branch`, the target comes from the sibling `setup-memory.sh --root <root> mode` (the ONE mode-line reader — `meta-sync.sh` never parses `.gitignore` itself): `on <Y>` ⇒ `Y`; `off` ⇒ `loomwright-meta` (unmigrated repos are unchanged); `unknown <reason>` ⇒ exit 1 `meta_sync: mode_unknown — <reason>; nothing was changed`. Any other reader answer — a missing sibling, a non-zero exit, empty output, a multi-line or unrecognised line — is `unknown` too (fail closed, never the default branch). An explicit `--branch X` must agree: mode `on Y` with `Y ≠ X` ⇒ exit 1 `branch_mismatch` naming both; mode `off` ⇒ `X`; mode `unknown` ⇒ exit 1 `mode_unknown`. `--branch X --allow-branch-mismatch` forces `X` without consulting the mode (also under `unknown`); `--allow-branch-mismatch` without `--branch` is a usage error. The check runs for `init`, `pull`, `push` and `status` right after the root is resolved and before any lock, fetch or write, so a refusal changes nothing; the chosen branch (mode-line or flag) is then validated with `git check-ref-format`. `scrub` and `list-managed` need no branch and skip this resolution entirely (they work in a checkout whose mode reads `unknown`); `--branch` / `--allow-branch-mismatch` given to them is a usage error.

**Managed set — one explicit list, never a directory add.** The authoritative list is the script's `is_managed` predicate (its header restates it; edit the two together with this paragraph):

- `.supervisor/requirements/**/*.md`
- `.supervisor/jobs/done/*.md`, `.supervisor/jobs/failed/*.md`
- `.supervisor/automate/*.md`
- `.supervisor/automate/<name>.dismissed-decisions` (top level only; the dismissed-findings decision ledger — TSV of draft names, no home paths — so a lane's decisions survive lane-remove; scrubbed like every other added file)
- `.supervisor/postmortem/results.jsonl`
- **Learning stores** (published only with consent — see **Consent** below; every other managed path is run history): `.supervisor/twin/contracts/*.md` (top level only) + `.supervisor/twin/.provenance.jsonl` — together the **twin set** — `.supervisor/agent-memory-proposals/*.md` (top level only), `.supervisor/eval/results.jsonl` and `.supervisor/eval/brain-baseline.jsonl`. `.supervisor/worker-summaries/` is deliberately NOT managed: its files are named `{subtask_id}.md` and rewritten per run, so two machines would conflict routinely (a follow-up first gives them unique names).
- minus anything under a NESTED `.supervisor/` (`.supervisor/requirements/**/.supervisor/**`).
- minus every non-canonical path (absolute, or with a `.` / `..` / empty segment). Branch trees are untrusted input — anyone who can push the branch can `mktree` any entry name — so an entry like `.supervisor/requirements/../../CLAUDE.md` is never joined to the root for a write or delete: `pull` ignores it, and `push` fails closed because git's `read-tree` refuses such a tree.

**Symlinks fail closed.** A symlink where run history lives — `.supervisor` itself, a folder on the way to a managed folder, a managed file, or a symlink under `requirements/` that resolves to a **directory** or is **dangling** (either could hold managed `.md` files) — makes `pull` and `push` exit 1 naming it (`meta_sync: symlink <path>`), nothing changed: `find` does not descend it, so its files would read as deleted (a push would delete them from the branch) and a pull would write through it out of `.supervisor/`. A symlink under `requirements/` that resolves to a regular **file** at a non-managed path (e.g. `requirements/q/design.png`) can neither hide managed files nor be written through, so it is ignored like any other non-managed file — never synced, never refused. `pull` also re-checks every path it writes or deletes (no symlinked component; the parent resolves physically under the checkout's `.supervisor/`). Symlinks elsewhere under `.supervisor/` are unmanaged and ignored, and a checkout path that itself contains a symlink is fine. Every git read feeding a decision or a write fails closed — a failed read is never an empty tree, an absent file or an empty side of a union. A **directory (or other non-regular file) at a managed path where the branch holds a file** fails closed the same way (`meta_sync: not_a_file <path>`, exit 1, nothing changed): it reads as locally absent, so a pull would rename the branch file into it and a push would delete the branch file. A **newline in a name** fails closed too (`meta_sync: newline_in_path <where>`, exit 1, nothing changed, `meta-base` untouched): every listing is read NUL-delimited (`ls-tree -z`, `log -z`, `diff-tree -z`, `find -print0`) but parsed line by line, so an embedded newline would split one entry into two and could fabricate a managed record. Records are NUL-separated, so any newline in the raw stream is inside a name — the remote tree, the `meta-base` tree, `R`'s history, the push's `tree_guard` diff and every name under a managed root locally are refused on sight (a newline name under an unmanaged folder such as `.supervisor/logs/` is never enumerated). While such an entry stays in the branch history a fresh clone (no `meta-base`) cannot sync — rewriting that history is a human decision.

Local files are enumerated with `find` over the **managed roots only** — `requirements/` (nested `.supervisor/` trees pruned) and the top level of `jobs/done`, `jobs/failed`, `automate`, `postmortem`, `twin`, `twin/contracts`, `agent-memory-proposals` and `eval` (a root's parent is enumerated before it; the same root list is `symlink_hazard`'s) — then filtered through that predicate and staged by explicit path. Churn or an unreadable folder elsewhere under `.supervisor/` (`logs/`, `worktrees/`) therefore never blocks a sync, while an unsearchable managed root or folder on the way to one, or a `find` error inside a root, still fails closed. The separate index never consults `.gitignore`, which is why the list — not `.gitignore` — decides membership: logs, pending briefs and the nested `.supervisor/` trees a hook leaves under requirement folders can never reach the branch.

**3-way rule.** Every sync decides each managed path from `L` (this checkout), `R` (the remote tip) and `B` (the base tree recorded in `<gitdir>/meta-base`, `<gitdir>` = `git rev-parse --git-dir` of the resolved root). Equality is by blob SHA (`git hash-object --no-filters` against tree entries) — never mtime.

| Condition | Outcome |
|---|---|
| `L == R` | nothing |
| `L == B` | take `R` (absent in `R` ⇒ delete locally) |
| `R == B` | take `L` (absent locally ⇒ delete on the branch) |
| both changed, a **union path** (the `is_union` predicate in `compute_plan`): `.supervisor/postmortem/results.jsonl`, `.supervisor/eval/results.jsonl` or `.supervisor/eval/brain-baseline.jsonl` | line-union: `R`'s lines unchanged (repeats inside `R` kept), then the `L` lines not present in `R`, in local order — never a global dedupe |
| both changed, a union path `.supervisor/automate/<name>.dismissed-decisions` | ordered union: every distinct line kept once; `summary-member<TAB><h8><TAB><slot>` rows are a set and come first; decision rows `<draft><TAB><decision><TAB><ts>` follow sorted by their ISO-8601 `ts` (stable — ties keep `R`'s rows first), so `automate-dismissed.sh`'s last-row-wins reader yields the time-latest decision per draft (a plain union would let an older local decision override a newer branch one) |
| both changed, a **twin-set** path (`.supervisor/twin/.provenance.jsonl` or a contract) | the twin set is **refused** on the side being written (see **Twin set**) — never a union; run history and the other stores still sync and the exit code is unchanged |
| both changed, any other path (every `.md`, the agent-memory proposals included) | `meta_sync: conflict <path>`, exit 1, **nothing changed** (no file written, no ref moved, `meta-base` untouched) |

**No `meta-base` yet** (a clone's first sync; `status` says `never_synced`): `B` is derived per path from `R`'s history, read from the old/new blob columns of `git log --no-renames --format= --raw --no-abbrev <R>` (never `<commit>:<path>`, which fails at the deleting commit). A path absent in `R` whose local blob equals ANY historical blob was deleted on the branch (`B = L`: pull deletes it, push never re-adds it); one that differs from every historical blob is a conflict; one that never existed in `R`'s history is new and is pushed. A path present in `R`: `L == R` ⇒ nothing; `L` absent or equal to an older blob ⇒ take `R`; a union path with `L != R` ⇒ its union (above); otherwise conflict. The derivation always covers the whole managed set — even under `--paths-from` — and any conflict anywhere aborts, because the `meta-base` written afterwards must cover every managed path — with one exception, the twin set: a twin conflict refuses the twin set instead of aborting, and `meta-base` then keeps every twin path's **previous** entry (absent when it had none), so a refused twin path is never recorded as agreed and the next sync re-derives — and re-refuses — it.

**What `meta-base` records — the agreed state, not the branch tree.** `meta-base` is the per-path state that local and remote are KNOWN to agree on, written as its own tree through a second, per-run index file. After a **pull**, every path either now holds `R` locally or is a take-L path where `R == B`, so `R`'s tree is the agreed base. After an accepted **push** (which writes nothing locally) it is built per path: a pushed take-L path ⇒ the pushed `L`; `L == R` ⇒ `R`; a take-R path the push did not apply ⇒ the previous (or derived) `B`; a union (any union path) written to the branch but not locally ⇒ the local `L`; a path outside `--paths-from`, a learning-store path skipped for want of consent, or a learning-store path left to git because it is tracked ⇒ its previous (or derived) `B`. After a pull or push that **refused the twin set**, it is per-path for the twin set: every twin path keeps its previous base entry (absent when it had none) while every other path is recorded as above — so that pull does not record `R`'s tree wholesale; a pull that left a **tracked learning path** to git records it the same way (its previous entry, never `R`'s — once git stops tracking it, an `R` entry would make the local copy read as the newer side and a push would overwrite the branch's). Recording `R` for a refused twin path would make it look agreed, and the next push would delete the contracts this checkout never received and overwrite the branch's provenance chain. Recording the branch tree after a push would make the next sync revert a sibling's newer change or resurrect a deletion. (This deliberately departs from the source requirement's wording "the branch tree SHA of the last successful pull or push".) `refs/meta-sync/base` points at the same tree purely as a gc anchor; if the object is ever missing the script warns and falls back to the no-base derivation.

**`meta-base` is bound to its branch.** The file is two lines — the agreed-state tree SHA, then `branch <name>`, the branch it was recorded against — written together by one atomic rename under the lock. A base is only ever used to plan a sync of its own branch:

- **Bound to another branch** (a mode-line switch such as `setup-memory.sh apply --branch-mode lane-z` followed by a plain `pull`, or a forced `--branch X --allow-branch-mismatch`) ⇒ `pull` / `push` exit 1 `meta_sync: base_branch_mismatch` naming both branches, up front (after the lock, before any fetch): nothing written, nothing published, `meta-base` untouched; `status` prints `base_branch_mismatch`. It is refused rather than treated as "no base" because the no-base derivation itself deletes (a local file whose blob the target branch once held at that path), and must not run silently over a working folder synced against a different branch. Recovery is a human act: sync the base's own branch with `--branch`, or remove `meta-base` by hand so the target branch becomes a first sync.
- **Legacy single-line `meta-base`** (written before the binding; no branch recorded) ⇒ adopted for the target branch only when every `(path, blob)` entry it holds is one the target branch's own history held — it then provably was not taken from another branch — and the next write binds it; otherwise `base_branch_mismatch`, nothing changed. Honest limit: a legacy base whose last push wrote a ledger union holds the local ledger blob, which the branch never held, so it is refused too (remove it by hand once).
- **Unreadable, or in no recognised format** (a third line, a second line that is not `branch <name>`) ⇒ `base_branch_mismatch`, nothing changed. An empty file, or a bound / legacy base whose tree object is missing, keeps the missing-object fallback above.

`session-resume.sh` still reads only `meta-base` presence, so a clone that switched branches gets no offline hint; its next `meta-entry` pull refuses loudly instead.

**Twin set.** A System Twin contract is only valid beside its provenance chain, so `.supervisor/twin/contracts/*.md` + `.supervisor/twin/.provenance.jsonl` sync as a whole on the side being written (pull: the working folder; push: the branch) or not at all. When a sync would change the twin set on that side, its post-state is checked with the same chain rules `read-system-contract.sh` applies — `GENESIS` is the first `prev_hash`, each later `prev_hash` is the sha256 of the previous raw line, the walk stops at the first break, and a contract is valid only when the sha256 of its bytes is the `content_hash` of a chain-valid `add`. A contract that would lack one (the **pair rule**), or a **fork** — both sides changed `.provenance.jsonl` since `meta-base`, or any twin path conflicts — refuses the twin set as a whole on that side: no twin path written or deleted, every offending path named on stderr as `meta_sync: twin_refused <path>: <reason>` (`conflict` / `no chain-valid add provenance entry` / `no sha256 tool`), while run history and the other learning stores still sync and the exit code is the one run history alone gives (`meta-entry`, lane pulls and `migrate-branch-mode.sh` treat any non-zero exit as failure). Two chains are never merged. The manual resolution keeps ONE side's chain (discard the local twin set and pull, or re-append onto the branch's chain); `reprovenance-twin-contracts.sh --confirm` is then run only to re-bless contract bodies left without a chain entry — it is the recovery path for bodies changed outside `write-system-contract.sh`, not a chain merger.

**Consent (push only).** The metadata branch can be public, and the learning stores hold the agents' internal reasoning, which the scrub only pattern-checks. A push therefore publishes a learning-store path only when this repo's user-scope record reads `granted`: one JSON file in the user's scope (`meta-sync-consent.json`; its path is in `setup-memory.sh`'s header, CONSENT), keyed by origin's `owner/repo` (`setup-memory.sh`'s `remote_slug`), else the literal origin URL — written ONLY by `setup-memory.sh consent grant | decline` (asked once by `/setup memory`) and read by `meta-sync.sh` only through `setup-memory.sh consent status` (one reader; a repo-relative file can never grant it, as with telemetry consent). Anything but an exact `granted` — no record, `declined`, an unreadable record — fails toward not publishing: every learning path the push would add, change or delete is skipped and named (`meta_sync: learning_skipped <path> — no consent (run /setup memory)`), its `meta-base` entry stays the previous one, run history still pushes, and the exit code is the one run history alone gives. A conflict is not a publish: a conflicting proposal `.md` still aborts like any `.md`. The record is read only when a push would publish a learning path, so `trail-pr`'s and the lanes' exact `--paths-from` lists never read it; they never carry the learning stores, which travel on a whole-set push (no `--paths-from`) only. `pull` takes learning-store paths from the branch regardless of consent — except a tracked one (below).

**A tracked learning store is git's.** A learning-store path this checkout's git index tracks (a repo that committed its eval file, twin contracts or proposals on its code branch — the migration never untracks one, it lists it as an owner decision) has ONE owner, git: `pull` and `push` leave it alone — never written, deleted, merged, published, reported as a conflict or as `learning_skipped` — and name each on stderr as `meta_sync: learning_tracked <path> — tracked by git, left to git` (plus one summary line). Two owners would fight: a pull writing the branch's copy into a tracked file dirties the code branch on every sync, so `migrate-branch-mode.sh after-merge` and `rollback`'s clean-tree preconditions fail. Its `meta-base` entry keeps the previous one (above), so no later sync deletes the branch copy or overwrites the local file because of it. The index is read with `git ls-files -z` over the learning roots, with the caller's `GIT_INDEX_FILE` / `GIT_DIR` / `GIT_WORK_TREE` cleared (git reads an inherited `GIT_INDEX_FILE` naming a missing file as an empty index with exit 0 — "nothing tracked", a fail-open), and fails closed (exit 1, nothing changed) when unreadable. Run history is never looked up: a tracked run-history path keeps the 3-way rule unchanged. The exit code stays the one run history alone gives; `list-managed` is unaffected.

**Push.** Before `commit-tree`, `git diff-tree -r` from the remote tip's tree to the new tree must touch only the selected take-L / union paths; anything else is exit 1 `tree_guard` with nothing pushed, so a lost or foreign index can never publish a tree that deletes paths the plan did not choose. A rejected push re-fetches, recomputes from the new `R` and the unchanged `B`, and retries, bounded (the script header holds the bound) — never forced. `--paths-from <file>` restricts the push to the listed managed paths; unlisted or non-managed paths are never pushed. It is push- and scrub-only: given to `init`, `pull`, `status` or `list-managed` it is a usage error (exit 1, nothing changed), never a silently ignored flag. Before anything is published every file being added or changed is **scrubbed, fail CLOSED** (exit 2, branch and `meta-base` unchanged), and every hit is named in one run as `meta_sync: scrub <path>: <rule>` so a caller can build an exclusion list from the output: the postmortem ledger's `.repo` allowlist (resolved by `setup-memory.sh allowlist`; an empty allowlist fails everything — the one path-gated rule: every other rule runs on every candidate whatever its extension, the learning stores and the eval `.jsonl` files included); e-mail addresses (two exemptions: the `git` SSH user in a scp-style forge remote — `git@github.com:`, `git@gitlab.com:`, `git@bitbucket.org:`, lowercase, colon required — whose `owner/repo` the forge-slug rule still checks; and an address at a host reserved so it can never receive mail — `example.com`/`.org`/`.net` and their subdomains, or a name under `.test`, `.example`, `.invalid` or `.localhost` — which can only be fixture data); absolute home paths (`/Users/<name>/`, `/home/<name>/`); five anchored, length-bounded token shapes in portable POSIX ERE (no generic entropy rule, so commit SHAs and `sha256:` stamps pass); forge `owner/repo` slugs not in the allowlist; and project deny patterns from the tracked data file `.agent/meta-sync-deny.txt` (one ERE per line, never executed).

**Dry runs: `scrub` and `list-managed`.** Both are read-only (no lock, no fetch, no write) and need no branch. `list-managed [--tracked | --tree <tree-ish>] [--run-history]` prints every path the `is_managed` predicate accepts, one per line, sorted, exit 0 — by default from the local working folder through the same enumeration `pull` / `push` use (so it fails closed, exit 1, on the same symlink / unsearchable-root / newline-name hazards), with `--tracked` from `git ls-files` instead, and with `--tree` from a tree read exactly as `pull` / `push` read a branch tree. `--run-history` drops every learning-store path, so a caller (the rehearsal, `migrate-branch-mode.sh`) tells the two classes apart without a second list. `migrate-branch-mode.sh` reads `--tracked --run-history` for every tracked-set decision (case detection, the A side of its A/B check, what `untrack-pr` untracks, `after-merge`'s re-check) and subtracts the branch's learning stores from B, so both sides are run history: a TRACKED learning store is never untracked by a migration — it stays tracked, listed as an owner decision, and from then on git alone owns it (`meta-sync.sh` leaves it alone, see "A tracked learning store is git's") — and a rollback never re-tracks a branch learning store. `scrub --paths-from <file>` runs push's scrub over the listed working-tree files through the same `scan_file` rule table (the hit decision is the same `grep` push runs) and names each hit on stderr as `meta_sync: scrub-hit <path>:<line>: <rule>` — a new prefix, so push's `meta_sync: scrub <path>: <rule>` contract is untouched — where `<line>` is the first matching 1-based line for the line-based rules (`email`, `home_path`, `token_*`, `deny_pattern:<n>`) and `-` for the whole-file rules (`forge_slug`, `ledger_repo`, `ledger_unverifiable`, `unreadable`, `scan_error(...)`, `deny_pattern_invalid:<n>`); exit 2 on any hit, 0 when clean, 1 on a usage error. A migration runs it over the files it is about to push and stops before anything is created.

**Concurrency.** `pull` and `push` (the only commands that write local files or `meta-base`) hold `<gitdir>/meta-sync.lock` — a directory whose pid file, created with O_EXCL, is the lock — for their whole run; every worktree defaults to the same `--root`, so they serialise there. A dead holder (or a pid-less lock older than a minute) is reclaimed by exactly one waiter per observed holder — the one whose O_EXCL create of `<lock>.reclaim.<pid>/pid` succeeds — which re-reads the pid inside that marker and removes the lock only if it still carries the dead pid; no waiter ever renames a lock aside, so a live holder's lock is never moved or removed by anyone but its holder (residual assumption: a dead pid is not recycled mid-reclaim). A live holder is waited for up to `META_SYNC_LOCK_WAIT_SECS` (default 120), then exit 1 `locked`, nothing changed. The holder releases it on every exit path. `status`, `init`, `scrub` and `list-managed` take no lock: `meta-base` is always replaced by an atomic rename, the last two only read the working tree / index, and all scratch state is per-run.

**Pull order.** `pull` first decides the twin set (refusing it if it must — **Twin set**), then builds and renames every union — the three `.jsonl` union paths and the ordered `.dismissed-decisions` merge — BEFORE any take-R write or delete. Each union re-reads its working file and refuses when it no longer hashes to the planned `L` (`<path> changed during the sync`, exit 1); run first, that refusal leaves every other managed file and `meta-base` untouched. Every file `pull` writes — `.supervisor/twin/.provenance.jsonl` included — gets the mode a plain `>` gives it (`0666 & ~umask`); `write-system-contract.sh` sets no mode either. Before the first fetch, `pull` and `push` also refuse when `<gitdir>/meta-base` exists but is **not a regular file** (e.g. a directory): exit 1 naming `meta-base`, nothing fetched, written or published, the path left as found — otherwise it would read as "no base" and a push would publish before failing to record it.

**Exit codes.** `0` ok / `meta_sync: no_changes`; `1` conflict, `no_remote_branch`, fetch failure, `init` refusal, exhausted push retries, `tree_guard`, `locked`, `not_a_file`, `newline_in_path`, `branch_mismatch`, `mode_unknown`, `base_branch_mismatch`, a `meta-base` that is not a regular file, usage error, a `list-managed` enumeration refusal; `2` scrub hit (`push` and `scrub`). `twin_refused`, `learning_skipped` and `learning_tracked` are stderr-only and leave the exit code unchanged — they are not refusals of the command, so they are not in this list (an unreadable git index is: exit 1, nothing changed). Once the branch is resolved, `status`'s first line is exactly one of `synced <sha> on <branch>` / `local_ahead <n>` / `remote_ahead` / `conflict <n>` / `no_remote_branch` / `unreachable` / `never_synced` / `base_branch_mismatch` and it always exits 0 (a `branch_mismatch` / `mode_unknown` / usage refusal happens before it runs). That first line counts **run-history paths only** — a learning-only difference (a twin provenance fork included) never changes it, so `lane-remove`'s `local_ahead` refusal and every other parser behave as before; `--paths` names the counted paths after it, and the opt-in `--learning` adds ONE last line, `learning: <conflict <n> | local_ahead <n> | remote_ahead | synced>; consent <granted|declined|none|unknown>`, over the learning stores alone — a tracked learning path is not counted in the state, and when at least one exists the line ends `; tracked <n>` (absent otherwise). `init` is the only command that may create the branch (an empty orphan commit) and refuses when it already exists; a missing branch is never treated as success (a clone whose `origin` is a local path is the common cause).

**Stated limits.**

- **A conflict needs a human.** The script never picks a side: the three `.jsonl` union paths keep both sides' lines, the `.dismissed-decisions` ordered merge keeps every distinct row and orders decisions by their own timestamps (never by which side wrote them), a twin fork refuses the twin set, and every other conflicted path is reported with nothing changed.
- **A learning-store conflict outside the twin set aborts the whole sync, consent or not.** An agent-memory proposal `.md` both sides changed (or, with no `meta-base`, one matching no branch-history blob) is a `meta_sync: conflict` like any `.md`: `pull` and `push` exit 1, nothing changed — so `meta-entry`'s pull (every `/automate` start or resume) is blocked by a store this machine may have declined to publish, and a `trail-pr` `--paths-from` push by a proposal it never listed. Manual resolution: make the two sides agree (`git show origin/<branch>:<path> > <path>`, merging any local edit in by hand), then re-run. Follow-up candidate: extend the twin set's hold-don't-abort rule to the other non-union learning stores.
- **Slug detection is forge-context only** — `github.com` / `gitlab.com` / `bitbucket.org` URLs (host in any letter case) and `repo` fields (key in any letter case; key and value bare or in double, single or back quotes). Home paths match in any letter case; token prefixes are matched case-sensitively because issuers emit exactly one case. A bare `owner/repo` elsewhere in prose is not detected (a bare `a/b` rule would match every relative path). The scrub is a pre-publication gate over named patterns, not complete PII coverage; `test-committed-twin-scrub.sh` is a test with placeholder deny terms, not a scrub.
- **On this repo's own history the whole-set push fails closed** (absolute home paths in some run files and done briefs, a placeholder forge slug in a requirement) until those files are cleaned or excluded with `--paths-from` — correct behaviour, cleared by `migrate-branch-mode.sh scrub` before a migration.

Self-tests: `scripts/test-meta-sync.sh` (hermetic bare origin + clones; includes sed-patched mutation controls — see the script header's `# Covers` list).

**Engine integration (branch mode).** The `/automate` engine uses this branch only in a repo that opted in through `setup-memory.sh apply --branch-mode <branch>` (one tracked mode line in the managed `.gitignore` block, read only by `setup-memory.sh mode`): `automate-helpers.sh meta-entry` pulls before the engine first reads run history, `automate-trail.sh trail-pr` pushes the evidence-gated trail with `push --paths-from` instead of opening a PR (it never carries the learning stores), and `session-resume.sh` reports an unpulled clone OFFLINE from `meta-base` presence alone (never `status`, which fetches). Contract, abort-vs-park mapping and honest limits: `skills/automate-loop/SKILL.md` §13.

---

## System Twin homing contract

The **System Twin** maintains a persistent, per-subsystem **System Contract** artifact store under
`.supervisor/twin/`. It is an advisory artifact store in the same family as `.supervisor/memory/`:
**subordinate to the human-authored CLAUDE.md**, propose-only, and NEVER an enforcement boundary.

| Property | Contract |
|----------|----------|
| Store layout | `.supervisor/twin/contracts/<subsystem-id>.md` (one SYSTEM_CONTRACT artifact per subsystem; see `docs/RESULT_SCHEMAS.md` §"SYSTEM_CONTRACT") + `.supervisor/twin/.provenance.jsonl` (hash-chained provenance ledger). |
| **Sole writer** | `scripts/write-system-contract.sh` is the **ONLY** writer of `.supervisor/twin/`. No agent writes the store directly. |
| Builder/reader split | An ephemeral, Bash-capable **builder** writes contracts via `write-system-contract.sh` from a **pinned repo-root CWD — never worktree-relative**. **Readers** (ST2 read-path, ST3 conformance) use `read-system-contract.sh`, the read-side provenance gate that drops un-provenanced / post-chain-break contracts and logs drops to `.supervisor/logs/twin.log`. |
| Context-Keeper is OUT | Context-Keeper is **explicitly NOT in this path**. It remains the sole writer of `state.md` on the parallel path only; it neither writes nor gates `.supervisor/twin/`. |
| Worktree-guard = enforcement | The **real enforcement** of the sole-writer / pinned-CWD contract is the writer's worktree-guard: `write-system-contract.sh` refuses to run from a linked git worktree (where the top-level `.git` is a FILE, not a dir) with **exit 3**. A twin write inside a worktree would diverge and be lost on `git worktree remove`. This mirrors `write-project-memory.sh` (red-team F1). |
| Advisory-subordinate-to-CLAUDE.md | Contracts are propose-only. Any conformance check against them (`SUPERVISOR_RESULT.contract_conformance`) is **advisory only** — it NEVER changes `heal_decision` and NEVER blocks a PR; on conflict, CLAUDE.md wins. |
| Fail-safe | The writer is a safe no-op (exit 0) when no sha256 tool is available; the reader emits nothing and exits 0 in the same case. Writes are atomic (temp + same-filesystem rename inside the twin dir), bounded by a contract-file cap (`SYSTEM_TWIN_MAX_CONTRACTS`, default 200) with write-time eviction, and de-duplicate identical, **ledger-trusted** contract bodies. The trust qualifier is load-bearing: an unchanged body whose hash has no chain-valid `add` is NOT deduped — it re-provenances instead, because a writer that treats an out-of-band-edited file as a no-op can never repair its own store (2026-09-01 dark-store incident). |

`.supervisor/twin/` is covered by the repo's existing `.supervisor/` `.gitignore` entry (the store is
session-local state, not committed). Self-tests live in `scripts/test-system-contract.sh`.

---

## Agent Timeout Rules

| Agent | maxTurns | On timeout |
|-------|----------|------------|
| Supervisor | `maxTurns: 60` (harness ceiling) + internal 50 tool-call budget | Checkpoint and halt |
| Execute Manager | 80 | Return EXECUTE_CHECKPOINT |
| Worker | 100 (raised from 40: a measured worker run needed 82 tool calls / 79 assistant messages and was resumed; the self-review stage needs headroom) | Return WORKER_RESULT status=failed |
| Code Reviewer | 40 | Return partial review |
| Context-Keeper | 3 | Fail (caller retries once) |
| Launch Pad | 55 | Return partial brief with LOW confidence |
| Plan Reviewer | 20 | Return partial review |
| Product Owner | 40 | Return partial stories |
| Orchestrator | 40 | Return partial task plan |
| Red Team Reviewer | 60 | Return partial audit |
| review-pr-runner | 60 | Emit REVIEW_HEAL_RESULT with `decision: ESCALATED` (loop incomplete → escalate, never merge) |

### Standalone review-and-heal loop budget

The standalone PR review-and-heal loop (`/review-pr` + `loomwright:review-pr-runner`) mirrors Supervisor **Phase 4.5** semantics, so its budgets are sized against the existing self-heal / code-reviewer conventions:

| Bound | Value | Rationale |
|-------|-------|-----------|
| Iteration bound | ≤ 3 review→fix→re-review cycles (default) | The `--heal-iterations` analogue; identical default to Supervisor Phase 4.5's `--heal-iterations 3`. On exhaustion with issues remaining, the loop emits `decision: ESCALATED` (never auto-fixes past the bound, never merges). |
| Runner `maxTurns` | 60 | Sized above the code-reviewer's 40 because the runner additionally hosts up to 3 `code-reviewer` reviews plus up to 3 `general-purpose` fix workers in its own session; on timeout it emits `REVIEW_HEAL_RESULT` with `decision: ESCALATED`. |
| Per child `code-reviewer` | inherits the code-reviewer's 40-turn budget | Each review iteration is an ordinary `Task(code-reviewer)` with `review_mode: diff_review`, unchanged from Phase 4.5. |
| Per child `general-purpose` fix worker | bounded fix scope (`new` at or above the fix floor only) | Allowlist Read / Write / Edit / Bash / Glob / Grep, **NO Task** (a fix worker may not dispatch further subagents). |
| Per `gh`/`git` invocation | short (~20s soft) | SOFT guideline (same convention as the Phase 1.5 gate below); branch resolution (`gh pr view`), PR comments (`gh pr comment`), and regular pushes (**never `--force`**). |

The loop **NEVER merges a PR** (the only executor is the `/automate` gate in `skills/automate-loop/SKILL.md` §10, whose condition 1 needs this loop's `READY` and whose conditions 6 and 7 — `scripts/classify-risk.sh` high-risk and `scripts/rules-gate-verdict.sh` stamped countable `must`-rule checks, no override — are decided by the gate itself, never here; the loop separately withholds `READY` while such a rules check fails, `skills/review-heal/SKILL.md` §"READY redefinition") — its terminal `decision` values are `PASS` (clean diff, PR left open for a human), `ESCALATED` (findings posted + best-effort notify, PR left open), and — under `--until-mergeable` only — `READY` (merge-identical to `PASS`/`ESCALATED`; distinguished in the run record by `termination_reason: converged | bound_hit | sub_floor_converged | ci_untrusted | claimed | claim_unreadable | claim_lost | claim_holder_not_in_session` (the four claim values always pair with `ESCALATED`), none of which are auto-merge-eligible for `sub_floor_converged`/`ci_untrusted` — see `automate-loop/SKILL.md` §10 condition 1). `ci_untrusted` (ci-trust-probe-01) is ESCALATED-only, never READY — `scripts/ci-run-probe.sh` classified the only remaining READY-blocking required check(s) `untrusted_infra` (a narrow, evidence-based live-infra probe; never a timestamp). Authoritative loop semantics live in `skills/review-heal/SKILL.md`; the `REVIEW_HEAL_RESULT` block is defined in `docs/RESULT_SCHEMAS.md`.

### Fresh-process dispatch contract (post-`/supervisor` auto-review)

The plain-`/supervisor` completion tail hands off to the review-and-heal loop via a fresh OS process **by default** (the AC7 until-mergeable default), opt-out below:

| Property | Value |
|----------|-------|
| Dispatcher | `loomwright/scripts/dispatch-pr-review.sh` (runtime path `${CLAUDE_PLUGIN_ROOT}/scripts/dispatch-pr-review.sh`). |
| Dispatch shape | Launches a brand-new detached **headless** `claude -p --permission-mode dontAsk --allowedTools <pinned list> --disallowedTools <pinned list> --agent loomwright:review-pr-runner <pr-url>` operating-system process — a true fresh session where the runner is the main agent and can therefore spawn `code-reviewer` / `general-purpose` children (sidesteps the subagents-cannot-spawn-subagents limit). `-p`/`--print` is required: `--agent` only selects the agent, it does NOT imply headless, and the no-`-p` interactive form can hang when detached with no TTY (mirrors `dispatch-pr-postmortem.sh`). **Permission regime is PINNED, never inherited (red-team-hardening item 01, v15.86.0+):** `--permission-mode dontAsk` + an explicit `--allowedTools` allowlist (Read, Grep, Glob, Task, the scoped `git`/`gh` `Bash(...)` entries, plus any doubly-declared test/lint runner) + `--disallowedTools WebFetch,WebSearch`, constructed by ONE shared function both the `DRY_RUN_DISPATCH` diagnostic and the real launch read. A pre-dispatch **regime probe** resolves the ambient `permissions.defaultMode` (project local > project shared > user settings); a permissive/unreadable resolution with no `LOOMWRIGHT_DRAIN_ALLOW_PERMISSIVE=1` opt-out (process-env only, never named in any prompt file) degrades the dispatch to review-only (`LOOMWRIGHT_PR_IS_FORK=1` semantics) and records `regime=permissive_refused`. If this `claude` build's `--help` cannot pin a headless allowlist-honouring mode, the dispatcher exits 0 with `PERMISSION_REGIME_UNPINNABLE` and does NOT dispatch — refuse, don't guess (decision R1). Full contract: `scripts/dispatch-pr-review.sh` header PERMISSIONS section. |
| Gating | **Default-ON** after a PASS/normal completion that produced a PR (the AC7 until-mergeable default). Suppressed by `--no-auto-review` OR `.auto_review == false` in `.supervisor/config.json` (legacy `.supervisor/notify-config.json` still read as a fallback; the new path wins when both exist). `auto_review: true` / `--auto-review` are now **redundant legacy explicit-enable signals** (honored, no-op-equivalent). The until-mergeable drain signal itself is opt-out via `--no-until-mergeable` / `.auto_until_mergeable == false` (when opted out the runner runs the plain diff-only `/review-pr`). Cost/runaway-guarded by the dispatcher's per-PR idempotency marker. |
| Failure policy | Fire-and-forget; **always exits 0** — a dispatch failure never fails or blocks the completing `/supervisor` run. |
| Death detection + bounded re-dispatch (red-team-hardening item 04, v15.88.0+) | The wrapper's `trap cleanup EXIT` checks, AFTER the runner process exits, `grep -q 'REVIEW_HEAL_RESULT' "$_log"` — the SOLE mechanism deciding whether a run completed vs silently died (a scoped-check wait `wait-for-checks.sh` the model backgrounded, then ended its turn on — under `claude -p` that IS process exit). Absent ⇒ writes `.supervisor/review-dispatch/<hash>.died` (tab-separated `ts`/`pr_url`/`exit_code`/`last_log_line`/`attempt` via `printf`), appends `DRAIN_DIED` to the run log, fires `notify-desktop.sh` + `send-webhook.sh --gate-type drain_died` best-effort. The dispatcher's own `①` marker guard then treats `<hash>` + `<hash>.died` (attempt 1) TOGETHER as "not dispatched" for exactly ONE automatic re-dispatch by whichever caller invokes it again; a SECOND death (`.died` `attempt=2`) makes that SAME guard treat the pair as genuinely dispatched/exhausted, refusing a third — bounded, never unbounded. Surfaced at `session-resume.sh` ("Drains that died without a result"), `status-line.sh` (`⚠ drain died`), and `/automate`'s RECONCILE (`skills/automate-loop/SKILL.md` §4, `owned_drain_result: died` / `pause_reason: drain_died`, never `awaiting_merge`). Test coverage + the BLOCKING mutation control proving the grep is load-bearing: `scripts/test-dispatch-pr-review.sh` cases 37–42. |
| `/autonomous` contrast | The `/autonomous` EVALUATE path does NOT use the dispatcher — it chains the review-heal loop body as a Task-spawned step (fresh isolated context, not a nested `claude` process). |
| No-recursion invariant | `/review-pr` operates only on an existing PR URL and never creates a PR, so the auto-dispatch cannot retrigger itself on a PR it just produced. |

### Supervisor Phase 1.5 PRE-FLIGHT SYNC budget

The Phase 1.5 PRE-FLIGHT SYNC gate (remote-state reconciliation, runs after Phase 1 ACQUIRE and before Phase 2 PLAN) is itself a bounded sub-phase inside the Supervisor's 50-tool-call budget:

| Bound | Value | Rationale |
|-------|-------|-----------|
| Tool-call budget | ≤ 6 tool calls | Hard ceiling for the whole gate (`git log`, `gh pr list` + per-PR file listing, classification reads, the cited-line premise check). |
| Marginal cost (common path) | ~2–3 tool calls | Reuses Phase 1 ACQUIRE's explicit-refspec fetch of the base into `origin/$BASE_BRANCH` (`git fetch -q origin "+refs/heads/$base:refs/remotes/origin/$base"` in `sn_acquire`, no base checkout), so the CLEAR path adds little; the `unverified` / `--skip-preflight-sync` paths cost less. **Unchanged when the goal/requirement cites no `path:line` refs** (signal (d) below has nothing to check). |
| Per-invocation soft budget | short (~20s per `gh`/`git` invocation) | SOFT design guideline — no native shell-level enforcement; the agent self-limits (or abandons the call) by judgment, e.g. via an explicit Bash `timeout`. On any tooling unavailability, error, or timeout the gate records "pre-flight unverified", emits one warning, sets `preflight_sync = unverified`, and continues — it NEVER hard-blocks on a tooling failure. |
| Signal (d) — cited-line premise check (harness-port/03) | +1 tool call, ONLY when refs exist and budget allows | ADVISORY ONLY (`skills/preflight-sync/SKILL.md` signal (d)); runs LAST, after (a)/(b)/the corroboration control/(c); ONE batched Bash call regardless of ref count; skipped silently (`premise_check=skipped_budget`) when fewer than 2 calls of the ≤6 cap remain (i.e. 5 or more already used). Can never cause `preflight_sync = unverified` and never counted against the common-path figure above when 0 refs are cited. |

Authoritative gate semantics live in `agents/supervisor.md` §"Phase 1.5: PRE-FLIGHT SYNC"; the `preflight_sync` SUPERVISOR_RESULT field and the `preflight_overlap_detected` AUTONOMOUS_RUN status_reason are defined in `docs/RESULT_SCHEMAS.md`.

---

## Stacked Branches (autonomous loop)

**New in v14.0.0** — the `/autonomous` orchestration shell now defaults to
**stacked branches** within multi-iteration runs. This subsection documents
the contract, the two-line-of-defense PR-base verification, and the
out-of-order merge hazard.

### Default semantics (stacked-branches mode)

- **Multi-iteration is the default** in v14 (v13's "default single, opt-in
  multi" flipped). Iter N+1's feature branch is created from
  `iterations[N].branch` (the branch the previous iteration's Supervisor
  produced) rather than from `main`. No merge is required between
  iterations — the next iteration just builds on top.
- The opt-out is `--no-stacked-branches`, which reverts to v13 cadence:
  each iteration branches from `main` and the user must merge the prior
  iteration's PR before the next iteration can run safely.
- The declared base for each iteration is recorded in
  `SUPERVISOR_RESULT.branch_base` (v14.0.0 additive field; see
  `docs/RESULT_SCHEMAS.md` §"SUPERVISOR_RESULT"). When absent OR `null`,
  consumers treat the base as `"main"`.

### Two-line-of-defense PR-base verification

Stacked branches make base-branch correctness load-bearing — if iter N+1
opens its PR against `main` instead of `iterations[N].branch`, the diff
appears to contain iter N's work too, and reviewers will be confused at
best and self-heal will fix the wrong things at worst. v14 verifies the
base at two independent sites with identical retry policy:

1. **Supervisor — Phase 4 self-verify** (first line of defense). After the
   PR is created, Supervisor reads back the PR's actual base via `gh pr view`
   and compares it to the declared `branch_base` from the brief. Mismatch
   triggers Phase 4.5's base-mismatch cleanup (close-and-redo path; surfaced
   via `SUPERVISOR_RESULT.pr_state`). See `agents/supervisor.md` §"Phase 4
   self-verify" and §"Phase 4.5 base-mismatch cleanup".
2. **Autonomous loop — EVALUATE PR-base verification** (second line of
   defense). After Supervisor returns, the loop independently re-reads the
   PR's base via `gh pr view` and compares it against the expected stacked
   parent (`iterations[N-1].branch`). Mismatch triggers the user-prompt-
   and-retry policy (AC-14); terminal abort uses
   `status_reason: "iter_pr_base_mismatch"`. See
   `skills/autonomous-loop/SKILL.md` §"EVALUATE PR-base verification"
   (AC-3 + AC-15).

Both sites use the same `gh` retry policy: transient failures prompt the
user before aborting; explicit user abort surfaces as
`status_reason: "user_aborted_gh_retry"`.

### Out-of-order merge hazard

Stacked PRs MUST be merged **bottom-of-stack first**. Merging iter N+1's PR
before iter N's PR is merged (or rebased onto `main`) silently rewrites
history for downstream tooling and can produce a merge commit that contains
work the user did not intend to ship.

The hazard is **documented, not preventable from inside the plugin** —
GitHub's PR UI does not enforce stack ordering, and the plugin cannot block
a merge that happens out-of-band. Two mitigations are in place:

- **`AUTONOMOUS_RUN.iterations[]` ordering** surfaces the intended merge
  sequence. Reviewers MUST follow this order. The `iterations[]` array is
  ordered by `n` — iter 1, iter 2, ... — and that order IS the merge order;
  there is no separate `merge_order` field on the autonomous-run block.
  See `docs/RESULT_SCHEMAS.md` §"AUTONOMOUS_RUN" for the field shape.
- **`SUPERVISOR_RESULT.pr_state`** (v14.0.0 additive field) records the
  per-iteration PR state after Phase 4.5's base-mismatch cleanup. Downstream
  tooling watching for `"closed_by_loop"` or `"close_attempt_failed"` can
  detect iterations whose PRs were retired and avoid trying to merge them.

### Cross-references

- `agents/supervisor.md` §"Phase 4 self-verify" — first-line PR-base check.
- `agents/supervisor.md` §"Phase 4.5 base-mismatch cleanup" — close-and-redo
  path that populates `pr_state`.
- `skills/autonomous-loop/SKILL.md` §"EVALUATE PR-base verification" and
  §"Signal 1" — second-line PR-base check and the stacked-branch rubric gate.
- `docs/RESULT_SCHEMAS.md` §"SUPERVISOR_RESULT" — `branch_base` + `pr_state`
  field documentation.
- `docs/RESULT_SCHEMAS.md` §"AUTONOMOUS_RUN" — v14 `status_reason` values
  associated with the verification paths.

---

## Lanes

`/automate --parallel N` (parallel-automate/05; protocol authority `skills/automate-loop/SKILL.md` §14, per-subcommand contract in the `scripts/automate-lanes.sh` header).

| Contract | Rule |
|---|---|
| Location | A lane is a local clone at `<primary>-lanes/<parent_run_id>/L<n>/` (origin = the primary's remote URL, set before any fetch). Its stream log, `.died` marker and stdin live OUTSIDE the lane at `<primary>-lanes/<parent_run_id>/L<n>.*`; salvage copies at `<primary>-lanes/<parent_run_id>/salvage/`. Both are kept after `lane-remove`, and the `--leaks` `lanes-dir` section excludes exactly those names (never a glob), so a clean wave reads `leaks: none`. A HELD answer is kept coordinator-side at `<primary>/.supervisor/automate/<parent_run_id>.<lane>.answer-pending.json`. |
| Marker | `<lane>/.supervisor/lane.json` (`lane`, `run_id` = `<parent_run_id>-L<n>`, `parent_run_id`, `primary`, `parallel`, `max_tokens`, `created`, `policy`, and `single_lane: true` only when `lane-create` got an explicit `--parallel 1` — single-lane mode, `skills/automate-loop/lanes.md` "Single-lane mode") — every lane-aware seam keys on its presence; `lane-info` prints it, exit 1 when absent. |
| Single write | `lane-create` writes into a lane only `lane.json`, the copied configs, the one-line intake and the relay-hook settings entries; after launch the coordinator writes only (this row is the one list; `automate-lanes.sh`'s header and `skills/automate-loop/lanes.md` cite it): `lane-answer`'s answer file; `lane-launch --no-cheap`'s removal of `cheap` from `lane.json`; the wave-end `ready_for_release` → `awaiting_merge` conversion (`lane-convert-ready`, once the lane process has exited) with its metadata push (trail-pr's failure marker and Progress line included) — on a merged lane's re-run, also `closeout --no-trail` inside the lane (the requirement stamp, the check-off and the `## Current` reconcile, before that push), `finalize-empty`'s `## Status: done` and its Progress lines (branch mode; mode off with `--no-trail`), and on a close-out leftover the `<run_id>.closeout-leftover` marker (removed by a later complete closeout); `lane-remove --abandon`'s record on a `gone` lane (the reconcile-status `done_with_escalation — ABANDONED (<row>)` stamp, the `jobs/done/` → `jobs/failed/` brief move, the same push) just before salvage and removal; and `lane-scope-decide` on a lane held `scope_hold` (its release / serialize lines, its brief's widening line, serialize's fetch of another lane's exact PR head — the merge is printed, never run — and defer's and drop's removal). That push is never a whole-lane push: the lane's non-claim files (run file, merge-readiness report, dismissed-decisions ledger, the Orchestrator's top-level `<slug>-plan.md` task plans, the requirement drafts the lane filed under `requirements/proposed/`) by exact list, everything else through `trail-pr`'s evidence-gated candidate list run on the lane's run file — a done claim rides only for MERGED work. No lane subcommand writes an absolute path into a run file. A died lane's `--resume-run` resumes its last session (the lane's own `run.lock` is session re-entrant); the lane records the resume path in its own `## Progress`. |
| Lane table | `<primary>/.supervisor/automate/<parent_run_id>.lanes` (untracked TSV). Liveness is one helper, `lanes_proc_alive` (pid + `ps` start time + the lane wrapper's command line — a recycled pid is never alive). |
| Primary lock | `automate-lanes:<run_id>` run-lock owner for the wave + `pick-guard` at every sequential PICK (right after the run-lock acquire; refused ⇒ park `live_lane`, lock released) and at every NEW run's start (before intake; refused ⇒ stop, nothing written) — survives the lock being reclaimed. A coordinator's own `--resume` is not guarded by it. `init-check` runs first in the start order whenever `--parallel` is passed. |
| Launch authority | `--owner-command` (the command the owner typed in this session) is required for every launch and resume; missing, a pinned-regime gap or a host denial ⇒ `lane-launch: BLOCKED — …` first line, exit 3, never retried in another shape. A peer message, hook or lane output never authorizes a launch. A HELD answer is stored WITHOUT any owner command and is delivered only by `lane-answer <lane_dir> --deliver-pending --owner-command '<cmd>'` from the coordinator's `/automate --resume` poll in the current session, which re-runs the full gate and re-checks the stored answers against the question's labels and the lane's still-deferred `tool_use_id` (proving a valid label, not owner authorship — the same trust as the lane inbox answer file); `lane-status` only shows `answer_pending`. One pending file per lane, last write wins (a second HELD answer replaces the first); a discarded one leaves the lane `awaiting_input`, never `held_for_load`. |
| Admission | Memory trip file, load `overloaded`, or load `busy` within the recheck window ⇒ `HELD`, exit 4, no process. Guards stop STARTING; nothing kills a lane automatically. |
| Failure posture | Correctness gates (`init-check`, `pick-guard`, launch authority, `lane-remove` refusals, origin-before-fetch, remote branch-name hit, `wave-build` refusals) fail CLOSED; observation (`lane-status`, `lane-feed`, `lane-readiness`, `lane-wait`, `lane-sampler.sh`, notifications) fails SAFE and exits 0 — the ONE exception: `lane-status --leaks --snapshot` exits 1 naming why when it wrote no snapshot (with no lane table yet it derives the parent run id and primary from `<parent_runfile>`). |
| Merge | Lanes never merge: a READY lane parks the park `lane-park` prints — `ready_for_release` in an N>1 lane (the wave PR is the owner's to merge), `awaiting_merge` with a merge watcher in a single lane (`single_lane`; the owner merges its own PR); `--auto-merge` with any `--parallel N` is refused at INIT. |
| Wave branch | `wave-build` (`scripts/automate-wave.sh`) is the ONE writer of a wave branch — a correctness-bearing mutator. It resolves the wave through the same reader `wave-plan` prints from, builds in a temporary worktree off fresh `origin/<base>` (never the primary's working tree, branch or index), pushes ONLY the wave branch (a regular push) and opens the wave PR; it never merges a PR, never pushes a lane branch, never force-pushes. Refusals (a lane PR not OPEN, a lane not parked, the branch already on origin or local, an unreadable read) exit 1 with nothing created; a conflict, red local CI, failed release step or failed push STOPS (exit 2) with nothing pushed and the worktree kept; an OPEN wave PR makes a re-run `done` (exit 0). Before creating anything it prints the same-wave overlap check (`_lanes_wave_overlap`, shared with `wave-plan`): the files more than one lane of the wave changed, from each lane PR's diff, carried into the wave PR body and its result line — WARN-ONLY, never a refusal, hold or reorder (owner decision 2026-10-17). Its own per-run lock (`<run_id>.wave-build.lock`), never `run-lock.sh`. Merging the wave PR stays the owner's. |

## Worktree Naming Convention

Prevents collisions between parallel workers.

```
Path:    ../{repo}-{task_id}-{slug}
Branch:  feature/{task_id}-{slug}
Example: ../myapp-42-add-auth, branch feature/42-add-auth
```

- Worktrees added through the Bash tool in a repo the plugin has run in (the observer is gated on `.supervisor/` already existing at the log root) are recorded by the `PostToolUse (Bash)` observer (`worktree-audit.sh record`, v15.66.0) into `.supervisor/logs/worktrees.log` and read back by the read-only `worktree-audit.sh report`, which lists recorded-but-never-removed worktrees `git worktree list` still shows (surfaced by `session-resume.sh`; a hand-run `worktree-audit.sh note removed <abs>` dismisses one you are keeping); the former `WorktreeCreate` hook aborted native worktree creation and is gone
- `.supervisor/salvage/` is owned by `worktree-salvage.sh` (v15.67.0) — in the DISPATCHING checkout's `.supervisor/` for the drain (passed as `--dest`, beside the per-PR marker), in the true primary checkout (the parent of `git rev-parse --git-common-dir`, the script's default) for FINALIZE: before every plugin-owned removal — the review drain's three `--force` sites in `dispatch-pr-review.sh` and FINALIZE step 4 — it writes `<basename>-<ts>/` there (`BASE_SHA`, `tracked.patch`, `modified/`, `untracked/`, `README.md`) only when the worktree held uncommitted content; gitignored runtime state is never captured; a salvage failure never blocks the removal; retention/pruning of that directory is reconciler-repair item 06's, not this bullet's
- Sibling directory (not nested) prevents git issues
- Branch matches worktree slug for traceability

---

## Worker File Change Limits

| Metric | Limit | On exceed |
|--------|-------|-----------|
| Files modified | 25 | Worker must split task, return WORKER_RESULT status=partial |
| Files created | 10 | Worker must split task, return WORKER_RESULT status=partial |

Prevents runaway refactors and reviewer context explosion.

---

## Result Schema Versioning

All result schemas include a `schema_version` field. Current versions: CODE_REVIEW_RESULT at `schema_version: 3` (review modes + consistency audit; v2 accepted for legacy); WORKER_RESULT at `schema_version: 2` (outputs_verified contract; v1 accepted for the v12.0.0 transition window); AUTONOMOUS_RUN at `schema_version: 2` (v14.0.0 status_reason extension; v1 accepted, no hook validation); LAUNCH_PAD_RESULT at `schema_version: 1` (added v14.2.0, validated by `scripts/validate-launch-pad-result.py`); all others at `schema_version: 1`.

1. Hooks verify `schema_version` is supported before validating fields
2. If `schema_version` is unrecognized, hook warns but does not block
3. New fields can be added without breaking existing validation
4. Breaking changes require incrementing `schema_version`

---

## Published Capability Contract

`loomwright/capabilities.json` is the generated, versioned contract a host reads to learn what the installed plugin offers (agents with their runtime agent type, commands, skills, result schemas, hooks and what each hook writes). Generated by `scripts/build-capabilities.sh`, kept current by a CI + `ci-local.sh` staleness gate. Schema, derivation rules and compatibility policy: [`CAPABILITIES_CONTRACT.md`](CAPABILITIES_CONTRACT.md). It is outbound and unrelated to the inbound `CAPABILITY_BASELINE.json`.

---

## Quantitative Performance Targets

| Metric | Target | Source |
|--------|--------|--------|
| Task pass rate | ≥90% | WORKER_RESULT status=completed |
| First-pass review rate | ≥80% | CODE_REVIEW_RESULT decision=PASS |
| Worker retry rate | ≤10% | Logs (retry count / total spawns) |
| Merge success rate | ≥95% | Supervisor FINALIZE outcomes |

Tracked in `.supervisor/observations/metrics.jsonl` when learning system is active (v7.0.0+).

---

## Prompt Token Budgets

A CI ratchet on **prompt inventory**, in three tables. An **agent's** weight is its spawn-time weight: its `.md` prompt **plus every skill preloaded via its frontmatter `skills:` list** (those skills are injected at spawn time). A **skill dir's** weight is every `*.md` under `loomwright/skills/<dir>/`, counted recursively (a future `references/` subfolder is measured, never skipped); loose files at the skills root (`SKILLS_INDEX.md`, `SKILL_TEMPLATE.md`) are not skill dirs and are not measured. A **command doc's** weight is `loomwright/commands/<stem>.md` **plus every `*.md` under `loomwright/docs/command-parts/<stem>/`**, counted recursively (a split command's on-demand parts, automate-speed/22 — the bytes a full read pays; no parts dir = the router alone; a dir under `docs/command-parts/` with no matching command doc is an orphan and fails CLOSED). Skills and commands are read on demand rather than injected at spawn, so they carry their own ceilings instead of being folded into an agent row (a preloaded skill is measured in both places). `scripts/check-token-budget.sh` measures all three and fails the build (exit 1) when any exceeds its declared budget, when an agent, skill dir or command doc has no entry, when an entry is orphaned or non-integer or its key is empty or carries a newline, when a `.md` sits in a subdirectory of `loomwright/commands/` (only `commands/*.md` is measured), or when a dir is missing or empty (every empty dir is reported before the run exits 1).

> **Proxy, not an exact token count.** The weight is an **offline proxy** — `bytes / 4`, never a call to Anthropic's `count_tokens` API (CI has no network). It therefore controls **prompt inventory growth** (how many words we ship per spawn), **not live tokenizer inflation** (e.g. Opus vs pre-4.7 token ratios) — a byte proxy cannot track tokenizer changes. Every number the gate and this table surface is **proxy tokens**, never an exact Anthropic count.

**Authoritative source:** `loomwright/docs/prompt-token-budgets.json` (`.agents`, `.skills`, `.commands`) — the gate reads that JSON; the agent table below and the skill and command tables at the end of this section **mirror** it for humans. On any change, edit the JSON and its mirror row together (the gate fails on a drifted, missing or ghost row in any of the three tables).

**Raise rule:** to raise a budget, edit `.agents[<stem>].budget` / `.skills[<dir>].budget` / `.commands[<stem>].budget` in `prompt-token-budgets.json` **in the same PR that breaches it**, update its mirror row in the same edit, and set that entry's `note` to a **ONE-line reason** (under 200 chars). History never goes into a `note`: it goes to `CHANGELOG.md` (via the PR's `changelog.d/` fragment) and, for an agent, to a raise-log entry below. Because the gate reads the JSON, every raise shows up in the PR diff and is reviewable. Budgets are a **ratchet against unmeasured growth, not a diet** — shrinking prompts is separate follow-up. Initial budgets = measured proxy value + ~10% headroom, so nothing fails at introduction (agents at v15.10.0; skill dirs and command docs at automate-speed/17).

| Agent (`loomwright/agents/<stem>.md`) | Budget (proxy tokens) | Measured (proxy tokens — see ¹) | Preloaded skills |
|---|---|---|---|
| `code-reviewer`     | 19452 | 17683¹ | 1 |
| `context-keeper`    | 3921  | 3564¹ | 0 |
| `execute-manager`   | 21277 | 19342¹ | 2 |
| `launch-pad`        | 52591 | 47810¹ | 7 |
| `orchestrator`      | 10357 | 9849¹ | 1 |
| `plan-reviewer`     | 12462 | 11382¹ | 0 |
| `product-owner`     | 19533 | 18053¹ | 3 |
| `red-team-reviewer` | 6666  | 6060¹ | 1 |
| `review-pr`         | 33564 | 30512¹ | 2 |
| `rubric-grader`     | 2486  | 2260¹ | 0 |
| `supervisor`        | 21950 | 19954¹ | 0 |
| `worker`            | 6423  | 5839¹ | 0 |

¹ **Marks a LIVE re-measure, not the frozen v15.10.0 baseline.** Every ¹-marked cell in the table above carries a figure re-measured at the event named for it below (since automate-speed/18 every row is ¹-marked, `rubric-grader` included: that item re-baselined every cell to the live measure, so no frozen v15.10.0 cell remains and the events below are history; every row is marked, and the column header deliberately no longer asserts a single version, because most cells are no longer that version's measurement). The marked set has grown several times since this footnote was first written, so it is described here rather than counted. **The first such event, the one-writer-derived-state change (v15.16.0 in progress)** — three cells (`context-keeper`, `execute-manager`, `supervisor`) were re-measured because Subtask 2 of that change deleted prompt-instructed progress-state prose from these agents' `.md`/preloaded skills. Deltas (pre-deletion → post-deletion, both live re-measures, git `36c39de` → `e644d9f`): `context-keeper` 2995 → 2780 (−215); `execute-manager` 25934 → 26357 (**+423, an increase** — a bundled bug fix in the same commit added more prose than the deletion removed); `supervisor` 50459 → 50040 (−419). Budgets for `context-keeper` and `supervisor` were tightened by the same delta (preserving each row's existing safety margin, not reset to a fresh measured+10%) — `context-keeper` 3052 → 2837, keeping its ~1.9% margin (its pre-deletion 2995 already reflected unrelated growth over the frozen v15.10.0 baseline 2774; the post-deletion 2780 lands near that baseline by coincidence); `execute-manager`'s budget was deliberately left unchanged at 28550 since its measured value increased. **`context-keeper` re-measured a second time** (PR #116 bot-review fixes, same v15.16.0 in-progress version): reconciling the `initialize`-vs-Session-derivation contradiction added explanatory prose, moving measured 2780 → 3166 (breaching the 2837 budget); raised to 3483 (measured + ~10%) per the raise rule. The `measured` cell/field above reflected this second live re-measure, not the −215 figure from the paragraph above. **`context-keeper` re-measured a third time** (Fix 7 heal iteration 3): marking `record_review` retained-but-uncalled (operations-table row, the `record_review` Details paragraph, and the Unknown-operation error string) added annotation prose, moving measured 3166 → 3471 (leaving only 12 proxy tokens of headroom against the 3483 budget); raised to 3818 (measured + ~10%) per the initial-budget convention, matching the `plan-reviewer` v15.15.0 precedent rather than the compressed-margin convention used for this row's first two re-measures. The `measured` cell/field above reflected this third live re-measure. **`supervisor` re-measured a second time** (PR #116 review-round follow-up, Finding 1): the Phase 1 ACQUIRE idempotent-branch-creation guard (existing-branch detection + safe-reuse-vs-stop decision) plus Finding 2's falsified-claim rewrites moved measured 50040 → 50959 (+919, a real fix, not bloat); budget raised 50802 → 51700 to restore the ~1.5% margin the pre-Finding-1 state held. **`orchestrator` and `review-pr` are now live re-measures too** (Fix 7, v15.18.0): `orchestrator` re-measured 7877 → 8688 and `review-pr` re-measured 22027 → 25413; `supervisor`'s third re-measure moved 50959 → 51814. **`supervisor` re-measured a fourth time (4f, v15.19.0)** — routing all 7 frontmatter-preloaded skills out of `loomwright:supervisor-runner`'s `skills:` list (see `agents/supervisor.md` §"Preloaded Skill Routing (4f)") moved measured 51814 → 20591, a structural drop rather than an incremental change. **That 20591 was the mid-PR figure**; two later edits in the same PR (the Phase 4.5 heal commit, and a paragraph clarifying that this re-baseline is spawn-time frontmatter weight and NOT a session total) moved it again to **21029**, which is what the `measured` cell/field above then reflected — an end-of-PR live re-measure, deliberately taken after the last prose edit so it could not go stale within its own PR. The 22651 budget is **not** re-raised for that drift (realized margin ~7.7% rather than the ~10% used to derive it): the gate is not breached, 1622 proxy tokens of headroom remain, and re-raising to chase each in-PR edit is the treadmill this frozen-metadata convention exists to prevent.

**Known trade-off, not a benefit — de-batching costs Execute Manager tool-call budget.** The same Subtask 2 deletion retired `record_batch` (alongside `queue_ck_update`/`flush_ck_batch`), converting the Phase 3 poll loop's Context-Keeper updates from one batched call covering N events to a direct per-event `Task(Context-Keeper, …)` call each (`skills/async-orchestration/SKILL.md` §"Poll Loop" — "direct call — de-batched, one call per event"), consuming ≥2 calls per subtask instead of ~1 for the whole batch against Execute Manager's 60-call budget documented above. This is **orthogonal** to the progress-state fix: `record_batch` only ever batched `worker_result`/`review`/`decision`/`error` writes — none of which are `## Session` writes — so retiring it did nothing to address the prompt-instructed-bookkeeping miss rate this change exists to fix, and restoring it would not reopen that gap. Restoring a batch operation scoped to the non-`## Session` sections (`record_worker_result`/`record_review`/`record_decision`/`record_error`) is a reasonable follow-up, but is a larger change than this fix's scope and was not made unilaterally here.

> **Re-measure log (automate-speed/18, ceilings lowered to measured + ~10%):** after the automate-speed diet, every row of the agent, skill and command tables was set to the live proxy `bash scripts/check-token-budget.sh` prints, with `budget` = ceil(measured × 1.10) — loose rows lowered, near-breach rows given their full margin back. Every agent row became a ¹-marked live row, `rubric-grader` included, and every `note` became a one-line re-baseline note. Per-row figures: `prompt-token-budgets.json` (the authority) and the tables here; the old values are in the PR diff.

> **Re-measure log (no raise — automate-speed/26, subagent prompt diet):** live weight before → after, every `budget` unchanged: `code-reviewer` 27473 → 17681 (−35.6%; 4 of 5 preloads moved to on-demand Reads), `execute-manager` 31405 → 19283 (−38.6%; `state-management` moved to an on-demand Read), `plan-reviewer` 12377 → 8591 (−30.6%), `worker` 9127 → 5836 (−36.1%). `plan-reviewer` and `worker` become ¹-marked live rows. Moved prose and each preload decision: `docs/rationale/subagents.md`; evidence: `docs/evidence/as26-diet-subagent-prompts.md`.

> **Re-measure log (no raise — module-layout-standard, 2026-10-26):** live weight at origin/main → this PR's head, every `budget` unchanged, per `bash scripts/check-token-budget.sh`: agents `code-reviewer` 17684 → 18256 (1196 headroom, 6.1%), `launch-pad` 43233 → 44090 (3467, 7.3%), `plan-reviewer` 8591 → 9044 (**407, 4.3%** — the tightest agent row), `worker` 5839 → 5916 (507, 7.9%); command `launch-pad` 5013 → 5143 (372, 6.7%); skills `supervisor-readiness` 11545 → 12067 (**633, 5.0%**), `self-heal-advisory` 34268 → 34856 (2839, 7.5%), `quality-checklist` 3874 → 4053 (**209, 4.9%**). The growth is the module-layout standard: its single home in `supervisor-readiness` §"Module layout" plus the citing lines in each consumer. No budget breached; none raised, per the anti-treadmill rule. The three bold rows sit at or under ~5% headroom, so the next PR that grows them is likely to breach. The `measured` cells and JSON fields are not chased: they stay at the automate-speed/26 and automate-speed/18 re-baselines, per the bold paragraph at the end of this section.

> **Raise log (requirement-to-plan-checks, 2026-11-02):** `plan-reviewer` 9451 → 11535 (live 9273 at origin/main → 10486 at the raise, 10528¹ at the end of the PR) — the new partly-conditional Criterion 22 "Requirement Fit" (the two-way requirement ↔ brief mapping, the `### Requirement fit` table, the `requirement_fit: fulfils | under | over | skipped` field and issue category) plus its Decision Matrix row breached the 178-headroom row; restored to measured + ~10% per the raise rule. The same PR raised two non-agent ceilings, recorded here for completeness: skill `user-story-writing` 4732 → 5709 (live 4452 → 5190; the Story Template's `### Non-goals`, `### Owner decisions` and `## Validation (must pass before merge)`) and command `product-owner` 10258 → 11537 (live 9638 → 10488; the same three sections in its Output Format and Persist step, plus the missing-proof flag).

> **Re-measure log (no raise — requirement-to-plan-checks, 2026-11-02):** live weight at origin/main → this PR's head, every `budget` unchanged, per `bash scripts/check-token-budget.sh`: agents `launch-pad` 44872 → 45127 (2430 headroom; the Phase 5.5 `--- SOURCE REQUIREMENT ---` spawn-contract paste and the refine branch's add-coverage rule), `product-owner` 15939 → 16719 (637 headroom; its Output Format and Persist step gained Non-goals, Owner decisions and Validation, plus the missing-proof flag); command `launch-pad` 5143 → 5326 (189 headroom; Criterion 22 in the Phase 5.5 conditional list). No budget breached; none raised, per the anti-treadmill rule. The two agent rows are ¹-marked LIVE rows; all three table cells and JSON `measured` fields carry these end-of-PR figures.

> **Raise log (qa-split/09, the `verify:` kind and the `unknown_kind` refusal, 2026-11-28):** `launch-pad` 47557 → 52591 (measured 47556 → 47810¹) — Phase 6 action 2a's `strip-cmd-bullets` keep list and its non-interactive twin now name `rule:` and `verify:` (with its alias) and say an `unknown_kind` bullet is never flagged, and the preloaded `supervisor-readiness` skill's Executable Acceptance kind bullets gained `verify:` and `unknown_kind` and the new hash input; the breach was 253, restored to measured + ~10% per the raise rule. `plan-reviewer` (Criterion 14's `verify:` and `unknown_kind` LOW issues, live 11382 → 11713) and skills `self-heal-advisory` / `supervisor-readiness` stayed within budget, unchanged.

> **Re-measure log (no raise — PO/Orchestrator publish-on-write, 2026-11-28):** live weight before → after this change, every `budget` unchanged (none breached), per `bash scripts/check-token-budget.sh`: agents `orchestrator` 9415 → 9849 (508 headroom), `product-owner` 17757 → 18053 (1480); commands `orchestrator` 3508 → 3751 (**108, 2.8%** — the next PR that grows it is likely to breach), `product-owner` 11617 → 11912 (867). The growth is the Persistence Mode publish step (`automate-helpers.sh meta-publish`) and the reworded Collaboration note, each mirrored in the agent and command copies. The four `measured` cells and JSON fields carry these figures.

> **Raise log (#919, defect evidence at intake, 2026-11-15):** agent `product-owner` 17356 → 19533 (measured 17195 → 17757¹); command `product-owner` 11537 → 12779 (measured 11004 → 11617); skill `user-story-writing` 5709 → 6381 (measured 5535 → 5801), each raised to measured + ~10% per `bash scripts/check-token-budget.sh`. The growth is the mirrored **Defect evidence:** drafting bullet (three evidence classes), the unproven-defect flag at the Pre-persist gate (Assumption Check and Output Format lines, the 3a trigger, the `PO-DEFECT` option bullet, the `<n>` count, a checklist line) and the skill's Story Template bullet with its rule. The agent row stays ¹-marked LIVE.

> **Re-measure log (no raise — touches-name-shared-files-at-intake, 2026-11-05):** live weight at origin/main → this PR's head, every `budget` unchanged, per `bash scripts/check-token-budget.sh`: agent `product-owner` 16719 → 17195 (**161 headroom, 0.9%** — the next PR that grows it will breach); command `product-owner` 10488 → 11004 (533 headroom); skill `user-story-writing` 5279 → 5535 (174 headroom). The growth is the Product Owner's shared-file sweep bullet (mirrored in the command), the contract-change flag at the Pre-persist gate (Assumption Check and Output Format lines, the 3a trigger, option bullet and `<n>` count) and the skill's sweep bullet with its `.agent/companions.json` pointer. No budget breached; none raised. The agent row stays ¹-marked LIVE; all three table cells and JSON `measured` fields carry these end-of-PR figures.

> **Raise log (lane-scope-regate Part A, 2026-11-04):** command `launch-pad` 5515 → 6203 — the `LP-SCOPE` mirror (the Can't-ask rule's `scope_widening_non_interactive` branch, the no-improvised-header rule, Phase 2.5's "outside Touches is never a NO-GO" line and the Phase 6 step 1 ask) moved the live weight 5326 → 5639 (breach by 124); restored to measured + ~10% per the raise rule. **Re-measured, no raise:** agent `launch-pad` 45686 → 46388 (Phase 6 action 1a, its Save rule and Phase 5.5 pseudocode line, the Critical Rules additions and the Phase 2.5 line; 1169 headroom). **Part B, re-measured, no raise:** agent `launch-pad` 46388 → 46506 and command `launch-pad` 5639 → 5678 (the lane `- decision: pending-coordinator` branch of action 1a and its Phase 6 mirror; 1051 / 525 headroom). Both table cells and JSON `measured` fields carry these end-of-change figures.

> **Raise log (approach-decisions/02, design decisions, 2026-11-12):** `plan-reviewer` 11535 → 12462 (live 10528 at origin/main → 11382) — the new conditional Criterion 23 "Approach justification" (23a–23d, the `approach_unjustified` / `approach_reinvents` categories, two Decision Matrix rows and the 22 → 23 count moves); skill `supervisor-readiness` 12700 → 14984 (live 11545 → 13621) — the new read-on-demand `design-decisions.md` (the Launch Pad Phase 2.7 protocol, counted only in this skill row because it is not the preloaded `SKILL.md`) plus the template's `## Design decisions` block; both set to measured + ~10%. Command `launch-pad` 6203 → 6857 (live 5678 → 6234) — the Phase 2.7 mirror plus the T2 exclusions and the never-trigger rule in it and in the Phase 5.5 Criterion 23 clause (breach by 31); set to measured + ~10% per the raise rule. No raise, `measured` only: agent `launch-pad` 46506 → 47428 against the unchanged 47557 (129 headroom; Phase 2.7 stays a ≤ 25-line entry because its protocol lives in the split file), per `bash scripts/check-token-budget.sh`.

> **Raise log (automate-speed/17, size ceilings for skills and commands — no agent budget or measured value changed):** every skill dir and command doc gained a `.skills` / `.commands` entry at measured + ~10% (the two tables at the end of this section), and every `note` in `prompt-token-budgets.json` was cut to one line. Agent history now lives in these raise logs and `CHANGELOG.md` only. Figures that had lived only in a `note`, carried here before the cut: `code-reviewer`'s live weight just before its automate-followups/06 raise was 25016 (→ 25057 after it); `supervisor`'s 1307 headroom recorded at dismissed-findings-01 had shrunk to 108 from other merged PRs before automate-speed/02 breached it; `context-keeper`'s v15.16.0 tightening (3052 → 2837, frozen baseline 2774) is in footnote 1.

> **Raise log (automate-speed/02, Phase 4.5 rounds on new defects):** `supervisor` 27488 → 30378 (measured 26181 → 27616 at the raise, live 27725¹ after the review rounds) — the Single-Agent step 3a pin-mutation gate (`run-pin-mutations.sh` beside `verify-provides.sh`, one bounded re-spawn on `not_held`, never adjudication), its Sequential Path bullet and the deterministic co-gate sweep; breached by 128, restored to measured + ~10% (a real new contract, not drift).

> **Raise log (#432 plan half, plan-time rule conflicts):** `launch-pad` 45940 → 50965 (measured 41763 → 46331¹) — Phase 5 action 6a (iii) (carry `## Rule conflicts (open decisions)` verbatim), the new Phase 6 action 2b (`LP-RULE-OVR`, can't-ask `rule_conflict_non_interactive`), the Phase 5.5 17c routing and the preloaded `supervisor-readiness` optional-section entry moved the live weight 45436 → 46331 (breach by 391); restored to measured + ~10% per the raise rule. **Re-measured, no raise:** `plan-reviewer` live 11268 → 11690 (Criterion 17c + its Decision Matrix row; 705 headroom, `measured` column stays the frozen 6392 baseline); `product-owner` live 14594 → 15690 (the Pre-persist house-rule check step after story drafting, with its own gate, the must-rule question and the single combined can't-ask line; 111 headroom).

> **Raise log (#512, version-bump content gate):** `execute-manager` 38646 → 42568 — #511 (FINALIZE's optional `## Evidence` PR-body section) and #512 (the `release-refold.sh` step before every sequential push) each grew the preloaded `async-orchestration/SKILL.md` and each fit alone, but the merged tree measured 38698, breaching by 52; restored to measured + ~10% per the raise rule (LIVE re-measure row, footnote 1).

> **Raise log (#511, no PR-body acceptance criteria):** `plan-reviewer` 12395 → 13614 — NEW conditional Criterion 20 (20a, category `pr_body_evidence`, HIGH ⇒ FAIL), its Decision Matrix row, the Criterion 1 / 16 `docs/evidence/` exemptions and the 19 → 20 count updates moved the live weight 11690 → 12376, leaving 19 headroom; restored to live + ~10% per the raise rule (`measured` column stays the frozen 6392 baseline). **Re-measured, no raise (none breached; anti-treadmill rule):** `code-reviewer` 26413 → 26568 (step 5a's evidence-location bullet + the preloaded `quality-checklist` clause), `launch-pad` 46372 → 46764 (Phase 2 action 3, the FAIL-branch clause, the preloaded `supervisor-readiness` Evidence rule), `review-pr` 42125 → 42158; `product-owner` is untouched (its guidance lives in the on-demand `user-story-writing` skill).

> **Raise log (automate-followups/27, closed-enumerations + pin-mutations):** `plan-reviewer` 11300 → 12395 — NEW conditional Criterion 19 (19a/19b/19c, categories `closed_enumerations`/`pin_mutations`) plus the 18 → 19 count updates moved the live weight 10829 → 11268, leaving 32 headroom; restored to live + ~10% per the raise rule (`measured` column stays the frozen 6392 baseline). Every other agent is unchanged by this item.

> **Raise log (implementation-quality/02, iq01 + throughput merged item — budgets reconciled ONCE in its last subtask):** `worker` 9062 → 9949 — Part IQ01's worker self-review stage (the `self_review` result field, its template lines and the maxTurns turn-budget prose) moved the live weight 8436 → 9044, leaving 18 headroom; restored to measured + ~10% per the raise rule. **Re-measured on the merged tree, no raise (none breached; anti-treadmill rule):** `execute-manager` 37723 / 38646, `launch-pad` 44287 / 45940, `plan-reviewer` 10829 / 11300 (Part IQ01's Criterion 18), `review-pr` 40406 / 43235 (Parts T01/T03), `supervisor` 26894 / 27488 — every other agent is unchanged by this item.

> **Raise log (agnostic-phase1/04, non-interactive question gates):** `product-owner` 14405 → 15801 (measured 13095 → 14364¹) — Context Setup step 4's new can't-ask branch (`--non-interactive` or running as a subagent ⇒ persist nothing, emit `po_gate: needs_owner (<n> flags)`) plus the matching `--non-interactive` flag bullets and Critical Rules / Quality Checklist / Output Format clauses left 41 headroom; restored to live measured + ~10% per the raise rule. Preloaded skills untouched.
>
> **Re-measure log (no raise — automate-followups/24, provides-name-quote-parsing):** `plan-reviewer` live 10273 → 10371 (Criterion 12's 'Readable names' bullet + its BLOCKING severity clause; 929 headroom against the unchanged 11300 budget, `measured` column stays the frozen 6392 baseline); `launch-pad` live 41805 → 41859 (Phase 5.5 action 1b's `parse_warnings` pre-spawn fix + `supervisor-readiness`'s quote-escaping clause; 4081 headroom against the unchanged 45940 budget, `measured` cell stays the 41763 raise-event figure). No budget breached; none raised.
>
> **Raise log (worker-rule-self-check, automate-followups/06, v15.110.0):** `worker` 8510 → 9062 — Step 5's new item 4 (the `worker-rule-selfcheck.sh --root <tree>` fix-or-declare self-check, REPORT-ONLY) plus the `rule:` fifth prefix in Step 5.7 and the Output Format `deviations` comment moved the live weight 8073 → 8238 (272 headroom); `code-reviewer` 25131 → 27563 (measured 22846 → 25057¹) — step 5b's literal prefix list became a pointer to `docs/RESULT_SCHEMAS.md` §WORKER_RESULT plus one `rule:` clause (net shrink of `code-reviewer.md` itself), but the preloaded `quality-checklist` skill gained the same clause, leaving 79 headroom. Both were under ~10% of the live measure, the raise rule this item's brief applies to every edited agent; both restored to measured + ~10%. One QA agent since moved to Selvedge (review iteration 1) preloaded the same `quality-checklist` `rule:` clause and was restored to measured + ~10% the same way.
>
> **Raise log (plan-time-rule-routing, v15.109.0):** `launch-pad` 41923 → 45940 — Phase 3 action 0c (`read-rules.sh --with-ids`), Phase 5 action 6a (`## House Rules` + `rule:` bullets), the `--- APPLICABLE RULES ---` spawn block and the preloaded `supervisor-readiness` skill's `rule:` kind moved measured 41021 → 41763 (160 headroom); `plan-reviewer` 10046 → 11300 — NEW Criterion 17 (Rule Conformance) plus the 16 → 17 count updates moved the live weight 9598 → 10273 (breach by 227). Both restored to measured + ~10% per the raise rule.
>
> **Re-measure log (no raise — fix/verify-provides-subtask-id-anchor, v15.105.0):** `launch-pad` 40569 → 41021 (Phase 5.5 action 1b `verify-provides.sh --parse-only` gate-parse check, the `--- GATE PARSE ---` spawn block, the anchor authoring rule and the example block's anchor; 902 headroom) and `plan-reviewer` live 9330 → 9598 (Criterion 12's gate-parseable-anchor rule + severity clause; 448 headroom, `measured` column stays the frozen 6392 baseline). Both "before" figures are origin/main's own unrecorded drift from the last logged 40081 / 9293. No budget breached; none raised.
>
> **Re-measure log (no raise — dismissed-findings-01, harness-port/05):** `review-pr` measured 31467 → 33893 — the preloaded `review-heal/SKILL.md` gained the itemised `dismissed` field, the "Dismissed-findings marker comment" subsection, and the `--skip-marker` self-skip note in §U1; 721 proxy tokens of headroom against the unchanged 34614 budget (no breach) — not raised, per the anti-treadmill rule. `supervisor` measured 24989 → 26181 — this item touches `self-heal-advisory/SKILL.md` only, which `loomwright:supervisor-runner` does NOT preload (0 preloaded skills, unchanged); the live figure moved purely from OTHER already-merged PRs' growth in `agents/supervisor.md` itself (untouched by this item) landing on `main` since this row's prior re-measure; 1307 proxy tokens of headroom against the unchanged 27488 budget (no breach) — not raised.
>
> **Raise log (harness-port/01-worker-rules, ONE bundled `worker.md` edit per decision H1):** `worker` 7459 → 8510 — the three new Critical Rules bullets (no-self-promotion, shared-local-services-read-only), the new Inputs bullet (Subtask ordinal), the new Step 5.75 honest-limits section, and the new `not_verified` Output Format line + invariant bullet moved measured 6781 → 7736 (live `bash scripts/check-token-budget.sh` re-measure taken immediately before this raise), breaching 7459 by 277; restored to measured + ~10% per the initial-budget convention. `worker` stays an unmarked, frozen-baseline row (`measured` cell/field stays 4158) per its row convention. **Also re-measured, no raise:** the same PR's `subtask_ordinal` addition — both the preloaded `async-orchestration/SKILL.md` prose AND the corresponding `Subtask ordinal: {N}` field actually added to `agents/execute-manager.md` Step 3's own worker `Task()` prompt (Phase 4.5 review round 1 finding: the SKILL.md prose originally claimed Step 3 carried this field when the prompt string had not yet been edited to include it) — moved `execute-manager`'s live weight to 36310 against the unchanged 38646 budget (2336 headroom, no breach) — not re-raised, per the anti-treadmill rule.
>
> **Re-measure log (no raise — PR #233, 2026-09-17, orca-03 worker checkpoints):** the new "Session-log pointer" input bullet plus the advisory checkpoint guidance added to `agents/worker.md` moved its live weight to 5876 against the unchanged 5905 budget (29 headroom, no breach, per `bash scripts/check-token-budget.sh`). `worker` stays an unmarked, frozen-baseline row (`measured` cell/field stays 4158) per its row convention; the live figure is recorded in this log only, not in the table.
>
> **Raise log (v15.80.0, completion authority):** `execute-manager` 34860 → 38646 — the new terminal-lifecycle-event join in the v12 outputs_verified gate (`scripts/check-children-settled.sh --agent-id`, the `provides_present_agent_unsettled`/`unverifiable` branches, and the `ended_without_result` surfacing) moved measured 33300 → 35132, breaching by 272; restored to measured + ~10% per the initial-budget convention. `supervisor` 24900 → 27488 — the Single-Agent Path step 3b + Sequential Path terminal-lifecycle-event join, the FINALIZE Point-5 children-settled gate, and the `--skip-children-check` flag rows moved measured 23300 → 24989, breaching by 89; restored to measured + ~10% per the same convention.
>
> **Raise log:** `execute-manager` 31400 → 34860 — v15.67.0 (salvage before removal) adds one `bash scripts/worktree-salvage.sh …` line above each `git worktree remove` in the preloaded `async-orchestration/SKILL.md`'s three cleanup/FINALIZE blocks plus the one-sentence salvage-before-remove rule under FINALIZE step 4 (~308 proxy tokens). The live measure before the change was ~31383 against 31400 — **17 proxy tokens of headroom**, unrelated growth since the 29197 end-of-v15.20.0 re-measure — so the required prose breached by 291. Restored to the live re-measure 31691 + ~10% per the initial-budget convention. Re-measured at the end of the same PR (review iteration 1 reworded the preloaded `async-orchestration/SKILL.md` provenance note): 31691 → 31701, so the `measured` cell/field now carries 31701 (this is a LIVE re-measure row, footnote 1); budget stays 34860 — not re-raised to chase in-PR drift, per the anti-treadmill rule above.

> **Re-measure log (no raise — v15.71.0, verify-provides.sh consumer gate, 2026-09-13):** the three ¹-marked rows this PR grew are set to the live figure the gate prints: `execute-manager` 31701 → 33300 (the §"v12 outputs_verified gate" disk re-check + Step 2b pointer; 1560 headroom), `orchestrator` 8688 → 8924 (mirror phrasing; the field already lagged origin/main's 8893 before this PR; 634 headroom), `supervisor` 22606 → 23300 (Single-Agent / Sequential gate re-runs; already lagged origin/main's 22819; 1600 headroom). No budget moved — none breached, and re-raising to chase in-PR drift is the treadmill the anti-treadmill rule forbids. `worker` stays the frozen 4158 by its row convention; its live 2026-09-13 figure (5569 / 5905) is recorded in this log only.
>
> **Raise log (bot-review round 3, same v15.20.0 PR):** `supervisor` 22651 → 24900 — rewriting §"Adjudication Handling" for the TWO adjudication raisers (the `requires_gap`-vs-`lane_collision` dispatch table, the lane-specific A–D option set, and both apply-the-option branches) moved measured 21029 → 22606, leaving only **45 proxy tokens of headroom**. A real new contract — without it the lane-collision gate was unemittable and would have been adjudicated with the wrong options and the wrong Option-C failure reason — so restored to measured + ~10% per the initial-budget convention rather than a compressed margin, since 45 tokens would strand the next unrelated PR. **Also reconciled in this round:** `execute-manager`'s `measured` field/cell had been left at the v15.16.0 value **26357** while its own note prose asserted **28550** and the live gate computed **29197** — three different numbers for one row. This is a LIVE re-measure row (footnote 1), not a frozen-baseline row, so the cell now carries the end-of-PR live figure 29197; its 31400 budget is NOT re-raised to chase in-PR drift (2203 headroom), per the same anti-treadmill rule applied to `supervisor` in v15.19.0. Note the MEASURED-mirror check added earlier in this PR could not catch this: it compares the JSON field against the table cell, and both were consistently stale.
>
> **Raise log:** `execute-manager` 28550 → 31400 — v15.20.0 (D6) grows both `execute-manager.md` and its preloaded `async-orchestration/SKILL.md` (new §"Context digest pointer" + the `lanes:` paste). The prior value left **0 proxy tokens of headroom** — measured exactly at budget — so any further byte in the agent or any of its 3 preloaded skills would have breached CI. Raised in the same PR that grew them, per CLAUDE.md's rule. (Note: this row was NOT breaching before the raise — the gate takes `floor(bytes/4)` PER FILE then sums (28550); summing bytes first and dividing gives 28551 and falsely reads as a 1-token breach.)
>
> **Raise log:** `rubric-grader` 2086 → 2330 — the shared-agent-prefix block (`loomwright/docs/shared-agent-prefix.md`) added to every agent `.md`; measured 2118 + ~10% headroom per the raise rule. `worker` 4574 → 5045 — same shared block plus the pointer-contract consumer text (bounded-summary + pinned-brief Inputs/Step-1 additions); measured 4586 + ~10% headroom per the raise rule (v15.13.0). `execute-manager` 25941 -> 28550 — the Single-Agent Path pre-merge-gate carve-out grew the preloaded `async-orchestration/SKILL.md`, cutting headroom to 22 proxy tokens; restored to a current re-measure of 25919 + ~10% so this change does not strand the next unrelated PR (v15.15.0). `plan-reviewer` 7032 -> 7750 — the inverted Criterion 4 and its split-reason predicate cross-check; current re-measure 6990 + ~10% (v15.15.0). **Note for both v15.15.0 rows:** the figures above are live re-measures taken at raise time; the `measured` COLUMN in the table and the `measured` field in the JSON remain the frozen v15.10.0 authoring baselines (23582 / 6392) per the frozen-metadata convention, so `budget - measured` is NOT the real headroom **for those two rows** — `execute-manager`'s measured cell/field was subsequently updated to a live value by the v15.16.0 re-measure above; `plan-reviewer`'s (6392) remains frozen. **Four more raises for Fix 7 / item 4 (v15.18.0):** `context-keeper` 3483 → 3818 — marking `record_review` retained-but-uncalled (operations-table row, `record_review` Details paragraph, Unknown-operation error string, all annotated to say the Phase 3 per-subtask reviewer this served was retired); measured 3166 → 3471, leaving only 12 proxy tokens of headroom against the 3483 budget; restored to measured + ~10% per the raise rule (footnote 1 above). `orchestrator` 8665 → 9558 — `agents/orchestrator.md` §"Review Gate Policy" rewritten so no threshold spawns a paired per-subtask LLM review subtask (deterministic `outputs_verified` gate + integrated Phase 4.5 review on both sides) plus a Review Counter-Pressure Rule citation; measured 7877 → 8688 (+811), breaching by 23; restored the same ~10% margin this row has held since authoring (never previously raised). `review-pr` 24230 → 27955 — the new "Earned Fallback Review" subsection (`no_review_lens_posted` trigger, fail-CLOSED-to-running-the-review contract, and the reachability argument for the drain's first-ever `Task(loomwright:code-reviewer)` spawn); measured 22027 → 25413 (+3386, a real new contract, not bloat), breaching by 1183; restored the same ~10% authoring margin. `supervisor` 51700 → 52568 — syncing the Phase 4.5 step 5.5 dispatch prose, the `auto_until_mergeable` default-ON description, and Phase-3 prose to heal-only + the earned fallback; measured 50959 → 51814 (+855), breaching by 114; restored the same ~1.454% margin this row has held since the v15.16.0 restore (741/50959) rather than resetting to a fresh measured+10% (~56995). **Three more raises for D6 (v15.20.0, worker shared-context digest + explicit file lanes):** `launch-pad` 34478 → 38673 — Phase 5 PACKAGE gained the unconditional "Context digest emission" step (Subtask 1); current re-measure 35157 + ~10%. `plan-reviewer` 7750 → 9180 — NEW Criterion 16 (Lane Declaration Validation) plus its criteria-count updates across the file (Subtask 4); current re-measure 8345 + ~10%. `worker` 5045 → 5905 — `out_of_lane` reporting + lane-collision semantics text (Subtask 2); current re-measure 5368 + ~10%. All three restore the initial-budget (measured + ~10%) convention rather than a compressed margin; per the frozen-metadata convention, the `measured` column/field for these three rows stays their v15.10.0 authoring baselines — the live re-measure figures above are recorded here, not in the `measured` field itself.
>
> **Raise log (write-time-validation, v15.33.0) — the six `memory: project` prompts re-measured together.** The shared `### Agent memory write permission` block landed in ALL SIX `memory: project` prompts, but only `red-team-reviewer` was re-measured at the time (6065 → 6666 budget, measured 5513 → 6060); the other five kept pre-block figures, so five rows advertised a "Measured" number that no longer described the file. Re-measured the same way (the gate's own `bytes / 4` proxy over the agent `.md` plus every frontmatter-preloaded `SKILL.md`), each restored to measured + ~10% per the initial-budget convention: `code-reviewer` 24330 → 25131 (measured 22118 → 22846), `launch-pad` 38673 → 40254 (31343 → 36594), `product-owner` 13807 → 14405 (12551 → 13095), and the two QA agents since moved to Selvedge. **None of the five was breaching before this raise** — the raise restores the ~10% margin against the current file rather than clearing a failure. All five (and `red-team-reviewer`) are consequently now ¹-marked LIVE re-measure rows rather than frozen v15.10.0 baselines; `launch-pad`'s live figure moved out of its `note` and into the `measured` field, retiring the split that had it recorded in two places. `launch-pad`'s jump is the largest because its 7 preloaded skills also grew since v15.10.0, so its delta is not the memory-permission block alone.
>
> **Raise log (drain-bounding-earned-checks, v15.22.0):** `review-pr` 27955 → 31453 — the preloaded `review-heal` skill's §U4 loop body grew the mechanized shared drain bound (`scripts/drain-rounds.sh` ledger calls replacing the prose-only `rounds`/`while rounds < max_rounds` counter, AC1/AC2) plus the termination-only severity floor (`--severity-floor`, the `sub_floor_converged` terminal state, the SHA-bound confirming required-check pass and its full pseudocode, AC9/AC11/AC12/AC13) — a real new contract, not bloat; measured 25413 → 28593 mid-PR, then 28875 on the end-of-PR live re-measure after syncing `agents/review-pr.md`'s outcome-model restatements (+3462 total), breaching by 638 at the mid-PR figure; the table cell above carries the end-of-PR value. Restored the same ~10% authoring margin per the raise rule.
>
> **Raise log (red-team-hardening/02, v15.87.0):** `review-pr` 31453 → 34614 — the preloaded `review-heal` skill gained a one-line update describing the new user-scoped consent/egress resolver (consistency edit alongside the item's docs sweep), breaching by 14 proxy tokens. Restored the same ~10% margin per the raise rule; measured set to the live end-of-PR figure (31467, 3147 headroom).
>
> **Raise log (pr-claim-02, the drains take, renew and release the PR claim):** `review-pr` 30226 → 33564 and `review-heal` 27451 (from 24186) — the preloaded `review-heal` skill gained the PR claim (Step 1's claim calls, the default loop's renew-if-due and release lines, the §U4 claim paragraph, the pre-push assert sentence in both fix-worker prompts, one Pinned Canonical Names row); `/review-pr` command 2574 → 2947 for the `--claim-holder` / `--claim-outer` rows. Each restored to live measured + ~10% per the raise rule (measured 30512 / 24955 / 2679).
>
> **Raise log (ci-trust-probe-01, harness-port/07):** `review-pr` 34614 → 39187 — the preloaded `review-heal` skill gained the CI trust probe wiring (`checks_untrusted[]`/`ci_untrusted` §U4 state vars and probe-and-classify block, the new `ci_untrusted` READY-blocker/ESCALATED branches, the READY-redefinition sentence, the Terminal-states bullet, and two new Pinned Canonical Names rows) plus `agents/review-pr.md`'s matching outcome-model bullet — a real new contract (a new fail-safe live-infra probe script + its drain wiring), not bloat; measured 33893 → 35624 mid-PR, breaching by 1010. Restored the same ~10% margin per the raise rule (ceil(35624×1.10)=39187). **Re-measured again (no further raise) after PR #266 review round 1 fixes** (replacing the free-text job/step-name pattern match with the structured `startup_failure` conclusion signal, plus the `detailsUrl`→`run_id` derivation line): measured moved 35624 → 35873 (+249), still 3314 proxy tokens of headroom against the unchanged 39187 budget — the table cell above reflects this live end-of-PR figure.
>
> **Raise log (no-self-matching-wait, 2026-10-08):** `review-pr` 39187 → 43235 — the preloaded `review-heal` skill's two fix-worker `Task` prompts (default loop and until-mergeable drain) each gained one WAITING sentence: redirect long test output to a file, block on a backgrounded run with the project's own wait command or a bounded loop on its end marker, and never wait with a `pgrep -f`/`pkill -f` whose pattern is in the waiter's own command line (the whole line is one `<shell> -c` process, so it matches itself and never exits; two fix-worker waiters ran 80 and 18 minutes on 2026-10-08). A real new contract, pinned by `loomwright/scripts/test-no-self-matching-wait.sh`. Measured 39100 → 39304, breaching by 117; restored ~10% per the raise rule (ceil(39304 × 1.10) = 43235).

> **Raise log (red-team-hardening/05, v15.90.0, cmd-valve-by-provenance):** `launch-pad` 40254 → 41923 — Phase 6 action 2a (the `executable_acceptance` NEEDS_HUMAN handling: interactive `approve-and-stamp`/`strip-cmd-bullets`/`discard` quoting flagged bullets verbatim, non-interactive auto-strip, the new `--non-interactive`/`--non-interactive-fallback` Parameters-table row, and the additive `cmd_bullets_stripped_non_interactive` LAUNCH_PAD_RESULT field) moved measured 36594 → 38111 (2143 headroom before this raise, not yet breaching); restored to measured + ~10% per the initial-budget convention. `plan-reviewer` 9180 → 10046 — Criterion 14 rewritten to check the brief's `## Configuration` stamp presence/well-formedness and force NEEDS_HUMAN on an unstamped/stale bullet (the "M3 graduation" forward note retired, since this is now shipped behavior); current re-measure 9132 (48 proxy tokens of headroom before this raise) + ~10% per the initial-budget convention — the `measured` cell/field stays the frozen v15.10.0 baseline (6392) per this row's established convention.

> **Raise log (worker-deviations item, six-phase-loop-gaps/01):** `worker` 5905 → 7314 — the new Step 5.7 "Optional — record deviations from plan" section (four `plan:`/`edge:`/`open:`/`test:` kinds with one example each, the ≤12/≤200 bound, the transient-vs-durable split against `memory_candidates`, and the byte-for-byte `.worker-summary.md` echo rule), the new `deviations` output-block line placed directly after `memory_candidates`, and the new invariant-block sentence moved measured 5876 → 6649, breaching the 5905 budget by 744; restored to measured + ~10% (6649 × 1.10 = 7313.9, rounded up to 7314) per the initial-budget convention — a real new contract (a new WORKER_RESULT field with its own prompt-contract prose), not drift. `worker` stays an unmarked, frozen-baseline row (`measured` cell/field stays 4158) per its row convention; the live figure is recorded in this log only, not in the table.

> **Raise log (test-integrity-guard item, six-phase-loop-gaps/02):** `worker` 7314 → 7459 — Step 5's new "Run tests" sub-bullet (the diagnose-before-fix rule of explanation: a failing test's assertion edit needs a `test: <name> — <code wrong | assertion wrong | env>: <why>` deviations entry, mirroring the FIX_RESULT conditional-mandatory wording item 01 already landed) moved measured 6649 → 6781, leaving 533 proxy tokens of headroom against the 7314 budget (no breach); raised anyway per this item's own explicit instruction to restore the full margin rather than merely stay under budget. Restored to measured + ~10% (6781 × 1.10 = 7459.1, rounded up to 7459) per the initial-budget convention. `worker` stays an unmarked, frozen-baseline row (`measured` cell/field stays 4158) per its row convention; the live figure is recorded in this log only, not in the table.
>
> **Re-measure log (no raise — harness-port/03, cited-line-premise-check, 2026-09-24):** `launch-pad` — the new Phase 3 action 10 (cited-line premise check: reference extraction, resolution, judgment, and the honest `find -mmin`-only age column) plus Phase 5 action 4b's STALE-row risk carry-over moved measured 38111 → 39676, leaving 2247 proxy tokens of headroom against the unchanged 41923 budget (no breach) — not raised, per the anti-treadmill rule. Re-measured again after fixing a `.git/FETCH_HEAD`-portability bug found by direct verification (a git worktree's `.git` is a pointer FILE, not a directory, so a literal `.git/FETCH_HEAD` path errors instead of reporting absent — fixed to resolve via `git rev-parse --git-common-dir`): measured 39676 → 39784, 2139 headroom (no breach). Re-measured a third time (drain round 1, `claude-review` finding) after fixing a real path-resolution bug — the suffix-match fallback was gated on "no `/` in path" instead of "direct `git show` failed," which defeated resolution on this repo's own dominant citation convention of omitting the `loomwright/` prefix — plus tightening the honest-age existence-check ordering: measured 39784 → 40026, 1897 headroom (no breach). Re-measured a fourth time (drain round 2, `claude-review` finding) after clarifying STALE-row multiplicity — one Phase 3 table row + one Phase 5 Risk Assessment row PER STALE ref, never combined — in both the action 10 emission rule and Phase 5 action 4b: measured 40026 → 40081, 1842 headroom (no breach), taken deliberately after the last prose edit per the `supervisor` v15.19.0 end-of-PR re-measure precedent. This is a LIVE re-measure row (footnote 1); the table cell above and the JSON `measured` field both carry the final figure. `plan-reviewer` — Criterion 1's new one-sentence cited-line-premise sub-check moved measured 9132 → 9214, leaving 832 proxy tokens of headroom against the unchanged 10046 budget (no breach) — not raised. Re-measured again (drain round 2, `claude-review` finding) after renaming the sub-check's issue category from `file_path` to the new canonical `cited_line_premise` (a STALE ref names an EXISTING file whose content moved, distinct from `file_path`'s missing-file meaning) and clarifying one-finding-per-STALE-ref multiplicity: measured 9214 → 9293, 753 headroom (no breach) — not raised. `plan-reviewer` stays an unmarked, frozen-baseline row (`measured` cell/field stays 6392) per its row convention; the live figure is recorded in this log only, not in the table.

> **Re-measure log (no raise — harness-port/06, shared-local-services, 2026-09-24):** `execute-manager` — the preloaded `async-orchestration/SKILL.md` gained the `Shared local services: {line}` field and this agent's own Step 3 `Task()` prompt gained the matching paste plus field description, moving measured 35132 → 37027, leaving 1619 proxy tokens of headroom against the unchanged 38646 budget (no breach) — not raised, per the anti-treadmill rule. This is a LIVE re-measure row (footnote 1); the table cell above and the JSON `measured` field both carry the final figure. (Drain-review finding: the PR's CHANGELOG initially claimed this re-measure while the actual JSON/table mirror had not landed — fixed by this update.)

Self-test: `bash scripts/test-check-token-budget.sh` (offline; agent pass / breach / missing-preloaded-skill / no-budget / non-integer / frontmatter-bounded-parsing / empty-agents-dir / inline-flow-style-skills / orphaned-budget; skill-dir breach (incl. a nested `*.md` only a recursive walk sees) / missing `.skills` or `.commands` entry / skill and command orphans / non-integer skill and command budgets / missing or empty skills dir / empty commands dir / a leading-zero (`"08"`) agent, skill or command budget and divisor (octal `$((...))` abort, never a false green) / a symlinked skill dir, a symlink inside a skill dir and a dangling symlinked command doc and one symlinked to a directory (fail CLOSED, each named as such; a live symlinked command doc is measured) / a `.md` in a commands subdirectory (fail CLOSED) / an empty skills dir and an empty commands dir both reported in one run / an empty or newline-bearing budget key (ERROR) / a command's parts counted into its row (router fits, router + part breaches), an orphaned parts dir and a symlink under a parts dir (fail CLOSED), no parts dir = the router alone; mirror drift / measured drift / missing row / ghost row for each of the three tables, a valid three-table mirror passing together, and live-repo cases). Wired into CI alongside the other repo-root validators. An agent row counts **frontmatter-preloaded skills only** — on-demand skills and command docs are not spawn-time weight, so they are gated by their own `.skills` / `.commands` ceilings instead. The gate also fails CLOSED on an unsupported inline/flow-style `skills:` list (would silently under-count) and on an orphaned budget entry in any table (a key with no matching agent `.md`, skill dir or command doc).

**`measured` and the "Preloaded skills" column are snapshot metadata, never enforced values** (¹ only marks a row whose `measured` was re-measured live) — the gate compares live weight only against `budget`; the `measured` column here and in the JSON is the live measure at the last re-baseline, which the gate never re-derives, and the preloaded-skill counts in this table are decorative (the gate computes the live count per run but does not assert it against them). The proxy also sizes the whole `.md`/`SKILL.md` **including frontmatter** — a deliberate, safe over-count for a fail-closed ratchet, not the literal injected system prompt. **automate-speed/18 re-baselined every row of all three tables to its live measure** (`budget` = measured + ~10%), retiring the frozen v15.10.0 cells; a later raise still changes only the `budget` column, and the `measured` column is not chased or re-bumped each release (same spirit as CLAUDE.md's frozen-example-value convention) — it moves again only at a deliberate re-baseline like that one. **`supervisor`'s "Preloaded skills" cell is a second, independently-sanctioned carve-out (4f, v15.19.0): 7 → 0.** Unlike the routine drift this column is normally frozen against, this is a genuine change of the column's *subject matter* — `agents/supervisor.md`'s frontmatter `skills:` list itself was edited (all 7 entries removed; see §"Preloaded Skill Routing (4f)" in that file) — not incidental staleness, so the cell is updated rather than left frozen. **`code-reviewer` (5 → 1) and `execute-manager` (3 → 2) are the same kind of carve-out (automate-speed/26):** their frontmatter `skills:` lists were edited, moving preloads to on-demand Reads. **When you raise a budget in `prompt-token-budgets.json`, update its mirror row in the same edit** — this is machine-enforced: `check-token-budget.sh` asserts every budget cell in the agent table equals its `.agents[<stem>].budget` in the JSON, and every cell in the two tables below equals its `.skills[<dir>]` / `.commands[<stem>]` entry (drifted, missing, or ghost rows fail CI closed). Each table is parsed only within its own block — the agent table ends at the first `###` heading — so a skill or command row is never read as an agent row.

### Skill size ceilings

Mirror of `.skills` in `prompt-token-budgets.json` (gate-checked the same way as the agent table: budget cell, measured cell, missing row, ghost row). Weight = every `*.md` under the dir, recursive. Initial ceilings (automate-speed/17) = measured + ~10%; re-baselined to live measured + ~10% at automate-speed/18.

| Skill dir (`loomwright/skills/<dir>/`) | Budget (proxy tokens) | Measured (proxy tokens) |
|---|---|---|
| `agent-output` | 1495 | 1359 |
| `agent-teams` | 3231 | 2937 |
| `async-orchestration` | 8901 | 8091 |
| `automate-loop` | 59037 | 53670 |
| `autonomous-loop` | 20355 | 18504 |
| `beads-workflow` | 1658 | 1507 |
| `brain-context` | 1809 | 1644 |
| `brainstorming` | 3187 | 2897 |
| `ci-cd` | 1768 | 1607 |
| `claude-md-validation` | 1966 | 1787 |
| `commit` | 1247 | 1133 |
| `context-setup` | 1249 | 1135 |
| `context-summarization` | 1972 | 1792 |
| `context7-lookup` | 1683 | 1530 |
| `domain-knowledge` | 2813 | 2557 |
| `error-handling` | 2315 | 2104 |
| `frontend-ui` | 6295 | 5722 |
| `memory-tool` | 3589 | 3262 |
| `monitoring-observability` | 2092 | 1901 |
| `mvp-scoping` | 1850 | 1681 |
| `pattern-detector` | 853 | 775 |
| `pr-postmortem` | 7836 | 7124 |
| `preflight-sync` | 5790 | 5263 |
| `product-discovery` | 2059 | 1871 |
| `quality-checklist` | 4262 | 3874 |
| `review-heal` | 27451 | 24955 |
| `rules` | 18926 | 17205 |
| `self-heal-advisory` | 42578 | 38707 |
| `setup` | 10782 | 9801 |
| `state-management` | 9105 | 8277 |
| `supervisor-config` | 5768 | 5243 |
| `supervisor-readiness` | 14984 | 13621 |
| `telemetry` | 3216 | 2923 |
| `unit-testing` | 1691 | 1537 |
| `user-story-writing` | 6381 | 5801 |
| `workflow-management` | 4915 | 4468 |

### Command size ceilings

Mirror of `.commands` in `prompt-token-budgets.json` (gate-checked the same way). Weight = `loomwright/commands/<stem>.md` + every `*.md` under `loomwright/docs/command-parts/<stem>/`. Initial ceilings (automate-speed/17) = measured + ~10%; re-baselined to live measured + ~10% at automate-speed/18.

| Command doc (`loomwright/commands/<stem>.md`) | Budget (proxy tokens) | Measured (proxy tokens) |
|---|---|---|
| `agent-help` | 26402 | 24001 |
| `automate` | 6054 | 5504 |
| `autonomous` | 4361 | 3964 |
| `backlog` | 2704 | 2458 |
| `capability-check` | 6680 | 6072 |
| `code-reviewer` | 2837 | 2579 |
| `dreaming` | 39945 | 36313 |
| `handoff` | 1721 | 1564 |
| `insights` | 5675 | 5159 |
| `janitor` | 1470 | 1456 |
| `launch-pad` | 6857 | 6439 |
| `obsidian` | 1518 | 1380 |
| `orchestrator` | 3859 | 3751 |
| `pr-postmortem` | 2215 | 2013 |
| `product-owner` | 12779 | 11912 |
| `propose` | 6018 | 5471 |
| `red-team-reviewer` | 2046 | 1860 |
| `review-pr` | 2947 | 2679 |
| `rules` | 9081 | 8255 |
| `setup` | 31199 | 28362 |
| `supervisor` | 11348 | 10316 |
| `telemetry` | 5328 | 4843 |

---

## Subagent nesting

**Platform fact** ([sub-agents docs](https://code.claude.com/docs/en/sub-agents), re-read 2026-10-12): a subagent can spawn subagents of its own, up to three layers below the main conversation by default. `CLAUDE_CODE_MAX_SUBAGENT_SPAWN_DEPTH` changes the limit (`1` turns nesting off), and at the limit the host withholds the Agent (`Task`) tool, so the subagent there does its work itself. Version history on the same page: v2.1.172–v2.1.216 nested up to five layers with no setting, v2.1.217–v2.1.218 defaulted the limit to one, and v2.1.219 raised it to three. Older prose in this repo said subagents cannot spawn subagents. That was true of the releases it was written against; the page lists no nesting before v2.1.172. The same page says the host removes the ask tool from every subagent, even when its `tools` field lists it.

**Where the repo relies on nesting** (all within the default limit): inline `/supervisor` → `execute-manager` → `worker` on the Parallel Path, two layers, also under `/autonomous`, which runs Supervisor inline, and under `/automate`, whose Supervisor phase runs it inline in its own phase session (or in the coordinator under `--inline-phases`); the `/autonomous` EVALUATE review-heal Task step → `code-reviewer` / fix worker, two layers.

**What the inline-only rules rest on now.** Running a workflow as a subagent instead of on the main thread costs two things. It loses the ask tool, so every question gate takes its can't-ask branch (§"Question-gate inventory" below). And each delegation layer uses one layer of depth, so under a lowered limit (or on v2.1.217–v2.1.218) the workflow loses the Agent tool and aborts with "Task/Agent tool unavailable". That is why `/supervisor`, `/launch-pad`, `/autonomous` and the `/automate` coordinator stay inline, never a subagent. **`/automate` does not run every phase in the coordinator's context** (automate-speed/09): by default each phase of a Queue item — Launch Pad (the brief), Supervisor (implement + Phase 4.5) and the owned `/review-pr --until-mergeable` drain — runs as its own fresh headless print-mode session, launched by `automate-lanes.sh phase-launch` in the run's checkout. The workflow stays inline *inside its phase session*: it is that session's main thread, so its Task descendants keep the nesting depth above and its question gates keep the ask tool, which the relay hook defers to the coordinator (context HR in §"Question-gate inventory"). The coordinator reads its inputs and results from disk (the run file and the phase's result sidecar), never the phase's workflow bodies. `--inline-phases` keeps every phase inline in the coordinator, as before. Two rules have no reason other than the old premise: `review-pr-runner` is never `Task`-spawned (AC9), and `/pr-postmortem` is a detached process rather than a nested `Task`. `/review-pr` has no question gate, so its inline rule has no other reason either. All three are retained pending owner review; see agnostic-phase1/06, a proposed requirement (`.supervisor/requirements/proposed/`, gitignored, so a clone may not have it) filed to re-justify or retire them.

## Question-gate inventory

Every question gate in `agents/`, `commands/` and `skills/` and what it does when nobody can answer it. Two things stop an answer. The run is non-interactive (an explicit flag, or a headless print-mode session). Or the gate's prose executes inside a subagent: the host removes the ask tool from every subagent's tool set, even when its `tools:` list names it. Each changed gate decides it cannot ask from the explicit flag and from spawn-contract knowledge ("I am a subagent / the ask tool is absent"), never from a stdin-TTY probe alone, because that probe false-positives inside the host's Bash tool. An existing TTY / `$CI` probe stays as an additional signal. The authoritative hit list is `grep -rn` for the ask tool's name over those three directories. Every hit is either a row below or listed under the gate it describes. Interactive options are unchanged everywhere. Each gate's stable code, its exact labels, its tier — whether a stamped or owner-set policy may answer it inside a `--parallel` lane, or the `auto` tier answers it without asking — live in `docs/LANE_GATES.md` (authority: `scripts/lane-policy.sh catalog`), not here.

**Contexts** come from real spawn sites, not agent names: **MI** = main thread, interactive · **MN** = main thread, `--non-interactive` / `--non-interactive-fallback` · **SA** = subagent · **HP** = headless print-mode (`-p`) session · **HR** = headless phase session with relay: an `/automate` phase session (`phase-launch`, automate-speed/09) is print-mode, but its relay hook records an ask-tool call under the phase dir and defers the session; the coordinator re-asks it verbatim (ONE ask, the recorded header, text and labels) and `phase-answer` resumes the same session with the owner's answer. The coordinator never answers a phase question itself. A gate in HR asks like MI. When nobody can answer, it takes its named can't-ask status unchanged: a non-interactive run launches the phase with `--non-interactive` (MN inside the session), and a coordinator whose ask tool is unavailable reports the gate's named status instead of answering (the driver's `then`), so the deferred phase is never answered on the owner's behalf. With no relay at all, PICK parks `phase_relay_unavailable` before any phase starts. The drain phase (`/review-pr`) has no question gate of its own. `/autonomous` never runs in HR, because fresh phases replace it with the driver's own Launch Pad and Supervisor spawns. Launch Pad, Supervisor and Product Owner have no plugin Task spawn site; they run inline, or as their own session via the `--agent` runner, so they reach SA only by host auto-delegation. That is why their can't-ask rule also covers SA. `/autonomous` and the `/automate` coordinator are inline-only and never SA. Execute Manager is always SA.

**Three tiers, and the `auto` tier.** The catalog's `policy` column has three tiers: `allowed` (a stamped project or owner-set wave policy may answer it inside a lane), `auto` (answered without asking by `scripts/gate-auto.sh decide` with the row's one `!` label, unless an escalation trigger fires) and `human-only` (answered by nothing). Which gates are `auto` is the catalog's column, never a list here (`docs/LANE_GATES.md` §"The `auto` tier"). **`LP-SAVE-NOTE` left `human-only` by owner decision**, on the evidence that its recommended save was taken every time it was asked. It moved to `auto` only, so `lane-policy.sh`'s `_LP_POLICY_EXEMPT` still keeps every policy from answering it. The triggers are all deterministic reads, never a model's confidence: `off`, `not_auto`, `label`, `destructive`, `severity` (an issue MEDIUM or higher) and `high_risk` (`classify-risk.sh` true **or null**). The helper is consulted only where the gate could ask: MI, and HR inside the phase session itself, before its ask reaches the relay (so the coordinator still never answers a phase question). `AUT-RESUME` is decided by the driver (its ask's `auto_answer`) and applied only by a coordinator that could ask. **Every can't-ask branch below is unchanged:** MN, SA and HP never consult the helper, and a coordinator without the ask tool still answers `{"cant_ask": true}`. Each decision leaves one `## Progress` record, `auto-answered <code>: <label> — <reason>` or `auto-escalated <code>: <trigger>` (none for `off`), and `gate-auto.sh list <runfile>` prints the run's auto-answers at every park and at its end. Off switch: `--no-auto-gates` (`/automate`, `/launch-pad`) or `.supervisor/config.json` `{"auto_gates": false}`, persisted as `## Run Config` `- auto_gates: off`.

| Gate | File / section | Contexts | Current can't-ask behaviour | New can't-ask behaviour |
|---|---|---|---|---|
| Product Owner pre-persist soft gate | `agents/product-owner.md` + `commands/product-owner.md` §"Soft gate with user confirmation", §"3a. Pre-persist house-rule check", Critical Rules, checklists; `skills/automate-loop/SKILL.md` §2 "Prompt source" | MI; MN (passed by `/automate --non-interactive-fallback`); HP (`/automate` under `/loop`); SA by auto-delegation only | undefined (the "never persist without confirmation" rule, no branch) | `po_gate: needs_owner (<n> flags)`; nothing persisted, and `/automate` intake stops. Step 4's can't-ask branch records its flags and continues; the Pre-persist house-rule check (Responsibilities 3a, after story drafting) asks per conflict (advisory: the same three options, Proceed = a recorded owner override; `must`: `PO-RULE-MUST`, no override option; an unproven-defect flag: `PO-DEFECT`, Reproduce first / Write it as a probe / Proceed anyway) and its can't-ask branch emits the run's one combined `po_gate` line |
| Launch Pad Phase 2 clarification (incl. step 0's unusable requirement file) | `agents/launch-pad.md` + `commands/launch-pad.md` Critical Rules ("Can't-ask rule"); agent Phase 2 DISCOVER | MI; MN (flag, forwarded by `/autonomous` PLAN step 1 under `--non-interactive-fallback`); HP (runner in print mode, or inline under headless `/automate --inline-phases`); HR (the `/automate` Launch Pad phase); SA by auto-delegation only | undefined | `status: aborted`, `status_reason: "clarification_needed_non_interactive"` |
| Launch Pad Phase 2.5 NO-GO | agent §Phase 2.5 "Flow control"; command FEASIBILITY "Flow"; `skills/autonomous-loop/SKILL.md` PLAN step 3 | as above | undefined (still asked regardless of the flag) | `status: aborted`, `status_reason: "no_go_non_interactive"`, with no option auto-picked |
| Launch Pad Phase 2.7 approach pick (`LP-APPROACH`, human-only) | agent Critical Rules ("Can't-ask rule"), §Phase 2.7 step 3; command Critical Rules, Phase 2.7; `skills/supervisor-readiness/design-decisions.md` §"The `LP-APPROACH` ask"; Plan Reviewer Criterion 23 (23d) | as above | new gate | the default pick recorded `status: unconfirmed`, never asked, never aborted; a T1 entry left `unconfirmed` makes Plan Review NEEDS_HUMAN |
| Launch Pad generic NEEDS_HUMAN | agent Phase 5.5 pseudocode, Phase 6 action 2, Save rules | as above | `needs_human_non_interactive` | unchanged |
| Launch Pad Executable Acceptance NEEDS_HUMAN | agent Phase 6 action 2a | as above | auto-strip + re-review (`cmd_bullets_stripped_non_interactive`) | unchanged |
| Launch Pad house-rule override NEEDS_HUMAN | agent Phase 5.5 pseudocode, Phase 6 action 2b, Save rules; command Phase 5.5 NEEDS_HUMAN line; Plan Reviewer Criterion 17c | as above | new gate (#432 plan half) | no override written and nothing revised or saved; `status: aborted`, summary leading `rule_conflict_non_interactive: <ids>` |
| Launch Pad scope widening (`LP-SCOPE`, human-only) | agent Critical Rules ("Can't-ask rule"), §Phase 2.5 "Files outside Touches are never a NO-GO", Phase 6 action 1a, Save rules; command Critical Rules, Phase 6 step 1 | as above | new gate (lane-scope-regate Part A) | outside a `--parallel N > 1` lane (which never asks: it records `pending-coordinator` and saves): not asked; nothing saved, even with the explicit flag; `status: aborted`, summary leading `scope_widening_non_interactive: <n> path(s) outside Touches` |
| `/automate --parallel` scope re-gate (`AUT-OVERLAP`, human-only; `LP-SCOPE` relayed for a widening alone) | `skills/automate-loop/lanes.md` per-wave loop step 8a; `scripts/automate-lanes.sh` `lane-scope-check` / `lane-scope-decide` | the coordinator session | new gate (lane-scope-regate Part B) | not asked; no decision recorded — the lane stays `scope_hold` (the lane run file's park survives the coordinator; `lane-status` / `--inbox` / the `/lanes` pane show it) and `guard-lane-wait-armed.sh` blocks the coordinator's turn end until a `lane-scope-decide` decision exists |
| Launch Pad Phase 6 save on PASS | agent Phase 6 action 3; `skills/autonomous-loop/SKILL.md` PLAN steps 3–4; `commands/autonomous.md` flow diagram | as above | undefined | with the explicit flag (the owner's unattended opt-in): saves the unmutated PASSed brief, noted `saved_on_pass_non_interactive`. Plan Review is the correctness gate and it passed (precedent: `no_rubric_in_non_interactive`). As a subagent with no flag: saves nothing, `status: aborted`, `status_reason: "save_requires_flag_non_interactive"`. Where it can ask (MI, HR), the `auto` tier above may save first with no question |
| Launch Pad Outcomes Rubric auto-authoring (multi-iteration `/autonomous`) | agent Phase 5 step 7; `skills/autonomous-loop/SKILL.md` PLAN steps 2 and 7; `skills/supervisor-readiness/SKILL.md` §"Auto-Authoring (multi-iteration)" | MI; MN (`--non-interactive-fallback`); never HR (the `/automate` Launch Pad phase is single-iteration and never requests one) | undefined (an unattended PASS-save would carry it, then step 7 would freeze it, with no human approve/edit) | not requested and not authored; the brief saves rubric-less, PLAN step 7 freezes nothing, and the run ends at the no-rubric gate with `status: done`, `status_reason: "no_rubric_in_non_interactive"` |
| Launch Pad Plan Review FAIL × 3 | agent Phase 6 action 4; autonomous-loop PLAN step 3 | as above | undefined | `status: blocked`, `status_reason: "plan_review_fail_non_interactive"`; nothing saved |
| Launch Pad memory candidates | agent Phase 6 action 7 | as above | undefined | writes nothing and lists the candidates under `memory_candidates_deferred_non_interactive` |
| Supervisor INIT config | `skills/supervisor-config/SKILL.md` step 3; `agents/supervisor.md` Phase 0 pointer; `commands/supervisor.md` §"What This Does" Phase 0 paragraph; `skills/workflow-management/SKILL.md` phase table | MI; MN (`--non-interactive`, forwarded by `/autonomous` or put on the `/automate` Supervisor phase prompt); HP (runner in print mode, or inline under headless `/automate --inline-phases`); HR (the `/automate` Supervisor phase); SA by auto-delegation only | undefined | documented defaults; with no task source, `status: failed`, `error: "init_input_missing_non_interactive"` |
| Supervisor Phase 1.5 OVERLAP / SUPERSEDED | `agents/supervisor.md` §"Phase 1.5"; `skills/preflight-sync/SKILL.md`; `skills/state-management/SKILL.md` example; `skills/workflow-management/SKILL.md`; `commands/supervisor.md` §"What This Does" Phase 1.5 paragraph | as above | `preflight_overlap_detected` | unchanged; the Can't-ask rule adds the SA signal |
| Supervisor EXECUTE adjudication | `agents/supervisor.md` §"Adjudication Handling" + signal table; `skills/async-orchestration/SKILL.md` (Execute Manager, SA, emits the CHECKPOINT and never asks); autonomous-loop rules; `docs/rationale/launch-pad-autonomous.md` Option-C example | as above | undefined ("fall back to inline prompting") | checkpoint, then `status: failed`, `error: "adjudication_required_non_interactive: {adjudication_kind}"`, with no option picked |
| Supervisor FINALIZE `gh` retry | `skills/async-orchestration/finalize.md` step 6.5 retry policy | as above | `gh_unavailable_non_interactive` | unchanged |
| Supervisor FINALIZE Point 5 (children settled) | `agents/supervisor.md` Point 5 + `--skip-children-check` row; `skills/async-orchestration/finalize.md` Point 5 | as above | `children_unsettled: {ids}` | unchanged |
| `/autonomous` INIT non-interactive detection | `skills/autonomous-loop/SKILL.md` frontmatter, overview, INIT step 0; `commands/autonomous.md` usage + `--non-interactive-fallback` row | MI; MN; HP (inline under headless `/automate --inline-phases`); never SA (inline-only); never HR | `non_interactive_without_fallback` | unchanged |
| `/autonomous` rubric gate | autonomous-loop Signal 1 (`skills/autonomous-loop/multi-iteration.md`); `commands/autonomous.md` `--notify` row; `commands/agent-help.md` termination table | MI; MN; HP | `rubric_gate_closed_non_interactive` | unchanged |
| `/autonomous` merge-verify re-prompt | autonomous-loop merge-and-continue pseudocode | MI only: reached after an interactive merge-and-continue pick | never reached | `rubric_gate_closed_non_interactive` (the run stops at the rubric gate first) |
| `/autonomous` no-rubric gate | autonomous-loop no-rubric gate | MI; MN; HP | `no_rubric_in_non_interactive` | unchanged |
| `/autonomous` PR-base `gh` retry | autonomous-loop §"EVALUATE PR-base verification" | MI; MN; HP | skip + log | skip, recorded as `pr_base_verify_skipped_non_interactive`. Supervisor FINALIZE, the first line of defense, already verified the base or failed closed |
| `/autonomous` review-heal ESCALATED | autonomous-loop §"EVALUATE review-heal step" (`skills/autonomous-loop/multi-iteration.md`) | MI; MN; HP; never HR (the `/automate` drain phase runs `/review-pr`, which has no gate) | "fails closed" (no status named) | `status: aborted`, `status_reason: "review_heal_escalated_non_interactive"` |
| Bare `/automate` "what do you want to automate?" | `skills/automate-loop/SKILL.md` §2 + frontmatter; `commands/automate.md` bare row | MI; MN (`--non-interactive-fallback`); HP (`/loop` print mode); never SA (inline-only) | undefined | no question and no run file; `automate: no_source_non_interactive` |
| `/automate` RESUME continue / start new / archive | automate-loop §4 step 4 | as above | ambiguous ⇒ `resume_ambiguous`; one run: undefined | ambiguous unchanged; one run and no `--resume` ⇒ `automate: resume_requires_flag_non_interactive`, no option picked and nothing started, for bare and source-bearing starts alike. `--resume [<run_id>]` is the opt-in and is unchanged. Interactively, one run's `auto_answer: "Continue"` is applied with no question (the `auto` tier above); `{"cant_ask": true}` still stops |
| `/automate` PICK pending-decisions | automate-loop §6 step 1 | as above | interactive runs only: drafts stay undecided, `pending_decisions: <n>` | unchanged |
| `/automate` dismissed-findings decision | automate-loop §6 "Dismissed-findings decision step" | as above | asks nothing; `pending_decisions: <n>` | unchanged. Also never asked, in an interactive run, when a sequential READY park's `park-ask-gate` prints `refuse — <reason>` (park not written, no merge-watch marker for the PR, `## Current` naming another item or PR, an unreadable run file; automate-speed/01): the drafts stay undecided with `pending_decisions: <n>` and the next PICK records them follow-up |
| `/automate` READY-park validation waiver (`AUT-WAIVE`, human-only) | `scripts/automate-next-step.sh` step `validation` (automate-loop §6 step 4 GATE); §14 "Terminal park" (a lane relays it to the owner) | MI; MN; HP | new gate (af36-remainder/01) | not asked; the item stays escalated, escalation_cause: validation_unrun |
| `/automate --parallel` wave-policy ask | automate-loop §14 "The per-wave loop" step 4, "Policy answers" | MI only (the coordinator, at wave planning) | new gate (parallel-automate/21) | not asked and no `wave-set`: no wave policy, so only a stamped project policy can answer a routine lane question; everything else is relayed to the owner |
| `/setup` offers and confirms (the memory module's learning-store consent ask and its `migrate` protect-waiver ask included) | `commands/setup.md`; `skills/setup/SKILL.md`; `docs/command-parts/setup/memory.md` | MI only (main-thread command) | writes nothing without an Accept (the consent ask records nothing, so nothing is published; with no answer to the waiver ask nothing is waived and the migration stops at `protect`) | unchanged |
| `/telemetry` enable / import offer | `commands/telemetry.md` | MI only | writes nothing without an Accept (never auto-imports) | unchanged |
| `/dreaming` per-item gate | `commands/dreaming.md` | MI only | writes nothing without an Accept; pushes nothing without a Pre-push confirmation (per item for the rules PR, one per-run question for the memory PR) | unchanged |
| `/backlog --verify` per-item stamp (`BL-VERIFY`, `BL-CONFLICT`, human-only) | `commands/backlog.md` §"`--verify` — owner-gated verify and stamp" steps 1 and 4 | MI; HP (a headless print-mode session); SA (the prose run inside a subagent) | new gate (parallel-automate/18a) | not asked: lists every proposal, stamps and publishes nothing, first line `verify_requires_owner: <n> item(s) need the owner's answer — nothing stamped` |
| `/janitor` act pick (`JAN-ACT`, human-only; also the second confirmation before a force-unlock) | `commands/janitor.md` §"What it does" steps 2–4 | MI; HP (a headless print-mode session); SA (the prose run inside a subagent) | new gate | not asked: report only, nothing acted on (`janitor: report only — nothing acted on`), exit 0; `janitor-report.sh act` itself refuses without `--confirm`, under `--report` or with `CI` set |

**Grouped description hits (no gate of their own):** the `--non-interactive` parameter rows in `agents/supervisor.md` and `commands/supervisor.md` belong to the Supervisor rows. The "what runs inline" lists, the flow diagram and the PLAN / EXECUTE forwarding notes in `commands/autonomous.md` and `skills/autonomous-loop/SKILL.md` belong to the Launch Pad and Supervisor rows. The notification hook that fires on any ask (`commands/setup.md` notifications section, `commands/agent-help.md` hooks table) is not a gate; it fires only when a gate actually asks.

## Failure Escalation Summary

See `docs/FAILURE_ESCALATION.md` for full paths.

| Agent | Max Retries | Escalation Target |
|-------|-------------|-------------------|
| Worker | 1 | Execute Manager → Supervisor |
| Execute Manager | 1 (fresh spawn) | Supervisor → Human |
| Code Reviewer (FAIL) | 3 | Supervisor → Human |
| Code Reviewer (NEEDS_HUMAN) | 0; 1 fix round first when other at-floor findings sit beside the `needs_human` issue(s) | Supervisor → Human (3x = halt) |
| Supervisor | 0 | Human (checkpoint + exit) |
| Context-Keeper | 1 | Degraded mode |
| Plan Reviewer | 0 | Returns result to Launch Pad |
| Launch Pad (Plan Review FAIL) | 3 | Block save, user refines |
| Launch Pad (Plan Review NEEDS_HUMAN) | 0 | User override or refine |

---

## Cost Profiles

Single source of truth for cost-profile model overrides. Referenced by Supervisor and Execute Manager.

The `/automate` coordinator's own model is not a cost profile: it is the `.supervisor/config.json` `coordinator_model` key, documented in `loomwright/docs/result-schemas/automate-run.md` §"next-step instruction (`automate-next-step.sh`)", in the bold paragraph that opens "`coordinator_model` — the coordinator's model (automate-speed/10)".

### `--cheap` Profile

Applies when `/supervisor --cheap` is passed. Supervisor and Execute Manager apply `model: "sonnet"` at spawn time for the roles marked **sonnet** in the table below. A second entry point, `/review-pr --cheap`, covers the three `review-pr-*` rows: the review-heal loop applies the override itself, and in the `--until-mergeable` drain it reads it from the driver's `model` key (`docs/result-schemas/review-heal-next-step.md`). Default behavior (`inherit` for all) is unchanged when the flag is absent.

| Role | Default | `--cheap` override |
|---|---|---|
| worker | inherit | **sonnet** |
| code-reviewer | inherit | **sonnet** |
| execute-manager | inherit | **sonnet** |
| orchestrator | inherit | **sonnet** |
| phase45-fix-task (general-purpose) | inherit | **sonnet** |
| phase45-multi-voter-verification (code-reviewer + red-team-reviewer voter) | inherit | **sonnet** (both voter spawns follow the code-reviewer override; the refute spawn too; **N/A when `--voter-provider` routes the voter through `lens-run.sh`** — that path is a Bash shell-out, not a Task spawn, so `--cheap` cannot set `model:` and the model comes from the `name:model` suffix) |
| review-pr-reviewer (code-reviewer, default `/review-pr` loop) | inherit | **sonnet** under `/review-pr --cheap` (**N/A when seat `drain_reviewer` routes the review through `lens-run.sh`** — a Bash shell-out, not a Task spawn, so the model comes from the seat's resolved `MODEL`) |
| review-pr-fix-worker (general-purpose, default loop and `--until-mergeable` drain) | inherit | **sonnet** under `/review-pr --cheap` (on a `drain_fix` write seat too: the worker stays a Task, only its edit step routes) |
| review-pr-fallback-review (code-reviewer, the drain's Earned Fallback Review) | inherit | **sonnet** under `/review-pr --cheap` (**N/A when seat `fallback_reviewer` routes it through `lens-run.sh`**, as for the routed reviewer above) |
| supervisor | inherit | inherit (main thread; uses session model) |
| context-keeper | haiku | haiku (already minimal) |
| launch-pad | inherit | inherit (out of v1 scope) |
| product-owner | inherit | inherit (judgment) |
| plan-reviewer | inherit | inherit (gating) |
| red-team-reviewer | inherit | inherit (adversarial creativity; as multi-voter VOTER see the phase45-multi-voter-verification row) |

The `phase45-multi-voter-verification` stage exists only when `--multi-voter-heal` is ON (authority: `skills/self-heal-advisory/multi-voter.md` §Multi-voter verification, Read only under that flag); when NOT in `--cheap`, Phase 4.5 verification spawns should route at the strongest available session tier — `model: inherit` stays the default everywhere, and no model IDs are hardcoded (Fable-class models are only available when the session itself runs on them).

**Semantics:** `--cheap` overrides roles marked **sonnet** in the table to Sonnet, full stop. No runtime session detection. Consequences:
- Opus session + `--cheap` → roles marked **sonnet** run on Sonnet (intended saving)
- Sonnet session + `--cheap` → roles marked **sonnet** already match; behavior identical to no-flag path
- Haiku session + `--cheap` → roles marked **sonnet** **upgrade** to Sonnet (costs more). Haiku users should not pass `--cheap`.

**Propagation:** `cost_profile` is a session attribute. Supervisor records it in `.supervisor/state.md` (via Context-Keeper `initialize`) and passes it to Execute Manager via the Task prompt. Supervisor applies overrides for Orchestrator, Execute Manager, Phase 4.5 Code Reviewer, and Phase 4.5 fix tasks. Execute Manager reads `cost_profile` from its incoming prompt and applies the override to Worker spawns within the poll loop — Execute Manager no longer spawns a per-subtask Code Reviewer at all; the `--cheap` profile's Code Reviewer override applies only at the Phase 4.5 integrated-review spawn (Supervisor-owned, above), not inside the poll loop.

**Frontmatter unchanged:** No agent's `model:` frontmatter is modified. The override is applied at spawn time via the Task tool's `model` parameter. If the Task `model` override is ever removed in a future Claude Code release, the profile degrades gracefully to `inherit`.

### Async analysis surfaces (v15.13.0)

Default model routing for plugin-invoked **async analysis** spawns — backward-looking, read-only, advisory work where quality tolerance allows a cheaper tier. Verified surfaces only; scope is strictly the REFLECTION-mode spawns listed below.

| Surface | Spawned role (mode) | Default | Override |
|---|---|---|---|
| `/dreaming` Phase 2 | code-reviewer (REFLECTION mode — read-only log analysis) | **sonnet** (spawn-time Task `model` param) | `/dreaming --full-model` → `inherit` |
| `/dreaming` Phase 2 | red-team-reviewer (REFLECTION mode — read-only log analysis) | **sonnet** (spawn-time Task `model` param) | `/dreaming --full-model` → `inherit` |

**Scope guard — reflection-mode rows only:** these rows apply EXCLUSIVELY to the `/dreaming` reflection spawns (backward log analysis that proposes, never gates). They do **not** downgrade code-reviewer in its forward diff-review/gating role, or red-team-reviewer as an adversarial auditor or multi-voter VOTER — those keep the `--cheap` table above as their only routing surface. rubric-grader is already Haiku by frontmatter and needs no row.

**Surfaces verified to spawn NO models today (recorded, no rows):** `/pr-postmortem` is an inline main-thread workflow (script-gathered evidence, no Task spawns) and `/insights` is script-driven (`build-insights.sh`) — neither makes a model spawn, so neither gets a routing row. Re-audit if either ever gains a Task spawn. Batch-API routing remains a documented roadmap note only (`docs/POINTER_AUDIT.md` §Roadmap) — no code path exists on the subscription runtime.

**Mechanism:** `commands/dreaming.md` applies `model: "sonnet"` on each reflection Task spawn unless `--full-model` is passed (then the `model` param is omitted → `inherit`). Same spawn-time mechanism as `--cheap`; no agent frontmatter changes; degrades gracefully to `inherit` if the Task `model` override is ever removed.

---

## Token ceiling

(red-team-hardening/06.) An opt-in, fail-CLOSED spend ceiling for `/automate`, `/autonomous`, and `/supervisor` — sibling capability to Cost Profiles above (Cost Profiles changes WHICH model a role runs on; Token ceiling bounds HOW MUCH is spent before the run parks). Motivated by a real incident: a single `/automate` item's Launch Pad + Supervisor + N workers + reviewers + rubric + up to 5 drain rounds tripped the Claude subscription weekly cap (2026-09-15, memory `claude-review-red-has-three-distinct-causes`).

### Ledger reader — `scripts/read-token-ledger.sh`

```
read-token-ledger.sh --session <session_id> [--root <checkout>]
read-token-ledger.sh --run-id  <automate_run_id | run-file path> [--root <checkout>]
read-token-ledger.sh --per-item <run file | run id> [--projects-dir <dir>] [--root <checkout>]...
```

`--per-item` prints a markdown per-item cost table from real Claude Code transcript usage, not a ledger sum — spec: `docs/OBSERVABILITY.md` §"Per-item `/automate` cost". The rest of this section is about `--session` / `--run-id`, which sum `token_ledger` JSONL events (`emit-token-ledger.sh`'s SubagentStop emissions, `.supervisor/logs/<session_id>.jsonl`) and print exactly one line:

```
INPUT=<n> OUTPUT=<n> CACHE_READ=<n> CACHE_CREATE=<n> TOTAL=<n> EVENTS=<n> [LEDGER_UNREADABLE=1]
```

- **Fail-safe, always exit 0.** A missing/unreadable session log, jq absence, or a run file naming zero sessions all print all-zero sums plus `LEDGER_UNREADABLE=1` — never a hard error, never a crash.
- **`--run-id`** resolves the SET of session ids from the run file's `## Progress` `session_id <id> (<item>)` lines (`automate-loop/SKILL.md` §6 step 2) and sums the union. A session named but with no log file on disk contributes 0 WITHOUT flagging `LEDGER_UNREADABLE` (partial-sum, not a hard failure) — see the honest limits below.
- **Malformed / non-`token_ledger` lines are silently skipped**, never counted, never a crash.

**Proxy-line honest limit (do not "fix" by inventing a token count):** a `token_ledger` line written when neither the SubagentStop payload nor the agent transcript yielded real usage is `proxy: true` (transcript-byte count, no `input_tokens`/etc. — see `emit-token-ledger.sh`'s `usage_present()`). The reader counts a proxy line in `EVENTS` but its missing usage fields contribute exactly 0 to `INPUT`/`OUTPUT`/`CACHE_READ`/`CACHE_CREATE`/`TOTAL` — this means "no real usage was ever recorded for that firing", NOT "0 tokens were spent". **There is no dollar or token estimate derived from transcript bytes anywhere in this feature — the plugin has no price table and must not invent one** (Non-goal, per the source requirement).

**Real usage since parallel-automate/24 F8:** the hook payload carries no usage, so before F8 EVERY line was a proxy and every `TOTAL` read 0 — `ceiling-check` answered `OK total=0` on every run, sequential or lane, and no ceiling ever tripped. The emitter now sums the subagent's own transcript usage once per `message.id` into top-level integer fields (`"usage_source":"transcript"`, `docs/TELEMETRY.md` §"Token ledger"). **Consequence: `--max-tokens` is live for the first time, and `TOTAL` (= `INPUT + OUTPUT + CACHE_READ + CACHE_CREATE`, formula unchanged) includes cache-read tokens, usually its largest part** — a ceiling sized against the old always-0 totals, or against output tokens alone, will now park.

**Scope honest limit — still NOT counted:** the ledger counts only what a SubagentStop hook actually saw. It does **not** include the main thread's own tokens, any CI-side (`claude-review` GitHub Action) spend, or a `--parallel` coordinator's own run (it runs no `/autonomous`, so its run file names no session; its root alone reads `LEDGER_UNREADABLE=1`). Output tokens of a message whose final transcript line is absent are UNDER-counted (the per-field max of its placeholder lines is counted), and a resumed agent whose earlier line landed in a different log is counted again. Claude Code's own `general-purpose` subagents (e.g. `/automate`'s fix-now worker) have no matcher of this plugin's and are not counted.

**Worker spend IS counted** — every agent this plugin ships runs the emitter on its own `hooks.json` matcher, `loomwright:worker` included (added in the PR #435 fix-now; before it worker subagents, usually the largest share, never reached `--max-tokens`; `test-token-ledger.sh` case 26 pins the coverage against `agents/*.md`). A worker stop that `validate-worker-result.py` REJECTS still writes its line — those tokens were spent — and the retried stop counts only the messages after that line's watermark, so a reject-and-retry is never counted twice (a proxy line, written only when no transcript usage is readable, adds 0 to `TOTAL` either way).

### Ceiling check — `automate-helpers.sh ceiling-check`

`ceiling-check <runfile> <max_tokens> [--root <checkout>]` is the `/automate`-specific PICK-time consumer: it shells out to `read-token-ledger.sh --run-id <runfile>`, compares TOTAL against `<max_tokens>`, and always exits 0 with one of:

```
OK total=<n> max=<n>
PARK: token_ceiling total=<n> max=<n>
PARK: ledger_unreadable
```

`/autonomous` EVALUATE and `/supervisor`'s Phase 3 per-subtask loop call `read-token-ledger.sh --session <session_id>` directly (their own single session, not a multi-session run file) and compare inline — they do not go through `ceiling-check`, which is `automate-helpers.sh`-specific.

### `--max-tokens N` — three enforcement points

| Entry point | Parsed at | Checked at | Breach outcome |
|---|---|---|---|
| `/automate --max-tokens N` | start; PERSISTED in `## Run Config` (`max_tokens: N`) — like `--cheap`, unlike `--notify`, so a bare `--resume` still enforces it | PICK, before RECONCILE picks a new item (`automate-loop/SKILL.md` §6 step 1) | `## Status: paused`, `pause_reason: token_ceiling` |
| `/autonomous --max-tokens N` | INIT; persisted into `state.json` | EVALUATE, before each iteration (after the chained review-and-heal step, before Signal 1/2) | `status: aborted`, `status_reason: "token_ceiling_reached"` |
| `/supervisor --max-tokens N` | Phase 0 INIT; recorded as a Phase Flag | Sequential Path's per-subtask loop, before spawning each subtask's worker (Parallel Path's Execute Manager poll loop is NOT yet wired — honest limit, not yet extended to that path) | `status: aborted`, `status_reason: "token_ceiling_reached"` |

**Forwarding chain:** `/automate` → `/autonomous` (RUN step) → `/supervisor` (EXECUTE step 1), the same three-hop chain `--cheap` already uses, now carrying a 4th forwarded flag. Absent everywhere ⇒ byte-identical behavior (fully opt-in — no ceiling check, no `## Run Config`/`state.json` field written).

### Run lock — `scripts/run-lock.sh`

```
run-lock.sh acquire --owner <label> [--session-id <id>] [--root <checkout>] [--force-unlock]
run-lock.sh release --owner <label> | --session-id <id> [--root <checkout>] [--force-unlock]
run-lock.sh status  [--root <checkout>]
```

Makes single-run-per-repo **structural**, not merely documented (`automate-loop/SKILL.md` §11 used to read "assumed constraint, not enforced" — no longer). Lock is `.supervisor/run.lock` (a directory, no `flock` dependency), held by creating its `meta` TSV file with O_EXCL (the `mkdir` command is not exclusive on uutils). The file holds (`pid`, `owner`, `session_id`, `ts`, `pid_source`, then `pid_start` when readable — the first five keep their names and order; NOT JSON, matching `dispatch-pr-review.sh`'s `write_lock_meta` convention). `pid` is the **holder's liveness pid**, resolved in order and recorded as `pid_source` — no tier ever records 0 (`kill -0 0` signals the caller's own process group, so it always lives), a leading zero or 1 (init, alive to `kill -0` wherever the caller may signal it, e.g. as root), any of which would make the lock unreclaimable (`run-lock.sh`'s `is_holder_pid`): `holder_env` — `$LOOMWRIGHT_HOLDER_PID` when numeric and alive (the vendor-neutral pin any harness sets to name the process the run lives as long as; a dead or non-numeric value, 0, a leading zero or 1 is ignored); `claude_pid` — `$CLAUDE_PID` when numeric and alive, 0, a leading zero or 1 likewise ignored (observed on Claude Code 2.1.281 as the Bash-tool shell's parent, the `claude` binary; undocumented, so never the sole defence); `ancestor` — under any harness, the first ancestor of the script that is neither a shell nor a wrapper (under Claude Code, `claude` again), the walk stopping at a session host, at pid 1, or after 8 steps — a host is never recorded (the wrapper and session-host name lists are closed and owned by `run-lock.sh`'s `is_wrapper_comm` / `is_session_host_comm`; not restated here); `ppid` — otherwise the invoking shell, i.e. the lock is TTL-only: a successful `acquire` (fresh, reclaim or re-entrant), and `status` on such a lock, print one STDERR line `run_lock_degraded: pid_source=ppid ttl_only=1800s` — stdout and exit codes unchanged, and callers note it once, never park on it; when `$PPID` is itself 0 or 1 (a parent outside the pid namespace; a script orphaned to init by a double fork), `pid` is recorded empty — no holder, so reclaim needs only age ≥ 1800s, `status` prints `pid=` and `liveness` prints `unknown`. `pid_start` fingerprints the holder (`env TZ=UTC0 LC_ALL=C ps -o lstart=`, trimmed — `ps` prints local time, so TZ is pinned with the locale and sessions in different time zones read the same value): a live pid whose current start time differs reads **dead** (a reused pid), and a meta without `pid_start` keeps the `kill -0`-only rule. That rule has one owner, `run-lock.sh`'s `holder_alive`; `run-lock.sh liveness` prints its verdict (`alive` / `dead` / `unknown`) and `session-resume.sh`'s `### Stale run lock` line and `automate-trail.sh`'s closeout refusal (`liveness --pid`, bound to the refused holder) read it rather than restating it; `run-lock.sh probe --session-id <id>` (read-only) applies acquire's re-entrancy rules then that verdict — `run_lock_held …` for a running holder in another session, else `run_lock_clear` — and `automate-next-step.sh --resume` reads it so a second session never resets a live run's next-step sidecar. Honest limit (in the script header): on Linux `lstart` is boot time plus start ticks and follows a wall-clock step, so an NTP step or VM resume can make a live holder read dead — reclaim then still needs age ≥ 1800s. Close-outs that acquire without `--session-id` (the merge watcher, lane close-out) pin `LOOMWRIGHT_HOLDER_PID` to their own pid, so their lock is reclaimable once they exit; a lane's `claude` is launched with the pin unset. Never the script's own `$$`, and never the Bash-tool shell, both of which exit the moment `acquire` returns (the pre-fix recording made every lock look dead-pid immediately, degrading it to a bare 1800s lease that a later different-owner acquire reclaimed — observed in `/automate` run `automate-2026-09-26-115755`). Reclaim requires BOTH the recorded pid dead (a `pid_start` mismatch counts as dead) AND age ≥ 1800s (mirrors `dispatch-pr-review.sh`'s `acquire_lock` TTL contract exactly — a dead pid alone, or a fresh lock alone, both refuse).

- **Held lock ⇒ fail CLOSED.** `acquire` on a held, non-reclaimable lock prints `run_lock_held owner=<label> pid=<pid> age=<s>` and exits non-zero — the caller PARKS, never proceeds silently.
- **Re-entrant for the SAME session (nested entry).** `/automate` RUN inlines `/autonomous`, which inlines `/supervisor` — all in one session, each acquiring with its own owner label. When the lock is held and `--session-id` equals the recorded `session_id`, `acquire` exits 0, prints `run_lock_reentrant owner=<outer> session_id=<id>`, and **keeps the outer owner** (re-stamping `pid`/`ts`). The inner run's own `release --owner <inner>` therefore matches nothing and is a no-op; the lock is released by the outermost run. An empty `--session-id` never re-enters, and a different session is refused while the holder pid lives, regardless of age.
- **Re-entrant across sessions (a fresh `/automate` phase session, automate-speed/09).** `phase-launch` sets `LOOMWRIGHT_RUN_LOCK_SESSION_ID` to the coordinator's session id. When the lock is held and that variable equals the recorded `session_id`, `acquire` prints the same `run_lock_reentrant owner=<outer> session_id=<id>` line, exits 0 and writes nothing: the owner, session id and holder pid stay the coordinator's. `release` never reads the variable, so the phase session's own release is a no-op and only the coordinator frees the lock. A `--parallel` lane spawn strips the variable (and `LOOMWRIGHT_PHASE_DIR`).
- **Acquired at:** `/automate` PICK (`automate:<run_id>`), `/supervisor` Phase 0 INIT (`supervisor:<session_id>`), `/autonomous` INIT (`autonomous:<session_id>`). **Released at:** the corresponding completion tail / item-completion / abort exit.
- **`--force-unlock`** is a human-only escape hatch — breaks the lock unconditionally and prints what it broke. `session-resume.sh` surfaces a held lock under a `### Stale run lock` heading so a human can decide whether to break it. `close-stranded-run.sh` releases a lock whose recorded `session_id` equals the SessionEnd's ending session (crash-recovery — a stranded session's lock does not wait out the full 1800s TTL when the emitter can positively identify it).
- **Honest limit (Non-goal, explicit):** this lock protects only entry points that actually RUN `run-lock.sh` — `/automate`, `/autonomous`, `/supervisor`. It does **not** protect against an IDE-hosted agent, or any other process, that edits the checkout without going through one of those entry points.

---

## Color Legend (Status Line)

> **Generated — do not hand-edit.** The table below is emitted by
> `loomwright/scripts/gen-color-legend.sh` from each agent's frontmatter (`name:` minus the
> `loomwright:` prefix, `color:` verbatim, and the colour word looked up from the published CSS
> named-colour table keyed by hex). Regenerate with
> `bash loomwright/scripts/gen-color-legend.sh --write`; `scripts/check-doc-currency.sh` runs the
> same generator in `--check` mode and fails CI closed on any drift. A hex with no CSS name
> renders `—` rather than a guess. This replaces the hand-maintained table that drifted to 12
> rows while 14 agents declared a colour.
>
> **Naming convention differs from every other agent table here, deliberately.** The `Agent`
> column carries the frontmatter identifier (`launch-pad-runner`, `supervisor-runner`,
> `review-pr-runner`), not the display name used by CLAUDE.md §"The Agent Roles" and
> `README.md` (`Launch Pad`, `Supervisor`, `Review-PR`). Cross-reference by dropping the
> `-runner` suffix. A display-name column would need a hand-maintained map keyed on the agent
> set — the exact thing whose drift this table was generated to end.

<!-- loomwright:color-legend BEGIN (generated by gen-color-legend.sh) -->
| Agent | Color | Hex |
|-------|-------|-----|
| code-reviewer | Light Sea Green | `#20B2AA` |
| context-keeper | Slate Gray | `#708090` |
| execute-manager | Royal Blue | `#4169E1` |
| launch-pad-runner | Gold | `#FFD700` |
| orchestrator | Medium Purple | `#9370DB` |
| plan-reviewer | Medium Turquoise | `#48D1CC` |
| product-owner | Dark Orange | `#FF8C00` |
| red-team-reviewer | Crimson | `#DC143C` |
| review-pr-runner | Dark Turquoise | `#00CED1` |
| rubric-grader | Yellow Green | `#9ACD32` |
| supervisor-runner | Dodger Blue | `#1E90FF` |
| worker | Lime Green | `#32CD32` |
<!-- loomwright:color-legend END -->

---

## Effort Tier

The `effort:` frontmatter field on each agent maps to an adaptive thinking tier. Tiers communicate intent — Opus 4.7 manages the actual thinking budget adaptively, so explicit `budget_tokens` are no longer required.

| Tier | Agents | Rationale |
|------|--------|-----------|
| `xhigh` | red-team-reviewer | Adversarial deep analysis with persistent memory across audits |
| `high` | code-reviewer, launch-pad, worker, plan-reviewer | Implementation, exhaustive analysis, or cross-file validation |
| `medium` | supervisor, execute-manager, orchestrator | Pure orchestration / coordination |
| omitted | context-keeper, product-owner | Haiku model (context-keeper) or no thinking budget needed (product-owner) |

### Opus 4.7 Migration Note

- **Adaptive thinking replaces explicit `budget_tokens`.** Earlier configs that pinned an exact thinking budget per agent are now expressed as a tier; the model expands or contracts thinking on its own within that tier.
- **`xhigh` is a new top-level tier above `high`.** Reserve it for agents whose value comes from going deeper than a normal high-effort review — currently red-team-reviewer is the only one in this tier.
- **Tokenizer change — 4.7 uses 1.0–1.35× more tokens than 4.6 for the same input.** Tool-call budgets and `tool_call_count` thresholds in this document were sized against 4.6. Sessions on 4.7 may hit the same RED thresholds earlier in real wall time. **Recommendation:** monitor `tool_call_count` against the thresholds documented in this file and adjust downward if you observe RED triggering earlier than expected. No automatic rescaling is applied.

---

## Portability

**Core/adapter architecture rule** (personal-memory `portability-core-vs-adapter`, in the operator's own cross-project memory store, outside this repo): this plugin's CORE — agents, skills, commands, and the runtime scripts under `loomwright/scripts/` that a non-Claude harness would have to run unmodified — must stay **vendor-neutral**. Loomwright is meant to run under Cursor/Codex too, not just Claude Code. Any integration with a THIRD-PARTY tool that is specific to how that tool works (its own CLI, its own JSON shapes, its own invocation conventions) belongs in an **ADAPTER**, never in core. `scripts/check-vendor-coupling.sh` (see the `CORE`/`COUPLED`/`ADAPTER`/`ADAPTER_FRONTMATTER` classification and the named `token_classes` in `loomwright/docs/vendor-coupling-manifest.json`) already ratchets literal *Claude Code* coupling the same way, reported per token class (the class names live only in the manifest's `token_classes`; they are not restated here); a BREACH prints a detail block — the added token-bearing lines with their classes, the ways out in order (reword, reuse the existing reference, move the code into an adapter-classed file, raise), and a ready-to-paste raise row whose placeholder reason still fails until it is replaced; agent and command BODIES are counted, only their YAML frontmatter (bounded by `max_frontmatter_lines`) is adapter surface, and a raised allowance needs an added or changed one-line `allowance_reasons` entry versus `origin/main` (the `raise_check`, which CI runs against a fetched base) — as does counting LESS (an exemption of a path that held an allowance, a dropped token, a raised frontmatter bound), through `policy_reasons`; adapters for OTHER third-party tools are the same principle applied one level further out — the adapter directory below is where they live so core never has to name them.

**`loomwright/scripts/adapters/`** is the directory for these third-party-tool adapters. Each adapter gets its own subdirectory (`loomwright/scripts/adapters/<tool>/`), is entirely opt-in (the third-party tool is runtime-detected, never a build/test dependency), and is fail-safe (never blocks, never fails the caller, degrades to a silent no-op when the tool is absent or misbehaving). Nothing under `agents/`, `skills/`, or `commands/` may name a third-party adapter tool — that boundary is what keeps core portable, and it is the thing every adapter's own test suite is expected to assert (see the Orca example below).

**First example: the Orca adapter** (`loomwright/scripts/adapters/orca/orca-mirror.sh` + `test-orca-mirror.sh`, source requirement `.supervisor/requirements/orca-derived/06-orca-adapter.md`). [Orca](https://onorca.dev) is a separate CLI/orchestration tool this plugin happens to run unmodified inside — real `claude` PTY, `~/.claude` picked up, repo hooks run — but which has none of this plugin's own moat (rules, rubric, churn ledger, lessons, review lenses) and all of the undifferentiated worktree/orchestration shell. `orca-mirror.sh` mirrors this plugin's OWN recorded lifecycle/checkpoint events (`phase_transition`, `pr_created`, `worker_checkpoint`, `session_end`) into Orca's own CLI, ONLY when `orca` happens to be on `PATH` and its `orca status --json` probe succeeds — never a dependency, and `orca` is confirmed NOT installed on this project's own dev machine (2026-09-11), so the adapter's whole test suite (`test-orca-mirror.sh`) runs against a STUB `orca` placed on `PATH` that records its own argv.

The same directory also holds `pr-claim.sh` (+ `test-pr-claim.sh`): the loomwright-orca CLAIM.md v1 claim helper, plus the HANDOFF.md §5 park (`release --parked`). Its callers reach it through the vendor-neutral entry `scripts/adapters/pr-claim.sh`: the `/review-pr` drains, and `/automate`'s driver around each item's drain and gate (`docs/result-schemas/automate-run.md` "The PR claim").

**The probe-once contract, stated explicitly (any future adapter of this shape should follow it):** an adapter script invoked once per event (not a long-running daemon) must not re-probe the third-party tool's liveness/configuration on every single invocation — that would mean one subprocess per event for a signal that rarely changes mid-run. `orca-mirror.sh`'s probe (`orca status --json`) is cached to a file whose path the CALLER can scope per run via an env var (`LOOMWRIGHT_ORCA_STATUS_CACHE`), so every mirror invocation within one Supervisor run shares a single cached probe result; an unset env var falls back to a bounded-TTL machine-wide cache file rather than either re-probing every call or freezing a stale verdict forever. `test-orca-mirror.sh` proves this is load-bearing with a mutation control: breaking the cache-read gate on a copy of the script turns "1 probe across N invocations" into "N probes across N invocations."

**Known false-positive in the literal core-cleanliness grep:** the mechanical check for "core stays free of a named adapter tool" is that no file under `loomwright/` outside an `adapters/` directory names the tool, documentation excepted. The candidate files are what CI sees, never the disk: `test-orca-mirror.sh`'s `core_orca_hits` enumerates `git ls-files --cached --others --exclude-standard -- loomwright` (tracked + untracked-unignored), because a recursive grep also read `.gitignore`'d files a CI checkout never has (`loomwright/sdk-spike/node_modules/`) and went red locally only; `grep -rl <tool> loomwright/ --exclude-dir=adapters` survives only as the fallback for a root that is not a git work-tree top level. For Orca specifically, this check ALSO matches every file that cites its own SOURCE REQUIREMENT path — the requirements queue several already-shipped items (agent-lifecycle-ledger, completion-authority, worker-checkpoints, rate-limit-park) were derived from is itself named `.supervisor/requirements/orca-derived/`, and citing that path in a header comment (e.g. `orca-derived/03-worker-checkpoints.md`) or a budget-table key (`orca-03`) is a legitimate, unrelated provenance citation, not adapter coupling. `test-orca-mirror.sh`'s core-cleanliness case accounts for this explicitly: it excludes the literal substrings `orca-derived` and `orca-03` before judging whether a non-doc file still names the real Orca CLI, rather than either loosening the grep silently or papering over the collision.

**Second example: the provider-lens adapter** (`loomwright/scripts/adapters/providers/lens-run.sh` + one `provider-<name>.sh` table entry per supported CLI, the `provider-*.sh` files in `loomwright/scripts/adapters/providers/` being the one list of providers — plus `test-lens-run.sh`; source requirement `.supervisor/requirements/orca-derived/07-provider-lens.md`). Where the Orca adapter mirrors THIS plugin's lifecycle out to a third-party orchestration tool, `lens-run.sh` runs a third-party agent CLI (Anthropic's own `claude -p`, or any other provider CLI a `provider-*.sh` entry names, where installed) as a second-opinion REVIEW LENS and normalizes its output into the `issues[]` shape `docs/RESULT_SCHEMAS.md`'s multi-voter merge rule already consumes — see `skills/self-heal-advisory/multi-voter.md` §"Multi-voter verification" for the call site (a non-default `--voter-provider`/`.voter_provider` invokes it via Bash instead of spawning the `loomwright:red-team-reviewer` Task; default behavior is unchanged). Per-seat routing of other read-only analysis steps through the same adapter is specified in `docs/PROVIDER_ROUTING.md`. It runs the target CLI inside a throwaway independent sandbox repo (deliberately never `git worktree add` — a worktree shares the parent repository's `.git/config`, so `git remote remove origin` inside one removes origin for the ENTIRE shared repo, not just the sandbox; see `lens-run.sh`'s own SAFETY POSTURE header comment for the full incident writeup), populated by a shallow `file://` fetch of the reviewed tip only (`git clone --local` / local-path clones silently ignore `--depth`, which would otherwise copy full history of every local ref). Origin removal is fail-closed (the CLI is never started if `git remote remove origin` fails or any remote remains). A post-run integrity check covers the working tree *and* security-relevant `.git` internals (remotes, local config, refs/HEAD, non-sample hooks) — `git status --porcelain` alone is blind to `.git/` and was empirically bypassed by planting a hook / adding a remote. The child environment is `env -i` (no ambient credential, including `GH_TOKEN`, survives). A wall-clock bound kills the CLI process group on expiry. **Honesty required by the source requirement:** this is DETECTION of sandbox mutation plus blast-radius reduction, not a confirmed deny-by-default sandbox — never call it "enforced". A CLI with bash/tool access can still write OUTSIDE the sandbox (the main checkout, `~/.claude`) and can still `git push <explicit-url>` (removing `origin` is not "nowhere to go"; there is no network-egress denial). The reviewed diff and caller prompt are folded verbatim into the instruction stream of a fully agentic CLI — prompt injection via reviewed content is a distinct UNMITIGATED residual risk, and deny-by-default tool-permission behavior is UNVERIFIED/DEFERRED for providers whose live headless mode has not been probed. The `cursor-agent -f`/deny-by-default probe named in the source requirement's Mechanism section is DEFERRED (installed but not authenticated on this dev machine, 2026-09-18).

**Core contract:** [`CORE_CONTRACT.md`](CORE_CONTRACT.md) is the written, versioned contract a harness adapter implements: the file protocol, the CLI surface and its exit-code convention, the capability ports with their degraded fallbacks, root resolution, and the re-verified harness capability matrix with dated vendor sources.
