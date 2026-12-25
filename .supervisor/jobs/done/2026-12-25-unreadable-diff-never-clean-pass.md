# Supervisor Job: A review that could not read the diff never counts as a clean pass (probe first)

## Environment
- **Project:** L36 (loomwright marketplace repo, lane clone)
- **CLAUDE.md:** ✓ Found (fresh)
- **Git:** clean (0 files), branch: main
- **GitHub CLI:** ✓ Authenticated
- **Blockers:** 0 | **Warnings:** 0
- **Source requirement:** .supervisor/requirements/archive-gaps-2026-12-21/2026-12-21-231603-a-review-that-could-not-read-the-diff-never-counts-as-a-clean-pass.md
- **Base commit:** 2a031d02a87e067b7cea2e47ff3e3a7f8db34679

## Feasibility

| # | Check | Verdict | Detail |
|---|-------|---------|--------|
| 1 | Tech Stack Compatibility | GO | Bash + Python 3 + Markdown prompts — the plugin's own stack; no new dependency |
| 2 | Dependency Availability | GO | Uses the existing validator, drain driver and golden-fixture harness |
| 3 | Architecture Fit | GO | The reviewer prompt already names "diff unreadable → NEEDS_HUMAN" (`agents/code-reviewer.md` decision matrix); the change closes the gaps around it without a new decision value |
| 4 | Scope vs Supervisor Capability | GO | Single worker; ~12 files, most edits a few lines |
| 5 | Hard Blockers | CAUTION | No seam injects a failing diff read into a spawned reviewer, so the probe drives the parsing/validation layer with recorded stopped-review outputs (the requirement's named fallback). Some files the fix needs sit outside the requirement's Touches (recorded in `## Scope widening`) |

**Overall Verdict:** CAUTION

## Task
**Goal:** Find out — with a committed, test-pinned probe — whether a review seat whose diff read failed (command exits non-zero, or returns empty for a PR that has changed files) can end as a clean PASS / READY in `/review-pr` or Supervisor Phase 4.5, and where it can, make it come back as not reviewed (`NEEDS_HUMAN` → `ESCALATED`) instead.

**Problem Statement:**
The owner, who trusts `/review-pr` and Phase 4.5 to say a PR is reviewed, needs a review that could not read the diff to never show up as green, because a `gh` sign-in problem or a failed diff read would otherwise pass an unreviewed PR.
Currently, `agents/code-reviewer.md` tells the reviewer to return `NEEDS_HUMAN` with a `file: environment` issue when the diff cannot be read, and both loops map `NEEDS_HUMAN` to `ESCALATED`. Reading the code (not yet run) shows three places that could still yield a green result: (a) nothing tells the reviewer that an EMPTY diff for a PR with changed files is an unreadable diff, so it can PASS "no changes"; (b) `validate-code-review-result.py` accepts a PASS (or FAIL) block that carries a `file: environment` issue with no `needs_human` key (v3 rule o already blocks one marked `needs_human: true` under any decision but NEEDS_HUMAN); (c) under `--until-mergeable`, the earned fallback review's report to `review-heal-next-step.sh` carries only findings — the reviewer's `decision` is dropped, and the spawn's `then:` text says to send `[]` "when the review found no new issue", which the driver turns into READY.
Success looks like: a probe test records what each seat yields today; every seat that yields PASS/READY on a failed diff read yields `NEEDS_HUMAN`/`ESCALATED` after the change; a successful diff read behaves exactly as before.

## Acceptance Criteria

**Probe (first, decides the rest):**
- [ ] AC1 — Given recorded stopped-review outputs for a failed diff read (the documented environment-blocked `NEEDS_HUMAN` block from `agents/code-reviewer.md`, a PASS block a reviewer returns after reading an empty diff, a PASS block carrying a `file: environment` issue marked `needs_human: true` — blocked today by v3 rule o — and a PASS block carrying a `file: environment` issue with no `needs_human` key — the open case; each is its own row in the evidence table), when each is driven through `validate-code-review-result.py --raw`, through the `/review-pr` default loop's decision mapping, through the `--until-mergeable` drain's earned fallback review (`review-heal-next-step.sh`, a golden-style case fed the report the spawn's `then:` text yields for that result), and through the Phase 4.5 loop's decision mapping, then a new test `loomwright/scripts/test-unreadable-diff-review.sh` records and asserts what each yields today (validator allow/block, loop decision, drain `decision`, `heal_decision`), and a committed evidence file `docs/evidence/unreadable-diff-review-probe.md` contains a table of each seat × input → today's outcome plus the commands that produced it, and the PR body links to it. Where a seat is prose-only (no script decides it), the test pins the prose line that decides it and the evidence file says so.

**Only for a seat the probe shows yielding PASS / READY / a clean outcome:**
- [ ] AC2 — Given a review seat whose diff read failed (the diff command exits non-zero, or returns empty while the same scope's changed-file list is non-empty), when the reviewer emits its result, then its `CODE_REVIEW_RESULT` decision is `NEEDS_HUMAN` with a `file: environment` BLOCKING issue whose `description` and the block's `summary` name the unreadable diff — never `PASS`. (Prompt rule in `agents/code-reviewer.md`, plus a validator rule in `validate-code-review-result.py` that blocks any block carrying a `file: environment` issue whose decision is not `NEEDS_HUMAN`.)
- [ ] AC3 — Given that result in `/review-pr` (default loop, and the `--until-mergeable` earned fallback review), then the run ends `ESCALATED` (the existing mapping; for the fallback, the `then:` text tells the main thread to report each `needs_human` issue as `confirmed` with `auto_fixable: false`, never `[]`, so the driver's existing confirmed-not-auto-fixable branch escalates), never `READY`/`PASS`.
- [ ] AC4 — Given that result in Phase 4.5, then `heal_decision` is not `PASS` (it is `ESCALATED`), and the escalation PR comment / heal report states the PR was not reviewed and why.
- [ ] AC5 — Given a review seat whose diff read succeeds, then behaviour is unchanged: the existing suites (`test-validate-code-review-result.sh`, `test-review-heal-next-step.sh` incl. its golden leg, `test-heal-review-scope-seam.sh`, `test-contract-impact-lens.sh`, `test-brief-conformance-seam.sh`) pass, and the probe test asserts that a valid non-environment PASS block still passes the validator and maps to PASS, and that the fallback report `[]` for a review that read a non-empty diff still yields READY.

**If the probe shows every seat already fails closed:**
- [ ] AC6 — The PR adds only the regression test (`test-unreadable-diff-review.sh`) pinning today's fail-closed outcome, plus the evidence file and changelog fragment, and the evidence file says so.

**Invariants:**
- [ ] AC7 — No new `CODE_REVIEW_RESULT` decision value is added (`VALID_DECISION` stays `("PASS", "FAIL", "NEEDS_HUMAN")`); `loomwright/docs/RESULT_SCHEMAS.md` changes only if the reason field's documented values change, in the same PR.
- [ ] AC8 — The CI `claude-review` lens's existing "not actually reviewed" check (`.github/workflows/claude-code-review.yml`) is left as it is — the diff does not touch that file.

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

## Scope widening
- `loomwright/scripts/test-unreadable-diff-review.sh` (CREATE — the probe test; the requirement's Touches name only the two existing suites, but the probe spans four seats, so it gets its own suite)
- `docs/evidence/unreadable-diff-review-probe.md` (CREATE — evidence file for AC1, required by the evidence rule)
- `changelog.d/unreadable-diff-never-clean-pass.md` (CREATE — the lane PR's release fragment)
- `loomwright/scripts/fixtures/review-heal-golden/fallback-no-review-lens/expected.out`, `.../fallback-once-per-run/expected.out`, `.../fallback-ambiguous-output/expected.out`, `.../fallback-red-review-check/expected.out` (MODIFY, only if AC3's fallback `then:` sentence is added — each pins the spawn's `then:` text byte for byte)
- `loomwright/docs/result-schemas/code-review-result.md` (MODIFY, only if AC2's validator rule is added — it documents the validator's rule letters and must mirror the new one, per the house rule above)
- `loomwright/scripts/fixtures/review-heal-golden/fallback-*/expected.out` (the lane glob covering the four fixtures above)
- accepted: LP-SCOPE 2026-12-25

## Touched-file invariants

> Grounded at base `2a031d02a87e067b7cea2e47ff3e3a7f8db34679`. Every worker re-checks the entries for the files in its lanes before hand-back.

- **`loomwright/scripts/validate-code-review-result.py`** — keep: always exit 0 and the Stop/SubagentStop decision dialect: `INVARIANT: ALWAYS exits 0. Decision on stdout only — `{}` to allow,` — never the `ok` shape; the import-guard fail-safe block stays untouched; keep: `VALID_DECISION = ("PASS", "FAIL", "NEEDS_HUMAN")` unchanged (AC7). reuse: the module's own `emit(False, …)` and the existing `_issues(fields, rule)` / `def _check_needs_human(issues, decision):` helpers for the new rule — add the check inside the v3 path beside `_check_needs_human`, no new parser. mirror: every v3 rule letter is listed in the module docstring (`(p) REQUIRED changed-contract record`) and in `loomwright/docs/result-schemas/code-review-result.md` (`every rule-p message ends `(v3 rule p)``) — a new rule gets its letter in both, and its block message ends `(v3 rule q)` on exactly one line. fired by: the `hooks.json` SubagentStop matcher for `loomwright:code-reviewer`, the `Stop` hook via `--main-session`, and `--raw` from every routed seat (`docs/PROVIDER_ROUTING.md` routed seat protocol — a failed validation there falls back to the Claude Task). pinned by: `loomwright/scripts/test-validate-code-review-result.sh` (its `assert_block` / `assert_pass` cases must stay green) and `loomwright/scripts/test-contract-impact-lens.sh`, whose `(example) the environment-blocked example passes the real validator with one unverified entry` check runs the reviewer prompt's own environment-blocked example through this validator — rule q must keep that `NEEDS_HUMAN` example passing.
- **`loomwright/scripts/review-heal-next-step.sh`** — keep: `set -uo pipefail`; no `gh pr merge` and no `--force` anywhere (leg S); every printed `do` stays `spawn|done` (leg E); the fallback is still ONE spawn per run (`fallback_already_spawned`). reuse: extend the existing `then_f` string by one more `then_f="$then_f"' …'` line next to `then_f="$then_f"' A dismissed finding without that evidence is refused.'` — no new step, no new report key; the fallback report is still validated by `rh_check_findings "$RESULT" fallback`. mirror: the fallback report shape (`verdict`/`finding`/`severity`/`auto_fixable`) is unchanged, so `skills/review-heal/fallback-review.md` needs no edit. pinned by: `loomwright/scripts/test-review-heal-next-step.sh` leg G — the four fallback golden cases' `expected.out` contain the `then:` text byte for byte (`when the review found no new issue`) and must be regenerated in the same change; leg R pins the evidence sentence.
- **`loomwright/agents/code-reviewer.md`** — keep: the decision-matrix row `| Environment prevents a normal review (diff unreadable` and §"Environment-Blocked Reviews (failure path)" rules 1–6 (read ≥2 files, `file: environment`, `needs_human: true`, the `unverified` contract_impact entry); keep NEEDS_HUMAN reserved for true judgment calls / environment blocks. mirror: the Phase 4.5 re-review scope line in `skills/self-heal-advisory/SKILL.md` keeps `a `file: environment` finding` always reportable (pinned by `loomwright/scripts/test-heal-review-scope-seam.sh` `EX_ENV`). pinned by: `loomwright/scripts/test-brief-conformance-seam.sh` (reads this file), `loomwright/scripts/test-contract-impact-lens.sh` (reads this file as `$AGENT` and extracts its environment-blocked example — keep that example block's shape and its `contract: review environment-blocked` entry), and the `code-reviewer` agent budget in `loomwright/docs/prompt-token-budgets.json`.
- **`loomwright/docs/result-schemas/code-review-result.md`** — keep: every existing rule bullet and field line byte-stable (e.g. `house_rule_verdicts: object[]`, the `contract_impact` bullet ending `(v3 rule p)`); the change is one added bullet for rule q. pinned by: `loomwright/scripts/test-contract-impact-lens.sh` (reads it as `$SCHEMA`, incl. a mutation on its `verdict` enum line) and `loomwright/scripts/test-validate-code-review-result.sh` (field-line pins).
- **`loomwright/docs/prompt-token-budgets.json`** and **`loomwright/docs/ARCHITECTURE_CONTRACTS.md`** (budget mirror row only) — keep: a budget raised in the JSON is raised in its mirror row in the same change (measured + ~10%); never lower another entry. pinned by: `scripts/check-token-budget.sh` (reads the JSON as `BUDGET_JSON` and checks the mirror table). Only if that check fails after the prompt edits.
- **`loomwright/skills/self-heal-advisory/SKILL.md`** — keep: the NEEDS_HUMAN branch logic `human_issues = marked if marked else review.issues` and `heal_decision = ESCALATED`; the change is wording in the escalation comment only. pinned by: `loomwright/scripts/test-heal-review-scope-seam.sh` and `loomwright/scripts/fixtures/phase45-reviewer-prompt-base.txt` (the Phase 4.5 reviewer prompt — do not edit the spawn-prompt text, so that fixture stays byte-identical); the `self-heal-advisory` skill budget.

## Closed enumerations touched

> Only if AC2's validator rule lands. Sibling grep at base `2a031d02a87e067b7cea2e47ff3e3a7f8db34679`: `grep -rnF 'rule o)' --exclude=CHANGELOG.md --exclude-dir=.supervisor .` → 3 hits in 2 files; `grep -rnF 'rule p)' --exclude=CHANGELOG.md --exclude-dir=.supervisor .` → 14 hits in 3 files.

- **`(v3 rule q)`** — a new v3 validator rule letter (sibling: `(v3 rule p)`, `(v3 rule o)`) — must be named in:
  - `loomwright/scripts/validate-code-review-result.py` — the module docstring's v3 rule list (`(p) REQUIRED changed-contract record`) — extend with a `(q)` entry; the new block message ends `(v3 rule q)`.
  - `loomwright/docs/result-schemas/code-review-result.md` — the per-rule field contract bullets (`every rule-p message ends `(v3 rule p)``) — extend with one bullet for rule q.
  - `loomwright/docs/result-schemas/schema-versioning.md` — a history log of schema changes (rules m, n, p each have an entry) — no change: it is not a closed list, and rule q adds no field and no `schema_version` change; it only binds the existing `file: environment` sentinel's documented meaning (environment-blocked ⇒ NEEDS_HUMAN, already the reviewer prompt's rule) in code. The rule's contract is recorded in `code-review-result.md`, its single source. Keeping this file out also keeps the change at 12 files (the `context-bound` bound).
  - `loomwright/scripts/test-validate-code-review-result.sh` — section header comments (`# Section P covers the REQUIRED `contract_impact` (v3 rule p`) and rule-p reason checks — no change: a per-section comment list of the suite's own sections, not a closed list of rule letters; rule q's cases live in the new probe suite.
- No new `decision` value (AC7): `VALID_DECISION` is not extended.

## Pin mutations

| Pin | Mutation (one line, applied to the code the pin protects) |
|-----|-------------------------------------------------------------|
| `loomwright/scripts/test-unreadable-diff-review.sh` — validator blocks a PASS block carrying a `file: environment` issue (only if AC2 lands) | delete `(v3 rule q)` in `loomwright/scripts/validate-code-review-result.py` |
| `loomwright/scripts/test-unreadable-diff-review.sh` — fallback `then:` text tells the main thread to report a NEEDS_HUMAN review's issues confirmed / not auto-fixable (only if AC3 lands) | delete `auto_fixable: false — never []` in `loomwright/scripts/review-heal-next-step.sh` |
| `loomwright/scripts/test-unreadable-diff-review.sh` — reviewer prompt names an empty diff with changed files as unreadable (only if AC2 lands) | delete `returns empty while` in `loomwright/agents/code-reviewer.md` |
| `loomwright/scripts/test-unreadable-diff-review.sh` — Phase 4.5 escalation report says the PR was not reviewed (only if AC4 lands) | delete `the PR was not reviewed` in `loomwright/skills/self-heal-advisory/SKILL.md` |
| `loomwright/scripts/test-unreadable-diff-review.sh` — today's fail-closed reviewer row (always) | delete `| Environment prevents a normal review (diff unreadable` in `loomwright/agents/code-reviewer.md` |

Each new literal above (`(v3 rule q)`, `auto_fixable: false — never []`, `returns empty while`, `the PR was not reviewed`) must appear on exactly ONE line of its file so the delete mutation is machine-applicable; if the worker words a fix differently, it updates this table's literal to the one it wrote.

## Subtask Structure

| # | Title | Acceptance Criteria Subset | Est. Files (modify/create) | Skills | Status |
|---|-------|---------------------------|---------------------------|--------|--------|
| 1 | Probe the four review seats on a failed diff read; close each seat the probe shows green | all | 9 modify (+2 budget files only if `check-token-budget.sh` fails), 3 create | `skills/review-heal/SKILL.md`, `skills/self-heal-advisory/SKILL.md`, `skills/quality-checklist/SKILL.md` | LAUNCHABLE |

Why one subtask: at most 12 files change (14 only if both budget files need a raise), the 4 golden `expected.out` files are mechanical regenerations, and changed lines are far below 800; any split would serialize on the shared probe test (`file-conflict`) with no fan-out gain.

Work order inside the subtask: (1) write the probe test against base behaviour and run it; (2) write the evidence table from its output; (3) apply only the fixes for the seats it showed green (AC2–AC4), or none (AC6); (4) re-run the probe, now asserting the fixed outcomes, plus the existing suites. The evidence file records both the before and the after outcome.

### File Impact Map

| Group | Files to Modify (lines at base) | Files to Create | Confidence |
|-------|----------------|-----------------|------------|
| probe | — | `loomwright/scripts/test-unreadable-diff-review.sh` (new suite — home for every probe case, so no probe case is appended to the 767-line validator suite or the 2028-line driver), `docs/evidence/unreadable-diff-review-probe.md` | HIGH |
| reviewer prompt | `loomwright/agents/code-reviewer.md` (474) | — | MEDIUM (conditional on probe) |
| validator | `loomwright/scripts/validate-code-review-result.py` (544 — appended: the single authority for CODE_REVIEW_RESULT validation rules; one small check beside `_check_needs_human`) | — | MEDIUM (conditional) |
| drain fallback | `loomwright/scripts/review-heal-next-step.sh` (2028 — appended: one sentence on an existing `then_f` string, no new responsibility), 4 × `loomwright/scripts/fixtures/review-heal-golden/fallback-*/expected.out` (regenerated) | — | MEDIUM (conditional) |
| Phase 4.5 report | `loomwright/skills/self-heal-advisory/SKILL.md` (528 — appended: wording inside the existing NEEDS_HUMAN branch) | — | MEDIUM (conditional) |
| schema doc mirror | `loomwright/docs/result-schemas/code-review-result.md` (106) | — | MEDIUM (only with the validator rule) |
| release | — | `changelog.d/unreadable-diff-never-clean-pass.md` | HIGH |
| budgets | `loomwright/docs/prompt-token-budgets.json` (83), `loomwright/docs/ARCHITECTURE_CONTRACTS.md` (1078 — the budget mirror row only) | — | LOW (only if `check-token-budget.sh` fails after the prompt edits) |

Not expected to change: `loomwright/skills/review-heal/SKILL.md` (631 — the default loop already maps NEEDS_HUMAN to ESCALATED: `if loop_decision == NEEDS_HUMAN:`), `loomwright/docs/RESULT_SCHEMAS.md` (174 — no decision or reason-field value changes), `loomwright/scripts/test-validate-code-review-result.sh` and `loomwright/scripts/test-review-heal-next-step.sh` (run, not edited — except the golden fixtures above). They are not in the subtask's `lanes:`; if the probe shows one needs an edit, the worker records it as an out-of-lane path (scope widening through the coordinator) and says why in the evidence file.

### Subtask Contracts

```yaml
# Subtask 1
provides:
  - {kind: "file", path: "loomwright/scripts/test-unreadable-diff-review.sh"}
  - {kind: "file", path: "docs/evidence/unreadable-diff-review-probe.md"}
  - {kind: "file", path: "changelog.d/unreadable-diff-never-clean-pass.md"}
requires: []
lanes:
  - "loomwright/scripts/test-unreadable-diff-review.sh"
  - "docs/evidence/unreadable-diff-review-probe.md"
  - "changelog.d/unreadable-diff-never-clean-pass.md"
  - "loomwright/agents/code-reviewer.md"
  - "loomwright/scripts/validate-code-review-result.py"
  - "loomwright/scripts/review-heal-next-step.sh"
  - "loomwright/scripts/fixtures/review-heal-golden/fallback-*/expected.out"
  - "loomwright/skills/self-heal-advisory/SKILL.md"
  - "loomwright/docs/result-schemas/code-review-result.md"
  - "loomwright/docs/prompt-token-budgets.json"
  - "loomwright/docs/ARCHITECTURE_CONTRACTS.md"
external_requires: []
```

## Context Pack

### Pack 1
- check: bash loomwright/scripts/test-unreadable-diff-review.sh && bash scripts/ci-local.sh --affected
- loomwright/agents/code-reviewer.md:360-370 — the decision matrix, incl. the environment-blocked row
- loomwright/agents/code-reviewer.md:400-440 — §"Environment-Blocked Reviews (failure path)" and its example block (probe input 1)
- loomwright/scripts/validate-code-review-result.py:130-140 — `VALID_DECISION` / severities
- loomwright/scripts/validate-code-review-result.py:342-360 — `_check_needs_human`, the neighbour for the new rule
- loomwright/scripts/review-heal-next-step.sh:1285-1300 — `rh_fallback` and the `then_f` text
- loomwright/scripts/review-heal-next-step.sh:1873-1890 — `rh_check_findings` fallback-mode report validation
- loomwright/scripts/fixtures/review-heal-golden/fallback-no-review-lens/drive:1-6 — the golden case shape to copy for the probe's drain case
- loomwright/skills/review-heal/SKILL.md:176-186 — default loop: NEEDS_HUMAN ⇒ ESCALATED
- loomwright/skills/self-heal-advisory/SKILL.md:350-372 — Phase 4.5 PASS / NEEDS_HUMAN branches

## Parallelism Analysis

single-agent (no fan-out)

### Batch Plan
- **Recommended workers:** 1

## Skill References

| Subtask | Skills |
|---------|--------|
| 1 | `skills/review-heal/SKILL.md`, `skills/self-heal-advisory/SKILL.md`, `skills/quality-checklist/SKILL.md` |

## Risk Assessment

| Risk | Impact | Mitigation |
|------|--------|------------|
| No seam injects a failing diff read into a spawned reviewer (Feasibility (Phase 2.5)) | MEDIUM | Drive the parsing/validation layer (`validate-code-review-result.py --raw`, `review-heal-next-step.sh` golden-style case) with recorded stopped-review outputs, and say so in the evidence file — the requirement's own named fallback. Prose-only seats (default `/review-pr` loop, Phase 4.5) are pinned by the line that decides them |
| Files outside the requirement's Touches (Feasibility (Phase 2.5)) | MEDIUM | Recorded in `## Scope widening` with `decision: pending-coordinator` for the coordinator's re-gate |
| A new validator rule blocks a legitimate block in the wild (e.g. a FAIL that also names an environment problem) | MEDIUM | The rule only binds the documented sentinel `file: environment`, which the reviewer prompt reserves for environment-blocked reviews; the probe asserts a normal PASS/FAIL without that sentinel still passes; on SubagentStop a block makes the reviewer re-emit, it never silently drops a review |
| Changing the fallback `then:` text breaks four golden fixtures byte for byte | LOW | Regenerate the four `expected.out` files in the same commit and run leg G |
| Prior churn on these paths (Prior churn (postmortem ledger)): drain_churn and self_heal_churn recur on `self-heal-advisory/SKILL.md`, `review-heal/SKILL.md`, `code-reviewer.md`, `review-heal-next-step.sh`, with a prior `self_heal_miss` | HIGH | Keep each edit to a sentence or one check; run every pinning suite listed in `## Touched-file invariants` before hand-back, not only `--affected` |
| The probe shows a seat already fails closed, and a fix is added anyway | LOW | AC6: fix only the seats the probe shows green; the evidence file lists which branch applied |

## Configuration
- **Workers:** 1
- **Mode:** single-agent
- **Estimated batches:** 1
- **Base Branch:** main

## Executable Acceptance
- corpus-task: doc-currency-green
- corpus-task: version-consistent

## Handoff
```
/supervisor job: .supervisor/jobs/pending/2026-12-25-unreadable-diff-never-clean-pass.md
```

## Outcome
- **Status:** completed
- **Completed:** 2026-12-25T11:47:50Z
- **PR:** https://github.com/vikashruhilgit/loomwright/pull/1320
- **Branch:** feature/unreadable-diff-never-clean-pass
- **Files changed:** 13
- **Heal loop ran:** true
- **Heal decision:** PASS
- **Heal iterations:** 3
- **Red team advisory:** disabled
- **Until-mergeable dispatched:** false
- **Test guard:** armed
- **Summary:** Probe test + evidence table showed three seats could end green on a failed diff read; closed with v3 validator rule q, a reviewer-prompt empty-diff rule, a fallback then: sentence plus a run-scoped held_human list in the drain, and Phase 4.5 escalation wording. Phase 4.5: 3 fix rounds (7 at-floor findings fixed incl. one red CI gate), final-fix verification PASS; 6 findings dismissed below floor / drift / nit / pre_existing (marker comment posted). Until-mergeable dispatch suppressed by .supervisor/config.json auto_review=false (the /automate engine owns the drain).

## Not verified
- **reviewer prompt on a real failing or empty git diff** — no seam injects a failed diff read into a spawned reviewer; only the prompt rule is pinned (subtask 1)
- **/review-pr default loop and Phase 4.5 loop end to end** — prose-only seats; their deciding lines are pinned and the mapping applied, the loops were not run (subtask 1)
- **PR body link to the evidence file** — the PR is opened by the Supervisor's FINALIZE, not by the worker (subtask 1)
