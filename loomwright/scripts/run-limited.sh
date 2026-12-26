#!/usr/bin/env bash
# run-limited.sh — run ONE test (or other heavy command) so that it cannot overload the machine or outlive its limit.
#
# usage: run-limited.sh [--wait S] <seconds> [--] <command> [args…]
#        run-limited.sh --max      how many such runs may go at once on this machine (one number)
#        run-limited.sh --help     this header
#
# WHY: `perl -e 'alarm 40; exec @ARGV' npx vitest` (or timeout(1) without a group) ends npx only; the test process it
# started stays behind with parent pid 1 (2026-12-26: 42 minutes at 100% CPU). The same day a script started 32 test
# processes together and pushed the load past 120.
#
# WHAT IT DOES
#   a place   waits until fewer than --max runs are live on this machine, across every session, and while
#             machine-load.sh reads `overloaded`. At most --wait seconds (default 900); then it does NOT start the
#             command and exits 75. A run inside another limited run takes no second place.
#   nice      the command runs at nice 10.
#   the limit after <seconds> of running, TERM then KILL to the command's whole process tree AND its whole process
#             group; exit 124.
#   the end   a command that ends by itself keeps its exit code; whatever it left in its process group is ended too
#             and named on stderr. Nothing a limited run starts in its group outlives it, so never start a server
#             you want to keep with this.
#   a report  a process that left the group (its own session, as a daemon does) is named on stderr and left alone: it
#             may be shared. Found by an environment mark (proc-env-lib.sh says what that cannot see).
#   a guard   a small watchdog in its own process group ends the command when run-limited.sh itself is killed, even
#             by SIGKILL, so a tool time-out around this command leaves nothing behind either.
# stdin, stdout and stderr are the command's own. A terminal is not passed as stdin (the command runs in a background
# process group and would stop on a read).
#
# HOW MANY   LOOMWRIGHT_MAX_TEST_RUNS (the owner's number, 1 or more), else the smaller of CPUs / 6 (ci-slot.sh's own
#            share) and memory / 8 GB, at least 1.
# STATE      one file per run, `<start>.<pid>`, in ${LOOMWRIGHT_MACHINE_STATE_DIR:-~/.local/state/loomwright/machine}/
#            test-runs/, removed at the end; one whose process is gone is ignored and removed by the next run. The
#            oldest runs go first. When the directory cannot be written the command runs without waiting for a place.
# EXIT       the command's own code; 124 limit reached; 75 no place in time (not started); 2 usage; 128+n on a signal.
#
# Honest limits: it caps runs started through it, not a test started directly, and not how many processes ONE command
# starts. Two runs that start in the same instant can exceed the cap by one.
# Self-test: test-run-limited.sh. Portability: bash 3.2, BSD + GNU userland.
set -uo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd -P)"
. "$HERE/run-watched-lib.sh" || exit 2     # kill_tree, kill_group, descendants
. "$HERE/proc-env-lib.sh" || exit 2        # procs_with_env

say() { printf 'run-limited: %s\n' "$*" >&2; }
usage_die() { say "$* (try --help)"; exit 2; }
is_pos() { case "${1:-}" in ''|*[!0-9]*) return 1 ;; esac; [ "${#1}" -le 9 ] && [ "$((10#$1))" -gt 0 ]; }

max_runs() {
  local c m n
  if is_pos "${LOOMWRIGHT_MAX_TEST_RUNS:-}"; then echo "$((10#$LOOMWRIGHT_MAX_TEST_RUNS))"; return; fi
  [ -z "${LOOMWRIGHT_MAX_TEST_RUNS:-}" ] || say "LOOMWRIGHT_MAX_TEST_RUNS must be 1 or more, got '$LOOMWRIGHT_MAX_TEST_RUNS'; using the default"
  c="${LOOMWRIGHT_CI_CPUS:-}"
  is_pos "$c" || c="$(getconf _NPROCESSORS_ONLN 2>/dev/null)"
  is_pos "$c" || c="$(sysctl -n hw.ncpu 2>/dev/null)"
  is_pos "$c" || c=4
  if [ -r /proc/meminfo ]; then m="$(awk '/^MemTotal:/ { printf "%d", $2 / 1048576 + 0.5; exit }' /proc/meminfo 2>/dev/null)"
  else m="$(sysctl -n hw.memsize 2>/dev/null | awk '{ printf "%d", $1 / 1073741824 + 0.5 }')"; fi
  n=$((10#$c / 6))
  if is_pos "$m" && [ $((m / 8)) -lt "$n" ]; then n=$((m / 8)); fi
  [ "$n" -ge 1 ] || n=1
  echo "$n"
}

WAIT=900
case "${1:-}" in
  -h|--help) awk 'NR == 1 { next } !/^#/ { exit } { sub(/^# ?/, ""); print }' "${BASH_SOURCE[0]}"; exit 0 ;;
  --max) [ "$#" -eq 1 ] || usage_die "--max takes no other argument"; max_runs; exit 0 ;;
  --wait) case "${2:-}" in ''|*[!0-9]*) usage_die "--wait needs whole seconds" ;; esac; WAIT="$((10#$2))"; shift 2 ;;
esac
is_pos "${1:-}" || usage_die "the first argument is the limit in whole seconds, 1 or more"
LIMIT="$((10#$1))"; shift
[ "${1:-}" != -- ] || shift
[ "$#" -gt 0 ] || usage_die "no command to run"

# ---- a place ------------------------------------------------------------------------------------------
TICKET=""; CHILD=""; DOG=""; LIMITED=0
RUNS="${LOOMWRIGHT_MACHINE_STATE_DIR:-${HOME:-/nonexistent}/.local/state/loomwright/machine}/test-runs"
started() { env LC_ALL=C TZ=UTC0 ps -o lstart= -p "$1" 2>/dev/null; }   # tells a recycled pid from the same process

# runs_ahead: how many live runs hold an older ticket than mine
runs_ahead() {
  local f p n=0
  for f in "$RUNS"/*; do      # the glob sorts by start time, then pid
    [ "$f" != "$TICKET" ] || break
    [ -f "$f" ] || continue
    p="${f##*.}"
    if is_pos "$p" && kill -0 "$p" 2>/dev/null && [ "$(cat "$f" 2>/dev/null)" = "$(started "$p")" ]; then n=$((n + 1))
    else rm -f "$f"; fi
  done
  echo "$n"
}
overloaded() { bash "${LOOMWRIGHT_MACHINE_LOAD_CMD:-$HERE/machine-load.sh}" 2>/dev/null </dev/null | grep -x 'state=overloaded' >/dev/null; }

take_place() {
  local max ahead why told=-30 tmp
  [ -z "${LOOMWRIGHT_RUN_LIMITED:-}" ] || return 0
  max="$(max_runs)"
  tmp="$RUNS/.$$"            # written aside, then renamed: a half-written ticket would read as dead
  mkdir -p "$RUNS" 2>/dev/null && started "$$" >"$tmp" 2>/dev/null || { say "cannot write $RUNS; starting without waiting for a place"; return 0; }
  TICKET="$RUNS/$(date +%s).$$"
  mv -f "$tmp" "$TICKET" 2>/dev/null || { rm -f "$tmp"; TICKET=""; return 0; }
  SECONDS=0
  while :; do
    why=""; ahead="$(runs_ahead)"
    if [ "$ahead" -ge "$max" ]; then why="$ahead test run(s) already going, at most $max at once"
    elif overloaded; then why="the machine is overloaded"; fi
    [ -n "$why" ] || return 0
    if [ "$SECONDS" -ge "$WAIT" ]; then say "NOT STARTED after ${WAIT}s: $why"; exit 75; fi
    if [ $((SECONDS - told)) -ge 30 ]; then say "waiting: $why"; told=$SECONDS; fi
    sleep 2
  done
}

# ---- the run ------------------------------------------------------------------------------------------
# watchdog <child> <owner>: asks the owner to end the child at the limit; ends the child itself once the owner is gone.
watchdog() {
  local asked=0
  trap - EXIT TERM INT HUP USR1
  SECONDS=0
  while kill -0 "$2" 2>/dev/null; do
    if [ "$asked" = 0 ] && [ "$SECONDS" -ge "$LIMIT" ]; then asked=1; kill -USR1 "$2" 2>/dev/null; fi
    sleep 1
  done
  kill_tree "$1"; kill_group "$1"
  [ -z "$TICKET" ] || rm -f "$TICKET"
}
in_group() { ps -A -o pid=,pgid=,stat= 2>/dev/null | awk -v g="$1" '$2 == g && $3 !~ /^Z/ { print $1 }'; }
name_them() {   # name_them <pids>: one line per process still running, its arguments cut short
  local p c
  for p in $1; do c="$(ps -ww -o command= -p "$p" 2>/dev/null | cut -c1-120)"; [ -z "$c" ] || say "  pid $p  $c"; done
}
end_child() { [ -n "$CHILD" ] || return 0; kill_tree "$CHILD"; kill_group "$CHILD"; }
finish() {
  if [ -n "$DOG" ]; then kill -KILL -- "-$DOG" 2>/dev/null; wait "$DOG" 2>/dev/null; fi
  [ -z "$TICKET" ] || rm -f "$TICKET"
}
on_signal() { trap - TERM INT HUP USR1; end_child; exit "$1"; }
trap finish EXIT
trap 'on_signal 143' TERM; trap 'on_signal 130' INT; trap 'on_signal 129' HUP
trap 'LIMITED=1' USR1

take_place
MARK="$$-$(date +%s)-$RANDOM"
[ ! -t 0 ] || exec </dev/null
# Job control for the two launches only: each gets its own process group, whose id is its pid.
set -m
LOOMWRIGHT_RUN_LIMITED="$MARK" nice -n 10 "$@" <&0 &
CHILD=$!
watchdog "$CHILD" "$$" </dev/null >/dev/null 2>&1 &
DOG=$!
set +m

RC=0
while :; do
  wait "$CHILD" 2>/dev/null; RC=$?
  [ "$LIMITED" = 0 ] || break
  kill -0 "$CHILD" 2>/dev/null || break     # else a trapped signal interrupted the wait
done

if [ "$LIMITED" = 1 ]; then
  say "limit of ${LIMIT}s reached; ending the command and everything it started"
  end_child
  wait "$CHILD" 2>/dev/null
  RC=124
else
  LEFT="$(in_group "$CHILD")"
  if [ -n "$LEFT" ]; then
    say "the command ended and left processes running; ending them:"
    name_them "$LEFT"
    kill_group "$CHILD"
  fi
fi
CHILD_GROUP="$CHILD"; CHILD=""
LEFT="$( { in_group "$CHILD_GROUP"; procs_with_env "LOOMWRIGHT_RUN_LIMITED=$MARK"; } | sort -un)"
if [ -n "$LEFT" ]; then
  say "STILL RUNNING, started by this command and left alone (stop it if you do not need it):"
  name_them "$LEFT"
fi
exit "$RC"
