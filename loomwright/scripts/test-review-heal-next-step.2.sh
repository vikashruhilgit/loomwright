#!/usr/bin/env bash
# test-review-heal-next-step.2.sh — the pool entry for group 2 of test-review-heal-next-step.sh (part-groups-lib.sh): that file's
# RH_GROUPS names the group's parts. It only execs that group, so run-self-tests.sh runs the groups at once.
. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/hermetic-test-env.sh"
exec "${BASH:-bash}" "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/test-review-heal-next-step.sh" --group 2
