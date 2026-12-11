# Supervisor Job: A held lane checks for requirement drift before it builds

## Environment
- **Project:** loomwright (lane clone `automate-2026-12-09-005520/L6`)
- **CLAUDE.md:** ✓ Found (fresh)
- **Git:** clean (0 files), branch: main
- **GitHub CLI:** ✓ Authenticated
- **Blockers:** 0 | **Warnings:** 0
- **Source requirement:** .supervisor/requirements/2026-11-21-045234-held-lane-checks-requirement-drift-before-it-builds.md
- **Base commit:** 48b5ab8e93de066a8e2e72d58d9ad57f9e1a4144

## Feasibility

| # | Check | Verdict | Detail |
|---|-------|---------|--------|
| 1 | Tech Stack Compatibility | GO | bash 3.2 + git + jq scripts, the same stack as every touched file |
| 2 | Dependency Availability | GO | nothing new: `git fetch` / `git cat-file` / `git hash-object`, `meta-sync.sh pull`, `setup-memory.sh mode` all exist |
| 3 | Architecture Fit | GO | reuses the scope re-gate (`scope_hold` park, `lane-scope-check` / `lane-scope-decide`, the Stop guard, the `--inbox` rows) rather than adding a park reason |
| 4 | Scope vs Supervisor Capability | CAUTION | 18 files (14 modify, 4 create) — past the context-bound bound, so the brief splits into 4 subtasks |
| 5 | Hard Blockers | CAUTION | two files outside the requirement's `## Touches` (`automate-lanes.d/drift.sh`, `test-automate-lanes-modules.sh`), recorded under `## Scope widening` for the coordinator's re-gate |

**Overall Verdict:** CAUTION

## Task
**Goal:** In a `/automate --parallel N` lane, record which version of the item's requirement each Launch Pad save was planned from, and refuse to build (at `lane-scope-check`, `lane-scope-decide continue` and every entry into the driver's RUN step) when the requirement on the metadata branch has changed since, until the owner answers a new human-only drift question (Revise / Continue anyway / Defer).

**Problem Statement:**
An owner running `/automate --parallel N` in branch mode needs a lane to stop before it builds when its requirement was rewritten on the metadata branch after its brief was saved, because today nothing compares the requirement after `lane-create`'s one `meta-sync pull`.
Currently the Launch Pad save records only the brief path. `lane-scope-check` compares only file sets, and `ns_run` refuses only `no_pr_stop` / `scope_hold`. In #964, a lane released with `continue` built, drained and parked `ready_for_release` on a superseded requirement. The first signal was `lane-convert-ready`'s meta-push conflict at wave end.
Success looks like this: a drifted held lane shows a `drift — …` line instead of `clear`. Continuing it needs the owner's named `AUT-DRIFT` answer. Every resume path into RUN parks a drifted lane `scope_hold` with the drift named.

**Design (binding for every subtask — the shared contract):**
- **Version** = `git hash-object --stdin` over the *normalized* requirement text, printed as its first 12 hex chars. Normalization drops everything from the first column-0 `<!-- loomwright:requirement-closeout -->` line to EOF, every column-0 `## Status:` line, and a `- **PR:** ` line directly after a `## Status:` line. A close-out stamp or status rewrite on the metadata branch is then not drift (the requirement's "noisy drift line" risk). Every other byte counts.
- **Reference copy:** branch mode on (`_lanes_meta_branch <lane>` prints `<Y>`): `git -C <lane> fetch -q origin +refs/heads/<Y>:refs/loomwright/req-drift/<Y>` (a private ref, never `FETCH_HEAD`, which `lane-scope-decide serialize` uses), then `git -C <lane> cat-file blob refs/loomwright/req-drift/<Y>:<item>`. Branch mode off: the primary checkout's `<LN_PRIMARY>/<item>`. Fetch failure, a missing path, an unknown mode or an unreadable file ⇒ `unreadable`.
- **Recorded version:** a lane-run-file `## Progress` line `requirement version <v12> planned from <item>`, written by the driver right after its pinned `launch-pad saved <brief>` line. The `launch-pad saved ` line itself is never changed: `ns_segment_brief` and `_lanes_sg_brief` read `substr(x, 18)` of it. Read back as the last such line in the current segment (after the last `picked` or `scope re-gate released (revise` line). None ⇒ `unrecorded`.
- **Accepted drift:** `lane-scope-decide continue --gate AUT-DRIFT` writes its release line as `scope re-gate released (continue — superseded requirement <old>..<new>)`. A later read of the same exact pair in the same segment is `accepted`. A different `<new>` is new drift.
- **One reader, two callers:** `automate-lanes.sh lane-req-drift <lane_dir>` (READ-ONLY, exit 0; exit 1 on usage or not a lane) prints ONE line: `same <v>` | `accepted <old>..<new>` | `drift <old>..<new>` (`<old>` = `unrecorded` when no version line exists) | `unreadable — <why>`. `automate-lanes.sh lane-req-version <lane_dir>` prints the lane's own copy's version (exit 1 when unreadable). Both live in a new module `automate-lanes.d/drift.sh`. `lane-scope-check` and the driver call the same reader, and neither computes a hash itself.
- **Park, not a new reason:** a drifted RUN entry parks `pause_reason: scope_hold`, the existing reason, so `_lanes_scope_held`, the Stop guard, `lane-status --inbox` and `lane-scope-decide`'s `scope_hold` precondition all apply unchanged. The `## Progress` line is `scope_hold — requirement drift <old>..<new> (<item>); held before the Supervisor phase for the coordinator's drift question (lane-scope-check)`, or `scope_hold — requirement unreadable — <why>; …`. No `pause_reason` enum value is added.
- **Gate:** a new catalog code `AUT-DRIFT`, `human-only`, labels `Revise|Continue anyway|Defer`, answered through `lane-scope-decide`. `--gate` becomes repeatable and accepts `AUT-OVERLAP|LP-SCOPE|AUT-DRIFT`. `continue` on a drifted lane needs `--gate AUT-DRIFT`, plus `--gate AUT-OVERLAP` when the file-set check is not `clear`. On an `unreadable` requirement, `continue` is refused even with a gate: the lane stays held until a re-check reads, or the owner chooses Defer.

## Design decisions
- decision: where the requirement-version reader (normalize, hash, fetch the reference copy, compare with the recorded line) lives
  chosen: a new module `loomwright/scripts/automate-lanes.d/drift.sh`, sourced by `automate-lanes.sh` before `scope`, exposing `lane-req-version` / `lane-req-drift`
  rejected: append to `automate-lanes.d/scope.sh` — reversibility partial: scope.sh (481 lines at base) would pass the 500-line module-layout threshold, and it would mix a requirement-content concern into the file-set re-gate
  rejected: compute it inside `automate-next-step.sh` — fits the module layout `no` (5273 lines at base) and blast radius partial: `lane-scope-check` would need a second copy of the reader
  evidence: `wc -l` at base: scope.sh 481, automate-next-step.sh 5273; `test-automate-lanes-modules.sh` derives MODS from the `_lanes_source <name> ||` lines (`MODS="$(sed -n 's/^_lanes_source …`) and checks every module stays within 800 lines, and checks it against its own closed copy `MODS_WANT="common create … phase scope"` (sourced list, files on disk, header map), so a new module needs `drift` added to `MODS_WANT` in source order plus its two arms in `ARMS` — no new harness. The metadata branch stores the requirement at the same path (`git ls-tree -r --name-only origin/loomwright-meta` lists `.supervisor/requirements/2026-11-21-045234-…md`)
  rejected: reuse `ns_item_cksum` (automate-next-step.sh, `cksum < "$ITEM"`) — fits the module layout `no` (it lives in the 5273-line driver, which `lane-scope-check` cannot call), and its raw `cksum` applies no close-out/`## Status:` normalization, so it cannot match the metadata-branch blob
  revisit when: a second non-lane caller (a sequential `/automate` run) needs the drift check, so the reader belongs outside `automate-lanes.d/`
  status: confirmed

## Acceptance Criteria
**Happy path**
- [ ] 1. Given a lane's Launch Pad phase saves a brief, when the driver records the save, then a script (never a model) also records which version of the item's requirement the brief was planned from: the `requirement version <v12> planned from <item>` `## Progress` line, written from `automate-lanes.sh lane-req-version`. `lane-scope-check` and the RUN step read it back.
- [ ] 2. Given a held lane (`scope_hold`) whose requirement on `origin/<meta-branch>` differs from the recorded version, when the coordinator runs `lane-scope-check <lane>`, then it prints `drift — <requirement> changed since the brief was saved (<old>..<new>)` and does not print `clear`.
- [ ] 3. Given that drift, when the coordinator puts it to the owner, then the question (`AUT-DRIFT`) offers Revise (re-plan with the current requirement), Continue anyway, and Defer. It is human-only: no lane policy and no `auto` tier answer can settle it.
- [ ] 4. Given the owner picks Revise, when `lane-scope-decide <lane> revise --gate AUT-DRIFT` runs, then the lane's requirement copy is first refreshed from `origin/<meta-branch>` (`meta-sync pull --branch <Y> --root <lane>`; with branch mode off, a copy of the primary's file), so the new Launch Pad phase reads the current text. A failed refresh releases nothing. The recorded version is replaced at that phase's save.
- [ ] 5. Given the owner picks Continue anyway, when `lane-scope-decide <lane> continue` runs on a drifted lane, then it is accepted only with `--gate AUT-DRIFT` named on the command line. Without it the command is refused, exits non-zero and writes nothing. When accepted, one lane line (`scope re-gate released (continue — superseded requirement <old>..<new>)`) and one parent line (`scope re-gate: <lane> continue on a superseded requirement <item> (<old>..<new>)…`) record that the lane continues on a superseded requirement.
- [ ] 6. Given a lane whose requirement has not changed, when `lane-scope-check` runs, then its output is the same as today: no drift line, and `clear` when nothing else is found.

**Resume paths (every way into the build)**
- [ ] 7. Given a lane with a recorded version, when the driver's RUN step starts through any path (`lane-scope-decide continue`, `lane-launch --continue`, `lane-launch --resume-run`, an answer resume, a stall resume, or a checkpointed Supervisor run resuming), then it compares the requirement first, before it writes anything (before the config suppress). On drift without the owner's recorded Continue anyway, it starts nothing and parks the lane `scope_hold` with the `scope_hold — requirement drift <old>..<new> …` line. The coordinator sees that reason in `lane-status --inbox` as an `AUT-DRIFT` row and puts the same question to the owner.
- [ ] 8. Given the owner already chose Continue anyway for this drift (same old..new pair), when the lane resumes later, then it is not asked again. A further change to the requirement (a new `<new>`) is new drift and is asked again.

**Fail closed**
- [ ] 9. Given the metadata branch cannot be fetched, or the requirement is missing on it, when the check runs, then it reads `unreadable — …` (never `clear`, never "no drift") and the lane stays held: `lane-scope-check` prints the `unreadable — requirement …` line, RUN parks, and `continue` is refused.
- [ ] 10. Given a brief saved before this change, so no version was recorded, when the check runs, then it reports the version as `unrecorded` and treats it as drift to ask about (`drift — … (unrecorded..<new>)`). It never treats it as a match.
- [ ] 11. Given a `--non-interactive` run, or a coordinator that cannot ask, when drift is found, then the lane stays held, no decision is recorded, and the existing Stop guard (`guard-lane-wait-armed.sh`) keeps the coordinator from ending its turn as if the lane were decided. Its block reason names `AUT-DRIFT`.

**Catalog and mirrors**
- [ ] 12. Given the new drift question, when the PR lands, then `docs/LANE_GATES.md` (catalog row, regenerated by `lane-policy.sh catalog --markdown`), `docs/ARCHITECTURE_CONTRACTS.md` §"Question-gate inventory" (can't-ask row; the §"Single write" row also names revise's requirement refresh as a coordinator write into the lane), `lane-policy.sh` (human-only), `skills/automate-loop/lanes.md` (the coordinator's scope re-gate step 8a) and `automate-lanes.sh`'s usage header all name it in the same change.

**Evidence**
- [ ] 13. Given the running-system Validation step 5, when the sandbox run is done, then a committed evidence file `docs/evidence/held-lane-requirement-drift.md` contains the commands and output (the drift line, the refused `continue`, the Revise re-plan reading the new text) under the column-0 line `Verdict: PASS for 2026-11-21-045234-held-lane-checks-requirement-drift-before-it-builds Validation 5`. The PR body links to it.

## Executable Acceptance
- corpus-task: doc-currency-green
- corpus-task: version-consistent

## Configuration
- **Workers:** 2
- **Mode:** parallel
- **Estimated batches:** 3
- **Base Branch:** main
- **Split reason:** context-bound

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
- `loomwright/scripts/automate-lanes.d/drift.sh` — the new module holding the one requirement-version reader (Design decisions)
- `loomwright/scripts/test-automate-lanes-modules.sh` — its closed `ARMS` list must name the two new subcommand arms and its closed `MODS_WANT` list must name `drift` (before `scope`)
- accepted: LP-SCOPE 2026-12-10

## File Impact Map

| Group | Files to Modify (lines at base) | Files to Create | Confidence |
|-------|----------------|-----------------|------------|
| reader + catalog | `loomwright/scripts/automate-lanes.sh` (474), `loomwright/scripts/test-automate-lanes-modules.sh` (313), `loomwright/scripts/lane-policy.sh` (479), `loomwright/scripts/test-lane-policy.sh` (857 — the policy suite's own pin block, beside `(ov)`), `loomwright/docs/LANE_GATES.md` (105, generated) | `loomwright/scripts/automate-lanes.d/drift.sh` | HIGH |
| coordinator re-gate | `loomwright/scripts/automate-lanes.d/scope.sh` (481 — only the decide/check wiring and the inbox row; the reader lives in drift.sh), `loomwright/scripts/automate-lanes.d/status.sh` (475), `loomwright/scripts/guard-lane-wait-armed.sh` (177), `loomwright/scripts/test-automate-lanes.d/08-scope-regate.sh` (549 — Validation 1 names this part; it is the scope re-gate's own test part with its fixture), `loomwright/skills/automate-loop/lanes.md` (127), `loomwright/docs/ARCHITECTURE_CONTRACTS.md` (1063 — the single authority for the inventory and Single-write rows), `loomwright/docs/prompt-token-budgets.json` (only if `check-token-budget.sh` fails) | — | HIGH |
| driver | `loomwright/scripts/automate-next-step.sh` (5273 — two call sites inside `ns_plan_result` and `ns_run`, the one RUN choke point; no logic beyond the calls), `loomwright/scripts/test-automate-next-step.sh` (3192 — only the `TNS_PARTS` / `TNS_GROUPS` lists and one `pg_want` line) | `loomwright/scripts/test-automate-next-step.d/21-held-lane-requirement-drift.sh` | HIGH |
| evidence + release | — | `docs/evidence/held-lane-requirement-drift.md`, `changelog.d/held-lane-requirement-drift.md` | MEDIUM |

New responsibilities, one home each: the version/compare reader → `automate-lanes.d/drift.sh` (CREATE). The drift line and the gate wiring → `scope.sh` (the re-gate's decision authority). The save record and the RUN guard → `automate-next-step.sh` call sites only. The driver tests → `test-automate-next-step.d/21-…` (CREATE). The scope re-gate drift tests → `08-scope-regate.sh` (named by Validation 1).

`loomwright/scripts/automate-lanes.d/launch.sh` (in Touches) needs no change: `lane-launch --continue` / `--resume-run` both re-enter the driver, and the RUN guard in `ns_run` covers them (AC 7, tested in part 21).

> **Validator-owned surfaces:** `check-token-budget.sh` (lanes.md under the `automate-loop` skill-dir budget), `check-doc-currency.sh`, `check-prompt-history-refs.sh` (lanes.md is a runtime prompt — no history references), `test-citation-drift.sh` (no new bare `file:N` citations in committed prose), and `test-lane-policy.sh` cat7/cat9 (LANE_GATES.md must equal `catalog --markdown` byte-for-byte).

## Touched-file invariants

> Grounded at base `48b5ab8e93de066a8e2e72d58d9ad57f9e1a4144`. Every worker re-checks the entries for the files in its lanes before hand-back.

- **`loomwright/scripts/automate-next-step.sh`** — keep: the pinned save line is written FIRST and stays byte-identical (`ns_once once_pl_saved ns_progress "$(ns_ts) launch-pad saved $brief" || return 1`), because the readers take `substr(x, 18)` of it. Write the version line after it, guarded by `ns_lane`. Keep: the existing RUN refusals stay ahead of the new check (`[ "$(ns_pause_reason)" != scope_hold ] || {`). RUN writes nothing before the drift check (it sits before `config-suppress`). Reuse: `ns_run_park` with `scope_hold` (as the save-time park `ns_run_park plan-result scope_hold` does) and `ns_lane()` (`ns_lane() { [ -e "$ROOT/.supervisor/lane.json" ]; }`). A non-lane run never calls the reader. Mirror: the `scope_hold — ` Progress-line prefix that `_lanes_scope_held` resets on (`if (index(x, "scope_hold — ") == 1)`). Pinned by: `test-automate-next-step.d/05-fresh-phases.sh` (scope_hold save park) and `test-automate-lanes.d/08-scope-regate.sh`.
- **`loomwright/scripts/automate-lanes.d/scope.sh`** — keep: `lane-scope-check` is READ-ONLY and exits 0. `clear` prints only when no other line did (`[ "$SG_KIND" != clear ] || echo clear`). Every refusal writes nothing (`_sgr() { echo "lane-scope-decide: refused — $LN_LANE — $1"; return 1; }`). `continue` without an owner command stays `BLOCKED` exit 3. Keep: `_lanes_scope_held` stays fail-SAFE and network-free (the Stop guard calls it at every turn end), so the inbox row tells a drift hold from a plain hold by the last `scope_hold — ` line text, never by fetching. Reuse: `_lanes_sg_release`, `_lanes_sg_parent`, `_lanes_meta_branch`, and `$META_SYNC` (`bash "$META_SYNC" pull --branch "$mb" --root "$C"`, create.sh's call) for Revise's refresh. Mirror: `_lanes_scope_inbox_rows` reads labels from the catalog (`$1 == "AUT-OVERLAP" { print $3 }`), so the AUT-DRIFT row reads `AUT-DRIFT`'s labels the same way. Pinned by: `test-automate-lanes.d/08-scope-regate.sh` and `scripts/fixtures/lane-status-json/inbox.golden` (non-drift row unchanged).
- **`loomwright/scripts/automate-lanes.sh`** — keep: modules are listed by name, never globbed (`_lanes_source scope || { return 1 2>/dev/null || exit 1; }`). Add `_lanes_source drift || …` with its `# >>> automate-lanes.d/drift.sh` / `# <<<` markers before `scope`, and a `- drift.sh:` line in the `# Modules (sourced in this order from automate-lanes.d/):` map in source order. New arms go beside `lane-scope-check) lanes_scope_check "$@" ;;`. Pinned by: `test-automate-lanes-modules.sh` (ARMS, module map, loader).
- **`loomwright/scripts/lane-policy.sh`** — keep: human-only rows are never answered (`_lp_row AUT-OVERLAP  human-only 'Serialize|Continue in parallel|Defer to next wave|Revise'`). Add `AUT-DRIFT` beside it in the same `_lp_row` form. Pinned by: `test-lane-policy.sh` (cat7/cat9 byte equality with LANE_GATES.md; the `(ov)` block is the model for the new block).
- **`loomwright/scripts/guard-lane-wait-armed.sh`** — keep: fail-SAFE, always exit 0, `{}` on any error. Its hooks.json leaf keeps `|| true`. Writes nothing (`# FAIL SAFE: this is a reminder, not a correctness gate`). Fired by: the hooks.json `Stop` group (every main-thread turn end). Only the REASON text gains the AUT-DRIFT clause, and the existing needles stay (`with no scope re-gate decision:`). Pinned by: `test-guard-lane-wait-armed.sh`, `test-automate-lanes.d/08-scope-regate.sh`.
- **`loomwright/scripts/automate-lanes.d/status.sh`** — keep: the `lane-wait: act —` line stays one line. Only add the drift handling beside `scope_hold ⇒ the scope re-gate`. Pinned by: `test-automate-lanes-modules.sh`.
- **`loomwright/scripts/test-automate-lanes-modules.sh`** — keep: `ARMS=` (lanes_main arm order) and `MODS_WANT="common create launch relay remove notify-guards status-read park-leaks status evidence readiness wave phase scope"` (source order) are closed lists: extend both, never glob; every module stays within its 800-line check; the check-5/check-6 proofs are pinned to SPLIT_SHA and must not be touched.
- **`loomwright/scripts/test-lane-policy.sh`** — keep: cat7/cat9 byte equality of LANE_GATES.md with `catalog --markdown` (`(cat9) the embedded block is byte-identical`); the new `(dr)` block copies the `(ov)` block's shape including its own mutant leg (`MUT_OV`).
- **`loomwright/scripts/test-automate-lanes.d/08-scope-regate.sh`** — keep: runs only via `test-automate-lanes.sh` (`run via test-automate-lanes.sh, never standalone`); existing SC*/scope re-gate legs stay byte-unchanged so the non-drift output is proven unchanged (AC 6); the new metadata-branch fixture is a scratch bare origin whose branch is written through `meta-sync.sh` (or a stub matching its path layout), never the real network.
- **`loomwright/scripts/test-automate-next-step.sh`** — keep: every part is listed by name in `TNS_PARTS=` and grouped in `TNS_GROUPS=`, plus one `pg_want <part> && tns_part <part> && . "$TNS_D/<part>.sh"` line.

## Closed enumerations touched

> Sibling grep at base `48b5ab8e`: `git grep -c AUT-OVERLAP -- ':!CHANGELOG.md'` → 79 hits in 15 files; `git grep -n lane-scope-check` → 15 files.

- **`AUT-DRIFT`** (sibling: `AUT-OVERLAP`) — must be named in:
  - `loomwright/scripts/lane-policy.sh` — the catalog rows (`_lp_row AUT-OVERLAP  human-only`) — extend.
  - `loomwright/docs/LANE_GATES.md` — generated catalog table (`| \`AUT-OVERLAP\` | human-only |`) — extend (regenerate).
  - `loomwright/docs/ARCHITECTURE_CONTRACTS.md` — §"Question-gate inventory" row (`/automate --parallel` scope re-gate (`AUT-OVERLAP`, human-only`) — extend.
  - `loomwright/scripts/automate-lanes.d/scope.sh` — the `--gate` allow-list (`case "$gate" in ''|AUT-OVERLAP|LP-SCOPE) ;;`) and its usage/die texts — extend.
  - `loomwright/scripts/automate-lanes.sh` — usage header (`[--gate AUT-OVERLAP|LP-SCOPE]`) — extend.
  - `loomwright/scripts/automate-lanes.d/status.sh` — the `lane-wait: act —` text (`AUT-OVERLAP asked when it is not clear`) — extend.
  - `loomwright/scripts/guard-lane-wait-armed.sh` — REASON (`ONE AUT-OVERLAP question to the owner`) — extend.
  - `loomwright/skills/automate-loop/lanes.md` — step 8a — extend.
  - `loomwright/scripts/test-lane-policy.sh`, `loomwright/scripts/test-automate-lanes.d/08-scope-regate.sh` — tests — extend.
  - `loomwright/docs/result-schemas/lane-status-json.md`, `loomwright/scripts/fixtures/lane-status-json/inbox.golden`, `loomwright/scripts/test-automate-lanes.d/10-mcp-connectors.sh` — no change: worked examples of a plain overlap row, still valid.
  - `CHANGELOG.md`, `docs/evidence/lane-scope-regate-held-lane.md` — no change: history.
- **`lane-req-version` / `lane-req-drift`** (sibling: `lane-scope-check`) — must be named in:
  - `loomwright/scripts/automate-lanes.sh` — `lanes_main` arms and usage header — extend.
  - `loomwright/scripts/test-automate-lanes-modules.sh` — `ARMS="lane-create:lanes_create …` — extend.
- **`drift`** (module; sibling: `scope`) — must be named in:
  - `loomwright/scripts/test-automate-lanes-modules.sh` — `MODS_WANT="common create … phase scope"` — extend (insert `drift` before `scope`).
  - `loomwright/scripts/automate-lanes.sh` — the `_lanes_source` loader lines + markers and the `# Modules (sourced in this order …)` map — extend.
  - `loomwright/docs/*`, `loomwright-lanes/hooks/register.tsx`, `guard-lane-wait-armed.sh` — no change: they name `lane-scope-check` as the coordinator's command, which still prints the drift line.
- **`21-held-lane-requirement-drift`** (sibling: `20-push-retry`) — `loomwright/scripts/test-automate-next-step.sh` `TNS_PARTS=` / `TNS_GROUPS=` (group 4) / the `pg_want 20-push-retry` line list — extend.
- **`pause_reason`** — no new value: drift parks reuse `scope_hold` (`CURRENT_PAUSE_ENUM` in `automate-helpers.d/runfile.sh`, `docs/result-schemas/automate-run.md` and `skills/automate-loop/run-file.md` stay unchanged).

## Pin mutations

| Pin | Mutation (one line, applied to the code the pin protects) |
|-----|-------------------------------------------------------------|
| `loomwright/scripts/test-lane-policy.sh` — (dr) AUT-DRIFT is human-only with `Revise\|Continue anyway\|Defer` | flip `human-only` → `allowed` on the `_lp_row AUT-DRIFT` line in `loomwright/scripts/lane-policy.sh` |
| `loomwright/scripts/test-automate-lanes.d/08-scope-regate.sh` — changed requirement ⇒ `drift — …` and no `clear` | delete the line that prints `drift — ` in `loomwright/scripts/automate-lanes.d/scope.sh` |
| `08-scope-regate.sh` — unchanged requirement ⇒ output identical to today (`clear`) | make the reader in `loomwright/scripts/automate-lanes.d/drift.sh` print `drift` when old = new (the pin must go red) |
| `08-scope-regate.sh` — unfetchable meta branch ⇒ `unreadable — …`, never `clear` | map a failed `git fetch` to `same` in `loomwright/scripts/automate-lanes.d/drift.sh` |
| `08-scope-regate.sh` — a status-only or close-out-only change on the metadata branch ⇒ `clear` (normalization) | drop the `## Status:` / close-out normalization in `loomwright/scripts/automate-lanes.d/drift.sh` |
| `08-scope-regate.sh` — `continue --gate AUT-DRIFT` on an `unreadable` requirement ⇒ refused, nothing written | delete the unreadable refusal in `lanes_scope_decide`'s `continue)` arm in `loomwright/scripts/automate-lanes.d/scope.sh` |
| `08-scope-regate.sh` — no recorded version ⇒ `drift — … (unrecorded..<new>)` | treat an empty recorded version as `same` in `loomwright/scripts/automate-lanes.d/drift.sh` |
| `08-scope-regate.sh` — `continue` on drift without `--gate AUT-DRIFT` ⇒ refused, non-zero, nothing written | delete the AUT-DRIFT refusal in `lanes_scope_decide`'s `continue)` arm in `loomwright/scripts/automate-lanes.d/scope.sh` |
| `08-scope-regate.sh` — `continue --gate AUT-DRIFT` ⇒ the lane release line and the parent superseded line | drop the `superseded requirement` tail from the continue release in `loomwright/scripts/automate-lanes.d/scope.sh` |
| `08-scope-regate.sh` — `revise --gate AUT-DRIFT` refreshes the lane copy before the release | delete the `$META_SYNC" pull` call in `lanes_scope_decide`'s `revise)` arm in `loomwright/scripts/automate-lanes.d/scope.sh` |
| `08-scope-regate.sh` — a drift hold blocks the coordinator's turn end (Stop guard) and the inbox row reads `AUT-DRIFT` | flip `AUT-DRIFT` → `AUT-OVERLAP` in the drift inbox row in `loomwright/scripts/automate-lanes.d/scope.sh` |
| `loomwright/scripts/test-automate-next-step.d/21-held-lane-requirement-drift.sh` — the save writes `requirement version <v12> planned from <item>` | delete the `requirement version` progress append in `ns_plan_result` in `loomwright/scripts/automate-next-step.sh` |
| `21-…` — RUN on a drifted lane starts nothing and parks `scope_hold — requirement drift` | delete the `lane-req-drift` check in `ns_run` in `loomwright/scripts/automate-next-step.sh` |
| `21-…` — a recorded Continue anyway for the same pair lets RUN start | treat `accepted` like `drift` in `ns_run` in `loomwright/scripts/automate-next-step.sh` |
| `21-…` — a newer change after an accepted pair parks again | match the accepted line on `<old>` only (ignore `<new>`) in `loomwright/scripts/automate-lanes.d/drift.sh` |

## Subtask Structure

| # | Title | Acceptance Criteria Subset | Est. Files (modify/create) | Skills | Status |
|---|-------|---------------------------|---------------------------|--------|--------|
| 1 | Drift reader module + `AUT-DRIFT` catalog gate | 1 (reader half), 3, 9 (reader), 10 (reader), 12 (lane-policy, LANE_GATES, usage header) | 5 modify, 1 create | `skills/unit-testing/SKILL.md` | LAUNCHABLE |
| 2 | Coordinator scope re-gate: drift line, `--gate AUT-DRIFT`, Revise refresh, inbox row, Stop guard, docs | 2, 4, 5, 6, 9, 10, 11, 12 (lanes.md, ARCHITECTURE_CONTRACTS) | 7 modify, 0 create | `skills/unit-testing/SKILL.md` | BLOCKED (by #1) |
| 3 | Driver: record the version at the save; RUN drift guard | 1, 7, 8 | 2 modify, 1 create | `skills/unit-testing/SKILL.md` | BLOCKED (by #1) |
| 4 | Running-system evidence + changelog fragment | 13 | 0 modify, 2 create | `skills/automate-loop/SKILL.md` | BLOCKED (by #2, #3) |

## Subtask Contracts

```yaml
# Subtask 1 — drift reader module + AUT-DRIFT gate (LAUNCHABLE)
provides:
  - {kind: "file", path: "loomwright/scripts/automate-lanes.d/drift.sh"}
  - {kind: "symbol", path: "loomwright/scripts/automate-lanes.sh", name: "lane-req-drift"}
  - {kind: "symbol", path: "loomwright/scripts/automate-lanes.sh", name: "lane-req-version"}
  - {kind: "symbol", path: "loomwright/scripts/lane-policy.sh", name: "AUT-DRIFT"}
  - {kind: "symbol", path: "loomwright/docs/LANE_GATES.md", name: "AUT-DRIFT"}
  - {kind: "symbol", path: "loomwright/scripts/test-lane-policy.sh", name: "AUT-DRIFT"}
requires: []
lanes:
  - "loomwright/scripts/automate-lanes.d/drift.sh"
  - "loomwright/scripts/automate-lanes.sh"
  - "loomwright/scripts/test-automate-lanes-modules.sh"
  - "loomwright/scripts/lane-policy.sh"
  - "loomwright/scripts/test-lane-policy.sh"
  - "loomwright/docs/LANE_GATES.md"
external_requires: []

# Subtask 2 — coordinator scope re-gate (BLOCKED by #1)
provides:
  - {kind: "symbol", path: "loomwright/scripts/automate-lanes.d/scope.sh", name: "AUT-DRIFT"}
  - {kind: "symbol", path: "loomwright/scripts/automate-lanes.d/scope.sh", name: "superseded requirement"}
  - {kind: "symbol", path: "loomwright/scripts/guard-lane-wait-armed.sh", name: "AUT-DRIFT"}
  - {kind: "symbol", path: "loomwright/skills/automate-loop/lanes.md", name: "AUT-DRIFT"}
  - {kind: "symbol", path: "loomwright/docs/ARCHITECTURE_CONTRACTS.md", name: "AUT-DRIFT"}
  - {kind: "symbol", path: "loomwright/scripts/test-automate-lanes.d/08-scope-regate.sh", name: "AUT-DRIFT"}
requires:
  - {from: "1", kind: "symbol", path: "loomwright/scripts/automate-lanes.sh", name: "lane-req-drift"}
  - {from: "1", kind: "symbol", path: "loomwright/scripts/lane-policy.sh", name: "AUT-DRIFT"}
lanes:
  - "loomwright/scripts/automate-lanes.d/scope.sh"
  - "loomwright/scripts/automate-lanes.d/status.sh"
  - "loomwright/scripts/guard-lane-wait-armed.sh"
  - "loomwright/scripts/test-automate-lanes.d/08-scope-regate.sh"
  - "loomwright/skills/automate-loop/lanes.md"
  - "loomwright/docs/ARCHITECTURE_CONTRACTS.md"
  - "loomwright/docs/prompt-token-budgets.json"
external_requires: []

# Subtask 3 — driver save record + RUN guard (BLOCKED by #1)
provides:
  - {kind: "symbol", path: "loomwright/scripts/automate-next-step.sh", name: "requirement version"}
  - {kind: "symbol", path: "loomwright/scripts/automate-next-step.sh", name: "lane-req-drift"}
  - {kind: "file", path: "loomwright/scripts/test-automate-next-step.d/21-held-lane-requirement-drift.sh"}
  - {kind: "symbol", path: "loomwright/scripts/test-automate-next-step.sh", name: "21-held-lane-requirement-drift"}
requires:
  - {from: "1", kind: "symbol", path: "loomwright/scripts/automate-lanes.sh", name: "lane-req-drift"}
  - {from: "1", kind: "symbol", path: "loomwright/scripts/automate-lanes.sh", name: "lane-req-version"}
lanes:
  - "loomwright/scripts/automate-next-step.sh"
  - "loomwright/scripts/test-automate-next-step.sh"
  - "loomwright/scripts/test-automate-next-step.d/21-held-lane-requirement-drift.sh"
  - "loomwright/scripts/test-automate-lanes.d/08-scope-regate.sh"  # widened 2026-12-10 (SUP-ADJ-LANE D): nf_cp fixture's test-meta update-ref, deliberate overlap with subtask 2
external_requires: []

# Subtask 4 — running-system evidence + changelog fragment (BLOCKED by #2, #3)
provides:
  - {kind: "file", path: "docs/evidence/held-lane-requirement-drift.md"}
  - {kind: "symbol", path: "docs/evidence/held-lane-requirement-drift.md", name: "Verdict: PASS for 2026-11-21-045234-held-lane-checks-requirement-drift-before-it-builds Validation 5"}
  - {kind: "file", path: "changelog.d/held-lane-requirement-drift.md"}
requires:
  - {from: "2", kind: "symbol", path: "loomwright/scripts/automate-lanes.d/scope.sh", name: "superseded requirement"}
  - {from: "3", kind: "symbol", path: "loomwright/scripts/automate-next-step.sh", name: "lane-req-drift"}
lanes:
  - "docs/evidence/held-lane-requirement-drift.md"
  - "changelog.d/held-lane-requirement-drift.md"
external_requires:
  - "a sandbox git repo with an origin remote and a metadata branch (branch mode on) where the real lane scripts can run"
```

Subtask 4 is a lane subtask in a `--parallel N > 1` wave: it writes the `changelog.d/` fragment only and never runs `bump-version.sh` (the wave PR carries the bump). The fragment says that lanes whose briefs were saved before this change ask the drift question once after the upgrade (fail closed, `unrecorded`).

## Context Pack

### Pack 1
- check: bash loomwright/scripts/test-lane-policy.sh && bash loomwright/scripts/test-automate-lanes-modules.sh
- loomwright/scripts/automate-lanes.d/common.sh:398-407 — `_lanes_meta_branch` (mode line → branch) the reader reuses
- loomwright/scripts/automate-lanes.d/scope.sh:134-148 — `_lanes_sg_brief`, the segment rule (`picked` / `scope re-gate released (revise`) the recorded-version read mirrors
- loomwright/scripts/automate-lanes.sh:279-312 — the module map the new `drift.sh` line joins
- loomwright/scripts/automate-lanes.sh:392-433 — the loader block (`_lanes_source …` + markers)
- loomwright/scripts/automate-lanes.sh:460-470 — `lanes_main` arms beside `lane-scope-check`
- loomwright/scripts/lane-policy.sh:143-144 — the `AUT-OVERLAP` row the `AUT-DRIFT` row copies
- loomwright/scripts/test-lane-policy.sh:502-524 — the `(ov)` block the new `(dr)` block mirrors
- loomwright/scripts/test-automate-lanes-modules.sh:54-60 — `ARMS`

### Pack 2
- check: bash loomwright/scripts/test-automate-lanes.sh (group 2 holds 08-scope-regate) && bash loomwright/scripts/test-guard-lane-wait-armed.sh
- loomwright/scripts/automate-lanes.d/scope.sh:181-235 — `_lanes_sg_check` / `lanes_scope_check`, where the drift and requirement-unreadable lines join `SG_OUT`
- loomwright/scripts/automate-lanes.d/scope.sh:266-381 — `lanes_scope_decide` (`--gate` parse, continue / revise arms, release)
- loomwright/scripts/automate-lanes.d/scope.sh:446-481 — `_lanes_scope_held` / `_lanes_scope_inbox_rows` (network-free)
- loomwright/scripts/guard-lane-wait-armed.sh:115-129 — the scope-hold REASON
- loomwright/scripts/automate-lanes.d/status.sh:393-396 — the `lane-wait: act —` line
- loomwright/skills/automate-loop/lanes.md:24 — step 8a
- loomwright/docs/ARCHITECTURE_CONTRACTS.md:518 — §"Single write" row (coordinator writes into a lane)
- loomwright/docs/ARCHITECTURE_CONTRACTS.md:814 — the scope re-gate inventory row

### Pack 3
- check: bash loomwright/scripts/test-automate-next-step.d/21-held-lane-requirement-drift.sh && bash loomwright/scripts/test-automate-next-step.d/05-fresh-phases.sh
- loomwright/scripts/automate-next-step.sh:759-769 — `ns_lane` / `ns_scope_hold_due`
- loomwright/scripts/automate-next-step.sh:2988-3003 — the save: pinned `launch-pad saved` line, then the scope_hold park
- loomwright/scripts/automate-next-step.sh:3133-3161 — `ns_run`: the existing refusals, the checkpoint `cont`, then `config-suppress` (the check goes before it)
- loomwright/scripts/automate-next-step.sh:3378-3380 — `ns_item_cksum` (the existing fingerprint; not reused — the version must match the metadata-branch blob normalization in drift.sh)
- loomwright/scripts/test-automate-next-step.sh:287-288 — `TNS_PARTS` / `TNS_GROUPS`

### Pack 4
- check: bash scripts/check-version-bump.sh
- files: unnamed — the evidence is produced by a sandbox run (a scratch repo with an origin and a metadata branch); the changelog fragment follows `changelog.d/README.md`

## Parallelism Analysis

### Dependency Graph
```
Subtask 1 ──→ Subtask 2 ──→ Subtask 4
          └─→ Subtask 3 ──┘
```

### File Overlap Matrix

| Group A | Group B | Overlapping Files | Serialize? |
|---------|---------|-------------------|------------|
| Subtask 2 | Subtask 3 | none (they share only the `scope_hold — requirement drift` line format, fixed in ## Task "Design") | NO |
| Subtask 1 | Subtask 2 | none | ordered by `requires` |
| Subtask 1 | Subtask 3 | none | ordered by `requires` |

### Batch Plan
- **Batch 1:** Subtask 1
- **Batch 2:** Subtask 2, Subtask 3 (parallel)
- **Batch 3:** Subtask 4
- **Recommended workers:** 2
- **Estimated batches:** 3

## Skill References

| Subtask | Skills |
|---------|--------|
| 1 | `skills/unit-testing/SKILL.md` |
| 2 | `skills/unit-testing/SKILL.md`, `skills/automate-loop/SKILL.md` (lanes.md) |
| 3 | `skills/unit-testing/SKILL.md`, `skills/automate-loop/SKILL.md` (per-item-loop.md §6) |
| 4 | `skills/automate-loop/SKILL.md` |

## Risk Assessment

| Risk | Impact | Mitigation |
|------|--------|------------|
| Feasibility (Phase 2.5): 18 files, past one worker's context | MEDIUM | Split context-bound into 4 subtasks along file groups with no overlap. The shared line format is fixed in ## Task "Design" |
| Feasibility (Phase 2.5): two paths outside Touches (`drift.sh`, `test-automate-lanes-modules.sh`) | MEDIUM | Recorded in `## Scope widening` `pending-coordinator`, so the coordinator's re-gate puts them to the owner |
| Every lane whose brief predates this change asks once after the upgrade (`unrecorded`) | MEDIUM | Intended (fail closed, AC 10). The changelog fragment says so |
| A noisy drift line from a close-out stamp or a `## Status:` rewrite on the metadata branch | MEDIUM | Normalization drops the close-out block, `## Status:` lines and the `- **PR:**` line under one. 08-scope-regate gains a case where only the status stamp changes and the check reads `clear` |
| The RUN guard fetches over the network at every RUN entry, so a transient fetch failure parks the lane | LOW | Fail closed by AC 9. The park names `requirement unreadable`, and the coordinator re-runs `lane-scope-check` |
| Revise's `meta-sync pull` is a whole-tree 3-way pull, not a single-file copy | MEDIUM | It is the same call `lane-create` makes, and it updates meta-sync's base for the requirement, so `lane-convert-ready`'s later push does not conflict on it (the #964 failure). A refused pull releases nothing |
| The guard and `lane-status --inbox` must stay network-free | MEDIUM | The inbox row reads the `scope_hold — requirement drift` line text and never calls the reader (Touched-file invariants, scope.sh) |
| Mirror drift across the five catalog surfaces | MEDIUM | AC 12 plus `test-lane-policy.sh` cat7/cat9 (LANE_GATES byte equality). House rule: a restating copy changes in the same PR |
| `lanes.md` token budget (`automate-loop` skill dir) | LOW | Keep step 8a's addition short. Re-baseline `prompt-token-budgets.json` only if `check-token-budget.sh` fails |
| The running-system Validation 5 needs a sandbox `/automate --parallel 2` with live sessions | MEDIUM | Subtask 4 runs the real `lane-scope-check` / `lane-scope-decide` / driver against a sandbox repo with an origin and a metadata branch, and records the exact commands. If a full `/automate --parallel 2` cannot be launched from the worker, the evidence file says which steps ran live, writes NO `Verdict: PASS … Validation 5` line, and AC 13 is reported unmet (the item parks for the owner's `AUT-WAIVE` or a live run) — a partial sandbox run is never presented as Validation 5 passing |

## Owner directions at save (LP-SAVE-NOTE)
> Plan Review PASS on attempt 3/3 (no review attempt left). These are the owner's own words at the save gate, carried verbatim. They bind the build.

- Owner answer: "Save and exit"; note (verbatim): "Save it, and close the open MEDIUM in the build: make subtask 3 (the one that owns ns_run) own AC 9 too, and add a pin test that an unreadable requirement at RUN parks scope_hold "requirement unreadable". Fix the LOW too: the version normalization should skip fenced code.."
- Deferred Plan Review issues the owner directed the build to close:
  - MEDIUM (attempt 3): AC 9's RUN half, so that `ns_run` parks `scope_hold — requirement unreadable — …` on an `unreadable` reading, is owned by Subtask 3. Part 21 adds the pin "RUN with an unfetchable meta branch starts nothing and parks `scope_hold — requirement unreadable`". Its mutation is: treat `unreadable` like `same` in `ns_run` in `loomwright/scripts/automate-next-step.sh`.
  - LOW (attempt 3): the drift.sh normalization skips fenced lines, the same way `_unfenced_text` / `_co_stamped` do in `loomwright/scripts/automate-trail.d/closeout.sh`. A sentinel or `## Status:` line inside a code fence counts as content. 08-scope-regate adds a fenced-sentinel case.

## Handoff
```
/supervisor job: .supervisor/jobs/pending/2026-12-10-held-lane-requirement-drift.md
```

## Outcome
- **Status:** completed_with_escalation
- **Completed:** 2026-12-10T17:24:45Z
- **PR:** https://github.com/vikashruhilgit/loomwright/pull/1155
- **Branch:** feature/held-lane-requirement-drift
- **Files changed:** 17
- **Heal loop ran:** true
- **Heal decision:** ESCALATED
- **Heal iterations:** 1
- **Heal reason:** needs_human
- **Heal remaining issues:** 3
- **Red team advisory:** disabled
- **Until-mergeable dispatched:** false
- **Test guard:** unarmed (marker_missing)
- **Summary:** AUT-DRIFT requirement-drift check built across drift.sh reader, scope re-gate, driver save/RUN guard, catalog and docs; 1 heal fix round (9389f895). Escalated: AC 13 needs a live /automate --parallel 2 run or AUT-WAIVE (evidence now reports Validation 5 unmet); HIGH — Continue anyway can never take effect on a checkpoint re-pick drift park (scope.sh _lanes_sg_check skips the requirement check when no brief was saved this pass); MEDIUM — two driver comments omit lane-req-carry.

## Not verified
- **lane-scope-check/decide drift wiring** — not run by the subtask-1 worker (subtask 1)
- **automate-next-step save record + RUN guard** — not run by the subtask-1 worker (subtask 1)
- **subtask 3 driver park line via inbox/guard; real meta-sync pull** — stubbed in 08-scope-regate (subtask 2)
- **PR body link** — belongs to the PR (subtask 4)
- **real Launch Pad model reading the refreshed requirement** — a shell stand-in ran (subtask 4)
