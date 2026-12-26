#!/usr/bin/env bash
# test-run-limited.sh — run-limited.sh, proc-env-lib.sh and machine-care-rule.sh. Offline; every process is a sleeping
# stand-in in a temp dir, and the machine state dir is a sandbox, so no real run is counted or held.
#
# Covers:
#   E. exit codes, stdin/stdout, usage errors.
#   L. THE LIVE CASE (2026-12-26): a wrapper that leaves the test process behind when it alone is ended. A control shows
#      `alarm` around the wrapper leaves it running with parent pid 1; under run-limited.sh the limit ends it, exit 124.
#   N. a command that ends by itself: what it left in its group is ended and named; a daemon that left the group is
#      named and left alone.
#   G. run-limited.sh killed by KILL, or ended by TERM or HUP: the command does not outlive it.
#   P. places: never more than the maximum at once; not started ⇒ 75; a dead run's file is ignored; a nested run takes no
#      place; an overloaded machine holds the start; --max from the owner's number, CPUs, and a bad value.
#   V. proc-env-lib.sh: both readers on every system, the macOS one over a stub `ps` — an exact entry is found, one that
#      is only an argument, a longer value, a hidden environment and a process missing from the first reading are not.
#   R. the rule hook: both events, the number and the helper's path, silent on resume / other events / opt-out / bad input;
#      and hooks.json wires it.
# Exit 0 = all pass, 1 = any failure.
. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/hermetic-test-env.sh"
set -uo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SUT="$HERE/run-limited.sh"
pass=0; fail=0
check() { if [ "$1" = 0 ]; then echo "  ok: $2"; pass=$((pass+1)); else echo "  FAIL: $2${3:+ — $3}"; fail=$((fail+1)); fi; }
. "$HERE/wait-lib.sh"
T="$(mktemp -d)"
PIDS=""
cleanup() { local p; for p in $PIDS; do kill -KILL "$p" 2>/dev/null; done; rm -rf "$T"; }
trap cleanup EXIT
unset LOOMWRIGHT_RUN_LIMITED LOOMWRIGHT_MAX_TEST_RUNS LOOMWRIGHT_MACHINE_CARE
export LOOMWRIGHT_MACHINE_STATE_DIR="$T/state" LOOMWRIGHT_MACHINE_LOAD_CMD="$T/load.sh"
echo 'echo state=ok' > "$T/load.sh"
gone() { ! kill -0 "$1" 2>/dev/null; }

echo "== E: exit codes and streams =="
OUT="$(printf 'in\n' | bash "$SUT" 20 -- bash -c 'cat; echo err >&2; exit 7' 2>"$T/err")"; RC=$?
check $([ "$RC" = 7 ] && [ "$OUT" = in ] && [ "$(cat "$T/err")" = err ]; echo $?) "the command's exit code, stdin, stdout and stderr pass through" "rc=$RC out=$OUT err=$(cat "$T/err")"
N="$(bash "$SUT" 20 bash -c 'ps -o nice= -p $$' | tr -d ' ')"
check $([ "${N:-0}" -ge 10 ]; echo $?) "the command runs at nice 10 or more" "nice=$N"
for a in "" "0 true" "x true" "5" "5 --" "--wait x 5 true"; do
  # shellcheck disable=SC2086
  bash "$SUT" $a >/dev/null 2>&1; check $([ $? = 2 ]; echo $?) "usage error ⇒ 2: '$a'"
done
check $([ -z "$(ls -A "$T/state/test-runs")" ]; echo $?) "no state file is left behind"

echo "== L: the live case — the wrapper ends, the test process must not stay =="
cat > "$T/wrapper.sh" <<'EOF'
sleep 300 &
echo $! > "$1"
wait
EOF
( trap - TERM; exec perl -e 'alarm 1; exec @ARGV' bash "$T/wrapper.sh" "$T/ctl" ) 2>/dev/null
P="$(cat "$T/ctl")"; PIDS="$PIDS $P"
check $(kill -0 "$P" 2>/dev/null; echo $?) "control: alarm around the wrapper leaves the test process running"
kill -KILL "$P" 2>/dev/null
bash "$SUT" 1 bash "$T/wrapper.sh" "$T/lim" 2>"$T/err"; RC=$?
P="$(cat "$T/lim")"; PIDS="$PIDS $P"
check $([ "$RC" = 124 ] && gone "$P" && grep -q 'limit of 1s reached' "$T/err"; echo $?) "run-limited: exit 124 and the test process is gone" "rc=$RC $(cat "$T/err")"
check $(! grep -q 'STILL RUNNING' "$T/err"; echo $?) "and nothing is reported as left"
# the wrapper is already dead when the limit comes: only the group still reaches the test process
printf 'sleep 300 & echo $! > "$1"\n( sleep 300 ) & disown -a; exec sleep 300\n' > "$T/w2.sh"
bash "$SUT" 1 bash "$T/w2.sh" "$T/lim2" 2>/dev/null; P="$(cat "$T/lim2")"; PIDS="$PIDS $P"
check $(gone "$P"; echo $?) "a re-parented process of the group is gone too"
printf 'trap "" TERM; echo $$ > "$1"; while :; do sleep 1; done\n' > "$T/stubborn.sh"
bash "$SUT" 1 bash "$T/stubborn.sh" "$T/st" 2>/dev/null; P="$(cat "$T/st")"; PIDS="$PIDS $P"
check $(gone "$P"; echo $?) "a process that ignores TERM is gone too"

echo "== N: a command that ends by itself =="
printf 'sleep 300 & echo $! > "$1"; exit 3\n' > "$T/leave.sh"
bash "$SUT" 60 bash "$T/leave.sh" "$T/lv" 2>"$T/err"; RC=$?
P="$(cat "$T/lv")"; PIDS="$PIDS $P"
check $([ "$RC" = 3 ] && gone "$P" && grep -q "pid $P  sleep 300" "$T/err"; echo $?) "what it left is ended and named; its exit code is kept" "rc=$RC $(cat "$T/err")"
cat > "$T/daemon.py" <<'EOF'
import os, sys, time
if os.fork() == 0:
    os.setsid()
    os.execv(sys.executable, [sys.executable, "-c", "import time; time.sleep(120)"])
time.sleep(1)
EOF
bash "$SUT" 60 python3 "$T/daemon.py" >/dev/null 2>"$T/err"
P="$(sed -n 's/^run-limited:   pid \([0-9]*\) .*/\1/p' "$T/err")"; PIDS="$PIDS $P"
check $([ -n "$P" ] && kill -0 "$P" 2>/dev/null && grep -q 'STILL RUNNING' "$T/err"; echo $?) "a daemon that left the group is named and left alone" "$(cat "$T/err")"

echo "== G: run-limited itself is ended =="
for sig in KILL TERM HUP; do
  rm -f "$T/g"; bash "$SUT" 100 bash "$T/wrapper.sh" "$T/g" 2>/dev/null & H=$!
  wait_for_cmd 20 test -s "$T/g"; P="$(cat "$T/g")"; PIDS="$PIDS $P"
  kill -"$sig" "$H"; wait "$H" 2>/dev/null
  check $(wait_for_pid_gone "$P" 20; echo $?) "$sig to run-limited.sh ends the command"
  check $(wait_for_cmd 10 bash -c '[ -z "$(ls -A "$1")" ]' _ "$T/state/test-runs"; echo $?) "$sig: its place is given back"
done

echo "== P: places =="
check $([ "$(LOOMWRIGHT_MAX_TEST_RUNS=5 bash "$SUT" --max)" = 5 ]; echo $?) "the owner's number wins"
check $([ "$(LOOMWRIGHT_CI_CPUS=2 bash "$SUT" --max)" = 1 ]; echo $?) "a small machine still gets one"
check $([ "$(LOOMWRIGHT_CI_CPUS=600000 bash "$SUT" --max)" -lt 100000 ]; echo $?) "memory caps the number when the CPUs would allow more"
check $([ "$(LOOMWRIGHT_MAX_TEST_RUNS=0 LOOMWRIGHT_CI_CPUS=2 bash "$SUT" --max 2>/dev/null)" = 1 ]; echo $?) "a bad number falls back to the default"
# six at once with a maximum of two: each notes how many are inside while it runs
cat > "$T/inside.sh" <<'EOF'
touch "$1/in.$$"; ls "$1" | grep -c '^in\.' >> "$1/seen"; sleep 1; rm -f "$1/in.$$"
EOF
mkdir "$T/c"; export LOOMWRIGHT_MAX_TEST_RUNS=2
for i in 1 2 3 4 5 6; do bash "$SUT" 60 bash "$T/inside.sh" "$T/c" 2>/dev/null & sleep 0.2; done; wait
check $([ "$(grep -c . "$T/c/seen")" = 6 ] && [ "$(sort -n "$T/c/seen" | tail -1)" -le 2 ]; echo $?) "six started together: all ran, never more than two at once" "$(tr '\n' ' ' < "$T/c/seen")"
export LOOMWRIGHT_MAX_TEST_RUNS=1
bash "$SUT" 60 bash -c 'touch "$1"; sleep 300' _ "$T/busy" 2>/dev/null & H=$!; wait_for_cmd 20 test -e "$T/busy"
bash "$SUT" --wait 0 5 touch "$T/never" 2>"$T/err"; RC=$?
check $([ "$RC" = 75 ] && [ ! -e "$T/never" ] && grep -q 'NOT STARTED' "$T/err"; echo $?) "no place in time ⇒ 75 and not started" "rc=$RC $(cat "$T/err")"
kill -TERM "$H"; wait "$H" 2>/dev/null
echo stale > "$T/state/test-runs/1.$$"        # a live pid whose start time does not match: a recycled pid
bash "$SUT" --wait 0 5 true 2>/dev/null; check $([ $? = 0 ] && [ ! -e "$T/state/test-runs/1.$$" ]; echo $?) "a run file whose process is not the one that wrote it is dropped"
bash "$SUT" --wait 0 20 bash "$SUT" --wait 0 10 true 2>/dev/null; check $([ $? = 0 ]; echo $?) "a run inside a run does not wait for its own place"
echo 'echo state=overloaded' > "$T/load.sh"
bash "$SUT" --wait 0 5 true 2>"$T/err"; RC=$?; check $([ "$RC" = 75 ] && grep -q overloaded "$T/err"; echo $?) "an overloaded machine holds the start"
echo 'exit 1' > "$T/load.sh"
bash "$SUT" --wait 0 5 true 2>/dev/null; check $([ $? = 0 ]; echo $?) "a broken load reader does not"

echo "== V: the two environment readers =="
. "$HERE/proc-env-lib.sh"
mkdir -p "$T/stub" "$T/proc/self" "$T/proc/11" "$T/proc/12"
cat > "$T/stub/ps" <<'EOF'
#!/usr/bin/env bash
case " $* " in
  *" -E "*) printf '%s\n' '   11 node a.js HOME=/h MARK=x.1 TERM=t' '  112 node b.js MARK=x.1 HOME=/h MARK=other' '   13 node c.js HOME=/h MARK=x.12' \
              '   14 node (vitest 1)' '   15 node late.js MARK=x.1' '   16 node d.js MARK=x.1' '   17 node e.js MARK=xy1' ;;
  *) printf '%s\n' '   11 node a.js' '  112 node b.js MARK=x.1' '   13 node c.js' '   14 node (vitest 1)' '   16 node d.js' '   17 node e.js' ;;
esac
EOF
chmod +x "$T/stub/ps"
O="$(PATH="$T/stub:$PATH" LOOMWRIGHT_PEL_PROC="$T/none" procs_with_env MARK=x.1 | tr '\n' ' ')"
check $([ "$O" = "11 16 " ]; echo $?) "the ps reader: only an exact entry of the environment counts" "got: $O"
: > "$T/proc/self/environ"; printf 'HOME=/h\0MARK=x.1\0' > "$T/proc/11/environ"; printf 'A=MARK=x.1\0MARK=x.12\0' > "$T/proc/12/environ"
O="$(LOOMWRIGHT_PEL_PROC="$T/proc" procs_with_env MARK=x.1 | tr '\n' ' ')"
check $([ "$O" = "11 " ]; echo $?) "the /proc reader: the same" "got: $O"
check $([ -z "$(procs_with_env MARK; procs_with_env '')" ]; echo $?) "no NAME=value: nothing"

echo "== R: the rule =="
RULE="$HERE/machine-care-rule.sh"
rule() { printf '%s' "$1" | bash "$RULE"; }
export LOOMWRIGHT_MAX_TEST_RUNS=3
for ev in SessionStart SubagentStart; do
  O="$(rule "{\"hook_event_name\":\"$ev\",\"source\":\"startup\"}")"
  check $(printf '%s' "$O" | jq -e --arg e "$ev" --arg p "$SUT" '.[] | .hookEventName == $e and (.additionalContext | contains("at most 3 test run") and contains($p))' >/dev/null; echo $?) "$ev: the number and the helper's path" "$O"
done
check $([ -n "$(rule '{"hook_event_name":"SessionStart","source":"compact"}')" ]; echo $?) "said again after a compaction"
for pl in '{"hook_event_name":"SessionStart","source":"resume"}' '{"hook_event_name":"Stop"}' 'not json' ''; do
  O="$(rule "$pl")"; RC=$?; check $([ "$RC" = 0 ] && [ -z "$O" ]; echo $?) "silent, exit 0: $pl"
done
check $([ -z "$(LOOMWRIGHT_MACHINE_CARE=off rule '{"hook_event_name":"SessionStart"}')" ]; echo $?) "LOOMWRIGHT_MACHINE_CARE=off silences it"
check $(jq -e '[.hooks.SessionStart, .hooks.SubagentStart | map(.hooks[].command | select(contains("machine-care-rule.sh"))) | length] == [1, 1]' "$HERE/../hooks/hooks.json" >/dev/null; echo $?) "hooks.json runs it on both events"

echo "test-run-limited: $pass passed, $fail failed"
[ "$fail" = 0 ]
