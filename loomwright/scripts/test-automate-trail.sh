#!/usr/bin/env bash
# test-automate-trail.sh — self-tests for automate-trail.sh (the `/automate`
# engine's post-park lifecycle mutators), dispatched via automate-helpers.sh.
# Fixtures: a bare repo as `origin`, a primary clone, and a STUBBED `gh`
# (LOOMWRIGHT_GH_BIN) that answers `pr list` / `pr view` / `pr create` from files
# and logs its argv. Nothing real is pushed or merged. Exit 0 = all pass.
# Layout: the legs live in test-automate-trail.d/ and run in three pool groups (TAT_GROUPS below,
# part-groups-lib.sh): group 1 here, groups 2 and 3 from test-automate-trail.2.sh / .3.sh. `--all` runs
# every part in one process.
#
# Part A legs:
#   S. sidecar-check — three negatives (v2 REVIEW_HEAL_RESULT missing `rounds`,
#      one carrying `ready_sha`, a SUPERVISOR_RESULT whose risk_classification
#      lacks `reasons`) + a non-canonical channel + the positive control (the
#      committed item-10 sidecars, d8662b3, copied verbatim into this file).
#      Since automate-followups/20 the item-10 SUPERVISOR_RESULT FAILS (its
#      `ground_truth` lacks `checked` — the #311 shape); SN legs add one negative
#      per nested object / list item (missing required key, non-schema key, wrong
#      shape), valid nested sidecars of both kinds as positives, and a mutation
#      control: with the NESTED loop disabled every SN negative reads `ok`.
#      The skip form ({checked: false, status: skipped|unverified}, counts
#      omitted) passes; three skip-rule mutants (off / ignores checked / also
#      excuses checked) each turn the leg they target red.
#   D. dispatcher — automate-helpers.sh --help lists the three rows and the
#      header names the carve-out; sidecar-check/trail-pr dispatch.
#   T. trail-pr — commits ONLY trail paths (stray untracked + unrelated modified
#      tracked file absent), ledger = base + this run's lines only, failing
#      sidecar excluded + named, re-run opens no second PR, no-diff re-run
#      skips, a changed re-run pushes fast-forward to the same PR, gh failure /
#      gh absent / missing run file ⇒ one skipped line + exit 0, no worktree
#      leaked, never run-lock.sh / gh pr merge / force push; a gated mutant
#      (explicit add → `git add -A`) turns the stray-file assertion red.
#   M. post-merge pull (decision 4) — trail PR squash-merged into the fixture
#      remote ⇒ plain `git checkout main && git pull` succeeds with the live run
#      file and the ledger's other-run lines surviving as local modifications.
#   O. crash-recovery orphan — a remote chore/<run_id>-trail-<n> with no PR is
#      REUSED (no trail-<n+1>), with and without a new change, and exactly one
#      PR is opened for it.
#   U. PICK-time trail-unstage — after trail-pr the trail paths are staged and
#      recorded (gitignored `<run_id>.trail-staged`); trail-unstage clears the
#      index (working copies untouched), then `checkout -b` + `add new.txt` +
#      plain `git commit` holds exactly new.txt; re-run / missing run file skip.
#   B2. park → PICK un-stage → next park (pushed, and the no-diff skip) re-stages
#      EVERY path the reused trail PR carries, from the trail-branch tip (a live
#      local edit stays unstaged; no duplicate record lines); after the owner
#      merges it, a hand `git checkout main && git pull` succeeds. trail-unstage
#      clears a recorded path that is no longer a candidate.
#   V0. portable 3.2 parse guard — a static scan (any bash) for an apostrophe
#      in a heredoc body opened inside `$(` (the 866529f trap), with a
#      mutation control; carries the guard where leg V has no 3.x binary.
#   V. bash 3.2 — `/bin/bash -n` (when it is 3.x) on both new scripts, the helper
#      and this file; sidecar-check / trail-pr / trail-unstage / closeout run
#      with a 3.2 `bash` first on PATH, so the child is not a Homebrew bash.
#   K. SKILL text — trail-after-merge (v15.114.2): trail-pr runs only in
#      closeout (after its merge gate), at `## Status: done` and on a
#      skip/abandon check-off (each before the lock release); NO park path
#      (awaiting_merge/escalated/rate_limit/drain_died/token_ceiling/
#      limit_reached) calls it; old heading referenced nowhere.
#   SG. standalone guard (issue #994; runs in group 1 and --all) — SG1 static: no part opens a
#      ( / $( cd "…" group that runs on after a failed cd (end of line, `;`, or `&&` with a `;`
#      before the group's `)`), with a planted-shape control; SG2: each part's first command is the
#      exact guard, and each, run on its own from a scratch checkout holding sentinel
#      .supervisor/automate/ files, exits 2 naming this file and keeps the sentinels; SG3: a cd group with
#      an empty or missing target runs nothing (this file's cd refuses an empty operand, which bash 3.2
#      accepts). test-meta-sync.sh's SG4 pins the SG scan, the SG2 check and that cd to its own copies.
#
# Part B legs:
#   C. closeout — squash-merged fixture PR (a new commit on origin/main, not the
#      branch tip): the PR's worktree + local branch removed, an unrelated
#      branch + worktree untouched, main fast-forwarded over trail-pr's staged
#      paths, stamp + `- [x]` (never `# skipped: done`), trail-pr invoked via the
#      dispatcher (spy) under the closeout lock; second run all `skipped`, no
#      mutation/push; a second run AFTER the first run's trail PR merged (its
#      sync moves main) leaves the run file byte-identical, trails `skipped —
#      trail already up to date` and opens no PR (control: `did=1` restored on
#      the synced line ⇒ skip-only Progress lines + a fresh trail PR); guards (tip != headRefOid, dirty worktree salvaged + kept,
#      OPEN, primary dirty outside trail paths, gh absent, missing run file);
#      RECONCILE re-entry (--session-id re-enters `automate:<run_id>`, which
#      survives; without it ⇒ `skipped — run lock held`). After a PICK
#      un-stage over a merged trail PR, closeout's sync still fast-forwards (it
#      re-stages the recorded landed blobs); a no-record control refuses.
#      A head-branch worktree whose HEAD != headRefOid is kept with its
#      gitignored .env intact (matching tip ⇒ removed); a refused pull restores
#      the re-staged index entries (mutant without the restore = control); a
#      Queue item naming a tracked source file is never committed by trail-pr.
#   W. merge watcher — OPEN → MERGED ⇒ one closeout + one notify (pid_source
#      holder_env in the lock meta: the closeout process itself, dead once it
#      exits — run under a live non-shell ancestor whose CLAUDE_PID names it,
#      so neither the ancestor nor the launching session is ever recorded),
#      CLOSED ⇒ `gone` line + no cleanup, lifetime cap,
#      single instance + TERM + dead-pid reclaim, marker gone on every exit;
#      a transient `gh unavailable` closeout skip is retried (one successful
#      closeout + one notify); a terminal guard skip ⇒ Progress line + failure
#      notify, never the success notify. A launch for ANOTHER PR of the same
#      run replaces the live watcher promptly (interruptible nap; Progress line;
#      no notify from the replaced one); a live marker pid that is not our
#      watcher is never signalled (reclaimed as stale); MERGED seen + transient
#      closeout skips until the cap ⇒ failure notify + a Progress line naming
#      the merge and the last skip reason.
#   WE. escalated park (automate-followups/31) — the watcher armed at an
#      `escalated` park closes out on merge; check_red/findings/other/another
#      PR ⇒ no check polling; validation_unrun (af36-remainder/01) ⇒ no polling and
#      never `now mergeable`, even with a green run on the head (E2b);
#      check_pending → green ⇒ one `now mergeable` line +
#      one `automate_escalation_recheck` notify (latched, also across a
#      restart), non-green ⇒ one `still failing … rerun: gh run rerun <id>
#      --failed`; check_red_unrelated reports only at a NEWER attempt; the
#      check-runs API path when no run id (E6b: a spaced matrix name, V5); a same-PR double arm keeps ONE
#      watcher (already-running line, first pid alive, marker pid unchanged,
#      one closeout) with a valid mutant deleting that branch; static scan: no
#      executed gh run rerun / gh pr merge / git push. Review iteration 1: a
#      recorded sha that is not the PR head ⇒ silent; closeout clears the line
#      (idempotent); another rollup check pending/red/unreadable, or a run view
#      without headSha ⇒ no 'now mergeable'.
#      Review iteration 2: the AC9 re-park flow (line dropped by `running`, a
#      fresh check_pending line, `already running`) ⇒ the kept watcher reports
#      once (content-keyed latch; mutant restoring the permanent latch fails);
#      a restart over the same line never re-reports.
#      Review iteration 3 (E14): a re-park recording a newer attempt, then a
#      still newer failing attempt ⇒ a SECOND still-failing line (the restart
#      latch is the reported-line sidecar, keyed on item + PR + line content);
#      the same line across a restart, or another item's sidecar ⇒ as keyed;
#      mutant restoring the whole-run-file search fails.
#   E. evidence-gated stamps (decision 2) — a sentinel-led done /
#      done_with_escalation requirement stamp (and a done/ brief's Outcome PR)
#      rides only when its PR reads MERGED: OPEN, CLOSED, gh failing, a stamp
#      naming no PR ⇒ excluded + named; unstamped ⇒ committed with no gh call;
#      a skipped item's done stamp for a CLOSED PR ⇒ excluded; a mutant without
#      the _evidence_gate call commits the OPEN-PR stamp (control).
#   D3. checkout contract re-examined for trail-after-merge (decision 3), from
#      closeout's own trail (primary on main): (i) trail-unstage still needed
#      (control: the next commit sweeps the run file); (ii) _stage_tip still
#      needed for the owner's hand pull (control: neutered ⇒ refuses); (iii)
#      the .trail-staged re-stage still needed for closeout #2's sync after a
#      PICK un-stage (control: no record ⇒ refuses). All KEPT.
#   G. PICK-time trail gate — an open trail PR ⇒ PARK naming it, primary
#      untouched (control: the OPEN filter dropped ⇒ clear), plus the #345/#347
#      incident reproduced without the gate (next branch BEHIND); a merged trail
#      PR ⇒ clear + sync, next branch carries it and holds only its own file
#      (control: sync removed ⇒ BEHIND); CLOSED / other run / non-numeric suffix
#      ⇒ clear; gh list failing / gh absent / missing run file ⇒ PARK, exit 0.
#   K. SKILL text (Part B) — watcher named, §6 step 1 closeout --session-id
#      before PICK, decision-9 grep clean, commands/automate.md surface.
#   DS. done stamp only post-merge (automate-followups/37) — a requirement at
#      `## Status: pending` after Phase 4.5 (its step-2.5 stamp block, if any,
#      applied) + closeout with the PR OPEN is byte-identical; MERGED ⇒ exactly
#      one closeout-printf block and the first `## Status:` line rewritten to done + its
#      PR; the self-heal skill instructs no stamp; DS4: a `## Status: brief-shipped`
#      requirement + MERGED ⇒ the done block is appended below the kept brief-shipped
#      heading (byte for byte); DS5: only explicit pending/ready headings are rewritten;
#      DS6: the first-line readers and trail-pr's gate over a stamped file; mutation
#      control. BF: backfill-requirement-headings.sh, dry-run unless --apply.
#   NT. closeout --no-trail (automate-followups/38) — the same steps, run file
#      and requirement bytes as plain closeout, no trail-pr (spy), classified
#      `complete`; OPEN ⇒ nothing; the --auto-merge SYNC close-out (pending
#      requirement ⇒ one done block, one `- [x]`, no trail PR, trail-gate
#      clear); the strict sentinel guard (quoted ⇒ stamps; real block ⇒
#      skipped); SKILL / --help / command wiring.
#   SW. sweep (af/39a) — branches: MERGED at the tip ⇒ would-remove / removed;
#      moved tip, newest OPEN, CLOSED unmerged, no PR, gh failure, unparseable ⇒
#      `sweep: kept branch`; current / base / held-in-a-kept-worktree never cost a
#      gh call, and a removable worktree + its branch cost ONE gh read in total
#      (SW8, the per-run memo). Worktrees (judged first): clean merged sibling (a path with a
#      space) and a worktree-audit `created` path ⇒ removed after its 3 gitignored
#      entries land byte-identical under <salvage>/ignored/; dirty, detached,
#      live-process cwd (stubbed lsof; real lsof when it can see a child), lsof
#      absent/failing, forced copy failure ⇒ kept; app (`kept app`, clean+merged,
#      still present after --apply), lane (`use lane-remove`), other (`origin
#      unknown`). Dry run: `git worktree list --porcelain` + `git branch -v`
#      checksum unchanged, no salvage written. Exit 0 and ONE last summary line
#      everywhere. closeout 3a: the same --ignored gate (2 entries salvaged; a copy
#      failure keeps it in the `skipped — kept worktree …` form closeout-classify
#      reads). F1 carries the finalize-empty run-end line (one, after the trail
#      line). Review fixes: a gitignored `.env` (no salvage list covers it) ⇒
#      `kept worktree <p> — unsalvaged ignored content: .env` in the dry run AND
#      under --apply (the secret intact), while only allowlisted `node_modules/` ⇒
#      removed; a non-ASCII worktree path (`proj-café`) whose live cwd lsof prints
#      escaped (stubbed C-locale n-line; real lsof under `env -u LANG -u LC_ALL -u
#      LC_CTYPE` when it can see a child) ⇒ kept, liveness unverifiable, the dir
#      remains. SW7: gitignored content the coverage check cannot list, a failing
#      `git status`, a refused `git worktree remove` ⇒ kept (never read as clean or
#      removed). SWU: an unresolvable base branch ⇒ the ONE line `sweep: summary —
#      skipped: base_branch_unresolved`, nothing removed, no PR read. Pin mutations
#      (SWM), each observed RED — one per `sw_mutant <name>` call in
#      test-automate-trail.d/06-sweep.sh, in its order (that file is the authority;
#      regenerate this list from it): `tip` (tip comparison deleted), `app` (the app
#      worktree-root exclusion deleted), `verdict` (the sweep salvage verdict
#      ignored; non-root only), `coverage` (the coverage check ignored), `unverif`
#      (the fail-closed unverifiable arm deleted), `gitstatus` (a failed git status
#      read as clean), `rmrefused` (a refused remove reported as removed), `bytes`
#      (the escaped-byte check deleted), `prcache` (the per-run gh memo deleted),
#      `coverdict` (the closeout 3a salvage verdict ignored; non-root only),
#      `unresolved` (the unresolved-base branch returns 1 without its summary line).
#   CW. the merge watcher → closeout-settle (07-closeout-settle-watcher, group 3): every
#      fixtures/closeout-leftover/cases.tsv row through the real watcher under --cleanup auto and
#      its default (ask) — cleaned, or recorded in the <run_id>.closeout-leftover marker and named
#      in its Progress line + notify; an invalid / valueless --cleanup is ask; ## Current not done
#      ⇒ no marker; a mutation control (--record-marker deleted ⇒ nothing recorded).

. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/hermetic-test-env.sh"
. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/wait-lib.sh"   # bounded condition waits (iq02 T07)
set -uo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
H="$HERE/automate-helpers.sh"
T="$HERE/automate-trail.sh"

# ---- pool groups (part-groups-lib.sh) ---------------------------------------
# One process ran every part in ~700 s quiet, 78 % of run-self-tests.sh's 900 s per-test cap, and hit it
# under load (2026-11-02). The pool now runs the parts as groups, concurrently: group 1 from this file,
# group <g> from test-automate-trail.<g>.sh (which only execs `--group <g>`). TAT_GROUPS is the ONE
# map; a part in no group, a missing / extra pool entry or an unknown argument fails here, before any
# setup. `bash test-automate-trail.sh --all` still runs every part in one process.
# Rebalanced 2026-12-11 to ~150 s a group on a quiet CI runner (its `(part X: Ns)` lines): group 2 took 343 s and
# group 3 215 s, so 04-watcher-branch-mode and 05-finalize-closeout-others were each split in two (04b-watcher-
# escalated, 05b-closeout-others; what both halves read moved into 00-shared.sh).
# usage: test-automate-trail.sh [--group <g> | --all]
TAT_PARTS="01-sidecar-trail-pr 02-closeout 03-stamps-gate 04-watcher-branch-mode 04b-watcher-escalated 05-finalize-closeout-others 05b-closeout-others 06-sweep 07-closeout-settle-watcher"
TAT_GROUPS="1=01-sidecar-trail-pr,03-stamps-gate 2=02-closeout 3=04-watcher-branch-mode,07-closeout-settle-watcher 4=04b-watcher-escalated,06-sweep 5=05-finalize-closeout-others 6=05b-closeout-others"
. "$HERE/part-groups-lib.sh"
pg_select "$HERE/test-automate-trail.sh" "$TAT_PARTS" "$TAT_GROUPS" "$@" || exit 1
set --
echo "== test-automate-trail: $PG_LABEL =="

pass=0; fail=0
# A shadow tally the summary cross-checks: a leg that reuses `pass`/`fail` as a loop
# variable clobbers the counter silently (CL5's `for pass in 1 2` once printed
# '40 passed' for 504 ok lines). The `_tally_` prefix keeps it out of any leg's namespace.
_tally_ok=0; _tally_no=0
ok() { echo "  ok: $1"; pass=$((pass+1)); _tally_ok=$((_tally_ok+1)); }
no() { echo "  FAIL: $1"; fail=$((fail+1)); _tally_no=$((_tally_no+1)); }

TOP="$(mktemp -d "${TMPDIR:-/tmp}/test-automate-trail.XXXXXX")"
TOP="$(cd "$TOP" && pwd -P)"
cleanup_all() { rm -rf "$TOP"; }
trap cleanup_all EXIT
# TB — automate-trail.sh as ONE file: the entry point's own _trail_bundle expansion (each
# automate-trail.d/ module inlined at its source line, automate-speed/19). Every TEXT read of the
# script below — a sed/awk/grep mutant source, its cmp -s gate, a static scan, a parse check —
# reads TB, so it still finds the moved code and a mutant written from it is self-contained; every
# RUN still runs the real entry point $T. Named automate-trail.sh so a basename in a leg label is
# unchanged. Fails the whole suite if the bundle cannot be built.
mkdir -p "$TOP/bundle"; TB="$TOP/bundle/automate-trail.sh"
eval "$(awk '/^_trail_bundle\(\) \{$/,/^}$/' "$T")"
_trail_bundle "$T" > "$TB" && [ -s "$TB" ] || { echo "  FAIL: could not build the automate-trail.sh bundle"; exit 1; }
# The automate-loop skill and /automate's command body are split indexes (parallel-automate/22): the SKILL
# text legs read the skill's documented-order assembly (index segments + split files), and the absence
# scans read the command body's assembly too, so text moved into a split file stays covered.
ASM="$HERE/fixtures/automate-loop-split/assemble.sh"
SKILL="$TOP/automate-loop-skill.md"; bash "$ASM" "$HERE/../skills/automate-loop/SKILL.md" "$SKILL" || no "cannot assemble skills/automate-loop/SKILL.md (index + split files)"
CMD_ALL="$TOP/automate-command-all.md"; bash "$ASM" "$HERE/../commands/automate.md" "$CMD_ALL" || no "cannot assemble commands/automate.md (index + split files)"

# ---- stub gh ---------------------------------------------------------------
STUBBIN="$TOP/bin"; mkdir -p "$STUBBIN"
cat > "$STUBBIN/gh" <<'STUB'
#!/usr/bin/env bash
# Stub gh: state lives in $GH_STUB_DIR (prs.json = array of {number,url,state,headRefName}).
set -u
d="$GH_STUB_DIR"; echo "$*" >> "$d/argv.log"
[ -f "$d/prs.json" ] || echo '[]' > "$d/prs.json"
case "${1:-} ${2:-}" in
  "pr list")
    [ -f "$d/pr-list-fail" ] && exit 1
    cat "$d/prs.json"; exit 0 ;;
  "pr create")
    [ -f "$d/pr-create-fail" ] && exit 1
    head=""; while [ $# -gt 0 ]; do [ "$1" = "--head" ] && head="${2:-}"; shift; done
    n=$(( $(jq 'length' "$d/prs.json") + 100 ))
    url="https://github.com/acme/widgets/pull/$n"
    jq --arg h "$head" --arg u "$url" --argjson n "$n" '. + [{number:$n,url:$u,state:"OPEN",headRefName:$h}]' "$d/prs.json" > "$d/prs.tmp" && mv "$d/prs.tmp" "$d/prs.json"
    echo "$url"; exit 0 ;;
  "pr view")
    # pr-view-fail: every call fails, its content on stderr (an empty file = no stderr);
    # pr-view-fail-count: the next <n> calls fail with pr-view-fail-msg on stderr.
    [ -f "$d/pr-view-fail" ] && { cat "$d/pr-view-fail" >&2; exit 1; }
    # pr-view-nostate: exit 0 with a JSON document carrying no .state (and a stderr note)
    [ -f "$d/pr-view-nostate" ] && { echo 'warning: partial response' >&2; echo '{}'; exit 0; }
    if [ -s "$d/pr-view-fail-count" ] && [ "$(cat "$d/pr-view-fail-count")" -gt 0 ]; then
      echo $(( $(cat "$d/pr-view-fail-count") - 1 )) > "$d/pr-view-fail-count"
      cat "$d/pr-view-fail-msg" >&2 2>/dev/null; exit 1
    fi
    key="${3:-}"
    # state-seq: one state per `pr view <url>` call, persisted into prs.json
    # (drives the merge watcher's OPEN → MERGED flip).
    case "$key" in https://*)
      if [ -s "$d/state-seq" ]; then
        nxt="$(head -n1 "$d/state-seq")"; tail -n +2 "$d/state-seq" > "$d/seq.tmp"; mv "$d/seq.tmp" "$d/state-seq"
        jq --arg h "$key" --arg s "$nxt" 'map(if .url == $h then .state = $s else . end)' "$d/prs.json" > "$d/prs.tmp" && mv "$d/prs.tmp" "$d/prs.json"
      fi ;;
    esac
    jq -e --arg h "$key" '[.[] | select(.headRefName == $h or .url == $h)] | last' "$d/prs.json" || exit 1
    exit 0 ;;
  "pr merge") echo "MERGE_CALLED $*" >> "$d/merge.log"; exit 0 ;;
  "run view"|"api "*)
    # automate-followups/31 settle re-check: run-seq / api-seq hold one JSON
    # document per line, popped per call (the last line is sticky). Absent ⇒
    # the stub's old silent `exit 0`, so no earlier leg changes behavior.
    if [ "${1:-}" = run ]; then sq="$d/run-seq"; else sq="$d/api-seq"; fi
    [ -f "$sq" ] || exit 0
    [ -f "$sq-fail" ] && exit 1
    if [ "$(wc -l < "$sq" | tr -d ' ')" -gt 1 ]; then
      head -n1 "$sq"; tail -n +2 "$sq" > "$sq.tmp"; mv "$sq.tmp" "$sq"
    else cat "$sq"; fi
    exit 0 ;;
  "auth status")
    # auth-fail-once: one transient `gh auth status` failure (closeout's gh guard)
    if [ -f "$d/auth-fail-once" ]; then rm -f "$d/auth-fail-once"; exit 1; fi
    exit 0 ;;
esac
exit 0
STUB
chmod +x "$STUBBIN/gh"
export LOOMWRIGHT_GH_BIN="$STUBBIN/gh"
export GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@t GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@t

# Committed item-10 sidecars (git show d8662b3:<path>), copied verbatim.
RH_GOOD='## REVIEW_HEAL_RESULT
- schema_version: 2
- decision: READY
- termination_reason: converged
- iterations: 2
- rounds: 2
- fix_cycles: 1
- issues_fixed: 1
- remaining_issues: 0
- pr_url: "https://github.com/vikashruhilgit/loomwright/pull/301"
- notified: false
- channels_scanned: [reviews, reviewThreads, issue_comments, check_outputs]
- checks_waited: [ci, claude-review]
- findings_validated: 1
- findings_dismissed: 0
- sub_floor_fixed: []
- repeat_check_failure: false
- unresolved_bot_feedback: false
- rejected_instruction_like: 0
- checks_untrusted: []
- rules_gate: none'
SUP_GOOD='SUPERVISOR_RESULT:
  schema_version: 1
  task_id: automate-followups-10
  status: completed
  pr_url: https://github.com/vikashruhilgit/loomwright/pull/301
  branch: feature/automate-followups-10-rules-reach-standalone-review
  branch_base: main
  subtasks_completed: 1
  subtasks_failed: 0
  heal_loop_ran: true
  heal_iterations: 2
  heal_decision: PASS
  heal_fixable_issues_fixed: 1
  heal_remaining_issues: 0
  error: null
  summary: "Code Reviewer reads house rules itself (step 4a, Phase 4.5 dedupe); seam test covers the reviewer with D-mut/C-cov/C-mut; v15.113.0. Iter 1 FAIL (HIGH (C) vacuous) → fix 8f0a0ef → iter 2 PASS; 6 below-floor dismissed. red_team_advisory: disabled."
  cost_profile: null
  rubric_score: null
  ground_truth: {status: pass, checks_passed: 2, checks_total: 2}
  risk_classification: {high_risk: true, reasons: ["content: 11 changed line(s) matched *auth*", "path: loomwright/agents/code-reviewer.md matched agents/", "path: loomwright/commands/agent-help.md matched commands/", "path: loomwright/commands/code-reviewer.md matched commands/", "path: loomwright/commands/rules.md matched commands/", "path: loomwright/skills/rules/skill.md matched skills/"]}
  until_mergeable_dispatched: false'

# ---- legs: test-automate-trail.d/<part>.sh (automate-speed/19) ---------------
# The legs moved verbatim, in base order, into test-automate-trail.d/. 00-shared.sh (the fixture builders
# and constants more than one part uses, hoisted from the part that defined them) is sourced in every
# group; each selected part is then sourced BY NAME (never a glob) at top level, so it shares this file's
# setup, stubs, helpers and counters; a missing or unreadable part aborts the suite (exit 1, the part
# named) instead of silently dropping its legs. Part A: 01. Part B: 02–06.
# Each fixture cd group opens `cd "$X" || exit 1`, but bash 3.2 (macOS /bin/bash) treats `cd ""` as a
# successful no-op, so an EMPTY $X ran the group on in the caller's directory (bash 5 refuses it).
# This cd refuses an empty operand on every bash, so `|| exit 1` stops the group (leg SG3).
cd() { if [ "$#" -ge 1 ] && [ -z "$1" ]; then echo "cd: empty directory operand (a fixture path is unset)" >&2; return 1; fi; builtin cd "$@"; }
TAT_D="$HERE/test-automate-trail.d"
# tat_part also records the part, so the summary can check that exactly the selected parts were sourced.
TAT_DONE=" "
tat_part() { [ -f "$TAT_D/$1.sh" ] && [ -r "$TAT_D/$1.sh" ] || { echo "  FAIL: missing test part: test-automate-trail.d/$1.sh"; exit 1; }; [ "$1" = 00-shared ] || TAT_DONE="$TAT_DONE$1 "; pg_tick "$1"; }
tat_part 00-shared;                                                       . "$TAT_D/00-shared.sh"
pg_want 01-sidecar-trail-pr         && tat_part 01-sidecar-trail-pr         && . "$TAT_D/01-sidecar-trail-pr.sh"
pg_want 02-closeout                 && tat_part 02-closeout                 && . "$TAT_D/02-closeout.sh"
pg_want 03-stamps-gate              && tat_part 03-stamps-gate              && . "$TAT_D/03-stamps-gate.sh"
pg_want 04-watcher-branch-mode      && tat_part 04-watcher-branch-mode      && . "$TAT_D/04-watcher-branch-mode.sh"
pg_want 04b-watcher-escalated      && tat_part 04b-watcher-escalated      && . "$TAT_D/04b-watcher-escalated.sh"
pg_want 05-finalize-closeout-others && tat_part 05-finalize-closeout-others && . "$TAT_D/05-finalize-closeout-others.sh"
pg_want 05b-closeout-others         && tat_part 05b-closeout-others         && . "$TAT_D/05b-closeout-others.sh"
pg_want 06-sweep                    && tat_part 06-sweep                    && . "$TAT_D/06-sweep.sh"
pg_want 07-closeout-settle-watcher && tat_part 07-closeout-settle-watcher && . "$TAT_D/07-closeout-settle-watcher.sh"
pg_tick

# ---- SG. a part refuses to run standalone; a fixture cd group stops on a failed cd ----------
# A part run alone (`bash <part>`) has no $TOP / $P, so a `( cd "$P" && a; rm … )` group once ran its
# rm in the caller's checkout and deleted a live /automate run file. Each part's first command is
# the guard naming this runner; each cd group opens `cd "$X" || exit 1`. Group 1 / --all only.
if pg_want 01-sidecar-trail-pr; then
  echo "== SG. parts refuse to run standalone; fixture cd groups stop on a failed cd =="
  # SG1 static — a ( / $( subshell opening with cd "…" then end of line, `;`, or `&&` with a `;` before
  # the group's own `)` on that logical line
  # (backslash-continued lines are joined first). Reads 00-shared plus every $TAT_PARTS entry, by name.
  SG_SCAN='!cont && /^[ \t]*#/ { next }
{ if (cont) buf = buf $0; else { buf = $0; st = FNR }
  if (buf ~ /\\$/) { sub(/\\$/, "", buf); cont = 1; next }
  cont = 0; line = buf; n = length(line); i = 1
  while (i <= n && match(substr(line, i), /\([ \t]*cd "[^"]*"/)) {
    e = i + RSTART - 1 + RLENGTH; tl = substr(line, e); bad = 0
    if (tl ~ /^[ \t]*$/ || tl ~ /^[ \t]*;/) bad = 1
    else if (tl ~ /^[ \t]*&&/) {
      d = 1; q = 0
      for (j = e; j <= n; j++) { c = substr(line, j, 1)
        if (q) { if (c == "\047") q = 0; continue }
        if (c == "\047") q = 1
        else if (c == "#" && j > 1 && substr(line, j - 1, 1) ~ /[ \t]/) break
        else if (c == "(") d++
        else if (c == ")") { d--; if (d == 0) break }
        else if (c == ";" && d == 1) { bad = 1; break } } }
    if (bad) print F ":" st
    i = e } }'
  SGC="$TOP/sg-scan-control.sh"
  printf '%s\n' '( cd "$P" && git checkout -q -- README; rm -f stray.txt )' '  ( cd "$P"' 'x="$(cd "$P" && a >/dev/null; b)"' \
    '(cd "$P"; rm -f x)' '(cd "$P" && bash "$H" trail-pr x)   # a; b' '( cd "$P" || exit 1; rm -f x )' "(cd \"\$P\" && printf ';')" \
      '( cd "$P" \' '  ; rm -f x )' '( cd "$P" && git status \' '  && rm -f x )' '( cd "$P" && a \' '  ; rm -f x )' '(cd "$P"; rm -f y)' > "$SGC"
  sg_ctl="$(awk -v F=control "$SG_SCAN" "$SGC" 2>&1)"
  [ "$sg_ctl" = "$(printf 'control:1\ncontrol:2\ncontrol:3\ncontrol:4\ncontrol:8\ncontrol:12\ncontrol:14')" ] \
    && ok "SG1 control: the cd-group scan flags the seven unsafe shapes (two backslash-continued, reported at their first line) and none of the four safe ones" \
    || no "SG1 control: the cd-group scan read the planted lines as: $(printf '%s' "$sg_ctl" | tr '\n' ' ')"
  sg_hits=""
  for sg_p in 00-shared $TAT_PARTS; do
    sg_hits="$sg_hits$(awk -v F="test-automate-trail.d/$sg_p.sh" "$SG_SCAN" "$TAT_D/$sg_p.sh" 2>&1)
"
  done
  sg_hits="$(printf '%s' "$sg_hits" | grep -v '^$')"
  [ -z "$sg_hits" ] && ok "SG1 no part opens a cd group that runs on after a failed cd (cd \"\$X\" || exit 1)" \
    || no "SG1 cd group(s) that run on after a failed cd: $(printf '%s' "$sg_hits" | tr '\n' ' ')"
  # SG3 an empty or missing cd target stops the group: none of its later commands runs.
  sg_m="$TOP/sg-empty-cd.marker"; sg_x=""
  ( cd "$sg_x" || exit 1; : > "$sg_m" ) 2>/dev/null; sg_rc1=$?
  ( cd "$TOP/sg-no-such-dir" || exit 1; : >> "$sg_m" ) 2>/dev/null; sg_rc2=$?
  if [ "$sg_rc1" -eq 1 ] && [ "$sg_rc2" -eq 1 ] && [ ! -e "$sg_m" ]; then
    ok "SG3 ( cd \"\$X\" || exit 1; … ) runs nothing when \$X is empty or not a directory"
  else
    no "SG3 a cd group ran on after a failed cd: empty rc=$sg_rc1, missing-dir rc=$sg_rc2, marker $( [ -e "$sg_m" ] && echo written || echo absent)"
  fi
  # SG2 the incident replayed — each part run on its own from a scratch checkout holding sentinels.
  SGX="$TOP/sg-checkout"; mkdir -p "$SGX/.supervisor/automate"; git init -q "$SGX"
  printf 'sentinel run\n' > "$SGX/.supervisor/automate/sentinel-run.md"
  printf '{"sentinel":true}\n' > "$SGX/.supervisor/automate/sentinel.next-step.json"
  # The exact guard (AC1) must be a part's first command, within its first 15 lines, BEFORE the part is
  # run: an unguarded part run standalone is the incident itself, so it is reported red, never run.
  SG_GUARD='declare -F tat_part >/dev/null && [ -n "${TOP:-}" ] && [ -d "$TOP" ] || { echo "${BASH_SOURCE[0]##*/}: run via test-automate-trail.sh, never standalone (its fixtures need the suite'"'"'s \$TOP)" >&2; exit 2; }'
  for sg_p in 00-shared $TAT_PARTS; do
    if [ "$(awk 'NR > 15 { exit } /^[ \t]*(#|$)/ { next } { print; exit }' "$TAT_D/$sg_p.sh")" != "$SG_GUARD" ]; then
      no "SG2 $sg_p.sh: the standalone guard is not its first command within its first 15 lines — not run standalone"
      continue
    fi
    sg_err="$(cd "$SGX" || exit 1; env -u TOP -u P -u FX bash "$TAT_D/$sg_p.sh" </dev/null 2>&1 >/dev/null)"; sg_rc=$?
    sg_want="$sg_p.sh: run via test-automate-trail.sh, never standalone (its fixtures need the suite's \$TOP)"
    if [ "$sg_rc" -eq 2 ] && [ "$sg_err" = "$sg_want" ] \
       && [ "$(cat "$SGX/.supervisor/automate/sentinel-run.md" 2>/dev/null)" = "sentinel run" ] \
       && [ -f "$SGX/.supervisor/automate/sentinel.next-step.json" ]; then
      ok "SG2 $sg_p.sh run standalone exits 2 naming test-automate-trail.sh; the scratch sentinels are kept"
    else
      no "SG2 $sg_p.sh run standalone: rc=$sg_rc stderr=$(printf '%s' "$sg_err" | head -n 3 | tr '\n' '|') sentinels: $(ls "$SGX/.supervisor/automate" 2>/dev/null | tr '\n' ' ')"
    fi
  done
fi

[ "$TAT_DONE" = "$PG_SEL" ] || no "parts sourced ($TAT_DONE) differ from the parts selected ($PG_SEL): a TAT_PARTS entry has no source line"
if [ "$pass" != "$_tally_ok" ] || [ "$fail" != "$_tally_no" ]; then
  echo "  FAIL: summary counter clobbered — pass=$pass vs $_tally_ok ok lines, fail=$fail vs $_tally_no FAIL lines (a leg reused pass/fail as a variable)"
  fail=$((_tally_no+1)); pass=$_tally_ok
fi
echo
echo "test-automate-trail ($PG_LABEL): $pass passed, $fail failed"
[ "$fail" -eq 0 ]
