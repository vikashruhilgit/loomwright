<!-- bump: patch -->
Supervisor ACQUIRE works in a linked worktree
Supervisor's next-step driver used to run Phase 1 ACQUIRE by checking out and pulling the base branch, and then
branching from the local base tip. Git refuses to check out a branch that another worktree holds, so in a linked
worktree whose primary sits on `main` the checkout failed, ACQUIRE stopped with an error, and Phases 1–4 quietly
fell back to the legacy path (GitHub issue #997, seen in a 2026-11-28 `/automate` run). ACQUIRE now fetches
`origin/<base>` into its remote-tracking ref with an explicit refspec and never checks the base out or pulls
it. The feature branch starts at the local base when `origin/<base>` is an ancestor of it (equal, or ahead —
the `/automate --parallel` `Serialize` merge the owner makes in a held lane's base before its Supervisor runs),
else at `origin/<base>` (local behind, diverged or absent). So a Serialize merge is kept, and in a primary
checkout whose local base matches origin the branch, its start commit and the sidecar fields are unchanged.
The reuse and `acquire_branch_collision` checks compare against that same start tip, and the collision's
inspect hint names it (`git diff <base>...<branch> --stat` or `git diff origin/<base>...<branch> --stat`). If
the fetch fails, the driver prints one `base sync: fetch_failed` line and compares against the last fetched
`origin/<base>`. If `origin/<base>` never resolves, it stops with `the base origin/<base> does not resolve`.
The `pull_failed` value of `base_sync` is gone. Because ACQUIRE no longer fast-forwards the local base,
FINALIZE pre-merge point 4 reads the same rule: the branch must contain the local base when that is equal to
or ahead of `origin/<base>`, and otherwise either the local base or `origin/<base>`. Known limit: only `HEAD` is per-worktree, and local branches and
remote-tracking refs are shared by every worktree of the repo. So if someone pulls the base in another worktree
(the primary, say) while a run is going, both refs move past the commit ACQUIRE started from. Point 4 then fails
closed after all the work is done: the job goes to `failed/` and nothing is merged. The fix is to store
ACQUIRE's start commit and check point 4 against it, which needs a new sidecar key. This change does not add
that key. New B21 legs in `test-supervisor-next-step.sh` cover the linked-worktree paths, including a local base equal to, a Serialize merge ahead of, and diverged from `origin/<base>`.
The Validation 2 evidence is in `docs/evidence/supervisor-acquire-linked-worktree.md`.
