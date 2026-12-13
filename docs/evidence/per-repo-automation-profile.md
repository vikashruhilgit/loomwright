# Evidence — per-repo-automation-profile, Validation 6 (NOT RUN)

**Status: not run.** Validation 6 of `2026-12-05-093304-per-repo-automation-profile-set-via-setup` is a
running-system check: a real GitHub repo whose profile says `merge: auto`, `after_merge: continue` and
`cleanup: auto`, a two-item `## Queue`, and a real merge. It was not run while this change was built. The
implementing worker ran inside a `--parallel` lane worktree with no real repo it may merge into, and a real
merge is an outward action the owner has to authorise. This file therefore carries **no verdict line**, so the
`/automate` validation gate reads this step as unrun and asks the owner to run it or waive it. Nothing below is a
substitute for the run.

## What the owner runs

In a disposable GitHub repo the owner controls (a base branch with enforceable protection, or `trust_unprotected=true` in
the profile, and no high-risk paths in the two items):

```
# 1. set the profile for this repo (user scope; writes ~/.claude/loomwright/automation.json + automation.log)
bash "${CLAUDE_PLUGIN_ROOT}/scripts/automation-profile.sh" set "$PWD" merge=auto after_merge=continue cleanup=auto --by owner
bash "${CLAUDE_PLUGIN_ROOT}/scripts/automation-profile.sh" get "$PWD"       # every key with (source: profile|default)

# 2. a folder with two small, independent requirement files, then, with no --auto-merge and no --mode:
/automate --folder <dir> --limit 2
```

Expected, read from `.supervisor/automate/<run_id>.md`:

1. `## Run Config` starts `- mode: safe (source: default)` at INIT and reads `- mode: auto-merge (source: profile)`
   after the first PICK.
2. The first item's `## Progress` shows `gate-eval: MERGE` (the merge went through `gate-eval`, the one merge
   executor), then its close-out with no `AUT-LEFTOVER` question: any `safe` leftover appears as a
   `closeout: cleaned …` line, never as an asked row.
3. The second item's `picked` line follows in the same coordinator session, preceded by one
   `same-session: continuing <item> in session <sid> (profile after_merge: continue)` line.

To record a PASS, the owner appends the run's commands and those run-file excerpts in a fenced block, with the
declared verdict line for this item and Validation 6 (the form `skills/automate-loop/modes-and-merge-gate.md` §9
names: column 0, outside any fence, above the fenced output), and links this file from the PR body.

## What was run instead (supporting, hermetic, not Validation 6)

The behaviour above is covered by stubbed-`gh` suites that never touch a real repo or the developer's real
profile (the store resolves through `LOOMWRIGHT_AUTOMATION_PROFILE_DIR` or the hermetic shim, never `$HOME`):

- `bash loomwright/scripts/test-automation-profile.sh` — the profile's get/set/warn, refusals, atomic write and
  log lines: `test-automation-profile: 28 passed, 0 failed` (run while this change was built).
- `test-automate-next-step.sh --part 23-automation-profile` (mode raise, `merge: never` refusals, `after_merge:
  continue`, `cleanup: auto` on every plain settle and the watcher launch), `test-automate-helpers.sh` part
  `22-required-reviews` (the gate's pre-check, condition 3b and the profile trust in condition 4) and
  `test-automate-lanes.d/01-create-to-wait.sh` (the `--parallel` stderr line) — run by the subtasks that added
  them and again by `bash scripts/ci-local.sh --affected` on the finished diff.

These prove the script logic against stubs. They do not prove a real GitHub merge, a real close-out or the
second PICK in a live coordinator session, which is what Validation 6 exists to show.
