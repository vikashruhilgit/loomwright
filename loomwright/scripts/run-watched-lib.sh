#!/usr/bin/env bash
# run-watched-lib.sh — the one copy of the child-process watchdog, SOURCED (never run). The PR claim
# (pr-claim.sh, the on-park hook) and the usage-budget reader (usage-budget.sh) source it from this
# directory, so there is one run_watched in the plugin.
#
# Sourcing defines functions and initializes the output variables below; it runs nothing, sets no shell
# option and reads no setting.
#
#   run_watched <seconds> <tmpdir> <stdin file> <tag> <cmd…>
#       Runs <cmd…> as a background child under a watchdog of <seconds> whole seconds (no timeout(1));
#       stdout and stderr land in <tmpdir>/<tag>.out / .err. Sets RUN_RC (124 on a timeout) and
#       RUN_TIMED_OUT (0|1); a timed-out child is killed with its whole process tree. The child leads its
#       own process group (job control on for the launch only), and on EVERY path, after the child ends,
#       kill_group ends whatever is left in that group, so a grandchild the child backgrounded and left
#       behind (re-parented, out of descendants' reach) dies too; one that left the group (setsid) is out
#       of reach. Trade-off: a child in its own group no longer gets a signal sent to the caller's group,
#       so a SIGKILL to the caller (or its group) cannot run this cleanup and the child outlives it,
#       re-parented with no watchdog (a fix needs setsid, which macOS lacks). RUN_PID holds the child's pid
#       while it runs (empty otherwise), so a caller's EXIT trap can kill_tree and kill_group it.
#   kill_tree <pid>     TERM then KILL a process and every descendant.
#   kill_group <pgid>   TERM then KILL every process left in process group <pgid> (no-op when empty).
#   descendants <pid>   every descendant pid, one per line (ps flags identical on BSD and procps).
#   one_line <text>     whitespace runs collapsed to one space, trimmed, cut to 200 chars (needs jq).
#   first_line <file>   the file's first non-blank line, CRs dropped.
#
# Portability: bash 3.2, BSD + GNU. Self-test: test-run-watched-lib.sh.

RUN_RC=0; RUN_TIMED_OUT=0; RUN_PID=""

# descendants <pid>: every descendant pid, one per line (ps flags identical on BSD and procps).
descendants() {
  local c
  for c in $(ps -A -o pid= -o ppid= 2>/dev/null | awk -v p="$1" '$2 == p { print $1 }'); do
    echo "$c"; descendants "$c"
  done
}

# kill_tree <pid>: TERM then KILL a process's whole tree (the prove-rule-check.sh idiom).
kill_tree() {
  local tree k
  tree="$( { echo "$1"; descendants "$1"; } | grep -E '^[0-9]+$')"
  for k in $tree; do kill -TERM "$k" 2>/dev/null; done
  sleep 1
  for k in $tree; do kill -KILL "$k" 2>/dev/null; done
  return 0
}

# kill_group <pgid>: TERM, then KILL, every process still in process group <pgid>. Only ever called with a
# run_watched child's pid, which leads its own group, so it never reaches the caller's group.
kill_group() {
  case "${1:-}" in ''|*[!0-9]*) return 0 ;; esac
  kill -0 -- "-$1" 2>/dev/null || return 0
  kill -TERM -- "-$1" 2>/dev/null
  sleep 1
  kill -KILL -- "-$1" 2>/dev/null
  return 0
}

# one_line <text>: whitespace runs collapsed to one space, trimmed, cut to 200 chars.
one_line() {
  printf '%s' "$1" | jq -Rrs 'gsub("\\s+"; " ") | sub("^ "; "") | sub(" $"; "") | .[0:200] | sub(" $"; "")'
}
first_line() { tr -d '\r' <"$1" 2>/dev/null | sed -n '/[^[:space:]]/{p;q;}'; }

# run_watched <seconds> <tmpdir> <stdin file> <tag> <cmd…>: runs <cmd…> under the watchdog; stdout and
# stderr land in <tmpdir>/<tag>.out / .err. Sets RUN_RC (124 on a timeout) and RUN_TIMED_OUT. Leaves no
# child behind that stayed in the child's process group, unless the caller is SIGKILLed (header above).
run_watched() {
  local wd="$1" dir="$2" in="$3" tag="$4" pid start jc=0
  shift 4
  RUN_TIMED_OUT=0
  # job control for the launch only: the child gets its own process group (pgid = its pid); the caller's
  # -m state is restored at once, so nothing after it runs under job control
  case "$-" in *m*) jc=1 ;; esac
  set -m
  "$@" <"$in" >"$dir/$tag.out" 2>"$dir/$tag.err" &
  pid=$!; RUN_PID="$pid"
  [ "$jc" = 1 ] || set +m
  start="$(date +%s)"
  while kill -0 "$pid" 2>/dev/null; do
    if [ $(( $(date +%s) - start )) -gt "$wd" ]; then RUN_TIMED_OUT=1; break; fi
    sleep 0.1
  done
  if [ "$RUN_TIMED_OUT" = 1 ]; then
    kill_tree "$pid"   # the watchdog kill
    wait "$pid" 2>/dev/null
    RUN_RC=124
  else
    wait "$pid"; RUN_RC=$?
  fi
  kill_group "$pid"   # whatever the child left running in its group, on every path
  RUN_PID=""
  return 0
}
