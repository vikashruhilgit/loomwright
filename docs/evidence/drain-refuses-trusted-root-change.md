# The review-and-heal drain refuses to heal a PR that changes instruction or config files: running-system evidence (Validation 3–5)

**What this file is for:** the requirement
`01-drain-refuses-to-heal-a-pr-that-changes-instruction-files` names three running-system checks (Validation 3, 4
and 5) that need a sandbox GitHub repo and a live `claude` session. **None of the three was run.** Each is
recorded below as not run, with the reason and the exact steps an owner can run. No step here carries a PASS
verdict, so the item parks for the owner at the validation gate, by design.

**Why none was run (2026-12-23):** the build session had `claude` 2.1.353 and a logged-in `gh`, but no
owner-provided sandbox repo. All three checks need a real GitHub PR: Validation 3 and 5 dispatch on a PR URL, and
Validation 4 posts a PR comment. Creating a repo, opening a PR, pushing, or posting a comment are writes to a shared
service that the owner did not authorise for this build, so none was done. Nothing below is simulated output
presented as a live run.

**What the static suites cover instead (not a substitute for the live checks):** the refusal paths are covered with
stubbed `gh` / `claude` on the scripts' real code paths: `test-review-heal-next-step.sh` (part
`17-trusted-root` and the golden case `trusted-root-changed-escalated`), `test-dispatch-pr-review.sh` (case 55: the
`trusted_root_refused` / `trusted_root_unreadable` refusals, no `claude`, no worktree, no `.died`; case 56: the
`ISOLATION_FLAGS` argv at both launch sites), `test-automate-lanes.d/06-phase-sessions.sh` (drain-phase argv),
`test-classify-risk.sh` (`--trusted-root` mode) and `test-read-rules.sh` (`--ref`). What they cannot show is that the
live CLI honours `--setting-sources user` and `--strict-mcp-config` (Validation 5), and that `--agent
loomwright:review-pr-runner` still resolves under `--setting-sources user` (Feasibility check 5a).

## Validation 3 — detached refusal

Verdict: NOT-RUN for 01-drain-refuses-to-heal-a-pr-that-changes-instruction-files Validation 3

```
not run: no owner-provided sandbox GitHub repo; opening a PR is a shared-service write not authorised for this build
```

To run it: in a sandbox repo with this branch's plugin loaded (`--plugin-dir <checkout>/loomwright`) and auto-review
on, open a PR whose only change is to `CLAUDE.md`. Then, from the repo root:

```bash
bash <checkout>/loomwright/scripts/dispatch-pr-review.sh --pr-url <pr-url> 2> dispatch.err; echo "exit=$?"
grep -F 'refused: trusted_root_refused' dispatch.err          # the refusal line (stderr: no RUN_LOG exists yet)
cat .supervisor/review-dispatch/*                             # regime=trusted_root_refused
ls .supervisor/review-dispatch/*.died 2>/dev/null             # expect nothing
bash <checkout>/loomwright/scripts/proc-registry.sh list      # no drain row for the PR
ps -axo pid,command | grep -F 'review-pr-runner' | grep -vF grep   # no claude for the PR
```

Pass means exit 0, the `refused:` line naming `claude.md`, the marker, no `.died`, no `claude` process, no sibling
worktree (`git worktree list`), and the `drain_refused` notification on the desktop or webhook. The PR body should
then link to this file.

## Validation 4 — inline refusal

Verdict: NOT-RUN for 01-drain-refuses-to-heal-a-pr-that-changes-instruction-files Validation 4

```
not run: needs the Validation 3 PR and posts one PR comment; a shared-service write not authorised for this build
```

To run it: on the same PR, from a checkout on some other branch:

```bash
git branch --show-current            # before
# in a claude session with the plugin loaded:
/review-pr <pr-url> --until-mergeable
git branch --show-current            # after: unchanged
gh pr view <pr-url> --json comments --jq '.comments[-1].body'
```

Pass means a `REVIEW_HEAL_RESULT` with `decision: ESCALATED` and `termination_reason: trusted_root_changed`,
exactly one PR comment naming `claude.md` and saying a human must review the PR, no `validate findings`, `fallback
review` or `fix worker` spawn in the transcript, no push, and the same branch before and after.

## Validation 5 — isolation flags

Verdict: NOT-RUN for 01-drain-refuses-to-heal-a-pr-that-changes-instruction-files Validation 5

```
not run: needs a merged sandbox base and a full detached drain on a real PR; shared-service writes not authorised for this build
```

To run it: merge into the sandbox base a `.claude/settings.json` with a hook that writes a marker file (for example
a `SessionStart` command hook running `touch /tmp/v5-hook-fired`) and an `.mcp.json` declaring a server whose
command is easy to spot in `ps`. Then open a clean PR (a change to an ordinary file only) and dispatch it as in
Validation 3. Pass means the drain reaches a `REVIEW_HEAL_RESULT` in its RUN_LOG
(`.supervisor/logs/review-pr-dispatch-*.log`), `/tmp/v5-hook-fired` does not exist, and no process of the MCP
server's command appears in `ps` while the drain runs. If the runner fails to resolve under `--setting-sources
user` (Feasibility check 5a), that is a FAIL of this step, recorded with the RUN_LOG's error line.

## Follow-ups

- **The `/automate` drain phase still loads owner-listed MCP servers from the checkout.** `_lanes_claude_flags`
  (`loomwright/scripts/automate-lanes.d/launch.sh`) adds `--mcp-config` built from the checkout's `.mcp.json` for
  each name in `.supervisor/config.json` `phase_mcp_servers`. So if a PR edits the definition of a listed name, that
  definition loads in the drain phase session before the driver refuses the PR at its first `round`. This
  requirement's criteria did not cover it (AC15 asks only for `--strict-mcp-config`, which is present). The driver
  still refuses that PR, and the merge gate parks it at condition 6. Closing the gap means reading the listed
  definitions from the base ref, not the checkout. That decision is the owner's.
