declare -F setup_case >/dev/null && [ -n "${WORK:-}" ] && [ -d "$WORK" ] || { echo "${BASH_SOURCE[0]##*/}: run via test-review-heal-next-step.sh, never standalone (its cases need the suite's \$WORK)" >&2; exit 2; }
# --------------------------------------------------------------------------------------
# M — mutation controls
# --------------------------------------------------------------------------------------
# build_mutant <name> <anchor> <replacement|-append:<line>> — a driver copy beside symlinks to every other
# scripts/ entry; prints its path; gated: anchor once, non-empty, differs, bash -n
build_mutant() {
  local name="$1" anchor="$2" repl="$3" d c e
  d="$WORK/mut-$name"; mkdir -p "$d"
  local _ln; _ln=(); for e in "$HERE"/*; do [ "$e" = "$DRIVER" ] || _ln+=("$e"); done; [ "${#_ln[@]}" -eq 0 ] || ln -s "${_ln[@]}" "$d/"
  case "$repl" in
    -append:*) cp "$DRIVER" "$d/review-heal-next-step.sh"; printf '%s\n' "${repl#-append:}" >> "$d/review-heal-next-step.sh" ;;
    *)
      c="$(grep -cF -- "$anchor" "$DRIVER")"
      [ "$c" = 1 ] || { echo "anchor occurs $c time(s)" >&2; return 1; }
      AN="$anchor" RE="$repl" awk 'BEGIN { a = ENVIRON["AN"]; r = ENVIRON["RE"] }
        { i = index($0, a); if (i > 0 && !d) { $0 = substr($0, 1, i - 1) r substr($0, i + length(a)); d = 1 } print }' \
        "$DRIVER" > "$d/review-heal-next-step.sh" ;;
  esac
  [ -s "$d/review-heal-next-step.sh" ] || { echo "mutant empty" >&2; return 1; }
  ! cmp -s "$DRIVER" "$d/review-heal-next-step.sh" || { echo "mutant does not differ" >&2; return 1; }
  bash -n "$d/review-heal-next-step.sh" 2>/dev/null || { echo "mutant fails bash -n" >&2; return 1; }
  echo "$d/review-heal-next-step.sh"
}
if [ "${RH_SKIP_MUTANTS:-0}" != 1 ] && [ -z "${RH_CASES:-}" ]; then
  echo "M: mutation controls"
  # MF (AC8) — the fallback spawn line deleted (the whole physical line replaced by `:`)
  anchor='      rh_emit spawn fallback "$('
  if [ "$(grep -cF -- "$anchor" "$DRIVER")" = 1 ]; then
    lineno="$(grep -nF -- "$anchor" "$DRIVER" | cut -d: -f1)"
    d="$WORK/mut-F"; mkdir -p "$d"; _ln=(); for e in "$HERE"/*; do [ "$e" = "$DRIVER" ] || _ln+=("$e"); done; [ "${#_ln[@]}" -eq 0 ] || ln -s "${_ln[@]}" "$d/"
    awk -v n="$lineno" 'NR == n {print "      :"; next} {print}' "$DRIVER" > "$d/review-heal-next-step.sh"
    if [ -s "$d/review-heal-next-step.sh" ] && ! cmp -s "$DRIVER" "$d/review-heal-next-step.sh" && bash -n "$d/review-heal-next-step.sh"; then
      if run_golden fallback-no-review-lens "$d/review-heal-next-step.sh" 0; then no "MF: deleting the fallback spawn left G green"
      else ok "MF: deleting the fallback spawn turns G fallback-no-review-lens red"; fi
    else no "MF: mutant not built"; fi
  else no "MF: anchor not found exactly once"; fi
  # MA — the fallback_already_spawned refusal removed
  if m="$(build_mutant A 'rh_die2 "fallback_already_spawned' ': "fallback_already_spawned')"; then
    # a subshell: the mutant's own ok/no lines must not reach the tally
    if ( leg_a "$m" ) >/dev/null 2>&1; then no "MA: removing the refusal left A green"; else ok "MA: removing the fallback_already_spawned refusal turns A red"; fi
  else no "MA: mutant not built"; fi
  # MI (AC3) — the no-result path re-runs the step that printed the pending instruction
  if m="$(build_mutant I "  if [ -n \"\$pending\" ]; then printf '%s\\n' \"\$pending\"; exit 0; fi" '  if [ -n "$pending" ]; then st_set failed "$(st emit_step)"; fi')"; then
    red=0
    for n in fallback-no-review-lens converged-ready; do
      run_golden "$n" "$m" 1 >/dev/null 2>&1; [ -n "$IDEM_MSG" ] && red=1
    done
    [ "$red" = 1 ] && ok "MI: re-running the step on a no-result call turns I red" || no "MI: re-running the step left I green"
  else no "MI: mutant not built"; fi
  # MP (AC4) — --force on the fix worker's push line
  if m="$(build_mutant P '"git push origin HEAD:" + $ref' '"git push --force origin HEAD:" + $ref')"; then
    : > "$EMITTED.mp"; save="$EMITTED"; EMITTED="$EMITTED.mp"
    run_golden fix-round-pushed "$m" 0 >/dev/null 2>&1
    EMITTED="$save"
    if leg_s "$m" "$EMITTED.mp"; then no "MP: --force on the push left S green"; else ok "MP: --force on the push turns S red"; fi
  else no "MP: mutant not built"; fi
  # MB (AC1) — bound_hit flipped to converged
  if m="$(build_mutant B 'st_set termination_reason bound_hit' 'st_set termination_reason converged')"; then
    if run_golden bound-hit-escalated "$m" 0; then no "MB: flipping bound_hit left G green"; else ok "MB: flipping bound_hit to converged turns G bound-hit-escalated red"; fi
  else no "MB: mutant not built"; fi
  # MR — the review-lens read gated on the check's STATE again (a red review check counted as posted)
  if m="$(build_mutant R 'elif $out.text == null then "ambiguous"' 'elif $c.state != "SUCCESS" then "posted" elif $out.text == null then "ambiguous"')"; then
    if run_golden fallback-red-review-check "$m" 0; then no "MR: a state-gated lens read left G green"; else ok "MR: reading a red review check as posted turns G fallback-red-review-check red"; fi
  else no "MR: mutant not built"; fi
  # MW — the webhook leg of the notification removed
  if m="$(build_mutant W '$RH_WEBHOOK_CMD --event-type gate' ': --event-type gate')"; then
    if run_golden converged-ready "$m" 0; then no "MW: dropping the webhook leg left G green"; else ok "MW: dropping the webhook leg turns G converged-ready red"; fi
  else no "MW: mutant not built"; fi
  # MT — the PR-read retry dropped: one failed read ends the drain again
  if m="$(build_mutant T 'for d in ${RH_READ_RETRY_DELAYS-2 5}; do' 'for d in ; do')"; then
    if leg_t_retry "$m"; then no "MT: dropping the read retry left T green"; else ok "MT: dropping the read retry turns T red"; fi
  else no "MT: mutant not built"; fi
  # MC — the restart carry dropped: a pushed fix reports as zero after a restart (#830)
  if m="$(build_mutant C "flag_check_wait_max: \$cwm} + \$carry')\"" "flag_check_wait_max: \$cwm}')\"")"; then
    if leg_t_restart "$m"; then no "MC: dropping the restart carry left T green"; else ok "MC: dropping the restart carry turns T red"; fi
  else no "MC: mutant not built"; fi
  # ME — the dismissal evidence check removed: a dismissal citing nothing checkable is taken
  if m="$(build_mutant E '(.evidence | evidence_ok)' 'true')"; then
    setup_case "$FIX/converged-ready"; drv "$m" --start drain
    drv "$m" --result "$(r_dis ',"evidence":"intentional"')"
    [ "$RCV" != 2 ] && ok "ME: removing the evidence check lets 'intentional' through (the R evidence pins go red)" \
      || no "ME: removing the evidence check still refused the report"
  else no "ME: mutant not built"; fi
  # MK1 / MK2 / MK3 — the --cheap model key: dropped from each spawn, and the flag dropped from the sidecar
  for mk in "1|agent: \"general-purpose\"} + \$m + (if|agent: \"general-purpose\"} + (if" \
            "2|agent: \"loomwright:code-reviewer\"} + \$m + {prompt:|agent: \"loomwright:code-reviewer\"} + {prompt:" \
            "3|flag_cheap: \$ch, |"; do
    id="${mk%%|*}"; rest="${mk#*|}"; an="${rest%%|*}"; re="${rest#*|}"
    if m="$(build_mutant "K$id" "$an" "$re")"; then
      if ( leg_c "$m" ) >/dev/null 2>&1; then no "MK$id: the mutant left C green"; else ok "MK$id: dropping the --cheap model path ($id) turns C red"; fi
    else no "MK$id: mutant not built"; fi
  done
  # MU — the drain-round record call in rh_close_round deleted (the brief's Pin mutations row): U1's count goes red
  if m="$(build_mutant U '  if [ "$(st decision)" = ESCALATED ]; then rh_budget_round false; else rh_budget_round true; fi' '  :')"; then
    if leg_u_rounds "$m"; then no "MU: deleting the record call in rh_close_round left U1 green"
    else ok "MU: deleting the record call in rh_close_round turns U1 red ($(u_argv) records)"; fi
  else no "MU: mutant not built"; fi
  # MU2 — U3's LOOMWRIGHT_RUN_ID pin, held by the driver's own guard: beside a stub automate-budget.sh that logs every
  # call, the unmutated driver never calls it under LOOMWRIGHT_RUN_ID, and the guard-deleted mutant does
  mu2_stub() { # <dir> — replace the dir's automate-budget.sh link with the call-logging stub
    rm -f "$1/automate-budget.sh"
    printf '#!/usr/bin/env bash\nprintf "%%s\\n" "$*" >> "${RH_MU2_LOG:?}"\necho outcome=recorded\n' > "$1/automate-budget.sh"
    chmod +x "$1/automate-budget.sh"
  }
  mu2_run() { # <driver> — fix-round-pushed under LOOMWRIGHT_RUN_ID; prints the stub's call log
    export RH_MU2_LOG="$WORK/mu2.log"; : > "$RH_MU2_LOG"
    u_on 0; U_RUN_ID=automate-2026-12-05-000000; u_case fix-round-pushed; u_drive fix-round-pushed "$1"; u_off
    cat "$RH_MU2_LOG"; unset RH_MU2_LOG
  }
  mu2_c="$WORK/mut-MU2c"; mkdir -p "$mu2_c"
  _ln=(); for e in "$HERE"/*; do _ln+=("$e"); done; [ "${#_ln[@]}" -eq 0 ] || ln -s "${_ln[@]}" "$mu2_c/"
  rm -f "$mu2_c/review-heal-next-step.sh"; cp "$DRIVER" "$mu2_c/review-heal-next-step.sh"; mu2_stub "$mu2_c"
  if [ -z "$(mu2_run "$mu2_c/review-heal-next-step.sh")" ]; then
    ok "MU2 control: the driver beside a call-logging stub automate-budget.sh never calls it under LOOMWRIGHT_RUN_ID"
  else no "MU2 control: the unmutated driver called automate-budget.sh under LOOMWRIGHT_RUN_ID"; fi
  if m="$(build_mutant U2 '  [ -z "${LOOMWRIGHT_RUN_ID:-}" ] || return 0' '  :')"; then
    mu2_stub "$(dirname "$m")"
    if [ -n "$(mu2_run "$m")" ]; then ok "MU2: deleting rh_budget_record's LOOMWRIGHT_RUN_ID guard calls automate-budget.sh — U3's pin goes red"
    else no "MU2: deleting rh_budget_record's LOOMWRIGHT_RUN_ID guard went unnoticed"; fi
  else no "MU2: mutant not built"; fi
  # MS — one unguarded merge-command line appended
  if m="$(build_mutant S - "-append:$(printf '%s %s %s "$PR"' "$MP_A" "$MP_B" "$MP_C")")"; then
    if leg_s "$m" /dev/null; then no "MS: an appended merge line left S green"; else ok "MS: an appended merge line turns S red"; fi
  else no "MS: mutant not built"; fi
fi
