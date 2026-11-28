# Evidence: Supervisor ACQUIRE works in a linked worktree

Change: `supervisor-next-step.sh`'s `acquire` step fetches `origin/<base>` with an explicit refspec and creates
the feature branch at that commit without checking the base out (GitHub issue #997). Recorded 2026-11-28 on
macOS (Darwin 25.6.0, git 2.55.0) by the Supervisor's worker, on branch
`feature/supervisor-acquire-linked-worktree` over base `e9f4f77`.

Nothing below is hand-written except the prose and the headings. Three edits were made to the transcripts: the
`mktemp -d` scratch directory reads `<V>`, and the driver's absolute path reads
`/Users/<name>/…/loomwright/scripts/supervisor-next-step.sh`. The capture script also cut the `init` command line
at 160 characters along with its instruction, so that one command line is written out here in full. The scratch directory was outside the repo and was
removed at the end of each run. The one test seam used is the driver's documented
`SUPERVISOR_NEXT_STEP_GUARD_CMD=true`, so no test-integrity guard was armed in the scratch `HOME`. `HOME` and
the git identity were sandboxed as well.

## Validation 2: ACQUIRE in a linked worktree

The scratch repo has a local bare `origin`, a primary checkout on `main` and a linked worktree on a throwaway
branch `scratch-linked`. A second clone pushes one more commit to `origin`, so `origin/main` (`a930ad1`) is one
commit ahead of the primary's local `main` (`6aa5fb0`) and the two possible start points differ. The job brief
names `Base Branch: main`. The driver runs from the linked worktree with `--root <V>/linked`: first `init`
(Phase 0), then `acquire` (Phase 1).

```text
$ git init -q --bare origin.git
$ git -C origin.git symbolic-ref HEAD refs/heads/main
$ git init -q -b main primary
$ git add -A
$ git commit -q -m base
$ git remote add origin <V>/origin.git
$ git push -q origin main
$ git worktree add -q -b scratch-linked <V>/linked main
$ git clone -q <V>/origin.git <V>/clone2
$ git -C <V>/clone2 commit -q --allow-empty -m ahead
$ git -C <V>/clone2 push -q origin main
--- worktrees (the primary holds main)
$ git worktree list --porcelain
worktree <V>/primary
HEAD 6aa5fb07fb1295eb3e2d62bcba6f3a58ddc81db2
branch refs/heads/main

worktree <V>/linked
HEAD 6aa5fb07fb1295eb3e2d62bcba6f3a58ddc81db2
branch refs/heads/scratch-linked

--- before ACQUIRE
$ git rev-parse refs/heads/main
6aa5fb07fb1295eb3e2d62bcba6f3a58ddc81db2
$ git -C <V>/clone2 rev-parse HEAD
a930ad12735957d5a6815be18aca7cd0388b87f1
--- init (Phase 0)
$ bash /Users/<name>/…/loomwright/scripts/supervisor-next-step.sh --session-id v2-linked --root <V>/linked --job .supervisor/jobs/pending/2026-11-28-v2-linked.md --skip-preflight-sync
{"do":"spawn","step":"init","session_id":"v2-linked","job":".supervisor/jobs/in-progress/2026-11-28-v2-linked.md","branch":null,"what":"context-keeper","agent":
(instruction cut at 160 chars) exit code: 0
--- acquire (Phase 1) — the driver's printed instruction, then its exit code
$ bash supervisor-next-step.sh --session-id v2-linked --root <V>/linked --result '{"confirmed":true}'
{"do":"spawn","step":"preflight","session_id":"v2-linked","job":".supervisor/jobs/in-progress/2026-11-28-v2-linked.md","branch":"feature/v2-linked","branch_action":"CREATED","what":"context-keeper","agent":"loomwright:context-keeper","state_file":".supervisor/state.md","ops":["Context-Keeper(operation: record_decision, phase: PRE_FLIGHT_SYNC, decision: \"preflight_skipped\", rationale: \"--skip-preflight-sync flag\")"],"then":"--result {\"confirmed\": true} once Context-Keeper applied every op, in order"}
exit code: 0
stderr: 
--- after ACQUIRE
$ git rev-parse refs/heads/feature/v2-linked
a930ad12735957d5a6815be18aca7cd0388b87f1
$ git rev-parse refs/remotes/origin/main
a930ad12735957d5a6815be18aca7cd0388b87f1
$ git rev-parse refs/heads/main
6aa5fb07fb1295eb3e2d62bcba6f3a58ddc81db2
$ git symbolic-ref --short HEAD
feature/v2-linked
$ git -C <V>/primary symbolic-ref --short HEAD
main
RESULT: feature/v2-linked == origin/main, checked out in the linked worktree, exit 0
```

ACQUIRE exited 0 and printed the next instruction (`step: preflight`, `branch_action: CREATED`). It wrote
nothing to stderr. `git rev-parse` gives the same commit, `a930ad1`, for the feature branch and for
`origin/main`. That commit is not the primary's stale local `main` (`6aa5fb0`). The feature branch is checked
out in the linked worktree, and the primary is still on `main`.

Verdict: PASS for Validation 2

## Control: the same scenario on the base commit's driver

The same script was run against `git show e9f4f77:loomwright/scripts/supervisor-next-step.sh`. That copy sat in
a directory of symlinks to the other scripts it calls. This is the bug the change fixes. ACQUIRE exits 1 through
`sn_fail`, prints no instruction and creates no branch (the `rev-parse` of the missing branch prints git's
`ambiguous argument` error, trimmed here).

```text
--- acquire (Phase 1) — the driver's printed instruction, then its exit code
$ bash supervisor-next-step.sh --session-id v2-linked --root <V>/linked --result '{"confirmed":true}'

exit code: 1
stderr: supervisor-next-step: git checkout main failed: fatal: 'main' is already used by worktree at '<V>/primary'
--- after ACQUIRE
$ git rev-parse refs/remotes/origin/main
b9133246b04143825a058999315a8ae65b5c7f03
$ git rev-parse refs/heads/main
8797d41d42789f4eb339df55b7d57149cdf5abcd
$ git symbolic-ref --short HEAD
scratch-linked
RESULT: FAILED
```

## What the hermetic suite covers

`loomwright/scripts/test-supervisor-next-step.sh` has a B21 leg family for this scenario. It covers the branch
created at `origin/main` with no base checkout, reuse at the `origin/main` tip, the stale-local collision park, a
failed fetch after an earlier fetch, and an `origin/main` that never resolves. Three more legs pin the start-point
rule: a local `main` equal to `origin/main`, a local `main` one `git merge --no-ff` ahead of it (the
`/automate --parallel` Serialize shape, where the branch must start at the local merge tip), and a diverged
local `main` (the branch starts at `origin/main`). The B20 `origin/HEAD → development` leg now asserts that the
feature branch starts at `origin/development`, that no local `development` is created and that FINALIZE point 4
passes. Every golden case is byte-identical: the `acquire-branch-collision` inspect hint names the start ref,
which is the local `main` there (`git diff main...feature/golden-collide --stat`).
