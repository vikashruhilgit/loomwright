#!/usr/bin/env bash
# usage-budget.sh — Loomwright's one caller of the loomwright-orca usage-budget CLI (docs/BUDGET.md v1,
# "The `budget` CLI"): `node <checkout>/<BUDGET_REL> <command> [flags]`. This is the ONLY code in
# loomwright/ that runs that CLI. Core code reaches it through the vendor-neutral shim
# scripts/adapters/usage-budget.sh (an exec, nothing added), so no file outside adapters/ names Orca.
#
# USAGE:
#   usage-budget.sh <command> [flags…]   ask the CLI (fit, estimate, plan, record, status, …; flags verbatim)
#   usage-budget.sh seams                print the setting NAMES and paths tests and core read (SEAMS), no call
#   usage-budget.sh configured           is a budget source configured here? one line, no CLI call (CONFIGURED)
#
# OUTPUT — a fail-SAFE reader: exactly ONE stdout line and exit 0 on EVERY path, never a non-zero exit:
#   verdict=<v> fit_count=<n> binding=<b> resume_at=<iso> source=<src> estimate_pct=<p> confidence=<c>
#   samples=<n> remaining_pct=<p> exit=<rc> reason=<one line>
# (one line; wrapped here). `reason=` is always LAST and runs to the end of the line (it may hold spaces);
# every other value is one token with no whitespace, `null` when absent. Fields:
#   verdict        decided by the CLI's EXIT CODE, never by its JSON: 0 ⇒ fits (success for estimate / plan),
#                  10 ⇒ does-not-fit, 20 ⇒ unknown, 2 ⇒ error (caller misuse), any other code, a watchdog
#                  timeout, a resolved checkout with no runnable CLI, or the kill switch ⇒ unknown. NO checkout
#                  resolved at all ⇒ off: no budget source is configured on this machine, which is "no budget",
#                  not an unknown reading (a user who never installed one is never throttled). For `record`
#                  (append one finished unit's actuals to the CLI's history) exit 0 ⇒ recorded instead of
#                  fits; exit 2 stays error and every other path stays unknown, with exit=.
#   fit_count, binding, resume_at, estimate_pct, confidence, samples, remaining_pct
#                  the CLI's JSON fitCount, binding, resumeAt, estimatePct, confidence, samples and
#                  remainingTodayPct, read only when stdout is exactly one JSON object; else null.
#   source         where the checkout came from: env | claim_guard | none (orca-lib.sh's resolve_checkout).
#   exit           the CLI's exit code; 124 after a watchdog kill; null when the CLI did not run.
#   reason         the JSON `reason` (exit 0 / 10 / 20), else `exit <rc>`; for exit 2 the first stderr
#                  line; for another code `crash: exit <rc>` plus the first stderr line; a watchdog kill
#                  says timeout; `no_cli: …` when a checkout resolved but no runnable CLI did; `no budget source:
#                  no checkout` (verdict off) when none resolved; `off (LOOMWRIGHT_BUDGET=off)`.
# A caller that reads EMPTY output treats it as unknown (its own empty_output reason). The one exception to
# exit 0 is a signal: TERM / INT / HUP end it with 143 / 130 / 129 and no line, after killing the CLI's
# process tree and removing the temp dir.
#
# ENV (this header is the authority for the settings this adapter reads):
#   the checkout setting   reused from the PR claim, never a new name: its NAME is pr-claim.sh's
#                          ENV_CHECKOUT_NAME, printed by `pr-claim.sh seams` as env_checkout= and read here
#                          from there (so this file never spells it). Without it, the claim-guard hook entry
#                          in the user settings file names the checkout (LOOMWRIGHT_CLAUDE_SETTINGS overrides
#                          the file), else none. There is no setting for the CLI path itself.
#   LOOMWRIGHT_BUDGET_WATCHDOG_S   the CLI watchdog in whole seconds, 1-999 (default 20; no timeout(1)).
#   LOOMWRIGHT_BUDGET              `off` ⇒ no CLI call: verdict=unknown, reason off (the owner's kill switch;
#                                  callers skip the check before asking, this is the backstop).
# The CLI is `<checkout>/<BUDGET_REL>`; a path that is not a regular file, or no node on PATH, counts as no
# CLI (source= still says where the checkout came from). The checkout is read-only: never built, written,
# git'd or npm'd; the CLI's stdin is /dev/null.
#
# CONFIGURED (`configured`, exit 0, no CLI call, no node): `configured=yes|no source=<src> reason=<one line>`.
# yes when a checkout resolves (env or claim_guard), even if its CLI then turns out unrunnable — a broken
# install must read unknown and be logged, never silently off; no when none resolves (source=none). Callers
# ask this BEFORE any budget question: `no` ⇒ the check is off for that boundary, exactly like the kill switch.
# An internal fault (the lib or pr-claim.sh's seams unreadable) or the kill switch prints its `verdict=` line
# instead; a caller that reads no `configured=` line asks as before, so the fault stays loud (unknown).
#
# SEAMS (`seams`, exit 0, no CLI call): six `key=value` lines — env_checkout (the checkout setting's NAME),
# budget_rel (BUDGET_REL), claim_step_rel and guard_marker (as `pr-claim.sh seams` prints them),
# env_watchdog and env_switch (the two setting NAMES above). Core tests build their stub checkout from
# these, so no file outside adapters/ names a vendor string.
#
# Self-test: test-usage-budget.sh. Portability: bash 3.2, BSD + GNU.

set -u
export LC_ALL=C

BUDGET_REL='cli/lib/cli/src/budget.js'
ENV_WATCHDOG_NAME='LOOMWRIGHT_BUDGET_WATCHDOG_S'
ENV_SWITCH_NAME='LOOMWRIGHT_BUDGET'
WATCHDOG_DEFAULT_S=20

. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/orca-lib.sh"
PR_CLAIM="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/pr-claim.sh"

TMPD=""
cleanup() {
  if [ -n "${RUN_PID:-}" ]; then kill_tree "$RUN_PID"; fi
  if [ -n "$TMPD" ]; then rm -rf "$TMPD"; fi
}
trap cleanup EXIT
# A signal ends the adapter THROUGH the EXIT trap, so a running CLI's tree and the temp dir go with it.
trap 'exit 143' TERM
trap 'exit 130' INT
trap 'exit 129' HUP

# `pr-claim.sh seams`, read ONCE (the checkout setting's NAME, the guard marker, the claim-step path);
# pr_seam <key> prints one value of it.
PR_SEAMS=""
load_pr_seams() { PR_SEAMS="$(bash "$PR_CLAIM" seams 2>/dev/null)" || PR_SEAMS=""; }
pr_seam() { printf '%s\n' "$PR_SEAMS" | sed -n "s/^$1=//p"; }

# flat <text>: one line, at most 200 chars (orca-lib.sh's one_line; without jq or the lib, a tr/cut fallback).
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

case "${1:-}" in
  seams)
    load_pr_seams
    printf 'env_checkout=%s\nbudget_rel=%s\nclaim_step_rel=%s\nguard_marker=%s\nenv_watchdog=%s\nenv_switch=%s\n' \
      "$(pr_seam env_checkout)" "$BUDGET_REL" "$(pr_seam claim_step_rel)" "$(pr_seam guard_marker)" \
      "$ENV_WATCHDOG_NAME" "$ENV_SWITCH_NAME"
    exit 0 ;;
  '') emit error "usage: usage-budget.sh <command> [flags…] | seams" ;;
esac

[ "${!ENV_SWITCH_NAME:-}" != off ] || emit unknown "off ($ENV_SWITCH_NAME=off)"
type resolve_checkout >/dev/null 2>&1 && type run_watched >/dev/null 2>&1 || emit unknown "no_cli: orca-lib.sh did not load"

load_pr_seams
ENV_CHECKOUT_NAME="$(pr_seam env_checkout)"
GUARD_MARKER="$(pr_seam guard_marker)"
[ -n "$ENV_CHECKOUT_NAME" ] && [ -n "$GUARD_MARKER" ] || emit unknown "no_cli: pr-claim.sh seams unreadable"
resolve_checkout "$ENV_CHECKOUT_NAME" "# $GUARD_MARKER"
SRC="$CHECKOUT_SRC"
if [ "${1:-}" = configured ]; then
  if [ -n "$CHECKOUT" ]; then printf 'configured=yes source=%s reason=checkout resolved\n' "$SRC"
  else printf 'configured=no source=%s reason=no checkout\n' "$SRC"; fi
  exit 0
fi
[ -n "$CHECKOUT" ] || emit off "no budget source: no checkout"
CLI="$CHECKOUT/$BUDGET_REL"
[ -f "$CLI" ] || emit unknown "no_cli: the budget CLI is not a regular file"
NODE_BIN="$(command -v node 2>/dev/null)" || NODE_BIN=""
[ -n "$NODE_BIN" ] && [ -f "$NODE_BIN" ] && [ -x "$NODE_BIN" ] || emit unknown "no_cli: no node"

WATCHDOG_S="$WATCHDOG_DEFAULT_S"
case "${!ENV_WATCHDOG_NAME:-}" in
  [1-9]|[1-9][0-9]|[1-9][0-9][0-9]) WATCHDOG_S="${!ENV_WATCHDOG_NAME}" ;;
esac

TMPD="$(mktemp -d "${TMPDIR:-/tmp}/usage-budget.XXXXXX" 2>/dev/null)" || TMPD=""
[ -n "$TMPD" ] || emit unknown "no temp dir"

run_watched "$WATCHDOG_S" "$TMPD" /dev/null cli "$NODE_BIN" "$CLI" "$@"
if [ "$RUN_TIMED_OUT" = 1 ]; then   # a killed CLI's partial output is never read
  # shellcheck disable=SC2059
  printf "verdict=unknown $NULL_FIELDS exit=124 reason=timeout\n" "$SRC"
  exit 0
fi

json_reason() {
  command -v jq >/dev/null 2>&1 || return 0
  jq -rs 'if length == 1 and (.[0] | type == "object") then (.[0].reason | strings) else empty end' \
    <"$TMPD/cli.out" 2>/dev/null
}
ERR1="$(first_line "$TMPD/cli.err")"
# record is not a fit question: exit 0 ⇒ recorded, and a 10 is just another non-zero exit (unknown)
OK_VERDICT=fits NOFIT_VERDICT=does-not-fit
[ "${1:-}" != record ] || { OK_VERDICT=recorded; NOFIT_VERDICT=unknown; }
case "$RUN_RC" in
  0) emit "$OK_VERDICT" "$(json_reason)" 0 ;;
  10) emit "$NOFIT_VERDICT" "$(json_reason)" 10 ;;
  20) emit unknown "$(json_reason)" 20 ;;
  2) emit error "$ERR1" 2 ;;
  *) emit unknown "crash: exit $RUN_RC${ERR1:+: $ERR1}" "$RUN_RC" ;;
esac
