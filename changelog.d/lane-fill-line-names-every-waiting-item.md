The fill line names every waiting item, not only one per free slot
Run automate-2026-12-17-202218's fill at 2026-12-23T02:12:02Z ran 3 of 5 lanes. Its two free slots named
08a-config-check-core-cli-floor-hooks-loaded (same files as L22) and 08b (waiting on 08a), and the line stopped
there. So review-loop-honours-the-repos-routing looked runnable but slot-less, when it shared
`loomwright/scripts/dispatch-pr-review.sh` with L22, and 08c waited on 08b. The planner had skipped every blocked
item correctly; only the record hid why. The recorded `fill:` line (the `## Progress` line, the `.fill.json`
sidecar's `line` and `lane-fill --json`'s `line`) now ends with `— <K> more wait: <short item> — <reason>; …`
for every other queued item that holds no lane and no slot. The rows come from the `--json` report's own `items[]`,
not a second derivation. At most five are named and the rest counted (`; and <m> more (lane-fill --json lists
every item)`). The plain `lane-fill: slot <s> —` lines on stdout are unchanged.
