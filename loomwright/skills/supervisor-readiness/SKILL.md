---
name: supervisor-readiness
description: Pre-flight checklist, Supervisor-Ready Brief format, jobs folder convention, and failure prevention. Use before launching autonomous workflows or when diagnosing Supervisor failures.
allowed-tools: [Read, Bash]
version: "1.7.0"
lastUpdated: "2026-10-09"
---

# Supervisor Readiness Skill

Pre-flight validation, Supervisor-Ready Brief format, and jobs folder convention for autonomous workflow execution. Ensures Supervisor starts with clean context and validated inputs.

## Quick Rules

- Run pre-flight checklist before every Supervisor launch (or use Launch Pad to automate it)
- Save briefs to `.supervisor/jobs/pending/` with `{YYYY-MM-DD}-{slug}.md` naming
- Brief must include all 9 required sections (Environment, Task, Acceptance Criteria, Subtask Structure, Parallelism Analysis, Skill References, Risk Assessment, Configuration, Handoff) — Supervisor skips Phases 0-2 when consuming a brief. The `## Feasibility` section is optional (Launch Pad v10.3+)
- Conservative parallelism: only mark LAUNCHABLE if zero file overlap AND zero dependencies
- Clean up consumed briefs after successful Supervisor completion

## When to Use This Skill

- Before launching `/supervisor` for complex tasks
- When Launch Pad prepares a Supervisor-Ready Brief
- When Supervisor fails and you need to diagnose why
- When resuming a failed Supervisor session
- When manually creating a brief without Launch Pad

## Pre-Flight Checklist

Run these 8 checks before launching Supervisor:

| # | Check | How to Verify | Blocker? |
|---|-------|---------------|----------|
| 1 | CLAUDE.md exists | `ls CLAUDE.md` | YES — Supervisor needs project context |
| 2 | CLAUDE.md is fresh | Compare patterns vs actual code (see `skills/claude-md-validation/SKILL.md`) | WARNING — stale patterns cause wrong decisions |
| 3 | Git state is clean | `git status --porcelain` (empty = clean) | WARNING — dirty state risks lost work |
| 4 | On expected branch | `git branch --show-current` | WARNING — wrong branch = wrong base |
| 5 | No orphaned worktrees | `git worktree list` (only main entry) | WARNING — orphans block new worktrees |
| 6 | GitHub CLI authenticated | `gh auth status` | WARNING — PR creation will fail |
| 7 | `.supervisor/` writable | `mkdir -p .supervisor/jobs/pending` | YES — Supervisor needs state directory |
| 8 | Disk space adequate | `df -h .` (>1GB free) | YES — worktrees need space |

**Decision:**
- 0 blockers + 0 warnings → Ready to launch
- 0 blockers + N warnings → Ready with caveats (list them)
- Any blockers → NOT ready (provide fix instructions)

## Jobs Folder Convention

### Location

```
{project}/
├── .supervisor/
│   ├── state.md              # Active session state
│   ├── history/              # Completed session summaries
│   └── jobs/                 # Supervisor-Ready Briefs (lifecycle folders)
│       ├── pending/          # awaiting Supervisor pickup
│       │   ├── 2026-02-07-jwt-auth.md
│       │   └── 2026-02-08-dark-mode.md
│       ├── in-progress/      # picked up by an active session
│       ├── done/             # completed successfully
│       └── failed/           # unrecoverable failures
```

### Naming Convention

```
{YYYY-MM-DD}-{slug}.md
```

- **Date:** ISO format, date the brief was created
- **Slug:** Lowercase, hyphens, max 40 characters, derived from goal
- **Examples:**
  - `2026-02-08-jwt-auth.md`
  - `2026-02-08-fix-mobile-login.md`
  - `2026-02-08-add-order-history.md`

### Creation

```bash
# Create jobs directory (idempotent)
mkdir -p .supervisor/jobs/pending

# Write brief
# (Launch Pad handles this automatically)
```

### Consumption

When Supervisor receives `job: .supervisor/jobs/pending/{file}.md`:
1. Read the brief file (and move it to `.supervisor/jobs/in-progress/` on pickup)
2. Skip Phase 0 (INIT) environment validation — already done by Launch Pad
3. Skip Phase 1 (ACQUIRE) requirement refinement — criteria already defined
4. Pre-populate Phase 2 (PLAN) with subtask hints and parallelism analysis
5. Begin Phase 3 (EXECUTE) with enriched context — planning phases are pre-answered by the brief

### Cleanup

After Supervisor completes successfully:
- Brief file is moved to `.supervisor/jobs/done/` (or `failed/` on unrecoverable errors) by the Supervisor's completion tail and remains there for reference
- Supervisor does NOT delete the brief
- User can manually clean up old consumed briefs:
  ```bash
  # Remove consumed briefs older than 30 days (never touch pending/)
  find .supervisor/jobs/done .supervisor/jobs/failed -name "*.md" -mtime +30 -delete 2>/dev/null
  ```

### Gitignore

`.supervisor/` must stay ignored (a bare line, or `/setup memory`'s managed block). Supervisor adds the bare line only when git does not already ignore the directory's contents:
```
# .gitignore
.supervisor/
```
With `/setup memory` on, leave its managed block as it is: it ignores the contents (`.supervisor/*`) and re-includes `.supervisor/memory/`, and a bare `.supervisor/` line below it re-ignores the memory store.

## Supervisor-Ready Brief Template

**Home-path rule (scrub-safe briefs):** An absolute home path — `/Users/<x>/` or `/home/<x>/`, in any letter case, at the start of a line or after any character other than a letter, digit, `_` or `-` (so `--state-dir /Users/<x>/…`, `"/home/<x>/`, `file:///Users/<x>/` and `C:/Users/<x>/` all count) — ANYWHERE in a brief, not only on the `Project:` line (the scrub reads the whole file), trips the `meta-sync.sh` `home_path` scrub and blocks the lane's whole trail push, so write `Project:` home-relative (`~/...` when the checkout is under `$HOME`, else the repo directory name) and write every home path with a placeholder (`/Users/<name>/` — the angle brackets fall outside the scrub's `[A-Za-z0-9._-]` name class, which is what keeps a placeholder from matching). An API route's `/users/<id>/` segment that follows another path segment (`/api/users/42/`) is not a home path and does not trip it. (In branch mode the push fails CLOSED with exit 2, so the lane's done brief, requirement stamp, run file and ledger line all miss the metadata branch, not just the brief.)

```markdown
# Supervisor Job: {goal}

## Environment
- **Project:** {home-relative path — `~/...` when the checkout is under `$HOME`, else the repo directory name; never an absolute home path (home-path rule above)}
- **CLAUDE.md:** ✓ Found ({fresh|stale})
- **Git:** {clean|dirty} ({N} files), branch: {branch}
- **GitHub CLI:** ✓ Authenticated | ⚠ Not authenticated
- **Blockers:** {count} | **Warnings:** {count}
- **Source requirement:** {repo-root-relative path to the requirement `.md` this brief was planned from (a `.supervisor/requirements/` file, or the path `--source-requirement` named) — OPTIONAL; emitted only when Launch Pad resolved a requirement file at Phase 2 step 0, omitted entirely otherwise}
- **Base commit:** {sha — full commit SHA the brief was planned against, unconditional}
- **Shared local services:** {bounded, single-line description of the host project's `## Shared local services` CLAUDE.md section — fences stripped, ≤10 non-empty lines, `(truncated)` if more existed, joined by ` · ` — OPTIONAL, omitted entirely when the host CLAUDE.md has no matching section}

## Feasibility (optional — Launch Pad v10.3+)

| # | Check | Verdict | Detail |
|---|-------|---------|--------|
| 1 | Tech Stack Compatibility | {GO/CAUTION/NO-GO} | {explanation} |
| 2 | Dependency Availability | {GO/CAUTION/NO-GO} | {explanation} |
| 3 | Architecture Fit | {GO/CAUTION/NO-GO} | {explanation} |
| 4 | Scope vs Supervisor Capability | {GO/CAUTION/NO-GO} | {explanation} |
| 5 | Hard Blockers | {GO/CAUTION/NO-GO} | {explanation} |

**Overall Verdict:** {GO | CAUTION | NO-GO (user override)}

## Task
**Goal:** {refined goal statement — one clear sentence}

**Problem Statement:**
{who} needs {what} because {why}.
Currently, {current state}. This causes {pain/cost}.
Success looks like {measurable outcome}.

## Design decisions
> Optional: Launch Pad Phase 2.7, only on a trigger (`design-decisions.md` in this skill dir).
- decision: {what had to be chosen}
  chosen: {the way picked}
  rejected: <way> — <why>
  evidence: {grep, doc or search result}
  revisit when: {condition}
  status: confirmed | unconfirmed

## Acceptance Criteria
- [ ] Given {precondition}, when {action}, then {outcome}
- [ ] Given {precondition}, when {action}, then {outcome}
- [ ] ...

**Evidence rule (Launch Pad Phase 2 action 3; Plan Reviewer Criterion 20):** a criterion's evidence lives in the diff, never only in the PR body. FINALIZE writes the PR body before Phase 4.5, and no fix task can edit it, so a criterion only the body can satisfy fails every heal round. Write it as "then a committed evidence file `docs/evidence/<slug>.md` contains {the commands, values or rejected alternatives}, and the PR body links to it": Markdown, never `*.log` (`*.log` is commonly gitignored, so `git add` would skip it), and a File Impact Map create. FINALIZE lists each such file in the PR body's `## Evidence` section (`skills/async-orchestration/finalize.md` §"PR Body Template"). A Running system `## Validation` step follows the same rule: its fenced output goes in the step's committed `docs/evidence/<slug>.md` with the declared line `Verdict: PASS for <item-stem> Validation <n>` (column 0, outside any fence; `<item-stem>` the item file's name without `.md`, `<n>` the step's number) above that output with no other `Verdict:` line between, which the `/automate` validation gate reads when the PR adds or changes that file. A step that runs a sub-package (one top-level directory, e.g. `selvedge/`) may put that file in the package's own `<pkg>/docs/evidence/<slug>.md` instead; the gate reads both, and no deeper path. An unlabelled `for Validation <n>` line counts only in a file the PR adds; another item's line never counts; same-stem items in two folders share a label.

## Outcomes Rubric (optional — v12.2.0+)

3-7 observable, testable assertion bullets the integrated PR diff must satisfy. Used by Supervisor Phase 4.5 (after Code Reviewer PASS) to spawn a Haiku grader that scores the PR against each item, emitting `rubric_score: N/M` in SUPERVISOR_RESULT.

**Authoring rules:**
- 3-7 bullets, no fewer no more
- Each bullet is a single, observable, testable assertion (not prose, not narrative)
- Each bullet should be evaluable from the PR diff alone (no external state, no manual steps)
- Phrase as positive assertions ("X is present", "Y references Z"), not aspirations ("X should be nice")
- The section is **optional**. Briefs without it work exactly as before — Supervisor emits `rubric_score: null`

**Positive example:**

```markdown
## Outcomes Rubric
- The new `JwtAuthGuard` class is exported from `src/auth/jwt.guard.ts` and decorated with `@Injectable()`.
- `auth.module.ts` registers `JwtAuthGuard` in its `providers` array.
- A spec file `src/auth/jwt.guard.spec.ts` exists and contains at least one `expect(...)` assertion.
- No line the diff adds contains `TODO`, `FIXME`, or `deferred`.
- No file outside `src/auth/` is modified.
```

### Auto-Authoring (multi-iteration)

This is the rubric's **producer** path. When `/autonomous` runs in **multi-iteration mode** AND the requirement file has **no `## Outcomes Rubric`** AND the run can ask (never under `--non-interactive-fallback`, where nobody could approve it — that run takes the no-rubric gate), the inlined Launch Pad auto-authors one (guarded step — see `agents/launch-pad.md` Phase 5).

- Authored bullets **derive from the brief's Acceptance Criteria plus the Phase 3 codebase analysis** (file impact map), and MUST obey the **Authoring rules** above (3-7 bullets, observable, **diff-checkable from the PR diff alone**, positive assertions). *(At plan-review time no diff exists yet, so Plan Reviewer applies "diff-checkable" as a phrasing/observability heuristic — see `agents/plan-reviewer.md` Criterion 3.)*
- **Human-gated:** the authored rubric appears in the assembled brief and is surfaced for approve/edit at Launch Pad Phase 6 — never blind-written. Plan Reviewer (Phase 5.5) validates the auto-authored *draft* against these rules. Per Launch Pad's standard Phase 6 mutation rule (`agents/launch-pad.md` Phase 6), if the human edits the rubric (or any section) the prior PASS is voided and Plan Review re-runs before save (consuming an attempt from the shared 3-spawn cap) — so human edits re-enter validation rather than bypassing it; only an unedited approve-as-is skips a re-review.
- **Partly non-diff-checkable outcomes:** if some outcomes are non-diff-checkable (e.g. visual) but **3 or more diff-checkable bullets** remain, author the rubric from that diff-checkable subset and document the excluded outcomes as a prose note — do NOT pad the rubric with non-checkable bullets.
- **Degenerate-rubric fallback:** if **fewer than 3** diff-checkable bullets can be derived at all, do NOT emit a rubric — fall back to the autonomous loop's existing no-rubric gate rather than emitting a weak/degenerate rubric.
- **Freeze:** once approved, the rubric is persisted back into the requirement body by the autonomous loop (see `skills/autonomous-loop/SKILL.md`) so every later iteration scores against the same yardstick.

## Executable Acceptance (optional — System Twin / M2b, v14.19.0+)

A list of project-declared **executable acceptance checks** the run must satisfy. Used by Supervisor Phase 4.5 (after the Code Reviewer loop) — `scripts/run-ground-truth.sh` resolves this section and runs each check, folding the result into the **advisory** `ground_truth` signal on `SUPERVISOR_RESULT`. It never changes `heal_decision` and never blocks the PR. The section is **optional**; briefs without it work exactly as before (`ground_truth.status: skipped`). Each `- ` bullet is one of:

- `corpus-task: <id>` — runs `scripts/eval-corpus/<id>/check.sh` (sandbox-constrained: `<id>` is a single path segment that cannot escape `eval-corpus/`). **One of the two kinds a machine-authored brief may emit** (with `rule:`). `<id>` references a **plugin-bundled** corpus task (resolved against the plugin's own `scripts/eval-corpus/`, e.g. `version-consistent`), NOT a path in the user's project — so outside this plugin's own repo a machine-authored brief will usually omit this section entirely (no matching bundled id exists).
- `verify: <criterion>` (alias `qa-executor: <criterion>`) — a criterion about what a user sees, checked by the Selvedge CLI: all of a run's `verify:` lines go into ONE Selvedge run, each line's result taken from its `verdict.json` (BLOCKED / NOT_VERIFIABLE → `unverified` with Selvedge's reason; no Selvedge CLI → `verify_plugin_absent`). Hashed into the stamp below but never gated by it, and it still runs under `--no-cmd` (a step plan has no shell).
- Any other `<word>:` prefix (`<word>:` then a blank or the line end, `<word>` = a letter, then letters, digits, `-` or `_`; e.g. the typo `verfy: …`) is the kind `unknown_kind`: never run, never hashed, recorded `unverified`, reason `unknown_kind`.
- `rule: <id>` — a house rule (`.agent/rules/`), resolved by DELEGATION to `scripts/rules-check.sh` (it carries no shell, so it is **machine-authorable**). Launch Pad emits one per applicable `must` rule with a non-`(none)` check (Phase 5 action 6a); Plan Reviewer Criterion 17 fails a brief that omits it. Never hashed into the stamp below; authorized only by the user-scope rules stamp. Per-check reasons: `docs/RESULT_SCHEMAS.md` §"`## Executable Acceptance`" (do not restate them here).
- `cmd: <shell>` (or a bare bullet with no `<word>:` prefix) — an arbitrary shell command run as `bash -c` with **full shell privileges** — but ONLY when the content-keyed stamp below is present and current; see "Content-keyed stamp gate" for the enforcement rule.

**Authoring rule (machine-authored-brief convention — trust boundary):**

- A **machine-authored** brief (Launch Pad, especially under `/autonomous`, where no human reviews the brief at Plan Review) **MUST NOT emit `cmd:` / bare-shell bullets.** Emit only `corpus-task:` and `rule:` bullets when executable acceptance can be derived at all — `rule:` does not relax the `cmd:` prohibition.
- `cmd:` bullets are reserved for **human authorship**, where the person editing the requirement/brief is the trust anchor and reviews the command themselves.
- Rationale: on the unattended/`--non-interactive` path Supervisor passes `run-ground-truth.sh --no-cmd`, so a machine-authored `cmd:` bullet would be skipped (`unverified`, reason `cmd_disabled`) and never run regardless of anything below. On every OTHER path (including a default, interactive `/autonomous` run) the content-keyed stamp gate below is what stops it — see that section. Plan Reviewer **Criterion 14** surfaces any `cmd:` bullet that appears in a brief and escalates to **NEEDS_HUMAN** when no valid stamp is present (this is now the shipped behavior, not a forward milestone).
- See `scripts/run-ground-truth.sh`, `docs/RESULT_SCHEMAS.md` §"`## Executable Acceptance`", and `docs/SPIKES/SYSTEM_TWIN_ROADMAP.md §7`.

**Content-keyed stamp gate (red-team-hardening item 05 — "cmd: valve by provenance"):**

A `cmd:`/bare bullet in this section executes at Phase 4.5 ONLY when the brief's `## Configuration` section carries a matching stamp:

```markdown
## Configuration
- **Workers:** 1
- **Executable Acceptance Approved:** sha256:3f9a2b… (64 hex chars)
```

The stamp is computed by `scripts/exec-acceptance-hash.sh <brief-path>`, which prints `sha256:<hex>` of the whitespace-normalized, newline-joined list of `cmd:`/bare and `verify:` (incl. `qa-executor:`) bullets (`corpus-task:`/`rule:`/`unknown_kind` excluded), or `none` when that filtered list is empty; a brief with no `qa-executor:` bullet and no unknown `<word>:` bullet (a prefix other than `cmd:`/`corpus-task:`/`rule:`/`verify:`) hashes exactly as before (a `verify:` bullet was already hashed whole as a bare line); a brief with either must be re-stamped (its `cmd:` bullets read `cmd_unapproved` until then). `run-ground-truth.sh` recomputes the SAME hash on every run (both scripts source one shared definition, `scripts/exec-acceptance-lib.sh`, so they cannot silently diverge) and compares it against the stamp:

- **Missing or stale stamp** (a `cmd:`/bare or `verify:` bullet was added/edited/removed after the stamp line was written, so the hashes no longer match) → the bullet is recorded `unverified`, reason `cmd_unapproved`, and does NOT execute.
- **Matching stamp** → the bullet executes exactly as documented above.
- **This gate applies ONLY to bullets sourced from this section** — it has no effect on `run-ground-truth.sh`'s `--check`/`--checks-file` CLI flags (a separate, human-typed invocation path).
- **`--no-cmd` always wins** — it disables `cmd:`/bare execution unconditionally, regardless of stamp validity.

To stamp a brief by hand: run `bash "${CLAUDE_PLUGIN_ROOT}/scripts/exec-acceptance-hash.sh" <brief-path>`, review the bullets it covers, and paste the printed `sha256:<hex>` value into the `## Configuration` line above. Launch Pad's Phase 6 does this for you interactively (`approve-and-stamp`) when Plan Reviewer's Criterion 14 flags an unstamped bullet — see `agents/launch-pad.md` Phase 6 action 2a.

**Example (machine-authored — `corpus-task:` only):**

```markdown
## Executable Acceptance
- corpus-task: version-consistent
```

**Plugin-self authoring convention (v14.21.0):** a machine-authored brief generated by Launch Pad **on this plugin's own repo** whose change touches the **plugin doc surface** SHOULD declare both doc-surface invariants. That surface is defined authoritatively by `scripts/check-doc-currency.sh`'s `FILES` list **plus** the count sources (`agents/`/`commands/`/`skills/` dirs, `hooks/hooks.json`, `plugin.json`/`marketplace.json`) — **do NOT maintain a separate enumerated copy here**, since restating it is exactly the count/version/restated-list and cross-reference precision drift this convention guards against. In practice the doc surface includes, but is not limited to, `agents/`, `commands/`, `skills/`, `docs/`, the `.claude-plugin/` manifests + `README.md`, `CLAUDE.md`, `README.md`, and `AGENT_GUIDELINES.md` (each directory subsumes its index/help files, e.g. `skills/SKILLS_INDEX.md`, `commands/agent-help.md`); when in doubt, if `check-doc-currency.sh` scans it, the brief touches the doc surface. This is the **doc-currency** surface — distinct from `code-reviewer.md`'s review-trigger taxonomy (which additionally covers `.supervisor/jobs/**`). Declare:

```markdown
## Executable Acceptance
- corpus-task: doc-currency-green
- corpus-task: version-consistent
```

so Supervisor Phase 4.5 `ground_truth` executes the doc-currency and version-consistency invariants (advisory) instead of `skipped`. Both ids are plugin-bundled under `scripts/eval-corpus/`; outside this repo they do not resolve, so non-plugin briefs omit them. See `agents/launch-pad.md` Phase 5.

## Touched-file invariants

> Grounded at base `{sha}`. Every worker re-checks the entries for the files in its lanes before hand-back.

- **`{path/of/modified-file}`** — keep: {guard / convention / fail-safe rule, quoting its anchor: `{literal from the file}`}; reuse: {the file's own helper or idiom the change must use instead of a new one}; mirror: {producer/consumer contract the change must match exactly, naming the other side's file and `{anchor}`}; fired by: {matchers/callers, for a hook or emitter}; pinned by: {test file + the `{literal}` it greps}.

**Authoring rules (Launch Pad Phase 3 action 11; Plan Reviewer Criterion 18):**
- **When:** required when the brief modifies ≥1 existing script (code, or a file a hook, CI step or test runs or pins). A brief that only creates files omits the section — no heading, no "none" line.
- **One bullet per modified file** (several files may share one bullet only when they share the same invariants). Cover: guards and fail-safe rules to keep (exit codes, `|| true`, closed key sets, locks), conventions to reuse (the file's own O(1)/tail/helper idioms), producer/consumer contracts to mirror exactly, which matchers/callers fire a hook or emitter, and tests that pin the file's text.
- **Grounded:** every entry names its file and quotes ≥1 anchor as a backticked literal that `grep -F` finds in that file (or in the pinning test the entry names). A bare `file:N` line number is not an anchor — it drifts.
- **Invariants, not instructions:** state what must still hold after the change; the subtask's own work stays in Acceptance Criteria.
- Other sections (`## Closed enumerations touched`, `## Pin mutations` below) sit beside this one as their own `## ` sections — never nested inside it.

## Closed enumerations touched

> Sibling grep at base `{sha}`: `grep -rnF '{sibling_value}' --exclude=CHANGELOG.md .` → {N} hits in {M} files.

- **`{new_value}`** (sibling: `{sibling_value}`) — must be named in:
  - `{path}` — {the closed list, quoting its anchor: `{literal}`} — extend.
  - `{path}` — {what the hit is} — no change: {why it is not a closed list for this value}.

## Pin mutations

| Pin | Mutation (one line, applied to the code the pin protects) |
|-----|-------------------------------------------------------------|
| `{test file}` — {pin id or needle} | delete `{line}` in `{path}` / flip `{A}` → `{B}` in `{path}` |

**Authoring rules (Launch Pad Phase 3 action 12; Plan Reviewer Criterion 19):**
- **When:** `## Closed enumerations touched` is required when the brief adds ≥1 enum, status, reason, category or decision value; `## Pin mutations` when it adds or changes ≥1 test pin. Neither applies → omit both — no heading, no "none" line.
- **Closed list:** one that must name every value of its kind — a schema enum, an allow-list, a `case` arm set, a closed key set, a `{a|b|c}` doc list. Find them mechanically: `grep -rnF` at least one existing sibling value repo-wide (more when a hit set looks partial), show the command, and give every hit a row (`extend`, or `no change` with the reason). Every `extend` row's file is in the File Impact Map and a subtask's `lanes:`.
- **Pin mutations:** one row per new or changed pin. The mutation edits the code the pin protects (delete one line, flip one value), never the pin's own needle, and must turn the pin red. Phase 4.5's code reviewer may run each in a scratch copy (`agents/code-reviewer.md` §5); a pin that stays green on its mutant is BLOCKING.
- **Machine-applicable rows:** `scripts/run-pin-mutations.sh` applies a row by script (Phase 3 gate and each Phase 4.5 iteration) when the Pin cell's first backticked token is the pin's test file (a repo path, or a file name unique in the repo) and the Mutation cell is one of the two machine-applicable mutation forms: `` delete `<literal>` in `<path>` `` (removes the ONE line containing the literal) or `` flip `<A>` → `<B>` in `<path>` `` (replaces the ONE occurrence of `<A>`), text after the path ignored, literals matched as fixed strings. Any other wording reads `unverified` and is left to the reviewer's D1 fallback (it applies the row itself).

## Subtask Structure

**Subtask id scheme (RULE, not merely illustration):** subtask ids are **plain numeric, 1-based, sequential** (`1, 2, 3, …`) — never alpha-suffixed (`1a`/`1b`) and never any other prefixed form. Every id used in the `#` column of the table below, and every `from:` reference in the Subtask Contracts YAML, MUST use this scheme. Downstream, `loomwright/sdk-spike/src/runner.ts`'s parser tolerates legacy alpha-suffixed ids from older briefs (`normalizeSubtaskIds` maps them onto this same scheme so no `from:` edge dangles) — that tolerance is a compatibility shim for *archived* briefs, not license to author new ones with alpha suffixes.

| # | Title | Acceptance Criteria Subset | Est. Files (modify/create) | Skills | Status |
|---|-------|---------------------------|---------------------------|--------|--------|
| 1 | {title} | {criteria IDs} | {M} modify, {C} create | {skill refs} | LAUNCHABLE |
| 2 | {title} | {criteria IDs} | {M} modify, {C} create | {skill refs} | LAUNCHABLE |
| 3 | {title} | {criteria IDs} | {M} modify, {C} create | {skill refs} | BLOCKED (by #1) |

### Provides / Requires Schema (v12.0.0+)

Each subtask MUST declare a structured contract with four top-level YAML lists: `provides`, `requires`, `external_requires`, `lanes` — Plan Reviewer Criterion 12 FAILs the brief with a BLOCKING `dep_graph` issue when contract blocks are missing (only an explicit `legacy_brief: true` in the Environment section opts out). These are consumed by Plan Reviewer (Criterion 12) and Execute Manager's pre-spawn verification gate. `lanes` is documented separately below (§"Lane Declaration Schema", v15.20.0+) — it is validated by a dedicated Plan Reviewer criterion (Criterion 16), not Criterion 12.

**`provides` items** — addressable outputs the subtask must produce:

- `{kind: "file", path: "<relative-path>"}` — file that must exist after the subtask completes
- `{kind: "symbol", path: "<relative-path>", name: "<identifier|heading|frontmatter-key>"}` — named identifier, heading, or frontmatter field present in that file
- `{kind: "type", path: "<relative-path>", name: "<TypeName>"}` — TypeScript / language-level type defined in that file

**`requires` items** — outputs that a sibling subtask must produce first:

- `{from: "<sibling-subtask-id>", kind: "file"|"symbol"|"type", path: "<path>", name: "<name>"}`

**`external_requires`** — top-level list of free-text strings naming things outside the brief's scope (third-party APIs, OS-level CLIs, undocumented platform features). NOT cross-referenced from `requires`.

**Status implication:** A subtask is **BLOCKED** iff its `requires` list is non-empty. Empty `requires` + no file overlap = LAUNCHABLE.

**Complete example** — two subtasks where Subtask 2 requires outputs from Subtask 1:

```yaml
# Subtask 1 — JWT guard + auth types (LAUNCHABLE)
provides:
  - {kind: "file", path: "src/auth/jwt.guard.ts"}
  - {kind: "symbol", path: "src/auth/jwt.guard.ts", name: "JwtAuthGuard"}
  - {kind: "file", path: "src/auth/types.ts"}
  - {kind: "type", path: "src/auth/types.ts", name: "AuthContext"}
requires: []
lanes:
  - "src/auth/jwt.guard.ts"
  - "src/auth/types.ts"
external_requires:
  - "@nestjs/passport >= 10.0"

# Subtask 2 — Auth controller wiring up the guard + types (BLOCKED by #1)
provides:
  - {kind: "file", path: "src/auth/auth.controller.ts"}
  - {kind: "symbol", path: "src/auth/auth.controller.ts", name: "AuthController"}
requires:
  - {from: "1", kind: "symbol", path: "src/auth/jwt.guard.ts", name: "JwtAuthGuard"}
  - {from: "1", kind: "type",   path: "src/auth/types.ts",     name: "AuthContext"}
lanes:
  - "src/auth/auth.controller.ts"
external_requires: []
```

**Authoring rules:**

- Every contract block MUST be anchored by its Subtask Structure `#` id — `# Subtask N …` (as in the example above), `### Subtask N …`, or `subtask_N:` — the only tokens `scripts/verify-provides.sh` (the `outputs_verified` gate) recognises. A slug key such as `subtask_id: foo-01` is NOT an anchor (fine as an extra key *under* one); Launch Pad proves each anchor parses with `verify-provides.sh <brief> N --parse-only` before Plan Review, and Criterion 12 blocks an unparseable one. A single-subtask brief still anchors its block as `# Subtask 1`
- Every subtask MUST declare a `provides` list (Criterion 12 BLOCKING when the contract block is absent), and it should be non-empty. Pure-deletion subtasks may use `provides: []` with a comment justifying it
- Reject vague provides like `"adds feature"` / `"updates code"` — every entry MUST be `{kind, path, name?}` addressable on disk; inside double quotes escape an inner `"` as `\"` (or single-quote the value)
- A provides entry must still exist when its subtask completes — never a file a later step deletes, such as a `changelog.d/` fragment in a subtask that also runs the version bump (name the folded `CHANGELOG.md` entry instead; a lane subtask that never bumps lists the fragment)
- `external_requires` is for things outside the brief; do NOT use it as the `from` target of any `requires` entry
- Non-empty `requires` → BLOCKED (status in Subtask Structure table MUST reflect this)

### Lane Declaration Schema (v15.20.0+)

Alongside `provides` / `requires` / `external_requires`, every subtask contract also declares a `lanes:` top-level YAML list — a flat list of repo-relative path globs the subtask **owns**:

```yaml
lanes:
  - "src/auth/jwt.guard.ts"
  - "src/auth/types.ts"
```

A subtask's declared `lanes` is the set of paths it is expected to modify/create. When a worker writes to a path matching no glob in its OWN subtask's `lanes`, that path is recorded in a new `out_of_lane` field on `WORKER_RESULT` (see `docs/RESULT_SCHEMAS.md` §"WORKER_RESULT"). The `out_of_lane` field itself, and the worker/async-orchestration seam that populates it, belong to that schema and to `agents/worker.md` — this section defines the CONTRACT the gate consumes (what a lane IS, and when a violation is a real cross-subtask collision), not the gate's own mechanics.

**The lane-collision test — reachability, not edges.** Two subtasks A and B may legally **collide** (i.e. an out-of-lane write into a sibling's lane is a flaggable divergent-interface hazard) **iff neither is reachable from the other in the `requires` DAG (transitive closure)** — i.e. the two are unordered relative to each other, so nothing guarantees one finishes before the other starts. (Do NOT restate this as "the scheduler puts them in the same wave" — see the terminology paragraph directly below for why wave membership is not a valid proxy.) **This is NOT "no direct `requires` edge between A and B."** That phrasing reads as *direct adjacency* and would falsely flag every transitively-ordered pair: two subtasks two or more waves apart via an intermediate dependency (e.g. A → B → C, so A and C share no direct edge) are still correctly ordered — C is reachable from A — and MUST NOT be flagged, even though no `requires` entry names them directly. If either subtask **is** reachable from the other, they are sequentially ordered: a shared file between them is **legal** and must not be flagged as a collision.

**Terminology — "same-wave" is a SHORTHAND for exactly this reachability condition, nothing more.** The phrase appears in Plan Reviewer Criterion 16, the seam tests, and the CHANGELOG; everywhere it appears it MEANS "mutually unreachable in the `requires` DAG." It is NOT a claim that the runtime assigns wave numbers you could compute and compare: Execute Manager's poll loop is event-driven, launching each subtask as its dependencies clear and a slot frees, so two mutually-unreachable subtasks at different chain depths can overlap in wall-clock time without ever sharing a wave index. Read "same-wave" as "unordered relative to each other"; never implement it by comparing wave numbers.

**The edge set is an assertion, not trusted input.** The `requires` graph this reachability test runs over is exactly the graph Plan Reviewer **Criterion 5** ("Dependency Correctness") validates — cycle detection, and that blocked subtasks genuinely depend on their blockers. The lane-collision check consumes that already-validated graph; it is never a guarantee independent of it. A spurious `requires` edge silences the collision check for that pair by construction — authoring a `requires` entry that isn't real is a way to defeat the check, not just a correctness bug.

**Sequential sharing grants VISIBILITY, not PRESERVATION.** A downstream subtask that legally shares (edits) a file carrying an upstream subtask's `provides` symbol is only guaranteed to be able to SEE that symbol when it starts — sequential ordering makes the file exist by the time it runs. Nothing in the existing gate re-verifies the symbol still resolves after the downstream subtask's own edit: the deterministic `outputs_verified` gate (`agents/worker.md`, `scripts/validate-worker-result.py`) checks a producer's OWN `provides` at producer time only, never that a later consumer preserved them. A subtask editing a file that carries a sibling's `provides` symbol MUST re-verify that symbol still resolves after its own edit — this is a manual authoring/review discipline, not something any existing gate automates.

**Authoring rules:**
- Every subtask with a contract block MUST declare `lanes:` (mirrors the `provides` mandate above — non-empty except for a subtask that genuinely touches nothing addressable, same `provides: []`-with-justification precedent)
- Every lane path SHOULD resolve to an existing file, OR have an existing parent directory (a legitimate create target) — validated by Plan Reviewer's dedicated lane criterion (Criterion 16)
- `lanes` entries share the SAME path space as `provides`/`requires` `path` fields — repo-relative, no leading `./`
- A same-wave lane overlap (per the reachability test above) between two MUTUALLY-UNREACHABLE subtasks is a genuine authoring defect at brief time, distinct from a worker later writing out of its own lane at runtime. (Phrased as reachability, not as "LAUNCHABLE in the same batch" — the terminology note above is explicit that batch/wave membership is not a valid proxy for this test, and this bullet must not reintroduce the framing it warns against.)

## Context Pack

### Pack 1
- check: {one command that checks this subtask's work}
- {repo-relative path}:{start}-{end} — {why this range matters}
- {repo-relative path}:{line} — {why}

### Pack 2
- files: unnamed — {reason}

**Authoring rules (Launch Pad Phase 4; this section is the format's single home — other surfaces cite it):**
- One `### Pack N` entry per subtask, N = its Subtask Structure `#` id. The anchor is `Pack`, never `Subtask`: a `### Subtask N` heading is a contract anchor (`scripts/verify-provides.sh`, `sdk-spike/src/runner.ts`, the digest builder's contracts ladder), and a pack must never be read as a contract block.
- `check:` names ONE command that checks this subtask's work (a single suite or the project's affected check). It is rendered for the worker, never executed by the builder.
- One line per path: repo-relative (no leading `/`, no `..` segment), with a `:<start>-<end>` range or a single `:<line>`, then ` — ` and why it matters. Ranges are hints, taken from the Phase 3 File Impact Map and reads already done — no new reads just for the pack.
- When the files cannot be named, write `- files: unnamed — <reason>` in place of the path lines.
- `scripts/build-context-digest.sh` renders each entry into the digest's `## Subtask context packs` with a snippet of at most 3 lines per range read from the checkout; an absolute, `..`, missing or out-of-range path renders as not readable, and a subtask with no entry (or `files: unnamed`) tells its worker to look things up. A brief with no `## Context Pack` section still works — that digest section reads `_(none found)_`.

## Parallelism Analysis

### Dependency Graph
```
Subtask 1 ──→ Subtask 3
Subtask 2 (independent)
```

### File Overlap Matrix

| Group A | Group B | Overlapping Files | Serialize? |
|---------|---------|-------------------|------------|
| Subtask 1 | Subtask 2 | none | NO |
| Subtask 1 | Subtask 3 | `src/auth/module.ts` | YES |

### Batch Plan
- **Batch 1:** Subtask 1, Subtask 2 (parallel)
- **Batch 2:** Subtask 3 (after Subtask 1)
- **Recommended workers:** {N}
- **Estimated batches:** {N}

## Skill References

| Subtask | Skills |
|---------|--------|
| 1 | `skills/{name}/SKILL.md` |
| 2 | `skills/{name}/SKILL.md` |

### Cited-line premise check (optional — Launch Pad Phase 3, harness-port/03)

| ref | resolves | premise | deciding line | as of |
|-----|----------|---------|----------------|-------|
| `{path}:{line}` | yes/no | HOLDS / HOLDS (moved to {line}) / STALE / UNCLEAR | {excerpt line, or the line it moved to} | tip {age}, fetched {age} |

**Omit-when-empty:** when Launch Pad's Phase 3 `path:line`-reference extraction finds zero refs in the goal/requirement, this subsection is entirely absent from the brief — no heading, no "none" line (same convention as the `- **Source requirement:**` Environment line). Advisory only: it never changes CLEAR/OVERLAP/SUPERSEDED, never causes `unverified`, and never moves PASS → NEEDS_HUMAN by itself. Any STALE row is separately carried to `## Risk Assessment` below as a MEDIUM row with `source: "Cited-line premise (Phase 3)"` — see `agents/launch-pad.md` Phase 3 action 10 / Phase 5 action 4b.

## Risk Assessment

| Risk | Impact | Mitigation |
|------|--------|------------|
| {risk description} | HIGH/MEDIUM/LOW | {how to mitigate} |

## Configuration
- **Workers:** {recommended count}
- **Mode:** parallel | sequential | single-agent
- **Estimated batches:** {N}
- **Base Branch:** {BASE_BRANCH}  # Launch Pad writes the base it resolved (see §"Base Branch field" below); autonomous-loop iter N+1 writes the parent iteration's feature branch for stacked PRs (e.g., `feature/v14-iter1`). Plan Reviewer Criterion 13 validates that the named branch exists locally or as `origin/<branch>`; a named-but-unresolvable branch FAILs the brief.
- **Split reason:** <file-conflict|context-bound|genuine-parallelism>  # optional — see `## Decomposition Threshold`; required when the brief has more than 1 subtask, omitted for a single-subtask brief

## Handoff
```
/supervisor job: .supervisor/jobs/pending/{date}-{slug}.md
```
```

### Section Requirements

**9 required sections** (mandatory — Supervisor relies on them) plus **optional sections**: `Feasibility` (Launch Pad v10.3+, in the table below), `Outcomes Rubric` (v12.2.0+), `Executable Acceptance` (v14.19.0+), `House Rules` (v15.109.0+ — Launch Pad Phase 5 action 6a, emitted only when `read-rules.sh --with-ids` routed ≥1 rule to the File Impact Map; its reader banner is demoted to a `> ` line so it stays one H2 section), `Rule conflicts (open decisions)` (#432 — copied verbatim from the source requirement, or written by Launch Pad Phase 6 action 2b from the owner's answer; Plan Reviewer Criterion 17c), `Touched-file invariants` (conditionally required — whenever the brief modifies an existing script; Plan Reviewer Criterion 18), `Closed enumerations touched` and `Pin mutations` (conditionally required — a new enum value / a new or changed test pin; Plan Reviewer Criterion 19), `Design decisions` (Launch Pad Phase 2.7, only on a trigger; Plan Reviewer Criterion 23), `Context Pack` (Launch Pad Phase 4 — the worker's per-subtask starting files and check command, rendered into the context digest), and `Cited-line premise check` (harness-port/03, nested under `## Skill References`) — the sections after Feasibility are documented in `agents/launch-pad.md` or their own blocks above and omitted from the table below:

| Section | Required? | Used In Phase | Purpose |
|---------|-----------|---------------|---------|
| Environment | required | Phase 0 (skip) | Validates pre-flight was done |
| Feasibility | **optional** | Phase 0 (skip) | Records Launch Pad Phase 2.5 verdict. Absent from pre-v10.3 briefs — not required |
| Task | required | Phase 1 (skip) | Task description and problem context |
| Acceptance Criteria | required | Phase 1 (skip) | What "done" means |
| Subtask Structure | required | Phase 2 (pre-populate) | Work breakdown |
| Parallelism Analysis | required | Phase 2 (pre-populate) | Which subtasks can run concurrently |
| Skill References | required | Phase 3 (workers) | Skills to inject into each worker |
| Risk Assessment | required | Phase 3 (workers) | Known issues to watch for |
| Configuration | required | Phase 0 (skip) | Worker count, mode |
| Handoff | required | — | User-facing command to start execution |

### Base Branch field (Configuration block — v14.0.0+)

The `Base Branch:` line in `## Configuration` names the branch the run branches from, targets with its PR and diffs against. Launch Pad writes it with the base `scripts/resolve-base-branch.sh` resolved at its entry (`agents/launch-pad.md` Phase 1 action 9); the `/autonomous` loop's multi-iteration mode (see `skills/autonomous-loop/SKILL.md`) writes iteration N's feature branch so iteration N+1's PR stacks on it. When the line is absent Supervisor resolves the base itself — there is no hardcoded default; the precedence is `skills/supervisor-config/SKILL.md` step 2.9b.

**Validation:** Plan Reviewer's Criterion 13 (see `agents/plan-reviewer.md`) validates the field when present:

- Absent → no validation (Supervisor resolves the base)
- Value `<branch>` (every value — no branch name is exempt) → check `.git/refs/heads/<branch>`, `.git/refs/remotes/origin/<branch>` and `.git/packed-refs`; FAIL with `category: missing_field` if none resolves the branch

**Supervisor behavior:** Phase 0 INIT echoes `BASE_BRANCH` prominently for cross-phase recall; Phase 4 FINALIZE passes `--base "$BASE_BRANCH"` to `gh pr create` and self-verifies the created PR's `baseRefName` matches; Phase 4.5 closes the PR and emits `status: failed, error: "base_branch_mismatch:..."` on mismatch (see `agents/supervisor.md` Phase 4 + Phase 4.5).

**Briefs without the field** (older briefs included) continue to work unchanged — Supervisor resolves their base exactly as for a run with no brief value.

## Decomposition Threshold

The default is **ONE subtask**. Acceptance criteria are a **checklist for one worker to satisfy**, not a template for generating subtasks — do not decompose unless a split is justified by one of exactly three named reasons below. When a split fires, record the triggering reason verbatim in the brief's `## Configuration` block on a `- **Split reason:** <reason>` line (omitted entirely for a single-subtask brief).

**The three legal split reasons — no other reason justifies a split:**
1. `file-conflict` — two coherent work groups would edit the same file (they must serialize anyway; splitting makes the ordering explicit).
2. `context-bound` — the estimated change exceeds one worker's context: **> 12 files changed OR > 800 changed lines**.
3. `genuine-parallelism` — **≥ 2 groups with zero file overlap AND each group ≥ 3 files** (below that, the cold start costs more than the parallelism saves).

**Calibration honesty:** the numeric bounds in (2) and (3) are an **initial calibration, not a measured optimum** — set so the measured `tree-and-find` corpus entry (5 criteria, 6 files) lands single-agent. They are explicitly tunable as more data accumulates; do not present them as derived.

**Single-subtask form (below-threshold default):** `## Subtask Structure` and `## Parallelism Analysis` remain **required** sections (Plan Reviewer Criterion 9 treats their absence as BLOCKING) even when there is only one subtask — they take this reduced legal form instead of being omitted:

```markdown
## Subtask Structure

| # | Title | Acceptance Criteria Subset | Est. Files (modify/create) | Skills | Status |
|---|-------|---------------------------|---------------------------|--------|--------|
| 1 | {title} | all | {M} modify, {C} create | {skill refs} | LAUNCHABLE |

## Parallelism Analysis

single-agent (no fan-out)

### Batch Plan
- **Recommended workers:** 1
```

**Single home:** this section is the sole **authority** for the threshold — tune the numbers here first. Orchestrator does not preload this skill and cites this section by path (`skills/supervisor-readiness/SKILL.md` §"Decomposition Threshold") rather than restating the numbers.

**Derived mirror (must be updated in the SAME change when you retune a bound — nothing in CI couples them):**

| Mirror | Why it restates the numbers |
|---|---|
| `agents/plan-reviewer.md` Criterion 4 ("Cross-check the reason's PREDICATE") | Plan Reviewer does not preload this skill, and its predicate check is worthless without the concrete bounds |

These are the ONLY sanctioned **live** restatements — every other surface cites this section by path. **Release notes are exempt:** the `v15.15.0` entry in `CHANGELOG.md` is a historical snapshot of what shipped in that release and is deliberately NOT retuned (`CLAUDE.md` and `README.md` no longer carry release banners of their own — they point at the changelog) (same convention as CHANGELOG entries and frozen example values). Verify after a retune with `grep -rnE "800 changed|12 files|[≥>]=? ?3 files|[≥>]=? ?2 .*group" loomwright/ README.md CLAUDE.md` — the pattern must cover **both** predicates, since `genuine-parallelism`'s bounds (≥ 2 groups, ≥ 3 files) are restated in the sanctioned mirror and in `docs/rationale/launch-pad-autonomous.md` §"Complete worked example brief", not just `context-bound`'s. Update only the live mirror in the table above (worked examples are illustrative and re-checked by Criterion 4, but keep them internally consistent).

## Module layout

The File Impact Map plans where new code lives, not only which files change. Launch Pad Phase 3 action 13 applies this section, Plan Reviewer Criterion 21 checks it, the worker follows it (`agents/worker.md`), and the Phase 4.5 review judges the diff against it.

**Threshold:** a file is *large* at 500 lines or more (`wc -l` at the brief's base commit). This is the plugin default.

**Required File Impact Map facts:**
- **Line count per MODIFY path**, beside the path: `` `src/api/routes.ts` (612) ``.
- **One home per new responsibility.** Each responsibility the goal adds gets exactly one of: a CREATE module, when it would land in a MODIFY path at or past the threshold or is a separate concern at any size; the existing shared module it extends; or a one-line reason for appending to the large file (e.g. `(612 — the single authority for this rule)`).
- **Extract row for a copied helper.** When the change needs a helper that 2+ sibling files already define, the map carries an `` extract `<helper>` into `<module>` `` row (the module is a CREATE, the siblings MODIFY rows), or names the existing shared module to reuse. Never a third copy.

**Tests count like source:** test files (`*.test.*`, `*_test.*`, `test-*.sh`, …) take the same threshold, the same one-home rule and the same extract row.

**House-rule override:** a committed `.agent/rules/` house rule that states a different size for some paths overrides the default for those paths only; every other path keeps the default. Read it from the rules each stage already receives — Launch Pad's `applicable_rules` (Phase 3 action 0c) and the Phase 4.5 reviewer's HOUSE-RULES ADVISORY — never from a new reader.

**Single home:** this section is the sole **authority** for the threshold, the required facts and the override. Every other surface cites `skills/supervisor-readiness/SKILL.md` §"Module layout" by path and never restates the number.

## Common Failure Modes

| Failure | Cause | Prevention |
|---------|-------|------------|
| Supervisor re-does Phases 0-2 | Brief not loaded (wrong path or missing `job:` flag) | Verify path exists before handing off |
| Workers modify same files | File overlap not detected in brief | Check overlap matrix carefully, mark overlapping subtasks as BLOCKED |
| Subtask criteria too vague | Acceptance criteria not broken down per subtask | Acceptance criteria are a checklist for one worker, not a subtask generator — see `## Decomposition Threshold` |
| Work fanned out with no stated reason | Split decided without checking `## Decomposition Threshold` | Default to one subtask; split only for one of the three named reasons, recorded as `Split reason:` in `## Configuration` |
| Worker confused by scope | Subtask has too many files or mixed concerns | Keep subtasks focused: one module/domain per subtask |
| Parallelism overestimated | Dependencies missed or file overlap ignored | Conservative: when in doubt, mark as BLOCKED |
| Environment changed between brief and execution | Time gap between Launch Pad and Supervisor | Re-validate environment in Supervisor Phase 0 (quick check) |
| Brief is stale | Created days ago, codebase changed | Include creation timestamp, Supervisor warns if >24h old |
| Disk space exhausted | Too many parallel worktrees | Recommend max 3 workers; check disk in pre-flight |

## Parallelism Optimization Tips

1. **One module per subtask:** Group files by domain/module, not by file type
2. **Tests with their code:** Include test files in the same subtask as the code they test
3. **Shared files serialize:** If two subtasks touch the same file, they MUST serialize
4. **Config files are tricky:** `package.json`, `tsconfig.json`, `.env` modifications often overlap — serialize subtasks that modify these
5. **Database migrations:** Always sequential — never parallelize migration creation
6. **Interface-first:** If subtask B uses types from subtask A, B is BLOCKED by A
7. **Max 3 workers:** Diminishing returns beyond 3; context overhead increases

## Quality Checklist

Before saving a brief:
- [ ] All 8 pre-flight checks passed (or warnings acknowledged)
- [ ] Goal is a single clear sentence
- [ ] Acceptance criteria are testable (Given/When/Then)
- [ ] No acceptance criterion's only evidence is the PR body (it lives in a committed `docs/evidence/<slug>.md` — the Evidence rule under the template's `## Acceptance Criteria`)
- [ ] Every file path in impact map has been verified to exist (or marked as "create")
- [ ] Subtask count follows `## Decomposition Threshold` (default 1; split only for a named reason, recorded as `Split reason:`)
- [ ] Parallelism analysis is conservative (no false LAUNCHABLE)
- [ ] Brief follows the complete template (all 9 required sections present; Feasibility optional)
- [ ] If Phase 2.5 ran, Feasibility verdict recorded in the optional `## Feasibility` section
- [ ] If Phase 2.7 hit a trigger, `## Design decisions` carries one entry per trigger
- [ ] If the brief modifies an existing script, `## Touched-file invariants` covers every modified script with grounded (file + quoted anchor) entries
- [ ] The File Impact Map carries the module-layout facts (§"Module layout" above: a line count per MODIFY path; one home per new responsibility)

## See Also

- `skills/workflow-management/SKILL.md` — Supervisor workflow patterns
- `skills/async-orchestration/SKILL.md` — Parallel dispatch and git worktree lifecycle
- `skills/state-management/SKILL.md` — State file schema and checkpoint protocols
- `skills/context-setup/SKILL.md` — Project context loading
- `skills/claude-md-validation/SKILL.md` — CLAUDE.md freshness validation
