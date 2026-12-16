# /automate routes each item by tier: trivial, standard, risky

## Status: done
- **PR:** https://github.com/vikashruhilgit/loomwright/pull/1208

Source: owner request, 2026-12-04, after `/automate` of hub ENT-10442 (a one-key copy change) took more than 75 minutes and was still before its PR.

**As an** owner who queues work of every size into `/automate`,
**I want** the engine to sort each item into a tier (trivial, standard or risky) and run only the phases that tier needs,
**so that** a small, low-risk change gets a reviewed PR in minutes, while risky work keeps the full pipeline and gets more scrutiny, not less.

### Problem (checked against origin/main, 9da358d)

1. Every item takes the same route: Launch Pad (with mandatory Plan Review), then Supervisor, then the owned `/review-pr` drain, each as a fresh headless session (`automate-next-step.sh` `ns_plan` at about line 2509 always spawns `launch-pad`).
2. Task size is measured but never used for routing. `right-size` prints `small|ok|large|unknown` and is "information for the owner, never a gate … `automate-next-step.sh` never calls it" (`skills/automate-loop/intake.md` line 34). Its own header records the cost: "the floor (~$17-20, four or more questions) is paid even by a one-file change" (`automate-helpers.d/right-size.sh`).
3. Risk is measured, but only at the end. `classify-risk.sh` already has a `--paths` mode for a path list with no diff (used by `gate-auto.sh` on a brief's File Impact Map), but its verdict only parks auto-merge (gate-eval condition 6) and escalates `LP-SAVE`. It never changes which phases run.
4. `right-size` counts every Touches entry the same way. Hub ENT-10442 changed 3 source files (a component and two locale files) and 5 test files (one unit spec and four e2e specs). It counted 8 and printed `ok`, so even a size gate would have kept it on the full route.
5. The only lighter routes are flags the owner must know to set: `--inline-phases` and `--cheap`. The Supervisor fast path from before v15.15.0 is gone (`docs/rationale/supervisor.md`).

Measured on 2026-12-04, run `automate-2026-12-04-132038` in hub: `picked` at 07:50:50Z, Launch Pad saved at 08:05:55Z (three plan-review rounds and one scope question), Supervisor still in EXECUTE at 09:04Z. The code edits were in the working tree well before that.

## Acceptance Criteria

**The tier verdict (a script, never a model)**
- [ ] Given a Queue item, when PICK runs, then a new read-only helper `automate-helpers.sh tier <item>` prints one line, `<item>: trivial|standard|risky (<reasons>)`, and the driver records it in `## Current` (`tier: <t> | tier_reasons: <r>`) and in one `## Progress` line.
- [ ] `tier` reads the item's Touches set the way `right-size` does (the same parser and companion pass), splits it into source and test entries (test: a path under a `__tests__/`, `test/`, `tests/`, `e2e/` or `spec/` directory, or named `*.test.*`, `*.spec.*` or `test-*.sh`), and runs `classify-risk.sh --paths` over the whole set.
- [ ] **risky** when `classify-risk` returns `high_risk: true`, or the requirement names a schema or migration change, a cross-service contract, or infra (Touches under `migrations/`, `terraform/` or `packages/contracts/`, or a project `.agent/risk.json` path). Reasons name each cause.
- [ ] **trivial** only when all of these hold: `high_risk: false`, at most `tier_trivial_source_files` source entries (default 3), at most `tier_trivial_total_files` entries in all (default 10), no `## Part ` headings, no `## Rule conflicts (open decisions)` section, and Touches is known.
- [ ] **standard** otherwise. When unsure, it falls toward the fuller route: Touches `unknown`, `high_risk: null`, an unreadable item, or a malformed config all give `standard`, or `risky` when `classify-risk` was the part that failed. Never `trivial`.
- [ ] The thresholds live once, in `automate-helpers.d/config.sh` readers (`tier_trivial_source_files`, `tier_trivial_total_files` in `.supervisor/config.json`), like the `right_size_*` keys.

**Routing**
- [ ] Given `trivial`, when the driver reaches RUN, then it skips Launch Pad and Plan Review and spawns ONE implementation phase from the requirement file itself. That phase writes the change and its tests, runs the project's tests and lint, and opens the PR. The owned `/review-pr --until-mergeable` drain and the GATE then run unchanged. With fresh phases this is one session, not three.
- [ ] Given `standard`, the route is exactly today's, byte for byte (the existing golden-run fixtures pass unchanged).
- [ ] Given `risky`, the route is today's, plus the advisory red-team lens is turned on for the Supervisor's Phase 4.5. The PR always parks `awaiting_merge`, even under `--auto-merge`: the gate's condition 6 already parks `high_risk_diff`. This AC pins that the plan-time verdict never lowers it.
- [ ] A trivial item whose implementation phase finds it is bigger than declared (it changes a file outside Touches, or more source files than the threshold) stops before opening a PR and re-routes the item to `standard` with one `## Progress` line `tier: trivial → standard (<why>)`. It never opens a PR that is larger than its tier allowed.

**Owner control**
- [ ] `--tier trivial|standard|risky` on `/automate` overrides the verdict for this run, recorded in `## Run Config` (persisted like `max_tokens`). `--tier trivial` on an item the helper rates `risky` is refused by name (`tier_override_refused: <reasons>`). Nothing lowers a risky verdict, the same stance as gate-eval condition 6.
- [ ] `.supervisor/config.json` `{"tiering": false}` turns tiering off: every item is `standard`. A new run records `- tiering: off` in `## Run Config`.
- [ ] Folder and backlog intake prints the `tier` line next to the existing `right-size` line before `AUT-QUEUE`, so the owner sees the route before processing.

**Docs and mirrors**
- [ ] `skills/automate-loop/per-item-loop.md` (the trivial route), `run-file.md` (the new `## Current` and `## Run Config` lines), `intake.md` (the tier line), `commands/automate.md` (the `--tier` flag), `docs/result-schemas/automate-run.md` (any new `spawn` phase or field) and the `automate-helpers.sh --help` golden change in the same PR.

## Non-goals
- Finding existing work before PO. That is `2026-12-04-143405-automate-finds-existing-work-before-writing-a-story.md`, which this item depends on.
- Lanes (`--parallel N`). Tiering applies to sequential runs in this item. A lane keeps today's route, and lane support is a follow-up.
- Model choice per tier (`--cheap` stays the owner's flag).
- Skipping the owned review drain for any tier. Every PR still gets one reviewed drain.
- Changing the merge gate. `--auto-merge` keeps its seven conditions.

## Owner decisions
- 2026-12-04 (owner, hub session): "are we adding anywhere task type like easy, medium, risky … does the task require this whole engine … i want LW to be smart." Items are sorted into tiers and routed by tier.
- 2026-12-04 (owner): asked for these to be written as requirements in the LW repo and run with `/automate`.
- Tier names are trivial, standard and risky (the owner said "easy, medium, risky"). The planner may rename them, but must not merge risky into standard.

## Priority: MVP
**Rationale:** The fixed cost of each item (about $17–20 and 2–4 hours, per `right-size.sh`'s own header) is paid by every one-file fix. On ENT-10442 that was more than 75 minutes before the PR. The signals needed (`right-size`'s count, `classify-risk --paths`) already exist. This item makes them route instead of only print.

## Assumptions
- Defect evidence: observed — hub run `automate-2026-12-04-132038` (2026-12-04): a 3-source-file item went through Launch Pad (07:50:50Z–08:05:55Z, plan review attempt 3/3) and Supervisor (still EXECUTE at 09:04Z). On origin/main 9da358d, `ns_plan` always spawns `launch-pad`, and `intake.md` line 34 says `right-size` is never a gate.
- The trivial implementation phase can be an existing entry point run without Launch Pad, for example a Supervisor brief synthesized by a script from the requirement file, or a single worker with a quality gate. The planner chooses one. The AC is what must hold: one phase, tests and lint run, a PR opened, then the unchanged drain.
- The source/test split is new code in `right-size.sh` (or a shared function `tier` calls). `right-size`'s own verdict and output stay unchanged.
- The `risky` red-team turn-on reuses the existing advisory lens switch (`agents/supervisor.md`, the red-team lens). No new reviewer agent.

## Dependencies
- Depends on: `2026-12-04-143405-automate-finds-existing-work-before-writing-a-story.md` (shares `commands/automate.md` and `skills/automate-loop/intake.md`).
- Blocks: none.

## Risks
- **A trivial verdict on a change that is not trivial.** Mitigations: the fail-closed defaults, the bigger-than-declared stop AC, and the drain still running on every PR.
- **Losing plan review where it caught real problems.** On ENT-10442, plan review found an existing 588-line spec that the requirement had missed. A trivial route has no plan review, so a missed shared file surfaces at the implementation phase instead. The bigger-than-declared stop covers it: the change re-routes to `standard`.
- **Driver complexity.** `automate-next-step.sh` is large and covered by golden runs. The trivial route must be one new branch at RUN, with `standard` unchanged byte for byte.
- **Prompt growth and mirror drift.** `per-item-loop.md`, `run-file.md`, `intake.md` and `commands/automate.md` have token budgets, and the flag is restated in several surfaces. Same-PR rule.

## Validation (must pass before merge)
1. **Static — tier cases:** `scripts/test-automate-helpers.d/` gains `tier` cases. A 3-source + 5-test item with low-risk paths is `trivial`. A 4-source item is `standard`. An item touching `migrations/` or `*auth*` is `risky`. Touches `unknown` is `standard`. `classify-risk` failing gives `risky` or `standard`, never `trivial`. Config thresholds are honoured, and a malformed config falls back to the defaults.
2. **Static — driver route:** `scripts/test-automate-next-step.d/` gains cases. A trivial item emits no `launch-pad` spawn and one implementation spawn. A standard item's instruction stream is unchanged (the existing `scripts/fixtures/automate-golden/` runs pass). A bigger-than-declared report re-routes to standard. `--tier trivial` on a risky item is refused. `tiering: false` gives standard.
3. **Static — repo gates:** `bash scripts/ci-local.sh --affected` passes, including `check-token-budget.sh`, `check-doc-currency.sh`, `test-citation-drift.sh` and the help golden; `bash scripts/check-version-bump.sh` passes with a `changelog.d/` fragment.
4. **Running system — a trivial item reaches a reviewed PR in one phase:** in a sandbox repo, run `/automate` on a requirement that changes one source file and its test. It is rated `trivial`, no Launch Pad session is launched, one implementation session opens the PR, and the drain reviews it. Record the wall-clock time from `picked` to `drain READY` and the `## Progress` lines in `docs/evidence/automate-tier-routing.md`, with a standard item's time for comparison and a verdict line.

## Depends on
2026-12-04-143405-automate-finds-existing-work-before-writing-a-story.md

## Touches
loomwright/scripts/automate-helpers.d/right-size.sh
loomwright/scripts/automate-helpers.d/config.sh
loomwright/scripts/automate-helpers.sh
loomwright/scripts/automate-next-step.sh
loomwright/scripts/classify-risk.sh
loomwright/scripts/fixtures/automate-helpers-help/right-size.golden
loomwright/scripts/test-automate-helpers.d/22-tier.sh
loomwright/scripts/test-automate-next-step.d/19-tier-route.sh
loomwright/skills/automate-loop/per-item-loop.md
loomwright/skills/automate-loop/run-file.md
loomwright/skills/automate-loop/intake.md
loomwright/commands/automate.md
loomwright/docs/result-schemas/automate-run.md
loomwright/agents/supervisor.md
changelog.d/automate-tier-routing.md

<!-- loomwright:requirement-closeout -->
## Status: done
- **Completed:** 2026-12-16T19:04:23Z
- **Brief:** .supervisor/jobs/done/2026-12-15-automate-routes-each-item-by-tier.md
- **PR:** https://github.com/vikashruhilgit/loomwright/pull/1208
