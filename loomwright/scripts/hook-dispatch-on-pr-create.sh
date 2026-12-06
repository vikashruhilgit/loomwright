#!/usr/bin/env bash
# hook-dispatch-on-pr-create.sh — PostToolUse[Bash] BACKSTOP for the
# until-mergeable review drain on PR creation (Subtask 1b).
#
# INVARIANT: ALWAYS exits 0. This is a PostToolUse[Bash] hook — it MUST NEVER
# break, slow, or fail the originating Bash tool call. Every failure mode
# (empty/malformed payload, missing jq, no PR URL, gate-fail, dispatcher error)
# is absorbed: log at most one stderr line and exit 0. Mirrors the fail-safe
# wrapper pattern of send-telemetry.sh / send-webhook.sh.
#
# WHY THIS HOOK EXISTS
# --------------------
# The until-mergeable review drain (v14.32.0 / PR #65) is triggered today ONLY by
# Supervisor Phase 4.5 prompt step 5.5 — agent-prompt logic, not a hook. On the
# inline /autonomous|/supervisor path the Supervisor IS the main thread (not a
# subagent), so SubagentStop(supervisor-runner) never fires either, and if the
# agent doesn't execute step 5.5 the drain silently never dispatches. This hook
# fires on the actual `gh pr create` Bash tool call — the agent cannot "forget"
# it — and backstops the dispatch so it runs even when step 5.5 is skipped.
#
# WHY THE SESSION-SCOPE GATE CONSUMES EXISTING DURABLE LIFECYCLE STATE
# -------------------------------------------------------------------
# A naive PostToolUse[Bash] hook fires on ANY `gh pr create` in ANY repo, which
# would hijack unrelated manual PRs. The gate must distinguish a plugin-driven
# PR from a user's hand-rolled one. It does so by consuming state the CORE
# Supervisor lifecycle ALREADY writes durably and unskippably — the feature
# branch, .supervisor/state.md, and the in-progress/ job-file move (all core
# Phase 1 ACQUIRE writes). It deliberately does NOT consume a new prompt-written
# marker: a marker written by a prompt step would reintroduce the very step-5.5
# prompt-skip fragility this hook exists to fix (the agent could skip the
# marker-write just as it skipped step 5.5). Producer = the existing Supervisor
# lifecycle; consumer = this wrapper. No new producer code is introduced.
#
# A bare non-empty .supervisor/jobs/in-progress/ is NOT sufficient. After that
# cheap necessary pre-condition (gate (i)), authorization is resolved from ONE
# COHERENT SOURCE, in order:
#
#   Source 1 — .supervisor/state.md: authorizes ONLY when its status word is
#     NON-terminal (NOT completed/completed_with_escalation/failed) AND its branch
#     line is present AND equals the current branch. FORMAT-TOLERANT: both the
#     canonical lowercase (`- status:`/`- branch:`) and the inline-Supervisor bold
#     (`- **Status:**`/`- **Branch:**`) forms are parsed. CRITICAL: a state.md that
#     is terminal OR branch-absent OR branch-mismatched is simply "NOT the active
#     source" — it does NOT skip dispatch; control FALLS THROUGH to Source 2. This
#     is the headline AC5 change: a stale terminal state.md left by a PRIOR session
#     (this repo routinely leaves `- status: completed`) must no longer short-circuit
#     ahead of the state.json fallback.
#
#   Source 2 — autonomous state.json fallback (only if Source 1 did not authorize):
#     enumerate .supervisor/autonomous/*/state.json and authorize ONLY when EXACTLY
#     ONE file matches ALL of: .current_branch == current branch; .ended_at null/
#     absent; .current_status present AND non-terminal (terminal set: completed|
#     completed_with_escalation|failed|aborted|done|paused_max_iterations — absent
#     current_status fails closed); and basename(.current_brief_path) exists under
#     .supervisor/jobs/in-progress/. Zero or >1 matches → not authorized.
#
# Otherwise FAIL CLOSED — log one line + exit 0, no dispatch. The session branch
# ALWAYS comes from a positive plugin-written source (state.md `- branch:` or
# state.json `current_branch`); there is NO current-git-branch positive fallback
# for the session branch (preserving the #67/#70 anti-hijack posture: an
# unconfirmable PR is never dispatched against).
#
# DOCUMENTED LIMITATION
# ---------------------
# This hook covers PR creation via `gh pr create` through the Bash tool only
# (the plugin's only PR-creation path). For any other PR-creation mechanism
# (e.g. an MCP tool), Supervisor step 5.5 remains the in-context dispatch path.
# The PR-URL match is github.com-only (the regex anchors on
# `https://github.com/.../pull/<n>`), so GitHub Enterprise custom domains are
# NOT recognized and the backstop will not fire there — step 5.5 remains the
# dispatch path on GHE.
#
# DOCUMENTED LIMITATION — resume-without-a-fresh-worker (one-writer-derived-state)
# ----------------------------------------------------------------------------
# Source 1 above authorizes only from a state.md whose status word is PRESENT
# and non-terminal. Since the Phase 1 ACQUIRE direct-write was retired (see
# docs/TELEMETRY.md's "one-writer-derived-state" residuals list, item 4),
# state.md's `## Session` block is derived solely from `loomwright:worker`
# SubagentStop events in THIS session. On a `/supervisor --continue` resume
# that lands straight in FINALIZE or Phase 4.5 after all subtasks completed in
# a PRIOR session, no worker fires in the resumed session, so nothing
# re-derives state.md — a carried-over absent/terminal state.md does not
# authorize here, and control falls through to Source 2. Outside `/autonomous`
# there is no state.json either, so this backstop fails closed (logs one line,
# no dispatch) for that `gh pr create` call; Supervisor's step-5.5 in-context
# dispatch is the only remaining path on this shape. This is a KNOWN, accepted
# gap, not a bug — see docs/TELEMETRY.md for the full writeup and the
# fallbacks that still apply (Source 2 under `/autonomous`; a manual
# `/review-pr --until-mergeable <url>`). Do NOT close it by reintroducing a
# state.md write on the resumed ACQUIRE/FINALIZE path.

set -u
# Intentionally NO `set -e` / pipefail — a PostToolUse hook must absorb every
# child failure and never propagate a non-zero exit to the originating tool call.

log() { printf 'hook-dispatch-on-pr-create: %s\n' "$1" >&2; }

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
DISPATCHER="$SCRIPT_DIR/dispatch-pr-review.sh"

# ---- Host mode (host-mode.sh — the one resolver) ------------------------------
# Off mode is byte-identical and does not depend on the helper loading. Under
# LOOMWRIGHT_HOST_MODE=1 the pr_created line is gate-class state (D1) and goes to
# lw_gate_state_dir_existing (skipped until a run created it), and the dispatch is SKIPPED: dispatch-pr-review.sh writes
# markers, logs and a sibling worktree. A helper that fails to load with the
# switch on exits 0 without writing.
HD_HOST=0
if . "$SCRIPT_DIR/host-mode.sh" 2>/dev/null; then
  lw_host_mode && HD_HOST=1
elif [ "${LOOMWRIGHT_HOST_MODE:-}" = "1" ]; then
  exit 0
fi

# ---- Read stdin (the PostToolUse payload) -----------------------------------
INPUT="$(cat 2>/dev/null || true)"
if [ -z "$INPUT" ]; then
  log "empty payload — nothing to do"
  exit 0
fi

# ---- Require jq (AC6) -------------------------------------------------------
if ! command -v jq >/dev/null 2>&1; then
  log "jq not found — skipping"
  exit 0
fi

# ---- Session dir (run-root.sh lw_session_run_root) -----------------------------
# Everything below reads `.supervisor/` and the current branch cwd-relative. The
# hook process runs in the session's LAUNCH dir; a session working in a linked
# worktree of the same repo carries that worktree as the payload's `.cwd`, so
# move there once — the gate and the dispatch then judge the checkout the PR
# was created from, never the launch checkout's run.
if . "$SCRIPT_DIR/run-root.sh" 2>/dev/null; then
  _hd_dir="$(lw_session_run_root "$INPUT")"
  [ "$_hd_dir" = "$PWD" ] || cd "$_hd_dir" 2>/dev/null || true
fi

# ---- Defensive: extract tool_name AND command in a SINGLE jq fork (AC6) -----
# Runs on EVERY Bash tool call, so fork jq ONCE for both fields. @tsv escapes
# embedded tabs/newlines so a multiline command can't split the fields. Malformed
# JSON yields empty META → TOOL_NAME="" (!= "Bash") → exit 0 (fail-safe).
META="$(printf '%s' "$INPUT" | jq -r '[(.tool_name // ""), (.tool_input.command // "")] | @tsv' 2>/dev/null || true)"
TOOL_NAME="${META%%$'\t'*}"
CMD="${META#*$'\t'}"
if [ "$TOOL_NAME" != "Bash" ]; then
  # Not a Bash tool call (or malformed JSON yielding empty) — no-op.
  exit 0
fi

# ---- Most-selective filter FIRST: confirm the command is a `gh pr create` ----
# matcher:"Bash" fires on EVERY Bash tool call, so short-circuit the
# overwhelmingly common non-PR Bash call with one jq BEFORE the response-text
# extraction + URL grep. This also tightens the session gate's false-positive
# surface: a mid-session `gh pr view`/`gh pr list`/`git log` that merely PRINTS
# a /pull/<n> URL cannot reach the dispatch path. Matches the documented scope:
# `gh pr create` via the Bash tool. (CMD was extracted above alongside TOOL_NAME.)
case "$CMD" in
  *"pr create"*) : ;;  # a PR-creation command — proceed
  *)
    # Not a PR-creation command (the common case) — no-op.
    exit 0
    ;;
esac

# ---- Extract the tool response text (stdout + stderr) -----------------------
RESP="$(printf '%s' "$INPUT" | jq -r '(.tool_response.stdout // "") + "\n" + (.tool_response.stderr // "")' 2>/dev/null || true)"
if [ -z "$RESP" ]; then
  # jq failed or no response text — nothing to scan.
  exit 0
fi

# ---- Extract a PR URL from the response (AC2: no URL → not a PR creation) ---
# Even for a `gh pr create`, require the PR URL in the response before dispatch.
PR_URL="$(printf '%s' "$RESP" | grep -oE 'https://github\.com/[^/[:space:]]+/[^/[:space:]]+/pull/[0-9]+' | head -1 || true)"
if [ -z "$PR_URL" ]; then
  # No PR URL in the response — the create did not surface a PR URL.
  exit 0
fi

# ---- pr_created event (iq02 T04 3c) — RECORD ONLY, never alters dispatch ----
# One {event:"pr_created", ts, url, session_id[, cc_session_id]} line appended to
# the session log, resolved the way emit-lifecycle.sh resolves it (the run root
# via run-root.sh's lw_run_root; pre-existing .supervisor/ only; active state.md
# session id behind the run-ownership gate, else the payload session id). Runs in
# a subshell, all output discarded, `|| true`: nothing here can change the gate
# below or this script's exit status. phase-timing.sh reads it as the FINALIZE end.
emit_pr_created() (
  . "$SCRIPT_DIR/loom-log-owner.sh" 2>/dev/null || exit 0
  . "$SCRIPT_DIR/run-root.sh" 2>/dev/null || exit 0
  root="$(lw_run_root)" || exit 0
  sup="$root/.supervisor"; st="$sup/state.md"
  if [ "$HD_HOST" = 1 ]; then
    # Host mode: the presence gate is the gate dir's own existence (never
    # created here — a run's gate writer creates it); absent or unsafe: skip.
    sup="$(lw_gate_state_dir_existing "$root")" || exit 0
    st="$(lw_state_md_read "$root")"; umask 077
  else
    [ -d "$sup" ] || exit 0
  fi
  logs="$sup/logs"; sid=""
  cc="$(printf '%s' "$INPUT" | jq -r '.session_id // empty' 2>/dev/null | tr -cd 'A-Za-z0-9_-')"
  if [ -f "$st" ]; then
    sid="$(sed -nE 's/^- session_id:[[:space:]]*//p' "$st" 2>/dev/null | head -1 | tr -cd 'A-Za-z0-9_-')"
    case "$(sed -nE 's/^- status:[[:space:]]*//p' "$st" 2>/dev/null | head -1)" in
      running|checkpoint) ;;
      *) sid="" ;;
    esac
  fi
  if [ -n "$sid" ]; then
    owner="$(loom_log_owner "$logs/$sid.jsonl" 2>/dev/null | tr -cd 'A-Za-z0-9_-')"
    if [ -n "$owner" ] && [ "$owner" != "$cc" ]; then sid=""; fi
  fi
  [ -n "$sid" ] || sid="$cc"
  [ -n "$sid" ] || exit 0
  ts="$(date -u +%Y-%m-%dT%H:%M:%SZ 2>/dev/null)" || exit 0
  line="$(jq -nc --arg ts "$ts" --arg url "$PR_URL" --arg sid "$sid" --arg cc "$cc" \
    '{event:"pr_created",ts:$ts,url:$url,session_id:$sid} + (if $cc == "" then {} else {cc_session_id:$cc} end)')" || exit 0
  mkdir -p "$logs" 2>/dev/null || exit 0
  { printf '%s\n' "$line" >> "$logs/$sid.jsonl"; } 2>/dev/null
)
emit_pr_created >/dev/null 2>&1 || true

if [ "$HD_HOST" = 1 ]; then
  log "host mode — the review-drain dispatch writes the repo; skipping dispatch"
  exit 0
fi

# ---- SESSION-SCOPE GATE (AC5) ----------------------------------------------
# Dispatch ONLY when gate (i) holds AND authorization is established from ONE
# coherent source (state.md active-source OR a UNIQUE autonomous state.json).
# Otherwise log one line + exit 0.

# (i) .supervisor/jobs/in-progress/ is NON-EMPTY (cleared on completion).
#     Cheap necessary pre-condition.
if ! { [ -d .supervisor/jobs/in-progress ] && [ -n "$(ls -A .supervisor/jobs/in-progress 2>/dev/null)" ]; }; then
  log "no in-progress job — not an active plugin run; skipping dispatch"
  exit 0
fi

# Current branch comes from the env seam (TEST SEAM) falling back to the live
# git branch. NOTE: this is the CURRENT branch only — the SESSION branch is never
# derived from it; the session branch must come from a positive plugin-written
# source (state.md `- branch:` or state.json `current_branch`). This preserves the
# #67/#70 anti-hijack posture: an unconfirmable session ⇒ fail closed.
current_branch="${LOOMWRIGHT_HOOK_CURRENT_BRANCH:-$(git rev-parse --abbrev-ref HEAD 2>/dev/null || true)}"

# Terminal-status set, exactly (shared by both sources):
#   completed | completed_with_escalation | failed | aborted | done | paused_max_iterations
# A status outside this set is a POSITIVE non-terminal active status.

authorized=0

# ---- Source 1: .supervisor/state.md ----------------------------------------
# Authorize via state.md ONLY when its status word is PRESENT and NON-terminal AND
# its branch line is present AND equals the current branch. FORMAT-TOLERANT: both canonical
# lowercase (`- status:`/`- branch:`) and inline-Supervisor bold
# (`- **Status:**`/`- **Branch:**`) forms are parsed.
#
# CRITICAL (AC5 headline change): if state.md is terminal OR its branch is
# absent/mismatched, state.md is simply NOT the active source — control FALLS
# THROUGH to Source 2. It does NOT exit 0 here. (A stale terminal state.md left by
# a prior session must not short-circuit ahead of the state.json fallback.)
if [ -f .supervisor/state.md ]; then
  # Strip bold `**` markers FIRST so both forms collapse to a bare key, then strip
  # the key + leading whitespace and take the status word.
  s1_status="$(grep -m1 -iE '^- (\*\*)?status:' .supervisor/state.md 2>/dev/null \
    | sed -E 's/\*\*//g' \
    | sed -E 's/^- [Ss][Tt][Aa][Tt][Uu][Ss]:[[:space:]]*//' \
    | awk '{print $1}' || true)"
  s1_branch="$(grep -m1 -iE '^- (\*\*)?branch:' .supervisor/state.md 2>/dev/null \
    | sed -E 's/\*\*//g' \
    | sed -E 's/^- [Bb][Rr][Aa][Nn][Cc][Hh]:[[:space:]]*//' \
    | sed -E 's/[[:space:]]+$//' || true)"
  s1_terminal=0
  # The terminal set is the shared 6-member superset; state.md itself only ever
  # carries running|paused|completed|completed_with_escalation|failed (the last
  # three terminal). The extra autonomous-layer values (aborted|done|
  # paused_max_iterations) never appear in state.md, so including them is a
  # harmless DRY superset, not a claim that state.md can carry them.
  case "$s1_status" in
    completed|completed_with_escalation|failed|aborted|done|paused_max_iterations)
      s1_terminal=1 ;;
  esac
  # Require a PRESENT, non-terminal status (an absent/blank `- status:` line yields
  # an empty s1_status — which is NOT a positive non-terminal signal, so it must
  # NOT authorize; control falls through to Source 2). This mirrors Source 2's
  # `[ -n "$sj_status" ]` status-presence guard and the AC5 "non-terminal status"
  # contract. The earlier revision authorized on a branch-only/status-less state.md.
  if [ -n "$s1_status" ] && [ "$s1_terminal" -eq 0 ] && [ -n "$s1_branch" ] && [ "$s1_branch" = "$current_branch" ]; then
    authorized=1
  fi
fi

# ---- Source 2: autonomous state.json fallback ------------------------------
# Only consulted if Source 1 did NOT authorize. Enumerate
# .supervisor/autonomous/*/state.json; count files matching ALL of:
#   1. .current_branch present AND == current_branch
#   2. .ended_at null/absent (present ended_at ⇒ terminal ⇒ excluded)
#   3. .current_status present AND NOT in the terminal set (absent ⇒ NOT authorized)
#   4. basename(.current_brief_path) exists under .supervisor/jobs/in-progress/
# Authorize ONLY when EXACTLY ONE file matches. Each jq parse is `|| true` so a
# malformed/missing file is skipped, never errors.
if [ "$authorized" -eq 0 ] && [ -d .supervisor/autonomous ]; then
  match_count=0
  for sj in .supervisor/autonomous/*/state.json; do
    [ -f "$sj" ] || continue
    # Single jq fork per file: emit branch, ended_at-is-null flag, status, and
    # brief basename as tab-separated fields. Malformed JSON → empty META → skip.
    sjmeta="$(jq -r '[(.current_branch // ""), (if (.ended_at == null) then "1" else "0" end), (.current_status // ""), ((.current_brief_path // "") | split("/") | last)] | @tsv' "$sj" 2>/dev/null || true)"
    [ -n "$sjmeta" ] || continue
    sj_branch="$(printf '%s' "$sjmeta" | cut -f1)"
    sj_ended_null="$(printf '%s' "$sjmeta" | cut -f2)"
    sj_status="$(printf '%s' "$sjmeta" | cut -f3)"
    sj_brief="$(printf '%s' "$sjmeta" | cut -f4)"
    # 1. branch present and matches
    [ -n "$sj_branch" ] && [ "$sj_branch" = "$current_branch" ] || continue
    # 2. ended_at null/absent
    [ "$sj_ended_null" = "1" ] || continue
    # 3. current_status present and non-terminal (absent ⇒ fail closed)
    [ -n "$sj_status" ] || continue
    case "$sj_status" in
      completed|completed_with_escalation|failed|aborted|done|paused_max_iterations) continue ;;
    esac
    # 4. brief basename present in jobs/in-progress/
    [ -n "$sj_brief" ] && [ -f ".supervisor/jobs/in-progress/$sj_brief" ] || continue
    match_count=$((match_count + 1))
  done
  if [ "$match_count" -eq 1 ]; then
    authorized=1
  elif [ "$match_count" -gt 1 ]; then
    log "ambiguous: $match_count active autonomous sessions match current branch '$current_branch' — fail-closed; skipping dispatch"
  fi
fi

# ---- Fail closed unless a coherent source authorized -------------------------
if [ "$authorized" -ne 1 ]; then
  log "no coherent active source authorizes dispatch for branch '$current_branch' (state.md not active AND no unique autonomous state.json) — skipping dispatch"
  exit 0
fi

# ---- Authorized — dispatch via the existing dispatcher -----------------------
# The dispatcher owns opt-out (AC4), per-PR idempotency (AC5), default-ON
# gating, the detached launch, and the until-mergeable signal. Do NOT
# reimplement any of that here.
#
# BOUNDED RE-DISPATCH AFTER A DEATH (red-team-hardening item 04) is likewise
# owned entirely by dispatch-pr-review.sh's own marker+`.died` check (its ①
# existing-marker-wins guard) — this hook does not special-case a died drain
# either. If a PRIOR dispatch for this PR died without a REVIEW_HEAL_RESULT
# (a `<hash>.died` marker exists beside `<hash>`), the dispatcher itself
# treats that pair as "not dispatched" and proceeds for exactly ONE automatic
# re-dispatch; a second death (`.died` attempt=2) makes the dispatcher refuse
# a third. This call site needs no changes to get that behavior — whichever
# producer calls the dispatcher again (this hook on a later `gh pr create`-
# shaped Bash call, or Supervisor's own step 5.5 completion tail) inherits
# the SAME bounded guard, never a private re-dispatch counter here.
bash "$DISPATCHER" --pr-url "$PR_URL" || true

exit 0
