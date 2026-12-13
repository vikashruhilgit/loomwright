# A per-repo automation profile (merge, continue, cleanup), set through `/setup automate`

## Status: done
- **PR:** https://github.com/vikashruhilgit/loomwright/pull/1185

Source: owner request, 2026-12-05 — "LW should merge the PR based on project configuration … check all again that CI and review are good, merge it itself and move on to the next"; cleanup and "start a new session / release the lock" should also be configuration.

**As an** owner running `/automate` on several repos (by hand, and from Studio),
**I want** one per-repo profile that says whether Loomwright merges by itself, whether it continues to the next item after a merge, and whether it cleans up safe leftovers without asking,
**so that** I stop answering the same question the same way, and a repo behaves the same whoever starts the run.

### Problem (checked against origin/main, 8dc8bac)

1. **Merge mode is a per-run flag.** `--auto-merge` is "opt-in, default OFF" (`commands/automate.md`); the driver reads the flag, then the run's `## Run Config` `mode:` line, else `safe` (`automate-next-step.sh` `ns_mode`). No config key sets it.
2. **Safe mode parks, it never merges.** A READY item parks `awaiting_merge` and notifies; the next item waits for the owner's `--resume`. `closeout` "never picks the next Queue item" (`skills/automate-loop/per-item-loop.md` §"Post-merge close-out").
3. **Every next item stops for a new session.** Even after an auto-merge, the next PICK in the same coordinator session stops `same_session` — "Start a NEW Claude Code session and run /automate --resume there" (`automate-next-step.sh`, the `same_session` message). `--same-session` is the only override; it is never persisted and covers one pass.
4. **`/setup` covers none of this.** Its modules write `base_branch`, `routing`, memory, rules, statusline, webhook, telemetry. `auto_gates`, `required_checks`, `coordinator_model`, `--cheap`, merge mode, continue/stop and cleanup are not set through it.

## Design (owner decisions, 2026-12-05)

- **One source of truth.** The profile lives in user scope, keyed by repo slug, the same pattern as `~/.claude/loomwright/egress.json` (red-team-hardening item 02 moved consent out of the repo because a repo-relative file let a repo grant itself). Proposed file: `~/.claude/loomwright/automation.json`, `{"schema_version":1,"repos":{"<owner/repo>":{…}}}`. A repo-relative file is never read for these keys.
- **Studio edits the same profile.** Studio's per-repo merge screen writes through Loomwright's writer script; it keeps no policy of its own and reads the profile back for display. Studio's "Approve in Studio" is `merge: ask`; on approval Studio runs `/automate --merge-parked <run_id>`, so the merge still goes through the `--auto-merge` gate (the single sanctioned executor).
- **Missing, unreadable or unknown ⇒ safe.** Never a fallback to another source.

## Acceptance Criteria

**The profile**
- [ ] Keys per repo, each optional: `merge` (`never` | `ask` | `auto`; absent ⇒ `ask`, today's safe park — an unset repo never merges without the owner's decision), `after_merge` (`stop` | `continue`; absent ⇒ `stop`), `cleanup` (`ask` | `auto`; absent ⇒ `ask`), `ignore_checks` (array of check names; see item 093301), `required_checks` (array; the existing review-heal key, now settable here), `required_reviews` (integer ≥ 0; absent ⇒ 0), `trust_unprotected` (bool; absent ⇒ false), `auto_gates` (bool).
- [ ] The profile carries merge, lifecycle, checks and reviews policy only. Model choice (`coordinator_model`, `--cheap`) stays in `.supervisor/config.json` and flags as today and is NOT a profile key, so a host that sets the model per run (Studio's per-playbook setting) never meets a second source for it.
- [ ] A reader, `automation-profile.sh get <repo_root> [<key>]`, resolves the repo slug from `origin` and prints the effective value of each key and its source (`profile` | `default`). A malformed file, an unknown key value or an unresolvable slug prints the default for every key plus one named advisory line, and exits 0 (fail toward safe).
- [ ] A writer, `automation-profile.sh set <repo_root> <key>=<value> … [--by <setup|studio|owner>]`, validates every value against the schema before writing, writes atomically (temp file + rename), refuses an unknown key or value with exit 1 and nothing written, and appends one line to `~/.claude/loomwright/automation.log` (`<utc> <repo> <key>: <old> → <new> by <by>`). `/setup automate` and Studio both write only through it.

**What `/automate` does with it**
- [ ] `merge: auto` makes the run's mode `auto-merge` only when the run names no mode at all. An explicit `--mode safe` (the driver's existing `--mode safe|auto-merge` argument, which a host such as Studio's kernel always passes) or `--auto-merge` is the run's mode; the profile never raises an explicit `--mode safe`. The run's `## Run Config` records `- mode: <mode> (source: flag|profile|default)`, so the owner can see which source decided.
- [ ] Given `merge: auto` or `merge: ask` and a run started with `--mode safe`, when the item reaches READY, then it parks `awaiting_merge` (no merge), and a later `--merge-parked <run_id>` merges it through `gate-eval`. One test case each for `ask` and `auto`.
- [ ] `merge: never` makes the item park `awaiting_merge` and `--merge-parked` refuses with `merge_disabled_by_profile`. A `--auto-merge` / `--mode auto-merge` on that repo is refused with the same reason (the profile is the ceiling). One test case each.
- [ ] Under `merge: auto` (and on `--merge-parked`), the merge still happens only through `gate-eval` with all its conditions re-read live at merge time (including item 093301's all-checks condition). A gate PARK under the profile behaves exactly like a PARK under the flag today.
- [ ] **`required_reviews: N`** adds a gate condition: at the live head, at least N `APPROVED` reviews from distinct non-author accounts whose latest review is not `CHANGES_REQUESTED`, read fresh at merge time (`PARK: required_reviews_unmet <have>/<N>`; an unreadable review list ⇒ `PARK: reviews_unreadable`). It only adds a requirement: GitHub's own `reviewDecision` (condition 3) still applies, and a protected branch requiring more reviews still wins. It is read by the gate itself from the profile, never accepted from `ctx.json` (a `ctx.json` carrying it is refused as a gate-owned key).
- [ ] **`trust_unprotected: true`** has the effect of `--trust-unprotected` on that repo: it covers condition 4 (no enforceable protection, including GitHub Free's paid-plan 403) and nothing else — condition 6 (high-risk) still parks. The gate reads it from the profile itself; `--trust-unprotected` on the command line keeps working and the Run Config records which source applied.
- [ ] `after_merge: continue` lets the coordinator continue to the next Queue item after a merge in the same session (the effect of `--same-session`, persisted for that repo), still bounded by `--limit`. `stop` keeps today's `same_session` stop. Both release the run lock at the same points as today.
- [ ] `cleanup` is passed to `closeout-settle --cleanup <value>` (item 093303).
- [ ] `--parallel N` still refuses auto-merge (`auto_merge_with_parallel`); under `merge: auto` a parallel run prints one line saying the profile's merge setting does not apply to lanes and runs safe.

**`/setup automate`**
- [ ] A new `/setup` module, `automate`, shows the current effective profile for this repo (with sources) in `/setup` status, and walks the owner through setting each key, writing only via `automation-profile.sh set --by setup`.
- [ ] `/setup` status flags `merge: auto` on a repo whose base branch has no enforceable protection and no `required_checks`, with the fix line.
- [ ] The module is registered so `test-setup-module-registry.sh` passes, and has a token-budget entry.

**Must not change**
- [ ] `gh pr merge --squash` is still executed only by `automate-helpers.sh` `gate-eval`; the invariant grep in CLAUDE.md still lists only the sanctioned surfaces.
- [ ] No repo-relative file can turn on `merge: auto`, `after_merge: continue` or `cleanup: auto`.

## Non-goals
- Merging under `--parallel` lanes.
- Model or effort choice of any kind (`coordinator_model`, `--cheap`, routing seats): unchanged, outside the profile.
- Studio's own UI and its lq7 mapping (Studio repo; this story provides the writer script and the behaviour it relies on).
- Declaring the script in `capabilities.json` for hosts: item 2026-12-05-093306.

## Owner decisions
- 2026-12-05 (this session): one source of truth, per repo, in user scope; Studio edits it through Loomwright's writer; missing/unknown ⇒ safe; Studio approval runs `--merge-parked` through the gate.
- 2026-12-05: an unset repo means `merge: ask` (Studio maps its "no policy" to that; a repo that must never merge sets `merge: never`).
- 2026-12-05: `required_reviews` and `trust_unprotected` join the profile (Studio's per-repo review count and trust flag move here); `coordinator_model` and `cheap` stay out of it.
- 2026-12-05: an explicit `--mode safe` is never raised by the profile.

## Validation (must pass before merge)
1. **Static — profile script:** a new `loomwright/scripts/test-automation-profile.sh` passes: get/set round trip, atomic write, invalid key/value refused with nothing written, malformed file ⇒ defaults + advisory, log line per change, unresolvable slug ⇒ defaults.
2. **Static — driver:** `bash loomwright/scripts/test-automate-next-step.sh` passes with cases: profile `merge: auto` and no mode ⇒ mode auto-merge (source profile); `merge: auto` + `--mode safe` ⇒ safe park, then `--merge-parked` merges via the gate; `merge: ask` + `--mode safe` ⇒ park, then `--merge-parked` merges; `merge: never` + `--auto-merge` ⇒ refused; `merge: never` + `--merge-parked` ⇒ refused; `after_merge: continue` ⇒ next PICK proceeds in the same session; `stop` ⇒ `same_session` unchanged; `--parallel` under `merge: auto` ⇒ safe + one line.
2b. **Static — gate:** `bash loomwright/scripts/test-automate-helpers.sh` passes with cases: `required_reviews: 2` with 1 approval ⇒ `PARK: required_reviews_unmet 1/2`; with 2 distinct non-author approvals ⇒ holds; an approver whose latest review is `CHANGES_REQUESTED` not counted; unreadable reviews ⇒ `PARK: reviews_unreadable`; `ctx.json` carrying `required_reviews` ⇒ `ctx_carries_gate_owned_key`; `trust_unprotected: true` on a paid-plan-403 repo ⇒ condition 4 holds, a high-risk diff still parks.
3. **Static — setup:** `bash loomwright/scripts/test-setup-module-registry.sh` passes with the new module.
4. **Static — invariants:** `bash scripts/check-token-budget.sh` and `bash scripts/check-doc-currency.sh` pass; the `gh pr merge --squash` invariant grep lists no new executor.
5. **Static — pre-push:** `bash scripts/ci-local.sh --affected` passes.
6. **Running system:** on a real repo with `merge: auto`, `after_merge: continue`, `cleanup: auto` and a two-item Queue: the first item auto-merges through the gate, closes out without a question, and the second item is picked in the same session.

## Priority: MVP

**Rationale:** removes the questions the owner answers the same way every time (merge, continue, clean up), and gives Studio one setting to edit.

### Assumptions
- Studio's kernel sessions run as the owner and read `~/.claude/loomwright/` (owner statement, 2026-12-05).
- Anything running as the owner can still write a user-scope file; the single writer plus its log makes a change visible, it does not make it impossible.

### Dependencies
- Depends on: 2026-12-05-093301, 2026-12-05-093302, 2026-12-05-093303
- Blocks: 2026-12-05-093306 (capabilities declaration)

## Depends on
2026-12-05-093303-one-close-out-leftover-handler-for-every-path.md

## Touches
loomwright/scripts/automation-profile.sh
loomwright/scripts/test-automation-profile.sh
loomwright/scripts/automate-helpers.sh
loomwright/scripts/test-automate-helpers.sh
loomwright/scripts/automate-next-step.sh
loomwright/scripts/test-automate-next-step.sh
loomwright/scripts/automate-lanes.d/notify-guards.sh
loomwright/scripts/test-automate-lanes.sh
loomwright/commands/setup.md
loomwright/skills/setup/SKILL.md
loomwright/scripts/test-setup-module-registry.sh
loomwright/commands/automate.md
loomwright/skills/automate-loop/run-file.md
loomwright/skills/automate-loop/modes-and-merge-gate.md
loomwright/skills/automate-loop/per-item-loop.md
loomwright/docs/prompt-token-budgets.json
loomwright/docs/ARCHITECTURE_CONTRACTS.md
changelog.d/per-repo-automation-profile.md

<!-- loomwright:requirement-closeout -->
## Status: done
- **Completed:** 2026-12-13T21:25:53Z
- **Brief:** .supervisor/jobs/done/2026-12-13-per-repo-automation-profile.md
- **PR:** https://github.com/vikashruhilgit/loomwright/pull/1185
