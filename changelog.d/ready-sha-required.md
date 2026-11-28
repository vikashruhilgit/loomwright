<!-- bump: patch -->
A READY drain report without ready_sha is refused by name, and the merge gate parks it as ready_sha_missing
Until now a READY drain report that left out `ready_sha` was accepted, and `/automate --auto-merge`'s gate then
compared an empty value with the live PR head and parked `head_sha_moved`, sending the owner after a head move
that never happened and keeping the item from ever merging. The driver now refuses a READY DRAIN report, first
drain or fix-now re-drain, and a READY legacy drain report that carries no `ready_sha`: it exits 2, names the
field ("the PR head the drain ended READY on") and writes nothing, so the coordinator can add the field and send
the report again. ESCALATED and `no_terminal_block` reports may still omit it. `gate-eval` condition 2 now parks an
absent, `null` or empty `ready_sha` as `PARK: ready_sha_missing` before it compares heads, and never merges; a
`ready_sha` that really differs from the live head still parks `head_sha_moved`. The result-schema, merge-gate,
helpers, run-file and loop-inventory docs say so.
