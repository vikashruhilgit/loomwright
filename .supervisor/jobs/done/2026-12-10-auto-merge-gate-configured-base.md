# Supervisor Job: The auto-merge gate uses the configured base branch, not a literal `main`

## Environment
- **Project:** ~/studio-work/loomwright-lanes/automate-2026-12-09-005520/L4
- **CLAUDE.md:** ✓ Found (fresh)
- **Git:** clean (0 files), branch: main
- **GitHub CLI:** ✓ Authenticated
- **Blockers:** 0 | **Warnings:** 0
- **Source requirement:** .supervisor/requirements/2026-12-05-093302-auto-merge-gate-uses-the-configured-base-branch.md
- **Base commit:** 48b5ab8e93de066a8e2e72d58d9ad57f9e1a4144

## Feasibility

| # | Check | Verdict | Detail |
|---|-------|---------|--------|
| 1 | Tech Stack Compatibility | GO | Bash + jq, same as the rest of `automate-helpers.sh`; no new dependency |
| 2 | Dependency Availability | GO | The resolver `loomwright/scripts/resolve-base-branch.sh` already exists, and condition 6 already calls it |
| 3 | Architecture Fit | GO | Moves condition 6's existing base-resolution block up into condition 2. The gate stays self-resolving and fail-CLOSED |
| 4 | Scope vs Supervisor Capability | GO | One function, its tests, one doc paragraph, 3 golden fixture setups: single subtask |
| 5 | Hard Blockers | CAUTION | The plan needs files outside the requirement's `## Touches`: `test-automate-helpers.d/05-gate-eval.sh` (the cond-2/cond-6 legs live in that part file, not the runner), three golden fixtures' new `setup` files, and the loop-inventory row AL-417. Asked once at Phase 6 (`LP-SCOPE`); this lane records them `pending-coordinator` |

**Overall Verdict:** CAUTION

## Task
**Goal:** Make `gate-eval` condition 2 accept a PR whose live `baseRefName` equals the base `resolve-base-branch.sh` resolves, instead of the literal `main`. Resolve the base once in condition 2, and have condition 6 reuse it.

**Problem Statement:**
An owner whose repos use a base branch other than `main` (e.g. `development`) needs `--auto-merge` to be able to fire on those repos.
Currently `gate_eval` condition 2 hard-codes `if [ "$live_base" != "main" ]; then echo "PARK: base_not_main"`, so every auto-merge on a `development`-based repo parks, whatever else holds. Condition 6 already resolves the base correctly through the sibling `resolve-base-branch.sh --repo <root>` (`base_branch_unresolved` / `base_branch_mismatch`). The literal check is therefore redundant where the base is `main` and wrong everywhere else.
Success looks like this: on a `development`-resolving repo, a PR into `development` with every other condition holding MERGEs. A PR into any other base parks `base_branch_mismatch`, an unresolvable base parks `base_branch_unresolved` (never a `main` fallback), and `main` repos behave exactly as today.

## Acceptance Criteria
**Happy path**
- [ ] 1. Given a repo whose `resolve-base-branch.sh` resolves `development` (`.supervisor/config.json {"base_branch":"development"}`, `refs/remotes/origin/development` present) and a PR whose live `baseRefName` is `development`, when `gate-eval` runs with every other condition holding, then condition 2 holds and the gate prints `MERGE` (one `gh pr merge --squash --match-head-commit` call). `classify-risk.sh` receives `origin/development`.
- [ ] 2. Given a repo resolving `main` and a PR into `main`, when `gate-eval` runs, then the result is unchanged from today: every existing `test-automate-helpers.sh` gate leg and every `test-automate-golden.sh` `gate-eval-*` fixture keeps its current expected output byte-for-byte (`expected.out` / `expected.md` untouched).

**Fail closed**
- [ ] 3. Given a PR whose base is not the resolved base (a PR into `main` on a `development` repo, or a PR into a feature branch on a `main` repo), when `gate-eval` runs, then it prints `PARK: base_branch_mismatch` before any merge (zero merge calls). Because the check now lives in condition 2, it parks before condition 3 is read: a leg with `reviewDecision: CHANGES_REQUESTED` and a mismatched base still prints `base_branch_mismatch`, not `review_decision_blocking`.
- [ ] 4. Given the base cannot be resolved (resolver absent, invalid configured base such as `bad..name`, no config / no origin/HEAD / gh names nothing), when `gate-eval` runs, then it prints `PARK: base_branch_unresolved`. There is no fallback to `main` and no merge.
- [ ] 5. Condition 2 resolves the base once and condition 6 reuses that value. The `gate_eval()` body contains exactly ONE invocation of the sibling `resolve-base-branch.sh`, and condition 6 passes `origin/$base_b` (the value condition 2 resolved and checked) to `classify-risk.sh`. So the two conditions can never disagree about the base.

**Must not change**
- [ ] 6. The other six conditions (1, 3, 4, 5, 6's high-risk judgment, 7), the `ctx_carries_gate_owned_key` refusal and `--match-head-commit` are unchanged. The only deliberate `gate_eval()` body change is this move, and `test-automate-helpers.sh`'s `GE_BODY_CKSUM` is re-pinned to the new body in the same change, with its "Last re-pin:" comment naming this change.
- [ ] 7. The `PARK: base_not_main` string is removed from code, docs and fixtures in the same change. Afterwards `grep -rn "base_not_main" --exclude-dir=.git --exclude-dir=.supervisor --exclude=CHANGELOG.md . | grep -v '^./docs/evidence/base-branch-configurable.md'` prints nothing. The two excluded files are historical records of earlier releases and are not edited. The new `changelog.d/auto-merge-configured-base.md` fragment describes the retired check in words ("the literal-`main` base check"), never by the literal reason string, so the grep stays empty. The prose that described the literal check ("base == `main`", "a non-`main` base", "cond 2 has already required it to be `main`") is rewritten to name the resolved base: in `modes-and-merge-gate.md` §10 condition 2, in the `gate_eval` header comments and in the loop-inventory AL-417 row. Comments that say condition 6 resolves the base are rewritten to say condition 2 resolves it, at all five sites a repo grep for `condition 6 resolves` / `cond 6 resolves` / `condition 6's resolver` finds: `test-automate-helpers.d/07-rules-gate.sh` ("condition 6's resolver answers", "# cond 6 resolves its base on disk" twice), `test-automate-helpers.d/05-gate-eval-harness.sh` ("condition 6 resolves" and the inline `# cond 6's base: the REAL one resolver`, which becomes cond 2's; its "condition 6 must pass the RESOLVED remote-tracking base" line stays true and is kept), and the `setup` files of `gate-eval-merge`, `gate-eval-high-risk-diff-park` and `gate-eval-rules-gate-head-mismatch-park`. Afterwards that grep finds no comment naming condition 6 as the resolver. These are comment-only edits; no leg assertion changes.
- [ ] 8. Given the finished change, when `bash scripts/ci-local.sh --affected` runs, then it exits 0. `bash loomwright/scripts/test-automate-golden.sh`, `bash loomwright/scripts/test-automate-next-step.sh` and `bash loomwright/scripts/test-automate-helpers-dispatch.sh` also pass in full. They run the real gate, or pin the `--help` text the header comments feed, and `--affected` maps by file name, not by behavior.

## Scope widening
- loomwright/scripts/test-automate-helpers.d/05-gate-eval.sh
- loomwright/scripts/fixtures/automate-golden/gate-eval-checks-not-green-park/setup
- loomwright/scripts/fixtures/automate-golden/gate-eval-review-decision-blocking-park/setup
- loomwright/scripts/fixtures/automate-golden/gate-eval-unprotected-branch-park/setup
- loomwright/docs/loop-inventory/automate-loop.md
- loomwright/scripts/test-automate-helpers.d/07-rules-gate.sh
- loomwright/scripts/fixtures/automate-golden/gate-eval-merge/setup
- loomwright/scripts/fixtures/automate-golden/gate-eval-high-risk-diff-park/setup
- loomwright/scripts/fixtures/automate-golden/gate-eval-rules-gate-head-mismatch-park/setup
- loomwright/scripts/test-automate-helpers.d/05-gate-eval-harness.sh
- accepted: LP-SCOPE 2026-12-10

## Executable Acceptance
- corpus-task: doc-currency-green
- corpus-task: version-consistent

## Touched-file invariants

> Grounded at base `48b5ab8e93de066a8e2e72d58d9ad57f9e1a4144`. Every worker re-checks the entries for the files in its lanes before hand-back.

- **`loomwright/scripts/automate-helpers.sh`** (`gate_eval`):
  - **Keep:**
    - The resolver call shape exactly as condition 6 has it today: sibling lookup, never PATH, stdin closed, stderr dropped, failure folded into an `||` list so `set -e` never aborts: `base_b="$(bash "$rbb_bin" --repo "$root" </dev/null 2>/dev/null)" || rbb_rc=$?`, with `rbb_rc=127` when the file is not readable.
    - Fail-CLOSED order inside condition 2: `ready_sha_missing` first, then `head_sha_moved`, then the base checks. The resolver must run after the head checks, so a moved head still parks `head_sha_moved`.
    - The two reason strings verbatim: `echo "PARK: base_branch_unresolved"; return 0` and `echo "PARK: base_branch_mismatch"; return 0`.
    - Condition 4's protection read still uses the live base, `branches/$live_base/protection`. After condition 2 it equals the resolved base.
    - Condition 6 keeps `risk_json="$(bash "$risk_bin" "origin/$base_b" "$live_head" --root "$root" 2>/dev/null)"`, the remote-tracking ref (never a bare local branch).
  - **Reuse:** condition 6's existing `local rbb_bin base_b="" rbb_rc=0` block, moved rather than rewritten. The moved `local rbb_bin base_b="" rbb_rc=0` declaration now sits in condition 2; bash `local` is function-scoped, so `base_b` stays visible in condition 6.
  - **Mirror:**
    - **The FIRST line of every `#   cond N` header block stays byte-identical.** `automate-helpers.sh --help` prints every `^#   [a-z]` comment line, and `loomwright/scripts/fixtures/automate-helpers-help/incidental.golden` pins them (`  cond 2  \`gh pr view <url> --json headRefOid,baseRefName,statusCheckRollup\` (this combined`, `  cond 6  the gate ITSELF resolves \`<base>\` with the sibling`). Make every placement edit on the continuation lines (`#           …`), which `--help` does not print, and add no new `#   <lowercase>` line.
    - The header comment's per-condition block (`#   cond 2  \`gh pr view <url> --json headRefOid,baseRefName,statusCheckRollup\``) and the cond 6 header text (`#   cond 6  the gate ITSELF resolves \`<base>\` with the sibling`) must describe the new placement.
    - The PARK-reason history comment (`# Every PARK reason from the pre-self-resolving gate is preserved verbatim:`) must drop `base_not_main` and say the literal-`main` reason was retired into the resolved-base check.
    - The cond 4 inline comment `(cond 2 has already required it to be \`main\`)` must say "the resolved base".
  - **Fired by:** `automate-next-step.sh` (the `/automate` driver's GATE step) and `automate-helpers.sh gate-eval` (the `case` arm dispatching `gate-eval`).
  - **Pinned by:**
    - `loomwright/scripts/test-automate-helpers.sh`: `GE_BODY_CKSUM="1868212365 38372"` (the `gate_eval()` body cksum; re-pin deliberately).
    - The gate legs in `test-automate-helpers.d/05-gate-eval.sh`, `06-gate-eval-tail.sh` and `07-rules-gate.sh`.
    - `loomwright/scripts/test-automate-golden.sh` (`gate-eval-*` fixtures).
    - `loomwright/scripts/test-automate-helpers-dispatch.sh` against `loomwright/scripts/fixtures/automate-helpers-help/incidental.golden` (the `--help` text built from the `#   cond N` first lines; must stay green with the golden unedited).
    - `loomwright/scripts/test-automate-next-step.sh` (`02-branches.sh` B16c control: `gate-eval PARK: unprotected_branch`).
- **`loomwright/scripts/test-automate-helpers.sh`** — **Keep:** the body-extraction line `ge_got="$(awk '/^gate_eval\(\) \{/ { on = 1 } on { print } on && /^}/ { exit }' "$HERE/automate-helpers.sh" | cksum | tr -s ' \t' ' ')"` unchanged. **Edit:** only `GE_BODY_CKSUM` and its "Last re-pin:" comment.
- **`loomwright/scripts/test-automate-helpers.d/07-rules-gate.sh`**, **`loomwright/scripts/test-automate-helpers.d/05-gate-eval-harness.sh`** and the golden `setup` files of `gate-eval-merge`, `gate-eval-high-risk-diff-park` and `gate-eval-rules-gate-head-mismatch-park` — **Keep:** comment-only edits (the anchors `condition 6's resolver answers` and `# cond 6 resolves its base on disk` in 07-rules-gate.sh, `condition 6 resolves` in the harness); no leg assertion, no executed line and no fixture expectation changes. The R8/R11a'/R11b legs in 07-rules-gate.sh still assert the same park reasons. With the resolver in cond 2, a base that does not resolve now parks before cond 7 exactly as it did before cond 7 at cond 6. **Pinned by:** `loomwright/scripts/test-automate-helpers.sh` (runner) and `loomwright/scripts/test-automate-golden.sh`.
- **`loomwright/scripts/test-automate-helpers.d/05-gate-eval.sh`** (part file sourced by the runner):
  - **Keep:** the shared harness idioms (`gate "$(pass_ctx)"`, `reset_live`, `merges`, `"$GH_STUB_DIR/pr-view.json"`, `"$GH_STUB_DIR/risk-called.log"`) and the `ok`/`no` reporters. Every config file a leg writes to `"$E_ROOT/.supervisor/config.json"` is removed again (`rm -f "$E_ROOT/.supervisor/config.json"`), and any `origin/development` ref a leg creates is deleted, so later legs see the harness default (origin/HEAD → origin/main).
  - **Reuse:** the existing cond-6 base legs block (`# --- Condition 6's diff BASE is self-resolved through the sibling resolve-base-branch.sh`). Re-home its comment to condition 2 and add the new legs beside it. The parts refuse standalone runs (SG1: `cd "$X" || exit 1`), so do not add a cd group without that guard.
- **`loomwright/scripts/fixtures/automate-golden/gate-eval-merge/setup`** (read-only model for the three new setups):
  - **Mirror:** its origin/HEAD lines `git update-ref refs/remotes/origin/main main` and `git symbolic-ref refs/remotes/origin/HEAD refs/remotes/origin/main`. The runner sources `setup` in the scratch root after `git init -q . && git symbolic-ref HEAD refs/heads/main`, so a new setup needs one commit first (and its comment says "condition 2 resolves the base", not condition 6) (`git commit -q --allow-empty -m base`) and `HEAD` in place of `main` as the update-ref target.
  - **Keep:** `expected.out`, `expected.md` and `gh.stub` of every `gate-eval-*` fixture byte-for-byte. The probe below showed the setups alone make them green again.

## Pin mutations

| Pin | Mutation (one line, applied to the code the pin protects) |
|-----|-------------------------------------------------------------|
| `loomwright/scripts/test-automate-helpers.d/05-gate-eval.sh` — new leg "resolved `development` + PR into `development` ⇒ MERGE" | flip `if [ "$base_b" != "$live_base" ]; then` → `if [ "main" != "$live_base" ]; then` in `loomwright/scripts/automate-helpers.sh` |
| `loomwright/scripts/test-automate-helpers.d/05-gate-eval.sh` — new leg "base mismatch + `CHANGES_REQUESTED` ⇒ `base_branch_mismatch` (parks in cond 2, before cond 3)" | move the resolver block back below condition 5 (the pre-change placement) in `loomwright/scripts/automate-helpers.sh` — the leg then prints `review_decision_blocking` |
| `loomwright/scripts/test-automate-helpers.d/05-gate-eval.sh` — existing leg "PR into `main` on a `development` repo ⇒ `base_branch_mismatch`, classify-risk.sh never called" | flip `echo "PARK: base_branch_mismatch"; return 0` → `:` in `loomwright/scripts/automate-helpers.sh` (the `if` body stays parseable) |
| `loomwright/scripts/test-automate-helpers.d/05-gate-eval.sh` — re-homed leg "PR into `develop` (feature branch) on a `main` repo ⇒ `base_branch_mismatch`" (replaces the `base_not_main` leg) | flip `if [ "$base_b" != "$live_base" ]; then` → `if false; then` in `loomwright/scripts/automate-helpers.sh` |
| `loomwright/scripts/test-automate-helpers.sh` — `GE_BODY_CKSUM` | any one-line edit inside `gate_eval()` in `loomwright/scripts/automate-helpers.sh` (e.g. flip `echo "PARK: base_branch_unresolved"; return 0` → `echo "PARK: base_branch_unresolved" ; return 0`) |

## Subtask Structure

| # | Title | Acceptance Criteria Subset | Est. Files (modify/create) | Skills | Status |
|---|-------|---------------------------|---------------------------|--------|--------|
| 1 | Resolve the base once in gate-eval cond 2, reuse in cond 6; tests, fixtures, docs | all | 10 modify, 4 create | `skills/automate-loop/SKILL.md` §10 (`modes-and-merge-gate.md`), `skills/unit-testing/SKILL.md` | LAUNCHABLE |

### Subtask Contracts

```yaml
# Subtask 1
provides:
  - {kind: "symbol", path: "loomwright/scripts/automate-helpers.sh", name: "gate_eval"}
  - {kind: "file", path: "loomwright/scripts/fixtures/automate-golden/gate-eval-checks-not-green-park/setup"}
  - {kind: "file", path: "loomwright/scripts/fixtures/automate-golden/gate-eval-review-decision-blocking-park/setup"}
  - {kind: "file", path: "loomwright/scripts/fixtures/automate-golden/gate-eval-unprotected-branch-park/setup"}
  - {kind: "file", path: "changelog.d/auto-merge-configured-base.md"}
requires: []
lanes:
  - "loomwright/scripts/automate-helpers.sh"
  - "loomwright/scripts/test-automate-helpers.sh"
  - "loomwright/scripts/test-automate-helpers.d/05-gate-eval.sh"
  - "loomwright/scripts/fixtures/automate-golden/gate-eval-checks-not-green-park/setup"
  - "loomwright/scripts/fixtures/automate-golden/gate-eval-review-decision-blocking-park/setup"
  - "loomwright/scripts/fixtures/automate-golden/gate-eval-unprotected-branch-park/setup"
  - "loomwright/skills/automate-loop/modes-and-merge-gate.md"
  - "loomwright/docs/loop-inventory/automate-loop.md"
  - "loomwright/scripts/test-automate-helpers.d/07-rules-gate.sh"
  - "loomwright/scripts/fixtures/automate-golden/gate-eval-merge/setup"
  - "loomwright/scripts/fixtures/automate-golden/gate-eval-high-risk-diff-park/setup"
  - "loomwright/scripts/fixtures/automate-golden/gate-eval-rules-gate-head-mismatch-park/setup"
  - "loomwright/scripts/test-automate-helpers.d/05-gate-eval-harness.sh"
  - "changelog.d/auto-merge-configured-base.md"
external_requires: []
```

### File Impact Map

| Group | Files to Modify (lines at base) | Files to Create | Confidence |
|-------|----------------|-----------------|------------|
| gate | `loomwright/scripts/automate-helpers.sh` (1316 — the single gate function; existing block moved within `gate_eval`, no new responsibility) | — | HIGH |
| tests | `loomwright/scripts/test-automate-helpers.d/05-gate-eval.sh` (539 — the single home of the gate's cond-2/cond-6 base legs; new legs sit beside them), `loomwright/scripts/test-automate-helpers.sh` (472 — `GE_BODY_CKSUM` re-pin only), `loomwright/scripts/test-automate-helpers.d/07-rules-gate.sh` (890 — two comment lines naming condition 6 as the resolver; no new responsibility), `loomwright/scripts/fixtures/automate-golden/gate-eval-merge/setup` (12 — one comment line), `loomwright/scripts/fixtures/automate-golden/gate-eval-high-risk-diff-park/setup` and `loomwright/scripts/fixtures/automate-golden/gate-eval-rules-gate-head-mismatch-park/setup` (one comment line each), `loomwright/scripts/test-automate-helpers.d/05-gate-eval-harness.sh` (one comment line) | `loomwright/scripts/fixtures/automate-golden/gate-eval-checks-not-green-park/setup`, `loomwright/scripts/fixtures/automate-golden/gate-eval-review-decision-blocking-park/setup`, `loomwright/scripts/fixtures/automate-golden/gate-eval-unprotected-branch-park/setup` | HIGH |
| docs | `loomwright/skills/automate-loop/modes-and-merge-gate.md` (65), `loomwright/docs/loop-inventory/automate-loop.md` (811 — one row's anchor/when cells; the inventory is the single table for this row) | `changelog.d/auto-merge-configured-base.md` | HIGH |

> **Validator-owned surfaces:**
> - `loomwright/scripts/test-loop-inventory.sh`: AL-417's home is `script:automate-helpers.sh gate-eval`, so its `q:` anchor is not anchor-checked. Rewrite it to the new condition-2 bold text anyway, so the restating copy matches its authority (house rule "restating copy updated in the SAME change").
> - `scripts/check-doc-currency.sh`: no version/count claim changes.

**Probe (evidence for the map, scratch worktree at the base commit, the condition-6 block moved into condition 2):**
- `test-automate-helpers.sh` → 1225 passed / 2 failed: the `GE_BODY_CKSUM` pin, and the `base_not_main` leg.
- `test-automate-golden.sh` → 6 FAIL, all in `gate-eval-checks-not-green-park`, `gate-eval-review-decision-blocking-park` and `gate-eval-unprotected-branch-park`. Those fixtures have no `setup`, so no origin/HEAD, and the resolver now runs before their park and hits `gh-stub: unmatched`. Adding the three `setup` files described above made the golden suite PASS 74 / FAIL 0, with `expected.*` unchanged.
- `test-automate-next-step.sh` → the same three golden fixtures, the B16c control (which uses `gate-eval-unprotected-branch-park`), and `PR6` (push-retry `guard-finalize-publish.sh write-marker`, unrelated to `gate_eval`; see Risk Assessment).
- `test-automate-helpers-dispatch.sh` was not run in the probe. The first-line rule above keeps its golden unedited; AC8 runs it.
- `test-automate-dismissed.sh`, `test-rules-gate-seams.sh`, `test-run-ground-truth.sh` and `test-dispatch-pr-review.sh` → all green.

## Context Pack

### Pack 1
- check: bash loomwright/scripts/test-automate-helpers.sh && bash loomwright/scripts/test-automate-golden.sh
- loomwright/scripts/automate-helpers.sh:684-697 — condition 2 today: ready_sha_missing, head_sha_moved, then the literal `base_not_main` check to replace
- loomwright/scripts/automate-helpers.sh:872-897 — condition 6's resolver block to move up into condition 2 (keep its comment's rationale)
- loomwright/scripts/automate-helpers.sh:898-902 — condition 6's classify-risk call that must keep using `origin/$base_b`
- loomwright/scripts/automate-helpers.sh:446-452 — header comment for cond 2 ("live `baseRefName` must be `main`")
- loomwright/scripts/automate-helpers.sh:486-492 — header comment for cond 6 (resolver placement)
- loomwright/scripts/automate-helpers.sh:551-571 — PARK-reason history comment listing `base_not_main`
- loomwright/scripts/automate-helpers.sh:763-767 — cond 4 comment "cond 2 has already required it to be `main`"
- loomwright/scripts/test-automate-helpers.d/05-gate-eval.sh:81-98 — cond-2 legs, incl. the `base_not_main` leg to re-home as `base_branch_mismatch`
- loomwright/scripts/test-automate-helpers.d/05-gate-eval.sh:493-539 — existing cond-6 base legs (unresolved, missing resolver, mismatch, invalid config) to re-home and extend
- loomwright/scripts/test-automate-helpers.sh:459-468 — `GE_BODY_CKSUM` pin and its "Last re-pin:" comment
- loomwright/scripts/fixtures/automate-golden/gate-eval-merge/setup:1-12 — the origin/HEAD idiom the three new setups mirror
- loomwright/skills/automate-loop/modes-and-merge-gate.md:39 — §10 condition 2 prose ("base == `main`")
- loomwright/skills/automate-loop/modes-and-merge-gate.md:53 — §10 condition 6 prose (now: reuses condition 2's resolved base)
- loomwright/docs/loop-inventory/automate-loop.md:445 — AL-417 row quoting condition 2

## Parallelism Analysis

single-agent (no fan-out)

### Batch Plan
- **Recommended workers:** 1

## Skill References

| Subtask | Skills |
|---------|--------|
| 1 | `skills/automate-loop/SKILL.md` (§10 lives in `modes-and-merge-gate.md`), `skills/unit-testing/SKILL.md` |

## Risk Assessment

| Risk | Impact | Mitigation |
|------|--------|------------|
| Files outside the requirement's `## Touches` are needed: the `05-gate-eval.sh` part file, three golden `setup` files and the loop-inventory row. Source: Feasibility (Phase 2.5). | MEDIUM | Recorded under `## Scope widening` with `decision: pending-coordinator` for the coordinator's re-gate. All are tests, fixtures or a doc row; none changes behavior. |
| Moving the resolver earlier changes which `gh` calls happen for parks at conditions 3–5. A test root with no origin/HEAD now parks `base_branch_unresolved` instead of its old reason (probe: 3 golden fixtures + B16c control). | HIGH | Add the three `setup` files (origin/HEAD → origin/main) so `expected.*` stays byte-identical. Run `test-automate-golden.sh` and `test-automate-next-step.sh` in full, not just `--affected`. Never edit an `expected.out` to accept a new park reason. |
| The new MERGE leg for `development` needs `refs/remotes/origin/development` in the harness root; without it `classify-risk.sh` cannot diff and the leg parks `high_risk_diff`. | MEDIUM | In the leg, create the ref (`git -C "$E_ROOT" update-ref refs/remotes/origin/development refs/remotes/origin/main`) and delete it, plus the config, afterwards. Assert `risk-called.log` starts with `origin/development`. |
| Rewriting a `#   cond N` header's first line would break `test-automate-helpers-dispatch.sh` (`incidental.golden`). | MEDIUM | Edit continuation lines only (Touched-file invariants, Mirror). AC8 runs the dispatch suite in full. |
| `PR6` (push-retry marker refusal) failed in the probe worktree; it does not touch `gate_eval`. | LOW | Per lesson [55534238], it counts as pre-existing only if the same leg fails on a clean base worktree. Run it once on base before blaming or fixing anything. Do not change `guard-finalize-publish.sh` in this PR. |
| The deliberate `gate_eval()` re-pin could mask an unintended second body change. | MEDIUM | Re-pin once, after the final edit. The diff of `gate_eval` must show only the moved resolver block plus the comment edits; the reviewer checks this against the "Must not change" criterion. |
| This lane is part of a `--parallel` wave (`parallel: 3`). | LOW | Lane PRs carry only the `changelog.d/auto-merge-configured-base.md` fragment and never run `bump-version.sh`; `wave-build` folds the bump. |

## Configuration
- **Workers:** 1
- **Mode:** single-agent
- **Estimated batches:** 1
- **Base Branch:** main

## Handoff
```
/supervisor job: .supervisor/jobs/pending/2026-12-10-auto-merge-gate-configured-base.md
```

## Outcome
- **Status:** completed
- **Completed:** 2026-12-10T15:02:52Z
- **PR:** https://github.com/vikashruhilgit/loomwright/pull/1154
- **Branch:** feature/auto-merge-gate-configured-base
- **Files changed:** 14
- **Heal loop ran:** true
- **Heal decision:** PASS
- **Heal iterations:** 0
- **Red team advisory:** disabled
- **Until-mergeable dispatched:** false
- **Test guard:** armed
- **Summary:** gate-eval condition 2 now resolves the base once (resolve-base-branch.sh, after the head checks) and parks base_branch_unresolved / base_branch_mismatch; condition 6 reuses origin/$base_b; base_not_main retired from code/docs/fixtures; GE_BODY_CKSUM re-pinned; three golden setups added. Phase 4.5 code review PASS (consistency_audit) with 1 LOW dismissed below the MEDIUM floor; ground truth 2/2; CI required checks pending at review time.

## Not verified
- **live GitHub --auto-merge on a real development-based repo** — no live repo; covered by a scratch repo with the real resolver and classify-risk.sh and a fake gh (subtask 1)
