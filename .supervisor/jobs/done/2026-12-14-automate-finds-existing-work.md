# Supervisor Job: /automate finds existing work before writing a story

## Environment
- **Project:** loomwright-lanes/automate-2026-12-09-005520/L17 (lane clone of the loomwright marketplace repo)
- **CLAUDE.md:** ✓ Found (fresh)
- **Git:** clean (0 files), branch: main
- **GitHub CLI:** ✓ Authenticated
- **Blockers:** 0 | **Warnings:** 0
- **Source requirement:** .supervisor/requirements/2026-12-04-143405-automate-finds-existing-work-before-writing-a-story.md
- **Base commit:** ed93ee3d4b7149f6b6f1999aba9efe61cbdcf293

## Feasibility

| # | Check | Verdict | Detail |
|---|-------|---------|--------|
| 1 | Tech Stack Compatibility | GO | Bash 3.2-safe helper beside the other intake resolvers in `loomwright/scripts/automate-helpers.d/intake.sh`; markdown prose; no new dependency. |
| 2 | Dependency Availability | GO | Reuses `status_is_done` / `status_is_not_ready` / `status_unfenced` from `automate-helpers.d/status-stamp.sh` (the one reader of `## Status:` stamps). |
| 3 | Architecture Fit | GO | Intake is model-run prose (`automate-next-step.sh` says "intake is the model's"); a read-only `automate-helpers.sh` subcommand called from `skills/automate-loop/intake.md` §"Prompt source" is the existing pattern (`queue-confirm`). |
| 4 | Scope vs Supervisor Capability | CAUTION | 16 files (13 modify, 3 create) > the 12-file `context-bound` bound, so the brief splits into 2 subtasks. Most edits are one-row mirrors. |
| 5 | Hard Blockers | CAUTION | Several files the change must touch are outside the requirement's `## Touches` (test-part registry, helpers table, loop inventory, non-interactive seam test, evidence file) and the test part is renamed `23-intake-lookup.sh` (`21-` is taken). Recorded in `## Scope widening`. `commands/automate.md` has only ~628 tokens of budget headroom. |

**Overall Verdict:** CAUTION

## Task
**Goal:** Before `/automate "<prompt>"` runs `/product-owner`, a read-only script `automate-helpers.sh intake-lookup "<prompt>"` matches a ticket key in the prompt against existing requirements and job briefs, and intake reuses, asks (`AUT-EXISTING`) or stops instead of writing a duplicate story.

**Problem Statement:**
An owner who starts `/automate` with a ticket key or URL needs the engine to find work that already covers that ticket, because today prompt intake runs `/product-owner` on the text directly.
Currently nothing matches a prompt (or its ticket key) against `.supervisor/requirements/*.md` or `.supervisor/jobs/{pending,in-progress,done,failed}/*.md`; folder intake skips done files, prompt intake checks nothing. This causes a second `/automate` for the same ticket (seen on hub ENT-10442, 2026-12-04) to write a duplicate story and pay a full Launch Pad run again.
Success looks like: a repeated `/automate "PROJ-1 …"` prints a `reuse` (or `in_flight`) verdict and does not run `/product-owner`.

## Acceptance Criteria

**Lookup (a script, never a model)** — subtask 1
- [ ] AC1. Given a prompt-source `/automate "<text>"`, when intake starts (after `meta-entry` and `pick-guard`, before `/product-owner`), then the new read-only helper `automate-helpers.sh intake-lookup "<prompt>"` runs first and prints one line per match, then one verdict line. Output contract (exact): match lines `match: <kind> <state> <path>`; then ONE verdict line, one of `intake-lookup: no key`, `intake-lookup: none (ticket <KEY>)`, `intake-lookup: reuse <path> (ticket <KEY>)`, `intake-lookup: in_flight <path> (ticket <KEY>)`, `intake-lookup: done <path> (ticket <KEY>)`, `intake-lookup: ambiguous (ticket <KEY>)`, `intake-lookup: unreadable — <why> (ticket <KEY>)`. Exit 0 on every verdict; exit 1 (via `die`) on a missing prompt argument or more than one positional argument. It writes nothing anywhere. Paths are read relative to the cwd (the repo root the engine runs from): `.supervisor/requirements/` and `.supervisor/jobs/<state>/`.
- [ ] AC2. Given a prompt holding a ticket key (ERE `[A-Z][A-Z0-9]+-[0-9]+`, also inside a URL such as `…/browse/ENT-10442`), when `intake-lookup` runs, then it takes the FIRST (leftmost) key token in the prompt and matches it as a whole token against (a) the file NAME, case-insensitively (hub's PO stories carry `…-ent-10442-…` lower-case), and (b) the first `# ` heading line, case-sensitively, of `.supervisor/requirements/*.md` (PO stories and `auto-*`, never `_BACKLOG-*`) and of `.supervisor/jobs/{pending,in-progress,done,failed}/*.md`. Whole token = the key is not preceded by `[A-Za-z0-9]` and not followed by `[0-9]` (boundary ERE `(^|[^A-Za-z0-9])<KEY>($|[^0-9])`), so `ENT-104` never matches `ENT-10442`. Body text is never read for the key (false-reuse mitigation). A directory that does not exist contributes no matches (a fresh repo has no `jobs/done/`).
- [ ] AC3. Given a prompt with no ticket key, when `intake-lookup` runs, then it prints `intake-lookup: no key` and nothing else, and intake runs `/product-owner` exactly as today. No fuzzy text match.
- [ ] AC4. Each match line names the path, the kind (`requirement` | `job`), and the state read from the file: a requirement's stamp — `done` when `status_is_done` holds (covers `done_with_escalation` and suffixed stamps), `proposed`/`parked` when `status_is_not_ready` holds, else the first word of the LAST unfenced `## Status:` line (via `status_unfenced`), else `none`; a job's state is its folder (`pending` / `in-progress` / `done` / `failed`).

**Routing by what was found** — verdict computed by subtask 1, routed by intake prose in subtask 2
- [ ] AC5. Given no match, then the verdict is `none` and intake runs `/product-owner` as today (a requirement that does not exist is created with PO — the owner's rule).
- [ ] AC6. Given exactly one requirement that is not done with state `pending`, `ready` or `none`, and no live job, then the verdict is `reuse <path>` and intake queues that file as the single Queue item without running `/product-owner`; ONE `## Progress` line records `intake reused <path> (ticket <KEY>)`.
- [ ] AC7. Given exactly one job brief in `jobs/in-progress/` or `jobs/pending/` for the key (a live requirement beside it is listed, not counted against it), then the verdict is `in_flight <path>`, the engine does not start a new run and asks `AUT-EXISTING` with `Resume` · `Start new` · `Stop`. `Resume` prints the command that continues that work — `/automate --resume <run_id>` when `resume-glob` lists an incomplete run whose `## Current` or `## Queue` names that brief or its source requirement, else `/supervisor job: <path>` — and stops; `Start new` runs `/product-owner` as today; `Stop` writes nothing.
- [ ] AC8. Given the key's only matches are a requirement stamped `done` / `done_with_escalation` and/or a brief in `jobs/done/` (no live requirement, no live job), then the verdict is `done <path>` (the first such match in sorted order; every one is listed as a match line) and the engine asks `AUT-EXISTING` with `Start new` · `Stop`, the question saying the ticket looks finished and naming the file.
- [ ] AC9. Given more than one live match (two or more live requirements, two or more live jobs, or one live requirement whose state is not `pending`/`ready`/`none` — e.g. an unrecognised stamp, which fails toward asking), then the verdict is `ambiguous` and every match is listed. The engine asks `AUT-EXISTING` with `Use a listed match` · `Start new` · `Stop`; `Use a listed match` takes the match's number from the answer note (a requirement is reused as in AC6, a live job is resumed as in AC7). Nothing is reused silently.
- [ ] AC10. Given a `jobs/failed/` brief only (and/or requirements stamped `proposed` / `parked`, which are listed context like folder intake's not-ready skip), then the verdict is `none`, the failed brief is listed as a match line (context), and intake runs `/product-owner`.

**Fail closed and non-interactive**
- [ ] AC11. Given an unreadable requirements or jobs directory (exists but is not a directory, or not readable/listable), or a candidate `*.md` that is not readable, when `intake-lookup` runs, then the verdict is `unreadable — <why>` and intake asks `AUT-EXISTING` (`Start new` · `Stop`) before writing a story. It never reads that as `none`. Precedence of verdicts (pinned by tests): `unreadable` > (`ambiguous` from two or more live jobs) > `in_flight` > (`ambiguous` from live requirements) > `reuse` > `done` > `none`.
- [ ] AC12. Given `--non-interactive-fallback` (or the ask tool is absent), when the verdict is `in_flight`, `done`, `ambiguous` or `unreadable`, then nothing is asked, no run file is created, and the engine prints `automate: existing_work_non_interactive <verdict> <paths>` and stops. `reuse` and `none` proceed without asking.

**Catalog and mirrors** — subtask 2 (helper golden in subtask 1)
- [ ] AC13. Given the new human-only `AUT-EXISTING` question, when the PR lands, then `scripts/lane-policy.sh catalog` (the authority row, labels `Resume?|Use a listed match?|Start new|Stop`), `docs/LANE_GATES.md` (the generated table, regenerated with `lane-policy.sh catalog --markdown`), `docs/ARCHITECTURE_CONTRACTS.md` §"Question-gate inventory" (a row naming `existing_work_non_interactive` as its can't-ask behaviour), `skills/automate-loop/intake.md` and `commands/automate.md` name it in the same change; the `automate-helpers.sh --help` golden (`scripts/fixtures/automate-helpers-help/intake.golden`) is updated for `intake-lookup`; and `scripts/test-lane-policy.sh` asserts `AUT-EXISTING` is human-only (a `wave-set` with it is refused, `decide` answers `human`).
- [ ] AC14. Given Validation 3 (running system), then a committed evidence file `docs/evidence/automate-intake-lookup.md` contains, in a sandbox repo, the output of `/automate "PROJ-1 add a footer link"` run twice — the second run's `intake-lookup:` verdict line (`reuse` or `in_flight`) and the absence of a `/product-owner` run — under the column-0 line `Verdict: PASS for 2026-12-04-143405-automate-finds-existing-work-before-writing-a-story Validation 3` placed above that fenced output, and the PR body links to it. **Fallback when the sandbox run cannot happen:** still write the file, recording what was attempted and `not run: <reason>`, with NO `Verdict:` line anywhere in it — the `/automate` validation gate then reports Validation 3 `unrun` (fail closed, the owner's `AUT-WAIVE` decides); never write a PASS line for a run that did not happen. The same no-`Verdict:` rule holds when the run happened but the second run printed `none` (e.g. Product Owner's story dropped `PROJ-1` from its file name and first heading): record both runs' output and the first story's file name and heading, name the cause, and write no PASS line. Before the second run, check that the first run's story file name or first `# ` heading carries `PROJ-1` / `proj-1`.
- [ ] AC15. Given the finished change, when the repo gates run, then `bash scripts/check-token-budget.sh` passes with no change to `loomwright/docs/prompt-token-budgets.json`, `bash loomwright/scripts/check-gate-headers.sh` exits 0, and `bash scripts/ci-local.sh --affected` passes (requirement Validation 2; `check-version-bump.sh` passes with the fragment, the lane never bumps).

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

## Scope widening
Paths this brief writes that the requirement's `## Touches` does not list (Touches names `loomwright/scripts/test-automate-helpers.d/21-intake-lookup.sh`; this brief creates `23-intake-lookup.sh` instead because the `21-` prefix is already `21-closeout-settle` and `22-` is `22-required-reviews`):
- `loomwright/scripts/test-automate-helpers.d/23-intake-lookup.sh` — the test part (renamed from Touches' `21-intake-lookup.sh`).
- `loomwright/scripts/test-automate-helpers.sh` — a new part must be added to `TAH_PARTS`, `TAH_GROUPS` and get its `tah_run` source line, or the runner fails `test part not in TAH_PARTS`.
- `loomwright/skills/automate-loop/helpers.md` — the §1.5 subcommand table lists every `automate-helpers.sh` subcommand.
- `loomwright/docs/loop-inventory/automate-loop.md` — `test-loop-inventory.sh` requires a row per new `###` heading in `intake.md`, and its `## Counts`.
- `loomwright/scripts/test-non-interactive-gates-seam.sh` — its (g) leg holds each `/automate` can't-ask status on its surfaces; `existing_work_non_interactive` joins it.
- `docs/evidence/automate-intake-lookup.md` — named by the requirement's Validation 3 but not in Touches.
- accepted: LP-SCOPE 2026-12-14

## Touched-file invariants

> Grounded at base `ed93ee3d4b7149f6b6f1999aba9efe61cbdcf293`. Every worker re-checks the entries for the files in its lanes before hand-back.

- **`loomwright/scripts/automate-helpers.d/intake.sh`** — keep: it is a sourced family file whose `#:  ` lines are this family's `--help` segment: `# --help usage (the \`#:  \` lines): this family's segment of automate-helpers.sh --help`; keep every existing resolver byte-identical (`resolve_folder() {`, `queue_confirm() {`); errors go through `die` (`[ -d "$dir" ] || die "folder not found: $dir"`); sort with `env LC_ALL=C sort`. reuse: `is_done` / `is_not_ready` (dispatcher wrappers over `status-stamp.sh`'s `status_is_done` / `status_is_not_ready`) and `status_unfenced` for the last `## Status:` word — never a new `grep '^## Status: done'` (status-stamp.sh's header: `keeps the plain any-line answer`). mirror: the `#:  intake-lookup …` line must equal the new line in `fixtures/automate-helpers-help/intake.golden`. pinned by: `scripts/test-automate-helpers.d/03-intake.sh` (`resolve-folder: lists *.md not done`), `16-queue-gates.sh` (`QG_INTAKE=`), the help golden test in `test-automate-helpers.sh`. Bash 3.2 / BSD safe, `set -u` safe (no empty-array expansion).
- **`loomwright/scripts/automate-helpers.sh`** — keep: the dispatcher's case table (`    queue-confirm)   queue_confirm "$@" ;;`) and `_AH_HELP_SEGMENTS="config runfile intake …"` (the new line rides the existing `intake` segment, so the list does not change). reuse: add exactly one arm `intake-lookup)` beside `queue-confirm)`. pinned by: the `--help` golden check and `_ah_bundle` (the test suite runs the bundled file `$H`).
- **`loomwright/scripts/fixtures/automate-helpers-help/intake.golden`** — mirror: byte-equal to intake.sh's `#:  ` lines with the `#:` stripped, in file order.
- **`loomwright/scripts/test-automate-helpers.sh`** — keep: `TAH_PARTS` is the ONE part list in base order and the runner checks `part-source lines differ from TAH_PARTS`; each part sits in exactly one `TAH_GROUPS` group (`every part in exactly one group`); the source line form `tah_run <p> && . "$TAH_D/<p>.sh"`. Add `23-intake-lookup` at the END of `TAH_PARTS`, into group 4 (after `21-closeout-settle`), and its source line after `21-closeout-settle`'s. The new part's first lines follow the sibling idiom: `if [ "${BASH_SOURCE[0]}" = "$0" ]; then exec bash … 23-intake-lookup; fi`, then `echo "== …"`, fixtures in `mktemp -d`, assertions via `run_h` + `ok`/`no`.
- **`loomwright/scripts/lane-policy.sh`** — keep: THE GATE CATALOG is the one authority (`# THE GATE CATALOG — the ONE authority.`); no field contains a tab, a newline or (outside labels) a `|`; `?` marks an optional label; a human-only row never carries `!`. Add `_lp_row AUT-EXISTING human-only 'Resume?|Use a listed match?|Start new|Stop'` (single space after the 12-char code, like `_lp_row AUT-LEFTOVER human-only`) with a one-line purpose, placed after the `AUT-SOURCE` row. mirror: `Adding, removing or relabelling a row: regenerate loomwright/docs/LANE_GATES.md's table in the SAME change`. pinned by: `test-lane-policy.sh` (cat7) / (cat9) (`the embedded block is byte-identical to 'catalog --markdown'`) and `scripts/check-gate-headers.sh` G2–G5 (every catalog code needs a `header: "<code>"` ask site quoting all its labels).
- **`loomwright/scripts/test-lane-policy.sh`** — keep: `ok`/`no` helpers, the header's leg index (add an `(ex)` line beside `(aw)`). reuse: the `ws_refused` helper (`ws_refused "(ws4) a human-only code is refused"`) and `dec`/`q1` (`[ "$(dec "$(q1 AUT-QUEUE '["Process","Stop"]')")"`).
- **`loomwright/skills/automate-loop/intake.md`** — keep: `### Prompt source — \`/automate "X"\`` stays the heading and its body keeps `needs_owner` and `/product-owner "<prompt>" --non-interactive` (pinned by `test-non-interactive-gates-seam.sh` (e)); the AUT-QUEUE text `Ask it with \`header: "AUT-QUEUE"\`` (pinned by `test-lane-policy.sh` gh_mut g2) and the lane line `skipped AUT-QUEUE: lane backlog written by lane-create from the owner's --parallel command` (pinned by 16-queue-gates QG1d') stay byte-identical. The new ask site carries `header: "AUT-EXISTING"` and quotes every label as `` `Resume` ``, `` `Use a listed match` ``, `` `Start new` ``, `` `Stop` `` (check-gate-headers G3). Token budget: the `automate-loop` skill entry (5802 tokens headroom at base).
- **`loomwright/commands/automate.md`** — keep: the `"<prompt>"` parameter row still names `needs_owner` (pinned by `test-non-interactive-gates-seam.sh` (f)); add at most one sentence to that row. Token budget: `automate` 6284 / 6912 at base — stay under it, do not raise the budget.
- **`loomwright/docs/ARCHITECTURE_CONTRACTS.md`** — keep: §"Question-gate inventory" rows have five cells and the LAST cell never contains "undefined" (`test-non-interactive-gates-seam.sh` (g)); add one row beside `| Bare \`/automate\` "what do you want to automate?" |`.
- **`loomwright/docs/loop-inventory/automate-loop.md`** — keep: nine-cell rows, `AL-NNN` ids, `## Counts` equal to the rows; a new `###` heading in intake.md needs an `h:` row (`test-loop-inventory.sh` HEADING COVERAGE); `q:` anchors must stay substrings of a live line; every new GAP row also gets an `N. AL-NNN — <reason>` line in `## Gap list (ordered by risk)` and `- GAP:` in `## Counts` is updated (`GAP row missing from the … ## Gap list`).
- **`loomwright/skills/automate-loop/helpers.md`** — keep: every existing row byte-identical (50 `docs/loop-inventory/automate-loop.md` rows name this file and their `q:` anchors, e.g. the `queue-confirm` row, must stay substrings of a live line); add no `###` heading (or add its `h:` row). reuse: the row shape `| \`queue-confirm\` | §2 | … |` — one new `| \`intake-lookup\` | §2 | … |` row after it. pinned by: `scripts/test-loop-inventory.sh`.
- **`loomwright/scripts/test-non-interactive-gates-seam.sh`** — keep: `gate_has_status "(g) commands/automate.md bare row" "$AUTO_CMD" 'no_source_non_interactive'` form; add `existing_work_non_interactive` checks the same way.

## Closed enumerations touched

> Sibling grep at base `ed93ee3d`: `grep -rlF 'AUT-WAIVE' --exclude=CHANGELOG.md --exclude-dir=.supervisor --exclude-dir=.git .` → 33 files.

- **`AUT-EXISTING`** (sibling: `AUT-WAIVE`) — must be named in:
  - `loomwright/scripts/lane-policy.sh` — `_lp_catalog_rows` (`_lp_row AUT-WAIVE    human-only`) — extend.
  - `loomwright/docs/LANE_GATES.md` — generated catalog table between `<!-- lane-policy catalog: BEGIN` / `END` — extend (regenerate).
  - `loomwright/docs/ARCHITECTURE_CONTRACTS.md` — §"Question-gate inventory" (`| \`/automate\` READY-park validation waiver (\`AUT-WAIVE\`, human-only) |`) — extend.
  - `loomwright/scripts/test-lane-policy.sh` — per-gate human-only legs (`(aw)   AUT-WAIVE (the validation-unrun waiver) is human-only`) — extend with `(ex)`.
  - `loomwright/docs/loop-inventory/automate-loop.md` — rows per prose line — extend (rows for the new intake.md lines).
  - `loomwright/scripts/check-gate-headers.sh` — comment only; reads the catalog at run time — no change.
  - `loomwright/scripts/automate-next-step.sh`, `test-automate-next-step.sh`, `test-automate-next-step.d/*`, `fixtures/automate-golden/gate-validation-*`, `docs/result-schemas/automate-run.md`, `evals/coordinator-model/*` — the AUT-WAIVE hits are next-step-driver `ask` instructions; `AUT-EXISTING` is asked by the model at intake, before any run file exists, never by the driver — no change.
  - `loomwright/skills/automate-loop/{per-item-loop,modes-and-merge-gate,lanes}.md`, `loomwright/scripts/automate-lanes.d/readiness.sh`, `loomwright/docs/PITFALLS.md`, `docs/evidence/*` — gate-specific prose or history for the READY-park waiver — no change.
- **`existing_work_non_interactive`** (sibling: `no_source_non_interactive`; `grep -rnF 'no_source_non_interactive' --exclude=CHANGELOG.md --exclude-dir=.supervisor --exclude-dir=.git .` → 7 hits) — must be named in:
  - `loomwright/skills/automate-loop/intake.md` — the can't-ask branches of §2 — extend.
  - `loomwright/commands/automate.md` — the `"<prompt>"` row — extend.
  - `loomwright/docs/ARCHITECTURE_CONTRACTS.md` — the new inventory row's last cell — extend.
  - `loomwright/scripts/test-non-interactive-gates-seam.sh` — the (g) `gate_has_status` list — extend.
  - `loomwright/docs/loop-inventory/automate-loop.md` — AL-170 / AL-526 rows describe the bare-`/automate` stop — no change (new rows carry the new status).

- **`intake reused <path> (ticket <KEY>)`** — a new `## Progress` line (sibling: `skipped AUT-QUEUE`; `grep -rnF 'skipped AUT-QUEUE' loomwright/scripts` → the `/lanes` step classifier in `loomwright/scripts/automate-lanes.d/status-read.sh` (`run created|run-lock acquired|meta-entry|skipped AUT-QUEUE`) and `NS_RESERVED_PREFIXES` in `loomwright/scripts/automate-next-step.sh`):
  - `loomwright/scripts/automate-lanes.d/status-read.sh` — the step classifier reads lane run files only; a lane always runs its `lane-create` backlog source, never prompt intake, so the line never appears in a run file it reads — no change.
  - `loomwright/scripts/automate-next-step.sh` `NS_RESERVED_PREFIXES` — reserves prefixes some reader parses (R12 ties it to the reader prefixes); nothing parses `intake reused` (informational, written once by the model at run creation, before any driver step) — no change.

## Pin mutations

| Pin | Mutation (one line, applied to the code the pin protects) |
|-----|-------------------------------------------------------------|
| `loomwright/scripts/test-automate-helpers.d/23-intake-lookup.sh` — `_BACKLOG-*` is never matched | delete `_BACKLOG-*) continue ;;` in `loomwright/scripts/automate-helpers.d/intake.sh` |
| `loomwright/scripts/test-automate-helpers.d/23-intake-lookup.sh` — `ENT-104` does not match `ENT-10442` | flip `($|[^0-9])` → `($|[^-])` in `loomwright/scripts/automate-helpers.d/intake.sh` |
| `loomwright/scripts/test-automate-helpers.d/23-intake-lookup.sh` — `jobs/failed` alone gives `none` | count a `failed` job as live in the verdict computation of `intake_lookup` (e.g. add `failed` to the live job-state list) — must give `in_flight` and turn the case red |
| `loomwright/scripts/test-automate-helpers.d/23-intake-lookup.sh` — unreadable dir gives `unreadable` | remove the unreadable-directory check in `intake_lookup` so the loop finds nothing — must give `none` and turn the case red |
| `loomwright/scripts/test-automate-helpers.d/23-intake-lookup.sh` — two live requirements give `ambiguous` | make the live-requirement branch reuse the first match whatever the count — must give `reuse` and turn the case red |
| `loomwright/scripts/test-automate-helpers.d/23-intake-lookup.sh` — file-name match is case-insensitive | drop the case fold on the file-name comparison in `intake_lookup` — the lower-case `…-ent-10442-…md` fixture must stop matching |
| `loomwright/scripts/test-automate-helpers.d/23-intake-lookup.sh` — no key ⇒ exactly `intake-lookup: no key` | make the no-key branch fall through to the directory scan (print `none` instead) in `intake_lookup` |
| `loomwright/scripts/test-automate-helpers.d/23-intake-lookup.sh` — key extracted from a URL | anchor the key ERE at the start of the prompt (`^`) in `intake_lookup` — the URL prompt gives `no key` |
| `loomwright/scripts/test-automate-helpers.d/23-intake-lookup.sh` — heading match is case-sensitive (`# ent-10442` does not match) | apply the file-name case fold to the heading comparison too — the lower-case heading fixture matches |
| `loomwright/scripts/test-automate-helpers.d/23-intake-lookup.sh` — heading-only match | drop the first-heading read in `intake_lookup` — the heading-only fixture gives `none` |
| `loomwright/scripts/test-automate-helpers.d/23-intake-lookup.sh` — a key only in the body never matches | grep the whole file instead of its first `# ` heading — the body-only fixture matches |
| `loomwright/scripts/test-automate-helpers.d/23-intake-lookup.sh` — `reuse` | treat `ready` as not reusable (drop it from the reusable states) — the `ready` reuse fixture gives `ambiguous` |
| `loomwright/scripts/test-automate-helpers.d/23-intake-lookup.sh` — `in_flight` | drop `in-progress` from the live job folders — the in-progress fixture gives `none` |
| `loomwright/scripts/test-automate-helpers.d/23-intake-lookup.sh` — `done` | drop the `jobs/done` folder from the scan — the done-brief fixture gives `none` |
| `loomwright/scripts/test-automate-helpers.d/23-intake-lookup.sh` — two live jobs ⇒ `ambiguous` | make the live-job branch pick the first job whatever the count — gives `in_flight` |
| `loomwright/scripts/test-automate-helpers.d/23-intake-lookup.sh` — unrecognised stamp ⇒ `ambiguous` | add any stamp word to the reusable states — gives `reuse` |
| `loomwright/scripts/test-automate-helpers.d/23-intake-lookup.sh` — precedence: live job + live requirement ⇒ `in_flight` | evaluate the reuse branch before the in_flight branch — gives `reuse` |
| `loomwright/scripts/test-automate-helpers.d/23-intake-lookup.sh` — `proposed`/`parked` listed, verdict `none` | count `proposed`/`parked` requirements as live — gives `reuse` |
| `loomwright/scripts/test-automate-helpers.d/23-intake-lookup.sh` — usage error exit 1 | remove the argument-count `die` in `intake_lookup` — no argument exits 0 |
| `loomwright/scripts/test-automate-helpers.d/23-intake-lookup.sh` — read-only (fixture listing before = after) | add a `: > "$f.seen"` write per scanned file in `intake_lookup` — the listing differs |
| `loomwright/scripts/test-automate-helpers.sh` — help golden for `intake-lookup` | delete `#:  intake-lookup` in `loomwright/scripts/automate-helpers.d/intake.sh` |
| `loomwright/scripts/test-automate-helpers.d/23-intake-lookup.sh` — the dispatch arm runs | delete `intake-lookup)` in `loomwright/scripts/automate-helpers.sh` |
| `loomwright/scripts/test-lane-policy.sh` — (ex) AUT-EXISTING is human-only | flip `AUT-EXISTING human-only` → `AUT-EXISTING allowed` in `loomwright/scripts/lane-policy.sh` |
| `loomwright/scripts/test-non-interactive-gates-seam.sh` — (g) existing_work_non_interactive on commands/automate.md | delete `existing_work_non_interactive` in `loomwright/commands/automate.md` |
| `loomwright/scripts/test-non-interactive-gates-seam.sh` — (g) existing_work_non_interactive on intake.md | delete `existing_work_non_interactive` in `loomwright/skills/automate-loop/intake.md` |
| `loomwright/scripts/test-non-interactive-gates-seam.sh` — (g) existing_work_non_interactive on the inventory row | delete `existing_work_non_interactive` in `loomwright/docs/ARCHITECTURE_CONTRACTS.md` |
| `loomwright/scripts/test-lane-policy.sh` — (ex) `wave-set` refuses `AUT-EXISTING=Stop` | same mutation as the human-only row: flip `AUT-EXISTING human-only` → `AUT-EXISTING allowed` in `loomwright/scripts/lane-policy.sh` (wave-set then accepts it) |

## Subtask Structure

| # | Title | Acceptance Criteria Subset | Est. Files (modify/create) | Skills | Status |
|---|-------|---------------------------|---------------------------|--------|--------|
| 1 | `intake-lookup` helper, dispatch arm, help golden, test part | AC1–AC4, the verdict half of AC5–AC11, AC13's golden | 5 modify, 1 create | `skills/unit-testing/SKILL.md` | LAUNCHABLE |
| 2 | Intake routing prose, `AUT-EXISTING` gate and its mirrors, evidence | AC5–AC12 routing, AC13, AC14, AC15 | 8 modify, 2 create | `skills/automate-loop/SKILL.md` | BLOCKED (by #1) |

`helpers.md` (subtask 1) and the changelog fragment (subtask 2) are supporting work: counted in the files, not separate criteria.

### Subtask Contracts

```yaml
# Subtask 1 — intake-lookup helper (LAUNCHABLE)
provides:
  - {kind: "symbol", path: "loomwright/scripts/automate-helpers.d/intake.sh", name: "intake_lookup"}
  - {kind: "symbol", path: "loomwright/scripts/automate-helpers.sh", name: "intake-lookup)"}
  - {kind: "symbol", path: "loomwright/scripts/fixtures/automate-helpers-help/intake.golden", name: "intake-lookup"}
  - {kind: "file", path: "loomwright/scripts/test-automate-helpers.d/23-intake-lookup.sh"}
  - {kind: "symbol", path: "loomwright/scripts/test-automate-helpers.sh", name: "23-intake-lookup"}
  - {kind: "symbol", path: "loomwright/skills/automate-loop/helpers.md", name: "intake-lookup"}
requires: []
lanes:
  - "loomwright/scripts/automate-helpers.d/intake.sh"
  - "loomwright/scripts/automate-helpers.sh"
  - "loomwright/scripts/fixtures/automate-helpers-help/intake.golden"
  - "loomwright/scripts/test-automate-helpers.d/23-intake-lookup.sh"
  - "loomwright/scripts/test-automate-helpers.sh"
  - "loomwright/skills/automate-loop/helpers.md"
external_requires: []

# Subtask 2 — AUT-EXISTING gate, intake routing prose, mirrors, evidence (BLOCKED by #1)
provides:
  - {kind: "symbol", path: "loomwright/scripts/lane-policy.sh", name: "AUT-EXISTING"}
  - {kind: "symbol", path: "loomwright/docs/LANE_GATES.md", name: "AUT-EXISTING"}
  - {kind: "symbol", path: "loomwright/scripts/test-lane-policy.sh", name: "AUT-EXISTING"}
  - {kind: "symbol", path: "loomwright/skills/automate-loop/intake.md", name: "intake-lookup"}
  - {kind: "symbol", path: "loomwright/commands/automate.md", name: "existing_work_non_interactive"}
  - {kind: "symbol", path: "loomwright/docs/ARCHITECTURE_CONTRACTS.md", name: "existing_work_non_interactive"}
  - {kind: "symbol", path: "loomwright/scripts/test-non-interactive-gates-seam.sh", name: "existing_work_non_interactive"}
  - {kind: "symbol", path: "loomwright/docs/loop-inventory/automate-loop.md", name: "intake-lookup"}
  - {kind: "file", path: "changelog.d/automate-intake-lookup.md"}
  - {kind: "file", path: "docs/evidence/automate-intake-lookup.md"}
requires:
  - {from: "1", kind: "symbol", path: "loomwright/scripts/automate-helpers.d/intake.sh", name: "intake_lookup"}
  - {from: "1", kind: "symbol", path: "loomwright/scripts/automate-helpers.sh", name: "intake-lookup)"}
lanes:
  - "loomwright/scripts/lane-policy.sh"
  - "loomwright/scripts/test-lane-policy.sh"
  - "loomwright/docs/LANE_GATES.md"
  - "loomwright/skills/automate-loop/intake.md"
  - "loomwright/commands/automate.md"
  - "loomwright/docs/ARCHITECTURE_CONTRACTS.md"
  - "loomwright/docs/loop-inventory/automate-loop.md"
  - "loomwright/scripts/test-non-interactive-gates-seam.sh"
  - "changelog.d/automate-intake-lookup.md"
  - "docs/evidence/automate-intake-lookup.md"
external_requires:
  - "Validation 3 needs a sandbox git repo with the dev plugin loaded and a headless `claude -p` able to run `/automate` twice"
```

### Implementation notes

- **Subtask 1 test cases** (`23-intake-lookup.sh`, fixture tree in `mktemp -d`, run with `cd` into it): no key ⇒ exactly `intake-lookup: no key`; a key inside a URL (`https://x.atlassian.net/browse/ENT-10442`); whole-token (`ENT-104` prompt vs an `ENT-10442` file ⇒ `none`); lower-case file name `…-ent-10442-…md` matches; heading `# ENT-10442 …` matches while a heading `# ent-10442 …` does not; body-only mention never matches; each verdict `none`, `reuse`, `in_flight`, `done`, `ambiguous` (two live requirements; two live jobs; one requirement with an unrecognised stamp), `unreadable` (a `chmod 000` jobs dir — skip with a note when `id -u` is 0, since root reads it anyway); `_BACKLOG-*` never matched; `jobs/failed` alone ⇒ `none` with the failed brief listed; `proposed`/`parked` requirement ⇒ listed, `none`; precedence (live job + live requirement ⇒ `in_flight`); usage error (no argument ⇒ exit 1); read-only (the fixture tree's listing before = after).
- **Subtask 2 intake prose:** add the lookup as the FIRST bullet of `### Prompt source` (so the section still names `needs_owner`), then a new `### Existing work — \`intake-lookup\` (prompt source)` section right after `### Prompt source` carrying the verdict table, the `AUT-EXISTING` ask (header, the four quoted labels, which ones each verdict offers), the Resume command rule, the `intake reused <path> (ticket <KEY>)` Progress line, and the can't-ask `automate: existing_work_non_interactive <verdict> <paths>` stop. A bare `/automate` whose `AUT-SOURCE` answer becomes a prompt source runs the lookup too. Folder and backlog sources are unchanged (requirement non-goal).
- **Gate purpose text** (no `|`, no tab): names the verdicts that ask, which label each offers, and `cannot ask ⇒ existing_work_non_interactive, nothing written`. Regenerate `LANE_GATES.md`'s block with `bash loomwright/scripts/lane-policy.sh catalog --markdown`.
- **Changelog fragment:** `<!-- bump: minor -->`, headline + one-paragraph body (format: `changelog.d/README.md`). A lane never runs the bump.

## Context Pack

### Pack 1
- check: bash loomwright/scripts/test-automate-helpers.sh 23-intake-lookup 03-intake
- loomwright/scripts/automate-helpers.d/intake.sh:1-18 — the `#:` help lines and `resolve_folder`, the idiom to copy
- loomwright/scripts/automate-helpers.d/status-stamp.sh:22-50 — `status_unfenced`, `status_is_done`, `status_is_not_ready`
- loomwright/scripts/test-automate-helpers.sh:379-494 — `TAH_PARTS`, `TAH_GROUPS` and the `tah_run` source lines (the `21-closeout-settle` one is last)
- loomwright/scripts/test-automate-helpers.d/03-intake.sh:1-20 — part header and fixture idiom
- loomwright/scripts/fixtures/automate-helpers-help/intake.golden:1-3 — the golden to extend

### Pack 2
- check: bash scripts/check-token-budget.sh && bash loomwright/scripts/test-lane-policy.sh && bash loomwright/scripts/check-gate-headers.sh && bash loomwright/scripts/test-non-interactive-gates-seam.sh && bash loomwright/scripts/test-loop-inventory.sh
- loomwright/skills/automate-loop/intake.md:5-12 — `### Prompt source`, where the lookup bullet goes
- loomwright/scripts/lane-policy.sh:111-135 — the catalog header rules and the `AUT-SOURCE` row
- loomwright/docs/ARCHITECTURE_CONTRACTS.md:795-833 — the Question-gate inventory and the bare `/automate` row
- loomwright/commands/automate.md:51-52 — the `"<prompt>"` and bare rows
- loomwright/scripts/test-non-interactive-gates-seam.sh:278-292 — the (g) `/automate` status checks
- loomwright/docs/loop-inventory/automate-loop.md:186-192 — the intake.md rows

## Parallelism Analysis

### Dependency Graph
```
Subtask 1 ──→ Subtask 2
```

### File Overlap Matrix

| Group A | Group B | Overlapping Files | Serialize? |
|---------|---------|-------------------|------------|
| Subtask 1 | Subtask 2 | none | YES (requires edge: the prose quotes the helper's exact output lines, and Validation 3 runs the helper) |

### Batch Plan
- **Batch 1:** Subtask 1
- **Batch 2:** Subtask 2 (after Subtask 1)
- **Recommended workers:** 1
- **Estimated batches:** 2

## Skill References

| Subtask | Skills |
|---------|--------|
| 1 | `skills/unit-testing/SKILL.md`, `skills/automate-loop/SKILL.md` §1.5 helpers |
| 2 | `skills/automate-loop/SKILL.md`, `skills/plain-language/SKILL.md` (question wording) |

### File Impact Map

| Group | Files to Modify (lines at base) | Files to Create | Confidence |
|-------|----------------|-----------------|------------|
| helper | `loomwright/scripts/automate-helpers.d/intake.sh` (151) — home of `intake_lookup`, beside the other intake resolvers | `loomwright/scripts/test-automate-helpers.d/23-intake-lookup.sh` | HIGH |
| helper | `loomwright/scripts/automate-helpers.sh` (1512 — one case arm in the single dispatcher table) | — | HIGH |
| helper | `loomwright/scripts/fixtures/automate-helpers-help/intake.golden` (3) | — | HIGH |
| helper | `loomwright/scripts/test-automate-helpers.sh` (514 — the one part registry; three registry edits, no logic) | — | HIGH |
| helper | `loomwright/skills/automate-loop/helpers.md` (65) | — | HIGH |
| gate | `loomwright/scripts/lane-policy.sh` (485) | — | HIGH |
| gate | `loomwright/scripts/test-lane-policy.sh` (932 — the catalog's own test; one appended leg) | — | HIGH |
| gate | `loomwright/docs/LANE_GATES.md` (108) | — | HIGH |
| gate | `loomwright/docs/ARCHITECTURE_CONTRACTS.md` (1066 — the single Question-gate inventory table; one row) | — | HIGH |
| prose | `loomwright/skills/automate-loop/intake.md` (43) | — | HIGH |
| prose | `loomwright/commands/automate.md` (138) | — | HIGH |
| prose | `loomwright/docs/loop-inventory/automate-loop.md` (819 — the single inventory table; appended rows + counts) | — | MEDIUM |
| prose | `loomwright/scripts/test-non-interactive-gates-seam.sh` (442) | — | HIGH |
| release | — | `changelog.d/automate-intake-lookup.md` | HIGH |
| evidence | — | `docs/evidence/automate-intake-lookup.md` | MEDIUM |

> **Validator-owned surfaces:** `check-token-budget.sh` (intake.md is counted in the `automate-loop` skill budget, `automate.md` in the `automate` command budget), `check-gate-headers.sh` (every ask site in `skills/**/*.md`), `test-loop-inventory.sh` (every `###` heading of intake.md / automate.md), `check-doc-currency.sh` — all folded into the map above; no budget file change is planned.

## Risk Assessment

| Risk | Impact | Mitigation |
|------|--------|------------|
| Scope vs Supervisor Capability — 16 files exceed the single-worker bound (source: Feasibility (Phase 2.5)) | MEDIUM | Split into 2 subtasks (`context-bound`); most edits are single-row mirrors. |
| Files outside the requirement's Touches, and the test part renamed to `23-` (source: Feasibility (Phase 2.5)) | HIGH | Listed in `## Scope widening` with `decision: pending-coordinator` for the coordinator's re-gate. |
| `commands/automate.md` has ~628 tokens of budget headroom (source: Feasibility (Phase 2.5)) | MEDIUM | One sentence in the `"<prompt>"` row; detail lives in `intake.md` (5802 headroom in the `automate-loop` budget). Run `bash scripts/check-token-budget.sh`. |
| False reuse from a key in unrelated text | MEDIUM | Match only the file name and first `# ` heading, never body text; whole-token boundary; one leftmost key; tests pin each. |
| Mirror drift of the new gate across five surfaces (house rule) | MEDIUM | `test-lane-policy.sh` (cat7/cat9) and `check-gate-headers.sh` G2–G5 fail on drift; the closed-enumeration list above names every surface. |
| `chmod 000` unreadable fixture passes when the tests run as root | LOW | Skip that one case with a note when `id -u` is 0. |
| Validation 3 needs a real `/automate` run in a sandbox | MEDIUM | Run it headless (`claude -p` with the dev plugin) and commit the output; if it cannot be run, leave the step unrun for the validation gate rather than writing a PASS line. |
| The lookup only finds stories whose file name or first `# ` heading keeps the ticket key; nothing in `agents/product-owner.md` requires PO to keep it (assumed from one hub observation, source requirement §Assumptions) | MEDIUM | AC14 checks the first run's story for the key before the second run and records `none` with its cause rather than a PASS; a follow-up (out of this requirement's scope) can make PO carry the key. |
| A requirement with an unexpected stamp (e.g. `in_progress`) | LOW | Counts as live but not reusable ⇒ `ambiguous` (asks); never reused silently. |

## Configuration
- **Workers:** 1
- **Mode:** sequential
- **Estimated batches:** 2
- **Base Branch:** main
- **Split reason:** context-bound

## Handoff
```
/supervisor job: .supervisor/jobs/pending/2026-12-14-automate-finds-existing-work.md
```

## Outcome
- **Status:** completed_with_escalation
- **Completed:** 2026-12-14T16:40:00Z
- **PR:** https://github.com/vikashruhilgit/loomwright/pull/1195
- **Branch:** feature/automate-finds-existing-work
- **Files changed:** 17
- **Heal loop ran:** true
- **Heal decision:** ESCALATED
- **Heal iterations:** 1
- **Heal reason:** needs_human
- **Heal remaining issues:** 2
- **Red team advisory:** disabled
- **Until-mergeable dispatched:** false
- **Test guard:** armed
- **Summary:** Added the read-only `automate-helpers.sh intake-lookup` helper and routed prompt-source `/automate` intake through it (reuse / AUT-EXISTING ask / existing_work_non_interactive stop), with the gate's catalog and mirrors and live Validation 3 evidence. Phase 4.5 fixed one HIGH (unreadable parent dirs read as `none`, commit 888503f0) and escalated two spec-pinned findings for the owner: technical tokens (UTF-8, CVE-2024) taken as ticket keys (AC2), and `reuse` beating `done` for a done brief beside an unstamped requirement (AC6/AC11).

## Not verified
- **skills/automate-loop/intake.md routing of each verdict (reuse, AUT-EXISTING, existing_work_non_interactive)** — subtask 2 owns the prose; only the helper's output was checked here (subtask 1)
- **AUT-EXISTING ask and its routes (in_flight, done, ambiguous, unreadable) in a running session** — the sandbox runs reached only the none and reuse verdicts (subtask 2)
- **existing_work_non_interactive stop in a running session** — no headless run hit a verdict that asks; the wording is covered by the seam test (subtask 2)
