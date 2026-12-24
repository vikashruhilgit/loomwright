# Supervisor Job: The review-and-fix loop honours the repo's routing for its fixes

## Environment
- **Project:** ~/studio-work/loomwright-lanes/automate-2026-12-17-202218/L26
- **CLAUDE.md:** ✓ Found (fresh)
- **Git:** clean (0 files), branch: main
- **GitHub CLI:** ✓ Authenticated
- **Blockers:** 0 | **Warnings:** 0
- **Source requirement:** .supervisor/requirements/2026-12-06-090001-review-loop-honours-the-repos-routing.md
- **Base commit:** 55b1e03959de299dc7a943a499b1d76c4de798e4

## Feasibility

| # | Check | Verdict | Detail |
|---|-------|---------|--------|
| 1 | Tech Stack Compatibility | GO | bash 3.2 scripts + markdown prompts + co-located `test-*.sh`, the repo's own stack |
| 2 | Dependency Availability | GO | no new dependency; reuses `run-root.sh` (`lw_run_root`), `resolve-routing.sh`, the driver's `rh_emit` step output |
| 3 | Architecture Fit | GO | follows the dispatcher's existing "resolve HERE, in the checkout that holds `.supervisor/config.json`" pattern (fix floor) and the driver-owned step contract |
| 4 | Scope vs Supervisor Capability | CAUTION | 14–15 files (past the 12-file bound, under 800 changed lines) — two ordered subtasks, split reason `context-bound` |
| 5 | Hard Blockers | CAUTION | the mechanical fix needs 9 paths outside the requirement's Touches (the drain driver, its schema doc, its test runner + one new test part, the evidence file) — recorded for the coordinator's scope re-gate |

**Overall Verdict:** CAUTION

## Task
**Goal:** Make every until-mergeable drain — detached in its own worktree or inline, started by Supervisor step 5.5 or the `gh pr create` hook — resolve the `drain_fix` write seat from the repo's real routing config, hand it to the fix worker mechanically, log it once, and push nothing at all when its regime is review-only.

**Problem Statement:**
An owner who routes code-writing seats to another AI needs the detached review-and-fix loop to use that routing for every fix it pushes, because a PR that says "written by <provider>" must really be, and a routed run must never silently fall back to Claude.
Currently, in the Claude-vs-Grok A/B clone (`~/Documents/work/AI/lw-ab-grok`, PR vikashruhilgit/loomwright#1112), the config routed `drain_fix` to `grok:grok-4.7` (strict), the hook dispatched the drain with `regime=permissive_refused`, and the drain still pushed 3 Claude-written fix commits (`3e452411`, `7ae6262d`, `797ab5e2`).
Success looks like: a routed `drain_fix` resolves the same provider from the drain worktree as from the main checkout, the driver's fix-worker step carries it, one `seat_routing drain_fix provider=… source=… cwd=…` line records it, and a review-only drain cannot push.

**Root cause (established by Launch Pad from the drain's own artefacts — the worker writes it up in the evidence file, AC1):**
1. **The drain never resolved the seat.** The drain's session transcript (`~/.claude/projects/-Users-<name>-Documents-work-AI-lw-ab-grok-review-af4029895414/2403cbbd-2f04-4bb6-a0c0-4d2cd03ad9ec.jsonl`; session cwd `~/Documents/work/AI/lw-ab-grok-review-af4029895414`, the sibling drain worktree) holds 18 Bash calls, none of them `resolve-routing.sh seat drain_fix`, and no fix-worker prompt carries a `Write seat:` line. The seat rule is prose in `skills/review-heal/SKILL.md` §"Seat routing (`drain_fix`)" that the runner read and skipped; the driver's `fix worker` step (`review-heal-next-step.sh`, the `{what: "fix worker",` jq object) carries no seat at all.
2. **Had it resolved, it would have read no config.** `resolve-routing.sh` reads `CFG="$REPO/.supervisor/config.json"` with `REPO="."`; the drain runs in the sibling worktree, and the clone's `.gitignore:85` `.supervisor/*` keeps `.supervisor/config.json` out of every worktree, so it would answer `PROVIDER=claude SOURCE=default`. The clone's config read: `{"seats":{"worker":"grok:grok-4.7","heal_fix":"grok:grok-4.7","drain_fix":"grok:grok-4.7"},"on_unavailable":"strict"}`. The dispatcher already links the worktree to its run root (`run-root.sh mark "$WT_PATH" "${REPO_TOPLEVEL:-$PWD}"`), but the resolver never consults that link.
3. **The review-only regime pushed because the driver at the time ignored it.** The drain ran plugin v18.8.0, whose `review-heal-next-step.sh` recorded `fork` only from `isCrossRepository`; the dispatcher's `LOOMWRIGHT_PR_IS_FORK=1` was exported but unread. Commit `ef751406` (2026-12-08, "drain driver honors the launcher's review-only signal") closed that in the driver, but the push is still prevented only by the driver's step choice — the drain's `--allowedTools` still grants `Bash(git push origin HEAD:<ref>)`, `git commit` and `Edit(./**)` under a review-only regime.
4. **A resolved routed seat could not run in a detached drain anyway.** The drain runs under `--permission-mode dontAsk` (the #1112 transcript shows a plain `printenv` denied), and `DRAIN_SCRIPTS` admits neither `adapters/providers/write-run.sh` (the write-seat launcher) nor `adapters/providers/lens-run.sh` (the read-seat launcher), so a fix worker following a `Write seat:` line would be denied at the launch.

## Acceptance Criteria
- [ ] AC1 — Given the #1112 incident artefacts above, when the work is done, then a committed evidence file `docs/evidence/review-loop-honours-routing.md` names the root cause with evidence — the drain's resolved `drain_fix` seat (never resolved; what the resolver answers from the worktree: `PROVIDER=claude`, `SOURCE=default`), its cwd (the sibling worktree), and the config it read (none: `.supervisor/*` gitignored; the main checkout's routing quoted) — plus the v18.8.0 driver gap and `ef751406`, written with home paths as `~/…` or `/Users/<name>/…` placeholders, and the PR body links to it.
- [ ] AC2 — Given a fixture repo whose `.supervisor/config.json` routes `drain_fix` to a granted, installed stub provider, when `resolve-routing.sh seat drain_fix` runs from the primary checkout and from a linked worktree marked to it with `run-root.sh mark` (the drain worktree shape that both dispatch paths — Supervisor step 5.5 and `hook-dispatch-on-pr-create.sh` — produce, since both run `dispatch-pr-review.sh` from the run root), then both print the same `PROVIDER`, `MODEL` and `SOURCE=config`; an explicit `--repo` naming a marked worktree resolves the same way; an unlinked checkout, a non-repo dir, or a missing `run-root.sh` beside the resolver keeps today's behaviour (the given dir).
- [ ] AC2b — Given that routing and a drain run in the worktree, when the driver (`review-heal-next-step.sh`) reaches its first `fix worker` spawn, then the spawn carries a `write_seat` object (`provider`, `model`, `on_unavailable`, `source`) and the exact `Write seat: …` prompt line from `skills/review-heal/SKILL.md` §"Seat routing (`drain_fix`)", resolved ONCE at `start` and reused every round; with no routing (`PROVIDER=claude`) the step carries no `write_seat` key, so every `fixtures/review-heal-golden/*/expected.out` stays byte-identical; a `strict` seat with an empty `PROVIDER` spawns no fix worker and ends `ESCALATED` through the existing `write_seat_` push-failed branch (same message prefix and `escalation_cause: other`, no new enum value).
- [ ] AC2c — Given a detached drain launched by `dispatch-pr-review.sh` (permission mode `dontAsk`, so only allowlisted tools run, and the general-purpose fix worker inherits that allowlist), when its routed fix worker follows `docs/PROVIDER_ROUTING.md` §"Write seats" (write a prompt file OUTSIDE the checkout, then ONE `write-run.sh … --prompt <file> --out <file outside the checkout>` Bash call) or its routed reviewer runs `lens-run.sh`, then every one of those calls is admitted:
  - `--allowedTools` carries `Bash(bash <DRAIN_SCRIPT_DIR>/adapters/providers/write-run.sh *)` and `Bash(bash <DRAIN_SCRIPT_DIR>/adapters/providers/lens-run.sh *)` (the same anchored-absolute-path form as every `DRAIN_SCRIPTS` entry);
  - the prompt/out files have an admitted home outside the checkout: the dispatcher creates ONE per-dispatch scratch dir with `mktemp -d "${TMPDIR:-/tmp}/loomwright-drain-seat-<PR_HASH_SHORT>-XXXXXX"` before the launch, exports it as `LOOMWRIGHT_DRAIN_SEAT_DIR`, admits it with one absolute-path file rule (`Edit(/<abs dir>/**)` written in Claude Code's absolute-path permission syntax — the worker confirms that syntax against the Claude Code permission-rule docs and pins the exact rendered entry in the shape test), and removes it in the existing EXIT trap after the salvage and before the lock removal; the driver's `write_seat` object names `prompt_file` and `out_file` inside `$LOOMWRIGHT_DRAIN_SEAT_DIR` (an inline drain with the variable unset gets a `mktemp -d` dir from the driver, recorded in its sidecar), and the skill paragraph tells the worker to use exactly those paths;
  - under a review-only regime `write-run.sh` and the scratch-dir rule are dropped with the other write rules (AC3) and `lens-run.sh` stays;
  - a REAL-path dispatcher leg (stub `claude` recording its args, as leg 29) proves a routed, non-review-only dispatch's recorded `--allowedTools` contains both script rules and the scratch-dir rule for the dir that exists at launch, and that the dir is gone after the stub exits.
  Without this, the run-root fix would also turn today's silent Claude fallback for `drain_reviewer`/`fallback_reviewer` into a permission denial.
- [ ] AC3 — Given a review-only regime (`regime=permissive_refused`, or a fork PR), when `dispatch-pr-review.sh` builds the drain's tool permissions, then `--allowedTools` holds no `git push`, no `git commit`, no `git add`, no `Edit(./**)`, no `write-run.sh` and no scratch-dir rule, and `--disallowedTools` carries `Bash(git push:*)` — both the DRY_RUN preview and the REAL launch, the allow list via the one shared `build_allowed_tools` and the deny list via ONE new shared `build_disallowed_tools` (replacing the bare `DISALLOWED_TOOLS` use at both sites; the base constant keeps its value), with the dispatcher's `STATIC constants` comment and its header `PERMISSIONS` prose updated in the same change; a DRY_RUN and a REAL leg each pin the deny entry; and a driver test pins that under `LOOMWRIGHT_PR_IS_FORK=1` the drain issues no `fix worker` step and a fixture bare `origin`'s PR head ref is unchanged after the drain ends (zero pushes).
- [ ] AC4 — Given any drain, when it starts, then exactly one `seat_routing drain_fix provider=<p> source=<config|route|default> cwd=<dir>` line is logged: the driver prints it once at `start` on stderr (every drain, inline or detached; `SOURCE` `config`→`config`, `route_flag`/`flag`→`route`, `default`→`default`; an empty strict `PROVIDER` prints `provider=` empty), and a detached drain's RUN_LOG header carries the same line, resolved by the dispatcher with cwd = the drain worktree after `run-root.sh mark`, so authorship can be read back from the log the owner reads.
- [ ] AC5 — Given the change, when the named suites run, then `bash loomwright/scripts/test-resolve-routing.sh`, `bash loomwright/scripts/test-dispatch-pr-review.sh` and `bash loomwright/scripts/test-review-heal-next-step.sh --all` pass, including the new legs: resolver-from-marked-worktree (AC2), review-only allowlist + RUN_LOG seat line (AC3, AC4), and the new driver part `18-drain-fix-seat` (AC2b, AC3 zero pushes, AC4 stderr line); and `bash scripts/ci-local.sh --affected` passes; `bash scripts/check-version-bump.sh` passes (a `changelog.d/` fragment only — this is a lane PR, it never bumps).

## Scope widening
- loomwright/scripts/review-heal-next-step.sh
- loomwright/scripts/test-review-heal-next-step.sh
- loomwright/scripts/test-review-heal-next-step.d/18-drain-fix-seat.sh
- loomwright/docs/result-schemas/review-heal-next-step.md
- docs/evidence/review-loop-honours-routing.md
- loomwright/scripts/hermetic-test-env.sh
- loomwright/docs/HOOKS.md
- loomwright/docs/vendor-coupling-manifest.json
- loomwright/scripts/fixtures/drain-allowlist-probe.json
- accepted: LP-SCOPE 2026-12-23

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
| resolver | `loomwright/scripts/resolve-routing.sh` (410), `loomwright/scripts/test-resolve-routing.sh` (415) | — | HIGH |
| dispatcher | `loomwright/scripts/dispatch-pr-review.sh` (1312 — the single authority for the drain's launch permissions, scratch dirs and RUN_LOG header; ~50 lines added in `build_allowed_tools`, a new `build_disallowed_tools`, the trap and the header block), `loomwright/scripts/test-dispatch-pr-review.sh` (2749 — the dispatcher's one self-test; new legs appended beside the regime-probe legs 30–36, no new harness) | — | HIGH |
| driver | `loomwright/scripts/review-heal-next-step.sh` (1860 — the single authority for drain steps; ~25 lines in `rh_start` and the `fix worker` emit), `loomwright/scripts/test-review-heal-next-step.sh` (440+ — one `pg_want 18-drain-fix-seat && rh_part …` registration line), `loomwright/docs/result-schemas/review-heal-next-step.md` (116) | `loomwright/scripts/test-review-heal-next-step.d/18-drain-fix-seat.sh` (the new leg's home: the driver suite is already split one part per section, so the new legs go in their own part, never appended to the 2749/1860-line files) | HIGH |
| docs | `loomwright/skills/review-heal/SKILL.md` (623 — the seat paragraph's one home; reworded in place, net size neutral) | `docs/evidence/review-loop-honours-routing.md`, `changelog.d/review-loop-honours-routing.md` | HIGH |
| test env + restated prose (subtask 1) | `loomwright/scripts/hermetic-test-env.sh` (210 — add `LOOMWRIGHT_DRAIN_SEAT_DIR` to the `# <<< session-env-scrub` unset list), `loomwright/docs/HOOKS.md` (163 — the drain-allowlist sentence that restates the allow list: update it for the review-only narrowing and the new rules, or turn it into a pointer to the dispatcher header) | — | HIGH |
| vendor coupling (both subtasks, serialized) | `loomwright/docs/vendor-coupling-manifest.json` (897 — the single allowance authority; subtask 1 re-measures `dispatch-pr-review.sh` / `test-dispatch-pr-review.sh` / `test-resolve-routing.sh`, subtask 2 adds the new part's entry with an `allowance_reasons` line, both with `bash scripts/check-vendor-coupling.sh --print-allowances`) | — | MEDIUM |

> **Validator-owned surfaces:** `scripts/check-vendor-coupling.sh` counts vendor tokens (`.claude/` among them) per tracked path under `loomwright/` against `loomwright/docs/vendor-coupling-manifest.json`; the new part (which builds a scratch `$H/.claude/loomwright/egress.json` like `test-resolve-routing.sh` does) and any new dispatcher/test legs that add tokens need measured allowances. `scripts/check-doc-currency.sh` and `scripts/check-token-budget.sh` scan `loomwright/skills/review-heal/SKILL.md` (budget `.skills["review-heal"]` in `loomwright/docs/prompt-token-budgets.json`); keep the paragraph net-neutral so neither budget file needs an edit. `scripts/check-prompt-history-refs.sh` scans the skill: no history (no PR numbers, dates, incident story) goes into the skill prose — the story lives in the evidence file and the changelog fragment.

**Module layout:** every new responsibility has one home — run-root mapping: `resolve-routing.sh` (410, the one resolver; reuses `run-root.sh`'s `lw_run_root`, never a copy of its logic); review-only permission narrowing: `dispatch-pr-review.sh`'s shared `build_allowed_tools` (no second builder); seat hand-off + `seat_routing` stderr line: the driver's `rh_start`/fix-worker emit (1860, the single drain-step authority); new driver legs: CREATE `18-drain-fix-seat.sh`. No helper is copied by 2+ siblings.

**Total estimated files:** 11 modify + 3 create (14 — past the 12-file single-worker bound, so the work splits in two ordered subtasks: `context-bound`)

## Touched-file invariants

> Grounded at base `55b1e03959de299dc7a943a499b1d76c4de798e4`. Every worker re-checks the entries for the files in its lanes before hand-back.

- **`loomwright/scripts/resolve-routing.sh`** — keep: `set -u`; the header's `Read-only: writes nothing. bash 3.2 + BSD userland safe.`; the six-line output `KEY=VALUE lines, always all six, in this order` (no seventh key — the `seat_routing` line is the caller's, never the resolver's); exit 0 for every known subcommand (`a refusal is a REASON, not a failure`); fail CLOSED to Claude on malformed config (`config_unparseable`); consent read with `cd "$REPO"` then `EGRESS_RESOLVER` (the grants are keyed by the origin slug, which a linked worktree shares). reuse: `SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"` to find `run-root.sh` beside it, and `lw_run_root` from `run-root.sh` (sourceable) — never re-implement the link read. mirror: `run-root.sh`'s `lw_run_root` contract (`No link file => prints T, return 0`; dangling ⇒ `run_root_link_dangling: <R>` on stderr, return 3 — keep the given dir then, so a dangling link degrades to today's behaviour and the AC4 line shows `cwd`/`source`). Fail-safe when `run-root.sh` is absent: three suites copy the resolver alone into a scratch plugin tree (`cp "$SRC_ROUTING" "$SRC_EGRESS" "$PLUGIN/scripts/"` in `test-resolve-routing.sh`; also `test-setup-routing.sh`, `test-setup-status.sh`), so a missing or unsourceable `run-root.sh` must leave `REPO` as given. pinned by: `test-resolve-routing.sh`, `test-setup-routing.sh`, `test-setup-status.sh`, `test-lane-ended.sh`, `test-supervisor-next-step.sh` (each greps `resolve-routing.sh`), and `loomwright/scripts/adapters/providers/test-lens-roles.sh` (`ROUTING="$HERE/../../resolve-routing.sh"`, plus its missing-resolver fail-closed leg) — re-run all six before hand-back.
- **`loomwright/scripts/hermetic-test-env.sh`** — keep: the closed scrub list between its markers ending `# <<< session-env-scrub`, whose comment says `add the new name here, never a skip there` (`test-hermetic-session-env.sh` checks every exported `LOOMWRIGHT_*` name is listed); add `LOOMWRIGHT_DRAIN_SEAT_DIR` beside `LOOMWRIGHT_PR_IS_FORK LOOMWRIGHT_PR_HEAD_REF`.
- **`loomwright/docs/HOOKS.md`** — the sentence that restates the drain allow list (`the push rule is exact`) — update in the same change as the dispatcher (house rule: restating copy moves with its authority), or replace it with a pointer to the dispatcher header's `PERMISSIONS` block.
- **`loomwright/docs/vendor-coupling-manifest.json`** — keep: per-path allowances measured, never guessed (`bash scripts/check-vendor-coupling.sh --print-allowances`), each raised or new entry with its `allowance_reasons` line; sibling parts are listed one per file (e.g. `test-review-heal-next-step.d/11-claim.sh`).
- **Permission-rule evidence:** `loomwright/scripts/fixtures/drain-allowlist-probe.json` (cited in the dispatcher header and before `DRAIN_SCRIPTS`, and by `test-dispatch-pr-review.sh` leg 28) is the in-repo record of which rule forms the drain CLI matches — use it for the absolute-path `Edit(` scratch-dir rule; when that shape is not recorded yet, probe it once the same way and extend the fixture (worker lanes include the fixture).
- **`loomwright/scripts/dispatch-pr-review.sh`** — keep: always exit 0 (a dispatcher refusal is a `log` line plus a marker or none, never a non-zero exit); the ordering `ONLY after worktree+header` (the `# ---- ⑥ write the durable marker` block); the EXIT-trap order `salvage -> worktree removal -> \`rm -rf "$_lock"\` LAST` (`ORDER INSIDE THE TRAP IS LOAD-BEARING`) — the new seat scratch dir is removed after the worktree removal and before the lock; a failed `mktemp -d` is one `log` line, and the dispatch then goes on with no scratch-dir rule and no `LOOMWRIGHT_DRAIN_SEAT_DIR` (a routed write seat then fails its launch visibly as `write_seat_failed`, never a silent Claude write); the `PERMISSION_MODE / DISALLOWED_TOOLS are STATIC constants` comment and the header `PERMISSIONS — pinned, never inherited` block describe the lists — update both in the same change (house rule: a restating copy moves with its authority); the run-root mark block `RUN_ROOT_SH="$(dirname "$0")/run-root.sh"` stays BEFORE `# ---- ⑤ write the RUN_LOG header` (the new seat line resolves from the worktree after the mark); the header write is one `{ … } > "$RUN_LOG_ABS"` group whose failure tears down the worktree + lock — the seat line goes inside that group so a failed resolve never splits the header. reuse: `build_allowed_tools` — `by ONE shared function (build_allowed_tools) so BOTH invocation sites` — the review-only narrowing lives inside it (a parameter or the `REGIME_REFUSED`/`IS_FORK` globals), never a second builder; the `log()` helper. mirror: the env export predicate `if [ "$IS_FORK" = "true" ] || [ "$REGIME_REFUSED" -eq 1 ]; then` — the allowlist narrowing uses the same predicate on the REAL path; on the DRY_RUN path `IS_FORK` is not yet read (`IS_FORK=""` is set after the dry-run short-circuit), so DRY_RUN narrows on `REGIME_REFUSED` alone, exactly like its `LOOMWRIGHT_PR_IS_FORK=1` preview. fired by: Supervisor step 5.5 and `hook-dispatch-on-pr-create.sh` (`DISPATCHER="$SCRIPT_DIR/dispatch-pr-review.sh"`, run from `lw_session_run_root`). pinned by: `test-dispatch-pr-review.sh` leg 28 `Bash(git push origin HEAD:HEAD_REF),` and the `push-not-exact` check (non-review-only runs must keep the exact push rule), legs 30/33/36 `regime=permissive_refused`.
- **`loomwright/scripts/review-heal-next-step.sh`** — keep: the schema doc's `The driver never merges, approves or pushes. The one push it hands out is the fix worker's regular push.`; `rh_launcher_review_only() { [ "${LOOMWRIGHT_PR_IS_FORK:-}" = 1 ]; }` and `st_set fork_source launcher` (the review-only branch stays mechanical); the `write_seat_` failure branch `elif [ "${pf#write_seat_}" != "$pf" ]; then` is the ONE escalation path for a seat failure (reuse it for the strict-empty case, no new message slug). reuse: `rh_emit` for the step, `st_set`/`st` for the once-per-drain resolution (resolve at `start`, store in the sidecar, read back each round — never re-resolve); call the resolver through a NEW test seam `RH_ROUTING_CMD` (default `bash $HERE/resolve-routing.sh`), the same pattern as the existing `RH_WAIT_CMD` / `RH_GUARD_CMD` / `RH_TRUSTED_ROOT_CMD` seams, and scrub it in `drv()` like them. mirror: the exact prompt line in `skills/review-heal/SKILL.md` §"Seat routing (`drain_fix`)" (`Write seat: <PROVIDER>[:<MODEL>] (seat drain_fix, on_unavailable <ON_UNAVAILABLE>). …`) — the driver emits it verbatim from one place; the skill paragraph then points at the step field instead of restating the procedure. Golden outputs: `fixtures/review-heal-golden/*/expected.out` compare stdout byte-for-byte, so `write_seat` appears only when `PROVIDER` is not `claude`, and the `seat_routing` line goes to stderr. pinned by: `test-review-heal-next-step.sh` parts `01-golden`, `04-enums`, `07-branches` (`B: LOOMWRIGHT_PR_IS_FORK=1 on a same-repo PR`), `14-prose-pins`, `15-mutants`.
- **`loomwright/scripts/test-review-heal-next-step.sh`** + the new part — keep: parts register as `pg_want <part> && rh_part <part> && . "$RH_D/<part>.sh"` and run as pool groups (`part-groups-lib.sh`; `Default: group 1; --group <g>; --all`) — place the new part in a group whose runtime stays under the per-test cap; the env convention `the launcher's review-only signal: never inherited from the suite's own env; a leg sets DRV_PR_IS_FORK` (use `DRV_PR_IS_FORK`, and scrub any routing env the same way — lesson ef916b74: `env -u` the gating flag). reuse: `setup_case`, `drv`, the stubbed `gh` and `comments.log` from `00-defs.sh`; for the routed provider, a stub provider table entry + PATH stub + user-scope grants the way `test-resolve-routing.sh` builds them (scratch HOME, never the operator's `egress.json`).
- **`loomwright/scripts/test-resolve-routing.sh` / `loomwright/scripts/test-dispatch-pr-review.sh`** — keep: `ISOLATION: the resolver runs from a COPY of the scripts in a scratch plugin tree` (copy `run-root.sh` into the scratch tree for the new leg only, so the existing legs still prove the absent-`run-root.sh` fallback); no network, `gh` PATH-stubbed (lesson 34e7c865). reuse in the dispatcher test: `fresh_git_repo`, `permissive_home`, `run_real`, `expected_wt_path`, `FX_CLAUDE_LOG`, `wait_for_no_worktree`. Leg 28's allowlist-shape checks must stay green with the new entries: no `${` in a rule (`unexpanded-variable`), no literal `*` before `:*`, and every entry anchored as `Bash(bash $HERE/<path> *)`. Note its drift guard (`grep -ohE 'scripts/[a-z0-9_-]+\.(sh|py)'` over `skills/review-heal/*.md` + `agents/review-pr.md`) cannot see a nested `scripts/adapters/providers/<x>.sh` path — that blind spot is why the missing `write-run.sh`/`lens-run.sh` rules went unnoticed; the new explicit AC2c leg is the pin (record the blind spot in the evidence file; widening the guard's regex is optional and must keep `EXEMPT28` unchanged).
- **`loomwright/skills/review-heal/SKILL.md`** — keep: `**Seat routing (\`drain_fix\`).**` heading text and `It never inherits the worker seat's provider.`; the `WRITE_SEAT_FAILED` / `WRITE_SEAT_TAMPERED` lines and the `{"pushed": false, "push_failed": "write_seat_failed:<status> — <notes>"}` answer shape; `the fix worker, the push and every PR write stay on the Claude main thread` in the `drain_reviewer` paragraph. Size: `.skills["review-heal"]` token budget — reword in place (the driver now owns "resolve once" and hands `write_seat` with its `prompt_file`/`out_file`, which the paragraph tells the worker to use instead of choosing its own paths), net-neutral.

## Closed enumerations touched

> Sibling grep at base `55b1e03959de299dc7a943a499b1d76c4de798e4`: `grep -rnF 'fix_the_class' --exclude=CHANGELOG.md .` → 8 hits in 7 files (excluding `.supervisor/` run logs).

- **`write_seat`** (a new optional key of the `fix worker` step; sibling: `fix_the_class`) — must be named in:
  - `loomwright/docs/result-schemas/review-heal-next-step.md` — the `"fix worker"` row's key list (`` `fix_the_class` (the anti-churn trip's one deep "fix-the-class" pass), `push`, `marker` ``) — extend: `write_seat`? (`{provider, model, on_unavailable, source, prompt_file, out_file}`, present only when the seat is routed) and its prompt line.
  - `loomwright/docs/result-schemas/review-heal-next-step.md` — the `churn` row — no change: it names `fix_the_class` as the anti-churn trip's output, not as a key list.
  - `loomwright/scripts/review-heal-next-step.sh` — the `{what: "fix worker",` jq object — extend (the producer).
  - `loomwright/scripts/fixtures/review-heal-golden/{bound-hit-escalated,fallback-once-per-run,sub-floor-converged-ready,fix-round-pushed}/expected.out` — golden stdout of unrouted drains — no change: `write_seat` is omitted when `PROVIDER=claude`, and these fixtures carry no routing.
  - `docs/evidence/as12-review-heal-drain-run.md` — a historical quoted run — no change: frozen evidence, not a key list.
- **`seat_routing drain_fix provider=<p> source=<s> cwd=<dir>`** (a new line form; sibling form `seat_routing <id> provider=<p> reason=<r>`) — `grep -rnF 'seat_routing drain_fix' --exclude=CHANGELOG.md .` → 1 hit: `loomwright/skills/review-heal/SKILL.md` (the fallback line) — extend: the drain_fix paragraph names the resolution line once. `loomwright/docs/PROVIDER_ROUTING.md` (`seat_routing <id> provider=<p> reason=<r>`) — no change: it documents the per-fallback line, which keeps its form; the resolution line is drain-only and its one home is the review-heal skill paragraph.

- **`18-drain-fix-seat`** (a new driver test part; sibling: `17-trusted-root`) — `grep -rnF '17-trusted-root' loomwright/scripts/test-review-heal-next-step.sh` → 3 hits — must be named in:
  - `loomwright/scripts/test-review-heal-next-step.sh` — `RH_PARTS="01-golden … 17-trusted-root"` (the closed part list `pg_select` reads) — extend.
  - `loomwright/scripts/test-review-heal-next-step.sh` — `RH_GROUPS="1=… 2=07-branches …"` (the closed pool-group map) — extend: add the part to group `2` (today `07-branches` alone, its nearest sibling).
  - `loomwright/scripts/test-review-heal-next-step.sh` — the `pg_want 17-trusted-root && rh_part 17-trusted-root && . "$RH_D/17-trusted-root.sh"` registration line — extend with the matching line for the new part.
- **`LOOMWRIGHT_DRAIN_SEAT_DIR`** (a new launcher env var; sibling: `LOOMWRIGHT_PR_IS_FORK`) — `grep -rnF 'LOOMWRIGHT_PR_IS_FORK' loomwright/scripts/hermetic-test-env.sh loomwright/scripts/test-review-heal-next-step.sh` — must be named in:
  - `loomwright/scripts/hermetic-test-env.sh` — the `# <<< session-env-scrub` unset list — extend (subtask 1).
  - `loomwright/scripts/test-review-heal-next-step.sh` — `drv()`'s env handling (`never inherited from the suite's own env`) — extend: scrub it, and let a leg set it explicitly (subtask 2).
- **`RH_ROUTING_CMD`** (a new driver test seam; sibling: `RH_TRUSTED_ROOT_CMD`) — `grep -rnF 'RH_TRUSTED_ROOT_CMD' loomwright/scripts` → its default in `review-heal-next-step.sh` and its scrub in `test-review-heal-next-step.sh`'s `drv()` — extend both.

## Pin mutations

| Pin | Mutation (one line, applied to the code the pin protects) |
|-----|-------------------------------------------------------------|
| `test-resolve-routing.sh` — new leg "drain_fix from a marked worktree resolves the run root's config" | delete the line in `loomwright/scripts/resolve-routing.sh` that replaces `REPO` with its `lw_run_root` answer ⇒ the worktree resolves `SOURCE=default`, red |
| `test-resolve-routing.sh` — existing legs (scratch tree without `run-root.sh`) | make the `run-root.sh` source unconditional in `loomwright/scripts/resolve-routing.sh` ⇒ the scratch-tree legs error, red (proves the fallback is pinned) |
| `test-dispatch-pr-review.sh` — new leg "review-only allowlist has no push/commit/add/Edit and disallows `Bash(git push:*)`" (DRY_RUN permissive + REAL permissive) | delete the review-only branch inside `build_allowed_tools` in `loomwright/scripts/dispatch-pr-review.sh` ⇒ `Bash(git push origin HEAD:` reappears, red |
| `test-dispatch-pr-review.sh` — new leg "normal dispatch allowlists `adapters/providers/write-run.sh` and `adapters/providers/lens-run.sh` by absolute path" | delete `adapters/providers/write-run.sh` from `DRAIN_SCRIPTS` in `loomwright/scripts/dispatch-pr-review.sh` ⇒ red |
| `test-dispatch-pr-review.sh` — new REAL leg "routed dispatch admits the seat scratch dir, and the dir is removed at exit" | delete the scratch-dir `Edit(` rule from `build_allowed_tools` in `loomwright/scripts/dispatch-pr-review.sh` ⇒ red; delete its `rm -rf` in the EXIT trap ⇒ red |
| `test-dispatch-pr-review.sh` — new DRY_RUN + REAL legs "review-only deny list carries `Bash(git push:*)`" | delete the review-only branch inside `build_disallowed_tools` in `loomwright/scripts/dispatch-pr-review.sh` ⇒ red |
| `test-dispatch-pr-review.sh` — leg 28 `push-not-exact` (unchanged pin, re-checked) | flip the review-only predicate to always-true in `loomwright/scripts/dispatch-pr-review.sh` ⇒ a normal dispatch loses its push rule, red |
| `test-dispatch-pr-review.sh` — new leg "RUN_LOG header carries one `seat_routing drain_fix provider=<stub> source=config cwd=<worktree>` line" | delete the `seat_routing drain_fix` printf in the RUN_LOG header group of `loomwright/scripts/dispatch-pr-review.sh` ⇒ red |
| `test-review-heal-next-step.d/18-drain-fix-seat.sh` — "routed seat ⇒ fix worker step carries `write_seat`" | delete the `write_seat` merge in the `fix worker` jq object of `loomwright/scripts/review-heal-next-step.sh` ⇒ red |
| `test-review-heal-next-step.d/18-drain-fix-seat.sh` — "resolved once at start" | move the resolve call from `rh_start` into the fix-worker emit in `loomwright/scripts/review-heal-next-step.sh` (a counting `resolve-routing.sh` stub records >1 call) ⇒ red |
| `test-review-heal-next-step.d/18-drain-fix-seat.sh` — "strict empty PROVIDER ⇒ no fix worker, ESCALATED `push_failed — write_seat_failed:…`" | delete the strict-empty guard before the fix-worker emit in `loomwright/scripts/review-heal-next-step.sh` ⇒ a fix worker is spawned, red |
| `test-review-heal-next-step.d/18-drain-fix-seat.sh` — "`LOOMWRIGHT_PR_IS_FORK=1` ⇒ no fix worker and fixture origin head unchanged" | delete `st_set fork true; st_set fork_source launcher` in `loomwright/scripts/review-heal-next-step.sh` ⇒ a fix worker step is issued, red |
| `test-review-heal-next-step.d/18-drain-fix-seat.sh` — "one `seat_routing drain_fix` stderr line at start" | delete the `seat_routing drain_fix` stderr printf in `loomwright/scripts/review-heal-next-step.sh` ⇒ red |

## Subtask Structure

| # | Title | Acceptance Criteria Subset | Est. Files (modify/create) | Skills | Status |
|---|-------|---------------------------|---------------------------|--------|--------|
| 1 | Launcher side: the resolver follows the run-root link; the dispatcher admits the routed seat, narrows review-only drains, logs the seat in the RUN_LOG header | AC2, AC2c, AC3 (dispatcher half: allow/deny lists + DRY_RUN/REAL legs), AC4 (RUN_LOG header half), AC5 (`test-resolve-routing.sh`, `test-dispatch-pr-review.sh`, `test-lens-roles.sh`, `test-hermetic-session-env.sh`) | 7 modify, 0 create (+ the probe fixture if extended) | `skills/review-heal/SKILL.md`, `skills/unit-testing/SKILL.md` | LAUNCHABLE |
| 2 | Driver side: the drain driver resolves `drain_fix` once, hands it in the fix-worker step, logs it, and a review-only drain makes zero pushes; skill/schema/evidence/changelog | AC1, AC2b, AC3 (driver zero-push leg), AC4 (driver stderr half), AC5 (`test-review-heal-next-step.sh --all`, `ci-local.sh --affected`, `check-version-bump.sh`) | 5 modify, 3 create | `skills/review-heal/SKILL.md`, `skills/unit-testing/SKILL.md` | BLOCKED (by #1) |

### Subtask Contracts

```yaml
# Subtask 1 — launcher side (LAUNCHABLE)
provides:
  - {kind: "symbol", path: "loomwright/scripts/resolve-routing.sh", name: "lw_run_root"}
  - {kind: "symbol", path: "loomwright/scripts/dispatch-pr-review.sh", name: "build_disallowed_tools"}
  - {kind: "symbol", path: "loomwright/scripts/dispatch-pr-review.sh", name: "LOOMWRIGHT_DRAIN_SEAT_DIR"}
  - {kind: "symbol", path: "loomwright/scripts/dispatch-pr-review.sh", name: "adapters/providers/write-run.sh"}
  - {kind: "symbol", path: "loomwright/scripts/dispatch-pr-review.sh", name: "seat_routing drain_fix"}
  - {kind: "symbol", path: "loomwright/scripts/dispatch-pr-review.sh", name: "Bash(git push:*)"}
  - {kind: "symbol", path: "loomwright/scripts/hermetic-test-env.sh", name: "LOOMWRIGHT_DRAIN_SEAT_DIR"}
requires: []
lanes:
  - "loomwright/scripts/resolve-routing.sh"
  - "loomwright/scripts/test-resolve-routing.sh"
  - "loomwright/scripts/dispatch-pr-review.sh"
  - "loomwright/scripts/test-dispatch-pr-review.sh"
  - "loomwright/scripts/hermetic-test-env.sh"
  - "loomwright/docs/HOOKS.md"
  - "loomwright/docs/vendor-coupling-manifest.json"
  - "loomwright/scripts/fixtures/drain-allowlist-probe.json"
external_requires:
  - "Claude Code permission-rule syntax for an absolute-path Edit rule (verified against loomwright/scripts/fixtures/drain-allowlist-probe.json or a one-time probe)"

# Subtask 2 — driver side (BLOCKED by #1)
provides:
  - {kind: "file", path: "docs/evidence/review-loop-honours-routing.md"}
  - {kind: "file", path: "changelog.d/review-loop-honours-routing.md"}
  - {kind: "file", path: "loomwright/scripts/test-review-heal-next-step.d/18-drain-fix-seat.sh"}
  - {kind: "symbol", path: "loomwright/scripts/review-heal-next-step.sh", name: "write_seat"}
  - {kind: "symbol", path: "loomwright/scripts/review-heal-next-step.sh", name: "RH_ROUTING_CMD"}
  - {kind: "symbol", path: "loomwright/scripts/review-heal-next-step.sh", name: "seat_routing drain_fix"}
  - {kind: "symbol", path: "loomwright/docs/result-schemas/review-heal-next-step.md", name: "write_seat"}
  - {kind: "symbol", path: "loomwright/scripts/test-review-heal-next-step.sh", name: "18-drain-fix-seat"}
requires:
  - {from: "1", kind: "symbol", path: "loomwright/scripts/resolve-routing.sh", name: "lw_run_root"}
  - {from: "1", kind: "symbol", path: "loomwright/scripts/dispatch-pr-review.sh", name: "LOOMWRIGHT_DRAIN_SEAT_DIR"}
lanes:
  - "loomwright/scripts/review-heal-next-step.sh"
  - "loomwright/scripts/test-review-heal-next-step.sh"
  - "loomwright/scripts/test-review-heal-next-step.d/18-drain-fix-seat.sh"
  - "loomwright/docs/result-schemas/review-heal-next-step.md"
  - "loomwright/skills/review-heal/SKILL.md"
  - "loomwright/docs/vendor-coupling-manifest.json"
  - "docs/evidence/review-loop-honours-routing.md"
  - "changelog.d/review-loop-honours-routing.md"
external_requires: []
```

## Context Pack

### Pack 1
- check: bash loomwright/scripts/test-resolve-routing.sh && bash loomwright/scripts/test-dispatch-pr-review.sh && bash loomwright/scripts/adapters/providers/test-lens-roles.sh
- loomwright/scripts/resolve-routing.sh:146-150 — `REPO="."` default the run-root mapping replaces
- loomwright/scripts/resolve-routing.sh:226-232 — `CFG="$REPO/.supervisor/config.json"`, the config read that misses in a worktree
- loomwright/scripts/dispatch-pr-review.sh:316-324 — `STATIC constants` comment and `DISALLOWED_TOOLS` (becomes `build_disallowed_tools`)
- loomwright/scripts/dispatch-pr-review.sh:371-371 — `DRAIN_SCRIPTS` (add the two provider launchers)
- loomwright/scripts/dispatch-pr-review.sh:407-429 — `build_allowed_tools`, the one shared permission builder (review-only narrowing goes here)
- loomwright/scripts/dispatch-pr-review.sh:971-1012 — run-root mark, then the RUN_LOG header group (seat line goes inside it)
- loomwright/scripts/dispatch-pr-review.sh:1114-1131 — the review-only env predicate to mirror
- loomwright/scripts/hermetic-test-env.sh:91-96 — the session-env scrub list
- loomwright/scripts/test-dispatch-pr-review.sh:1141-1190 — leg 28 allowlist-shape checks and drift guard
- loomwright/scripts/test-dispatch-pr-review.sh:1241-1305 — regime-probe legs 30–33 (DRY_RUN and REAL permissive fixtures)
- loomwright/docs/PROVIDER_ROUTING.md:150-156 — §"Write seats" prepare/launch steps the fix worker follows

### Pack 2
- check: bash loomwright/scripts/test-review-heal-next-step.sh --all
- loomwright/scripts/review-heal-next-step.sh:714-740 — `rh_start`: fork / `fork_source launcher`; resolve the seat once here
- loomwright/scripts/review-heal-next-step.sh:1312-1338 — the `fix worker` emit (add `write_seat`; strict-empty guard before it)
- loomwright/scripts/review-heal-next-step.sh:1366-1373 — the `write_seat_` escalation branch to reuse
- loomwright/scripts/test-review-heal-next-step.d/07-branches.sh:29-41 — the `DRV_PR_IS_FORK` review-only leg to model the new part on
- loomwright/scripts/test-review-heal-next-step.sh:179-180 — `RH_PARTS` / `RH_GROUPS`, the closed part list and group map
- loomwright/scripts/test-review-heal-next-step.sh:424-440 — part registration lines
- loomwright/skills/review-heal/SKILL.md:505-505 — the `drain_fix` seat paragraph to reword (driver hands the seat in the step)
- loomwright/docs/result-schemas/review-heal-next-step.md:44-44 — the `"fix worker"` key list

## Parallelism Analysis

### Dependency Graph
```
Subtask 1 ──→ Subtask 2
```

### File Overlap Matrix

| Group A | Group B | Overlapping Files | Serialize? |
|---------|---------|-------------------|------------|
| Subtask 1 | Subtask 2 | `loomwright/docs/vendor-coupling-manifest.json` | YES (already ordered by `requires`) |

### Batch Plan
- **Batch 1:** Subtask 1
- **Batch 2:** Subtask 2 (after Subtask 1)
- **Recommended workers:** 1
- **Estimated batches:** 2

## Skill References

| Subtask | Skills |
|---------|--------|
| 1 | `skills/review-heal/SKILL.md`, `skills/unit-testing/SKILL.md` |
| 2 | `skills/review-heal/SKILL.md`, `skills/unit-testing/SKILL.md` |
## Risk Assessment

| Risk | Impact | Mitigation |
|------|--------|------------|
| The absolute-path file rule for the seat scratch dir is written in a syntax the CLI does not match (a rule that matches nothing denies the prompt write, and the routed fix ends `write_seat_failed`) | MEDIUM | Read `loomwright/scripts/fixtures/drain-allowlist-probe.json` (the in-repo record of matched rule forms) and Claude Code's permission docs before writing the rule; extend the probe fixture when the shape is new; pin the exact rendered entry in the REAL leg; a wrong rule fails visibly (strict: ESCALATED; fallback: one `seat_routing … reason=` line), never a silent Claude write |
| Feasibility (Phase 2.5): 9 paths outside the requirement's Touches (driver, its schema doc, its test runner + new part, evidence file, the test-env scrub list, the HOOKS.md allowlist sentence, the vendor-coupling manifest, the allowlist probe fixture) | MEDIUM | Recorded under `## Scope widening` (`decision: pending-coordinator`) for the coordinator's re-gate; each serves an AC (AC2b/AC3/AC4 need the driver to carry the seat mechanically; AC1's evidence must be a committed file, Criterion 20) |
| Golden fixtures break if `write_seat` or the `seat_routing` line reaches stdout of an unrouted drain | HIGH | Omit `write_seat` when `PROVIDER=claude`; print `seat_routing` on stderr; run part `01-golden` first |
| Sourcing `run-root.sh` unconditionally breaks three suites that copy only the resolver into a scratch tree | HIGH | Source it only when readable beside the resolver; the existing legs then pin the fallback (Pin mutations row 2) |
| A dangling run-root link silently falls back to the worktree dir (`SOURCE=default`) | MEDIUM | Keep `run-root.sh`'s stderr `run_root_link_dangling` line; the AC4 line records `cwd`/`source`, so a mis-resolution is visible in the RUN_LOG header |
| Narrowing the review-only allowlist removes a tool the review-only path needs | MEDIUM | The review-only path only posts `gh pr comment` and runs plugin scripts — both stay allowed; the leg 33 REAL fixture plus the driver part prove it still ends ESCALATED `fork_no_push` with its comment |
| `skills/review-heal/SKILL.md` grows past its token budget or gains a history reference | LOW | Reword in place, net-neutral; story goes to the evidence file + fragment; run `scripts/check-token-budget.sh` and `scripts/check-prompt-history-refs.sh` (both in `ci-local.sh --affected`'s early set) |
| The new driver part pushes a pool group past the per-test cap | LOW | Register it in the lightest group; keep the part to the legs listed in Pin mutations |
| Evidence file carries an absolute home path and trips the trail-push scrub | MEDIUM | Write `~/…` or `/Users/<name>/…` placeholders only |

## Configuration
- **Workers:** 1
- **Mode:** sequential
- **Estimated batches:** 2
- **Base Branch:** main
- **Split reason:** context-bound

## Handoff
```
/supervisor job: .supervisor/jobs/pending/2026-12-23-review-loop-honours-the-repos-routing.md
```

## Outcome
- **Status:** completed
- **Completed:** 2026-12-24T05:03:44Z
- **PR:** https://github.com/vikashruhilgit/loomwright/pull/1306
- **Branch:** feature/review-loop-honours-the-repos-routing
- **Files changed:** 17
- **Heal loop ran:** true
- **Heal decision:** PASS
- **Heal iterations:** 3
- **Red team advisory:** disabled
- **Until-mergeable dispatched:** false
- **Test guard:** armed
- **Summary:** Every until-mergeable drain now resolves the drain_fix seat from the repo's routing (resolver follows the run-root link from a marked worktree), the driver hands it to the fix worker as write_seat and logs one seat_routing line, the dispatcher admits the provider launchers and a per-dispatch seat scratch dir, and a review-only drain holds no write rule and denies git push. Phase 4.5: 3 fix rounds (7 findings fixed), final-fix verification passed; ground truth 2/2.

## Not verified
- **A live detached drain whose routed fix worker writes into LOOMWRIGHT_DRAIN_SEAT_DIR and runs write-run.sh** — needs a granted provider and a real PR; only stub launches observed (subtask 1, subtask 2)
- **A routed drain_reviewer/fallback_reviewer via lens-run.sh in a detached drain** — lens-run.sh needs --diff/--prompt files the runner cannot write; documented as an honest limit (subtask 1)
- **review-pr-runner passing write_seat.prompt_line into the fix worker's prompt** — the runner follows skill prose; no validator checks it (subtask 2)
