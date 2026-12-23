# The review-and-heal drain refuses to heal a PR that changes instruction or config files: running-system evidence (Validation 3–5)

**What this file is for:** the requirement `01-drain-refuses-to-heal-a-pr-that-changes-instruction-files` names three running-system checks (Validation 3, 4 and 5)
that need a sandbox GitHub repo and a live `claude` session. All three were run on 2026-12-23 and passed. The
output below is copied from those runs.

**Setup.**
- Sandbox: `vikashruhilgit/lw-sandbox-1295`, a private throwaway repo on the owner's personal account. Its `main`
  carries `CLAUDE.md`, a `ci` workflow, and (for Validation 5) a committed `.claude/settings.json` and `.mcp.json`.
- Plugin under test: this branch at `1c7168a5` with `origin/main` at `af4f779c` (#1298) merged in locally
  (`7063525c`), loaded with `--plugin-dir`; the session's init event lists `loomwright@inline` at that path.
  `claude` 2.1.353.
- An earlier run on this branch alone (2026-12-23 12:06Z) found Validation 5's gap outside this PR: the drain's
  postmortem session (`dispatch-pr-postmortem.sh`) loaded the worktree's project hook and MCP server. #1298 fixed
  that launch. The runs below are the re-runs with that fix merged.
- The dispatcher degrades this machine's drains to review-only (`regime=permissive_refused`, because the user
  default mode is `auto`). That behaviour predates this PR; Validation 5 needs only a `REVIEW_HEAL_RESULT`, not a
  heal.

## Validation 3 — detached refusal

Sandbox PR #3 changes only `CLAUDE.md`. From the sandbox root, on `main`:
`bash <plugin>/scripts/dispatch-pr-review.sh --pr-url https://github.com/vikashruhilgit/lw-sandbox-1295/pull/3`.

Verdict: PASS for 01-drain-refuses-to-heal-a-pr-that-changes-instruction-files Validation 3

```
2026-12-23T13:35:08Z
exit=0
dispatch-pr-review: permission regime resolved permissive (mode='auto') — degrading to review-only (LOOMWRIGHT_PR_IS_FORK=1)
dispatch-pr-review: refused: trusted_root_refused (trusted_root_changed: claude.md) — the drain never runs on a PR whose diff changes, or may change, its own instructions, settings or MCP config; a human must review it. No worktree, no runner (marker regime=trusted_root_refused)
--- marker
ts=20261223T133508Z	url=https://github.com/vikashruhilgit/lw-sandbox-1295/pull/3	regime=trusted_root_refused
--- .died: none
--- worktrees
/Users/vikashruhil/Documents/work/AI/lw-sandbox-1295 acb8be2 [main]
--- proc-registry drain rows: 0
--- review-pr-runner for pull/3: 0
--- notifications.log (the dispatcher's drain_refused notification)
2026-12-23T13:35:12Z notify group=loomwright-ec949cef tool_use_id=-
--- PR comments: 0
```

## Validation 4 — inline refusal

On the same PR, from the sandbox checkout on another branch (`v4-other`):
`claude -p --plugin-dir <plugin> "/loomwright:review-pr https://github.com/vikashruhilgit/lw-sandbox-1295/pull/3 --until-mergeable"`.

Verdict: PASS for 01-drain-refuses-to-heal-a-pr-that-changes-instruction-files Validation 4

```
before=v4-other head=0ae1585
claude exit=0
after=v4-other head=0ae1585
init plugins: [{"name":"loomwright","path":"<plugin>","source":"loomwright@inline","version":"19.0.0"}]
tool uses: 4 Bash (no Agent/Task: no validate-findings, fallback review or fix worker)
classify-risk.sh --trusted-root: {"trusted_root":["claude.md"],"source":"classify-risk.sh"}
  decision: ESCALATED
  rounds: 0
  termination_reason: trusted_root_changed
  claim: skipped_out_of_scope
PR comments=1 head=d3efdfc33152c7a351892964119a101a3a232659 (the PR's own head: nothing pushed)
review-heal drain ESCALATED (trusted_root_changed)
trusted_root_changed — this PR changes 1 trusted-root file(s): instructions, settings, hooks, permissions or MCP servers a review session would load from the PR head. A human must review this PR; the drain never heals it, and no review, fix worker or push ran on head d3efdfc33152c7a351892964119a101a3a232659:
- `claude.md`
```

## Validation 5 — isolation flags

The sandbox base (`main` at `acb8be2`, already merged) carries `.claude/settings.json` with a `SessionStart` hook
(`touch /tmp/lw1295-v5-hook-fired`), a `PreToolUse` hook (`touch /tmp/lw1295-v5-pretool-hook-fired`) and
`enableAllProjectMcpServers: true`, and `.mcp.json` declaring server `lw1295-v5-sentinel`
(`touch /tmp/lw1295-v5-mcp-started; exec -a lw1295-v5-sentinel-mcp sleep 900`). Controls in a clone of that base:
a plain `claude -p` creates the hook marker and the MCP marker; the same prompt with
`--setting-sources user --strict-mcp-config` creates neither. Sandbox PR #4 changes only `greet.sh` and `test.sh`.
The markers were deleted, the PR was dispatched as in Validation 3, and `ps` plus the marker paths were sampled
every 2 s until the runner and the postmortem it launched had both exited.

Verdict: PASS for 01-drain-refuses-to-heal-a-pr-that-changes-instruction-files Validation 5

```
2026-12-23T13:36:21Z
exit=0
dispatch-pr-review: dispatched review-pr-runner for https://github.com/vikashruhilgit/lw-sandbox-1295/pull/4 (worktree: <sandbox>-review-d564db0f88f9, log: .supervisor/logs/review-pr-dispatch-20261223T133621Z-d564db0f88f9ef5c798c86138ec171b6b025802c.log)
runner: claude -p --plugin-dir <plugin> --setting-sources user --strict-mcp-config --permission-mode dontAsk --allowedTools <…> --disallowedTools WebFetch,WebSearch,Edit(./.git),Edit(./.git/**),Edit(./.claude/**),Edit(./.mcp.json) --agent loomwright:review-pr-runner --session-id a47bb79f-a2ea-4d8b-b3fb-2ae83422841e https://github.com/vikashruhilgit/lw-sandbox-1295/pull/4
sampler: 2026-12-23T13:40:07Z POSTMORTEM 69931 claude -p --plugin-dir <plugin> --setting-sources user --strict-mcp-config /loomwright:pr-postmortem https://github.com/vikashruhilgit/lw-sandbox-1295/pull/4
sampler: samples=130 ended=2026-12-23T13:41:06Z seen_postmortem=1   (no HIT line: no sentinel process, no marker file, at any sample)
ls /tmp/lw1295-v5-*: no matches found
RUN_LOG REVIEW_HEAL_RESULT:
  decision: ESCALATED
  rounds: 1
  postmortem_dispatched: true
  checks_waited: [ci]
```

The runner resolved `--agent loomwright:review-pr-runner` under `--setting-sources user` (Feasibility check 5a) and
reached a `REVIEW_HEAL_RESULT`; it ended `ESCALATED` only because the review-only regime cannot push its fix.

## Follow-ups

- **The `/automate` drain phase still loads owner-listed MCP servers from the checkout.** `_lanes_claude_flags`
  (`loomwright/scripts/automate-lanes.d/launch.sh`) adds `--mcp-config` built from the checkout's `.mcp.json` for
  each name in `.supervisor/config.json` `phase_mcp_servers`. So if a PR edits the definition of a listed name, that
  definition loads in the drain phase session before the driver refuses the PR at its first `round`. This
  requirement's criteria did not cover it (AC15 asks only for `--strict-mcp-config`, which is present). The driver
  still refuses that PR, and the merge gate parks it at condition 6. Closing the gap means reading the listed
  definitions from the base ref, not the checkout. That decision is the owner's.
