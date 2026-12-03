# Supervisor Job: Reviewers and fixers batch their look-ups and read their rules once

## Environment
- **Project:** ~/Documents/work/AI/ai-agent-manager-lanes/automate-2026-12-03-052437/L4
- **CLAUDE.md:** ✓ Found (fresh)
- **Git:** clean (0 files), branch: main
- **GitHub CLI:** ✓ Authenticated
- **Blockers:** 0 | **Warnings:** 1 (source requirement is under gitignored `.supervisor/` — not committed, provenance unverified)
- **Source requirement:** .supervisor/requirements/2026-12-03-104204-reviewers-and-fixers-batch-look-ups-and-read-their-rules-once.md
- **Base commit:** 56a2b6aa7f4ed67581e7ed6571c479d4ded0d104

## Feasibility

| # | Check | Verdict | Detail |
|---|-------|---------|--------|
| 1 | Tech Stack Compatibility | GO | Markdown prompt edits + one bash pin test, the repo's own stack |
| 2 | Dependency Availability | GO | No new dependency |
| 3 | Architecture Fit | GO | Agent prompts and the split self-heal-advisory skill are the designed homes for these rules |
| 4 | Scope vs Supervisor Capability | GO | 7 modify + 3 create, single worker |
| 5 | Hard Blockers | GO | None; the per-item report this story's Validation reads (#1076) is merged on `main` |

**Overall Verdict:** GO

## Task
**Goal:** Make the plan reviewer, the code reviewer and the Phase 4.5 fix task batch independent look-ups and skip re-reading unchanged files, and make Supervisor read the Phase 4.5 protocol once per phase (again only after a compaction).

**Problem Statement:**
The owner running `/automate` needs these agents to make fewer, less repetitive model calls because reviewer and fixer look-ups dominate the call mix.
Currently, none of the plan-reviewer, code-reviewer or fix-task prompts says to issue independent reads/searches together, so they go one per call, and agents re-read unchanged files; Phase 4.5's instructions say to read `self-heal-advisory/SKILL.md` "every iteration", so Supervisor loads ~18k of protocol text two or more times. This causes 352 single-look-up-after-single-look-up calls and ~28% of file reading spent on unchanged re-reads (2026-12-03 analysis).
Success looks like each of the three prompts stating the batching + no-re-read rule, both Supervisor surfaces stating "read once at phase entry, re-read only after a compaction", and a lower plan-reviewer calls-per-review / look-up share on the next measured item.

## Acceptance Criteria

**Part A — batching and re-reads**
- [ ] AC1: Given `loomwright/agents/plan-reviewer.md`, `loomwright/agents/code-reviewer.md` and the fix-task `Task(` prompt in `loomwright/skills/self-heal-advisory/SKILL.md` Part 2, when they are read, then each states: issue independent reads and searches together in one message, and do not re-read a file unchanged since your last read of it in this task.
- [ ] AC2: Given the change, when a committed evidence file `docs/evidence/reviewers-batch-lookups-read-once.md` is read, then it contains the 2026-12-03 baseline (plan-reviewer calls per review and look-up share, code-reviewer calls per spawn, from the requirement's Evidence), the exact `loomwright/scripts/read-token-ledger.sh --per-item` command that measures the call mix for one `/automate` item, the exact command that counts the Supervisor transcript's `Read` tool calls of `self-heal-advisory/SKILL.md` and `self-heal-advisory/on-entry.md` during Phase 4.5 (a `grep`/`jq` over the Supervisor session's transcript `.jsonl`, counting `Read` tool_use entries whose `file_path` ends in each file), and the after-change measurement for one real item: plan-reviewer calls per review, plan-reviewer look-up share, code-reviewer calls per spawn, and the two Phase 4.5 protocol Read counts. The line `Verdict: PASS for 2026-12-03-104204-reviewers-and-fixers-batch-look-ups-and-read-their-rules-once Validation 3` is written ONLY when ALL hold: plan-reviewer calls per review below baseline, plan-reviewer look-up share below baseline, code-reviewer calls per spawn below baseline, and each protocol file Read exactly once in a Phase 4.5 loop with no compaction (more than one iteration when the item had one). Otherwise — any measure not below baseline, or no post-change item could be run before merge — the file states which measures are pending or failed and carries no `Verdict:` line (never a fabricated number); the PR body links to it.

**Part B — Phase 4.5 protocol read once**
- [ ] AC3: Given a Phase 4.5 loop with more than one iteration, when Supervisor runs it, then `self-heal-advisory/SKILL.md` and `on-entry.md` are Read once at phase entry and not again each iteration — the `(every iteration)` qualifier on the Read in `loomwright/commands/supervisor.md` and the `used on every iteration` cell in SKILL.md's file index are replaced by wording that separates "read once" from "its per-iteration steps run every iteration".
- [ ] AC4: Given the session was compacted since the protocol was read, when the next iteration starts, then the protocol is Read again (the one re-read case), stated in the same sentence as AC3's rule.
- [ ] AC5: Given `loomwright/commands/supervisor.md` and `loomwright/agents/supervisor.md`, when they state when the Phase 4.5 protocol is read, then both say the same thing (once at phase entry; again only after a compaction) in the same change.

**Edge cases**
- [ ] AC6: Given look-ups that depend on each other (the second needs the first's result), when an agent runs them, then the stated rule permits running them in sequence — the rule text names *independent* look-ups only.
- [ ] AC7: Given a file the agent itself edited (the fix task), when it needs the file again, then the stated rule permits re-reading it.

**Guards**
- [ ] AC8: Given the new pin test `loomwright/scripts/test-lookup-batching-pins.sh`, when it runs, then it passes on the changed prompts and fails when the batching sentence is removed from any one of the three prompts or the compaction re-read clause is removed from either Supervisor surface.
- [ ] AC9: Given `bash scripts/check-token-budget.sh`, when it runs, then it passes, with `loomwright/docs/prompt-token-budgets.json` `measured`/`budget` and the mirror rows in `loomwright/docs/ARCHITECTURE_CONTRACTS.md` §"Prompt Token Budgets" updated in the same change for every entry the edit changes (`plan-reviewer`, `code-reviewer`, `supervisor` agents; `self-heal-advisory` skill; `supervisor` command), and `bash scripts/ci-local.sh --affected` passes; a `changelog.d/` fragment carries the release note (lane PR — never bump).

**Non-goals (from the requirement):** no change to what the reviewers check or how findings are judged; no change to the heal-round limit or `heal_review_scope`; worker prompts are out of scope.

## Scope widening
- docs/evidence/reviewers-batch-lookups-read-once.md
- loomwright/scripts/test-lookup-batching-pins.sh
- accepted: LP-SCOPE 2026-12-03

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
- When one surface restates a list, table or enumeration owned by another, the restating copy is updated in the SAME change as its authority, or it is replaced by a pointer to that authority — a second copy that drifts silently is the defect, not the drift.
  - id: process-when-one-surface-restates-a-list-table-or-enumeration-owned-by-another-the-restating-copy-is-updated-in-the-same-change-as-its-authority-or-it-is-replaced-by-a-pointer-to-that-authority-a-second-copy-that-drifts-silently-is-the-defect-not-the-drift
  - enforcement: advisory
  - category: process
  - check (data only, NOT executed by this reader): (none)

## File Impact Map

| Group | Files to Modify (lines at base) | Files to Create | Confidence |
|-------|----------------|-----------------|------------|
| reviewer prompts | `loomwright/agents/plan-reviewer.md` (430), `loomwright/agents/code-reviewer.md` (449) | — | HIGH |
| Phase 4.5 protocol | `loomwright/skills/self-heal-advisory/SKILL.md` (492) | — | HIGH |
| Supervisor surfaces | `loomwright/commands/supervisor.md` (236), `loomwright/agents/supervisor.md` (662 — appended to the existing Phase 4.5 "Protocol authority" stanza, the single place that states the read rule) | — | HIGH |
| budgets | `loomwright/docs/prompt-token-budgets.json` (82), `loomwright/docs/ARCHITECTURE_CONTRACTS.md` (1052 — only the existing §"Prompt Token Budgets" mirror rows change, it is their single mirror home) | — | HIGH |
| pins + evidence + release | — | `loomwright/scripts/test-lookup-batching-pins.sh`, `docs/evidence/reviewers-batch-lookups-read-once.md`, `changelog.d/reviewers-batch-lookups-read-once.md` | HIGH |

**Module layout (one home per new responsibility):**
- Batching + no-re-read rule (plan reviewer) → `loomwright/agents/plan-reviewer.md` §"Mission" paragraph that already states "You are read-only (Read, Glob, Grep)." — one sentence appended there.
- Same rule (code reviewer) → `loomwright/agents/code-reviewer.md` §"Critical Rules" — one bullet.
- Same rule (fix task) → the fix `Task(` prompt in `loomwright/skills/self-heal-advisory/SKILL.md` Part 2 — one line in its `Task:` list (the fix task is the only one of the three that edits, so its line carries the AC7 "a file you edited may be re-read" clause).
- Read-once rule → the existing Phase 4.5 "Protocol authority" sentence in each of `agents/supervisor.md` and `commands/supervisor.md` plus the file-index row in SKILL.md (no new section anywhere; three agent prompts do NOT share a module — each is a self-contained spawn prompt, so no extract row).
- Pin test → new `loomwright/scripts/test-lookup-batching-pins.sh` (CI's anti-drift loop globs `loomwright/scripts/test-*.sh`, so it runs with no workflow edit). No existing pin test owns these five prompt surfaces jointly.

> **Validator-owned surfaces:** `scripts/check-token-budget.sh` reads `prompt-token-budgets.json` and the `ARCHITECTURE_CONTRACTS.md` mirror tables (both in the map); `scripts/check-doc-currency.sh` scans the doc surface (in the map; no count/version claim is added); `scripts/check-prompt-history-refs.sh` scans every edited prompt against `loomwright/docs/prompt-history-refs-baseline.json` (the new text must carry no history reference — no dates, PR numbers or "baseline" story in the prompts — so the baseline file needs no change).

## Touched-file invariants

> Grounded at base `56a2b6aa7f4ed67581e7ed6571c479d4ded0d104`. Every worker re-checks the entries for the files in its lanes before hand-back.

- **`loomwright/agents/plan-reviewer.md`** — keep: read-only contract `You are read-only (Read, Glob, Grep).`; no criterion, severity or `PLAN_REVIEW_RESULT` field changes (requirement non-goal); keep: history-ref count at or below its `prompt-history-refs-baseline.json` entry `"loomwright/agents/plan-reviewer.md": 8`; pinned by: `check-token-budget.sh` (`.agents["plan-reviewer"]`).
- **`loomwright/agents/code-reviewer.md`** — keep: `### Critical Rules` heading and every existing bullet; the `CODE_REVIEW_RESULT` schema and §5 EXECUTION repro rules unchanged; keep: the frontmatter `disallowedTools: Write, Edit, NotebookEdit, Task, TaskOutput, WebSearch, WebFetch`; history refs ≤ `"loomwright/agents/code-reviewer.md": 3`; pinned by: `check-token-budget.sh` (`.agents["code-reviewer"]`), `loomwright/scripts/test-validate-code-review-result.sh` (reads `agents/code-reviewer.md`), `loomwright/scripts/test-execution-directive-seam.sh` (pins the Critical Rules `Read-only via Bash too` bullet — the list the new bullet joins).
- **`loomwright/skills/self-heal-advisory/SKILL.md`** — keep: the fix `Task(` block's `Task:` list starting `1. Address each issue above.` and its existing numbered steps (1a, 2, 3, 3a …) — add, never renumber; keep the per-iteration step texts `RUNS ON EVERY ITERATION` … `not only the first` (pinned by `loomwright/scripts/test-deviations-advisory-seam.sh`), `**EXECUTION DIRECTIVE (every iteration` and `**ANTI-OVERLAP (every iteration` (pinned by `loomwright/scripts/test-execution-directive-seam.sh`) — those describe steps that RUN every iteration and must stay; only the file-index cell `| Phase 4.5 entry; used on every iteration |` is about READING and changes; mirror: on-entry.md's own header `not needed again on later iterations` already matches the read-once rule (on-entry.md is not edited); history refs ≤ `"loomwright/skills/self-heal-advisory/SKILL.md": 20`; pinned by: `check-token-budget.sh` (`.skills["self-heal-advisory"]`), `loomwright/scripts/test-phase45-rounds-seam.sh` (pins the fix-task step `3. Run type-check and tests locally before finishing`), `loomwright/scripts/test-heal-review-scope-seam.sh` and `loomwright/scripts/test-brief-conformance-seam.sh` (read this file) — run all of them before hand-back.
- **`loomwright/commands/supervisor.md`** — change only the `/skills/self-heal-advisory/SKILL.md")` (every iteration)` qualifier inside the Phase 4.5 paragraph; keep the rest of that paragraph (`escalation.md` / `multi-voter.md` / `completion-tail.md` read-when rules); mirror: `agents/supervisor.md`'s stanza (AC5); history refs ≤ `"loomwright/commands/supervisor.md": 2`; pinned by: `check-token-budget.sh` (`.commands["supervisor"]`, 705 proxy-token headroom at base).
- **`loomwright/agents/supervisor.md`** — keep: the stanza opening `**Protocol authority (read at phase entry):** \`Read("${CLAUDE_PLUGIN_ROOT}/skills/self-heal-advisory/SKILL.md")\`` and the VERBATIM completion-tail guard elsewhere in Phase 4.5 untouched; mirror: `commands/supervisor.md` (AC5); history refs ≤ `"loomwright/agents/supervisor.md": 26`; pinned by: `check-token-budget.sh` (`.agents["supervisor"]`).
- **`loomwright/docs/prompt-token-budgets.json` + `loomwright/docs/ARCHITECTURE_CONTRACTS.md`** — keep: the JSON's `"raise_rule"` (budget raised only when breached, `note` one line under 200 chars, history never in `note`); mirror: each changed entry's `measured`/`budget` equals its row in §"Prompt Token Budgets" (agent table row `| \`code-reviewer\`     | 19452 | 17683¹ | 1 |` style); pinned by: `scripts/check-token-budget.sh`.

## Pin mutations

| Pin | Mutation (one line, applied to the code the pin protects) |
|-----|-------------------------------------------------------------|
| `loomwright/scripts/test-lookup-batching-pins.sh` — plan-reviewer batching sentence | delete `independent reads and searches` in `loomwright/agents/plan-reviewer.md` |
| `loomwright/scripts/test-lookup-batching-pins.sh` — code-reviewer batching bullet | delete `independent reads and searches` in `loomwright/agents/code-reviewer.md` |
| `loomwright/scripts/test-lookup-batching-pins.sh` — fix-task batching line | delete `independent reads and searches` in `loomwright/skills/self-heal-advisory/SKILL.md` |
| `loomwright/scripts/test-lookup-batching-pins.sh` — commands/supervisor.md compaction clause | delete `after a compaction` in `loomwright/commands/supervisor.md` |
| `loomwright/scripts/test-lookup-batching-pins.sh` — agents/supervisor.md compaction clause | delete `after a compaction` in `loomwright/agents/supervisor.md` |

(The worker chooses the exact sentences; the needle each pin greps must be the literal in the Mutation cell, kept on one line, so `loomwright/scripts/run-pin-mutations.sh` can apply these rows.)

## Subtask Structure

| # | Title | Acceptance Criteria Subset | Est. Files (modify/create) | Skills | Status |
|---|-------|---------------------------|---------------------------|--------|--------|
| 1 | Batching + read-once rules, pins, budgets, evidence | all | 7 modify, 3 create | `skills/quality-checklist/SKILL.md` | LAUNCHABLE |

### Subtask Contracts

```yaml
# Subtask 1
provides:
  - {kind: "file", path: "loomwright/scripts/test-lookup-batching-pins.sh"}
  - {kind: "file", path: "docs/evidence/reviewers-batch-lookups-read-once.md"}
  - {kind: "file", path: "changelog.d/reviewers-batch-lookups-read-once.md"}
  - {kind: "symbol", path: "loomwright/agents/plan-reviewer.md", name: "independent reads and searches"}
  - {kind: "symbol", path: "loomwright/agents/code-reviewer.md", name: "independent reads and searches"}
  - {kind: "symbol", path: "loomwright/skills/self-heal-advisory/SKILL.md", name: "independent reads and searches"}
  - {kind: "symbol", path: "loomwright/commands/supervisor.md", name: "after a compaction"}
  - {kind: "symbol", path: "loomwright/agents/supervisor.md", name: "after a compaction"}
requires: []
lanes:
  - "loomwright/agents/plan-reviewer.md"
  - "loomwright/agents/code-reviewer.md"
  - "loomwright/skills/self-heal-advisory/SKILL.md"
  - "loomwright/commands/supervisor.md"
  - "loomwright/agents/supervisor.md"
  - "loomwright/docs/prompt-token-budgets.json"
  - "loomwright/docs/ARCHITECTURE_CONTRACTS.md"
  - "loomwright/scripts/test-lookup-batching-pins.sh"
  - "docs/evidence/reviewers-batch-lookups-read-once.md"
  - "changelog.d/reviewers-batch-lookups-read-once.md"
external_requires:
  - "a post-change /automate item's token ledger for the AC2 measurement (owner-run; pending is an allowed outcome)"
```

## Parallelism Analysis

single-agent (no fan-out)

### Batch Plan
- **Recommended workers:** 1

## Skill References

| Subtask | Skills |
|---------|--------|
| 1 | `skills/quality-checklist/SKILL.md` |

## Risk Assessment

| Risk | Impact | Mitigation |
|------|--------|------------|
| An agent batches look-ups that were not independent and acts on a stale assumption | MEDIUM | Rule text names *independent* look-ups only and explicitly allows sequencing dependent ones (AC6) |
| A worker over-edits "every iteration" wording that describes steps that RUN every iteration (1g, 1h, EXECUTION DIRECTIVE, ANTI-OVERLAP) and turns pinned seam tests red | MEDIUM | Touched-file invariants list those pinned literals; only the READ-wording sites change |
| Dropping the per-iteration read loses the protocol after a mid-loop compaction | MEDIUM | AC4: re-read after a compaction, stated in the same sentence on both Supervisor surfaces |
| Token budgets: `commands/code-reviewer`-style tight headroom; the five edited entries have 705–1995 proxy tokens headroom at base, and the JSON `measured` already lags live | LOW | Re-measure all five, update `measured` (and `budget` only if breached) with mirror rows in the same edit (AC9) |
| New prompt text adds a history reference and trips `check-prompt-history-refs.sh` | LOW | No dates, PR numbers or measurement story in prompts — the story goes to the changelog fragment and evidence file |
| AC2's after-change number cannot be measured before merge (the installed plugin only picks up the prompts after release) | MEDIUM | Evidence file records baseline + command and states "pending" honestly; owner runs Validation 3 on the next item after release |

## Configuration
- **Workers:** 1
- **Mode:** single-agent
- **Estimated batches:** 1
- **Base Branch:** main

## Handoff
```
/supervisor job: .supervisor/jobs/pending/2026-12-03-reviewers-batch-lookups-read-once.md
```

## Outcome
- **Status:** completed
- **Completed:** 2026-12-03T13:46:02Z
- **PR:** https://github.com/vikashruhilgit/loomwright/pull/1089
- **Branch:** feature/reviewers-batch-lookups-read-once
- **Files changed:** 10
- **Heal loop ran:** true
- **Heal decision:** PASS
- **Heal iterations:** 0
- **Red team advisory:** disabled
- **Until-mergeable dispatched:** false
- **Test guard:** armed
- **Summary:** Plan reviewer, code reviewer and the Phase 4.5 fix task now batch independent look-ups and skip re-reading unchanged files; both Supervisor surfaces read the Phase 4.5 protocol once at phase entry and again only after a compaction. New pin test (5/5 mutations held), budgets re-measured, changelog fragment, evidence file with baseline and commands (after-change measures pending, no Verdict line). Phase 4.5 review PASS on round 1 with one LOW dismissed below the MEDIUM floor; ground truth 2/2.

## Not verified
- **plan-reviewer, code-reviewer, fix-task and Supervisor Phase 4.5 runtime behaviour** — prompt-only change; installed plugin picks it up only after release, so the AC2 after-change measurement is owner-run and pending (subtask 1)
