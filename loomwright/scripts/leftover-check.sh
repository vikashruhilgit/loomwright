#!/usr/bin/env bash
# leftover-check.sh — Stop and SubagentStop hook: when a session or a subagent is about to stop, name the test or busy
# process it started that is still running with its parent gone, once, and send it back to stop that process itself.
#
# usage: leftover-check.sh                hook mode: the payload on stdin, one decision object on stdout
#        leftover-check.sh --stop <pid>…  stop these processes, each only if this session started it (below) and it
#                                         still is a leftover; anything else is left alone, with the reason
#
# WHY: 2026-12-26 a time limit ended npx but not the test process under it. It ran on alone, parent pid 1, at 100% CPU
# for 42 minutes, and nothing noticed.
#
# A LEFTOVER is a process of this user for which ALL of these hold:
#   parent gone   its parent is pid 1 (or the user's systemd), and the leader of its process group is gone too. A process
#                 that leads its own group made itself a daemon on purpose and never counts. A background task of the
#                 session has a live parent, so it never counts.
#   a test, or busy   its command line names a test runner (vitest, jest, pytest, `node --test`, `go test`, …), or it has
#                 used at least half a CPU over its whole life.
#   not a server  it listens on no TCP port. When that cannot be read, it does not count.
#   old enough    LOOMWRIGHT_LEFTOVER_MIN_S seconds (default 30).
#   not ours to judge   a claude process and anything run from a loomwright/ scripts folder never count (proc-registry.sh
#                 and /janitor own those).
#   PROVEN to come from this session   one process of its group (a group is only ever inherited) either
#                 - has the session's own Bash output file (`…/<session id>/tasks/<task>.output`) open for writing as
#                   stdout or stderr, or
#                 - carries CLAUDE_CODE_SESSION_ID=<session id> in its environment (proc-env-lib.sh).
#                 Not proven ⇒ left alone: the hook does not name it, and --stop answers "not proven".
# A SUBAGENT shares its session's id, so there one more thing must hold: the process started during a Bash call of THAT
# agent, by its transcript, and during no Bash call of the main thread or another agent. Otherwise nothing is said here
# and the main thread hears of it at its own stop.
#
# CONTRACT: prints exactly one JSON object and ALWAYS exits 0 in hook mode: {} (the default and every error path), or
# {"decision":"block","reason":"…"} (docs/HOOKS.md "Command-validator decision shape"). The hook itself never signals
# anything. A process is named at most once to each listener, and a turn already continued by a Stop block is never
# blocked again, so it cannot loop. A blocked agent's next reply REPLACES its last one (probed 2026-12-26), so the reason
# asks for that message again in full.
# STATE: `leftovers/<session id>` under ${LOOMWRIGHT_MACHINE_STATE_DIR:-~/.local/state/loomwright/machine}, one line per
# process named; files older than 7 days are removed. If it cannot be written, nothing is said.
# OFF: LOOMWRIGHT_MACHINE_CARE=0|off|false|no.
#
# COST: one `ps` and one jq per stop; the open files, environments and transcripts are read only once a candidate exists.
#
# Honest limits, all toward silence: an idle leftover that is not a known test runner; a server on a unix socket only that
# is busy or named like a test IS named; on macOS a process that both sent all its output elsewhere and hides its
# environment (vitest renames itself; Apple's own binaries) with no group member left to prove it; a session that ends without a Stop.
# Self-test: test-leftover-check.sh. Portability: bash 3.2, BSD + GNU userland.
set -u
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" 2>/dev/null && pwd -P)" || HERE=""
allow() { printf '{}\n'; exit 0; }
is_uint() { case "${1:-}" in ''|*[!0-9]*) return 1 ;; esac; return 0; }

# candidates <min age>: `pid pgid age cpu_s command…` of every process with its parent gone that is a test or busy
candidates() {
  ps -A -ww -o pid=,ppid=,pgid=,uid=,stat=,etime=,time=,command= 2>/dev/null |
    env LC_ALL=C awk -v min="$1" -v uid="$(id -u)" '
      function secs(t,  d, n, a, i, s) {      # [DD-]HH:MM:SS, M:SS.cc
        d = 0; if ((i = index(t, "-")) > 0) { d = substr(t, 1, i - 1); t = substr(t, i + 1) }
        n = split(t, a, ":"); s = 0; for (i = 1; i <= n; i++) s = s * 60 + a[i]
        return int(d * 86400 + s)
      }
      { p = $1; pp[p] = $2; g[p] = $3; u[p] = $4; st[p] = $5; age[p] = secs($6); cpu[p] = secs($7)
        c = $0; for (i = 1; i <= 7; i++) sub(/^[ ]*[^ ]+/, "", c); sub(/^ /, "", c); cmd[p] = c }
      END {
        if (cmd[1] ~ /(^|\/)claude( |$)/) exit      # the session is pid 1 (a container): a parent of 1 says nothing
        for (p in pp) {
          if (u[p] != uid || st[p] ~ /^Z/ || age[p] < min) continue
          if (pp[p] != 1 && cmd[pp[p]] !~ /(^|\/)systemd( |$)/) continue
          if (g[p] == p || (g[p] in pp)) continue
          c = cmd[p]
          if (c ~ /(^|\/)claude( |$)/ || c ~ /\/loomwright\/([^\/ ]+\/)?scripts\//) continue
          test = c ~ /(^|[ \/(])(vitest|jest|mocha|ava|karma|playwright|cypress|pytest|py\.test|rspec|phpunit|ctest|bats|tox|nox)([ \/).]|$)/ ||
                 c ~ / --test( |=|$)/ || c ~ / -m (pytest|unittest)( |$)/ || c ~ /(^|[ \/])(go|cargo|npm|pnpm|yarn|bun|deno|swift|dotnet|flutter|dart|mvn|gradle) (run )?test([ :]|$)/
          if (test || cpu[p] * 2 >= (age[p] > 0 ? age[p] : 1)) print p, g[p], age[p], cpu[p], substr(c, 1, 160)
        }
      }'
}

# not_listening <pids, one per line>: those that listen on no TCP port; none at all when that cannot be read
not_listening() {
  local l
  if command -v lsof >/dev/null 2>&1; then
    l="$(lsof -nP -w -a -p "$(printf '%s\n' "$1" | paste -sd, -)" -iTCP -sTCP:LISTEN -Fp 2>/dev/null | sed -n 's/^p//p')"
  elif command -v ss >/dev/null 2>&1; then
    # a listening socket of this user without a pid could be any of them; other users' normally show none. `ss -e` prints
    # no uid for root.
    l="$(ss -Hltnpe 2>/dev/null)" || return 0
    l="$(printf '%s\n' "$l" | env LC_ALL=C awk -v me="$(id -u)" '
      !NF { next }
      !/pid=[0-9]/ { u = 0; for (i = 1; i <= NF; i++) if ($i ~ /^uid:[0-9]+$/) u = substr($i, 5)
                     if (u + 0 == me + 0) exit 1; next }
      { while (match($0, /pid=[0-9]+/)) { print substr($0, RSTART + 4, RLENGTH - 4); $0 = substr($0, RSTART + RLENGTH) } }')" || return 0
  else return 0; fi
  printf '%s\n' "$1" | grep -vxF -e "${l:-none}"
}

# proven_groups <session id> <pgids, one per line>: the groups with a member proven to come from the session
proven_groups() {
  local pids
  pids="$( {
    procs_with_env "CLAUDE_CODE_SESSION_ID=$1"
    lsof -nP -w -a -g "$(printf '%s\n' "$2" | paste -sd, -)" -d 1,2 -Fpan 2>/dev/null |
      env SID="$1" awk '/^p/ { p = substr($0, 2) } /^a/ { a = substr($0, 2) }
        /^n/ { i = index($0, "/" ENVIRON["SID"] "/tasks/"); if (i && $0 ~ /\.output$/ && a ~ /[wu]/) print p }'
  } )"
  [ -n "$pids" ] || return 0
  ps -A -o pid=,pgid= 2>/dev/null | env PIDS="$pids" GS="$2" awk '
    BEGIN { n = split(ENVIRON["PIDS"], a, "\n"); for (i = 1; i <= n; i++) own[a[i]] = 1
            n = split(ENVIRON["GS"], b, "\n"); for (i = 1; i <= n; i++) want[b[i]] = 1 }
    ($1 in own) && ($2 in want) && !seen[$2]++ { print $2 }'
}

# leftovers <session id> <min age>: the candidates that are no server and are proven to come from the session
leftovers() {
  local c keep gs
  case "$1" in ''|*[!A-Za-z0-9_-]*) return 0 ;; esac
  c="$(candidates "$2")"; [ -n "$c" ] || return 0
  keep="$(not_listening "$(printf '%s\n' "$c" | cut -d' ' -f1)")"; [ -n "$keep" ] || return 0
  c="$(printf '%s\n' "$c" | env K="$keep" awk 'BEGIN { n = split(ENVIRON["K"], a, "\n"); for (i = 1; i <= n; i++) k[a[i]] = 1 } $1 in k')"
  gs="$(proven_groups "$1" "$(printf '%s\n' "$c" | cut -d' ' -f2 | sort -u)")"; [ -n "$gs" ] || return 0
  printf '%s\n' "$c" | env K="$gs" awk 'BEGIN { n = split(ENVIRON["K"], a, "\n"); for (i = 1; i <= n; i++) k[a[i]] = 1 } $2 in k'
}

# during_bash <epoch> <transcript>…: exit 0 when some Bash call in them was running at that second. A call with no
# result yet counts as still running.
during_bash() {
  local at="$1"; shift
  cat -- "$@" 2>/dev/null | jq -Rn --argjson at "$at" '
    def ep: sub("\\.[0-9]+"; "") | fromdateiso8601;
    reduce (inputs | fromjson? | select(type == "object" and (.message.content? | type) == "array")) as $l ({};
      reduce $l.message.content[] as $b (.;
        if $b.type == "tool_use" and $b.name == "Bash" then .[$b.id].s = ($l.timestamp | ep)
        elif $b.type == "tool_result" and has($b.tool_use_id) then .[$b.tool_use_id].e = ($l.timestamp | ep)
        else . end))
    | any(.[]; .s - 1 <= $at and $at <= ((.e // now) + 1)) | if . then empty else error("no") end' >/dev/null 2>&1
}

# why_not <pid>: why --stop leaves it alone
why_not() {
  if ! is_uint "$1" || ! ps -o pid= -p "$1" >/dev/null 2>&1; then echo "it is not running"
  elif ! candidates 0 | grep "^$1 " >/dev/null; then echo "it is not a leftover (its parent lives, it is a daemon, or it is neither a test nor busy)"
  elif ! not_listening "$1" | grep . >/dev/null; then echo "it is a server, or that could not be checked"
  else echo "not proven: nothing shows that this session started it"; fi
}

[ -n "$HERE" ] && [ -r "$HERE/proc-env-lib.sh" ] && . "$HERE/proc-env-lib.sh" || allow

if [ "${1:-}" = --stop ]; then
  shift; [ "$#" -gt 0 ] || { echo "leftover-check: --stop needs a pid" >&2; exit 2; }
  . "$HERE/run-watched-lib.sh" || exit 2
  L="$(leftovers "${CLAUDE_CODE_SESSION_ID:-}" 0)"; rc=0
  for p in "$@"; do
    if is_uint "$p" && printf '%s\n' "$L" | grep "^$p " >/dev/null; then
      kill_tree "$p"
      if ps -o stat= -p "$p" 2>/dev/null | grep -v '^Z' >/dev/null; then echo "leftover-check: $p is still running"; rc=1
      else echo "leftover-check: stopped $p"; fi
    else echo "leftover-check: left $p alone: $(why_not "$p")"; rc=1; fi
  done
  exit "$rc"
fi

case "${LOOMWRIGHT_MACHINE_CARE:-}" in 0|off|false|no) allow ;; esac
command -v jq >/dev/null 2>&1 || allow
F="$(jq -r 'if type != "object" or .stop_hook_active == true then empty else
  [.hook_event_name, .session_id, .agent_id, .agent_transcript_path, .transcript_path]
  | map((. // "") | tostring | gsub("[\u001f\n]"; "")) | join("\u001f") end' 2>/dev/null)" || allow
IFS="$(printf '\037')" read -r EV SID AGENT ATP TP <<<"$F"
case "$EV" in Stop) WHO=main ;; SubagentStop) WHO="$AGENT"; [ -n "$AGENT" ] && [ -f "$ATP" ] || allow ;; *) allow ;; esac
MIN="${LOOMWRIGHT_LEFTOVER_MIN_S:-30}"; is_uint "$MIN" || MIN=30
L="$(leftovers "$SID" "$MIN")"; [ -n "$L" ] || allow

DIR="${LOOMWRIGHT_MACHINE_STATE_DIR:-${HOME:-/nonexistent}/.local/state/loomwright/machine}/leftovers"
SEEN="$DIR/$SID"
mkdir -p "$DIR" 2>/dev/null && { : >>"$SEEN"; } 2>/dev/null || allow
find "$DIR" -type f -mtime +7 -exec rm -f {} + 2>/dev/null
NOW="$(date +%s)"; LIST=""; NAMED=""
while read -r pid pg age cpu cmd; do
  key="$WHO $pid $(env LC_ALL=C TZ=UTC0 ps -o lstart= -p "$pid" 2>/dev/null | tr -s ' ')"
  grep -qxF -e "$key" "$SEEN" && continue
  if [ "$WHO" != main ]; then
    at=$((NOW - age)); others=()
    for f in "$TP" "${ATP%/*}"/*.jsonl; do [ -f "$f" ] && [ "$f" != "$ATP" ] && others+=("$f"); done
    during_bash "$at" "$ATP" || continue
    [ "${#others[@]}" -eq 0 ] || ! during_bash "$at" "${others[@]}" || continue
  fi
  printf '%s\n' "$key" >>"$SEEN" 2>/dev/null || continue
  LIST="$LIST
- pid $pid, running for ${age}s, ${cpu}s of CPU: $cmd"
  NAMED="$NAMED $pid"
done <<<"$L"
[ -n "$NAMED" ] || allow
jq -n -c --arg l "$LIST" --arg p "$NAMED" --arg s "$HERE/leftover-check.sh" '{decision: "block", reason:
  ("Still running after the command that started it has gone:" + $l
 + "\nThis is checked, not guessed: a command of this session started it, perhaps through a script or npx."
 + "\nStop it now, unless you left it running on purpose: bash \"" + $s + "\" --stop" + $p + "\n(That command checks again and "
 + "touches nothing else; this is said once.) Then finish by repeating your previous message in full, any result block unchanged, because your "
 + "next reply replaces it. Add one line on what you stopped or kept.")}' 2>/dev/null || allow
exit 0
