# /automate's per-item decision line and gate-line fallback are scoped to the current item

## Status: done
- **PR:** https://github.com/vikashruhilgit/loomwright/pull/1044

**Story: /automate's per-item decision line and gate-line fallback are scoped to the current item** (type: story)

**As an** owner running a sequential `/automate` run over two or more items,
**I want** each item's dismissed-findings decision step to read only that item's own `pending_decisions` / `fix_now_reentered` state and its own gate line,
**so that** an item whose predecessor used its fix-now re-drain is still offered its own fix-now and asked its own question, instead of having its MEDIUM+ drafts followed up silently.

Source: GitHub issue https://github.com/vikashruhilgit/loomwright/issues/1018 (two sightings: run `automate-2026-11-28-163243`, item B #1011 → item A1 #1016; run `automate-2026-11-29-073720`, item 01 #1034 → item 02 #1036, where 2 HIGH + 1 MEDIUM escalated drafts were auto-followed-up with no question and item 02's own fix-now re-drain was refused).

## Problem

1. **The decision line survives PICK.** `loomwright/scripts/automate-helpers.d/runfile.sh` `current_set()` drops `## Current`'s `- escalation_cause:` line (on leaving `escalated` or an item change) and its `- ready_sha:` line (on an item change), but has no rule for `- pending_decisions: <n> | fix_now_reentered: <bool>`. That line is per-item state (`skills/automate-loop/run-file.md`: "present ONLY when this item produced dismissed-finding drafts"), yet no step removes it when the next item is picked. `automate-next-step.sh` `ns_fixnow_reentered` falls back to it (`PENDING_LINE`, the first `- pending_decisions:` line in `## Current`) whenever the sidecar has no `fix_now_reentered` — which is always the case for a new item, because `ns_bound` discards the previous item's sidecar. So item 2 reads item 1's `true`, the decide step sets `fixnow_offer=false`, and `ns_pending_n` can also read item 1's count.
2. **The gate-line fallback is run-wide.** The decide step's fallback for an unrecorded gate line (`ns_section '## Progress' | sed -nE 's/^- [^ ]+ dismissed decisions (asked after the park|not asked) — //p' | tail -n 1`) takes the LAST such Progress line in the whole run, so an item with no gate line of its own reuses the previous item's (sighting 1: A1 took item B's 19:04:09 line) and never calls `park-ask-gate` for itself.

## Evidence — reproduced 2026-11-30 on 11ecb38 (origin/main)

Scratch fixture (never a real run file): a two-item run file whose `## Current` holds item 1 parked `awaiting_merge` with `- pending_decisions: 0 | fix_now_reentered: true` and a `- ready_sha:` line, and whose `## Progress` holds `picked reqs/01-a.md`, a `dismissed decisions asked after the park — ask — fix-now allowed: PR OPEN (item 1)` line and an `owned drain started (fix-now re-drain)` line. Then the PICK write for item 2, exactly as `ns_picked` issues it:

```
$ bash scripts/automate-helpers.sh current-set "$RF" --item reqs/02-b.md --status running --pr null --branch null --pause-reason null
current-set: written
$ echo "- 2026-11-30T01:00:00Z picked reqs/02-b.md" >> "$RF"
## Current
- item: reqs/02-b.md | status: running | pr: null | branch: null
- pause_reason: null
- pending_decisions: 0 | fix_now_reentered: true      <- item 1's line, kept
                                                       (- ready_sha: was dropped)
gate-line fallback reads:
ask — fix-now allowed: PR OPEN (item 1)               <- item 1's gate line, read for item 2
```

## Goal

Moving to a new item clears every per-item decision record, and every fallback the decide step reads is limited to the current item's segment of the run, so item N's decision step behaves exactly as it would for the run's first item.

## Scope

1. **Drop the decision line on an item change.** An item-form `current-set` that changes the item removes `## Current`'s `- pending_decisions:` line, the same way it removes `- ready_sha:` (a same-item write keeps it). Update the `current_set` header comment, `skills/automate-loop/run-file.md` (the template comment and the "left to the steps that own them" sentence) and `docs/result-schemas/automate-run.md` (the `pending_decisions` / `fix_now_reentered` rows) in the same change, so every surface that says who removes the line says the same thing.
2. **Scope the gate-line fallback to the item.** The decide step's Progress fallback reads only the `dismissed decisions (asked after the park|not asked) — ` lines after the current item's LAST `picked <item>` line (the segment rule `ns_drain_owned` already uses). No line in the segment ⇒ the fallback is empty, so `park-ask-gate` runs for this item.
3. **Tests (two-item fixture).** Regression legs in the existing next-step / helpers suites: (a) `current-set` to a new item drops the line, a same-item `current-set` keeps it; (b) a two-item driver run where item 1 used its fix-now re-drain and item 2 parks with MEDIUM+ drafts: item 2's decide step has `fixnow_offer: true` and the driver asks the `AUT-DISMISS` question (not "followed up automatically"), and item 2's own fix-now re-drain is accepted; (c) item 2 with no gate line of its own does not reuse item 1's Progress gate line. Each leg pinned with a mutant (drop rule removed / segment scoping removed ⇒ the leg goes red), matching the existing `ready_sha` AC24 pin pattern in `test-automate-next-step.d/13-merge-parked.sh`.

## Non-goals

- Issue #1038 (`validation-gate` matching another story's `Verdict: PASS for Validation N` in a shared evidence file). Different mechanism (evidence-file diff scoping in `automate-lanes.sh`, not run-file item scoping); it gets its own run.
- The `owned_drain_*` line's per-item lifetime — not part of either sighting.
- Any change to `park-ask-gate`, `dismissed-drafts`, the fix-now one-per-item cap, or the sidecar's own `ns_bound` discard.

## Owner decisions

- 2026-11-30 (owner via coordinator): acceptance criteria are: PICK or current-set resets the per-item decision line; the gate-line fallback is scoped to the current item; tests with a two-item fixture show item 2 gets its own fix-now offer and question. Include #1038 only if the same item-scoping fix covers it cheaply — it does not (see Non-goals).

## Acceptance criteria

**The defect (each fails on today's code):**
- [ ] Given `## Current` holds item 1's `- pending_decisions: <n> | fix_now_reentered: true` line, when an item-form `current-set` sets a different item (the PICK write), then the line is gone from `## Current` (and `- ready_sha:` / `- escalation_cause:` are dropped as today).
- [ ] Given a two-item run where item 1 used its fix-now re-drain, when item 2 parks with MEDIUM+ dismissed drafts and its gate allows fix-now, then item 2's decide step records `fixnow_offer: true` and the driver asks the owner the batched `AUT-DISMISS` question; it does not print "followed up automatically (no question)".
- [ ] Given the same run, when the owner chooses fix-now for item 2, then item 2's fix-now re-drain is accepted (not refused as already used).
- [ ] Given `## Progress` holds item 1's `dismissed decisions asked after the park — …` line and item 2 has none of its own, when item 2's decide step needs a gate line, then it does not take item 1's line; it reads `park-ask-gate` for item 2.

**Kept behaviour (no regression):**
- [ ] Given a same-item `current-set` (status change on the same item), then the `- pending_decisions:` line is kept.
- [ ] Given item 2's own gate line already recorded after its park (a crash/resume), then the fallback reads that line and `park-ask-gate` is not re-run.
- [ ] Given a single item that used its fix-now re-drain, when it reaches the decide step again, then fix-now is still not offered a second time (the one-per-item cap holds).

**Tests:**
- [ ] Each defect AC above has a regression leg on a two-item scratch fixture, and the drop rule and the segment scoping each have a mutant pin that turns its leg red when removed.

## Priority: MVP
**Rationale:** the owner silently loses a decision on real HIGH findings in every multi-item run after a fix-now; seen twice in two days.

### Assumptions
- Defect evidence: reproduced — scratch two-item fixture on 11ecb38 (`current-set` output above); observed in runs `automate-2026-11-28-163243` and `automate-2026-11-29-073720` (issue #1018 and its comment).
- The sidecar's `fix_now_reentered` is already item-bound (`ns_bound` discards a previous item's sidecar), so the run-file line is the only leak path for that value.

### Dependencies
- Depends on: none. Blocks: none.

### Risks
- A resume landing between PICK and the decision line's rewrite: the line is gone, so `ns_pending_n` must still fall back to `dismissed-pending` (the RESUME truth source, `skills/automate-loop/resume.md` item 8) — covered by the kept-behaviour ACs and the existing suite.

## Validation (must pass before merge)
1. **Static — tests:** `bash scripts/ci-local.sh --affected` passes, including the new two-item legs and their mutant pins in `scripts/test-automate-next-step.sh` (its `.d/` legs) and `scripts/test-automate-helpers.sh`.
2. **Static — repro:** the scratch two-item fixture above, re-run on the PR head, shows no `- pending_decisions:` line in item 2's `## Current` and an empty gate-line fallback for item 2.

## Depends on
none

## Touches
loomwright/scripts/automate-helpers.d/runfile.sh
loomwright/scripts/automate-next-step.sh
loomwright/scripts/test-automate-next-step.sh
loomwright/scripts/test-automate-next-step.d/12-dismissed-batch.sh
loomwright/scripts/test-automate-next-step.d/13-merge-parked.sh
loomwright/scripts/test-automate-helpers.d/14-escalation.sh
loomwright/skills/automate-loop/run-file.md
loomwright/docs/result-schemas/automate-run.md
changelog.d

<!-- loomwright:requirement-closeout -->
## Status: done
- **Completed:** 2026-11-29T23:30:28Z
- **Brief:** .supervisor/jobs/done/2026-11-30-automate-per-item-decision-line-scoped.md
- **PR:** https://github.com/vikashruhilgit/loomwright/pull/1044
