#!/usr/bin/env bash
# usage-budget.sh — the vendor-neutral entry point to the usage-budget CLI. Core code and prompts name THIS
# path only; which adapter answers is decided here, inside adapters/, so no file outside adapters/ names a
# vendor (test-adapter-core-cleanliness.sh leg L). Arguments, stdout, stderr, stdin and the exit code are
# the implementation's own (exec, nothing added or rewritten): one normalized `verdict=… reason=…` line,
# exit 0 on every path. Usage, the output fields, the env it reads and `seams`: the implementation's header.
exec bash "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/orca/usage-budget.sh" "$@"
