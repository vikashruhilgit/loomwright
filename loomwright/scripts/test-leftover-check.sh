#!/usr/bin/env bash
# test-leftover-check.sh — leftover-check.sh against real, sleeping stand-in processes started the way a Bash tool call
# starts them: a shell that leads its own process group, its output going to `…/<session id>/tasks/<id>.output`, and gone
# by the time the hook runs. Offline; nothing outside this test's own processes is ever named or signalled.
#
# Covers:
#   L. THE LIVE CASE (2026-12-26): a time limit ended the wrapper only; the test process is named at stop, once, and
#      --stop ends it.
#   Q. what is never named: a server that listens, an idle process that is no test, a process whose parent lives, a daemon
#      that leads its own group, another session's leftover, one too young, one run from a loomwright/ scripts folder.
#   B. a busy process that is no test runner is named. O. the output-file proof alone (no session id in the environment).
#   N. no lsof, so ports come from `ss`: a listening socket of this user without a pid means "cannot tell", another user's
#      does not; a pid that `ss` shows is a server.
#   S. --stop refuses a server, another session's leftover and a pid that is no leftover.
#   A. subagents: named to the agent whose Bash call started it; not when another agent had a call running too, nor when
#      none of its own was.
#   H. always one JSON object, exit 0: a continued turn, opt-out, bad payloads, an unwritable state dir; hooks.json wires it.
# Exit 0 = all pass, 1 = any failure.
. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/hermetic-test-env.sh"
set -uo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SUT="$HERE/leftover-check.sh"
. "$HERE/wait-lib.sh"
pass=0; fail=0
check() { if [ "$1" = 0 ]; then echo "  ok: $2"; pass=$((pass+1)); else echo "  FAIL: $2${3:+ — $3}"; fail=$((fail+1)); fi; }
T="$(cd "$(mktemp -d)" && pwd -P)"; PIDS=""
cleanup() { local p; for p in $PIDS; do kill -KILL "$p" 2>/dev/null; done; rm -rf "$T"; }
trap cleanup EXIT
unset LOOMWRIGHT_MACHINE_CARE
export LOOMWRIGHT_MACHINE_STATE_DIR="$T/state" LOOMWRIGHT_LEFTOVER_MIN_S=0
SID="lo-test-$$"; OTHER="lo-other-$$"
mkdir -p "$T/$SID/tasks" "$T/$OTHER/tasks"
# the stand-ins: python under a test runner's name (a copied system binary would not start on macOS)
cat > "$T/vitest.py" <<'EOF'
import time; time.sleep(120)
EOF
cat > "$T/idle.py" <<'EOF'
import time; time.sleep(120)
EOF
cat > "$T/spin.py" <<'EOF'
import time
end = time.time() + 20
while time.time() < end: pass
EOF
cat > "$T/server.py" <<'EOF'
import socket, sys, time
s = socket.socket(); s.bind(("127.0.0.1", 0)); s.listen(1)
open(sys.argv[1], "w").write("up"); time.sleep(120)
EOF
mkdir -p "$T/loomwright/scripts"; cp "$T/vitest.py" "$T/loomwright/scripts/vitest.py"

# bash_call <session id> <pid file> <script>: run <script> as one Bash tool call of that session; it writes pids
bash_call() {
  env -u CLAUDE_CODE_SESSION_ID ${WITH_ENV:+CLAUDE_CODE_SESSION_ID="$1"} python3 - "$T/$1/tasks/t$RANDOM.output" "$3" "$2" "$T" <<'EOF'
import os, subprocess, sys
out = open(sys.argv[1], "w")
subprocess.call(["bash", "-c", sys.argv[2], "_", sys.argv[3], sys.argv[4]], stdin=subprocess.DEVNULL, stdout=out, stderr=out, start_new_session=True)
EOF
  PIDS="$PIDS $(tr '\n' ' ' < "$2")"
}
hook() { printf '{"hook_event_name":"%s","session_id":"%s"%s}' "$1" "$2" "${3:-}" | bash "$SUT"; }
named() { printf '%s' "$1" | jq -e --arg p "$2" '.decision == "block" and (.reason | contains("- pid " + $p + ","))' >/dev/null; }
alive() { kill -0 "$1" 2>/dev/null; }

echo "== L: the live case =="
cat > "$T/npx.sh" <<'EOF'
python3 "$2/vitest.py" & echo $! > "$1"; wait
EOF
bash_call "$SID" "$T/l" "perl -e 'alarm 1; exec @ARGV' bash '$T/npx.sh' \"\$1\" \"\$2\""
P="$(cat "$T/l")"; check $(alive "$P"; echo $?) "the limit ended the wrapper and the test process stayed"
O="$(hook Stop "$SID")"; check $(named "$O" "$P"; echo $?) "it is named at stop" "$O"
check $(printf '%s' "$O" | jq -e --arg p "$P" '.reason | contains("--stop " + $p) and contains("repeating your previous message in full")' >/dev/null; echo $?) "with the command that stops it, and the request to repeat the message"
check $([ "$(hook Stop "$SID")" = '{}' ]; echo $?) "it is said once"
check $(alive "$P"; echo $?) "the hook itself stopped nothing"
O="$(CLAUDE_CODE_SESSION_ID="$OTHER" bash "$SUT" --stop "$P")"; RC=$?; check $([ "$RC" = 1 ] && alive "$P" && [ "${O#*alone: not proven}" != "$O" ]; echo $?) "S: --stop from another session answers not proven and stops nothing" "$O"
O="$(CLAUDE_CODE_SESSION_ID="$SID" bash "$SUT" --stop "$P")"; RC=$?; check $([ "$RC" = 0 ] && wait_for_pid_gone "$P" 5; echo $?) "S: --stop from this session ends it" "rc=$RC $O"

echo "== Q: what is never named =="
bash_call "$SID" "$T/q" '
python3 "$2/server.py" "$2/up" vitest & echo $! > "$1"
python3 "$2/idle.py" & echo $! >> "$1"
python3 -c "import os,sys; os.setsid(); os.execvp(\"python3\", [\"python3\", sys.argv[1]])" "$2/vitest.py" & echo $! >> "$1"
python3 "$2/loomwright/scripts/vitest.py" & echo $! >> "$1"
until [ -e "$2/up" ]; do sleep 0.1; done
'
wait_for_cmd 10 test -e "$T/up"
O="$(hook Stop "$SID")"; check $([ "$O" = '{}' ]; echo $?) "a listening server even under a test runner's name, an idle non-test, a daemon in its own group, a loomwright script" "$O"
SRV="$(head -1 "$T/q")"; check $(alive "$SRV"; echo $?) "the server is still up"
O="$(CLAUDE_CODE_SESSION_ID="$SID" bash "$SUT" --stop "$SRV" $$)"; RC=$?
check $([ "$RC" = 1 ] && alive "$SRV" && printf '%s' "$O" | jq -Rse 'contains("it is a server") and contains("not a leftover")' >/dev/null; echo $?) "S: --stop leaves a server and a live process alone, and says why" "$O"
( exec 1>"$T/$SID/tasks/live.output" 2>&1; python3 "$T/vitest.py" & echo $! > "$T/lp"; wait ) & sleep 1   # fixed-sleep-ok: gives the hook a live parent to see; the assertion is that nothing is named
PIDS="$PIDS $(cat "$T/lp")"; O="$(hook Stop "$SID")"; check $([ "$O" = '{}' ]; echo $?) "a test whose parent is alive" "$O"
kill -KILL "$(cat "$T/lp")"
bash_call "$OTHER" "$T/o" 'python3 "$2/vitest.py" & echo $! > "$1"'; P="$(cat "$T/o")"
O="$(hook Stop "$SID")"; check $([ "$O" = '{}' ]; echo $?) "another session's leftover" "$O"
O="$(LOOMWRIGHT_LEFTOVER_MIN_S=600 hook Stop "$OTHER")"; check $([ "$O" = '{}' ]; echo $?) "one younger than the minimum age" "$O"
O="$(hook Stop "$OTHER")"; check $(named "$O" "$P"; echo $?) "O: that session hears of it, by its output file alone" "$O"

echo "== B: busy, and the environment proof =="
WITH_ENV=1 bash_call "$SID" "$T/b" 'python3 "$2/spin.py" >/dev/null 2>&1 & echo $! > "$1"'; P="$(cat "$T/b")"
sleep 3   # fixed-sleep-ok: lets the busy stand-in use up measurable CPU time
O="$(hook Stop "$SID")"; check $(named "$O" "$P"; echo $?) "a busy process that is no test runner, all output elsewhere, is named by its environment" "$O"
kill -KILL "$P"

echo "== N: no lsof, ports from ss =="
mkdir "$T/bin"; for c in bash env ps awk grep sed cut paste sort tr id jq date find mkdir dirname cat; do ln -s "$(command -v "$c")" "$T/bin/$c"; done
# the stand-in ss: the lines in $T/ss, with the uid/ino/sk details only when asked for them, as the real one does
cat > "$T/bin/ss" <<EOF
#!/bin/sh
case "\$1" in -*e*) cat "$T/ss" ;; *) sed 's/ uid:.*//; s/ ino:.*//' "$T/ss" ;; esac
EOF
chmod +x "$T/bin/ss"; ME="$(id -u)"
WITH_ENV=1 bash_call "$SID" "$T/n" 'python3 "$2/vitest.py" >/dev/null 2>&1 & echo $! > "$1"'; P="$(cat "$T/n")"
ss_says() { printf 'LISTEN 0 128 127.0.0.1:%s 0.0.0.0:*%s ino:7 sk:1 <->\n' "$@" > "$T/ss"; }
ss_says 80 " users:((\"x\",pid=1,fd=3)) uid:$ME" 81 " uid:$ME"
O="$(PATH="$T/bin" hook Stop "$SID")"; check $([ "$O" = '{}' ]; echo $?) "this user's listening socket without a pid: cannot tell, nothing named" "$O"
ss_says 80 " users:((\"x\",pid=1,fd=3),(\"y\",pid=$P,fd=3)) uid:$ME"
O="$(PATH="$T/bin" hook Stop "$SID")"; check $([ "$O" = '{}' ]; echo $?) "the second pid on a socket's line is a server too" "$O"
# another user: a uid that starts with this one, one that this one starts with, and root (no uid shown)
OTHERS=(81 " uid:${ME}1"); [ "${#ME}" -lt 2 ] || OTHERS+=(82 " uid:${ME%?}"); [ "$ME" = 0 ] || OTHERS+=(22 "")
ss_says 80 " users:((\"x\",pid=1,fd=3)) uid:$ME" "${OTHERS[@]}"
O="$(PATH="$T/bin" hook Stop "$SID")"; check $(named "$O" "$P"; echo $?) "other users' sockets without a pid: the leftover is still named" "$O"
kill -KILL "$P"

echo "== A: subagents =="
mkdir -p "$T/subagents"; iso() { python3 -c 'import sys,time; print(time.strftime("%Y-%m-%dT%H:%M:%S.000Z", time.gmtime(time.time() + int(sys.argv[1]))))' "$1"; }
call_log() { # call_log <file> <start offset> <end offset>
  jq -nc --arg s "$(iso "$2")" --arg e "$(iso "$3")" '{type:"assistant",timestamp:$s,message:{content:[{type:"tool_use",id:"t1",name:"Bash"}]}}, {type:"user",timestamp:$e,message:{content:[{type:"tool_result",tool_use_id:"t1"}]}}' > "$1"; }
bash_call "$SID" "$T/a" 'python3 "$2/vitest.py" & echo $! > "$1"'; P="$(cat "$T/a")"
sub() { hook SubagentStop "$SID" ",\"agent_id\":\"$1\",\"agent_transcript_path\":\"$T/subagents/agent-$1.jsonl\",\"transcript_path\":\"$T/main.jsonl\""; }
call_log "$T/main.jsonl" -500 -400; call_log "$T/subagents/agent-a1.jsonl" -5 1; call_log "$T/subagents/agent-a2.jsonl" -300 -200
O="$(sub a2)"; check $([ "$O" = '{}' ]; echo $?) "not named to an agent with no Bash call at that moment" "$O"
call_log "$T/subagents/agent-a3.jsonl" -5 1
O="$(sub a1)"; check $([ "$O" = '{}' ]; echo $?) "not named while another agent had a call running too" "$O"
rm "$T/subagents/agent-a3.jsonl"
O="$(sub a1)"; check $(named "$O" "$P"; echo $?) "named to the agent whose call started it" "$O"
O="$(hook Stop "$SID")"; check $(named "$O" "$P"; echo $?) "and to the main thread if the agent left it" "$O"

echo "== H: always one object, exit 0 =="
rm -rf "$T/state"
O="$(hook Stop "$SID" ',"stop_hook_active":true')"; check $([ "$O" = '{}' ]; echo $?) "a turn already continued" "$O"
O="$(LOOMWRIGHT_MACHINE_CARE=0 hook Stop "$SID")"; check $([ "$O" = '{}' ]; echo $?) "opt-out" "$O"
: > "$T/file"; O="$(LOOMWRIGHT_MACHINE_STATE_DIR="$T/file" hook Stop "$SID")"; check $([ "$O" = '{}' ]; echo $?) "a state dir that cannot be written: silent, never repeated" "$O"
for pl in '' 'x' '[]' '{"hook_event_name":"Stop"}' '{"hook_event_name":"Stop","session_id":"../x"}' '{"hook_event_name":"SubagentStop","session_id":"s"}'; do
  O="$(printf '%s' "$pl" | bash "$SUT")"; RC=$?; check $([ "$RC" = 0 ] && [ "$O" = '{}' ]; echo $?) "payload '$pl'" "rc=$RC $O"
done
O="$(hook Stop "$SID")"; check $(named "$O" "$P"; echo $?) "control: the same leftover is named again with fresh state" "$O"
check $(jq -e '[.hooks.Stop, .hooks.SubagentStop | map(.hooks[].command | select(contains("leftover-check.sh"))) | length] == [1, 1]' "$HERE/../hooks/hooks.json" >/dev/null; echo $?) "hooks.json runs it on both events"

echo "test-leftover-check: $pass passed, $fail failed"
[ "$fail" = 0 ]
