# Supervisor Job: gate-auto never auto-answers a merge, push or review gate, whatever catalog it is given

## Environment
- **Project:** ~/studio-work/loomwright-lanes/automate-2026-12-17-202218/L14
- **CLAUDE.md:** ✓ Found (fresh)
- **Git:** clean (0 files), branch: main
- **GitHub CLI:** ✓ Authenticated
- **Blockers:** 0 | **Warnings:** 0
- **Source requirement:** .supervisor/requirements/archive-approved/06-gate-auto-never-auto-answers-merge-push-or-review-gates.md
- **Base commit:** bccb232366ab8d603e21a1070516070583f896c1

## Feasibility

| # | Check | Verdict | Detail |
|---|-------|---------|--------|
| 1 | Tech Stack Compatibility | GO | Pure bash 3.2 + jq change in an existing script and its existing test file |
| 2 | Dependency Availability | GO | No new dependency; jq already required by `gate-auto.sh` |
| 3 | Architecture Fit | GO | Adds two triggers inside the existing `ga_decide` trigger chain and one refusal in `ga_record`; the catalog stays the one authority for which gates are `auto` |
| 4 | Scope vs Supervisor Capability | GO | 5 files, single worker, well under the context-bound threshold |
| 5 | Hard Blockers | GO | Probed on this base: `lane-policy.sh catalog`, `classify-risk.sh --paths` and `automate-helpers.sh progress-append` all run correctly from symlinks in a scratch dir (the last needs `automate-helpers.d` symlinked beside it) |

**Overall Verdict:** GO

## Task
**Goal:** Make `loomwright/scripts/gate-auto.sh` refuse, by a rule it holds itself, to auto-answer any merge / push / publish / PR / comment / review / Phase 4.5 gate (Part A, `never_auto`), derive `destructive` from the `!` label it would apply (Part B), and stop reading its three `LOOMWRIGHT_GATE_AUTO_*` environment seams (Part C, kept).

**Problem Statement:**
The owner, who lets `/automate`, `/autonomous` and Launch Pad apply a routine gate's answer without asking, needs `gate-auto.sh` to hold its own line on which gates may never be auto-answered, because today the catalog is the only thing standing between the `auto` tier and a merge gate.
Currently, `ga_decide`'s only tier check is the `not_auto` line (the row's policy must equal `auto`); `destructive` fires only when a caller passes `--destructive`, and no caller does; and the catalog, risk classifier and progress writer can each be substituted through `LOOMWRIGHT_GATE_AUTO_LANE_POLICY` / `_CLASSIFY_RISK` / `_HELPERS`. This causes a mistaken or substituted catalog row (e.g. `AN-RUBRIC auto 'merge-and-continue!|…'`) to print `answer merge-and-continue`.
Success looks like: every such row prints `ask never_auto`, a destructive `!` label prints `ask destructive` with no caller flag, the seams are ignored, and the four real `auto` rows still answer exactly as today.

All requirement claims were re-verified on base `bccb2323` (v18.34.0): the seams sit at the `GA_LANE_POLICY="${LOOMWRIGHT_GATE_AUTO_LANE_POLICY:-…}"` lines, the only tier check is the `_ga_ask not_auto` line, `--destructive` is passed by no caller (only `test-lane-policy.sh` (ga11) and its `ga_mut destructive`), the catalog (now 45 rows) still has exactly four `auto` rows (`AUT-RESUME`, `AUT-QUEUE`, `LP-SAVE`, `LP-SAVE-NOTE`), and the only seam users are (ga10f), (ga14d) and `ga_mut`. One assumption moved: `classify-risk.sh` now reads its sibling `automation-profile.sh` — but only under `--owner-policy`, which `gate-auto.sh` never passes, so the symlinked-classifier fixture is unaffected.

## Acceptance Criteria

All legs live in `loomwright/scripts/test-lane-policy.sh`, in group (ga) or a new sub-group (gx), run in the scratch checkout `$GR` like the existing (ga) legs, with no network and no `gh`. Fixtures: `ga-sub/` — a copied-script-dir holding a copy of `gate-auto.sh`, a symlink to the real `classify-risk.sh`, and a fake `lane-policy.sh` whose `catalog` prints the real catalog plus the 5-column rows the leg names (a named row replaces the real row with the same code); `stub-risk.sh` — prints `{"high_risk":false}`; `stub-helpers.sh` — touches a marker file and exits 0.

**Happy path**
- [ ] AC1. Given the real catalog and no `LOOMWRIGHT_GATE_AUTO_*` variable set (the test `unset`s all three beside its existing `unset LOOMWRIGHT_PHASE_DIR`), when (ga1)–(ga4) run, then they still print `answer Process`, `answer Continue`, `answer Save and exit` and `answer Save and exit`, and (cat5) passes unchanged.
- [ ] AC2. Given every row of the real `lane-policy.sh catalog` whose policy is `auto`, when `decide` runs on it with its exact labels (markers stripped), then none prints `ask never_auto` and none prints `ask destructive`. The leg iterates the catalog, so a future `auto` row the exclusion or the destructive words would catch fails CI. Test: new (gx1).

**Part A — `never_auto` (substituted catalog)**
- [ ] AC3. Given `ga-sub/` with these `auto` rows, and `decide <code>` run for each with that row's labels offered and `--max-severity NONE`, then every row prints `ask never_auto`: `AN-RUBRIC 'merge-and-continue!|stop-here'` (named, token, label); `SUP-GH-RETRY 'retry!|abort'` (named, token); `SUP-CHILDREN 'proceed anyway!|abort'` (named only); `SUP-PUSH 'Go!|Stop'` (token only); `P45-HEAL 'Apply!|Stop'` (token only); `AUT-XYZ 'Publish now!|Stop'` (label only); `AUT-ABC 'Post comment!|Skip'` (label only); `AUT-PRC 'Create PR!|Wait'` (label only). In the same catalog `AUT-QUEUE` still prints `answer Process` (control). Test: new (gx2a)–(gx2i).
- [ ] AC4. Given the real catalog, when `decide AN-RUBRIC` and `decide SUP-GH-RETRY` run with their exact labels, then each prints `ask never_auto`; `LP-NO-GO` and `AUT-SUMMARY` still print `ask not_auto`. Test: new (gx3a), (gx3b); existing (ga9), (ga9b) unchanged.
- [ ] AC5. Given a `ga-sub/` row `AUT-OK auto 'Approve!|Stop'` whose purpose column reads "merge the PR after review", when `decide AUT-OK` runs, then it prints `answer Approve` (the purpose column is never read). Test: new (gx4).
- [ ] AC6. Given `record <runfile> AN-RUBRIC merge-and-continue x`, then the run file is byte-for-byte unchanged, exit is 0 and stderr names the exclusion; `record <runfile> AUT-OK 'Push now' x` gives the same (label part); `record <runfile> AN-RUBRIC --escalated never_auto` appends exactly one `auto-escalated AN-RUBRIC: never_auto` line; `record <runfile> AUT-RESUME Continue "open PR 7 not high-risk"` appends exactly one `auto-answered` line (the reason is never read). Test: new (gx5a)–(gx5d).
- [ ] AC7. Mutation controls in `ga_mut` style, each gated on "the mutation landed and the copy passes `bash -n`": deleting the `ask never_auto` line makes AC3's `AN-RUBRIC` leg print `answer merge-and-continue`; emptying the named-code part makes AC3's `SUP-CHILDREN` leg print an `answer …`; emptying the code-token part makes `SUP-PUSH` print an `answer …`; emptying the label-word part makes `AUT-XYZ` print an `answer …`; removing the `record` refusal makes AC6's first leg append a line. Test: new (gx-m-neverauto), (gx-m-named), (gx-m-token), (gx-m-label), (gx-m-record).

**Part B — derived `destructive`**
- [ ] AC8. Given a `ga-sub/` row `AUT-DEL auto 'Delete all!|Keep'` and no `--destructive`, then `decide AUT-DEL` prints `ask destructive`; given `AUT-KEEP auto 'Keep!|Delete all'`, it prints `answer Keep` (only the `!` label is judged). Test: new (gx6a), (gx6b).
- [ ] AC9. Given the real catalog, (ga11) with `--destructive` still prints `ask destructive`; a mutation deleting only the derived check makes AC8's first leg print `answer Delete all`; the existing `ga_mut destructive` control still fires. Test: (ga11), new (gx-m-derived), existing (ga-m-destructive).

**Part C — seams ignored (kept)**
- [ ] AC10. Given `LOOMWRIGHT_GATE_AUTO_LANE_POLICY` pointing at a fake catalog in which `LP-NO-GO` is `auto` with `Override and continue!`, when `decide LP-NO-GO` runs with its exact labels against the real `gate-auto.sh`, then it prints `ask not_auto`. Test: new (gx7a).
- [ ] AC11. Given `LOOMWRIGHT_GATE_AUTO_CLASSIFY_RISK=stub-risk.sh`, when `decide LP-SAVE-NOTE … --max-severity LOW --risk-paths ga-agents.txt` runs, then it prints `ask high_risk` (the real classifier ran). Test: new (gx7b).
- [ ] AC12. Given `LOOMWRIGHT_GATE_AUTO_HELPERS=stub-helpers.sh`, when `record <runfile> AUT-QUEUE Process x` runs, then the stub's marker file does not exist and the run file gained exactly one `auto-answered AUT-QUEUE: Process — x` line. Test: new (gx7c).
- [ ] AC13. Given `grep -c 'LOOMWRIGHT_GATE_AUTO_' loomwright/scripts/gate-auto.sh`, then the count is `0`; (ga10f), (ga14d) and every `ga_mut` leg pass through the copied-script-dir fixture with no `LOOMWRIGHT_GATE_AUTO_*` variable set. Test: new (gx7d); migrated (ga10f), (ga14d), (ga-m-*).

**Error scenarios**
- [ ] AC14. Given a copied-script-dir whose `lane-policy.sh` prints nothing, then `decide` prints `ask catalog_unreadable`; given an excluded code that is not in the catalog (`SUP-PUSH` in the real catalog), it prints `ask unknown_code`. The exclusion never turns an error into an answer. Test: (ga14d) through the fixture, new (gx8).
- [ ] AC15. The can't-ask branches are unchanged and no caller file changes: `automate-next-step.sh`, `agents/launch-pad.md`, `skills/automate-loop/intake.md` and `commands/` stay outside the diff (each caller already treats any `ask <trigger>` as "ask the owner" — `ns_resume_auto`'s `"ask "?*) tr="${out#ask }"` arm passes the trigger through). Test: `git diff --name-only origin/main...HEAD` lists only the five Touches paths; existing (ga) legs stay green.

**Validation (must pass before merge)**
1. `bash loomwright/scripts/test-lane-policy.sh` passes, including (cat5), (ga1)–(ga16b), every new (gx) leg and every mutation control (AC7, AC9) reporting CONFIRMED.
2. `bash scripts/ci-local.sh --affected` passes (incl. `check-gate-headers.sh`, the `LANE_GATES.md` catalog-mirror check, `check-doc-currency.sh`, `test-citation-drift.sh`); run directly any suite it lists as not covered.
3. `bash scripts/check-version-bump.sh` passes with `changelog.d/gate-auto-never-auto.md`; the version files are changed only by `bash scripts/bump-version.sh`, never by hand.

### Implementation shape (prescribed — the Pin mutations below depend on these literals)
- `gate-auto.sh` holds four one-line lists, never read from the catalog:
  - `GA_NEVER_AUTO_CODES="SUP-CHILDREN SUP-GH-RETRY AN-RUBRIC AN-NO-RUBRIC AN-MERGE-VFY AN-PR-BASE AN-ESCALATED AUT-DISMISS AUT-WAIVE"`
  - `GA_NEVER_AUTO_TOKENS="MERGE MRG PUSH PUB PUBLISH PR GH REVIEW RVW COMMENT CMT RUBRIC HEAL P45 FINAL FINALIZE"`
  - `GA_NEVER_AUTO_WORDS="merge|merged|publish|push|pushed|pr|pull request|comment|review|re-review|heal|rubric"`
  - `GA_DESTRUCTIVE_WORDS="delete|discard|drop|remove|abandon|archive|clean up|cleanup|wipe|purge|reset|overwrite|force|kill|prune"`
- One helper `_ga_never_auto <code> <label>…` prints the part that matched (`named`, `token` or `label`) and returns 0, else returns 1. Code tokens: the code split on `-`. Labels and words are normalized the same way before a whole-word, case-insensitive match: trailing `?`/`!` and `(Recommended)` stripped, lowercased (`tr`), `-` turned to a space, spaces squeezed, padded with one space each side, then `case " $norm " in *" $word "*)`. bash 3.2-safe; no `${x,,}`.
- `ga_decide`: ONE line containing `_ga_ask never_auto`, placed after the `rowj` parse (after its `catalog_unreadable` line) and before the `_ga_ask not_auto` line, passing the row's `.labels` plus every `--offered` label; its stderr reason names the part. ONE line containing `_ga_ask destructive "! label` placed directly after the existing `_ga_ask destructive "--destructive"` line, judging only `.auto[0]` against `GA_DESTRUCTIVE_WORDS` with the same normalization.
- `ga_record`: ONE line containing `record: never_auto` in the non-`--escalated` branch, calling `_ga_never_auto "$code" "$label"` (code and label only — never `$reason` or `$item`), printing one stderr line and returning 0 with nothing written.
- Part C: `GA_LANE_POLICY="$GA_DIR/lane-policy.sh"`, `GA_CLASSIFY="$GA_DIR/classify-risk.sh"`, `GA_HELPERS="$GA_DIR/automate-helpers.sh"`; the header's two `Seams:` lines become one line stating that the three siblings always run from `GA_DIR` and no environment variable redirects them (the header must not name any `LOOMWRIGHT_GATE_AUTO_` variable, AC13).
- Tests: one fixture builder (e.g. `ga_dir <name> <sed-program|-> <lane-policy source>`) makes a copied-script-dir — a copy of `gate-auto.sh` (sed-mutated or not), `lane-policy.sh` (real symlink, fake, or empty), a `classify-risk.sh` symlink, and for `record` legs `automate-helpers.sh` + `automate-helpers.d` symlinks. `ga_mut`, (ga10f), (ga14d), `ga-sub/` and every (gx-m-*) leg use it; nothing sets a `LOOMWRIGHT_GATE_AUTO_*` variable except (gx7a)–(gx7c).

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
| gate-auto | `loomwright/scripts/gate-auto.sh` (280) — home of the exclusion lists, `_ga_never_auto`, the two new decide lines, the record refusal and the sibling-only paths (under threshold; the single authority for the `auto` tier's triggers) | — | HIGH |
| tests | `loomwright/scripts/test-lane-policy.sh` (1074) — appending (gx) legs and the fixture builder: (1074 — the requirement places every leg in this file beside the (ga) helpers `gaeq` / `ga_mut` it reuses, and Touches names no new test file; the builder replaces `ga_mut`'s inline copy logic rather than adding a second copy) | — | HIGH |
| docs | `loomwright/docs/LANE_GATES.md` (113) — §"The `auto` tier" trigger bullets + record paragraph; `loomwright/docs/ARCHITECTURE_CONTRACTS.md` (1072) — one edit inside the "Three tiers, and the `auto` tier" paragraph (1072 — that paragraph is the one restated trigger list; nothing new is added beyond the trigger name and a pointer) | — | HIGH |
| release | — | `changelog.d/gate-auto-never-auto.md` | HIGH |

> **Validator-owned surfaces:** `check-gate-headers.sh` and the `LANE_GATES.md` catalog-mirror check (cat) read `LANE_GATES.md`; the catalog table itself is NOT regenerated or edited (no row changes). `check-doc-currency.sh` and `test-citation-drift.sh` scan both docs: write no bare `file:N` citation.

## Touched-file invariants

> Grounded at base `bccb232366ab8d603e21a1070516070583f896c1`. Every worker re-checks the entries for the files in its lanes before hand-back.

- **`loomwright/scripts/gate-auto.sh`** — keep: no `set -e` (`set -uo pipefail   # NO \`set -e\``); every decide failure path prints one `ask <trigger>` via `_ga_ask` and returns 0 (usage returns 2); the check order `off` → error asks → `unknown_code` → (new `never_auto`) → `not_auto` → `label` → `destructive` → `severity` → `high_risk`; `record` is fail-SAFE (`return 0` on every path) and `--escalated off` writes nothing (`[ "$reason" = "off" ] && return 0`); the bash 3.2 empty-array idiom `"${offered[@]+"${offered[@]}"}"`; the `!`-label extraction `auto: ($l | map(select(endswith("!")) | sub("!$"; "")))`. reuse: `_ga_ask`, `_ga_oneline`, the `strip` jq def's `(Recommended)` stripping semantics. mirror: callers parse only `answer <label>` / `ask <trigger>` — `automate-next-step.sh` `"ask "?*) tr="${out#ask }"; tr="${tr%% *}"` takes the first word, so `ask never_auto` must stay a single word trigger with nothing else on stdout. fired by: `automate-next-step.sh` `ns_resume_auto` (`ga="$HERE/gate-auto.sh"`), Launch Pad Phase 6 action 3, `skills/automate-loop/intake.md` (AUT-QUEUE). pinned by: `loomwright/scripts/test-lane-policy.sh` (`GA="$SCRIPT_DIR/gate-auto.sh"`, the `ga_mut` sed programs `'/_ga_ask not_auto/d'`, `'/_ga_ask destructive/d'`, `'/_ga_ask label "offered labels/s/|| {.*}/|| :/'`, `'/_ga_runconfig_off "\$rf" &&/d'`, `'/_ga_ask off "lane.json/d'` — each must still match exactly one intended line and leave the copy `bash -n`-clean), and `test-automate-next-step.sh` (`auto_reason == "high_risk"` / `"off"` legs).
- **`loomwright/scripts/test-lane-policy.sh`** — keep: hermetic `ROOT="$(mktemp -d)"` + `trap 'rm -rf "$ROOT"` cleanup; `unset LOOMWRIGHT_PHASE_DIR` (add the three seam variables beside it); `ok` / `no` counters and the final `RESULT: $pass passed, $fail failed` line; every mutation control gated on landed + `bash -n` (`! cmp -s "$GA" "$m/gate-auto.sh" && bash -n`), reporting `CONFIRMED` / `REFUTED`; the jq-absent skip block. reuse: `gaeq`, `ga`, `new_repo`, `QO` / `RO` / `SF` / `SC` arrays, `$ROOT/ga-low.txt` / `ga-agents.txt`. pinned by: CI's `loomwright/scripts/test-*.sh` glob runs it; the header's `(ga)` group line is a restated trigger list (`source, not_auto, label, destructive, severity, high_risk`).
- **`loomwright/docs/LANE_GATES.md`** — keep: the catalog mirror table byte-identical to `lane-policy.sh catalog --markdown` (no row change); every gate code mentioned in prose stays a catalog code (`check-gate-headers.sh`). mirror: §"The `auto` tier" bullets list the same triggers in the same order as the `gate-auto.sh` header; point to `gate-auto.sh` for the codes/tokens/words, never restate them.
- **`loomwright/docs/ARCHITECTURE_CONTRACTS.md`** — keep: the "Three tiers, and the `auto` tier" paragraph's `**Every can't-ask branch below is unchanged:**` sentence and the §"Question-gate inventory" (G6 reads it); mirror the trigger list `` `off`, `not_auto`, `label`, `destructive`, `severity` `` with `never_auto` inserted before `not_auto`.

## Closed enumerations touched

> Sibling grep at base `bccb2323`: `grep -rnF 'not_auto' --exclude=CHANGELOG.md --exclude-dir=.git --exclude-dir=.supervisor .` → 11 hits in 4 files (+ 2 fixture copies of the source requirement).

- **`never_auto`** (sibling: `not_auto`) — must be named in:
  - `loomwright/scripts/gate-auto.sh` — the header trigger list (`not_auto    the code's catalog policy is not`) — extend (and the `destructive` header line gains the derived-label clause).
  - `loomwright/scripts/gate-auto.sh` — the `# not_auto — the tier check.` code — extend: the new check goes directly before it.
  - `loomwright/scripts/test-lane-policy.sh` — the header `(ga)` line (`source, not_auto, label, destructive, severity, high_risk`) — extend (and name the new (gx) sub-group).
  - `loomwright/docs/LANE_GATES.md` — §"The `auto` tier" bullet list (`` - `not_auto` — the code's catalog policy is not `auto` ``) — extend.
  - `loomwright/docs/ARCHITECTURE_CONTRACTS.md` — "Three tiers, and the `auto` tier" (`` `off`, `not_auto`, `label`, `destructive` ``) — extend.
  - `loomwright/scripts/test-lane-policy.sh` — legs (ga9), (ga9b), `ga_mut tier` — no change: they pin `not_auto` on non-excluded codes (LP-NO-GO, AUT-SUMMARY), which stay `not_auto`.
  - `loomwright/scripts/automate-next-step.sh` — `ns_resume_auto` — no change: an open `"ask "?*)` passthrough, not a closed list.
  - `loomwright/scripts/fixtures/refill-due-202218/…/06-gate-auto-…md`, `fixtures/append-files-live-case/q/02-gate-auto.md` — no change: fixture data copies of a requirement.

## Pin mutations

| Pin | Mutation (one line, applied to the code the pin protects) |
|-----|-------------------------------------------------------------|
| `loomwright/scripts/test-lane-policy.sh` — (gx1) real auto rows never excluded | flip `GA_NEVER_AUTO_TOKENS="` → `GA_NEVER_AUTO_TOKENS="SAVE ` in `loomwright/scripts/gate-auto.sh` |
| `loomwright/scripts/test-lane-policy.sh` — (gx2a) AN-RUBRIC, (gx2b) SUP-GH-RETRY, (gx3a), (gx3b) | delete `_ga_ask never_auto` in `loomwright/scripts/gate-auto.sh` |
| `loomwright/scripts/test-lane-policy.sh` — (gx2c) SUP-CHILDREN named only | flip `GA_NEVER_AUTO_CODES="` → `GA_NEVER_AUTO_CODES="" #"` in `loomwright/scripts/gate-auto.sh` |
| `loomwright/scripts/test-lane-policy.sh` — (gx2d) SUP-PUSH, (gx2e) P45-HEAL token only | flip `GA_NEVER_AUTO_TOKENS="` → `GA_NEVER_AUTO_TOKENS="" #"` in `loomwright/scripts/gate-auto.sh` |
| `loomwright/scripts/test-lane-policy.sh` — (gx2f) AUT-XYZ, (gx2g) AUT-ABC, (gx2h) AUT-PRC label only, (gx5b) | flip `GA_NEVER_AUTO_WORDS="` → `GA_NEVER_AUTO_WORDS="" #"` in `loomwright/scripts/gate-auto.sh` |
| `loomwright/scripts/test-lane-policy.sh` — (gx2i) AUT-QUEUE control | flip `GA_NEVER_AUTO_TOKENS="` → `GA_NEVER_AUTO_TOKENS="QUEUE ` in `loomwright/scripts/gate-auto.sh` |
| `loomwright/scripts/test-lane-policy.sh` — (gx4) purpose column never read | flip `GA_NEVER_AUTO_TOKENS="` → `GA_NEVER_AUTO_TOKENS="OK ` in `loomwright/scripts/gate-auto.sh` |
| `loomwright/scripts/test-lane-policy.sh` — (gx5a) record refusal | delete `record: never_auto` in `loomwright/scripts/gate-auto.sh` |
| `loomwright/scripts/test-lane-policy.sh` — (gx5c) escalated record unaffected | flip `[ "$label" = "--escalated" ]` → `[ "$label" = "--escalatedX" ]` in `loomwright/scripts/gate-auto.sh` |
| `loomwright/scripts/test-lane-policy.sh` — (gx5d) reason never read | flip `_ga_never_auto "$code" "$label"` → `_ga_never_auto "$code" "$label" "$reason"` in `loomwright/scripts/gate-auto.sh` |
| `loomwright/scripts/test-lane-policy.sh` — (gx6a) AUT-DEL derived destructive | delete `_ga_ask destructive "! label` in `loomwright/scripts/gate-auto.sh` |
| `loomwright/scripts/test-lane-policy.sh` — (gx6b) AUT-KEEP only the `!` label judged | flip `GA_DESTRUCTIVE_WORDS="` → `GA_DESTRUCTIVE_WORDS="keep|` in `loomwright/scripts/gate-auto.sh` |
| `loomwright/scripts/test-lane-policy.sh` — (gx7a), (gx7d) lane-policy seam ignored | flip `GA_LANE_POLICY="$GA_DIR/lane-policy.sh"` → `GA_LANE_POLICY="${LOOMWRIGHT_GATE_AUTO_LANE_POLICY:-$GA_DIR/lane-policy.sh}"` in `loomwright/scripts/gate-auto.sh` |
| `loomwright/scripts/test-lane-policy.sh` — (gx7b) classifier seam ignored | flip `GA_CLASSIFY="$GA_DIR/classify-risk.sh"` → `GA_CLASSIFY="${LOOMWRIGHT_GATE_AUTO_CLASSIFY_RISK:-$GA_DIR/classify-risk.sh}"` in `loomwright/scripts/gate-auto.sh` |
| `loomwright/scripts/test-lane-policy.sh` — (gx7c) helpers seam ignored | flip `GA_HELPERS="$GA_DIR/automate-helpers.sh"` → `GA_HELPERS="${LOOMWRIGHT_GATE_AUTO_HELPERS:-$GA_DIR/automate-helpers.sh}"` in `loomwright/scripts/gate-auto.sh` |
| `loomwright/scripts/test-lane-policy.sh` — (gx8) excluded code not in catalog stays an error | delete `_ga_ask unknown_code` in `loomwright/scripts/gate-auto.sh` |
| `loomwright/scripts/test-lane-policy.sh` — migrated (ga10f) | delete `_ga_ask label "$code has no single ! label` in `loomwright/scripts/gate-auto.sh` |
| `loomwright/scripts/test-lane-policy.sh` — migrated (ga14d) | delete `_ga_ask catalog_unreadable "lane-policy.sh catalog printed nothing` in `loomwright/scripts/gate-auto.sh` |

The (gx-m-*) and migrated (ga-m-*) legs are mutation controls themselves: each applies its own mutation in a copied-script-dir and is gated on landed + `bash -n`.

## Subtask Structure

| # | Title | Acceptance Criteria Subset | Est. Files (modify/create) | Skills | Status |
|---|-------|---------------------------|---------------------------|--------|--------|
| 1 | gate-auto `never_auto` + derived `destructive` + sibling-only paths, with (gx) legs, docs and fragment | all | 4 modify, 1 create | `skills/unit-testing/SKILL.md`, `skills/quality-checklist/SKILL.md` | LAUNCHABLE |

### Subtask Contracts

```yaml
# Subtask 1
provides:
  - {kind: "symbol", path: "loomwright/scripts/gate-auto.sh", name: "_ga_never_auto"}
  - {kind: "symbol", path: "loomwright/scripts/gate-auto.sh", name: "GA_NEVER_AUTO_CODES"}
  - {kind: "symbol", path: "loomwright/scripts/gate-auto.sh", name: "GA_DESTRUCTIVE_WORDS"}
  - {kind: "symbol", path: "loomwright/scripts/test-lane-policy.sh", name: "(gx1)"}
  - {kind: "symbol", path: "loomwright/docs/LANE_GATES.md", name: "never_auto"}
  - {kind: "symbol", path: "loomwright/docs/ARCHITECTURE_CONTRACTS.md", name: "never_auto"}
  - {kind: "file", path: "changelog.d/gate-auto-never-auto.md"}
requires: []
lanes:
  - "loomwright/scripts/gate-auto.sh"
  - "loomwright/scripts/test-lane-policy.sh"
  - "loomwright/docs/LANE_GATES.md"
  - "loomwright/docs/ARCHITECTURE_CONTRACTS.md"
  - "changelog.d/gate-auto-never-auto.md"
external_requires:
  - "jq (already required by gate-auto.sh)"
  - "bash 3.2 (macOS) and bash 5 (CI) both"
```

## Context Pack

### Pack 1
- check: bash loomwright/scripts/test-lane-policy.sh
- loomwright/scripts/gate-auto.sh:12-35 — header trigger list to extend (never_auto, derived destructive)
- loomwright/scripts/gate-auto.sh:63-74 — the Seams lines and the three `GA_*` path assignments (Part C)
- loomwright/scripts/gate-auto.sh:170-198 — catalog row parse, `not_auto`, `label`, `destructive` — where the two new decide lines go
- loomwright/scripts/gate-auto.sh:221-250 — `ga_record`: the `--escalated` branch and where the refusal goes
- loomwright/scripts/test-lane-policy.sh:45-53 — the (ga) header line and the `unset LOOMWRIGHT_PHASE_DIR` hermetic block
- loomwright/scripts/test-lane-policy.sh:902-919 — (ga) fixtures and the `ga` / `gaeq` helpers to reuse
- loomwright/scripts/test-lane-policy.sh:967-974 — (ga10f), a seam user to migrate
- loomwright/scripts/test-lane-policy.sh:1000-1002 — (ga14d), a seam user to migrate
- loomwright/scripts/test-lane-policy.sh:1041-1069 — `ga_mut` and its legs, to move onto the copied-script-dir fixture
- loomwright/docs/LANE_GATES.md:20-33 — §"The `auto` tier" bullets and record paragraph
- loomwright/docs/ARCHITECTURE_CONTRACTS.md:803 — "Three tiers, and the `auto` tier" paragraph's trigger list

## Parallelism Analysis

single-agent (no fan-out)

### Batch Plan
- **Recommended workers:** 1

## Skill References

| Subtask | Skills |
|---------|--------|
| 1 | `skills/unit-testing/SKILL.md`, `skills/quality-checklist/SKILL.md` |

## Risk Assessment

| Risk | Impact | Mitigation |
|------|--------|------------|
| The label vocabulary over-matches a future routine `auto` row (e.g. "Review later") | MEDIUM | AC2's (gx1) iterates the real catalog and fails CI the moment a real `auto` row is excluded, so the owner decides openly |
| The vocabulary under-matches a forged neutral row | LOW | The named-code part covers every real merge/review gate; Part C stops substitution through the environment |
| Restated trigger lists drift (four copies) | MEDIUM | All four (gate-auto.sh header, test header (ga) line, LANE_GATES.md, ARCHITECTURE_CONTRACTS.md) change in this PR; `LANE_GATES.md` points to `gate-auto.sh` for the lists instead of restating them |
| A new decide line collides with an existing `ga_mut` sed program (e.g. `/_ga_ask destructive/d` now deletes two lines; a line containing `not_auto` as a substring) | MEDIUM | `never_auto` does not contain `not_auto`; deleting both destructive lines still yields `answer Process` for AUT-QUEUE ⇒ CONFIRMED; keep each new check on ONE line so every sed delete leaves the copy `bash -n`-clean |
| A `record` mutation leg run from a copied dir silently prints instead of appending (no `automate-helpers.d` beside the copy) and reports a false REFUTED | MEDIUM | The fixture symlinks both `automate-helpers.sh` and `automate-helpers.d` (probed on base: append works that way) |
| bash 3.2: lowercase via `${x,,}` and empty-array expansion under `set -u` abort | MEDIUM | Use `tr '[:upper:]' '[:lower:]'` and the file's existing `${arr[@]+"${arr[@]}"}` idiom; test on macOS bash 3.2 (`ci-local.sh --affected`) and CI bash 5 |
| Normalization: `re-review` → `re review` and `pull request` are multi-word | LOW | Normalize words and labels identically (hyphen → space) and match padded `" $word "` |
| A bare `file:N` citation added to a doc or comment fails `test-citation-drift.sh` | LOW | Use descriptive anchors only |
| Test churn: (ga10f), (ga14d) and 9 `ga_mut` legs move to the fixture | LOW | One fixture builder replaces `ga_mut`'s inline copy; the same mutations, the same CONFIRMED gate |
| Lane in a `--parallel` wave: a hand bump would collide with the wave's one bump | MEDIUM | Carry only `changelog.d/gate-auto-never-auto.md` (`<!-- bump: patch -->`); release requirement is "`bash scripts/check-version-bump.sh` passes" |

## Configuration
- **Workers:** 1
- **Mode:** single-agent
- **Estimated batches:** 1
- **Base Branch:** main

## Handoff
```
/supervisor job: .supervisor/jobs/pending/2026-12-22-gate-auto-never-auto.md
```


## Outcome
- **Status:** completed
- **Completed:** 2026-12-22T13:06:13Z
- **PR:** https://github.com/vikashruhilgit/loomwright/pull/1280
- **Branch:** feature/gate-auto-never-auto
- **Files changed:** 5
- **Heal loop ran:** true
- **Heal decision:** PASS
- **Heal iterations:** 3
- **Red team advisory:** disabled
- **Until-mergeable dispatched:** false
- **Test guard:** armed
- **Summary:** gate-auto.sh now holds its own never_auto rule (named codes, code tokens, label words; any non-alphanumeric boundary, listed inflections, byte-wise under the C locale), checked before not_auto, plus a record refusal, a derived destructive check and sibling-only paths. Phase 4.5 ran 3 fix rounds (word boundaries + inflections; C-locale wrapping; a comment that tripped the pipefail lint) and the final-fix verification passed. One LOW (decide performance) dismissed below the fix floor.

## Not verified
- **automate-next-step.sh ns_resume_auto / Launch Pad Phase 6 / intake AUT-QUEUE callers receiving 'ask never_auto' end to end** — callers are outside the diff and lanes; no live /automate run exercised; their own suites pass (subtask 1)
