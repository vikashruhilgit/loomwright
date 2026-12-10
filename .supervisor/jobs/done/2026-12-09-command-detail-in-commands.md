# Supervisor Job: Command detail in `commands[]` — effect, needs, exclusive, subcommands, flags, effect_by

## Environment
- **Project:** ~/studio-work/loomwright-lanes/automate-2026-12-09-005520/L2
- **CLAUDE.md:** ✓ Found (fresh)
- **Git:** clean (0 files), branch: main
- **GitHub CLI:** ✓ Authenticated
- **Blockers:** 0 | **Warnings:** 0
- **Source requirement:** .supervisor/requirements/2026-12-03-190509-command-detail-in-commands.md
- **Base commit:** 1166b0773a4db1bdb70d8281cdcdff6598f3be4b

## Feasibility

| # | Check | Verdict | Detail |
|---|-------|---------|--------|
| 1 | Tech Stack Compatibility | GO | Bash 3.2 + jq generator (`loomwright/scripts/build-capabilities.sh`) already derives `commands[]` from command frontmatter via `fmval`; no new tool. |
| 2 | Dependency Availability | GO | jq is already required by the generator (`command -v jq`); nothing new. |
| 3 | Architecture Fit | GO | Additive fields on an existing published contract (`contract_schema_version` stays 1, owner decision 2026-12-03); the generator is the single writer of `capabilities.json`. |
| 4 | Scope vs Supervisor Capability | CAUTION | 22 command docs + generator + tests + contract doc + budgets ≈ 29 files (> 12 ⇒ `context-bound`); split into two sequential subtasks. `setup.md` is 20447 bytes against `test-command-parts.sh`'s never-retired `< 20480` router limit, so its frontmatter needs ~450 bytes freed in place. |
| 5 | Hard Blockers | GO | None. Closed PR #1079 (branch `claude/caps-contract-fields-37c19d`, head 4eab57e) proved the plugin loader accepts these keys on every command doc. |

**Overall Verdict:** CAUTION

## Task
**Goal:** Every `loomwright/commands/*.md` declares `effect`, `needs`, `exclusive`, `subcommands`, `flags` (and `effect_by` where a mode differs) in its frontmatter, and `build-capabilities.sh` validates them fail-closed and publishes them in `capabilities.json` `commands[]`.

**Problem Statement:**
A host app (Loomwright Studio) drawing an action area with Manual / Ask / Auto modes needs to know, per command, what it does (effect), what it needs, whether it owns the checkout, and its subcommands and flags.
Currently `commands[]` publishes only `name` and `description`, so a host must parse each command's prose doc. This causes hosts to guess, and every doc reshuffle breaks them.
Success looks like: `capabilities.json` `commands[]` carries `effect`, `needs`, `exclusive`, `subcommands`, `flags`, `effect_by` for every command, generated from frontmatter, with generation failing closed on a missing/off-enum key, a malformed list, an undocumented flag/subcommand, or an `effect_by` above `effect`.

**Out of scope (requirement non-goals):** host limits and the pin rule (no `host_limit` / `host_limits` field, no PINS_JQ — next story); `reports[]`, `actions[]`, `signals[]` and `docs/host-surfaces.json` (registry story); any change to a command's behaviour. Use closed PR #1079 (`git show 4eab57e8:<path>`) as evidence of a working frontmatter shape and per-command values, never as the spec — its `host_limit`, PINS_JQ and registry code must NOT be carried over.

## Acceptance Criteria

**Command detail (declare)**
- [ ] AC1 — Given every `loomwright/commands/*.md`, when its frontmatter is read, then it declares, each on its own one-line key: `effect:` one of `read | local-write | outward` (the most consequential class of any mode of the command); `needs:` a one-line flow list `[a, b]` of tool names (lower-case, e.g. `git`, `gh`, `jq`) or env names (`UPPER_CASE`), `[]` when none; `exclusive:` `true | false` (`true` iff the command takes the per-checkout run lock through `run-lock.sh acquire`); `subcommands:` and `flags:` one-line flow lists (`[]` when none); and `effect_by:` a one-line flow map `{key: class, ...}` present only when some declared subcommand, declared flag or the bare invocation (`default`) has a lower class than `effect` (never above it). Each value is a hand reading of that command's own doc (and its split parts), recorded honestly; the `description:` line is unchanged.
- [ ] AC2 — Given every command doc, when the diff is read, then the only change to each `loomwright/commands/*.md` is its added frontmatter keys — except `loomwright/commands/setup.md`, whose body is also condensed in place so the file stays `< 20480` bytes (`test-command-parts.sh` check F, never raised), without moving content out of `loomwright/commands/`, without changing its `description:`, any index/`See [..](..).` line or split marker, and without shortening any `${CLAUDE_PLUGIN_ROOT}/...` runtime path.

**Generation (validate + publish)**
- [ ] AC3 — Given a command doc whose frontmatter (a) lacks any of `effect`, `needs`, `exclusive`, `subcommands`, `flags`; (b) has `effect` or an `effect_by` class off the `read|local-write|outward` enum, or `exclusive` not `true|false`; (c) has `needs`/`subcommands`/`flags` not a one-line `[a, b]` list or `effect_by` not a one-line `{k: v}` map; (d) declares a subcommand or flag that neither the doc body nor any split part it names with a `<!-- split:begin <path> -->` marker (path resolved relative to `commands/`) mentions as a whole token; (e) has an `effect_by` key that is not a declared subcommand, declared flag or `default`; or (f) has an `effect_by` class above `effect`, when `bash loomwright/scripts/build-capabilities.sh` runs, then it exits 1 with ONE line `build-capabilities: commands/<file>: <reason>` and writes no output file. A split part named by a marker that does not exist also exits 1.
- [ ] AC4 — Given generation on the real tree, when `capabilities.json` is read, then every `commands[]` entry has `name`, `description`, `effect` (string), `needs`, `subcommands`, `flags` (string arrays, sorted codepoint order, de-duplicated, `[]` when empty), `exclusive` (boolean) and `effect_by` (object, keys sorted, `{}` when absent); `commands[]` stays sorted by `name`; two runs are byte-identical; the committed `loomwright/capabilities.json` is regenerated and `bash loomwright/scripts/build-capabilities.sh --check` exits 0.
- [ ] AC5 — Given `bash loomwright/scripts/test-build-capabilities.sh`, when it runs, then it passes and includes, on a fixture copy (whose `fixture_copy` now also copies `docs/command-parts`): one frontmatter mutant per AC3 rule (missing key, off-enum `effect`, off-enum `exclusive`, malformed list, malformed `effect_by` map, undocumented flag, undocumented subcommand, undeclared `effect_by` key, `effect_by` above `effect`, missing split part), each refused by the new generator with exit 1 and ONE `build-capabilities: commands/` stderr line that contains THAT rule's own reason text — the exact needle of its row in `## Pin mutations` (e.g. the missing-key mutant's line contains `missing required frontmatter key`), so a refusal by a different, later check never satisfies the assertion; each of those mutants also run through the PRE-change generator read with `git show <base>:loomwright/scripts/build-capabilities.sh` (base = this brief's Base commit, pinned in the test like `test-command-parts.sh`'s `SPLIT=`) and shown to exit 0 — printing exactly one `note:` line and skipping only that half when the commit is absent from the clone (a depth-1 CI checkout); a flag documented ONLY in a split part (e.g. a token present in `docs/command-parts/setup/*.md` but not in `commands/setup.md`) accepted; and the `(S)` schema predicate extended to the new `commands[]` field types.
- [ ] AC6 — Given `bash scripts/test-bump-version.sh`, when its capability-contract fixture (`make_caps_fixture`) builds a minimal plugin tree, then its fixture command doc declares the five required keys and every `caps:` check still passes (the bump's `capabilities.json` diff stays exactly one line).

**Contract**
- [ ] AC7 — Given `loomwright/docs/CAPABILITIES_CONTRACT.md`, when it is read, then its `### commands[]` section documents every new field (type, `[]`/`{}` empty forms, the enum, the `exclusive` = run-lock meaning, the `effect_by` "never above `effect`" rule and `default` key, and that the generator fails closed per AC3), and states the honest limit: the effect classification (and `needs`/`exclusive`) is a hand reading of each command's doc, checked by the generator for form — and flags/subcommands only for being mentioned — not for truth.
- [ ] AC8 — Given the generated contract, when `contract_schema_version` is read, then it is still `1`, and the `## Compatibility policy` section lists the new `commands[]` fields (`effect`, `needs`, `exclusive`, `subcommands`, `flags`, `effect_by`) as additive under the existing rule.

**Repo gates**
- [ ] AC9 — Given the finished branch, when `bash scripts/ci-local.sh --affected` runs, then it is green — including `scripts/check-token-budget.sh` (every command whose weight now exceeds its `.commands` budget re-baselined to measured + ~10% in `loomwright/docs/prompt-token-budgets.json`, with the mirror row in `loomwright/docs/ARCHITECTURE_CONTRACTS.md` §"Prompt Token Budgets" updated in the same change; `janitor` has ~9 proxy tokens of headroom at base and will need it), `loomwright/scripts/test-command-parts.sh`, `scripts/check-doc-currency.sh`, the version-bump fixtures and the pipefail grep gate; and `changelog.d/capabilities-command-detail.md` exists so `bash scripts/check-version-bump.sh` passes (this lane PR carries the fragment only and never runs `scripts/bump-version.sh`).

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
| command-frontmatter (Subtask 1) | `loomwright/commands/*.md` — all 22 command docs, lines at base: agent-help (398; 18614 B router), automate (128), autonomous (129), backlog (73), capability-check (197), code-reviewer (253), dreaming (203; 19571 B router), handoff (54), insights (153), janitor (44), launch-pad (264), obsidian (61), orchestrator (288), pr-postmortem (79), product-owner (719 — frontmatter keys only, extends its existing frontmatter block; no new responsibility lands in the file), propose (144), red-team-reviewer (210), review-pr (84), rules (197), setup (317; 20447 B router), supervisor (236), telemetry (267); `loomwright/docs/prompt-token-budgets.json` (82); `loomwright/docs/ARCHITECTURE_CONTRACTS.md` (1063 — one mirror row per re-baselined command, in its existing §"Prompt Token Budgets" table) | — | HIGH |
| generator + contract (Subtask 2) | `loomwright/scripts/build-capabilities.sh` (610 — append: it is the single, self-contained writer of `capabilities.json`, and `scripts/test-bump-version.sh` copies ONLY this file into its fixture, so a sourced helper module would break that fixture); `loomwright/scripts/test-build-capabilities.sh` (481); `loomwright/capabilities.json` (1271 — generated, never hand-edited); `loomwright/docs/CAPABILITIES_CONTRACT.md` (115); `scripts/test-bump-version.sh` (878 — one fixture line in `make_caps_fixture`; the existing home of the caps-bump fixture) | `changelog.d/capabilities-command-detail.md` | HIGH |

> **Validator-owned surfaces:** `scripts/check-token-budget.sh` (reads `loomwright/commands/<stem>.md` + `docs/command-parts/<stem>/`, budgets json, and the ARCHITECTURE_CONTRACTS.md mirror table — folded in above); `loomwright/scripts/test-command-parts.sh` check F (router `< 20480` bytes — satisfied by condensing `setup.md` in place, the test itself is NOT edited); `build-capabilities.sh --check` (CI staleness gate on `capabilities.json` — folded in); `scripts/check-doc-currency.sh` (files it scans may need updates; no count changes here); `scripts/check-version-bump.sh` (the fragment).

**Module layout:** new responsibility 1 — command-detail parsing/validation — appends to `build-capabilities.sh` (610, reason above), reusing its own `frontmatter()` / `fmval()` helpers rather than a new YAML reader; new responsibility 2 — the command-detail mutants — append to `test-build-capabilities.sh` (481 at base, the generator's single self-test). No helper is copied by 2+ siblings.

## Touched-file invariants

> Grounded at base `1166b0773a4db1bdb70d8281cdcdff6598f3be4b`. Every worker re-checks the entries for the files in its lanes before hand-back.

- **`loomwright/scripts/build-capabilities.sh`** — keep: `set -uo pipefail`; Bash 3.2 / BSD-safe (`# Bash 3.2 / BSD-safe: no GNU-only flags, no \`stat\`/\`date\``); the determinism contract (`every list is sorted (jq sort / sort_by, codepoint order, locale-independent), keys are` + `jq -n -S` assembly; file order via `env LC_ALL=C sort`); every fail-closed exit is ONE stderr line prefixed `build-capabilities: ` then `exit 1`; exit codes `# exit: 0 ok · 1 stale (--check) or a fail-CLOSED source inconsistency · 2 usage`; `--check NEVER writes any file`; `CONTRACT_SCHEMA_VERSION=1` unchanged; `commands[]` still `sort_by(.name)` with `description` from `fmval "$ROOT/commands/$rel" description`; reuse: `frontmatter()`, `fmval()`, `sorted_glob()`, the `$US` field separator and the `"$tmpd"` scratch dir; mirror: `docs/CAPABILITIES_CONTRACT.md` §"commands[]" must describe exactly what this file emits; fired by: CI's staleness step and `scripts/bump-version.sh` (which regenerates the contract and restores it on failure); pinned by: `loomwright/scripts/test-build-capabilities.sh` (`(S)` predicate `(.commands | all((.name|type=="string")`, `(N) commands[] names are exactly the command file stems`) and `scripts/test-bump-version.sh` (`cp "$GEN_SRC" "$d/loomwright/scripts/build-capabilities.sh"` — the generator must stay self-contained, sourcing no sibling file).
- **`loomwright/scripts/test-build-capabilities.sh`** — keep: `. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/hermetic-test-env.sh"`; the `ok`/`no` counters and final `test-build-capabilities: $pass passed, $fail failed`; static-only (no network, no gh); every mutant runs on a `fixture_copy` under `$tmp`, never the real tree; reuse: `fixture_copy`, `q`, `ok`/`no`; the header's lettered check list gains a line for the new section.
- **`scripts/test-bump-version.sh`** — keep: `make_caps_fixture` builds the minimal tree with the REAL generator and `( cd "$d" && bash loomwright/scripts/build-capabilities.sh ) || return 1`; the pin `caps: capabilities.json diff is exactly one line (plugin_version)` must stay green.
- **`loomwright/commands/*.md`** — keep: line 1 `---` and the closing `---` (the generator's `frontmatter()` reads only that block); `description:` byte-identical; every `${CLAUDE_PLUGIN_ROOT}/` runtime path; in every doc carrying split markers (`setup.md`, `dreaming.md`, `agent-help.md`, and `automate.md`'s `<!-- split:begin ../skills/automate-loop/command-lanes.md -->`) every `<!-- split:begin ` / `<!-- split:end ` / `<!-- index-only:begin -->` marker and `See [` index line untouched; pinned by: `loomwright/scripts/test-command-parts.sh` (`F. SIZE — each router is < 20480 bytes. Never retired`), `scripts/check-command-sync.sh` (code-reviewer.md thin-wrapper sentinel), `scripts/check-token-budget.sh`.
- **`loomwright/docs/prompt-token-budgets.json` / `loomwright/docs/ARCHITECTURE_CONTRACTS.md`** — mirror: a `.commands[<stem>]` `budget`/`measured` change is made in the same change to the `| \`<stem>\` | <budget> | <measured> |` row of §"Prompt Token Budgets" (`measured is the snapshot the mirror tables in ARCHITECTURE_CONTRACTS.md §'Prompt Token Budgets' must equal`); only rows whose live weight now exceeds the budget change.

## Closed enumerations touched

> Sibling grep at base `1166b0773a4db1bdb70d8281cdcdff6598f3be4b`: `grep -rnF 'local-write' --exclude=CHANGELOG.md --exclude-dir=.supervisor .` → 0 hits; `grep -rnF 'effect_by' --exclude=CHANGELOG.md --exclude-dir=.supervisor .` → 0 hits. The `effect` enum (`read`, `local-write`, `outward`) is new; no existing closed list names it.

- **`read` / `local-write` / `outward`** (new enum, no sibling) — must be named in:
  - `loomwright/scripts/build-capabilities.sh` — the one enum check / rank helper used for both `effect` and `effect_by` classes — create.
  - `loomwright/docs/CAPABILITIES_CONTRACT.md` — the `### commands[]` field table — extend.

## Pin mutations

Each needle below is the exact reason text of one fail-closed check and MUST appear on exactly ONE line of `build-capabilities.sh` (the line that performs that check; never quoted in a comment), and no needle is a substring of another reason, so rows 1–10 are machine-applicable (`scripts/run-pin-mutations.sh`). Rows 11–12 are **reviewer-applied** (D1 fallback): their code line is not fixed by this brief.

| Pin | Mutation (one line, applied to the code the pin protects) |
|-----|-------------------------------------------------------------|
| `loomwright/scripts/test-build-capabilities.sh` — missing required key mutant refused | delete `missing required frontmatter key` in `loomwright/scripts/build-capabilities.sh` |
| `loomwright/scripts/test-build-capabilities.sh` — off-enum `effect` mutant refused | delete `effect is not one of read\|local-write\|outward` in `loomwright/scripts/build-capabilities.sh` |
| `loomwright/scripts/test-build-capabilities.sh` — off-enum `exclusive` mutant refused | delete `exclusive is not true\|false` in `loomwright/scripts/build-capabilities.sh` |
| `loomwright/scripts/test-build-capabilities.sh` — malformed list mutant refused | delete `is not a one-line [a, b] list` in `loomwright/scripts/build-capabilities.sh` |
| `loomwright/scripts/test-build-capabilities.sh` — malformed `effect_by` map mutant refused | delete `effect_by is not a one-line {key: class} map` in `loomwright/scripts/build-capabilities.sh` |
| `loomwright/scripts/test-build-capabilities.sh` — undocumented flag mutant refused | delete `flag is not mentioned in the doc or its split parts` in `loomwright/scripts/build-capabilities.sh` |
| `loomwright/scripts/test-build-capabilities.sh` — undocumented subcommand mutant refused | delete `subcommand is not mentioned in the doc or its split parts` in `loomwright/scripts/build-capabilities.sh` |
| `loomwright/scripts/test-build-capabilities.sh` — undeclared `effect_by` key refused | delete `effect_by key is not a declared subcommand, flag or default` in `loomwright/scripts/build-capabilities.sh` |
| `loomwright/scripts/test-build-capabilities.sh` — `effect_by` above `effect` refused | delete `above the command's effect` in `loomwright/scripts/build-capabilities.sh` |
| `loomwright/scripts/test-build-capabilities.sh` — missing split part refused | delete `split part does not exist` in `loomwright/scripts/build-capabilities.sh` |
| `loomwright/scripts/test-build-capabilities.sh` — split-part-only flag accepted (reviewer-applied) | delete the one line in `loomwright/scripts/build-capabilities.sh` that appends a split part's text to the command's doc body (the flag check then reads only the router and refuses the part-only flag) |
| `loomwright/scripts/test-build-capabilities.sh` — `(S)` empty forms `[]` / `{}` (reviewer-applied) | change the `effect_by` empty-map default from `{}` to `null` in the `commands[]` jq program of `loomwright/scripts/build-capabilities.sh` |

## Subtask Structure

| # | Title | Acceptance Criteria Subset | Est. Files (modify/create) | Skills | Status |
|---|-------|---------------------------|---------------------------|--------|--------|
| 1 | Declare command detail in every command's frontmatter (+ setup router condense, token budgets) | AC1, AC2, AC9 (budget part) | 24 modify, 0 create | `skills/quality-checklist/SKILL.md` | LAUNCHABLE |
| 2 | Validate + publish command detail in build-capabilities.sh; tests, contract doc, regenerated capabilities.json, fragment | AC3, AC4, AC5, AC6, AC7, AC8, AC9 | 5 modify, 1 create | `skills/unit-testing/SKILL.md`, `skills/quality-checklist/SKILL.md` | BLOCKED (by #1) |

**Subtask 1 notes (worker checklist):**
- For each command, read the doc AND every path named by a `<!-- split:begin <path> -->` marker in it, resolved relative to `loomwright/commands/` (the `docs/command-parts/<stem>/` parts of setup/dreaming/agent-help, and `automate.md`'s `../skills/automate-loop/command-lanes.md`) and record `effect`/`needs`/`exclusive`/`subcommands`/`flags`/`effect_by` per AC1. `exclusive: true` only where the flow acquires the run lock (`grep -rlE 'run-lock\.sh"? +acquire'` finds `commands/supervisor.md` plus the `automate-loop` / `autonomous-loop` skills — so supervisor, automate, autonomous). `outward` = reaches outside the machine (push, PR, issue/comment, webhook, `bd sync`, remote write); `local-write` = writes files in the checkout or user scope only; `read` = writes nothing. Every declared flag/subcommand must appear as a whole token in the doc body or a split part (AC3 d) — self-check with `grep -wF`.
- Frontmatter form, one key per line, flow style on ONE line: `needs: [gh, git, jq]`, `flags: [--limit, --resume]`, `effect_by: {--sweep: local-write}`. Keep `description:` first and byte-identical.
- `setup.md`: condense in place until `wc -c < loomwright/commands/setup.md` is `< 20480` with its frontmatter added (AC2). Do not edit `loomwright/docs/command-parts/`.
- Budgets: after the edits run `bash scripts/check-token-budget.sh`; for each command over budget, set `measured` to the live weight and `budget` to measured + ~10% in `prompt-token-budgets.json` with a one-line `note`, and update its mirror row.
- The pre-change generator ignores the new keys, so `build-capabilities.sh --check` stays green after this subtask.

**Subtask 2 notes (worker checklist):**
- Implement AC3 inside the existing `# commands[]` block of `build-capabilities.sh`, reusing `frontmatter()`/`fmval()`; the split-part body = router body after frontmatter + each `<!-- split:begin <path> -->` path resolved relative to `$ROOT/commands/`. Flag mention = the flag bounded by characters outside `[A-Za-z0-9-]`; subcommand mention = whole word. Header comment documents the keys and rules (without quoting the exact error strings the Pin mutations rows delete).
- Publish per AC4; do NOT add `host_limit`, `host_limits`, `reports`, `actions`, `signals` or any PINS_JQ.
- Tests per AC5; extend `fixture_copy` to copy `docs/command-parts`. Fixture fix per AC6 (`printf -- '---\ndescription: c\neffect: read\nneeds: []\nexclusive: false\nsubcommands: []\nflags: []\n---\nbody\n'`).
- Regenerate: `bash loomwright/scripts/build-capabilities.sh`, commit `loomwright/capabilities.json`.
- Docs per AC7/AC8; fragment per AC9 (format: `changelog.d/README.md`).

## Subtask Contracts

```yaml
# Subtask 1
provides:
  # symbol names are the literal key prefixes `<key>: ` / `<key>: [` — 0 hits in each file at base
  - {kind: "symbol", path: "loomwright/commands/automate.md", name: "effect: "}
  - {kind: "symbol", path: "loomwright/commands/setup.md", name: "subcommands: ["}
  - {kind: "symbol", path: "loomwright/commands/supervisor.md", name: "exclusive: "}
  - {kind: "symbol", path: "loomwright/commands/janitor.md", name: "flags: ["}
  - {kind: "symbol", path: "loomwright/commands/agent-help.md", name: "needs: ["}
  - {kind: "file", path: "loomwright/docs/prompt-token-budgets.json"}
requires: []
lanes:
  - "loomwright/commands/*.md"
  - "loomwright/docs/prompt-token-budgets.json"
  - "loomwright/docs/ARCHITECTURE_CONTRACTS.md"
external_requires: []

# Subtask 2
provides:
  - {kind: "symbol", path: "loomwright/scripts/build-capabilities.sh", name: "effect_by"}
  - {kind: "symbol", path: "loomwright/capabilities.json", name: "effect_by"}
  - {kind: "symbol", path: "loomwright/docs/CAPABILITIES_CONTRACT.md", name: "effect_by"}
  - {kind: "symbol", path: "loomwright/scripts/test-build-capabilities.sh", name: "effect_by"}
  - {kind: "symbol", path: "scripts/test-bump-version.sh", name: "exclusive: false"}
  - {kind: "file", path: "changelog.d/capabilities-command-detail.md"}
requires:
  - {from: "1", kind: "symbol", path: "loomwright/commands/automate.md", name: "effect: "}
  - {from: "1", kind: "symbol", path: "loomwright/commands/setup.md", name: "subcommands: ["}
  - {from: "1", kind: "symbol", path: "loomwright/commands/supervisor.md", name: "exclusive: "}
lanes:
  - "loomwright/scripts/build-capabilities.sh"
  - "loomwright/scripts/test-build-capabilities.sh"
  - "loomwright/capabilities.json"
  - "loomwright/docs/CAPABILITIES_CONTRACT.md"
  - "scripts/test-bump-version.sh"
  - "changelog.d/capabilities-command-detail.md"
external_requires: []
```

## Context Pack

### Pack 1
- check: bash scripts/check-token-budget.sh && bash loomwright/scripts/test-command-parts.sh
- loomwright/commands/setup.md:1-30 — frontmatter + usage block; the router is 20447 B against the 20480 limit
- loomwright/docs/prompt-token-budgets.json:58-82 — `.commands` budgets (janitor at 1470 / measured 1456)
- loomwright/docs/ARCHITECTURE_CONTRACTS.md:755-785 — §"Prompt Token Budgets" commands mirror table
- loomwright/scripts/test-command-parts.sh:1-50 — check F (router size) and the split-marker conventions

### Pack 2
- check: bash loomwright/scripts/test-build-capabilities.sh && bash loomwright/scripts/build-capabilities.sh --check
- loomwright/scripts/build-capabilities.sh:206-223 — `frontmatter()` / `fmval()` / `sorted_glob()` helpers to reuse
- loomwright/scripts/build-capabilities.sh:380-387 — the current `commands[]` block to extend
- loomwright/scripts/build-capabilities.sh:581-593 — final `jq -n -S` assembly
- loomwright/scripts/test-build-capabilities.sh:55-61 — `fixture_copy` (must also copy `docs/command-parts`)
- loomwright/scripts/test-build-capabilities.sh:85-99 — `(S)` schema predicate to extend
- loomwright/scripts/test-command-parts.sh:70 — `SPLIT=` pinned-commit precedent for the pre-change generator proof
- scripts/test-bump-version.sh:327-346 — `make_caps_fixture` command fixture line
- loomwright/docs/CAPABILITIES_CONTRACT.md:58-60 — `### commands[]` section
- loomwright/docs/CAPABILITIES_CONTRACT.md:109-115 — compatibility policy

## Parallelism Analysis

### Dependency Graph
```
Subtask 2 ──→ Subtask 1
```

### File Overlap Matrix

| Group A | Group B | Overlapping Files | Serialize? |
|---------|---------|-------------------|------------|
| Subtask 1 | Subtask 2 | none | YES (requires: the fail-closed generator refuses any command doc without the keys) |

### Batch Plan
- **Batch 1:** Subtask 1
- **Batch 2:** Subtask 2 (after Subtask 1)
- **Recommended workers:** 1
- **Estimated batches:** 2

## Skill References

| Subtask | Skills |
|---------|--------|
| 1 | `skills/quality-checklist/SKILL.md` |
| 2 | `skills/unit-testing/SKILL.md`, `skills/quality-checklist/SKILL.md` |

## Risk Assessment

| Risk | Impact | Mitigation |
|------|--------|------------|
| Feasibility (Phase 2.5): ~29 files, > 12 ⇒ context-bound | MEDIUM | Two sequential subtasks with disjoint lanes; the per-doc frontmatter edit is mechanical. |
| Feasibility (Phase 2.5): `setup.md` router is 33 bytes under the never-retired 20480 limit | HIGH | Condense setup.md prose in place (AC2); never raise the limit, never move text outside `loomwright/commands/` (outside Touches), never shorten `${CLAUDE_PLUGIN_ROOT}/` paths or the `description:`. |
| Token budgets: frontmatter grows every command; `janitor` has ~9 proxy tokens of headroom | MEDIUM | Re-baseline only over-budget commands to measured + ~10% with the mirror row in the same change (house rule on restated lists). |
| Effect/needs/exclusive values are a hand reading and can be wrong while passing every check | MEDIUM | Documented honest limit (AC7); worker reads each doc + parts; closed PR #1079's values are a cross-check, not the answer. |
| Scope creep from the closed PR (host_limit, PINS_JQ, registry) | MEDIUM | Explicit non-goal in `## Task`; reviewer checks no `host_limit`/`reports`/`actions`/`signals` key appears. |
| Pre-change-generator proof needs the base commit, absent in a depth-1 CI clone | LOW | One `note:` line and skip only that half (test-command-parts.sh `SPLIT=` precedent); the refusal half always runs. |
| YAML flow-map keys starting with `--` (e.g. `{--sweep: local-write}`) in frontmatter could upset the plugin loader | LOW | Closed PR #1079 shipped the same form on every command; keep plain scalars, no quotes needed. |
| Weak mention check for short subcommand words (e.g. `add`, `list`) | LOW | Whole-word match is form-only; stated in the honest limit (AC7). |

## Configuration
- **Workers:** 1
- **Mode:** sequential
- **Estimated batches:** 2
- **Base Branch:** main
- **Split reason:** context-bound

## Handoff
```
/supervisor job: .supervisor/jobs/pending/2026-12-09-command-detail-in-commands.md
```

---

## Outcome
- **Status:** completed
- **PR:** https://github.com/vikashruhilgit/loomwright/pull/1129
- **Reconciled:** lifecycle move completed by reconcile-jobs.sh, not by the completion tail
- **Evidence:** automate engine supplied merge evidence for .supervisor/requirements/2026-12-03-190509-command-detail-in-commands.md (https://github.com/vikashruhilgit/loomwright/pull/1129) — the engine verified the PR merged against the forge; this reconciler stayed offline
- **Caveat:** fields the completion tail would have recorded (files changed, heal decision and iterations, red-team advisory) are NOT recoverable after the fact and are deliberately omitted rather than invented.
