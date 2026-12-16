# Supervisor Job: /automate sorts each item into a tier (trivial / standard / risky) by script and runs only the phases that tier needs

## Environment
- **Project:** loomwright (lane checkout L19 of run automate-2026-12-09-005520)
- **CLAUDE.md:** ✓ Found (fresh)
- **Git:** clean (0 files), branch: main
- **GitHub CLI:** ✓ Authenticated
- **Blockers:** 0 | **Warnings:** 0
- **Source requirement:** .supervisor/requirements/2026-12-04-143406-automate-routes-each-item-by-tier.md
- **Base commit:** 2cc78325deaca7869c4e0cd916a63a5d6efd34db

## Feasibility

| # | Check | Verdict | Detail |
|---|-------|---------|--------|
| 1 | Tech Stack Compatibility | GO | bash 3.2-safe scripts + markdown prompts, the same stack as every `automate-helpers.d/` family and both step drivers |
| 2 | Dependency Availability | GO | Every input exists: `plan-waves`' Touches parser + companion pass (`_rsz_set`), `classify-risk.sh --paths`, `_cfg_nonneg_int`, Supervisor's `--red-team` flag, `supervisor-next-step.sh`'s `finalize-marker` step. No new dependency |
| 3 | Architecture Fit | GO | One new helper family (the `_ah_source` loader), one new driver step arm, one new check before `write-marker`. The trivial route reuses the existing `supervisor` phase slot, so `phase-launch` / `phase-wait` / run-result / run-record / phase-timing / the token ledger are unchanged |
| 4 | Scope vs Supervisor Capability | CAUTION | ~36 files, two drivers covered by golden runs. Over the `context-bound` bound (>12 files), so it is split into 2 serial subtasks |
| 5 | Hard Blockers | CAUTION | The plan needs files outside the requirement's `## Touches` (the new helper family file and its golden, the lane scope-fence files it reuses, the Supervisor driver and its test, the classify-risk test, the test-part registries, MAP.tsv, helpers.md, finalize.md, supervisor-result.md, the budget files, the evidence file). Recorded for the coordinator's scope re-gate (Phase 6 `## Scope widening`) |

**Overall Verdict:** CAUTION

## Task
**Goal:** Give `/automate` a script-made tier verdict per Queue item (trivial, standard, risky) and route each tier: trivial skips Launch Pad and Plan Review and runs ONE Supervisor phase on a brief a script writes from the requirement, standard runs today's route byte for byte, and risky runs today's route with the Supervisor's advisory red-team lens turned on.

**Problem Statement:**
The owner, who queues work of every size into `/automate`, needs each item to take only the phases its size and risk call for, because every item now pays the same fixed cost.
Currently, every item takes Launch Pad (with mandatory Plan Review), then Supervisor, then the owned drain, each its own fresh session. `ns_plan` always spawns `launch-pad`; `right-size` measures size but `skills/automate-loop/intake.md` says it is "information for the owner, never a gate"; `classify-risk.sh --paths` exists but only parks auto-merge and escalates `LP-SAVE`. Hub ENT-10442, a 3-source-file change, spent 15 minutes in Launch Pad and was still in Supervisor EXECUTE 74 minutes after `picked`.
Success looks like: a small low-risk item goes `picked` → one Supervisor phase → the unchanged owned drain, with no Launch Pad session; a standard item's instruction stream is unchanged (the existing `scripts/fixtures/automate-golden/` runs pass with no edit); a risky item gets `--red-team` on its Supervisor phase and still parks for a human merge.

Design notes the worker must keep (decided here, see `## Design decisions`):
- **The tier step runs only in a run that recorded `- tiering: on`.** INIT writes `- tiering: on` for a NEW sequential run, or `- tiering: off` when `.supervisor/config.json` turns it off. A run file with no `tiering:` line (every run started before this change, every golden fixture, every lane run file `lane-create` writes) gets no tier step and writes nothing new: that is how `standard` stays byte for byte and how lanes keep today's route (requirement non-goal). The driver also refuses tiering inside a lane (`ns_lane`) whatever the run file says.
- **Tiering needs fresh phases.** Under `--inline-phases` the tier is still recorded, but the route is today's (the Progress line says `route: standard — --inline-phases`). Honest limit, stated in `per-item-loop.md`.
- **The thresholds and the verdict live in scripts**, never in prose: `automate-helpers.sh tier`, `tier-brief`, `tier-scope` (a new family `automate-helpers.d/tier.sh`), the source/test split as one shared function in `right-size.sh` beside the parser it reuses, the two threshold readers in `config.sh`.
- **The bigger-than-declared stop is mechanical and sits in the Supervisor driver**, before the finalize-gate marker is written: a brief whose `## Configuration` carries `- **Tier:** trivial` runs `automate-helpers.sh tier-scope` first; `over` parks the job `failed` with `error: "tier_exceeded: <why>"` and publishes nothing, so no PR larger than its tier is ever opened. The `/automate` driver reads that `error` from the reported SUPERVISOR_RESULT (never from the coordinator's wording) and re-plans the item as `standard`.
- **`classify-risk.sh` gains `terraform/` and `packages/contracts/`** in its data list `GENERIC_GLOBS`, beside `migrations/`. This only RAISES risk (its header forbids an exclude, flag or config that lowers it, not a new pattern), and it is the one place that makes the requirement's risky promise true end to end: gate-eval condition 6 (the `awaiting_merge` park under `--auto-merge`) and the high-risk-only red-team lens both read classify-risk, never the plan-time tier. So `tier` keeps NO risk list of its own: `risky` is exactly `classify-risk --paths` saying `high_risk: true` (or classify-risk failing). Honest consequence, stated in the changelog: a diff under `terraform/` or `packages/contracts/` in ANY repo now parks at gate condition 6 — stricter, never looser; the gate's conditions themselves are unchanged.
- **The scope check reuses the lane scope fence's matcher.** `automate-lanes.d/readiness.sh` already owns the "every changed path ⊆ the item's companion-expanded Touches + `changelog.d/`" rule (`_lanes_declared` + `_lanes_is_declared`, "ONE reader for lane-readiness's scope fence AND wave.sh's _lanes_wave_overlap"). Its per-path loop is extracted into one function both callers use, a new read-only `automate-lanes.sh scope-diff` subcommand exposes it for a local `<base>...HEAD` diff, and `tier-scope` = `scope-diff` + the source-count limit. No second Touches matcher.
- `right-size`'s own verdict and output stay unchanged (its help golden `right-size.golden` is not edited: the new usage lines go in the new family's golden).
- **Config resolution of the requirement's two malformed-config sentences:** a threshold key that is absent, null, non-integer or negative reads its default (the `_cfg_nonneg_int` idiom, Validation 1); a `.supervisor/config.json` that is not a JSON object at all gives `standard` with reason `config malformed` (AC5). Neither ever gives `trivial`.

## Design decisions
- decision: where the tier verdict, the trivial brief writer and the scope check live (T2: a new script module)
  chosen: a new helper family `loomwright/scripts/automate-helpers.d/tier.sh` (subcommands `tier`, `tier-brief`, `tier-scope`), sourced by `automate-helpers.sh` right after `right-size`, calling one new shared function in `right-size.sh` for the source/test split and `_rsz_set` for the Touches set
  rejected: append all three to `automate-helpers.d/right-size.sh` — blast radius/no: the file is 845 lines (past the §"Module layout" threshold) and routing is a separate concern from the advisory size verdict, whose output must stay byte-identical
  rejected: a standalone `scripts/tier.sh` outside the helper families — fits the stack/partial: it would need its own copy of the plan-waves parser and companion pass, which `right-size.sh`'s header forbids ("never a second `## Touches` parse")
  evidence: `automate-helpers.sh` `_ah_source right-size` / `_AH_HELP_SEGMENTS="config runfile intake resume hdr-gate learning escalation reconcile-status hdr-trail meta plan-waves right-size backlog followup hdr-lanes"`; `right-size.sh` `_rsz_set()` (`_pw_expand "$3.decl" "$2" "$3"   # + ONE companion pass`); `wc -l right-size.sh` = 845
  revisit when: a second consumer outside `automate-helpers.sh` needs the tier verdict without the dispatcher
  status: confirmed
- decision: how `tier-scope` decides a trivial branch stayed inside its declared Touches (the check inside the new module)
  chosen: reuse the lane scope fence — extract `lanes_readiness`'s per-path loop (skip `changelog.d/*`, then `_lanes_is_declared "$f" "$tmp/declared"`) into one function in `automate-lanes.d/readiness.sh` that the fence and a new read-only `automate-lanes.sh scope-diff <item> --base <ref> [--root <dir>]` (in `automate-lanes.d/scope.sh`, beside `scope-outside`) both call, declared set from `_lanes_declared`; `tier-scope` calls `scope-diff`, then adds only the source-count limit
  rejected: a new matcher in `tier.sh` ("equal to an entry, or under a directory entry") — fits the stack/no: it is narrower than `_lanes_is_declared` (no `*/<entry>` suffix form, no glob, no `changelog.d/` exemption), so two Touches matchers would disagree, which `readiness.sh` forbids ("ONE reader for lane-readiness's scope fence AND wave.sh's _lanes_wave_overlap")
  rejected: `automate-lanes.sh scope-outside <item> <brief>` as is — blast radius/partial: it judges a brief's planned paths, not a branch's changed files
  evidence: `readiness.sh` `_lanes_declared() {`, `_lanes_is_declared() {`, the fence loop `case "$f" in changelog.d/*) continue ;; esac`; `automate-lanes.sh` `#   scope-outside <item> <brief> [--root <dir>]`
  revisit when: the lane fence and the tier stop need different exemptions
  status: confirmed
- decision: how the requirement's extra risky paths (`terraform/`, `packages/contracts/`) reach the merge gate and the red-team lens
  chosen: add both to `classify-risk.sh`'s `GENERIC_GLOBS` data list beside `migrations/` (raises risk only), so `tier`, gate-eval condition 6 and the lens's high-risk guard read one heuristic
  rejected: a private infra list in `tier.sh` — blast radius/no: gate condition 6 and the lens (`completion-tail.md` skips when `high_risk == false`) would not see it, so a risky item would neither park nor get the lens (the requirement's risky AC would be false for it)
  rejected: drop the two paths from `risky` — fits the stack/no: the requirement names them as risky
  evidence: `classify-risk.sh` `GENERIC_GLOBS='*auth* *authz* *security* *crypto* *secret* *token* *payment* migrations/ *migration*'` and its header "It adds no exclude, flag or config to lower risk"
  revisit when: a repo legitimately keeps low-risk content under `terraform/` and asks to lower it (it cannot: no exclude exists by design)
  status: confirmed
- decision: which existing entry point runs the trivial route's ONE implementation phase (the requirement's Assumptions leave it to the planner)
  chosen: the existing `supervisor` phase slot, `/loomwright:supervisor job: <brief>` on a single-subtask brief that `tier-brief` writes from the requirement file (Single-Agent Path: one worker, the deterministic `outputs_verified` gate + tests/lint, FINALIZE opens the PR, Phase 4.5 review unchanged), then the unchanged owned drain and GATE
  rejected: a new `implement` phase with its own prompt and result block — blast radius/no: `phase-launch`/`phase-wait`, `close-stranded-run.sh`, `phase-timing.sh`, `read-token-ledger.sh` and `07-doc-mirror.sh`'s pinned `what` list all enumerate `launch-pad|supervisor|drain`, and run-record parses SUPERVISOR_RESULT only
  rejected: `--skip-self-heal` on the trivial Supervisor phase — reversibility/partial: it removes Phase 4.5, which `CLAUDE.md` names the sole LLM gate of the review-lane contract; left for a later item once the drain's Earned Fallback Review is measured on trivial PRs
  evidence: `grep -rn "launch-pad|supervisor"` hits in `automate-lanes.sh`, `close-stranded-run.sh`, `phase-timing.sh`, `test-read-token-ledger.sh`; `07-doc-mirror.sh` pins `[ "$whats" = "/autonomous run|fix-now re-drain|launch pad phase|owned drain|push retry|settle re-drain|validation run|" ]`; `agents/supervisor.md` "#### Single-Agent Path (exactly 1 subtask)"
  revisit when: the Validation 4 evidence shows the trivial Supervisor phase still takes more than ~20 minutes, which would justify the dedicated phase or skipping Phase 4.5 for trivial
  status: confirmed

## Acceptance Criteria

**The tier verdict (a script, never a model) — Subtask 1**
- [ ] AC1. Given a Queue item, when `bash loomwright/scripts/automate-helpers.sh tier <item> [--root <checkout>]` runs, then it prints exactly one line `<item>: trivial|standard|risky (<reasons>)`, writes nothing outside its own temp dir, and exits 0 for every verdict (exit 1 with empty stdout only on usage errors). It also accepts several items, a directory or an item list exactly as `right-size` does (the form intake passes), one line per item in input order.
- [ ] AC2. Given an item, when `tier` reads it, then the Touches set is the one `right-size` reads (`_rsz_set`: the plan-waves parser + ONE companion pass), split into source and test entries by ONE shared function in `right-size.sh` (test: a path with a `__tests__/`, `test/`, `tests/`, `e2e/` or `spec/` directory segment, or a basename matching `*.test.*`, `*.spec.*` or `test-*.sh`), and `classify-risk.sh --paths <list>` runs once over the whole set. `right-size`'s own output and verdicts are byte-identical (its existing `17-right-size` cases pass unchanged).
- [ ] AC3. Given an item, when `classify-risk --paths` returns `high_risk: true`, then the verdict is `risky` and the reasons are `classify-risk: <its reasons, comma-joined>` — every reason it returns, which is each matched cause up to its `REASON_CAP=20` followed by its own `+N more` entry, so the count of any dropped cause is still named. `classify-risk.sh`'s `GENERIC_GLOBS` gains `terraform/` and `packages/contracts/` beside `migrations/` (no other heuristic change; refs mode and `--paths` mode both see them; `--kind-table` prints them), so a Touches entry under `migrations/`, `terraform/` or `packages/contracts/`, or a project `.agent/risk.json` path, is risky through classify-risk alone — `tier` keeps no risk list of its own. `loomwright/scripts/test-classify-risk.sh` gains a `terraform/` and a `packages/contracts/` case in both modes, and the `<!-- risk-table:begin/end -->` copy in `loomwright/docs/result-schemas/supervisor-result.md` is regenerated from `--kind-table` in the same commit (test-classify-risk.sh check E compares them byte for byte).
- [ ] AC4. Given an item, when ALL of these hold — `high_risk: false`, source entries ≤ `tier_trivial_source_files` (default 3), all entries ≤ `tier_trivial_total_files` (default 10), no `## Part ` H2 heading outside fences, no `## Rule conflicts (open decisions)` section, Touches known — then the verdict is `trivial` with reasons `<S> source, <T> test, <N> total; low risk`.
- [ ] AC5. Given an item that is neither risky nor trivial, then the verdict is `standard` with the failing condition(s) named. Fail toward the fuller route: Touches `unknown` ⇒ `standard (Touches unknown: <why>)`; `high_risk: null` ⇒ `standard (risk unclassifiable: <reason>)`; an unreadable or missing item ⇒ `standard (item unreadable)`; a `.supervisor/config.json` that is not a JSON object ⇒ `standard (config malformed)`; `classify-risk.sh` missing, exiting non-zero or printing no JSON object ⇒ `risky (classify-risk failed)`. None of these ever prints `trivial`.
- [ ] AC6. Given `.supervisor/config.json`, when `tier` reads its thresholds, then they come only from two new readers in `automate-helpers.d/config.sh`, `tier_trivial_source_files` (3) and `tier_trivial_total_files` (10), on the `_cfg_nonneg_int` idiom (absent/null/non-integer/negative/over-9-digits ⇒ the default), documented in that file's reader comment block beside the `right_size_*` keys — the defaults are written nowhere else.
- [ ] AC7. Given `--override <trivial|standard|risky>`, when `tier` runs on one item, then it prints the overridden verdict `<item>: <t> (--tier <t>; helper: <v> (<reasons>))`, except that lowering a `risky` verdict (to `standard` or `trivial`) prints `<item>: risky (tier_override_refused: <reasons>)`. Raising (e.g. `standard` → `risky`) and `standard` ↔ `trivial` are honoured. An unknown override value is a usage error.
- [ ] AC8. Given a trivial item, when `bash loomwright/scripts/automate-helpers.sh tier-brief <item> --out <path> [--date YYYY-MM-DD] [--base-branch <b>] [--root <checkout>]` runs, then it writes ONE Supervisor-Ready brief at `<path>` (refusing an existing file, exit 1, nothing written) with: `- **Source requirement:** <item>` and `- **Base commit:** <sha>` under `## Environment`; `## Task` from the requirement's title and As-a/I-want/so-that; `## Acceptance Criteria` = the requirement's criteria verbatim; its `## Outcomes Rubric` verbatim when it has one (the driver's `ns_has_rubric` test then passes on the brief); ONE subtask (`## Subtask Structure` row `1`, a `# Subtask 1` contract block whose `lanes` are the item's companion-expanded Touches entries and whose `provides` lists, as `{kind: "file"}` entries, only those entries that are plain file paths existing at the base — a glob, a directory or an entry the change may delete stays in `lanes:` only, so the `outputs_verified` gate never reads a legitimately absent path as missing); `## Configuration` with `- **Workers:** 1`, `- **Mode:** single-agent`, `- **Tier:** trivial` and `- **Base Branch:** <b>` (resolved through `resolve-base-branch.sh` when not given); the 9 required sections; no absolute home path. `bash loomwright/scripts/verify-provides.sh <brief> 1 --parse-only` exits 0 on it.
- [ ] AC9. Given a feature branch, when `bash loomwright/scripts/automate-lanes.sh scope-diff <item> --base <ref> [--root <dir>]` runs, then it prints one line from the lane scope fence's own rule: `scope-diff: inside (<N> files)` when every path of `git diff --name-only --no-renames <ref>...HEAD` is `changelog.d/*` or `_lanes_is_declared` against `_lanes_declared`'s set (no brief), else `scope-diff: outside — <paths, first five, then +<n> more>`, or `scope-diff: unreadable — <why>` (git read failed, item missing); Touches unknown declares nothing, so any change reads `outside`. Read-only, always exit 0 on a verdict. The fence's per-path loop in `lanes_readiness` is extracted into ONE function both call, and `lane-readiness`'s output is byte-identical (its existing cases pass unchanged). Then `bash loomwright/scripts/automate-helpers.sh tier-scope <item> --base <ref> [--root <checkout>]` prints `tier-scope: ok (<S> source, <N> files changed)` only when `scope-diff` says `inside` AND the changed non-`changelog.d/` source count (the shared split) is ≤ `tier_trivial_source_files`; else `tier-scope: over — <why>` (the outside paths, `<S> source files > <limit>`, `scope-diff unreadable: <why>`, or an empty diff). Always exits 0 on a verdict.
- [ ] AC10. Given the three new subcommands, then each carries its `#:  ` usage line in `tier.sh`, `--help` prints them from a new `tier` segment (`_AH_HELP_SEGMENTS` and the dispatch test's `SEGMENTS` list name it), `loomwright/scripts/fixtures/automate-helpers-help/tier.golden` holds exactly those lines, and `skills/automate-loop/helpers.md` gains one §1.5 row for `tier` · `tier-brief` · `tier-scope`. `scope-diff` gets its usage line in `automate-lanes.sh`'s header beside `scope-outside`, its dispatcher arm, and its `scope-diff:lanes_scope_diff` entry in `test-automate-lanes-modules.sh`'s subcommand map.
- [ ] AC11. Given `loomwright/scripts/test-automate-helpers.d/22-tier.sh` (registered in `TAH_PARTS`, `TAH_GROUPS` and its source line), then it pins: a 3-source + 5-test low-risk item ⇒ `trivial`; a 4-source item ⇒ `standard`; an item touching `migrations/` and one touching an `*auth*` path ⇒ `risky`; a `terraform/` entry and a `packages/contracts/` entry ⇒ `risky` (through classify-risk); Touches `unknown` ⇒ `standard`; a stub `classify-risk` that exits 1 ⇒ `risky (classify-risk failed)` and one printing `high_risk: null` ⇒ `standard`, neither `trivial`; `tier_trivial_source_files: 2` turns the 3-source item `standard`; a threshold value `"x"` reads the default; a non-object config ⇒ `standard (config malformed)`; a `## Part ` heading and a `## Rule conflicts (open decisions)` section each block `trivial`; `--override trivial` on a risky item ⇒ `tier_override_refused`; `tier-brief` output passes `verify-provides.sh --parse-only` and keeps an Outcomes Rubric verbatim; `tier-scope` `ok` on an in-Touches diff, `ok` on an in-Touches diff plus a `changelog.d/x.md` fragment, `over` on an out-of-Touches path and on 4 source files. `loomwright/scripts/test-automate-lanes.d/08-scope-regate.sh` gains `scope-diff` cases (inside, outside, `changelog.d/` exempt, a `*/<entry>` suffix match, Touches unknown ⇒ outside), and its existing `lane-readiness` scope-fence cases pass unchanged.

**Routing — Subtask 2**
- [ ] AC12. Given a run whose `## Run Config` carries `- tiering: on`, not a lane, when the driver passes `picked` for an item and would go on to `plan`, then a new driver step `tier` (one new `ns_dispatch` arm) runs `automate-helpers.sh tier <item> --root <checkout>` (plus `--override <t>` when `## Run Config` carries `- tier: <t>`), writes `- tier: <t> | tier_reasons: <r>` into `## Current` (via `ns_current_line`, after `- pause_reason:`) and ONE `## Progress` line `<ts> tier: <t> (<reasons>)` (a refused override: `<ts> tier_override_refused: <reasons> — tier stays risky`). A helper that exits non-zero or prints no well-formed line records `standard (tier unreadable)`. A died-phase resume, a checkpoint resume and a lane's brief-resume bypass the step exactly as they bypass `plan` today.
- [ ] AC13. Given a run file with NO `- tiering:` line (every pre-existing run, every golden fixture, every lane run file) or `- tiering: off`, when an item is picked, then there is no `tier` step and the driver's writes and instructions are byte-identical to today's: every existing `scripts/fixtures/automate-golden/` case and every existing `test-automate-next-step.d/` part passes with NO edit to an existing case's expected output.
- [ ] AC14. Given `trivial` with fresh phases, when the `tier` step finishes, then it runs `tier-brief` to `.supervisor/jobs/pending/<YYYY-MM-DD>-<item slug>-trivial.md` (the `-trivial` suffix gives the Supervisor branch `feature/<slug>-trivial`, so a later standard re-plan never reuses it), checks `ns_has_rubric` (requirement has a rubric ⇒ the brief must too), writes `<ts> tier brief written <brief>` and goes straight to `run` — no `launch-pad` spawn, no Plan Review. `run` prints the existing `{"do":"spawn","what":"/autonomous run","phase":"supervisor",…}` spawn with `/loomwright:supervisor job: <brief>` and the same forward set as today; run-result, run-record, the rate-limit read, the owned `/review-pr --until-mergeable` drain and the GATE run unchanged. `tier brief written <brief>` is a brief record exactly like `launch-pad saved <brief>` for every driver reader that keys on it (see `## Closed enumerations touched`): `ns_segment_brief` (a `--start run` re-entry finds the brief), `ns_died_rec` (a trivial Supervisor phase that dies with no PR resumes on that brief, its resume count reset as a save resets it), `ns_checkpoint_task` (a checkpoint with no `--continue task:` id resumes it), and `ns_item_last_ran`; and `progress-line-match.sh`'s `plan_end` matches it, so the token ledger and the `/lanes` timeline end the plan stage there. A `tier: trivial → standard` line supersedes an older brief record in those same readers the way a newer save does. `19-tier-route.sh` adds a case: a trivial Supervisor phase that dies with no PR re-picks onto `died phase resumed <the -trivial brief>`, never a Launch Pad. A `tier-brief` failure or a dropped rubric writes `<ts> tier: trivial → standard (<why>)` and goes to `plan`.
- [ ] AC15. Given `risky` with fresh phases, when `run` prints the Supervisor phase spawn, then its invocation carries `--red-team` (so `RED_TEAM_ENABLED` is on for Phase 4.5's advisory lens), and everything else is today's route. `--red-team` is a `/supervisor` command flag resolved at Phase 0 (`skills/supervisor-config/SKILL.md` step 2.7); it is never passed to `supervisor-next-step.sh`, whose argument parser refuses an unlisted flag (`unknown argument`). The restated `/automate` Supervisor forward set grows by this one conditional flag in every copy: the `ns_run` comment (`# the Supervisor phase: /autonomous EXECUTE's /supervisor call with its forward set (--non-interactive,`), `docs/result-schemas/automate-run.md`'s forward-set sentence and `commands/supervisor.md`'s `--sdk-runner` row ("their forward set stays exactly four flags"), which says `/automate` adds `--red-team` for a risky item while `/autonomous`'s four-flag set is unchanged (`test-non-interactive-gates-seam.sh` (g) still passes). The PR still parks `awaiting_merge` under `--auto-merge` because gate-eval condition 6 re-classifies the diff with the same `classify-risk.sh` that rated the item risky (AC3 puts every risky path the requirement names into it, so this holds for every risky item, `terraform/`-only and `packages/contracts/`-only ones included, and the lens's high-risk guard fires for them too); nothing in this change reads the plan-time tier at the gate, and a `19-tier-route` case asserts a risky item's gate path is unchanged.
- [ ] AC16. Given a trivial brief, when the Supervisor driver reaches `finalize-marker`, then BEFORE `guard-finalize-publish.sh write-marker` it runs `automate-helpers.sh tier-scope <the brief's Source requirement> --base origin/<base> --root <checkout>` only when the job brief's `## Configuration` carries `- **Tier:** trivial`; `ok` ⇒ today's step; `over — <why>` (or no well-formed line) ⇒ a `failed` park with `error: "tier_exceeded: <why>"`, no marker written, nothing pushed, no PR, the job moved to `failed/` as the driver's other fail-closed parks do. A brief without the `Tier:` line runs the step byte for byte as today (every existing `test-supervisor-next-step.sh` case passes unchanged).
- [ ] AC17. Given a trivial item whose RUN report's SUPERVISOR_RESULT carries `status: failed` and an `error` starting `tier_exceeded`, when `run-record` takes it, then it writes the pinned no-PR line `<ts> ran /autonomous — no PR: tier_exceeded (<why>)`, then ONE line `<ts> tier: trivial → standard (<why>)`, rewrites `## Current`'s tier line to `standard`, forgets this pass's run/run-result/run-record once-keys and the trivial brief, and goes to `plan` (a fresh Launch Pad phase) instead of `rate-limit`'s no-PR stop. It never re-routes a `standard`/`risky` item, never re-routes twice in one pass, and a report whose `error` is anything else takes today's path.

**Owner control — Subtask 2**
- [ ] AC18. Given `/automate --tier trivial|standard|risky`, when INIT writes a NEW run file, then `## Run Config` carries `- tier: <t>` (persisted like `max_tokens`, so a bare `--resume` keeps it) and the driver passes it as `--override`; a refused override is recorded per AC12. An unrecognised `- tier:` value is ignored with ONE stderr warning and the helper's verdict stands (never a guess toward trivial). Under `--parallel N>1` the flag has no effect: the coordinator run writes neither `- tier:` nor `- tiering:`, `lane-create` carries neither into a lane, and `commands/automate.md`'s `--tier` row says so (no new INIT refusal reason, so `automate-lanes.sh init-check`'s refusal list is unchanged).
- [ ] AC19. Given `.supervisor/config.json` with `"tiering"` present and not `true` (read with `has("tiering") and .tiering != true`, never `// empty`), when INIT writes a new sequential run, then `## Run Config` carries `- tiering: off` and every item takes today's route; otherwise a new sequential run carries `- tiering: on`.
- [ ] AC20. Given folder or backlog intake, when it prints the `right-size` lines before `AUT-QUEUE`, then it also prints `automate-helpers.sh tier <item list>`'s lines beside them, in every mode, as information (under `--parallel N>1` the line notes that lanes keep the standard route); a non-zero exit blocks nothing.

**Tests, docs and mirrors — Subtask 2**
- [ ] AC21. Given `loomwright/scripts/test-automate-next-step.d/19-tier-route.sh` (registered in `TNS_PARTS`, `TNS_GROUPS` and its `pg_want` line), then it pins: a trivial item emits no `launch-pad` spawn and one `supervisor` phase spawn on the `-trivial` brief; a standard item with `- tiering: on` emits the same instruction stream as with no `tiering:` line apart from the `tier` step's own two writes; a `tier_exceeded` RUN report re-routes to `plan` with the `tier: trivial → standard` line; `--tier trivial` on a risky item records `tier_override_refused` and spawns `launch-pad`; `- tiering: off` and a lane run file run no `tier` step; a risky item's Supervisor invocation carries `--red-team`. `test-supervisor-next-step.sh` gains cases: a `Tier: trivial` brief with an out-of-Touches diff parks `failed` `tier_exceeded` and writes no marker; an in-Touches diff reaches `publish`.
- [ ] AC22. Given the doc surface, then in the same PR: `skills/automate-loop/per-item-loop.md` describes the tier step and the three routes (with the `--inline-phases` limit), `run-file.md` the `## Current` `tier:` line and the `## Run Config` `- tiering:` / `- tier:` lines, `intake.md` the tier line, `commands/automate.md` the `--tier` flag row and the `tiering` config key, `docs/result-schemas/automate-run.md` the `tier` step in the `case`-arm list and the `## Current` field, `docs/result-schemas/supervisor-result.md` the additive `error: "tier_exceeded: <why>"` value, `agents/supervisor.md` and `skills/async-orchestration/finalize.md` the tier-scope check before `write-marker`, and `scripts/fixtures/automate-golden/MAP.tsv` a row for every new prose unit; every token budget touched is re-baselined in `docs/prompt-token-budgets.json` with its `ARCHITECTURE_CONTRACTS.md` mirror row.
- [ ] AC23. Given the repo gates, when `bash scripts/ci-local.sh --affected` runs, then it passes (including `check-token-budget.sh`, `check-doc-currency.sh`, `test-citation-drift.sh`, `test-automate-golden.sh` and the helpers `--help` golden), and `bash scripts/check-version-bump.sh` passes with the new `changelog.d/automate-tier-routing.md` fragment (a lane PR carries the fragment only and never bumps).
- [ ] AC24. Given a sandbox repo, when `/automate` runs (fresh phases, `- tiering: on`) on a requirement that changes one source file and its test, then a committed evidence file `docs/evidence/automate-tier-routing.md` contains: the item's `tier: trivial (…)` line, proof no Launch Pad session was launched (the `## Progress` lines, with no `phase=launch-pad` session line), the one Supervisor phase that opened the PR, the drain's terminal line, the wall-clock from `picked` to `drain READY`, the same measurement for a standard item for comparison, and the declared line `Verdict: PASS for 2026-12-04-143406-automate-routes-each-item-by-tier Validation 4` at column 0 above its fenced output with no other `Verdict:` line between; the PR body links to it. If a nested `/automate` cannot be run from the worker's session, the file records exactly what was run instead, its output, and `Verdict: FAIL for 2026-12-04-143406-automate-routes-each-item-by-tier Validation 4` with the reason — never a PASS without the run.


## Scope widening
- docs/evidence/automate-tier-routing.md
- loomwright/commands/supervisor.md
- loomwright/docs/loop-inventory/supervisor.md
- loomwright/docs/result-schemas/supervisor-result.md
- loomwright/scripts/automate-helpers.d/tier.sh
- loomwright/scripts/automate-lanes.d/readiness.sh
- loomwright/scripts/automate-lanes.d/scope.sh
- loomwright/scripts/automate-lanes.sh
- loomwright/scripts/fixtures/automate-golden/MAP.tsv
- loomwright/scripts/fixtures/automate-helpers-help/tier.golden
- loomwright/scripts/progress-line-match.sh
- loomwright/scripts/supervisor-next-step.sh
- loomwright/scripts/test-automate-helpers-dispatch.sh
- loomwright/scripts/test-automate-helpers.sh
- loomwright/scripts/test-automate-lanes-modules.sh
- loomwright/scripts/test-automate-lanes.d/08-scope-regate.sh
- loomwright/scripts/test-automate-next-step.sh
- loomwright/scripts/test-classify-risk.sh
- loomwright/scripts/test-supervisor-next-step.sh
- loomwright/skills/async-orchestration/finalize.md
- loomwright/skills/automate-loop/helpers.md
- accepted: LP-SCOPE 2026-12-15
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
| tier helper family (Subtask 1) | `loomwright/scripts/automate-helpers.d/right-size.sh` (845 — one shared `_rsz_split` source/test function beside the `_rsz_set` parser it classifies; the verdict itself goes to the new family), `loomwright/scripts/automate-helpers.d/config.sh` (151), `loomwright/scripts/automate-helpers.sh` (1516 — one `_ah_source tier` block and one `_AH_HELP_SEGMENTS` entry, the dispatcher's only role), `loomwright/scripts/test-automate-helpers-dispatch.sh` (292), `loomwright/scripts/test-automate-helpers.sh` (525 — part registration only), `loomwright/skills/automate-loop/helpers.md` (66), `loomwright/scripts/classify-risk.sh` (465 — two words in its `GENERIC_GLOBS` data list, the heuristic's single home), `loomwright/scripts/test-classify-risk.sh` (881 — cases appended to its existing path-heuristic block), `loomwright/docs/result-schemas/supervisor-result.md` (235 — the risk-table copy, regenerated), `loomwright/scripts/automate-lanes.d/readiness.sh` (687 — the fence loop extracted in place, its owner), `loomwright/scripts/automate-lanes.d/scope.sh` (768 — `lanes_scope_diff` beside `lanes_scope_outside`, the scope family's home), `loomwright/scripts/automate-lanes.sh` (559 — one usage line, one dispatcher arm), `loomwright/scripts/test-automate-lanes-modules.sh` (313), `loomwright/scripts/test-automate-lanes.d/08-scope-regate.sh` (766 — `scope-diff` cases beside the `scope-outside` ones, their home) | `loomwright/scripts/automate-helpers.d/tier.sh` (home of `tier`, `tier-brief`, `tier-scope`), `loomwright/scripts/fixtures/automate-helpers-help/tier.golden`, `loomwright/scripts/test-automate-helpers.d/22-tier.sh` (home of the tier cases) | HIGH |
| automate driver route (Subtask 2) | `loomwright/scripts/automate-next-step.sh` (5923 — the driver's step functions are the single home of every step; the requirement's Risks ask for one new branch here, and it has no module loader), `loomwright/scripts/test-automate-next-step.sh` (3367 — part registration only), `loomwright/scripts/fixtures/automate-golden/MAP.tsv` (93), `loomwright/scripts/progress-line-match.sh` (19) | `loomwright/scripts/test-automate-next-step.d/19-tier-route.sh` (home of the route cases) | HIGH |
| Supervisor scope check (Subtask 2) | `loomwright/scripts/supervisor-next-step.sh` (1413 — the check belongs inside `sn_finalize_marker`, the step that guards the marker; one helper call, no new arm), `loomwright/scripts/test-supervisor-next-step.sh` (1441 — two cases appended to its finalize block, the file's own home for finalize-marker pins) | — | HIGH |
| docs and mirrors (Subtask 2) | `loomwright/skills/automate-loop/per-item-loop.md` (133), `loomwright/skills/automate-loop/run-file.md` (91), `loomwright/skills/automate-loop/intake.md` (61), `loomwright/commands/automate.md` (138), `loomwright/commands/supervisor.md` (244), `loomwright/docs/result-schemas/automate-run.md` (198), `loomwright/docs/result-schemas/supervisor-result.md` (235), `loomwright/agents/supervisor.md` (665 — one sentence in FINALIZE point 5, its existing home), `loomwright/skills/async-orchestration/finalize.md` (100 — step 5.5's neighbour), `loomwright/docs/prompt-token-budgets.json` (83), `loomwright/docs/ARCHITECTURE_CONTRACTS.md` (1069 — the budget mirror rows, their single home) | `changelog.d/automate-tier-routing.md`, `docs/evidence/automate-tier-routing.md` | HIGH (MEDIUM for `docs/loop-inventory/supervisor.md`: gains a row only if the inventory check flags the new FINALIZE sentence) |

> **Validator-owned surfaces:** `check-token-budget.sh` (the budgets of `commands/automate`, `skills/automate-loop`, `skills/async-orchestration`, `agents/supervisor`), `test-automate-golden.sh` (`MAP.tsv` ↔ the prose units of `per-item-loop.md`), `07-doc-mirror.sh` (`automate-run.md` arm list ↔ `ns_dispatch`), `test-automate-helpers-dispatch.sh` (help segments ↔ goldens), `check-doc-currency.sh` (no count changes expected), `test-citation-drift.sh` (no bare `file:N` in committed prose).

**Unchanged on purpose (in the requirement's Touches, no edit planned):** `loomwright/scripts/fixtures/automate-helpers-help/right-size.golden` (`right-size`'s output stays unchanged). A worker that finds it must edit it records why in its `plan:` deviation.

**Total estimated files:** 30 modify + 6 create (`docs/result-schemas/supervisor-result.md` is edited by both subtasks, in order).

### File Overlap Detection

| Group A | Group B | Overlapping Files | Serialization Required |
|---------|---------|-------------------|----------------------|
| Subtask 1 | Subtask 2 | `loomwright/docs/result-schemas/supervisor-result.md` (1: the risk-table copy; 2: the `tier_exceeded` error value) — legal, Subtask 2 is ordered after Subtask 1 | YES — by `requires` |

## Touched-file invariants

> Grounded at base `2cc78325deaca7869c4e0cd916a63a5d6efd34db`. Every worker re-checks the entries for the files in its lanes before hand-back.

- **`loomwright/scripts/automate-helpers.d/right-size.sh`** — keep: `right-size`'s verdict lines, `--json` shape and exit codes byte-identical; reuse: `_rsz_set() {` (the ONE Touches read, `_pw_expand "$3.decl" "$2" "$3"   # + ONE companion pass`) — never a second `## Touches` parse; mirror: the plan-waves `--touches` grammar it delegates to; pinned by: `loomwright/scripts/test-automate-helpers.d/17-right-size.sh` and `loomwright/scripts/fixtures/automate-helpers-help/right-size.golden`.
- **`loomwright/scripts/automate-helpers.d/config.sh`** — keep: readers never abort an advisory verdict and read the falsy-safe way (`never `.key // default`.`); reuse: `right_size_small()       { _cfg_nonneg_int "${1:-.}" right_size_small 3; }` as the shape of the two new readers; the defaults live only here ("THE one place the three defaults live"); pinned by: `loomwright/scripts/test-automate-helpers.d/01-config.sh`.
- **`loomwright/scripts/automate-helpers.sh`** — keep: families are listed by name, never globbed (`Listed by name, never globbed`), each between `# >>> automate-helpers.d/<name>.sh` / `# <<< …` markers; `_ah_usage` fails CLOSED on an unlisted segment; mirror: `_AH_HELP_SEGMENTS="config runfile intake resume hdr-gate learning escalation reconcile-status hdr-trail meta plan-waves right-size backlog followup hdr-lanes"` ↔ `loomwright/scripts/test-automate-helpers-dispatch.sh` `SEGMENTS="config runfile intake resume hdr-gate learning escalation reconcile-status hdr-trail meta plan-waves right-size backlog followup hdr-lanes incidental"` ↔ one `fixtures/automate-helpers-help/<segment>.golden` per segment ("ADDING A SUBCOMMAND? Add its `#:  ` line beside its implementation and the same line to fixtures/automate-helpers-help/<segment>.golden"); the dispatcher is READ-ONLY toward the work it drives — `tier-brief` writes only the one brief file it is told to write (record it as a carve-out sentence in the header beside the others); pinned by: `test-automate-helpers-dispatch.sh`.
- **`loomwright/scripts/automate-next-step.sh`** — keep: every write is `ns_once`-guarded (`ns_once() { local k="$1"; shift; [ "$(st "$k")" = true ] && return 0; "$@" || return 1; st_set "$k" true; }`) and a re-route must clear the keys it re-runs (`ns_clear_once`); `current-set` before the `picked` line; the config suppress/backup guard (`[ ! -e "$BAK_PATH" ] || { ns_err "config_backup_stranded`); the pinned no-PR line (`ns_once once_rc_ran ns_progress "$(ns_ts) ran /autonomous — no PR: ${sr:-unknown} ($why)" || return 1`); the rubric check (`if [ -n "$brief" ] && ns_has_rubric "$ITEM" && ! ns_has_rubric "$brief"; then`); lanes untouched (`ns_lane() { [ -e "$ROOT/.supervisor/lane.json" ]; }`) and fresh-phase gating (`ns_fresh() { [ "$INLINE" != 1 ]; }`); reuse: `ns_cfg_get() {` for `- tiering:` / `- tier:`, `ns_current_line() {` for the `## Current` line, the forward set `[ "$CHEAP" = 1 ] && inv="$inv --cheap"` for where `--red-team` joins; mirror: `ns_segment_brief`'s awk (`if (index(x, "picked ") == 1 || index(x, "scope re-gate released (revise") == 1) b = ""; else if (index(x, "launch-pad saved ") == 1) b = substr(x, 18)`) must also read `tier brief written ` and reset at `tier: trivial → standard`; the `ns_dispatch` arms ↔ `docs/result-schemas/automate-run.md` "one of the driver's `case` arms:"; the spawn `what` set stays the pinned seven (the trivial route reuses `what: "/autonomous run"`); fired by: the coordinator's driver loop; pinned by: `test-automate-next-step.d/*`, `scripts/fixtures/automate-golden/*`, `test-automate-next-step.d/07-doc-mirror.sh` (`[ "$whats" = "/autonomous run|fix-now re-drain|launch pad phase|owned drain|push retry|settle re-drain|validation run|" ]`).
- **`loomwright/scripts/supervisor-next-step.sh`** — keep: `guard-finalize-publish.sh write-marker` is the marker's ONLY writer and the publish instruction prints only after it exits 0 (`out="$(CLAUDE_PROJECT_DIR="$ROOT" bash "$HERE/guard-finalize-publish.sh" write-marker`); the branch check first (`[ "$cur" = "$(st branch)" ] || { sn_fail`); no new `case` arm (the doc arm list in `supervisor-result.md` stays as is); reuse: `sn_park` with `failed` + error as the existing fail-closed parks do (`sn_park preflight-stop failed`), and their job → `failed/` move; mirror: SUPERVISOR_RESULT rule 10 (`status=failed` ⇒ non-empty `error`), so the park's `error` is exactly `tier_exceeded: <why>`; pinned by: `test-supervisor-next-step.sh` (`finalize-marker-written`).
- **`loomwright/scripts/classify-risk.sh`** — keep: read-only, never executes content, always exit 0 with ONE JSON object; the heuristic lives only as data (`# The heuristic as DATA — the classifier and --kind-table both read these lists (no second copy).`), so the two new patterns go in `GENERIC_GLOBS='*auth* *authz* *security* *crypto* *secret* *token* *payment* migrations/ *migration*'` and nowhere else; nothing may lower risk ("It adds no exclude, flag or config to lower risk."); mirror: the `<!-- risk-table:begin/end -->` copy in `docs/result-schemas/supervisor-result.md` and the header's heuristic comment (`#       *auth*, *authz*, *security*, *crypto*, *secret*, *token*, *payment*, migrations/, *migration*`); fired by: gate-eval condition 6, `gate-auto.sh`, the Phase 4.5 lens, and now `tier`; pinned by: `loomwright/scripts/test-classify-risk.sh` (`E. --kind-table == the docs/RESULT_SCHEMAS.md`).
- **`loomwright/scripts/automate-lanes.d/readiness.sh` / `automate-lanes.d/scope.sh` / `automate-lanes.sh`** — keep: ONE declared-set reader and ONE matcher (`_lanes_declared() {`, `_lanes_is_declared() {`; "ONE reader for lane-readiness's scope fence AND wave.sh's _lanes_wave_overlap"); the fence's `changelog.d/` exemption (`case "$f" in changelog.d/*) continue ;; esac`) moves into the extracted function unchanged, and `lane-readiness`'s `scope-fence:` lines stay byte-identical; reuse: `lanes_scope_outside() {` as the shape of `lanes_scope_diff`; mirror: the header usage list (`#   scope-outside <item> <brief> [--root <dir>]`), the dispatcher arm (`    scope-outside) lanes_scope_outside "$@" ;;`) and `test-automate-lanes-modules.sh`'s map (`scope-outside:lanes_scope_outside`); pinned by: `test-automate-lanes.d/02-readiness-to-convert.sh` (`scope fence FAIL`), `test-automate-lanes.d/08-scope-regate.sh`, `test-automate-lanes-modules.sh`.
- **`loomwright/scripts/test-supervisor-next-step.sh`** — keep: every named case is listed in `REQUIRED_CASES="init-flags-non-interactive …` (a case added without its name there is never required) and runs through `b_exec() {` (`if b_exec finalize-marker-written; then`); the new cases (`finalize-marker-tier-exceeded`, `finalize-marker-tier-ok`) join that list and build their brief and diff the way `finalize-marker-written` does.
- **`loomwright/scripts/fixtures/automate-golden/MAP.tsv`** — keep: its grammar (`# Data row: <unit id><TAB><case>  or  <unit id><TAB>judgment — covered at the step boundary: <case>.`), unit ids extracted LIVE from the prose (a `###` heading or numbered line), one row per unit, no stale row; a new tier unit maps to `judgment — covered at the step boundary: <existing case>` unless a golden case is added; pinned by: `test-automate-golden.sh` (`unmapped unit`, `stale map row`, `duplicate unit`).
- **`loomwright/scripts/test-automate-helpers.sh` / `loomwright/scripts/test-automate-next-step.sh`** — keep: a part is run only when named (`TAH_PARTS="01-config`, `TNS_PARTS="01-golden-idem-gates`) and the source lines equal the list in order ("part-source lines differ from TAH_PARTS"); add the new part to an EXISTING group in `TAH_GROUPS` / `TNS_GROUPS` (a new group number would need a CI matrix change).

## Closed enumerations touched

> Sibling greps at base `2cc78325deaca7869c4e0cd916a63a5d6efd34db`: `grep -rnF 'plan-waves right-size' --exclude=CHANGELOG.md .` → 2 hits in 2 files; `grep -rnF 'plan-result' loomwright/scripts/automate-next-step.sh loomwright/docs/result-schemas/automate-run.md` → the `ns_dispatch` arm, the `--result` arm and the doc's arm list; `grep -rlF 'release_refold_refused' --exclude=CHANGELOG.md .` → 10 files (the SUPERVISOR_RESULT `error` value sibling).

- **`tier`** (help segment; sibling: `right-size`) — must be named in:
  - `loomwright/scripts/automate-helpers.sh` — `_AH_HELP_SEGMENTS="… right-size backlog …"` and a `_ah_source tier` block — extend.
  - `loomwright/scripts/test-automate-helpers-dispatch.sh` — `SEGMENTS="… right-size backlog …"` — extend.
  - `loomwright/scripts/fixtures/automate-helpers-help/` — one golden per segment — add `tier.golden`.
- **`tier`** (driver step; sibling: `plan-result`) — must be named in:
  - `loomwright/scripts/automate-next-step.sh` — `ns_dispatch`'s `case` arms (`    plan-result) ns_plan_result ;;`) — extend.
  - `loomwright/docs/result-schemas/automate-run.md` — "one of the driver's `case` arms:" list — extend (07-doc-mirror D compares them live).
  - `loomwright/scripts/automate-next-step.sh` — the `--result` arm set (`      plan-result) ns_check_plan_report …`) — no change: the `tier` step takes no `--result`.
- **`scope-diff`** (automate-lanes subcommand; sibling: `scope-outside`; `grep -rlF 'scope-outside' loomwright/` → 11 files) — must be named in:
  - `loomwright/scripts/automate-lanes.sh` — header usage list and dispatcher `case` — extend.
  - `loomwright/scripts/test-automate-lanes-modules.sh` — the `<subcommand>:<function>` map (`scope-outside:lanes_scope_outside`) — extend.
  - `loomwright/scripts/lane-policy.sh`, `loomwright/docs/LANE_GATES.md`, `loomwright/docs/vendor-coupling-manifest.json`, `skills/supervisor-readiness/launch-pad/*.md`, `test-automate-lanes.sh` — no change: they describe the Launch Pad `LP-SCOPE` gate's use of `scope-outside`, not a subcommand list.
- **`terraform/`, `packages/contracts/`** (risk patterns; sibling: `migrations/`) — `classify-risk.sh` `GENERIC_GLOBS` and its header comment, the risk-table copy in `docs/result-schemas/supervisor-result.md` — extend; `fixtures/corpus-briefs/done/2026-09-16-verify-impact-pass.md` (a done brief quoting the old list) — no change: an archived fixture.
- **`tier brief written <brief>`** (brief-record Progress token; siblings: `launch-pad saved `, `brief resumed `, `died phase resumed `; `grep -rnF 'launch-pad saved' loomwright/scripts` → readers in `automate-next-step.sh`, `progress-line-match.sh`, `read-token-ledger.sh`, `automate-lanes.d/{drift,scope,status-read}.sh`) — must be named in:
  - `automate-next-step.sh` `ns_segment_brief`, `ns_died_rec`, `ns_checkpoint_task`, `ns_item_last_ran` — extend (each also resets at `tier: trivial → standard`).
  - `progress-line-match.sh` `PROGRESS_PLAN_END_JQ='def plan_end: test("^launch[- ]?pad:?( brief)? saved"; "i");'` — extend to `tier brief written`.
  - `read-token-ledger.sh`, `automate-lanes.d/status-read.sh` — no change: they read the boundary through `plan_end`.
  - `automate-next-step.sh` `ns_released_brief`, `ns_revise_note`, `automate-lanes.d/drift.sh`, `automate-lanes.d/scope.sh` — no change: lane-only readers, and a lane never tiers.
  - `automate-next-step.sh` phase-done set (`if (index(x, "launch-pad saved ") == 1) done["launch-pad"] = 1`) — no change: no Launch Pad phase ran, so the budget record must not count one.
- **`/automate` Supervisor forward set** (sibling: `--max-tokens`) — `ns_run`'s comment, `docs/result-schemas/automate-run.md`'s forward-set sentence, `commands/supervisor.md`'s `--sdk-runner` row — extend with `--red-team` for a risky item; `skills/autonomous-loop/SKILL.md` "the loop forwards exactly four flags" and `test-non-interactive-gates-seam.sh` (g) — no change: `/autonomous`'s set.
- **`22-tier`, `19-tier-route`** (test parts; siblings: `17-right-size`, `24-died-phase-resume`) — `TAH_PARTS` / `TAH_GROUPS` / source line in `test-automate-helpers.sh`; `TNS_PARTS` / `TNS_GROUPS` / `pg_want` line in `test-automate-next-step.sh` — extend.
- **`tier_exceeded`** (SUPERVISOR_RESULT `error` value; sibling: `release_refold_refused`) — must be named in:
  - `loomwright/docs/result-schemas/supervisor-result.md` — the additive `error:` value bullets — extend.
  - `loomwright/skills/async-orchestration/finalize.md`, `loomwright/agents/supervisor.md` — the FINALIZE abort list — extend.
  - `loomwright/scripts/validate-supervisor-result.py` — no change: it does not enumerate `error` (rule 10 only).
  - `loomwright/scripts/test-check-contract-parity.sh`, `loomwright/docs/loop-inventory/supervisor.md`, `review-heal-next-step.sh` — no change unless their checks flag the new sentence: the parity manifest covers the re-fold contract, not every error; the inventory gains a row only if its own check names the new prose.
- **`tier_exceeded`** (no-PR status token) — `ns_no_pr_class`'s `owner` / `gate` lists — no change: a re-route never reaches the no-PR stop.
- **New prose units in `per-item-loop.md`** — `scripts/fixtures/automate-golden/MAP.tsv` — one row per new `###` heading or numbered line (`judgment — covered at the step boundary: <case>` is allowed) — extend.

## Pin mutations

| Pin | Mutation (one line, applied to the code the pin protects) |
|-----|-------------------------------------------------------------|
| `loomwright/scripts/test-automate-helpers.d/22-tier.sh` — 3-source + 5-test item ⇒ `trivial` | flip the default `3` → `2` in the new `tier_trivial_source_files()` reader in `loomwright/scripts/automate-helpers.d/config.sh` |
| `loomwright/scripts/test-automate-helpers.d/22-tier.sh` — 3-source + 5-test item ⇒ `trivial` (the split) | make the shared split function in `right-size.sh` classify every entry as source (delete its test-path branch) — the item reads 8 source ⇒ `standard` |
| `loomwright/scripts/test-automate-helpers.d/22-tier.sh` — `classify-risk` stub exit 1 ⇒ `risky` | in `tier.sh`, map a failed `classify-risk` call to `standard` instead of `risky` |
| `loomwright/scripts/test-automate-helpers.d/22-tier.sh` — `terraform/` entry ⇒ `risky` | remove the new `terraform/` word from `GENERIC_GLOBS` in `loomwright/scripts/classify-risk.sh` |
| `loomwright/scripts/test-classify-risk.sh` — `packages/contracts/` path ⇒ `high_risk: true` | remove the new `packages/contracts/` word from `GENERIC_GLOBS` in `loomwright/scripts/classify-risk.sh` |
| `loomwright/scripts/test-automate-lanes.d/08-scope-regate.sh` — `scope-diff` with a `changelog.d/x.md` change ⇒ `inside` | delete `case "$f" in changelog.d/*) continue ;; esac` in the extracted function in `loomwright/scripts/automate-lanes.d/readiness.sh` |
| `loomwright/scripts/test-automate-helpers.d/22-tier.sh` — `--override trivial` on risky ⇒ `tier_override_refused` | delete the risky-lowering refusal branch in `tier.sh` |
| `loomwright/scripts/test-automate-helpers.d/22-tier.sh` — `tier-scope` out-of-Touches path ⇒ `over` | in `tier.sh`'s `tier-scope`, ignore `scope-diff`'s `outside` answer (count only) |
| `loomwright/scripts/test-automate-next-step.d/19-tier-route.sh` — trivial item emits no `launch-pad` spawn | in `ns_picked`, send the `tiering: on` branch to `NEXT=plan` instead of `NEXT=tier` |
| `loomwright/scripts/test-automate-next-step.d/19-tier-route.sh` — risky invocation carries `--red-team` | delete the `--red-team` append line in `ns_run` |
| `loomwright/scripts/test-automate-next-step.d/19-tier-route.sh` — `tier_exceeded` re-routes to `plan` | delete the `tier_exceeded` branch in `ns_run_record` |
| `loomwright/scripts/test-automate-next-step.d/19-tier-route.sh` — `tiering: off` runs no `tier` step | read `- tiering: off` as on in the `ns_picked` gate |
| `loomwright/scripts/test-supervisor-next-step.sh` — out-of-Touches trivial diff parks `failed` `tier_exceeded`, no marker | delete the `tier-scope` call in `sn_finalize_marker` |

## Subtask Structure

| # | Title | Acceptance Criteria Subset | Est. Files (modify/create) | Skills | Status |
|---|-------|---------------------------|---------------------------|--------|--------|
| 1 | The `tier` helper family (verdict, trivial brief writer, scope check), the shared scope-fence matcher, the two risk patterns | AC1–AC11 | 14 modify, 3 create | `skills/automate-loop/SKILL.md`, `skills/unit-testing/SKILL.md` | LAUNCHABLE |
| 2 | Route by tier in the `/automate` driver, the Supervisor scope stop, owner control, docs, evidence | AC12–AC24 | 17 modify, 3 create | `skills/automate-loop/SKILL.md`, `skills/async-orchestration/SKILL.md`, `skills/supervisor-readiness/SKILL.md` | BLOCKED (by #1) |

### Subtask Contracts

```yaml
# Subtask 1
provides:
  - {kind: "file", path: "loomwright/scripts/automate-helpers.d/tier.sh"}
  - {kind: "symbol", path: "loomwright/scripts/automate-helpers.d/tier.sh", name: "tier_scope"}
  - {kind: "symbol", path: "loomwright/scripts/automate-helpers.d/tier.sh", name: "tier_brief"}
  - {kind: "symbol", path: "loomwright/scripts/automate-helpers.d/config.sh", name: "tier_trivial_source_files"}
  - {kind: "symbol", path: "loomwright/scripts/automate-helpers.d/config.sh", name: "tier_trivial_total_files"}
  - {kind: "symbol", path: "loomwright/scripts/automate-helpers.sh", name: "_ah_source tier"}
  - {kind: "file", path: "loomwright/scripts/fixtures/automate-helpers-help/tier.golden"}
  - {kind: "file", path: "loomwright/scripts/test-automate-helpers.d/22-tier.sh"}
  - {kind: "symbol", path: "loomwright/scripts/automate-lanes.d/scope.sh", name: "lanes_scope_diff"}
  - {kind: "symbol", path: "loomwright/scripts/classify-risk.sh", name: "packages/contracts/"}
requires: []
lanes:
  - "loomwright/scripts/automate-helpers.d/tier.sh"
  - "loomwright/scripts/automate-helpers.d/right-size.sh"
  - "loomwright/scripts/automate-helpers.d/config.sh"
  - "loomwright/scripts/automate-helpers.sh"
  - "loomwright/scripts/fixtures/automate-helpers-help/tier.golden"
  - "loomwright/scripts/test-automate-helpers-dispatch.sh"
  - "loomwright/scripts/test-automate-helpers.sh"
  - "loomwright/scripts/test-automate-helpers.d/22-tier.sh"
  - "loomwright/skills/automate-loop/helpers.md"
  - "loomwright/scripts/classify-risk.sh"
  - "loomwright/scripts/test-classify-risk.sh"
  - "loomwright/docs/result-schemas/supervisor-result.md"
  - "loomwright/scripts/automate-lanes.d/readiness.sh"
  - "loomwright/scripts/automate-lanes.d/scope.sh"
  - "loomwright/scripts/automate-lanes.sh"
  - "loomwright/scripts/test-automate-lanes-modules.sh"
  - "loomwright/scripts/test-automate-lanes.d/08-scope-regate.sh"
external_requires: []

# Subtask 2
provides:
  - {kind: "symbol", path: "loomwright/scripts/automate-next-step.sh", name: "tier brief written"}
  - {kind: "symbol", path: "loomwright/scripts/automate-next-step.sh", name: "--red-team"}
  - {kind: "symbol", path: "loomwright/scripts/supervisor-next-step.sh", name: "tier_exceeded"}
  - {kind: "file", path: "loomwright/scripts/test-automate-next-step.d/19-tier-route.sh"}
  - {kind: "symbol", path: "loomwright/commands/automate.md", name: "--tier"}
  - {kind: "symbol", path: "loomwright/skills/automate-loop/run-file.md", name: "tiering"}
  - {kind: "file", path: "changelog.d/automate-tier-routing.md"}
  - {kind: "file", path: "docs/evidence/automate-tier-routing.md"}
requires:
  - {from: "1", kind: "symbol", path: "loomwright/scripts/automate-helpers.d/tier.sh", name: "tier_scope"}
  - {from: "1", kind: "symbol", path: "loomwright/scripts/automate-helpers.d/tier.sh", name: "tier_brief"}
lanes:
  - "loomwright/scripts/automate-next-step.sh"
  - "loomwright/scripts/supervisor-next-step.sh"
  - "loomwright/scripts/test-automate-next-step.sh"
  - "loomwright/scripts/test-automate-next-step.d/19-tier-route.sh"
  - "loomwright/scripts/test-supervisor-next-step.sh"
  - "loomwright/scripts/fixtures/automate-golden/MAP.tsv"
  - "loomwright/skills/automate-loop/per-item-loop.md"
  - "loomwright/skills/automate-loop/run-file.md"
  - "loomwright/skills/automate-loop/intake.md"
  - "loomwright/skills/async-orchestration/finalize.md"
  - "loomwright/commands/automate.md"
  - "loomwright/agents/supervisor.md"
  - "loomwright/docs/result-schemas/automate-run.md"
  - "loomwright/docs/result-schemas/supervisor-result.md"
  - "loomwright/commands/supervisor.md"
  - "loomwright/scripts/progress-line-match.sh"
  - "loomwright/docs/loop-inventory/supervisor.md"
  - "loomwright/docs/prompt-token-budgets.json"
  - "loomwright/docs/ARCHITECTURE_CONTRACTS.md"
  - "changelog.d/automate-tier-routing.md"
  - "docs/evidence/automate-tier-routing.md"
external_requires:
  - "a sandbox git repo with a GitHub remote the worker may push to and open a PR on, plus the ability to start a nested `claude -p` /automate session (Validation 4); absent ⇒ AC24's FAIL-with-reason form"
```

## Context Pack

### Pack 1
- check: bash loomwright/scripts/test-automate-helpers.sh --part 22-tier && bash loomwright/scripts/test-automate-helpers-dispatch.sh && bash loomwright/scripts/test-classify-risk.sh && bash loomwright/scripts/test-automate-lanes.d/08-scope-regate.sh
- loomwright/scripts/automate-helpers.d/right-size.sh:121-170 — `_rsz_root`, `_rsz_count`, `_rsz_set` (the Touches read to reuse; the split function goes beside it)
- loomwright/scripts/automate-helpers.d/right-size.sh:419-470 — `right_size` argument and item-list handling to mirror for `tier`'s inputs
- loomwright/scripts/automate-helpers.d/config.sh:125-151 — the threshold reader block and `_cfg_nonneg_int`
- loomwright/scripts/automate-helpers.sh:156-230 — the family loader, `_AH_HELP_SEGMENTS`, `_ah_usage`'s fail-closed rules
- loomwright/scripts/classify-risk.sh:8-35 — the `--paths` contract and output object
- loomwright/scripts/test-automate-helpers.sh:378-420 — `TAH_PARTS`, `TAH_GROUPS`, the part-source lines
- loomwright/scripts/automate-lanes.d/readiness.sh:248-340 — `_lanes_declared`, `_lanes_brief_paths`, `_lanes_is_declared`
- loomwright/scripts/automate-lanes.d/readiness.sh:399-413 — the scope-fence loop to extract (the `changelog.d/` exemption)
- loomwright/scripts/automate-lanes.d/scope.sh:23-60 — `lanes_scope_outside`, the shape for `lanes_scope_diff`
- loomwright/scripts/classify-risk.sh:125-140 — the heuristic data lists (`GENERIC_GLOBS`)

### Pack 2
- check: bash loomwright/scripts/test-automate-next-step.sh --part 19-tier-route && bash loomwright/scripts/test-supervisor-next-step.sh && bash loomwright/scripts/test-automate-golden.sh
- loomwright/scripts/automate-next-step.sh:3127-3170 — `ns_picked`: where `NEXT=plan` becomes `NEXT=tier` under `- tiering: on`
- loomwright/scripts/automate-next-step.sh:3459-3465 — `ns_segment_brief`'s awk (read `tier brief written`, reset on re-route)
- loomwright/scripts/automate-next-step.sh:3499-3519 — `ns_plan`, the Launch Pad spawn the trivial route skips
- loomwright/scripts/automate-next-step.sh:3731-3849 — `ns_run`: the Supervisor phase invocation and its forward set (`--red-team` joins here)
- loomwright/scripts/automate-next-step.sh:3881-3952 — `ns_run_record`'s no-PR branch (the `tier_exceeded` re-route)
- loomwright/scripts/automate-next-step.sh:5509-5573 — `ns_dispatch` (the new `tier` arm)
- loomwright/scripts/supervisor-next-step.sh:1148-1170 — `sn_finalize_marker` (the scope check goes before `write-marker`)
- loomwright/scripts/test-automate-next-step.d/07-doc-mirror.sh:1-20 — the arm list and `what` pins
- loomwright/scripts/test-automate-next-step.sh:286-300 — `TNS_PARTS` / `TNS_GROUPS`

## Parallelism Analysis

### Dependency Graph
```
Subtask 2 ──→ Subtask 1
```

### File Overlap Matrix

| Group A | Group B | Overlapping Files | Serialize? |
|---------|---------|-------------------|------------|
| Subtask 1 | Subtask 2 | `loomwright/docs/result-schemas/supervisor-result.md` (ordered: 2 after 1) | YES (by `requires`) |

### Batch Plan
- **Batch 1:** Subtask 1
- **Batch 2:** Subtask 2 (after Subtask 1)
- **Recommended workers:** 1
- **Estimated batches:** 2

## Skill References

| Subtask | Skills |
|---------|--------|
| 1 | `skills/automate-loop/SKILL.md` (§1.5 helpers), `skills/unit-testing/SKILL.md` |
| 2 | `skills/automate-loop/SKILL.md` (per-item loop, run file, intake), `skills/async-orchestration/SKILL.md` (FINALIZE), `skills/supervisor-readiness/SKILL.md` (brief template the trivial brief must satisfy) |

## Risk Assessment

| Risk | Impact | Mitigation |
|------|--------|------------|
| `classify-risk.sh` gains `terraform/` and `packages/contracts/`: in EVERY repo a diff under them now reads high-risk, so gate-eval condition 6 parks it and `LP-SAVE` escalates — stricter, never looser; the gate's conditions are unchanged | MEDIUM | Called out in the changelog fragment; test-classify-risk.sh pins both modes; no exclude is added (the file forbids one) |
| Extracting the lane scope fence's loop could change `lane-readiness`'s report | MEDIUM | Pure extraction; the existing `02-readiness-to-convert.sh` / `08-scope-regate.sh` scope-fence cases must pass with no edit |
| Feasibility (Phase 2.5): the plan needs files outside the requirement's Touches (listed in `## Scope widening`) | MEDIUM | Recorded for the coordinator's scope re-gate before any code is written; each is a registry, mirror or doc the gates require, none is another lane's subject |
| Feasibility (Phase 2.5): borderline scope (~36 files, two golden-covered drivers) | HIGH | Split `context-bound` into two serial subtasks; the `standard` path is protected by the `- tiering:` gate, so the existing goldens must pass with no edit (AC13) |
| A trivial verdict on a change that is not trivial | HIGH | Fail-closed defaults (AC5), the mechanical `tier-scope` stop before any marker/push (AC16), the re-route to `standard` (AC17), and the unchanged owned drain on every PR |
| Losing Plan Review where it caught real problems (ENT-10442's missed 588-line spec) | MEDIUM | A missed shared file shows as an out-of-Touches path at `tier-scope` and re-routes to `standard`; the trivial route keeps Phase 4.5 and the drain |
| The re-route leaves the trivial feature branch (`feature/<slug>-trivial`) and its job in `failed/` | LOW | The `-trivial` suffix keeps the standard Supervisor from reusing it; the re-route line names the branch; `/janitor` lists it |
| The trivial route still pays the full Supervisor phase (Phase 4.5 included), so the saving is Launch Pad + Plan Review only | MEDIUM | Honest limit, measured by AC24; `revisit when` in `## Design decisions` names the follow-up |
| Prior churn (postmortem ledger): `automate-helpers.sh` (53), `per-item-loop.md` (31), `automate-next-step.sh` (27), `supervisor-next-step.sh` (3) — recurring `self_heal_churn` / `drain_churn`, with a `self_heal_miss` | HIGH | Write the route cases (AC21) before the driver change and run the pin mutations above; keep prose and driver mirrors in the same commit (doc-mirror D, MAP.tsv) |
| Prompt growth past token budgets (`commands/automate`, `skills/automate-loop`, `skills/async-orchestration`, `agents/supervisor`) | MEDIUM | Re-baseline each in `prompt-token-budgets.json` + the `ARCHITECTURE_CONTRACTS.md` mirror in the same PR; keep prose to pointers at the helper's usage lines |
| AC24's running-system validation needs a nested `/automate` with a pushable sandbox remote | MEDIUM | The evidence file records the real run or a declared FAIL with the reason; the `/automate` validation gate reads the `Verdict:` line, so a missing run surfaces at GATE instead of hiding |

## Configuration
- **Workers:** 1
- **Mode:** sequential
- **Estimated batches:** 2
- **Base Branch:** main
- **Split reason:** context-bound

## Handoff
```
/supervisor job: .supervisor/jobs/pending/2026-12-15-automate-routes-each-item-by-tier.md
```

## Outcome
- **Status:** completed
- **Completed:** 2026-12-16T07:09:37Z
- **PR:** https://github.com/vikashruhilgit/loomwright/pull/1208
- **Branch:** feature/automate-routes-each-item-by-tier
- **Files changed:** 43
- **Heal loop ran:** true
- **Heal decision:** PASS
- **Heal iterations:** 2
- **Red team advisory:** disabled
- **Until-mergeable dispatched:** false
- **Test guard:** armed
- **Summary:** /automate now gives each item a script-made tier (trivial / standard / risky) and routes it by tier: trivial skips Launch Pad and runs one Supervisor phase on a tier-brief brief, standard keeps today's route byte for byte, risky adds --red-team. The Supervisor driver stops a trivial branch that outgrew its tier (tier_exceeded) and /automate re-plans it as standard. Two subtasks (sequential); Phase 4.5 ran 3 reviews and 2 fix rounds (round 1: bump-fold false over, cross-segment tier read, lane-guard pin, return-to-base before the re-plan, the shared Source-requirement reader for a red CI check; round 2: three red CI suites not mapped by --affected, trail-gate --from coverage, the AC17 pinned line). Ground truth 2/2 pass. AC24's evidence file declares Verdict: FAIL (no live nested /automate run was authorised). CI on the final head c3dd1801 was still pending at hand-off; the /automate owned drain reads it.

## Not verified
- **test-automate-helpers.4.sh end to end after the SG1 fix** — only parts 20 and 22 re-run by the worker; later covered by the Supervisor's ci-local --affected (subtask 1)
- **a tier-brief brief run by a real /supervisor job: session** — needs a live Supervisor run (subtask 1)
- **tier-brief refusal branches (item outside --root, no Acceptance Criteria, no base commit)** — no suite cases (subtask 1)
- **a live nested /automate run (AC24 Validation 4)** — not authorised; the evidence file declares FAIL (subtask 2)
- **the coordinator's INIT writing `- tiering:` / `- tier:`** — prose only, no model run observed (subtask 2)
- **the standard Supervisor run after a tier_exceeded re-route** — the route test stops at the Launch Pad spawn (subtask 2)
- **the intake tier line** — prose only, no intake run observed (subtask 2)
