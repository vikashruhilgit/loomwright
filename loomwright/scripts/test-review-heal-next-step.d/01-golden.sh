declare -F setup_case >/dev/null && [ -n "${WORK:-}" ] && [ -d "$WORK" ] || { echo "${BASH_SOURCE[0]##*/}: run via test-review-heal-next-step.sh, never standalone (its cases need the suite's \$WORK)" >&2; exit 2; }
# --------------------------------------------------------------------------------------
# G — golden parity (+ I idempotency on the same runs)
# --------------------------------------------------------------------------------------
echo "G/I: golden parity + idempotency"
[ -f "$FIX/MAP.tsv" ] || no "G: fixtures/review-heal-golden/MAP.tsv missing"
MAP_CASES="$(awk -F'\t' '!/^#/ && NF >= 2 {print $1}' "$FIX/MAP.tsv" 2>/dev/null)"
for b in $REQUIRED_BRANCHES; do
  if awk -F'\t' -v b="$b" '!/^#/ && $2 == b {f=1} END {exit !f}' "$FIX/MAP.tsv"; then ok "G: branch $b mapped"
  else no "G: branch $b has no MAP.tsv row"; fi
done
for dir in "$FIX"/*/; do
  n="$(basename "$dir")"; [ "$n" = _common ] && continue
  c="$(awk -F'\t' -v n="$n" '!/^#/ && $1 == n' "$FIX/MAP.tsv" | grep -c .)"
  [ "$c" = 1 ] && ok "G: case $n has one MAP row" || no "G: case $n has $c MAP rows"
done
for n in $MAP_CASES; do [ -d "$FIX/$n" ] || no "G: MAP row $n has no case directory"; done
for n in ${RH_CASES:-$MAP_CASES}; do
  if run_golden "$n" "$DRIVER" 1; then ok "G: $n byte-identical"; else no "G: $n — $LEG_MSG"; fi
  if [ -z "$IDEM_MSG" ]; then ok "I: $n no-result re-prints, nothing written"; else no "I: $n — $IDEM_MSG"; fi
  cp "$C/actual.out" "$WORK/transcript.$n"
  if [ -f "$C/actual.result.md" ]; then
    sc="$(bash "$HERE/automate-helpers.sh" sidecar-check "$C/actual.result.md" 2>/dev/null)"
    case "$sc" in ok*) ok "G: $n result block passes sidecar-check" ;; *) no "G: $n sidecar-check: $sc" ;; esac
    last="$(grep -v '^\$ \|^= ' "$C/actual.out" | tail -n 1)"
    if [ "$(printf '%s' "$last" | jq -r '.review_heal_result')" = "$(cat "$C/actual.result.md")" ]; then
      ok "G: $n done carries the block verbatim"
    else no "G: $n done's review_heal_result differs from the result file"; fi
  fi
done
