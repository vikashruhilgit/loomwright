# Supervisor Job: The per-item report shows model calls and what they did

## Environment
- **Project:** ~/Documents/work/AI/ai-agent-manager-lanes/automate-2026-12-03-052437/L1
- **CLAUDE.md:** ✓ Found (fresh)
- **Git:** clean (0 files), branch: main
- **GitHub CLI:** ✓ Authenticated
- **Blockers:** 0 | **Warnings:** 0
- **Source requirement:** .supervisor/requirements/2026-12-03-104201-per-item-report-shows-model-calls-and-what-they-did.md
- **Base commit:** d80f013c9c0aa3de57308f83a0e385240fdbe0ac

## Feasibility

| # | Check | Verdict | Detail |
|---|-------|---------|--------|
| 1 | Tech Stack Compatibility | GO | bash 3.2 + jq, the same stack `read-token-ledger.sh` already uses; no new dependency |
| 2 | Dependency Availability | GO | Transcript `message.content[]` `tool_use` blocks carry `name` and `input` (requirement assumption, true on 2026-12-03); jq already required |
| 3 | Architecture Fit | GO | Extends the existing fail-SAFE `--per-item` reader; the classifier goes in a sourced jq-def module, the idiom `progress-line-match.sh` already uses |
| 4 | Scope vs Supervisor Capability | GO | 12 files (9 modify, 3 create), well under 800 changed lines — single subtask |
| 5 | Hard Blockers | CAUTION | The plan needs files outside the requirement's `## Touches` (new module, docs, vendor-coupling manifest, evidence file, changelog fragment) — this run is a `--parallel` lane, so they are recorded under `## Scope widening` with `decision: pending-coordinator` |

**Overall Verdict:** CAUTION

## Task
**Goal:** `read-token-ledger.sh --per-item` reports, per item and phase, how many model calls the main thread and each agent made, how big they were and where they started, and (with `--call-mix`) what kind of work each agent type's calls did.

**Problem Statement:**
The owner running `/automate` needs per-item call counts, context-per-call and a call-kind mix because every call-reduction story in this set is judged by a before/after figure only this report can produce.
Currently, `--per-item` reports real token usage per item, phase and agent type but no call count, average or starting context per call, or call kind; the 2026-12-02/03 hand analysis had to re-read transcripts with ad-hoc scripts. This makes call-reduction work unmeasurable inside the plugin.
Success looks like `--per-item` on run `automate-2026-11-21-045321` printing call counts and call-mix rows for both items within a few percent of the hand analysis (worker ~78 calls per agent, ~85% single-tool calls).

## Design decisions
- decision: where the call-kind classifier (tool name / Bash command → call kind) and its documented kind list live
  chosen: a new sourced module `loomwright/scripts/token-ledger-call-kinds.sh` that only sets a jq `def` string (the `progress-line-match.sh` idiom — `PROGRESS_PLAN_END_JQ='def plan_end: …'` prepended to the reader's jq program), with the fixed kind list and the heuristic caveat in its header
  rejected: append the classifier to `read-token-ledger.sh` — reversibility/lock-in partial (a heuristic table buried in a 660-line reader, at the `skills/supervisor-readiness/SKILL.md` §"Module layout" threshold, cannot be swapped or reused without editing the reader)
  rejected: a platform-provided classifier — fits the stack: no (neither the harness nor a stackpack skill classifies transcript tool calls)
  evidence: `grep -rl progress-line-match.sh loomwright/scripts` → read-token-ledger.sh and automate-lanes.d/status-read.sh both source the one jq-def module; `wc -l loomwright/scripts/read-token-ledger.sh` → 660
  revisit when: a second reader (e.g. `/insights`) needs the call mix — it sources the same module; or the classifier outgrows a jq def (then a script with its own test)
  status: confirmed

## Acceptance Criteria
- [ ] AC1 — Given a run file whose items have transcripts (the `token-ledger-fixtures/per-item/` run), when `read-token-ledger.sh --per-item <run file>` runs, then each item and phase row also shows, in new columns appended AFTER the existing eight (existing columns and their text unchanged): the number of model calls (`<total> (main <n>)`), the average context per call (`<main> / <agents>`), and the first-call (starting) context (`<main> / <agents>`: main = the context of the first main-thread call in the window; agents = the mean of each agent instance's first call in the window), with `—` for a side that has no call; `test-read-token-ledger.sh` pins exact values for fixture item `a`.
- [ ] AC2 — Given the same run, when the report runs with `--per-item <run file> --call-mix`, then after the table it prints a call-mix table with one row per item per agent type (main thread as `main`) giving instances, call count, calls per instance, mean first-call context, and the share of that agent type's input (context) spent on each call kind: `look-up`, `read`, `tests/checks`, `edit/write`, `git/gh`, `wait/poll`, `agent` (spawn/message), `no tool`, `other`; a call with several tool uses splits its context evenly across their kinds; `test-read-token-ledger.sh` pins the exact call-mix rows for fixture item `a` (main and worker), including a call with two tool uses of different kinds whose context splits evenly.
- [ ] AC3 — Given the same run, when `--call-mix` runs, then for each item it also prints the share of calls that used exactly one tool and the input (context tokens, and % of the item's input) spent on a single-tool look-up call that directly followed another single-tool look-up call in the same transcript (one agent instance or one main session, ordered by timestamp).
- [ ] AC4 — Given a message written several times in a transcript (and copied into a forked session), when calls are counted, then it counts once per `message.id` (the existing `dedup_by_msg_id` rule), and its tool uses are the union of its lines' `tool_use` blocks de-duplicated by `tool_use` id; pinned on the fixture message the PI2 case already writes three times.
- [ ] AC5 — Given an item with no readable transcript, when the report runs, then its row's call cells read `—` (no number), the stderr `no_transcripts` reason is unchanged, `--call-mix` prints no row with a number for it, and the report exits 0.
- [ ] AC6 — Given a Bash command that matches no call kind (and a tool name the classifier does not know), when it is classified, then it counts as `other`, never dropped — a fixture pin shows a non-zero `other` share.
- [ ] AC7 — Given an unreadable run file, when `--per-item` runs (with or without `--call-mix`), then it behaves as today: exit 0, no table, `run_file_unreadable` on stderr. When `token-ledger-call-kinds.sh` cannot be sourced, the table still prints, call-kind shares are not shown (no guessed number), and stderr names `call_kinds_unreadable`.
- [ ] AC8 — Given the real run `automate-2026-11-21-045321`, when `read-token-ledger.sh --per-item .supervisor/automate/automate-2026-11-21-045321.md --root <the primary checkout named by .supervisor/lane.json "primary"> --call-mix` runs, then a committed evidence file `docs/evidence/per-item-call-mix-real-run.md` contains the command, its output (call counts and call-mix rows for both items) and a comparison with the hand analysis (worker ~78 calls per agent, ~85% single-tool calls; a gap above a few percent is explained, not hidden), under the column-0 line `Verdict: PASS for 2026-12-03-104201-per-item-report-shows-model-calls-and-what-they-did Validation 3` outside any fence; the PR body links to it. No absolute home path in the file (write `~/…` or `/Users/<name>/…`).
- [ ] AC9 — Given the finished change, when `bash scripts/ci-local.sh --affected` runs, then it exits 0 (the static early set — vendor-coupling, doc-currency, citation-drift, no-pipefail-grep-q — and the mapped suites included, among them `test-read-token-ledger.sh` and `test-insights.sh`), and any suite it lists as not covered is run directly and passes (requirement Validation 1 and 2).

## Scope widening
- loomwright/scripts/token-ledger-call-kinds.sh
- loomwright/docs/OBSERVABILITY.md
- loomwright/docs/CORE_CONTRACT.md
- loomwright/docs/ARCHITECTURE_CONTRACTS.md
- loomwright/docs/vendor-coupling-manifest.json
- docs/evidence/per-item-call-mix-real-run.md
- changelog.d/per-item-call-mix.md
- accepted: AUT-OVERLAP 2026-12-03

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

Applied here: `docs/OBSERVABILITY.md` names the call figures and points at `token-ledger-call-kinds.sh`'s header for the kind list and its matching rules — it does not restate the matching rules; the stderr reason list it already restates gains `call_kinds_unreadable` in the same change.

## File Impact Map

| Group | Files to Modify (lines at base) | Files to Create | Confidence |
|-------|----------------|-----------------|------------|
| reader | `loomwright/scripts/read-token-ledger.sh` (660 — appended: `--call-mix` flag, tool extraction in `pi_extract`, call stats in `PI_JQ`'s `stats`/`row`, call-mix rendering; these extend the reader's one per-message dedup and window program, so a second module would duplicate them) | `loomwright/scripts/token-ledger-call-kinds.sh` (new home for the classifier + documented kind list) | HIGH |
| tests | `loomwright/scripts/test-read-token-ledger.sh` (754 — appended: the requirement's Validation 1 names this suite, and the new cases reuse its `pi_run`/`pi_row` helpers and `$PIF` fixture setup) | — | HIGH |
| fixtures | `loomwright/scripts/token-ledger-fixtures/per-item/projects/-fixture-proj/aaaaaaaa-0000-4000-8000-000000000001.jsonl` (13), `…/aaaaaaaa-0000-4000-8000-000000000001/subagents/agent-w1.jsonl` (1), `…/aaaaaaaa-0000-4000-8000-000000000001/subagents/agent-r1.jsonl` (1) — add `message.content[]` `tool_use` blocks to existing lines and/or new same-`message.id` lines without changing any `usage` value, so every existing token pin stays green | — | MEDIUM |
| docs | `loomwright/docs/OBSERVABILITY.md` (181), `loomwright/docs/CORE_CONTRACT.md` (355), `loomwright/docs/ARCHITECTURE_CONTRACTS.md` (1052 — one usage line in §"Ledger reader") | — | HIGH |
| validator-owned | `loomwright/docs/vendor-coupling-manifest.json` (807 — allowance + reason for the new module, which must name host tool names) | — | HIGH |
| release + evidence | — | `changelog.d/per-item-call-mix.md`, `docs/evidence/per-item-call-mix-real-run.md` | HIGH |

> **Validator-owned surfaces:** `scripts/check-vendor-coupling.sh` counts host tokens per path (the manifest's `token_classes`, e.g. `SendMessage`, `TaskOutput`, `AskUserQuestion`, `.claude/`); the classifier must name host tool names, so `loomwright/docs/vendor-coupling-manifest.json` gains an `allowances` entry for `loomwright/scripts/token-ledger-call-kinds.sh` (the count the gate measures, never hand-typed) and an `allowance_reasons` entry. The manifest scans itself: write that reason without any token literal, or raise the manifest's own allowance by the measured count. `read-token-ledger.sh`'s allowance (3) stays unless the gate measures a rise, which then needs its own reason. `scripts/check-doc-currency.sh` scans the `loomwright/docs/` edits.

**Total estimated files:** 9 modify + 3 create

## Touched-file invariants

> Grounded at base `d80f013c9c0aa3de57308f83a0e385240fdbe0ac`. Every worker re-checks the entries for the files in its lanes before hand-back.

- **`loomwright/scripts/read-token-ledger.sh`** — keep: fail SAFE, every path exits 0 (`if [ "$MODE" = "per-item" ]; then` → `per_item_report` → `exit 0`), `set -u`, the functional jq probe `printf '{}' | "$JQ" -e . >/dev/null 2>&1 || emit_zero`, every value flag through `need_value "$@"` (a lone trailing flag must die, never loop), the nullglob save/restore `shopt -q nullglob && had_nullglob=1`, no-number sentinel rows (`no transcripts`, `not picked`, `not recorded`, `no usage in window`; a 0 never stands in for "unknown"), and "no dollar figures"; `--session` / `--run-id` output unchanged byte for byte (`echo "INPUT=$TOTAL_INPUT OUTPUT=$TOTAL_OUTPUT`); reuse: the one per-message de-dup `def dedup_by_msg_id:` (calls count after it — never a second de-dup), `pi_note` for every stderr reason, the sourcing idiom with a named fallback (`. "$(dirname "$0")/progress-line-match.sh" 2>/dev/null` then `[ -n "$PROGRESS_PLAN_END_JQ" ] ||`) for the new module, and the record extractor `pi_extract` (records stay compact: store each tool use's id and classified kind, never the Bash command text); mirror: `build-insights.sh` embeds this table verbatim (`bash "$SCRIPT_DIR/read-token-ledger.sh" --per-item "$pic_f" --root "$GITROOT"`) and counts `per-item: no_transcripts` / `per-item: no_usage_in_window` on stderr — append columns at the END of each row and keep those reason strings; pinned by: `test-read-token-ledger.sh` (`| **.supervisor/requirements/d.md** | not picked | not recorded |` exact-row pin and the `-x` pin `| ↳ ↳ after iter 1 (no iter line) |` both gain the new cells), `loomwright/scripts/test-insights.sh` (substring pin `| 29510 (main 28210) | 289 (main 276) | 8 | 7000 | code-reviewer 800/8; worker 500/5 |` must stay green unchanged), `loomwright/docs/vendor-coupling-manifest.json` (`"loomwright/scripts/read-token-ledger.sh"` allowance).
- **`loomwright/scripts/test-read-token-ledger.sh`** — keep: the no-pipefail-`grep -q` rule `loomwright/scripts/test-no-pipefail-grep-q.sh` enforces (`test-read-token-ledger.sh's PI19 helper went red`) — feed `grep -q` from a here-string or `< <(…)`, never a pipe under pipefail; hermetic fixtures only (`--projects-dir "$PIP"`, never the real projects dir); reuse: `pi_run`, `pi_row`, `ok`/`no`, `$PIF`; existing PI1–PI20 pins stay green except the two whole-row pins above, which gain the new cells.
- **`loomwright/scripts/token-ledger-fixtures/per-item/projects/-fixture-proj/aaaaaaaa-0000-4000-8000-000000000001.jsonl`** and its `subagents/agent-w1.jsonl` / `agent-r1.jsonl` — keep: every `usage` object's numbers (`"usage":{"input_tokens":0,"cache_creation_input_tokens":500` in agent-w1) so the PI and `test-insights.sh` token pins hold; `message.id` values unchanged.
- **`loomwright/docs/vendor-coupling-manifest.json`** — keep: every allowance is the count the gate measures (`bash scripts/check-vendor-coupling.sh --print-allowances`), never hand-typed; a new or raised allowance has an added `allowance_reasons` entry (the gate's raise_check reads the manifest's `allowance_reasons` map); the reason text holds no token literal, because the manifest scans itself (otherwise raise its own allowance by the measured count); `"loomwright/scripts/read-token-ledger.sh": 3` unchanged unless measured; pinned by: `scripts/check-vendor-coupling.sh` (fails CLOSED, exit 1).
- **`loomwright/docs/OBSERVABILITY.md`** — keep: §"Per-item `/automate` cost (`read-token-ledger.sh --per-item`)" stays a summary that names the header as authoritative (`The script's header comment is the authoritative spec`); extend its Fail-SAFE reason list (`The other reasons are \`run_file_unreadable\``).
- **`loomwright/docs/CORE_CONTRACT.md`** / **`loomwright/docs/ARCHITECTURE_CONTRACTS.md`** — keep: the reader row / usage block shape (`` `--per-item <run file> [--projects-dir <dir>] [--root <checkout>]…` ``, `read-token-ledger.sh --per-item <run file | run id> [--projects-dir <dir>] [--root <checkout>]...`); add `[--call-mix]` to each, nothing else.

## Closed enumerations touched

> Sibling grep at base `d80f013c9c0aa3de57308f83a0e385240fdbe0ac`: `grep -rnF 'tmpdir_unavailable' --exclude=CHANGELOG.md .` (excluding `.supervisor/`) → 3 hits in 2 files.

- **`call_kinds_unreadable`** (sibling: `tmpdir_unavailable`) — must be named in:
  - `loomwright/scripts/read-token-ledger.sh` — the header's per-item stderr reason list (`` `not_picked`, `picked_in_lane`, `tmpdir_unavailable`, `work_after_park` ``) — extend.
  - `loomwright/scripts/read-token-ledger.sh` — the emitter `pi_note "tmpdir_unavailable — no report"` — no change: an emit site, not a list; the new reason gets its own `pi_note` call.
  - `loomwright/docs/OBSERVABILITY.md` — the Fail-SAFE reason list (`` `picked_in_lane` and `tmpdir_unavailable` ``) — extend.
- **Call kinds** (`look-up`, `read`, `tests/checks`, `edit/write`, `git/gh`, `wait/poll`, `agent`, `no tool`, `other`) — a NEW closed list with no sibling; its one home is `token-ledger-call-kinds.sh`'s header (`docs/OBSERVABILITY.md` points to it, never restates the matching rules).

## Pin mutations

| Pin | Mutation (one line, applied to the code the pin protects) |
|-----|-------------------------------------------------------------|
| `test-read-token-ledger.sh` — call count for item `a` (AC1, AC4 — the thrice-written PI2 message counts once) | flip `def dedup_by_msg_id: group_by(.id)` → `def dedup_by_msg_id: group_by(.ts)` in `loomwright/scripts/read-token-ledger.sh` |
| `test-read-token-ledger.sh` — call-mix rows for item `a`, even split of a two-tool call (AC2) | in `loomwright/scripts/read-token-ledger.sh`, give a multi-tool call's whole context to its first tool use's kind instead of splitting it evenly — reviewer-applied |
| `test-read-token-ledger.sh` — `call_kinds_unreadable` reason + table still prints (AC7) | delete `. "$(dirname "$0")/token-ledger-call-kinds.sh" 2>/dev/null` in `loomwright/scripts/read-token-ledger.sh` |
| `test-read-token-ledger.sh` — non-zero `other` share (AC6) | in `loomwright/scripts/token-ledger-call-kinds.sh`, change the classifier's final fallback arm from `other` to `empty` (the call's kind is dropped) — reviewer-applied |
| `test-read-token-ledger.sh` — single-tool share and consecutive-look-up input (AC3) | in `loomwright/scripts/read-token-ledger.sh`, change the single-tool test from "exactly one tool use" to "at least one tool use" — reviewer-applied |
| `test-read-token-ledger.sh` — first-call context main/agents (AC1) | in `loomwright/scripts/read-token-ledger.sh`, take the LAST call per instance instead of the first — reviewer-applied |
| `test-read-token-ledger.sh` — no-transcript item's call cells read `—` (AC5) | in `loomwright/scripts/read-token-ledger.sh`, print `0` instead of `—` in the no-transcripts row's call cells — reviewer-applied |

## Subtask Structure

| # | Title | Acceptance Criteria Subset | Est. Files (modify/create) | Skills | Status |
|---|-------|---------------------------|---------------------------|--------|--------|
| 1 | Per-item call counts, context per call and call-kind mix | all | 9 modify, 3 create | `skills/unit-testing/SKILL.md`, `skills/monitoring-observability/SKILL.md` | LAUNCHABLE |

### Subtask Contracts

```yaml
# Subtask 1
provides:
  - {kind: "file", path: "loomwright/scripts/token-ledger-call-kinds.sh"}
  - {kind: "symbol", path: "loomwright/scripts/token-ledger-call-kinds.sh", name: "CALL_KIND_JQ"}
  - {kind: "symbol", path: "loomwright/scripts/read-token-ledger.sh", name: "--call-mix"}
  - {kind: "symbol", path: "loomwright/scripts/read-token-ledger.sh", name: "call_kinds_unreadable"}
  - {kind: "symbol", path: "loomwright/docs/OBSERVABILITY.md", name: "call_kinds_unreadable"}
  - {kind: "symbol", path: "loomwright/docs/vendor-coupling-manifest.json", name: "loomwright/scripts/token-ledger-call-kinds.sh"}
  - {kind: "file", path: "docs/evidence/per-item-call-mix-real-run.md"}
  - {kind: "file", path: "changelog.d/per-item-call-mix.md"}
requires: []
lanes:
  - "loomwright/scripts/read-token-ledger.sh"
  - "loomwright/scripts/token-ledger-call-kinds.sh"
  - "loomwright/scripts/test-read-token-ledger.sh"
  - "loomwright/scripts/token-ledger-fixtures/per-item/**"
  - "loomwright/docs/OBSERVABILITY.md"
  - "loomwright/docs/CORE_CONTRACT.md"
  - "loomwright/docs/ARCHITECTURE_CONTRACTS.md"
  - "loomwright/docs/vendor-coupling-manifest.json"
  - "docs/evidence/per-item-call-mix-real-run.md"
  - "changelog.d/per-item-call-mix.md"
external_requires:
  - "jq (already required by read-token-ledger.sh)"
  - "Claude Code transcripts under the real projects directory for AC8 only (hermetic fixtures everywhere else)"
```

**Implementation notes (worker checklist, not new scope):**
- `token-ledger-call-kinds.sh` is MEANT TO BE SOURCED and only sets `CALL_KIND_JQ`, a jq `def call_kind:` taking one `tool_use` block (`{name, input}`) and returning one kind label. Its header documents the fixed kind list, what maps to each (tool names; for Bash, the first command word after env assignments / `cd … &&`, checked in a stated precedence such as tests/checks → wait/poll → git/gh → read → look-up → `other`), and says plainly that the classifier is a heuristic (e.g. a `grep` of a driver script reads as a look-up). A message with no `tool_use` block is `no tool`.
- Tool uses come from `.message.content[] | select(.type == "tool_use")`; Claude Code writes one assistant message as several lines (one per content block), so the de-dup unions tool uses across a message's lines by `tool_use` id while usage keeps the existing `dedup_by_msg_id` choice.
- An "instance" is one transcript: a main session (`<cc id>.jsonl`) or one agent (`agent-<id>.jsonl`); keep the instance key on each record so first-call context and "directly followed" are per instance.
- `--call-mix` is valid only with `--per-item`; with `--session` / `--run-id` it is a usage error (exit 1, `die_usage`), so their output never changes.
- Changelog fragment only (`<!-- bump: minor -->`); never run `scripts/bump-version.sh` in this lane (a `--parallel` wave bumps once in `wave-build`).

## Parallelism Analysis

single-agent (no fan-out)

### Batch Plan
- **Recommended workers:** 1

## Skill References

| Subtask | Skills |
|---------|--------|
| 1 | `skills/unit-testing/SKILL.md`, `skills/monitoring-observability/SKILL.md` |

## Risk Assessment

| Risk | Impact | Mitigation |
|------|--------|------------|
| Needs files outside the requirement's Touches (new module, three docs, vendor manifest, evidence, changelog fragment) — Feasibility (Phase 2.5) | MEDIUM | Recorded under `## Scope widening` as `pending-coordinator`; the coordinator's scope re-gate asks the owner once |
| Classification by command text mislabels some calls (a `grep` of a driver script reads as a look-up) | MEDIUM | Header documents the heuristic and precedence; `other` stays visible as its own column; AC6 pins it |
| New columns change `/insights`' embedded per-item table (it prints the CLI table verbatim) | LOW | Columns appended after the existing eight; `test-insights.sh` substring pins stay green; run `bash loomwright/scripts/test-insights.sh` |
| Vendor-coupling gate fails CLOSED on the classifier's host tool names | MEDIUM | Measured allowance + token-free reason in the same change; run `bash scripts/check-vendor-coupling.sh` |
| Claude Code transcript format changes (content-block shape) | LOW | Reader already depends on the format and fails safe; a missing `content` reads `no tool`, never an error |
| AC8 numbers drift from the hand analysis (different call/instance definitions) | MEDIUM | Evidence file states the definitions used and explains any gap above a few percent rather than tuning the classifier to the target |
| Fixture edits break existing token pins | MEDIUM | Change no `usage` value or `message.id`; run the whole `test-read-token-ledger.sh` and `test-insights.sh` |

## Configuration
- **Workers:** 1
- **Mode:** single-agent
- **Estimated batches:** 1
- **Base Branch:** main

## Handoff
```
/supervisor job: .supervisor/jobs/pending/2026-12-03-per-item-report-model-calls.md
```


## Outcome
- **Status:** completed
- **Completed:** 2026-12-03T07:09:00Z
- **PR:** https://github.com/vikashruhilgit/loomwright/pull/1076
- **Branch:** feature/per-item-report-model-calls
- **Files changed:** 13
- **Heal loop ran:** true
- **Heal decision:** PASS
- **Heal iterations:** 2
- **Red team advisory:** disabled
- **Until-mergeable dispatched:** false
- **Test guard:** armed
- **Summary:** read-token-ledger.sh --per-item gains model-call columns (count, average and first-call context) and --call-mix per-agent-type call-kind shares from the new token-ledger-call-kinds.sh classifier, plus single-tool share and look-up-after-look-up input; real-run evidence in docs/evidence/per-item-call-mix-real-run.md. Phase 4.5: 3 reviews, 2 fix rounds (heredoc/quoted redirect writes, quote-blind wait/poll, untested no-number call-mix branches), final review PASS with LOW findings only. Ground truth 2/2 pass.

## Not verified
- **/insights dashboard rendering of the wider per-item table** — checked only through test-insights.sh fixtures; no real dashboard build was run (subtask 1)
- **AC8 worker calls per agent within a few percent for this one run** — run automate-2026-11-21-045321 gives 70 and 154 (one long worker) against ~78; only the pooled nine-item sample (73.5) is within 6%; the gap is explained in the evidence file (subtask 1)
