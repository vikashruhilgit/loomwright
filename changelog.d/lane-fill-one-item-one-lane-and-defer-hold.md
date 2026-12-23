One item, one live lane; a deferred item waits for the overlap that deferred it
Run automate-2026-12-17-202218 (LW 18.34.0, `--parallel 5`) showed two lane-fill gaps. First, after PR #1286 merged,
LW's own auto-resume coordinator and the host's `--resume` coordinator both ran the refill at the same moment. Both
called `lane-create` on review-loop-honours-the-repos-routing. The first was still cloning L18, so its table row did
not exist yet; the second found no L18 row, salvaged the half-made L18 directory as a "leftover" and created L19 on
the same item. `lane-create` now reserves the item and the lane number under the lane-table lock before it clones
anything (a `<run_id>.lanes.creating/L<n>` stamp that names its holder and is cleared once its holder is dead). It
refuses an item that already has a lane not removed or abandoned, and an item or number another live `lane-create`
is making right now. Two concurrent creates of one item now give one lane, and the other reads why. Second, a scope
re-gate "Defer to next wave" (AUT-OVERLAP) left the item unchecked, and the next fill relaunched it into the same
live overlap: L19 deferred for sharing `loomwright/scripts/test-dispatch-pr-review.sh` with L15 (PR #1284 open), and
L20 started three minutes later. The planner compares declared Touches, and the shared file was only in the widened
plans. The defer's own `## Progress` line is now the hold. While any lane it names, other than the item's own, still
holds its slot, `lane-fill` reports the item as a `deferred` slot that names the defer, the files and that lane.
`plan-waves --fill --deferred` keeps the item out of the fill, `--starts` and the `refill —` line no longer name it,
and `lane-create` refuses it. "Defer to next wave" therefore waits until that lane merges and is removed, or is
abandoned.
