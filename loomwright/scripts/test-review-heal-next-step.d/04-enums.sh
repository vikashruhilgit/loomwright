declare -F setup_case >/dev/null && [ -n "${WORK:-}" ] && [ -d "$WORK" ] || { echo "${BASH_SOURCE[0]##*/}: run via test-review-heal-next-step.sh, never standalone (its cases need the suite's \$WORK)" >&2; exit 2; }
# --------------------------------------------------------------------------------------
# E — closed enums;  D — doc mirror
# --------------------------------------------------------------------------------------
echo "E/D: closed enums and the schema doc"
ARMS="$(sed -n '/^rh_dispatch() {/,/^}/p' "$DRIVER" | sed -n 's/^    \([a-z-]*\)) rh_.*/\1/p')"
bad="$(jq -r '.do' "$EMITTED" | grep -vxE 'spawn|done' | sort -u)"
[ -z "$bad" ] && ok "E: every do is spawn|done" || no "E: unlisted do value(s): $bad"
bad="$(jq -r 'select(.do == "spawn") | .what' "$EMITTED" | sort -u | while IFS= read -r w; do grep -qxF "$w" <<<"$WHAT_ENUM" || echo "$w"; done)"
[ -z "$bad" ] && ok "E: every spawn.what is in the closed what enum" || no "E: unlisted what value(s): $bad"
bad="$(jq -r '.step' "$EMITTED" | sort -u | while IFS= read -r s; do grep -qxF "$s" <<<"$ARMS" || echo "$s"; done)"
[ -z "$bad" ] && ok "E: every step is a driver case arm" || no "E: step(s) not a case arm: $bad"
if [ -f "$SCHEMA_DOC" ]; then
  doc_what="$(sed -n '/<!-- what-enum:begin -->/,/<!-- what-enum:end -->/p' "$SCHEMA_DOC" | sed -n 's/^| `"\([^"]*\)"` |.*/\1/p')"
  [ "$(printf '%s\n' "$doc_what" | sort)" = "$(printf '%s\n' "$WHAT_ENUM" | sort)" ] && ok "D: the doc's what table equals the closed enum" \
    || no "D: the doc's what table ($(printf '%s' "$doc_what" | tr '\n' ',')) differs from the enum"
  doc_steps="$(sed -n '/<!-- steps:begin -->/,/<!-- steps:end -->/p' "$SCHEMA_DOC" | sed -n 's/^| `\([a-z-]*\)` |.*/\1/p')"
  [ "$doc_steps" = "$ARMS" ] && ok "D: the doc's step table equals the driver's case arms, in order" \
    || no "D: the doc's step table differs from the case arms"
  grep -qF 'test-review-heal-next-step.sh' "$SCHEMA_DOC" && grep -qF '`STEPS` index' "$SCHEMA_DOC" \
    && ok "D: the doc names the driver header's STEPS index and the suite that holds it equal" \
    || no "D: the doc does not name the header's STEPS index and its pinning suite"
  grep -qF -- 'fallback_already_spawned' "$SCHEMA_DOC" && ok "D: the doc names fallback_already_spawned" || no "D: the doc does not name fallback_already_spawned"
else no "D: $SCHEMA_DOC missing"; fi
# header_steps <driver> — the step names of the header's STEPS block: the `#   <name>  …` rows from
# `# STEPS — …` to the comment block's next blank `#` line (continuation rows are indented further).
header_steps() {
  awk '/^# STEPS — / { on = 1; next } on && /^#$/ { exit } on' "$1" | sed -n 's/^#   \([a-z][a-z-]*\)  .*/\1/p'
}
hdr_steps="$(header_steps "$DRIVER")"
if [ -n "$hdr_steps" ] && [ "$hdr_steps" = "$ARMS" ]; then
  ok "D: the driver header's STEPS names equal the driver's case arms, in order"
else
  no "D: the driver header's STEPS names ($(printf '%s' "$hdr_steps" | tr '\n' ',')) differ from the case arms ($(printf '%s' "$ARMS" | tr '\n' ','))"
fi
# MUTATION CONTROL: a scratch driver copy with one extra STEPS row must turn the leg RED — and the
# extractor must read exactly that row as one more name (else the control would pass on any noise).
HDR_MUT="$(mktemp -d "$WORK/hdr-steps.XXXXXX")/review-heal-next-step.sh"
awk '{ print } /^#   finish  / { print "#   bogus       x" }' "$DRIVER" > "$HDR_MUT"
hdr_mut_steps="$(header_steps "$HDR_MUT")"
if [ "$(grep -c '^#   bogus  ' "$HDR_MUT")" = 1 ] && [ "$hdr_mut_steps" != "$ARMS" ] \
   && [ "$hdr_mut_steps" = "$(printf '%s\nbogus' "$ARMS")" ]; then
  ok "MUTATION CONTROL: an extra '#   bogus' STEPS row turns the header-STEPS leg RED"
else
  no "MUTATION CONTROL: the extra-STEPS-row mutant was not built or the leg stayed green"
fi
rm -rf "${HDR_MUT%/*}"
grep -qF 'See [result-schemas/review-heal-next-step.md](result-schemas/review-heal-next-step.md).' "$REPO/loomwright/docs/RESULT_SCHEMAS.md" \
  && ok "D: RESULT_SCHEMAS.md points at the schema doc" || no "D: RESULT_SCHEMAS.md has no pointer to the schema doc"
