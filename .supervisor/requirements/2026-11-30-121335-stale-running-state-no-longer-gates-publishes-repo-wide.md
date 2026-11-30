# A finished run's stale `running` state.md no longer gates publishes repo-wide

## Status: done
- **PR:** https://github.com/vikashruhilgit/loomwright/pull/1053

**Story: A finished run's stale `running` state.md no longer gates publishes repo-wide: the projector closes it, and the finalize-publish guard needs corroboration before a sibling's `running` counts as live** (type: story)

**As an** owner running Supervisor and `/automate` runs across several worktrees of one repo,
**I want** a finished run's `## Session` to be closed once its own log ends in `session_end`, and `guard-finalize-publish.sh` to stop treating another worktree's `status: running` as a live run unless something corroborates it,
**so that** one dead worktree can no longer deny every unknown-target publish in the repo indefinitely, while a really live run still gates.

Source: GitHub issue https://github.com/vikashruhilgit/loomwright/issues/1048 (and its two comments: five finished worktrees left `running`, hand-fixed 2026-11-30).

## Problem

Two causes, both reproduced 2026-11-30 on 9956653 (origin/main) in a scratch repo.

**Cause A — nothing re-projects state.md once its one trigger is missed.** `build-state.sh` itself is correct: replaying puffin's real `state.md.bak-2026-11-30` and its own log (`.supervisor/logs/81d1e7b2….jsonl`, last relevant event `session_end` `completed_with_escalation`) through current-main `reproject-state-on-terminal.sh` closes it to `completed_with_escalation` / `LOOP`. The defect is in the triggers:

- **(A1)** `reproject-state-on-terminal.sh` (PostToolUse[Bash]) looks for `"session_end"` only in the log's last 20 lines (`tail -20 … | grep -qF '"session_end"'`). Rows appended after `session_end` — a following drain's `agent_lifecycle` / `token_ledger` rows land in the finished run's log (puffin's log holds 135 `agent_lifecycle` rows) — push it out of that window, and from then on nothing projects the run closed.
- **(A2)** `close-stranded-run.sh` (SessionEnd) exits without projecting when the log's last line is already a `session_end` (the `LAST_LINE` `*'"session_end"'*) exit 0` arm). `build-state.sh` skips a projection under a held `.state.lock` by design, trusting the next event; after `session_end` there may be no next event.

**Cause B — the guard's repo-wide walk takes `running` at face value.** `repo_gated` and the CHECK_ROOTS loop (roots added by `add_unknown_roots` from `lw_repo_run_roots`) call `read_live_session`, whose only liveness signal is `status: running|checkpoint`. An unknown publish target is in scope of every live run in the repo, so one dead sibling denies every unknown-target publish from every worktree.

## Evidence — reproduced 2026-11-30 on 9956653

| case | setup | result on main |
|---|---|---|
| A0 control | state.md `running`; own log = `subtask_complete`, `session_end completed`; reproject hook | closed: `completed` |
| A1 | same log + 21 `agent_lifecycle` rows after `session_end`; reproject hook | **stays `running`** |
| A2 | same log; hook run while `.state.lock` is held, lock removed, then SessionEnd `close-stranded-run.sh` from the owner session | **stays `running`** |
| B | primary checkout + linked worktree whose state.md is `running`, own log ends in `session_end`, no `run.lock`; from the primary, `cd "$D" && gh pr create -R octo/other --title t --body b` (unknown target) | **rc 2** `no finalize-gate marker for plugin session plugsess-dead-0001 at run root …/b-sib` |

Signals on the five real worktrees (chromis, dolphin, puffin, seadragon, yellowtail, read-only, from their backups): none held `.supervisor/run.lock`, none had an `.owner` seed, 4 of 5 own logs held no `session_end` / `subtask_complete` (their `session_end` went to the primary's log, #996), puffin's own log ended in `session_end`.

## Goal

The projector closes a run whose own log ends in `session_end`, whatever follows it. The guard counts another worktree's `running` state.md as live only when something corroborates it, treats it as stale when there is positive evidence the run ended and no live lock, and stays fail-closed whenever it cannot tell.

## Acceptance criteria

**Projector (Cause A). The first two fail on today's code:**
- [ ] Given a non-terminal state.md whose run root's own log has `session_end` as the last of {`session_end`, `subtask_complete`}, when any number of other lines follow it (21+ included) and a Bash tool call completes, then `reproject-state-on-terminal.sh` invokes `build-state.sh` and `## Session` reads the `session_end`'s status with phase `LOOP`. The trigger no longer depends on a fixed tail window. The state.md-not-terminal check still short-circuits first; the PR states the measured no-op and log-scan cost.
- [ ] Given a non-terminal state.md and a log whose last line is already a `session_end`, when the owner session ends (SessionEnd), then `close-stranded-run.sh` re-projects via `build-state.sh` and appends no second `session_end` (the log holds exactly the one it had).
- [ ] Unchanged: a `subtask_complete` after a `session_end` keeps `running` (the ordering rule); the staleness backstop, field preservation and always-exit-0 hold.

**Guard (Cause B):**
- [ ] For a run root reached only by the repo-wide walk — another worktree's root, in `repo_gated` and in the roots `add_unknown_roots` adds for an unknown target — a `running|checkpoint` state.md counts as LIVE only with corroboration. Otherwise it is STALE, and that root is passed (not a live run) for the unknown-target publish. The exact rule, implemented and documented in the guard's header and the `loomwright/docs/HOOKS.md` finalize-publish row in the same change:
  - **STALE iff ALL of:** (1) no pending `/automate` spawn at that root (the existing check, unchanged); (2) the root's run lock shows no live holder: `run-lock.sh liveness --root <R>` prints `unknown` (no lock, no recorded pid) or `dead`, except that a held lock younger than its TTL lease whose `pid_source` is the degraded TTL-only kind counts as alive; (3) at least one positive end signal: **(E1)** in the root's own session log `<sid>.jsonl`, the last of {`session_end`, `subtask_complete`} is `session_end` (build-state's ordering rule), or **(E2)** the newest evidence of activity — the newest `ts` of any line in that log, the `.owner` seed's `started_at`, the state.md mtime and the log mtime — is older than `LOOMWRIGHT_STALE_RUN_SECONDS` (default 86400, the projector's existing backstop threshold).
  - **CAN'T TELL ⇒ LIVE** (fail-closed, the deny is unchanged): `run-lock.sh` missing or printing anything else, `liveness` `alive`, jq missing, a log that is unreadable or unparseable with no E2 age readable, any timestamp or mtime that cannot be parsed, host mode unresolved. No new opt-out.
- [ ] Unchanged and still read at face value: the session's own run root and the run root of every KNOWN publish target. A publish in a run's checkout on its branch is still gated whatever the corroboration; the escape stays `write-marker` / `close-stranded-run.sh`. The guard never writes state.md.
- [ ] A stale root is never passed silently: the guard prints one stderr line `finalize_publish_guard: stale run at <root> (<signal>) not gating`; the allow still exits 0 with empty stdout.

**Tests and mutations:**
- [ ] `test-guard-finalize-publish.sh` legs: a sibling `running` seed whose own log ends in `session_end`, no lock ⇒ unknown-target publish ALLOWED (fails today); a sibling `running`, no `session_end`, all evidence older than the threshold, no lock ⇒ allowed; a sibling `running` with a LIVE `run.lock` (holder = a long-lived process the test owns) ⇒ still DENIED; a sibling `running`, fresh evidence, no `session_end`, no lock ⇒ still DENIED (can't tell); `run-lock.sh` unavailable ⇒ DENIED; a known-target publish in a sibling run's checkout on its branch with `session_end` last ⇒ still DENIED (scope unchanged).
- [ ] Mutation controls in the suite's `mutant` style, each turning its leg red and reporting `inconclusive` when its `sed` did not change the guard: (m1) every sibling `running` treated as stale (the live-lock leg is allowed); (m2) the lock ignored (the live-lock leg is allowed); (m3) E1 dropped (the `session_end` leg is denied); (m4) can't-tell treated as stale (the run-lock-missing leg is allowed).
- [ ] `test-progress-state.sh` (or the suite that pins the reproject hook): the 21-lines-after-`session_end` leg closes state.md (fails today), and a `subtask_complete` after `session_end` stays `running`. `test-close-stranded-run.sh`: last-line `session_end` + non-terminal state.md ⇒ re-projected, exactly one `session_end` in the log (fails today). A mutation control restores `tail -20`, another the silent exit; each turns its leg red.

**PR body:**
- [ ] The PR body explains how fail-closed is kept: STALE needs a positive end signal AND no live lock; everything unreadable stays live; the session's own root and known targets are unchanged; the guard stays `onFailure: block` with no `|| true`.

## Non-goals

- A `/janitor` stale-run row (the issue's fallback idea): not in this story.
- Undoing or redoing the five hand fixes (`state.md.bak-2026-11-30` backups stay as they are).
- The here-doc text false deny noted while filing #1048 (the quote-aware split shipped in #1050).
- Any change to `run-lock.sh` semantics, or to `build-state.sh`'s ordering rule or staleness backstop.

## Owner decisions

- 2026-11-30 (owner via coordinator): fix both causes in one requirement. ACs from the owner: build-state closes `## Session` on `session_end` in the run's own log; the guard treats a `running` state.md as live only with corroboration (for example a live session process, a fresh heartbeat or lock, or a run file not marked done), otherwise it is stale; stale counts as not-a-live-run for unknown-target publishes, but stays fail-closed when it truly cannot tell, with the exact rule documented; tests and mutations for each.
- 2026-11-30 (owner via coordinator): this changes a fail-closed guard, so the PR body must explain how fail-closed is kept. If the test-integrity guard denies an edit to a protected file, the run stops and reports; no opt-out without the owner's approval.
- The run-file signal the owner offered was evaluated and dropped (see Assumptions); the lock, the run's own log and activity age carry the rule instead.

## Priority: MVP

**Rationale:** a single dead worktree silently blocks unrelated publishes across the whole repo until someone hand-edits a file, and the condition recurs on every killed or misrouted run.

### Assumptions
- Defect evidence: reproduced — the reproject hook, `close-stranded-run.sh` and the guard were run directly on 9956653 in a scratch repo (the Evidence table), plus a replay of puffin's real state.md backup and own log.
- Every Supervisor run takes `run-lock.sh acquire` as its first Phase 0 action and releases it at the completion tail (`loomwright/agents/supervisor.md` §Phase 0), so a live run holds a live lock at its run root; `run-lock.sh liveness` is read-only and always exits 0.
- `/automate` run files under `.supervisor/automate/` are synced history (dozens per worktree, some `paused`) and cannot be tied to one state.md, so "run file not marked done" is not used as a signal.
- E2 may read a log refreshed by foreign appends as fresh; that errs toward LIVE (fail-closed), which is accepted.
- `guard-finalize-publish.sh`, `reproject-state-on-terminal.sh`, `close-stranded-run.sh` and their suites are not expected to be on the test-integrity guard's protected list; if an edit is denied, the worker stops and reports.

### Dependencies
- Depends on: none.
- Blocks: none.

### Risks
- Any STALE verdict widens an allow path of a fail-CLOSED guard. A mistake fails **open** for unknown-target publishes; hence each rule part has a mutation control and every unreadable input stays live.
- Scanning the whole log in a hook that fires after every Bash call costs more than a 20-line tail; the not-terminal check must stay first so the common case is unchanged.
- A degraded (TTL-only) lock records a pid that dies at once; reading it as `dead` inside its lease would call a live run stale, so the lease exception is required.

### Handoff
Ready for: `/launch-pad goal: ".supervisor/requirements/2026-11-30-121335-stale-running-state-no-longer-gates-publishes-repo-wide.md"`.

## Validation (must pass before merge)

1. **Static — suites:** `bash loomwright/scripts/test-guard-finalize-publish.sh`, `bash loomwright/scripts/test-progress-state.sh`, `bash loomwright/scripts/test-close-stranded-run.sh` and `bash loomwright/scripts/test-run-root.sh` pass with the new legs, and every mutation control reports its mutant red.
2. **Static — the repro:** the Evidence table is re-run against the changed scripts: A1 and A2 close state.md, B is allowed with the stale stderr line, and a sibling holding a live `run.lock` is still denied.
3. **Static — CI:** `bash scripts/ci-local.sh --affected` passes locally, and GitHub's required `ci` check passes.

## Depends on
none

## Touches

loomwright/scripts/guard-finalize-publish.sh
loomwright/scripts/test-guard-finalize-publish.sh
loomwright/scripts/reproject-state-on-terminal.sh
loomwright/scripts/close-stranded-run.sh
loomwright/scripts/test-progress-state.sh
loomwright/scripts/test-close-stranded-run.sh
loomwright/docs/HOOKS.md
loomwright/docs/TELEMETRY.md
changelog.d/stale-running-state-not-live.md

<!-- loomwright:requirement-closeout -->
## Status: done
- **Completed:** 2026-11-30T09:46:19Z
- **Brief:** .supervisor/jobs/done/2026-11-30-stale-running-state-not-live.md
- **PR:** https://github.com/vikashruhilgit/loomwright/pull/1053
