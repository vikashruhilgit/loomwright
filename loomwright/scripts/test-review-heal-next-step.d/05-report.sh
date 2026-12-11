declare -F setup_case >/dev/null && [ -n "${WORK:-}" ] && [ -d "$WORK" ] || { echo "${BASH_SOURCE[0]##*/}: run via test-review-heal-next-step.sh, never standalone (its cases need the suite's \$WORK)" >&2; exit 2; }
# --------------------------------------------------------------------------------------
# R — report validation (exit 2, nothing written) and replay
# --------------------------------------------------------------------------------------
echo "R: report validation"
r_refuse() { # <label> <json> [stderr pattern]
  local s1 s2
  s1="$(snapshot)"; drv "$DRIVER" --result "$2"; s2="$(snapshot)"
  if [ "$RCV" = 2 ] && [ -z "$OUT" ] && [ "$s1" = "$s2" ] && { [ -z "${3:-}" ] || grep -q -- "$3" <<<"$ERR"; }; then
    ok "R: $1 ⇒ exit 2, nothing printed or written"
  else no "R: $1 ⇒ rc $RCV stdout '${OUT:0:60}' stderr '${ERR:0:100}' files $( [ "$s1" = "$s2" ] && echo same || echo changed)"; fi
}
setup_case "$FIX/converged-ready"
drv "$DRIVER" --result '{"findings":[]}'
[ "$RCV" = 2 ] && [ -z "$OUT" ] && [ ! -e "$C_ROOT/.supervisor" ] && ok "R: --result with nothing pending ⇒ exit 2, nothing written" \
  || no "R: --result with nothing pending ⇒ rc $RCV"
drv "$DRIVER" --start drain; PEND="$OUT"
r_refuse "an unknown id" '{"findings":[{"id":"r9-9","verdict":"dismissed","finding":"x","reason":"stale"}]}' 'every candidate id'
r_refuse "a missing id" '{"findings":[]}' 'every candidate id'
r_refuse "a bad verdict" '{"findings":[{"id":"r1-1","verdict":"maybe","finding":"x","reason":"stale"}]}' 'malformed'
r_refuse "an unknown verdict next to clean" '{"findings":[{"id":"r1-1","verdict":"cleaned"}]}' 'malformed'
r_refuse "a clean verdict with a multi-line finding" '{"findings":[{"id":"r1-1","verdict":"clean","finding":"a\nb"}]}' 'malformed'
r_refuse "a multi-line finding" '{"findings":[{"id":"r1-1","verdict":"dismissed","finding":"a\nb","reason":"stale"}]}' 'malformed'
r_refuse "confirmed without auto_fixable" '{"findings":[{"id":"r1-1","verdict":"confirmed","finding":"x"}]}' 'malformed'
r_refuse "an unknown severity" '{"findings":[{"id":"r1-1","verdict":"confirmed","finding":"x","auto_fixable":true,"severity":"CRITICAL"}]}' 'malformed'
r_refuse "a non-object --result" '[1]' 'not a JSON object'
# a dismissal carries checkable evidence (path:line, commit sha, or a quoted span) — refused by its own
# message, after the malformed and id checks; the pending spawn re-prints and the validator answers again
EV_MSG='--result: a dismissed finding needs evidence'
r_refuse "a dismissal with no evidence" "$(r_dis '')" "$EV_MSG"
r_refuse "a dismissal with empty evidence" "$(r_dis ',"evidence":""')" "$EV_MSG"
r_refuse "a dismissal with multi-line evidence" "$(r_dis ',"evidence":"src/widget.sh:42\nmore"')" "$EV_MSG"
r_refuse "evidence in none of the three forms (intentional)" "$(r_dis ',"evidence":"intentional"')" "$EV_MSG"
r_refuse "evidence that is a too-short quote (\"ok\")" "$(r_dis ',"evidence":"\"ok\""')" "$EV_MSG"
r_refuse "a one-word quote (\"intentional\")" "$(r_dis ',"evidence":"\"intentional\""')" "$EV_MSG"
r_refuse "host:port is no path:line (host:8080)" "$(r_dis ',"evidence":"host:8080"')" "$EV_MSG"
r_refuse "a time is no path:line (12:15)" "$(r_dis ',"evidence":"12:15"')" "$EV_MSG"
r_refuse "an all-digit run is no sha (1234567)" "$(r_dis ',"evidence":"1234567"')" "$EV_MSG"
r_refuse "a digit-free hex word is no sha (deadbee)" "$(r_dis ',"evidence":"deadbee"')" "$EV_MSG"
drv "$DRIVER"
[ "$RCV" = 0 ] && [ "$OUT" = "$PEND" ] && ok "R: after an evidence refusal the no-result call re-prints the same validate spawn" \
  || no "R: after an evidence refusal ⇒ rc $RCV, the pending spawn $( [ "$OUT" = "$PEND" ] && echo re-printed || echo changed)"
# AC6: the validate spawn names dismissed evidence and the out-of-repo ⇒ confirmed, auto_fixable false rule
PEND_THEN="$(printf '%s' "$PEND" | jq -r '.then')"
grep -qF 'dismissed: one line citing a repo path:line, a commit sha, or a double-quoted span' <<<"$PEND_THEN" \
  && grep -qF 'When the proof lives outside the repo (an owner decision, a convention), report the finding confirmed with auto_fixable: false' <<<"$PEND_THEN" \
  && ok "R: the validate spawn asks for dismissal evidence and routes out-of-repo proof to confirmed + auto_fixable false" \
  || no "R: the validate spawn's then: text lacks the evidence / out-of-repo rule"
# every AC1 accept example is taken by the driver (each its own sandbox: an accepted report advances the run)
# (the bare-filename example is joined at run time: the repo has a root README, so a literal here
# would read as a code citation to test-citation-drift.sh)
EV_ROOT_DOC="README.md"
for ev in 'src/widget.sh:42' "$EV_ROOT_DOC:7" 'see loomwright/x.sh:10-12' 'fixed in 3f9a2b1' '"load_config checks jq'"'"'s exit status"'; do
  setup_case "$FIX/converged-ready"; drv "$DRIVER" --start drain
  drv "$DRIVER" --result "$(r_dis ",\"evidence\":$(printf '%s' "$ev" | jq -Rs .)")"
  [ "$RCV" = 0 ] && [ "$(printf '%s' "$OUT" | jq -r '.decision')" = READY ] \
    && grep -qF ", evidence: $(printf '%s' "$ev" | jq -Rs .)}" < <(printf '%s' "$OUT" | jq -r '.review_heal_result') \
    && ok "R: evidence '$ev' is taken and carried into the result block" \
    || no "R: evidence '$ev' ⇒ rc $RCV stderr '${ERR:0:100}'"
done
setup_case "$FIX/converged-ready"; drv "$DRIVER" --start drain
drv "$DRIVER" --result "$GOOD"; FIXSPAWN="$OUT"
[ "$(printf '%s' "$FIXSPAWN" | jq -r '.what')" = "fix worker" ] && ok "R: a well-formed report is taken (fix worker spawn)" || no "R: the good report did not reach the fix worker"
s1="$(snapshot)"; drv "$DRIVER" --result "$GOOD"; s2="$(snapshot)"
[ "$RCV" = 0 ] && [ "$OUT" = "$FIXSPAWN" ] && [ "$s1" = "$s2" ] && ok "R: the taken report re-sent ⇒ the pending spawn re-prints, nothing written" \
  || no "R: replay ⇒ rc $RCV"
r_refuse "a fix report without self_review" '{"pushed":true,"pushed_sha":"b2c3d4e5f60718293a4b5c6d7e8f901234567890"}' 'self_review_missing'
r_refuse "a non-hex pushed_sha" '{"pushed":true,"pushed_sha":"not-a-sha","self_review":"self_review: clean"}' 'hex'
r_refuse "a validate report at the fix spawn" '{"findings":[]}' 'pushed true|false'
# #617: clean is a validate-mode verdict only — accepted there with no finding line, refused by the
# fallback review (whose contract stays {"findings": []} for a clean review)
setup_case "$FIX/converged-ready"
drv "$DRIVER" --start drain
drv "$DRIVER" --result '{"findings":[{"id":"r1-1","verdict":"clean"}]}'
if [ "$RCV" = 0 ] && [ "$(printf '%s' "$OUT" | jq -r '.decision')" = READY ] \
   && grep -qx '  findings_clean: 1' <<<"$(printf '%s' "$OUT" | jq -r '.review_heal_result')"; then
  ok "R: clean without a finding line is accepted (READY, findings_clean 1)"
else no "R: clean without a finding ⇒ rc $RCV, decision $(printf '%s' "$OUT" | jq -r '.decision' 2>/dev/null)"; fi
setup_case "$FIX/fallback-no-review-lens"
drv "$DRIVER" --start drain
[ "$(printf '%s' "$OUT" | jq -r '.what' 2>/dev/null)" = "fallback review" ] || no "R: the no-lens case did not reach the fallback spawn"
r_refuse "clean in a fallback review report" '{"findings":[{"verdict":"clean","finding":"no new findings","severity":"LOW"}]}' 'malformed'
r_refuse "a fallback dismissal with no evidence" '{"findings":[{"verdict":"dismissed","finding":"x","reason":"stale","severity":"LOW"}]}' "$EV_MSG"
r_refuse "a fallback dismissal citing no checkable form" '{"findings":[{"verdict":"dismissed","finding":"x","reason":"stale","severity":"LOW","evidence":"by convention"}]}' "$EV_MSG"
drv "$DRIVER"; FB_THEN="$(printf '%s' "$OUT" | jq -r '.then' 2>/dev/null)"
grep -qF '"evidence": "<dismissed only: one line citing a repo path:line, a commit sha, or a double-quoted span' <<<"$FB_THEN" \
  && grep -qF 'When its proof is outside the repo (an owner decision, a convention), report it confirmed with auto_fixable: false' <<<"$FB_THEN" \
  && ok "R: the fallback spawn carries the same evidence and out-of-repo rule" \
  || no "R: the fallback spawn's then: text lacks the out-of-repo rule"
