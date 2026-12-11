declare -F setup_case >/dev/null && [ -n "${WORK:-}" ] && [ -d "$WORK" ] || { echo "${BASH_SOURCE[0]##*/}: run via test-review-heal-next-step.sh, never standalone (its cases need the suite's \$WORK)" >&2; exit 2; }
echo "N: the budget_deferred enum mirror"
# every surface the brief's "Closed enumerations touched" names for REVIEW_HEAL_RESULT.decision carries the value
N_BAD=""
for nf in docs/result-schemas/review-heal-result.md docs/RESULT_SCHEMAS.md skills/review-heal/SKILL.md commands/review-pr.md agents/review-pr.md; do
  grep -qF 'budget_deferred' "$REPO/loomwright/$nf" || N_BAD="$N_BAD $nf"
done
grep -qE '^  decision: enum \[PASS, ESCALATED, budget_deferred\]' "$REPO/loomwright/docs/result-schemas/review-heal-result.md" || N_BAD="$N_BAD v1-enum"
grep -qE '^  decision: enum \[PASS, ESCALATED, READY, budget_deferred\]' "$REPO/loomwright/docs/result-schemas/review-heal-result.md" || N_BAD="$N_BAD v2-enum"
grep -qE '^- decision: PASS \| ESCALATED \| budget_deferred +# enum' "$REPO/loomwright/skills/review-heal/SKILL.md" || N_BAD="$N_BAD skill-block"
grep -qE '^- decision: PASS \| ESCALATED \| budget_deferred +# enum' "$REPO/loomwright/commands/review-pr.md" || N_BAD="$N_BAD command-block"
grep -qE '^- decision: PASS \| ESCALATED \| budget_deferred +# ' "$REPO/loomwright/agents/review-pr.md" || N_BAD="$N_BAD runner-block"
[ -z "$N_BAD" ] && ok "N: budget_deferred is named on every REVIEW_HEAL_RESULT.decision surface (both schema versions, the skill, the command and the runner)" \
  || no "N: budget_deferred missing from:$N_BAD"
