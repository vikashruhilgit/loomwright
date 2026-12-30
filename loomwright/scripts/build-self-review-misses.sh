#!/usr/bin/env bash
# build-self-review-misses.sh — what PR review confirmed after self-review said pass.
#
# READ-ONLY and advisory: prints ONE JSON object, writes nothing, calls no network and no model, gates nothing.
# usage: build-self-review-misses.sh [--json] [--state-dir <dir>] [--base <ref>] [--now <epoch>] [--after-merge-seconds <n>]
# The work is in review_reports.py; every key and state word: docs/result-schemas/self-review-misses-json.md.
# Exit 0 always. python3 missing ⇒ {"schema_version":1,"status":"unreadable"} and one line on stderr.
set -u
if ! command -v python3 >/dev/null 2>&1; then
  echo "build-self-review-misses.sh: python3 is not available" >&2
  printf '%s\n' '{"schema_version":1,"status":"unreadable"}'
  exit 0
fi
exec python3 -B "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/review_reports.py" misses "$@"
