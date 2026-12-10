# test-automate-next-step.d/21-load-hold.sh — part of test-automate-next-step.sh (TNS_PARTS / TNS_GROUPS / its
# `pg_want 21-load-hold` line): the owner's hold under load (automate-hold.sh) on a SEQUENTIAL run — the driver's
# `hold-guard` step and the two fresh-phase boundaries. Sourced by the runner (its setup, helpers and counters); run
# directly it re-enters the runner for this part alone.
if [ "${BASH_SOURCE[0]}" = "$0" ]; then
  exec "${BASH:-bash}" "$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)/test-automate-next-step.sh" --part 21-load-hold
fi
#
# LEGS:
#   LH1  a held run with no item running ⇒ `--start pick` parks `load_hold` at `hold-guard`: no picked line, no
#        current-set, ## Status paused, the run lock released; the hold's own Run Config line is untouched
#   LH2  the running phase finishes and the next does not start: held after the Launch Pad phase spawned ⇒ its
#        report parks `load_hold` at `plan-result` with the item kept (no Supervisor spawn); the release clears
#        the hold line
#   LH3  the way back: released, the parked run reads `resume coordinator` from auto-resume's hold_released (the
#        run-lock probe clear) and nothing while still held; `--resume` then picks again
#   LH4  admission unchanged without a hold: an unheld run picks (the `hold-guard` step passes straight on)
#   LH5  held while the /autonomous RUN phase runs: its report (a PR) parks `load_hold` at `run-record` — the PR
#        recorded, `auto_review` restored, no owned drain spawned or started; RECONCILE drains it on resume
echo "-- LH. load hold: hold-guard and the fresh-phase boundaries"

LH_HOLD="$HERE/automate-hold.sh"
export LOOMWRIGHT_HOLD_NOTIFY_CMD=true
lh_hold() { bash "$LH_HOLD" hold "$CASE_RF" --by owner --reason "machine busy" --owner-command "/automate hold" >/dev/null 2>&1; }
lh_release_quiet() {   # release with a no-op way back (LH3 runs auto-resume's decide itself)
  LOOMWRIGHT_HOLD_AUTO_RESUME="$WORK/lh-ar-noop.sh" bash "$LH_HOLD" release "$CASE_RF" --owner-command "/automate release" >/dev/null 2>&1
}
printf '#!/usr/bin/env bash\nexit 0\n' > "$WORK/lh-ar-noop.sh"
lh_hold_line() { awk '/^## Run Config/{c=1;next} /^## /{c=0} c && /^- hold: /' "$CASE_RF"; }
lh_lock_free() { ! grep -q "automate:$CASE_RUN" <<<"$(NS_REAL_LOCK=1 in_case "$1" "$R_SEAMS" bash "$HERE/run-lock.sh" status 2>&1)"; }

leg_lh_pick() {
  local drv="$1" hl
  new_scratch "$FIX/reconcile-closeout-merged" || { LEG_MSG="scratch"; return 1; }
  f_claude 1
  lh_hold || { LEG_MSG="hold refused"; return 1; }
  hl="$(lh_hold_line)"
  cp "$CASE_RF" "$CASE_DIR/before.md"
  f_call "$drv" --start pick --non-interactive --session-id coord-1
  [ "$NC_RC" = 0 ] && printf '%s' "$NC_OUT" | jq -e '.do == "park" and .step == "hold-guard" and .pause_reason == "load_hold"
      and (.message | contains("hold: owner since") and contains("nothing picked") and contains("End your turn"))' >/dev/null 2>&1 \
    && p_no_new_pick "$CASE_DIR/before.md" && grep -qx '## Status: paused' "$CASE_RF" && grep -qxF -- '- pause_reason: load_hold' "$CASE_RF" \
    && [ -n "$hl" ] && [ "$(lh_hold_line)" = "$hl" ] && lh_lock_free "$drv" \
    || { LEG_MSG="exit $NC_RC '${NC_OUT:0:240}' ${NC_ERR:0:200} $(diff "$CASE_DIR/before.md" "$CASE_RF" | tr '\n' '|' | head -c 400)"; return 1; }
}

leg_lh_phase_boundary() {
  local drv="$1" sp ad b
  new_scratch "$FIX/reconcile-closeout-merged" || { LEG_MSG="scratch"; return 1; }
  f_claude 1
  printf '0\tpr view %s*\t{"headRefOid":"%s","state":"OPEN","files":[{"path":"README.md"}],"additions":1,"deletions":0,"changedFiles":1}\n' "$F_PR" "$F_SHA" >> "$CASE_GH"
  ad="$CASE_ROOT/.supervisor/automate"; b=.supervisor/jobs/pending/2026-12-10-held.md
  f_call "$drv" --start pick --non-interactive --session-id coord-1; sp="$NC_OUT"
  [ "$NC_RC" = 0 ] && f_spawn_ok "$sp" plan launch-pad || { LEG_MSG="pick ⇒ exit $NC_RC '${sp:0:200}'"; return 1; }
  # the Launch Pad phase is running when the hold lands: it finishes and reports; the Supervisor phase does not start
  lh_hold || { LEG_MSG="hold refused"; return 1; }
  mkdir -p "$CASE_ROOT/.supervisor/jobs/pending" && printf '# Brief\n\n## Task\nheld\n' > "$CASE_ROOT/$b"
  printf 'LAUNCH_PAD_RESULT:\n  schema_version: 1\n  status: saved\n  saved_brief_path: %s\n  summary: Plan Review PASS 1/3\n' "$b" > "$ad/$CASE_RUN.launch-pad-result.md"
  f_call "$drv" --owner-command "$F_OWNER" --result "$(jq -cn --arg f "$ad/$CASE_RUN.launch-pad-result.md" '{launch_pad_result_file: $f, session_id: "lp-sess-1"}')"
  [ "$NC_RC" = 0 ] && printf '%s' "$NC_OUT" | jq -e '.do == "park" and .step == "plan-result" and .pause_reason == "load_hold"
      and (.message | contains("the Supervisor phase not started"))' >/dev/null 2>&1 \
    && grep -qF -- "- item: $F_ITEM | " "$CASE_RF" && grep -qxF -- '- pause_reason: load_hold' "$CASE_RF" \
    && [ ! -e "$ad/$CASE_RUN.phase/supervisor/pid" ] && ! grep -q 'running the supervisor phase' "$CASE_RF" && lh_lock_free "$drv" \
    || { LEG_MSG="Launch Pad report while held ⇒ exit $NC_RC '${NC_OUT:0:240}' ${NC_ERR:0:200}"; return 1; }
  lh_release_quiet; [ -z "$(lh_hold_line)" ] || { LEG_MSG="release left the hold line: $(lh_hold_line)"; return 1; }
  return 0
}

leg_lh_way_back() {
  local drv="$1" out
  new_scratch "$FIX/reconcile-closeout-merged" || { LEG_MSG="scratch"; return 1; }
  f_claude 1
  lh_hold && f_call "$drv" --start pick --non-interactive --session-id coord-1
  grep -qxF -- '- pause_reason: load_hold' "$CASE_RF" || { LEG_MSG="no load_hold park: ${NC_OUT:0:200}"; return 1; }
  out="$(LOOMWRIGHT_AUTO_RESUME_RUN_LOCK="$WORK/lh-probe-clear.sh" bash "$HERE/automate-auto-resume.sh" decide "$CASE_RF" --trigger hold_released 2>&1)"
  case "$out" in "hold — run held by owner since "*) ;; *) LEG_MSG="still held: decide read '$out'"; return 1 ;; esac
  lh_release_quiet
  out="$(LOOMWRIGHT_AUTO_RESUME_RUN_LOCK="$WORK/lh-probe-clear.sh" bash "$HERE/automate-auto-resume.sh" decide "$CASE_RF" --trigger hold_released 2>&1)"
  [ "$out" = "resume coordinator — the load_hold park was released" ] || { LEG_MSG="released: decide read '$out'"; return 1; }
  out="$(LOOMWRIGHT_AUTO_RESUME_RUN_LOCK="$WORK/lh-probe-live.sh" bash "$HERE/automate-auto-resume.sh" decide "$CASE_RF" --trigger hold_released 2>&1)"
  case "$out" in "hold — another driver is live"*) ;; *) LEG_MSG="a live driver: decide read '$out'"; return 1 ;; esac
  NC_OUT="$(NS_FRESH=1 NS_REAL_LOCK=1 in_case "$drv" "$R_SEAMS" bash "$drv" --resume "$CASE_ROOT/.supervisor/automate" --run "$CASE_RUN" --non-interactive --session-id coord-2 2>"$CASE_DIR/nc.err")"; NC_RC=$?
  [ "$NC_RC" = 0 ] && grep -qE "^- [0-9TZ:-]+ picked $F_ITEM\$" "$CASE_RF" \
    || { LEG_MSG="--resume after the release ⇒ exit $NC_RC '${NC_OUT:0:240}' $(head -c 300 "$CASE_DIR/nc.err")"; return 1; }
}
printf '#!/usr/bin/env bash\necho run_lock_clear\n' > "$WORK/lh-probe-clear.sh"
printf '#!/usr/bin/env bash\necho "run_lock_held pid 4242"\n' > "$WORK/lh-probe-live.sh"

leg_lh_unheld() {
  local drv="$1"
  new_scratch "$FIX/reconcile-closeout-merged" || { LEG_MSG="scratch"; return 1; }
  f_claude 1
  f_call "$drv" --start pick --non-interactive --session-id coord-1
  [ "$NC_RC" = 0 ] && f_spawn_ok "$NC_OUT" plan launch-pad && grep -qE "^- [0-9TZ:-]+ picked $F_ITEM\$" "$CASE_RF" \
    && ! grep -q 'load_hold' "$CASE_RF" \
    || { LEG_MSG="exit $NC_RC '${NC_OUT:0:200}' ${NC_ERR:0:200}"; return 1; }
}

leg_lh_run_record() {
  local drv="$1" cfg pr=https://github.com/vikashruhilgit/loomwright/pull/542
  new_scratch "$FIX/run-config-suppress-restore" || { LEG_MSG="scratch"; return 1; }
  cfg="$CASE_ROOT/.supervisor/config.json"; printf '{"auto_review": true}\n' > "$cfg"; cp "$cfg" "$CASE_DIR/cfg.orig"
  ns_call "$drv" --start run --session-id s-run
  [ "$NC_RC" = 0 ] && printf '%s' "$NC_OUT" | jq -e '.do == "spawn" and .what == "/autonomous run"' >/dev/null 2>&1 \
    || { LEG_MSG="--start run ⇒ exit $NC_RC '${NC_OUT:0:160}' ${NC_ERR:0:160}"; return 1; }
  lh_hold || { LEG_MSG="hold refused"; return 1; }
  ns_call "$drv" --result "$R_RUN"
  [ "$NC_RC" = 0 ] && printf '%s' "$NC_OUT" | jq -e --arg pr "$pr" '.do == "park" and .step == "run-record" and .pause_reason == "load_hold"
      and (.message | contains("the drain of " + $pr + " not started"))' >/dev/null 2>&1 \
    && grep -qxF -- '- pause_reason: load_hold' "$CASE_RF" && grep -qF -- "| pr: $pr" "$CASE_RF" \
    && cmp -s "$cfg" "$CASE_DIR/cfg.orig" && ! grep -q 'owned drain started' "$CASE_RF" \
    || { LEG_MSG="RUN report while held ⇒ exit $NC_RC '${NC_OUT:0:240}' ${NC_ERR:0:200} cfg=$(jq -c . "$cfg" 2>/dev/null)"; return 1; }
}

LEG_MSG=""; if leg_lh_pick "$DRIVER"; then ok "LH1 (D70 AT2): a held run with no item running parks load_hold at hold-guard — nothing picked, paused, lock released, the hold line kept"; else no "LH1: $LEG_MSG"; fi
LEG_MSG=""; if leg_lh_phase_boundary "$DRIVER"; then ok "LH2 (D70 AT2): the running Launch Pad phase finishes; its report parks load_hold at plan-result with the item kept and no Supervisor phase started"; else no "LH2: $LEG_MSG"; fi
LEG_MSG=""; if leg_lh_way_back "$DRIVER"; then ok "LH3 (D70 AT3): held ⇒ hold_released decides nothing; released ⇒ resume coordinator (probe clear) or held (a live driver); --resume then picks"; else no "LH3: $LEG_MSG"; fi
LEG_MSG=""; if leg_lh_unheld "$DRIVER"; then ok "LH4 (D70 AT8): no hold ⇒ hold-guard passes straight on and the item is picked"; else no "LH4: $LEG_MSG"; fi
LEG_MSG=""; if leg_lh_run_record "$DRIVER"; then ok "LH5 (D70 AT2): held during the RUN phase ⇒ its PR report parks load_hold at run-record — PR recorded, auto_review restored, no owned drain"; else no "LH5: $LEG_MSG"; fi
