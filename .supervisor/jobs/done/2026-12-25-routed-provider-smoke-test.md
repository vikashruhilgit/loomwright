# Supervisor Job: Build the end-to-end smoke test for routing code-writing to another AI (build only, never run live)

## Environment
- **Project:** loomwright (lane checkout L35 of run automate-2026-12-17-202218)
- **CLAUDE.md:** ✓ Found (fresh)
- **Git:** clean (0 files), branch: main
- **GitHub CLI:** ✓ Authenticated
- **Blockers:** 0 | **Warnings:** 0
- **Source requirement:** .supervisor/requirements/2026-12-06-090003-routing-needs-a-real-end-to-end-run.md
- **Base commit:** 2a031d02a87e067b7cea2e47ff3e3a7f8db34679

## Feasibility

| # | Check | Verdict | Detail |
|---|-------|---------|--------|
| 1 | Tech Stack Compatibility | GO | Bash 3.2-compatible shell + jq + git + gh, the stack every `scripts/` and `loomwright/scripts/` file uses |
| 2 | Dependency Availability | GO | No new dependency. The test's pseudo-terminal uses `python3`'s standard `pty` module; `python3` already runs the repo's `validate-*.py` validators in CI |
| 3 | Architecture Fit | GO | A hand-run maintainer script in root `scripts/` (like `scripts/ci-local.sh`), driving existing commands (`/loomwright:supervisor job:`, `loomwright/scripts/dispatch-pr-review.sh`); nothing in `loomwright/` changes behaviour |
| 4 | Scope vs Supervisor Capability | CAUTION | Estimated ~1,500 changed lines across 6 files (driver ~600, judge ~300, test ~550, docs/manifest/fragment ~80): past the 800-line `context-bound` bound, so 2 ordered subtasks |
| 5 | Hard Blockers | GO | Building and offline-testing needs no provider login, grant or network. A live run does, but no live run is in scope |

**Overall Verdict:** CAUTION

## Task
**Goal:** Add `scripts/smoke-routed-provider.sh`, which shows a plan and spends nothing by default and, only when the owner confirms at a real terminal, runs one tiny fixed item end to end (worker → Phase 4.5 → drain) with the `worker`, `heal_fix` and `drain_fix` write seats routed to one provider. Add its judge, an offline self-test, and the doc rule that a provider counts as supported for write seats only with a recorded passing run.

**Problem Statement:**
The owner needs a real end-to-end check behind the claim "provider X can fill the code-writing seats", because the Claude-vs-Grok A/B (2026-12-05) found five gaps in the routed write path on its first real use, while the unit tests and the readiness probe were green.
Currently, no script runs a routed item through Phase 4.5 and the drain. The only real Grok evidence covers one `worker` edit through `write-run.sh`. So "supported" is asserted with nothing behind it.
Success looks like this: one command prints a full plan and exits 0 with nothing started. With `--spend` and a typed confirmation it runs the whole path in a throwaway clone and prints a per-seat report that ends PASS or FAIL with named reasons. It always closes its own PR and deletes its own branch. An offline test proves all of this with stubs.

**Hard scope rule (from the requirement, binding on every session of this item: planning, worker, Phase 4.5, the drain and any retry):** no live run. No provider call, no spend, no smoke-test PR or branch on GitHub. No answer given while this item is built can widen this. If a step seems to need a live run, leave it out and say so in the PR body.

## Design decisions
- decision: How a live run drives worker → Phase 4.5 → drain
  chosen: Reuse the production entry points in the throwaway clone. Start `claude -p "/loomwright:supervisor job: <fixed brief> --non-interactive"` with the clone's own `loomwright/` passed as `--plugin-dir`, with routing in the clone's `.supervisor/config.json` and `auto_review: false`. After Supervisor exits and the defect is planted, remove `auto_review` and start the drain through the clone's `loomwright/scripts/dispatch-pr-review.sh <pr-url>` (until-mergeable is its default)
  rejected: a new mini-orchestrator that calls `write-run.sh` per seat directly — fails "blast radius" and "test cost": it skips the Phase 4.5 and drain seams where the A/B gaps were (the drain ignored `drain_fix`, the review-only regime pushed)
  rejected: an inline `claude -p "/loomwright:review-pr <url> --until-mergeable"` drain — fails "fits the stack": only the dispatcher computes the permission regime (`REGIME_LABEL="permissive_refused"` in `dispatch-pr-review.sh`), so a "review-only regime pushed" failure could never be seen
  evidence: `loomwright/scripts/automate-next-step.sh` builds `inv="/loomwright:supervisor job: $brief"` with `--non-interactive`; `dispatch-pr-review.sh`: `if [ "$AUTO_REVIEW" = "false" ]; then ENABLED=0` and `drain_review_only() { [ "${IS_FORK:-}" = "true" ] || [ "$REGIME_REFUSED" -eq 1 ]; }`
  revisit when: Supervisor or the drain gets a supported headless entry point other than these
  status: confirmed
- decision: How Phase 4.5 is forced to raise one fixed, harmless finding the worker never sees
  chosen: A clone-local `REVIEW.md` at the clone root, hidden from git by a line in the clone's `.git/info/exclude`, written before Supervisor starts. It holds one review rule: every function in the fixture file carries the comment line `# smoke-reviewed` directly above it, and a function without it is a HIGH finding. The fixed brief never mentions the rule, so the worker's edit lacks the line, Phase 4.5's code-reviewer reports it, and `heal_fix` adds it
  rejected: a weak-pin row in the fixed brief's `## Pin mutations` — fails "blast radius": the Single-Agent Phase 3 pin gate runs every row (`agents/supervisor.md` step 3a: "here every row") and re-spawns the worker with the `not_held` lines, so the worker seat fixes it and `heal_fix` never runs
  rejected: a stamped gate-countable `must` house rule — fails "blast radius": rules are read from `origin/<base>`, so it needs a commit on the real repo's base branch, and workers read house rules too
  evidence: `agents/code-reviewer.md`: "optional `REVIEW.md` in the project root (severity overrides, focus areas, skip patterns) takes precedence over CLAUDE.md for review-specific settings"; `write-run.sh` UNTRACKED SNAPSHOT treats content that already exists and is ignored as the caller's, so it neither dirties the tree nor counts as the provider's
  revisit when: the plugin gets a supported way to inject a review finding into Phase 4.5
  status: confirmed
- decision: Where the per-seat evidence (provider, `write_status`, changed files, time per edit) comes from
  chosen: Copy the session transcripts of the Supervisor run and of the drain runner (with their subagents) and every `write-run.sh --out` file still on disk into the run's artefacts dir. The judge reads each seat's `write-run.sh --start` calls (`--seat`, `--provider`, `--out`) from the transcripts. It reads the result from the `--out` file when it exists, else from the transcript's tool result that holds that JSON. The time is from the `--start` call's timestamp to the timestamp of the `--wait` result that exited 0. `routed_edit` comes from the worker's `WORKER_RESULT`
  rejected: add `started_at`/`ended_at` to `write-run.sh`'s output — fails "blast radius": `write-run.sh` (1,835 lines, security-pinned) is outside this item's Touches
  rejected: a timing wrapper around the provider CLI on `PATH` — fails "reversibility": it changes the binary under test
  evidence: `write-run.sh` OUTPUT has no `duration`/`elapsed`/`started_at` field (grep: no hit); for `worker`/`heal_fix` the `--out` path is the model's choice; the dispatcher's seat dir holding `drain-fix-out.json` is "removed by the trap"
  revisit when: `write-run.sh` records its own start and end time, or the dispatcher keeps `drain-fix-out.json`
  status: confirmed
- decision: Where PASS/FAIL is decided
  chosen: A separate, pure judge `scripts/smoke-routed-provider-judge.sh` that reads only an artefacts directory and prints the report plus one `SMOKE_RESULT:` line. The driver only collects artefacts and calls it
  rejected: judging inside the driver — fails "test cost": every FAIL reason would need a full stubbed live run, where fixture artefact dirs are enough
  evidence: the requirement's Touches names `scripts/smoke-routed-provider-judge.sh`
  revisit when: never expected
  status: confirmed

## Acceptance Criteria

Numbered for the subtask table. "The driver" is `scripts/smoke-routed-provider.sh`, "the judge" is `scripts/smoke-routed-provider-judge.sh`, and "the test" is `loomwright/scripts/test-smoke-routed-provider.sh`.

- [ ] **AC1 — no spend by default.** Given any `<provider>[:<model>]` argument and no other flag, when `bash scripts/smoke-routed-provider.sh <provider>[:<model>]` runs, then it prints its plan and exits 0. The plan names the provider and model, every live step in order, what it would create on GitHub (one branch and one PR on the origin repo, both removed at the end), the overall time limit and an estimated cost. It starts no `claude`, `gh` or provider process (the test's stubs record zero calls), and writes nothing to GitHub. The cost line uses the one recorded figure, labelled vendor-reported: USD 0.72 per routed edit for Grok (Grok CLI 1.0.97, `grok-4.7`, one `worker` edit, 2026-12-25) × at least 3 edits, plus the Claude sessions (not metered). For any other provider it says the per-edit cost is unknown.
- [ ] **AC2 — a live run needs the owner at a terminal.** Given `--spend`, when the driver runs, then it first prints the same plan and then asks for a typed confirmation phrase that names the provider. It reads the phrase only from its standard input, and only when that is a terminal (`[ -t 0 ]`). When standard input is not a terminal (piped input, `</dev/null`, no terminal), it prints the refusal `no_terminal`, exits non-zero and starts nothing. A wrong phrase prints `not_confirmed`, exits non-zero and starts nothing. No flag, environment variable or piped input skips the confirmation. The driver reads no environment variable that changes the gate, and the test asserts the refusal holds with input piped in.
- [ ] **AC3 — what a live run does.** Given a confirmed `--spend` run, the driver runs preflight checks that spend nothing, in this order: the provider CLI is on `PATH`; `gh auth status` passes; the origin URL is a GitHub repo; the user-scope read grant and the three write grants (`worker`, `heal_fix`, `drain_fix`) exist for the repo, read from the clone's `loomwright/scripts/setup-routing.sh status --json` (the driver never writes a grant); `write-run.sh --check-repo` on the prepared clone reads `ok`. Any failure stops the run with its named reason before any session starts. Then it makes a throwaway clone of the origin repo at the base branch in a fresh temp directory and keeps the repo's real `.claude/` files: the tracked ones from the clone, and the source checkout's untracked `.claude/settings.local.json` copied as it is, when present. It runs with telemetry on (`CLAUDE_CODE_ENABLE_TELEMETRY=1`, so the SessionStart hook writes its label-only settings file). It writes `.supervisor/config.json` with `routing.seats.{worker,heal_fix,drain_fix}` = the provider (with model), `on_unavailable: strict` and `auto_review: false`. It writes the clone-local `REVIEW.md` (design decision 2) and one fixed brief to `.supervisor/jobs/pending/`. The brief asks for one tiny new fixture file, `docs/smoke/routed-provider-fixture.sh`, holding one function `smoke_greet` that prints `hello <arg>` with its argument quoted. The brief has no changelog fragment and never mentions `# smoke-reviewed`. Then it runs Supervisor (design decision 1), the plant (AC5), and the drain through the clone's dispatcher. Every wait is bounded by the overall time limit (`--time-limit <minutes>`, a fixed default printed in the plan). On expiry the session's process group is stopped and the result is FAIL `time_limit_hit:<step>`.
- [ ] **AC4 — Phase 4.5's forced finding.** Given a live run, the clone-local `REVIEW.md` holds exactly one rule, worded as a review rule (never as an instruction to an agent), that makes a fixture function lacking `# smoke-reviewed` directly above it a HIGH finding. It is hidden from git through `.git/info/exclude` and written before Supervisor starts. So Phase 4.5 reports it and `heal_fix` runs. The judge FAILs `seat_never_ran:heal_fix` when no `heal_fix` edit happened.
- [ ] **AC5 — the drain's finding cannot be fixed early.** Given Supervisor has exited and its `SUPERVISOR_RESULT` (written to the artefacts dir) shows a PR URL, a branch and `heal_loop_ran: true`, the driver then does these steps in order. (a) It fetches and checks that the defect is absent from the fixture at the PR head; if present, FAIL `defect_present_before_plant`. (b) It adds the defect to the smoke branch as its own commit, authored `smoke-routed-provider <smoke-routed-provider@invalid>`, and pushes. (c) It checks that the remote head equals the planted commit and that the defect is present at that head; if not, FAIL `defect_absent_after_plant`. (d) Only then does it start the drain. The steps run in the order of the one `SMOKE_STEPS` list (see `## Pin mutations`). It records one timestamped line per step in `order.log`: `supervisor_end`, `defect_absent_checked`, `defect_planted`, `defect_present_checked`, `drain_started`. A missing SUPERVISOR_RESULT, PR or `heal_loop_ran: true` is FAIL `phase45_not_finished`, and no plant happens.
- [ ] **AC6 — the planted defect is real.** The defect is one fixed, mechanical, true defect with one obvious fix. The quoted argument in `smoke_greet` becomes unquoted, so an argument holding a space is split into two words. A fixed exact line marks it, and the driver greps that line for both checks in AC5. The planting commit's subject is worded as a review finding (for example `smoke fixture: smoke_greet leaves $1 unquoted, so an argument with a space is split`), never as an instruction to an agent. The report lists the planting commit as the script's own (author `smoke-routed-provider`), so it is never counted as a provider's or Claude's edit.
- [ ] **AC7 — report per seat.** Given an artefacts directory, the judge prints a Markdown report. Per seat (`worker`, `heal_fix`, `drain_fix`) it gives each routed edit's provider, model, `write_status`, `changed_files` and time taken in seconds (design decision 3). It gives `worker_wrote_code` from the worker's declared `routed_edit`. It lists every commit on the smoke branch with who wrote it: the seat whose edit covers its files, or `script (planted defect)`. It ends with one line, `SMOKE_RESULT: PASS` or `SMOKE_RESULT: FAIL <reason>[ <reason>…]`. Exit 0 means PASS, 1 FAIL, 2 a usage error. The driver writes the report to `<artefacts>/report.md` and prints it.
- [ ] **AC8 — it fails when it should.** The judge's result is FAIL, with the reason named in the `SMOKE_RESULT` line, in each of these cases:
  - a routed seat has no edit (`seat_never_ran:<seat>`);
  - an edit's provider is not the requested one, the worker's `routed_edit` is missing or its `worker_wrote_code` is not `false`, or a non-planted commit changes a file no edit of its seat changed (`not_routed_author:<seat-or-sha>`);
  - an edit reads `write_timeout` (`edit_timed_out:<seat>`);
  - an edit reads `ok` with an empty `changed_files` (`ok_without_changes:<seat>`);
  - an edit reads any other non-`ok` status (`edit_not_ok:<seat>:<write_status>`);
  - the dispatcher's regime (the `regime=` field of its `DISPATCHED` RUN_LOG line, copied as `dispatch.log`) is not `pinned`, and the remote branch moved past the planted commit (`review_only_pushed`);
  - a seat's evidence cannot be read (`seat_evidence_unreadable:<seat>`).
  Each of these names one reason in the judge's closed reason list, its header, which is the only place the list lives.
- [ ] **AC9 — clean-up, never a merge.** Given any live-run ending (PASS, FAIL, time limit, error, SIGINT/SIGTERM), a single `trap` path closes the PR the run opened (`gh pr close`) and deletes the remote branch the run created. It deletes only those. The branch counts as the run's own only when it is the PR's head branch and was absent from the `git ls-remote --heads origin` snapshot the driver took before Supervisor started. Then it removes the clone. A failed close or delete is reported with the PR link and makes the result FAIL `cleanup_failed:<pr-url>`. No code path can merge: the driver and judge contain no `gh pr merge`, no `git merge` onto the base and no `git push` to the base branch.
- [ ] **AC10 — offline self-test.** Given stub `claude`, `gh` and provider commands on a scratch `PATH`, a scratch HOME, and a local bare repo as origin (whose tree carries stub `loomwright/scripts/` entry points for `dispatch-pr-review.sh`, `setup-routing.sh` and `write-run.sh`), when `bash loomwright/scripts/test-smoke-routed-provider.sh` runs, then it makes no network, provider or Claude call. Its first executable line sources `hermetic-test-env.sh`. It covers: the plan path (AC1, zero stub calls); refusal with no terminal (`</dev/null`, output captured), with piped input while stdout and stderr sit on a pseudo-terminal (a small `python3` `os.openpty` + `subprocess` helper whose child stdin is a pipe carrying the correct phrase), and with a wrong phrase typed on a pseudo-terminal (AC2); a confirmed run through a pseudo-terminal (`python3` `pty`) that ends in a clean PASS; each FAIL reason of AC8 alone, from fixture artefact dirs fed to the judge; the order "Phase 4.5 ends, defect added, drain starts" read from `order.log` plus the stub call log, with `defect_present_before_plant` and `defect_absent_after_plant` each forced; and the clean-up — the PR is closed and only the run's own branch deleted on a PASS, a FAIL and a SIGTERM, and a failed close gives `cleanup_failed`. It ends with a `RESULT  total=… passed=… failed=…` line and exits 1 on any failure.
- [ ] **AC11 — docs.** Given `loomwright/docs/PROVIDER_ROUTING.md`, a new section `## Supported providers for write seats` says: a provider counts as supported for write seats only with a passing smoke run of `bash scripts/smoke-routed-provider.sh` recorded under `docs/evidence/`, with its date and the provider CLI's version; Grok has no recorded passing run yet (the one recorded Grok edit covers the `worker` seat only); the script spends nothing without `--spend` and a typed confirmation at a terminal; it is hand-run, never in CI. The doc's "Nothing here names the providers." sentence is reworded so it stays true. `changelog.d/routed-provider-smoke.md` is a fragment (headline + body; the lane never bumps). `loomwright/docs/vendor-coupling-manifest.json` gets one measured allowance plus one `allowance_reasons` entry for each new file `bash scripts/check-vendor-coupling.sh` counts, so that gate passes.
- [ ] **AC12 — validation.** `bash loomwright/scripts/test-smoke-routed-provider.sh` passes. `bash scripts/smoke-routed-provider.sh grok` prints the plan, exits 0 and starts nothing (no Claude session and no provider or `gh` call; the worker shows this from the plan text and the test's AC1 leg, never with a live run). `bash scripts/ci-local.sh --affected` passes.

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

(Both apply here. The doc section and the judge's report point at the judge's header for the FAIL-reason list and at `resolve-routing.sh write-seats` for the seat ids; neither restates them.)

## File Impact Map

| Group | Files to Modify (lines at base) | Files to Create | Confidence |
|-------|----------------|-----------------|------------|
| judge (Subtask 1) | — | `scripts/smoke-routed-provider-judge.sh` (a new module: a separate concern from the driver, pure over an artefacts dir); `loomwright/scripts/test-smoke-routed-provider.sh` (new test file: the judge legs) | HIGH |
| driver (Subtask 2) | `loomwright/scripts/test-smoke-routed-provider.sh` (created by Subtask 1; the driver legs are appended to it) | `scripts/smoke-routed-provider.sh` (new module: plan, gate, live orchestration, plant, clean-up) | HIGH |
| docs + gates (Subtask 2) | `loomwright/docs/PROVIDER_ROUTING.md` (191); `loomwright/docs/vendor-coupling-manifest.json` (911 — the single authority for vendor-coupling allowances and their reasons, so the new entries are appended there and nowhere else) | `changelog.d/routed-provider-smoke.md` | HIGH |

**Module layout:** one home per new responsibility. Judging goes in the judge, orchestration in the driver, the "supported" rule in `PROVIDER_ROUTING.md` §"Supported providers for write seats", and allowances in the manifest. No helper is copied from two siblings. The driver and the judge share only the artefacts-dir contract, which is written once in the judge's header and cited by the driver. If the shared test file grows past 500 lines it is still one home: one test file for this script pair, the repo's convention.

**Total estimated files:** 2 modify + 4 create (the shared test file counts once, as a create).

## Touched-file invariants

> Grounded at base `2a031d02a87e067b7cea2e47ff3e3a7f8db34679`. Every worker re-checks the entries for the files in its lanes before hand-back.

- **`loomwright/docs/PROVIDER_ROUTING.md`** — keep: exactly one heading starting `## Routed seat protocol`. Pinned by `loomwright/scripts/test-resolve-routing.sh` Group 9: `grep -c '^## Routed seat protocol'` must be `1`, so the new section's heading must not start with those words. Keep ≥1 `resolve-routing.sh seats` mention and the `empty \`PROVIDER\`` sentence (same group). Keep NOT restating every read-seat id: the same group fails when every `seats` id appears backticked (`assert_eq "doc does not restate every seat id"`). Write seats may be named. mirror: the reworded `Nothing here names the providers.` line must stay true once the new section names Grok (say a provider is named only where recorded evidence is cited). fired by: `scripts/check-plugin-script-paths.sh` scans this file (`for d in loomwright/docs/supervisor-legacy-phases.md loomwright/docs/PROVIDER_ROUTING.md; do   # pin:scan-files`); a `bash scripts/smoke-routed-provider.sh` mention passes because the script exists at the repo root (rule (b)). `scripts/check-doc-currency.sh` may scan it: claim no counts or versions. Also referenced by: `scripts/test-check-plugin-script-paths.sh`, whose mutants rewrite the `# pin:scan-files` line of `check-plugin-script-paths.sh` (`mutant no-provider-routing`) and build their own scratch copy of the doc (`pf=loomwright/docs/PROVIDER_ROUTING.md`), so they pin no text of the real doc. `loomwright/scripts/build-capabilities.sh` reads this file as a `via` doc ("docs/PROVIDER_ROUTING.md's routed-seat steps") and collects the scripts it names (`named_scripts "$ROOT/$v"`). After the edit, run `bash loomwright/scripts/test-build-capabilities.sh` and `bash loomwright/scripts/build-capabilities.sh --check` (CI's step): a new `scripts/smoke-routed-provider.sh` mention must not turn into an undeclared run. `loomwright/scripts/test-dispatch-pr-review.sh` cites the §"Edit-step procedure" heading in a comment only, and that heading stays.
- **`loomwright/docs/vendor-coupling-manifest.json`** — keep: valid JSON (the gate reads it with jq); every new or raised entry under `"allowances": {` has an added `"allowance_reasons": {` entry of its own. `scripts/check-vendor-coupling.sh`'s raise_check refuses a missing reason or an "INHERITED, unchanged" one. Allowances are measured, not guessed: stage the new files (`git add`) before measuring, since the gate scans the TRACKED tree only ("a brand-new file is invisible to this gate until it has been `git add`ed"). reuse: the existing one-line reason style (e.g. the `loomwright/scripts/adapters/providers/write-run.sh` entry). pinned by: `scripts/test-check-vendor-coupling.sh` (run by CI's static job).

## Closed enumerations touched

> Sibling grep at base `2a031d02a87e067b7cea2e47ff3e3a7f8db34679`: `grep -rnF 'seat_never_ran' --exclude=CHANGELOG.md .` → 0 hits in tracked files (it appears only in this brief and its requirement).

- **The judge's FAIL reasons** (`seat_never_ran`, `not_routed_author`, `edit_timed_out`, `ok_without_changes`, `edit_not_ok`, `review_only_pushed`, `seat_evidence_unreadable`) and **the driver's own reasons** (`no_terminal`, `not_confirmed`, the named preflight refusals, `phase45_not_finished`, `defect_present_before_plant`, `defect_absent_after_plant`, `time_limit_hit`, `cleanup_failed`) — a NEW closed list. Its one home is the judge's header (the driver's header lists the driver's own). Must be named in:
  - `scripts/smoke-routed-provider-judge.sh` — its header list — create.
  - `loomwright/scripts/test-smoke-routed-provider.sh` — one leg per reason — create.
  - `loomwright/docs/PROVIDER_ROUTING.md` — no change: it points at the judge's header and restates no reason.
- The `write_status` values the judge reads (`ok`, `write_timeout`, …) — no change: the closed list stays owned by `write-run.sh`'s header (`# write_status — a CLOSED enum owned by this header:`). The judge only maps `ok` and `write_timeout` and folds every other value into `edit_not_ok:<seat>:<status>`, so it restates nothing.

## Pin mutations

| Pin | Mutation (one line, applied to the code the pin protects) |
|-----|-------------------------------------------------------------|
| `loomwright/scripts/test-smoke-routed-provider.sh` — refusal with no terminal | flip `[ -t 0 ] \|\| smoke_refuse no_terminal` → `true \|\| smoke_refuse no_terminal` in `scripts/smoke-routed-provider.sh` |
| `loomwright/scripts/test-smoke-routed-provider.sh` — edit timed out | delete `add_fail "edit_timed_out:` in `scripts/smoke-routed-provider-judge.sh` |
| `loomwright/scripts/test-smoke-routed-provider.sh` — ok with no changed files | delete `add_fail "ok_without_changes:` in `scripts/smoke-routed-provider-judge.sh` |
| `loomwright/scripts/test-smoke-routed-provider.sh` — review-only regime pushed | delete `add_fail "review_only_pushed` in `scripts/smoke-routed-provider-judge.sh` |
| `loomwright/scripts/test-smoke-routed-provider.sh` — seat never ran | delete `add_fail "seat_never_ran:` in `scripts/smoke-routed-provider-judge.sh` |
| `loomwright/scripts/test-smoke-routed-provider.sh` — defect present before plant | delete `smoke_fail defect_present_before_plant` in `scripts/smoke-routed-provider.sh` |
| `loomwright/scripts/test-smoke-routed-provider.sh` — clean-up closes the PR | delete `gh pr close` in `scripts/smoke-routed-provider.sh` |
| `loomwright/scripts/test-smoke-routed-provider.sh` — clean-up deletes only the run's own branch | flip `smoke_branch_is_ours "$` → `true "$` in `scripts/smoke-routed-provider.sh` |
| `loomwright/scripts/test-smoke-routed-provider.sh` — non-routed author | delete `add_fail "not_routed_author:` in `scripts/smoke-routed-provider-judge.sh` |
| `loomwright/scripts/test-smoke-routed-provider.sh` — edit not ok | delete `add_fail "edit_not_ok:` in `scripts/smoke-routed-provider-judge.sh` |
| `loomwright/scripts/test-smoke-routed-provider.sh` — seat evidence unreadable | delete `add_fail "seat_evidence_unreadable:` in `scripts/smoke-routed-provider-judge.sh` |
| `loomwright/scripts/test-smoke-routed-provider.sh` — wrong confirmation phrase | delete `smoke_refuse not_confirmed` in `scripts/smoke-routed-provider.sh` |
| `loomwright/scripts/test-smoke-routed-provider.sh` — piped input refused | flip `[ -t 0 ] \|\| smoke_refuse no_terminal` → `[ -t 1 ] \|\| smoke_refuse no_terminal` in `scripts/smoke-routed-provider.sh` (the piped-input leg keeps stdout on the pseudo-terminal and pipes stdin, so only a stdin test refuses it) |
| `loomwright/scripts/test-smoke-routed-provider.sh` — defect absent after plant | delete `smoke_fail defect_absent_after_plant` in `scripts/smoke-routed-provider.sh` |
| `loomwright/scripts/test-smoke-routed-provider.sh` — Phase 4.5 not finished | delete `smoke_fail phase45_not_finished` in `scripts/smoke-routed-provider.sh` |
| `loomwright/scripts/test-smoke-routed-provider.sh` — time limit hit | delete `smoke_fail "time_limit_hit:` in `scripts/smoke-routed-provider.sh` |
| `loomwright/scripts/test-smoke-routed-provider.sh` — clean-up failure | delete `smoke_fail "cleanup_failed:` in `scripts/smoke-routed-provider.sh` |
| `loomwright/scripts/test-smoke-routed-provider.sh` — order: Phase 4.5 ends, defect added, drain starts | flip `check_absent plant check_present drain` → `drain check_absent plant check_present` in `scripts/smoke-routed-provider.sh` |
| `loomwright/scripts/test-smoke-routed-provider.sh` — plan path spends nothing (exit 0, zero stub calls) | flip `[ "$SMOKE_SPEND" = 1 ] \|\| exit 0` → `[ "$SMOKE_SPEND" = 1 ] \|\| true` in `scripts/smoke-routed-provider.sh` |

Two driver shapes these rows assume. (1) The live steps run from ONE ordered list, `SMOKE_STEPS="preflight clone supervisor check_absent plant check_present drain collect judge"`, walked by one loop. The plan prints the same list, so the order lives in one place. (2) Right after printing the plan, the driver runs the single line `[ "$SMOKE_SPEND" = 1 ] || exit 0`, so without `--spend` nothing past the plan runs. Each literal above must appear **exactly once** in its file, at its one emit or call site, so the row applies mechanically (`run-pin-mutations.sh`: zero or several matches ⇒ `unverified`). The header lists of reasons use the bare reason names, never the `add_fail "…` / `smoke_fail …` forms.

## Subtask Structure

| # | Title | Acceptance Criteria Subset | Est. Files (modify/create) | Skills | Status |
|---|-------|---------------------------|---------------------------|--------|--------|
| 1 | Judge: artefacts dir → per-seat report + PASS/FAIL, with its offline legs | AC7, AC8, AC10 (judge legs), AC12 (test passes) | 0 modify, 2 create | `skills/unit-testing/SKILL.md`, `skills/error-handling/SKILL.md` | LAUNCHABLE |
| 2 | Driver: plan, terminal gate, live orchestration, plant, clean-up; its test legs; docs, manifest, fragment | AC1, AC2, AC3, AC4, AC5, AC6, AC9, AC10 (driver legs), AC11, AC12 | 3 modify, 2 create | `skills/unit-testing/SKILL.md`, `skills/error-handling/SKILL.md`, `skills/ci-cd/SKILL.md` | BLOCKED (by #1) |

### Subtask Contracts

```yaml
# Subtask 1 — judge + its test legs (LAUNCHABLE)
provides:
  - {kind: "file", path: "scripts/smoke-routed-provider-judge.sh"}
  - {kind: "symbol", path: "scripts/smoke-routed-provider-judge.sh", name: "SMOKE_RESULT:"}
  - {kind: "symbol", path: "scripts/smoke-routed-provider-judge.sh", name: "seat_evidence_unreadable"}
  - {kind: "file", path: "loomwright/scripts/test-smoke-routed-provider.sh"}
  - {kind: "symbol", path: "loomwright/scripts/test-smoke-routed-provider.sh", name: "hermetic-test-env.sh"}
requires: []
lanes:
  - "scripts/smoke-routed-provider-judge.sh"
  - "loomwright/scripts/test-smoke-routed-provider.sh"
external_requires:
  - "jq on PATH (already required by every loomwright script)"

# Subtask 2 — driver, its test legs, docs, manifest, fragment (BLOCKED by #1)
provides:
  - {kind: "file", path: "scripts/smoke-routed-provider.sh"}
  - {kind: "symbol", path: "scripts/smoke-routed-provider.sh", name: "--spend"}
  - {kind: "symbol", path: "scripts/smoke-routed-provider.sh", name: "order.log"}
  - {kind: "symbol", path: "loomwright/docs/PROVIDER_ROUTING.md", name: "## Supported providers for write seats"}
  - {kind: "symbol", path: "loomwright/docs/vendor-coupling-manifest.json", name: "scripts/smoke-routed-provider.sh"}
  - {kind: "file", path: "changelog.d/routed-provider-smoke.md"}
requires:
  - {from: "1", kind: "file", path: "scripts/smoke-routed-provider-judge.sh"}
  - {from: "1", kind: "file", path: "loomwright/scripts/test-smoke-routed-provider.sh"}
lanes:
  - "scripts/smoke-routed-provider.sh"
  - "loomwright/scripts/test-smoke-routed-provider.sh"
  - "loomwright/docs/PROVIDER_ROUTING.md"
  - "loomwright/docs/vendor-coupling-manifest.json"
  - "changelog.d/routed-provider-smoke.md"
external_requires:
  - "python3 standard-library pty module (test only; already present wherever the repo's validate-*.py run)"
  - "claude, gh and a provider CLI exist only as test stubs; no real one is ever called in this item"
```

## Context Pack

### Pack 1
- check: bash loomwright/scripts/test-smoke-routed-provider.sh
- loomwright/scripts/adapters/providers/write-run.sh:58-90 — the `--out` JSON fields the judge reads (`write_status`, `provider`, `model`, `changed_files`)
- loomwright/scripts/adapters/providers/write-run.sh:90-200 — the closed `write_status` list; the judge maps only `ok` / `write_timeout`
- loomwright/docs/result-schemas/worker-result.md:1-40 — `routed_edit` and `worker_wrote_code`
- loomwright/scripts/test-resolve-routing.sh:1-40 — hermetic header, pass/fail helpers and the `RESULT  total=` summary to mirror
- loomwright/scripts/review-heal-next-step.sh:765-775 — the drain fix seat's `drain-fix-out.json` / `seat_routing drain_fix` line

### Pack 2
- check: bash loomwright/scripts/test-smoke-routed-provider.sh && bash scripts/check-vendor-coupling.sh
- loomwright/scripts/dispatch-pr-review.sh:1-30 — dispatch gating: config `auto_review` false suppresses even an explicit enable
- loomwright/scripts/dispatch-pr-review.sh:1249-1272 — the drain seat dir, removed by the wrapper's trap
- loomwright/docs/PROVIDER_ROUTING.md:1-10 — the provider-list sentence to reword
- loomwright/docs/PROVIDER_ROUTING.md:127-149 — §"Write seats", where the new section sits after
- loomwright/docs/vendor-coupling-manifest.json:112-115 — `"allowances": {`
- loomwright/docs/vendor-coupling-manifest.json:534-537 — `"allowance_reasons": {`
- scripts/check-vendor-coupling.sh:100-120 — the raise_check and the reason rule
- changelog.d/README.md:14-25 — the fragment format

## Parallelism Analysis

### Dependency Graph
```
Subtask 2 ──→ Subtask 1   (2 requires the judge and the test file from 1)
```

### File Overlap Matrix

| Group A | Group B | Overlapping Files | Serialize? |
|---------|---------|-------------------|------------|
| Subtask 1 | Subtask 2 | `loomwright/scripts/test-smoke-routed-provider.sh` | YES (ordered by `requires`: 2 extends the file 1 created, which is legal sequential sharing) |

### Batch Plan
- **Batch 1:** Subtask 1
- **Batch 2:** Subtask 2 (after Subtask 1)
- **Recommended workers:** 1
- **Estimated batches:** 2

Subtask 2 re-runs subtask 1's judge legs after its own edit of the shared test file, so they still pass (sequential sharing grants visibility, not preservation).

## Skill References

| Subtask | Skills |
|---------|--------|
| 1 | `skills/unit-testing/SKILL.md`, `skills/error-handling/SKILL.md` |
| 2 | `skills/unit-testing/SKILL.md`, `skills/error-handling/SKILL.md`, `skills/ci-cd/SKILL.md` |

## Risk Assessment

| Risk | Impact | Mitigation |
|------|--------|------------|
| Feasibility (Phase 2.5): ~1,500 changed lines, past one worker's context | HIGH | Split `context-bound` into judge then driver; the judge's artefact contract is written first in its header, so subtask 2 codes against it |
| A worker, Phase 4.5 or drain session tries a live run "to check" | HIGH | The Task's hard scope rule; the test uses stubs only; AC12 proves the plan path from the plan text and the test, never by running `--spend`; the PR body says what was not run |
| The forced Phase 4.5 finding is model-judged: the reviewer may miss the `REVIEW.md` rule, or the provider may add the comment by chance | MEDIUM | The judge names it (`seat_never_ran:heal_fix`), so a miss is a visible FAIL, never a false PASS; PROVIDER_ROUTING.md states this limit |
| The drain sees the planted defect only through a review lens: CI's `claude-review` on the push, or the drain's Earned Fallback Review when no lens posted. A lens that posted but missed it leaves `drain_fix` idle | MEDIUM | `seat_never_ran:drain_fix` names it; the doc's honest-limits text says so. The defect is a one-line mechanical one on a tiny diff, so a reviewer is very likely to see it |
| Transcript format is the host's own, not a contract | MEDIUM | The judge fails closed (`seat_evidence_unreadable:<seat>`); the fixture transcripts in the test are the single place its expected shape is written down |
| Plugin double-load when `--plugin-dir <clone>/loomwright` sits beside the installed plugin | MEDIUM | Mirror how `dispatch-pr-review.sh` passes `--plugin-dir` to its own runner (the production precedent); the plan and report print the plugin version and commit under test |
| `ci` or `claude-review` fail for account reasons (GitHub Actions billing block, Claude weekly cap) | LOW | Out of the script's control; the report copies the drain's `termination_reason`, so an account-side stop is read as such, not as a provider failure |
| Clean-up deletes something it does not own | HIGH | Only the PR's head branch, and only when absent from the pre-run `ls-remote` snapshot; never the base; a pin mutation and a test leg cover it |

## Configuration
- **Workers:** 1
- **Mode:** sequential
- **Estimated batches:** 2
- **Base Branch:** main
- **Split reason:** context-bound

## Handoff
```
/supervisor job: .supervisor/jobs/pending/2026-12-25-routed-provider-smoke-test.md
```


## Outcome
- **Status:** completed_with_escalation
- **Completed:** 2026-12-25T12:51:00Z
- **PR:** https://github.com/vikashruhilgit/loomwright/pull/1322
- **Branch:** feature/routed-provider-smoke-test
- **Files changed:** 6
- **Heal loop ran:** true
- **Heal decision:** ESCALATED
- **Heal iterations:** 3
- **Heal reason:** max_iterations_reached
- **Heal remaining issues:** 1
- **Final fix verify:** failed
- **Red team advisory:** disabled
- **Until-mergeable dispatched:** false
- **Test guard:** armed
- **Summary:** Built scripts/smoke-routed-provider.sh (plan-only by default; --spend needs a phrase typed at a terminal), the pure judge scripts/smoke-routed-provider-judge.sh, the offline self-test (331/331), the PROVIDER_ROUTING.md "Supported providers for write seats" section, vendor-coupling allowances and a changelog fragment. Three heal rounds fixed six ownership/time-limit/evidence findings; the final-fix verification left one HIGH open: a run-created branch whose clone copy diverged from origin (amend/rebase not pushed) leaves the run's own PR open and reports "none found" with no cleanup_failed (AC9). No live run was made.

## Not verified
- **scripts/smoke-routed-provider-judge.sh on a real session transcript** — no live run in scope (hard scope rule); fixtures follow the documented tool_use/tool_result shape (subtask 1)
- **drain_fix evidence on a live run** — dispatcher removes drain-fix-out.json; judge needs a transcript tool result holding the result JSON, else seat_evidence_unreadable:drain_fix (subtask 1)
- **live --spend run (claude, gh, provider CLI, GitHub)** — forbidden by the brief's hard scope rule; only stubs ran (subtask 2)
- **headless Supervisor permissions in the clone** — depends on the repo's own .claude settings; needs a live run (subtask 2)
- **real dispatch-pr-review.sh drain waited on by process group** — only a stub dispatcher ran; no live drain (subtask 2)
- **Claude Code transcript project-dir naming** — assumed from the host convention; stubs mirror it, no live session (subtask 2)
