declare -F setup_case >/dev/null && [ -n "${WORK:-}" ] && [ -d "$WORK" ] || { echo "${BASH_SOURCE[0]##*/}: run via test-review-heal-next-step.sh, never standalone (its cases need the suite's \$WORK)" >&2; exit 2; }
# --------------------------------------------------------------------------------------
# TG — the test-integrity guard at `start` (GUARD in the driver header): test_guard_unarmed
# --------------------------------------------------------------------------------------
echo "TG: the test-integrity guard (guard-arm.sh arm review-heal at start)"
TG_LINE='guard_arm_failed: no session id'       # guard-arm.sh's own line for an arm with no session id
TG_SID='0f1e2d3c-aaaa-4bbb-8ccc-0123456789ab'    # a well-formed session id for the real arm's success case
TG_PHASE="$WORK/tg-phase"                         # any non-empty LOOMWRIGHT_PHASE_DIR: an unattended phase session
# tg_case <driver> <guard: fail|real> [--start drain args…] — converged-ready in a fresh sandbox, ONE `--start drain`
# call. `fail` = a stand-in that logs its argv to $C/guard.log, prints TG_LINE and exits 3; `real` = guard-arm.sh
# itself (empty RH_GUARD_CMD), its project dir the sandbox root, its session id TG_CASE_SID (the host's session-id
# setting, SID_VAR — named once in the suite; restored after the call). DRV_PHASE_DIR comes from the caller.
tg_case() {
  local d="$1" g="$2"; shift 2
  setup_case "$FIX/converged-ready" || return 1
  printf '#!/usr/bin/env bash\nprintf "%%s\\n" "$*" >> "%s/guard.log"\nprintf "%%s\\n" "%s" >&2\nexit 3\n' "$C" "$TG_LINE" > "$C_BIN/guardfail"
  chmod +x "$C_BIN/guardfail"; : > "$C/guard.log"
  if [ "$g" = fail ]; then DRV_GUARD_CMD="$C_BIN/guardfail" drv "$d" --start drain "$@"
  else
    local had=0 old=""; [ -z "${!SID_VAR+x}" ] || { had=1; old="${!SID_VAR}"; }
    export "$SID_VAR=${TG_CASE_SID-}"
    CLAUDE_PROJECT_DIR="$C_ROOT" DRV_GUARD_CMD="" drv "$d" --start drain "$@"
    if [ "$had" = 1 ]; then export "$SID_VAR=$old"; else unset "$SID_VAR"; fi
  fi
}
tg_sidecar() { jq -r --arg k "$1" '.[$k] // empty' "$C_ROOT"/.supervisor/review-heal/*.next-step.json 2>/dev/null; }
tg_block() { cat "$C_ROOT"/.supervisor/review-heal/*.review-heal-result.md 2>/dev/null; }
tg_norm() { printf '%s' "$OUT" | norm_text "$(cd "$(dirname "$1")" && pwd)"; }
# tg_refused [<guard.log want>] — 0 when the last call ended ESCALATED test_guard_unarmed before any round; TG_WHY otherwise
tg_refused() {
  local b; b="$(tg_block)"; TG_WHY=""
  [ "$RCV" = 0 ] || TG_WHY="$TG_WHY rc=$RCV"
  [ "$(jq -r '.do' <<<"$OUT" 2>/dev/null)" = done ] || TG_WHY="$TG_WHY do=$(jq -r '.do // "none"' <<<"$OUT" 2>/dev/null)"
  [ "$(jq -r '.decision' <<<"$OUT" 2>/dev/null)" = ESCALATED ] || TG_WHY="$TG_WHY decision"
  [ "$(jq -r '.termination_reason' <<<"$OUT" 2>/dev/null)" = null ] || TG_WHY="$TG_WHY termination_reason"
  case "$(jq -r '.message' <<<"$OUT" 2>/dev/null)" in "test_guard_unarmed: $TG_LINE — "*) ;; *) TG_WHY="$TG_WHY message" ;; esac
  grep -qx '  escalation_cause: other' <<<"$b" && grep -qx '  remaining_issues: 0' <<<"$b" && grep -qx '  rounds: 0' <<<"$b" \
    && grep -qx '  postmortem_dispatched: false' <<<"$b" || TG_WHY="$TG_WHY block"
  grep -qxF 'review-heal drain ESCALATED (test_guard_unarmed)' "$C/comments.log" \
    && grep -q "^test_guard_unarmed: $TG_LINE — " "$C/comments.log" || TG_WHY="$TG_WHY comment"
  grep -qxF "notify ESCALATED $PR ESCALATED — $PR (test_guard_unarmed)" "$C/side.log" || TG_WHY="$TG_WHY notify"
  ! grep -q '^postmortem' "$C/side.log" || TG_WHY="$TG_WHY postmortem"
  [ "$(tg_sidecar guard_armed)" = "failed: $TG_LINE" ] || TG_WHY="$TG_WHY sidecar"
  [ -z "${1:-}" ] || [ "$(cat "$C/guard.log")" = "$1" ] || TG_WHY="$TG_WHY guard.log='$(cat "$C/guard.log")'"
  [ -z "$TG_WHY" ]
}
# tg_proceeds <baseline> — 0 when the last call printed the same validate spawn as the baseline run
tg_proceeds() { [ "$RCV" = 0 ] && [ "$(jq -r '.what' <<<"$OUT" 2>/dev/null)" = "validate findings" ] && [ "$(tg_norm "$DRIVER")" = "$1" ]; }

# the baseline: the stubbed arm succeeds (as in every other leg) — the instruction the guard cases compare to
setup_case "$FIX/converged-ready"; drv "$DRIVER" --start drain
TG_BASE="$(tg_norm "$DRIVER")"
[ "$(jq -r '.what' <<<"$OUT" 2>/dev/null)" = "validate findings" ] && [ "$(tg_sidecar guard_armed)" = ok ] \
  && ok "TG: a succeeding arm ⇒ the validate spawn, sidecar guard_armed: ok" || no "TG: baseline ⇒ rc $RCV $(jq -c '{do,what}' <<<"$OUT" 2>/dev/null) guard_armed '$(tg_sidecar guard_armed)'"

# AC5: unattended + a failed arm ⇒ the arm ran, then ESCALATED test_guard_unarmed before any spawn
DRV_PHASE_DIR="$TG_PHASE" tg_case "$DRIVER" fail
tg_refused 'arm review-heal' && ok "TG: unattended + a failed arm ⇒ guard-arm.sh arm review-heal ran, done ESCALATED test_guard_unarmed (cause other, 0 remaining, no round, no postmortem; message, comment and notification name it)" \
  || no "TG: unattended + a failed arm ⇒$TG_WHY"
sc="$(bash "$HERE/automate-helpers.sh" sidecar-check "$(ls "$C_ROOT"/.supervisor/review-heal/*.review-heal-result.md 2>/dev/null | head -n 1)" 2>/dev/null)"
case "$sc" in ok*) ok "TG: the test_guard_unarmed block passes sidecar-check (no new key)" ;; *) no "TG: test_guard_unarmed block sidecar-check: $sc" ;; esac
# the real guard-arm.sh with no session id: the same refusal, its own stderr line as the reason
TG_CASE_SID="" DRV_PHASE_DIR="$TG_PHASE" tg_case "$DRIVER" real
tg_refused && ok "TG: unattended + the real guard-arm.sh with no session id ⇒ ESCALATED test_guard_unarmed: $TG_LINE" \
  || no "TG: unattended + real guard-arm.sh, no session id ⇒$TG_WHY"
# in scope of the PR claim: the refusal releases the claim the run took, once
setup_case "$FIX/converged-ready"; : > "$C/claim.tsv"
printf '#!/usr/bin/env bash\nprintf "%%s\\n" "%s" >&2\nexit 3\n' "$TG_LINE" > "$C_BIN/guardfail"; chmod +x "$C_BIN/guardfail"
DRV_GUARD_CMD="$C_BIN/guardfail" DRV_PHASE_DIR="$TG_PHASE" DRV_CLAIM_HOLDER=loomwright@test/tg drv "$DRIVER" --start drain
[ "$(jq -r '.decision' <<<"$OUT" 2>/dev/null)" = ESCALATED ] && [ "$(grep -cE '	take( |$)' "$C/claim.log")" = 1 ] \
  && [ "$(grep -cE '	release( |$)' "$C/claim.log")" = 1 ] && grep -qx '  claim: held' <<<"$(tg_block)" \
  && ok "TG: in claim scope the refusal releases the claim it took, once" \
  || no "TG: claim scope ⇒ $(jq -c '{decision,message}' <<<"$OUT" 2>/dev/null) take/release $(grep -cE '	take( |$)' "$C/claim.log")/$(grep -cE '	release( |$)' "$C/claim.log")"
# AC10: the gate-config opt-out is not an override for this gate
LOOMWRIGHT_ALLOW_GATE_CONFIG_EDITS=1 DRV_PHASE_DIR="$TG_PHASE" tg_case "$DRIVER" fail
tg_refused 'arm review-heal' && ok "TG: LOOMWRIGHT_ALLOW_GATE_CONFIG_EDITS=1 never satisfies the gate (still test_guard_unarmed)" \
  || no "TG: LOOMWRIGHT_ALLOW_GATE_CONFIG_EDITS=1 ⇒$TG_WHY"

# host mode with an unsafe gate root: the arm fails, but the reading is the Supervisor driver's not_applicable
# (the guard denies on that dir) ⇒ an unattended drain goes on, as the Supervisor's INIT and Phase 3 do
TG_NA_TMP="$WORK/tg-na-tmp"; mkdir -p "$TG_NA_TMP/loomwright-host-$(id -u 2>/dev/null || echo 0)" && chmod 777 "$TG_NA_TMP/loomwright-host-$(id -u 2>/dev/null || echo 0)"
tg_na() { # <driver> — 0 when the unattended host-mode not_applicable case went on to the validate spawn
  DRV_HOST_MODE=1 DRV_TMPDIR="$TG_NA_TMP" DRV_PHASE_DIR="$TG_PHASE" tg_case "$1" fail
  [ "$RCV" = 0 ] && [ "$(jq -r '.what' <<<"$OUT" 2>/dev/null)" = "validate findings" ] && [ "$(tg_sidecar guard_armed)" = "failed: $TG_LINE" ] \
    && grep -qF "(not_applicable), so the drain goes on" <<<"$ERR"
}
tg_na "$DRIVER" && ok "TG: unattended + a failed arm in host mode with an unsafe gate root ⇒ not_applicable ⇒ the validate spawn (no refusal), one stderr line" \
  || no "TG: host-mode not_applicable ⇒ rc $RCV $(jq -c '{do,what,decision,message}' <<<"$OUT" 2>/dev/null) err '${ERR:0:200}'"

# AC6: attended + a failed arm ⇒ the drain goes on, the failure recorded (sidecar + one stderr line)
tg_case "$DRIVER" fail
tg_proceeds "$TG_BASE" && [ "$(tg_sidecar guard_armed)" = "failed: $TG_LINE" ] && [ -z "$(tg_sidecar guard_decision)" ] \
  && grep -qF "review-heal-next-step: guard_armed: failed: $TG_LINE — an attended drain" <<<"$ERR" \
  && ok "TG: attended + a failed arm ⇒ the same validate spawn, sidecar guard_armed: failed: …, one stderr line" \
  || no "TG: attended + a failed arm ⇒ rc $RCV $(jq -c '{do,what,decision}' <<<"$OUT" 2>/dev/null) guard_armed '$(tg_sidecar guard_armed)' err '${ERR:0:160}'"
# AC6: the real guard-arm.sh with a session id arms (the marker in the project dir) and changes no instruction
TG_CASE_SID="$TG_SID" DRV_PHASE_DIR="$TG_PHASE" tg_case "$DRIVER" real
tg_proceeds "$TG_BASE" && [ "$(tg_sidecar guard_armed)" = ok ] && [ -f "$C_ROOT/.supervisor/guard/$TG_SID.json" ] \
  && ok "TG: unattended + the real guard-arm.sh arming ⇒ the marker written, the same validate spawn, sidecar guard_armed: ok" \
  || no "TG: unattended + real arm ⇒ rc $RCV $(jq -c '{do,what,decision,message}' <<<"$OUT" 2>/dev/null) guard_armed '$(tg_sidecar guard_armed)' marker $([ -f "$C_ROOT/.supervisor/guard/$TG_SID.json" ] && echo y || echo n)"

# AC8: --skip-test-guard is the one way past it; the sidecar keeps the failure reason beside the skip record
DRV_PHASE_DIR="$TG_PHASE" tg_case "$DRIVER" fail --skip-test-guard
tg_proceeds "$TG_BASE" && [ "$(tg_sidecar guard_armed)" = "failed: $TG_LINE" ] && [ "$(tg_sidecar guard_decision)" = skipped_by_flag ] \
  && [ "$(tg_sidecar flag_skip_test_guard)" = 1 ] && grep -qF "guard_armed: skipped_by_flag (failed: $TG_LINE)" <<<"$ERR" \
  && ok "TG: unattended + a failed arm + --skip-test-guard ⇒ the drain goes on, guard_decision: skipped_by_flag beside guard_armed: failed: …" \
  || no "TG: --skip-test-guard ⇒ rc $RCV $(jq -c '{do,what,decision}' <<<"$OUT" 2>/dev/null) armed '$(tg_sidecar guard_armed)' decision '$(tg_sidecar guard_decision)'"
setup_case "$FIX/converged-ready"; drv "$DRIVER" --skip-test-guard
[ "$RCV" = 2 ] && [ -z "$OUT" ] && grep -qF 'drain flags are taken by --start drain only' <<<"$ERR" && [ ! -e "$C_ROOT/.supervisor" ] \
  && ok "TG: --skip-test-guard without --start drain ⇒ exit 2, nothing written" || no "TG: --skip-test-guard alone ⇒ rc $RCV '${ERR:0:100}'"

# mutation controls (build_mutant: 15-mutants.sh, the part before this one in the same pool group)
if [ "${RH_SKIP_MUTANTS:-0}" != 1 ] && [ -z "${RH_CASES:-}" ]; then
  if ! declare -F build_mutant >/dev/null; then no "TG mutation controls: build_mutant is not defined (15-mutants.sh must run first)"
  else
    if m="$(build_mutant TG1 '  rh_guard_start' '  :')"; then
      DRV_PHASE_DIR="$TG_PHASE" tg_case "$m" fail
      if tg_refused 'arm review-heal'; then no "MTG1: deleting the arm call from rh_start left the refusal green"
      else ok "MTG1: deleting the arm call from rh_start turns the unattended refusal red"; fi
    else no "MTG1: mutant not built"; fi
    if m="$(build_mutant TG2 '[ "$(st flag_skip_test_guard)" = 1 ]' 'false')"; then
      DRV_PHASE_DIR="$TG_PHASE" tg_case "$m" fail --skip-test-guard
      if [ "$RCV" = 0 ] && [ "$(jq -r '.what' <<<"$OUT" 2>/dev/null)" = "validate findings" ]; then no "MTG2: ignoring --skip-test-guard left the override green"
      else ok "MTG2: ignoring the persisted --skip-test-guard turns the override case red"; fi
    else no "MTG2: mutant not built"; fi
    if m="$(build_mutant TG4 '  if rh_guard_not_applicable; then' '  if false; then')"; then
      if tg_na "$m"; then no "MTG4: dropping the not_applicable reading left the host-mode case green"
      else ok "MTG4: deciding on the arm's exit code alone turns the host-mode not_applicable case red"; fi
    else no "MTG4: mutant not built"; fi
    if m="$(build_mutant TG3 'if [ -n "${LOOMWRIGHT_PHASE_DIR:-}" ]; then' 'if true; then')"; then
      tg_case "$m" fail
      if [ "$RCV" = 0 ] && [ "$(jq -r '.what' <<<"$OUT" 2>/dev/null)" = "validate findings" ]; then no "MTG3: dropping the LOOMWRIGHT_PHASE_DIR test left the attended case green"
      else ok "MTG3: dropping the LOOMWRIGHT_PHASE_DIR test turns the attended case red"; fi
    else no "MTG3: mutant not built"; fi
  fi
fi
