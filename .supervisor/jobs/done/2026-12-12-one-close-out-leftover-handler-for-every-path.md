# Supervisor Job: One close-out leftover handler for every path

## Environment
- **Project:** loomwright (lane clone L7 of run automate-2026-12-09-005520)
- **CLAUDE.md:** ✓ Found (fresh)
- **Git:** clean (0 files), branch: main
- **GitHub CLI:** ✓ Authenticated
- **Blockers:** 0 | **Warnings:** 0
- **Source requirement:** .supervisor/requirements/2026-12-05-093303-one-close-out-leftover-handler-for-every-path.md
- **Base commit:** 74679da721506f8efc50bc9e560541378b83e0e0

## Feasibility

| # | Check | Verdict | Detail |
|---|-------|---------|--------|
| 1 | Tech Stack Compatibility | GO | bash 3.2-portable scripts + git/gh, the stack every touched script already uses |
| 2 | Dependency Availability | GO | no new dependency: git (`merge-base --is-ancestor`, `branch -f`, `worktree remove`), gh, jq, the repo's own `worktree-salvage.sh` / `run-lock.sh` / `resolve-base-branch.sh` |
| 3 | Architecture Fit | GO | git mutators live behind `automate-trail.sh` (the helpers header's carve-out); the new handler is one more trail module there |
| 4 | Scope vs Supervisor Capability | CAUTION | > 12 files changed ⇒ `context-bound` split into 3 subtasks (one core, two caller groups) |
| 5 | Hard Blockers | GO | dependency 2026-12-05-093302 is merged (wave 2, lane L4 PR #1154 at base) |

**Overall Verdict:** CAUTION

## Task
**Goal:** Every close-out caller — sequential SYNC, RECONCILE, the superseded-drain close-out, `closeout-others`, the merge watcher, `--auto-merge` SYNC and a lane's `lane-convert-ready` — hands the output of its `closeout` call to ONE new helper, `automate-helpers.sh closeout-settle`, which classifies each leftover as `safe` or `unsafe` from one table, cleans safe ones with no question under `--cleanup auto`, and turns everything else into the same question / park / lane marker on every path.

**Problem Statement:**
The owner, whose PRs are merged by hand, by the merge watcher or by auto-merge, in sequential runs or lanes, needs close-out to treat leftovers the same way everywhere because today three handlers disagree.
Currently the sequential loop classifies leftovers (`closeout-classify`) and asks `AUT-LEFTOVER` with no class or command (the owner answered "what is this?" on 3 of 7 asks), the merge watcher never classifies at all (a leftover branch or refused sync is silently dropped), and lanes write a `.closeout-leftover` marker that only a human can clear. This causes recurring `closeout: leftover_branch` / `leftover_sync` telemetry (#1088, #928, #871) and owner interruptions for leftovers that cannot lose work.
Success looks like: the same leftover state produces the same classification and action through every caller (a shared fixture set proves it), safe leftovers are cleaned without a question under `auto`, and the owner is stopped only for unpushed or unreachable work.

## Design decisions
- decision: where the one leftover handler (`closeout-settle`) lives (T2 — a new module)
  chosen: a new trail module `loomwright/scripts/automate-trail.d/closeout-settle.sh`, sourced by `automate-trail.sh` after `sweep.sh` and reached as `automate-helpers.sh closeout-settle` through the dispatcher's existing delegation to `automate-trail.sh`
  rejected: append to `automate-helpers.d/resume.sh` beside `closeout-classify` — the helpers header says the helpers process "never runs git mutations of its own" (only its named trail/lanes carve-outs do), and settle runs `git branch -D` / `git worktree remove` / `git branch -f` (architecture fit: no)
  rejected: append to `automate-trail.d/closeout.sh` — 445 lines at base, past the 500-line Module-layout threshold after ~250 more, and its header keeps `NEVER: … `git branch -d` / ancestry inference` for closeout itself (blast radius: partial)
  evidence: `grep -n "never runs git mutations of its own" loomwright/scripts/automate-helpers.sh` (header); `sidecar-check|trail-pr|closeout|trail-unstage|trail-gate) exec bash "$(dirname "$0")/automate-trail.sh"` (the delegation case); `wc -l automate-trail.d/closeout.sh` = 445
  revisit when: a second git-mutating leftover handler appears outside close-out (then a shared `automate-trail.d/` library module)
  status: confirmed
- decision: how a caller that cannot ask (merge watcher, lane) records leftovers for later (T4 — one mechanism every caller shares)
  chosen: reuse the existing `<run_id>.closeout-leftover` marker beside the run file (today lane-only, written by `lane-convert-ready`) as the ONE record, written and cleared only by `closeout-settle --record-marker`; RECONCILE reads it for the sequential run, `fleet-closeout` / `lane-remove` keep reading it for lanes
  rejected: a new `## Current` pause_reason or a `## Progress`-line scan — a new value in `CURRENT_PAUSE_ENUM` and its closed lists, and a Progress scan is a second, text-parsed record (reversibility: no)
  rejected: a new sidecar name — a second marker for the same fact, beside the lane one (blast radius: no)
  evidence: `grep -n "closeout-leftover" loomwright/scripts/automate-lanes.d/remove.sh loomwright/scripts/automate-lanes.d/wave.sh loomwright/scripts/automate-lanes.sh` — written by remove.sh, read by wave.sh's `fleet-closeout` and remove.sh's `lane-remove` refusal, listed in automate-lanes.sh's Files block
  revisit when: item 093304 (automation profile) needs the record to carry a profile decision
  status: confirmed

## Acceptance Criteria

**One handler**
- [ ] AC1 — Given any `closeout` invocation's output, when a caller handles it, then it pipes that output to `automate-helpers.sh closeout-settle <runfile> <item> --pr <pr_url> [--cleanup auto|ask] [--session-id <sid>] [--record-marker]` (stdin = ONE closeout invocation's output), and `closeout-settle` is the only place leftovers are classified and acted on: every caller of `closeout` — `ns_sync` (sequential and `--auto-merge` SYNC), `ns_reconcile_merged` (RECONCILE), `ns_superseded`, `ns_merge_closeout` (the merge-parked `merge-closeout` step), the `leftover` gate's `Clean up now` re-run, `closeout-others` (`automate-trail.d/finalize.sh`), `automate-merge-watch.sh` and `lane-convert-ready` (`automate-lanes.d/remove.sh`) — calls it, and `grep -rn "closeout-classify" loomwright/scripts --include='*.sh'` outside `automate-helpers.d/resume.sh` (its definition), `automate-helpers.sh` (its dispatch/usage), `automate-trail.d/closeout-settle.sh` (its one caller), comment lines in `automate-trail.d/closeout.sh` and `automate-trail.sh` (they describe classify, which settle still reuses, and stay true) and test files prints nothing.
- [ ] AC2 — Given a leftover row, when `closeout-settle` classifies it, then it gets exactly one class from ONE table, `SETTLE_TABLE` in `automate-trail.d/closeout-settle.sh`, re-probed against LIVE git state (never inferred from the detail text alone):
  - **safe** — (a) the PR's local head branch whose tip `git merge-base --is-ancestor <tip> <merged headRefOid>` holds and which no worktree has checked out ⇒ command `git branch -D <branch>`; (b) a linked worktree on the head branch whose HEAD is an ancestor of the merged head, clean (`git status --porcelain` empty), and whose `worktree-salvage.sh <wt> --reason "automate closeout" --ignored --allow-unsalvaged` last line reads `ignored: ok …` ⇒ removed through the same salvage-then-`git worktree remove` (never `--force`) path closeout step 3a uses; (c) a sync refused only because the primary is on another clean branch (`primary checkout is on … (neither … nor the PR head)` with an empty `git status --porcelain --untracked-files=no`), the base branch checked out in NO worktree, and the local base an ancestor of `origin/<base>` after `git fetch -q origin <base>` ⇒ command `git branch -f <base> origin/<base>`.
  - **unsafe** — everything else: a tip / HEAD not reachable from the merged head (unpushed commits), a dirty tree, a local base ahead of `origin/<base>`, a failed salvage, every `stamp` / `checkoff` / `current` / `guard` / `gate` / `lock` / `unknown` / `none` / `classify` step row, any probe that fails or cannot read state (no `--pr`, `gh pr view` failing, an unresolved base) — fail CLOSED to unsafe.
  `closeout-settle` reuses `closeout-classify` (`CLOSEOUT_TABLE`, unchanged) for complete-vs-leftover; `SETTLE_TABLE` only splits the leftover rows.
- [ ] AC3 — Given `--cleanup auto`, when a leftover is safe, then it is cleaned with no question and the run file gets exactly one `## Progress` line `closeout: cleaned <kind> <name> — <why safe>` (kind ∈ `branch|worktree|sync`, written through `automate-helpers.sh progress-append`), and stdout carries one `closeout-settle: cleaned <kind> <name> — <why safe>` line. Given `--cleanup ask` — the default when the flag is absent, and the value any invalid `--cleanup` value falls back to — nothing is cleaned, and every leftover is printed as one row `leftover<TAB><run><TAB><item><TAB><pr><TAB><step><TAB><detail><TAB><class><TAB><command>` (the first six columns are exactly `closeout-classify`'s row, so existing readers of columns 1–6 keep working). A run whose leftovers were all cleaned prints `complete` last; `run_lock_held` rows pass through unchanged and nothing is cleaned while a live process holds the run lock.
- [ ] AC4 — Given an unsafe leftover, when any caller handles it under any `--cleanup` value, then it is never cleaned, and its row's `<command>` column is the salvage command (e.g. `git log --oneline <merged-head>..<branch>` then `git push origin <branch>` for unpushed commits, `git -C <wt> status` for a dirty tree) — printed, never run. The `AUT-LEFTOVER` question (interactive) names `<run> <step> — <detail>`, the class and the command (`[safe] would run: <command>` / `[unsafe — <why>] to salvage: <command>`) and offers `Clean up now` only for a safe row (`Keep and continue` · `Stop` for an unsafe one); the `closeout_leftover` park (cannot ask) writes one `## Progress` line per row carrying the same class and command; in a lane, `--record-marker` writes the `<run_id>.closeout-leftover` marker and `fleet-closeout`'s `human — <lane> closeout leftover: …` line names the leftover, why it is unsafe and the salvage command.
- [ ] AC4b — `--record-marker` contract (Subtask 1 fixes it in `closeout-settle.sh`'s header; Subtasks 2 and 3 only read it): the gate on `## Current` lives in `closeout-settle`, never in a caller — every caller that cannot ask passes `--record-marker` unconditionally. With it, settle (a) writes `<rf dir>/<run_id>.closeout-leftover` — line 1 a ≤ 200-char human summary `<kind> <name> — <why unsafe or "safe, not cleaned under ask">; to salvage: <command>`, then the remaining 8-column rows — ONLY when the run file's `## Current` item line names `<item>` at `status: done` (closeout reconciled it); otherwise it writes no marker and prints `closeout-settle: marker not written — ## Current not done (the next closeout retries)`, because a not-done merged item is closed out again by the next RECONCILE / `lane-convert-ready` re-run anyway; (b) removes an existing marker when the settle ends `complete`. The lane's existing rule (a marker only once `## Current` reads done) and the watcher's rule are then the same rule.

**Same result on every path**
- [ ] AC5 — Given the shared fixture set `loomwright/scripts/fixtures/closeout-leftover/` (`cases.tsv`: one row per case with its expected class and its expected action under `auto` and under `ask`; `make-state.sh`: builds each case's scratch repo state), when each case is driven through sequential SYNC (`test-automate-next-step.sh`), the merge watcher (`test-automate-trail.sh`) and `lane-convert-ready` (`test-automate-lanes.sh`), then each suite asserts the `cases.tsv` outcome for its own caller — the same class and the same action (cleaned / asked / parked / recorded) on every path. The set covers at least: stale ancestor branch (safe), clean worktree at an ancestor HEAD (safe), primary on another clean branch (safe sync), branch with an unpushed commit (unsafe), dirty worktree (unsafe), local base ahead of origin (unsafe sync), a non-git step leftover such as `stamp` (unsafe).
- [ ] AC6 — Given the merge watcher closes out a merged PR, when `closeout` got past its guards, then it pipes the output to `closeout-settle … --record-marker --cleanup <its --cleanup value, default ask>`: safe leftovers are cleaned under `auto`; every leftover left over is named in its notify text and `## Progress` line (never dropped silently) and, per AC4b, written to the `<run_id>.closeout-leftover` marker when `## Current` reads done (when it does not, the next RECONCILE closes the item out again and its settle routes the rows to the gate), and the next `--resume` RECONCILE of that run reads the marker, re-runs `closeout` + `closeout-settle` on live state and routes the remaining rows through the `leftover` gate exactly once (a `Keep and continue` answer or a `complete` re-settle removes the marker; `Stop` parks `closeout_leftover` and keeps it). `automate-merge-watch.sh` accepts `--cleanup auto|ask` (default `ask`) and passes it through; nothing sets it to `auto` by default — where the setting comes from is item 093304.

**Must not change**
- [ ] AC7 — Given a worktree leftover, when anything removes it, then the removal goes through closeout step 3a's salvage gate (clean after `worktree-salvage.sh … --ignored --allow-unsalvaged`, last line `ignored: ok`), extracted into ONE function in `automate-trail.d/closeout.sh` that both closeout step 3a and `closeout-settle` call; closeout's own printed `closeout: …` lines stay byte-identical (`test-automate-trail.sh`'s CL1 template guard stays green).
- [ ] AC8 — Given any close-out path, when it runs, then nothing in `closeout` or `closeout-settle` (the code that closes out and settles leftovers — a caller's own pre-existing steps, such as `lane-convert-ready`'s metadata pushes, are out of scope and unchanged) runs `gh pr merge`, `git push`, `git merge`, `git reset`, `git stash` or a remote-branch delete (`git push --delete` / `git push origin :<b>`): `grep -nE 'gh pr merge|git push|git merge |git reset|git stash' loomwright/scripts/automate-trail.d/closeout-settle.sh` matches only inside printed salvage-command strings, never an executed command.

**Validation evidence**
- [ ] AC9 — Given the requirement's Validation 4 (running system), when the real `automate-merge-watch.sh` closes out a merged item with a stale local branch left behind (a scratch repo whose `gh` stub reads the PR `MERGED`, the real scripts otherwise), then a committed evidence file `docs/evidence/one-closeout-leftover-handler.md` contains the line `Verdict: PASS for 2026-12-05-093303-one-close-out-leftover-handler-for-every-path Validation 4` once (column 0, outside any fence, above the fenced output with no other `Verdict:` line between), directly followed by the line `Scope: stubbed gh, scripted run of the real automate-merge-watch.sh — a live hand-merge is still pending (the owner's first hand-merge after release; the coordinator is told at re-gate)`, and the fenced output of both runs: under `--cleanup auto` the branch is gone and the run file carries `closeout: cleaned branch …`; under `--cleanup ask` the branch is kept and listed in the `<run_id>.closeout-leftover` marker; and the PR body links to it.
- [ ] AC10 — Given the lane rule (an N > 1 wave lane never bumps), when the PR is opened, then it carries `changelog.d/one-closeout-leftover-handler.md` and no edit to `CHANGELOG.md`, `loomwright/.claude-plugin/plugin.json` or `.claude-plugin/marketplace.json`, and `bash scripts/check-version-bump.sh` passes.
- [ ] AC11 — Given the requirement's Validation 1 and 3, when the work is done, then `bash loomwright/scripts/test-automate-helpers.sh --group <the group holding 21-closeout-settle>` passes with one case per `SETTLE_TABLE` row (safe and unsafe), each run under `--cleanup auto` and under `--cleanup ask`, and `bash scripts/ci-local.sh --affected` passes. Every new test part is registered in its runner's `*_PARTS` list AND in an EXISTING `*_GROUPS` entry (no new group number — a new group needs a new `test-<suite>.<N>.sh` pool wrapper).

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
| core (Subtask 1) | `loomwright/scripts/automate-trail.sh` (285), `loomwright/scripts/automate-trail.d/closeout.sh` (445), `loomwright/scripts/automate-helpers.sh` (1324 — the dispatcher is the single authority for the delegation case and the `#:` usage line; 3 lines added), `loomwright/scripts/automate-helpers.d/resume.sh` (410 — comment only: classify's one caller is now settle), `loomwright/scripts/fixtures/automate-helpers-help/hdr-trail.golden` (15), `loomwright/scripts/test-automate-helpers.sh` (491 — TAH_PARTS registration only), `loomwright/skills/automate-loop/helpers.md` (64) | `loomwright/scripts/automate-trail.d/closeout-settle.sh` (the handler + `SETTLE_TABLE` — its own module: separate concern, and closeout.sh would pass the threshold), `loomwright/scripts/fixtures/closeout-leftover/cases.tsv`, `loomwright/scripts/fixtures/closeout-leftover/make-state.sh`, `loomwright/scripts/test-automate-helpers.d/21-closeout-settle.sh`, `changelog.d/one-closeout-leftover-handler.md` | HIGH |
| sequential callers (Subtask 2) | `loomwright/scripts/automate-next-step.sh` (5445 — the seven caller seams and the gate live in its existing step functions `ns_sync` / `ns_reconcile_merged` / `ns_superseded` / `ns_merge_closeout` / `ns_leftover*` / `ns_reconcile`; no new responsibility beyond replacing the classify calls and reading the marker, so no new module), `loomwright/scripts/automate-trail.d/finalize.sh` (498 — `closeout_others` swaps its classify call for settle; net ≈0 lines), `loomwright/scripts/lane-policy.sh` (481), `loomwright/docs/LANE_GATES.md` (106), `loomwright/skills/automate-loop/per-item-loop.md` (132), `loomwright/docs/loop-inventory/automate-loop.md` (812 — the AL rows are its single authority; edit in place; Subtask 2 is its ONLY editor), `loomwright/scripts/test-automate-trail.d/05b-closeout-others.sh` (702 — rewrite the NT6 `nt_sync_ok` driver grep and the per-item-loop text pin to the settle call; in place), `loomwright/scripts/test-automate-next-step.sh` (3212 — TNS_PARTS/TNS_GROUPS registration, the `cls_helpers` stub gains a `closeout-settle)` arm, and `leg_leftover_retry` (P7) is rewritten to the settle names; in place), `loomwright/scripts/fixtures/automate-golden/closeout-leftover-gate-non-interactive/` (expected.md, expected.out — only if the park line text changes), the case dirs `loomwright/scripts/fixtures/automate-golden/{sync-closeout-no-trail,reconcile-closeout-merged,drain-superseded-by-merge}/` (they replay per-item-loop's prose: `closeout-classify …` steps in `steps` become `closeout-settle …` steps and each case's `expected.out` — which echoes every `steps` line — and, if Progress lines change, `expected.md` are regenerated with it; or the worker records in the PR why a case keeps classify), `loomwright/docs/result-schemas/automate-run.md`, `loomwright/commands/automate.md`, `loomwright/docs/rationale/automate-loop.md` (only lines that name `closeout-classify` as a caller's leftover handler — pointed at `closeout-settle`) | `loomwright/scripts/test-automate-next-step.d/22-closeout-settle.sh` | MEDIUM |
| watcher + lanes (Subtask 3) | `loomwright/scripts/automate-merge-watch.sh` (577 — the MERGED branch is the one seam; in-place swap), `loomwright/scripts/automate-lanes.d/remove.sh` (543 — `lane-convert-ready`'s classify block is replaced by one settle call; net shrink), `loomwright/scripts/automate-lanes.d/wave.sh` (517 — the `human —` line text only), `loomwright/skills/automate-loop/lanes.md` (136), `loomwright/scripts/test-automate-trail.sh` (462 — TAT_PARTS), `loomwright/scripts/test-automate-lanes.sh` (346 — TAL_PARTS) | `loomwright/scripts/test-automate-trail.d/07-closeout-settle-watcher.sh`, `loomwright/scripts/test-automate-lanes.d/15-closeout-settle.sh`, `docs/evidence/one-closeout-leftover-handler.md` | MEDIUM |

**Extract row:** extract `_co_wt_remove <wt>` (closeout step 3a's salvage → clean check → `git worktree remove` body) into a function in `loomwright/scripts/automate-trail.d/closeout.sh`; closeout step 3a and `closeout-settle` both call it — never a second copy of the salvage gate (AC7).

> **Validator-owned surfaces:** `scripts/check-doc-currency.sh` scans `skills/`, `docs/` — the three `skills/automate-loop/*.md` edits and `docs/LANE_GATES.md` must keep its claims true; `scripts/check-token-budget.sh` counts every `skills/automate-loop/*.md` (65471 of 71896 at base — 6425 headroom); `test-automate-trail.sh` CL1 extracts closeout templates from the bundled `automate-trail.sh` between `_sync_primary() {` and `# finalize-empty (SKILL` (the settle module is sourced after `sweep.sh`, outside that window); `test-automate-trail-modules.sh` requires the sourced module list and the `automate-trail.d/` files to be the same set.

## Scope widening
- loomwright/scripts/automate-trail.sh
- loomwright/scripts/automate-trail.d/closeout-settle.sh
- loomwright/scripts/automate-trail.d/finalize.sh
- loomwright/scripts/fixtures/automate-helpers-help/hdr-trail.golden
- loomwright/scripts/fixtures/closeout-leftover/cases.tsv
- loomwright/scripts/fixtures/closeout-leftover/make-state.sh
- loomwright/scripts/test-automate-helpers.d/21-closeout-settle.sh
- loomwright/scripts/test-automate-next-step.d/22-closeout-settle.sh
- loomwright/scripts/test-automate-trail.d/07-closeout-settle-watcher.sh
- loomwright/scripts/test-automate-trail.d/05b-closeout-others.sh
- loomwright/scripts/test-automate-lanes.d/15-closeout-settle.sh
- loomwright/docs/loop-inventory/automate-loop.md
- loomwright/scripts/fixtures/automate-golden/closeout-leftover-gate-non-interactive/expected.md
- loomwright/scripts/fixtures/automate-golden/closeout-leftover-gate-non-interactive/expected.out
- docs/evidence/one-closeout-leftover-handler.md
- loomwright/scripts/fixtures/automate-golden/closeout-leftover-gate-non-interactive/**
- loomwright/scripts/fixtures/closeout-leftover/**
- loomwright/scripts/fixtures/automate-golden/sync-closeout-no-trail/**
- loomwright/scripts/fixtures/automate-golden/reconcile-closeout-merged/**
- loomwright/scripts/fixtures/automate-golden/drain-superseded-by-merge/**
- loomwright/docs/result-schemas/automate-run.md
- loomwright/commands/automate.md
- loomwright/docs/rationale/automate-loop.md
- accepted: AUT-OVERLAP 2026-12-12

## Touched-file invariants

> Grounded at base `74679da721506f8efc50bc9e560541378b83e0e0`. Every worker re-checks the entries for the files in its lanes before hand-back.

- **`loomwright/scripts/automate-helpers.sh`** — keep: the header's read-only contract `never runs git mutations of its own` (settle is reached only through the trail delegation, never implemented in this process); reuse: the delegation case `sidecar-check|trail-pr|closeout|trail-unstage|trail-gate) exec bash "$(dirname "$0")/automate-trail.sh"` (add `closeout-settle` to a trail-delegation arm) and the `#:  ` usage-line marker convention; mirror: the carve-out sentence listing `` `trail-pr`/`closeout`/`closeout-others` `` must name `closeout-settle`; pinned by: `scripts/fixtures/automate-helpers-help/hdr-trail.golden` (the assembled `--help` trail segment, which gains the new `#:` line).
- **`loomwright/scripts/automate-trail.sh`** — keep: `Listed by name, never globbed: a stray file in automate-trail.d/ is never sourced.`; reuse: the `# >>> automate-trail.d/<name>.sh` / `# <<< …` marker pair and the `main()` case arm form `closeout)      closeout "$@" ;;`; mirror: the `# Modules (sourced in this order from automate-trail.d/):` header list; pinned by: `scripts/test-automate-trail-modules.sh` (sourced list == `automate-trail.d/` file set) and CL1 in `scripts/test-automate-trail.d/05-finalize-closeout-others.sh` (`awk '/^_sync_primary\(\) \{/{on=1} /^# finalize-empty \(SKILL/{on=0}` — the new module goes AFTER `sweep.sh`, outside that window).
- **`loomwright/scripts/automate-trail.d/closeout.sh`** — keep: `Every output line is `closeout: <verb> — <detail>`` and every printed template byte-identical; the squash-safe guard `if [ "$wtip" != "$head_oid" ]; then` for closeout's own 3a (closeout keeps tip == merged head; ancestry is settle's, not closeout's — the header's `NEVER: commits in the primary checkout, `git reset`, `git stash`, `git branch` stays true of closeout); the salvage verdict check `case "$co_verdict" in "ignored: ok "*) co_ign=ok ;; esac`; reuse: `_run_lock_in` for any lock settle takes (`every run-lock.sh call that closes or finalizes a run (closeout, finalize-empty) goes through here`); pinned by: CL1 template guard and `scripts/test-automate-trail.d/02-closeout.sh`.
- **`loomwright/scripts/automate-helpers.d/resume.sh`** — keep: `CLOSEOUT_TABLE` rows and `closeout_classify`'s output shape `leftover<TAB><run>\t<item>\t<pr>\t<step>\t<detail>` unchanged; the `_co_event warn "leftover_$st"` telemetry codes unchanged (settle adds no new event code); pinned by: `scripts/test-script-event-telemetry.sh` and `scripts/test-automate-trail.d/05-finalize-closeout-others.sh` (CL2 `want_row`).
- **`loomwright/scripts/automate-next-step.sh`** — keep: fail-CLOSED `ns_classify_or_leftover` (`ONE leftover row naming that (fail CLOSED: a crashed or silent classify is`) — applied to settle's answer too, in all seven seams including `ns_merge_closeout`; the gate's batching `head -n 4` and `every label checked before the first write`; the `NEXT_STEP_CLOSEOUT_OUT` golden seam (`the same closeout seam ns_sync and RECONCILE read`); `ns_once` guards (`once_rc_closeout`, `once_sp_closeout`); reuse: `ns_emit_ask leftover AUT-LEFTOVER "closeout_leftover park"` and `ns_leftover_park`; mirror: the settle row's 8 columns (`leftover\t<run>\t<item>\t<pr>\t<step>\t<detail>\t<class>\t<command>`); pinned by: `scripts/test-automate-next-step.d/02-branches.sh` (`closeout leftover kept:`), `scripts/test-automate-next-step.d/01-golden-idem-gates.sh`, golden `closeout-leftover-gate-non-interactive`.
- **`loomwright/scripts/automate-trail.d/finalize.sh`** — keep: `closeout_others`'s record line carries NO PR URL (`sed -E 's#https?://[^[:space:]]+#<url>#g'`), `run_lock_held` is not a leftover, and the lane-clone skip (`a lane clone never closes out other`); mirror: its printed answer lines are what `ns_resume_continue` greps (`grep -E "^(closeout-others: record(ed)? — |leftover$TAB)"`) — settle's rows start `leftover<TAB>` so that grep still matches; pinned by: `scripts/test-automate-trail.d/05b-closeout-others.sh`.
- **`loomwright/scripts/automate-merge-watch.sh`** — keep: the holder pin `LOOMWRIGHT_HOLDER_PID=$$; export LOOMWRIGHT_HOLDER_PID` around the closeout child (settle's lock acquire gets the same pin), the transient-skip retry (`"closeout: skipped — run lock held"`, `"gh unavailable"|"pr not merged"*`) runs BEFORE settle and settle is never called on a guard-only output; it always exits 0 on the merged branch; pinned by: `scripts/test-automate-trail.d/04-watcher-branch-mode.sh`, `04b-watcher-escalated.sh`.
- **`loomwright/scripts/automate-lanes.d/remove.sh`** — keep: `closeout waits for the merge — pr not merged` is never classified (no `leftover_gate` telemetry, #659); the marker is written only when `## Current` reads done (`of done needs no marker: the next re-run's closeout retries it.` — now enforced inside settle per AC4b, remove.sh passes `--record-marker` unconditionally); `lane-remove` refuses while `$LN_RUN.closeout-leftover` exists (`closeout leftover marker is set`); `_lanes_no_host_identity` around the closeout child; pinned by: `scripts/test-automate-lanes.d/03c-closeout-sidecars.sh`, `04-fleet-closeout-to-optout.sh`.
- **`loomwright/scripts/automate-lanes.d/wave.sh`** — keep: a marked lane is reported `human —` and never closed out; mirror: the marker's line 1 is the human summary settle writes; pinned by: `scripts/test-automate-lanes.d/04-fleet-closeout-to-optout.sh`.
- **`loomwright/scripts/lane-policy.sh`** + **`loomwright/docs/LANE_GATES.md`** — mirror: the `AUT-LEFTOVER` row `_lp_row AUT-LEFTOVER human-only 'Clean up now?|Keep and continue|Stop'` and the LANE_GATES table row `| `AUT-LEFTOVER` | human-only |` stay identical to each other (tier stays `human-only`, options unchanged); pinned by: `scripts/fixtures/lane-policy/` replay and the lanes policy tests in `scripts/test-automate-lanes.d/03b-feed-and-policy.sh`.
- **`loomwright/docs/loop-inventory/automate-loop.md`** (shared index — `scripts/test-loop-inventory.sh` requires every heading of every skill source covered and every `q:` anchor a substring of its cited file) — keep: Subtask 2 is its only editor. Subtasks 1 and 3 add NO heading to `helpers.md` / `lanes.md` and change NO line an AL row's `q:` quotes (Subtask 1 adds a new `closeout-settle` table row to `helpers.md` and leaves the quoted `closeout-classify` row as is; Subtask 3 edits `lanes.md` only inside existing bullets whose text no `q:` quotes — check with `grep -n 'lanes.md' loomwright/docs/loop-inventory/automate-loop.md` before editing); pinned by: `scripts/test-loop-inventory.sh`.
- **`loomwright/skills/automate-loop/per-item-loop.md`**, **`lanes.md`**, **`helpers.md`** — keep: skill-dir token budget (`check-token-budget.sh`, automate-loop 6425 tokens headroom at base); mirror: `scripts/test-automate-trail.d/05b-closeout-others.sh` pins per-item-loop text `closeout-classify --run <run_id> --item <item> --pr <pr_url> --record <runfile>` — update the pin with the doc in the same change.

## Closed enumerations touched

> Sibling grep at base `74679da721506f8efc50bc9e560541378b83e0e0`: `grep -rlF 'closeout-others' --exclude=CHANGELOG.md --exclude-dir=.supervisor --exclude-dir=evidence .` → 97 files (most are golden run-file fixtures quoting Progress lines — not closed lists).

- **`closeout-settle`** (new subcommand; sibling: `closeout-others`) — must be named in:
  - `loomwright/scripts/automate-helpers.sh` — the trail-delegation `case` arm and the carve-out header sentence — extend.
  - `loomwright/scripts/automate-trail.sh` — `main()`'s `case "$cmd" in` arms, the `# >>>`/`# <<<` source markers and the `# Modules` header list — extend.
  - `loomwright/scripts/fixtures/automate-helpers-help/hdr-trail.golden` — the assembled trail `--help` segment — extend.
  - `loomwright/skills/automate-loop/helpers.md` — the helper table (`| `closeout-others` | §4 start order / §8 |`) — extend.
  - `loomwright/docs/loop-inventory/automate-loop.md`, `loomwright/docs/result-schemas/automate-run.md`, `loomwright/docs/rationale/automate-loop.md`, `loomwright/commands/automate.md`, `loomwright/skills/automate-loop/resume.md` — prose naming the start-order close-out — no change unless their text names `closeout-classify` as the caller's handler (then point at `closeout-settle`).
  - the `scripts/fixtures/automate-golden/*/input.md|expected.md` hits — recorded Progress lines — no change: not a closed list.

## Pin mutations

| Pin | Mutation (one line, applied to the code the pin protects) |
|-----|-------------------------------------------------------------|
| `loomwright/scripts/test-automate-helpers.d/21-closeout-settle.sh` — ancestor branch is `safe` | delete `merge-base --is-ancestor` in `loomwright/scripts/automate-trail.d/closeout-settle.sh` |
| `loomwright/scripts/test-automate-helpers.d/21-closeout-settle.sh` — `ask` cleans nothing | flip `auto)` → `auto|ask)` in `loomwright/scripts/automate-trail.d/closeout-settle.sh` |
| `loomwright/scripts/test-automate-helpers.d/21-closeout-settle.sh` — Progress line `closeout: cleaned branch` | delete `closeout: cleaned` in `loomwright/scripts/automate-trail.d/closeout-settle.sh` |
| `loomwright/scripts/test-automate-next-step.d/22-closeout-settle.sh` — SYNC calls settle | delete `closeout-settle` in `loomwright/scripts/automate-next-step.sh` (the `ns_sync` call — each of the seven seams, `ns_merge_closeout` included, gets its own leg in the worker's test) |
| `loomwright/scripts/test-automate-next-step.sh` — `leg_leftover_retry` (P7, rewritten): a crashed / silent settle stays a leftover | delete `ns_classify_or_leftover` in `loomwright/scripts/automate-next-step.sh` (the call on settle's answer in the gate's `Clean up now` re-run) |
| `loomwright/scripts/test-automate-trail.d/05b-closeout-others.sh` — NT6 `nt_sync_ok` (rewritten): `ns_sync` pipes closeout to settle | flip `closeout-settle "$RF"` → `closeout-classify "$RF"` in `loomwright/scripts/automate-next-step.sh` (the `ns_sync` call) |
| `loomwright/scripts/test-automate-trail.d/07-closeout-settle-watcher.sh` — watcher records an unsafe leftover in the marker | delete `--record-marker` in `loomwright/scripts/automate-merge-watch.sh` |
| `loomwright/scripts/test-automate-lanes.d/15-closeout-settle.sh` — lane safe leftover cleaned under auto | delete `closeout-settle` in `loomwright/scripts/automate-lanes.d/remove.sh` |
| `loomwright/scripts/test-automate-trail.d/05b-closeout-others.sh` — per-item-loop names settle | delete `closeout-settle` in `loomwright/skills/automate-loop/per-item-loop.md` |

## Subtask Structure

| # | Title | Acceptance Criteria Subset | Est. Files (modify/create) | Skills | Status |
|---|-------|---------------------------|---------------------------|--------|--------|
| 1 | `closeout-settle` handler, `SETTLE_TABLE`, shared fixtures, helper tests | AC2, AC3, AC4 (rows/marker), AC4b, AC7, AC8, AC10, AC11 (helper suite) | 7 modify, 5 create | `skills/automate-loop/SKILL.md`, `skills/quality-checklist/SKILL.md` | LAUNCHABLE |
| 2 | Sequential callers: SYNC / RECONCILE / superseded / merge-closeout / gate / closeout-others | AC1 (sequential + closeout-others), AC4 (ask/park text), AC5 (next-step), AC6 (RECONCILE reads marker), AC11 (registration) | 15 modify, 1 create | `skills/automate-loop/SKILL.md` | BLOCKED (by #1) |
| 3 | Merge watcher + lanes callers, Validation 4 evidence | AC1 (watcher + lane), AC4 (lane human line), AC5 (watcher + lanes), AC6 (watcher), AC9, AC11 (registration) | 6 modify, 3 create | `skills/automate-loop/SKILL.md` | BLOCKED (by #1) |

### Subtask Contracts

```yaml
# Subtask 1 — closeout-settle handler (LAUNCHABLE)
provides:
  - {kind: "file", path: "loomwright/scripts/automate-trail.d/closeout-settle.sh"}
  - {kind: "symbol", path: "loomwright/scripts/automate-trail.d/closeout-settle.sh", name: "closeout_settle"}
  - {kind: "symbol", path: "loomwright/scripts/automate-trail.d/closeout-settle.sh", name: "SETTLE_TABLE"}
  - {kind: "symbol", path: "loomwright/scripts/automate-trail.d/closeout.sh", name: "_co_wt_remove"}
  - {kind: "symbol", path: "loomwright/scripts/automate-helpers.sh", name: "closeout-settle"}
  - {kind: "file", path: "loomwright/scripts/fixtures/closeout-leftover/cases.tsv"}
  - {kind: "file", path: "loomwright/scripts/fixtures/closeout-leftover/make-state.sh"}
  - {kind: "file", path: "loomwright/scripts/test-automate-helpers.d/21-closeout-settle.sh"}
  - {kind: "file", path: "changelog.d/one-closeout-leftover-handler.md"}
requires: []
lanes:
  - "loomwright/scripts/automate-trail.d/closeout-settle.sh"
  - "loomwright/scripts/automate-trail.d/closeout.sh"
  - "loomwright/scripts/automate-trail.sh"
  - "loomwright/scripts/automate-helpers.sh"
  - "loomwright/scripts/automate-helpers.d/resume.sh"
  - "loomwright/scripts/fixtures/automate-helpers-help/hdr-trail.golden"
  - "loomwright/scripts/fixtures/closeout-leftover/**"
  - "loomwright/scripts/test-automate-helpers.sh"
  - "loomwright/scripts/test-automate-helpers.d/21-closeout-settle.sh"
  - "loomwright/skills/automate-loop/helpers.md"
  - "changelog.d/one-closeout-leftover-handler.md"
external_requires:
  - "git >= 2.20 (merge-base --is-ancestor, worktree list --porcelain)"

# Subtask 2 — sequential callers (BLOCKED by #1)
provides:
  - {kind: "symbol", path: "loomwright/scripts/automate-next-step.sh", name: "closeout-settle"}
  - {kind: "symbol", path: "loomwright/scripts/automate-trail.d/finalize.sh", name: "closeout-settle"}
  - {kind: "file", path: "loomwright/scripts/test-automate-next-step.d/22-closeout-settle.sh"}
  - {kind: "symbol", path: "loomwright/skills/automate-loop/per-item-loop.md", name: "closeout-settle"}
requires:
  - {from: "1", kind: "symbol", path: "loomwright/scripts/automate-trail.d/closeout-settle.sh", name: "closeout_settle"}
  - {from: "1", kind: "file", path: "loomwright/scripts/fixtures/closeout-leftover/cases.tsv"}
  - {from: "1", kind: "file", path: "loomwright/scripts/fixtures/closeout-leftover/make-state.sh"}
lanes:
  - "loomwright/scripts/automate-next-step.sh"
  - "loomwright/scripts/automate-trail.d/finalize.sh"
  - "loomwright/scripts/lane-policy.sh"
  - "loomwright/docs/LANE_GATES.md"
  - "loomwright/skills/automate-loop/per-item-loop.md"
  - "loomwright/docs/loop-inventory/automate-loop.md"
  - "loomwright/scripts/test-automate-trail.d/05b-closeout-others.sh"
  - "loomwright/scripts/test-automate-next-step.sh"
  - "loomwright/scripts/test-automate-next-step.d/22-closeout-settle.sh"
  - "loomwright/scripts/fixtures/automate-golden/closeout-leftover-gate-non-interactive/**"
  - "loomwright/scripts/fixtures/automate-golden/sync-closeout-no-trail/**"
  - "loomwright/scripts/fixtures/automate-golden/reconcile-closeout-merged/**"
  - "loomwright/scripts/fixtures/automate-golden/drain-superseded-by-merge/**"
  - "loomwright/docs/result-schemas/automate-run.md"
  - "loomwright/commands/automate.md"
  - "loomwright/docs/rationale/automate-loop.md"
external_requires: []

# Subtask 3 — merge watcher + lanes (BLOCKED by #1)
provides:
  - {kind: "symbol", path: "loomwright/scripts/automate-merge-watch.sh", name: "closeout-settle"}
  - {kind: "symbol", path: "loomwright/scripts/automate-lanes.d/remove.sh", name: "closeout-settle"}
  - {kind: "file", path: "loomwright/scripts/test-automate-trail.d/07-closeout-settle-watcher.sh"}
  - {kind: "file", path: "loomwright/scripts/test-automate-lanes.d/15-closeout-settle.sh"}
  - {kind: "file", path: "docs/evidence/one-closeout-leftover-handler.md"}
requires:
  - {from: "1", kind: "symbol", path: "loomwright/scripts/automate-trail.d/closeout-settle.sh", name: "closeout_settle"}
  - {from: "1", kind: "file", path: "loomwright/scripts/fixtures/closeout-leftover/cases.tsv"}
  - {from: "1", kind: "file", path: "loomwright/scripts/fixtures/closeout-leftover/make-state.sh"}
lanes:
  - "loomwright/scripts/automate-merge-watch.sh"
  - "loomwright/scripts/automate-lanes.d/remove.sh"
  - "loomwright/scripts/automate-lanes.d/wave.sh"
  - "loomwright/skills/automate-loop/lanes.md"
  - "loomwright/scripts/test-automate-trail.sh"
  - "loomwright/scripts/test-automate-trail.d/07-closeout-settle-watcher.sh"
  - "loomwright/scripts/test-automate-lanes.sh"
  - "loomwright/scripts/test-automate-lanes.d/15-closeout-settle.sh"
  - "docs/evidence/one-closeout-leftover-handler.md"
external_requires: []
```

## Context Pack

### Pack 1
- check: bash loomwright/scripts/test-automate-helpers.sh --group 4 && bash loomwright/scripts/test-automate-trail.sh --group 5 && bash loomwright/scripts/test-automate-trail-modules.sh (register `21-closeout-settle` in TAH_PARTS and in TAH_GROUPS group 4)
- loomwright/scripts/automate-helpers.d/resume.sh:263-335 — CLOSEOUT_TABLE and `_co_classify_line`: the complete/leftover split settle builds on
- loomwright/scripts/automate-helpers.d/resume.sh:360-410 — `closeout_classify`: row shape, `run_lock_held`, `--record`
- loomwright/scripts/automate-trail.d/closeout.sh:222-280 — step 3a: the salvage gate to extract into `_co_wt_remove`
- loomwright/scripts/automate-trail.d/closeout.sh:300-320 — step 3b: the tip == merged head rule settle widens to ancestry
- loomwright/scripts/automate-trail.d/stage-sync.sh:188-230 — `_sync_primary`: the SYNC_SKIP reasons settle's sync row re-probes
- loomwright/scripts/automate-trail.sh:245-285 — module markers and `main()` dispatch
- loomwright/scripts/automate-helpers.sh:1290-1300 — the trail-delegation case

### Pack 2
- check: bash loomwright/scripts/test-automate-next-step.sh --group 2 && bash loomwright/scripts/test-automate-trail.sh --group 6 && bash loomwright/scripts/test-automate-golden.sh && bash loomwright/scripts/test-loop-inventory.sh (register `22-closeout-settle` in TNS_PARTS and in TNS_GROUPS group 2)
- loomwright/scripts/automate-next-step.sh:4988-5005 — `ns_merge_closeout`: the merge-parked close-out seam
- loomwright/scripts/automate-next-step.sh:4741-4830 — `ns_sync`, `ns_leftover_park`, `ns_leftover_ask`, `ns_leftover`
- loomwright/scripts/automate-next-step.sh:2330-2350 — `ns_reconcile_merged`
- loomwright/scripts/automate-next-step.sh:3808-3825 — `ns_superseded`
- loomwright/scripts/automate-next-step.sh:2030-2050 — `ns_resume_continue`: closeout-others leftover rows into the gate
- loomwright/scripts/automate-trail.d/finalize.sh:421-498 — `closeout_others`
- loomwright/scripts/lane-policy.sh:139-140 — the AUT-LEFTOVER row

### Pack 3
- check: bash loomwright/scripts/test-automate-trail.sh --group 3 && bash loomwright/scripts/test-automate-lanes.sh --group 6 && bash loomwright/scripts/test-automate-lanes.sh --group 4 && bash loomwright/scripts/test-loop-inventory.sh (register `07-closeout-settle-watcher` in TAT_PARTS and TAT_GROUPS group 3; `15-closeout-settle` in TAL_PARTS and TAL_GROUPS group 6)
- loomwright/scripts/automate-merge-watch.sh:526-567 — the MERGED branch: closeout call, guard/transient handling, notify
- loomwright/scripts/automate-lanes.d/remove.sh:428-478 — `lane-convert-ready`'s closeout + classify + marker block
- loomwright/scripts/automate-lanes.d/wave.sh:170-200 — `fleet-closeout`'s marker read and `human —` line

## Parallelism Analysis

### Dependency Graph
```
Subtask 1 ──→ Subtask 2
Subtask 1 ──→ Subtask 3
```

### File Overlap Matrix

| Group A | Group B | Overlapping Files | Serialize? |
|---------|---------|-------------------|------------|
| Subtask 1 | Subtask 2 | none (2 consumes 1's module and fixtures) | YES (requires) |
| Subtask 1 | Subtask 3 | none (3 consumes 1's module and fixtures) | YES (requires) |
| Subtask 2 | Subtask 3 | none in lanes; `docs/loop-inventory/automate-loop.md` is a shared index (it cites `lanes.md`) — Subtask 2 is its only editor and Subtask 3 keeps every heading and `q:`-quoted line of `lanes.md` unchanged (Touched-file invariants) | NO |

### Batch Plan
- **Batch 1:** Subtask 1
- **Batch 2:** Subtask 2, Subtask 3 (parallel — disjoint lanes)
- **Recommended workers:** 2
- **Estimated batches:** 2

## Skill References

| Subtask | Skills |
|---------|--------|
| 1 | `skills/automate-loop/SKILL.md` (§6 close-out), `skills/quality-checklist/SKILL.md` |
| 2 | `skills/automate-loop/SKILL.md` (per-item-loop.md §6 step 1, §4 start order) |
| 3 | `skills/automate-loop/SKILL.md` (lanes.md §14 wave close) |

## Risk Assessment

| Risk | Impact | Mitigation |
|------|--------|------------|
| Feasibility (Phase 2.5): > 12 files ⇒ context-bound split; Subtasks 2/3 depend on Subtask 1's row/marker contract | MEDIUM | Subtask 1 fixes the 8-column row, the marker format (line 1 human summary, then the rows) and `--record-marker` semantics in its module header before 2/3 start; both read only that header |
| Feasibility (Phase 2.5): plan needs files outside the requirement's Touches (trail dispatcher + module, `finalize.sh`'s `closeout-others`, test parts, golden/help fixtures, loop inventory, evidence) | MEDIUM | recorded in `## Scope widening` with `decision: pending-coordinator` for the coordinator's re-gate |
| Ancestry widening (tip ⊂ merged head instead of tip == merged head) deletes a branch someone reused for new work whose tip still sits on the PR's history | HIGH | ancestry is the requirement's own safe rule; settle additionally requires the branch not checked out anywhere and `--cleanup auto` (default `ask`), so nothing deletes on ancestry until 093304 turns `auto` on; closeout itself keeps tip == merged head |
| `git branch -f <base> origin/<base>` drops local base commits | HIGH | safe only when the local base is an ancestor of `origin/<base>` (a pure fast-forward) and the base is checked out in no worktree; else unsafe |
| CL1 closeout-template guard sees settle strings | MEDIUM | settle's module is sourced after `sweep.sh`, outside the `_sync_primary() {` … `# finalize-empty (SKILL` window, and prints `closeout-settle: …` lines (never `closeout: …`) on stdout |
| Golden output drift: `closeout-leftover-gate-non-interactive` (new park-line text) and `sync-closeout-no-trail` / `reconcile-closeout-merged` / `drain-superseded-by-merge` (their `expected.out` echoes the rewritten `steps` lines) | MEDIUM | regenerate only those four cases' expected files (all in Subtask 2's lanes) and show the diff in the PR |
| Validation 4 is a scripted run of the real watcher against a scratch repo with a stubbed `gh` — not a GitHub merge | MEDIUM | stated in the evidence file; the owner's first real hand-merge after release is the live check |
| automate-loop skill token budget (6425 headroom) | LOW | doc edits replace text in place; run `bash scripts/check-token-budget.sh` |

## Configuration
- **Workers:** 2
- **Mode:** parallel
- **Estimated batches:** 2
- **Base Branch:** main
- **Split reason:** context-bound

## Handoff
```
/supervisor job: .supervisor/jobs/pending/2026-12-12-one-close-out-leftover-handler-for-every-path.md
```


## Outcome
- **Status:** completed
- **Completed:** 2026-12-12T15:58:54Z
- **PR:** https://github.com/vikashruhilgit/loomwright/pull/1173
- **Branch:** feature/one-close-out-leftover-handler-for-every-path
- **Files changed:** 45 (this lane's own diff d4d95269...HEAD; 77 against origin/main, which includes the L8 #1166 and L9 #1171 lane merges this branch carries)
- **Heal loop ran:** true
- **Heal decision:** PASS
- **Heal iterations:** 3
- **Red team advisory:** disabled
- **Until-mergeable dispatched:** false
- **Test guard:** unknown (no_driver_handover)
- **Summary:** Every close-out caller (sequential SYNC / --auto-merge SYNC, RECONCILE, superseded drain, merge-closeout, the leftover gate's Clean up now, closeout-others, the merge watcher, lane-convert-ready) now pipes closeout output to one helper, `automate-helpers.sh closeout-settle` (new trail module `automate-trail.d/closeout-settle.sh`, `SETTLE_TABLE`), which classifies each leftover safe/unsafe on live git state, cleans safe ones only under `--cleanup auto` (narrowed by `--only-step` for the owner's Clean up now), and routes the rest to the same question / park / `<run_id>.closeout-leftover` marker. Phase 4.5 fixed: lane-convert-ready finalizing after a silent settle or a failed `gh pr view` (finalize now needs positive settle evidence); a worktree-held branch reading safe under ask; Clean up now cleaning kept rows; `printf | grep -q` pipes (red CI); copied closeout helpers (now shared in closeout.sh). Final-fix verification PASS; required CI green on 9338e69c and 03da12d7. 9 findings below the fix floor are listed in the PR's dismissed-findings comment. Driver note: the next-step driver parked at execute-stop on the first EXECUTE_CHECKPOINT; Phase 3 was resumed in-session and Phase 4/4.5 ran on the legacy path.

## Not verified
- **Live hand-merge through the merge watcher** — Validation 4 used make-state's stubbed gh; the owner's first real hand-merge after release is the live check (subtask 3)
- **RECONCILE reading a watcher-written marker end to end** — the consumer is subtask 2's automate-next-step.sh, not present in subtask 3's worktree; covered after merge only by the separate suites (subtask 3)
- **AUT-LEFTOVER question rendered by a real host ask tool** — checked only as driver JSON (subtask 2)
- **bash scripts/ci-local.sh --affected on each worker's final tree** — killed at the 30-minute background limit (subtask 2) / run on an earlier tree (subtask 3); the integrated branch passed it 56/56 at a3c24fb9, and CI passed on later heads (subtasks 2, 3)
