#!/usr/bin/env bash
# build-run-steps.sh — how each of the eight steps of an /automate run did, against a written rule.
#
# READ-ONLY and fail-SAFE: it writes nothing, calls no model, and always exits 0 with one valid JSON
# object. The work is in run_steps.py beside it (its header is the contract; the document is
# docs/result-schemas/run-steps-json.md). The rules are data: docs/run-steps.json.
#
# USAGE
#   build-run-steps.sh [--json] [--state-dir <dir>] [--projects-dir <dir>] [--rules <file>] [--measure-runs <n>]
#   --json          accepted; JSON is the only form
#   --state-dir     root of the run records (default ./.supervisor)
#   --projects-dir  the Claude Code transcripts folder (default as in run_sessions.py)
#   --rules         default docs/run-steps.json
#   --measure-runs  how many of the newest runs have their time and tokens read (default 40; 0 = none)
set -u
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
case "${1:-}" in -h|--help) sed -n '2,15p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;; esac
out=""
if command -v python3 >/dev/null 2>&1; then
  out="$(PYTHONDONTWRITEBYTECODE=1 python3 "$HERE/run_steps.py" "$@")" || out=""
  reason=report_failed
else
  reason=python3_unavailable
fi
if [ -n "$out" ]; then printf '%s\n' "$out"
else
  echo "run-steps: $reason" >&2
  printf '{"schema_version":1,"status":"error","error":"%s","rules":null,"coverage":null,"runs":[],"steps":[]}\n' "$reason"
fi
exit 0
