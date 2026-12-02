# Supervisor Job: status-line.sh --json for sequential /automate and single /supervisor runs

## Environment
- **Project:** ~/orca/workspaces/ai-agent-manager/orca-status-json
- **CLAUDE.md:** ✓ Found (fresh)
- **Git:** clean (0 files), branch: vikashruhilgit/orca-status-json-item-3-statusline
- **GitHub CLI:** ✓ Authenticated
- **Blockers:** 0 | **Warnings:** 1 (other linked worktrees of this repo exist — none belong to this item)
- **Source requirement:** .supervisor/requirements/2026-11-30-184837-status-line-json.md
- **Base commit:** abb03cfdc516ba403734809c2d6fe216eeb2eb2f

## Feasibility

| # | Check | Verdict | Detail |
|---|-------|---------|--------|
| 1 | Tech Stack Compatibility | GO | Pure bash 3.2 + awk/sed edit to an existing script; no new dependency |
| 2 | Dependency Availability | GO | No `jq` needed (the requirement forbids it as a hard dependency); awk is already used by the script |
| 3 | Architecture Fit | GO | Read-only, fail-safe, exit-0 status reader gains a second output form from the same derived facts; mirrors the `lane-status --json` precedent (`result-schemas/lane-status-json.md`) |
| 4 | Scope vs Supervisor Capability | GO | 4 modify + 8 create small files, one coherent change — single-agent default |
| 5 | Hard Blockers | CAUTION | Validation 3 (running-system output) needs a committed evidence file, `docs/evidence/status-line-json.md`, which is outside the requirement's `## Touches` — asked once at Launch Pad Phase 6 (`LP-SCOPE`) |

**Overall Verdict:** CAUTION

## Task
**Goal:** Add `--json` to `loomwright/scripts/status-line.sh` so it prints one JSON object (schema_version 1) carrying the same facts the human line derives, from the same sources, with the plain line byte-for-byte unchanged.

**Problem Statement:**
The Orca status panel (read-only loomwright-orca plugin) needs the run facts of a sequential `/automate` or single `/supervisor` run as structured data because today it must parse a display string whose cells are omitted when absent.
Currently, `status-line.sh --root <dir>` prints only `Loomwright · EXECUTE · <branch> · 3/4 · 2m ago · ⚠ drain died` and silently ignores unknown flags. This forces the panel to parse the human line or `.supervisor/state.md`.
Success looks like `status-line.sh --json --root <dir>` printing one line of valid JSON with the contract keys below, verified by goldens, a mutation control and `jq -e .` on a real checkout.

## Acceptance Criteria
Field names were confirmed by orca-plugin-dev (requirement §"Owner decisions"); they are the contract.

- [ ] AC1 — Given a state file, when `status-line.sh --json --root <dir>` runs, then stdout is exactly one line of JSON with keys in this order: `{"schema_version": 1, "run_state": "present", "phase": <str|null>, "status": <str|null>, "branch": <str|null>, "subtasks": {"done": <int>, "total": <int>}|null, "age_s": <int|null>, "last_activity_at": <ISO str|null>, "drain_died": <bool>}` (separators `", "` and `": "` exactly as written here). `phase` and `branch` are the values the line shows (same fallbacks, including the read-only `git rev-parse` branch fallback); `status` is the `- status:` value the script's existing `state_field status` reads (`## Session`'s, as `build-state.sh` writes it first); `subtasks` is the line's N/M (null when the line omits it, i.e. total 0); `age_s` and `last_activity_at` come from the newest session-log line's own `ts` (`age_s` the same `delta` the line ages, `last_activity_at` that `ts` string), both null exactly when the line omits the age cell (no log, empty log, unparseable `ts`, future `ts`); `drain_died` is `true` iff a `.supervisor/review-dispatch/*.died` marker exists. An empty string fact is `null`, never `""`.
- [ ] AC2 — Given no state file, when `--json` runs, then stdout is `{"schema_version": 1, "run_state": "none", "phase": null, "status": null, "branch": null, "subtasks": null, "age_s": null, "last_activity_at": null, "drain_died": <bool>}` — every fact null, never guessed (in particular `branch` is null even though the plain line still falls back to git there, and `age_s`/`last_activity_at` are null even when a session log exists).
- [ ] AC3 — Given values containing `"`, `\` or control characters (e.g. a branch name with a quote), when `--json` runs, then the output is still valid JSON (`jq -e .` passes in the test, where `jq` is optional: the assertion runs when `jq` is on PATH and the golden comparison covers it otherwise) — the script builds the JSON without requiring `jq`: one string-escaping helper (awk, `LC_ALL=C`) escapes `\` → `\\`, `"` → `\"`, and every byte 0x00–0x1F → `\uXXXX` (or the short forms `\n` `\t` `\r`).
- [ ] AC4 — Given the existing `test-status-line.sh` cases, when the suite runs, then they all pass with their assertions unmodified (new cases are appended, existing ones untouched), and the no-live-role-field rule holds for the JSON too: no JSON key contains `role` or `agent`, the (a2) source grep still passes, and a new assertion checks the `--json` output (lowercased) carries no `agent` substring for the (a) fixture.
- [ ] AC5 — Given the new schema, then a new `loomwright/docs/result-schemas/status-line-json.md` (one top-level heading `## STATUS_LINE_JSON`) documents each key, its type and its null rule, with one example each for `present` and `none` copied from the committed goldens; `loomwright/docs/RESULT_SCHEMAS.md` gains a `## STATUS_LINE_JSON` heading with the one pointer line `See [result-schemas/status-line-json.md](result-schemas/status-line-json.md).` placed before `## Cited sub-section anchors` (so `test-result-schemas-split.sh` checks A–D stay green); `loomwright/docs/result-schemas/schema-versioning.md` logs it as a new `### Version History` entry at the top; and the script's `# USAGE` header names `--json`.
- [ ] AC6 — Given golden fixtures under `loomwright/scripts/fixtures/status-line-json/` (one `<case>.golden` per case, compared after ONE normaliser that replaces the `age_s` integer with `<AGE>`; `last_activity_at` needs no normalising because every fixture writes a fixed past `ts`), when `test-status-line.sh` runs, then they cover: a full state file (`full.golden`), a state file with no subtasks table and no session log (`no-subtasks-no-log.golden`), no state file (`none.golden`), a `.died` marker present (`drain-died.golden`), and a branch containing a `"` (`branch-quote.golden`); goldens are (re)written only with `WRITE_GOLDENS=1`. Mutation control: a scratch copy of `status-line.sh` with the `.died` glob flipped (Pin mutations below) turns the drain-died case red, asserted in the suite, gated on the mutant differing from the original.
- [ ] AC7 — Given the plain path, when `status-line.sh` runs without `--json`, then its output is byte-for-byte what it was at the base commit (every existing (a)–(i) case passes; `--json` is consumed by the flag parser and every other unknown flag is still ignored, case (f1)).
- [ ] AC8 — Given the change is complete, then `bash scripts/ci-local.sh --affected` passes, and a committed evidence file `docs/evidence/status-line-json.md` contains the fenced output of `bash loomwright/scripts/status-line.sh --json --root <this checkout>` piped through `jq -e .` (captured during the run, with its exit status) and the declared line `Verdict: PASS for Validation 3` at column 0 outside any fence, and the PR body links to it (requirement §"Validation" step 3, in the evidence-file form).
- [ ] AC9 — A `changelog.d/status-line-json.md` fragment (`<!-- bump: minor -->`, headline + one-paragraph body) describes the new `--json` output; the PR never hand-edits `plugin.json`, `marketplace.json` or `CHANGELOG.md`, and `bash scripts/check-version-bump.sh` passes.

## Scope widening
- docs/evidence/status-line-json.md
- accepted: LP-SCOPE 2026-12-02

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
| script | `loomwright/scripts/status-line.sh` (257) — the `--json` flag, the escaping helper and the JSON render live here: the script is self-contained by contract (no hard deps, no sourced lib) and stays far below the 500-line threshold. The awk string escaper is a deliberate local copy, not an extract: the six existing escapers (`json_str` in `ci-slot.sh`, `guard-arm.sh`, `adapters/providers/write-run.sh`; `json_escape` in `guard-finalize-publish.sh`, `guard-test-integrity.sh`, `adapters/providers/lens-run.sh`) each use `${var//…}` (forbidden in this script) or a `sed` pipe, none escapes every control byte, and status-line.sh sources no shared lib by design | — | HIGH |
| tests | `loomwright/scripts/test-status-line.sh` (735 — appended: the requirement's Validation 1 names this file as the one runner for the new goldens, and it owns the `mkstate`/`mklog`/`run` fixture helpers the new cases reuse) | `loomwright/scripts/fixtures/status-line-json/full.golden`, `no-subtasks-no-log.golden`, `none.golden`, `drain-died.golden`, `branch-quote.golden` | HIGH |
| docs | `loomwright/docs/RESULT_SCHEMAS.md` (128), `loomwright/docs/result-schemas/schema-versioning.md` (65) | `loomwright/docs/result-schemas/status-line-json.md` | HIGH |
| release + evidence | — | `changelog.d/status-line-json.md`, `docs/evidence/status-line-json.md` | HIGH |

> **Validator-owned surfaces:** `loomwright/scripts/test-result-schemas-split.sh` scans `docs/RESULT_SCHEMAS.md` + every `docs/result-schemas/*.md` (checks A–D: each split file holds exactly one top-level `## ` heading, is referenced exactly once by the index, and the index heading sequence matches) — both files are in the map above. `scripts/check-doc-currency.sh` scans the doc surface; no version/count claim is added.

**Total estimated files:** 4 modify + 8 create (5 goldens, the schema doc, the changelog fragment, the evidence file)

## Touched-file invariants

> Grounded at base `abb03cfdc516ba403734809c2d6fe216eeb2eb2f`. Every worker re-checks the entries for the files in its lanes before hand-back.

- **`loomwright/scripts/status-line.sh`** — keep: always exit 0 on every branch (`exit 0` at the end; `# fail-safe: an unknown flag is ignored, never fatal` — `--json` is a new `case` arm, the `*) : ;;` arm stays); no `stat` token anywhere in code (`test-status-line.sh` (d4) greps non-comment lines with `(^|[^A-Za-z_])stat([^A-Za-z_]|$)` — so no variable/function named `stat`, though `status`/`run_state` are fine); no hard `jq`/`git` dependency (`NO HARD DEPENDENCIES. No \`jq\``); bash 3.2 portability — **no `${var//…}` pattern substitution** (`no \`${var//…}\` pattern substitution`), so the escaper is awk, not the `json_str` idiom `ci-slot.sh` uses; read-only (the (e) checksum case). reuse: the already-derived `PHASE`, `BRANCH`, `STATUS`, `DONE`/`TOTAL`, `AGE`/`delta`/`last_ts`, `DIED_CELL` values — the JSON is a second render of the same variables, never a second read of the sources (keep `delta=$(( now_epoch - then_epoch ))` and the negative-delta omission as the single age decision). mirror: the plain render block stays byte-identical, including `[ "$line" = "Loomwright" ] && line="Loomwright · no run state"`; the JSON key set and null rules mirror `loomwright/docs/result-schemas/status-line-json.md` (created here) exactly. pinned by: `test-status-line.sh` greps these literals in the source and they must survive unchanged — `ok_id = (id != ""`, `is_done = (ust == "DONE"`, `if (n < 5) next`, `st = c[4]; gsub`; and (a2) forbids the tokens `token_ledger` / `agent_spawn` / `agent_type` / `agent_id` anywhere in the source.
- **`loomwright/scripts/test-status-line.sh`** — keep: existing assertions (a)–(i) byte-for-byte; `NO \`producer | grep -q\` PIPELINES` (capture into a variable, match with a here-string); exit codes `Exit 0 = all pass, 1 = any assertion failed, 2 = FIXTURE SETUP is broken`; `. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/hermetic-test-env.sh"` sourcing; the existing `RESULT: $pass passed, $fail failed` tail stays the last lines (new cases go before `echo "RESULT:`). reuse: `mkstate`, `mklog`, `run`, `ok`/`no`/`setup_fail`, `TMPROOT`; for the golden idiom mirror `test-automate-lanes.d/09-status-json.sh` (`WRITE_GOLDENS=1`, one normaliser). Update the header's `# Covers` list with the new letter group.
- **`loomwright/docs/RESULT_SCHEMAS.md`** — keep: the index shape `See [result-schemas/<f>](result-schemas/<f>).` one pointer per heading, and `## Cited sub-section anchors` stays the last section; pinned by `loomwright/scripts/test-result-schemas-split.sh` (checks A–D, F).
- **`loomwright/docs/result-schemas/schema-versioning.md`** — keep: new entries go at the top of `### Version History` in the existing `- **<name> …** (YYYY-MM-DD, \`<requirement path>\`): …` form.

## Closed enumerations touched

> Sibling grep at base `abb03cf`: `grep -rnF 'lane-status-json.md' --exclude=CHANGELOG.md .` (excluding `.supervisor/`) → 4 hits in 4 files.

- **`status-line-json.md`** (sibling: `lane-status-json.md`, the newest result-schemas split file) — must be named in:
  - `loomwright/docs/RESULT_SCHEMAS.md` — the index of split files, a closed list enforced by `test-result-schemas-split.sh` check C (`no split file is unreferenced`) — extend (AC5).
  - `loomwright/docs/result-schemas/schema-versioning.md` — the version-history log — extend (AC5; required by the requirement, not a closed list).
  - `changelog.d/lane-status-json-run-status.md` — another item's pending fragment — no change: it describes that item only.
  - `loomwright/skills/automate-loop/lanes.md` — cites the lane-status schema for lane states — no change: it is about `lane-status`, not `status-line.sh`.

## Pin mutations

| Pin | Mutation (one line, applied to the code the pin protects) |
|-----|-------------------------------------------------------------|
| `loomwright/scripts/test-status-line.sh` — `drain-died.golden` case (AC6 mutation control) | flip `'*.died'` → `'*.nodied'` in `loomwright/scripts/status-line.sh` |
| `loomwright/scripts/test-status-line.sh` — `none.golden` case (no state file ⇒ `run_state: "none"`, branch null) | make the `--json` render take its `present` branch when `$STATE` is missing (drop the no-state-file test in the JSON render) — the golden must show `"run_state": "present"` or a non-null branch and go red |
| `loomwright/scripts/test-status-line.sh` — `branch-quote.golden` case + the `jq -e .` assertion | make the awk escaper print its input unchanged (remove the `"` → `\"` rule) — the quote case must go red |
| `loomwright/scripts/test-status-line.sh` — `no-subtasks-no-log.golden` case | flip the `subtasks` null rule so total 0 renders `{"done": 0, "total": 0}` — the golden must go red |
| `loomwright/scripts/test-status-line.sh` — `full.golden` case | drop the `status` key from the JSON render in `loomwright/scripts/status-line.sh` — the golden must go red |
| `loomwright/scripts/test-status-line.sh` — the new no-`agent`-in-JSON assertion (AC4) | add a `"live_agent": null` key to the JSON render in `loomwright/scripts/status-line.sh` — the assertion must go red |

## Subtask Structure

| # | Title | Acceptance Criteria Subset | Est. Files (modify/create) | Skills | Status |
|---|-------|---------------------------|---------------------------|--------|--------|
| 1 | `status-line.sh --json` + goldens + schema doc + evidence | all (AC1–AC9) | 4 modify, 8 create | `skills/unit-testing/SKILL.md` | LAUNCHABLE |

### Subtask Contracts

```yaml
# Subtask 1
provides:
  - {kind: "symbol", path: "loomwright/scripts/status-line.sh", name: "--json"}
  - {kind: "symbol", path: "loomwright/scripts/status-line.sh", name: "run_state"}
  - {kind: "file", path: "loomwright/scripts/fixtures/status-line-json/full.golden"}
  - {kind: "file", path: "loomwright/scripts/fixtures/status-line-json/no-subtasks-no-log.golden"}
  - {kind: "file", path: "loomwright/scripts/fixtures/status-line-json/none.golden"}
  - {kind: "file", path: "loomwright/scripts/fixtures/status-line-json/drain-died.golden"}
  - {kind: "file", path: "loomwright/scripts/fixtures/status-line-json/branch-quote.golden"}
  - {kind: "symbol", path: "loomwright/scripts/test-status-line.sh", name: "status-line-json"}
  - {kind: "file", path: "loomwright/docs/result-schemas/status-line-json.md"}
  - {kind: "symbol", path: "loomwright/docs/result-schemas/status-line-json.md", name: "## STATUS_LINE_JSON"}
  - {kind: "symbol", path: "loomwright/docs/RESULT_SCHEMAS.md", name: "## STATUS_LINE_JSON"}
  - {kind: "symbol", path: "loomwright/docs/result-schemas/schema-versioning.md", name: "status-line-json"}
  - {kind: "file", path: "changelog.d/status-line-json.md"}
  - {kind: "file", path: "docs/evidence/status-line-json.md"}
  - {kind: "symbol", path: "docs/evidence/status-line-json.md", name: "Verdict: PASS for Validation 3"}
requires: []
lanes:
  - "loomwright/scripts/status-line.sh"
  - "loomwright/scripts/test-status-line.sh"
  - "loomwright/scripts/fixtures/status-line-json/**"
  - "loomwright/docs/result-schemas/status-line-json.md"
  - "loomwright/docs/RESULT_SCHEMAS.md"
  - "loomwright/docs/result-schemas/schema-versioning.md"
  - "changelog.d/status-line-json.md"
  - "docs/evidence/status-line-json.md"
external_requires:
  - "jq (optional, test-only: the `jq -e .` assertion runs when it is on PATH; the script itself never needs it)"
```

## Parallelism Analysis

single-agent (no fan-out)

### Batch Plan
- **Recommended workers:** 1

## Skill References

| Subtask | Skills |
|---------|--------|
| 1 | `skills/unit-testing/SKILL.md` |

## Risk Assessment

| Risk | Impact | Mitigation |
|------|--------|------------|
| Hand-built JSON escaping without `jq` emits invalid JSON for a quote, backslash or control byte (requirement §"Risks") | MEDIUM | One awk escaper under `LC_ALL=C` covering `\`, `"` and 0x00–0x1F; the `branch-quote` golden, a `jq -e .` assertion when `jq` is present, and the escaper pin mutation |
| A JSON-only code path silently changes the plain line (render-block edit, flag parse) | MEDIUM | Render JSON in a separate branch after all facts are derived and before the plain render; leave the plain render block untouched; AC7 + every existing case |
| A new code token trips an existing source-grep pin (`stat`, `agent_*`, `token_ledger`) | MEDIUM | Touched-file invariants above list every source grep; run `test-status-line.sh` before hand-back |
| `branch` in the `none` case is tempting to fill from the existing git fallback | LOW | AC2 states it is null; the `none` pin mutation |
| `age_s` makes goldens time-dependent | LOW | One normaliser replaces the `age_s` integer with `<AGE>`; fixtures use a fixed `ts` in the past (not future — a future `ts` omits age) |
| Feasibility (Phase 2.5): the Validation 3 evidence file `docs/evidence/status-line-json.md` is outside the requirement's `## Touches` | MEDIUM | Asked once at Launch Pad Phase 6 (`LP-SCOPE`); recorded under `## Scope widening` when accepted |
| Validation 3 is captured inside a worker worktree, not the main checkout | LOW | Run it against the worktree checkout (`--root "$PWD"`); state in the evidence file which checkout and HEAD it ran on and that `.supervisor/state.md` presence decides `run_state` |

## Configuration
- **Workers:** 1
- **Mode:** single-agent
- **Estimated batches:** 1
- **Base Branch:** main

## Handoff
```
/supervisor job: .supervisor/jobs/pending/2026-12-02-status-line-json.md
```


## Outcome
- **Status:** completed
- **Completed:** 2026-12-02T02:22:00Z
- **PR:** https://github.com/vikashruhilgit/loomwright/pull/1068
- **Branch:** feature/status-line-json
- **Files changed:** 13
- **Heal loop ran:** true
- **Heal decision:** PASS
- **Heal iterations:** 0
- **Red team advisory:** disabled
- **Until-mergeable dispatched:** false
- **Test guard:** armed
- **Summary:** Added `status-line.sh --json` (one schema_version-1 JSON line, awk escaper, no jq; plain line byte-identical), five goldens + in-suite .died mutation control, STATUS_LINE_JSON schema doc/index/version entry, evidence file and changelog fragment; capabilities.json regenerated. Phase 4.5 review PASS on round 1 (consistency_audit; 2 LOW findings dismissed: 1 below floor, 1 pre-existing); pin mutations 2–6 hand-verified red; ground truth 2/2 pass; CI pending at review time.

## Not verified
- **Orca status panel consumer of status-line.sh --json** — no local panel runtime; verified via goldens, jq -e and the evidence run only (subtask 1)
- **json_str awk escaper under Ubuntu CI's mawk/gawk** — only run with macOS awk locally; GitHub CI exercises it (subtask 1)
