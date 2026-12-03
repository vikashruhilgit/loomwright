# Supervisor Job: The /automate coordinator runs one item per session

## Environment
- **Project:** automate-2026-12-03-052437/L2 (lane L2 of the `--parallel 2` run `automate-2026-12-03-052437`)
- **CLAUDE.md:** ✓ Found (fresh)
- **Git:** clean (0 files), branch: main
- **GitHub CLI:** ✓ Authenticated
- **Blockers:** 0 | **Warnings:** 0
- **Source requirement:** .supervisor/requirements/2026-12-03-104202-coordinator-runs-one-item-per-session.md
- **Base commit:** d80f013c9c0aa3de57308f83a0e385240fdbe0ac

## Feasibility

| # | Check | Verdict | Detail |
|---|-------|---------|--------|
| 1 | Tech Stack Compatibility | GO | Bash 3.2 + jq driver (`loomwright/scripts/automate-next-step.sh`); no new dependency |
| 2 | Dependency Availability | GO | Reads only `## Progress` lines the driver already writes (`checked off <item>`, `picked <item>`, `session_id <sid> (<item>) phase=driver`) |
| 3 | Architecture Fit | GO | A PICK-time stop beside the existing `coordinator_run` stop (`ns_coordinator_stop pick && return 0   # before the PICK lock`), same "writes nothing, lock not taken" shape |
| 4 | Scope vs Supervisor Capability | GO | One driver function + flag, one new test part, docs; single subtask |
| 5 | Hard Blockers | CAUTION | Needs files outside the requirement's Touches: a `changelog.d/` fragment and a `docs/evidence/` file (Validation 3). In a `--parallel 2` lane these are recorded `pending-coordinator` (Phase 6) |

**Overall Verdict:** CAUTION

## Task
**Goal:** Make `automate-next-step.sh` refuse, at PICK, to start a different Queue item in the same coordinator session that closed the previous item — a `{"do":"done","status":"stopped","stop":"same_session",…}` stop that writes nothing — unless the owner passes `--same-session`.

**Problem Statement:**
The owner running `/automate` needs each item's coordinator to start with a small context because the coordinator is the only long-lived session in the flow.
Currently, after a merged item the driver stops at `awaiting_go` and releases the run lock, but a `/automate --resume` typed in the same session picks the next item there, so that session keeps every earlier item's reasoning and tool output (median ~270k context per turn across 147 coordinator sessions; one session hit 1,100 calls and 4 compactions). The owner's "new coordinator session per item" rule exists only as habit.
Success looks like: a same-session resume prints the `same_session` stop and picks nothing; the same command in a new session picks the next item; `--same-session` is the explicit override.

**Design (fixed by this brief — the worker implements it, it does not re-decide it):**
- **"Previous item" (P) and "closed":** P is the item of the last `picked` line (`ns_last_picked`). P is *closed* when `## Queue` holds its row checked (`- [x] <P>`, with or without a `# skipped:` / `# abandoned:` comment). This covers EVERY close path, not only the driver's `checked off` Progress line: the driver's CHECK OFF (`ns_checkoff`, auto-merge), `--merge-parked` (`ns_mp_finish`), and `closeout`'s own `queue-checkoff` (`closeout: checked — - [x] <item>`), which is how a human-merged PR is closed in the default safe mode — by the merge watcher, or by RECONCILE's `ns_reconcile_merged`. No `picked` line ⇒ first item of the run ⇒ no check, no line.
- **"Next item" (N):** `ns_next_item`. The rule applies only when P is closed, N is non-empty and N ≠ P. P not closed (it parked: escalated, no-PR stop, any park) ⇒ N is P being re-picked ⇒ no check, no line. **N empty** (the Queue is resolved) ⇒ no check, no line: the run goes on to `picked` → `terminate` and ends `done` as today, even in the session that closed the last item.
- **Guards — the function's first lines, each ⇒ no check, no line:** not fresh phases (`ns_fresh || return 1` — under `--inline-phases` no `phase=driver` line is ever written, so without this guard the AC9 "skipped" line would land on every inline PICK, against the non-goal "No change to `--inline-phases`"); a lane (`ns_lane && return 1` — a lane runs one item; its coordinator is the `--parallel` run, which `coordinator_run` already governs).
- **"Closed" row match:** a Queue row whose text after `- [x] ` is exactly P, or P followed by whitespace and a `#` comment (the `# skipped: <reason>` / `# abandoned: <reason>` rows of `resume.md` §5) — reuse the comment-stripping `ns_next_item` already applies (`sed 's/[[:space:]][[:space:]]*#.*$//; s/[[:space:]]*$//'`) on the checked rows, never a whole-line `grep -qxF` that misses a commented row.
- **Coordinator session of P:** the session id of the LAST `session_id <sid> (P) phase=driver` line in `## Progress` (an item can span sessions; the last one is the session that drove it last). No such line ⇒ proceed and append ONE line `<ts> same-session check: skipped — no phase=driver session line for <P>`.
- **Decision:** that sid equals this call's `--session-id` and `--same-session` was not given ⇒ REFUSE; with `--same-session` ⇒ proceed and append ONE line `<ts> same-session: continuing <N> in session <sid> (owner passed --same-session)`; sid ≠ `--session-id` ⇒ proceed, no line. The stop is `{"do":"done","step":<the step>,"status":"stopped","stop":"same_session","run_file":…,"message":…}` — the message tells the owner to start a NEW Claude Code session and run `/automate --resume` there, and names `--same-session` as the override. Exit 0.
- **One function, two check points** (e.g. `ns_same_session_check <step>`):
  1. **Check A — at PICK entry**, in `ns_pick` right after `ns_coordinator_stop pick && return 0` and BEFORE `ns_claim_init` and the PICK lock. A `--parallel` coordinator run still stops `coordinator_run` first (unchanged). This catches every item already closed before this call (driver check-off, `--merge-parked`, a merge watcher's closeout, or an earlier call's RECONCILE). A refusal here writes NOTHING: no lock, no sidecar (`NS_NOSAVE=1` on a fresh start exactly as `ns_coordinator_stop` does), `## Status`, `## Queue`, `## Current`, `## Run Config` and `## Progress` byte-unchanged.
  2. **Check B — at the `budget` step entry** (after RECONCILE, trail-gate and trail-unstage, before the budget CLI call and before `picked`), for the case where P was still open at check A and THIS call's RECONCILE closed it (`ns_reconcile_merged` → `closeout`, the human-merge path). A refusal here keeps the close-out's own writes (they record a real merge) and adds nothing that starts the next item: no `picked` line, no new `## Current` item, no budget line; it ends the pass exactly as the ordinary post-close stop does — the `ns_awaiting_go` writes (`ns_status paused`, `current-set --pause-reason awaiting_go`, `ns_release`) — and prints the `same_session` stop instead of the park. The lock is not held afterwards.
- **Line writes happen under the PICK lock:** check A decides before the lock; the one `same-session…` line (override or skipped) is appended once the lock is held (at check B's position at the latest), through `ns_progress` wrapped in `ns_once` (idempotent). A "proceed" decision is held in the sidecar until `picked` consumes it (the `bg_out` budget-decision pattern), so check B does not re-decide it and a PICK reached on a later call of the same pass (e.g. after an `AUT-RESUME` answer) honours the `--same-session` its resume carried.
- **The `running` path:** after the driver's own CHECK OFF, `terminate` prints `{"do":"done","status":"running"}` and the coordinator's next call is `--start pick` in the same session. That call now meets check A and stops `same_session` (P is checked) unless `--same-session` is passed — so an unattended sequential run (`--mode auto-merge`, `--non-interactive`, `/loop`) runs one item per session unless the owner passes `--same-session`. This is the requirement's rule ("a `/loop`-driven resume in the same session counts as same session and needs `--same-session`"); the docs say it at the `running` row too.
- **`--inline-phases`:** the check does not run and writes nothing (the `ns_fresh` guard above) — `ns_driver_sid` writes no `phase=driver` line in that mode (`ns_fresh && ns_phase_sid_ok || return 0`), and the requirement's non-goal is "No change to `--inline-phases`". Documented as a limit in the docs below.
- **`--same-session`** is a per-invocation flag: parsed in the driver's argument loop (accepted on both the `<runfile>` form and the `--resume` entry), never persisted to `## Run Config`, and listed with the other flags `## Run Config` does not keep (`--notify`, `--non-interactive-fallback`, `--inline-phases`) that the owner re-passes on every `--resume`.

## Acceptance Criteria
- [ ] AC1 — Given a sequential fresh-phase run whose last closed item's `session_id <sid> (<item>) phase=driver` Progress line names `<sid>` equal to this call's `--session-id`, when the driver reaches PICK for a different next item, then it prints `{"do":"done","step":"pick","status":"stopped","stop":"same_session",…}` whose `message` tells the owner to start a new session and run `/automate --resume` there and names `--same-session`, and it picks nothing.
- [ ] AC2 — Given the same situation and `--same-session` passed, when the driver reaches PICK, then it picks the next item as today and `## Progress` gains exactly one `same-session: continuing <item> in session <sid> (owner passed --same-session)` line.
- [ ] AC3 — Given a `--resume` from a different session id, when the driver reaches PICK, then it picks as today and writes no `same-session` line.
- [ ] AC4 — Given the AC1 refusal at PICK entry (the previous item already closed before this call), when the run file is read, then `.supervisor/` is byte-unchanged (`## Queue`, `## Current`, `## Run Config`, `## Progress`, sidecar) and no `lock acquire` was recorded.
- [ ] AC4b — Given a safe-mode run whose previous item's PR was merged by a human and not yet closed out (Queue row still `- [ ]`, `## Current` naming it with its PR), and `/automate --resume` in the session whose `phase=driver` line drove it, when RECONCILE closes it out (`closeout` checks its row), then the driver prints the `same_session` stop before the `budget` step, `## Progress` has no new `picked` line, `## Current` still names the closed item (pause_reason `awaiting_go`, `## Status: paused`), the run lock is released, and the close-out's own lines remain.
- [ ] AC4c — Given the auto-merge path (`terminate` printed `{"do":"done","status":"running"}` after CHECK OFF), when the coordinator calls `--start pick` in the same session without `--same-session`, then it gets the `same_session` stop (AC1/AC4 apply); with `--same-session` it picks.
- [ ] AC5 — Given the first item of a new run (no `checked off` line), when PICK runs, then no refusal and no `same-session` line.
- [ ] AC6 — Given an item that parked without closing and a resume in the session that last drove it, which re-picks that same item, when PICK runs, then it proceeds with no `same-session` line.
- [ ] AC7 — Given a `--parallel` coordinator run (`## Run Config` `- parallel: N`), when the driver runs, then it still prints the `coordinator_run` stop (the same-session check never runs before it).
- [ ] AC8 — Given `--same-session`, when the owner re-runs `--resume` later, then the docs (`commands/automate.md` flag table + `--resume` row, `skills/automate-loop/SKILL.md` §1 "Flags", `skills/automate-loop/resume.md` step 5) list `--same-session` among the flags `## Run Config` does not keep and the owner re-passes; the driver never writes it to `## Run Config`.
- [ ] AC6b — Given the previous item was closed `# skipped:` (or `# abandoned:`) in the session whose `phase=driver` line drove it, when that session reaches PICK for the next item, then it gets the `same_session` stop (a commented `- [x]` row counts as closed).
- [ ] AC7b — Given the last Queue item was closed by RECONCILE in the session that drove it (no unchecked row left), when PICK continues, then the run ends `{"do":"done","status":"done"}` through `terminate` as today — never `same_session`.
- [ ] AC7c — Given an `--inline-phases` run (or a lane run file, `.supervisor/lane.json` present) whose previous item is closed, when PICK runs, then it picks as today and `## Progress` gains no `same-session` line.
- [ ] AC9 — Given no `phase=driver` line for the last closed item (an older run file), when PICK runs, then it proceeds and `## Progress` gains exactly one `same-session check: skipped — no phase=driver session line for <item>` line.
- [ ] AC10 — Given the validation steps, when `bash loomwright/scripts/test-automate-next-step.sh --part 18-same-session` runs, then the cases (same session refused at PICK entry, same session refused after RECONCILE closes a human-merged item, `running` → `--start pick` refused, `# skipped:` close refused, last item closed ⇒ `done`, `--inline-phases` and lane ⇒ no check, `--same-session` proceeds + line, different session proceeds, first item proceeds, same-item re-pick proceeds, missing driver line proceeds + line, parallel unchanged, a forged `same-session` `progress_note` refused `reserved_prefix`) all pass, and the full `bash loomwright/scripts/test-automate-next-step.sh --all` passes.
- [ ] AC11 — Given the running-system validation (requirement Validation 3), when a sandbox two-item run is driven through the real `automate-next-step.sh` (item 1 closed under session A, then `--resume` with session A, then `--resume` with session B), then a committed evidence file `docs/evidence/coordinator-one-item-per-session.md` contains the commands, the `same_session` stop JSON from session A and the `picked <item 2>` line from session B, under the column-0 line `Verdict: PASS for 2026-12-03-104202-coordinator-runs-one-item-per-session Validation 3`, and the PR body links to it. If a real two-session `/automate` cannot be run by the worker, the file says exactly what was run instead.
- [ ] AC12 — Given `bash scripts/ci-local.sh --affected`, when it runs, then it passes — including `check-token-budget.sh` (if `commands/automate.md` or the `automate-loop` skill grows past its ceiling, `loomwright/docs/prompt-token-budgets.json` and the mirror rows in `loomwright/docs/ARCHITECTURE_CONTRACTS.md` §"Prompt Token Budgets" are re-baselined to measured + ~10%) and the doc-mirror part `07-doc-mirror`.
- [ ] AC13 — Given this is a `--parallel` lane PR, when it is opened, then it carries a `changelog.d/coordinator-one-item-per-session.md` fragment (`<!-- bump: minor -->`) and does NOT run `scripts/bump-version.sh` (the wave PR folds it).

## Scope widening
- docs/evidence/coordinator-one-item-per-session.md
- accepted: AUT-OVERLAP 2026-12-03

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

## File Impact Map

| Group | Files to Modify (lines at base) | Files to Create | Confidence |
|-------|----------------|-----------------|------------|
| driver | `loomwright/scripts/automate-next-step.sh` (4447 — appended: the driver is the sole reader/writer of the run file at PICK and the check is one function beside its sibling `ns_coordinator_stop`; splitting it out would need the driver's private state helpers `st`/`ns_section`/`ns_emit`) | — | HIGH |
| tests | `loomwright/scripts/test-automate-next-step.sh` (3028 — registration only: `TNS_PARTS`, `TNS_GROUPS` group 4, one `pg_want 18-same-session` source line; no leg functions added here) | `loomwright/scripts/test-automate-next-step.d/18-same-session.sh` (the new part: its own leg functions and the seven cases — the home for every new test) | HIGH |
| docs | `loomwright/skills/automate-loop/SKILL.md` (343), `loomwright/skills/automate-loop/resume.md` (70), `loomwright/commands/automate.md` (126), `loomwright/docs/result-schemas/automate-run.md` (180) | — | HIGH |
| budgets | `loomwright/docs/prompt-token-budgets.json` (82), `loomwright/docs/ARCHITECTURE_CONTRACTS.md` (1052 — only the `automate` / `automate-loop` mirror rows in §"Prompt Token Budgets", and only if measured size passes the ceiling) | — | MEDIUM |
| release + evidence | — | `changelog.d/coordinator-one-item-per-session.md`, `docs/evidence/coordinator-one-item-per-session.md` | HIGH |

> **Validator-owned surfaces:** `check-token-budget.sh` (command/skill ceilings — `prompt-token-budgets.json` + the ARCHITECTURE_CONTRACTS mirror rows), `check-doc-currency.sh`, and `test-automate-next-step.d/07-doc-mirror.sh` (the schema doc's step list / `do` enum vs the driver — no new step arm or `do` value is added, so it stays green unchanged) are folded into the map above.

**Total estimated files:** 8 modify + 3 create

## Touched-file invariants

> Grounded at base `d80f013c9c0aa3de57308f83a0e385240fdbe0ac`. Every worker re-checks the entries for the files in its lanes before hand-back.

- **`loomwright/scripts/automate-next-step.sh`** — keep: the parallel stop runs first and unchanged — `ns_coordinator_stop pick && return 0   # before the PICK lock: every entry that reaches PICK (--start pick included)`; the new check sits after it and before `ns_claim_init; [ -n "$NS_EMIT" ] && return 0`, so a refusal never acquires the lock; check B sits at the top of `ns_budget()` (before `ns_lane && { NEXT=picked; return 0; }` and the `automate-budget.sh" fit` call) and reuses the `ns_awaiting_go` writes verbatim (`ns_status paused || return 1`, `ns_call_writer current-set "$RF" --pause-reason awaiting_go || return 1`, `ns_release`) but emits the `same_session` `done` instead of `ns_emit_park`; keep the fresh-start no-save idiom `if [ "${NS_FRESH_RESUME:-0}" = 1 ] || [ "${first_arm:-0}" = 1 ]; then NS_NOSAVE=1; fi` for the new stop. keep: the run file is written only through the helpers (`ns_progress() { ns_call_writer progress-append "$RF" "$1"; }`), never by direct `echo >>`. keep: unknown flags still exit 2 (`-*) ns_die2 "unknown option '$1'" ;;`) — add the `--same-session)` arm above it. keep: `ns_cheap_persist` writes no `## Run Config` cheap line for an instruction issued before the lock — extend its exclusion `.stop == "coordinator_run"' >/dev/null 2>&1 && return 0` with `or .stop == "same_session"` so the refusal stays byte-neutral. reuse: `ns_last_picked`, `ns_next_item`, `ns_section '## Progress'`, `ns_once`, `ns_emit done pick`, `ns_ts`, `ns_strip_ts` — no new Progress parser. mirror: the driver-line format the reader matches is the writer's own — `ns_progress "$(ns_ts) session_id $SID ($ITEM) phase=driver"`; the check-off writer `ns_progress "$(ns_ts) checked off $ITEM — merged $PR; remaining: $n"`. keep: the reserved-prefix list `NS_RESERVED_PREFIXES='picked` — add `same-session` so a report's free-text `progress_note` cannot forge the new lines (R12 `leg_reader_prefixes` must stay green). keep: Bash 3.2-safe (no `${arr[@]}` on an empty array under `set -u`, no GNU-only flags). update the header usage lines `#   automate-next-step.sh --resume <automate_dir> [--run <run_id>|latest] --session-id <sid> [same flags]` / the flag list to name `--same-session`. pinned by: `loomwright/scripts/test-automate-next-step.d/07-doc-mirror.sh` (`one of the driver's \`case\` arms:` — no new arm is added), `loomwright/scripts/test-automate-next-step.sh` `leg_coordinator` (`.stop == "coordinator_run"`) and `leg_reader_prefixes`, `leg_stops` (`run_done — ## Status: done; nothing to pick — nothing written`).
- **`loomwright/scripts/test-automate-next-step.sh`** — keep: `TNS_PARTS` and `TNS_GROUPS` are the ONE map and must agree (`a part in no group, a missing / extra pool entry or an unknown argument fails here`) — add `18-same-session` to both (group 4) and one `pg_want 18-same-session` source line in base order after `17-usage-budget`; keep the trailer check `[ "$TNS_DONE" = "$PG_SEL" ] || no "parts sourced`. reuse: `new_scratch`, `snapshot`, `ns_call`, `"$CASE_DIR/rec.log"`'s `lock acquire ` record, `P_SID`, `ok`/`no`, `LEG_MSG` — the new part's legs use these, never a second harness. The new part file starts with the re-entry guard `if [ "${BASH_SOURCE[0]}" = "$0" ]; then exec "${BASH:-bash}" "$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)/test-automate-next-step.sh" --part <part>; fi` like `17-usage-budget.sh`.
- **`loomwright/docs/result-schemas/automate-run.md`** — mirror: the `done` row's `status: "stopped"` list and the "**`done` also carries:**" bullet (`at \`step: "rebuild"\` / \`"pick"\` \`stop: "coordinator_run"\``) gain `stop: "same_session"` at `step: "pick"` / `"budget"` with `run_file` and `message`; the `done` row's `status: "running"` = go to the next PICK` text and its next-call cell gain that a same-session `--start pick` after a closed item stops `same_session` unless `--same-session`; the usage line (`[--inline-phases] [--owner-command <cmd>]`) gains `[--same-session]`. The `do` enum and step list are unchanged (07-doc-mirror pins them).
- **`loomwright/skills/automate-loop/SKILL.md`** / **`resume.md`** / **`loomwright/commands/automate.md`** — mirror: every restated "re-pass the ones `## Run Config` does not keep" list names `--same-session` in the same change (SKILL.md §1 item 3 `re-pass the ones \`## Run Config\` does not keep (\`--notify\`, \`--non-interactive-fallback\`, and \`--inline-phases\``; resume.md step 5 `\`## Run Config\` does NOT store \`--notify\` / \`--non-interactive-fallback\``; automate.md `--resume` row `Re-pass non-persisted flags (\`--notify\`, \`--inline-phases\`)`); SKILL.md §1 item 1 (`never picked in the primary: on continue the driver answers`) gains the `same_session` stop sentence, and §1 item 2's `done` handling (the `running` → `--start pick` instruction) notes the same-session stop. pinned by: `check-token-budget.sh` ceilings (`.commands.automate`, `.skills["automate-loop"]`).

## Closed enumerations touched

> Sibling grep at base `d80f013`: `git grep -c 'coordinator_run' -- . ':!CHANGELOG.md' ':!.supervisor'` → 19 hits in 6 files.

- **`same_session`** (sibling: `coordinator_run`, a `done`/`stopped` `stop` value) — must be named in:
  - `loomwright/scripts/automate-next-step.sh` — `ns_cheap_persist`'s pre-lock stop exclusion (`.stop == "coordinator_run"`) — extend; the emitter itself — new.
  - `loomwright/docs/result-schemas/automate-run.md` — the `done` row's `stopped` list and "`done` also carries" bullet — extend.
  - `loomwright/skills/automate-loop/SKILL.md` — §1 item 1's stop sentence — extend.
  - `loomwright/scripts/test-automate-next-step.sh` / `test-automate-next-step.d/04-pick-resume.sh` — `leg_coordinator` assertions for the parallel stop — no change: they assert the coordinator stop only; the new cases live in `18-same-session.sh`.
  - `docs/evidence/automate-speed-baseline.md` — historical evidence — no change: a dated record, not a closed list.
- **`same-session`** (sibling: `picked`, a reserved `## Progress` prefix) — must be named in:
  - `loomwright/scripts/automate-next-step.sh` — `NS_RESERVED_PREFIXES='picked` list — extend.

## Pin mutations

| Pin | Mutation (one line, applied to the code the pin protects) |
|-----|-------------------------------------------------------------|
| `test-automate-next-step.d/18-same-session.sh` — same session refused at PICK entry (`stop == "same_session"`, `.supervisor/` unchanged, no `lock acquire`) | delete `ns_same_session_check pick && { ns_same_session_stop pick; return; }` in `loomwright/scripts/automate-next-step.sh` |
| `test-automate-next-step.d/18-same-session.sh` — same session refused after RECONCILE closes a human-merged item (no new `picked` line) | delete `ns_same_session_check budget && { ns_same_session_stop budget; return; }` in `loomwright/scripts/automate-next-step.sh` |
| `test-automate-next-step.d/18-same-session.sh` — `--same-session` proceeds + one `same-session: continuing` line | delete `--same-session) SAMESESS=1; shift ;;` in `loomwright/scripts/automate-next-step.sh` (the flag becomes an unknown option ⇒ exit 2) |
| `test-automate-next-step.d/18-same-session.sh` — same-item re-pick proceeds (P parked, row `- [ ]`; and another row first, N ≠ P) | delete `ns_ss_closed "$p_item" \|\| return 1` in `loomwright/scripts/automate-next-step.sh` |
| `test-automate-next-step.d/18-same-session.sh` — `# skipped:` close refused | delete `# ss: a commented row is closed` in `loomwright/scripts/automate-next-step.sh` (the comment-stripping `sed` on the checked rows) |
| `test-automate-next-step.d/18-same-session.sh` — different session proceeds | flip `[ "$d_sid" = "$SID" ]` → `[ -n "$d_sid" ]` in `loomwright/scripts/automate-next-step.sh` |
| `test-automate-next-step.d/18-same-session.sh` — first item proceeds | delete `[ -n "$p_item" ] \|\| return 1` in `loomwright/scripts/automate-next-step.sh` |
| `test-automate-next-step.d/18-same-session.sh` — last item closed ⇒ `done` | delete `[ -n "$n_item" ] \|\| return 1` in `loomwright/scripts/automate-next-step.sh` |
| `test-automate-next-step.d/18-same-session.sh` — `--inline-phases` ⇒ no `same-session` line | delete `ns_fresh \|\| return 1` in `loomwright/scripts/automate-next-step.sh` |
| `test-automate-next-step.d/18-same-session.sh` — forged `same-session` `progress_note` refused `reserved_prefix` | flip `same-session'` → `'` in `loomwright/scripts/automate-next-step.sh` (the reserved-prefix entry, last in `NS_RESERVED_PREFIXES`) |
| `test-automate-next-step.d/18-same-session.sh` — missing driver line proceeds + `same-session check: skipped` line | delete `[ -n "$d_sid" ] \|\| note="same-session check: skipped` in `loomwright/scripts/automate-next-step.sh` |
| `test-automate-next-step.d/18-same-session.sh` — parallel run still `coordinator_run` | flip `ns_coordinator_stop pick && return 0   #` → `ns_same_session_check pick && { ns_same_session_stop pick; return; }; ns_coordinator_stop pick && return 0   #` in `loomwright/scripts/automate-next-step.sh` (the new call moved above the coordinator stop) |
| `test-automate-next-step.d/18-same-session.sh` — the next row names P again (a duplicate row: N = P) proceeds | delete `[ "$n_item" != "$p_item" ] \|\| return 1` in `loomwright/scripts/automate-next-step.sh` |
| `test-automate-next-step.d/18-same-session.sh` — A→B→A: the returning session's driver line is written again, so its PICK after the close stops `same_session` (SS14) | flip `[ "$(ns_ss_driver_sid "$ITEM")" = "$SID" ] && return 0` → `grep -qF " session_id $SID ($ITEM) phase=driver" < <(ns_section '## Progress') && return 0` in `loomwright/scripts/automate-next-step.sh` (the once-per-session writer) |
| `test-automate-next-step.d/18-same-session.sh` — A→B→A where A returns only to report the drain: its driver line is written on the DRAIN report (SS14 `report`) | delete `ns_driver_sid || return 1   # ss: the drain reporter` in `loomwright/scripts/automate-next-step.sh` |

(Literal names updated to the names the worker wrote: `ns_same_session_check`, `ns_same_session_stop`, `ns_ss_closed`, `SAMESESS`, `p_item`, `n_item`, `d_sid`.)

## Subtask Structure

| # | Title | Criteria | Est. Files (modify/create) | Skills | Status |
|---|-------|----------|---------------------------|--------|--------|
| 1 | Same-session PICK stop + `--same-session` override, tests, docs, evidence | AC1–AC13 | 8 modify, 3 create | `skills/automate-loop/SKILL.md`, `skills/unit-testing/SKILL.md` | LAUNCHABLE |

### Subtask Contracts

```yaml
# Subtask 1
provides:
  - {kind: "symbol", path: "loomwright/scripts/automate-next-step.sh", name: "same_session"}
  - {kind: "symbol", path: "loomwright/scripts/automate-next-step.sh", name: "--same-session"}
  - {kind: "file", path: "loomwright/scripts/test-automate-next-step.d/18-same-session.sh"}
  - {kind: "symbol", path: "loomwright/scripts/test-automate-next-step.sh", name: "18-same-session"}
  - {kind: "symbol", path: "loomwright/docs/result-schemas/automate-run.md", name: "same_session"}
  - {kind: "symbol", path: "loomwright/skills/automate-loop/SKILL.md", name: "--same-session"}
  - {kind: "symbol", path: "loomwright/skills/automate-loop/resume.md", name: "--same-session"}
  - {kind: "symbol", path: "loomwright/commands/automate.md", name: "--same-session"}
  - {kind: "file", path: "changelog.d/coordinator-one-item-per-session.md"}
  - {kind: "file", path: "docs/evidence/coordinator-one-item-per-session.md"}
requires: []
lanes:
  - "loomwright/scripts/automate-next-step.sh"
  - "loomwright/scripts/test-automate-next-step.sh"
  - "loomwright/scripts/test-automate-next-step.d/18-same-session.sh"
  - "loomwright/skills/automate-loop/SKILL.md"
  - "loomwright/skills/automate-loop/resume.md"
  - "loomwright/commands/automate.md"
  - "loomwright/docs/result-schemas/automate-run.md"
  - "loomwright/docs/prompt-token-budgets.json"
  - "loomwright/docs/ARCHITECTURE_CONTRACTS.md"
  - "changelog.d/coordinator-one-item-per-session.md"
  - "docs/evidence/coordinator-one-item-per-session.md"
external_requires:
  - "jq (already required by the driver)"
```

## Parallelism Analysis

### Dependency Graph
```
Subtask 1 (independent)
```

### File Overlap Matrix

| Group A | Group B | Overlapping Files | Serialize? |
|---------|---------|-------------------|------------|
| Subtask 1 | — | none | NO |

### Batch Plan
- **Batch 1:** Subtask 1
- **Recommended workers:** 1
- **Estimated batches:** 1

## Skill References

| Subtask | Skills |
|---------|--------|
| 1 | `skills/automate-loop/SKILL.md` (§1 driver contract, `resume.md`), `skills/unit-testing/SKILL.md` |

## Risk Assessment

| Risk | Impact | Mitigation |
|------|--------|------------|
| Needs files outside the requirement's Touches (`changelog.d/coordinator-one-item-per-session.md`, `docs/evidence/coordinator-one-item-per-session.md`) — source: "Feasibility (Phase 2.5)" | MEDIUM | Launch Pad Phase 6 records both in a `## Scope widening` section (`- decision: pending-coordinator`) before save, for the coordinator's scope re-gate; both are release/evidence files with no behaviour |
| Owners who drive a run with `/loop` in one session are refused until they add `--same-session` | MEDIUM | The stop's `message` names the flag; the docs list it among the re-passed flags |
| `--inline-phases` runs get no same-session check (no `phase=driver` line exists there) | MEDIUM | Deliberate: the requirement's non-goal is "No change to `--inline-phases`"; the docs state the limit in the same sentence that introduces the stop |
| A `--same-session` given on the `--resume` call but not on the answer call of an `AUT-RESUME` ask that reaches PICK later | MEDIUM | The decision/flag is held in the sidecar until `picked` consumes it (the `bg_out` pattern); a test case covers the flag on the resume call |
| The refusal accidentally writes (sidecar save, cheap line, claim record) and breaks AC4 | HIGH | The check runs before `ns_claim_init` and the lock; `NS_NOSAVE=1` on fresh starts; `ns_cheap_persist` excludes `same_session`; the test asserts `snapshot` equality and no `lock acquire` |
| A RECONCILE close-out (owner merged the PR by hand, no watcher ran) closes the previous item AFTER check A ran | HIGH | Check B at the `budget` step re-applies the rule after RECONCILE; "closed" is read from the Queue's `- [x]` row, which every close path writes (driver CHECK OFF, `--merge-parked`, `closeout`'s `queue-checkoff`) — never from the driver-only `checked off` Progress line. Covered by AC4b and its test case |
| Unattended sequential runs (`--mode auto-merge`, `--non-interactive`, `/loop`) now stop after every item: `terminate`'s `{"do":"done","status":"running"}` → same-session `--start pick` meets check A | MEDIUM | Intended by the requirement (same session ⇒ refuse unless `--same-session`); the `running` row of the `do` table, SKILL.md §1's loop text and the flag docs say so and name `--same-session`. Covered by AC4c |
| Token budget for `commands/automate.md` (ceiling in `prompt-token-budgets.json`) | LOW | Keep the doc edits to one clause each; re-baseline + mirror row only if `check-token-budget.sh` fails |

## Configuration
- **Workers:** 1
- **Mode:** single-agent
- **Estimated batches:** 1
- **Base Branch:** main

## Handoff
```
/supervisor job: .supervisor/jobs/pending/2026-12-03-coordinator-runs-one-item-per-session.md
```

## Outcome
- **Status:** completed
- **Completed:** 2026-12-03T09:49:26Z
- **PR:** https://github.com/vikashruhilgit/loomwright/pull/1081
- **Branch:** feature/coordinator-runs-one-item-per-session
- **Files changed:** 11
- **Heal loop ran:** true
- **Heal decision:** PASS
- **Heal iterations:** 1
- **Red team advisory:** disabled
- **Until-mergeable dispatched:** false
- **Test guard:** armed
- **Summary:** The same_session stop is in at PICK entry, where it writes nothing, and at the budget step after a RECONCILE close-out, together with the per-invocation --same-session override, test part 18, docs, a changelog fragment and sandbox evidence. Heal round 1 fixed two MEDIUM findings in c36a771: the A->B->A driver-line writer/reader mismatch and the SS3 precondition. Round 2 passed. Three findings were dismissed (two drift, one below the floor) and posted as a marker comment. Ground truth 2/2 pass; required CI green; risk classification high_risk=true (advisory).

## Not verified
- **A real two-session /automate run in Claude Code** — the worker cannot open a second Claude Code session; the sandbox used two --session-id values through the real driver (subtask 1)
- **PR body link to docs/evidence/coordinator-one-item-per-session.md (AC11)** — the worker opened no PR; the Supervisor's PR body links it under ## Evidence (subtask 1)
