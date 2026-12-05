# Supervisor Job: A long-running worker hands over to a fresh one

## Environment
- **Project:** ~/Documents/work/AI/ai-agent-manager-lanes/automate-2026-12-03-052437/L7
- **CLAUDE.md:** ✓ Found (fresh)
- **Git:** clean (0 files), branch: main
- **GitHub CLI:** ✓ Authenticated
- **Blockers:** 0 | **Warnings:** 0
- **Source requirement:** .supervisor/requirements/2026-12-03-104207-a-long-running-worker-hands-over-to-a-fresh-one.md
- **Base commit:** ecc28476480820751eca3f1bb76d36ac55c6d167

## Feasibility

| # | Check | Verdict | Detail |
|---|-------|---------|--------|
| 1 | Tech Stack Compatibility | GO | Markdown agent prompts + one Python validator + bash gates, all existing stack |
| 2 | Dependency Availability | GO | No new dependency; reuses `result_block_parser.py` helpers (`present`, `is_empty_scalar`) |
| 3 | Architecture Fit | GO | Mirrors the existing same-worktree re-spawn shape (write-seat retry, pin-mutation re-spawn) in the Execute Manager poll loop |
| 4 | Scope vs Supervisor Capability | CAUTION | 16 files (> 12) — `context-bound` split into 2 sequential subtasks |
| 5 | Hard Blockers | CAUTION | Needs 6 paths outside the requirement's Touches (changelog fragment, validator test suite, schema-versioning log, evidence file, loop inventory, subagents rationale); a worker cannot measure its own context, so the limit is a tool-call count (requirement Assumption 1) |

**Overall Verdict:** CAUTION

## Task
**Goal:** When `.supervisor/config.json` sets a worker handover limit, a worker that passes it with work left writes a progress note at a safe point and returns `WORKER_RESULT` `status: partial` + `handover: <note path>`; its spawner (Execute Manager, or the Supervisor on the Single-Agent / Sequential paths) starts a fresh worker on the same subtask and tree from that note, without counting a failure.

**Problem Statement:**
The `/automate` owner needs long workers to restart small because a worker's context only grows (~40k → ~205k), so its late calls cost ~5× its early ones and workers are the largest cost in an item (~29M input tokens per item).
Currently the only continuation is resuming the same agent, which keeps its whole context. This causes the expensive ~200k-per-call tail.
Success looks like: with a low limit set, one worker hands over, a fresh worker finishes, the item reaches its normal park, and the per-item report shows the second worker starting near the first one's starting size.

## Design decisions
- decision: how a long worker's remaining work continues in a fresh context (T4 — a re-spawn lifecycle shared by the Execute Manager poll loop and the Supervisor's Single-Agent / Sequential paths)
  chosen: already in the repo — the same-tree re-spawn shape the poll loop already uses (same spawn template, same worktree, one extra prompt line), triggered by a worker-counted tool-call limit from `.supervisor/config.json` and carried by a progress-note file (axes: stack yes, manifest yes, blast radius yes, test cost yes, reversibility yes)
  rejected: resume the same agent (SendMessage continuation) — blast radius yes but it keeps the whole ~200k context, so it fails the goal itself; reversibility partial
  rejected: measure context tokens and hand over on a token threshold — a worker cannot read its own context size (requirement Assumption 1); test cost no (needs a harness reading runtime usage), manifest partial
  evidence: `agents/execute-manager.md` write-seat block "Task(... the Step 3 worker spawn, unchanged, in {worktree_path} ...); write_retried[subtask_id] = true" and the pin-mutation block "ONE bounded re-spawn — the crash-retry shape (retry once in same worktree)"; `.gitignore` line `.worker-summary*.md` already covers the note's file name
  revisit when: the runtime exposes a subagent's live context size to the subagent (then switch the limit from calls to tokens), or AC10's evidence shows the fresh worker re-reading most of the first worker's files
  status: confirmed

## Acceptance Criteria

Configuration (used by every criterion): `.supervisor/config.json` `worker_handover_calls` (positive integer — the tool-call count at which a worker hands over) and `worker_handover_max` (non-negative integer, default `2` — the maximum handovers per subtask). The spawner reads both once before its first worker spawn. When `worker_handover_calls` is set, every worker spawn carries one `Handover:` line (limit, this worker's handover number, the max); a fresh worker's spawn also carries `Handover note: <path>`. Note paths: `{worktree_path}/.worker-summary.handover-{k}.md` on the Parallel path (already ignored by the `.worker-summary*.md` line in `.gitignore`), `.supervisor/worker-summaries/{subtask_id}.handover-{k}.md` on the Single-Agent / Sequential paths.

**Happy path**
- [ ] AC1 — Given a worker whose spawn carries a `Handover:` line and whose tool-call count passes the limit with work left, when it reaches a safe point (no uncommitted half-edit: every file it touched is in a consistent, saved state), then it writes a progress note with the four headings `## Done`, `## Remaining`, `## Files touched`, `## Checks run` (each check with its last state), writes its `.worker-summary` file as today, and returns `WORKER_RESULT` with `status: partial` and the optional field `handover` set to the note's path (`agents/worker.md`). That handing-over worker may omit `self_review` (the final worker reviews the whole subtask, AC3): every restated copy of the `self_review` exemption list (`unless \`status: failed\` or \`no_changes: true\``) names the handover case too — `agents/worker.md` Step 5 item 5 and its `## WORKER_RESULT` output-format `self_review` line, plus the three `loomwright/docs/rationale/subagents.md` rows that quote them (the §Step 5 row, the §Error Handling row and the checklist line).
- [ ] AC2 — Given a `WORKER_RESULT` with `handover` whose note exists, when the Execute Manager's poll loop (or the Supervisor on the Single-Agent / Sequential path) reads it, then — checked BEFORE the `outputs_verified` disk gate, beside the write-seat outcomes — it records `worker_handover: {subtask_id} {k}/{max} note={path}` via `record_decision`, starts a fresh `loomwright:worker` with the same spawn template in the same worktree (or project root) plus the `Handover note:` line, does not add the subtask to `subtasks_failed`, does not increment any retry count, and does not emit an adjudication `EXECUTE_CHECKPOINT` for provides still missing on disk (`agents/execute-manager.md`, `agents/supervisor.md`, `skills/async-orchestration/SKILL.md` spawn contracts).
- [ ] AC3 — Given a chain of workers on one subtask, when the subtask completes, then the final worker's `WORKER_RESULT` covers the whole subtask as one worker's would: its `files_modified` / `files_created` / `files_deleted` are the union of every prior note's `## Files touched` and its own, its `outputs_verified` is the `verify-provides.sh` run over the whole tree, its `self_review` covers the whole subtask's diff, and on the Single-Agent driver path only this final result is reported to `supervisor-next-step.sh --result` (`agents/worker.md`, `agents/supervisor.md`).

**Edge cases**
- [ ] AC4 — Given `worker_handover_calls` absent (or not a positive integer), when workers run, then no spawn carries a `Handover:` line and worker, Execute Manager and Supervisor behaviour is unchanged.
- [ ] AC5 — Given a subtask that has already handed over `worker_handover_max` times, when the next worker is spawned, then its `Handover:` line says no handover is left, and that worker continues to completion without handing over; a `handover` result received anyway past the max is recorded `worker_handover_over_max: {subtask_id}` and handled as a plain `partial`.
- [ ] AC6 — Given a `handover` path that does not exist (or resolves outside the worker's own tree / `.supervisor/worker-summaries/`), when the spawner reads the result, then it records `worker_handover_note_missing: {subtask_id} {path}` and treats the result as a plain `partial` (today's path: disk gate, then the Step 1 carve-out checkpoint).

**Error scenarios**
- [ ] AC7 — Given `handover` present with `status` other than `partial`, or with an empty / `none` value, when `loomwright/scripts/validate-worker-result.py` validates the block, then it rejects it with a rule-14 reason; a `status: partial` block with a non-empty `handover` is accepted, and its `self_review` is optional (shape-checked when present) because the final worker's review covers the subtask (AC3). `loomwright/scripts/test-result-validators.sh` §B covers each accept and reject case.

**Validation (from the requirement — must pass before merge)**
- [ ] AC8 — Contract parity: `scripts/check-contract-parity.sh`'s WORKER_RESULT MANIFEST row ends `,self_review,handover`; `loomwright/docs/result-schemas/worker-result.md` documents `handover: string` in the same change; `bash scripts/check-contract-parity.sh` and `bash loomwright/scripts/test-check-contract-parity.sh` pass, the latter with a new `handover` pairing check and its negation mutant (same shape as the `self_review` pair).
- [ ] AC9 — Pre-push: `bash scripts/ci-local.sh --affected` passes (including `check-token-budget.sh`, `check-doc-currency.sh`, `test-loop-inventory.sh`, `test-citation-drift.sh`).
- [ ] AC10 — Running system: given an item with a long subtask and a low `worker_handover_calls`, when it runs through `/automate`, then a committed evidence file `docs/evidence/worker-handover.md` contains, in a fenced block, the per-item report lines (`emit-token-ledger.sh` per-item model calls) showing worker 1 handing over, worker 2 finishing, the item's park, and worker 2's first-call input size within ~20% of worker 1's first-call size, above the column-0 line `Verdict: PASS for 2026-12-03-104207-a-long-running-worker-hands-over-to-a-fresh-one Validation 4`; the PR body links to it. If the run cannot be made inside this Supervisor run, the file carries the exact reproduction steps and NO `Verdict:` line, and the worker lists the run under `not_verified` — never a fabricated verdict.

## Scope widening
- changelog.d/worker-hands-over-to-a-fresh-worker.md
- loomwright/scripts/test-result-validators.sh
- loomwright/docs/result-schemas/schema-versioning.md
- docs/evidence/worker-handover.md
- loomwright/docs/loop-inventory/supervisor.md
- loomwright/docs/rationale/subagents.md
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
| prompts (Subtask 1) | `loomwright/agents/worker.md` (255), `loomwright/agents/execute-manager.md` (770 — append the handover branch inside the existing poll loop, the single home of worker-result routing), `loomwright/agents/supervisor.md` (662 — append to Single-Agent / Sequential steps, the single home of the inline gates), `loomwright/skills/async-orchestration/SKILL.md` (434), `loomwright/docs/prompt-token-budgets.json` (82), `loomwright/docs/ARCHITECTURE_CONTRACTS.md` (1056 — budget mirror rows only, the single mirror of the json), `loomwright/docs/loop-inventory/supervisor.md` (1340 — new SV rows appended to its one Inventory table, the single decision-point inventory of the supervisor group), `loomwright/docs/rationale/subagents.md` (1265 — three existing rows re-worded in place, the single prompt-line inventory) | — | HIGH |
| contract (Subtask 2) | `loomwright/scripts/validate-worker-result.py` (565 — rule 14 appended after rule 13, the single home of WORKER_RESULT rules), `loomwright/docs/result-schemas/worker-result.md` (119), `loomwright/docs/result-schemas/schema-versioning.md` (67), `scripts/check-contract-parity.sh` (439), `loomwright/scripts/test-check-contract-parity.sh` (510 — append beside the `self_review` pairing check, the single home of MANIFEST pairing tests), `loomwright/scripts/test-result-validators.sh` (4019 — append to §B, the single home of worker-validator cases) | `changelog.d/worker-hands-over-to-a-fresh-worker.md`, `docs/evidence/worker-handover.md` | HIGH |

**Module layout — one home per new responsibility:** handover procedure → `agents/worker.md` (new `### Step 4.5: Hand over at the limit`); handover routing on the Parallel path → `agents/execute-manager.md` poll loop, beside the write-seat outcomes; inline-path routing → `agents/supervisor.md` Single-Agent step 1 / Sequential step (no new `###`/`####` heading — `test-loop-inventory.sh` heading coverage); spawn lines → `skills/async-orchestration/SKILL.md` §"Subagent Spawn Contracts" (no new heading); validator rule 14 → `validate-worker-result.py`, reusing `present` / `is_empty_scalar` from `result_block_parser.py` (no new helper). No helper is copied by 2+ siblings — no extract row.

> **Validator-owned surfaces:** `check-token-budget.sh` (agents/skills budgets → `prompt-token-budgets.json` + the ARCHITECTURE_CONTRACTS mirror rows), `check-contract-parity.sh` (MANIFEST ↔ validator source ↔ `worker.md` field presence), `test-loop-inventory.sh` (headings + `q:` anchors of `supervisor.md` and `async-orchestration/SKILL.md`), `check-doc-currency.sh`, `test-citation-drift.sh` — all folded into the map above.

### File Overlap Detection

| Group A | Group B | Overlapping Files | Serialization Required |
|---------|---------|-------------------|----------------------|
| prompts | contract | none | YES — Subtask 2's `check-contract-parity.sh` field-presence check needs `handover` in `worker.md` (Subtask 1) |

## Touched-file invariants

> Grounded at base `ecc28476480820751eca3f1bb76d36ac55c6d167`. Every worker re-checks the entries for the files in its lanes before hand-back.

- **`loomwright/scripts/validate-worker-result.py`** — keep: the fail-safe wrapper `run_validator(main)` (always exit 0, decision via the printed shape); rule order — rule 14 is appended after rule 13's block so every older rule's reason still wins on a block that breaks both; rule 13's constants `SELF_REVIEW_PARTS = ("checklist", "repro", "sweep", "invariants")` unchanged; reuse: `present(fields, …)` and `is_empty_scalar` already imported from `result_block_parser.py`; the rule-13 requirement expression `self_review_required = (` gains the clause `and not has_handover` (exact text `and not no_changes and not has_handover`), and rule 14's status check uses the exact text `if has_handover and status != "partial":`; extend the docstring rule list with a `(14) handover` entry (the docstring is where the `R4 DISCLOSURE` convention lives); mirror: `docs/result-schemas/worker-result.md`'s `self_review: object[]` line and validation-rule bullets; fired by: `hooks.json` SubagentStop[loomwright:worker]; pinned by: `loomwright/scripts/test-result-validators.sh` (`echo "== B. validate-worker-result.py — 8 rules =="`) and `scripts/check-contract-parity.sh` pin-drift (`err pin-drift "hooks.json [$matcher] rule source no longer mentions '$f'`).
- **`scripts/check-contract-parity.sh`** — keep: the MANIFEST's 4 columns (a fifth column fail-opens its out-of-tree consumer); `handover` is appended at the END of the row `worker|worker.md|WORKER_RESULT|schema_version,task_id,status,files_modified,summary,outputs_verified,outputs_gap,out_of_lane,deviations,not_verified,no_changes,self_review`; mirror: the validator source must mention `handover` outside comments/docstrings (the gate strips them) and `agents/worker.md` must mention it (field presence); pinned by: `loomwright/scripts/test-check-contract-parity.sh` (`mk("worker",[`).
- **`loomwright/scripts/test-check-contract-parity.sh`** — keep: the `pass`/`total` accounting and the final `echo "test-check-contract-parity: $pass/$total passed"`; reuse: the `self_review` pairing pattern `SR_ROW_RE='^worker\|worker\.md\|WORKER_RESULT\|.*,self_review(,[a-z_]+)*$'` and its `sed -E` negation mutant — the new `handover` pair copies that shape; the `mk("worker",[` field list gains `"handover"`.
- **`loomwright/scripts/test-result-validators.sh`** — keep: section B's `V_WORKER="$SCRIPT_DIR/validate-worker-result.py"` harness and its `run_v` / `assert_pass` / `assert_fail` helpers (e.g. `assert_fail "worker: MISSING block" "missing WORKER_RESULT block"`); bash 3.2-safe (no `${arr[@]}` on a possibly-empty array under `set -u`).
- **`loomwright/agents/execute-manager.md`** — keep: the write-seat block "checked BEFORE the disk gate, which would otherwise read the failed edit as an outputs gap." — the handover branch sits beside it, before the gate; the existing `elif worker_result.status == "partial":` Step 1 carve-out stays the plain-`partial` path; the error-table row `| Worker crash/timeout | Record error, retry once in same worktree, then escalate |` (handover is not a crash); every spawn stays `subagent_type: "loomwright:worker"`; `tool_calls += 1` per added Task/Bash call; pinned by: `loomwright/scripts/test-verify-provides.sh`, which slices the section between `v12 outputs_verified gate` and `Lane-collision gate` and greps it for `partial with no provides gap`, `Step 1 carve-out`, `worker_result_absent` and `provides_mismatch` — the new branch adds text inside that slice but never contains either boundary phrase and never rewords those four.
- **`loomwright/agents/supervisor.md`** and **`loomwright/skills/async-orchestration/SKILL.md`** — keep: no new `###`/`####` heading (`test-loop-inventory.sh` requires an `h:` row for each one); every existing line a `q:` anchor in `loomwright/docs/loop-inventory/supervisor.md` quotes keeps its text — add sentences, never reword an anchored one; the Spawn Contract's `Retry context: {optional, from a previous outputs_verified gate gap` line keeps its text (new lines go beside it); pinned by: `loomwright/scripts/test-verify-provides.sh`, which slices `supervisor.md` from `#### Single-Agent Path` to `#### Sequential Path` — the handover text added there contains neither heading and leaves its grepped phrases unchanged.
- **`loomwright/docs/loop-inventory/supervisor.md`** — keep: `test-loop-inventory.sh`'s SHAPE (sections Sources, Inventory, Gap list (ordered by risk), Counts, in that order; nine cells per row; ids `SV-NNN` continuing after the highest existing id, never reusing one); each new row's `q:` anchor is a substring (12+ characters) of one line of the prose it names (LIVE ANCHORS); `## Counts` (`- rows: 791` at base) and the kind counts updated to match the added rows; reuse: the row shape of SV-091 (`q: A \`not_held\` line ⇒ ONE re-spawn of the same worker`) and SV-771 (`q: **\`write_seat_tampered\` stops the whole run.**`).
- **`loomwright/agents/worker.md`** — keep: `**Status / outputs_gap invariant (v2):**` (extend it with the handover carve-out, do not replace it); `**Turn budget — 100 turns (advisory):**`; the `.worker-summary` write (Step 5.5) still happens on a handover.
- **`loomwright/docs/prompt-token-budgets.json`** + **`loomwright/docs/ARCHITECTURE_CONTRACTS.md`** — keep: every raised `.agents[...]` / `.skills[...]` entry re-baselined to live measured + ~10% with its mirror row in §"Prompt Token Budgets" in the same change (`check-token-budget.sh` fails CLOSED); measure with `bash scripts/check-token-budget.sh`.

## Closed enumerations touched

> Sibling grep at base `ecc28476480820751eca3f1bb76d36ac55c6d167` for the new WORKER_RESULT field: `grep -rnF 'no_changes' --exclude=CHANGELOG.md . | grep -v '^./.supervisor'` → hits in 30 files; for the new decision values: `grep -rnF 'provides_unverifiable' --exclude=CHANGELOG.md .` → 4 files.

- **`handover`** (sibling field: `no_changes`) — must be named in:
  - `scripts/check-contract-parity.sh` — the WORKER_RESULT MANIFEST row (`worker|worker.md|WORKER_RESULT|…,no_changes,self_review`) — extend (append `,handover`).
  - `loomwright/scripts/test-check-contract-parity.sh` — the `mk("worker",[` field list — extend.
  - `loomwright/docs/result-schemas/worker-result.md` — the WORKER_RESULT schema block and validation-rule bullets — extend.
  - `loomwright/docs/result-schemas/schema-versioning.md` — the additive-change log (`- **WORKER_RESULT additive \`no_changes\`**`) — extend with a `WORKER_RESULT additive \`handover\`` entry.
  - `loomwright/scripts/validate-worker-result.py` — the docstring rule list and rule code — extend (rule 14).
  - `loomwright/agents/worker.md` — the `## WORKER_RESULT` output-format field list — extend.
  - `loomwright/agents/worker.md` Step 5 item 5 (`**Self-review before hand-back (required unless \`status: failed\` or \`no_changes: true\``) and the output-format `self_review` line (`# REQUIRED when status is completed or partial (unless no_changes: true)`) — the `self_review` exemption list — extend with the handover case.
  - `loomwright/docs/rationale/subagents.md` — the §Step 5 row (`§Step 5: Verify: 5. **Self-review before hand-back (required unless`), the §Error Handling row and the checklist line (`- [ ] \`self_review\` carries all four parts (Step 5 item 5), unless \`status: failed\` or \`no_changes: true\``) restate that exemption list — extend, re-quoting the new worker.md text.
  - `loomwright/docs/rationale/subagents.md` (its other `no_changes` rows), `loomwright/docs/loop-inventory/supervisor.md` SV-690, `loomwright/docs/supervisor-legacy-phases.md`, `loomwright/docs/result-schemas/execute-result.md`, `loomwright/skills/async-orchestration/finalize.md` — prose about `no_changes`' merge rule — no change: they describe `no_changes` itself, not a closed field list.
  - `loomwright/scripts/meta-sync.sh`, `meta-sync.d/commands.sh`, `module-shape-facts.sh`, `automate-helpers.d/meta.sh`, `automate-lanes.d/remove.sh`, `automate-trail.d/trail-pr.sh`, `docs/ARCHITECTURE_CONTRACTS.md` (meta-sync exit codes), `skills/automate-loop/*.md` and their tests/fixtures — an unrelated `no_changes` status of meta-sync / module facts — no change.
- **`worker_handover:` / `worker_handover_over_max` / `worker_handover_note_missing`** (sibling decision value: `provides_unverifiable`) — must be named in:
  - `loomwright/agents/execute-manager.md` — the poll loop's `record_decision` strings — extend.
  - `loomwright/agents/supervisor.md` — the Single-Agent / Sequential gate's `record_decision` strings — extend.
  - `loomwright/docs/loop-inventory/supervisor.md` — the supervisor group's decision-point inventory (SV-085 / SV-091 / SV-771 cover the sibling branches row by row) — extend: one row each for the Single-Agent handover branch, the Sequential handover branch, and the `Handover:` / `Handover note:` spawn-contract lines in `skills/async-orchestration/SKILL.md`; `## Counts` updated.
  - `loomwright/scripts/verify-provides.sh` — emits `provides_unverifiable` as its own status — no change: the new values are spawner decisions, never script output.

## Pin mutations

| Pin | Mutation (one line, applied to the code the pin protects) |
|-----|-------------------------------------------------------------|
| `loomwright/scripts/test-result-validators.sh` — worker: handover with status completed rejected (rule 14) | flip `if has_handover and status != "partial":` → `if has_handover and status == "never":` in `loomwright/scripts/validate-worker-result.py` |
| `loomwright/scripts/test-result-validators.sh` — worker: partial + handover without self_review accepted | flip `and not no_changes and not has_handover` → `and not no_changes` in `loomwright/scripts/validate-worker-result.py` |
| `loomwright/scripts/test-result-validators.sh` — worker: partial + empty handover rejected (rule 14) | delete the rule-14 non-empty check (the `is_empty_scalar` test on the `handover` value) in `loomwright/scripts/validate-worker-result.py` |
| `loomwright/scripts/test-check-contract-parity.sh` — handover pairing check | flip `,self_review,handover` → `,self_review` in `scripts/check-contract-parity.sh` |

## Subtask Structure

| # | Title | Acceptance Criteria Subset | Est. Files (modify/create) | Skills | Status |
|---|-------|---------------------------|---------------------------|--------|--------|
| 1 | Handover in the worker, Execute Manager, Supervisor and spawn contracts | AC1–AC6, AC9 (budgets, loop inventory, subagents rationale rows) | 8 modify, 0 create | `skills/async-orchestration/SKILL.md`, `skills/quality-checklist/SKILL.md` | LAUNCHABLE |
| 2 | `handover` field contract: validator rule 14, schema doc, parity, tests, changelog, evidence | AC7, AC8, AC9, AC10 | 6 modify, 2 create | `skills/unit-testing/SKILL.md`, `skills/quality-checklist/SKILL.md` | BLOCKED (by #1) |

### Subtask Contracts

```yaml
# Subtask 1
provides:
  - {kind: "symbol", path: "loomwright/agents/worker.md", name: "Step 4.5: Hand over at the limit"}
  - {kind: "symbol", path: "loomwright/agents/worker.md", name: "handover:"}
  - {kind: "symbol", path: "loomwright/agents/execute-manager.md", name: "worker_handover:"}
  - {kind: "symbol", path: "loomwright/agents/execute-manager.md", name: "worker_handover_note_missing"}
  - {kind: "symbol", path: "loomwright/agents/supervisor.md", name: "worker_handover"}
  - {kind: "symbol", path: "loomwright/skills/async-orchestration/SKILL.md", name: "Handover note:"}
  - {kind: "symbol", path: "loomwright/docs/loop-inventory/supervisor.md", name: "Handover note:"}
requires: []
lanes:
  - "loomwright/agents/worker.md"
  - "loomwright/agents/execute-manager.md"
  - "loomwright/agents/supervisor.md"
  - "loomwright/skills/async-orchestration/SKILL.md"
  - "loomwright/docs/prompt-token-budgets.json"
  - "loomwright/docs/ARCHITECTURE_CONTRACTS.md"
  - "loomwright/docs/loop-inventory/supervisor.md"
  - "loomwright/docs/rationale/subagents.md"
external_requires: []

# Subtask 2
provides:
  - {kind: "symbol", path: "loomwright/scripts/validate-worker-result.py", name: "has_handover"}
  - {kind: "symbol", path: "loomwright/docs/result-schemas/worker-result.md", name: "handover: string"}
  - {kind: "symbol", path: "scripts/check-contract-parity.sh", name: "self_review,handover"}
  - {kind: "symbol", path: "loomwright/scripts/test-check-contract-parity.sh", name: "handover"}
  - {kind: "symbol", path: "loomwright/scripts/test-result-validators.sh", name: "handover"}
  - {kind: "symbol", path: "loomwright/docs/result-schemas/schema-versioning.md", name: "WORKER_RESULT additive `handover`"}
  - {kind: "file", path: "changelog.d/worker-hands-over-to-a-fresh-worker.md"}
  - {kind: "file", path: "docs/evidence/worker-handover.md"}
requires:
  - {from: "1", kind: "symbol", path: "loomwright/agents/worker.md", name: "handover:"}
lanes:
  - "loomwright/scripts/validate-worker-result.py"
  - "loomwright/docs/result-schemas/worker-result.md"
  - "loomwright/docs/result-schemas/schema-versioning.md"
  - "scripts/check-contract-parity.sh"
  - "loomwright/scripts/test-check-contract-parity.sh"
  - "loomwright/scripts/test-result-validators.sh"
  - "changelog.d/worker-hands-over-to-a-fresh-worker.md"
  - "docs/evidence/worker-handover.md"
external_requires:
  - "a live /automate item with a long subtask for the AC10 running-system check"
```

## Parallelism Analysis

### Dependency Graph
```
Subtask 2 ──→ Subtask 1
```

### File Overlap Matrix

| Group A | Group B | Overlapping Files | Serialize? |
|---------|---------|-------------------|------------|
| Subtask 1 | Subtask 2 | none | YES (requires edge: parity field presence) |

### Batch Plan
- **Batch 1:** Subtask 1
- **Batch 2:** Subtask 2 (after Subtask 1)
- **Recommended workers:** 1
- **Estimated batches:** 2

## Skill References

| Subtask | Skills |
|---------|--------|
| 1 | `skills/async-orchestration/SKILL.md`, `skills/quality-checklist/SKILL.md` |
| 2 | `skills/unit-testing/SKILL.md`, `skills/quality-checklist/SKILL.md` |

## Risk Assessment

| Risk | Impact | Mitigation |
|------|--------|------------|
| Feasibility (Phase 2.5): 16 files exceed one worker's context bound | MEDIUM | `context-bound` split into two sequential subtasks with disjoint lanes |
| Feasibility (Phase 2.5): 6 paths outside the requirement's Touches (changelog fragment, `test-result-validators.sh`, `schema-versioning.md`, evidence file, `loop-inventory/supervisor.md`, `rationale/subagents.md`) | MEDIUM | Recorded under `## Scope widening` for the coordinator's re-gate (`pending-coordinator`); each is a convention-required companion, not new scope |
| A worker cannot read its context size; a self-counted tool-call limit is approximate | MEDIUM | Limit is defined as a tool-call count (requirement Assumption 1); AC10 compares the two workers' first-call sizes from the per-item report |
| A thin progress note makes the fresh worker redo work | MEDIUM | AC1 fixes the note's four required headings; AC10 evidence shows total worker calls |
| A handover `partial` with provides still missing on disk could fall into the adjudication checkpoint | HIGH | AC2 places the handover branch BEFORE the disk gate, beside the write-seat outcomes |
| Execute Manager tool-call budget: each handover adds a spawn, a `test -f` and a `record_decision` | LOW | Bounded by `worker_handover_max` (default 2) per subtask |
| Progress/state readers (`emit-progress-event.sh`, `build-state.sh`) see a `partial` `subtask_complete` row for the handing-over worker before the final one | LOW | Settlement is per `agent_id` (`check-children-settled.sh`); the worker lists any dashboard surface it did not observe under `not_verified` |
| The Single-Agent driver path (`supervisor-next-step.sh`) is not edited | MEDIUM | AC3: the Supervisor loops the handover before answering `--result`, so the driver only ever sees the final worker |
| AC10 needs a live `/automate` run that a Supervisor worker may not be able to make | MEDIUM | AC10 fails closed: no `Verdict:` line without the real output, so the `/automate` validation gate parks the item for the owner |
| `test-loop-inventory.sh` fails on a new heading or a reworded anchored line in `supervisor.md` / `async-orchestration/SKILL.md` | MEDIUM | Touched-file invariants forbid both; AC9 runs `--affected` |

## Configuration
- **Workers:** 1
- **Mode:** sequential
- **Estimated batches:** 2
- **Base Branch:** main
- **Split reason:** context-bound

## Handoff
```
/supervisor job: .supervisor/jobs/pending/2026-12-04-worker-hands-over-to-a-fresh-worker.md
```


## Outcome
- **Status:** completed
- **Completed:** 2026-12-04T18:52:32Z
- **PR:** https://github.com/vikashruhilgit/loomwright/pull/1106
- **Branch:** feature/worker-hands-over-to-a-fresh-worker
- **Files changed:** 17
- **Heal loop ran:** true
- **Heal decision:** PASS
- **Heal iterations:** 2
- **Red team advisory:** disabled
- **Until-mergeable dispatched:** false
- **Test guard:** armed
- **Summary:** Opt-in worker handover (worker_handover_calls / worker_handover_max): worker Step 4.5 progress note + status partial + handover; Execute Manager and Supervisor Single-Agent/Sequential re-spawn a fresh worker before the disk gate without counting a failure; spawn-contract Handover lines; validator rule 14; schema, parity, tests, changelog fragment, evidence repro steps. Phase 4.5: round 1 FAIL (2 HIGH, 2 MEDIUM) fixed in 43e61f7, round 2 one MEDIUM fixed in cad1e49, round 3 PASS (LOW/drift only, dismissed). Ground truth 2/2 pass. AC10 live run pending (owner).

## Not verified
- **Execute Manager / Supervisor handover routing at runtime** — prose-only branch; needs a live /automate run with worker_handover_calls set (AC10) (subtask 1)
- **validate-worker-result.py on a handover WORKER_RESULT before rule 14 landed** — rule 14 is Subtask 2's lane (subtask 1)
- **AC10 live /automate run with worker_handover_calls set (per-item report, worker 2 first-call within 20%)** — needs this branch's plugin installed and a real /automate item; the evidence file has the reproduction steps and no Verdict line (subtask 2)
- **validate-worker-result.py on a real SubagentStop firing of a handing-over worker** — covered by synthesized payloads only; no live worker handed over in this run (subtask 2)
