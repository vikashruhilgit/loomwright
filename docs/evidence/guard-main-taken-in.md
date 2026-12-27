# The test-integrity guard and a protected file that changed on main

Measured on 2026-12-26 on macOS, base commit `355f8a62`. All test repositories were scratch ones.

## The incident

A Studio session worked in a linked worktree and ran `/loomwright:review-pr`, which armed the guard. Its PR was
merged. It then moved to the new `origin/main`, where another merged commit had changed `kernel/vitest.config.ts`.
The guard latched the session, and the restore command it printed failed with `no armed session`.

## Cause 1: the printed command named the wrong folder (fixed)

The backstop reads the session's record from the launch folder or, when it is not there, from the checkout the
session works in. It printed the launch folder in both cases. In host mode it printed no state folder at all, so the
command worked only in a shell with the host's variables and the same `TMPDIR`.

| where the session was armed and worked | command run from | before | after |
|---|---|---|---|
| main checkout | any shell | works | works |
| armed in main, working in a linked worktree | any shell | works | works |
| armed and working in a linked worktree | any shell | `no armed session` | works |
| host mode, `LOOMWRIGHT_HOST_STATE_DIR` (main, linked) | the session's environment | works | works |
| host mode, `LOOMWRIGHT_HOST_STATE_DIR` (main, linked) | a plain terminal | `no armed session` | works |
| host mode, per-user folder (main, linked) | the session's environment | works | works |
| host mode, per-user folder (main, linked) | a plain terminal, or another `TMPDIR` | `no armed session` | works |

## Cause 2: main's change reads as tampering (kept on purpose)

The idea was to accept a protected file when its bytes equal the base branch's version. Three forms were tried:
**local** (what `origin/main` says in the checkout), **remote** (what the remote itself says now) and **remote,
untouched** (the same, and only when the PR had not changed that file at arm time).

| case | wanted | local | remote | remote, untouched |
|---|---|---|---|---|
| another person's merge taken in | accept | accepts | accepts | accepts |
| the session moves its local `origin/main` | block | **accepts** | blocks | blocks |
| the session puts its own weak commit on main, then takes it in | block | **accepts** | **accepts** | **accepts** |
| the session drops its own PR's stricter setting | block | **accepts** | **accepts** | blocks |
| changed on main, then edited again by the session | block | blocks | blocks | blocks |

The third row decides it. Sessions use the owner's own GitHub login. On both repositories main needs 0 approving
reviews and does not hold admins to its rules, and the login is an admin. GitHub records the same `mergedBy` for the
owner's click and for `gh pr merge` run by a session. So the remote's answer is something the session can produce.

Accepting only the base version seen when the guard was armed would be no weaker than today's record. It would not
have helped: main changed after that session was armed.

An unreadable git answer or an offline machine never mattered, because no accepting rule was built. A fork PR adds
nothing: its base branch is the same remote branch.

The guard therefore still blocks. The block reason now says when the changed files are exactly the ones committed in
`HEAD`, that the restore brings the older versions back uncommitted, and that a new session is the way to work on the
new ones.

## What would make a safe rule possible

A signal the session cannot produce: a login for sessions that cannot merge or push to main, with main's rules
applied to it. Then "equal to the remote base branch" would mean "the owner merged it".
