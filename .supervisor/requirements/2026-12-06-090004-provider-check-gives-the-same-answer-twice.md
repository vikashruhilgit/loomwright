# The provider readiness check gives the same answer twice, or says why not

## Status: done
- **PR:** https://github.com/vikashruhilgit/loomwright/pull/1271

Source: Claude-vs-Grok A/B setup, 2026-12-05. Tracker: `_BACKLOG-2026-12-06-090000-routing-and-ab-findings.md`.

**As an** owner,
**I want** `setup-providers.sh check` to give a stable rating, and to name the column that changed when it flips,
**so that** "usable for write seats" can be trusted when routing is set up.

### Problem

Within minutes, with grok 1.0.97 and nothing changed:
- `setup-providers.sh check` rated grok "usable for write seats";
- then `setup-routing.sh apply` refused with `provider_not_write_usable`, because its own check said "usable for read-only seats";
- then a re-run passed again.

The refusal message did not say which column failed (auth, smoke, permission probe). So the cause is unknown: probably a flaky model call in the smoke or permission probe.

## Acceptance Criteria

- [ ] Every downgrade names the failing column and its raw reason, in `check` and in `apply`'s refusal.
- [ ] `apply` reuses a passing `check` verdict from the last N minutes for the same CLI version, instead of re-probing. N is documented, and the reuse is shown in its output.
- [ ] A single failed model call in the smoke or permission probe is retried once before it downgrades, and the retry is shown.
- [ ] Tests: a stub provider that fails its first probe call and passes its second is rated usable, with the retry shown. A stub that fails both is downgraded, naming the column.

## Non-goals
- Making the provider's own model calls deterministic. This item only retries once and names the column.

## Owner decisions
- none recorded

## Assumptions
- Defect evidence: observed — on 2026-12-05 `setup-providers.sh check` printed "usable for write seats", then `setup-routing.sh apply` refused `provider_not_write_usable` minutes later, then a re-run passed (this session's own runs, grok 1.0.97).

## Validation (must pass before merge)
1. `bash loomwright/scripts/test-setup-providers.sh`, `bash loomwright/scripts/test-setup-routing.sh`.
2. Pre-push: `bash scripts/ci-local.sh --affected`.

## Priority: Later

## Depends on
2026-12-05-203000-routed-write-seats-run-or-say-blocked-and-the-provider-writes-the-code.md

## Touches
loomwright/scripts/setup-providers.sh
loomwright/scripts/setup-routing.sh
loomwright/scripts/test-setup-providers.sh
loomwright/scripts/test-setup-routing.sh
changelog.d/provider-check-stable.md

<!-- loomwright:requirement-closeout -->
## Status: done
- **Completed:** 2026-12-22T07:48:17Z
- **Brief:** .supervisor/jobs/done/2026-12-22-provider-check-same-answer-twice.md
- **PR:** https://github.com/vikashruhilgit/loomwright/pull/1271
