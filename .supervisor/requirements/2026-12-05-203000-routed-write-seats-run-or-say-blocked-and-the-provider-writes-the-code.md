# Routed write seats run (or say up front why not), and the provider really writes the code

## Status: pending

Source: Claude-vs-Grok A/B, 2026-12-05 (worker seat routed to `grok:grok-4.7` in clone `../lw-ab-grok`). Four gaps hit in one day; the owner fixed the first two by hand (telemetry off, deleted the clone's `.claude/settings.local.json`) because Loomwright's settings guard correctly blocks an agent from doing it.

**As an** owner routing a write seat (worker, heal_fix, drain_fix) to another AI CLI,
**I want** the routed edit to run in a normal telemetry-on repo, any blocker reported when I configure routing, and the result to say truthfully who wrote the code,
**so that** a routed run never fails late for a reason the setup check could have told me, and routing metrics measure the provider, not Claude.

### Problem (checked against origin/main, 0465b26)

1. **Over-strict settings check.** `set-otel-resource-attrs.sh` (SessionStart hook, runs when Claude Code telemetry is on) writes `<repo>/.claude/settings.local.json` = `{"env":{"OTEL_RESOURCE_ATTRIBUTES":"service.name=…,service.version=…"}}`. `write-run.sh` refuses `write_repo_settings_present` when that file merely exists, so every telemetry-on repo refuses every routed edit at the repo root.
   - Does the hook need the file? Yes, as far as can be checked without a live probe. (a) The hooks docs say `$CLAUDE_ENV_FILE` only sets variables "for the shell commands Claude runs later in the session", so it never reaches Claude Code's own OpenTelemetry exporter. (b) The monitoring docs say Claude Code ignores OpenTelemetry *exporter* variables in a repo's `.claude/settings.json` / `settings.local.json`; in the installed Claude Code 2.1.333 that ignore list (endpoints, headers, protocols, certificates, `*_EXPORTER`, `CLAUDE_CODE_ENABLE_TELEMETRY`, the `OTEL_LOG_*` switches, `OTEL_RESOURCE_INCLUDE_HOST`) does NOT contain `OTEL_RESOURCE_ATTRIBUTES`, so a repo-local value is applied and labels the session's telemetry from the next start (`docs/OBSERVABILITY.md` records the one-session lag). Dropping the file would lose the per-repo label, so the fix accepts this exact shape. Limit: read from the docs and the shipped code, not a live run — the settings guard (rightly) blocks an agent from writing a scratch `settings.local.json` for the probe.
2. **Setup check probes the wrong folder.** `setup-providers.sh check` grades write-usability in a throwaway `mktemp -d` folder, so it printed `usable for write seats` while the real repo was blocked, and `setup-routing.sh apply` accepted the write grant.
3. **No test runs the two features together.** `test-set-otel-resource-attrs.sh` and `test-write-run.sh` each pass alone; nothing runs the hook and then write-run's checks in the same repo.
4. **Authorship can be faked.** On the routed worker seat, the Claude worker wrote and tested the whole patch in a scratch folder outside the worktree, then put it in the prompt and had Grok apply it verbatim. `write-run.sh` reported `ok`, so the run read as "Grok wrote this" when Claude did. `PROVIDER_ROUTING.md` §"Edit-step procedure" does not forbid it, and `agents/worker.md` says nothing about routed seats at all (the rule lives only in the one-line `Write seat:` spawn text).

## Acceptance Criteria

### A. Settings check accepts the telemetry label file, nothing else
- [ ] `write-run.sh` accepts a root `.claude/settings.local.json` that parses as a JSON object whose ONLY key is `env`, whose `env` is an object whose ONLY key is `OTEL_RESOURCE_ATTRIBUTES`, with a string value. Anything else still refuses `write_repo_settings_present` as today: a `permissions` key, a `hooks` key, any other top-level key, an extra `env` key, a non-string value, an unparsable file, a symlink, or jq missing.
- [ ] The header's `write_status` entry, `docs/PROVIDER_ROUTING.md` §"Pre-launch refusals" bullet, and the `--help`/header of `set-otel-resource-attrs.sh` say the label-only file is accepted and why (it holds no permission, hook or launch setting).

### B. One repo check, used by write-run, the setup check and apply
- [ ] The repo-settings checks move into ONE function in `write-run.sh`, called by write mode and by a new mode `write-run.sh --check-repo --worktree <dir>` that starts no CLI, reads no grant, writes nothing, and prints one JSON line: `{"repo_check":"ok"}` or `{"repo_check":"<write_status>","notes":"…"}`, exit 0 (2 on a usage error). No copy of the rule anywhere else.
- [ ] `setup-providers.sh check`, run inside a git repo, calls `write-run.sh --check-repo` on the repo's top level and, under every row whose verdict is `usable for write seats`, prints `    blocked here: <write_status> — <notes>` when the check is not `ok`. The verdict string itself is unchanged (read seats stay usable). Outside a git repo it prints `    blocked here: not checked (not in a git repo)`. The report header names the repo it checked.
- [ ] `setup-routing.sh apply` with `--seat <write-seat>=<non-claude>` or `--grant-write` runs `write-run.sh --check-repo --worktree <REPO>` and, when it is not `ok`, prints `REFUSED (write_blocked_here) — <write_status>: <notes>` and writes nothing. Read seats and `--grant` are unaffected. `write_blocked_here` joins the header's REFUSED list.
- [ ] The repo check covers the repo-settings files only. A dirty tree (`write_tree_dirty`) is per-launch, not per-repo, and is not reported as "blocked here".

### C. Test the two features together
- [ ] A new test (in `test-write-run.sh` or its own `test-write-run-otel.sh`) runs the real `set-otel-resource-attrs.sh` in a fixture repo with `CLAUDE_CODE_ENABLE_TELEMETRY=1` and a scratch HOME, asserts it wrote `settings.local.json`, then runs `write-run.sh --check-repo` there: `ok`. Same fixture, write mode with a stub provider: launches (not `write_repo_settings_present`).
- [ ] Refusal legs, each `write_repo_settings_present`: the hook's file plus a `permissions` key; plus a `hooks` key; plus a second `env` key; an unparsable file. Each leg is red against its own mutant (an `env`-only mutant cannot catch a second top-level key, so each clause of the rule gets one).
- [ ] `test-setup-providers.sh` and `test-setup-routing.sh` gain legs for `blocked here:` and `REFUSED (write_blocked_here)` (a fixture repo holding a `permissions` settings.local.json), and an `ok` leg with the label-only file.

### D. The provider writes the code; the worker only describes the task
- [ ] `agents/worker.md` gains a short "Routed write seat" section: when the spawn carries a `Write seat:` line, the worker writes NO code anywhere — not in the worktree, not in a scratch folder, not as a patch, diff or code block in the prompt. It reads the code, writes a prompt that states the task (criteria, files, constraints, and on a retry the previous gate output), runs `write-run.sh`, then runs its post-edit steps. If the provider cannot do the edit, the worker reports `write_seat_failed`; it never supplies the code.
- [ ] The `Write seat:` spawn line in `skills/async-orchestration/SKILL.md` and `docs/PROVIDER_ROUTING.md` §"Edit-step procedure" step 2 say the same in one sentence each (the heal_fix and drain_fix seats' prompts may quote reviewer findings, including code a reviewer wrote; the fix task itself still writes no code).
- [ ] WORKER_RESULT gains an OPTIONAL additive field `routed_edit` (schema_version stays 2): `{provider, model, write_status, worker_wrote_code: false}`, required by the worker prose on a routed seat. `validate-worker-result.py` checks its shape when present (`worker_wrote_code` must be the boolean `false`; any other value is a block). `RESULT_SCHEMAS.md` documents it. The Supervisor / Execute Manager treat a routed-seat WORKER_RESULT with no `routed_edit` as `write_seat_failed:undeclared`.
- [ ] `write-run.sh` refuses a worker-seat prompt that carries code to apply, new status `write_prompt_carries_code` (pre-launch, nothing sent): a unified diff (`diff --git`, or `--- ` / `+++ ` header lines followed by an `@@ … @@` hunk) or a fenced code block. Only for `--seat worker`; the fix seats' prompts quote reviewer findings and are not checked.
- [ ] Stated limits, written in `PROVIDER_ROUTING.md` §"Honest limits (write seats)" and in this item's PR body: (1) write-run cannot see a scratch folder outside the worktree, or a file the prompt points the provider at, so a worker that writes code there and names the path is caught only by its own declaration; (2) `worker_wrote_code: false` is a self-report; (3) the prompt check is a pattern check — code pasted as plain prose lines without a fence is not caught; (4) nothing stops the worker's own Write/Edit tools from touching the worktree before the launch, but `write_tree_dirty` refuses that launch.

## Non-goals
- **Known limit, follow-up:** `write-run.sh`'s CLI bound is 420 s by default, 480 s max, so the launch, its kill and the restore fit inside one 600 s Bash call. A routed edit therefore gets at most 8 minutes per launch, while a Claude worker has no such bound. Grok 4.7 timed out twice on a 4-file subtask on 2026-12-05. A longer bound needs the launch detached from the Bash call (start, then poll a marker) — item `2026-12-05-203001-routed-edit-runs-in-the-background-with-a-configurable-time-limit.md`.
- The repo-level `.grok/config.toml` gap (already a stated limit in `PROVIDER_ROUTING.md`).
- Changing `set-otel-resource-attrs.sh`'s behaviour; only its doc text changes.
- Tamper-proof authorship (a sandbox that blocks the worker's own file tools on a routed seat).

## Owner decisions
- 2026-12-05: fix 1 accepts the exact label-only shape rather than dropping the file (the file is what labels Claude Code's own telemetry).
- 2026-12-05: owner approved the item as written, including the strict worker-seat prompt-code refusal (D, 4th bullet), knowing it refuses a prompt that quotes an existing snippet in a fence.
- 2026-12-05: the 8-minute bound gets its own item, `2026-12-05-203001-routed-edit-runs-in-the-background-with-a-configurable-time-limit.md` (written, not built).

## Validation (must pass before merge)
- `bash scripts/ci-local.sh --affected` green, plus `bash loomwright/scripts/adapters/providers/test-write-run.sh`, `bash loomwright/scripts/test-set-otel-resource-attrs.sh`, `bash loomwright/scripts/test-setup-providers.sh`, `bash loomwright/scripts/test-setup-routing.sh`, the worker-result validator tests.
- Every new refusal leg has a mutant that turns it green-when-wrong, red.
- `bash scripts/check-version-bump.sh` passes (a `changelog.d/` fragment; token budgets bumped for any prompt that grows: `agents/worker.md`, `skills/async-orchestration`).

## Priority: MVP

## Depends on
none

## Touches
loomwright/agents/execute-manager.md
loomwright/agents/supervisor.md
loomwright/agents/worker.md
loomwright/capabilities.json
loomwright/docs/ARCHITECTURE_CONTRACTS.md
loomwright/docs/FAILURE_ESCALATION.md
loomwright/docs/PROVIDER_ROUTING.md
loomwright/docs/command-parts/setup/providers.md
loomwright/docs/prompt-token-budgets.json
loomwright/docs/result-schemas/schema-versioning.md
loomwright/docs/result-schemas/worker-result.md
loomwright/docs/vendor-coupling-manifest.json
loomwright/scripts/adapters/providers/test-write-run-otel.sh
loomwright/scripts/adapters/providers/test-write-run.sh
loomwright/scripts/adapters/providers/write-run.sh
loomwright/scripts/set-otel-resource-attrs.sh
loomwright/scripts/setup-providers.sh
loomwright/scripts/setup-routing.sh
loomwright/scripts/test-check-contract-parity.sh
loomwright/scripts/test-result-validators.sh
loomwright/scripts/test-setup-providers.sh
loomwright/scripts/test-setup-routing.sh
loomwright/scripts/validate-worker-result.py
loomwright/skills/async-orchestration/SKILL.md
scripts/check-contract-parity.sh
changelog.d/routed-write-seats-run-or-say-blocked.md

<!-- loomwright:requirement-closeout -->
## Status: done
- **Completed:** 2026-12-19T05:38:27Z
- **Brief:** unknown
- **PR:** https://github.com/vikashruhilgit/loomwright/pull/1115
