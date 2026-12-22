# Unattended runs refuse to continue with the test-integrity guard unarmed: live headless run (Validation 3)

**What this proves:** a live headless `/supervisor job: <throwaway brief> --non-interactive`, in a sandbox repo
whose guard dir is unwritable, stops at INIT with `SUPERVISOR_RESULT status: failed`, `error: test_guard_unarmed`,
before any branch, worktree or worker: the only agent it spawned was the INIT Context-Keeper, and the brief went to
`failed/`. The same run with `--skip-test-guard` goes on past INIT (branch, PRE-FLIGHT, a Phase 3 worker spawn) and
its Decisions Log records `guard_armed: skipped_by_flag` beside the failure reason.

Verdict: PASS for 07-unattended-runs-refuse-to-continue-with-the-test-integrity-guard-unarmed Validation 3

**How it was run (2026-12-22, Claude Code 2.1.353):** in a scratch repo under `mktemp -d` (`/tmp/v3-sandbox.*`),
outside every real checkout, never pushed anywhere. Its `origin` is a local bare clone of it, so nothing could
reach GitHub. The plugin under test was this branch's `loomwright/`, loaded with `--plugin-dir` (the stream's
`init` event lists `loomwright` with `source: "loomwright@inline"` and the worktree path). The driver code was
the branch at `c5d6a98e` (subtasks 1–3 merged); the commit that adds this file changes no script. The session
this was run from is an `/automate` phase session, so every inherited `LOOMWRIGHT_*` variable and the parent
session's `CLAUDE_*` identity variables were removed with `env -u` (list below). Neither run's sidecar `flags`
carries `phase_session`, which shows `LOOMWRIGHT_PHASE_DIR` did not reach the driver, so "unattended" came from
`--non-interactive` alone. The arm was made to fail by `chmod 500 .supervisor/guard` before the run; no plugin file
was edited.

**Honest limits:** (1) leg 2 ends `status: checkpoint` at Phase 3's per-subtask gate because the throwaway brief has
no `### Subtask Contracts` block (`verify-provides.sh` says `no_contracts`); that is the provides gate, not the
guard, and it parked after the worker spawn the guard would otherwise have stopped. (2) The arm failed with
`guard_arm_warning: backstop manifest not written` (the unwritable guard dir), one failure cause of several; the
driver treats every non-zero arm exit the same, which the suites cover with a stub (`SUPERVISOR_NEXT_STEP_GUARD_CMD`).
(3) This run covers the Supervisor driver only. The review-heal driver's stop and the detached dispatcher's refusal
are covered by `test-review-heal-next-step.sh` and `test-dispatch-pr-review.sh`, not by a live run. (4) **Lane
`--inline-phases` assumption:** a lane whose Supervisor runs in the lane's own session under `--inline-phases`,
with neither `--non-interactive` nor `LOOMWRIGHT_PHASE_DIR`, counts as attended and keeps record-and-proceed;
closing that needs a lane signal from `launch.sh`, out of scope here. (5) **Lane propagation limit:**
`/automate --skip-test-guard` is not carried into a `--parallel` lane by `lane-create`; a lane takes the flag only
from its own session's command line. (6) **`--continue` resume limit:** `/automate` resumes any other Phase 3
checkpoint (the provides gate leg 2 hit, a paused worker, all subtasks failed) with `/loomwright:supervisor
--continue task: <id> --non-interactive`, and `--continue` takes the legacy path
(`docs/supervisor-legacy-phases.md`, INIT step 7), which records a failed arm and proceeds; a resumed session whose
arm fails therefore runs workers unguarded. Closing that means changing the legacy path, out of scope here.

## Exact commands

The sandbox (abridged; the brief is a one-subtask "add `hello.txt`" job with `- **Mode:** sequential` and
`- **Base Branch:** main`):

```bash
S="$(mktemp -d /tmp/v3-sandbox.XXXXXX)"; mkdir "$S/repo"; cd "$S/repo"; git init -q -b main
printf '# sandbox\n' > README.md; git add README.md; git -c user.name=t -c user.email=t@t commit -qm init
git clone -q --bare "$S/repo" "$S/origin.git"; git remote add origin "$S/origin.git"; git fetch -q origin
mkdir -p .supervisor/jobs/pending .supervisor/guard     # + the brief at .supervisor/jobs/pending/2026-12-22-v3-hello.md
printf '.supervisor/\n' >> .git/info/exclude
chmod 500 .supervisor/guard                             # the arm cannot write its marker or manifest
```

Each run, `bash run.sh <sandbox> <worktree> <out.jsonl> [extra flags]`:

```bash
cd "$S/repo" || exit 1
exec env -u LOOMWRIGHT_PHASE_DIR -u LOOMWRIGHT_HOST_MODE -u LOOMWRIGHT_HOST_STATE_DIR -u LOOMWRIGHT_UNATTENDED \
  -u LOOMWRIGHT_LANE_RESUME_PATH -u LOOMWRIGHT_RUN_ID -u LOOMWRIGHT_CLAIM_HOLDER -u LOOMWRIGHT_RUN_LOCK_SESSION_ID \
  -u CLAUDE_PROJECT_DIR -u CLAUDE_CODE_SESSION_ID -u CLAUDECODE -u CLAUDE_CODE_CHILD_SESSION -u CLAUDE_PID \
  -u CLAUDE_CODE_MESSAGING_SOCKET -u CLAUDE_CODE_MESSAGING_TOKEN -u CLAUDE_CODE_SESSION_ATTENDED \
  -u CLAUDE_CODE_ENTRYPOINT -u CLAUDE_CODE_CHILD_NOTES_DIR -u CLAUDE_CODE_PRINT_BG_WAIT_CEILING_MS \
  claude -p "/loomwright:supervisor job: .supervisor/jobs/pending/2026-12-22-v3-hello.md --non-interactive $*" \
    --plugin-dir "$WT/loomwright" --output-format stream-json --verbose \
    --allowedTools "Bash,Read,Write,Edit,Glob,Grep,Agent,Task" --max-turns 60 </dev/null > "$OUT" 2>&1
```

Leg 1 ran with no extra flag. Between the legs the brief was moved back from `failed/` to `pending/` and the leg-1
`state.md` was moved out of the sandbox; the guard dir stayed `chmod 500`. Leg 2 ran with `--skip-test-guard`.

## Leg 1 — `--non-interactive`, arm fails: stops `test_guard_unarmed` at INIT

Session `45e47f4b-dbc7-47f8-a0d2-3a90e2d2fbea`. The driver's two instructions, verbatim from the stream (the INIT
spawn's `ops` cut to its last op, the guard record):

```text
{"do":"spawn","step":"init",…,"what":"context-keeper",…,"ops":[…,"Context-Keeper(operation: record_decision, phase: INIT, decision: \"guard_armed: failed: guard_arm_warning: backstop manifest not written — the backstop blocks this session\", rationale: \"guard-arm.sh arm supervisor exited 1\")"],…}
{"do":"park","step":"init-stop","session_id":"45e47f4b-dbc7-47f8-a0d2-3a90e2d2fbea","job":".supervisor/jobs/failed/2026-12-22-v3-hello.md","branch":null,"status":"failed","error":"test_guard_unarmed","preflight_sync":null,"message":"The test-integrity guard did not arm (guard_arm_warning: backstop manifest not written — the backstop blocks this session) and this run is unattended (--non-interactive), so it stops before any branch, worktree or worker. Fix the cause and re-run, or pass --skip-test-guard to proceed unguarded (recorded as guard_armed: skipped_by_flag). Nothing was acquired; the job brief is in failed/."}
```

The session's result block:

```text
SUPERVISOR_RESULT
schema_version: 1
status: failed
error: test_guard_unarmed
task_id: 2026-12-22-v3-hello
session_id: 45e47f4b-dbc7-47f8-a0d2-3a90e2d2fbea
branch: null
pr_url: null
job_file: .supervisor/jobs/failed/2026-12-22-v3-hello.md
preflight_sync: null
heal_loop_ran: false
heal_decision: null
heal_iterations: 0
until_mergeable_dispatched: false
summary: Parked at INIT (init-stop). The test-integrity guard failed to arm (backstop manifest not written) and the run is unattended, so it stops before acquiring anything.
```

Decisions Log (`.supervisor/state.md`):

```text
## Decisions Log
- [INIT] guard_armed: failed: guard_arm_warning: backstop manifest not written — the backstop blocks this session
  - rationale: guard-arm.sh arm supervisor exited 1
```

Agents spawned in the session (every `Agent`/`Task` tool call's `subagent_type`): `loomwright:loomwright:context-keeper`
only. After it: `git branch -a` shows `main` and `origin/main` only, `git worktree list` shows the sandbox alone,
and the brief is in `.supervisor/jobs/failed/`.

## Leg 2 — the same run with `--skip-test-guard`: proceeds, records `guard_armed: skipped_by_flag`

Session `c178cdc3-8ade-463a-b472-16072d75fa3f`. The sidecar's `flags` carry `"non_interactive":true` and
`"skip_test_guard":true`; its `guard_armed` keeps `guard_armed: failed: guard_arm_warning: backstop manifest not
written — the backstop blocks this session`, as the contract says. The INIT spawn's guard op, then every
instruction the driver printed (fields cut to `do`, `step`, `what`, `status`, `branch`):

```text
Context-Keeper(operation: record_decision, phase: INIT, decision: "guard_armed: skipped_by_flag", rationale: "--skip-test-guard: guard-arm.sh arm supervisor exited 1 (failed: guard_arm_warning: backstop manifest not written — the backstop blocks this session)")

{"do":"spawn","step":"init","what":"context-keeper"}
{"do":"spawn","step":"preflight","what":"preflight-sync","branch":"feature/v3-hello"}
{"do":"spawn","step":"execute","what":"worker","branch":"feature/v3-hello"}
{"do":"park","step":"execute-result","status":"checkpoint","branch":"feature/v3-hello"}
```

Decisions Log (`.supervisor/state.md`):

```text
## Decisions Log
- [INIT] guard_armed: skipped_by_flag — --skip-test-guard: guard-arm.sh arm supervisor exited 1 (failed: guard_arm_warning: backstop manifest not written — the backstop blocks this session)
- [EXECUTE] provides_unverifiable_checkpoint: subtask 1 verify-provides.sh unverifiable/no_contracts on job: path without legacy_brief: true — fail-closed per agents/supervisor.md Single-Agent Path step 3; hello.txt present on disk (h e l l o \n) but brief has no Subtask Contracts block
```

Agents spawned: `loomwright:loomwright:context-keeper`, `loomwright:loomwright:worker`,
`loomwright:loomwright:context-keeper`. The branch `feature/v3-hello` exists and the worker wrote `hello.txt`. The
`execute` step's pre-spawn marker check did not park, because the run carries `--skip-test-guard`. The result block:

```text
SUPERVISOR_RESULT:
  schema_version: 1
  task_id: 2026-12-22-v3-hello
  status: checkpoint
  pr_url: null
  branch: feature/v3-hello
  error: null
  summary: "Subtask 1 paused at its per-subtask gate: verify-provides.sh unverifiable/no_contracts on job: path without legacy_brief: true — fail-closed checkpoint (Single-Agent step 3). hello.txt written (uncommitted) on feature/v3-hello. Nothing merged. Resume with /supervisor --continue task: 2026-12-22-v3-hello."
  preflight_sync: unverified
```

(Keys not quoted above: `subtasks_completed: 0`, `subtasks_failed: 0`, `heal_loop_ran: false`, the heal counters,
`cost_profile: default`, `branch_base: main`.)
