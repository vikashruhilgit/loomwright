<!-- bump: minor -->
The review-and-fix drain reads CI, runs the declared tests, and names a command it was refused
On vikashruhilgit/loomwright#1113 the detached drain's fix worker was refused `gh run view`, `gh api`,
`bash selvedge/tests/run.sh` and `ci-local.sh`, committed nothing, and the drain ended `ESCALATED (push_failed)`,
which `/automate`'s RECONCILE reads as a fix commit waiting to be pushed although none existed. The cause was the
default allowlist (`build_allowed_tools` in `dispatch-pr-review.sh`): it had no CI read and no test runner, and
the only route to one, a `drain_allowed_commands` entry declared in both the repo config and the user-scope
`drain-allowlist.json`, granted nothing on a machine without that file. Every drain now gets the two read-only CI
reads `Bash(gh run view:*)` and `Bash(gh pr checks:*)` (no other `gh run` subcommand, still no raw `gh api`), and
a normal same-repo drain also gets the default test entry points `bash scripts/ci-local.sh --affected` and
`bash loomwright/scripts/test-<name>.sh`; a review-only drain (a fork PR, or a permissive regime) gets no test
entry point. A live `--permission-mode dontAsk` probe on Claude Code 2.1.355 confirmed the shapes and the
refusals (`drain-allowlist-probe.json` `default_ci_reads_and_tests`). A needed command the list refuses in
every single-command form (a denial is retried once as one plain command) is now answered
`command_refused: <command> — <why>`, and the driver ends the drain `ESCALATED` `command_refused` with
`escalation_cause: other`, after re-reading the PR head: the comment and the `done` message name the command, why,
and the head it was seen on, and say so when the live head moved and was not judged. Evidence:
`docs/evidence/review-loop-reads-ci.md`.
A refused command that is a `git push` in any spelling (`git -C <path> push`, an env prefix such as
`GIT_TRACE=1`, a tab or extra spaces) is still read as the push failure RECONCILE retries, never as `command_refused`.
