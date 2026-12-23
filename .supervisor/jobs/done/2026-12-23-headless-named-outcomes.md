# Supervisor Job: Headless /automate runs end with a named outcome at every question

## Environment
- **Project:** ~/studio-work/loomwright-lanes/automate-2026-12-17-202218/L23 (lane L23 of `/automate --parallel 5` run `automate-2026-12-17-202218`)
- **CLAUDE.md:** ✓ Found (fresh)
- **Git:** clean (0 files), branch: main
- **GitHub CLI:** ✓ Authenticated
- **Blockers:** 0 | **Warnings:** 1 (the source requirement is under the gitignored `.supervisor/`, so its provenance is not in git)
- **Source requirement:** .supervisor/requirements/archive-approved/09-headless-runs-end-with-a-named-outcome-at-every-question.md
- **Base commit:** f7e5557a70717c2167cbd8e34856ab26a039e878

## Feasibility

| # | Check | Verdict | Detail |
|---|-------|---------|--------|
| 1 | Tech Stack Compatibility | GO | Markdown prompt prose + bash 3.2 helpers + static `test-*.sh` suites — the plugin's own stack |
| 2 | Dependency Availability | GO | No new dependency; `claude` CLI on the box (2.1.353) for the Part C probe |
| 3 | Architecture Fit | GO | Extends the existing can't-ask contract (`docs/ARCHITECTURE_CONTRACTS.md` §"Question-gate inventory") and the existing `queue-confirm` helper |
| 4 | Scope vs Supervisor Capability | CAUTION | 14 modify + 3 create = 17 files > 12 ⇒ `context-bound` split into 2 subtasks |
| 5 | Hard Blockers | CAUTION | (a) Needs files outside the requirement's Touches (`loomwright/scripts/check-gate-headers.sh` — the G6 ratchet lists `AUT-QUEUE` in `G6_OLD`, so the new inventory row fails G6 until it leaves that list; `docs/evidence/headless-named-outcomes.md` — the committed evidence file the Validation 5/6 transcripts need). Recorded under `## Scope widening` for the coordinator. (b) Part C's premise may not hold on CLI 2.1.353: the lane session that wrote this brief is itself `claude -p` and has the ask tool (it runs with a relay/permission host). The requirement's Assumptions name the fallback |

**Overall Verdict:** CAUTION

## Task
**Goal:** Give every `/automate` question a named can't-ask outcome that fires on the explicit flag OR an absent ask tool, and stop recording a Product Owner `po_gate: needs_owner` stop as `## Status: done`.

**Problem Statement:**
The owner, starting `/automate` as a headless `claude -p` process with nobody at the terminal, needs every question the run can reach to end in a named, readable outcome because a stop that looks like success (or an unanswerable ask) is indistinguishable from a finished run.
Currently, (1) `skills/automate-loop/intake.md` §"Prompt source" records a PO `needs_owner` stop as `## Status: done`, `remaining: 0` ("the same terminal shape as 0 generated files"); (2) PO gets `--non-interactive` only under `--non-interactive-fallback`, not when the coordinator's ask tool is absent; (3) `AUT-QUEUE` has no ask-tool-absent branch, writes no `## Progress` line on the flag path, and has no Question-gate inventory row. This causes a headless PO stop to read as a finished run and a flagless headless coordinator to reach an ask it cannot make.
Success looks like: a PO stop prints `automate: po_needs_owner_non_interactive (<n> flags)` and writes no run file; `queue-confirm --cant-ask <flag|no_ask_tool>` names the skip and the engine records one `skipped AUT-QUEUE: cannot ask (<reason>) …` line; the inventory carries an `AUT-QUEUE` row; the print-mode probe fixture records whether the ask tool is present in plain `claude -p`.

## Acceptance Criteria

Fixtures: the existing hermetic harnesses (`test-automate-helpers.d/`, `test-lane-policy.sh`, `test-non-interactive-gates-seam.sh`). No network, no model, except the two Running-system validation criteria (V5, V6).

**Exact strings (the one contract both subtasks share — Subtask 1 implements it, Subtask 2 quotes it byte for byte):**
- helper line: `skip — cannot ask (<reason>), limit <limit> caps the run` where `<reason>` is the `--cant-ask` value verbatim (`flag` or `no_ask_tool`) and `<limit>` the positional `<limit>` as given.
- engine `## Progress` line: `skipped AUT-QUEUE: cannot ask (<reason>), limit <limit> caps the run` (the text after `skip — `, as for every other `queue-confirm` skip).
- PO stop line: `automate: po_needs_owner_non_interactive (<n> flags)` with `<n>` copied from PO's `po_gate: needs_owner (<n> flags)` line.

**Part A — `/automate`**
- [ ] **A1 (PO stop is never `done`).** Given prompt intake whose `/product-owner` output ends in `po_gate: needs_owner (2 flags)`, when intake handles it, then no run file is created (precedent: `AUT-SOURCE`'s `no_source_non_interactive`), nothing is enqueued, and the run prints one line `automate: po_needs_owner_non_interactive (2 flags)` (the `<n>` copied from PO's line, never recomputed) followed by PO's flags and draft stories, and stops. `intake.md` §"Prompt source", `commands/automate.md` (the `"<prompt>"` and `--non-interactive-fallback` rows), `skills/automate-loop/invariants.md` and the inventory's Product Owner row say so, and no surface still says `## Status: done` or "the same terminal shape as 0 generated files" for `needs_owner`. Test: `test-non-interactive-gates-seam.sh` new legs asserting the status line on all four surfaces and the absence of the old `done` wording in §"Prompt source".
- [ ] **A2 (files that appeared anyway).** Given PO printed `needs_owner` but a story file appeared anyway, then the file is named in the printed report and never enqueued, and PO is never re-run without the flag. Test: `test-non-interactive-gates-seam.sh` prose leg (the rule stays in §"Prompt source").
- [ ] **A3 (PO gets the flag when the coordinator cannot ask).** Given the coordinator cannot ask (`--non-interactive-fallback`, **or** the ask tool is absent from its tool set), then intake runs `/product-owner "<prompt>" --non-interactive`; only an interactive coordinator passes no flag. Test: `test-non-interactive-gates-seam.sh` leg (e), extended to require both triggers in §"Prompt source".
- [ ] **A4 (`/loop` stops on it).** Given a `/loop /loomwright:automate "<prompt>"` tick ends with `po_needs_owner_non_interactive`, then `skills/automate-loop/SKILL.md` §12 "`/loop` driver" lists it with `resume_requires_flag_non_interactive` and `resume_ambiguous` as a stop that must not re-tick. Test: `test-non-interactive-gates-seam.sh`.
- [ ] **A5 (`AUT-QUEUE` can't-ask branch, helper).** Given `automate-helpers.sh queue-confirm --cant-ask <flag|no_ask_tool> <source> <n> <limit>` (the `--runfile <runfile>` count form accepted too; the flag may sit anywhere among the arguments), then it prints exactly `skip — cannot ask (<reason>), limit <limit> caps the run` for every source (`prompt`, `folder`, `backlog`, unknown) and every count (a plain count, `n > limit`, a non-integer, an unreadable run file), exit 0. `--lane-backlog` still wins (the lane reason is printed unchanged). A missing or unknown `--cant-ask` value is a usage error (exit 1). Without `--cant-ask` the output is byte-identical to today for every existing leg. Test: `test-automate-helpers.d/16-queue-gates.sh` new QG legs plus one mutant (drop the `--cant-ask` arm) that turns a leg red; the help golden `fixtures/automate-helpers-help/intake.golden` is regenerated from the new `#:  queue-confirm` header line.
- [ ] **A6 (`AUT-QUEUE` can't-ask branch, prose).** Given a run that cannot ask (the flag **or** the ask tool absent), then `AUT-QUEUE` is not asked, `gate-auto.sh` is not consulted, `queue-confirm --cant-ask <reason> …` runs, and one `skipped AUT-QUEUE: cannot ask (<reason>), limit <limit> caps the run` `## Progress` line is appended; the Queue is then processed, capped by `--limit`. `intake.md` (the §2 intro and both `--limit N` bullets that today say the flag path makes "no `queue-confirm` call … no new `## Progress` line"), `skills/automate-loop/helpers.md`'s `queue-confirm` row and `commands/automate.md`'s `--non-interactive-fallback` row say so. The inventory gains an `AUT-QUEUE` row: contexts MI; MN; HP; never SA. Test: `test-non-interactive-gates-seam.sh` (the inventory row exists and its last cell names `skipped AUT-QUEUE: cannot ask`; §"`--limit N`" names both triggers).
- [ ] **A7 (interactive path unchanged).** Given an interactive run, then `queue-confirm` without `--cant-ask` and the `gate-auto.sh decide AUT-QUEUE` step run exactly as today, and a backlog of at most `--limit` items still records `skipped AUT-QUEUE: backlog queue <n> ≤ limit <N>`. Test: the existing QG1 legs in `16-queue-gates.sh` pass unchanged (their expected values `E_LE`, `E_GT`, `E_SRC`, `E_LANE`, `E_BAD`, `E_USAGE`, `E_MAX` unedited), and `test-lane-policy.sh` passes unchanged for `AUT-QUEUE`.
- [ ] **A8 (the G6 ratchet follows the new row).** Given the inventory now names `` `AUT-QUEUE` ``, when `check-gate-headers.sh` runs, then G6 is clean because `AUT-QUEUE` has left `G6_OLD`, and `test-lane-policy.sh`'s `g6b` ratchet leg uses another code still in `G6_OLD` and not named in the inventory (`AUT-SUMMARY`) so it still proves the ratchet fires. Test: `bash loomwright/scripts/test-lane-policy.sh`.

**Part C — what print mode does to the ask tool**
- [ ] **C1 (probe recorded).** Given `loomwright/scripts/fixtures/print-mode-ask-probe.json` (shape of `onfailure-block-probe.json`: `_what`, `_how_to_reproduce`, `runs[]`, each run carrying a `host` CLI version), then it holds at least one live run on the box's CLI (2.1.353 at brief time) recording whether `AskUserQuestion` appears in the `system/init` tool list of a plain `claude -p` session (no relay hook, no permission host). The inventory's context paragraph cites the fixture path as the evidence for "ask tool absent" in HP. If the probe shows the tool PRESENT, the inventory says so instead, the documented headless invocation passes `--non-interactive-fallback` for both commands, and the changelog fragment names the follow-up (the requirement's Assumptions). Test: `test-non-interactive-gates-seam.sh` (the fixture parses, has a non-empty `runs[]` with a `host` version, and the inventory cites its path).

**Edge cases**
- [ ] **E1.** Given PO output `po_gate: needs_owner (0 flags)` (malformed), then the stop is the same (`po_needs_owner_non_interactive (0 flags)`, no run file), never `done`. Test: `test-non-interactive-gates-seam.sh` (the prose names "any `needs_owner` line").
- [ ] **E2.** Given an interactive `/automate "<prompt>"` where PO persists 0 files and prints no `po_gate` line, then the existing "0 generated files ⇒ `## Status: done`" behaviour is unchanged. Test: `test-non-interactive-gates-seam.sh` (that bullet — `- **0 generated files ⇒ report + stop** (never wedge)` … — is byte-unchanged).
- [ ] **E3.** Given a lane on its own `lane-create` backlog, then `AUT-QUEUE` is skipped with the lane reason even when the lane cannot ask. Test: `16-queue-gates.sh` (`--lane-backlog --cant-ask flag` prints the lane reason).

**Error scenarios (mutations)**
- [ ] **M1.** Given a mutation that (a) restores `## Status: done` for `needs_owner` in §"Prompt source", or (b) drops the ask-tool-absent trigger from §"`--limit N`", then at least one leg fails for each, in `test-non-interactive-gates-seam.sh` (mutation controls on a COPY, gated non-empty + differs, as the suite's existing `(m)` / `(m2)` blocks do).

**Release + validation**
- [ ] **R1.** Given the lane PR, then it carries exactly one fragment `changelog.d/headless-named-outcomes.md` that names the changed headless behaviour (a PO stop now leaves no run file), the version files are never hand-edited and never bumped in this lane (wave-build folds it), and `bash scripts/check-version-bump.sh` passes.
- [ ] **V5 (Running system — the print-mode probe).** Given the live `claude -p` run(s) behind `print-mode-ask-probe.json`, then a committed evidence file `docs/evidence/headless-named-outcomes.md` contains the probe command and the `system/init` tool-list excerpt, under the column-0 line `Verdict: PASS for 09-headless-runs-end-with-a-named-outcome-at-every-question Validation 5` above that fenced output, and the PR body links to it.
- [ ] **V6 (Running system — a headless PO stop is not `done`).** Given `claude -p "/loomwright:automate \"<a request that raises a PO flag>\" --non-interactive-fallback"` in a sandbox repo, then it ends with the line `automate: po_needs_owner_non_interactive (<n> flags)` and no new `.supervisor/automate/*.md`, and the same evidence file `docs/evidence/headless-named-outcomes.md` contains the command, the transcript excerpt and an `ls .supervisor/automate` before/after, under the column-0 line `Verdict: PASS for 09-headless-runs-end-with-a-named-outcome-at-every-question Validation 6`, and the PR body links to it. If the run cannot be made (no model access), the file says so and carries no `Verdict: PASS` line for 6 — never a fabricated transcript.
- [ ] **V1–V4 (static).** `bash loomwright/scripts/test-non-interactive-gates-seam.sh`, `bash loomwright/scripts/test-automate-helpers.sh`, `bash loomwright/scripts/test-lane-policy.sh` and `bash scripts/ci-local.sh --affected` (incl. `check-token-budget.sh`, `check-doc-currency.sh`, `check-prompt-history-refs.sh`, `test-citation-drift.sh`, `test-loop-inventory.sh`, `check-gate-headers.sh`) pass.

## Scope widening

> Paths this brief needs outside the source requirement's `## Touches` (lane `--parallel 5 > 1`: recorded for the coordinator's re-gate, no question asked). `loomwright/scripts/check-gate-headers.sh`: its G6 ratchet keeps `AUT-QUEUE` in `G6_OLD` and fails CI once the inventory names it, so the A6 inventory row cannot land without this one-word removal. `docs/evidence/headless-named-outcomes.md`: Validation 5 and 6 say "pasted in the PR"; the evidence rule requires a committed evidence file instead. Requirement Touches entries this brief does NOT modify: `loomwright/scripts/lane-policy.sh`, `loomwright/docs/LANE_GATES.md` (the catalog row is a non-goal).

- loomwright/scripts/check-gate-headers.sh
- docs/evidence/headless-named-outcomes.md
- accepted: LP-SCOPE 2026-12-23

## Non-goals (from the source requirement — never delivered here)
- The machine-readable run result envelope, process exit codes and crash-vs-running detection (story F1b).
- Any `/review-pr` change; any `/verify` or `selvedge` change.
- Any change to `gate-auto.sh`, the `auto` tier or `AUT-QUEUE`'s catalog row (`scripts/lane-policy.sh`, `docs/LANE_GATES.md` stay unchanged).
- A whole-tree "uncatalogued ask" detector.
- A new `pause_reason` value or run-file schema change (the PO stop writes no run file).
- Changing the interactive "0 generated files ⇒ `done`" path, or Product Owner's own gates and `<n>` count.
- Detecting print mode from a TTY probe.
- Any Loomwright Studio / coordinator code.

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
| helper (Subtask 1) | `loomwright/scripts/automate-helpers.d/intake.sh` (355) — `--cant-ask` arm in `queue_confirm()` + `#:` header; `loomwright/scripts/fixtures/automate-helpers-help/intake.golden` (5) — regenerated; `loomwright/scripts/test-automate-helpers.d/16-queue-gates.sh` (306) — new QG legs + mutant | — | HIGH |
| engine prose (Subtask 2) | `loomwright/skills/automate-loop/intake.md` (62); `loomwright/skills/automate-loop/SKILL.md` (375) — §12 `/loop` driver only; `loomwright/skills/automate-loop/invariants.md` (18); `loomwright/skills/automate-loop/helpers.md` (70) — `queue-confirm` row; `loomwright/commands/automate.md` (141) — `"<prompt>"` + `--non-interactive-fallback` rows | — | HIGH |
| contracts + gates (Subtask 2) | `loomwright/docs/ARCHITECTURE_CONTRACTS.md` (1072 — the single authority for the Question-gate inventory; one new row, two row edits, one context-paragraph citation, and the `automate` budget mirror row only if raised); `loomwright/scripts/check-gate-headers.sh` (175) — drop `AUT-QUEUE` from `G6_OLD`; `loomwright/scripts/test-lane-policy.sh` (1341 — the existing `g6b` leg's example code swapped in place, no new responsibility); `loomwright/docs/loop-inventory/automate-loop.md` (847 — the one inventory table for these sources; rows AL-023, AL-159, AL-164, AL-172, AL-186, AL-187, AL-189, AL-525, AL-536, AL-546 re-anchored, its Gap list and Counts kept consistent) | — | HIGH |
| seam tests (Subtask 2) | `loomwright/scripts/test-non-interactive-gates-seam.sh` (476 — the requirement's named home for these legs; appended per its own `EXTENDING` convention above the `---- (m)` block) | — | HIGH |
| budgets (Subtask 2) | `loomwright/docs/prompt-token-budgets.json` (83) — `.commands["automate"]` (7907 budget / 7188 measured, ~700 tokens headroom) raised only if `check-token-budget.sh` reports a breach; `skills/automate-loop` has ~8.5k headroom | — | MEDIUM |
| probe + evidence + release (Subtask 2) | — | `loomwright/scripts/fixtures/print-mode-ask-probe.json`; `docs/evidence/headless-named-outcomes.md`; `changelog.d/headless-named-outcomes.md` | HIGH |

**Module layout (§"Module layout"):** new responsibilities and their homes — the `--cant-ask` branch → `queue_confirm()` in `automate-helpers.d/intake.sh` (the gate's only helper, 355 lines); its legs → `16-queue-gates.sh` (the QG part that already pins `queue-confirm`); the prose legs → `test-non-interactive-gates-seam.sh` (476, under the threshold at base; the suite that owns every can't-ask seam); the probe → a CREATE fixture beside `onfailure-block-probe.json`. Large MODIFY paths (`ARCHITECTURE_CONTRACTS.md`, `test-lane-policy.sh`, `automate-loop.md`) take only in-place row edits — their reason is on their row above. No helper is copied: the new seam legs reuse the suite's own `gate_has_status` / `section_body`, the QG legs reuse `qc` / `qg_is` / `qg_mut_check`.

> **Validator-owned surfaces:** `check-gate-headers.sh` (G6: catalog codes ↔ inventory), `test-loop-inventory.sh` (every `q:` anchor in `docs/loop-inventory/automate-loop.md` must stay a substring of its source line; rows whose quoted prose changes must be re-anchored), `check-token-budget.sh` (`commands/automate.md`, `skills/automate-loop/`), `test-citation-drift.sh` (no new bare `file:N` citation in committed prose), `check-prompt-history-refs.sh` (no batch/PR/incident names in the prompt files), `test-automate-helpers-dispatch.sh` (dispatcher `--help` equals the ordered segment goldens, so `intake.golden` must match the new `#:` line exactly).

### File Overlap Detection

| Group A | Group B | Overlapping Files | Serialization Required |
|---------|---------|-------------------|----------------------|
| Subtask 1 | Subtask 2 | none (Subtask 2 quotes Subtask 1's output text, so it runs after it) | YES (contract order, not file overlap) |

## Touched-file invariants

> Grounded at base `f7e5557a70717c2167cbd8e34856ab26a039e878`. Every worker re-checks the entries for the files in its lanes before hand-back.

- **`loomwright/scripts/automate-helpers.d/intake.sh`** — keep: the lane skip wins and still refuses any positional beside it (`[ "$k" -eq 0 ] || die "queue-confirm: usage:`) and prints its text byte-for-byte (`echo "skip — lane backlog written by lane-create from the owner's --parallel command"; return 0`); the three-positional usage rule (`[ "$k" -eq 3 ] || die "queue-confirm: usage:`), now also for `--cant-ask`; the plain-count guard `_qc_count` and the `--runfile` arm (`--runfile) [ "$k" -eq 1 ] && [ "$rf" = 0 ]`) unchanged for the non-`--cant-ask` paths; READ-ONLY, exit 0 on every non-usage path; bash 3.2 safe (no arrays expanded empty under `set -u`). reuse: `die` for every usage error, the existing `for a in "$@"` arg loop (add the `--cant-ask` arm there, consuming the next argument as `--runfile` does). mirror: the `#:  queue-confirm    <source>` header line ↔ `fixtures/automate-helpers-help/intake.golden` (byte-equal; the dispatcher's `--help` and `test-automate-helpers-dispatch.sh` read it); the usage string inside every `die` names the new form. pinned by: `test-automate-helpers.d/16-queue-gates.sh` (`QC_LANE="skip — lane backlog written by lane-create`), `test-automate-helpers.sh` (`ih_gold="$(cat "$HERE/fixtures/automate-helpers-help/intake.golden"`).
- **`loomwright/scripts/test-automate-helpers.d/16-queue-gates.sh`** — keep: every existing `E_*` expectation and QG1 leg unedited (A7); the mutant gate (`if [ "$(grep -cF -- "$2" "$H")" = 1 ] && [ -s "$QG_MUT" ]`) — the new mutant's anchor must be unique in the bundle (no `--cant-ask` exists in `automate-helpers.sh` or `automate-helpers.d/` at base). reuse: `qc()`, `qg_is`, `qg_mut_check`. pinned by: itself (run via `bash loomwright/scripts/test-automate-helpers.sh 16-queue-gates`).
- **`loomwright/scripts/check-gate-headers.sh`** — keep: the ratchet semantics both ways (`'%s is now named in the inventory: drop it from G6_OLD'` and `has no Question-gate inventory row naming`); only `AUT-QUEUE` leaves `G6_OLD = set("""AUT-QUEUE AUT-SUMMARY`; no other code moves. pinned by: `test-lane-policy.sh` (`gh_mut g6b docs/ARCHITECTURE_CONTRACTS.md`).
- **`loomwright/scripts/test-lane-policy.sh`** — keep: the `g6` leg (`'(\`AUT-CONFLICT\`, human-only)' '(human-only)' G6 'AUT-CONFLICT has no Question-gate inventory row'`) unchanged; the `g6b` leg keeps proving the ratchet with a code still in `G6_OLD` and absent from the inventory — swap `AUT-QUEUE` for `AUT-SUMMARY` in both its replacement text and its expected message. Every `AUT-QUEUE` gate-auto leg (`record "$GRF" AUT-QUEUE Process "queue-confirm asked; no trigger"`) unchanged (A7).
- **`loomwright/scripts/test-non-interactive-gates-seam.sh`** — keep: the existing (a)–(h), (r), (m), (m2) legs and their needles, notably (e)'s `*'/product-owner "<prompt>" --non-interactive'*` and the inventory's "no row's NEW behaviour cell … contains `undefined`" check (the new `AUT-QUEUE` row's last cell must not contain it); static only (no gh, no network), bash 3.2; the `RESULT: N passed, M failed` tail. reuse: `gate_has_status`, `section_body "$AUTO_SKILL" '### Prompt source'` (the assembled skill — `fixtures/automate-loop-split/assemble.sh` — so intake.md text is read through it), the `(m)`-style copy-mutant gating (non-empty + differs). Convention: new sections go ABOVE the `---- (m) MUTATION CONTROL` block (`# EXTENDING: further gates append their own section ABOVE the`).
- **`loomwright/skills/automate-loop/intake.md`** (prose a test pins) — keep: the lane bullet's Progress text byte-for-byte (`skipped AUT-QUEUE: lane backlog written by lane-create from the owner's --parallel command`); the "Ask or skip" bullet keeps, on ONE line, `automate-helpers.sh queue-confirm <source> --runfile <runfile> <limit>`, `` `ask` ⇒ ask `AUT-QUEUE` ``, `skipped AUT-QUEUE: <reason>` and `skipped AUT-QUEUE: backlog queue <n> ≤ limit <N>` (QG4 reads one line of the `### \`--limit N\`` section for all four); the 0-files bullet byte-unchanged (`- **0 generated files ⇒ report + stop** (never wedge)`, E2); the `/product-owner "<prompt>" --non-interactive` phrase (seam leg (e)); `needs_owner` (seam (h) via the assembled skill). pinned by: `16-queue-gates.sh` (`qg_lane_prose`, `qg_intake`), `test-non-interactive-gates-seam.sh` legs (e)/(h), `test-loop-inventory.sh` `q:` anchors (AL-164, AL-172, AL-186, AL-187, AL-189).
- **`loomwright/commands/automate.md`** — keep: `needs_owner` in both the `"<prompt>"` row and the `--non-interactive-fallback` row (seam (f): `*'needs_owner'*`), `no_source_non_interactive` in the bare row (seam (g)); its size within `.commands["automate"]`'s budget. pinned by: `test-non-interactive-gates-seam.sh` (f)/(g), `scripts/check-token-budget.sh`, `test-loop-inventory.sh` (AL-525, AL-536, AL-546).
- **`loomwright/skills/automate-loop/SKILL.md`, `invariants.md`, `helpers.md`** (one bullet — same pins) — keep: §12's existing stops (`resume_requires_flag_non_interactive`, `resume_ambiguous`, `same_session`) and `/loop` namespaced form; `invariants.md`'s `--non-interactive-fallback` effects list naming every engine gate; `helpers.md`'s `queue-confirm` row naming every output line (`skip — lane backlog written by lane-create from the owner's --parallel command` included). pinned by: `test-loop-inventory.sh` `q:` anchors (AL-023, AL-125, AL-159), the seam suite's assembled-skill reads (`fixtures/automate-loop-split/assemble.sh`), `scripts/check-token-budget.sh` (`skills/automate-loop`).
- **`loomwright/docs/ARCHITECTURE_CONTRACTS.md`** — keep: the inventory's position right before `## Failure Escalation Summary` and the table's column header (`| Gate | File / section | Contexts | Current can't-ask behaviour | New can't-ask behaviour |`); no row's last cell containing `undefined` (seam (g)) — the new `AUT-QUEUE` row's "Current" cell may describe the old behaviour but its last cell names `skipped AUT-QUEUE: cannot ask`; the code named in backticks (`` `AUT-QUEUE` ``) so G6 sees it; the `| \`automate\` | 7907 | 7188 |` mirror row equal to `prompt-token-budgets.json` (changed only together). pinned by: `check-gate-headers.sh` G6 (`^## Question-gate inventory`), `test-non-interactive-gates-seam.sh` (g), `scripts/check-token-budget.sh` mirror sync (`CONTRACTS_MD=`).
- **`loomwright/docs/prompt-token-budgets.json`** — keep: valid JSON; `.commands["automate"]` keys `budget`, `measured`, `note` (a raise sets `measured` to the live value and `budget` to ~+10%, its `note` naming the change without a PR/batch name); every other entry untouched. pinned by: `scripts/check-token-budget.sh` (fails CLOSED on a breach or a mirror mismatch).
- **`loomwright/docs/loop-inventory/automate-loop.md`** (validator-checked, not a script, listed because `test-loop-inventory.sh` pins it) — keep: every `q:` anchor a substring of one line of its source file after the edits; the nine-column shape; the `## Gap list (ordered by risk)` and `## Counts` sections consistent with the rows (a row that gains a test moves out of the gap list).

## Closed enumerations touched

> Sibling grep at base `f7e5557a`: `git grep -nF 'no_source_non_interactive' -- . ':!CHANGELOG.md'` → 7 hits in 5 files.

- **`po_needs_owner_non_interactive`** (sibling: `no_source_non_interactive`) — must be named in:
  - `loomwright/skills/automate-loop/intake.md` — §"Prompt source" bullet (the sibling's own bullet, `print \`automate: no_source_non_interactive\` and stop`) — extend (the PO bullet).
  - `loomwright/commands/automate.md` — bare row names the sibling — extend the `"<prompt>"` and `--non-interactive-fallback` rows.
  - `loomwright/docs/ARCHITECTURE_CONTRACTS.md` — the inventory's bare-`/automate` row — extend the Product Owner row's last cell.
  - `loomwright/docs/loop-inventory/automate-loop.md` — AL-170 / AL-526 quote the sibling — extend AL-172 / AL-525 (their anchors change).
  - `loomwright/scripts/test-non-interactive-gates-seam.sh` — the (g) loop `for s in no_source_non_interactive resume_requires_flag_non_interactive resume_ambiguous; do` — extend with new legs for the new status (A1).
  - `loomwright/skills/automate-loop/SKILL.md` §12 — lists `resume_requires_flag_non_interactive` / `resume_ambiguous` as no-re-tick stops — extend (A4).
  - `loomwright/skills/automate-loop/invariants.md` — the `--non-interactive-fallback` effects list — extend.
- **`cannot ask (<reason>)` skip, reasons `flag` | `no_ask_tool`** (sibling: `skip — lane backlog`, `skip — backlog queue`) — must be named in:
  - `loomwright/scripts/automate-helpers.d/intake.sh` — `queue_confirm()` output set and its header comment list (`# - skip — backlog queue <n> ≤ limit <limit>`) — extend.
  - `loomwright/skills/automate-loop/helpers.md` — the `queue-confirm` row's output list — extend.
  - `loomwright/docs/loop-inventory/automate-loop.md` — AL-023 (`print \`skip — …\``) — extend.
  - `loomwright/docs/LANE_GATES.md` line about `AUT-QUEUE`'s auto triggers — no change: it describes the `auto` tier, which a can't-ask run never consults.

## Pin mutations

| Pin | Mutation (one line, applied to the code the pin protects) |
|-----|-------------------------------------------------------------|
| `loomwright/scripts/test-automate-helpers.d/16-queue-gates.sh` — new QG `--cant-ask` legs (A5) | delete `--cant-ask)` in `loomwright/scripts/automate-helpers.d/intake.sh` (the case arm; also the leg's own `qg_mut_check` mutant) |
| `loomwright/scripts/test-automate-helpers.d/16-queue-gates.sh` — E3 lane-wins leg | move the lane check after the `--cant-ask` print in `queue_confirm()` (the leg must then read the cannot-ask line, not the lane reason) |
| `loomwright/scripts/test-non-interactive-gates-seam.sh` — A1 old-wording absence leg | flip `automate: po_needs_owner_non_interactive (<n> flags)` → `## Status: done` in `loomwright/skills/automate-loop/intake.md` (M1a — the PO bullet restored to `done`) |
| `loomwright/scripts/test-non-interactive-gates-seam.sh` — A6 §"`--limit N`" both-triggers leg | remove the ask-tool-absent trigger from the `--non-interactive-fallback` bullet of §"`--limit N`" in `loomwright/skills/automate-loop/intake.md` (M1b; the same phrase also sits in the AUT-SOURCE and existing-work bullets, so this row is reviewer-applied) |
| `loomwright/scripts/test-non-interactive-gates-seam.sh` — A6 inventory row leg | flip `skipped AUT-QUEUE: cannot ask` → `skipped` in the `AUT-QUEUE` row of `loomwright/docs/ARCHITECTURE_CONTRACTS.md` |
| `loomwright/scripts/test-non-interactive-gates-seam.sh` — C1 fixture leg | flip `"runs": [` → `"runs_": [` in `loomwright/scripts/fixtures/print-mode-ask-probe.json` |
| `loomwright/scripts/test-lane-policy.sh` — `g6b` ratchet leg (now on `AUT-SUMMARY`) | flip `elif named and code in G6_OLD:` → `elif False:` in `loomwright/scripts/check-gate-headers.sh` (the ratchet no longer fires, so the leg's expected `AUT-SUMMARY is now named in the inventory` line never appears) |
| `loomwright/scripts/check-gate-headers.sh` — G6 on the real tree once `AUT-QUEUE` left `G6_OLD` (A8) | flip `` `AUT-QUEUE` `` → `AUT-QUEUE` in `loomwright/docs/ARCHITECTURE_CONTRACTS.md` (the new row stops naming the code in backticks, so G6 reports `AUT-QUEUE has no Question-gate inventory row`) |
| `loomwright/scripts/test-automate-helpers.d/16-queue-gates.sh` — A5 usage legs (missing / unknown `--cant-ask` value ⇒ exit 1) | delete the `--cant-ask` value-validation `die` line in `queue_confirm()` of `loomwright/scripts/automate-helpers.d/intake.sh` (an unknown value then prints a skip line, exit 0; reviewer-applied — the literal is written by Subtask 1) |
| `loomwright/scripts/test-non-interactive-gates-seam.sh` — A1 status line on `commands/automate.md` (`"<prompt>"` and `--non-interactive-fallback` rows) | flip `po_needs_owner_non_interactive` → `po_needs_owner` in `loomwright/commands/automate.md` |
| `loomwright/scripts/test-non-interactive-gates-seam.sh` — A1 status line on `invariants.md` | flip `po_needs_owner_non_interactive` → `po_needs_owner` in `loomwright/skills/automate-loop/invariants.md` |
| `loomwright/scripts/test-non-interactive-gates-seam.sh` — A1 status line in the inventory's Product Owner row | flip `po_needs_owner_non_interactive` → `po_needs_owner` in `loomwright/docs/ARCHITECTURE_CONTRACTS.md` |
| `loomwright/scripts/test-non-interactive-gates-seam.sh` — A1 status line in §"Prompt source" | flip `automate: po_needs_owner_non_interactive` → `automate: po_needs_owner` in `loomwright/skills/automate-loop/intake.md` |
| `loomwright/scripts/test-non-interactive-gates-seam.sh` — A2 appeared-anyway leg | delete `never enqueue a file that appeared anyway` in `loomwright/skills/automate-loop/intake.md` |
| `loomwright/scripts/test-non-interactive-gates-seam.sh` — A3 extended leg (e) (both triggers in §"Prompt source") | remove the ask-tool-absent trigger from the PO-flag sentence of the `needs_owner` bullet in `loomwright/skills/automate-loop/intake.md` (reviewer-applied: the phrase also sits in other §2 bullets) |
| `loomwright/scripts/test-non-interactive-gates-seam.sh` — A4 §12 `/loop` stop leg | flip `po_needs_owner_non_interactive` → `po_needs_owner` in `loomwright/skills/automate-loop/SKILL.md` |
| `loomwright/scripts/test-non-interactive-gates-seam.sh` — E1 "any `needs_owner` line" leg | delete `any \`needs_owner\` line` in `loomwright/skills/automate-loop/intake.md` (reviewer-applied when the backticks differ) |
| `loomwright/scripts/test-non-interactive-gates-seam.sh` — E2 byte-unchanged 0-files bullet leg | flip `(never wedge)` → `(never stall)` in `loomwright/skills/automate-loop/intake.md` |

## Subtask Structure

| # | Title | Acceptance Criteria Subset | Est. Files (modify/create) | Skills | Status |
|---|-------|---------------------------|---------------------------|--------|--------|
| 1 | `queue-confirm --cant-ask` helper + QG legs + help golden | A5, A7 (helper half), E3 | 3 modify, 0 create | `skills/automate-loop/SKILL.md` (§1.5 helpers), `skills/quality-checklist/SKILL.md` | LAUNCHABLE |
| 2 | PO stop + AUT-QUEUE prose, inventory row, G6 ratchet, seam legs, print-mode probe, evidence, changelog fragment | A1–A4, A6, A7 (prose half), A8, C1, E1, E2, M1, R1, V1–V6 | 11 modify, 3 create | `skills/automate-loop/SKILL.md`, `skills/quality-checklist/SKILL.md` | BLOCKED (by #1) |

### Subtask Contracts

```yaml
# Subtask 1
provides:
  - {kind: "symbol", path: "loomwright/scripts/automate-helpers.d/intake.sh", name: "--cant-ask"}
  - {kind: "symbol", path: "loomwright/scripts/automate-helpers.d/intake.sh", name: "cannot ask ("}
  - {kind: "symbol", path: "loomwright/scripts/fixtures/automate-helpers-help/intake.golden", name: "--cant-ask"}
  - {kind: "symbol", path: "loomwright/scripts/test-automate-helpers.d/16-queue-gates.sh", name: "--cant-ask"}
requires: []
lanes:
  - "loomwright/scripts/automate-helpers.d/intake.sh"
  - "loomwright/scripts/fixtures/automate-helpers-help/intake.golden"
  - "loomwright/scripts/test-automate-helpers.d/16-queue-gates.sh"
external_requires: []

# Subtask 2
provides:
  - {kind: "symbol", path: "loomwright/skills/automate-loop/intake.md", name: "po_needs_owner_non_interactive"}
  - {kind: "symbol", path: "loomwright/skills/automate-loop/intake.md", name: "skipped AUT-QUEUE: cannot ask ("}
  - {kind: "symbol", path: "loomwright/skills/automate-loop/SKILL.md", name: "po_needs_owner_non_interactive"}
  - {kind: "symbol", path: "loomwright/skills/automate-loop/invariants.md", name: "po_needs_owner_non_interactive"}
  - {kind: "symbol", path: "loomwright/skills/automate-loop/helpers.md", name: "--cant-ask"}
  - {kind: "symbol", path: "loomwright/commands/automate.md", name: "po_needs_owner_non_interactive"}
  - {kind: "symbol", path: "loomwright/docs/ARCHITECTURE_CONTRACTS.md", name: "`AUT-QUEUE`"}
  - {kind: "symbol", path: "loomwright/docs/ARCHITECTURE_CONTRACTS.md", name: "print-mode-ask-probe.json"}
  - {kind: "symbol", path: "loomwright/scripts/test-lane-policy.sh", name: "AUT-SUMMARY is now named in the inventory: drop it from G6_OLD"}
  - {kind: "symbol", path: "loomwright/scripts/test-non-interactive-gates-seam.sh", name: "po_needs_owner_non_interactive"}
  - {kind: "file", path: "loomwright/scripts/fixtures/print-mode-ask-probe.json"}
  - {kind: "file", path: "docs/evidence/headless-named-outcomes.md"}
  - {kind: "file", path: "changelog.d/headless-named-outcomes.md"}
requires:
  - {from: "1", kind: "symbol", path: "loomwright/scripts/automate-helpers.d/intake.sh", name: "cannot ask ("}
lanes:
  - "loomwright/skills/automate-loop/intake.md"
  - "loomwright/skills/automate-loop/SKILL.md"
  - "loomwright/skills/automate-loop/invariants.md"
  - "loomwright/skills/automate-loop/helpers.md"
  - "loomwright/commands/automate.md"
  - "loomwright/docs/ARCHITECTURE_CONTRACTS.md"
  - "loomwright/scripts/check-gate-headers.sh"
  - "loomwright/scripts/test-lane-policy.sh"
  - "loomwright/docs/loop-inventory/automate-loop.md"
  - "loomwright/scripts/test-non-interactive-gates-seam.sh"
  - "loomwright/docs/prompt-token-budgets.json"
  - "loomwright/scripts/fixtures/print-mode-ask-probe.json"
  - "docs/evidence/headless-named-outcomes.md"
  - "changelog.d/headless-named-outcomes.md"
external_requires:
  - "claude CLI on the box (2.1.353 at brief time) for the C1 probe and V6 run"
  - "model access for the V6 headless /automate run (a sandbox repo, never this checkout)"
```

## Context Pack

### Pack 1
- check: bash loomwright/scripts/test-automate-helpers.sh 16-queue-gates
- loomwright/scripts/automate-helpers.d/intake.sh:5 — the `#:  queue-confirm` help header (mirrored by intake.golden)
- loomwright/scripts/automate-helpers.d/intake.sh:92-150 — `queue_confirm()` spec comment, `_qc_count`, arg loop and output lines
- loomwright/scripts/test-automate-helpers.d/16-queue-gates.sh:1-60 — `qg_mut_check`, `qc()`, the QG1 legs and `E_*` expectations
- loomwright/scripts/fixtures/automate-helpers-help/intake.golden:1-5 — the help golden to regenerate

### Pack 2
- check: bash loomwright/scripts/test-non-interactive-gates-seam.sh && bash loomwright/scripts/test-lane-policy.sh && bash scripts/ci-local.sh --affected
- loomwright/skills/automate-loop/intake.md:1-16 — §2 intro and §"Prompt source" (the PO `needs_owner` bullet, the 0-files bullet to keep byte-unchanged)
- loomwright/skills/automate-loop/intake.md:54-62 — §"`--limit N`" bullets (flag path, `queue-confirm`, lane bullet)
- loomwright/skills/automate-loop/SKILL.md:216-226 — §12 `/loop` driver stop list
- loomwright/skills/automate-loop/invariants.md:15 — the `--non-interactive-fallback` effects bullet
- loomwright/skills/automate-loop/helpers.md:26 — the `queue-confirm` row
- loomwright/commands/automate.md:52-65 — the `"<prompt>"`, bare and `--non-interactive-fallback` rows
- loomwright/docs/ARCHITECTURE_CONTRACTS.md:797-845 — the Question-gate inventory (context paragraph, PO row, `/automate` rows)
- loomwright/scripts/check-gate-headers.sh:155-171 — `G6_OLD` and the G6 ratchet
- loomwright/scripts/test-lane-policy.sh:786-789 — the `g6` / `g6b` legs
- loomwright/scripts/test-non-interactive-gates-seam.sh:206-230 — legs (e) and (f)
- loomwright/scripts/test-non-interactive-gates-seam.sh:444-476 — the `(m)` mutation block (new sections go above it)
- loomwright/docs/loop-inventory/automate-loop.md:182-226 — rows AL-159 … AL-189
- loomwright/scripts/fixtures/onfailure-block-probe.json:1-20 — the probe fixture shape to copy

## Parallelism Analysis

### Dependency Graph
```
Subtask 2 ──→ Subtask 1
```

### File Overlap Matrix

| Group A | Group B | Overlapping Files | Serialize? |
|---------|---------|-------------------|------------|
| Subtask 1 | Subtask 2 | none | YES (Subtask 2 quotes Subtask 1's output text) |

### Batch Plan
- **Batch 1:** Subtask 1
- **Batch 2:** Subtask 2 (after Subtask 1)
- **Recommended workers:** 1
- **Estimated batches:** 2

## Skill References

| Subtask | Skills |
|---------|--------|
| 1 | `skills/automate-loop/SKILL.md` (§1.5 helpers, `helpers.md`), `skills/quality-checklist/SKILL.md` |
| 2 | `skills/automate-loop/SKILL.md` (§2 intake, §12), `skills/quality-checklist/SKILL.md` |

## Risk Assessment

| Risk | Impact | Mitigation |
|------|--------|------------|
| Feasibility (Phase 2.5): 17 files > 12 — one worker's context | MEDIUM | `context-bound` split: the 3-file helper first, then the prose/doc/test half |
| Feasibility (Phase 2.5): files outside Touches (`check-gate-headers.sh`, the evidence file) | MEDIUM | Recorded in `## Scope widening` as `pending-coordinator`; the coordinator's re-gate decides before RUN |
| Feasibility (Phase 2.5): Part C premise — this headless lane session (`claude -p`, CLI 2.1.353) itself has `AskUserQuestion`, so a plain `claude -p` may also show it | HIGH | Probe a PLAIN `claude -p` (no relay hook, no permission host, a scratch dir); record what it shows honestly. If PRESENT: the inventory says so, the documented headless invocation passes `--non-interactive-fallback`, the fragment names the follow-up — the ask-tool-absent trigger stays in the prose (it is spawn-contract knowledge) but is not claimed as the HP evidence |
| Prior churn (postmortem ledger): `ARCHITECTURE_CONTRACTS.md` (113), `prompt-token-budgets.json` (56), automate-loop `SKILL.md` (45), `commands/automate.md` (38), `automate-loop.md` (32); classes `drain_churn`, `self_heal_churn`, `convention_mismatch`; `self_heal_miss` recurred | HIGH | Before hand-back grep every OLD phrase repo-wide (`same terminal shape`, `no new \`## Progress\` line`, `no \`queue-confirm\` call`, `AUT-QUEUE` in `G6_OLD`) — a green doc-currency run is not sufficient; run `test-loop-inventory.sh` and `check-gate-headers.sh` locally, not only `--affected` |
| Restated lists drift (`--non-interactive-fallback` effects in `commands/automate.md`, `invariants.md`, `intake.md`; the gate set in the inventory and loop inventory) | MEDIUM | Change every restating copy in Subtask 2 (house rule: a restating copy changes with its authority); the seam legs assert all four PO surfaces |
| Prompt growth breaches `commands/automate.md`'s budget (~700 tokens headroom) | MEDIUM | Rewrite the rows in place rather than append; raise `.commands["automate"]` to measured + ~10% and its `ARCHITECTURE_CONTRACTS.md` §"Prompt Token Budgets" mirror row only if `check-token-budget.sh` fails |
| History references in prompts (`check-prompt-history-refs.sh`) | LOW | No batch, PR or incident names in the prompt files; they go in the changelog fragment only |
| A headless caller relied on `## Status: done` for a PO stop | LOW | Intended change; the fragment names it |
| V6 needs a live model run in a sandbox repo | MEDIUM | Run it in a scratch repo, never this checkout; if impossible, the evidence file says so with no `Verdict: PASS` line for 6 — never a fabricated transcript |

## Configuration
- **Workers:** 1
- **Mode:** sequential
- **Estimated batches:** 2
- **Base Branch:** main
- **Split reason:** context-bound

## Handoff
```
/supervisor job: .supervisor/jobs/pending/2026-12-23-headless-named-outcomes.md
```

## Outcome
- **Status:** completed
- **Completed:** 2026-12-23T05:54:11Z
- **PR:** https://github.com/vikashruhilgit/loomwright/pull/1292
- **Branch:** feature/headless-named-outcomes
- **Files changed:** 17
- **Heal loop ran:** true
- **Heal decision:** PASS
- **Heal iterations:** 2
- **Red team advisory:** disabled
- **Until-mergeable dispatched:** false
- **Test guard:** armed
- **Summary:** A headless PO needs_owner stop now prints `automate: po_needs_owner_non_interactive (<n> flags)` as the run's last line and writes no run file; PO gets --non-interactive when the coordinator cannot ask; queue-confirm --cant-ask and an AUT-QUEUE inventory row name the queue skip; AUT-QUEUE left G6_OLD; print-mode probe (ask tool absent in plain claude -p 2.1.353) and V5/V6 evidence committed. Phase 4.5: 3 review rounds, 3 MEDIUM findings fixed in 2 fix commits, 4 LOW items dismissed.

## Not verified
- **skills/automate-loop/helpers.md queue-confirm row and intake.md --limit N usage text** — Subtask 2's lane at the time; updated there (subtask 1)
- **PR body link to docs/evidence/headless-named-outcomes.md** — no PR existed at hand-back; FINALIZE wrote it into the PR body (subtask 2)
- **/loop /loomwright:automate tick ending po_needs_owner_non_interactive** — needs a multi-tick /loop run; pinned in prose and the seam leg only (subtask 2)
- **agents/product-owner.md and commands/product-owner.md example naming only --non-interactive-fallback** — outside the lane and a non-goal; still true, no longer the only trigger (subtask 2)
