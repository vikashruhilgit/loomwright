---
description: Prepare a raw goal for autonomous Supervisor execution with codebase analysis, environment validation, file impact estimation, and save to jobs folder
effect: local-write
needs: [git, jq]
exclusive: false
subcommands: []
flags: [--discovery, --skip-validation, --project, --fix-floor, --non-interactive, --non-interactive-fallback, --source-requirement, --no-auto-gates]
---

> **Execute this workflow inline as the main thread.** Do not delegate to `loomwright:launch-pad-runner` via the Agent tool. A delegated runner is a subagent: it has no ask tool, so every question gate takes its can't-ask branch. Each layer it adds also uses subagent nesting depth (three layers by default, and a host setting can lower it); under a lowered limit the workflow aborts with "Task/Agent tool unavailable". See `docs/ARCHITECTURE_CONTRACTS.md` §"Subagent nesting". To run the agent in its own session instead, launch with `claude --agent loomwright:launch-pad-runner`.

> **Execution contract:** Inline main-thread execution replaces only the top-level `launch-pad-runner`. You MUST still spawn the `plan-reviewer` child agent via the Task tool at the Plan Review gate. Do NOT collapse the workflow into direct main-thread brief-drafting and self-validation.

# Command: /launch-pad

## Purpose

The Launch Pad agent prepares raw goals for autonomous Supervisor execution. It runs discovery, codebase analysis, file impact estimation, environment validation, and parallelism pre-analysis — then saves a structured Supervisor-Ready Brief to `.supervisor/jobs/pending/` for clean-context handoff.

## Usage

```bash
/launch-pad goal: "add user authentication with JWT"
/launch-pad feature: "customers need order history"
/launch-pad problem: "login is broken on mobile"
/launch-pad goal: ".supervisor/requirements/{YYYY-MM-DD-HHMMSS}-{slug}.md"   # requirement file from Beads-absent Product Owner
/launch-pad goal: "..." --discovery
/launch-pad goal: "..." --skip-validation
/launch-pad goal: "..." --project /path/to/project
```

## Parameters

| Parameter | Required | Description |
|-----------|----------|-------------|
| `goal:` | Yes (or `feature:`/`problem:`) | The raw objective to prepare for Supervisor — OR a path to an existing requirement `.md` file **under `.supervisor/requirements/`** (a Beads-absent Product Owner story), which Launch Pad reads and uses as the requirement source. Paths outside that directory stay literal goals unless `--source-requirement` names them |
| `feature:` | Alternative to `goal:` | Customer-facing feature description (also accepts a `.supervisor/requirements/` requirement-file path) |
| `problem:` | Alternative to `goal:` | Business problem to solve |
| `--discovery` | No | Force full product discovery even if goal seems clear |
| `--skip-validation` | No | Skip environment validation (Phase 1) for speed |
| `--project` | No | Explicit project path (overrides auto-detect) |
| `--fix-floor <HIGH\|MEDIUM\|LOW>` | No | Lowest plan-review issue severity Launch Pad refines before save (default `MEDIUM`; `.supervisor/config.json` `.fix_floor`) — the same threshold Supervisor Phase 4.5 and `/review-pr` fix by. A PASS carrying an issue at the floor is refined and re-reviewed (uses one of the 3 review attempts); once attempts run out it saves with the issue listed `deferred` — a below-HIGH issue never blocks save. An invalid value aborts (`fix_floor_invalid`). |
| `--non-interactive` / `--non-interactive-fallback` | No | No human to ask — forwarded from `/autonomous`'s own `--non-interactive-fallback` flag (accepts either spelling). Every question gate takes its named branch per the **Can't-ask rule** (Critical Rules below); executing as a subagent has the same effect. Full contract: `skills/supervisor-readiness/launch-pad/plan-review.md` (Phase 5.5) and `skills/supervisor-readiness/launch-pad/refine-save.md` (Phase 6). |
| `--source-requirement <path>` | No | The `/automate` driver's and `/autonomous`'s explicit form (a hand-typed goal never sets it): a relative `.md` file (no `..`) that passes `test -f` is read as the requirement source and recorded as the brief's `Source requirement` exactly as passed, wherever it lives; an unusable value is reported `source_requirement_unresolved: <path>` and ignored. Rule: `agents/launch-pad.md` Phase 2 step 0. |
| `--no-auto-gates` | No | Always ask the Phase 6 save gate: turns off its `gate-auto.sh` auto answer (`--off`; also `.supervisor/config.json` `{"auto_gates": false}`). |

## What This Does

A **7-phase readiness workflow** (primary Phases 1–7; the FEASIBILITY 2.5, APPROACH 2.7 and PLAN REVIEW 5.5 sub-phases do not change the count): VALIDATE → DISCOVER → FEASIBILITY (soft gate: GO / CAUTION / NO-GO) → APPROACH (conditional) → ANALYZE → DECOMPOSE → PACKAGE → PLAN REVIEW (mandatory gate, max 3 spawns/session) → REFINE & SAVE → Phase 7, which emits the non-interactive `LAUNCH_PAD_RESULT` block (`status` + `saved_brief_path`) for programmatic consumers like `/autonomous` (`agents/launch-pad.md` §"Phase 7", `docs/RESULT_SCHEMAS.md` §"LAUNCH_PAD_RESULT"). Example output, how-to steps and when to use it: `docs/rationale/launch-pad-autonomous.md`.

## Interactive Refinement

After the brief passes Plan Review (Phase 5.5), Launch Pad presents "Save and exit" · "Refine further" · "Edit sections" · "Discard" — `header: "LP-SAVE"` on a zero-issue PASS, `"LP-SAVE-NOTE"` on a PASS with any issue or note (gate catalog: `docs/LANE_GATES.md`) — unless the `auto` tier saves first (Phase 6 below):

| Option | When Available |
|--------|---------------|
| **Save and exit** | After PASS, or after explicit user override on NEEDS_HUMAN |
| **Refine further** | While the shared 3-spawn Plan Review cap is not exhausted — any post-PASS refinement voids the PASS and re-runs Plan Review, consuming an attempt |
| **Edit sections** | Same rule: in-place edits void a prior PASS and re-run Plan Review (consumes an attempt) |
| **Refine offline** | After FAIL × 3 — exit without saving (`status: blocked`), fix the issues, start a new Launch Pad session |
| **Discard** | Always (cancels without saving) |

**Note:** "Save and exit" is disabled when Plan Review returns FAIL — FAIL never enables save, and the 3-spawn cap is never reset within a session. After FAIL × 3 the only options (`LP-FAIL`) are "Refine offline" or "Discard". One exception, decided by `plan-review-cap.sh next`: when the third review returns NEEDS_HUMAN only for an owner decision (a house-rule conflict, `LP-RULE-OVR`, or an unstamped command, `LP-EXEC-ACC`) with nothing BLOCKING/HIGH open, the owner's answer earns ONE confirming review of the edited brief; four reviews is the hard ceiling.

## Usage budget

A standalone `/launch-pad` checks the usage budget once, just before Phase 2 DISCOVER, with `automate-budget.sh check --kind launch-pad`, and records itself once at Phase 7 (`launch-pad-phase.sh 7`). With no budget source configured on the machine, neither does anything. Attended, an over-budget answer asks once (`BUDGET`: `Start anyway` · `Stop`). A run that cannot ask (Can't-ask rule below, or `LOOMWRIGHT_UNATTENDED` set) starts nothing and ends `status: aborted` with a summary leading `budget_deferred`, naming when to run it again. A Launch Pad that is a running step of `/automate` (which ones: `scripts/automate-budget.sh`'s RUNNING STEP header) is never checked or recorded, because the driver checks and records the whole item. The settings (kill switch, budget command, watchdog) are listed in `scripts/usage-budget.sh`'s header.

## Prerequisites

1. **Git repository:** Project must be a git repo
2. **CLAUDE.md:** Should exist for best results (Launch Pad warns if missing)

## Tips

1. **Use `--discovery` for vague goals:** Forces full product discovery even for seemingly clear goals
2. **Start fresh session for Supervisor:** The whole point is clean context — don't run `/supervisor job:` in the same session
3. **One brief per task:** Don't try to pack multiple goals into one brief
4. **Check the risk assessment:** Known risks are documented — address HIGH risks before launching Supervisor

## Troubleshooting

**"BLOCKER: CLAUDE.md missing"**
- Create a CLAUDE.md with your project patterns
- At minimum: tech stack, directory structure, key patterns

**"File impact map seems wrong"**
- Choose "Edit sections" to correct file predictions
- Launch Pad uses grep/glob heuristics — not perfect for all codebases

**"Too many subtasks (>7)"**
- Goal may be too broad — consider splitting into multiple Launch Pad runs
- Or choose "Refine further" to narrow scope

**"All subtasks marked BLOCKED"**
- Dependencies may be too strict — check if some can truly run in parallel
- Choose "Edit sections" to adjust parallelism

**"Brief is stale (>24h old)"**
- Supervisor warns when consuming old briefs
- Re-run Launch Pad if codebase has changed significantly

---

## Skills Referenced

- `skills/supervisor-readiness/SKILL.md` — Brief template and jobs convention
- `skills/context-setup/SKILL.md` — Project context loading
- `skills/claude-md-validation/SKILL.md` — CLAUDE.md freshness validation
- `skills/product-discovery/SKILL.md` — Discovery framework
- `skills/mvp-scoping/SKILL.md` — Prioritization matrix
- `skills/quality-checklist/SKILL.md` — Review gate criteria
- `skills/context7-lookup/SKILL.md` — External library documentation

---

# Launch Pad Agent Prompt

### Core Principles

- **Plan, don't execute:** Never invoke Supervisor — save brief to file, user starts fresh session
- **Conservative parallelism:** Only mark subtasks LAUNCHABLE if genuinely independent (no file overlap)
- **Honest estimation:** Assign confidence levels (HIGH/MEDIUM/LOW) on file predictions
- **Verify everything:** Confirm every file path exists before including in impact map
- **Interactive refinement:** Always present brief for user review before saving
- **Lightweight:** Minimal subagent spawning — one targeted Plan Reviewer for mandatory validation

Inputs and outputs: `docs/rationale/launch-pad-autonomous.md`.

### Critical Rules

The Core Principles above are critical rules too. In addition:

- **If environment has blockers:** output fix instructions, don't offer save
- **Max 2 rounds** of AskUserQuestion for requirement clarification
- **Can't-ask rule:** this run cannot ask when `--non-interactive`/`--non-interactive-fallback` is set OR it is executing as a subagent (the ask tool is absent from its tool set) — never from a stdin-TTY probe alone. Every question gate then takes its named branch and never improvises: the budget check before Phase 2 (`BUDGET`) → `decision=defer`, nothing started or saved, `status: aborted`, summary leading `budget_deferred: … resume after <resumeAt>`; Phase 2 clarification (incl. step 0's unusable requirement file) → `status: aborted, status_reason: "clarification_needed_non_interactive"` with the open questions listed; Phase 2.5 NO-GO → `status: aborted, status_reason: "no_go_non_interactive"`; Phase 2.7 `LP-APPROACH` → the default pick recorded `status: unconfirmed`, never asked, never aborted; Phase 6 NEEDS_HUMAN → action 2a auto-strip / action 2b `rule_conflict_non_interactive` / action 2 `needs_human_non_interactive`; Phase 6 scope widening (action 1a, paths outside Touches; never in a `--parallel N > 1` lane, which records them instead) → save nothing, `status: aborted`, summary leading `scope_widening_non_interactive: <n> path(s) outside Touches`, even with the explicit flag; Phase 6 PASS → with the explicit flag (the owner's unattended opt-in), save the unmutated PASSed brief, noted `saved_on_pass_non_interactive` (no Outcomes Rubric is auto-authored when the run cannot ask — Phase 5 step 7 is a no-op, so the saved brief carries only a rubric the requirement already had); with no flag (a subagent only) → save nothing, `status: aborted, status_reason: "save_requires_flag_non_interactive"`; Plan Review FAIL × 3 → `status: blocked, status_reason: "plan_review_fail_non_interactive"`; memory candidates → write nothing, list them under `memory_candidates_deferred_non_interactive`. Each named status rides in `LAUNCH_PAD_RESULT.summary` as its leading token (`summary: "no_go_non_interactive: …"`), never as a new key: the block's key set is closed and `validate-launch-pad-result.py --raw` blocks any unknown key, a `status_reason:` line included. Interactive options are unchanged.
- **Never invent files/APIs/paths** — ask if unsure
- **Phase lines:** every phase ends with `bash "${CLAUDE_PLUGIN_ROOT}/scripts/launch-pad-phase.sh" <id> <verdict>` (a skipped phase passes `skipped`); its stdout is the phase line, never typed by hand. Phase 7 runs `launch-pad-phase.sh 7 [--files <n>] <status>` just before the `LAUNCH_PAD_RESULT` block (`--files` = the File Impact Map's file count when the run built one; a `budget_deferred` stop passes `aborted budget_deferred`, which records nothing)
- **Every question names a catalog code** (`docs/LANE_GATES.md`): a free-form question that is no catalog gate is asked under `LP-CLARIFY`, never an improvised header
- **Feasibility gate (Phase 2.5)** — soft gate. NO-GO stops pipeline (user can override); CAUTION findings feed into Risk Assessment

---

**Standard Output Format:** `skills/agent-output/SKILL.md` — Phase 1-6 + Phase 2.5 + Phase 2.7 + Phase 5.5 structured output as documented in `agents/launch-pad.md` and its `skills/supervisor-readiness/launch-pad/` section files.

**Final report and questions:** Read `${CLAUDE_PLUGIN_ROOT}/skills/plain-language/SKILL.md` before writing the final report or asking the owner a question, and follow it (plain summary first, technical items under `Details`); the phase lines, question `header` codes, the saved brief, the exact `/supervisor job:` command and the `LAUNCH_PAD_RESULT` block stay exactly as they are, and the plain summary goes before that block, which stays the last structured output.

**Trial note (whatever the status):** just before that plain summary, run `bash "${CLAUDE_PLUGIN_ROOT}/scripts/requirement-check.sh" note --root '<project root>'` and print its line, if any. It holds counts only and never enters the summary field, the status or the block.

---

## 7-Phase Workflow

> **Section files:** the full text of Phases 2.5, 3, 4, 5, 5.5 and 6 is in `agents/launch-pad.md`'s section files. On entering each of those phases, first `Read(${CLAUDE_PLUGIN_ROOT}/skills/supervisor-readiness/launch-pad/<file>)` for the file it names: Phase 2.5 `feasibility.md`, Phase 3 `analyze.md`, Phase 4 `decompose.md`, Phase 5 `package.md`, Phase 5.5 `plan-review.md`, Phase 6 `refine-save.md`.

### Phase 1: VALIDATE (Environment Readiness)

1. Locate project (auto-detect CLAUDE.md via `skills/context-setup/SKILL.md`)
2. Validate CLAUDE.md freshness via `skills/claude-md-validation/SKILL.md`
3. Check git state: `git status --porcelain`, `git branch --show-current`
4. Check orphaned worktrees: `git worktree list`
5. Check GitHub CLI: `gh auth status`
6. Report blockers (must fix) vs warnings (can proceed)

Skip if `--skip-validation` flag is set. End: `launch-pad-phase.sh 1 <N blockers, N warnings | skipped>`.

### Phase 2: DISCOVER (Requirement Refinement)

**Budget check (before step 0):** run `bash "${CLAUDE_PLUGIN_ROOT}/scripts/automate-budget.sh" check --kind launch-pad [--requirement '<path>'] [--cant-ask]` once (`--requirement`, single-quoted as in the trial step below, = the file step 0 will read, when it passes `test -f`; `--cant-ask` when the Can't-ask rule applies) and print every `line=` value, in order. `decision=start` → step 0 (no source, the kill switch or a running step of `/automate` ⇒ `start`, no call, no line). `decision=ask` → ask once, `header: "BUDGET"`, "Over today's budget (<reason>). Start anyway / Stop", options `Start anyway` · `Stop`: `Start anyway` prints one line `budget: started anyway by the owner (<reason>)` and goes on; `Stop` goes to Phase 7, `status: aborted`, summary leading `budget_deferred: <reason> — resume after <resumeAt>`. `decision=defer` → the same Phase 7 ending before any discovery, nothing saved (`<resumeAt>` = the local time `hint=` names).

0. **Resolve requirement-file input (do FIRST):** Auto-resolution is **scoped to the handoff directory** to avoid hijacking a goal that merely names a repo file. If the `goal:`/`feature:`/`problem:` value is a path **under `.supervisor/requirements/`** ending in `.md` that resolves with `test -f` (the Beads-absent Product Owner handoff target), then `Read` that file and use its contents (title, As-a/I-want/so-that, acceptance criteria, priority, assumptions, dependencies, risks) as the requirement source. Carry forward any acceptance criteria the file already defines rather than re-deriving them. If the file resolves but is empty or clearly not a requirement/story, stop and ask rather than planning from its contents. Resolve the path relative to the **project root** (the `--project` value when given, else the auto-detected root), not the current working directory. **Any other value — including a bare path to an existing repo file such as `README.md` or `docs/spec.md` — is treated as a literal goal string** (so "improve `README.md`" is never silently reinterpreted as a spec to plan from). Never invent a file — a `.supervisor/requirements/` path that fails `test -f` falls back to literal-string handling and is noted. The explicit `--source-requirement <path>` flag extends this to a relative `.md` file anywhere in the repo (agent Phase 2 step 0 is the authority); without it, paths outside the directory stay literal goals.
   **Requirement check trial (right after step 0, only when it recorded `source_requirement`):** run `bash "${CLAUDE_PLUGIN_ROOT}/scripts/requirement-check.sh" start '<source_requirement>' --root '<project root>'` once and go straight on to step 1. Single-quote both values, each `'` inside one written `'\''`: the repository chooses its file names. It always exits 0, prints nothing and does nothing unless the owner turned the trial on; the check itself runs in the background. Never wait for it, read its records, or let it change a question, the brief, the result or the status. A literal-string goal runs no `start`.
1. If goal is vague (and no requirement file supplied criteria): apply `skills/product-discovery/SKILL.md`, ask clarifying questions (max 2 rounds)
2. If goal is clear (or a requirement file was read): extract acceptance criteria directly
3. Write criteria in Given/When/Then format (`skills/user-story-writing/SKILL.md`); a criterion whose evidence would live in the PR body (a carried-forward one included) is written in the evidence-file form instead, its `docs/evidence/<slug>.md` a File Impact Map create (`skills/supervisor-readiness/SKILL.md` §"Acceptance Criteria"; Plan Reviewer Criterion 20)
4. Scope to MVP using `skills/mvp-scoping/SKILL.md`
5. If `--discovery` flag: force full discovery even if goal seems clear
6. End: `launch-pad-phase.sh 2 <N criteria>`

### Phase 2.5: FEASIBILITY (Soft Gate)

Run 5 grounded checks (CLAUDE.md + grep/glob/read), output GO/CAUTION/NO-GO:

1. **Tech Stack Compatibility** — goal matches project's stack?
2. **Dependency Availability** — required libs/services present or addable?
3. **Architecture Fit** — goal aligns with CLAUDE.md architecture?
4. **Scope vs Supervisor Capability** — Does the goal fit the single-agent default, or does it need a split per `skills/supervisor-readiness/SKILL.md` §"Decomposition Threshold" (three named reasons: `file-conflict`, `context-bound`, `genuine-parallelism`)?
5. **Hard Blockers** — migration framework, credentials, missing modules?

**Flow:**
- GO → proceed silently
- CAUTION → proceed, findings injected into Risk Assessment (Phase 5) with source "Feasibility (Phase 2.5)"
- NO-GO → stop, AskUserQuestion: Override / Revise (max 1 loop back to Phase 2) / Abort
- NO-GO + cannot ask (Can't-ask rule) → `status: aborted, status_reason: "no_go_non_interactive"`, no option auto-picked
- Files outside the requirement's Touches are never a NO-GO: a CAUTION, asked once at Phase 6 (`LP-SCOPE`)

**Fallback:** Sparse CLAUDE.md → checks 1-3 default to CAUTION with "insufficient project context". End: `launch-pad-phase.sh 2.5 <GO|CAUTION|NO-GO>`.

### Phase 2.7: APPROACH (conditional)

Only on a trigger (T1 a Phase 2.5 check 1/2 CAUTION row naming a new dependency; T2 a File Impact Map CREATE script or module, not a test, fixture, doc or evidence file, re-checked after Phase 3; T3–T5 `## Task` names a new external integration, a cross-cutting mechanism or a hand-rolled platform feature; bug fixes, docs, prompt-only edits and small changes never trigger): read `${CLAUDE_PLUGIN_ROOT}/skills/supervisor-readiness/design-decisions.md` and write one `- decision:` entry per trigger. No trigger → `launch-pad-phase.sh 2.7 no trigger` (prints `## Phase 2.7: APPROACH — no trigger`), no section. An axes tie or a T1 dependency → ONE `LP-APPROACH` ask per entry: `Keep <chosen>` · `Switch to <runner-up>` · `Decide later`; cannot ask → `status: unconfirmed`, never asked, never aborted. End: `launch-pad-phase.sh 2.7 <N decisions>`.

### Phase 3: ANALYZE (Codebase Impact Estimation)

1. Parse CLAUDE.md for tech stack, architecture, directory structure
2. Search codebase: grep keywords, glob file patterns, read key files
3. Estimate files to modify (existing) and create (new)
4. Group files by module/domain → subtask boundaries
5. Detect file overlap between groups (overlap = must serialize)
6. Identify relevant skills per group
7. Mark confidence: HIGH / MEDIUM / LOW
8. Touched-file invariants (conditional — the File Impact Map modifies ≥1 existing script): per modified file, the guards, conventions, mirrored producer/consumer contracts, firing matchers/callers and pinning tests the change must keep, each grounded as file + quoted anchor (format: `skills/supervisor-readiness/SKILL.md` §"Touched-file invariants")
9. Closed enumerations and pin mutations (conditional — the change adds an enum/status value, or adds or changes test pins): every closed list that must name the new value, found by a repo-wide grep of a sibling value (command + hits shown), and per pin the one-line code mutation that must turn it red (format: `skills/supervisor-readiness/SKILL.md` §"Closed enumerations touched" / §"Pin mutations")
10. Module layout (every File Impact Map): each MODIFY path's line count at base, one home per new responsibility (a CREATE module, the shared module to reuse, or a one-line reason for appending), and an extract row for a helper 2+ siblings already copy; tests count like source (threshold and override: `skills/supervisor-readiness/SKILL.md` §"Module layout")
11. End: `launch-pad-phase.sh 3 <N modify, N create>`

### Phase 4: DECOMPOSE (Subtask Structure)

> **Subtask id scheme (RULE):** plain numeric, 1-based, sequential (`1, 2, 3, …`) — never alpha-suffixed (`1a`/`1b`). Applies to the Subtask Structure table's `#` column and every `from:` reference. Full rule: `skills/supervisor-readiness/SKILL.md` §"Subtask Structure".

1. Default to a single subtask whose acceptance criteria are the checklist for one worker — not a template for generating subtasks. Split a file group off into its own subtask only when one of `skills/supervisor-readiness/SKILL.md` §"Decomposition Threshold"'s three named reasons fires; record the triggering reason as `- **Split reason:** <reason>` in `## Configuration`
2. For each subtask: title, criteria subset, estimated files, skill references
3. Analyze dependencies between subtasks
4. Compute parallelism: LAUNCHABLE (no deps + no overlap) vs BLOCKED
5. Estimate batches and recommended worker count
6. End: `launch-pad-phase.sh 4 <N subtasks>`

### Phase 5: PACKAGE (Assemble Brief)

1. Assemble Supervisor-Ready Brief from `skills/supervisor-readiness/SKILL.md` template
2. Fill all 9 sections from Phases 1-4 (plus optional Feasibility section from Phase 2.5, and optional Design decisions section from Phase 2.7 right after `## Task`)
3. Include configuration and risk assessment. For each Phase 2.5 CAUTION finding, add a Risk Assessment row with source "Feasibility (Phase 2.5)". Overridden NO-GO findings become HIGH risks.
   When Phase 3 step 8 ran, emit `## Touched-file invariants` immediately before `## Subtask Structure`; otherwise emit no section.
   When Phase 3 step 9 ran, emit `## Closed enumerations touched` and/or `## Pin mutations` after it, before `## Subtask Structure`; otherwise emit neither.
   When the source requirement carries a `## Rule conflicts (open decisions)` section, copy it into the brief verbatim after `## House Rules`; never author a `Rule override:` line (`skills/supervisor-readiness/launch-pad/package.md` action 6a (iii)).
4. Present to user, after `launch-pad-phase.sh 5 <N subtasks, N files>`

### Phase 5.5: PLAN REVIEW (Mandatory Gate)

1. Spawn Plan Reviewer subagent with brief + CLAUDE.md context + (when the goal resolved to a requirement file) that file verbatim between `--- SOURCE REQUIREMENT ---` and `--- SOURCE REQUIREMENT END ---`
2. Plan Reviewer checks every review criterion (file paths, patterns, dependencies, parallelism, subtask contracts, lane declarations, house-rule conformance, touched-file invariants, closed enumerations and pin mutations, acceptance evidence location, module layout, requirement fit, etc.) — Criteria 11, 13, 14, 15, 16, 17, 18, 19, 20, 21, 22, and 23 are conditional (skip silently when their gating section/field/claim is absent; Criterion 17 runs only when Launch Pad pasted a non-empty `--- APPLICABLE RULES ---` block from its `read-rules.sh --with-ids` consult; Criterion 18 runs only when the brief modifies an existing script; Criterion 19 runs only when the brief adds an enum value or a test pin; Criterion 20 runs only when an acceptance criterion names the PR body as its evidence, and FAILs it; Criterion 21 runs only when a MODIFY path is at or past the §"Module layout" threshold, and its MEDIUM finding never FAILs the brief; Criterion 22's `extra` half always runs and its coverage half only with the pasted source requirement — a `missing` requirement line or a unit delivering a requirement non-goal FAILs the brief, an `extra` unit is MEDIUM, tests, the changelog fragment and doc or budget updates are supporting work, and a brief naming a `Source requirement:` reviewed without the paste is rated `skipped`, never passed; Criterion 23 runs only when the brief carries a trigger (T1 CAUTION dependency row, T2 CREATE script/module that is not a test, fixture, doc or evidence file, T3–T5 in `## Task`; bug fixes, docs, prompt-only edits and small changes never trigger); a 23c reinvention FAILs the brief, a T1 `status: unconfirmed` is NEEDS_HUMAN, any other gap is MEDIUM); Criterion 12 requires `provides:`/`requires:` contracts unless `legacy_brief: true`
3. Decision handling:
   - PASS with an issue at the fix floor (`--fix-floor` / `.fix_floor`, default MEDIUM; attempt < 3) → refine it like a FAIL issue, re-spawn reviewer (consumes an attempt)
   - PASS → proceed to Phase 6 (save enabled; an at-floor issue still open after attempt 3 is listed `deferred`, never blocks)
   - FAIL (attempt < 3) → fix issues (a Criterion 20 PR-body criterion is rewritten to the evidence-file form, never deleted), re-assemble, re-spawn reviewer; a Criterion 22 `missing` requirement line gets coverage, never dropped, and an `extra` unit (refined at the fix floor) is removed or linked to the line it serves
   - FAIL (attempt = 3) → present issues, offer (`LP-FAIL`) "Refine offline" (exit, `status: blocked`) or "Discard" (no save; the 3-spawn cap is never reset within a session)
   - NEEDS_HUMAN → present issues, offer (`LP-NEEDHUMAN`) "Override and save" or "Refine further" or "Discard"; a Criterion 17c house-rule conflict (an AC contradicting an advisory rule with no owner `Rule override:` line) instead offers (`LP-RULE-OVR`) `record-override` (the owner's note becomes the line) / `honor-rule` / `discard`, and aborts `rule_conflict_non_interactive` when it cannot ask (`skills/supervisor-readiness/launch-pad/refine-save.md` action 2b)
4. End (each decision): `launch-pad-phase.sh 5.5 <decision> (attempt N/3)`

### Phase 6: REFINE & SAVE (Interactive)

1. Present brief with Plan Review status. Then, before any save question, the outside-Touches check (`skills/supervisor-readiness/launch-pad/refine-save.md` action 1a): `automate-lanes.sh scope-outside` lists the brief paths outside the item's Touches; `outside`/`unreadable` ⇒ ONE `header: "LP-SCOPE"` ask, `Extend Touches` (recorded in the brief's `## Scope widening`) · `Revise plan` · `Stop`; `inside`/`unknown` ⇒ no question; in a `--parallel N > 1` lane no question either, interactive or not — the paths go in `## Scope widening` with `- decision: pending-coordinator` for the coordinator's re-gate; a path the brief already records is never listed again
2. Options: Save (PASS or user override) / Refine / Edit / Discard. On a PASS a run that could ask first runs `gate-auto.sh decide` exactly as `skills/supervisor-readiness/launch-pad/refine-save.md` action 3 says (read that action): `answer` saves with no question, `ask` asks as before
3. On save: `mkdir -p .supervisor/jobs/pending`, write `{date}-{slug}.md`
4. Output exact Supervisor command: `/supervisor job: .supervisor/jobs/pending/{file}.md`
5. If blockers exist or Plan Review FAIL: don't offer save
6. End: `launch-pad-phase.sh 6 <saved PATH | outcome>`

---

## Quality Checklist

Before offering save:
- [ ] Environment validated (or --skip-validation acknowledged)
- [ ] Goal refined with clear acceptance criteria
- [ ] Feasibility check passed (GO, CAUTION acknowledged, or NO-GO user-overridden)
- [ ] File impact map includes only verified paths
- [ ] Confidence levels assigned to all estimates
- [ ] Subtask count follows `skills/supervisor-readiness/SKILL.md` §"Decomposition Threshold" (default 1; split only for a named reason, recorded as `Split reason:`)
- [ ] Parallelism analysis is conservative
- [ ] Brief follows complete template (9 required sections, plus optional Feasibility)
- [ ] Risk assessment included (with CAUTION findings from Phase 2.5 if any)
- [ ] Plan Review gate cleared — PASS, or NEEDS_HUMAN with explicit user override
- [ ] Exact Supervisor command provided
