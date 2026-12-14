# Supervisor Job: A killed Supervisor phase resumes its saved brief instead of re-planning

## Environment
- **Project:** ~/studio-work/loomwright-lanes/automate-2026-12-09-005520/L14
- **CLAUDE.md:** ✓ Found (fresh)
- **Git:** clean (0 files), branch: main
- **GitHub CLI:** ✓ Authenticated
- **Blockers:** 0 | **Warnings:** 0
- **Source requirement:** .supervisor/requirements/2026-11-21-052813-killed-supervisor-phase-resumes-instead-of-replanning.md
- **Base commit:** 9ddbcc2900a405d22216cf20e0a30d2d64e7acf8

## Feasibility

| # | Check | Verdict | Detail |
|---|-------|---------|--------|
| 1 | Tech Stack Compatibility | GO | bash 3.2-safe shell + awk in the existing driver; no new tool |
| 2 | Dependency Availability | GO | nothing new; `automate-lanes.sh lane-req-carry` / `lane-req-drift` already exist |
| 3 | Architecture Fit | GO | routing stays in `automate-next-step.sh` (`ns_picked` / `ns_checkpoint_task`), the one authority for re-pick routing; Supervisor's own `--continue` is unchanged (requirement non-goal) |
| 4 | Scope vs Supervisor Capability | GO | ~8 files, well under the `context-bound` bound; one worker |
| 5 | Hard Blockers | CAUTION | Validation 4 asks for a real killed Supervisor phase session in a sandbox repo; producing and killing a live phase session is costly and may not be reproducible inside one worker session (see Risk Assessment) |

**Overall Verdict:** CAUTION

## Task
**Goal:** When an `/automate` item's Supervisor phase dies with no PR, a re-pick resumes that Supervisor run on the brief it already has — `--continue task: <id>` when the brief is in `.supervisor/jobs/in-progress/`, `job: <brief>` when it never left `.supervisor/jobs/pending/` — names the resume in `## Progress`, re-plans with a stated reason when the brief is gone, and parks after a bounded number of died resumes.

**Problem Statement:**
An owner running `/automate` (lanes or sequential) needs a killed Supervisor phase to keep its finished subtasks because a killed phase is a normal event (machine sleep, rate limit, owner stop).
Currently (base 9ddbcc29) `ns_checkpoint_task` already accepts a no-PR `phase_died` line and resumes with `--continue` when the brief named by the save before it is in `jobs/in-progress/` (commit d399c3f7). Four gaps remain: (1) a Supervisor phase that died before Supervisor INIT moved its brief out of `jobs/pending/` re-plans from a fresh Launch Pad; (2) a resume writes no `## Progress` line naming the died phase it resumes; (3) when the brief is in `done/` / `failed/` / gone, the re-plan happens silently with no reason line; (4) nothing bounds a resume that keeps dying, so an item can loop. Also, `ns_checkpoint_task` accepts ANY last no-PR `phase_died` line, so a Launch Pad phase that died in a later segment inherits (via the cross-segment `rb`) an earlier segment's brief that is still in `jobs/in-progress/` and resumes it instead of re-planning.
Success looks like: every died-Supervisor re-pick either resumes on the existing brief with one named line, re-plans with one named reason line, or parks `no_pr_stop` with reason `phase_died_resume_limit` after the bound — and a died Launch Pad phase, the PR-adopt path, a newer save and checkpoints all behave as today.

**Design (decided here; the worker implements it as stated):**
- **Died Supervisor phase vs died Launch Pad phase:** a no-PR `ran /autonomous — no PR: phase_died (` line is a died *Supervisor* phase only when the SAME `picked` segment holds, before it, the RUN line `ns_run` writes before every fresh Supervisor spawn — `auto_review suppressed (backup <run>.config-backup.json) — running the supervisor phase` (both its `(fresh session)` and its `(fresh session, --continue task: …` forms). A Launch Pad phase never writes that line, so a died line whose segment lacks it is a died Launch Pad phase ⇒ re-plan as today, no new line. (`ns_plan_result` writes the no-PR `phase_died` line only when it found no brief; when its ls-diff finds one it writes `launch-pad saved` instead — confirmed at base.) The brief a died Supervisor phase ran on is the LATEST brief record across the item's segments: `launch-pad saved <brief>`, `brief resumed <brief> — …`, or the new `died phase resumed <brief> — …` (today's cross-segment `rb`, extended to the two resumed forms) — so a checkpoint → `--continue` re-pick → died chain (whose re-pick segment writes no brief record, only the `--continue` RUN line) still resumes. The task is still the died line's `--continue task: <id>` when it names one, else that brief's basename. Checkpoint / `supervisor_checkpoint` lines keep today's behaviour unchanged.
- **Bound:** at most **2** died resumes per saved brief. Count = the `died phase resumed ` lines for this item (across all its `picked` segments) after its last `launch-pad saved` line (or `scope re-gate released (revise` line). Checkpoint resumes do not count.
- **New `## Progress` lines (pinned wording; each written once via `ns_once`, in the re-pick's segment, after the `picked` line):**
  - resume: `<ts> died phase resumed <brief> — <how>; the Supervisor phase died with no PR (<the died line's parenthetical, clipped to ~160 chars>); died resume <k> of 2` where `<how>` is `--continue task: <id> (brief in .supervisor/jobs/in-progress/)` or `job: <brief> (brief still in .supervisor/jobs/pending/)`, and `<brief>` is the brief's current repo-relative path.
  - not resumed: `<ts> died phase not resumed — <brief> is <in .supervisor/jobs/done/ | in .supervisor/jobs/failed/ | in neither .supervisor/jobs/pending/ nor .supervisor/jobs/in-progress/>; re-planning with Launch Pad`.
  - limit park: `<ts> parked no_pr_stop — phase_died_resume_limit; <brief> died again after 2 died resumes` via `ns_run_park` (pause_reason `no_pr_stop`, run lock released, a `park` instruction whose message names the reason and `ns_no_pr_stop_next`'s remedy).
- **After the limit park**, the next re-pick (the owner's `--resume`, or a lane's coordinator `defer`) treats that park line like a later save: no resume, a fresh Launch Pad (the owner's return is the remedy, as for any gate stop). `phase_died_resume_limit` joins `ns_no_pr_class`'s `gate` list (no requirement cksum on its line, so `ns_no_pr_stop_unchanged` never holds the re-pick).
- **`ns_checkpoint_task` itself applies the new rules to `phase_died` lines** (directly, or by delegating to the new helper), because `ns_picked`'s `if ns_fresh && [ -z "$(ns_checkpoint_task)" ]; then` and `ns_run`'s `cont="$(ns_checkpoint_task)"` both read it: for a no-PR `phase_died` last RUN it returns a task only when that line's segment holds the Supervisor RUN line above (else empty: a died Launch Pad phase), takes the brief from the latest brief record across segments, and it returns empty when a `parked no_pr_stop — phase_died_resume_limit` line follows that died line (the limit park ends the resume, like a later save). Checkpoint / `supervisor_checkpoint` lines keep today's cross-segment `rb` carry unchanged.
- **Routing:** `ns_picked` (fresh phases only — `--inline-phases` never produces `phase_died`) consults one new helper (e.g. `ns_died_resume`) that classifies the item's last RUN: `continue` / `pending` / `gone:<where>` / `limit` / none. `continue` keeps today's `ns_checkpoint_task` → `ns_run` `--continue` spawn; `pending` writes the resume line; `ns_segment_brief` gains a `died phase resumed ` clause beside its `brief resumed ` one (brief = the token after the prefix, cut at the first space), so it reads that line as this segment's brief and `ns_run` spawns `/loomwright:supervisor job: <pending brief>`; (`ns_run` reads `st plan_brief` before `ns_segment_brief`; the worker confirms that state key cannot still hold an earlier pass's brief at a re-pick — the driver resets its state with `NS_STATE='{}'` on fresh entries — and a leg pins it); `gone:*` writes the not-resumed line then `NEXT=plan`; `limit` parks. A lane carries the save's requirement version into the new segment (`ns_req_version_carry`, as the checkpoint path does today) for BOTH `continue` and `pending`, so RUN's drift check reads `same` on an unchanged requirement and still parks on drift.
- **Supersede rules unchanged:** a `launch-pad saved` line or a `scope re-gate released (revise` line after the died line is a newer plan and wins (no resume, no new line); a no-PR `phase_died` line that the PR-adopt path handles (`ns_died_line_pr` / `ns_died_head_pr` in RECONCILE) is adopted exactly as today.

## Acceptance Criteria
- [ ] Given an item whose last `ran /autonomous` line is a no-PR `phase_died` line written after a `launch-pad saved <brief>` line in the same `picked` segment, and `<brief>`'s basename is in `.supervisor/jobs/in-progress/`, when the item is picked again (fresh phases), then the driver spawns `/loomwright:supervisor --continue task: <id>` (no `launch-pad` spawn), and exactly one `died phase resumed <brief> — --continue task: <id> …; died resume 1 of 2` line is written in the new segment.
- [ ] Given the same died Supervisor phase but `<brief>` is still in `.supervisor/jobs/pending/` (died before Supervisor INIT moved it), when the item is picked again, then the driver spawns `/loomwright:supervisor job: <brief>` on that same saved brief (no `launch-pad` spawn) and writes one `died phase resumed <brief> — job: <brief> …` line.
- [ ] Given the resumed run, when the driver spawns it, then it is Supervisor's existing `--continue task: <id>` form (in-progress case), so finished subtasks are skipped by Supervisor's existing resume; the driver adds no subtask bookkeeping of its own.
- [ ] Given a lane (`ns_lane`) resumed this way (either case), when its RUN step starts, then `ns_req_version_carry` has written the save's requirement version into the new segment and the RUN drift check runs before the driver line: an unchanged requirement runs, a changed one parks `scope_hold — requirement drift <old>..<new> (<item>); …` and spawns nothing.
- [ ] Given a no-PR `phase_died` line whose own `picked` segment has NO `auto_review suppressed (backup …) — running the supervisor phase` line before it (a died Launch Pad phase) — including when an EARLIER segment saved a brief that is in `jobs/pending/` or `jobs/in-progress/` — when the item is picked again, then it re-plans with the `launch-pad` spawn exactly as today and writes no died-resume line.
- [ ] Given a checkpointed item re-picked into a `--continue task: <id>` Supervisor phase (its segment has the `running the supervisor phase (fresh session, --continue task: <id> …` line and no brief record), and that resumed phase then dies with no PR, when the item is picked again, then the driver spawns `--continue task: <id>` again and writes `died phase resumed <brief> — --continue task: <id> …; died resume 1 of 2` (never a Launch Pad re-plan).
- [ ] Given a Supervisor phase that died after opening a PR, when RUN-record or RECONCILE runs, then today's adopt path (`ns_died_pr` / `ns_died_line_pr` / `ns_died_head_pr`) applies unchanged and every existing adopt test still passes.
- [ ] Given a `launch-pad saved` line (or a `scope re-gate released (revise` line) later than the died line, when the item is picked again, then the newer plan wins as today: no resume, no died-resume line.
- [ ] Given the died line's brief is in `.supervisor/jobs/done/`, `.supervisor/jobs/failed/`, or in no jobs folder, when the item is picked again, then the driver spawns `launch-pad` and writes exactly one `died phase not resumed — <brief> is <where>; re-planning with Launch Pad` line naming that location.
- [ ] Given an item that already has 2 `died phase resumed` lines for its current saved brief and whose last RUN is again a no-PR `phase_died` line, when the item is picked again, then nothing is spawned, the run parks `no_pr_stop` with the line `parked no_pr_stop — phase_died_resume_limit; <brief> died again after 2 died resumes`, and the next re-pick after that park spawns `launch-pad` (a fresh plan), never a third resume.
- [ ] Given every existing checkpoint, `supervisor_checkpoint`, adopt and died-continue case in `loomwright/scripts/test-automate-next-step.sh` and its `.d/` parts (including `leg_fresh_died_continue` F4d, `10-mutants-pick-fresh.sh` mutant 9e and `05-fresh-phases.sh`'s `died_mutant continue-off`), when the suite runs, then all still pass (a mutant whose anchor text moved is re-anchored in the same change, never deleted).
- [ ] Given the new test part `loomwright/scripts/test-automate-next-step.d/24-died-phase-resume.sh`, when it runs, then it asserts each case above (in-progress ⇒ `--continue`; pending ⇒ `job:`; checkpoint → `--continue` re-pick → died ⇒ `--continue` + `died resume 1 of 2`; died Launch Pad (no Supervisor RUN line in its segment, an earlier segment's brief in `jobs/in-progress/`) ⇒ plan, no line; later save ⇒ plan; done/failed/gone ⇒ plan + the reason line; 2 prior resumes ⇒ the `phase_died_resume_limit` park (and `_lanes_no_pr_stop_cause` on that run file prints exactly `phase_died_resume_limit`), then a plan — with the brief still in `jobs/in-progress/`, so `ns_checkpoint_task` must also return empty; a lane resume ⇒ carried version + drift check) and carries a mutant per new guard (see `## Pin mutations`) that turns its leg red.
- [ ] Given Validation 4 of the requirement (a real killed Supervisor phase), when it is run in a sandbox repo, then a committed evidence file `docs/evidence/killed-supervisor-phase-resumes.md` contains the commands run, the run file's `## Progress` lines before and after `--resume`, the spawn the driver printed, and the declared line `Verdict: PASS for 2026-11-21-052813-killed-supervisor-phase-resumes-instead-of-replanning Validation 4` (column 0, outside any fence) above that output — or, if a live killed phase could not be produced, the file says so plainly, records what WAS run, and carries no PASS verdict line; and the PR body links to it.
- [ ] Given the change, when `bash scripts/ci-local.sh --affected` runs, then it passes (including `check-token-budget.sh`, `test-loop-inventory.sh` and `test-citation-drift.sh`), `loomwright/docs/prompt-token-budgets.json` is unchanged, and a `changelog.d/killed-supervisor-phase-resumes.md` fragment exists (`bash scripts/check-version-bump.sh` passes; a lane PR carries the fragment only and never bumps).
- [ ] Given `skills/automate-loop/per-item-loop.md` and `docs/loop-inventory/automate-loop.md`, when the change lands, then both state the died-Supervisor resume (in-progress `--continue`, pending `job:`, not-resumed reason line, the bound of 2 and the `phase_died_resume_limit` park) in the same change as the driver, `phase_died_resume_limit` is listed with the gate stops in per-item-loop's `no_pr_stop` bullet, and per-item-loop.md grows by no more than ~1.2 KB.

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
| driver | `loomwright/scripts/automate-next-step.sh` (5771 — the single authority for re-pick routing: `ns_picked`, `ns_checkpoint_task`, `ns_segment_brief`, `ns_no_pr_class` live here; the new helper sits beside `ns_checkpoint_task`) | — | HIGH |
| tests | `loomwright/scripts/test-automate-next-step.sh` (3239 — only registers the new part in `TNS_PARTS`, `TNS_GROUPS` and a `pg_want 24-died-phase-resume` line; no legs appended), `loomwright/scripts/test-automate-next-step.d/10-mutants-pick-fresh.sh` (137 — only if mutant 9e's anchor text moves), `loomwright/scripts/test-automate-next-step.d/05-fresh-phases.sh` (50 — only if `died_mutant continue-off`'s anchor text moves) | `loomwright/scripts/test-automate-next-step.d/24-died-phase-resume.sh` (home of every new leg and mutant) | HIGH / MEDIUM for the mutant file |
| docs | `loomwright/skills/automate-loop/per-item-loop.md` (132), `loomwright/docs/loop-inventory/automate-loop.md` (818 — the one inventory for the automate-loop skill; its rows must sit there) | `docs/evidence/killed-supervisor-phase-resumes.md` | HIGH |
| release | — | `changelog.d/killed-supervisor-phase-resumes.md` | HIGH |

> **Validator-owned surfaces:** `test-loop-inventory.sh` checks `automate-loop.md` against per-item-loop.md's prose (anchors, ids, counts computed from the table); `check-token-budget.sh` measures per-item-loop.md under the `automate-loop` skill budget (6845 proxy-token headroom at base; the JSON is NOT edited); `check-doc-currency.sh` scans the doc surface.

**Total estimated files:** 6 modify (two of them conditional) + 3 create (all inside the requirement's `## Touches`).

## Touched-file invariants

> Grounded at base `9ddbcc2900a405d22216cf20e0a30d2d64e7acf8`. Every worker re-checks the entries for the files in its lanes before hand-back.

- **`loomwright/scripts/automate-next-step.sh`** — keep: the in-progress guard `[ -f "$ROOT/.supervisor/jobs/in-progress/$t.md" ] || return 0` and the task charset guard `case "$t" in ''|.*|*[!A-Za-z0-9._-]*) return 0 ;; esac` (any unsafe/missing part ⇒ empty ⇒ a fresh plan — fail closed); the supersede rule `else if (index(x, "scope re-gate released (revise") == 1) later = 1` and the later-save rule `else if (index(x, "launch-pad saved ") == 1) { b = substr(x, 18); later = 1 }`; the pinned saved line `ns_progress "$(ns_ts) launch-pad saved $brief"` stays byte-identical (`ns_segment_brief` reads `substr(x, 18)`); RUN's drift check runs before the driver line and the suppress: `if ns_lane && { [ -n "$cont" ] || [ -n "$brief" ]; } && [ "$(st suppressed)" != true ]; then`; every Progress write is idempotent through `ns_once <key> ns_progress …` (new keys need unique `once_pk_*` names); `ns_released_brief` keys on `index(x, "brief resumed ") == 1` — the new `died phase resumed ` line must not start with that prefix; `ns_segment_brief`'s awk resets at `if (index(x, "picked ") == 1 || index(x, "scope re-gate released (revise") == 1) b = ""` and reads `else if (index(x, "brief resumed ") == 1) { b = substr(x, 15); sub(/ .*/, "", b) }` — the new `died phase resumed ` clause mirrors that form; the Supervisor RUN line's text `— running the supervisor phase (fresh session` is now also a reader key (the died-phase discriminator), so it stays byte-identical. reuse: `ns_section '## Progress'` + the per-item `picked` segment awk idiom (`if (index(x, "picked ") == 1) { p = substr(x, 8); …; cur = (p == i); next }`), `ns_run_park` for the park, `ns_req_version_carry` for the lane carry, `ns_no_pr_stop_next` for the park's remedy text. mirror: `ns_no_pr_class`'s gate list `launch_pad_cant_ask_non_interactive|non_interactive_without_fallback|preflight_overlap_detected|rubric_dropped_from_brief) printf gate ;;` is restated in `loomwright/skills/automate-loop/per-item-loop.md`'s `**A gate stopped with nobody to ask, or a saved brief failed a check:**` sentence — both gain `phase_died_resume_limit` together; `ns_no_pr_stop_unchanged` holds a re-pick only on a line carrying `; requirement cksum ` (gate stops carry none). fired by: `ns_picked` (`NEXT=picked` step) and `ns_run` (`cont="$(ns_checkpoint_task)"`). pinned by: `loomwright/scripts/test-automate-next-step.sh` `leg_fresh_died_continue` (`--continue task: $tid --non-interactive`), `loomwright/scripts/test-automate-next-step.d/10-mutants-pick-fresh.sh` mutant 9e anchor `  if ns_fresh && [ -z "$(ns_checkpoint_task)" ]; then` and `05-fresh-phases.sh`'s `died_mutant continue-off leg_fresh_died_continue inprogress 'index(last, "ran /autonomous — no PR: phase_died (") != 1)) exit'`.
- **`loomwright/scripts/test-automate-next-step.sh`** — keep: the part registry `TNS_PARTS="01-golden-idem-gates …"`, `TNS_GROUPS="1=…"` and the `pg_want <part> && tns_part <part> && . "$TNS_D/<part>.sh"` lines are closed lists that must name the new part; the missing-part guard `FAIL: missing test part: test-automate-next-step.d/$1.sh`. pinned by: itself (the runner fails a part listed in one registry and absent from another).
- **`loomwright/skills/automate-loop/per-item-loop.md`** + **`loomwright/docs/loop-inventory/automate-loop.md`** — keep: the inventory row for every rule-bearing list item (`test-loop-inventory.sh`: heading coverage, live `q:` anchors, unique ids, computed counts); the `**Re-pick.**` paragraph and the `- **Anything else is a failure, not a decision** — \`phase_died\`` bullet stay true (a died phase is still a stop for that pass; only the re-pick changes). Budget: `automate-loop` skill (all 11 .md files) under `loomwright/docs/prompt-token-budgets.json`'s 76604, which is NOT edited.

## Closed enumerations touched

> Sibling grep at base `9ddbcc29`: `grep -rnF 'rubric_dropped_from_brief' --exclude=CHANGELOG.md --exclude-dir=.supervisor --exclude-dir=.git .` → 28 hits in 13 files.

- **`phase_died_resume_limit`** (sibling: `rubric_dropped_from_brief`, a gate-class no-PR park reason) — must be named in:
  - `loomwright/scripts/automate-next-step.sh` — `ns_no_pr_class`'s gate arm `…|rubric_dropped_from_brief) printf gate ;;` — extend (or the park writes its line directly through `ns_run_park` with the gate semantics; either way `ns_no_pr_stop_unchanged` must not hold the next re-pick).
  - `loomwright/skills/automate-loop/per-item-loop.md` — the `no_pr_stop` bullet's gate list `` `preflight_overlap_detected`, `rubric_dropped_from_brief`. `` — extend.
  - `loomwright/docs/loop-inventory/automate-loop.md` — the row(s) restating per-item-loop's `no_pr_stop` / re-pick rules — extend when the row restates the list.
  - `loomwright/scripts/automate-lanes.d/status-read.sh` — `def planstop: [... "rubric_dropped_from_brief", ...]` — no change: that list is only "stops before Supervisor starts" (maps the timeline to `plan`); `phase_died_resume_limit` is a build-stage stop, and an unlisted token already maps to `build`.
  - `loomwright/scripts/test-automate-lanes.d/05-timeline-and-gate.sh` (`AJ4E_PLAN=…`) — no change: mirrors `planstop` above.
  - `loomwright/scripts/automate-lanes.d/common.sh` — `_lanes_no_pr_stop_cause` reads the token with `sub(/[; ].*/, "", c)` (shown by lane-launch's refusal and lane-status) — no change: the pinned park line puts `; ` right after `phase_died_resume_limit`, so the reader prints exactly `phase_died_resume_limit`; part 24's limit leg asserts that output.
  - `loomwright/skills/autonomous-loop/SKILL.md`, `loomwright/commands/autonomous.md`, `loomwright/docs/result-schemas/autonomous-run.md`, `loomwright/docs/result-schemas/automate-run.md`, `loomwright/docs/rationale/launch-pad-autonomous.md`, `loomwright/docs/loop-inventory/launch-pad-autonomous.md` — no change: those enumerate `AUTONOMOUS_RUN.status_reason` values /autonomous emits; `phase_died_resume_limit` is a driver-only park reason that /autonomous never emits.
  - `loomwright/scripts/test-automate-next-step.sh` (two `f_nopr_ok` rubric legs), `docs/evidence/as13-diet-launch-pad-autonomous.md` — no change: fixtures / historical evidence, not lists.

## Pin mutations

| Pin | Mutation (one line, applied to the code the pin protects) |
|-----|-------------------------------------------------------------|
| `loomwright/scripts/test-automate-next-step.d/24-died-phase-resume.sh` — pending ⇒ `job:` leg | delete the line in `loomwright/scripts/automate-next-step.sh` that returns the `pending` class for a brief still in `.supervisor/jobs/pending/` (the leg must then see a `launch-pad` spawn and go red) |
| `24-died-phase-resume.sh` — died Launch Pad ⇒ plan leg (earlier segment's brief in `jobs/in-progress/`) | delete the Supervisor-RUN-line test (`running the supervisor phase`) that the phase_died acceptance in `ns_checkpoint_task` / the new helper requires — the leg must then see a `--continue` resume and go red |
| `24-died-phase-resume.sh` — checkpoint → `--continue` → died ⇒ `--continue` leg | make the phase_died brief lookup reset at each `picked` line (per-segment instead of the latest record across segments) — the leg must then see a `launch-pad` spawn and go red |
| `24-died-phase-resume.sh` — pending ⇒ `job:` leg (second guard) | delete the `died phase resumed ` clause added to `ns_segment_brief` in `loomwright/scripts/automate-next-step.sh` — `ns_run` then finds no brief and returns to `plan` |
| `24-died-phase-resume.sh` — done/failed/gone ⇒ reason line leg | delete the `ns_progress … died phase not resumed — ` write in `loomwright/scripts/automate-next-step.sh` |
| `24-died-phase-resume.sh` — limit park leg | flip the bound `2` → `9` in `loomwright/scripts/automate-next-step.sh` (the leg's third died re-pick then resumes instead of parking) |
| `24-died-phase-resume.sh` — after-limit ⇒ plan leg | delete the clause that treats a `parked no_pr_stop — phase_died_resume_limit` line as superseding the died line |
| `24-died-phase-resume.sh` — lane carry leg | delete the `ns_req_version_carry` call the new pending/continue route makes in `ns_picked` (RUN must then park `drift unrecorded..<v>` instead of running) |
| `24-died-phase-resume.sh` — resume line leg (in-progress) | delete the `ns_progress … died phase resumed ` write in `loomwright/scripts/automate-next-step.sh` |

Each mutant is run inside part 24 with the suite's existing `build_mutant` / `died_mutant` idiom (read `10-mutants-pick-fresh.sh` and `05-fresh-phases.sh`), whose anchors are literal lines of the final code.

## Subtask Structure

| # | Title | Acceptance Criteria Subset | Est. Files (modify/create) | Skills | Status |
|---|-------|---------------------------|---------------------------|--------|--------|
| 1 | Died-Supervisor-phase resume routing, bound, docs, tests, evidence | all | 6 modify (2 conditional), 3 create | `skills/automate-loop/SKILL.md`, `skills/unit-testing/SKILL.md` | LAUNCHABLE |

### Subtask Contracts

```yaml
# Subtask 1
provides:
  - {kind: "symbol", path: "loomwright/scripts/automate-next-step.sh", name: "died phase resumed "}
  - {kind: "symbol", path: "loomwright/scripts/automate-next-step.sh", name: "died phase not resumed — "}
  - {kind: "symbol", path: "loomwright/scripts/automate-next-step.sh", name: "phase_died_resume_limit"}
  - {kind: "file", path: "loomwright/scripts/test-automate-next-step.d/24-died-phase-resume.sh"}
  - {kind: "symbol", path: "loomwright/scripts/test-automate-next-step.sh", name: "24-died-phase-resume"}
  - {kind: "symbol", path: "loomwright/skills/automate-loop/per-item-loop.md", name: "phase_died_resume_limit"}
  - {kind: "file", path: "docs/evidence/killed-supervisor-phase-resumes.md"}
  - {kind: "file", path: "changelog.d/killed-supervisor-phase-resumes.md"}
requires: []
lanes:
  - "loomwright/scripts/automate-next-step.sh"
  - "loomwright/scripts/test-automate-next-step.sh"
  - "loomwright/scripts/test-automate-next-step.d/**"
  - "loomwright/skills/automate-loop/per-item-loop.md"
  - "loomwright/docs/loop-inventory/automate-loop.md"
  - "docs/evidence/killed-supervisor-phase-resumes.md"
  - "changelog.d/killed-supervisor-phase-resumes.md"
external_requires:
  - "Supervisor's existing `--continue task: <id>` resume (skips finished subtasks) — unchanged by this brief"
```

## Context Pack

### Pack 1
- check: bash loomwright/scripts/test-automate-next-step.sh --part 24-died-phase-resume
- loomwright/scripts/automate-next-step.sh:3073-3093 — `ns_picked`: where the re-pick chooses plan / brief-resume / run
- loomwright/scripts/automate-next-step.sh:3239-3273 — `ns_checkpoint_task`: today's checkpoint + phase_died (in-progress only) rule and its cross-segment `rb`
- loomwright/scripts/automate-next-step.sh:3306-3313 — `ns_segment_brief`: the line a `job:` resume must be readable from
- loomwright/scripts/automate-next-step.sh:3580-3613 — `ns_run`: `cont` / `brief` selection and the lane drift check order
- loomwright/scripts/automate-next-step.sh:3826-3838 — `ns_no_pr_class` gate list
- loomwright/scripts/automate-lanes.d/common.sh:480-484 — `_lanes_no_pr_stop_cause`: the reader of the park line's reason token
- loomwright/scripts/automate-next-step.sh:3223-3238 — `ns_req_version_carry` (the lane carry)
- loomwright/scripts/test-automate-next-step.sh:2555-2584 — `leg_fresh_died_continue`: fixture shape for a died phase
- loomwright/scripts/test-automate-next-step.sh:286-291 — `TNS_PARTS` / `TNS_GROUPS` registries
- loomwright/scripts/test-automate-next-step.d/21-held-lane-requirement-drift.sh:1-40 — lane fixture + leg RD8 (checkpoint carry) to mirror for a died resume
- loomwright/skills/automate-loop/per-item-loop.md:87-91 — `no_pr_stop` gate list, the failure bullet and the Re-pick paragraph

## Parallelism Analysis

single-agent (no fan-out)

### Batch Plan
- **Recommended workers:** 1

## Skill References

| Subtask | Skills |
|---------|--------|
| 1 | `skills/automate-loop/SKILL.md` (per-item-loop.md §"Re-pick"), `skills/unit-testing/SKILL.md` |

## Risk Assessment

| Risk | Impact | Mitigation |
|------|--------|------------|
| Feasibility (Phase 2.5): Validation 4 needs a real killed Supervisor phase session in a sandbox repo; one worker may be unable to launch and kill a live phase session | MEDIUM | The worker tries it (a sandbox git repo, `/automate` on a two-subtask item, kill the phase after subtask 1, `--resume`); if it cannot, the evidence file says so, records what was run (e.g. the real driver against a sandbox run file shaped like the killed run, showing the `--continue` spawn), and carries NO `Verdict: PASS` line — never a claimed PASS |
| Same driver file as other wave work: the hand-merged-PR close-out item runs in this wave and #942 touches the same area | MEDIUM | Keep the change local to `ns_picked` / the helper beside `ns_checkpoint_task` / `ns_no_pr_class`; do not reflow neighbouring code; `wave-build` merges lane heads and a conflict escalates |
| `ns_checkpoint_task`'s cross-segment `rb` is relied on by checkpoint resumes; making phase_died same-segment could leak into checkpoints | MEDIUM | Apply the same-segment rule to `phase_died` lines only; the existing checkpoint / `supervisor_checkpoint` legs and mutants must stay green unchanged |
| Resuming a run killed in a bad state may die again | LOW | The bound (2 died resumes) then the `phase_died_resume_limit` park; the next re-pick re-plans |
| per-item-loop.md budget is shared with the close-out item in this wave, which owns `prompt-token-budgets.json` | MEDIUM | Add ≤ ~1.2 KB to per-item-loop.md; never edit the JSON; if `check-token-budget.sh` fails, stop and say so (requirement scope note) |
| Mirror drift between the driver, per-item-loop.md and the loop inventory | MEDIUM | All three change in this one PR; `test-loop-inventory.sh` runs in `--affected` |

## Configuration
- **Workers:** 1
- **Mode:** single-agent
- **Estimated batches:** 1
- **Base Branch:** main

## Handoff
```
/supervisor job: .supervisor/jobs/pending/2026-12-14-killed-supervisor-phase-resumes.md
```

## Outcome
- **Status:** completed
- **Completed:** 2026-12-14T01:42:42Z
- **PR:** https://github.com/vikashruhilgit/loomwright/pull/1188
- **Branch:** feature/killed-supervisor-phase-resumes
- **Files changed:** 13
- **Heal loop ran:** true
- **Heal decision:** PASS
- **Heal iterations:** 3
- **Red team advisory:** disabled
- **Until-mergeable dispatched:** false
- **Test guard:** armed
- **Summary:** A re-pick of an /automate item whose Supervisor phase died with no PR now resumes on its saved brief (--continue task: <id> when the brief is in jobs/in-progress/, job: <brief> when still in jobs/pending/), names the resume in ## Progress, re-plans with a reason line when the brief is gone, and parks no_pr_stop phase_died_resume_limit after 2 died resumes that reached the Supervisor spawn. Three heal rounds fixed: unspawned resumes counted toward the bound, label/limit count mismatch, two restated doc lists, part-24 grep -q pipes (red CI), and the lane scope reader missing the new brief record; final-fix verification passed. CI on the final head was still pending at completion.

## Not verified
- **Validation 4: a live killed Supervisor phase resumed by /automate --resume, first subtask not re-run** — needs live headless phase sessions launched and killed; the evidence file records a real driver run against a sandbox run file instead and carries no PASS verdict line (subtask 1)
- **lanes.md coordinator prose on stalled-lane re-pick** — outside the subtask's lanes; its checkpoint sentence stays true but does not mention the died-phase resume (subtask 1)
