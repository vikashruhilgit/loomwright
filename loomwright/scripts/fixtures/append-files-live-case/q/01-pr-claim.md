# 01-pr-claim.md

Replay fixture: the `## Depends on` and `## Touches` sections of the live Queue item `.supervisor/requirements/generic-claim-budget/2026-12-04-082908-the-pr-claim-is-loomwrights-own.md` (run automate-2026-12-17-202218), copied verbatim except that the vendor adapter directory is renamed `adapters/vendor/` (the adapter core-cleanliness gate keeps the vendor's name inside `adapters/`); the rest of the item is left out.

## Depends on
none

## Touches
loomwright/scripts/pr-claim.sh
loomwright/scripts/adapters/pr-claim.sh
loomwright/scripts/adapters/vendor/pr-claim.sh
loomwright/scripts/adapters/vendor/test-pr-claim.sh
loomwright/scripts/adapters/vendor/fixtures
loomwright/scripts/adapters/vendor/vendor-lib.sh
loomwright/scripts/adapters/vendor/test-adapter-core-cleanliness.sh
loomwright/scripts/review-heal-next-step.sh
loomwright/scripts/dispatch-pr-review.sh
loomwright/scripts/automate-next-step.sh
loomwright/scripts/automate-lanes.d/launch.sh
loomwright/scripts/test-automate-next-step.d/16-pr-claim.sh
loomwright/scripts/test-review-heal-next-step.sh
loomwright/skills/review-heal/SKILL.md
loomwright/skills/automate-loop/per-item-loop.md
loomwright/docs/ARCHITECTURE_CONTRACTS.md
loomwright/docs/result-schemas/automate-run.md
loomwright/docs/vendor-coupling-manifest.json
