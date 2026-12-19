# 01-drain-refuses-to-heal-a-pr-that-changes-instruction-files

## Status: pending


## Depends on
none

## Touches
loomwright/scripts/classify-risk.sh
loomwright/scripts/test-classify-risk.sh
loomwright/scripts/review-heal-next-step.sh
loomwright/scripts/test-review-heal-next-step.sh
loomwright/scripts/fixtures/review-heal-golden/MAP.tsv
loomwright/scripts/fixtures/review-heal-golden/trusted-root-changed-escalated/
loomwright/scripts/dispatch-pr-review.sh
loomwright/scripts/test-dispatch-pr-review.sh
loomwright/scripts/automate-lanes.d/phase.sh
loomwright/scripts/test-automate-lanes.d/06-phase-sessions.sh
loomwright/scripts/read-rules.sh
loomwright/scripts/test-read-rules.sh
loomwright/scripts/test-automate-next-step.sh
loomwright/agents/code-reviewer.md
loomwright/agents/review-pr.md
loomwright/commands/review-pr.md
loomwright/skills/self-heal-advisory/on-entry.md
loomwright/skills/review-heal/SKILL.md
loomwright/skills/review-heal/escalation.md
loomwright/docs/result-schemas/review-heal-next-step.md
loomwright/docs/result-schemas/review-heal-result.md
loomwright/docs/loop-inventory/review-heal.md
loomwright/docs/HOOKS.md
loomwright/docs/ARCHITECTURE_CONTRACTS.md
loomwright/docs/prompt-token-budgets.json
loomwright/docs/vendor-coupling-manifest.json
changelog.d/drain-refuses-trusted-root-change.md
