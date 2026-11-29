# Supervisor Job: PR claim 03 — `/automate` holds the PR claim across an item's drain and gate, and hands a gate-PARKed PR to the merge bot

## Environment
- **Project:** ~/orca/workspaces/ai-agent-manager/tope
- **CLAUDE.md:** ✓ Found (fresh)
- **Git:** clean (0 files), branch: feature/pr-claim-03-automate
- **GitHub CLI:** ✓ Authenticated
- **Blockers:** 0 | **Warnings:** 1 (orphaned/prunable worktrees in the shared repo)
- **Source requirement:** .supervisor/requirements/orca-claim/2026-11-28-065541-pr-claim-03-automate.md
- **Base commit:** bd6e7fd6e4f30d4db821abc20168d0c416d53417

## Feasibility

| # | Check | Verdict | Detail |
|---|-------|---------|--------|
| 1 | Tech Stack Compatibility | GO | bash 3.2 + jq + gh, the stack every touched script already uses |
| 2 | Dependency Availability | GO | the claim helper `loomwright/scripts/adapters/pr-claim.sh` (story 01, #1034) and the drain's `--claim-outer` / `--claim-holder` (story 02, #1036) are on `main` at the base commit |
| 3 | Architecture Fit | CAUTION | core must stay vendor-neutral: `adapters/orca/test-pr-claim.sh` leg B10 fails any file under `loomwright/{scripts,agents,skills,commands}` other than the adapter that names `ORCA_CLI_COMMAND`, `LOOMWRIGHT_ORCA_CHECKOUT`, `LOOMWRIGHT_ORCA_DEV_BOT`, `orchestration send` or `claim-step.js`, and `adapters/orca/test-orca-mirror.sh` leg L fails any lowercase `orca` in a tracked core file. The launchers and the tests therefore never name the Orca settings (see Design decisions) |
| 4 | Scope vs Supervisor Capability | CAUTION | ~25 files, well over 800 changed lines: split `context-bound` into 3 sequential subtasks |
| 5 | Hard Blockers | CAUTION | needs files outside the requirement's `## Touches` (`automate-helpers.d/runfile.sh` — the `current-set` pause-reason enum; `adapters/orca/pr-claim.sh` + its test; `test-automate-lanes.sh` — the shared claude stub; `docs/result-schemas/automate-run/sections-status-queue.md`; `docs/result-schemas/schema-versioning.md`; `docs/evidence/pr-claim-live.md`) — asked once at Phase 6 (`LP-SCOPE`) |

**Overall Verdict:** CAUTION

## Task
**Goal:** `/automate` resolves one claim holder per run, puts it in the env of every session it starts, takes/renews the PR claim before the owned drain, the fix-now re-drain, RECONCILE's drain route and `--merge-parked`, asserts it before `gate-eval`, and on a `gate-eval` `PARK:` hands the PR to the merge bot through `pr-claim.sh release --parked` (plain `release` on every other ending).

**Problem Statement:**
A repo owner running both Orca bots and Loomwright on `vikashruhilgit` repos needs `/automate` to hold the CLAIM.md v1 claim across an item's drain and gate, and to hand the PR to the `pr-merge` bot when the trusted auto-merge gate parks instead of merging.
Currently, `automate-next-step.sh` never touches the claim: the installed `claim-guard` hook can refuse a drain's push mid-round, a phase/lane session has no `LOOMWRIGHT_CLAIM_HOLDER`, and a gate PARK leaves the merge bot with no signal.
Success looks like: every engine-started session carries the run's holder, `held` parks `claimed` before any drain, a gate `PARK:` produces exactly one handover → label → send (fallback release + label), and every other ending releases plainly — with `gate_eval()` byte-for-byte unchanged.

## Design decisions
- decision: how the per-run holder and the Orca runtime settings reach every session the engine starts (T4 — one mechanism shared by the phase, lane, gate-eval and engine-write call sites)
  chosen: reuse `pr-claim.sh holder` / `session-check` / `scope` (story 01) for the holder; the driver records `claim_holder:` in `## Run Config` and every launcher puts `LOOMWRIGHT_CLAIM_HOLDER=<that value>` in its child `env`; the Orca settings travel by plain env inheritance (no launcher ever `-u`s them and none names them), and tests learn their names from a new vendor-neutral `pr-claim.sh seams` query so no core file names a vendor setting (B10 / leg L stay green)
  rejected: a `LOOMWRIGHT_CLAIM_HOLDER=` command prefix on printed instructions — the owner's final decision (2026-11-28) says a prefix does not count, and `test-pr-claim.sh` leg A15 fails one
  rejected: launchers that copy each Orca setting by name into the child env — blast radius: B10 (`B10_RE='orchestration send|claim-step\.js|ORCA_CLI_COMMAND|LOOMWRIGHT_ORCA_CHECKOUT|LOOMWRIGHT_ORCA_DEV_BOT|loomwright-claim-guard'`) and leg L would fail on `phase.sh` / `launch.sh`
  rejected: a new claim module beside the driver — the claim logic already lives in `pr-claim.sh`; the driver only adds one call per step
  evidence: `grep -n "env \"\${envu\[@\]}\"" automate-lanes.d/phase.sh automate-lanes.d/launch.sh` — both spawns are `env -u …` over the inherited coordinator env; `pr-claim.sh` USAGE header: "HOLDER: --holder <id>, else $LOOMWRIGHT_CLAIM_HOLDER, else (`holder` only, with --run-id) the generated `loomwright@<host>/<run-id>`"
  revisit when: a launcher switches to `env -i` (inheritance would then drop the settings), or the adapter's one-place rule is relaxed
  status: confirmed

## Acceptance Criteria

**Holder (INIT, resume, lanes)**
- [ ] Given a run whose repo is in scope (`pr-claim.sh scope` of a `https://github.com/<owner>/<repo>/pull/1` built from `git remote get-url origin` prints `in_scope`), when the driver's first `--start pick` (a new run) or `--resume` continue runs, then it resolves `pr-claim.sh holder --run-id <run_id>` (the session's `$LOOMWRIGHT_CLAIM_HOLDER` when set — must start `loomwright@`; an invalid value makes the helper exit 2 and the driver stops with `{"do":"done","status":"stopped","stop":"claim_holder_not_in_session"}`, its message `claim holder invalid: <the helper's stderr line>`, before the PICK run lock is taken and with nothing written (a part-16 leg asserts the stop, the message and the unchanged run file); else `loomwright@<host>/<run_id>`) and writes `- claim_holder: <holder>` to `## Run Config` exactly once; `--resume`, `--merge-parked` and every later step read that line and never regenerate it (`--merge-parked` never writes `## Run Config`: a run with no line resolves it in memory). Out of scope (or a non-GitHub origin) nothing is written and no claim call runs, so an out-of-scope run file is byte-identical to today's. Test (part 04): the line written once, kept byte-identical across a `--resume` whose session env holds a different value.
- [ ] Given `--parallel N`, when two lanes of one wave are launched, then each lane's session env carries its own holder (`pr-claim.sh holder --run-id <the lane's lane.json run_id>`, resolved with the coordinator's `LOOMWRIGHT_CLAIM_HOLDER` unset; on a `--resume-run` the lane run file's `claim_holder:` when present) and the two differ. Test (lane part 06).
- [ ] Given `--inline-phases` in scope, when INIT runs `pr-claim.sh session-check <claim_holder>` and it exits 13, then the driver stops with `{"do":"done","status":"stopped","stop":"claim_holder_not_in_session"}`, a message naming the fix (start Claude Code with `LOOMWRIGHT_CLAIM_HOLDER=loomwright@<host>/<label>`, or drop `--inline-phases`), before any claim read. In fresh-phase mode the same mismatch writes `- coordinator_holder: absent` (`present` on a match, refreshed on each `--resume`) to `## Run Config`, and the fix-now offer reads `fix-now unavailable: holder not in this session` — its findings are followed up, no inline drain runs. Test (part 16).

**Holder in every session env (no command prefix)**
- [ ] Given a run with `claim_holder:`, when `phase-launch` starts any phase (launch-pad, supervisor, drain), then the launched session's env carries `LOOMWRIGHT_CLAIM_HOLDER=<claim_holder>` (Task fix workers inherit it); `lane-launch` does the same with the lane's own holder. Test (lane part 06): the stub claude's env dump names the holder.
- [ ] Given the coordinator's env holds the Orca runtime settings (the names `pr-claim.sh seams` prints), when a phase or lane session is launched, then it carries each with the same value; when `LOOMWRIGHT_ORCA_CHECKOUT` is unset the launch env has none, and a lane park with a settings fixture holding the claim-guard entry still prints `checkout=claim_guard`. No core file names a setting (test-pr-claim.sh B10 and test-orca-mirror.sh leg L stay green). Test (lane part 06 + part 16), names read from `seams`.
- [ ] Given any step the engine runs that writes to a PR (`pr-claim.sh` take/renew/release, `gate-eval`'s merge), when it runs, then it runs as a child with `LOOMWRIGHT_CLAIM_HOLDER=<claim_holder>` in its env; no model-facing instruction the driver prints carries a `LOOMWRIGHT_CLAIM_HOLDER=` prefix, and the coordinator is never handed a merge command. Test (part 16): a prompt-lint over every instruction the part's legs print; test-pr-claim.sh leg A15 stays green.

**No push to the base**
- [ ] Given every engine step that prints or runs a `git push` (the driver's trail / close-out steps, `wave-build`, the metadata push), when the part-16 legs run them under a stub `git` that logs push argv, then no destination is `<base>`, `HEAD:<base>`, `refs/heads/<base>` or a bare `git push` from a checkout on `<base>`. Test (part 16).

**Drain / re-drain / RECONCILE / merge-parked take**
- [ ] Given an item with a PR, when `automate-next-step.sh`'s `drain` step runs, then it runs `pr-claim.sh take <pr> --holder <claim_holder>` before printing the owned-drain spawn and its invocation is `/review-pr <pr> --until-mergeable --no-auto-postmortem --claim-outer --claim-holder <claim_holder>` (both modes, in scope; out of scope the invocation is byte-identical to today's, so the goldens and parts 06, 09 and 14 stay green); exit 10 `held` ⇒ park `pause_reason: claimed`, park message `claimed by <holder> (lease until <ts>)`, run lock released, no drain spawned; exit 12 `unreadable` ⇒ the same park with `claim_unreadable`. Both parks use `current-set`'s run-level form (the item keeps its `status:`). Test (part 16).
- [ ] Given the fix-now re-drain, RECONCILE routing an open-PR item to its drain, or `--merge-parked` before its `gate-eval`, when each runs, then it takes (or renews) the claim first with the same `claimed` / `claim_unreadable` park on `held` / `unreadable`. Test (part 16).

**Gate**
- [ ] Given `--auto-merge`, when the `gate-eval` step (and `--merge-parked`'s merge gate) runs, then it first runs `pr-claim.sh assert <pr> --holder <claim_holder>`; any non-zero exit parks `claimed` (`claim_unreadable` on 12) and `gate-eval` is not called. `automate-helpers.sh gate_eval()` is byte-for-byte unchanged: `test-automate-helpers.sh` diffs its body against a pinned hash, and the `gh pr merge --squash` invariant grep output is unchanged.
- [ ] Given `gate-eval` prints `PARK: <reason>` (the loop gate, `--merge-parked`'s merge gate, a lane's gate), when the park writes run, then `pr-claim.sh release <pr> --parked --holder <claim_holder> --reason "<reason>"` runs exactly once, `<reason>` the text after `PARK: ` verbatim. The park's Progress line adds `claim <handed to pr-merge|released> (handover: done|refused|skipped, parked label: added|failed, handoff: sent|skipped|failed[ <why>])`, mapped from the helper's `released parked=… handover=… handoff=… [reason=…]` line; any outcome other than `handover: done, handoff: sent` also appends one `pr_claim_handoff` JSON line (handover, handoff, reason, pr — built with `jq --arg`) to `.supervisor/logs/<session_id>.jsonl`. The park itself (`## Current`, `pause_reason`, park message, exit code, notify) is unchanged; no handoff outcome fails or re-parks the run.
- [ ] Given `gate-eval` prints `MERGE`, or the item parks safe-mode `awaiting_merge`, `escalated`, `ready_for_release`, `claimed`, `claim_unreadable`, or the driver stops `claim_holder_not_in_session`, then plain `pr-claim.sh release` runs (no `--parked`); the driver never builds an Orca or `claim-step.js` command, never resolves the checkout, and out of scope the helper's `skipped reason=out_of_scope` makes no call at all.

**Tests (part 16 and lane part 06; stub gh as in story 01). Every vendor string a stub needs comes from the vendor-neutral `pr-claim.sh seams` query, which prints `key=value` lines and makes no GitHub call. The keys are `env_cli`, `env_checkout`, `env_dev_bot` and `env_merge_bot` (the four settings variable names), `claim_step_rel` (the claim-step path relative to a checkout) and `guard_marker` (the trailing marker of the claim-guard hook command). The stub CLI binary gets a neutral file name (e.g. `$T/bin/park-cli`), named through the `env_cli` variable. The stub claim-step script goes at `<temp checkout>/<claim_step_rel>`. The settings fixture's hook command ends in `guard_marker`. Both stubs log argv and stdin to one shared log. No core test file writes the variable names, the claim-step file name, the marker or a lowercase vendor name literally, so `test-pr-claim.sh` B10 and `test-orca-mirror.sh` leg L stay green with parts 16 and 06 present. `test-pr-claim.sh` gains a leg asserting every `seams` value against the strings the adapter actually uses.**
- [ ] Loop-gate `PARK: <reason with spaces>` with the dev-bot setting `lw-dev`: one `handover --holder <claim_holder> --to pr-merge`, then the label add, then exactly one send whose argv and body match the helper's merged contract (`--type status --subject "loomwright-handoff <owner/repo>#<n>"`, body `dev-bot: lw-dev`, `holder:` the run's `claim_holder`, `round: 1`, `reason:` the gate's reason verbatim); Progress `claim handed to pr-merge (handover: done, parked label: added, handoff: sent)`. The same unset ⇒ `dev-bot: none`. `--merge-parked` merge-gate `PARK:` ⇒ the same single handover + send. A lane's gate `PARK:` ⇒ the lane's launch env carried the dev-bot and checkout settings and the body names the lane's own holder.
- [ ] Handover refused (stub `claim-step.js` exits 1 `lost-race`, or prints anything but `"ok": true`) ⇒ release, label, no send; Progress `claim released (handover: refused, parked label: added, handoff: skipped lost-race)`. No checkout resolved / no `claim-step.js` ⇒ no `node` call, Progress `handover: skipped, … handoff: skipped claim_step_unavailable`. Orca absent ⇒ no handover, release then label, the park block byte-identical to the stub-present leg, Progress `… handoff: skipped orca_unavailable`, the `pr_claim_handoff` session-log line, exit code unchanged. Stub orca exits 1 ⇒ handover, label, send, hand-back, release; `handoff: failed <first stderr line>`.
- [ ] `MERGE`, safe-mode `awaiting_merge`, `escalated` and `claimed` legs ⇒ the `claim-step.js` and orca logs are empty. `--inline-phases` in scope with the coordinator env unset ⇒ INIT stops `claim_holder_not_in_session` before any claim read; fresh-phase mode unset ⇒ the fix-now offer is `fix-now unavailable: holder not in this session`. Every pre-existing part stays byte-identical: the runner's shared setup sets `LOOMWRIGHT_CLAIM_OWNERS` to an owner no fixture uses, part 16 opts in.

**Enums and docs**
- [ ] `claimed` and `claim_unreadable` are added (before `live_lane`, keeping the `|live_lane|phase_relay_unavailable|no_pr_stop|null` tail that `test-automate-helpers.d/15-lane-seams.sh` pins) to `CURRENT_PAUSE_ENUM`, the run-file template, `run-file.md`'s `RUN-level parks —` table row, `docs/result-schemas/automate-run.md` (template line and field table, plus its `do` table's owned-drain `invocation` and fix-now `drain_invocation` text gaining the in-scope `--claim-outer --claim-holder <claim_holder>`), `automate-run/sections-status-queue.md`'s `paused` row and `schema-versioning.md`'s additive-value list; `claim_holder_not_in_session` to `automate-run.md`'s `done` `stop` list and the driver's USAGE header; `claim_holder:` / `coordinator_holder:` to the `## Run Config` template; the claim steps to `per-item-loop.md`, `modes-and-merge-gate.md`, `resume.md` and `lanes.md` — all in this change, vendor-neutral wording. Docs under `agents/`, `skills/` and `commands/` never write the variable name followed by `=`, because `test-pr-claim.sh` leg A15 fails on any occurrence there. They say "the session env carries LOOMWRIGHT_CLAIM_HOLDER set to the run's holder" instead. Subtask 3 runs `bash loomwright/scripts/adapters/orca/test-pr-claim.sh` among its checks.
- [ ] Running-system validation (requirement §Validation 2) is recorded in the committed evidence file `docs/evidence/pr-claim-live.md`: a new `## Story 03 — /automate` section with the fenced command output of the gate-park, bad-bot, safe-mode, `orca-bot`-claimed, fresh-phase and `--inline-phases` items, and the column-0 line `Verdict: PASS for Validation 2`; the PR body links to it. When the live run cannot be done in the worker session, the section says so with `Verdict: PENDING for Validation 2` and the owner runs it before merge; the PR body's `## Evidence` link then names the PENDING verdict so the owner sees it before merging.
- [ ] Subtask 3 writes the fragment `changelog.d/pr-claim-automate.md`, whose headline starts `PR claim 03 — /automate`. This PR carries the fragment ONLY, as stories 01 and 02 did (owner decision at LP-SCOPE, 2026-11-29): nobody runs `bash scripts/bump-version.sh` in this PR, and `CHANGELOG.md`, `loomwright/.claude-plugin/plugin.json` and `.claude-plugin/marketplace.json` are never touched. `bash scripts/check-version-bump.sh` passes, as it did for stories 01 and 02, which merged fragment-only; `bash scripts/ci-local.sh --affected` green; the automate-loop skill budget and its `ARCHITECTURE_CONTRACTS.md` mirror row re-baselined if the docs grow past it.

## Scope widening
- docs/evidence/pr-claim-live.md
- loomwright/docs/result-schemas/automate-run/sections-status-queue.md
- loomwright/docs/result-schemas/schema-versioning.md
- loomwright/scripts/adapters/orca/pr-claim.sh
- loomwright/scripts/adapters/orca/test-pr-claim.sh
- loomwright/scripts/automate-helpers.d/runfile.sh
- loomwright/scripts/test-automate-lanes.sh
- accepted: LP-SCOPE 2026-11-29
- owner note (LP-SCOPE): `pr-claim.sh seams` approved as a test-only read query with no dontAsk allowlist change. Excluded: `CHANGELOG.md`, `loomwright/.claude-plugin/plugin.json`, `.claude-plugin/marketplace.json`. Do NOT run `bump-version.sh`; this PR carries a `changelog.d/` fragment only, as 01 and 02 did.
- post-PASS edit: the owner's release-file exclusion changed Subtask 3 (no bump; it provides the fragment again; the three release files are dropped from its lanes and the File Impact Map). All 3 Plan Review attempts were used, so this owner-directed edit was not re-reviewed.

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

## Executable Acceptance
- corpus-task: doc-currency-green
- corpus-task: version-consistent

## File Impact Map

| Group | Files to Modify (lines at base) | Files to Create | Confidence |
|-------|----------------|-----------------|------------|
| engine (subtask 1) | `loomwright/scripts/automate-next-step.sh` (4054 — the single per-item sequencer; each claim hook is one call at the step it guards, the claim logic itself stays in `pr-claim.sh`), `loomwright/scripts/automate-helpers.d/runfile.sh` (737 — `CURRENT_PAUSE_ENUM` is the one `current-set` allow-list), `loomwright/scripts/adapters/orca/pr-claim.sh` (802 — the adapter is the only file allowed to name the Orca settings, so `seams` must live here) | — | HIGH |
| engine tests (subtask 1) | `loomwright/scripts/adapters/orca/test-pr-claim.sh` (1048 — one `seams` leg beside B10), `loomwright/scripts/test-automate-next-step.sh` (2939 — only the `TNS_PARTS` / `TNS_GROUPS` registration and the shared out-of-scope owner), `loomwright/scripts/test-automate-next-step.d/04-pick-resume.sh` (196), `loomwright/scripts/test-automate-helpers.sh` (461) | `loomwright/scripts/test-automate-next-step.d/16-pr-claim.sh` (the home of every new claim leg) | HIGH |
| launchers (subtask 2) | `loomwright/scripts/automate-lanes.d/phase.sh` (269), `loomwright/scripts/automate-lanes.d/launch.sh` (351), `loomwright/scripts/test-automate-lanes.sh` (282 — the shared claude stub's env dump), `loomwright/scripts/test-automate-lanes.d/06-phase-sessions.sh` (281) | — | HIGH |
| docs (subtask 3) | `loomwright/skills/automate-loop/per-item-loop.md` (124), `loomwright/skills/automate-loop/modes-and-merge-gate.md` (59), `loomwright/skills/automate-loop/run-file.md` (84), `loomwright/skills/automate-loop/resume.md` (68), `loomwright/skills/automate-loop/lanes.md` (110), `loomwright/docs/result-schemas/automate-run.md` (163), `loomwright/docs/result-schemas/automate-run/sections-status-queue.md` (26), `loomwright/docs/result-schemas/schema-versioning.md` (63), `loomwright/docs/prompt-token-budgets.json` (82), `loomwright/docs/ARCHITECTURE_CONTRACTS.md` (1050 — the budget mirror row only), `docs/evidence/pr-claim-live.md` (393 — the story's one evidence file, one new section) | `changelog.d/pr-claim-automate.md` | HIGH |

`loomwright/scripts/automate-helpers.sh` (1291) is in the requirement's Touches but is NOT modified: `gate_eval()` stays byte-for-byte; its env comes from the driver's child call.

> **Validator-owned surfaces:** `scripts/check-doc-currency.sh`, `loomwright/scripts/check-token-budget.sh` (the automate-loop skill dir), `test-pr-claim.sh` B10/A15 and `test-orca-mirror.sh` leg L scan files this change edits — files scanned by these validators may need updates.

## Touched-file invariants

> Grounded at base `bd6e7fd6e4f30d4db821abc20168d0c416d53417`. Every worker re-checks the entries for the files in its lanes before hand-back.

- **`loomwright/scripts/automate-next-step.sh`** — keep: exactly one JSON instruction per call and the closed `do` enum (header: `prints exactly ONE JSON instruction for the model on stdout`); refusals write nothing and exit 2 (`NS_RC=2; return 1`); the park order in `ns_park` — writes, then `ns_watch` / `ns_notify`, then `ns_release` — with the claim release placed after the park writes and before `ns_release`, never changing `ns_emit_park park "parked $kind"`; the gate's one tail line (`gl="$(printf '%s\n' "$gl" | tail -n 1)"`) and its unreadable fallback `gl="PARK: gate_eval_unreadable (exit $rc)"`. reuse: `ns_once` for once-only Progress/claim writes, `ns_run_park` (the run-level `current-set` form, run lock released, `ns_emit_park`) for the `claimed` / `claim_unreadable` park, `ns_section '## Run Config'` + the `ns_cheap_cfg` in-place line idiom for `claim_holder:` / `coordinator_holder:`, `ns_gh` / `LOOMWRIGHT_GH_BIN` (the helper reads the same seam). mirror: the drain flags exactly as `loomwright/commands/review-pr.md` documents them (`` `--claim-outer` `` / `` `--claim-holder <id>` ``); the helper's result line (`released parked=added|failed handover=done handoff=sent checkout=<src>`) and exit codes (`10  held holder=<theirs>`, `12  unreadable`, `13  session_mismatch`) from `adapters/orca/pr-claim.sh`'s USAGE header. mirror: the INIT fix text is held in a variable, never a literal echo/printf argument, exactly as story 02 does in `review-heal-next-step.sh` (`RH_CLAIM_FIX="start the session with LOOMWRIGHT_CLAIM_HOLDER=loomwright@<host>/<label> in its env`), so `test-pr-claim.sh` A15 (`(echo|printf)[^#]*LOOMWRIGHT_CLAIM_HOLDER=`) stays green. pinned by: `test-automate-next-step.sh` goldens under `fixtures/automate-golden/` (499 `github.com/vikashruhilgit/` PR URLs — in scope by default, hence the shared out-of-scope owner), `test-run-ground-truth.sh` (`grep -n '^gate_eval() {'`).
- **`loomwright/scripts/automate-helpers.d/runfile.sh`** — keep: the space-delimited allow-list form `CURRENT_PAUSE_ENUM=" awaiting_merge ` … ` null "` read by `case "$CURRENT_PAUSE_ENUM" in *" $reason "*)`; pinned by: `test-automate-helpers.d/15-lane-seams.sh` (`run_h bash "$H" current-set "$LG_RF" --pause-reason phase_relay_unavailable`).
- **`loomwright/scripts/adapters/orca/pr-claim.sh`** — keep: `release` exits 0 on every path; the scope check runs before holder/lease validation (`if ! in_scope; then printf 'skipped reason=out_of_scope\n'; exit 0; fi`); the new `seams` subcommand prints the fixed `key=value` lines `env_cli`, `env_checkout`, `env_dev_bot`, `env_merge_bot`, `claim_step_rel`, `guard_marker` from the same constants the park code uses (no setting values, no GitHub call, no scope check, takes no <pr_url>, exit 0) and is added to `USAGE` and the `case "$SUB" in` dispatch beside `holder)`. pinned by: `test-pr-claim.sh` B10 (`B10_RE='orchestration send|claim-step\.js|ORCA_CLI_COMMAND|LOOMWRIGHT_ORCA_CHECKOUT|LOOMWRIGHT_ORCA_DEV_BOT|loomwright-claim-guard'`) and A15 (`no LOOMWRIGHT_CLAIM_HOLDER= command prefix in model-facing text`).
- **`loomwright/scripts/automate-lanes.d/phase.sh`** — keep: the one process start (`# >>> phase spawn (the only process start of this module)`) and its unset list `local -a envu=(-u CLAUDECODE -u CLAUDE_PID -u LOOMWRIGHT_HOLDER_PID)`; add the holder as one more `NAME=VALUE` env word only when `claim_holder:` is present (none ⇒ the env is today's); never name an Orca setting. mirror: the `claim_holder:` line format subtask 1 writes. pinned by: `test-automate-lanes.d/06-phase-sessions.sh` (`AN8c env: the coordinator's holder pin unset`).
- **`loomwright/scripts/automate-lanes.d/launch.sh`** — keep: `envu+=(-u LOOMWRIGHT_RUN_LOCK_SESSION_ID -u LOOMWRIGHT_PHASE_DIR)` and the one process start `# >>> spawn (the only process start; it writes nothing into the lane directory)` — the holder is resolved without writing into the lane directory; add `-u LOOMWRIGHT_CLAIM_HOLDER` then the lane's own `LOOMWRIGHT_CLAIM_HOLDER=<holder>` (in scope only); the session registration's expect substring still parses (`` `env [-u NAME]... [NAME=VALUE]...` ``). pinned by: `test-automate-lanes.d/06-phase-sessions.sh` (`AN20 lane env: neither phase variable reaches a lane`).
- **`loomwright/scripts/test-automate-lanes.sh`** — keep: the stub's existing lines (`printf 'HOLDERENV %s\n' "${LOOMWRIGHT_HOLDER_PID-unset}"`); add one `CLAIMENV` line and a names-file-driven env dump (`STUB_ENV_NAMES`), no Orca name written literally.
- **`loomwright/scripts/test-automate-next-step.sh`** — keep: `TNS_PARTS` and `TNS_GROUPS` as the one map (`a part in no group, a missing / extra pool entry or an unknown argument fails here`); add `16-pr-claim` to both (group 4) and its `pg_want` source line.
- **`loomwright/scripts/test-automate-helpers.sh`** — keep: its existing legs; the new gate_eval body-hash leg extracts the body from `^gate_eval() {` to its closing `^}` and compares a pinned `cksum`.
- **`loomwright/scripts/adapters/orca/test-pr-claim.sh`** — keep: `B10_RE` and its exemption list unchanged (`grep -v -e "^$PLUGIN/scripts/adapters/orca/pr-claim\.sh:"`), and both A15 scans unchanged (`== A15: prompt-lint — no LOOMWRIGHT_CLAIM_HOLDER= command prefix in model-facing text ==`); add the `seams` leg next to `== B10: one place ==`; every existing leg stays green.
- **`loomwright/scripts/test-automate-next-step.d/04-pick-resume.sh`** — keep: the part's self-exec guard line (`--part 04-pick-resume; fi`) and every existing P leg, e.g. `if leg_open_pr_park "$DRIVER"; then ok "P1 (AC2)`; the new holder-across-resume leg opts in to scope locally and restores the shared out-of-scope owner afterwards.
- **`loomwright/scripts/test-automate-lanes.d/06-phase-sessions.sh`** — keep: `AN8c env: the coordinator's holder pin unset` and `AN20 lane env: neither phase variable reaches a lane` green, plus every other AN leg; the new holder and settings legs read their variable names from `pr-claim.sh seams`.

## Closed enumerations touched

> Sibling grep at base `bd6e7fd`: `grep -rnF 'phase_relay_unavailable' --exclude=CHANGELOG.md loomwright` → 26 hits in 12 files; `grep -rnF 'resume_requires_flag_non_interactive' --exclude=CHANGELOG.md loomwright` → 37 hits in 13 files.

- **`claimed`, `claim_unreadable`** (sibling: `phase_relay_unavailable`, a RUN-level park) — must be named in:
  - `loomwright/scripts/automate-helpers.d/runfile.sh` — `CURRENT_PAUSE_ENUM=" awaiting_merge ` … — extend (before `live_lane`).
  - `loomwright/skills/automate-loop/run-file.md` — `- pause_reason: awaiting_merge|ready_for_release|` template — extend (before `live_lane`).
  - `loomwright/docs/result-schemas/automate-run.md` — the template line and the `| `pause_reason` |` field table row — extend both (each value with its one-sentence meaning).
  - `loomwright/skills/automate-loop/run-file.md` — the `RUN-level parks —` table row (names every run-level park, `current-set <rf> --pause-reason <reason>`) — extend.
  - `loomwright/docs/result-schemas/automate-run/sections-status-queue.md` — the `| `paused` |` row's list — extend.
  - `loomwright/docs/result-schemas/schema-versioning.md` — the additive-value history (`AUTOMATE_RUN additive `phase_relay_unavailable` value`) — extend with one entry.
  - `loomwright/scripts/test-automate-helpers.d/15-lane-seams.sh` — pins the tail `|live_lane|phase_relay_unavailable|no_pr_stop|null$` — no change: the new values go before `live_lane`.
  - `loomwright/skills/automate-loop/per-item-loop.md`, `loomwright/docs/ARCHITECTURE_CONTRACTS.md`, `loomwright/docs/loop-inventory/automate-loop.md`, `loomwright/scripts/automate-next-step.sh`, `loomwright/scripts/test-automate-next-step*.sh` — prose / leg mentions of that one value — no change: not a closed list of every value.
- **`claim_holder_not_in_session`** (sibling: `resume_requires_flag_non_interactive`, a driver `stop`) — must be named in:
  - `loomwright/docs/result-schemas/automate-run.md` — `**`done` also carries:**` … `stop: "resume_requires_flag_non_interactive"` — extend.
  - `loomwright/scripts/automate-next-step.sh` — the USAGE header's stop list — extend.
  - `loomwright/docs/ARCHITECTURE_CONTRACTS.md` (question-gate inventory), `loomwright/commands/automate.md`, `loomwright/skills/automate-loop/{resume,intake,invariants,SKILL}.md`, `loomwright/docs/loop-inventory/automate-loop.md` — no change: they describe the resume ask's own can't-ask branch, not a list of every stop.
- **`pr_claim_handoff`** (a new session-log `event` value; sibling: `agent_lifecycle`). Sibling grep: `grep -rnF '"agent_lifecycle"' --exclude=CHANGELOG.md loomwright` finds 371 hits in 77 files. Places it touches:
  - `loomwright/docs/result-schemas/automate-run.md`: document the line's fields (`event`, `handover`, `handoff`, `reason`, `pr`) beside the park's Progress line. Extend.
  - `loomwright/capabilities.json` (`"name": "agent_lifecycle"`): no change. It registers record kinds that carry their own versioned schema doc. `pr_claim_handoff` is an advisory diagnostic line that no reader consumes.
  - `loomwright/docs/result-schemas/agent-lifecycle-jsonl.md`, `loomwright/scripts/phase-timing.sh` and the remaining hits: no change. Each one concerns that single event; none lists every event.

## Pin mutations

| Pin | Mutation (one line, applied to the code the pin protects) |
|-----|-------------------------------------------------------------|
| `loomwright/scripts/test-automate-next-step.d/16-pr-claim.sh` — drain invocation carries the outer claim | flip `--claim-outer --claim-holder` → `--claim-holder` in `loomwright/scripts/automate-next-step.sh` |
| `loomwright/scripts/test-automate-next-step.d/16-pr-claim.sh` — gate `PARK:` hands over once | delete `--parked --holder` in `loomwright/scripts/automate-next-step.sh` |
| `loomwright/scripts/test-automate-next-step.d/16-pr-claim.sh` — `claimed` park on `held` | flip `scope_hold claimed` → `scope_hold` in `loomwright/scripts/automate-helpers.d/runfile.sh` |
| `loomwright/scripts/test-automate-next-step.d/16-pr-claim.sh` — MERGE / safe / escalated / claimed ⇒ empty orca + claim-step logs | in `automate-next-step.sh`, make the park's release take `--parked` whenever `gate_line` is non-empty instead of only when it starts `PARK: ` (reviewer applies) |
| `loomwright/scripts/test-automate-next-step.d/16-pr-claim.sh` — assert before gate-eval | in `automate-next-step.sh`, delete the `pr-claim.sh assert` call line before `bash "$H" gate-eval` (reviewer applies) |
| `loomwright/scripts/test-automate-next-step.d/16-pr-claim.sh` — `--inline-phases` INIT stop | in `automate-next-step.sh`, drop the `--inline-phases` branch of the session-check so a mismatch only records `coordinator_holder: absent` (reviewer applies) |
| `loomwright/scripts/test-automate-next-step.d/04-pick-resume.sh` — holder kept across resume | in `automate-next-step.sh`, resolve the holder with `pr-claim.sh holder` on every call instead of reading `claim_holder:` first (reviewer applies) |
| `loomwright/scripts/test-automate-helpers.sh` — gate_eval body hash | delete `local root="."` in `loomwright/scripts/automate-helpers.sh` |
| `loomwright/scripts/test-automate-lanes.d/06-phase-sessions.sh` — two lanes, two holders | delete `-u LOOMWRIGHT_CLAIM_HOLDER` in `loomwright/scripts/automate-lanes.d/launch.sh` (the coordinator's set value then reaches both lanes) |
| `loomwright/scripts/test-automate-lanes.d/06-phase-sessions.sh` — holder in the phase env | in `phase.sh`, delete the `LOOMWRIGHT_CLAIM_HOLDER=` env word of the phase spawn (reviewer applies) |
| `loomwright/scripts/adapters/orca/test-pr-claim.sh` — `seams` lists the settings | in `pr-claim.sh`, drop one name from the `seams` output (reviewer applies) |

## Subtask Structure

| # | Title | Acceptance Criteria Subset | Est. Files (modify/create) | Skills | Status |
|---|-------|---------------------------|---------------------------|--------|--------|
| 1 | Engine: holder, take/assert/release in `automate-next-step.sh`, the pause enum, `pr-claim.sh seams`, driver tests | Holder (INIT, resume; inline stop), no-prefix, no push to base, drain/re-drain/RECONCILE/merge-parked take, Gate, Tests (part 16), enum value in `CURRENT_PAUSE_ENUM` | 7 modify, 1 create | `skills/automate-loop/SKILL.md`, `skills/unit-testing/SKILL.md` | LAUNCHABLE |
| 2 | Launchers: holder in phase and lane envs, inherited Orca settings, lane tests | Holder (lanes), holder in every session env, Orca settings travel, lane gate-PARK leg | 4 modify, 0 create | `skills/automate-loop/SKILL.md` | BLOCKED (by #1) |
| 3 | Docs, schemas, budgets, evidence, changelog fragment | Enums and docs, running-system evidence, version bump / ci-local | 11 modify, 1 create | `skills/automate-loop/SKILL.md` | BLOCKED (by #2) |

### Subtask Contracts

```yaml
# Subtask 1
provides:
  - {kind: "file", path: "loomwright/scripts/test-automate-next-step.d/16-pr-claim.sh"}
  - {kind: "symbol", path: "loomwright/scripts/automate-next-step.sh", name: "claim_holder"}
  - {kind: "symbol", path: "loomwright/scripts/automate-next-step.sh", name: "--claim-outer --claim-holder"}
  - {kind: "symbol", path: "loomwright/scripts/automate-next-step.sh", name: "claim_holder_not_in_session"}
  - {kind: "symbol", path: "loomwright/scripts/automate-helpers.d/runfile.sh", name: "claim_unreadable"}
  - {kind: "symbol", path: "loomwright/scripts/adapters/orca/pr-claim.sh", name: "seams"}
  - {kind: "symbol", path: "loomwright/scripts/test-automate-next-step.sh", name: "16-pr-claim"}
requires: []
lanes:
  - "loomwright/scripts/automate-next-step.sh"
  - "loomwright/scripts/automate-helpers.d/runfile.sh"
  - "loomwright/scripts/adapters/orca/pr-claim.sh"
  - "loomwright/scripts/adapters/orca/test-pr-claim.sh"
  - "loomwright/scripts/test-automate-next-step.sh"
  - "loomwright/scripts/test-automate-next-step.d/04-pick-resume.sh"
  - "loomwright/scripts/test-automate-next-step.d/16-pr-claim.sh"
  - "loomwright/scripts/test-automate-helpers.sh"
external_requires:
  - "story 01 helper loomwright/scripts/adapters/pr-claim.sh (take/renew/assert/release/release --parked/holder/session-check/scope) on main"
  - "story 02 /review-pr --until-mergeable --claim-outer / --claim-holder on main"

# Subtask 2
provides:
  - {kind: "symbol", path: "loomwright/scripts/automate-lanes.d/phase.sh", name: "LOOMWRIGHT_CLAIM_HOLDER"}
  - {kind: "symbol", path: "loomwright/scripts/automate-lanes.d/launch.sh", name: "-u LOOMWRIGHT_CLAIM_HOLDER"}
  - {kind: "symbol", path: "loomwright/scripts/test-automate-lanes.sh", name: "CLAIMENV"}
requires:
  - {from: "1", kind: "symbol", path: "loomwright/scripts/automate-next-step.sh", name: "claim_holder"}
  - {from: "1", kind: "symbol", path: "loomwright/scripts/adapters/orca/pr-claim.sh", name: "seams"}
lanes:
  - "loomwright/scripts/automate-lanes.d/phase.sh"
  - "loomwright/scripts/automate-lanes.d/launch.sh"
  - "loomwright/scripts/test-automate-lanes.sh"
  - "loomwright/scripts/test-automate-lanes.d/06-phase-sessions.sh"
external_requires: []

# Subtask 3
provides:
  # fragment only: this PR runs no bump (owner decision at LP-SCOPE), so the fragment survives the subtask
  - {kind: "file", path: "changelog.d/pr-claim-automate.md"}
  - {kind: "symbol", path: "loomwright/skills/automate-loop/run-file.md", name: "claim_holder"}
  - {kind: "symbol", path: "loomwright/docs/result-schemas/automate-run.md", name: "claim_unreadable"}
  - {kind: "symbol", path: "loomwright/docs/result-schemas/automate-run.md", name: "claim_holder_not_in_session"}
  - {kind: "symbol", path: "docs/evidence/pr-claim-live.md", name: "Story 03 — /automate"}
requires:
  - {from: "1", kind: "symbol", path: "loomwright/scripts/automate-helpers.d/runfile.sh", name: "claim_unreadable"}
  - {from: "2", kind: "symbol", path: "loomwright/scripts/automate-lanes.d/launch.sh", name: "-u LOOMWRIGHT_CLAIM_HOLDER"}
lanes:
  - "loomwright/skills/automate-loop/per-item-loop.md"
  - "loomwright/skills/automate-loop/modes-and-merge-gate.md"
  - "loomwright/skills/automate-loop/run-file.md"
  - "loomwright/skills/automate-loop/resume.md"
  - "loomwright/skills/automate-loop/lanes.md"
  - "loomwright/docs/result-schemas/automate-run.md"
  - "loomwright/docs/result-schemas/automate-run/sections-status-queue.md"
  - "loomwright/docs/result-schemas/schema-versioning.md"
  - "loomwright/docs/prompt-token-budgets.json"
  - "loomwright/docs/ARCHITECTURE_CONTRACTS.md"
  - "docs/evidence/pr-claim-live.md"
  - "changelog.d/pr-claim-automate.md"
external_requires:
  - "a live run on studio-sandbox with the installed claim-guard hook (requirement Validation 2)"
```

## Parallelism Analysis

### Dependency Graph
```
Subtask 1 ──→ Subtask 2 ──→ Subtask 3
```

### File Overlap Matrix

| Group A | Group B | Overlapping Files | Serialize? |
|---------|---------|-------------------|------------|
| Subtask 1 | Subtask 2 | none (2 reads 1's `claim_holder:` format and `seams`) | YES (requires) |
| Subtask 2 | Subtask 3 | none (3 documents 1 and 2) | YES (requires) |

### Batch Plan
- **Batch 1:** Subtask 1
- **Batch 2:** Subtask 2 (after Subtask 1)
- **Batch 3:** Subtask 3 (after Subtask 2)
- **Recommended workers:** 1
- **Estimated batches:** 3

## Skill References

| Subtask | Skills |
|---------|--------|
| 1 | `skills/automate-loop/SKILL.md` (§6 per-item loop, §10 merge gate), `skills/review-heal/SKILL.md` §"Step 1" (the claim in the drain), `skills/unit-testing/SKILL.md` |
| 2 | `skills/automate-loop/lanes.md`, `skills/automate-loop/SKILL.md` |
| 3 | `skills/automate-loop/SKILL.md`, `changelog.d/README.md` |

## Risk Assessment

| Risk | Impact | Mitigation |
|------|--------|------------|
| Feasibility (Phase 2.5): naming an Orca setting in a launcher, test or skill trips `test-pr-claim.sh` B10 / `test-orca-mirror.sh` leg L | HIGH | settings travel by inheritance; tests take every vendor string (variable names, the claim-step relative path, the claim-guard marker) from `pr-claim.sh seams` and give stubs neutral file names; test holders and fixtures use vendor-neutral ids (`other-bot@…`, not `orca-bot`) and docs say "the merge bot" / "the claim adapter's settings" |
| Feasibility (Phase 2.5): the existing goldens use `github.com/vikashruhilgit/` PR URLs, which are in scope by default, so a new claim call would rewrite every golden | HIGH | the runner's shared setup sets `LOOMWRIGHT_CLAIM_OWNERS` to an owner no fixture uses; only part 16 opts in; an out-of-scope run writes no `claim_holder:` line |
| Feasibility (Phase 2.5): ~25 files, > 800 lines | MEDIUM | `context-bound` split into 3 sequential subtasks, 1 worker |
| Feasibility (Phase 2.5): paths outside the requirement's Touches | MEDIUM | listed in Feasibility check 5; owner asked once at Phase 6 (`LP-SCOPE`) |
| The requirement text names the send subject `handoff <owner/repo>#<n>`; the merged helper (story 01, contract decision #1035) sends `--type status --subject "loomwright-handoff <o/r>#<n>"` | MEDIUM | part 16 asserts the helper's actual argv (the helper is the one place); the driver never builds the command, so the two cannot drift |
| `test-pr-claim.sh` leg A15 fails on the holder variable followed by `=` anywhere in agents/, skills/ or commands/, and on any echo/printf in scripts carrying it — the driver INIT fix message and the subtask 3 docs both describe that variable | MEDIUM | the driver holds the fix text in a variable (mirrors `RH_CLAIM_FIX`); docs write "LOOMWRIGHT_CLAIM_HOLDER set to the run's holder", never with `=`; subtask 3 runs `test-pr-claim.sh` |
| A spawn path missing the holder has its PR writes refused by the installed claim-guard mid-drain | HIGH | one AC + test leg per path (phase, lane, gate-eval child, engine writes); `--inline-phases` stops at INIT; fresh mode withholds fix-now |
| INIT's scope probe has no PR yet | MEDIUM | a synthetic `https://github.com/<o>/<r>/pull/1` from `git remote get-url origin` through `pr-claim.sh scope` (no GitHub call); a non-GitHub origin is out of scope (fail-open) |
| `claimed` parks a running item with no `## Current` item-status value | LOW | `current-set`'s run-level form, as `scope_hold` / `phase_relay_unavailable` do; the item-status enum is unchanged |
| Clock skew eats into the lease | LOW | UTC only; lease arithmetic stays in the helper |
| The automate-loop skill dir grows past its declared budget, or a new `q:` prose site needs a loop-inventory row | LOW | re-baseline `prompt-token-budgets.json` + the `ARCHITECTURE_CONTRACTS.md` mirror row; run the inventory check `ci-local.sh --affected` maps and add rows if it asks |
| The live Validation 2 run needs `studio-sandbox`, a merge bot and the installed hook, which a worker session may not have | MEDIUM | evidence section records `Verdict: PENDING for Validation 2` and the owner runs it before merge |

## Configuration
- **Workers:** 1
- **Mode:** sequential
- **Estimated batches:** 3
- **Base Branch:** main
- **Split reason:** context-bound

## Handoff
```
/supervisor job: .supervisor/jobs/pending/2026-11-29-pr-claim-03-automate.md
```


## Outcome
- **Status:** completed_with_escalation
- **Completed:** 2026-11-29T20:40:00Z
- **PR:** https://github.com/vikashruhilgit/loomwright/pull/1040
- **Branch:** feature/pr-claim-03-automate
- **Files changed:** 26
- **Heal loop ran:** true
- **Heal decision:** ESCALATED
- **Heal iterations:** 3
- **Heal reason:** max_iterations_reached
- **Heal remaining issues:** 1
- **Red team advisory:** disabled
- **Until-mergeable dispatched:** false
- **Test guard:** armed
- **Summary:** /automate now holds the PR claim (CLAIM.md v1) across an item's drain and gate. It writes one claim_holder per run. Phase and lane sessions carry the holder in their env. The claim is taken before every drain, re-drain and merge-parked gate, and asserted before gate-eval. A gate-eval PARK hands the PR over with release --parked; every other ending releases plainly. Three subtasks (f375979, 24f62d9, 2affc7e) and three heal rounds (beb2680, cf02347, eec0ef1). Round 3's reviewer returned PASS with one MEDIUM finding at the fix floor (the shared push-to-base test matcher). It was fixed in eec0ef1 on the final iteration and not re-reviewed, hence the escalation. Validation 2 (the live studio-sandbox run) is PENDING for the owner. The fragment is changelog only, with no version bump.

## Not verified
- **wave-build and the metadata push (no push to base)** — lane-coordinator paths; part 16 covered only the driver's done-termination trail and SYNC closeout. Later covered by heal W1z and P2. (subtask 1)
- **live claim guard + merge bot (requirement Validation 2)** — needs studio-sandbox and the installed hook (subtask 1)
- **assert exit 12, take with an unexpected exit, unrecognised release --parked answer** — branches implemented but not exercised by a leg (subtask 1)
- **a real lane / phase session under the installed claim guard** — hermetic stubs only (subtask 2)
- **skills/automate-loop/lanes.md and per-item-loop.md launch-env wording** — docs were subtask 3's lane (subtask 2)
- **Validation 2 live run: gate-park, bad-bot, safe-mode, other-bot-claimed, fresh-phase and --inline-phases items on studio-sandbox** — recorded PENDING for the owner (subtask 3)
- **the rendered skill prose read by a live /automate coordinator** — no live /automate run in this session (subtask 3)
