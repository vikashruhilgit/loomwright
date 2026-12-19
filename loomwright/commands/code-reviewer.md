---
description: Review code changes with LSP diagnostics, issue categorization, and pattern detection
effect: outward
needs: [git]
exclusive: false
subcommands: []
flags: [--project]
---

!`git diff --stat HEAD~1`
!`git log --oneline -5`

# Command: /code-reviewer

## Usage

```
/code-reviewer [files] [--project /path/to/project]
```

## Parameters

- **files** (optional): Specific files to review
  - Example: `/code-reviewer src/components/DarkMode.tsx`
  - Example: `/code-reviewer src/`
  - If omitted, reviews recent changes from git diff

- **--project** (optional): Explicit project path (overrides auto-detect)
  - Example: `/code-reviewer --project ~/my-project`

## What This Does

1. **Auto-detects your project** by finding CLAUDE.md
2. **Auto-detects Beads** — if `.beads/` is present AND `bd --version` succeeds, runs the Beads workflow (claim task, comment, close). Otherwise proceeds without any `bd` commands and relies on the CODE_REVIEW_RESULT block as the sole output channel. Beads integration is opt-in via the presence of `.beads/`.
3. **Reads project patterns** from CLAUDE.md
4. **Reads review rules** from optional `REVIEW.md` (falls back to CLAUDE.md), and the project's applicable **house rules** (advisory; skipped when Supervisor already passed them in) — then answers each one in `house_rule_verdicts`: `followed` / `violated` / `conflicts_with_requirement` / `not_applicable`, with a one-line reason. A verdict never changes the decision.
5. **Reviews specified files** or recent git changes
6. **Selects review mode automatically** based on trigger paths:
   - `diff_review` (default): normal code change.
   - `consistency_audit` (triggered): diff touches mirrored prompts, plugin metadata, skills, hooks, docs, or CLAUDE.md — scope auto-expands and repo-consistency checks run.
7. **Flags issues** against code patterns with category tagging (new / pre_existing / nit / drift):
   - Type safety violations (verified via LSP language server diagnostics)
   - Security concerns
   - Performance issues
   - Pattern inconsistencies
   - Repo drift (mirrored-prompt, version, count, workflow, hooks-parity, wording) — audit mode only
8. **Validates CLAUDE.md accuracy** (flags outdated patterns against actual codebase)
9. **Enforces domain-specific rules:**
   - **Frontend:** Design-system components, accessibility (WCAG 2.1 AA), responsive design, and the static interaction-behaviour lens (below)
   - **Backend:** Framework-specific patterns (NestJS, Next.js API, API Gateway)
10. **Detects new patterns** for CLAUDE.md proposal
11. **Provides structured feedback** with suggestions + a `CODE_REVIEW_RESULT` block (schema v3) — always emitted
12. **Enforces read-only mode** (permissionMode: plan — reviewer never modifies files)

## Example Output

### `diff_review` (default) — ordinary code change

```
Done: Reviewed the dark mode change; it is not ready yet.
Not done: two serious problems to fix first, in the theme hook and in reading the saved setting
Your decision: none — fix the two problems, then review again

## Details

## PROJECT CONTEXT
Working on: ~/my-app
Patterns Found: Context API for state, Jest for testing, Tailwind dark: mode

## Code Review Decision: FAIL
Review mode: diff_review

## REVIEW SCOPE
Files Reviewed: src/components/DarkMode.tsx, src/hooks/useDarkMode.ts
Changes: 156 additions, 34 deletions

## FINDINGS

### ⚠️ Issues Found
1. TypeScript: Missing type annotation on `theme` parameter `new` HIGH
   - Location: src/hooks/useDarkMode.ts:12
   - Fix: Add `theme: 'light' | 'dark'` type

2. Security: localStorage not validating input `new` HIGH
   - Location: src/components/DarkMode.tsx:45
   - Fix: Sanitize localStorage value before using

### ✅ Strengths
- Context API usage matches existing patterns
- Test coverage 87% (above 80% threshold)
```

And the machine-readable block (always emitted):

```yaml
CODE_REVIEW_RESULT:
  schema_version: 3
  review_mode: diff_review
  audit_focus: []
  trigger_paths_detected: []
  scope_expanded: []
  files_checked:
    - src/components/DarkMode.tsx
    - src/hooks/useDarkMode.ts
  decision: FAIL
  issues:
    - severity: HIGH
      category: new
      file: src/hooks/useDarkMode.ts
      line: 12
      description: Missing type annotation on `theme` parameter
      suggestion: Add `theme: 'light' | 'dark'` type
    - severity: HIGH
      category: new
      file: src/components/DarkMode.tsx
      line: 45
      description: localStorage value used without validation
      suggestion: Sanitize before use
  contract_impact: none
  summary: 2 HIGH new issues block PASS; strengths noted.
```

### `consistency_audit` — touched a mirrored agent prompt

```
Done: Checked that the reviewer prompt change still matches every file that copies it; all agree.
Not done: nothing
Your decision: none

## Details

## Code Review Decision: PASS
Review mode: consistency_audit (focus: mirrored_prompt, plan_prompt)
Triggers: loomwright/agents/code-reviewer.md
Scope expanded: loomwright/commands/code-reviewer.md, loomwright/.claude-plugin/plugin.json, .claude-plugin/marketplace.json, CLAUDE.md, README.md

## Consistency Summary
All authoritative version strings equal (11.1.2). Mirrored prompt thin-wrapper sentinel present; no canonical sections re-embedded. Counts consistent (12 agents, 47 skills, 10 hook entries). No workflow contradictions detected.

- mirrored_prompts: pass
- version_strings: pass
- counts: pass
- workflow_alignment: pass
- hooks_parity: pass
```

Machine-readable block:

```yaml
CODE_REVIEW_RESULT:
  schema_version: 3
  review_mode: consistency_audit
  audit_focus: [mirrored_prompt, plan_prompt]
  trigger_paths_detected:
    - loomwright/agents/code-reviewer.md
  scope_expanded:
    - loomwright/commands/code-reviewer.md
    - loomwright/.claude-plugin/plugin.json
    - .claude-plugin/marketplace.json
    - CLAUDE.md
    - README.md
  files_checked:
    - loomwright/agents/code-reviewer.md
    - loomwright/commands/code-reviewer.md
    - loomwright/.claude-plugin/plugin.json
    - .claude-plugin/marketplace.json
    - CLAUDE.md
    - README.md
  consistency_checks:
    mirrored_prompts: pass
    version_strings: pass
    counts: pass
    workflow_alignment: pass
    hooks_parity: pass
  consistency_summary: >
    All authoritative version strings equal (11.1.2). Thin-wrapper sentinel present.
    Counts consistent. No workflow contradictions.
  decision: PASS
  issues: []
  contract_impact: none
  summary: Repo-consistency audit passed for loomwright/agents/code-reviewer.md change.
```

**Final report and questions:** Read `${CLAUDE_PLUGIN_ROOT}/skills/plain-language/SKILL.md` before writing the final report or asking the owner a question, and follow it (plain summary first, technical items under `Details`); the `## Code Review Decision:` line and the `CODE_REVIEW_RESULT` block stay exactly as they are, and the block is still always emitted.

---

## How to Use This Plugin Command

### Step 1: Make Your Changes
```bash
cd /path/to/your/project
# Edit files...
```

### Step 2: Run Code Reviewer
```bash
/code-reviewer src/components/  # Review component changes
# or
/code-reviewer  # Auto-review recent git changes
```

### Step 3: Address Feedback
- Fix issues flagged by reviewer
- Add tests if coverage is low
- Verify types with `npm run type-check`

### Step 4: Next Steps
- If more code changes: Run `/code-reviewer` again
- When Beads is active AND review passes: the Beads subtask is updated with PASS automatically
- When Beads is not active: the CODE_REVIEW_RESULT block is the decision channel for any calling automation
- When done: Use commit skill to create conventional commits

---

## Domain-Specific Reviews

The code reviewer automatically applies domain-specific checks based on the files being reviewed:

### Frontend Code (React/Vue/Angular/Svelte)
When reviewing UI components, the reviewer checks:
- **Design System:** Flags raw HTML elements (`<button>`) when design-system components (`<Button>`) exist
- **Accessibility:** Verifies WCAG 2.1 AA compliance (alt text, aria-labels, keyboard navigation, color contrast)
- **Responsive Design:** Checks mobile-first approach, consistent breakpoints, fluid layouts
- **Component Reusability:** Detects duplicate UI patterns and suggests extraction
- **Type Safety:** Validates typed props for all components
- **Interaction behaviour (static lens):** questions decided by reading the diff, never deferred as "runtime" — `focus_on_unmount`, `busy_state_cleared`, `async_state_distinct`, `unsaved_exit_parity`, `state_reset_on_input_change`, `actionable_failure_persists`. A hit is an ordinary finding under the usual severity rules. Only a property that needs a rendered page or a real run (layout at a width, computed contrast, real timing) goes in `cannot_determine`, each entry with a one-line reason naming what would have to run; the hook rejects an empty one. Canonical wording: the agent prompt's Review Process step 3.

**Skill Reference:** `skills/frontend-ui/SKILL.md`

### Backend Code (NestJS/Next.js API/API Gateway)
When reviewing server-side code, the reviewer applies:
- **NestJS:** Guard patterns, service architecture, controller structure, Drizzle ORM usage
- **Next.js API Routes:** Route handlers, request validation, error handling
- **API Gateway:** Auth middleware, proxy patterns, rate limiting, correlation IDs

**Skill References:**
- `skills/error-handling/SKILL.md`
- `skills/unit-testing/SKILL.md`
- Framework-specific skills (NestJS, Next.js API routes, API Gateway) from the stackpack@atelier plugin, when installed

### Mixed Projects
For full-stack projects, the reviewer:
1. Detects file type (frontend vs backend)
2. Applies relevant skills automatically
3. Validates consistency across both domains

### Disabling Domain Checks
If a project has custom patterns that conflict with skill guidelines:
- Add patterns to `CLAUDE.md` (takes precedence over skills)
- Or (when Beads is active) remove skill reference from the Beads task's acceptance criteria

## Troubleshooting

- **"bd: command not found" appears mid-run:** Expected if `.beads/` is present but `bd` CLI is not installed. The reviewer's detection requires BOTH to succeed; if either fails, Beads mode is bypassed silently. If you see this message, install `bd` or remove `.beads/` to make the bypass explicit.
- **CODE_REVIEW_RESULT missing in output:** Report the run — every invocation must emit one, regardless of Beads state.

---

## See Also

- `/orchestrator` — Plan work by breaking goals into tasks
- `/commit` — Create conventional commits with Beads linking
- `/agent-help` — List all commands

---

<!-- thin-wrapper: canonical prompt lives in loomwright/agents/code-reviewer.md -->

## Agent Prompt

The canonical prompt lives in `loomwright/agents/code-reviewer.md`. This command file is intentionally a thin wrapper — all review policy (review modes, scope expansion, repo consistency audit, severity rules, output schema, decision matrix) is defined there. Do not re-embed `## Role:` or `## Quality Checklist` sections here; the sync check (`scripts/check-command-sync.sh`) will fail.

**Seat routing.** The review is the `code_reviewer` seat: run `resolve-routing.sh seat code_reviewer` and follow `docs/PROVIDER_ROUTING.md` §"Routed seat protocol". On `PROVIDER=claude` the review runs as written, unchanged. On another provider only the review analysis goes out (the diff and review prompt in, a `CODE_REVIEW_RESULT` back, validated with `validate-code-review-result.py --raw`); the Beads claim/comment/close steps and reporting to the user stay on the Claude main thread. On a non-`ok` result or failed validation, the review runs as written and one `seat_routing code_reviewer provider=<p> reason=<r>` line is logged.
