<!-- bump: patch -->
A review that could not read the diff never counts as a clean pass
A new probe test, `loomwright/scripts/test-unreadable-diff-review.sh`, drives recorded reviewer outputs for a
failed diff read through the four review seats (the result validator, the `/review-pr` loop, the drain's
fallback review and Phase 4.5); its before-and-after table is `docs/evidence/unreadable-diff-review-probe.md`.
It found three gaps, now closed. The reviewer prompt now treats a diff that comes back empty while the PR has
changed files as unreadable, so it returns NEEDS_HUMAN and never PASS. The validator now rejects a review result
that carries a `file: environment` issue under PASS or FAIL (new v3 rule q). The drain's fallback review now
tells the main thread to report a NEEDS_HUMAN review's issues as confirmed, `needs_human: true` and not
auto-fixable, never as an empty list, and the drain holds such a finding back from the fix floor's below-floor
dismissal and keeps it for the rest of the run, so the drain ends ESCALATED instead of READY whatever the issue's
severity, the project's fix floor, or a fix round for the same report's other findings. Phase 4.5's escalation comment now says the PR was not
reviewed and why. A review that read the diff behaves as before, and no new decision value was added.
