#!/usr/bin/env bash
# usage-budget.sh — the old entry point to the usage budget, kept as a one-line exec of the core reader
# scripts/usage-budget.sh (its header: the line, `configured`, `seams` and the settings it reads) for callers
# that still name this path. Arguments, stdout, stderr, stdin and the exit code are the core reader's own
# (exec, nothing added or rewritten).
exec bash "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/../usage-budget.sh" "$@"
