# Supervisor Job: A READY drain report without ready_sha is refused by name, and the gate parks it as ready_sha_missing, never head_sha_moved

## Environment
- **Project:** ~/orca/workspaces/ai-agent-manager/chromis
- **CLAUDE.md:** ✓ Found (fresh)
- **Git:** clean (0 files), branch: vikashruhilgit/fix-loomwright-issue-1006
- **GitHub CLI:** ✓ Authenticated
- **Blockers:** 0 | **Warnings:** 2 (orphaned/prunable worktrees in the main checkout; source requirement is gitignored, so its provenance is the metadata branch, not a commit)
- **Source requirement:** .supervisor/requirements/2026-11-28-120446-missing-ready-sha-must-not-park-head-sha-moved.md
- **Base commit:** 6f490005a2b0df3acec2c8e316fda7adf80bfb02

## Feasibility

| # | Check | Verdict | Detail |
|---|-------|---------|--------|
| 1 | Tech Stack Compatibility | GO | bash 3.2-compatible shell + jq, the stack both scripts already use |
| 2 | Dependency Availability | GO | no new dependency |
| 3 | Architecture Fit | GO | the driver already refuses malformed reports with `ns_die2 … — nothing written`; the gate already parks fail-closed with named reasons |
| 4 | Scope vs Supervisor Capability | CAUTION | 17 files, most one-line test-data or doc edits; split in two by `context-bound` (see Configuration) |
| 5 | Hard Blockers | CAUTION | needs files outside the requirement's Touches: `test-automate-next-step.d/13-merge-parked.sh` (`mp_ac24` asserts today's accept-without-line), `test-read-token-ledger.sh` (its `fp_step drain-result` sends a READY report with no `ready_sha`), and the `drain-owned-drain-started` golden case's `expected.md` + `steps` (the added `ready_sha` writes a `- ready_sha:` line) — asked once at Phase 6 (`LP-SCOPE`) |

**Overall Verdict:** CAUTION

## Task
**Goal:** A missing `ready_sha` is never reported as `head_sha_moved`: the driver refuses a READY DRAIN / drain report that lacks it (exit 2, naming the field, nothing written), and `gate-eval` condition 2 parks an absent/null/empty `ready_sha` as `PARK: ready_sha_missing`.

**Problem Statement:**
An owner (or coordinator session) running `/automate` needs a READY drain report without `ready_sha` to be refused or parked under its own name, because today it parks `head_sha_moved`.
Currently `ns_check_drain_report` checks `ready_sha` only when present; `ns_gate_eval` writes `"ready_sha": ""` into the ctx; and `gate_eval` condition 2 reads it with `J '.ready_sha'` (`// "__MISSING__"`, which leaves `""` as `""`), so the `""` ≠ live-head test prints `PARK: head_sha_moved` (reproduced on 1887fca with a stub `gh`; seen on PRs #995 and #1004, issue #1006). This sends the owner after a head move that never happened and stops `--auto-merge` from ever merging when the coordinator omits the field.
Success looks like: a READY report without `ready_sha` exits 2 naming the field; a gate ctx without it parks `ready_sha_missing`; a real mismatch still parks `head_sha_moved`.

## Acceptance Criteria
**Happy path:**
- [ ] AC1 — Given a READY DRAIN report carrying a hex `ready_sha` equal to the live head, when the tail runs to `gate-eval`, then condition 2 passes exactly as today (no new park).
- [ ] AC2 — Given a READY DRAIN report carrying a `ready_sha` that differs from the live head, when `gate-eval` runs, then it parks `head_sha_moved` as today.

**The defect:**
- [ ] AC3 — Given a READY DRAIN report (first drain or fix-now re-drain) with no `ready_sha`, when `--result` is sent, then the driver exits 2 with a message naming `ready_sha` (e.g. `--result: a READY DRAIN report must carry ready_sha (the PR head the drain ended READY on) — nothing written`), and the run file, `## Current`, `## Progress`, the sidecars and the review-heal sidecar are all byte-unchanged.
- [ ] AC4 — Given a READY legacy drain report (`drain_result: READY`) with no `ready_sha`, when `--result` is sent, then the same refusal applies (exit 2, names `ready_sha`, nothing written).
- [ ] AC5 — Given a gate ctx whose `ready_sha` is absent, `null` or `""`, and a live head that has not moved, when `gate-eval` runs, then it prints `PARK: ready_sha_missing`, never `PARK: head_sha_moved`, and never merges.

**Edge cases:**
- [ ] AC6 — Given an ESCALATED DRAIN report or a `no_terminal_block: true` report with no `ready_sha`, when `--result` is sent, then it is accepted as today (ESCALATED legacy drain reports likewise).
- [ ] AC7 — Given a malformed `ready_sha` (non-hex, wrong length), when `--result` is sent, then the existing `malformed ready_sha` refusal still fires (its message, not the new one).
- [ ] AC8 — Given the replay rule (a re-sent first report carrying `ready_sha` is a replay), when the refusal is added, then the replay tests (`leg_drain_replay`, R9) still pass.

**Contract docs + validation (requirement Scope 3–4, Validation 1–3):**
- [ ] AC9 — Given the contract docs, when the change lands, then `ready_sha` is documented as required on a READY DRAIN report and a READY drain report in `docs/result-schemas/automate-run.md` (both bullets, and the `- ready_sha:` row no longer says a READY report may omit it), `ready_sha_missing` is named as a gate PARK reason in `automate-helpers.sh`'s header reason list and condition-2 comment, `skills/automate-loop/modes-and-merge-gate.md` condition 2, `skills/automate-loop/helpers.md`'s `gate-eval` row, `skills/automate-loop/run-file.md`'s `- ready_sha:` line comment, and the loop-inventory row AL-417 (`docs/loop-inventory/automate-loop.md`); and the refusal message's wording matches the spawn `then` text's "the PR head the drain ended READY on".
- [ ] AC10 — Given `test-automate-helpers.sh` (part `05-gate-eval.sh`, run through the suite runner, never the part alone), when it runs, then a new case asserts `PARK: ready_sha_missing` (and zero merges) for absent, `null` and `""` `ready_sha` with an unchanged stub head, and that `head_sha_moved` still fires on a real mismatch; the case fails on base `6f49000`.
- [ ] AC11 — Given `test-automate-next-step.sh`, when it runs, then a new leg asserts exit 2 + a message naming `ready_sha` + byte-unchanged `.supervisor/` for a READY DRAIN report without `ready_sha` (first drain and fix-now re-drain) and for a READY legacy drain report without it, and acceptance for ESCALATED / `no_terminal_block` without it; every existing suite that sends a READY report (golden fixtures, `13-merge-parked.sh`, `test-read-token-ledger.sh`) is updated to carry `ready_sha` or to assert the refusal, and `bash scripts/ci-local.sh --affected` passes.

## Scope widening
- loomwright/scripts/fixtures/automate-golden/drain-owned-drain-started/expected.md
- loomwright/scripts/fixtures/automate-golden/drain-owned-drain-started/steps
- loomwright/scripts/test-automate-next-step.d/13-merge-parked.sh
- loomwright/scripts/test-read-token-ledger.sh
- accepted: LP-SCOPE 2026-11-28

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
| driver + gate | `loomwright/scripts/automate-next-step.sh` (4041 — appended inside `ns_check_drain_report` / `ns_check_report`, the single authority for DRAIN / drain report validation), `loomwright/scripts/automate-helpers.sh` (1282 — inside `gate_eval` condition 2, the single executor) | — | HIGH |
| tests | `loomwright/scripts/test-automate-helpers.d/05-gate-eval.sh` (514 — the gate-eval part the requirement's Validation 1 names; the new case sits beside the existing condition-2 cases), `loomwright/scripts/test-automate-next-step.d/03-run-drain.sh` (45 — home of the new leg function and its `ok`/`no` call), `loomwright/scripts/test-automate-next-step.sh` (2939 — only the existing `BAD_DRAIN` rows gain a valid `ready_sha` so each row still exercises its own field; no new code here), `loomwright/scripts/test-automate-next-step.d/13-merge-parked.sh` (417 — `mp_ac24` and its `mp_pin AC24` row retargeted), `loomwright/scripts/test-read-token-ledger.sh` (754 — the `fp_step drain-result` report gains `ready_sha`) | — | HIGH |
| golden fixtures | `loomwright/scripts/fixtures/automate-golden/drain-pinned-start-line-current-not-set/next-step.results` (12), `loomwright/scripts/fixtures/automate-golden/drain-owned-drain-started/next-step.results` (12), `loomwright/scripts/fixtures/automate-golden/drain-owned-drain-started/expected.md`, `loomwright/scripts/fixtures/automate-golden/drain-owned-drain-started/steps` | — | MEDIUM (expected.md/steps change only if the added `ready_sha` writes the `- ready_sha:` line — it will, per `drain-result`; `test-automate-golden.sh` replays `steps` against `expected.md`) |
| contract docs | `loomwright/docs/result-schemas/automate-run.md` (163), `loomwright/skills/automate-loop/modes-and-merge-gate.md` (59), `loomwright/skills/automate-loop/helpers.md` (62), `loomwright/skills/automate-loop/run-file.md` (84), `loomwright/docs/loop-inventory/automate-loop.md` (807 — one existing row, AL-417, edited in place) | `changelog.d/ready-sha-required.md` | HIGH |

> **Validator-owned surfaces:** `scripts/check-doc-currency.sh`, `scripts/check-token-budget.sh` (the `automate-loop` skill dir: measured 53670 of a 59037 budget — a few added words fit), `scripts/check-version-bump.sh` (the fragment), the loop-inventory checker (AL-417's `q:` quote must still match `modes-and-merge-gate.md` condition 2's bold heading — keep that heading byte-identical), `test-split-part-guards.sh` (every edited part keeps its first-command guard).

Not modified (checked): `test-automate-helpers.d/05-gate-eval-harness.sh` and `test-automate-helpers.sh` (the case uses `pass_ctx | jq …` like its siblings); `skills/automate-loop/resume.md` (its `ready_sha_missing` / `head_sha_moved` bullets are `--merge-parked`'s merge-guard reasons, still true for older run files; the merge-guard is a non-goal).

## Touched-file invariants

> Grounded at base `6f490005a2b0df3acec2c8e316fda7adf80bfb02`. Every worker re-checks the entries for the files in its lanes before hand-back.

- **`loomwright/scripts/automate-next-step.sh`** — keep: every refusal is `ns_die2 "--result: … — nothing written"` (exit 2 before any write); the new READY-needs-`ready_sha` check in `ns_check_drain_report` runs AFTER the existing field loop `for k in head_sha ready_sha; do v="$(rj "$r" "$k")"; [ -z "$v" ] || ns_sha_ok "$v" || ns_die2 "--result: malformed $k '$v' — nothing written"; done` so a malformed value still gets its own message (AC7), and only when the block's decision is READY — capture that decision in its own local (e.g. `dec`) right after the enum check, because `v` is reused by the later termination_reason / rounds / fix_cycles / sha loops; the `no_terminal_block` path (`if [ "$v" != true ]; then`) never reads a decision and stays accepted (AC6); in `ns_check_report` keep `[ "$k" = drain_result ] && continue` (the enum check stays the gate step's) and add the legacy check as its own line keyed on `drain_result` exactly `READY`. Keep the drain-result guard line byte-identical: `  if [ "$dec" = READY ] && [ -n "$rs" ]; then` (now defense in depth; pinned by `mp_pin AC6k`). reuse: `rj`, `ns_die2`, `ns_block_field REVIEW_HEAL_RESULT decision`. mirror: the refusal text reuses the spawn `then` text's `<the PR head the drain ended READY on>` (owned drain) — the re-drain spawn says `<the head it ended READY on>`. Replays: the `prev_drain_report_hash` replay branch runs before `ns_check_drain_report`, and `ns_same_report` already requires `ready_sha`/`escalation_sha`, so `leg_drain_replay` stays green (AC8). Update the comment `a READY report with no ready_sha writes no line (the entry then parks ready_sha_missing)` to say such a report is now refused at `--result`. pinned by: `test-automate-next-step.sh` (`BAD_DRAIN`, `leg_drain_replay`), `13-merge-parked.sh` `mp_pin` rows (literal lines of this file), the golden cases.
- **`loomwright/scripts/automate-helpers.sh`** — keep: fail-closed parks `echo "PARK: <reason>"; return 0`; condition order (the new check is the first statement of condition 2, before `if [ "$ready_sha" = "__MISSING__" ] || [ -z "$live_head" ] || [ "$ready_sha" != "$live_head" ]; then`); `head_sha_moved` still fires for a present `ready_sha` against a failed read (pinned: `gh pr view (headRefOid read) fails entirely ⇒ PARK: head_sha_moved`). reuse: condition 1b's explicit read `if has("termination_reason") and (.termination_reason != null) then .termination_reason else "__MISSING__" end` — NOT `J '.ready_sha'`, whose `J() { "$JQ" -r "$1 // \"__MISSING__\"" "$ctx"; }` keeps `""` (the bug's mechanism; project lesson: `//` coerces only null/false). Never substitute the live head (non-goal). The one-merge-executor invariant and the gate-owned key list are unchanged. Header: add `ready_sha_missing` with a "New reason added by …" sentence after `# Every PARK reason from the pre-self-resolving gate is preserved verbatim:`, and note it in the condition-2 ctx comment `"ready_sha": "<sha>",                         # cond 2 — the drain's claim, cross-checked`. pinned by: `05-gate-eval.sh`, golden `gate-eval-head-sha-moved-park` (a real mismatch — stays `head_sha_moved`).
- **`loomwright/scripts/test-automate-next-step.sh`** — keep: the `BAD_DRAIN='…'` string stays one report per line (R6's ok text counts rows with `grep -c . <<<"$BAD_DRAIN"`, and `leg_bad_drain_reports` reads it line by line expecting exit 2, empty stdout and an unchanged `snapshot`); only the seven rows named in Pin mutations (`fix_cycles`, `head_sha`, `started_at`, both `progress_notes` rows, `drain_note`, `pr`) gain `"ready_sha":"35b8303"`; the first five rows (bare `ready_sha`, the two-source, `no_terminal_block:false`, lowercase `ready`, no-block) and the bare drain-report row stay byte-identical. `leg_drain_replay`'s reports `a`/`b` already carry `ready_sha` — unchanged. No new leg code here (it goes in `03-run-drain.sh`). pinned by: `03-run-drain.sh` R6/R9 and the `09-mutants-tail.sh` legs that rerun them.
- **`loomwright/scripts/test-automate-next-step.d/03-run-drain.sh`, `13-merge-parked.sh`, `test-automate-helpers.d/05-gate-eval.sh`** — keep: each part's first command is its standalone guard (`if [ "${BASH_SOURCE[0]}" = "$0" ]; then exec`), checked by `test-split-part-guards.sh`; legs use `LEG_MSG=""` / `ok` / `no`; gate cases use `gate "$(pass_ctx | jq …)"` + `[ "$(merges)" -eq 0 ]`. `mp_pin <id> <leg> '<literal line in automate-next-step.sh>' '<mutant>' '<label>'` needs the literal to exist verbatim.
- **`loomwright/scripts/test-read-token-ledger.sh`** — keep: `fp_step drain-result` still writes the three `session_id … phase=` lines the leg asserts; only the report JSON gains `ready_sha`.
- **golden fixtures** — keep: `test-automate-next-step.sh` compares the run file to `expected.md` byte for byte after `norm` (ISO timestamps normalised); `test-automate-golden.sh` replays `steps` against the same `expected.md`, so an added `- ready_sha:` line goes in both (its position is where `ns_current_line "- ready_sha:" … "- owned_drain_started:|- pending_decisions:"` puts it — read from a real run, never guessed).

## Closed enumerations touched

> Sibling grep at base `6f49000`: `grep -rnF 'head_sha_moved' --exclude=CHANGELOG.md --exclude-dir=.supervisor --exclude-dir=.git .` → 25 hits in 12 files.

- **`ready_sha_missing`** as a `gate-eval` PARK reason (sibling: `head_sha_moved`) — must be named in:
  - `loomwright/scripts/automate-helpers.sh` — the header PARK-reason list `# ctx_unreadable, drain_not_ready, sub_floor_not_merge_eligible, head_sha_moved,` and condition 2 — extend.
  - `loomwright/skills/automate-loop/modes-and-merge-gate.md` — condition 2 `**Head SHA still == the \`READY\` SHA AND base == \`main\`.**` — extend (the bold heading kept verbatim).
  - `loomwright/skills/automate-loop/helpers.md` — the `gate-eval` row — extend (one clause).
  - `loomwright/docs/loop-inventory/automate-loop.md` — AL-417 `condition 2: live head moved or base not main` — extend; AL-624 — cause clause reworded only (a new run can no longer produce a READY report with no `ready_sha`); AL-615/625 — no change: merge-guard rows (non-goal).
  - `loomwright/docs/result-schemas/automate-run.md` — line with `--merge-parked` (merge-guard's reasons) — no change; the DRAIN report / Drain report bullets and the `- ready_sha:` row — extend (required on READY).
  - `loomwright/scripts/automate-next-step.sh` — merge-guard header + `ns_mp_due head_sha_moved` — no change: merge-guard already names `ready_sha_missing`; it maps any gate `PARK: <reason>` generically (`st_set mp_reason "${gl#PARK: }"`), so no case arm needs the new value.
  - `loomwright/skills/automate-loop/resume.md`, `loomwright/docs/rationale/automate-loop.md`, `docs/evidence/*.md`, `13-merge-parked.sh` AC4/AC7, golden `gate-eval-head-sha-moved-park` — no change: merge-guard or historical evidence, not gate-reason lists.
  - `loomwright/scripts/test-automate-helpers.d/05-gate-eval.sh` — the condition-2 cases — extend with the new case.

## Pin mutations

| Pin | Mutation (one line, applied to the code the pin protects) |
|-----|-------------------------------------------------------------|
| `loomwright/scripts/test-automate-helpers.d/05-gate-eval.sh` — new `ready_sha_missing` case (absent / null / `""`) | delete `PARK: ready_sha_missing` in `loomwright/scripts/automate-helpers.sh` |
| `loomwright/scripts/test-automate-next-step.d/03-run-drain.sh` — new leg (READY DRAIN report without `ready_sha` ⇒ exit 2 naming it) | delete `a READY DRAIN report must carry ready_sha` in `loomwright/scripts/automate-next-step.sh` |
| `loomwright/scripts/test-automate-next-step.d/03-run-drain.sh` — new leg's legacy-report half (`drain_result: READY` without `ready_sha`) | delete `a READY drain report must carry ready_sha` in `loomwright/scripts/automate-next-step.sh` (the legacy line in `ns_check_report`; the two messages differ in `DRAIN`/`drain` so each is its own pin) |
| `loomwright/scripts/test-automate-next-step.d/13-merge-parked.sh` — `mp_pin AC24` retargeted to the new refusal (`mp_ac24` now asserts exit 2 and no `- ready_sha:` line for a READY re-drain report without `ready_sha`) | delete `a READY DRAIN report must carry ready_sha` in `loomwright/scripts/automate-next-step.sh` |
| `loomwright/scripts/test-automate-next-step.sh` — `BAD_DRAIN` rows for `head_sha`, `started_at`, both `progress_notes` rows, `drain_note`, `pr`, `fix_cycles` (each now carries a valid `ready_sha`, so its exit 2 comes from its own field) | flip `[ -z "$v" ] || ns_sha_ok "$v" || ns_die2 "--result: malformed $k` → `true || ns_sha_ok "$v" || ns_die2 "--result: malformed $k` in `loomwright/scripts/automate-next-step.sh` (turns the `head_sha` row red) |
| `loomwright/scripts/test-automate-next-step.sh` — `BAD_DRAIN` `drain_note` row (`"drain_note":"two\nlines"`, now with a valid `ready_sha`) | flip `  ns_check_one_line "$r" drain_note session_id` → `  true` in `loomwright/scripts/automate-next-step.sh` (the drain_note check runs after the new refusal, so this row turns red only if the refusal does not mask it) |

### Worker task notes (owner, Launch Pad Phase 6, 2026-11-28)
- Subtask 1: prove the `drain_note` row of `BAD_DRAIN` fails on its own field — apply the second `drain_note` pin-mutation row above in a scratch copy and confirm R6 turns red.
- Subtask 1: before hand-back, re-read `ns_same_report` in `loomwright/scripts/automate-next-step.sh` and confirm it still requires `ready_sha`/`escalation_sha` (`[ -n "$(rj "$1" ready_sha)$(rj "$1" escalation_sha)" ]`), so the replay legs (AC8) hold.

## Subtask Structure

| # | Title | Acceptance Criteria Subset | Est. Files (modify/create) | Skills | Status |
|---|-------|---------------------------|---------------------------|--------|--------|
| 1 | Driver refusal + gate `ready_sha_missing` park + tests and fixtures | AC1–AC8, AC10, AC11 | 11 modify, 0 create | `skills/unit-testing/SKILL.md` | LAUNCHABLE |
| 2 | Contract docs + changelog fragment | AC9 | 5 modify, 1 create | — | LAUNCHABLE |

### Subtask Contracts

```yaml
# Subtask 1
provides:
  - {kind: "symbol", path: "loomwright/scripts/automate-helpers.sh", name: "PARK: ready_sha_missing"}
  - {kind: "symbol", path: "loomwright/scripts/automate-next-step.sh", name: "a READY DRAIN report must carry ready_sha"}
  - {kind: "symbol", path: "loomwright/scripts/automate-next-step.sh", name: "a READY drain report must carry ready_sha"}
  - {kind: "symbol", path: "loomwright/scripts/test-automate-helpers.d/05-gate-eval.sh", name: "ready_sha_missing"}
  - {kind: "symbol", path: "loomwright/scripts/test-automate-next-step.d/03-run-drain.sh", name: "ready_sha"}
requires: []
lanes:
  - "loomwright/scripts/automate-next-step.sh"
  - "loomwright/scripts/automate-helpers.sh"
  - "loomwright/scripts/test-automate-helpers.d/05-gate-eval.sh"
  - "loomwright/scripts/test-automate-next-step.sh"
  - "loomwright/scripts/test-automate-next-step.d/03-run-drain.sh"
  - "loomwright/scripts/test-automate-next-step.d/13-merge-parked.sh"
  - "loomwright/scripts/test-read-token-ledger.sh"
  - "loomwright/scripts/fixtures/automate-golden/drain-pinned-start-line-current-not-set/next-step.results"
  - "loomwright/scripts/fixtures/automate-golden/drain-pinned-start-line-current-not-set/expected.md"
  - "loomwright/scripts/fixtures/automate-golden/drain-pinned-start-line-current-not-set/steps"
  - "loomwright/scripts/fixtures/automate-golden/drain-pinned-start-line-current-not-set/expected.out"
  - "loomwright/scripts/fixtures/automate-golden/drain-owned-drain-started/next-step.results"
  - "loomwright/scripts/fixtures/automate-golden/drain-owned-drain-started/expected.md"
  - "loomwright/scripts/fixtures/automate-golden/drain-owned-drain-started/steps"
external_requires: []

# Subtask 2
provides:
  - {kind: "symbol", path: "loomwright/skills/automate-loop/modes-and-merge-gate.md", name: "ready_sha_missing"}
  - {kind: "symbol", path: "loomwright/skills/automate-loop/helpers.md", name: "ready_sha_missing"}
  - {kind: "symbol", path: "loomwright/docs/result-schemas/automate-run.md", name: "a READY report must carry"}
  - {kind: "symbol", path: "loomwright/docs/loop-inventory/automate-loop.md", name: "live head moved, ready_sha missing, or base not main"}
  - {kind: "file", path: "changelog.d/ready-sha-required.md"}
requires: []
lanes:
  - "loomwright/docs/result-schemas/automate-run.md"
  - "loomwright/skills/automate-loop/modes-and-merge-gate.md"
  - "loomwright/skills/automate-loop/helpers.md"
  - "loomwright/skills/automate-loop/run-file.md"
  - "loomwright/docs/loop-inventory/automate-loop.md"
  - "changelog.d/ready-sha-required.md"
external_requires: []
```

Subtask 2's doc wording states the behaviour this brief fixes (the refusal message in AC3, the park reason in AC5) and does not wait on Subtask 1's code; the `automate-run.md` DRAIN-report bullet must use the phrase `a READY report must carry` `ready_sha`, and AL-417's condition cell must read `condition 2: live head moved, ready_sha missing, or base not main`, so their provides entries resolve (both phrases have 0 hits at base). AL-624's cause clause `or a READY report with no \`ready_sha\`` is reworded to `or a READY report with no \`ready_sha\` from before it was required` (the row itself stays a merge-guard row). The fragment is a lane fragment: `<!-- bump: patch -->`, headline + prose body, no version files edited (`changelog.d/README.md`).

## Parallelism Analysis

### Dependency Graph
```
Subtask 1 (independent)
Subtask 2 (independent)
```

### File Overlap Matrix

| Group A | Group B | Overlapping Files | Serialize? |
|---------|---------|-------------------|------------|
| Subtask 1 | Subtask 2 | none | NO |

### Batch Plan
- **Batch 1:** Subtask 1, Subtask 2 (parallel)
- **Recommended workers:** 2
- **Estimated batches:** 1

## Skill References

| Subtask | Skills |
|---------|--------|
| 1 | `skills/unit-testing/SKILL.md` |
| 2 | — |

## Risk Assessment

| Risk | Impact | Mitigation |
|------|--------|------------|
| Feasibility (Phase 2.5): needs files outside Touches (`13-merge-parked.sh`, `test-read-token-ledger.sh`, the `drain-owned-drain-started` golden `expected.md` + `steps`) | MEDIUM | asked once at Phase 6 (`LP-SCOPE`); each is a test-data/assertion update forced by the behaviour change, listed in the File Impact Map |
| Feasibility (Phase 2.5): 17 changed files across two parallel workers; Subtask 2's docs describe behaviour Subtask 1 implements | MEDIUM | AC3/AC5 fix the exact refusal message and park reason, AC9 names every doc surface, and the two subtasks' lanes are disjoint |
| A coordinator that omits `ready_sha` now stalls at the drain report instead of parking wrong | MEDIUM | the refusal names the field and the same wording the spawn `then` text uses, so the coordinator can fix and re-send; nothing is written, so a re-send is clean |
| The new refusal masks other `BAD_DRAIN` rows (they all exit 2 for the missing `ready_sha` first, so deleting another field's check would stay green) | MEDIUM | place the check after every existing field check AND give each non-`ready_sha` row a valid `ready_sha`; the last Pin-mutation row proves it |
| `mp_pin AC24`'s literal (`  if [ "$dec" = READY ] && [ -n "$rs" ]; then`) becomes unreachable through `mp_ac24` once the report is refused earlier | MEDIUM | retarget AC24 to the new refusal; keep that guard line byte-identical (still pinned by AC6k) |
| A byte-identical re-send of a READY legacy report with no `ready_sha` at the terminal-instruction replay branch now exits 2 instead of re-printing (`ns_check_report` runs before that replay check) | LOW | acceptable — such a report is now invalid; a replay of a valid report (with `ready_sha`) still re-prints (AC8) |
| Doc mirrors drift (house rule: restated lists updated in the same change) | MEDIUM | AC9 names every surface; the closed-enumeration table gives each hit a row |
| Token budget for the `automate-loop` skill dir | LOW | measured 53670 / budget 59037; additions are a few clauses |
| jq `//` falsy coercion reintroduced in the new gate read | MEDIUM | reuse condition 1b's explicit `has()` / `!= null` read and test `""` explicitly (AC5) |

## Configuration
- **Workers:** 2
- **Mode:** parallel
- **Estimated batches:** 1
- **Base Branch:** main
- **Split reason:** context-bound

## Handoff
```
/supervisor job: .supervisor/jobs/pending/2026-11-28-ready-sha-missing-not-head-sha-moved.md
```


## Outcome
- **Status:** completed
- **Completed:** 2026-11-28T16:19:52Z
- **PR:** https://github.com/vikashruhilgit/loomwright/pull/1009
- **Branch:** feature/ready-sha-missing-not-head-sha-moved
- **Files changed:** 18
- **Heal loop ran:** true
- **Heal decision:** PASS
- **Heal iterations:** 0
- **Red team advisory:** disabled
- **Until-mergeable dispatched:** false
- **Test guard:** unknown (no_driver_handover)
- **Summary:** Driver refuses a READY DRAIN / legacy drain report without ready_sha (exit 2, names the field, nothing written); gate-eval condition 2 parks absent/null/"" ready_sha as ready_sha_missing; contract docs, tests, golden fixtures and a patch changelog fragment updated. Phase 4.5 integrated review PASS first round (2 LOW dismissed); all 6 pin mutations held (1 by script, 5 by reviewer fallback); ci-local --affected PASS; ground truth 2/2. Driver acquire failed in this linked worktree (git checkout main) — Phases 1–4 ran from the legacy prose.

## Not verified
- **live /automate coordinator run** — not exercised end to end (subtask 1)
- **gate-eval cond 2 against real gh pr view** — stub only (subtask 1)
- **Subtask 1 refusal strings not seen from sibling worktree** — subtask 2 quoted the legacy message with an ellipsis; integrated review confirmed the prefix matches the code (subtask 2)
