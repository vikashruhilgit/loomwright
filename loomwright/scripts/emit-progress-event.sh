#!/usr/bin/env bash
# emit-progress-event.sh — fail-SAFE SubagentStop progress-event emitter
# (Fix 3 / D5 — "One writer for progress state, derived state.md").
#
# INVARIANT: ALWAYS exits 0. Never blocks the agent run. Modelled
# LINE-FOR-LINE IN DISCIPLINE on emit-token-ledger.sh (read that file's
# header first — this script inherits its conventions exactly): `set -u`
# with NO `set -e`, `trap 'exit 0' EXIT`, stdin read that no-ops on empty,
# the same two-source session-id resolution, additive-if-present fields.
#
# WHY THIS EXISTS
# ----------------
# Progress state was previously written by prompt-instructed Context-Keeper
# operations (set_task / set_subtasks / update_phase / checkpoint) the model
# had to remember to call while doing the real work. This repo's own logs
# measure the miss rate: 785 hook-written `token_ledger` events vs 6
# agent-written `phase_transition` events across 11+ sessions — on
# 2026-07-27 all 5 subtasks were merged while `state.md` still read
# `phase: ACQUIRE` / all PENDING. This emitter is the sole hook-triggered
# replacement writer (see CLAUDE.md §Failure-Mode Invariants and
# docs/TELEMETRY.md). Do NOT "fix" a future gap here by adding another
# prompt-instructed write — that reintroduces the exact miss rate this
# mechanism exists to remove.
#
# Reads SubagentStop JSON from stdin and appends ONE additive JSONL line to
# `.supervisor/logs/{session_id}.jsonl` with `"event":"subtask_complete"`,
# then invokes the projector (build-state.sh) so `.supervisor/state.md`
# reflects the new event immediately.
#
# PAYLOAD SHAPE (verified empirically, not assumed — AC-2)
# ----------------------------------------------------------
# The real Claude Code SubagentStop payload carries: session_id,
# transcript_path, cwd, permission_mode, agent_id, agent_type, effort,
# hook_event_name, stop_hook_active, agent_transcript_path,
# last_assistant_message, background_tasks, session_crons. There is NO
# `result_block` field — this emitter reads only fields actually present.
# See the committed fixture carrying this full field set (and explicitly no
# `result_block` key) at `loomwright/scripts/progress-event-fixtures/` in
# this repo checkout — at runtime that resolves under
# `${CLAUDE_PLUGIN_ROOT}/scripts/progress-event-fixtures/`. Loaded by
# test-progress-state.sh (see that file's fixture-backed case) rather than
# only asserted via the inline `make_payload()` generator.
#
# SESSION-ID RESOLUTION (same two-source join key as emit-token-ledger.sh)
# ----------------------------------------------------------------------
#   1. Prefer the plugin session id from `.supervisor/state.md` (resolved at
#      the RUN ROOT — see anchoring below) when that file's
#      `- status:` is `running`. `checkpoint` is ALSO accepted here ONLY for
#      backward compatibility with pre-change `state.md` files — `checkpoint`
#      is NOT in the closed status enum (skills/state-management/SKILL.md
#      §"State File Schema") and this projector can never emit it; do not
#      treat it as a live status.
#   2. Else fall back to the Claude Code SubagentStop `session_id` (UUID).
#   Always record the CC uuid as additive `cc_session_id` when present, so
#   uuid-named log files do not become the sole join key.
#
# WORKTREE-SAFE ANCHORING (R1 — load-bearing, empirically verified)
# -------------------------------------------------------------------
# The log lands under the RUN ROOT — run-root.sh's `lw_run_root`, THE rule:
# the run's own checkout (primary or linked), or for a Supervisor worker /
# review-drain worktree the checkout that created it (a link `run-root.sh
# mark` records at creation). Never the repo's first listed worktree: that
# put a linked-worktree run's events into another checkout's log. Never bare
# `$PWD` either, nor `dirname` of the git common dir (wrong under
# `--separate-git-dir` and for submodules, and SILENT because this emitter is
# exit-0-by-contract). The session branch is read from the RUN ROOT, never
# the cwd: inside a detached worker/review-drain worktree `git branch
# --show-current` returns EMPTY (verified 2026-07-28 on git 2.50.1), and a
# subtask worktree's branch is not the session's. Resolution failure (not a
# git repo, a dangling link — one `run_root_link_dangling:` stderr line — or
# a mismatched cross-check) exits 0 — this emitter NEVER guesses and NEVER
# falls back to `$PWD` (unlike emit-token-ledger.sh, which keeps a `$PWD`
# fallback for backward compatibility — see that file's anchoring comment).
#
# REJECTED STOPS ARE NOT TERMINAL (v15.83.0 — `rejected`, `stop_hook_active`)
# ---------------------------------------------------------------------------
# This emitter is wired on the SAME `loomwright:worker` SubagentStop matcher as
# `validate-worker-result.py`. Since that validator prints the documented
# command-hook decision shape (`{"decision":"block","reason":…}` on a malformed
# WORKER_RESULT — CHANGELOG v15.82.0, docs/HOOKS.md §"Command-validator
# decision shape"), a rejected stop makes the runtime feed the reason back to
# the worker, which CONTINUES and stops AGAIN (SubagentStop re-fires with
# `stop_hook_active: true`). This emitter fires on EVERY one of those firings
# and cannot see its sibling's stdout — so, unqualified, the FIRST firing left
# a `subtask_complete` row that check-children-settled.sh read as terminal
# while the worker was still running (the completion-authority join reported
# it settled before its accepted result existed).
#
# Fix: re-run the SAME validator on the SAME payload bytes (a subprocess of the
# real `validate-worker-result.py` next to this script — never a restated copy
# of its rules, which would drift) and record its decision as an additive
# boolean `rejected`: `true` iff it printed `decision: "block"`, `false` iff it
# printed a parseable decision that does not block (`{}`, or the legacy
# `{"ok": …}` shape — the legacy shape never blocked the runtime, so a stop it
# was printed on IS terminal and `false` is the true answer). The key is
# OMITTED (never guessed) when the validator is absent, times out, or prints
# unparseable output — a reader derives `unknown`, and consumers treat an
# absent key exactly as a pre-v15.83.0 row (terminal), because a missing
# sibling validator cannot have blocked anything either. `stop_hook_active` is
# copied from the payload when present and boolean (PAYLOAD ONLY, else
# omitted) so a reader can tell a first stop from a post-rejection retry; it
# is NOT the rejection signal — the rejected first firing carries `false`.
#
# Consumers (check-children-settled.sh, build-floor.sh) skip a row with
# `rejected: true` entirely: it is not a terminal row. A worker the runtime
# forced to stop at its consecutive-continuation cap leaves ONLY rejected rows
# and therefore stays `unsettled` — fail CLOSED toward "not done", bounded by
# each consumer's own existing retry/pause bounds (see docs/RESULT_SCHEMAS.md
# §"Completion authority join").
#
# No-op (exit 0) when: empty stdin, missing python3/jq, run root
# unresolvable (incl. a dangling link), unwritable log dir, malformed
# payload, unresolvable session id, not-a-git-repo.
#
# `checkpoint` note: emit-token-ledger.sh:128 [pins: `running|checkpoint)`] also accepts it in its
# status test for the identical backward-compat reason described above.
#
# Authoritative spec: this repo's 2026-07-28 brief
# (.supervisor/jobs/*/2026-07-28-one-writer-derived-state.md) Subtask 1.

set -u
# Intentionally NO `set -e` — every failure mode must absorb to exit 0.

trap 'exit 0' EXIT

# ---- Read stdin --------------------------------------------------------------
INPUT="$(cat 2>/dev/null || true)"
if [ -z "$INPUT" ]; then
  exit 0
fi

if ! command -v python3 >/dev/null 2>&1; then
  exit 0
fi
if ! command -v jq >/dev/null 2>&1; then
  # Not used directly by THIS script's own line-append, but required by the
  # projector this script invokes — checked here too so the documented
  # "missing python3/jq" failure mode is explicit and independently testable.
  exit 0
fi

# ---- Run-root anchoring (R1 fix, load-bearing — run-root.sh, THE rule) -------
# shellcheck source=run-root.sh
. "$(dirname "${BASH_SOURCE[0]:-$0}")/run-root.sh" 2>/dev/null || exit 0
main_root="$(lw_run_root "$(lw_session_dir "$INPUT")")" || exit 0   # 1: not a repo; 3: dangling link (its one stderr line) — write nothing
[ -n "$main_root" ] && [ -d "$main_root" ] || exit 0        # fail SAFE, never guess
top="$(git -C "$main_root" rev-parse --path-format=absolute --show-toplevel 2>/dev/null)"
[ "$top" = "$main_root" ] || exit 0
session_branch="$(git -C "$main_root" branch --show-current 2>/dev/null || true)"

# ---- Host mode (host-mode.sh — the one resolver) ----------------------------
# Off keeps `$main_root/.supervisor` byte-identical; on writes to the host's
# state dir or the per-user gate root (D1), never the repo, and reads state.md
# via lw_state_md_read (the repo seed decides which run is current). A helper
# that fails to load is harmless when the switch is off and a silent no-op when
# it is on. build-state.sh (invoked below) resolves through the same functions.
SUP_DIR="$main_root/.supervisor"
STATE_MD="$SUP_DIR/state.md"
if . "$(dirname "${BASH_SOURCE[0]:-$0}")/host-mode.sh" 2>/dev/null; then
  SUP_DIR="$(lw_gate_state_dir_existing "$main_root")" || exit 0   # host: no gate dir yet, or unsafe: skip
  STATE_MD="$(lw_state_md_read "$main_root")"
  lw_host_mode && umask 077
elif [ "${LOOMWRIGHT_HOST_MODE:-}" = "1" ]; then
  exit 0
fi
LOG_DIR="$SUP_DIR/logs"

# Prefer a real UTC ISO timestamp; omit ts entirely when date fails.
UTC_TS="$(date -u +%Y-%m-%dT%H:%M:%SZ 2>/dev/null || true)"
case "$UTC_TS" in
  [0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9]T*) ;;
  *) UTC_TS="" ;;
esac

# ---- Resolve plugin session id from state.md (active run only) --------------
PLUGIN_SESSION_ID=""
PLUGIN_STATUS=""
if [ -f "$STATE_MD" ]; then
  PLUGIN_SESSION_ID="$(sed -nE 's/^- session_id:[[:space:]]*//p' "$STATE_MD" 2>/dev/null | head -1 || true)"
  PLUGIN_STATUS="$(sed -nE 's/^- status:[[:space:]]*//p' "$STATE_MD" 2>/dev/null | head -1 || true)"
  PLUGIN_SESSION_ID="$(printf '%s' "$PLUGIN_SESSION_ID" | tr -cd 'A-Za-z0-9_-' || true)"
  case "$PLUGIN_STATUS" in
    running|checkpoint) ;;   # checkpoint: backward-compat only, see header note
    *) PLUGIN_SESSION_ID="" ;;   # stale/absent status → do not join to a non-active run
  esac
fi

# ---- Run ownership gate ------------------------------------------------------
# Byte-parallel with emit-token-ledger.sh's gate of the same name — read that
# file's comment for the full rationale; the two are deliberately kept identical
# and must be changed together.
#
# A `running`/`checkpoint` status alone is NOT sufficient authority to join a
# run's log: a run that ended WITHOUT emitting `session_end` leaves that status
# on disk forever, so every later session's SubagentStop appends to that one
# run's log, and build-state.sh then re-derives `running` from the newest
# FOREIGN `subtask_complete` it just wrote. The stale status causes the fan-in
# and the fan-in re-asserts the stale status.
#
# The log's FIRST line records who opened it. Only that session may join it.
#
# UNKNOWN OWNER MEANS ADOPT (non-negotiable — do NOT invert this): an absent,
# empty, or unreadable log, an unparseable first line, or a first line with no
# `cc_session_id` all yield an empty owner, which ADOPTS the plugin session id
# exactly as before. Refusing on unknown owner would regress the very first
# worker completion of every fresh run.
loom_log_owner() {
  # Echo the `cc_session_id` on the FIRST line of the given log, or NOTHING
  # when no owner is recorded. Always returns 0 — "no owner" and "cannot tell"
  # are the same answer here, and both mean ADOPT.
  local _log="${1:-}" _first=""
  [ -n "$_log" ] && [ -f "$_log" ] && [ -r "$_log" ] || return 0
  _first="$(head -1 "$_log" 2>/dev/null || true)"
  [ -n "$_first" ] || return 0
  # Probe jq FUNCTIONALLY, never `command -v` alone. A broken jq yields an empty
  # owner, i.e. ADOPT, which is the fail-safe direction.
  printf '{}' | jq -e . >/dev/null 2>&1 || return 0
  printf '%s' "$_first" | jq -r '.cc_session_id // empty' 2>/dev/null || true
  return 0
}

if [ -n "$PLUGIN_SESSION_ID" ]; then
  _log_owner="$(loom_log_owner "${LOG_DIR}/${PLUGIN_SESSION_ID}.jsonl" || true)"
  _log_owner="$(printf '%s' "$_log_owner" | tr -cd 'A-Za-z0-9_-' || true)"
  if [ -n "$_log_owner" ]; then
    # An owner IS recorded — this firing may join only if it is that session.
    _payload_session_id=""
    if printf '{}' | jq -e . >/dev/null 2>&1; then
      _payload_session_id="$(printf '%s' "$INPUT" | jq -r '.session_id // empty' 2>/dev/null || true)"
      _payload_session_id="$(printf '%s' "$_payload_session_id" | tr -cd 'A-Za-z0-9_-' || true)"
    fi
    if [ "$_log_owner" != "$_payload_session_id" ]; then
      # Foreign session → fall back to the CC uuid so this line lands in
      # `<cc_uuid>.jsonl` and the owned log stops growing.
      PLUGIN_SESSION_ID=""
    fi
  fi
fi

# SCRIPT_DIR resolved here (not only later, at projector-invocation time) so
# the inline python below can import result_block_parser.py for the
# `result_block_present` detection (v15.79.0 — same fence-presence check
# validate-worker-result.py uses, reused rather than reinvented).
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]:-$0}")" 2>/dev/null && pwd)"

export UTC_TS PLUGIN_SESSION_ID SESSION_BRANCH="$session_branch" EMIT_PROGRESS_SCRIPT_DIR="${SCRIPT_DIR:-}"

# ---- Build one JSONL line (or empty → no-op) ---------------------------------
OUT="$(printf '%s' "$INPUT" | python3 -c '
import json, os, subprocess, sys

_script_dir = os.environ.get("EMIT_PROGRESS_SCRIPT_DIR", "")
if _script_dir and _script_dir not in sys.path:
    sys.dont_write_bytecode = True  # no __pycache__ in the plugin root: config-integrity.sh hashes it
    sys.path.insert(0, _script_dir)

def sanitise_session_id(raw):
    if not isinstance(raw, str):
        return ""
    return "".join(c for c in raw if c.isalnum() or c in ("-", "_"))

try:
    raw_input = sys.stdin.read()
    payload = json.loads(raw_input)
except Exception:
    sys.exit(0)

if not isinstance(payload, dict):
    sys.exit(0)

cc_session_id = sanitise_session_id(payload.get("session_id", ""))
plugin_session_id = sanitise_session_id(os.environ.get("PLUGIN_SESSION_ID", ""))

# Log under the plugin session id when an active Supervisor run is present,
# same join-key policy as emit-token-ledger.sh.
log_session_id = plugin_session_id or cc_session_id
if not log_session_id:
    sys.exit(0)

event = {
    "event": "subtask_complete",
    "type": "subtask_complete",
    "session_id": log_session_id,
}
if cc_session_id:
    event["cc_session_id"] = cc_session_id

# `agent_type`: PAYLOAD ONLY, else the key is OMITTED ENTIRELY — never an empty
# string, never null, never invented. Byte-parallel with emit-token-ledger.sh:
# NEITHER emitter derives `agent_type` from the matcher it was registered under,
# because a matcher does not discriminate — grouping untyped events by `agent_id`
# on the live log yields a fixed 2 `token_ledger` : 1 `subtask_complete` in every
# bucket, so the single `loomwright:worker` block runs on the same untyped
# payloads as the three ledger blocks. Stamping the name of a block onto those
# payloads would INVENT an identity we do not have.
agent_type = payload.get("agent_type")
if isinstance(agent_type, str) and agent_type:
    event["agent_type"] = agent_type

agent_id = payload.get("agent_id")
if isinstance(agent_id, str) and agent_id:
    event["agent_id"] = agent_id

# `agent_scope`: WHICH THREAD this payload describes - derived from the transcript
# path the payload itself carries, never from the matcher and never from the mere
# absence of `agent_type`. Claude Code writes a spawned subagent transcript to
# `<session>/subagents/agent-<agent_id>.jsonl` and the transcript of the session
# itself to `<cc_session_id>.jsonl`, so each basename is a POSITIVE
# identification rather than an inference from what is missing. Measured on the
# live log: every typed line reported a proxy byte count equal to a
# `subagents/agent-<id>.jsonl` file on disk, while every untyped line of the
# newest session reported the size of the session transcript itself - a session
# for which no `subagents/` directory exists at all, so those lines were never
# spawned agents.
#
# Recorded ONLY when a basename actually matches. A path matching neither
# pattern, or no path at all, leaves the key OMITTED - the same refusal
# `agent_type` above makes, for the same reason. UNTYPED and NOT-A-SUBAGENT are
# different facts, and it is the second one that stops a reader calling the main
# thread an unidentified agent.
_apath = payload.get("agent_transcript_path")
_tpath = payload.get("transcript_path")
_scope = None
if isinstance(_apath, str) and _apath:
    if (isinstance(agent_id, str) and agent_id
            and os.path.basename(_apath) == "agent-" + agent_id + ".jsonl"):
        _scope = "subagent"
elif (isinstance(_tpath, str) and _tpath and cc_session_id
        and os.path.basename(_tpath) == cc_session_id + ".jsonl"):
    _scope = "main"
if _scope:
    event["agent_scope"] = _scope

# `result_block_present` (v15.79.0, additive): whether the resolved worker
# output — WHEN THE `last_assistant_message` KEY IS PRESENT — contains a
# WORKER_RESULT fence. "Resolved" = `result_block_parser.resolve_payload_text`,
# the SAME resolution validate-worker-result.py runs: current runtimes deliver
# the report through a SubagentHandback tool call and leave only a prose recap
# in `last_assistant_message`, so scanning that field alone read `false` (and
# derived `ended_without_result`) for every real worker (probed 2026-09-27).
# Reuses the exact detection validate-worker-result.py runs
# (`result_block_parser.find_last_block`) rather than reinventing a regex, so
# the two never drift. PRESENCE, not
# absence, decides the key: a `last_assistant_message` key that is present but
# not a string, or whose fence-scan raises for any reason (e.g.
# result_block_parser.py unavailable), OMITS the key entirely — this is a
# detection-failed case, not a "no fence" verdict, and the two must not read
# the same. Only an ACTUAL scan (module imported, string present) may assert
# `false`; every other path leaves the key OMITTED, deriving to `unknown` at
# read time (never a guessed boolean, per the omit-when-absent rule in
# docs/RESULT_SCHEMAS.md `## agent_lifecycle`).
if "last_assistant_message" in payload:
    _lam = payload.get("last_assistant_message")
    if isinstance(_lam, str):
        try:
            from result_block_parser import find_last_block as _find_last_block
            from result_block_parser import resolve_payload_text as _resolve
            _txt = _resolve(payload, "WORKER_RESULT") or _lam
            event["result_block_present"] = _find_last_block(_txt, "WORKER_RESULT") is not None
        except Exception:
            pass  # detection unavailable -> key OMITTED, never a guessed False

# `stop_hook_active` (v15.83.0, additive): PAYLOAD ONLY, copied when present
# and boolean, else the key is OMITTED. `true` marks a re-fire after a sibling
# hook blocked the previous stop. It is a reader aid, NOT the rejection signal
# (see the header): the firing that got rejected carries `false`.
_sha = payload.get("stop_hook_active")
if isinstance(_sha, bool):
    event["stop_hook_active"] = _sha

# `rejected` (v15.83.0, additive): the decision of the sibling validator on THIS
# payload, re-derived by running the real validate-worker-result.py on the
# same bytes (same cwd, same module, same rules — never a restated copy).
# `true`  iff it printed `{"decision": "block", …}` (the runtime made the
#         worker continue; this row is NOT terminal),
# `false` iff it printed a parseable JSON object with no block decision
#         (`{}` — or the legacy `{"ok": …}` shape, which never blocked),
# OMITTED when the validator is absent, cannot run, times out, or prints
#         anything that is not a JSON object — never a guessed boolean.
if _script_dir:
    _validator = os.path.join(_script_dir, "validate-worker-result.py")
    if os.path.isfile(_validator):
        try:
            _proc = subprocess.run(
                [sys.executable, _validator],
                input=raw_input,
                stdout=subprocess.PIPE,
                stderr=subprocess.DEVNULL,
                universal_newlines=True,
                timeout=30,
            )
            _verdict = json.loads(_proc.stdout)
            if isinstance(_verdict, dict):
                event["rejected"] = _verdict.get("decision") == "block"
        except Exception:
            pass  # validator unavailable/unparseable -> key OMITTED

branch = os.environ.get("SESSION_BRANCH", "")
if branch:
    event["branch"] = branch

utc = os.environ.get("UTC_TS", "")
if isinstance(utc, str) and utc:
    event["ts"] = utc

try:
    line = json.dumps(event, separators=(",", ":"), ensure_ascii=False)
except Exception:
    sys.exit(0)
# Line 1: session id (shell log-file key). Line 2: the JSONL event.
sys.stdout.write(log_session_id + "\n")
sys.stdout.write(line + "\n")
' 2>/dev/null || true)"

if [ -z "$OUT" ]; then
  exit 0
fi

SESSION_ID="${OUT%%
*}"
LINE="${OUT#*
}"

if [ -z "$SESSION_ID" ] || [ "$LINE" = "$OUT" ]; then
  exit 0
fi
case "$LINE" in
  "{"*) ;;
  *) exit 0 ;;
esac

mkdir -p "$LOG_DIR" 2>/dev/null || exit 0
LOG_FILE="$LOG_DIR/${SESSION_ID}.jsonl"

printf '%s\n' "$LINE" >> "$LOG_FILE" 2>/dev/null || exit 0

# ---- Invoke the projector (best-effort — never affects this emitter's own
# always-exit-0 contract; the projector has the identical contract itself) ----
# SCRIPT_DIR was already resolved above (needed earlier for the python
# result_block_parser import) — reused here rather than recomputed.
if [ -n "$SCRIPT_DIR" ] && [ -f "$SCRIPT_DIR/build-state.sh" ]; then
  bash "$SCRIPT_DIR/build-state.sh" "$SESSION_ID" "$main_root" || true
fi

exit 0
