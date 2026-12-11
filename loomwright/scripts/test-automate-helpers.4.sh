#!/usr/bin/env bash
# test-automate-helpers.4.sh — the pool entry for group 4 of test-automate-helpers.sh (part-groups-lib.sh): the
# runner's TAH_GROUPS names its parts. It only execs that group, so run-self-tests.sh runs the groups at once.
. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/hermetic-test-env.sh"
exec "${BASH:-bash}" "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/test-automate-helpers.sh" --group 4
