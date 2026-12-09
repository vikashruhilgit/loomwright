<!-- bump: patch -->
/automate resume adopts a died phase's PR from the checkout's branch, and continues its in-progress Supervisor run
A Supervisor phase that died (phase_died) used to lose its item to a re-plan on resume unless its no-PR line carried
the exact `the phase left PR <url> open on <branch>` annotation, which is written only when `.supervisor/state.md`
names a branch. RECONCILE now also reads the `feature/` branch the checkout is on and adopts its one open PR that the
run file does not already record; two or more open PRs adopt nothing and say so on one line, and no PR, a detached or
non-feature HEAD, or a failed `gh` read adopts nothing. A re-pick that stopped at PICK no longer hides the died RUN
before it. A died Supervisor phase whose brief is still in `.supervisor/jobs/in-progress/` is now continued with
`/loomwright:supervisor --continue task: <brief>` exactly as after a checkpoint, never a fresh Launch Pad. Seen in run
automate-2026-12-09-005520, where an API outage killed lanes L1 (PR left open) and L3 (17 uncommitted files).
