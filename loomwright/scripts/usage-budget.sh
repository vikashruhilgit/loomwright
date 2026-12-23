#!/usr/bin/env bash
# usage-budget.sh — Loomwright's one reader of the usage budget: it asks the owner-set command named by
# LOOMWRIGHT_BUDGET_CMD (or nothing, when none is set) one budget question and prints the answer as one
# normalized line. This is the ONLY code in loomwright/ that runs a budget command. Core code calls it
# directly (automate-budget.sh's SHIM=); scripts/adapters/usage-budget.sh is a one-line exec of it for
# callers that still name that path. The command's protocol (its input and output) is specified in
# docs/ARCHITECTURE_CONTRACTS.md §"Portability" (the usage-budget paragraph); this header is the
# authority for this reader's line, its settings and its own answers.
#
# USAGE:
#   usage-budget.sh <command> [flags…]   ask the budget command (fit, estimate, plan, record, status, …;
#                                        the command and its flags are passed verbatim)
#   usage-budget.sh seams                print the setting NAMES tests and core read (SEAMS), no call
#   usage-budget.sh configured           is a budget command set here? one line, no call (CONFIGURED)
#
# OUTPUT — a fail-SAFE reader: exactly ONE stdout line and exit 0 on EVERY path, never a non-zero exit:
#   verdict=<v> fit_count=<n> binding=<b> resume_at=<iso> source=<src> estimate_pct=<p> confidence=<c>
#   samples=<n> remaining_pct=<p> exit=<rc> reason=<one line>
# (one line; wrapped here). `reason=` is always LAST and runs to the end of the line (it may hold spaces);
# every other value is one token with no whitespace, `null` when absent. Fields:
#   verdict        decided by the command's EXIT CODE, never by its JSON: 0 ⇒ fits (success for estimate /
#                  plan), 10 ⇒ does-not-fit, 20 ⇒ unknown, 2 ⇒ error (caller misuse, whatever its stdout).
#                  Unknown also for: any other exit code, a watchdog timeout, an exit 0 or 10 whose stdout is
#                  not exactly one JSON object, no command set, a command that is not an executable regular
#                  file, and the kill switch. For `record` (append one finished unit's actuals to the
#                  command's history) exit 0 ⇒ recorded instead of fits and exit 10 ⇒ unknown; exit 2 stays
#                  error and every other path stays unknown, with exit=.
#   fit_count, binding, resume_at, estimate_pct, confidence, samples, remaining_pct
#                  the command's JSON fitCount, binding, resumeAt, estimatePct, confidence, samples and
#                  remainingTodayPct, read only when stdout is exactly one JSON object; else null.
#   source         cmd once the command is about to run (it ran, timed out, or no temp dir could be made);
#                  none when no command was asked (none set, not runnable, the kill switch, a fault).
#   exit           the command's exit code; 124 after a watchdog kill; null when it did not run.
#   reason         the JSON `reason` (exit 0 / 10 / 20), else `exit <rc>`; for exit 2 the first stderr
#                  line; for another code `crash: exit <rc>` plus the first stderr line; `unparseable output`
#                  for an exit 0 / 10 without exactly one JSON object; a watchdog kill says timeout; `no
#                  budget command: LOOMWRIGHT_BUDGET_CMD …` naming the cause when none is set or it is not
#                  runnable; `off (LOOMWRIGHT_BUDGET=off)`.
# A caller that reads EMPTY output treats it as unknown (its own empty_output reason). The one exception to
# exit 0 is a signal: TERM / INT / HUP end it with 143 / 130 / 129 and no line, after killing the command's
# process tree and removing the temp dir. On every path the command runs as the leader of its own process
# group, and whatever is left in that group is killed before the answer is read, so nothing it backgrounded
# outlives the reader; a SIGKILL to the reader (or its group) cannot run that cleanup, and the command, in
# its own group, then outlives it (run-watched-lib.sh's header).
#
# ENV (this header is the authority for the settings this reader reads):
#   LOOMWRIGHT_BUDGET_CMD          the path of the owner's budget command: an executable regular file, run
#                                  DIRECTLY (no shell, never word-split; a value with no `/` is a file in the
#                                  current directory, never a PATH lookup) as `<file> <command> [flags…]`,
#                                  stdin /dev/null, the environment inherited. Unset or empty ⇒ no budget.
#   LOOMWRIGHT_BUDGET_WATCHDOG_S   the command watchdog in whole seconds, 1-999 (default 20; no timeout(1)).
#   LOOMWRIGHT_BUDGET              `off` ⇒ no command runs: verdict=unknown, reason off (the owner's kill
#                                  switch; callers skip the check before asking, this is the backstop).
# Loomwright never writes, builds or inspects the command; it only runs it.
#
# CONFIGURED (`configured`, exit 0, no call): `configured=yes|no source=<src> reason=<one line>`. no
# (source=none) when LOOMWRIGHT_BUDGET_CMD is unset or empty; yes otherwise — source=cmd when it names an
# executable regular file, source=none with the cause when it does not (a mis-set command must read unknown
# and be logged, never silently off). Callers ask this BEFORE any budget question: `no` ⇒ the check is off
# for that boundary, exactly like the kill switch. An internal fault (run-watched-lib.sh unreadable) or the
# kill switch prints its `verdict=` line instead; a caller that reads no `configured=` line asks as before,
# so the fault stays loud (unknown).
#
# SEAMS (`seams`, exit 0, no call): three `key=value` lines — env_cmd, env_watchdog and env_switch (the
# three setting NAMES above). Core tests read the names from here.
#
# Self-test: test-usage-budget.sh. Portability: bash 3.2, BSD + GNU.

set -u
export LC_ALL=C

ENV_CMD_NAME='LOOMWRIGHT_BUDGET_CMD'
ENV_WATCHDOG_NAME='LOOMWRIGHT_BUDGET_WATCHDOG_S'
ENV_SWITCH_NAME='LOOMWRIGHT_BUDGET'
WATCHDOG_DEFAULT_S=20

# The watchdog helpers (run_watched, kill_tree, one_line, first_line) are core's one copy, sourced from
# this directory. A lib that cannot load is checked below (an unknown line, never a crash).
RW_LIB="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/run-watched-lib.sh"
# shellcheck source=run-watched-lib.sh disable=SC1091
[ -f "$RW_LIB" ] && . "$RW_LIB" 2>/dev/null

TMPD=""
cleanup() {
  if [ -n "${RUN_PID:-}" ]; then kill_tree "$RUN_PID"; kill_group "$RUN_PID"; fi
  if [ -n "$TMPD" ]; then rm -rf "$TMPD"; fi
}
trap cleanup EXIT
# A signal ends the reader THROUGH the EXIT trap, so a running command's tree and the temp dir go with it.
trap 'exit 143' TERM
trap 'exit 130' INT
trap 'exit 129' HUP

# flat <text>: one line, at most 200 chars (run-watched-lib.sh's one_line; without jq or the lib, a tr/cut
# fallback).
flat() {
  if command -v jq >/dev/null 2>&1 && type one_line >/dev/null 2>&1; then one_line "$1"
  else printf '%s' "$1" | tr -s '\t\r\n ' '    ' | sed 's/^ //; s/ $//' | cut -c1-200; fi
}

SRC=none
NULL_FIELDS='fit_count=null binding=null resume_at=null source=%s estimate_pct=null confidence=null samples=null remaining_pct=null'
# emit <verdict> <reason> [exit]: the one normalized line, then exit 0. The JSON fields come from
# $TMPD/cli.out when it holds exactly one JSON object (and jq is present); else null.
emit() {
  local verdict="$1" why rc="${3:-null}" fields=""
  if [ -n "$TMPD" ] && [ -s "$TMPD/cli.out" ] && command -v jq >/dev/null 2>&1; then
    fields="$(jq -rs --arg src "$SRC" '
      def tok: if (type == "number" or type == "string" or type == "boolean")
               then (tostring | gsub("\\s+"; "_") | if . == "" then "null" else . end) else "null" end;
      if length == 1 and (.[0] | type == "object") then .[0]
        | "fit_count=\(.fitCount | tok) binding=\(.binding | tok) resume_at=\(.resumeAt | tok) source=\($src) estimate_pct=\(.estimatePct | tok) confidence=\(.confidence | tok) samples=\(.samples | tok) remaining_pct=\(.remainingTodayPct | tok)"
      else empty end' <"$TMPD/cli.out" 2>/dev/null)" || fields=""
  fi
  # shellcheck disable=SC2059  # NULL_FIELDS is this file's own constant format
  [ -n "$fields" ] || fields="$(printf "$NULL_FIELDS" "$SRC")"
  why="$(flat "$2")"
  [ -n "$why" ] || why="exit $rc"
  printf 'verdict=%s %s exit=%s reason=%s\n' "$verdict" "$fields" "$rc" "$why"
  exit 0
}

# not_runnable <path>: why the path is not an executable regular file (one phrase, never the path itself).
not_runnable() {
  if [ ! -e "$1" ] && [ ! -L "$1" ]; then echo "names no file"
  elif [ -d "$1" ]; then echo "names a directory"
  elif [ ! -f "$1" ]; then echo "is not a regular file"
  else echo "is not executable"; fi
}

case "${1:-}" in
  seams)
    printf 'env_cmd=%s\nenv_watchdog=%s\nenv_switch=%s\n' "$ENV_CMD_NAME" "$ENV_WATCHDOG_NAME" "$ENV_SWITCH_NAME"
    exit 0 ;;
  '') emit error "usage: usage-budget.sh <command> [flags…] | seams | configured" ;;
esac

[ "${!ENV_SWITCH_NAME:-}" != off ] || emit unknown "off ($ENV_SWITCH_NAME=off)"
type run_watched >/dev/null 2>&1 || emit unknown "no budget reader: run-watched-lib.sh did not load"

CMD="${!ENV_CMD_NAME:-}"
# a value with no `/` is a file here, never a PATH lookup: the command is run as the file the test checked
case "$CMD" in ''|*/*) ;; *) CMD="./$CMD" ;; esac
if [ "${1:-}" = configured ]; then
  [ -n "$CMD" ] || { printf 'configured=no source=none reason=no budget command: %s is not set\n' "$ENV_CMD_NAME"; exit 0; }
  if [ -f "$CMD" ] && [ -x "$CMD" ]; then printf 'configured=yes source=cmd reason=budget command set\n'
  else printf 'configured=yes source=none reason=no budget command: %s %s\n' "$ENV_CMD_NAME" "$(not_runnable "$CMD")"; fi
  exit 0
fi
[ -n "$CMD" ] || emit unknown "no budget command: $ENV_CMD_NAME is not set"
[ -f "$CMD" ] && [ -x "$CMD" ] || emit unknown "no budget command: $ENV_CMD_NAME $(not_runnable "$CMD")"
SRC=cmd

WATCHDOG_S="$WATCHDOG_DEFAULT_S"
case "${!ENV_WATCHDOG_NAME:-}" in
  [1-9]|[1-9][0-9]|[1-9][0-9][0-9]) WATCHDOG_S="${!ENV_WATCHDOG_NAME}" ;;
esac

TMPD="$(mktemp -d "${TMPDIR:-/tmp}/usage-budget.XXXXXX" 2>/dev/null)" || TMPD=""
[ -n "$TMPD" ] || emit unknown "no temp dir"

# --reap-leftovers: a budget query must leave nothing running behind it (ARCHITECTURE_CONTRACTS.md, the
# command protocol), so whatever the command left in its group is ended even when it exits on its own
run_watched --reap-leftovers "$WATCHDOG_S" "$TMPD" /dev/null cli "$CMD" "$@"
# a killed command's partial output is never read
[ "$RUN_TIMED_OUT" != 1 ] || { rm -f "$TMPD/cli.out"; emit unknown timeout 124; }

json_reason() {
  command -v jq >/dev/null 2>&1 || return 0
  jq -rs 'if length == 1 and (.[0] | type == "object") then (.[0].reason | strings) else empty end' \
    <"$TMPD/cli.out" 2>/dev/null
}
# one_object: stdout is exactly one JSON object (true without jq: then the exit code alone decides)
one_object() {
  command -v jq >/dev/null 2>&1 || return 0
  jq -es 'length == 1 and (.[0] | type == "object")' <"$TMPD/cli.out" >/dev/null 2>&1
}
ERR1="$(first_line "$TMPD/cli.err")"
# record is not a fit question: exit 0 ⇒ recorded, and a 10 is just another non-zero exit (unknown)
OK_VERDICT=fits NOFIT_VERDICT=does-not-fit
[ "${1:-}" != record ] || { OK_VERDICT=recorded; NOFIT_VERDICT=unknown; }
case "$RUN_RC" in 0|10) one_object || emit unknown "unparseable output" "$RUN_RC" ;; esac
case "$RUN_RC" in
  0) emit "$OK_VERDICT" "$(json_reason)" 0 ;;
  10) emit "$NOFIT_VERDICT" "$(json_reason)" 10 ;;
  20) emit unknown "$(json_reason)" 20 ;;
  2) emit error "$ERR1" 2 ;;
  *) emit unknown "crash: exit $RUN_RC${ERR1:+: $ERR1}" "$RUN_RC" ;;
esac
