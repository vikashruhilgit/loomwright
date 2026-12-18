# Supervisor Job: Selvedge `run` and `run --replay` read selvedge.json from the base the plan was frozen against

## Environment
- **Project:** ~/studio-work/loomwright-lanes/automate-2026-12-17-202218/L3
- **CLAUDE.md:** ✓ Found (fresh)
- **Git:** clean (0 files), branch: main
- **GitHub CLI:** ✓ Authenticated
- **Blockers:** 0 | **Warnings:** 0
- **Source requirement:** .supervisor/requirements/2026-11-28-081548-selvedge-run-reads-selvedge-json-from-the-base-the-plan-was-frozen-against.md
- **Base commit:** ef8f708b29e569e0963a40222cc9c8f3e1100059

## Feasibility

| # | Check | Verdict | Detail |
|---|-------|---------|--------|
| 1 | Tech Stack Compatibility | GO | Node >= 18 standard library ESM (`selvedge/lib/**/*.mjs`) + bash test legs; no new dependency |
| 2 | Dependency Availability | GO | `loadConfig({ cwd, base })` (env-config.mjs) and `selvedge env hook <name> --base <ref>` (env.mjs `cmdHook`) already exist; `base_config_unreadable` is already in `REASONS` |
| 3 | Architecture Fit | GO | Extends the existing freeze record (`freeze.json` + the runs.jsonl freeze line) and the existing freeze-line check (`assertFreezeLine`) that already makes a frozen folder tamper-evident |
| 4 | Scope vs Supervisor Capability | GO | 8 modify + 1 create, one coherent change, single worker |
| 5 | Hard Blockers | CAUTION | Two files the change needs are outside the requirement's `## Touches`: `selvedge/tests/test-env.sh` (pins the closed `REASONS` set, which gains `base_mismatch`) and the Validation 2 evidence file `selvedge/docs/evidence/run-reads-frozen-base-config.md` — recorded under `## Scope widening` at Phase 6 for the coordinator |

**Overall Verdict:** CAUTION

## Task
**Goal:** Make `selvedge run` and `selvedge run --replay` read `selvedge.json` (origins allowlist, hooks, budgets, sign-in check) from the same source the plan was frozen against — the `--base <ref>` given to `plan` / `plan --freeze`, or the working tree when none was — recorded at freeze time and covered by the freeze.

**Problem Statement:**
The owner whose PRs are checked by Selvedge (directly or through Loomwright's `verify:` kind) needs `run` to keep the promise `plan --base` makes, because otherwise a PR can change its own origin allowlist, hooks or budgets between plan and run.
Currently `runPlan` calls `loadConfig({ cwd: runDir })`, `replayRun` calls `loadConfig({ cwd: frozenDir })` (no `base` in either), `runHooks` spawns `selvedge env hook <name>` with no `--base`, and `plan --freeze` records nothing about which config source it used. In a PR checkout the run reads the PR head's `selvedge.json`. This leaves qa-split/09's decision D15b true only at plan time.
Success looks like: a plan frozen with `--base main` runs with `main:selvedge.json` even when the working tree adds an origin or changes a hook; a plan frozen without `--base` behaves exactly as today; older frozen folders still run.

**Design decisions taken here (implementer may refine, must document in the help / README):**
- The freeze records the source as one additive key `config_base` (the `--base` ref string exactly as passed, or `null` for the working tree) in BOTH `freeze.json` and the runs.jsonl `event: "freeze"` line. "Covered by the freeze" = `assertFreezeLine` also requires `freeze.json`'s `config_base` (presence and value) to equal the freeze line's, so an edit to `freeze.json` (changing, adding or deleting the key) is refused `plan_modified` exactly like an edited plan. A folder whose freeze.json AND freeze line both lack the key is a pre-change folder (legacy). `FREEZE_SCHEMA_VERSION` stays 1 (additive key).
- `run` reads by the recorded ref (not a resolved sha), so a deleted ref is `base_config_unreadable` as the requirement states; a branch ref that moves between plan and run reads the moved branch (still never the PR head). This trade-off is written in the README run section, with "pass a commit sha to `--base` to pin it".
- `run` accepts `--base <ref>` only as an assertion: equal to the recorded `config_base` ⇒ proceeds; different (including a folder that records `null` or nothing) ⇒ refused with the new reason `base_mismatch`, exit 2, before the claim (nothing claimed or written). The recorded source always wins. `run --replay` takes the same flag with the same rule. Documented in `run`'s USAGE text.

## Acceptance Criteria

**Happy path**
- [ ] AC1 — Given a plan frozen with `selvedge plan --freeze <dir> --base <ref>` (or `selvedge plan <criteria.json> --base <ref>`), when the frozen folder is inspected, then `freeze.json` and the runs.jsonl freeze line both carry `"config_base": "<ref>"` (and `null` when no `--base` was given), and when `freeze.json`'s `config_base` is then edited (changed or deleted), `selvedge run` exits 2 `plan_modified`, writes nothing and claims nothing. Pinned in `selvedge/tests/test-run.sh`.
- [ ] AC2 — Given a plan frozen with `--base main` whose steps goto origins A and X (both allowed by `main:selvedge.json` at freeze time — the freeze lint refuses any step origin the base does not allow, so a plan cannot be frozen with an origin only the working tree has), then a later commit on `main` that drops X from `origins` and changes the `reset` hook, while the working-tree `selvedge.json` keeps X and the old hook (only `main`'s new hooks approved, via `A.writeApproval` with `A.hooksSha256(<main config>.hooks)` — the approval store holds one hooks hash per repo), when `selvedge run` runs, then the goto to X (an origin only the working tree allows) is `BLOCKED host_not_allowed` and the hook that ran is `main`'s (its marker line, never the working tree's). Under the base code the same setup is red: the hook is read from the working tree and is not approved, so every criterion is `BLOCKED env_hooks_unapproved`; a hook-free variant of the origin half (same moved-`main` recipe, no hooks) shows the base code running X where the fix refuses it, and is part of the pin. Pinned in `selvedge/tests/test-run.sh` (stub browser).
- [ ] AC3 — Given the same frozen folder, when `selvedge run --replay <frozen-dir>` runs, then the replay uses the same recorded `config_base` (same moved-`main` setup as AC2): the working-tree-only origin X is still `host_not_allowed` and `main`'s hook runs. Pinned in `selvedge/tests/test-replay.sh`.
- [ ] AC4 — Given a run with a recorded base, when the reset / seed hooks run, then `runHooks` spawns `selvedge env hook <name> --base <ref>`, so approval is checked against the base config's hooks: with only the working-tree hooks approved (the base hooks not), the run yields `BLOCKED env_hooks_unapproved` and no hook runs (the working-tree approval never counts). Pinned in `selvedge/tests/test-run.sh`.

**Edge cases**
- [ ] AC5 — Given a plan frozen without `--base` (`config_base: null`), when `run` runs, then it reads the working-tree `selvedge.json` exactly as today, prints no new stderr line (pinned by a stderr assertion added to an existing no-`--base` arm in `test-run.sh`), and every pre-existing `test-run.sh` / `test-replay.sh` / `test-auth-run.sh` arm stays green.
- [ ] AC6 — Given a run folder frozen before this change (neither `freeze.json` nor its freeze line has `config_base`), when `run` (or `run --replay`) runs, then it reads the working tree as today and prints exactly one stderr line saying the folder records no config source (on `--replay` too: `replayRun` resolves the source once and passes it into `runPlan`, so the line is not printed twice); it never fails for the missing record. Pinned in `selvedge/tests/test-run.sh` and `selvedge/tests/test-replay.sh` (the fixture strips the key from both records).

**Error scenarios**
- [ ] AC7 — Given a recorded base ref that can no longer be read (the branch was deleted, or `<ref>:selvedge.json` is absent or invalid JSON at that ref), when `run` runs, then it exits 2 with `base_config_unreadable` (or the existing config reason for invalid JSON / schema at that ref), writes no `evidence.jsonl` / `verdict.json`, leaves no `run.claim`, runs no hook and appends no run line. Pinned in `selvedge/tests/test-run.sh`.
- [ ] AC8 — Given `run` (or `run --replay`) is passed `--base <ref>` that differs from the recorded `config_base` (a folder recording `null` or no source included), when it starts, then it exits 2 with the new reason `base_mismatch`, claims nothing and writes nothing; the same `--base` equal to the recorded ref runs normally. The comparison runs before anything is created: for `run` before `claimRun`, for `--replay` in `replayRun` before `initRun` (next to the replay path's recorded-source resolution), so a refused replay creates no folder at all. `run`'s USAGE text documents `--base`. Pinned in `selvedge/tests/test-run.sh`; `base_mismatch` added to `REASONS` and to the closed list pinned by `selvedge/tests/test-env.sh`.

**Docs, validation and release preparation**
- [ ] AC9 — Given the change, when `selvedge/README.md` is read, then the `run` section states which `selvedge.json` a run reads (the recorded `config_base`, the legacy stderr line, the moving-branch trade-off, `--base` as an assertion, and that approving the base hooks with `selvedge env approve --base <ref>` replaces a working-tree approval because the store holds one hooks hash per repo), the freeze-record key list names `config_base`, and the reasons table has a `base_mismatch` row.
- [ ] AC10 — Given Validation 2 (running system), when it is run, then a committed evidence file `selvedge/docs/evidence/run-reads-frozen-base-config.md` contains the commands and output of a real run in a scratch git repo with `selvedge sample-app`, using AC2's buildable recipe: a plan frozen with `--base main` while `main` allows the sample-app origin and a second origin X the plan visits, a later `main` commit that drops X while the working-tree `selvedge.json` keeps (adds back) X, and `selvedge run` refusing X (`BLOCKED host_not_allowed`) while the sample-app criterion runs; it carries the column-0 line `Verdict: PASS for 2026-11-28-081548-selvedge-run-reads-selvedge-json-from-the-base-the-plan-was-frozen-against Validation 2` above that output (no other `Verdict:` line between), and the PR body links to it.
- [ ] AC11 — Given the release step is owner-approved, when the PR is opened, then `selvedge/.claude-plugin/plugin.json`, the selvedge entry in `.claude-plugin/marketplace.json` and `selvedge/CHANGELOG.md` are unchanged (no bump, no tag, no publish, no `changelog.d/` fragment), and the proposed `selvedge/CHANGELOG.md` entry text is written in the evidence file's `## Proposed changelog entry` section for the owner.
- [ ] AC12 — Given the change, when `bash selvedge/tests/run.sh` runs, then it passes.

## Scope widening
- selvedge/docs/evidence/run-reads-frozen-base-config.md
- selvedge/tests/test-env.sh
- accepted: LP-SCOPE 2026-12-18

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

(Applied here: the `REASONS` addition updates its restating copies — the `test-env.sh` closed list and the README reasons table — in the same change; the freeze-record key list in `plan-runs.mjs`'s header and the README is updated with the new key.)

## File Impact Map

| Group | Files to Modify (lines at base) | Files to Create | Confidence |
|-------|----------------|-----------------|------------|
| runner | `selvedge/lib/runner/run.mjs` (573) | — | HIGH |
| freeze record | `selvedge/lib/plan-runs.mjs` (252), `selvedge/lib/plan.mjs` (346) | — | HIGH |
| reasons | `selvedge/lib/env-config.mjs` (461) | — | HIGH |
| tests | `selvedge/tests/test-run.sh` (661), `selvedge/tests/test-replay.sh` (407), `selvedge/tests/test-env.sh` (543) | — | HIGH |
| docs / evidence | `selvedge/README.md` (1457) | `selvedge/docs/evidence/run-reads-frozen-base-config.md` | HIGH |

**Module layout (one home per new responsibility; threshold per `skills/supervisor-readiness/SKILL.md` §"Module layout"):**
- *Reading and checking the recorded config source* (the `config_base` value of a freeze record, legacy vs. recorded, and the freeze.json-vs-freeze-line comparison) → home: `selvedge/lib/plan-runs.mjs` (252, the freeze record's own module and owner of `FREEZE_EVENT`), exported as one helper that `run.mjs` imports. Not appended to `run.mjs`.
- *Using it in the run* (passing `base` to `loadConfig`, `--base` to the hook spawn, the `--base` assertion, the one legacy stderr line) → `selvedge/lib/runner/run.mjs` (573 — appended because `runPlan` / `replayRun` / `runHooks` / `cmdRun` are the single call sites; each edit is a few lines at an existing call, no new function body beyond the flag check).
- *Recording it at freeze* → `selvedge/lib/plan.mjs` (346, passes `flags.base` through `freezeChecked`) and `freezeRun` in `plan-runs.mjs`.
- *`base_mismatch` reason* → `selvedge/lib/env-config.mjs` (461, the one `REASONS` authority).
- *New test legs* → appended to `selvedge/tests/test-run.sh` (661 — the requirement's Validation 1 names this file, and the legs reuse its stub-browser + hook-approval setup in the AC20 block rather than copying it) and `selvedge/tests/test-replay.sh` (407). `test-env.sh` (543) gains one value in an existing literal — no new responsibility.
- No helper is copied: no extract row.

**Total estimated files:** 8 modify + 1 create

### Cited-line premise check

| ref | resolves | premise | deciding line | as of |
|-----|----------|---------|----------------|-------|
| `selvedge/lib/runner/run.mjs:308` | yes | HOLDS (moved to 315) | `const { config, root } = loadConfig({ cwd: runDir });` | tip 2 hours ago, fetched <1h |
| `selvedge/lib/runner/run.mjs:479` | yes | HOLDS (moved to 498) | `const { config, root } = loadConfig({ cwd: frozenDir });` | tip 2 hours ago, fetched <1h |
| `selvedge/lib/env-config.mjs:393` | yes | HOLDS (moved to 435) | `export function loadConfig({ cwd = process.cwd(), base } = {}) {` | tip 2 hours ago, fetched <1h |

## Touched-file invariants

> Grounded at base `ef8f708b29e569e0963a40222cc9c8f3e1100059`. Every worker re-checks the entries for the files in its lanes before hand-back.

- **`selvedge/lib/runner/run.mjs`** — keep: the refusal order in the header (`Refused before anything is written or launched, in this order`) — the new `base_config_unreadable` / `base_mismatch` refusals happen before `const claim = claimRun(runDir);`, so a refused run leaves no `run.claim`; the header is updated to list them in their place. keep: hooks only through the CLI (`spawnSync('bash', [SELVEDGE_BIN, 'env', 'hook', name]`), so approval and remote-origin checks stay env.mjs's — the change only appends `'--base', <ref>` to that argv. keep: `Every reason comes from REASONS in env-config.mjs.` (no string literal reasons). keep: a replay that refuses leaves no folder (`a replay that wrote no evidence leaves nothing behind`). keep: `process.exitCode = await main(` (never `process.exit`). reuse: `loadConfig({ cwd, base })` from env-config.mjs — never a second `git show`; `parseCliArgs(argv, { values: ['replay'], booleans: ['trace', 'non-interactive'] })` gains `'base'` in `values`. mirror: the replay path validates the frozen folder's own freeze line (`assertFreezeLine(repoRoot(frozenDir) || frozenDir, frozenId, planSha256, freeze)`) and the copied `freeze.json` must yield the same `config_base` in `runPlan`. pinned by: `selvedge/tests/test-auth-run.sh` greps `export const RUN_HOOKS = Object.freeze(['reset', 'seed']);` and the `signedInGate` / `validateSignedInCheck` imports — unchanged.
- **`selvedge/lib/plan-runs.mjs`** — keep: `freezeRun never validates` (it only stamps, writes and hashes); `freeze.json` is written with `writeAtomic(path.join(runDir, RUN_FILES.freeze)` before `plan.sha256` is created with `{ flag: 'wx' }`; `FREEZE_SCHEMA_VERSION = 1` (additive key, no bump). mirror: the header's freeze-line key list (`{"event":"freeze", ts, run_id, criteria_sha256, plan_sha256, plan_revision, plan_time_actions,`) and the `record` / `line` objects in `freezeRun` gain `config_base` together; README's freeze.json key list (`plan_time_actions, planner_tokens, planner_token_budget}`) is the restating copy. pinned by: `selvedge/tests/test-plan.sh` reads `j("freeze.json").planner_token_budget === 5000` (unaffected — keys are additive).
- **`selvedge/lib/plan.mjs`** — keep: every freeze goes through `freezeChecked` (lint before hash: `function freezeChecked({ root, runDir, plan, criteria, config, env })`); `cmdFreeze` and `cmdPlan` already load config with `loadConfig({ base: flags.base })` — the same `flags.base` value (or `null`) is what gets recorded; `cmdValidate`'s `pinnedBase(flags)` path is not a freeze and is untouched.
- **`selvedge/lib/env-config.mjs`** — keep: `export const REASONS = Object.freeze({` with key === value for every entry (pinned by `test-env.sh`'s `okVals`); `readBase`'s guard `ref.startsWith('-')` → `not a usable ref` (a recorded ref is passed through `loadConfig`, never to `git` directly). Only change: one `base_mismatch: 'base_mismatch',` entry in the config / usage group.
- **`selvedge/tests/test-run.sh`, `selvedge/tests/test-replay.sh`, `selvedge/tests/test-env.sh`** — keep: hermetic temp `HOME`, temp git repos, stub Playwright (`SELVEDGE_PLAYWRIGHT_MODULE` = `tests/fixtures/stub-playwright.mjs`) and the `finish` / `ok` / `ko` counters; reuse: `newrepo` and hook approval via `A.writeApproval({ root, identity: A.repoIdentity(root), sha256: A.hooksSha256(config.hooks) })` exactly as the AC20 block does (approval for the base hooks is computed from the base config's hooks). Every file still runs under bash 3.2 (no `${arr[@]}` on an empty array under `set -u`). New legs need no real Chromium (host_not_allowed and hooks are decided before Playwright).
- **`selvedge/README.md`** — keep: the reasons table row shape `| \`base_config_unreadable\` | config | ...`; the `run` section (`## \`run\` and \`verdict\``) is edited in place, no release banner added.

## Closed enumerations touched

> Sibling grep at base `ef8f708b29e569e0963a40222cc9c8f3e1100059`: `grep -rnF 'base_config_unreadable' --exclude=CHANGELOG.md selvedge loomwright` → 13 hits in 7 files.

- **`base_mismatch`** (sibling: `base_config_unreadable`) — must be named in:
  - `selvedge/lib/env-config.mjs` — the `REASONS` object (`base_config_unreadable: 'base_config_unreadable',`) — extend.
  - `selvedge/tests/test-env.sh` — the closed `const want = [` list compared with `Object.keys(E.REASONS)` — extend.
  - `selvedge/README.md` — the `## BLOCKED and config reasons` table (`| \`base_config_unreadable\` | config |`) — extend (usage row).
  - `selvedge/lib/comment.mjs` — `e.reason === REASONS.base_config_unreadable` — no change: `comment` reads config by `--base` only and never sees `base_mismatch`.
  - `selvedge/tests/test-comment.sh` — greps `comment.mjs` for named literals — no change: not a REASONS list.
  - `selvedge/tests/test-env.sh` AC3 legs (`grep -qF 'base_config_unreadable'`) — no change: they pin `env check --base`.
  - `loomwright/scripts/ground-truth-verify.sh`, `loomwright/scripts/test-run-ground-truth.sh` — prose / a stub refusal line — no change: Loomwright never passes `--base` to `run` (requirement non-goal).

## Pin mutations

| Pin | Mutation (one line, applied to the code the pin protects) |
|-----|-------------------------------------------------------------|
| `selvedge/tests/test-env.sh` — REASONS closed list | delete `base_mismatch: 'base_mismatch',` in `selvedge/lib/env-config.mjs` |
| `selvedge/tests/test-run.sh` — AC1 freeze records `config_base` | remove the `config_base` key from the `record` object in `freezeRun` (`selvedge/lib/plan-runs.mjs`) |
| `selvedge/tests/test-run.sh` — AC1 an edited `freeze.json` `config_base` is `plan_modified` | drop the `config_base` comparison from `assertFreezeLine` (`selvedge/lib/runner/run.mjs`) |
| `selvedge/tests/test-run.sh` — AC2 working-tree-only origin X `host_not_allowed` under a base-frozen plan (moved `main`) | drop the `base` argument from `runPlan`'s `loadConfig` call (back to `loadConfig({ cwd: runDir })`) |
| `selvedge/tests/test-run.sh` — AC2/AC4 base hook runs, base approval checked | drop the appended `'--base', <ref>` from the `env hook` argv in `runHooks` |
| `selvedge/tests/test-replay.sh` — AC3 replay uses the recorded source | drop the `base` argument from `replayRun`'s `loadConfig` call (back to `loadConfig({ cwd: frozenDir })`) |
| `selvedge/tests/test-run.sh` / `test-replay.sh` — AC6 legacy folder runs with one stderr line | make a missing `config_base` throw instead of falling back to the working tree |
| `selvedge/tests/test-run.sh` — AC7 deleted ref `base_config_unreadable`, no claim | move the recorded-base `loadConfig` call after `claimRun(runDir)` |
| `selvedge/tests/test-run.sh` — AC8 differing `--base` is `base_mismatch` | delete the `--base` vs. recorded comparison in `runPlan` / `replayRun` (`selvedge/lib/runner/run.mjs`) |
| `selvedge/tests/test-run.sh` — AC5 no new stderr line when `config_base` is `null` | print the legacy no-config-source line when `config_base` is `null` as well as when it is absent (`selvedge/lib/runner/run.mjs`) |
| `selvedge/tests/test-run.sh` — AC2 hook-free origin variant: X refused | drop the `base` argument from `runPlan`'s `loadConfig` call (X then runs, as under the base code) |

## Subtask Structure

| # | Title | Acceptance Criteria Subset | Est. Files (modify/create) | Skills | Status |
|---|-------|---------------------------|---------------------------|--------|--------|
| 1 | Record the config source at freeze; `run` / `run --replay` / hooks read it | all | 8 modify, 1 create | `skills/unit-testing/SKILL.md`, `skills/error-handling/SKILL.md` | LAUNCHABLE |

### Subtask Contracts

```yaml
# Subtask 1
provides:
  - {kind: "symbol", path: "selvedge/lib/env-config.mjs", name: "base_mismatch"}
  - {kind: "symbol", path: "selvedge/lib/plan-runs.mjs", name: "config_base"}
  - {kind: "symbol", path: "selvedge/lib/runner/run.mjs", name: "config_base"}
  - {kind: "symbol", path: "selvedge/tests/test-run.sh", name: "config_base"}
  - {kind: "symbol", path: "selvedge/tests/test-replay.sh", name: "config_base"}
  - {kind: "symbol", path: "selvedge/tests/test-env.sh", name: "base_mismatch"}
  - {kind: "symbol", path: "selvedge/README.md", name: "base_mismatch"}
  - {kind: "file", path: "selvedge/docs/evidence/run-reads-frozen-base-config.md"}
requires: []
lanes:
  - "selvedge/lib/runner/run.mjs"
  - "selvedge/lib/plan.mjs"
  - "selvedge/lib/plan-runs.mjs"
  - "selvedge/lib/env-config.mjs"
  - "selvedge/tests/test-run.sh"
  - "selvedge/tests/test-replay.sh"
  - "selvedge/tests/test-env.sh"
  - "selvedge/README.md"
  - "selvedge/docs/evidence/run-reads-frozen-base-config.md"
external_requires:
  - "git (git show <ref>:selvedge.json, already used by loadConfig)"
  - "node >= 18"
```

## Context Pack

### Pack 1
- check: bash selvedge/tests/run.sh
- selvedge/lib/runner/run.mjs:1-40 — header: refusal order and the hook paragraph to update
- selvedge/lib/runner/run.mjs:275-296 — `runHooks`: the `env hook` spawn that gains `--base`
- selvedge/lib/runner/run.mjs:242-259 — `assertFreezeLine`: where the `config_base` comparison joins the plan_sha256 check
- selvedge/lib/runner/run.mjs:306-325 — `runPlan`: the `loadConfig({ cwd: runDir })` call and the claim that must follow it
- selvedge/lib/runner/run.mjs:490-517 — `replayRun`: `loadConfig({ cwd: frozenDir })` and the freeze.json copy
- selvedge/lib/runner/run.mjs:524-538 — `cmdRun`: flag parsing (`--base`) and USAGE
- selvedge/lib/plan-runs.mjs:204-251 — `freezeRun`: the `record` and freeze `line` that gain `config_base`
- selvedge/lib/plan.mjs:178-190 — `freezeChecked`: pass the base through
- selvedge/lib/plan.mjs:228-250 — `cmdFreeze` / `cmdPlan`: `loadConfig({ base: flags.base })`
- selvedge/lib/env-config.mjs:20-68 — `REASONS`
- selvedge/lib/env-config.mjs:409-460 — `readBase` / `loadConfig({ cwd, base })`
- selvedge/lib/env.mjs:329-350 — `cmdHook`: how `--base` drives approval of the base hooks
- selvedge/tests/test-run.sh:344-396 — AC20 hook arms: the repo + approval setup to reuse
- selvedge/tests/test-replay.sh:268-300 — AC22/AC24 replay arms
- selvedge/tests/test-env.sh:92-100 — the REASONS closed list
- selvedge/README.md:670-690 — freeze.json key list
- selvedge/README.md:879-1000 — `run` section (and `--replay`)
- selvedge/README.md:1332-1390 — reasons table

## Parallelism Analysis

single-agent (no fan-out)

### Batch Plan
- **Recommended workers:** 1
- **Estimated batches:** 1

## Skill References

| Subtask | Skills |
|---------|--------|
| 1 | `skills/unit-testing/SKILL.md`, `skills/error-handling/SKILL.md` |

## Risk Assessment

| Risk | Impact | Mitigation |
|------|--------|------------|
| Feasibility (Phase 2.5): two needed files are outside the requirement's `## Touches` (`selvedge/tests/test-env.sh`, `selvedge/docs/evidence/run-reads-frozen-base-config.md`) | MEDIUM | Recorded under `## Scope widening` for the coordinator's re-gate; both are tiny and selvedge-only |
| Older frozen folders keep the working-tree read until re-planned | LOW | AC6's single stderr line makes it visible; README says so |
| A branch ref that moves between plan and run reads the moved branch | LOW | Documented; still never the PR head; pass a sha to `--base` to pin |
| `freeze.json` is not hashed, so "covered by the freeze" relies on the runs.jsonl freeze line | MEDIUM | `assertFreezeLine` compares presence and value of `config_base` in both records (AC1 pins change and deletion); same trust model as the existing plan_sha256 check |
| Approval of base hooks: a repo that approved only the working-tree hooks now gets `env_hooks_unapproved` under a base-frozen plan; and since the approval store keeps one hooks hash per repo, approving the base hooks replaces a working-tree approval | MEDIUM | Intended (AC4); README (AC9) tells the owner to approve the base hooks (`selvedge env approve --base <ref>`) and states the one-slot trade-off |
| The "added origin" scenario cannot be frozen literally (freeze lint `origin_not_allowed` refuses step origins the base does not allow) | MEDIUM | AC2/AC3/AC10 use the buildable moved-`main` recipe (plan review attempt 1); the run-time browser guard refusing a redirect to a working-tree-only origin is the real-browser counterpart and may be added as an optional leg |
| Accidental Selvedge release in the PR | HIGH | AC11: no version / marketplace / CHANGELOG edit; changelog text goes to the evidence file; the run parks at the release step for the owner |
| test-run.sh is past the module-layout threshold (661 lines) | LOW | Legs reuse the AC20 setup; named by the requirement's Validation 1 |

## Configuration
- **Workers:** 1
- **Mode:** single-agent
- **Estimated batches:** 1
- **Base Branch:** main

## Handoff
```
/supervisor job: .supervisor/jobs/pending/2026-12-17-selvedge-run-reads-frozen-base-config.md
```

## Outcome
- **Status:** completed_with_escalation
- **Completed:** 2026-12-18T08:25:14Z
- **PR:** https://github.com/vikashruhilgit/loomwright/pull/1245
- **Branch:** feature/selvedge-run-reads-frozen-base-config
- **Files changed:** 12
- **Heal loop ran:** true
- **Heal decision:** ESCALATED
- **Heal iterations:** 3
- **Heal reason:** needs_human
- **Heal remaining issues:** 2
- **Red team advisory:** disabled
- **Until-mergeable dispatched:** false
- **Test guard:** armed
- **Summary:** run / run --replay / hooks read selvedge.json from the freeze-recorded config_base; --base is an assertion (base_mismatch); legacy folders print one line. 3 heal rounds (all reviewer PASS with MEDIUM findings at the floor) fixed doc over-claims (budgets, hooks), duplicated test helpers, and the approve hint missing --base. Escalated: Loomwright ground-truth docs still say run has no --base — fixing needs a loomwright/ edit + changelog.d fragment, which AC11 / D19 forbid in this selvedge-only PR (owner decides: follow-up PR or widen); the final fix (approve hint) was not re-reviewed (cap reached).

## Not verified
- **loomwright verify: kind (ground-truth-verify.sh) invoking selvedge run** — not run; never passes --base (subtask 1)
- **selvedge run --replay against the real sample app in Chromium** — stub browser only (subtask 1)
