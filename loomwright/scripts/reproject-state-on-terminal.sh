#!/usr/bin/env bash
# reproject-state-on-terminal.sh — PostToolUse[Bash] MECHANICAL re-projection
# trigger (PR #116 review Finding 1).
#
# WHY THIS EXISTS
# ----------------
# build-state.sh (the projector) only ever runs when emit-progress-event.sh
# invokes it, and THAT emitter only fires on the `loomwright:worker`
# SubagentStop matcher. Phase 4.5's completion tail appends a `session_end`
# event to the session log directly (agent-written, not via a worker
# completion), and on the Single-Agent Path no `loomwright:worker` runs
# afterward (Phase 4.5 fix tasks spawn as `general-purpose`) — so the
# projector's terminal-status branch never re-fires in production and
# `.supervisor/state.md` sits at `running`/`EXECUTE` for the rest of the run's
# on-disk life. This script is a MECHANICAL fix for that: a hook-triggered
# re-projection, not a prompt instruction telling an agent to re-run the
# projector (a prompt-instructed trigger would reintroduce the exact miss
# rate this whole one-writer mechanism exists to delete — see CLAUDE.md
# §Failure-Mode Invariants and docs/TELEMETRY.md).
#
# Registered as a SECOND `type: command` hook under the EXISTING
# `PostToolUse[Bash]` matcher in hooks.json (alongside
# hook-dispatch-on-pr-create.sh, which already fires on every Bash tool
# call) — no new hook event/matcher was introduced, only a second entry in
# the already-firing matcher's hooks array.
#
# INVARIANT: ALWAYS exits 0 — a PostToolUse[Bash] hook must never break,
# slow, or fail the originating Bash tool call. Same fail-safe contract as
# emit-progress-event.sh / build-state.sh / hook-dispatch-on-pr-create.sh:
# `set -u`, no `set -e`, `trap 'exit 0' EXIT`, every failure mode absorbs to
# a silent no-op.
#
# COST DISCIPLINE — this fires after EVERY Bash tool call in EVERY session,
# so after ONE `git rev-parse` (the run root — run-root.sh) the guard is two
# cheap, jq-free text checks BEFORE anything heavier is touched:
#   1. the run root's `.supervisor/state.md` exists and its `- status:` word
#      is NOT already terminal (one `grep` + `sed` + `awk` over a small file).
#   2. EITHER (2a) in the resolved session log, the LAST line naming
#      `"session_end"` or `"subtask_complete"` names `"session_end"` (one
#      `grep -E` over the whole file, then `tail -1` + `grep -F`; no fixed tail
#      window, so rows appended after a session_end cannot hide it), OR — when
#      that log does not exist at all — (2b) the
#      run-creation seed `.supervisor/logs/<id>.owner` is older than
#      `LOOMWRIGHT_STALE_RUN_SECONDS` (one `stat` + one `date`, no jq, no git).
#      2b exists because nothing else can invoke the projector during the
#      pre-first-event window, so a run stranded there by a KILLED terminal —
#      which never reaches `SessionEnd`, so the close-out cannot fire either —
#      would otherwise read `running` on disk forever.
# Only when BOTH checks pass does this script touch jq / the full projector —
# i.e. only on a run that has genuinely just gone terminal.
# Measured cost: docs/evidence/stale-running-state-not-live.md (the no-op path
# and the whole-log scan on a small and a ~14,000-line log, base vs. head).
# Outside a live run (no state.md, or a terminal one) check 1 short-circuits
# before any log read — no fork beyond the run-root `git rev-parse` and
# grep/sed/awk on a file typically under 2KB. DURING a live run check 1 passes,
# so every Bash call pays check 2a's whole-log `grep -E`; that is the price of
# not missing a session_end that later rows pushed out of a tail window.
#
# This script does NOT duplicate build-state.sh's evidence-only derivation —
# it only decides WHETHER to invoke the projector; the projector alone owns
# what gets written (including the ordering rule from Finding 1's second
# half, and the lock/permissions/preservation fixes from Findings 2-4).

set -u
trap 'exit 0' EXIT

# Run root (run-root.sh's `lw_run_root` — THE rule, the same one build-state.sh
# anchors on): state.md and the log are read where the projector writes them,
# the run's own checkout or the checkout a marked worker worktree was created
# by. A dangling link (its one stderr line) exits 0. Not a repo, or run-root.sh
# missing: the cwd-relative paths, as before. One `git rev-parse` fork.
STATE_MD=".supervisor/state.md"
LOG_BASE=".supervisor/logs"
# The hook payload's `.cwd` (run-root.sh's lw_session_dir) names the checkout the
# session works in; the process cwd is the session's launch dir.
_main_root=""
_rp_input=""
[ -t 0 ] || _rp_input="$(cat 2>/dev/null || true)"
if . "${BASH_SOURCE[0]%/*}/run-root.sh" 2>/dev/null; then
  _main_root="$(lw_run_root "$(lw_session_dir "$_rp_input")")"; _rr_rc=$?
  [ "$_rr_rc" -ne 3 ] || exit 0
  if [ "$_rr_rc" -eq 0 ] && [ -n "$_main_root" ]; then
    STATE_MD="$_main_root/.supervisor/state.md"
    LOG_BASE="$_main_root/.supervisor/logs"
  else
    _main_root=""
  fi
fi
# Host mode (host-mode.sh — the one resolver): with the switch off the paths
# above are used unchanged. With it on, read state.md and the log/seed through
# the SAME functions build-state uses (lw_state_md_read /
# lw_gate_state_dir_existing, anchored at the run root as build-state anchors
# itself). A helper that fails to load is harmless when the switch is off and a
# silent no-op when it is on.
if . "${BASH_SOURCE[0]%/*}/host-mode.sh" 2>/dev/null; then
  if lw_host_mode; then
    [ -n "$_main_root" ] && [ -d "$_main_root" ] || exit 0
    STATE_MD="$(lw_state_md_read "$_main_root")"
    LOG_BASE="$(lw_gate_state_dir_existing "$_main_root")" || exit 0   # no gate dir yet, or unsafe: skip
    LOG_BASE="$LOG_BASE/logs"
  fi
elif [ "${LOOMWRIGHT_HOST_MODE:-}" = "1" ]; then
  exit 0
fi
[ -f "$STATE_MD" ] || exit 0

# ---- Cheap check 1: bail if state.md is already terminal --------------------
status_word="$(grep -m1 -iE '^- (\*\*)?status:' "$STATE_MD" 2>/dev/null \
  | sed -E 's/\*\*//g' \
  | sed -E 's/^- [Ss][Tt][Aa][Tt][Uu][Ss]:[[:space:]]*//' \
  | awk '{print $1}' || true)"
case "$status_word" in
  completed|completed_with_escalation|failed) exit 0 ;;   # already terminal — nothing to do
esac

# ---- Resolve the session id state.md itself carries -------------------------
session_id="$(sed -nE 's/^- session_id:[[:space:]]*//p' "$STATE_MD" 2>/dev/null | head -1 || true)"
session_id="$(printf '%s' "$session_id" | tr -cd 'A-Za-z0-9_-' || true)"
[ -n "$session_id" ] || exit 0

LOG_FILE="${LOG_BASE}/${session_id}.jsonl"
OWNER_FILE="${LOG_BASE}/${session_id}.owner"

if [ -f "$LOG_FILE" ] && [ -s "$LOG_FILE" ]; then
  # ---- Cheap check 2a: is session_end the LAST end-relevant line of the log? -
  # The WHOLE log is scanned, never a fixed tail window: a later drain appends
  # its `agent_lifecycle` / `token_ledger` rows to a finished run's log, and 21
  # of them pushed a `session_end` out of the old 20-line tail, so nothing ever
  # projected that run closed (#1048, cause A1). The last line naming either
  # `"session_end"` or `"subtask_complete"` must name `"session_end"` — the
  # projector's own ordering rule, read jq-free. It stays only a GUARD: the
  # projector does the authoritative full-file jq derivation once it passes. A
  # string match is deliberately loose about JSON key order (session_end is
  # agent-constructed JSON, not guaranteed to serialize `event` first); any
  # false-positive guard pass just costs one harmless, idempotent
  # build-state.sh invocation, never an incorrect write.
  if ! grep -E '"(session_end|subtask_complete)"' "$LOG_FILE" 2>/dev/null | tail -1 | grep -qF '"session_end"'; then
    exit 0
  fi
else
  # ---- Cheap check 2b: a run stranded BEFORE its first event ----------------
  # No log means the run never got past the ACQUIRE → PRE-FLIGHT SYNC → PLAN
  # window. Nothing else ever invokes the projector there — check 2a needs a
  # log, and both emitters need a worker completion — so without this arm a run
  # whose terminal was KILLED (never reaching `SessionEnd`, so the close-out
  # cannot fire either) stays `running` on disk permanently, and every later
  # session reads that repo-global lie.
  #
  # The guard is the run-creation seed's AGE via `stat` — no jq, no git, no
  # date parsing. It is deliberately only a guard: `build-state.sh` re-decides
  # from the seed's `started_at` field and owns the verdict, exactly as check 2a
  # only decides WHETHER to invoke the projector. mtime is a sound proxy here
  # because the seed is write-once — `seed-run-owner.sh` never rewrites it.
  #
  # This arm is reached only while state.md is non-terminal AND no log exists;
  # once the projector flips the run to `failed`, check 1 short-circuits above
  # and this costs nothing again.
  [ -f "$OWNER_FILE" ] || exit 0
  stale_seconds="${LOOMWRIGHT_STALE_RUN_SECONDS:-86400}"
  case "$stale_seconds" in
    ''|*[!0-9]*) stale_seconds=86400 ;;   # non-integer override → default (same rule as the projector)
  esac
  # GNU first, then BSD — never assume a flavor. GNU `stat -f` SUCCEEDS while
  # printing a filesystem dump, so a BSD-first probe captures garbage on Linux;
  # the numeric guards below catch it either way. (Repo convention — this
  # divergence has already shipped a Linux-CI failure here.)
  seed_mtime="$(stat -c %Y "$OWNER_FILE" 2>/dev/null)"
  case "$seed_mtime" in
    ''|*[!0-9]*) seed_mtime="$(stat -f %m "$OWNER_FILE" 2>/dev/null)" ;;
  esac
  now_epoch="$(date +%s 2>/dev/null)"
  case "$seed_mtime" in ''|*[!0-9]*) exit 0 ;; esac
  case "$now_epoch"  in ''|*[!0-9]*) exit 0 ;; esac
  [ "$((now_epoch - seed_mtime))" -ge "$stale_seconds" ] || exit 0
fi

# ---- Guard passed — invoke the projector (heavier work only from here) -----
if ! command -v jq >/dev/null 2>&1; then
  exit 0
fi

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]:-$0}")" 2>/dev/null && pwd)"
[ -n "$SCRIPT_DIR" ] && [ -f "$SCRIPT_DIR/build-state.sh" ] || exit 0

if [ -n "$_main_root" ]; then
  bash "$SCRIPT_DIR/build-state.sh" "$session_id" "$_main_root" || true
else
  bash "$SCRIPT_DIR/build-state.sh" "$session_id" || true
fi

exit 0
