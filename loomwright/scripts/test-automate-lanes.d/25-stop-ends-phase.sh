declare -F tal_pgrep >/dev/null && [ -n "${T:-}" ] && [ -d "$T" ] || { echo "${BASH_SOURCE[0]##*/}: run via test-automate-lanes.sh, never standalone (its kills need the suite's \$T)" >&2; exit 2; }
# test-automate-lanes.d/25-stop-ends-phase.sh — sourced by test-automate-lanes.sh (its own parent run and lanes;
# needs only 00-shared's helpers).
#
# PE — stopping a lane ends its phase session too. Run automate-2026-12-17-202218 L35 (2026-12-25): the owner
# stopped the lane, its driver ended, and the detached launch-pad session `phase-launch` had started ran on for
# three minutes, spending on a lane that read `died`, until it was ended by hand.
echo "-- PE. a stopped lane's phase session ends with it (the L35 shape)"
PEPAR=automate-2026-12-25-074612; PERF="$P/.supervisor/automate/$PEPAR.md"; PELR="$T/work/primary-lanes/$PEPAR"
PETAB="$P/.supervisor/automate/$PEPAR.lanes"
printf '# Automate Run: %s\n\n## Progress\n' "$PEPAR" > "$PERF"
pe_col() { awk -F'\t' -v l="$1" -v c="$2" '$1 == l { print $c }' "$PETAB"; }
pe_live() { kill -0 "$1" 2>/dev/null && echo alive || echo dead; }
pe_kid() { ps -A -o pid=,ppid=,command= | awk -v p="$1" '$2 == p && /claude/ && !/_lane-run/ { print $1; exit }'; }
# pe_phase <n> <phase> — a phase session of lane <n>: sets PEPH (its wrapper's pid) and PEPHK (its `claude`)
pe_phase() {
  local rf="$PELR/L$1/.supervisor/automate/$PEPAR-L$1.md"
  [ -f "$rf" ] || printf '# Automate Run: %s-L%s\n\n## Progress\n' "$PEPAR" "$1" > "$rf"
  STUB_MODE=sleep run phase-launch "$rf" "$2" --owner-command "$OWN" --coordinator-session sess-pe -- "/loomwright:$2 x" >/dev/null
  PEPH="$(cut -f1 "${rf%.md}.phase/$2/pid" 2>/dev/null)"; PEPHK="$(pe_kid "$PEPH")"
}
# pe_lane <n> <phase> — a live lane whose driver has a live phase session: also PEL, PEP (the lane wrapper), PEPK
pe_lane() {
  run lane-create "$PERF" "$(tal_item "$1")" "$1" --parallel 9 >/dev/null; PEL="$PELR/L$1"
  STUB_MODE=sleep LOOMWRIGHT_LANE_RECHECK_S=0 run lane-launch "$PEL" --owner-command "$OWN" >/dev/null
  PEP="$(pe_col "L$1" 5)"; PEPK="$(pe_kid "$PEP")"
  pe_phase "$1" "$2"
}
pe_all() { echo "$(pe_live "$PEP"):$(pe_live "$PEPK"):$(pe_live "$PEPH"):$(pe_live "$PEPHK")"; }
pe_unpushed() { git -C "$PEL" checkout -q -b "feature/pe$1"; echo y > "$PEL/reqs/pe.md"; git -C "$PEL" add reqs/pe.md; git -C "$PEL" commit -qm "pe$1"; }

# PE1: --stop that goes on to remove the lane ends the driver and the phase session, and says so
pe_lane 1 supervisor
check "PE1 fixture: driver, phase wrapper and both sessions run" "$(pe_all)" "alive:alive:alive:alive"
out="$(run lane-remove "$PEL")"; check "PE1a without --stop nothing is signalled" "$?:$(pe_all)" "1:alive:alive:alive:alive"
out="$(run lane-remove "$PEL" --stop)"; rc=$?
check "PE1b --stop removes the lane" "$rc:$([ -d "$PEL" ] && echo kept || echo removed)" "0:removed"
check "PE1c … and leaves no process of it" "$(pe_all)" "dead:dead:dead:dead"
has "PE1d the phase stop is reported" "$out" "lane-remove: ended phase session supervisor (pid $PEPH)"

# PE2: a refused --stop on a RUNNING lane still touches nothing; then a TERM to the lane wrapper alone (the only stop
# such a lane has) ends the driver first and its phase session after it, and the lane keeps its work
pe_lane 2 launch-pad; pe_unpushed 2
out="$(run lane-remove "$PEL" --stop)"; rc=$?
has "PE2 --stop refused for the unpushed commit" "$rc:$out" "1:lane-remove: refused — L2 — branch feature/pe2 has 1 commit(s) not on origin"
check "PE2a … with the driver and its phase untouched" "$(pe_all)" "alive:alive:alive:alive"
kill -TERM "$PEP"; wait_for_pid_gone "$PEP" 20
check "PE2b TERM to the lane wrapper alone ends the phase session too" "$(pe_all)" "dead:dead:dead:dead"
check "PE2c the unpushed commit, the lane and the phase's log are kept" \
  "$(git -C "$PEL" rev-list --count feature/pe2 --not --remotes=origin):$([ -s "$PEL/.supervisor/automate/$PEPAR-L2.phase/launch-pad/stream.log" ] && echo log)" "1:log"
has "PE2d the lane's death marker is written" "$(cat "$PELR/L2.died" 2>/dev/null)" "died_at"
# a second stop (Studio ends the phases itself after the wrapper) is harmless
kill -TERM "$PEPH" 2>/dev/null; out="$(run lane-remove "$PEL" --stop)"
has "PE2e a second --stop refuses for the same reason and stops nothing" "$out" "refused — L2 — branch feature/pe2"
hasnt "PE2f … nothing left to stop" "$out" "lane-remove: stopped"
# continuable: the lane relaunches, and the stopped phase can be launched again
STUB_MODE=sleep LOOMWRIGHT_LANE_RECHECK_S=0 run lane-launch "$PEL" --owner-command "$OWN" --resume-run "$PEPAR-L2" >/dev/null
PEP="$(pe_col L2 5)"; PEPK="$(pe_kid "$PEP")"; pe_phase 2 launch-pad
check "PE2g the stopped lane is continued, its phase relaunched" "$(pe_all)" "alive:alive:alive:alive"

# PE3: a driver that was not stopped but died leaves its phase running (a resume picks it up); only --stop ends it,
# also when the removal is then refused (the lane is stopped already), and a plain lane-remove refuses to delete under it
kill -KILL "$PEP" "$PEPK"; wait_for_pid_gone "$PEP" 10
check "PE3 a killed driver leaves its phase session running" "$(pe_all)" "dead:dead:alive:alive"
out="$(run lane-remove "$PEL")"; rc=$?
check "PE3a lane-remove without --stop refuses, naming the phase" "$rc:$out" "1:lane-remove: refused — L2 — live phase session (launch-pad, pid $PEPH); use --stop"
out="$(run lane-remove "$PEL" --stop)"; rc=$?
check "PE3b --stop ends the orphan phase, then refuses for the unpushed commit" "$rc:$(pe_all)" "1:dead:dead:dead:dead"
has "PE3c … both said" "$out" "lane-remove: ended phase session launch-pad (pid $PEPH)
lane-remove: refused — L2 — branch feature/pe2 has 1 commit(s) not on origin"

# PE4: the proof. A recorded pid that is another process (recycled) is never signalled, by either path
pe_lane 3 drain
sleep 300 & PESL=$!; BG_PIDS="$BG_PIDS $PESL"
mkdir -p "$PEL/.supervisor/automate/$PEPAR-L3.phase/supervisor"
printf '%s\t%s\n' "$PESL" "$(ps -o lstart= -p "$PESL" | sed 's/^ *//; s/ *$//')" > "$PEL/.supervisor/automate/$PEPAR-L3.phase/supervisor/pid"
# … nor is another lane's phase session
PEOLD="$PEL $PEP $PEPK $PEPH $PEPHK"; pe_lane 4 supervisor; PEO="$PEPH"; read -r PEL PEP PEPK PEPH PEPHK <<<"$PEOLD"
out="$(run lane-remove "$PEL" --stop)"; rc=$?
check "PE4 the lane and its proven phase end" "$rc:$(pe_all)" "0:dead:dead:dead:dead"
check "PE4a a recorded pid that runs something else is left alone" "$(pe_live "$PESL")" alive
check "PE4b another lane's phase session is left alone" "$(pe_live "$PEO")" alive

# PE5: a session that ignores TERM. Past the grace the SESSION is KILLed, not only its wrapper (a KILLed wrapper
# passes nothing on, so its session would run on with nothing left to name it)
cat > "$T/pe-deaf" <<'DEAF'
#!/usr/bin/env bash
[ "${1:-}" = --help ] && { echo "--permission-prompt-tool --allowedTools --disallowedTools --plugin-dir"; exit 0; }
trap : TERM
echo '{"type":"system","subtype":"init","session_id":"sess-deaf"}'
while [ -e "$STUB_HOLD" ] && [ "$SECONDS" -lt 600 ]; do sleep 1; done
DEAF
mkdir -p "$T/pe-bin"; cp "$T/pe-deaf" "$T/pe-bin/claude"; chmod +x "$T/pe-bin/claude"
PEPATH="$PATH"; PATH="$T/pe-bin:$PATH"; pe_lane 5 supervisor; PATH="$PEPATH"
check "PE5 fixture: a driver and a phase that ignore TERM" "$(pe_all)" "alive:alive:alive:alive"
out="$(LOOMWRIGHT_LANES_STOP_GRACE_S=1 run lane-remove "$PEL" --stop)"; rc=$?
check "PE5a past the grace both sessions are KILLed and the lane removed" "$rc:$(pe_all)" "0:dead:dead:dead:dead"

# pe_orphan <n> <phase> — a lane whose driver died (not stopped) while its phase runs on
pe_orphan() { pe_lane "$1" "$2"; kill -KILL "$PEP" "$PEPK"; wait_for_pid_gone "$PEP" 10; }
# pe_hold <lock name> <seconds|file> [<cmd>] — another process holds that lock (that long, or until the file is gone),
# runs <cmd>, lets go; returns once it is held
pe_hold() {
  bash -c '. "$1"; _lt_lock "$2" || exit 1; case "$3" in */*) while [ -e "$3" ] && [ "$SECONDS" -lt 300 ]; do sleep 0.1; done ;; *) sleep "$3" ;; esac; eval "$4"; _lt_unlock "$2"' _ "$S" "$1" "$2" "${3:-:}" >/dev/null 2>&1 & PEH=$!; BG_PIDS="$BG_PIDS $PEH"
  wait_for_cmd 10 test -s "$1.lock/holder"
}

# PE7: a resume that waits on the lane's launch lock while --stop ends the phase never starts in the lane being deleted
cat > "$T/pe-slow-meta" <<'SLOW'
#!/usr/bin/env bash
[ "$1" != status ] || { [ ! -e "$PE_SLOW" ] || sleep 2; echo in_sync; }
SLOW
export PE_SLOW="$T/pe-slow-on"
PATH="$T/pe-bin:$PATH"; pe_orphan 7 supervisor; PATH="$PEPATH"; : > "$PE_SLOW"
( LOOMWRIGHT_LANES_META_SYNC="$T/pe-slow-meta" LOOMWRIGHT_LANES_STOP_GRACE_S=1 run lane-remove "$PEL" --stop > "$T/pe7.out" ) & PER=$!
wait_for_cmd 10 test -s "$PETAB.L7.launch.lock/holder"
n0="$(claude_calls)"; out="$(run lane-launch "$PEL" --owner-command "$OWN" --resume-run "$PEPAR-L7")"; rc=$?
wait "$PER"; rm -f "$PE_SLOW"
has "PE7 the lane is removed" "$(cat "$T/pe7.out")" "lane-remove: removed L7"
check "PE7a the resume that waited is refused, no session started" "$rc:$(claude_calls):$(tal_pgrep "$PEL" "_lane-run " " " | grep -c . | tr -d ' ')" "1:$n0:0"
has "PE7b … saying the lane was removed" "$out" "refused — L7 — the lane was removed while this call waited"

# PE8: a phase that runs but whose recorded start time does not match (another language or time zone) is not proven:
# never signalled, and the lane is never deleted under it
pe_orphan 8 supervisor; PEF="$PEL/.supervisor/automate/$PEPAR-L8.phase/supervisor/pid"; cp "$PEF" "$T/pe8.pid"
printf '%s\tFri 25 Dec 01:02:03 2026\n' "$PEPH" > "$PEF"
has "PE8 plain lane-remove refuses" "$(run lane-remove "$PEL")" "refused — L8 — live phase session (supervisor, pid $PEPH)"
has "PE8a --stop refuses too" "$(run lane-remove "$PEL" --stop)" "unproven phase session (supervisor, pid $PEPH), still running and not signalled"
check "PE8b … the phase was not signalled, the lane is kept" "$(pe_all):$([ -d "$PEL" ] && echo kept)" "dead:dead:alive:alive:kept"
cp "$T/pe8.pid" "$PEF"
# PE8c: a busy launch lock refuses with nothing signalled
: > "$T/pe-held"; pe_hold "$PETAB.L8.launch" "$T/pe-held"
has "PE8c launch lock busy ⇒ refused" "$(LOOMWRIGHT_LANES_LOCK_WAIT_S=1 run lane-remove "$PEL" --stop)" "refused — L8 — live launch lock — launch lock busy"
check "PE8d … nothing signalled" "$(pe_all)" "dead:dead:alive:alive"
rm -f "$T/pe-held"; wait "$PEH" 2>/dev/null
# PE8e: lane-scope-decide defer deletes the clone too: refused while the phase runs
printf '# Automate Run: %s-L8\n\n## Status: paused\n\n## Current\n- item: %s | status: no_pr_stop | pr: null | branch: null\n- pause_reason: no_pr_stop\n\n## Progress\n' "$PEPAR" "$(tal_item 8)" > "$PEL/.supervisor/automate/$PEPAR-L8.md"
out="$(run lane-scope-decide "$PEL" defer --owner-command "$OWN")"
has "PE8e lane-scope-decide defer refuses under a live phase" "$out" "live phase session (supervisor)"
check "PE8f … the lane is kept" "$([ -d "$PEL" ] && echo kept)" kept
: > "$T/pe-held"; pe_hold "$PETAB.L8.launch" "$T/pe-held"
has "PE8g … and while a launch holds the lane's lock" "$(LOOMWRIGHT_LANES_LOCK_WAIT_S=1 run lane-scope-decide "$PEL" defer --owner-command "$OWN")" "refused — L8 — launch lock busy"
rm -f "$T/pe-held"; wait "$PEH" 2>/dev/null
run lane-remove "$PEL" --stop >/dev/null; kill -TERM "$PEPH" 2>/dev/null

# PE9: a phase-launch still holding its lock when the driver ends: its process, recorded only then, is ended too
pe_lane 9 launch-pad; PEF="$PEL/.supervisor/automate/$PEPAR-L9.phase/launch-pad"
mv "$PEF/pid" "$PEF/pid.later"; pe_hold "$PEF/launch" 2 "mv '$PEF/pid.later' '$PEF/pid'"
kill -TERM "$PEP"; wait_for_pid_gone "$PEP" 20
check "PE9 the phase a launch in flight recorded late is ended" "$(pe_all)" "dead:dead:dead:dead"

# PE11: a removal that waited for the launch lock reads its refusals again: what the holder did meanwhile counts
run lane-create "$PERF" "$(tal_item 11)" 11 --parallel 9 >/dev/null; PEL="$PELR/L11"
pe_hold "$PETAB.L11.launch" 2 "cd '$PEL' && git checkout -q -b feature/pe11 && git commit -q --allow-empty -m pe11"
out="$(run lane-remove "$PEL")"; rc=$?; wait "$PEH" 2>/dev/null
check "PE11 a commit made while lane-remove waited for the lock refuses it" "$rc:$out" "1:lane-remove: refused — L11 — branch feature/pe11 has 1 commit(s) not on origin"
check "PE11a … the commit is kept, the lock let go" "$(git -C "$PEL" log -1 --format=%s feature/pe11 2>/dev/null):$([ -e "$PETAB.L11.launch.lock" ] && echo held || echo free)" "pe11:free"

# PE11b: so does lane-scope-decide defer
run lane-create "$PERF" "$(tal_item 13)" 13 --parallel 9 >/dev/null; PEL="$PELR/L13"
printf '# Automate Run: %s-L13\n\n## Status: paused\n\n## Current\n- item: %s | status: no_pr_stop | pr: null | branch: null\n- pause_reason: no_pr_stop\n\n## Progress\n' "$PEPAR" "$(tal_item 13)" > "$PEL/.supervisor/automate/$PEPAR-L13.md"
pe_hold "$PETAB.L13.launch" 2 "cd '$PEL' && git checkout -q -b feature/pe13 && git commit -q --allow-empty -m pe13"
out="$(run lane-scope-decide "$PEL" defer --owner-command "$OWN")"; wait "$PEH" 2>/dev/null
has "PE11b a commit made while defer waited for the lock refuses it" "$out" "refused — L13 — branch feature/pe13: 1 commit(s) not on origin"
check "PE11c … the lane is kept" "$([ -d "$PEL" ] && echo kept)" kept
# PE11d: and --stop on a lane where only its merge watcher runs
run lane-create "$PERF" "$(tal_item 14)" 14 --parallel 9 >/dev/null; PEL="$PELR/L14"
bash -c 'exec -a "automate-merge-watch pe14-pr" sleep 300' & PEW=$!; BG_PIDS="$BG_PIDS $PEW"
printf 'pid\t%s\npr_url\tpe14-pr\n' "$PEW" > "$PEL/.supervisor/automate/pe.merge-watch"
pe_hold "$PETAB.L14.launch" 3 "cd '$PEL' && git checkout -q -b feature/pe14 && git commit -q --allow-empty -m pe14"
out="$(run lane-remove "$PEL" --stop)"; wait "$PEH" 2>/dev/null
has "PE11d a commit made while --stop waited for the lock refuses it" "$out" "refused — L14 — branch feature/pe14 has 1 commit(s) not on origin"
check "PE11e … the lane is kept" "$([ -d "$PEL" ] && echo kept)" kept
# PE11f: and a driver recorded meanwhile
run lane-create "$PERF" "$(tal_item 15)" 15 --parallel 9 >/dev/null; PEL="$PELR/L15"
STUB_MODE=sleep LOOMWRIGHT_LANE_RECHECK_S=0 run lane-launch "$PEL" --owner-command "$OWN" >/dev/null; PEP="$(pe_col L15 5)"
awk -F'\t' -v OFS='\t' '$1 == "L15" { $5 = "-" } { print }' "$PETAB" > "$PETAB.t" && mv "$PETAB.t" "$PETAB"
pe_hold "$PETAB.L15.launch" 4 "_lt_set '$PETAB' L15 5 $PEP"
out="$(run lane-remove "$PEL")"; wait "$PEH" 2>/dev/null
has "PE11f a driver recorded while lane-remove waited for the lock refuses it" "$out" "refused — L15 — live lane process (pid $PEP) started meanwhile; use --stop"
check "PE11g … driver and lane are kept" "$(pe_live "$PEP"):$([ -d "$PEL" ] && echo kept)" "alive:kept"
# PE11h: … also one whose recorded start time reads differently
PEST="$(pe_col L15 6)"
awk -F'\t' -v OFS='\t' '$1 == "L15" { $5 = "-"; $6 = "Fri 25 Dec 01:02:03 2026" } { print }' "$PETAB" > "$PETAB.t" && mv "$PETAB.t" "$PETAB"
pe_hold "$PETAB.L15.launch" 4 "_lt_set '$PETAB' L15 5 $PEP"
out="$(run lane-remove "$PEL")"; wait "$PEH" 2>/dev/null
has "PE11h an unproven driver recorded while lane-remove waited for the lock refuses it" "$out" "refused — L15 — unproven lane process (pid $PEP) started meanwhile, still running and not signalled"
check "PE11i … driver and lane are kept" "$(pe_live "$PEP"):$([ -d "$PEL" ] && echo kept)" "alive:kept"
awk -F'\t' -v OFS='\t' -v s="$PEST" '$1 == "L15" { $6 = s } { print }' "$PETAB" > "$PETAB.t" && mv "$PETAB.t" "$PETAB"
run lane-remove "$PEL" --stop >/dev/null
check "PE11j proven again, --stop ends it" "$(pe_live "$PEP"):$([ -d "$PEL" ] && echo kept || echo removed)" "dead:removed"

# PE12: a running driver whose recorded start time reads differently is not proven: not signalled, lane not deleted
pe_lane 12 supervisor; PEST="$(pe_col L12 6)"
pe_start() { awk -F'\t' -v OFS='\t' -v s="$1" '$1 == "L12" { $6 = s } { print }' "$PETAB" > "$PETAB.t" && mv "$PETAB.t" "$PETAB"; }
pe_start "Fri 25 Dec 01:02:03 2026"
has "PE12 plain lane-remove refuses" "$(run lane-remove "$PEL")" "refused — L12 — unproven lane process (pid $PEP), still running and not signalled"
has "PE12a --stop refuses too" "$(run lane-remove "$PEL" --stop)" "refused — L12 — unproven lane process (pid $PEP), still running and not signalled"
check "PE12b … nothing was signalled, the lane is kept" "$(pe_all):$([ -d "$PEL" ] && echo kept)" "alive:alive:alive:alive:kept"
pe_start "$PEST"; out="$(run lane-remove "$PEL" --stop)"
check "PE12c proven again, --stop ends it all" "$(pe_all):$([ -d "$PEL" ] && echo kept || echo removed)" "dead:dead:dead:dead:removed"

# PE6 mutations: without the wrapper's own sweep a TERM leaves the phase running (the L35 bug), and without
# lane-remove's phase check a dead driver's lane is deleted under its live phase
grep -v '# LANE-STOP-ENDS-PHASES$' "$SB" > "$MUT/automate-lanes.sh"
if ! cmp -s "$SB" "$MUT/automate-lanes.sh" && bash -n "$MUT/automate-lanes.sh"; then
  PES="$S"; S="$MUT/automate-lanes.sh"; pe_lane 10 launch-pad; S="$PES"
  kill -TERM "$PEP"; wait_for_pid_gone "$PEP" 20
  check "PE6 mutation (the wrapper's sweep deleted) ⇒ the phase session runs on" "$(pe_all)" "dead:dead:alive:alive"
  awk '/# >>> (live-phase|removal lock) check/ { skip = 1 } !skip { print } /# <<< (live-phase|removal lock) check/ { skip = 0 }' "$SB" > "$MUT/automate-lanes.sh"
  if ! cmp -s "$SB" "$MUT/automate-lanes.sh" && bash -n "$MUT/automate-lanes.sh"; then
    out="$(bash "$MUT/automate-lanes.sh" lane-remove "$PEL" 2>&1)"
    check "PE6a mutation (lane-remove's phase check deleted) ⇒ the lane is deleted under it" "$([ -d "$PEL" ] && echo kept || echo removed):$(pe_live "$PEPH")" "removed:alive"
  else bad "PE6a mutant not built"; fi
  kill -TERM "$PEPH" 2>/dev/null
else bad "PE6 mutant not built"; fi
run lane-remove "$PELR/L4" --stop >/dev/null; kill "$PESL" 2>/dev/null
