# Supervisor Job: Telemetry privacy list catches every GitHub token prefix

## Environment
- **Project:** loomwright-lanes/automate-2026-12-17-202218/L8 (lane clone; repo `vikashruhilgit/loomwright`)
- **CLAUDE.md:** ✓ Found (fresh)
- **Git:** clean (0 files), branch: main
- **GitHub CLI:** ✓ Authenticated
- **Blockers:** 0 | **Warnings:** 0
- **Source requirement:** .supervisor/requirements/archive-approved/02-telemetry-privacy-list-catches-every-github-token-prefix.md
- **Base commit:** 10a146ef5f5d00283cd60e48866843401e290704

## Feasibility

| # | Check | Verdict | Detail |
|---|-------|---------|--------|
| 1 | Tech Stack Compatibility | GO | bash + inline python3 `re`, the same stack both pattern copies already use |
| 2 | Dependency Availability | GO | no new dependency; `hermetic-test-env.sh` and the fixture matrix already exist |
| 3 | Architecture Fit | GO | widens an existing fail-CLOSED deny-list and its fail-SAFE stderr redactor; the bimodal failure philosophy is unchanged |
| 4 | Scope vs Supervisor Capability | GO | ~13 files, well under 300 changed lines; 5 of the files are ~6-line JSON fixtures — one worker |
| 5 | Hard Blockers | GO | none; every MODIFY path exists at the base commit |

**Overall Verdict:** GO

## Task
**Goal:** Make the telemetry privacy deny-list (core, fail-CLOSED exit 2) and the wrapper's stderr redactor catch every GitHub token prefix — `ghp_`, `gho_`, `ghu_`, `ghs_`, `ghr_`, `github_pat_` — and pin the two inline copies together with a parity test.

**Problem Statement:**
The owner, who has opted in to telemetry and whose agents handle GitHub OAuth, user-to-server, App installation and fine-grained tokens, needs every GitHub token kind blocked from telemetry issues and redacted from `telemetry.log`, because telemetry is an egress path whose privacy gate is meant to fail CLOSED.
Currently both inline copies match only `ghp_`: the core's `PRIVACY_PATTERNS` row `ghp_[A-Za-z0-9]{20,}` (`github-token`) in `loomwright/scripts/send-telemetry-core.sh`'s `STAGE1_PY` heredoc, and the wrapper's stderr redactor `patterns` list in `loomwright/scripts/send-telemetry.sh`. `gho_`/`ghu_`/`ghs_`/`ghr_`/`github_pat_` tokens pass the scan, and reach `telemetry.log` unredacted. `ghs_` is what a GitHub App installation mints and `github_pat_` is today's default PAT format. Nothing stops the two copies drifting.
Success looks like: each of the five new prefixes exits 2 with a `PRIVACY_BLOCKED pattern=github-token|github-pat` line, the wrapper log line carries `[REDACTED:…]` markers, a parity test fails if the wrapper's regex set ever differs from the core's set minus `env-assignment`, and the three prose surfaces name the whole token family.

## Acceptance Criteria

All cases run in the existing suites under `hermetic-test-env.sh`, with no network.

**Code**
- [ ] AC1 — Given the core's `PRIVACY_PATTERNS`, when the change lands, then the `github-token` row's regex is `gh[pousr]_[A-Za-z0-9]{20,}` (one regex; `ghp_` behaviour unchanged), a new row `github_pat_[A-Za-z0-9_]{20,}` labelled `github-pat` sits directly after `github-token`, and `env-assignment` stays the last row.
- [ ] AC2 — Given the comment above `PRIVACY_PATTERNS` that today reads "The first 8 tuples are the wrapper's mapping; the 9th …", when the list grows, then the comment states the relation without a literal tuple count (e.g. "every row except the body-only `env-assignment` row is the wrapper's mapping") — house rule: a count lives in one place.
- [ ] AC3 — Given the wrapper's stderr redactor `patterns`, when the change lands, then it carries the same two rows (`gh[pousr]_[A-Za-z0-9]{20,}` → `[REDACTED:github-token]`, `github_pat_[A-Za-z0-9_]{20,}` → `[REDACTED:github-pat]`) in the same relative order, and the redactor python stays inside its single-quoted `-c '…'` argument (no single quote in any new line).

**Happy path (tests)**
- [ ] AC4 — Given a schema-valid result block carrying a bait token for each of `gho_`, `ghu_`, `ghs_` and `ghr_` (prefix + 20 to 35 alphanumerics), when the core runs, then each run exits 2 and stderr carries `PRIVACY_BLOCKED pattern=github-token`, never the token. Test: `test-send-telemetry-core.sh` Group 1, extended with one case per prefix (a separate per-prefix list — the label-keyed `SECRETS` list stays one row per label).
- [ ] AC5 — Given a bait `github_pat_` token (prefix + 20 or more of `[A-Za-z0-9_]`), when the core runs, then it exits 2 with `PRIVACY_BLOCKED pattern=github-pat`. Test: `test-send-telemetry-core.sh` Group 1 (`SECRETS` gains a `github-pat` row after `github-token`; the `privacy_label_count` assertion moves from 9 to 10; the Group 1 banner's secret-label count moves from 7 to 8).
- [ ] AC6 — Given the existing `ghp_` fixtures (`priv-github-token`, `secrets-bait-ghp.json`, `secrets-bait-lastmsg-ghp.json`), when the suites run, then they still exit 2 with `pattern=github-token`. Tests: `test-send-telemetry-core.sh`, `test-telemetry.sh`.
- [ ] AC7 — Given five new fixtures `loomwright/scripts/telemetry-fixtures/secrets-bait-{gho,ghu,ghs,ghr,github-pat}.json` (shaped like `secrets-bait-ghp.json`), when `test-telemetry.sh` runs its matrix, then each reads `WOULD_EXIT=2` in all three consent states (`none`, `allow_no_repo`, `allow_with_repo`). The existing `secrets-bait-*` glob discovers them; no count is hard-coded. The `Expected-WOULD_EXIT matrix` comment table near `expected_would_exit` (which lists every fixture by name) gains one row per new fixture, `2 / 2 / 2`.
- [ ] AC8 — Given a stub `send-telemetry-core.sh` beside a scratch copy of `send-telemetry.sh` that writes each new bait token to stderr, when the wrapper runs (scratch cwd, hermetic env), then the `telemetry.log` line carries `[REDACTED:github-token]` or `[REDACTED:github-pat]` and none of the token values, and the wrapper exits 0. Test: a new case in `test-telemetry.sh` (the first test of the wrapper's redactor).

**Edge cases (tests)**
- [ ] AC9 — Given near-misses `ghs_short`, `ghx_` + 24 alphanumerics (a letter outside `[pousr]`) and `github_pat_short`, when the core runs, then it does not privacy-block (exit 3 at missing consent, no `PRIVACY_BLOCKED`). Test: `test-send-telemetry-core.sh` Group 2, extended by adding the three near-misses to the existing `negatives.json` summary line (beside `sk-short` and `ghp_short`), so the existing `negatives_exit=3_not_2` / `negatives_no_privacy_block` assertions cover them.
- [ ] AC10 — Given the extracted `STAGE1_PY` (Group 7), then `PRIVACY_PATTERNS` contains both GitHub rows (the harness's `expected` label list gains `github-pat` after `github-token`; `PATTERN_LABELS_OK count=10`) and `scan_for_secret()` returns `github-token` for a `ghs_` bait and `github-pat` for a `github_pat_` bait. Test: `test-send-telemetry-core.sh` Group 7.
- [ ] AC11 — Given the core's `PRIVACY_PATTERNS` and the wrapper's `patterns`, when the parity case runs, then the wrapper's set of regex sources equals the core's set minus `env-assignment`. Test: a new parity case in `test-send-telemetry-core.sh` (reads the core list from the Group 7 extraction and the wrapper list from `send-telemetry.sh` itself).
- [ ] AC12 — Given the real-payload and plugin-facts groups (Groups 11 and 12), when the suite runs, then they stay green unchanged: the widened row adds no false block on them.

**Error scenarios (mutation)**
- [ ] AC13 — Given the core row reverted to `ghp_` only, then the `gho_`/`ghu_`/`ghs_`/`ghr_` Group 1 cases and their bait fixtures fail. Given the `github-pat` row removed from the core, then the `github-pat` case fails. Given either row removed from the wrapper only, then the parity case and the wrapper redaction case fail. (Rows in `## Pin mutations`.)

**Docs and release**
- [ ] AC14 — Given the three prose surfaces `loomwright/docs/TELEMETRY.md` (the pattern table and the "Stderr redaction" section), `loomwright/skills/telemetry/SKILL.md` ("What does NOT get sent") and `.claude-plugin/README.md` ("Privacy guarantees"), when the change lands, then each names the GitHub token family (`ghp_`, `gho_`, `ghu_`, `ghs_`, `ghr_`, `github_pat_`), not `ghp_` alone, and TELEMETRY.md's table has a row per regex the core now carries.
- [ ] AC15 — Given the release rule, when the PR is opened, then it adds `changelog.d/telemetry-privacy-github-token-prefixes.md`, never hand-edits `plugin.json`, `marketplace.json` or `CHANGELOG.md` (per-PR lane: fragment only, no bump), and `bash scripts/check-version-bump.sh` passes.
- [ ] AC16 — Given the finished change, when `bash loomwright/scripts/test-send-telemetry-core.sh`, `bash loomwright/scripts/test-telemetry.sh` and `bash scripts/ci-local.sh --affected` run, then all pass (the latter includes `check-token-budget.sh`, `check-doc-currency.sh` and `check-prompt-history-refs.sh`); any suite it lists as not covered is run directly.

## Scope widening
- loomwright/scripts/telemetry-fixtures/secrets-bait-*.json
- accepted: LP-SCOPE 2026-12-21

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

## File Impact Map

| Group | Files to Modify (lines at base) | Files to Create | Confidence |
|-------|----------------|-----------------|------------|
| core gate | `loomwright/scripts/send-telemetry-core.sh` (1437 — the single authority for the core list; two rows + one comment edit in place) | — | HIGH |
| wrapper redactor | `loomwright/scripts/send-telemetry.sh` (235) | — | HIGH |
| core tests | `loomwright/scripts/test-send-telemetry-core.sh` (1231 — extends Groups 1/2/7 in place and appends the parity case beside Group 7, which already extracts `STAGE1_PY`; a new file would duplicate that extraction) | — | HIGH |
| fixture matrix + wrapper test | `loomwright/scripts/test-telemetry.sh` (555 — the requirement names it as the home of the wrapper case; it already owns the fixture matrix) | `loomwright/scripts/telemetry-fixtures/secrets-bait-gho.json`, `…/secrets-bait-ghu.json`, `…/secrets-bait-ghs.json`, `…/secrets-bait-ghr.json`, `…/secrets-bait-github-pat.json` | HIGH |
| docs | `loomwright/docs/TELEMETRY.md` (2543 — the spec table lives here), `loomwright/skills/telemetry/SKILL.md` (232), `.claude-plugin/README.md` (570 — one bullet edited in place) | — | HIGH |
| budgets (conditional — only if `check-token-budget.sh` fails on the SKILL.md growth; 293 proxy tokens of headroom today) | `loomwright/docs/prompt-token-budgets.json` (`.skills.telemetry`), `loomwright/docs/ARCHITECTURE_CONTRACTS.md` (mirror row `` | `telemetry` | 3216 | 2923 | ``) | — | MEDIUM |
| release | — | `changelog.d/telemetry-privacy-github-token-prefixes.md` | HIGH |

**Total estimated files:** 7 modify (+2 conditional) + 6 create. No new responsibility gets a new module: the requirement's Owner decisions keep both pattern copies inline, pinned by the parity test.

> **Validator-owned surfaces:** `scripts/check-doc-currency.sh` scans the three doc files; `scripts/check-token-budget.sh` measures `skills/telemetry/` (conditional budget rows above).

## Touched-file invariants

> Grounded at base `10a146ef5f5d00283cd60e48866843401e290704`. Every worker re-checks the entries for the files in its lanes before hand-back.

- **`loomwright/scripts/send-telemetry-core.sh`** — keep: the list and helpers sit before any exit point because the test harness `exec()`s the extracted heredoc — anchor `Defined (with the two helpers below) BEFORE any exit point`; keep first-match-wins order with `env-assignment` last (body-only, `re.MULTILINE`); keep the raw/body stderr line shape `PRIVACY_BLOCKED pattern=` (label only, never content); keep `HOME_PATH_LABELS = frozenset(("macos-home-path", "linux-home-path"))` untouched (home paths redact, never block — non-goal). mirror: the wrapper's `patterns` in `send-telemetry.sh` (every row except `env-assignment`). pinned by: `test-send-telemetry-core.sh` — `awk '/STAGE1_PY <</{grab=1; next} grab && $0=="PY"{exit} grab{print}'` (the heredoc delimiter and the `STAGE1_PY <<` line must not change) and its `expected` label list.
- **`loomwright/scripts/send-telemetry.sh`** — keep: the wrapper is a fail-SAFE emitter that always exits 0; keep `' 2>/dev/null || echo 'redaction_failed')"` and `REDACTED_STDERR="redaction_unavailable"` (no python ⇒ drop stderr); the redactor python lives inside a single-quoted bash `-c '…'`, so no new line may contain a `'`; keep the comment `# (regex, label) tuples — keep aligned with send-telemetry-core.sh and TELEMETRY.md`; it reads stdin once (`INPUT="$(cat 2>/dev/null || true)"`) and exits 0 on every path, so the emitters chained behind it in the same hook leaf still run. fired by: `loomwright/hooks/hooks.json` SubagentStop leaves — `printf '%s' \"$payload\" | bash \"${CLAUDE_PLUGIN_ROOT}/scripts/send-telemetry.sh\" || true`, each chained with `emit-token-ledger.sh` (one also with `stamp-requirement-status.sh`). reuse: `CORE="$SCRIPT_DIR/send-telemetry-core.sh"` resolution from its own directory is what lets the wrapper test run a scratch copy beside a stub core; `elif [ "${LOOMWRIGHT_HOST_MODE:-}" = "1" ]; then` exits 0 early when `host-mode.sh` is absent beside the copy — `hermetic-test-env.sh` unsets `LOOMWRIGHT_HOST_MODE`, so the test must source it (or copy `host-mode.sh` and `run-root.sh` beside the wrapper). mirror: the core's `PRIVACY_PATTERNS`. pinned by: the new parity case and the new wrapper redaction case.
- **`loomwright/scripts/test-send-telemetry-core.sh`** — keep: `. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/hermetic-test-env.sh"`; keep `# (label, secret) — list order mirrors PRIVACY_PATTERNS in send-telemetry-core.sh.` true (the `github-pat` row goes after `github-token`); one `SECRETS` row per label (fixture names are `priv-<label>.json`), so the extra GitHub prefixes need their own list; the bash 3.2 rule "the harness is written to a file first (NOT a heredoc inside $(...))" applies to any new python harness (the parity case). reuse: `run_core`, `assert_eq`, `assert_match`, `assert_not_match`, `user_scope_none`, `consent_none`, and the Group 7 `$SANDBOX/stage1.py` extraction.
- **`loomwright/scripts/test-telemetry.sh`** — keep: `. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/hermetic-test-env.sh"`; the `    secrets-bait-*)` arms in `expected_would_exit` and the bait-coverage loop discover fixtures by glob — add no hard-coded count; reuse its `assert_eq`/`PASS_COUNT`/`FAIL_COUNT`/`FAIL_LINES` accounting so the summary's `RESULT  total=` stays honest.

## Closed enumerations touched

> Sibling grep at base `10a146ef`: `grep -rnF 'openai-key' --exclude=CHANGELOG.md --exclude-dir=.git --exclude-dir=.supervisor .` → 4 hits in 3 files.

- **`github-pat`** (sibling: `openai-key`) — must be named in:
  - `loomwright/scripts/send-telemetry-core.sh` — `PRIVACY_PATTERNS`, anchor `(re.compile(r"sk-[A-Za-z0-9]{20,}"),` — extend (new row after `github-token`).
  - `loomwright/scripts/send-telemetry.sh` — redactor `patterns`, anchor `"[REDACTED:openai-key]"` — extend (`[REDACTED:github-pat]`).
  - `loomwright/scripts/test-send-telemetry-core.sh` — the `SECRETS` list, anchor `("openai-key",      "sk-AAAAAAAAAAAAAAAAAAAAAAAA1234"),` — extend.
  - `loomwright/scripts/test-send-telemetry-core.sh` — the Group 7 harness `expected` list, anchor `expected = ["openai-key", "github-token", "api-key", "bearer", "password",` — extend.
  - `loomwright/docs/TELEMETRY.md` — the pattern table lists regexes, not labels (no `openai-key` hit), but it restates the list: extend with the widened and new regex rows (AC14). Its "Fail-closed behaviour" example `"pattern_name":"github_pat"` is an illustrative log line — no change required.

## Pin mutations

| Pin | Mutation (one line, applied to the code the pin protects) |
|-----|-------------------------------------------------------------|
| `loomwright/scripts/test-send-telemetry-core.sh` — Group 1 per-prefix cases `gho_`/`ghu_`/`ghs_`/`ghr_` + Group 7 `ghs_` scan | flip `gh[pousr]_[A-Za-z0-9]{20,}` → `ghp_[A-Za-z0-9]{20,}` in `loomwright/scripts/send-telemetry-core.sh` |
| `loomwright/scripts/test-send-telemetry-core.sh` — Group 1 `github-pat` case, Group 7 `PATTERN_LABELS_OK count=10` / label drift | delete `"github-pat"),` in `loomwright/scripts/send-telemetry-core.sh` |
| `loomwright/scripts/test-send-telemetry-core.sh` — `privacy_label_count` 10 (counts the test's own `SECRETS` rows, so its protected code is that list) | delete `("github-pat",` in `loomwright/scripts/test-send-telemetry-core.sh` |
| `loomwright/scripts/test-telemetry.sh` — the `secrets-bait-github-pat.json` matrix rows (WOULD_EXIT=2 in all three consent states) | delete `"github-pat"),` in `loomwright/scripts/send-telemetry-core.sh` |
| `loomwright/scripts/test-telemetry.sh` — the four new `secrets-bait-gh?.json` matrix rows | flip `gh[pousr]_[A-Za-z0-9]{20,}` → `ghp_[A-Za-z0-9]{20,}` in `loomwright/scripts/send-telemetry-core.sh` |
| `loomwright/scripts/test-send-telemetry-core.sh` — parity case; `test-telemetry.sh` — wrapper redaction case (`[REDACTED:github-pat]`) | delete `"[REDACTED:github-pat]"),` in `loomwright/scripts/send-telemetry.sh` |
| `loomwright/scripts/test-send-telemetry-core.sh` — parity case; `test-telemetry.sh` — wrapper redaction case (`[REDACTED:github-token]` for `ghs_`) | flip `gh[pousr]_[A-Za-z0-9]{20,}` → `ghp_[A-Za-z0-9]{20,}` in `loomwright/scripts/send-telemetry.sh` |
| `loomwright/scripts/test-send-telemetry-core.sh` — Group 2 near-miss `ghx_` | flip `gh[pousr]_` → `gh[a-z]_` in `loomwright/scripts/send-telemetry-core.sh` (near-miss must go red: exit 2) |
| `loomwright/scripts/test-send-telemetry-core.sh` — Group 2 near-miss `ghs_short` | flip `gh[pousr]_[A-Za-z0-9]{20,}` → `gh[pousr]_[A-Za-z0-9]{1,}` in `loomwright/scripts/send-telemetry-core.sh` (near-miss must go red: exit 2) |
| `loomwright/scripts/test-send-telemetry-core.sh` — Group 2 near-miss `github_pat_short` | flip `github_pat_[A-Za-z0-9_]{20,}` → `github_pat_[A-Za-z0-9_]{1,}` in `loomwright/scripts/send-telemetry-core.sh` (near-miss must go red: exit 2) |


## Subtask Structure

| # | Title | Acceptance Criteria Subset | Est. Files (modify/create) | Skills | Status |
|---|-------|---------------------------|---------------------------|--------|--------|
| 1 | Widen both telemetry GitHub-token rows, pin parity, add bait fixtures and wrapper test, update docs + fragment | all | 7 modify (+2 conditional), 6 create | `skills/quality-checklist/SKILL.md` | LAUNCHABLE |

### Subtask Contracts

```yaml
# Subtask 1
provides:
  - {kind: "symbol", path: "loomwright/scripts/send-telemetry-core.sh", name: "github-pat"}
  - {kind: "symbol", path: "loomwright/scripts/send-telemetry.sh", name: "[REDACTED:github-pat]"}
  - {kind: "file", path: "loomwright/scripts/telemetry-fixtures/secrets-bait-gho.json"}
  - {kind: "file", path: "loomwright/scripts/telemetry-fixtures/secrets-bait-ghu.json"}
  - {kind: "file", path: "loomwright/scripts/telemetry-fixtures/secrets-bait-ghs.json"}
  - {kind: "file", path: "loomwright/scripts/telemetry-fixtures/secrets-bait-ghr.json"}
  - {kind: "file", path: "loomwright/scripts/telemetry-fixtures/secrets-bait-github-pat.json"}
  - {kind: "file", path: "changelog.d/telemetry-privacy-github-token-prefixes.md"}
requires: []
lanes:
  - "loomwright/scripts/send-telemetry-core.sh"
  - "loomwright/scripts/send-telemetry.sh"
  - "loomwright/scripts/test-send-telemetry-core.sh"
  - "loomwright/scripts/test-telemetry.sh"
  - "loomwright/scripts/telemetry-fixtures/secrets-bait-*.json"
  - "loomwright/docs/TELEMETRY.md"
  - "loomwright/skills/telemetry/SKILL.md"
  - ".claude-plugin/README.md"
  - "loomwright/docs/prompt-token-budgets.json"
  - "loomwright/docs/ARCHITECTURE_CONTRACTS.md"
  - "changelog.d/telemetry-privacy-github-token-prefixes.md"
external_requires: []
```

## Context Pack

### Pack 1
- check: bash loomwright/scripts/test-send-telemetry-core.sh && bash loomwright/scripts/test-telemetry.sh
- loomwright/scripts/send-telemetry-core.sh:156-173 — the `PRIVACY_PATTERNS` list and its count-restating comment
- loomwright/scripts/send-telemetry.sh:155-171 — the wrapper's single-quoted redactor `patterns`
- loomwright/scripts/send-telemetry.sh:29-60 — `CORE` resolution and the host-mode early exit the wrapper test must clear
- loomwright/scripts/test-send-telemetry-core.sh:222-235 — `SECRETS` (one row per label)
- loomwright/scripts/test-send-telemetry-core.sh:286-304 — Group 1/2 fixture writers (near-miss summary line)
- loomwright/scripts/test-send-telemetry-core.sh:526-566 — Group 1/2 runs, `privacy_label_count`
- loomwright/scripts/test-send-telemetry-core.sh:860-966 — Group 7 extraction + harness (`expected`, `PATTERN_LABELS_OK`)
- loomwright/scripts/test-telemetry.sh:233-240 — `expected_would_exit` `secrets-bait-*` arm
- loomwright/scripts/test-telemetry.sh:378-395 — bait coverage loop
- loomwright/scripts/telemetry-fixtures/secrets-bait-ghp.json:1-6 — fixture shape to copy
- loomwright/docs/TELEMETRY.md:1783-1795 — pattern table
- loomwright/docs/TELEMETRY.md:1831-1840 — "Stderr redaction" (`ghp_...` example)
- loomwright/skills/telemetry/SKILL.md:100-106 — "What does NOT get sent"
- .claude-plugin/README.md:311-317 — "Privacy guarantees"

## Parallelism Analysis

single-agent (no fan-out)

No split: the `context-bound` file bound is nominally reached (13 files incl. 5 small JSON fixtures; budget rows conditional), but the change is well under 800 lines and every file serves one tightly coupled edit (two regex rows, their tests and their restated prose), which one worker must keep in sync — splitting docs off would separate the restated list from its authority.

### Batch Plan
- **Recommended workers:** 1
- **Estimated batches:** 1

## Skill References

| Subtask | Skills |
|---------|--------|
| 1 | `skills/quality-checklist/SKILL.md` |

## Risk Assessment

| Risk | Impact | Mitigation |
|------|--------|------------|
| Prior churn (postmortem ledger): touched paths `.claude-plugin/README.md`, `TELEMETRY.md`, `test-send-telemetry-core.sh`, `send-telemetry-core.sh`, `skills/telemetry/SKILL.md` have recurring `convention_mismatch`, `drain_churn` and `quality_gap` rounds, with a prior `self_heal_miss` | HIGH | Match each file's existing idiom (column-aligned tuples, the file's own assert helpers); update all five restating surfaces in the same commit; run both suites and `ci-local.sh --affected` before hand-back |
| False blocks: the widened row has no leading anchor, so a snake_case identifier ending in `gh[pousr]` + `_` + 20 alphanumerics would block a post | LOW | Over-blocking is the safe direction for this gate; Groups 2, 11 and 12 watch for it (AC9, AC12) |
| Restated-list drift: two code copies + three prose surfaces name the list; the parity test covers only the code copies | MEDIUM | AC14 updates all three prose surfaces in the same PR (house rule on restated lists) |
| Push protection: a bait fixture shaped like a real token could be flagged on push | MEDIUM | Bait lengths stay under real ones: under 36 chars after a `gh?_` prefix, under 82 after `github_pat_` (as the existing `ghp_` bait) |
| Wrapper test exits early: a scratch copy of `send-telemetry.sh` without `host-mode.sh` beside it exits 0 before running the core when `LOOMWRIGHT_HOST_MODE=1` is inherited (it is set in lane sessions) | MEDIUM | The test sources `hermetic-test-env.sh` (it unsets `LOOMWRIGHT_HOST_MODE`) and asserts the log line exists, so an early exit fails the case rather than passing it silently |
| Single quote in the wrapper redactor: the python sits inside bash `-c '…'`; a `'` in a new line breaks redaction into `redaction_failed` | MEDIUM | The wrapper redaction case asserts the `[REDACTED:…]` markers, which `redaction_failed` cannot produce |
| `skills/telemetry/SKILL.md` grows past its token budget (293 proxy tokens of headroom) | LOW | Only then raise `.skills.telemetry` in `prompt-token-budgets.json` and its `ARCHITECTURE_CONTRACTS.md` mirror row (measured + ~10%) |

## Configuration
- **Workers:** 1
- **Mode:** single-agent
- **Estimated batches:** 1
- **Base Branch:** main
- **Release:** per-PR lane — commit `changelog.d/telemetry-privacy-github-token-prefixes.md` only; do NOT run `scripts/bump-version.sh`; `bash scripts/check-version-bump.sh` must pass.

## Handoff
```
/supervisor job: .supervisor/jobs/pending/2026-12-21-telemetry-privacy-github-token-prefixes.md
```

## Outcome
- **Status:** completed
- **Completed:** 2026-12-21T09:47:00Z
- **PR:** https://github.com/vikashruhilgit/loomwright/pull/1262
- **Branch:** feature/telemetry-privacy-github-token-prefixes
- **Files changed:** 13
- **Heal loop ran:** true
- **Heal decision:** PASS
- **Heal iterations:** 0
- **Red team advisory:** disabled
- **Until-mergeable dispatched:** false
- **Test guard:** armed
- **Summary:** Core PRIVACY_PATTERNS and the wrapper stderr redactor now catch ghp_/gho_/ghu_/ghs_/ghr_ (github-token) and github_pat_ (github-pat), pinned by a Group 7b parity case, per-prefix and near-miss cases, five bait fixtures and the first wrapper-redaction test; TELEMETRY.md, the telemetry skill and the marketplace README name the full token family; changelog.d fragment only. Phase 4.5 review PASS on round 1 (consistency_audit) with two LOW findings dismissed below the MEDIUM fix floor; pin mutations 10/10 held; ground truth 2/2.

## Not verified
- **live SubagentStop hook running send-telemetry.sh in a real session** — tested only through a scratch copy of the wrapper beside a fake core (subtask 1)
