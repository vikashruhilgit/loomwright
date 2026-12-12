# Supervisor Job: Loomwright talks to the owner in plain words — one shared rule, one glossary, and a readability eval

## Environment
- **Project:** loomwright-lanes/automate-2026-12-09-005520/L9 (lane L9 clone)
- **CLAUDE.md:** ✓ Found (fresh)
- **Git:** clean (0 files), branch: main
- **GitHub CLI:** ✓ Authenticated
- **Blockers:** 0 | **Warnings:** 0
- **Source requirement:** .supervisor/requirements/2026-11-13-220040-plain-language-rule-and-glossary.md
- **Base commit:** 74679da721506f8efc50bc9e560541378b83e0e0

## Feasibility

| # | Check | Verdict | Detail |
|---|-------|---------|--------|
| 1 | Tech Stack Compatibility | GO | Markdown prompts + bash/jq scripts, the stack CLAUDE.md names; `jq` is already used by every gate |
| 2 | Dependency Availability | GO | No new dependency: the scorer is bash + jq; no `claude plugin eval` run is needed to score captured text |
| 3 | Architecture Fit | GO | A new skill dir with a budget entry + mirror row is the documented path (CLAUDE.md §"Adding or Modifying Agents" step 3); evals live under `loomwright/evals/` |
| 4 | Scope vs Supervisor Capability | CAUTION | ~23 files (14 modify, 9 create incl. a samples dir) — over the `context-bound` 12-file bound, so split into 2 dependency-ordered subtasks |
| 5 | Hard Blockers | CAUTION | Four needed paths are outside the requirement's `## Touches` (history-refs baseline entry, the CI self-test, the evidence file, the regenerated `capabilities.json`) — recorded in `## Scope widening` for the coordinator; the live-run validations (3, 4) need a session with the change installed, which a worker may not be able to start |

**Overall Verdict:** CAUTION

## Task
**Goal:** Add one shared plain-language rule (`loomwright/skills/plain-language/SKILL.md`) and one glossary (`loomwright/skills/plain-language/glossary.json`), wire the rule into the six most-used commands' final reports and into `skills/agent-output/SKILL.md`, and ship a deterministic readability eval (`loomwright/evals/plain-language-reports/`) that scores captured reports before and after the change.

**Problem Statement:**
The owner running `/automate`, `/review-pr`, `/supervisor`, `/autonomous`, `/backlog` and `/janitor` needs every report and question to lead with the outcome and the decision they must make, in everyday words, because they should not have to memorize the plugin's internal vocabulary.
Currently, no plain-language rule exists under `loomwright/` (verified: `grep -rniE "plain[- ]language|glossary" loomwright/agents loomwright/commands loomwright/skills` → no hits), `skills/agent-output/SKILL.md` asks for the technical parts first ("Include file:line references for code", a "Context Read" section with absolute paths and Beads IDs), and prompts speak in internal terms (drain, heal, park, lane, fragment, Phase 4.5), which the model repeats to the owner. This makes reports hard to follow.
Success looks like: the six commands' final reports open with a short plain summary (done / not done / your decision) above a details section; every glossary term shown to the owner is replaced or explained on first use; and a committed eval scores reports before and after, with both scores recorded as evidence.

**Rule-loading choice (the requirement's planning-time assumption):** a one-line pointer in each of the six command docs, read on demand at report time — not a frontmatter `skills:` preload. Commands run on the main thread and have no `skills:` preload; a preload on user-facing agents is the follow-on story's scope (requirement non-goal "wiring the rule into the remaining commands and agents"). Cost: ~1 line per command doc vs. the whole SKILL.md body per agent spawn. No plugin output style is used (plugin manifests carry no output-style key; not assumed).

**Machine-read text is out of scope and must stay byte-identical:** result blocks (`*_RESULT`), run files, `PARK: <code>` lines, logs, telemetry, start-of-session messages and park notices are not changed.

## Design decisions
- decision: how the readability eval scores a captured report (T2 — new script `loomwright/evals/plain-language-reports/lib/score.sh`)
  chosen: a deterministic bash + jq scorer in the suite's `lib/`, with a model-free `lib/selftest.sh`, laid out like the existing suites (`phase45-reviewer/lib/grade.sh` + `lib/selftest.sh`; `coordinator-model` "Three deterministic `regex` graders … No LLM judge is involved"), reading the term list from `glossary.json`
  rejected: an LLM judge via `claude plugin eval` — test cost `no` (model-backed, cannot run in CI, spends the owner's credential) and the requirement's own risk "LLM-graded scores are noisy"; scores would not be reproducible across before/after
  rejected: a new Python scorer — fits the CLAUDE.md stack only `partial` (Python here is for hook validators; eval `lib/` scripts are bash), and it would need its own test harness
  evidence: `ls loomwright/evals/phase45-reviewer/lib` → `grade.sh render-prompt.sh run.sh selftest.sh stage-case.sh summarize.sh`; `loomwright/evals/coordinator-model/README.md`: "Three deterministic `regex` graders read that file … No LLM judge is involved."; `which jq` → `/usr/bin/jq`
  revisit when: the fixed criteria stop separating plain from technical reports on the captured samples (before and after score the same), so a judgment-based grader is needed
  status: confirmed

## Acceptance Criteria

**Happy path**
- [ ] AC1 — Given one of `/automate`, `/review-pr`, `/supervisor`, `/autonomous`, `/backlog`, `/janitor`, when it finishes, then its command doc (`loomwright/commands/<cmd>.md`) carries exactly one line pointing at `skills/plain-language/SKILL.md` for its final report, and that SKILL.md requires the report to open with a short plain-words summary — what happened (`Done:`), what is not done (`Not done:`) and what the owner must decide (`Your decision:`, `none` allowed) — above a `Details` section that holds every technical item.
- [ ] AC2 — Given an internal term that `glossary.json` lists, when a report or question shows it to the owner, then `skills/plain-language/SKILL.md` requires the term to be replaced by its plain phrase or explained in a few words on its first appearance (rule text present in SKILL.md).
- [ ] AC3 — Given the glossary, when anyone looks up an internal term, then `loomwright/skills/plain-language/glossary.json` gives its plain phrase; it is the only file holding the term → plain-phrase mapping (SKILL.md says "look the term up in `glossary.json`" and restates no mapping), and both a prompt (`skills/plain-language/SKILL.md`) and a script (`loomwright/evals/plain-language-reports/lib/score.sh`, via `jq`) read it.
- [ ] AC4 — Given `skills/agent-output/SKILL.md`, when an agent follows it, then its Quick Rules require a short owner-facing plain summary block placed **above** the existing five sections (which keep their names and order), and say that file:line references, Beads/task IDs and status codes belong in those sections underneath, never in the summary; the skill points at `skills/plain-language/SKILL.md` for wording.
- [ ] AC5 — Given the glossary, when it is read, then it holds a plain phrase for at least: drain, heal, park, lane, fragment, Phase 4.5, READY, ESCALATED, worktree, run file, follow-up draft (requirement Validation 2), and `jq -e` parses it.

**Edge cases**
- [ ] AC6 — Given a result block, run file, `PARK: <code>` line, log line or any other text a script or hook parses, when this change lands, then it is byte-identical: `git diff` touches no `*_RESULT` block, YAML/JSON result example, `PARK:` line or script-emitted string; SKILL.md states that machine-read text is never rewritten.
- [ ] AC7 — Given an exact-wording rule elsewhere (e.g. the `/setup` memory disclosure in `loomwright/docs/command-parts/setup/memory.md`: "**Show it verbatim** — do not paraphrase"), when the plain-language rule applies, then SKILL.md states the exact-wording rule wins and that text is not paraphrased.
- [ ] AC8 — Given every prompt that gains the rule (the six command docs, `agent-output`, the new `plain-language` skill), when `bash scripts/check-token-budget.sh` runs, then each is within its declared budget, or its budget was raised in this change per the budget file's `raise_rule` (budget = live measured + ~10%, `note` a one-line reason under 200 chars, mirror row in `ARCHITECTURE_CONTRACTS.md` §"Prompt Token Budgets" edited in the same change) — `automate` (4 proxy tokens headroom at base), `janitor` (31) and `backlog` (79) will need it.

**Part B — measure it**
- [ ] AC9 — Given a fixed set of sample final reports under `loomwright/evals/plain-language-reports/samples/` (one per command where a capture exists, each with its own must-keep list), when `bash loomwright/evals/plain-language-reports/lib/score.sh` runs, then each sample gets a score `N/4` on four fixed criteria: `outcome_first` (a non-empty summary above the first `Details` heading, with no `<path>:<digits>` reference, `PARK:` line or `*_RESULT` token in it), `decision_stated` (the summary has a `Your decision:` line — the label read from `glossary.json`), `terms_explained` (every glossary term present is, at its first occurrence, on a line that also carries its plain phrase or a parenthetical explanation), `details_kept` (every must-keep literal is present).
- [ ] AC10 — Given a report that is plain but drops a needed detail (the PR link, the failing check's name), when it is scored, then it loses the `details_kept` point — pinned by a `lib/selftest.sh` case whose otherwise-perfect sample lacks one must-keep literal and must score 3/4, not 4/4.
- [ ] AC11 — Given a sample the grader cannot score (empty or missing report, missing must-keep list, unreadable `glossary.json`), when the eval runs, then that sample is printed `NOT_SCORED <reason>`, counted in a `not_scored: <n>` summary line and left out of every average — never reported as passing; pinned by a `lib/selftest.sh` case.
- [ ] AC12 — Given the eval run on reports captured before and after this change, when the scores are compared, then a committed evidence file `docs/evidence/plain-language-readability.md` contains a `## Before scores` and an `## After scores` section (per-sample rows and the average, as the scorer printed them in a fence), the exact commands run, and which samples were `NOT_SCORED` and why; the PR body links to it. "Before" samples are real final reports from runs on this repository with home paths replaced by `<home>`; an "after" sample that could not be captured live is written into the evidence file by hand as "not captured" (prose, not scorer output — it is never fed to `score.sh`). The line `Verdict: PASS for 2026-11-13-220040-plain-language-rule-and-glossary Validation 4` (column 0, outside any fence, above the fenced after-scores) is written **only when at least one after-sample was actually scored**; with zero scored after-samples the file says plainly that the after-scores are pending for the owner and carries **no** Validation 4 verdict line (never an unearned PASS).
- [ ] AC13 — Given the change installed in a live session, when `/backlog` (or `/review-pr`) is run, then the same evidence file quotes the first lines of its final report (outcome and decision in everyday words, internal terms only with a short explanation) under the line `Verdict: PASS for 2026-11-13-220040-plain-language-rule-and-glossary Validation 3`; if no live session can be started from the worker's environment, the file says so plainly and carries **no** Validation 3 verdict line (the owner then runs it — never a fabricated excerpt).

**Error scenarios**
- [ ] AC14 — Given the new skill directory, when CI runs, then `bash scripts/check-token-budget.sh`, `bash scripts/check-doc-currency.sh`, `bash scripts/check-skills-index-sync.sh`, `bash scripts/check-prompt-history-refs.sh` and `bash scripts/check-version-bump.sh` pass: the `.skills["plain-language"]` budget entry and its mirror row ship in this change; the skill count in the `plugin.json` / `marketplace.json` description cards and the `SKILLS_INDEX.md` total is updated in place (36 → 37, the only places that claim it); no new count is restated in prose; `loomwright/capabilities.json` is regenerated with `bash loomwright/scripts/build-capabilities.sh` (never hand-edited) so `bash loomwright/scripts/build-capabilities.sh --check` passes with the new `plain-language` entry in its `skills[]`; `bash scripts/ci-local.sh --affected` passes (requirement Validation 1).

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

## Scope widening

Paths this plan needs that are outside the source requirement's `## Touches` (lane L9 of an N > 1 wave — recorded for the coordinator's re-gate, not asked here):

- `loomwright/docs/prompt-history-refs-baseline.json` — `check-prompt-history-refs.sh` fails "a scanned file with no entry"; the new `loomwright/skills/plain-language/SKILL.md` needs its `0` entry.
- `loomwright/scripts/test-plain-language-eval.sh` — CI's self-test loop globs `loomwright/scripts/test-*.sh` only; without it the scorer's model-free selftest (AC10, AC11 pins) never runs in CI.
- `docs/evidence/plain-language-readability.md` — the committed evidence file for AC12/AC13 (requirement Validation 3 and 4); PR-body-only evidence fails every heal round.
- `loomwright/capabilities.json` — generated from every `skills/*/SKILL.md` (`build-capabilities.sh`, `# skills[] — frontmatter name, else the directory name.`); CI's `build-capabilities.sh --check` fails `capabilities.json is stale` without the regenerated `plain-language` entry.
- accepted: AUT-OVERLAP 2026-12-12

## File Impact Map

| Group | Files to Modify (lines at base) | Files to Create | Confidence |
|-------|----------------|-----------------|------------|
| rule + glossary | `loomwright/skills/agent-output/SKILL.md` (250) | `loomwright/skills/plain-language/SKILL.md`, `loomwright/skills/plain-language/glossary.json` | HIGH |
| command wiring | `loomwright/commands/automate.md` (136), `loomwright/commands/review-pr.md` (89), `loomwright/commands/supervisor.md` (242), `loomwright/commands/autonomous.md` (134), `loomwright/commands/backlog.md` (79), `loomwright/commands/janitor.md` (50) | — | HIGH |
| registries + budgets + release | `loomwright/skills/SKILLS_INDEX.md` (71), `loomwright/docs/prompt-token-budgets.json` (82), `loomwright/docs/ARCHITECTURE_CONTRACTS.md` (1064 — appending one row per table to the existing §"Prompt Token Budgets" mirror tables, the single mirror home), `loomwright/.claude-plugin/plugin.json` (91), `.claude-plugin/marketplace.json` (137), `loomwright/docs/prompt-history-refs-baseline.json` (129), `loomwright/capabilities.json` (2382 — generated; regenerated by `build-capabilities.sh`, never hand-edited) | `changelog.d/plain-language-rule-and-glossary.md` | HIGH |
| readability eval | — | `loomwright/evals/plain-language-reports/README.md`, `loomwright/evals/plain-language-reports/lib/score.sh`, `loomwright/evals/plain-language-reports/lib/selftest.sh`, `loomwright/evals/plain-language-reports/samples/` (before/after captures + must-keep lists), `loomwright/scripts/test-plain-language-eval.sh`, `docs/evidence/plain-language-readability.md` | MEDIUM (sample capture depends on what live runs the worker can make) |

> **Validator-owned surfaces:** `check-doc-currency.sh` (skill-count claims — only `plugin.json`, `marketplace.json` and `SKILLS_INDEX.md` carry `36 skills` at base, verified by repo-wide grep), `check-token-budget.sh` (budget JSON + mirror tables), `check-skills-index-sync.sh` (one `SKILLS_INDEX.md` row per versioned SKILL.md, version + Last Updated cells), `check-prompt-history-refs.sh` (one baseline entry per scanned prompt file), `build-capabilities.sh --check` (`capabilities.json` `skills[]` generated from the skills dirs) — all folded into the map above.

**Module layout:** one home per new responsibility — the rule → CREATE `skills/plain-language/SKILL.md`; the term mapping → CREATE `glossary.json` (sole home); scoring → CREATE `evals/plain-language-reports/lib/score.sh`; CI wiring → CREATE `loomwright/scripts/test-plain-language-eval.sh`. No helper is copied: the scorer reuses `jq` for JSON and plain `grep -F` for literals. The MODIFY paths past the 500-line threshold are `ARCHITECTURE_CONTRACTS.md` (1064), appended to because its §"Prompt Token Budgets" tables are the single mirror home the gate checks, and `capabilities.json` (2382), a generated file the script rewrites.

## Touched-file invariants

> Grounded at base `74679da721506f8efc50bc9e560541378b83e0e0`. Every worker re-checks the entries for the files in its lanes before hand-back.

- **`loomwright/commands/automate.md`, `review-pr.md`, `supervisor.md`, `autonomous.md`** — keep: no new `###`/`####` heading (each new heading needs a row in `loomwright/docs/loop-inventory/*.md`; `loomwright/scripts/test-loop-inventory.sh` "HEADING COVERAGE (AC2) — every `###`/`####` heading line of every source") — add the pointer as a plain line or bullet; pinned by: `loomwright/scripts/test-loop-inventory.sh` (`commands/automate.md`), `loomwright/scripts/test-review-heal-next-step.d/14-prose-pins.sh` (pins `review-pr.md` lines such as `> **Execute this workflow inline as the main thread.**` and `## Parameters` — leave them byte-identical), `loomwright/scripts/test-automate-loop-split.sh` (`commands/automate.md Step 0 names every skill split file, in documented order` — do not edit `### Step 0 — Load Canonical Workflow Bodies + Protocol Skill (always)` or its list); frontmatter keys `effect`, `needs`, `exclusive`, `subcommands`, `flags` stay as they are (`loomwright/scripts/build-capabilities.sh`).
- **`loomwright/commands/backlog.md`, `loomwright/commands/janitor.md`** — keep: frontmatter unchanged; `janitor.md`'s `## Safety` and `act --confirm` wording unchanged (`loomwright/scripts/janitor-report.sh` header: "commands/janitor.md only renders the report and asks the owner"); add only the pointer line.
- **`loomwright/docs/prompt-token-budgets.json`** — keep: the `{"budget": N, "measured": N, "note": "…"}` shape per entry and the `raise_rule` (`"Raise a ceiling in the SAME PR that breaches it: edit budget here and its mirror row in the same edit"`); mirror: every `budget`/`measured` pair must equal its row in `loomwright/docs/ARCHITECTURE_CONTRACTS.md` §"Skill size ceilings" / §"Command size ceilings" (`scripts/check-token-budget.sh` fails "mirror-table drift"); pinned by: `scripts/test-check-token-budget.sh`.
- **`loomwright/skills/SKILLS_INDEX.md`** — keep: the 6-column table (`| Skill Name | Directory | Agent Consumers | Token Est. | Version | Last Updated |`); reuse: `bash scripts/check-skills-index-sync.sh --write` regenerates version/Last Updated cells from SKILL.md frontmatter ("Index follows skill — fix the index row, never a SKILL.md version/lastUpdated"); update `**Total: 36 skills**` in place; pinned by: `scripts/check-skills-index-sync.sh`, `loomwright/scripts/test-skills-index-companion.sh`.
- **`loomwright/.claude-plugin/plugin.json`, `.claude-plugin/marketplace.json`** — keep: `"version"` untouched (lane PRs carry a `changelog.d/` fragment only; the wave bumps); the description stays ≤ 600 chars with no `vX.Y.Z` token; change only `36 skills` → `37 skills` in place (`12 agent roles, 22 slash commands, 36 skills, 47 quality gate hooks`); pinned by: `scripts/check-doc-currency.sh` (description length ≤ 600 and the single-version-token rule — its skill-count patterns such as `and [0-9]+ skills` do NOT match this card, so the `36 skills` → `37 skills` edit is by hand and no script gates it), `scripts/check-version-bump.sh`.
- **`loomwright/docs/prompt-history-refs-baseline.json`** — keep: entries may only go down (`raise_check — the baseline itself may only go down`); add exactly one `"loomwright/skills/plain-language/SKILL.md": 0` entry, so the new SKILL.md must contain no history reference (no release/incident story); pinned by: `scripts/check-prompt-history-refs.sh`, `scripts/test-check-prompt-history-refs.sh`.
- **`loomwright/skills/agent-output/SKILL.md`** — keep: frontmatter `name: agent-output`; bump `version:`/`lastUpdated:` and let `check-skills-index-sync.sh --write` carry them into its index row (`| Agent Output | \`agent-output/\` |`); keep its five sections (`Always use 5 sections`) — reorder emphasis, do not drop a section any agent prompt cites.

- **`loomwright/capabilities.json`** — keep: generated output only — regenerate with `bash loomwright/scripts/build-capabilities.sh`, never hand-edit; mirror: its `skills[]` is built from every `skills/*/SKILL.md` (`# skills[] — frontmatter name, else the directory name.` in `loomwright/scripts/build-capabilities.sh`); pinned by: CI's `bash loomwright/scripts/build-capabilities.sh --check` (`capabilities.json is stale — run: bash loomwright/scripts/build-capabilities.sh and commit`).

## Closed enumerations touched

> Sibling grep at base `74679da721506f8efc50bc9e560541378b83e0e0`: `grep -rnF 'context-summarization' --exclude=CHANGELOG.md --exclude-dir=.git --exclude-dir=.supervisor .` (fixtures excluded) → hits in 17 files.

- **`plain-language`** (new skill dir; sibling: `context-summarization`) — must be named in:
  - `loomwright/docs/prompt-token-budgets.json` — the `.skills` object, one entry per skill dir (`"context-summarization": {"budget": 1972`) — extend.
  - `loomwright/docs/ARCHITECTURE_CONTRACTS.md` — §"Skill size ceilings" mirror table (`` `context-summarization` | 1972 | 1792 ``) — extend.
  - `loomwright/skills/SKILLS_INDEX.md` — one row per versioned SKILL.md (`check-skills-index-sync.sh`) — extend.
  - `loomwright/docs/prompt-history-refs-baseline.json` — one entry per scanned prompt file (`"loomwright/skills/context-summarization/SKILL.md"`) — extend.
  - `loomwright/capabilities.json` — generated `skills[]` (`"name": "context-summarization"`) — extend (by regeneration).
  - `loomwright/docs/command-parts/agent-help/guide.md` — illustrative skills tree ending `└── ...` — no change: a partial example, not a list of every skill.
  - `AGENT_GUIDELINES.md` — §"Skill References" table (already omits many skills, e.g. `rules`, `review-heal`) — no change: a partial pointer table, not a closed list.
  - `loomwright/agents/execute-manager.md`, `loomwright/skills/workflow-management/SKILL.md`, `loomwright/docs/loop-inventory/supervisor.md`, `loomwright/docs/rationale/subagents.md`, `loomwright/docs/rationale/supervisor.md`, `loomwright/docs/supervisor-legacy-phases.md`, `loomwright/docs/SPIKES/*.md`, `docs/evidence/qa-split-11b1-removal.md`, `.claude/agent-memory/…` — no change: each names that one skill by purpose, not a list of every skill.

## Pin mutations

`score.sh` must carry each literal below exactly once, so each row applies by script (`run-pin-mutations.sh`): the four criterion defaults `outcome_first=0`, `decision_stated=0`, `terms_explained=0`, `details_kept=0` (each criterion starts at 0 and is set to 1 only when it holds — the set for `outcome_first` is the single line containing `outcome_first=1`), the two counters `scored_count=$((scored_count+1))` (only after a sample is scored) and `not_scored=$((not_scored+1))` (only in the NOT_SCORED path; the average divides by `scored_count`), and each `NOT_SCORED` branch on one line carrying its reason literal `NOT_SCORED empty_report`, `NOT_SCORED no_keep_list`, `NOT_SCORED glossary_unreadable`. `selftest.sh` pins: a clean sample scores exactly `4/4`; a jargon-heavy sample (no summary, no decision line, unexplained terms, every must-keep literal present) scores exactly `1/4`; a plain sample missing one must-keep literal scores exactly `3/4`; an empty sample, a sample with no must-keep list and a run with an unreadable glossary each print `NOT_SCORED` with their reason and count in `not_scored:`; a run over one clean sample plus one empty sample prints `average: 4.00/4` (NOT_SCORED rows are left out of the average).

| Pin | Mutation (one line, applied to the code the pin protects) |
|-----|-------------------------------------------------------------|
| `loomwright/evals/plain-language-reports/lib/selftest.sh` — the jargon-heavy sample scores exactly 1/4 | flip `outcome_first=0` → `outcome_first=1` in `loomwright/evals/plain-language-reports/lib/score.sh` |
| `loomwright/evals/plain-language-reports/lib/selftest.sh` — the jargon-heavy sample scores exactly 1/4 | flip `decision_stated=0` → `decision_stated=1` in `loomwright/evals/plain-language-reports/lib/score.sh` |
| `loomwright/evals/plain-language-reports/lib/selftest.sh` — the jargon-heavy sample scores exactly 1/4 | flip `terms_explained=0` → `terms_explained=1` in `loomwright/evals/plain-language-reports/lib/score.sh` |
| `loomwright/evals/plain-language-reports/lib/selftest.sh` — a plain sample missing one must-keep literal scores exactly 3/4 | flip `details_kept=0` → `details_kept=1` in `loomwright/evals/plain-language-reports/lib/score.sh` |
| `loomwright/evals/plain-language-reports/lib/selftest.sh` — an empty sample prints `NOT_SCORED empty_report` | delete `NOT_SCORED empty_report` in `loomwright/evals/plain-language-reports/lib/score.sh` |
| `loomwright/evals/plain-language-reports/lib/selftest.sh` — a sample with no must-keep list prints `NOT_SCORED no_keep_list` | delete `NOT_SCORED no_keep_list` in `loomwright/evals/plain-language-reports/lib/score.sh` |
| `loomwright/evals/plain-language-reports/lib/selftest.sh` — an unreadable glossary makes every row `NOT_SCORED glossary_unreadable` | delete `NOT_SCORED glossary_unreadable` in `loomwright/evals/plain-language-reports/lib/score.sh` |
| `loomwright/evals/plain-language-reports/lib/selftest.sh` — the clean sample scores exactly 4/4 | delete `outcome_first=1` in `loomwright/evals/plain-language-reports/lib/score.sh` |
| `loomwright/evals/plain-language-reports/lib/selftest.sh` — clean + empty sample prints `average: 4.00/4` | flip `not_scored=$((not_scored+1))` → `scored_count=$((scored_count+1))` in `loomwright/evals/plain-language-reports/lib/score.sh` |

## Subtask Structure

| # | Title | Acceptance Criteria Subset | Est. Files (modify/create) | Skills | Status |
|---|-------|---------------------------|---------------------------|--------|--------|
| 1 | Plain-language rule, glossary, command + agent-output wiring, budgets, registries, changelog fragment | AC1–AC8, AC14 | 14 modify, 3 create | `skills/agent-output/SKILL.md`, `skills/quality-checklist/SKILL.md` | LAUNCHABLE |
| 2 | Readability eval: scorer, selftest, CI test, samples, before/after evidence | AC9–AC13 (and AC14's `ci-local --affected` for its own files) | 0 modify, 6 create | `skills/unit-testing/SKILL.md` | BLOCKED (by #1) |

### Subtask Contracts

```yaml
# Subtask 1
provides:
  - {kind: "file", path: "loomwright/skills/plain-language/SKILL.md"}
  - {kind: "symbol", path: "loomwright/skills/plain-language/SKILL.md", name: "name: plain-language"}
  - {kind: "file", path: "loomwright/skills/plain-language/glossary.json"}
  - {kind: "symbol", path: "loomwright/skills/plain-language/glossary.json", name: "follow-up draft"}
  - {kind: "symbol", path: "loomwright/skills/plain-language/glossary.json", name: "Your decision:"}
  - {kind: "symbol", path: "loomwright/skills/agent-output/SKILL.md", name: "skills/plain-language/SKILL.md"}
  - {kind: "symbol", path: "loomwright/commands/janitor.md", name: "skills/plain-language/SKILL.md"}
  - {kind: "symbol", path: "loomwright/docs/prompt-token-budgets.json", name: "plain-language"}
  - {kind: "file", path: "changelog.d/plain-language-rule-and-glossary.md"}
requires: []
lanes:
  - "loomwright/skills/plain-language/SKILL.md"
  - "loomwright/skills/plain-language/glossary.json"
  - "loomwright/skills/agent-output/SKILL.md"
  - "loomwright/skills/SKILLS_INDEX.md"
  - "loomwright/commands/automate.md"
  - "loomwright/commands/review-pr.md"
  - "loomwright/commands/supervisor.md"
  - "loomwright/commands/autonomous.md"
  - "loomwright/commands/backlog.md"
  - "loomwright/commands/janitor.md"
  - "loomwright/docs/prompt-token-budgets.json"
  - "loomwright/docs/ARCHITECTURE_CONTRACTS.md"
  - "loomwright/docs/prompt-history-refs-baseline.json"
  - "loomwright/.claude-plugin/plugin.json"
  - "loomwright/capabilities.json"
  - ".claude-plugin/marketplace.json"
  - "changelog.d/plain-language-rule-and-glossary.md"
external_requires: []

# Subtask 2
provides:
  - {kind: "file", path: "loomwright/evals/plain-language-reports/README.md"}
  - {kind: "file", path: "loomwright/evals/plain-language-reports/lib/score.sh"}
  - {kind: "symbol", path: "loomwright/evals/plain-language-reports/lib/score.sh", name: "NOT_SCORED"}
  - {kind: "file", path: "loomwright/evals/plain-language-reports/lib/selftest.sh"}
  - {kind: "file", path: "loomwright/scripts/test-plain-language-eval.sh"}
  - {kind: "file", path: "docs/evidence/plain-language-readability.md"}
  - {kind: "symbol", path: "docs/evidence/plain-language-readability.md", name: "## Before scores"}
  - {kind: "symbol", path: "docs/evidence/plain-language-readability.md", name: "## After scores"}
requires:
  - {from: "1", kind: "file", path: "loomwright/skills/plain-language/glossary.json"}
  - {from: "1", kind: "symbol", path: "loomwright/skills/plain-language/glossary.json", name: "Your decision:"}
lanes:
  - "loomwright/evals/plain-language-reports/**"
  - "loomwright/scripts/test-plain-language-eval.sh"
  - "docs/evidence/plain-language-readability.md"
external_requires:
  - "jq (already on PATH in CI and on macOS)"
  - "a live Claude Code session with the changed plugin loaded (e.g. `claude --plugin-dir ./loomwright`) for the after-captures and AC13 — may be unavailable to a worker; then NOT_SCORED / no Validation 3 verdict line"
```

**Subtask 1 notes:** the SKILL.md frontmatter carries `name`, `description`, `version`, `lastUpdated`; keep it short (it is read on demand at report time). The glossary schema: `{"schema_version": 1, "labels": {"done": "Done:", "not_done": "Not done:", "decision": "Your decision:", "details": "Details"}, "terms": [{"term": "<internal term>", "plain": "<everyday phrase>", "case_sensitive": <bool, optional>}]}` — `READY`/`ESCALATED` case-sensitive. The command pointer line (one per doc, no new `###`/`####` heading) says the final report follows `skills/plain-language/SKILL.md` and that result blocks/run files/`PARK:` lines stay as they are. Budgets: raise only what breaches, to live measured + ~10%, with the mirror row; the new skill dir starts at measured + ~10%.

**Subtask 2 notes:** `score.sh [<samples dir>]` prints one row per sample (`<sample> <N>/4 <criteria flags>` or `<sample> NOT_SCORED <reason>`) then `average: <x>/4` and `not_scored: <n>`; it always exits 0 (advisory, never a merge gate — requirement non-goal), except usage errors. `selftest.sh` builds fixtures in `mktemp -d` and asserts the three pins above plus a clean sample scoring exactly 4/4, a jargon-heavy sample scoring exactly 1/4 and the other pins in `## Pin mutations`. `loomwright/scripts/test-plain-language-eval.sh` sources `hermetic-test-env.sh` as its first executable line (`check-test-hermetic.sh`) and runs `selftest.sh`. Before samples: real final reports from runs on this repository (session transcripts), home paths → `<home>`, nothing from other projects.

## Context Pack

### Pack 1
- check: bash scripts/ci-local.sh --affected
- loomwright/skills/agent-output/SKILL.md:1-20 — frontmatter + Quick Rules to rewrite summary-first
- loomwright/skills/agent-output/SKILL.md:24-50 — the Context Read section that leads with paths and Beads IDs
- loomwright/docs/prompt-token-budgets.json:1-6 — `raise_rule` and entry shape
- loomwright/docs/prompt-token-budgets.json:47-82 — `agent-output` skill row and the commands block
- loomwright/scripts/build-capabilities.sh:560-575 — the `skills[]` generator (`--check` in CI)
- loomwright/docs/ARCHITECTURE_CONTRACTS.md:712-775 — §"Skill size ceilings" / §"Command size ceilings" mirror tables
- loomwright/skills/SKILLS_INDEX.md:15-25 — Workflow table with the Agent Output row
- loomwright/skills/SKILLS_INDEX.md:63-71 — `**Total: 36 skills**`
- loomwright/commands/janitor.md:40-50 — report-back step and See Also, where the pointer lands
- loomwright/.claude-plugin/plugin.json:1-6 — description card with the skill count

### Pack 2
- check: bash loomwright/scripts/test-plain-language-eval.sh
- loomwright/evals/phase45-reviewer/README.md:1-40 — suite README shape and honest-limits style
- loomwright/evals/coordinator-model/README.md:1-40 — deterministic grader pattern
- loomwright/scripts/test-skills-index-companion.sh:20-30 — hermetic-test-env.sh first-line convention

## Parallelism Analysis

### Dependency Graph
```
Subtask 2 ──→ Subtask 1
```

### File Overlap Matrix

| Group A | Group B | Overlapping Files | Serialize? |
|---------|---------|-------------------|------------|
| Subtask 1 | Subtask 2 | none | YES (Subtask 2 requires `glossary.json` from Subtask 1) |

### Batch Plan
- **Batch 1:** Subtask 1
- **Batch 2:** Subtask 2 (after Subtask 1)
- **Recommended workers:** 1
- **Estimated batches:** 2

## Skill References

| Subtask | Skills |
|---------|--------|
| 1 | `skills/agent-output/SKILL.md`, `skills/quality-checklist/SKILL.md` |
| 2 | `skills/unit-testing/SKILL.md` |

## Risk Assessment

| Risk | Impact | Mitigation |
|------|--------|------------|
| Feasibility (Phase 2.5): ~23 files exceed one worker's `context-bound` bound | MEDIUM | Split into 2 dependency-ordered subtasks (rule/wiring, then eval) |
| Feasibility (Phase 2.5): four paths outside the requirement's Touches (history-refs baseline, CI self-test, evidence file, `capabilities.json`) | HIGH | Recorded in `## Scope widening` with `decision: pending-coordinator`; without the baseline entry `check-prompt-history-refs.sh` fails CI |
| Feasibility (Phase 2.5): live captures (after-samples, AC13 excerpt) need a session with the change installed, which a worker may not be able to start | MEDIUM | Missing after-captures are listed "not captured" in the evidence file by hand (never fed to the scorer); no Validation 3 verdict line is written without a real excerpt — the owner runs it |
| `automate.md` has 4 proxy tokens of budget headroom; `janitor` 31, `backlog` 79 | MEDIUM | Raise per `raise_rule` (live measured + ~10%, mirror row, one-line note) in the same change |
| A new `###` heading in a loop-inventoried command doc breaks `test-loop-inventory.sh` | MEDIUM | Pointer is a plain line, never a `###`/`####` heading |
| Over-correction: plain summary hides a needed detail (PR link, failing check name) | MEDIUM | SKILL.md requires every technical item under `Details`; the eval's `details_kept` criterion penalizes a missing must-keep literal (AC10) |
| Common glossary words (`lane`, `park`, `heal`) appear in ordinary English and inflate `terms_explained` misses | LOW | Word-boundary matching; `case_sensitive` for `READY`/`ESCALATED`; the eval is advisory |
| Before-samples taken from session transcripts could carry private paths or other projects' content into a public repo | MEDIUM | Only this repository's runs; home paths → `<home>`; review each sample before commit |
| A model drifts back to jargon in long sessions | LOW | Out of reach of a prompt rule; Part B measures it |

## Configuration
- **Workers:** 1
- **Mode:** sequential
- **Estimated batches:** 2
- **Base Branch:** main
- **Split reason:** context-bound

## Handoff
```
/supervisor job: .supervisor/jobs/pending/2026-12-12-plain-language-rule-and-glossary.md
```

## Outcome
- **Status:** completed_with_escalation
- **Completed:** 2026-12-12T08:44:55Z
- **PR:** https://github.com/vikashruhilgit/loomwright/pull/1171
- **Branch:** feature/plain-language-rule-and-glossary
- **Files changed:** 33 (includes lane L8's PR #1166 commits on this lane's base)
- **Heal loop ran:** true
- **Heal decision:** ESCALATED
- **Heal iterations:** 3
- **Heal reason:** max_iterations_reached
- **Heal remaining issues:** 2
- **Red team advisory:** disabled
- **Until-mergeable dispatched:** false
- **Test guard:** armed
- **Summary:** Rule, glossary, six command pointers, agent-output summary-first rule and the readability eval shipped; 3 heal rounds fixed 6 findings and CI went green on e5c7e51f. The final-fix verification of 6352e3d0 found a HIGH scorer regression (prose after a heading+fenced result block is hidden from terms_explained) and a MEDIUM --help range drift; both left for the owner (PR comment posted). After-scores and the live excerpt (Validation 3/4) are pending for the owner.

## Not verified
- **live final report of the six commands** — no live session with the changed plugin was started (subtask 1)
- **after-sample scores (Validation 4)** — no live session started; pending for owner (subtask 2)
- **live /backlog or /review-pr excerpt (Validation 3)** — same; no verdict line written (subtask 2)
- **PR body link to evidence file** — PR opened at finalize (subtask 2)
