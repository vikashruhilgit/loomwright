# Supervisor Job: Host limits in `commands[]`, from one entry-point pin rule

## Environment
- **Project:** L8 (loomwright-lanes lane clone of `loomwright`)
- **CLAUDE.md:** ✓ Found (fresh)
- **Git:** clean (0 files), branch: main
- **GitHub CLI:** ✓ Authenticated
- **Blockers:** 0 | **Warnings:** 0
- **Source requirement:** .supervisor/requirements/2026-12-03-190512-host-limits-from-one-entry-point-pin-rule.md
- **Base commit:** 74679da721506f8efc50bc9e560541378b83e0e0

## Feasibility

| # | Check | Verdict | Detail |
|---|-------|---------|--------|
| 1 | Tech Stack Compatibility | GO | bash 3.2 + jq generator, exactly the stack `build-capabilities.sh` already uses |
| 2 | Dependency Availability | GO | no new dependency; jq is already the generator's tool |
| 3 | Architecture Fit | GO | `capabilities.json` is generated, never hand-edited; the rule lives in its one generator |
| 4 | Scope vs Supervisor Capability | GO | 5 files, one coherent change; single-agent default |
| 5 | Hard Blockers | GO | dependency story (command detail, PR #1129) is merged: every command already declares `flags`/`subcommands` |

**Overall Verdict:** GO

## Task
**Goal:** Add ONE host-limit pin rule to `build-capabilities.sh` and publish `commands[].host_limit` + `commands[].host_limits` from it, documented in `CAPABILITIES_CONTRACT.md`, at `contract_schema_version` 1.

**Problem Statement:**
A host app (Loomwright Studio) drawing an action area with Manual / Ask / Auto modes needs to know, from published data, whether it may offer a command as a button at all, and which of its flags or subcommands it may never offer.
Currently, `commands[]` publishes `effect`, `exclusive`, `flags`, `subcommands` but nothing that says "never from a host" — so a host can build a button that runs `/automate` (which executes the merge gate in every mode, bare and `--resume` included) or `/janitor` (which can break the run lock). Token-level pins in closed PR #1079 were bypassed every review round (`/automate --resume` without `--auto-merge`; `run-lock.sh release` without `--force-unlock`).
Success looks like: one rule over **entry points** (allowlists for read-only use, never denylists of dangerous tokens), read by `commands[]`, so `/automate` reads `host_limit: never_from_host` with `--auto-merge` and `--merge-parked` in `host_limits`, and the next story's reports/actions/signals can read the same rule.

## Design decisions
- decision: where the ONE pin rule lives so every host surface reads the same definition (T4 — a mechanism several surfaces share)
  chosen: a single named rule table + one jq `def` inside `loomwright/scripts/build-capabilities.sh` (the generator every published surface already passes through), named once and reused by every jq program in the file, plus a read-only `--host-limit <token>…` probe mode that evaluates the same def
  rejected: a new `entry_points` key in `docs/cockpit.json` — outside the requirement's Touches (blast radius: no) and would make the rule data a host-editable source the cockpit validator must also own
  rejected: a new standalone script/module (e.g. `scripts/host-limit-rule.sh`) — outside Touches, and a second file the generator must source (blast radius: no; test cost: partial — needs its own test registration)
  evidence: `build-capabilities.sh` already keeps single-authority definitions in-file (`eff_rank CLASS — the ONE enum check`, `ROOT_VAR='CLAUDE_PLUGIN_ROOT'   # the one place the generator names the install-root variable`); every cockpit section is published by jq programs in this same file
  revisit when: a surface outside `build-capabilities.sh` (a runtime hook or a Studio-side reader) must evaluate the rule itself — then extract the table to a shared data file
  status: confirmed

## Acceptance Criteria

**One pin rule over entry points**
- [ ] AC1 — Given `loomwright/scripts/build-capabilities.sh`, when it is read, then exactly ONE rule — the rule table named once as the shell variable `HOST_LIMIT_RULE` and the one jq `def host_limit_of` that evaluates it — maps an invocation (a token list) to its required host limit, with order `never_from_host` ⊃ `manual_only` ⊃ `null` (the strictest match wins), and every place in the generator that publishes a host limit (`commands[]` now) calls that def — no surface restates its own token list.
- [ ] AC1b — Given `bash loomwright/scripts/test-build-capabilities.sh` (CI), when its rule-form check runs against the REAL plugin tree, then it fails with one `FAIL (HF) <reason>` line when a pinned command (`/automate`, `/janitor`) has no `commands/<name>.md`; a pinned script basename is not a file under `scripts/`; a pinned subcommand word (`gate-eval`) or a `run-lock.sh` allowlist word (`status`, `liveness`, `probe`) is not a `case` label of its script (the same grep idiom as the generator's `approvals.except` check, `is not a case label of scripts/$s`); or a pinned flag (`--auto-merge`, `--merge-parked`) is declared by no command's `flags`. The check lives in the test, NOT in generation: `scripts/test-bump-version.sh`'s `make_caps_fixture` runs the real generator on a minimal plugin tree with none of the pinned entry points, so a generation-time form check would break it (and that file is outside this item's Touches). The check reads the rule table through `bash loomwright/scripts/build-capabilities.sh --host-limit-rule` (prints `HOST_LIMIT_RULE` as one JSON value, exit 0, writes nothing, runs no generation) and is a function taking (generator, plugin root), so a mutant table can be checked.
- [ ] AC2 — Given the rule, when an invocation is evaluated, then it pins **entry points**, using read-only **allowlists** rather than denylists:
  - `/automate` as a whole ⇒ `never_from_host` (bare, `--resume`, any flag);
  - `/janitor` as a whole ⇒ `manual_only`;
  - `run-lock.sh` with any first argument other than `status`, `liveness`, `probe` (bare included) ⇒ `manual_only` — so `run-lock.sh release` without `--force-unlock` is limited;
  - `guard-backstop.sh` and `guard-arm.sh` (any arguments) ⇒ `manual_only`;
  - `automate-next-step.sh`, `gate-eval`, `--merge-parked`, `--auto-merge` (also in `--flag=value` form) ⇒ `never_from_host`;
  - a script is matched by its basename whatever path prefix precedes it (`scripts/…`, `${CLAUDE_PLUGIN_ROOT}/scripts/…`);
  - matching is case-insensitive (`/AUTOMATE`, `RUN-LOCK.SH Release`, `--Auto-Merge` are limited; `run-lock.sh STATUS` is not);
  - `/autonomous` and `/supervisor` evaluate to `null` (they never merge; they stay `exclusive`).
- [ ] AC3 — Given `bash loomwright/scripts/build-capabilities.sh --host-limit <token>…`, when run, then it prints exactly one line (`never_from_host`, `manual_only` or `null`) from the same def, exits 0, writes no file and runs no generation; `--host-limit` with zero tokens is a usage error (exit 2); the usage line and the header's usage/exit comment name the new modes (`--host-limit`, `--host-limit-rule`), and an unknown argument still exits 2. A normal generation run on a plugin root that holds none of the pinned entry points (the `make_caps_fixture` tree) still succeeds byte-for-byte as before apart from the two new `commands[]` fields.
- [ ] AC4 — Given generation, when `commands[]` is published, then every entry carries `host_limit` (`never_from_host | manual_only | null`, the rule applied to `/<name>`) and `host_limits` (an object `{token: limit}` with one key per declared flag or subcommand the rule pins on its own, sorted keys, `{}` when none) — so `/automate` reads `host_limit: "never_from_host"` and `host_limits: {"--auto-merge": "never_from_host", "--merge-parked": "never_from_host"}`, `/janitor` reads `host_limit: "manual_only"`, and `/autonomous` / `/supervisor` read `host_limit: null`.
- [ ] AC5 — Given `bash loomwright/scripts/test-build-capabilities.sh`, when run, then a new host-limit leg (in the `main` pool group) passes, carrying for **each pinned entry point** (including `/automate --resume`, bare `/automate`, `run-lock.sh release` without `--force-unlock`, and case variants) a mutant shown (a) limited by the post-change rule, (b) **accepted** (`null`) by a scratch copy of the generator with that one rule entry deleted — so each pin is load-bearing — and (c) the pre-change generator the (CD) leg already reads from git (its existing `old_gen`, BASE `1166b077`, reused — no second base) publishes no `host_limit` on `/automate` / `/janitor` (skipped with the existing `note:` when that base is absent); plus negative controls (`run-lock.sh status|liveness|probe`, `/autonomous`, `/supervisor` ⇒ `null`), the path-prefix (`${CLAUDE_PLUGIN_ROOT}/scripts/run-lock.sh release`) and `--auto-merge=1` forms, `/janitor` ⇒ `manual_only`, the probe's zero-token exit 2 and both probes' no-write property, one mutant per AC1b form rule (a scratch generator copy whose table names a missing command, a missing script, a non-label word, an undeclared flag) reported by the form-check function with that rule's reason while the real table passes, the (S) per-command predicate extended to type-check `host_limit` / `host_limits`, and a sync check that every entry point in the rule table is named in `CAPABILITIES_CONTRACT.md`.

**Contract**
- [ ] AC6 — Given `loomwright/docs/CAPABILITIES_CONTRACT.md`, when read, then the `commands[]` table documents `host_limit` and `host_limits`; a paragraph states that a host never offers a `never_from_host` command/flag as a button and only shows a `manual_only` one for the owner to run, lists the pinned entry points, and states the honest limits (classification is a hand reading checked for form; a new script or command that reaches a pinned entry point must be added to the rule).
- [ ] AC7 — Given the contract, when read, then `contract_schema_version` stays `1` (`CONTRACT_SCHEMA_VERSION=1` unchanged), both fields are additive, and the `## Compatibility policy` paragraph lists them.

**Release surfaces**
- [ ] AC8 — Given the change, when `bash loomwright/scripts/build-capabilities.sh` is run, then the committed `loomwright/capabilities.json` is regenerated (never hand-edited) and `bash loomwright/scripts/build-capabilities.sh --check` exits 0; a `changelog.d/capabilities-host-limits.md` fragment describes the change (lane PR: fragment only, no version bump); `bash scripts/ci-local.sh --affected` is green.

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

> How this brief honors them: the contract doc's list of pinned entry points is a restatement the requirement asks for, so AC5 adds a sync check (every rule entry named in the doc) and the doc names no count of entries.

## Executable Acceptance
- corpus-task: doc-currency-green
- corpus-task: version-consistent

### File Impact Map

| Group | Files to Modify (lines at base) | Files to Create | Confidence |
|-------|----------------|-----------------|------------|
| generator | `loomwright/scripts/build-capabilities.sh` (1028 — the single generator every published surface passes through, so the rule's one home; appended beside `eff_rank`) | — | HIGH |
| tests | `loomwright/scripts/test-build-capabilities.sh` (778 — the generator's one self-test, which already holds every contract pin and the BASE old-generator pattern; new leg in pool group `main`) | — | HIGH |
| contract | `loomwright/docs/CAPABILITIES_CONTRACT.md` (156), `loomwright/capabilities.json` (2382 — generated, never hand-edited) | — | HIGH |
| release | — | `changelog.d/capabilities-host-limits.md` | HIGH |

**Module layout:** new responsibilities — (1) the pin rule + probe mode → `build-capabilities.sh` (reason above; the jq `def` is the shared home the next story's cockpit programs reuse); (2) the host-limit tests → `test-build-capabilities.sh` (reason above). No helper is copied by 2+ siblings. `test-build-capabilities.2.sh` / `.3.sh` are 5-line pool entries and are not modified.

> **Validator-owned surfaces:** `build-capabilities.sh --check` (staleness gate) owns `loomwright/capabilities.json` — in the map. `check-doc-currency.sh` scans docs; this change adds no count/version claim.

## Touched-file invariants

> Grounded at base `74679da721506f8efc50bc9e560541378b83e0e0`. Every worker re-checks the entries for the files in its lanes before hand-back.

- **`loomwright/scripts/build-capabilities.sh`** — keep: the exit contract `exit: 0 ok · 1 stale (--check) or a fail-CLOSED source inconsistency · 2 usage` (the probe exits 0; a bad argument still 2); `--check NEVER writes any file` (the probe writes nothing either); `CONTRACT_SCHEMA_VERSION=1` unchanged; determinism (sorted keys via `jq -n -S`, sorted lists, no timestamps); `Bash 3.2 / BSD-safe` (no GNU flags, no `${var,,}` lowercase — use `tr` or jq `ascii_downcase`). reuse: the single-authority idiom of `eff_rank CLASS — the ONE enum check` — the rule is named once and every jq program reads the same def (pass it as a shell variable prefix, as the test does with `S_CMD_DEF=`). mirror: the usage string `(usage: [--root DIR] [--out FILE] [--check])` must name the new mode, and the header usage comment with it. pinned by: `loomwright/scripts/test-build-capabilities.sh` (`ok "(Z) unknown argument: exit 2"`, the (S) predicate `S_CMD_DEF=`) AND `scripts/test-bump-version.sh` (`# make_caps_fixture <dir> — make_fixture + a minimal plugin tree, the real generator, and a current contract.` — copies the real generator into a one-command tree and requires plain generation to exit 0 there; so generation must add NO fail-closed check that needs the pinned entry points to exist; that file is NOT modified).
- **`loomwright/scripts/test-build-capabilities.sh`** — keep: the pool-group split `BC_GROUPS="1=main 2=ck-a 3=ck-b"` (new leg inside `if pg_want main`, never a new group, so `.2.sh`/`.3.sh` stay untouched); the BASE pre-change-generator pattern (`old_gen=""`, skipped with a `note:` when the commit is absent) — reuse that same `old_gen`, do not invent a second; the (CD) leg's exact-equality pin `want_probe='{"approval_steps":[]` must be extended on purpose with `"host_limit":null,"host_limits":{}` (adding the fields to every entry turns it red otherwise); the header's leg list `(D)…(Z)` gains the new leg's letter and description. reuse: `ok`/`no` reporters and `fixture_copy`.
- **`loomwright/docs/CAPABILITIES_CONTRACT.md`** — keep: `## Compatibility policy` structure (one bullet per additive field group); the `**Honest limit:**` paragraph convention per section; counts never restated (`Counts are not restated here`).
- **`loomwright/capabilities.json`** — keep: generated output only; `"contract_schema_version": 1`; regenerate with the generator, never edit.

## Closed enumerations touched

> Sibling grep at base `74679da7`: `grep -rnF 'never_from_host' --exclude=CHANGELOG.md --exclude-dir=.git --exclude-dir=.supervisor .` → 10 hits in 5 files.

- **`host_limit` values `never_from_host` / `manual_only` / `null`** (sibling: the `actions[]` booleans `never_from_host` / `manual_only`) — must be named in:
  - `loomwright/scripts/test-build-capabilities.sh` — the per-command (S) predicate `S_CMD=` (closed per-field type check) — extend with `host_limit` enum + `host_limits` object check.
  - `loomwright/docs/CAPABILITIES_CONTRACT.md` — the `### \`commands[]\`` field table — extend with both rows.
  - `loomwright/scripts/build-capabilities.sh` — actions key set `keys_ok($w; ["name", "command", "report", "script", "args", "effect", "manual_only", "never_from_host", …` and the boolean check — no change: that is the cockpit `actions[]` source key set (booleans), owned by the next story, which will read this rule.
  - `loomwright/docs/cockpit.json` (3 action entries) and `loomwright/capabilities.json` (3 published actions) — no change: action booleans, next story.
  - `loomwright/docs/CAPABILITIES_CONTRACT.md` `actions[]` bullet — no change: describes the action booleans.
  - `scripts/test-bump-version.sh` — an `actions[]` fixture literal — no change: action booleans, not a `commands[]` list.

## Pin mutations

| Pin | Mutation (one line, applied to the code the pin protects) |
|-----|-------------------------------------------------------------|
| `loomwright/scripts/test-build-capabilities.sh` — host-limit leg, bare `/automate` ⇒ `never_from_host` | delete the `/automate` entry of the rule table in `loomwright/scripts/build-capabilities.sh` |
| `loomwright/scripts/test-build-capabilities.sh` — host-limit leg, `run-lock.sh release` ⇒ `manual_only` | add `release` to the `run-lock.sh` read-only allowlist in `loomwright/scripts/build-capabilities.sh` |
| `loomwright/scripts/test-build-capabilities.sh` — host-limit leg, case variants | delete the lower-casing step of the rule def in `loomwright/scripts/build-capabilities.sh` |
| `loomwright/scripts/test-build-capabilities.sh` — `/automate` `host_limits` lists `--auto-merge`, `--merge-parked` | delete the `--merge-parked` entry of the rule table in `loomwright/scripts/build-capabilities.sh` |
| `loomwright/scripts/test-build-capabilities.sh` — contract-doc sync check | delete the pinned-entry-point list line naming `guard-arm.sh` in `loomwright/docs/CAPABILITIES_CONTRACT.md` |
| `loomwright/scripts/test-build-capabilities.sh` — path-prefix form `${CLAUDE_PLUGIN_ROOT}/scripts/run-lock.sh release` ⇒ `manual_only` | delete the basename strip in `host_limit_of` in `loomwright/scripts/build-capabilities.sh` |
| `loomwright/scripts/test-build-capabilities.sh` — `--auto-merge=1` ⇒ `never_from_host` | delete the `=value` split in `host_limit_of` in `loomwright/scripts/build-capabilities.sh` |
| `loomwright/scripts/test-build-capabilities.sh` — `/janitor` ⇒ `manual_only` | delete the `/janitor` entry of `HOST_LIMIT_RULE` in `loomwright/scripts/build-capabilities.sh` |
| `loomwright/scripts/test-build-capabilities.sh` — (S) predicate on `host_limit` / `host_limits` | publish `host_limit` as the string `"none"` instead of `null` in `loomwright/scripts/build-capabilities.sh` |
| `loomwright/scripts/test-build-capabilities.sh` — probe writes nothing and runs no generation | make the `--host-limit` branch fall through to generation in `loomwright/scripts/build-capabilities.sh` |
| `loomwright/scripts/test-build-capabilities.sh` — probe zero tokens ⇒ exit 2 | make `--host-limit` with no tokens print `null` and exit 0 in `loomwright/scripts/build-capabilities.sh` |
| `loomwright/scripts/test-build-capabilities.sh` — AC1b form check, stale `gate-eval` label | flip `gate-eval` → `gate-evalx` in the `HOST_LIMIT_RULE` table of a scratch copy of `loomwright/scripts/build-capabilities.sh` (the form check must report it) |
| `loomwright/scripts/test-build-capabilities.sh` — AC1b form check, missing command | flip `/janitor` → `/janitorx` in the `HOST_LIMIT_RULE` table of a scratch generator copy |
| `loomwright/scripts/test-build-capabilities.sh` — AC1b form check, missing script | flip `guard-backstop.sh` → `guard-backstopx.sh` in the `HOST_LIMIT_RULE` table of a scratch generator copy |
| `loomwright/scripts/test-build-capabilities.sh` — AC1b form check, undeclared flag | flip `--merge-parked` → `--merge-parkedx` in the `HOST_LIMIT_RULE` table of a scratch generator copy |
| `loomwright/scripts/test-build-capabilities.sh` — negative control `run-lock.sh probe` ⇒ `null` | delete `probe` from the `run-lock.sh` read-only allowlist in `loomwright/scripts/build-capabilities.sh` |
| `loomwright/scripts/test-build-capabilities.sh` — negative control `/supervisor` ⇒ `null` | add a `/supervisor` ⇒ `manual_only` entry to `HOST_LIMIT_RULE` in `loomwright/scripts/build-capabilities.sh` |
| `loomwright/scripts/test-build-capabilities.sh` — `--host-limit-rule` writes nothing, runs no generation | make the `--host-limit-rule` branch fall through to generation in `loomwright/scripts/build-capabilities.sh` |

## Subtask Structure

| # | Title | Acceptance Criteria Subset | Est. Files (modify/create) | Skills | Status |
|---|-------|---------------------------|---------------------------|--------|--------|
| 1 | Host-limit pin rule, `commands[]` fields, contract, tests | all | 4 modify, 1 create | `skills/quality-checklist/SKILL.md` | LAUNCHABLE |

### Subtask Contracts

```yaml
# Subtask 1 — host-limit pin rule + commands[] host_limit/host_limits (LAUNCHABLE)
provides:
  - {kind: "symbol", path: "loomwright/scripts/build-capabilities.sh", name: "--host-limit"}
  - {kind: "symbol", path: "loomwright/scripts/build-capabilities.sh", name: "HOST_LIMIT_RULE"}
  - {kind: "symbol", path: "loomwright/scripts/build-capabilities.sh", name: "host_limit_of"}
  - {kind: "symbol", path: "loomwright/capabilities.json", name: "host_limits"}
  - {kind: "symbol", path: "loomwright/docs/CAPABILITIES_CONTRACT.md", name: "host_limit"}
  - {kind: "symbol", path: "loomwright/scripts/test-build-capabilities.sh", name: "host_limit"}
  - {kind: "file", path: "changelog.d/capabilities-host-limits.md"}
requires: []
lanes:
  - "loomwright/scripts/build-capabilities.sh"
  - "loomwright/scripts/test-build-capabilities.sh"
  - "loomwright/docs/CAPABILITIES_CONTRACT.md"
  - "loomwright/capabilities.json"
  - "changelog.d/capabilities-host-limits.md"
external_requires: []
```

## Context Pack

### Pack 1
- check: bash loomwright/scripts/test-build-capabilities.sh && bash scripts/test-bump-version.sh && bash loomwright/scripts/build-capabilities.sh --check
- loomwright/scripts/build-capabilities.sh:13-44 — usage, exit contract, arg parsing, `CONTRACT_SCHEMA_VERSION`
- loomwright/scripts/build-capabilities.sh:430-432 — `eff_rank`, the single-authority enum idiom to mirror
- loomwright/scripts/build-capabilities.sh:554-562 — where `commands[]` entries are built (add `host_limit` / `host_limits`)
- loomwright/scripts/build-capabilities.sh:974-990 — the cockpit pass over `commands.json` (another jq program that must reuse the same def if it touches limits)
- loomwright/scripts/test-build-capabilities.sh:80-90 — pool groups; new leg inside `main`
- loomwright/scripts/test-build-capabilities.sh:115-139 — (S) per-command predicate to extend
- loomwright/scripts/test-build-capabilities.sh:513-562 — BASE old-generator pattern to reuse; `want_probe` exact-equality pin (532) to extend
- loomwright/scripts/build-capabilities.sh:945-973 — the `approvals.except` case-label check idiom to reuse for AC1b
- loomwright/scripts/test-build-capabilities.sh:769-773 — (Z) usage leg
- loomwright/docs/CAPABILITIES_CONTRACT.md:79-99 — `commands[]` table + honest limit
- loomwright/docs/CAPABILITIES_CONTRACT.md:148-156 — compatibility policy

## Parallelism Analysis

single-agent (no fan-out)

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
| Token-level bypass (the #1079 failure mode): a host invocation reaches a pinned entry point with a variant the rule misses (`/automate --resume`, `run-lock.sh release` without `--force-unlock`, case or path-prefix variants, `--auto-merge=1`) | HIGH | Pin entry points with read-only allowlists, never dangerous-token denylists; lower-case and basename every token; AC5 mutants cover each variant and each pin is shown load-bearing by deleting it |
| A pinned entry point added later by a new script or command is missed (requirement Risks) | MEDIUM | Contract's honest-limits paragraph says so; the doc-sync check keeps doc and rule from drifting apart |
| The next story (reports/actions/signals) restates its own list instead of reading the rule; `actions[]` booleans today are hand-written in `docs/cockpit.json` | MEDIUM | The rule is one jq `def` named once in the generator so the next story can call it; this story does not touch `actions[]` (non-goal) — current booleans agree with the rule (`janitor-act` manual_only; `automate-hold`/`automate-release` run `automate-hold.sh`, not a pinned entry point) |
| `loomwright/capabilities.json` is generated and regenerated by sibling lanes in the same wave → merge conflict at `wave-build` | MEDIUM | Never hand-merge it: regenerate with `build-capabilities.sh` after any merge and re-run `--check` |
| A generation-time check that needs the pinned entry points to exist breaks `scripts/test-bump-version.sh`'s `make_caps_fixture` (real generator on a one-command tree), a file outside this item's Touches | HIGH | The rule-form check (AC1b) runs in `test-build-capabilities.sh` against the real tree, never in generation; the worker runs `bash scripts/test-bump-version.sh` directly before hand-back (`scripts/ci-local.sh` names neither file, so `--affected` is not relied on to select it) |
| `test-build-capabilities.sh` runtime (pool groups exist because it reached 286–427 s) | LOW | The probe mode exits before generation, so per-mutant checks are cheap; only the pin-deletion mutants copy the generator, and they run the probe, not full generation |

## Configuration
- **Workers:** 1
- **Mode:** single-agent
- **Estimated batches:** 1
- **Base Branch:** main

## Handoff
```
/supervisor job: .supervisor/jobs/pending/2026-12-12-host-limits-entry-point-pin-rule.md
```

## Outcome
- **Status:** completed
- **Completed:** 2026-12-11T21:54:43Z
- **PR:** https://github.com/vikashruhilgit/loomwright/pull/1166
- **Branch:** feature/host-limits-entry-point-pin-rule
- **Files changed:** 5
- **Heal loop ran:** true
- **Heal decision:** PASS
- **Heal iterations:** 2
- **Red team advisory:** disabled
- **Until-mergeable dispatched:** false
- **Test guard:** armed
- **Summary:** Added one HOST_LIMIT_RULE table and one jq evaluator host_limit_of to build-capabilities.sh; commands[] publishes host_limit/host_limits from it (/automate never_from_host with --auto-merge/--merge-parked; /janitor manual_only; /autonomous, /supervisor null); read-only --host-limit / --host-limit-rule probes; contract doc, regenerated capabilities.json, changelog fragment. Phase 4.5: 3 reviews, 2 fix rounds closed two HIGH token-level bypasses (operator/redirect words taking the run-lock.sh allowlist slot; backslash escapes), a contract overclaim, a red pipefail-grep-q CI gate, existing wrapper routes (janitor-report.sh now pinned) and untested parser branches. Required CI green on ae5242e1. Ground truth 2/2 pass.

## Not verified
- **Loomwright Studio action area consuming commands[].host_limit / host_limits** — no Studio runtime available locally; only the published contract shape is pinned (subtask 1)
