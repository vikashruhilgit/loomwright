#!/usr/bin/env bash
# test-build-capabilities.3.sh — the pool entry for group 3 of test-build-capabilities.sh (part-groups-lib.sh): that file's
# BC_GROUPS names the group's parts. It only execs that group, so run-self-tests.sh runs the groups at once.
. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/hermetic-test-env.sh"
exec "${BASH:-bash}" "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/test-build-capabilities.sh" --group 3
