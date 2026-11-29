<!-- bump: patch -->
/automate scopes the dismissed-findings decision line and gate-line fallback to the current item
In a sequential `/automate` run over two or more items, an item whose predecessor used its one fix-now re-drain
was never offered its own fix-now: the PICK write kept `## Current`'s `- pending_decisions: <n> |
fix_now_reentered: true` line, so the next item's decision step read the previous item's `true` and followed its
MEDIUM+ drafts up with no question (issue #1018). An item-form `automate-helpers.sh current-set` that changes the
item now removes that line, as it already removed `- ready_sha:` (a same-item write keeps it). The decision step's
fallback for an unrecorded gate line now reads only the current item's segment of `## Progress` (the lines after
its last `picked` line), so an item with no gate line of its own runs `park-ask-gate` for itself instead of taking
the previous item's line. Two-item regression legs and mutant pins cover both rules in
`test-automate-next-step.sh` and `test-automate-helpers.sh`.
