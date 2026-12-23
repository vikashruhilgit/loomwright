# Supervisor Job: Replay eval scores merge verdicts against a sharper post-merge label

## Environment
- **Project:** ~/studio-work/loomwright-lanes/automate-2026-12-17-202218/L24
- **CLAUDE.md:** ✓ Found (fresh)
- **Git:** clean (0 files), branch: main
- **GitHub CLI:** ✓ Authenticated
- **Blockers:** 0 | **Warnings:** 0
- **Source requirement:** .supervisor/requirements/archive-approved/13-replay-eval-scores-merge-verdicts-against-a-sharper-post-merge-label.md
- **Base commit:** f7e5557a70717c2167cbd8e34856ab26a039e878

## Feasibility

| # | Check | Verdict | Detail |
|---|-------|---------|--------|
| 1 | Tech Stack Compatibility | GO | bash 3.2-safe scripts + `jq` + `git`, the stack every `loomwright/scripts/*.sh` uses |
| 2 | Dependency Availability | GO | No new dependency. Story 12 is merged on the base (`f7e5557a`, #1283): `automate-helpers.sh merge-verdict <url> --replay --root <checkout>` exists with `replay_conclusion` / `replay_reason` / `replay_class` |
| 3 | Architecture Fit | GO | Advisory, local, fail-safe, always exit 0, alongside `build-loop-evidence.sh` (untouched), recording like `run-eval.sh`, scratch clone like `lens-run.sh` |
| 4 | Scope vs Supervisor Capability | CAUTION | Estimate ~1,550 changed lines (label ~350, label suite ~500, eval ~350, eval suite ~500, schema doc + evidence + index + fragment ~150), past the 800-line `context-bound` predicate (10 unique files, so the 12-file predicate does not fire): split into 2 sequential subtasks |
| 5 | Hard Blockers | GO | None. One file outside Touches is needed: `loomwright/capabilities.json` is generated from the `RESULT_SCHEMAS.md` index and CI runs `build-capabilities.sh --check` (recorded in `## Scope widening`) |

**Overall Verdict:** CAUTION

## Task
**Goal:** Add a post-merge outcome label that only marks a PR bad when a later commit reverts it, names it, or fixes a line it introduced (`outcome-label.sh`), and one local, read-only command (`replay-eval.sh`) that replays past merged PRs through `merge-verdict --replay`, labels each with that label and scores the gate's verdicts with a confusion matrix, coverage, a per-PR cache and a trend file.

**Problem Statement:**
The owner (Vikash) needs to measure how far to trust the trusted-merge gate, because no instrument scores it today.
Currently, the only post-merge label (`build-loop-evidence.sh` `durable_check()`) is file-level and clusters on hot shared files (49 of 57 runs "not durable"; one release commit marks 7 runs), and its matcher is frozen for the SPIKE verdicts. Reverts of merged PRs are close to zero. This means a gate score against it would mean nothing.
Success looks like a label that separates PRs (recorded beside the old rate in a committed evidence doc) and one local command that prints a confusion matrix with coverage, never leaves the machine and never runs in CI.

## Design decisions
- decision: where the sharp post-merge label lives (T2: CREATE `loomwright/scripts/outcome-label.sh`)
  chosen: a new sourceable library + CLI `outcome-label.sh` (git-only, line-level `git blame` at the follow-up's parent, data ignore list in `loomwright/docs/outcome-label-ignore.json`)
  rejected: change `build-loop-evidence.sh` `durable_check()` — fails blast radius and reversibility: its header freezes the matcher ("Matching behavior is deliberately FROZEN (the published SPIKE verdicts rest on it)") and `/insights` renders from it; the requirement's non-goals forbid touching it
  rejected: a subcommand inside `automate-helpers.sh` — fails blast radius: that file is 1998 lines, is the gate itself, and its content hash is part of the replay cache key, so a labeler there would invalidate every cached verdict on each label edit
  evidence: `grep -n "FROZEN" loomwright/scripts/build-loop-evidence.sh` → the durable_check caveat; `wc -l loomwright/scripts/automate-helpers.sh` → 1998; `grep -rn "git blame\|This reverts commit" loomwright/scripts` → three partial precedents, none sourceable as a labeler: `automate-dismissed.sh` runs `git blame` at a head sha to test whether a cited line came from a commit not in the base (line attribution only; it resolves no landing and no window, so the new blame step mirrors its idiom rather than calling it); `build-reviewer-replay-case.sh` `reverted()` matches `This reverts commit $1|^Revert .*#$2([^0-9]|$)` (the new revert and `#N` rules keep the same `([^0-9]|$)` boundary so the two detectors agree), and `build-loop-evidence.sh` `find_landing()` resolves `(#N)` / `Merge pull request #N` but lets the newest claim win, which contradicts the required `ambiguous_landing`
  revisit when: the owner decides to switch `build-loop-evidence.sh` to the new labeler (a separate item that changes `/insights` numbers)
  status: confirmed
- decision: where the replay eval lives (T2: CREATE `loomwright/scripts/replay-eval.sh`)
  chosen: a new standalone script that reuses existing pieces only: `merge-verdict --replay` for every verdict, `outcome-label.sh` (sourced) for every label, `resolve-base-branch.sh` for the base, the `run-eval.sh` best-effort/`--no-record` recording convention, and the `lens-run.sh` independent-sandbox idiom (`git init` + `remote add origin file://…` + `fetch`, never `git worktree add`)
  rejected: extend `run-eval.sh` — fails blast radius and test cost: it scores fixture tasks under `scripts/eval-corpus/` with its own `EVAL_RESULT` shape and determinism invariant; a gh-reading, clone-making mode would break both
  rejected: evaluate conditions in the eval itself — fails reversibility: a second copy of gate logic drifts from the gate; the requirement's "one gate, one labeler" grep checks forbid it
  evidence: `loomwright/scripts/run-eval.sh` header (`Usage:  run-eval.sh [--no-record] [--project <dir>]`, results to `.supervisor/eval/results.jsonl`); `loomwright/scripts/adapters/providers/lens-run.sh` ("Use an INDEPENDENT sandbox repo, never `git worktree add`")
  revisit when: a second scored verdict kind (Phase 4.5 `heal_decision`) needs the same select/replay/score loop
  status: confirmed

## Acceptance Criteria

Carried forward verbatim from the source requirement (numbered for reference). Every case builds a fixture git repo in the test's temp dir (squash and true-merge landings, revert and fix commits, controlled `GIT_COMMITTER_DATE`, a fixed `--now`). Part 2 adds a stub `gh` that serves fixture PR JSON and logs argv, and a stub `merge-verdict` reached through the script's documented helper-path override. No network (`check-test-hermetic.sh`).

**Part 1: label (Test: `loomwright/scripts/test-outcome-label.sh`)**
- [ ] **AC1 Hot commit no longer clusters:** seven fixture PRs each add lines to their own file plus a `CHANGELOG.md` and a `plugin.json` line. One later `fix(…)` commit inside the window edits all seven files (on lines none of them introduced) plus `CHANGELOG.md` and `plugin.json`. All seven are `stayed`, and `--summary` shows no `evidence_sha` cluster.
- [ ] **AC2 Own line fixed:** a `fix:` commit inside the window that modifies one line a PR introduced gives `follow_up_fix`, `by: line_overlap`, with `evidence_sha` naming the commit. This holds for a squash landing and for a true-merge landing whose line came from a branch commit.
- [ ] **AC3 Hot file ignored:** a `fix:` commit that only rewrites the PR's own `CHANGELOG.md` / `changelog.d/<x>.md` / `plugin.json` lines gives `stayed`.
- [ ] **AC4 Names the PR:** a `fix:` commit naming `#7` that touches unrelated files gives `follow_up_fix`, `by: names_pr` for PR 7. The same subject naming `#70` does not label PR 7, and a non-fix subject naming `#7` does not label it.
- [ ] **AC5 Revert is strongest:** a `This reverts commit <landing sha>` commit 3 days after landing gives `reverted` even when a qualifying fix also exists. A revert of an in-branch version-bump commit (not the landing) gives no `reverted`.
- [ ] **AC6 Window:** with no bad commit and `--now` inside the window, the label is `pending`. After the window it is `stayed`. A qualifying fix inside a still-open window gives `follow_up_fix`.
- [ ] **AC7 Rename survives:** the PR's file is renamed after landing, then a `fix:` edits a line the PR wrote, giving `follow_up_fix`.
- [ ] **AC8 Unknown, never guessed:** two first-parent commits claiming `#9` (no `--merge-sha`) give `unknown/ambiguous_landing`. No claim gives `landing_not_found`. A shallow clone gives `shallow_history`. A `--merge-sha` that is not on the base's first-parent history gives `landing_not_on_base`.
- [ ] **AC9 The list is data, and a bad list fails toward unknown:** adding a path to a copy of the ignore file (through the documented override) stops that path's overlap from counting. A missing, empty-object or malformed ignore file makes every PR `unknown/ignore_list_unreadable`, never an empty list read as "nothing hot".
- [ ] **AC10 Output safety:** a subject or path holding a backtick, `"`, `-->` or a newline still yields one valid JSON line per PR.
- [ ] **AC11 Mutants each fail a case:** (a) file-level overlap in place of line overlap, (b) the ignore list skipped, (c) precedence with `follow_up_fix` before `reverted`, (d) `#N` matched as a prefix.
- [ ] **AC12 Old label untouched:** `loomwright/scripts/build-loop-evidence.sh` is byte-identical to main, and `test-build-loop-evidence.sh` passes unchanged. Test: `test-outcome-label.sh` (a `git diff --exit-code` guard) and `test-build-loop-evidence.sh`.

**Part 2: eval (Test: `loomwright/scripts/test-replay-eval.sh`)**
- [ ] **AC13 Matrix:** take four PRs past the window, labelled `reverted`, `follow_up_fix`, `stayed`, `stayed`, with stub conclusions `would_block`, `would_pass`, `would_block`, `would_pass`. The result is `tp 1, fn 1, fp 1, tn 1`, precision `"1/2"`, recall `"1/2"`, and `REPLAY_EVAL_RESULT` parses with `jq`, with every key listed in `replay-eval-result.md` (the test reads the field list from the doc).
- [ ] **AC14 Coverage, never cells:** a stub `unscorable` (reason `pr_state_unreadable`), a `pending` PR, an `unknown` PR and an `other_base` PR each appear only in coverage, with their reason counts. The `sha_fixed` / `not_replayable` totals equal the stub output's counts.
- [ ] **AC15 `n/a`:** with no `would_block`, precision is `"n/a"`, never `0` or `1`.
- [ ] **AC16 History:** a run appends exactly one trend line and one cache record per replayed PR. A second run with no new PRs makes zero stub `merge-verdict` calls and appends one more trend line with the same matrix. Moving `--now` past a `pending` PR's window re-labels and scores it without re-replaying. `--no-record` writes nothing.
- [ ] **AC17 Scratch clone:** each replay's `--root` is a separate directory outside the caller's checkout, not listed by `git worktree list`. After the run, the caller's HEAD, refs, `git status --porcelain` and `git worktree list` are identical, and no scratch dir is left under the temp root (also after a stub that exits non-zero).
- [ ] **AC18 Stub verdict missing, non-zero or not one JSON object:** that PR is `unscorable` with reason `verdict_unreadable`, never scored.
- [ ] **AC19 Fail-safe:** `gh` failing, or `jq` / `git` missing, gives one stderr line naming it, `status: "unverified"` with zero counts, nothing appended, and exit 0.
- [ ] **AC20 Never in CI:** with `GITHUB_ACTIONS=true` (and separately `CI=1`), the result is `status: "refused_ci"`, zero `gh` calls, no clone, exit 0.
- [ ] **AC21 Nothing leaves the machine:** the stub `gh` log holds only GET reads (no `pr comment`, `pr review`, `pr merge`, `api -X POST|PATCH|PUT|DELETE`). No file outside `.supervisor/eval/` and temp dirs changes. Sourcing `meta-sync.d/managed.sh`, `is_managed` returns non-zero for both new `.supervisor/eval/` paths. `README.md`, `.claude-plugin/marketplace.json` and `loomwright/.claude-plugin/plugin.json` contain no `replay-eval` / `REPLAY_EVAL` string.
- [ ] **AC22 One gate, one labeler (grep checks plus mutants):** `replay-eval.sh` never calls `classify-risk.sh` or `rules-gate-verdict.sh`, sources `outcome-label.sh`, and holds no `git blame` / revert-matching code of its own. A mutant that scores `pending` / `unknown` / `unscorable` into a cell fails a case, and so does a mutant that prints `0` for `n/a`.

**From the requirement's `## Validation`:**
- [ ] **AC23 (Validation 1–3, repo gates):** Given the finished branch, when the gates run, then `bash loomwright/scripts/test-outcome-label.sh`, `bash loomwright/scripts/test-build-loop-evidence.sh` (unchanged), `bash loomwright/scripts/test-replay-eval.sh`, `bash loomwright/scripts/build-capabilities.sh --check`, `bash loomwright/scripts/test-result-schemas-split.sh` and `bash scripts/ci-local.sh --affected` (incl. `check-test-hermetic.sh`, `check-mkdir-lock.sh`, `check-doc-currency.sh`) pass, and `bash scripts/check-version-bump.sh` passes with the `changelog.d/replay-eval-sharp-outcome-label.md` fragment; no version file is hand-edited.
- [ ] **AC24 (Validation 4, label discriminates on this repo):** Given one HEAD and date, when `build-loop-evidence.sh --jsonl` and `outcome-label.sh --summary` run over the same runs' PRs (the `pr_url` values in the session_end lines behind `build-loop-evidence.sh`'s runs), then a committed evidence file `docs/evidence/outcome-label-sharpening.md` contains the column-0 line `Verdict: PASS for 13-replay-eval-scores-merge-verdicts-against-a-sharper-post-merge-label Validation 4` above the fenced output of both commands, and records the old not-durable rate (re-read at that HEAD), the new bad rate, the per-commit clusters under both (whether `4f855bb` and `660fddd` still cluster), the PR list and the HEAD sha; it carries label rates only, never a gate score, and the PR body links to it.
- [ ] **AC25 (Validation 5, one local eval, read-only):** Given `CI` unset, when `replay-eval.sh --limit 5` runs on this repo through a `gh` wrapper that logs argv, then the same evidence file `docs/evidence/outcome-label-sharpening.md` contains the column-0 line `Verdict: PASS for 13-replay-eval-scores-merge-verdicts-against-a-sharper-post-merge-label Validation 5` above fenced output showing: the logged `gh` argv (GET reads only), `git worktree list` and `git status --porcelain` before and after (identical), `ls` of both `.supervisor/eval/replay-*.jsonl` files, and the `REPLAY_EVAL_RESULT` line's `status` plus its key list (`jq -c 'keys'`). The matrix, precision/recall and coverage numbers are NOT written there or in the PR body (they stay local); the PR body links to the file.

## Scope widening
> Outside the requirement's `## Touches`: `loomwright/scripts/build-capabilities.sh` builds `result_schemas[]` from every `RESULT_SCHEMAS.md` index heading and CI runs `bash loomwright/scripts/build-capabilities.sh --check` (`.github/workflows/ci.yml`), so adding the `REPLAY_EVAL_RESULT` heading without regenerating this file fails CI. It is regenerated by that builder, never hand-edited.
- loomwright/capabilities.json
- accepted: LP-SCOPE 2026-12-23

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

How this brief honours them: `replay-eval-result.md` points at `trusted-merge-verdict.md` for `replay_conclusion` / `replay_reason` / `replay_class` values instead of restating that table, and documents only the eval's own vocabulary; no doc states a count of scripts, schemas or PRs outside the evidence file's measured output.

## File Impact Map

| Group | Files to Modify (lines at base) | Files to Create | Confidence |
|-------|----------------|-----------------|------------|
| label (Subtask 1) | — | `loomwright/scripts/outcome-label.sh` (library + CLI: landing resolution, window, revert/fix/blame rules, `--summary`), `loomwright/scripts/test-outcome-label.sh`, `loomwright/docs/outcome-label-ignore.json`, `docs/evidence/outcome-label-sharpening.md` (Validation 4 section) | HIGH |
| eval (Subtask 2) | `loomwright/docs/RESULT_SCHEMAS.md` (166 — the index; one heading + pointer appended after `## TRUSTED_MERGE_VERDICT`, before `## Cited sub-section anchors`), `loomwright/capabilities.json` (2811 — generated; regenerated by its builder, the single authority), `docs/evidence/outcome-label-sharpening.md` (created by #1; Validation 5 section appended) | `loomwright/scripts/replay-eval.sh` (select / scratch clone / replay / label / score / record), `loomwright/scripts/test-replay-eval.sh`, `loomwright/docs/result-schemas/replay-eval-result.md`, `changelog.d/replay-eval-sharp-outcome-label.md` | HIGH |

**Module layout:** both MODIFY paths are below or exempt from the 500-line threshold for hand edits (`RESULT_SCHEMAS.md` 166; `capabilities.json` is generated, never hand-edited). New responsibilities each get one CREATE home: labeling → `outcome-label.sh` (the ONE labeler; `replay-eval.sh` sources it); ignore list + fix pattern → `outcome-label-ignore.json`; selection/replay/scoring/recording → `replay-eval.sh`; the result contract → `replay-eval-result.md`. No helper is copied: base resolution reuses `resolve-base-branch.sh`, verdicts reuse `automate-helpers.sh merge-verdict --replay`. Test files: each new test is expected to land near or above 500 lines; if one passes 500, keep it one file per `## Touches` and group cases into named functions with a header case index (no `.d/` split dir, which would be outside Touches).

> **Validator-owned surfaces:** `test-result-schemas-split.sh` (index ↔ split-file heading order, one pointer per heading), `build-capabilities.sh --check` (reads the index + each split file's `schema_version: N`), `check-doc-currency.sh` (doc-surface claims), `check-test-hermetic.sh` (first executable line of every `loomwright/scripts/test-*.sh`), `check-mkdir-lock.sh`, `test-no-pipefail-grep-q.sh`, `test-no-fixed-sleep-race.sh`, `test-no-self-matching-wait.sh`, `check-plugin-script-paths.sh` and `test-citation-drift.sh` scan the new files. All are folded into the map above or AC23.

### File Overlap Detection

| Group A | Group B | Overlapping Files | Serialization Required |
|---------|---------|-------------------|----------------------|
| label (1) | eval (2) | `docs/evidence/outcome-label-sharpening.md` | YES (2 requires 1) |

## Touched-file invariants

> Grounded at base `f7e5557a70717c2167cbd8e34856ab26a039e878`. Every worker re-checks the entries for the files in its lanes before hand-back.

- **`loomwright/docs/RESULT_SCHEMAS.md`** — keep: it is an INDEX — each top-level heading is followed by exactly ONE pointer line `See [result-schemas/<f>](result-schemas/<f>).`, and `## Cited sub-section anchors` stays the LAST heading (pinned by `loomwright/scripts/test-result-schemas-split.sh`: `ANCHOR_H='## Cited sub-section anchors'`); the new `## REPLAY_EVAL_RESULT` heading goes immediately after the `See [result-schemas/trusted-merge-verdict.md](result-schemas/trusted-merge-verdict.md).` line and the split file's first `## ` heading must equal it exactly. Keep the preamble's "all others at `schema_version: 1`" catch-all true (do not add a per-schema clause unless the version is not 1). mirror: `loomwright/scripts/build-capabilities.sh` parses the pointer with `See \[result-schemas\/[^]]+\.md\]\(result-schemas\/[^)]+\.md\)\.` and takes the name from the heading's leading identifier token. pinned by: `test-result-schemas-split.sh` checks A–F, `build-capabilities.sh --check`.
- **`loomwright/capabilities.json`** — keep: generated output only (`"generated_by"` key); regenerate with `bash loomwright/scripts/build-capabilities.sh`, never hand-edit. mirror: `build-capabilities.sh` requires the split file to record `schema_version: N` in a form both its strict and loose reads agree on ("write it as \`schema_version: N\`"). pinned by: CI step `bash loomwright/scripts/build-capabilities.sh --check`.
- **`loomwright/scripts/build-loop-evidence.sh`** (NOT modified; listed because AC12 pins it) — keep byte-identical to base: `Matching behavior is deliberately FROZEN`. pinned by: `test-build-loop-evidence.sh` and the new `git diff --exit-code` guard in `test-outcome-label.sh`.
- **`loomwright/scripts/meta-sync.d/managed.sh`** (NOT modified; AC21 reads it) — keep: the eval entries are exact paths `.supervisor/eval/results.jsonl|.supervisor/eval/brain-baseline.jsonl`, so `replay-prs.jsonl` / `replay-results.jsonl` stay unmanaged with no edit. reuse: source it in the test with `TAB` set (its first arm is `*"$TAB"*) return 1`).

## Closed enumerations touched

> Sibling grep at base `f7e5557a`: `git grep -nF 'TRUSTED_MERGE_VERDICT' -- . ':!CHANGELOG.md'` → hits in 12 files; `git grep -nF 'pr_state_unreadable' -- . ':!CHANGELOG.md'` → 11 hits in 3 files.

- **`REPLAY_EVAL_RESULT`** (sibling: `TRUSTED_MERGE_VERDICT`) — must be named in:
  - `loomwright/docs/RESULT_SCHEMAS.md` — the index heading list (`## TRUSTED_MERGE_VERDICT` + pointer) — extend.
  - `loomwright/capabilities.json` — `result_schemas[]` (`"name": "TRUSTED_MERGE_VERDICT"`) — extend, by regeneration only.
  - `loomwright/docs/result-schemas/trusted-merge-verdict.md`, `loomwright/scripts/automate-helpers.sh`, `loomwright/scripts/automate-helpers.d/merge-verdict.sh`, `loomwright/skills/automate-loop/helpers.md`, `loomwright/skills/automate-loop/modes-and-merge-gate.md`, `loomwright/docs/loop-inventory/automate-loop.md`, `loomwright/scripts/test-automate-helpers.d/20-merge-verdict.sh`, `loomwright/scripts/fixtures/automate-helpers-help/hdr-gate.golden`, `docs/evidence/gate-merge-verdict-live-read.md`, `docs/evidence/merge-verdict-replay-mode.md` — no change: they describe the gate's own verdict object, not a list of every result schema.
- **`head_unavailable`, `verdict_unreadable`** (sibling: `pr_state_unreadable`) — the eval's own `unscorable` reasons, documented in `loomwright/docs/result-schemas/replay-eval-result.md` beside the pass-through of story 12's reasons:
  - `loomwright/docs/result-schemas/trusted-merge-verdict.md` `<!-- replay-reasons:start -->` table — no change: it is the closed list of `merge-verdict`'s own `replay_reason` values; the eval's two reasons are never emitted by `merge-verdict`. `replay-eval-result.md` points at that table for the pass-through values instead of restating it.
  - `loomwright/scripts/automate-helpers.d/merge-verdict.sh`, `loomwright/scripts/test-automate-helpers.d/21-merge-verdict-replay.sh` — no change: producer and its pin.
- **Label vocabulary** (`reverted`, `follow_up_fix`, `stayed`, `pending`, `unknown`), `by` values (`names_pr`, `line_overlap`), `unknown` reasons, `status` values (`ok`, `unverified`, `refused_ci`) — new closed lists, each with ONE home in `replay-eval-result.md` (labels/reasons also in `outcome-label.sh`'s header, which points at the doc). No existing list names them (no sibling to grep).

## Pin mutations

| Pin | Mutation (one line, applied to the code the pin protects) |
|-----|-------------------------------------------------------------|
| `loomwright/scripts/test-outcome-label.sh` — AC1/AC2 line-overlap cases | in `outcome-label.sh`, replace the blame-attribution test with "PR file list ∩ follow-up file list non-empty" (file-level overlap) → AC1 must go red |
| `loomwright/scripts/test-outcome-label.sh` — AC3/AC9 ignore cases | in `outcome-label.sh`, skip the ignore-list filter (treat every path as countable) → AC3 must go red |
| `loomwright/scripts/test-outcome-label.sh` — AC5 precedence case | in `outcome-label.sh`, check `follow_up_fix` before `reverted` → AC5 must go red |
| `loomwright/scripts/test-outcome-label.sh` — AC4 `#70` case | in `outcome-label.sh`, drop the non-digit boundary after `#N` (prefix match) → AC4's `#70` leg must go red |
| `loomwright/scripts/test-outcome-label.sh` — AC9 bad-list case | in `outcome-label.sh`, read a missing/empty ignore file as an empty list → AC9 must go red |
| `loomwright/scripts/test-replay-eval.sh` — AC14 coverage case | in `replay-eval.sh`, count a `pending`/`unknown`/`unscorable` PR into the `tn` cell → AC14 must go red |
| `loomwright/scripts/test-replay-eval.sh` — AC15 `n/a` case | in `replay-eval.sh`, print `"0"` for a zero denominator → AC15 must go red |
| `loomwright/scripts/test-replay-eval.sh` — AC20 CI refusal | in `replay-eval.sh`, delete the `CI`/`GITHUB_ACTIONS` refusal check → AC20 must go red (a `gh` call is logged) |
| `loomwright/scripts/test-replay-eval.sh` — AC16 cache case | in `replay-eval.sh`, drop the cache lookup before the clone → AC16's second run must go red (stub call count > 0) |

The test files apply AC11's and AC22's mutants themselves (copy the script into the temp dir, edit one line, run the case, expect red); the rows above are the reviewer's list of which pin protects which line.

## Subtask Structure

| # | Title | Acceptance Criteria Subset | Est. Files (modify/create) | Skills | Status |
|---|-------|---------------------------|---------------------------|--------|--------|
| 1 | Sharp outcome label: `outcome-label.sh` + ignore list + label suite + Validation 4 evidence | AC1–AC12, AC23 (label gates), AC24 | 0 modify, 4 create | `skills/unit-testing/SKILL.md`, `skills/quality-checklist/SKILL.md` | LAUNCHABLE |
| 2 | Replay eval: `replay-eval.sh` + result schema + index/capabilities + eval suite + Validation 5 evidence + changelog fragment | AC13–AC22, AC23 (all gates), AC25 | 3 modify, 4 create | `skills/unit-testing/SKILL.md`, `skills/quality-checklist/SKILL.md` | BLOCKED (by #1) |

### Subtask Contracts

```yaml
# Subtask 1 — Sharp outcome label (LAUNCHABLE)
provides:
  - {kind: "file", path: "loomwright/scripts/outcome-label.sh"}
  - {kind: "symbol", path: "loomwright/scripts/outcome-label.sh", name: "--summary"}
  - {kind: "symbol", path: "loomwright/scripts/outcome-label.sh", name: "--merge-sha"}
  - {kind: "file", path: "loomwright/scripts/test-outcome-label.sh"}
  - {kind: "file", path: "loomwright/docs/outcome-label-ignore.json"}
  - {kind: "symbol", path: "loomwright/docs/outcome-label-ignore.json", name: "fix_subject_ere"}
  - {kind: "file", path: "docs/evidence/outcome-label-sharpening.md"}
  - {kind: "symbol", path: "docs/evidence/outcome-label-sharpening.md", name: "Verdict: PASS for 13-replay-eval-scores-merge-verdicts-against-a-sharper-post-merge-label Validation 4"}
requires: []
lanes:
  - "loomwright/scripts/outcome-label.sh"
  - "loomwright/scripts/test-outcome-label.sh"
  - "loomwright/docs/outcome-label-ignore.json"
  - "docs/evidence/outcome-label-sharpening.md"
external_requires:
  - "git (blame, log, rev-list) and jq on PATH"

# Subtask 2 — Replay eval (BLOCKED by #1)
provides:
  - {kind: "file", path: "loomwright/scripts/replay-eval.sh"}
  - {kind: "symbol", path: "loomwright/scripts/replay-eval.sh", name: "REPLAY_EVAL_RESULT"}
  - {kind: "file", path: "loomwright/scripts/test-replay-eval.sh"}
  - {kind: "file", path: "loomwright/docs/result-schemas/replay-eval-result.md"}
  - {kind: "symbol", path: "loomwright/docs/result-schemas/replay-eval-result.md", name: "## REPLAY_EVAL_RESULT"}
  - {kind: "symbol", path: "loomwright/docs/RESULT_SCHEMAS.md", name: "## REPLAY_EVAL_RESULT"}
  - {kind: "symbol", path: "loomwright/capabilities.json", name: "REPLAY_EVAL_RESULT"}
  - {kind: "symbol", path: "docs/evidence/outcome-label-sharpening.md", name: "Verdict: PASS for 13-replay-eval-scores-merge-verdicts-against-a-sharper-post-merge-label Validation 5"}
  - {kind: "file", path: "changelog.d/replay-eval-sharp-outcome-label.md"}
requires:
  - {from: "1", kind: "file", path: "loomwright/scripts/outcome-label.sh"}
  - {from: "1", kind: "symbol", path: "loomwright/scripts/outcome-label.sh", name: "--merge-sha"}
  - {from: "1", kind: "file", path: "docs/evidence/outcome-label-sharpening.md"}
lanes:
  - "loomwright/scripts/replay-eval.sh"
  - "loomwright/scripts/test-replay-eval.sh"
  - "loomwright/docs/result-schemas/replay-eval-result.md"
  - "loomwright/docs/RESULT_SCHEMAS.md"
  - "loomwright/capabilities.json"
  - "docs/evidence/outcome-label-sharpening.md"
  - "changelog.d/replay-eval-sharp-outcome-label.md"
external_requires:
  - "automate-helpers.sh merge-verdict <url> --replay --root <checkout> (story 12, merged on the base in #1283)"
  - "gh (GET reads only) for PR selection in the live Validation 5 run; stubbed in tests"
```

### Implementation notes (both subtasks)

- **Landing (Subtask 1):** with `--merge-sha`, the landing is that sha; it must be on `git rev-list --first-parent <base>` or the PR is `unknown/landing_not_on_base`. Without it, find first-parent commits whose subject ends `(#N)` or reads `Merge pull request #N `; zero → `landing_not_found`, more than one → `ambiguous_landing`. `git rev-parse --is-shallow-repository` true → `shallow_history`. "The PR's own commits" = the landing (squash) or the landing plus `git rev-list <M>^1..<M>^2` (true merge). Window = landing committer time + D days; `pending` when `--now` < window end and nothing bad was found.
- **Candidates:** commits in `git rev-list <landing>..<base>` minus the PR's own commits, committer time in (landing, window end]. Reverts: body `This reverts commit <7+ hex prefix of landing>` or a revert-style subject naming `(#N)`. Fixes: subject matches `fix_subject_ere` AND (names `#N` with a non-digit boundary, OR `git blame` at `<fix>^` of each modified/deleted line (from `git diff -U0 <fix>^ <fix>`, renames followed with `-M`) on a non-ignored path attributes it to one of the PR's own commits).
- **Ignore list:** read from `${LOOMWRIGHT_OUTCOME_LABEL_IGNORE:-<plugin root>/docs/outcome-label-ignore.json}` (the documented override, named in the script header); the three keys must parse as non-empty arrays/string or every PR is `unknown/ignore_list_unreadable`.
- **Replay (Subtask 2):** helper path `${LOOMWRIGHT_REPLAY_EVAL_HELPERS:-$HERE/automate-helpers.sh}` (the repo's `LOOMWRIGHT_<X>_HELPERS` override idiom, e.g. `lane-policy.sh`). The scratch clone is `mktemp -d` + `git init` + `git remote add origin file://<caller toplevel>` + fetch of the merge commit (full history from the local origin, so `<merge>^1` and the merge base resolve) + the head (`headRefOid` from the local origin, else `git fetch origin refs/pull/<N>/head` against the GitHub remote URL as a read); missing head → `unscorable/head_unavailable`. Remove the clone with a `trap … EXIT` plus explicit removal on every path. Cache key: `(repo, pr, headRefOid, plugin version from plugin.json, helpers_hash)`, where `helpers_hash` is ONE content hash over the resolved `automate-helpers.sh` dispatcher, every `automate-helpers.d/*.sh` family file beside it (the replay object is assembled in `automate-helpers.d/merge-verdict.sh`, loaded through `_ah_source`), and every other `*.sh` in the dispatcher's own directory (the condition scripts it calls) EXCEPT `test-*.sh`, `outcome-label.sh` and `replay-eval.sh` (the eval's own files, which never change a verdict), concatenated in `LC_ALL=C` sorted path order. This keeps the requirement's "content hash of the plugin's automate-helpers.sh" (the dispatcher is in it) and widens it so an edit to any file the verdict depends on misses the cache; the set is taken by glob, so `replay-eval.sh` never names `classify-risk.sh` or `rules-gate-verdict.sh` (AC22's grep). Two test cases: changing one byte in a copied family file makes the next run call the stub `merge-verdict`; changing one byte in the copied `outcome-label.sh` makes zero stub `merge-verdict` calls.
- **Recording:** jq-built lines appended best-effort to `.supervisor/eval/replay-prs.jsonl` and `.supervisor/eval/replay-results.jsonl` under the project root; `--no-record` writes neither. No lock is added (if one ever is, it uses an O_EXCL create per `check-mkdir-lock.sh`).
- **Portability:** bash 3.2 (no `mapfile`, no `${arr[@]}` on an empty array under `set -u`), BSD + GNU userland, no `timeout`, no `stat`, no `sed -i`; no `set -o pipefail` with `grep -q` in a pipe; JSON only via `jq --arg`/`--argjson`; comments use descriptive anchors, never bare `file:N`.

## Context Pack

### Pack 1
- check: bash loomwright/scripts/test-outcome-label.sh && bash loomwright/scripts/test-build-loop-evidence.sh
- loomwright/scripts/build-loop-evidence.sh:393-433 — the frozen `durable_check()`: the old matcher and file-overlap rule the new label replaces (read only, never edit)
- loomwright/scripts/build-loop-evidence.sh:1-40 — header: funnel stages and the fail-safe/advisory convention to mirror
- loomwright/scripts/run-eval.sh:31-50 — fail-safe advisory script header and flag conventions
- loomwright/scripts/hermetic-test-env.sh:1-20 — the helper every test must source as its first executable line

### Pack 2
- check: bash loomwright/scripts/test-replay-eval.sh && bash loomwright/scripts/test-result-schemas-split.sh && bash loomwright/scripts/build-capabilities.sh --check
- loomwright/scripts/automate-helpers.sh:1827-1860 — `merge-verdict --replay` argument parsing and its own CI refusal
- loomwright/docs/result-schemas/trusted-merge-verdict.md:107-170 — replay object fields, conclusions and reasons the eval reads
- loomwright/scripts/adapters/providers/lens-run.sh:420-450 — independent sandbox repo idiom (never `git worktree add`)
- loomwright/scripts/run-eval.sh:97-125 — best-effort recording and `--no-record`
- loomwright/scripts/meta-sync.d/managed.sh:1-24 — `is_managed`; the eval entries are exact paths
- loomwright/docs/RESULT_SCHEMAS.md:154-160 — where the new index heading goes (after TRUSTED_MERGE_VERDICT, before the anchors block)
- loomwright/scripts/build-capabilities.sh:370-405 — how the index and `schema_version: N` are parsed

## Parallelism Analysis

### Dependency Graph
```
Subtask 1 ──→ Subtask 2
```

### File Overlap Matrix

| Group A | Group B | Overlapping Files | Serialize? |
|---------|---------|-------------------|------------|
| Subtask 1 | Subtask 2 | `docs/evidence/outcome-label-sharpening.md` | YES (2 requires 1) |

### Batch Plan
- **Batch 1:** Subtask 1
- **Batch 2:** Subtask 2 (after Subtask 1 — sources `outcome-label.sh`)
- **Recommended workers:** 1
- **Estimated batches:** 2

## Skill References

| Subtask | Skills |
|---------|--------|
| 1 | `skills/unit-testing/SKILL.md`, `skills/quality-checklist/SKILL.md` |
| 2 | `skills/unit-testing/SKILL.md`, `skills/quality-checklist/SKILL.md` |

## Risk Assessment

| Risk | Impact | Mitigation |
|------|--------|------------|
| Feasibility (Phase 2.5): scope is well over one worker's context (~2 scripts + 2 suites + 4 docs) | MEDIUM | Split `context-bound` into a label subtask and an eval subtask; Part 1 is usable alone |
| A thin replay: only `cond2_base` and `cond6_risk` are `sha_fixed`, so `would_pass` means "today's sha-fixed conditions pass" | MEDIUM | Coverage and `sha_fixed` / `not_replayable` totals beside every score; the report says the score is advisory |
| `capabilities.json` is outside the requirement's Touches but CI's `build-capabilities.sh --check` fails without it | MEDIUM | Recorded in `## Scope widening` (`pending-coordinator`); regenerate, never hand-edit |
| Validation 5 wants a committed evidence file, but the requirement forbids publishing a gate score | MEDIUM | AC25 records only GET-only `gh` argv, checkout identity, file existence, `status` and key list; numbers stay local |
| The new label under-counts (misses non-fix subjects and pure insertions) | LOW | `by`, `evidence_sha` and `--summary` make every bad label inspectable; evidence doc shows both rates and clusters |
| Blame cost on large windows | LOW | Blame only fix-style commits in the window that touch a non-ignored PR file; `--limit` and the verdict cache bound the work |
| Scratch clone could leak (stub exits non-zero, interrupt) | MEDIUM | `trap` cleanup + explicit removal; AC17 asserts no dir left after a failing stub |
| New scripts trip a repo-wide lint (`test-no-pipefail-grep-q.sh`, `check-test-hermetic.sh`, `check-plugin-script-paths.sh`, `test-citation-drift.sh`) | LOW | Portability notes above; `bash scripts/ci-local.sh --affected` before push |
| Fixture git repos inherit the caller's git config / env | LOW | Tests set `GIT_CONFIG_GLOBAL=/dev/null`, author/committer env and `GIT_COMMITTER_DATE` per commit; `env -u CI -u GITHUB_ACTIONS` for non-CI cases |

## Configuration
- **Workers:** 1
- **Mode:** sequential
- **Estimated batches:** 2
- **Base Branch:** main
- **Split reason:** context-bound

## Handoff
```
/supervisor job: .supervisor/jobs/pending/2026-12-23-replay-eval-sharp-outcome-label.md
```


## Outcome
- **Status:** completed
- **Completed:** 2026-12-23T05:45:00Z
- **PR:** https://github.com/vikashruhilgit/loomwright/pull/1291
- **Branch:** feature/replay-eval-sharp-outcome-label
- **Files changed:** 10
- **Heal loop ran:** true
- **Heal decision:** PASS
- **Heal iterations:** 2
- **Red team advisory:** disabled
- **Until-mergeable dispatched:** false
- **Test guard:** armed
- **Summary:** Added outcome-label.sh (git-only, line-level post-merge label with a data ignore list), replay-eval.sh (local read-only replay of merged PRs through merge-verdict --replay, scored as a confusion matrix with coverage, cache and trend), the REPLAY_EVAL_RESULT schema doc + index + regenerated capabilities.json, both test suites, the Validation 4/5 evidence doc and a changelog fragment. Phase 4.5: 3 reviews, 2 fix rounds (6 findings fixed: clone lost the owner risk policy, refused_ci status on bad args, revert-subject matching, per-protocol transport guard, rebase-merge labelled unknown, stale Validation 5 evidence); 3 LOW findings dismissed below the MEDIUM fix floor. Required CI was still pending at the end of Phase 4.5.

## Not verified
- **replay-eval.sh sourcing interface** — subtask 2 consumer not built when subtask 1 finished; later exercised by test-replay-eval.sh (subtask 1)
- **AC24 PR body links to the evidence doc** — the subtask opened no PR; the PR body written at FINALIZE links it (subtask 1)
- **GNU/Linux run of outcome-label.sh and its suite** — macOS only locally (bash 5.3 and /bin/bash 3.2); CI covers Linux (subtask 1)
- **resolve-base-branch.sh origin-head step on a caller with no origin/HEAD** — may run git remote set-head in the caller; fixtures and the live repo both have it set (subtask 2)
- **Head fetch from GitHub refs/pull/<N>/head** — tested only against a local bare repo (subtask 2)
