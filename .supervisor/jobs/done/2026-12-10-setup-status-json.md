# Supervisor Job: One machine-readable /setup status (`setup-status.sh --json`)

## Environment
- **Project:** ~/studio-work/loomwright-lanes/automate-2026-12-09-005520/L5
- **CLAUDE.md:** ✓ Found (fresh)
- **Git:** clean (0 files), branch: main
- **GitHub CLI:** ✓ Authenticated
- **Blockers:** 0 | **Warnings:** 0
- **Source requirement:** .supervisor/requirements/2026-12-03-190508-one-machine-readable-setup-status.md
- **Base commit:** 48b5ab8e93de066a8e2e72d58d9ad57f9e1a4144

## Feasibility

| # | Check | Verdict | Detail |
|---|-------|---------|--------|
| 1 | Tech Stack Compatibility | GO | bash 3.2 + jq script with a co-located `test-*.sh`, the repo's standard shape (e.g. `setup-statusline.sh` / `test-setup-statusline.sh`) |
| 2 | Dependency Availability | GO | Every per-module status path exists: `resolve-routing.sh seat`, `resolve-base-branch.sh --explain` / `setup-base-branch.sh status`, `resolve-egress-config.sh`, `setup-memory.sh check`, `seed-rules.sh check`, `setup-statusline.sh check`; no new dependency |
| 3 | Architecture Fit | GO | Read-only aggregator over existing resolvers; the registry stays the one module list (`loomwright/skills/setup/SKILL.md` §"Pattern 2 — Module registry") |
| 4 | Scope vs Supervisor Capability | CAUTION | Prior art (closed PR #1078, head b7079eb) added ~1,080 lines over the same 9 files, past the context-bound bound — split into 2 serial subtasks (`context-bound`) |
| 5 | Hard Blockers | CAUTION | Requirement `## Touches` names `loomwright/docs/schema-versioning.md`, which does not exist; the real file is `loomwright/docs/result-schemas/schema-versioning.md` (outside Touches, recorded in `## Scope widening`) |

**Overall Verdict:** CAUTION

## Task
**Goal:** Ship `loomwright/scripts/setup-status.sh --json`, one read-only command printing one JSON object with a row per `/setup` Pattern 2 registry module (state, short reason, fix, fix kind, input names), where no row ever says `done` unless the module's own authoritative resolver proves it.

**Problem Statement:**
A host app (Loomwright Studio) needs one status object for every optional Loomwright capability because today it would have to call each `setup-*.sh` and re-implement the dashboard prose itself.
Currently, the `/setup` no-arg dashboard (`loomwright/docs/command-parts/setup/dashboard.md`) is prose an LLM executes; there is no machine-readable form, and the prior attempt (PR #1078) escalated after three review rounds because its OTLP-endpoint host check was a character allowlist that let malformed and scheme-confused endpoints read `done — external endpoint`.
Success looks like a script that always exits 0 with strict-UTF-8 JSON, derives every row from the module's own read-only resolver, validates the OTLP endpoint with ONE anchored URL-shape check before the local/external split, and leaks no credential value — each acceptance criterion pinned by a test case that fails on a mutant.

Prior art (evidence, not spec): branch `claude/setup-status-json-031d43` at `b7079eb` (`git show b7079eb:loomwright/scripts/setup-status.sh`). Its escalation comment on PR #1078 lists what held (providers via resolved seats, `--root` inside `.git`, unusable endpoints, exit-0 JSON under bash 3.2, offline read-only, no credential in details) and what did not (the HIGH endpoint finding, plus deferred LOWs: `http://0`, `http://2130706433`, `[::ffff:127.0.0.1]` not local; `ss_err` passing bytes ≥0x80 raw; `dashboard.md` spelling the stack-missing cell two ways; schema doc listing provider checks in a different order than the code). All of those are in scope here via the acceptance criteria below.

## Design decisions
- decision: where the one machine-readable /setup status lives
  chosen: a new read-only aggregator `loomwright/scripts/setup-status.sh` that reads the module list from the Pattern 2 registry at run time and calls each module's existing read-only resolver/status path, porting only the prose-only checks (observability, telemetry, notifications, webhook, beads, mysql-mcp) from `dashboard.md`
  rejected: the host calls each `setup-*.sh` itself — the requirement's "I want" names exactly one command, and the host would re-implement the prose-only modules (blast radius: no)
  rejected: add `--json` to one existing setup script (e.g. `setup-routing.sh`) — no existing script owns all modules, so it would widen that script's single concern and its write surface (reversibility: no; blast radius: partial)
  evidence: `ls loomwright/scripts | grep setup` lists one helper per module (`setup-memory.sh`, `setup-routing.sh`, `setup-statusline.sh`, `setup-base-branch.sh`, …) and none for all; `dashboard.md` item 1–6 are prose-only checks; prior art b7079eb used the same aggregator shape and its structure held through review
  revisit when: the capability registry story lands and `capabilities.json` `reports[]` becomes the place host-facing reports are declared
  status: confirmed

## Acceptance Criteria

**Happy path**
- [ ] AC1 — Given any project, when `setup-status.sh --json` runs, then it prints ONE JSON object `{schema_version, generated_at, network, modules: [{module, state, detail, fix, fix_kind, inputs}]}` with one row per module of the `/setup` Pattern 2 registry, in registry order — the module list is read from the registry at run time, never restated.
- [ ] AC2 — Given a module, then `state` is one of `done | missing | partial | unknown`; `fix` and `fix_kind` are null exactly when `state` is `done`; `fix_kind` is otherwise one of the closed set `runnable | manual_input` (`manual_input` when the owner must supply something: a webhook URL, `DB_*` env, a branch name, a destination repo, a decision to replace), documented in the schema doc; `inputs` lists NAMES only, never values.
- [ ] AC3 — Given each module, then its row is derived from that module's own authoritative read-only resolver or status path (e.g. providers from `resolve-routing.sh`'s per-seat resolution in every case, base branch from the base-branch resolver), not from re-parsing its config.

**Never a guessed done**
- [ ] AC4 — Given providers, then `done` only when at least one seat resolves to a non-Claude provider (any source, including the `voter_provider` alias); seats that resolve to Claude with a reason (not granted, write not granted, CLI unavailable, unknown seat, refused config) ⇒ `partial` with that reason token; no seat routed and no reason ⇒ `missing`; resolver output unreadable ⇒ `unknown`.
- [ ] AC5 — Given observability with telemetry on and not console mode, when the OTLP endpoint is checked, then ONE anchored URL-shape validation runs first (string type, trimmed, optional scheme, optional userinfo, a bracketed IPv6 or DNS-label host, optional numeric port, optional path); any value it rejects — empty, whitespace, `http://`, `http:localhost:4318`, `https:/localhost:4318`, `http://%`, `http://:::`, `localhost:4318:9`, `http://.`, non-string — is `partial`, never `done`.
- [ ] AC6 — Given a well-formed endpoint, then a loopback/any-address host (`localhost` any case, `127.*`, `0`, a decimal IPv4 integer for 127.x, `[::1]`, `[::ffff:127.*]`, `0.0.0.0`, `[::]`) is LOCAL and goes to the local-stack check (stack copy `docker-compose.yml` + `.env` present, containers healthy); only a non-local host is `done — external endpoint`. Local-stack outcomes map to one state each, one test case each: stack copy present and every container `healthy` ⇒ `done` (detail keeps the collector liveness-only caveat); any container `starting` ⇒ `partial` (booting); stack copy missing, or any container down/unhealthy ⇒ `partial`; `docker` absent, erroring or past its bound ⇒ `unknown`.

**Robustness and secrecy**
- [ ] AC7 — Given any argument or environment, then the script exits 0 and prints valid JSON (strict UTF-8, control and high bytes mapped — the error object included), except `-h/--help`, which is documented as the one plain-text exit.
- [ ] AC8 — Given `HOME` unset or empty, then every row is `unknown` with `inputs: ["HOME"]`.
- [ ] AC9 — Given `--root` at a subdirectory or inside the repo's `.git`, then it resolves to the work tree's top level; a git dir no work tree owns is refused through the error object.
- [ ] AC10 — Given credentials in the environment or user-scope config (webhook URL, telemetry destination, `DB_PASS`, OTLP endpoint/headers), then no value appears in any field; a second scrub covers credentials only (not identifiers such as `DB_NAME`), runs before the 160-char `detail` cap, longest first.
- [ ] AC11 — Given offline mode (default), then nothing is written in the project or under the user's config dir; given `--network`, the only possible write is the base-branch resolver recording `refs/remotes/origin/HEAD`, and the script header, the schema doc and the changelog fragment say exactly that. **Offline mechanism (the resolver is called, never modified):** before calling any helper, offline mode puts a temp-dir `gh` stub that exits non-zero first on `PATH` and exports `GIT_ALLOW_PROTOCOL` set to a value naming no real transport, so `resolve-base-branch.sh`'s `step_origin_head` (`git remote set-head origin -a`) fails without writing and `step_gh` (`gh repo view`) finds nothing; the temp dir lives under `$TMPDIR` and is removed on exit. A base branch that only those steps could have resolved reads `unknown` with fix `setup-status.sh --json --network` or `/setup base-branch set <branch>`. A test case with an `origin` remote and no `origin/HEAD` asserts `refs/remotes/origin/HEAD` is still absent after an offline run. **Memory row offline (owner decision, Launch Pad Phase 6, 2026-12-10):** the same `gh` stub reaches `setup-memory.sh check`, whose allowlist request grants (`loomwright/scripts/setup-memory.d/allowlist.sh`, `meta_allowlist_grants`) cannot be checked without `gh`; when the helper reports that gh-dependent skip in offline mode, the memory row reads `unknown` with fix `setup-status.sh --json --network`, never `partial` or a gated verdict. A test case plants a request-file allowlist entry (`.agent/meta-allowlist.txt`) and asserts that row is `unknown` with the `--network` fix.

**Docs**
- [ ] AC12 — The output schema has its own result-schema doc (`loomwright/docs/result-schemas/setup-status-json.md`) and index entry (`## SETUP_STATUS_JSON` in `loomwright/docs/RESULT_SCHEMAS.md`, picked up by a regenerated `loomwright/capabilities.json`), and `loomwright/docs/command-parts/setup/dashboard.md` either matches the script's rules in the same change or points to the script as the source (house rule: a restated list is updated with its authority).

**Validation (from the requirement — must pass before merge)**
- [ ] AC13 — `bash loomwright/scripts/test-setup-status.sh` passes with at least one case per AC1–AC11, each case shown to fail on a mutant of the new script (the test carries the mutant runs itself, so the evidence is in the diff); `bash scripts/ci-local.sh --affected` is green, including the vendor-coupling, token-budget, doc-currency, test-hermetic and pipefail-grep gates and `build-capabilities.sh --check`.
- [ ] AC14 — The script runs under macOS `/bin/bash` 3.2 and Linux bash; an offline run leaves `git status --porcelain --ignored` unchanged (asserted by a test case).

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
| script | `loomwright/docs/vendor-coupling-manifest.json` (841 — the single authority for per-path allowances; two `allowances` rows + two `allowance_reasons` rows appended) | `loomwright/scripts/setup-status.sh`, `loomwright/scripts/test-setup-status.sh` | HIGH |
| docs | `loomwright/docs/RESULT_SCHEMAS.md` (134), `loomwright/docs/result-schemas/schema-versioning.md` (69), `loomwright/capabilities.json` (1668 — generated by `build-capabilities.sh`, never hand-edited), `loomwright/docs/command-parts/setup/dashboard.md` (85) | `loomwright/docs/result-schemas/setup-status-json.md`, `changelog.d/setup-status-json.md` | HIGH |

**Module layout (`skills/supervisor-readiness/SKILL.md` §"Module layout"):**
- New responsibility "aggregate per-module status into JSON" → CREATE `loomwright/scripts/setup-status.sh` (a separate concern; it calls the existing per-module helpers rather than copying their logic).
- New responsibility "one anchored OTLP endpoint URL-shape validation + loopback classification" → lives in `setup-status.sh` as one function (the only caller); `dashboard.md` points at the script for it instead of restating a second copy.
- New responsibility "the output contract" → CREATE `loomwright/docs/result-schemas/setup-status-json.md`.
- Large MODIFY paths: `vendor-coupling-manifest.json` (841) — appended, it is the single authority the gate reads; `capabilities.json` (1668) — regenerated, never hand-edited.
- No helper is copied by 2+ siblings: secret scrubbing and JSON building use `jq --arg` in this one script (prior art's shape).

> **Validator-owned surfaces:** `loomwright/capabilities.json` (`build-capabilities.sh --check` derives `result_schemas[]` from `RESULT_SCHEMAS.md` index headings + the linked file's highest `schema_version:`), `loomwright/docs/vendor-coupling-manifest.json` (`scripts/check-vendor-coupling.sh` counts literal vendor tokens in the new script, its test and any edited doc), and the doc-currency surface `scripts/check-doc-currency.sh` scans (files scanned by the validator may need updates).

**Total estimated files:** 5 modify + 4 create

## Scope widening
- `loomwright/docs/result-schemas/schema-versioning.md` — the requirement's `## Touches` names `loomwright/docs/schema-versioning.md`, which does not exist at base `48b5ab8e`; this is the real schema-versioning file every result schema's history entry goes into (prior art b7079eb edited the same file).
  - decision: pending-coordinator

## Touched-file invariants

> Grounded at base `48b5ab8e93de066a8e2e72d58d9ad57f9e1a4144`. Every worker re-checks the entries for the files in its lanes before hand-back.

- **`loomwright/docs/vendor-coupling-manifest.json`** — keep: the ratchet's raise rule — a new or raised allowance needs its own one-line entry in `allowance_reasons` (`"allowance_reasons": {`), and allowance values are measured with `bash scripts/check-vendor-coupling.sh --print-allowances`, never hand-typed (`committed as measured`); mirror: the `"allowances": {` map keys are repo-relative paths kept in the file's existing sorted position (e.g. beside `"loomwright/scripts/setup-statusline.sh": 2`); fired by: `scripts/check-vendor-coupling.sh` (its `raise_check` compares against the base manifest); pinned by: `scripts/test-check-vendor-coupling.sh`.
- **`loomwright/docs/RESULT_SCHEMAS.md`** — keep: each index section is a `## NAME` heading whose first non-blank body line is exactly `See [result-schemas/<file>.md](result-schemas/<file>.md).` (e.g. `See [result-schemas/status-line-json.md](result-schemas/status-line-json.md).`), and the index still ends with the ONE `## Cited sub-section anchors` block — a new section goes before it; mirror: `loomwright/scripts/build-capabilities.sh` parses those headings (`# result_schemas[] — the RESULT_SCHEMAS.md index headings whose first non-blank body line is`) and takes `schema_version` as the HIGHEST `schema_version: N` in the linked file; pinned by: `loomwright/scripts/test-result-schemas-split.sh` (`ANCHOR_H='## Cited sub-section anchors'`).
- **`loomwright/docs/result-schemas/schema-versioning.md`** — keep: new entries go at the TOP of `### Version History`, one bullet each, in the existing form (`- **\`status-line-json\` new output, \`status-line.sh --json\`**`); it is listed in `EXCLUDED_SCHEMA_HEADINGS="Schema Versioning|Validation Location"` so it never becomes a schema row.
- **`loomwright/capabilities.json`** — keep: generated output only; regenerate with `bash loomwright/scripts/build-capabilities.sh` and verify with `--check` (`regenerate to a temp file and compare byte-for-byte`); never hand-edit (the new `SETUP_STATUS_JSON` row lands in sorted position beside `"name": "STATUS_LINE_JSON",`).
- **`loomwright/docs/command-parts/setup/dashboard.md`** — keep: the top-level question keeps exactly four options (`check_dashboard_options` in `loomwright/scripts/test-setup-module-registry.sh`), the status table names every registry module (`names_all`), and no literal module count is added; any runtime path it names uses `${CLAUDE_PLUGIN_ROOT}/scripts/...` like its siblings (`bash "${CLAUDE_PLUGIN_ROOT}/scripts/setup-base-branch.sh" status`) — a new such reference raises its vendor-coupling allowance (the manifest row `"loomwright/docs/command-parts/setup/dashboard.md": 12`) with a reason in the same change; pinned by: `loomwright/scripts/test-setup-module-registry.sh`, `loomwright/scripts/test-command-parts.sh` (split-time hashes in `loomwright/scripts/fixtures/command-parts/move-only.txt` are historical and only checked against the split commit).
- **Reused read-only helpers (called, NOT modified)** — `loomwright/scripts/resolve-routing.sh` (`seat <id>` prints six KEY=VALUE lines `SEAT PROVIDER MODEL SOURCE REASON ON_UNAVAILABLE`; seat ids come from its `seats` and `write-seats` subcommands, never restated; `Exit: 0 for every known subcommand (a refusal is a REASON, not a failure)`), `loomwright/scripts/resolve-egress-config.sh` (`Always exits 0`, prints `WEBHOOK_URL=` / `TELEMETRY=` / `TELEMETRY_REPO=` lines — values are secrets and never copied into output), `loomwright/scripts/setup-memory.sh check`, `loomwright/scripts/seed-rules.sh check`, `loomwright/scripts/setup-statusline.sh check`. The new script must not change any of them (requirement non-goal).
- **Network-capable helpers (called, NOT modified — NOT read-only on their own)** — `loomwright/scripts/setup-base-branch.sh status` and the resolver it wraps, `loomwright/scripts/resolve-base-branch.sh`: its header's `Side effect: step 4 may run` line names it, and `step_origin_head()` runs `remote set-head origin -a` (writes `refs/remotes/origin/HEAD`) and step 5 runs `gh repo view --json defaultBranchRef` (`step_gh`); the resolver has no offline switch. `setup-memory.sh check` may also call `gh` for allowlist request grants. Offline mode must neutralise these from the CALLER side only (the `gh` stub + `GIT_ALLOW_PROTOCOL` mechanism in AC11), never by editing the helpers.

## Closed enumerations touched

> Sibling grep at base `48b5ab8e`: `grep -rnF 'STATUS_LINE_JSON' --exclude=CHANGELOG.md .` → 3 hits in 3 files (`.supervisor/` excluded).

- **`SETUP_STATUS_JSON`** (sibling: `STATUS_LINE_JSON`) — must be named in:
  - `loomwright/docs/RESULT_SCHEMAS.md` — the result-schema index (`## STATUS_LINE_JSON`) — extend.
  - `loomwright/capabilities.json` — the generated `result_schemas[]` list (`"name": "STATUS_LINE_JSON",`) — extend by regenerating.
  - `loomwright/docs/result-schemas/status-line-json.md` — the sibling's own schema doc heading — no change: per-schema file; the new schema gets its own `setup-status-json.md`.

## Pin mutations

| Pin | Mutation (one line, applied to the code the pin protects) |
|-----|-------------------------------------------------------------|
| `loomwright/scripts/test-setup-status.sh` — registry-order / no-restated-list case (AC1) | replace the registry read in `setup-status.sh` with a hard-coded module list missing one module → the test's planted extra registry row has no row |
| `loomwright/scripts/test-setup-status.sh` — fix/fix_kind null iff done (AC2) | make the `done` row emit a non-null `fix` in `setup-status.sh` |
| `loomwright/scripts/test-setup-status.sh` — providers derivation (AC3/AC4) | in `setup-status.sh`, read `.routing` from `config.json` instead of `resolve-routing.sh seat` output → the `voter_provider`-alias-only fixture no longer reads `done` |
| `loomwright/scripts/test-setup-status.sh` — providers partial-with-reason (AC4) | drop the REASON check in the providers leg of `setup-status.sh` → a `provider_not_granted` seat reads `missing` instead of `partial` |
| `loomwright/scripts/test-setup-status.sh` — anchored endpoint validation (AC5) | delete the anchored URL-shape validation call in the observability leg of `setup-status.sh` → `http:localhost:4318` / `http://%` read `done — external endpoint` |
| `loomwright/scripts/test-setup-status.sh` — loopback spellings (AC6) | remove the decimal-integer (`2130706433`) and `[::ffff:127.*]` arms from the loopback classifier in `setup-status.sh` → they read external |
| `loomwright/scripts/test-setup-status.sh` — strict UTF-8 error object (AC7) | drop the high-byte mapping from the error-object builder in `setup-status.sh` → a `--root` with a 0xFF byte yields JSON `jq` rejects |
| `loomwright/scripts/test-setup-status.sh` — HOME unset (AC8) | delete the HOME guard in `setup-status.sh` → rows other than `unknown` appear with `HOME` unset |
| `loomwright/scripts/test-setup-status.sh` — `--root` inside `.git` (AC9) | skip the `.git`→work-tree resolution in `setup-status.sh` → `--root <repo>/.git` reports the wrong top level |
| `loomwright/scripts/test-setup-status.sh` — credential scrub before cap, longest first (AC10) | swap the scrub and the 160-char cap order in `setup-status.sh` → a planted secret straddling the cap leaks its prefix |
| `loomwright/scripts/test-setup-status.sh` — offline read-only (AC11/AC14) | delete the `GIT_ALLOW_PROTOCOL` export from the offline setup in `setup-status.sh` → the planted repo with an `origin` remote and no `origin/HEAD` gains `refs/remotes/origin/HEAD` |
| `loomwright/scripts/test-setup-status.sh` — memory row offline (AC11, owner decision) | pass the memory helper's gated/partial verdict through unchanged in the offline memory leg of `setup-status.sh` → the request-file fixture reads `partial` instead of `unknown` |
| `loomwright/scripts/test-setup-status.sh` — local-stack outcome mapping (AC6) | map a `starting` container to `done` in the observability leg of `setup-status.sh` → the booting fixture reads `done` instead of `partial` |

## Subtask Structure

| # | Title | Acceptance Criteria Subset | Est. Files (modify/create) | Skills | Status |
|---|-------|---------------------------|---------------------------|--------|--------|
| 1 | `setup-status.sh` + its test suite + vendor-coupling allowances | AC1–AC11, AC13 (test + gates for these files), AC14 | 1 modify, 2 create | `skills/unit-testing/SKILL.md`, `skills/error-handling/SKILL.md` | LAUNCHABLE |
| 2 | Schema doc, index, schema-versioning entry, regenerated capabilities.json, dashboard.md pointer, changelog fragment | AC11 (schema doc + changelog wording), AC12, AC13 (doc gates) | 4 modify (+ manifest re-measure if dashboard gains a reference), 2 create | `skills/quality-checklist/SKILL.md` | BLOCKED (by #1) |

### Subtask Contracts

```yaml
# Subtask 1 — setup-status.sh, test-setup-status.sh, vendor-coupling allowances (LAUNCHABLE)
provides:
  - {kind: "file", path: "loomwright/scripts/setup-status.sh"}
  - {kind: "symbol", path: "loomwright/scripts/setup-status.sh", name: "schema_version"}
  - {kind: "file", path: "loomwright/scripts/test-setup-status.sh"}
  - {kind: "symbol", path: "loomwright/docs/vendor-coupling-manifest.json", name: "loomwright/scripts/setup-status.sh"}
requires: []
lanes:
  - "loomwright/scripts/setup-status.sh"
  - "loomwright/scripts/test-setup-status.sh"
  - "loomwright/docs/vendor-coupling-manifest.json"
external_requires:
  - "jq on PATH (the script prints the documented error object without it)"
  - "macOS /bin/bash 3.2 and Linux bash (portability check)"

# Subtask 2 — docs, index, capabilities, dashboard, changelog (BLOCKED by #1)
provides:
  - {kind: "file", path: "loomwright/docs/result-schemas/setup-status-json.md"}
  - {kind: "symbol", path: "loomwright/docs/result-schemas/setup-status-json.md", name: "SETUP_STATUS_JSON"}
  - {kind: "symbol", path: "loomwright/docs/RESULT_SCHEMAS.md", name: "SETUP_STATUS_JSON"}
  - {kind: "symbol", path: "loomwright/docs/result-schemas/schema-versioning.md", name: "setup-status-json"}
  - {kind: "symbol", path: "loomwright/capabilities.json", name: "SETUP_STATUS_JSON"}
  - {kind: "symbol", path: "loomwright/docs/command-parts/setup/dashboard.md", name: "setup-status.sh"}
  - {kind: "file", path: "changelog.d/setup-status-json.md"}
requires:
  - {from: "1", kind: "file", path: "loomwright/scripts/setup-status.sh"}
  - {from: "1", kind: "symbol", path: "loomwright/scripts/setup-status.sh", name: "schema_version"}
lanes:
  - "loomwright/docs/result-schemas/setup-status-json.md"
  - "loomwright/docs/RESULT_SCHEMAS.md"
  - "loomwright/docs/result-schemas/schema-versioning.md"
  - "loomwright/capabilities.json"
  - "loomwright/docs/command-parts/setup/dashboard.md"
  - "loomwright/docs/vendor-coupling-manifest.json"
  - "changelog.d/setup-status-json.md"
external_requires: []
```

Subtask 2 shares `loomwright/docs/vendor-coupling-manifest.json` with Subtask 1 only sequentially (2 requires 1), so the shared lane is legal; Subtask 2 touches it only to re-measure `dashboard.md`'s allowance if its pointer adds a `${CLAUDE_PLUGIN_ROOT}` reference, and must leave Subtask 1's two rows intact. This lane subtask writes the `changelog.d/` fragment and never runs the version bump (a `--parallel` lane PR carries fragments only).

## Context Pack

### Pack 1
- check: bash loomwright/scripts/test-setup-status.sh
- loomwright/skills/setup/SKILL.md:40-60 — Pattern 2 registry table: the module list, read at run time, in this order
- loomwright/docs/command-parts/setup/dashboard.md:3-33 — per-module prose checks to port (observability, telemetry, notifications, webhook, beads, mysql-mcp) and the status paths to reuse (memory, rules, statusline, base-branch, providers)
- loomwright/scripts/resolve-routing.sh:11-84 — `seats` / `write-seats` / `seat <id>` contract, the six KEY=VALUE lines and the REASONS list the providers row maps to `partial`
- loomwright/scripts/resolve-egress-config.sh:1-50 — user-scope egress keys (secret values: never copied into output)
- loomwright/scripts/setup-routing.sh:38-45 — `status` subcommand (what it prints; read-only)
- loomwright/scripts/resolve-base-branch.sh:160-180 — `step_origin_head` (`git remote set-head origin -a`, writes `refs/remotes/origin/HEAD`) and `step_gh` (`gh repo view`): the two network steps offline mode must neutralise from the caller side
- loomwright/docs/vendor-coupling-manifest.json:305-309 — `allowances` rows; new rows go beside `"loomwright/scripts/setup-statusline.sh": 2`
- loomwright/docs/vendor-coupling-manifest.json:501-503 — start of `"allowance_reasons": {`; each new allowance needs its reason row there

### Pack 2
- check: bash loomwright/scripts/build-capabilities.sh --check && bash scripts/check-doc-currency.sh && bash loomwright/scripts/test-setup-module-registry.sh
- loomwright/docs/RESULT_SCHEMAS.md:118-130 — the last schema index entries and the `## Cited sub-section anchors` block a new entry goes before
- loomwright/docs/result-schemas/schema-versioning.md:10-13 — `### Version History`; new entry at the top
- loomwright/docs/result-schemas/status-line-json.md:1-20 — sibling schema doc shape to follow
- loomwright/scripts/build-capabilities.sh:254-262 — how `result_schemas[]` is derived from the index
- loomwright/docs/command-parts/setup/dashboard.md:1-33 — where the pointer to the script goes and which restated rules must match it (observability cells, providers cell)

## Parallelism Analysis

### Dependency Graph
```
Subtask 1 ──→ Subtask 2
```

### File Overlap Matrix

| Group A | Group B | Overlapping Files | Serialize? |
|---------|---------|-------------------|------------|
| Subtask 1 | Subtask 2 | `loomwright/docs/vendor-coupling-manifest.json` | YES (already ordered by `requires`) |

### Batch Plan
- **Batch 1:** Subtask 1
- **Batch 2:** Subtask 2 (after Subtask 1)
- **Recommended workers:** 1
- **Estimated batches:** 2

## Skill References

| Subtask | Skills |
|---------|--------|
| 1 | `skills/unit-testing/SKILL.md`, `skills/error-handling/SKILL.md` |
| 2 | `skills/quality-checklist/SKILL.md` |

## Risk Assessment

| Risk | Impact | Mitigation |
|------|--------|------------|
| Endpoint and routing edge cases keep surfacing (they did for three review rounds on PR #1078) | HIGH | One anchored URL-shape validation before the local/external split (AC5), a loopback classifier covering every listed spelling (AC6), providers derived only from `resolve-routing.sh seat` output (AC4); each pinned by a mutant-killing case |
| Context-bound change (~1,000+ lines over 9 files, per prior art) — Feasibility (Phase 2.5) | MEDIUM | Split into 2 serial subtasks (`context-bound`); Subtask 1 owns all behaviour + tests, Subtask 2 only docs derived from it |
| Requirement `## Touches` names a nonexistent `loomwright/docs/schema-versioning.md` — Feasibility (Phase 2.5) | MEDIUM | Use the real `loomwright/docs/result-schemas/schema-versioning.md`, recorded in `## Scope widening` for the coordinator's re-gate |
| A credential leaks through a reused helper's value line or through the 160-char cap | HIGH | Each row's `detail` is built from fixed text; a second credentials-only scrub (longest first) runs before the cap; test plants values in env + user-scope config and greps every field |
| Self-test inherits the developer's real telemetry/egress env (`CLAUDE_CODE_ENABLE_TELEMETRY=1` in `~/.claude/settings.json`) | MEDIUM | Source `hermetic-test-env.sh` as the first executable line (test-hermetic gate), point `HOME` at a fixture dir, and `env -u CLAUDE_CODE_ENABLE_TELEMETRY` for telemetry-off fixtures |
| bash 3.2 empty-array expansion under `set -u`, BSD vs GNU `sed`/`stat`/`date` | MEDIUM | No `timeout`, `stat`, `sed -i`, `mapfile`; guard array expansions; run the suite under `/bin/bash` |
| Offline run writes `refs/remotes/origin/HEAD` or reaches the network through the base-branch resolver (`step_origin_head` / `step_gh`) or `setup-memory.sh`'s `gh` allowlist check | HIGH | Caller-side neutralisation only (AC11): temp-dir `gh` stub first on `PATH` + `GIT_ALLOW_PROTOCOL` naming no real transport; the base row reads `unknown` with a `--network` fix when only those steps could resolve it; test plants an `origin` remote with no `origin/HEAD` and asserts the ref stays absent and `git status --porcelain --ignored` is unchanged |
| `docker` calls hang the status read when a local stack copy exists | LOW | Bound each `docker` call (test seam `LOOMWRIGHT_DOCKER_BIN`), single pass, no loop; stub docker in tests |
| `dashboard.md` restates rules that drift from the script | MEDIUM | Replace restated endpoint/providers rules with a pointer to the script, or update them in the same change (house rule); keep the 4-option question and all-module table intact |

## Configuration
- **Workers:** 1
- **Mode:** sequential
- **Estimated batches:** 2
- **Base Branch:** main
- **Split reason:** context-bound

## Handoff
```
/supervisor job: .supervisor/jobs/pending/2026-12-10-setup-status-json.md
```

## Outcome
- **Status:** completed
- **Completed:** 2026-12-10T14:55:23Z
- **PR:** https://github.com/vikashruhilgit/loomwright/pull/1152
- **Branch:** feature/setup-status-json
- **Files changed:** 9
- **Heal loop ran:** true
- **Heal decision:** PASS
- **Heal iterations:** 1
- **Red team advisory:** disabled
- **Until-mergeable dispatched:** false
- **Test guard:** armed
- **Summary:** Shipped read-only setup-status.sh --json (one row per /setup Pattern 2 registry module, each from its own resolver; anchored OTLP check; offline seal; credential scrub before the detail cap) with a 329-case self-test carrying its own mutants, plus the SETUP_STATUS_JSON schema doc, index entry, regenerated capabilities.json, dashboard.md pointer and changelog fragment. Phase 4.5 round 1 fixed 2 HIGH + 2 MEDIUM (malformed bracketed IPv6, unchecked --root cd, loopback by spelling, webhook env bypassing the resolver) in a7adbf2e; round 2 PASS. 6 findings dismissed below the MEDIUM floor.

## Not verified
- **observability local stack against a real docker daemon** — tests use a docker stub; no local stack runtime exercised (subtask 1)
- **providers done via a real provider CLI** — fixtures stub the CLI on PATH; no provider launched (subtask 1)
- **--network against a real GitHub origin (gh repo view, allowlist gh api)** — only a file:// origin was exercised; no network use from a worker (subtask 1)
- **Linux bash / GNU userland run** — run under macOS /bin/bash 3.2 and Homebrew bash 5 only; CI Linux run not observed (subtask 1)
- **/setup no-arg dashboard rendering** — LLM-executed prose flow; not run end to end in a live /setup session (subtask 2)
- **obs.md and other.md references to the dashboard row** — out of lane; wording not updated, only checked that it still resolves to the script's rows (subtask 2)
- **observability endpoint and loopback claims in the schema doc** — scratch repro blocked by the test-integrity guard on a settings-file write; relies on test-setup-status.sh case_ac5 and case_ac6 passing (subtask 2)
