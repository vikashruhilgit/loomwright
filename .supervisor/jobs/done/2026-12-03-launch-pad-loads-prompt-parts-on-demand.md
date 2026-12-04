# Supervisor Job: Launch Pad loads only the parts of its prompt it needs

## Environment
- **Project:** ~/Documents/work/AI/ai-agent-manager-lanes/automate-2026-12-03-052437/L5
- **CLAUDE.md:** ✓ Found (fresh)
- **Git:** clean (0 files), branch: main
- **GitHub CLI:** ✓ Authenticated
- **Blockers:** 0 | **Warnings:** 0
- **Source requirement:** .supervisor/requirements/2026-12-03-104205-launch-pad-loads-only-the-parts-of-its-prompt-it-needs.md
- **Base commit:** 9b61a46409ebb58847ee458f7fc54317cb3156db

## Feasibility

| # | Check | Verdict | Detail |
|---|-------|---------|--------|
| 1 | Tech Stack Compatibility | GO | Markdown prompt files + a bash 3.2 test; no new dependency |
| 2 | Dependency Availability | GO | Reuses `loomwright/scripts/fixtures/automate-loop-split/assemble.sh` (generic: any index under the plugin root, leading `../` allowed) |
| 3 | Architecture Fit | GO | Same index + verbatim split-file pattern as `skills/automate-loop/` and `skills/self-heal-advisory/` |
| 4 | Scope vs Supervisor Capability | CAUTION | ~70k characters move (>800 changed lines) and 14+ consumers read `agents/launch-pad.md` raw — `context-bound` split into 2 serial subtasks |
| 5 | Hard Blockers | CAUTION | `build-capabilities.sh` fails CLOSED when its `ne launch-pad PLAN_REVIEW_RESULT` exception loses its hit; needs files outside the requirement's Touches (asked once at Phase 6 action 1a, `LP-SCOPE`) |

**Overall Verdict:** CAUTION

## Task
**Goal:** Split `loomwright/agents/launch-pad.md` into a core index plus verbatim section files that Launch Pad reads only at the phase that uses them, with a split test proving the move is byte-identical.

**Problem Statement:**
The `/automate` owner needs the Launch Pad phase to stop carrying its whole ~92k-character agent prompt from its first call, because every one of its ~46 calls re-sends it.
Currently, every Launch Pad phase reads `agents/launch-pad.md` in two chunks (~26k tokens) plus `supervisor-readiness/SKILL.md` (~13k) before it looks at the goal; the phase averages ~197k context per call, ~12.5M input tokens per item. This causes the largest avoidable per-item input cost after the Supervisor/automate splits already landed.
Success looks like the index holding only the core every run needs (~29k characters), each phase section read at its phase, the assembly byte-identical to today's file, and a real Launch Pad phase showing a lower average context per call than ~197k.

**Split design (the implementer may adjust file names, never the move-only rule):**
- Index stays at `loomwright/agents/launch-pad.md` (the runner's system prompt and the path every citation names). It keeps: frontmatter, Shared Agent Contract, Mission, Core Principles, Critical Rules, the `## 7-Phase Workflow` intro, Phase 1, Phase 2, Phase 2.7, Phase 7 (+ `## LAUNCH_PAD_RESULT`), Context Management, Flags and Options, Output Format, Error Handling, Quality Checklist, Agent memory write permission.
- Moved verbatim, one `###` phase section per file, into `loomwright/skills/supervisor-readiness/launch-pad/` (beside the Phase 2.7 split file `design-decisions.md`; never under `agents/`, which would count as an agent; no new `SKILL.md`, so the skill count is unchanged): `feasibility.md` (Phase 2.5), `analyze.md` (Phase 3), `decompose.md` (Phase 4), `package.md` (Phase 5), `plan-review.md` (Phase 5.5), `refine-save.md` (Phase 6).
- Index markers reuse the automate-loop convention so `assemble.sh` works unchanged: each moved section becomes `<!-- split:begin ../skills/supervisor-readiness/launch-pad/<file> -->`, its heading line, one `See [<path>](<path>).` line, `<!-- split:end … -->`; the "read at this step" table is index-only prose (`<!-- index-only:begin -->` … `<!-- index-only:end -->`) naming, per split file, the phase entry at which to `Read(${CLAUDE_PLUGIN_ROOT}/skills/supervisor-readiness/launch-pad/<file>)`.

## Acceptance Criteria
- [ ] AC1 (core only) — Given the changed `loomwright/agents/launch-pad.md`, when a Launch Pad run starts, then the index holds only the core sections listed in `## Task` (Split design), each of Phase 2.5, 3, 4, 5, 5.5 and 6 appears in it only as index entries (one heading line + one `See […](…).` line per heading of the split file, as the split test's heading reader sees them) inside a `split:begin`/`split:end` block, and an index-only read table names every split file with the phase entry at which it is `Read` (`${CLAUDE_PLUGIN_ROOT}/skills/supervisor-readiness/launch-pad/<file>`).
- [ ] AC2 (command points at sections) — Given `loomwright/commands/launch-pad.md`, when the inline `/launch-pad` run follows it, then it tells the run to read each split file at the phase that names it, and every pointer it holds into moved text (e.g. Phase 6 action 3's "read that action", Phase 5.5/6 contracts) names the split file instead of `agents/launch-pad.md`, with no other wording change to the command's workflow text.
- [ ] AC3 (move-only, split test) — Given `bash loomwright/scripts/fixtures/automate-loop-split/assemble.sh loomwright/agents/launch-pad.md`, when its output is compared with `git show 9b61a46:loomwright/agents/launch-pad.md`, then it is byte-identical (sha256, size and line count recorded in a fixture `loomwright/scripts/fixtures/launch-pad-split/move-only.txt` from base 9b61a46, no git history needed at test time), and a new `loomwright/scripts/test-launch-pad-split.sh` exits 0 checking: the index assembles; each split block holds exactly its file's headings each followed by one `See` line; every `*.md` in `skills/supervisor-readiness/launch-pad/` is named by exactly one block (no orphans); the read table names every split file in documented order; the heading sequence of index equals the assembly's — the split test's heading reader uses ONE named fence reading, chosen so this holds on the byte-identical text: the naive toggle (every line opening with ``` flips the fence state), not `test-automate-loop-split.sh`'s CommonMark `headings()`, because the base file's Phase 4 output template nests a ```yaml fence inside a ```markdown fence (the quirk `test-loop-inventory.sh` documents under its fence-reading note) and the CommonMark reading hides the Phase 5/5.5 headings in the assembly while the index shows them; the byte identity (retired to one SKIP line once a later change edits an index or split file, as `test-automate-loop-split.sh` check E does); plus mutation controls for each check (see `## Pin mutations`).
- [ ] AC4 (no new agent) — Given the change, when `git diff --name-status 9b61a46 -- loomwright/agents/` runs, then it shows only `M loomwright/agents/launch-pad.md`, no split file sits under `loomwright/agents/` (the split test asserts every split block names a path under `skills/supervisor-readiness/launch-pad/`); `bash scripts/check-doc-currency.sh` passes with the agent and skill counts unchanged.
- [ ] AC5 (rare sections still reached) — Given a run that reaches a rarely used branch — the Phase 5.5 FAIL re-plan (`FAIL (attempt < 3)`), or the Phase 6 action 1a lane hold (`decision: pending-coordinator`) — when it reaches Phase 5.5 or Phase 6, then the read table directs it to `plan-review.md` / `refine-save.md`, which hold those actions verbatim; the split test asserts each needle occurs in exactly that split file and nowhere in the index outside a split block.
- [ ] AC6 (consumers keep working) — Given the split, when each consumer of moved text runs, then: `bash loomwright/scripts/build-capabilities.sh` (its documented check mode) exits 0 with its `launch-pad` NOT_EMITTED exception pointing at the file that now holds `Output a PLAN_REVIEW_RESULT block` (or retired with the committed capabilities output unchanged for launch-pad); `resolve-routing.sh seats` names the split file holding the `Seat routing (`plan_reviewer`)` paragraph; `docs/loop-inventory/launch-pad-autonomous.md`'s `## Sources` and `test-loop-inventory.sh`'s group map name the six split files and every moved row's file cell names its split file; and every existing test that reads moved text (the Touched-file invariants list) reads the assembly or the split file and passes.
- [ ] AC7 (budgets and docs) — Given the change, when `bash scripts/check-token-budget.sh` and `bash scripts/check-doc-currency.sh` run, then both pass, and `bash scripts/check-prompt-history-refs.sh` and `bash scripts/check-vendor-coupling.sh` pass too: each split file has an entry in `loomwright/docs/prompt-history-refs-baseline.json` and an allowance in `loomwright/docs/vendor-coupling-manifest.json` with an `allowance_reasons` note `moved by launch-pad-prompt-split — no reference added` (the precedent rows: `loomwright/skills/automate-loop/intake.md`), the `loomwright/agents/launch-pad.md` entries in both files are lowered by what moved out (its vendor allowance raised only by the read table's own new `${CLAUDE_PLUGIN_ROOT}` read paths, each named in its reason), and neither file's total rises except by those named read paths; `.agents["launch-pad"]` in `loomwright/docs/prompt-token-budgets.json` is re-baselined DOWN to measured + ~10%, `.skills["supervisor-readiness"]` re-baselined to measured + ~10% (it now counts the six split files), each with a note naming this change, the mirror rows in `loomwright/docs/ARCHITECTURE_CONTRACTS.md` §"Prompt Token Budgets" updated in the same change, `.commands["launch-pad"]` adjusted only if the command's measured weight crosses it, and `loomwright/skills/SKILLS_INDEX.md`'s Supervisor Readiness row names the `launch-pad/` section files.
- [ ] AC8 (running system — lower context per call) — Given the changed plugin, when one Launch Pad phase is run on a real requirement and `bash loomwright/scripts/read-token-ledger.sh --per-item <its run file> --call-mix` runs, then a committed evidence file `docs/evidence/launch-pad-split-context.md` contains the exact commands, the per-item report output for that phase, its average context per call beside the 2026-12-03 baseline (~197k), the Plan Reviewer decision of the brief that phase saved, which must be `PASS` (a NEEDS_HUMAN override or FAIL does not satisfy this criterion), and the declared line `Verdict: PASS for 2026-12-03-104205-launch-pad-loads-only-the-parts-of-its-prompt-it-needs Validation 4` (column 0, outside any fence) above that output; the PR body links to it.
- [ ] AC9 (release + pre-push) — Given the branch, when `bash scripts/ci-local.sh --affected` runs, then it passes, and the branch carries one `changelog.d/<slug>.md` fragment and no hand-edit of the version files (lane PR: fragment only, no bump).

## Scope widening
- docs/evidence/launch-pad-split-context.md
- loomwright/docs/POINTER_AUDIT.md
- loomwright/docs/loop-inventory/launch-pad-autonomous.md
- loomwright/docs/prompt-history-refs-baseline.json
- loomwright/docs/vendor-coupling-manifest.json
- loomwright/scripts/build-capabilities.sh
- loomwright/scripts/fixtures/launch-pad-split/*
- loomwright/scripts/fixtures/launch-pad-split/move-only.txt
- loomwright/scripts/resolve-routing.sh
- loomwright/scripts/test-agent-memory-permission.sh
- loomwright/scripts/test-automate-next-step.d/15-source-requirement.sh
- loomwright/scripts/test-build-capabilities.sh
- loomwright/scripts/test-closed-enum-pins-seam.sh
- loomwright/scripts/test-design-decisions.sh
- loomwright/scripts/test-lane-policy.sh
- loomwright/scripts/test-launch-pad-phase.sh
- loomwright/scripts/test-launch-pad-split.sh
- loomwright/scripts/test-loop-inventory.sh
- loomwright/scripts/test-non-interactive-gates-seam.sh
- loomwright/scripts/test-pr-body-evidence-seam.sh
- loomwright/scripts/test-rule-conformance-seam.sh
- loomwright/scripts/test-verify-provides.sh
- loomwright/skills/supervisor-readiness/launch-pad/*.md
- loomwright/skills/supervisor-readiness/launch-pad/analyze.md
- loomwright/skills/supervisor-readiness/launch-pad/decompose.md
- loomwright/skills/supervisor-readiness/launch-pad/feasibility.md
- loomwright/skills/supervisor-readiness/launch-pad/package.md
- loomwright/skills/supervisor-readiness/launch-pad/plan-review.md
- loomwright/skills/supervisor-readiness/launch-pad/refine-save.md
- accepted: LP-SCOPE 2026-12-04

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
| prompt split | `loomwright/agents/launch-pad.md` (912 — becomes the index; shrinks), `loomwright/commands/launch-pad.md` (256) | `loomwright/skills/supervisor-readiness/launch-pad/feasibility.md`, `…/launch-pad/analyze.md`, `…/launch-pad/decompose.md`, `…/launch-pad/package.md`, `…/launch-pad/plan-review.md`, `…/launch-pad/refine-save.md` | HIGH |
| split test | — | `loomwright/scripts/test-launch-pad-split.sh` (new home for the split checks; reuses `fixtures/automate-loop-split/assemble.sh`, never a copy; keep under 500 lines), `loomwright/scripts/fixtures/launch-pad-split/move-only.txt` | HIGH |
| budgets + docs | `loomwright/docs/prompt-token-budgets.json` (82), `loomwright/docs/ARCHITECTURE_CONTRACTS.md` (1052 — the single authority for the budget mirror rows; edit rows in place), `loomwright/skills/SKILLS_INDEX.md` (71), `loomwright/docs/prompt-history-refs-baseline.json` (123), `loomwright/docs/vendor-coupling-manifest.json` (809 — one allowance + one reason row per split file, edited in place like the automate-loop split rows) | `changelog.d/launch-pad-prompt-split.md` | HIGH |
| runtime consumers | `loomwright/scripts/build-capabilities.sh` (610 — edit the existing `ne launch-pad PLAN_REVIEW_RESULT` line in place, no new logic), `loomwright/scripts/resolve-routing.sh` (410 — edit the `plan_reviewer` seats row in place), `loomwright/docs/loop-inventory/launch-pad-autonomous.md` (1008 — row file cells + `## Sources` edited in place), `loomwright/docs/POINTER_AUDIT.md` (195 — re-point the `agents/launch-pad.md` §Spawn contract (Phase 5.5) rows to `plan-review.md`) | — | HIGH |
| test readers | `loomwright/scripts/test-launch-pad-phase.sh` (141), `loomwright/scripts/test-closed-enum-pins-seam.sh` (262), `loomwright/scripts/test-design-decisions.sh` (346), `loomwright/scripts/test-lane-policy.sh` (857 — re-point `gh_mut` targets in place), `loomwright/scripts/test-loop-inventory.sh` (676 — group map in place), `loomwright/scripts/test-non-interactive-gates-seam.sh` (439), `loomwright/scripts/test-pr-body-evidence-seam.sh` (326), `loomwright/scripts/test-rule-conformance-seam.sh` (489), `loomwright/scripts/test-verify-provides.sh` (782 — re-point `LAUNCHPAD` in place), `loomwright/scripts/test-build-capabilities.sh` (480), `loomwright/scripts/test-agent-memory-permission.sh` (293), `loomwright/scripts/test-automate-next-step.d/15-source-requirement.sh` (86) | — | MEDIUM (only those whose needles moved need edits; the worker confirms each by running it) |
| evidence | — | `docs/evidence/launch-pad-split-context.md` | HIGH |

> **Validator-owned surfaces:** `scripts/check-token-budget.sh` (counts every `*.md` under `skills/supervisor-readiness/`, the agent file plus its preloaded `SKILL.md`, and the command), `scripts/check-doc-currency.sh` (agent/skill counts) `loomwright/scripts/test-loop-inventory.sh` (every `###` heading of every listed source needs an `h:` row), `scripts/check-prompt-history-refs.sh` (every scanned `*.md`, recursively, needs a baseline entry — `loomwright/docs/prompt-history-refs-baseline.json`) and `scripts/check-vendor-coupling.sh` (an unclassified path is core with allowance 0 — `loomwright/docs/vendor-coupling-manifest.json`) — their surfaces are in the map above.

**Module layout:** every 500+ line MODIFY path gets an in-place edit of an existing line/row (reasons in the map); the one new responsibility (split checks) gets its own CREATE test; `assemble.sh` is the shared module reused (no extract needed — no second copy exists).

### Blast-Radius / Impact Prediction

Not emitted (no verified System Twin contract or graph edge for the touched files).

## Touched-file invariants

> Grounded at base `9b61a46409ebb58847ee458f7fc54317cb3156db`. Every worker re-checks the entries for the files in its lanes before hand-back.

- **`loomwright/agents/launch-pad.md`** — keep: the frontmatter (`name: loomwright:launch-pad-runner`, `maxTurns: 55`, the `skills:` block list) byte-identical, the `<!-- SHARED-AGENT-PREFIX v1 BEGIN -->` block, and the Phase 7 block `LAUNCH_PAD_RESULT:` in the index (every run, abort paths included, reaches it); mirror: `assemble.sh`'s marker grammar `<!-- split:begin <file> -->` / `<!-- index-only:begin -->` exactly (`loomwright/scripts/fixtures/automate-loop-split/assemble.sh`); pinned by: the test readers below and `scripts/check-token-budget.sh` (`.agents[$k].budget`).
- **`loomwright/commands/launch-pad.md`** — keep: the inline-execution banner `Execute this workflow inline as the main thread` and the `Execution contract` line; pinned by: `test-launch-pad-phase.sh` (`CMD="$HERE/../commands/launch-pad.md"`), `test-design-decisions.sh` (`LPC="$PLUGIN/commands/launch-pad.md"`), `15-source-requirement.sh` (`sr_has commands/launch-pad.md '`--source-requirement`'`).
- **`loomwright/scripts/fixtures/automate-loop-split/assemble.sh`** (reused, not modified) — keep: fail-CLOSED `exits 1 with NOTHING on stdout`; a split path may climb only by leading `../` inside the plugin root (`must stay inside the PLUGIN ROOT`).
- **`loomwright/scripts/build-capabilities.sh`** — keep: `NOT_EMITTED audit entry` fail-CLOSED behaviour (the header's `whose hit no longer exists exits 1`; the audit stays fail-CLOSED; re-point or retire the `ne launch-pad PLAN_REVIEW_RESULT` exception, never weaken the audit); pinned by: `test-build-capabilities.sh` (`NOT_EMITTED audit entry 'launch-pad PLAN_REVIEW_RESULT'`).
- **`loomwright/scripts/resolve-routing.sh`** — keep: the seats heredoc row shape `plan_reviewer agents/launch-pad.md PLAN_REVIEW_RESULT validate-plan-review-result.py` (four fields; only the surface path changes, like `rubric_grader skills/self-heal-advisory/completion-tail.md`).
- **`loomwright/scripts/test-loop-inventory.sh`** + **`loomwright/docs/loop-inventory/launch-pad-autonomous.md`** — keep: `the group -> source-file map lives HERE, once; each inventory's `## Sources` must equal it`; rows keep their ids (e.g. `LP-536`), only file cells of moved anchors change.
- **Seam tests** `test-closed-enum-pins-seam.sh`, `test-pr-body-evidence-seam.sh`, `test-rule-conformance-seam.sh` — keep: the env-override re-invocation (`LP="${SEAM_LP:-$PLUGIN/agents/launch-pad.md}"`) working: the override must still point at the text the mutation part edits (the split file or an assembled copy).
- **`loomwright/scripts/test-lane-policy.sh`** — keep: `gh_mut()` mutation-control shape (`gh_mut g4 agents/launch-pad.md 'with `header: "LP-NO-GO"` and 3 options:'`): a re-pointed mutant must still be non-empty + differ.
- **`loomwright/scripts/test-non-interactive-gates-seam.sh`**, **`test-launch-pad-phase.sh`**, **`test-verify-provides.sh`**, **`test-design-decisions.sh`**, **`test-agent-memory-permission.sh`**, **`test-build-capabilities.sh`**, **`15-source-requirement.sh`** — keep: each file's hermetic prologue (`. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/hermetic-test-env.sh"` where present) and every existing assertion; change only which file (index, split file, or assembly) the reader opens.

## Pin mutations

| Pin | Mutation (one line, applied to the code the pin protects) |
|-----|-------------------------------------------------------------|
| `loomwright/scripts/test-launch-pad-split.sh` — index entries (each heading + one See line) | delete `See [../skills/supervisor-readiness/launch-pad/refine-save.md]` in `loomwright/agents/launch-pad.md` |
| `loomwright/scripts/test-launch-pad-split.sh` — move-only byte identity | flip `**Purpose:** Estimate which files will be modified or created.` → `**Purpose:** Estimate the files to modify or create.` in `loomwright/skills/supervisor-readiness/launch-pad/analyze.md` |
| `loomwright/scripts/test-launch-pad-split.sh` — read table names every split file | delete `launch-pad/plan-review.md` in `loomwright/agents/launch-pad.md` (the read-table row; reviewer applies it to the index-only row when the literal also hits an entry) |
| `loomwright/scripts/test-launch-pad-split.sh` — no orphans | add an unreferenced `loomwright/skills/supervisor-readiness/launch-pad/orphan.md` (reviewer-applied; not a one-line form) |
| `loomwright/scripts/test-launch-pad-split.sh` — index assembles | delete `<!-- split:end ../skills/supervisor-readiness/launch-pad/feasibility.md -->` in `loomwright/agents/launch-pad.md` (an unclosed block makes `assemble.sh` fail CLOSED) |
| `loomwright/scripts/test-launch-pad-split.sh` — heading sequence (index == assembly, naive-toggle reading) | delete `#### Provides / Requires / External Requires / Lanes Schema` in `loomwright/agents/launch-pad.md` (the decompose.md block's second entry heading; reviewer applies it to the index occurrence) |
| `loomwright/scripts/test-launch-pad-split.sh` — every split block names a path under `skills/supervisor-readiness/launch-pad/` (AC4) | point one `split:begin`/`split:end` pair at a copy of `analyze.md` placed outside `launch-pad/` (reviewer-applied; not a one-line form) |
| `loomwright/scripts/test-launch-pad-split.sh` — rare-branch needles (AC5) | delete `- decision: pending-coordinator` in `loomwright/skills/supervisor-readiness/launch-pad/refine-save.md` |

## Subtask Structure

| # | Title | Acceptance Criteria Subset | Est. Files (modify/create) | Skills | Status |
|---|-------|---------------------------|---------------------------|--------|--------|
| 1 | Split the prompt: index + six section files + split test + budgets/docs | AC1, AC2, AC3, AC4, AC5, AC7 | 7 modify, 9 create | `skills/supervisor-readiness/SKILL.md` | LAUNCHABLE |
| 2 | Re-point every consumer of moved text (mechanical readers only — prose citations such as `agents/launch-pad.md` Phase 5.5 in other skills, script comments and result-schema docs stay on the index path on purpose, since they resolve through its heading + See entries); running-system evidence; changelog fragment | AC6, AC8, AC9 | 16 modify, 2 create | `skills/supervisor-readiness/SKILL.md` | BLOCKED (by #1) |

### Subtask Contracts

```yaml
# Subtask 1
provides:
  - {kind: "file", path: "loomwright/skills/supervisor-readiness/launch-pad/feasibility.md"}
  - {kind: "file", path: "loomwright/skills/supervisor-readiness/launch-pad/analyze.md"}
  - {kind: "file", path: "loomwright/skills/supervisor-readiness/launch-pad/decompose.md"}
  - {kind: "file", path: "loomwright/skills/supervisor-readiness/launch-pad/package.md"}
  - {kind: "file", path: "loomwright/skills/supervisor-readiness/launch-pad/plan-review.md"}
  - {kind: "file", path: "loomwright/skills/supervisor-readiness/launch-pad/refine-save.md"}
  - {kind: "symbol", path: "loomwright/agents/launch-pad.md", name: "<!-- split:begin ../skills/supervisor-readiness/launch-pad/plan-review.md -->"}
  - {kind: "file", path: "loomwright/scripts/test-launch-pad-split.sh"}
  - {kind: "file", path: "loomwright/scripts/fixtures/launch-pad-split/move-only.txt"}
requires: []
lanes:
  - "loomwright/agents/launch-pad.md"
  - "loomwright/commands/launch-pad.md"
  - "loomwright/skills/supervisor-readiness/launch-pad/*.md"
  - "loomwright/scripts/test-launch-pad-split.sh"
  - "loomwright/scripts/fixtures/launch-pad-split/*"
  - "loomwright/docs/prompt-token-budgets.json"
  - "loomwright/docs/ARCHITECTURE_CONTRACTS.md"
  - "loomwright/skills/SKILLS_INDEX.md"
  - "loomwright/docs/prompt-history-refs-baseline.json"
  - "loomwright/docs/vendor-coupling-manifest.json"
external_requires: []

# Subtask 2
provides:
  - {kind: "file", path: "docs/evidence/launch-pad-split-context.md"}
  - {kind: "file", path: "changelog.d/launch-pad-prompt-split.md"}
  - {kind: "symbol", path: "loomwright/scripts/resolve-routing.sh", name: "plan_reviewer skills/supervisor-readiness/launch-pad/plan-review.md"}
requires:
  - {from: "1", kind: "file", path: "loomwright/skills/supervisor-readiness/launch-pad/plan-review.md"}
  - {from: "1", kind: "file", path: "loomwright/skills/supervisor-readiness/launch-pad/refine-save.md"}
  - {from: "1", kind: "symbol", path: "loomwright/agents/launch-pad.md", name: "<!-- split:begin ../skills/supervisor-readiness/launch-pad/plan-review.md -->"}
lanes:
  - "loomwright/scripts/build-capabilities.sh"
  - "loomwright/scripts/resolve-routing.sh"
  - "loomwright/docs/loop-inventory/launch-pad-autonomous.md"
  - "loomwright/docs/POINTER_AUDIT.md"
  - "loomwright/scripts/test-launch-pad-phase.sh"
  - "loomwright/scripts/test-closed-enum-pins-seam.sh"
  - "loomwright/scripts/test-design-decisions.sh"
  - "loomwright/scripts/test-lane-policy.sh"
  - "loomwright/scripts/test-loop-inventory.sh"
  - "loomwright/scripts/test-non-interactive-gates-seam.sh"
  - "loomwright/scripts/test-pr-body-evidence-seam.sh"
  - "loomwright/scripts/test-rule-conformance-seam.sh"
  - "loomwright/scripts/test-verify-provides.sh"
  - "loomwright/scripts/test-build-capabilities.sh"
  - "loomwright/scripts/test-agent-memory-permission.sh"
  - "loomwright/scripts/test-automate-next-step.d/15-source-requirement.sh"
  - "docs/evidence/launch-pad-split-context.md"
  - "changelog.d/launch-pad-prompt-split.md"
external_requires:
  - "a `claude -p` session able to run one Launch Pad phase against the branch's plugin (for AC8's evidence)"
```

## Parallelism Analysis

### Dependency Graph
```
Subtask 2 ──→ Subtask 1
```

### File Overlap Matrix

| Group A | Group B | Overlapping Files | Serialize? |
|---------|---------|-------------------|------------|
| Subtask 1 | Subtask 2 | none (2 reads 1's outputs) | YES (requires) |

### Batch Plan
- **Batch 1:** Subtask 1
- **Batch 2:** Subtask 2 (after Subtask 1)
- **Recommended workers:** 1
- **Estimated batches:** 2

## Skill References

| Subtask | Skills |
|---------|--------|
| 1 | `skills/supervisor-readiness/SKILL.md` |
| 2 | `skills/supervisor-readiness/SKILL.md` |

## Risk Assessment

| Risk | Impact | Mitigation |
|------|--------|------------|
| Needs files outside the requirement's Touches (split files, test, consumers, evidence, fragment) — Feasibility (Phase 2.5) | MEDIUM | Recorded in `## Scope widening` for the coordinator's re-gate; every one is a consumer forced by the move |
| A needed section is never read, leaving Launch Pad without an instruction (requirement risk) — Feasibility (Phase 2.5) | HIGH | Index read table names each split file's phase entry; split test asserts every file is named; AC5 needles for rare branches; AC8 runs a full real phase |
| `build-capabilities.sh` audit fails CLOSED once `Output a PLAN_REVIEW_RESULT block` leaves `agents/` — Feasibility (Phase 2.5) | MEDIUM | AC6: re-point or retire the exception in the same change, keep the audit fail-CLOSED |
| Byte identity broken by a "harmless" edit while moving (`---` separators, trailing newline) | MEDIUM | Generate split files mechanically (cut by line ranges from the base file), then prove with `assemble.sh` + sha256 before any other edit |
| Red window between subtasks: after Subtask 1 the consumers re-pointed only in Subtask 2 (`build-capabilities.sh` audit, `test-loop-inventory.sh`, seam tests, `test-lane-policy.sh`) are expected red | MEDIUM | Subtask 1's done-gate is ONLY `test-launch-pad-split.sh`, `check-token-budget.sh`, `check-doc-currency.sh`, `check-prompt-history-refs.sh` and `check-vendor-coupling.sh`; it never edits Subtask 2's lanes to get green. Subtask 2's done-gate is the full `ci-local.sh --affected` |
| The base file's Phase 4 output template nests a ```yaml fence inside a ```markdown fence, so a CommonMark heading reader hides Phase 5/5.5 headings in the assembly | MEDIUM | AC3 fixes the split test's fence reading to the naive toggle; the split boundaries are `### Phase` heading lines, which sit outside every fence under that reading |
| Extra `Read` calls push the `launch-pad-runner` agent past `maxTurns: 55` | LOW | Inline slash-command path (the `/automate` phase form) has no turn cap; six reads at phase entry; note measured call count in the evidence file |
| Test readers that copy `agents/launch-pad.md` for mutants silently test the index instead of the moved text (green on a no-op mutant) | MEDIUM | Each re-pointed mutant keeps its non-empty + differs gate; run each test after re-pointing |

## Configuration
- **Workers:** 1
- **Mode:** sequential
- **Estimated batches:** 2
- **Base Branch:** main
- **Split reason:** context-bound

## Handoff
```
/supervisor job: .supervisor/jobs/pending/2026-12-03-launch-pad-loads-prompt-parts-on-demand.md
```

## Outcome
- **Status:** completed
- **Completed:** 2026-12-04T03:38:37Z
- **PR:** https://github.com/vikashruhilgit/loomwright/pull/1096
- **Branch:** feature/launch-pad-loads-prompt-parts-on-demand
- **Files changed:** 38
- **Heal loop ran:** true
- **Heal decision:** PASS
- **Heal iterations:** 1
- **Red team advisory:** disabled
- **Until-mergeable dispatched:** false
- **Test guard:** armed
- **Summary:** agents/launch-pad.md split into a core index plus six verbatim section files under skills/supervisor-readiness/launch-pad/ (assembly byte-identical to 9b61a46, pinned by test-launch-pad-split.sh); every consumer of the moved text re-pointed; budgets/docs re-baselined; real Launch Pad phase evidence (Plan Review PASS, 145,576 avg context/call vs ~197k). Phase 4.5: round 1 FAIL (HIGH command-note test gap, MEDIUM shared helper copies, BLOCKING CI qa-removal-manifest MISMATCH) fixed in 1f306c9; round 2 PASS.

## Not verified
- **Launch Pad runtime following the index read table in a real phase** — AC8 evidence belongs to Subtask 2 (subtask 1)
- **Consumers of moved text** — re-pointed in Subtask 2; expected red after subtask 1 (subtask 1)
- **Interactive /launch-pad run on the split plugin** — AC8 probe ran --non-interactive only (subtask 2)
- **PR body link to the evidence file** — no PR existed at worker time; the PR body now links it (subtask 2)
