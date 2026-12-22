# Supervisor Job: Gate verdict mode — `automate-helpers.sh merge-verdict` judges any PR head with the gate's own condition code, never merging

## Environment
- **Project:** loomwright-lanes/automate-2026-12-17-202218/L9 (lane clone of the loomwright marketplace repo)
- **CLAUDE.md:** ✓ Found (fresh)
- **Git:** clean (0 files), branch: main
- **GitHub CLI:** ✓ Authenticated
- **Blockers:** 0 | **Warnings:** 0
- **Source requirement:** .supervisor/requirements/archive-approved/05-gate-verdict-mode-judges-any-pr-head-without-merging.md
- **Base commit:** 10a146ef5f5d00283cd60e48866843401e290704

## Feasibility

| # | Check | Verdict | Detail |
|---|-------|---------|--------|
| 1 | Tech Stack Compatibility | GO | Bash 3.2-safe shell + jq, the stack `automate-helpers.sh` already uses; no new tool |
| 2 | Dependency Availability | GO | Dependency item 04 (condition 4 rulesets / bypass actors) is merged on main (PR #1253, `6027781f`); no new dependency |
| 3 | Architecture Fit | CAUTION | Refactors the plugin's sole merge executor (`gate_eval()`, §11) into shared condition functions; the merge call must stay in one branch of `gate-eval` only |
| 4 | Scope vs Supervisor Capability | CAUTION | 17 files (> 12) and a ~700-line function restructured plus a new ~350-line leg: `context-bound` split into 2 serial subtasks |
| 5 | Hard Blockers | CAUTION | Three requirement premises are stale on main (see `## Task` → "Corrections to the requirement"); none blocks the build. `skills/automate-loop` has only 673 tokens of budget headroom (`check-token-budget.sh`: 84061 / 84734) |

**Overall Verdict:** CAUTION

## Task
**Goal:** Add `automate-helpers.sh merge-verdict <pr_url> [--ctx <ctx.json>] [--verify-run <dir>] [--root <checkout>]`, which runs the trusted-merge gate's own condition functions (factored out of `gate_eval()` and shared by both modes, in one gate order) against any PR head and prints ONE `TRUSTED_MERGE_VERDICT` `schema_version: 1` JSON object — every condition's status at once, `would_merge`, the exact `park_reason` gate-eval would print — while never merging, never taking the merge lock, and never mutating anything.

**Problem Statement:**
The owner, choosing which PR to merge (including a VS Code Judge winner that has no `/automate` drain behind it), needs to ask the trusted-merge gate "would you merge this head, and if not, why?" because today the only answer comes from `gate-eval` itself.
Currently, `gate_eval()` prints one line and stops at the first failing condition, needs a ctx.json from an owned drain (so a Judge winner cannot be judged at all), and has no mode that answers without merging. This forces either a merge attempt or a hand re-derivation of nine conditions that drifts from the real gate.
Success looks like one JSON verdict per call, produced by the SAME condition code `gate-eval` runs, whose `park_reason` equals `gate-eval`'s `PARK:` text byte for byte on every existing single-condition PARK fixture, with zero merge calls and zero mutating `gh` calls.

**Corrections to the requirement (premises read on main `10a146ef`; the requirement was refreshed against v17.35.1):**
1. **Condition 2's base reason is `base_branch_mismatch`, not `base_not_main`.** The literal-`main` base check was retired (base-branch-configurable): `gate_eval()`'s header says "except the literal-`main` base check's reason, retired into cond 2's resolved-base check (base_branch_unresolved / base_branch_mismatch, below)". The requirement's own rule — `park_reason` equals gate-eval's text, no change to gate-eval's park reasons (non-goal) — therefore fixes the expected reason to `base_branch_mismatch`. The edge-case AC below is written that way.
2. **The gate now has conditions 8 (merge-overlap) and 9 (base current, read under the per-base merge lock)**, added after the requirement's refresh. They are live-read conditions and are judged in verdict mode too; condition 9's compare read runs WITHOUT the lock in verdict mode (taking it would write the lock file and `.holder` under the user's HOME — a write outside the verdict's own temp files), so verdict mode's condition 9 is a point-in-time read; the schema doc says so. The executor outcomes `merge_command_failed`, `merge_lock_busy` and `merge_lock_unavailable` are not conditions and are never a verdict `park_reason`.
3. **No producer writes the `/verify` run folder this item reads.** `/verify` moved to selvedge (qa-split), which writes `.selvedge/runs/<id>/` (`evidence.jsonl` + `verdict.json`, no `summary.md`), and selvedge's `run_start` carries no head SHA (`selvedge/lib/runner/evidence.mjs` `EVIDENCE_FIELDS` run_start: `'ts', 'run_id', 'plan_sha256', 'playwright_version', 'data_state', 'hooks_run', 'plan_time_actions', 'replay_of'`). **Owner decision 2026-12-21 (Launch Pad `LP-CLARIFY`, answer "Ship reader, stub-tested"):** build the reader exactly to the requirement's format (`.supervisor/verify/<run>/evidence.jsonl` `run_start.head_sha`, the first `^PASS: ` line of `summary.md`), tested with stub run folders; the schema doc states that no current producer writes it, so on real repos the row reads `not_run` until a head-keyed producer exists. selvedge is not touched.
4. **"Zero non-GET calls" is made exact for GraphQL.** Condition 3's review-thread read is `gh api graphql -f query=…`, which GitHub serves as an HTTP POST carrying a read-only `query`. The read-only contract is therefore: no `gh pr merge`, no `gh` subcommand that writes (`pr edit|review|comment|close|ready`, `api` with `--method`/`-X` other than `GET`, `-f`/`-F` on a REST path), and every `gh api graphql` call carries a `query` and no `mutation`. The stub-logged ACs below assert exactly that, and the schema doc states it.
5. **`pr-scorecard.sh` has landed** (the requirement says it has not). It reports `/verify` as `VERIFY_STATUS='unavailable (no PR-attributable verify source)'`, and `test-pr-scorecard.sh` pins that it names no `.supervisor/verify` path. This item does not touch the scorecard (requirement non-goal); the schema doc states that `verify.status` is this verdict's own advisory read and that `PR_SCORECARD` still reports `/verify` unavailable, so the two do not disagree silently. A later scorecard change may reuse this reader; that is not decided here.

## Design decisions
- decision: where the verdict's own code (the JSON assembler and the `/verify` row reader) lives, given `automate-helpers.sh` is 1685 lines (past the §"Module layout" threshold)
  chosen: a new LIBRARY family file `loomwright/scripts/automate-helpers.d/merge-verdict.sh`, loaded by an `_ah_source merge-verdict` line wrapped in `# >>> automate-helpers.d/merge-verdict.sh` / `# <<< automate-helpers.d/merge-verdict.sh` markers, holding no `#:  ` usage line and no dispatch arm (the `status-stamp` library precedent); the shared condition functions, the condition-id list and the `merge_verdict()` entry stay in `automate-helpers.sh` beside `gate_eval()`, and the `merge-verdict` usage line goes in the dispatcher's `#:@ hdr-gate` group as the requirement says
  rejected: append everything to `automate-helpers.sh` — fits the CLAUDE.md patterns only partly: the `automate-helpers.d/` family split (parallel-automate/11) exists to stop this dispatcher growing, and §"Module layout" asks for a CREATE module for a separate concern in a large file
  rejected: a command family with its own `--help` segment — blast radius: moves the usage line out of `hdr-gate` (the requirement's golden), adds a segment to `_AH_HELP_SEGMENTS`, the dispatch test's `SEGMENTS` and a new golden
  rejected: a standalone `merge-verdict.sh` script — reversibility / one-implementation: it would have to re-source the dispatcher to reach the condition functions, inviting the second copy the requirement calls a defect
  evidence: `test-automate-helpers-dispatch.sh` "status-stamp is a library family: it has no subcommand, so no case-table function and no usage block." with `CMD_FAMS="$(grep -vx status-stamp <<<"$FAMS")"`; `_ah_usage` fails only on "a listed segment with no line" / "a line in an unlisted segment", so a family with no usage line is legal; `test-automate-helpers.sh` builds `$H` with `_ah_bundle`, which inlines every family file, so the gate harness needs no change to see it
  revisit when: the verdict grows a subcommand of its own (then it becomes a command family with its own segment and golden)
  status: confirmed

## Acceptance Criteria

All cases use the stubbed-`gh` gate harness of `scripts/test-automate-helpers.sh` (the `05-gate-eval-harness` part) in a new leg `scripts/test-automate-helpers.d/20-merge-verdict.sh`. No network.

**Happy path**
- [ ] AC1 — Given the harness fixture where `gate-eval` prints `MERGE`, when `merge-verdict` runs on the same PR, ctx and `--root`, then it prints one JSON object with `would_merge: true`, `park_reason: null`, every condition `pass` (or `not_applicable` for an absent rubric line), and a logging wrapper around the stub `gh` records zero `pr merge` calls and zero mutating calls (definition: `## Task` correction 4). Test: `20-merge-verdict.sh`.
- [ ] AC2 — Given every single-condition PARK fixture that `05-gate-eval.sh`, `05d-gate-eval-bypass.sh` (item 04's) and `06-gate-eval-tail.sh` drive through the harness's `gate()` / `gate_in()` against the real gate copy, when `merge-verdict` runs on the same inputs right after `gate-eval`, against a SNAPSHOT of the stub state (a fresh `cp -R "$GH_STUB_DIR"` under `$WD`, passed as that call's `GH_STUB_DIR`, so the verdict's reads append their stub logs — `risk-called.log`, `rules-called.log`, `overlap-called.log`, `compare.log`, `rulesets.log`, `ruleset-detail.log` — to the copy and never to the directory the parts' own assertions read), then it gives `would_merge: false` and a `park_reason` equal to the text after `PARK: ` on `gate-eval`'s PARK line, byte for byte. The pairs are captured at the harness's `gate()` / `gate_in()` chokepoint, only for the unmutated `$GWD` copy (never a mutant dir) and only while the current part — the last word of the runner's `$tah_done` — is `05-gate-eval`, `05d-gate-eval-bypass` or `06-gate-eval-tail` (never `06b`, `06c`, `07`, `22`), so every present and future fixture of those parts is covered without a restated list; the only pairs excluded are the executor outcomes `merge_command_failed`, `merge_lock_busy`, `merge_lock_unavailable`, by name. The leg fails when the capture holds fewer distinct park reasons than a floor computed INDEPENDENTLY of the capture: the distinct `PARK: <reason>` expectations grepped from the text of `05-gate-eval.sh`, `05d-gate-eval-bypass.sh` and `06-gate-eval-tail.sh` (reason = the token after `PARK: ` up to the first space, `)` or `"`), minus the three executor outcomes — so a hook that records nothing (0 pairs) is red, never `0 >= 0`. Test: `20-merge-verdict.sh`.
- [ ] AC3 — Given a fixture failing two conditions (`unresolved_human_thread` and `high_risk_diff`), when `merge-verdict` runs, then both conditions report `fail` and `park_reason` is the earlier one in gate order (`unresolved_human_thread`). Test: `20-merge-verdict.sh`.
- [ ] AC4 — Given no `--ctx` (a stub Judge winner), when `merge-verdict` runs, then every drain-backed condition (1, 1b, 1c, the drain cross-check, condition 2's `ready_sha` head check, the rubric read) reports `not_run` with a reason naming the missing owned drain, every live-read condition (2's base check, 3, 3b, 4, 5's checks, 6, 7, 8, 9) is still evaluated and reported, and `would_merge` is `false`. Test: `20-merge-verdict.sh`.
- [ ] AC5 — Given a stub verify run whose `run_start.head_sha` equals the live head and whose `summary.md` row is `PASS: 3 · FAIL: 0 · BLOCKED: 0 · NOT_VERIFIABLE: 1 · total: 4`, when `merge-verdict` runs (newest under `--root`'s `.supervisor/verify/`, and again via `--verify-run <dir>`), then `verify.counts_row` is that row byte for byte and `verify.status` is `current`; a run at another head ⇒ `stale`; none ⇒ `not_run`; `would_merge` is identical in all three. Test: `20-merge-verdict.sh`.
- [ ] AC6 — Given the schema doc `docs/result-schemas/trusted-merge-verdict.md`, when the leg reads its field list and its condition-id list (from a marked block in the doc) and the condition ids from the gate code's one declared list, then every key of a real output object (top level, each `conditions[]` entry, `verify`) is listed in the doc, the doc's condition ids equal the code's in order, and `conditions[].id` in the output follows that same order. Test: `20-merge-verdict.sh`.

**Edge cases**
- [ ] AC7 — Given a ctx carrying a gate-owned key, when `merge-verdict` runs with `--ctx`, then `park_reason` is `ctx_carries_gate_owned_key` and `would_merge` is `false` — the same refusal `gate-eval` gives. Test: `20-merge-verdict.sh`.
- [ ] AC8 — Given a PR whose live base is not the base `resolve-base-branch.sh` resolves for `--root` (the harness's `develop` vs `main`), when `merge-verdict` runs, then condition 2's base check reports `fail` with reason `base_branch_mismatch` (gate-eval's text, `## Task` correction 1) and `would_merge` is `false`. Test: `20-merge-verdict.sh`.
- [ ] AC9 — Given a `--root` checkout not at the live head, when `merge-verdict` runs, then condition 7 reports `fail` with `rules_gate_head_mismatch`, the `rules-gate-verdict.sh` stub's call log is empty, and the checkout's `git status --porcelain -uall` and `HEAD` are identical before and after. Test: `20-merge-verdict.sh`.
- [ ] AC10 — Given a classify-risk stub whose reason names a file containing `"`, a backtick, `-->` and a newline, when `merge-verdict` runs, then stdout is still exactly one valid JSON object (`jq -e` on the whole stdout, one top-level value) carrying the text literally (built with `jq --arg`/`--argjson`, never string-templated). Test: `20-merge-verdict.sh`.

**Error scenarios**
- [ ] AC11 — Given every stub `gh` read failing, when `merge-verdict` runs, then each condition that depends on a failed read reports `unreadable` (including those whose park reason is not an `*_unreadable` name, e.g. condition 2's head check whose park reason stays `head_sha_moved`), `would_merge` is `false`, and the exit status is 0. Test: `20-merge-verdict.sh`.
- [ ] AC12 — Given `jq` unavailable (`LOOMWRIGHT_JQ_BIN` pointing at a missing binary), when `merge-verdict` runs, then it prints exactly one stderr line naming jq, an empty stdout, and exits non-zero (empty output is never a verdict); the schema doc says so. Test: `20-merge-verdict.sh`.
- [ ] AC13 — Given three gated mutants of the bundle — (a) the verdict path reaching the merge call, (b) `not_run` or `unreadable` mapped to `would_merge: true`, (c) one condition function behaving differently when called by `merge-verdict` than by `gate-eval` — when the leg's checks run against each mutant, then each mutant turns at least one check red (each mutant gated on non-empty, differs from the original, and `bash -n`). The AC13(c) check runs its own `gate-eval` / `merge-verdict` pair directly against the mutant bundle on a fixture whose condition the mutant changes (the AC2 capture runs only for the unmutated `$GWD` copy). Test: `20-merge-verdict.sh`.
- [ ] AC14 — Given the factoring, when `bash loomwright/scripts/test-automate-helpers.sh --all` and `bash loomwright/scripts/test-automate-next-step.sh` run, then every pre-existing gate case (`05-gate-eval*`, `05d-gate-eval-bypass`, `06-gate-eval-tail`, `06b-overlap-gate`, `06c-base-current-lock`, `22-required-reviews`, `07-rules-gate`, the `gate-eval-*` next-step goldens) passes with no expected value edited; the only pin that changes is `GE_BODY_CKSUM`, re-pinned with a comment line saying why (the condition code moved into shared functions; no decision, stdout line, order or park reason changed). Test: `test-automate-helpers.sh`, `test-automate-next-step.sh`.
- [ ] AC15 — Given the new files, when `grep -rn "gh pr merge --squash" loomwright/ | grep -viE "no |never |not "` runs, then it prints only the §11-sanctioned surfaces (`SURFACE_BASE` in `test-automate-next-step.sh` unchanged: the new family file, leg, schema doc and help line add no positive hit). Test: `test-automate-next-step.sh` (the surface leg).
- [ ] AC16 — Given the new `#:  merge-verdict` line in the dispatcher's `hdr-gate` group, when `bash loomwright/scripts/test-automate-helpers-dispatch.sh` runs, then the real dispatcher's `--help` equals the per-segment goldens with that line added to `hdr-gate.golden` directly after the `gate-eval` line, `incidental.golden` is unchanged (no `#   [a-z]` comment line is added or edited — neither in `gate_eval()`'s header nor in the new family file — because `--help` prints every such bundle line), and the new library family is excluded from the command-family mutation checks the way `status-stamp` is. Test: `test-automate-helpers-dispatch.sh`.
- [ ] AC17 — Given a real open PR on one of the owner's repos and a checkout at its head, when `automate-helpers.sh merge-verdict <url> --root <checkout>` runs once under a `gh` wrapper that logs argv, then a committed evidence file `docs/evidence/gate-merge-verdict-live-read.md` contains the command, the full JSON output (drain-backed conditions `not_run`, `would_merge: false`), the logged argv showing only read calls (correction 4's definition), and the line `Verdict: PASS for 05-gate-verdict-mode-judges-any-pr-head-without-merging Validation 4` at column 0 above that output; the PR body links to it. (Running-system Validation step 4 of the requirement, in the evidence-file form.)
- [ ] AC18 — Given the finished branch, when `bash scripts/ci-local.sh --affected` and `bash scripts/check-version-bump.sh` run, then both pass (including `check-test-hermetic.sh` on the new leg, `test-result-schemas-split.sh`, `check-doc-currency.sh`, `test-loop-inventory.sh`, `check-prompt-history-refs.sh`, `check-token-budget.sh` and `build-capabilities.sh --check`), the `changelog.d/gate-merge-verdict-mode.md` fragment is present, and no version file (`loomwright/.claude-plugin/plugin.json`, `.claude-plugin/marketplace.json`, `CHANGELOG.md`) is edited — this per-PR lane carries the fragment only and never bumps; and, because `--affected` is a file-name map that may not select it for a skill-doc edit, `bash loomwright/scripts/test-automate-next-step.sh` is also run directly and its surface leg passes with `SURFACE_BASE` unchanged (any mention of the merge call in the helpers row, the §10 paragraph or the inventory row uses the negative form). (Requirement Validation 2.)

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

How this brief honors them: the condition ids are declared once in the gate code and the schema doc carries them in a marked block that AC6 compares against the code (a sync-checking test is used because the doc is a consumer that genuinely needs a static copy for readers); no doc states a condition count (the §10 paragraph points at the schema doc and the code).

## Executable Acceptance
- corpus-task: doc-currency-green
- corpus-task: version-consistent

## File Impact Map

| Group | Files to Modify (lines at base) | Files to Create | Confidence |
|-------|----------------|-----------------|------------|
| gate code | `loomwright/scripts/automate-helpers.sh` (1685 — the condition functions stay beside the one executor `gate_eval()`, the only file §11 sanctions for the merge call; the verdict's own assembler goes to the new family) | `loomwright/scripts/automate-helpers.d/merge-verdict.sh` (library family: `TRUSTED_MERGE_VERDICT` JSON assembly with `jq --arg/--argjson`, the `/verify` row reader) | HIGH |
| gate tests | `loomwright/scripts/test-automate-helpers.sh` (580 — register the part in its closed lists and re-pin `GE_BODY_CKSUM`; the leg's body lives in its own file), `loomwright/scripts/test-automate-helpers.d/05-gate-eval-harness.sh` (214 — the `gate()` / `gate_in()` twin-capture hook for AC2, its one chokepoint), `loomwright/scripts/test-automate-helpers-dispatch.sh` (292 — the library-family exclusion beside `status-stamp`), `loomwright/scripts/fixtures/automate-helpers-help/hdr-gate.golden` (1) | `loomwright/scripts/test-automate-helpers.d/20-merge-verdict.sh` | HIGH |
| schema | `loomwright/docs/RESULT_SCHEMAS.md` (158 — one index heading + pointer), `loomwright/capabilities.json` (2748 — generated: `bash loomwright/scripts/build-capabilities.sh` regenerates `result_schemas[]` from the index; never hand-edited) | `loomwright/docs/result-schemas/trusted-merge-verdict.md` | HIGH |
| docs + release | `loomwright/skills/automate-loop/modes-and-merge-gate.md` (84), `loomwright/skills/automate-loop/helpers.md` (69), `loomwright/docs/loop-inventory/automate-loop.md` (844 — one row appended to its table, the inventory's single home), `loomwright/docs/prompt-token-budgets.json` (83), `loomwright/docs/ARCHITECTURE_CONTRACTS.md` (1072 — the mirror budget row only) | `changelog.d/gate-merge-verdict-mode.md`, `docs/evidence/gate-merge-verdict-live-read.md` | HIGH (budget rows MEDIUM: moved only if `check-token-budget.sh` fails after the doc edits) |

> **Validator-owned surfaces:** `check-doc-currency.sh` (doc surface), `check-token-budget.sh` (`skills/automate-loop` budget — headroom 673 tokens at base, so the two doc edits almost certainly need the `automate-loop` row in `prompt-token-budgets.json` re-baselined to measured + ~10% with its ARCHITECTURE_CONTRACTS mirror row), `build-capabilities.sh --check` (`capabilities.json` from the RESULT_SCHEMAS index), `test-result-schemas-split.sh` (index ↔ split file), `test-loop-inventory.sh` (inventory row shape), `check-prompt-history-refs.sh` (no history reference added to `skills/automate-loop/*.md`; the story goes to the changelog fragment).

**Total estimated files:** 12 modify + 5 create.

## Scope widening
- loomwright/scripts/automate-helpers.d/merge-verdict.sh
- loomwright/scripts/test-automate-helpers.d/05-gate-eval-harness.sh
- loomwright/scripts/test-automate-helpers-dispatch.sh
- loomwright/capabilities.json
- loomwright/docs/prompt-token-budgets.json
- loomwright/docs/ARCHITECTURE_CONTRACTS.md
- docs/evidence/gate-merge-verdict-live-read.md
- accepted: AUT-OVERLAP 2026-12-21

## Touched-file invariants

> Grounded at base `10a146ef5f5d00283cd60e48866843401e290704`. Every worker re-checks the entries for the files in its lanes before hand-back.

- **`loomwright/scripts/automate-helpers.sh`** — keep: `gate-eval`'s stdout is exactly its verdict line plus the pre-verdict notice lines it prints today (`ignored: ` and `merge-overlap: `), stderr keeps `FLAG: bypass_actor` lines via `rsb_emit_flags`; every park text and the park order are unchanged (non-goal), including the refusal loop `for _ge_k in high_risk risk_reasons head_sha base review_decision` and `echo "PARK: ctx_carries_gate_owned_key"`; the one merge stays `"$GH" pr merge --squash --match-head-commit "$head" "$url"` inside `_ge_locked_merge()`, reached only from `gate-eval`'s all-pass branch (`merge-verdict` never calls `_ge_locked_merge`, never `_ge_lock_take`, never writes `.holder`); the `cmd || rc=$?` capture shape under `set -e` ("`cmd || rc=$?` (not `x="$(cmd)"; rc=$?`)"); falsy-safe reads with explicit `has()` (never `//` on a value that may be `false` or `""`, e.g. `if has("ready_sha") and (.ready_sha != null) and (.ready_sha != "")`); condition 7's pin before the helper (`echo "PARK: rules_gate_head_mismatch"`) and `_ge_git`'s env scrubbing apply unchanged in verdict mode; reuse: `_ge_profile`, `_ge_merge_overlap`, `_ge_pr_parts`, `_ge_result_field`, `_ge_protection_class`, `rulesets_required_read`, `rsb_judge` (its `RSB_FLAGS` names feed the verdict's `flags`, never a re-parse of stderr), `checks_rollup_judge`, `JQ="${LOOMWRIGHT_JQ_BIN:-jq}"`; mirror: the family loader shape `_ah_source <name>` between `# >>> automate-helpers.d/<name>.sh` markers, and `_AH_HELP_SEGMENTS="config runfile intake resume hdr-gate …"` unchanged (no new segment); the dispatch `case` gains `merge-verdict)` beside `gate-eval)       gate_eval "$@" ;;`; `gate_eval()`'s header comment names the shared condition functions and the condition-id list (requirement Docs bullet); keep: no new or edited `#   [a-z]` comment line in the bundle — `--help` prints every one (`_ah_bundle | grep -E '^#   [a-z]' | sed 's/^#   /  /'`) into `incidental.golden`, which already holds `gate_eval()`'s `#   cond 2` … `#   cond 9` header lines; write the header note naming the shared condition functions with a single-space `# ` prefix; pinned by: `test-automate-helpers.sh` `GE_BODY_CKSUM="2368588355 43329"` (re-pin with a reason line, AC14), `test-automate-helpers-dispatch.sh`'s `incidental` segment (AC16), `test-automate-next-step.sh` `SURFACE_BASE` (AC15), `test-automate-helpers-dispatch.sh` (`--help` goldens, AC16).
- **`loomwright/scripts/test-automate-helpers.sh`** — keep: the part self-checks — `TAH_PARTS`, `TAH_PREREQ`, `TAH_GROUPS` and the source lines must name every part ("parts sourced … differ from parts selected"); add `20-merge-verdict` to `TAH_PARTS`, its prerequisites `20-merge-verdict:05-gate-eval-harness` plus the three fixture parts AC2 captures from (`05-gate-eval`, `05d-gate-eval-bypass`, `06-gate-eval-tail`, each as its own `TAH_PREREQ` pair — `tah_prereq` loops over every pair), group 1 of `TAH_GROUPS` (where its prerequisites live, so none runs twice), and one `tah_run 20-merge-verdict && . "$TAH_D/20-merge-verdict.sh"` line in `TAH_PARTS` order; `$H` stays the `_ah_bundle` expansion (the new family is inlined automatically); pinned by: its own `tah_want` source-line check.
- **`loomwright/scripts/test-automate-helpers.d/05-gate-eval-harness.sh`** — keep: `gate()` and `gate_in()` set `RUN_OUT`/`RUN_RC`/`RUN_FLAGS` exactly as today ("gate <ctx-json-string> -> sets RUN_OUT/RUN_RC") so every existing assertion is untouched; the twin capture runs `merge-verdict` only when the gate dir is `$GWD` (never a mutant like `$B4_NOMOD`), with the same ctx file, `--root`, env (`e_git_env env PATH="$BIN:$PATH" GH_STUB_DIR=… HOME="$WD/nohome"`) and stub state, appends to a capture file under `$WD`, and runs against a fresh copy of the stub dir (`cp -R "$GH_STUB_DIR"` under `$WD`) so the logs the verdict's reads append — the classify-risk stub's `printf '%s\n' "$*" >> "$GH_STUB_DIR/risk-called.log"`, `rules-called.log`, `overlap-called.log`, `compare.log`, `rulesets.log`, `ruleset-detail.log` — never reach the directory the parts assert on (e.g. 05-gate-eval.sh's `[ ! -f "$GH_STUB_DIR/risk-called.log" ]` after a condition-2 park, 05d's `[ ! -f "$GH_STUB_DIR/ruleset-detail.log" ]`); it is active only while the last word of `$tah_done` is `05-gate-eval`, `05d-gate-eval-bypass` or `06-gate-eval-tail`, so `06c-base-current-lock`'s compare counts and `compare-sleep` waits are never doubled.
- **`loomwright/scripts/test-automate-helpers-dispatch.sh`** — keep: `SEGMENTS="config runfile intake resume hdr-gate …"` unchanged; extend the library exclusion `CMD_FAMS="$(grep -vx status-stamp <<<"$FAMS")"` to also exclude `merge-verdict` (and its comment), so mutation controls 1/2 still run on every command family.
- **`loomwright/scripts/fixtures/automate-helpers-help/hdr-gate.golden`** — mirror: the dispatcher's `#:@ hdr-gate` lines with `#:  ` replaced by two spaces, in order; today one line (`  gate-eval        <pr_url> <ctx.json>`…); the new `merge-verdict` line follows it, column-aligned the same way; pinned by: `test-automate-helpers-dispatch.sh` (byte-for-byte `--help`).
- **`loomwright/capabilities.json`** — keep: generated by `build-capabilities.sh` ("result_schemas[] — the RESULT_SCHEMAS.md index headings"), never hand-edited; regenerate after the index edit; pinned by: `build-capabilities.sh --check` (byte-for-byte).
- **`loomwright/docs/RESULT_SCHEMAS.md`** — mirror: index entry shape `See [result-schemas/<f>](result-schemas/<f>).` under a `## TRUSTED_MERGE_VERDICT` heading equal to the split file's first `## ` heading, placed before `## Cited sub-section anchors`; pinned by `test-result-schemas-split.sh` (A–D) and `build-capabilities.sh` (`SCHEMA_INDEX`).
- **`loomwright/docs/loop-inventory/automate-loop.md`** — mirror: the AL-row shape of its gate row (`| AL-026 | skills/automate-loop/helpers.md | q: The fail-CLOSED trusted auto-merge gate (conditions enumerated in §10) |` — id, source file, quoted needle, trigger, behaviour, kind, owner, test columns); the new row's `q:` needle must be a sentence that exists in the helpers.md row Subtask 2 writes; keep: no positive merge-call text (it is already a `SURFACE_BASE` surface); pinned by: `test-loop-inventory.sh`, `test-loop-inventory-tree.sh`, `test-automate-next-step.sh` `SURFACE_BASE`.
- **`loomwright/skills/automate-loop/modes-and-merge-gate.md`** — keep: §10's opening rule "Execute via the helper, not a re-implementation" — the verdict-mode paragraph points at `docs/result-schemas/trusted-merge-verdict.md` and restates no condition list or count; no new positive merge-call text (a `SURFACE_BASE` surface); stays inside the `automate-loop` token budget or the budget row moves in the same change; pinned by: `check-token-budget.sh`, `check-prompt-history-refs.sh`, `test-automate-next-step.sh` `SURFACE_BASE`.
- **`loomwright/skills/automate-loop/helpers.md`** — mirror: the table row shape of `| \`gate-eval\` | §10 |`; keep: the merge-call mention, if any, in the negative form (helpers.md is not a `SURFACE_BASE` surface); pinned by: `check-token-budget.sh`.
- **`loomwright/docs/prompt-token-budgets.json` / `loomwright/docs/ARCHITECTURE_CONTRACTS.md`** — mirror: `"automate-loop": {"budget": 84734, "measured": 77031` and the row `` | `automate-loop` | 84734 | 77031 | `` move together (measured + ~10%), only if the gate fails.

## Closed enumerations touched

> Sibling greps at base `10a146ef`: `grep -rlF 'ceiling-check' --exclude=CHANGELOG.md --exclude-dir=.supervisor .` → 22 files (the subcommand sibling); `grep -rnF '05d-gate-eval-bypass' --exclude=CHANGELOG.md --exclude-dir=.supervisor .` → 6 hits in 3 files (the test-part sibling); `grep -rlF 'PR_SCORECARD' --exclude=CHANGELOG.md --exclude-dir=.supervisor .` → 5 files (the schema sibling).

- **`merge-verdict`** (sibling: `ceiling-check`) — must be named in:
  - `loomwright/scripts/automate-helpers.sh` — the dispatch `case` table and the `#:@ hdr-gate` usage group — extend.
  - `loomwright/scripts/fixtures/automate-helpers-help/hdr-gate.golden` — the help golden (`ceiling-check` sits in `runfile.golden`, its own segment) — extend.
  - `loomwright/skills/automate-loop/helpers.md` — the helper table, one row per subcommand — extend.
  - `loomwright/docs/loop-inventory/automate-loop.md` — the loop inventory — extend (one row).
  - `loomwright/docs/ARCHITECTURE_CONTRACTS.md`, `docs/result-schemas/automate-run.md`, `commands/automate.md`, `skills/automate-loop/per-item-loop.md`, `automate-next-step.sh` and the golden-run fixtures — no change: they name `ceiling-check` because the per-item loop CALLS it; nothing calls `merge-verdict` (no `/automate` wiring — requirement non-goal 2c).
  - `test-automate-helpers.d/03-intake.sh`, `11-ceiling.sh`, `test-automate-lanes*` — no change: per-subcommand tests, not closed lists.
- **`20-merge-verdict`** (sibling: `05d-gate-eval-bypass`) — must be named in `loomwright/scripts/test-automate-helpers.sh` `TAH_PARTS`, `TAH_PREREQ`, `TAH_GROUPS` and one source line — extend all four. `docs/evidence/gate-condition-4-rulesets-bypass.md` — no change: an evidence narrative, not a list.
- **`TRUSTED_MERGE_VERDICT`** (sibling: `PR_SCORECARD`) — must be named in `loomwright/docs/RESULT_SCHEMAS.md` (index heading) — extend; `loomwright/capabilities.json` (`result_schemas[]`) — regenerate with `build-capabilities.sh`, never hand-edit; its own split doc — create. `pr-scorecard.sh` / `test-pr-scorecard.sh` — no change: that schema's own producer and test.
- **condition status values** `pass` / `fail` / `unreadable` / `not_run` / `not_applicable` and **verify status** `current` / `stale` / `not_run` — new closed sets owned by the new code and the new schema doc only (no sibling exists); the leg reads both from the doc (AC6).

## Pin mutations

| Pin | Mutation (one line, applied to the code the pin protects) |
|-----|-------------------------------------------------------------|
| `loomwright/scripts/test-automate-helpers.d/20-merge-verdict.sh` — AC13(a) no merge from the verdict path | in the bundle copy, append a call to `_ge_locked_merge` at the end of `merge_verdict()` (the stub's `merge.log` gains a line ⇒ red) |
| `loomwright/scripts/test-automate-helpers.d/20-merge-verdict.sh` — AC13(b) `would_merge` only on pass / not_applicable | flip the `would_merge` filter so `not_run` counts as passing (e.g. `"not_applicable"` → `"not_run"` in the all-pass test) ⇒ AC4's no-ctx case reads `true` ⇒ red |
| `loomwright/scripts/test-automate-helpers.d/20-merge-verdict.sh` — AC13(c) / AC2 one implementation | inside one shared condition function, make its park text differ when called from `merge-verdict` (a mode check that appends a suffix) ⇒ the AC2 twin pair for that condition differs ⇒ red |
| `loomwright/scripts/test-automate-helpers.d/20-merge-verdict.sh` — AC6 doc field list | delete the `flags` key from the verdict object's `jq` construction ⇒ the doc lists a key the output lacks — and the converse, add an undocumented key ⇒ red |
| `loomwright/scripts/test-automate-helpers.d/20-merge-verdict.sh` — AC1 zero merge / mutating calls | in the verdict path, add a `"$GH" pr comment` call (or any `--method POST`) ⇒ the argv log shows a mutating call ⇒ red |
| `loomwright/scripts/test-automate-helpers.d/20-merge-verdict.sh` — AC3 earlier reason wins | make the verdict's `park_reason` take the LAST failing condition instead of the first ⇒ `high_risk_diff` ⇒ red |
| `loomwright/scripts/test-automate-helpers.d/20-merge-verdict.sh` — AC4 drain-backed `not_run` | make the no-ctx branch evaluate condition 1 against an empty ctx instead of reporting `not_run` ⇒ status `fail` ⇒ red |
| `loomwright/scripts/test-automate-helpers.d/20-merge-verdict.sh` — AC5 current / stale | flip `current` → `stale` in the verify reader's head comparison ⇒ red |
| `loomwright/scripts/test-automate-helpers.d/20-merge-verdict.sh` — AC7 gate-owned key | delete `merge_overlap` from the `for _ge_k in …` refusal list ⇒ a ctx carrying it is not refused ⇒ red |
| `loomwright/scripts/test-automate-helpers.d/20-merge-verdict.sh` — AC8 base mismatch | flip the base comparison `!=` → `=` in condition 2's base function ⇒ red |
| `loomwright/scripts/test-automate-helpers.d/20-merge-verdict.sh` — AC9 pin before helper | delete the `rules_gate_head_mismatch` early return in condition 7's function ⇒ the rules stub's call log is non-empty ⇒ red |
| `loomwright/scripts/test-automate-helpers.d/20-merge-verdict.sh` — AC10 literal text | build the `reason` field by string interpolation instead of `--arg` ⇒ the `"` / newline fixture is not valid JSON ⇒ red |
| `loomwright/scripts/test-automate-helpers.d/20-merge-verdict.sh` — AC11 unreadable status | map a failed first `gh pr view` to status `fail` instead of `unreadable` ⇒ red |
| `loomwright/scripts/test-automate-helpers.d/20-merge-verdict.sh` — AC12 jq first | delete the jq-availability check at the top of `merge_verdict()` ⇒ stdout or stderr shape changes ⇒ red |
| `loomwright/scripts/test-automate-helpers-dispatch.sh` — AC16 help golden | delete the `#:  merge-verdict` line in `loomwright/scripts/automate-helpers.sh` ⇒ `--help` differs from `hdr-gate.golden` ⇒ red |
| `loomwright/scripts/test-automate-helpers.d/20-merge-verdict.sh` — AC2 empty-capture floor | delete the twin-capture call in `gate()` in `loomwright/scripts/test-automate-helpers.d/05-gate-eval-harness.sh` ⇒ zero pairs < the grepped floor ⇒ red |
| `loomwright/scripts/test-automate-helpers.sh` — `GE_BODY_CKSUM` | any one-line edit inside `gate_eval()` after the re-pin ⇒ cksum differs ⇒ red |

## Subtask Structure

| # | Title | Acceptance Criteria Subset | Est. Files (modify/create) | Skills | Status |
|---|-------|---------------------------|---------------------------|--------|--------|
| 1 | Factor the gate's conditions into shared functions; add `merge-verdict`, its library family, schema doc + index + capabilities, the test leg and the dispatch/help updates | AC1–AC16 | 7 modify, 3 create | `skills/unit-testing/SKILL.md`, `skills/error-handling/SKILL.md` | LAUNCHABLE |
| 2 | §10 verdict-mode paragraph, helpers row, loop-inventory row, budget re-baseline if needed, changelog fragment, live-read evidence | AC17, AC18 + the requirement's Docs bullet | 5 modify, 2 create | `skills/automate-loop/SKILL.md` | BLOCKED (by #1) |

### Subtask Contracts

```yaml
# Subtask 1
provides:
  - {kind: "symbol", path: "loomwright/scripts/automate-helpers.sh", name: "merge_verdict"}
  - {kind: "symbol", path: "loomwright/scripts/automate-helpers.sh", name: "merge-verdict"}
  - {kind: "file", path: "loomwright/scripts/automate-helpers.d/merge-verdict.sh"}
  - {kind: "file", path: "loomwright/scripts/test-automate-helpers.d/20-merge-verdict.sh"}
  - {kind: "file", path: "loomwright/docs/result-schemas/trusted-merge-verdict.md"}
  - {kind: "symbol", path: "loomwright/docs/result-schemas/trusted-merge-verdict.md", name: "TRUSTED_MERGE_VERDICT"}
  - {kind: "symbol", path: "loomwright/docs/RESULT_SCHEMAS.md", name: "TRUSTED_MERGE_VERDICT"}
  - {kind: "symbol", path: "loomwright/capabilities.json", name: "TRUSTED_MERGE_VERDICT"}
  - {kind: "symbol", path: "loomwright/scripts/fixtures/automate-helpers-help/hdr-gate.golden", name: "merge-verdict"}
  - {kind: "symbol", path: "loomwright/scripts/test-automate-helpers.sh", name: "20-merge-verdict"}
requires: []
lanes:
  - "loomwright/scripts/automate-helpers.sh"
  - "loomwright/scripts/automate-helpers.d/merge-verdict.sh"
  - "loomwright/scripts/test-automate-helpers.sh"
  - "loomwright/scripts/test-automate-helpers.d/05-gate-eval-harness.sh"
  - "loomwright/scripts/test-automate-helpers.d/20-merge-verdict.sh"
  - "loomwright/scripts/test-automate-helpers-dispatch.sh"
  - "loomwright/scripts/fixtures/automate-helpers-help/hdr-gate.golden"
  - "loomwright/docs/result-schemas/trusted-merge-verdict.md"
  - "loomwright/docs/RESULT_SCHEMAS.md"
  - "loomwright/capabilities.json"
external_requires: []

# Subtask 2
provides:
  - {kind: "symbol", path: "loomwright/skills/automate-loop/modes-and-merge-gate.md", name: "merge-verdict"}
  - {kind: "symbol", path: "loomwright/skills/automate-loop/helpers.md", name: "merge-verdict"}
  - {kind: "symbol", path: "loomwright/docs/loop-inventory/automate-loop.md", name: "merge-verdict"}
  - {kind: "file", path: "changelog.d/gate-merge-verdict-mode.md"}
  - {kind: "file", path: "docs/evidence/gate-merge-verdict-live-read.md"}
requires:
  - {from: "1", kind: "symbol", path: "loomwright/scripts/automate-helpers.sh", name: "merge-verdict"}
  - {from: "1", kind: "file", path: "loomwright/docs/result-schemas/trusted-merge-verdict.md"}
lanes:
  - "loomwright/skills/automate-loop/modes-and-merge-gate.md"
  - "loomwright/skills/automate-loop/helpers.md"
  - "loomwright/docs/loop-inventory/automate-loop.md"
  - "loomwright/docs/prompt-token-budgets.json"
  - "loomwright/docs/ARCHITECTURE_CONTRACTS.md"
  - "changelog.d/gate-merge-verdict-mode.md"
  - "docs/evidence/gate-merge-verdict-live-read.md"
external_requires:
  - "one open PR on one of the owner's GitHub repos and a local checkout at its head (AC17 live read; GET/GraphQL-query reads only)"
```

**Implementation notes for Subtask 1 (binding where they restate the requirement; the rest is guidance):**
- **One declared condition list.** The gate code declares the ordered condition ids once (e.g. a `_GE_CONDITION_IDS` variable beside `gate_eval()`); both modes iterate it through one runner; `gate-eval` stops at the first non-`pass`/`not_applicable` and prints `PARK: <reason>` exactly as today, then (all pass) calls `_ge_locked_merge`; `merge-verdict` runs every id. Each condition function sets a status and a reason (the park text) and never prints the verdict itself. Ids must let the no-ctx case report the drain-backed parts separately from the live parts of the same numbered condition (condition 2's `ready_sha` head check vs its base check; condition 5's checks vs its rubric read), and include the pre-checks (`ctx_carries_gate_owned_key` / `ctx_unreadable`, the profile `merge_disabled_by_profile`). Condition 9 is the compare read only; under `gate-eval` it is still evaluated INSIDE the lock, immediately before the merge, as today.
- **Status from inputs, reason from the gate.** A condition whose own read (or an upstream read it consumes, e.g. the live head/base from the first `gh pr view`) failed reports `unreadable` while its `reason` stays the exact text `gate-eval` would print; a drain-backed condition with no `--ctx` reports `not_run`; an absent rubric line reports `not_applicable`. `gate-eval` treats every non-`pass`/`not_applicable` the same way it does today (park), so this mapping never changes a gate decision.
- **No ctx.** Without `--ctx`, `trust_unprotected` reads as `false` from the ctx side (the profile's `trust_unprotected` still ORs in, as in `gate-eval`), and the gate-owned-key refusal is `not_applicable`. With `--ctx`, the ctx is read and refused exactly as `gate-eval` does (`ctx not found` dies non-zero, as `gate-eval` does).
- **Output.** `pr_url`, `head_sha` (live head judged, or `null`), `base` (the live base, or `null`), `ts`, `would_merge`, `park_reason`, `conditions[]` (`id`, `status`, `reason` — `null` on pass), `flags` (`RSB_FLAGS` names, an array), `verify` (`status`, `run_dir`, `counts_row`); built only with `jq -n --arg/--argjson`. Exit 0 whenever a verdict is printed; jq missing ⇒ one stderr line, empty stdout, non-zero (checked first, before any read).
- **No positive `gh pr merge --squash` text** in the family file, the leg or the schema doc (the leg builds the pattern from pieces, like `MC_PIECE_A="gh pr merge"; MC_PIECE_B="--squash"`); a mention in the schema doc sits on a line with `never`/`not`.
- **Schema doc** `docs/result-schemas/trusted-merge-verdict.md`: starts with `## TRUSTED_MERGE_VERDICT`; field table; a marked block listing the condition ids in gate order (read by AC6); the status enums; `would_merge` rule; the read-only contract (correction 4, including that GraphQL reads are POSTs carrying a `query`); condition 9's unlocked point-in-time read; the `/verify` row's format and the honest note that no current producer writes it (correction 3, owner decision 2026-12-21); the jq-missing behaviour; that a `would_merge: true` still requires the owned drain's ctx, so a Judge winner without one is always `false`.

## Context Pack

### Pack 1
- check: bash loomwright/scripts/test-automate-helpers.sh --all && bash loomwright/scripts/test-automate-helpers-dispatch.sh && bash loomwright/scripts/test-automate-next-step.sh
- loomwright/scripts/automate-helpers.sh:405-680 — `gate_eval()`'s header comment: every condition, park reason and the order (update it to name the shared condition functions)
- loomwright/scripts/automate-helpers.sh:814-854 — `_ge_locked_merge`: condition 9 and the one merge, under the lock
- loomwright/scripts/automate-helpers.sh:856-1575 — `gate_eval()` body: the code to factor
- loomwright/scripts/automate-helpers.sh:85-110 — the `#:@ hdr-gate` usage group
- loomwright/scripts/automate-helpers.sh:170-240 — `_ah_source` / `_ah_bundle` / `_ah_usage` and `_AH_HELP_SEGMENTS`
- loomwright/scripts/automate-helpers.sh:1608-1683 — the dispatch `case`
- loomwright/scripts/gate-ruleset-bypass.sh:45-70 — `RSB_FLAGS` and the other `rsb_judge` outputs
- loomwright/scripts/test-automate-helpers.d/05-gate-eval-harness.sh:150-214 — `reset_live`, `pass_ctx`, `gate()`, `gate_in()`, `merges()`
- loomwright/scripts/test-automate-helpers.sh:280-400 — the stub `gh` (what it answers and logs)
- loomwright/scripts/test-automate-helpers.sh:410-470 — `TAH_PARTS` / `TAH_PREREQ` / `TAH_GROUPS`
- loomwright/scripts/test-automate-helpers.sh:540-570 — `GE_BODY_CKSUM` and its re-pin comment convention
- loomwright/scripts/test-automate-helpers-dispatch.sh:105-120 — `CMD_FAMS` library exclusion
- loomwright/scripts/test-automate-next-step.sh:3082-3105 — `SURFACE_BASE` / `surface_list`

### Pack 2
- check: bash scripts/ci-local.sh --affected && bash scripts/check-version-bump.sh
- loomwright/skills/automate-loop/modes-and-merge-gate.md:24-30 — §10's opening (where the verdict-mode paragraph points at the schema doc)
- loomwright/skills/automate-loop/helpers.md:31-31 — the `gate-eval` row the `merge-verdict` row sits beside
- loomwright/docs/loop-inventory/automate-loop.md:48-48 — AL-026, the gate-eval row's shape
- loomwright/docs/prompt-token-budgets.json:24-24 — the `automate-loop` budget entry
- changelog.d/README.md:15-30 — fragment format

## Parallelism Analysis

### Dependency Graph
```
Subtask 2 ──→ Subtask 1
```

### File Overlap Matrix

| Group A | Group B | Overlapping Files | Serialize? |
|---------|---------|-------------------|------------|
| Subtask 1 | Subtask 2 | none (Subtask 2 needs Subtask 1's subcommand and schema doc to describe them) | YES (requires) |

### Batch Plan
- **Batch 1:** Subtask 1
- **Batch 2:** Subtask 2 (after Subtask 1)
- **Recommended workers:** 1
- **Estimated batches:** 2

## Skill References

| Subtask | Skills |
|---------|--------|
| 1 | `skills/unit-testing/SKILL.md`, `skills/error-handling/SKILL.md`, `skills/automate-loop/SKILL.md` (§10/§11) |
| 2 | `skills/automate-loop/SKILL.md` |

## Risk Assessment

| Risk | Impact | Mitigation |
|------|--------|------------|
| Refactoring the sole merge executor changes a gate decision, a park text or the order | HIGH | Every existing gate part must pass with no expected value edited (AC14); AC2's twin capture compares the two modes on every fixture; only `GE_BODY_CKSUM` is re-pinned, with a reason line; `classify-risk.sh` marks the diff high-risk, so the owner merges it |
| A verdict path reaches the merge or the lock | HIGH | `merge-verdict` never calls `_ge_locked_merge`; AC1 logs zero merge calls; mutant AC13(a) proves the check bites |
| A verdict read as authority | MEDIUM | `would_merge: true` needs the owned drain's ctx; without it the drain-backed conditions are `not_run` ⇒ always `false` (AC4, mutant AC13(b)); the schema doc says so |
| Feasibility (Phase 2.5): requirement premises stale — `base_not_main` retired, conditions 8/9 added, no `/verify` producer, GraphQL reads are POSTs | MEDIUM | Corrections 1–4 in `## Task`; correction 3 decided by the owner 2026-12-21; ACs 1, 8 and the schema doc written to the corrected facts |
| Feasibility (Phase 2.5): `skills/automate-loop` token budget has 673 tokens of headroom | MEDIUM | Keep the §10 paragraph and the helpers row short and point at the schema doc; if `check-token-budget.sh` fails, re-baseline the `automate-loop` row to measured + ~10% in `prompt-token-budgets.json` and its ARCHITECTURE_CONTRACTS mirror in the same change |
| Feasibility (Phase 2.5): files outside the item's Touches (family file, harness part, dispatch test, capabilities.json, budget rows, evidence file) | MEDIUM | Recorded in `## Scope widening` as `pending-coordinator` for the coordinator's scope re-gate |
| AC2 twin capture misses fixtures silently (a capture that records nothing reads green) | MEDIUM | The leg fails below a minimum pair count tied to the distinct condition park reasons those parts exercise; the capture runs only for `$GWD` |
| Running `merge-verdict` after `gate-eval` in the twin perturbs a later assertion's stub state | HIGH | The verdict's reads DO append stub logs (`risk-called.log`, `rules-called.log`, `overlap-called.log`, `compare.log`, `rulesets.log`, `ruleset-detail.log`) and existing parts assert their absence or count; so the twin runs against a fresh `cp -R` of `$GH_STUB_DIR` under `$WD`, only during the 05 / 05d / 06 parts, and AC14 (no expected value edited) is the proof |
| Feasibility (Phase 2.5) check 4: Subtask 1 carries the whole `gate_eval()` refactor, the verdict, the schema doc and a large leg in one worker's context | MEDIUM | Work in order with a checkpoint: (1) shared condition functions + runner, `gate-eval` unchanged — every existing gate part green and `GE_BODY_CKSUM` re-pinned (AC14) before anything else; (2) `merge-verdict` + family file + schema doc/index/capabilities; (3) the leg and the twin capture; keep the leg's checks table-driven over the doc's lists rather than restated |
| The `/verify` reader has no live producer | LOW | Owner decision 2026-12-21: shipped stub-tested; the schema doc says it reads `not_run` until a head-keyed producer exists |

## Configuration
- **Workers:** 1
- **Mode:** sequential
- **Estimated batches:** 2
- **Base Branch:** main
- **Split reason:** context-bound

## Handoff
```
/supervisor job: .supervisor/jobs/pending/2026-12-21-gate-merge-verdict-mode.md
```

## Outcome
- **Status:** completed
- **Completed:** 2026-12-22T03:40:00Z
- **PR:** https://github.com/vikashruhilgit/loomwright/pull/1268
- **Branch:** feature/gate-merge-verdict-mode
- **Files changed:** 18 (this item's own commits, 3d68a82f..HEAD)
- **Heal loop ran:** true
- **Heal decision:** PASS
- **Heal iterations:** 3
- **Red team advisory:** disabled
- **Until-mergeable dispatched:** false
- **Test guard:** armed
- **Summary:** Added the read-only `automate-helpers.sh merge-verdict`, which runs gate-eval's own shared condition functions and prints one TRUSTED_MERGE_VERDICT JSON object. It never merges, never takes the merge lock and makes no mutating gh call. gate-eval's decisions and park texts are unchanged. Phase 4.5 took 3 heal rounds plus a final-fix verification (PASS). Fixes: a non-object --ctx crash, a cond6 status/reason, wider twin coverage, MV12/MV15 pins that did not bite, the test-park-plain harvest after the `_ge_park` refactor, a grep -q ratchet hit, and a pre-existing stub-gh race that made 06c W5 flaky. CI green on 50a0fe2d. PR #1268 is stacked on #1266 (L7). The until-mergeable drain was not dispatched: the /automate lane owns its drain (auto_review false).

## Not verified
- **merge-verdict against a live GitHub PR** — needs real gh auth and a real PR; covered by subtask 2's AC17 live read (docs/evidence/gate-merge-verdict-live-read.md) (subtask 1)
- **verify row from a real /verify producer run** — no current producer writes .supervisor/verify; tested with fixtures only (subtask 1)
- **verdict mode on a real repo's classify-risk / rules-gate-verdict** — exercised only through test stubs, apart from the one live read (subtask 1)
- **ci-local --affected suite test-automate-helpers.sh** — an early pool run failed W5 (root-caused in heal round 3 to a stub race and fixed; CI is now green) (subtask 1)
- **PR body link to docs/evidence/gate-merge-verdict-live-read.md** — added by FINALIZE (the PR body's ## Evidence section lists it) (subtask 2)
