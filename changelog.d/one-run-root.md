<!-- bump: minor -->
A run's state, logs, token ledger and run lock live in the checkout the run started in
Eleven state, log, ledger, identity and run-lock writers used to anchor `.supervisor/` on the repo's first
`git worktree list` entry. So an `/automate` run in a linked worktree (one a host such as Orca created per task)
kept its run file in that worktree while its hooks wrote `state.md` and the session log into the primary
checkout, and on 2026-11-28 a Supervisor phase read another run's Worker Results and overwrote that run's
`state.md` (#996). A new script, `loomwright/scripts/run-root.sh`, is now the one rule: `lw_run_root` resolves
the run's own checkout, primary or linked, and a run in the primary resolves exactly the path it did before.
Supervisor worker worktrees and the review drain's worktree are linked to the checkout that created them by
`run-root.sh mark`, run right after each `git worktree add` (Execute Manager, the async-orchestration skill,
`dispatch-pr-review.sh`); the link is one file in the worktree's own git dir and goes away with the worktree.
A link that names a missing checkout prints one `run_root_link_dangling: <path>` line: writers then write
nothing and exit 0 (except `run-lock.sh acquire`, which exits 1 and takes no lock, since its exit 0 means
the lock was taken), the finalize-publish guard denies every publish while letting non-publish commands
through, and `check-children-settled.sh` reports `unverifiable`.
`loom_main_root` is now a delegate to `lw_repo_main`, which names the repo, never a state location.
`lw_repo_run_roots` lists every run root in the repo, so the finalize-publish guard checks a publish against
the session's own run root and the run root of each target it can work out, and an unknown target against
every live run in the repo. Behaviour change: two runs in two checkouts of one repo no longer share one run
lock, because each now keeps its own state. New suite: `loomwright/scripts/test-run-root.sh`.
