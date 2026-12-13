<!-- bump: patch -->
The gate catalog marks AUT-OVERLAP's Serialize optional
`lane-policy.sh catalog` lists AUT-OVERLAP's labels as `Serialize?|Continue in parallel|Defer to next wave|Revise`.
The coordinator offers Serialize only when exactly one other lane shares files (it waits for that one lane), so a
lane that overlaps two or more is asked the other three labels. With Serialize listed as required, a host that checks
a question's labels against the catalog rejected that valid question (run automate-2026-12-09-005520, card #154: L10
shared files with L11 and L12). `LANE_GATES.md` says a label check accepts either the full set or the labels without
`?`, as `decide` and `gate-auto.sh` already do.
