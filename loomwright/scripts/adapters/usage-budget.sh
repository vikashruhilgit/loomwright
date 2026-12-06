#!/usr/bin/env bash
# usage-budget.sh — the vendor-neutral entry point to the usage budget. Core code and prompts name THIS path
# only; which adapter answers is decided here, inside adapters/, so no file outside adapters/ names a vendor
# (test-adapter-core-cleanliness.sh leg L). The adapter's arguments, stdout, stderr, stdin and exit code are
# its own (exec, nothing added or rewritten): one normalized `verdict=… reason=…` line, exit 0 on every path.
# Usage, the output fields, `configured`, `seams` and the env an adapter reads: the adapter's own header.
#
# THE LINE CONTRACT every adapter speaks (one stdout line, `reason=` last, `null` for an absent value):
#   verdict=<v> fit_count= binding= resume_at= source= estimate_pct= confidence= samples= remaining_pct=
#   exit=<the CLI's exit code, null when it did not run> reason=<one line>
#   fit / estimate / plan: verdict fits (exit 0) | does-not-fit (10) | unknown (20, a crash, no CLI, the
#   watchdog) | error (2, caller misuse) | off (no source configured).
#   record --kind <k> --ok <true|false> [--repo] [--run] [--session]… [--files] [--phases] [--started]
#   [--ended]: append one finished unit to the source's history — verdict recorded (exit 0) | error (2, its
#   first stderr line as reason) | unknown (anything else, with exit=); the adapter writes the history,
#   Loomwright never does. A `record` to a missing adapter answers the no_adapter unknown line below.
#
# ADAPTER SELECTION: LOOMWRIGHT_BUDGET_ADAPTER names a directory under adapters/ holding a usage-budget.sh
# (default `orca`, today's only one). An adapter answers `configured=no` / `verdict=off` when its source is
# not set up on this machine, so a user with no budget source is never throttled; another vendor is one new
# adapters/<name>/usage-budget.sh speaking the same line. A name that is not [a-z0-9-] or has no such file
# answers here, without exec: `configured=yes` (so the caller asks, and is told) and, for any question,
# `verdict=unknown … reason=no_adapter: <name>` — a misconfiguration is logged, never silently off. Its
# `seams` then prints only `env_switch=LOOMWRIGHT_BUDGET`, so the kill switch still works.
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
name="${LOOMWRIGHT_BUDGET_ADAPTER:-orca}"
case "$name" in
  *[!a-z0-9-]*) ;;
  *) [ -f "$here/$name/usage-budget.sh" ] && exec bash "$here/$name/usage-budget.sh" "$@" ;;
esac
safe="$(printf '%s' "$name" | tr -c 'A-Za-z0-9._/-' '_' | cut -c1-60)"
case "${1:-}" in
  seams) printf 'env_switch=LOOMWRIGHT_BUDGET\n' ;;
  configured) printf 'configured=yes source=none reason=no_adapter: %s\n' "$safe" ;;
  *) printf 'verdict=unknown fit_count=null binding=null resume_at=null source=none estimate_pct=null confidence=null samples=null remaining_pct=null exit=null reason=no_adapter: %s\n' "$safe" ;;
esac
exit 0
