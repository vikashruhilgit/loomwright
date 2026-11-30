# Supervisor Job: A finished run's stale `running` state.md no longer gates publishes repo-wide

## Environment
- **Project:** ~/orca/workspaces/ai-agent-manager/stale-running-state-guard
- **CLAUDE.md:** ✓ Found (fresh)
- **Git:** clean (0 files), branch: fix/1048-stale-running-state-guard
- **GitHub CLI:** ✓ Authenticated
- **Blockers:** 0 | **Warnings:** 1 (one prunable worktree under a scratch dir; unrelated)
- **Source requirement:** .supervisor/requirements/2026-11-30-121335-stale-running-state-no-longer-gates-publishes-repo-wide.md
- **Base commit:** 9956653de20b629bf51cd5a1ef3cbd30a427a28b

## Feasibility

| # | Check | Verdict | Detail |
|---|-------|---------|--------|
| 1 | Tech Stack Compatibility | GO | bash 3.2-safe hook scripts plus their co-located static `test-*.sh` suites, the repo's standard shape |
| 2 | Dependency Availability | GO | No new dependency. The guard already needs `jq` and `git` on the publish path; `run-lock.sh liveness` / `status` already exist, are read-only and always exit 0 |
| 3 | Architecture Fit | GO | Both fixes stay inside the existing scripts: the projector's two triggers, and the guard's per-root liveness read. `build-state.sh`'s ordering rule and staleness backstop, and `run-lock.sh`, are unchanged (non-goals) |
| 4 | Scope vs Supervisor Capability | CAUTION | 8 modified files + 2 created, one worker. The evidence file `docs/evidence/stale-running-state-not-live.md` is outside the requirement's `## Touches` (Criterion 20: the cost numbers and the fail-closed explanation need a committed home, not only the PR body); asked once at Phase 6 (`LP-SCOPE`) |
| 5 | Hard Blockers | GO | None of the touched files is on the test-integrity guard's protected list (`is_protected_basename` names only `guard-test-integrity.sh`, `guard-arm.sh`, `hooks.json`, `host-mode.sh` among this repo's own files) |

**Overall Verdict:** CAUTION

## Task
**Goal:** The projector closes a run whose own log ends in `session_end`, whatever follows it, and the finalize-publish guard counts another worktree's `running` state.md as a live run only when something corroborates it — STALE only on positive evidence the run ended and no live lock, LIVE whenever it cannot tell.

**Problem Statement:**
An owner running Supervisor and `/automate` runs across several worktrees of one repo needs a finished run to stop gating publishes, because one dead worktree today denies every unknown-target publish from every worktree in the repo until someone hand-edits its `state.md` (issue #1048; five worktrees hand-fixed 2026-11-30).
Currently, (A1) `reproject-state-on-terminal.sh` looks for `"session_end"` only in the log's last 20 lines, so rows a later drain appends after `session_end` push it out of the window; (A2) `close-stranded-run.sh` exits without projecting when the log's last line is already a `session_end`, and `build-state.sh` skips a projection under a held `.state.lock`, so after `session_end` nothing may ever project again; (B) the guard's repo-wide walk (`repo_gated`, and the roots `add_unknown_roots` adds) reads a sibling root's `status: running` as live with no other signal. All three were reproduced on 9956653 (the requirement's Evidence table: A1 and A2 stay `running`, B returns rc 2 `no finalize-gate marker for plugin session plugsess-dead-0001`).
Success: A1 and A2 close `state.md`; B is allowed with one `stale run at <root>` stderr line; a sibling holding a live `run.lock` is still denied; the session's own root and every known target are judged exactly as today.

**Recommended shape (the worker may choose another that meets every AC):**
- **Projector trigger (A1).** Replace check 2a's `tail -20 "$LOG_FILE" 2>/dev/null | grep -qF '"session_end"'` with a whole-log, jq-free read of the LAST line naming either event, e.g. `grep -E '"(session_end|subtask_complete)"' "$LOG_FILE" | tail -1 | grep -qF '"session_end"'`. It stays a guard only: a false positive costs one idempotent `build-state.sh` call, never a wrong write, because the projector re-decides with its own jq ordering rule. Check 1 (state.md not terminal) stays first.
- **Close-out (A2).** In the idempotency arm (`*'"session_end"'*) exit 0 ;;`), skip only the APPEND: when the last parsable line is already a `session_end`, call `bash "$SCRIPT_DIR/build-state.sh" "$PLUGIN_SESSION_ID" "$main_root" || true` and exit 0. `SCRIPT_DIR` is assigned today only after the append (`SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]:-$0}")" 2>/dev/null && pwd)"`), so move that assignment above the idempotency arm (or resolve it in the arm): under `set -u` and `trap 'exit 0' EXIT` an unbound `SCRIPT_DIR` would abort silently and project nothing. Everything before it (the `clear` deny-list, the lane / phase scopes, ownership) still runs first, so only the run's owner re-projects. The `run.lock` release path is left as it is today for this branch (no release), so no lock behaviour changes.
- **Guard (B).** A new function (e.g. `root_is_stale <root>`) evaluated ONLY for a root reached only by the repo-wide walk. It returns STALE (0) iff all three hold, and LIVE otherwise:
  1. no pending `/automate` spawn at the root: the function calls `root_spawn_pending <R>` itself (builtin-only, no fork), so the condition holds wherever it is called (`repo_gated` already checks it first; the `CHECK_ROOTS` loop runs `run_spawn_gate` instead);
  2. the run lock shows no live holder: `bash "$HERE/run-lock.sh" liveness --root <R>` prints `unknown` or `dead`. Lease exception: when the lock is held (`run-lock.sh status --root <R>` prints `LOCKED … age=<s>`) and its stderr carries `run_lock_degraded: pid_source=ppid ttl_only=<N>s` with `<s>` < `<N>`, it counts as alive. Read `<N>` from that line — never restate run-lock's TTL constant in the guard. `run-lock.sh` missing, a non-zero exit, or any other output ⇒ LIVE;
  3. a positive end signal: **E1** — `jq -R -r 'fromjson? | select(.event? == "session_end" or .event? == "subtask_complete") | .event' <log> | tail -1` prints `session_end` (byte-for-byte build-state's `LAST_RELEVANT_EVENT` rule, `.event` only, never a text match: a false STALE fails open), or **E2** — the newest of {the max strict-ISO `ts` of any log line, the `.owner` seed's `started_at`, the state.md mtime, the log mtime} is older than `LOOMWRIGHT_STALE_RUN_SECONDS` (default 86400; a non-integer override reads as the default, as in the projector). Use the tools the guard already loads, never a new copy of a shell date/stat helper: the timestamps through jq (a strict `YYYY-MM-DDTHH:MM:SSZ` value compared with `fromdateiso8601` against `now`), and the two mtimes through `find <file> -mmin +<M>` with `<M>` the threshold in minutes rounded UP (so rounding errs LIVE). Each source that exists must parse, or the verdict is LIVE; the state.md mtime must be readable.
  Then: the stale rule is armed only once the command has been parsed — a flag set right after `PUB_DIRS` is final (after `cmd_has_publish` and the `PUB_DIRS[0]="$UNK"` / `PAREN_UNSURE` lines), before the `gated_resolve` that precedes `[ "$GATED" = 1 ] || allow`. Step (iii) also calls `gated_resolve` (`deny "guard_unavailable: jq missing"` and `deny "guard_unavailable: payload unparseable"` paths) while `PUB_DIRS` is still empty; there the target cannot be told, so `repo_gated` keeps reading every sibling at face value. With the flag armed, in `repo_gated`, a live sibling that is STALE does not return 0 (the walk continues); in the `CHECK_ROOTS` loop, a walk-only root that is STALE is `continue`d. Track walk-only roots in `add_unknown_roots` (roots it adds that were not already in `CHECK_ROOTS`), and in `repo_gated` exclude from the stale rule every root that is the run root of a KNOWN publish dir (`PUB_DIRS` is final once the flag is armed) — otherwise a known-target publish in a stale-looking sibling would be allowed through `GATED=0`. Each stale root prints exactly one stderr line `finalize_publish_guard: stale run at <root> (<signal>) not gating` (`<signal>` names E1 or E2, e.g. `session_end last` / `inactive <N>s`) per guard invocation; the allow still exits 0 with empty stdout.

## Acceptance Criteria

**Projector (Cause A):**
- [ ] AC1 — Given a non-terminal state.md whose run root's own log has `session_end` as the last of {`session_end`, `subtask_complete`}, when any number of other lines follow it (21+ included) and a Bash tool call completes, then `reproject-state-on-terminal.sh` invokes `build-state.sh` and `## Session` reads the `session_end`'s status with phase `LOOP`. The trigger no longer depends on a fixed tail window, and the state.md-not-terminal check still short-circuits first. (Fails on the base commit.)
- [ ] AC2 — Given a non-terminal state.md and a log whose last line is already a `session_end`, when the owner session ends (SessionEnd), then `close-stranded-run.sh` re-projects via `build-state.sh` and appends no second `session_end` (the log holds exactly the one it had). (Fails on the base commit.)
- [ ] AC3 — Unchanged: a `subtask_complete` after a `session_end` keeps `running` (the ordering rule); the staleness backstop, field preservation and always-exit-0 hold for both scripts; a non-owner session ending still writes and projects nothing.

**Guard (Cause B):**
- [ ] AC4 — Given a run root reached only by the repo-wide walk (another worktree's root, in `repo_gated` and in the roots `add_unknown_roots` adds for an unknown target) whose state.md reads `running|checkpoint`, when an unknown-target publish is checked, then that root counts as LIVE only with corroboration; it is STALE — passed, not a live run — iff ALL of: (1) no pending `/automate` spawn at that root (the existing check, unchanged); (2) `run-lock.sh liveness --root <R>` prints `unknown` or `dead`, except that a held lock younger than its TTL lease whose `pid_source` is the degraded TTL-only kind (`ppid`) counts as alive; (3) E1 (in the root's own `<sid>.jsonl` the last of {`session_end`, `subtask_complete`} is `session_end`, build-state's ordering rule) or E2 (the newest of: any log line's `ts`, the `.owner` seed's `started_at`, the state.md mtime, the log mtime is older than `LOOMWRIGHT_STALE_RUN_SECONDS`, default 86400). The exact rule is written in the guard's header and in the `loomwright/docs/HOOKS.md` finalize-publish row in the same change.
- [ ] AC5 — Given any input the rule cannot read, when the guard judges a walk-only root, then it reads LIVE and the deny is unchanged (fail-closed): `run-lock.sh` missing or printing anything other than `alive` / `dead` / `unknown`, `liveness` `alive`, jq missing, a log that is unreadable or unparseable with no E2 age readable, any timestamp or mtime that cannot be parsed, host mode unresolved, and a command the guard could not parse (step (iii): jq missing or payload unparseable — the stale rule is not armed, every sibling reads at face value). No new opt-out (no env var, flag or config key disables the deny).
- [ ] AC6 — Unchanged and still read at face value: the session's own run root and the run root of every KNOWN publish target (also inside `repo_gated`). A publish in a run's checkout on its branch is still gated whatever the corroboration; the escape stays `write-marker` / `close-stranded-run.sh`. The guard never writes state.md (or any file) in guard mode.
- [ ] AC7 — Given a stale walk-only root, when the guard passes it, then it prints exactly one stderr line `finalize_publish_guard: stale run at <root> (<signal>) not gating` for that root per invocation, and the allow exits 0 with empty stdout.

**Tests and mutations:**
- [ ] AC8 — `test-guard-finalize-publish.sh` gains these legs (each with a fresh repo from `new_repo`, payloads via `<<<`): (L1) a sibling `running` seed whose own log ends in `session_end`, no lock ⇒ unknown-target publish ALLOWED with the stale stderr line and empty stdout (fails on the base commit); (L2) a sibling `running`, no `session_end`, every E2 source older than the threshold (set via `LOOMWRIGHT_STALE_RUN_SECONDS` and `touch -t`, no sleeps), no lock ⇒ allowed; (L3) a sibling `running` with a LIVE `run.lock` (holder = a long-lived process the test owns, e.g. `sleep 300 &` passed as `LOOMWRIGHT_HOLDER_PID` to `run-lock.sh acquire`, killed in cleanup) and `session_end` last ⇒ still DENIED; (L4) a sibling `running`, fresh evidence, no `session_end`, no lock ⇒ still DENIED; (L5) `run-lock.sh` unavailable (a guard copy whose `$HERE` lacks it, every other helper present) with `session_end` last ⇒ DENIED; (L6) a KNOWN-target publish in a sibling run's checkout on its branch with `session_end` last, issued from the primary whose own run is not live (`cd "$SIB" && git push`, so it reaches `repo_gated`) ⇒ still DENIED; (L7) a sibling with a degraded young lock (pid_source `ppid`, dead or empty pid, age below its lease) and `session_end` last ⇒ still DENIED; (L8) the L1 sibling (stale by E1, no lock) with a payload that mentions `push` but is not valid JSON, from the primary whose own run is not live ⇒ still DENIED `guard_unavailable: payload unparseable`.
- [ ] AC9 — Mutation controls in the suite's `mutant` style, each turning its leg red and reporting `inconclusive` when its `sed` did not change the guard (rows in `## Pin mutations`): (m1) every sibling `running` treated as stale (L3 allowed); (m2) the lock ignored (L3 allowed); (m3) E1 dropped (L1 denied); (m4) can't-tell treated as stale (L5 allowed); plus (m5) known-target roots not excluded from the stale rule in `repo_gated` (L6 allowed), (m6) the degraded-lease exception dropped (L7 allowed), (m7) E2 dropped (L2 denied), (m8) the stale rule armed from the start, so step (iii)'s `gated_resolve` applies it (L8 allowed).
- [ ] AC10 — `test-progress-state.sh`: a new leg where 21 `agent_lifecycle` rows follow `session_end` closes state.md through the reproject hook (fails on the base commit), and a new leg where `subtask_complete` follows `session_end` stays `running`. `test-close-stranded-run.sh`: a new leg with last-line `session_end` + non-terminal state.md, run as the owner ⇒ state.md re-projected to the `session_end`'s status and exactly one `session_end` line in the log (fails on the base commit); the existing case 4h still holds. A mutation control restores `tail -20` (the 21-row leg turns red), another restores the silent `exit 0` (the close-out leg turns red); each reports `inconclusive` when its `sed` changed nothing.

**Evidence and release:**
- [ ] AC11 — Given the change is complete, then a committed evidence file `docs/evidence/stale-running-state-not-live.md` contains: (a) a `## How fail-closed is kept` section stating that STALE needs a positive end signal AND no live lock, that everything unreadable stays LIVE, that the session's own root and known targets are unchanged, and that the hooks.json leaf keeps `"onFailure": "block"` with no `|| true` (quote the leaf); (b) the measured cost of `reproject-state-on-terminal.sh` on the no-op path (state.md terminal) and on the log-scan path for a small log and a ~14,000-line log, commands and wall times shown, base vs. head; (c) the requirement's Evidence table re-run against the changed scripts (A1 and A2 close state.md, B allowed with the stale stderr line, the live-`run.lock` sibling denied), commands and exit codes shown. The PR body links to it.
- [ ] AC12 — `bash loomwright/scripts/test-guard-finalize-publish.sh`, `bash loomwright/scripts/test-progress-state.sh`, `bash loomwright/scripts/test-close-stranded-run.sh`, `bash loomwright/scripts/test-run-root.sh`, `bash loomwright/scripts/test-seed-run-owner.sh`, `bash loomwright/scripts/test-guard-onfailure.sh`, `bash loomwright/scripts/test-host-mode.sh` and `bash loomwright/scripts/test-run-lock.sh` pass, `bash scripts/ci-local.sh --affected` passes, and GitHub's required `ci` check passes on the PR.
- [ ] AC13 — `bash scripts/check-version-bump.sh` passes with the branch carrying the unfolded `patch` fragment `changelog.d/stale-running-state-not-live.md`. The worker does NOT run `bash scripts/bump-version.sh` and does not edit `CHANGELOG.md`, `plugin.json` or `marketplace.json`: an unfolded fragment merged without a bump is legal (`changelog.d/README.md`).

## Scope widening
- docs/evidence/stale-running-state-not-live.md
- accepted: LP-SCOPE 2026-11-30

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
| guard | `loomwright/scripts/guard-finalize-publish.sh` (1522 — the stale rule is part of the guard's own allow/deny decision and sits beside `read_live_session` / `repo_gated`; a sourced module would be a new runtime file the fail-closed `onFailure: block` leaf must load, and a path outside the requirement's Touches) | — | HIGH |
| guard tests | `loomwright/scripts/test-guard-finalize-publish.sh` (1615 — the guard's single self-test home; the new legs and controls reuse its `new_repo`, `run_guard_json`, `payload_full`, `expect` and `mutant` helpers) | — | HIGH |
| projector | `loomwright/scripts/reproject-state-on-terminal.sh` (174), `loomwright/scripts/close-stranded-run.sh` (432) | — | HIGH |
| projector tests | `loomwright/scripts/test-progress-state.sh` (1756 — the suite that already pins the reproject hook, cases 31–34 and 39; the new legs reuse its `init_repo` / `assert_eq` and `REPROJECT_HOOK`), `loomwright/scripts/test-close-stranded-run.sh` (737) | — | HIGH |
| docs | `loomwright/docs/HOOKS.md` (128), `loomwright/docs/TELEMETRY.md` (2534 — the existing reproject-trigger and session close-out paragraphs are edited in place; no new section) | `docs/evidence/stale-running-state-not-live.md` | HIGH |
| release | — | `changelog.d/stale-running-state-not-live.md` | HIGH |

> **Validator-owned surfaces:** `scripts/check-doc-currency.sh` and `loomwright/scripts/test-citation-drift.sh` scan `loomwright/docs/HOOKS.md` and `loomwright/docs/TELEMETRY.md`. Any code citation added there uses a descriptive anchor or a pinned `file:N [pins: …]` form, never a bare line number; no count is restated (house rule).

**Module layout:** the change adds three responsibilities. (1) The whole-log trigger lives in `reproject-state-on-terminal.sh` (174, under the threshold) in place of the tail check. (2) The re-project-without-append lives in `close-stranded-run.sh` (432) in its existing idempotency arm. (3) The stale-root rule lives in `guard-finalize-publish.sh` (reason in its row). E1's predicate mirrors build-state's `LAST_RELEVANT_EVENT` jq line rather than sourcing it: `build-state.sh` is not sourced by the guard today, and extracting a shared module would be a new file outside Touches for a one-line jq filter; the mirror is recorded in `## Touched-file invariants`. No helper is copied: `iso_to_epoch()` already exists in four scripts and `mtime_epoch()` in two (`build-state.sh`, `status-line.sh`, `read-lessons.sh`, `curation-status.sh`; `build-handoff.sh`, `build-floor.sh`), none of them a sourced library. E2 adds no fifth copy: it converts timestamps with jq's `fromdateiso8601` / `now` (jq is already required on this path) and ages mtimes with `find -mmin`, so no shell date/stat helper enters the guard.

## Touched-file invariants

> Grounded at base `9956653de20b629bf51cd5a1ef3cbd30a427a28b`. Every worker re-checks the entries for the files in its lanes before hand-back.

- **`loomwright/scripts/guard-finalize-publish.sh`**
  - **Keep the exit contract:** the allow path exits exactly 0 (`allow() { exit 0; }`) with empty stdout, and every deny is `deny "…"` (exit 2), because the hooks.json leaf is `"command": "bash \"${CLAUDE_PLUGIN_ROOT}/scripts/guard-finalize-publish.sh\""` with `"onFailure": "block"` and NO `|| true`. The new stale line goes to stderr only.
  - **Keep the cheap-first order:** steps (i)–(ii) run no new fork. Step (iii) calls `gated_resolve` before any publish is parsed (`command -v jq >/dev/null 2>&1 || { gated_resolve;` and the `payload unparseable` line); the stale rule must stay unarmed there, so those calls read siblings at face value. It applies only in the `gated_resolve` after `cmd_has_publish` and in the `CHECK_ROOTS` loop.
  - **Keep the face-value reads:** `CHECK_ROOTS=("$ROOT"); ANY_UNK=0` starts with the session root, and the known-target loop (`0) add_check_root "$_r" ;;`) runs before `[ "$ANY_UNK" = 1 ] && add_unknown_roots` — walk-only roots are exactly the ones `add_unknown_roots` adds that were not already present. `repo_gated`'s `[ -n "$_r" ] && [ "$_r" != "$SESSION_ROOT" ] || continue` stays, and the spawn check `root_spawn_pending "$_r" && return 0` stays before the liveness read.
  - **Keep fail-closed reads:** `[ "$_rc" = 4 ] && return 0` (worktrees cannot be listed ⇒ gated) and the host-mode `GATE_UNRESOLVED` deny in the loop stay; host mode unresolved is never STALE.
  - **Mirror:** E1 is build-state's rule `LAST_RELEVANT_EVENT="$(jq -R -r 'fromjson? | select(.event? == "session_end" or .event? == "subtask_complete") | .event' "$LOG_FILE" 2>/dev/null | tail -1)"` (in `build-state.sh`) — same filter, `.event` only. The lease exception reads run-lock's own `run_lock_degraded: pid_source=ppid ttl_only=` stderr line (`note_degraded` in `run-lock.sh`) and the `age=` field of its `LOCKED` line; `liveness` prints exactly one of `alive`, `dead`, `unknown` and always exits 0 (`run-lock.sh` header). Read the run's log/seed from `LOG_DIR` as `resolve_root` set it (host mode: the gate dir).
  - **Keep** `loom_run_owner_seed()` byte-identical (`KEPT BYTE-IDENTICAL to the copies in close-stranded-run.sh and build-state.sh`); `scripts/test-seed-run-owner.sh` asserts it.
  - **Fired by:** the hooks.json `PreToolUse` matcher `Bash`.
  - **Pinned by:** `test-guard-finalize-publish.sh` (the `mutant` controls and the walk-root legs), `test-guard-onfailure.sh` (`for g in guard-test-integrity.sh guard-finalize-publish.sh`), `test-host-mode.sh` (`(c2) guard-finalize-publish denies an unmarked publish under host mode`), `test-run-root.sh`.
- **`loomwright/scripts/reproject-state-on-terminal.sh`** — keep `set -u` / `trap 'exit 0' EXIT` (always exit 0), check 1 (`completed|completed_with_escalation|failed) exit 0 ;;`) BEFORE any log read, check 2b (the `.owner` seed age arm) unchanged, and the jq-free guard (`command -v jq` is checked only after the guard passes). Update the header's `COST DISCIPLINE` paragraph, which today says `TAIL (last 20 lines, not the` whole file. Fired by the hooks.json `PostToolUse` `Bash` matcher (`reproject-state-on-terminal.sh\" || true`). Pinned by `test-progress-state.sh` cases 31–34 and 39 and `test-run-root.sh` (`reproject-state-on-terminal.sh) echo ended`).
- **`loomwright/scripts/close-stranded-run.sh`** — keep the `clear` deny-list (`clear) exit 0 ;;`), the lane and phase ask scopes (`_inbox_pending`), the ownership rules (seed first, then `loom_log_owner`; unknown owner adoptable only when `CC_SESSION_ID` equals `PLUGIN_SESSION_ID`) — all before the idempotency arm — `failed` as the only status it writes, and the always-exit-0 contract. Update the comment above `LAST_LINE=` (it says a closed log means "this run has been closed out"). Fired by the hooks.json `SessionEnd` leaf (`close-stranded-run.sh\" || true`). Pinned by `test-close-stranded-run.sh` (`case4h already-closed log gets NO second session_end (stays at 2 lines)`), `test-seed-run-owner.sh` (`loom_run_owner_seed found in close-stranded-run.sh`), `test-run-lock.sh` (`close-stranded-run.sh seam`).
- **`loomwright/scripts/test-guard-finalize-publish.sh`**, **`test-progress-state.sh`**, **`test-close-stranded-run.sh`** — keep each suite's harness: mutants via `mutant() { MUTF="$TMP/$1.sh"; …` judged `inconclusive` when `MUTOK` is 0 (guard suite); `HARNESS RULE: never pipe a producer into the guard` (payloads via `<<<`); fixtures under the suite's temp dirs with cleanup (a background holder process the test starts is killed in cleanup); `assert_eq` / `ok` / `no` counters and the final result line; no literal case count in comments (house rule).
- **`loomwright/docs/HOOKS.md`** — keep the row heading `PreToolUse (Bash) finalize-publish guard — automate-followups/33`, the row's `**Inert (allow, no jq):**`, `**Gated publishes:**` and `**Known limits (not detected):**` leads, and one table row per hook (the row stays one line). The stale rule goes in that row; the row's sentence "an unknown target is in scope of every live run in the repo" is qualified by it.
- **`loomwright/docs/TELEMETRY.md`** — keep the paragraph that names `scripts/reproject-state-on-terminal.sh` and its no-prompt-instruction rule (`prompt instruction — that is the exact anti-pattern this whole change`); only its `the session log's tail carries a `session_end` event` clause changes. In the `**Session close-out (`SessionEnd` → `close-stranded-run.sh`).**` paragraph add the last-line re-project case.

## Closed enumerations touched

> Sibling grep at base `9956653de20b629bf51cd5a1ef3cbd30a427a28b`: `grep -rnF 'finalize_publish_guard:' --exclude=CHANGELOG.md --exclude-dir=.git --exclude-dir=.supervisor .` → 1 hit in 1 file.

- **`finalize_publish_guard: stale run at <root> (<signal>) not gating`** (sibling: `finalize_publish_guard: denied — `) — must be named in:
  - `loomwright/scripts/guard-finalize-publish.sh` — the `deny()` message, the only producer of this prefix — no change: the new line is a second, stderr-only message beside it, not a value of a closed list. No reader parses the prefix (the one hit), so no consumer list needs extending. The HOOKS.md row documents the line (AC4/AC7).

No status, phase or schema value is added: state.md's closed status enum and the `session_end` record shape are unchanged.

## Pin mutations

Every guard row is a named control built with `mutant` and gated on `MUTOK=1`, `[ -s "$MUTF" ]` and `bash -n "$MUTF"`; the projector rows apply their mutation to a scratch copy of the script in the same way. The code each mutation targets is new, so the Mutation cells describe it; the worker confirms each leg's rc under its mutant before writing the control, and the Phase 4.5 reviewer applies each row.

| Pin | Mutation (one line, applied to the code the pin protects) |
|-----|-------------------------------------------------------------|
| `test-guard-finalize-publish.sh` — L3 (live `run.lock` sibling, `session_end` last ⇒ rc 2) | (m1) make the stale function return STALE for every walk-only `running` root (L3 must return rc 0) |
| `test-guard-finalize-publish.sh` — L3 | (m2) delete the `run-lock.sh liveness` condition from the stale rule, so the lock is ignored (L3 must return rc 0) |
| `test-guard-finalize-publish.sh` — L1 (`session_end` last, no lock ⇒ rc 0 + stale line) | (m3) delete the E1 branch (fresh evidence, so E2 does not fire; L1 must return rc 2) |
| `test-guard-finalize-publish.sh` — L5 (`run-lock.sh` unavailable ⇒ rc 2) | (m4) make the can't-tell outcome of the lock read return STALE instead of LIVE (L5 must return rc 0) |
| `test-guard-finalize-publish.sh` — L6 (known target in a stale-looking sibling, from the primary ⇒ rc 2) | (m5) drop the known-target exclusion in `repo_gated`, so the stale rule applies to every other root (L6 must return rc 0) |
| `test-guard-finalize-publish.sh` — L7 (degraded young lock, `session_end` last ⇒ rc 2) | (m6) delete the degraded-lease exception, so a `dead` / `unknown` liveness is final (L7 must return rc 0) |
| `test-guard-finalize-publish.sh` — L2 (old evidence, no `session_end`, no lock ⇒ rc 0) | (m7) delete the E2 branch (L2 must return rc 2) |
| `test-guard-finalize-publish.sh` — L8 (stale-looking sibling + unparseable payload ⇒ rc 2 `payload unparseable`) | (m8) arm the stale rule from the start (initialise the flag to its armed value), so step (iii)'s `gated_resolve` passes the stale sibling and `perm_fallback` allows (L8 must return rc 0) |
| `test-progress-state.sh` — the 21-rows-after-`session_end` leg (state.md closes) | restore check 2a to `tail -20 "$LOG_FILE" 2>/dev/null \| grep -qF '"session_end"'` (state.md must stay `running`) |
| `test-close-stranded-run.sh` — the last-line-`session_end` owner leg (state.md re-projected, one `session_end`) | restore the idempotency arm to `*'"session_end"'*) exit 0 ;;` with no re-projection (state.md must stay `running`) |
| `test-progress-state.sh` — the `subtask_complete`-after-`session_end` leg (stays `running`) | no-regression leg for AC3: no trigger mutation can turn it red, because build-state decides; its red mutation is in `build-state.sh`'s `LAST_RELEVANT_EVENT` rule (pick `session_end` whenever one exists), already pinned by case 24 — the worker confirms it turns this leg red too |

## Subtask Structure

| # | Title | Acceptance Criteria Subset | Est. Files (modify/create) | Skills | Status |
|---|-------|---------------------------|---------------------------|--------|--------|
| 1 | Close finished runs from their own log, and make the finalize-publish guard's repo-wide walk require corroboration, with legs, mutation controls, docs and evidence | all | 8 modify, 2 create | `skills/quality-checklist/SKILL.md` | LAUNCHABLE |

### Subtask Contracts

```yaml
# Subtask 1
provides:
  - {kind: "file", path: "loomwright/scripts/guard-finalize-publish.sh"}
  - {kind: "file", path: "loomwright/scripts/test-guard-finalize-publish.sh"}
  - {kind: "file", path: "loomwright/scripts/reproject-state-on-terminal.sh"}
  - {kind: "file", path: "loomwright/scripts/close-stranded-run.sh"}
  - {kind: "file", path: "loomwright/scripts/test-progress-state.sh"}
  - {kind: "file", path: "loomwright/scripts/test-close-stranded-run.sh"}
  - {kind: "file", path: "loomwright/docs/HOOKS.md"}
  - {kind: "file", path: "loomwright/docs/TELEMETRY.md"}
  - {kind: "file", path: "docs/evidence/stale-running-state-not-live.md"}
  - {kind: "symbol", path: "docs/evidence/stale-running-state-not-live.md", name: "How fail-closed is kept"}
  - {kind: "file", path: "changelog.d/stale-running-state-not-live.md"}
requires: []
lanes:
  - "loomwright/scripts/guard-finalize-publish.sh"
  - "loomwright/scripts/test-guard-finalize-publish.sh"
  - "loomwright/scripts/reproject-state-on-terminal.sh"
  - "loomwright/scripts/close-stranded-run.sh"
  - "loomwright/scripts/test-progress-state.sh"
  - "loomwright/scripts/test-close-stranded-run.sh"
  - "loomwright/docs/HOOKS.md"
  - "loomwright/docs/TELEMETRY.md"
  - "docs/evidence/stale-running-state-not-live.md"
  - "changelog.d/stale-running-state-not-live.md"
external_requires: []
```

## Parallelism Analysis

single-agent (no fan-out)

The projector group (2 scripts, 2 suites, TELEMETRY.md) and the guard group (guard, suite, HOOKS.md) share no file, but they share the evidence file and the changelog fragment, and the repro in AC11(c) needs both halves; one worker keeps one coherent story, so no split reason is applied.

### Batch Plan
- **Recommended workers:** 1

## Skill References

| Subtask | Skills |
|---------|--------|
| 1 | `skills/quality-checklist/SKILL.md` (pre/post-task gates); the suites' own harnesses, not `skills/unit-testing/SKILL.md` (Jest/Vitest) |

## Risk Assessment

| Risk | Impact | Mitigation |
|------|--------|------------|
| Any STALE verdict widens an allow path of a fail-CLOSED guard; a mistake fails OPEN for unknown-target publishes | HIGH | STALE needs a positive end signal AND no live lock; every unreadable input is LIVE (AC5); seven mutation controls, one per rule part (AC9) |
| A known-target publish reaches `repo_gated` through `GATED=2` before `CHECK_ROOTS` exists; applying the stale rule there to a known target's root would allow a publish the AC says stays gated | HIGH | Exclude known-target run roots in `repo_gated` (Task); leg L6 issued from the primary plus mutation m5 |
| A degraded (TTL-only) lock records a pid that dies at once; reading it as `dead` inside its lease calls a live run stale | HIGH | Lease exception read from run-lock's own `run_lock_degraded` line (no restated TTL); leg L7 + mutation m6 |
| E1 implemented as a text match on `"session_end"` reads a quoted mention as an end signal and fails open | MEDIUM | E1 mirrors build-state's jq `.event` filter exactly (Touched-file invariants); the projector trigger may stay a text match because a false positive there only costs an idempotent projection |
| A whole-log scan in a hook that fires after every Bash call costs more than a 20-line tail on a large log | MEDIUM | Check 1 (state.md not terminal) stays first, so the common case is unchanged; costs measured and committed (AC11 b) |
| E2 reads a log refreshed by foreign appends as fresh | LOW | Errs toward LIVE (fail-closed), accepted by the requirement |
| A test holder process for L3 leaks and keeps the suite's pipe open (`ci-local \| tail` hang) | MEDIUM | Start it detached from the suite's stdout (`sleep 300 >/dev/null 2>&1 &`), record its pid, kill it in the cleanup trap |
| macOS bash 3.2 / BSD userland: `stat -f %m` succeeds with garbage on Linux, `date -d` is GNU-only | MEDIUM | E2 uses neither: jq `fromdateiso8601` / `now` and `find -mmin` behave the same on both; any jq or find failure reads LIVE |
| Step (iii) settles `GATED` before the command is parsed; a stale rule applied there would turn an unreadable publish into an allow (Plan Review attempt 1) | HIGH | The stale rule is armed by a flag only after `PUB_DIRS` is final; leg L8 + mutation m8 |
| Feasibility (Phase 2.5): the evidence file is outside the requirement's Touches | MEDIUM | Asked once at Phase 6 (`LP-SCOPE`); recorded under `## Scope widening` when accepted |

## Configuration
- **Workers:** 1
- **Mode:** single-agent
- **Estimated batches:** 1
- **Base Branch:** main

## Handoff
```
/supervisor job: .supervisor/jobs/pending/2026-11-30-stale-running-state-not-live.md
```

## Outcome
- **Status:** completed
- **Completed:** 2026-11-30T08:31:32Z
- **PR:** https://github.com/vikashruhilgit/loomwright/pull/1053
- **Branch:** feature/stale-running-state-not-live
- **Files changed:** 10
- **Heal loop ran:** true
- **Heal decision:** PASS
- **Heal iterations:** 2
- **Red team advisory:** disabled
- **Until-mergeable dispatched:** false
- **Test guard:** armed
- **Summary:** The projector closes a run whose own log ends in session_end (whole-log trigger; the close-out re-projects without a second append), and the finalize-publish guard passes a walk-only sibling as stale only on E1/E2 with no live lock, LIVE when it cannot tell. Heal round 1 fixed a fail-open on an empty or unreadable run.lock meta, plus two more spots of the same kind. Round 2 added a floor to the E2 threshold override. Round 3 passed with one LOW finding dismissed.

## Not verified
- **The installed plugin's PreToolUse / PostToolUse / SessionEnd hooks firing** — tested by calling the scripts directly; no live Claude Code session fired them (subtask 1)
- **GitHub required ci check** — pending at hand-back (subtask 1)
