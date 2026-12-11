declare -F setup_case >/dev/null && [ -n "${WORK:-}" ] && [ -d "$WORK" ] || { echo "${BASH_SOURCE[0]##*/}: run via test-review-heal-next-step.sh, never standalone (its cases need the suite's \$WORK)" >&2; exit 2; }
# --------------------------------------------------------------------------------------
# A — the earned fallback: once per run, refusals by name
# --------------------------------------------------------------------------------------
echo "A: earned fallback"
count_fallback() { grep -c '"what":"fallback review"' "$WORK/transcript.$1" 2>/dev/null || true; }
if [ -z "${RH_CASES:-}" ]; then
  for n in fallback-no-review-lens fallback-ambiguous-output fallback-red-review-check fallback-once-per-run; do
    [ "$(count_fallback "$n")" = 1 ] && ok "A: $n spawns exactly one fallback review" || no "A: $n spawned $(count_fallback "$n") fallback reviews"
  done
  for n in converged-ready bound-hit-escalated sub-floor-converged-ready ci-untrusted-escalated fix-round-pushed \
           unknown-channel-escalated fix-floor-invalid-escalated clean-review-not-dismissed; do
    [ "$(count_fallback "$n")" = 0 ] && ok "A: $n spawns no fallback review" || no "A: $n spawned a fallback review"
  done
  # #617: a clean review is no dismissal — the result has findings_clean and no dismissed key, and
  # the only PR comment is the clean marker (never the dismissed one the postmortem counts)
  CR="$FIX/clean-review-not-dismissed"
  if grep -qx '  findings_clean: 1' "$CR/expected.result.md" && grep -qx '  findings_dismissed: 0' "$CR/expected.result.md" \
     && ! grep -q '^  dismissed:' "$CR/expected.result.md" && grep -q '"decision":"READY","termination_reason":"converged"' "$WORK/transcript.clean-review-not-dismissed" \
     && grep -qx '<!-- loomwright:clean round=1 -->' "$CR/expected.comments" && ! grep -q 'loomwright:dismissed' "$CR/expected.comments"; then
    ok "A: a clean review ⇒ READY converged, findings_clean 1, no dismissed key, its own clean marker"
  else no "A: the clean-review case is not READY converged with findings_clean 1 and no dismissal"; fi
  if grep -q '"decision":"ESCALATED"' "$WORK/transcript.unknown-channel-escalated" \
     && ! grep -q '"what":"fallback review"' "$WORK/transcript.unknown-channel-escalated"; then
    ok "A: unknown channel ⇒ ESCALATED, the fallback trigger never evaluated"
  else no "A: the unknown-channel case did not escalate ahead of the fallback"; fi
fi
leg_a "$DRIVER" || true
