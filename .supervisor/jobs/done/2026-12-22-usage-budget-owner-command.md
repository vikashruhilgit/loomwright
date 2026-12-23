# Supervisor Job: The usage budget answers from an owner-set command (`LOOMWRIGHT_BUDGET_CMD`), not a vendor's checkout

## Environment
- **Project:** ~/studio-work/loomwright-lanes/automate-2026-12-17-202218/L15
- **CLAUDE.md:** ✓ Found (fresh)
- **Git:** clean (0 files), branch: main
- **GitHub CLI:** ✓ Authenticated
- **Blockers:** 0 | **Warnings:** 0
- **Source requirement:** .supervisor/requirements/generic-claim-budget/2026-12-04-082908-the-usage-budget-answers-from-an-owner-set-command.md
- **Base commit:** 85ae3ca0c016499f88995125f3d08445f863fbdc

## Feasibility

| # | Check | Verdict | Detail |
|---|-------|---------|--------|
| 1 | Tech Stack Compatibility | GO | bash 3.2 + BSD userland + jq, the stack every `loomwright/scripts/*.sh` already uses |
| 2 | Dependency Availability | GO | no new dependency: the watchdog is core's `scripts/run-watched-lib.sh` (already sourced by `orca-lib.sh` and `pr-claim.sh`); jq already required |
| 3 | Architecture Fit | GO | the move matches the PR-claim precedent (`scripts/adapters/pr-claim.sh` is a one-line exec of core `scripts/pr-claim.sh`) and the core/adapter rule in `docs/ARCHITECTURE_CONTRACTS.md` §"Portability" |
| 4 | Scope vs Supervisor Capability | CAUTION | ~24 files (incl. 4 deletions) — over the context-bound threshold, so a 2-subtask sequential split (`context-bound`) |
| 5 | Hard Blockers | CAUTION | needs files outside the requirement's Touches (six consumer test suites build their stub budget source from the old `seams` `env_checkout`/`budget_rel` and fail closed without them; the `adapters/orca/pr-claim.sh` seams stub whose only reader is removed; four prompt/doc pointers; the generated `docs/cockpit.json`) — recorded in `## Scope widening` for the coordinator's re-gate |

**Overall Verdict:** CAUTION

## Task
**Goal:** Move the usage-budget reader into core as `loomwright/scripts/usage-budget.sh`, which asks the owner-set executable `LOOMWRIGHT_BUDGET_CMD` (or nothing) instead of locating one vendor's checkout through the PR claim's seams and a settings-file hook entry, keeping the one normalized answer line and `automate-budget.sh`'s policy unchanged.

**Problem Statement:**
The owner running `/automate` needs the start-boundary usage check to ask a command they choose, or none, because Loomwright is not a one-vendor plugin.
Currently `scripts/adapters/usage-budget.sh` `exec`s `adapters/orca/usage-budget.sh`, which runs `node <checkout>/cli/lib/cli/src/budget.js` from a checkout found through `pr-claim.sh seams` (`env_checkout`) or the `# loomwright-claim-guard` PreToolUse entry in the user settings file, via `adapters/orca/orca-lib.sh`. This welds the budget to one tool's checkout layout and keeps a seams stub alive only for it.
Success looks like: no file under `loomwright/` (outside the changelog and docs history) names that checkout, its CLI path or the claim's seams as a budget source; the budget works with any command that speaks Loomwright's documented protocol; with no command set every run behaves exactly as today with no checkout.

**Decisions taken inside the requirement's wording (carried into the PR's evidence file, not the PR body):**
- `scripts/adapters/usage-budget.sh` is **kept** as a one-line `exec` of core `scripts/usage-budget.sh` (the `scripts/adapters/pr-claim.sh` precedent) — the requirement's AC1 allows either and asks the choice to be stated.
- `configured` stays the policy's probe, keyed on the command: `LOOMWRIGHT_BUDGET_CMD` unset or empty ⇒ `configured=no source=none` (so `automate-budget.sh` keeps writing `budget: off (no budget source configured)` and every item starts — `docs/result-schemas/automate-run.md`: "No source is no budget, never an unknown reading"); set but not an executable file ⇒ `configured=yes` (a mis-set command is loud: unknown, logged). A direct question to the reader with no command answers `verdict=unknown … source=none … reason=<why>` (AC3). This keeps `automate-budget.sh`'s policy byte-for-byte (requirement non-goal 1) — the requirement's Validation 2 wording "records `verdict=unknown source=none` at its budget step" is met at the reader level, and the budget step's Progress line stays the existing `budget: off (no budget source configured)`; the evidence file records both lines.

## Design decisions
- decision: where the core budget reader comes from (T2: a CREATE script `loomwright/scripts/usage-budget.sh`)
  chosen: already in the repo — `git mv` the existing `scripts/adapters/orca/usage-budget.sh` to `scripts/usage-budget.sh` and replace only its source resolution (the `orca-lib.sh` `resolve_checkout` + `pr-claim.sh seams` + `node <checkout>/<BUDGET_REL>`) with `LOOMWRIGHT_BUDGET_CMD`, keeping its `emit()` normalizer, signal traps and line contract, and sourcing core's `scripts/run-watched-lib.sh` directly for `run_watched`/`kill_tree`/`first_line`/`one_line`
  rejected: new hand-written reader — partial on blast radius and test cost (re-derives the normalizer and the signal/temp-dir handling the existing suite already pins)
  rejected: platform `timeout(1)` for the watchdog — no on fits-the-stack (CLAUDE.md: macOS has no `timeout`; `run-watched-lib.sh` exists for exactly this)
  evidence: `grep -n 'run_watched "$WATCHDOG_S"' loomwright/scripts/adapters/orca/usage-budget.sh` (the one call site); `run-watched-lib.sh` header "the one copy of the child-process watchdog, SOURCED"; `scripts/adapters/pr-claim.sh` is the one-line-exec precedent
  revisit when: a second budget protocol (not exit-code + one JSON object) must be supported
  status: confirmed

## Acceptance Criteria
- [ ] **AC1 (core reader, same line).** Given the change, when `bash loomwright/scripts/usage-budget.sh <command> [flags…]` runs, then it prints exactly one stdout line `verdict=<v> fit_count=<n> binding=<b> resume_at=<iso> source=<src> estimate_pct=<p> confidence=<c> samples=<n> remaining_pct=<p> exit=<rc> reason=<one line>` (the same fields, order and `null` convention the adapter prints today, `reason=` last) and exits 0 on every path (a TERM/INT/HUP still ends it 143/130/129 with no line, tree and temp dir gone); `automate-budget.sh`'s `SHIM=` names `$HERE/usage-budget.sh`; and `scripts/adapters/usage-budget.sh` is a one-line `exec bash …/../usage-budget.sh "$@"` with no header logic of its own.
- [ ] **AC2 (owner command).** Given `LOOMWRIGHT_BUDGET_CMD` names an executable regular file, when the reader is asked `fit`/`estimate`/`plan`/`status`/`record`/any command with flags, then it runs that file directly (no shell, no word-splitting of the value) with the command and flags verbatim, stdin `/dev/null`, under the watchdog `LOOMWRIGHT_BUDGET_WATCHDOG_S` (whole seconds 1–999, default 20), and normalizes it by the protocol below with `source=cmd`. The protocol is documented in `loomwright/docs/ARCHITECTURE_CONTRACTS.md` §"Portability" (the usage-budget paragraph, rewritten): **input** = argv `<command> [flags…]` exactly as `automate-budget.sh` passes today, stdin empty, the env inherited; **output** = the exit code decides the verdict (0 fits — `recorded` for `record` —, 10 does-not-fit — unknown for `record` —, 20 unknown, 2 error with the first stderr line as reason, any other code unknown `crash: exit <rc>…`), and stdout must be exactly one JSON object whose optional keys `fitCount`, `binding`, `resumeAt`, `estimatePct`, `confidence`, `samples`, `remainingTodayPct`, `reason` fill the line.
- [ ] **AC3 (no command).** Given `LOOMWRIGHT_BUDGET_CMD` is unset, empty, or not an executable regular file (a directory, a missing path, a non-`+x` file), when the reader is asked any budget question, then it answers `verdict=unknown … source=none … exit=null reason=<names the cause and the setting>` and runs nothing; `configured` answers `configured=no source=none` for unset/empty and `configured=yes source=none reason=<cause>` for a non-executable value; and `automate-budget.sh` therefore still starts every item (`budget: off (no budget source configured)` for unset; the existing one-unit `budget: unknown (…; source=none) — fail-open, starting 1` for a mis-set value).
- [ ] **AC4 (failing command).** Given the command exits non-zero (1, 7), prints non-JSON or more than one JSON value on exit 0 or 10, or outlives the watchdog, when the reader is asked, then the answer is `verdict=unknown` with a reason naming it (`crash: exit 1…`, `unparseable output`, `timeout` with `exit=124`), and no process of the command's tree survives the reader's exit.
- [ ] **AC5 (switch and markers).** Given `LOOMWRIGHT_BUDGET=off`, when the reader or `automate-budget.sh` runs, then no command runs (the stub's call log stays empty) and the existing `off` answers are unchanged; and the spawn markers `LOOMWRIGHT_RUN_ID`/`LOOMWRIGHT_UNATTENDED` set by the phase and lane launchers are unchanged (`git diff` of `automate-lanes.d/phase.sh`, `automate-lanes.d/launch.sh`, `dispatch-pr-review.sh` touches no marker line).
- [ ] **AC6a (vendor files retired — Subtask 1).** Given the change, then `scripts/adapters/orca/orca-lib.sh` and the seams stub `scripts/adapters/orca/pr-claim.sh` are deleted, nothing under `loomwright/scripts/` sources `orca-lib.sh` or calls `pr-claim.sh seams`, `test-pr-claim.sh` D3's `D3_ALLOW` no longer lists any `adapters/<vendor>/` file, and its D3 control's allowed-case fixture plant moves to the `docs/SPIKES/` exclusion so `bash loomwright/scripts/test-pr-claim.sh` passes.
- [ ] **AC6b (no vendor source, grep leg — Subtask 2, after every hit is migrated).** Given the change, when a new grep leg in `loomwright/scripts/test-usage-budget.sh` scans every file under `loomwright/` that CI sees (`git ls-files -co --exclude-standard -- loomwright`) except `loomwright/docs/SPIKES/` and the changelog, then it finds none of exactly these needles: `BUDGET_REL`, `cli/lib/cli/src/budget.js`, `env_checkout`, `budget_rel`, `guard_marker`, `resolve_checkout` (built by concatenation so the leg does not match itself; `LOOMWRIGHT_CLAUDE_SETTINGS` is deliberately not a needle — it stays legitimately in the `pr-claim.sh` and drain suites' `env -u`/`unset` lines), with a fixture control that plants one needle in a scratch repo and turns the leg red.
- [ ] **AC7 (test legs).** Given a stub command (a bash script under the test's temp dir, pointed to by `LOOMWRIGHT_BUDGET_CMD`), when `bash loomwright/scripts/test-usage-budget.sh` runs, then it passes legs for: a `fit` exit-0 answer read back field for field (`fit_count`, `binding`, `resume_at`, `estimate_pct`, `confidence`, `samples`, `remaining_pct`, `reason`, `source=cmd`, argv verbatim); no command (unset and empty); a command that is not executable (non-`+x` file, directory, missing path); exit 1; non-JSON stdout on exit 0; past the watchdog (`LOOMWRIGHT_BUDGET_WATCHDOG_S=1`, the stub's child pid gone after); `LOOMWRIGHT_BUDGET=off` making no call; plus the kept legs (exit-code verdict table, `record`, TERM mid-call, one line on every path, one copy of the watchdog in `run-watched-lib.sh`, the retired-source grep G).
- [ ] **AC8 (consumers migrated).** Given the reader no longer prints `env_checkout`/`budget_rel` from `seams` (it prints `env_cmd`, `env_watchdog`, `env_switch`), when `test-automate-next-step.sh` (parts 17 and 19), `test-launch-pad-phase.sh`, `test-dispatch-pr-review.sh`, `test-review-heal-next-step.sh` run, then each builds its stub budget source as a `LOOMWRIGHT_BUDGET_CMD` stub (no `node` stub, no stub checkout), asserts `source=cmd` where it asserted `source=env`, keeps its kill-switch default, and passes; golden run files stay byte-identical.
- [ ] **AC9 (coupling gate).** Given the change, when `bash scripts/check-vendor-coupling.sh` runs, then it passes with `loomwright/scripts/usage-budget.sh` and `loomwright/scripts/test-usage-budget.sh` counted as core with 0 references, the `adapters/orca/orca-lib.sh` allowance and its reason removed from `loomwright/docs/vendor-coupling-manifest.json`, and no allowance raised; `bash loomwright/scripts/adapters/orca/test-adapter-core-cleanliness.sh` passes.
- [ ] **AC10 (running system, evidence file).** Given `LOOMWRIGHT_BUDGET_CMD` unset (and `LOOMWRIGHT_BUDGET` unset) on a scratch repo with a one-item Queue run file, when the worker runs `bash loomwright/scripts/usage-budget.sh fit --estimate 0`, `bash loomwright/scripts/usage-budget.sh configured`, `bash loomwright/scripts/automate-budget.sh fit --run-file <rf> --run-id <id> --root <scratch> -- <item>` and the real driver's budget step through `bash loomwright/scripts/test-automate-next-step.sh --part 17-usage-budget` (its UB-U15 leg drives `automate-next-step.sh`'s PICK with no command set), then a committed evidence file `docs/evidence/usage-budget-owner-command.md` contains each command and its verbatim output (`verdict=unknown … source=none …`; `configured=no source=none …`; `start=1` with `budget: off (no budget source configured)`; the `ok: UB-U15: …picked…` line), one line stating that `automate-budget.sh fit` is exactly the call the PICK `budget` step makes (`skills/automate-loop/per-item-loop.md` "PICK-time usage-budget check"), the declared line `Verdict: PASS for 2026-12-04-082908-the-usage-budget-answers-from-an-owner-set-command Validation 2` at column 0 above that output, the two decisions from `## Task` (shim kept; `configured=no` keeps the off line), and the PR body links to it.

## Scope widening
- loomwright/scripts/test-usage-budget.sh
- loomwright/scripts/adapters/orca/pr-claim.sh
- loomwright/scripts/adapters/orca/test-adapter-core-cleanliness.sh
- loomwright/scripts/test-automate-next-step.d/19-budget-record.sh
- loomwright/scripts/test-launch-pad-phase.sh
- loomwright/scripts/test-dispatch-pr-review.sh
- loomwright/scripts/test-review-heal-next-step.sh
- loomwright/scripts/test-review-heal-next-step.d/00-defs.sh
- loomwright/scripts/test-review-heal-next-step.d/12-budget.sh
- loomwright/scripts/adapters/providers/provider-cursor.sh
- loomwright/scripts/test-pr-claim.sh
- loomwright/agents/launch-pad.md
- loomwright/commands/launch-pad.md
- loomwright/commands/review-pr.md
- loomwright/skills/automate-loop/per-item-loop.md
- loomwright/docs/cockpit.json
- changelog.d/usage-budget-owner-command.md
- docs/evidence/usage-budget-owner-command.md
- loomwright/capabilities.json
- accepted: LP-SCOPE 2026-12-22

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
| core reader (Subtask 1) | `loomwright/scripts/adapters/usage-budget.sh` (37 — becomes a one-line exec); `loomwright/scripts/automate-budget.sh` (488 — `SHIM=` path + header wording only; the single authority for the policy, no new responsibility); `loomwright/scripts/adapters/orca/usage-budget.sh` (180 — `git mv` to the core path); `loomwright/scripts/adapters/orca/test-usage-budget.sh` (383 — `git mv` to the core path); `loomwright/scripts/adapters/orca/orca-lib.sh` (60 — delete); `loomwright/scripts/adapters/orca/pr-claim.sh` (33 — delete, its only reader is gone); `loomwright/scripts/adapters/orca/test-adapter-core-cleanliness.sh` (132 — header wording only); `loomwright/scripts/test-pr-claim.sh` (1045 — D3 `D3_ALLOW` shrinks; no new responsibility); `loomwright/docs/vendor-coupling-manifest.json` (900) | `loomwright/scripts/usage-budget.sh`; `loomwright/scripts/test-usage-budget.sh` | HIGH |
| consumers + docs (Subtask 2) | `loomwright/scripts/test-automate-next-step.d/17-usage-budget.sh` (357); `loomwright/scripts/test-automate-next-step.d/19-budget-record.sh` (562 — stub swap in place, no new responsibility); `loomwright/scripts/test-launch-pad-phase.sh` (332); `loomwright/scripts/test-dispatch-pr-review.sh` (2312 — leg 52's stub setup and the seams preamble rewritten in place, no new responsibility); `loomwright/scripts/test-review-heal-next-step.sh` (399); `loomwright/scripts/test-review-heal-next-step.d/00-defs.sh` (148); `loomwright/scripts/test-review-heal-next-step.d/12-budget.sh` (114 — leg wording "no checkout set" → no command); `loomwright/scripts/adapters/providers/provider-cursor.sh` (120 — the stale `see loomwright/scripts/adapters/orca/` pointer only); `loomwright/scripts/test-usage-budget.sh` (Subtask 1's create — Subtask 2 appends the AC6b grep leg once every needle is gone); `loomwright/docs/ARCHITECTURE_CONTRACTS.md` (1072 — the existing usage-budget paragraph rewritten; it is the protocol's single home); `loomwright/docs/result-schemas/automate-run.md` (223); `loomwright/agents/launch-pad.md` (378); `loomwright/commands/launch-pad.md` (271); `loomwright/commands/review-pr.md` (91); `loomwright/skills/automate-loop/per-item-loop.md` (148); `loomwright/docs/cockpit.json` (1433 — regenerated by `build-capabilities.sh`, never hand-edited) | `changelog.d/usage-budget-owner-command.md`; `docs/evidence/usage-budget-owner-command.md` | HIGH (tests), MEDIUM (exact prose lines) |

> **Validator-owned surfaces:** `scripts/check-vendor-coupling.sh` scans `loomwright/`, `scripts/`, `.claude-plugin/` per the manifest (its allowances are in the map above); `loomwright/scripts/build-capabilities.sh` writes `loomwright/docs/cockpit.json` (and `loomwright/capabilities.json` if a mention there changes — re-run it and commit whatever it rewrites); `scripts/check-doc-currency.sh`, `scripts/check-token-budget.sh` (the prompt pointer edits only shrink), `scripts/check-test-hermetic.sh` (the moved suite keeps `. "$HERE/hermetic-test-env.sh"` with the flat path) and `loomwright/scripts/test-citation-drift.sh` may need the files they scan updated.

**Module layout:** every new responsibility has one home — the command protocol in `loomwright/scripts/usage-budget.sh` (CREATE, from the moved adapter) with its spec in `docs/ARCHITECTURE_CONTRACTS.md`; the watchdog is reused from `loomwright/scripts/run-watched-lib.sh` (no third copy — `orca-lib.sh`'s re-export is deleted); the vendor-name grep leg lives in the moved suite. The large MODIFY paths (`test-dispatch-pr-review.sh` 2312, `test-pr-claim.sh` 1045, `ARCHITECTURE_CONTRACTS.md` 1072, `vendor-coupling-manifest.json` 900, `cockpit.json` 1433, `19-budget-record.sh` 562) receive in-place rewrites or removals only. No helper is copied by 2+ siblings that this change adds.

### File Overlap Detection

| Group A | Group B | Overlapping Files | Serialization Required |
|---------|---------|-------------------|----------------------|
| core reader | consumers + docs | `loomwright/scripts/test-usage-budget.sh` (Subtask 1 creates it, Subtask 2 appends the AC6b leg) | YES (sequential: Subtask 2 requires Subtask 1) |

## Touched-file invariants

> Grounded at base `85ae3ca0c016499f88995125f3d08445f863fbdc`. Every worker re-checks the entries for the files in its lanes before hand-back.

- **`loomwright/scripts/adapters/orca/usage-budget.sh` → `loomwright/scripts/usage-budget.sh`** — keep: one stdout line and exit 0 on every path (`printf 'verdict=%s %s exit=%s reason=%s\n'`), `reason=` last, every other field one whitespace-free token or `null` (`NULL_FIELDS='fit_count=null binding=null resume_at=null source=%s estimate_pct=null confidence=null samples=null remaining_pct=null'`), the signal exits (`trap 'exit 143' TERM`), the EXIT-trap cleanup that kills the child tree and removes the temp dir (`if [ -n "${RUN_PID:-}" ]; then kill_tree "$RUN_PID"; fi`), the watchdog range (`[1-9]|[1-9][0-9]|[1-9][0-9][0-9]) WATCHDOG_S=`), `record`'s verdict remap (`[ "${1:-}" != record ] || { OK_VERDICT=recorded; NOFIT_VERDICT=unknown; }`), the kill switch backstop (`[ "${!ENV_SWITCH_NAME:-}" != off ] || emit unknown`), `set -u` + `export LC_ALL=C`; reuse: core `run-watched-lib.sh` sourced directly (`run_watched "$WATCHDOG_S" "$TMPD" /dev/null cli`), never a new watchdog; mirror: `automate-budget.sh`'s parser (`A_REASON="${line#* reason=}"`, its field `case` arms `fit_count=*) A_FIT=` … `remaining_pct=*) A_REM=`, its verdict set `fits|does-not-fit|unknown|error|recorded`) and `seams`' `env_switch=` key (`sed -n 's/^env_switch=//p'`) and `configured`'s `^configured=no`; pinned by: the moved `test-usage-budget.sh` (legs V, RC, W, E, O, G).
- **`loomwright/scripts/adapters/orca/test-usage-budget.sh` → `loomwright/scripts/test-usage-budget.sh`** — keep: the hermetic preamble at the new depth (`. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/hermetic-test-env.sh"` — the flat path `scripts/check-test-hermetic.sh` checks; today `/../../hermetic-test-env.sh`), `set -uo pipefail`, the `ok`/`no`/`check` helpers, the kept leg ids V (exit-code table), RC (`record`), W (watchdog, TERM mid-call), E (one line on every path), O (one copy: `run_watched` only in `run-watched-lib.sh`), G (the retired-source grep, needles built by concatenation); change: legs S/L (the seams stub), A (`LOOMWRIGHT_BUDGET_ADAPTER`), R (checkout resolution) and C (checkouts never written) are retired and replaced by the AC7 command legs; the stub is a bash script pointed to by `LOOMWRIGHT_BUDGET_CMD` (no `node` stub on PATH, no stub checkout); `unset LOOMWRIGHT_BUDGET_CMD LOOMWRIGHT_BUDGET LOOMWRIGHT_BUDGET_WATCHDOG_S` right after the hermetic source; `REPO_ROOT`/`PLUGIN` re-derived for the shallower path; fired by: the `loomwright/scripts/test-*.sh` CI glob.
- **`loomwright/scripts/adapters/usage-budget.sh`** — keep: a pure exec (arguments, stdout, stderr, stdin, exit code the core reader's own); mirror: `loomwright/scripts/adapters/pr-claim.sh`'s `exec bash "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/../pr-claim.sh" "$@"`; fired by: `test-automate-next-step.sh`'s `TNS_BUDGET_SWITCH="$(bash "$HERE/adapters/usage-budget.sh" seams` (left unchanged, still answered through the exec).
- **`loomwright/scripts/automate-budget.sh`** — keep: exit 0 on every path but a usage error; the policy text and behaviour byte-for-byte (`no source    the shim's \`configured\` answers \`configured=no\``, `unconfigured() { grep -qm1 '^configured=no'`, `switched_off()`, `in_running_step()`); only `SHIM="$HERE/adapters/usage-budget.sh"` changes path and the header's "vendor-neutral shim" wording is updated to name the core reader; pinned by: `17-usage-budget.sh`, `19-budget-record.sh`, `test-dispatch-pr-review.sh` leg 52, `test-review-heal-next-step.sh`, `test-launch-pad-phase.sh` leg B.
- **`loomwright/scripts/test-automate-next-step.d/17-usage-budget.sh`, `19-budget-record.sh`** — keep: "GOLDENS STAY BYTE-IDENTICAL BY ONE RULE" (the runner's shared kill switch; part 17 alone turns it back on), the pinned lines (`budget: off (no budget source configured)`, `budget: unknown (stale reading; source=env) — fail-open, starting 1` → `source=cmd`), the leg ids U1–U15 and their `PIN` tags, the capture log `printf "budget %s\n" "$*" >> "$S/argv.log"` (now in the command stub, with no leading `shift` — the command gets the argv directly, not a CLI path first); reuse: the runner's `ok`/`no` helpers; fired by: `test-automate-next-step.sh` `pg_want 17-usage-budget` / its 19 entry and `run-pin-mutations.sh`.
- **`loomwright/scripts/test-launch-pad-phase.sh`, `test-review-heal-next-step.sh`, `test-review-heal-next-step.d/00-defs.sh`, `test-dispatch-pr-review.sh`** — keep: the kill switch on for every leg but the budget legs (`export "$SW_VAR=off"`), the fail-closed preamble when a seam name is missing (`seams is incomplete — cannot keep the budget off`), the stubs' exit-code answers (`U_NODE`, `B52`) and their call logs; change: read `env_cmd` (not `env_checkout`/`budget_rel`) from `seams`, drop the stub checkout and the `node` stub, rename the `BUDGET_REL` variable; `00-defs.sh`'s `u_on() {` keeps its signature `u_on <rc> [<source>]` with argument 2 now the command path (default the stub command; `""` ⇒ no command ⇒ `configured=no`; a directory such as `"$WORK/budget-nocli"` ⇒ not executable ⇒ unknown), so `12-budget.sh`'s U4 (`u_on 0 ""`) and U7 (`u_on 0 "$WORK/budget-nocli"`) keep their verdicts and only their wording changes; pinned by: their own legs (dispatch `== 52.`, review-heal `12-budget.sh` U1–U9).
- **`loomwright/scripts/test-pr-claim.sh`** — keep: needles built by concatenation (`VD="or""ca"`) so the file never matches itself, the `docs/SPIKES/` exclusion, the D3 scan's `scanned=` count and its `n -gt 100` floor; change: `D3_ALLOW=` loses its four `adapters/$VD/` entries and its comment naming this requirement (drop the `grep -vxF "$D3_ALLOW"` filter with it, or keep it harmless — an empty `-x` pattern excludes only empty lines); the D3 control's allow-listed fixture plant (`printf 'n=%s\n' "${NP}CHECKOUT" > "$FX/loomwright/scripts/adapters/$VD/usage-budget.sh"`) is moved under `$FX/loomwright/docs/SPIKES/` (still the excluded case) and its `clean`/`planted` expectations re-derived, and the D3 heading `(allow-list: the budget adapter, docs/SPIKES)` becomes `(excluded: docs/SPIKES)`; pinned by: D3 and its control (`D3 control: clean with only allow-listed hits`).
- **`loomwright/scripts/adapters/orca/test-adapter-core-cleanliness.sh`** — keep: legs L/L2/L3 unchanged and its run by the `adapters/*/test-*.sh` glob (`scripts/ci-local.sh`: `suite=(loomwright/scripts/test-*.sh loomwright/scripts/adapters/*/test-*.sh)`); change: the header sentence `this directory keeps the usage-budget adapter` only.
- **`loomwright/docs/vendor-coupling-manifest.json`** — keep: allowances may only fall (`"loomwright/scripts/adapters/orca/orca-lib.sh": 1` removed with its `allowance_reasons` entry); never raise one.

## Closed enumerations touched

> Sibling grep at base `85ae3ca0`: `grep -rnF 'claim_guard' --exclude=CHANGELOG.md .` → hits in `loomwright/docs/result-schemas/automate-run.md`, `loomwright/scripts/adapters/orca/{orca-lib,usage-budget,test-usage-budget}.sh`, `docs/evidence/{usage-budget-live,pr-claim-live}.md`, `loomwright/docs/SPIKES/ORCA_PR_CLAIM_DESIGN.md`; `grep -rnF 'source=env' --exclude=CHANGELOG.md loomwright scripts` → `17-usage-budget.sh` (8 lines), `19-budget-record.sh` (2), `test-dispatch-pr-review.sh` (1), `adapters/orca/test-usage-budget.sh`.

- **`cmd`** replaces `env` and `claim_guard` in the answer line's `source=` value (closed set becomes `cmd | none`) — must be named in:
  - `loomwright/scripts/usage-budget.sh` — the header's `source` field doc (`source         where the checkout came from: env | claim_guard | none`) — extend (rewrite to `cmd | none`).
  - `loomwright/docs/result-schemas/automate-run.md` — `` `budget: unknown (<reason>; source=<env|claim_guard|none>) — fail-open, starting 1` `` — extend (`source=<cmd|none>`).
  - `loomwright/docs/ARCHITECTURE_CONTRACTS.md` — the usage-budget paragraph (`**The usage-budget adapter and the spawn markers (usage budget A).**`) naming the checkout sources — extend (rewritten around `LOOMWRIGHT_BUDGET_CMD`, `source=cmd|none`).
  - `loomwright/scripts/test-automate-next-step.d/17-usage-budget.sh`, `19-budget-record.sh`, `loomwright/scripts/test-dispatch-pr-review.sh` — pinned expected lines `source=env` — extend (`source=cmd`).
  - `loomwright/scripts/automate-budget.sh` — passes `A_SOURCE` through verbatim (`source=*) A_SOURCE=`) — no change: not a closed list.
  - `docs/evidence/usage-budget-live.md`, `docs/evidence/pr-claim-live.md`, `loomwright/docs/SPIKES/ORCA_PR_CLAIM_DESIGN.md` — dated history — no change.
- **`verdict=off`** leaves the reader's verdict set (no source is now `configured=no` + a direct `unknown`); `automate-budget.sh`'s own `verdict=<off|…>` output (kill switch / `configured=no`) is unchanged — no change there.
- **`seams` keys**: `env_checkout`, `budget_rel`, `claim_step_rel`, `guard_marker` removed, `env_cmd` added — consumers that read them are the six suites in Subtask 2 plus `automate-budget.sh` (`env_switch` only — no change).
- **`LOOMWRIGHT_BUDGET_ADAPTER`** retired (the shim's adapter selection and its `no_adapter` reason) — named in `loomwright/scripts/adapters/usage-budget.sh` (remove), the moved suite's leg A (remove) and `loomwright/docs/ARCHITECTURE_CONTRACTS.md`'s usage-budget paragraph (remove, with `no_adapter`).

## Pin mutations

| Pin | Mutation (one line, applied to the code the pin protects) |
|-----|-------------------------------------------------------------|
| `loomwright/scripts/test-usage-budget.sh` — fit read back field for field | flip `.fitCount | tok` → `.fitCountX | tok` in `loomwright/scripts/usage-budget.sh` |
| `loomwright/scripts/test-usage-budget.sh` — `LOOMWRIGHT_BUDGET=off` makes no call | delete `[ "${!ENV_SWITCH_NAME:-}" != off ] || emit unknown` in `loomwright/scripts/usage-budget.sh` |
| `loomwright/scripts/test-usage-budget.sh` — no command (unset/empty) ⇒ unknown source=none, nothing run | delete the one line in `loomwright/scripts/usage-budget.sh` that emits unknown when `LOOMWRIGHT_BUDGET_CMD` is empty (the stub-less run then reaches the exec and answers a different reason) |
| `loomwright/scripts/test-usage-budget.sh` — not executable ⇒ unknown | delete the `-x` test from the one line that checks the command is an executable regular file |
| `loomwright/scripts/test-usage-budget.sh` — non-JSON on exit 0 ⇒ unknown `unparseable output` | delete the one line that emits `unparseable output` when stdout is not exactly one JSON object (the answer then reads `fits`) |
| `loomwright/scripts/test-usage-budget.sh` — past the watchdog ⇒ `exit=124 reason=timeout`, no child left | delete the one line that prints the timeout answer when `RUN_TIMED_OUT` is 1 |
| `loomwright/scripts/test-usage-budget.sh` — no vendor needle under `loomwright/` | add one line `# cli/lib/cli/src/budget.js` to `loomwright/scripts/automate-budget.sh` (the leg must go red) |
| `loomwright/scripts/test-automate-next-step.d/17-usage-budget.sh` — UB-U15 no command ⇒ `budget: off (no budget source configured)` | flip `printf 'configured=no` → `printf 'configured=yes` in `loomwright/scripts/usage-budget.sh` |
| `loomwright/scripts/test-automate-next-step.d/17-usage-budget.sh` — the `source=cmd` expected lines (U4, U13), likewise `19-budget-record.sh` (its `decision=start` unknown line) and `test-dispatch-pr-review.sh` leg 52 | flip `SRC=cmd` → `SRC=none` on the run path in `loomwright/scripts/usage-budget.sh` |
| `loomwright/scripts/test-usage-budget.sh` — exit 1 ⇒ `verdict=unknown … reason=crash: exit 1` | change the `*) emit unknown "crash: exit $RUN_RC` arm in `loomwright/scripts/usage-budget.sh` to emit `fits` |
| `loomwright/scripts/test-usage-budget.sh` — argv passed verbatim | prepend one extra argument to the `"$CMD" "$@"` call in `loomwright/scripts/usage-budget.sh` |

## Subtask Structure

| # | Title | Acceptance Criteria Subset | Est. Files (modify/create) | Skills | Status |
|---|-------|---------------------------|---------------------------|--------|--------|
| 1 | Core reader `scripts/usage-budget.sh` asks `LOOMWRIGHT_BUDGET_CMD`; retire the Orca budget files | AC1, AC2, AC3, AC4, AC5 (reader half), AC6a, AC7, AC9 | 9 modify (2 moved, 2 deleted), 2 create (the moves) | `skills/unit-testing/SKILL.md`, `skills/error-handling/SKILL.md` | LAUNCHABLE |
| 2 | Migrate the consumer suites and docs; add the vendor-needle grep leg; changelog fragment; running-system evidence | AC5 (driver half), AC6b, AC8, AC10 (and AC2's protocol doc) | 16 modify, 2 create | `skills/unit-testing/SKILL.md` | BLOCKED (by #1) |

### Subtask Contracts

```yaml
# Subtask 1
provides:
  - {kind: "file", path: "loomwright/scripts/usage-budget.sh"}
  - {kind: "symbol", path: "loomwright/scripts/usage-budget.sh", name: "LOOMWRIGHT_BUDGET_CMD"}
  - {kind: "symbol", path: "loomwright/scripts/usage-budget.sh", name: "env_cmd"}
  - {kind: "file", path: "loomwright/scripts/test-usage-budget.sh"}
  - {kind: "symbol", path: "loomwright/scripts/automate-budget.sh", name: "SHIM=\"$HERE/usage-budget.sh\""}
requires: []
lanes:
  - "loomwright/scripts/usage-budget.sh"
  - "loomwright/scripts/test-usage-budget.sh"
  - "loomwright/scripts/adapters/usage-budget.sh"
  - "loomwright/scripts/adapters/orca/usage-budget.sh"
  - "loomwright/scripts/adapters/orca/test-usage-budget.sh"
  - "loomwright/scripts/adapters/orca/orca-lib.sh"
  - "loomwright/scripts/adapters/orca/pr-claim.sh"
  - "loomwright/scripts/adapters/orca/test-adapter-core-cleanliness.sh"
  - "loomwright/scripts/automate-budget.sh"
  - "loomwright/scripts/test-pr-claim.sh"
  - "loomwright/docs/vendor-coupling-manifest.json"
external_requires: []

# Subtask 2
provides:
  - {kind: "symbol", path: "loomwright/docs/ARCHITECTURE_CONTRACTS.md", name: "LOOMWRIGHT_BUDGET_CMD"}
  - {kind: "symbol", path: "loomwright/docs/result-schemas/automate-run.md", name: "source=<cmd|none>"}
  - {kind: "symbol", path: "loomwright/scripts/test-automate-next-step.d/17-usage-budget.sh", name: "env_cmd"}
  - {kind: "file", path: "changelog.d/usage-budget-owner-command.md"}
  - {kind: "file", path: "docs/evidence/usage-budget-owner-command.md"}
  - {kind: "symbol", path: "docs/evidence/usage-budget-owner-command.md", name: "Verdict: PASS for 2026-12-04-082908-the-usage-budget-answers-from-an-owner-set-command Validation 2"}
requires:
  - {from: "1", kind: "file", path: "loomwright/scripts/usage-budget.sh"}
  - {from: "1", kind: "symbol", path: "loomwright/scripts/usage-budget.sh", name: "env_cmd"}
lanes:
  - "loomwright/scripts/test-automate-next-step.d/17-usage-budget.sh"
  - "loomwright/scripts/test-automate-next-step.d/19-budget-record.sh"
  - "loomwright/scripts/test-launch-pad-phase.sh"
  - "loomwright/scripts/test-dispatch-pr-review.sh"
  - "loomwright/scripts/test-review-heal-next-step.sh"
  - "loomwright/scripts/test-review-heal-next-step.d/00-defs.sh"
  - "loomwright/scripts/test-review-heal-next-step.d/12-budget.sh"
  - "loomwright/scripts/adapters/providers/provider-cursor.sh"
  - "loomwright/scripts/test-usage-budget.sh"
  - "loomwright/docs/ARCHITECTURE_CONTRACTS.md"
  - "loomwright/docs/result-schemas/automate-run.md"
  - "loomwright/agents/launch-pad.md"
  - "loomwright/commands/launch-pad.md"
  - "loomwright/commands/review-pr.md"
  - "loomwright/skills/automate-loop/per-item-loop.md"
  - "loomwright/docs/cockpit.json"
  - "loomwright/capabilities.json"
  - "changelog.d/usage-budget-owner-command.md"
  - "docs/evidence/usage-budget-owner-command.md"
external_requires: []
```

**Subtask 1 notes.** Use `git mv` for both moves so history follows. The reader's `seams` prints exactly `env_cmd=LOOMWRIGHT_BUDGET_CMD`, `env_watchdog=LOOMWRIGHT_BUDGET_WATCHDOG_S`, `env_switch=LOOMWRIGHT_BUDGET`. Run the command as `"$CMD" "$@"` through `run_watched`; validate it with `[ -f "$CMD" ] && [ -x "$CMD" ]` before running. Exit 0/10 with stdout not exactly one JSON object ⇒ `unknown`, reason `unparseable output` (keep the exit code in `exit=`); exit 2 ⇒ `error` regardless of stdout. A stub command in the tests may spawn a `sleep` child and write its pid, so the watchdog leg proves the tree is gone (`kill -0` fails). Every suite must `unset LOOMWRIGHT_BUDGET_CMD` (or set it to its own stub) after sourcing `hermetic-test-env.sh`, so a developer's own command never runs. Subtask 1's own check may leave Subtask 2's suites red (they still read the old seams) — that is expected until Subtask 2. Subtask 1 does NOT add the AC6b vendor-needle grep leg: seven files only Subtask 2 migrates still carry its needles, so the leg is Subtask 2's last step; Pack 1's check (`test-usage-budget.sh`) is therefore green at the end of Subtask 1.

**Subtask 2 notes.** Migrate every needle hit first (17, 19, launch-pad-phase, dispatch, review-heal + 00-defs, `ARCHITECTURE_CONTRACTS.md`), then append the AC6b grep leg (and its fixture control) to `loomwright/scripts/test-usage-budget.sh` and run it — it must be green on the finished tree. Point `provider-cursor.sh`'s `(see loomwright/scripts/adapters/orca/)` at `loomwright/scripts/test-usage-budget.sh`. The changelog fragment starts `<!-- bump: major -->` (breaking: the built-in checkout lookup and `LOOMWRIGHT_BUDGET_ADAPTER` are gone — an owner who relied on them sets `LOOMWRIGHT_BUDGET_CMD` once the other tool ships a command; until then runs read `budget: off (no budget source configured)`, today's no-checkout behaviour) and names the moved/removed files, the protocol home and the tests. This is a `--parallel` lane PR: commit the fragment only — never run `bash scripts/bump-version.sh` and never edit `plugin.json`/`marketplace.json`/`CHANGELOG.md`. Regenerate `loomwright/docs/cockpit.json` with `bash loomwright/scripts/build-capabilities.sh` after the prompt pointer edits and commit what it rewrites. The prompt pointers (`agents/launch-pad.md` "The budget settings: `scripts/adapters/usage-budget.sh`'s header", and the same pointer in `commands/launch-pad.md`, `commands/review-pr.md`, `skills/automate-loop/per-item-loop.md`) name `scripts/usage-budget.sh`'s header instead.

## Context Pack

### Pack 1
- check: bash loomwright/scripts/test-usage-budget.sh && bash loomwright/scripts/test-pr-claim.sh && bash scripts/check-vendor-coupling.sh && bash loomwright/scripts/adapters/orca/test-adapter-core-cleanliness.sh
- loomwright/scripts/adapters/orca/usage-budget.sh:1-75 — the header (line contract, ENV, CONFIGURED, SEAMS) to rewrite for the command
- loomwright/scripts/adapters/orca/usage-budget.sh:76-180 — `emit()`, the seams/configured branches, `resolve_checkout` call and the exit-code `case` to keep
- loomwright/scripts/adapters/orca/orca-lib.sh:24-30 — how `run-watched-lib.sh` is sourced (copy the idiom, then delete the file)
- loomwright/scripts/run-watched-lib.sh:1-20 — `run_watched`/`kill_tree`/`first_line`/`one_line` contract
- loomwright/scripts/adapters/usage-budget.sh:1-37 — the shim to reduce to one exec
- loomwright/scripts/adapters/pr-claim.sh:1-5 — the one-line exec precedent
- loomwright/scripts/automate-budget.sh:130-160 — `SHIM=`, `switched_off`, `unconfigured`, `ask()` parser
- loomwright/scripts/adapters/orca/test-usage-budget.sh:1-50 — legs list and setup to adapt
- loomwright/scripts/test-pr-claim.sh:914-956 — D3 needles, `D3_ALLOW` and the D3 control's fixture plant

### Pack 2
- check: bash loomwright/scripts/test-usage-budget.sh && bash loomwright/scripts/test-automate-next-step.sh --part 17-usage-budget && bash loomwright/scripts/test-launch-pad-phase.sh && bash loomwright/scripts/test-review-heal-next-step.sh && bash scripts/ci-local.sh --affected
- loomwright/scripts/test-review-heal-next-step.d/00-defs.sh:112-117 — `u_on`/`u_off` (keep the signature, arg 2 = command path)
- loomwright/scripts/test-review-heal-next-step.d/12-budget.sh:17-45 — legs using `u_on 0 ""` / a directory
- loomwright/scripts/test-automate-next-step.d/17-usage-budget.sh:1-75 — header, seams read, stub checkout + `node` stub to replace
- loomwright/scripts/test-automate-next-step.d/19-budget-record.sh:55-80 — the same stub setup
- loomwright/scripts/test-launch-pad-phase.sh:52-61 — seams preamble
- loomwright/scripts/test-dispatch-pr-review.sh:135-143 — seams preamble
- loomwright/scripts/test-dispatch-pr-review.sh:2120-2140 — leg 52's stub checkout and `node` stub
- loomwright/scripts/test-review-heal-next-step.sh:172-180 — seams preamble
- loomwright/scripts/test-review-heal-next-step.d/00-defs.sh:99-106 — `U_CK`/`U_NODE` stub
- loomwright/docs/ARCHITECTURE_CONTRACTS.md:1062-1064 — the PR-claim and usage-budget paragraphs to rewrite
- loomwright/docs/result-schemas/automate-run.md:131-139 — "The usage budget" lines (`source=<env|claim_guard|none>`)
- loomwright/agents/launch-pad.md:139 — the budget-settings pointer

## Parallelism Analysis

### Dependency Graph
```
Subtask 2 ──→ Subtask 1
```

### File Overlap Matrix

| Group A | Group B | Overlapping Files | Serialize? |
|---------|---------|-------------------|------------|
| Subtask 1 | Subtask 2 | `loomwright/scripts/test-usage-budget.sh` | YES (Subtask 2 requires Subtask 1; the shared file is legal — ordered) |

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
| Needs files outside the requirement's Touches (six consumer suites, the seams stub, prompt pointers, generated cockpit) — Feasibility (Phase 2.5) | MEDIUM | Recorded in `## Scope widening` as `pending-coordinator`; every path is a direct caller of the removed seams or a pointer to the moved header |
| ~24 files over two subtasks — Feasibility (Phase 2.5) | MEDIUM | `context-bound` split; Subtask 2 consumes only the reader file and its `seams` keys |
| A mis-set command reads `unknown` and silently caps a wave at one lane (requirement Risks) | MEDIUM | `configured=yes` for a set-but-broken value keeps it loud; every unknown line carries `reason=` naming the cause and the setting |
| The requirement's Validation 2 wording says the budget step "records `verdict=unknown source=none`", while the non-goal and `automate-run.md` keep `budget: off (no budget source configured)` for no source | MEDIUM | Keep policy (non-goal wins); the evidence file shows both the reader's `verdict=unknown … source=none` and the step's off line, and states the reading; a reviewer can flag it at Phase 4.5 |
| Owners relying on the built-in checkout lookup lose deferrals until the other tool ships a command | MEDIUM | `<!-- bump: major -->` fragment states it; behaviour equals today's no-checkout path |
| A developer's own `LOOMWRIGHT_BUDGET_CMD` leaks into a suite | MEDIUM | every touched suite unsets it (or points it at its own stub) after `hermetic-test-env.sh`; the kill-switch defaults stay |
| A golden run file changes when part 17/19 stubs move | LOW | "GOLDENS STAY BYTE-IDENTICAL" rule kept; goldens never edited |
| Restated budget text in prompts drifts from the reader header (house rule: restating copy updated in the same change) | LOW | Subtask 2 updates every pointer the `grep -rn 'adapters/usage-budget' loomwright` hit list names in the same PR |

## Configuration
- **Workers:** 1
- **Mode:** sequential
- **Estimated batches:** 2
- **Base Branch:** main
- **Split reason:** context-bound

## Handoff
```
/supervisor job: .supervisor/jobs/pending/2026-12-22-usage-budget-owner-command.md
```


## Outcome
- **Status:** completed
- **Completed:** 2026-12-22T17:12:00Z
- **PR:** https://github.com/vikashruhilgit/loomwright/pull/1284
- **Branch:** feature/usage-budget-owner-command
- **Files changed:** 32
- **Heal loop ran:** true
- **Heal decision:** PASS
- **Heal iterations:** 3
- **Red team advisory:** disabled
- **Until-mergeable dispatched:** false
- **Test guard:** armed
- **Summary:** Core reader loomwright/scripts/usage-budget.sh now runs the owner-set LOOMWRIGHT_BUDGET_CMD (no vendor checkout/seams); adapters/usage-budget.sh is a one-line exec; orca-lib.sh and the seams stub deleted; six consumer suites migrated to a command stub; protocol documented in ARCHITECTURE_CONTRACTS §Portability; AC6b vendor-needle grep leg; major-bump fragment; evidence file. Phase 4.5: 3 fix rounds — shared run_watched now runs the child as its own process-group leader with kill_group on every path (AC4 tree clause), pr-claim.sh cleanup kill_groups too, -m restore tests made real, SIGKILL limit documented; final-fix verification PASS. Owner decision pending: the process-group cleanup also kills a normally-finishing pr-claim park hook's backgrounded handover worker (survives on main); PR_CLAIM.md step 3 not updated (dismissed drift).

## Not verified
- **consumer suites 17-usage-budget, 19-budget-record, test-launch-pad-phase, test-dispatch-pr-review, test-review-heal-next-step** — expected red until Subtask 2 migrated them (subtask 1)
- **docs/ARCHITECTURE_CONTRACTS.md usage-budget paragraph and the launch-pad/review-pr/per-item-loop prompt pointers** — Subtask 2's lanes (subtask 1)
- **scripts/ci-local.sh --affected pool** — pool exited 144 during its 50th suite; re-run by the Supervisor: PASS 50/50 (subtask 2)
- **automate-lanes.sh validation-gate on docs/evidence/usage-budget-owner-command.md** — needs a PR and a run file (subtask 2)
- **a live /automate session with LOOMWRIGHT_BUDGET_CMD unset** — exercised through the part-17 harness (UB-U15) driving the real automate-next-step.sh PICK (subtask 2)
