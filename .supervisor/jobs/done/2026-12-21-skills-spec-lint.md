# Supervisor Job: Skills-spec lint covers description, name shape, required keys and size

## Environment
- **Project:** ~/studio-work/loomwright-lanes/automate-2026-12-17-202218/L10
- **CLAUDE.md:** ✓ Found (fresh)
- **Git:** clean (0 files), branch: main
- **GitHub CLI:** ✓ Authenticated
- **Blockers:** 0 | **Warnings:** 0
- **Source requirement:** .supervisor/requirements/archive-approved/03-skills-spec-lint-covers-description-name-keys-and-size.md
- **Base commit:** e34d7213d99e4b788b8fb87fe48f660cf5aefec8

## Feasibility

| # | Check | Verdict | Detail |
|---|-------|---------|--------|
| 1 | Tech Stack Compatibility | GO | bash 3.2-safe shell + `jq`, the same stack every `loomwright/scripts/test-*.sh` suite uses |
| 2 | Dependency Availability | GO | `jq` already required by suites reading `loomwright/docs/*.json` (e.g. `test-build-capabilities.sh` reads `docs/cockpit.json`) |
| 3 | Architecture Fit | GO | extends the one existing skill-frontmatter checker in place; one new data file under `loomwright/docs/` beside the other `*.json` authorities |
| 4 | Scope vs Supervisor Capability | GO | 5 modify + 2 create, well under the `context-bound` bound; single subtask |
| 5 | Hard Blockers | GO | none — CI runs every `loomwright/scripts/test-*.sh` by glob (`scripts/ci-local.sh` suite glob), so no workflow edit is needed |

**Overall Verdict:** GO

## Task
**Goal:** Extend `loomwright/scripts/test-skill-frontmatter.sh` so every plugin `SKILL.md` is checked for a valid single-line `description` within the spec length, a spec-shaped `name`, and the required `version`/`lastUpdated` keys, plus an advisory line-size report — every limit read from one new committed `loomwright/docs/skills-spec.json` that cites its sources — and bring main to green by shortening the over-long `rules` skill description.

**Problem Statement:**
The owner, who ships skills in two plugins (`loomwright/skills/`, `stackpack/skills/`) that Claude Code lists and loads by their frontmatter, needs a skill whose description is missing, too long or unparseable, or whose name or version is malformed, to fail CI on the PR that introduces it.
Currently, `test-skill-frontmatter.sh` checks only leading frontmatter and `name` == directory; nothing checks `description`, `name` shape, `version` or `lastUpdated`, and `scripts/check-skills-index-sync.sh` skips a versionless skill, so it passes every gate. `loomwright/skills/rules/SKILL.md`'s description is 1,129 characters (1,131 bytes) against a 1,024-character spec limit.
Success looks like the suite going red on each defect class (proven by fixture mutants), green on main after the `rules` fix, with no limit number restated outside `skills-spec.json`.

**Baseline re-measured at base `e34d7213` (differs from the requirement's `8ec200e` snapshot — informational only):** 56 SKILL.md files (not 60) across three plugin dirs — 37 `loomwright/`, 18 `stackpack/`, 1 `selvedge/` — so "both plugins" in the carried criteria reads as "every plugin dir the glob scans"; `rules` is still the only description over 1,024 chars and every skill still has exactly one `name`/`description`/`version`/`lastUpdated`; files over 500 lines are now 4, all in `loomwright/`: `frontend-ui` (913), `review-heal` (612), `supervisor-readiness` (584), `self-heal-advisory` (528). The acceptance criteria assert no advisory count, so the change in this list does not affect them.

## Acceptance Criteria

All cases run inside `loomwright/scripts/test-skill-frontmatter.sh` under `hermetic-test-env.sh`. Fixture cases build trees under the suite's scratch dir, as section (3) does today. No network.

**Happy path**
- [ ] Given main with Part C applied, when `bash loomwright/scripts/test-skill-frontmatter.sh` runs, then it exits 0, reports the scanned count (> 0) across both plugins, and prints an `ADVISORY` line for each SKILL.md over `advisory_max_lines`. The suite asserts that advisories never fail it; it does not assert a count.
- [ ] Given a conforming fixture skill (`name: alpha` in `alpha/`, a quoted single-line description, `version: "1.0.0"`, `lastUpdated: "2026-10"`), then no `VIOLATION` line is printed for it.
- [ ] Given the suite's source, then every limit is read from `loomwright/docs/skills-spec.json` with `jq`, and no limit number appears as a literal in the suite (a grep case over the suite file).

**Edge cases**
- [ ] Given a description of exactly `description_max` characters, then it passes; given `description_max + 1`, then `VIOLATION … description is <n> chars > <max>`. Quotes are not counted. A description of `description_max` characters that contains multi-byte characters passes (characters, not bytes).
- [ ] Given `description: >` followed by indented lines, or `description: |`, then `VIOLATION … description is not a single-line scalar`.
- [ ] Given any other block-scalar indicator variant (`description: >-`, `description: |+`, `description: |2`), or a quoted value that opens but does not close on its line (`description: "abc`), then the same `VIOLATION … description is not a single-line scalar`. A `>-` fixture is among the cases.
- [ ] Given a skill with no `description:`, an empty one, or two `description:` lines, then a `VIOLATION` naming the case.
- [ ] Given a name `Alpha_1` in a directory `Alpha_1`, then the directory check passes but `VIOLATION … name fails name_pattern`. Given `a--b` in `a--b/`, then the same violation. Given a 65-character lowercase name equal to its directory, then `VIOLATION … name longer than name_max`.
- [ ] Given a skill with no `version:` (the case `check-skills-index-sync.sh` skips), then `VIOLATION … missing required key version`. Given `version: v1.2`, then `VIOLATION … version fails version_pattern`. Given no `lastUpdated:`, then `VIOLATION … missing required key lastUpdated`.
- [ ] Given a required key present with an empty value (`version:` with nothing after it, or `lastUpdated: ""`), then `VIOLATION … empty required key <key>` naming that key.
- [ ] Given a `stackpack`-shaped fixture skill (a second plugin dir) over `advisory_max_lines`, then its `ADVISORY` line names `none` as the hard size gate, and the suite still exits 0.

**Error scenarios**
- [ ] Given `skills-spec.json` missing, given it malformed, and given it without `description_max`, then in each case the suite exits non-zero with `skills-spec unreadable`.
- [ ] Given fixture mutants for the length rule, the block-scalar rule, the `version` presence rule and the `name_pattern` rule, then each is reported by its own `VIOLATION` line, so no new rule can turn vacuous without a red case. Given an over-length fixture with no other defect, then the suite's verdict for that tree has no `VIOLATION` (an advisory never becomes a failure). The existing (3) mutants A and B stay and stay green.
- [ ] Given Part C applied, then `bash scripts/check-skills-index-sync.sh`, `bash scripts/check-token-budget.sh`, `bash scripts/check-doc-currency.sh` and `bash scripts/check-vendor-coupling.sh` each exit 0.
- [ ] Given the finished change, then `bash scripts/ci-local.sh --affected` exits 0, and every suite it lists as not covered is run directly and passes (requirement Validation 3).

**Scope details carried from the requirement (Parts A–C), binding on the one worker:**
- **Part A — `loomwright/docs/skills-spec.json`** (CREATE) is the only home of the limits: `name_pattern` (`^[a-z0-9]+(-[a-z0-9]+)*$`), `name_max` (64), `description_max` (1024), `required_keys` (`name`, `description`, `version`, `lastUpdated`), `version_pattern` (`^[0-9]+\.[0-9]+\.[0-9]+$`, applied after unquoting), `advisory_max_lines` (500), and `sources` (one `{url, read_date, what}` per external limit — https://agentskills.io/specification and https://code.claude.com/docs/en/skills, read 2026-11-09 — and one repo pointer per repo-defined rule, e.g. `loomwright/skills/SKILL_TEMPLATE.md` for `version`/`lastUpdated`). No prose restates the numbers. `loomwright/skills/SKILL_TEMPLATE.md` gains ONE comment line pointing at the file; the suite's header points at the file instead of listing limits.
- **Part B — extend `test-skill-frontmatter.sh` in place:** same scan, same `frontmatter` / `fm_values` helpers, no second parser. New `VIOLATION <path>: <rule>` lines for every requirement Part B rule — `description` missing, empty, or present more than once; `description` a block scalar (`>`, `|` and every variant) or otherwise not a single-line scalar; `description` over `description_max` characters after unquoting; `name` failing `name_pattern` or longer than `name_max`; a `required_keys` entry missing **or empty**; `version` failing `version_pattern` — with at least the cases the criteria above name; the advisory names the hard size gate that applies — `check-token-budget.sh` for `loomwright/`, `none` for any other plugin dir (`stackpack/`, and `selvedge/`, whose one skill `selvedge/skills/verify/SKILL.md` the suite's `*/skills/*/SKILL.md` glob also scans and which already conforms). The spec file fails CLOSED (missing, malformed JSON or a missing key ⇒ `skills-spec unreadable`, non-zero) and never falls back to built-in numbers. Section (3)'s existing fixtures gain `version` and `lastUpdated` so they stay conforming.
- **Part C — main to green:** shorten `loomwright/skills/rules/SKILL.md`'s `description` to ≤ `description_max` characters, keeping its "Use when running /rules or modifying any part of the rules substrate" clause and key nouns; any detail the trimmed text carried that the body does not already state moves into the body (none deleted). Patch-bump that skill's `version` 1.4.1 → 1.4.2 and its `lastUpdated`, then regenerate the index with `bash scripts/check-skills-index-sync.sh --write`. No baseline or exemption file.
- **Release:** add `changelog.d/skills-spec-lint.md`; never hand-edit `loomwright/.claude-plugin/plugin.json`, `.claude-plugin/marketplace.json` or `CHANGELOG.md`; `bash scripts/check-version-bump.sh` passes.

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
| lint | `loomwright/scripts/test-skill-frontmatter.sh` (112) — the single skill-frontmatter checker; the requirement (owner decision OQ-K2) fixes this as the one home, and it stays far below the large-file threshold after the extension | `loomwright/docs/skills-spec.json` — the one home of every limit (new responsibility: limit authority) | HIGH |
| template | `loomwright/skills/SKILL_TEMPLATE.md` (44) — one comment line | — | HIGH |
| rules fix | `loomwright/skills/rules/SKILL.md` (375) — description trim, moved detail into body, version/lastUpdated bump | — | HIGH |
| index | `loomwright/skills/SKILLS_INDEX.md` (72) — regenerated only, by `check-skills-index-sync.sh --write` (the `Rules` row's version/date cells) | — | HIGH |
| release | — | `changelog.d/skills-spec-lint.md` | HIGH |
| budget (conditional) | `loomwright/docs/prompt-token-budgets.json` (83) and its mirror row in `loomwright/docs/ARCHITECTURE_CONTRACTS.md` (1072) — **only if** `check-token-budget.sh` reports the `rules` skill over its budget after the body move (expected: no edit; measured 8,255 vs budget 9,081) | — | LOW |

> **Validator-owned surfaces:** `check-skills-index-sync.sh` owns the `SKILLS_INDEX.md` row cells (regenerate with `--write`, never hand-edit); `check-token-budget.sh` owns the `rules` skill budget entry; `check-doc-currency.sh` scans `loomwright/docs/` and `skills/` (no count or version claim is added); `check-vendor-coupling.sh` scans `loomwright/` — the spec file's URLs and text must contain no counted token (e.g. `.claude/`; `code.claude.com/docs` is not one).

**Module layout:** no MODIFY path is at or past the 500-line threshold except `ARCHITECTURE_CONTRACTS.md` (1072), which is touched only conditionally and only to update its existing `rules` mirror row (the single sanctioned mirror of `prompt-token-budgets.json`, no new responsibility). The new limit-authority responsibility gets a CREATE (`skills-spec.json`). The new checks reuse the suite's own `frontmatter` / `fm_values` helpers — no helper is copied from `check-skills-index-sync.sh` or `build-capabilities.sh`.

### File Overlap Detection

Single subtask — no overlap analysis needed.

### Relevant Skills

| Group | Skills |
|-------|--------|
| lint, rules fix | `skills/quality-checklist/SKILL.md` |

## Touched-file invariants

> Grounded at base `e34d7213d99e4b788b8fb87fe48f660cf5aefec8`. Every worker re-checks the entries for the files in its lanes before hand-back.

- **`loomwright/scripts/test-skill-frontmatter.sh`** — keep: it sources the hermetic env first (`. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/hermetic-test-env.sh"`), the exit-code contract (`# Exit 0 = all pass, 1 = any assertion failed, 2 = fixture setup broken.`), bash 3.2 portability (`# Portability: bash 3.2 safe (macOS) + Linux CI. No GNU-only flags, no mapfile, no sed -i.`), the scratch-dir trap (`trap '[ -n "${SCRATCH:-}" ] && rm -rf "$SCRATCH"' EXIT`), the 0-file refusal (`a 0-file run would be a vacuous green`) and `check_root`'s last line `echo "COUNT $count"`; the existing name checks stay (`name '$names' != directory '$dir'`, `no leading frontmatter block`) and section (3) mutants A and B keep their exact grep needles (`name 'gamma-skill' != directory 'gamma'`). reuse: the file's own `frontmatter()` and `fm_values()` helpers for every new key read (owner decision: no second parser); new checks hook into `check_root` beside the existing ones (note `check_root` currently `continue`s after a name-count violation; whether the new key checks run before that `continue` is the worker's choice, but the existing violation texts must not change). Character counting must be locale-independent: `hermetic-test-env.sh` sets no `LC_ALL`/`LANG`, so bash `${#v}` and awk `length()` may count bytes under the C locale — count with `jq` (e.g. `jq -Rr length`, which counts code points) so the multi-byte at-limit case holds on macOS and Linux CI alike. Every limit read via `jq` from `loomwright/docs/skills-spec.json`; no limit literal in the file (an AC greps for it — the header comment must point at the spec file, not restate numbers). fired by: CI's loomwright self-test glob (`suite=(loomwright/scripts/test-*.sh loomwright/scripts/adapters/*/test-*.sh)` in `scripts/ci-local.sh`) and `run-self-tests.sh`. pinned by: `loomwright/scripts/fixtures/self-test-weights.tsv` (`loomwright/scripts/test-skill-frontmatter.sh`, shard weight only — no edit required).
- **`loomwright/skills/rules/SKILL.md`** — keep: every phrase `loomwright/scripts/test-rules-docs.sh` greps file-wide in this file (it uses `has() { grep -qiE -- "$2" "$1" 2>/dev/null; }`), e.g. `rules-check\.sh`, `\-\-no-cmd`, `add-rule\.sh`, `single-hop`, `two verbs are opposites|`?audit`? is NOT `?check`?` and the same-line audit/never-executes pattern — verified at base that each already matches in the body (lines after the frontmatter), so trimming the description alone cannot turn it red, but any wording moved into the body must not remove an existing body match; keep the `Executing any .{0,3}/rules.{0,3} flow` When-to-Use region (`(h4)` assertion). keep the "Use when running /rules or modifying any part of the rules substrate" clause. mirror: the `Rules` row of `loomwright/skills/SKILLS_INDEX.md` (`| Rules | \`rules/\` |`) carries this file's `version`/`lastUpdated` — regenerate with `bash scripts/check-skills-index-sync.sh --write`, never by hand. pinned by: `loomwright/scripts/test-rules-docs.sh` (`SKILL="$PLUGIN_ROOT/skills/rules/SKILL.md"`).
- **`loomwright/skills/SKILL_TEMPLATE.md`** — keep: leading frontmatter with `name:` and `description:` (section (2) of the suite: `the template carries a description: placeholder`); the added comment line must not break that frontmatter block (put it as a YAML `#` comment inside the block, or in the body). It is a loose root file, not a skill dir (`scripts/check-token-budget.sh`: `(SKILLS_INDEX.md, SKILL_TEMPLATE.md) are not skill dirs.`), so no budget entry is needed.
- **`loomwright/docs/prompt-token-budgets.json` + its mirror row in `loomwright/docs/ARCHITECTURE_CONTRACTS.md` §"Prompt Token Budgets"** (edited only if `check-token-budget.sh` reports `rules` over budget) — keep: the entry shape and the measured + ~10% headroom convention (`"rules": {"budget": 9081, "measured": 8255`); mirror: the `| \`rules\` | 9081 | 8255 |` row in `ARCHITECTURE_CONTRACTS.md` is updated in the SAME change as the JSON entry, never one without the other. pinned by: `scripts/check-token-budget.sh` (reads the JSON; fails CI CLOSED on a skill dir with no entry). Expected outcome: no edit to either file.

## Pin mutations

| Pin | Mutation (one line, applied to the code the pin protects) |
|-----|-------------------------------------------------------------|
| `loomwright/scripts/test-skill-frontmatter.sh` — length mutant (`description is <n> chars > <max>`) | delete the description-length comparison line in `check_root` → the `description_max + 1` mutant must go red |
| `loomwright/scripts/test-skill-frontmatter.sh` — block-scalar mutant (`description is not a single-line scalar`) | delete the block-scalar (`>` / `\|`) test line in `check_root` → the `description: >` and `description: \|` mutants must go red |
| `loomwright/scripts/test-skill-frontmatter.sh` — `version` presence mutant (`missing required key version`) | delete the `required_keys` loop's missing-key echo in `check_root` → the no-`version:` and no-`lastUpdated:` mutants must go red |
| `loomwright/scripts/test-skill-frontmatter.sh` — `name_pattern` mutant (`name fails name_pattern`) | delete the `name_pattern` match line in `check_root` → the `Alpha_1` and `a--b` mutants must go red |
| `loomwright/scripts/test-skill-frontmatter.sh` — `skills-spec unreadable` case | flip the spec-unreadable exit to a fall-through (remove the non-zero exit after the `skills-spec unreadable` message) → the missing / malformed / no-`description_max` cases must go red |
| `loomwright/scripts/test-skill-frontmatter.sh` — advisory-never-fails case | make the `ADVISORY` branch also emit a `VIOLATION` line → the over-length-only fixture case must go red |
| `loomwright/scripts/test-skill-frontmatter.sh` — multi-byte at-limit case | replace the `jq` code-point count with bash `${#v}` under `LC_ALL=C` in `check_root` → the multi-byte `description_max`-character fixture must go red |
| `loomwright/scripts/test-skill-frontmatter.sh` — no-limit-literal grep case | inline the `description_max` value as a numeric literal in the suite in place of its `jq` read → the no-literal grep case must go red |
| `loomwright/scripts/test-skill-frontmatter.sh` — description missing / empty / duplicate cases | delete the description-count check line in `check_root` → the no-`description:`, empty and two-`description:` mutants must go red |
| `loomwright/scripts/test-skill-frontmatter.sh` — `name_max` case | delete the `name_max` comparison line in `check_root` → the 65-character name mutant must go red |
| `loomwright/scripts/test-skill-frontmatter.sh` — `version_pattern` case | delete the `version_pattern` match line in `check_root` → the `version: v1.2` mutant must go red |
| `loomwright/scripts/test-skill-frontmatter.sh` — empty required key case | delete the empty-value branch of the `required_keys` loop in `check_root` → the empty `version:` / `lastUpdated: ""` mutants must go red |
| `loomwright/scripts/test-skill-frontmatter.sh` — block-scalar variant case | narrow the block-scalar test to the exact values `>` and `\|` → the `>-` mutant must go red |
| `loomwright/scripts/test-skill-frontmatter.sh` — stackpack advisory names `none` | hard-code the advisory's gate name to `check-token-budget.sh` → the stackpack-shaped over-length case must go red |
| `loomwright/scripts/test-skill-frontmatter.sh` — section (1) real-tree scan | restore the 1,129-character `description` in `loomwright/skills/rules/SKILL.md` → section (1) must go red |

## Subtask Structure

| # | Title | Acceptance Criteria Subset | Est. Files (modify/create) | Skills | Status |
|---|-------|---------------------------|---------------------------|--------|--------|
| 1 | Skills-spec file + extended frontmatter lint + `rules` description fix | all | 4 modify (+2 conditional), 2 create | `skills/quality-checklist/SKILL.md` | LAUNCHABLE |

### Subtask Contracts

```yaml
# Subtask 1
provides:
  - {kind: "file", path: "loomwright/docs/skills-spec.json"}
  - {kind: "symbol", path: "loomwright/docs/skills-spec.json", name: "description_max"}
  - {kind: "symbol", path: "loomwright/docs/skills-spec.json", name: "name_pattern"}
  - {kind: "symbol", path: "loomwright/docs/skills-spec.json", name: "advisory_max_lines"}
  - {kind: "symbol", path: "loomwright/scripts/test-skill-frontmatter.sh", name: "skills-spec unreadable"}
  - {kind: "symbol", path: "loomwright/scripts/test-skill-frontmatter.sh", name: "ADVISORY"}
  - {kind: "symbol", path: "loomwright/skills/SKILL_TEMPLATE.md", name: "skills-spec.json"}
  - {kind: "symbol", path: "loomwright/skills/rules/SKILL.md", name: "1.4.2"}
  - {kind: "symbol", path: "loomwright/skills/SKILLS_INDEX.md", name: "1.4.2"}
  - {kind: "file", path: "changelog.d/skills-spec-lint.md"}
requires: []
lanes:
  - "loomwright/docs/skills-spec.json"
  - "loomwright/scripts/test-skill-frontmatter.sh"
  - "loomwright/skills/SKILL_TEMPLATE.md"
  - "loomwright/skills/rules/SKILL.md"
  - "loomwright/skills/SKILLS_INDEX.md"
  - "loomwright/docs/prompt-token-budgets.json"
  - "loomwright/docs/ARCHITECTURE_CONTRACTS.md"
  - "changelog.d/skills-spec-lint.md"
external_requires:
  - "jq (already required by sibling suites; available in CI and ci-local.sh)"
```

## Context Pack

### Pack 1
- check: bash loomwright/scripts/test-skill-frontmatter.sh
- loomwright/scripts/test-skill-frontmatter.sh:1-21 — header WHY/RULE block to repoint at the spec file (no restated limits)
- loomwright/scripts/test-skill-frontmatter.sh:36-50 — the `frontmatter` / `fm_values` helpers every new check must reuse
- loomwright/scripts/test-skill-frontmatter.sh:52-68 — `check_root`, where the new VIOLATION/ADVISORY lines go (note the `continue` after a name-count violation)
- loomwright/scripts/test-skill-frontmatter.sh:88-108 — section (3) fixtures to add `version`/`lastUpdated` to, and mutants A/B to keep
- loomwright/skills/rules/SKILL.md:1-6 — the 1,129-char description and `version: "1.4.1"` / `lastUpdated` to bump
- loomwright/skills/SKILL_TEMPLATE.md:1-6 — template frontmatter that gains one comment line
- loomwright/scripts/test-rules-docs.sh:46-175 — file-wide phrase greps over the rules skill that must stay green
- loomwright/skills/SKILLS_INDEX.md:33 — the `Rules` row regenerated by `check-skills-index-sync.sh --write`

## Parallelism Analysis

single-agent (no fan-out)

### Batch Plan
- **Recommended workers:** 1

## Skill References

| Subtask | Skills |
|---------|--------|
| 1 | `skills/quality-checklist/SKILL.md` |

## Risk Assessment

| Risk | Impact | Mitigation |
|------|--------|------------|
| Routing signal: a shorter `rules` description could change when the model loads that skill | MEDIUM | Keep the "Use when running /rules or modifying any part of the rules substrate" clause and the key nouns (schema, `applies_to`, add/retract/check/audit, `--no-cmd`) |
| Spec drift: the external documents can change | LOW | Limits live only in `skills-spec.json` with URL + read date, so a change is one value |
| Vendor-coupling: `loomwright/docs/` is a `check-vendor-coupling.sh` scan root | MEDIUM | The spec file's URLs/text must contain no counted token (e.g. `.claude/`); run `bash scripts/check-vendor-coupling.sh` |
| Character vs byte counting differs by locale (bash `${#v}`, awk `length()` under C locale count bytes) | MEDIUM | Count characters with `jq` (code points), and keep the multi-byte at-limit fixture as the guard |
| The advisory goes unread | LOW | It prints next to the hard gate it names; promotion to a failure is a later owner choice (non-goal here) |
| Prior churn (postmortem ledger): `loomwright/skills/SKILLS_INDEX.md` (53) and `loomwright/skills/rules/SKILL.md` (12) touched in PRs with recurring `drain_churn`, `self_heal_churn`, `convention_mismatch`; a `self_heal_miss` recurred | HIGH | Regenerate the index only via `check-skills-index-sync.sh --write` (no hand edits — the `convention_mismatch` class); run `test-rules-docs.sh` and `check-token-budget.sh` locally before push; grep the OLD `1.4.1` value repo-wide after the bump |
| Baseline drift since the requirement's `8ec200e` snapshot (56 skills, 4 over 500 lines, not 60 / 6) | LOW | The criteria assert no advisory count; re-measure at implementation time, never hard-code the list |

## Configuration
- **Workers:** 1
- **Mode:** single-agent
- **Estimated batches:** 1
- **Base Branch:** main

## Handoff
```
/supervisor job: .supervisor/jobs/pending/2026-12-21-skills-spec-lint.md
```

## Outcome
- **Status:** completed
- **Completed:** 2026-12-21T23:06:28Z
- **PR:** https://github.com/vikashruhilgit/loomwright/pull/1267
- **Branch:** feature/skills-spec-lint
- **Files changed:** 6
- **Heal loop ran:** true
- **Heal decision:** PASS
- **Heal iterations:** 3
- **Red team advisory:** disabled
- **Until-mergeable dispatched:** false
- **Test guard:** armed
- **Summary:** Added loomwright/docs/skills-spec.json (every skill-frontmatter limit, with cited sources) and extended test-skill-frontmatter.sh to fail on a bad description, name, version or lastUpdated, plus a never-failing ADVISORY for oversize SKILL.md; the rules skill description was trimmed and quoted (1.4.2). Phase 4.5 ran 3 fix rounds (YAML-parsing correctness of the new rules, a pipefail grep -q CI failure, an invalid-YAML rules description, float-spelled spec ints) and a final-fix verification PASS; 5 LOW findings dismissed below the MEDIUM floor; CI green on 810265c5.

## Not verified
- **Linux CI run of test-skill-frontmatter.sh (GNU awk/jq versions)** — only macOS bash 3.2 and bash 5 runs observed locally; GitHub CI on the PR is the full gate (subtask 1)
- **host skill listing/routing of the shortened rules description** — no runtime probe of skill auto-loading; key nouns and the Use-when clause kept (subtask 1)
