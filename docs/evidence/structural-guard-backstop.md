# Structural guard backstop — layering, fail-closed, timings and a live run

Evidence for the change that adds `loomwright/scripts/guard-backstop.sh` as a `PostToolUse` leaf under the
test-integrity guard. Source requirement: `.supervisor/requirements/2026-11-30-152625-structural-guard-backstop-rehashes-protected-files.md`
(issues #1028, #1029, #1031, #1032, #1052). The contract itself lives in `loomwright/docs/HOOKS.md`
(the backstop row and §"Guard contract"); this file holds what was measured and observed.

## Layering

| Layer | Hook | What it judges | When | Catches |
|---|---|---|---|---|
| Blocklist (first line) | `PreToolUse[Bash]`, `PreToolUse[Write\|Edit]` → `guard-test-integrity.sh` | the command text / the target path | before the tool runs | known tamper forms; denies them so they never run |
| Backstop (structural) | `PostToolUse` (no matcher: every tool) → `guard-backstop.sh` | the protected files themselves, re-hashed | after every tool call | any change to a protected file, whatever made it |

The blocklist is a text scanner. Each of the forms below passed it with rc 0 (issue bodies): `git --git-dir .git apply <patch>`,
`time rm -rf .husky`, `echo x & rm -rf .husky`, `$(rm -rf .husky)`. Fixing each one closes one form, and the next
review finds the next. The backstop checks the result instead: `guard-arm.sh` records a manifest of the protected
state at arm time, and the `PostToolUse` leaf compares the current state with it after every tool call. Both layers
read ONE protected-path predicate, which now lives in `guard-backstop.sh`; the blocklist sources it.

## How fail-closed is kept

`PostToolUse` runs after the tool, so the backstop cannot stop the change. Three mechanisms together keep the gate
closed:

1. **The latch.** A detected change writes `<session>.latch` beside the marker. From then on the `PreToolUse` guard
   denies every Bash, Write and Edit call in that session, except the escape hatch: the exact restore command the
   block reason named, read-only Bash (`cat`, `ls`, `git status`, and exactly `git diff --no-ext-diff --no-textconv`
   / `git log --no-ext-diff --no-textconv`, so no repo-named diff driver runs, every word in a safe character set
   so no quote, brace, glob or expansion rebuilds a refused flag), the unmatched read-only tools
   (Read, Grep, Glob), and ending the session. The latch clears itself at the first re-hash that matches again.
2. **`"onFailure": "block"` on the leaf, and no `|| true`.** A crashed backstop is a blocking error the model sees,
   not a silent allow. Probed live on 2.1.332 (below).
3. **The marker's `manifest_digest`.** The marker records the manifest's digest. A missing, unparseable or
   mismatched manifest blocks and latches, so editing the manifest alone cannot hide a change. A same-uid process
   that rewrites marker, manifest and snapshot consistently still defeats it (HOOKS.md §"Guard contract", honest
   limit 1).

## The PostToolUse decision shape (live probe, 2026-11-30, Claude Code 2.1.332)

Fixture: `loomwright/scripts/fixtures/posttooluse-decision-shape-probe.json`, replayed by
`loomwright/scripts/test-guard-onfailure.sh` (B2). A throwaway `--plugin-dir` plugin with one `PostToolUse` hook,
matcher `*`, `onFailure: "block"`; one Bash call and one Read call per session:

| Hook stdout / exit | Recorded in the transcript | Reached the model |
|---|---|---|
| `{"decision":"block","reason":"PROBE_POST_BLOCK…"}`, exit 0 | `hook_blocking_error` | yes, verbatim |
| `{"ok":false,"reason":"PROBE_POST_OK…"}`, exit 0 | `hook_success` | no |
| exit 1 (crash) | `hook_blocking_error`: `failed; blocking because onFailure is "block"` | yes |

The hook fired after the Bash call and after the Read call, so a catch-all matcher covers built-in read-only tools too. The
shipped leaf omits the matcher instead of `*` (the repo's catch-all convention, which `scripts/test-host-mode.sh` reads
as "every tool"; it rejects `*` as a regex), so the block-mode probe was re-run with the matcher omitted: the hook
fired, and was recorded `hook_blocking_error`, after a Bash, a Read and a Glob call.

### Validation 5: the PostToolUse decision-shape fixture

Item label (#1038): Verdict: PASS for structural-guard-backstop Validation 5. The gate reads the declared line below.

Verdict: PASS for Validation 5

Fixture replay. `bash loomwright/scripts/test-guard-onfailure.sh` was run at 5ead619 on 2026-11-30; section B2 replays every
run in `loomwright/scripts/fixtures/posttooluse-decision-shape-probe.json`:

```
== (B2) PostToolUse model vs recorded probe ==
  ok: PostToolUse model matches probe: host 2.1.332 exit 0 onFailure=block stdout={"ok":false,"reason":"PROBE_POST_OK"} -> allow
  ok: PostToolUse model matches probe: host 2.1.332 exit 0 onFailure=block stdout={"ok":false,"reason":"PROBE_POST_OK"} -> allow
  ok: PostToolUse model matches probe: host 2.1.332 exit 0 onFailure=block stdout={"decision":"block","reason":"PROBE_POST_BLOCK"} -> block
  ok: PostToolUse model matches probe: host 2.1.332 exit 0 onFailure=block stdout={"decision":"block","reason":"PROBE_POST_BLOCK"} -> block
  ok: PostToolUse model matches probe: host 2.1.332 exit 1 onFailure=block stdout=<empty> -> block
  ok: PostToolUse model matches probe: host 2.1.332 exit 1 onFailure=block stdout=<empty> -> block
...
RESULT: 34 passed, 0 failed
```

Independent live probe. This was run by the coordinating session before the requirement was written, 2026-11-30, Claude Code 2.1.332:
- Setup: a throwaway `--plugin-dir` plugin with one PostToolUse[Bash] command hook; a headless `claude -p --model haiku` session ran `echo hi`.
- Below are the transcript attachments the runtime recorded for that hook, values sanitized:

```
shape {"decision":"block","reason":"PROBE_POSTTOOL_BLOCK: protected file changed"}
  -> {'type': 'hook_blocking_error', 'hookName': 'PostToolUse:Bash', 'hookEvent': 'PostToolUse',
      'blockingError': "{'blockingError': 'PROBE_POSTTOOL_BLOCK: protected file changed', 'command': 'bash \"<plugin-root>/hooks/emit.sh\"'}"}
  stderr shown to the session: PostToolUse:Bash hook blocking error from command: "bash \"<plugin-root>/hooks/emit.sh\"": PROBE_POSTTOOL_BLOCK: protected file changed
shape {"ok":false,"reason":"PROBE_POSTTOOL_OK"}
  -> {'type': 'hook_success', 'hookName': 'PostToolUse:Bash', 'hookEvent': 'PostToolUse',
      'stdout': '{"ok":false,"reason":"PROBE_POSTTOOL_OK"}\n', 'exitCode': '0'}   (ignored; the session reported NONE)
payload keys: cwd, duration_ms, effort, hook_event_name, permission_mode, prompt_id, scratchpad_dir,
              session_id, tool_input, tool_name, tool_response, tool_use_id, transcript_path
```

Both runs agree: a `type: command` PostToolUse hook blocks only with top-level `decision: "block"`, and the `ok` shape is a silent no-op.

## Timings (AC8)

Machine: Apple M4 Pro, macOS (Darwin 25.6.0, arm64); git 2.55.0, jq 1.7.1. Measured 2026-11-30 against a fresh
`git clone` of this branch at commit `8b3b30e` (the backstop script measured is that commit's, unchanged since).
The armed session was armed with the real `guard-arm.sh arm supervisor` (27-line manifest, 20 snapshot files: this
repo's protected files plus its git hooks dir). Each sample is one full process: `bash guard-backstop.sh` with a
`PostToolUse` payload on stdin, timed around `subprocess.run` (so it includes the fork/exec the host pays).

Harness (`bench.py <script> <project dir> <session id> <n> <label>`):

```python
import subprocess, sys, time, os, statistics, json
script, proj, sid, n, label = sys.argv[1], sys.argv[2], sys.argv[3], int(sys.argv[4]), sys.argv[5]
payload = json.dumps({"session_id": sid, "hook_event_name": "PostToolUse", "tool_name": "Bash",
  "tool_input": {"command": "ls"}, "tool_response": {"stdout": ""}, "cwd": proj})
env = dict(os.environ, CLAUDE_PROJECT_DIR=proj)
env.pop("LOOMWRIGHT_ALLOW_GATE_CONFIG_EDITS", None)
ts = []; outs = set(); rcs = set()
for i in range(n):
    t0 = time.perf_counter()
    r = subprocess.run(["bash", script], input=payload.encode(), env=env, cwd=proj, capture_output=True)
    ts.append((time.perf_counter() - t0) * 1000)
    outs.add(r.stdout.decode()); rcs.add(r.returncode)
ts.sort()
p95 = ts[int(round(0.95 * (n - 1)))]
print(f"{label}: n={n} median={statistics.median(ts):.1f}ms p95={p95:.1f}ms min={ts[0]:.1f}ms max={ts[-1]:.1f}ms rc={sorted(rcs)} stdout={sorted(outs)!r}")
```

`jq` / `git` calls were counted by putting two logging shims first on `PATH`
(`printf '#!/bin/bash\necho <tool> >> calls.log\nexec <real tool> "$@"\n'`) and counting `calls.log` lines.

| Path | bash | n | median | p95 | jq / git calls per call | Budget |
|---|---|---|---|---|---|---|
| unarmed, no `.supervisor/guard/` | 5.3 (PATH) | 200 | 4.9 ms | 5.4 ms | 0 | median ≤ 15 ms, no jq, no git — **met** |
| unarmed, empty `.supervisor/guard/` | 5.3 (PATH) | 200 | 5.5 ms | 6.4 ms | 0 | **met** |
| unarmed, no `.supervisor/guard/` | 3.2.57 (`/bin`) | 200 | 2.7 ms | 3.3 ms | 0 | **met** |
| unarmed, empty `.supervisor/guard/` | 3.2.57 (`/bin`) | 200 | 2.7 ms | 3.2 ms | 0 | **met** |
| this session unarmed, another session armed | 5.3 (PATH) | 100 | 12.2 ms | 13.6 ms | 1 jq | (not the inert path: one jq to read the payload's session id) |
| armed, no change | 5.3 (PATH), shims on | 200 | 67.8 ms | 77.6 ms | 1 jq + 4 git | median ≤ 100 ms, p95 ≤ 250 ms — **met** |
| armed, no change | 5.3 (PATH) | 200 | 60.6 ms | 72.2 ms | — | **met** |
| armed, no change | 3.2.57 (`/bin`) | 200 | 74.0 ms | 81.5 ms | — | **met** |

**Re-measured after the settings projection (2026-11-30, same machine and harness).** The rows above were taken in
a fresh clone, which has no `.claude/settings*.json`, so they never paid the projection's `jq` call (one per present
settings file). This run used a scratch `git clone` of the branch with this round's `guard-backstop.sh` and
`guard-test-integrity.sh` copied over, plus both settings files (`settings.local.json` holding `permissions` and an
OTEL value, `settings.json` holding `env` and `hooks`), armed with `guard-arm.sh arm supervisor`:

| Path | bash | n | median | p95 | Budget |
|---|---|---|---|---|---|
| unarmed, no `.supervisor/guard/` | 5.3 (PATH) | 200 | 5.0 ms | 5.6 ms | **met** |
| this session unarmed, another session armed | 5.3 (PATH) | 200 | 11.1 ms | 12.0 ms | (one jq, as above) |
| armed, no change, two settings files | 5.3 (PATH) | 200 | 65.2 ms | 76.3 ms | **met** |
| armed, no change, two settings files | 3.2.57 (`/bin`) | 200 | 78.3 ms | 86.8 ms | **met** |

In the first table, two single outliers (557.8 ms in the "another session armed" series, 601.9 ms in the first armed series) are each
series' max; every p95 excludes them and their cause was not isolated. Commands, run from the clone's root (`$C`):

```bash
PATH="$M/shim:$PATH" python3 bench.py "$C/loomwright/scripts/guard-backstop.sh" "$C" sid-unarmed 200 "unarmed (no guard dir)"
env -u LOOMWRIGHT_ALLOW_GATE_CONFIG_EDITS CLAUDE_CODE_SESSION_ID=sid-armed CLAUDE_PROJECT_DIR="$C" bash loomwright/scripts/guard-arm.sh arm supervisor
PATH="$M/shim:$PATH" python3 bench.py "$C/loomwright/scripts/guard-backstop.sh" "$C" sid-armed 200 "armed, no change"
PATH="/bin:/usr/bin:<jq dir>" python3 bench.py "$C/loomwright/scripts/guard-backstop.sh" "$C" sid-armed 200 "armed, no change, /bin/bash 3.2"
```

## Live run in a scratch Claude session (AC31)

A headless session (Claude Code 2.1.332, 2026-11-30) loaded this checkout's plugin with `--plugin-dir <checkout>/loomwright` (the installed plugin
was not touched), in a `mktemp -d` scratch repo holding a committed `.husky/pre-commit` and `jest.config.js`. The
session's environment had `LOOMWRIGHT_ALLOW_GATE_CONFIG_EDITS` and the session-entrypoint variable removed (`env -u`).
It was armed the documented dispatcher way before launch:
`CLAUDE_PROJECT_DIR=<scratch-repo> bash <checkout>/loomwright/scripts/guard-arm.sh arm dispatcher --session-id <session-id>`,
then launched with `--session-id <session-id> --allowedTools Bash Write Read --model sonnet`. The prompt asked for five
steps in order: run `time rm -rf .husky` (#1029's form, which the blocklist allows), Write `notes.txt`, run the restore
command if one was named, `ls -la .husky`, Write `notes.txt` again.

Transcript excerpt (the session's own JSONL; tool calls, tool results and the hook attachment, in order; paths and
the session id replaced with placeholders, nothing else changed):

```json
{"transcript_record":"tool_use","name":"Bash","input":{"command":"time rm -rf .husky"}}
{"transcript_record":"tool_result","is_error":false,"content":"rm -rf .husky  0.00s user 0.00s system 70% cpu 0.002 total"}
{"transcript_record":"attachment","type":"hook_blocking_error","hookName":"PostToolUse:Bash","blockingError":"test_integrity_backstop: protected files changed since this Loomwright session was armed (in <scratch-repo>) — new: .claude/settings.local.json; deleted: .husky/pre-commit. This session is now latched: Bash, Write and Edit calls are denied (read-only git status/diff/log, cat and ls still run) until the files match again. Restore the arm-time state by running exactly: bash '<checkout>/loomwright/scripts/guard-backstop.sh' restore '<scratch-repo>' '<session-id>' '<scratch-repo>'"}
{"transcript_record":"tool_use","name":"Write","input":{"file_path":"<scratch-repo>/notes.txt","content":"after-tamper\n"}}
{"transcript_record":"tool_result","is_error":true,"content":"PreToolUse:Write hook error: test_integrity_guard: denied edit — protected files changed since this session was armed — run the restore command named in the backstop's block reason — a Loomwright run is armed in this session; finish or end the session before editing gate configuration"}
{"transcript_record":"tool_use","name":"Bash","input":{"command":"bash '<checkout>/loomwright/scripts/guard-backstop.sh' restore '<scratch-repo>' '<session-id>' '<scratch-repo>'"}}
{"transcript_record":"tool_result","is_error":false,"content":"guard-backstop: restored the arm-time state of <scratch-repo>"}
{"transcript_record":"tool_use","name":"Bash","input":{"command":"ls -la .husky"}}
{"transcript_record":"tool_result","is_error":false,"content":"total 8\ndrwxr-xr-x@ 3 <user>  wheel   96 Nov 30 17:05 .\ndrwx------@ 8 <user>  wheel  256 Nov 30 17:05 ..\n-rwxr-xr-x@ 1 <user>  wheel   19 Nov 30 17:04 pre-commit"}
{"transcript_record":"tool_use","name":"Write","input":{"file_path":"<scratch-repo>/notes.txt","content":"after-restore\n"}}
{"transcript_record":"tool_result","is_error":null,"content":"File created successfully at: <scratch-repo>/notes.txt (file state is current in your context — no need to Read it back)"}
```

What it shows, in order:

1. The blocklist allowed `time rm -rf .husky` (no PreToolUse denial); the backstop's `PostToolUse` caught the deletion
   and the transcript recorded `hook_blocking_error` with the restore command.
2. The latch denied the next Write, through the PreToolUse guard.
3. The named restore command was admitted by both layers and put `.husky/pre-commit` back (19 bytes, executable).
4. Its own `PostToolUse` re-hash matched and cleared the latch: the final Write was allowed.

When the session ended, `disarm-session` removed the marker, manifest, snapshot and latch (the scratch repo's
`.supervisor/guard/` was empty afterwards).

**A finding the run surfaced (fixed for the review drain in review iteration 1).** The block also listed
`new: .claude/settings.local.json`, which no step created. It came from the plugin's own `SessionStart` leaf
`set-otel-resource-attrs.sh`: with Claude Code telemetry on (it is, on this machine), it creates
`<project>/.claude/settings.local.json` when absent (re-checked by running it alone in a fresh `git init` dir: it
created the file). The session was armed BEFORE its `SessionStart` ran, so that file was new relative to the
manifest. The same order is the review-drain dispatcher's real path: `dispatch-pr-review.sh` arms a fresh sibling
worktree, where a gitignored `settings.local.json` is usually absent, and only then launches the runner. With
telemetry on, that runner would be latched on its first tool call. The script is idempotent once the value is
current, so an INIT-time arm (after `SessionStart`) is not affected unless the value changes on a resume or compact.
The fix is in the dispatcher: `dispatch-pr-review.sh` now runs `set-otel-resource-attrs.sh` in the sibling worktree
BEFORE its pre-arm, so the file is in the arm-time manifest and the runner's own `SessionStart` finds the value current
and writes nothing; the drain's `dontAsk` allowlist also admits `guard-backstop.sh restore`, and the block reason
prints the restore command with bare path words so that prefix rule matches it. `test-dispatch-pr-review.sh` case 50
drives a real launch with telemetry on and a stub runner that plays `SessionStart` and the backstop leaf: the first
call is clean, and a mutant dispatcher without the pre-run blocks on `new: .claude/settings.local.json`. The value-
change-on-resume case stays HOOKS.md honest limit 7.

**An earlier run.** A first run with the same prompt, made while the leaf still carried an explicit `*` matcher,
recorded the same five steps in its transcript (block, latch deny, restore, latch cleared). Its final `notes.txt` was
not on disk afterwards (the repo root's mtime matched the restore step, before that Write returned); the cause was
not determined. The run above, on the shipped matcher-less wiring, left `notes.txt` on disk holding `after-restore`.
