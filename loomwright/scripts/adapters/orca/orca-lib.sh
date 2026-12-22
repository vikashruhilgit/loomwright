#!/usr/bin/env bash
# orca-lib.sh — the helpers the loomwright-orca adapters share, SOURCED (never run): the one copy of
# the checkout resolver. usage-budget.sh (this directory) sources it; the CLI watchdog it re-exports is
# core's scripts/run-watched-lib.sh, sourced from here, so the adapter and the PR claim time out the
# same way with one run_watched.
#
# Sourcing defines functions and initializes the output variables below; it runs nothing, sets no shell
# option and reads no setting. Every vendor string is the CALLER's: the checkout setting's NAME and the
# hook marker come in as arguments (the seams stub pr-claim.sh in this directory prints both from
# `seams`), so this file names none of them.
#
#   resolve_checkout <setting name> <guard tag>
#       Sets CHECKOUT and CHECKOUT_SRC (env|claim_guard|none). Read-only: the checkout is never written,
#       built, git'd or npm'd, only located. Order: the setting named <setting name> when non-empty
#       (env); else the path before /hooks/claim-guard/ in the one PreToolUse hook command ending in
#       <guard tag> in the Claude Code user settings file under $HOME ($LOOMWRIGHT_CLAUDE_SETTINGS
#       overrides the file; claim_guard), exactly one distinct non-empty checkout, needs jq; else none.
#   run_watched, kill_tree, descendants, one_line, first_line
#       from scripts/run-watched-lib.sh (its header is their contract).
#
# Portability: bash 3.2, BSD + GNU. Self-test: test-usage-budget.sh.

CHECKOUT=""; CHECKOUT_SRC=none

# The watchdog helpers (run_watched, kill_tree, descendants, one_line, first_line) are core's one copy,
# scripts/run-watched-lib.sh, located relative to this file. A lib that cannot load returns 1 before
# anything else is defined, so a caller fails the way it fails on a missing orca-lib.sh.
case "${BASH_SOURCE[0]}" in */*) RUN_WATCHED_LIB="${BASH_SOURCE[0]%/*}/../../run-watched-lib.sh" ;; *) RUN_WATCHED_LIB=../../run-watched-lib.sh ;; esac
# shellcheck source=../../run-watched-lib.sh disable=SC1091
. "$RUN_WATCHED_LIB" 2>/dev/null || return 1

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
