# Supervisor Job: The remaining user-facing commands report to the owner in plain words

## Environment
- **Project:** ~/studio-work/loomwright-lanes/automate-2026-12-17-202218/L5
- **CLAUDE.md:** ✓ Found (fresh)
- **Git:** clean (0 files), branch: main
- **GitHub CLI:** ✓ Authenticated
- **Blockers:** 0 | **Warnings:** 0
- **Source requirement:** .supervisor/requirements/2026-11-13-220045-remaining-commands-use-plain-language.md
- **Base commit:** a0e5a71d2a812215e2a695a812a429d4bc8127fb

> **Lane note:** this checkout is lane `L5` of the `--parallel 5` wave `automate-2026-12-17-202218` (per-PR mode). The PR carries a `changelog.d/` fragment and NO version bump (lane PRs never bump). Sibling lanes L6/L7 work on unrelated items (gate condition 4, armed-run write guard) and touch none of this item's files.

## Feasibility

| # | Check | Verdict | Detail |
|---|-------|---------|--------|
| 1 | Tech Stack Compatibility | GO | Markdown prompt edits, one bash test, two JSON/markdown budget tables — all existing formats. |
| 2 | Dependency Availability | GO | The dependency story (the plain-language rule and glossary) is done: `loomwright/skills/plain-language/SKILL.md` and `glossary.json` exist on main, and six commands already carry its pointer. |
| 3 | Architecture Fit | GO | Follows the exact pattern the first story used: one `Final report` pointer line per command doc, pinned by `loomwright/scripts/test-plain-language-eval.sh`. |
| 4 | Scope vs Supervisor Capability | GO | ~20 files but each change is a few lines; single subtask (all of them share the two budget files). |
| 5 | Hard Blockers | CAUTION | The plan needs 7 paths outside the requirement's `## Touches` (5 more user-facing command docs that the requirement's "any user-facing command" criterion covers, the pointer test, and the Validation 2 evidence file) — recorded under `## Scope widening` for the coordinator. |

**Overall Verdict:** CAUTION

## Task
**Goal:** Every user-facing Loomwright command not wired by the first plain-language story points its final report and its owner questions at the shared plain-language rule, so the whole plugin opens its reports with a plain-words summary.

**Problem Statement:**
The owner needs every command's report to lead with the outcome and the decision in everyday words because the plugin should speak one way, not only in the six most-used commands.
Currently, only `/automate`, `/autonomous`, `/backlog`, `/janitor`, `/review-pr` and `/supervisor` carry the `**Final report:**` pointer to `skills/plain-language/SKILL.md`; the other user-facing commands lead with technical detail (for example `/product-owner`'s Output Format opens with `## Context Read` and an absolute project path). This causes reports the owner must decode.
Success looks like: every user-facing command doc except the static `/agent-help` listing carries the pointer, `/product-owner`'s output template opens with the plain summary, a test fails when any command doc loses (or never gets) the pointer, machine-read outputs are byte-identical, and every budget gate is green.

**Which commands (planning decision, requirement §Assumptions):** covered = the 15 user-facing command docs without the pointer today: `capability-check`, `code-reviewer`, `dreaming`, `handoff`, `insights`, `launch-pad`, `obsidian`, `orchestrator`, `pr-postmortem`, `product-owner`, `propose`, `red-team-reviewer`, `rules`, `setup`, `telemetry`. Excluded = `agent-help` only: it prints a static command listing with no outcome, nothing left undone and no owner decision, which is the requirement's Non-goal "Commands that print no report to the owner". Agent prompts (`loomwright/agents/*.md`) are not edited (requirement Non-goal 2).

## Acceptance Criteria
- [ ] **AC1 (report opens plain — every covered command).** Given each of the 15 covered command docs under `loomwright/commands/`, when it is read, then it carries exactly one pointer line that starts with `**Final report and questions:**`, tells the model to Read `${CLAUDE_PLUGIN_ROOT}/skills/plain-language/SKILL.md` before writing its final report or asking the owner a question and to follow it (plain summary first — outcome, what is not done, what the owner must decide — technical items under `Details`), and names that command's own machine-read outputs that stay exactly as they are (e.g. `LAUNCH_PAD_RESULT`, `CODE_REVIEW_RESULT`, `RED_TEAM_RESULT`, `CAPABILITY_REPORT`, the `HANDOFF` section, the `po_gate:` line, question `header` codes, script output the command already prints "as is"). The line contains no version string, PR number, date or story reference (the history-refs gate). It is placed where the doc's report/output guidance lives (beside its `## Output`/report section when it has one, else after its usage/steps), mirroring the six existing lines such as the one in `loomwright/commands/automate.md`.
- [ ] **AC2 (`/product-owner` template leads with the summary).** Given `loomwright/commands/product-owner.md` §"Output Format", when its markdown template is read, then it opens with the three summary labels from `glossary.json` `.labels` (`Done:` / `Not done:` / `Your decision:`, each on its own line, in that order) followed by a `## Details` heading, and the existing `## Context Read` section and everything after it sit under `Details` unchanged (tests pin `## Context Read` and `**Output (appended to Context Read section):**`). The `po_gate: needs_owner (<n> flags)` last-line rule is unchanged. `loomwright/agents/product-owner.md` keeps its own Output Format unedited (requirement Non-goal 2): the agent side is already covered by `skills/agent-output/SKILL.md`, which tells every agent to open with the same plain summary.
- [ ] **AC3 (questions use plain phrases).** Given every literal owner-question text a covered command doc spells out (the `question` / option text of an `AskUserQuestion` example — e.g. `/telemetry`'s "Found a repo-relative telemetry-consent.json…" import question), when it contains a term listed in `loomwright/skills/plain-language/glossary.json` `.terms` without an explanation, then that text is reworded to the term's `plain` phrase or explains the term in parentheses on first use — unless the text is under an exact-wording rule (AC5) or a test pins it (leave it and list it in the evidence file with the reason). Question `header` codes are never changed.
- [ ] **AC4 (machine-read output byte-identical).** Given the PR diff, then no line inside a fenced block that defines a `*_RESULT` block, a `PARK:` line, the `po_gate:` line or any other parsed line is deleted or changed, no command frontmatter line is changed, and `bash loomwright/scripts/build-capabilities.sh --check` passes; only prose and owner-facing template text changes.
- [ ] **AC5 (an exact-wording rule wins).** Given a covered command whose doc (or its `loomwright/docs/command-parts/<stem>/` parts) already requires text to be shown verbatim — `/setup`'s memory disclosure (`**Show it verbatim**`, `docs/command-parts/setup/memory.md`), `/dreaming`'s `decline(/dreaming)` message, `/rules`' advisory reader output, `/telemetry`'s abort message and dry-run issue body — when this lands, then that verbatim text and its rule are unchanged, and the command's pointer line says that text stays verbatim (a plain sentence may go above it).
- [ ] **AC6 (budgets).** Given the PR branch, when `bash scripts/check-token-budget.sh` runs, then it exits 0: every command whose weight now exceeds its ceiling has `loomwright/docs/prompt-token-budgets.json` `.commands[<stem>]` raised to live measured + ~10% (`budget` and `measured` set, `note` one line under 200 chars with no history reference) AND its mirror row in `loomwright/docs/ARCHITECTURE_CONTRACTS.md` §"Command size ceilings" changed in the same edit to the same two numbers (the JSON `raise_rule`). Expected raises from the measured headroom: `red-team-reviewer`, `code-reviewer`, `orchestrator` at least.
- [ ] **AC7 (the pointer is pinned for every command).** Given `loomwright/scripts/test-plain-language-eval.sh`, when it runs, then its pointer check iterates every `loomwright/commands/*.md` (a glob, not a hand list) plus `skills/agent-output/SKILL.md`, skips only an explicit exempt list holding `agent-help` with a one-line reason comment, and prints `FAIL: loomwright/<file> lost its reference to skills/plain-language/SKILL.md` and exits 1 for any non-exempt doc lacking `/skills/plain-language/SKILL.md`; it still runs the scorer selftest and passes its exit code through. A new command doc added later is therefore covered with no list edit.
- [ ] **AC8 (fragment, no bump).** Given the PR diff, then `changelog.d/remaining-commands-use-plain-language.md` exists in the `changelog.d/README.md` format with `<!-- bump: minor -->`, and no version file (`loomwright/.claude-plugin/plugin.json`, `.claude-plugin/marketplace.json`, `CHANGELOG.md`) is touched.
- [ ] **AC9 (Validation 2 — two live reports, evidence file).** Given the PR branch, then a committed evidence file `docs/evidence/remaining-commands-use-plain-language.md` exists and the PR body links to it. It either (a) quotes, in fenced blocks, the opening of the final report of two covered commands (e.g. `/handoff` and `/setup status`) captured from a live session with this branch's plugin installed (e.g. `claude -p --plugin-dir loomwright "/loomwright:handoff"`), with home paths replaced by `<home>`, each preceded by the column-0 line `Verdict: PASS for 2026-11-13-220045-remaining-commands-use-plain-language Validation 2` only when that opening actually starts with the `Done:` / `Not done:` / `Your decision:` summary; or (b) when no live capture was possible, says so plainly, gives the exact steps for the owner to capture it, and carries NO `Verdict:` line (never a claimed pass without the captured output). It also lists any question text AC3 left unchanged, with the reason.
- [ ] **AC10 (CI gates).** Given the PR branch, when `bash scripts/ci-local.sh --affected` runs, then it passes, including `check-token-budget.sh`, `check-prompt-history-refs.sh`, `check-doc-currency.sh`, and every test that pins a changed command doc (listed per file in `## Touched-file invariants`).

**Evidence rule:** AC9's evidence lives in the committed `docs/evidence/remaining-commands-use-plain-language.md`, never only in the PR body.

## Scope widening
- loomwright/commands/code-reviewer.md
- loomwright/commands/red-team-reviewer.md
- loomwright/commands/orchestrator.md
- loomwright/commands/obsidian.md
- loomwright/commands/telemetry.md
- loomwright/scripts/test-plain-language-eval.sh
- docs/evidence/remaining-commands-use-plain-language.md
- accepted: LP-SCOPE 2026-12-19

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

How the brief honors them: the pointer test derives the command list from the `commands/` directory (AC7) instead of restating it; the changelog fragment and evidence file state no count of commands; each budget raise updates JSON and mirror row in the same edit (AC6).

## Executable Acceptance
- corpus-task: doc-currency-green
- corpus-task: version-consistent

## File Impact Map

| Group | Files to Modify (lines at base) | Files to Create | Confidence |
|-------|----------------|-----------------|------------|
| command docs (Touches) | `loomwright/commands/handoff.md` (59), `loomwright/commands/setup.md` (332), `loomwright/commands/launch-pad.md` (269), `loomwright/commands/product-owner.md` (724 — the command doc is the single home of its own Output Format template; the change is a few template lines), `loomwright/commands/pr-postmortem.md` (84), `loomwright/commands/rules.md` (203), `loomwright/commands/dreaming.md` (208), `loomwright/commands/propose.md` (149), `loomwright/commands/insights.md` (158), `loomwright/commands/capability-check.md` (203) | — | HIGH |
| command docs (scope widening) | `loomwright/commands/code-reviewer.md` (260), `loomwright/commands/red-team-reviewer.md` (215), `loomwright/commands/orchestrator.md` (293), `loomwright/commands/obsidian.md` (66), `loomwright/commands/telemetry.md` (273) | — | HIGH |
| budgets | `loomwright/docs/prompt-token-budgets.json` (83), `loomwright/docs/ARCHITECTURE_CONTRACTS.md` (1071 — the §"Command size ceilings" mirror table is the single home of the mirror rows; only rows change) | — | HIGH |
| pointer test | `loomwright/scripts/test-plain-language-eval.sh` (36) | — | HIGH |
| release + evidence | — | `changelog.d/remaining-commands-use-plain-language.md`, `docs/evidence/remaining-commands-use-plain-language.md` | HIGH |

> **Validator-owned surfaces:** `scripts/check-token-budget.sh` scans every `loomwright/commands/<stem>.md` plus `loomwright/docs/command-parts/<stem>/*.md` against `.commands` in the budget JSON and the mirror table — both are in the map. `scripts/check-doc-currency.sh` and `scripts/check-prompt-history-refs.sh` scan the command docs; no count or history reference is added.

**Module layout:** no new responsibility needs a new module. The one new rule (every command doc points at the plain-language skill) lives in the existing shared skill `loomwright/skills/plain-language/SKILL.md` (reused, unchanged); each command doc gains only a pointer. The pin lives in the existing `loomwright/scripts/test-plain-language-eval.sh` (36 lines), extended, not copied.

**Total estimated files:** 18 modify + 2 create

## Touched-file invariants

> Grounded at base `a0e5a71d2a812215e2a695a812a429d4bc8127fb`. Every worker re-checks the entries for the files in its lanes before hand-back.

- **`loomwright/scripts/test-plain-language-eval.sh`** — keep: the hermetic preamble `. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/hermetic-test-env.sh"` and `set -u`; the jq precondition `command -v jq >/dev/null 2>&1`; the selftest pass-through `bash "$SELFTEST"; rc=$?` and the final `exit "$rc"`; a pointer failure still exits 1 after the selftest runs (`[ "$ptr_fail" -eq 0 ] || exit 1`). reuse: the existing match `grep -qF '/skills/plain-language/SKILL.md'` and failure message `lost its reference to skills/plain-language/SKILL.md` (keep both literals). fired by: CI's self-test loop over `loomwright/scripts/test-*.sh`. Run it under `bash` (macOS bash 3.2: no `mapfile`, no associative arrays; use a `case` on the stem for the exempt list).
- **`loomwright/docs/prompt-token-budgets.json`** — keep: valid JSON with the top-level `raise_rule` and `proxy_bytes_per_token` unchanged; each `.commands[<stem>]` keeps exactly the keys `budget`, `measured`, `note`. mirror: every changed `.commands[<stem>]` row equals its row in `loomwright/docs/ARCHITECTURE_CONTRACTS.md` §"Command size ceilings" (row form `` | `handoff` | 1721 | 1564 | ``), budget AND measured cells — `scripts/check-token-budget.sh` checks both. pinned by: `scripts/check-token-budget.sh`, `scripts/test-check-token-budget.sh`.
- **`loomwright/docs/ARCHITECTURE_CONTRACTS.md`** — keep: the table heading `### Command size ceilings` and its row order (alphabetical by stem); change only the cells of raised rows.
- **`loomwright/commands/product-owner.md`** — keep: `**Output (appended to Context Read section):**` (awk-anchored by `loomwright/scripts/test-rule-conformance-seam.sh`), the `## Context Read` heading itself (no test greps it, but AC2 keeps it so the section stays recognisable), the `po_gate: needs_owner (<n> flags)` rule, and `**Standard Output Format:** See \`skills/agent-output/SKILL.md\``. pinned by: `test-lane-policy.sh`, `test-non-interactive-gates-seam.sh`, `test-pr-body-evidence-seam.sh`, `test-product-seam.sh`, `test-requirement-shape.sh`, `test-rule-conformance-seam.sh` (all under `loomwright/scripts/`) — run each.
- **`loomwright/commands/launch-pad.md`** — keep: the single `> **Section files:**` line (`test-launch-pad-split.sh` counts it), every `launch-pad-phase.sh` phase line (`test-launch-pad-phase.sh`), and the rule that `LAUNCH_PAD_RESULT` is the LAST structured output (the plain summary goes before it, never after). pinned by: `15-source-requirement.sh`, `test-closed-enum-pins-seam.sh`, `test-design-decisions.sh`, `test-launch-pad-phase.sh`, `test-launch-pad-split.sh`, `test-loop-inventory.sh`, `test-non-interactive-gates-seam.sh`, `test-pr-body-evidence-seam.sh`, `test-rule-conformance-seam.sh` — run each.
- **Routed-seat role markers** — `loomwright/scripts/resolve-routing.sh` `seats` names a role marker a routed provider's final text must contain: `CODE_REVIEW_RESULT` (code-reviewer, validated with `validate-code-review-result.py --raw`), `RED_TEAM_RESULT` (red-team-reviewer), `CAPABILITY_REPORT` (capability-check), `Recurring` (dreaming), `HANDOFF` (product-owner). keep: each marker present in the final text; the plain summary sits above it, and each of these five commands' pointer line names its marker among the outputs that stay as they are.
- **`loomwright/commands/code-reviewer.md`** — keep: both `CODE_REVIEW_RESULT:` template blocks byte-identical and the rule that the block is always emitted. pinned by: `test-automate-trail.sh`, `test-reviewer-interaction-lens.sh`.
- **`loomwright/commands/red-team-reviewer.md`** — keep: the `## Report Delivery` section's file-copy behavior and the `RED_TEAM_RESULT` role marker. (no pinning test found by `grep -rlF commands/red-team-reviewer.md`.)
- **`loomwright/commands/setup.md`** and its parts — keep: `Execute its recipes verbatim where this prompt references them`, and the verbatim rules in `loomwright/docs/command-parts/setup/*.md` (memory disclosure, `**Report.** Print the headline verbatim`). pinned by: `test-command-parts.sh`, `test-setup-module-registry.sh`, `test-seed-rules.sh`, `test-committed-twin-scrub.sh` and the `.d/` legs `04-verdicts-trail.sh`, `05-branch-mode-consent.sh` (all under `loomwright/scripts/`; `selvedge/tests/test-setup-adapter.sh` pins selvedge's own `setup.md`, not this one).
- **`loomwright/commands/dreaming.md`** — keep: `print the probe's \`decline(/dreaming)\` message **verbatim**` and the two-gate (Accept + Pre-push confirmation) contract text. pinned by: `test-add-rule.sh`, `test-command-parts.sh`, `test-curation-status.sh`, `test-harvest-conventions.sh`, `test-validate-entry.sh`.
- **`loomwright/commands/rules.md`** — keep: `show its advisory output verbatim`. pinned by: `test-add-rule.sh`, `test-automate-trail.sh`, `test-rules-docs.sh`.
- **`loomwright/commands/telemetry.md`** — keep: `print the abort message verbatim`, the `BODY_BEGIN`…`BODY_END` verbatim print, the `header`: "Import request" code and the NEVER-auto-import invariant. pinned by: `test-build-capabilities.sh`, `test-telemetry-threads.sh`.
- **Other covered docs** (`handoff`, `pr-postmortem`, `propose`, `insights`, `orchestrator`, `capability-check`, `obsidian`) — keep: frontmatter (`effect`, `needs`, `exclusive`, `subcommands`, `flags` — `build-capabilities.sh` reads them) and any "printed as is" script output. pinned by: `test-build-handoff.sh` (handoff), `test-curation-status.sh` + `test-postmortem-approach-baseline.sh` (pr-postmortem), `test-propose-work.sh` (propose), `test-curation-status.sh` (insights), `test-pr-body-evidence-seam.sh` (orchestrator).

## Pin mutations

| Pin | Mutation (one line, applied to the code the pin protects) |
|-----|-------------------------------------------------------------|
| `loomwright/scripts/test-plain-language-eval.sh` — pointer check for a newly covered doc | delete `**Final report and questions:**` in `loomwright/commands/handoff.md` |
| `loomwright/scripts/test-plain-language-eval.sh` — pointer check for the template-edited doc | delete `**Final report and questions:**` in `loomwright/commands/product-owner.md` |
| `loomwright/scripts/test-plain-language-eval.sh` — pointer check still covers the original six | delete `**Final report:**` in `loomwright/commands/janitor.md` |

## Subtask Structure

| # | Title | Acceptance Criteria Subset | Est. Files (modify/create) | Skills | Status |
|---|-------|---------------------------|---------------------------|--------|--------|
| 1 | Wire the plain-language pointer into the remaining command docs, pin it for every command, raise budgets, fragment + evidence | all | 18 modify, 2 create | `skills/plain-language/SKILL.md`, `skills/agent-output/SKILL.md` | LAUNCHABLE |

### Subtask Contracts

```yaml
# Subtask 1
provides:
  - {kind: "symbol", path: "loomwright/commands/handoff.md", name: "**Final report and questions:**"}
  - {kind: "symbol", path: "loomwright/commands/setup.md", name: "**Final report and questions:**"}
  - {kind: "symbol", path: "loomwright/commands/launch-pad.md", name: "**Final report and questions:**"}
  - {kind: "symbol", path: "loomwright/commands/product-owner.md", name: "**Final report and questions:**"}
  - {kind: "symbol", path: "loomwright/commands/pr-postmortem.md", name: "**Final report and questions:**"}
  - {kind: "symbol", path: "loomwright/commands/rules.md", name: "**Final report and questions:**"}
  - {kind: "symbol", path: "loomwright/commands/dreaming.md", name: "**Final report and questions:**"}
  - {kind: "symbol", path: "loomwright/commands/propose.md", name: "**Final report and questions:**"}
  - {kind: "symbol", path: "loomwright/commands/insights.md", name: "**Final report and questions:**"}
  - {kind: "symbol", path: "loomwright/commands/capability-check.md", name: "**Final report and questions:**"}
  - {kind: "symbol", path: "loomwright/commands/code-reviewer.md", name: "**Final report and questions:**"}
  - {kind: "symbol", path: "loomwright/commands/red-team-reviewer.md", name: "**Final report and questions:**"}
  - {kind: "symbol", path: "loomwright/commands/orchestrator.md", name: "**Final report and questions:**"}
  - {kind: "symbol", path: "loomwright/commands/obsidian.md", name: "**Final report and questions:**"}
  - {kind: "symbol", path: "loomwright/commands/telemetry.md", name: "**Final report and questions:**"}
  - {kind: "symbol", path: "loomwright/scripts/test-plain-language-eval.sh", name: "agent-help"}
  - {kind: "file", path: "changelog.d/remaining-commands-use-plain-language.md"}
  - {kind: "file", path: "docs/evidence/remaining-commands-use-plain-language.md"}
requires: []
lanes:
  - "loomwright/commands/handoff.md"
  - "loomwright/commands/setup.md"
  - "loomwright/commands/launch-pad.md"
  - "loomwright/commands/product-owner.md"
  - "loomwright/commands/pr-postmortem.md"
  - "loomwright/commands/rules.md"
  - "loomwright/commands/dreaming.md"
  - "loomwright/commands/propose.md"
  - "loomwright/commands/insights.md"
  - "loomwright/commands/capability-check.md"
  - "loomwright/commands/code-reviewer.md"
  - "loomwright/commands/red-team-reviewer.md"
  - "loomwright/commands/orchestrator.md"
  - "loomwright/commands/obsidian.md"
  - "loomwright/commands/telemetry.md"
  - "loomwright/docs/prompt-token-budgets.json"
  - "loomwright/docs/ARCHITECTURE_CONTRACTS.md"
  - "loomwright/scripts/test-plain-language-eval.sh"
  - "changelog.d/remaining-commands-use-plain-language.md"
  - "docs/evidence/remaining-commands-use-plain-language.md"
external_requires:
  - "claude CLI able to run a session with --plugin-dir (optional, AC9 live capture only)"
```

## Context Pack

### Pack 1
- check: bash loomwright/scripts/test-plain-language-eval.sh && bash scripts/check-token-budget.sh
- loomwright/skills/plain-language/SKILL.md:9-45 — the rule the pointer sends the model to: report shape, labels, never-rewritten text
- loomwright/commands/automate.md:127 — an existing pointer line to mirror
- loomwright/scripts/test-plain-language-eval.sh:23-36 — the hand-listed pointer loop to turn into a glob with an exempt list
- loomwright/commands/product-owner.md:524-545 — the Output Format template that must open with the summary
- loomwright/docs/ARCHITECTURE_CONTRACTS.md:758-783 — the command budget mirror table
- loomwright/docs/prompt-token-budgets.json:1-10 — the raise rule

## Parallelism Analysis

single-agent (no fan-out)

### Batch Plan
- **Recommended workers:** 1

## Skill References

| Subtask | Skills |
|---------|--------|
| 1 | `skills/plain-language/SKILL.md`, `skills/agent-output/SKILL.md` |

## Risk Assessment

| Risk | Impact | Mitigation |
|------|--------|------------|
| Needs files outside the requirement's Touches (5 command docs, the pointer test, the evidence file) — source "Feasibility (Phase 2.5)" | MEDIUM | Recorded in `## Scope widening` as `pending-coordinator`; the coordinator re-gates with the owner. The 5 docs are user-facing commands AC1 of the requirement ("any user-facing command") covers. |
| Many small prompt edits, each against its own token budget (requirement §Risks) | MEDIUM | Measure each doc after editing (`bash scripts/check-token-budget.sh`); raise only the ones over, measured + ~10%, JSON and mirror row in one edit (AC6). |
| A reworded question or template line breaks a test that pins command text | MEDIUM | Run every pinning test listed in `## Touched-file invariants`; leave pinned text unchanged and record it in the evidence file (AC3). |
| The pointer line drifts into a history reference (date, PR, story id) and trips `check-prompt-history-refs.sh` | LOW | AC1 forbids it; run the gate. |
| Validation 2 cannot be captured from a live session in the worker's environment | MEDIUM | AC9 (b): the evidence file says so with owner steps and carries no `Verdict:` line — never a claimed pass. |
| The plain summary placed after `LAUNCH_PAD_RESULT` would break the "last structured output" contract consumers read | MEDIUM | `/launch-pad`'s pointer says the summary goes before the result block (Touched-file invariants). |

## Configuration
- **Workers:** 1
- **Mode:** single-agent
- **Estimated batches:** 1
- **Base Branch:** main

## Handoff
```
/supervisor job: .supervisor/jobs/pending/2026-12-19-remaining-commands-use-plain-language.md
```

## Outcome
- **Status:** completed
- **Completed:** 2026-12-19T05:09:42Z
- **PR:** https://github.com/vikashruhilgit/loomwright/pull/1252
- **Branch:** feature/remaining-commands-use-plain-language
- **Files changed:** 21
- **Heal loop ran:** true
- **Heal decision:** PASS
- **Heal iterations:** 3
- **Red team advisory:** disabled
- **Until-mergeable dispatched:** false
- **Test guard:** armed
- **Summary:** Every user-facing command except /agent-help now carries a plain-language pointer; /product-owner's template and the code-reviewer/orchestrator/red-team-reviewer/telemetry example outputs open with Done/Not done/Your decision; pointer test globs commands/*.md; budgets and vendor-coupling allowances raised; fragment + no-capture evidence file. Phase 4.5: 3 fix rounds (evidence count, example openings, stale budget measured + telemetry summary), final-fix verification PASS. Dismissed (4): SKILLS_INDEX.md six-command reader list (MEDIUM drift), setup.md 'before either' wording (LOW), changelog omits example change (LOW), setup/automate.md question terms (LOW pre-existing).

## Not verified
- **live final reports of /handoff, /setup and other covered commands** — no live session run; owner capture steps in evidence file (subtask 1)
- **/setup automate owner questions at run time** — needs a live interactive session (subtask 1)
