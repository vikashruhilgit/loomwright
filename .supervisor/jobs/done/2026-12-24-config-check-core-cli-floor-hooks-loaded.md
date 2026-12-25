# Supervisor Job: Unattended runs refuse to start on a Claude Code below the floor or with Loomwright's hooks not loaded (run-start config check, part 08a)

## Environment
- **Project:** ~/studio-work/loomwright-lanes/automate-2026-12-17-202218/L31
- **CLAUDE.md:** ✓ Found (fresh)
- **Git:** clean (0 files), branch: main
- **GitHub CLI:** ✓ Authenticated
- **Blockers:** 0 | **Warnings:** 0
- **Source requirement:** .supervisor/requirements/archive-approved/08a-config-check-core-cli-floor-hooks-loaded.md
- **Base commit:** e3b8af54a229302bd2880f5a2b7aed77eca71593

## Feasibility

| # | Check | Verdict | Detail |
|---|-------|---------|--------|
| 1 | Tech Stack Compatibility | GO | Bash 3.2-safe scripts + jq + markdown docs, the plugin's own stack; no new language or runtime. |
| 2 | Dependency Availability | GO | Needs only `claude --version`, `git`, `jq`, `find` — all already required by sibling scripts. No new dependency. |
| 3 | Architecture Fit | GO | Both call sites exist and fit: `sn_init()` (steps 4 → 6 → 7) in `supervisor-next-step.sh`, and the PICK chain `pick → lane-guard → hold-guard → phase-guard → ceiling → meta-push` in `automate-next-step.sh` with `ns_run_park` for a RUN-level park. |
| 4 | Scope vs Supervisor Capability | CAUTION | 30 files (22 modify, 8 create) — past the context-bound bound, so the brief splits (Split reason: context-bound). |
| 5 | Hard Blockers | CAUTION | None found; but the plan needs three files outside the requirement's `## Touches` (`loomwright/scripts/run-root.sh`, `loomwright/scripts/test-automate-next-step.sh`, `loomwright/scripts/build-capabilities.sh`) — recorded in `## Scope widening` for the coordinator (this is an N > 1 lane). |

**Overall Verdict:** CAUTION

## Task
**Goal:** Add one run-start config check, `loomwright/scripts/config-integrity.sh check`, called at Supervisor INIT and at every `/automate` PICK, that refuses an unattended run when the Claude Code CLI is below the floor in `loomwright/docs/cli-floor.json`, when Loomwright's hooks did not load in this session (no hooks-live marker in the repo's git dir), or when the CLI version differs from the owner-approved one; plus the user-scope approved-state file and its owner-terminal `approve`.

**Problem Statement:**
The owner (Vikash) needs unattended Supervisor runs, `/automate` items and `--parallel` lanes to refuse to start when every fail-closed guard would be silently missing, because an old CLI ignores `onFailure: "block"` (fails open) and a `--bare` / plugin-less session loads none of the guard hooks.
Currently, no script compares the running CLI to anything, and nothing records that the plugin's hooks are live in a session. This causes multi-hour unattended runs to proceed with the test-integrity and finalize-publish guards absent, unnoticed.
Success looks like: a `--non-interactive` INIT on a 2.1.318 CLI parks `config_integrity_cli_below_min` with the brief still in `pending/`; a PICK with no hooks-live marker parks `config_integrity_refused` and releases the run lock; `--resume` after the fix picks the item; and a repo the plugin never ran in still gets no `.supervisor/`.

## Design decisions
- decision: where the check lives (T2 — a new script)
  chosen: one new `loomwright/scripts/config-integrity.sh` (subcommands `check`, `approve`), whose header is the single authority for the surface table, item kinds, statuses and park reasons; 08b/08c add legs to it
  rejected: a new subcommand of `automate-helpers.sh` — reversibility/blast-radius `no`: Supervisor INIT and the SessionStart hook would have to call the `/automate` helper, and the helper already routes 80+ subcommands
  rejected: extending `guard-arm.sh` — fits-stack `partial`, reversibility `no`: it is a protected basename (`BS_PROTECTED_BASENAMES` in `guard-backstop.sh`), so workers cannot edit it under the armed guard, and its contract is the marker lifecycle, not CLI checks
  evidence: `ls loomwright/scripts/config-integrity.sh` → absent; `grep -o "[a-z-]*\.sh" guard-backstop.sh BS_PROTECTED_BASENAMES block` → `guard-arm.sh guard-backstop.sh guard-test-integrity.sh host-mode.sh …`; requirement §Scope "New `loomwright/scripts/config-integrity.sh`. Its header is the single authority…"
  revisit when: a second consumer outside the two drivers and the SessionStart hook needs only one leg
  status: confirmed
- decision: one definition of the hooks-live marker path, shared by its writer (`session-resume.sh`) and its reader (`config-integrity.sh check`)
  chosen: a new function `lw_hooks_live_dir [<dir>]` in the existing shared module `loomwright/scripts/run-root.sh` (already sourced by `session-resume.sh` before anything else, and THE run-root rule file): prints `<abs git common dir>/loomwright/hooks-live` for `<dir>`'s repo, returns 1 (prints nothing) outside a git work tree
  rejected: inline `git rev-parse --git-common-dir` in both files — "never a third copy" / reversibility `no`: two copies of the path rule drift
  rejected: making `config-integrity.sh` sourceable by the hook — blast radius `no`: a parse error in a script 08b/08c keep growing would sit in front of the marker write, which must be the hook's first write
  evidence: `grep -n "lw_session_run_root()" run-root.sh` → line 117; `session-resume.sh` sources `run-root.sh` at `_sr_dir="$(lw_session_run_root "$INPUT")"` before any write
  revisit when: a third reader of the marker appears outside `loomwright/scripts/`
  status: confirmed
- decision: how the two drivers' tests avoid a live `claude` and a real marker in every existing case
  chosen: one command seam per driver, matching the existing seam convention — `NEXT_STEP_CONFIG_CHECK_CMD` in `automate-next-step.sh` (beside `NEXT_STEP_LOCK_CMD`) and `SUPERVISOR_NEXT_STEP_CONFIG_CHECK_CMD` in `supervisor-next-step.sh` (beside `SUPERVISOR_NEXT_STEP_GUARD_CMD`) — honoured ONLY when `HERMETIC_TEST_ENV=1` (exported by `loomwright/scripts/hermetic-test-env.sh`, which every self-test sources first); otherwise, or unset, the driver runs `bash "$HERE/config-integrity.sh"`. So no env var can skip the check in a real run (the requirement's "no config key and no env var can skip it"). The seam replaces only the command; its output is still parsed fail-CLOSED (empty / unrecognised ⇒ `unreadable`). The two runners' shared setups point it at a stub that answers `match`, and the new cases point it back at the real script with a stub `claude` on `PATH`; one case per driver sets the seam with `HERMETIC_TEST_ENV` unset and asserts the real check ran (the stub `claude`'s argv log has `--version`)
  rejected: a stub `claude` plus a hooks-live marker written for every session id in every existing case — test cost `no`: hundreds of existing cases and the supervisor goldens would change
  evidence: `grep -n NEXT_STEP_LOCK_CMD automate-next-step.sh` → line 346 header + line 1027; `grep -n 'export SUPERVISOR_NEXT_STEP_GUARD_CMD="$CASE_BIN/rec guard"' test-supervisor-next-step.sh` → line 236
  revisit when: a real (non-hermetic) caller needs to inject the check, or the owner prefers the ungated precedent of `SUPERVISOR_NEXT_STEP_GUARD_CMD` (the seam is a test-injection point, documented as such in both headers; it is not an owner override key, and no override flag exists in v1)
  status: confirmed
- decision: how `## Current` gets `config_integrity: <status>`
  chosen: extend `current-set` in `automate-helpers.d/runfile.sh` with `--config-integrity <status|null>`, accepted only with `--pause-reason config_integrity_refused`, writing `- config_integrity: <status>` after `- pause_reason:`; any other `--pause-reason` removes the line — the exact precedent of `--resume-at/--binding` for `budget_deferred`. `ns_run_park` already forwards trailing current-set flags
  rejected: a direct write of the line from the driver — "`## Current` moves only through a helper (current-set / current-rebuild)" (`runfile.sh` §3 comment)
  evidence: `grep -n -- '--resume-at/--binding need --pause-reason budget_deferred' runfile.sh` → line 447; `ns_run_park` comment "any trailing args are extra current-set flags, the budget park's --resume-at / --binding"
  revisit when: a second park reason needs the line
  status: confirmed

## Acceptance Criteria
All tests run under `hermetic-test-env.sh` with no network and no live `claude`. Fixtures: a temp `HOME`, a stub `claude` on `PATH` (in `loomwright/scripts/fixtures/config-integrity/`) that logs every argv and answers `--version` with `2.1.318`, `2.1.319`, `2.1.320 (Claude Code)`, a hang, a non-zero exit or `garbage`, a temp `.supervisor/guard/`, and a TTY seam. Every test that runs `approve` or reads `CLAUDE_CODE_SIMPLE` scrubs the inherited value with `env -u CLAUDECODE -u CLAUDE_CODE_SIMPLE` first.

**Happy path**
- [ ] H1 — Given stub `2.1.319`, a hooks-live marker for session S and no approved file, when `config-integrity.sh check --session-id S --json` runs, then status `absent`, exit 0, one advisory line naming `config-integrity.sh approve`, `cli: {floor: "2.1.319", actual: "2.1.319", status: "ok"}`, one `config_integrity_check` line appended to `.supervisor/logs/S.jsonl`, and the stub's argv log holds only `--version`. *(test-config-integrity.sh)*
- [ ] H2 — Given stub `2.1.320 (Claude Code)`, then the `cli` leg is `ok` (suffix parsed, inclusive floor). *(test-config-integrity.sh)*
- [ ] H3 — Given an owner-terminal `approve --confirm` (TTY seam, `CLAUDECODE` unset) on stub `2.1.319`, then `~/.claude/loomwright/approved-config.json` is mode `0600`, `schema_version: 1`, and holds the `cli` item `{version: "2.1.319"}`; when the stub then answers `2.1.320`, then `check` reports `drift` with item `{kind: cli, why: changed}`, exit 1. `approve` without `--confirm` prints the new/changed/removed items and writes nothing. *(test-config-integrity.sh)*
- [ ] H4 — Given a SessionStart payload for session S (each source: startup, resume, clear, compact), when `session-resume.sh` runs, then `<git common dir>/loomwright/hooks-live/S` exists and the hook exits 0, including when a later step of the script fails; given the payload's `.cwd` is a linked worktree of the repo, then the marker is in the primary's common dir and `config-integrity.sh check --project <primary> --session-id S` finds it. *(test-session-resume.sh)*
- [ ] H5 — Given a git repo with no `.supervisor/`, when `session-resume.sh` runs for two sessions in a row and `worktree-audit.sh record` then runs for a Bash payload in it, then `.supervisor/` still does not exist, `git status --porcelain --ignored` is unchanged, the second run's stdout is byte-identical to the base-commit script's, and each session's marker exists in the git dir; given a directory that is not a git work tree, then no marker and no file anywhere is written, and the hook exits 0. *(test-session-resume.sh)*
- [ ] H6 — Given Supervisor INIT `--non-interactive` with stub `2.1.318`, then the next-step output is a `park` (step `init`, status `failed`) with error `config_integrity_cli_below_min`, the brief is still in `.supervisor/jobs/pending/`, and no guard arm, branch, worktree or spawn instruction is emitted. *(test-supervisor-next-step.sh)*
- [ ] H7 — Given `/automate` with two Queue items and `hooks_not_loaded`, then PICK parks `pause_reason: config_integrity_refused` with a `## Progress` line naming `hooks_not_loaded`, `## Current` shows `- config_integrity: hooks_not_loaded`, the run lock is released and nothing is picked; after the fixture is fixed, `--resume` picks item 1. *(loomwright/scripts/test-automate-next-step.d/16-config-integrity.sh)*

**Edge cases**
- [ ] E1 — Given stub `2.1.318` and no approved file, then `cli_below_min`, exit 1 (the floor is not opt-in). *(test-config-integrity.sh)*
- [ ] E2 — Given `CLAUDE_CODE_SIMPLE=1` with a marker present, then `hooks_not_loaded` *(test-config-integrity.sh)*; given an interactive Supervisor INIT with `hooks_not_loaded`, then one warning line on stderr plus a Decisions Log op (`Context-Keeper(operation: record_decision, phase: INIT, decision: "config_integrity_hooks_not_loaded", …)`) in the init spawn, and the run proceeds to `acquire`; given stub `2.1.318` at an interactive INIT, then it parks `config_integrity_cli_below_min`. *(test-supervisor-next-step.sh)*
- [ ] E3 — Given host mode (`LOOMWRIGHT_HOST_MODE=1`) with and without `LOOMWRIGHT_HOST_STATE_DIR`, then the marker write and the check use the same `<git common dir>/loomwright/hooks-live/` as off mode, and the write creates no per-user gate root (D1) (`lw_gate_state_dir_existing` still returns 2 for a repo with no run) *(test-session-resume.sh)*; given a marker older than 7 days for another session, then it is pruned and the caller's own is kept. *(test-session-resume.sh, test-config-integrity.sh)*
- [ ] E4 — Given a drifted fixture, when `session-resume.sh` runs `check --report`, then exactly one advisory line with the item count and the `config-integrity.sh approve` command, once per session, and exit 0; given a delay seam over 3 s, then no advisory line and exit 0; given a repo the plugin never ran in, then no line *(test-session-resume.sh)*; given a repo whose `.supervisor/logs/` exists, when `config-integrity.sh check --report --session-id S` runs, then no `config_integrity_check` line is appended and no file is created or changed anywhere (a before/after listing of the repo, its git dir and the temp `HOME` is identical). *(test-config-integrity.sh)*
- [ ] E5 — Given a repo `.supervisor/config.json` (or any file under `.supervisor/` / `.agent/`) that names an approval, then it appears only as a `REPO_REQUESTED_*` line and the status is unchanged. *(test-config-integrity.sh)*

**Error scenarios**
- [ ] R1 — Given the stub hanging past 5 s, exiting non-zero or printing `garbage`, a malformed approved file, a missing or malformed `--session-id`, a root whose git common dir cannot be resolved, or `jq` missing, then `unreadable`, exit 1 — never `match` or `absent` *(test-config-integrity.sh)*; and each driver parks: `config_integrity_unreadable` at INIT *(test-supervisor-next-step.sh)*, `config_integrity_refused` at PICK *(16-config-integrity.sh)*.
- [ ] R2 — Given empty or unrecognised output from the check at PICK, then the driver parks `config_integrity_refused` with `config_integrity: unreadable`. *(16-config-integrity.sh)*
- [ ] R3 — Given `CLAUDECODE=1` or a non-TTY stdin, when `approve --confirm` runs, then exit 1 with `config_write_needs_owner_terminal` and the approved file is byte-unchanged. *(test-config-integrity.sh)*
- [ ] R4 — Given `pause_reason: config_integrity_refused`, then `current-set` accepts it (`CURRENT_PAUSE_ENUM`) and every restating copy in `## Closed enumerations touched` lists it; a grep leg in `16-config-integrity.sh` fails when any one copy lacks it. *(16-config-integrity.sh)*
- [ ] R5 — Given `loomwright/docs/cli-floor.json`, then `min_cli` is at least the newest host in `scripts/fixtures/onfailure-block-probe.json` whose run shows `tool_ran: false`, and `grep -rn "2\.1\.319" loomwright/ --include=*.sh` finds nothing. *(test-config-integrity.sh)*
- [ ] R6 — Given each mutation, then at least one case fails: (a) an unreadable version treated as `ok`; (b) the floor leg skipped when the file is `absent`; (e) content (a full hook command or an instruction line) printed by `check`, the log or a park *(test-config-integrity.sh)*; (c) `|| true` added to either driver call site *(test-supervisor-next-step.sh and 16-config-integrity.sh: the call's non-zero exit must still park)*; (d) the marker written after a fallible step; (d2) the marker written under `.supervisor/` or the host gate dir instead of the git dir *(test-session-resume.sh)*; (f) a driver's command seam honoured without `HERMETIC_TEST_ENV=1` *(test-supervisor-next-step.sh and 16-config-integrity.sh: seam set to a `match` stub, `HERMETIC_TEST_ENV` unset, stub `claude` answering `2.1.318` ⇒ the driver still parks)*. `test-config-integrity.sh`'s header lists all seven mutations and the suite that pins each.
- [ ] R7 — Given `loomwright/hooks/hooks.json`, then this change adds no leaf (the leaf count at the base commit equals the count after). *(test-config-integrity.sh)*

**Release and running system**
- [ ] V1 — `bash scripts/ci-local.sh --affected` passes, including `test-config-integrity.sh`, `test-session-resume.sh`, `test-supervisor-next-step.sh`, `test-automate-next-step.sh --part 16-config-integrity`, `test-run-root.sh`, `test-loop-inventory.sh`, `build-capabilities.sh --check`, `check-doc-currency.sh`, `test-citation-drift.sh`, `check-token-budget.sh`, `check-prompt-history-refs.sh` and `check-test-hermetic.sh`.
- [ ] V2 — One `changelog.d/config-check-core-cli-floor-hooks-loaded.md` fragment (it says the 2.1.319 floor refuses unattended runs for every user on an older CLI), the version files never hand-edited, and `bash scripts/check-version-bump.sh` passes.
- [ ] V3 — Given a live `claude -p --plugin-dir <checkout>/loomwright` session on this Mac with `CLAUDE_CODE_SIMPLE=1` running `/loomwright:supervisor --non-interactive` on a scratch brief, then it parks at INIT with `config_integrity_hooks_not_loaded`, while the same session without that variable passes the check; then a committed evidence file `docs/evidence/config-integrity.md` contains the fenced excerpts under the column-0 line `Verdict: PASS for 08a-config-check-core-cli-floor-hooks-loaded Validation 3`, and the PR body links to it.
- [ ] V4 — Given a live `/loomwright:automate --backlog <one-item fixture> --non-interactive-fallback` run against an approved file whose `cli` item is edited to `2.1.318`, then it parks `pause_reason: config_integrity_refused` before anything is picked, and `--resume` after `approve --confirm` picks the item; then `docs/evidence/config-integrity.md` contains the fenced excerpts under the column-0 line `Verdict: PASS for 08a-config-check-core-cli-floor-hooks-loaded Validation 4`, and the PR body links to it.

**Evidence rule:** V3 and V4's evidence lives in the committed `docs/evidence/config-integrity.md` (Markdown, a File Impact Map create), never only in the PR body.

## Executable Acceptance
- corpus-task: doc-currency-green
- corpus-task: version-consistent

## House Rules
> Advisory house rules — subordinate to CLAUDE.md (on conflict, CLAUDE.md wins)
- A count or version claim lives in exactly ONE authoritative machine-readable place (plugin.json, hooks.json, or the agents/commands/skills directories themselves). Every other surface either derives it at read time or omits the number entirely — prose says 'see hooks.json', never restating a literal count (a literal here would itself become a live claim needing maintenance, which is the trap this rule names). A sync-checking CI gate is the LAST resort, kept only where a consumer genuinely needs a second static copy.
  - id: process-a-count-or-version-claim-lives-in-exactly-one-authoritative-machine-readable-place-plugin-json-hooks-json-or-the-agents-commands-skills-directories-themselves-every-other-surface-either-derives-it-at-read-time-or-omits-the-number-entirely-prose-says-see-hooks-json-never-restating-a-literal-count-a-literal-here-would-itself-become-a-live-claim-needing-maintenance-which-is-the-trap-this-rule-names-a-sync-checking-ci-gate-is-the-last-resort-kept-only-where-a-consumer-genuinely-needs-a-second-static-copy
  - enforcement: advisory
  - category: process
  - check (data only, NOT executed by this reader): (none)
- When one surface restates a list, table or enumeration owned by another, the restating copy is updated in the SAME change as its authority, or it is replaced by a pointer to that authority — a second copy that drifts silently is the defect, not the drift.
  - id: process-when-one-surface-restates-a-list-table-or-enumeration-owned-by-another-the-restating-copy-is-updated-in-the-same-change-as-its-authority-or-it-is-replaced-by-a-pointer-to-that-authority-a-second-copy-that-drifts-silently-is-the-defect-not-the-drift
  - enforcement: advisory
  - category: process
  - check (data only, NOT executed by this reader): (none)

How this brief honours them: the floor literal lives only in `loomwright/docs/cli-floor.json` (no `.sh` carries it, R5; docs point at the file, never restate the number); `config_integrity_refused` is added to `CURRENT_PAUSE_ENUM` and every restating copy in the same change, with a grep leg (R4).

## Scope widening
- `loomwright/scripts/run-root.sh` — the shared home of `lw_hooks_live_dir` (Design decisions entry 2). Not in Touches.
  - decision: pending-coordinator
- `loomwright/scripts/test-automate-next-step.sh` — the runner must register the new part `16-config-integrity` in `TNS_PARTS` / `TNS_GROUPS` / a `pg_want 16-config-integrity` line, and its shared case setup must point `NEXT_STEP_CONFIG_CHECK_CMD` at a `match` stub so every existing part keeps its goldens (the same way it turns the usage budget off for every part). Not in Touches.
  - decision: pending-coordinator
- `loomwright/scripts/build-capabilities.sh` — its hand-kept writes audit lists every file `session-resume.sh` writes (`w session-resume.sh '.supervisor/.curation-nudge-shown'` …) and its header requires a hook script's writes to be listed; subtask 2 adds two (the git-dir marker and the advisory dedupe file). Not in Touches.
  - decision: pending-coordinator

## File Impact Map

| Group | Files to Modify (lines at base) | Files to Create | Confidence |
|-------|----------------|-----------------|------------|
| core check | `loomwright/scripts/run-root.sh` (240) — `lw_hooks_live_dir`, extends the shared run-root module; `loomwright/docs/RESULT_SCHEMAS.md` (170) — one index entry; `loomwright/capabilities.json` (2817, generated — regenerated with `build-capabilities.sh` in the same subtask as the index entry, so `--check` is green from batch 1 on) | `loomwright/scripts/config-integrity.sh` (the check, `approve`, header tables); `loomwright/scripts/test-config-integrity.sh`; `loomwright/scripts/fixtures/config-integrity/` (stub `claude`, approved-file fixtures); `loomwright/docs/cli-floor.json`; `loomwright/docs/result-schemas/config-integrity.md` | HIGH |
| SessionStart writer + advisory | `loomwright/scripts/build-capabilities.sh` (1238 — two audit rows beside the existing `w session-resume.sh` rows, the audit's single home); `loomwright/scripts/session-resume.sh` (1286 — appended: it is the only SessionStart writer and must write first; the path rule lives in `run-root.sh`, the decision in `config-integrity.sh`, so only ~25 lines land here); `loomwright/scripts/test-session-resume.sh` (2318 — appended: the hook's one suite, cases follow its existing case idiom); `loomwright/docs/HOOKS.md` (163) | — | HIGH |
| Supervisor INIT call site | `loomwright/scripts/supervisor-next-step.sh` (1572 — appended inside `sn_init`: the call site is a step of INIT, the logic stays in `config-integrity.sh`); `loomwright/scripts/test-supervisor-next-step.sh` (1756 — appended: the driver's one suite); `loomwright/docs/result-schemas/supervisor-result.md` (240); `loomwright/docs/loop-inventory/supervisor.md` (1349 — one row, the inventory is the single table) | — | HIGH |
| /automate PICK call site | `loomwright/scripts/automate-next-step.sh` (6852 — one step function `ns_config_integrity` beside `ns_ceiling`: every PICK step lives in this driver's dispatch, ~25 lines); `loomwright/scripts/automate-helpers.d/runfile.sh` (907 — the enum and `current-set` are the single authority for `## Current`); `loomwright/scripts/test-automate-next-step.sh` (3445 — registration lines + one seam export only; the cases go in the new part); `loomwright/docs/result-schemas/automate-run.md` (224); `loomwright/docs/result-schemas/automate-run/sections-status-queue.md` (26); `loomwright/docs/result-schemas/schema-versioning.md` (76); `loomwright/skills/automate-loop/per-item-loop.md` (148); `loomwright/skills/automate-loop/run-file.md` (95); `loomwright/docs/loop-inventory/automate-loop.md` (846 — one row) | `loomwright/scripts/test-automate-next-step.d/16-config-integrity.sh` (the new part — its own module, not appended to the 3445-line runner) | HIGH |
| docs, release, evidence | `loomwright/docs/ARCHITECTURE_CONTRACTS.md` (1075 — one paragraph + one row in §"Minimum Claude Code CLI version", the section that owns the floor; plus the §"Prompt Token Budgets" mirror row when a budget changes); `loomwright/docs/prompt-token-budgets.json` (83 — measured after subtasks 2–4, re-baselined together with its mirror row) | `changelog.d/config-check-core-cli-floor-hooks-loaded.md`; `docs/evidence/config-integrity.md` | HIGH |

> **Validator-owned surfaces:** `build-capabilities.sh --check` (reads the `RESULT_SCHEMAS.md` index `See [result-schemas/<x>.md](result-schemas/<x>.md).` lines, its own hand-kept hook writes audit and `HOOKS.md` §"Host mode" → `capabilities.json`), `check-token-budget.sh` (the `automate-loop` skill entry — measured 86711 of budget 94249 at base; subtask 5 measures after subtasks 2–4 and, only if the two skill edits push it over, re-baselines it to measured + ~10% in `prompt-token-budgets.json` AND its mirror row in `ARCHITECTURE_CONTRACTS.md` §"Prompt Token Budgets" in one commit — `check-token-budget.sh`'s mirror-table sync fails on drift), `test-loop-inventory.sh` (each new row's home `script:<file> <sub>` must name a real `case` arm), `check-doc-currency.sh` and `test-citation-drift.sh` (no bare `file:N` in committed prose). Files scanned by these validators may need updates.

**Module layout:** every new responsibility has one home — the check, `approve`, the floor comparison, the approved-file I/O, the `REPO_REQUESTED_*` scan and the log append live in `config-integrity.sh` (CREATE); the marker path in `run-root.sh` (existing shared module); the session-id shape check reuses `bs_valid_sid` from `guard-backstop.sh` (sourced, as `guard-arm.sh` sources it — never a third copy); the 5 s / 3 s timeouts reuse the background + `kill -0` poll + `kill` idiom (`session-resume.sh` `sr_pr_state`, macOS has no `timeout`) — written once inside `config-integrity.sh` for the 5 s CLI read, and once in `session-resume.sh` for its 3 s `--report` budget (the hook's own existing idiom). No helper is copied a third time.

**Total estimated files:** 22 modify + 8 create (30 files)

## Touched-file invariants

> Grounded at base `e3b8af54a229302bd2880f5a2b7aed77eca71593`. Every worker re-checks the entries for the files in its lanes before hand-back.

- **`loomwright/scripts/session-resume.sh`** — keep: `# INVARIANT: ALWAYS exits 0.` (every new path exits 0; the hook string in `hooks.json` keeps `session-resume.sh\" || true`); the cwd move `_sr_dir="$(lw_session_run_root "$INPUT")"` happens before the marker write, so the marker root is the run root; the plugin-active gates `[ -d ".supervisor" ] || return 0` and `[ -d ".supervisor" ] || [ "$SR_HOST" = 1 ] || return 0` gate the advisory line (the marker write itself is NOT gated — it must happen in every git repo, and must create nothing in any worktree); host mode's `SR_STATE="$(lw_state_dir "${_sr_main:-$PWD}")" || SR_STATE=""` is NOT used for the marker (owner decision: same git-dir path in host mode; never `lw_state_dir`, which creates the D1 root); startup stays one envelope — the advisory joins `startup_arm_emit`'s part list, never a second JSON object; reuse: the `while kill -0 "$pid" 2>/dev/null; do` bounded-poll idiom for the 3 s budget; fired by: `hooks.json` SessionStart group 1 (`session-resume.sh\" || true; …stamp-requirement-status.sh…`); pinned by: `loomwright/scripts/test-session-resume.sh`.
- **`loomwright/scripts/run-root.sh`** — keep: the header contract "Sourceable AND executable." and every existing function's return codes (`lw_session_run_root` "Always prints a dir, returns 0"); the new `lw_hooks_live_dir` is documented in the same header block and uses `git -C <dir> rev-parse --path-format=absolute --git-common-dir`; it creates nothing (the writer `mkdir -p`s); pinned by: `loomwright/scripts/test-run-root.sh` (untouched; the new function is pinned in `test-config-integrity.sh` and `test-session-resume.sh`).
- **`loomwright/scripts/supervisor-next-step.sh`** — keep: the check sits after `# step 4: the .supervisor/ bootstrap` and before `# step 6: pending/ → in-progress/`, so a park leaves the brief in `pending/`; park through `sn_park() {` (`sn_park init failed config_integrity_<status> "<message>"`), never `sn_ck_stop` (which moves the job to `failed/`); unattended is `sn_unattended() {` (non_interactive OR phase_session); the interactive warn records via `sn_op_decision() {` into the init `ops`; reuse the seam convention of `SUPERVISOR_NEXT_STEP_GUARD_CMD` for `SUPERVISOR_NEXT_STEP_CONFIG_CHECK_CMD`, honoured only when `HERMETIC_TEST_ENV` is `1`; on `match`/`absent` write no new sidecar key, so `fixtures/supervisor-golden/` stays byte-identical; the call carries no `|| true`; pinned by: `loomwright/scripts/test-supervisor-next-step.sh` (`REQUIRED_CASES=` list — add the new case names) and the goldens under `loomwright/scripts/fixtures/supervisor-golden/`.
- **`loomwright/scripts/automate-next-step.sh`** — keep: the PICK order — `ns_ceiling` hands on with `NEXT=config-integrity` on both of its pass paths (today `[ -n "$mt" ] || { NEXT=meta-push; return 0; }` and `case "$l" in "OK"*) NEXT=meta-push`), and `ns_config_integrity` hands on with `NEXT=meta-push`; the dispatch gains `config-integrity) ns_config_integrity ;;` between `ceiling) ns_ceiling ;;` and `meta-push) ns_meta_push ;;`; the park is `ns_run_park config-integrity config_integrity_refused "<ts> config-integrity: <status> (<first kind>:<first name>)" 1 "<message>" --config-integrity <status>` (RUN-level, `ns_run_park() {`, lock released); the header STEPS block gains a `config-integrity` row between `ceiling` and `meta-push`; reuse the seam form of `ns_held() { bash "${LOOMWRIGHT_HOLD_CMD:-$HERE/automate-hold.sh}"` and the `NEXT_STEP_LOCK_CMD` header-seam list for `NEXT_STEP_CONFIG_CHECK_CMD`, honoured only when `HERMETIC_TEST_ENV` is `1`; the call passes `--project "$ROOT" --session-id "$SID"`, carries no `|| true`, and an empty or unrecognised answer reads `unreadable`; pinned by: `loomwright/scripts/test-automate-next-step.sh` (`TNS_PARTS="01-golden-idem-gates`, goldens in `01-golden-idem-gates.sh`).
- **`loomwright/scripts/automate-helpers.d/runfile.sh`** — keep: `CURRENT_PAUSE_ENUM=" awaiting_merge` stays space-delimited with `null` last; insert `config_integrity_refused` directly after `budget_deferred` so `test-automate-helpers.d/15-lane-seams.sh`'s pins (`'^CURRENT_PAUSE_ENUM=.* live_lane '` and the template tail `|live_lane|phase_relay_unavailable|no_pr_stop|load_hold|null$`) stay green unedited; mirror: the new `--config-integrity` flag follows the `--resume-at/--binding need --pause-reason budget_deferred` refusal pattern (exit 1, file byte-unchanged, value enum-checked against the five refusing statuses `unreadable cli_below_min hooks_not_loaded drift` plus `null`, `|`/newline refused); pinned by: `loomwright/scripts/test-automate-helpers.d/15-lane-seams.sh`, `loomwright/scripts/test-automate-next-step.d/17-usage-budget.sh` (`current-set --pause-reason budget_deferred is accepted (CURRENT_PAUSE_ENUM)`).
- **`loomwright/scripts/test-automate-next-step.sh`** — keep: `TNS_PARTS` / `TNS_GROUPS` stay a partition of every part (add `16-config-integrity` to one group, e.g. group 12 beside `16-pr-claim`), and one `pg_want 16-config-integrity && tns_part 16-config-integrity && . "$TNS_D/16-config-integrity.sh"` line mirrors `pg_want 16-pr-claim`; the shared case setup exports `NEXT_STEP_CONFIG_CHECK_CMD` to a `match` stub beside `export NEXT_STEP_WATCH_CMD=`; pinned by: itself (its part-partition check).
- **`loomwright/scripts/test-supervisor-next-step.sh`** / **`loomwright/scripts/test-session-resume.sh`** — keep: each sources `hermetic-test-env.sh` as its first executable line (`check-test-hermetic.sh`); new cases use the suite's existing case/seam helpers (`export SUPERVISOR_NEXT_STEP_GUARD_CMD="$CASE_BIN/rec guard"` is the pattern the new seam export copies).
- **`loomwright/scripts/build-capabilities.sh`** — keep: the writes-audit grammar (one `w <script> '<path>'` row per write, preceded by a `# <script> — …` comment naming the construct, as `# session-resume.sh — nudge markers \`: > "$marker"\`` does); add `w session-resume.sh` rows for the hooks-live marker and the `hooks-advised` dedupe file in the path form the audit already uses for a per-session file (`<session>`), and extend the `# session-resume.sh —` comment; if the audit's path grammar only admits project-relative paths, say in that comment that the two git-dir writes (`<git common dir>/loomwright/…`, outside every worktree) are out of its scope and why, rather than inventing a form; `hooks[].host_mode` stays parsed from `docs/HOOKS.md` §"Host mode" (`# HOST-MODE TABLE — hooks[].host_mode is parsed from docs/HOOKS.md §"Host mode"`) — never hand-written; pinned by: `build-capabilities.sh --check` against `loomwright/capabilities.json`.
- **`loomwright/docs/RESULT_SCHEMAS.md`** — keep: each index entry's first non-blank body line is exactly `See [result-schemas/<x>.md](result-schemas/<x>.md).` (the form `build-capabilities.sh` parses, e.g. `See [result-schemas/supervisor-result.md](result-schemas/supervisor-result.md).`).

## Closed enumerations touched

> Sibling grep at base `e3b8af54`: `grep -rnF 'phase_relay_unavailable' --exclude=CHANGELOG.md .` (`.supervisor/` excluded) → 22 hits in 14 files; `grep -rnF 'load_hold' --exclude=CHANGELOG.md loomwright docs scripts` (non-test) → 25 hits in 9 files.

- **`config_integrity_refused`** (pause_reason; siblings: `phase_relay_unavailable`, `load_hold`, `budget_deferred`) — must be named in:
  - `loomwright/scripts/automate-helpers.d/runfile.sh` — `CURRENT_PAUSE_ENUM=" awaiting_merge …` — extend (after `budget_deferred`).
  - `loomwright/docs/result-schemas/automate-run.md` — the `## Current` template line `- pause_reason: awaiting_merge|ready_for_release|…` AND the `` | `pause_reason` | `awaiting_merge` \| … `` field-table row (two copies) — extend both, plus one sentence for the value in the row's meaning cell.
  - `loomwright/docs/result-schemas/automate-run/sections-status-queue.md` — the `paused` row's `pause_reason` list — extend.
  - `loomwright/docs/result-schemas/schema-versioning.md` — the additive-values log (`AUTOMATE_RUN additive \`phase_relay_unavailable\` value…`) — extend with one `AUTOMATE_RUN additive \`config_integrity_refused\` value, the \`config_integrity:\` \`## Current\` line and the \`config_integrity_check\` session-log row` entry.
  - `loomwright/skills/automate-loop/run-file.md` — the template `- pause_reason: …|null` line AND the "RUN-level parks — `run_lock_held`, …, `load_hold`" table row — extend both; plus the new `- config_integrity: <status>` template line (ONLY at a `config_integrity_refused` park), beside `- budget_resume_at:`.
  - `loomwright/skills/automate-loop/per-item-loop.md` — the PICK guard bullets (`**Phase guard (driver step \`phase-guard\`…`) — add one `config-integrity` step bullet after the ceiling bullet.
  - `loomwright/docs/loop-inventory/automate-loop.md` — rows like `AL-577 … Phase guard` — add one row for the new PICK step.
  - `loomwright/scripts/automate-next-step.sh` — header STEPS block + `ns_dispatch` `case` — extend (the producer).
  - `loomwright/scripts/test-automate-helpers.d/15-lane-seams.sh` — pins `live_lane` / the template tail — no change: the insertion point after `budget_deferred` keeps both pins matching.
  - `loomwright/scripts/test-automate-next-step.d/05-fresh-phases.sh`, `test-automate-next-step.sh` (F2 comments), `automate-hold.sh`, `automate-auto-resume.sh` — name `phase_relay_unavailable`/`load_hold` for their own behaviour, not as a closed list of every value — no change.
  - `loomwright/docs/ARCHITECTURE_CONTRACTS.md` (question-gate inventory sentence naming `phase_relay_unavailable`) — prose about the phase relay, not a closed list — no change.
  - `automate-auto-resume.sh` reads only `load_hold`; `config_integrity_refused` is never auto-resumed (the fix is the owner's) — no change.
  - `loomwright/scripts/automate-lanes.d/status.sh` — `_lanes_parked` reports ANY non-empty `pause_reason` as the lane's state and `_LANES_WAIT_QUIET='["awaiting_merge","awaiting_go","done","removed","abandoned"]'` is a deny-list — no change: a lane parked `config_integrity_refused` is not QUIET, so `lane-wait` reports it to the coordinator, which is correct (the owner must fix the CLI or approve).
  - `loomwright/skills/automate-loop/lanes.md` — hold prose naming `load_hold` — no change: describes the hold only.
  - `loomwright/docs/result-schemas/automate-hold-json.md` — `pause_reason: load_hold` for the hold park — no change: the hold's own schema.
  - `loomwright/scripts/test-automate-trail.d/01-sidecar-trail-pr.sh` — loops over a subset of RUN-level values for the trail — no change: a subset fixture, not a closed list of every value.
- **`config_integrity_<status>`** (Supervisor failed-park `error`, statuses `unreadable` | `cli_below_min` | `hooks_not_loaded` | `drift`; sibling `test_guard_unarmed`) — must be named in:
  - `loomwright/docs/result-schemas/supervisor-result.md` — the `**`park`** carries … \`error\` (a failed park: …` list — extend with one bullet beside "The unattended guard gate (`test_guard_unarmed`)".
  - `loomwright/scripts/supervisor-next-step.sh` — header STEPS `init` description — extend (the producer).
  - `loomwright/agents/supervisor.md`, `commands/*.md`, `review-heal-next-step.sh`, `dispatch-pr-review.sh` — name `test_guard_unarmed` for the guard gate only — no change (08a adds no flag and touches no drain).
- **`config_integrity_check`** (session-log event) and **`CONFIG_INTEGRITY_CHECK` v1** — new kinds with no closed sibling list beyond `RESULT_SCHEMAS.md`'s index (extend) and `capabilities.json` (regenerate).

## Pin mutations

| Pin | Mutation (one line, applied to the code the pin protects) |
|-----|-------------------------------------------------------------|
| `loomwright/scripts/test-automate-next-step.d/16-config-integrity.sh` — R4 enum accepted | flip `budget_deferred config_integrity_refused live_lane` → `budget_deferred live_lane` in `loomwright/scripts/automate-helpers.d/runfile.sh` |
| `loomwright/scripts/test-automate-next-step.d/16-config-integrity.sh` — H7 PICK park | delete `config-integrity) ns_config_integrity ;;` in `loomwright/scripts/automate-next-step.sh` |
| `loomwright/scripts/test-automate-next-step.d/16-config-integrity.sh` — R6(c) PICK call site | reviewer-applied: append `|| true` to the check call inside `ns_config_integrity` in `automate-next-step.sh` (the driver must still park on a refusing answer — the decision reads the output, and a non-zero exit with empty output reads `unreadable`) |
| `loomwright/scripts/test-automate-next-step.d/16-config-integrity.sh` — R2 empty output | reviewer-applied: in `ns_config_integrity`, make an empty answer hand on with `NEXT=meta-push` instead of parking |
| `loomwright/scripts/test-automate-next-step.d/16-config-integrity.sh` — R4 doc-mirror grep leg | delete the `config_integrity_refused` token from the `- pause_reason:` template line in `loomwright/skills/automate-loop/run-file.md` (one copy at a time) |
| `loomwright/scripts/test-supervisor-next-step.sh` — H6 INIT park | reviewer-applied: move the check call in `sn_init` after the `# step 6: pending/ → in-progress/` block (the brief leaves `pending/`) |
| `loomwright/scripts/test-supervisor-next-step.sh` — R6(c) INIT call site | reviewer-applied: append `|| true` to the check call in `sn_init` |
| `loomwright/scripts/test-supervisor-next-step.sh` — E2 interactive warn | reviewer-applied: make the interactive branch park on `hooks_not_loaded` (or drop its `sn_op_decision INIT` op) |
| `loomwright/scripts/test-config-integrity.sh` — R6(a) unreadable ≠ ok | reviewer-applied: in `config-integrity.sh`'s version parser, return status `ok` when no `N.N.N` is found |
| `loomwright/scripts/test-config-integrity.sh` — R6(b)/E1 floor not opt-in | reviewer-applied: return `absent` before running the `cli` leg when the approved file is missing |
| `loomwright/scripts/test-config-integrity.sh` — R6(e) no content | reviewer-applied: add the raw `claude --version` line (or a `.supervisor/config.json` value) to the `check` output / log line / park message |
| `loomwright/scripts/test-config-integrity.sh` — R3 owner terminal | reviewer-applied: drop the `CLAUDECODE` test from the owner-terminal function |
| `loomwright/scripts/test-config-integrity.sh` — R5 floor ≥ probe | flip `"min_cli": "2.1.319"` → `"min_cli": "2.1.290"` in `loomwright/docs/cli-floor.json` |
| `loomwright/scripts/test-session-resume.sh` — R6(d) first write | reviewer-applied: move the marker write in `session-resume.sh` below the host-mode block, then make that block exit early (a later failing step) |
| `loomwright/scripts/test-session-resume.sh` — R6(d2) git dir | reviewer-applied: write the marker under `.supervisor/guard/hooks-live/` instead of `lw_hooks_live_dir` |
| `loomwright/scripts/test-session-resume.sh` — E3 prune | reviewer-applied: drop the `-mtime +7` prune (or let it delete the caller's own marker) |
| `loomwright/scripts/test-session-resume.sh` — E4 3 s budget | reviewer-applied: wait for `check --report` with no deadline |
| `loomwright/scripts/test-session-resume.sh` — E4 once per session | reviewer-applied: skip the `hooks-advised/<sid>` dedupe check, so a resume after a startup prints the line again |
| `loomwright/scripts/test-config-integrity.sh` — E4 `--report` writes nothing | reviewer-applied: let `--report` take the log-append path like a gate call |
| `loomwright/scripts/test-config-integrity.sh` — H1 `absent` + advisory | reviewer-applied: report `match` (and no advisory line) when the approved file is missing |
| `loomwright/scripts/test-config-integrity.sh` — H1 argv only `--version` | reviewer-applied: add a second CLI call (e.g. `claude --help`) to the `cli` leg |
| `loomwright/scripts/test-config-integrity.sh` — H1 log line | reviewer-applied: drop the `config_integrity_check` append on the gate path |
| `loomwright/scripts/test-config-integrity.sh` — H2 suffix + inclusive floor | reviewer-applied: compare with `>` instead of `>=` (equal version ⇒ `cli_below_min`), or parse the whole `--version` string as the version (suffix ⇒ `unreadable`) |
| `loomwright/scripts/test-config-integrity.sh` — H3 confirm gate | reviewer-applied: make `approve` write the file without `--confirm` |
| `loomwright/scripts/test-config-integrity.sh` — H3 mode 0600 | reviewer-applied: drop the `umask 077` before the approved-file write |
| `loomwright/scripts/test-config-integrity.sh` — H3 drift | reviewer-applied: skip the approved-`cli`-item comparison (a changed version reads `match`) |
| `loomwright/scripts/test-config-integrity.sh` — E2 `CLAUDE_CODE_SIMPLE` | reviewer-applied: drop the `CLAUDE_CODE_SIMPLE=1` test from the `hooks_loaded` leg |
| `loomwright/scripts/test-config-integrity.sh` — E5 repo can only request | reviewer-applied: let a `REPO_REQUESTED_*` entry in `.supervisor/config.json` count as an approved `cli` item (drift ⇒ `match`) |
| `loomwright/scripts/test-config-integrity.sh` — R1 malformed approved file | reviewer-applied: treat an unparseable approved file as absent (`absent` instead of `unreadable`) |
| `loomwright/scripts/test-config-integrity.sh` — R1 jq missing | reviewer-applied: treat a missing `jq` as `absent` |
| `loomwright/scripts/test-config-integrity.sh` — R1 session id | reviewer-applied: skip the `bs_valid_sid` / shape check (a `../x` id reads `hooks_not_loaded` or `match`) |
| `loomwright/scripts/test-config-integrity.sh` — R1 no common dir | reviewer-applied: treat an unresolvable git common dir as `hooks_not_loaded` |
| `loomwright/scripts/test-config-integrity.sh` — R1 hang | reviewer-applied: remove the 5 s deadline's kill (the call waits for the hung stub) — the case's own outer deadline must fail it |
| `loomwright/scripts/test-config-integrity.sh` — R7 no new leaf | reviewer-applied: add a `type: command` leaf calling `config-integrity.sh` to `loomwright/hooks/hooks.json` |
| `loomwright/scripts/test-session-resume.sh` — H4 every source | reviewer-applied: move the marker write inside the `resume\|clear\|compact` arm (startup writes none) |
| `loomwright/scripts/test-session-resume.sh` — H4 linked worktree | reviewer-applied: resolve the marker dir with `--show-toplevel`/`--absolute-git-dir` instead of `--git-common-dir` in `lw_hooks_live_dir` |
| `loomwright/scripts/test-session-resume.sh` — H5 no `.supervisor/` | reviewer-applied: `mkdir -p .supervisor/logs` before the marker write |
| `loomwright/scripts/test-session-resume.sh` — H5 non-repo | reviewer-applied: fall back to `$PWD/.loomwright/hooks-live` when `lw_hooks_live_dir` returns 1 |
| `loomwright/scripts/test-session-resume.sh` — E3 host mode | reviewer-applied: resolve the marker dir through `lw_state_dir` when `SR_HOST` is `1` |
| `loomwright/scripts/test-supervisor-next-step.sh` — R6(f) seam gating | reviewer-applied: drop the `HERMETIC_TEST_ENV` condition on `SUPERVISOR_NEXT_STEP_CONFIG_CHECK_CMD` in `supervisor-next-step.sh` |
| `loomwright/scripts/test-automate-next-step.d/16-config-integrity.sh` — R6(f) seam gating | reviewer-applied: drop the `HERMETIC_TEST_ENV` condition on `NEXT_STEP_CONFIG_CHECK_CMD` in `automate-next-step.sh` |
| `loomwright/scripts/test-automate-next-step.d/16-config-integrity.sh` — H7 `## Current` line | reviewer-applied: omit `--config-integrity <status>` from the `ns_run_park` call |

## Subtask Structure

| # | Title | Acceptance Criteria Subset | Est. Files (modify/create) | Skills | Status |
|---|-------|---------------------------|---------------------------|--------|--------|
| 1 | Core `config-integrity.sh` (check + approve), floor file, marker-path helper, schema doc | H1, H2, H3, E1, E2 (check leg), E3 (check-side prune read), E5, R1 (check), R3, R5, R6 (a, b, e), R7 | 3 modify, 5 create | `skills/unit-testing/SKILL.md`, `skills/error-handling/SKILL.md` | LAUNCHABLE |
| 2 | SessionStart hooks-live marker + `check --report` advisory | H4, H5, E3, E4, R6 (d, d2) | 4 modify, 0 create | `skills/unit-testing/SKILL.md` | BLOCKED (by #1) |
| 3 | Supervisor INIT call site | H6, E2 (INIT), R1 (INIT park), R6 (c, INIT) | 4 modify, 0 create | `skills/unit-testing/SKILL.md` | BLOCKED (by #1) |
| 4 | `/automate` PICK step `config-integrity`, `pause_reason` value and its copies | H7, R1 (PICK park), R2, R4, R6 (c, PICK) | 9 modify, 1 create | `skills/unit-testing/SKILL.md` | BLOCKED (by #1) |
| 5 | Contracts doc, token budgets + mirror, changelog fragment, running-system evidence | V1, V2, V3, V4 | 2 modify, 2 create | `skills/ci-cd/SKILL.md` | BLOCKED (by #2, #3, #4) |

`capabilities.json` is regenerated (`bash loomwright/scripts/build-capabilities.sh`) by every subtask that changes one of its sources, in the same commit: subtask 1 (the `RESULT_SCHEMAS.md` index entry), subtask 2 (the two writes-audit rows and any `HOOKS.md` §"Host mode" edit), and subtask 5 runs it last over the integrated branch (`--check` must be green before the PR). Subtasks 3 and 4 change none of its sources (the inventory rows and run-file docs are not read by it); if `--check` goes red in their lane, record it and leave the regeneration to subtask 5.

### Subtask Contracts

```yaml
# Subtask 1 — core check (LAUNCHABLE)
provides:
  - {kind: "file", path: "loomwright/scripts/config-integrity.sh"}
  - {kind: "symbol", path: "loomwright/scripts/config-integrity.sh", name: "CONFIG_INTEGRITY_CHECK"}
  - {kind: "symbol", path: "loomwright/scripts/config-integrity.sh", name: "config_write_needs_owner_terminal"}
  - {kind: "file", path: "loomwright/scripts/test-config-integrity.sh"}
  - {kind: "file", path: "loomwright/docs/cli-floor.json"}
  - {kind: "symbol", path: "loomwright/docs/cli-floor.json", name: "min_cli"}
  - {kind: "symbol", path: "loomwright/scripts/run-root.sh", name: "lw_hooks_live_dir"}
  - {kind: "file", path: "loomwright/docs/result-schemas/config-integrity.md"}
  - {kind: "symbol", path: "loomwright/docs/RESULT_SCHEMAS.md", name: "result-schemas/config-integrity.md"}
  - {kind: "symbol", path: "loomwright/capabilities.json", name: "CONFIG_INTEGRITY_CHECK"}
requires: []
lanes:
  - "loomwright/scripts/config-integrity.sh"
  - "loomwright/scripts/test-config-integrity.sh"
  - "loomwright/scripts/fixtures/config-integrity/**"
  - "loomwright/docs/cli-floor.json"
  - "loomwright/scripts/run-root.sh"
  - "loomwright/docs/result-schemas/config-integrity.md"
  - "loomwright/docs/RESULT_SCHEMAS.md"
  - "loomwright/capabilities.json"
external_requires:
  - "Claude Code CLI `claude --version` output shape `<N.N.N> (Claude Code)` (observed 2.1.355 on this Mac, 2026-12-24)"
  - "`CLAUDE_CODE_SIMPLE=1` reaches a `--bare` session's Bash tool (from `claude --help`; confirmed live in V3)"

# Subtask 2 — SessionStart marker + advisory (BLOCKED by #1)
provides:
  - {kind: "symbol", path: "loomwright/scripts/session-resume.sh", name: "lw_hooks_live_dir"}
  - {kind: "symbol", path: "loomwright/scripts/session-resume.sh", name: "config-integrity.sh"}
  - {kind: "symbol", path: "loomwright/docs/HOOKS.md", name: "hooks-live"}
  - {kind: "symbol", path: "loomwright/scripts/build-capabilities.sh", name: "hooks-live"}
requires:
  - {from: "1", kind: "symbol", path: "loomwright/scripts/run-root.sh", name: "lw_hooks_live_dir"}
  - {from: "1", kind: "file", path: "loomwright/scripts/config-integrity.sh"}
lanes:
  - "loomwright/scripts/session-resume.sh"
  - "loomwright/scripts/test-session-resume.sh"
  - "loomwright/docs/HOOKS.md"
  - "loomwright/scripts/build-capabilities.sh"
  - "loomwright/capabilities.json"
external_requires:
  - "SessionStart hooks run before the first turn of a `claude -p` session (confirmed live in V3)"

# Subtask 3 — Supervisor INIT call site (BLOCKED by #1)
provides:
  - {kind: "symbol", path: "loomwright/scripts/supervisor-next-step.sh", name: "SUPERVISOR_NEXT_STEP_CONFIG_CHECK_CMD"}
  - {kind: "symbol", path: "loomwright/scripts/supervisor-next-step.sh", name: "config_integrity_"}
  - {kind: "symbol", path: "loomwright/docs/result-schemas/supervisor-result.md", name: "config_integrity_cli_below_min"}
requires:
  - {from: "1", kind: "file", path: "loomwright/scripts/config-integrity.sh"}
lanes:
  - "loomwright/scripts/supervisor-next-step.sh"
  - "loomwright/scripts/test-supervisor-next-step.sh"
  - "loomwright/docs/result-schemas/supervisor-result.md"
  - "loomwright/docs/loop-inventory/supervisor.md"
external_requires: []

# Subtask 4 — /automate PICK step (BLOCKED by #1)
provides:
  - {kind: "symbol", path: "loomwright/scripts/automate-next-step.sh", name: "ns_config_integrity"}
  - {kind: "symbol", path: "loomwright/scripts/automate-next-step.sh", name: "NEXT_STEP_CONFIG_CHECK_CMD"}
  - {kind: "symbol", path: "loomwright/scripts/automate-helpers.d/runfile.sh", name: "config_integrity_refused"}
  - {kind: "symbol", path: "loomwright/scripts/automate-helpers.d/runfile.sh", name: "--config-integrity"}
  - {kind: "file", path: "loomwright/scripts/test-automate-next-step.d/16-config-integrity.sh"}
  - {kind: "symbol", path: "loomwright/skills/automate-loop/run-file.md", name: "config_integrity_refused"}
requires:
  - {from: "1", kind: "file", path: "loomwright/scripts/config-integrity.sh"}
lanes:
  - "loomwright/scripts/automate-next-step.sh"
  - "loomwright/scripts/automate-helpers.d/runfile.sh"
  - "loomwright/scripts/test-automate-next-step.sh"
  - "loomwright/scripts/test-automate-next-step.d/16-config-integrity.sh"
  - "loomwright/docs/result-schemas/automate-run.md"
  - "loomwright/docs/result-schemas/automate-run/sections-status-queue.md"
  - "loomwright/docs/result-schemas/schema-versioning.md"
  - "loomwright/skills/automate-loop/per-item-loop.md"
  - "loomwright/skills/automate-loop/run-file.md"
  - "loomwright/docs/loop-inventory/automate-loop.md"
external_requires: []

# Subtask 5 — docs, release, evidence (BLOCKED by #2, #3, #4)
provides:
  - {kind: "symbol", path: "loomwright/docs/ARCHITECTURE_CONTRACTS.md", name: "cli-floor.json"}
  - {kind: "symbol", path: "loomwright/docs/ARCHITECTURE_CONTRACTS.md", name: "Prompt Token Budgets"}
  - {kind: "file", path: "changelog.d/config-check-core-cli-floor-hooks-loaded.md"}
  - {kind: "file", path: "docs/evidence/config-integrity.md"}
requires:
  - {from: "2", kind: "symbol", path: "loomwright/scripts/session-resume.sh", name: "lw_hooks_live_dir"}
  - {from: "3", kind: "symbol", path: "loomwright/scripts/supervisor-next-step.sh", name: "SUPERVISOR_NEXT_STEP_CONFIG_CHECK_CMD"}
  - {from: "4", kind: "symbol", path: "loomwright/scripts/automate-next-step.sh", name: "ns_config_integrity"}
lanes:
  - "loomwright/docs/ARCHITECTURE_CONTRACTS.md"
  - "loomwright/docs/prompt-token-budgets.json"
  - "loomwright/capabilities.json"
  - "changelog.d/config-check-core-cli-floor-hooks-loaded.md"
  - "docs/evidence/config-integrity.md"
external_requires:
  - "A live `claude -p --plugin-dir` session on the owner's Mac for V3/V4 (running-system validation)"
```

### Contract details each worker implements (from the requirement — the requirement file is the full authority)

- **`check [--project <root>] [--session-id <id>] [--json] [--report]`** prints one `CONFIG_INTEGRITY_CHECK` v1 object (`schema_version: 1`, `status`, `legs: {cli: {floor, actual, status}, hooks_loaded: {status}}`, `items` of `{kind, name, why}`, `advisory` lines) — exit 0 = `match`|`absent`, exit 1 = refuse. Precedence (worst wins): `unreadable` > `cli_below_min` > `hooks_not_loaded` > `drift` > `absent` > `match`. Runs `claude --version` once (5 s, background + poll + kill), nothing else of the CLI, never runs a hook it judges. Missing `jq` ⇒ `unreadable` (printed without jq, exit 1).
- **`cli` leg:** floor from `loomwright/docs/cli-floor.json` (`{schema_version: 1, min_cli: "2.1.319", why: [owner-set mill floor 2026-11-09, scripts/fixtures/onfailure-block-probe.json]}`), resolved relative to the script; inclusive numeric compare of the first `N.N.N` token; hang / non-zero / no token ⇒ `unreadable`; approved `cli` item ≠ actual ⇒ `drift {kind: cli, name: version, why: changed}`; the floor leg runs when the approved file is absent.
- **`hooks_loaded` leg:** marker `$(lw_hooks_live_dir <root>)/<session_id>`; `CLAUDE_CODE_SIMPLE=1` or no marker after one 1 s re-read ⇒ `hooks_not_loaded`; missing/malformed id (`bs_valid_sid` from `guard-backstop.sh`, plus the `[A-Za-z0-9._:-]{1,128}` shape `ns_sid_ok` uses) or no common dir ⇒ `unreadable`.
- **Approved file:** `~/.claude/loomwright/approved-config.json`, mode `0600` (`umask 077` + temp + rename), `schema_version: 1`, global sections + `repos.<repo-key>` (key = `resolve-egress-config.sh`'s `REPO_SLUG`, so a lane clone shares its primary's key); part 1 records only `cli`. `approve [--project <root>]` prints the plan; `--confirm` writes; refuses `config_write_needs_owner_terminal` (exit 1, file unchanged) when `CLAUDECODE` is set or stdin is not a TTY (TTY seam for tests). Repo-relative files under `.supervisor/` / `.agent/` naming an approval print `REPO_REQUESTED_*` and never change a status.
- **Log:** every non-`--report` call appends one `config_integrity_check` JSON line (status, per-leg results, kinds/names/versions/counts — no content) to `<root>/.supervisor/logs/<session_id>.jsonl` only when `<root>/.supervisor/logs/` already exists (fail-SAFE, separate from the decision, never creates `.supervisor/`). `check --report` appends nothing and writes nothing anywhere, so it can never create `.supervisor/`.
- **Marker writer (session-resume.sh):** right after the run-root `cd` and the jq presence check, before the host-mode block and the `case "$SOURCE"`, on every source: read `.session_id`, validate it, `d="$(lw_hooks_live_dir "$PWD")"` (non-repo ⇒ skip), `mkdir -p "$d"` and touch `$d/<sid>`; then `find "$d" -type f -mtime +7 ! -name "<sid>" -delete`. Every step `2>/dev/null`, no exit on failure, no stdout. The once-per-session advisory dedupe is a sibling `…/loomwright/hooks-advised/<sid>` file written only when the advisory line is printed (git dir, pruned the same way).
- **Advisory:** `check --project "$PWD" --session-id <sid> --report` under a 3 s budget, only behind the hook's existing plugin-active gates (startup: a part in `startup_arm_emit`; resume/clear/compact: appended to `SUMMARY` after the `.supervisor/` bail); on a refusing status one line such as "Claude Code 2.1.318 is older than the floor 2.1.319: unattended runs will refuse to start" or "config changed since you approved it: <n> items — run `config-integrity.sh approve` in your terminal".
- **INIT:** unattended (`sn_unattended`) and exit 1 ⇒ `sn_park init failed config_integrity_<status> "<message>"` (message names the first item and the fix); interactive: `cli_below_min` / `unreadable` park, `hooks_not_loaded` / `drift` print one stderr warning + `sn_op_decision INIT config_integrity_<status> "<rationale>"` in the init ops and proceed.
- **PICK:** exit 1 or an empty/unrecognised answer ⇒ the `ns_run_park` above; `--resume` re-enters PICK, which re-runs the check. No override flag, config key or env var skips the check (the command seam is a test-injection point honoured only under `HERMETIC_TEST_ENV=1`).

## Context Pack

### Pack 1
- check: bash loomwright/scripts/test-config-integrity.sh
- loomwright/scripts/run-root.sh:117-122 — `lw_session_run_root`, the neighbour the new `lw_hooks_live_dir` sits beside (header lines 1-40 document each function)
- loomwright/scripts/guard-backstop.sh:229 — `bs_valid_sid`, the session-id shape check to reuse
- loomwright/scripts/session-resume.sh:675-700 — `sr_pr_state`, the background + `kill -0` poll + kill timeout idiom (no `timeout` on macOS)
- loomwright/scripts/resolve-egress-config.sh:99-150 — `REPO_SLUG`, the repo key of `repos.<repo-key>`
- loomwright/scripts/fixtures/onfailure-block-probe.json:1 — the `tool_ran` evidence R5 compares `min_cli` against
- loomwright/docs/RESULT_SCHEMAS.md:14-30 — the index entry form `build-capabilities.sh` parses

### Pack 2
- check: bash loomwright/scripts/test-session-resume.sh
- loomwright/scripts/build-capabilities.sh:306-322 — the `# session-resume.sh —` writes-audit comment and its `w session-resume.sh` rows
- loomwright/scripts/session-resume.sh:155-207 — stdin read, run-root `cd`, jq check, host-mode block: the marker write goes between the jq check and the host-mode block
- loomwright/scripts/session-resume.sh:751-806 — `startup_arm_emit` part list, the `case "$SOURCE"`, and the `.supervisor/` bail the advisory sits behind
- loomwright/scripts/host-mode.sh:160-190 — `lw_state_dir` / the D1 root the marker must NOT use

### Pack 3
- check: bash loomwright/scripts/test-supervisor-next-step.sh
- loomwright/scripts/supervisor-next-step.sh:395-498 — `sn_init`: step 4 bootstrap, step 6 move, step 7 arm, the init ops
- loomwright/scripts/supervisor-next-step.sh:303-316 — `sn_park` and `sn_op_decision`
- loomwright/scripts/supervisor-next-step.sh:500-522 — `sn_guard_arm` seam form and `sn_unattended`
- loomwright/scripts/test-supervisor-next-step.sh:225-240 — the shared case env with the `SUPERVISOR_NEXT_STEP_GUARD_CMD` seam export

### Pack 4
- check: bash loomwright/scripts/test-automate-next-step.sh --part 16-config-integrity
- loomwright/scripts/automate-next-step.sh:170-185 — the STEPS header rows for lane-guard … meta-push
- loomwright/scripts/automate-next-step.sh:1877-1890 — `ns_run_park` (trailing current-set flags)
- loomwright/scripts/automate-next-step.sh:2402-2451 — `ns_held` seam, `ns_hold_guard`, `ns_phase_guard`, `ns_ceiling`, `ns_meta_push`
- loomwright/scripts/automate-next-step.sh:6404-6414 — `ns_dispatch` arms
- loomwright/scripts/automate-helpers.d/runfile.sh:304-308 — `CURRENT_PAUSE_ENUM`
- loomwright/scripts/automate-helpers.d/runfile.sh:368-450 — `current-set` flags and the `--resume-at/--binding` precedent
- loomwright/scripts/test-automate-next-step.sh:290-291 — `TNS_PARTS` / `TNS_GROUPS`
- loomwright/scripts/test-automate-next-step.sh:436-442 — the shared seam exports
- loomwright/scripts/test-automate-next-step.d/17-usage-budget.sh:1-30 — a part's header and self-exec idiom to copy

### Pack 5
- check: bash scripts/ci-local.sh --affected
- loomwright/docs/prompt-token-budgets.json:1-83 — the `skills.automate-loop` entry (budget/measured/note)
- loomwright/docs/ARCHITECTURE_CONTRACTS.md:8-12 — §"Minimum Claude Code CLI version", where the enforcement paragraph goes

## Parallelism Analysis

### Dependency Graph
```
Subtask 1 ──→ Subtask 2 ──┐
Subtask 1 ──→ Subtask 3 ──┼──→ Subtask 5
Subtask 1 ──→ Subtask 4 ──┘
```

### File Overlap Matrix

| Group A | Group B | Overlapping Files | Serialize? |
|---------|---------|-------------------|------------|
| Subtask 2 | Subtask 3 | none | NO |
| Subtask 2 | Subtask 4 | none | NO |
| Subtask 3 | Subtask 4 | none | NO |
| Subtask 1 | Subtask 2/3/4/5 | none (ordered by `requires`) | — |

### Batch Plan
- **Batch 1:** Subtask 1
- **Batch 2:** Subtask 2, Subtask 3, Subtask 4 (parallel)
- **Batch 3:** Subtask 5 (after 2, 3, 4)
- **Recommended workers:** 3
- **Estimated batches:** 3

## Skill References

| Subtask | Skills |
|---------|--------|
| 1 | `skills/unit-testing/SKILL.md`, `skills/error-handling/SKILL.md` |
| 2 | `skills/unit-testing/SKILL.md` |
| 3 | `skills/unit-testing/SKILL.md` |
| 4 | `skills/unit-testing/SKILL.md` |
| 5 | `skills/ci-cd/SKILL.md` |

## Risk Assessment

| Risk | Impact | Mitigation |
|------|--------|------------|
| Feasibility (Phase 2.5): scope is 30 files across two drivers, a hook and nine docs | HIGH | Split context-bound into 5 subtasks with disjoint lanes; batch 2 runs three workers in parallel |
| Feasibility (Phase 2.5): three paths outside Touches (`run-root.sh`, `test-automate-next-step.sh`, `build-capabilities.sh`) | MEDIUM | Recorded in `## Scope widening` as `pending-coordinator` for the wave coordinator's re-gate |
| Adding a mandatory INIT/PICK check parks every existing unattended test case (no marker, no stub `claude`) | HIGH | Command seams (`SUPERVISOR_NEXT_STEP_CONFIG_CHECK_CMD`, `NEXT_STEP_CONFIG_CHECK_CMD`) pointed at a `match` stub in both runners' shared setup; `match`/`absent` writes no new sidecar key or run-file line, so `fixtures/supervisor-golden/` and the automate goldens stay byte-identical. If a golden still changes, regenerate it with the suite's own golden-writer and record the path in the PR |
| The command seam could read as an env var that skips the check, against "no env var can skip it" | MEDIUM | Each seam is honoured only under `HERMETIC_TEST_ENV=1`; a real run always runs `config-integrity.sh`; a case per driver pins that (seam set, `HERMETIC_TEST_ENV` unset ⇒ the real check ran), with a Pin mutations row; output still parsed fail-CLOSED; no override flag/key in v1 |
| Every CLI auto-update parks unattended runs once an approved file pins the version | MEDIUM | The SessionStart advisory warns before a run; the park message names `config-integrity.sh approve` |
| Public plugin: the 2.1.319 floor refuses unattended runs for every user on an older CLI | MEDIUM | Intended; the changelog fragment says so (V2) |
| False `hooks_not_loaded` (marker write fails or is late; unwritable git dir) | MEDIUM | Marker is the hook's first write; the check re-reads once after 1 s; interactive INIT only warns; V3 proves the timing and session-id identity live |
| A marker write that creates `.supervisor/` or the D1 gate root would make every repo read as plugin-active (L25's failed plan, three Plan Review FAILs) | HIGH | Marker path only via `lw_hooks_live_dir` (git common dir); H5 and E3 pin no `.supervisor/`, no D1 root, unchanged `git status --porcelain --ignored`; R6(d2) mutation |
| Tests run inside a Claude session inherit `CLAUDECODE=1` / `CLAUDE_CODE_SIMPLE` and false-pass or false-fail `approve` / hooks-loaded legs | MEDIUM | Every such case scrubs with `env -u CLAUDECODE -u CLAUDE_CODE_SIMPLE` (lesson ef916b74: OFF-path fixtures must scrub the gating flag) |
| Mirror drift across the `pause_reason` copies | MEDIUM | R4's grep leg over every copy in `## Closed enumerations touched`; house rule "restating copy updated in the same change" |
| `automate-loop` skill token budget (86711 / 94249 at base) and its `ARCHITECTURE_CONTRACTS.md` mirror row | LOW | Two short bullets; subtask 5 owns both files and re-baselines the JSON entry and its mirror row together only if `check-token-budget.sh` fails |
| Soft dependency: the H2 sign-in-expiry story would add a PICK step beside this one | LOW | Whichever lands second rebases on `automate-next-step.sh`, `supervisor-next-step.sh` and the `pause_reason` copies |
| Honest limit: a compromised CLI can lie about its version | LOW | Out of scope by the requirement; the check catches old, bare and plugin-less hosts, not a hostile one |

## Configuration
- **Workers:** 3
- **Mode:** parallel
- **Estimated batches:** 3
- **Base Branch:** main
- **Split reason:** context-bound

## Handoff
```
/supervisor job: .supervisor/jobs/pending/2026-12-24-config-check-core-cli-floor-hooks-loaded.md
```

## Outcome
- **Status:** completed
- **Completed:** 2026-12-24T15:12:00Z
- **PR:** https://github.com/vikashruhilgit/loomwright/pull/1313
- **Branch:** feature/config-check-core-cli-floor-hooks-loaded
- **Files changed:** 36
- **Heal loop ran:** true
- **Heal decision:** PASS
- **Heal iterations:** 3
- **Red team advisory:** disabled
- **Until-mergeable dispatched:** false
- **Test guard:** unknown (no_driver_handover)
- **Summary:** Adds config-integrity.sh (Claude Code CLI floor + hooks-loaded check, approved-config drift check) wired into Supervisor INIT, /automate PICK and SessionStart, with tests and evidence. Three review-fix rounds: strict single-document JSON reads (HIGH), a missing SR_SID strict-read test (MEDIUM), and the plain-language CI gate rows (CI finding). V3/V4 live checks are left for the owner.

## Not verified
- **live /loomwright:supervisor INIT park** — subtask 5 V3: a CLAUDE_CODE_SIMPLE=1 session cannot sign in on this Mac without ANTHROPIC_API_KEY (subtask 3)
- **live SessionStart marker write** — subtask 5 V3, same sign-in wall (subtask 2)
- **full ci-local --affected pool after its two fixes** — first run 39/41, both fixed and re-run individually (subtask 4)
- **live /automate PICK** — subtask 5 V4 needs the owner's terminal and the real approved-config.json (subtask 4)
- **V3 and V4 verdict lines in docs/evidence/config-integrity.md** — provides dropped by owner adjudication D; the acceptance criteria were not waived (subtask 5)
