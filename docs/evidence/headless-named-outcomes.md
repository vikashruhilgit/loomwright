# Evidence — headless /automate runs end with a named outcome at every question

Requirement: `.supervisor/requirements/archive-approved/09-headless-runs-end-with-a-named-outcome-at-every-question.md`
(Validations 5 and 6). Captured 2026-12-23 on macOS (Darwin 25.6.0), Claude Code `2.1.353`, branch
`feature/headless-named-outcomes`. Every run below was started from a `mktemp -d` directory under `/tmp`, never
from this checkout, with every `LOOMWRIGHT_*`, `CLAUDE_CODE_*`, `CLAUDECODE`, `CLAUDE_PID`,
`CLAUDE_AGENT_SDK_VERSION` and `CLAUDE_EFFORT` variable of the calling lane session removed (`env -u …`), so
each child was a plain print-mode session: no relay hook, no permission host. stdin was `/dev/null`.

**Status in one line:** a plain `claude -p` session has no `AskUserQuestion` in its tool set (two probe runs,
two models), and a headless `/loomwright:automate "<prompt>" --non-interactive-fallback` whose Product Owner
raised 6 flags ended with `automate: po_needs_owner_non_interactive (6 flags)` and wrote no run file.

## Validation 5 — what print mode does to the ask tool

Recorded in `loomwright/scripts/fixtures/print-mode-ask-probe.json`.

### Command

```bash
cd "$(mktemp -d)"          # an empty dir outside any repo
env -u LOOMWRIGHT_RUN_ID -u LOOMWRIGHT_UNATTENDED -u CLAUDECODE -u CLAUDE_CODE_SESSION_ID \
    -u CLAUDE_CODE_ENTRYPOINT …   # every LOOMWRIGHT_* / CLAUDE_CODE_* marker the caller had
  claude -p "Reply with the single word ok." --output-format stream-json --verbose \
    --model haiku --max-turns 1 < /dev/null > stream.jsonl
# second run: the same without --model (the default model)
```

Both runs exited 0 with result `ok`. The excerpt is each run's `system/init` event, reduced to the fields
that matter here; the MCP tool names (the account's connected services) are counted, not listed.

Verdict: PASS for 09-headless-runs-end-with-a-named-outcome-at-every-question Validation 5

```text
run 1 (--model haiku)
{"type": "system", "subtype": "init", "claude_code_version": "2.1.353", "model": "claude-haiku-5-5", "permissionMode": "auto", "tools (built-in)": ["Task", "Bash", "CronCreate", "CronDelete", "CronList", "Edit", "EnterWorktree", "ExitWorktree", "ListAgents", "ListMcpResourcesTool", "McpTaskCheck", "Monitor", "NotebookEdit", "PushNotification", "Read", "ReadMcpResourceDirTool", "ReadMcpResourceTool", "RemoteTrigger", "ReportFindings", "SavePlugin", "ScheduleWakeup", "SendMessage", "Skill", "TaskStop", "ToolSearch", "WebSearch", "Workflow", "Write"], "tools (mcp__*, names omitted)": 226}
AskUserQuestion in tools: False

run 2 (default model)
{"type": "system", "subtype": "init", "claude_code_version": "2.1.353", "model": "claude-opus-5-5", "permissionMode": "auto", "tools (built-in)": ["Task", "Bash", "CronCreate", "CronDelete", "CronList", "Edit", "EnterWorktree", "ExitWorktree", "ListAgents", "McpTaskCheck", "Monitor", "NotebookEdit", "PushNotification", "Read", "RemoteTrigger", "ReportFindings", "SavePlugin", "ScheduleWakeup", "SendMessage", "Skill", "TaskStop", "ToolSearch", "WebSearch", "Workflow", "Write"], "tools (mcp__*, names omitted)": 1}
AskUserQuestion in tools: False
```

**Reading:** the ask tool is ABSENT in plain print mode on this host, so the brief's C1 "if PRESENT" branch
does not apply: the Question-gate inventory's HP context cites the fixture as the evidence that a gate there
cannot ask even without the flag. **Not probed:** a print-mode session whose host supplies a relay or a
permission host (an `/automate` phase session, a lane session such as the one that captured this file) — that
kind can carry the ask tool, which is why the inventory keeps HR apart from HP; other CLI versions.

## Validation 6 — a headless PO stop is not `done`

### Setup

- A scratch repository `/tmp/v6sandbox.xKptPJ`: `git init -b main`, one commit holding a two-line `README.md`
  ("An empty project used for a headless /automate probe."), no remote.
- The plugin was loaded from this checkout with `--plugin-dir <checkout>/loomwright` and the installed
  `loomwright@atelier` copy disabled for the session with `--settings`; the run's `system/init` lists the
  loomwright plugin at `<checkout>/loomwright` only, so this branch's prose is what ran. That session's tool
  list also had no `AskUserQuestion` (25 built-in tools and one MCP tool, the same set as probe run 2), so
  both can't-ask triggers held at once: the flag and the absent ask tool.
- The prompt names an "existing" service the repository does not have, so Product Owner's Assumption Check has
  flags to raise. One attempt, bounded by `--max-turns 60`, `--max-budget-usd 6` and a 10-minute kill.

### Command

```bash
cd /tmp/v6sandbox.xKptPJ
ls .supervisor/automate
env -u LOOMWRIGHT_RUN_ID -u LOOMWRIGHT_UNATTENDED -u CLAUDECODE …   # as for Validation 5
  claude -p '/loomwright:automate "Add rate limiting to the existing payments service refund endpoint, reusing the Redis cluster we already run in production" --non-interactive-fallback' \
    --output-format stream-json --verbose --max-turns 60 --max-budget-usd 6 \
    --plugin-dir <checkout>/loomwright --settings '{"enabledPlugins":{"loomwright@atelier":false}}' \
    < /dev/null > v6.jsonl
ls .supervisor/automate
```

Exit 0; result `success` after 13 turns, ~65 s, USD 0.94; session `6f4fef76-e378-4977-96db-6d94d3227c80`.

Verdict: PASS for 09-headless-runs-end-with-a-named-outcome-at-every-question Validation 6

```text
$ ls .supervisor/automate            # before
ls: .supervisor/automate: No such file or directory

# the coordinator's steps (tool calls from the transcript, abridged)
automate-helpers.sh lane-info        -> lane-info: not a lane (…)   exit=1
automate-helpers.sh meta-entry       -> meta-entry: off
automate-next-step.sh --resume .supervisor/automate … --non-interactive
                                     -> next-step: --resume: not a directory: .supervisor/automate   exit=2
mkdir -p .supervisor/automate && automate-helpers.sh pick-guard .supervisor/automate   -> ok
automate-helpers.sh intake-lookup '…' -> intake-lookup: no key
Skill loomwright:product-owner  args: "Add rate limiting … in production" --non-interactive

# the end of the run's final result text
**Open questions (6)**
1. **Missing prerequisite:** the request says "existing payments service", but no such service exists here.
2. **Missing prerequisite:** there is no refund endpoint to limit.
3. **Missing prerequisite:** there is no Redis client, config or connection details for "the Redis cluster we already run".
4. **Architecture conflict:** there are no documented architecture rules to check the design against. …
5. **Missing proof:** there is no test framework or CI command, so I can't name what would show the change works before merge.
6. **Unknown response format:** I can't tell from the code what a client should get when a refund is limited. …

**Draft story (not saved)**
- *Rate-limit refund requests.* **As a** payments operator, **I want** refund requests limited per client, …

**Final lines**
po_gate: needs_owner (6 flags)
automate: po_needs_owner_non_interactive (6 flags)

$ ls .supervisor/automate            # after
(empty — no run file)
$ find .supervisor -type f
.supervisor/logs/.lifecycle-heartbeat-debounce-main
.supervisor/logs/memory.log
.supervisor/logs/6f4fef76-e378-4977-96db-6d94d3227c80.jsonl
```

**Reading:** intake passed `--non-interactive` to Product Owner, Product Owner persisted nothing and printed
`po_gate: needs_owner (6 flags)`, and the run ended with `automate: po_needs_owner_non_interactive (6 flags)`,
its `<n>` copied from that line. No `.supervisor/automate/*.md` was written and no `.supervisor/requirements/`
file exists. **Honest limits:** (1) the coordinator created the empty `.supervisor/automate/` directory itself
(`mkdir -p` before `pick-guard`, the existing start step), so "no run file" means no file in it, not no
directory; (2) the model printed the flags and the draft story ABOVE the stop line, not below it as
`intake.md` §"Prompt source" orders them — the line is present and is the run's last line, but the order the
prose names is the model's to follow, not something this run proves; (3) one run, one prompt, one model.
