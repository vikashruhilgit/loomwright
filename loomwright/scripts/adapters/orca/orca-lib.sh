#!/usr/bin/env bash
# orca-lib.sh — the helpers the loomwright-orca adapters share, SOURCED (never run): the one copy of
# the checkout resolver and of the CLI watchdog. pr-claim.sh and usage-budget.sh (this directory) both
# source it, so the two answer the same checkout the same way and time out the same way.
#
# Sourcing defines functions and initializes the output variables below; it runs nothing, sets no shell
# option and reads no setting. Every vendor string is the CALLER's: the checkout setting's NAME and the
# hook marker come in as arguments (pr-claim.sh owns both constants and prints them from `seams`), so
# this file names none of them.
#
#   resolve_checkout <setting name> <guard tag>
#       Sets CHECKOUT and CHECKOUT_SRC (env|claim_guard|none). Read-only: the checkout is never written,
#       built, git'd or npm'd, only located. Order: the setting named <setting name> when non-empty
#       (env); else the path before /hooks/claim-guard/ in the one PreToolUse hook command ending in
#       <guard tag> in the Claude Code user settings file under $HOME ($LOOMWRIGHT_CLAUDE_SETTINGS
#       overrides the file; claim_guard), exactly one distinct non-empty checkout, needs jq; else none.
#   run_watched <seconds> <tmpdir> <stdin file> <tag> <cmd…>
#       Runs <cmd…> as a background child under a watchdog of <seconds> whole seconds (no timeout(1));
#       stdout and stderr land in <tmpdir>/<tag>.out / .err. Sets RUN_RC (124 on a timeout) and
#       RUN_TIMED_OUT (0|1); a timed-out child is killed with its whole process tree. RUN_PID holds the
#       child's pid while it runs (empty otherwise), so a caller's EXIT trap can kill_tree it. Leaves no
#       child behind.
#   kill_tree <pid>     TERM then KILL a process and every descendant.
#   descendants <pid>   every descendant pid, one per line (ps flags identical on BSD and procps).
#   one_line <text>     whitespace runs collapsed to one space, trimmed, cut to 200 chars (needs jq).
#   first_line <file>   the file's first non-blank line, CRs dropped.
#
# Portability: bash 3.2, BSD + GNU. Self-tests: test-pr-claim.sh, test-usage-budget.sh.

CHECKOUT=""; CHECKOUT_SRC=none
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

# one_line <text>: whitespace runs collapsed to one space, trimmed, cut to 200 chars.
one_line() {
  printf '%s' "$1" | jq -Rrs 'gsub("\\s+"; " ") | sub("^ "; "") | sub(" $"; "") | .[0:200] | sub(" $"; "")'
}
first_line() { tr -d '\r' <"$1" 2>/dev/null | sed -n '/[^[:space:]]/{p;q;}'; }

# run_watched <seconds> <tmpdir> <stdin file> <tag> <cmd…>: runs <cmd…> under the watchdog; stdout and
# stderr land in <tmpdir>/<tag>.out / .err. Sets RUN_RC (124 on a timeout) and RUN_TIMED_OUT. Leaves no
# child behind.
run_watched() {
  local wd="$1" dir="$2" in="$3" tag="$4" pid start
  shift 4
  RUN_TIMED_OUT=0
  "$@" <"$in" >"$dir/$tag.out" 2>"$dir/$tag.err" &
  pid=$!; RUN_PID="$pid"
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
  RUN_PID=""
  return 0
}

# resolve_checkout <setting name> <guard tag>: sets CHECKOUT and CHECKOUT_SRC (env|claim_guard|none).
# Read-only.
resolve_checkout() {
  local name="$1" tag="$2" f got
  CHECKOUT=""; CHECKOUT_SRC=none
  if [ -n "${!name:-}" ]; then
    CHECKOUT="${!name}"; CHECKOUT_SRC=env; return 0
  fi
  f="${LOOMWRIGHT_CLAUDE_SETTINGS:-}"
  if [ -z "$f" ]; then
    [ -n "${HOME:-}" ] || return 0
    f="$HOME/.claude/settings.json"
  fi
  [ -f "$f" ] && [ -r "$f" ] || return 0
  # Every PreToolUse hook command ending in the tag; the checkout is the token (quotes stripped)
  # before /hooks/claim-guard/. Exactly one distinct, non-empty checkout resolves; else nothing.
  got="$(jq -r --arg tag "$tag" --arg sq "'" '
    def token: if test($sq) then (split($sq) | last)
               elif test("\"") then (split("\"") | last)
               else (split(" ") | last) end;
    [ (.hooks.PreToolUse // []) | arrays | .[] | objects | (.hooks // []) | arrays | .[] | objects
      | .command | strings | sub("\\s+\\z"; "") | select(endswith($tag))
      | (split("/hooks/claim-guard/") | if length > 1 then (.[0] | token) else "" end) ]
    | unique | if length == 1 and .[0] != "" then .[0] else empty end' "$f" 2>/dev/null)" || got=""
  case "$got" in *"
"*) got="" ;; esac
  [ -n "$got" ] || return 0
  CHECKOUT="$got"; CHECKOUT_SRC=claim_guard
}
