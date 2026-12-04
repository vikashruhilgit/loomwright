# Supervisor Job: Workers start from a context pack and check once

## Environment
- **Project:** ~/Documents/work/AI/ai-agent-manager-lanes/automate-2026-12-03-052437/L6
- **CLAUDE.md:** ✓ Found (fresh)
- **Git:** clean (0 files), branch: main
- **GitHub CLI:** ✓ Authenticated
- **Blockers:** 0 | **Warnings:** 1 (source requirement is gitignored under `.supervisor/`, so its provenance is not in git)
- **Source requirement:** .supervisor/requirements/2026-12-03-104206-workers-start-from-a-context-pack-and-check-once.md
- **Base commit:** 9da358dab461dfb0628052654fc2cf4740a41972

## Feasibility

**Overall Verdict:** CAUTION

| # | Check | Verdict | Detail |
|---|-------|---------|--------|
| 1 | Tech Stack Compatibility | GO | bash 3.2 script + markdown prompts; no new dependency |
| 2 | Dependency Availability | GO | builder, its test, the call-mix reader (`read-token-ledger.sh --per-item --call-mix`) all exist on main |
| 3 | Architecture Fit | GO | the digest is the documented per-job worker hand-off (`docs/result-schemas/context-digest.md`); a per-subtask section extends it |
| 4 | Scope vs Supervisor Capability | GO | one worker; ~11 files, one concern (worker start-up context) |
| 5 | Hard Blockers | CAUTION | Part C needs one real `/automate` item run on the changed plugin; a Supervisor run on this brief runs the installed (old) plugin, so the post-change measurement cannot be taken inside the PR's own run. Also needs files outside Touches (asked/recorded at Phase 6 `LP-SCOPE`). |

### CAUTION Findings (carried to Risk Assessment)
- Part C post-change measurement needs a real item on the changed plugin — Impact: HIGH, Mitigation: evidence file records baseline + exact command; the owner runs one item on the branch before merge and fills the row.
- Needs files outside the requirement's Touches (`launch-pad/decompose.md` holds Phase 4 since the prompt split; the digest fixture; changelog fragment; evidence file) — Impact: MEDIUM, Mitigation: recorded in `## Scope widening`.

## Task

**Problem:** workers are ~46% of the Supervisor phase's input; on the 2026-12-03 baseline (requirement §"Evidence") each makes ~78 calls, spending 18% of its input on look-ups (issued one per call), 22% on test/check runs after small edits and 9% on wait/poll loops, even though the context digest already exists. This brief hands each worker its files, ranges and check command up front and tells it how to batch and wait.

Give every worker a per-subtask **context pack** in the context digest (files, line ranges, short snippets, and the subtask's one check command), and give the worker prompt explicit efficiency rules (start from the pack, batch independent look-ups, no re-read of unchanged files, one check per batch of edits, one background wait for long checks). Launch Pad authors the pack in the brief at Phase 4; `build-context-digest.sh` renders it (reading snippets from disk); the worker reads its own subtask's section first.

Design (fixed by this brief — the worker does not re-decide it):

1. **Brief format — single home `skills/supervisor-readiness/SKILL.md` §"Context Pack"** (new template section, placed after `## Subtask Structure`'s contracts and before `## Parallelism Analysis`):
   ```markdown
   ## Context Pack

   ### Pack 1
   - check: <one command that checks this subtask's work>
   - <repo-relative path>:<start>-<end> — <why this range matters>
   - <repo-relative path>:<line> — <why>
   ```
   or, when the files cannot be named, `- files: unnamed — <reason>` in place of the path lines. Line ranges are hints. Anchor is `### Pack N` with N the Subtask Structure `#` id — deliberately NOT `### Subtask N`, which is a contract anchor that `scripts/verify-provides.sh`, `sdk-spike/src/runner.ts` and the builder's contracts ladder recognise; a pack anchor must never be read as a contract block.
2. **Launch Pad Phase 4** (`skills/supervisor-readiness/launch-pad/decompose.md`, a new numbered action after action 5): author one `### Pack N` entry per subtask from the Phase 3 File Impact Map and reads already done (no new reads just for the pack), citing §"Context Pack" for the format — never restating it. `agents/launch-pad.md` is NOT edited: since the prompt split its Phase 4 is a pointer to `decompose.md`.
3. **Builder** (`build-context-digest.sh`): a sixth section `## Subtask context packs`, emitted FIRST in the file and granted budget FIRST (priority: packs, contracts, interfaces, sibling summary, conventions, File Impact Map last). Per subtask id found in the Subtask Structure table: a `### Pack N` block (read from the brief's `### Pack N` entries) with `- **Check:** \`<cmd>\`` (or `_no check command named — use the project's affected check_`), one line per path entry rendering path, range and why, followed by a snippet of at most 3 lines from that range, read from the checkout the builder runs in (it already `cd`s to the git root). A path that is absolute, contains `..`, does not exist, or whose range is outside the file renders `— not readable at build time; look it up` and no snippet. A subtask with `files: unnamed`, or with no pack entry at all, renders `_files could not be named — look things up (brief's Subtask N section, File Impact Map)_`. A brief with no `## Context Pack` section renders `_(none found)_` (legacy briefs unchanged otherwise). Snippet text is clipped with the builder's existing word-boundary `clip` idiom (cut on an ASCII space, never inside a multi-byte character). The builder never executes the `check:` command.
4. **Worker prompt** (`agents/worker.md`): Step 1 says start from your own `### Pack N` section (N = your subtask id) of the digest's `## Subtask context packs`; a new short "Working efficiently" rule block (Critical Rules or Steps 2–4) says, reusing the exact literals `test-lookup-batching-pins.sh` already pins in the three reviewer prompts: issue `independent reads and searches together in one message`; `do not re-read a file unchanged since your last read of it in this task`; run your subtask's check command after a batch of edits, not after each edit; re-running a check after fixing the cause of its failure is allowed. Step 5's waiting sub-bullet is rewritten: start a check longer than one tool call in the background and wait for it once — the background completion notice when the host delivers one to you, else ONE blocking call of the project's wait command (this repo: `bash scripts/ci-local.sh --wait`, re-called only on its still-running exit) — never a `sleep` loop or repeated output reads. The existing `pgrep -f` self-match warning and the `ci-local.sh --affected` / no-full-pool rule stay (pinned — see invariants).
5. **Part C** is evidenced in a file, not the PR body: `docs/evidence/worker-context-pack.md`.

## Acceptance Criteria

**Part A — context pack**
- [ ] AC1: Given a brief with subtasks and a `## Context Pack` section, when `build-context-digest.sh` builds the digest, then `## Subtask context packs` carries one `### Pack N` block per subtask naming its files, line ranges and a ≤3-line snippet per range, and the subtask's single check command.
- [ ] AC1b: Given the committed fixture `loomwright/sdk-spike/test/fixtures/brief-digest-sections.md` with a `## Context Pack` section added, when `verify-provides.sh <fixture> N --parse-only` runs for each subtask id and `sdk-spike/test/digest-lanes.test.sh` runs, then both give the same result as on the fixture without the pack (same `provides_count`, still a 2-subtask brief) — a new case in `test-context-digest.sh` asserts the `verify-provides.sh` equivalence.
- [ ] AC2: Given a subtask whose files cannot be named (`files: unnamed`, or no pack entry, or an unreadable path/range), when the digest is built, then that subtask's block says the files could not be named / are not readable and that the worker looks things up.
- [ ] AC3: Given the brief template, when `skills/supervisor-readiness/SKILL.md` and `launch-pad/decompose.md` are read, then §"Context Pack" defines the format once and Phase 4 tells Launch Pad to author one entry per subtask, citing that section.

**Part B — worker behaviour**
- [ ] AC4: Given `agents/worker.md`, when it is read, then it says: start from your digest section; issue independent reads and searches together in one message; do not re-read a file unchanged since your last read; run your subtask's check command after a batch of edits, not after each edit.
- [ ] AC5: Given a check that runs longer than one tool call, when the worker prompt's Step 5 is read, then it says start the check in the background and wait once for completion (completion notice, else one blocking call of the project's wait command), never a sleep loop or repeated output reads.
- [ ] AC6 (edge): Given a check command that fails, when the worker fixes the cause, then the worker prompt allows re-running the check (it is not a repeat of unchanged work).

**Part C — measured**
- [ ] AC7a (worker deliverable, judged against the diff): `docs/evidence/worker-context-pack.md` exists with the 2026-12-03 baseline (~78 calls per worker, look-up 18%, wait/poll 9%), the exact command `bash loomwright/scripts/read-token-ledger.sh --per-item <run file> --call-mix`, and a post-change worker row marked `pending — run one item on this branch's plugin`.
- [ ] AC7b (owner, before merge — not judged against the worker's diff): Given one `/automate` item run on the changed plugin, when `bash loomwright/scripts/read-token-ledger.sh --per-item <run file> --call-mix` runs, then `docs/evidence/worker-context-pack.md` records the 2026-12-03 baseline (~78 calls per worker, look-up 18%, wait/poll 9%), the exact command, and the post-change worker row (calls per instance, look-up share, wait/poll share), and that row shows calls per worker < 78, look-up share < 18% and wait/poll share < 9% — the owner judges it before merge; the worker writes the file with the baseline, command and an empty post-change row marked `pending — run one item on this branch's plugin`, and the owner fills that row before merge (Validation 4).

**Validation (from the requirement, must pass before merge)**
- [ ] `bash loomwright/scripts/test-context-digest.sh` passes, with new cases for per-subtask files, line ranges, snippets and check command, and the cannot-name fallback.
- [ ] `bash scripts/check-token-budget.sh` passes, with the `worker` budget (and `supervisor-readiness` skill row if breached) and their `ARCHITECTURE_CONTRACTS.md` §"Prompt Token Budgets" mirror rows updated in the same change.
- [ ] `bash scripts/ci-local.sh --affected` passes (it covers `test-no-self-matching-wait.sh`, `test-phase45-rounds-seam.sh`, `sdk-spike/test/digest-lanes.test.sh` via their mappings — run any it lists as not covered directly).
- [ ] `bash scripts/check-version-bump.sh` passes (lane PR: `changelog.d/` fragment only, no bump).

## Scope widening
- loomwright/skills/supervisor-readiness/launch-pad/decompose.md
- loomwright/sdk-spike/test/fixtures/brief-digest-sections.md
- changelog.d/worker-context-pack.md
- docs/evidence/worker-context-pack.md
- loomwright/scripts/test-lookup-batching-pins.sh
- accepted: LP-SCOPE 2026-12-04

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

Applying them here: the digest section list is owned by the builder's `_FRAME_HEADINGS` and restated in `docs/result-schemas/context-digest.md` §"Sections (in order)" — update both in this change; the pack format is owned by `skills/supervisor-readiness/SKILL.md` §"Context Pack" and `decompose.md` points at it; the schema doc's "five sections" prose is reworded to not restate a count where a pointer to the builder works.

## File Impact Map

| Group | Files to Modify (lines at base) | Files to Create | Confidence |
|-------|----------------|-----------------|------------|
| digest | `loomwright/scripts/build-context-digest.sh` (726 — the digest's single builder; the pack section must share its one byte pool, `grant`/`top_up` allocator and `extract_section`, so it is appended here rather than split) | — | HIGH |
| digest | `loomwright/scripts/test-context-digest.sh` (844 — the requirement's Validation 1 names this suite; the new cases reuse its `ok`/`no` helpers, mktemp sandbox and frame-heading sync check) | — | HIGH |
| digest | `loomwright/docs/result-schemas/context-digest.md` (70) | — | HIGH |
| digest | `loomwright/sdk-spike/test/fixtures/brief-digest-sections.md` (68) — add a `## Context Pack` section so the committed-fixture "every section populated" check stays green | — | HIGH |
| worker | `loomwright/agents/worker.md` (250), `loomwright/scripts/test-lookup-batching-pins.sh` (153) — add worker.md as a fourth PART 1 surface | — | HIGH |
| launch-pad | `loomwright/skills/supervisor-readiness/SKILL.md` (567 — the brief template's single home; §"Context Pack" belongs beside the other template sections) | — | HIGH |
| launch-pad | `loomwright/skills/supervisor-readiness/launch-pad/decompose.md` (116) | — | HIGH |
| budgets | `loomwright/docs/prompt-token-budgets.json` (82), `loomwright/docs/ARCHITECTURE_CONTRACTS.md` (1054 — the §"Prompt Token Budgets" mirror table lives only here) | — | HIGH |
| release/evidence | — | `changelog.d/worker-context-pack.md`, `docs/evidence/worker-context-pack.md` | HIGH |

Not modified (deliberately): `loomwright/agents/launch-pad.md` (Phase 4 is a pointer to `decompose.md` since the prompt split), `agents/plan-reviewer.md` (no new review criterion), `skills/async-orchestration/SKILL.md` spawn text (the pointer already says "Read only the sections you need").

> **Validator-owned surfaces:** `scripts/check-token-budget.sh` (agents/skills weights → `prompt-token-budgets.json` + mirror rows), `scripts/check-doc-currency.sh` (doc surface), `loomwright/scripts/test-citation-drift.sh` (any new `file:N` citation must be pinned or descriptive), `scripts/check-prompt-history-refs.sh` (no history/story text in `worker.md`, `SKILL.md`, `decompose.md` — put the 2026-12-03 numbers in the evidence file and changelog only).

### File Overlap Detection
Single subtask — no overlap.

### Relevant Skills
| Group | Skills |
|-------|--------|
| all | `skills/quality-checklist/SKILL.md`, `skills/supervisor-readiness/SKILL.md` |

## Touched-file invariants

Stamped at base commit 9da358dab461dfb0628052654fc2cf4740a41972.

- `loomwright/scripts/build-context-digest.sh`
  - fail-safe, always exit 0: `set -uo pipefail   # \`set -e\` intentionally omitted — fail-safe, always exit 0.` — the new pack code must not `exit` non-zero or abort under `set -u` (bash 3.2: guard empty-array expansions; no `mapfile`, no associative arrays).
  - byte budgets: `blen() { printf '%s' "$1" | wc -c | tr -d '[:space:]'; }` — every new length that feeds the pool uses `blen`, never `${#var}`.
  - frame sync: `_FRAME_HEADINGS='## File Impact Map` must list exactly the headings the emit block prints, in emit order — add `## Subtask context packs`; `test-context-digest.sh` asserts the sync.
  - section-count constants: `OVERHEAD=$(( _frame + $(blen "$TITLE") + $(blen "$CROSS_LANE_EXPLAINER") + 5 * $(blen "$TRUNC_NOTE") ))`, `_CONTENT_FLOOR=$(( 5 * _FLOOR_MIN_USEFUL ))` and the `20` in `5 headings x (2 newlines after + 1 section-trailing newline + 1 clip newline) = 20 bytes` all scale with the section count — six sections now.
  - allocator: `Both are deliberately NOT command-substitution helpers` — call `grant`/`top_up` directly, never inside `$( )`.
  - fence-aware extraction: reuse `extract_section` for `## Context Pack` (it skips headings inside fences and honours the word-boundary guard); split per-subtask blocks on `### Pack N` lines yourself.
  - snippet reads stay inside the checkout: the builder `cd`s to `GITROOT="$(git rev-parse --show-toplevel 2>/dev/null || pwd)"`; refuse absolute paths and `..` segments.
- `loomwright/scripts/test-context-digest.sh`
  - `. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/hermetic-test-env.sh"` stays first; new cases use `ok`/`no` and the `ROOT` mktemp sandbox; snippet fixtures are files created inside the sandbox and the builder is run with that sandbox as cwd/git root, never the real repo.
  - corpus gate: `whole-file backstop never fires (per-section budgeting holds)` and `every digest is valid UTF-8` must stay green on the frozen fixture corpus (no corpus brief has `## Context Pack`, so the new section is `_(none found)_` there).
  - committed fixture: `every digest section is populated (no _(none found)_ on a real-layout brief)` — keep it green by giving the fixture brief a `## Context Pack` section.
- Contract-anchor consumers that must NOT change (non-goal: the `outputs_verified` gate): `loomwright/scripts/verify-provides.sh` (anchors `# Subtask N`, `### Subtask N`, `subtask_N:`), `loomwright/sdk-spike/src/runner.ts` (`parseBrief`), and the builder's contracts ladder (`per-subtask INLINE contracts with no umbrella heading` — the awk matching `^###[[:space:]]+([Ss]ubtask|ST|St)[[:space:]]*[0-9]`). The pack uses `### Pack N` so none of them sees it; none of these three is edited.
- `loomwright/scripts/test-context-digest.sh` (sizing cases)
  - Group A `CAP=1200` (oversized brief, "the smallest cap that still forces heavy clipping") — with six sections the floor is 6 × 80 plus one more heading/marker; if the builder now refuses at 1200, re-derive CAP from the new floor and keep the comment true.
  - Group F `EMPTY_N -le 3` and its message `of 5 sections` — update the count and message for six sections.
- `loomwright/scripts/test-lookup-batching-pins.sh`
  - needles `TOGETHER='independent reads and searches together in one message'` and `NOREREAD='do not re-read a file unchanged since your last read of it in this task'` are reused, not reworded; worker.md joins PART 1 with its own mutation control: add a `PIN_WORKER` override beside `PIN_PLAN_REVIEWER` and pass it in PART 3's re-invocation; reword the header ("one line in each of the three look-up-heavy prompts", "the five surfaces that carry them") and the PART 1 echo ("three look-up-heavy prompts") so they no longer restate a surface count.
- `loomwright/agents/worker.md` (prompt, pinned by tests)
  - `test-no-self-matching-wait.sh`: the line containing `Run relevant tests` must have `the waiter matches itself and never exits` on it or within the next 3 lines.
  - `test-phase45-rounds-seam.sh` reads Step 5 from `### Step 5: Verify` to `3. If no tests` and requires `ci-local.sh --affected` and ``never the full `ci-local.sh` pool from a background worker`` in that span.
  - `test-design-decisions.sh` requires `### Step 5.7: Optional — record deviations from plan` with its `plan:` prefix unchanged.
  - `validate-worker-result.py` / WORKER_RESULT shape: no change to the result block (non-goal).

## Closed enumerations touched

New value: the digest heading `## Subtask context packs`. Sibling search:
`grep -rn "Cross-lane producer/consumer contracts" loomwright scripts` →
- `loomwright/scripts/build-context-digest.sh` — `_FRAME_HEADINGS` (closed list) and the emit `printf` (closed list): both gain the new heading.
- `loomwright/docs/result-schemas/context-digest.md` — §"Sections (in order)" numbered list (closed list) gains item for the new section; the sizing-contract prose naming the priority order ("contracts, interfaces, sibling summary, conventions, then File Impact Map last") and the per-section floor prose ("each of the five sections") are updated.
- `loomwright/scripts/test-context-digest.sh` — no hit for this literal; it matches sibling headings (`Sibling-subtask summary`) and derives the frame-heading sync from `_FRAME_HEADINGS`, so no list there needs the new value (its Group F section count does — see Touched-file invariants).

## Pin mutations

Each new test case must turn red under its one-line mutation of `build-context-digest.sh`:
- pack rendered per subtask → delete the `printf '## Subtask context packs\n\n'` emit line (frame-sync and pack cases go red).
- check command rendered → delete the line that prints `- **Check:**`.
- line range rendered → render the path without its `:<start>-<end>` range.
- snippet rendered and bounded → change the 3-line snippet limit to 0 (no snippet) — and, separately, to unlimited (the ≤3-line assertion goes red).
- cannot-name fallback (`files: unnamed`) → delete the branch that prints `files could not be named`.
- no-entry fallback (subtask in Subtask Structure with no pack entry) → iterate pack entries instead of Subtask Structure ids.
- unsafe path refused → drop the `..`/absolute-path check (a fixture path `../outside.txt` whose content is a marker string must not appear in the digest).

Machine-applicable rows (`scripts/run-pin-mutations.sh` form):

| Pin | Mutation |
|-----|----------|
| `loomwright/scripts/test-context-digest.sh` pack cases (AC1) | flip `### Pack` → `### Subtask` in `loomwright/scripts/build-context-digest.sh` (the splitter no longer finds the fixture's pack entries) |
| `loomwright/scripts/test-lookup-batching-pins.sh` PART 1 worker surface | delete `independent reads and searches together in one message` in `loomwright/agents/worker.md` |
| `loomwright/scripts/test-lookup-batching-pins.sh` PART 1 worker surface | delete `do not re-read a file unchanged since your last read of it in this task` in `loomwright/agents/worker.md` |

AC1b (the `verify-provides.sh --parse-only` equivalence on the fixture with its pack) is a regression guard, NOT a mutation-killed pin: `verify-provides.sh` takes the first same-id anchor carrying `provides:`, so renaming a pack heading would not turn it red.
- cap still honoured → remove the pack section's `grant` call (digest overshoots a tight `--max-chars` / backstop fires).

## Subtask Structure

| # | Title | Acceptance Criteria Subset | Est. Files (modify/create) | Skills | Status |
|---|-------|---------------------------|---------------------------|--------|--------|
| 1 | Context pack in the digest + worker efficiency rules | AC1–AC7 + Validation | 10 modify, 2 create | `skills/quality-checklist/SKILL.md`, `skills/supervisor-readiness/SKILL.md` | LAUNCHABLE |

### Subtask contracts

```yaml
# Subtask 1 — Context pack in the digest + worker efficiency rules (LAUNCHABLE)
provides:
  - {kind: "symbol", path: "loomwright/scripts/build-context-digest.sh", name: "## Subtask context packs"}
  - {kind: "symbol", path: "loomwright/docs/result-schemas/context-digest.md", name: "Subtask context packs"}
  - {kind: "symbol", path: "loomwright/skills/supervisor-readiness/SKILL.md", name: "## Context Pack"}
  - {kind: "symbol", path: "loomwright/skills/supervisor-readiness/launch-pad/decompose.md", name: "Context Pack"}
  - {kind: "symbol", path: "loomwright/agents/worker.md", name: "in one message"}
  - {kind: "symbol", path: "loomwright/scripts/test-context-digest.sh", name: "files could not be named"}
  - {kind: "file", path: "changelog.d/worker-context-pack.md"}
  - {kind: "file", path: "docs/evidence/worker-context-pack.md"}
requires: []
lanes:
  - "loomwright/scripts/build-context-digest.sh"
  - "loomwright/scripts/test-context-digest.sh"
  - "loomwright/docs/result-schemas/context-digest.md"
  - "loomwright/sdk-spike/test/fixtures/brief-digest-sections.md"
  - "loomwright/agents/worker.md"
  - "loomwright/scripts/test-lookup-batching-pins.sh"
  - "loomwright/skills/supervisor-readiness/SKILL.md"
  - "loomwright/skills/supervisor-readiness/launch-pad/decompose.md"
  - "loomwright/docs/prompt-token-budgets.json"
  - "loomwright/docs/ARCHITECTURE_CONTRACTS.md"
  - "changelog.d/worker-context-pack.md"
  - "docs/evidence/worker-context-pack.md"
external_requires:
  - "jq (already required by read-token-ledger.sh, for the owner's Part C measurement)"
```

## Parallelism Analysis

### Dependency Graph
```
Subtask 1 (independent)
```

### File Overlap Matrix
Single subtask — none.

### Batch Plan
- **Batch 1:** Subtask 1
- **Recommended workers:** 1
- **Estimated batches:** 1

## Skill References

| Subtask | Skills |
|---------|--------|
| 1 | `skills/quality-checklist/SKILL.md`, `skills/supervisor-readiness/SKILL.md` (§"Context Pack" is new; §"Module layout") |

## Risk Assessment

| Risk | Impact | Source | Mitigation |
|------|--------|--------|------------|
| Part C cannot be measured inside the PR's own Supervisor run (it runs the installed plugin) | HIGH | Feasibility (Phase 2.5) | Evidence file carries baseline + exact `read-token-ledger.sh --per-item <run> --call-mix` command + a `pending` post-change row; owner runs one item on this branch's plugin and fills it before merge (requirement Validation 4) |
| Brief needs files outside the requirement's Touches | MEDIUM | Feasibility (Phase 2.5) | Listed in `## Scope widening` for the coordinator's re-gate |
| A stale or wrong pack sends a worker to the wrong lines | MEDIUM | Requirement risk | Ranges are hints; snippets are read at build time so a wrong range shows visibly wrong text; the worker prompt says look things up when the pack is wrong or missing |
| Adding a sixth section moves the byte budget; the corpus backstop/starvation gates could go red | MEDIUM | Analysis | Update every section-count constant (Touched-file invariants); run the corpus gate (frozen fixture corpus via `LOOMWRIGHT_TEST_FIXTURE_CORPUS=1` too) |
| Worker prompt rewording breaks pinned phrases | MEDIUM | Analysis | Keep the three pinned phrases (Touched-file invariants); `ci-local.sh --affected` runs those suites |
| A background-completion notice may not reach a subagent | LOW | Requirement assumption | The rule falls back to one blocking call of the project's wait command (this repo: `ci-local.sh --wait`) |
| Pack anchor read as a contract block by the `outputs_verified` gate | MEDIUM | Plan Review (attempt 1) | Anchor is `### Pack N`, never `### Subtask N`; AC1b's `verify-provides.sh --parse-only` equivalence case pins it |
| Snippets read from arbitrary brief paths | LOW | Analysis | Refuse absolute and `..` paths; read only inside the git root; digest stays gitignored and capped |

## Configuration
- **Mode:** single-agent
- **Workers:** 1
- **Base Branch:** main
- **Release:** lane PR in a `--parallel 2` wave — add `changelog.d/worker-context-pack.md` (`<!-- bump: minor -->`), never run `scripts/bump-version.sh`; `bash scripts/check-version-bump.sh` passes.

## Handoff

```
/supervisor job: .supervisor/jobs/pending/2026-12-04-workers-start-from-a-context-pack.md
```

## Outcome
- **Status:** completed_with_escalation
- **Completed:** 2026-12-04T08:39:19Z
- **PR:** https://github.com/vikashruhilgit/loomwright/pull/1101
- **Branch:** feature/workers-start-from-a-context-pack
- **Files changed:** 13
- **Heal loop ran:** true
- **Heal decision:** ESCALATED
- **Heal iterations:** 3
- **Heal reason:** max_iterations_reached
- **Heal remaining issues:** 1
- **Red team advisory:** disabled
- **Until-mergeable dispatched:** false
- **Test guard:** armed
- **Summary:** Context pack in the digest (`## Subtask context packs`, emitted and budgeted first, tiered fill so every subtask keeps its heading + check line) + worker efficiency/wait-once rules + brief §"Context Pack" + Launch Pad action 6 + evidence file with pending post-change row. Phase 4.5: r1 FAIL (CDPATH guard, assertion diagnosis, loop-inventory row) fixed; r2 FAIL (wait rule named ci-local --wait, which skips --affected logs) fixed; r3 FAIL (pack section starved later subtasks at default cap) fixed in b90ef42 on the final iteration — not re-reviewed. 4 LOW findings dismissed below the MEDIUM floor. Ground truth 2/2 pass.

## Not verified
- **Worker call mix on a real `/automate` item (calls per worker, look-up and wait/poll shares)** — needs one item run on this branch's plugin; owner fills the pending row in docs/evidence/worker-context-pack.md (AC7b) (subtask 1)
- **Launch Pad Phase 4 authoring a real `## Context Pack`** — prompt text only; no Launch Pad run on the changed plugin (subtask 1)
