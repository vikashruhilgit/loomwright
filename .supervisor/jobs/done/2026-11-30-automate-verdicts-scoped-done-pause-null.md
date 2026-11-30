# Supervisor Job: /automate's validation verdicts are scoped to the gated item, and a done run carries no park reason

## Environment
- **Project:** ~/orca/workspaces/ai-agent-manager/goldfish
- **CLAUDE.md:** ✓ Found (fresh)
- **Git:** clean (0 files), branch: vikashruhilgit/fix-loomwright-issues-1038
- **GitHub CLI:** ✓ Authenticated
- **Blockers:** 0 | **Warnings:** 0
- **Source requirement:** .supervisor/requirements/2026-11-30-144937-automate-validation-verdicts-and-done-pause-reason-are-scoped-to-their-owner.md
- **Base commit:** da75115ffefe61b72f62b53a4499688f6fb0b9fb

## Feasibility

| # | Check | Verdict | Detail |
|---|-------|---------|--------|
| 1 | Tech Stack Compatibility | GO | bash 3.2-compatible shell + awk + jq, the existing stack of every touched script |
| 2 | Dependency Availability | GO | `changeType` is already in `gh pr view --json headRefOid,files` (verified on gh 2.102.0 against #1036 per the requirement); no new dependency |
| 3 | Architecture Fit | GO | the fix stays inside the one shared Validation reader (`_lanes_validation_rows` → `_lanes_ev_step`) and the driver's existing `pick` / `terminate` steps |
| 4 | Scope vs Supervisor Capability | GO | ~30 files, mostly one-line doc/pin edits; split `context-bound` (>12 files) into two serial subtasks |
| 5 | Hard Blockers | GO | none |

**Overall Verdict:** GO

## Task
**Goal:** The `/automate` READY-park validation gate counts only an evidence-file verdict that belongs to the item being gated, every `## Status: done` exit leaves `- pause_reason: null`, and PICK waits (bounded) instead of parking when the run lock is held for a moment by this run's own merge-watcher closeout.

**Problem Statement:**
An owner running `/automate` over a queue whose items share evidence files, and whose merges race a `--resume`, needs the gate and the run file to describe the item and the run truthfully.
Currently, `loomwright/scripts/automate-lanes.d/evidence.sh` accepts any `Verdict: PASS for Validation <n>` line in any `docs/evidence/*.md` file the PR adds OR changes, so item `orca-claim/02` (#1036) passed on item 01's verdict in a shared file it only MODIFIED (#1038). Separately, `automate-next-step.sh` `ns_terminate`'s done exit never clears `## Current`'s run-level `- pause_reason:`, so a run whose last park was a `run_lock_held` race ends `## Status: done` + `- pause_reason: run_lock_held` (#1043; #1058 is its duplicate) — and that park itself came from PICK parking at once on a lock held for seconds by this run's own closeout (`owner=automate-closeout:<run_id>`).
This lets a fail-CLOSED correctness gate read clean for an item with no live evidence, and makes boards and `/backlog` report finished runs as lock-parked.
Success looks like: the shared-MODIFIED-file repro prints `validation-gate: unrun — V2 …`, and the seeded `termination-queue-resolved` variant ends `## Status: done` + `- pause_reason: null`.

## Acceptance Criteria

**#1038 — the defect (each leg fails on today's code):**
- [ ] AC1: Given a shared evidence file the PR MODIFIED that holds another story's unlabelled `Verdict: PASS for Validation 2` + fenced output and an unrun section for this item, and a PR body with no evidence, when `validation-gate` runs for this item, then it prints `validation-gate: unrun — V2 …`; the text names the file as holding an unlabelled verdict in a file the PR does not add (e.g. `<path>: unlabelled verdict in a file this PR does not add — name the item`) and ends with the labelled-form remedy.
- [ ] AC2: Given the same file with a line `Verdict: PASS for <this item's stem> Validation 2` + fenced output, when the gate runs, then it prints `validation-gate: ok … (V2 in <path>)`; the same holds when the label is the item's repo-relative path, with or without `.md` (and with a leading `./`).
- [ ] AC3: Given a file whose only V2 line is labelled for ANOTHER item (PASS, or FAIL), when the gate runs for this item, then that line neither passes nor fails V2: the gate reads `unrun`, and no `declared FAIL` names that line.
- [ ] AC4: Given a file with no `changeType` in the PR's file list and an unlabelled PASS line, when the gate runs, then that line does not count (fail CLOSED).
- [ ] AC5: Given the MODIFIED-shared-file case, when `lane-readiness` runs, then its V2 row gives the same result and evidence text as `validation-gate` (the one shared reader).

**#1038 — kept behaviour:**
- [ ] AC6: Given an evidence file the PR ADDED with an unlabelled `Verdict: PASS for Validation <n>` + fenced output, when the gate runs, then it prints `ok` exactly as today; every existing EV leg in `07-evidence-files.sh` passes with the gh stub's default `changeType: ADDED`.
- [ ] AC7: Given candidates that declare the same step for this item, when the gate runs, then the worst declared result still wins (FAIL over NOT-RUN over PASS), counting only this item's lines.
- [ ] AC8: Given any NOT-RUN evidence-file result, when its text is printed, then the remedy recommends the labelled form: add `Verdict: PASS for <item-stem> Validation <n>` and the fenced output to the step's docs/evidence/ file in this PR.
- [ ] AC9: Given the rule changed, when the doc surfaces are read, then the labelled form, the ADDED-only rule for unlabelled lines, and the limit (two items in different folders with the same stem share a label) are stated in: the header comments of `evidence.sh`, `readiness.sh` (`_lanes_validation_rows`) and `validation-gate` in `automate-lanes.sh` (and its `lanes_validation_gate` header in `readiness.sh`), the `#:` `validation-gate` row in `automate-helpers.sh`, `skills/automate-loop/modes-and-merge-gate.md`, `skills/automate-loop/per-item-loop.md`, `skills/supervisor-readiness/SKILL.md`'s Evidence rule, `skills/user-story-writing/SKILL.md`'s Running system line, `docs/result-schemas/automate-run.md` and `docs/rationale/automate-loop.md`.

**#1043 — the defect:**
- [ ] AC10: Given a run whose `## Current` holds a run-level `- pause_reason: run_lock_held` and whose Queue is fully resolved, when the driver takes the done exit, then the run file reads `## Status: done` and `- pause_reason: null` (new golden case `termination-done-clears-pause-reason`).
- [ ] AC11: Given PICK's acquire refused with `run_lock_held owner=automate-closeout:<this run_id> …` and the lock freed within the bound, when `--resume` (or `--start pick`) runs, then PICK acquires and continues; no `run_lock_held` park line and no `pause_reason: run_lock_held` is written.

**#1043 — kept behaviour:**
- [ ] AC12: Given the same own-closeout holder still holding the lock past the bound, when PICK runs, then it parks `run_lock_held` exactly as today.
- [ ] AC13: Given a holder that is any other owner (another run's `automate:<id>`, or another run's `automate-closeout:<other id>`), when PICK runs, then it parks at once with no retry: the lock stub records exactly one acquire.
- [ ] AC14: Given the existing `termination-queue-resolved` and `termination-limit-reached` golden cases, when the suites run, then both are byte-unchanged and pass, and the `limit_reached` park still writes `pause_reason: limit_reached`.

**Tests and evidence:**
- [ ] AC15: Each defect AC (AC1–AC5, AC10, AC11) has a regression leg, and each leg has a mutant pin that turns it red when the fix is removed — the rows of `## Pin mutations` below (label matching removed, ADDED-only rule removed, another item's labelled line counted, done-exit reset removed, own-closeout wait removed, wait widened to any holder).
- [ ] AC16: Given the PR head, when the requirement's Validation 2 repro for #1038 is re-run (the scratch `validation-gate` fixture with a MODIFIED shared file), then a committed evidence file `docs/evidence/automate-validation-verdict-scoped-to-item.md` contains the command and its fenced output reading `validation-gate: unrun — V2 …`, with the declared line `Verdict: PASS for 2026-11-30-144937-automate-validation-verdicts-and-done-pause-reason-are-scoped-to-their-owner Validation 2`, and the PR body links to it.
- [ ] AC17: Given the PR head, when the requirement's Validation 2 repro for #1043 is re-run (`termination-queue-resolved` seeded with `run_lock_held`), then a committed evidence file `docs/evidence/automate-done-clears-pause-reason.md` contains the command and its fenced output showing `- pause_reason: null` in the done run file, with the same labelled declared line, and the PR body links to it.
- [ ] AC18: `bash scripts/ci-local.sh --affected` passes, including `test-automate-lanes.sh`, `test-automate-next-step.sh`, `test-automate-golden.sh`, `test-automate-helpers-dispatch.sh`, `test-pr-body-evidence-seam.sh`, `test-requirement-shape.sh`, `check-token-budget.sh`, `check-prompt-history-refs.sh` and `test-citation-drift.sh`; each PR-scoped subtask adds one `changelog.d/` fragment and never bumps the version.

## Scope widening
- docs/evidence/automate-done-clears-pause-reason.md
- docs/evidence/automate-validation-verdict-scoped-to-item.md
- loomwright/scripts/fixtures/automate-golden/gate-validation-gate-unrun-escalated/**
- loomwright/scripts/fixtures/automate-golden/gate-validation-waive/**
- loomwright/scripts/fixtures/automate-helpers-help/hdr-lanes.golden
- loomwright/scripts/test-automate-lanes.d/05-timeline-and-gate.sh
- loomwright/scripts/test-pr-body-evidence-seam.sh
- accepted: LP-SCOPE 2026-11-30

## Touched-file invariants

> Grounded at base `da75115ffefe61b72f62b53a4499688f6fb0b9fb`. Every worker re-checks the entries for the files in its lanes before hand-back.

- **`loomwright/scripts/automate-lanes.d/evidence.sh`** — keep: the one read of the changed-file list — reuse the SAME call `"$LANES_GH" pr view "$pr" --json headRefOid,files` (the `changeType` comes from its `.files[]`, never a new gh call); every gh call stays through `$LANES_GH` with `</dev/null`; `_lanes_ev_load` "Always returns 0; a failure is a `closed` state"; the fail-CLOSED `# ev-closed: unreadable list` guard, `# ev-filter: changed-only` filter, `# ev-read: content` read and `fscan=0   # ev-exempt: declared verdict outranks output words` lines (EV13a–d pin them by those exact tags); the PASS prefix `_LANES_EV_PASS="declared PASS with fenced output in "` (validation-gate's `ok (V<n> in <path>)` strips it); texts "hold no tab, `|` or newline"; a `Verdict:` line inside a fence is output, never a declaration; worst-wins `FAIL over NOT-RUN over PASS`. reuse: the existing awk parser `_lanes_ev_parse` (extend its regex to the labelled form; carry the label and the file's changeType as extra TSV columns) — no second parser. mirror: the only caller `evr="$(_lanes_ev_step "$evdir" "$pr" "$n")"` in `readiness.sh` — a new item argument is added on both sides in the same change. pinned by: `loomwright/scripts/test-automate-lanes.d/07-evidence-files.sh` (`EVFIX=`, `ev_mut`, the stub's `*"--json headRefOid,files")` arm).
- **`loomwright/scripts/automate-lanes.d/readiness.sh`** — keep: `_lanes_validation_rows <item_file> <body_file> <gh_ok> [<pr>] [<evdir>]` stays THE one reader shared by `lane-readiness` and `validation-gate` ("af36-remainder/01: no second parser"); an unreadable body (`gh_ok` 0) is never looked up; a duplicate-number row is never looked up; without `<evdir>` no file is read and no gh call is made. reuse: `$itemf` already in scope — derive the item stem from it (basename, `.md` stripped) and pass it to `_lanes_ev_step`. pinned by: `07-evidence-files.sh` EV13e/EV13g and `05-timeline-and-gate.sh`'s remedy `printf '; evidence files unreadable: %s — add`.
- **`loomwright/scripts/automate-lanes.sh`** — keep: the dispatch arm `validation-gate) lanes_validation_gate "$@" ;;`; only the header comment that states the declared-line rule (`declared \`Verdict:\` line in a docs/evidence/*.md file the PR`) changes.
- **`loomwright/scripts/automate-helpers.sh`** — keep: the `#:  validation-gate  <runfile> <item> <pr_url> [--waive <n> --words <text>]` row shape (one line, `#:` prefix); mirror: `loomwright/scripts/fixtures/automate-helpers-help/hdr-lanes.golden` holds that row verbatim and is compared by `test-automate-helpers-dispatch.sh` (segment `hdr-lanes`) — regenerate the golden from the new row in the same change.
- **`loomwright/scripts/automate-next-step.sh`** — keep: `ns_lock_window() { # acquire, retried 3 times — 0 when held` unchanged (post-release windows); the retry pause seam `sleep "${NEXT_STEP_LOCK_RETRY_SECONDS:-5}"` (tests export `NEXT_STEP_LOCK_RETRY_SECONDS=0`); PICK's park line `ns_run_park pick run_lock_held` and its "nothing else touched, nothing released (it is not ours)" rule for every holder other than this run's own closeout; the run-level current-set form `ns_call_writer current-set "$RF" --pause-reason limit_reached` (reuse it for the done reset as `ns_call_writer current-set "$RF" --pause-reason null`); the done exit's order `ns_status done || return 1` → trail-pr `--reason done` → `process registry:` → `sweep (dry run):` → `trail-pr --settle` → `ns_release` (the reset goes directly after `ns_status done`, before the trail push, so the pushed run file already reads null); the `--resume` probe's case arms `"run_lock_held owner=automate:$RUN_ID "*)` are NOT the PICK acquire and stay unchanged; the header's `NEXT_STEP_LOCK_RETRY_SECONDS` row and the `pick` row are updated to state the PICK-time bound. pinned by: `test-automate-next-step.sh` `REQUIRED_CASES=` and its golden parity leg G, `09-mutants-tail.sh` / `10-mutants-pick-fresh.sh` `build_mutant` anchors.
- **`loomwright/scripts/fixtures/automate-golden/MAP.tsv`** — keep: unit ids are extracted LIVE from the prose (`FAIL: unmapped unit` / `stale map row`); a case with no unit row is listed in the `# Cases with no unit row` comment (where `termination-queue-resolved,` already sits) — register the new case there (or as a row if `test-automate-golden.sh` requires it).
- **`loomwright/scripts/test-automate-lanes.d/07-evidence-files.sh` / `05-timeline-and-gate.sh`, `loomwright/scripts/test-pr-body-evidence-seam.sh`, the `gate-validation-waive` and `gate-validation-gate-unrun-escalated` golden `expected.out` / `expected.md`** — pinned remedy text (`EVFIX=`, the `05` printf, `VERDICT='Verdict: PASS for Validation <n>'` asserted on exactly one line of each authoring skill) moves to the new remedy / labelled form in the same change; the seam test's PART 7 mutants keep deleting "the declared verdict line" from both skills.
- **`loomwright/scripts/test-automate-next-step.sh`, `loomwright/scripts/test-automate-next-step.d/04-pick-resume.sh`, `09-mutants-tail.sh`, `10-mutants-pick-fresh.sh`** (shared invariants) — keep: the suite exports `export NEXT_STEP_LOCK_RETRY_SECONDS=0` (new PICK legs rely on it — no real sleeps); the `REQUIRED_CASES="escalated-park park-first-ready-park` list asserts every required case present; golden parity leg G compares only the run file; parts re-exec through the suite (`exec "${BASH:-bash}" … --part`); every mutant is built with `build_mutant` and gated (anchor found once, non-empty, differs, `bash -n`) and reported `ok "M…"` / `no "M…"`; lock stubs go through the `NEXT_STEP_LOCK_CMD` seam (the existing `racelock` / `lockno` stub pattern), recording each acquire so AC13 can count exactly one.
- **`loomwright/scripts/test-automate-lanes.sh`** — keep: it sources the parts and owns `$T`/`tal_pgrep` (`run via test-automate-lanes.sh, never standalone`); only its header comment naming `Verdict: PASS for Validation <n>` changes.
- **`loomwright/skills/user-story-writing/SKILL.md`** — keep: the phrase `with its declared verdict line` stays on exactly one line, the `## Validation` template's Running system entry beside `docs/evidence/<slug>.md` — pinned by `loomwright/scripts/test-requirement-shape.sh` (`VERDICT_PH='with its declared verdict line'`, leg S6); reword around it to name the labelled form, never drop it.
- **All prompt surfaces (skills/, docs/)** — keep: no issue-number history refs (`check-prompt-history-refs.sh` baseline may only go down); skill sizes stay within `loomwright/docs/prompt-token-budgets.json` (replace wording rather than add); no bare `file:N` citations (`test-citation-drift.sh`).

## Closed enumerations touched

> Sibling grep at base `da75115ffefe61b72f62b53a4499688f6fb0b9fb`: `grep -rnF 'termination-limit-reached' --exclude=CHANGELOG.md loomwright/` (fixture dir excluded) → 4 hits in 2 files.

- **`termination-done-clears-pause-reason`** (sibling: `termination-limit-reached`) — must be named in:
  - `loomwright/scripts/test-automate-next-step.sh` — the `REQUIRED_CASES=` list (`check-off-progress termination-limit-reached termination-queue-resolved`) — extend.
  - `loomwright/scripts/fixtures/automate-golden/MAP.tsv` — unit row `per-item-loop.md|Termination (two exits)	termination-limit-reached`, or the `# Cases with no unit row` comment list — extend (one of the two, whichever `test-automate-golden.sh` accepts).
  - `loomwright/scripts/test-automate-next-step.sh` — `leg_bigcount`'s `new_scratch "$FIX/termination-limit-reached"` — no change: a leg's own fixture, not a list of cases.

## Pin mutations

| Pin | Mutation (one line, applied to the code the pin protects) |
|-----|-------------------------------------------------------------|
| `loomwright/scripts/test-automate-lanes.d/07-evidence-files.sh` — new labelled-PASS leg (AC2, stem / path / path.md labels) | delete `# ev-label: item match` in `loomwright/scripts/automate-lanes.d/evidence.sh` |
| `loomwright/scripts/test-automate-lanes.d/07-evidence-files.sh` — new MODIFIED-shared-file leg (AC1) and missing-changeType leg (AC4) | delete `# ev-added: unlabelled only in an ADDED file` in `loomwright/scripts/automate-lanes.d/evidence.sh` |
| `loomwright/scripts/test-automate-lanes.d/07-evidence-files.sh` — new other-item-label leg (AC3, PASS and FAIL) | delete `# ev-other: another item's line ignored` in `loomwright/scripts/automate-lanes.d/evidence.sh` |
| `loomwright/scripts/test-automate-next-step.sh` — golden case `termination-done-clears-pause-reason` (AC10) | delete `# ns-done: pause_reason reset` in `loomwright/scripts/automate-next-step.sh` |
| `loomwright/scripts/test-automate-next-step.d/04-pick-resume.sh` — new own-closeout-freed leg (AC11) | delete `# ns-pick: own-closeout wait` in `loomwright/scripts/automate-next-step.sh` |
| `loomwright/scripts/test-automate-next-step.d/04-pick-resume.sh` — new other-holder one-acquire leg (AC13) | flip `"run_lock_held owner=automate-closeout:$RUN_ID "*` → `"run_lock_held owner="*` in `loomwright/scripts/automate-next-step.sh` |
| `loomwright/scripts/test-automate-lanes.d/07-evidence-files.sh` — changed `EVFIX=` remedy needle (and the `05-timeline-and-gate.sh` remedy printf, the `gate-validation-waive` / `gate-validation-gate-unrun-escalated` golden outputs, which print the same remedy) | revert `_lanes_ev_step`'s `fix=` remedy line in `loomwright/scripts/automate-lanes.d/evidence.sh` to today's unlabelled ``add `Verdict: PASS for Validation $n` `` text (the stem is substituted at run time, so this row is reviewer-applied, not a fixed-literal flip) — every one of these pins turns red |
| `loomwright/scripts/test-pr-body-evidence-seam.sh` — changed `VERDICT=` needle (labelled form, one line per skill) | flip `for <item-stem> Validation <n>` → `for Validation <n>` in `loomwright/skills/supervisor-readiness/SKILL.md` |
| `loomwright/scripts/test-automate-helpers-dispatch.sh` — `hdr-lanes` segment vs `hdr-lanes.golden` (changed `validation-gate` row) | flip `for <item-stem> Validation` → `for Validation` in the `#:  validation-gate` row of `loomwright/scripts/automate-helpers.sh` |

Each row is also run in-suite as a mutant leg: rows 1–3 as new `EV13` legs (`ev_mut` / `ev_red`) in `07-evidence-files.sh`; row 4 in `09-mutants-tail.sh`; rows 5–6 in `10-mutants-pick-fresh.sh` (`build_mutant`, each gated: anchor found once, non-empty, differs, `bash -n`). The tag comments named in the Mutation cells are added by the implementation on the ONE line whose deletion removes that behaviour (the existing `# ev-read: content` convention); the `case` arm in row 6 is the one literal the PICK wait matches on. Rows 7–9 are CHANGED pins (their needles move to the labelled form); they are not new in-suite mutant legs. For rows 8–9 the new text must contain the literal `for <item-stem> Validation <n>` (the skill's Evidence rule, the `#:` help row) so the flip applies.

## Subtask Structure

| # | Title | Acceptance Criteria Subset | Est. Files (modify/create) | Skills | Status |
|---|-------|---------------------------|---------------------------|--------|--------|
| 1 | Item-scoped evidence verdicts in the shared Validation reader + its docs and pins | AC1–AC9 (except per-item-loop.md), AC15 rows 1–3, AC16, AC18 | 17 modify, 2 create | `skills/unit-testing/SKILL.md` | LAUNCHABLE |
| 2 | Done exit clears pause_reason; PICK waits for this run's own closeout; per-item-loop.md prose for both changes | AC9 (per-item-loop.md), AC10–AC14, AC15 rows 4–6, AC17, AC18 | 8 modify, 10 create | `skills/unit-testing/SKILL.md` | BLOCKED (by #1) |

**File Impact Map**

| Group | Files to Modify (lines at base) | Files to Create | Confidence |
|-------|----------------|-----------------|------------|
| evidence reader (#1) | `loomwright/scripts/automate-lanes.d/evidence.sh` (119), `loomwright/scripts/automate-lanes.d/readiness.sh` (623 — header comments + the one `_lanes_ev_step` call line only; the single authority for the shared reader, no new responsibility lands here), `loomwright/scripts/automate-lanes.sh` (440), `loomwright/scripts/automate-helpers.sh` (1291 — one `#:` help row only) | — | HIGH |
| evidence tests + pinned text (#1) | `loomwright/scripts/test-automate-lanes.d/07-evidence-files.sh` (246), `loomwright/scripts/test-automate-lanes.d/05-timeline-and-gate.sh` (650 — the one remedy `printf` line only), `loomwright/scripts/test-automate-lanes.sh` (300 — header comment), `loomwright/scripts/test-pr-body-evidence-seam.sh` (326), `loomwright/scripts/fixtures/automate-helpers-help/hdr-lanes.golden` (25), `loomwright/scripts/fixtures/automate-golden/gate-validation-waive/expected.out` (11), `loomwright/scripts/fixtures/automate-golden/gate-validation-gate-unrun-escalated/expected.out` (22), `loomwright/scripts/fixtures/automate-golden/gate-validation-gate-unrun-escalated/expected.md` (26) | — | HIGH |
| evidence docs (#1) | `loomwright/skills/automate-loop/modes-and-merge-gate.md` (61), `loomwright/skills/supervisor-readiness/SKILL.md` (567 — one sentence of the Evidence rule; the rule's single home), `loomwright/skills/user-story-writing/SKILL.md` (337), `loomwright/docs/result-schemas/automate-run.md` (167), `loomwright/docs/rationale/automate-loop.md` (215) | `changelog.d/automate-validation-verdict-scoped-to-item.md`, `docs/evidence/automate-validation-verdict-scoped-to-item.md` | HIGH |
| driver (#2) | `loomwright/scripts/automate-next-step.sh` (4365 — two small edits inside the existing `ns_pick` and `ns_terminate` steps, which are the single home of PICK and termination; no new module), `loomwright/skills/automate-loop/run-file.md` (86), `loomwright/skills/automate-loop/per-item-loop.md` (125) | — | HIGH |
| driver tests (#2) | `loomwright/scripts/test-automate-next-step.sh` (2961 — the `REQUIRED_CASES=` list only), `loomwright/scripts/test-automate-next-step.d/04-pick-resume.sh` (215), `loomwright/scripts/test-automate-next-step.d/09-mutants-tail.sh` (191), `loomwright/scripts/test-automate-next-step.d/10-mutants-pick-fresh.sh` (124), `loomwright/scripts/fixtures/automate-golden/MAP.tsv` (88) | `loomwright/scripts/fixtures/automate-golden/termination-done-clears-pause-reason/` (copied from `termination-queue-resolved`: `input.md` seeded `- pause_reason: run_lock_held`, `expected.md`, `expected.out`, `steps` with the added `current-set "$RF" --pause-reason null` step, `next-step.results`, `gh.stub`, `setup`, `source`), `changelog.d/automate-done-clears-pause-reason.md`, `docs/evidence/automate-done-clears-pause-reason.md` | HIGH |

Module layout: every new responsibility has one home — the labelled-verdict rule in `evidence.sh` (119 lines; the reader's own module), the done reset and the PICK wait inside the driver's existing `ns_terminate` / `ns_pick` steps (the one place each behaviour lives), the new legs in the existing part files the requirement names (none reaches 500 lines). No helper is copied: the PICK retry reuses `NEXT_STEP_LOCK_RETRY_SECONDS` and `ns_lock_capture`.

**Bound (fixed here so both subtasks document the same value):** PICK retries the acquire up to 12 times, pausing `NEXT_STEP_LOCK_RETRY_SECONDS` (default 5 s) between tries — at most ~60 s — only while the refusal is exactly `run_lock_held owner=automate-closeout:<this run_id> …`; it re-reads the refusal on each try and parks at once as soon as the holder is anyone else. Subtask 2 states this in the driver header and in `per-item-loop.md`'s PICK-time run-lock paragraph.

**Item label rule (fixed here so code and docs agree):** `Verdict: <PASS|FAIL|NOT-RUN> for <item> Validation <n>` — column 0, outside any fence, `<item>` one token; it names the gated item when its basename, after a leading `./` and a trailing `.md` are stripped, equals the item file's stem. A line labelled for another item is ignored completely. An unlabelled line counts only in a file whose `changeType` is `ADDED`; in a `MODIFIED`/`RENAMED`/other or missing `changeType` file it declares nothing, and the step's NOT-RUN text says `<path>: unlabelled verdict in a file this PR does not add — name the item`. Limit: two items in different folders with the same stem share a label.

### Subtask Contracts

```yaml
# Subtask 1
provides:
  - {kind: "symbol", path: "loomwright/scripts/automate-lanes.d/evidence.sh", name: "# ev-label: item match"}
  - {kind: "symbol", path: "loomwright/scripts/automate-lanes.d/evidence.sh", name: "# ev-added: unlabelled only in an ADDED file"}
  - {kind: "symbol", path: "loomwright/scripts/automate-lanes.d/evidence.sh", name: "# ev-other: another item's line ignored"}
  - {kind: "symbol", path: "loomwright/scripts/automate-lanes.d/evidence.sh", name: "unlabelled verdict in a file this PR does not add"}
  - {kind: "symbol", path: "loomwright/skills/supervisor-readiness/SKILL.md", name: "for <item-stem> Validation <n>"}
  - {kind: "file", path: "changelog.d/automate-validation-verdict-scoped-to-item.md"}
  - {kind: "file", path: "docs/evidence/automate-validation-verdict-scoped-to-item.md"}
requires: []
lanes:
  - "loomwright/scripts/automate-lanes.d/evidence.sh"
  - "loomwright/scripts/automate-lanes.d/readiness.sh"
  - "loomwright/scripts/automate-lanes.sh"
  - "loomwright/scripts/automate-helpers.sh"
  - "loomwright/scripts/test-automate-lanes.sh"
  - "loomwright/scripts/test-automate-lanes.d/07-evidence-files.sh"
  - "loomwright/scripts/test-automate-lanes.d/05-timeline-and-gate.sh"
  - "loomwright/scripts/test-pr-body-evidence-seam.sh"
  - "loomwright/scripts/fixtures/automate-helpers-help/hdr-lanes.golden"
  - "loomwright/scripts/fixtures/automate-golden/gate-validation-waive/**"
  - "loomwright/scripts/fixtures/automate-golden/gate-validation-gate-unrun-escalated/**"
  - "loomwright/skills/automate-loop/modes-and-merge-gate.md"
  - "loomwright/skills/supervisor-readiness/SKILL.md"
  - "loomwright/skills/user-story-writing/SKILL.md"
  - "loomwright/docs/result-schemas/automate-run.md"
  - "loomwright/docs/rationale/automate-loop.md"
  - "changelog.d/automate-validation-verdict-scoped-to-item.md"
  - "docs/evidence/automate-validation-verdict-scoped-to-item.md"
external_requires:
  - "gh pr view --json files returns a per-file changeType (ADDED / MODIFIED / ...)"

# Subtask 2
provides:
  - {kind: "symbol", path: "loomwright/scripts/automate-next-step.sh", name: "# ns-done: pause_reason reset"}
  - {kind: "symbol", path: "loomwright/scripts/automate-next-step.sh", name: "# ns-pick: own-closeout wait"}
  - {kind: "file", path: "loomwright/scripts/fixtures/automate-golden/termination-done-clears-pause-reason/expected.md"}
  - {kind: "file", path: "loomwright/scripts/fixtures/automate-golden/termination-done-clears-pause-reason/next-step.results"}
  - {kind: "file", path: "loomwright/scripts/fixtures/automate-golden/termination-done-clears-pause-reason/steps"}
  - {kind: "symbol", path: "loomwright/scripts/fixtures/automate-golden/MAP.tsv", name: "termination-done-clears-pause-reason"}
  - {kind: "symbol", path: "loomwright/scripts/test-automate-next-step.sh", name: "termination-done-clears-pause-reason"}
  - {kind: "file", path: "changelog.d/automate-done-clears-pause-reason.md"}
  - {kind: "file", path: "docs/evidence/automate-done-clears-pause-reason.md"}
requires:
  - {from: "1", kind: "symbol", path: "loomwright/scripts/automate-lanes.d/evidence.sh", name: "unlabelled verdict in a file this PR does not add"}
lanes:
  - "loomwright/scripts/automate-next-step.sh"
  - "loomwright/scripts/test-automate-next-step.sh"
  - "loomwright/scripts/test-automate-next-step.d/04-pick-resume.sh"
  - "loomwright/scripts/test-automate-next-step.d/09-mutants-tail.sh"
  - "loomwright/scripts/test-automate-next-step.d/10-mutants-pick-fresh.sh"
  - "loomwright/scripts/fixtures/automate-golden/MAP.tsv"
  - "loomwright/scripts/fixtures/automate-golden/termination-done-clears-pause-reason/**"
  - "loomwright/skills/automate-loop/run-file.md"
  - "loomwright/skills/automate-loop/per-item-loop.md"
  - "changelog.d/automate-done-clears-pause-reason.md"
  - "docs/evidence/automate-done-clears-pause-reason.md"
external_requires: []
```

Subtask 2 also updates `per-item-loop.md`'s evidence-rule sentences (the RECONCILE re-check paragraph and every `fenced output to the step` remedy there) to the rule Subtask 1 shipped — it reads the final text from Subtask 1's `evidence.sh` header, which is why it is BLOCKED by #1. Subtask 2 adds a `current-set (done exit)` row to `run-file.md`'s current-set call table: `ns_terminate`'s `## Status: done` exit | `current-set <rf> --pause-reason null` (run-level form).

## Parallelism Analysis

### Dependency Graph
```
Subtask 2 ──→ Subtask 1
```

### File Overlap Matrix
None — the lanes are disjoint (`per-item-loop.md` is owned by Subtask 2 alone).

### Batch Plan
- **Batch 1:** Subtask 1
- **Batch 2:** Subtask 2 (after Subtask 1 — `requires` the item-label rule text)
- **Recommended workers:** 1 at a time
- **Estimated batches:** 2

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

## Skill References

| Subtask | Skills |
|---------|--------|
| 1 | `skills/unit-testing/SKILL.md` |
| 2 | `skills/unit-testing/SKILL.md` |

## Risk Assessment

| Risk | Impact | Mitigation |
|------|--------|------------|
| A later PR for the SAME item that modifies an existing evidence file now needs a labelled line | MEDIUM | the remedy text names the labelled form; the gate fails CLOSED (`unrun`), never open |
| A hung closeout delays a `--resume` PICK by up to the bound (~60 s) | LOW | the bound is finite and falls back to today's `run_lock_held` park |
| The remedy-text change breaks pinned outputs outside the requirement's Touches (`05-timeline-and-gate.sh`, `test-pr-body-evidence-seam.sh`, `hdr-lanes.golden`, the two `gate-validation-*` golden cases) | MEDIUM | all listed in the File Impact Map and Subtask 1's lanes; run `test-automate-golden.sh`, `test-automate-helpers-dispatch.sh` and `test-pr-body-evidence-seam.sh` before hand-back |
| Skill edits push `supervisor-readiness` / `user-story-writing` / `automate-loop` past their declared token budgets | MEDIUM | replace the existing sentence rather than add one; run `check-token-budget.sh`; if a budget still trips, surface it (the budgets file is outside this brief's lanes) |
| An issue number or story history slips into a prompt surface | LOW | `check-prompt-history-refs.sh` gates it; keep history in the changelog fragment |
| The done-exit `current-set` changes the done exit's helper-call transcript that a spy leg or golden replay pins | LOW | `termination-queue-resolved` input is already `pause_reason: null` (byte-identical result); run the full `test-automate-next-step.sh` and `test-automate-golden.sh` |
| A same-stem collision across folders (two items `01-x.md`) shares a label | LOW | documented limit; item stems are unique in practice |

## Configuration
- **Workers:** 1
- **Mode:** sequential
- **Estimated batches:** 2
- **Base Branch:** main
- **Split reason:** context-bound

## Handoff
```
/supervisor job: .supervisor/jobs/pending/2026-11-30-automate-verdicts-scoped-done-pause-null.md
```

## Outcome
- **Status:** completed
- **Completed:** 2026-11-30T17:45:38Z
- **PR:** https://github.com/vikashruhilgit/loomwright/pull/1061
- **Branch:** feature/automate-verdicts-scoped-done-pause-null
- **Files changed:** 37
- **Heal loop ran:** true
- **Heal decision:** PASS
- **Heal iterations:** 2
- **Red team advisory:** disabled
- **Until-mergeable dispatched:** false
- **Test guard:** armed
- **Summary:** Validation gate counts only evidence-file verdicts labelled for the gated item (or unlabelled in a PR-ADDED file); a labelled line needs its own following fence (groups split on label change, end at any column-0 Verdict line). Done exit writes pause_reason null before the trail push; PICK waits up to 12 retries only for this run's own closeout. Phase 4.5: 3 reviews, 2 fix rounds (a7e2324, 1d1d567) for MEDIUM fence-borrowing findings; round 3 PASS clean. Dismissed: loop-inventory AL-244/AL-293 drift (MEDIUM). Ground truth 2/2 pass; rules_check none; rules_audit clean; risk high (advisory). Drain dispatch suppressed by /automate auto_review:false toggle.

## Not verified
- **a real /automate READY park on a live PR reading a shared evidence file** — only stubbed-gh fixtures and golden replays ran; real gh changeType read once, read-only, on PR 1036 (subtask 1)
- **loomwright/docs/loop-inventory/automate-loop.md AL-244 / AL-293 restated rows** — outside Subtask 2's lanes; they still say PICK parks immediately and omit the done-exit null reset (subtask 2)
- **real run-lock.sh racing a live merge-watcher closeout at PICK** — legs use a NEXT_STEP_LOCK_CMD stub; no live watcher run (subtask 2)
