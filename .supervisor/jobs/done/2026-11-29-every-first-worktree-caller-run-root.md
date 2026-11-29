# Supervisor Job: Every other first-worktree caller uses the run root

## Environment
- **Project:** ~/orca/workspaces/ai-agent-manager/puffin
- **CLAUDE.md:** ✓ Found (fresh)
- **Git:** clean (0 files), branch: automate/a2-run-root-callers
- **GitHub CLI:** ✓ Authenticated
- **Blockers:** 0 | **Warnings:** 2 (one prunable worktree registered on the repo; the source requirement is gitignored run history synced through the metadata branch, so its provenance is the metadata branch, not a commit on `main`)
- **Source requirement:** .supervisor/requirements/2026-11-28-105408-every-first-worktree-caller-uses-the-run-root.md
- **Base commit:** bc264937cdc7ed4073505e79156270ce345846a2

## Feasibility

| # | Check | Verdict | Detail |
|---|-------|---------|--------|
| 1 | Tech Stack Compatibility | GO | bash 3.2 scripts and bash test suites, the repo's own stack |
| 2 | Dependency Availability | GO | Part A1's resolver `loomwright/scripts/run-root.sh` (`lw_run_root`, `lw_repo_main`, `lw_repo_run_roots`) is on `main` at the base commit (#1016) |
| 3 | Architecture Fit | GO | A1 already moved the state/log/ledger writers onto `lw_run_root`; this applies the same rule to the remaining callers |
| 4 | Scope vs Supervisor Capability | CAUTION | 10 scripts change plus about 10 test files, a changelog fragment and an evidence file (over 12 files), so the `context-bound` split applies: 4 subtasks |
| 5 | Hard Blockers | GO | none |

**Overall Verdict:** CAUTION

## Task
**Goal:** Every script that picks "its" checkout by reading the first entry of `git worktree list --porcelain` uses Part A1's resolver instead. The state location comes from `lw_run_root`, repo identity comes from `lw_repo_main`, and a static check pins `run-root.sh` as the only first-entry reader under `loomwright/scripts/`.

**Problem Statement:**
The owner, running Loomwright from a linked worktree, needs every remaining script to act on that worktree's `.supervisor/`, because today these scripts reach into the primary checkout.
Currently `automate-helpers.sh meta-entry` (`_meta_root` in `automate-helpers.d/meta.sh`) and `meta-sync.sh` (default `--root`) pull the metadata branch into the primary checkout. That was observed on 2026-11-28 from the linked worktree `yellowtail`. `guard-arm.sh`, `session-resume.sh`, `notify-desktop.sh`, `send-telemetry.sh` and `worktree-audit.sh` take their host-mode state dir or log dir from the first entry. `host-mode.sh` hashes the first entry as the repo key. `automate-trail.d/sweep.sh` and `janitor-report.sh` find the primary through `--git-common-dir/..` and read `.supervisor/` and `<primary>-lanes/` there, although A1 now puts a linked-worktree run's state and lanes under that worktree.
Success looks like this: the scratch-repo replay of the incident writes the managed files into the linked worktree and nothing into the primary, the static leg finds no first-entry reader outside `run-root.sh`, and every run in the primary checkout behaves byte-identically.

## Acceptance Criteria

**Happy path**
- [ ] AC1 — Given a run in a linked worktree in branch mode, when `automate-helpers.sh meta-entry` runs with no `--root`, then it pulls into that worktree (its managed `.supervisor/automate/` files change) and the primary checkout's managed files and `<gitdir>/meta-base` are untouched. A new leg in `test-automate-helpers.d/12-meta.sh` asserts this from a scratch linked worktree. The same holds for `meta-sync.sh pull` with no `--root` (new leg in `test-meta-sync.d/02-guards-mode-base.sh`), and `session-resume.sh`'s `meta_branch_hint_line` reads the same root meta-sync resolves (new leg in `test-session-resume.sh`).
- [ ] AC2 — Given each script listed in the requirement's Touches, when it runs from a linked worktree that holds a run, then it acts on (or reports on) that worktree's `.supervisor/`, never another checkout's. For the 6 changed scripts whose result can change (`meta.sh`, `meta-sync.sh`, `session-resume.sh`'s `meta_branch_hint_line`, `guard-arm.sh`'s off-mode `trace_log_dir`, `sweep.sh`, `janitor-report.sh`), a test leg per script proves it from a scratch linked worktree. Each leg turns red on its pin mutation. `host-mode.sh` gets a leg asserting that the primary and a linked worktree still hash to the same D1 gate root. For the host-mode-only swaps (`notify-desktop.sh`'s `_nd_main`, `send-telemetry.sh`'s `_st_main`, `worktree-audit.sh`'s `wta_state_dir` `main=`, `session-resume.sh`'s `_sr_main`), host-mode `lw_state_dir` returns `$LOOMWRIGHT_HOST_STATE_DIR` whatever root it gets. So these swaps cannot change behaviour; they exist so that AC5's static leg passes. Their legs assert that, from a linked worktree, the host state dir is unchanged (identical to the primary's), and AC5's leg-18 mutation control is the pin that turns red for them. For the 5 Touches scripts that already resolve their own checkout (`automate-trail.d/closeout.sh`, `automate-lanes.d/park-leaks.sh`, `migrate-branch-mode.sh`, `propose-domain.sh`, `prove-rule-check.sh`), a committed evidence file `docs/evidence/every-first-worktree-caller-run-root.md` holds one row per script with the deciding line quoted (for example `ROOT="$(git rev-parse --show-toplevel 2>/dev/null)"`) and the verdict `already run-root-correct — no change`. The PR body links to that file.
- [ ] AC3 — Given the scripts whose job is to list every worktree (`janitor-report.sh`, `worktree-audit.sh`, `automate-trail.d/sweep.sh`, `automate-lanes.d/park-leaks.sh`), when they run, then they still list all worktrees and keep git-object operations (branch list and delete, `worktree remove`, base resolution, the `<primary>-*` sibling scan) on the primary. Only the "which checkout is mine" answer moves to the run root: every `.supervisor/` path, the `<run root>-lanes/` folder and the `run-lock.sh --root`. `sweep.sh`'s `_sw_plugin_made` reads `worktrees.log` from both the primary and the run root, and classifies a lane under either `<primary>-lanes/` or `<run root>-lanes/`. New legs in `test-automate-trail.d/06-sweep.sh` and `test-janitor-report.sh` prove a linked-worktree run's lane table and lane folder are reported. When the linked worktree holding the run sits at `<primary>-X`, its `<primary>-X-lanes` folder is reported once, in the lanes group only: `_jr_c_siblings`' guard `[ "$f" != "$JR_PRIMARY-lanes" ] || continue` also skips `"$JR_RUN-lanes"` (a union, so a primary-checkout run is byte-identical). A `test-janitor-report.sh` leg asserts no plugin-adjacent row for `<primary>-X-lanes`. (Owner addendum, LP-SAVE-NOTE 2026-11-29.)

**Edge cases**
- [ ] AC4 — Given a run in the primary checkout, when any changed script runs, then its output and the paths it writes are byte-identical to the base commit. Each changed suite's existing legs stay green unmodified, and each new linked-worktree leg has a primary-checkout twin asserting the old path.
- [ ] AC5 — Given `git grep` over `loomwright/scripts/` with `test-*` and `fixtures/` excluded, when this lands, then the only line reading the first porcelain entry (`1s/^worktree //p`, or `worktree list --porcelain` piped to `head`) is in `run-root.sh`. A new static leg in `test-run-root.sh` (extending its leg 16 "AC3 grep leg") pins it, and a mutation control that re-inserts one first-entry read into a scratch copy turns it red.

**Error scenarios**
- [ ] AC6 — Given the resolver cannot pick a run (no run and no worker link), when a script needs a root, then it uses the current checkout's own toplevel (what `lw_run_root` prints with no link) and never the first listed worktree. Given a dangling link (`lw_run_root` returns 3, with its one `run_root_link_dangling: <R>` stderr line passed through), `meta-entry` and `meta-sync.sh` with no `--root` fall back to the checkout's own `git rev-parse --show-toplevel`, never the first listed worktree. This adds no new reason or exit value, so `meta-sync.sh status` keeps its always-exit-0 contract and its closed first-line set in `ARCHITECTURE_CONTRACTS.md`. The fail-safe emitters (`session-resume.sh`, `notify-desktop.sh`, `send-telemetry.sh`, `guard-arm.sh`'s `trace_log_dir`, `worktree-audit.sh`) write nothing to another checkout and still exit 0. Given `run-root.sh` cannot be sourced (a standalone copy), each falls back to `$PWD`, as `run-lock.sh` does. Each changed suite carries a leg for the dangling case.
- [ ] AC7 — Validation 2 (running system): in a scratch repo with a local bare `origin` carrying a metadata branch, `automate-helpers.sh meta-entry` run in a linked worktree writes the managed files there and nothing in the primary. A committed evidence file `docs/evidence/every-first-worktree-caller-run-root.md` contains the fenced command output, a before/after `git status --porcelain` of both checkouts, and the column-0 line `Verdict: PASS for Validation 2`. The PR body links to it.

## Scope widening
- docs/evidence/every-first-worktree-caller-run-root.md
- loomwright/scripts/fixtures/automate-helpers-help/meta.golden
- loomwright/scripts/test-automate-helpers.d/12-meta.sh
- loomwright/scripts/test-automate-trail.d/06-sweep.sh
- loomwright/scripts/test-guard-test-integrity.sh
- loomwright/scripts/test-host-mode.sh
- loomwright/scripts/test-janitor-report.sh
- loomwright/scripts/test-meta-sync.d/02-guards-mode-base.sh
- loomwright/scripts/test-notify-desktop.sh
- loomwright/scripts/test-run-root.sh
- loomwright/scripts/test-session-resume.sh
- loomwright/scripts/test-worktree-audit.sh
- accepted: LP-SCOPE 2026-11-29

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
| meta-root (subtask 1) | `loomwright/scripts/automate-helpers.d/meta.sh` (188), `loomwright/scripts/meta-sync.sh` (670 — the root block is its single authority; one-block swap, nothing appended), `loomwright/scripts/session-resume.sh` (1209 — two in-place swaps, nothing appended), `loomwright/scripts/test-automate-helpers.d/12-meta.sh` (342), `loomwright/scripts/test-meta-sync.d/02-guards-mode-base.sh` (707 — the guards/mode-base part of the meta-sync suite, where root resolution is already tested; the leg appends there), `loomwright/scripts/test-session-resume.sh` (2065 — the hook's single suite; new legs append to its existing branch-mode block) | — | HIGH |
| host-state (subtask 2) | `loomwright/scripts/host-mode.sh` (296), `loomwright/scripts/notify-desktop.sh` (563 — one in-place swap), `loomwright/scripts/send-telemetry.sh` (222), `loomwright/scripts/worktree-audit.sh` (644 — one in-place swap in `wta_state_dir`), `loomwright/scripts/guard-arm.sh` (400), `loomwright/scripts/test-host-mode.sh` (1188 — the resolver's single suite), `loomwright/scripts/test-notify-desktop.sh` (824 — its single suite), `loomwright/scripts/test-worktree-audit.sh` (739 — its single suite), `loomwright/scripts/test-guard-test-integrity.sh` (1331 — the guard's single suite; the leg appends to its existing skip-trace block) | — | HIGH |
| list-all (subtask 3) | `loomwright/scripts/automate-trail.d/sweep.sh` (357), `loomwright/scripts/janitor-report.sh` (1122 — swaps the `.supervisor/` and `-lanes` reads in place onto one new `JR_RUN` variable set beside `JR_PRIMARY`; no new function body), `loomwright/scripts/test-automate-trail.d/06-sweep.sh` (478), `loomwright/scripts/test-janitor-report.sh` (948 — its single suite) | — | MEDIUM |
| pin + release (subtask 4) | `loomwright/scripts/test-run-root.sh` (575 — the resolver's own suite and the home of the existing first-entry grep leg 16; the repo-wide leg extends it) | `docs/evidence/every-first-worktree-caller-run-root.md`, `changelog.d/every-first-worktree-caller-run-root.md` | HIGH |

**Verified, no code change (AC2 evidence rows):** `loomwright/scripts/automate-trail.d/closeout.sh` (its lock runs through `_run_lock_in`, which runs `run-lock.sh` inside the run file's checkout with no `--root`, and its awk `n>1` skips only the primary, which git cannot remove), `loomwright/scripts/automate-lanes.d/park-leaks.sh` (its `<primary>` argument comes from the lane table's own path: `primary="$(cd "$(dirname "$table")/../.." && pwd -P)"` in `automate-lanes.d/status.sh`), `loomwright/scripts/migrate-branch-mode.sh` (`ROOT="$(git rev-parse --show-toplevel 2>/dev/null)"`), `loomwright/scripts/propose-domain.sh` (`ROOT="$(pwd)"`), `loomwright/scripts/prove-rule-check.sh` (`TOP="$(git rev-parse --show-toplevel 2>/dev/null)"`). A worker that finds one of these wrong at implementation time changes it in its own subtask's lane and records it as a deviation.

**Module layout:** no new responsibility needs a new module. Each change swaps an existing root read for a call into the existing shared module `run-root.sh`, reusing it rather than copying it. The one shared helper (the resolver) already exists, so no extract row is needed. Large MODIFY paths carry their one-line reason in the table above.

> **Validator-owned surfaces:** `scripts/ci-local.sh --affected` maps changed files to suites. `check-test-hermetic.sh` (an early-set static gate) scans every changed `test-*` file, so each new leg builds its scratch repos under a `mktemp -d` dir and touches no real `~/.claude` or host paths. The help golden `loomwright/scripts/fixtures/automate-helpers-help/meta.golden` is regenerated only if a `#:` help line in `meta.sh` changes. The plan does not change one.

### File Overlap Detection

| Group A | Group B | Overlapping Files | Serialization Required |
|---------|---------|-------------------|----------------------|
| meta-root | host-state | none (`session-resume.sh` sources `host-mode.sh` but subtask 1 only changes the argument it passes to `lw_state_dir`, a function whose signature subtask 2 does not change) | NO |
| meta-root | list-all | none | NO |
| host-state | list-all | none | NO |
| 1–3 | pin + release | `test-run-root.sh`'s static leg must see all three groups' edits | YES (subtask 4 after 1–3) |

## Touched-file invariants

> Grounded at base `bc264937cdc7ed4073505e79156270ce345846a2`. Every worker re-checks the entries for the files in its lanes before hand-back.

- **`loomwright/scripts/automate-helpers.d/meta.sh`** — keep: `meta_entry` prints ONE verdict line and always exits 0 (`# meta-entry [--root <checkout>] — ONE verdict line, ALWAYS exit 0:`); an explicit `--root` still wins (`local r="${1:-}" top`); it reads the mode itself and writes nothing itself. Reuse: source `run-root.sh` beside the family the way `loom-log-owner.sh` does (`[ -f "$(dirname "${BASH_SOURCE[0]:-$0}")/run-root.sh" ] && . "$(dirname "${BASH_SOURCE[0]:-$0}")/run-root.sh"`). Mirror: `_meta_root` must resolve exactly the root `meta-sync.sh` resolves (its comment says `Mirrors meta-sync.sh's`), so both change in subtask 1 together. It adds no new verdict or reason: the reason lists in its comments (`no_remote_branch / conflict <path> / fetch_failed …`) and the `#   meta-entry: …` verdict lines (they feed `fixtures/automate-helpers-help/incidental.golden`) stay unchanged. Pinned by: `test-automate-helpers.d/12-meta.sh` (`== branch mode: meta-entry / meta-push-failed / meta-publish ==`) and the help golden `fixtures/automate-helpers-help/meta.golden`.
- **`loomwright/scripts/meta-sync.sh`** — keep: `[ -d "$ROOT" ] || die "usage: --root '$ROOT' is not a directory"`, the physical-root line `ROOT_P="$(cd -P "$ROOT" && pwd -P)"`, and the `$PWD` fallback when there is no repo. Mirror: the block header `# ---- resolve root (mirrors run-lock.sh's "resolve root" block) ----` now has to match `run-lock.sh`'s A1 block (`main_root="$(lw_run_root)"; _rr_rc=$?`), except that rc 3 falls back to the checkout's own `--show-toplevel`, not an exit. Keep the `# EXIT: 0 ok / no_changes; 1 conflict, no_remote_branch, fetch failure, init refusal, exhausted push` header unchanged. Update the `--root` help text (`default: the FIRST \`git worktree list --porcelain\` entry`) in the same change; it is printed by the `awk 'NR==1{next} /^#/...` help reader. Pinned by: `test-meta-sync.d/01-sync-core.sh` … `04-learning-stores.sh` through `test-meta-sync.sh`.
- **`loomwright/scripts/session-resume.sh`** — keep: the startup arm is fail-safe (`A helper that fails to load with the switch on exits 0.`); `meta_branch_hint_line` stays OFFLINE (`OFFLINE by construction — it never calls \`meta-sync.sh status\``) and prints one line or nothing. Mirror: its root is "the root meta-sync.sh resolves", so it must take the same resolver as subtask 1's meta-sync change; the host-mode `SR_STATE="$(lw_state_dir "${_sr_main:-$PWD}")"` gets the run root. Fired by: `hooks.json` `SessionStart` `[*]`, in the session's cwd; it still exits 0 and prints one hint line or nothing. Pinned by: `test-session-resume.sh` mutants on `meta_branch_hint_line() {` and `load_meta_hint`.
- **`loomwright/scripts/host-mode.sh`** — keep: the D1 key `keyed on the main-worktree path so every linked worktree of one repo shares one gate root`. That is repo IDENTITY, so it moves to `lw_repo_main`, never `lw_run_root`, and the `[ -n "$_main" ] || _main="$_root"` fallback stays. Keep: sourcing has no side effects, because `hooks/hooks.json` and many scripts source it, and `run-root.sh`'s own header promises the same (`Sourcing has no side effects beyond defining the functions`). `_lw_in_worktree` keeps its full-list read (`sed -n 's/^worktree //p'`, every entry). Pinned by: `test-host-mode.sh` (it computes its own `C_MAIN` via the first entry; that is a test file and stays).
- **`loomwright/scripts/notify-desktop.sh`, `loomwright/scripts/send-telemetry.sh`** — keep: fail toward notifying (`fail toward notifying, as everywhere`) and off-mode byte-identity (`Off: the` cwd-relative `.supervisor/logs`; `"${PWD}/.supervisor/logs"`). Only the host-mode branch's `_nd_main` / `_st_main` changes, to the run root. Telemetry stays fail-SAFE and exits 0 (CLAUDE.md §"Failure-Mode Invariants"). Fired by: `notify-desktop.sh` from `hooks.json` `Notification` `[permission_prompt|idle_prompt|elicitation_dialog|elicitation_complete|elicitation_response]` and `PreToolUse` `[AskUserQuestion]`; `send-telemetry.sh` from `SubagentStop` `[loomwright:code-reviewer]` and `[loomwright:supervisor-runner]`. Each runs in the hook's cwd, must resolve the run root there and still exit 0. Pinned by: `test-notify-desktop.sh`, `test-host-mode.sh`, `test-script-event-telemetry.sh`, `test-hook-payload-contract.sh`.
- **`loomwright/scripts/worktree-audit.sh`** — keep: `wta_state_dir <root>` is shared by the writer and the reader (`shared by the writer (emit) and the reader (report) so they always agree`); off mode stays `printf '%s/.supervisor' "$1"`; `plugin_present` never creates `.supervisor/`. Only the host-mode `main=` line changes. Fired by: `hooks.json` `PostToolUse` `[Bash]` (`worktree-audit.sh record`), running in the session's cwd; it must still exit 0 there. Pinned by: `test-worktree-audit.sh`.
- **`loomwright/scripts/guard-arm.sh`** — mirror: `trace_log_dir` says it uses `emit-agent-identity.sh's resolution`, and A1 moved that to `main_root="$(lw_run_root)" || exit 0`, so `trace_log_dir` takes `lw_run_root` (from `$GUARD_PROJ`) and returns 1 on any non-zero return. Keep: `Never creates anything.` Fired by: `hooks.json` `PreToolUse` `[Agent|Task]` and `SessionEnd` `[logout|prompt_input_exit|other]`, from `$GUARD_PROJ` (`CLAUDE_PROJECT_DIR`, else `$PWD`); both still exit 0. Pinned by: `test-guard-test-integrity.sh` skip-trace legs (`skip trace: jq_missing -> exit 0, one row in the session log`).
- **`loomwright/scripts/automate-trail.d/sweep.sh`** — keep: `SW_PRI` and `echo "$S cannot resolve the primary checkout"` for git-object operations; `Every record is listed, the first one too`; removal only through `git -C "$SW_PRI" worktree remove "$p"` without `--force`. Change: `_sw_plugin_made`'s `local log="$SW_PRI/.supervisor/logs/worktrees.log"` also reads the run root's log, and the `"$SW_PRI-lanes/"*) kind=lane ;;` arm also matches `<run root>-lanes/`. The run root is `lw_run_root "$root"` (`$root` is sweep's `--root`, default `$PWD`); `SW_PRI` is unchanged. Both are unions, so a primary-checkout run is byte-identical and a lane is never reclassified as removable. Pinned by: `test-automate-trail.d/06-sweep.sh`.
- **`loomwright/scripts/janitor-report.sh`** — keep: `_jr_primary` and `JR_PRIMARY` for `sweep`'s primary, the sibling scan `for f in "$JR_PRIMARY"-*; do`, and the `janitor: refused — not a git checkout` refusal; acting only on rows the owner picks. Change: `"$JR_PRIMARY"/.supervisor/automate/*.lanes`, `ad="$JR_PRIMARY/.supervisor/automate"`, `"$JR_PRIMARY-lanes"/*/L*`, `liveness --root "$JR_PRIMARY"` / `status --root "$JR_PRIMARY"`, `"$JR_PRIMARY/.supervisor/config.json`, the `retention-sweep.sh --project-root` read, the locks row `_jr_lock_one "$JR_PRIMARY" primary` (it runs `run-lock.sh status --root`), and `_jr_act_wave`'s lanes paths `dest="$(_jr_archive_root)/${JR_PRIMARY##*/}-lanes/${w##*/}"` and `rmdir "$JR_PRIMARY-lanes"` all move to `JR_RUN` (the `lw_run_root` of the invoking checkout). The wave archive and `rmdir` must act on the same `-lanes` folder the lanes group reported. `bash "$JR_AH" sweep --root "$JR_PRIMARY"` becomes `--root "$JR_RUN"`: sweep still derives its primary (`SW_PRI`) from `--git-common-dir`, and takes its run root from `lw_run_root` of `--root`, so the worktrees group sees `<run root>-lanes/` lanes when janitor runs from a linked worktree. The locks row keeps its `primary` label when `JR_RUN` equals `JR_PRIMARY`; otherwise it is labelled `run root`. The `--json` key `primary` keeps its meaning. Pinned by: `test-janitor-report.sh`.
- **`loomwright/scripts/test-run-root.sh`** — keep: leg 16's header `echo "== 16. AC3: no writer, FINALIZE reader or guard reads the first listed worktree or uses repo identity for state =="` and its assertions; the file already has a leg 17 at base (`echo "== 17. check-children-settled.sh: a relative --log is read under the run root =="`), so the new leg is leg 18, added after leg 17 with the header `echo "== 18. AC5: run-root.sh is the only first-entry reader under loomwright/scripts/ =="` (a token absent at base), not merged into leg 16 or 17.

## Pin mutations

| Pin | Mutation (one line, applied to the code the pin protects) |
|-----|-------------------------------------------------------------|
| `loomwright/scripts/test-automate-helpers.d/12-meta.sh` — linked-worktree meta-entry leg | replace `_meta_root`'s resolver call in `automate-helpers.d/meta.sh` with the base commit's `git worktree list --porcelain 2>/dev/null \| sed -n '1s/^worktree //p'` read ⇒ the leg sees the primary's managed files change and goes red |
| `loomwright/scripts/test-meta-sync.d/02-guards-mode-base.sh` — no-`--root` linked-worktree pull leg | replace meta-sync's resolve-root block with the base commit's first-entry block ⇒ red |
| `loomwright/scripts/test-session-resume.sh` — hint-root leg | make `meta_branch_hint_line`'s `root=` the first listed worktree again ⇒ the hint reflects the primary's `meta-base`, red |
| `loomwright/scripts/test-host-mode.sh` — repo-key-unchanged leg | pass `lw_run_root` instead of `lw_repo_main` to the D1 hash ⇒ a linked worktree gets a different gate root from the primary, red |
| `loomwright/scripts/test-guard-test-integrity.sh` — linked-worktree off-mode trace-dir leg | restore `trace_log_dir`'s first-entry `main_root=` line in `guard-arm.sh` ⇒ the skip-trace row lands in the primary's `.supervisor/logs`, red |
| `loomwright/scripts/test-notify-desktop.sh` / `test-host-mode.sh` (telemetry redirect) / `test-worktree-audit.sh` / `test-session-resume.sh` — host-state-unchanged legs | no behavioural mutant exists (host-mode `lw_state_dir` ignores its root); these legs only assert that the host state dir is unchanged. The pin for these swaps is leg 18's mutation control in `test-run-root.sh`: restoring any of `_nd_main=` / `_st_main=` / `main=` / `_sr_main=` as a first-entry read turns leg 18 red |
| `loomwright/scripts/test-automate-trail.d/06-sweep.sh` — linked-run lane leg | delete the run-root `-lanes/` arm in `sweep.sh` ⇒ the linked run's lane is classified `other`, red |
| `loomwright/scripts/test-janitor-report.sh` — linked-run lane-table leg | flip the `.lanes` glob's `JR_RUN` back to `JR_PRIMARY` in `janitor-report.sh` ⇒ "no lane table" note, red |
| `loomwright/scripts/test-automate-helpers.d/12-meta.sh` / `test-meta-sync.d/02-guards-mode-base.sh` — dangling-link legs (AC6; owner addendum) | make the rc-3 branch of `_meta_root` / meta-sync's resolve-root block fall back to the first listed worktree instead of `--show-toplevel` ⇒ the leg sees the primary's managed files written, red |
| every new linked-worktree leg's primary-checkout twin (AC4; owner addendum) | make the resolver call in the changed script return the linked worktree's toplevel unconditionally (e.g. hard-code the scratch linked path) ⇒ the twin's byte-identity assertion on the primary's path goes red |
| `loomwright/scripts/test-automate-trail.d/06-sweep.sh` — run-root `worktrees.log` leg (owner addendum) | delete the run-root `worktrees.log` read in `_sw_plugin_made` ⇒ a worktree recorded only in the linked run's log is classified `other`, red |
| `loomwright/scripts/test-janitor-report.sh` — `<primary>-X-lanes` sibling de-dup leg (owner addendum) | delete the `"$JR_RUN-lanes"` skip in `_jr_c_siblings` ⇒ a plugin-adjacent row for `<primary>-X-lanes` appears, red |
| `loomwright/scripts/test-run-root.sh` — leg 18 static (`== 18. AC5: run-root.sh is the only first-entry reader under loomwright/scripts/`) | insert one `sed -n '1s/^worktree //p'` read into a scratch copy of `meta-sync.sh` scanned by the leg ⇒ red (the leg's own mutation control) |

## Subtask Structure

| # | Title | Acceptance Criteria Subset | Est. Files (modify/create) | Skills | Status |
|---|-------|---------------------------|---------------------------|--------|--------|
| 1 | meta-entry, meta-sync and the session-resume hint use the run root | AC1, AC2 (its 3 scripts), AC4, AC6 | 6 modify, 0 create | `skills/unit-testing/SKILL.md` | LAUNCHABLE |
| 2 | Host-mode state and log callers use the run root; host-mode's repo key uses `lw_repo_main` | AC2 (its 5 scripts), AC4, AC6 | 9 modify, 0 create | `skills/unit-testing/SKILL.md` | LAUNCHABLE |
| 3 | sweep and janitor report on the run root's `.supervisor/` and lanes, still list every worktree | AC2 (its 2 scripts), AC3, AC4 | 4 modify, 0 create | `skills/unit-testing/SKILL.md` | LAUNCHABLE |
| 2r | Remediation (adjudication requires_gap B, owner 2026-11-29): apply subtask 2's saved `host-mode.sh` / `guard-arm.sh` patches and the guard test leg, then verify | AC2 (`host-mode.sh`, `guard-arm.sh`), AC4, AC6 | 3 modify, 0 create | `skills/unit-testing/SKILL.md` | LAUNCHABLE |
| 4 | Static pin, incident-replay evidence and changelog fragment | AC2 (verified-scripts rows), AC5, AC7 | 1 modify, 2 create | `skills/unit-testing/SKILL.md` | BLOCKED (by #1, #2, #2r, #3) |

### Subtask 2r — remediation (owner-limited; inserted at EXECUTE adjudication)
Runs in subtask 2's worktree `<subtask-2 worktree puffin-2>` on branch `feature/every-first-worktree-caller-run-root-2`, on top of `2046b61`. Owner limits, verbatim intent: the opt-out `LOOMWRIGHT_ALLOW_GATE_CONFIG_EDITS=1` appears ONLY as an inline prefix on the two patch-apply commands below; it is never exported and never written to settings or any `.claude/` file; under it ONLY `loomwright/scripts/host-mode.sh` and `loomwright/scripts/guard-arm.sh` change. The exact commands (P = `/private/tmp/claude-501/-Users-vikashruhil-orca-workspaces-ai-agent-manager-puffin/81d1e7b2-fff0-4fca-8a7f-46509ac6827b/scratchpad/w2`):
1. `LOOMWRIGHT_ALLOW_GATE_CONFIG_EDITS=1 git -C <subtask-2 worktree puffin-2> apply "$P/host-mode-needs-human.patch"`
2. `LOOMWRIGHT_ALLOW_GATE_CONFIG_EDITS=1 git -C <subtask-2 worktree puffin-2> apply "$P/guard-arm-needs-human.patch"`
3. (no env) `git -C <subtask-2 worktree puffin-2> apply "$P/test-guard-leg-needs-human.patch"`
No other write to a guard-protected basename is allowed (no Edit/Write/sed on `host-mode.sh`, `guard-arm.sh`, `guard-test-integrity.sh`, `hooks.json`). If a fix to either protected file turns out necessary, STOP and report it — do not make it. Pin mutations for `host-mode.sh` / `guard-arm.sh` run only against a scratch copy under `mktemp -d`, never in the worktree; a mutation that cannot be run that way is reported as not run.

### Subtask Contracts

```yaml
# Subtask 1
provides:
  - {kind: "symbol", path: "loomwright/scripts/automate-helpers.d/meta.sh", name: "lw_run_root"}
  - {kind: "symbol", path: "loomwright/scripts/meta-sync.sh", name: "lw_run_root"}
  - {kind: "symbol", path: "loomwright/scripts/session-resume.sh", name: "lw_run_root"}
requires: []
lanes:
  - "loomwright/scripts/automate-helpers.d/meta.sh"
  - "loomwright/scripts/meta-sync.sh"
  - "loomwright/scripts/session-resume.sh"
  - "loomwright/scripts/test-automate-helpers.d/12-meta.sh"
  - "loomwright/scripts/test-meta-sync.d/02-guards-mode-base.sh"
  - "loomwright/scripts/test-session-resume.sh"
  - "loomwright/scripts/fixtures/automate-helpers-help/meta.golden"
external_requires:
  - "git >= 2.31 (rev-parse --path-format=absolute, as run-root.sh requires)"

# Subtask 2
provides:
  - {kind: "symbol", path: "loomwright/scripts/host-mode.sh", name: "lw_repo_main"}
  - {kind: "symbol", path: "loomwright/scripts/notify-desktop.sh", name: "lw_run_root"}
  - {kind: "symbol", path: "loomwright/scripts/send-telemetry.sh", name: "lw_run_root"}
  - {kind: "symbol", path: "loomwright/scripts/worktree-audit.sh", name: "lw_run_root"}
  - {kind: "symbol", path: "loomwright/scripts/guard-arm.sh", name: "lw_run_root"}
requires: []
lanes:
  - "loomwright/scripts/host-mode.sh"
  - "loomwright/scripts/notify-desktop.sh"
  - "loomwright/scripts/send-telemetry.sh"
  - "loomwright/scripts/worktree-audit.sh"
  - "loomwright/scripts/guard-arm.sh"
  - "loomwright/scripts/test-host-mode.sh"
  - "loomwright/scripts/test-notify-desktop.sh"
  - "loomwright/scripts/test-worktree-audit.sh"
  - "loomwright/scripts/test-guard-test-integrity.sh"
external_requires: []

# Subtask 2r (remediation, inserted at EXECUTE adjudication requires_gap B)
provides:
  - {kind: "symbol", path: "loomwright/scripts/host-mode.sh", name: "lw_repo_main"}
  - {kind: "symbol", path: "loomwright/scripts/guard-arm.sh", name: "lw_run_root"}
requires: []
lanes:
  - "loomwright/scripts/host-mode.sh"
  - "loomwright/scripts/guard-arm.sh"
  - "loomwright/scripts/test-guard-test-integrity.sh"
external_requires: []

# Subtask 3
provides:
  - {kind: "symbol", path: "loomwright/scripts/janitor-report.sh", name: "JR_RUN"}
  - {kind: "symbol", path: "loomwright/scripts/automate-trail.d/sweep.sh", name: "lw_run_root"}
requires: []
lanes:
  - "loomwright/scripts/automate-trail.d/sweep.sh"
  - "loomwright/scripts/janitor-report.sh"
  - "loomwright/scripts/test-automate-trail.d/06-sweep.sh"
  - "loomwright/scripts/test-janitor-report.sh"
external_requires: []

# Subtask 4
provides:
  - {kind: "file", path: "docs/evidence/every-first-worktree-caller-run-root.md"}
  - {kind: "symbol", path: "docs/evidence/every-first-worktree-caller-run-root.md", name: "Verdict: PASS for Validation 2"}
  - {kind: "file", path: "changelog.d/every-first-worktree-caller-run-root.md"}
  - {kind: "symbol", path: "loomwright/scripts/test-run-root.sh", name: "== 18. AC5: run-root.sh is the only first-entry reader under loomwright/scripts/"}
requires:
  - {from: "1", kind: "symbol", path: "loomwright/scripts/automate-helpers.d/meta.sh", name: "lw_run_root"}
  - {from: "2r", kind: "symbol", path: "loomwright/scripts/host-mode.sh", name: "lw_repo_main"}
  - {from: "2r", kind: "symbol", path: "loomwright/scripts/guard-arm.sh", name: "lw_run_root"}
  - {from: "3", kind: "symbol", path: "loomwright/scripts/janitor-report.sh", name: "JR_RUN"}
lanes:
  - "loomwright/scripts/test-run-root.sh"
  - "docs/evidence/every-first-worktree-caller-run-root.md"
  - "changelog.d/every-first-worktree-caller-run-root.md"
external_requires: []
```

## Parallelism Analysis

### Dependency Graph
```
Subtask 4 ──→ Subtask 1
Subtask 4 ──→ Subtask 2
Subtask 4 ──→ Subtask 3
Subtasks 1, 2, 3 (independent of each other)
```

### File Overlap Matrix

| Group A | Group B | Overlapping Files | Serialize? |
|---------|---------|-------------------|------------|
| Subtask 1 | Subtask 2 | none | NO |
| Subtask 1 | Subtask 3 | none | NO |
| Subtask 2 | Subtask 3 | none | NO |
| Subtasks 1–3 | Subtask 4 | none (4 reads their files for the static leg) | YES — ordered by `requires` |

### Batch Plan
- **Batch 1:** Subtask 1, Subtask 2, Subtask 3 (parallel; empty `requires`, zero file overlap)
- **Batch 2:** Subtask 4 (after 1, 2, 3)
- **Recommended workers:** 3
- **Estimated batches:** 2

## Skill References

| Subtask | Skills |
|---------|--------|
| 1 | `skills/unit-testing/SKILL.md` |
| 2 | `skills/unit-testing/SKILL.md` |
| 3 | `skills/unit-testing/SKILL.md` |
| 4 | `skills/unit-testing/SKILL.md` |

## Risk Assessment

| Risk | Impact | Mitigation |
|------|--------|------------|
| Scope spans 10 scripts and their suites (Feasibility (Phase 2.5), check 4) | MEDIUM | `context-bound` split into 3 parallel groups with zero overlap plus one blocked pin subtask; each worker runs `bash scripts/ci-local.sh --affected` |
| `meta-sync.sh` is run by hand; its default root now follows the checkout it is run in (requirement Risk) | MEDIUM | Primary-checkout behaviour stays byte-identical (AC4); the changelog fragment names the change. `--root` still overrides |
| `host-mode.sh`'s D1 key moves from the raw first entry to `lw_repo_main`, which also requires the entry's `--show-toplevel` to equal it. In a bare-repo layout (first entry is the bare dir) `lw_repo_main` fails and the key falls back to `$_root`, so each worktree gets its own gate root where it used to share one | LOW | Ordinary repos keep an identical key (a `test-host-mode.sh` leg asserts the primary and a linked worktree hash to the same root as at base); the bare-repo change is named in the changelog fragment |
| `hooks/hooks.json`'s StopFailure leaf still reads the first entry inline (`r=$(git worktree list --porcelain 2>/dev/null \| sed -n '1s/^worktree //p')`) for its host-mode `failures.log`. It is outside `loomwright/scripts/` and outside Touches | LOW | Its value feeds only `lw_state_dir`, which in host mode returns `$LOOMWRIGHT_HOST_STATE_DIR` whatever root it is given, so the target dir is the same. Left as a named follow-up in the evidence file, not widened here |
| A Touches script listed as already correct turns out to be wrong during implementation | LOW | The evidence row quotes its deciding line; a worker who finds otherwise fixes it in its lane and records a deviation |
| A new leg leaks to the real home dir or a real repo | MEDIUM | Scratch repos under `mktemp -d` only; `check-test-hermetic.sh` is in the early set of `ci-local.sh --affected` |

## Configuration
- **Workers:** 3
- **Mode:** parallel
- **Estimated batches:** 2
- **Base Branch:** main
- **Split reason:** context-bound

## Plan Review: PASS (attempt 3/3) + owner-authored addendum (unreviewed)
- Plan Reviewer PASSed this brief on attempt 3/3 (requirement_fit: fulfils).
- After that PASS the owner (LP-SAVE-NOTE / LP-CLARIFY, 2026-11-29) directed both open MEDIUM notes to become subtask work, accepting that they are unreviewed by Plan Review: (1) pin-mutation rows for the dangling-link and primary-checkout twin legs plus the sweep run-root log read (rows marked `owner addendum` in `## Pin mutations`); (2) janitor's `_jr_c_siblings` skips `"$JR_RUN-lanes"` so a `<primary>-X-lanes` folder is reported once, with a `test-janitor-report.sh` leg (AC3, Subtask 3). Phase 4.5 and the drain verify both landed.
- Open LOW notes: Subtask 3 greps `test-janitor-report.sh` for `run lock — primary` and confirms the primary output is unchanged; the `hooks/hooks.json` StopFailure first-entry read stays a named follow-up in the evidence file.

## Handoff
```
/supervisor job: .supervisor/jobs/pending/2026-11-29-every-first-worktree-caller-run-root.md
```

## Outcome
- **Status:** completed_with_escalation
- **Completed:** 2026-11-29T02:18:46Z
- **PR:** https://github.com/vikashruhilgit/loomwright/pull/1021
- **Branch:** feature/every-first-worktree-caller-run-root
- **Files changed:** 26
- **Heal loop ran:** true
- **Heal decision:** ESCALATED
- **Heal iterations:** 1
- **Heal reason:** needs_human
- **Heal remaining issues:** 1
- **Red team advisory:** disabled
- **Until-mergeable dispatched:** false
- **Test guard:** unknown (no_driver_handover)
- **Summary:** 5 subtasks (1, 2, 2r remediation, 3, 4) merged; PR #1021. Phase 4.5: iteration 1 FAIL (2 HIGH + 1 MEDIUM), fix b07cf1a fixed the (i2) always-pass asserts and the stale helpers.md sweep row; iteration 2 NEEDS_HUMAN on the one held finding — host-mode.sh bare-repo D1 gate key no longer shared across worktrees; its fix needs a further guard-protected host-mode.sh edit outside the owner's opt-out. Owner opt-out used only on the two patch-apply commands; guard-still-blocks proof denied (hooks.json unchanged).

## Not verified
- **/janitor command rendering from linked worktree** — report script tested only (subtask 3)
- **janitor act wave-prune/sweep-apply on linked-worktree rows** — not run live (subtask 3)
- **/automate meta-entry in a live linked-worktree session** — scratch replay only (subtask 1)
- **hooks.json guard-arm leaves live from linked worktree** — not fired live (subtask 2)
- **host-mode.sh/guard-arm.sh standalone copy fallback** — guard denied the scratch copy (subtask 2r)
- **host-mode consumer suites outside --affected map** — not all run (subtask 2r)
- **hooks.json StopFailure first-entry read not scanned by leg 18** — named follow-up (subtask 4)
