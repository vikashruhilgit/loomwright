# Supervisor Job: Declare automation-profile.sh get/set as a host-callable report and action in the cockpit registry

## Environment
- **Project:** ~/studio-work/loomwright-lanes/automate-2026-12-09-005520/L16
- **CLAUDE.md:** ✓ Found (fresh)
- **Git:** clean (0 files), branch: main
- **GitHub CLI:** ✓ Authenticated
- **Blockers:** 0 | **Warnings:** 0
- **Source requirement:** .supervisor/requirements/2026-12-05-093306-capabilities-declare-host-callable-reports-and-actions.md
- **Base commit:** ed93ee3d4b7149f6b6f1999aba9efe61cbdcf293

## Feasibility

| # | Check | Verdict | Detail |
|---|-------|---------|--------|
| 1 | Tech Stack Compatibility | GO | bash 3.2 + jq scripts and a JSON registry; nothing new |
| 2 | Dependency Availability | GO | both dependencies shipped: the registry (item 190510, PR #1181) and `automation-profile.sh` (item 093304) |
| 3 | Architecture Fit | CAUTION | The registry shipped as `loomwright/docs/cockpit.json` (reports/actions/signals, published by `build-capabilities.sh`), not the `docs/host-surfaces.json` + `host-surfaces-samples/` + `answer` shape the requirement was written against. Its action-argv rules cannot express today's `set <repo_root> <key>=<value>… --by …` (a free-text placeholder may sit only at `args[1]` or right after a `--flag`, and `=` is not a plain-word character), and a report must print `json`/`jsonl` while `get` prints text lines. So `automation-profile.sh` gains a JSON `get` form and a `--key`/`--value` `set` form. |
| 4 | Scope vs Supervisor Capability | GO | 3 modify + 3 create, one worker |
| 5 | Hard Blockers | CAUTION | Needs files outside the requirement's Touches (`loomwright/docs/cockpit.json`, `loomwright/scripts/automation-profile.sh`, a new test file). Recorded under `## Scope widening` for the coordinator's re-gate |

**Overall Verdict:** CAUTION

## Task
**Goal:** Declare `automation-profile.sh get` as the cockpit report `automation-profile.get` and `automation-profile.sh set` as the cockpit action `automation-profile.set` in the registry item 190510 shipped (`loomwright/docs/cockpit.json` → `loomwright/capabilities.json`). Add the smallest script entry points the registry's own rules need to express them. The registry shape, its validation and its contract text stay unchanged.

**Problem Statement:**
The owner's host app (Loomwright Studio) needs to show and change a repo's automation profile from its owner-only route, because Studio may only call a Loomwright write that the installed plugin declares (Studio decision D53).
Currently, `automation-profile.sh` (item 093304) is declared only as a `/setup` session script (`commands.setup.runs`, `approvals`). No report or action names it, so Studio has no promised call to make.
Success looks like this: `capabilities.json` publishes both entries. `build-capabilities.sh --check` and `test-build-capabilities.sh` pass. `test-cockpit-reports.sh` runs the new report and probes the new action green.

**Requirement → registry mapping (the registry shipped in a different shape than the requirement assumed):**
- requirement `loomwright/docs/host-surfaces.json` → `loomwright/docs/cockpit.json` (`.reports[]` / `.actions[]`), the one source `build-capabilities.sh` reads (`COCKPIT="$ROOT/docs/cockpit.json"`).
- requirement `answer` (JSON output) → the report's `check: {format: "json", fields: {...}}`, which `test-cockpit-reports.sh` checks by running the report.
- requirement "the pin rule's flag" → the action's `manual_only` / `never_from_host`, which the generator holds to `host_limit_of` (never weaker).
- requirement "committed sample output under `loomwright/docs/host-surfaces-samples/`" → kept literally, as `loomwright/docs/host-surfaces-samples/automation-profile.get.json`. A test compares it with the live output on a fixture, so it cannot drift.

## Acceptance Criteria
- [ ] AC1 — Given a checkout whose origin resolves to `owner/repo`, when `bash loomwright/scripts/automation-profile.sh get --json` runs with that checkout as cwd, then it exits 0 and prints exactly ONE JSON object: `{"schema_version": 1, "repo": "<slug>"|null, "advisory": "<the one advisory line>"|null, "keys": {"<key>": {"value": <typed JSON value>, "source": "profile"|"default", "not_yet_read": true|false}, …}}`. It has one entry per key in `AP_KEYS` order, typed values (number for `required_reviews`, boolean for `trust_unprotected`/`auto_gates`, array for the two check lists, string for the enums), and the same fail-toward-default rule and advisory text as the text `get`. An optional trailing `<repo_root>` (`get --json <repo_root>`) is accepted. It never writes anything. With jq unusable it prints the constant object `{"schema_version":1,"error":"jq unavailable"}` and exits 0. The existing `get <repo_root> [<key> [--value]]` output is byte-identical to before.
- [ ] AC2 — Given `set` whose first argument after the subcommand begins with `-`, when it runs, then the repo root is the cwd (`.`). `--key <key> --value <value>` is accepted as one pair, validated by the same `ap_value_json` path and refused with the same `automation_profile_refused <key> — …` line (exit 1, nothing written) as `<key>=<value>` for an unknown key, an invalid value or a key given twice. A `--value` with no preceding `--key`, a second `--key` before its `--value`, or a dangling `--key` is a usage error (exit 2). The existing `set <repo_root> <key>=<value>… --by …` form behaves byte-identically. The header's SUBCOMMANDS block and the `usage_die` line document both new forms.
- [ ] AC3 — Given `loomwright/docs/cockpit.json`, when it is read, then `.reports[]` holds `{"name": "automation-profile.get", "script": "scripts/automation-profile.sh", "args": ["get", "--json"], "schema_version": 1, "host_mode_safe": true, "scope": "checkout", "check": {"format": "json", "fields": {…}}}`, whose `check.fields` covers at least `/schema_version` number, `/repo` string|null, `/advisory` string|null, `/keys/merge/value` string, `/keys/merge/source` string, `/keys/required_reviews/value` number, `/keys/trust_unprotected/value` boolean and `/keys/ignore_checks/value` array.
- [ ] AC4 — Given `loomwright/docs/cockpit.json`, when it is read, then `.actions[]` holds `{"name": "automation-profile.set", "command": "setup", "report": null, "script": "scripts/automation-profile.sh", "args": ["set", "--key", "<key>", "--value", "<value>", "--by", "studio"], "effect": "local-write", "manual_only": true, "never_from_host": false, "needs_input": ["key", "value"], "refuses": "<one line>"}`. `refuses` names what `set` itself refuses: an unknown key, an invalid value, a key given twice, a repo with no owner/repo origin, an unavailable or malformed store, and a held writer lock (exit 1, one `automation_profile_refused` line, nothing written). `--by` is the literal `studio`, so every host call is logged `by studio`.
- [ ] AC5 — Given the registry's existing rules, when the `merge: auto` question is settled, then no new rule, field or validation is added. `host_limit_of` returns `null` for `[scripts/automation-profile.sh, set, --key, <key>, --value, <value>, --by, studio]`, because no HOST LIMITS line pins the script. `effect: local-write` does not force `manual_only`. The action therefore declares `manual_only: true`, which the existing rule allows (an action may be stricter, `docs/CAPABILITIES_CONTRACT.md` §"Cockpit"). The reason: a profile `merge: auto` raises `/automate`'s mode to auto-merge, and `trust_unprotected: true` widens gate condition 4, the same reach as the `--auto-merge` flag, which HOST LIMITS pins `never_from_host`. So a host may change `merge` to `auto` only as an owner-clicked manual action. Then a committed evidence file `docs/evidence/cockpit-automation-profile-merge-auto.md` records this outcome: the `host_limit_of` result, the `effect`, the declared `manual_only` value, and the rejected alternative (`manual_only: false`). The PR body links to it.
- [ ] AC6 — Given the two entries, when `bash loomwright/scripts/build-capabilities.sh` runs, then `loomwright/capabilities.json` publishes both (minus the source-only `check` / `command` keys), and `bash loomwright/scripts/build-capabilities.sh --check` passes on the committed file.
- [ ] AC7 — Given the change, when `git diff` is read, then `build-capabilities.sh`, `test-build-capabilities.sh`, `docs/CAPABILITIES_CONTRACT.md` and the HOST LIMITS table are untouched, and `capabilities.json`'s `contract_schema_version` stays `1`.
- [ ] AC8 — Given a fixture checkout with origin `<placeholder-origin-url>` and an empty profile store (`LOOMWRIGHT_AUTOMATION_PROFILE_DIR`), when `get --json` runs, then its output equals (`jq -S`) the committed `loomwright/docs/host-surfaces-samples/automation-profile.get.json`.
- [ ] AC9 — Given the new self-test `loomwright/scripts/test-automation-profile-host.sh`, when it runs, then it covers AC1 (shape, types, key order, advisory carried on a malformed store, no write, text `get` unchanged), AC2 (pair accepted and stored, the three refusals byte-identical, the three usage errors exit 2, an existing `key=value` set unchanged, the log line ends `by studio`), AC4/AC5 (the cockpit and `capabilities.json` entries present, `--by studio`, `manual_only: true`) and AC8. It also includes a mutation control in the style of `test-automation-profile.sh`'s (`awk "$prog" "$SCRIPT"`) proving at least one pin turns red. `bash loomwright/scripts/test-automation-profile.sh`, `bash loomwright/scripts/test-build-capabilities.sh` and `bash loomwright/scripts/test-cockpit-reports.sh` pass. In the last, the new report passes its R/V/F/H legs, and the new action's A leg passes: its bogus `<key>` is refused with an `automation_profile_refused` line, exit 1, not 2.
- [ ] AC10 — Given the release convention, when the branch is read, then it carries `changelog.d/host-surfaces-automation-profile.md` and never hand-edits a version file (`bash scripts/check-version-bump.sh` passes). `bash scripts/ci-local.sh --affected` passes.

## Scope widening
- loomwright/docs/cockpit.json
- loomwright/scripts/automation-profile.sh
- loomwright/scripts/test-automation-profile-host.sh
- docs/evidence/cockpit-automation-profile-merge-auto.md
- accepted: LP-SCOPE 2026-12-14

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
| profile script | `loomwright/scripts/automation-profile.sh` (482 — the ONE reader/writer of the profile; the JSON `get` and the flag-form `set` are two more entry points of that same authority, so they are appended here, not split out) | — | HIGH |
| registry | `loomwright/docs/cockpit.json` (1067 — the registry's one source; two entries appended to its existing `reports` / `actions` arrays), `loomwright/capabilities.json` (2477 — generated by `build-capabilities.sh`, never hand-edited) | `loomwright/docs/host-surfaces-samples/automation-profile.get.json` | HIGH |
| tests | — | `loomwright/scripts/test-automation-profile-host.sh` (new home: `test-automation-profile.sh` is at 512 lines, past the 500 threshold) | HIGH |
| evidence + release | — | `docs/evidence/cockpit-automation-profile-merge-auto.md`, `changelog.d/host-surfaces-automation-profile.md` | HIGH |

> **Validator-owned surfaces:** `build-capabilities.sh --check` (the generated `capabilities.json` must equal a fresh build), `test-cockpit-reports.sh` (runs every declared report and probes every declared action) and `check-doc-currency.sh` (scans `docs/`). `loomwright/capabilities.json` is in the map for that reason.

**Total estimated files:** 3 modify + 4 create

## Touched-file invariants

> Grounded at base `ed93ee3d4b7149f6b6f1999aba9efe61cbdcf293`. Every worker re-checks the entries for the files in its lanes before hand-back.

- **`loomwright/scripts/automation-profile.sh`** — keep: the fail-toward-safe read (`FAIL TOWARD SAFE: when the store file is malformed`) and a JSON `get` that never writes and always exits 0; set's validate-before-touch rule (`Every argument is validated before anything is read or written`) and its single refusal shape (`refuse() { printf 'automation_profile_refused %s — %s\n' "$1" "$2" >&2; exit 1; }`), so a `--key`/`--value` refusal is exit 1, never 2; usage errors stay `usage_die` (exit 2); the `--by` closed set (`case "$by" in setup|studio|owner) ;;`); the repo-relative-file ban (`A repo-relative file (`.supervisor/config.json` or any other) is NEVER read for a profile key`). reuse: `ap_resolve` / `ap_value` / `AP_JQ_DEFS` / `ap_value_json` / `one_line` / `jq_works` (never a second key list: iterate `AP_KEYS`); build JSON with `jq --arg`/`--argjson`, never shell-templated. mirror: the callers' text forms stay byte-identical — `automate-helpers.sh` (`automation-profile.sh get <root> <key> --value`), `automate-next-step.sh` (`ns_profile() { bash "$HERE/automation-profile.sh" get "${ROOT:-.}" "$1" --value`) and `setup-status.sh` (`ss_run automation-profile.sh get "$ROOT"`). fired by: `/setup automate`, the merge gate, the driver, `setup-status.sh`, and now a host via the cockpit. pinned by: `loomwright/scripts/test-automation-profile.sh` (`c_get_lines`, `c_set_refusals`), `test-automate-next-step.d/23-automation-profile.sh`, `test-automate-helpers.d/22-required-reviews.sh`, `test-setup-status.sh`.
- **`loomwright/docs/cockpit.json`** — keep: the top-level key set (`isin(["_about", "reports", "actions", "signals", "commands", "approvals"])` in `build-capabilities.sh`); the report key set (`["name", "script", "args", "schema_version", "host_mode_safe", "scope", "check"]`) and the action key set (`["name", "command", "report", "script", "args", "effect", "manual_only", "never_from_host", "needs_input", "refuses"]`); the plain-word token rule (`\\A-{0,2}[A-Za-z0-9][A-Za-z0-9_.-]*\\z`); the free-text-placeholder-after-a-`--flag` rule (`free-text placeholder must follow a value-taking flag`), which needs `--key` and `--value` to appear as whole tokens in the script's text; `args[0]` a `case` label of the script (`set) cmd_set "$@" ;;`); the approval exemption (`"except": [` … `"get",` … `"warn"`) left unchanged, so `get` stays read-only-exempt and `set` stays carded. mirror: `loomwright/capabilities.json` is its published copy minus `check` / `command`. pinned by: `test-build-capabilities.sh` (`(CK) reports / actions / signals == docs/cockpit.json minus check / command`) and `test-cockpit-reports.sh` (`A  $name: declared args accepted; bogus target refused`).
- **`loomwright/capabilities.json`** — keep: generated only (`bash loomwright/scripts/build-capabilities.sh`, never hand-edited); `"contract_schema_version": 1`. pinned by: `build-capabilities.sh --check`.

## Closed enumerations touched

> Sibling grep at base `ed93ee3d`: `git grep -n 'automate-release' -- . ':!CHANGELOG.md' ':!.supervisor'` → 2 hits in 2 files.

- **`automation-profile.get` / `automation-profile.set`** (sibling: `automate-release`) — must be named in:
  - `loomwright/docs/cockpit.json` — the registry's `reports` / `actions` arrays (`"name": "automate-release"`) — extend.
  - `loomwright/capabilities.json` — its generated `reports` / `actions` (`"name": "automate-release"`) — extend (by regeneration).

## Pin mutations

| Pin | Mutation (one line, applied to the code the pin protects) |
|-----|-------------------------------------------------------------|
| `loomwright/scripts/test-automation-profile-host.sh` — the sample equals the live `get --json` (AC8) | flip `merge|cleanup) printf 'ask' ;;` → `merge|cleanup) printf 'never' ;;` in `loomwright/scripts/automation-profile.sh` |
| `loomwright/scripts/test-automation-profile-host.sh` — the action's `--by` is `studio` (AC4) | flip `"studio"` → `"owner"` in `loomwright/docs/cockpit.json` |
| `loomwright/scripts/test-automation-profile-host.sh` — the action is `manual_only: true` (AC5) | in `loomwright/docs/cockpit.json`, set the `automation-profile.set` entry's `"manual_only": true` to `false` |
| `loomwright/scripts/test-automation-profile-host.sh` — `get --json` prints one JSON object (AC1) | in `loomwright/scripts/automation-profile.sh`, delete the line in `cmd_get` that dispatches the `--json` form |
| `loomwright/scripts/test-automation-profile-host.sh` — a bad `--key` is refused exit 1 (AC2) | in `loomwright/scripts/automation-profile.sh`, delete the `ap_is_key` check the `--key` pair goes through |

## Subtask Structure

| # | Title | Acceptance Criteria Subset | Est. Files (modify/create) | Skills | Status |
|---|-------|---------------------------|---------------------------|--------|--------|
| 1 | JSON get + flag-form set, declared in the cockpit, with self-test, sample, evidence and fragment | all | 3 modify, 4 create | `skills/unit-testing/SKILL.md`, `skills/error-handling/SKILL.md` | LAUNCHABLE |

### Subtask Contracts

```yaml
# Subtask 1
provides:
  - {kind: "symbol", path: "loomwright/scripts/automation-profile.sh", name: "--key"}
  - {kind: "symbol", path: "loomwright/scripts/automation-profile.sh", name: "--json"}
  - {kind: "symbol", path: "loomwright/docs/cockpit.json", name: "automation-profile.get"}
  - {kind: "symbol", path: "loomwright/docs/cockpit.json", name: "automation-profile.set"}
  - {kind: "symbol", path: "loomwright/capabilities.json", name: "automation-profile.set"}
  - {kind: "file", path: "loomwright/docs/host-surfaces-samples/automation-profile.get.json"}
  - {kind: "file", path: "loomwright/scripts/test-automation-profile-host.sh"}
  - {kind: "file", path: "docs/evidence/cockpit-automation-profile-merge-auto.md"}
  - {kind: "file", path: "changelog.d/host-surfaces-automation-profile.md"}
requires: []
lanes:
  - "loomwright/scripts/automation-profile.sh"
  - "loomwright/scripts/test-automation-profile-host.sh"
  - "loomwright/docs/cockpit.json"
  - "loomwright/capabilities.json"
  - "loomwright/docs/host-surfaces-samples/**"
  - "docs/evidence/cockpit-automation-profile-merge-auto.md"
  - "changelog.d/host-surfaces-automation-profile.md"
external_requires: []
```

## Context Pack

### Pack 1
- check: bash loomwright/scripts/test-automation-profile-host.sh && bash loomwright/scripts/test-cockpit-reports.sh && bash loomwright/scripts/build-capabilities.sh --check
- loomwright/scripts/automation-profile.sh:36-66 — SUBCOMMANDS header: the get/set contract to extend
- loomwright/scripts/automation-profile.sh:91-140 — usage_die, AP_JQ_DEFS, ap_default, jq_works, one_line
- loomwright/scripts/automation-profile.sh:201-270 — ap_resolve / ap_value / ap_line / cmd_get
- loomwright/scripts/automation-profile.sh:272-320 — refuse, ap_value_json, cmd_set's argument loop
- loomwright/scripts/automation-profile.sh:474-482 — top-level dispatch
- loomwright/docs/cockpit.json:160-215 — the actions array (janitor-act, automate-hold, automate-release shapes)
- loomwright/scripts/build-capabilities.sh:940-1001 — report and action validation rules
- loomwright/scripts/build-capabilities.sh:1030-1060 — ck_argv_check: args[0] case label, --flag whole-token check
- loomwright/scripts/test-cockpit-reports.sh:155-190 — the action probe (bogus target must be `refused`, never exit 2)
- loomwright/scripts/test-automation-profile.sh:1-125 — fixture style, `ap()` seam, HOME relocation, mutation-control pattern
- loomwright/docs/CAPABILITIES_CONTRACT.md:44-66 — the Cockpit contract (read-only for this item)

## Parallelism Analysis

single-agent (no fan-out)

### Batch Plan
- **Recommended workers:** 1

## Skill References

| Subtask | Skills |
|---------|--------|
| 1 | `skills/unit-testing/SKILL.md`, `skills/error-handling/SKILL.md` |

## Risk Assessment

| Risk | Impact | Mitigation |
|------|--------|------------|
| Feasibility (Phase 2.5): the requirement names `docs/host-surfaces.json`, `host-surfaces-samples/` and an `answer` field from 190510's draft; the shipped registry is `docs/cockpit.json` with `check` | MEDIUM | `## Task`'s mapping table; every AC names the shipped surface; the sample is kept and pinned against live output so it cannot drift |
| Feasibility (Phase 2.5): the registry's argv rules cannot express today's `set <root> k=v` or a text `get`, so the item edits `automation-profile.sh` outside its Touches | HIGH | Additive forms only (`get --json`, `set --key/--value` with cwd root); the existing forms are pinned byte-identical by `test-automation-profile.sh` and the three caller suites; recorded under `## Scope widening` for the coordinator |
| A host-settable `merge: auto` / `trust_unprotected: true` reaches what the `never_from_host` `--auto-merge` pin guards | HIGH | `manual_only: true` (allowed-stricter under the existing rule, no new rule); outcome and rejected alternative recorded in the evidence file (AC5) |
| `test-cockpit-reports.sh` probes the action with `cockpit test value` for both placeholders; a `--key` parsed as a usage error would fail leg A | MEDIUM | AC2: a bad key or value from `--key` goes through `refuse` (exit 1); only pair-shape errors are usage errors |
| `get --json` runs under `test-cockpit-reports.sh`'s hermetic env (`HERMETIC_TEST_ENV=1`), where the store may be unavailable | LOW | The output is still one JSON object with `advisory` set and no top-level `error`; `check.fields` types allow `string|null` for `repo` / `advisory` |
| Prior churn (postmortem ledger): `capabilities.json` (35), `cockpit.json` (3), `automation-profile.sh` (1); recurring self_heal_churn / drain_churn, a self_heal_miss recurred | HIGH | Regenerate `capabilities.json` only with the script and run `--check`, `test-build-capabilities.sh` and `test-cockpit-reports.sh` before hand-back; never hand-edit the generated file |
| The JSON builder takes a store value (a check name) into output | MEDIUM | Build with `jq --arg/--argjson` (lesson a7e4fb1c); test a check name holding a quote, a backslash and a non-ASCII character |

## Configuration
- **Workers:** 1
- **Mode:** single-agent
- **Estimated batches:** 1
- **Base Branch:** main

## Handoff
```
/supervisor job: .supervisor/jobs/pending/2026-12-14-cockpit-declares-automation-profile.md
```

## Outcome
- **Status:** completed
- **Completed:** 2026-12-14T05:55:00Z
- **PR:** https://github.com/vikashruhilgit/loomwright/pull/1193
- **Branch:** feature/cockpit-declares-automation-profile
- **Files changed:** 7
- **Heal loop ran:** true
- **Heal decision:** PASS
- **Heal iterations:** 0
- **Red team advisory:** disabled
- **Until-mergeable dispatched:** false
- **Test guard:** armed
- **Summary:** automation-profile.sh gained `get --json` and the cwd-rooted `set --key/--value` form; cockpit.json declares report automation-profile.get and the manual_only action automation-profile.set (`--by studio`); capabilities.json regenerated; pinned sample, host self-test, merge-auto evidence and changelog fragment added. Phase 4.5 review PASS first round (2 LOW findings dismissed: 1 pre_existing, 1 nit); ground truth 2/2.

## Not verified
- **Loomwright Studio calling automation-profile.get / automation-profile.set** — no host runtime here; covered only by test-cockpit-reports.sh R/V/F/H/A legs and the host self-test (subtask 1)
