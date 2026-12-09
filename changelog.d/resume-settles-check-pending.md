A resumed /automate item settles a check_pending park whose check has gone green
An `escalated` park with `escalation_cause: check_pending` means the drain's check wait ran out while a required
check was still running, not that anything was wrong — but `--resume` treated it as final (run
automate-2026-12-09-005520, lane L3, PR #1135: `ci` went green about 45 s after the park). RECONCILE's new `settle`
step re-reads the PR when the checkout is on the item's branch at the recorded sha: if the PR head is still that sha
and every check in its rollup is completed and green, it re-enters the drain for its next round (the `settle
re-drain` spawn), which decides READY through GATE as usual. Still pending, any red check, or a moved head keeps the
park. The drain's default check-wait bound rises from 1200 s to 1800 s: `ci` re-measured at p50 980 s, p90 1034 s,
max 1254 s, past the documented 900 s raise threshold.
