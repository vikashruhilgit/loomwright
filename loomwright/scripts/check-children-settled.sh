#!/usr/bin/env bash
# check-children-settled.sh — the ONE join between agent_identity/spawn rows and the terminal
# lifecycle events (subtask_complete | token_ledger | agent_lifecycle:failed | agent_lifecycle:ended)
# that "settle" an
# agent_id in a session's JSONL log (.supervisor/logs/{session_id}.jsonl).
#
# WHY THIS EXISTS (.supervisor/requirements/orca-derived/02-completion-authority.md): completion of a
# subtask is decided by TWO independent facts — the `provides` artefacts on disk (verify-provides.sh,
# unchanged by this script) AND a terminal lifecycle row for the producing worker's `agent_id` — never
# by the worker's own self-report alone. `provides` present on disk from a partial/interrupted run, a
# stale artifact, or a still-running worker that happens to write its files early would otherwise be
# marked complete regardless. This script is the SECOND, independent condition.
#
# WHY A SCRIPT, NOT RESTATED jq (the verify-provides.sh precedent): the 4-way OR across event shapes
# (`subtask_complete.agent_id` | `token_ledger.agent_id` | `agent_lifecycle{state:failed}.agent_id`
# | `agent_lifecycle{state:ended}.agent_id`)
# is consumed at FOUR call sites — agents/execute-manager.md's v12 outputs_verified gate (per-subtask),
# agents/supervisor.md's Single-Agent Path step 3 AND Sequential Path step (per-subtask, same join),
# and agents/supervisor.md's Phase 4 FINALIZE pre-merge safety gate (per-session aggregate, `--all`).
# Restating the OR condition in four places is exactly the drift class verify-provides.sh's own header
# names ("a restated copy drifts silently") — one implementation, cited by every consumer.
#
# Failure-mode split (CLAUDE.md §"Failure-Mode Invariants"): this script is a fail-SAFE EMITTER — it
# always exits 0, never writes, never mutates the log, never invents a value it did not read. Its
# CONSUMERS fail CLOSED: an `unsettled` verdict (or an `unverifiable` result the consumer cannot
# route) blocks completion / merge, exactly as verify-provides.sh's `missing` / `unverifiable` does.
#
# Usage:
#   check-children-settled.sh --log <path> --agent-id <id>   # single-agent join (per-subtask gate)
#   check-children-settled.sh --log <path> --all             # per-session aggregate (FINALIZE gate)
#   check-children-settled.sh --log <path> --all --expect-id <id> [--expect-id <id> ...]
#                                                            # aggregate + ids the caller KNOWS it spawned
#
# Output (ONE JSON object on stdout, always exit 0):
#   single-agent: {"agent_id":"<id>","status":"settled"|"unsettled","ended_without_result":true|false,"rejected_stops":N,"source":"check-children-settled.sh"}
#   --all:        {"status":"settled"|"unsettled"|"no_identity_rows","unsettled_agent_ids":[...],"ended_without_result_ids":[...],"rejected_stop_ids":[...],"source":"check-children-settled.sh"}
#   `--expect-id <id>` (repeatable, `--all` only; agnostic-phase1/02): every expected id is checked by
#   the SAME `terminal_for` join as the `agent_identity` ids — the checked set is their union, deduped —
#   whether or not any identity row landed. An expected id with no terminal row (an identity row alone,
#   no row at all, an empty log, or NO LOG) is `unsettled` and named in `unsettled_agent_ids`. WHY: an
#   identity row is written by a PostToolUse[Task] hook; when that hook never fired (log dir
#   unresolvable, non-Claude host) a run that DID spawn workers read `no_identity_rows` — the same answer
#   as a run that spawned nothing — while the per-subtask `--agent-id` gates failed closed on the same
#   absence. With at least one `--expect-id`, `no_identity_rows` is unreachable. Without the flag the
#   `--all` output is byte-identical to before. Callers: FINALIZE Point 5 and
#   guard-finalize-publish.sh write-marker, both passing the ids recorded under state.md's
#   `## Worker Results` (headings / `agent_id:` keys; write-marker refuses a non-empty section with
#   none as `worker_results_unparsed` before calling this script). `--expect-id` with `--agent-id`, a missing value, an empty value or a
#   value carrying a newline ⇒ `bad_args`.
#   `rejected_stops` / `rejected_stop_ids` (additive, v15.83.0) are DIAGNOSTIC ONLY — the count of
#   `subtask_complete` rows carrying `rejected: true` for that agent_id / the identity-row ids with at
#   least one such row — so an `unsettled` verdict caused by a validator-rejected stop is readable
#   from the join output instead of only from the subagent transcript. Consumers decide on `status`
#   alone; these never change the verdict.
#   A missing/unreadable `--log` in `--all` mode with NO `--expect-id` is the documented
#   `no_identity_rows` case (a session that never wrote a log trivially has zero `agent_identity`
#   rows) — never `unverifiable`, never a false `settled`; WITH `--expect-id` it is `unsettled` naming
#   every expected id. The SAME condition in single-agent mode is `unsettled` (no evidence of settlement
#   is not evidence of absence of the agent — fail closed toward "not done yet", never toward "done").
#   Malformed invocation (missing `--log`, or neither `--agent-id` nor `--all`) or a missing `jq` ⇒
#   `{"status":"unverifiable","reason":"bad_args"|"jq_missing","source":"check-children-settled.sh"}` —
#   routed by the consumer the same way verify-provides.sh's `unverifiable` is (never a silent pass).
#   Two more `unverifiable` reasons, routed the same way: `host_gate_unresolvable` (host mode, the gate
#   state dir unresolvable — below) and `run_root_link_dangling` (off mode, a relative repo-shaped
#   `--log` read from a worktree whose run-root link names a checkout that no longer exists — below).
#
# A "terminal row" for an agent_id is exactly one of:
#   - {"event":"subtask_complete", "agent_id":"<id>", ...}   (worker role terminal event) — EXCEPT a
#     row carrying `rejected: true` (v15.83.0): that firing's WORKER_RESULT was rejected by the
#     sibling `validate-worker-result.py` (`decision: block`), so the runtime made the worker
#     CONTINUE — it is still running and will stop again. Such a row is skipped entirely (it neither
#     settles the agent nor decides `ended_without_result`); an absent or `false` `rejected` key is
#     terminal, exactly as every pre-v15.83.0 row was (see emit-progress-event.sh's header).
#   - {"event":"token_ledger", "agent_id":"<id>", ...}       (non-worker roles' terminal event; this
#     event carries no `result_block_present` field yet — see docs/RESULT_SCHEMAS.md §agent_lifecycle
#     "forward-reference" note — so presence alone settles it)
#   - {"event":"agent_lifecycle", "state":"failed", "agent_id":"<id>", ...}
#   - {"event":"agent_lifecycle", "state":"ended", "agent_id":"<id>", ...} (automate-followups/33,
#     emit-lifecycle.sh `ended`: written for EVERY child stop — the SubagentStop catch-all leaf and the
#     blocking PostToolUse[Task] return — so a non-plugin spawn and a turn-limit-stopped blocking child
#     settle). Lower tier: it decides `ended_without_result` only when none of the three rows above
#     exists for the id. EXCEPTION (A5): a SubagentStop-seam `ended` row (`seam` "subagent_stop" or
#     absent) does not settle an id whose LATEST `subtask_complete` is `rejected: true` — it came from
#     the same validator-blocked firing and the worker is still running. A `task_return` row does.
#     A hung or still-running child has NO stop row and stays `unsettled` — silence is never settled;
#     a BACKGROUND child stopped at its turn limit fires neither seam (fixtures/subagentstop-maxturns-
#     probe.json) and so also stays `unsettled` (honest limit).
#
# `ended_without_result` (docs/RESULT_SCHEMAS.md §agent_lifecycle "Reader-derived states") is `true`
# when the deciding terminal row for that agent_id is a `subtask_complete` with
# `result_block_present: false`, an `agent_lifecycle:failed` row, or — only when neither those nor a
# `token_ledger` row exists — an `agent_lifecycle:ended` row whose `reason` marks a turn limit
# (`max_turns` / `maxTurns` / `turn_limit`, case-insensitive) OR whose agent is a worker (any row for
# the id carries an `agent_type` ending in `worker`: a worker that left no `subtask_complete` ended
# without a result by definition). A plain `ended` for a non-worker reads `false`. Note: on Claude Code
# 2.1.286 neither seam carries a turn-limit marker, so in practice the worker rule is what fires — surfaced so an operator can
# SendMessage the `agent_id` to resume (memory `subagents-hit-turn-limit-resume-via-sendmessage`)
# instead of re-running the subtask cold. This script does not implement the resume — it only
# surfaces the id (via `ended_without_result` / `ended_without_result_ids`).
#
# HONEST LIMITS: a malformed JSONL line is skipped (`fromjson? // empty`), never aborts the scan. Only
# the FIRST matching NON-REJECTED terminal row (file order) decides `ended_without_result` for a given
# agent_id — a worker settles once. A worker whose every stop was rejected (the runtime forces the stop
# at its consecutive-continuation cap — 8 on Claude Code v2.1.278) leaves ONLY rejected rows and stays
# `unsettled`: fail CLOSED toward "not done" (its result IS malformed), surfaced via `rejected_stops`,
# and bounded by each consumer's own existing re-poll / bounded-retry-then-pause / `--skip-children-
# check` path — this script cannot tell "rejected, retrying" from "rejected at the cap" and does not
# guess. `--agent-id` performs no allowlist validation beyond what `jq --arg` already
# escapes safely; an id with no matching row is simply reported `unsettled`, never an error. Pure
# jq/POSIX-sh — no GNU/BSD-grep-specific dependency (unlike verify-provides.sh, this join is JSONL filtering,
# not a file-content grep): the only file-content grep is THE JOB'S SESSIONS' POSIX `grep -qF` prefilter, an
# optimisation only — a sibling log it passes is still confirmed by the jq read of its `agent_id` values, and one it
# rejects names no recorded id at all. bash 3.2 / BSD userland safe.
#
# THE LANE'S LOGS (an `/automate --parallel` lane checkout only — its repo's `.supervisor/lane.json` names the lane
# run id): a lane resumed by a later session leaves its children's terminal rows in more than one log, and a gate
# that read one denied every resumed lane's push (run automate-2026-12-09-005520). Two splits:
#   - by SESSION: a resumed session (`/supervisor --continue`, a drain, an answer resume) is a NEW Claude Code session,
#     so the run-ownership rule (loom-log-owner.sh — deliberate, not changed here) sends its children's rows to
#     `<its Claude session id>.jsonl`, never into the plugin session's `<id>.jsonl`;
#   - by DIR (host mode): before the lane's host state dir was kept for its life, its sessions wrote into the
#     coordinator's own dir (`<root>/session-<n>/logs/`, shared by every lane) or into an earlier
#     `<root>/session-<n>/lane-<lane run id>/` dir.
# So the join also reads, as TERMINAL EVIDENCE ONLY (the checked ids never grow: `--all` still takes them from the
# session log's identity rows plus `--expect-id`):
#   off  — every `*.jsonl` beside the session log in the lane's `.supervisor/logs/` (the lane clone is the lane's);
#   host — only when the gate dir IS `lane-<lane run id>`: every log in each `lane-<lane run id>` dir beside it
#          (`<gate dir>/../../*/lane-<lane run id>` — the layout the launcher adopts from, automate-lanes.d/common.sh
#          _lanes_host_state_adopt), plus, in each coordinator dir beside those (`<gate dir>/../../*`, not `lane-*`),
#          ONLY the log named for this session — any other log there may be any lane's. Each such dir and its logs/
#          must be private (host-mode.sh _lw_private_dir) and outside the lane and primary checkouts; each file a
#          regular file owned by this user. A dir or file failing a check is skipped, never read.
# A worker with a terminal row in any of them is settled; with none anywhere it stays unsettled. Only the row ORDER
# across files is new: the session log first, then the others sorted — an agent's rows live in one session's log,
# so the per-agent "first P row / latest rejected" rules read that log's order unchanged. When any other log was
# read the output carries an additive `"lane_logs": N` (diagnostic only). Suite: test-lane-children-union.sh.
# HONEST LIMIT: if ONE agent's rows ever split across two of these files (stopped in one session, resumed by a
# message in a later one), "latest rejected" follows file order (session log, then sorted paths), not wall-clock
# order. Any non-rejected subtask_complete or task_return row still settles it as before; only the A5 rule for an
# `ended` row whose `seam` is "subagent_stop" can read the wrong file's last stop. Extras are de-duplicated by
# path, not inode.
#
# THE JOB'S SESSIONS (any checkout, lane or not): a Supervisor phase that died and was resumed with
# `/supervisor --continue` (by hand, or by `/automate --resume`'s died-phase resume) is a NEW Claude Code session, so
# the same ownership rule leaves the workers that finished before the death in the DEAD session's log, beside the
# resumed one. A gate that read only the resumed session's log refused every such run `children_unsettled: <the
# pre-death worker>` (live, 2026-12-14: subtask 1's worker settled in the killed session's log), so a killed-then-
# resumed sequential run could not publish without `--skip-children-check`. So the join also reads, as TERMINAL
# EVIDENCE ONLY, every other `*.jsonl` in the session log's own `logs/` dir (off: the run root's `.supervisor/logs/`; host:
# `<gate dir>/logs/`, read only when that dir is private — host-mode.sh _lw_private_dir — and each file owned by
# this user) that holds a row whose `agent_id` IS one of the job's recorded workers: the `--expect-id` ids (FINALIZE
# point 5 and write-marker pass `## Worker Results`'s ids), or `--agent-id`'s id. The recorded workers ARE the job:
# the sessions that spawned them are its sessions, whichever session or driver started them and however many
# resumes there were — no session list to keep. Not read: `--all` without `--expect-id` (output unchanged), logs in
# any other dir, the dir of a `--log` that is not in a dir named `logs`, and sibling logs naming none of the recorded ids (another job's sessions, the driver's). The checked
# ids never grow, so a recorded worker with no terminal row anywhere (killed mid-run) stays `unsettled`. When any
# such log was read the output carries an additive `"job_logs": N` (diagnostic only; `lane_logs` counts the lane's
# logs alone, and a log both reads would find is counted once, as a lane log). write-marker's `session_log_missing`
# rule is unchanged. The HONEST LIMIT above (row order across files) applies the same way.
# Suite: test-resumed-session-children-union.sh.
#
# Co-located static suite: test-check-children-settled.sh.

set -uo pipefail
SELF="check-children-settled.sh"

log=""
agent_id=""
mode=""   # "agent" | "all"
bad_args=""
expect_ids=""   # newline-separated --expect-id values (order of arrival; deduped at use)
NL='
'

# add_expect <value> — record one --expect-id value, or set bad_args for an empty / multi-line one.
add_expect() {
  case "$1" in
    '') bad_args="--expect-id needs a non-empty value" ;;
    *"$NL"*) bad_args="--expect-id value must not contain a newline" ;;
    *) expect_ids="$expect_ids$1$NL" ;;
  esac
}

while [ $# -gt 0 ]; do
  case "$1" in
    --log)
      if [ $# -lt 2 ]; then bad_args="--log needs a path argument"; break; fi
      log="$2"; shift 2 ;;
    --log=*) log="${1#--log=}"; shift ;;
    --agent-id)
      if [ $# -lt 2 ]; then bad_args="--agent-id needs a value argument"; break; fi
      agent_id="$2"; mode="agent"; shift 2 ;;
    --agent-id=*) agent_id="${1#--agent-id=}"; mode="agent"; shift ;;
    --all) mode="all"; shift ;;
    --expect-id)
      if [ $# -lt 2 ]; then bad_args="--expect-id needs a value argument"; break; fi
      add_expect "$2"; shift 2 ;;
    --expect-id=*) add_expect "${1#--expect-id=}"; shift ;;
    -h|--help)
      printf 'usage: %s --log <path> (--agent-id <id> | --all [--expect-id <id>]...)\n' "$SELF" >&2
      exit 0 ;;
    *)
      printf '%s: unexpected argument %s (ignored)\n' "$SELF" "$1" >&2
      shift ;;
  esac
done

[ -z "$bad_args" ] && [ -z "$mode" ] && bad_args="one of --agent-id <id> or --all is required"
[ -z "$bad_args" ] && [ "$mode" = "agent" ] && [ -z "$agent_id" ] && bad_args="--agent-id needs a non-empty value"
[ -z "$bad_args" ] && [ -z "$log" ] && bad_args="--log is required"
[ -z "$bad_args" ] && [ "$mode" = "agent" ] && [ -n "$expect_ids" ] && bad_args="--expect-id is only valid with --all"

if [ -n "$bad_args" ]; then
  printf '%s: unverifiable — bad_args (%s)\n' "$SELF" "$bad_args" >&2
  printf '{"status":"unverifiable","reason":"bad_args","source":"%s"}\n' "$SELF"
  exit 0
fi

# Host mode (LOOMWRIGHT_HOST_MODE=1): the hooks write the session log to host-mode.sh's
# lw_gate_state_dir, never the repo, so a repo-shaped `--log` — `.supervisor/logs/<id>.jsonl`
# (relative) or `<worktree>/.supervisor/logs/<id>.jsonl` — is read from `<gate dir>/logs/<id>.jsonl`.
# Off: untouched. The gate dir is resolved WITHOUT creating it (lw_gate_state_dir_existing); one that
# does not exist yet means no log, read as off mode reads a missing log.
# Host mode with the helper unloadable or the gate dir unresolvable ⇒ `unverifiable`
# (consumers treat it as not settled) — never a vacuous `no_identity_rows` from the empty repo path.
if [ "${LOOMWRIGHT_HOST_MODE:-}" = "1" ]; then
  case "$log" in
    .supervisor/logs/*.jsonl|./.supervisor/logs/*.jsonl|/*/.supervisor/logs/*.jsonl)
      # The root the resolver is anchored on is the SESSION repo — the repo of the current directory,
      # which is what every writer (hooks via CLAUDE_PROJECT_DIR, the guards' resolve_root) resolved
      # against — never a repo guessed from the log's own location: a host state dir may sit inside
      # an UNRELATED repo (e.g. a dotfiles $HOME), and anchoring there would reject the valid state dir
      # as in-repo and read that repo's empty D1 log (a vacuous no_identity_rows). Only when the cwd is
      # not in a repo: the log's own dir, then the path with `/.supervisor/logs/*` stripped, then cwd.
      # (an absolute log names its worktree by prefix; a relative one is cwd-relative)
      case "$log" in /*) _cs_wt="${log%/.supervisor/logs/*}" ;; *) _cs_wt="$PWD" ;; esac
      _cs_root="$(git rev-parse --show-toplevel 2>/dev/null)" \
        || _cs_root="$(git -C "$(dirname "$log")" rev-parse --show-toplevel 2>/dev/null)" \
        || _cs_root="$(git -C "$_cs_wt" rev-parse --show-toplevel 2>/dev/null)" || _cs_root=""
      [ -n "$_cs_root" ] || _cs_root="$PWD"
      _cs_gate=""; _cs_given=0; _cs_rc=1
      if . "$(dirname "${BASH_SOURCE[0]}")/host-mode.sh" 2>/dev/null; then
        # An EXISTING log outside every worktree of the session repo can only be a gate-dir log (no
        # host-mode writer puts one anywhere else): read it as given. A log inside the repo is the
        # repo-shaped path the callers pass, mapped below.
        if [ -f "$log" ] && [ -r "$log" ] && ! _lw_in_worktree "$(dirname "$log")" "$_cs_root"; then
          _cs_given=1
        else
          # A reader: never creates the gate dir (rc 2 = absent: no run has created gate state).
          _cs_rc=0; _cs_gate="$(lw_gate_state_dir_existing "$_cs_root")" || { _cs_rc=$?; _cs_gate=""; }
        fi
      fi
      if [ "$_cs_given" = 0 ] && [ "$_cs_rc" = 2 ]; then
        # No gate dir yet => no session log anywhere: the same answer as off mode's absent log below
        # (`--all` no_identity_rows, `--agent-id` unsettled). write-marker never gets here — it refuses
        # session_log_missing first.
        log=""
      elif [ "$_cs_given" = 0 ]; then
        if [ -z "$_cs_gate" ]; then
          printf '%s: unverifiable — host mode gate state dir unresolvable\n' "$SELF" >&2
          printf '{"status":"unverifiable","reason":"host_gate_unresolvable","source":"%s"}\n' "$SELF"
          exit 0
        fi
        # Always the writer's location — `<gate dir>/logs/<id>.jsonl`, the SAME resolver the hooks
        # write through. (A log already under a valid host state dir maps onto itself.)
        log="$_cs_gate/logs/${log##*/}"
      fi ;;
  esac
else
  # Off mode: the repo-shaped RELATIVE `--log` the callers pass (`.supervisor/logs/<id>.jsonl` —
  # agents/supervisor.md, agents/execute-manager.md) is read under the RUN ROOT of the current
  # directory (run-root.sh's lw_run_root, the same rule the writers use), so a check run from a worker
  # worktree, or a subdir, reads the log its run's hooks wrote. Not a repo (return 1) or run-root.sh
  # missing => the cwd-relative read, as before. A dangling worker-worktree link (return 3) =>
  # `unverifiable` (`run_root_link_dangling`), never a vacuous no_identity_rows. An absolute `--log`,
  # and any other relative path, is read as given.
  case "$log" in
    .supervisor/logs/*.jsonl|./.supervisor/logs/*.jsonl)
      # shellcheck source=run-root.sh
      if . "$(dirname "${BASH_SOURCE[0]}")/run-root.sh" 2>/dev/null; then
        _cs_rr="$(lw_run_root 2>/dev/null)"; _cs_rrc=$?
        case "$_cs_rrc" in
          0) log="$_cs_rr/${log#./}" ;;
          3)
            printf '%s: unverifiable — run_root_link_dangling (this worktree is linked to a run root that no longer exists)\n' "$SELF" >&2
            printf '{"status":"unverifiable","reason":"run_root_link_dangling","source":"%s"}\n' "$SELF"
            exit 0 ;;
        esac
      fi ;;
  esac
fi

if ! command -v jq >/dev/null 2>&1; then
  printf '%s: unverifiable — jq_missing (jq is required to run the log join)\n' "$SELF" >&2
  printf '{"status":"unverifiable","reason":"jq_missing","source":"%s"}\n' "$SELF"
  exit 0
fi

# ---- THE LANE'S LOGS (header) — extra terminal evidence, never extra ids ------------------------------------------
# CS_SRC: the files the join reads its terminal rows from — the session log first (when readable), then the lane's
# other logs in sorted order. Only `--all`'s id collection below keeps reading "$log" alone.
CS_SRC=(); CS_EXTRA=0
# cs_add <file> [private] — add one log: a regular readable file, not a symlink, not the session log itself;
# `private` also requires it owned by this user (host-mode dirs are judged for privacy by the caller).
cs_add() {
  [ -f "$1" ] && [ ! -L "$1" ] && [ -r "$1" ] || return 0
  [ "${2:-}" = private ] && { [ -O "$1" ] || return 0; }
  [ -f "$log" ] && [ "$1" -ef "$log" ] && return 0
  CS_SRC[${#CS_SRC[@]}]="$1"; CS_EXTRA=$((CS_EXTRA + 1))
}
# cs_logs_dir_ok <dir> — a host-mode dir whose logs may count: a real dir (not a symlink) owned by this user and
# neither group- nor world-writable (host-mode.sh's _lw_private_dir), its logs/ the same.
cs_logs_dir_ok() { _lw_private_dir "$1" && _lw_private_dir "$1/logs"; }
cs_lane_logs_impl() {
  local L G lj run sid name p gp c f m="" prim="" hm=0
  L="${log%/*}"; G="${L%/*}"; sid="${log##*/}"
  [ "${L##*/}" = logs ] && [ "$L" != "$log" ] || return 0
  if [ "${LOOMWRIGHT_HOST_MODE:-}" = "1" ]; then
    . "$(dirname "${BASH_SOURCE[0]}")/host-mode.sh" 2>/dev/null && command -v _lw_private_dir >/dev/null 2>&1 || return 0
    _lw_load_run_root || return 0
    m="$(lw_run_root 2>/dev/null)" || return 0   # the run root (run-root.sh), as the writers resolve it
    lj="$m/.supervisor/lane.json"; hm=1
  else
    lj="$G/lane.json"
  fi
  [ -f "$lj" ] && [ ! -L "$lj" ] || return 0
  run="$(jq -r 'if (.run_id | type) == "string" then .run_id else empty end' "$lj" 2>/dev/null)"
  case "$run" in ''|*[!A-Za-z0-9_-]*) return 0 ;; esac
  if [ "$hm" = 0 ]; then
    for f in "$L"/*.jsonl; do cs_add "$f"; done
    return 0
  fi
  name="lane-$run"
  [ "${G##*/}" = "$name" ] || return 0
  prim="$(jq -r 'if (.primary | type) == "string" then .primary else empty end' "$lj" 2>/dev/null)"
  p="${G%/*}"; [ -n "$p" ] || p=/
  gp="${p%/*}"; [ -n "$gp" ] || gp=/
  # the lane's own dirs — the kept one and every earlier `lane-<lane run id>` beside it: every log
  for c in "${gp%/}"/*/"$name"; do
    cs_logs_dir_ok "$c" || continue
    LOOMWRIGHT_HOST_STATE_DIR="$c" lw_host_state_dir "$m" >/dev/null || continue
    if [ -n "$prim" ] && [ -d "$prim" ]; then LOOMWRIGHT_HOST_STATE_DIR="$c" lw_host_state_dir "$prim" >/dev/null || continue; fi
    for f in "$c"/logs/*.jsonl; do cs_add "$f" private; done
  done
  # the coordinator dirs the lanes shared before #1131: only this session's own log, by its name
  for c in "${gp%/}"/*; do
    case "${c##*/}" in lane-*) continue ;; esac
    [ -f "$c/logs/$sid" ] || continue
    cs_logs_dir_ok "$c" || continue
    LOOMWRIGHT_HOST_STATE_DIR="$c" lw_host_state_dir "$m" >/dev/null || continue
    if [ -n "$prim" ] && [ -d "$prim" ]; then LOOMWRIGHT_HOST_STATE_DIR="$c" lw_host_state_dir "$prim" >/dev/null || continue; fi
    cs_add "$c/logs/$sid" private
  done
  return 0
}
# cs_has <file> — exit 0 when <file> (by inode) is already one of the extras
cs_has() {
  local _h
  for _h in ${CS_SRC[@]+"${CS_SRC[@]}"}; do [ "$_h" -ef "$1" ] && return 0; done
  return 1
}
# cs_job_logs_impl — THE JOB'S SESSIONS (header): the logs beside the session log that hold a row for one of the
# job's recorded workers (the `--expect-id` ids; `--agent-id`'s one id). Adds only files the lane read did not.
CS_JOB=0
cs_job_logs_impl() {
  local L ids f priv="" pat=()
  L="${log%/*}"
  # the same guard as the lane read: only a session log that sits in a `logs/` dir (the writers' layout) — an
  # arbitrary `--log` path never has its directory scanned
  [ "${L##*/}" = logs ] && [ "$L" != "$log" ] && [ -d "$L" ] && [ ! -L "$L" ] || return 0
  if [ "$mode" = agent ]; then ids="$agent_id$NL"; else ids="$expect_ids"; fi
  [ -n "$ids" ] || return 0
  if [ "${LOOMWRIGHT_HOST_MODE:-}" = "1" ]; then
    command -v _lw_private_dir >/dev/null 2>&1 || . "$(dirname "${BASH_SOURCE[0]}")/host-mode.sh" 2>/dev/null
    command -v _lw_private_dir >/dev/null 2>&1 && _lw_private_dir "$L" || return 0
    priv=private
  fi
  while IFS= read -r f; do [ -n "$f" ] && pat[${#pat[@]}]="-e" && pat[${#pat[@]}]="$f"; done <<EOF
$ids
EOF
  [ ${#pat[@]} -gt 0 ] || return 0
  for f in "$L"/*.jsonl; do
    [ -f "$f" ] && [ ! -L "$f" ] || continue
    [ -f "$log" ] && [ "$f" -ef "$log" ] && continue
    cs_has "$f" && continue
    # a cheap fixed-string prefilter, then the exact read: some row's agent_id IS one of the recorded ids
    grep -qF "${pat[@]}" -- "$f" 2>/dev/null || continue
    [ -n "$(jq -R -r --arg ids "$ids" '
      ($ids | split("\n") | map(select(. != ""))) as $w
      | (fromjson? // empty) | objects | (.agent_id? // empty) | strings
      | select(. as $a | $w | index([$a]) != null) | "y"' "$f" 2>/dev/null | head -1)" ] || continue
    local n=$CS_EXTRA
    cs_add "$f" $priv
    [ "$CS_EXTRA" -gt "$n" ] && CS_JOB=$((CS_JOB + 1))
  done
  return 0
}
# cs_lane_logs — CS_SRC = the session log (when readable), then the extras sorted and deduped; CS_EXTRA = their count
cs_lane_logs() {
  local _f _x=()
  cs_lane_logs_impl
  cs_job_logs_impl   # the job's other sessions (header THE JOB'S SESSIONS)
  while IFS= read -r _f; do [ -n "$_f" ] && _x[${#_x[@]}]="$_f"; done <<EOF
$( [ "$CS_EXTRA" -gt 0 ] && printf '%s\n' "${CS_SRC[@]}" | env LC_ALL=C sort -u)
EOF
  CS_SRC=(); [ -f "$log" ] && [ -r "$log" ] && CS_SRC[0]="$log"
  for _f in ${_x[@]+"${_x[@]}"}; do CS_SRC[${#CS_SRC[@]}]="$_f"; done
  CS_EXTRA=${#_x[@]}
  return 0
}
cs_lane_logs   # the lane's other logs (header THE LANE'S LOGS)
# cs_jq <jq args> — run the join's jq over its input: the session log alone when there are no extras (exactly the
# read it always was), else every file in CS_SRC in order, each line newline-terminated (awk 1) so no file's last
# row joins the next file's first.
cs_jq() {
  if [ "$CS_EXTRA" = 0 ]; then jq "$@" "$log"; else awk 1 "${CS_SRC[@]}" | jq "$@"; fi
}

if [ ! -f "$log" ] || [ ! -r "$log" ]; then
  if [ "$mode" = "all" ] && [ -z "$expect_ids" ]; then
    # No log at all ⇒ trivially zero agent_identity rows — this IS the documented no_identity_rows
    # case (a session that never wrote a log has nothing to check), never `unverifiable`, never a
    # false `settled`. With --expect-id there IS something to check: fall through to the join below,
    # whose every jq read of the absent log yields nothing, so each expected id reads `unsettled`.
    jq -n -c --arg s "$SELF" \
      '{status: "no_identity_rows", unsettled_agent_ids: [], ended_without_result_ids: [], rejected_stop_ids: [], source: $s}'
    exit 0
  fi
  if [ "$mode" = "agent" ] && [ "$CS_EXTRA" = 0 ]; then
    # Single-agent mode: no log ⇒ no evidence of settlement ⇒ unsettled (fail closed toward "not done").
    # A lane with other logs (above) reads them in the join below instead.
    jq -n -c --arg id "$agent_id" --arg s "$SELF" \
      '{agent_id: $id, status: "unsettled", ended_without_result: false, source: $s}'
    exit 0
  fi
fi

# terminal_for <agent_id> — prints "0" or "1" (ended_without_result) for the deciding terminal row of
# <agent_id>, or nothing when no terminal row exists for it. Two tiers (automate-followups/33):
#   tier P — the three result-bearing rows (subtask_complete non-rejected | token_ledger |
#            agent_lifecycle:failed); the FIRST one in file order decides, exactly as before.
#   tier E — agent_lifecycle:ended rows; consulted ONLY when tier P is empty, so a worker's
#            `subtask_complete` always decides its `ended_without_result` even when the `ended` row
#            (a sibling hook leaf, order not guaranteed) landed first.
# A `subtask_complete` with `rejected == true` is NOT terminal (header: "REJECTED STOPS ARE NOT
# TERMINAL"), and — A5 — an `ended` row from the SubagentStop seam (`seam` "subagent_stop" or absent)
# does NOT settle an id whose LATEST `subtask_complete` is rejected: that ended row came from the same
# validator-blocked firing, and the worker is still running. A `task_return` ended row DOES settle it:
# the blocking Task has returned, so the child is finished whatever its last stop looked like.
# `head -1` on a jq pipe under `pipefail` can raise SIGPIPE(141) in $?, which is harmless here: this
# script has no `set -e`, and every caller inspects the CAPTURED VALUE (`[ -n "$ewr" ]`), never the
# exit code of the substitution.
terminal_for() {
  local latest_rej is_worker rows
  latest_rej="$(cs_jq -R -r --arg id "$1" '
    (fromjson? // empty) as $l
    | select($l.event == "subtask_complete" and $l.agent_id == $id)
    | if $l.rejected? == true then "1" else "0" end
  ' 2>/dev/null | tail -1)"
  [ "$latest_rej" = "1" ] || latest_rej=0
  is_worker="$(cs_jq -R -r --arg id "$1" '
    (fromjson? // empty) as $l
    | select($l.agent_id == $id and (($l.agent_type? // "") | type) == "string"
             and (($l.agent_type? // "") | test("(^|:)worker$")))
    | "1"
  ' 2>/dev/null | head -1)"
  [ "$is_worker" = "1" ] || is_worker=0
  rows="$(cs_jq -R -r --arg id "$1" --argjson rej "$latest_rej" --argjson wk "$is_worker" '
    (fromjson? // empty) as $l
    | select($l.agent_id == $id)
    | if ($l.event == "subtask_complete" and ($l.rejected? == true | not))
         or ($l.event == "token_ledger")
         or ($l.event == "agent_lifecycle" and $l.state == "failed") then
        "P" + ( if ($l.event == "subtask_complete" and ($l.result_block_present? == false))
                     or ($l.event == "agent_lifecycle" and $l.state == "failed")
                then "1" else "0" end )
      elif ($l.event == "agent_lifecycle" and $l.state == "ended")
           and (($rej == 1 and (($l.seam? // "subagent_stop") == "subagent_stop")) | not) then
        "E" + ( if $wk == 1
                     or ((($l.reason? // "") | tostring | ascii_downcase) | test("max_?turns|turn_?limit"))
                then "1" else "0" end )
      else empty end
  ' 2>/dev/null)"
  local first
  first="$(printf '%s\n' "$rows" | grep '^P' | head -1)"
  [ -n "$first" ] || first="$(printf '%s\n' "$rows" | grep '^E' | head -1)"
  [ -n "$first" ] && printf '%s' "${first#?}"
  return 0
}

# rejected_stops_for <agent_id> — prints the count of `subtask_complete` rows with `rejected: true`
# for <agent_id> (diagnostic only — see the header). Always prints a number; a log with no such row
# prints 0.
rejected_stops_for() {
  local n
  n="$(cs_jq -R -r --arg id "$1" '
    (fromjson? // empty) as $l
    | select($l.event == "subtask_complete" and $l.agent_id == $id and $l.rejected? == true)
    | 1
  ' 2>/dev/null | wc -l | tr -d '[:space:]')"
  case "$n" in
    ''|*[!0-9]*) n=0 ;;
  esac
  printf '%s' "$n"
}

if [ "$mode" = "agent" ]; then
  ewr="$(terminal_for "$agent_id")"
  rej="$(rejected_stops_for "$agent_id")"
  if [ -n "$ewr" ]; then
    if [ "$ewr" = "1" ]; then ewr_bool=true; else ewr_bool=false; fi
    jq -n -c --arg id "$agent_id" --argjson ewr "$ewr_bool" --argjson rej "$rej" --arg s "$SELF" \
      --argjson ll "$((CS_EXTRA - CS_JOB))" --argjson jl "$CS_JOB" '{agent_id: $id, status: "settled", ended_without_result: $ewr, rejected_stops: $rej, source: $s} + (if $ll > 0 then {lane_logs: $ll} else {} end) + (if $jl > 0 then {job_logs: $jl} else {} end)'
  else
    jq -n -c --arg id "$agent_id" --argjson rej "$rej" --arg s "$SELF" \
      --argjson ll "$((CS_EXTRA - CS_JOB))" --argjson jl "$CS_JOB" '{agent_id: $id, status: "unsettled", ended_without_result: false, rejected_stops: $rej, source: $s} + (if $ll > 0 then {lane_logs: $ll} else {} end) + (if $jl > 0 then {job_logs: $jl} else {} end)'
  fi
  exit 0
fi

# --all: every distinct agent_id that ever appeared on an agent_identity row, UNION every --expect-id
# (deduped). An expected id goes through the SAME terminal_for join below — never a second copy.
ids="$( { jq -R -r '(fromjson? // empty) | select(.event == "agent_identity" and (.agent_id? // "") != "") | .agent_id' "$log" 2>/dev/null; printf '%s' "$expect_ids"; } | sort -u)"

if [ -z "$ids" ]; then
  jq -n -c --arg s "$SELF" \
    '{status: "no_identity_rows", unsettled_agent_ids: [], ended_without_result_ids: [], rejected_stop_ids: [], source: $s}'
  exit 0
fi

unsettled='[]'
ewr_ids='[]'
rej_ids='[]'
while IFS= read -r id; do
  [ -n "$id" ] || continue
  ewr="$(terminal_for "$id")"
  if [ -z "$ewr" ]; then
    unsettled="$(jq -c --arg id "$id" '. + [$id]' <<<"$unsettled")"
  elif [ "$ewr" = "1" ]; then
    ewr_ids="$(jq -c --arg id "$id" '. + [$id]' <<<"$ewr_ids")"
  fi
  if [ "$(rejected_stops_for "$id")" != "0" ]; then
    rej_ids="$(jq -c --arg id "$id" '. + [$id]' <<<"$rej_ids")"
  fi
done <<EOF
$ids
EOF

if [ "$unsettled" = "[]" ]; then status="settled"; else status="unsettled"; fi

jq -n -c --argjson u "$unsettled" --argjson e "$ewr_ids" --argjson r "$rej_ids" --arg st "$status" --arg s "$SELF" \
  --argjson ll "$((CS_EXTRA - CS_JOB))" --argjson jl "$CS_JOB" '{status: $st, unsettled_agent_ids: $u, ended_without_result_ids: $e, rejected_stop_ids: $r, source: $s} + (if $ll > 0 then {lane_logs: $ll} else {} end) + (if $jl > 0 then {job_logs: $jl} else {} end)'
exit 0
