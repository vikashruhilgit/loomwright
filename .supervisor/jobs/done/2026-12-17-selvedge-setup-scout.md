# Supervisor Job: Selvedge setup scout — `/selvedge:setup` learns the app and asks only what it cannot find

## Environment
- **Project:** L22 (lane clone of loomwright)
- **CLAUDE.md:** ✓ Found (fresh)
- **Git:** clean (0 files), branch: main
- **GitHub CLI:** ✓ Authenticated
- **Blockers:** 0 | **Warnings:** 0
- **Source requirement:** .supervisor/requirements/2026-11-23-100810-selvedge-setup-scout-learns-the-app-and-asks-only-what-it-cannot-find.md
- **Base commit:** 569c570114a7c9037af30e32ed58f3dc804ca38d

## Feasibility

| # | Check | Verdict | Detail |
|---|-------|---------|--------|
| 1 | Tech Stack Compatibility | GO | Selvedge is Node >= 18 ESM, standard library only, behind a bash 3.2 entry point (`bin/selvedge`); the scout's fact-gathering needs only `node:fs`, `node:path`, `node:os` and the existing guard modules |
| 2 | Dependency Availability | GO | No new dependency. Both things the requirement depends on are on the base: the snapshot's `requests` list (`lib/snapshot.mjs` header: "`requests` is there only when the prefix holds an action") and the `read_only` / `ready` keys (`CONFIG_KEYS` in `lib/env-config.mjs`) |
| 3 | Architecture Fit | GO | Same shape as `/selvedge:verify`: a command on the main thread, a Bash+Read subagent, and a CLI that does every write. The model never writes a settings file; `validateConfig` stays the one validator |
| 4 | Scope vs Supervisor Capability | CAUTION | 11 files modify + 7 create, roughly 1,700 changed lines: past the `context-bound` bound, so the work is split into two ordered subtasks (CLI first, then adapter + planner + docs + release) |
| 5 | Hard Blockers | CAUTION | (a) The plan needs files outside the requirement's `## Touches` (`lib/setup.mjs`, `lib/setup-scan.mjs`, `lib/snapshot.mjs`, `lib/plan-runs.mjs`, `tests/test-setup-adapter.sh`, the evidence file) — recorded in `## Scope widening`. (b) Validation 2 needs a local run of the sports-management app inside a live Claude Code session; a worker subagent cannot run a slash command or ask a question, so that step may end as "not verified" for the owner (see AC17) |

**Overall Verdict:** CAUTION

## Task
**Goal:** Add `/selvedge:setup`: a command that spawns a Bash+Read scout, backed by a new model-free `selvedge setup` CLI, which finds the settings Selvedge needs from the repo and the running app, asks only what it could not find, and writes `selvedge.json` plus an uncommitted `.selvedge/profile.json` only after the user says yes.

**Problem Statement:**
A developer adding Selvedge to a web app (and coming back to it months later) needs the settings worked out for them, because today they must learn `selvedge.json` to start.
Currently, settings are written by hand or by `selvedge env init`, which asks for a port, a data question and a health path; nothing finds the sign-in check or the app's pages, and nothing notices when the app changes underneath the file (a moved health route, a new sign-in page). This causes stale configs and runs that fail for setup reasons.
Success looks like: on the sample app, `/selvedge:setup` reaches a proposed `selvedge.json` (`origins`, `ready`, `read_only`) with no setting question; a second run after the health path moved proposes exactly that one edit; nothing is written without a yes; and the fixture `.env` secret never appears in any output or written file.

**How it is built (binding for both subtasks):**

- **CLI, new command `selvedge setup <scan|snapshot|answer|propose|apply>`** in `lib/setup.mjs` (command wiring, proposal, apply) and `lib/setup-scan.mjs` (read-only fact gathering). No model runs in it.
  - `selvedge setup scan [--origin <o>] [--session <dir>]` — writes nothing in the repo. Creates (or continues) a session folder outside the repo (`mkdtemp` under the OS temp dir, `selvedge-setup.XXXXXX`), writes `<session>/findings.json` there and prints it. Findings, each with an `evidence` string: the existing `selvedge.json` state (`absent` / `valid` with its normalized values and the file's sha256 / `invalid` with the reason); the port and origin (`detectPort` from `env.mjs`; `--origin` when given); whether the app answers; the ready URL (for a local origin `probeHealthPaths` from `runner/ready.mjs`; for an existing `ready.url`, one GET of that URL first through `getThroughProxy`; for a confirmed remote origin, the same `HEALTH_PATHS` tried with `getThroughProxy` through a guard proxy started with the in-memory config above — `startProxy` from `runner/proxy.mjs` — because `probeHealthPaths` builds a local-only proxy that refuses a remote origin, and a refused path must never be reported as "no health path answers"; an unconfirmed remote origin gets no request and its ready URL goes under `not_checked`); env and config facts (below); past-run suggestions (below); and `not_checked`, the list of what it could not check.
  - `selvedge setup snapshot <url> --session <dir> [--steps <prefix.json>]` — the scout's only view of the app. It calls `runSnapshot` (`lib/snapshot.mjs`) with a config built in memory: the existing `selvedge.json`'s origins when the file is valid, else the one origin from the findings; always `read_only: true`, `allow_remote_mutation: false` and no hooks, with `allow_remote: true` only when the origin is a confirmed remote one, validated by `validateConfig`. So every page goes through the browser guard, and the guard itself refuses every non-GET request. The snapshot budget is counted in `<session>/snapshots.jsonl`. A remote origin is refused unless `<session>/answers.json` (written only by `setup answer`) records the user's confirmation of that exact origin, or the committed `selvedge.json` already lists it with `"allow_remote": true`.
  - `selvedge setup answer <session> <question-id> <value>` — records one answer in `<session>/answers.json`, a JSON object `{"<question-id>": "<value>"}` (the id must be one of the closed question ids below; for `confirm_remote_origin` the value is the exact origin confirmed, or `no`). It is the only writer of that file, and only `commands/setup.md` (the main thread, after asking the user) runs it; the scout prompt forbids it. Honest limit, stated in the README: the scout has a shell, so this is an instruction and a pinned line of its prompt, not a sandbox.
  - `selvedge setup propose <session>` — reads `findings.json`, the scout's `<session>/report.json` when present (pages, sign-in page and marker, API calls seen, proposed hook text; each with evidence) and `<session>/answers.json` when present; writes `<session>/proposal.json`; prints the summary (found, could not check, the proposed `selvedge.json` or the proposed edits, proposed hooks as text, suggestions from past runs, answers given, open questions). Its stdout always ends with `setup: needs_owner (<n> questions)`, where `n` counts every question still open, the final write confirmation included (so `n` is at least 1).
  - `selvedge setup apply <session> --yes` — the only writer. Refused (exit 2, nothing written) without `--yes`, with an open setting question, or when `selvedge.json` changed since the scan (sha256 differs). Otherwise: adds the `.selvedge/` ignore line (`ensureIgnoreLine`, whose own notice keeps its `selvedge env:` prefix in `apply`'s output — accepted, the function is reused unchanged), writes `selvedge.json` (a new file with `openSync(file, 'wx', …)`; an existing file replaced atomically — `writeAtomic`, exported from `plan-runs.mjs` — with only the approved edits, every other key kept as it was), and rebuilds `.selvedge/profile.json` with the same `writeAtomic`.
- **Env and config files:** `setup scan` reads `.env` and `.env.*` files at the repo root and one directory below (never under `node_modules` or `.git`) and top-level `config/*.json`. It emits key names only, plus a host for a key whose NAME ends in `HOST`, `HOSTNAME`, `URL`, `URI`, `ENDPOINT`, `SERVER`, `ADDR` or `ADDRESS`: for a URL value only `new URL(value).hostname` (never userinfo, path or query), for a bare value only its leading host characters; anything else is left out. A host under a key naming a data store (`DB`, `DATABASE`, `PG`, `POSTGRES`, `MYSQL`, `MONGO`, `REDIS`, `RDS`) that is not `localhost`, `127.0.0.1` or `::1` is the stated reason for proposing `read_only: true`. `setup propose` also replaces, in every string of `report.json`, any env-file value of 8 or more characters that is not an emitted host with `REDACTED` (`'[redacted]'`, imported from `comment-render.mjs`, never a second literal) before anything is printed or written.
- **Questions** are decided by `setup propose`, never by the model: a setting with evidence, or one the existing `selvedge.json` already sets and the scan still confirms, is never a question. The closed question ids: `confirm_remote_origin`, `origin` (no port found), `data_disposable` (no data-store host found and no existing `read_only`), `ready` (the app answers but no health path does), `sign_in_check` (a sign-in page was found but no signed-in marker), `write` (the final confirmation). Each is `{id, sentence, found, why, options, suggested}` with `sentence` one plain sentence ending in `?` and `options[0] === suggested`.
- **Split storage (owner decision 2026-11-23):** `selvedge.json` gets only `origins`, `allow_remote` (true only for a confirmed remote origin), `read_only`, `ready` and `auth.signed_in_check`. `.selvedge/profile.json` gets the planner hints: `{schema_version: 1, generated_at, origin, pages: [{path, shows, evidence}], api_calls: [{method, path, after}], sign_in: {page, marker}}`, `shows` one of `list`, `count`, `form`, `detail`, `other`. Hooks are printed as proposed text only and never written.
- **Past runs:** `setup scan` reads `.selvedge/runs.jsonl` (`readRunsLog`) and, for the run ids it names, each run folder's `verdict.json` and `plan.json`, read-only. "Repeated" means seen in 2 or more runs. A run folder that is missing or unreadable is skipped and counted.
- **Adapter:** `commands/setup.md` (main thread: spawns the scout, asks the questions, records each answer with `selvedge setup answer`, shows the summary, asks before writing, runs `apply`) and `agents/scout.md` (tools exactly Bash and Read; works only through `selvedge setup …`; returns its session folder and the open questions in a `SELVEDGE_SETUP_RESULT` block; never asks the user and never runs `setup answer` or `setup apply`).
- **Planner:** `lib/plan-planner.mjs` hands `.selvedge/profile.json` to the planner when the file exists and is a JSON object of at most 64 KiB (a default planner gets it as a block at the end of its prompt, a command planner as the path in the new environment variable `SELVEDGE_PROFILE`); absent or unusable, the planner's prompt is byte-for-byte today's and its environment carries no `SELVEDGE_PROFILE` (a value inherited from the caller's environment is removed, so a planner never reads a path selvedge did not vet).

## Design decisions
- decision: where the scout's fact-gathering, proposal and file writes live (T2 — new modules `selvedge/lib/setup.mjs` and `selvedge/lib/setup-scan.mjs`)
  chosen: a new model-free CLI command `selvedge setup` in two new modules that reuse the existing helpers (`detectPort` and `ensureIgnoreLine` exported from `env.mjs`, `probeHealthPaths` / `getThroughProxy` from `runner/ready.mjs`, `validateConfig` / `loadConfig` from `env-config.mjs`, `readRunsLog` and `writeAtomic` from `plan-runs.mjs`); the scout agent only drives it
  rejected: extend `selvedge env init` in `env.mjs` (already in the repo) — test cost and reversibility: `init`'s contract is "never overwrites" (`openSync(file, 'wx', 0o644)`, pinned by `test-env.sh`), a checkup must edit an existing file, and `env.mjs` (400 lines) would pass the module-layout threshold
  rejected: a prompt-only scout that reads files and writes `selvedge.json` itself (provided by the platform: the agent's Bash) — test cost: Validation 1 needs a model-free test, and the hostnames-only rule could then be checked only by reading a model's output
  evidence: `grep -n "^function detectPort\|^function ensureIgnoreLine" selvedge/lib/env.mjs` → both exist, unexported; `grep -n "export async function probeHealthPaths\|export function getThroughProxy" selvedge/lib/runner/ready.mjs` → both exported; `selvedge/agents/verifier.md`: "Your tools are Bash (to run the `selvedge` CLI) and Read"
  revisit when: `env init` is retired in favour of `setup`, or a second caller needs the scan as a library
  status: confirmed
- decision: which allowlist the scout's snapshots run under before a `selvedge.json` exists (T2 — `selvedge setup snapshot`)
  chosen: an in-memory config, always `read_only: true`, passed to `runSnapshot` through a new optional programmatic parameter (no CLI flag, no environment variable), so plain `selvedge snapshot` is unchanged and the guard enforces GET-only exploration
  rejected: write `selvedge.json` first with `env init`, then snapshot (already in the repo) — fits the stack: no; the requirement says nothing is written without a yes
  rejected: a scratch `selvedge.json` in a temp folder with the snapshot's cwd moved there — test cost and fit: `resolvePlaywright` resolves `playwright` from the config root (`createRequire(path.join(root, 'package.json'))`), so a moved root loses the app's own Playwright
  evidence: `grep -n "loadConfig({ cwd, base })" selvedge/lib/snapshot.mjs` → one call, in `snapshotIn`; `selvedge/lib/snapshot-playwright.mjs`: "root  the target repo root (loadConfig().root)"
  revisit when: `selvedge snapshot` gains a public way to name a config source other than `--base`
  status: confirmed

## Acceptance Criteria

**First run**
- [ ] AC1: Given a repo with no `selvedge.json`, when the user runs `/selvedge:setup`, then the command spawns the `scout` subagent (tools exactly Bash and Read), which runs `selvedge setup scan`, reads the repo for the framework, routes and sign-in page, and, when the app answers, looks at pages only through `selvedge setup snapshot`, so every page it opens goes through the browser guard under a forced `read_only: true` config.
- [ ] AC2: Given the sample app running with a health path, when `selvedge setup scan` and `selvedge setup propose` run, then the findings and proposal name, each with its evidence: the origin and port, the ready URL (the health paths `env init` tries, `HEALTH_PATHS`), and — from the scout's `report.json` — the pages that exist, the sign-in page and a signed-in marker, and the API calls the main actions sent (taken from the snapshot's `requests` list: method and path only).
- [ ] AC3: Given env and config files, when `setup scan` reads them, then its output holds key names and host values only (for `DB_HOST=zqa-rds.example.internal`, the key and that host); no password, token or key value is read into any output or file; and when a data-store host is not local, the proposal sets `read_only: true` and states that host as the reason.
- [ ] AC4: Given the findings, when `setup propose` runs, then only what could not be decided is a question; each question is one plain sentence ending in `?`, names what was found and why it matters, and lists its suggested answer first; the scout returns the questions and never asks; the command asks them on the main thread. Given the sample app with its health path switched on (`/control/health-path`), a fixture `.env` naming a non-local `DB_HOST`, and a stub `report.json` that names the sign-in page and a signed-in marker, the first run's only open question is `write`.
- [ ] AC5: Given a proposal, when the command reaches the write step, then the user has seen one summary (what was found, the proposed `selvedge.json`, the answers given) before anything is written, and nothing is written in the repo before the yes: `setup scan`, `setup snapshot` and `setup propose` leave the repo's files and `.gitignore` byte-identical.
- [ ] AC6: Given a yes, when `selvedge setup apply <session> --yes` runs, then `selvedge.json` holds the safety settings (`origins`, `read_only`, `ready`, and `auth.signed_in_check` when found) and passes `selvedge env check`, and the planner hints (pages, which page shows a list or a count, API calls seen) are in `.selvedge/profile.json`, with `.selvedge/` ignored by `.gitignore`. A new config gets `"read_only": true` unless the user answered that the data is disposable.
- [ ] AC7: Given the scout proposes hooks (`seed`, `reset`, `auth_setup`), when the proposal is shown and applied, then they appear only as text under "Proposed hooks" with the line that approving stays with `selvedge env approve`; the written `selvedge.json`'s `hooks` equals what it was before (absent for a new file).

**Later runs (the checkup)**
- [ ] AC8: Given an existing valid `selvedge.json`, when `/selvedge:setup` runs again, then the proposal shows only the differences as proposed edits with a reason (for example `ready.url: http://localhost:<port>/health → http://localhost:<port>/api/health`), and a setting that still matches is neither listed nor asked about. A second run after only the sample app's health path changed proposes exactly that one edit.
- [ ] AC9: Given `.selvedge/runs.jsonl` and its run folders, when `setup scan` runs, then it turns each repeated pattern into a suggestion that lists the run ids it saw: (a) a frozen plan whose earlier run was PASS and whose later run of the same `plan_sha256` has a criterion with reason `step_failed` → "the app probably changed; make a fresh plan"; (b) `needs_auth` in 2 or more runs → "the sign-in check is probably stale"; (c) `side_effect_not_observable` with a `detail` naming an HTTP status code in 2 or more runs → "use a response read (`wait_response`)".
- [ ] AC10: Given any `setup apply`, then `.selvedge/profile.json` is rebuilt whole (never merged with the old file). Given the file is present, when `selvedge plan` runs the planner, then the default planner's prompt ends with an `## App profile (hints, .selvedge/profile.json)` block holding the file's JSON and a command planner gets its path in `SELVEDGE_PROFILE`; given it is absent (or not a JSON object, or over 64 KiB), the prompt is exactly today's, no `SELVEDGE_PROFILE` reaches the planner (even when the caller's environment had one), and every existing `test-plan.sh` arm passes unchanged.

**Edge and error cases**
- [ ] AC11: Given the app is not running, when `setup scan` and `setup propose` run, then the output says so, the repo-only findings (port, origin, env facts, existing config) are still there, and "Could not check" lists the ready URL, the pages, the sign-in marker and the API calls.
- [ ] AC12: Given a remote origin (`--origin https://…` or the command's argument), when it has not been confirmed, then `setup scan` sends it no request, `setup snapshot` refuses it and launches nothing, and the proposal's first question is `confirm_remote_origin`; once the command has recorded the confirmation with `selvedge setup answer <session> confirm_remote_origin <origin>`, exploration runs under `read_only: true` (only GET, HEAD and OPTIONS reach the app) and the proposal sets `allow_remote: true`, `allow_remote_mutation: false`, `read_only: true`. An origin the committed `selvedge.json` already lists with `"allow_remote": true` counts as confirmed and is not asked about again.
- [ ] AC13: Given a non-interactive run, or the command's question tool missing, then nothing is written and the output ends with the open questions and the line `setup: needs_owner (<n> questions)`; `selvedge setup apply` without `--yes`, or with an open setting question, exits 2 and writes nothing; `selvedge setup answer` with an id outside the closed list exits 2 and records nothing.
- [ ] AC14: Given frozen plans and run folders under `.selvedge/runs/`, when any `selvedge setup` command runs (apply included), then every file under `.selvedge/runs/` and `.selvedge/runs.jsonl` is byte-identical afterwards; the scout prompt forbids editing them and forbids applying any fix itself; suggestions are text only.

**Validation and release**
- [ ] AC15 (Validation 1): `bash selvedge/tests/run.sh` passes with a new `selvedge/tests/test-setup.sh` that, with a stub scout (a fixed script running the scout's command sequence, no model) on the sample app, pins: the proposal holds `origins`, `ready` and `read_only`; the fixture `.env` secret value appears in no command output, nor in `selvedge.json`, `profile.json`, `findings.json` or `proposal.json` (including when the stub's `report.json` deliberately contains it); a second run after the sample app's health path changed proposes exactly that one edit; and a run with no answers ends with `setup: needs_owner`. A second new file, `selvedge/tests/test-setup-adapter.sh`, pins the scout's and the command's text and the planner's profile read (AC1, AC4, AC10).
- [ ] AC16: Selvedge releases on its own as the next minor after the version on the base (`0.14.0` at planning time, so `0.15.0`): `selvedge/.claude-plugin/plugin.json` `version`, the `selvedge` entry's `version` in `.claude-plugin/marketplace.json` and a new top `## <X.Y.Z> — <YYYY-MM-DD>` heading in `selvedge/CHANGELOG.md` change together; no `changelog.d/` fragment; both `description` fields stay as they are; the README documents `/selvedge:setup`, the `setup` commands, `.selvedge/profile.json`, `SELVEDGE_PROFILE` (in both lists that name the variables `plan` sets for its planner) and the honest limits (an agent with shell access can read any file the user can, and could run `setup answer` itself: the hostnames-only rule and the "only the command records answers" rule are instructions plus tests of what the CLI writes and of the prompt's text, not a sandbox).
- [ ] AC17 (Validation 2, running system): `/selvedge:setup` in a fresh checkout of sports-management, run locally, reaches a proposed `selvedge.json` with at most three questions. Then a committed evidence file `selvedge/docs/evidence/setup-scout.md` contains the commands run, the questions asked and the time taken in fenced output under the column-0 line `Verdict: PASS for 2026-11-23-100810-selvedge-setup-scout-learns-the-app-and-asks-only-what-it-cannot-find Validation 2`, and the PR body links to it. A worker that cannot run it (no checkout, the app will not start, or no live session to run the slash command) writes no `Verdict:` line: the file then records what was run instead (the same flow on the sample app through the CLI) and why the real-app run is left to the owner, and the hand-back lists it under "Not verified".

## Scope widening

Paths this brief needs that are not in the source requirement's `## Touches`:
- selvedge/lib/setup.mjs
- selvedge/lib/setup-scan.mjs
- selvedge/lib/snapshot.mjs
- selvedge/lib/plan-runs.mjs
- selvedge/tests/test-setup-adapter.sh
- selvedge/docs/evidence/setup-scout.md
- accepted: LP-SCOPE 2026-12-16

Why each: `lib/setup.mjs` and `lib/setup-scan.mjs` are the new command's homes (Design decisions); `lib/snapshot.mjs` gets the one optional parameter that lets `setup snapshot` pass its read-only config; `lib/plan-runs.mjs` exports its existing `writeAtomic` so `setup apply` does not add another copy of an atomic write; `tests/test-setup-adapter.sh` keeps the prompt and planner pins out of `test-setup.sh`; the evidence file is Validation 2's home. Paths in Touches this plan does not need: `selvedge/skills/SKILLS_INDEX.md` and `selvedge/tests/run.sh` (no new skill; `run.sh` already globs every `test-*.sh`).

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

(Applies here: the release version lives in `plugin.json` and is mirrored only in the marketplace entry and the CHANGELOG heading; the README and the prompts name the health paths, the question ids and the command list by pointing at `HEALTH_PATHS`, `setup propose` and `selvedge --help`, or are updated in the same subtask as the code that owns them.)

## Executable Acceptance
- corpus-task: doc-currency-green
- corpus-task: version-consistent

## File Impact Map

| Group | Files to Modify (lines at base) | Files to Create | Confidence |
|-------|----------------|-----------------|------------|
| setup CLI | `selvedge/bin/selvedge` (175), `selvedge/lib/env.mjs` (400), `selvedge/lib/snapshot.mjs` (558 — the one place a snapshot's config is loaded; about ten lines for an optional injected config, the command itself lives in the new module), `selvedge/lib/plan-runs.mjs` (252) | `selvedge/lib/setup.mjs`, `selvedge/lib/setup-scan.mjs` | HIGH |
| CLI tests | `selvedge/tests/fixtures/app-server.mjs` (608 — the one fixture app every suite and `sample-app` share; one control route and one switchable health route) | `selvedge/tests/test-setup.sh` | HIGH |
| adapter | — | `selvedge/commands/setup.md`, `selvedge/agents/scout.md` | HIGH |
| planner profile | `selvedge/lib/plan-planner.mjs` (179), `selvedge/prompts/planner.md` (277) | `selvedge/tests/test-setup-adapter.sh` | HIGH |
| docs / release | `selvedge/README.md` (1245 — the plugin's single user document; new sections only), `selvedge/CHANGELOG.md` (572 — release history, top-insert only), `selvedge/.claude-plugin/plugin.json` (15), `.claude-plugin/marketplace.json` (137) | `selvedge/docs/evidence/setup-scout.md` | HIGH |

> **Validator-owned surfaces:** `selvedge/tests/run.sh`'s release check (plugin.json version ⇔ CHANGELOG top heading), root `scripts/validate-version.sh` (plugin.json ⇔ marketplace entry), `selvedge/tests/test-adapter.sh`'s description arm (plugin.json description ⇔ marketplace entry, at most 600 characters — neither description is edited), `selvedge/tests/test-plan.sh`'s README arm (the strings it requires stay), `selvedge/tests/test-cli.sh`'s help arms. All files they read are in the map above.

**One home per new responsibility:**
- read-only fact gathering (repo scan, env-file keys and hosts, health probe, past-run patterns) → CREATE `selvedge/lib/setup-scan.mjs`
- the `setup` command (argument parsing, session folder, the guarded snapshot wrapper, questions, proposal and diff, apply) → CREATE `selvedge/lib/setup.mjs`
- port detection and the `.selvedge/` ignore line → reuse `detectPort` and `ensureIgnoreLine` in `selvedge/lib/env.mjs` (exported there; never a second copy)
- health probing → reuse `probeHealthPaths` / `getThroughProxy` in `selvedge/lib/runner/ready.mjs` (no change to that file)
- redaction marker → reuse `REDACTED` exported by `selvedge/lib/comment-render.mjs` (no change to that file)
- the guard proxy for a confirmed remote origin's health probe → reuse `startProxy` exported by `selvedge/lib/runner/proxy.mjs` (no change to that file)
- config validation → reuse `validateConfig` / `loadConfig` in `selvedge/lib/env-config.mjs` (no change to that file; no new `REASONS` value — refusals of `setup` are usage errors, exit 2, in plain words)
- reading `runs.jsonl` → reuse `readRunsLog` in `selvedge/lib/plan-runs.mjs`
- extract `writeAtomic` into `selvedge/lib/plan-runs.mjs`'s exports (the function already lives there, unexported; `auth.mjs`, `env-approvals.mjs`, `verdict.mjs` and `runner/trace-redact.mjs` each carry their own temp-then-rename write and are not touched here) — `setup.mjs` imports it and `prettyJson`, never a new copy
- handing the profile to the planner → `selvedge/lib/plan-planner.mjs` (the one place the planner's prompt and environment are built)
- CLI arms → CREATE `selvedge/tests/test-setup.sh`; prompt pins and the planner-profile arm → CREATE `selvedge/tests/test-setup-adapter.sh`

**Total estimated files:** 11 modify + 7 create

## Touched-file invariants

> Grounded at base `569c570114a7c9037af30e32ed58f3dc804ca38d`. Every worker re-checks the entries for the files in its lanes before hand-back.

- **`selvedge/bin/selvedge`** — keep: bash 3.2 + BSD/GNU userland only (`no jq, no`), `set -uo pipefail`, and the exit-code line (`# Exit codes: 0 ok, 1 an operation failed, 2 usage error or BLOCKED`); reuse: `cmd_node` (`exec node "$BIN_DIR/../lib/$module.mjs" "$@"`) — the new arm is `setup) shift; cmd_node setup "$@" ;;` beside `doctor) shift; cmd_doctor "$@" ;;`, plus one `usage()` entry and the header comment's command list (`# The \`env\`, \`auth\`, \`criteria\`, \`snapshot\`, \`plan\`, \`run\`, \`verdict\`, \`comment\` and \`doctor\``); keep the unknown-command arm (`selvedge: unknown command: %s`); pinned by: `selvedge/tests/test-cli.sh` (`grep -qE '^ +sample-app '`).
- **`selvedge/lib/env.mjs`** — keep: every `env` command's behaviour and output exactly as today (`test-env.sh` pins them through the CLI); `init` never overwrites (`openSync(file, 'wx', 0o644)`, `refusing to overwrite`) and adds the ignore line first (`ensureIgnoreLine(dir);`). The file ends with an unguarded `process.exitCode = await main(process.argv.slice(2));`, so importing it today runs the command: guard that line with `isMain(import.meta.url)` (the idiom every other command module uses, e.g. `if (isMain(import.meta.url)) process.exitCode = await main(process.argv.slice(2));` in `lib/doctor.mjs`) and export `detectPort`, `ensureIgnoreLine` and `validPort`; change nothing else. reuse: `IGNORE_FORMS` (`Object.freeze([IGNORE_LINE, '.selvedge', '/.selvedge/', '/.selvedge'])`) decides whether the line is already there.
- **`selvedge/lib/snapshot.mjs`** — keep: the CLI `selvedge snapshot` reads its allowlist only through `loadConfig({ cwd, base })` (the one call in `snapshotIn`) and its `--run-dir` / `SELVEDGE_RUN_DIR` / `SELVEDGE_BASE` pins (`--run-dir <dir> (or SELVEDGE_RUN_DIR) is required: the snapshot budget is counted per run folder`); the new config source is an optional property of `runSnapshot`'s second argument (`export async function runSnapshot(argv, { cwd = process.cwd(), env = process.env } = {})`), reachable only from code, never from a flag, an environment variable or a file; when it is absent the function behaves exactly as today. keep: every refusal before launch, the budget count and the one `snapshots.jsonl` line per call; no string-literal reason and the shared imports (pinned by `selvedge/tests/test-snapshot.sh`: `import \{[^}]*isOriginAllowed[^}]*\} from './env-config.mjs'`).
- **`selvedge/lib/plan-runs.mjs`** — keep: everything as it is; the only change is the word `export` on `function writeAtomic(file, text) {` (`// Write a file whole or not at all (a temp name in the same folder, then a rename).`); `freezeRun` and the `runs.jsonl` appends are untouched; no string-literal reason (pinned by `test-plan.sh` AC20 over `plan.mjs plan-runs.mjs plan-planner.mjs`) and `readRunsLog` stays the one reader (`test-verdict.sh` pins `import \{[^}]*readRunsLog[^}]*\} from './plan-runs.mjs'`).
- **`selvedge/lib/plan-planner.mjs`** — keep: the planner is chosen by the environment only (`Two planners, chosen by the environment (never by a file in the repo)`) — the profile adds hints, it never chooses a planner, an origin or a tool; `claudeArgv` unchanged (`'--allowedTools', snapshotToolRule(selvedgeBin), validateToolRule(selvedgeBin)]`, pinned by `test-plan.sh` AC18 "its two values, last"); `plannerPrompt` output unchanged when no profile exists (pinned: `a[1].startsWith(md) && a[1].includes("## Input (planner-input.json)")`); no string-literal reason (pinned by `test-plan.sh` AC20 over `plan.mjs plan-runs.mjs plan-planner.mjs`); the profile path is built from `SELVEDGE_DIR` (`plan-runs.mjs`), a missing file is silently absent (no new stderr line: today's output exactly); a file that is over 64 KiB or not a JSON object is treated as absent with one stderr warning, never `planner_failed`; the header comment's list of what a command planner is given, and `childEnv` (`SELVEDGE_PLANNER_USAGE: path.join(runDir, RUN_FILES.plannerUsage),`), gain `SELVEDGE_PROFILE` together; because `childEnv` starts from `...env`, the key is deleted from it whenever the profile is not usable. `planner-input.json` (written by `plan.mjs`) is not changed.
- **`selvedge/prompts/planner.md`** — keep the section headings `## Steps` and `## The rules the lint enforces` (`agents/verifier.md`: "Its \"Steps\" and \"The rules the lint enforces\" sections are the authority") and `## Your input`; the new text is one short section saying the profile block, when present, is hints only: it never adds an origin, and a locator still comes from a snapshot.
- **`selvedge/tests/fixtures/app-server.mjs`** — keep: every existing page and route as it is (the header's page list is the contract other suites read; `anything else 404 text`); no health route answers by default, so `env init` against the sample app prints what it prints today (README quick start, `test-sample-app.sh`); the health route exists only after `/control/health-path?path=<path>` sets it (server state, reset on every server start, like `/control/cart-label`: `Server state, reset on every server start; answers text "ok"`), and the header's page list gains both entries. Copies under `selvedge/eval/tuning/variants/` are not touched.
- **`selvedge/README.md`** — keep: the strings `test-plan.sh`'s README arm requires (`"## \`criteria\` commands", "## \`snapshot\`", "## \`plan\`"`, …) and the reasons table `test-env.sh` syncs with `REASONS` (no row added: no new reason); the `## CLI` block and the "need Node.js >= 18" sentence gain `setup` in the same change as `bin/selvedge`.
- **`selvedge/CHANGELOG.md` / `selvedge/.claude-plugin/plugin.json` / `.claude-plugin/marketplace.json`** — keep: selvedge releases on its own (`never through the repository's \`changelog.d/\` fragments`); `run.sh`'s release check reads the first `## <X.Y.Z> — <YYYY-MM-DD>` heading; `test-adapter.sh` requires the two descriptions equal and at most 600 characters (`marketplace.json's selvedge entry has the same description`) — the description is 580 characters at base, so it is left unchanged.

## Closed enumerations touched

> Sibling grep at base `569c5701`: `grep -rnF 'sample-app' --exclude=CHANGELOG.md --exclude-dir=.supervisor --exclude-dir=.git .` → hits in 26 files (11 of them copies under `selvedge/eval/tuning/variants/`).

- **`setup`** (a new CLI command; sibling: `sample-app`) — must be named in:
  - `selvedge/bin/selvedge` — the `case "${1:-}" in` arm set (`sample-app) shift; cmd_sample_app "$@" ;;`), `usage()` and the header comment's command list — extend.
  - `selvedge/README.md` — the `## CLI` block (`selvedge sample-app [--port N]`) and the sentence `**The \`env\`, \`auth\`, \`criteria\`, \`snapshot\`, \`plan\`, \`run\`, \`verdict\`, \`comment\`, \`doctor\`` — extend.
  - `selvedge/tests/test-cli.sh` — pins three named commands in the help (`grep -qE '^ +doctor '`), not the whole list — no change: the `setup` help pin lives in `test-setup.sh`.
  - `selvedge/tests/test-sample-app.sh`, `selvedge/tests/test-eval-harness.sh`, `selvedge/eval/**`, `selvedge/docs/quick-start-timing.md`, `selvedge/docs/evidence/read-only-and-ready.md`, `docs/evidence/*.md`, `selvedge/tests/fixtures/app-server.mjs` — uses of the `sample-app` command itself — no change: not command lists.
- **`SELVEDGE_PROFILE`** (a new variable `plan` sets for a command planner; sibling: `SELVEDGE_PLANNER_USAGE` — `grep -rnF 'SELVEDGE_PLANNER_USAGE' --exclude=CHANGELOG.md --exclude-dir=.supervisor --exclude-dir=.git .` → hits in 4 files) — must be named in:
  - `selvedge/lib/plan-planner.mjs` — the header comment's list of what a command planner reads and `childEnv` (`SELVEDGE_PLANNER_USAGE: path.join(runDir, RUN_FILES.plannerUsage),`) — extend (set only when the profile is usable).
  - `selvedge/README.md` — the `## Environment variables` bullet (`` `SELVEDGE_CRITERIA`, `SELVEDGE_PLAN_OUT`, `SELVEDGE_BIN`, `SELVEDGE_PLANNER_USAGE` — set by ``) and the plan section's `SELVEDGE_PLANNER` bullet (`` `$SELVEDGE_PLANNER_USAGE`. It comes from your environment, never from a file in the repo. ``) — extend both.
  - `selvedge/tests/fixtures/stub-planner.sh` — `const keys = ["SELVEDGE_RUN_DIR", "SELVEDGE_CRITERIA", "SELVEDGE_PLAN_OUT", "SELVEDGE_BIN", "SELVEDGE_PLANNER_USAGE",` (the variables that stub records) — no change: `test-setup-adapter.sh` uses its own inline planner command that records `SELVEDGE_PROFILE`, so the shared stub and `test-plan.sh`'s AC6 arm stay as they are.
  - `selvedge/tests/test-plan.sh` — its `unset … SELVEDGE_PLANNER_USAGE SELVEDGE_BASE …` list — no change: `SELVEDGE_PROFILE` is only ever set by `plan` for its child, never read from the caller's environment; `test-setup-adapter.sh` unsets it itself before its absent-profile arm.
- **`needs_owner`** (the setup status line) and the question ids — new values in a new list owned by `selvedge/lib/setup.mjs`; no existing closed list names them (`grep -rnF 'needs_owner' selvedge` → 0 hits at base). They are not `REASONS` values, so the README reasons table and `test-env.sh`'s `const want = [` list do not change.

## Pin mutations

| Pin | Mutation (one line, applied to the code the pin protects) |
|-----|-------------------------------------------------------------|
| `selvedge/tests/test-setup.sh` — the help lists `setup` and `selvedge setup` reaches `lib/setup.mjs` | delete `setup) shift; cmd_node setup "$@" ;;` in `selvedge/bin/selvedge` |
| `selvedge/tests/test-setup.sh` — first run on the sample app: the proposal's `origins` is the port from `package.json` | flip `export function detectPort(` → `export function detectPortOff(` in `selvedge/lib/env.mjs` |
| `selvedge/tests/test-setup.sh` — the proposal's `ready.url` is the health path that answered | delete `const found = await probeHealthPaths({ origin });` in `selvedge/lib/setup-scan.mjs` |
| `selvedge/tests/test-setup.sh` — a non-local `DB_HOST` gives `read_only: true` with that host as the reason, and no `data_disposable` question | delete `if (DATA_KEY.test(key) && !isLocalHost(host)) remoteDataHosts.push(` in `selvedge/lib/setup-scan.mjs` |
| `selvedge/tests/test-setup.sh` — the fixture secret is in no output and no written file (URL value: hostname only) | flip `hosts.push({ key, host: new URL(value).hostname });` → `hosts.push({ key, host: value });` in `selvedge/lib/setup-scan.mjs` |
| `selvedge/tests/test-setup.sh` — a `report.json` string holding the fixture secret is written as `[redacted]` | delete `report = redactEnvValues(report, envValues);` in `selvedge/lib/setup.mjs` |
| `selvedge/tests/test-setup.sh` — second run after the health path moved: exactly one edit, `ready.url` | flip `if (!sameValue(current[key], proposed[key])) edits.push(` → `if (true) edits.push(` in `selvedge/lib/setup.mjs` |
| `selvedge/tests/test-setup.sh` — first run on the sample app (health path on, non-local `DB_HOST`, sign-in in the report): the only open question is `write` | delete `if (hasEvidence(key)) continue;` in `selvedge/lib/setup.mjs` |
| `selvedge/tests/test-setup.sh` — an unconfirmed remote origin: `setup scan` sends it no request (a recording server sees none) | delete `if (!isLocalOrigin(origin) && !confirmedRemote(session, origin)) return remoteNotChecked(` in `selvedge/lib/setup-scan.mjs` |
| `selvedge/tests/test-setup.sh` — an unconfirmed remote origin: the proposal's first question is `confirm_remote_origin` | delete `questions.unshift(confirmRemoteQuestion(` in `selvedge/lib/setup.mjs` |
| `selvedge/tests/test-setup.sh` — after `setup answer <session> confirm_remote_origin <origin>` the proposal sets `allow_remote: true`, `allow_remote_mutation: false`, `read_only: true` | flip `allow_remote: !isLocalOrigin(origin),` → `allow_remote: false,` in `selvedge/lib/setup.mjs` |
| `selvedge/tests/test-setup.sh` — an origin the existing `selvedge.json` lists with `allow_remote: true` is not asked about again | delete `if (listedRemote(current, origin)) return true;` in `selvedge/lib/setup.mjs` |
| `selvedge/tests/test-setup.sh` — `setup apply --yes` refuses (exit 2, nothing written) when `selvedge.json` changed since the scan | delete `if (sha256Of(configFile) !== findings.config.sha256) throw new UsageError(` in `selvedge/lib/setup.mjs` |
| `selvedge/tests/test-setup.sh` — after apply, `.gitignore` ignores `.selvedge/` | delete `ensureIgnoreLine(root);` in `selvedge/lib/setup.mjs` |
| `selvedge/tests/test-setup.sh` — after apply, `selvedge env check` passes on the written file | flip `schema_version: 1, // the file apply writes` → `schema_version: 2, // the file apply writes` in `selvedge/lib/setup.mjs` |
| `selvedge/tests/test-setup.sh` — a setting that still matches is not a question on the second run | delete `if (stillMatches(key)) continue;` in `selvedge/lib/setup.mjs` |
| `selvedge/tests/test-setup.sh` — `setup propose` with no answers ends with `setup: needs_owner (<n> questions)` | delete `setup: needs_owner (${open.length} questions)` in `selvedge/lib/setup.mjs` |
| `selvedge/tests/test-setup.sh` — every question: one sentence ending in `?`, suggested answer first | flip `options: [suggested, ...others]` → `options: [...others, suggested]` in `selvedge/lib/setup.mjs` |
| `selvedge/tests/test-setup.sh` — `setup apply` without `--yes` exits 2 and writes nothing | delete `if (flags.yes !== true) throw new UsageError(` in `selvedge/lib/setup.mjs` |
| `selvedge/tests/test-setup.sh` — `setup apply --yes` with an open setting question exits 2 and writes nothing | delete `if (openSettings.length) throw new UsageError(` in `selvedge/lib/setup.mjs` |
| `selvedge/tests/test-setup.sh` — scan, snapshot and propose leave the repo byte-identical (no `selvedge.json`, no `.gitignore` change) | flip `mkdtempSync(path.join(os.tmpdir(), 'selvedge-setup.'))` → `mkdtempSync(path.join(root, 'selvedge-setup.'))` in `selvedge/lib/setup.mjs` |
| `selvedge/tests/test-setup.sh` — apply: proposed hooks are text only; the written `hooks` equals the old one | flip `hooks: current.hooks,` → `hooks: report.hooks_proposed,` in `selvedge/lib/setup.mjs` |
| `selvedge/tests/test-setup.sh` — apply rebuilds `profile.json` whole (a stale key in the old file is gone) | flip `writeAtomic(profileFile, prettyJson(profile));` → `writeAtomic(profileFile, prettyJson({ ...oldProfile, ...profile }));` in `selvedge/lib/setup.mjs` |
| `selvedge/tests/test-setup.sh` — `setup snapshot` runs under `read_only: true` whatever the working tree says | flip `read_only: true, // the scout never changes the app` → `read_only: false, // the scout never changes the app` in `selvedge/lib/setup.mjs` |
| `selvedge/tests/test-setup.sh` — an unconfirmed remote origin: `setup snapshot` refuses and launches nothing | delete `if (!isLocalOrigin(origin) && !confirmedRemote(session, origin)) throw new UsageError(` in `selvedge/lib/setup.mjs` |
| `selvedge/tests/test-setup.sh` — plain `selvedge snapshot` still reads the working-tree `selvedge.json` (no injected config) | flip `injected ?? loadConfig({ cwd, base })` → `injected` in `selvedge/lib/snapshot.mjs` |
| `selvedge/tests/test-setup.sh` — app not running: "Could not check" lists the ready URL, pages, sign-in marker and API calls | delete `notChecked.push('ready URL', 'pages', 'sign-in marker', 'API calls');` in `selvedge/lib/setup-scan.mjs` |
| `selvedge/tests/test-setup.sh` — past runs: `needs_auth` in two runs gives the sign-in suggestion with both run ids | flip `REPEAT_MIN = 2` → `REPEAT_MIN = 99` in `selvedge/lib/setup-scan.mjs` |
| `selvedge/tests/test-setup.sh` — past runs: PASS then `step_failed` on the same `plan_sha256` gives the fresh-plan suggestion | delete `suggestions.push(freshPlanSuggestion(` in `selvedge/lib/setup-scan.mjs` |
| `selvedge/tests/test-setup.sh` — past runs: `side_effect_not_observable` naming a status code twice gives the response-read suggestion | delete `suggestions.push(responseReadSuggestion(` in `selvedge/lib/setup-scan.mjs` |
| `selvedge/tests/test-setup.sh` — every file under `.selvedge/runs/` and `runs.jsonl` is byte-identical after scan, propose and apply | flip `writeAtomic(profileFile, prettyJson(profile));` → `writeAtomic(runsLogPath(root), prettyJson(profile));` in `selvedge/lib/setup.mjs` |
| `selvedge/tests/test-setup.sh` — the health route answers only after `/control/health-path` sets it | flip `if (healthPath !== null && url.pathname === healthPath)` → `if (url.pathname === '/health')` in `selvedge/tests/fixtures/app-server.mjs` |
| `selvedge/tests/test-setup-adapter.sh` — `scout.md` tools are exactly Bash and Read | flip `tools: Bash, Read` → `tools: Bash, Read, Write` in `selvedge/agents/scout.md` |
| `selvedge/tests/test-setup-adapter.sh` — `scout.md` is within its `token_budget` (bytes / 4) | flip `token_budget: 2000` → `token_budget: 1` in `selvedge/agents/scout.md` (the scout declares `token_budget: 2000`; a worker declaring another number updates this row) |
| `selvedge/tests/test-setup-adapter.sh` — the scout's `## Workflow` runs `setup scan`, `setup snapshot`, `setup propose` in that order and never `setup apply` | flip `selvedge setup propose <session>` → `selvedge setup apply <session>` in `selvedge/agents/scout.md` (the Workflow step is the only line of the prompt that holds this exact text) |
| `selvedge/tests/test-setup-adapter.sh` — the scout never reads an env file itself and never asks the user | delete `Never read, cat or print an env file` in `selvedge/agents/scout.md` |
| `selvedge/tests/test-setup-adapter.sh` — the scout never records an answer or applies: a Never line names `setup answer` and `setup apply` | delete `Never run selvedge setup answer or selvedge setup apply` in `selvedge/agents/scout.md` |
| `selvedge/tests/test-setup.sh` — `setup answer` with an id outside the closed list exits 2 and records nothing | delete `if (!QUESTION_IDS.includes(id)) throw new UsageError(` in `selvedge/lib/setup.mjs` |
| `selvedge/tests/test-setup-adapter.sh` — `commands/setup.md` spawns `subagent_type: "selvedge:scout"` | flip `subagent_type: "selvedge:scout"` → `subagent_type: "selvedge:verifier"` in `selvedge/commands/setup.md` |
| `selvedge/tests/test-setup-adapter.sh` — an "Ask before writing" step comes before the only `selvedge setup apply <session> --yes` | delete `- Ask before writing: ` in `selvedge/commands/setup.md` |
| `selvedge/tests/test-setup-adapter.sh` — the command's can't-ask branch prints the open questions and never runs `apply` | delete `no way to ask (a non-interactive session, or no question tool)` in `selvedge/commands/setup.md` |
| `selvedge/tests/test-setup-adapter.sh` — profile present: the claude prompt ends with the `## App profile` block; a command planner gets `SELVEDGE_PROFILE` | delete `if (profile !== null) childEnv.SELVEDGE_PROFILE = profile.file;` in `selvedge/lib/plan-planner.mjs` |
| `selvedge/tests/test-setup-adapter.sh` — profile absent: the prompt and the planner's environment are today's | flip `profile === null ? prompt : ` → `profile !== null ? prompt : ` in `selvedge/lib/plan-planner.mjs` |
| `selvedge/tests/test-setup-adapter.sh` — profile absent and `SELVEDGE_PROFILE` set by the caller: the planner gets no `SELVEDGE_PROFILE` | delete `delete childEnv.SELVEDGE_PROFILE;` in `selvedge/lib/plan-planner.mjs` |
| `selvedge/tests/test-setup-adapter.sh` — a profile over 64 KiB or not a JSON object is treated as absent | flip `PROFILE_MAX_BYTES = 64 * 1024` → `PROFILE_MAX_BYTES = 64 * 1024 * 1024` in `selvedge/lib/plan-planner.mjs` |

(Literal names in mutations are the names the worker is asked to use; a worker choosing a different literal updates the row in its hand-back.)

## Subtask Structure

| # | Title | Acceptance Criteria Subset | Est. Files (modify/create) | Skills | Status |
|---|-------|---------------------------|---------------------------|--------|--------|
| 1 | The `selvedge setup` CLI: scan, guarded snapshot, propose, apply, and its tests | AC2, AC3, AC5, AC6, AC7, AC8, AC9, AC11, AC12, AC13 (CLI half), AC14 (CLI half), AC15 (`test-setup.sh`), the CLI half of AC4 (question shape) and of AC10 (profile written whole) | 5 modify, 3 create | `skills/unit-testing/SKILL.md`, `skills/error-handling/SKILL.md` | LAUNCHABLE |
| 2 | The `/selvedge:setup` command, the scout agent, the planner's profile read, docs, evidence and the release | AC1, AC4 (who asks), AC10 (planner half), AC13 (command half), AC14 (prompt half), AC15 (`test-setup-adapter.sh`), AC16, AC17 | 6 modify, 4 create | `skills/unit-testing/SKILL.md` | BLOCKED (by #1) |

### Subtask Contracts

```yaml
# Subtask 1
provides:
  - {kind: "file", path: "selvedge/lib/setup.mjs"}
  - {kind: "file", path: "selvedge/lib/setup-scan.mjs"}
  - {kind: "symbol", path: "selvedge/lib/setup.mjs", name: "needs_owner"}
  - {kind: "symbol", path: "selvedge/lib/setup.mjs", name: "confirm_remote_origin"}
  - {kind: "symbol", path: "selvedge/lib/setup.mjs", name: "profile.json"}
  - {kind: "symbol", path: "selvedge/lib/setup-scan.mjs", name: "probeHealthPaths"}
  - {kind: "symbol", path: "selvedge/lib/env.mjs", name: "export function detectPort"}
  - {kind: "symbol", path: "selvedge/lib/env.mjs", name: "export function ensureIgnoreLine"}
  - {kind: "symbol", path: "selvedge/lib/plan-runs.mjs", name: "export function writeAtomic"}
  - {kind: "symbol", path: "selvedge/bin/selvedge", name: "cmd_node setup"}
  - {kind: "symbol", path: "selvedge/tests/fixtures/app-server.mjs", name: "/control/health-path"}
  - {kind: "file", path: "selvedge/tests/test-setup.sh"}
requires: []
lanes:
  - "selvedge/lib/setup.mjs"
  - "selvedge/lib/setup-scan.mjs"
  - "selvedge/lib/env.mjs"
  - "selvedge/lib/snapshot.mjs"
  - "selvedge/lib/plan-runs.mjs"
  - "selvedge/bin/selvedge"
  - "selvedge/tests/fixtures/app-server.mjs"
  - "selvedge/tests/test-setup.sh"
external_requires:
  - "Node.js >= 18"
  - "the suite's pinned Playwright + Chromium cache for the browser arm (skipped locally when absent; required under CI)"

# Subtask 2
provides:
  - {kind: "file", path: "selvedge/commands/setup.md"}
  - {kind: "file", path: "selvedge/agents/scout.md"}
  - {kind: "symbol", path: "selvedge/agents/scout.md", name: "SELVEDGE_SETUP_RESULT"}
  - {kind: "symbol", path: "selvedge/commands/setup.md", name: "selvedge:scout"}
  - {kind: "symbol", path: "selvedge/lib/plan-planner.mjs", name: "SELVEDGE_PROFILE"}
  - {kind: "symbol", path: "selvedge/prompts/planner.md", name: "profile.json"}
  - {kind: "file", path: "selvedge/tests/test-setup-adapter.sh"}
  - {kind: "file", path: "selvedge/docs/evidence/setup-scout.md"}
  - {kind: "symbol", path: "selvedge/README.md", name: "/selvedge:setup"}
  - {kind: "symbol", path: "selvedge/CHANGELOG.md", name: "/selvedge:setup"}
requires:
  - {from: "1", kind: "file", path: "selvedge/lib/setup.mjs"}
  - {from: "1", kind: "symbol", path: "selvedge/lib/setup.mjs", name: "needs_owner"}
  - {from: "1", kind: "symbol", path: "selvedge/bin/selvedge", name: "cmd_node setup"}
lanes:
  - "selvedge/commands/setup.md"
  - "selvedge/agents/scout.md"
  - "selvedge/lib/plan-planner.mjs"
  - "selvedge/prompts/planner.md"
  - "selvedge/tests/test-setup-adapter.sh"
  - "selvedge/README.md"
  - "selvedge/CHANGELOG.md"
  - "selvedge/docs/evidence/setup-scout.md"
  - "selvedge/.claude-plugin/plugin.json"
  - ".claude-plugin/marketplace.json"
external_requires:
  - "Node.js >= 18"
  - "a local checkout and a running instance of the sports-management app, and a live Claude Code session, for Validation 2 (AC17) — left to the owner when unavailable"
```

## Context Pack

### Pack 1
- check: bash selvedge/tests/run.sh
- selvedge/lib/env.mjs:132-153 — `validPort` and `detectPort`: the port finder to export and reuse
- selvedge/lib/env.mjs:156-178 — `IGNORE_FORMS` and `ensureIgnoreLine`: the ignore line `apply` adds
- selvedge/lib/env.mjs:191-283 — `cmdInit`: the file shape a new `selvedge.json` takes, and the `wx` write
- selvedge/lib/env.mjs:365-400 — `main` and the unguarded last line that must get the `isMain` guard
- selvedge/lib/env-config.mjs:165-171 — `isMain`, the guard idiom
- selvedge/lib/env-config.mjs:353-393 — `validateConfig`, the one validator the proposal passes through
- selvedge/lib/env-config.mjs:426-461 — `loadConfig` and what it returns (`config, raw, root, source`)
- selvedge/lib/runner/ready.mjs:39-41 — `HEALTH_PATHS`
- selvedge/lib/runner/ready.mjs:93-100 — `getThroughProxy`, the guarded GET for an existing `ready.url`
- selvedge/lib/runner/ready.mjs:218-236 — `probeHealthPaths`
- selvedge/lib/snapshot.mjs:320-392 — `runSnapshot`: flags, run folder, the one `snapshots.jsonl` line
- selvedge/lib/snapshot.mjs:394-412 — `snapshotIn`: the one `loadConfig` call the injected config replaces
- selvedge/lib/plan-runs.mjs:55-66 — `prettyJson` and `writeAtomic` (export `writeAtomic`; change nothing else)
- selvedge/lib/plan-runs.mjs:100-121 — `readRunsLog`
- selvedge/lib/runner/run.mjs:65-70 — the `event: "run"` line's keys
- selvedge/lib/verdict.mjs:180-197 — a criterion's `verdict` and `reason` in `verdict.json`
- selvedge/lib/plan-validate.mjs:300 — `side_effect_not_observable` needs a `detail`
- selvedge/bin/selvedge:93-102 — `cmd_node`
- selvedge/bin/selvedge:159-175 — the command `case`
- selvedge/tests/fixtures/app-server.mjs:1-75 — the page list contract
- selvedge/tests/fixtures/app-server.mjs:367-440 — the route `switch`, with `/control/cart-label` as the model for a control route
- selvedge/tests/lib/run-helpers.sh:30-38 — `rh_start_app`: how a suite starts the fixture app
- selvedge/tests/fixtures/stub-planner.sh:1-25 — a stub that stands in for a model, the pattern for the stub scout

### Pack 2
- check: bash selvedge/tests/run.sh
- selvedge/agents/verifier.md:1-96 — the agent file to mirror: frontmatter, input, workflow, Never list, result block
- selvedge/commands/verify.md:1-50 — the command file to mirror: resolve, spawn, report, ask before acting
- selvedge/tests/test-adapter.sh:47-106 — `fm()`, the tools / `token_budget` arms and `workflow_cmds`, the pin patterns to copy
- selvedge/lib/plan-planner.mjs:64-66 — `plannerPrompt`
- selvedge/lib/plan-planner.mjs:125-150 — `runClaudePlanner`, where the prompt is built
- selvedge/lib/plan-planner.mjs:156-179 — `runPlanner`: `childEnv`, where `SELVEDGE_PROFILE` is set
- selvedge/prompts/planner.md:8-31 — `## Your input`, beside which the profile section goes
- selvedge/tests/test-plan.sh:308-320 — the AC18 arms that pin the prompt and `--allowedTools`
- selvedge/README.md:250-283 — `## CLI`
- selvedge/README.md:364-405 — `## env commands`, the style for the `setup` commands section
- selvedge/README.md:922-959 — the `/selvedge:verify` adapter section, the style for the `/selvedge:setup` section
- selvedge/README.md:1217-1227 — `## Releasing`
- selvedge/CHANGELOG.md:1-12 — the release heading format
- selvedge/docs/evidence/read-only-and-ready.md:1-20 — an evidence file with a `Verdict:` line

## Parallelism Analysis

### Dependency Graph
```
Subtask 1 ──→ Subtask 2
```

### File Overlap Matrix

| Group A | Group B | Overlapping Files | Serialize? |
|---------|---------|-------------------|------------|
| Subtask 1 | Subtask 2 | none | YES (Subtask 2 requires Subtask 1's CLI) |

### Batch Plan
- **Batch 1:** Subtask 1
- **Batch 2:** Subtask 2 (after Subtask 1)
- **Recommended workers:** 1
- **Estimated batches:** 2

## Skill References

| Subtask | Skills |
|---------|--------|
| 1 | `skills/unit-testing/SKILL.md`, `skills/error-handling/SKILL.md` |
| 2 | `skills/unit-testing/SKILL.md` |

## Risk Assessment

| Risk | Impact | Mitigation |
|------|--------|------------|
| Feasibility (Phase 2.5): about 18 files and 1,700 changed lines | HIGH | Split into two ordered subtasks with disjoint lanes (`Split reason: context-bound`); each has its own check command in the Context Pack. Subtask 1 is the larger one: a worker that must checkpoint cuts it at scan + past-run suggestions (`setup-scan.mjs`) before propose and apply (`setup.mjs`) |
| Feasibility (Phase 2.5): files outside the requirement's Touches | MEDIUM | Listed in `## Scope widening` (pending coordinator); all are under `selvedge/` |
| Feasibility (Phase 2.5): Validation 2 needs the sports-management app running locally and a live `/selvedge:setup` session, which a worker subagent cannot provide | MEDIUM | AC17 forbids a `Verdict:` line unless the real-app run happened; otherwise the evidence file records the sample-app CLI run and the step is handed to the owner under "Not verified". That app's env names a shared database host, so any local run there stays GET-only (`read_only: true`) |
| The scout reads an env value by mistake | HIGH | The model never opens env files: `setup scan` is the only reader and emits key names and hosts only; `setup propose` redacts any env value found in `report.json`; `test-setup.sh` scans every output and written file for the fixture secret. Honest limit stays in the README: an agent with a shell can read any file the user can |
| A PR-controlled repo steers the proposal (package.json, env files, route files) | MEDIUM | Nothing is written without the user's yes on a shown summary; `selvedge.json` is read from the base branch at run time (`--base`); profile hints never add an origin (the plan lint still checks every origin against the config); remote origins need an explicit confirmation |
| The scout records a user's answer itself (it has a shell), for example confirming a remote origin | MEDIUM | Only `setup answer` writes `answers.json`, the scout's prompt forbids it (a pinned Never line), the command asks the user and shows the answers in the summary before the write question, and exploration stays GET-only under the forced `read_only` config whatever was recorded; the README states the limit |
| Questions creep back in | MEDIUM | Questions come from a closed id list decided in `setup propose`; `test-setup.sh` pins that the sample app's first run has only the `write` question and that a matching setting is not asked again |
| Exporting from `env.mjs` changes `selvedge env` behaviour (the new `isMain` guard) | MEDIUM | The guard is the idiom every other command module uses; `test-env.sh` runs every `env` command through the CLI and must pass unchanged |
| The injected snapshot config becomes a way around the allowlist | MEDIUM | It is a function parameter only (no flag, no environment variable, no file); `setup snapshot` builds it through `validateConfig` and forces `read_only: true`; a pin checks plain `selvedge snapshot` still reads the working tree |
| Under forced `read_only`, a click that sends a POST is refused, so the scout sees the call's method and path but not its real reply | LOW | The profile records only method and path (`api_calls`); the README says so |
| Another lane in this `--parallel` wave also releases selvedge and both claim the same version | MEDIUM | AC16 names the version relative to the base; the coordinator checks at wave-build that no other lane touches `selvedge/.claude-plugin/plugin.json`, and renumbers one release then |
| `/selvedge:verify`'s verifier writes plans without `selvedge plan`, so it does not get the profile | LOW | Out of scope here (`agents/verifier.md` is outside Touches and budget-pinned); `prompts/planner.md` documents the profile so a follow-up can point the verifier at it |
| The browser arm of `test-setup.sh` is skipped locally when the Playwright cache is absent | LOW | CI's `static` job runs `selvedge/tests/run.sh` with the download required; check the PR's CI result |

## Configuration
- **Workers:** 1
- **Mode:** sequential
- **Estimated batches:** 2
- **Base Branch:** main
- **Split reason:** context-bound

## Handoff
```
/supervisor job: .supervisor/jobs/pending/2026-12-17-selvedge-setup-scout.md
```

## Outcome
- **Status:** completed_with_escalation
- **Completed:** 2026-12-17T05:29:30Z
- **PR:** https://github.com/vikashruhilgit/loomwright/pull/1222
- **Branch:** feature/selvedge-setup-scout
- **Files changed:** 18
- **Heal loop ran:** true
- **Heal decision:** ESCALATED
- **Heal iterations:** 3
- **Heal reason:** max_iterations_reached
- **Heal remaining issues:** 2
- **Red team advisory:** disabled
- **Until-mergeable dispatched:** false
- **Test guard:** armed
- **Summary:** Added `/selvedge:setup` (command + Bash/Read scout), the model-free `selvedge setup scan|snapshot|answer|propose|apply` CLI, the planner's `.selvedge/profile.json` read and the selvedge 0.15.0 release. Phase 4.5 ran 3 fix iterations (14 findings fixed: secret-redaction forms, guard refusals read as app answers, answers not remembered, a jdbc: password leak the second fix introduced, a red required CI lint). The final-fix verification review returned PASS with no HIGH/BLOCKING finding, but two MEDIUM findings at the fix floor are left for a human (final_fix_verify: failed): a hand-edited transcript line in the evidence file that the file does not disclose, and white space inside a URL value fusing following text into an emitted host. Ground truth 2/2 pass; all 45 pin mutations held; rules_check: none; rules_audit: clean; house_rules: followed 2 / violated 0 / conflicts_with_requirement 0 / not_applicable 0; risk_classification: high_risk true.

## Not verified
- **/selvedge:setup command and scout agent driving this CLI** — subtask 2 writes them; only the stub scout ran here (subtask 1)
- **a reachable confirmed remote origin through the CLI** — no remote host in a hermetic test; covered through the scan module with an injected lookup and dial, and by the guard refusing a private address (subtask 1)
- **/selvedge:setup in a live Claude Code session (command, scout subagent, question tool)** — a worker subagent cannot run a slash command or ask a question; only the CLI flow the two prompts prescribe was run, by hand, on the sample app (subtask 2)
- **AC17 Validation 2 on sports-management** — needs a live session and the real app started locally with its own env files and data stores, which is the owner's call; the evidence file carries no Verdict line (subtask 2)
- **the scout driven by a model** — only the prompt's text is pinned; whether a model follows the Workflow and Never list was not observed (subtask 2)
- **the default planner (real claude -p) reading the App profile block** — exercised with the PATH-stub claude only; no model call was made (subtask 2)
- **setup snapshot against a confirmed remote origin from the command flow** — no remote app was contacted (subtask 2)
