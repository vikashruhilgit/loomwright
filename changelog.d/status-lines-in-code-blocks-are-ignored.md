A status line quoted in a code block no longer decides an item's state on the backlog board
`item-state` and the `backlog` board took an item's first `## Status:` line, and the last `done` line they show as
evidence, from every line of the file, so an example `## Status:` line shown in a code block above the real one
decided whether the item read parked, proposed, brief-shipped or open, and could show a done item as abandoned. The
`done` check already ignored a closed ``` or ~~~ block. The board's line scan and `_rs_first_status_open` (the
pending/ready reader that the `open` state and the conflict guard share) now ignore one too, by the same rule as
`status_unfenced` in `status-stamp.sh`: a block that never closes still counts. No real requirement file read
differently before this change; it stops a future one from being misread.
