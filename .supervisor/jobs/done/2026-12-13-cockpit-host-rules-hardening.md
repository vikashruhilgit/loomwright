# Supervisor Job: Harden the shipped cockpit registry (docs/cockpit.json) with the host-surface rules of item 190510

## Environment
- **Project:** loomwright (lane checkout `L11`)
- **CLAUDE.md:** ✓ Found (fresh)
- **Git:** clean (0 files), branch: feature/cockpit-host-rules-hardening (at origin/main)
- **GitHub CLI:** ✓ Authenticated
- **Blockers:** 0 | **Warnings:** 0
- **Source requirement:** .supervisor/requirements/2026-12-03-190510-host-surfaces-registry-reports-actions-signals.md
- **Base commit:** 529373f7c3538fdf1f4b2582e1cc1ca6840e8664

> **Re-plan note (2026-12-13).** This brief re-grounds the brief saved earlier today on base `7aa079e5` (plan-reviewed PASS, scope re-gate released by the coordinator). That Supervisor run stopped before any work with `guard_latched_base_drift` (the base moved to `529373f7`). Between the two bases the touched files changed only by the `guard-merge-overlap.sh` hook row (+5 lines in `build-capabilities.sh` above the cockpit check, +19 generated lines in `capabilities.json`, one `(H)` pin in `test-build-capabilities.sh`); every quoted anchor below was re-checked at `529373f7`. The owner decisions recorded below are carried forward unchanged.

## Feasibility

| # | Check | Verdict | Detail |
|---|-------|---------|--------|
| 1 | Tech Stack Compatibility | GO | bash 3.2 + jq generator, the same stack as `build-capabilities.sh` |
| 2 | Dependency Availability | GO | no new dependency; the HOST LIMITS rule (`def host_limit_of($rule):`) that item 190512 shipped in PR #1166 is on main |
| 3 | Architecture Fit | NO-GO (owner override) | PR #1162 (merged 2026-12-11) already publishes `reports[]` / `actions[]` / `signals[]` from `loomwright/docs/cockpit.json` in the shapes Studio's reader parses. Taken literally, the requirement adds a second registry (`docs/host-surfaces.json`) that publishes the same keys. Owner chose **Override and continue** (LP-NO-GO, 2026-12-13): re-target onto `docs/cockpit.json`, keep its field shapes, add the missing rules |
| 4 | Scope vs Supervisor Capability | GO | one worker; 5 modify + 3 create, all in the capabilities generator, its self-test and the contract doc |
| 5 | Hard Blockers | GO | none |

**Overall Verdict:** NO-GO (user override)

## Task
**Goal:** Make `build-capabilities.sh`'s cockpit check (`docs/cockpit.json` → `capabilities.json` `reports[]` / `actions[]` / `signals[]`) enforce the host-surface rules of item 190510: allowlisted token and script shapes, the one HOST LIMITS pin rule applied to every action, report and signal, signal bans on owner-only targets, and one fail-closed test per adversarial case. Document the host obligations and honest limits in `CAPABILITIES_CONTRACT.md`.

**Problem Statement:**
A host app (Loomwright Studio) needs every report, action and signal that `capabilities.json` publishes to be safe to offer, because the host builds live status and one-click fixes from it.
Currently, the cockpit check that PR #1162 shipped checks form and cross-references only. It never applies the HOST LIMITS rule to an action, report or signal: an action's `manual_only` / `never_from_host` is any boolean, so `run-lock.sh release` can be published with `manual_only: false`. Any string is a token. `args[0]` can be a placeholder or an option. A free-text placeholder can sit anywhere. A script path can be a case variant of a real script on a case-insensitive filesystem. A signal can resolve to `/automate`, `/janitor` or a manual_only action; the shipped signal `janitor-actionable` → `janitor-act` already does. None of the prior PR #1079 bypasses has a test.
Success looks like one fail-closed `docs/cockpit.json` line per rule, each proven by a mutant in `test-build-capabilities.sh`, a positive control that a read-only `run-lock.sh status` action is still accepted, and the contract doc stating what a host must do and what the generator cannot check.

### Requirement → cockpit mapping (owner decisions, 2026-12-13)
The requirement was written before PR #1162. Owner answers this session: **LP-NO-GO → Override and continue** (harden `docs/cockpit.json`: no second registry, no renamed published fields, `contract_schema_version` stays 1); **LP-CLARIFY → Enforce the rule** (a signal never resolves to a manual_only action, so remove `janitor-actionable`); **LP-CLARIFY → One positional slot** (a free-text placeholder may also sit directly after the literal `args[0]` subcommand).

| Requirement line | Vocabulary on main (`docs/cockpit.json`) | Disposition |
|---|---|---|
| Registry validated fail-closed (one line, exit 1); arrays published; only documented keys at every level | `ck_err` one-line exit 1; `keys_ok` on every entry and on `resolve` | Already shipped. **Gap closed here:** `check` gets a key allowlist (AC 1); `check.fields` keys are arbitrary JSON pointers, already validated by `check.fields key is not a JSON pointer`. Order stays the source's display order (contract §Cockpit "keep `docs/cockpit.json`'s order"): not renamed or reordered, per the override |
| Report: script, args, emitter, `schema_version` checked against the emitter, runtime, `background`, fields checked against a committed sample | `script`, `args`, `schema_version`, `typical_seconds`, `check.format`/`check.fields`; `test-cockpit-reports.sh` RUNS every report and checks `schema_version` and field types against the live output | Already shipped by the live-run mechanism, which replaces committed samples and `background` (owner override: no renamed fields). No `host-surfaces-samples/` dir is created |
| Action: whole-invocation args with placeholders present exactly when their source is declared; answer shape; `refuses`; explicit `manual_only` / `never_from_host` | `<ids>` (row source = `report`), `<name>` (typed source = `needs_input`), `refuses`, boolean limits | Mostly shipped. **Gap closed here:** `report` declared ⇒ `<ids>` present (AC 2) |
| Signal: report field, type matching, typed condition, `resolved_by` a command or an action, never a script | `field` pointer, `op`/`value`, live type check, `resolve {action|command, args}` | Already shipped; signal → script is pinned by a new mutant (AC 9) |
| Every runnable token is a plain word or exactly a placeholder | `<ids>` / `<name>` are the placeholders | AC 3 |
| `args[0]` literal subcommand; free-text only after a value-taking flag; requires entry is one flag | no `answer.requires` in the cockpit shape (`needs_input` names are checked as words by AC 3) | AC 4 (plus the owner's one positional slot) |
| Script path `scripts/` + lowercase plain segments; no case variant | `script_ok` | AC 5 |
| Action carries the pin rule's limit; outward ⇒ manual_only; no refusal ⇒ manual_only | — | AC 6 |
| Report/signal carry no kernel limit; report with `--confirm` refused | — | AC 7 |
| Signal refused for an exclusive / host-limited command, a host-limited flag, a manual_only / never_from_host action | — | AC 8 (removes `janitor-actionable`) |
| Adversarial cases from PR #1079 each a test | `ck_mutant` | AC 9, AC 10 |
| Contract documents arrays, shape rules, fail-closed list, host obligations | `CAPABILITIES_CONTRACT.md` §"Cockpit" | AC 11 |
| Honest limits | §"Cockpit" `**Honest limit:**` | AC 12 |
| Fragment carries no count | `changelog.d/` | AC 13 |

## Acceptance Criteria

Every new refusal is ONE `build-capabilities: docs/cockpit.json: <where>: <reason>` line on stderr, exit 1, no output file, written by the existing `ck_err` jq program (or, for a check jq cannot do, a shell loop beside it, like the approvals `except` case-label loop). Each rule's arm sits on its own line that carries its reason text verbatim, so the Pin mutations below can delete it. **Arm order:** within each entry, every new arm comes AFTER the existing arms of that entry (in `script_ok`, the AC 5 shape arm sits after the `script must be plugin-relative` branch and before the exact-case existence branch), and each new arm sits INSIDE its entry's existing type-guarded branch (as `if ($a.args | strs) and ($a.needs_input | strs) then`, `if ($r.check | type) != "object" … else`, the `resolve` `elif` chain), because the arms are joined with `+` and all evaluated: an unguarded `.args[]` / `.resolve.args[]` / `.check | keys` on a mistyped value would raise a jq error and turn the whole run into the `could not be read` line. So every existing `(CK)` mutant keeps its own first reason; the only existing pins that change are the ones listed in Pin mutations under "changed pins".

- [ ] **AC 1 — keys at every level.** Given a report whose `check` carries a key other than `format` / `fields`, when the generator runs, then it is refused with reason `check: unknown key <k>`.
- [ ] **AC 2 — row placeholder iff row source.** Given an action with a non-null `report` whose `args` has no `<ids>`, when the generator runs, then it is refused with reason `a report is declared but args has no <ids>`. The existing reverse check (`<ids> needs a report`) is unchanged.
- [ ] **AC 3 — token allowlist.** Given any token in `reports[].args`, `actions[].args`, `actions[].needs_input` or `signals[].resolve.args`, when it is not exactly a placeholder (`\A<[a-z][a-z0-9_]*>\z`, actions only) and not a plain word (`\A-{0,2}[A-Za-z0-9][A-Za-z0-9_.-]*\z`: no space, tab, comma, `=`, quote, slash, backslash, newline or control character), then it is refused with reason `token is not a plain word or placeholder: <json-encoded token>`. Matching is anchored with `\A…\z`, never `^…$`. Every token in the shipped `docs/cockpit.json` passes unchanged.
- [ ] **AC 4 — action argv shape.** Given an action, when the generator runs, then (a) `args[0]` that is a placeholder or begins with `-` is refused with `args[0] must be a literal subcommand word`; (b) `args[0]` that is not a `case` label of the script is refused with `args[0] is not a case label of the script` (reuse the approvals `except` case-label idiom, a shell loop); (c) a `needs_input` placeholder (a typed free-text value, i.e. any placeholder but `<ids>`) is accepted only at index 1 directly after `args[0]` (the owner's one positional slot) or directly after a token beginning with `--` that `grep -F` finds in the script's text. Otherwise it is refused with `free-text placeholder must follow a value-taking flag` / `flag before a placeholder does not appear in the script`. The shipped `automate-hold` / `automate-release` (`hold <runfile> --by owner --reason <reason> --owner-command <owner_command>`) and `janitor-act` (`act --confirm <ids>`) are accepted unchanged.
- [ ] **AC 5 — script path shape.** Given a report or action `script`, when it is not `\Ascripts/([a-z0-9][a-z0-9_-]*/)*[a-z0-9][a-z0-9_-]*\.(sh|py)\z`, then it is refused with `script must be scripts/ plus lowercase plain segments`. When it is a case variant of a real script (e.g. `scripts/Run-Lock.sh`, `scripts/RUN-LOCK.sh`), then it is refused on case-insensitive filesystems too: the existence set the jq program receives (`cockpit-scripts.json`) is built from an exact-case listing (`find`/`ls` output compared byte-for-byte), never from `[ -f "$ROOT/$s" ]`, which is true for a case variant on macOS.
- [ ] **AC 6 — actions carry the pin rule.** Given an action, when the generator runs, then it computes `L = ([.script] + .args | host_limit_of($hlr))` with the ONE evaluator (`HOST_LIMIT_DEF` prefixed, `HOST_LIMIT_RULE` passed, no token list of its own) and refuses: `L == "never_from_host"` without `never_from_host: true` (`action is weaker than the host-limit rule (<L>)`); `L == "manual_only"` without `manual_only: true` (same reason); `never_from_host: true` without `manual_only: true` (`never_from_host requires manual_only`); `effect: outward` without `manual_only: true` (`effect outward requires manual_only`); `refuses: null` without `manual_only: true` (`refuses null requires manual_only`).
- [ ] **AC 7 — reports and signals carry no kernel limit.** Given a report, when `([.script] + .args | host_limit_of($hlr))` is non-null, then it is refused with `report invocation carries a host limit (<L>)`; when its `args` contains `--confirm` (bare or `--confirm=…`), then it is refused with `report passes --confirm`. A signal or report with a `manual_only` / `never_from_host` / `host_limit` key stays refused by the existing unknown-key rule (pinned by a mutant in AC 9).
- [ ] **AC 8 — signal bans.** Given a signal, then it is refused, checked in this order with one reason per condition: (a) `resolve.command` names a command with `exclusive: true` → `signal resolves to an exclusive command`; (b) else that command's `host_limit` is non-null → `signal resolves to a host-limited command`; (c) else any `resolve.args` token `t` is a key of that command's `host_limits` or `[t] | host_limit_of($hlr)` is non-null → `signal passes a host-limited flag`; (d) `resolve.action` names an action with `manual_only: true` or `never_from_host: true` → `signal resolves to a manual_only or never_from_host action`. The command facts are read from the generated `commands.json` the cockpit check already slurps. The shipped signal `janitor-actionable` (→ `janitor-act`, manual_only) is removed from `docs/cockpit.json` (owner: a signal never starts `/janitor`) and `capabilities.json` is regenerated. The three `/backlog` signals are accepted unchanged.
- [ ] **AC 9 — adversarial mutants.** Given `test-build-capabilities.sh`, when its new pool group `ck-c` runs, then each case below is a `ck_mutant` (or, for the fixture edit, a variant that edits the fixture tree) refused with ONE line carrying its own rule's reason: placeholder as `args[0]`; option as `args[0]`; `args[0]` not a case label; free-text placeholder outside a value slot (e.g. `<reason>` moved after `--by`'s value `owner`); free-text after an undeclared flag; tokens holding a space, a comma, `=`, a newline, a quote, a slash (one mutant each); a `needs_input` name that is not a word; `..` script path; case-variant script path (`scripts/Run-Lock.sh`); upper-case/dotted script segment; signal → script (`resolve = {script: …}`); signal → `/automate` bare; signal → `/automate --resume`; signal → `/automate` with `exclusive` flipped to `false` in the fixture's `commands/automate.md` frontmatter (still refused, by its host limit); signal → `/janitor`; signal → `/backlog` with `resolve.args: ["--auto-merge"]` after appending `--auto-merge` to the fixture's `commands/backlog.md` `flags:` list AND a body line that mentions it (e.g. `Never pass --auto-merge here.`), because the commands check refuses a declared flag the doc body never names (`flag is not mentioned in the doc or its split parts`) before the cockpit check runs; with both edits the existing declared-flag rule passes and AC 8c refuses it (the fixture file is restored afterwards); signal → a `merge-pr` action (`automate-helpers.sh gate-eval …`, `never_from_host: true`, `manual_only: true`); signal → a `run-lock-force-unlock` action (`run-lock.sh release --force-unlock …`, `manual_only: true`); an action `run-lock.sh release --owner <owner>` without `--force-unlock` and `manual_only: false`; an action with `never_from_host: true, manual_only: false`; `effect: outward` with `manual_only: false`; `refuses: null` with `manual_only: false`; report running `run-lock.sh release`; report running `automate-helpers.sh gate-eval`; report passing `--confirm`; `report` set with no `<ids>`; unknown key on a report, an action, a signal, a `resolve` and a `check`; a `manual_only` key on a report and on a signal.
- [ ] **AC 10 — positive control + pre-change proof.** Given a mutant that adds the action `{name: "lock-status", command: <a declared command whose effect ≥ read>, report: null, script: "scripts/run-lock.sh", args: ["status"], effect: "read", manual_only: false, never_from_host: false, needs_input: [], refuses: "<one line>"}`, when the generator runs, then it exits 0 and publishes it (`ok "(CK) positive control: read-only run-lock.sh status action accepted"`). Then a committed evidence file `docs/evidence/cockpit-host-rules-mutants.md` contains one row per AC 9 mutant with its rc and first stderr line under the generator at base `529373f7` (`git show "529373f7:loomwright/scripts/build-capabilities.sh"` run with `--root` on the same fixture) and under the changed generator. Rows are of two kinds, each marked: **new-rule rows** (a rule this change adds: accepted, rc 0, at base, or refused there only by a different, pre-existing reason; refused by its own new reason after) and **pin-only rows** (a rule already shipped at base, marked `pin only`: the unknown-key, `manual_only`-key, signal → script and `..`-segment mutants, refused by the same reason at base and after). The PR body links the file.
- [ ] **AC 11 — contract.** Given `loomwright/docs/CAPABILITIES_CONTRACT.md` §"Cockpit", when read, then it documents the shape rules of AC 1–8, appends each new refusal to the `**Fail-closed.**` list, and adds **host obligations**: pass `args` as separate argv entries, never joined into a shell string; each placeholder becomes exactly one argv entry; a substituted value (a row id, a typed answer) that is empty, begins with `-`, or holds a control character is refused by the host; scripts run with stdin closed. In the same file, §"Host limits"' `**Honest limit:**` paragraph sentence that starts `The rule does not read` (`actions[]` either: an action's own `manual_only` and `never_from_host` still apply …) is rewritten to match AC 6: the generator now refuses an action whose `manual_only` / `never_from_host` is weaker than the rule's limit for `[script] + args`, and an action may still be stricter than the rule (the `automate-hold` example stays true).
- [ ] **AC 12 — honest limits.** Given the same section's `**Honest limit:**` paragraph, when read, then it also states: that a report only reads and an action's `effect` are the registry's word; that the "flag appears in the script" check (AC 4c) and the case-label check can be satisfied by words in the script's comments; and that the positional slot after `args[0]` is not checked against the script's usage text by the generator, only by `test-cockpit-reports.sh` running each action (exit 2 on a usage error fails it).
- [ ] **AC 13 — fragment.** Given `changelog.d/capabilities-host-surfaces-registry.md`, when read, then it describes the change and carries no count of reports, actions, signals, rules or scripts (house rule: a count lives in one authoritative place). `bash scripts/check-version-bump.sh` passes (no hand bump).
- [ ] **AC 14 — repo gates.** `bash loomwright/scripts/build-capabilities.sh --check` is clean; `bash loomwright/scripts/test-build-capabilities.sh --all` and `bash loomwright/scripts/test-cockpit-reports.sh` pass; `bash scripts/ci-local.sh --affected` is green.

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
Paths this plan needs outside the source requirement's `## Touches` (the requirement named `docs/host-surfaces.json` / `docs/host-surfaces-samples`, which the owner's override replaced with the shipped registry):
- `loomwright/docs/cockpit.json` — the registry that already exists (replaces `loomwright/docs/host-surfaces.json`)
- `loomwright/scripts/test-build-capabilities.4.sh` — the pool entry for the new `ck-c` group (part-groups-lib.sh requires one per group ≥ 2)
- `docs/evidence/cockpit-host-rules-mutants.md` — the pre-change / post-change proof the requirement's Validation 1 asks for
- accepted: AUT-OVERLAP 2026-12-13

## File Impact Map

| Group | Files to Modify (lines at base) | Files to Create | Confidence |
|-------|----------------|-----------------|------------|
| generator | `loomwright/scripts/build-capabilities.sh` (1145 — appended: the cockpit check is the one jq program in this file, and every jq program that publishes a host limit must prefix `HOST_LIMIT_DEF` from this file, so a second module would split the one-rule invariant) | — | HIGH |
| registry | `loomwright/docs/cockpit.json` (1028 — data; one entry removed), `loomwright/capabilities.json` (2451 — generated, never hand-edited) | — | HIGH |
| tests | `loomwright/scripts/test-build-capabilities.sh` (1041 — appended as a new pool group `ck-c`: `ck_mutant` and the `(CK)` fixture live only here, so a new file would make a second copy of the fixture builder) | `loomwright/scripts/test-build-capabilities.4.sh` (pool entry, copy of `.3.sh` with `--group 4`) | HIGH |
| docs | `loomwright/docs/CAPABILITIES_CONTRACT.md` (186) | `changelog.d/capabilities-host-surfaces-registry.md`, `docs/evidence/cockpit-host-rules-mutants.md` | HIGH |

> **Validator-owned surfaces:** `build-capabilities.sh --check` compares `loomwright/capabilities.json` byte-for-byte, so it is regenerated in the same change. `check-doc-currency.sh` may scan `loomwright/docs/`; no count is added (AC 13).

**Not modified (consumer, checked):** `loomwright/scripts/test-cockpit-reports.sh` reads signals and actions generically; removing `janitor-actionable` needs no change there (grep: the id appears only in `docs/cockpit.json` and the generated `capabilities.json`). `loomwright/scripts/fixtures/self-test-weights.tsv` lists per-test weights; a test absent from it "gets the runner's default weight — it is never dropped", so the new `.4.sh` entry needs no row (adding one is optional).

**Total estimated files:** 5 modify + 3 create

## Touched-file invariants

> Grounded at base `529373f7c3538fdf1f4b2582e1cc1ca6840e8664`. Every worker re-checks the entries for the files in its lanes before hand-back.

- **`loomwright/scripts/build-capabilities.sh`** — keep: fail-closed ONE line and no output file: `echo "build-capabilities: docs/cockpit.json: $ck_err" >&2; exit 1`; bash 3.2 / BSD userland (`Bash 3.2 / BSD-safe`); exit codes as in the header (`# exit: 0 ok`). Reuse: the one evaluator `def host_limit_of($rule):`, passed as `"$HOST_LIMIT_DEF"` + `--argjson hlr "$HOST_LIMIT_RULE"`, never a token list of its own; `def isin($l): . as $x | any($l[]; . == $x);` (never `index` for membership); `def keys_ok($where; $req; $opt):`; `def script_ok($where):`; the approvals case-label loop (`is not a case label of scripts/$s`) for AC 4b. Change: the existence set built by `[ -f "$ROOT/$s" ] && printf` becomes exact-case (AC 5). Mirror: published `reports[]` / `actions[]` / `signals[]` shapes are unchanged (`test-build-capabilities.sh`'s `(CK) reports / actions / signals == docs/cockpit.json minus check / command`). Pinned by: `test-build-capabilities.sh`, `scripts/test-bump-version.sh` (runs the generator on a copied tree: `bash loomwright/scripts/build-capabilities.sh --check`).
- **`loomwright/scripts/test-build-capabilities.sh`** — keep: the pool-group declaration `BC_PARTS="main ck-a ck-b"` / `BC_GROUPS="1=main 2=ck-a 3=ck-b"` extended to `ck-c` / `4=ck-c` together, and the comment above them (`# ck-a / ck-b = the (CK) fixture legs, split in two.`) updated to name `ck-c`; the shared fixture guard `if pg_want ck-a || pg_want ck-b; then` extended with `|| pg_want ck-c`; the new group opens with the same header form as `if pg_want ck-b; then BC_DONE="$BC_DONE ck-b"; pg_tick ck-b` and closes with `fi  # ck-c`; reuse `ck_mutant() {` (it restores the source after each mutant); every existing `(CK)` mutant stays green with its OWN reason — none is weakened or deleted. Removing `janitor-actionable` (today `.signals[0]`, the only signal resolving to an action) shifts every `.signals[N]` index, so the existing mutants that address signals by position are re-targeted to keep their reason (listed under "changed pins" in Pin mutations); after the removal no shipped signal resolves to an action, so an action-resolve mutant builds its own resolve (e.g. `.signals[0].resolve = {action: "nope"}`). A fixture-file mutant (AC 9's `exclusive` flip) restores the fixture file afterwards. Pinned by: `part-groups-lib.sh`'s `pg_select` (fails on a group with no `.N.sh` sibling or a sibling that does not exec `--group N`).
- **`loomwright/capabilities.json`** — keep: generated, never hand-edited; regenerated by `bash loomwright/scripts/build-capabilities.sh` in the same change as every source edit (here: the `janitor-actionable` removal), so `--check` stays byte-identical. Pinned by: `build-capabilities.sh --check` (byte-for-byte compare), `test-build-capabilities.sh`'s `(D) a fixture copy at another --root yields the same bytes` and `(CK) reports / actions / signals == docs/cockpit.json minus check / command`, and `scripts/test-bump-version.sh` (runs `--check` on a copied tree).
- **`loomwright/docs/cockpit.json`** — keep: every other entry byte-identical; only `"id": "janitor-actionable"` is removed. `_about` text unchanged.
- **`loomwright/docs/CAPABILITIES_CONTRACT.md`** — keep: the `**Fail-closed.** Generation exits 1 with ONE line` paragraph extended, not replaced; the `**Honest limit:**` paragraph extended; `It also runs each action with a bogus target` stays true. Change: §"Host limits"' honest-limit sentence `The rule does not read` `actions[]` … is rewritten (AC 11) so it no longer says the rule never reads actions; its `automate-hold` stricter-than-the-rule example is kept.

## Closed enumerations touched

> Sibling grep at base `529373f7`: `grep -rnF 'ck-b' --exclude=CHANGELOG.md --exclude-dir=.supervisor --exclude-dir=.git .` → the pool-group hits in `loomwright/scripts/test-build-capabilities.sh` only (its comment `# ck-a / ck-b = …`, `BC_PARTS`, `BC_GROUPS`, the fixture guard, the `if pg_want ck-b; then` group header and `fi  # ck-b`); every other hit is an unrelated substring (`clock-bounded`, `fallback-branch`, `pack-brief`, `rollback-branch`, `fix-`). `grep -rnF 'test-build-capabilities.3' --exclude=CHANGELOG.md --exclude-dir=.supervisor --exclude-dir=.git .` → `loomwright/scripts/test-build-capabilities.3.sh`, `loomwright/scripts/fixtures/self-test-weights.tsv`.

- **`ck-c`** (sibling: `ck-b`) — must be named in:
  - `loomwright/scripts/test-build-capabilities.sh` — `BC_PARTS="main ck-a ck-b"`, `BC_GROUPS="1=main 2=ck-a 3=ck-b"` and the fixture guard `if pg_want ck-a || pg_want ck-b; then` — extend.
  - `loomwright/scripts/test-build-capabilities.4.sh` — the pool entry `part-groups-lib.sh` requires for group 4 — create.
  - `loomwright/scripts/fixtures/self-test-weights.tsv` — no change: a test absent from it takes the default weight and is never dropped.

## Pin mutations

| Pin | Mutation (one line, applied to the code the pin protects) |
|-----|-------------------------------------------------------------|
| `loomwright/scripts/test-build-capabilities.4.sh` — (CK, group 4 ck-c) check unknown key | delete `check: unknown key` in `loomwright/scripts/build-capabilities.sh` |
| `loomwright/scripts/test-build-capabilities.4.sh` — (CK, group 4 ck-c) report without `<ids>` | delete `a report is declared but args has no <ids>` in `loomwright/scripts/build-capabilities.sh` |
| `loomwright/scripts/test-build-capabilities.4.sh` — (CK, group 4 ck-c) space / comma / `=` / newline / quote / slash tokens; a `needs_input` name that is not a word | delete `token is not a plain word or placeholder` in `loomwright/scripts/build-capabilities.sh` |
| `loomwright/scripts/test-build-capabilities.4.sh` — (CK, group 4 ck-c) placeholder / option as args[0] | delete `args[0] must be a literal subcommand word` in `loomwright/scripts/build-capabilities.sh` |
| `loomwright/scripts/test-build-capabilities.4.sh` — (CK, group 4 ck-c) args[0] not a case label | delete `args[0] is not a case label of the script` in `loomwright/scripts/build-capabilities.sh` |
| `loomwright/scripts/test-build-capabilities.4.sh` — (CK, group 4 ck-c) free-text outside a value slot | delete `free-text placeholder must follow a value-taking flag` in `loomwright/scripts/build-capabilities.sh` |
| `loomwright/scripts/test-build-capabilities.4.sh` — (CK, group 4 ck-c) undeclared value flag | delete `flag before a placeholder does not appear in the script` in `loomwright/scripts/build-capabilities.sh` |
| `loomwright/scripts/test-build-capabilities.4.sh` — (CK, group 4 ck-c) upper-case / dotted script path | delete `script must be scripts/ plus lowercase plain segments` in `loomwright/scripts/build-capabilities.sh` |
| `loomwright/scripts/test-build-capabilities.4.sh` — (CK, group 4 ck-c) `run-lock.sh release --owner <owner>` as manual_only false | delete `action is weaker than the host-limit rule` in `loomwright/scripts/build-capabilities.sh` |
| `loomwright/scripts/test-build-capabilities.4.sh` — (CK, group 4 ck-c) never_from_host without manual_only | delete `never_from_host requires manual_only` in `loomwright/scripts/build-capabilities.sh` |
| `loomwright/scripts/test-build-capabilities.4.sh` — (CK, group 4 ck-c) outward without manual_only | delete `effect outward requires manual_only` in `loomwright/scripts/build-capabilities.sh` |
| `loomwright/scripts/test-build-capabilities.4.sh` — (CK, group 4 ck-c) refuses null without manual_only | delete `refuses null requires manual_only` in `loomwright/scripts/build-capabilities.sh` |
| `loomwright/scripts/test-build-capabilities.4.sh` — (CK, group 4 ck-c) report running run-lock.sh release / gate-eval | delete `report invocation carries a host limit` in `loomwright/scripts/build-capabilities.sh` |
| `loomwright/scripts/test-build-capabilities.4.sh` — (CK, group 4 ck-c) report passing --confirm | delete `report passes --confirm` in `loomwright/scripts/build-capabilities.sh` |
| `loomwright/scripts/test-build-capabilities.4.sh` — (CK, group 4 ck-c) signal → /automate (exclusive) | delete `signal resolves to an exclusive command` in `loomwright/scripts/build-capabilities.sh` |
| `loomwright/scripts/test-build-capabilities.4.sh` — (CK, group 4 ck-c) signal → /automate exclusive-off, /janitor | delete `signal resolves to a host-limited command` in `loomwright/scripts/build-capabilities.sh` |
| `loomwright/scripts/test-build-capabilities.4.sh` — (CK, group 4 ck-c) signal → /backlog `--auto-merge` (fixture flag + body mention) | delete `signal passes a host-limited flag` in `loomwright/scripts/build-capabilities.sh` |
| `loomwright/scripts/test-build-capabilities.4.sh` — (CK, group 4 ck-c) pin-only: unknown key on a report / an action / a signal; `manual_only` key on a report and on a signal | delete `"\($where): unknown key \($k)"] );` in `loomwright/scripts/build-capabilities.sh` |
| `loomwright/scripts/test-build-capabilities.4.sh` — (CK, group 4 ck-c) pin-only: unknown key on a `resolve` | delete `then ["\($w): resolve: unknown key` in `loomwright/scripts/build-capabilities.sh` |
| `loomwright/scripts/test-build-capabilities.4.sh` — (CK, group 4 ck-c) pin-only: signal → script (`resolve = {script: …}`) | delete `then ["\($w): resolve must name exactly one of action or command"]` in `loomwright/scripts/build-capabilities.sh` |
| `loomwright/scripts/test-build-capabilities.4.sh` — (CK, group 4 ck-c) pin-only: `..` script path | delete `then ["\($where): script must be plugin-relative` in `loomwright/scripts/build-capabilities.sh` |
| `loomwright/scripts/test-build-capabilities.4.sh` — (CK, group 4 ck-c) positive control: read-only run-lock.sh status action accepted | flip `manual_only      status liveness probe` → `manual_only      liveness probe` in `loomwright/scripts/build-capabilities.sh` (makes `run-lock.sh status` manual_only, so the `manual_only: false` control must be refused) |
| `loomwright/scripts/test-build-capabilities.4.sh` — (CK, group 4 ck-c) signal → merge-pr / run-lock-force-unlock action | delete `signal resolves to a manual_only or never_from_host action` in `loomwright/scripts/build-capabilities.sh` |
| `loomwright/scripts/test-build-capabilities.4.sh` — (CK, group 4 ck-c) case-variant script `scripts/Run-Lock.sh` | reviewer-applied (not machine form): delete `script must be scripts/ plus lowercase plain segments` in `loomwright/scripts/build-capabilities.sh` AND restore the base `[ -f "$ROOT/$s" ]` existence test; on macOS the pin must go red. With only the shape line deleted, the exact-case existence set must still refuse it (`script does not exist`) |

**Changed pins** (existing `(CK)` mutants re-targeted after `janitor-actionable` is removed or AC 5 lands; each keeps or deliberately changes its expected reason as stated; the mutation that must turn each red is the unchanged rule line it already protects):

| Pin | Change |
|-----|--------|
| `loomwright/scripts/test-build-capabilities.sh` — (CK) "a script whose name holds .. (not a segment) is looked up, not refused as a path" (`scripts/no..such.sh`) | rewritten: now expects `script must be scripts/ plus lowercase plain segments` (it becomes AC 9's dotted-segment case); mutation: delete `script must be scripts/ plus lowercase plain segments` in `loomwright/scripts/build-capabilities.sh` |
| `loomwright/scripts/test-build-capabilities.sh` — (CK) "an absolute script" / "a script with a .. segment" | unchanged reason `script must be plugin-relative` (the shape arm sits after that branch) |
| `loomwright/scripts/test-build-capabilities.sh` — (CK) "an array-wrapped resolve.action" | re-targeted: `.signals[0].resolve = {action: ["janitor-act"]}`; still `resolve.action is not a declared action` |
| `loomwright/scripts/test-build-capabilities.sh` — (CK) "a resolve naming an undeclared action" | re-targeted: `.signals[0].resolve = {action: "nope"}`; still `resolve.action is not a declared action` |
| `loomwright/scripts/test-build-capabilities.sh` — (CK) "a gt value that is not a number" | re-targeted to a `gt` signal (`backlog-unknown` / `backlog-follow-up`); still `value must be a number` |
| `loomwright/scripts/test-build-capabilities.sh` — (CK) "a non_empty with a value" | re-targeted to the `non_empty` signal (`backlog-stale-runs`); still `value must be null` |
| `loomwright/scripts/test-build-capabilities.sh` — (CK) "a resolve naming both an action and a command" | re-targeted: add `action: "janitor-act"` to a command resolve; still `resolve must name exactly one of action or command` |
| any other `.signals[N]`-indexed `(CK)` mutant | re-checked after the removal; re-targeted only if its expected reason changed |

Each rule's reason text is a literal the worker writes on the rule's own line (AC preamble). A row whose literal is not yet in the file at base reads `unverified` to `run-pin-mutations.sh` until the change lands, then applies normally.

## Subtask Structure

| # | Title | Acceptance Criteria Subset | Est. Files (modify/create) | Skills | Status |
|---|-------|---------------------------|---------------------------|--------|--------|
| 1 | Cockpit host rules: generator checks, ck-c mutants, contract text, registry cleanup | all | 5 modify, 3 create | `skills/unit-testing/SKILL.md`, `skills/error-handling/SKILL.md` | LAUNCHABLE |

### Subtask Contracts

```yaml
# Subtask 1
provides:
  - {kind: "symbol", path: "loomwright/scripts/build-capabilities.sh", name: "signal resolves to a manual_only or never_from_host action"}
  - {kind: "symbol", path: "loomwright/scripts/build-capabilities.sh", name: "action is weaker than the host-limit rule"}
  - {kind: "symbol", path: "loomwright/scripts/build-capabilities.sh", name: "token is not a plain word or placeholder"}
  - {kind: "symbol", path: "loomwright/scripts/test-build-capabilities.sh", name: "4=ck-c"}
  - {kind: "file", path: "loomwright/scripts/test-build-capabilities.4.sh"}
  - {kind: "file", path: "docs/evidence/cockpit-host-rules-mutants.md"}
  - {kind: "file", path: "changelog.d/capabilities-host-surfaces-registry.md"}
  - {kind: "symbol", path: "loomwright/docs/CAPABILITIES_CONTRACT.md", name: "stdin closed"}
requires: []
lanes:
  - "loomwright/scripts/build-capabilities.sh"
  - "loomwright/scripts/test-build-capabilities.sh"
  - "loomwright/scripts/test-build-capabilities.4.sh"
  - "loomwright/docs/cockpit.json"
  - "loomwright/capabilities.json"
  - "loomwright/docs/CAPABILITIES_CONTRACT.md"
  - "changelog.d/capabilities-host-surfaces-registry.md"
  - "docs/evidence/cockpit-host-rules-mutants.md"
external_requires:
  - "jq 1.6+ with Oniguruma regex (\\A / \\z anchors), already required by build-capabilities.sh"
```

## Context Pack

### Pack 1
- check: bash loomwright/scripts/test-build-capabilities.sh --all
- loomwright/scripts/build-capabilities.sh:52-145 — HOST LIMITS table, `HOST_LIMIT_RULE`, `def host_limit_of($rule):` (the one evaluator to reuse)
- loomwright/scripts/build-capabilities.sh:873-987 — the cockpit existence-set loop (`[ -f "$ROOT/$s" ] && printf`) and the `ck_err` jq program: `script_ok`, `keys_ok`, reports / actions / signals checks to extend
- loomwright/scripts/build-capabilities.sh:1045-1095 — approvals `except` case-label shell loop (idiom for AC 4b)
- loomwright/scripts/test-build-capabilities.sh:96-102 — pool groups `BC_PARTS` / `BC_GROUPS`
- loomwright/scripts/test-build-capabilities.sh:889-918 — `(CK)` fixture and `ck_mutant`
- loomwright/docs/CAPABILITIES_CONTRACT.md:44-60 — §"Cockpit" (fail-closed list, honest limit)
- loomwright/docs/cockpit.json:200-215 — the `janitor-actionable` signal to remove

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
| Feasibility (Phase 2.5), NO-GO overridden: the requirement's literal design (a second registry `docs/host-surfaces.json`, `{row}`/`{answer}`, `resolved_by`, committed samples, `background`) is not built. A reviewer reading the requirement literally may flag those as missing | HIGH | The Task's mapping table records each line's disposition and the owner's answers (2026-12-13). Requirement fit is judged against the mapping |
| Removing the published signal `janitor-actionable` changes what Studio's Cleanup tab shows | MEDIUM | The owner chose it (signal never starts `/janitor`). It is data removal, not a schema change: `contract_schema_version` stays 1. Name it in the changelog fragment |
| New bypass routes the rules miss (the prior PR #1079 lost one in every review round) | HIGH | Allowlists, not denylists (AC 3, AC 5); one evaluator for every limit (AC 6–8); one mutant per adversarial case plus pre-change evidence (AC 9, AC 10) |
| Case-variant script path passes on macOS (case-insensitive FS) but not on Linux CI, so a green CI hides it | MEDIUM | AC 5 builds the existence set from an exact-case listing; the mutant must go red on both |
| `ck-c` mutants each run the whole generator; the suite already needed a pool split for runtime | MEDIUM | Own pool group + `.4.sh` entry, so it runs in parallel with `ck-a` / `ck-b` |
| Item `2026-12-05-093306` (automation-profile entries) is written against `docs/host-surfaces.json` and 190510's field names | MEDIUM | Out of scope here. The PR body names it as needing a rewrite onto `docs/cockpit.json` |
| A token regex written with `^…$` would accept a trailing-newline token | MEDIUM | AC 3 requires `\A…\z`; the newline-token mutant pins it |
| The base moves again under a long run (the previous attempt latched `guard_latched_base_drift`) | LOW | Brief grounded on `529373f7` = origin/main with the branch already on it; Phase 1.5 PRE-FLIGHT SYNC re-checks; the touched files are owned by no other open lane |

## Configuration
- **Workers:** 1
- **Mode:** single-agent
- **Estimated batches:** 1
- **Base Branch:** main

## Handoff
```
/supervisor job: .supervisor/jobs/pending/2026-12-13-cockpit-host-rules-hardening.md
```

---

## Outcome
- **Status:** completed
- **PR:** https://github.com/vikashruhilgit/loomwright/pull/1181
- **Reconciled:** lifecycle move completed by reconcile-jobs.sh, not by the completion tail
- **Evidence:** automate engine supplied merge evidence for .supervisor/requirements/2026-12-03-190510-host-surfaces-registry-reports-actions-signals.md (https://github.com/vikashruhilgit/loomwright/pull/1181) — the engine verified the PR merged against the forge; this reconciler stayed offline
- **Caveat:** fields the completion tail would have recorded (files changed, heal decision and iterations, red-team advisory) are NOT recoverable after the fact and are deliberately omitted rather than invented.
