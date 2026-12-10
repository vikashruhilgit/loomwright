# Supervisor Job: READY means every check at the head is green, not only the required ones

## Environment
- **Project:** ~/studio-work/loomwright-lanes/automate-2026-12-09-005520/L1
- **CLAUDE.md:** ✓ Found (fresh)
- **Git:** clean (0 files), branch: main
- **GitHub CLI:** ✓ Authenticated
- **Blockers:** 0 | **Warnings:** 0
- **Source requirement:** .supervisor/requirements/2026-12-05-093301-ready-means-every-check-at-the-head-is-green.md
- **Base commit:** 1166b0773a4db1bdb70d8281cdcdff6598f3be4b

## Feasibility

| # | Check | Verdict | Detail |
|---|-------|---------|--------|
| 1 | Tech Stack Compatibility | GO | bash + jq + `gh`, exactly what every touched script already uses |
| 2 | Dependency Availability | GO | no new dependency; `gh pr view --json statusCheckRollup` is already read by the drain and the gate |
| 3 | Architecture Fit | GO | follows the sourced-library precedent (`required-checks-named.sh`, sourced by both `review-heal-next-step.sh` and `wait-for-checks.sh`) |
| 4 | Scope vs Supervisor Capability | CAUTION | ~18 files with tests, fixtures and docs (> 12) — split `context-bound` into 2 sequential subtasks; several needed paths sit outside the requirement's Touches (the shared library, the `.d/` test parts that hold the gate/park tests, the REVIEW_HEAL_RESULT key allow-list and schema doc) — recorded under `## Scope widening` for the coordinator |
| 5 | Hard Blockers | GO | none; Validation 5 (running-system) needs a real PR with a slow non-required check, owner-run |

**Overall Verdict:** CAUTION

### CAUTION Findings (carried to Risk Assessment)
- Needs files outside Touches — Impact: MEDIUM, Mitigation: listed in `## Scope widening` (`decision: pending-coordinator`) for the wave coordinator's re-gate.

## Task
**Goal:** Make READY (the owned drain's verdict, the `--auto-merge` gate's condition 5, and the GATE step's READY park) mean that no check at the judged head is failing or still running — required or not — with owner exceptions only through a named `.supervisor/config.json` `ignore_checks` list.

**Problem Statement:**
The owner, who reads Loomwright's final READY / "all good" line before merging, needs that line to mean every check at the head is green because issue #700 showed a red head being declared READY, parked `ready_for_release` and merged by `wave-build`.
Currently, `review-heal-next-step.sh` `rh_read` judges only "required ∪ review-producing" checks, `rh_wait` / `wait-for-checks.sh` waits only on that set, `rh_confirm` waits `--required-only`, `automate-helpers.sh` `gate_eval` condition 5 reads only the protection payload's required contexts when protection exists, and nothing re-reads the rollup between the drain and the park. This causes a non-required check (an e2e suite, a deploy check) to be pending or red while READY is declared and the PR is parked or merged.
Success looks like: a non-required pending check is waited on and listed in `checks_waited`; a non-required red check blocks READY (fix round, or ESCALATED `non_required_check_failed <name>`); the gate parks `checks_not_green` naming the check; the READY park re-reads the head rollup and refuses with `check_red_after_ready <name>` / `check_pending_after_ready <name>`; `ignore_checks` names are excluded and printed as `ignored: <name>`.

## Design decisions
- decision: where the whole-rollup judgement and the `ignore_checks` reader live (four consumers: the drain, `wait-for-checks.sh`, the gate's condition 5, the GATE park re-read) — T2 (a CREATE script)
  chosen: one new sourceable library `loomwright/scripts/checks-rollup.sh` (functions `checks_rollup_ignore_list` and `checks_rollup_judge`, plus a CLI form `bash checks-rollup.sh head <pr> --sha <sha> --root <dir>` for `automate-next-step.sh`), sourced the way `review-heal-next-step.sh` and `wait-for-checks.sh` already source `required-checks-named.sh`
  rejected: an inline jq judgement in each of the four files — fails "blast radius"/"reversibility" (four copies of the green/pending/failing state table drift; `skills/supervisor-readiness/SKILL.md` §"Module layout" forbids a third copy)
  rejected: a new `automate-helpers.sh` subcommand — fails "blast radius" (a 1292-line file past the 500-line threshold, and the review-heal drain would then depend on the `/automate` engine's helper for a check judgement it owns)
  evidence: `grep -rlF required-checks-named.sh loomwright/scripts` → sourced by `review-heal-next-step.sh` (`. "$HERE/required-checks-named.sh"`) and `wait-for-checks.sh` (`. "$WFC_DIR/required-checks-named.sh"`), 35 lines, no registration anywhere else; the green-state table exists today in five scripts (`GREEN_STATES='["SUCCESS","NEUTRAL","SKIPPED"]'` in the drain, the `ascii_downcase` success/neutral/skipped test in `gate_eval`, `wait-for-checks.sh`'s own completed-state test, an inline whole-rollup green test in `automate-merge-watch.sh`, and `phase45-ci-read.sh`) — the first three move onto the library here; merge-watch and `phase45-ci-read.sh` stay OUT of scope (neither declares READY)
  revisit when: `automate-merge-watch.sh`, `phase45-ci-read.sh` (or another consumer) needs the same judgement — it then sources the library instead of keeping its own copy; or the library passes ~200 lines
  status: confirmed

## Acceptance Criteria

**Happy path**
- [ ] AC1 — Given a PR whose required checks are green and one non-required check is still running, when the drain reaches its terminal round, then it waits for that check (within `check_wait_timeout`) before deciding, and `REVIEW_HEAL_RESULT.checks_waited` lists it.
- [ ] AC2 — Given a non-required check that ends FAILURE / TIMED_OUT / CANCELLED / ACTION_REQUIRED at the judged head, when the drain decides, then it does not return READY. The red check is handled like a red required check: a fix round when the failure is code-caused, else ESCALATED with a named reason (`non_required_check_failed <name>`). This holds on BOTH READY paths: the `converged` path (`rh_decide`) and the `sub_floor_converged` confirm path (`rh_confirm` → `drain-subfloor-decision.sh decide`), so a non-required red at the confirm pass never yields READY.
- [ ] AC3 — Given every check at the head is SUCCESS, NEUTRAL or SKIPPED, when the drain decides, then today's READY path is unchanged (every existing `review-heal-golden` READY fixture stays byte-identical EXCEPT `named-required-ready`, whose rollup carries a red non-required StatusContext `Vercel – widgets` that this change deliberately stops ignoring: its suite config gains `"ignore_checks": ["Vercel – widgets"]`, so it stays READY converged and now also prints `checks_ignored: ["Vercel – widgets"]`, and a new control case runs the same fixture with no ignore entry ⇒ not READY).
- [ ] AC4 — Given `--auto-merge`, when `gate-eval` evaluates condition 5, then it reads the WHOLE rollup at the live head: any failing, pending or in-progress check parks `checks_not_green` naming the check (`PARK: checks_not_green — <name>[, <name>…]`), whether or not branch protection lists it.
- [ ] AC5 — Given the GATE step is about to park READY (`awaiting_merge` — in every mode, `--auto-merge` included, since gate-eval can PARK at conditions 1–4 before condition 5 judges any check — or a lane's `ready_for_release`), when it runs, then it re-reads `statusCheckRollup` at the head once more and refuses the READY park (`check_red_after_ready <name>` / `check_pending_after_ready <name>`) if anything is not green, so a check that turned red after the drain is caught. The refusal parks `escalated` with the EXISTING `escalation_cause` values (`check_red` / `check_pending`) and `escalation_check` = the first named check; the named reason is carried in the `## Progress` park line.

**Owner control**
- [ ] AC6 — Given `.supervisor/config.json` `ignore_checks: ["<name>", …]`, when any of the reads above judges the rollup, then a check named there is ignored. An ignored check is printed as `ignored: <name>` — in REVIEW_HEAL_RESULT as the new optional key `checks_ignored: [<name>, …]` (one `ignored: <name>` line in the drain's PR comment detail), on gate-eval's stdout as `ignored: <name>` lines before its one verdict line, and in the GATE park's `## Progress` line — never silently dropped.
- [ ] AC7 — Given `ignore_checks` is malformed (not an array of non-empty strings), when a read runs, then nothing is ignored and one advisory line names the malformed key (`ignore_checks_malformed — .supervisor/config.json ignore_checks must be an array of non-empty check names; nothing ignored`) — fail toward judging, never toward ignoring.

**Must not change**
- [ ] AC8 — Branch-protection discovery and `required_checks` (`rh_required` in `review-heal-next-step.sh`) still decide what is REQUIRED for the merge-readiness line; this change only widens what must be green, never narrows it. Gate condition 5's stricter bar for a NAMED required context (a SKIPPED required check parks) is kept, and the whole-rollup test is added after it.
- [ ] AC9 — `review-heal` / `/review-pr` still never merge; the `--auto-merge` gate stays the only executor of `gh pr merge --squash` (`grep -rn "gh pr merge --squash" loomwright/ | grep -viE "no |never |not "` prints no new path).

**Validation (from the requirement — must pass before merge)**
- [ ] AC10 — `bash loomwright/scripts/test-review-heal-next-step.sh` passes with cases: non-required pending ⇒ waited; non-required red ⇒ not READY (converged path); non-required red at the sub-floor confirm pass ⇒ ESCALATED `confirming_pass_failed`, never `READY sub_floor_converged`; non-required red classified `untrusted_infra` by `ci-run-probe.sh` (a startup failure) ⇒ ESCALATED `non_required_check_failed <name>`; all green ⇒ READY unchanged; `ignore_checks` honoured and printed; malformed `ignore_checks` ⇒ nothing ignored. `bash loomwright/scripts/test-wait-for-checks.sh` passes with `--all-checks` cases (a pending non-required check is waited; `required=` reports the whole judged scope) and `--ignore-checks` cases (an ignored red check does not make `required=red`).
- [ ] AC11 — `bash loomwright/scripts/test-automate-helpers.sh` passes with a protected-branch fixture whose non-required check is red ⇒ `PARK: checks_not_green — <name>`.
- [ ] AC12 — `bash loomwright/scripts/test-automate-next-step.sh` passes with a READY drain result whose rollup turned red ⇒ the park is refused with the named reason, in three cases: a sequential awaiting_merge park, a lane `ready_for_release` park, and an `--auto-merge` run whose gate-eval PARKs before condition 5 (`PARK: unprotected_branch`) with a red non-required check; plus an unreadable head rollup ⇒ the READY park refused (fail CLOSED).
- [ ] AC13 — `bash scripts/ci-local.sh --affected` passes, and `bash scripts/check-version-bump.sh` passes with the `changelog.d/ready-means-every-check-green.md` fragment (a lane PR carries the fragment only, never a bump).
- [ ] AC14 — Running system (Validation 5, owner-run): one `/review-pr --until-mergeable` on a real PR in a repo with a required fast check and a slower non-required check; a committed evidence file `docs/evidence/ready-means-every-check-green.md` carries that run's `checks_waited` line naming the slow check under the column-0 line `Verdict: PASS for 2026-12-05-093301-ready-means-every-check-at-the-head-is-green Validation 5`, and the PR body links to it. Until the owner runs it, the file holds the procedure and the line is absent (the `/automate` validation gate then parks `validation_unrun`, by design).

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

## Scope widening
Paths this plan needs outside the requirement's `## Touches` (lane run — recorded for the coordinator's re-gate, never asked here):
- `loomwright/scripts/checks-rollup.sh` — CREATE: the one shared home for the rollup judgement and the `ignore_checks` reader (see `## Design decisions`).
  - decision: pending-coordinator
- `loomwright/scripts/test-automate-helpers.d/05-gate-eval.sh`, `loomwright/scripts/test-automate-helpers.d/06-gate-eval-tail.sh` — `test-automate-helpers.sh` (in Touches) is a dispatcher; its gate-eval cases live in these parts, and their exact `PARK: checks_not_green` pins gain the ` — <name>` suffix.
  - decision: pending-coordinator
- `loomwright/scripts/test-automate-next-step.d/02-branches.sh` — `test-automate-next-step.sh` (in Touches) is a dispatcher; the park re-read cases go in this part.
  - decision: pending-coordinator
- `loomwright/scripts/fixtures/automate-golden/gate-eval-checks-not-green-park/**` — its `expected.out` / `expected.md` pin `PARK: checks_not_green` and gain the check-name suffix; any other golden whose GATE pass now runs the head re-read gets a rollup stub, never a weakened expectation.
  - decision: pending-coordinator
- `loomwright/scripts/test-automate-trail.d/01-sidecar-trail-pr.sh` — one new case: a REVIEW_HEAL_RESULT carrying `checks_ignored` is accepted (pins the allow-list extension).
  - decision: pending-coordinator
- `loomwright/scripts/automate-trail.d/sidecar.sh` — its closed `RH_V2_ALLOWED` key set must name the new `checks_ignored` key or a sidecar carrying it is refused.
  - decision: pending-coordinator
- `loomwright/docs/result-schemas/review-heal-result.md`, `loomwright/docs/result-schemas/review-heal-next-step.md` — `docs/RESULT_SCHEMAS.md` (in Touches) is an index that points here; `checks_ignored`, the widened `checks_waited` meaning and the `non_required_check_failed` reason are documented here.
  - decision: pending-coordinator
- `loomwright/scripts/drain-subfloor-decision.sh` — header doc only (code unchanged): its `--wait-line '<the ONE line wait-for-checks.sh --required-only printed>'` usage line now reads `--all-checks`, and its decision table says `required=` is the whole judged scope under `--all-checks`.
  - decision: pending-coordinator
- `loomwright/docs/loop-inventory/review-heal.md` — UNCONDITIONAL: row RH-188 restates the confirm pass's `wait-for-checks.sh --required-only --names`; it is updated in the same change (advisory house rule on restated copies). `loomwright/docs/loop-inventory/automate-loop.md` — rows describing condition 5 / the READY park, updated whenever `bash loomwright/scripts/test-loop-inventory.sh` or a grep for `checks_not_green` shows a restated copy.
  - decision: pending-coordinator
- `docs/evidence/ready-means-every-check-green.md` — CREATE: the Validation 5 evidence file (AC14).
  - decision: pending-coordinator

- `loomwright/docs/loop-inventory/automate-loop.md`
- `loomwright/docs/result-schemas/review-heal-next-step.md`
- `loomwright/docs/result-schemas/review-heal-result.md`
- `loomwright/scripts/fixtures/automate-golden/**`
- `loomwright/scripts/fixtures/review-heal-golden/**`
- `loomwright/scripts/test-automate-helpers.d/05-gate-eval.sh`
- `loomwright/scripts/test-automate-helpers.d/06-gate-eval-tail.sh`
- accepted: LP-SCOPE 2026-12-08

## Touched-file invariants

> Grounded at base `1166b0773a4db1bdb70d8281cdcdff6598f3be4b`. Every worker re-checks the entries for the files in its lanes before hand-back.

- **`loomwright/scripts/review-heal-next-step.sh`** — keep: required discovery is untouched — `st_set required_mode protected` / `named` / `no_required_list` stay the only writers of `required_names`, and the REQUIRED red set is still computed exactly as today; the round's failing list keeps its key name `required_failing` (`st_setj required_failing "$rf"`) because `rh_probe`, `rh_round_json` → `drain-subfloor-decision.sh eligible`, the fix-worker spawn's `required_failing` list, `rh_churn`'s `"check|" + .name` fingerprints and `checks_ever_fixed` all read it — the change WIDENS that list's content to required red ∪ non-required red (each non-required entry carries `required: false`), so every one of those consumers handles a non-required red check exactly like a required one with no second list; `rh_decide`'s `ci_untrusted` branch escalates `non_required_check_failed <names>` instead when every untrusted entry is `required: false`; the check-output annotation loop stays on the old `scoped` set (required ∪ review-producing — `scoped="$(printf '%s' "$req" | "$JQ" -c --argjson rp "$rp"`), so widening never adds per-check annotation reads; `checks_waited` is the exception — rh_read's `st_setj checks_waited` reduce is re-pointed from `$scoped` to the widened judged scope (whole rollup minus `ignore_checks`), so AC1's slow non-required check is listed; the wait args keep their order with the new `--all-checks --ignore-checks <json>` inserted BEFORE `--call-max 540`, so the suite's end-anchored regexes (`--call-max 540 --named-required \["Unit Tests"\]$`) stay exact; every unknown read stays fail-CLOSED via `rh_unknown` (`an unknown gated channel never claims READY`); reuse: the state helpers `st_setj` / `stj`, `rh_escalate_to <slug> check …` for the new `non_required_check_failed` escalation (cause mode `check`, so `escalation-cause` maps it), `GREEN_STATES` replaced by the library's judgement, never a third table; mirror: the confirm pass `rh_confirm` args (`--required-only --names --call-max 540`) switch to `--all-checks --ignore-checks <json> --names`; under `--all-checks` the wait line's `required=` field is the verdict over the WHOLE judged scope (green only when every non-ignored check is green), so `drain-subfloor-decision.sh decide`'s existing `SETTLED required=green` ⇒ READY rule needs no code change and a red non-required check yields `required=red` ⇒ ESCALATED (its header documents this); `drain-subfloor-decision.sh` code is unchanged; pinned by: `loomwright/scripts/test-review-heal-next-step.sh` — including the named-mode block that asserts `the red deployment status outside the named set never blocks ⇒ READY converged` (kept green by adding `ignore_checks` to that block's `NR_UT_CFG`, never by deleting the assertion), the `required_failing` check `join(",")')" = Lint` (stays `Lint` because Vercel is ignored there), and the `--named-required` wait-args regexes — and the `loomwright/scripts/fixtures/review-heal-golden/*/expected.out` goldens (`"decision":"READY","termination_reason":"converged"`).
- **`loomwright/scripts/wait-for-checks.sh`** — keep: WITHOUT the new flags the output line is byte-unchanged (`WITHOUT the flag the output line is byte-unchanged`), a rollup for a different sha is never settled (`sha_mismatch`), `--required-only` keeps its meaning; reuse: the existing `REQUIRED_ONLY=0` / `HAVE_PATTERN=0` flag-parse idiom for `--all-checks` and `--ignore-checks <json>`; `--all-checks` with `--required-only` is a usage error (exit 2); under `--all-checks` the scope is every rollup check (plus required contexts, an absent one pending) minus `--ignore-checks`, and `required=` reports that whole scope's verdict — documented in this file's USAGE header; mirror: the `--names` grammar (`pending_names=<comma-list|none>`, `red_names=<name@run_id,...|none>`) read by `wait-for-checks-line.sh` `wfc_line_parse` — a grammar change changes that reader in the same commit (it must not change here); pinned by: `loomwright/scripts/test-wait-for-checks.sh`.
- **`loomwright/scripts/automate-helpers.sh`** — keep: gate-eval is self-resolving and fail-CLOSED (`any read failure ⇒ PARK`), refuses a ctx carrying a gate-owned key (`ctx_carries_gate_owned_key`), the NAMED required context's stricter bar stays (`A NAMED required context keeps the stricter bar: success or neutral only`), and the verdict is the LAST stdout line (`MERGE` or `PARK: <reason>`); the whole-rollup test is added after the required test, never instead of it; `gh pr merge --squash` stays in this file's gate only; reuse: the rollup already read by condition 2 (`rollup_json="$(printf '%s' "$pv" | "$JQ" -c '.statusCheckRollup // []')"`), the `--root` already passed, no second `gh pr view`; mirror: the header's `cond 5` paragraph and `skills/automate-loop/modes-and-merge-gate.md`'s "Required checks" bullet describe the new whole-rollup bar in the same change; pinned by: `loomwright/scripts/test-automate-helpers.d/05-gate-eval.sh` and `06-gate-eval-tail.sh` (`"PARK: checks_not_green"`), `loomwright/scripts/fixtures/automate-golden/gate-eval-checks-not-green-park/expected.out`.
- **`loomwright/scripts/automate-next-step.sh`** — keep: `ns_gate` routes the READY tail through `validation` then `ns_after_validation` (`NEXT=validation`); `ns_field_ok`'s closed `escalation_cause` arm (`check_pending|check_red_unrelated|check_red|findings|validation_unrun|other`) is NOT widened — the refusal reuses `check_red` / `check_pending`; the gate-eval call keeps `gl="$(printf '%s\n' "$gl" | tail -n 1)"` (extra `ignored:` lines before it are folded into the Progress line, never parsed as the verdict); a free-text progress line never starts with a reserved prefix (R12 in `test-automate-next-step.sh`); reuse: `ns_validation_escalate`'s escalated-park shape (`st_set park_kind escalated; st_set order decide-first`), `ns_progress`, `ns_lane`, `ns_mode`; the re-read runs ONCE at the top of `ns_after_validation`, before it routes to any of its three branches (lane, `--auto-merge` → `gate-eval`, sequential awaiting_merge) — so a gate-eval PARK at conditions 1–4 (which return before condition 5 and still `st_set park_kind awaiting_merge`) can never park a red head; under `--auto-merge` with a green re-read gate-eval's condition 5 then judges again at the live head (both reads, by design); an unreadable rollup refuses the READY park (fail CLOSED); pinned by: `loomwright/scripts/test-automate-next-step.sh` (R12 prefix check) and the `loomwright/scripts/fixtures/automate-golden/` GATE goldens.
- **`loomwright/scripts/test-review-heal-next-step.sh`, `loomwright/scripts/test-wait-for-checks.sh`, `loomwright/scripts/test-automate-helpers.d/05-gate-eval.sh`, `loomwright/scripts/test-automate-helpers.d/06-gate-eval-tail.sh`, `loomwright/scripts/test-automate-next-step.d/02-branches.sh`** — keep: each `.d` part's standalone guard (`if [ "${BASH_SOURCE[0]}" = "$0" ]; then exec bash`) and each suite's own stub idiom (`e6_rollup()` in 06-gate-eval-tail.sh; the drain suite's `RH_WAIT_CMD` / `LOOMWRIGHT_GH_BIN` seams); existing pins are updated in place (the `"PARK: checks_not_green"` exact matches become `"PARK: checks_not_green — <name>"`), never deleted or loosened to a prefix match; every new case asserts `merges` stays 0 where the gate is involved.
- **`loomwright/scripts/fixtures/automate-golden/gate-eval-checks-not-green-park/expected.out`, `.../expected.md`** — keep: byte-identical except the ` — <name>` suffix on the `PARK: checks_not_green` lines (`expected.out`) and the `gate-eval PARK: checks_not_green` park line (`expected.md`); any other `automate-golden` case whose GATE pass now runs the head re-read gets a green rollup stub so its expected output stays byte-identical.
- **`loomwright/scripts/drain-subfloor-decision.sh`** — keep: code unchanged; only the USAGE line (`--wait-line '<the ONE line wait-for-checks.sh --required-only printed>'`) and the decision table's `required=` wording are updated; pinned by: `loomwright/scripts/test-drain-subfloor-decision.sh`.
- **`loomwright/scripts/automate-trail.d/sidecar.sh`** — keep: the closed `RH_V2_ALLOWED` set (`"findings_dismissed", "checks_waited", "termination_reason",`) — extend with `checks_ignored` only; pinned by: `loomwright/scripts/test-automate-trail.d/01-sidecar-trail-pr.sh`.

## Closed enumerations touched

> Sibling grep at base `1166b0773a4db1bdb70d8281cdcdff6598f3be4b`: `grep -rnF 'checks_untrusted' --exclude=CHANGELOG.md . | grep -v '^./.supervisor\|^./.git/\|fixtures/'` → 19 hits in 11 files. New escalation slug sibling: `grep -rnF 'required_check_absent' --exclude=CHANGELOG.md loomwright` → 14 hits in 7 files, none a closed list (the slug is `esc_reason`, free text, not `termination_reason`).

- **`checks_ignored`** (sibling: `checks_untrusted`) — must be named in:
  - `loomwright/scripts/automate-trail.d/sidecar.sh` — closed key set `RH_V2_ALLOWED` (`"dismissed", "rules_gate", "checks_untrusted",`) — extend.
  - `loomwright/docs/result-schemas/review-heal-result.md` — the v2 field block and field table (`checks_untrusted: [{check: string, reason: string, run_id: string | null}]`) — extend (one OPTIONAL row).
  - `loomwright/scripts/review-heal-next-step.sh` — the `rh_result` emitter (`(if (.checks_untrusted // []) | length > 0 then "  checks_untrusted:"`) — extend (emitted only when non-empty, so goldens stay byte-identical).
  - `loomwright/scripts/result_nested_keys.py` — nested-object key sets (`"checks_untrusted": ("list", ["check", "reason", "run_id"], [], {}),`) — no change: `checks_ignored` is a list of strings, not of objects.
  - `loomwright/docs/rationale/review-heal.md`, `loomwright/skills/autonomous-loop/multi-iteration.md` — prose lists of v2 fields — no change: illustrative, not closed lists.
  - `loomwright/agents/review-pr.md`, `loomwright/docs/loop-inventory/review-heal.md`, `loomwright/docs/ARCHITECTURE_CONTRACTS.md`, `loomwright/scripts/ci-run-probe.sh`, `loomwright/skills/review-heal/SKILL.md`, `loomwright/scripts/test-automate-trail.d/01-sidecar-trail-pr.sh`, `loomwright/scripts/test-automate-trail.sh` — mention `checks_untrusted` behaviour, not a key enumeration — no change.
- **`non_required_check_failed`** (sibling: `required_check_absent`) — no closed list: an `rh_escalate_to` slug (`st_set esc_reason "$1"`), documented in `loomwright/docs/result-schemas/review-heal-next-step.md` beside `required_check_absent` (extend that prose list) and in `loomwright/skills/review-heal/SKILL.md`.

## Pin mutations

| Pin | Mutation (one line, applied to the code the pin protects) |
|-----|-------------------------------------------------------------|
| `loomwright/scripts/test-review-heal-next-step.sh` — non-required pending is WAITED on (the wait call carries `--all-checks`) | delete the `--all-checks` arg append in `rh_wait` in `loomwright/scripts/review-heal-next-step.sh` |
| `loomwright/scripts/test-review-heal-next-step.sh` — non-required red ⇒ not READY | delete the line that appends the non-required failing set to the round's failing list in `rh_classify` in `loomwright/scripts/review-heal-next-step.sh` |
| `loomwright/scripts/test-review-heal-next-step.sh` — `ignore_checks` honoured and `checks_ignored` printed | delete the `checks_ignored` emitter line in `rh_result` in `loomwright/scripts/review-heal-next-step.sh` |
| `loomwright/scripts/test-review-heal-next-step.sh` — malformed `ignore_checks` ⇒ nothing ignored + advisory line | flip the malformed branch's printed array `[]` to the raw config value in `checks_rollup_ignore_list` in `loomwright/scripts/checks-rollup.sh` |
| `loomwright/scripts/test-wait-for-checks.sh` — `--all-checks` waits on a non-required pending check | delete the `--all-checks)` flag-parse arm's scope set in `loomwright/scripts/wait-for-checks.sh` |
| `loomwright/scripts/test-automate-helpers.d/06-gate-eval-tail.sh` — protected branch + red non-required ⇒ `PARK: checks_not_green — <name>` | delete the whole-rollup `checks_rollup_judge` call in condition 5 of `gate_eval` in `loomwright/scripts/automate-helpers.sh` |
| `loomwright/scripts/test-automate-next-step.d/02-branches.sh` — READY drain + red rollup at the head ⇒ park refused `check_red_after_ready <name>` | delete the head re-read call in `ns_after_validation` in `loomwright/scripts/automate-next-step.sh` |
| `loomwright/scripts/test-automate-next-step.d/02-branches.sh` — unreadable head rollup ⇒ READY park refused | flip the unreadable case's refusal to a pass-through in the head re-read helper in `loomwright/scripts/automate-next-step.sh` |
| `loomwright/scripts/test-review-heal-next-step.sh` — AC1: a non-required pending check is listed in `checks_waited` | make the `checks_waited` reduce in `rh_read` in `loomwright/scripts/review-heal-next-step.sh` read `$scoped` again instead of the judged scope |
| `loomwright/scripts/test-review-heal-next-step.sh` — named-required-ready with `ignore_checks: ["Vercel – widgets"]` ⇒ READY converged + `checks_ignored` | delete the ignore-list subtraction from the drain's judged scope in `rh_classify` in `loomwright/scripts/review-heal-next-step.sh` |
| `loomwright/scripts/test-review-heal-next-step.sh` — named-required-ready with NO ignore entry ⇒ not READY (red `Vercel – widgets`) | delete the line that appends the non-required failing set to the round's failing list in `rh_classify` in `loomwright/scripts/review-heal-next-step.sh` |
| `loomwright/scripts/test-review-heal-next-step.sh` — sub-floor confirm with a red non-required check ⇒ ESCALATED `confirming_pass_failed`, not `READY sub_floor_converged` | flip `--all-checks` → `--required-only` in the `rh_confirm` args in `loomwright/scripts/review-heal-next-step.sh` |
| `loomwright/scripts/test-review-heal-next-step.sh` — non-required red classified `untrusted_infra` ⇒ ESCALATED `non_required_check_failed <name>` | delete the `non_required_check_failed` escalation line in `rh_decide` in `loomwright/scripts/review-heal-next-step.sh` |
| `loomwright/scripts/test-wait-for-checks.sh` — `--ignore-checks` excludes an ignored red check from `required=` | delete the ignore-list subtraction from the `--all-checks` scope in `loomwright/scripts/wait-for-checks.sh` |
| `loomwright/scripts/test-wait-for-checks.sh` — `--all-checks`: `required=` reports the whole scope (red non-required ⇒ `required=red`) | delete the non-required merge into the verdict under `--all-checks` in `loomwright/scripts/wait-for-checks.sh` |
| `loomwright/scripts/test-automate-helpers.d/05-gate-eval.sh` and `06-gate-eval-tail.sh` — the updated `"PARK: checks_not_green — <name>"` pins | delete the name-suffix append on condition 5's `PARK: checks_not_green` echo in `loomwright/scripts/automate-helpers.sh` |
| `loomwright/scripts/test-automate-helpers.d/06-gate-eval-tail.sh` — `ignore_checks` set ⇒ `ignored: <name>` lines before the verdict | delete the `ignored:` printf in `gate_eval` in `loomwright/scripts/automate-helpers.sh` |
| `loomwright/scripts/fixtures/automate-golden/gate-eval-checks-not-green-park/expected.out` — `PARK: checks_not_green — <name>` | delete the name-suffix append on condition 5's `PARK: checks_not_green` echo in `loomwright/scripts/automate-helpers.sh` |
| `loomwright/scripts/test-automate-trail.d/01-sidecar-trail-pr.sh` — a REVIEW_HEAL_RESULT carrying `checks_ignored` is accepted | delete the `checks_ignored` entry from `RH_V2_ALLOWED` in `loomwright/scripts/automate-trail.d/sidecar.sh` |
| `loomwright/scripts/test-automate-next-step.d/02-branches.sh` — `--auto-merge` + gate-eval `PARK: unprotected_branch` + red non-required ⇒ READY park refused | delete the head re-read call at the top of `ns_after_validation` in `loomwright/scripts/automate-next-step.sh` |

## Subtask Structure

| # | Title | Acceptance Criteria Subset | Est. Files (modify/create) | Skills | Status |
|---|-------|---------------------------|---------------------------|--------|--------|
| 1 | Shared rollup library + drain and wait widening (`checks-rollup.sh`, `wait-for-checks.sh --all-checks/--ignore-checks`, drain read/classify/decide/confirm/result, `checks_ignored` key) | AC1, AC2, AC3, AC6 (drain), AC7, AC8, AC9, AC10 | 8 modify, 1 create | `skills/review-heal/SKILL.md`, `skills/unit-testing/SKILL.md` | LAUNCHABLE |
| 2 | Gate condition 5 whole-rollup + GATE READY-park head re-read + docs, changelog fragment, evidence file | AC4, AC5, AC6 (gate + park), AC7, AC9, AC11, AC12, AC13, AC14 | 8 modify, 2 create | `skills/automate-loop/SKILL.md`, `skills/unit-testing/SKILL.md` | BLOCKED (by #1) |

### File Impact Map

| Group | Files to Modify (lines at base) | Files to Create | Confidence |
|-------|----------------|-----------------|------------|
| shared library | — | `loomwright/scripts/checks-rollup.sh` (one home: whole-rollup judgement + `ignore_checks` reader) | HIGH |
| drain (subtask 1) | `loomwright/scripts/review-heal-next-step.sh` (1525 — appended: the call sites live in `rh_read`/`rh_classify`/`rh_decide`/`rh_confirm`/`rh_result`; the logic itself goes in the library), `loomwright/scripts/test-review-heal-next-step.sh` (2228 — appended: this suite is the requirement's named Validation 1 home; new cases only, a stub rollup per case), `loomwright/scripts/wait-for-checks.sh` (663 — appended: two flags in its own scope selection; judgement from the library), `loomwright/scripts/test-wait-for-checks.sh` (1116 — appended: this script's own suite), `loomwright/scripts/automate-trail.d/sidecar.sh` (135), `loomwright/scripts/test-automate-trail.d/01-sidecar-trail-pr.sh` (543 — appended: one case in the suite that already pins the sidecar allow-list), `loomwright/skills/review-heal/SKILL.md` (610 — appended: the drain's prose authority), `loomwright/docs/result-schemas/review-heal-result.md` (138), `loomwright/docs/result-schemas/review-heal-next-step.md` (115), `loomwright/scripts/drain-subfloor-decision.sh` (220 — header doc only), `loomwright/docs/loop-inventory/review-heal.md` (RH-188 row) | — | HIGH |
| gate + park (subtask 2) | `loomwright/scripts/automate-helpers.sh` (1292 — appended: condition 5 lives in `gate_eval` here; one library call), `loomwright/scripts/test-automate-helpers.d/05-gate-eval.sh` (539 — appended: its existing `checks_not_green` pins are updated in place, no new responsibility), `loomwright/scripts/test-automate-helpers.d/06-gate-eval-tail.sh` (135), `loomwright/scripts/automate-next-step.sh` (4642 — appended: one small `ns_head_checks` step beside `ns_after_validation`, the CLI form of the library does the read), `loomwright/scripts/test-automate-next-step.d/02-branches.sh` (145), `loomwright/scripts/fixtures/automate-golden/gate-eval-checks-not-green-park/expected.out` (13), `loomwright/scripts/fixtures/automate-golden/gate-eval-checks-not-green-park/expected.md` (32), `loomwright/skills/automate-loop/modes-and-merge-gate.md` (61), `loomwright/docs/RESULT_SCHEMAS.md` (134 — index line only if a pointer is added) | `changelog.d/ready-means-every-check-green.md`, `docs/evidence/ready-means-every-check-green.md` | MEDIUM (golden fixtures whose GATE pass now runs the re-read may need a rollup stub) |

## Subtask Contracts

```yaml
# Subtask 1 — shared library + drain/wait widening (LAUNCHABLE)
provides:
  - {kind: "file", path: "loomwright/scripts/checks-rollup.sh"}
  - {kind: "symbol", path: "loomwright/scripts/checks-rollup.sh", name: "checks_rollup_judge"}
  - {kind: "symbol", path: "loomwright/scripts/checks-rollup.sh", name: "checks_rollup_ignore_list"}
  - {kind: "symbol", path: "loomwright/scripts/wait-for-checks.sh", name: "--all-checks"}
  - {kind: "symbol", path: "loomwright/scripts/wait-for-checks.sh", name: "--ignore-checks"}
  - {kind: "symbol", path: "loomwright/scripts/review-heal-next-step.sh", name: "non_required_check_failed"}
  - {kind: "symbol", path: "loomwright/scripts/review-heal-next-step.sh", name: "checks_ignored"}
  - {kind: "symbol", path: "loomwright/scripts/automate-trail.d/sidecar.sh", name: "checks_ignored"}
  - {kind: "symbol", path: "loomwright/docs/result-schemas/review-heal-result.md", name: "checks_ignored"}
requires: []
lanes:
  - "loomwright/scripts/checks-rollup.sh"
  - "loomwright/scripts/review-heal-next-step.sh"
  - "loomwright/scripts/test-review-heal-next-step.sh"
  - "loomwright/scripts/wait-for-checks.sh"
  - "loomwright/scripts/test-wait-for-checks.sh"
  - "loomwright/scripts/automate-trail.d/sidecar.sh"
  - "loomwright/scripts/test-automate-trail.d/01-sidecar-trail-pr.sh"
  - "loomwright/skills/review-heal/SKILL.md"
  - "loomwright/docs/result-schemas/review-heal-result.md"
  - "loomwright/docs/result-schemas/review-heal-next-step.md"
  - "loomwright/docs/loop-inventory/review-heal.md"
  - "loomwright/scripts/drain-subfloor-decision.sh"
  - "loomwright/scripts/fixtures/review-heal-golden/**"
external_requires:
  - "gh CLI `pr view --json statusCheckRollup,headRefOid` (already used)"

# Subtask 2 — gate condition 5 + GATE READY-park re-read (BLOCKED by #1)
provides:
  - {kind: "symbol", path: "loomwright/scripts/automate-helpers.sh", name: "checks_rollup_judge"}
  - {kind: "symbol", path: "loomwright/scripts/automate-next-step.sh", name: "check_red_after_ready"}
  - {kind: "symbol", path: "loomwright/scripts/automate-next-step.sh", name: "check_pending_after_ready"}
  - {kind: "symbol", path: "loomwright/skills/automate-loop/modes-and-merge-gate.md", name: "ignore_checks"}
  - {kind: "file", path: "changelog.d/ready-means-every-check-green.md"}
  - {kind: "file", path: "docs/evidence/ready-means-every-check-green.md"}
requires:
  - {from: "1", kind: "symbol", path: "loomwright/scripts/checks-rollup.sh", name: "checks_rollup_judge"}
  - {from: "1", kind: "symbol", path: "loomwright/scripts/checks-rollup.sh", name: "checks_rollup_ignore_list"}
lanes:
  - "loomwright/scripts/automate-helpers.sh"
  - "loomwright/scripts/test-automate-helpers.sh"
  - "loomwright/scripts/test-automate-helpers.d/05-gate-eval.sh"
  - "loomwright/scripts/test-automate-helpers.d/06-gate-eval-tail.sh"
  - "loomwright/scripts/automate-next-step.sh"
  - "loomwright/scripts/test-automate-next-step.sh"
  - "loomwright/scripts/test-automate-next-step.d/02-branches.sh"
  - "loomwright/scripts/fixtures/automate-golden/**"
  - "loomwright/skills/automate-loop/modes-and-merge-gate.md"
  - "loomwright/docs/RESULT_SCHEMAS.md"
  - "loomwright/docs/loop-inventory/automate-loop.md"
  - "changelog.d/ready-means-every-check-green.md"
  - "docs/evidence/ready-means-every-check-green.md"
external_requires: []
```

## Context Pack

### Pack 1
- check: bash loomwright/scripts/test-review-heal-next-step.sh && bash loomwright/scripts/test-wait-for-checks.sh
- loomwright/scripts/review-heal-next-step.sh:675-721 — `rh_wait`: the scoped wait call and its line handling (add `--all-checks` / `--ignore-checks`)
- loomwright/scripts/review-heal-next-step.sh:725-804 — `rh_read`: rollup normalisation, `scoped` set, `checks_waited` (keep annotation loop on the old scoped set)
- loomwright/scripts/review-heal-next-step.sh:850-857 — `rh_classify`: `required_failing` computation (add the non-required failing set)
- loomwright/scripts/review-heal-next-step.sh:1024-1054 — `rh_decide`: READY / `ci_untrusted` branches (non-required untrusted ⇒ `non_required_check_failed`)
- loomwright/scripts/review-heal-next-step.sh:1139-1175 — `rh_confirm`: `--required-only` confirm pass to widen
- loomwright/scripts/review-heal-next-step.sh:620-647 — `rh_required` (must not change)
- loomwright/scripts/wait-for-checks.sh:177-234 — flag parsing and the default pattern
- loomwright/scripts/wait-for-checks.sh:440-470 — scope membership (`review_pattern_match`, required absent ⇒ pending)
- loomwright/scripts/required-checks-named.sh:1-35 — the sourced-library precedent to copy for `checks-rollup.sh`
- loomwright/scripts/automate-trail.d/sidecar.sh:29-45 — `RH_V2_ALLOWED`

### Pack 2
- check: bash loomwright/scripts/test-automate-helpers.sh && bash loomwright/scripts/test-automate-next-step.sh
- loomwright/scripts/automate-helpers.sh:470-480 — header's `cond 5` description to update
- loomwright/scripts/automate-helpers.sh:800-830 — condition 5 `checks_green` jq and `PARK: checks_not_green`
- loomwright/scripts/automate-next-step.sh:3336-3380 — `ns_gate`, `ns_after_validation`, `ns_validation_escalate` (where the head re-read and its refusal go)
- loomwright/scripts/automate-next-step.sh:3449-3470 — `ns_gate_eval`'s `tail -n 1` and PARK handling
- loomwright/scripts/automate-next-step.sh:938-949 — `ns_field_ok` closed `escalation_cause` set (not widened)
- loomwright/scripts/test-automate-helpers.d/06-gate-eval-tail.sh:1-30 — `e6_rollup` stub idiom for a new protected-branch case
- loomwright/skills/automate-loop/modes-and-merge-gate.md:40-50 — condition 5 "Required checks" bullet

## Parallelism Analysis

### Dependency Graph
```
Subtask 1 ──→ Subtask 2
```

### File Overlap Matrix

| Group A | Group B | Overlapping Files | Serialize? |
|---------|---------|-------------------|------------|
| Subtask 1 | Subtask 2 | none (2 requires 1's library) | YES (requires edge) |

### Batch Plan
- **Batch 1:** Subtask 1
- **Batch 2:** Subtask 2 (after Subtask 1)
- **Recommended workers:** 1
- **Estimated batches:** 2

## Skill References

| Subtask | Skills |
|---------|--------|
| 1 | `skills/review-heal/SKILL.md`, `skills/unit-testing/SKILL.md` |
| 2 | `skills/automate-loop/SKILL.md`, `skills/unit-testing/SKILL.md` |

## Risk Assessment

| Risk | Impact | Mitigation |
|------|--------|------------|
| Needs files outside Touches (Feasibility (Phase 2.5)) | MEDIUM | `## Scope widening`, `decision: pending-coordinator` — coordinator re-gates before the wave |
| A review-producing check that dies at startup (billing block / subscription cap) is now a red non-required check and blocks READY | HIGH | intended by the owner decision ("exceptions only through `ignore_checks`"); `ci-run-probe.sh` classifies a startup failure `untrusted_infra` ⇒ ESCALATED `non_required_check_failed <name>` (not a fix worker); the escalation detail names `ignore_checks` as the owner's lever; a test pins it |
| The confirm pass (`rh_confirm`) now waits on the whole rollup, including a slow e2e job, so `sub_floor_converged` READY takes longer | MEDIUM | still bounded by `check_wait_timeout` and `--call-max 540` (CONTINUE); never unbounded |
| Golden fixtures (`review-heal-golden`, `automate-golden`) shift if a fixture's rollup carries a non-required check, or if the GATE re-read needs a stub | MEDIUM | READY goldens must stay byte-identical (AC3); give the re-read a stub seam (`LOOMWRIGHT_GH_BIN` / a `NEXT_STEP_*_CMD`-style seam) rather than regenerating expectations blind; diff every regenerated golden |
| `PARK: checks_not_green — <name>` flows into `ns_claim release --reason` and `mp_reason` | LOW | precedent `PARK: token_ceiling — …` already carries a suffix; `13-merge-parked.sh` already matches by `startswith` |
| gate-eval's extra `ignored:` stdout lines read as the verdict by a caller | MEDIUM | emitted only when `ignore_checks` is non-empty, always before the verdict line; `ns_gate_eval` already takes `tail -n 1`; document in `modes-and-merge-gate.md` |
| Inventory drift: `test-loop-inventory.sh` / doc-currency may flag the SKILL.md edits | LOW | run both in `ci-local.sh --affected`; update inventory rows in the same change |

## Configuration
- **Workers:** 1
- **Mode:** sequential
- **Estimated batches:** 2
- **Base Branch:** main
- **Split reason:** context-bound

## Handoff
```
/supervisor job: .supervisor/jobs/pending/2026-12-09-ready-means-every-check-green.md
```

---

## Outcome
- **Status:** completed
- **PR:** https://github.com/vikashruhilgit/loomwright/pull/1130
- **Reconciled:** lifecycle move completed by reconcile-jobs.sh, not by the completion tail
- **Evidence:** automate engine supplied merge evidence for .supervisor/requirements/2026-12-05-093301-ready-means-every-check-at-the-head-is-green.md (https://github.com/vikashruhilgit/loomwright/pull/1130) — the engine verified the PR merged against the forge; this reconciler stayed offline
- **Caveat:** fields the completion tail would have recorded (files changed, heal decision and iterations, red-team advisory) are NOT recoverable after the fact and are deliberately omitted rather than invented.
