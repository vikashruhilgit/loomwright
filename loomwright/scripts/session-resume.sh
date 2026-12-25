#!/usr/bin/env bash
# session-resume.sh — SessionStart hook helper for crash/compact recovery.
#
# Fires on SessionStart events. When `source` is `resume`, `clear`, or `compact`,
# emits a bounded (~8 KB; MAX_CHARS=8000) structured summary as `additionalContext` so the
# agent re-entering the session has immediate visibility into:
#   - in-progress Supervisor jobs (.supervisor/jobs/in-progress/)
#   - recent failed jobs (.supervisor/jobs/failed/)
#   - System Twin contract-store health, but ONLY when it is dark/degraded (Section 2.5)
#   - last 5 lines of .supervisor/state.md
#   - last 3 entries from the most recent .supervisor/logs/*.jsonl
# Stays under SessionStart's documented 10,000-char additionalContext cap.
#
# When `source` is `startup` (fresh session) the hook runs ONLY its dedicated
# `startup)` arm, which composes the advisory blocks listed below into ONE envelope
# (items 4–8 are described further down — meta_branch_hint_line,
# automate_watch_lines, proc_attention_line, backlog_nudge_line and
# followup_nudge_line):
#   1. the curation-cadence nudge (curation_nudge_line, below),
#   2. the stranded-brief line (stranded_briefs_startup_line, below): the
#      sibling reconcile-jobs.sh --porcelain (offline for merge evidence; at
#      most ONE base-branch probe — `git remote set-head origin -a`, then
#      `gh repo view` — may hit the network per run, and only when no
#      `.base_branch` is configured and origin/HEAD is unset) classifies every
#      brief in .supervisor/jobs/in-progress/, and ONLY `stranded_*` states are reported
#      — one `**Finished work still filed as in progress:** <path> — evidence: <ev>`
#      line each plus a `Do not resume these: …` trailer naming `--repair`. A fresh
#      session is the one with no prior context, so it is exactly where a brief
#      whose work already shipped must be surfaced (2026-09-05: a merged brief
#      sat unnoticed for five days because every fresh session was silent), and
#   3. the leftover-worktrees section (orphaned_worktrees_block, below — also on
#      resume/clear/compact), headed `### Leftover working folders (worktrees)`:
#      the sibling worktree-audit.sh `report` lists Bash-tool worktree adds in a
#      plugin-run repo that were recorded, never seen removed, and git still
#      lists. Empty report ⇒ no section. On startup it is the ONE block that
#      gives way to the arm's size bound (startup_arm_emit, STARTUP_MAX_CHARS).
#   4. the branch-mode run-history hint (meta_branch_hint_line, below),
#   5. the live /automate merge-watcher lines (automate_watch_lines, below —
#      also on resume/clear/compact): LOCAL ONLY (a marker file, `kill -0`, `ps`), and
#   6. the background-process attention line (proc_attention_line, below — also on
#      resume/clear/compact): ONE `**Background processes:** <n> need a look — …`
#      line when the sibling `proc-registry.sh summary --scan` counts
#      anything overdue / orphaned / unregistered. LOCAL ONLY (one `ps` snapshot).
#   7. the backlog stamp nudge (backlog_nudge_line, below — startup ONLY): ONE
#      `Backlog items waiting for you to confirm whether they are done: <n>. Check
#      and mark them with /backlog --verify` line when the
#      sibling `automate-helpers.sh backlog --json --offline` counts N > 0 items
#      `merged_unstamped` or `conflict`. OFFLINE (no gh, no right-size call),
#      run at most once per calendar day (.supervisor/.backlog-nudge-shown),
#      time-bounded (LOOMWRIGHT_SR_BACKLOG_TIMEOUT, default 10 s), fail-safe, and
#      silenced by LOOMWRIGHT_BACKLOG_NUDGE=0|off|false|no. HONEST LIMIT: an item
#      merged only on GitHub (no run-file `- [x]` row, no `fleet closeout` line)
#      is not counted — `/backlog` (live) stays the authoritative check.
#   8. the follow-up nudge (followup_nudge_line, below — startup ONLY): the ONE
#      line the sibling `automate-helpers.sh followup-nudge` prints when the oldest
#      follow-up draft in proposed/ is older than LOOMWRIGHT_FOLLOWUP_NUDGE_DAYS
#      (default 14), relayed verbatim; time-bounded (LOOMWRIGHT_SR_FOLLOWUP_TIMEOUT,
#      default 5 s), fail-safe, no marker (it repeats while the condition holds).
# When no block has anything to say, startup emits NOTHING — byte-for-byte
# the pre-existing behaviour — so a fresh launch with no plugin work in flight
# stays noise-free. Sections 1–5, the observability probe, the prior-session
# header, the recovery hints and the house-rules nudge NEVER run on startup.
#
# HONEST LIMIT of the startup line: merge evidence is read offline (no forge
# call for PR state; the only possible network touch is reconcile-jobs.sh's one
# base-branch probe when origin/HEAD is unset and no `.base_branch` is set), so a brief whose only evidence of shipping lives on the forge classifies
# `unknown` and is NOT surfaced on startup at all — it still appears as
# UNVERIFIED on resume/clear/compact (Section 1). The startup line is debounced
# by a 24h marker (.supervisor/.stranded-nudge-shown), so a NEW strand that
# appears within 24h of the previous nudge waits for the next window (the
# resume path is undebounced and still lists it); LOOMWRIGHT_STRANDED_NUDGE=
# 0|off|false|no silences it permanently. Both the debounce and the opt-out
# gate the ADVISORY only: the mechanical `--repair-merged` move (v15.84.0)
# runs on every startup AND every resume/clear/compact regardless, and a
# `repaired` row is always reported — there is no switch that leaves a proven
# merge stranded, on either arm, except host mode (LOOMWRIGHT_HOST_MODE=1), where
# the move is a repo write and is skipped (see the host-mode block below).
#
# Also runs an observability health probe (observability_probe, ST3): when
# telemetry is configured in ~/.claude/settings.json, a 1-second curl checks
# the OTLP endpoint and appends a bounded warning (with the docker-compose
# restart command) to the context output if the stack is down. Strictly
# gated — when telemetry is unconfigured the hook's output is byte-for-byte
# identical to the pre-probe behavior. Warnings are debounced via a 24h
# marker file. The probe NEVER starts docker itself.
#
# Also folds in a no-house-rules nudge (rules enforcement slice #3b-ii): when a
# plugin-active repo (.supervisor/ present) has NO applicable house rules — gated
# on the sibling read-rules.sh emitting EMPTY stdout, not on bare file presence,
# so it also fires for a store holding only invalid rules — it appends ONE
# advisory line pointing at `/rules suggest` / `/rules add`. Debounced via a 24h
# mtime-windowed marker (.supervisor/.rules-nudge-shown), mirroring the
# observability probe. A team that has deliberately opted out of house rules can
# silence it permanently with LOOMWRIGHT_RULES_NUDGE=0|off|false|no (an env-block
# gate mirroring the observability probe's opt-out — the 24h marker only
# re-suppresses per-window). Fail-safe: never fires on an error, never on a repo with
# ≥1 valid rule, and never in a truly fresh repo (that's `/setup rules`' job, so
# it sits after the .supervisor/ bail). Adds NO new hook entry (the authoritative
# hook count is computed from hooks.json — it is deliberately NOT restated here).
#
# Also folds in a CURATION CADENCE nudge (curation-status.sh): ONE advisory line
# carrying a real count of session logs accumulated since /dreaming and /insights
# last ran, so "is what we wrote down still true?" stops depending on the user
# remembering. Debounced via a 24h mtime-windowed marker
# (.supervisor/.curation-nudge-shown) and silenced permanently by
# LOOMWRIGHT_CURATION_NUDGE=0|off|false|no — both mirroring the rules nudge.
#
#   SEAM NOTE (load-bearing, do not "simplify"): unlike the rules nudge, the
#   curation nudge ALSO fires on `source=startup` — a fresh session is exactly
#   when a cadence reminder matters most — and so does the stranded-brief line.
#   They get a DEDICATED `startup)` arm in the `case "$SOURCE"` below rather
#   than a widened shared gate, because widening that gate would expose EVERY
#   fresh session to the observability probe's `curl` and desktop notification,
#   the prior-session header, Sections 1–5, and the unconditional recovery
#   hints. Because that arm `exit`s from inside the case — ABOVE the shared
#   `[ ! -d ".supervisor" ]` bail and ABOVE the emit at the bottom — EACH of the
#   two helpers the arm composes must cover three things for itself:
#   a `.supervisor/` presence check (or it would nudge in every repo the user
#   opens — `curation_nudge_line` and `stranded_briefs_startup_line` each open
#   with that identical cwd-relative predicate, so it is deliberately not
#   repeated in `startup_arm_emit`), an OWN `hookSpecificOutput` envelope (a
#   bare printf is dropped or shown as raw JSON — and TWO envelopes on stdout is
#   not a valid hook response either, which is why `startup_arm_emit` composes
#   both lines into ONE envelope instead of each helper emitting its own), and
#   the helpers AND the composer must be DEFINED ABOVE the case (every other
#   helper here is defined below it, which would make the call rc=127, silently
#   swallowed by the arm's `exit 0`).
#   The rules nudge's firing surface is UNCHANGED by this: it stays below the
#   gate and still does NOT fire on startup. So does Section 1's full stranded /
#   UNVERIFIED listing — the startup line is its bounded, stranded-only sibling.
#
# Also surfaces /automate in-flight state (automate-followups/32 Part A,
# skills/automate-loop/SKILL.md §6 "Post-merge close-out"): automate_watch_lines
# on BOTH arms (local only, so startup stays offline), and — on resume/clear/
# compact ONLY — automate_inflight_lines, the ONE place this hook calls the forge:
# one `gh pr view` per run file whose `## Current` names a not-done item with a
# PR, at most 5 per SessionStart, each time-bounded (background + bounded poll +
# kill; LOOMWRIGHT_SR_GH_TIMEOUT seconds, default 5), and all of them together
# bounded by ONE overall deadline (LOOMWRIGHT_SR_GH_DEADLINE seconds, default 8 —
# automate-followups/36 A2: five slow calls used to add ~25 s to every resume); a
# MERGED answer prints the merged-but-not-closed-out line, an absent / failing /
# slow gh, an item past the cap, or one reached after the deadline is spent prints
# `… merge state unverified` (never a guess). NEW TEST SEAM in this
# file (not reused from elsewhere here): LOOMWRIGHT_GH_BIN names the gh binary
# (default `gh`), the same seam name automate-helpers.sh uses.
#
# Also feeds the run-start config check (config-integrity.sh, part 08a). Its FIRST write, on every
# source and in every git repo, is the hooks-live marker `<git common dir>/loomwright/hooks-live/
# <session_id>` (the "Hooks-live marker" block below — it is the evidence `check` reads that this
# session loaded Loomwright's hooks; it lives in the git dir, so a repo the plugin never ran in still
# gets no `.supervisor/`). And in a plugin-active repo, on both arms, config_advisory_line relays the
# one line `check --report` prints on a refusing status, at most once per session, within 3 s.
#
# INVARIANT: ALWAYS exits 0. Hook output is JSON via stdout. Silent-pass
# on any failure (no .supervisor/, no state, missing tools) so the session
# starts normally without diagnostic noise.

set -u
# Intentionally NO `set -e` / pipefail.

# ---- Read stdin -------------------------------------------------------------
INPUT="$(cat 2>/dev/null || true)"
if [ -z "$INPUT" ]; then
  exit 0
fi

# ---- Session dir (run-root.sh lw_session_run_root) -----------------------------
# Every path below is cwd-relative. The hook process runs in the session's
# LAUNCH dir; a session working in a linked worktree of the same repo carries
# that worktree as the payload's `.cwd`, so move there once, before anything
# reads state. SR_SELF is this script's absolute path, so `dirname` still finds
# the sibling scripts after the move.
SR_SELF="$0"
case "$SR_SELF" in /*) ;; *) SR_SELF="$PWD/$SR_SELF" ;; esac
if . "$(dirname "$SR_SELF")/run-root.sh" 2>/dev/null; then
  _sr_dir="$(lw_session_run_root "$INPUT")"
  [ "$_sr_dir" = "$PWD" ] || cd "$_sr_dir" 2>/dev/null || true
fi

# ---- Extract source field via jq (required) --------------------------------
if ! command -v jq >/dev/null 2>&1; then
  exit 0
fi
SOURCE="$(printf '%s' "$INPUT" | jq -r '.source // empty' 2>/dev/null || true)"

# ---- Hooks-live marker (config-integrity.sh's hooks_loaded leg) — THE FIRST WRITE ----------------
# On EVERY source, before the host-mode block and the `case "$SOURCE"` below, so no later step can
# keep it from landing: touch `<git common dir>/loomwright/hooks-live/<session_id>`. Its one path rule
# is run-root.sh's lw_hooks_live_dir (the reader, `config-integrity.sh check`, resolves the same dir);
# the id is checked with guard-backstop.sh's bs_valid_sid (sourced, never copied). The dir is in the
# repo's git dir: in no worktree's file set and never under `.supervisor/`, so it creates nothing any
# presence gate reads — in host mode too (never lw_state_dir, which would make the D1 root). Not a git
# work tree, no or a malformed id, or a helper that failed to load ⇒ no marker, nothing written. Then
# markers older than 7 days for OTHER sessions are pruned (never this session's). Every step is
# silent and none can end the hook. SR_SID / SR_LIVE stay set only when the marker landed —
# config_advisory_line below runs only then (a marker this hook could not write is not news to relay).
SR_SID="$(printf '%s' "$INPUT" | jq -r -s 'if length == 1 and (.[0] | type) == "object" then (.[0].session_id // empty | strings) else empty end' 2>/dev/null || true)"
SR_LIVE=""
if [ -n "$SR_SID" ] && . "$(dirname "$SR_SELF")/guard-backstop.sh" 2>/dev/null \
   && bs_valid_sid "$SR_SID" && declare -F lw_hooks_live_dir >/dev/null 2>&1 \
   && SR_LIVE="$(lw_hooks_live_dir "$PWD")" && [ -n "$SR_LIVE" ]; then
  mkdir -p "$SR_LIVE" 2>/dev/null && touch "$SR_LIVE/$SR_SID" 2>/dev/null
  find "$SR_LIVE" -mindepth 1 -maxdepth 1 -type f -mtime +7 ! -name "$SR_SID" -delete 2>/dev/null
  [ -f "$SR_LIVE/$SR_SID" ] || { SR_SID=""; SR_LIVE=""; }   # no marker landed ⇒ no advisory either
else
  SR_SID=""; SR_LIVE=""
fi

# ---- Host mode (host-mode.sh — the one resolver) -----------------------------
# Off (LOOMWRIGHT_HOST_MODE unset / not `1`): SR_STATE is the cwd-relative
# `.supervisor` and SR_HOST is 0 — every path and argument below is
# byte-identical, and nothing depends on the helper loading. On: this
# hook writes NOTHING in the repo. The nudge markers go to lw_state_dir (SR_STATE
# EMPTY when no valid state dir exists ⇒ the marker is neither read nor written,
# so the nudge is undebounced); the `--repair-merged` brief MOVES are skipped
# (repo content — the briefs are still classified and reported); and the two
# children that write the repo themselves are not run (read-rules.sh appends
# .supervisor/logs/memory.log ⇒ no rules nudge; read-system-contract.sh appends
# .supervisor/logs/twin.log ⇒ no Section 2.5). Every READ of repo state stays
# where it is. A helper that fails to load with the switch on exits 0.
SR_HOST=0
SR_STATE=".supervisor"
if . "$(dirname "$SR_SELF")/host-mode.sh" 2>/dev/null; then
  if lw_host_mode; then
    SR_HOST=1
    # The run root (run-root.sh's lw_run_root); a dangling link ⇒ this checkout's own toplevel;
    # not a repo, or run-root.sh absent (a standalone copy) ⇒ $PWD. Never the first listed worktree.
    _sr_main=""
    if . "$(dirname "$SR_SELF")/run-root.sh" 2>/dev/null; then
      _sr_main="$(lw_run_root 2>/dev/null)"
      [ "$?" -ne 3 ] || _sr_main="$(git rev-parse --path-format=absolute --show-toplevel 2>/dev/null)"
    fi
    SR_STATE="$(lw_state_dir "${_sr_main:-$PWD}")" || SR_STATE=""
  fi
elif [ "${LOOMWRIGHT_HOST_MODE:-}" = "1" ]; then
  exit 0
fi

# ---- Startup-arm helpers (DEFINED ABOVE THE CASE ON PURPOSE) ----------------
# These functions must be defined here, above the `case "$SOURCE"` below,
# because the `startup)` arm calls `startup_arm_emit` (which calls the other
# block helpers) and then exits from inside the case. Every other helper in this file is
# defined *after* the case; a helper defined there would be `command not found`
# (rc 127) at startup — swallowed by the following `exit 0` and hidden by the
# `|| true` on the hook command.
#
# curation_nudge_line: returns the ONE advisory line on stdout, or nothing.
# Fail-safe on every path — a missing/erroring probe means NO nudge (never fire
# on an error). Order of the gates mirrors rules_nudge(): permanent env opt-out,
# then the plugin-active check, then the 24h mtime-windowed debounce marker, then
# the probe. The marker is stamped ONLY when a line is actually emitted, so a
# suppressed run does not burn the window.
curation_nudge_line() {
  case "${LOOMWRIGHT_CURATION_NUDGE:-}" in 0|off|false|no) return 0 ;; esac

  # OWN plugin-active check. The shared `[ ! -d ".supervisor" ]` bail sits BELOW
  # the case, so the startup arm never reaches it; without this the nudge would
  # fire in every repo the user opens.
  [ -d ".supervisor" ] || return 0

  # TWO RESOLUTION RULES THAT MUST STAY RECONCILED: this marker path is
  # CWD-RELATIVE, exactly like the `[ -d ".supervisor" ]` gate directly above it,
  # so the two always agree — we only ever stamp a directory we just confirmed
  # exists here. The sibling probe (curation-status.sh) resolves ITS .supervisor/
  # differently: cwd first, then a `git rev-parse --show-toplevel` fallback. If
  # the cwd-relative gate above is ever relaxed to match the probe's git-root
  # rule, THIS path must be relaxed in the same edit — otherwise the debounce
  # marker lands in a `./.supervisor` the probe never reads, and the nudge fires
  # on every single session start with the window silently never taken.
  # (Under host mode the marker lives in SR_STATE — see the host-mode block.)
  local marker=""
  [ -n "$SR_STATE" ] && marker="$SR_STATE/.curation-nudge-shown"
  if [ -n "$marker" ] && [ -f "$marker" ] && [ -n "$(find "$marker" -mmin -1440 2>/dev/null)" ]; then
    return 0
  fi

  local script_dir probe line
  script_dir="$(cd "$(dirname "$SR_SELF")" 2>/dev/null && pwd || echo .)"
  probe="$script_dir/curation-status.sh"
  [ -r "$probe" ] || return 0

  # The probe is LOCAL-ONLY by construction: `nudge` never calls gh or curl, so
  # this adds no network latency to session start.
  line="$(bash "$probe" nudge 2>/dev/null || true)"
  [ -n "$line" ] || return 0

  # BRACES ARE LOAD-BEARING: on a bare `: > "$marker" 2>/dev/null`, the shell
  # reports a failed redirection (e.g. a read-only .supervisor/) BEFORE the
  # `2>/dev/null` on that same simple command takes effect, so "Permission
  # denied" still reaches stderr — violating this file's silent-pass invariant.
  # Wrapping in `{ ...; }` puts the redirection on the group, which does capture
  # it. Same shape at rules_nudge's marker write.
  [ -n "$marker" ] && { : > "$marker"; } 2>/dev/null || true
  printf '%s' "$line"
  return 0
}

# stranded_briefs_startup_line: the stranded-brief line(s) for the startup arm,
# on stdout, or nothing. Gate ORDER mirrors curation_nudge_line exactly:
# permanent env opt-out, then the OWN cwd-relative plugin-active check (the
# marker below is cwd-relative to match that `[ -d ".supervisor" ]` gate; unlike
# curation-status.sh, the reconciler is ITSELF cwd-relative by construction — a
# bare relative jobs path, no cd, no root derived from the VCS CLI — so no second
# resolution rule exists for this sibling), then a cheap glob so the common case
# (no in-progress briefs) costs nothing, then the 24h debounce marker, then the
# probe. The reconciler is resolved as a SIBLING via `dirname "$SR_SELF"` — the same
# idiom Section 1 uses. It is OFFLINE BY CONSTRUCTION
# (never calls the forge CLI), so `unknown` here means "no disk evidence", and
# unknown briefs are deliberately NOT reported on startup: a fresh session with
# nothing classified stranded must stay byte-for-byte silent (see the header's
# HONEST LIMIT). Fail-safe on every path — an absent, unreadable, erroring or
# silent reconciler means NO line. The marker is stamped ONLY when a line is
# actually emitted, so a suppressed run does not burn the window.
stranded_briefs_startup_line() {
  # The env opt-out silences the ADVISORY (the stranded lines + --repair
  # trailer) and nothing else: the mechanical --repair-merged below still runs
  # and its `repaired` rows are still reported, exactly as on resume/clear/
  # compact, where no opt-out exists. Before this the opt-out returned here and
  # skipped the repair on startup only, leaving the two arms inconsistent (PR
  # #243 review, finding 4).
  local nudge_off=0
  case "${LOOMWRIGHT_STRANDED_NUDGE:-}" in 0|off|false|no) nudge_off=1 ;; esac

  # OWN plugin-active check (see curation_nudge_line for why the shared bail
  # below the case is never reached from the startup arm).
  [ -d ".supervisor" ] || return 0

  # The redirect is load-bearing: `compgen -G` PRINTS its matches, and this
  # helper runs inside a `$(…)` capture — Section 1 spells it the same way.
  compgen -G ".supervisor/jobs/in-progress/*.md" >/dev/null 2>&1 || return 0

  local script_dir reconciler porcelain body="" repaired="" st path ev
  script_dir="$(cd "$(dirname "$SR_SELF")" 2>/dev/null && pwd || echo .)"
  reconciler="$script_dir/reconcile-jobs.sh"
  [ -r "$reconciler" ] || return 0

  # THE MECHANICAL HALF (v15.84.0). `--repair-merged` finishes the lifecycle
  # move for every brief whose MERGE the disk proves — an engine-verified run
  # file, or a merge commit on the local base ref naming the brief's slug — plus
  # every `stranded_split` brief (the tail's Outcome already sits in done/ as a
  # stub; the repair rejoins the two), and only those. It runs BEFORE the debounce gate on purpose: the move is the
  # work-done cleanup the completion tail failed to make, not a nudge, so a
  # fresh session within the 24h window must still perform it. A brief the
  # disk can only stamp `stranded_closed` (done stamp, PR not determinable) is
  # reported below exactly as before and left for a human `--repair`.
  # Host mode: classify only, no brief moves (repo content).
  if [ "$SR_HOST" = 1 ]; then
    porcelain="$(bash "$reconciler" --porcelain 2>/dev/null || true)"
  else
    porcelain="$(bash "$reconciler" --repair-merged --porcelain 2>/dev/null || true)"
  fi
  [ -n "$porcelain" ] || return 0

  # STATE<TAB>BRIEF<TAB>EVIDENCE, one per line. `repaired` rows are events and
  # are always reported; stranded_* rows are the advisory that the marker
  # debounces; every other state stays silent on startup.
  while IFS=$'\t' read -r st path ev; do
    [ -n "${st:-}" ] || continue
    case "$st" in
      repaired)   repaired="${repaired}**Finished job filed away:** ${path} was moved to .supervisor/jobs/done/ at session start because its work had already finished — evidence: ${ev}. Nothing to do."$'\n' ;;
      stranded_*) body="${body}**Finished work still filed as in progress:** ${path} — evidence: ${ev}"$'\n' ;;
      *) ;;
    esac
  done <<< "$porcelain"

  local marker=""
  [ -n "$SR_STATE" ] && marker="$SR_STATE/.stranded-nudge-shown"
  if [ -n "$body" ] && [ "$nudge_off" -eq 1 ]; then
    body=""
  elif [ -n "$body" ] && [ -n "$marker" ] && [ -f "$marker" ] && [ -n "$(find "$marker" -mmin -1440 2>/dev/null)" ]; then
    body=""
  fi
  [ -n "$body$repaired" ] || return 0

  # The wording is deliberately DISTINCT from every Section-1 header so the
  # startup-path tests can assert those headers absent by exact literal.
  [ -n "$body" ] && body="${body}Do not resume these: their work is done, but the job file was never moved to .supervisor/jobs/done/. Move it with: \`bash $reconciler --repair\`"
  body="${repaired}${body}"

  # Defensive cap, far inside the 10K additionalContext limit — same idiom as
  # the main emit at the bottom of this file.
  if [ "${#body}" -gt 2000 ]; then
    body="$(printf '%s' "$body" | head -c 1968)"$'\n'"... [truncated — run the reconciler directly]"
  fi

  # Braced redirection: same load-bearing shape as the curation marker above.
  # Stamped only when an ADVISORY line went out; a repaired-only emission does
  # not burn the window (nothing is left to nudge about).
  case "$body" in *"**Finished work still filed as in progress:**"*) [ -n "$marker" ] && { : > "$marker"; } 2>/dev/null || true ;; esac
  printf '%s' "$body"
  return 0
}

# orphaned_worktrees_block [<budget>]: the ADVISORY leftover-worktree section (v15.66.0),
# shared by the startup and resume arms. The sibling worktree-audit.sh `report`
# folds .supervisor/logs/worktrees.log by path and prints ONE tab-separated row
# per Bash-tool add in a plugin-run repo recorded, never seen removed, and git STILL
# lists — `git worktree list` is the authority, the log is only an input. Absent
# or unreadable sibling, or an empty report ⇒ NO output, so a repo with nothing
# orphaned stays byte-identical to the pre-change envelope. Nothing here runs a
# removal: the hint is a command for the human, never one this hook executes.
# <budget> (startup arm only; a non-number or absent ⇒ unbounded): the most
# characters the whole section may take. When the full section does not fit,
# rows are dropped FROM THE END and replaced by ONE
# `- … and <k> more — see them with `git worktree list`` line; the heading and
# the trailer are never cut. When not even the heading, that line and the
# trailer fit, the section is left out (NO output).
orphaned_worktrees_block() {
  # Under host mode worktrees.log lives in the state dir, not the repo, so the
  # repo `.supervisor/` cannot gate the (read-only) report there.
  [ -d ".supervisor" ] || [ "$SR_HOST" = 1 ] || return 0
  local budget="${1:-}" script_dir auditor rows path branch ts sid tag merged salvage any_salvage=0
  local hdr='### Leftover working folders (worktrees)' intro trailer shown="" more="" n=0 i=0 fixed used=0 rem need
  local -a lines=()
  script_dir="$(cd "$(dirname "$SR_SELF")" 2>/dev/null && pwd || echo .)"
  auditor="$script_dir/worktree-audit.sh"
  [ -r "$auditor" ] || return 0
  rows="$(bash "$auditor" report 2>/dev/null || true)"
  [ -n "$rows" ] || return 0
  # queue-hygiene/01: `report` now appends up to TWO more tab fields —
  # `merged` and `salvage: N files` — ADDITIVE at the end of the row. Reading
  # them into two MORE named `read` variables is what keeps this additive: an
  # old-shape row (exactly 5 fields) simply leaves merged/salvage empty, so
  # the row line is unchanged for every worktree this feature does not classify.
  while IFS=$'\t' read -r tag path branch ts sid merged salvage; do
    [ "${tag:-}" = "orphan" ] && [ -n "${path:-}" ] || continue
    local tail=""
    [ "${merged:-}" = "merged" ] && tail="${tail}, merged"
    if [ -n "${salvage:-}" ]; then
      tail="${tail}, ${salvage}"
      any_salvage=1
    fi
    lines[n]="- ${path} (branch: ${branch:--}, created: ${ts:--}, session: ${sid:--}${tail})"
    n=$((n + 1))
  done <<< "$rows"
  [ "$n" -gt 0 ] || return 0
  # A `salvage: N files` row holds uncommitted-or-unpushed bytes `main` never
  # got — plain removal advice is wrong for THAT worktree, so when ANY row
  # carries salvage the trailer leads with worktree-salvage.sh and offers
  # removal only for a `merged` row without salvage (queue-hygiene/01 AC-7).
  intro='These separate working folders for one task (worktrees) were made by an earlier run and never removed.'
  if [ "$any_salvage" -eq 1 ]; then
    trailer="$intro A folder marked \`salvage: N files\` holds work that was never committed or pushed — save it first with \`bash scripts/worktree-salvage.sh <path>\` before removing anything; a folder marked only \`merged\` (no salvage) is safe to remove with \`git worktree remove <path>\`. See them with \`git worktree list\`; keep one and stop this reminder with the plugin's \`scripts/worktree-audit.sh note removed <abs-path>\` run from this repo. Nothing here removes anything."
  else
    trailer="$intro See them with \`git worktree list\`; remove one you no longer need with \`git worktree remove <path>\`, or keep it and stop this reminder with the plugin's \`scripts/worktree-audit.sh note removed <abs-path>\` run from this repo. Nothing here removes anything."
  fi
  for ((i = 0; i < n; i++)); do used=$((used + ${#lines[i]} + 1)); done
  fixed=$(( ${#hdr} + 1 + ${#trailer} ))
  case "$budget" in ''|*[!0-9]*) budget="" ;; esac
  if [ -z "$budget" ] || [ $((fixed + used)) -le "$budget" ]; then
    for ((i = 0; i < n; i++)); do shown="${shown}${lines[i]}"$'\n'; done
  else
    # Keep row i only if, with it, the rows left after it still have room for
    # the one "… and <k> more" line.
    used=0
    for ((i = 0; i < n; i++)); do
      rem=$((n - i - 1)); need=$((used + ${#lines[i]} + 1))
      if [ "$rem" -gt 0 ]; then
        more="- … and $rem more — see them with \`git worktree list\`"
        need=$((need + ${#more} + 1))
      fi
      [ $((fixed + need)) -le "$budget" ] || break
      shown="${shown}${lines[i]}"$'\n'; used=$((used + ${#lines[i]} + 1))
    done
    more="- … and $((n - i)) more — see them with \`git worktree list\`"
    [ $((fixed + used + ${#more} + 1)) -le "$budget" ] || return 0
    shown="${shown}${more}"$'\n'
  fi
  printf '%s\n%s%s' "$hdr" "$shown" "$trailer"
  return 0
}

# startup_arm_emit: the `startup)` arm's whole body. Composes the curation line
# and the stranded line into ONE SessionStart envelope — a second `jq -Rs` would
# put TWO JSON objects on stdout, which is not a valid hook response. It emits
# its OWN envelope because it exits above the shared emit at the bottom of this
# file: a bare `printf` of the line is NOT recognized by Claude Code (dropped,
# or shown as raw JSON), so the `iconv -c` + `jq -Rs` chain is duplicated here
# deliberately rather than shared.
#
# JOIN RULE (bash 3.2-portable): the separator is inserted ONLY when both halves
# are non-empty. When the stranded line is empty, `body` IS the curation line —
# exactly — which is what keeps a nothing-stranded startup byte-identical to the
# pre-existing arm; when the curation line is empty, `body` IS the stranded line
# with no leading newline.
#
# It deliberately does NOT repeat the `[ -d ".supervisor" ]` check: BOTH helpers
# open with that identical predicate, in this same process, at this same cwd,
# with no intervening state change — a third copy could only ever agree.
# (curation-status.sh's own `[ -d "$SUP_DIR" ]` is a separate, legitimate copy:
# different process, and it resolves the root via the git toplevel.)
# meta_branch_hint_line — BRANCH MODE (skills/automate-loop/SKILL.md §"Branch mode"): ONE line, or
# nothing. OFFLINE by construction — it never calls `meta-sync.sh status` (that runs `git ls-remote`
# + `git fetch`); it only asks the one mode reader (`setup-memory.sh mode`) and checks whether the
# documented merge-base file `<gitdir>/meta-base` exists, `<gitdir>` being the git dir of the root
# meta-sync.sh resolves with no --root: run-root.sh's `lw_run_root` (a linked worktree's own, never
# the first listed worktree); a dangling link ⇒ this checkout's own --show-toplevel; run-root.sh
# absent (a standalone copy) ⇒ $PWD; not a repo ⇒ nothing. Mode off / unknown, or
# meta-base present ⇒ nothing (output byte-identical to a repo without branch mode). HONEST LIMIT:
# presence only — a stale-but-once-synced clone gets no hint (the /automate entry pull covers it).
meta_branch_hint_line() {
  local here root mode gd
  here="$(cd "$(dirname "$SR_SELF")" 2>/dev/null && pwd)" || return 0
  [ -r "$here/setup-memory.sh" ] || return 0
  root="$PWD"
  if . "$here/run-root.sh" 2>/dev/null; then
    root="$(lw_run_root 2>/dev/null)"
    [ "$?" -ne 3 ] || root="$(git rev-parse --path-format=absolute --show-toplevel 2>/dev/null)"
  fi
  [ -n "$root" ] && [ -d "$root" ] || return 0
  mode="$(bash "$here/setup-memory.sh" --root "$root" mode 2>/dev/null | head -n1)"
  case "$mode" in "on "*) ;; *) return 0 ;; esac
  gd="$(git -C "$root" rev-parse --absolute-git-dir 2>/dev/null)" || return 0
  [ -n "$gd" ] || return 0
  [ -e "$gd/meta-base" ] && return 0
  printf '**Run history:** past runs for this project are recorded on branch `%s`, and this copy has not fetched them yet — get them with `meta-sync.sh pull` (the plugin'"'"'s `scripts/meta-sync.sh pull --branch %s`)' "${mode#on }" "${mode#on }"
}

# load_meta_hint — computes the hint AT MOST ONCE per invocation into $META_HINT (one
# `setup-memory.sh mode` subprocess + one run-root resolve), in the CURRENT shell so the cached
# answer is visible to every later reader. Both consumers — the startup arm and the
# resume/clear/compact bail + recovery-hints path — read $META_HINT through this, never by calling
# meta_branch_hint_line themselves.
META_HINT=""
META_HINT_LOADED=0
load_meta_hint() {
  [ "$META_HINT_LOADED" = 1 ] && return 0
  META_HINT="$(meta_branch_hint_line)"
  META_HINT_LOADED=1
}

# automate_watch_lines — one `automate: a background watcher (pid <p>) is waiting for
# PR <url> to be merged, then it finishes run <run_id>` line per
# `.supervisor/automate/<run_id>.merge-watch` marker whose pid
# is alive AND whose `ps -ww -p <pid> -o command=` shows automate-merge-watch.sh
# carrying the marker's pr_url — the watcher's own liveness test (is_our_watcher).
# LOCAL ONLY (no forge call), so the startup arm may run it. A stale marker (dead
# or recycled pid) is ignored, never cleaned; no `ps` ⇒ nothing (unverifiable).
# DEFINED ABOVE THE CASE (startup_arm_emit calls it). Prints nothing when none.
automate_watch_lines() {
  [ -d ".supervisor/automate" ] || return 0
  command -v ps >/dev/null 2>&1 || return 0
  local m pid pr cmd out=""
  for m in .supervisor/automate/*.merge-watch; do
    [ -f "$m" ] || continue
    pid="$(awk -F'\t' '$1=="pid"{print $2; exit}' "$m" 2>/dev/null)"
    pr="$(awk -F'\t' '$1=="pr_url"{print $2; exit}' "$m" 2>/dev/null)"
    case "$pid" in ''|*[!0-9]*) continue ;; esac
    [ -n "$pr" ] || continue
    kill -0 "$pid" 2>/dev/null || continue
    cmd="$(ps -ww -p "$pid" -o command= 2>/dev/null)"
    case "$cmd" in *automate-merge-watch.sh*) ;; *) continue ;; esac
    case "$cmd" in *" $pr"|*" $pr "*) ;; *) continue ;; esac
    out="${out}automate: a background watcher (pid $pid) is waiting for PR $pr to be merged, then it finishes run $(basename "$m" .merge-watch)"$'\n'
  done
  printf '%s' "${out%$'\n'}"
  return 0
}

# proc_attention_line — startup-arm block 6, and the resume/clear/compact sibling of
# automate_watch_lines (af/39g): ONE `**Background processes:** <n> need a look — <o> running
# longer than expected, <a> still running though the run …, <u> that look like the plugin's …` line when the sibling proc-registry.sh's
# `summary --scan` counts anything overdue, orphaned or unregistered; otherwise NOTHING. The
# registry is reached ONLY through that one call — classification lives in proc-registry.sh
# (its header is the contract; one `ps` snapshot, no network), never re-derived here. Fail-safe:
# an absent sibling, `proc-registry: summary — unavailable`, no output, or a line this parser does
# not recognise ⇒ no line (an unreadable registry is never reported as "items"). Gated like
# orphaned_worktrees_block on a plugin-active repo (or host mode), so a repo the plugin never ran
# in stays silent. Under HERMETIC_TEST_ENV=1 the registry redirects and the scan is skipped (the
# registry header's HERMETIC SCAN SKIP), which keeps the suites that run this hook off the live
# machine. `proc-registry.sh list --scan` lists registered entries AND the unregistered look-alikes;
# `reap` stops REGISTERED entries only, and an unregistered one is stopped through the guarded
# `proc-registry.sh stop-unregistered` (lstart + command-line hash re-checked) — `/janitor` offers both.
# DEFINED ABOVE THE CASE (startup_arm_emit calls it).
proc_attention_line() {
  [ -d ".supervisor" ] || [ "$SR_HOST" = 1 ] || return 0
  local here line o a u n
  here="$(cd "$(dirname "$SR_SELF")" 2>/dev/null && pwd)" || return 0
  [ -r "$here/proc-registry.sh" ] || return 0
  line="$(bash "$here/proc-registry.sh" summary --scan </dev/null 2>/dev/null | grep '^proc-registry: summary — ' | tail -n 1)"
  case "$line" in *" entries: "*" running, "*" overdue, "*" orphaned, "*" finished"*) ;; *) return 0 ;; esac
  o="$(printf '%s\n' "$line" | sed -n 's/.*, \([0-9][0-9]*\) overdue, .*/\1/p')"
  a="$(printf '%s\n' "$line" | sed -n 's/.*, \([0-9][0-9]*\) orphaned, .*/\1/p')"
  u="$(printf '%s\n' "$line" | sed -n 's/.*; \([0-9][0-9]*\) unregistered$/\1/p')"
  [ -n "$u" ] || u=0
  case "$o$a" in ''|*[!0-9]*) return 0 ;; esac
  [ -n "$o" ] && [ -n "$a" ] || return 0
  n=$((o + a + u))
  [ "$n" -gt 0 ] || return 0
  printf '**Background processes:** %s need a look — %s running longer than expected, %s still running though the run that started them is gone or finished, %s that look like the plugin'"'"'s but are not in its process list. List them with `proc-registry.sh list --scan`; stop the plugin'"'"'s own with `proc-registry.sh reap` (without --apply it only shows what it would stop), and the others with `/janitor`' "$n" "$o" "$a" "$u"
  return 0
}

# backlog_nudge_line — startup-arm block 7 (parallel-automate/25): ONE line, `Backlog items waiting for you
# to confirm whether they are done: <n>. Check and mark them with /backlog --verify`, when the backlog board
# counts n > 0 items in state `merged_unstamped`
# or `conflict`; otherwise NOTHING. Every number is the board's own (`totals` of the sibling
# `automate-helpers.sh backlog --json --offline`), never re-derived here. Gate ORDER mirrors
# curation_nudge_line: (a) permanent opt-out LOOMWRIGHT_BACKLOG_NUDGE=0|off|false|no; (b) the OWN
# cwd-relative `.supervisor/requirements` check (the shared bail below the case is never reached from
# the startup arm); (c) the CALENDAR-DAY marker $SR_STATE/.backlog-nudge-shown — when its first line is
# today's `date +%Y-%m-%d` the reader is NOT run, and an empty SR_STATE (host mode, no valid state dir)
# also skips the reader, so it can never run on every session; (d) the reader, backgrounded and bounded
# by LOOMWRIGHT_SR_BACKLOG_TIMEOUT seconds (default 10) with sr_pr_state's background + 0.1 s poll + kill
# idiom (bash 3.2 has no `timeout`), plus a wall-clock check on the same deadline. An absent sibling, a timeout, a non-zero exit or output that is not
# a JSON object with object `totals` ⇒ no line AND no marker (the next session retries). (e) A
# successful read stamps today's date whether or not a line prints: the check runs at most once per
# calendar day (one offline read a day), so an item that turns `merged_unstamped` later the same day
# waits for the next day's first session — `/backlog` shows it any time.
# OPERATOR COST (owner decision, deliberate): a timeout writes no marker, so on a tree whose offline read
# outlasts the deadline (a large requirements tree, or a loaded host) EVERY startup pays up to
# LOOMWRIGHT_SR_BACKLOG_TIMEOUT seconds and the nudge never prints. The operator's levers: raise
# LOOMWRIGHT_SR_BACKLOG_TIMEOUT above the read's real duration, or silence it with LOOMWRIGHT_BACKLOG_NUDGE=0.
# OFFLINE by construction: `--offline` makes no gh call and no right-size call. HONEST LIMIT: an item
# whose only merge evidence is a merged PR on GitHub (no run-file `- [x]` row, no `fleet closeout` line)
# is NOT counted `merged_unstamped` here — it reads what the board reads when gh fails (`unknown` or its
# open-path state); the live `/backlog` and `/backlog --verify` stay the authoritative check. A killed
# reader's own short-lived children are not chased (its stdio is a temp file, never this hook's pipe).
# DEFINED ABOVE THE CASE (startup_arm_emit calls it).
backlog_nudge_line() {
  case "${LOOMWRIGHT_BACKLOG_NUDGE:-}" in 0|off|false|no) return 0 ;; esac
  [ -d ".supervisor/requirements" ] || return 0
  local marker="" today here board tmo lim tmp pid i=0 rc n t0
  [ -n "$SR_STATE" ] && marker="$SR_STATE/.backlog-nudge-shown"
  [ -n "$marker" ] || return 0
  today="$(date +%Y-%m-%d 2>/dev/null)"
  [ -n "$today" ] || return 0
  if [ -f "$marker" ] && [ "$(head -n 1 "$marker" 2>/dev/null)" = "$today" ]; then
    return 0   # backlog-nudge: today's check already ran
  fi
  here="$(cd "$(dirname "$SR_SELF")" 2>/dev/null && pwd || echo .)"
  board="$here/automate-helpers.sh"
  [ -r "$board" ] || return 0
  tmo="${LOOMWRIGHT_SR_BACKLOG_TIMEOUT:-10}"
  case "$tmo" in ''|*[!0-9]*) tmo=10 ;; esac
  lim=$((tmo * 10))
  tmp="$(mktemp "${TMPDIR:-/tmp}/sr-backlog.XXXXXX" 2>/dev/null)" || return 0
  bash "$board" backlog --json --offline --root "$PWD" > "$tmp" 2>/dev/null < /dev/null &
  pid=$!
  t0=$SECONDS
  # Two bounds, whichever trips first: the tick count (sr_pr_state's idiom) and the wall clock via the
  # SECONDS builtin (no fork). Ticks alone stretch under load — each `sleep 0.1` is a fork+exec — so a
  # saturated machine could hold session start far past the configured seconds. `-gt` because SECONDS
  # has 1 s granularity: `-ge` could fire up to 1 s early.
  while kill -0 "$pid" 2>/dev/null; do
    if [ "$i" -ge "$lim" ] || [ $((SECONDS - t0)) -gt "$tmo" ]; then
      kill "$pid" 2>/dev/null; wait "$pid" 2>/dev/null; rm -f "$tmp"; return 0   # backlog-nudge: deadline
    fi
    sleep 0.1; i=$((i + 1))
  done
  wait "$pid"; rc=$?
  if [ "$rc" -ne 0 ]; then rm -f "$tmp"; return 0; fi
  n="$(jq -r 'if type == "object" and (.totals | type) == "object" then ((.totals.merged_unstamped // 0) + (.totals.conflict // 0)) else empty end' "$tmp" 2>/dev/null)"
  rm -f "$tmp"
  case "$n" in ''|*[!0-9]*) return 0 ;; esac
  # Braced redirection: same load-bearing shape as the curation marker above.
  { printf '%s\n' "$today" > "$marker"; } 2>/dev/null || true
  [ "$n" -gt 0 ] || return 0
  printf 'Backlog items waiting for you to confirm whether they are done: %s. Check and mark them with /backlog --verify' "$n"
  return 0
}

# followup_nudge_line — startup-arm block 8 (dismissed-followups/01): relays the ONE line of the sibling
# `automate-helpers.sh followup-nudge --root "$PWD"` (the line's only home — never rebuilt here), else
# NOTHING. Gates: the OWN cwd-relative `.supervisor/requirements/proposed` check (no drafts dir ⇒ no
# reader run at all); the reader backgrounded and bounded by LOOMWRIGHT_SR_FOLLOWUP_TIMEOUT seconds
# (default 5) with backlog_nudge_line's background + 0.1 s poll + kill idiom and the same wall-clock
# check (bash 3.2 has no `timeout`). An absent sibling, a timeout or empty output ⇒ no line. No marker:
# the requirement asks for none, so the line repeats at every startup while the oldest follow-up draft
# is past the threshold, and stops once it is bundled (followup-bundle) or dropped.
# DEFINED ABOVE THE CASE (startup_arm_emit calls it).
followup_nudge_line() {
  [ -d ".supervisor/requirements/proposed" ] || return 0
  local here helper tmo lim tmp pid i=0 t0 l
  here="$(cd "$(dirname "$SR_SELF")" 2>/dev/null && pwd || echo .)"
  helper="$here/automate-helpers.sh"
  [ -r "$helper" ] || return 0
  tmo="${LOOMWRIGHT_SR_FOLLOWUP_TIMEOUT:-5}"
  case "$tmo" in ''|*[!0-9]*) tmo=5 ;; esac
  lim=$((tmo * 10))
  tmp="$(mktemp "${TMPDIR:-/tmp}/sr-followup.XXXXXX" 2>/dev/null)" || return 0
  bash "$helper" followup-nudge --root "$PWD" > "$tmp" 2>/dev/null < /dev/null &
  pid=$!
  t0=$SECONDS
  while kill -0 "$pid" 2>/dev/null; do
    if [ "$i" -ge "$lim" ] || [ $((SECONDS - t0)) -gt "$tmo" ]; then
      kill "$pid" 2>/dev/null; wait "$pid" 2>/dev/null; rm -f "$tmp"; return 0   # followup-nudge: deadline
    fi
    sleep 0.1; i=$((i + 1))
  done
  wait "$pid" 2>/dev/null
  l="$(head -n 1 "$tmp" 2>/dev/null)"
  rm -f "$tmp"
  [ -n "$l" ] || return 0
  printf '%s' "$l"
  return 0
}

# sr_pr_state <url> [<max_ticks>] — prints `<state> <ticks>`: the state (MERGED |
# OPEN | CLOSED | unverified) from ONE time-bounded `gh pr view`, and the 0.1 s poll
# ticks it spent (bash 3.2 has no `timeout`: background it, poll every 0.1s, kill it
# on the deadline). The deadline is the SMALLER of LOOMWRIGHT_SR_GH_TIMEOUT seconds
# and <max_ticks> tenths — the caller's remaining overall budget. Absent gh, a
# failing or slow call, unparsable output ⇒ unverified. Resume/clear/compact only.
sr_pr_state() {
  local url="$1" max="${2:-}" gh="${LOOMWRIGHT_GH_BIN:-gh}" tmo="${LOOMWRIGHT_SR_GH_TIMEOUT:-5}" tmp pid i=0 rc st mg lim
  case "$tmo" in ''|*[!0-9]*) tmo=5 ;; esac
  lim=$((tmo * 10))
  case "$max" in ''|*[!0-9]*) ;; *) [ "$max" -lt "$lim" ] && lim="$max" ;; esac
  command -v "$gh" >/dev/null 2>&1 || { echo "unverified 0"; return 0; }
  tmp="$(mktemp "${TMPDIR:-/tmp}/sr-gh.XXXXXX" 2>/dev/null)" || { echo "unverified 0"; return 0; }
  "$gh" pr view "$url" --json state,mergedAt > "$tmp" 2>/dev/null < /dev/null &
  pid=$!
  while kill -0 "$pid" 2>/dev/null; do
    if [ "$i" -ge "$lim" ]; then
      kill "$pid" 2>/dev/null; wait "$pid" 2>/dev/null; rm -f "$tmp"; echo "unverified $i"; return 0
    fi
    sleep 0.1; i=$((i + 1))
  done
  wait "$pid"; rc=$?
  st="$(jq -r '.state // empty' "$tmp" 2>/dev/null)"; mg="$(jq -r '.mergedAt // empty' "$tmp" 2>/dev/null)"
  rm -f "$tmp"
  if [ "$rc" -ne 0 ]; then echo "unverified $i"
  elif [ "$st" = MERGED ] || [ -n "$mg" ]; then echo "MERGED $i"
  elif [ "$st" = OPEN ] || [ "$st" = CLOSED ]; then echo "$st $i"
  else echo "unverified $i"; fi
  return 0
}

# automate_inflight_lines — RESUME/CLEAR/COMPACT ONLY (it calls the forge): for
# each run file (`# Automate Run:` title, not `## Status: done`) whose `## Current`
# item line names a non-null item, a `…/pull/<n>` pr and a status other than
# `done`: MERGED ⇒ `automate: <run_id> item <item> PR <url> merged but not closed
# out — /automate --resume closes it out`; unverified (gh absent/failing/slow,
# past the 5-call cap, or reached once the overall LOOMWRIGHT_SR_GH_DEADLINE budget
# is spent — no call is made then) ⇒ `automate: <run_id> item <item> PR <url> merge
# state unverified`; OPEN/CLOSED ⇒ nothing. No in-flight PR ⇒ no call, nothing printed.
# /automate run-file title ERE — a byte-identical COPY of automate-helpers.sh's _RUN_TITLE_BOM and
# RUN_TITLE_ERE (is_run_file; its header states the tolerated forms: leading BOM, up to 3 spaces of
# indent, any case). This hook does not source the helper; test-session-resume.sh asserts the copies
# match (S3 wave-1 review: a narrower private pattern here skipped BOM run files silently).
_RUN_TITLE_BOM="$(printf '\357\273\277')"
RUN_TITLE_ERE="^(${_RUN_TITLE_BOM})? {0,3}#[[:blank:]]*[Aa][Uu][Tt][Oo][Mm][Aa][Tt][Ee][[:blank:]]+[Rr][Uu][Nn][[:blank:]]*:"
automate_inflight_lines() {
  [ -d ".supervisor/automate" ] || return 0
  local f cl item st pr state calls=0 out="" r used left dl="${LOOMWRIGHT_SR_GH_DEADLINE:-8}"
  case "$dl" in ''|*[!0-9]*) dl=8 ;; esac
  left=$((dl * 10))   # the overall budget, in sr_pr_state's 0.1 s ticks
  for f in .supervisor/automate/*.md; do
    [ -f "$f" ] || continue
    env LC_ALL=C grep -qE "$RUN_TITLE_ERE" "$f" 2>/dev/null || continue
    grep -qE '^## Status:[[:space:]]*done' "$f" 2>/dev/null && continue
    cl="$(awk '/^## Current/{c=1;next} /^## /{c=0} c && /^- item: /{print; exit}' "$f" 2>/dev/null)"
    [ -n "$cl" ] || continue
    item="$(awk 'BEGIN{FS=" [|] "} {sub(/^- /,""); for(i=1;i<=NF;i++) if (index($i, "item: ")==1) {print substr($i, 7); exit}}' <<<"$cl")"
    st="$(awk 'BEGIN{FS=" [|] "} {for(i=1;i<=NF;i++) if (index($i, "status: ")==1) {print substr($i, 9); exit}}' <<<"$cl")"
    pr="$(awk 'BEGIN{FS=" [|] "} {for(i=1;i<=NF;i++) if (index($i, "pr: ")==1) {print substr($i, 5); exit}}' <<<"$cl")"
    [ -n "$item" ] && [ "$item" != null ] && [ "$st" != done ] || continue
    case "$pr" in http://*/pull/*|https://*/pull/*) ;; *) continue ;; esac
    if [ "$calls" -ge 5 ] || [ "$left" -le 0 ]; then state=unverified
    else
      calls=$((calls + 1)); r="$(sr_pr_state "$pr" "$left")"; state="${r%% *}"; used="${r##* }"
      case "$used" in ''|*[!0-9]*) used=0 ;; esac
      left=$((left - used))
    fi
    case "$state" in
      MERGED) out="${out}automate: $(basename "$f" .md) item $item PR $pr merged but not closed out — /automate --resume closes it out"$'\n' ;;
      unverified) out="${out}automate: $(basename "$f" .md) item $item PR $pr merge state unverified"$'\n' ;;
    esac
  done
  printf '%s' "${out%$'\n'}"
  return 0
}

# SIZE BOUND (STARTUP_MAX_CHARS — the same 8000 as the resume arm's MAX_CHARS, inside SessionStart's
# 10,000-char additionalContext cap): every other block is read FIRST, and the leftover-worktrees
# section gets only the room they leave (`room`), so it is the one block that gives way — its rows are
# dropped from the end (orphaned_worktrees_block). The final cap below is a last resort for a startup
# whose OTHER blocks alone pass the bound; it cuts from the end.
STARTUP_MAX_CHARS=8000

# config_advisory_line — the run-start config check's advisory (BOTH arms: a part of startup_arm_emit,
# and Section 1.8 on resume/clear/compact). Relays the ONE line `config-integrity.sh check --report`
# prints on a refusing status (the line's only home — never rebuilt here; `absent` / `match` print
# nothing), else NOTHING. Gates: the OWN cwd-relative `.supervisor/` check (the plugin-active gate;
# on resume it sits behind the shared bail as well), the session id and hooks-live dir the marker
# write above resolved (SR_SID / SR_LIVE), and the once-per-session dedupe
# `<git common dir>/loomwright/hooks-advised/<session_id>` — present ⇒ no check at all; written only
# when a line is printed, and pruned like the markers (7 days, never this session's). The check runs
# backgrounded under CONFIG_ADVISORY_TIMEOUT seconds (backlog_nudge_line's 0.1 s ticks + SECONDS wall
# clock); on the deadline its children (the `claude --version` it waits on) are killed with it and
# nothing is printed. `--report` writes nothing in the repo (config-integrity.sh's header), so this
# helper's only writes are the dedupe file and its own temp file. A missing sibling, a timeout or
# empty output ⇒ no line. DEFINED ABOVE THE CASE (startup_arm_emit calls it).
CONFIG_ADVISORY_TIMEOUT=3
config_advisory_line() {
  [ -d ".supervisor" ] || return 0
  [ -n "$SR_SID" ] && [ -n "$SR_LIVE" ] || return 0
  local adv here ci tmo="$CONFIG_ADVISORY_TIMEOUT" lim tmp pid i=0 t0 l
  adv="${SR_LIVE%/hooks-live}/hooks-advised"
  [ -e "$adv/$SR_SID" ] && return 0   # config-advisory: already shown this session
  here="$(cd "$(dirname "$SR_SELF")" 2>/dev/null && pwd || echo .)"
  ci="$here/config-integrity.sh"
  [ -r "$ci" ] || return 0
  lim=$((tmo * 10))
  tmp="$(mktemp "${TMPDIR:-/tmp}/sr-config.XXXXXX" 2>/dev/null)" || return 0
  bash "$ci" check --project "$PWD" --session-id "$SR_SID" --report > "$tmp" 2>/dev/null < /dev/null &
  pid=$!
  t0=$SECONDS
  while kill -0 "$pid" 2>/dev/null; do
    if [ "$i" -ge "$lim" ] || [ $((SECONDS - t0)) -gt "$tmo" ]; then
      pkill -P "$pid" 2>/dev/null; kill "$pid" 2>/dev/null; wait "$pid" 2>/dev/null
      rm -f "$tmp"; return 0   # config-advisory: deadline
    fi
    sleep 0.1; i=$((i + 1))
  done
  wait "$pid" 2>/dev/null
  l="$(head -n 1 "$tmp" 2>/dev/null)"
  rm -f "$tmp"
  [ -n "$l" ] || return 0
  mkdir -p "$adv" 2>/dev/null && touch "$adv/$SR_SID" 2>/dev/null
  find "$adv" -mindepth 1 -maxdepth 1 -type f -mtime +7 ! -name "$SR_SID" -delete 2>/dev/null
  printf '%s' "$l"
  return 0
}

startup_arm_emit() {
  local config="" curation="" stranded="" orphans="" metahint="" watchers="" procs="" backlog="" followup="" body="" nl rest="" room part
  nl=$'\n'
  config="$(config_advisory_line 2>/dev/null)"
  curation="$(curation_nudge_line)"
  stranded="$(stranded_briefs_startup_line)"
  load_meta_hint; metahint="$META_HINT"
  watchers="$(automate_watch_lines 2>/dev/null)"
  procs="$(proc_attention_line 2>/dev/null)"
  backlog="$(backlog_nudge_line 2>/dev/null)"
  followup="$(followup_nudge_line 2>/dev/null)"
  for part in "$config" "$curation" "$stranded" "$metahint" "$watchers" "$procs" "$backlog" "$followup"; do
    [ -n "$part" ] && rest="${rest:+$rest$nl}$part"
  done
  room=$((STARTUP_MAX_CHARS - ${#rest}))
  [ -n "$rest" ] && room=$((room - 1))
  [ "$room" -gt 0 ] || room=0
  orphans="$(orphaned_worktrees_block "$room")"
  body="$config"
  [ -n "$curation" ] && body="${body:+$body$nl}$curation"
  [ -n "$stranded" ] && body="${body:+$body$nl}$stranded"
  [ -n "$orphans" ] && body="${body:+$body$nl}$orphans"
  [ -n "$metahint" ] && body="${body:+$body$nl}$metahint"
  [ -n "$watchers" ] && body="${body:+$body$nl}$watchers"
  [ -n "$procs" ] && body="${body:+$body$nl}$procs"
  [ -n "$backlog" ] && body="${body:+$body$nl}$backlog"
  [ -n "$followup" ] && body="${body:+$body$nl}$followup"
  [ -n "$body" ] || return 0
  if [ "${#body}" -gt "$STARTUP_MAX_CHARS" ]; then
    body="$(printf '%s' "$body" | head -c "$((STARTUP_MAX_CHARS - 32))")"$'\n'"... [truncated]"
  fi
  printf '%s' "$body" \
    | { iconv -c -f UTF-8 -t UTF-8 2>/dev/null || cat; } \
    | jq -Rs '{hookSpecificOutput: {hookEventName: "SessionStart", additionalContext: .}}' 2>/dev/null \
    || true
  return 0
}

# Only fire the prior-state summary on resume / clear / compact. Startup is a
# fresh session — it gets the startup-arm blocks listed in the header in ONE
# envelope and NOTHING else (see the SEAM NOTE in the header): no observability
# probe, no prior-session header, no sections, no recovery hints, no house-rules
# nudge.
case "$SOURCE" in
  resume|clear|compact) ;;
  startup) startup_arm_emit; exit 0 ;;
  *) exit 0 ;;
esac

# ---- Bail if no plugin state at all ----------------------------------------
# Branch mode: a clone whose run history was never pulled may have NO .supervisor/ at all, which is
# exactly when the one hint line matters — so it alone is emitted; mode off keeps the silent bail.
load_meta_hint
if [ ! -d ".supervisor" ]; then
  if [ -n "$META_HINT" ]; then
    printf '%s' "$META_HINT" | jq -Rs '{hookSpecificOutput: {hookEventName: "SessionStart", additionalContext: .}}' 2>/dev/null || true
  fi
  exit 0
fi

# ---- Build the summary -----------------------------------------------------
# Compose into a temporary buffer. Hard cap at 8000 chars (well under
# Claude Code's 10K SessionStart additionalContext limit).
SUMMARY=""

append() {
  SUMMARY="$SUMMARY$1"
}

# ---- Observability health probe (ST3) ---------------------------------------
# Warns (bounded, debounced) when the user has telemetry configured but the
# OTLP observability stack is unreachable. Design constraints:
#   - Gate: BOTH .env.CLAUDE_CODE_ENABLE_TELEMETRY and
#     .env.OTEL_EXPORTER_OTLP_ENDPOINT must be present and non-empty in
#     ~/.claude/settings.json, and CLAUDE_CODE_ENABLE_TELEMETRY must not be
#     an explicit-off value ("0" / "false" — treated as unconfigured). If
#     either is absent/empty/off — or the settings file, jq, or curl is
#     missing — return immediately with ZERO output delta (AC5:
#     byte-for-byte identical to the pre-probe hook output).
#   - Probe: `curl --max-time 1` against the base of the configured OTLP
#     endpoint (any HTTP response, even 404, means the collector is up;
#     connection refused / timeout means down — hence no `-f`).
#   - Down → append a warning section to SUMMARY (so it inherits the
#     MAX_CHARS cap and stays under the 10K additionalContext bound), fire
#     notify-desktop.sh best-effort, and write a 24h debounce marker. A
#     fresh (<24h) marker suppresses the whole warning, including the
#     notification.
#   - Healthy → silent.
#   - NEVER invokes docker / docker compose — it only PRINTS the restart
#     command for the user. Every failure path returns 0 (graceful
#     degradation per skills/error-handling).
observability_probe() {
  # Gate — unconfigured / missing tooling → strict no-op.
  command -v jq >/dev/null 2>&1 || return 0
  command -v curl >/dev/null 2>&1 || return 0
  local settings="${HOME:-}/.claude/settings.json"
  [ -n "${HOME:-}" ] || return 0
  [ -f "$settings" ] || return 0
  local telemetry endpoint
  telemetry="$(jq -r '.env.CLAUDE_CODE_ENABLE_TELEMETRY // empty' "$settings" 2>/dev/null || true)"
  endpoint="$(jq -r '.env.OTEL_EXPORTER_OTLP_ENDPOINT // empty' "$settings" 2>/dev/null || true)"
  # Explicit-off ("0" / "false") is treated the same as unconfigured — a user
  # who deliberately disabled telemetry must not get down-stack warnings.
  case "$telemetry" in ""|0|false) return 0 ;; esac
  [ -n "$endpoint" ] || return 0

  # Derive the health URL: strip a trailing slash and any OTLP signal path
  # (/v1/traces|metrics|logs), then probe the base. The OTLP HTTP collector
  # answers ANY path with an HTTP response when up; curl without -f exits 0
  # on any response and non-zero only on connect failure / timeout.
  local base="$endpoint"
  base="${base%/}"
  base="${base%/v1/traces}"
  base="${base%/v1/metrics}"
  base="${base%/v1/logs}"
  # --connect-timeout bounds DNS/connect separately from --max-time (total
  # response); both keep this SessionStart probe from ever stalling startup.
  if curl -s -o /dev/null --connect-timeout 1 --max-time 1 "$base/" 2>/dev/null; then
    return 0 # healthy → silent
  fi

  # Down. 24h debounce: a fresh marker suppresses the entire warning.
  local obs_dir="${HOME}/.claude/loomwright/observability"
  local marker="$obs_dir/.last-warned"
  if [ -f "$marker" ] && [ -n "$(find "$marker" -mmin -1440 2>/dev/null)" ]; then
    return 0
  fi

  # Restart command convention: ALWAYS carry -p loomwright-observability —
  # the project name the init flow uses. Belt-and-braces with the
  # COMPOSE_PROJECT_NAME baked into the stack's generated .env: a command
  # without BOTH would derive project "observability" from the directory
  # basename and start a SECOND parallel stack on fresh empty volumes
  # (orphaning existing traces + port conflicts). Explicit -p is correct on
  # any compose version, from any cwd.
  append "### Observability stack unreachable"$'\n'
  append "Telemetry is configured (OTEL_EXPORTER_OTLP_ENDPOINT=$endpoint) but the endpoint did not respond within 1s."$'\n'
  append "- Restart it: \`docker compose -p loomwright-observability -f ~/.claude/loomwright/observability/docker-compose.yml up -d\`"$'\n'
  append "- Or run \`/setup observability\` to repair the stack."$'\n\n'

  # Best-effort desktop notification via the sibling helper. Never fails the
  # hook; notify-desktop.sh itself always exits 0.
  local script_dir
  script_dir="$(cd "$(dirname "$SR_SELF")" 2>/dev/null && pwd || echo .)"
  if [ -r "$script_dir/notify-desktop.sh" ]; then
    printf '{"hook_event_name":"Notification","notification_type":"observability_down","message":"Observability stack is down — restart: docker compose -p loomwright-observability -f ~/.claude/loomwright/observability/docker-compose.yml up -d"}' \
      | bash "$script_dir/notify-desktop.sh" >/dev/null 2>&1 || true
  fi

  mkdir -p "$obs_dir" 2>/dev/null || true
  : > "$marker" 2>/dev/null || true
  return 0
}

# ---- No-house-rules nudge (rules enforcement slice #3b-ii) ------------------
# Advisory, fail-safe, debounced nudge that fires ONLY in a plugin-active repo
# (`.supervisor/` present — guaranteed past the bail above) that has NO
# applicable house rules, telling the user to author some. Cold-start onboarding
# of a truly-fresh repo is `/setup rules`' job, NOT this nudge — that is why the
# nudge lives strictly AFTER the `[ ! -d ".supervisor" ]` bail. Design:
#   - Gate on the READER'S OUTPUT being EMPTY (not on bare file existence): the
#     sibling read-rules.sh emits ALL valid rules and EMPTY stdout when zero
#     valid rules survive — covering an absent .agent/rules/ dir, an empty dir,
#     AND a store that holds ONLY invalid rules (all-skipped ⇒ zero valid ⇒
#     empty). So gating on empty output correctly fires the nudge for an
#     all-invalid store, and NEVER fires when ≥1 valid rule is present.
#   - THE NO-ARG CALL BELOW IS LOAD-BEARING — DO NOT "SCOPE" IT. read-rules.sh
#     routes on each rule's `applies_to` when it is given touched paths, but a
#     ZERO-ARG call fails OPEN and stays REPO-WIDE by contract, precisely so
#     this gate keeps seeing every valid rule. Passing a path set here would
#     make the nudge fire on any repo whose rules all happened to be scoped
#     elsewhere — i.e. tell a repo that HAS house rules that it has none. See
#     "PATH ROUTING" in read-rules.sh's header and skills/rules/SKILL.md §3;
#     pinned by test-read-rules.sh (j4) and test-rules-seams.sh [shape ii].
#   - read-rules.sh always exits 0 and is fail-safe (absent reader / jq missing /
#     malformed store ⇒ treated as "no nudge or safe skip", never an error). A
#     failure to even run the reader ⇒ skip the nudge (do NOT fire on an error).
#   - Debounced via an mtime-windowed marker under the already-present
#     .supervisor/ (mirrors the observability-probe 24h debounce mechanism): a
#     fresh (<24h) marker suppresses the nudge; when shown, the marker is touched
#     so it fires at most once per window.
#   - Appends exactly ONE advisory line to SUMMARY (so it inherits the MAX_CHARS
#     cap and stays under the 10K additionalContext bound).
# Every path returns 0 (graceful degradation per skills/error-handling +
# skills/monitoring-observability fail-safe idioms).
rules_nudge() {
  # Permanent opt-out: a team that has DELIBERATELY chosen not to adopt house
  # rules can silence the nudge for good via LOOMWRIGHT_RULES_NUDGE=0|off|false
  # (mirrors the observability probe's env-block gate — the 24h marker only
  # re-suppresses per-window, so without this the nudge would recur forever for
  # a rules-averse repo). Set ⇒ silent no-op.
  case "${LOOMWRIGHT_RULES_NUDGE:-}" in 0|off|false|no) return 0 ;; esac

  # Host mode: read-rules.sh appends .supervisor/logs/memory.log (a repo write),
  # so the reader is not run and there is no rules nudge.
  [ "$SR_HOST" = 1 ] && return 0

  # Locate the sibling reader. If it's not readable, safe-skip (no nudge).
  local script_dir reader
  script_dir="$(cd "$(dirname "$SR_SELF")" 2>/dev/null && pwd || echo .)"
  reader="$script_dir/read-rules.sh"
  [ -r "$reader" ] || return 0

  # Run the reader; gate on EMPTY stdout. A non-zero exit or any read error is
  # treated as "cannot determine ⇒ no nudge" (never fire on an error path).
  local rules_out
  rules_out="$(bash "$reader" 2>/dev/null || true)"
  # Non-empty ⇒ ≥1 valid rule present ⇒ NEVER nudge.
  [ -z "$rules_out" ] || return 0

  # Debounce: a fresh (<24h) marker suppresses the nudge. The marker lives under
  # the guaranteed-present .supervisor/ (we are past the bail).
  local marker="$SR_STATE/.rules-nudge-shown"
  if [ -f "$marker" ] && [ -n "$(find "$marker" -mmin -1440 2>/dev/null)" ]; then
    return 0
  fi

  # Fire: append exactly ONE advisory line, then stamp the debounce marker.
  append "### House rules"$'\n'
  append "No committed house rules found — run \`/rules suggest\` to propose some, or \`/rules add\` to author."$'\n\n'
  # Braces load-bearing — see curation_nudge_line's marker write: a bare
  # `: > "$m" 2>/dev/null` still prints the redirection error to stderr.
  { : > "$marker"; } 2>/dev/null || true
  return 0
}

append "## Loomwright — prior-session context ($SOURCE)"$'\n\n'

# Section 0: observability health probe (appends only when configured + down,
# and not debounced; placed right after the header so the warning survives the
# tail-truncating MAX_CHARS cap) ----
observability_probe

# Section 0.5: no-house-rules nudge (advisory, debounced, fail-safe) ----
rules_nudge

# Section 0.6: curation cadence nudge (advisory, debounced, fail-safe) ----
# Same line the startup arm emits; here it is appended to SUMMARY so it inherits
# the MAX_CHARS cap. Emits NOTHING when nothing is pending (no empty header).
CURATION_LINE="$(curation_nudge_line)"
if [ -n "$CURATION_LINE" ]; then
  append "$CURATION_LINE"$'\n\n'
fi

# Section 1: in-progress Supervisor briefs — RECONCILED, not asserted ----
#
# HISTORY (do not regress): this section used to list every file in
# .supervisor/jobs/in-progress/ under the heading "In-progress briefs
# (Supervisor was mid-run)". That heading is an ASSERTION the hook cannot
# make. The brief lifecycle move to done/ is a PROMPT-INSTRUCTED completion-tail
# step (skills/self-heal-advisory/completion-tail.md step 2), so an agent that dies before
# reaching it — e.g. a Phase 4.5 reviewer failing with a server error, observed
# 2026-08-30 on PR #160 — strands a brief whose PR has already merged and
# shipped. The old wording then pointed the reader at `/supervisor --continue`
# for work that was already on the base branch, and repeated that lie every
# session until a human moved the file by hand.
#
# We now classify via the sibling reconcile-jobs.sh and report only what the
# disk can evidence. That script reads merge evidence OFFLINE (it never asks the
# forge about PR state) precisely because this hook runs it on every
# resume/clear/compact AND, stranded-only, on every fresh startup, where a
# network round-trip would be a latency and offline-correctness problem. Its one
# possible network touch is the base-branch name: when no `.base_branch` is
# configured and origin/HEAD is unset, resolve-base-branch.sh tries ONE
# `git remote set-head origin -a` and then `gh repo view` — resolved once per
# run in the parent shell, never once per brief.
#
# Fail-safe: an absent, unreadable or silent reconciler falls back to a NEUTRAL
# listing — never back to the old claim. Nothing here can fail the hook.
HAS_UNKNOWN_BRIEF=0
if compgen -G ".supervisor/jobs/in-progress/*.md" > /dev/null 2>&1; then
  SR_DIR="$(cd "$(dirname "$SR_SELF")" 2>/dev/null && pwd || echo .)"
  RECONCILER="$SR_DIR/reconcile-jobs.sh"
  PORCELAIN=""
  # Same mechanical half as the startup arm: a merge the disk proves is moved
  # now, and reported as such; everything else is classified and reported.
  # Host mode: classify only, no brief moves (repo content).
  if [ "$SR_HOST" = 1 ]; then
    [ -r "$RECONCILER" ] && PORCELAIN="$(bash "$RECONCILER" --porcelain 2>/dev/null || true)"
  else
    [ -r "$RECONCILER" ] && PORCELAIN="$(bash "$RECONCILER" --repair-merged --porcelain 2>/dev/null || true)"
  fi

  if [ -z "$PORCELAIN" ]; then
    append "### In-progress briefs (state UNVERIFIED — reconciler unavailable)"$'\n'
    for f in .supervisor/jobs/in-progress/*.md; do
      [ -f "$f" ] || continue
      append "- $f"$'\n'
    done
    append $'\n'
    HAS_UNKNOWN_BRIEF=1
  else
    STRANDED=""
    UNKNOWN=""
    REPAIRED=""
    while IFS=$'\t' read -r st path ev; do
      [ -n "${st:-}" ] || continue
      case "$st" in
        unknown)  UNKNOWN="${UNKNOWN}- ${path}"$'\n' ;;
        repaired) REPAIRED="${REPAIRED}- ${path} → .supervisor/jobs/done/"$'\n'"  - evidence: ${ev}"$'\n' ;;
        *)        STRANDED="${STRANDED}- ${path}"$'\n'"  - evidence: ${ev}"$'\n' ;;
      esac
    done <<< "$PORCELAIN"

    if [ -n "$REPAIRED" ]; then
      append "### Repaired briefs — lifecycle move completed mechanically at SessionStart"$'\n'
      append "The disk proved these finished (run file or merge commit on the local base ref, or the completion tail's own Outcome already in done/); reconcile-jobs.sh --repair-merged moved them. Nothing to resume."$'\n'
      append "$REPAIRED"
      append $'\n'
    fi
    if [ -n "$STRANDED" ]; then
      append "### Stranded briefs — lifecycle move never ran (NOT resumable)"$'\n'
      append "These briefs sit in in-progress/ but the disk says their work already completed."$'\n'
      append "Do NOT resume them. Finish the move with: \`bash $RECONCILER --repair\`"$'\n'
      append "$STRANDED"
      append $'\n'
    fi
    if [ -n "$UNKNOWN" ]; then
      append "### In-progress briefs (possibly mid-run — UNVERIFIED)"$'\n'
      append "No offline evidence either way; unverified is not the same as stale."$'\n'
      append "$UNKNOWN"
      append $'\n'
      HAS_UNKNOWN_BRIEF=1
    fi
  fi
fi

# Section 1.5: orphaned worktrees (advisory, v15.66.0) — same helper as the
# startup arm; silent unless the sibling reader prints a live orphan.
ORPHANS_SR="$(orphaned_worktrees_block)"
[ -n "$ORPHANS_SR" ] && append "$ORPHANS_SR"$'\n\n'

# Section 1.6: /automate in-flight items (automate-followups/32) — the bounded
# forge read (≤5 time-bounded gh calls) + the local live-watcher lines. Nothing to
# report ⇒ no header. stderr swallowed: a killed background gh prints "Terminated".
AUTOMATE_SR="$(automate_inflight_lines 2>/dev/null)"
WATCH_SR="$(automate_watch_lines 2>/dev/null)"
if [ -n "$AUTOMATE_SR$WATCH_SR" ]; then
  append "### /automate in-flight items (advisory)"$'\n'
  [ -n "$AUTOMATE_SR" ] && append "$AUTOMATE_SR"$'\n'
  [ -n "$WATCH_SR" ] && append "$WATCH_SR"$'\n'
  append $'\n'
fi
# Section 1.7: background processes (af/39g) — the startup arm's block 6 on this arm too:
# one line from `proc-registry.sh summary --scan`, own line, no heading; nothing to report ⇒ nothing.
PROCS_SR="$(proc_attention_line 2>/dev/null)"
[ -n "$PROCS_SR" ] && append "$PROCS_SR"$'\n\n'
# Section 1.8: the run-start config check (config-integrity.sh `check --report`) — the startup arm's
# first part on this arm too: one line on a refusing status, once per session; otherwise nothing.
CONFIG_SR="$(config_advisory_line 2>/dev/null)"
[ -n "$CONFIG_SR" ] && append "$CONFIG_SR"$'\n\n'

# Section 2: recent failed jobs (last 5 by mtime) ----
if compgen -G ".supervisor/jobs/failed/*.md" > /dev/null 2>&1; then
  append "### Recent failed briefs (last 5)"$'\n'
  # ls -t sorts newest first; head -5 caps the count
  for f in $(ls -t .supervisor/jobs/failed/*.md 2>/dev/null | head -5); do
    append "- $f"$'\n'
  done
  append $'\n'
fi

# Section 2a: drains that died without a result (red-team-hardening item 04) ----
#
# A `.supervisor/review-dispatch/<hash>.died` marker means a detached review
# drain (dispatch-pr-review.sh's wrapper trap) exited WITHOUT ever printing a
# terminal REVIEW_HEAL_RESULT block — e.g. a scoped-check wait the model
# backgrounded and then ended its turn on (under `claude -p`, turn-end IS
# process exit). The marker is NOT a decision (it is not READY/ESCALATED) —
# it means no decision was ever produced. Bounded to 5 entries, same
# newest-first convention as Section 2 above, and stays inside MAX_CHARS.
if compgen -G ".supervisor/review-dispatch/*.died" > /dev/null 2>&1; then
  append "### Drains that died without a result (last 5)"$'\n'
  append "A detached review drain exited without ever producing REVIEW_HEAL_RESULT — not a decision, a silent death."$'\n'
  for f in $(ls -t .supervisor/review-dispatch/*.died 2>/dev/null | head -5); do
    died_pr="$(awk -F'\t' '$1=="pr_url"{print $2; exit}' "$f" 2>/dev/null || true)"
    died_attempt="$(awk -F'\t' '$1=="attempt"{print $2; exit}' "$f" 2>/dev/null || true)"
    if [ -n "$died_pr" ]; then
      append "- $died_pr (attempt ${died_attempt:-1}) — marker: $f"$'\n'
    else
      append "- $f (pr_url unreadable)"$'\n'
    fi
  done
  append "Re-run \`/review-pr --until-mergeable <pr-url>\` to retry manually, or see \`docs/PITFALLS.md\`."$'\n'
  append $'\n'
fi

# Section 2.5: System Twin contract-store health ----
#
# WHY THIS IS A RESUME SECTION AND NOT JUST A LOG LINE (incident of 2026-09-01). The read gate
# already dropped every unverified contract and already recorded each drop in
# .supervisor/logs/twin.log. Both were correct and both were useless: the drops were only
# discoverable by opening a log nobody opens, and the gate's OUTPUT for "all 21 dropped" was
# indistinguishable from "nothing stored", so Phase 4.5 twin enrichment, the Phase 4.5 delta line
# and /dreaming's contract-drift input all recorded `skipped` and carried on. The capability was
# gone for two weeks with every gate green. A silent capability loss needs a surface a human
# actually passes, and this hook is that surface.
#
# Cheap by construction: the reader is only invoked when the store has files at all (the compgen
# below), so an empty store — the overwhelmingly common case in a user project — costs one glob.
# Fail-safe like everything else here: an absent or silent reader appends nothing and the hook
# still exits 0.
# Host mode: read-system-contract.sh appends .supervisor/logs/twin.log (a repo
# write), so this section does not run there.
if [ "$SR_HOST" != 1 ] && compgen -G ".supervisor/twin/contracts/*.md" > /dev/null 2>&1; then
  TWIN_DIR_SR="$(cd "$(dirname "$SR_SELF")" 2>/dev/null && pwd || echo .)"
  TWIN_READER="$TWIN_DIR_SR/read-system-contract.sh"
  TWIN_REPAIR="$TWIN_DIR_SR/reprovenance-twin-contracts.sh"
  if [ -r "$TWIN_READER" ]; then
    # Captured into a variable, then matched with a herestring. `reader | grep -m1` would send
    # SIGPIPE to the reader the moment the line matched, which is the shape that silently loses a
    # status; and the reader's stdout is small enough that buffering it costs nothing.
    TWIN_OUT="$(bash "$TWIN_READER" 2>/dev/null || true)"
    TWIN_STATUS="$(grep -m1 '^twin_store_status:' <<< "$TWIN_OUT" || true)"
    case "$TWIN_STATUS" in
      "twin_store_status: dark"*)
        append "### System Twin contract store is DARK — no consumer is receiving anything"$'\n'
        append "\`$TWIN_STATUS\`"$'\n'
        append "Every stored contract fails provenance verification, so the read gate withholds all of them. Downstream (Phase 4.5 twin enrichment, the Phase 4.5 delta line, /dreaming's contract-drift input) this looks EXACTLY like an empty store and is recorded as \`skipped\`."$'\n'
        append "Cause: the bodies were changed outside \`write-system-contract.sh\` (a tree-wide edit, a rename or a scrub pass), so their hashes are absent from the ledger. The gate is working — do NOT weaken it."$'\n'
        append "Inspect: \`bash $TWIN_REPAIR\` — then \`--confirm\` to bless the current bodies."$'\n\n'
        ;;
      "twin_store_status: degraded"*)
        append "### System Twin contract store is DEGRADED"$'\n'
        append "\`$TWIN_STATUS\`"$'\n'
        append "Some stored contracts fail provenance and are withheld from every consumer; the rest are served normally."$'\n'
        append "Inspect: \`bash $TWIN_REPAIR\`"$'\n\n'
        ;;
    esac
  fi
fi

# Section 3: tail of state.md ----
if [ -f ".supervisor/state.md" ]; then
  append "### Last 5 lines of .supervisor/state.md"$'\n'
  append '```'$'\n'
  TAIL_OUT="$(tail -5 .supervisor/state.md 2>/dev/null || true)"
  if [ -n "$TAIL_OUT" ]; then
    append "$TAIL_OUT"$'\n'
  else
    append "(state.md exists but is empty)"$'\n'
  fi
  append '```'$'\n\n'
fi

# Section 4: last 3 entries from the most recent session log ----
if compgen -G ".supervisor/logs/*.jsonl" > /dev/null 2>&1; then
  # Pick the most-recently-modified log file. The shared session-log
  # convention is .supervisor/logs/{session_id}.jsonl per CLAUDE.md.
  LATEST_LOG="$(ls -t .supervisor/logs/*.jsonl 2>/dev/null | head -1)"
  if [ -n "$LATEST_LOG" ] && [ -f "$LATEST_LOG" ]; then
    append "### Last 3 entries from $LATEST_LOG"$'\n'
    append '```'$'\n'
    LOG_TAIL="$(tail -3 "$LATEST_LOG" 2>/dev/null || true)"
    if [ -n "$LOG_TAIL" ]; then
      append "$LOG_TAIL"$'\n'
    else
      append "(log file is empty)"$'\n'
    fi
    append '```'$'\n\n'
  fi
fi

# Section 5: autonomous loop state (if any recent runs) ----
if compgen -G ".supervisor/autonomous/*/state.json" > /dev/null 2>&1; then
  RECENT_AUTO=""
  for f in .supervisor/autonomous/*/state.json; do
    [ -f "$f" ] || continue
    # Within last 24h?
    if [ -n "$(find "$f" -mmin -1440 2>/dev/null)" ]; then
      RECENT_AUTO="$RECENT_AUTO- $f"$'\n'
    fi
  done
  if [ -n "$RECENT_AUTO" ]; then
    append "### Active /autonomous sessions (state.json modified within 24h)"$'\n'
    append "$RECENT_AUTO"$'\n'
  fi
fi

# Section 5b: stale run lock (red-team-hardening/06 — run-lock.sh) ----
if [ -d ".supervisor/run.lock" ]; then
  LOCK_META=".supervisor/run.lock/meta"
  LK_OWNER="$(awk -F'\t' '$1=="owner"{print $2; exit}' "$LOCK_META" 2>/dev/null)"
  LK_PID="$(awk -F'\t' '$1=="pid"{print $2; exit}' "$LOCK_META" 2>/dev/null)"
  LK_TS="$(awk -F'\t' '$1=="ts"{print $2; exit}' "$LOCK_META" 2>/dev/null)"
  LK_SESSION="$(awk -F'\t' '$1=="session_id"{print $2; exit}' "$LOCK_META" 2>/dev/null)"
  LK_NOW="$(date +%s 2>/dev/null || echo 0)"
  LK_AGE=-1
  if [ -n "$LK_TS" ] && [ "$LK_TS" -ge 0 ] 2>/dev/null; then
    LK_AGE=$((LK_NOW - LK_TS))
  fi
  # Liveness is run-lock.sh's own verdict (`liveness`: kill -0 AND the
  # pid_start fingerprint), never restated here — a reused pid reads dead
  # exactly as the next acquire will read it. Unreadable/absent ⇒ unknown.
  LK_ALIVE="unknown"
  if [ -n "$LK_PID" ]; then
    LK_RL="$(cd "$(dirname "$SR_SELF")" 2>/dev/null && pwd)/run-lock.sh"
    case "$(bash "$LK_RL" liveness --root "$PWD" 2>/dev/null)" in
      alive) LK_ALIVE="alive" ;;
      dead)  LK_ALIVE="dead" ;;
    esac
  fi
  append "### Stale run lock"$'\n'
  append "\`.supervisor/run.lock\` is held: owner=${LK_OWNER:-?} pid=${LK_PID:-?} (${LK_ALIVE}) session_id=${LK_SESSION:-?} age=${LK_AGE}s"$'\n'
  if [ "$LK_ALIVE" = "dead" ] && [ "$LK_AGE" -ge 1800 ] 2>/dev/null; then
    append "This lock is reclaimable (dead pid, age >= 1800s) — the next \`run-lock.sh acquire\` (automate PICK / Supervisor Phase 0 INIT / /autonomous INIT) reclaims it automatically, no manual action needed."$'\n\n'
  else
    append "If no /automate, /autonomous, or /supervisor run is actually active, a human may break it: run the plugin's run-lock.sh with \`acquire --owner human:session-resume --force-unlock\` (prints what it broke)."$'\n\n'
  fi
fi

# Section 6: recovery hints ----
append "### Recovery hints"$'\n'
[ -n "$META_HINT" ] && append "- $META_HINT"$'\n'
append "- Read \`.supervisor/state.md\` for full context."$'\n'
append "- Check \`git status\` and \`git worktree list\` for in-flight changes."$'\n'
if [ "${HAS_UNKNOWN_BRIEF:-0}" -eq 1 ]; then
  append "- Resume in-progress Supervisor work: \`/supervisor --continue task: <task_id>\` (only for briefs listed UNVERIFIED above — never for stranded ones)."$'\n'
fi
append "- Resume an aborted /autonomous run: re-launch with the same requirement; the loop is single-iteration-safe to re-run."$'\n'

# ---- Hard-cap and emit -----------------------------------------------------
# Defensive ceiling well below the documented 10K additionalContext cap.
MAX_CHARS=8000
if [ "${#SUMMARY}" -gt "$MAX_CHARS" ]; then
  SUMMARY="$(printf '%s' "$SUMMARY" | head -c "$((MAX_CHARS - 32))")"
  SUMMARY="$SUMMARY"$'\n'"... [truncated — see .supervisor/ directly]"
fi

# Emit the documented SessionStart context envelope. Claude Code injects
# `hookSpecificOutput.additionalContext` — a bare top-level `additionalContext`
# is NOT recognized (it would be dropped / shown as raw JSON). jq handles safe
# JSON string escaping. Scrub to valid UTF-8 first: the byte-wise `head -c`
# truncation above can split a multibyte char, which would make jq fail and
# drop ALL context; `iconv -c` strips any invalid sequence (|| cat if iconv is
# absent).
printf '%s' "$SUMMARY" \
  | { iconv -c -f UTF-8 -t UTF-8 2>/dev/null || cat; } \
  | jq -Rs '{hookSpecificOutput: {hookEventName: "SessionStart", additionalContext: .}}' 2>/dev/null \
  || true

exit 0
