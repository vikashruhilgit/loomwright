<!-- bump: patch -->
The test guard's restore command works exactly as printed, and the block says when main was taken in
A session armed in its own linked worktree but launched from the main checkout was told to restore from the main checkout, where its
record is not, so the one command the lock allows failed with `no armed session`. The command now names the checkout that holds the
record. In host mode it also names the state folder, so it runs in a plain terminal without the host's variables or `TMPDIR`. A protected
file that changed only because main was taken in still locks the session, on purpose: a session uses the owner's GitHub login, so nothing
it can read proves that somebody else made the change. The message now says when the changed files are exactly the ones committed in
`HEAD`, warns not to commit the older versions the restore brings back, and says to start a new session to work on the new ones. The rules
that were tried and how each was beaten: `docs/evidence/guard-main-taken-in.md`.
