# Supervisor Job: /automate's per-item decision line and gate-line fallback are scoped to the current item

## Environment
- **Project:** cetacean (the loomwright marketplace-wrapper checkout)
- **CLAUDE.md:** ✓ Found (fresh)
- **Git:** clean (0 files), branch: fix/1018-pending-decisions-item-scope
- **GitHub CLI:** ✓ Authenticated
- **Blockers:** 0 | **Warnings:** 1 (one prunable worktree, unrelated)
- **Source requirement:** .supervisor/requirements/2026-11-30-032520-automate-per-item-decision-line-and-gate-line-are-scoped-to-the-current-item.md
- **Base commit:** 11ecb38928e78db9e1b76780be6442a6c1631317

## Feasibility

| # | Check | Verdict | Detail |
|---|-------|---------|--------|
| 1 | Tech Stack Compatibility | GO | bash + awk run-file helpers; no new dependency |
| 2 | Dependency Availability | GO | none needed |
| 3 | Architecture Fit | GO | `current-set` already owns per-item drop rules (`escalation_cause`, `ready_sha`); the segment idiom already exists in `ns_drain_owned` |
| 4 | Scope vs Supervisor Capability | GO | ~10 files, well under the context-bound threshold; single subtask |
| 5 | Hard Blockers | GO | none |

**Overall Verdict:** GO

## Task
**Goal:** Moving to a new item clears `## Current`'s per-item `- pending_decisions:` line, and the decide step's gate-line fallback reads only the current item's segment of `## Progress`, so item N's dismissed-findings decision step behaves exactly as it does for the run's first item.

**Problem Statement:**
An owner running a sequential `/automate` run over two or more items needs each item's dismissed-findings decision step to read only that item's own `pending_decisions` / `fix_now_reentered` state and its own gate line, because otherwise an item whose predecessor used its fix-now re-drain is never offered its own fix-now and its MEDIUM+ drafts are followed up silently.
Currently, `current_set()` in `loomwright/scripts/automate-helpers.d/runfile.sh` drops `- escalation_cause:` and `- ready_sha:` on an item change but keeps `- pending_decisions: <n> | fix_now_reentered: <bool>`; `ns_fixnow_reentered` in `loomwright/scripts/automate-next-step.sh` falls back to that line (`PENDING_LINE`) for a new item whose sidecar has no `fix_now_reentered`, so item 2 reads item 1's `true`. Separately, the decide step's gate-line fallback (`sed -nE 's/^- [^ ]+ dismissed decisions (asked after the park|not asked) — //p' | tail -n 1`) takes the LAST such Progress line of the whole run. Seen twice (issue #1018: runs `automate-2026-11-28-163243` and `automate-2026-11-29-073720`, where 2 HIGH + 1 MEDIUM drafts were followed up with no question).
Success looks like: a two-item scratch fixture where item 1 used its fix-now re-drain gives item 2 `fixnow_offer: true`, an `AUT-DISMISS` ask and an accepted fix-now re-drain, and an item with no gate line of its own runs `park-ask-gate` for itself.

## Acceptance Criteria

**The defect (each fails on today's code):**
- [ ] AC1 — Given `## Current` holds item 1's `- pending_decisions: <n> | fix_now_reentered: true` line, when an item-form `current-set` sets a different item (the PICK write), then the line is gone from `## Current` (and `- ready_sha:` / `- escalation_cause:` are dropped as today).
- [ ] AC2 — Given a two-item run where item 1 used its fix-now re-drain, when item 2 parks with MEDIUM+ dismissed drafts and its gate allows fix-now, then item 2's decide step records `fixnow_offer: true` and the driver asks the owner the batched `AUT-DISMISS` question; it does not print "followed up automatically (no question)".
- [ ] AC3 — Given the same run, when the owner chooses fix-now for item 2, then item 2's fix-now re-drain is accepted (not refused as already used).
- [ ] AC4 — Given `## Progress` holds item 1's `dismissed decisions asked after the park — …` line and item 2 has none of its own, when item 2's decide step needs a gate line, then it does not take item 1's line; it reads `park-ask-gate` for item 2.

**Kept behaviour (no regression):**
- [ ] AC5 — Given a same-item `current-set` (status change on the same item), then the `- pending_decisions:` line is kept.
- [ ] AC6 — Given item 2's own gate line already recorded after its park (a crash/resume), then the fallback reads that line and `park-ask-gate` is not re-run.
- [ ] AC7 — Given a single item that used its fix-now re-drain, when it reaches the decide step again, then fix-now is still not offered a second time (the one-per-item cap holds).

**Tests:**
- [ ] AC8 — Each defect AC above (AC1–AC4) has a regression leg on a two-item scratch fixture (built the way the requirement's evidence builds it: item 1's `## Current` + Progress lines, then the PICK write `current-set --item <item 2> --status running --pr null --branch null --pause-reason null` and a `picked <item 2>` line), and the drop rule and the segment scoping each have a mutant pin that turns its leg red when removed (rows in `## Pin mutations`), matching the existing `ready_sha` AC24 pin pattern in `test-automate-next-step.d/13-merge-parked.sh`.

**Docs (Scope 1):**
- [ ] AC9 — Given the change, then the `current_set` header comment, `loomwright/skills/automate-loop/run-file.md` (the `pending_decisions` template comment, the "left to the steps that own them" sentence and the `When --item changes … ready_sha … dropped` sentence) and `loomwright/docs/result-schemas/automate-run.md` (the `pending_decisions` and `fix_now_reentered` rows) all say the same thing: an item-form `current-set` that changes the item removes the line; a same-item write keeps it.

**Release:**
- [ ] AC10 — A `changelog.d/<slug>.md` fragment describes the fix (no hand-edited version files; `bash scripts/check-version-bump.sh` passes).

## Scope widening
- loomwright/scripts/fixtures/automate-golden/reconcile-closeout-merged/expected.md
- accepted: LP-SCOPE 2026-11-30

## Golden fixture note

> `loomwright/scripts/fixtures/automate-golden/reconcile-closeout-merged/expected.md` is outside the requirement's Touches (asked at save time): this golden case PICKs a new item (`39a-sweep-and-janitor.md` → `18-backlog-board-and-right-size.md`) while `## Current` holds `- pending_decisions: 2 | fix_now_reentered: false`; its `expected.md` still carries that line after the PICK, so the drop rule makes it differ by exactly that one line. The edit is deleting that single line from `expected.md` (the `- owned_drain_started:` line stays — its lifetime is a non-goal).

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
| run-file writer | `loomwright/scripts/automate-helpers.d/runfile.sh` (737 — `current_set` is the single authority for `## Current` drop rules; one new drop flag beside `drop_ready`) | — | HIGH |
| driver | `loomwright/scripts/automate-next-step.sh` (4354 — the decide step's own fallback; the segment read is a small function beside `ns_drain_owned`, which owns the same idiom) | — | HIGH |
| test runner (extract) | `loomwright/scripts/test-automate-next-step.sh` (2945 — extract `mp_rf_mutant` from `13-merge-parked.sh` into a shared `build_rf_mutant <name> <exact drop line>` beside `build_mutant`, because parts 12 and 13 now both need a runfile.sh mutant; never a second copy) | — | HIGH |
| next-step legs | `loomwright/scripts/test-automate-next-step.d/12-dismissed-batch.sh` (370), `loomwright/scripts/test-automate-next-step.d/13-merge-parked.sh` (419) | — | HIGH |
| helpers legs | `loomwright/scripts/test-automate-helpers.d/14-escalation.sh` (418 — beside its existing current-set drop-rule checks for `escalation_cause`) | — | HIGH |
| golden fixture | `loomwright/scripts/fixtures/automate-golden/reconcile-closeout-merged/expected.md` (one line deleted — see `## Golden fixture note`) | — | HIGH |
| docs | `loomwright/skills/automate-loop/run-file.md` (86), `loomwright/docs/result-schemas/automate-run.md` (167) | — | HIGH |
| release | — | `changelog.d/automate-pending-decisions-item-scope.md` | HIGH |

**Module layout:** every new responsibility has one home — the drop rule in `current_set` (runfile.sh, the sole `## Current` drop-rule authority), the item-segment gate-line read as one small function in automate-next-step.sh next to `ns_drain_owned` (the existing item-segment reader), the runfile mutant builder extracted once into test-automate-next-step.sh (2+ parts need it), new legs appended to the parts that already own those behaviours (12: decision step, 13: AC24 current-set drop pins, 14: helpers-level current-set drop checks).

**Blast radius:** `twin-graph.sh` returns no edges for the touched subsystems — section omitted.

## Touched-file invariants

> Grounded at base `11ecb38928e78db9e1b76780be6442a6c1631317`. Every worker re-checks the entries for the files in its lanes before hand-back.

- **`loomwright/scripts/automate-helpers.d/runfile.sh`** — keep: idempotency (`echo "current-set: unchanged"` when nothing changes — a same-item write with the line present must still be `unchanged` if no other field changes), refusals with the file byte-unchanged, and the single install path `_runfile_install "$tmp" "$out" full current-set`; values reach awk only through the environment (`Values reach awk through the ENVIRONMENT (never awk -v`); reuse: the `drop_ready` pattern exactly — a detection `awk '/^## Current/ && !s { s=1; c=1; next } /^## / { c=0 } c && /^- ready_sha:/ { f=1 } END { exit !f }'` gated on `[ "${old_item#./}" != "${item#./}" ]`, a `CS_DROP_*` env var, and a skip arm in the rewrite awk; the new skip arm is exactly the line `    c && dpend == 1 && /^- pending_decisions:/ { next }` (four-space indent, occurs once — the pin mutations delete it by that literal); mirror: the existing `    c && dready == 1 && /^- ready_sha:/ { next }` must remain present exactly once (13-merge-parked's AC24d mutant greps it with `grep -cxF`); the run-level form (no `--item`) never drops the line; pinned by: `loomwright/scripts/test-automate-next-step.d/13-merge-parked.sh` (`c && dready == 1 && /^- ready_sha:/ { next }`), `loomwright/scripts/test-automate-helpers.d/14-escalation.sh` (`ESC current-set: status done (closeout) removes the escalation line`).
- **`loomwright/scripts/automate-next-step.sh`** — keep: the gate-line order in the decide step — the sidecar first (`gl="$(st ask_gate_line)"`), then the recorded Progress line, then `park-ask-gate` only when both are empty (`gl="$(bash "$H" park-ask-gate "$RF" "$ITEM" "$PR" --wait 75 2>/dev/null | tail -n 1)"`); the fix-now offer line unchanged (`[ "$gate_ok" = 1 ] && [ "$(ns_fixnow_reentered)" = false ] && st_set fixnow_offer true || st_set fixnow_offer false` — pinned by 12-dismissed-batch's `db_pin AC4` anchor `st_set fixnow_offer true || st_set fixnow_offer false`); `ns_pending_n` keeps reading the truth source (`bash "$H" dismissed-pending "$RF"`) and `ns_pending_write` keeps its insert rule (`NS_HAS="${PENDING_LINE:+1}"`), so a resume between PICK and the line's rewrite still works; reuse: the item-segment awk of `ns_drain_owned` (`if (index(x, "picked ") == 1) { p = substr(x, 8); sub(/[ ;,].*/, "", p); sub(/^\.\//, "", p); seg = (p == it); own = 0; next }`, item passed through the environment as `NS_I="${ITEM#./}"`) — the new reader resets on each `picked` line and keeps only lines of the item's LAST segment, matching only `dismissed decisions (asked after the park|not asked) — ` lines; the new reader's picked-line reset contains the exact literal `seg = (p == it); gl = ""` (occurs once — the pin mutation flips it); pinned by: `loomwright/scripts/test-automate-next-step.d/12-dismissed-batch.sh` (`db_pin AC4`), the golden cases under `loomwright/scripts/fixtures/automate-golden/` whose input carries a recorded gate line (`park-first-decisions-recorded`, `fix-now-became-follow-up`, `dismissed-fix-now-re-drain`, …), each of which has its `picked <item>` line before its gate line, so the scoped read still finds the recorded line.
- **`loomwright/scripts/test-automate-next-step.sh`** — keep: `build_mutant`'s gates (anchor once, non-empty, differs, `bash -n`) and its fresh-dir rule (`# a fresh dir every time: re-linking into a reused one makes`), mirrored in `build_rf_mutant`; `TNS_PARTS` / `TNS_GROUPS` unchanged (no new part file); the extracted builder must produce the same mutant `mp_rf_mutant` produced (13-merge-parked's AC24d stays green-on-real, red-on-mutant).
- **`loomwright/scripts/test-automate-next-step.d/12-dismissed-batch.sh`, `loomwright/scripts/test-automate-next-step.d/13-merge-parked.sh`** — keep: each part's leg-table loop and `LEG_MSG` convention (`if "$mp_fn" "$DRIVER"; then ok "MP $mp_id: $mp_what"; else no "MP $mp_id: $LEG_MSG"; fi`), pins only under `if [ "${NS_SKIP_MUTANTS:-}" != 1 ]; then`; the header `LEGS` comment lists each new leg with the AC it pins.
- **`loomwright/scripts/test-automate-helpers.d/14-escalation.sh`** — keep: its own direct-call shape, no leg table or `LEG_MSG`: `run_h bash "$H" current-set "$ESC_RF" …` followed by an `ok "ESC current-set: …"` / `no …` line; the new `- pending_decisions:` drop (item change) and keep (same item) checks go beside `ESC current-set: a changed item (PICK of the next item) removes the previous item's escalation line`, in the same shape; the existing escalation-line checks stay byte-unchanged.

## Pin mutations

| Pin | Mutation (one line, applied to the code the pin protects) |
|-----|-------------------------------------------------------------|
| `loomwright/scripts/test-automate-next-step.d/13-merge-parked.sh` — the new pending-line drop leg (AC1/AC5: an item change drops `- pending_decisions:`, a same-item `current-set` keeps it) | delete `c && dpend == 1 && /^- pending_decisions:/ { next }` in `loomwright/scripts/automate-helpers.d/runfile.sh` |
| `loomwright/scripts/test-automate-next-step.d/12-dismissed-batch.sh` — the new two-item leg (AC2/AC3: item 2's `fixnow_offer: true`, the `AUT-DISMISS` ask, fix-now accepted) | delete `c && dpend == 1 && /^- pending_decisions:/ { next }` in `loomwright/scripts/automate-helpers.d/runfile.sh` |
| `loomwright/scripts/test-automate-next-step.d/12-dismissed-batch.sh` — the new two-item gate-line leg (AC4: item 2 with no gate line of its own runs `park-ask-gate`, never item 1's line) | flip `seg = (p == it); gl = ""` → `seg = 1` in `loomwright/scripts/automate-next-step.sh` |
| `loomwright/scripts/test-automate-next-step.d/12-dismissed-batch.sh` — the new AC6 resume leg (item 2's own gate line recorded after its park is read; `park-ask-gate` is not re-run) | flip `seg = (p == it); gl = ""` → `seg = 0; gl = ""` in `loomwright/scripts/automate-next-step.sh` |
| `loomwright/scripts/test-automate-helpers.sh` — the new `14-escalation.sh` checks `ESC current-set: a changed item drops the previous item's pending_decisions line` (and its same-item keep check) | delete `c && dpend == 1 && /^- pending_decisions:/ { next }` in `loomwright/scripts/automate-helpers.d/runfile.sh` |

AC7 (the one-per-item fix-now cap) is already pinned by `db_pin AC4` in `12-dismissed-batch.sh` (anchor `st_set fixnow_offer true || st_set fixnow_offer false`); the brief adds no new pin for it.

## Subtask Structure

| # | Title | Acceptance Criteria Subset | Est. Files (modify/create) | Skills | Status |
|---|-------|---------------------------|---------------------------|--------|--------|
| 1 | Scope the decision line and gate-line fallback to the current item | all | 9 modify, 1 create | `skills/unit-testing/SKILL.md`, `skills/automate-loop/SKILL.md` | LAUNCHABLE |

### Subtask Contracts

```yaml
# Subtask 1
provides:
  - {kind: "symbol", path: "loomwright/scripts/automate-helpers.d/runfile.sh", name: "c && dpend == 1 && /^- pending_decisions:/ { next }"}
  - {kind: "symbol", path: "loomwright/scripts/automate-next-step.sh", name: "seg = (p == it); gl = \"\""}
  - {kind: "symbol", path: "loomwright/scripts/test-automate-next-step.sh", name: "build_rf_mutant"}
  - {kind: "file", path: "changelog.d/automate-pending-decisions-item-scope.md"}
requires: []
lanes:
  - "loomwright/scripts/automate-helpers.d/runfile.sh"
  - "loomwright/scripts/automate-next-step.sh"
  - "loomwright/scripts/test-automate-next-step.sh"
  - "loomwright/scripts/test-automate-next-step.d/12-dismissed-batch.sh"
  - "loomwright/scripts/test-automate-next-step.d/13-merge-parked.sh"
  - "loomwright/scripts/test-automate-helpers.d/14-escalation.sh"
  - "loomwright/scripts/fixtures/automate-golden/reconcile-closeout-merged/expected.md"
  - "loomwright/skills/automate-loop/run-file.md"
  - "loomwright/docs/result-schemas/automate-run.md"
  - "changelog.d/automate-pending-decisions-item-scope.md"
external_requires: []
```

## Parallelism Analysis

single-agent (no fan-out)

### Batch Plan
- **Recommended workers:** 1

## Skill References

| Subtask | Skills |
|---------|--------|
| 1 | `skills/unit-testing/SKILL.md`, `skills/automate-loop/SKILL.md` (§6 "Dismissed-findings decision step"; `run-file.md`, `per-item-loop.md`) |

## Risk Assessment

| Risk | Impact | Mitigation |
|------|--------|------------|
| Prior churn (postmortem ledger): `automate-next-step.sh` (18 entries) and `runfile.sh` (11) — recurring `self_heal_churn` / `drain_churn`, and a `self_heal_miss` recurred on these paths | HIGH | Run the PR's own gates before push (`bash scripts/ci-local.sh --affected`, plus `test-automate-next-step.sh` and `test-automate-golden.sh` directly); prove each new pin red on its mutant locally (`scripts/run-pin-mutations.sh` on the brief) rather than trusting the leg's green run |
| A resume landing between PICK and the line's rewrite finds no line | MEDIUM | `ns_pending_n` reads `dismissed-pending` (the RESUME truth source, `skills/automate-loop/resume.md` item 8), never the line; `ns_pending_write` inserts the line when absent — AC6/AC7 legs and the existing suite cover it |
| A golden case whose PICK changes the item now differs by the dropped line | MEDIUM | Only `reconcile-closeout-merged` carries the line across an item change (checked: every golden `input.md` with a `- pending_decisions:` line); delete that one line from its `expected.md` (`## Golden fixture note`) and run `test-automate-golden.sh` and `test-automate-next-step.sh`'s golden part |
| The segment-scoped fallback misses a recorded gate line in a fixture whose gate line precedes its `picked` line | LOW | Every golden `input.md` carrying a recorded gate line also carries its `picked <item>` line earlier (checked); the AC6 leg pins the resume read |
| Mirrored docs drift (run-file.md vs automate-run.md vs the header comment) | LOW | AC9 names every surface; the second house rule above (restating copies updated in the same change) |

## Configuration
- **Workers:** 1
- **Mode:** single-agent
- **Estimated batches:** 1
- **Base Branch:** main

## Handoff
```
/supervisor job: .supervisor/jobs/pending/2026-11-30-automate-per-item-decision-line-scoped.md
```

## Outcome
- **Status:** completed
- **Completed:** 2026-11-29T23:18:06Z
- **PR:** https://github.com/vikashruhilgit/loomwright/pull/1044
- **Branch:** feature/automate-per-item-decision-line-scoped
- **Files changed:** 11
- **Heal loop ran:** true
- **Heal decision:** PASS
- **Heal iterations:** 0
- **Red team advisory:** disabled
- **Until-mergeable dispatched:** false
- **Test guard:** armed
- **Summary:** current-set now drops the per-item pending_decisions line on an item change, and the decide step's gate-line fallback reads only the current item's Progress segment (ns_item_gate_line). Two-item regression legs plus 5 mutant pins, docs aligned, golden fixture updated, changelog fragment added. Phase 4.5 review PASS on round 1; one LOW (the loop-inventory row AL-621 was not extended) dismissed below the MEDIUM floor.

## Not verified
- **a live multi-item /automate run (real PICK, park and decide across two items)** — the two-item legs simulate item 2's park with same-item current-set writes (subtask 1)
