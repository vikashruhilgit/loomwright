<!-- bump: patch -->
A stalled lane whose --continue ran nothing is resumed with --resume-run, not continued again
A `--continue` sends the lane's last session a fixed, decision-free message, and the session may decide on its own
not to run its driver's pending step. Run automate-2026-12-17-202218, lane L7: its re-pick's Launch Pad spawn had been
pending since 2026-12-19, and every coordinator wake's continued session answered "still on hold" from its own
conversation and ended. Nothing changed, so the next stall named `--continue` again, and every wake repeated it. It
never reached the RUN-entry `AUT-OPTOUT` question that would have let the owner relaunch it with the opt-out.
`lane-launch --continue` now records the pending instruction it was sent for (`L<n>.continued`, a kept artifact). When
the next stall finds that instruction unchanged, `lane-status` and `lane-wait` name `--resume-run` and a second
`--continue` is refused. The resume reaches RECONCILE, which re-picks the item and runs every step a re-pick runs. If a
`--resume-run` also leaves the same step unrun, the reason says the owner decides. A driver that moved on in between
reads the plain `--continue` stall.
