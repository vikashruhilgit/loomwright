# Build the end-to-end smoke test for routing code-writing to another AI

## Status: done
- **PR:** https://github.com/vikashruhilgit/loomwright/pull/1322

Source: Claude-vs-Grok A/B, 2026-12-05. Five gaps in the routed write path surfaced on its first real use, although the unit tests and the readiness check were green. This is the "a claim no check backs" pattern. Tracker: `_BACKLOG-2026-12-06-090000-routing-and-ab-findings.md`.

Rewritten 2026-12-25. The first plan for this item failed Plan Review 3/3: the finding meant for the drain was in the change from the start, so an earlier step could fix it and the drain would have nothing to do. This version fixes that, and it separates building the test from running it for real.

**As an** owner,
**I want** a routed-provider smoke test that can run one tiny real item end to end,
**so that** "provider X can fill the code-writing seats" is backed by a real run that I start, not only by unit tests and a probe in an empty folder.

## Scope: build it, never run it live

This item delivers the script, its offline self-test and the docs. **No session working on this item may do a live run**: no provider call, no spend, and no smoke-test PR or branch on GitHub. That covers planning, the worker, Phase 4.5, the drain and any retry. The first real Grok run is a separate step that the owner starts.

No answer given while this item is planned or built can widen this. If a step seems to need a live run, leave it out and say so in the PR body.

## Acceptance Criteria

- [ ] **No spend by default.** `scripts/smoke-routed-provider.sh <provider>[:<model>]` with no other flag prints its plan and exits 0. The plan covers the provider, model, steps, what it would create on GitHub, the time limit and an estimated cost. It starts no provider or Claude session and writes nothing to GitHub.
- [ ] **A live run needs the owner at a terminal.** It needs an explicit spend flag and a typed confirmation on a real terminal, given after the plan is shown. Without a terminal it refuses, names the reason, and starts nothing. No flag, environment variable or piped input skips the confirmation.
- [ ] **What a live run does.** The script makes a throwaway clone of the real repo, with routing on, telemetry on and the repo's real `.claude/` files present. It takes one fixed tiny change through worker → Phase 4.5 → drain, with `worker`, `heal_fix` and `drain_fix` all routed to the provider.
- [ ] **Phase 4.5's finding.** One fixed, harmless finding is forced in Phase 4.5, so `heal_fix` runs.
- [ ] **The drain's finding cannot be fixed early.** The defect the drain must fix does not exist until Phase 4.5 has finished. The script then adds it to the smoke branch as its own commit, and only then starts the drain. Before adding it, the script checks that the defect is absent. After adding it, the script checks that it is present at the head the drain will read. Either check failing makes the run FAIL with its own reason.
- [ ] **The planted defect is real.** It is a true, mechanical defect in the fixture file with one obvious fix, worded as a review finding and never as an instruction to an agent. The report lists the planting commit as the script's own, so it is never counted as a provider's or Claude's edit.
- [ ] **Report per seat.** It says who wrote each change (from the `write-run.sh` outputs and the declared `routed_edit`), each `write_status`, and the time each edit took.
- [ ] **It fails when it should.** The result is FAIL, with the reason named, when any of these happens:
  - a routed seat never ran, or its edit was not made by the routed provider;
  - an edit timed out, or reported `ok` with no changed files;
  - a review-only regime pushed anything.
- [ ] **Clean-up, never a merge.** However a live run ends, it closes the PR it opened and deletes the branch it created, and only those. A failed clean-up is reported with the PR link and makes the result FAIL. No code path can merge.
- [ ] **Offline self-test.** `loomwright/scripts/test-smoke-routed-provider.sh` uses stub `claude`, `gh` and provider commands, and makes no network, provider or Claude call. It covers a clean PASS, each FAIL reason alone, the refusal without a terminal, the order "Phase 4.5 ends, defect added, drain starts", and the clean-up.
- [ ] **Docs.** `loomwright/docs/PROVIDER_ROUTING.md` says a provider counts as supported for write seats only with a passing smoke run recorded under `docs/evidence/`, with its date and CLI version. It says Grok has no recorded passing run yet.

## Non-goals

- Any live run, and the evidence file for it. The owner starts the first Grok run after this item merges, and its evidence is recorded in a change of its own.
- Running it in CI. It needs a real provider login and costs money, so it stays hand-run.

## Known so far (2026-12-25)

One real Grok edit through `write-run.sh`, tried against PR #1315 before it merged, passed. `write_status` was `ok` after 316 seconds, with all four requested files written, at a vendor-reported cost of USD 0.72 (Grok CLI 1.0.97, model `grok-4.7`). It covers the `worker` seat's edit only. It did not go through Phase 4.5 or the drain, so it is not a passing smoke run and does not make Grok supported.

For the plan's cost estimate, one live run makes at least three such edits, plus the Claude sessions around them.

## Owner decisions

- 2026-12-06: the owner wants every finding fixed and then a fair rerun; that rerun is the first recorded evidence.

## Validation (must pass before merge)

1. `bash loomwright/scripts/test-smoke-routed-provider.sh`
2. `bash scripts/smoke-routed-provider.sh grok` prints the plan, exits 0 and starts nothing.
3. Pre-push: `bash scripts/ci-local.sh --affected`

## Priority: MVP

## Depends on

2026-12-05-203000-routed-write-seats-run-or-say-blocked-and-the-provider-writes-the-code.md
2026-12-05-203001-routed-edit-runs-in-the-background-with-a-configurable-time-limit.md
2026-12-06-090001-review-loop-honours-the-repos-routing.md

## Touches

scripts/smoke-routed-provider.sh
scripts/smoke-routed-provider-judge.sh
loomwright/scripts/test-smoke-routed-provider.sh
loomwright/docs/PROVIDER_ROUTING.md
loomwright/docs/vendor-coupling-manifest.json
changelog.d/routed-provider-smoke.md

<!-- loomwright:requirement-closeout -->
## Status: done
- **Completed:** 2026-12-25T15:17:01Z
- **Brief:** .supervisor/jobs/done/2026-12-25-routed-provider-smoke-test.md
- **PR:** https://github.com/vikashruhilgit/loomwright/pull/1322
