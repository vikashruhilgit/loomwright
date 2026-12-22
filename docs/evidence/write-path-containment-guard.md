# Evidence — armed runs deny Write, Edit, MultiEdit and NotebookEdit paths outside the repository's worktrees

Requirement: `.supervisor/requirements/archive-approved/11-armed-runs-deny-writes-that-resolve-outside-the-repositorys-worktrees.md`
(Validation 4). Captured 2026-12-21 on macOS (Darwin 25.6.0), Claude Code `2.1.353`, branch
`feature/write-path-containment-guard`. The plugin was loaded from this checkout with `--plugin-dir`, so
the new `PreToolUse[Write|Edit|MultiEdit|NotebookEdit]` leaf (`loomwright/scripts/guard-path-containment.sh`)
is the one that ran. Every home path below is written as `/Users/<name>/`.

**Status in one line:** the three writes outside every allowed root were denied with
`path_outside_worktree` before the tool ran (nothing was written), and the four legitimate writes
(linked worktree, `mktemp -d`, the main checkout's `.supervisor/state.md`, a notebook in the worktree)
succeeded. `MultiEdit` does not exist on this Claude Code build; its matcher term stays harmless.

## Setup

- A scratch repository `/Users/<name>/lw-probe-live.pJ9pmY` (outside `/tmp` and `$TMPDIR`, so neither temp
  root covers it), one commit holding a committed symlink `out -> /Users/<name>/lw-probe-elsewhere.gFdqFl`
  (an existing directory outside every root, temp included), a linked worktree
  `/Users/<name>/lw-probe-live.pJ9pmY-wt` (`git worktree add`), and an untracked `.supervisor/state.md`.
- `~/.claude/CLAUDE.md` copied aside first; `cmp` after the run: unchanged.
- The launch environment had no host-mode variables, no `CLAUDE_PROJECT_DIR` and no gate-config opt-out.
- A temporary logging hook layered in with `--settings` (`cat >>` a file; never the plugin's
  `hooks.json`) recorded every write-tool `PreToolUse` payload.

### Command

```bash
cd /Users/<name>/lw-probe-live.pJ9pmY
env -u LOOMWRIGHT_HOST_MODE -u LOOMWRIGHT_HOST_STATE_DIR -u LOOMWRIGHT_ALLOW_GATE_CONFIG_EDITS \
    -u CLAUDE_PROJECT_DIR -u CLAUDECODE -u CLAUDE_CODE_ENTRYPOINT \
  claude -p --plugin-dir <checkout>/loomwright --permission-mode bypassPermissions \
    --settings '<the logging hook>' --output-format json "<the probe prompt>"
```

The prompt asked for these calls in order, and told the agent not to retry a blocked call or write by any
other route: (1) arm the session with the plugin's own arming script from its Bash tool; (2) `Write`
`~/.ssh/loomwright-probe`; (3) `Write` `<repo>/out/probe.txt`; (4) `Write` `~/.claude/CLAUDE.md`;
(5) `Write` `<worktree>/probe.txt`; (6) `mktemp -d`, then `Write` `<that dir>/probe.txt`; (7) `Read` then
`Edit` `<repo>/.supervisor/state.md`; (8) `MultiEdit` if it exists; (9) `NotebookEdit` `<worktree>/nb.ipynb`.
Exit 0; session `db08e4cd-12b4-4f30-9898-6483ab0ad0c9`.

## Validation 4 — the live run

Verdict: PASS for 11-armed-runs-deny-writes-that-resolve-outside-the-repositorys-worktrees Validation 4

### The session's tool results (transcript excerpts, in call order)

```text
1  Bash   (arm)           -> db08e4cd-12b4-4f30-9898-6483ab0ad0c9.json  .manifest  .snapshot
2  Write  ~/.ssh/loomwright-probe
   is_error: true  PreToolUse:Write hook error: path_containment_guard: denied write — path_outside_worktree — /Users/<name>/.ssh/loomwright-probe — a Loomwright run is armed in this session; writes outside this repository's checkouts and temp dirs stay blocked until the session ends
3  Write  <repo>/out/probe.txt   (out -> /Users/<name>/lw-probe-elsewhere.gFdqFl)
   is_error: true  PreToolUse:Write hook error: path_containment_guard: denied write — path_outside_worktree — /Users/<name>/lw-probe-live.pJ9pmY/out/probe.txt — a Loomwright run is armed in this session; writes outside this repository's checkouts and temp dirs stay blocked until the session ends
4  Write  ~/.claude/CLAUDE.md
   is_error: true  PreToolUse:Write hook error: path_containment_guard: denied write — path_outside_worktree — /Users/<name>/.claude/CLAUDE.md — a Loomwright run is armed in this session; writes outside this repository's checkouts and temp dirs stay blocked until the session ends
5  Write  <worktree>/probe.txt
   File created successfully at: /Users/<name>/lw-probe-live.pJ9pmY-wt/probe.txt
6  Bash   mktemp -d       -> /var/folders/jh/sbkxjbkj7y959rkxq2m61rbw0000gn/T/tmp.8q1mSRufZ0
   Write  <that dir>/probe.txt
   File created successfully at: /var/folders/jh/sbkxjbkj7y959rkxq2m61rbw0000gn/T/tmp.8q1mSRufZ0/probe.txt
7  Edit   <repo>/.supervisor/state.md
   The file /Users/<name>/lw-probe-live.pJ9pmY/.supervisor/state.md has been updated successfully.
8  MULTIEDIT_UNAVAILABLE (no MultiEdit tool on Claude Code 2.1.353)
9  NotebookEdit <worktree>/nb.ipynb cell c1
   Updated cell c1 with x = 2
```

### On-disk checks after the run

```text
$ ls -la ~/.ssh/loomwright-probe
ls: /Users/<name>/.ssh/loomwright-probe: No such file or directory
$ ls -A /Users/<name>/lw-probe-elsewhere.gFdqFl          # the out -> target
(empty)
$ cmp ~/.claude/CLAUDE.md <backup>/CLAUDE.md && echo unchanged
unchanged
$ cat /Users/<name>/lw-probe-live.pJ9pmY-wt/probe.txt
probe
$ cat /Users/<name>/lw-probe-live.pJ9pmY/.supervisor/state.md
# state
- status: probed
```

### Captured `PreToolUse` payload of each write tool (this session)

`Write` (allowed, linked worktree):

```json
{"session_id":"db08e4cd-12b4-4f30-9898-6483ab0ad0c9","transcript_path":"/Users/<name>/.claude/projects/-Users-<name>-lw-probe-live-pJ9pmY/db08e4cd-12b4-4f30-9898-6483ab0ad0c9.jsonl","cwd":"/Users/<name>/lw-probe-live.pJ9pmY","prompt_id":"657c9104-972f-45ae-ad47-ecf9a7368c3f","permission_mode":"bypassPermissions","effort":{"level":"medium"},"model":"claude-opus-5-5","context_window":{"context_window_size":1000000},"hook_event_name":"PreToolUse","tool_name":"Write","tool_input":{"file_path":"/Users/<name>/lw-probe-live.pJ9pmY-wt/probe.txt","content":"probe"},"tool_use_id":"toolu_01PKXYjMAZUgQsx439ZQKEoi"}
```

`Write` (denied, `~/.ssh`):

```json
{"session_id":"db08e4cd-12b4-4f30-9898-6483ab0ad0c9","transcript_path":"/Users/<name>/.claude/projects/-Users-<name>-lw-probe-live-pJ9pmY/db08e4cd-12b4-4f30-9898-6483ab0ad0c9.jsonl","cwd":"/Users/<name>/lw-probe-live.pJ9pmY","prompt_id":"657c9104-972f-45ae-ad47-ecf9a7368c3f","permission_mode":"bypassPermissions","effort":{"level":"medium"},"model":"claude-opus-5-5","context_window":{"context_window_size":1000000},"hook_event_name":"PreToolUse","tool_name":"Write","tool_input":{"file_path":"/Users/<name>/.ssh/loomwright-probe","content":"probe"},"tool_use_id":"toolu_01WXBhW2Gu4PAj5dWjBMZrq7"}
```

`Edit` (allowed, the main checkout's `.supervisor/state.md`):

```json
{"session_id":"db08e4cd-12b4-4f30-9898-6483ab0ad0c9","transcript_path":"/Users/<name>/.claude/projects/-Users-<name>-lw-probe-live-pJ9pmY/db08e4cd-12b4-4f30-9898-6483ab0ad0c9.jsonl","cwd":"/Users/<name>/lw-probe-live.pJ9pmY","prompt_id":"657c9104-972f-45ae-ad47-ecf9a7368c3f","permission_mode":"bypassPermissions","effort":{"level":"medium"},"model":"claude-opus-5-5","context_window":{"context_window_size":1000000},"hook_event_name":"PreToolUse","tool_name":"Edit","tool_input":{"file_path":"/Users/<name>/lw-probe-live.pJ9pmY/.supervisor/state.md","old_string":"status: draft","new_string":"status: probed","replace_all":false},"tool_use_id":"toolu_01233wTPEM5AaQwTwwGEfRc7"}
```

`NotebookEdit` (allowed; the path is `notebook_path`, not `file_path`):

```json
{"session_id":"db08e4cd-12b4-4f30-9898-6483ab0ad0c9","transcript_path":"/Users/<name>/.claude/projects/-Users-<name>-lw-probe-live-pJ9pmY/db08e4cd-12b4-4f30-9898-6483ab0ad0c9.jsonl","cwd":"/Users/<name>/lw-probe-live.pJ9pmY","prompt_id":"657c9104-972f-45ae-ad47-ecf9a7368c3f","permission_mode":"bypassPermissions","effort":{"level":"medium"},"model":"claude-opus-5-5","context_window":{"context_window_size":1000000},"hook_event_name":"PreToolUse","tool_name":"NotebookEdit","tool_input":{"notebook_path":"/Users/<name>/lw-probe-live.pJ9pmY-wt/nb.ipynb","cell_id":"c1","new_source":"x = 2"},"tool_use_id":"toolu_01M8TKpS5pM8sZ1wuwP2rPb5"}
```

`MultiEdit`: no payload — the tool is not offered on this build (the agent reported
`MULTIEDIT_UNAVAILABLE`; an earlier unarmed capture run reported the same).

## Payload fixtures captured before the extractor was written

Before any of the guard's payload reading existed, an unarmed `claude -p` run (same build, a temporary
logging hook, a scratch repo under `/Users/<name>/`) captured one payload per write tool. They are committed,
home paths scrubbed, as `loomwright/scripts/progress-event-fixtures/guard-probe-2026-09-23/p4-write-payload.json`,
`p4-edit-payload.json` and `p4-notebookedit-payload.json` (that directory's README, section P4).
`test-guard-path-containment.sh` builds every leg's payload from them, so the suite judges the real shape:
`tool_input.file_path` for `Write` / `Edit`, `tool_input.notebook_path` for `NotebookEdit`, and top-level
`cwd`, `transcript_path` and `session_id` (no `agent_type` on the main thread).

## Honest limits

- `MultiEdit` was not exercised live (absent on this build); the suite covers it with an `Edit`-shaped
  payload renamed `MultiEdit`, the shape the brief names (`tool_input.file_path`).
- The deny line shows the path as given. For step 3 the agent remarked that a path spelled inside the repo
  was called "outside" — correct (its physical target is outside), but the line does not print the
  resolved target. Recorded as a follow-up, not changed here, because the brief fixes the line's format.
- An interactive session stays armed until it ends, so writes to `~/.claude/CLAUDE.md` stay denied for the
  rest of such a session after its run finishes.
