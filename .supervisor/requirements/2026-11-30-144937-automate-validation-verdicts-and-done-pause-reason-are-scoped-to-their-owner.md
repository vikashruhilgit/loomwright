# /automate's validation verdicts are scoped to the item, and a done run carries no park reason

## Status: done
- **PR:** https://github.com/vikashruhilgit/loomwright/pull/1061

**Story: /automate's validation verdicts are scoped to the item, and a done run carries no park reason** (type: story)

**As an** owner running `/automate` over a queue whose items share evidence files and whose merges race a `--resume`,
**I want** the READY-park validation gate to count only a verdict that belongs to the item being gated, and a run that ends `done` to carry no stale `pause_reason`,
**so that** an item with no live evidence can never pass on another item's verdict, and dashboards never report a finished run as lock-parked.

Sources: GitHub issues #1038 and #1043 (#1058 is a duplicate of #1043).

## Problem

1. **#1038: the validation gate is not scoped to the item.** `loomwright/scripts/automate-lanes.d/evidence.sh` (`_lanes_ev_parse` / `_lanes_ev_load` / `_lanes_ev_step`) accepts any `Verdict: PASS for Validation <n>` line in any `docs/evidence/*.md` file the PR adds or changes. It is reached through `readiness.sh` `_lanes_validation_rows`, the one reader that `validation-gate` and `lane-readiness` share. In run `automate-2026-11-29-073720`, item `orca-claim/02` (#1036) passed on item 01's verdict. `docs/evidence/pr-claim-live.md` already held 01's `Verdict: PASS for Validation 2` on base. #1036 only MODIFIED the file, adding an unrun `## Story 02 — drains` section, and both stories number their live step "Validation 2".
2. **#1043: a done run keeps a stale `pause_reason`.** `loomwright/scripts/automate-next-step.sh` `ns_terminate`'s `## Status: done` exit writes the status but never clears `## Current`'s run-level `- pause_reason:` line. `finalize-empty` already writes `current-set --pause-reason null`. So a run whose last park was `run_lock_held` ends `## Status: done` + `- pause_reason: run_lock_held`. That park came from a race. `ns_pick`'s run-lock acquire parks `run_lock_held` immediately, even when the holder is this run's OWN merge-watcher closeout (`owner=automate-closeout:<run_id>`). The closeout holds the lock for only a few seconds, and the park overwrote the closeout's `awaiting_go`.

## Evidence — reproduced 2026-11-30 on da75115 (origin/main)

#1038 scratch fixture (gh stubbed). The evidence file's `changeType` is `MODIFIED`. The file holds 01's unlabelled `Verdict: PASS for Validation 2` + fenced output, then `## Story 02 — drains` / `V2 status: unrun`. The item `reqs/02-drains.md` has V2 `**Running system — live drain:**`, and the PR body evidences nothing:

```
$ LOOMWRIGHT_GH_BIN=<stub> bash scripts/automate-lanes.sh validation-gate <rf> reqs/02-drains.md <pr-url>
validation-gate: ok — 1 running-system step(s) evidenced (V2 in docs/evidence/pr-claim-live.md)    <- must be `unrun`
```

#1043: the golden case `scripts/fixtures/automate-golden/termination-queue-resolved` was copied to scratch with its input's `- pause_reason: null` changed to `- pause_reason: run_lock_held`, then run with `NS_CASES=termination-queue-resolved bash scripts/test-automate-next-step.sh`:

```
FAIL: termination-queue-resolved: run file differs
 ## Current
 - item: …39a-sweep-and-janitor.md | status: done | pr: …/pull/555 | branch: feature/af39a-sweep
-- pause_reason: null
+- pause_reason: run_lock_held          <- ## Status: done, park reason kept
```

## Goal

The validation gate reads only verdicts that can be attributed to the gated item, and the single-item evidence files used today give the same results as before. Every `## Status: done` exit leaves `pause_reason: null`, and PICK does not park on a lock held for a moment by this run's own closeout.

## Scope

1. **Item-labelled verdict (#1038).** Add a labelled form `Verdict: <PASS|FAIL|NOT-RUN> for <item> Validation <n>` (column 0, outside any fence, the rest of the grammar unchanged). `<item>` is one token. It names the gated item when, after a leading `./` and a trailing `.md` are stripped, its basename equals the item file's stem, so the stem, the repo-relative path and the path with `.md` all match. A line labelled for another item is ignored completely: it is neither a PASS nor a FAIL for this item.
2. **Unlabelled verdicts only in a file this PR adds (back-compat).** The existing unlabelled form counts only in an evidence file whose `changeType` in `gh pr view --json headRefOid,files` is `ADDED`, the single-item case every evidence file uses today. In a file the PR modifies or renames, or one with a missing or other `changeType` (fail CLOSED), an unlabelled line declares nothing for any item. The step's NOT-RUN text names the file and the reason, for example `<path>: unlabelled verdict in a file this PR does not add — name the item`. Worst-wins across candidates stays, counting only this item's lines.
3. **Remedy text.** Every NOT-RUN remedy recommends the labelled form: add `Verdict: PASS for <item-stem> Validation <n>` and the fenced output to the step's docs/evidence/ file in this PR.
4. **Document the rule in the same change, on every surface that states it:** the header comments of `evidence.sh`, `readiness.sh` and `validation-gate` in `automate-lanes.sh`, the `#:` `validation-gate` row in `automate-helpers.sh`, `skills/automate-loop/modes-and-merge-gate.md`, `skills/automate-loop/per-item-loop.md`, `skills/supervisor-readiness/SKILL.md`'s Evidence rule, `skills/user-story-writing/SKILL.md`'s Running system template line, `docs/result-schemas/automate-run.md` and `docs/rationale/automate-loop.md`. State the limit: two items in different folders with the same stem share a label.
5. **Clear `pause_reason` at the done exit (#1043a).** `ns_terminate`'s `## Status: done` exit also writes `current-set <rf> --pause-reason null` (the run-level form). Add the row for that exit to `skills/automate-loop/run-file.md`'s current-set call table.
6. **Wait for this run's own closeout at PICK (#1043b).** When `ns_pick`'s acquire is refused with exactly `run_lock_held owner=automate-closeout:<this run_id> …`, PICK retries the acquire within a bound before it parks. For example, up to 12 tries × `NEXT_STEP_LOCK_RETRY_SECONDS`, the seam `ns_lock_window` already uses. The implementer chooses the exact bound and states it in the driver header and in `per-item-loop.md`'s PICK-time run-lock paragraph. Any other holder parks at once, as today. A lock still held when the bound runs out parks `run_lock_held` as today.
7. **Tests.** `scripts/test-automate-lanes.d/07-evidence-files.sh`: its gh stub emits `changeType`, `ADDED` by default so the existing legs keep their meaning, with a knob that sets `MODIFIED` or leaves the field out. Next-step: a new golden case for the stale-reason terminate (a `termination-queue-resolved` variant seeded with `run_lock_held`, registered in `MAP.tsv`), and PICK legs for the lock race. Every defect leg is pinned by a mutant, following the existing Pin mutations pattern (EV13 in the evidence part, the `test-automate-next-step.d` mutant parts).

## Non-goals

- Rewriting other stories' existing evidence files (for example `docs/evidence/pr-claim-live.md`).
- Any change to the PR-body evidence reader (`_lanes_rd_section`) or to the waiver path.
- `run-lock.sh` itself, and closeout's own lock behaviour.
- Making a `run_lock_held` park that does happen leave `## Current`'s `pause_reason` untouched. The done-exit reset covers the stale value.

## Owner decisions

- 2026-11-30 (owner via coordinator): fix #1038 and #1043/#1058 together in ONE requirement. Scope the gate to the current item, for example with an item-labelled verdict (`Verdict: PASS for <item-id> Validation N`) or with evidence declared per item. Keep backward compatibility for single-item evidence files, and document the rule. A run terminated as done resets `pause_reason` to null. The owner asked whether the race should wait or retry rather than park. Decided here: wait, within a bound, and only for this run's own closeout lock. Close #1058 as a duplicate of #1043.
- Sizing: `right-size` reads this item as `large (42 files)`, but 22 of those are the pending fragments under `changelog.d/`, which the `changelog.d` entry counts one by one. The story's real set is 20 files, so it is kept as one story, as the owner asked (no split).

## Acceptance criteria

**#1038, the defect (each leg fails on today's code):**
- [ ] Given a shared evidence file the PR MODIFIED that holds another story's unlabelled `Verdict: PASS for Validation 2` + fenced output and an unrun section for this item, and a PR body with no evidence, when `validation-gate` runs for this item, then it prints `validation-gate: unrun — V2 …`. The text names the file as holding an unlabelled verdict in a file the PR does not add, and ends with the labelled-form remedy.
- [ ] Given the same file with a line `Verdict: PASS for <this item's stem> Validation 2` + fenced output, when the gate runs, then it prints `ok … (V2 in <path>)`. The same holds when the label is the repo-relative path, with or without `.md`.
- [ ] Given a file whose only V2 line is labelled for ANOTHER item (PASS, or FAIL), when the gate runs for this item, then that line neither passes nor fails V2: the gate reads `unrun`, and no `declared FAIL` names that line.
- [ ] Given a file with no `changeType` in the PR's file list and an unlabelled PASS line, then that line does not count (fail CLOSED).
- [ ] `lane-readiness`'s V2 row gives the same result and evidence text as `validation-gate` for the MODIFIED-shared-file case (the one shared reader).

**#1038, kept behaviour:**
- [ ] Given an evidence file the PR ADDED with an unlabelled `Verdict: PASS for Validation <n>` + fenced output, then the gate prints `ok` exactly as today (the single-item back-compat case). All existing EV legs pass with the stub's default `ADDED`.
- [ ] Given candidates that declare the same step for this item, then the worst declared result still wins (FAIL over NOT-RUN over PASS).

**#1043, the defect:**
- [ ] Given a run whose `## Current` holds a run-level `pause_reason: run_lock_held` and whose Queue is fully resolved, when the driver takes the done exit, then the run file reads `## Status: done` and `- pause_reason: null`.
- [ ] Given PICK's acquire refused by `owner=automate-closeout:<this run_id>`, and the lock freed within the bound, when `--resume` runs, then PICK acquires and continues. No `run_lock_held` park line and no `pause_reason: run_lock_held` is written.

**#1043, kept behaviour:**
- [ ] Given the same holder still holding the lock past the bound, then PICK parks `run_lock_held` exactly as today.
- [ ] Given a holder that is any other owner (another run's `automate:<id>`, or another run's `automate-closeout:<other id>`), then PICK parks at once with no retry: the lock stub records exactly one acquire.
- [ ] The existing `termination-queue-resolved` and `termination-limit-reached` golden cases are unchanged, and the `limit_reached` park still writes `pause_reason: limit_reached`.

**Tests:**
- [ ] Each defect AC above has a regression leg, and each leg has a mutant pin that turns it red when the fix is removed. The pins cover: removing label matching, removing the ADDED-only rule, counting another item's labelled line, removing the done-exit reset, removing the own-closeout wait, and widening the wait to any holder.

## Priority: MVP
**Rationale:** #1038 lets a fail-CLOSED correctness gate read "clean" for an item with no live evidence whenever a multi-story evidence file is involved. #1043 makes boards and `/backlog` misreport finished runs. Both were seen on real runs this week.

### Assumptions
- Defect evidence: reproduced — #1038 by a scratch `validation-gate` fixture on da75115 (output above); #1043 by the `termination-queue-resolved` golden case seeded with `run_lock_held` on da75115 (diff above). Both were also observed in runs `automate-2026-11-29-073720` and `automate-2026-11-30-095825`.
- `gh pr view --json files` returns a per-file `changeType` (`ADDED` / `MODIFIED` / …). Verified on gh 2.102.0 against #1036: `"changeType":"MODIFIED"` for `docs/evidence/pr-claim-live.md`.
- Item stems (`<YYYY-MM-DD-HHMMSS>-<slug>`, or a queue's `NN-<slug>`) are unique in practice. The docs state the limit.
- Closeout's locked section is short (seconds), so the bound only needs to cover it, never a real second session.

### Dependencies
- Depends on: none. Blocks: none.

### Risks
- A later PR for the SAME item that modifies an existing evidence file now needs a labelled line. The remedy text names the fix, and the gate fails closed (`unrun`), never open.
- A hung closeout delays a `--resume` by up to the bound. The fallback park keeps the delay finite.

## Validation (must pass before merge)
1. **Static — tests:** `bash scripts/ci-local.sh --affected` passes, including the new EV legs in `scripts/test-automate-lanes.d/07-evidence-files.sh`, the next-step golden case and PICK legs, and every mutant pin named in the Tests AC.
2. **Static — repro:** the two scratch repros above, re-run on the PR head, print `validation-gate: unrun — V2 …` for the shared MODIFIED file and leave `- pause_reason: null` in the done run file.

## Depends on
none

## Touches
loomwright/scripts/automate-lanes.d/evidence.sh
loomwright/scripts/automate-lanes.d/readiness.sh
loomwright/scripts/automate-lanes.sh
loomwright/scripts/automate-helpers.sh
loomwright/scripts/automate-next-step.sh
loomwright/scripts/test-automate-lanes.sh
loomwright/scripts/test-automate-lanes.d/07-evidence-files.sh
loomwright/scripts/test-automate-next-step.sh
loomwright/scripts/test-automate-next-step.d/04-pick-resume.sh
loomwright/scripts/test-automate-next-step.d/09-mutants-tail.sh
loomwright/scripts/test-automate-next-step.d/10-mutants-pick-fresh.sh
loomwright/scripts/fixtures/automate-golden/MAP.tsv
loomwright/scripts/fixtures/automate-golden/termination-done-clears-pause-reason
loomwright/skills/automate-loop/run-file.md
loomwright/skills/automate-loop/per-item-loop.md
loomwright/skills/automate-loop/modes-and-merge-gate.md
loomwright/skills/supervisor-readiness/SKILL.md
loomwright/skills/user-story-writing/SKILL.md
loomwright/docs/result-schemas/automate-run.md
loomwright/docs/rationale/automate-loop.md
changelog.d

<!-- loomwright:requirement-closeout -->
## Status: done
- **Completed:** 2026-11-30T18:41:18Z
- **Brief:** .supervisor/jobs/done/2026-11-30-automate-verdicts-scoped-done-pause-null.md
- **PR:** https://github.com/vikashruhilgit/loomwright/pull/1061
