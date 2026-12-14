#!/usr/bin/env bash
# test-resumed-session-children-union.sh — FINALIZE's children gate on a Supervisor phase that died and was resumed
# with `/supervisor --continue` in an ordinary (non-lane) checkout reads every log of the job's sessions
# (check-children-settled.sh, "THE JOB'S SESSIONS").
#
# Live run (2026-12-14, sandbox v4/repo, two sequential subtasks): the Supervisor phase session 4aaaf7cc was killed
# (`kill -9`) right after subtask 1's worker ab960c9a775812276 returned. `/automate --resume` resumed it as session
# 18dfaa35 with `--continue`; that session ran subtask 2 (worker aa364f69cb988f4dc) and stopped at FINALIZE with
# `children_unsettled: ab960c9a775812276`: point 5 read only `.supervisor/logs/18dfaa35….jsonl`, while subtask 1's
# worker settled in `.supervisor/logs/4aaaf7cc….jsonl`. The multi-log read existed for lane checkouts only
# (`.supervisor/lane.json`), so a killed-then-resumed sequential run could not reach a PR without
# `--skip-children-check`.
#
#   RS1  the live shape, host mode off: point 5's call (`--log <resumed>.jsonl --all --expect-id W1 --expect-id W2`)
#        settles; the output carries `job_logs: 1`
#   RS2  guard-finalize-publish.sh write-marker in the same shape writes the marker (children_check settled)
#   RS3  --agent-id for the killed session's worker, read through the resumed session's log, settles
#   RS4  still fail-CLOSED: a recorded worker killed mid-run (a `working` row only, in the killed log) stays
#        unsettled, and write-marker refuses children_unsettled; a terminal row only in a log OUTSIDE the session
#        log's dir is never read, nor the dir of an arbitrary --log not in a `logs/` dir; a sibling log naming none of the job's recorded workers is never read
#        (job_logs counts only the job's sessions); the checked id set never grows
#   RS5  --all with no --expect-id: unchanged (only the session log, no job_logs)
#   RS6  host mode: the same split inside the gate dir's logs/ settles; a group-writable gate dir is not read
#   RS7  MUTATION CONTROL: a copy of the checker with the job-session read switched off turns RS1 back to unsettled
#
# ok()/bad() counters, "RESULT: N passed, M failed" tail, exit 1 on any failure; fixtures in mktemp -d; no network.
# bash 3.2 / BSD userland safe.
. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/hermetic-test-env.sh"
set -uo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
CCS="$HERE/check-children-settled.sh"; GUARD="$HERE/guard-finalize-publish.sh"
PASS=0; FAIL=0
ok() { PASS=$((PASS + 1)); echo "ok   - $1"; }
bad() { FAIL=$((FAIL + 1)); echo "FAIL - $1"; [ -n "${2:-}" ] && printf '       %s\n' "$2"; }
check() { if [ "$2" = "$3" ]; then ok "$1"; else bad "$1" "expected [$3] got [$2]"; fi; }
command -v jq >/dev/null 2>&1 || { echo "jq is required"; exit 1; }

T="$(cd "$(mktemp -d "${TMPDIR:-/tmp}/rs.XXXXXX")" && pwd -P)"
trap 'chmod -R u+w "$T" 2>/dev/null; rm -rf "$T"' EXIT
export HOME="$T/home"; mkdir -p "$HOME"
export GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@example.invalid GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@example.invalid
export GIT_CONFIG_NOSYSTEM=1
unset CLAUDE_PROJECT_DIR LOOMWRIGHT_HOST_MODE LOOMWRIGHT_HOST_STATE_DIR LOOMWRIGHT_ALLOW_GATE_CONFIG_EDITS \
  LOOMWRIGHT_STALE_RUN_SECONDS

# The live ids: K = the killed Supervisor phase session, R = its --continue resume, D = the /automate driver sessions
K=4aaaf7cc-ab2f-4a5e-afd0-8fa3ab2dcbb3; R=18dfaa35-9251-4ab7-849a-629ebbf0c1f3
D1=e125c95b-fce8-4042-a973-47a0c6295f59; D2=51f82080-4c74-4b49-9b88-6154d32261a1
W1=ab960c9a775812276; W2=aa364f69cb988f4dc               # subtask 1 (settled in K) / subtask 2 (settled in R)
CK1=a1977033c104f5a3c; CK2=a49a47b7262659ad9              # a Context-Keeper of each session

# repo <name> — a sequential (non-lane) checkout on the item's feature branch, .supervisor/ ignored
repo() {
  local d="$T/$1"
  git init -q "$d"; git -C "$d" checkout -q -b feature/two-greeting-files; git -C "$d" commit -q --allow-empty -m init
  printf '.supervisor/\n' > "$d/.git/info/exclude"; mkdir -p "$d/.supervisor/logs"
  printf '%s' "$d"
}
# rows <log> <agent> <type> done|working — the hooks' rows for one child, as the live logs hold them
rows() {
  local f="$1" a="$2" ty="$3" k="$4" sid; sid="$(basename "$f" .jsonl)"
  ( umask 077
    [ -s "$f" ] || jq -nc --arg s "$sid" '{event: "agent_lifecycle", agent_id: null, state: "working", session_id: $s, cc_session_id: $s}' >> "$f"
    jq -nc --arg s "$sid" --arg a "$a" --arg t "$ty" '{event: "agent_lifecycle", agent_id: $a, agent_type: $t, state: "working", session_id: $s}' >> "$f"
    [ "$k" = "done" ] || exit 0
    jq -nc --arg s "$sid" --arg a "$a" --arg t "$ty" '{event: "agent_lifecycle", agent_id: $a, agent_type: $t, state: "ended", seam: "subagent_stop", session_id: $s}' >> "$f"
    case "$ty" in
      *worker) jq -nc --arg s "$sid" --arg a "$a" --arg t "$ty" '{event: "subtask_complete", agent_id: $a, agent_type: $t, rejected: false, result_block_present: true, session_id: $s}' >> "$f" ;;
    esac
    jq -nc --arg s "$sid" --arg a "$a" --arg t "$ty" '{event: "token_ledger", agent_id: $a, agent_type: $t, session_id: $s}' >> "$f"
    jq -nc --arg s "$sid" --arg a "$a" --arg t "$ty" '{event: "agent_identity", agent_id: $a, agent_type: $t, session_id: $s}' >> "$f"
    jq -nc --arg s "$sid" --arg a "$a" --arg t "$ty" '{event: "agent_lifecycle", agent_id: $a, agent_type: $t, state: "ended", seam: "task_return", session_id: $s}' >> "$f" )
}
driver_log() { ( umask 077; jq -nc --arg s "$2" '{event: "agent_lifecycle", agent_id: null, state: "working", session_id: $s}' >> "$1/$2.jsonl" ); }
# state <repo> <sid> <worker id>... — the resumed session's state.md: ## Worker Results headings, status running
state() {
  local d="$1" sid="$2" i=0; shift 2
  { printf '# Supervisor State\n\n## Session\n- session_id: %s\n- branch: feature/two-greeting-files\n' "$sid"
    printf -- '- status: running\n- phase: FINALIZE\n- task_id: 2026-12-14-two-greeting-files\n\n## Worker Results\n'
    for w in "$@"; do i=$((i + 1)); printf '\n### %s (%s)\n- agent_id: %s\n- subtask_id: %s\n- status: completed\n' "$w" "$i" "$w" "$i"; done
    printf '\n## Error Log\n'; } > "$d/.supervisor/state.md"
}
# live <repo> — the live run's logs: two driver sessions, the killed phase (CK1 + W1), the resumed phase (CK2 + W2)
live() {
  local L="$1/.supervisor/logs"
  driver_log "$L" "$D1"; driver_log "$L" "$D2"
  rows "$L/$K.jsonl" "$CK1" loomwright:loomwright:context-keeper "done"
  rows "$L/$K.jsonl" "$W1" loomwright:loomwright:worker "done"
  rows "$L/$R.jsonl" "$CK2" loomwright:loomwright:context-keeper "done"
  rows "$L/$R.jsonl" "$W2" loomwright:loomwright:worker "done"
}
# join <checker> <repo> <args>... — the call as point 5 makes it, from the repo root (relative repo-shaped --log)
join() { local c="$1" d="$2"; shift 2; ( cd "$d" && bash "$c" "$@" 2>/dev/null ); }
st()  { printf '%s' "$1" | jq -r '.status // empty'; }
uns() { printf '%s' "$1" | jq -r '(.unsettled_agent_ids // []) | join(",")'; }
jl()  { printf '%s' "$1" | jq -r '.job_logs // 0'; }
marker() { M_OUT="$(cd "$1" && env CLAUDE_PROJECT_DIR="$1" bash "$GUARD" write-marker 2>/dev/null)"; M_RC=$?; }

# ---- RS1: the live shape, host mode off ----------------------------------------------------------------------
A="$(repo a)"; live "$A"
R1="$(join "$CCS" "$A" --log ".supervisor/logs/$R.jsonl" --all --expect-id "$W1" --expect-id "$W2")"
check "RS1 the resumed session's point 5 settles the killed session's worker (live: children_unsettled $W1)" \
  "$(st "$R1"):$(uns "$R1")" "settled:"
check "RS1b … the output names the one job log read (job_logs 1: the killed session, not the driver logs)" "$(jl "$R1")" 1
check "RS1c … no lane_logs key (this is not a lane)" "$(printf '%s' "$R1" | jq -r 'has("lane_logs")')" false

# ---- RS2: write-marker in the same shape ---------------------------------------------------------------------
state "$A" "$R" "$W1" "$W2"
marker "$A"
check "RS2 write-marker writes the marker (exit 0, children_check settled)" \
  "$M_RC:$(printf '%s' "$M_OUT" | jq -r '.children_check // empty')" "0:settled"

# ---- RS3: --agent-id read through the resumed session's log --------------------------------------------------
R3="$(join "$CCS" "$A" --log ".supervisor/logs/$R.jsonl" --agent-id "$W1")"
check "RS3 --agent-id for the killed session's worker settles from the resumed session's log" "$(st "$R3")" settled

# ---- RS4: still fail-CLOSED ----------------------------------------------------------------------------------
B="$(repo b)"; LB="$B/.supervisor/logs"
rows "$LB/$K.jsonl" "$W1" loomwright:loomwright:worker working          # killed mid-run: no terminal row anywhere
rows "$LB/$R.jsonl" "$W2" loomwright:loomwright:worker "done"
R4="$(join "$CCS" "$B" --log ".supervisor/logs/$R.jsonl" --all --expect-id "$W1" --expect-id "$W2")"
check "RS4 a recorded worker killed mid-run (working row only) stays unsettled" "$(st "$R4"):$(uns "$R4")" "unsettled:$W1"
state "$B" "$R" "$W1" "$W2"; marker "$B"
check "RS4b … write-marker refuses children_unsettled" \
  "$M_RC:$(printf '%s' "$M_OUT" | jq -r '.reason // empty')" "1:children_unsettled"
R4c="$(join "$CCS" "$B" --log ".supervisor/logs/$R.jsonl" --agent-id "$W1")"
check "RS4c … --agent-id for it stays unsettled" "$(st "$R4c")" unsettled

C="$(repo c)"; LC="$C/.supervisor/logs"
rows "$LC/$R.jsonl" "$W2" loomwright:loomwright:worker "done"
mkdir -p "$T/elsewhere/logs"; rows "$T/elsewhere/logs/$K.jsonl" "$W1" loomwright:loomwright:worker "done"
rows "$LC/0other-job.jsonl" a0123456789abcdef loomwright:loomwright:worker "done"   # another job's session
R4d="$(join "$CCS" "$C" --log ".supervisor/logs/$R.jsonl" --all --expect-id "$W1" --expect-id "$W2")"
check "RS4d a terminal row only in a log outside the session log's dir is never read (unsettled)" \
  "$(st "$R4d"):$(uns "$R4d")" "unsettled:$W1"
check "RS4e … a sibling log naming none of the job's recorded workers is not read (no job_logs)" "$(jl "$R4d")" 0
R4f="$(join "$CCS" "$A" --log ".supervisor/logs/$R.jsonl" --all --expect-id "$W2")"
check "RS4f the checked ids never grow: the killed session's CK1/W1 are not checked when not expected" \
  "$(st "$R4f"):$(jl "$R4f")" "settled:0"
mkdir -p "$T/arbitrary/scratch"; cp "$A/.supervisor/logs/$K.jsonl" "$A/.supervisor/logs/$R.jsonl" "$T/arbitrary/scratch/"
R4h="$(join "$CCS" "$A" --log "$T/arbitrary/scratch/$R.jsonl" --all --expect-id "$W1" --expect-id "$W2")"
check "RS4h an arbitrary --log dir (not named logs) is never scanned: the sibling holding W1's rows is not read" \
  "$(st "$R4h"):$(uns "$R4h"):$(jl "$R4h")" "unsettled:$W1:0"
R4i="$(join "$CCS" "$A" --log "$T/arbitrary/scratch/$R.jsonl" --agent-id "$W1")"
check "RS4i … --agent-id through it stays unsettled too" "$(st "$R4i"):$(jl "$R4i")" "unsettled:0"
mkdir -p "$T/nolog/.supervisor/logs"; git init -q "$T/nolog"
R4g="$(join "$CCS" "$T/nolog" --log ".supervisor/logs/$R.jsonl" --all --expect-id "$W1")"
check "RS4g no session log and no sibling: --all --expect-id unsettled, unchanged" "$(st "$R4g"):$(uns "$R4g")" "unsettled:$W1"

# ---- RS5: --all without --expect-id: unchanged ---------------------------------------------------------------
R5="$(join "$CCS" "$A" --log ".supervisor/logs/$R.jsonl" --all)"
check "RS5 --all alone reads the session log only (settled from its own identity rows, no job_logs)" \
  "$(st "$R5"):$(jl "$R5")" "settled:0"

# ---- RS6: host mode — the same split inside the gate dir -----------------------------------------------------
H="$(repo h)"; ( umask 077; mkdir -p "$T/studio/session-1/logs" )
HS="$T/studio/session-1"
rows "$HS/logs/$K.jsonl" "$W1" loomwright:loomwright:worker "done"
rows "$HS/logs/$R.jsonl" "$W2" loomwright:loomwright:worker "done"
hjoin() { ( cd "$1" && env LOOMWRIGHT_HOST_MODE=1 LOOMWRIGHT_HOST_STATE_DIR="$2" bash "$CCS" --log ".supervisor/logs/$R.jsonl" --all --expect-id "$W1" --expect-id "$W2" 2>/dev/null ); }
R6="$(hjoin "$H" "$HS")"
check "RS6 host mode: the killed session's log in the gate dir's logs/ settles its worker" "$(st "$R6"):$(jl "$R6")" "settled:1"
chmod g+w "$HS/logs"
R6b="$(hjoin "$H" "$HS")"
check "RS6b … a group-writable gate logs/ dir is never read as job evidence (unsettled)" \
  "$(st "$R6b"):$(uns "$R6b"):$(jl "$R6b")" "unsettled:$W1:0"
chmod g-w "$HS/logs"

# ---- RS7: MUTATION CONTROL -----------------------------------------------------------------------------------
LINE='cs_job_logs_impl   # the job'"'"'s other sessions (header THE JOB'"'"'S SESSIONS)'
check "RS7 the checker reads the job's sessions on one line" "$(grep -cxF -- "  $LINE" "$CCS" | tr -d ' ')" 1
mkdir -p "$T/mut"; cp "$HERE/host-mode.sh" "$HERE/run-root.sh" "$T/mut/"
if awk -v l="  $LINE" '$0 == l { print "  :"; next } { print }' "$CCS" > "$T/mut/check-children-settled.sh" \
   && ! grep -qxF -- "  $LINE" "$T/mut/check-children-settled.sh"; then
  R7="$(join "$T/mut/check-children-settled.sh" "$A" --log ".supervisor/logs/$R.jsonl" --all --expect-id "$W1" --expect-id "$W2")"
  check "RS7b mutant (no job-session read) ⇒ the live shape reads unsettled — RS1 would be red" \
    "$(st "$R7"):$(uns "$R7")" "unsettled:$W1"
else bad "RS7b mutant not built"; fi

echo "RESULT: $PASS passed, $FAIL failed"
[ "$FAIL" -eq 0 ]
