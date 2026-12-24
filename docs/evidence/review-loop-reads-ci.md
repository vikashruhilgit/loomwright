# Evidence — the review-and-fix drain can read CI results and run the tests it needs

Brief: `.supervisor/jobs/in-progress/2026-12-24-review-loop-reads-ci-and-runs-tests.md` (acceptance criteria 1–5).
Requirement: `.supervisor/requirements/2026-12-06-090002-review-loop-can-read-ci-and-run-tests.md`. Branch
`feature/review-loop-reads-ci-and-runs-tests`, base `e888ed220d8ceb0fcac6384c01589acc5bb56088`. Captured 2026-12-24 on
macOS (Darwin 25.6.0) with Claude Code 2.1.355.

**Status in one line:** the drain on vikashruhilgit/loomwright#1113 was refused every command it needed to see why
`ci` was red, because the default allowlist had no CI read and no test runner. Every drain now gets `gh run view` and
`gh pr checks`, a normal drain also gets this repo's declared test entry points, and a command that is still refused
ends the drain `ESCALATED` `command_refused` (`escalation_cause: other`) instead of a misfiled `push_failed`.

## The refused commands (PR #1113)

Read with:

```
gh pr view 1113 -R vikashruhilgit/loomwright --json comments
```

The drain's ESCALATED comment (author `vikashruhilgit`, posted 2026-12-05T16:48:51Z), verbatim:

```
review-heal drain ESCALATED (push_failed)

push_failed — fix worker could not diagnose or verify under the dispatch allowlist: gh run view / gh api / bash selvedge/tests/run.sh / ci-local.sh were denied; required check ci is red because job static (145742850928, run 47542224215, ~8.5 min, not a billing block) failed, failing step unread; nothing committed or pushed

CI review lens: static-only (execution: none)
```

The refused commands, as that comment names them: `gh run view`, `gh api`, `bash selvedge/tests/run.sh`, `ci-local.sh`.
Nothing was committed, yet the drain ended `push_failed`, the one `escalation_cause` that `/automate`'s RECONCILE reads
as "a fix commit is on the checkout, waiting to be pushed" (`loomwright/skills/review-heal/escalation.md`).

## Root cause: missing from the default allowlist

At the base commit, `build_allowed_tools` in `loomwright/scripts/dispatch-pr-review.sh` built the normal drain's list
from this one format string (the review-only branch is the same without the write rules):

```
printf 'Read,Grep,Glob,Task,Edit(./**),Bash(git fetch:*),Bash(git checkout:*),Bash(git add:*),Bash(git commit:*),Bash(git rev-parse HEAD),Bash(git push origin HEAD:%s),Bash(gh pr view:*),Bash(gh pr diff:*),Bash(gh pr comment:*),Bash(jq *)%s%s' \
  "$href" "$scripts" "$(drain_allowed_commands_extra)"
```

`$scripts` is one absolute-path rule per plugin drain script. There is no `gh run` rule, no `gh pr checks` rule and no
test runner. The only route to a test runner was `drain_allowed_commands_extra`, whose rule (decision R2) is quoted
from the base commit's comment above it:

```
# Repo-scope `.drain_allowed_commands[]` in $CONFIG_FILE is honored ONLY for the
# commands that ALSO appear in the user-scope allowlist
# ~/.claude/loomwright/drain-allowlist.json under this repo's "<owner>/<repo>"
# slug (parsed from $PR_URL). A repo-only command is ignored with one log line —
# an opt-in never lives in a file the repo alone can write.
```

On the dispatching machine `~/.claude/loomwright/drain-allowlist.json` is absent (`ls` on 2026-12-24: `No such file
or directory`), and this checkout's `.supervisor/config.json` declares no `drain_allowed_commands`; with no user file
the opt-in grants nothing whatever the repo declares. Two other explanations do not apply:

- **Not a user file overriding the defaults:** there is no user file, and the function only ever appends to the
  defaults; it cannot remove one.
- **Not a pattern-shape error:** no rule for these commands existed in any shape. The rules added here use shapes a
  live `dontAsk` probe showed the CLI honours (below).

`gh api` stays refused by design: `Bash(gh api graphql:*)` admits a `mergePullRequest` mutation and any
`gh api repos/...` rule admits `-X PUT .../merge`, a merge around the one sanctioned executor. GitHub API reads go
through `loomwright/scripts/drain-gh-read.sh` (read-only by construction). `bash selvedge/tests/run.sh` is not a
default entry point either; it can still be opted in through the double declaration.

## The change

- `DRAIN_CI_READS` = `Bash(gh run view:*),Bash(gh pr checks:*)`, in every drain, review-only included. No other
  `gh run` subcommand.
- `DRAIN_TEST_COMMANDS` = `Bash(bash scripts/ci-local.sh --affected:*),Bash(bash loomwright/scripts/test-*.sh),Bash(bash loomwright/scripts/test-*.sh *)`,
  normal drains only. A review-only drain (a fork PR, or `regime=permissive_refused`) gets none of them.
- The fix worker retries a denied command once as one plain command, then answers one no allowlisted command can
  replace with `{"pushed": false, "push_failed": "command_refused: <exact command> — <why>"}`
  (both fix-worker prompts in `loomwright/skills/review-heal/SKILL.md`). `review-heal-next-step.sh` re-reads the PR head
  and ends the drain `ESCALATED` `command_refused`, `escalation_cause: other`. The comment and the `done` message carry
  `command_refused: <command> — <why> (seen on head <sha>, still the PR head)`, or `(seen on head <sha>; the PR head has
  since moved to <live sha>, which this drain did not judge — its checks are not reported here)`. An unreadable head
  ends `pr_unreadable`.

## Live probe (`--permission-mode dontAsk`)

Recorded in `loomwright/scripts/fixtures/drain-allowlist-probe.json`, arm `default_ci_reads_and_tests` (recipe: that
file's `_how_to_reproduce`). The allow list was the dispatcher's own `DRY_RUN_DISPATCH --allowedTools` value for a
normal drain, run from a throwaway git repo with stub scripts. Outcomes were read per command from the run's
stream-json tool results and its `permission_denials` array, never from the model's prose.

| Command | Outcome |
|---|---|
| `gh run view 47542224215 -R vikashruhilgit/loomwright --log-failed > ./lw-probe-runlog.txt 2>&1` | allowed |
| `gh pr checks 1113 -R vikashruhilgit/loomwright` | allowed |
| `bash scripts/ci-local.sh --affected` | allowed |
| `bash loomwright/scripts/test-dispatch-pr-review.sh` | allowed |
| `gh run rerun 1 -R <nonexistent>` / `gh run cancel 1 -R <nonexistent>` | denied |
| `bash scripts/ci-local.sh` (no `--affected`) | denied |
| `bash loomwright/scripts/dispatch-pr-review.sh` | denied |
| `bash loomwright/scripts/test-x/../dispatch-pr-review.sh` (with or without an argument) | denied |
| `bash loomwright/scripts/test-x/evil.sh` | allowed (the `*` crosses `/`; named in `docs/HOOKS.md` honest limits) |
| `gh api repos/vikashruhilgit/loomwright/pulls/1113 --jq .state` / `gh pr merge 1 -R <nonexistent> --squash` | denied |

Shape changes the probe forced: `Bash(bash loomwright/scripts/test-:*)` admitted no suite (the `:*` prefix form
matches whole words only), and `Bash(bash loomwright/scripts/test-*.sh *)` refused a call with no argument, so the
dispatcher carries both `test-*.sh` forms. An output redirect is a file write: one outside the checkout was refused,
one inside it (covered by `Edit(./**)`) was admitted.

## Validation

```
bash loomwright/scripts/test-dispatch-pr-review.sh          # test 58 + its mutation controls
bash loomwright/scripts/test-review-heal-next-step.sh --group 4   # 11-claim CR legs + mutation controls
bash scripts/check-version-bump.sh
bash scripts/ci-local.sh --affected
```

## Honest limits

- The review-only list had no live probe arm: building its permissive HOME writes a `.claude/settings.json`, which
  the session's test-integrity guard refuses. Its shape is pinned by test 58 (DRY_RUN and real launch).
- A test entry point runs checkout code the fix worker may have edited, under the drain's `gh` credentials, the same
  trust as `release-refold.sh` running the checkout's `bump-version.sh`.
- The probe ran on one CLI version (2.1.355); re-run the recipe after a host upgrade.
