#!/usr/bin/env bash
# build-review-rounds.sh — PR review rounds, their causes, and the merged PRs with no record.
#
# READ-ONLY and advisory: prints ONE JSON object, writes nothing, calls no network and no model, gates nothing.
# usage: build-review-rounds.sh [--json] [--state-dir <dir>] [--base <ref>] [--now <epoch>]
# The work is in review_reports.py; every key and state word: docs/result-schemas/review-rounds-json.md.
# Exit 0 always. python3 missing ⇒ {"schema_version":1,"status":"unreadable"} and one line on stderr.
set -u
if ! command -v python3 >/dev/null 2>&1; then
  echo "build-review-rounds.sh: python3 is not available" >&2
  printf '%s\n' '{"schema_version":1,"status":"unreadable"}'
  exit 0
fi
exec python3 -B "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/review_reports.py" rounds "$@"
