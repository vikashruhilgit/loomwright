#!/usr/bin/env bash
. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/hermetic-test-env.sh"
. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/wait-lib.sh"   # bounded condition waits (iq02 T07)
# test-automate-lanes.sh — hermetic self-tests for automate-lanes.sh (parallel-automate/05, lane
# lifecycle). Fixture: a bare fake origin + a "primary" clone of it holding two items and a parent run
# file, all under one mktemp dir. `claude` is a PATH stub that records argv / env / stdin and prints
# stream-json; `gh` is a PATH stub that fails the test if called; meta-sync / setup-memory /
# automate-helpers / machine-load are stubbed through the script's seams. No network, no real claude.
#
# Groups: A create (AC1) · B leftover salvage · C meta pull failure · D hook merge · E init-check (AC12)
#   F launch authority / regime / host denial · G admission (AC10 launch-hold half) · H launch shape
#   I checksum + mutation control (AC16) · J relay hook (AC6) · K lane-answer (AC6) · L .died marker
#   M liveness + pick-guard (AC12) · N lane-remove refusals (AC3) + mutation controls (AC16)
#   O lane-info · P branch-check · Q lane-status classification (AC7) · R lane-status --json (AC8)
#   S keep-awake · T --watch + lane-feed · U merge-readiness (AC9) · V --leaks / --resources / --tokens
#     (V15-V20: the merge-watch section reads live watchers from their markers — a process that only NAMES
#     the script is no leak, + mutation control; a v1 snapshot section is not compared)
#   W drain-round-1 hardening: one-call token total (D8) + mutation control · trailing value flags
#     exit promptly · unpushed count unreadable refuses + mutation control · lock holder records
#     (dead holder reclaimed, live holder waited on, foreign lock never unlocked, holder-less lock
#     reclaimed) · two concurrent launches spawn once · multiSelect labels containing commas ·
#     lane-remove --stop refuses before stopping + mutation control
#   X relay hook from a linked worktree of the lane (git common dir; older git) + mutation control
#   Y lane-convert-ready: refusals, convert + single-path push, idempotent re-run, failed push, removal
#   Z Validation 4/5 fixes (parallel-automate/23): F5 readiness report · F9 leak check after removal ·
#     F1 snapshot before the lane table · F10 no absolute path / real state · F4 resume in the last
#     session · F2 HELD answer kept + delivered under an owner command · F11 gated wave-end push + ABANDONED
#   AA Validation 4/5 fixes B (parallel-automate/24): F6 lane-park-notify (truthful per-channel delivery)
#     · F8 real transcript usage ⇒ non-zero lane TOTAL + a ceiling-check PARK · F12 lane-feed --follow leaves
#     no pipeline behind on TERM / HUP / INT, and no process naming the suite dir outlives the suite
#   AB merged lane close-out (automate-followups/38): lane-convert-ready runs `closeout --no-trail` inside
#     the lane on its awaiting_merge re-run only (OPEN ⇒ nothing written; MERGED ⇒ stamp + check-off +
#     done/awaiting_go, pushed), a done/awaiting_go re-run retries only the pushes, leftover / no-pr / mode off
#   AC a lane whose run wrote an Orchestrator task plan: the wave-end exact list carries it (a done-headed
#     *-plan.md never), the re-run names the state it reads, lane-remove removes with no hand push + mutation
#     (parallel-automate/21 A1: in branch mode the merged re-run also finalizes, so AB3f/AB3g/AB4b read the
#     finalized state — `pause_reason: null`, `## Status: done`; the done/awaiting_go re-run is AE4c)
#   AD fleet operations Part B (parallel-automate/21): lane-create carries the resolved policy into lane.json
#     (null without one), relay-hook applies a policy answer (source policy) or defers exactly as before,
#     lane-status policy digest + --inbox
#   AE lane-convert-ready finalizes a closed-out lane in branch mode (A1); mode off skips finalize
#   AF fleet-closeout: stepwise, idempotent wave close (A2) — backstop, check-off, sync, removal, lanes dir,
#     leaks, main health, lock release; gone / meta-push-failed are the human's; a failed pull stops it;
#     AF6c-AF6g a meta-push-failed marker from a scrub refusal that now re-scans clean is retried through the
#     backstop (marker gone, lane closed out and removed); a path still hitting stays the human's; AF6h-AF6j a
#     retry that lands on a lane still not closed out runs lane-convert-ready ONCE that pass (not-finalized line);
#     AF3m-AF12 the Queue-empty parent finalize (done + wave line cleared + one trail-pr, skipped on a
#     re-run, never with an item left, FAILED write still releases the lock, mode off unstages) + mutation
#   AH lane-wait: the coordinator's lane watcher — events, seen ledger (prune / keep), timeout, idle,
#     usage, read-only toward lanes; AH15 its liveness marker (written, handed over to a second watcher,
#     removed only by its owner, absent on the idle paths); AH16 _lanes_quick_state (the Stop hook's
#     classifier) agrees with lane-status on every live / attention state of the fleet; AH17 an owner's
#     `automate-queue.sh add` (a `queue-add:` Progress line) is a `queue` event, reported once, idle or not
#   AI gate opt-out carry (lane-guardrails part 3): the FACT recorded coordinator-side at first launch,
#     every resume path refused without it (exit 3, no spawn, nothing in the lane), lane-answer keeps the
#     validated answer pending, --without-gate-optout resumes without it and clears the fact, never added
#   AG wave-plan is READ-ONLY (A4: refs + tree byte-identical) + mutation control; the A3/A4 static guards
#     (no executable merge / push / gate-eval) + mutation control; A5 no sequential caller
#   AK a lane whose worker filed a proposed/ requirement draft (wave W4): the wave-end exact list carries
#     it (a done-headed proposed/ file never), the lane is removable with no hand push; lane-remove's
#     unpushed-metadata refusal — and so fleet-closeout's waiting line — names the paths + two mutations
#   AJ lane timeline: the seven steps from `## Progress` + Supervisor state (pick-guarded), boundaries,
#     current-step state per lane state, a park before the drain stays on the step reached (L5 Launch Pad
#     blocked, unpinned wordings, the pinned no-PR status_reason line) + mutation controls, the JSON fields
#     and the plain steps line; `waves` from the
#     parent run file's wave-build records (undated hand line, colon inside the parenthetical)
#   E7-E9 init-check single-lane mode: branch mode required for N = 1 (fail CLOSED), no mode read for N > 1
#   SL single-lane mode `--parallel 1` (twin-remediation/08b): lane.json single_lane (first leg) · lane-park seam ·
#     fresh lane numbers 1..99 · whole-run token ceiling · lane-remove / fleet-closeout `fleet closeout: <lane>
#     tokens TOTAL=<n>` line (before the removal) · lane-drain-check (dispatch marker by the dispatcher's own
#     PR_HASH block, owned drains after the LAST picked — timestamp optional, colon form tolerated — config
#     backup, unknown) · both tokens-line readers take an optional timestamp · current-set's single_lane
#     refusal · the merge watcher's documented launch line outlives its parent + a nohup mutation control
#   AL validation-gate (af36-remainder/01): the #402 replay (pa/16's bullet Validation + PR #402's body,
#     both fixtures under fixtures/validation-gate/) ⇒ unrun; evidenced ⇒ ok; no running-system step ⇒
#     none; unreadable PR body / item ⇒ unrun; "Not verified" heading ⇒ NOT-RUN; FAIL ⇒ unrun; the owner
#     waiver (counted only for its item, after the last `picked <item>`) + its refusals; a `|`-bearing title is a legal
#     `current-escalation --check`; ONE shared reader; AC9 mutation control (unconditional ok ⇒ AL1 red);
#     fence-aware PR-body + item scans, a "running system" title outranking the repro rule, and evidence
#     attributed to the step (not-run line, bold pseudo-heading, sibling bullet, next paragraph) — AL11–AL16;
#     a not-run statement on any non-fenced line, an anchored step's intro paragraph, and no title-keyed
#     evidence for a title two entries share — AL17–AL19, U13c; an anchored passage crossing a paragraph
#     break only via an intro line ending in `:`, the wider not-run vocabulary — AL20–AL20g; a waiver
#     bound to its item (named in the line, refused for any item but the last picked) — AL7h–AL7m;
#     `* ` / `+ ` / `N) ` entries parse like `- ` / `N. `, a section that exists but parses to no entry
#     reads `unrun` (never `none`) with its own mutation control, and the not-run vocabulary matches
#     whole phrases only ("not running hot" stays PASS) — AL22–AL22h
#   AM superseded lane questions (L8, 2026-10-16): the lane abandons toolu_s1, re-asks toolu_s2 ⇒ s1 moves to
#     questions/superseded/ naming s2 + one lane ## Progress line, lane-answer / --deliver-pending refuse s1 by
#     name, the resume re-fire of s2 supersedes nothing, 0 pending and the lane reads its park + mutation control
#   AN phase sessions (automate-speed/09, fresh session per phase): the suite-top unset clears an ambient
#     LOOMWRIGHT_PHASE_DIR / LOOMWRIGHT_RUN_LOCK_SESSION_ID (AN0b, AN0c); phase-check ok / unavailable + mutation;
#     phase-launch BLOCKED without an owner command (no process) + mutation; the launch shape (lane flag list
#     + --settings relay hook only, cwd = checkout, LOOMWRIGHT_PHASE_DIR / LOOMWRIGHT_RUN_LOCK_SESSION_ID set,
#     holder pin unset); a phase question inside a LANE clone lands in the phase dir, never the lane inbox
#     (+ mutation: phase branch deleted ⇒ `{}` and no file); phase-wait question (5) → phase-answer
#     refusals + BLOCKED → resume of the SAME session → done (0); running (3) / died (6); a lane spawn
#     strips both phase variables + one mutation each; AN24-AN31 (pr-claim 03) the claim holder in every session
#     env (a phase the run file's claim_holder, a lane its OWN, out of scope none), the claim's core settings
#     inherited (the stub's CLAIMENV / STUB_ENV_NAMES lines), a lane's gate park run in the lane's env (the
#     inherited on-park hook as the lane's holder; no hook ⇒ release, then label) + one mutation per launcher
#   EV the Validation reader's evidence files (automate-lanes.d/evidence.sh): a step a READABLE PR body leaves NOT-RUN
#     reads PASS only from the item's declared `Verdict: PASS for <item-stem> Validation <n>` line (unlabelled: only in a file the PR ADDED) + fenced output in a [<pkg>/]docs/evidence/*.md
#     file the PR adds or changes (read at its head; <pkg> one top-level dir, EV15); FAIL words in output never decide a declared step; a body
#     PASS / FAIL is final with no extra gh call; lane-readiness reads the same rows; unchanged / undeclared /
#     not-a-pass / no-output files; every unreadable read fails CLOSED with the reason (an unreadable body is never
#     looked up: a file cannot lift a step the body might FAIL); the remedy names the
#     evidence file, never the PR body; one mutation control per Pin mutations row of the brief
#   SC scope-outside (lane-scope-regate Part A, automate-lanes.d/scope.sh): a brief's paths outside its item's
#     Touches — outside / inside / unknown / unreadable (fail CLOSED: every brief path), companions included,
#     changelog.d/ exempt, _lanes_declared's LD_TOUCHES contract kept; one mutation control per Pin mutations row
#   E890 an escalated / failed / drain_died lane whose PR closed unmerged reads `gone` and lane-remove --abandon
#     records + pushes it; OPEN / unreadable keep the park; hand-MERGED reads `merged` naming the park (E890b/c/m2);
#     rate_limit untouched; mutation control; a died lane reads its PR: MERGED ⇒ merged, OPEN ⇒ died unchanged (E890s-u)
#   HM a lane whose PR the owner merged by hand closes out (04): escalated / failed / drain_died parks, a died lane
#     and a stalled one whose PR is adopted from its branch — lane-status merged + reason, ONE hand-merged line
#     (dismissed findings counted), closed out / checked off / removed, the wave lock released; commits the merged
#     head leaves out ⇒ AUT-MERGED hold (marker in the lanes root, lane-status names it), lane-handmerge-decide
#     close ⇒ a verified salvage bundle, then the close-out (the kept branch dropped, closeout re-run); lane-status
#     --json hand_merged closing / held (HM1e, HM3g); the AUT-MERGED markers read leaks: none at wave close (HM5d)
#   HN today's outputs beat a hand merge: OPEN waits, CLOSED is gone, meta-push-failed / closeout leftover markers
#     win; the owner's keep waits (hand_merged kept, its wave stays open — HN9b); decide with no hold,
#     lane-convert-ready without --hand-merged and on an OPEN PR refuse
#   HO the hand-merged fail-closed branches: a merged head the lane clone does not hold ⇒ the second AUT-MERGED
#     hold wording, lane-convert-ready --hand-merged refuses it, close bundles the branch's commits not on origin
#     (HO1-HO5); a failed / headless merged-head read ⇒ `waiting — <lane> hand-merged: <why>` (HO2/HO3); a bundle
#     changed after the decision re-holds (HO6); decide on a PR no longer MERGED refuses (HO7); keep ⇒ waits, then
#     close ⇒ closed out (HO8/HO10/HO13); _lanes_hm_drop keeps the branch when its tip moves / bundle breaks after
#     the gate (HO11/HO12); lane-remove passes an unpushed branch only when the bundle holds every commit (HO9c/HO13b)
#   SJ lane-status JSON for the Orca panel (09-status-json): run_status / active / park_reason / hold / fill on --json, --list
#     [--json] [--root] [--all], --inbox --json, --resources --json — committed goldens under
#     fixtures/lane-status-json/ + the run_status mutation control
#   HS per-lane host state dir (11-lane-host-state): under host mode two lanes of one parent get distinct private
#     <parent>/lane-<lane run id> dirs (launch, relaunch, --continue, phase-launch; never nested), one lane's state write
#     never changes what the other's publish guard resolves, lane-status reads the lane's dir, every unusable dir
#     refuses with no process, host mode off is unchanged — one mutation control per launcher
#   ST a lane's host state dir is fixed for its life (12-lane-host-state-stable): recorded at the first launch
#     (<primary>/.supervisor/automate/<parent>.<lane>.host-state) and reused by --continue / --resume-run /
#     phase-launch from another coordinator session's dir; the launchers seed its state.md (build-state.sh --seed)
#     so a resumed lane's FINALIZE push is allowed while an unrun spawn is still denied; a tampered record or dir
#     refuses; a pre-record lane adopts its newest earlier dir holding a state.md — mutation controls for both
#   MC the connector set (10-mcp-connectors): every phase and lane argv carries the strict-connector flag; the
#     checkout's phase_mcp_servers names its `.mcp.json` connectors (inline, mid-list); a missing name is noted and
#     the session starts; a malformed setting refuses with no process — one mutation control per Pin mutations row
#   CL lane-convert-ready → closeout-settle (15-closeout-settle): every fixtures/closeout-leftover/cases.tsv row as a
#     lane, under --cleanup auto and the default (ask) — cleaned, or recorded in the settle-written marker and named
#     in the last line; an invalid --cleanup is ask, an unknown argument refused; a re-park under auto removes the
#     marker — one mutation control per Pin mutations row
#   TA a typed answer ("Other", 16-typed-answer): lane-answer's `other` beside or instead of `answers` — every refusal
#     (a pick and text on one question, blank, >2,000 characters, not text, unknown question) writes nothing; control
#     characters removed; delivered by relay-hook exactly as a picked label; a HELD one kept and re-validated at
#     delivery; the other validator callers still refuse it — one mutation control
#   LV a running lane's live step and PR (17-live-step-pr, run automate-2026-12-09-005520 L7): the verified live phase
#     session reaches its step; a state whose session id is that phase session's is the item's; the PR from `gh pr list
#     --head <branch>` (the state's branch, else the clone's non-default branch) is a dated Heal start when created at or
#     after the pick — cached, fail SAFE, never a PR from before the pick — two mutation controls; every stand-in the
#     part kills is one process and none, nor a child, outlives the part (LV11) — one mutation control
#   RS lane-launch starts the fleet sampler (19-run-sampler, run automate-2026-12-09-005520 wave 7): every N > 1 spawn
#     runs `lane-sampler.sh --run-scoped` with no coordinator pid; a single lane and an empty seam start none
#   LF why a fill runs fewer lanes than N (20-lane-fill, rolling-pool item 3): `running K of N lanes` and one reason
#     per slot that runs no lane — every lane state, every planner reason, a budget hold, a paused run, the --write
#     record (once), lane-status --json `fill` and the run-end `fill summary:` line
#   OL one item, one live lane (22-one-item-one-lane, run automate-2026-12-17-202218): lane-create's reservation under
#      the lane-table lock (two concurrent creates of one item ⇒ one lane), a live lane / live create / a defer whose
#      overlap still holds refuse; a dead reservation is cleared
#   NQ a lane stopped with no PR is a structured question (23-stop-question, run automate-2026-12-17-202218 L27): the
#      AUT-NOPR row on --inbox, lane-answer <lane> no_pr_stop (Defer / Drop), the Stop hook's one block per stop,
#      nothing decided unanswered — four mutation controls
#   OP a lane whose PR was opened outside its own driver (24-outside-pr, run automate-2026-12-17-202218 L31): with no PR or
#      branch in the run file, the merged PR of the clone's checked-out branch closes the lane out, its Update-branch merged
#      head fetched first; main / the base / a detached HEAD / another branch / a PR before the pick / an open PR stay
#      stalled; a commit really left out still holds (AUT-MERGED) — two mutation controls
#   PE a stopped lane's phase session ends with it (25-stop-ends-phase, run automate-2026-12-17-202218 L35): by
#      lane-remove --stop (removed, or refused with the driver already gone) and by a TERM to the lane wrapper alone;
#      the driver ends first, a refused stop of a running lane touches nothing, a crashed driver's phase runs on, a
#      recycled pid or another lane's phase is never signalled, the lane is continuable — two mutation controls
#   DS an AUT-DISMISS Fix selected answer's picks (21-dismiss-selection, card #243): lane-answer --selection / "selection"
#     / a numbers-only note, checked against the lane driver's own pending draft list; a Fix selected with no picks, a
#     pick out of range, a selection on another label, an unreadable draft list — each refused, nothing written; the
#     answer file records {picks, drafts}, relay-hook annotates them, a HELD one is kept and delivered — one mutation control
set -uo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
S="$HERE/automate-lanes.sh"
# ---- pool groups (part-groups-lib.sh) ----------------------------------------------------------------
# One process ran every part in 782 s on CI (2026-12-09, shard 2/3), 87 % of run-self-tests.sh's 900 s per-test
# cap, before 13-owner-note joined it. Group 2 (08-scope-regate, with its own fixture, and 13-owner-note, which
# reuses that fixture) runs from test-automate-lanes.2.sh, concurrently with group 1. TAL_GROUPS is the ONE map.
# Rebalanced 2026-12-11: group 1 took 551 s on a quiet CI runner and timed out at 900 s on a loaded Mac. What
# more than one group reads (exports, stubs, helper definitions) moved into 00-shared.sh, which every group
# sources first; 03 and 05 were split so only the sections that read 01-create-to-wait's lanes (03b, 05's AJ)
# stay in its group, and the rest run in groups 3-6 (03c split off 03 for the same reason).
# usage: test-automate-lanes.sh [--group <g> | --all]
TAL_PARTS="01-create-to-wait 02-readiness-to-convert 03-fixes-to-finalize 03b-feed-and-policy 03c-closeout-sidecars 04-fleet-closeout-to-optout 05-timeline-and-gate 05b-validation-gate 06-phase-sessions 07-evidence-files 08-scope-regate 09-status-json 10-mcp-connectors 11-lane-host-state 12-lane-host-state-stable 13-owner-note 13b-lane-note 14-scope-question 15-closeout-settle 16-typed-answer 17-live-step-pr 18-per-pr-mode 19-run-sampler 20-lane-fill 21-dismiss-selection 22-one-item-one-lane 23-stop-question 24-outside-pr 25-stop-ends-phase"
TAL_GROUPS="1=01-create-to-wait,02-readiness-to-convert,03b-feed-and-policy,05-timeline-and-gate 2=08-scope-regate,13-owner-note,13b-lane-note,14-scope-question,23-stop-question 3=03-fixes-to-finalize,24-outside-pr,25-stop-ends-phase 4=04-fleet-closeout-to-optout,06-phase-sessions 5=05b-validation-gate,07-evidence-files,09-status-json,10-mcp-connectors,11-lane-host-state,12-lane-host-state-stable 6=03c-closeout-sidecars,15-closeout-settle,16-typed-answer,17-live-step-pr,18-per-pr-mode,19-run-sampler,20-lane-fill,21-dismiss-selection,22-one-item-one-lane"
. "$HERE/part-groups-lib.sh"
pg_select "$HERE/test-automate-lanes.sh" "$TAL_PARTS" "$TAL_GROUPS" "$@" || exit 1
set --
echo "-- test-automate-lanes: $PG_LABEL"
# A failed mktemp must stop the suite: `cd ""` succeeds, so the old one-liner set T to the CWD.
T="$(mktemp -d)" && T="$(cd "$T" && pwd -P)" && [ -n "$T" ] && [ -d "$T" ] || { echo "FAIL - mktemp -d failed"; exit 1; }
BG_PIDS=""
# ere <text> — <text> as a literal extended regex (pgrep / pkill -f take an ERE: an unescaped `+` in
# `tail -n +1` means "one or more spaces", so the literal never matched — parallel-automate/24 F12).
ere() { printf '%s' "$1" | sed 's/[][\.*^$+?(){}|]/\\&/g'; }
# tal_pgrep <path> <ere-before> [<ere-after>] — `pgrep -f` on <ere-before><path, literal><ere-after>: the ONE
# way this suite and its test-automate-lanes.d/ parts find a process by name, so every kill it feeds stays
# inside the suite. <path> must be $T or under it, and $T an existing absolute dir; anything else prints
# nothing and returns 2. An empty $T once made `pgrep -f "_lane-run $T"` read `_lane-run ` and SIGTERM
# every live /automate lane on the machine (test-automate-lanes-standalone.sh pins this).
tal_pgrep() {
  case "${T:-}" in /?*) [ -d "$T" ] || return 2 ;; *) return 2 ;; esac
  case "${1:-}" in "$T"|"$T"/*) ;; *) return 2 ;; esac
  pgrep -f "${2-}$(ere "$1")${3-}" 2>/dev/null
}
cleanup() {
  local p
  rm -f "$T/stub-hold"   # every STUB_MODE=sleep session exits on its own within a second of this
  for p in $BG_PIDS $(tal_pgrep "$T" "_lane-run "); do kill -TERM "$p" 2>/dev/null; done
  for p in $(tal_pgrep "$T" ""); do kill -TERM "$p" 2>/dev/null; done   # safety net only — the AA-F12z leg is the assertion
  rm -rf "$T"
}
trap cleanup EXIT

PASS=0; FAIL=0
ok() { PASS=$((PASS + 1)); echo "ok   - $1"; }
bad() { FAIL=$((FAIL + 1)); echo "FAIL - $1"; [ -n "${2:-}" ] && printf '       %s\n' "$2"; }
check() { if [ "$2" = "$3" ]; then ok "$1"; else bad "$1" "expected [$3] got [$2]"; fi; }
has() { case "$2" in *"$3"*) ok "$1" ;; *) bad "$1" "missing [$3] in [$(printf '%s' "$2" | head -c 600)]" ;; esac; }
hasnt() { case "$2" in *"$3"*) bad "$1" "unexpected [$3]" ;; *) ok "$1" ;; esac; }
# SB — the entry point's own _lanes_bundle expansion of automate-lanes.sh (its automate-lanes.d/ modules
# inlined at their source points: the single file this suite was written against), built ONCE. Every TEXT
# read of the script — each mutant builder (`awk/sed/grep -v … "$SB" > …`), its `cmp -s` gate and the
# static greps — reads $SB; every RUN still runs the real entry point "$S" (a mutant written from $SB is
# one self-contained file, so it runs without a .d dir). Fails the whole suite if it cannot be built.
SB="$T/automate-lanes.bundle.sh"
eval "$(awk '/^_lanes_bundle\(\) \{$/,/^}$/' "$S")"
_lanes_bundle "$S" > "$SB" && [ -s "$SB" ] || { echo "FAIL - could not build the automate-lanes.sh bundle"; exit 1; }

export HOME="$T/home"; mkdir -p "$HOME"
export GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@example.invalid GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@example.invalid
export GIT_CONFIG_NOSYSTEM=1
# The AI group sets the opt-out per command; a pre-set neutral root would beat the location-derived one. The two
# phase variables: a run started from inside a live phase session inherits them, and relay-hook routes every
# question to $LOOMWRIGHT_PHASE_DIR when it is set, so the relay legs would write into that session's REAL phase
# inbox (dismissed-05 F331). Part 06 (AN) sets both per command, never ambiently; its AN0b leg pins this line.
unset CLAUDE_PLUGIN_ROOT LOOMWRIGHT_ROOT LOOMWRIGHT_ALLOW_GATE_CONFIG_EDITS LOOMWRIGHT_PHASE_DIR LOOMWRIGHT_RUN_LOCK_SESSION_ID LOOMWRIGHT_HOST_MODE LOOMWRIGHT_HOST_STATE_DIR

BIN="$T/bin"; mkdir -p "$BIN"
export STUB_LOG="$T/claude.log"; : > "$STUB_LOG"
export STUB_HOLD="$T/stub-hold"; : > "$STUB_HOLD"   # the sleep stub's liveness marker (removed first in cleanup)
cat > "$BIN/claude" <<'EOF'
#!/usr/bin/env bash
if [ "${1:-}" = "--help" ]; then
  if [ -n "${STUB_NO_REGIME:-}" ]; then echo "Usage: claude [options]"; else echo "--permission-prompt-tool --allowedTools --disallowedTools --plugin-dir"; fi
  exit 0
fi
{ printf 'ARGS'; for a in "$@"; do printf ' [%s]' "$a"; done; printf '\n'
  printf 'ENV CEIL=%s CC=%s PID=%s OPTOUT=%s\n' "${CLAUDE_CODE_PRINT_BG_WAIT_CEILING_MS-unset}" "${CLAUDECODE-unset}" "${CLAUDE_PID-unset}" "${LOOMWRIGHT_ALLOW_GATE_CONFIG_EDITS-unset}"
  printf 'HOLDERENV %s\n' "${LOOMWRIGHT_HOLDER_PID-unset}"
  printf 'STDIN %s\n' "$(cat)"; printf 'CWD %s\n' "$PWD"
  printf 'RESUMEPATH %s\n' "${LOOMWRIGHT_LANE_RESUME_PATH-unset}"
  printf 'PHASEENV dir=%s lock=%s\n' "${LOOMWRIGHT_PHASE_DIR-unset}" "${LOOMWRIGHT_RUN_LOCK_SESSION_ID-unset}"
  printf 'CLAIMENV %s\n' "${LOOMWRIGHT_CLAIM_HOLDER-unset}"
  # STUB_ENV_NAMES (part 06, pr-claim 03): a file of variable names — the claim's settings, which the part
  # names, so none is named here — one `SETENV <name>=<value|unset>` line each
  if [ -n "${STUB_ENV_NAMES:-}" ]; then
    while IFS= read -r n; do
      case "$n" in ''|[!A-Za-z_]*|*[!A-Za-z0-9_]*) continue ;; esac
      printf 'SETENV %s=%s\n' "$n" "${!n-unset}"
    done < "$STUB_ENV_NAMES"
  fi; } >> "$STUB_LOG"
# STUB_ARGV_LOG (part 10): this call's argv, one NUL-terminated word each (overwritten per call) — a value holding
# `] [` cannot be told apart on the ARGS line, so the connector legs read argv word by word from here
[ -n "${STUB_ARGV_LOG:-}" ] && printf '%s\0' "$@" > "$STUB_ARGV_LOG"
# STUB_HOOK_INPUT (AN group): stand in for the CLI firing the PreToolUse hook that `--settings` carries —
# run its command with that hook JSON on stdin, in this process's environment, and log its reply.
if [ -n "${STUB_HOOK_INPUT:-}" ]; then
  prev=""; st=""; for a in "$@"; do [ "$prev" = --settings ] && st="$a"; prev="$a"; done
  hc="$(printf '%s' "$st" | jq -r '.hooks.PreToolUse[0].hooks[0].command // empty' 2>/dev/null)"
  printf 'HOOKOUT %s\n' "$( [ -n "$hc" ] && printf '%s' "$STUB_HOOK_INPUT" | bash -c "$hc" 2>&1)" >> "$STUB_LOG"
fi
# STUB_PARK_PR (part 06, pr-claim 03): stand in for the session's own driver parking at its gate — run the claim
# helper's park (STUB_PARK_SH release <pr> --parked) in THIS process's env, so its holder and settings are exactly
# the ones the launch gave the session, and log its result line
if [ -n "${STUB_PARK_PR:-}" ]; then
  printf 'PARKOUT %s\n' "$(bash "${STUB_PARK_SH:?}" release "$STUB_PARK_PR" --parked --reason "${STUB_PARK_REASON:-}" </dev/null 2>/dev/null | tail -n 1)" >> "$STUB_LOG"
fi
if [ -n "${STUB_RESUME_FAIL:-}" ]; then
  for a in "$@"; do [ "$a" = --resume ] && { echo "No conversation found with session ID" >&2; exit 1; }; done
fi
# STUB_INIT_DELAY_S (AN23): the init line lands that many seconds late, as it does behind slow SessionStart hooks
[ -n "${STUB_INIT_DELAY_S:-}" ] && sleep "$STUB_INIT_DELAY_S"
echo '{"type":"system","subtype":"init","session_id":"sess-123"}'
case "${STUB_MODE:-ok}" in
  # sleep: a session that stays live until the SUITE ends — while the hold marker exists (cleanup removes it
  # first), with a 30-min backstop for a suite that was SIGKILLed before its cleanup. Never a fixed lifetime: a
  # `sleep 60` here outlived nothing under load (L2 read `died` by the AH legs, 60+ s after its launch).
  sleep) trap 'kill $! 2>/dev/null; exit 143' TERM
         while [ -e "${STUB_HOLD:-/nonexistent}" ] && [ "$SECONDS" -lt 1800 ]; do sleep 1 & wait $!; done ;;
  defer) printf '%s\n' "$STUB_DEFER_LINE" ;;
  die) exit 1 ;;
  # flood (AN21): a result line EARLY, then far more output than a pipe holds — the stream shape that made the
  # wrapper's old `tail | grep -q` exit 141 under pipefail (a false .died on a finished session)
  flood) echo '{"type":"result","subtype":"success","stop_reason":"end_turn","session_id":"sess-123"}'
         awk 'BEGIN { for (i = 0; i < 20000; i++) printf "{\"type\":\"assistant\",\"pad\":\"%060d\"}\n", i }' ;;
  *) echo '{"type":"result","subtype":"success","stop_reason":"end_turn","session_id":"sess-123"}' ;;
esac
EOF
cat > "$BIN/gh" <<'EOF'
#!/usr/bin/env bash
echo "gh $*" >> "${GH_CALLS:-/dev/null}"; exit 1
EOF
export GH_CALLS="$T/gh.calls"
cat > "$T/meta-sync.sh" <<'EOF'
#!/usr/bin/env bash
echo "meta-sync $*" >> "$META_LOG"
case "$1" in
  pull) [ -n "${STUB_META_FAIL:-}" ] && exit 1; exit 0 ;;
  status) echo "${STUB_META_STATUS:-in_sync}"; exit 0 ;;
esac
EOF
cat > "$T/setup-memory.sh" <<'EOF'
#!/usr/bin/env bash
echo "${STUB_MODE_LINE:-on test-meta}"
EOF
cat > "$T/helpers.sh" <<'EOF'
#!/usr/bin/env bash
echo "helpers $*" >> "$HELPERS_LOG"
EOF
cat > "$T/load.sh" <<'EOF'
#!/usr/bin/env bash
printf '{"load1":1,"cpus":8,"state":"%s"}\n' "${STUB_LOAD:-ok}"
EOF
chmod +x "$BIN/claude" "$BIN/gh" "$T"/*.sh
export PATH="$BIN:$PATH"
export META_LOG="$T/meta.log" HELPERS_LOG="$T/helpers.log"; : > "$META_LOG"; : > "$HELPERS_LOG"
export LOOMWRIGHT_LANES_META_SYNC="$T/meta-sync.sh" LOOMWRIGHT_LANES_SETUP_MEMORY="$T/setup-memory.sh"
export LOOMWRIGHT_LANES_HELPERS="$T/helpers.sh" LOOMWRIGHT_MACHINE_LOAD_CMD="$T/load.sh"
export LOOMWRIGHT_LANES_INIT_WAIT_S=5 LOOMWRIGHT_LANES_STOP_GRACE_S=2
# the real plan-end matcher for every self-contained $MUT copy (no sibling beside it); AJ2b also runs the default path
export LOOMWRIGHT_LANES_PROGRESS_MATCH="$HERE/progress-line-match.sh"
# the wave-end evidence-gated trail (F11) runs through this seam; a no-op stub everywhere but Z-F11
cat > "$T/trail-stub.sh" <<'EOF'
#!/usr/bin/env bash
echo "trail $*" >> "$T_TRAIL_LOG"; echo "trail-pr: skipped — meta no_changes"
EOF
chmod +x "$T/trail-stub.sh"; export LOOMWRIGHT_LANES_TRAIL="$T/trail-stub.sh" T_TRAIL_LOG="$T/trail.log"

# ---- fixture ----------------------------------------------------------------------------------------
ORIGIN="$T/origin.git"; P="$T/work/primary"
git init -q --bare "$ORIGIN"; git --git-dir="$ORIGIN" symbolic-ref HEAD refs/heads/main
git init -q "$P"; git -C "$P" checkout -q -b main
printf '.supervisor/*\n.claude/settings.local.json\n' > "$P/.gitignore"
mkdir -p "$P/reqs"; echo "# a" > "$P/reqs/a.md"; echo "# b" > "$P/reqs/b.md"
# one item per live lane: lane-create refuses a second live lane on one item (22-one-item-one-lane), so a leg that
# keeps several lanes of one run alive gives lane n the item `tal_item n` (reqs/a.md for L1, reqs/b.md for L2, …, reqs/t.md for L20)
for x in c d e f g h i j k l m n o p q r s t; do echo "# $x" > "$P/reqs/$x.md"; done
# tal_solo <parent runfile> <command…> — run it as if that run were the only one in $P: every other run file and lane table
# is set aside for the call and put back. The fixtures' parents share the items reqs/a.md, reqs/b.md, …, and lane-create
# refuses an item another run is building (test-automate-elsewhere.sh covers that refusal).
tal_solo() {
  local rf="$1" d hold f rc; shift; d="$(dirname "$rf")"; hold="$(mktemp -d "$T/solo.XXXXXX")"
  for f in "$d"/*.md "$d"/*.lanes; do
    case "$f" in "$rf"|"${rf%.md}.lanes") continue ;; esac
    [ ! -f "$f" ] || mv "$f" "$hold/"
  done
  "$@"; rc=$?
  for f in "$hold"/*; do [ ! -f "$f" ] || mv "$f" "$d/"; done
  rmdir "$hold"; return "$rc"
}
tal_item() { printf 'reqs/%s.md' "$(printf '%s' abcdefghijklmnopqrst | cut -c"$1")"; }
# tal_share_item <table> <item> <lane…> — rewrite those rows' item column: a table written before lane-create refused a
# second live lane on one item (runs already in flight keep such rows; fleet-closeout and lane-status still read them)
tal_share_item() { local t="$1" i="$2"; shift 2; TSI_L=" $* " awk -F'\t' -v OFS='\t' -v i="$i" 'index(ENVIRON["TSI_L"], " " $1 " ") { $3 = i } { print }' "$t" > "$t.tsi" && mv "$t.tsi" "$t"; }
git -C "$P" add -A; git -C "$P" commit -qm init
git -C "$P" remote add origin "$ORIGIN"; git -C "$P" push -q -u origin main 2>/dev/null
git -C "$P" branch primary-only
PARENT=automate-2026-10-07-120000
mkdir -p "$P/.supervisor/automate"
printf '# Automate Run: %s\n\n## Progress\n' "$PARENT" > "$P/.supervisor/automate/$PARENT.md"
printf '{"auto_review": true, "x": [1, 2]}\n' > "$P/.supervisor/config.json"
printf '{"desktop": false}\n' > "$P/.supervisor/notify-config.json"
RF="$P/.supervisor/automate/$PARENT.md"; TABLE="$P/.supervisor/automate/$PARENT.lanes"
LR="$T/work/primary-lanes/$PARENT"
run() { bash "$S" "$@" 2>&1; }
claude_calls() { grep -c '^ARGS' "$STUB_LOG" | tr -d ' '; }
tcol() { awk -F'\t' -v l="$1" -v c="$2" '$1 == l { print $c }' "$TABLE"; }
lane_sum() { (cd "$1" && find . -path ./.git -prune -o -type f -print | env LC_ALL=C sort | while IFS= read -r f; do cksum "$f"; done) | cksum; }
wait_gone() { local i=0; while tal_pgrep "$1" "_lane-run " " " >/dev/null && [ "$i" -lt 50 ]; do sleep 0.1; i=$((i + 1)); done; }

# ---- test parts (automate-speed/19) --------------------------------------------------------------------
# Every test leg (groups A … AL, then the closing Z1 / AA-F12z legs) lives in test-automate-lanes.d/<part>.sh,
# moved verbatim and in order. Each part is sourced here at TOP LEVEL (never inside a function: every
# variable, helper and `$?` flows from one part into the next exactly as in one file), by name — never a
# glob. A missing or unreadable part is a FAIL, never a silently shorter run.
# Each part's first line refuses to run unless tal_pgrep is defined and $T is an existing dir, i.e.
# unless it was sourced from here: run on its own, $T is empty and its kills would match outside the suite.
# the launch authority every part's lane-launch passes (01 sets the same value; a group without 01 needs it here)
OWN='/automate --parallel 2'
tal_part() { [ -r "$HERE/test-automate-lanes.d/$1.sh" ] || { bad "test part missing or unreadable: test-automate-lanes.d/$1.sh"; return 1; }; pg_tick "$1"; }
tal_part 00-shared && . "$HERE/test-automate-lanes.d/00-shared.sh"
pg_want 01-create-to-wait && tal_part 01-create-to-wait && . "$HERE/test-automate-lanes.d/01-create-to-wait.sh"
pg_want 02-readiness-to-convert && tal_part 02-readiness-to-convert && . "$HERE/test-automate-lanes.d/02-readiness-to-convert.sh"
pg_want 03-fixes-to-finalize && tal_part 03-fixes-to-finalize && . "$HERE/test-automate-lanes.d/03-fixes-to-finalize.sh"
pg_want 03b-feed-and-policy && tal_part 03b-feed-and-policy && . "$HERE/test-automate-lanes.d/03b-feed-and-policy.sh"
pg_want 03c-closeout-sidecars && tal_part 03c-closeout-sidecars && . "$HERE/test-automate-lanes.d/03c-closeout-sidecars.sh"
pg_want 04-fleet-closeout-to-optout && tal_part 04-fleet-closeout-to-optout && . "$HERE/test-automate-lanes.d/04-fleet-closeout-to-optout.sh"
pg_want 05-timeline-and-gate && tal_part 05-timeline-and-gate && . "$HERE/test-automate-lanes.d/05-timeline-and-gate.sh"
pg_want 05b-validation-gate && tal_part 05b-validation-gate && . "$HERE/test-automate-lanes.d/05b-validation-gate.sh"
pg_want 06-phase-sessions && tal_part 06-phase-sessions && . "$HERE/test-automate-lanes.d/06-phase-sessions.sh"
pg_want 07-evidence-files && tal_part 07-evidence-files && . "$HERE/test-automate-lanes.d/07-evidence-files.sh"
pg_want 08-scope-regate && tal_part 08-scope-regate && . "$HERE/test-automate-lanes.d/08-scope-regate.sh"
pg_want 09-status-json && tal_part 09-status-json && . "$HERE/test-automate-lanes.d/09-status-json.sh"
pg_want 10-mcp-connectors && tal_part 10-mcp-connectors && . "$HERE/test-automate-lanes.d/10-mcp-connectors.sh"
pg_want 11-lane-host-state && tal_part 11-lane-host-state && . "$HERE/test-automate-lanes.d/11-lane-host-state.sh"
pg_want 12-lane-host-state-stable && tal_part 12-lane-host-state-stable && . "$HERE/test-automate-lanes.d/12-lane-host-state-stable.sh"
pg_want 13-owner-note && tal_part 13-owner-note && . "$HERE/test-automate-lanes.d/13-owner-note.sh"
pg_want 13b-lane-note && tal_part 13b-lane-note && . "$HERE/test-automate-lanes.d/13b-lane-note.sh"
pg_want 14-scope-question && tal_part 14-scope-question && . "$HERE/test-automate-lanes.d/14-scope-question.sh"
pg_want 15-closeout-settle && tal_part 15-closeout-settle && . "$HERE/test-automate-lanes.d/15-closeout-settle.sh"
pg_want 16-typed-answer && tal_part 16-typed-answer && . "$HERE/test-automate-lanes.d/16-typed-answer.sh"
pg_want 17-live-step-pr && tal_part 17-live-step-pr && . "$HERE/test-automate-lanes.d/17-live-step-pr.sh"
pg_want 18-per-pr-mode && tal_part 18-per-pr-mode && . "$HERE/test-automate-lanes.d/18-per-pr-mode.sh"
pg_want 19-run-sampler && tal_part 19-run-sampler && . "$HERE/test-automate-lanes.d/19-run-sampler.sh"
pg_want 20-lane-fill && tal_part 20-lane-fill && . "$HERE/test-automate-lanes.d/20-lane-fill.sh"
pg_want 21-dismiss-selection && tal_part 21-dismiss-selection && . "$HERE/test-automate-lanes.d/21-dismiss-selection.sh"
pg_want 22-one-item-one-lane && tal_part 22-one-item-one-lane && . "$HERE/test-automate-lanes.d/22-one-item-one-lane.sh"
pg_want 23-stop-question && tal_part 23-stop-question && . "$HERE/test-automate-lanes.d/23-stop-question.sh"
pg_want 24-outside-pr && tal_part 24-outside-pr && . "$HERE/test-automate-lanes.d/24-outside-pr.sh"
pg_want 25-stop-ends-phase && tal_part 25-stop-ends-phase && . "$HERE/test-automate-lanes.d/25-stop-ends-phase.sh"
pg_tick
echo "passed: $PASS  failed: $FAIL"
[ "$FAIL" -eq 0 ]
