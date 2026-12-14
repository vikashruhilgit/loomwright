# Supervisor Job: Register setup-status as a cockpit report, with its base-branch signal

## Environment
- **Project:** ~/studio-work/loomwright-lanes/automate-2026-12-09-005520/L13 (lane checkout `L13`)
- **CLAUDE.md:** ✓ Found (fresh)
- **Git:** clean (0 files), branch: main (at origin/main)
- **GitHub CLI:** ✓ Authenticated
- **Blockers:** 0 | **Warnings:** 0
- **Source requirement:** .supervisor/requirements/2026-12-03-190511-setup-status-report-and-base-branch-signal.md
- **Base commit:** 9ddbcc2900a405d22216cf20e0a30d2d64e7acf8

## Feasibility

| # | Check | Verdict | Detail |
|---|-------|---------|--------|
| 1 | Tech Stack Compatibility | GO | JSON source + the existing bash 3.2 / jq generator and tests; no new code path in the generator. One fix in a test: `test-cockpit-reports.sh`'s pointer resolver (see row 5) |
| 2 | Dependency Availability | GO | Both dependencies are on main: `loomwright/scripts/setup-status.sh` (setup-status story) and the hardened cockpit registry (PR #1181, merged as `5e5dd583`) |
| 3 | Architecture Fit | CAUTION | The requirement names `loomwright/docs/host-surfaces.json` and `loomwright/docs/host-surfaces-samples`. Neither exists: the registry story shipped as `loomwright/docs/cockpit.json` (published into `capabilities.json` `reports[]` / `signals[]`), with the owner's recorded mapping (LP-NO-GO override, 2026-12-13, brief `.supervisor/jobs/done/2026-12-13-cockpit-host-rules-hardening.md` §"Requirement → cockpit mapping"): no second registry, no renamed fields, committed samples and `background` replaced by `test-cockpit-reports.sh`'s live run. This brief applies that same mapping. The real files sit outside the requirement's Touches (see `## Scope widening`) |
| 4 | Scope vs Supervisor Capability | GO | one worker: 4 modify + 1 create |
| 5 | Hard Blockers | CAUTION | RFC 6901 cannot select a `modules[]` row by key, so the signal addresses the row by index (`/modules/9/state`) and a test pins that index to `base-branch` (the requirement's own Assumption allows this). No registry pointer has held an array index before, and `test-cockpit-reports.sh` resolves pointers with `getpath($p | ltrimstr("/") | split("/") | …)`, string segments only: verified at base, `jq … getpath` on `/modules/0/state` errors `Cannot index array with string "0"`. The contract already calls `field` an RFC 6901 pointer, which indexes arrays, so the resolver is fixed to follow RFC 6901 (AC 1a) |

**Overall Verdict:** CAUTION

### CAUTION Findings (carried to Risk Assessment)
- Registry and sample paths in the requirement do not exist; the plan re-targets onto `docs/cockpit.json` per the owner's 2026-12-13 mapping — Impact: MEDIUM, Mitigation: requirement → registry mapping table below; scope widening recorded for the coordinator.
- `test-cockpit-reports.sh` cannot resolve an array-index pointer today — Impact: MEDIUM, Mitigation: AC 1a fixes the resolver to RFC 6901; scope widening recorded.

## Task
**Goal:** Add a `setup-status` report (`scripts/setup-status.sh --json`) and a `setup-base-branch` signal (fires when the base-branch row's `state` is not `"done"`, resolves to `/setup base-branch`) to `loomwright/docs/cockpit.json`, regenerate `capabilities.json`, pin both in `test-build-capabilities.sh`, and replace the contract's "No `setup` section yet" deferral.

**Problem Statement:**
A host app (Loomwright Studio) needs to show setup gaps in its action area and offer the right `/setup` step, without hard-coding module names.
Currently, `setup-status.sh --json` exists but is not in the cockpit registry, so a host cannot discover or run it from `capabilities.json`. `CAPABILITIES_CONTRACT.md` still says Loomwright has no machine-readable setup status, which is now false.
Success looks like `capabilities.json` publishing a `setup-status` report and a `setup-base-branch` signal that pass every existing registry rule, a test that catches a wrong field path or type for that signal, and the deferral sentence gone.

### Requirement → registry mapping (follows the owner's 2026-12-13 mapping for item 190510)

| Requirement line | What exists on main | Disposition here |
|---|---|---|
| `loomwright/docs/host-surfaces.json` (Touches) | `loomwright/docs/cockpit.json` is the one registry source | Entries go in `docs/cockpit.json` |
| Report names script, `--json`, its emitter | `script`, `args` | `script: "scripts/setup-status.sh"` is the emitter; `args: ["--json"]` |
| Declared `schema_version` | `schema_version`, checked against the live output by `test-cockpit-reports.sh` | `schema_version: 1` (the script's own header: `{schema_version: 1, generated_at: …`) |
| Measured runtime | optional `typical_seconds` | `typical_seconds: 2` (measured 1.75 / 1.81 / 2.10 s on this machine, offline default) |
| `background` | no such key; the generator refuses unknown keys (`unknown key`) | Not added, per the owner's mapping (live-run mechanism replaces it, no new fields). A host decides background from `typical_seconds` |
| Validates against a committed scrubbed sample (`host-surfaces-samples`) | `check.format` / `check.fields`, run live by `test-cockpit-reports.sh` in a scratch checkout under host mode | `check.fields` declared; no sample directory is created, per the owner's mapping |
| Signal on the base-branch row's `state` (string), `!= "done"` | `field` (RFC 6901 pointer), `op: ne`, `value` | `field: "/modules/9/state"`, `op: "ne"`, `value: "done"`; index 9 pinned to `base-branch` by a test |
| Resolves to `/setup` with the `base-branch` subcommand | `resolve: {command, args}`; the generator checks dashed args against `flags` only | `resolve: {command: "setup", args: ["base-branch"]}`; a test checks `base-branch` is in the generated `setup` `subcommands` |
| Every further setup-status signal passes every registry rule | the generator's signal arms (`signal resolves to an exclusive command`, `… a manual_only or never_from_host action`, …) | Mutants retargeting the new signal prove it is held to them |
| Contract deferral sentence removed | `CAPABILITIES_CONTRACT.md` §"Cockpit", bullet `**No \`setup\` section yet.**` | Bullet replaced |

## Acceptance Criteria
- [ ] **AC 1a — RFC 6901 pointer resolution in the report test.** Given `loomwright/scripts/test-cockpit-reports.sh`, when it resolves a `check.fields` pointer (leg F) or a signal `field` (leg S), then both legs use ONE jq definition (defined once, e.g. a shell variable holding `def ptr_get($p): …;`, used by both `jq` calls) that follows RFC 6901: split on `/`, unescape `~1` then `~0`, and step into an array with a segment matching `^(0|[1-9][0-9]*)$` as a number and into an object with the segment as a key; a step that does not apply (a string segment on an array, an index past the end, a scalar) yields `null`, never a jq error. A new leg (e.g. `(J)`) runs the definition on a literal document such as `{"a":[{"b":1}],"0":{"x":2},"c/d":3}` and passes only when `/a/0/b` is `1`, `/0/x` is `2` (a numeric segment on an object is a key), `/c~1d` is `3`, `/a/x` and `/a/5/b` are `null`; the header comment's `(F)` / `(S)` lines state that array indices resolve.
- [ ] **AC 1 — report entry.** Given `loomwright/docs/cockpit.json`, when read, then `reports[]` ends with an entry `{name: "setup-status", script: "scripts/setup-status.sh", args: ["--json"], schema_version: 1, host_mode_safe: true, scope: "checkout", typical_seconds: 2, check: {format: "json", fields: {"/generated_at": "string", "/network": "boolean", "/modules": "array", "/modules/9/module": "string", "/modules/9/state": "string"}}}`, appended AFTER `machine-health` (existing mutants address `.reports[0]` / `.reports[1]`, so no existing index moves), and `bash loomwright/scripts/test-cockpit-reports.sh` runs it in its scratch checkout and passes (exit 0, one JSON object, `schema_version` 1, every `check.fields` type, no file of the checkout changed).
- [ ] **AC 2 — signal entry.** Given `docs/cockpit.json`, when read, then `signals[]` ends with `{id: "setup-base-branch", report: "setup-status", field: "/modules/9/state", op: "ne", value: "done", severity: "attention", resolve: {command: "setup", args: ["base-branch"]}, explain: "<one line: the base branch is not set up or could not be resolved; /setup base-branch shows it and sets it>"}`, appended after `backlog-follow-up` (existing mutants address `.signals[0]`). `test-cockpit-reports.sh`'s (S) leg passes for it (the field resolves to a string; `ne` accepts it).
- [ ] **AC 3 — published.** Given `bash loomwright/scripts/build-capabilities.sh`, when run, then `loomwright/capabilities.json` publishes both entries (the report without `check`), and `bash loomwright/scripts/build-capabilities.sh --check` exits 0.
- [ ] **AC 4 — row and subcommand pins.** Given `loomwright/scripts/test-build-capabilities.sh` pool group `ck-c`, when it runs, then a helper (one function, e.g. `ss_signal_pin <cockpit-json>`) reads the `setup-base-branch` signal from the given cockpit file, takes the index `N` from its `/modules/<N>/state` field, runs `bash "$HERE/setup-status.sh" --json --root <a scratch git checkout under $tmp>` (offline default, stdin closed), and passes only when `.modules[N].module == "base-branch"` and `.modules[N].state` is a string; and a second check passes only when every non-dashed `resolve.args` token of that signal is in the `setup` command's `subcommands` read from the committed contract (`$COMMITTED`, i.e. `loomwright/capabilities.json`, which `build-capabilities.sh --check` keeps current; `$tmp/a.json` is written only in group `main` and is absent under `--group 4`). Both checks pass on the real `docs/cockpit.json`.
- [ ] **AC 5 — wrong path / type mutants.** Given the same group, when it runs, then: (a) the helper from AC 4, run on a copy of `docs/cockpit.json` whose signal field is `/modules/8/state`, FAILS (the label says the row is `statusline`, not `base-branch`), and the test records that as an `ok`; (b) `ck_mutant` with the signal's `field` set to `modules[9].state` is refused with `field is not a JSON pointer`; (c) `ck_mutant` with `op: "gt"` (value stays `"done"`) is refused with `value must be a number for gt`; (d) `ck_mutant` with `resolve.args: ["--base-branch"]` is refused with `is not a declared flag of setup`. Each mutant addresses the signal by id (`(.signals[] | select(.id == "setup-base-branch"))`), never by a hard-coded index.
- [ ] **AC 6 — further signals keep every registry rule.** Given the same group, when it runs, then `ck_mutant` retargets the `setup-base-branch` signal to `{command: "automate"}` → refused with `signal resolves to an exclusive command`, and to `{action: "janitor-act"}` → refused with `signal resolves to a manual_only or never_from_host action`; and a mutant adding a second signal on the `setup-status` report with a duplicate id is refused with `duplicate`. The fixture is restored after (`(CK) the fixture is restored after the ck-c mutants` still passes).
- [ ] **AC 7 — contract.** Given `loomwright/docs/CAPABILITIES_CONTRACT.md` §"Cockpit", when read, then the bullet starting `**No \`setup\` section yet.**` is gone, and in its place one bullet names the `setup-status` report and the `setup-base-branch` signal, and states that a `field` / `check.fields` pointer is RFC 6901, so a numeric segment indexes an array and a host must resolve it that way; and states the honest limit: RFC 6901 addresses `modules[]` by position, so the signal reads row 9; the row order is `skills/setup/SKILL.md`'s module registry table, and `test-build-capabilities.sh` pins that row to `base-branch`, so a reorder fails CI instead of pointing the signal at another module. It restates no count of reports or signals. The sentence naming which reports Studio's tabs read is unchanged (Studio does not read `setup-status` yet).
- [ ] **AC 8 — fragment.** Given `changelog.d/capabilities-setup-status-report.md`, when read, then it has the `<!-- bump: minor -->` directive, a headline and one prose body naming the report, the signal and the index pin, with no count; `bash scripts/check-version-bump.sh` passes (no hand bump).
- [ ] **AC 9 — gates.** `bash loomwright/scripts/build-capabilities.sh --check` clean; `bash loomwright/scripts/test-build-capabilities.sh --all` and `bash loomwright/scripts/test-cockpit-reports.sh` pass; `bash scripts/ci-local.sh --affected` green.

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

## Scope widening
Paths this plan needs outside the source requirement's `## Touches` (the requirement named a registry file and a samples directory that do not exist on main; see the mapping table in `## Task`):
- `loomwright/docs/cockpit.json` — the registry source the requirement calls `host-surfaces.json`
- `loomwright/scripts/test-cockpit-reports.sh` — its pointer resolver cannot index an array, which the requirement's row-of-`modules[]` signal needs (AC 1a)
- accepted: LP-SCOPE 2026-12-13

## File Impact Map

| Group | Files to Modify (lines at base) | Files to Create | Confidence |
|-------|----------------|-----------------|------------|
| registry | `loomwright/docs/cockpit.json` (1031) — append one report and one signal; the one source, by contract | — | HIGH |
| generated | `loomwright/capabilities.json` (2451) — regenerated by `build-capabilities.sh`, never hand-edited | — | HIGH |
| contract | `loomwright/docs/CAPABILITIES_CONTRACT.md` (194) — replace one bullet | — | HIGH |
| test | `loomwright/scripts/test-build-capabilities.sh` (1143) — append to group `ck-c` (reason: the `ck_mutant` helper, the `$tmp/ck` fixture and the restore check live in this file, and the pool split already caps its runtime; a new file would copy the fixture setup) | — | HIGH |
| release | — | `changelog.d/capabilities-setup-status-report.md` | HIGH |

> **Validator-owned surfaces:** `build-capabilities.sh --check` scans the generated `capabilities.json` (in the map); `check-doc-currency.sh` scans `CAPABILITIES_CONTRACT.md`, which gains no count or version claim. `test-cockpit-reports.sh` runs every declared report and picks up the new report and signal by iteration; it is modified only for AC 1a.

| report test | `loomwright/scripts/test-cockpit-reports.sh` (169) — one shared pointer definition for legs F and S plus a `(J)` leg (the file is small and owns both resolver uses) | — | HIGH |

No `docs/evidence/` file: every criterion's evidence is in the diff or a test run.

## Touched-file invariants

> Grounded at base `9ddbcc2900a405d22216cf20e0a30d2d64e7acf8`. Every worker re-checks the entries for the files in its lanes before hand-back.

- **`loomwright/scripts/test-build-capabilities.sh`** — keep: the pool-group bookkeeping, so the new legs go inside the existing `if pg_want ck-c; then BC_DONE="$BC_DONE ck-c"; pg_tick ck-c` block, before `fi  # ck-c`, and the end check `[ "$BC_DONE " = "$PG_SEL" ]` still holds; keep the fixture restore leg `(CK) the fixture is restored after the ck-c mutants` last in the group; keep the existing index-addressed mutants valid (`.reports[0]`, `.reports[1]`, `.signals[0]`), which is why the new entries are appended. reuse: `ck_mutant <label> <reason needle> <jq expr>` (its one-line `^build-capabilities: docs/cockpit\.json: ` check and its `cp "$tmp/ck-src.json" "$CKSRC"` restore) for every generator mutant, and `ok` / `no` for the pins; the scratch dir is `$tmp` (`trap 'rm -rf "$tmp"' EXIT`). mirror: the generator's reason strings, read verbatim from `build-capabilities.sh`: `field is not a JSON pointer`, `value must be a number for`, `is not a declared flag of`, `signal resolves to an exclusive command`, `signal resolves to a manual_only or never_from_host action`. pinned by: `loomwright/scripts/test-build-capabilities.4.sh` (`--group 4`) runs this group; the header comment's `(CK)` paragraph (`ck-c: the`) describes it and gains the setup-status pins.
- **`loomwright/docs/cockpit.json`** (data, read by the generator and by `test-cockpit-reports.sh`) — keep: the generator's report key set `["name", "script", "args", "schema_version", "host_mode_safe", "scope", "check"]` plus optional `["typical_seconds"]`, and the signal key set `["id", "report", "field", "op", "value", "severity", "resolve", "explain"]`; no other key (`unknown key`). Keep `"_about"` unchanged. mirror: `scripts/setup-status.sh`'s output (`modules: [{module, state, detail, fix, fix_kind, inputs}]`) and `skills/setup/SKILL.md`'s registry table order, which fixes the row index.
- **`loomwright/scripts/test-cockpit-reports.sh`** — keep: the hermetic preamble `. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/hermetic-test-env.sh"` and `set -uo pipefail`; the scratch checkout and `LOOMWRIGHT_HOST_MODE=1` run; legs P/R/V/H/A unchanged; the S leg's op → type table (`gt|gte|lt|lte) want_t="number"`). reuse: `jtype`, `ok` / `no`. replace: both copies of `getpath($p | ltrimstr("/") | split("/") | map(gsub("~1"; "/") | gsub("~0"; "~")))` with the one RFC 6901 definition (no third copy). pinned by: `loomwright/scripts/fixtures/self-test-weights.tsv` (`loomwright/scripts/test-cockpit-reports.sh` weight row; runtime grows by one ~2 s report, no weight change needed unless the weights gate says so).
- **`loomwright/capabilities.json`** — keep: generated only (`Generated by \`loomwright/scripts/build-capabilities.sh\` … — **never hand-edited**`).

## Closed enumerations touched

> Sibling grep at base `9ddbcc29`: `git grep -nF 'machine-health' -- ':!CHANGELOG.md'` and `git grep -nF 'backlog-follow-up' -- ':!CHANGELOG.md'` → report and signal names appear as registry entries only in `loomwright/docs/cockpit.json` and `loomwright/capabilities.json`; the other `machine-health` hits are the script's own callers and docs.

- **`setup-status`** (report name; sibling: `machine-health`) — must be named in:
  - `loomwright/docs/cockpit.json` — `"reports": [` — extend.
  - `loomwright/capabilities.json` — generated `reports[]` — extend (by regeneration).
  - `loomwright/docs/CAPABILITIES_CONTRACT.md` — `Insights (\`feature-scorecard\`, \`curation-status\`, \`loop-evidence\`, \`machine-load\`) tabs read these sections` — no change: it lists what Studio's tabs read today, and no Studio tab reads `setup-status` yet.
  - `loomwright/docs/result-schemas/automate-hold-json.md`, `janitor-report.sh`, `proc-registry.sh`, `automate-hold.sh` — call `machine-health.sh` directly — no change: not a list of reports.
- **`setup-base-branch`** (signal id; sibling: `backlog-follow-up`) — must be named in:
  - `loomwright/docs/cockpit.json` — `"signals": [` — extend.
  - `loomwright/capabilities.json` — generated `signals[]` — extend (by regeneration).

## Pin mutations

| Pin | Mutation (one line, applied to the code the pin protects) |
|-----|-------------------------------------------------------------|
| `loomwright/scripts/test-cockpit-reports.sh` — `(J)` array-index leg (AC 1a) | in `loomwright/scripts/test-cockpit-reports.sh`, replace the RFC 6901 definition's array branch with a plain `.[$k]` string lookup (the base behaviour); `/a/0/b` then errors or reads `null` and the leg goes red, and the F/S legs for `/modules/9/*` go red with it |
| `loomwright/scripts/test-build-capabilities.sh` — setup-base-branch row pin (AC 4) | flip `"/modules/9/state"` → `"/modules/8/state"` in `loomwright/docs/cockpit.json` |
| `loomwright/scripts/test-build-capabilities.sh` — setup-base-branch subcommand pin (AC 4) | in `loomwright/docs/cockpit.json`, change the `setup-base-branch` signal's `resolve.args` to `["base-brnch"]` (not unique as a literal, so applied by hand) |
| `loomwright/scripts/test-build-capabilities.sh` — `(CK)` field-not-a-pointer mutant (AC 5b) | delete `+ (if $s.field | ptr then [] else ["\($w): field is not a JSON pointer: \($s.field)"] end)` in `loomwright/scripts/build-capabilities.sh` |
| `loomwright/scripts/test-build-capabilities.sh` — `(CK)` undeclared-flag mutant (AC 5d) | flip `select(isin($cmds[$s.resolve.command].flags) | not)` → `select(false)` in `loomwright/scripts/build-capabilities.sh` |

## Subtask Structure

| # | Title | Acceptance Criteria Subset | Est. Files (modify/create) | Skills | Status |
|---|-------|---------------------------|---------------------------|--------|--------|
| 1 | setup-status cockpit report + base-branch signal, RFC 6901 report-test resolver, pins, contract, fragment | all | 5 modify, 1 create | `skills/unit-testing/SKILL.md`, `skills/ci-cd/SKILL.md` | LAUNCHABLE |

### Subtask Contracts

```yaml
# Subtask 1
provides:
  - {kind: "symbol", path: "loomwright/docs/cockpit.json", name: '"name": "setup-status"'}
  - {kind: "symbol", path: "loomwright/docs/cockpit.json", name: "/modules/9/state"}
  - {kind: "symbol", path: "loomwright/capabilities.json", name: "/modules/9/state"}
  - {kind: "symbol", path: "loomwright/scripts/test-build-capabilities.sh", name: "setup-base-branch"}
  - {kind: "symbol", path: "loomwright/scripts/test-cockpit-reports.sh", name: "ptr_get"}
  - {kind: "file", path: "changelog.d/capabilities-setup-status-report.md"}
requires: []
lanes:
  - "loomwright/docs/cockpit.json"
  - "loomwright/capabilities.json"
  - "loomwright/docs/CAPABILITIES_CONTRACT.md"
  - "loomwright/scripts/test-build-capabilities.sh"
  - "loomwright/scripts/test-cockpit-reports.sh"
  - "changelog.d/capabilities-setup-status-report.md"
external_requires: []
```

## Context Pack

### Pack 1
- check: bash loomwright/scripts/test-build-capabilities.sh --group 4 && bash loomwright/scripts/test-cockpit-reports.sh
- loomwright/docs/cockpit.json:115-138 — the last report (`machine-health`); the new report is appended after it
- loomwright/docs/cockpit.json:202-247 — `signals[]`; the new signal is appended after `backlog-follow-up`
- loomwright/docs/CAPABILITIES_CONTRACT.md:44-68 — §"Cockpit"; line 60 is the deferral bullet to replace
- loomwright/scripts/build-capabilities.sh:1002-1031 — the signal checks and their reason strings
- loomwright/scripts/test-build-capabilities.sh:897-910 — `ck_mutant`
- loomwright/scripts/test-build-capabilities.sh:1034-1131 — group `ck-c`, where the new legs go
- loomwright/scripts/test-cockpit-reports.sh:103-124 — legs F and S, each with its own `getpath` copy to replace
- loomwright/scripts/setup-status.sh:35-50 — the output shape (`modules: [{module, state, …}]`)
- loomwright/skills/setup/SKILL.md:55 — the `base-branch` row of the module registry table that fixes the row order

## Parallelism Analysis

single-agent (no fan-out)

### Batch Plan
- **Recommended workers:** 1

## Skill References

| Subtask | Skills |
|---------|--------|
| 1 | `skills/unit-testing/SKILL.md`, `skills/ci-cd/SKILL.md` |

## Risk Assessment

| Risk | Impact | Mitigation |
|------|--------|------------|
| Feasibility (Phase 2.5): the requirement's registry and sample paths do not exist; the plan follows the owner's 2026-12-13 mapping onto `docs/cockpit.json` (no `background` key, no committed sample) | MEDIUM | Mapping table in `## Task`; `## Scope widening` records `docs/cockpit.json` for the coordinator's re-gate |
| `test-cockpit-reports.sh`'s resolver errors on an array index (verified at base), so the new F/S checks would fail | MEDIUM | AC 1a: one RFC 6901 definition for both legs, its own `(J)` leg and a pin mutation; `test-cockpit-reports.sh` added to `## Scope widening` |
| A future module inserted above `base-branch` in `skills/setup/SKILL.md`'s registry table silently points the signal at another module | MEDIUM | AC 4 runs `setup-status.sh` and pins row N to `base-branch`, so a reorder fails CI; AC 7 states the limit in the contract |
| `setup-status.sh` probes the local docker daemon when the observability stack copy exists, which could slow `test-cockpit-reports.sh` or the pin | LOW | Each docker call is bounded (`LOOMWRIGHT_SETUP_STATUS_DOCKER_TIMEOUT`, default 5 s); the scratch checkout and hermetic env have no stack copy |
| The signal fires on `unknown` too (offline default: no config and no `origin/HEAD` gives `missing`/`unknown`) | LOW | Intended: `/setup base-branch` shows the status and sets it; the `explain` line says "not set up or could not be resolved" |
| `test-build-capabilities.sh` is already past the 500-line threshold | LOW | Appended to the existing `ck-c` group (one home with its helper and fixture); no new copy of the fixture setup |

## Configuration
- **Workers:** 1
- **Mode:** single-agent
- **Estimated batches:** 1
- **Base Branch:** main

## Handoff
```
/supervisor job: .supervisor/jobs/pending/2026-12-14-setup-status-report-and-base-branch-signal.md
```


## Outcome
- **Status:** completed
- **Completed:** 2026-12-13T22:45:00Z
- **PR:** https://github.com/vikashruhilgit/loomwright/pull/1187
- **Branch:** feature/setup-status-report-and-base-branch-signal
- **Files changed:** 6
- **Heal loop ran:** true
- **Heal decision:** PASS
- **Heal iterations:** 0
- **Red team advisory:** disabled
- **Until-mergeable dispatched:** false
- **Test guard:** armed
- **Summary:** Added the setup-status cockpit report and the setup-base-branch signal (/modules/9/state ne "done", resolving to /setup base-branch) to docs/cockpit.json and regenerated capabilities.json; test-cockpit-reports.sh resolves pointers with one RFC 6901 ptr_get plus a (J) leg; test-build-capabilities.sh ck-c pins row 9 to base-branch, pins the subcommand and adds six signal mutants; CAPABILITIES_CONTRACT.md replaces the "No setup section yet" bullet; minor changelog fragment. Phase 4.5 integrated review PASS on the first round (one LOW nit dismissed); ground truth 2/2; all 5 pin mutations held when applied by the reviewer (the pin-mutation script itself left them unverified). Drain suppressed by the /automate lane's auto_review toggle (it owns the drain).

## Not verified
- **Loomwright Studio host rendering of the setup-status report and setup-base-branch signal** — no Studio runtime here, and Studio does not read setup-status yet (subtask 1)
- **setup-status rows under --network or in a configured workspace** — pins and the report test run offline on an empty scratch checkout, so they prove shape and row order, not every state (subtask 1)
