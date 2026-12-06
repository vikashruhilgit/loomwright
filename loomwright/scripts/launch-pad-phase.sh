#!/usr/bin/env bash
# launch-pad-phase.sh — prints Launch Pad's one-line phase marker.
#
# Each Launch Pad phase ends by running this script, and its stdout is the
# phase's marker line:
#
#   ## Phase 2.5: FEASIBILITY — CAUTION
#
# Why a script and not prose: the prompt's per-phase `**Output:**` blocks were
# printed in none of three headless runs (2026-11-12), and a rule telling the
# model to print them changed nothing. A Bash call's stdout is always in the
# transcript (the tool result), so the line no longer depends on the model
# choosing to write it. The phase's full `**Output:**` block stays a template
# the model may print; this line is the part a reader can count on.
#
# USAGE
#   launch-pad-phase.sh <phase> <verdict...>
#       <phase>    one id from PHASES below (e.g. 1, 2.5, 5.5).
#       <verdict>  the phase's result in a few words (remaining args are
#                  joined with one space): e.g. `GO`, `PASS (attempt 1/3)`,
#                  `saved .supervisor/jobs/pending/x.md`. One line, at most
#                  160 characters after whitespace is collapsed.
#   launch-pad-phase.sh 7 [--files <n>] <status...>
#       Phase 7 (RESULT) only: --files is the saved brief's File Impact Map
#       file count (omit it when there is none). After the marker line it
#       records the run (RECORD below).
#   launch-pad-phase.sh --list
#       Prints the phase table, one `<id> <NAME>` per line.
#
# RECORD (phase 7 only, usage budget B): once the marker is printed, one
#   `automate-budget.sh record --kind launch-pad --ok <b> [--session <the
#   host's session id>] [--files <n>]` call — --ok true only when the
#   status (the verdict's first word, a leading `status` word skipped) is
#   `saved`. No call at all when LOOMWRIGHT_RUN_ID is set (a Launch Pad phase
#   inside /automate: the driver records the whole item) or the verdict
#   carries `budget_deferred` (a run stopped before discovery never started).
#   automate-budget.sh decides the rest (no budget source or the kill switch ⇒
#   no call; the checkout's run lock held by a live /automate run of this same
#   session — the --inline-phases /autonomous's Launch Pad, which runs in the
#   coordinator's own session with no run id — ⇒ no call, the driver records
#   the item; automate-budget.sh RUNNING STEP). Its one budget line (recorded / skipped / ERROR / failed) goes
#   to STDERR once, never stdout; a refused call (its non-zero exit) prints
#   `launch-pad-phase: budget record refused …` to stderr. The marker line and
#   the exit code never change for any of it.
#
# EXIT CODES
#   0  the marker line was printed.
#   2  refused, nothing on stdout, reason on stderr: an unknown phase id, an
#      empty verdict, a verdict over 160 characters, or --files on a phase
#      other than 7 or with no whole number. The caller fixes the call and runs
#      it again — a phase is never marked with a made-up id.
#
# Bash 3.2 / BSD-safe; no external tools beyond printf, except phase 7's
# record (sed, and automate-budget.sh with its own needs).
set -u

# The closed phase table: `<id>|<NAME>`, in run order. A new Launch Pad phase
# adds its row here and to test-launch-pad-phase.sh in the same change.
PHASES='1|VALIDATE
2|DISCOVER
2.5|FEASIBILITY
2.7|APPROACH
3|ANALYZE
4|DECOMPOSE
5|PACKAGE
5.5|PLAN REVIEW
6|SAVE
7|RESULT'

usage() {
  printf 'usage: launch-pad-phase.sh <phase> <verdict...> | --list\n' >&2
  exit 2
}

[ "$#" -ge 1 ] || usage

if [ "$1" = "--list" ]; then
  [ "$#" -eq 1 ] || usage
  printf '%s\n' "$PHASES" | while IFS='|' read -r id name; do
    printf '%s %s\n' "$id" "$name"
  done
  exit 0
fi

phase=$1
shift
name=''
known=''
while IFS='|' read -r id n; do
  if [ "$id" = "$phase" ]; then
    name=$n
    break
  fi
  known="$known $id"
done <<EOF
$PHASES
EOF

if [ -z "$name" ]; then
  # `known` is every id in PHASES (the loop ran to the end without a match).
  printf 'launch-pad-phase: unknown phase "%s" (known:%s)\n' "$phase" "$known" >&2
  exit 2
fi

files=''
if [ "${1:-}" = "--files" ]; then
  if [ "$phase" != 7 ]; then
    printf 'launch-pad-phase: --files is for phase 7 only\n' >&2
    exit 2
  fi
  case "${2:-}" in
    ''|*[!0-9]*) printf 'launch-pad-phase: --files needs a whole number\n' >&2; exit 2 ;;
  esac
  files=$2
  shift 2
fi

# Collapse every whitespace run (newlines and tabs included) to one space.
# `set -f` keeps a `*` in a verdict literal; the unquoted expansion splits.
set -f
# shellcheck disable=SC2048,SC2086
set -- $*
set +f
verdict="$*"

if [ -z "$verdict" ]; then
  printf 'launch-pad-phase: phase %s needs a verdict\n' "$phase" >&2
  exit 2
fi
if [ "${#verdict}" -gt 160 ]; then
  printf 'launch-pad-phase: verdict is %s characters; the limit is 160\n' "${#verdict}" >&2
  exit 2
fi

printf '## Phase %s: %s — %s\n' "$phase" "$name" "$verdict"

[ "$phase" = 7 ] || exit 0

# RECORD (header above): after the marker, never instead of it; exit 0 whatever happens.
# A Launch Pad phase inside /automate: the driver records the whole item, never this phase.
[ -z "${LOOMWRIGHT_RUN_ID:-}" ] || exit 0
# the word itself (`budget_deferred` or `budget_deferred:`), never a saved path that merely contains it
case " $verdict " in *" budget_deferred "*|*" budget_deferred:"*) exit 0 ;; esac
set -f
# shellcheck disable=SC2086
set -- $verdict
set +f
[ "$1" != "status" ] || [ "$#" -lt 2 ] || shift
ok=false
[ "$1" != "saved" ] || ok=true
args=(record --kind launch-pad --ok "$ok")
sid="${CLAUDE_CODE_SESSION_ID:-}"   # the host's top-level session id (no --session when unset)
[ -z "$sid" ] || args+=(--session "$sid")
[ -z "$files" ] || args+=(--files "$files")
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
out="$(bash "$here/automate-budget.sh" "${args[@]}" 2>&1 </dev/null)"
rc=$?
if [ "$rc" -ne 0 ]; then
  # exit 2 is automate-budget.sh's usage refusal (e.g. an agent-* session id; its usage text is not repeated);
  # any other code means the policy module itself did not run (missing, crashed)
  printf 'launch-pad-phase: budget record refused (exit %s): automate-budget.sh record did not run the call; nothing recorded\n' "$rc" >&2
else
  printf '%s\n' "$out" | sed -n 's/^progress=//p' >&2
fi
exit 0
