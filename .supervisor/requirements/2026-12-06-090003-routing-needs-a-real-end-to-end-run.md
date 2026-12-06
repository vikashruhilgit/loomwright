# Routing to another AI is supported only after a real end-to-end run passes

## Status: pending

Source: Claude-vs-Grok A/B, 2026-12-05. Five gaps in the routed write path surfaced on its first real use, although the unit tests and the readiness check were green. This is the "a claim no check backs" pattern. Tracker: `_BACKLOG-2026-12-06-090000-routing-and-ab-findings.md`.

**As an** owner,
**I want** a routed-provider smoke test that runs one tiny real item end to end,
**so that** "provider X can fill the code-writing seats" is backed by a real run, not only by unit tests and a probe in an empty folder.

## Acceptance Criteria

- [ ] A hand-run script (for example `scripts/smoke-routed-provider.sh <provider>[:<model>]`) runs one fixed tiny change in a throwaway clone of the real repo:
  - with routing on, telemetry on and the repo's real `.claude/` files present;
  - through worker → Phase 4.5 → drain;
  - with a fixed, harmless fix finding forced, so `heal_fix` and `drain_fix` both run.
- [ ] It reports per seat: who wrote each change (from the `write-run.sh` outputs and the declared `routed_edit`), each `write_status`, and the time each edit took.
- [ ] It fails if any routed seat's edit was not made by the routed provider, if any edit timed out, or if a review-only regime pushed anything.
- [ ] `docs/PROVIDER_ROUTING.md` says a provider counts as supported for write seats only with a passing smoke run recorded under `docs/evidence/`, and gives its date and CLI version.
- [ ] One passing run for `grok` is recorded once items 203000, 203001 and 090001 have landed.

## Non-goals
- Running it in CI. It needs a real provider login and costs money, so it stays hand-run.

## Owner decisions
- 2026-12-06: the owner wants every finding fixed and then a fair rerun; that rerun is this item's first recorded evidence.

## Assumptions
- A passing run needs a real provider login. It is hand-run and cost-bearing, never in CI.

## Validation (must pass before merge)
1. The script's own self-test (a stub provider) passes.
2. Pre-push: `bash scripts/ci-local.sh --affected`.

## Priority: MVP

## Depends on
2026-12-05-203000-routed-write-seats-run-or-say-blocked-and-the-provider-writes-the-code.md
2026-12-05-203001-routed-edit-runs-in-the-background-with-a-configurable-time-limit.md
2026-12-06-090001-review-loop-honours-the-repos-routing.md

## Touches
scripts/smoke-routed-provider.sh
loomwright/docs/PROVIDER_ROUTING.md
docs/evidence/routed-provider-smoke-grok.md
changelog.d/routed-provider-smoke.md
