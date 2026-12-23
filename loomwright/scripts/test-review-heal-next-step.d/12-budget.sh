declare -F setup_case >/dev/null && [ -n "${WORK:-}" ] && [ -d "$WORK" ] || { echo "${BASH_SOURCE[0]##*/}: run via test-review-heal-next-step.sh, never standalone (its cases need the suite's \$WORK)" >&2; exit 2; }
echo "U: usage budget B — the drain-round record"
# the budget-off transcript of fix-round-pushed: the reference every ON run's instructions must equal
u_off; u_case fix-round-pushed; u_drive fix-round-pushed; U_REF_OUTS="$U_OUTS"
U_REF_BLOCK="$(cat "$C_ROOT"/.supervisor/review-heal/*.review-heal-result.md 2>/dev/null)"
u_ref_same() { [ "$U_OUTS" = "$U_REF_OUTS" ] && [ "$(cat "$C_ROOT"/.supervisor/review-heal/*.review-heal-result.md 2>/dev/null)" = "$U_REF_BLOCK" ]; }

if leg_u_rounds "$DRIVER" && u_ref_same \
   && [ "$(grep -c 'budget record drain-round recorded (ok=true)' <<<"$U_ERR")" = 2 ] && ! grep -q 'budget record skipped' <<<"$U_ERR"; then
  ok "U1 (AC4, PIN) two rounds ⇒ exactly two drain-round records (--repo, --session, --files 5, the round's own --started/--ended, --ok true), the recorded line on stderr per round, no skipped line; every instruction and the result block equal the budget-off run"
else no "U1 two-round drain records — argv [$(tr '\n' '|' < "$U_STATE/argv.log")] stderr [$(grep 'budget record' <<<"$U_ERR" | tr '\n' '|')]"; fi
# the two rounds' spans are their own: round 2 starts no earlier than round 1 ended
u_s2="$(sed -n '2s/.* --started \([^ ]*\) .*/\1/p' "$U_STATE/argv.log")"; u_e1="$(sed -n '1s/.* --ended \([^ ]*\) .*/\1/p' "$U_STATE/argv.log")"
if [ -n "$u_s2" ] && [ -n "$u_e1" ] && ! [[ "$u_s2" < "$u_e1" ]]; then ok "U1b (AC4) round 2's --started ($u_s2) is not before round 1's --ended ($u_e1): no round is attributed the whole run"
else no "U1b round spans overlap: round 1 ended $u_e1, round 2 started $u_s2"; fi

u_on 0; u_case ci-untrusted-escalated; u_drive ci-untrusted-escalated; u_off
if [ "$(u_argv)" = 1 ] && grep -qE "$(u_rec_re false)" "$U_STATE/argv.log"; then
  ok "U2 (AC4) a round that ends the run ESCALATED ⇒ one record with --ok false"
else no "U2 ESCALATED round — argv [$(tr '\n' '|' < "$U_STATE/argv.log")]"; fi

u_on 0; U_RUN_ID=automate-2026-12-05-000000; u_case fix-round-pushed; u_drive fix-round-pushed; u_off
if [ "$(u_argv)" = 0 ] && ! grep -q 'budget' <<<"$U_ERR" && u_ref_same; then
  ok "U3 (AC4, PIN) LOOMWRIGHT_RUN_ID set (the owned drain inside /automate) ⇒ no record call, no budget line, the run unchanged"
else no "U3 LOOMWRIGHT_RUN_ID — argv [$(tr '\n' '|' < "$U_STATE/argv.log")]"; fi

u_on 0 ""; u_case fix-round-pushed; u_drive fix-round-pushed; u_off
if [ "$(u_argv)" = 0 ] && [ ! -s "$U_STATE/argv.log" ] && ! grep -q 'budget' <<<"$U_ERR" && u_ref_same; then
  ok "U4 (AC7) configured=no (no budget command set) ⇒ no budget call at all, no budget line, the run unchanged"
else no "U4 configured=no — argv [$(tr '\n' '|' < "$U_STATE/argv.log")] stderr [$(grep budget <<<"$U_ERR" | tr '\n' '|')]"; fi

u_on 2; u_case fix-round-pushed; u_drive fix-round-pushed; u_off
if [ "$(u_argv)" = 2 ] && [ "$(grep -c 'budget record ERROR (exit 2): budget: bad --kind' <<<"$U_ERR")" = 2 ] && u_ref_same; then
  ok "U5 (AC7) command exit 2 ⇒ one ERROR line per round on stderr; instructions, result block and exit codes unchanged"
else no "U5 exit 2 — stderr [$(grep budget <<<"$U_ERR" | tr '\n' '|')]"; fi
u_on 7; u_case fix-round-pushed; u_drive fix-round-pushed; u_off
if [ "$(grep -c 'budget record failed (7): TypeError: boom' <<<"$U_ERR")" = 2 ] && u_ref_same; then
  ok "U6 (AC7) command exit 7 ⇒ the failed line per round on stderr; the run unchanged"
else no "U6 exit 7 — stderr [$(grep budget <<<"$U_ERR" | tr '\n' '|')]"; fi
mkdir -p "$WORK/budget-nocli"   # a directory: set, but not an executable regular file
u_on 0 "$WORK/budget-nocli"; u_case fix-round-pushed; u_drive fix-round-pushed; u_off
if [ "$(u_argv)" = 0 ] && grep -q 'budget record skipped (' <<<"$U_ERR" && u_ref_same; then
  ok "U7 (AC7) a budget command that is not an executable file (a directory) ⇒ the skipped line, no call; the run unchanged"
else no "U7 not runnable — stderr [$(grep budget <<<"$U_ERR" | tr '\n' '|')]"; fi
u_on 0; export "$SID_VAR=agent-a1b2c3"; u_case fix-round-pushed; u_drive fix-round-pushed; u_off
if [ "$(u_argv)" = 0 ] && grep -q 'budget record refused (exit 2)' <<<"$U_ERR" && u_ref_same; then
  ok "U8 (AC1) a subagent transcript id is refused by record: no call, the refusal on stderr, the run unchanged"
else no "U8 agent- session — argv [$(tr '\n' '|' < "$U_STATE/argv.log")] stderr [$(grep budget <<<"$U_ERR" | tr '\n' '|')]"; fi

# --diff-round: the default diff-only loop's per-iteration record (one driver call each)
u_diff() { drv "$DRIVER" "$@"; }
u_on 0; u_case converged-ready; printf '0\t*\tpr view * --json changedFiles\t{"changedFiles":5}\n' >> "$C/gh.table"
u_diff --diff-round start; u_d1="$RCV:$OUT"; u_mark="$(cat "$C_ROOT"/.supervisor/review-heal/*.diff-round 2>/dev/null)"
u_diff --diff-round end --ok true; u_d2="$RCV"; u_d2o="$OUT"
u_diff --diff-round end --ok false; u_d3="$RCV"
u_off
if [ "$u_d1" = "0:" ] && [[ "$u_mark" =~ ^$U_ISO$ ]] && [ "$u_d2" = 0 ] && [ "$u_d3" = 0 ] && [ "$(u_argv)" = 2 ] \
   && grep -qxE "budget record --kind drain-round --repo acme/widgets --session sess-1 --files 5 --started $u_mark --ended $U_ISO --ok true" "$U_STATE/argv.log" \
   && [ "$(sed -n 2p "$U_STATE/argv.log" | sed -n 's/.* --ok //p')" = false ] \
   && grep -qE "^$U_ISO budget record drain-round recorded \(ok=true\)$" <<<"$u_d2o" \
   && ! ls "$C_ROOT"/.supervisor/review-heal/*.next-step.json >/dev/null 2>&1; then
  ok "U9 (AC4) --diff-round: start marks the round (no call), each end makes one record from the mark (the default loop's iteration, --ok as given) with its line on stdout, and no drain sidecar is written"
else no "U9 --diff-round — start [$u_d1] mark [$u_mark] argv [$(tr '\n' '|' < "$U_STATE/argv.log")] out [$u_d2o]"; fi
u_on 0; U_RUN_ID=automate-2026-12-05-000000; u_case converged-ready
u_diff --diff-round start; u_diff --diff-round end --ok true; u_d4="$RCV:$OUT"; u_off
if [ "$u_d4" = "0:" ] && [ "$(u_argv)" = 0 ] && [ ! -e "$C_ROOT/.supervisor/review-heal" ]; then
  ok "U10 (AC4) --diff-round under LOOMWRIGHT_RUN_ID ⇒ no call, no mark written, nothing printed"
else no "U10 --diff-round with a run id — [$u_d4] argv [$(tr '\n' '|' < "$U_STATE/argv.log")]"; fi
u_case converged-ready; u_bad=""
for u_args in "--diff-round end" "--diff-round start --ok true" "--ok true" "--diff-round middle" "--diff-round end --ok maybe" "--diff-round start --start drain"; do
  # shellcheck disable=SC2086
  drv "$DRIVER" $u_args
  [ "$RCV" = 2 ] && [ -z "$OUT" ] && [ ! -e "$C_ROOT/.supervisor/review-heal" ] || u_bad="$u_bad [$u_args → $RCV]"
done
[ -z "$u_bad" ] && ok "U11 --diff-round usage refusals exit 2, print nothing, write nothing" || no "U11 refusals:$u_bad"
# U12 — the checkout's run lock held by a live /automate run (automate-budget.sh RUNNING STEP): the coordinator's
# inline owned drain or fix-now re-drain carries no LOOMWRIGHT_RUN_ID, so the lock is what marks it a running step
u_lock() { LOOMWRIGHT_HOLDER_PID=$$ bash "$HERE/run-lock.sh" acquire --owner "$1" --session-id coord-1 --root "$C_ROOT" >/dev/null 2>&1; }
u_on 0; u_case fix-round-pushed; u_lock automate:automate-2026-12-05-000000 || no "U12 setup: cannot take the run lock"
export "$SID_VAR=coord-1"   # the coordinator's own session: the lock's recorded session_id
u_drive fix-round-pushed
printf '0\t*\tpr view * --json changedFiles\t{"changedFiles":5}\n' >> "$C/gh.table"
u_diff --diff-round start; u_diff --diff-round end --ok true; u_d5="$RCV:$OUT"; u_off
if [ "$(u_argv)" = 0 ] && [ ! -s "$U_STATE/argv.log" ] && ! grep -q 'budget' <<<"$U_ERR" && u_ref_same && [ "$u_d5" = "0:" ] \
   && ! grep -q -- '--json changedFiles$' "$C/calls.log"; then
  ok "U12 (AC4, AC18) the run lock held by a live /automate run of this session (its inline drain / fix-now re-drain, no run id) ⇒ no round record, no --diff-round record, no gh changedFiles read; the run unchanged"
else no "U12 /automate run lock — argv [$(tr '\n' '|' < "$U_STATE/argv.log")] diff-round [$u_d5] stderr [$(grep budget <<<"$U_ERR" | tr '\n' '|')]"; fi
u_on 0; u_case converged-ready; u_lock autonomous || no "U12b setup: cannot take the run lock"
printf '0\t*\tpr view * --json changedFiles\t{"changedFiles":5}\n' >> "$C/gh.table"
u_diff --diff-round start; u_diff --diff-round end --ok true; u_off
if [ "$(u_argv)" = 1 ]; then ok "U12b (AC4) a lock another owner holds (a standalone /autonomous) is no /automate step ⇒ the round is recorded"
else no "U12b another owner's lock — argv [$(tr '\n' '|' < "$U_STATE/argv.log")]"; fi
# U12c — the same live /automate lock exempts ONLY the coordinator's session: another session's standalone /review-pr
# (sess-1 from u_on) and a caller with no session id are standalone drains ⇒ each round is recorded
u_bad=""
for u_v in other none; do
  u_on 0; u_case converged-ready; u_lock automate:automate-2026-12-05-000000 || u_bad="$u_bad [$u_v: lock]"
  [ "$u_v" = other ] || unset "$SID_VAR"
  printf '0\t*\tpr view * --json changedFiles\t{"changedFiles":5}\n' >> "$C/gh.table"
  u_diff --diff-round start; u_diff --diff-round end --ok true; u_off
  [ "$(u_argv)" = 1 ] || u_bad="$u_bad [$u_v: argv $(tr '\n' '|' < "$U_STATE/argv.log")]"
done
[ -z "$u_bad" ] && ok "U12c (AC4, AC14) a live /automate lock held by another session, or a caller with no session id ⇒ the standalone round is recorded" \
  || no "U12c another session under the /automate lock:$u_bad"
# U13 — --diff-round end reads changedFiles only after automate-budget.sh's off guards: no source or the switch ⇒ no gh call
u_bad=""
for u_v in configured=no switch; do
  if [ "$u_v" = switch ]; then u_on 0; export "$SW_VAR=off"; else u_on 0 ""; fi
  u_case converged-ready; printf '0\t*\tpr view * --json changedFiles\t{"changedFiles":5}\n' >> "$C/gh.table"
  u_diff --diff-round start; u_diff --diff-round end --ok true; u_d6="$RCV:$OUT"; u_off
  [ "$u_d6" = "0:" ] && [ ! -s "$U_STATE/argv.log" ] && ! grep -q 'changedFiles' "$C/calls.log" || u_bad="$u_bad [$u_v: $u_d6 gh $(tr '\n' '|' < "$C/calls.log")]"
done
[ -z "$u_bad" ] && ok "U13 (AC7) --diff-round end with no budget source or the kill switch ⇒ no gh changedFiles read, no call, nothing printed" \
  || no "U13 gh read before the off guard:$u_bad"
