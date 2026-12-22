#!/usr/bin/env bash
# test-lane-parallel.sh — the lane count as an owner setting (automate-lanes.d/fill.sh):
#   `parallel-resolve` (what a NEW /automate run takes: its own --parallel, else the owner's profile default) and
#   `lane-parallel` (the owner changes a LIVE per-PR run's count without stopping it).
#
# Covers:
#   (r) parallel-resolve — the profile default is used (parallel 4, wave off ⇒ `4 (source: profile)`); an explicit
#       --flag wins and the profile is not read; unset (0) ⇒ none; wave on ⇒ none; inside a lane (lane.json, or
#       LOOMWRIGHT_LANE_RUN_KIND) ⇒ none whatever the profile says; a bad --flag is a usage error; --flag 0 (and 00)
#       ⇒ `none — --parallel 0 asks for a sequential run (source: flag)`, the per-run sequential override;
#       init-check --parallel 0 over a profile default of 4 ⇒ `sequential`, exit 0 (no lanes INIT)
#   (u) lane-parallel raise 3 → 5: only the `- parallel:` line changes, ONE Progress line (golden), the run lock is
#       taken and released, then auto-resume fires `parallel_raised` AFTER the release; its line is relayed
#       and `lane-status --json` reports the new count as `parallel`
#   (d) lower 5 → 2: the golden line, nothing fired; same count ⇒ `unchanged`, nothing written
#   (f) the fill reads the new count: a lower to the running count starts nothing (`lane-fill --starts` empty,
#       `running 2 of 2`), a raise starts the waiting item — no running lane is touched either way
#   (w) lane-wait: a raising `lane-parallel:` line is ONE `queue parallel <n>` event; a lowering one is none
#   (x) every refusal, each with the run file byte-unchanged, no lock taken and no resume fired: BLOCKED (no / blank
#       owner command), in_run (each of the three env markers), not_a_run_file, invalid_count (0 1 11 abc 2.5),
#       run_finished (done, done_with_escalation), not_lanes_run, single_lane_run, wave_run, run_busy; usage errors
#   (p) no plugin script, hook or agent runs `lane-parallel` (only the owner, through a host or by hand)
# Mutation controls: each guard removed on a scratch copy of scripts/ turns its case red.
# Exit 0 = all pass, 1 = any failure.
. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/hermetic-test-env.sh"
# MARKER-FREE ENV: a run started inside an /automate session or a lane inherits LOOMWRIGHT_RUN_ID /
# LOOMWRIGHT_UNATTENDED / LOOMWRIGHT_LANE_RUN_KIND, and the in_run refusal would then fire on every leg. No file
# blanks a marker (AN37), so this file re-runs itself once under env -i with a whitelist, as
# test-automate-next-step.sh does.
if [ -n "${LOOMWRIGHT_RUN_ID+x}${LOOMWRIGHT_UNATTENDED+x}${LOOMWRIGHT_LANE_RUN_KIND+x}" ]; then
  _mf_env=()
  for _mf_v in HOME PATH TMPDIR USER LOGNAME SHELL LANG LC_ALL LC_CTYPE TZ TERM CI \
      HERMETIC_SHIM_DIR HERMETIC_EGRESS_LOG HERMETIC_TEST_ENV LOOMWRIGHT_DESKTOP_NOTIFICATIONS LOOMWRIGHT_SCRIPT_EVENTS \
      LOOMWRIGHT_CI_LOCAL_RUN SELF_TEST_TIMEOUT SELF_TEST_OUT SELF_TEST_JOBS; do
    [ -z "${!_mf_v+x}" ] || _mf_env+=("$_mf_v=${!_mf_v}")
  done
  exec env -i "${_mf_env[@]}" "${BASH:-bash}" "${BASH_SOURCE[0]}" "$@"
fi
set -uo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PLUGIN="$(cd "$HERE/.." && pwd)"
command -v jq >/dev/null 2>&1 || { echo "test-lane-parallel: jq absent — skipping"; echo "RESULT: 0 passed, 0 failed (jq absent, vacuous)"; exit 0; }

T="$(mktemp -d)"
trap 'rm -rf "$T"' EXIT
pass=0; fail=0
check() { if eval "$2"; then pass=$((pass + 1)); echo "  ok: $1"; else fail=$((fail + 1)); echo "  FAIL: $1"; fi; }

BIN="$T/bin"; mkdir -p "$BIN"
cat > "$BIN/runlock" <<'EOF'
#!/usr/bin/env bash
printf '%s\n' "$*" >> "$STUB_REC/runlock.calls"
if [ "$1" = acquire ] && [ "${STUB_LOCK_HELD:-0}" = 1 ]; then echo "run_lock_held owner=automate-lanes:x pid=1 age=5"; exit 1; fi
exit 0
EOF
cat > "$BIN/ar" <<'EOF'
#!/usr/bin/env bash
printf '%s\n' "$*" >> "$STUB_REC/ar.calls"
printf 'after-release %s\n' "$(grep -c '^release' "$STUB_REC/runlock.calls" 2>/dev/null)" >> "$STUB_REC/ar.calls"
echo "auto-resume: parallel_raised — resumed the coordinator (stub)"
EOF
chmod +x "$BIN"/*
export LOOMWRIGHT_LANES_RUN_LOCK="$BIN/runlock" LOOMWRIGHT_LANES_PARALLEL_RESUMER="$BIN/ar" \
  LOOMWRIGHT_LANES_PARALLEL_NOW="2026-12-22T10:00:00Z" LOOMWRIGHT_LANES_PARALLEL_LOCK_WAIT_S=0

R=.supervisor/requirements/x
RUN="automate-2026-12-22-090000"
req() { printf '# %s\n\n## Status: pending\n\n## Depends on\nnone\n\n## Touches\n%s\n' "$1" "$2" > "$P/$R/$1.md"; }
# fixture <name> [<status>] [<parallel line>] [<wave line>] — a checkout with a per-PR run file; sets P, RF, STUB_REC
fixture() {
  P="$T/$1/p"; RF="$P/.supervisor/automate/$RUN.md"
  mkdir -p "$P/$R" "$P/.supervisor/automate" "$T/$1/rec"; STUB_REC="$T/$1/rec"; export STUB_REC
  : > "$STUB_REC/runlock.calls"
  ( cd "$P" && git init -q )
  req 02-b src/b.txt; req 03-c src/c.txt; req 04-d src/d.txt
  cat > "$RF" <<EOF
# Automate Run: $RUN — test
## Status: ${2:-running}
## Source
- backlog x
## Run Config
- mode: safe | limit: 9 | trust_unprotected: false
${3:-- parallel: 3}
${4:-- wave_mode: off (source: profile)}
## Queue
- [ ] $R/02-b.md
- [ ] $R/03-c.md
- [ ] $R/04-d.md

## Current
- item: null
- pause_reason: null
## Progress
- 2026-12-22T09:00:00Z started run
EOF
  printf '{"lanes":[{"lane":"L1","item":"%s/02-b.md","state":"running"},{"lane":"L2","item":"%s/03-c.md","state":"running"}]}\n' "$R" "$R" > "$T/$1/status.json"
  export LOOMWRIGHT_LANES_FILL_STATUS="$T/$1/status.json"
}
prog() { awk '/^## Progress/{p=1;next} /^## /{p=0} p' "$RF"; }
rc_line() { awk '/^## Run Config/{c=1;next} /^## /{c=0} c && /parallel:/' "$RF"; }
sum() { cksum < "$RF"; }
calls() { cat "$STUB_REC/$1.calls" 2>/dev/null; }
ncalls() { calls "$1" | grep -c "^${2:-}" ; }
LANES="$HERE/automate-lanes.sh"
lp() { ( cd "$P" && bash "$LANES" lane-parallel "$@" ); }
own=(--owner-command "/automate lanes (owner)")
PROFILE_DIR="$T/profile"; export LOOMWRIGHT_AUTOMATION_PROFILE_DIR="$PROFILE_DIR"
# profile <dir> <key=value…> — write the profile for the checkout at <dir> (origin o/r)
profile() { local d="$1"; shift; ( cd "$d" && git remote add origin https://github.com/o/r.git 2>/dev/null; bash "$HERE/automation-profile.sh" set "$d" "$@" --by owner >/dev/null ); }

# ---------------------------------------------------------------------------------------------------------
case_resolve() {   # <lanes script> — every parallel-resolve case; prints the first one that fails
  local L="$1" d="$T/res" out
  rm -rf "$d" "$PROFILE_DIR"; mkdir -p "$d"; ( cd "$d" && git init -q )
  out="$(bash "$L" parallel-resolve --root "$d")"
  case "$out" in "parallel-resolve: none — the profile sets no lanes-at-once default (parallel: 0)"*) ;; *) echo "unset: $out"; return 1 ;; esac
  profile "$d" parallel=4 wave=off
  out="$(bash "$L" parallel-resolve --root "$d")"
  [ "$out" = "parallel-resolve: 4 (source: profile)" ] || { echo "default: $out"; return 1; }
  out="$(bash "$L" parallel-resolve --flag 2 --root "$d")"
  [ "$out" = "parallel-resolve: 2 (source: flag)" ] || { echo "flag: $out"; return 1; }
  out="$(bash "$L" parallel-resolve --flag 1 --root "$d")"
  [ "$out" = "parallel-resolve: 1 (source: flag)" ] || { echo "flag 1: $out"; return 1; }
  out="$(bash "$L" parallel-resolve --flag 0 --root "$d")"
  [ "$out" = "parallel-resolve: none — --parallel 0 asks for a sequential run (source: flag)" ] || { echo "flag 0: $out"; return 1; }
  out="$(bash "$L" parallel-resolve --flag 00 --root "$d")"
  [ "$out" = "parallel-resolve: none — --parallel 0 asks for a sequential run (source: flag)" ] || { echo "flag 00: $out"; return 1; }
  out="$(LOOMWRIGHT_LANE_RUN_KIND=lane bash "$L" parallel-resolve --root "$d")"
  case "$out" in "parallel-resolve: none — this checkout is a lane"*) ;; *) echo "lane env: $out"; return 1 ;; esac
  mkdir -p "$d/.supervisor"; printf '{"schema_version":1,"run_id":"x"}\n' > "$d/.supervisor/lane.json"
  out="$(bash "$L" parallel-resolve --root "$d")"
  case "$out" in "parallel-resolve: none — this checkout is a lane"*) ;; *) echo "lane.json: $out"; return 1 ;; esac
  rm -f "$d/.supervisor/lane.json"
  profile "$d" wave=on
  out="$(bash "$L" parallel-resolve --root "$d")"
  case "$out" in "parallel-resolve: none — the profile's parallel: 4 applies only to per-PR runs (wave: off), and wave is on"*) ;; *) echo "wave on: $out"; return 1 ;; esac
  rc=0; bash "$L" parallel-resolve --flag abc --root "$d" >/dev/null 2>&1 || rc=$?
  [ "$rc" = 2 ] || { echo "bad flag rc=$rc"; return 1; }
  return 0
}

case_init_zero() {   # <lanes script> — init-check --parallel 0 on a repo whose profile defaults to 4: `sequential`, exit 0
  local L="$1" d="$T/iz" out rc=0
  rm -rf "$d" "$PROFILE_DIR"; mkdir -p "$d"; ( cd "$d" && git init -q ); profile "$d" parallel=4 wave=off
  out="$(cd "$d" && bash "$L" init-check --parallel 0 2>/dev/null)" || rc=$?
  [ "$rc:$out" = "0:sequential" ] || { echo "init-check 0: rc=$rc $out"; return 1; }
  return 0
}

echo "(r) parallel-resolve"
msg="$(case_resolve "$LANES")"; check "r1 default used, flag wins, --flag 0 reads none (source: flag), unset / wave on / lane read none${msg:+ — $msg}" '[ -z "$msg" ]'
msg="$(case_init_zero "$LANES")"; check "r2 init-check --parallel 0 prints sequential (exit 0) over a profile default${msg:+ — $msg}" '[ -z "$msg" ]'

echo "(u) raise"
fixture u
before="$(cat "$RF")"
out="$(lp "$RF" --lanes 5 "${own[@]}" --via studio)"; rc=$?
check "u1 exit 0 and the changed line" '[ "$rc" = 0 ] && [ "$(printf "%s\n" "$out" | head -1)" = "lane-parallel: changed $RUN from 3 to 5 — raised: up to 2 more lane(s) can start at the next fill" ]'
check "u2 the Run Config line is rewritten in place" '[ "$(rc_line)" = "- parallel: 5" ]'
check "u3 Progress golden" '[ "$(prog | tail -1)" = "- 2026-12-22T10:00:00Z lane-parallel: 3 → 5 by owner via studio — raised: up to 2 more lane(s) can start at the next fill" ]'
want="$(printf '%s\n' "$before" | sed 's/^- parallel: 3$/- parallel: 5/' | awk '{ print } /^- 2026-12-22T09:00:00Z started run$/ { print "- 2026-12-22T10:00:00Z lane-parallel: 3 → 5 by owner via studio — raised: up to 2 more lane(s) can start at the next fill" }')"
check "u4 whole-file golden: only the parallel line and the one Progress line changed" '[ "$(cat "$RF")" = "$want" ]'
check "u5 the lock is taken and released, once each" '[ "$(ncalls runlock acquire)" = 1 ] && [ "$(ncalls runlock release)" = 1 ] && grep -q "^acquire --owner automate-lane-parallel" < <(calls runlock)'
check "u6 auto-resume fires parallel_raised once, after the release" '[ "$(ncalls ar fire)" = 1 ] && grep -q "^fire .*/$RUN.md --trigger parallel_raised$" < <(calls ar) && grep -q "^after-release 1" < <(calls ar)'
check "u7 its line is relayed" '[ "$(printf "%s\n" "$out" | tail -1)" = "lane-parallel: auto-resume: parallel_raised — resumed the coordinator (stub)" ]'
check "u8 lane-status --json reports the new count as parallel" '[ "$(cd "$P" && bash "$LANES" lane-status "$RF" --json 2>/dev/null | jq -c .parallel)" = 5 ]'

echo "(d) lower and unchanged"
fixture d "" "- parallel: 5"
out="$(lp "$RF" --lanes 2 "${own[@]}")"; rc=$?
check "d1 lower: exit 0, the line and the golden" '[ "$rc" = 0 ] && [ "$(rc_line)" = "- parallel: 2" ] && [ "$(prog | tail -1)" = "- 2026-12-22T10:00:00Z lane-parallel: 5 → 2 by owner — lowered: running lanes keep running; no new lane starts while 2 or more lanes hold a slot" ]'
check "d2 a lower fires nothing" '[ "$(ncalls ar)" = 0 ] && [ "$out" = "lane-parallel: changed $RUN from 5 to 2 — lowered: running lanes keep running; no new lane starts while 2 or more lanes hold a slot" ]'
s0="$(sum)"; : > "$STUB_REC/runlock.calls"
out="$(lp "$RF" --lanes 2 "${own[@]}")"; rc=$?
check "d3 the same count: unchanged, nothing written, no lock" '[ "$rc" = 0 ] && [ "$out" = "lane-parallel: unchanged — $RUN already runs 2 lanes at once" ] && [ "$(sum)" = "$s0" ] && [ "$(ncalls runlock)" = 0 ]'

echo "(f) the fill reads the new count"
fixture f
check "f1 parallel 3 with two running: the third item starts" '[ "$(cd "$P" && bash "$LANES" lane-fill "$RF" --starts)" = "lane-fill: start $R/04-d.md" ]'
lp "$RF" --lanes 2 "${own[@]}" >/dev/null
check "f2 lowered to 2: nothing starts, both running lanes keep their slots" '[ -z "$(cd "$P" && bash "$LANES" lane-fill "$RF" --starts)" ] && [ "$(cd "$P" && bash "$LANES" lane-fill "$RF" | head -1)" = "lane-fill: running 2 of 2 lanes" ]'
lp "$RF" --lanes 4 "${own[@]}" >/dev/null
check "f3 raised to 4: the waiting item starts" '[ "$(cd "$P" && bash "$LANES" lane-fill "$RF" --starts)" = "lane-fill: start $R/04-d.md" ]'

echo "(w) lane-wait reads a raise, not a lower"
fixture w
lp "$RF" --lanes 5 "${own[@]}" >/dev/null; lp "$RF" --lanes 2 "${own[@]}" >/dev/null
ev="$( . "$LANES"; _lanes_wait_queue_adds "$RF" "$RUN" )"
check "w1 one raise event, keyed queue parallel 1" '[ "$(printf "%s\n" "$ev" | grep -c "^queue parallel ")" = 1 ] && [ "$(printf "%s\n" "$ev" | sed "/^$/d")" = "$(printf "queue parallel 1\tparallel raised 3 → 5 — %s — run lane-fill and the Refill now (lanes.md \"Refill\")" "$RUN")" ]'

echo "(x) refusals"
# refused <case> <expected first line prefix> <args…> — exit 3, byte-unchanged, no lock, no resume
refused() {
  local name="$1" want="$2" s0 o r; shift 2
  s0="$(sum)"; : > "$STUB_REC/runlock.calls"; rm -f "$STUB_REC/ar.calls"
  r=0; o="$(lp "$@")" || r=$?
  check "$name" '[ "$r" = 3 ] && case "$o" in "$want"*) true ;; *) false ;; esac && [ "$(sum)" = "$s0" ] && [ "$(ncalls runlock acquire)" = 0 ] && [ "$(ncalls ar)" = 0 ]'
  [ "$r" = 3 ] || echo "    (rc=$r out=$o)"
}
fixture x
refused "x1 no owner command" "lane-parallel: BLOCKED — no owner command — need the owner" "$RF" --lanes 5
refused "x2 a blank owner command" "lane-parallel: BLOCKED — no owner command" "$RF" --lanes 5 --owner-command "  "
for v in LOOMWRIGHT_RUN_ID LOOMWRIGHT_LANE_RUN_KIND LOOMWRIGHT_UNATTENDED; do
  s0="$(sum)"; r=0; o="$(cd "$P" && env "$v=x" bash "$LANES" lane-parallel "$RF" --lanes 5 "${own[@]}")" || r=$?
  check "x3 in_run ($v)" '[ "$r" = 3 ] && case "$o" in "lane-parallel: refused in_run — "*"($v is set)"*) true ;; *) false ;; esac && [ "$(sum)" = "$s0" ]'
done
printf 'not a run file\n' > "$P/.supervisor/automate/automate-2026-12-22-000000.md"
refused "x4 not_a_run_file (no run-file title)" "lane-parallel: refused not_a_run_file — " "$P/.supervisor/automate/automate-2026-12-22-000000.md" --lanes 5 "${own[@]}"
cp "$RF" "$T/elsewhere.md"
s0="$(cksum < "$T/elsewhere.md")"; r=0; o="$(lp "$T/elsewhere.md" --lanes 5 "${own[@]}")" || r=$?
check "x5 not_a_run_file (outside .supervisor/automate)" '[ "$r" = 3 ] && case "$o" in "lane-parallel: refused not_a_run_file — "*) true ;; *) false ;; esac && [ "$(cksum < "$T/elsewhere.md")" = "$s0" ]'
for n in 0 1 11 abc 2.5 -1 05; do refused "x6 invalid_count ($n)" "lane-parallel: refused invalid_count — " "$RF" --lanes "$n" "${own[@]}"; done
fixture x7 done; refused "x7 run_finished (done)" "lane-parallel: refused run_finished — the run's status is done" "$RF" --lanes 5 "${own[@]}"
fixture x8 done_with_escalation; refused "x8 run_finished (done_with_escalation)" "lane-parallel: refused run_finished — " "$RF" --lanes 5 "${own[@]}"
fixture x9 paused; out="$(lp "$RF" --lanes 4 "${own[@]}")"
check "x9 a paused run is live: it changes" '[ "$(rc_line)" = "- parallel: 4" ]'
fixture x10 running "- mode_note: sequential"; refused "x10 not_lanes_run (no parallel line)" "lane-parallel: refused not_lanes_run — " "$RF" --lanes 5 "${own[@]}"
fixture x11 running "- parallel: 1" "- note: single"; refused "x11 single_lane_run" "lane-parallel: refused single_lane_run — " "$RF" --lanes 5 "${own[@]}"
fixture x12 running "- parallel: 3" "- note: wave run"; refused "x12 wave_run" "lane-parallel: refused wave_run — " "$RF" --lanes 5 "${own[@]}"
fixture x13
s0="$(sum)"; r=0; o="$(cd "$P" && STUB_LOCK_HELD=1 bash "$LANES" lane-parallel "$RF" --lanes 5 "${own[@]}")" || r=$?
check "x13 run_busy: the lock stays held, nothing changes, nothing fires" '[ "$r" = 3 ] && case "$o" in "lane-parallel: refused run_busy — the run is busy (run_lock_held"*) true ;; *) false ;; esac && [ "$(sum)" = "$s0" ] && [ "$(ncalls ar)" = 0 ]'
for a in "" "$RF" "$RF --lanes" "$RF --lanes 5 --bogus" "$RF $RF --lanes 5"; do
  r=0; ( cd "$P" && eval "bash \"\$LANES\" lane-parallel $a --owner-command x" ) >/dev/null 2>&1 || r=$?
  check "x14 usage error ($a)" '[ "$r" = 2 ]'
done

echo "(p) no plugin code runs lane-parallel"
hits="$(grep -rnE '(automate-lanes\.sh|"\$SELF"|\$LANES)"?[[:space:]]+lane-parallel' "$PLUGIN/scripts" "$PLUGIN/hooks" "$PLUGIN/agents" 2>/dev/null \
  | grep -v "/test-" | grep -vE '^[^:]+:[0-9]+:[[:space:]]*#' || true)"
check "p1 no script, hook or agent invokes it${hits:+ — $hits}" '[ -z "$hits" ]'

# ---------------------------------------------------------------------------------------------------------
echo "(m) mutation controls"
# mutant <name> <file under scripts/> <old> <new> <case command…> — the case must FAIL against a copy with <old> → <new>
mutant() {
  local name="$1" rel="$2" old="$3" new="$4" M="$T/mut-$1"; shift 4
  rm -rf "$M"; cp -R "$HERE" "$M"
  MUT_F="$M/$rel" MUT_OLD="$old" MUT_NEW="$new" python3 -I -c '
import os, sys
f = os.environ["MUT_F"]; s = open(f).read(); o = os.environ["MUT_OLD"]
if s.count(o) != 1: sys.exit(3)
open(f, "w").write(s.replace(o, os.environ["MUT_NEW"]))' || { fail=$((fail + 1)); echo "  FAIL: MUTATION $name — the guard text is not found exactly once"; return; }
  bash -n "$M/$rel" || { fail=$((fail + 1)); echo "  FAIL: MUTATION $name — mutant does not parse"; return; }
  if ( LANES="$M/automate-lanes.sh"; "$@" ) >/dev/null 2>&1; then fail=$((fail + 1)); echo "  FAIL: MUTATION $name — the case stayed green"
  else pass=$((pass + 1)); echo "  ok: MUTATION $name turns its case red"; fi
}
# each case: a fresh fixture, one call, the outcome the guard decides
m_blocked()  { fixture mb; ! lp "$RF" --lanes 5 >/dev/null 2>&1 && [ "$(rc_line)" = "- parallel: 3" ]; }
m_in_run()   { fixture mi; ! ( cd "$P" && LOOMWRIGHT_RUN_ID=x bash "$LANES" lane-parallel "$RF" --lanes 5 "${own[@]}" ) >/dev/null 2>&1 && [ "$(rc_line)" = "- parallel: 3" ]; }
m_runfile()  { fixture mr; printf 'x\n' > "$P/.supervisor/automate/automate-2026-12-22-000000.md"; grep -q "^lane-parallel: refused not_a_run_file" < <(lp "$P/.supervisor/automate/automate-2026-12-22-000000.md" --lanes 5 "${own[@]}"); }
m_count()    { fixture mc; ! lp "$RF" --lanes 1 "${own[@]}" >/dev/null 2>&1 && [ "$(rc_line)" = "- parallel: 3" ]; }
m_finished() { fixture mf done; ! lp "$RF" --lanes 5 "${own[@]}" >/dev/null 2>&1 && [ "$(rc_line)" = "- parallel: 3" ]; }
m_nolanes()  { fixture mn running "- note: sequential"; grep -q "^lane-parallel: refused not_lanes_run" < <(lp "$RF" --lanes 5 "${own[@]}"); }
m_single()   { fixture ms running "- parallel: 1" "- note: single"; grep -q "^lane-parallel: refused single_lane_run" < <(lp "$RF" --lanes 5 "${own[@]}"); }
m_wave()     { fixture mw running "- parallel: 3" "- note: wave"; ! lp "$RF" --lanes 5 "${own[@]}" >/dev/null 2>&1 && [ "$(rc_line)" = "- parallel: 3" ]; }
m_lower()    { fixture ml; lp "$RF" --lanes 2 "${own[@]}" >/dev/null && [ "$(ncalls ar)" = 0 ]; }
m_wait()     { fixture mwt; lp "$RF" --lanes 5 "${own[@]}" >/dev/null; lp "$RF" --lanes 2 "${own[@]}" >/dev/null
               [ "$( . "$LANES"; _lanes_wait_queue_adds "$RF" "$RUN" | grep -c '^queue parallel ')" = 1 ]; }
m_resolve()  { [ -z "$(case_resolve "$LANES")" ]; }
m_init_zero() { [ -z "$(case_init_zero "$LANES")" ]; }
F=automate-lanes.d/fill.sh
mutant no-owner-check "$F" 'if [ -z "$(printf '"'"'%s'"'"' "$cmd" | tr -d '"'"'[:space:]'"'"')" ]; then' 'if false; then' m_blocked
mutant no-in-run-check "$F" '    if [ -n "${!v:-}" ]; then
      _lanes_pp_refuse in_run' '    if false; then
      _lanes_pp_refuse in_run' m_in_run
mutant no-run-file-check "$F" '[ -f "$rf" ] && bash "$HELPERS" is-run-file "$rf" >/dev/null 2>&1 && _lanes_parent_of' '[ -f "$rf" ] && _lanes_parent_of' m_runfile
mutant no-count-bound "$F" '  case "$n" in [2-9]|10) ;; *) _lanes_pp_refuse invalid_count' '  case "$n" in *) ;; x) _lanes_pp_refuse invalid_count' m_count
mutant no-finished-check "$F" '    running|paused) ;;
    *) _lanes_pp_refuse run_finished' '    *) ;;
    x) _lanes_pp_refuse run_finished' m_finished
mutant no-lanes-run-check "$F" "    '') _lanes_pp_refuse not_lanes_run" "    x) _lanes_pp_refuse not_lanes_run" m_nolanes
mutant no-single-lane-check "$F" '    1) _lanes_pp_refuse single_lane_run' '    x) _lanes_pp_refuse single_lane_run' m_single
mutant no-wave-check "$F" '  _lanes_wave_off "$rf" \' '  true \' m_wave
mutant lower-fires-resume "$F" '  if [ "$n" -gt "$LPP_OLD" ]; then
    woke=' '  if true; then
    woke=' m_lower
mutant wait-reports-lower automate-lanes.d/status.sh 'if (b + 0 > a + 0) printf "\nqueue parallel' 'printf "\nqueue parallel' m_wait
mutant resolve-reads-in-lane "$F" 'if [ -n "${LOOMWRIGHT_LANE_RUN_KIND:-}" ] || [ -e "$root/.supervisor/lane.json" ]; then' 'if false; then' m_resolve
mutant resolve-ignores-wave "$F" '  if [ "$wv" != off ]; then
    echo "parallel-resolve: none' '  if false; then
    echo "parallel-resolve: none' m_resolve
mutant resolve-flag-loses "$F" '  if [ "$hasflag" = 1 ]; then' '  if false; then' m_resolve
mutant resolve-zero-is-a-count "$F" '    if [ "$((10#$flag))" = 0 ]; then' '    if false; then' m_resolve
mutant init-zero-refused automate-lanes.d/notify-guards.sh '  if [ "$n" = 0 ]; then echo sequential; return 0; fi' '' m_init_zero

echo
echo "RESULT: $pass passed, $fail failed"
[ "$fail" = 0 ]
