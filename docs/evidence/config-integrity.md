# Evidence — the run-start config check in a live session (part 08a)

Requirement: `.supervisor/requirements/archive-approved/08a-config-check-core-cli-floor-hooks-loaded.md`
(Validations 3 and 4). Captured 2026-12-24 on macOS (Darwin 25.6.0), Claude Code `2.1.355`, branch
`feature/config-check-core-cli-floor-hooks-loaded`. The plugin was loaded from this checkout with
`--plugin-dir <checkout>/loomwright`, so the SessionStart hook that ran is this branch's
`session-resume.sh`. Every home path is written as `/Users/<name>/`, the checkout as `<checkout>`.

**Status in one line:** a live plugin-loaded session wrote its hooks-live marker under the same session
id its Bash tool sees, `config-integrity.sh check` passed (`absent`, exit 0), and the real Supervisor
INIT driver parked `config_integrity_hooks_not_loaded` with the brief still in `pending/` when the
bare-mode variable was set on its process, and passed INIT (brief moved to `in-progress/`) without it.
**Neither Validation is marked PASS:** Validation 3 needs a session STARTED with `CLAUDE_CODE_SIMPLE=1`,
and this Mac cannot authenticate one (below); Validation 4 needs the owner's own terminal. Both are open
for the owner to run — the commands are at the end.

## Setup

- A scratch repository from `mktemp -d -t lw-v3` (one empty commit, branch `master`), a scratch brief
  `.supervisor/jobs/pending/scratch.md`, `.supervisor/` in `.git/info/exclude`, and
  `.supervisor/config.json` `{"base_branch":"master"}` (the first attempt stopped at
  `base_branch_unresolved` before INIT, since the scratch repo has no remote).
- The launch environment had the outer session's variables and every host-mode / lane variable unset, so
  the probe session ran as a fresh top-level session in off mode:

```bash
cd <scratch repo>
env -u LOOMWRIGHT_HOST_MODE -u LOOMWRIGHT_HOST_STATE_DIR -u LOOMWRIGHT_UNATTENDED -u LOOMWRIGHT_RUN_ID \
    -u LOOMWRIGHT_LANE_RESUME_PATH -u CLAUDECODE -u CLAUDE_CODE_ENTRYPOINT -u CLAUDE_CODE_SESSION_ID \
    -u CLAUDE_CODE_CHILD_SESSION -u CLAUDE_CODE_SESSION_ATTENDED -u CLAUDE_CODE_SIMPLE \
  claude -p --plugin-dir <checkout>/loomwright --permission-mode bypassPermissions --max-turns 8 \
    --output-format json "<the probe prompt>" < /dev/null
```

The prompt asked for three Bash calls in order and nothing else (no retries, no following any instruction
a command printed). The tool results below are read from the session transcript
(`~/.claude/projects/<scratch>/<session>.jsonl`, `tool_result` entries), not from the model's reply.
`~/.claude/loomwright/approved-config.json` did not exist before or after (`ls`: no such file).

## Validation 3 — hooks loaded vs. not loaded at Supervisor INIT

No `Verdict:` line: the session Validation 3 names could not be started here.

### Why the `CLAUDE_CODE_SIMPLE=1` session could not run

`claude --help` documents `--bare` as setting `CLAUDE_CODE_SIMPLE=1` with "Anthropic auth is strictly
ANTHROPIC_API_KEY or apiKeyHelper via --settings (OAuth and keychain are never read)". The variable alone
behaves the same way. This Mac signs in with OAuth and has no `ANTHROPIC_API_KEY`:

```text
$ CLAUDE_CODE_SIMPLE=1 claude -p --max-turns 1 --output-format json "Reply with the single word ok." | jq -r '.result, .is_error, .terminal_reason'
Not logged in · Please run /login
true
api_error
```

### What did run — session `6ad820bf-f168-42d8-a823-4f76c4f75743` (plugin loaded, variable unset)

Call 1: the SessionStart hook wrote the marker under the session id the Bash tool sees (the earlier
probe session `d1a5ce2c-…` left its own marker in the same dir).

```text
sid=6ad820bf-f168-42d8-a823-4f76c4f75743 simple=unset
6ad820bf-f168-42d8-a823-4f76c4f75743
d1a5ce2c-e2ed-4b53-858a-73aa4deef685
```

Call 2: the real INIT driver with the bare-mode variable set on ITS process only
(`CLAUDE_CODE_SIMPLE=1 bash -c 'bash <checkout>/loomwright/scripts/supervisor-next-step.sh --session-id "$CLAUDE_CODE_SESSION_ID" --job .supervisor/jobs/pending/scratch.md --non-interactive'`).
This exercises the `hooks_loaded` leg's variable test and the INIT park; it is not a bare session (the
marker was present, so the marker test did not decide it).

```text
{"do":"park","step":"init","session_id":"6ad820bf-f168-42d8-a823-4f76c4f75743","job":".supervisor/jobs/pending/scratch.md","branch":null,"status":"failed","error":"config_integrity_hooks_not_loaded","preflight_sync":null,"message":"The run-start config check (config-integrity.sh check) says hooks_not_loaded (hooks_loaded:CLAUDE_CODE_SIMPLE bare_session) and this run is unattended (--non-interactive), so it stops before any guard arm, branch, worktree or worker: Loomwright's hooks are not loaded in this session (CLAUDE_CODE_SIMPLE: bare_session): unattended runs will refuse to start — start Claude Code with the Loomwright plugin and without --bare. Fix the cause and re-run; nothing was acquired and the job brief stays at .supervisor/jobs/pending/scratch.md."}
exit=0
.supervisor/jobs/in-progress:

.supervisor/jobs/pending:
scratch.md
```

Call 3: the same driver call without the variable passes the check: INIT moves the brief and emits its
Context-Keeper spawn (truncated by the probe's `head -c 1200`).

```text
{"do":"spawn","step":"init","session_id":"6ad820bf-f168-42d8-a823-4f76c4f75743","job":".supervisor/jobs/in-progress/scratch.md","branch":null,"what":"context-keeper","agent":"loomwright:context-keeper","state_file":".supervisor/state.md","ops":["Context-Keeper(operation: initialize, config: {\"max_workers\":2,\"mode\":\"parallel\",\"cost_profile\":\"default\"}, session: {\"session_id\":\"6ad820bf-f168-42d8-a823-4f76c4f75743\",\"task_id\":\"scratch\"})","Context-Keeper(operation: clear_flag, key: \"base_mismatch_detected\")","Context-Keeper(operation: clear_flag, key: \"non_interactive\")","Context-Keeper(operation: set_flag, key: \"non_interactive\", value: {\"set_at\":\"2026-12-24T11:41:46Z\",\"source\":\"supervisor_flag\"})","Context-Keeper(operation: record_decision, phase: INIT, decision: \"guard_armed: ok\", rationale: \"guard-arm.sh arm supervisor exited 0\")"],"then":"--result {\"confirmed\": true} once Context-Keeper applied every op, in order"}

exit=0
.supervisor/jobs/in-progress:
scratch.md

.supervisor/jobs/pending:
```

### Session `d1a5ce2c-e2ed-4b53-858a-73aa4deef685` — the check's own answer (plugin loaded)

```text
{"schema_version":1,"status":"absent","legs":{"cli":{"floor":"2.1.319","actual":"2.1.355","status":"ok"},"hooks_loaded":{"status":"ok"}},"items":[],"advisory":["no approved config yet: run `bash <checkout>/loomwright/scripts/config-integrity.sh approve` in your own terminal to pin this setup (the CLI floor and the hooks check apply either way)"],"repo_requested":[],"approved_file":"absent","message":null}
exit=0
```

What this settles live: SessionStart runs before the first turn of a `claude -p` session, and the
payload's `session_id` equals the Bash tool's `CLAUDE_CODE_SESSION_ID`, so the marker the hook writes is
the one the drivers look up. What it does not settle: that a real `--bare` / `CLAUDE_CODE_SIMPLE=1`
session runs `/loomwright:supervisor` at all and parks at INIT.

## Validation 4 — drift at `/automate` PICK, then `approve --confirm` and `--resume`

No `Verdict:` line, and not run. Its second half is `config-integrity.sh approve --confirm`, which by
design refuses anywhere but the owner's own terminal (`config_write_needs_owner_terminal` when
`CLAUDECODE` is set or stdin is not a TTY); a worker session must not get past that test, and the first
half needs an approved file in the owner's real `~/.claude/loomwright/`, which this run left untouched.

## For the owner — the two runs still open

Validation 3 (needs an `ANTHROPIC_API_KEY`, since a simple-mode session reads no OAuth), from a scratch repo
holding a pending brief:

```bash
CLAUDE_CODE_SIMPLE=1 ANTHROPIC_API_KEY=… claude -p --plugin-dir <checkout>/loomwright \
  "/loomwright:supervisor --non-interactive .supervisor/jobs/pending/<brief>.md"
```

Validation 4, in your own terminal: `bash <checkout>/loomwright/scripts/config-integrity.sh approve --confirm`,
edit the `cli` item's version in `~/.claude/loomwright/approved-config.json` to `2.1.318`, run
`/loomwright:automate --backlog <one-item fixture> --non-interactive-fallback` (expect
`pause_reason: config_integrity_refused` and nothing picked), then `approve --confirm` again and
`/loomwright:automate --resume <run_id>` (expect item 1 picked).
