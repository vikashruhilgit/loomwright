#!/usr/bin/env bash
# proc-env-lib.sh — find processes by a NAME=value they inherited in their environment. SOURCED (never run).
#
# WHY: when a process's parent is gone, its ppid is 1 and nothing in its parent chain says who started it. What it
# inherited at exec does: a variable set by the starter is still in its environment. That is proof of who started it.
#
#   procs_with_env <NAME=value>
#       The pid of every process of this user whose ENVIRONMENT holds exactly that entry, one per line. A process
#       that only names it in its arguments does not count. Prints nothing when nothing matches or nothing can be read.
#
# An environment can hold secrets: it is only ever piped into the match, never printed, stored or put in an argument.
#
# Honest limit: macOS hides the environment of Apple's own binaries (/bin/bash, /bin/sleep, /usr/bin/perl), so those
# are never returned there; node, a Homebrew or Xcode python and other installed programs are. Linux shows all of
# this user's processes. So a miss is "not proven", never "not ours".
# The macOS reader sees one line with a space between entries, so a value that contains spaces cannot be told from two
# entries there: pass only a value without spaces (both callers do; a session id and a run mark have none).
#
# Readers: Linux /proc/<pid>/environ, else `ps -E` (macOS). LOOMWRIGHT_PEL_PROC (tests only) names another /proc; one that
# does not exist picks the `ps -E` reader on any system. Portability: bash 3.2, BSD + GNU userland.
# Self-test: test-run-limited.sh.

procs_with_env() {
  local want="${1:-}" proc="${LOOMWRIGHT_PEL_PROC:-/proc}" f p
  case "$want" in ?*=?*) ;; *) return 0 ;; esac
  if [ -r "$proc/self/environ" ]; then
    for f in $(grep -lzxF -e "$want" "$proc"/[0-9]*/environ 2>/dev/null); do
      p="${f#"$proc"/}"; printf '%s\n' "${p%/environ}"
    done
    return 0
  fi
  # `ps -E` prints the arguments, then the environment, on one line; the second ps gives the arguments alone, and a
  # match inside them is dropped. The pattern reaches awk through ENVIRON, so no value is read as a regex.
  { ps -x -ww -o pid=,command= 2>/dev/null; echo '--env--'; ps -x -E -ww -o pid=,command= 2>/dev/null; } |
    env PEL_WANT="$want" LC_ALL=C awk '
      $0 == "--env--" { env = 1; next }
      { pid = $1; sub(/^[ ]*[0-9]+ /, "") }
      !env { args[pid] = length($0); next }
      (pid in args) { if (index(substr($0, args[pid] + 1) " ", " " ENVIRON["PEL_WANT"] " ")) print pid }'
  return 0
}
