#!/usr/bin/env bash
# pr-claim.sh — the old entry point to the PR claim, kept as a one-line exec of the core helper
# scripts/pr-claim.sh (spec: docs/PR_CLAIM.md) for callers that still name this path. Arguments, stdout,
# stderr, stdin and the exit code are the core helper's own (exec, nothing added or rewritten).
exec bash "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/../pr-claim.sh" "$@"
