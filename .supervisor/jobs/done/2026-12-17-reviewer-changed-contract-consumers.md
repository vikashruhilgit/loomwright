# Supervisor Job: Code reviewer lists every contract a diff changes and checks its unchanged consumers

## Environment
- **Project:** ~/studio-work/loomwright-lanes/automate-2026-12-09-005520/L21
- **CLAUDE.md:** ✓ Found (fresh)
- **Git:** clean (0 files), branch: main
- **GitHub CLI:** ✓ Authenticated
- **Blockers:** 0 | **Warnings:** 0
- **Source requirement:** .supervisor/requirements/2026-11-02-170050-reviewer-checks-what-a-changed-contract-breaks.md
- **Base commit:** 569c570114a7c9037af30e32ed58f3dc804ca38d

## Feasibility

| # | Check | Verdict | Detail |
|---|-------|---------|--------|
| 1 | Tech Stack Compatibility | GO | Markdown prompt + Python 3 validator + bash self-tests, all already in the repo. No new dependency. |
| 2 | Dependency Availability | GO | Nothing external. LSP is optional by design; `grep -rn` is the floor. |
| 3 | Architecture Fit | GO | A lens inside the existing reviewer pass plus one field on the existing result block and its existing `type: command` validator. No new agent, spawn, loop round or hook. |
| 4 | Scope vs Supervisor Capability | CAUTION | 24 files, most of them one-line edits. Kept as ONE subtask because the prompt, validator, schema doc and parity test must agree byte-for-byte on one key set. Needs files outside the requirement's Touches (recorded in `## Scope widening`). |
| 5 | Hard Blockers | GO | None. |

**Overall Verdict:** CAUTION

## Task
**Goal:** Add a "Changed-contract consumers" lens to the Code Reviewer and a required `contract_impact` record on CODE_REVIEW_RESULT v3, so a change that breaks a caller outside the diff is caught in review and an unchecked consumer never reads as "no impact".

**Problem Statement:**
A plugin owner whose PRs go through Phase 4.5 and `/review-pr` needs the reviewer to look outward from the diff, because every existing lens looks inward.
Currently, when a diff changes a contract (a function signature or return shape, a result-block field, a script exit code or stdout format, a file/JSON/schema shape, a CLI flag, an env var, an emitted event or log line, a hook payload), the reviewer reads the new side and never opens the consumers; LSP find-references is one optional bullet nothing reports on. This causes breaks in unchanged callers to be found by a CI bot, a later round or production, and an empty consumer check looks the same as a clean one.
Success looks like: every CODE_REVIEW_RESULT v3 block carries `contract_impact` (entries, or the explicit `none`), the validator blocks a block without it, a `broken` consumer is an ordinary HIGH-or-above `new` finding, and a consumer that could not be checked is recorded `unverified`, never `ok`.

**Owner decisions (asked 2026-12-17, `LP-CLARIFY`):**
- Field name: `contract_impact`.
- Consumer cap: 10 consumers read per changed contract.
- Schema: stay on `schema_version: 3`, field REQUIRED on every v3 block. No v4. `schema_version: 2` (legacy) is unchanged and carries no such field.

**Pinned design (the worker implements exactly this; nothing here is left to choose):**

*The record (`contract_impact`, v3 rule p):*
- Value is EITHER the bare scalar `none` (the diff changes no contract) OR a non-empty array of mappings. Absent blocks with a reason containing `is missing the contract_impact field`. Null, empty, `[]` or any other scalar blocks with a DIFFERENT reason containing `contract_impact must be none or a non-empty array` (the two cases never share a message, so each has its own pin). The shared parser returns the string `none` for `none` and `None` for null/empty: compare the raw parsed value to the string `none` BEFORE any `is_empty_scalar` call, because `is_empty_scalar("none")` is true.
- Each entry has exactly the keys `contract`, `consumers_found`, `search`, `verdict`, `reason`; an extra key blocks, naming the entry index.
- `contract`: non-empty string naming the changed contract. `consumers_found`: integer ≥ 0, every consumer found, inside or outside the diff. `search` ∈ {`lsp`, `grep`, `repo_map`}. `verdict` ∈ {`ok`, `broken`, `unverified`}. `reason`: non-empty one line on every entry (what was read or run; for `unverified`, why it could not be checked).
- Cross-field, inside rule p: `verdict: ok` with `consumers_found: 0` blocks (zero hits are never `ok`); a block with ≥1 `broken` entry and an empty `issues` array blocks (a broken consumer is a finding).
- No rule ties a verdict to `decision`. Every block message names `contract_impact[<index>]` and ends `(v3 rule p)`.
- One entry per changed contract. Entry verdict precedence: `broken` > `unverified` > `ok`.
- Heal rounds with a DO-NOT-REPORT line: a broken consumer whose finding matches a dismissed fingerprint (so it may not be re-reported) is recorded `unverified`, its `reason` naming the dismissed finding, so a `broken` entry always has a listed issue behind it.
- The fixture pair uses one concrete rename: the producer's JSON field `state` becomes `status`; `read-status.sh` reads `.state` and is not changed.

*The lens (`agents/code-reviewer.md`):*
- A new Review Process step directly after step 4 (Adversarial-Input Lens), numbered `4b` (Context Setup already owns `4a`), titled "Changed-contract consumers lens". It is part of the same review pass.
- It defines a contract with the Problem Statement's list above, then per changed contract: (1) find consumers with LSP references when available, else repo-wide `grep -rn` on the name / field / flag / env var; use the owned repo-map when it exists, never require it (`skills/brain-context/SKILL.md` ladder, by pointer); (2) read each consumer outside the diff, up to 10 per contract, and decide whether it still works; (3) only when the spawn prompt carries the EXECUTION DIRECTIVE, also run the existing tests that cover those consumers (same mutation guardrails as step 5) and name the command in `reason`; without the directive the lens is a static read and runs no consumer test.
- Rules stated in the step: zero hits on a name-only search (dynamic dispatch, a derived path, a runtime-built string key) ⇒ `unverified` with a reason, never `ok` (the text carries the sentence "Zero hits are not evidence of zero consumers"); no LSP ⇒ `search: grep`, the lens is never skipped; more than 10 consumers ⇒ read 10, say which in `reason`, and the entry is `unverified` with the unread count unless a read one is `broken`; a consumer test that errors for an environmental reason ⇒ `unverified`, the reason naming the error; a doc or prompt that quotes the old shape is a consumer and is reported, at MEDIUM or below (`category: drift` with its `drift_kind` and cap in `consistency_audit` mode, else `category: new` at MEDIUM), never HIGH; when a stale doc or prompt is the only broken consumer, the entry is still `broken` and that MEDIUM-or-below finding is the issue rule p requires.
- Severity and decision by pointer, not restated: a `broken` code consumer is an ordinary `category: new` finding under step 6's severity-assignment rule, naming the consumer file, entering the same FAIL/PASS decision and fix floor. `unverified` is not a finding; it binds to the verdict exactly as step 5's `unverified` does.
- A diff that changes no contract writes `contract_impact: none`.
- The step-1 bullet `Use LSP tool (if available) for type diagnostics, go-to-definition, find-references, and call-hierarchy analysis` keeps type diagnostics and go-to-definition and points to step 4b for references and call hierarchy. One copy of the consumer-search rule, in step 4b.
- The Agent Guidelines sentence "Scope is only the current task's code." gains the exception that step 4b reads consumers outside it. The rewritten step-1 bullet contains the phrase `consumer search is step 4b` and no longer contains `find-references`.
- The Environment-Blocked example block and its rules gain one `unverified` entry (`contract: review environment-blocked`, `consumers_found: 0`, `search: grep`, a reason), because a blocked review checked nothing and must not say `none`.
- Output Format's "Schema fields only" paragraph names the entry keys once; the Pre-Review Checklist gains one line. The field's full contract lives only in `docs/result-schemas/code-review-result.md`; HOOKS.md, schema-versioning.md and the Phase 4.5 skill point to it and do not restate the key list.
- HEAL RE-REVIEW SCOPE (rounds ≥ 2): the lens runs on the contracts the listed files change, and "a broken changed-contract consumer finding" joins the always-reportable classes in BOTH the reviewer paragraph and the Phase 4.5 spawn-prompt scope line, as that exact plain-text phrase, written exactly once in each of the two files (step 4b refers to the paragraph by name instead of repeating the phrase).
- No history, issue numbers or dates in the agent or skill text (`scripts/check-prompt-history-refs.sh`). The story goes in the changelog fragment.

## Acceptance Criteria
- [ ] AC1. Given a diff that renames a field in a script's JSON output and an unchanged script elsewhere that reads that field, when the reviewer follows step 4b, then the result names the contract, finds that consumer, marks the entry `broken`, and raises a HIGH-or-above `category: new` finding that names the consumer file. Proven statically by AC14's fixture pair and by the step text carrying each of these instructions.
- [ ] AC2. Given a diff that changes a function's signature and updates every caller in the same diff, when the reviewer runs, then the contract entry counts the callers it found, has verdict `ok`, and no finding is raised (step 4b counts in-diff consumers in `consumers_found`; the validator accepts `ok` with `consumers_found` ≥ 1 and empty `issues`).
- [ ] AC3. Given Phase 4.5 with the EXECUTION DIRECTIVE, when a changed contract has consumers with existing tests, then step 4b tells the reviewer to run those tests and to name the command it ran in the entry's `reason`.
- [ ] AC4. Given a diff that changes no contract (comment-only or internal-only), when the reviewer runs, then the result carries `contract_impact: none`, and the validator allows it.
- [ ] AC5. Given a contract whose consumers are found only by name and the search finds zero hits, then the entry is `unverified` with a reason, never `ok`; the validator blocks `verdict: ok` with `consumers_found: 0`.
- [ ] AC6. Given no LSP, when the lens runs, then it uses grep and records `search: grep`; the step text never makes the lens conditional on LSP.
- [ ] AC7. Given a consumer that is a doc or prompt quoting the old shape, when found, then it is reported, at MEDIUM or below under the existing drift caps, not HIGH.
- [ ] AC8. Given a contract with more than 10 consumers, when the cap is hit, then the reviewer reads 10, states which, marks the rest `unverified` with the count, and never claims `ok` for what it did not read.
- [ ] AC9. Given a standalone `/review-pr` review without the EXECUTION DIRECTIVE, when the lens runs, then it does only the static read and runs no consumer tests.
- [ ] AC10. Given a v3 CODE_REVIEW_RESULT with no `contract_impact` at all, when `validate-code-review-result.py` runs, then it prints exactly `{"decision": "block", "reason": …}` (never the `ok` shape) and exits 0.
- [ ] AC11. Given a malformed entry (missing `verdict`, unknown verdict value, empty `reason` on `unverified`, an extra key, a non-integer `consumers_found`, an unknown `search`), when the validator runs, then it blocks and the reason names the entry index; and the rule-p section of `test-validate-code-review-result.sh` passes one well-formed entry per verdict value (`ok` with `consumers_found` ≥ 1, `broken` with a matching issue, `unverified` with a reason).
- [ ] AC12. Given a consumer test command that errors for environmental reasons, then step 4b makes the entry `unverified` with the error named in `reason`, never `ok`.
- [ ] AC13. Given a Phase 4.5 heal round ≥ 2 under HEAL RE-REVIEW SCOPE, when the previous fix changed a contract whose broken consumer is outside the listed files, then that finding is reportable: the phrase `a broken changed-contract consumer finding` is in the always-reportable list of both `agents/code-reviewer.md` and the scope line of `skills/self-heal-advisory/SKILL.md`, and `test-heal-review-scope-seam.sh` pins it in both with its existing mutant check.
- [ ] AC14. Given the fixture pair `loomwright/scripts/fixtures/contract-impact-rename/` (a producer before and after a JSON field rename, an unchanged consumer reading the old name, and the expected CODE_REVIEW_RESULT), when `loomwright/scripts/test-contract-impact-lens.sh` runs, then it proves: the before/after producers differ only by the renamed field; `grep -rn` for the old field name finds the unchanged consumer; the expected block passes the real validator and holds exactly one `broken` entry plus a HIGH `new` issue whose `file` is the consumer; and the same block with that issue removed is blocked.
- [ ] AC15. Given the existing suites that build v3 blocks, when the field becomes required, then `test-validate-code-review-result.sh`, `test-send-telemetry-core.sh`, `test-telemetry-threads.sh` and `test-telemetry.sh` all pass (their v3 fixtures carry `contract_impact`; goldens regenerated with `WRITE_GOLDENS=1` only if `test-telemetry.sh` reports a golden diff), and every `schema_version: 2` fixture still validates unchanged without the field.
- [ ] AC16. Given the edited prompt and docs, then `bash scripts/check-token-budget.sh`, `bash scripts/check-doc-currency.sh`, `bash scripts/check-contract-parity.sh` and `bash scripts/check-prompt-history-refs.sh` pass; any agent or skill row that outgrew its budget is re-baselined (measured + ~10%) in `loomwright/docs/prompt-token-budgets.json` AND its mirror row in `loomwright/docs/ARCHITECTURE_CONTRACTS.md` §"Prompt Token Budgets", with one raise-log line there.
- [ ] AC18. Given the surfaces that restate the block or the always-reportable list, then both example `CODE_REVIEW_RESULT:` blocks in `loomwright/commands/code-reviewer.md` carry `contract_impact: none`; `loomwright/scripts/test-check-contract-parity.sh` lists `contract_impact` in its code-reviewer fixture field list and fixture prompt and passes; and row SV-785 of `loomwright/docs/loop-inventory/supervisor.md` names the broken-consumer class.
- [ ] AC19. Given the requirement's "do not keep two copies", then Review Process step 1 keeps type diagnostics and go-to-definition, says `consumer search is step 4b`, and no longer contains `find-references`; the Agent Guidelines scope sentence names the step-4b exception; and step 4b binds `unverified` to the verdict by pointer to step 5, restating neither that rule nor step 6's severity rule. `test-contract-impact-lens.sh` asserts the step-1 phrase is present and `find-references, and call-hierarchy analysis` is absent.
- [ ] AC17. Given the release rule, then `changelog.d/reviewer-changed-contract-consumers.md` exists (first line `<!-- bump: minor -->`), no version file is hand-edited and `scripts/bump-version.sh` is NOT run (this is a wave lane; the wave PR carries the bump), `bash scripts/check-version-bump.sh` passes, and `bash scripts/ci-local.sh --affected` passes.

**How the prompt-only criteria are judged:** AC3, AC6, AC7, AC8, AC9 and AC12 describe reviewer behaviour that only step 4b's text can carry; they are judged from that text in the diff. So a skipped rule is visible to a test, step 4b carries each of these plain phrases exactly once in `agents/code-reviewer.md`, and `test-contract-impact-lens.sh` greps each one: `Zero hits are not evidence of zero consumers` (AC5), `name the command in reason` (AC3), `never skip the lens for want of LSP` (AC6), `a doc or prompt that quotes the old shape is a consumer` (AC7), `read at most 10 consumers per contract` (AC8), `run no consumer test without it` (AC9), `a consumer test that errors for an environmental reason` (AC12), and, in step 1, `consumer search is step 4b` (AC19).

## Scope widening
- loomwright/commands/code-reviewer.md
- loomwright/docs/HOOKS.md
- loomwright/docs/loop-inventory/supervisor.md
- loomwright/docs/result-schemas/schema-versioning.md
- loomwright/scripts/fixtures/contract-impact-rename/*
- loomwright/scripts/fixtures/contract-impact-rename/emit-status.after.sh
- loomwright/scripts/fixtures/contract-impact-rename/emit-status.before.sh
- loomwright/scripts/fixtures/contract-impact-rename/expected-result.md
- loomwright/scripts/fixtures/contract-impact-rename/read-status.sh
- loomwright/scripts/fixtures/phase45-reviewer-prompt-base.txt
- loomwright/scripts/telemetry-fixtures/code-review-fail.json
- loomwright/scripts/telemetry-fixtures/code-review-shuffled.json
- loomwright/scripts/telemetry-fixtures/golden/*
- loomwright/scripts/test-check-contract-parity.sh
- loomwright/scripts/test-contract-impact-lens.sh
- loomwright/scripts/test-heal-review-scope-seam.sh
- loomwright/scripts/test-send-telemetry-core.sh
- loomwright/scripts/test-telemetry-threads.sh
- loomwright/skills/self-heal-advisory/SKILL.md
- scripts/check-contract-parity.sh
- accepted: LP-SCOPE 2026-12-16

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

## Rule conflicts (open decisions)
none

## File Impact Map

| Group | Files to Modify (lines at base) | Files to Create | Confidence |
|-------|----------------|-----------------|------------|
| record | `loomwright/scripts/validate-code-review-result.py` (475), `loomwright/docs/result-schemas/code-review-result.md` (96), `loomwright/docs/result-schemas/schema-versioning.md` (73), `loomwright/docs/HOOKS.md` (156), `scripts/check-contract-parity.sh` (439), `loomwright/commands/code-reviewer.md` (258) | — | HIGH |
| record tests | `loomwright/scripts/test-validate-code-review-result.sh` (628 — the requirement's Validation 1 names this suite, and its rule-by-rule sections sit beside the one validator they falsify), `loomwright/scripts/test-send-telemetry-core.sh` (1229 — one line added to two existing fixture builders), `loomwright/scripts/test-telemetry-threads.sh` (508 — one line added to its one `review()` builder), `loomwright/scripts/telemetry-fixtures/code-review-fail.json` (6), `loomwright/scripts/telemetry-fixtures/code-review-shuffled.json` (6), `loomwright/scripts/test-check-contract-parity.sh` (552 — its fixture tree restates the MANIFEST row this change extends; two field lists gain one name) | — | HIGH |
| lens | `loomwright/agents/code-reviewer.md` (450), `loomwright/skills/self-heal-advisory/SKILL.md` (528 — the single home of the Phase 4.5 reviewer spawn prompt; one clause added to its existing scope line), `loomwright/scripts/test-heal-review-scope-seam.sh` (370), `loomwright/docs/loop-inventory/supervisor.md` (1346 — the inventory's single row for this prompt line, SV-785; its description gains the new class) | `loomwright/scripts/test-contract-impact-lens.sh`, `loomwright/scripts/fixtures/contract-impact-rename/emit-status.before.sh`, `loomwright/scripts/fixtures/contract-impact-rename/emit-status.after.sh`, `loomwright/scripts/fixtures/contract-impact-rename/read-status.sh`, `loomwright/scripts/fixtures/contract-impact-rename/expected-result.md` | HIGH |
| budgets + release | `loomwright/docs/prompt-token-budgets.json` (83), `loomwright/docs/ARCHITECTURE_CONTRACTS.md` (1069 — the sanctioned mirror of the budget rows; rows edited in place plus one raise-log line) | `changelog.d/reviewer-changed-contract-consumers.md` | HIGH |

**Homes for new responsibilities:** rule p → the existing validator module (475, below the threshold; it already holds rules m, n, o as sibling `_check_*` functions). Rule-p test cases → the existing validator suite (reason in the row above). Lens text → the reviewer prompt. Lens seam + fixture + prompt/validator/schema parity → the new `test-contract-impact-lens.sh` (a separate concern from the validator's rule-by-rule suite). No helper is copied: the new test defines only the per-file `ok()`/`no()` harness every standalone test script here defines by convention.

> **Validator-owned surfaces:** `check-token-budget.sh` reads `prompt-token-budgets.json` and measures `agents/code-reviewer.md` (base: 18857 measured, 19452 budget, 595 headroom — the lens will exceed it) and every `*.md` under `skills/self-heal-advisory/` (41691 / 42578); `check-contract-parity.sh` reads its own MANIFEST, the validator's executable code and the agent prompt; `check-doc-currency.sh` scans the doc surface. All folded into the map above.

**No change, and why:** `loomwright/hooks/hooks.json` (same script, same leaves); `loomwright/scripts/send-telemetry-core.sh` (it only shells out to the sibling validator); `loomwright/sdk-spike/src/schemas.ts` (the spike's structured-output schema is self-contained: it has its own closed key set guarded by its own `self-test.sh`, nothing runs the Python validator on its output, and it is deliberately not extended here); `loomwright/scripts/fixtures/phase45-reviewer-prompt-base.txt` (it excludes the guarded HEAL RE-REVIEW SCOPE line; regenerate with the seam test's `--print-base` only if check (e) reports a difference); `.github/workflows/` (the CI lens is out of scope).

**Total estimated files:** 18 modify + 6 create

## Touched-file invariants

> Grounded at base `569c570114a7c9037af30e32ed58f3dc804ca38d`. Every worker re-checks the entries for the files in its lanes before hand-back.

- **`loomwright/scripts/validate-code-review-result.py`** — keep: `INVARIANT: ALWAYS exits 0`, decision on stdout only, `{}` or `{"decision": "block", …}` through `emit`, never the `ok` shape; `if schema_version == 2:` still routes legacy blocks to `_check_v2`, which must not learn the new field. reuse: a new `_check_contract_impact(fields)` called right after `_check_cannot_determine(fields)` in `_check_v3`, built from the file's own `present(fields,`, `as_int(`, `as_text(` and `emit(False,` helpers (`is_empty_scalar(` only for entry sub-fields, never for the top-level value: it is true for the string `none`) and module-level tuples in the style of `CANNOT_DETERMINE_KEYS`; extend the module docstring's rule list with (p). mirror: `loomwright/hooks/hooks.json` runs it twice (`validate-code-review-result.py\" --main-session || true` and the SubagentStop leaf) — no new flag, no new exit path; `loomwright/scripts/send-telemetry-core.sh` runs it as `"CODE_REVIEW_RESULT": "validate-code-review-result.py",` and drops a rejected block as `validator_rejected`, which is why the telemetry fixtures below must carry the field. pinned by: `loomwright/scripts/test-validate-code-review-result.sh` (`assert_block`), and `scripts/check-contract-parity.sh`, which strips docstrings and comments, so `contract_impact` must appear in executable code.
- **`loomwright/scripts/test-validate-code-review-result.sh`** — keep: `STYLE: heredocs are never nested inside $( )`; every assertion goes through `verdict()` so a drifted wire shape cannot pass. reuse: `mk`, `sub <name> <base> <python-expr>`, `run_v`, `assert_pass`, `assert_block`; add `contract_impact: none` to the base fixtures `mk v3-diff.md` and `mk v3-audit.md` (every v3 variant derives from them) and leave `mk v2.md` without it; add one new lettered section for rule p with its own mutation control, in the style of section N. mirror: the header comment's section index gains the new section.
- **`loomwright/scripts/test-send-telemetry-core.sh`** and **`loomwright/scripts/test-telemetry-threads.sh`** — keep: every existing assertion and expected exit code. reuse: add one `"  contract_impact: none",` line inside the existing builders `def review_block(desc):`, `write_agent("content-review.json"` and `def review(decision, issue_lines, summary="review"):`; add nothing else. mirror: these blocks are validated by the real validator copied beside the core.
- **`loomwright/scripts/telemetry-fixtures/code-review-fail.json`**, **`code-review-shuffled.json`** — keep: valid JSON, the block embedded as an escaped string. mirror: `loomwright/scripts/test-telemetry.sh` expects `code-review-fail.json:allow_with_repo) printf '0\n' ;;` and diffs goldens; regenerate with `WRITE_GOLDENS` only if a golden diff appears.
- **`loomwright/scripts/test-heal-review-scope-seam.sh`** — keep: `chk_exempt_on()` checks every class on one line of each file. reuse: add `EX_CONTRACT='a broken changed-contract consumer finding'` beside `EX_PIN='a BLOCKING pin-mutation finding'`, add it to `chk_exempt_on()` and to the loop `for spec in "$EXEMPT" "$EX_BRIEF" "$EX_PIN" "$EX_ENV" "$EX_REPEAT"; do`. mirror: the phrase must be on the `**HEAL RE-REVIEW SCOPE (Supervisor Phase 4.5` paragraph of the reviewer prompt and on the SKILL.md scope line.
- **`scripts/check-contract-parity.sh`** — keep: the MANIFEST's four `|`-separated columns (`loomwright/scripts/eval-corpus/parity-emit-block/check.sh` reads the same four, and requires every MANIFEST field as a key line inside a `CODE_REVIEW_RESULT:` template in the agent prompt). reuse: append `,contract_impact` to the field list of the row `code-reviewer|code-reviewer.md|CODE_REVIEW_RESULT|`. pinned by: `loomwright/scripts/test-check-contract-parity.sh`.
- **`loomwright/agents/code-reviewer.md`** (a prompt that tests pin) — keep: the paragraph marker `**HEAL RE-REVIEW SCOPE (Supervisor Phase 4.5` and its four existing classes; the anchor `5c. **House-rule conformance` and step numbers 5–5d (other files cite them); `4. **Adversarial-Input Lens` stays step 4; `contract_impact:` is an indented key line inside the Environment-Blocked `CODE_REVIEW_RESULT:` example, the only such template in this file (`eval-corpus/parity-emit-block/check.sh` reads it). pinned by: `test-heal-review-scope-seam.sh`, `test-validate-code-review-result.sh` (sections L and O), `test-reviewer-interaction-lens.sh`, `test-emit-block-parses.sh`, `check-token-budget.sh`.
- **`loomwright/scripts/test-check-contract-parity.sh`** — keep: every expect-0 fixture case stays green, and the missing-field and prompt-drift cases still remove exactly `files_checked` (they edit the substrings `scope_expanded, files_checked` and `, files_checked`). reuse: append `contract_impact` after `files_checked` in the list `mk("code-reviewer",["schema_version"` and in the fixture prompt line ending `scope_expanded, files_checked.`.
- **`loomwright/skills/self-heal-advisory/SKILL.md`** (a prompt that tests pin) — keep: the line marker `**HEAL RE-REVIEW SCOPE (include this line ONLY when` with its guard, its four existing classes and its position among the prompt lines; nothing else on any reviewer-prompt line changes. pinned by: `test-heal-review-scope-seam.sh` (guard, order and byte-identity checks against `fixtures/phase45-reviewer-prompt-base.txt`) and `test-validate-code-review-result.sh` sections L and O.
- **`loomwright/docs/result-schemas/code-review-result.md`** — keep: the anchors `house_rule_verdicts: object[]` and `cannot_determine: object[]` and the lines under them (sections L and O of `test-validate-code-review-result.sh` read them). reuse: the new field is one more commented schema line plus one validation-rule bullet, before `summary`.
- **`loomwright/docs/prompt-token-budgets.json`** and **`loomwright/docs/ARCHITECTURE_CONTRACTS.md`** — keep: every row is `budget` + `measured` + a one-line `note` with no history; the JSON row `"code-reviewer": {"budget": 19452` and its mirror row `| 19452 | 18780¹ | 1 |` change together or `check-token-budget.sh` fails on mirror drift. reuse: the raise rule is measured + ~10%, logged as one `Raise log` line beside the existing ones.
- **`loomwright/commands/code-reviewer.md`** — keep: both example blocks stay valid v3 blocks (anchor `CODE_REVIEW_RESULT:`); add the field line before each `summary:` and nothing else. If its `.commands` budget row (2759 live per `check-token-budget.sh` at base, against a 2837 budget; the JSON's stored `measured` snapshot reads 2579) is exceeded, re-baseline it and its mirror row the same way.
- **`loomwright/docs/result-schemas/schema-versioning.md`** — keep: the `### Version History` heading and every existing entry (`loomwright/scripts/test-postmortem-approach-baseline.sh` greps one). mirror: the file's own rule `4. Breaking changes require incrementing `schema_version``. The new entry sits beside the `CODE_REVIEW_RESULT additive` entries, is NOT called additive, and states the owner-decided exception to rule 4 in plain words: required on v3, no v4, because the reviewer prompt and its validator ship as one install unit and the plugin's own reviewer is the only emitter; shape by pointer to the schema doc.
- **`loomwright/docs/HOOKS.md`** — keep: the `SubagentStop (code-reviewer)` row stays ONE table row with its column count (anchor `each optional `cannot_determine` entry`); the `Host mode` section and its table are untouched (`loomwright/scripts/build-capabilities.sh` parses that table and fails closed). reuse: add a pointer to the schema doc for the new required field, no key list.
- **`loomwright/docs/loop-inventory/supervisor.md`** — keep: the row id `SV-785` and its column count. pinned by: `test-loop-inventory-tree.sh`.

## Closed enumerations touched

> Sibling grep at base `569c570114a7c9037af30e32ed58f3dc804ca38d`: `grep -rnF 'cannot_determine' --exclude=CHANGELOG.md --exclude-dir=.git --exclude-dir=.supervisor --exclude-dir=node_modules .` → 86 hits in 16 files. `grep -rnF 'a BLOCKING pin-mutation finding' --exclude=CHANGELOG.md --exclude-dir=.git --exclude-dir=.supervisor .` → 3 hits in 3 files.

- **`contract_impact`** (sibling: `cannot_determine`) — must be named in:
  - `loomwright/scripts/validate-code-review-result.py` — the v3 rule set, anchor `_check_cannot_determine(fields)` — extend.
  - `loomwright/docs/result-schemas/code-review-result.md` — the schema block and the v3 validation-rule list, anchor `cannot_determine: object[]` — extend (the field's single source).
  - `loomwright/docs/result-schemas/schema-versioning.md` — the additive-field log, anchor `CODE_REVIEW_RESULT additive` — extend, stating it is required on v3 with no version bump, by pointer to the schema doc.
  - `loomwright/docs/HOOKS.md` — the code-reviewer row's rule summary, anchor `each optional `cannot_determine` entry` — extend with a pointer, no key list.
  - `loomwright/agents/code-reviewer.md` — Output Format's entry-key sentence, anchor `each `cannot_determine` entry exactly` — extend.
  - `scripts/check-contract-parity.sh` — the MANIFEST row of hook-enforced fields — extend (`cannot_determine` is absent there because it is optional and unpinned; a required field is pinned).
  - `loomwright/scripts/test-validate-code-review-result.sh` — rule sections — extend.
  - `loomwright/skills/self-heal-advisory/SKILL.md`, `loomwright/skills/quality-checklist/SKILL.md`, `loomwright/skills/frontend-ui/SKILL.md`, `loomwright/commands/code-reviewer.md` (for THIS sibling's hits; see the required-field rows below), `loomwright/docs/rationale/supervisor.md`, `loomwright/docs/loop-inventory/supervisor.md`, `loomwright/scripts/fixtures/phase45-reviewer-prompt-base.txt`, `loomwright/scripts/test-brief-conformance-seam.sh`, `loomwright/scripts/test-pr-body-evidence-seam.sh`, `loomwright/scripts/test-reviewer-interaction-lens.sh` — no change: each hit is about the brief-conformance or UI meaning of `cannot_determine`, not a list of result fields.
- **`contract_impact` as a REQUIRED field** (sibling: `trigger_paths_detected`; `grep -rnF 'trigger_paths_detected' --exclude=CHANGELOG.md --exclude-dir=.git --exclude-dir=.supervisor --exclude-dir=node_modules .`) — beyond the rows above, must be named in:
  - `loomwright/scripts/test-check-contract-parity.sh` — the fixture copy of the MANIFEST row, anchors `mk("code-reviewer",["schema_version"` and `scope_expanded, files_checked.` — extend.
  - `loomwright/commands/code-reviewer.md` — two full example v3 blocks — extend (`contract_impact: none`).
  - `loomwright/sdk-spike/src/schemas.ts` — no change: self-contained spike schema (reason in the File Impact Map).
  - telemetry and validator test fixtures — extend (File Impact Map, group `record tests`).
  - every other hit (docs describing the field, eval harness, golden outputs) — no change: none is a list of the block's required fields that the validator or a gate reads.
- **`a broken changed-contract consumer finding`** (sibling: `a BLOCKING pin-mutation finding`) — must be named in:
  - `loomwright/agents/code-reviewer.md` — the always-reportable list — extend.
  - `loomwright/skills/self-heal-advisory/SKILL.md` — the same list on the spawn-prompt scope line — extend.
  - `loomwright/scripts/test-heal-review-scope-seam.sh` — the `EX_*` pins — extend.
  - `loomwright/docs/loop-inventory/supervisor.md` — row SV-785 paraphrases the classes ("except brief-conformance, pin-mutation, environment and still-standing earlier-round findings") — extend with the broken-consumer class.

## Pin mutations

| Pin | Mutation (one line, applied to the code the pin protects) |
|-----|-------------------------------------------------------------|
| `loomwright/scripts/test-validate-code-review-result.sh` — (p) a v3 block with no contract_impact is blocked, needle `is missing the contract_impact field` | flip `if not present(fields, "contract_impact"):` → `if False:` in `loomwright/scripts/validate-code-review-result.py` |
| `loomwright/scripts/test-validate-code-review-result.sh` — (p) null, empty, `[]` and another scalar are each blocked, needle `contract_impact must be none or a non-empty array` (four pins, one mutation) | flip `if raw != "none" and not (isinstance(raw, list) and raw):` → `if False:` in `loomwright/scripts/validate-code-review-result.py` |
| `loomwright/scripts/test-validate-code-review-result.sh` — (p) a missing `verdict` and an empty `reason` on `unverified` are each blocked, needle `is missing a non-empty` with the entry index (two pins, one mutation) | flip `if key not in item or is_empty_scalar(item.get(key)):` → `if False:` in `loomwright/scripts/validate-code-review-result.py` |
| `loomwright/scripts/test-validate-code-review-result.sh` — (p) an extra entry key is blocked, naming the index | flip `if key not in CONTRACT_IMPACT_KEYS:` → `if False:` in `loomwright/scripts/validate-code-review-result.py` |
| `loomwright/scripts/test-validate-code-review-result.sh` — (p) a non-integer or negative consumers_found is blocked | flip `if found is None or found < 0:` → `if False:` in `loomwright/scripts/validate-code-review-result.py` |
| `loomwright/scripts/test-validate-code-review-result.sh` — (p) the unknown search value `guess` is blocked | flip `CONTRACT_IMPACT_SEARCHES = ("lsp", "grep", "repo_map")` → `CONTRACT_IMPACT_SEARCHES = ("lsp", "grep", "repo_map", "guess")` in `loomwright/scripts/validate-code-review-result.py` |
| `loomwright/scripts/test-validate-code-review-result.sh` — (p) the unknown verdict value `safe` is blocked, naming the index | flip `CONTRACT_IMPACT_VERDICTS = ("ok", "broken", "unverified")` → `CONTRACT_IMPACT_VERDICTS = ("ok", "broken", "unverified", "safe")` in `loomwright/scripts/validate-code-review-result.py` |
| `loomwright/scripts/test-validate-code-review-result.sh` — (p) verdict ok with consumers_found 0 is blocked | flip `if verdict == "ok" and found == 0:` → `if False:` in `loomwright/scripts/validate-code-review-result.py` |
| `loomwright/scripts/test-validate-code-review-result.sh` — (p) a broken entry with an empty issues array is blocked; the same mutation also turns red the `test-contract-impact-lens.sh` pin "the expected block with its issue removed is blocked" (two pins, one mutation) | flip `if broken and not issues:` → `if False:` in `loomwright/scripts/validate-code-review-result.py` |
| `loomwright/scripts/test-contract-impact-lens.sh` — the entry key set is identical in the validator, the reviewer prompt and the schema doc | flip `CONTRACT_IMPACT_KEYS = ("contract", "consumers_found", "search", "verdict", "reason")` → `CONTRACT_IMPACT_KEYS = ("contract", "consumers_found", "search", "verdict")` in `loomwright/scripts/validate-code-review-result.py` |
| `loomwright/scripts/test-contract-impact-lens.sh` — the verdict enum is identical in the validator, the reviewer prompt and the schema doc | flip `verdict: enum [ok, broken, unverified]` → `verdict: enum [ok, broken]` in `loomwright/docs/result-schemas/code-review-result.md` |
| `loomwright/scripts/test-contract-impact-lens.sh` — the search enum is identical in the validator, the reviewer prompt and the schema doc | flip `search: enum [lsp, grep, repo_map]` → `search: enum [lsp, grep]` in `loomwright/docs/result-schemas/code-review-result.md` |
| `loomwright/scripts/test-contract-impact-lens.sh` — grep for the old field name finds the unchanged consumer | flip `.state` → `.status` in `loomwright/scripts/fixtures/contract-impact-rename/read-status.sh` |
| `loomwright/scripts/test-contract-impact-lens.sh` — the before and after producers differ only by the renamed field | flip `"status"` → `"state"` in `loomwright/scripts/fixtures/contract-impact-rename/emit-status.after.sh` |
| `loomwright/scripts/test-contract-impact-lens.sh` — the reviewer prompt carries the zero-hits rule | flip `Zero hits are not evidence of zero consumers` → `Zero hits mean no consumers` in `loomwright/agents/code-reviewer.md` |
| `loomwright/scripts/test-contract-impact-lens.sh` — step 4b names the consumer-test command rule | flip `name the command in reason` → `name it` in `loomwright/agents/code-reviewer.md` |
| `loomwright/scripts/test-contract-impact-lens.sh` — step 4b never makes the lens depend on LSP | flip `never skip the lens for want of LSP` → `skip the lens without LSP` in `loomwright/agents/code-reviewer.md` |
| `loomwright/scripts/test-contract-impact-lens.sh` — step 4b treats a doc or prompt as a consumer | flip `a doc or prompt that quotes the old shape is a consumer` → `a doc is not a consumer` in `loomwright/agents/code-reviewer.md` |
| `loomwright/scripts/test-contract-impact-lens.sh` — step 4b states the consumer cap | flip `read at most 10 consumers per contract` → `read some consumers` in `loomwright/agents/code-reviewer.md` |
| `loomwright/scripts/test-contract-impact-lens.sh` — step 4b runs no consumer test without the directive | flip `run no consumer test without it` → `run consumer tests` in `loomwright/agents/code-reviewer.md` |
| `loomwright/scripts/test-contract-impact-lens.sh` — step 4b handles an environmental test error | flip `a consumer test that errors for an environmental reason` → `a consumer test that errors` in `loomwright/agents/code-reviewer.md` |
| `loomwright/scripts/test-contract-impact-lens.sh` — step 1 points to step 4b | flip `consumer search is step 4b` → `consumer search is optional` in `loomwright/agents/code-reviewer.md` |
| `loomwright/scripts/test-contract-impact-lens.sh` — step 1 no longer carries the old LSP consumer bullet (an absence check) | re-add the base line `find-references, and call-hierarchy analysis` to step 1 of `loomwright/agents/code-reviewer.md` (an insertion, not one of the two machine-applicable forms: reads `unverified` to the script and is the reviewer's to apply) |
| `loomwright/scripts/test-heal-review-scope-seam.sh` — (a2) the SKILL.md scope line keeps a broken-consumer finding reportable | flip `a broken changed-contract consumer finding` → `a consumer finding` in `loomwright/skills/self-heal-advisory/SKILL.md` |
| `loomwright/scripts/test-heal-review-scope-seam.sh` — (a2) the code-reviewer paragraph keeps a broken-consumer finding reportable | flip `a broken changed-contract consumer finding` → `a consumer finding` in `loomwright/agents/code-reviewer.md` |

So that every machine-applicable row applies by script, the worker writes each quoted source literal verbatim and exactly once in its file. In the validator: the six `if …:` lines above (entries are iterated as `item`; `raw` is the parsed top-level value; `found` is `as_int`'s integer result, `None` when it is not an integer; `broken` is true when any entry's verdict is `broken`) and the three tuples `CONTRACT_IMPACT_KEYS`, `CONTRACT_IMPACT_SEARCHES`, `CONTRACT_IMPACT_VERDICTS`. In the schema doc: `verdict: enum [ok, broken, unverified]` and `search: enum [lsp, grep, repo_map]`. In the fixtures: `.state` once in `read-status.sh`, `"status"` once in `emit-status.after.sh`. In the two prose files: each quoted phrase once. Each pin asserts its own needle, so no mutant stays green through a neighbouring branch. The unknown-value cases use `verdict: safe` and `search: guess`.

## Subtask Structure

| # | Title | Acceptance Criteria Subset | Est. Files (modify/create) | Skills | Status |
|---|-------|---------------------------|---------------------------|--------|--------|
| 1 | Changed-contract consumers lens + required `contract_impact` record | all | 18 modify, 6 create | `skills/quality-checklist/SKILL.md`, `skills/unit-testing/SKILL.md` | LAUNCHABLE |

### Subtask Contracts

```yaml
# Subtask 1 — lens, record, validator rule p, tests, budgets, fragment
provides:
  - {kind: "symbol", path: "loomwright/scripts/validate-code-review-result.py", name: "_check_contract_impact"}
  - {kind: "symbol", path: "loomwright/scripts/validate-code-review-result.py", name: "CONTRACT_IMPACT_VERDICTS"}
  - {kind: "symbol", path: "loomwright/docs/result-schemas/code-review-result.md", name: "contract_impact"}
  - {kind: "symbol", path: "loomwright/agents/code-reviewer.md", name: "Changed-contract consumers lens"}
  - {kind: "file", path: "loomwright/scripts/test-contract-impact-lens.sh"}
  - {kind: "file", path: "loomwright/scripts/fixtures/contract-impact-rename/emit-status.before.sh"}
  - {kind: "file", path: "loomwright/scripts/fixtures/contract-impact-rename/emit-status.after.sh"}
  - {kind: "file", path: "loomwright/scripts/fixtures/contract-impact-rename/read-status.sh"}
  - {kind: "file", path: "loomwright/scripts/fixtures/contract-impact-rename/expected-result.md"}
  - {kind: "file", path: "changelog.d/reviewer-changed-contract-consumers.md"}
requires: []
lanes:
  - "loomwright/agents/code-reviewer.md"
  - "loomwright/docs/result-schemas/code-review-result.md"
  - "loomwright/docs/result-schemas/schema-versioning.md"
  - "loomwright/docs/HOOKS.md"
  - "loomwright/docs/prompt-token-budgets.json"
  - "loomwright/docs/ARCHITECTURE_CONTRACTS.md"
  - "loomwright/scripts/validate-code-review-result.py"
  - "loomwright/scripts/test-validate-code-review-result.sh"
  - "loomwright/scripts/test-send-telemetry-core.sh"
  - "loomwright/scripts/test-telemetry-threads.sh"
  - "loomwright/scripts/telemetry-fixtures/code-review-fail.json"
  - "loomwright/scripts/telemetry-fixtures/code-review-shuffled.json"
  - "loomwright/scripts/telemetry-fixtures/golden/*"
  - "loomwright/scripts/test-heal-review-scope-seam.sh"
  - "loomwright/scripts/test-contract-impact-lens.sh"
  - "loomwright/scripts/fixtures/contract-impact-rename/*"
  - "loomwright/scripts/fixtures/phase45-reviewer-prompt-base.txt"
  - "loomwright/skills/self-heal-advisory/SKILL.md"
  - "scripts/check-contract-parity.sh"
  - "loomwright/scripts/test-check-contract-parity.sh"
  - "loomwright/commands/code-reviewer.md"
  - "loomwright/docs/loop-inventory/supervisor.md"
  - "changelog.d/reviewer-changed-contract-consumers.md"
external_requires: []
```

## Context Pack

### Pack 1
- check: bash scripts/ci-local.sh --affected
- loomwright/agents/code-reviewer.md:216-223 — Review Process step 1; the LSP bullet becomes a pointer to step 4b
- loomwright/agents/code-reviewer.md:255-263 — step 4, the Adversarial-Input Lens; step 4b goes directly after it
- loomwright/agents/code-reviewer.md:265-282 — step 5: the EXECUTION DIRECTIVE gate, mutation guardrails and the `unverified` binding step 4b points to
- loomwright/agents/code-reviewer.md:109 — the HEAL RE-REVIEW SCOPE paragraph and its always-reportable list
- loomwright/agents/code-reviewer.md:377-416 — Output Format key sentence and the Environment-Blocked example block
- loomwright/scripts/validate-code-review-result.py:148-166 — the tuples for rules m and n; rule p's tuples follow the same style
- loomwright/scripts/validate-code-review-result.py:322-376 — where `_check_v3` calls the optional-field checks, and `_check_cannot_determine` as the model
- loomwright/docs/result-schemas/code-review-result.md:42-53 — the schema block's sibling fields; the new field goes before `summary`
- loomwright/docs/result-schemas/code-review-result.md:74-78 — the v3 validation-rule bullets
- loomwright/scripts/test-validate-code-review-result.sh:125-216 — base fixtures `v3-diff.md`, `v3-audit.md`, `v2.md` and the `sub` helper
- loomwright/scripts/test-validate-code-review-result.sh:404-480 — sections K and L, the model for a rule section, its mutation control and a parity check
- loomwright/scripts/test-heal-review-scope-seam.sh:57-61 — the `EX_*` literals
- loomwright/scripts/test-heal-review-scope-seam.sh:157-170 — `chk_exempt_on()` and its loop
- loomwright/skills/self-heal-advisory/SKILL.md:228 — the spawn-prompt HEAL RE-REVIEW SCOPE line
- loomwright/scripts/test-send-telemetry-core.sh:391-402 — `review_block`
- loomwright/scripts/test-send-telemetry-core.sh:453-462 — the `content-review.json` builder
- loomwright/scripts/test-telemetry-threads.sh:124-130 — `review()`
- scripts/check-contract-parity.sh:359 — the code-reviewer MANIFEST row
- loomwright/scripts/test-check-contract-parity.sh:77 — the fixture's code-reviewer field list (the fixture prompt line is at 115)
- loomwright/commands/code-reviewer.md:90-113 — the first example block (the second starts at 137)
- loomwright/docs/loop-inventory/supervisor.md:804 — row SV-785
- loomwright/docs/HOOKS.md:26 — the code-reviewer hook row
- loomwright/docs/prompt-token-budgets.json:7 — the `code-reviewer` agent budget row
- loomwright/docs/ARCHITECTURE_CONTRACTS.md:597 — its mirror row

## Parallelism Analysis

single-agent (no fan-out)

### Batch Plan
- **Recommended workers:** 1

## Skill References

| Subtask | Skills |
|---------|--------|
| 1 | `skills/quality-checklist/SKILL.md`, `skills/unit-testing/SKILL.md` |

## Risk Assessment

| Risk | Impact | Mitigation |
|------|--------|------------|
| Scope: 24 files in one subtask, and the plan needs files outside the requirement's Touches. Source: Feasibility (Phase 2.5). | HIGH | Paths are recorded in `## Scope widening` for the coordinator. Most edits are one line; the Context Pack names every edit site. One subtask keeps the key set, enum and phrases identical across prompt, validator, schema and tests. |
| A required field on v3 rejects every v3 block that lacks it. Measured in a scratch copy with the rule added: `test-validate-code-review-result.sh` (18 failures), `test-send-telemetry-core.sh` (19), `test-telemetry-threads.sh` (69) and `test-telemetry.sh` (the two `code-review-*.json` fixtures exit 5) go red; 11 other suites that mention the block stay green under the validator rule alone. Separately, appending the field to the parity MANIFEST turns `test-check-contract-parity.sh`'s expect-0 fixture cases red until its fixture lists gain the field. | HIGH | AC15 and the Touched-file invariants list each builder to edit. Run all four suites before hand-back. |
| A reviewer running from an older installed plugin copy keeps emitting blocks without the field until the release is installed; the validator ships in the same plugin version as the prompt, so the two change together. | LOW | No window is needed: prompt and hook are one install unit. Stated in schema-versioning.md. |
| Prior churn (postmortem ledger): `ARCHITECTURE_CONTRACTS.md` (106 entries), `prompt-token-budgets.json` (52), `agents/code-reviewer.md` (18) recur with `drain_churn`, `self_heal_churn` and `convention_mismatch`, and a `self_heal_miss` was recorded. Source: Prior churn (postmortem ledger). | HIGH | Re-measure with `bash scripts/check-token-budget.sh` after the last prompt edit, then update the JSON row and the mirror row together. Grep the old budget numbers repo-wide before hand-back; a green doc-currency run is not sufficient. |
| Token and turn cost: consumer reads add work to every review and make hitting the 40-turn limit before the result block more likely. | MEDIUM | The cap of 10 and the `unverified`-with-count rule; step 4b is written tightly. |
| False `ok`: a grep that finds nothing reads as safe. | MEDIUM | Prompt rule plus the validator's `ok` with `consumers_found: 0` block (AC5). |
| The lens cannot be proven end to end in CI: the fixture test proves the case is a real rename break and that the expected record validates, not that a model produces it. The Phase 4.5 reviewer for this PR runs from the installed plugin, not this branch. | MEDIUM | Stated here as the honest limit. A live replay is a follow-up through `loomwright/evals/phase45-reviewer/` once the release is installed. |
| Heal-round scoping could hide a consumer the last fix broke. | MEDIUM | AC13: the lens runs on the contracts the listed files change and the finding is always reportable, pinned in both files. |
| Rule p meets DO-NOT-REPORT: in a heal round a dismissed stale-doc finding may not be re-reported, yet a `broken` entry needs a listed issue. | LOW | Pinned: such an entry is recorded `unverified` with the dismissed finding named in `reason`. |
| Restated key list: the reviewer prompt must name the five entry keys to emit them, while the requirement makes the schema doc the single source. | LOW | The prompt names them once, `test-contract-impact-lens.sh` pins prompt, validator and schema doc to the same keys and enums, and every other doc points to the schema doc. |
| Verified lesson (review-process): a green `check-doc-currency.sh` is necessary, not sufficient. | LOW | Covered by the budget-row mitigation above. |

## Configuration
- **Workers:** 1
- **Mode:** single-agent
- **Estimated batches:** 1
- **Base Branch:** main

## Handoff
```
/supervisor job: .supervisor/jobs/pending/2026-12-17-reviewer-changed-contract-consumers.md
```

## Outcome
- **Status:** completed
- **Completed:** 2026-12-17T02:16:50Z
- **PR:** https://github.com/vikashruhilgit/loomwright/pull/1221
- **Branch:** feature/reviewer-changed-contract-consumers
- **Files changed:** 26
- **Heal loop ran:** true
- **Heal decision:** PASS
- **Heal iterations:** 1
- **Red team advisory:** disabled
- **Until-mergeable dispatched:** false
- **Test guard:** armed
- **Summary:** Added the Code Reviewer's changed-contract consumers lens (step 4b) and the required v3 contract_impact record (validator rule p), with fixtures, tests, budget raise and changelog fragment. Phase 4.5: round 1 raised four MEDIUM findings, all fixed in one fix commit; round 2 passed. Seven lower-priority findings are recorded as dismissed follow-ups.

## Not verified
- **a live Code Reviewer following step 4b on a real diff** — prompt behaviour; the installed plugin is the previous release, so no run used the edited prompt (subtask 1)
- **routed review seats (drain_reviewer, fallback_reviewer, evaluate_reviewer, code_reviewer through lens-run.sh with a non-Claude provider)** — no provider was run against the new required field (subtask 1)
- **the SubagentStop and Stop hooks firing in a live session with rule p** — the validator was run directly on payloads and raw text, not through the host (subtask 1)
- **the full CI suite** — only ci-local --affected plus 28 directly related suites ran locally; CI on the PR is the full gate (subtask 1)
