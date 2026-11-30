# Supervisor Job: lane-status JSON for the Orca panel — run_status, an active-run list, and --json for --inbox and --resources

## Environment
- **Project:** orca-status-json (loomwright marketplace repo, linked worktree)
- **CLAUDE.md:** ✓ Found (fresh)
- **Git:** clean (0 files), branch: vikashruhilgit/orca-status-json-items-2-3
- **GitHub CLI:** ✓ Authenticated
- **Blockers:** 0 | **Warnings:** 1 (other worktrees registered on this repo — none belong to this run)
- **Source requirement:** .supervisor/requirements/2026-11-30-184836-lane-status-json-run-status-list-inbox-resources.md
- **Base commit:** 00b5c554b8008aa4f18ce6b52881b0f4c20578db

## Feasibility

| # | Check | Verdict | Detail |
|---|-------|---------|--------|
| 1 | Tech Stack Compatibility | GO | bash 3.2 + jq + awk, the stack `automate-lanes.sh` already uses |
| 2 | Dependency Availability | GO | no new dependency; jq is already required by every lane-status reader |
| 3 | Architecture Fit | GO | additive modes on an existing read-only observation command (`lanes_status`), same fail-SAFE contract |
| 4 | Scope vs Supervisor Capability | GO | 7 modify + 5 create (one create is a fixture dir of ≈ 12 goldens, ≈ 23 files in all > 12); split into 2 dependency-ordered subtasks (`context-bound`) |
| 5 | Hard Blockers | GO | none; real coordinator run files exist under `.supervisor/automate/` for Validation 3 |

**Overall Verdict:** GO

## Task
**Goal:** Give `automate-lanes.sh lane-status` machine-readable output for the Orca status panel: run-level `run_status` / `active` / `park_reason` keys on `--json`, a new `--list [--json] [--root <dir>] [--all]` run list, and `--json` for `--inbox` and `--resources` — strictly additive (every text view and every existing `--json` key byte-for-byte unchanged; every new JSON output carries `schema_version: 1`).

**Problem Statement:**
The Orca status panel (and anyone scripting over lane-status) needs run state, a run list, the inbox and resource readings as JSON because it renders `lane-status --json` without parsing `.supervisor/` files.
Currently `lane-status --json` carries no run-level state (the panel cannot tell running from paused or done and derives `active` itself), `--list` is refused as `unknown flag`, and `--inbox` / `--resources` print text only (`_lanes_inbox`, `_lanes_resources` in `automate-lanes.d/status-read.sh`).
Success looks like: the four JSON shapes the owner confirmed (requirement §"Owner decisions") produced by lane-status, pinned by committed goldens, documented in one schema doc, with every existing lane-status test passing unmodified.

## Acceptance Criteria

Field names are the owner-confirmed contract (source requirement §"Owner decisions") — never rename them.

- [ ] **AC1 run_status / active / park_reason.** Given `lane-status [<parent_runfile>] --json`, when the parent run file (`<primary>/.supervisor/automate/<parent_run_id>.md` when a lane table resolved, else the `<parent_runfile>` argument when it is a readable `*.md`) is readable, then the document gains three top-level keys: `run_status` = its `## Status` value when it is one of `running` | `done` | `paused`, `active` = `true` iff `run_status == "running"`, `park_reason` = `## Current`'s `pause_reason` when `run_status == "paused"` (an absent / `-` / `null` pause_reason ⇒ `null`), else `null`. An unreadable or missing run file, or a `## Status` value outside the enum, gives `run_status: null, active: false, park_reason: null` — never guessed. The no-lane-table document (`{schema_version: 1, parent_run_id: null, machine, lanes: []}`) gains the same three keys, read from `<parent_runfile>` when one was given and is readable, else null/false/null. Every pre-existing key keeps its value and position; the new keys are appended after `lanes`.
- [ ] **AC2 run list.** Given `lane-status --list --json [--root <dir>] [--all]`, then stdout is ONE JSON array of `{"parent_run_id", "run_file", "status", "run_started_at"}`, one per coordinator run file (a file under `<root>/.supervisor/automate/*.md` carrying the `# Automate Run:` title AND a `- parallel: <N>` line inside `## Run Config`), `--root` defaulting to `$PWD`; `run_file` absolute (`pwd -P` form); `status` its `## Status` value (outside the enum ⇒ `null`); `run_started_at` = the same value `lane-status --json` reports as `run_started_at` from that run file's first timestamped `## Progress` line (one shared helper, see Touched-file invariants), or `null` when there is none / unreadable; sorted newest `run_started_at` first (nulls last, ties by `parent_run_id` descending) — one expression, `sort_by(.run_started_at // "", .parent_run_id) | reverse`. Default lists only runs whose `status` is `running` or `paused`; `--all` lists every coordinator run (adds `done` runs AND any run whose `## Status` is outside the enum, shown with `status: null`) — one filter, `select($all or .status == "running" or .status == "paused")`. No runs ⇒ `[]`; no `.supervisor/automate/` ⇒ `[]`, exit 0. `--list` without `--json` prints one line per run: `<parent_run_id> <status> <run_started_at|-> <run_file>`, in the same order (nothing at all when there are none). `--list` with a `<parent_runfile>` argument ⇒ exit 2 with a `usage:` line on stderr; `--root` / `--all` without `--list` ⇒ exit 2 (usage error).
- [ ] **AC3 inbox JSON.** Given `lane-status [<parent_runfile>] --inbox --json`, then stdout is `{"schema_version": 1, "parent_run_id": <id|null>, "questions": [...]}` with one entry per pending question, in the same order and from the same rows as the text view (scope-hold rows included — `tool_use_id: "scope_hold"`), each `{"lane", "tool_use_id", "question", "asked_at", "header", "options"}` (`options` = array of label strings; `asked_at` `null` where the text view prints `unknown`; `header` `null` where it prints `-`). An unreadable question file gives ONE entry with `question: null, header: null, options: []` (the text view's "question unreadable" row). No lane table ⇒ `{"schema_version": 1, "parent_run_id": null, "questions": []}`, exit 0.
- [ ] **AC4 resources JSON.** Given `lane-status [<parent_runfile>] --resources --json`, then stdout is `{"schema_version": 1, "parent_run_id": <id|null>, "latest": {...}|null, "peak": {...}|null}`: `latest` = `{"ts", "machine": {k: v}, "lanes": {"L<n>": {k: v}}}` from the last `fleet.log` line, split exactly as the text view splits it (a key matching the text view's lane-key regex goes under its `L<n>`, keeping its full key, e.g. `"L1": {"L1_rss": "200M"}`; every other key under `machine`); `peak` = `{k: v}`, the per-key maximum the text view's `peak:` line prints (same keys, same values). A value that parses as a JSON number becomes a number (`9`, `1.5`), every other value stays a string (`"200M"`, `"20%"`, `"unknown"`). No (or empty) `fleet.log` ⇒ `latest: null, peak: null` plus `"reason"` = the text view's reason text (`no fleet.log (<path>)`). No lane table ⇒ `parent_run_id: null, latest: null, peak: null, reason: "no lane table"`, exit 0.
- [ ] **AC5 unchanged text.** Given the existing lane-status tests (plain, `--verbose`, `--inbox`, `--resources`, `--json`, incl. the byte goldens Q10g/Q10h under `fixtures/terse-output/lane-status/`), when this lands, then every one passes unmodified — the only edit allowed to an existing test is an added key assertion for `--json` (the new three keys). `--tokens` (with or without `--json`) and `--leaks` are unchanged (non-goals).
- [ ] **AC6 schema doc.** Given the change, then a new `loomwright/docs/result-schemas/lane-status-json.md` documents every key of `lane-status --json` (existing and new), `--list --json`, `--inbox --json` and `--resources --json`, with types, null rules and one example each (examples taken from the committed goldens); `loomwright/docs/RESULT_SCHEMAS.md` links it; `loomwright/docs/result-schemas/schema-versioning.md` logs the additive change (one `### Version History` bullet); the `automate-lanes.sh` header usage lines and the `loomwright/skills/automate-loop/lanes.md` lane-status paragraph name `--list`, `--root`, `--all` and the `--json` forms of `--inbox` / `--resources`.
- [ ] **AC7 golden fixtures.** Given a new test part `loomwright/scripts/test-automate-lanes.d/09-status-json.sh` (sourced by `test-automate-lanes.sh`), then it compares each new JSON output against committed golden files under `loomwright/scripts/fixtures/lane-status-json/` (timestamps and absolute paths normalised by one sed/jq normaliser in the part), covering: run state running, paused (with `park_reason`), done (each with a one-row lane table, so the keys ride the full status document), unreadable run file (lane table present, parent run file removed), and the no-lane-table document with a readable `<parent_runfile>` (each as the `{parent_run_id, run_status, active, park_reason}` projection of the full doc); `--list --json` with running + paused + done runs plus one run whose `## Status` is outside the enum and whose `## Progress` has no timestamped line (null `status` and `run_started_at`), without and with `--all`, the empty case, the no-`.supervisor/automate/` case, the `--list <parent_runfile>` usage error (exit 2), plus the `--list --all` text form; `--inbox --json` with one readable and one unreadable question; `--resources --json` with and without `fleet.log`. The part also asserts the three new keys are present on a lane-table `--json` document (this is the added `--json` key assertion; no existing part is edited). Mutation control (requirement AC7): hard-coding `run_status` to `"running"` turns the paused and done cases red — run inside the part on a mutant built with `_lanes_bundle` (see Pin mutations).
- [ ] **AC8 evidence (Validation 3, running system).** Given this checkout after the change, then a committed evidence file `docs/evidence/lane-status-json-run-status.md` contains the fenced output of `lane-status --list --json --root <this checkout>`, `lane-status --list --all --json --root <this checkout>` and `lane-status <a real coordinator run file under .supervisor/automate/> --json | jq '{run_status, active, park_reason}'` (home directory written as `~`, never an absolute home path), the column-0 line `Verdict: PASS for Validation 3` outside any fence, and the PR body links to it.

## Scope widening
- docs/evidence/lane-status-json-run-status.md
- accepted: LP-SCOPE 2026-12-01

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

## Executable Acceptance
- corpus-task: doc-currency-green
- corpus-task: version-consistent

## File Impact Map

| Group | Files to Modify (lines at base) | Files to Create | Confidence |
|-------|----------------|-----------------|------------|
| lane-status code (subtask 1) | `loomwright/scripts/automate-lanes.d/status.sh` (303) — home of every new mode: `lanes_status` flag parsing + `_lanes_run_state_json`, `_lanes_list`, `_lanes_inbox_json`, `_lanes_resources_json` (≈ +170 lines, stays under 500); `loomwright/scripts/automate-lanes.d/status-read.sh` (800 — past the threshold: only two EXTRACTS, no new responsibility: `_lanes_run_started_at <runfile>` lifted verbatim out of `_lanes_status_doc`'s `rs` awk so `--list` reuses it, and `_lanes_inbox_rows <table>` lifted out of `_lanes_inbox` so the text and JSON views read ONE row source; net ≈ +6 lines); `loomwright/scripts/automate-lanes.sh` (442 — header usage lines only) | — | HIGH |
| tests + goldens (subtask 1) | `loomwright/scripts/test-automate-lanes.sh` (300 — one `tal_part 09-status-json` line + the Groups header entry) | `loomwright/scripts/test-automate-lanes.d/09-status-json.sh` (new part; the existing parts are 323–1098 lines, a new part keeps them untouched); `loomwright/scripts/fixtures/lane-status-json/` (goldens) | HIGH |
| docs + release + evidence (subtask 2) | `loomwright/docs/RESULT_SCHEMAS.md` (124); `loomwright/docs/result-schemas/schema-versioning.md` (64); `loomwright/skills/automate-loop/lanes.md` (112 — one added sentence, ≤ 60 words; the `automate-loop` skill has 1139 tokens of budget headroom at base, so `loomwright/docs/prompt-token-budgets.json` stays untouched) | `loomwright/docs/result-schemas/lane-status-json.md`; `changelog.d/lane-status-json-run-status.md`; `docs/evidence/lane-status-json-run-status.md` | HIGH |

Not modified: `loomwright/docs/command-parts/agent-help/ops.md` (listed in the requirement's Touches, but it names no lane-status flag at base — `grep -n lane-status` finds nothing — so there is no line to update).

> **Validator-owned surfaces:** `scripts/check-doc-currency.sh`, `loomwright/scripts/test-citation-drift.sh` and `scripts/check-token-budget.sh` scan the doc files above (new prose must use descriptive anchors, never a bare `file:N`); `scripts/check-prompt-history-refs.sh` scans `lanes.md` (no history/story text added there).

**Total estimated files:** 7 modify + 5 create (one a fixture directory of ≈ 12 goldens — ≈ 23 files changed in all)

## Touched-file invariants

> Grounded at base `00b5c554b8008aa4f18ce6b52881b0f4c20578db`. Every worker re-checks the entries for the files in its lanes before hand-back.

- **`loomwright/scripts/automate-lanes.d/status.sh`** — keep: the unknown-flag refusal `-*) echo "lane-status: unknown flag '$1'" >&2; return 2 ;;` (new flags `--list`, `--root <dir>`, `--all` get their own arms ABOVE it; `--root` takes a value); the mode precedence `[ "$leaks" = 1 ] && { lanes_leaks` → `[ "$res" = 1 ]` → `[ "$tok" = 1 ]` → `[ "$inbox" = 1 ] && { _lanes_inbox "$table"; return 0; }` (with `--json`, the res/inbox arms route to the JSON function instead of the text one; `--tokens` ignores `--json` as today); the no-table text line `echo "lane-status: no lane table (${rf:-none found}) — no lanes"` and the no-table JSON object's existing keys `'{schema_version: 1, parent_run_id: null, machine: $m, lanes: []}'` (new keys appended after `lanes`); the json-no-pointer rule `[ "$json" = 1 ] || printf '%s\n' "backlog: every requirement item's state — run /backlog"`. In the no-lane-table branch, `--inbox --json` / `--resources --json` must print THEIR empty objects (AC3/AC4), not the status doc; the text `--inbox` / `--resources` no-table behaviour stays exactly as today. `--list` is handled before `_lanes_table_for` (it needs no table). Fail-SAFE: every new reader exits 0 on an absent/unreadable source except the usage errors (exit 2). reuse: `_lanes_runfile_fields` for `pause_reason` (its field 2; `-` = absent), `is_run_file`'s title rule is NOT available here (it lives in `automate-helpers.sh`) — match the title with the same tolerant ERE idea inline in awk and the `- parallel:` line the way `_lanes_single_parent` scopes it to `## Run Config` (`c = ($0 ~ /^## Run Config[[:space:]]*$/)`). pinned by: `test-automate-lanes.d/01-create-to-wait.sh` `Q10m --json is unchanged`, `Q12 no lane table ⇒ empty lanes`, `Q10n no lane table`; `02-readiness-to-convert.sh` `V7 no fleet.log ⇒ resources unknown`; `03-fixes-to-finalize.sh` `AD12f a lane-status --inbox with no lane table is fail-SAFE`.
- **`loomwright/scripts/automate-lanes.d/status-read.sh`** — keep: `_lanes_status_doc`'s output keys and values exactly (the `rs` value must come from the extracted helper with identical bytes: `print substr($0, 3, 20); exit` on the first `## Progress` line matching `/^- [0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9]T[0-9:]*Z /`); `_lanes_inbox`'s text bytes — the header `"lane-status: inbox — \(length) pending human question call(s), oldest first"`, the unreadable row `"\($r.at) \($r.lane) \($r.id) - — (question unreadable)"`, the `sort_by(.at, .lane, .id)` order and the fail-safe `echo "lane-status: inbox — unknown (questions unreadable)"`; `_lanes_resources`'s text untouched (the JSON view reimplements the split in jq in status.sh but MUST use the same lane-key test as its awk, `k ~ /(^|[_.])L[0-9]+([_.]|$)/`, and the same peak rule, `v ~ /^[0-9]+(\.[0-9]+)?/ && (!(k in pk) || v + 0 > pk[k] + 0)`). mirror: scope rows come from `_lanes_scope_inbox_rows` (scope.sh) in the shape `{at, lane, id: "scope_hold", qs: [...]}` — the extracted `_lanes_inbox_rows` must append them exactly as `_lanes_inbox` does today (`rows="$rows$(_lanes_scope_inbox_rows "$1" 2>/dev/null)"`). pinned by: `01-create-to-wait.sh` `Q10g` / `Q10h` (byte goldens of the renderers), `R` group (`--json` fields), `03-fixes-to-finalize.sh` `AD12 --inbox: ONE list of pending human questions`, `08-scope-regate.sh` `SI1 --inbox lists the held lane under AUT-OVERLAP`, `02-readiness-to-convert.sh` `V8 latest line per lane` / `V9 wave peak` / `V10 machine part of the latest line`.
- **`loomwright/scripts/automate-lanes.sh`** — keep: `_lanes_usage` prints the header from `# Usage (standalone` up to the first bare `#` line (`on && /^#$/ { exit }`), so the new usage lines go beside `#   lane-status [<parent_runfile>] --inbox` with NO bare `#` line between them; the module loader block (`_lanes_source status || { return 1 2>/dev/null || exit 1; }`) is unchanged — no new module. Update the module map bullet `# - status.sh: lanes_status … lanes_feed` only if its function range wording becomes false.
- **`loomwright/scripts/test-automate-lanes.sh`** — keep: parts are sourced in order through `tal_part <name> && . "$HERE/test-automate-lanes.d/<name>.sh"`; add `tal_part 09-status-json` after `tal_part 08-scope-regate`, and a Groups header entry for the new group (the header list restates the parts — update it in the same change). The part reuses the suite's `check` / `has` / `hasnt` / `run` helpers, `$S`, `$T`, `$MUT` and `_lanes_bundle` for its mutant; it builds its own run files under `$T` and never touches another part's fixtures.

## Closed enumerations touched

> Sibling grep at base `00b5c554`: `git grep -nF -- '--refresh-readiness' -- . ':!CHANGELOG.md'` → 12 hits in 6 files.

- **`--list` / `--root` / `--all`** (sibling: `--refresh-readiness`, another lane-status flag) — must be named in:
  - `loomwright/scripts/automate-lanes.d/status.sh` — the flag `case` arms in `lanes_status` and the header comment `# lane-status [<parent_runfile>] [--json] [--watch]` — extend.
  - `loomwright/scripts/automate-lanes.sh` — the header usage lines (`#   lane-status [<parent_runfile>] [--json] [--watch] [--refresh-readiness]`) — extend (subtask 1 owns this file).
  - `loomwright/skills/automate-loop/lanes.md` — not a sibling hit (it names no `--refresh-readiness`), but its lane-status paragraph (`` `lane-status --json` also carries each lane's step `timeline` ``) is where AC6 names the new flags — extend.
  - `loomwright/scripts/automate-lanes.d/readiness.sh` — a comment naming one flag's use — no change: not a list of lane-status flags.
  - `loomwright/scripts/test-automate-lanes.d/02-readiness-to-convert.sh` — tests of that flag — no change: tests, not a flag list.
  - `scripts/test-lanes-addon.sh` — a mutation that injects that flag into the `/lanes` add-on — no change: the add-on's own allowed-args list, which this change does not extend.
  - `docs/evidence/as24-terse-script-output.md` — frozen historical evidence — no change.

## Pin mutations

| Pin | Mutation (one line, applied to the code the pin protects) |
|-----|-------------------------------------------------------------|
| `loomwright/scripts/test-automate-lanes.d/09-status-json.sh` — paused and done run-state goldens (requirement AC7 control) | flip `run_status: $rsj` → `run_status: "running"` in `loomwright/scripts/automate-lanes.d/status.sh` |
| `loomwright/scripts/test-automate-lanes.d/09-status-json.sh` — done / unreadable cases' `active: false` | flip `active: ($rsj == "running")` → `active: true` in `loomwright/scripts/automate-lanes.d/status.sh` |
| `loomwright/scripts/test-automate-lanes.d/09-status-json.sh` — `--list --json` without `--all` golden (no done run) | flip `select($all or .status == "running" or .status == "paused")` → `select(true)` in `loomwright/scripts/automate-lanes.d/status.sh` |
| `loomwright/scripts/test-automate-lanes.d/09-status-json.sh` — `--resources --json` golden (numbers as JSON numbers) | flip `(tonumber? // .)` → `(.)` in `loomwright/scripts/automate-lanes.d/status.sh` |
| `loomwright/scripts/test-automate-lanes.d/09-status-json.sh` — running run-state golden (`active: true`) | flip `active: ($rsj == "running")` → `active: false` in `loomwright/scripts/automate-lanes.d/status.sh` |
| `loomwright/scripts/test-automate-lanes.d/09-status-json.sh` — `--list --all --json` golden (order: newest first, nulls last) | reviewer-applied: drop the trailing `reverse` from `_lanes_list`'s sort expression (a table cell cannot carry the jq pipe as a machine-applicable literal) |
| `loomwright/scripts/test-automate-lanes.d/09-status-json.sh` — the JSON `peak` equals the text `peak:` line on the same fleet.log (Risk row 3) | reviewer-applied: invert the JSON peak comparison in `_lanes_resources_json` so it keeps the smaller value per key |
| `loomwright/scripts/test-automate-lanes.d/09-status-json.sh` — the new-keys-present assertion on a lane-table `--json` document | flip `'. + $rst'` → `'.'` in `loomwright/scripts/automate-lanes.d/status.sh` |
| `loomwright/scripts/test-automate-lanes.d/09-status-json.sh` — no-lane-table document read from a readable `<parent_runfile>` golden | flip `_lanes_run_state_json "$rf"` → `_lanes_run_state_json ""` in `loomwright/scripts/automate-lanes.d/status.sh` |
| `loomwright/scripts/test-automate-lanes.d/09-status-json.sh` — `--list <parent_runfile>` exits 2 | delete `echo "usage: lane-status --list [--json] [--root <dir>] [--all]" >&2; return 2;` in `loomwright/scripts/automate-lanes.d/status.sh` |
| `loomwright/scripts/test-automate-lanes.d/09-status-json.sh` — `--list --all` text golden (the null-`run_started_at` run prints `-`) | flip `(.run_started_at // "-")` → `(.run_started_at // "?")` in `loomwright/scripts/automate-lanes.d/status.sh` |
| `loomwright/scripts/test-automate-lanes.d/09-status-json.sh` — `--list --json` no-`.supervisor/automate/` golden (`[]`) | reviewer-applied: make the missing-directory branch of `_lanes_list` print `[{}]` instead of `[]` |
| `loomwright/scripts/test-automate-lanes.d/09-status-json.sh` — `--list --json` empty golden (`[]`, directory present, only non-coordinator run files) | reviewer-applied: drop the `- parallel:` requirement from the coordinator predicate in `_lanes_list`, so the part's sequential run file is listed |
| `loomwright/scripts/test-automate-lanes.d/09-status-json.sh` — `--resources --json` without fleet.log golden (`reason`) | flip `reason: $why` → `reason: null` in `loomwright/scripts/automate-lanes.d/status.sh` |
| `loomwright/scripts/test-automate-lanes.d/09-status-json.sh` — `--inbox --json` unreadable-question entry (`question: null`) | flip `[{question: null, header: null, options: []}]` → `[{question: "", header: null, options: []}]` in `loomwright/scripts/automate-lanes.d/status.sh` |
| `loomwright/scripts/test-automate-lanes.d/09-status-json.sh` — `--inbox --json` golden (scope-hold / unreadable rows from the shared row source) | flip `rows="$rows$(_lanes_scope_inbox_rows "$1" 2>/dev/null)"` → `rows="$rows"` in `loomwright/scripts/automate-lanes.d/status-read.sh` (the part's inbox fixture includes one scope-hold lane, so the golden goes red) |

The literals above are the exact jq/shell forms subtask 1 writes (`$rsj` = the run status as a JSON value, passed with `--argjson`; `$rst` = `_lanes_run_state_json`'s object, merged into the lane-table document in `lanes_status` with `jq -c --argjson rst … '. + $rst'`; `$why` = the no-fleet.log / no-lane-table reason). The reviewer-applied rows name code that does not exist at base; the Phase 4.5 reviewer applies them to the written code. Unreadable-run-file is covered by rows 1–2 (a hard-coded `running` or `active: true` turns it red); the in-part mutation control for row 1 is mandatory (requirement AC7), built on a `_lanes_bundle` copy in `$MUT` the way group Q builds `lanes-q3h.sh`.

## Subtask Structure

| # | Title | Acceptance Criteria Subset | Est. Files (modify/create) | Skills | Status |
|---|-------|---------------------------|---------------------------|--------|--------|
| 1 | lane-status JSON modes + golden tests | AC1, AC2, AC3, AC4, AC5, AC7 (+ AC6's header usage lines) | 4 modify, 2 create (fixture dir) | `skills/unit-testing/SKILL.md`, `skills/error-handling/SKILL.md` | LAUNCHABLE |
| 2 | Schema doc, version log, lanes.md, changelog fragment, running-system evidence | AC6 (rest), AC8 | 3 modify, 3 create | `skills/quality-checklist/SKILL.md` | BLOCKED (by #1) |

### Subtask Contracts

```yaml
# Subtask 1
provides:
  - {kind: "symbol", path: "loomwright/scripts/automate-lanes.d/status.sh", name: "_lanes_run_state_json"}
  - {kind: "symbol", path: "loomwright/scripts/automate-lanes.d/status.sh", name: "_lanes_list"}
  - {kind: "symbol", path: "loomwright/scripts/automate-lanes.d/status.sh", name: "_lanes_inbox_json"}
  - {kind: "symbol", path: "loomwright/scripts/automate-lanes.d/status.sh", name: "_lanes_resources_json"}
  - {kind: "symbol", path: "loomwright/scripts/automate-lanes.d/status-read.sh", name: "_lanes_run_started_at"}
  - {kind: "symbol", path: "loomwright/scripts/automate-lanes.d/status-read.sh", name: "_lanes_inbox_rows"}
  - {kind: "file", path: "loomwright/scripts/test-automate-lanes.d/09-status-json.sh"}
  - {kind: "symbol", path: "loomwright/scripts/test-automate-lanes.sh", name: "09-status-json"}
  - {kind: "symbol", path: "loomwright/scripts/automate-lanes.sh", name: "--list"}
  - {kind: "file", path: "loomwright/scripts/fixtures/lane-status-json/list-all.golden"}
  - {kind: "file", path: "loomwright/scripts/fixtures/lane-status-json/inbox.golden"}
  - {kind: "file", path: "loomwright/scripts/fixtures/lane-status-json/resources.golden"}
  - {kind: "file", path: "loomwright/scripts/fixtures/lane-status-json/run-paused.golden"}
requires: []
lanes:
  - "loomwright/scripts/automate-lanes.d/status.sh"
  - "loomwright/scripts/automate-lanes.d/status-read.sh"
  - "loomwright/scripts/automate-lanes.sh"
  - "loomwright/scripts/test-automate-lanes.sh"
  - "loomwright/scripts/test-automate-lanes.d/09-status-json.sh"
  - "loomwright/scripts/fixtures/lane-status-json/**"
external_requires:
  - "jq >= 1.6 (already required by every lane-status reader)"

# Subtask 2
provides:
  - {kind: "file", path: "loomwright/docs/result-schemas/lane-status-json.md"}
  - {kind: "symbol", path: "loomwright/docs/result-schemas/lane-status-json.md", name: "run_status"}
  - {kind: "symbol", path: "loomwright/docs/RESULT_SCHEMAS.md", name: "result-schemas/lane-status-json.md"}
  - {kind: "symbol", path: "loomwright/docs/result-schemas/schema-versioning.md", name: "lane-status-json"}
  - {kind: "symbol", path: "loomwright/skills/automate-loop/lanes.md", name: "--list"}
  - {kind: "file", path: "changelog.d/lane-status-json-run-status.md"}
  - {kind: "file", path: "docs/evidence/lane-status-json-run-status.md"}
  - {kind: "symbol", path: "docs/evidence/lane-status-json-run-status.md", name: "Verdict: PASS for Validation 3"}
requires:
  - {from: "1", kind: "symbol", path: "loomwright/scripts/automate-lanes.d/status.sh", name: "_lanes_list"}
  - {from: "1", kind: "file", path: "loomwright/scripts/fixtures/lane-status-json/list-all.golden"}
  - {from: "1", kind: "file", path: "loomwright/scripts/fixtures/lane-status-json/inbox.golden"}
  - {from: "1", kind: "file", path: "loomwright/scripts/fixtures/lane-status-json/resources.golden"}
lanes:
  - "loomwright/docs/result-schemas/lane-status-json.md"
  - "loomwright/docs/RESULT_SCHEMAS.md"
  - "loomwright/docs/result-schemas/schema-versioning.md"
  - "loomwright/skills/automate-loop/lanes.md"
  - "changelog.d/lane-status-json-run-status.md"
  - "docs/evidence/lane-status-json-run-status.md"
external_requires: []
```

Subtask 1 notes for the worker: build goldens by running the new code on the part's fixtures and committing the normalised output (`WRITE_GOLDENS=1` seam in the part is fine, never in CI); golden filenames beyond the four in `provides` are the worker's choice (e.g. `run-running`, `run-done`, `run-unreadable`, `no-table`, `list-active`, `list-empty`, `list-text`, `resources-none`). Run `bash scripts/ci-local.sh --affected` before hand-back.

Subtask 2 notes for the worker: the schema doc's examples are copied from subtask 1's goldens (never hand-invented); `changelog.d/` fragment format per `changelog.d/README.md` — subtask 2 writes the fragment ONLY and never runs `scripts/bump-version.sh`: the fragment ships unfolded (legal per `changelog.d/README.md`; the next release bump folds it), so the `provides` entry stays on disk and `bash scripts/check-version-bump.sh` passes; the schema-versioning bullet's bold title names `lane-status-json`; the evidence file runs the real commands on this checkout (all 15 real coordinator run files are `done` at base, so `--list --json` is expected to print `[]` and `--all` to list them — record whatever the run actually prints). Run `bash scripts/ci-local.sh --affected` before hand-back.

## Parallelism Analysis

### Dependency Graph
```
Subtask 2 ──→ Subtask 1
```

### File Overlap Matrix

| Group A | Group B | Overlapping Files | Serialize? |
|---------|---------|-------------------|------------|
| Subtask 1 | Subtask 2 | none | NO (ordered by `requires` anyway) |

### Batch Plan
- **Batch 1:** Subtask 1
- **Batch 2:** Subtask 2 (after Subtask 1 — its doc examples and evidence come from subtask 1's code and goldens)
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
| Extracting `_lanes_inbox_rows` / `_lanes_run_started_at` out of `status-read.sh` changes a byte of an existing text view or `--json` value | HIGH | Move the code verbatim; AC5 — every existing lane-status test (Q10g/Q10h byte goldens, AD12, SI1, V7–V10, R group) must pass unmodified |
| `--list`'s `run_started_at` diverges from `lane-status --json`'s when a run file has no timestamped `## Progress` line (the status doc then falls back to the lanes' earliest `started_at`, which `--list` cannot compute without a lane table) | LOW | One shared helper for the Progress-line value; `--list` reports `null` in that case and the schema doc states it. Every coordinator run writes a timestamped `picked`/`skipped` line at start, so the case is a malformed file |
| The resources JSON reimplements the text view's awk split in jq and drifts from it | MEDIUM | Touched-file invariants pin the same lane-key regex and peak rule; the part asserts the JSON `peak` keys/values equal the text `peak:` line's tokens on the same fleet.log |
| `--inbox --json` / `--resources --json` with no lane table fall into the status-doc JSON branch (today `--json` wins there) | MEDIUM | Explicit no-table branches (Touched-file invariants, status.sh); goldens cover both empty cases |
| Evidence file leaks an absolute home path (public repo) | MEDIUM | Normalise `$HOME` to `~` in every pasted line (AC8) |
| `status.sh` grows toward the 500-line module threshold (303 at base, ≈ +170) | LOW | Keep helpers compact; if it would pass 500, raise it at hand-back rather than spilling into `status-read.sh` (already past the threshold) |
| `automate-loop` skill token budget (1139 tokens headroom at base) | LOW | Keep the `lanes.md` addition to one sentence (≤ 60 words); `bash scripts/ci-local.sh --affected` runs `check-token-budget.sh` |

## Configuration
- **Workers:** 1
- **Mode:** sequential
- **Estimated batches:** 2
- **Base Branch:** main
- **Split reason:** context-bound

## Handoff
```
/supervisor job: .supervisor/jobs/pending/2026-12-01-lane-status-json-run-status-list-inbox.md
```

## Outcome
- **Status:** completed_with_escalation
- **Completed:** 2026-11-30T23:05:00Z
- **PR:** https://github.com/vikashruhilgit/loomwright/pull/1066
- **Branch:** feature/lane-status-json-run-status-list-inbox
- **Files changed:** 30
- **Heal loop ran:** true
- **Heal decision:** ESCALATED
- **Heal iterations:** 3
- **Heal reason:** max_iterations_reached
- **Heal remaining issues:** 2
- **Red team advisory:** disabled
- **Until-mergeable dispatched:** false
- **Test guard:** armed
- **Summary:** lane-status gains run_status/active/park_reason on --json, a --list [--json] [--root] [--all] run list, and --json for --inbox and --resources (subtasks 8cae84a + 4b824f9: code, test part 09-status-json with goldens and an in-part mutation control, schema doc, changelog fragment, running-system evidence). Phase 4.5: 3 reviews, all PASS with no BLOCKING/HIGH, but each left 2 MEDIUM findings at the MEDIUM fix floor; fixes b41fcf2, a53483e, e119d95. Round 3's fix was not re-reviewed (iteration cap), hence ESCALATED. 3 LOW findings dismissed below the floor. Ground truth 2/2; reviewers hand-applied all pin rows (held); rules_check none; rules_audit clean; risk high (advisory).

## Not verified
- **loomwright-lanes /lanes pane and Orca status panel reading lane-status --json** — no local runtime for those consumers; keys additive only (subtask 1)
- **lane-table --json, --inbox --json and --resources --json on real run files** — this checkout has no *.lanes table; covered by goldens only (subtask 2)
- **default --list filter and a non-null park_reason on a real run** — every real coordinator run in this checkout is done (subtask 2)
- **Orca status panel consuming the new JSON** — no panel runtime exercised (subtask 2)
