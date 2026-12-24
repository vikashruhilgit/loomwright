declare -F setup_case >/dev/null && [ -n "${WORK:-}" ] && [ -d "$WORK" ] || { echo "${BASH_SOURCE[0]##*/}: run via test-review-heal-next-step.sh, never standalone (its cases need the suite's \$WORK)" >&2; exit 2; }
# --------------------------------------------------------------------------------------
# W — resumable wait
# --------------------------------------------------------------------------------------
echo "W: resumable wait"
setup_case "$FIX/converged-ready"
{ echo "CONTINUE sha=a1b2c3d4e5f60718293a4b5c6d7e8f9012345678 remaining=600 pending=ci"; cat "$FIX/converged-ready/wait.lines"; } > "$C/seq/wait.lines"
drv "$DRIVER" --start drain
[ "$RCV" = 3 ] && [ -z "$OUT" ] && grep -q CONTINUE <<<"$ERR" && ok "W: CONTINUE ⇒ exit 3, nothing printed" || no "W: CONTINUE ⇒ rc $RCV stdout '${OUT:0:60}'"
drv "$DRIVER"
if [ "$RCV" = 0 ] && [ "$(printf '%s' "$OUT" | jq -r '.what')" = "validate findings" ] && grep -q '^wait .* --continue$' "$C/calls.log"; then
  ok "W: the next no-result call resumes the wait with --continue"
else no "W: resume ⇒ rc $RCV, what $(printf '%s' "$OUT" | jq -r '.what' 2>/dev/null)"; fi
# the PR head moves mid-wait (#646: 5f6925e → ec3c490 after `round` pinned head_sha): the pinned sha can
# never settle, so the round re-opens on the new head — exit 3, then a FRESH wait (no --continue) on the
# new sha reaches that head's verdict, and the ledger counts one round, not two
W_A=a1b2c3d4e5f60718293a4b5c6d7e8f9012345678; W_B=b2c3d4e5f60718293a4b5c6d7e8f901234567890
w_block() { printf '%s' "$OUT" | jq -r '.review_heal_result' 2>/dev/null; }
w_heads() { # <head file>… — the headRefOid reads in order (the last one repeats)
  local f t n=0 last=$# rows=""
  for f in "$@"; do n=$((n + 1)); [ "$n" = "$last" ] && t='*' || t=1
    rows="${rows}0	$t	pr view * --json headRefOid	@../_common/$f
"; done
  W_ROWS="$rows" awk -F'\t' '$3 == "pr view * --json headRefOid" { if (!d) printf "%s", ENVIRON["W_ROWS"]; d = 1; next } { print }' "$C/gh.table" > "$C/gh.t" \
    && mv "$C/gh.t" "$C/gh.table"
}
setup_case "$FIX/converged-ready"
w_heads head-a.json head-b.json
printf '%s\n' "CONTINUE sha=$W_A remaining=660 pending=sha_mismatch" "SETTLED sha=$W_B required=green review_producing=settled" > "$C/seq/wait.lines"
drv "$DRIVER" --start drain
[ "$RCV" = 3 ] && [ -z "$OUT" ] && grep -q "PR head moved during the scoped wait ($W_A → $W_B)" <<<"$ERR" \
  && ok "W: head moved mid-wait ⇒ exit 3, nothing printed, the move named on stderr" \
  || no "W: head moved ⇒ rc $RCV stdout '${OUT:0:60}' stderr '${ERR:0:120}'"
drv "$DRIVER"
if [ "$RCV" = 0 ] && [ "$(printf '%s' "$OUT" | jq -r '.what')" = "validate findings" ] \
   && grep -q "^wait $PR --sha $W_B .*--call-max 540$" "$C/calls.log" && ! grep -q '^wait .* --continue$' "$C/calls.log"; then
  ok "W: the re-opened round waits fresh on the new head (no --continue) and reaches its validate spawn"
else no "W: re-open ⇒ rc $RCV, what $(printf '%s' "$OUT" | jq -r '.what' 2>/dev/null), waits: $(grep -c '^wait ' "$C/calls.log")"; fi
drv "$DRIVER" --result-file "$FIX/converged-ready/report-1.json"
if [ "$(printf '%s' "$OUT" | jq -r '.decision')" = READY ] && grep -qx '  rounds: 1' < <(w_block) \
   && [ "$(jq -r '.rounds' "$C_ROOT"/.supervisor/drain-rounds/*.json)" = 1 ]; then
  ok "W: the moved head's verdict is READY on one round (the re-open bumped nothing)"
else no "W: moved head ⇒ $(printf '%s' "$OUT" | jq -c '{do, decision, message}' 2>/dev/null)"; fi
# #646's terminal line: the bound ran out while the head sat on a new sha, so the wait prints ELAPSED (not
# CONTINUE) with pending=sha_mismatch — that re-opens the round too, never check_wait_elapsed
setup_case "$FIX/converged-ready"
w_heads head-a.json head-b.json
printf '%s\n' "ELAPSED sha=$W_A required=pending review_producing=settled pending=sha_mismatch" "SETTLED sha=$W_B required=green review_producing=settled" > "$C/seq/wait.lines"
drv "$DRIVER" --start drain; w_rcs="$RCV"; drv "$DRIVER"
if [ "$w_rcs" = 3 ] && [ "$RCV" = 0 ] && [ "$(printf '%s' "$OUT" | jq -r '.what')" = "validate findings" ] \
   && grep -q "^wait $PR --sha $W_B .*--call-max 540$" "$C/calls.log" && ! grep -q '^escalation ' "$C/calls.log"; then
  ok "W: ELAPSED with a moved head ⇒ the round re-opens on the new head (not check_wait_elapsed)"
else no "W: ELAPSED moved head ⇒ rcs $w_rcs/$RCV, $(printf '%s' "$OUT" | jq -c '{do, what, message}' 2>/dev/null)"; fi
# a sha_mismatch line whose head re-read is unchanged (an unreadable live head reads sha_mismatch too) is a
# plain CONTINUE: the next call resumes the SAME sha with --continue
setup_case "$FIX/converged-ready"
printf '%s\n' "CONTINUE sha=$W_A remaining=660 pending=sha_mismatch" "SETTLED sha=$W_A required=green review_producing=settled" > "$C/seq/wait.lines"
drv "$DRIVER" --start drain
drv "$DRIVER"
[ "$RCV" = 0 ] && [ "$(printf '%s' "$OUT" | jq -r '.what')" = "validate findings" ] && grep -q "^wait $PR --sha $W_A .* --continue$" "$C/calls.log" \
  && ok "W: sha_mismatch with an unchanged head re-read ⇒ the same sha resumes with --continue" \
  || no "W: unchanged head ⇒ rc $RCV, calls: $(grep '^wait' "$C/calls.log" | tr '\n' '|')"
# a head that keeps moving is bounded: after 3 re-opens in one round, the 4th move ends ESCALATED head_unstable
setup_case "$FIX/converged-ready"
w_heads head-a.json head-b.json head-b.json head-a.json head-a.json head-b.json head-b.json head-a.json
printf '%s\n' "CONTINUE sha=$W_A remaining=660 pending=sha_mismatch" "CONTINUE sha=$W_B remaining=660 pending=sha_mismatch" \
  "CONTINUE sha=$W_A remaining=660 pending=sha_mismatch" "CONTINUE sha=$W_B remaining=660 pending=sha_mismatch" > "$C/seq/wait.lines"
drv "$DRIVER" --start drain; w_rcs="$RCV"; drv "$DRIVER"; w_rcs="$w_rcs$RCV"; drv "$DRIVER"; w_rcs="$w_rcs$RCV"; drv "$DRIVER"
if [ "$w_rcs" = 333 ] && [ "$(printf '%s' "$OUT" | jq -r '.decision')" = ESCALATED ] && [ "$(printf '%s' "$OUT" | jq -r '.message')" = head_unstable ] \
   && grep -qx '  escalation_cause: other' < <(w_block) && grep -qx '  rounds: 1' < <(w_block); then
  ok "W: a head that keeps moving ⇒ three re-opens, then ESCALATED head_unstable (one round)"
else no "W: moving head ⇒ rcs $w_rcs, $(printf '%s' "$OUT" | jq -c '{do, decision, message}' 2>/dev/null)"; fi
# the confirming pass stays bound to pushed_sha: a head moved PAST it ends ESCALATED at once (no second
# confirm wait, never READY); the round's pre-push head (a read lagging the push) keeps waiting
setup_case "$FIX/sub-floor-converged-ready"
gh_c='{"headRefOid":"c3d4e5f60718293a4b5c6d7e8f9012345678901a"}'
awk -F'\t' -v OFS='\t' -v c="$gh_c" '$3 == "pr view * --json headRefOid" && $2 == "*" { $4 = c } { print }' "$C/gh.table" > "$C/gh.t" && mv "$C/gh.t" "$C/gh.table"
{ head -n 1 "$FIX/sub-floor-converged-ready/wait.lines"; echo "CONTINUE sha=$W_B remaining=660 pending=sha_mismatch pending_names=sha_mismatch red_names=none"; } > "$C/seq/wait.lines"
drv "$DRIVER" --start drain; drv "$DRIVER" --result-file "$FIX/sub-floor-converged-ready/report-1.json"
drv "$DRIVER" --result-file "$FIX/sub-floor-converged-ready/report-2.json"
if [ "$RCV" = 0 ] && [ "$(printf '%s' "$OUT" | jq -r '.message')" = pushed_sha_superseded ] && grep -qx '  escalation_cause: other' < <(w_block) \
   && ! grep -q sub_floor_fixed < <(w_block) && [ "$(grep -c -- ' --names' "$C/calls.log")" = 1 ]; then
  ok "W: a head moved past the pushed sha ⇒ ESCALATED pushed_sha_superseded at once, never READY"
else no "W: superseded pushed sha ⇒ rc $RCV, $(printf '%s' "$OUT" | jq -c '{do, decision, message}' 2>/dev/null)"; fi
setup_case "$FIX/sub-floor-converged-ready"
awk -F'\t' -v OFS='\t' -v c="$gh_c" '$3 == "pr view * --json headRefOid" && $2 == "*" { $4 = c } { print }' "$C/gh.table" > "$C/gh.t" && mv "$C/gh.t" "$C/gh.table"
{ head -n 1 "$FIX/sub-floor-converged-ready/wait.lines"; echo "ELAPSED sha=$W_B required=pending review_producing=settled pending=sha_mismatch pending_names=sha_mismatch red_names=none"; } > "$C/seq/wait.lines"
drv "$DRIVER" --start drain; drv "$DRIVER" --result-file "$FIX/sub-floor-converged-ready/report-1.json"
drv "$DRIVER" --result-file "$FIX/sub-floor-converged-ready/report-2.json"
[ "$(printf '%s' "$OUT" | jq -r '.message')" = pushed_sha_superseded ] && grep -qx '  escalation_cause: other' < <(w_block) \
  && ok "W: an ELAPSED confirm line with the head moved past the pushed sha ⇒ pushed_sha_superseded (not confirming_pass_failed)" \
  || no "W: ELAPSED superseded ⇒ $(printf '%s' "$OUT" | jq -c '{do, decision, message}' 2>/dev/null)"
setup_case "$FIX/sub-floor-converged-ready"
{ head -n 1 "$FIX/sub-floor-converged-ready/wait.lines"; echo "CONTINUE sha=$W_B remaining=660 pending=sha_mismatch pending_names=sha_mismatch red_names=none"
  tail -n 1 "$FIX/sub-floor-converged-ready/wait.lines"; } > "$C/seq/wait.lines"
w_heads head-a.json
drv "$DRIVER" --start drain; drv "$DRIVER" --result-file "$FIX/sub-floor-converged-ready/report-1.json"
drv "$DRIVER" --result-file "$FIX/sub-floor-converged-ready/report-2.json"; w_rcs="$RCV"
drv "$DRIVER"
[ "$w_rcs" = 3 ] && [ "$(printf '%s' "$OUT" | jq -r '.termination_reason')" = sub_floor_converged ] \
  && grep -q "^wait $PR --sha $W_B .*--all-checks --ignore-checks \[\] --names.* --continue$" "$C/calls.log" \
  && ok "W: a confirm read still showing the pre-push head keeps waiting (--continue) on the pushed sha" \
  || no "W: lagging head in confirm ⇒ rcs $w_rcs/$RCV, $(printf '%s' "$OUT" | jq -c '{do, decision, termination_reason}' 2>/dev/null)"
# --------------------------------------------------------------------------------------
# H — READY names the live head (#1294, 2026-12-23: twice a push from outside the drain — the session's own base
# catch-up — landed while the validate spawn was pending, after the wait had SETTLED on the round's head; the
# drain still ended READY for that old head, so a head no review ever covered read as "ready"). READY is decided
# only when the live head, read at the decision, is the head the round reviewed: a moved head costs another round
# (counted against --max-rounds), and at the bound the run ends ESCALATED bound_hit, never READY.
# --------------------------------------------------------------------------------------
echo "H: READY names the live head"
# the push lands while round 1's validate spawn is pending: round's read is A, every later read is B
setup_case "$FIX/converged-ready"
w_heads head-a.json head-b.json
printf '%s\n' "SETTLED sha=$W_A required=green review_producing=settled" "SETTLED sha=$W_B required=green review_producing=settled" > "$C/seq/wait.lines"
drv "$DRIVER" --start drain
drv "$DRIVER" --result-file "$FIX/converged-ready/report-1.json"; h_first="$(printf '%s' "$OUT" | jq -r '.decision // .what' 2>/dev/null)"
h_n=0
while [ "$h_n" -lt 4 ] && { [ "$RCV" = 3 ] || [ "$(printf '%s' "$OUT" | jq -r '.what' 2>/dev/null)" = "validate findings" ]; }; do
  h_n=$((h_n + 1))
  if [ "$RCV" = 3 ]; then drv "$DRIVER"
  else drv "$DRIVER" --result "$(printf '%s' "$OUT" | jq -c '{findings: [.findings[] | {id, verdict: "dismissed", finding: "load_config ignores the exit status of jq", reason: "already-addressed: src/widget.sh checks it", evidence: "src/widget.sh:42 checks jq exit status"}]}')"; fi
done
if [ "$h_first" != READY ] && [ "$(printf '%s' "$OUT" | jq -r '.decision')" = READY ] \
   && grep -qx "  reviewed_sha: $W_B" < <(w_block) && grep -qx '  rounds: 2' < <(w_block) \
   && grep -q "^wait $PR --sha $W_B " "$C/calls.log"; then
  ok "H: a head moved after the round's wait settled ⇒ no READY for the old head; round 2 reviews the live head and READY names it (reviewed_sha)"
else no "H: moved head at decide ⇒ first answer '$h_first', final $(printf '%s' "$OUT" | jq -c '{do, decision, message}' 2>/dev/null), block reviewed_sha '$(w_block | sed -n 's/^  reviewed_sha: //p')', waits on B: $(grep -c "^wait $PR --sha $W_B " "$C/calls.log")"; fi
# the same move with --max-rounds 1: the extra round is over the bound ⇒ ESCALATED bound_hit, never READY
setup_case "$FIX/converged-ready"
w_heads head-a.json head-b.json
printf '%s\n' "SETTLED sha=$W_A required=green review_producing=settled" > "$C/seq/wait.lines"
drv "$DRIVER" --start drain --max-rounds 1
drv "$DRIVER" --result-file "$FIX/converged-ready/report-1.json"
if [ "$(printf '%s' "$OUT" | jq -r '.decision')" = ESCALATED ] && [ "$(printf '%s' "$OUT" | jq -r '.termination_reason')" = bound_hit ] \
   && ! grep -q 'reviewed_sha' < <(w_block) && grep -q "head moved $W_A → $W_B" "$C/comments.log"; then
  ok "H: the move at --max-rounds 1 ⇒ ESCALATED bound_hit naming the moved head, never READY"
else no "H: moved head at the bound ⇒ $(printf '%s' "$OUT" | jq -c '{do, decision, termination_reason, message}' 2>/dev/null)"; fi
# the move is consumed once the round reviewing the moved-to head opens: --max-rounds 2, round 2 reviews B and
# confirms a finding, its fix pushes, and round 3's check is BOUND_HIT for that fix — not the old move, so the
# comment must not say the live head was never reviewed
setup_case "$FIX/converged-ready"
w_heads head-a.json head-b.json
printf '%s\n' "SETTLED sha=$W_A required=green review_producing=settled" "SETTLED sha=$W_B required=green review_producing=settled" > "$C/seq/wait.lines"
drv "$DRIVER" --start drain --max-rounds 2
drv "$DRIVER" --result-file "$FIX/converged-ready/report-1.json"
h_n=0
while [ "$h_n" -lt 6 ] && [ -z "$(printf '%s' "$OUT" | jq -r '.decision // empty' 2>/dev/null)" ]; do
  h_n=$((h_n + 1)); h_w="$(printf '%s' "$OUT" | jq -r '.what // empty' 2>/dev/null)"
  if [ "$RCV" = 3 ]; then drv "$DRIVER"
  elif [ "$h_w" = "validate findings" ]; then drv "$DRIVER" --result "$(printf '%s' "$OUT" | jq -c '{findings: [.findings[] | {id, verdict: "confirmed", finding: "load_config ignores the exit status of jq", auto_fixable: true, evidence: "src/widget.sh:42"}]}')"
  elif [ "$h_w" = "fix worker" ]; then drv "$DRIVER" --result '{"pushed":true,"pushed_sha":"c3d4e5f60718293a4b5c6d7e8f9012345678901a","self_review":"self_review: ordering — clean"}'
  else break; fi
done
if [ "$(printf '%s' "$OUT" | jq -r '.decision')" = ESCALATED ] && [ "$(printf '%s' "$OUT" | jq -r '.termination_reason')" = bound_hit ] \
   && grep -q "^wait $PR --sha $W_B " "$C/calls.log" && grep -q 'bound_hit — --max-rounds 2 reached' "$C/comments.log" \
   && ! grep -q 'head moved' "$C/comments.log"; then
  ok "H: a move consumed by the round that reviewed the live head ⇒ a later bound_hit does not name it"
else no "H: stale move at a later bound ⇒ $(printf '%s' "$OUT" | jq -c '{do, decision, termination_reason}' 2>/dev/null), comment names the move: $(grep -c 'head moved' "$C/comments.log")"; fi
# an unreadable live head at the decision fails closed: never READY on a head it cannot see
setup_case "$FIX/converged-ready"
awk -F'\t' -v OFS='\t' '$3 == "pr view * --json headRefOid" { print 0, 1, $3, $4; print 1, "*", $3, ""; next } { print }' "$C/gh.table" > "$C/gh.t" && mv "$C/gh.t" "$C/gh.table"
drv "$DRIVER" --start drain
drv "$DRIVER" --result-file "$FIX/converged-ready/report-1.json"
[ "$(printf '%s' "$OUT" | jq -r '.decision')" = ESCALATED ] && [ "$(printf '%s' "$OUT" | jq -r '.message')" = pr_unreadable ] \
  && ok "H: an unreadable live head at the READY decision ⇒ ESCALATED pr_unreadable, never READY" \
  || no "H: unreadable head at decide ⇒ $(printf '%s' "$OUT" | jq -c '{do, decision, message}' 2>/dev/null)"
# the sub-floor confirm settles on the pushed sha, then a push from outside the drain moves the head before READY
setup_case "$FIX/sub-floor-converged-ready"
awk -F'\t' -v OFS='\t' -v c="$gh_c" '$3 == "pr view * --json headRefOid" && $2 == "*" { $4 = c } { print }' "$C/gh.table" > "$C/gh.t" && mv "$C/gh.t" "$C/gh.table"
drv "$DRIVER" --start drain; drv "$DRIVER" --result-file "$FIX/sub-floor-converged-ready/report-1.json"
drv "$DRIVER" --result-file "$FIX/sub-floor-converged-ready/report-2.json"
[ "$(printf '%s' "$OUT" | jq -r '.decision')" != READY ] && [ "$(printf '%s' "$OUT" | jq -r '.message')" = pushed_sha_superseded ] \
  && ok "H: a head moved past the pushed sha after the confirm settled ⇒ ESCALATED pushed_sha_superseded, never READY" \
  || no "H: moved head after confirm ⇒ $(printf '%s' "$OUT" | jq -c '{do, decision, termination_reason, message}' 2>/dev/null)"
# --------------------------------------------------------------------------------------
# K — the running-check ceiling (drain-slow-ci, run automate-2026-12-17-202218: three finished lanes parked
# check_pending at the 1800 s bound while `ci` was queued or its suites ran). Each wait the drain makes carries
# --running-bound <check_wait_max> when that is above --check-wait-timeout: the profile key, else 3600.
# --------------------------------------------------------------------------------------
echo "K: running-check ceiling"
setup_case "$FIX/converged-ready"
drv "$DRIVER" --start drain
grep -q "^wait $PR --sha .* --running-bound 3600 --call-max 540$" "$C/calls.log" \
  && ok "K: an unset repo ⇒ the scoped wait carries --running-bound 3600 (the proposed default)" \
  || no "K: default ⇒ $(grep '^wait ' "$C/calls.log" | head -n 1)"
setup_case "$FIX/converged-ready"
drv "$DRIVER" --start drain --check-wait-max 0
grep -q '^wait ' "$C/calls.log" && ! grep -q -- '--running-bound' "$C/calls.log" \
  && ok "K: --check-wait-max 0 ⇒ no --running-bound (the extension is off)" || no "K: off ⇒ $(grep '^wait ' "$C/calls.log" | head -n 1)"
setup_case "$FIX/converged-ready"
drv "$DRIVER" --start drain --check-wait-timeout 1800 --check-wait-max 1200
! grep -q -- '--running-bound' "$C/calls.log" && ok "K: a ceiling not above the bound ⇒ no --running-bound" || no "K: 1200 ⇒ $(grep '^wait ' "$C/calls.log" | head -n 1)"
drv "$DRIVER" --start drain --check-wait-max 90000
[ "$RCV" = 2 ] && ok "K: --check-wait-max 90000 refused (exit 2)" || no "K: 90000 ⇒ rc $RCV"
# the owner's per-repo setting: the automation profile's check_wait_max for the PR's repo
setup_case "$FIX/converged-ready"
K_PROF="$WORK/k-profile"; mkdir -p "$K_PROF"
git -C "$C_ROOT" init -q 2>/dev/null
git -C "$C_ROOT" remote add origin "$(printf '%s' "$PR" | sed 's#/pull/[0-9]*$#.git#')" 2>/dev/null
LOOMWRIGHT_AUTOMATION_PROFILE_DIR="$K_PROF" bash "$HERE/automation-profile.sh" set "$C_ROOT" check_wait_max=5400 --by owner >/dev/null 2>&1
LOOMWRIGHT_AUTOMATION_PROFILE_DIR="$K_PROF" drv "$DRIVER" --start drain
grep -q "^wait $PR --sha .* --running-bound 5400 --call-max 540$" "$C/calls.log" \
  && ok "K: the profile's check_wait_max 5400 ⇒ --running-bound 5400" || no "K: profile ⇒ $(grep '^wait ' "$C/calls.log" | head -n 1)"
k_profiled_case() { # a fresh case whose repo (the PR's) has check_wait_max 5400 in the profile at $K_PROF
  setup_case "$FIX/converged-ready"
  git -C "$C_ROOT" init -q 2>/dev/null
  git -C "$C_ROOT" remote add origin "$(printf '%s' "$PR" | sed 's#/pull/[0-9]*$#.git#')" 2>/dev/null
}
k_profiled_case   # (a run already pending re-prints its instruction: the flag needs a new run)
LOOMWRIGHT_AUTOMATION_PROFILE_DIR="$K_PROF" drv "$DRIVER" --start drain --check-wait-max 2400
grep -q -- "--running-bound 2400 --call-max 540$" "$C/calls.log" \
  && ok "K: --check-wait-max beats the profile" || no "K: flag over profile ⇒ $(grep '^wait ' "$C/calls.log" | tail -n 1)"
# the confirming pass (the SHA-bound wait after a fix push) carries it too
setup_case "$FIX/sub-floor-converged-ready"
drv "$DRIVER" --start drain; drv "$DRIVER" --result-file "$FIX/sub-floor-converged-ready/report-1.json"
drv "$DRIVER" --result-file "$FIX/sub-floor-converged-ready/report-2.json"
grep -q -- "--all-checks --ignore-checks \[\] --names --running-bound 3600 --call-max 540$" "$C/calls.log" \
  && ok "K: the confirming pass waits with --running-bound 3600 too" || no "K: confirm ⇒ $(grep -- '--names' "$C/calls.log" | head -n 1)"
