#!/usr/bin/env bash
# automate-helpers.sh — pure, deterministic, testable helpers for the `/automate`
# generic automation engine. The PROTOCOL AUTHORITY is
# `skills/automate-loop/SKILL.md` — every contract implemented here conforms to a
# named section there (§ refs in each subcommand's comment). The run-file layout
# matches `docs/RESULT_SCHEMAS.md §AUTOMATE_RUN` and the brief's "The run file
# (the contract)" template.
#
# This script is a library of SUBCOMMANDS the inline `/automate` loop shells out
# to (wired in `skills/automate-loop/SKILL.md` §1.5 + the inline "execute via
# automate-helpers.sh" pointers at §3/§4/§7/§10, and referenced from
# `commands/automate.md`) for the few pieces of logic that benefit from being
# scriptable + self-tested (config suppress/restore, atomic run-file writes,
# append-only Progress, resume reconcile, the trusted auto-merge gate) — so the
# TESTED code is the EXECUTED code (one implementation, not a prose re-spec). It
# is READ-ONLY toward the work it
# drives — it never edits source repos, never runs git mutations of its own, and
# (outside the explicitly-stubbed `gate-eval` MERGE branch) never calls
# `gh pr merge` — and `brief-repair`, whose only write is the brief lifecycle
# move performed by `reconcile-jobs.sh --repair` under `.supervisor/jobs/`,
# never a source-repo or git mutation. The ONE carve-out: `trail-pr`/`closeout`/`closeout-settle`/`closeout-others`/`trail-unstage`/`trail-gate`/`finalize-empty`/`run-archive`/`sweep`
# (and the read-only `sidecar-check` beside them) are delegated to the sibling
# `automate-trail.sh`, which is a git/`gh pr create` mutator bounded to this
# run's trail branch, this PR's local branch/worktree, and — in the primary
# checkout — index-only entries for this run's own trail paths plus closeout's
# (and trail-gate's PICK-time and tier_exceeded re-plan `--from`) `git checkout <base>` + `git pull --ff-only` sync (never a commit, reset or
# stash there), plus `sweep`'s removals — only proven-merged (closeout's squash-safe
# rule) plugin-made linked worktrees (`git worktree remove`, never --force) and
# local branches, and only on `--apply` (a dry run, the default, writes nothing)
# — never `gh pr merge`. A second, narrower carve-out:
# `dismissed-drafts`/`dismissed-decide`/`dismissed-pending` (and the read-only
# `dismissed-cost`) are delegated to the
# sibling `automate-dismissed.sh`, which writes ONLY this run's dismissed-finding
# drafts under `.supervisor/requirements/proposed/` (through propose-common.sh's
# `pc_guarded_write`), its gitignored `<run_id>.dismissed-decisions` ledger and
# one `## Progress` line per decision — never git, never `gh`. A third carve-out
# (parallel-automate/05, reached ONLY by `/automate --parallel N` — never by the
# sequential loop; N = 1 is single-lane mode, twin-remediation/08b): `lane-create`/`lane-launch`/`relay-hook`/`lane-answer`/
# `lane-remove`/`lane-convert-ready`/`lane-info`/`init-check`/`pick-guard`/`branch-check`, the
# read-only park seam `lane-park [--root <dir>]` (called by the GATE inside a lane only; no lane.json ⇒ the sequential
# `awaiting_merge`) and drain guard `lane-drain-check`, the
# observers `lane-status`/`lane-feed`/`lane-readiness`, the READY-park gate `validation-gate` (also
# called by the sequential loop: it takes the run file and item explicitly), the park notifier
# `lane-park-notify`, the lane
# watcher `lane-wait` and the wave
# close `fleet-closeout` / read-only `wave-plan` (parallel-automate/21) are
# delegated to the sibling `automate-lanes.sh`, which clones lanes under `<primary>-lanes/`, launches/resumes
# them headless, writes the lane table sidecar, the lane inbox and the advisory
# `<run_id>.merge-readiness.md` report (never a merge),
# and removes a lane only through its own fail-CLOSED refusals — never `gh pr merge`,
# never a force-push, never a write into a launched lane beyond the exceptions the
# automate-lanes.sh header's `Files` block lists (the authority — not restated here).
# A fourth carve-out (`--parallel N>1` only — it refuses a single-lane parent): `wave-build` is delegated to the
# sibling `automate-wave.sh`, the ONE writer of a wave branch — a temporary worktree
# off fresh origin/<base>, `--no-ff` merges of the lane PR heads, local CI, the
# release commit, a regular push of the wave branch only and `gh pr create`; never
# a PR merge, never a lane-branch push, never a force-push (its header is the authority).
# A fifth carve-out, in THIS process: `merge-items` (automate-helpers.d/right-size.sh), run only on
# the owner's explicit invocation, writes requirement files under <root>/.supervisor/requirements/
# and nothing else — the merged item, its originals' parked stamps and its dependents' re-pointed
# `## Depends on` lines, all staged and copied into place only after its lost-line post-check
# passes; never git, never `gh`. (`right-size` beside it is read-only.)
# A sixth carve-out, in THIS process: `backlog-stamp` (automate-helpers.d/backlog.sh), run only on
# the owner's per-item approval, writes ONLY one requirement file under <root>/.supervisor/requirements/,
# only under `--confirm` (without it: prints the block, writes nothing, exit 1) — appended through a
# temp copy + mv; never git on the code branch, never `gh`. In branch mode (not a lane) --confirm pulls
# the metadata branch through meta-sync.sh first and publishes the one stamped file through meta-publish
# after, so a stamp never leaves a copy the next meta-entry refuses as a conflict. (`item-state` / `backlog` beside it are read-only.)
# A seventh carve-out, in THIS process: `followup-bundle` (automate-helpers.d/followup.sh), run only on
# the owner's explicit invocation, writes ONLY one requirement file under <root>/.supervisor/requirements/
# (never inside proposed/; a temp copy beside it + mv), removes exactly the named follow-up drafts from
# proposed/ and appends one `## Progress` line per draft whose run file exists (through progress-append),
# all only under `--confirm` (without it: prints the file, writes nothing); never git, never `gh`.
# (`followup-nudge` beside it is read-only.)
# An eighth carve-out, in THIS process: `tier-brief` (automate-helpers.d/tier.sh) writes ONLY the one brief
# file its --out names (its directory created when absent; staged beside it and hard-linked into place, never
# over an existing file); never git beyond read-only `rev-parse` / `cat-file`, never `gh`. (`tier` and
# `tier-scope` beside it are read-only.)
# A ninth carve-out, in THIS process: `owner-note-queue` (automate-helpers.d/owner-notes.sh), called by automate-lanes.sh
# `lane-note` only, moves ONE prepared note file into a lane's note inbox under the per-base merge lock, after one
# `gh pr view` read; and a gate MERGE of a lane's PR leaves the PR's URL in that inbox (`merged-pr`).
# UNCOUNTED by the
# doc-currency gate (it is a plain script, not an agent/command/skill/hook).
#
# Subcommands — the `--help` list is ASSEMBLED, not kept here whole. Each usage line carries the
# `#:  ` marker (never `#   `, which --help prints separately: the incidental comment lines in the
# families and the gate-eval block) and lives in the file that implements it: each helper family's
# block heads automate-helpers.d/<name>.sh, and the dispatcher keeps only its own three segments
# below, each opened by a `#:@ <segment>` line. _ah_usage (the family-file loader block) prints the
# segments in _AH_HELP_SEGMENTS order. ADDING A SUBCOMMAND? Add its `#:  ` line beside its
# implementation and the same line to fixtures/automate-helpers-help/<segment>.golden.
#:@ hdr-gate
#:  gate-eval        <pr_url> <ctx.json>                # §10 MERGE|PARK fail-closed trusted-merge gate (conditions enumerated in skills/automate-loop/SKILL.md §10; cond 6 = classify-risk.sh high_risk, cond 7 = rules-gate-verdict.sh, NO override)
#:  merge-verdict    <pr_url> [--ctx <ctx.json>] [--verify-run <dir>] [--root <checkout>] [--replay]  # §10 READ-ONLY verdict: runs gate-eval's own condition functions on any PR head and prints ONE TRUSTED_MERGE_VERDICT JSON object (every condition's status, would_merge, park_reason, flags, an advisory /verify row; docs/result-schemas/trusted-merge-verdict.md); never merges, takes no merge lock, writes nothing; no --ctx ⇒ the drain-backed conditions are not_run ⇒ would_merge false; --replay (a merged PR; no --ctx / --verify-run, refused under CI) scores only the sha_fixed conditions against the merge commit's first parent, the rest not_replayable; jq missing ⇒ one stderr line, no stdout, exit 1; else exit 0
#:@ hdr-trail
#:  sidecar-check    <path>                             # §6 trail: delegated to automate-trail.sh — `ok <path>` / `fail <path>: <reason>` (RESULT_SCHEMAS key-table shape check of a result sidecar); always exits 0
#:  trail-pr         <runfile> [--reason <reason>]      # §6 "Trail PR after merge and at run end": delegated to automate-trail.sh — called only by closeout, at ## Status: done, and on a skip/abandon check-off (never at a park — except §14's lane wave end, --reason wave-end, and lane-remove --abandon, --reason abandoned, run inside the lane through the same evidence gate); commits this run's explicit trail paths as ONE PR off the resolved base (fresh origin/<base>, resolve-base-branch.sh), a done-stamped requirement/done brief only when its PR reads merged; one line (opened|pushed|skipped); `--settle` (each done exit's LAST step, branch mode only) pushes the run file alone once more so the lines written after the trail push reach the metadata branch — its one line (settled|settle skipped|settle FAILED) is printed, never appended; always exits 0
#:  closeout         <runfile> <item> <pr_url> [--session-id <sid>] [--no-trail]  # §6 post-merge close-out: delegated to automate-trail.sh; --no-trail skips only its trail-pr step (`--auto-merge` SYNC, a merged lane's re-run); always exits 0
#:  closeout-classify [--run <id> --item <p> --pr <u>] [--record <rf>]  # §6 step 1 close-out leftover gate: reads ONE closeout invocation's output on stdin, classifies its `closeout: ` lines against CLOSEOUT_TABLE (only the partial-removal form `removed — worktree …; kept …` is forced to a leftover; an unknown line is a leftover) ⇒ `complete`, or one `leftover\t<run>\t<item>\t<pr>\t<step>\t<detail>` row per leftover plus one `run_lock_held\t…` row per `run lock held by <owner> (live pid <p>)` line (a live holder: not a leftover, not complete); --record appends `closeout: nothing to close out — <item>` (once per item per run) on a complete close-out that changed nothing; exit 0 (usage error 1)
#:  closeout-settle  <runfile> <item> --pr <pr_url> [--cleanup auto|ask] [--only-step <step>[,<step>...]] [--session-id <sid>] [--record-marker]  # §6 step 1 the ONE close-out leftover handler: delegated to automate-trail.sh — stdin = ONE closeout invocation's output; closeout-classify's complete/leftover split, then each leftover `safe` / `unsafe — <why>` from SETTLE_TABLE on live git state (fail CLOSED to unsafe); `--cleanup auto` cleans the safe ones under the run lock (`closeout-settle: cleaned <kind> <name> — <why>` + one Progress line each), `--only-step` narrows auto to the listed steps (the rows an owner chose), `ask` (the default) cleans nothing; prints the 8-column `leftover\t<run>\t<item>\t<pr>\t<step>\t<detail>\t<class>\t<command>` rows left over and `complete` last when none is; --record-marker writes/removes the `<run_id>.closeout-leftover` marker (only at ## Current done); always exits 0
#:  closeout-others  <automate_dir> [--record <runfile>]  # §4 start order: delegated to automate-trail.sh — closeout of every OTHER run whose ## Current names a not-done item with a merged PR (own lock, own trail; mode-off trail-unstage), its closeout-settle answer, and one `cross-run closeout <run_id> <item>: …` record line (no PR URL) appended to --record's run file; always exits 0
#:  finalize-empty   <runfile> [--no-trail] [--check]   # §3/§4 step 1: delegated to automate-trail.sh — a paused / remaining-0 run whose ## Current item closeout marked done (awaiting_go) or the owner checked off # skipped:/# abandoned: (--check: print eligible|skipped, write nothing) ⇒ run lock, `## Status: done` + pause_reason null, `auto-finalized` Progress line, trail-pr --reason done, then (unless --no-trail) trail-pr --settle — in branch mode the run file re-pushed alone after its last line —, mode-off trail-unstage; --no-trail skips only its trail-pr step (a metadata-mode-off lane's re-run); else one `skipped — <reason>` line; always exits 0
#:  run-archive      <runfile> --reason <text> [--no-trail]  # §4 step 4 AUT-RESUME `Archive` / §5: delegated to automate-trail.sh — any run not already done and not a --parallel coordinator run (## Run Config `- parallel:` ⇒ skipped — coordinator run) ⇒ run lock (automate-archive:<run_id>), every `- [ ]` item checked off `# abandoned: <reason>`, `## Status: done` + pause_reason null, `abandoned:`/`archived:` Progress lines, then finalize-empty's run end with trail-pr --reason abandoned; the ## Current item line and its PR are left as they are; else one `skipped — <reason>` line; always exits 0
#:  sweep            [--apply] [--root <checkout>]      # §1.5 af/39a: delegated to automate-trail.sh — dry run by default (writes nothing); ONLY --apply removes the plugin-made linked worktrees (`git worktree remove`, never --force; gitignored runtime content salvaged + verified first) and local branches whose newest PR is MERGED at the local tip (closeout's squash-safe rule); app/lane/unknown worktrees reported, never removed; one `sweep: would-remove|removed|kept <kind> <path-or-branch> — <reason>` line each + ONE `sweep: summary — …` line last; always exits 0
#:  dismissed-drafts <runfile> <item> <pr_url> [--after-fix-now]  # §6 "Dismissed-findings decision step": delegated to automate-dismissed.sh — one propose-only draft per dismissed finding over the threshold (+ one undecided summary draft per item) in proposed/, content-addressed names, decisions never reset; TSV `draft` rows + one summary line; always exits 0
#:  dismissed-decide <runfile> <draft_path> <fix-now|follow-up|drop> [--auto | --fixed <head_sha> <evidence>]  # §6 decision step / next PICK: delegated to automate-dismissed.sh — records the decision in <run_id>.dismissed-decisions, rewrites (follow-up) or deletes (drop/fix-now) the draft, one Progress line; --auto (follow-up only, on any draft of this run; its ledger row gains a 4th column `auto`) is the automatic follow-up; --fixed (drop only) is the driver's fixed-at-head drop — its ledger row gains a 4th column `fixed` and its Progress line names the head and the dismissed-recheck evidence; refuses a foreign path; always exits 0
#:  dismissed-recheck <draft_path> <head_sha> [--base <ref>] [--root <checkout>]  # READ-ONLY, delegated to automate-dismissed.sh: is this per-finding draft already fixed at <head_sha>? `dismissed-recheck: fixed — <path>:<n> written by <c7> in this PR` only when its reason is already-addressed, every cited path:line resolves at the head, every cited commit is in the head's history and a cited line was written by the PR's own commits (git blame vs the base merge-base); anything else `keep — <reason>` (fail toward asking); always exits 0
#:  dismissed-pending <runfile>                         # §6 step 1 PICK: delegated to automate-dismissed.sh — count of this run's undecided drafts, or `unknown` (treated as non-zero); always exits 0
#:  dismissed-cost <runfile>                            # §6 decision step 2: delegated to automate-dismissed.sh, READ-ONLY advisory — ONE `fix_now_cost: <estimate> (<basis>)` line from this repo's recorded fix-now re-drains, else a labelled baseline; always exits 0
#:  trail-unstage    <runfile>                          # §6 step 1 PICK (before RUN): delegated to automate-trail.sh — drops the trail-path index entries trail-pr staged so the next item's commit cannot sweep them; one line; always exits 0
#:  trail-gate       <runfile> [--from <feature/…>]     # §6 step 1 PICK (after RECONCILE, before trail-unstage) / §8: delegated to automate-trail.sh — `PARK — trail PR open <url>` while this run's trail PR is open (or its state is unreadable: fail CLOSED); else `clear — …` after syncing the primary onto the base branch (closeout's sync; --from: the one feature/ branch it may switch off, the tier_exceeded re-plan's); one line; always exits 0
#:@ hdr-lanes
#:  lane-create      <parent_runfile> <item> <n> [--parallel N] [--max-tokens T] [--cheap]  # parallel-automate/05 (--parallel N; an explicit --parallel 1 = single-lane: lane.json single_lane, n 1..99 never reused, --max-tokens a whole-run ceiling; --cheap = lane.json cheap, carried by every lane launch/resume): delegated to automate-lanes.sh — clone at <primary>-lanes/<run_id>/L<n>/ (origin before fetch), carried configs, .supervisor/lane.json, one-line backlog, relay hooks
#:  lane-launch      <lane_dir> --owner-command '<cmd>' [--resume-run <run_id> [--owner-note-file <path>] | --continue] [--no-cheap]  # parallel-automate/05: delegated to automate-lanes.sh — detached headless launch/resume; no owner command ⇒ `BLOCKED` (exit 3); load/memory admission ⇒ `HELD` (exit 4); an owner note it cannot deliver ⇒ `NOTE_UNDELIVERED` (exit 5)
#:  lane-note        <lane_dir> --note-file <path> [--id <id>]  # delegated to automate-lanes.sh — leaves the owner's note for a lane that is WORKING, without touching its session; its PR cannot merge through the gate until the lane was handed the note and reported back, or `ALREADY_MERGED` (exit 6) and nothing queued
#:  relay-hook                                          # parallel-automate/05: delegated to automate-lanes.sh — the lane's PreToolUse/PermissionRequest[AskUserQuestion] hook (stdin: hook JSON) ⇒ inbox question file + defer
#:  lane-answer      <lane_dir> <tool_use_id> --owner-command '<cmd>' [--via <client>]  # parallel-automate/05: delegated to automate-lanes.sh — validates the answer against the question's own labels, records it, resumes the lane (HELD ⇒ kept coordinator-side as answer_pending, last write wins); `lane-answer <lane_dir> --deliver-pending --owner-command '<cmd>'` delivers a kept answer (the coordinator's poll)
#:  lane-remove      <lane_dir> [--stop] [--abandon]    # parallel-automate/05: delegated to automate-lanes.sh — guarded removal (fail-CLOSED refusals; salvages first)
#:  lane-convert-ready <lane_dir>                       # parallel-automate/05: delegated to automate-lanes.sh — wave end: a stopped lane's ready_for_release ⇒ awaiting_merge (current-set) + metadata push (its non-claim files by exact list, the rest through trail-pr --reason wave-end's evidence gate); a re-run once the PR merged runs closeout --no-trail inside the lane first (the done stamp), then finalize-empty on the lane's run file (`## Status: done`; mode off with --no-trail); refusal exit 1, failed push exit 2
#:  lane-info        [--root <dir>]                     # parallel-automate/05: delegated to automate-lanes.sh — prints .supervisor/lane.json; exit 1 when absent (not a lane)
#:  lane-park        [--root <dir>]                     # twin-remediation/08b: delegated to automate-lanes.sh — READ-ONLY park seam: prints `awaiting_merge` (no lane.json, or `"single_lane": true`, or `"per_pr": true` — per-PR mode) or `ready_for_release` (any other lane.json, an unreadable one included); always exit 0
#:  init-check       --parallel N [--auto-merge]        # parallel-automate/05: delegated to automate-lanes.sh — INIT refusals: `ok` | `sequential` (N = 0: no lanes for this run, exit 0) | `refuse: <reason>` (exit 1); --auto-merge refused only on a `merge: never` repo (`merge_disabled_by_profile`) or with N > 1 under wave mode (`auto_merge_with_wave`); N = 1 also refuses `single_lane_requires_branch_mode` unless setup-memory.sh mode reads `on <branch>`
#:  pick-guard       <automate_dir>                     # parallel-automate/05: delegated to automate-lanes.sh — PICK guard: `ok` | `refuse: live_lane <run_id> <lane>` (exit 1)
#:  branch-check     <lane_dir> <branch>                # parallel-automate/05: delegated to automate-lanes.sh — remote branch-name check; prints the name to use (suffix -L<n>) or refuses
#:  lane-status      [<parent_runfile>] [--json] [--watch] [--verbose] [--leaks [--snapshot]] [--resources [--json] | --tokens | --inbox [--json]]  |  lane-status --list [--json] [--root <dir>] [--all]  # parallel-automate/05: delegated to automate-lanes.sh (its header is the flag authority) — default: a header line + one line per lane (state, item, PR, path); --verbose / --watch: the full view (wave PRs, steps, questions, CI slot, readiness, policy-answer digest, machine, keep-awake); both plain views end with one `backlog:` pointer line; --json adds machine state and the run's run_status / active / park_reason / hold / fill; --inbox (parallel-automate/21) lists every lane's pending human questions, oldest first; --list lists coordinator runs (running / paused unless --all); fail-SAFE observer (exit 0)
#:  lane-feed        <lane_dir|L<n>> [--follow]         # parallel-automate/05: delegated to automate-lanes.sh — readable narration of the lane's stream log
#:  lane-readiness   <lane_dir|L<n>>                    # parallel-automate/05: delegated to automate-lanes.sh — writes <run_id>.merge-readiness.md (PASS/FAIL/NOT-RUN per check; advisory, never merges)
#:  lane-drain-check <lane_dir>                         # twin-remediation/08b: delegated to automate-lanes.sh — READ-ONLY drain guard at a lane's park: `drain-guard: ok|violation|unknown — …` (dispatch marker for the lane PR, owned-drain count after the last `picked`, config backup); fail-SAFE, always exit 0
#:  validation-gate  <runfile> <item> <pr_url> [--waive <n> --words <text>]  # af36-remainder/01: delegated to automate-lanes.sh — the READY-park gate (lane AND sequential): every "Running system" Validation step needs pasted PR-body evidence, or a declared `Verdict: PASS for <item-stem> Validation <n>` line + fenced output in a [<pkg>/]docs/evidence/*.md file the PR adds or changes (<pkg> one top-level dir; unlabelled only in a file it ADDED; shared reader with lane-readiness); prints ONE line `validation-gate: none|ok|waived|unrun — …`, fail CLOSED (unreadable item / PR body / evidence files ⇒ unrun), always exit 0; --waive records an interactive owner's waiver (one ## Progress line, counted only after the last `picked <item>`; refusal exit 1)
#:  validation-runnable <runfile> <item> <n>  # delegated to automate-lanes.sh — READ-ONLY: can running-system Validation step <n> run on the PR branch before merge? From the step's own text only: `validation-runnable: yes — V<n> <title>: `<command>`` when a backticked local-runner command is named and no deploy / production / staging / release / merge / install / live word is; else `no — V<n> <title>: <reason>` (unsure ⇒ no, the owner is asked); always exit 0
#:  lane-park-notify <runfile>                          # parallel-automate/24: delegated to automate-lanes.sh — a lane's ready_for_release park notify: desktop + `automate_ready_for_release` webhook ("do not merge yet — wave open"), both fail-SAFE, + one ## Progress line naming what each channel actually delivered; always exits 0
#:  lane-wait        <parent_runfile> [--interval S] [--timeout S]  # delegated to automate-lanes.sh — the coordinator's lane watcher: blocks token-free until a lane needs the owner (a new pending question, or a lane entering a park / failure state), prints one `lane-wait: …` line per event + one relay hint and exits 0 (idle / timeout also exit 0, usage error 2); run as a BACKGROUND command; read-only except its `<parent_run_id>.lane-wait-seen` ledger
#:  phase-check                                         # automate-speed/09: delegated to automate-lanes.sh — READ-ONLY: can this checkout run fresh phase sessions; ONE line `phase-check: ok | unavailable — <reason>` (jq missing, no claude on PATH, no pinnable permission regime), fail CLOSED, always exit 0
#:  phase-launch     <runfile> <launch-pad|supervisor|drain> --owner-command '<cmd>' --coordinator-session <sid> -- <phase prompt>  # automate-speed/09: delegated to automate-lanes.sh — one item phase as its own detached headless session in the run's checkout (relay hook via --settings, LOOMWRIGHT_PHASE_DIR + LOOMWRIGHT_RUN_LOCK_SESSION_ID); no owner command ⇒ `BLOCKED` (exit 3, no process); already running ⇒ refused (exit 1)
#:  phase-wait       <runfile> <phase> [--timeout S]    # automate-speed/09: delegated to automate-lanes.sh — blocks at most S s (default 540): `phase-wait: done — session <sid> result <sidecar>` (0) | `running — session <sid>` (3) | `question — <tool_use_id> <question file>` (5) | `died — <reason>` (6)
#:  phase-answer     <runfile> <phase> <tool_use_id> --owner-command '<cmd>'  # automate-speed/09: delegated to automate-lanes.sh — `--answer <label> [--note-file <path>]` | `--answers-file <path>` | stdin {"answers":{…},"note":"…"}: validates exactly as lane-answer (only the question's own labels; a note alone refused), writes the answer file, resumes the SAME session with --resume; no owner command ⇒ `BLOCKED` (exit 3, nothing written)
#:  fleet-closeout   <parent_runfile>                   # parallel-automate/21: delegated to automate-lanes.sh — wave close in the coordinator's primary, stepwise + idempotent (re-run on every --resume): meta pull, per-lane backstop (lane-convert-ready on a merged lane), parent Queue check-off, primary sync, lane-remove, then lanes dir / leaks / main health / run-lock release; one `fleet-closeout: <step> — <detail>` line each; never merges; exit 0 (pull failure 2)
#:  run-owner-note   <parent_runfile> --note-file <path>  # delegated to automate-lanes.sh — records the owner's reply to a coordinator run verbatim on its ## Progress; one `--wave-branch <b>` in it becomes the `owner ruling: wave_branch` the next wave-build reads
#:  run-owner-rulings <parent_runfile> [--json]  # delegated to automate-lanes.sh — READ-ONLY: the owner's standing notes and wave-branch ruling (recorded since the last `wave built:`)
#:  lane-base-check  <parent_runfile>                   # delegated to automate-lanes.sh — READ-ONLY, per-PR mode (`## Run Config` `- wave_mode: off`) only: one `lane-base-check: re-pass — <lane> <pr> is <k> commit(s) behind <base> — lane-launch <lane_dir> --owner-command '<cmd>' --resume-run <run_id>` line per lane parked awaiting_merge on an older base (GitHub compare behind_by), or `re-pass — <lane> <pr> head moved on the forge to <head> past the lane's checkout (<sha>), no drain there — lane-launch …` per lane parked awaiting_merge or escalated (head-tied check cause) whose PR head moved on GitHub past its checkout (compare `ahead`, behind_by 0), else `current —` / `unknown —`, then `<n> to re-pass`; `skipped —` when not per-PR mode; never launches, fetches, merges or pushes; exit 0 (1 refused)
#:  wave-plan        <parent_runfile> [--wave-branch <name>]  # parallel-automate/21: delegated to automate-lanes.sh — READ-ONLY: prints the operator's wave-branch integration commands (one `git merge --no-ff <head sha>` per lane) + the conflict rules; executes no git mutation, push or gh write
#:  wave-build       <parent_runfile> [--wave-branch <name>]  # delegated to automate-wave.sh — runs what wave-plan prints and stops at an OPEN wave PR: temp worktree off fresh origin/<base>, `--no-ff` merge of each lane PR head in planner order, ci-local.sh, the release commit last, regular push of the wave branch only, `gh pr create`, one parent ## Progress line; never merges a PR or pushes a lane branch; exit 0 opened/done (already open), 1 refused (nothing created), 2 STOPPED (worktree kept, nothing pushed); run it as a BACKGROUND command
#
# Exit codes: 0 success; 1 generic failure; 2 abort (malformed pre-existing config, §7);
# 3 progress-append's `current_not_set` guard (the line WAS appended; ## Current was never set).
# (learning-emit, brief-repair, reconcile-status, escalation-cause, meta-entry, meta-push-failed and meta-publish are
# the fail-SAFE exceptions: they ALWAYS exit 0 — never die/abort; meta-entry's and meta-publish's verdict lines carry
# the outcome.)
#
# TEST SEAM (tests only — never set it in a real run): LOOMWRIGHT_META_SYNC_BIN names the meta-sync
# script `meta-entry` and `meta-publish` invoke (default: the sibling meta-sync.sh). (automate-lanes.sh forwards its own
# meta-sync path to `trail-pr` through it — the same sibling in a real run; see _lanes_meta_trail.)
# It selects WHICH meta-sync runs, never the mode — the mode is always read from `setup-memory.sh mode`.
# test-automate-helpers.sh uses it for mutation control (i): a pull stand-in that exits 0 on a fetch
# failure must turn its "abort, nothing created" assertion red.

set -euo pipefail

JQ="${LOOMWRIGHT_JQ_BIN:-jq}"
GH="${LOOMWRIGHT_GH_BIN:-gh}"

NL_CHAR='
'

die()   { echo "automate-helpers: $*" >&2; exit 1; }
abort() { echo "automate-helpers: ABORT: $*" >&2; exit 2; }

# >>> family-file loader (_ah_source / _ah_bundle) — dispatcher-only, belongs to no family
# The helper families live in automate-helpers.d/<name>.sh (parallel-automate/11). Each is sourced
# by ONE `_ah_source <name>` line between `# >>> automate-helpers.d/<name>.sh` and
# `# <<< automate-helpers.d/<name>.sh` markers, at the position its text held when this was a
# single file, so `_ah_bundle` (this script with each such line replaced by the family's text)
# reproduces that file's line order. `--help` reads the bundle twice: _ah_usage assembles the `#:  `
# usage segments (header note above), then a grep adds the few `#   ` comment lines inside the
# families and the gate-eval block; test-automate-helpers.sh runs the bundle as one file.
# Listed by name, never globbed: a stray file in automate-helpers.d/ is never sourced.
# A missing, unreadable or empty family file fails CLOSED (exit 1, the file named), never a silent no-op.
# `$0` stays this dispatcher, so every `$(dirname "$0")` sibling lookup is unchanged.
_ah_source() {
  local _ah_f
  # No `dirname`: this runs once per file on every start, and each call would start two processes.
  case "$0" in */*) _ah_f="${0%/*}" ;; *) _ah_f=. ;; esac
  _ah_f="$_ah_f/automate-helpers.d/$1.sh"
  { [ -f "$_ah_f" ] && [ -r "$_ah_f" ] && [ -s "$_ah_f" ]; } || die "missing family file: automate-helpers.d/$1.sh"
  . "$_ah_f"
}
# _ah_bundle [<dispatcher>] — print <dispatcher> (default: this script) with every `_ah_source <name>`
# line replaced by automate-helpers.d/<name>.sh read from beside it. Self-contained (the test harness
# evals this one function): a missing, unreadable or empty family file prints one stderr line naming
# it and exits 1.
_ah_bundle() {
  local _ah_d="${1:-$0}"
  AH_FAM="$(dirname "$_ah_d")/automate-helpers.d" awk '
    /^_ah_source [a-z][a-z-]*$/ {
      f = ENVIRON["AH_FAM"] "/" $2 ".sh"; n = 0
      while ((r = (getline l < f)) > 0) { print l; n++ }
      close(f)
      if (r < 0 || n == 0) { print "automate-helpers: missing family file: automate-helpers.d/" $2 ".sh" > "/dev/stderr"; exit 1 }
      next
    }
    { print }
  ' "$_ah_d"
}
# _AH_HELP_SEGMENTS — the --help usage order: an explicit list, never a glob. A family name is that
# family's `#:  ` block; an hdr-* name is the dispatcher header group its `#:@ <name>` line opens.
_AH_HELP_SEGMENTS="config runfile intake resume hdr-gate learning escalation reconcile-status hdr-trail meta elsewhere plan-waves right-size tier backlog followup owner-notes hdr-lanes"
# _ah_usage [<dispatcher>] — print the `#:  ` usage lines of _ah_bundle's output as `  <line>`, one
# segment at a time in _AH_HELP_SEGMENTS order. A line's segment is the family whose
# `# >>> automate-helpers.d/<name>.sh` markers enclose it, else the dispatcher's open `#:@` group.
# Fails CLOSED (stderr, exit 1, nothing printed): a listed segment with no line, a line in an unlisted
# segment, a duplicated segment, a `#:@` group opened twice or named like a family, a usage line
# outside any segment, or any other `#:` line shape.
_ah_usage() {
  _ah_bundle "$@" | awk -v order="$_AH_HELP_SEGMENTS" '
    function bad(m) { err = err "automate-helpers: --help: " m "\n" }
    /^# >>> automate-helpers\.d\/[a-z][a-z-]*\.sh$/ {
      fam = $3; sub(/^automate-helpers\.d\//, "", fam); sub(/\.sh$/, "", fam); hdr = ""; fams[fam] = 1; next }
    /^# <<< automate-helpers\.d\// { fam = ""; next }
    /^#:@ [a-z][a-z-]*$/ {
      if (fam != "") { bad("segment marker inside family " fam ": " $0); next }
      if ($2 in hdrs) bad("segment group repeated: " $2)
      hdr = $2; hdrs[hdr] = 1; next }
    /^#:  [a-z]/ {
      seg = (fam != "") ? fam : hdr
      if (seg == "") { bad("usage line outside any segment: " $0); next }
      l = $0; sub(/^#:  /, "  ", l); buf[seg] = buf[seg] l "\n"; next }
    /^#:/ { bad("malformed usage-block line: " $0); next }
    { hdr = "" }
    END {
      n = split(order, s, " ")
      for (i = 1; i <= n; i++) {
        if (s[i] in listed) bad("segment listed twice: " s[i])
        listed[s[i]] = 1
        if (!(s[i] in buf)) bad("segment has no usage line: " s[i])
      }
      for (k in buf) if (!(k in listed)) bad("usage lines in an unlisted segment: " k)
      for (k in hdrs) if (k in fams) bad("segment group named like a family: " k)
      if (err != "") { printf "%s", err > "/dev/stderr"; exit 1 }
      for (i = 1; i <= n; i++) printf "%s", buf[s[i]]
    }'
}

# <<< family-file loader
# >>> automate-helpers.d/config.sh
_ah_source config
# <<< automate-helpers.d/config.sh
# >>> automate-helpers.d/runfile.sh
_ah_source runfile
# <<< automate-helpers.d/runfile.sh
# --------------------------------------------------------------------------- #
# §2 — folder / backlog-doc resolvers
# --------------------------------------------------------------------------- #

# is_done <file> — true when the file carries a terminal close-out stamp on its
# `## Status:` HEADING line. Both terminal values count: `done_with_escalation`
# work still SHIPPED, so re-picking it would redo merged work. (The `\b` after a
# bare `done` does NOT match `done_with_escalation` — `_` is a word character —
# which is why the escalated arm is spelled out rather than left to the boundary.)
# Authority for what is written here: automate-trail.sh closeout step 5 (post-merge),
# which stamps the value ON this heading for exactly this reason. (Before
# automate-followups/37, self-heal-advisory step 2.5 stamped it pre-merge.)
# A stamp quoted in a code fence does not count: automate-helpers.d/status-stamp.sh.
# >>> automate-helpers.d/status-stamp.sh
_ah_source status-stamp
# <<< automate-helpers.d/status-stamp.sh
is_done() { status_is_done "$1"; }

# is_not_ready <file> — true when the file carries a not-ready-to-run stamp on
# its `## Status:` HEADING line (`proposed` or `parked`). This is a SEPARATE
# predicate from `is_done` and MUST NOT be folded into it (decision H2):
# `is_done` is shared with `resume-glob`, whose run files use a DIFFERENT
# status vocabulary (`running|paused|done`, per docs/RESULT_SCHEMAS.md
# §AUTOMATE_RUN) — a run file stamped `## Status: paused` must never be
# treated as not-ready, so `is_not_ready` is called ONLY from `resolve_folder`
# and `resolve_backlog_dir`, never from `resume_glob`.
is_not_ready() { status_is_not_ready "$1"; }

# is_run_file <file> — true when the file carries the `/automate` run-file title
# line `# Automate Run:` (docs/RESULT_SCHEMAS.md §AUTOMATE_RUN; the H1 every run
# file is written with). A SHAPE check, not a filename rule: the per-run result
# sidecars `<run_id>.review-heal-result.md` / `<run_id>.supervisor-result.md`
# (skills/automate-loop/SKILL.md §6 steps 2-3) share this directory and the `.md`
# extension but are verbatim `## REVIEW_HEAL_RESULT` / `## SUPERVISOR_RESULT`
# blocks with no such line, so they — and any future sidecar — are never taken
# for a run. Line-anchored ANYWHERE in the file, deliberately not "line 1 only":
# a leading blank line or front-matter must never hide a real incomplete run from
# RESUME (hiding a run is the worse failure).
#
# Tolerated title forms (RUN_TITLE_ERE, automate-followups/19) — the line may
# differ from the exact `# Automate Run:` only in:
#   D1 letter case — `# automate run:` matches (no sidecar carries the phrase,
#      and a miss hides a run);
#   D2 a leading UTF-8 BOM (bytes EF BB BF) — built with printf octal because
#      BSD grep ERE has no `\x` escape, and matched under `env LC_ALL=C` so the
#      bytes compare as bytes in every locale;
#   D3 0-3 leading spaces — the CommonMark ATX-heading limit. 4+ spaces or a
#      leading tab is an indented CODE BLOCK, not a heading: a sidecar or
#      requirement quoting `    # Automate Run: x` must never be listed (that
#      would re-create the `resume_ambiguous` failure automate-followups/03 fixed);
#   D4 whitespace — zero-or-more spaces/tabs between `#` and `Automate`,
#      one-or-more between `Automate` and `Run`, zero-or-more before `:`.
#      Exactly ONE `#`: `## Automate Run:` (an H2) is not a run file.
# build-handoff.sh's AUTOMATE title reader carries a mirrored copy of these two
# assignments (it does not source this file) — change both together.
#
# Callers (every one shares this predicate, so a tolerated title is accepted by
# all of them): `resume_glob` (the RESUME list); the `runfile-write` validator
# `_runfile_refusal` (the staged-content check AND the existing-file check that
# arms the append-only Progress rule); `progress_append` and `queue_checkoff`
# (their target pre-checks); and `plan_waves` (its run-file-vs-item-list input
# branch). Requirement files are not run files, so `resolve_folder` /
# `resolve_backlog*` never call it (same scoping discipline as `is_not_ready`,
# decision H2).
_RUN_TITLE_BOM="$(printf '\357\273\277')"
RUN_TITLE_ERE="^(${_RUN_TITLE_BOM})? {0,3}#[[:blank:]]*[Aa][Uu][Tt][Oo][Mm][Aa][Tt][Ee][[:blank:]]+[Rr][Uu][Nn][[:blank:]]*:"
is_run_file() { env LC_ALL=C grep -qE "$RUN_TITLE_ERE" "$1" 2>/dev/null; }

# >>> automate-helpers.d/intake.sh
_ah_source intake
# <<< automate-helpers.d/intake.sh
# >>> automate-helpers.d/resume.sh
_ah_source resume
# <<< automate-helpers.d/resume.sh
# --------------------------------------------------------------------------- #
# §10 — trusted auto-merge gate (conditions enumerated in skills/automate-loop/SKILL.md §10; fail CLOSED, SELF-RESOLVING)
# --------------------------------------------------------------------------- #

# _ge_result_field <file> <field> — bounded grep/awk extraction of one scalar
# field's value from the LAST `REVIEW_HEAL_RESULT` block in <file> (markdown
# `## REVIEW_HEAL_RESULT` / `- field: value` bullet form, OR YAML
# `REVIEW_HEAL_RESULT:` / `  field: value` form — "last block wins", mirroring
# result_block_parser.py's own convention). result_block_parser.py exposes NO
# CLI (it is a library; its `__main__` guard prints a usage notice and exits 0
# — checked before writing this), so this is the bounded grep/awk fallback the
# brief sanctions. Prints the trimmed scalar (surrounding double-quotes
# stripped), or nothing when the field/file/block is absent.
_ge_result_field() {
  local file="$1" field="$2"
  [ -f "$file" ] || return 0
  awk -v field="$field" '
    BEGIN { in_block = 0; val = "" }
    /^##[ \t]*REVIEW_HEAL_RESULT[ \t]*$/ { in_block = 1; val = ""; next }
    /^REVIEW_HEAL_RESULT:[ \t]*$/        { in_block = 1; val = ""; next }
    in_block && /^##[ \t]/                        { in_block = 0 }
    in_block && /^[A-Za-z_][A-Za-z0-9_]*:[ \t]*$/  { in_block = 0 }
    in_block {
      line = $0
      sub(/^[ \t]*-[ \t]*/, "", line)
      sub(/^[ \t]+/, "", line)
      if (line ~ ("^" field "[ \t]*:")) {
        sub(("^" field "[ \t]*:[ \t]*"), "", line)
        sub(/[ \t]+#.*$/, "", line)
        gsub(/^"/, "", line)
        gsub(/"$/, "", line)
        val = line
      }
    }
    END { print val }
  ' "$file"
}

# _ge_pr_parts <pr_url> — "owner\trepo\tnumber" parsed from a
# https://github.com/<owner>/<repo>/pull/<n> URL, or three empty fields when
# the URL does not match (the caller's subsequent gh/api calls then target a
# malformed path and fail closed on their own — no separate error path needed).
_ge_pr_parts() {
  local url="$1" rest ownerrepo number owner repo
  case "$url" in
    *github.com/*/*/pull/*)
      rest="${url#*github.com/}"
      ownerrepo="${rest%%/pull/*}"
      number="${rest#*/pull/}"
      number="${number%%[!0-9]*}"
      owner="${ownerrepo%%/*}"
      repo="${ownerrepo#*/}"
      printf '%s\t%s\t%s\n' "$owner" "$repo" "$number"
      ;;
    *)
      printf '\t\t\n'
      ;;
  esac
}

# _ge_protection_class <gh output> — classify a FAILED
# `gh api repos/<owner>/<repo>/branches/main/protection` read (stdout and stderr
# merged; gh prints the JSON error body with no trailing newline, so its
# `gh: <message> (HTTP NNN)` line can share a line with that body). The status is
# read from the LAST line that ENDS in gh's `(HTTP NNN)` token, never from a bare
# `404` anywhere in the text. Prints `not_enforceable` for a 404 (no protection
# configured) or for GitHub's paid-plan refusal (a 403 whose own `gh: ` line
# carries the refusal message: a private repo on GitHub Free cannot have branch
# protection, so nothing is enforced); `unreadable` for anything else, any other
# 403 included. Mirrors wait-for-checks.sh's `HTTP 404` arm for the 404.
_ge_protection_class() {
  local status_line status
  status_line="$(printf '%s\n' "$1" | sed -n -E '/\(HTTP [0-9]{3}\)[[:space:]]*$/p' | tail -n 1)"
  status="$(printf '%s' "$status_line" | sed -n -E 's/.*\(HTTP ([0-9]{3})\)[[:space:]]*$/\1/p')"
  case "$status" in
    404) echo "not_enforceable" ;;
    403)
      # The message is read from gh's own `gh: ` line only (the text after its LAST
      # `gh: `), never from a JSON body that shares the line.
      case "${status_line##*gh: }" in
        *"Upgrade to GitHub Pro"*) echo "not_enforceable" ;;
        *)                         echo "unreadable" ;;
      esac
      ;;
    *)   echo "unreadable" ;;
  esac
}

# gate-eval <pr_url> <ctx.json> [--root <checkout>]
# SELF-RESOLVING decision over the trusted-merge conditions (red-team-hardening item 03;
# the authoritative enumeration is skills/automate-loop/SKILL.md §10):
# the gate re-derives every condition it can from LIVE ground truth (`gh`,
# GraphQL, `classify-risk.sh`, and two artifact-file reads) instead of trusting
# a model-authored value — a caller can no longer hand the gate a fabricated
# verdict for any of conditions 2 through 9. Prints "MERGE" and EXECUTES
# `gh pr merge --squash --match-head-commit <live head> <url>` ONLY when EVERY
# condition holds (the SHA pin makes GitHub refuse a head that moved after the
# checks read it — that refusal parks as merge_command_failed); otherwise prints
# "PARK: <reason>" and returns 0 (a PARK is a normal, expected outcome — fail
# CLOSED, never crash).
#
# ONE IMPLEMENTATION, TWO MODES: each condition below is a shared condition function `_gec_<id>`, run in gate
# order from the ONE condition-id list `_GE_CONDITION_IDS` by the ONE runner `_ge_run` (the block above
# gate_eval() says what each sets). gate-eval stops at the first failing one and prints its PARK line;
# the read-only `merge-verdict` runs them all and prints a TRUSTED_MERGE_VERDICT object, never the merge.
#
# ctx.json shape — SHRUNK to exactly what only the drain/caller can know (every
# other former key is now GATE-OWNED and REFUSED if present — see below):
#   {
#     "drain_result": "READY|ESCALATED",           # cond 1 — the owned drain's terminal decision
#        # (`died` / `superseded_by_merge` — AUTOMATE_RUN owned_drain_result values with no
#        # REVIEW_HEAL_RESULT behind them — never reach the gate; if passed, cond 1 PARKs them.)
#     "termination_reason": "converged|bound_hit|sub_floor_converged|ci_untrusted|claimed|claim_unreadable|claim_lost|claim_holder_not_in_session",  # cond 1b
#        # A "sub_floor_converged" drain skipped its final all-channel re-scan, so it is NOT
#        # merge-eligible. "ci_untrusted" (ci-trust-probe-01) always pairs with drain_result ==
#        # "ESCALATED" (never "READY" — scripts/ci-run-probe.sh classifying a required check
#        # untrusted_infra still blocks READY, review-heal/SKILL.md §"READY redefinition"), so a
#        # well-formed ctx already PARKs via cond 1's plain drain_result != "READY" check below.
#        # Condition 1c (below, immediately after 1b) is a SEPARATE, DELIBERATE defense-in-depth
#        # PARK for this value specifically — bot review (PR #266) correctly flagged an earlier
#        # draft of this comment as self-contradicting, since it claimed "no code change needed"
#        # for the exact branch the same diff adds. Read with an explicit has()/!= null check:
#        # missing/null ⇒ PARK.
#     "ready_sha": "<sha>",                         # cond 2 — the drain's claim, cross-checked
#        # against the LIVE `gh pr view --json headRefOid` (never trusted alone). Absent, null
#        # or "" ⇒ PARK: ready_sha_missing (never head_sha_moved; the live head is never substituted).
#     "trust_unprotected": true|false,              # cond 4 override — a legitimate operator flag,
#        # NOT a fact the gate can observe, so it stays a ctx input. The per-repo automation
#        # profile's own `trust_unprotected` is read by the gate ITSELF (cond 4, below) and only
#        # ORs into this flag — the ctx can never turn a profile `true` off, nor carry the profile's value.
#     "review_heal_result_path": "<path>",          # cond 1/1b cross-check — a file containing the
#        # verbatim REVIEW_HEAL_RESULT block the owned drain emitted; drain_result/termination_reason
#        # above MUST match the block's own decision/termination_reason, or the gate PARKs — the
#        # drain's self-report is corroborated against the artifact it actually wrote, never trusted blind.
#     "supervisor_result_path": "<path>"            # cond 5 rubric — a file containing a
#        # `rubric_score: N/M` line (the Supervisor Phase 4.5 SUPERVISOR_RESULT record). The gate
#        # parses it itself; N==M ⇒ satisfied, no such line ⇒ "na" (not a blocker), unreadable file ⇒ PARK.
#   }
#
# GATE-OWNED KEYS — REFUSED, NEVER TRUSTED. The ctx keys below now name
# conditions the gate computes itself. If ANY of them is present in ctx.json --
# REGARDLESS of the value it carries — the gate PARKs with
# `ctx_carries_gate_owned_key` BEFORE evaluating anything else: `high_risk`,
# `risk_reasons`, `head_sha`, `base`, `review_decision`,
# `unresolved_human_thread`, `protection_enforceable`, `checks_green`,
# `rubric_satisfied`, `rules_gate`, `rules_ok`, `rules_check`, `merge_overlap`, `required_reviews`,
# `bypass_actors`, `ruleset_enforceable`. A caller
# attempting to hand the gate a pre-computed verdict for a gate-owned condition is refused, never silently accepted.
#
# PER-REPO AUTOMATION PROFILE — read by the gate ITSELF through the sibling
# `"$(dirname "$0")/automation-profile.sh" get <root> <key> --value` (never PATH; the profile is user
# scope only, keyed by <root>'s origin slug — a repo-relative file is never read). Three keys reach the
# gate; none adds a numbered condition (the gate has ten numbered conditions): the PRE-CHECK `merge: never` ⇒
# `PARK: merge_disabled_by_profile`, right after the gate-owned key refusal and before cond 1 (the slot
# `ctx_carries_gate_owned_key` sits in); cond 3b's `required_reviews: N` (cond 3, below); and cond 4's
# `trust_unprotected: true`, which ORs into ctx's `trust_unprotected` and never turns it off.
# A profile the sibling cannot give (sibling absent, a non-zero exit, a value outside the key's domain)
# reads as the key's default — `merge: ask`, `required_reviews: 0`, `trust_unprotected: false` — the
# profile's own fail-toward-default rule (automation-profile.sh's header): every default is the gate as
# it was before the profile, so a profile can only narrow the gate (never, N reviews) or widen it the
# one way --trust-unprotected already can, and an unreadable profile does neither.
#
# Self-resolution per condition (all fail CLOSED — any read failure ⇒ PARK):
#   cond 2  `gh pr view <url> --json headRefOid,baseRefName,statusCheckRollup` (this combined
#           call also feeds cond 5's checks — mirrors review-heal/SKILL.md §U1(a)'s own combined
#           read). Live `headRefOid` must equal ctx's `ready_sha`; live `baseRefName` must equal
#           the resolved base. After the head checks, the gate ITSELF resolves `<base>` ONCE with
#           the sibling `"$(dirname "$0")/resolve-base-branch.sh" --repo <root>` (unresolved /
#           invalid / resolver absent ⇒ `base_branch_unresolved`, never a `main` fallback; not
#           the live `baseRefName` ⇒ `base_branch_mismatch`); cond 6 reuses that one value.
#   cond 3  a SEPARATE `gh pr view <url> --json reviewDecision` call (kept apart from cond 2's read
#           so a reviewDecision-specific failure parks on its OWN named reason,
#           `review_decision_unreadable`, rather than being masked by cond 2's `head_sha_moved`
#           firing first on a combined-call failure) — null ⇒ "none", unreadable ⇒ "unreadable" —
#           PLUS the review-threads GraphQL query — adapted from review-heal/SKILL.md §U1(b) (same
#           query minus the unused `body` field) — to compute the unresolved-human-thread blocker: any unresolved thread
#           whose first-comment actor is NOT in the trusted-actor set
#           (`${HOME}/.claude/loomwright/trusted-actors.json`, red-team-hardening item 01 — same
#           fail-CLOSED "absent file ⇒ nobody trusted" resolution as `wrap-external-text.sh`, no
#           `bot_author_re` fallback here) blocks; `hasNextPage` (truncated >100 threads) blocks;
#           any GraphQL read error blocks.
#           COND 3b — the second half of cond 3, evaluated right after the threads check — only when the
#           profile's `required_reviews` is N >= 1 (absent or 0 ⇒ no read at all): a FRESH
#           `gh pr view <url> --json author,reviews`. For each distinct account that is not the PR
#           author AND whose review's `authorAssociation` is OWNER, MEMBER or COLLABORATOR (an outside
#           account — CONTRIBUTOR, NONE, … — never counts: anyone can approve on a public repo), its
#           LATEST review among APPROVED / CHANGES_REQUESTED / DISMISSED (by submittedAt;
#           COMMENTED and PENDING never change it) counts when that state is APPROVED and the review's
#           commit is the live head cond 2 confirmed. Fewer than N ⇒ `PARK: required_reviews_unmet
#           <have>/<N>`; a failed read, non-JSON, a missing/empty author login, a non-array
#           `reviews` or a review with no string `authorAssociation` ⇒ `PARK: reviews_unreadable` (fail CLOSED). It only adds: cond 3's
#           reviewDecision and cond 4's protection still apply; a ctx `required_reviews` is refused.
#   cond 4  `gh api repos/<owner>/<repo>/branches/<live base>/protection` UNIONED with the base's
#           rulesets (`rules/branches/<base>`, required-checks-rulesets.sh, which hands the gate the
#           raw rule array as RSR_RULES), then ONE `gh api --method GET repos/<o>/<r>/rulesets/<id>`
#           per distinct `ruleset_id` (gate-ruleset-bypass.sh; REST docs
#           https://docs.github.com/rest/repos/rules#get-rules-for-a-branch and
#           https://docs.github.com/rest/repos/rules#get-a-repository-ruleset, shapes read live
#           2026-12-19). A rule counts only when its ruleset's detail reads `enforcement: active`; a
#           counted rule requiring a check or >=1 approving review is enforceable and only counted
#           rules' checks join cond 5's list. Parks, in this order: `protection_unreadable` (the
#           classic read, below, or enforceable classic protection whose
#           bypass_pull_request_allowances is not an object of absent / null / array-of-object
#           users, teams, apps), `rulesets_unreadable` (the rules read failed — any 403 but the
#           paid-plan one, a 5xx, a body that is not a rule array — or a rule has no numeric
#           `ruleset_id`, a required_status_checks rule whose ruleset is not known to be evaluate /
#           disabled has a list that is not objects each with a non-empty string `context`, or a
#           library will not load), `ruleset_bypass_unreadable` (a ruleset the gate would rely on
#           has a detail read that failed, no `enforcement`, or no `bypass_actors` — returned only
#           to callers with write access; a missing list is never `[]`), `unprotected_branch`, then
#           `protection_bypassable (<first 3 actors, "; ">)`: a
#           non-human actor (Integration — Copilot included — DeployKey, a classic app allowance, an
#           unknown actor_type) can bypass relied-on protection in a mode other than pull_request.
#           Human actors (and any actor in pull_request mode, classic `enforce_admins` off, classic
#           user / team allowances) are only flagged: one `FLAG: bypass_actor <name>` line each on
#           STDERR, whatever the verdict. `--trust-unprotected` overrides `unprotected_branch` only.
#           Rules 404 / paid-plan 403 ⇒ no rulesets. Classic: a 404 ⇒ unprotected (false);
#           the 404 is matched by gh's `(HTTP 404)` status token, never a bare `404` substring.
#           GitHub's paid-plan refusal (a 403 whose own `gh: ` line carries the paid-plan refusal
#           message — a private repo on GitHub Free cannot have branch protection) likewise reads
#           as not enforceable (false), so `--trust-unprotected` covers it (`_ge_protection_class`).
#           ANY OTHER error, any other 403 included ⇒ `protection_unreadable` (PARK).
#           `trust_unprotected` stays a ctx input (an operator flag, not an observable fact); the
#           profile's `trust_unprotected: true` ORs into it, read only when nothing is enforceable
#           and the ctx flag is not already true.
#   cond 5  required-check greenness from the SAME protection payload's required-context list
#           (review-heal/SKILL.md §U2's discovery recipe) cross-referenced against the combined
#           call's `statusCheckRollup` (a NAMED required context: success or neutral only), THEN
#           the WHOLE rollup, judged by the sibling checks-rollup.sh (`checks_rollup_judge`):
#           any failing, pending or in-progress check ⇒ `checks_not_green — <name>[, <name>…]`
#           (PARK) whether or not protection lists it, an EMPTY required list (404, paid-plan
#           403, reviews-only protection) included; every check success, neutral or skipped, or
#           an empty rollup ⇒ holds. `.supervisor/config.json` `ignore_checks` names are skipped
#           (never a required context) and printed as `ignored: <name>` lines before the verdict;
#           a malformed key ignores nothing and prints its advisory line. Rubric satisfaction is now a FILE READ: ctx's
#           `supervisor_result_path` is parsed for a `rubric_score: N/M` line by THIS gate (never
#           asserted by a caller) — N==M ⇒ satisfied, absent line ⇒ "na" (not a blocker), unreadable
#           file ⇒ PARK.
#   cond 6  the gate ITSELF resolves `<base>` with the sibling
#           resolver, in cond 2 (above): cond 6 reuses that one value, already checked equal to
#           the live `baseRefName`, and never calls the resolver again, so the two cannot disagree;
#           then invokes `"$(dirname "$0")/classify-risk.sh" origin/<base> <live head_sha>
#           --root <root> --owner-policy` and reads `.high_risk`/`.reasons` from its own output — no
#           ctx input of any kind feeds this condition any more. NO per-PR override of any kind (owner
#           decision R5): not `--trust-unprotected` (cond 4 only), not a ctx key, not an exclude list.
#           The ONE per-repo input is the owner's risk POLICY (R5 as amended 2026-12-22): the
#           automation profile's `risk_paths`, which classify-risk.sh reads itself (user scope, owner
#           set through /setup automate or Studio) — it names which paths are high-risk on this repo
#           and can never drop trusted-root, protected-file, gate-config or `.agent/risk.json` surfaces.
#   cond 7  evaluated AFTER cond 6. PIN FIRST (automate-followups/16), before the helper runs:
#           `git -C <root> rev-parse HEAD` must equal the live head SHA cond 2 confirmed, else
#           `rules_gate_head_mismatch` (a non-checkout root / unreadable or empty HEAD parks the
#           same way — never a match); then `git status --porcelain -uall`, read from the repo top
#           level, must list nothing outside `.supervisor/` and `.claude/agent-memory/` (tracked
#           edits, staged changes and untracked non-ignored files all count; gitignored files do
#           not), else `rules_gate_dirty_tree` (a failing `git status` parks the same way).
#           Local-only git state cannot hide dirt: a tracked file flagged assume-unchanged or
#           skip-worktree (`git ls-files -v`) parks; ignored-ness is judged from per-directory
#           `.gitignore` files plus the USER's global excludes file (`core.excludesFile` from
#           `git config --global --includes`, else `$XDG_CONFIG_HOME/git/ignore` /
#           `~/.config/git/ignore`; absolute, and PHYSICALLY outside the checkout only —
#           symlinks and directory aliases resolved, ancestors compared by device + inode), so
#           `.git/info/exclude` and a repo-local or env-injected `core.excludesFile` cannot hide
#           an untracked file, and an untracked `.gitignore` git reads (outside an ignored
#           directory) parks; the GIT_CONFIG_* env injection family is unset and fsmonitor /
#           untracked-cache are off; a root whose top level cannot be read parks, and so does
#           one whose physical path is neither that top level nor beneath it (a `core.worktree`
#           pointing the repo at another tree). With neither HOME nor XDG_CONFIG_HOME set there
#           is no user global config: the `--global` read is skipped and the key read as unset.
#           SUBMODULES:
#           the status read runs with `--ignore-submodules=none` (a committed `.gitmodules`
#           `ignore = all` cannot hide a dirty submodule or one checked out at a commit other
#           than the recorded one), and every checked-out submodule gets the same reads,
#           recursively. Both are fail-CLOSED with NO override; the helper is not called on a
#           checkout that fails either. Honest limits: a rule `binds` path under one of the two
#           excluded engine-owned paths is not covered by the cleanliness pin, and settings in
#           the repo's own `.git/config` that redefine a modification (`core.fileMode=false`,
#           `core.autocrlf`, clean filters) are honoured as configured; a globally-ignored file
#           is trusted not to be a bound file, and a HARD link from the global excludes path to
#           an in-repo file is not detected (symlinks and aliases are); an un-initialised
#           submodule (no `.git`) is not descended into, and a submodule path git must quote
#           parks; the untracked-`.gitignore` park relies on `ls-files -o -i --directory`
#           listing the contents of a directory no rule ignores rather than collapsing it
#           (git 2.54 / 2.55 list them; the R11f harness precondition asserts it); a tool
#           cache's self-ignoring `*` .gitignore (.pytest_cache/, .venv/) parks unless a
#           committed or global ignore covers its directory. Fix hint for
#           a clean-checkout `rules_gate_dirty_tree`: a committed or global ignore line (never
#           `.git/info/exclude`). Normal path: the owned inline `/review-pr`
#           drain checks the PR branch out on the main-thread checkout, so `<root>` is at the PR
#           head when GATE runs. Then the gate ITSELF invokes `"$(dirname "$0")/rules-gate-verdict.sh"
#           --root <root>` (sibling lookup, never PATH) and reads `.verdict` with an explicit
#           has() + `type == "string"` check. AFFIRMATIVE test: `ok` or `none` (nothing countable
#           to verify, D3) ⇒ holds; anything else PARKs with a named reason — `fail` ⇒
#           `rules_check_failed (<up to 3 countable ids, "; ">)`, `unresolved` ⇒
#           `rules_check_unresolved (<ids>)`, `unstamped` ⇒ `rules_unstamped (<text>)` where the
#           text follows the helper's optional `unstamped_reason` (message only — the park is keyed
#           on the verdict): `countable_set_drift` ⇒ `countable rule set changed since the last
#           /rules check --confirm on this machine`, `legacy_stamp` ⇒ `the stamp predates the
#           recorded countable rule set; re-run /rules check --confirm on this machine`, anything
#           else (never_confirmed / missing / unknown) ⇒ `<n> countable must-check(s) never
#           confirmed on this machine` (when the helper answers `unstamped`: skills/automate-loop/
#           SKILL.md §10 condition 7, D3's middle form), `cmd_disabled` ⇒
#           `rules_cmd_disabled`, and `unreadable` / helper absent / non-zero exit / non-JSON /
#           missing or non-string `.verdict` / any unrecognised verdict ⇒ `rules_gate_unreadable`.
#           No ctx input feeds it (`rules_gate`/`rules_ok`/`rules_check` are refused) and NO flag,
#           config key or project file overrides it.
#
# Every PARK reason from the pre-self-resolving gate is preserved verbatim:
# ctx_unreadable, drain_not_ready, sub_floor_not_merge_eligible, head_sha_moved,
# review_decision_blocking, review_decision_unreadable,
# unresolved_human_thread, unprotected_branch, checks_not_green,
# rubric_unsatisfied, high_risk_diff, merge_command_failed — except the
# literal-`main` base check's reason, retired into cond 2's resolved-base check
# (base_branch_unresolved / base_branch_mismatch, below). New reasons added by
# self-resolution: ctx_carries_gate_owned_key, review_heal_result_unreadable,
# drain_result_mismatch, protection_unreadable, supervisor_result_unreadable.
# New reasons added by gate-condition-4-rulesets (cond 4, after protection_unreadable):
# rulesets_unreadable, ruleset_bypass_unreadable, protection_bypassable.
# New reason added by ci-trust-probe-01: ci_untrusted_not_merge_eligible (an
# explicit, unconditional defense-in-depth PARK for termination_reason ==
# "ci_untrusted" — see cond 1b below; a well-formed ctx already PARKs via
# drain_not_ready since a real drain never pairs ci_untrusted with READY, but
# this guard also catches a hypothetically-corrupted ctx that claims READY
# anyway, exactly like the pre-existing sub_floor_converged guard it sits
# beside). New reasons added by condition 7 (rule-enforcement-at-review-and-merge):
# rules_check_failed, rules_check_unresolved, rules_unstamped, rules_cmd_disabled,
# rules_gate_unreadable. New reasons added by condition 7's checkout pin
# (automate-followups/16, evaluated before the helper call): rules_gate_head_mismatch,
# rules_gate_dirty_tree. New reasons added by base-branch-configurable (now cond 2,
# evaluated after the head checks and before cond 3): base_branch_unresolved,
# base_branch_mismatch.
# New reason added by ready-sha-missing-not-head-sha-moved (cond 2, checked before the head
# comparison): ready_sha_missing (an absent / null / "" ctx `ready_sha` — no head moved).
#   cond 8  (Studio D80) evaluated AFTER cond 7: the merge does not break a live parallel wave
#           beyond the owner's line. The gate ITSELF reads the repo's policy FIRST, from the sibling
#           `"$(dirname "$0")/automate-lanes.sh" merge-overlap-policy get [--repo <owner/name>] --json`
#           (the repo the PR url names, as merge-overlap resolves it): `off` ⇒ holds silently, without
#           the check — merge-overlap is never run. When the sibling gives no mode (absent or failing)
#           the gate reads the repo's stored policy itself through the sibling's own store reader
#           (`_ge_ov_stored_mode` sources automate-lanes.d/overlap.sh), so the entry point absent under
#           `refuse` still parks. Otherwise it invokes the sibling's
#           `merge-overlap <url> --json` (no ctx input feeds it; a ctx `merge_overlap` key is refused as
#           gate-owned), whose usable document's `.policy.mode` wins. Only a policy that is not stored,
#           or cannot be read at all, is `warn` — the store's own default, as `merge-overlap-policy get` says. `refuse` with `conflict_grade ==
#           "complex"` ⇒ `PARK: merge_overlap (complex conflict — L<k> <pr>: <files>; …)`; `refuse` with
#           the check failed (`check_failed`, the helper absent, non-zero exit or not a v1 document) ⇒
#           `PARK: merge_overlap (could not check: <why>)` (fail CLOSED). Every other case holds; a
#           `conflict`, `overlap` or `unreadable` state, or a failed check under `warn`, prints ONE
#           `merge-overlap: <summary>` line before the verdict, which the driver carries onto its
#           Progress line (never silent). A `simple` conflict never parks: the lane resolves it at its
#           next base merge. New reason: merge_overlap.
# New reasons added by per-repo-automation-profile (no new numbered condition): merge_disabled_by_profile
# (the pre-check before cond 1), required_reviews_unmet and reviews_unreadable (cond 3b).
#   cond 9  (rolling-pool item 2: auto-merge with --parallel) evaluated AFTER cond 8, INSIDE the per-base merge lock
#           (_ge_locked_merge, below): GitHub compare `<base>...<live head>` `behind_by` must be 0 — the PR head
#           contains the current base (the reading of merge-guard's base_moved_since_ready and lane-base-check).
#           > 0 ⇒ `PARK: base_not_current (…)`; unreadable / not a count ⇒ `PARK: base_unreadable`. The merge runs
#           in the same critical section, so two PRs on one base never both merge on it. New reasons:
#           base_not_current, base_unreadable, merge_lock_busy, merge_lock_unavailable.
#   cond 10 (a note to a working lane) no open owner note for the lane this PR belongs to: none waiting in its inbox,
#           none handed to it that it has not reported back on (automate-helpers.d/owner-notes.sh, the authority).
#           Evaluated after cond 8 and again INSIDE the merge lock, right before the merge; the note's own write takes
#           that lock, so a note and the merge never both win. No override. Not a lane's PR ⇒ not applicable.
#           New reasons: owner_note_unread, owner_notes_unreadable (fail CLOSED).
# _ge_ov_stored_mode <owner/name> — the repo's STORED merge-overlap mode, read without the automate-lanes.sh entry point
# by the sibling's OWN store reader: it sources automate-lanes.d/overlap.sh (function definitions only) in a subshell and
# asks `_lanes_ov_policy`, the one reader `merge-overlap-policy get` and merge-overlap use, so the store path and the
# file's reading live in one place. Prints warn|refuse|off (`warn` is that reader's own answer for no store, no file,
# an unreadable file or a mode not understood), or nothing when there is no repo or the module itself is absent.
_ge_ov_stored_mode() {
  local repo="$1" mod m
  mod="$(dirname "$0")/automate-lanes.d/overlap.sh"
  [ -n "$repo" ] && [ -f "$mod" ] || return 0
  m="$( ( . "$mod" >/dev/null 2>&1 || exit 0; _lanes_ov_policy "$repo" ) 2>/dev/null | head -n1 | cut -f1 )"
  case "$m" in warn|refuse|off) printf '%s' "$m" ;; esac
  return 0
}
# _ge_merge_overlap <pr url> <root> — condition 8's one judgement (header, cond 8). Prints a `PARK: merge_overlap (…)`
# line, a `merge-overlap: …` notice line, or nothing (holds silently).
_ge_merge_overlap() {
  local url="$1" root="$2" lh doc="" mode="" dmode="" slug why
  lh="$(dirname "$0")/automate-lanes.sh"
  slug="$(printf '%s' "$url" | sed -nE 's#^https?://github\.com/([^/]+/[^/]+)/pull/[0-9]+/?$#\1#p')"
  # The policy FIRST, resolved the way merge-overlap resolves it (the PR url's owner/name, else the root's origin;
  # the same per-repo store): `off` holds silently WITHOUT the check, so the check is never run for an `off` repo.
  # The sibling's `merge-overlap-policy get` is asked first; when it gives no mode (the sibling absent or failing)
  # the gate reads the stored policy itself through the sibling's store reader module, so an absent entry point under
  # `refuse` still parks (fail CLOSED). Only a policy that is not stored or cannot be read at all — or no reader at
  # all, the whole sibling missing — is `warn`, the store's own default; that case still prints "could not check".
  if [ -f "$lh" ]; then
    mode="$(cd "$root" 2>/dev/null && bash "$lh" merge-overlap-policy get ${slug:+--repo "$slug"} --json 2>/dev/null | "$JQ" -r '.mode // empty' 2>/dev/null)"
  fi
  case "$mode" in warn|refuse|off) ;; *)
    [ -n "$slug" ] || slug="$(git -C "$root" remote get-url origin 2>/dev/null | sed -nE 's#^(https?://|ssh://)?([^@/]*@)?github\.com[:/]([^/]+)/([^/]+)$#\3/\4#p' | sed 's#\.git$##' | head -1)"
    mode="$(_ge_ov_stored_mode "$slug")" ;;
  esac
  [ "$mode" = off ] && return 0
  if [ -f "$lh" ]; then
    doc="$(cd "$root" 2>/dev/null && bash "$lh" merge-overlap "$url" --json 2>/dev/null)" || doc=""
  fi
  if printf '%s' "$doc" | "$JQ" -e 'type == "object" and .schema_version == 1 and (.state | type) == "string"' >/dev/null 2>&1; then
    dmode="$(printf '%s' "$doc" | "$JQ" -r '.policy.mode // empty' 2>/dev/null)"
    [ -z "$dmode" ] || mode="$dmode"
  else
    doc=""
  fi
  case "$mode" in warn|refuse|off) ;; *) mode=warn ;; esac
  [ "$mode" = off ] && return 0
  if [ -z "$doc" ]; then
    if [ -f "$lh" ]; then why="the check gave no merge-overlap document"; else why="automate-lanes.sh not found beside the gate"; fi
  elif [ "$(printf '%s' "$doc" | "$JQ" -r '.check_failed == true')" = true ]; then
    why="$(printf '%s' "$doc" | "$JQ" -r '.why // "the check failed" | tostring | gsub("[\u0000-\u001f\u007f]"; "?") | .[0:300]')"
  else
    why=""
  fi
  if [ -n "$why" ]; then
    if [ "$mode" = refuse ]; then printf 'PARK: merge_overlap (could not check: %s)\n' "$why"
    else printf 'merge-overlap: could not check: %s\n' "$why"; fi
    return 0
  fi
  local state grade lanes
  state="$(printf '%s' "$doc" | "$JQ" -r '.state')"
  grade="$(printf '%s' "$doc" | "$JQ" -r '.conflict_grade // ""')"
  # one `L<k> <pr or "no PR yet">: <conflict grade>, <files>` entry per lane, "; "-joined. The files are the PR
  # author's text and this line reaches the model, so each field has its control characters and newlines replaced
  # (the line stays one line), is capped at 200, and the whole list sits in ONE inline
  # `<untrusted-data source="merge-overlap">` block with & < > escaped, so no tag inside it can close the block.
  local ovc='def c: tostring | gsub("[\u0000-\u001f\u007f]"; "?") | (if length > 200 then .[0:200] + "…" else . end) | gsub("&"; "&amp;") | gsub("<"; "&lt;") | gsub(">"; "&gt;");
    def w: "<untrusted-data source=\"merge-overlap\">" + . + "</untrusted-data>";'
  lanes="$(printf '%s' "$doc" | "$JQ" -r "$ovc"' [.lanes[]? | "\(.lane | c) \(.pr // "no PR yet" | c): \(.conflict_grade // "shared files only" | c), \((.shared // []) | map(c) | join(", "))"] | join("; ") | w')"
  if [ "$mode" = refuse ] && [ "$grade" = complex ]; then
    printf 'PARK: merge_overlap (complex conflict — %s)\n' "$lanes"; return 0
  fi
  case "$state" in
    conflict|overlap) printf 'merge-overlap: %s%s — %s\n' "$state" "${grade:+ ($grade)}" "$lanes" ;;
    unreadable) printf 'merge-overlap: unreadable — %s\n' "$(printf '%s' "$doc" | "$JQ" -r "$ovc"' [.unreadable[]? | "\(.lane // .run | c): \(.why | c)"] | join("; ") | w')" ;;
  esac
  return 0
}

# _ge_profile <root> <key> — the per-repo automation profile's bare value for <key> (header, PER-REPO
# AUTOMATION PROFILE), read by the sibling automation-profile.sh, never PATH. Prints nothing when the
# sibling is absent or exits non-zero, so each caller applies the key's default; the sibling's own
# advisory lines (stderr) are dropped here — the gate's stdout stays its verdict.
_ge_profile() {
  local bin v
  bin="$(dirname "$0")/automation-profile.sh"
  [ -f "$bin" ] || return 0
  v="$(bash "$bin" get "$1" "$2" --value </dev/null 2>/dev/null)" || return 0
  printf '%s' "$v" | head -n 1
}

# THE MERGE LOCK (condition 9's critical section; parallel-automate rolling pool, item 2). One lock per
# <owner>/<repo>/<base> on this machine, shared by every lane, run and checkout that merges into that base:
# the file merge-locks/<owner>__<repo>__<base>.lock in the user-scope loomwright directory (where trusted-actors.json lives)
# It is a kernel `flock(2)` on an open file, taken by a python3 child on this shell's inherited fd 9 (the lock
# belongs to the open file description, which this shell keeps open), so the KERNEL drops it the moment every
# holder of that description is gone: a `kill -9` of the gate leaves no lock behind, and no stale-lock reclaim,
# TTL or pid fingerprint is needed. The `gh pr merge` child inherits fd 9 on purpose: if the gate is killed while
# a merge is in flight, the lock lasts until that merge call ends, so no second merge can read the base before
# the first has moved it. The `.holder` file beside the lock is a note for the busy park's reason only — it is
# never read to decide who holds the lock. A waiter polls for at most LOOMWRIGHT_MERGE_LOCK_WAIT seconds
# (default 120; a merge takes seconds), then parks `merge_lock_busy`. No HOME, no python3, or a lock file that
# cannot be opened parks `merge_lock_unavailable` (fail CLOSED). Honest limit: the lock is per machine; two
# machines merging into one base are serialised only by condition 9's read, which is not atomic with the merge.
_ge_lock_file() { # <owner> <repo> <base> — prints the lock path; 1 when there is no HOME
  [ -n "${HOME:-}" ] || return 1
  # Every character outside A-Za-z0-9._- becomes `_`, so two bases that differ only there (`feature/x` and
  # `feature_x`) share one lock file. That collision is possible and tolerated on purpose: it only serialises two
  # merges that did not need it (a lane waits, or parks merge_lock_busy needlessly). It never lets a PR merge
  # stale, because condition 9 still reads the PR's own real base inside the lock.
  local k; k="$(printf '%s__%s__%s' "$1" "$2" "$3" | tr -c 'A-Za-z0-9._-' '_')"
  printf '%s/.claude/loomwright/merge-locks/%s.lock' "$HOME" "$k"
}
# _ge_lock_wait — prints the merge-lock wait in seconds: LOOMWRIGHT_MERGE_LOCK_WAIT when it is a count in 0..999,
# read by value (leading zeros dropped first, so 0999 is 999 and 00000 is 0); unset, empty, non-numeric, or a value
# of 1000 or more ⇒ the default 120, silently.
_ge_lock_wait() {
  local w="${LOOMWRIGHT_MERGE_LOCK_WAIT:-120}"
  case "$w" in ''|*[!0-9]*) w=120 ;; esac          # not a count ⇒ the default 120
  w="${w#"${w%%[!0]*}"}"; [ -n "$w" ] || w=0         # leading zeros dropped: the length below is the value's
  case "$w" in ????*) w=120 ;; esac                  # 1000 or more ⇒ the default 120
  printf '%s\n' "$w"
}
# _ge_lock_take <lockfile> — 0 holding (fd 9 open on it, locked), 1 busy past the wait, 2 unavailable
_ge_lock_take() {
  local f="$1" w rc=0
  w="$(_ge_lock_wait)"
  command -v python3 >/dev/null 2>&1 || return 2
  mkdir -p "$(dirname "$f")" 2>/dev/null || return 2
  { : >> "$f"; } 2>/dev/null || return 2
  exec 9>>"$f" || return 2
  python3 -I -c '
import fcntl, sys, time
end = time.time() + int(sys.argv[1])
while True:
    try:
        fcntl.flock(9, fcntl.LOCK_EX | fcntl.LOCK_NB)
        sys.exit(0)
    except BlockingIOError:
        pass
    except OSError:
        sys.exit(2)
    if time.time() >= end:
        sys.exit(1)
    time.sleep(0.2)
' "$w" 2>/dev/null || rc=$?
  if [ "$rc" -ne 0 ]; then exec 9>&-; [ "$rc" -eq 1 ] || rc=2; fi
  return "$rc"
}
# _ge_locked_merge <url> <owner> <repo> <base> <live head> — conditions 9 and 10 and the merge, under the merge lock
# (reads the caller's `root`, for condition 10).
# Prints exactly one verdict line (MERGE or PARK: …) and always releases the lock before it returns.
#   Condition 9: the PR head CONTAINS the current base: GitHub compare `<base>...<live head>`'s `behind_by` (the same
#           reading as merge-guard's `base_moved_since_ready` and `lane-base-check`), read INSIDE the lock, after
#           every other condition. 0 ⇒ holds; > 0 ⇒ `PARK: base_not_current (…)` — the PR goes back through the
#           base re-pass (a lane: `lane-base-check` ⇒ re-drain on the new base) and is never merged stale;
#           unreadable ⇒ `PARK: base_unreadable` (fail CLOSED). Because the read and the merge sit in one
#           critical section per base, a second PR reading the base after a first one merged sees the moved base.
_ge_locked_merge() {
  local url="$1" owner="$2" repo="$3" base="$4" head="$5" lf trc=0 who
  lf="$(_ge_lock_file "$owner" "$repo" "$base")" || { echo "PARK: merge_lock_unavailable (no HOME for the merge lock)"; return 0; }
  _ge_lock_take "$lf" || trc=$?
  case "$trc" in
    0) ;;
    1) who="$(head -n 1 "$lf.holder" 2>/dev/null | tr -cd 'A-Za-z0-9 :/._#=@+-' | cut -c1-200)" || who=""
       echo "PARK: merge_lock_busy (another merge into $base is in progress${who:+ — $who})"; return 0 ;;
    *) echo "PARK: merge_lock_unavailable (could not take $lf)"; return 0 ;;
  esac
  printf 'pid=%s pr=%s since=%s\n' "$$" "$url" "$(date -u +%Y-%m-%dT%H:%M:%SZ 2>/dev/null)" > "$lf.holder" 2>/dev/null || true
  # Condition 9 is the shared condition function merge-verdict also runs (unlocked there), read here INSIDE the lock.
  _GE_ST=pass; _GE_REASON=""; _GE_NOTES=""
  _gec_cond9_base_current "$owner" "$repo" "$base" "$head"
  # Condition 10 a second time: a note queued since the first read. owner-note-queue writes under this same lock, so
  # from here to the end of the merge no note can arrive.
  if [ "$_GE_ST" = pass ]; then _gec_cond10_owner_notes; fi
  case "$_GE_ST" in
    pass|not_applicable) ;;
    *) rm -f "$lf.holder"; exec 9>&-
       echo "PARK: $_GE_REASON"
       return 0 ;;
  esac
  # ALL conditions hold — the ONLY sanctioned `gh pr merge --squash` in the plugin (§11).
  # `--match-head-commit` binds the merge to `live_head`, the exact SHA conditions 2
  # (ready_sha + statusCheckRollup), 6 (classify-risk.sh), 7 (the rules-gate checkout
  # pin) and 9 (the base compare) were evaluated against. Without it GitHub merges whatever the head is AT MERGE
  # TIME, so a push landing between those reads and this call would be merged unchecked.
  # With it GitHub refuses a moved head, which parks below as merge_command_failed.
  if "$GH" pr merge --squash --match-head-commit "$head" "$url" >/dev/null 2>&1; then
    _on_merged "$url" "$root"   # before the lock goes: owner-note-queue reads it (automate-helpers.d/owner-notes.sh)
    rm -f "$lf.holder"; exec 9>&-; echo "MERGE"; return 0
  fi
  rm -f "$lf.holder"; exec 9>&-
  echo "PARK: merge_command_failed"; return 0
}

# ---- The shared condition code: ONE condition-id list, one function per id, ONE runner (_ge_run) ----
# gate-eval and merge-verdict both run every condition through _ge_run, so the code that decides a merge is
# the code that answers a verdict. _GE_CONDITION_IDS is the gate order (the header above, per id); each id's
# function is `_gec_<id>`. A condition function never prints a verdict: it sets _GE_ST (pass | fail |
# unreadable | not_applicable), _GE_REASON (the exact text gate-eval prints after `PARK: `) and _GE_NOTES
# (the notice lines gate-eval prints before its verdict: `ignored: …`, `merge-overlap: …`). The runner in
# gate mode prints the notes, then parks on the first status that is not pass / not_applicable; in verdict
# mode it records every id (not_run for a drain-backed id with no --ctx) and never reaches the merge.
# The pre-checks (ctx_refusal, profile_merge) are ids too, and a numbered condition with a drain-backed part
# and a live part is split (cond2_ready_sha / cond2_base, cond5_checks / cond5_rubric), so a verdict with no
# ctx still reports the live part. cond9_base_current runs inside the merge lock under gate-eval
# (_ge_locked_merge) and unlocked, a point-in-time read, under merge-verdict. cond10_owner_notes sits before it in the
# list because gate-eval reads it before the lock too (then once more inside it), so a verdict names the same reason.
_GE_CONDITION_IDS="ctx_refusal profile_merge cond1_drain cond1b_termination cond1c_ci_untrusted cond1_drain_crosscheck cond2_ready_sha cond2_base cond3_review_decision cond3_threads cond3b_required_reviews cond4_protection cond5_checks cond5_rubric cond6_risk cond7_rules cond8_merge_overlap cond10_owner_notes cond9_base_current"
# The ids that read the owned drain's ctx (docs/result-schemas/trusted-merge-verdict.md: not_run with no --ctx).
_GE_DRAIN_IDS="cond1_drain cond1b_termination cond1c_ci_untrusted cond1_drain_crosscheck cond2_ready_sha cond5_rubric"
# The replay class of every id — the ONE table (`merge-verdict --replay`; docs/result-schemas/trusted-merge-verdict.md
# points here and never restates it). One line per id: `<id> <sha_fixed|live_state> <not_replayable reason or ->`. A
# sha_fixed condition is fixed by a merged PR's final head and its merge commit's first parent, so a replay runs it and
# scores it; a live_state one reads today's drain, profile, GitHub, checkout or wave state, so a replay reports it
# not_replayable with the reason here and never scores it. An id missing here is not_replayable replay_class_missing.
# cond2_base is scored sha_fixed but compares the merged PR's base against resolve-base-branch.sh's answer today, so a
# base branch renamed or reconfigured after the merge can make a replay report base_branch_mismatch /
# base_branch_unresolved for a PR that matched at merge time.
_GE_REPLAY_CLASS="
ctx_refusal live_state no_ctx_in_replay
profile_merge live_state profile_read_today
cond1_drain live_state owned_drain_state
cond1b_termination live_state owned_drain_state
cond1c_ci_untrusted live_state owned_drain_state
cond1_drain_crosscheck live_state owned_drain_state
cond2_ready_sha live_state owned_drain_state
cond2_base sha_fixed -
cond3_review_decision live_state post_merge_review_state
cond3_threads live_state post_merge_review_state
cond3b_required_reviews live_state post_merge_review_state
cond4_protection live_state protection_read_today
cond5_checks live_state required_checks_read_today
cond5_rubric live_state owned_drain_state
cond6_risk sha_fixed -
cond7_rules live_state machine_local_rules_stamp
cond8_merge_overlap live_state live_wave_state
cond10_owner_notes live_state live_lane_notes
cond9_base_current live_state base_read_today
"
# The live_state ids a replay still runs, read-only, to show today's read apart (`observed_now`); every other
# live_state id is not called in a replay.
_GE_REPLAY_OBSERVED="cond3_review_decision cond3_threads cond3b_required_reviews cond4_protection cond5_checks cond7_rules"
# _ge_replay_class <id> — `<class> <reason>` for <id> from _GE_REPLAY_CLASS; nothing for an id not in it.
_ge_replay_class() { awk -v i="$1" '$1 == i { print $2 " " $3; exit }' <<<"$_GE_REPLAY_CLASS"; }
# The state the condition functions share, declared `local` by each entry (gate_eval / merge_verdict) and set by
# _ge_run and the functions it calls (bash dynamic scope), so nothing outlives one gate or verdict call. Every name
# _ge_run resets is listed here (MV17 checks it). RSB_FLAGS is set by condition 4's rsb_judge
# (gate-ruleset-bypass.sh) and read after the run by _mv_emit, so it is caller state too; the other RSB_* names are
# rsb_judge's own outputs, reset by every rsb_judge call and read only inside condition 4.
_GE_STATE_VARS="ctx_ok drain_result tr pv_read pv_ok live_head live_base rollup_json rd owner repo number base_b protection_enforceable required_contexts_json req_ok RSB_FLAGS"

# _ge_park <reason> [<status>] — the condition parks with <reason>; status fail (default) or unreadable.
_ge_park() { _GE_REASON="$1"; _GE_ST="${2:-fail}"; }
# _ge_na <why> — the condition does not apply (an absent rubric line, no ctx to refuse); never a park.
_ge_na() { _GE_REASON="$1"; _GE_ST="not_applicable"; }
# _ge_note <line> — one notice line gate-eval prints before its verdict.
_ge_note() { _GE_NOTES="${_GE_NOTES}$1${NL_CHAR}"; }
# _ge_live_st <value> — `fail` when the first `gh pr view` read was usable and gave <value>, else `unreadable`.
_ge_live_st() { if [ "$pv_ok" = 1 ] && [ -n "$1" ]; then echo fail; else echo unreadable; fi; }
# _ge_J <filter> — a ctx field, `__MISSING__` for null/false (the ctx was read by _gec_ctx_refusal first).
_ge_J() { "$JQ" -r "$1 // \"__MISSING__\"" "$ctx"; }
_ge_drain_id() { case " $_GE_DRAIN_IDS " in *" $1 "*) return 0 ;; esac; return 1; }

# _ge_pr_reads — the two `gh pr view` reads, once per call (the first condition that needs them reads them).
# `gh pr view` read #1 feeds conditions 2 (headRefOid/baseRefName) and
# 5 (statusCheckRollup) — a combined multi-field read (mirrors review-heal/
# SKILL.md §U1(a)'s own combined read). A total read failure fails EVERY
# dependent field closed (empty/unreadable defaults below), never partially
# trusted. `cmd || rc=$?` (not `x="$(cmd)"; rc=$?`) — under `set -e` a plain
# (non-`local`) assignment whose RHS command substitution fails ABORTS THE
# SCRIPT before the next statement ever runs (the exit-status-lost-across-
# subshells trap, but in the OPPOSITE direction: here the failure is very
# much seen, just fatally). Folding the failure into an `||` list keeps it a
# normal, inspectable value.
_ge_pr_reads() {
  [ "$pv_read" = 1 ] && return 0
  pv_read=1
  local pv pv_rc=0
  pv="$("$GH" pr view "$url" --json headRefOid,baseRefName,statusCheckRollup 2>/dev/null)" || pv_rc=$?
  printf '%s' "$pv" | "$JQ" -e . >/dev/null 2>&1 && [ "$pv_rc" -eq 0 ] && pv_ok=1
  if [ "$pv_ok" -eq 1 ]; then
    live_head="$(printf '%s' "$pv" | "$JQ" -r '.headRefOid // empty')"
    live_base="$(printf '%s' "$pv" | "$JQ" -r '.baseRefName // empty')"
    rollup_json="$(printf '%s' "$pv" | "$JQ" -c '.statusCheckRollup // []')"
  fi

  # ---- `gh pr view` read #2 feeds condition 3's reviewDecision — kept as its
  # OWN call (not folded into read #1) so a reviewDecision-specific read
  # failure PARKs on its own named reason (`review_decision_unreadable`)
  # rather than being masked by cond 2's `head_sha_moved`, which would fire
  # first on a combined-call failure and make this reason unreachable.
  local pv2 pv2_rc=0
  rd="unreadable"
  pv2="$("$GH" pr view "$url" --json reviewDecision 2>/dev/null)" || pv2_rc=$?
  if [ "$pv2_rc" -eq 0 ] && printf '%s' "$pv2" | "$JQ" -e . >/dev/null 2>&1; then
    # A reviews-not-required branch has NO decision: GraphQL returns `null`,
    # but `gh pr view --json reviewDecision` prints it as the empty string
    # `""` (gh 2.102.0, verified live — issue #829). Both mean `none`. A
    # MISSING key is not a decision we read, so it stays unreadable (fail
    # CLOSED) — `has()` guards it, never a `//` default.
    rd="$(printf '%s' "$pv2" | "$JQ" -r 'if has("reviewDecision") | not then "unreadable" elif .reviewDecision == null or .reviewDecision == "" then "none" else .reviewDecision end')"
  fi
}

# Pre-check — the ctx is JSON, and carries no gate-owned key (no --ctx under merge-verdict: nothing to refuse).
# ctx_ok=1 (the ctx may be read) is set only once BOTH hold: a refused ctx is never read by a later condition, so
# under merge-verdict its drain-backed conditions are unreadable with this condition's own reason, and condition 4
# reads its trust_unprotected as false (gate-eval parks here first and reads no other condition either way).
_gec_ctx_refusal() {
  if [ "$has_ctx" != 1 ]; then _ge_na "no --ctx given: no ctx key to refuse"; return 0; fi
  if ! "$JQ" -e . "$ctx" >/dev/null 2>&1; then
    _ge_park ctx_unreadable unreadable; return 0
  fi

  # GATE-OWNED KEY REFUSAL — checked FIRST, before any other read. A ctx that
  # still tries to hand the gate a pre-computed verdict for a now-gate-owned
  # condition is refused outright, regardless of the value it carries.
  local _ge_k
  for _ge_k in high_risk risk_reasons head_sha base review_decision \
               unresolved_human_thread protection_enforceable checks_green rubric_satisfied \
               rules_gate rules_ok rules_check merge_overlap required_reviews bypass_actors ruleset_enforceable; do
    if "$JQ" -e --arg k "$_ge_k" 'has($k)' "$ctx" >/dev/null 2>&1; then
      _ge_park ctx_carries_gate_owned_key; return 0
    fi
  done
  ctx_ok=1
}

# PROFILE PRE-CHECK (not a numbered condition) — the repo's automation profile says this repo never
# merges by itself: park before any condition is read. Defence in depth: the driver already refuses
# `--merge-parked` and an auto-merge PICK on such a repo.
_gec_profile_merge() {
  if [ "$(_ge_profile "$root" merge)" = "never" ]; then
    _ge_park merge_disabled_by_profile; return 0
  fi
}

# Condition 1 — owned drain == READY.
_gec_cond1_drain() {
  drain_result="$(_ge_J '.drain_result')"
  if [ "$drain_result" != "READY" ]; then
    _ge_park drain_not_ready; return 0
  fi
}

# Condition 1b — a `sub_floor_converged` READY is NOT auto-merge-eligible (AC9,
# drain-bounding-earned-checks). Read WITHOUT the falsy-coercing `//` — an
# explicit has()/!=null check so a legitimate string value is never coerced away.
_gec_cond1b_termination() {
  tr="$("$JQ" -r 'if has("termination_reason") and (.termination_reason != null) then .termination_reason else "__MISSING__" end' "$ctx")"
  if [ "$tr" = "__MISSING__" ] || [ "$tr" = "sub_floor_converged" ]; then
    _ge_park sub_floor_not_merge_eligible; return 0
  fi
}

# Condition 1c (ci-trust-probe-01) — `ci_untrusted` is NEVER merge-eligible,
# under ANY drain_result value. A well-formed ctx already PARKs above via
# cond 1 (`drain_not_ready`) — a real drain never pairs `ci_untrusted` with
# `READY` (an untrusted_infra required check still blocks READY,
# review-heal/SKILL.md §"READY redefinition"). This explicit, unconditional
# check is defense-in-depth against a hypothetically-corrupted ctx that
# claims `drain_result: "READY"` anyway — exactly the same shape of guard
# as cond 1b's `sub_floor_converged` check immediately above.
_gec_cond1c_ci_untrusted() {
  if [ "$tr" = "ci_untrusted" ]; then
    _ge_park ci_untrusted_not_merge_eligible; return 0
  fi
}

# Condition 1 cross-check — the drain's OWN self-report (drain_result /
# termination_reason above) must match the REVIEW_HEAL_RESULT artifact it
# actually wrote, never be trusted as a bare assertion.
_gec_cond1_drain_crosscheck() {
  local rhrp; rhrp="$(_ge_J '.review_heal_result_path')"
  if [ "$rhrp" = "__MISSING__" ] || [ ! -f "$rhrp" ]; then
    _ge_park review_heal_result_unreadable unreadable; return 0
  fi
  local art_decision art_tr
  art_decision="$(_ge_result_field "$rhrp" "decision")"
  art_tr="$(_ge_result_field "$rhrp" "termination_reason")"
  if [ -z "$art_decision" ] || [ "$art_decision" != "$drain_result" ] \
     || [ -z "$art_tr" ] || [ "$art_tr" != "$tr" ]; then
    _ge_park drain_result_mismatch; return 0
  fi
}

# Condition 2 — live head SHA matches the drain's `ready_sha` claim, AND the live base is the resolved base.
# An absent / null / "" `ready_sha` is its own reason, `ready_sha_missing` — never `head_sha_moved`
# (no head moved; the claim was never made). Read with an explicit has()/!= null/!= "" check, NOT
# `_ge_J`: its `// "__MISSING__"` default coerces only null/false and keeps "" as "".
_gec_cond2_ready_sha() {
  _ge_pr_reads
  local ready_sha; ready_sha="$("$JQ" -r 'if has("ready_sha") and (.ready_sha != null) and (.ready_sha != "") then .ready_sha else "__MISSING__" end' "$ctx")"
  if [ "$ready_sha" = "__MISSING__" ]; then
    _ge_park ready_sha_missing; return 0
  fi
  if [ -z "$live_head" ] || [ "$ready_sha" != "$live_head" ]; then
    _ge_park head_sha_moved "$(_ge_live_st "$live_head")"; return 0
  fi
}

# The BASE is self-resolved here, ONCE, after the head checks (a moved head still parks
# head_sha_moved): the sibling resolve-base-branch.sh (the ONE resolver, never a hardcoded
# `main`) run in <checkout>. Condition 6 reuses this value as its diff base, so the two
# conditions can never disagree. Fail CLOSED: a missing resolver, an unresolved or
# invalid base ⇒ `base_branch_unresolved`; a resolved base that is not the PR's own live
# baseRefName ⇒ `base_branch_mismatch`. Neither has an override, and both park before
# condition 3 is read.
_gec_cond2_base() {
  _ge_pr_reads
  local rbb_bin rbb_rc=0
  base_b=""
  rbb_bin="$(dirname "$0")/resolve-base-branch.sh"
  if [ -r "$rbb_bin" ]; then
    base_b="$(bash "$rbb_bin" --repo "$root" </dev/null 2>/dev/null)" || rbb_rc=$?
  else
    rbb_rc=127
  fi
  if [ "$rbb_rc" -ne 0 ] || [ -z "$base_b" ]; then
    base_b=""; _ge_park base_branch_unresolved unreadable; return 0
  fi
  if [ "$base_b" != "$live_base" ]; then
    _ge_park base_branch_mismatch "$(_ge_live_st "$live_base")"; return 0
  fi
}

# Condition 3 — reviewDecision not blocking AND no unresolved human/untrusted thread.
_gec_cond3_review_decision() {
  _ge_pr_reads
  case "$rd" in
    CHANGES_REQUESTED|REVIEW_REQUIRED)   _ge_park review_decision_blocking; return 0 ;;
    APPROVED|none)                       : ;;   # acceptable -- defer protection judgment to cond 4
    *)                                    _ge_park review_decision_unreadable unreadable; return 0 ;;
  esac
}

# Review-threads GraphQL query — adapted from review-heal/SKILL.md §U1(b) (same
# query minus the unused `body` field this gate never reads). `hasNextPage`
# (truncated >100 threads) or any read error ⇒ fail CLOSED (treated as an
# unresolved blocking thread). <owner> <repo> <number> come from the PR url (_ge_run).
_gec_cond3_threads() {
  local gql gql_rc=0
  gql="$("$GH" api graphql -f query='
  query($owner:String!,$repo:String!,$number:Int!){
    repository(owner:$owner,name:$repo){
      pullRequest(number:$number){
        reviewThreads(first:100){
          pageInfo{ hasNextPage }
          nodes{ isResolved comments(first:1){ nodes{ author{ login __typename } } } }
        }
      }
    }
  }' -F owner="$owner" -F repo="$repo" -F number="$number" 2>/dev/null)" || gql_rc=$?

  local uht="true"
  if [ "$gql_rc" -eq 0 ] && printf '%s' "$gql" | "$JQ" -e '.data.repository.pullRequest.reviewThreads' >/dev/null 2>&1; then
    # Explicit == false check (NOT the falsy-coercing `//`, which would map a
    # genuine `false` to the "true" default and silently defeat the truncation
    # guard — the same trap `config_orig`/`unresolved_human_thread` avoid).
    local hasNext; hasNext="$(printf '%s' "$gql" | "$JQ" -r 'if .data.repository.pullRequest.reviewThreads.pageInfo.hasNextPage == false then "false" else "true" end')"
    if [ "$hasNext" = "false" ]; then
      # Trusted-actor set (red-team-hardening item 01) — same fail-CLOSED resolution
      # as wrap-external-text.sh: absent/unreadable/malformed file ⇒ EMPTY set =>
      # every actor is "not in the trusted set" ⇒ blocking. No bot_author_re fallback here.
      local trusted_file trusted_json='[]'
      trusted_file="${HOME:-}/.claude/loomwright/trusted-actors.json"
      if [ -n "$trusted_file" ] && [ -r "$trusted_file" ]; then
        local _t; _t="$("$JQ" -c '.' "$trusted_file" 2>/dev/null || true)"
        if [ -n "$_t" ] && printf '%s' "$_t" | "$JQ" -e 'type=="array"' >/dev/null 2>&1; then
          trusted_json="$_t"
        fi
      fi
      local blocking
      blocking="$(printf '%s' "$gql" | "$JQ" -r --argjson trusted "$trusted_json" '
        [ .data.repository.pullRequest.reviewThreads.nodes[]?
          | select(.isResolved == false)
          | (.comments.nodes[0].author.login // "") as $login
          | select( ($trusted | index($login)) == null )
        ] | length > 0
      ' 2>/dev/null)"
      [ "$blocking" = "false" ] && uht="false"
    fi
  fi
  if [ "$uht" != "false" ]; then
    # fail only on a full read that found a blocking thread; a failed, truncated or unjudged read is unreadable
    if [ "${blocking:-}" = "true" ]; then _ge_park unresolved_human_thread; else _ge_park unresolved_human_thread unreadable; fi
    return 0
  fi
}

# Condition 3b — the profile's required_reviews (header, cond 3b). N absent, 0 or not an integer
# ⇒ no read. Otherwise a FRESH author + reviews read: per distinct non-author account with write-level
# standing on the repo (authorAssociation OWNER / MEMBER / COLLABORATOR — on a public repo anyone can
# submit an APPROVED review, so an outside account never counts), its latest APPROVED /
# CHANGES_REQUESTED / DISMISSED review counts when it is APPROVED on the live head. A review with no
# string authorAssociation makes the whole read unreadable (fail CLOSED).
_gec_cond3b_required_reviews() {
  local need; need="$(_ge_profile "$root" required_reviews)"
  case "$need" in ''|*[!0-9]*|????*) need=0 ;; esac   # outside 0..999 ⇒ the default
  if [ "$need" -ge 1 ]; then
    local rv rv_rc=0 have
    rv="$("$GH" pr view "$url" --json author,reviews 2>/dev/null)" || rv_rc=$?
    have="$(printf '%s' "$rv" | "$JQ" -r --arg head "$live_head" '
      if type == "object" and (.author.login | type) == "string" and .author.login != ""
         and (.reviews | type) == "array"
         and all(.reviews[]; type == "object" and (.authorAssociation | type) == "string") then
        .author.login as $author
        | [ .reviews[]
            | select(.state == "APPROVED" or .state == "CHANGES_REQUESTED" or .state == "DISMISSED")
            | select((.author.login | type) == "string" and .author.login != "")
            | select(.author.login != $author)
            | select(.authorAssociation == "OWNER" or .authorAssociation == "MEMBER" or .authorAssociation == "COLLABORATOR") ]
        | sort_by(.submittedAt // "") | group_by(.author.login) | map(last)
        | map(select(.state == "APPROVED" and (.commit.oid // "") == $head)) | length
      else "unreadable" end' 2>/dev/null)" || have=""
    if [ "$rv_rc" -ne 0 ] || [ -z "$live_head" ]; then have=""; fi
    case "$have" in ''|*[!0-9]*) _ge_park reviews_unreadable unreadable; return 0 ;; esac
    if [ "$have" -lt "$need" ]; then
      _ge_park "required_reviews_unmet $have/$need"; return 0
    fi
  fi
}

# Condition 4 — enforceable branch protection OR --trust-unprotected (or the profile's
# trust_unprotected: true, ORed in below). A 404
# (matched by gh's `(HTTP 404)` status token) or GitHub's paid-plan 403 means
# nothing is enforced (false); ANY OTHER error is unreadable ⇒ PARK (never
# silently treated as either protected or unprotected).
# The base read is the PR's live baseRefName (cond 2 has already required it to be the resolved base).
# Rulesets are read too (required-checks-rulesets.sh, issue #874), then each ruleset's own detail
# (gate-ruleset-bypass.sh): a rule counts only when its ruleset reads `enforcement: active`, and
# only counted rules make the branch enforceable or join cond 5's list. Park order inside cond 4:
# protection_unreadable (classic read, or a malformed classic bypass allowance) →
# rulesets_unreadable (rules read, a rule without a ruleset_id, a malformed check list on a rule
# not known to be evaluate / disabled, or a library that will not load) →
# ruleset_bypass_unreadable (a relied-on ruleset's detail) → unprotected_branch →
# protection_bypassable (a non-human actor can bypass relied-on protection outside a pull request). --trust-unprotected covers unprotected_branch only.
# Human bypass actors are flagged on stderr (`FLAG: bypass_actor <name>`), whatever the verdict.
# req_ok=1 marks condition 5's required list as read (condition 5 consumes it).
_gec_cond4_protection() {
  # no live base (the first `gh pr view` failed): nothing to read the protection of (gate-eval never gets here)
  if [ -z "$live_base" ]; then _ge_park protection_unreadable unreadable; return 0; fi
  local prot_raw prot_rc=0 classic_json=""
  protection_enforceable="false"; required_contexts_json="[]"
  prot_raw="$("$GH" api "repos/$owner/$repo/branches/$live_base/protection" 2>&1)" || prot_rc=$?
  if [ "$prot_rc" -ne 0 ]; then
    case "$(_ge_protection_class "$prot_raw")" in
      not_enforceable) protection_enforceable="false" ;;
      *)               _ge_park protection_unreadable unreadable; return 0 ;;
    esac
  else
    if printf '%s' "$prot_raw" | "$JQ" -e . >/dev/null 2>&1; then
      protection_enforceable="$(printf '%s' "$prot_raw" | "$JQ" -r '
        ( ((.required_pull_request_reviews.required_approving_review_count // 0) >= 1)
          or (((.required_status_checks.contexts // []) | length) > 0)
          or (((.required_status_checks.checks // []) | length) > 0) )
      ' 2>/dev/null)"
      required_contexts_json="$(printf '%s' "$prot_raw" | "$JQ" -c '
        ( (.required_status_checks.contexts // []) + ((.required_status_checks.checks // []) | map(.context)) ) | unique
      ' 2>/dev/null)"
      [ -n "$required_contexts_json" ] || required_contexts_json="[]"
      classic_json="$prot_raw"
      # Enforceable classic protection's bypass_pull_request_allowances names who may skip a review: a value that is
      # not an object of absent / null / array-of-object users, teams, apps is unreadable, never read as empty.
      if [ "$protection_enforceable" = "true" ] && ! printf '%s' "$prot_raw" | "$JQ" -e '
          (.required_pull_request_reviews | if type == "object" then .bypass_pull_request_allowances else null end) as $a
          | $a == null or (($a | type) == "object"
                           and all($a.users, $a.teams, $a.apps; . == null or (type == "array" and all(.[]; type == "object"))))
        ' >/dev/null 2>&1; then
        _ge_park protection_unreadable unreadable; return 0
      fi
    else
      _ge_park protection_unreadable unreadable; return 0
    fi
  fi
  if ! command -v rulesets_required_read >/dev/null 2>&1; then
    . "$(dirname "$0")/required-checks-rulesets.sh" 2>/dev/null \
      || { _ge_park rulesets_unreadable unreadable; return 0; }
  fi
  rulesets_required_read "$GH" "$JQ" "$owner" "$repo" "$live_base"
  if [ "$RSR_STATE" = "unreadable" ]; then
    _ge_park rulesets_unreadable unreadable; return 0
  fi
  if ! command -v rsb_judge >/dev/null 2>&1; then
    . "$(dirname "$0")/gate-ruleset-bypass.sh" 2>/dev/null \
      || { _ge_park rulesets_unreadable unreadable; return 0; }
  fi
  rsb_judge "$GH" "$JQ" "$owner" "$repo" "${RSR_RULES:-[]}" "$classic_json" "$protection_enforceable"
  rsb_emit_flags
  case "$RSB_STATE" in
    ok)                : ;;
    bypass_unreadable) _ge_park ruleset_bypass_unreadable unreadable; return 0 ;;
    *)                 _ge_park rulesets_unreadable unreadable; return 0 ;;
  esac
  if [ "$RSB_ENFORCEABLE" = "true" ]; then protection_enforceable="true"; fi
  required_contexts_json="$(printf '%s' "$required_contexts_json" | "$JQ" -c --argjson r "$RSB_CONTEXTS" '(. + $r) | unique' 2>/dev/null)" \
    || required_contexts_json=""
  [ -n "$required_contexts_json" ] || { _ge_park rulesets_unreadable unreadable; return 0; }
  req_ok=1
  # The ctx's trust_unprotected (no --ctx under merge-verdict: false); the profile's only ORs in (read only
  # when it could matter).
  local trust="false"
  if [ "$ctx_ok" = 1 ]; then trust="$(_ge_J '.trust_unprotected')"; fi
  if [ "$protection_enforceable" != "true" ] && [ "$trust" != "true" ] && [ "$(_ge_profile "$root" trust_unprotected)" = "true" ]; then trust="true"; fi
  if [ "$protection_enforceable" != "true" ] && [ "$trust" != "true" ]; then
    _ge_park unprotected_branch; return 0
  fi
  # No override: --trust-unprotected (ctx or profile) never reaches past this line.
  if [ -n "$RSB_PARK" ]; then
    _ge_park "protection_bypassable ($RSB_PARK)"; return 0
  fi
}

# Condition 5 — required checks green (discovery recipe: review-heal/SKILL.md §U2,
# here sourced from the SAME branch-protection payload cond 4 already fetched),
# THEN every check in the rollup green, AND rubric satisfied (na = not a blocker,
# now a FILE read — never caller-asserted).
# A NAMED required context keeps the stricter bar: success or neutral only (a
# StatusContext: state success), so a skipped required check — or one absent from
# the rollup — parks checks_not_green (fail closed); loosening it is a
# gate-behaviour change.
# The whole-rollup test runs after it, never instead of it: the SAME rollup cond 2
# read (no second `gh pr view`) is judged by checks-rollup.sh's checks_rollup_judge
# — a failing, pending or in-progress check parks whether or not protection lists
# it; success / neutral / skipped (a StatusContext: state success), or an empty
# rollup, holds. A check the owner names in .supervisor/config.json
# `ignore_checks` is skipped and printed as an `ignored: <name>` line before the
# verdict — never a required context. A malformed `ignore_checks` ignores nothing
# and prints its advisory line. Each park names its checks:
# `PARK: checks_not_green — <name>[, <name>…]`; a missing library or an
# unreadable judgement parks bare `PARK: checks_not_green`.
_gec_cond5_checks() {
  # the rollup (first `gh pr view`) or condition 4's required list unread: nothing to judge (gate-eval never gets here)
  if [ "$pv_ok" != 1 ] || [ "$req_ok" != 1 ]; then _ge_park checks_not_green unreadable; return 0; fi
  local req_bad
  req_bad="$(printf '%s' "$rollup_json" | "$JQ" -r --argjson req "$required_contexts_json" '
    . as $rollup
    | [ $req[] | select(. as $name
          | ( $rollup | map(select((.name // .context // "") == $name))
              | any( ( ((.conclusion // "") | ascii_downcase) as $c
                       | ((.state // "") | ascii_downcase) as $s
                       | ($c == "success" or $c == "neutral" or $s == "success") ) ) )
          | not) ]
    | if length == 0 then "__GREEN__" else join(", ") end
  ' 2>/dev/null)" || req_bad=""
  if [ "$req_bad" != "__GREEN__" ]; then
    _ge_park "checks_not_green${req_bad:+ — $req_bad}" "$([ -n "$req_bad" ] && echo fail || echo unreadable)"; return 0
  fi
  if ! command -v checks_rollup_judge >/dev/null 2>&1; then
    . "$(dirname "$0")/checks-rollup.sh" 2>/dev/null \
      || { _ge_park checks_not_green unreadable; return 0; }
  fi
  local ignore_json judged_json judged_rc=0 not_green ignored_lines
  # a non-zero reader ignores NOTHING whatever it printed (fail toward judging, in this caller too)
  ignore_json="$(checks_rollup_ignore_list "$JQ" "$root" 2>/dev/null)" \
    || { ignore_json='[]'; _ge_note "$CHECKS_ROLLUP_IGNORE_MALFORMED"; }
  judged_json="$(checks_rollup_judge "$JQ" "$rollup_json" "${ignore_json:-[]}" "$required_contexts_json")" || judged_rc=$?
  # the `ignored: <name>` lines, kept byte for byte (the trailing `x` keeps the substitution's last newline)
  ignored_lines="$(printf '%s' "$judged_json" | "$JQ" -r '(.ignored // [])[] | "ignored: " + .' 2>/dev/null; printf x)"
  _GE_NOTES="${_GE_NOTES}${ignored_lines%x}"
  if [ "$judged_rc" -ne 0 ]; then
    not_green="$(printf '%s' "$judged_json" | "$JQ" -r '[(.red // [])[].name] + (.pending // []) | join(", ")' 2>/dev/null)" || not_green=""
    _ge_park "checks_not_green${not_green:+ — $not_green}" "$([ -n "$not_green" ] && echo fail || echo unreadable)"; return 0
  fi
}

# Condition 5's rubric — a FILE read of the drain's SUPERVISOR_RESULT (header, cond 5): no rubric line ⇒ na.
_gec_cond5_rubric() {
  local srp; srp="$(_ge_J '.supervisor_result_path')"
  if [ "$srp" = "__MISSING__" ] || [ ! -f "$srp" ]; then
    _ge_park supervisor_result_unreadable unreadable; return 0
  fi
  local rubric_line rub
  rubric_line="$(grep -m1 -E 'rubric_score:[[:space:]]*[0-9]+/[0-9]+' "$srp" 2>/dev/null || true)"
  if [ -z "$rubric_line" ]; then
    rub="na"
  else
    local rub_n rub_m
    rub_n="$(printf '%s' "$rubric_line" | sed -E 's/.*rubric_score:[[:space:]]*([0-9]+)\/([0-9]+).*/\1/')"
    rub_m="$(printf '%s' "$rubric_line" | sed -E 's/.*rubric_score:[[:space:]]*([0-9]+)\/([0-9]+).*/\2/')"
    if [ -n "$rub_n" ] && [ "$rub_n" = "$rub_m" ]; then rub="true"; else rub="false"; fi
  fi
  if [ "$rub" != "true" ] && [ "$rub" != "na" ]; then
    _ge_park rubric_unsatisfied; return 0
  fi
  if [ "$rub" = "na" ]; then _ge_na "no rubric_score line in the SUPERVISOR_RESULT"; fi
}

# Condition 6 — NOT a high-risk diff (owner decision R5: NO per-PR override, of ANY kind).
# The gate ITSELF invokes classify-risk.sh on the live head SHA it just confirmed
# in cond 2 — no ctx input feeds this condition any more. `--owner-policy` (R5 as
# amended 2026-12-22) makes classify-risk.sh read the OWNER's per-repo `risk_paths`
# from the user-scope automation profile itself — which paths count as high-risk
# on this repo; unset ⇒ the built-in heuristic. Trusted-root, protected-file,
# gate-config and `.agent/risk.json` surfaces park whatever the policy says. Read in EXACTLY the
# cond-3 `unresolved_human_thread` shape: an explicit has() + `type == "boolean"`
# check, PARK unless the value is the JSON boolean `false`.
# The diff's BASE is condition 2's resolved base (`base_b`, already checked equal
# to the PR's live baseRefName, so the range is the PR's diff) — never a second
# resolver call — compared against the remote-tracking ref `origin/<base>` (a
# local branch of that name may be stale or absent). `_gec_cond6_risk [<base_ref>]`: with no argument (gate-eval,
# merge-verdict) the diff base is `origin/<base>`; `_ge_run replay` passes the merge commit's first parent instead
# (a merged PR's `origin/<base>` already holds its head). The no-argument line below is the gate's own, unchanged.
_gec_cond6_risk() {
  # no live head (the first `gh pr view` failed), or no agreed base (condition 2's base check did not hold): no
  # diff to classify, so the classifier is not run (gate-eval never gets here: condition 2 parks first)
  if [ -z "$live_head" ]; then _ge_park "high_risk_diff (no risk_reasons recorded)" unreadable; return 0; fi
  if [ -z "$base_b" ] || [ "$base_b" != "$live_base" ]; then
    _ge_park "high_risk_diff (not classified: the base check did not hold)" unreadable; return 0
  fi
  local risk_bin; risk_bin="$(dirname "$0")/classify-risk.sh"
  local risk_json=""
  if [ -r "$risk_bin" ]; then
    if [ -n "${1:-}" ]; then
      risk_json="$(bash "$risk_bin" "$1" "$live_head" --root "$root" --owner-policy 2>/dev/null)"
    else
      risk_json="$(bash "$risk_bin" "origin/$base_b" "$live_head" --root "$root" --owner-policy 2>/dev/null)"
    fi
  fi
  local hr rr
  if [ -n "$risk_json" ] && printf '%s' "$risk_json" | "$JQ" -e . >/dev/null 2>&1; then
    hr="$(printf '%s' "$risk_json" | "$JQ" -r 'if has("high_risk") and ((.high_risk|type) == "boolean") then (.high_risk|tostring) else "__MISSING__" end')"
    rr="$(printf '%s' "$risk_json" | "$JQ" -r 'if has("reasons") and ((.reasons|type) == "array") then (.reasons | map(tostring) | .[:3] | join("; ")) else "" end')"
  else
    hr="__MISSING__"; rr=""
  fi
  if [ "$hr" != "false" ]; then
    [ -z "$rr" ] && rr="no risk_reasons recorded"
    _ge_park "high_risk_diff ($rr)" "$([ "$hr" = true ] && echo fail || echo unreadable)"; return 0
  fi
}

_gec_cond7_rules() {
  # Condition 7 — no stamped, gate-COUNTABLE `must`-rule check is failing
  # (rule-enforcement-at-review-and-merge, owner decisions D1–D4). Evaluated AFTER
  # cond 6 so every earlier PARK reason keeps its precedence. Same posture as
  # cond 6: the gate ITSELF invokes its sibling `rules-gate-verdict.sh` (never
  # PATH) on the checkout it was handed — no ctx input feeds this condition
  # (`rules_gate`/`rules_ok`/`rules_check` are refused above) and NO flag, config
  # key or project file overrides it. `.verdict` is read with an explicit
  # has() + `type == "string"` check; `rules_ok` is computed in the AFFIRMATIVE
  # form (`ok`, or `none` = nothing countable to verify, D3 — the cond-5 `na`
  # precedent) and the single test is `!= "true"` — never a `= "false"` test, so
  # any verdict this code does not recognise parks.
  #
  # PIN FIRST (automate-followups/16) — the verdict is only trusted for the bytes
  # being merged, so BEFORE the helper runs, the `--root` checkout must be AT the
  # live head SHA cond 2 confirmed and have no uncommitted change outside the two
  # engine-owned paths. Both checks fail CLOSED with NO override; neither runs the
  # helper on a checkout it is about to distrust. Every git call:
  #   - takes the `cmd || rc=$?` shape (see the helper-call comment below);
  #   - runs with the repo-redirect and pathspec-mode env vars UNSET — a stray
  #     GIT_DIR/GIT_WORK_TREE/GIT_INDEX_FILE would make the pin judge a different
  #     repo than the files the helper reads at `$root`, and GIT_LITERAL_PATHSPECS
  #     would turn the `:(exclude)` magic into literal paths.
  # The porcelain read runs from the REPO TOP LEVEL with a plain `.` positive
  # pathspec, so a subdirectory `--root` still sees dirt anywhere in the tree,
  # the excludes stay anchored at the top (a nested `x/.supervisor/` is dirt),
  # and if magic were ever read literally the failure is over-strict (the excludes
  # stop excluding), never a fail-open match-nothing positive like `:(top)`.
  # `-uall` is explicit so a repo's `status.showUntrackedFiles=no` cannot hide
  # untracked files: untracked non-ignored files count as dirt (a bound check can
  # read them), gitignored ones do not.
  # LOCAL-ONLY GIT STATE MUST NOT HIDE DIRT (review iteration 1). `git status` trusts
  # state that lives only on this machine, so three more reads close it:
  #   - `ls-files -v`: a tracked file flagged assume-unchanged (lowercase tag) or
  #     skip-worktree (`S`/`s`) is never compared to the worktree by `git status`, so
  #     an edit to it is invisible — ANY such flag parks (a sparse checkout therefore
  #     parks too; `core.ignoreStat` sets the same flag).
  #   - ignored-ness is judged from per-directory `.gitignore` files plus the USER's
  #     global excludes file (`ls-files -o --exclude-per-directory=.gitignore
  #     --exclude-from=<global>`, no `--exclude-standard`), so `.git/info/exclude` and a
  #     repo-local or env-injected `core.excludesFile` cannot hide an untracked file. Tracked
  #     `.gitignore`s are already proven unmodified by the two reads above. The global file
  #     (review iteration 2) is the same user-scope trust anchor as the user running the
  #     gate, and how Claude Code itself ignores its `settings.local.json`; refusing it
  #     parked every clean checkout holding a globally-only-ignored file (.DS_Store, .idea/,
  #     settings.local.json). Honest limit: a globally-ignored file is TRUSTED not to be a
  #     bound file; the env that runs the gate (HOME / XDG_CONFIG_HOME) chooses that file,
  #     as it already chooses PATH and so `git` itself.
  #   - an UNTRACKED `.gitignore` git actually reads (one in a directory the rules do
  #     not already ignore) is itself non-committed ignore state — a self-ignoring one
  #     (`*`) hides its whole directory from both reads. `--directory` collapses a
  #     directory that is ignored as a whole (node_modules/, .venv/) without descending,
  #     so one nested in an ignored directory is never listed and never parks. Assumed
  #     git behaviour (honest limit): a directory NO rule ignores, whose contents are all
  #     ignored by its own `.gitignore`, is listed with its contents (`evil/` AND
  #     `evil/.gitignore`) rather than collapsed — true on git 2.54 / 2.55, asserted by the
  #     R11f harness precondition so a collapsing git turns CI red. Liveness
  #     cost (kept, by design): a tool cache that writes its own `*` .gitignore
  #     (.pytest_cache/, .mypy_cache/, .ruff_cache/, a Python 3.13 .venv/) parks unless that
  #     directory is ignored by a committed `.gitignore` or the user's global ignore — the
  #     fix is one such ignore line, since the park cannot tell a cache from a hiding file.
  # `_ge_git` also unsets the env config-injection family (GIT_CONFIG_PARAMETERS /
  # GIT_CONFIG_COUNT / GIT_CONFIG_GLOBAL / GIT_CONFIG_SYSTEM / GIT_CONFIG) so a caller's
  # environment cannot relax the reads (e.g. `core.fileMode=false`), and pins
  # `core.fsmonitor=false` / `core.untrackedCache=false` so a cached or hook-supplied
  # "nothing changed" answer is never trusted; `--no-optional-locks` keeps `git status`
  # from opportunistically rewriting the index, so the gate writes nothing and never
  # contends for `index.lock` with a concurrent git process (GIT_OPTIONAL_LOCKS=0 is inherited
  # by the per-submodule `git status` children too, so no submodule index is refreshed either).
  # Submodules: `_ge_subs_clean` below. Honest limit: settings in the repo's
  # OWN `.git/config` that change what git calls a modification (`core.fileMode=false`,
  # `core.autocrlf`, clean filters) are honoured as configured.
  # Every read here-strings its output into `grep -q` (never a pipe: under pipefail
  # an early grep exit could SIGPIPE the producer and read as "no match").
  _ge_git() {
    env -u GIT_DIR -u GIT_WORK_TREE -u GIT_INDEX_FILE -u GIT_COMMON_DIR \
        -u GIT_LITERAL_PATHSPECS -u GIT_GLOB_PATHSPECS -u GIT_NOGLOB_PATHSPECS -u GIT_ICASE_PATHSPECS \
        -u GIT_CONFIG_PARAMETERS -u GIT_CONFIG_COUNT -u GIT_CONFIG_GLOBAL -u GIT_CONFIG_SYSTEM -u GIT_CONFIG \
        git --no-optional-locks -c core.fsmonitor=false -c core.untrackedCache=false "$@" </dev/null
  }
  # _ge_phys <abs-path> — the PHYSICAL path git would open (owner fix-now B3): a symlinked
  # final component is followed (bounded, like the kernel's ELOOP) and the directory part is
  # resolved with `cd -P`/`pwd -P`, so `/tmp` vs `/private/tmp` style aliases and a symlink
  # that points back into the checkout cannot pass for "outside". Plain `readlink` (no `-f`)
  # and `cd -P` only — BSD and GNU alike. Non-absolute or unresolvable ⇒ fails (refused).
  _ge_phys() {
    local p="$1" n=0 t d b
    case "$p" in /*) ;; *) return 1 ;; esac
    while [ -L "$p" ]; do
      n=$((n + 1)); [ "$n" -le 40 ] || return 1
      t="$(readlink "$p" 2>/dev/null)" || return 1
      [ -n "$t" ] || return 1
      case "$t" in /*) p="$t" ;; *) p="$(dirname "$p")/$t" ;; esac
    done
    d="$(dirname "$p")"; b="$(basename "$p")"
    case "$b" in ""|.|..|/) return 1 ;; esac
    d="$(CDPATH='' cd -P -- "$d" 2>/dev/null && pwd -P)" || return 1
    case "$d" in /*) ;; *) return 1 ;; esac
    if [ "$d" = "/" ]; then printf '/%s' "$b"; else printf '%s/%s' "$d" "$b"; fi
  }
  # _ge_inside <physical-path> <top> — 0 iff the path's directory IS <top> or lies beneath
  # it. Ancestors are compared with `-ef` (device + inode), so a case-variant, firmlink or
  # bind-mount spelling of the checkout is still the checkout.
  _ge_inside() {
    local d n=0; d="$(dirname "$1")"
    while :; do
      [ "$d" -ef "$2" ] && return 0
      case "$d" in /|"") return 1 ;; esac
      d="$(dirname "$d")"; n=$((n + 1)); [ "$n" -le 256 ] || return 0
    done
  }
  # _ge_subs_clean <dir> <depth> <pathspec...> — SUBMODULES (owner fix-now B1). The top-level
  # status runs with `--ignore-submodules=none` (overriding a committed `.gitmodules`
  # `submodule.<n>.ignore` and `diff.ignoreSubmodules`), so a submodule with modified or
  # untracked content, or checked out at a commit other than the one recorded, is dirt. A
  # submodule's OWN local-only state (its `info/exclude`, assume-unchanged / skip-worktree
  # flags, a self-ignoring untracked `.gitignore`) would still hide dirt from that status, so
  # every checked-out submodule gets the same four reads as the top level, recursively
  # (depth-capped). Returns 0 iff all are clean; any failed read, a submodule path git had to
  # quote, a `.git` that does not resolve to that directory, or the depth cap ⇒ non-zero. A
  # gitlink with no `.git` at all is an un-initialised submodule (its files are absent, not
  # altered) and is not descended into.
  _ge_subs_clean() {
    local d="$1" depth="$2"; shift 2
    [ "$depth" -lt 8 ] || return 1
    local st="" st_rc=0 ent sp sd sd_p sd_top="" sd_rc=0 out="" out_rc=0 ge_tab=$'\t' subs; subs=()
    st="$(_ge_git -C "$d" -c core.quotePath=false ls-files -s -- "$@" 2>/dev/null)" || st_rc=$?
    [ "$st_rc" -eq 0 ] || return 1
    while IFS= read -r ent; do
      case "$ent" in 160000\ *) ;; *) continue ;; esac
      sp="${ent#*"$ge_tab"}"
      case "$sp" in \"*|"$ent") return 1 ;; esac
      subs[${#subs[@]}]="$sp"
    done <<<"$st"
    [ "${#subs[@]}" -gt 0 ] || return 0
    for sp in "${subs[@]}"; do
      sd="$d/$sp"
      { [ -e "$sd/.git" ] || [ -L "$sd/.git" ]; } || continue
      sd_p="$(CDPATH='' cd -P -- "$sd" 2>/dev/null && pwd -P)" || return 1
      sd_rc=0; sd_top="$(_ge_git -C "$sd_p" rev-parse --show-toplevel 2>/dev/null)" || sd_rc=$?
      { [ "$sd_rc" -eq 0 ] && [ -n "$sd_top" ] && [ "$sd_top" -ef "$sd_p" ]; } || return 1
      out_rc=0; out="$(_ge_git -C "$sd_p" status --porcelain -uall --ignore-submodules=none -- . 2>/dev/null)" || out_rc=$?
      { [ "$out_rc" -eq 0 ] && [ -z "$out" ]; } || return 1
      out_rc=0; out="$(_ge_git -C "$sd_p" ls-files -v -- . 2>/dev/null)" || out_rc=$?
      [ "$out_rc" -eq 0 ] || return 1
      if grep -q '^[a-zS] ' <<<"$out"; then return 1; fi
      out_rc=0; out="$(_ge_git -C "$sd_p" ls-files -o ${ge_xargs[@]+"${ge_xargs[@]}"} --exclude-per-directory=.gitignore -- . 2>/dev/null)" || out_rc=$?
      { [ "$out_rc" -eq 0 ] && [ -z "$out" ]; } || return 1
      out_rc=0; out="$(_ge_git -C "$sd_p" ls-files -o -i --directory ${ge_xargs[@]+"${ge_xargs[@]}"} --exclude-per-directory=.gitignore -- . 2>/dev/null)" || out_rc=$?
      [ "$out_rc" -eq 0 ] || return 1
      if grep -qE '(^|/)\.gitignore"?$' <<<"$out"; then return 1; fi
      _ge_subs_clean "$sd_p" $((depth + 1)) . || return 1
    done
    return 0
  }
  local root_head="" root_head_rc=0
  root_head="$(_ge_git -C "$root" rev-parse --verify -q HEAD 2>/dev/null)" || root_head_rc=$?
  if [ "$root_head_rc" -ne 0 ] || [ -z "$root_head" ] || [ "$root_head" != "$live_head" ]; then
    if [ "$root_head_rc" -ne 0 ] || [ -z "$root_head" ] || [ -z "$live_head" ]; then _ge_park rules_gate_head_mismatch unreadable; else _ge_park rules_gate_head_mismatch; fi; return 0
  fi
  local root_top="" root_top_rc=0 root_dirt="" root_dirt_rc=0
  local root_flags="" root_flags_rc=0 root_unt="" root_unt_rc=0 root_ign="" root_ign_rc=0 root_subs_rc=0
  local ge_ps; ge_ps=(. ':(exclude).supervisor' ':(exclude).claude/agent-memory')  # one pathspec set, all four reads
  local ge_xf="" ge_xf_p="" ge_xf_rc=0 ge_xargs; ge_xargs=()
  root_top="$(_ge_git -C "$root" rev-parse --show-toplevel 2>/dev/null)" || root_top_rc=$?
  if [ "$root_top_rc" -eq 0 ] && [ -n "$root_top" ]; then
    root_top="$(CDPATH='' cd -P -- "$root_top" 2>/dev/null && pwd -P)" || root_top=""
  fi
  # The tree read must be the tree --root IS: the physical --root has to be the toplevel or
  # lie beneath it (`_ge_inside` on `<root>/.`: device + inode ancestor walk). A `core.worktree`
  # in the repo's own config points the toplevel at ANOTHER tree, whose cleanliness says
  # nothing about --root's — that, or a --root that does not resolve, reads as a failed
  # toplevel read (the dirty-tree park below). A subdirectory --root is beneath it and decides.
  if [ "$root_top_rc" -eq 0 ] && [ -n "$root_top" ]; then
    local root_p=""
    root_p="$(CDPATH='' cd -P -- "$root" 2>/dev/null && pwd -P)" || root_p=""
    if [ -z "$root_p" ] || ! _ge_inside "$root_p/." "$root_top"; then root_top=""; fi
  fi
  if [ "$root_top_rc" -eq 0 ] && [ -n "$root_top" ]; then
    # USER-SCOPE global excludes (review iteration 2): resolved exactly as git does for the
    # user — `core.excludesFile` from the user's own global config (`--global --includes`,
    # so an `[include]` / `[includeIf]` in it is followed as git itself follows it; `--path`
    # expands `~/`; the GIT_CONFIG_* injection family is still unset by `_ge_git`), else the
    # default `$XDG_CONFIG_HOME/git/ignore` / `$HOME/.config/git/ignore` — and fed to the
    # untracked reads as `--exclude-from`. Only an absolute path to a readable regular file
    # whose PHYSICAL location (`_ge_phys`: symlinks and directory aliases resolved) is
    # OUTSIDE this checkout (`_ge_inside`: device + inode ancestor walk) is honoured, and git
    # is handed that resolved path; a relative, unresolvable or in-repo path would make repo
    # bytes an ignore source and is refused. `.git/info/exclude`, a repo-local
    # `core.excludesFile` and the system config are still never read. rc 1 = key unset; any
    # other failure parks.
    # No HOME and no XDG_CONFIG_HOME ⇒ there is no user global config for git to read (it
    # would fail, not answer "unset"), so the read is skipped and taken as key-unset (rc 1).
    local ge_xf_nohome=""; [ -n "${HOME:-}" ] || [ -n "${XDG_CONFIG_HOME:-}" ] || ge_xf_nohome=1
    ge_xf="$([ -z "$ge_xf_nohome" ] || exit 1; _ge_git -C "$root_top" config --global --includes --path --get core.excludesFile 2>/dev/null)" || ge_xf_rc=$?
    if [ "$ge_xf_rc" -eq 1 ]; then
      ge_xf_rc=0
      if [ -n "${XDG_CONFIG_HOME:-}" ]; then ge_xf="$XDG_CONFIG_HOME/git/ignore"
      elif [ -n "${HOME:-}" ]; then ge_xf="$HOME/.config/git/ignore"
      else ge_xf=""; fi
    fi
    if [ -n "$ge_xf" ]; then
      ge_xf_p="$(_ge_phys "$ge_xf")" || ge_xf_p=""
      if [ -z "$ge_xf_p" ] || _ge_inside "$ge_xf_p" "$root_top"; then ge_xf=""; else ge_xf="$ge_xf_p"; fi
    fi
    if [ -n "$ge_xf" ] && [ -f "$ge_xf" ] && [ -r "$ge_xf" ]; then ge_xargs=("--exclude-from=$ge_xf"); fi
    root_dirt="$(_ge_git -C "$root_top" status --porcelain -uall --ignore-submodules=none -- "${ge_ps[@]}" 2>/dev/null)" || root_dirt_rc=$?
    root_flags="$(_ge_git -C "$root_top" ls-files -v -- "${ge_ps[@]}" 2>/dev/null)" || root_flags_rc=$?
    root_unt="$(_ge_git -C "$root_top" ls-files -o ${ge_xargs[@]+"${ge_xargs[@]}"} --exclude-per-directory=.gitignore -- "${ge_ps[@]}" 2>/dev/null)" || root_unt_rc=$?
    root_ign="$(_ge_git -C "$root_top" ls-files -o -i --directory ${ge_xargs[@]+"${ge_xargs[@]}"} --exclude-per-directory=.gitignore -- "${ge_ps[@]}" 2>/dev/null)" || root_ign_rc=$?
    _ge_subs_clean "$root_top" 0 "${ge_ps[@]}" || root_subs_rc=$?
    [ "$ge_xf_rc" -eq 0 ] || root_unt_rc="$ge_xf_rc"
  else
    root_dirt_rc=1
  fi
  if [ "$root_dirt_rc" -ne 0 ] || [ -n "$root_dirt" ]; then
    _ge_park rules_gate_dirty_tree "$([ "$root_dirt_rc" -ne 0 ] && echo unreadable || echo fail)"; return 0
  fi
  if [ "$root_flags_rc" -ne 0 ] || grep -q '^[a-zS] ' <<<"$root_flags"; then
    _ge_park rules_gate_dirty_tree "$([ "$root_flags_rc" -ne 0 ] && echo unreadable || echo fail)"; return 0
  fi
  if [ "$root_unt_rc" -ne 0 ] || [ -n "$root_unt" ]; then
    _ge_park rules_gate_dirty_tree "$([ "$root_unt_rc" -ne 0 ] && echo unreadable || echo fail)"; return 0
  fi
  if [ "$root_ign_rc" -ne 0 ] || grep -qE '(^|/)\.gitignore"?$' <<<"$root_ign"; then
    _ge_park rules_gate_dirty_tree "$([ "$root_ign_rc" -ne 0 ] && echo unreadable || echo fail)"; return 0
  fi
  if [ "$root_subs_rc" -ne 0 ]; then
    _ge_park rules_gate_dirty_tree; return 0
  fi

  local rules_bin; rules_bin="$(dirname "$0")/rules-gate-verdict.sh"
  # `cmd || rc=$?` (the cond-2 read's shape): under `set -e` a failing command
  # substitution in a plain assignment would abort the gate with NO line printed.
  # The helper's contract is "always exit 0", so a non-zero exit is unreadable.
  local rules_json="" rules_rc=0
  if [ -r "$rules_bin" ]; then
    rules_json="$(bash "$rules_bin" --root "$root" </dev/null 2>/dev/null)" || rules_rc=$?
  fi
  local rv="__MISSING__"
  if [ "$rules_rc" -eq 0 ] && [ -n "$rules_json" ] && printf '%s' "$rules_json" | "$JQ" -e 'type == "object"' >/dev/null 2>&1; then
    rv="$(printf '%s' "$rules_json" | "$JQ" -r 'if has("verdict") and ((.verdict|type) == "string") then .verdict else "__MISSING__" end' 2>/dev/null)" || rv="__MISSING__"
    [ -n "$rv" ] || rv="__MISSING__"
  fi
  local rules_ok="false"
  case "$rv" in
    ok|none) rules_ok="true" ;;
  esac
  if [ "$rules_ok" != "true" ]; then
    # _ge_rules_ids <field> — up to 3 ids of <field> that are also COUNTABLE (an
    # advisory id never names a gate blocker), joined by "; ", one line, as data.
    _ge_rules_ids() {
      printf '%s' "$rules_json" | "$JQ" -r --arg f "$1" '
        ([ (.countable // [])[]? | select(type == "string") ]) as $c
        | [ (.[$f] // [])[]? | select(type == "string") | . as $i | select(any($c[]; . == $i)) ]
        | .[:3] | map(gsub("[[:cntrl:]]"; "")) | join("; ")' 2>/dev/null
    }
    local rids
    case "$rv" in
      fail)
        rids="$(_ge_rules_ids failing)" || rids=""; [ -n "$rids" ] || rids="no failing ids recorded"
        _ge_park "rules_check_failed ($rids)"; return 0 ;;
      unresolved)
        rids="$(_ge_rules_ids unresolved)" || rids=""; [ -n "$rids" ] || rids="no unresolved ids recorded"
        _ge_park "rules_check_unresolved ($rids)"; return 0 ;;
      unstamped)
        # D3 middle form: the helper answers `unstamped` ONLY when countable != [] or
        # the countable set drifted from the stamp's recorded one (an unstamped store
        # with zero countable ids and no drift is already `none` above).
        local rn; rn="$(printf '%s' "$rules_json" | "$JQ" -r '[ (.countable // [])[]? | select(type == "string") ] | length' 2>/dev/null)" || rn=""
        case "$rn" in ''|*[!0-9]*) rn="?" ;; esac
        # WHY it is unstamped (the helper's optional `unstamped_reason`) only picks the
        # message text — the PARK itself is keyed on the verdict, so a missing or unknown
        # reason still parks, with the never-confirmed text. The drift/legacy texts carry no
        # live count: drift can empty the live countable set (a stamped failing rule
        # demoted away), and "0 … never confirmed" would read as nothing to confirm.
        local ur; ur="$(printf '%s' "$rules_json" | "$JQ" -r 'if (.unstamped_reason|type) == "string" then .unstamped_reason else "" end' 2>/dev/null)" || ur=""
        case "$ur" in
          countable_set_drift)
            _ge_park "rules_unstamped (countable rule set changed since the last /rules check --confirm on this machine)"; return 0 ;;
          legacy_stamp)
            _ge_park "rules_unstamped (the stamp predates the recorded countable rule set; re-run /rules check --confirm on this machine)"; return 0 ;;
        esac
        _ge_park "rules_unstamped (${rn} countable must-check(s) never confirmed on this machine)"; return 0 ;;
      cmd_disabled)
        _ge_park "rules_cmd_disabled"; return 0 ;;
      *)
        # unreadable, helper absent, non-JSON output, missing/non-string verdict,
        # or any verdict string this gate does not recognise.
        _ge_park rules_gate_unreadable unreadable; return 0 ;;
    esac
  fi
}

# _ge_ov_case <line> — condition 8's one decision on _ge_merge_overlap's line: prints the line, then returns 0 when it
# is the PARK line (the condition fails) and 1 when it is a notice line or nothing (the condition holds).
_ge_ov_case() {
  local ov_line="$1"
  case "$ov_line" in
    "PARK: "*) printf '%s\n' "$ov_line"; return 0 ;;
    ?*) printf '%s\n' "$ov_line" ;;
  esac
  return 1
}
# Condition 8 (Studio D80) — merge overlap with a live parallel wave; see the header.
_gec_cond8_merge_overlap() {
  local ov_line ov_out ov_rc=0
  ov_line="$(_ge_merge_overlap "$url" "$root")"
  ov_out="$(_ge_ov_case "$ov_line")" || ov_rc=$?
  if [ "$ov_rc" -eq 0 ]; then
    case "$ov_out" in
      "PARK: merge_overlap (could not check: "*) _ge_park "${ov_out#PARK: }" unreadable ;;
      *) _ge_park "${ov_out#PARK: }" ;;
    esac
    return 0
  fi
  [ -z "$ov_out" ] || _ge_note "$ov_out"
}

# Condition 9 — the PR head contains the current base (header, cond 9; _ge_locked_merge's comment):
# <owner> <repo> <base> <live head>. gate-eval reads it INSIDE the merge lock, right before the merge;
# merge-verdict reads it unlocked (a point-in-time read).
_gec_cond9_base_current() {
  local owner="$1" repo="$2" base="$3" head="$4" cmp ba
  # no live base or head (the first `gh pr view` failed): nothing to compare (gate-eval never gets here)
  if [ -z "$base" ] || [ -z "$head" ]; then _ge_park base_unreadable unreadable; return 0; fi
  cmp="$("$GH" api "repos/$owner/$repo/compare/$base...$head" 2>/dev/null)" || cmp=""
  ba="$(printf '%s' "$cmp" | "$JQ" -r '.behind_by // empty' 2>/dev/null)" || ba=""
  case "$ba" in
    ''|*[!0-9]*|??????????*) _ge_park base_unreadable unreadable; return 0 ;;
  esac
  if [ "$ba" -gt 0 ]; then
    _ge_park "base_not_current ($base is $ba commit(s) ahead of the PR head ${head:0:12}; the PR goes back through the base re-pass)"
    return 0
  fi
}

# _ge_run gate|verdict — every condition of _GE_CONDITION_IDS, in order, against the caller's url / ctx / root /
# has_ctx and _GE_STATE_VARS (both declared `local` by the caller). Always returns 0 and is called as a plain
# statement, never in an `if` / `||` (that would switch `set -e` off in every condition function).
# Gate mode prints each condition's notes, then `PARK: <reason>` on the first status that is not pass /
# not_applicable and stops; _GE_ALLPASS=1 when every condition before cond9_base_current holds (gate_eval
# then evaluates condition 9 under the merge lock).
# Verdict mode prints nothing and records every condition through _mv_row_add (automate-helpers.d/merge-verdict.sh).
# A drain-backed id is not_run with no --ctx, and unreadable with a ctx that ctx_refusal did not pass (an unreadable
# one, or one carrying a gate-owned key), carrying ctx_refusal's own reason; its function is not called.
# Replay mode (`_ge_run replay <replay base or "">`, merge-verdict --replay) prints nothing and records every id through
# _mv_row_add plus _mv_row_replay, by its _GE_REPLAY_CLASS class: a sha_fixed id runs its own function (condition 6 on
# the replay base; no replay base ⇒ unreadable replay_base_unavailable, the function not called); a live_state id is
# not_replayable with the table's reason, and one in _GE_REPLAY_OBSERVED also runs its own function, read-only, its
# status and reason kept apart as observed_now. It never reaches the merge.
_ge_run() {
  local _ge_mode="$1" _ge_id parts _ge_ctx_why=ctx_unreadable
  local _ge_rbase="${2:-}" _ge_rcls _ge_obs
  _GE_ALLPASS=0
  ctx_ok=0; drain_result=""; tr=""; pv_read=0; pv_ok=0; live_head=""; live_base=""; rollup_json="[]"; rd="unreadable"
  base_b=""; protection_enforceable="false"; required_contexts_json="[]"; req_ok=0; RSB_FLAGS=""
  parts="$(_ge_pr_parts "$url")"
  IFS=$'\t' read -r owner repo number <<GEPARTS
$parts
GEPARTS
  for _ge_id in $_GE_CONDITION_IDS; do
    _GE_ST=pass; _GE_REASON=""; _GE_NOTES=""
    if [ "$_ge_mode" = gate ]; then
      [ "$_ge_id" != cond9_base_current ] || continue   # inside the merge lock: _ge_locked_merge
      "_gec_$_ge_id"
      printf '%s' "$_GE_NOTES"
      case "$_GE_ST" in
        pass|not_applicable) ;;
        *) printf 'PARK: %s\n' "$_GE_REASON"; return 0 ;;
      esac
      continue
    fi
    if [ "$_ge_mode" = replay ]; then
      _ge_rcls="$(_ge_replay_class "$_ge_id")"; _ge_obs=""
      case "${_ge_rcls%% *}" in
        sha_fixed)
          if [ "$_ge_id" != cond6_risk ]; then "_gec_$_ge_id"
          elif [ -n "$_ge_rbase" ]; then _gec_cond6_risk "$_ge_rbase"
          else _ge_park replay_base_unavailable unreadable; fi
          _mv_row_add "$_ge_id" "$_GE_ST" "$_GE_REASON"
          _mv_row_replay sha_fixed "" "" ;;
        live_state)
          case " $_GE_REPLAY_OBSERVED " in *" $_ge_id "*) "_gec_$_ge_id"; _ge_obs="$_GE_ST" ;; esac
          _mv_row_add "$_ge_id" not_replayable "${_ge_rcls#* }"
          _mv_row_replay live_state "$_ge_obs" "$_GE_REASON" ;;
        *)
          _mv_row_add "$_ge_id" not_replayable replay_class_missing
          _mv_row_replay "" "" "" ;;
      esac
      continue
    fi
    if _ge_drain_id "$_ge_id" && [ "$ctx_ok" != 1 ]; then
      if [ "$has_ctx" = 1 ]; then _GE_ST=unreadable; _GE_REASON="$_ge_ctx_why"
      else _GE_ST=not_run; _GE_REASON="$_MV_NOT_RUN_REASON"; fi
    elif [ "$_ge_id" = cond9_base_current ]; then
      _gec_cond9_base_current "$owner" "$repo" "$live_base" "$live_head"
    else
      "_gec_$_ge_id"
    fi
    if [ "$_ge_id" = ctx_refusal ] && [ -n "$_GE_REASON" ] && [ "$_GE_ST" != not_applicable ]; then _ge_ctx_why="$_GE_REASON"; fi
    _mv_row_add "$_ge_id" "$_GE_ST" "$_GE_REASON"
  done
  [ "$_ge_mode" != gate ] || _GE_ALLPASS=1
  return 0
}

gate_eval() {
  local url="$1" ctx="$2"
  shift 2 2>/dev/null || true
  local root="."
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --root) root="${2:-.}"; shift 2 2>/dev/null || shift ;;
      *)      shift ;;
    esac
  done

  [ -f "$ctx" ] || die "ctx not found: $ctx"
  local has_ctx=1 $_GE_STATE_VARS
  _ge_run gate
  [ "$_GE_ALLPASS" = 1 ] || return 0

  # Condition 9 and the merge itself, in ONE critical section per base (the merge lock, above _ge_locked_merge):
  # the base-current read and the one sanctioned `gh pr merge --squash` (§11) run under it.
  _ge_locked_merge "$url" "$owner" "$repo" "$live_base" "$live_head"
}

# merge-verdict <pr_url> [--ctx <ctx.json>] [--verify-run <dir>] [--root <checkout>] [--replay] — the gate's verdict on any PR
# head, READ-ONLY: _ge_run verdict (the SAME condition functions gate-eval runs, in the same order) and ONE
# TRUSTED_MERGE_VERDICT object on stdout (docs/result-schemas/trusted-merge-verdict.md). Never merges, never
# calls _ge_locked_merge or takes the merge lock, writes nothing (condition 7's git reads take no optional lock).
# With no --ctx the drain-backed conditions are not_run, so would_merge is false. jq is checked first: missing ⇒
# one stderr line, empty stdout, exit 1 (empty output is never a verdict). Usage errors (a missing ctx, or one
# that parses but is not one JSON object) exit 1; else exit 0. A condition function sees this function's locals
# (dynamic scope), so every local here that gate_eval does not also declare is `_mv_`-prefixed (MV15 checks it).
# --replay judges a MERGED PR's final head: one merge-facts read (_mv_replay_facts), then _ge_run replay against the
# merge commit's first parent, and one object scored on the sha_fixed conditions only (_mv_emit_replay). It is refused,
# before any read, with --ctx or --verify-run, and under CI or GITHUB_ACTIONS (a local read, never a CI step).
merge_verdict() {
  command -v "$JQ" >/dev/null 2>&1 || { echo "automate-helpers: merge-verdict: jq not found ($JQ): no verdict" >&2; exit 1; }
  local url="${1:-}" ctx="" root="." _mv_vrun=""
  local _mv_replay=0
  case "$url" in ''|-*) die "usage: merge-verdict <pr_url> [--ctx <ctx.json>] [--verify-run <dir>] [--root <checkout>] [--replay]" ;; esac
  shift
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --ctx|--verify-run|--root)
        [ "$#" -ge 2 ] && [ -n "$2" ] || die "merge-verdict: $1 needs a value"
        case "$1" in --ctx) ctx="$2" ;; --verify-run) _mv_vrun="$2" ;; --root) root="$2" ;; esac
        shift 2 ;;
      --replay) _mv_replay=1; shift ;;
      *) die "merge-verdict: unknown argument: $1" ;;
    esac
  done
  if [ "$_mv_replay" = 1 ]; then
    [ -z "$ctx" ] && [ -z "$_mv_vrun" ] || die "merge-verdict: --replay takes no --ctx or --verify-run (a replay reads no owned drain and no /verify run)"
    [ -z "${CI:-}" ] && [ -z "${GITHUB_ACTIONS:-}" ] || die "merge-verdict: --replay is a local read: refused under CI / GITHUB_ACTIONS"
  fi
  local has_ctx=0 $_GE_STATE_VARS
  if [ -n "$ctx" ]; then
    [ -f "$ctx" ] || die "ctx not found: $ctx"
    # a ctx that parses as JSON but is not ONE object (`[]`, `42`, `null`, two values) is a usage error, never a
    # verdict: the condition functions read it as an object. Text that does not parse stays ctx_unreadable.
    if "$JQ" -se 'length > 0 and (length != 1 or (.[0] | type) != "object")' "$ctx" >/dev/null 2>&1; then
      die "merge-verdict: ctx is not a JSON object: $ctx"
    fi
    has_ctx=1
  fi
  _mv_rows_init
  if [ "$_mv_replay" = 1 ]; then
    # every git read of the replay — the first-parent rev-parse, condition 2's base resolution, condition 6's
    # classify-risk.sh diff, condition 7's checkout pin — runs with lazy fetching off: a partial clone missing an
    # object fails that read closed (unreadable ⇒ unscorable), never fetches it from the promisor remote. Exported
    # only here, so gate-eval and the non-replay verdict are unchanged; the process ends with this subcommand.
    export GIT_NO_LAZY_FETCH=1
    _mv_replay_facts
    if [ -z "$_MV_RPRE" ]; then
      _ge_run replay "$_MV_RBASE"
    fi
    _mv_emit_replay
    return 0
  fi
  _ge_run verdict
  _mv_emit "$_mv_vrun"
}
# >>> automate-helpers.d/merge-verdict.sh
_ah_source merge-verdict
# <<< automate-helpers.d/merge-verdict.sh

# >>> automate-helpers.d/owner-notes.sh
_ah_source owner-notes
# <<< automate-helpers.d/owner-notes.sh

# >>> automate-helpers.d/learning.sh
_ah_source learning
# <<< automate-helpers.d/learning.sh
# >>> automate-helpers.d/reconcile-status.sh
_ah_source reconcile-status
# <<< automate-helpers.d/reconcile-status.sh
# >>> automate-helpers.d/escalation.sh
_ah_source escalation
# <<< automate-helpers.d/escalation.sh
# --------------------------------------------------------------------------- #
# dispatch
# --------------------------------------------------------------------------- #

# >>> automate-helpers.d/meta.sh
_ah_source meta
# <<< automate-helpers.d/meta.sh
# >>> automate-helpers.d/elsewhere.sh
_ah_source elsewhere
# <<< automate-helpers.d/elsewhere.sh
# >>> automate-helpers.d/plan-waves.sh
_ah_source plan-waves
# <<< automate-helpers.d/plan-waves.sh
# >>> automate-helpers.d/right-size.sh
_ah_source right-size
# <<< automate-helpers.d/right-size.sh
# >>> automate-helpers.d/tier.sh
_ah_source tier
# <<< automate-helpers.d/tier.sh
# >>> automate-helpers.d/backlog.sh
_ah_source backlog
# <<< automate-helpers.d/backlog.sh
# >>> automate-helpers.d/followup.sh
_ah_source followup
# <<< automate-helpers.d/followup.sh
main() {
  local cmd="${1:-}"; shift || true
  case "$cmd" in
    config-suppress) config_suppress "$@" ;;
    config-restore)  config_restore "$@" ;;
    config-orig)     config_orig "$@" ;;
    runfile-write)   runfile_write "$@" ;;
    progress-append) progress_append "$@" ;;
    progress-tidy-home) progress_tidy_home "$@" ;;
    queue-checkoff)  queue_checkoff "$@" ;;
    current-set)     current_set "$@" ;;
    current-rebuild) current_rebuild "$@" ;;
    current-escalation) current_escalation "$@" ;;
    current-wave)    current_wave "$@" ;;
    escalation-cause) escalation_cause "$@" ;;
    closeout-classify) closeout_classify "$@" ;;
    remaining)       remaining "$@" ;;
    is-run-file)     [ "$#" -eq 1 ] || die "is-run-file <file>"; [ -f "$1" ] && is_run_file "$1" ;;
    ceiling-check)   ceiling_check "$@" ;;
    resolve-folder)  resolve_folder "$@" ;;
    resolve-backlog) resolve_backlog "$@" ;;
    queue-confirm)   queue_confirm "$@" ;;
    run-started)     run_started "$@" ;;
    intake-lookup)   intake_lookup "$@" ;;
    resume-glob)     resume_glob "$@" ;;
    reconcile-item)  reconcile_item "$@" ;;
    park-ask-gate)   park_ask_gate "$@" ;;
    gate-eval)       gate_eval "$@" ;;
    merge-verdict)   merge_verdict "$@" ;;
    owner-note-queue) owner_note_queue "$@" ;;
    learning-emit)   learning_emit "$@" ;;
    brief-repair)    brief_repair "$@" ;;
    reconcile-status) reconcile_status "$@" ;;
    meta-entry)      meta_entry "$@" ;;
    meta-push-failed) meta_push_failed "$@" ;;
    meta-publish)    meta_publish "$@" ;;
    plan-waves)      plan_waves "$@" ;;
    queue-elsewhere) queue_elsewhere "$@" ;;
    requirement-version) requirement_version "$@" ;;
    finish-record)   finish_record "$@" ;;
    right-size)      right_size "$@" ;;
    merge-items)     merge_items "$@" ;;
    tier)            tier_verdict "$@" ;;
    tier-brief)      tier_brief "$@" ;;
    tier-scope)      tier_scope "$@" ;;
    item-state)      item_state "$@" ;;
    backlog)         backlog_board "$@" ;;
    backlog-stamp)   backlog_stamp "$@" ;;
    followup-bundle) followup_bundle "$@" ;;
    followup-nudge)  followup_nudge "$@" ;;
    # Post-park lifecycle MUTATORS live in the sibling automate-trail.sh (the
    # read-only carve-out named in the header) — one mover per concern.
    sidecar-check|trail-pr|closeout|trail-unstage|trail-gate) exec bash "$(dirname "$0")/automate-trail.sh" "$cmd" "$@" ;;
    finalize-empty|run-archive) exec bash "$(dirname "$0")/automate-trail.sh" "$cmd" "$@" ;;
    sweep) exec bash "$(dirname "$0")/automate-trail.sh" "$cmd" "$@" ;;
    closeout-others) exec bash "$(dirname "$0")/automate-trail.sh" "$cmd" "$@" ;;
    closeout-settle) exec bash "$(dirname "$0")/automate-trail.sh" "$cmd" "$@" ;;
    # Dismissed-finding drafts (propose-only writes, never git) — the sibling
    # automate-dismissed.sh, the second carve-out named in the header.
    dismissed-drafts)  exec bash "$(dirname "$0")/automate-dismissed.sh" "$cmd" "$@" ;;
    dismissed-decide)  exec bash "$(dirname "$0")/automate-dismissed.sh" "$cmd" "$@" ;;
    dismissed-pending) exec bash "$(dirname "$0")/automate-dismissed.sh" "$cmd" "$@" ;;
    dismissed-cost)    exec bash "$(dirname "$0")/automate-dismissed.sh" "$cmd" "$@" ;;
    dismissed-recheck) exec bash "$(dirname "$0")/automate-dismissed.sh" "$cmd" "$@" ;;
    # Lane lifecycle for `/automate --parallel N` only (N = 1 = single-lane mode) — the sibling
    # automate-lanes.sh, the third carve-out named in the header.
    lane-create|lane-launch|lane-note|relay-hook|lane-answer|lane-remove) exec bash "$(dirname "$0")/automate-lanes.sh" "$cmd" "$@" ;;
    lane-convert-ready) exec bash "$(dirname "$0")/automate-lanes.sh" "$cmd" "$@" ;;
    lane-info|lane-park|init-check|pick-guard|branch-check) exec bash "$(dirname "$0")/automate-lanes.sh" "$cmd" "$@" ;;
    lane-status|lane-feed|lane-readiness|lane-drain-check|validation-gate|validation-runnable|lane-park-notify|lane-wait|phase-check|phase-launch|phase-wait|phase-answer) exec bash "$(dirname "$0")/automate-lanes.sh" "$cmd" "$@" ;;
    run-owner-note|run-owner-rulings) exec bash "$(dirname "$0")/automate-lanes.sh" "$cmd" "$@" ;;
    fleet-closeout|wave-plan|lane-base-check) exec bash "$(dirname "$0")/automate-lanes.sh" "$cmd" "$@" ;;
    # The wave-branch writer — the sibling automate-wave.sh, the fourth carve-out.
    wave-build) exec bash "$(dirname "$0")/automate-wave.sh" "$cmd" "$@" ;;
    ""|-h|--help)
      _ah_usage
      _ah_bundle | grep -E '^#   [a-z]' | sed 's/^#   /  /'
      ;;
    *) die "unknown subcommand: $cmd (try --help)" ;;
  esac
}

main "$@"
