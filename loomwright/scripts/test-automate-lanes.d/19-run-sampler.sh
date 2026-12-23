declare -F tal_pgrep >/dev/null && [ -n "${T:-}" ] && [ -d "$T" ] || { echo "${BASH_SOURCE[0]##*/}: run via test-automate-lanes.sh, never standalone (its kills need the suite's \$T)" >&2; exit 2; }
# test-automate-lanes.d/19-run-sampler.sh — sourced by test-automate-lanes.sh (needs only 00-shared's helpers and
# the base fixture's primary $P).
#
# RS — lane-launch starts the wave's fleet sampler itself, with no coordinator pid (lanes.md §14 step 7). Run
# automate-2026-12-09-005520, 2026-12-15: a coordinator woken as a fresh session per step gave lane-sampler.sh
# run.lock's pid from 2026-12-10 and wave 7 sampled nothing. Every N > 1 spawn runs `lane-sampler.sh --run-scoped
# --parent-run-id <parent> --root <primary>` detached (the sampler keeps one per run itself); a single lane, and an
# empty LOOMWRIGHT_LANES_SAMPLER, start none. The sampler is a recording stub here, so nothing outlives the part.
echo "-- RS. lane-launch starts the run-scoped fleet sampler"
mkdir -p "$T/rs"
cat > "$T/rs/sampler.sh" <<'STUB'
#!/usr/bin/env bash
printf '%s\n' "$*" >> "$RS_LOG"
STUB
RS_LOG="$T/rs/sampler.calls"; export RS_LOG
PARENTR=automate-2026-12-15-150500; RFR="$P/.supervisor/automate/$PARENTR.md"
printf '# Automate Run: %s\n\n## Run Config\n- parallel: 3\n\n## Progress\n' "$PARENTR" > "$RFR"
run lane-create "$RFR" "$(tal_item 1)" 1 --parallel 3 >/dev/null
LR="$T/work/primary-lanes/$PARENTR/L1"
check "RS0 fixture: an N > 1 lane" "$([ -s "$LR/.supervisor/lane.json" ] && jq -r '.single_lane // false' "$LR/.supervisor/lane.json")" false
# rs_launch <sampler seam value> — one lane-launch, waited out; output in RS_OUT, rc in RS_RC
rs_launch() {
  rm -f "$RS_LOG"
  RS_OUT="$(LOOMWRIGHT_LANES_SAMPLER="$1" LOOMWRIGHT_LANE_RECHECK_S=0 bash "$S" lane-launch "$LR" --owner-command "$OWN" 2>&1)"; RS_RC=$?
  wait_gone "$LR"
  # the sampler start is detached: a launch that starts one is waited out on its call line (wait-lib), and a launch
  # that must start none gets the same bounded window before the absence is read
  [ -n "$1" ] && wait_for_cmd 3 test -s "$RS_LOG" 2>/dev/null
  return 0
}
PRIMR="$(jq -r '.primary' "$LR/.supervisor/lane.json")"
rs_launch "$T/rs/sampler.sh"
check "RS1 an N > 1 launch: launched (exit 0)" "$RS_RC:$(printf '%s' "$RS_OUT" | grep -c '^lane-launch: launched L1 ')" "0:1"
check "RS1b … and it started the sampler once, run-scoped, no --parent-pid" "$(cat "$RS_LOG" 2>/dev/null)" \
  "--run-scoped --parent-run-id $PARENTR --root $PRIMR"
check "RS1c … its output names nothing new (the launch line is unchanged)" "$(printf '%s\n' "$RS_OUT" | grep -c sampler)" 0
rs_launch ""
check "RS2 LOOMWRIGHT_LANES_SAMPLER empty ⇒ no sampler started" "$RS_RC:$([ -e "$RS_LOG" ] && echo started || echo none)" "0:none"
jq -c '. + {single_lane: true}' "$LR/.supervisor/lane.json" > "$T/rs/lane.json" && cp "$T/rs/lane.json" "$LR/.supervisor/lane.json"
rs_launch "$T/rs/sampler.sh"
check "RS3 a single lane (single_lane: true) ⇒ no sampler started" "$([ -e "$RS_LOG" ] && echo started || echo none)" none
