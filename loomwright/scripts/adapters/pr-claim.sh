#!/usr/bin/env bash
# pr-claim.sh — the vendor-neutral entry point to the PR claim (CLAIM.md v1). Core code, prompts and the
# drain allowlist name THIS path only; which adapter implements the claim is decided here, inside
# adapters/, so no file outside adapters/ names a vendor (test-adapter-core-cleanliness.sh leg L). Arguments, stdout,
# stderr, stdin and the exit code are the implementation's own (exec, nothing added or rewritten).
# Usage and the contract: the implementation's header.
exec bash "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/orca/pr-claim.sh" "$@"
