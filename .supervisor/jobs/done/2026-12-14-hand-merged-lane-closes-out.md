# Supervisor Job: A lane whose PR the owner merged by hand closes out

## Environment
- **Project:** L15 (lane clone of loomwright, `/automate --parallel 3` lane L15 of automate-2026-12-09-005520)
- **CLAUDE.md:** ✓ Found (fresh)
- **Git:** clean (0 files), branch: main
- **GitHub CLI:** ✓ Authenticated
- **Blockers:** 0 | **Warnings:** 0
- **Source requirement:** .supervisor/requirements/2026-11-21-052813-lane-with-hand-merged-pr-closes-out.md
- **Base commit:** 9ddbcc2900a405d22216cf20e0a30d2d64e7acf8

## Feasibility

| # | Check | Verdict | Detail |
|---|-------|---------|--------|
| 1 | Tech Stack Compatibility | GO | bash 3.2 + jq + gh, the stack every `automate-lanes.d/` module already uses |
| 2 | Dependency Availability | GO | no new dependency; `gh pr view --json headRefOid,headRefName` is already read by `closeout-settle.sh` |
| 3 | Architecture Fit | GO | reuses the sanctioned close-out path (`lane-convert-ready` → `closeout --no-trail` → `closeout-settle` → `finalize-empty`) and the human-only gate catalog |
| 4 | Scope vs Supervisor Capability | CAUTION | 17 files (14 modify, 3 create) > 12 ⇒ `context-bound` split into 2 sequential subtasks |
| 5 | Hard Blockers | CAUTION | the plan needs files outside the requirement's `## Touches` (a new module, two test files, one schema doc) — recorded in `## Scope widening` for the coordinator's re-gate (lane, N > 1) |

**Overall Verdict:** CAUTION

## Task
**Goal:** `fleet-closeout` closes out a `--parallel` lane whose PR the owner merged by hand — whatever park (`escalated`, `failed`, `drain_died`) or dead-process state (`died`, `stalled`, `lost_to_reset`) it was in — through the same sanctioned path a merged ready lane takes, and asks the owner (human-only gate `AUT-MERGED`) only when the merged PR left lane commits out.

**Problem Statement:**
An owner running `/automate --parallel N` needs a lane whose PR they merged by hand to close out, because today it never does.
Currently, `lane-status` reads a MERGED PR as `merged` only for `awaiting_merge` / `ready_for_release` parks (the other parks get the reason "a human checks it before closing the lane out"), never checks the PR of a dead lane, `fleet-closeout` prints `waiting — <lane> <state>` for them on every resume, and `lane-convert-ready` refuses any run file not in a ready/awaiting-merge shape. The lane, its parent Queue row and the primary's run lock stay open, so the next wave cannot start without manual clean-up.
Success looks like: the next `fleet-closeout` after a hand merge closes the lane out, checks off its Queue row, removes the lane and — once every lane is removed — releases the run lock, with an owner question only when the merged head leaves lane commits out.

## Design decisions
- decision: where the hand-merged close-out logic lives (merged-head check, salvage bundle, owner-decision marker, `lane-handmerge-decide`)
  chosen: a new module `loomwright/scripts/automate-lanes.d/handmerge.sh`, loaded by ONE `_lanes_source handmerge` line in `automate-lanes.sh` (after `wave`), called from `wave.sh` (fleet-closeout), `remove.sh` (lane-convert-ready / lane-remove) and `status-read.sh` (hold reason)
  rejected: append the logic to `wave.sh` / `remove.sh` / `status-read.sh` — reversibility / lock-in `partial`: the new responsibility would be spread across three modules already past the §"Module layout" threshold (556 / 587 / 791 lines)
  evidence: `automate-lanes.sh` "Listed by name, never globbed" module loader with `_lanes_source remove || { return 1 2>/dev/null || exit 1; }` lines; `test-automate-lanes-modules.sh` `MODS_WANT=` closed list; `wc -l` at base: wave.sh 556, remove.sh 587, status-read.sh 791
  revisit when: the module stays under ~40 lines after implementation (then a one-line append to `wave.sh` with a reason is cheaper)
  status: confirmed

## Acceptance Criteria

**Happy path**
- [ ] AC1 — Given a lane parked `escalated`, `failed` or `drain_died` whose recorded PR reads MERGED (and whose merged head contains the lane branch head), when `fleet-closeout` runs, then the engine closes the lane out through the same sanctioned path a merged ready lane takes (`lane-convert-ready` → `closeout … --no-trail` → `closeout-settle` → `finalize-empty`, then the Queue check-off and `lane-remove`), and it prints exactly one line `fleet-closeout: hand-merged — <lane> was parked <park>; the owner merged <pr> outside the run — closing it out` (with `; dismissed findings recorded: <n>` appended when the lane's `<run_id>.dismissed-decisions` ledger holds any — requirement Risk "Closing a lane the owner meant to keep").
- [ ] AC2 — Given a lane whose process died mid-phase (`died`, `stalled`, `lost_to_reset`, run file still `## Status: running`) with a PR recorded in its run file's `## Current` `pr:`, or adoptable from its run file's `branch:` (a MERGED PR whose head branch is that branch), and that PR reads MERGED, when `fleet-closeout` runs, then it is closed out the same way (the adopted PR is written into `## Current` through `current-set --pr`, and the run file is brought to the parked shape `finalize-empty` accepts through the sanctioned writer `runfile-write`, before `closeout` runs), and the AC1 line names the state (`was <died|stalled|lost_to_reset>`).
- [ ] AC3 — Given every lane of the wave is now closed out, when `fleet-closeout` reaches wave end, then the parent run finalizes (when the Queue is empty) and `run-lock.sh release --owner "automate-lanes:<run_id>"` releases the primary's run lock, as for a normal wave (`wave closed — lock released`).
- [ ] AC4 — Given such a lane, when `lane-status` reads it, then its state is `merged` (`pr_state: merged`) and its reason no longer says "a human checks it": it reads `PR merged outside the run while <parked <park> | the lane was <died|stalled|lost_to_reset>> — the next fleet-closeout closes the lane out`.

**Ask the owner only when something doesn't add up**
- [ ] AC5 — Given the merged PR's head (`headRefOid`) does not contain the lane's local branch head (`git rev-list <headRefOid>..<lane branch tip>` in the lane clone is non-empty, or the head cannot be read), when the close-out runs, then the lane is NOT closed (no `lane-convert-ready`, no check-off, no `lane-remove`); `fleet-closeout` prints `fleet-closeout: human — <lane> AUT-MERGED: <pr> merged at <short oid> leaves out <n> commit(s) of <branch> (<short shas>) — ask the owner: lane-handmerge-decide <lane_dir> close|keep`, and writes the hold marker `<lanes_root>/<lane>.handmerge-hold` (in the lanes root beside `<lane>.died`, never inside the lane). The coordinator asks ONE question, `header: "AUT-MERGED"`, options `Close out anyway (salvage the commits)` · `Keep the lane open`, naming the lane, the PR and the commits left out. `close` ⇒ `lane-handmerge-decide <lane_dir> close` first writes a verified `git bundle` of the left-out commits under `<primary>-lanes/<parent>/salvage/` (nothing is pushed), records the decision, and the next `fleet-closeout` closes the lane out (lane-remove accepts exactly the commits that verified bundle holds); `keep` ⇒ the lane stays open and `fleet-closeout` prints `waiting — <lane> kept open by the owner (AUT-MERGED)`.
- [ ] AC6 — Given the lane has unpushed metadata, a `.meta-push-failed` or `.closeout-leftover` marker, or a live lane process or merge watcher, when the close-out runs, then today's refusals and `human —` / `waiting —` lines apply unchanged and run before the hand-merged path; a merged PR is never a reason to skip them.
- [ ] AC7 — Given the run cannot ask (`--non-interactive`, or a coordinator without the ask tool), when the AUT-MERGED question is due, then nothing is closed, the lane stays open, and the reason is named in `lane-status` (the hold marker's reason, state `merged`) and in the `fleet-closeout` `human —` line; `skills/automate-loop/lanes.md` names this can't-ask branch.

**Must not change**
- [ ] AC8 — Given a lane whose PR reads OPEN, or CLOSED unmerged (`gone`), when `fleet-closeout` runs, then the output is byte-identical to today (`waiting — <lane> <state>` / `human — <lane> gone (PR closed unmerged): lane-remove <lane_dir> --abandon`).
- [ ] AC9 — Given the change, nothing in it merges a PR: `grep -rn "gh pr merge --squash" loomwright/ | grep -viE "no |never |not "` prints only the sanctioned surfaces enumerated in `skills/automate-loop/SKILL.md` §11, and the close-out only reads a merge the owner already made.

**Gate catalog and evidence**
- [ ] AC10 — Given the new owner question, then `lane-policy.sh catalog` carries an `AUT-MERGED` row, `human-only`, labels `Close out anyway (salvage the commits)|Keep the lane open`; `docs/LANE_GATES.md` is regenerated from it (`lane-policy.sh catalog --markdown`); `docs/ARCHITECTURE_CONTRACTS.md` §"Question-gate inventory" gains its row (context: the coordinator session; can't-ask: not asked, lane stays open, reason named) and its §"Lanes" `Single write` row (the one list of coordinator writes into a lane) names the new hand-merged shapes — lane-convert-ready's close-out and finalize of an `escalated`/`failed`/`drain_died` lane, the adopted-PR `current-set --pr` and the `runfile-write` reshape of a dead lane's run file, and lane-remove's acceptance of commits held by a verified salvage bundle; `skills/automate-loop/lanes.md` holds its `header: "AUT-MERGED"` ask site and the updated lane-state text; and `bash loomwright/scripts/check-gate-headers.sh` and `bash loomwright/scripts/test-lane-policy.sh` pass.
- [ ] AC11 — Given Validation step 5 (running system), then a committed evidence file `docs/evidence/hand-merged-lane-closeout.md` holds the sandbox run's fenced output (a lane parked `escalated`, its PR merged by hand, `/automate --resume`, `fleet-closeout` closing it out, checking off its Queue row and releasing the run lock) under the column-0 line `Verdict: PASS for 2026-11-21-052813-lane-with-hand-merged-pr-closes-out Validation 5`, and the PR body links to it; when the sandbox run cannot be performed by the worker, the file states that the step is unrun and why, with no `Verdict:` line (so the `/automate` validation gate reports it unrun for the owner's `AUT-WAIVE` decision).
- [ ] AC12 — Given the release rule for an N > 1 lane, then the PR carries `changelog.d/hand-merged-lane-closeout.md` and does not hand-edit the version files; `bash scripts/check-version-bump.sh` and `bash scripts/ci-local.sh --affected` pass.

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
Paths this brief plans outside the source requirement's `## Touches` (lane of a `--parallel 3` wave: recorded for the coordinator's scope re-gate, not asked here):
- `loomwright/scripts/automate-lanes.d/handmerge.sh` — CREATE: the one home of the new responsibility (Design decisions; §"Module layout": wave/remove/status-read are all ≥ 500 lines)
- `loomwright/scripts/test-automate-lanes-modules.sh` — its `MODS_WANT=` and `ARMS=` closed lists must name the new module and the `lane-handmerge-decide` arm
- `loomwright/scripts/test-automate-lanes.d/03-fixes-to-finalize.sh` — E890b/E890c pin today's "a human checks it" reason for an escalated + MERGED lane; AC4 changes that reason, so the pins move with it
- `loomwright/docs/result-schemas/lane-status-json.md` — its `pr_state` row says the PR is read "for a PR-carrying park"; AC2 also reads it for a dead lane (restating copy, house rule)
- accepted: LP-SCOPE 2026-12-13

## File Impact Map

| Group | Files to Modify (lines at base) | Files to Create | Confidence |
|-------|----------------|-----------------|------------|
| engine | `loomwright/scripts/automate-lanes.d/status-read.sh` (791 — the one lane-state reader; a ≤ 15-line change to its two existing branches, logic delegated to handmerge.sh) · `loomwright/scripts/automate-lanes.d/wave.sh` (556 — fleet-closeout's per-lane case is the single routing point; one call into handmerge.sh) · `loomwright/scripts/automate-lanes.d/remove.sh` (587 — lane-convert-ready's phase `case` and lane-remove's unpushed-commit check are the single authorities for what they accept) · `loomwright/scripts/automate-lanes.sh` (537 — dispatcher arm, loader line, usage header: the single entry point) | `loomwright/scripts/automate-lanes.d/handmerge.sh` (new responsibility's home) | HIGH |
| engine tests | `loomwright/scripts/test-automate-lanes.d/04-fleet-closeout-to-optout.sh` (799 — the requirement's Validation 1 names this part as the home of the fleet-closeout cases) · `loomwright/scripts/test-automate-lanes.d/03-fixes-to-finalize.sh` (457) · `loomwright/scripts/test-automate-lanes.sh` (361) · `loomwright/scripts/test-automate-lanes-modules.sh` (313) | — | HIGH |
| gate + docs + release | `loomwright/scripts/lane-policy.sh` (483) · `loomwright/docs/LANE_GATES.md` (107) · `loomwright/skills/automate-loop/lanes.md` (140) · `loomwright/docs/ARCHITECTURE_CONTRACTS.md` (1065 — §"Question-gate inventory" is the single home of that table) · `loomwright/docs/prompt-token-budgets.json` (83) · `loomwright/docs/result-schemas/lane-status-json.md` (223) | `changelog.d/hand-merged-lane-closeout.md` · `docs/evidence/hand-merged-lane-closeout.md` | HIGH (budgets json: MEDIUM — only if lanes.md grows past the `automate-loop` skill budget) |

> **Validator-owned surfaces:** `check-gate-headers.sh` (every catalog gate needs a `header: "<code>"` ask site under `agents/`/`commands/`/`skills/` → `lanes.md`), `test-lane-policy.sh` (LANE_GATES.md table must equal `lane-policy.sh catalog --markdown`), `check-token-budget.sh` (`.skills["automate-loop"]` covers every `*.md` under `skills/automate-loop/`, incl. lanes.md), `check-doc-currency.sh` (doc surface), `test-citation-drift.sh` (no new bare `file:N` citation in committed prose).

### File Overlap Detection

| Group A | Group B | Overlapping Files | Serialization Required |
|---------|---------|-------------------|----------------------|
| Subtask 1 (engine + tests) | Subtask 2 (gate + docs + release) | none | NO by files; YES by contract (Subtask 2 documents the subcommand, line shapes and marker names Subtask 1 defines) |

**Total estimated files:** 14 modify + 3 create

## Touched-file invariants

> Grounded at base `9ddbcc2900a405d22216cf20e0a30d2d64e7acf8`. Every worker re-checks the entries for the files in its lanes before hand-back.

- **`loomwright/scripts/automate-lanes.d/status-read.sh`** — keep: the CLOSED ⇒ gone branch byte-identical: `gone:*) state=gone; reason="PR closed unmerged"`; keep the PR-carrying park case arm literal `awaiting_merge|ready_for_release|escalated|failed|drain_died)` (E890p's mutation `sed`s exactly that string); keep the READY parks' `merged:awaiting_merge|merged:ready_for_release) state=merged`; keep an unreadable PR failing toward the park, never toward merged or gone (E890d); keep the dead-lane classification order and texts (`state=died; reason="process exited with no terminal result`, `state=lost_to_reset;`) for a lane whose PR is not MERGED or not readable. keep: the new reason literal `the next fleet-closeout closes the lane out` written in status-read.sh itself (Subtask 1 provides pins it there), even when the hold-marker read is delegated to handmerge.sh. reuse: `bash "$HELPERS" reconcile-item "$pr" "$pk"` for the PR state; `_lanes_live_pr` (phase.sh) or the same `gh pr list --head <branch>` read for the adoptable PR — never a second PR reader. mirror: `docs/result-schemas/lane-status-json.md` `pr_state` row. pinned by: `test-automate-lanes.d/03-fixes-to-finalize.sh` `"PR merged outside the run while parked escalated"`.
- **`loomwright/scripts/automate-lanes.d/wave.sh`** — keep: the per-lane order — `case "$state" in removed|abandoned)`, then `if [ -f "$mk" ]; then _fc "human — $lane meta-push-failed:`, then `if [ -f "$lo" ]; then _fc_leftover; continue; fi`, then `_lanes_rf_done`, then the live-process and live-watcher waits (`_fc "waiting — $lane live lane process (pid $pid)"`) — all BEFORE any hand-merged step (AC6); keep `gone) _fc "human — $lane gone (PR closed unmerged): lane-remove $path --abandon" ;;` and `*) _fc "waiting — $lane $state" ;;` byte-identical (AC8); keep the wave-end lock release `release --owner "automate-lanes:$parent"`; keep the header's "One `fleet-closeout: <step> — <detail>` line per lane and per step" contract and update the header's step 2 text for the hand-merged path. reuse: `bash "$SELF" lane-convert-ready "$path"` as the only close-out call (never a second closeout path); `_fc` for every line. mirror: `skills/automate-loop/lanes.md` §"Wave close" step 2 and line "A single lane parked `escalated` (or any non-merged park)" — both must describe the new behavior. pinned by: `test-automate-lanes.d/04-fleet-closeout-to-optout.sh`, `test-automate-lanes.d/03c-closeout-sidecars.sh` `"fleet-closeout: waiting — L3 metadata not pushed (local_ahead 1) — paths: $AKC"`.
- **`loomwright/scripts/automate-lanes.d/remove.sh`** — keep: lane-convert-ready runs under `_lanes_launch_lock ||` and refuses a live process first (`_cr_refuse "live lane process (pid $pid); convert only after it exits"`); keep the refusal text `not ready_for_release` for every shape that is neither ready nor hand-merged-and-MERGED; a hand-merged phase must re-read the PR as MERGED itself (fail CLOSED: unreadable ⇒ refuse) before any write; keep closeout's call shape `_lanes_no_host_identity bash "$TRAIL" closeout "$rf" "$item" "$pr" --no-trail` and the fail-closed finalize gate (`finalize skipped —` unless settle printed `complete` / `marker written`); keep lane-remove's refusals (`_refuse "meta-push failure marker is set"`, `_refuse "closeout leftover marker is set"`, `metadata not pushed`, the live-process refusal) unchanged; the unpushed-commit check (`_refuse "branch $b has $u commit(s) not on origin"`) may accept ONLY commits a verified salvage bundle recorded by `lane-handmerge-decide close` holds — every other unpushed commit still refuses. mirror: `automate-lanes.sh` usage header rows for `lane-convert-ready` / `lane-remove`. pinned by: `test-automate-lanes.d/02-readiness-to-convert.sh`, `03-fixes-to-finalize.sh`, `03c-closeout-sidecars.sh`, `15-closeout-settle.sh` (all grep `lane-convert-ready`).
- **`loomwright/scripts/automate-lanes.sh`** — keep: modules "Listed by name, never globbed", one loader line each in the exact form `_lanes_source <name> || { return 1 2>/dev/null || exit 1; }` between `# >>> automate-lanes.d/<name>.sh` / `# <<< automate-lanes.d/<name>.sh` markers (`_lanes_bundle`'s awk matches that form); the `# Modules (sourced in this order from automate-lanes.d/):` header list names every module. mirror: `test-automate-lanes-modules.sh` `MODS_WANT=` and `ARMS=`. pinned by: `test-automate-lanes-modules.sh` `USAGE_HEAD='# Usage (standalone: \`bash automate-lanes.sh <subcmd> ...\`):'`.
- **`loomwright/scripts/automate-lanes.d/handmerge.sh`** (CREATE; its reuse rule) — reuse: the merged-head read mirrors the existing one — `gh pr view … --json headRefName,headRefOid` as `closeout.sh`'s `_co_pr_head` reads it, and the ancestor test `closeout-settle.sh`'s `probe_branch` makes (`its tip an ancestor of the merged headRefOid`) — never a second, differently-shaped head reader; fail CLOSED (an unreadable head or rev-list ⇒ hold, never close-out).
- **`loomwright/scripts/test-automate-lanes-modules.sh`** — keep: `SPLIT_MODS=` and `BASE_SHA=` frozen (copies of the split commit, never extended); `ARMS=` order equals `lanes_main`'s case-table order (check 1 compares them "same order"), so `lane-handmerge-decide:lanes_handmerge_decide` sits at the same position as its dispatcher arm; `MODS_WANT=` order equals the loader order, so `handmerge` sits right after `wave` and before `phase`, matching the `_lanes_source handmerge` line.
- **`loomwright/scripts/lane-policy.sh`** — keep: the catalog is the ONE authority (`_lp_row AUT-DRIFT    human-only 'Revise|Continue anyway|Defer'` shape: code, policy, `|`-joined labels, purpose); code ≤ 12 chars; a `human-only` row is never policy-answerable. mirror: `docs/LANE_GATES.md` generated table (`lane-policy.sh catalog --markdown`). pinned by: `test-lane-policy.sh` (parses LANE_GATES.md back to TSV and diffs it with the catalog).
- **`loomwright/scripts/test-automate-lanes.d/04-fleet-closeout-to-optout.sh` / `03-fixes-to-finalize.sh` / `test-automate-lanes.sh`** — keep: the shared helpers from `00-shared.sh` and the `gh` stub driven by `STUB_PR_STATE` (e.g. `STUB_PR_STATE=MERGED e9_read L1`); the header case list in `test-automate-lanes.sh` names every new case id (e.g. the `#   E890 an escalated / failed / drain_died lane whose PR closed unmerged reads` row style). Tests count like source: new cases follow the file's `check "<id> …" "<got>" "<want>"` / `has` idiom and each mutation control the `sed … > "$MUT/automate-lanes.sh"` idiom.
- **`loomwright/skills/automate-loop/lanes.md`** — keep: "Neither `wave-build` nor `fleet-closeout` merges a PR or pushes a lane branch" (salvage is a local `git bundle`, never a push); every engine ask is `header:` = its catalog code with exactly the catalog labels. pinned by: `check-gate-headers.sh`, `check-token-budget.sh` (`.skills["automate-loop"]`).

## Closed enumerations touched

> Sibling grep at base `9ddbcc29`: `grep -rnF 'AUT-DRIFT' --exclude=CHANGELOG.md .` → hits in 18 files (lane-policy.sh, LANE_GATES.md, ARCHITECTURE_CONTRACTS.md, CORE_CONTRACT.md, result-schemas/lane-status-json.md, scope.sh, status-read.sh, status.sh, guard-lane-wait-armed.sh, automate-lanes.sh, automate-next-step.sh, per-item-loop.md, lanes.md, test-lane-policy.sh, three test parts, one evidence file). Coordinator-write list: `grep -nF 'the one list' loomwright/docs/ARCHITECTURE_CONTRACTS.md loomwright/scripts/automate-lanes.sh loomwright/skills/automate-loop/lanes.md`. Module sibling: `grep -rnF 'notify-guards' loomwright/scripts/test-automate-lanes-modules.sh loomwright/scripts/automate-lanes.sh`.

- **`AUT-MERGED`** (sibling: `AUT-DRIFT`) — must be named in:
  - `loomwright/scripts/lane-policy.sh` — the catalog, `_lp_row AUT-DRIFT    human-only` — extend.
  - `loomwright/docs/LANE_GATES.md` — the generated mirror table — extend (regenerate).
  - `loomwright/docs/ARCHITECTURE_CONTRACTS.md` — §"Question-gate inventory" (`| \`/automate --parallel\` requirement drift (\`AUT-DRIFT\`, human-only)`) — extend with its own row.
  - `loomwright/skills/automate-loop/lanes.md` — the ask site (`header: "AUT-MERGED"`) — extend.
  - `loomwright/scripts/automate-lanes.d/scope.sh` — `--gate must be AUT-OVERLAP, LP-SCOPE or AUT-DRIFT` — no change: lane-scope-decide's gates answer a scope hold; AUT-MERGED is answered by `lane-handmerge-decide`.
  - `loomwright/docs/result-schemas/lane-status-json.md` — the `scope_hold` inbox-entry header table — no change: AUT-MERGED is a coordinator question about a closed-out wave, not a lane inbox entry (its reason rides in `reason`).
  - `loomwright/docs/CORE_CONTRACT.md` — prose naming two specific gates (AUT-OVERLAP / AUT-DRIFT) — no change: not a list of every gate.
  - `guard-lane-wait-armed.sh`, `status.sh`, `automate-next-step.sh`, `per-item-loop.md`, `status-read.sh` — drift-specific prose/logic — no change: not lists of every gate.
  - `test-lane-policy.sh` — per-gate pins, not a closed list — no change required (the generic table diff covers the new row).
- **`handmerge`** (sibling module: `notify-guards`) — must be named in:
  - `loomwright/scripts/test-automate-lanes-modules.sh` — `MODS_WANT="common create … overlap"` — extend.
  - `loomwright/scripts/automate-lanes.sh` — `# Modules (sourced in this order from automate-lanes.d/):` list and the loader lines — extend.
  - `test-automate-lanes-modules.sh` `SPLIT_MODS=` — no change: frozen copy of the split commit's list.
- **the hand-merged coordinator→lane write shapes** (sibling: lane-convert-ready's `closeout --no-trail` entry) — must be named in:
  - `loomwright/docs/ARCHITECTURE_CONTRACTS.md` — §"Lanes", row `Single write` ("this row is the one list") — extend (AC10).
  - `loomwright/scripts/automate-lanes.sh` header (`` `Single write` (the one list — never restated here) ``) and `loomwright/skills/automate-loop/lanes.md` — no change: both cite the row, never restate it.
- **`lane-handmerge-decide`** (sibling arm: `lane-scope-decide:lanes_scope_decide`) — must be named in:
  - `loomwright/scripts/test-automate-lanes-modules.sh` — `ARMS=` — extend.
  - `loomwright/scripts/automate-lanes.sh` — the dispatcher `case` (`lane-scope-decide) lanes_scope_decide "$@" ;;`) and the usage header — extend.

## Pin mutations

| Pin | Mutation (one line, applied to the code the pin protects) |
|-----|-------------------------------------------------------------|
| `04-fleet-closeout-to-optout.sh` — escalated / failed / drain_died + MERGED ⇒ closed out, checked off, removed | in `automate-lanes.d/wave.sh`, delete the line that routes a non-ready merged lane into the hand-merged path (the call into `handmerge.sh`) — the lane must read `waiting` again |
| `04-fleet-closeout-to-optout.sh` — died-mid-phase + MERGED ⇒ closed out | in `automate-lanes.d/status-read.sh`, delete the line that reads a dead lane's PR (the `reconcile-item` call added to the died/stalled/lost_to_reset branch) |
| `04-fleet-closeout-to-optout.sh` — wave lock released once every lane is closed | flip `release --owner "automate-lanes:$parent"` → `release --owner "automate-lanes:none"` in `loomwright/scripts/automate-lanes.d/wave.sh` |
| `04-fleet-closeout-to-optout.sh` — merged head behind the lane branch ⇒ not closed, AUT-MERGED line | in `automate-lanes.d/handmerge.sh`, delete the `git rev-list <headRefOid>..<tip>` left-out check's refusal line (the lane must then close silently, turning the pin red) |
| `04-fleet-closeout-to-optout.sh` — non-interactive ⇒ stays open, reason named in lane-status | in `automate-lanes.d/handmerge.sh`, delete the line that writes `<lanes_root>/<lane>.handmerge-hold` |
| `04-fleet-closeout-to-optout.sh` — `.meta-push-failed` beats a MERGED PR | delete `if [ -f "$mk" ]; then _fc "human — $lane meta-push-failed:` in `loomwright/scripts/automate-lanes.d/wave.sh` |
| `04-fleet-closeout-to-optout.sh` — CLOSED unmerged output unchanged | delete `gone) _fc "human — $lane gone (PR closed unmerged): lane-remove $path --abandon" ;;` in `loomwright/scripts/automate-lanes.d/wave.sh` |
| `03-fixes-to-finalize.sh` — E890b/E890c (changed: escalated + MERGED reads `merged`, new reason) | in `automate-lanes.d/status-read.sh`, restore the old arm (the non-ready `merged:*)` case sets only the "a human checks it" reason, not `state=merged`) |
| `test-automate-lanes-modules.sh` — `MODS_WANT` / `ARMS` name `handmerge` / `lane-handmerge-decide` | delete `_lanes_source handmerge || { return 1 2>/dev/null || exit 1; }` in `loomwright/scripts/automate-lanes.sh` |

## Subtask Structure

| # | Title | Acceptance Criteria Subset | Est. Files (modify/create) | Skills | Status |
|---|-------|---------------------------|---------------------------|--------|--------|
| 1 | Engine: lane-status reads hand-merged lanes as merged; fleet-closeout / lane-convert-ready / lane-remove close them out; merged-head check, hold marker, salvage bundle, `lane-handmerge-decide`; tests | AC1–AC9 | 8 modify, 1 create | `skills/unit-testing/SKILL.md`, `skills/error-handling/SKILL.md` | LAUNCHABLE |
| 2 | Gate + docs + release: `AUT-MERGED` catalog row and LANE_GATES.md regeneration, lanes.md ask site and state text, question-gate inventory row, lane-status JSON doc, token budget, changelog fragment, Validation 5 evidence file | AC5 (ask site), AC7 (can't-ask prose), AC10–AC12 | 6 modify, 2 create | `skills/automate-loop/SKILL.md` | BLOCKED (by #1) |

### Subtask Contracts

```yaml
# Subtask 1
provides:
  - {kind: "file", path: "loomwright/scripts/automate-lanes.d/handmerge.sh"}
  - {kind: "symbol", path: "loomwright/scripts/automate-lanes.d/handmerge.sh", name: "lanes_handmerge_decide"}
  - {kind: "symbol", path: "loomwright/scripts/automate-lanes.sh", name: "lane-handmerge-decide"}
  - {kind: "symbol", path: "loomwright/scripts/automate-lanes.sh", name: "_lanes_source handmerge"}
  - {kind: "symbol", path: "loomwright/scripts/automate-lanes.d/wave.sh", name: "hand-merged"}
  - {kind: "symbol", path: "loomwright/scripts/automate-lanes.d/status-read.sh", name: "the next fleet-closeout closes the lane out"}
  - {kind: "symbol", path: "loomwright/scripts/test-automate-lanes-modules.sh", name: "handmerge"}
requires: []
lanes:
  - "loomwright/scripts/automate-lanes.d/status-read.sh"
  - "loomwright/scripts/automate-lanes.d/wave.sh"
  - "loomwright/scripts/automate-lanes.d/remove.sh"
  - "loomwright/scripts/automate-lanes.d/handmerge.sh"
  - "loomwright/scripts/automate-lanes.sh"
  - "loomwright/scripts/test-automate-lanes.d/04-fleet-closeout-to-optout.sh"
  - "loomwright/scripts/test-automate-lanes.d/03-fixes-to-finalize.sh"
  - "loomwright/scripts/test-automate-lanes.sh"
  - "loomwright/scripts/test-automate-lanes-modules.sh"
external_requires:
  - "gh CLI (stubbed in tests via the 00-shared.sh gh stub and STUB_PR_STATE)"

# Subtask 2
provides:
  - {kind: "symbol", path: "loomwright/scripts/lane-policy.sh", name: "AUT-MERGED"}
  - {kind: "symbol", path: "loomwright/docs/LANE_GATES.md", name: "AUT-MERGED"}
  - {kind: "symbol", path: "loomwright/skills/automate-loop/lanes.md", name: "header: \"AUT-MERGED\""}
  - {kind: "symbol", path: "loomwright/docs/ARCHITECTURE_CONTRACTS.md", name: "AUT-MERGED"}
  - {kind: "file", path: "changelog.d/hand-merged-lane-closeout.md"}
  - {kind: "file", path: "docs/evidence/hand-merged-lane-closeout.md"}
requires:
  - {from: "1", kind: "symbol", path: "loomwright/scripts/automate-lanes.sh", name: "lane-handmerge-decide"}
  - {from: "1", kind: "symbol", path: "loomwright/scripts/automate-lanes.d/wave.sh", name: "hand-merged"}
lanes:
  - "loomwright/scripts/lane-policy.sh"
  - "loomwright/docs/LANE_GATES.md"
  - "loomwright/skills/automate-loop/lanes.md"
  - "loomwright/docs/ARCHITECTURE_CONTRACTS.md"
  - "loomwright/docs/prompt-token-budgets.json"
  - "loomwright/docs/result-schemas/lane-status-json.md"
  - "changelog.d/hand-merged-lane-closeout.md"
  - "docs/evidence/hand-merged-lane-closeout.md"
external_requires:
  - "a sandbox GitHub repo for Validation 5 (running system); the owner's own hand merge there"
```

## Context Pack

### Pack 1
- check: bash loomwright/scripts/test-automate-lanes.sh
- loomwright/scripts/automate-lanes.d/status-read.sh:515-537 — the parked-PR read (`#890` comment, `merged:*)` reason) and the died/stalled/lost_to_reset branches
- loomwright/scripts/automate-lanes.d/status-read.sh:57-62 — `_lanes_parked`, the park list
- loomwright/scripts/automate-lanes.d/wave.sh:137-181 — fleet-closeout header contract (steps 1–6)
- loomwright/scripts/automate-lanes.d/wave.sh:226-270 — the per-lane loop and its `merged|awaiting_go|done)` / `gone)` / `*)` arms
- loomwright/scripts/automate-lanes.d/remove.sh:362-402 — lane-convert-ready contract
- loomwright/scripts/automate-lanes.d/remove.sh:420-460 — the status/pause phase `case` and its refusals
- loomwright/scripts/automate-lanes.d/remove.sh:111-162 — lane-remove refusals incl. the unpushed-commit check
- loomwright/scripts/automate-trail.d/closeout.sh:72-110 — `_co_current`: `awaiting_go` only when `## Status: paused`
- loomwright/scripts/automate-trail.d/finalize.sh:95-112 — `_fe_ineligible`: `not paused` / `pause_reason … not awaiting_go`
- loomwright/scripts/automate-lanes.d/phase.sh:186-200 — `_lanes_live_merge` / adoptable PR from the branch
- loomwright/scripts/test-automate-lanes.d/03-fixes-to-finalize.sh:374-456 — the E890 fixtures (`e9_lane`, `e9_rf`, `e9_read`) to reuse
- loomwright/scripts/automate-lanes.sh:405-460 — module loader and its markers

### Pack 2
- check: bash loomwright/scripts/test-lane-policy.sh && bash loomwright/scripts/check-gate-headers.sh
- loomwright/scripts/lane-policy.sh:140-150 — the `AUT-OVERLAP` / `AUT-DRIFT` / `AUT-BRIEF` catalog rows (the shape to copy)
- loomwright/docs/LANE_GATES.md:1-10 — authority note: regenerate with `lane-policy.sh catalog --markdown`
- loomwright/skills/automate-loop/lanes.md:24-26 — per-wave loop steps 8a / 10 (re-gate asks, wave close)
- loomwright/skills/automate-loop/lanes.md:72-95 — single-lane resume notes ("A single lane parked `escalated`") and §"Wave close"
- loomwright/docs/ARCHITECTURE_CONTRACTS.md:795-830 — §"Question-gate inventory" rows (the `AUT-DRIFT` row to mirror)
- loomwright/docs/result-schemas/lane-status-json.md:69 — the `pr_state` row
- loomwright/docs/prompt-token-budgets.json:24 — `.skills["automate-loop"]` budget

## Parallelism Analysis

### Dependency Graph
```
Subtask 2 ──→ Subtask 1
```
(Subtask 2 requires the subcommand name and line shapes Subtask 1 defines.)

### File Overlap Matrix

| Group A | Group B | Overlapping Files | Serialize? |
|---------|---------|-------------------|------------|
| Subtask 1 | Subtask 2 | none | YES (requires edge, not files) |

### Batch Plan
- **Batch 1:** Subtask 1
- **Batch 2:** Subtask 2 (after Subtask 1)
- **Recommended workers:** 1
- **Estimated batches:** 2

## Skill References

| Subtask | Skills |
|---------|--------|
| 1 | `skills/unit-testing/SKILL.md`, `skills/error-handling/SKILL.md` |
| 2 | `skills/automate-loop/SKILL.md` (§11 invariants, §14 lanes) |

## Risk Assessment

| Risk | Impact | Mitigation |
|------|--------|------------|
| Lost work: a lane whose branch has commits the merged PR does not contain is removed (requirement Risk "Lost work") | HIGH | AC5: the merged-head check (`git rev-list <headRefOid>..<tip>`) runs before any close-out write and fails CLOSED when unreadable; `close` salvages a verified `git bundle` first; lane-remove accepts only commits that bundle holds |
| A dead lane (`## Status: running`) cannot finalize: `closeout`'s `_co_current` writes `awaiting_go` only under `## Status: paused`, and `finalize-empty` skips `not paused` — so the lane would stay `human — not finalized` forever | HIGH | AC2: bring the dead lane's run file to the parked shape through `runfile-write` (validated writer) and record the adopted PR through `current-set --pr` BEFORE closeout; a test asserts the dead lane ends `## Status: done` |
| Closing a lane the owner meant to keep (requirement Risk) — an `escalated` park had review findings open | MEDIUM | the AC1 line names the park and the count from the lane's `dismissed-decisions` ledger; the owner's own merge is the acceptance |
| Mirror drift: the lane-state text is restated in `lanes.md`, the `automate-lanes.sh` usage header, `fleet-closeout`'s header and `lane-status-json.md` (requirement Risk; house rule) | MEDIUM | Touched-file invariants name every mirror; Subtask 2 updates the docs in the same PR |
| The coordinator writes into a lane (the "Single write" rule, `ARCHITECTURE_CONTRACTS.md` §"Lanes") | MEDIUM | the hold and decision markers live in the lanes root beside `<lane>.died`, never in the lane; every lane write stays inside `lane-convert-ready` (the existing sanctioned coordinator→lane write), and AC10 extends the `Single write` row — the one list — with the new hand-merged shapes in the same PR |
| A transient `gh` failure reads as "not merged" or hides the head | MEDIUM | every hand-merged step re-reads the PR itself and fails toward waiting (today's behavior), never toward close-out |
| Feasibility (Phase 2.5): 17 files > 12 | MEDIUM | `context-bound` split into 2 sequential subtasks with zero file overlap |
| Feasibility (Phase 2.5): 4 paths outside Touches | MEDIUM | `## Scope widening` records them, `decision: pending-coordinator`, for the coordinator's re-gate |
| Validation 5 (sandbox `/automate --parallel 2` + a hand merge on GitHub) may not be runnable by a worker | MEDIUM | AC11: the evidence file then states the step is unrun, with no `Verdict:` line, so the `/automate` validation gate surfaces it for the owner's `AUT-WAIVE` decision; never a fabricated PASS |
| Merge invariant | LOW | AC9: nothing added calls `gh pr merge`; the grep in AC9 is run before hand-back |

## Configuration
- **Workers:** 1
- **Mode:** sequential
- **Estimated batches:** 2
- **Base Branch:** main
- **Split reason:** context-bound

## Handoff
```
/supervisor job: .supervisor/jobs/pending/2026-12-14-hand-merged-lane-closes-out.md
```

## Outcome
- **Status:** completed
- **Completed:** 2026-12-14T01:35:00Z
- **PR:** https://github.com/vikashruhilgit/loomwright/pull/1189
- **Branch:** feature/hand-merged-lane-closes-out
- **Files changed:** 24
- **Heal loop ran:** true
- **Heal decision:** PASS
- **Heal iterations:** 2
- **Red team advisory:** disabled
- **Until-mergeable dispatched:** false
- **Test guard:** armed
- **Summary:** fleet-closeout now closes out a --parallel lane whose PR the owner merged by hand (escalated / failed / drain_died park, or died / stalled / lost_to_reset lane) via lane-convert-ready --hand-merged, and holds it for the owner (human-only gate AUT-MERGED, lane-handmerge-decide close|keep, verified local salvage bundle) when the merged head leaves lane commits out. Phase 4.5: 3 review rounds, 2 fix iterations (leak/janitor marker lists, lanes.md step-10 exclusion, hand_merged lane-status key + pane/wave view, HO tests for the fail-closed branches); round 3 PASS with only LOW findings. CI green; ground truth 2/2.

## Not verified
- **coordinator AUT-MERGED ask and lane-policy catalog row** — Subtask 2's files, not in subtask 1's lane (subtask 1)
- **Validation 5 sandbox /automate --resume after a real GitHub hand merge** — no sandbox repo or real hand merge available to the worker (subtask 1)
- **real gh pr view --json headRefName,headRefOid and gh pr list --head from a lane clone** — stubbed in tests; no live GitHub calls (subtask 1)
- **doc mirrors: lane-status-json.md pr_state row, lanes.md state text, ARCHITECTURE_CONTRACTS Single write row incl. the branch deletion** — Subtask 2's files (subtask 1)
- **Validation 5: real hand merge in a sandbox GitHub repo, /automate --resume, fleet-closeout close-out and run-lock release** — no sandbox repo in this lane and merging a PR is the owner's action; evidence file states unrun with no verdict line (subtask 2)
- **coordinator's live AUT-MERGED ask as rendered by a host session** — no interactive coordinator run available in this lane; only the ask-site prose was checked, by check-gate-headers (subtask 2)
