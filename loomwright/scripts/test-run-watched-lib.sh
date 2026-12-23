#!/usr/bin/env bash
# test-run-watched-lib.sh — run-watched-lib.sh, the one copy of the child-process watchdog (run_watched,
# kill_tree, kill_group, descendants, one_line, first_line). Offline; every child is a small bash script in a temp dir.
#
# Covers:
#   S.  sourcing defines the six functions and the three output variables, and runs nothing.
#   R.  run_watched: stdout / stderr land in <tmpdir>/<tag>.out / .err, the stdin file is the child's
#       stdin, RUN_RC is the child's exit code, RUN_TIMED_OUT 0, RUN_PID empty afterwards; a child that
#       nohups a grandchild and exits (0 or 1) leaves it alive by default — a handover is never killed —
#       and with --reap-leftovers leaves nothing alive; a caller with -m off and one with -m on
#       (each a fresh shell, its first call) both keep their options unchanged.
#   W.  the watchdog: a child past <seconds> ⇒ RUN_TIMED_OUT 1, RUN_RC 124, back well before the child
#       would end; the child and its sleeping grandchild are gone, proven by a marker file the grandchild
#       would write after the kill (it never appears); a grandchild re-parented out of descendants'
#       reach is gone too (the timeout kills the child's process group).
#   K.  kill_tree / descendants: a process tree is listed and killed whole.
#   T.  one_line and first_line.
#
# Exit 0 = all pass, 1 = any failure.
. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/hermetic-test-env.sh"
set -uo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
LIB="$HERE/run-watched-lib.sh"
pass=0; fail=0
ok() { echo "  ok: $1"; pass=$((pass+1)); }
no() { echo "  FAIL: $1"; fail=$((fail+1)); }
check() { if [ "$1" = 0 ]; then ok "$2"; else no "$2${3:+ — $3}"; fi; }

T="$(mktemp -d)"; trap 'rm -rf "$T"' EXIT
. "$HERE/wait-lib.sh"

echo "== S: sourcing defines, runs nothing =="
OUT="$(env -i PATH="$PATH" "$BASH" -c 'o="$-"; . "$1"; for f in run_watched kill_tree kill_group descendants one_line first_line; do type "$f" >/dev/null 2>&1 || echo "missing:$f"; done
  [ "$-" = "$o" ] || echo "options changed: $o -> $-"
  printf "rc=%s to=%s pid=[%s]\n" "$RUN_RC" "$RUN_TIMED_OUT" "$RUN_PID"' _ "$LIB" 2>&1)"
check $([ "$OUT" = "rc=0 to=0 pid=[]" ]; echo $?) \
  "sourcing defines all six functions and RUN_RC=0 RUN_TIMED_OUT=0 RUN_PID=, sets no shell option" "$OUT"
check $([ -z "$(env -i PATH="$PATH" "$BASH" -c '. "$1"' _ "$LIB" 2>&1)" ]; echo $?) "sourcing prints nothing"

. "$LIB"

echo "== R: run_watched — output files, stdin, exit code =="
cat > "$T/child.sh" <<'EOF'
printf 'out:%s\n' "$(cat)"
echo "err line" >&2
exit 3
EOF
printf 'hello\n' > "$T/in"
t0="$(date +%s)"
run_watched 10 "$T" "$T/in" one bash "$T/child.sh"
t1="$(date +%s)"
check $([ "$RUN_RC" = 3 ] && [ "$RUN_TIMED_OUT" = 0 ] && [ -z "$RUN_PID" ] && [ "$(cat "$T/one.out")" = "out:hello" ] \
  && [ "$(cat "$T/one.err")" = "err line" ] && [ $((t1 - t0)) -lt 5 ]; echo $?) \
  "a child that exits 3 ⇒ RUN_RC=3, RUN_TIMED_OUT=0, RUN_PID empty, stdout/stderr in <tag>.out/.err, the stdin file read" \
  "rc=$RUN_RC to=$RUN_TIMED_OUT pid=$RUN_PID out=$(cat "$T/one.out") err=$(cat "$T/one.err")"
run_watched 10 "$T" /dev/null two bash -c 'cat; echo done'
check $([ "$RUN_RC" = 0 ] && [ "$(cat "$T/two.out")" = done ]; echo $?) "stdin /dev/null ⇒ the child reads nothing, exit 0" "rc=$RUN_RC out=$(cat "$T/two.out")"
rc=0; run_watched 10 "$T" /dev/null three bash -c 'exit 7' || rc=$?
check $([ "$rc" = 0 ] && [ "$RUN_RC" = 7 ]; echo $?) "run_watched itself returns 0 whatever the child's exit (RUN_RC carries it)" "rc=$rc RUN_RC=$RUN_RC"
# a child that ENDS on its own hands over: what it backgrounded and left is the child's to own, so
# run_watched never signals it (the on-park hook's `nohup worker &` handover). Only a timeout or the
# caller's abort reaches the group (W and A below). Checked twice: the grandchild alive when run_watched
# returns AND still alive 2 s later (a kill_group TERM/KILL takes 1 s).
for ex in 0 1; do
  rm -f "$T/handover.pid"
  run_watched 10 "$T" /dev/null "handover-$ex" bash -c 'nohup sleep 30 >/dev/null 2>&1 & echo $! > "$1/handover.pid"; exit "$2"' _ "$T" "$ex"
  hp="$(cat "$T/handover.pid" 2>/dev/null)"
  a1=0; [ -n "$hp" ] && kill -0 "$hp" 2>/dev/null && a1=1
  sleep 2
  a2=0; [ -n "$hp" ] && kill -0 "$hp" 2>/dev/null && a2=1
  [ -z "$hp" ] || kill -KILL "$hp" 2>/dev/null
  check $([ "$a1" = 1 ] && [ "$a2" = 1 ] && [ "$RUN_RC" = "$ex" ] && [ -z "$RUN_PID" ]; echo $?) \
    "a child that nohups a grandchild and exits $ex ⇒ the grandchild survives run_watched (alive at return and 2 s on)" \
    "rc=$RUN_RC handover=$hp alive_at_return=$a1 alive_2s=$a2"
done
# --reap-leftovers (the usage-budget reader's choice): the same child, and what it left in its group is
# gone when run_watched returns (2 s to be reaped); the option word is never passed to the child.
rm -f "$T/handover.pid"
run_watched --reap-leftovers 10 "$T" /dev/null reap bash -c 'nohup sleep 30 >/dev/null 2>&1 & echo $! > "$1/handover.pid"; echo "argv=$*"; exit 1' _ "$T"
hp="$(cat "$T/handover.pid" 2>/dev/null)"
gone=0; [ -n "$hp" ] && wait_for_pid_gone "$hp" 2 >/dev/null 2>&1 && gone=1
[ "$gone" = 1 ] || { [ -z "$hp" ] || kill -KILL "$hp" 2>/dev/null; }
check $([ "$gone" = 1 ] && [ "$RUN_RC" = 1 ] && [ "$(cat "$T/reap.out")" = "argv=$T" ]; echo $?) \
  "--reap-leftovers: a child that backgrounds a grandchild and exits 1 ⇒ the grandchild is gone when run_watched returns" \
  "rc=$RUN_RC grandchild=$hp gone=$gone out=$(cat "$T/reap.out")"
# the caller's -m state, both ways: each in a fresh shell whose first run_watched call is this one, so the
# baseline is the caller's own state, never one an earlier call left behind
for st in off on; do
  OUT="$(env -i PATH="$PATH" "$BASH" -c 'if [ "$2" = on ]; then set -m; fi; . "$1"; o="$-"
    run_watched 10 "$3" /dev/null "jc-$2" true
    case "$o" in *m*) b=on ;; *) b=off ;; esac; case "$-" in *m*) a=on ;; *) a=off ;; esac
    printf "%s %s %s\n" "$b" "$a" "$RUN_RC"; [ "$-" = "$o" ] || echo "changed: $o -> $-"' _ "$LIB" "$st" "$T" 2>&1)"
  check $([ "$OUT" = "$st $st 0" ]; echo $?) \
    "a caller with -m $st ⇒ run_watched leaves its options exactly as they were (fresh shell, first call)" "$OUT"
done

echo "== W: the watchdog kills the whole tree =="
cat > "$T/hang.sh" <<'EOF'
( sleep 5; echo alive > "$1/after" ) &
echo "$$ $!" > "$1/pids"
wait
EOF
rm -f "$T/after" "$T/pids"
t0="$(date +%s)"
run_watched 1 "$T" /dev/null hang bash "$T/hang.sh" "$T"
t1="$(date +%s)"
check $([ "$RUN_TIMED_OUT" = 1 ] && [ "$RUN_RC" = 124 ] && [ -z "$RUN_PID" ] && [ $((t1 - t0)) -lt 5 ]; echo $?) \
  "a child past the 1 s watchdog ⇒ RUN_TIMED_OUT=1, RUN_RC=124, back before the child's 5 s sleep ends" "to=$RUN_TIMED_OUT rc=$RUN_RC took=$((t1 - t0))s"
gone=1; pids="$(cat "$T/pids" 2>/dev/null)"
[ -n "$pids" ] || gone=0
for p in $pids; do wait_for_pid_gone "$p" 5 || gone=0; done
now_s="$(date +%s)"; [ "$now_s" -ge $((t0 + 7)) ] || sleep $((t0 + 7 - now_s))
check $([ "$gone" = 1 ] && [ ! -e "$T/after" ]; echo $?) \
  "the timed-out child and its sleeping grandchild are gone: the marker it would write 5 s in never appears (checked 7 s in)" \
  "pids=$pids after=$(cat "$T/after" 2>/dev/null)"

# a timed-out child's grandchild that was re-parented (its subshell parent exited) is out of
# descendants' reach: only the group kill ends it, so this proves the timeout path reaches the group.
cat > "$T/hang-detach.sh" <<'EOF'
( sleep 30 & echo "$!" > "$1/detached.pid" )
sleep 30
EOF
rm -f "$T/detached.pid"
run_watched 1 "$T" /dev/null hangd bash "$T/hang-detach.sh" "$T"
dp="$(cat "$T/detached.pid" 2>/dev/null)"
gone=0; [ -n "$dp" ] && wait_for_pid_gone "$dp" 5 >/dev/null 2>&1 && gone=1
[ "$gone" = 1 ] || { [ -z "$dp" ] || kill -KILL "$dp" 2>/dev/null; }
check $([ "$RUN_TIMED_OUT" = 1 ] && [ "$RUN_RC" = 124 ] && [ "$gone" = 1 ]; echo $?) \
  "a timed-out child's re-parented grandchild (out of descendants' reach) is gone too: the timeout kills the group" \
  "to=$RUN_TIMED_OUT rc=$RUN_RC detached=$dp gone=$gone"

echo "== K: descendants and kill_tree =="
bash -c '( sleep 30 ) & echo $! > "$1/k.child"; wait' _ "$T" &
kp=$!
WAIT_LIB_WHAT="the tree's child pid file" wait_for_cmd 5 test -s "$T/k.child"
kc="$(cat "$T/k.child" 2>/dev/null)"
d="$(descendants "$kp" | tr '\n' ' ')"
check $(case " $d" in *" $kc "*) true ;; *) false ;; esac; echo $?) "descendants lists the tree's child (and its sleep)" "root=$kp child=$kc desc=$d"
kill_tree "$kp"
gone=1; for p in $kp $kc; do wait_for_pid_gone "$p" 5 || gone=0; done
wait "$kp" 2>/dev/null
check $([ "$gone" = 1 ]; echo $?) "kill_tree ends the root and every descendant" "root=$kp child=$kc"
check $(kill_tree 999999 && [ -z "$(descendants 999999)" ]; echo $?) "kill_tree and descendants on a pid that is gone: no error, nothing listed"

echo "== T: one_line and first_line =="
check $([ "$(one_line "$(printf '  gate:\trequired  check\n   ci failed \t')")" = "gate: required check ci failed" ]; echo $?) \
  "one_line collapses whitespace runs and trims" "$(one_line "$(printf '  gate:\trequired  check\n   ci failed \t')")"
L300="$(printf 'x%.0s' $(seq 1 300))"
check $([ "$(one_line "$L300" | tr -d '\n' | wc -c | tr -d ' ')" = 200 ]; echo $?) "one_line cuts to 200 chars"
printf '\n  \r\nfirst real\r\nsecond\n' > "$T/fl"
check $([ "$(first_line "$T/fl")" = "first real" ]; echo $?) "first_line: the first non-blank line, CRs dropped" "$(first_line "$T/fl")"
check $([ -z "$(first_line "$T/no-such-file" 2>/dev/null)" ]; echo $?) "first_line on a missing file prints nothing on stdout"

echo
echo "test-run-watched-lib: $pass passed, $fail failed"
[ "$fail" -eq 0 ]
