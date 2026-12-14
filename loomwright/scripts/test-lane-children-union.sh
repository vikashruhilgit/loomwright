#!/usr/bin/env bash
# test-lane-children-union.sh — FINALIZE's children gate on a lane resumed by a later coordinator session reads
# every log the lane's task used (check-children-settled.sh, "THE LANE'S LOGS").
#
# Run automate-2026-12-09-005520 (Loomwright Studio, LOOMWRIGHT_HOST_MODE=1, one host state dir per coordinator
# session): after #1133 kept each lane's state.md in one dir, every resumed lane was still stopped by the children
# gate, because the evidence for its children was split two ways:
#   - by DIR: before #1131 the lanes wrote into the coordinator's own dir (`session-341/logs/<plugin sid>.jsonl`),
#     and before #1133 into a new `session-<n>/lane-<lane run id>` dir per relaunch;
#   - by SESSION: a resumed session is a new Claude Code session, and the log-ownership rule (loom-log-owner.sh)
#     sends its children's rows to `<its own Claude session id>.jsonl`, never into the plugin session's log.
# The gate read one file, `<gate dir>/logs/<plugin sid>.jsonl`, so workers with every terminal row read unsettled.
#
#   LU1  the drain path (live L1): the drain session's write-marker settles workers whose rows are only in the
#        pre-#1131 coordinator dir, and its push is allowed; a lost worker still refuses and the push is denied
#   LU2  the `/supervisor --continue` path (live L2): a pre-crash worker (old coordinator dir) and the resumed
#        session's own worker (its Claude-session log in the kept dir) both settle; the push is allowed
#   LU3  the driver's FINALIZE read (live L3, supervisor-next-step.sh's call shape): workers split across the old
#        coordinator dir, an earlier lane dir and the kept dir settle; --agent-id reads the same union
#   LU4  still fail-CLOSED: a worker with no terminal row anywhere; a terminal row only in ANOTHER lane's dir, in a
#        group-writable dir, in a non-session log of a coordinator dir, or under a gate dir not named for the lane —
#        each stays unsettled; the checked id set never grows. A checkout that is not a lane gets no lane read
#        (lane_logs 0); a log beside its session log naming the expected id is still read, as one of the job's
#        sessions (job_logs — check-children-settled.sh "THE JOB'S SESSIONS", test-resumed-session-children-union.sh)
#   LU5  host mode off, a lane clone: the resumed session's Claude-session log in the lane's .supervisor/logs counts
#   LU6  MUTATION CONTROL: a copy of the checker with the union switched off turns LU3 back to unsettled
#   LU7  the session log never written (only the lane's other logs exist): --all --expect-id and --agent-id settle
#        from them; --all alone stays no_identity_rows; the inverse (no lane) reads no lane log — the sibling log
#        naming the expected id settles as a job log, and write-marker still refuses session_log_missing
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

T="$(cd "$(mktemp -d "${TMPDIR:-/tmp}/lu.XXXXXX")" && pwd -P)"
trap 'chmod -R u+w "$T" 2>/dev/null; rm -rf "$T"' EXIT
export HOME="$T/home"; mkdir -p "$HOME"
export GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@example.invalid GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@example.invalid
export GIT_CONFIG_NOSYSTEM=1
unset CLAUDE_PROJECT_DIR LOOMWRIGHT_HOST_MODE LOOMWRIGHT_HOST_STATE_DIR LOOMWRIGHT_ALLOW_GATE_CONFIG_EDITS \
  LOOMWRIGHT_STALE_RUN_SECONDS

RUN=automate-2026-12-09-005520
PRIMARY="$T/primary"; git init -q "$PRIMARY"; git -C "$PRIMARY" commit -q --allow-empty -m init
# lane <n> — a lane clone of the run, on its item's feature branch, with .supervisor/lane.json
lane() {
  local d="$T/lanes/$RUN/L$1"
  git init -q "$d"; git -C "$d" checkout -q -b "feature/lu-l$1"; git -C "$d" commit -q --allow-empty -m "subtask: l$1"
  printf '.supervisor/\n' > "$d/.git/info/exclude"; mkdir -p "$d/.supervisor/logs"
  jq -n --arg l "L$1" --arg r "$RUN-L$1" --arg p "$RUN" --arg pr "$PRIMARY" \
    '{schema_version: 1, lane: $l, run_id: $r, parent_run_id: $p, primary: $pr}' > "$d/.supervisor/lane.json"
  printf '%s' "$d"
}
# the Studio state root: one dir per coordinator session, private as Studio makes them
STH="$T/studio"; ( umask 077; mkdir -p "$STH" )
pdir() { ( umask 077; mkdir -p "$1/logs" ); printf '%s' "$1"; }
# rows <log> <cc owner> <agent> done|lost|rejected-only — the hooks' rows for one child, appended
rows() {
  local f="$1" cc="$2" a="$3" k="$4" sid; sid="$(basename "$f" .jsonl)"
  ( umask 077
    [ -s "$f" ] || jq -nc --arg s "$sid" --arg c "$cc" '{event: "agent_lifecycle", agent_id: null, state: "working", session_id: $s, cc_session_id: $c}' >> "$f"
    jq -nc --arg s "$sid" --arg c "$cc" --arg a "$a" '{event: "agent_lifecycle", agent_id: $a, agent_type: "loomwright:loomwright:worker", state: "working", session_id: $s, cc_session_id: $c}' >> "$f"
    case "$k" in
      done)
        jq -nc --arg s "$sid" --arg c "$cc" --arg a "$a" '{event: "agent_lifecycle", agent_id: $a, agent_type: "loomwright:loomwright:worker", state: "ended", seam: "subagent_stop", session_id: $s, cc_session_id: $c}' >> "$f"
        jq -nc --arg s "$sid" --arg c "$cc" --arg a "$a" '{event: "subtask_complete", agent_id: $a, agent_type: "loomwright:loomwright:worker", rejected: false, result_block_present: true, session_id: $s, cc_session_id: $c}' >> "$f"
        jq -nc --arg s "$sid" --arg c "$cc" --arg a "$a" '{event: "agent_identity", agent_id: $a, agent_type: "loomwright:loomwright:worker", session_id: $s, cc_session_id: $c}' >> "$f"
        jq -nc --arg s "$sid" --arg c "$cc" --arg a "$a" '{event: "agent_lifecycle", agent_id: $a, agent_type: "loomwright:loomwright:worker", state: "ended", seam: "task_return", session_id: $s, cc_session_id: $c}' >> "$f" ;;
      rejected-only)
        jq -nc --arg s "$sid" --arg c "$cc" --arg a "$a" '{event: "subtask_complete", agent_id: $a, agent_type: "loomwright:loomwright:worker", rejected: true, result_block_present: true, session_id: $s, cc_session_id: $c}' >> "$f" ;;
    esac )
}
# state <file> <sid> <status> [<branch>] <worker id>... — a Supervisor state.md with ## Worker Results headings
state() {
  local f="$1" sid="$2" st="$3" br="$4" i=0; shift 4
  { printf '# Supervisor State\n\n## Session\n- session_id: %s\n' "$sid"
    [ -n "$br" ] && printf -- '- branch: %s\n' "$br"
    printf -- '- task_id: t-%s\n- status: %s\n- phase: SELF_HEAL\n\n## Worker Results\n' "$sid" "$st"
    for w in "$@"; do i=$((i + 1)); printf '\n### %s (%s)\n- subtask_id: %s\n- status: completed\n' "$w" "$i" "$i"; done
    printf '\n## Error Log\n'; } > "$f"
}
# marker <lane> <host dir> — FINALIZE point 5 / heal: write-marker WITHOUT --skip-children-check; M_RC / M_OUT
marker() {
  M_OUT="$(cd "$1" && env LOOMWRIGHT_HOST_MODE=1 LOOMWRIGHT_HOST_STATE_DIR="$2" CLAUDE_PROJECT_DIR="$1" \
    bash "$GUARD" write-marker 2>/dev/null)"; M_RC=$?
}
# push <lane> <host dir> — the publish guard as the hook runs it on `git push`; G_RC / G_OUT
push() {
  local p; p="$(jq -nc --arg cwd "$1" --arg c "git push origin $(git -C "$1" rev-parse --abbrev-ref HEAD)" \
    '{hook_event_name: "PreToolUse", session_id: "cc-resumed", cwd: $cwd, tool_name: "Bash", tool_use_id: "tu", tool_input: {command: $c}}')"
  G_OUT="$(cd "$1" && printf '%s' "$p" | env LOOMWRIGHT_HOST_MODE=1 LOOMWRIGHT_HOST_STATE_DIR="$2" CLAUDE_PROJECT_DIR="$1" \
    bash "$GUARD" 2>&1)"; G_RC=$?
}
# join <checker> <lane> <host dir|''> <sid> <args>... — the driver's FINALIZE read (supervisor-next-step.sh's
# shape: an absolute <run root>/.supervisor/logs/<sid>.jsonl) from the lane clone; '' = host mode off
join() {
  local c="$1" l="$2" h="$3" s="$4"; shift 4
  if [ -n "$h" ]; then
    (cd "$l" && env LOOMWRIGHT_HOST_MODE=1 LOOMWRIGHT_HOST_STATE_DIR="$h" bash "$c" --log "$l/.supervisor/logs/$s.jsonl" "$@" 2>/dev/null)
  else
    (cd "$l" && bash "$c" --log "$l/.supervisor/logs/$s.jsonl" "$@" 2>/dev/null)
  fi
}
st() { printf '%s' "$1" | jq -r '.status // "none"'; }
uns() { printf '%s' "$1" | jq -r '(.unsettled_agent_ids // []) | join(",")'; }

# ---- the live shape: three coordinator sessions' dirs --------------------------------------------------------
OLD1="$(pdir "$STH/session-341")"     # pre-#1131: L1's and L2's first Supervisor sessions wrote HERE (shared)
OLD2="$(pdir "$STH/session-342")"     # pre-#1131: L3's first Supervisor session
mkdir -p "$STH/session-366" "$STH/session-372" "$STH/session-374" "$STH/session-378"; chmod 700 "$STH"/session-*

# ---- LU1: the drain path (L1) --------------------------------------------------------------------------------
L1="$(lane 1)"; S1=f4b7d0cb-20a1-4f39-a362-3ed0a7a63109; W1=a7637564649b99d56; W2=aabb70e8b72d9fb95; W1X=a11c0ffee0dead001
K1="$(pdir "$STH/session-372/lane-$RUN-L1")"
rows "$OLD1/logs/$S1.jsonl" "$S1" "$W1" done; rows "$OLD1/logs/$S1.jsonl" "$S1" "$W2" done
# the kept dir: the gate copy projected failed with the branch; the plugin log owned by the drain session (its
# first line), which holds no child; the drain's own review child in its Claude-session log
state "$K1/state.md" "$S1" failed feature/lu-l1 "$W1" "$W2"
( umask 077; jq -nc --arg s "$S1" '{event: "session_end", session_id: $s, cc_session_id: "cc-drain"}' > "$K1/logs/$S1.jsonl" )
rows "$K1/logs/cc-drain.jsonl" cc-drain ad2e417f8f382afd0 done
# the repo seed: live, no branch line (host mode), the run's Worker Results
state "$L1/.supervisor/state.md" "$S1" running "" "$W1" "$W2"
marker "$L1" "$K1"
check "LU1 drain write-marker: workers logged only in the pre-#1131 coordinator dir settle" \
  "$M_RC:$(printf '%s' "$M_OUT" | jq -r '.children_check // .reason')" "0:settled"
push "$L1" "$K1"
check "LU1b … and the drain's push (fix commit) is allowed" "$G_RC" 0
# a worker the run recorded that left no terminal row anywhere — the gate still refuses, and the push is denied
state "$L1/.supervisor/state.md" "$S1" running "" "$W1" "$W2" "$W1X"
rows "$K1/logs/cc-drain.jsonl" cc-drain "$W1X" lost
git -C "$L1" commit -q --allow-empty -m "heal: fix 2"
marker "$L1" "$K1"
check "LU1c a recorded worker with no terminal row anywhere: write-marker refuses children_unsettled naming it" \
  "$M_RC:$(printf '%s' "$M_OUT" | jq -r '.reason'):$(printf '%s' "$M_OUT" | jq -r '.children.unsettled_agent_ids | join(",")')" \
  "1:children_unsettled:$W1X"
push "$L1" "$K1"
check "LU1d … and the push is denied" "$G_RC" 2

# ---- LU2: the /supervisor --continue path (L2) ---------------------------------------------------------------
L2="$(lane 2)"; S2=e147f8b1-5f4a-4a87-951d-eef5a4803d7a; W3=aa9a9f7e9f854b76a; W4=a0e904ae368e3c7ef
K2="$(pdir "$STH/session-374/lane-$RUN-L2")"
rows "$OLD1/logs/$S2.jsonl" "$S2" "$W3" done                    # the pre-crash Supervisor session's worker
# the kept dir: the plugin log written by the pre-crash session's last turn; the --continue session (a new Claude
# session) logged its own worker under its Claude session id
( umask 077; jq -nc --arg s "$S2" '{event: "session_end", session_id: $s, cc_session_id: $s}' > "$K2/logs/$S2.jsonl" )
rows "$K2/logs/cc-continue.jsonl" cc-continue "$W4" done
state "$K2/state.md" "$S2" failed feature/lu-l2 "$W3" "$W4"
state "$L2/.supervisor/state.md" "$S2" running "" "$W3" "$W4"
marker "$L2" "$K2"
check "LU2 --continue write-marker: the pre-crash worker and the resumed session's own worker both settle" \
  "$M_RC:$(printf '%s' "$M_OUT" | jq -r '.children_check // .reason')" "0:settled"
push "$L2" "$K2"
check "LU2b … and the heal push is allowed" "$G_RC" 0

# ---- LU3: the driver's FINALIZE read (L3) --------------------------------------------------------------------
L3="$(lane 3)"; S3=58937678-4fc3-4774-956d-e20dfb40dba0
W5=ab2c84c62adbcb038; W6=aa45628f31b650a5a; W7=a0126026d8f97ff73; W8=a8888888888888888
K3="$(pdir "$STH/session-378/lane-$RUN-L3")"; E3="$(pdir "$STH/session-366/lane-$RUN-L3")"
rows "$OLD2/logs/$S3.jsonl" "$S3" "$W5" rejected-only; rows "$OLD2/logs/$S3.jsonl" "$S3" "$W5" done
rows "$OLD2/logs/$S3.jsonl" "$S3" "$W6" done
rows "$E3/logs/$S3.jsonl" "$S3" "$W8" done                       # a pre-#1133 relaunch's own lane dir
( umask 077; jq -nc --arg s "$S3" '{event: "agent_lifecycle", agent_id: null, state: "working", session_id: $s, cc_session_id: $s}' > "$K3/logs/$S3.jsonl" )
rows "$K3/logs/cc-l3.jsonl" cc-l3 "$W7" done                     # subtask 3, the resumed session's log
R="$(join "$CCS" "$L3" "$K3" "$S3" --all --expect-id "$W5" --expect-id "$W6" --expect-id "$W7" --expect-id "$W8")"
check "LU3 split logs (old coordinator dir + earlier lane dir + kept dir, two session ids) settle" "$(st "$R"):$(uns "$R")" "settled:"
R="$(join "$CCS" "$L3" "$K3" "$S3" --agent-id "$W6")"
check "LU3b --agent-id (per-subtask gate) reads the same union: settled" "$(st "$R")" settled
R="$(join "$CCS" "$L3" "$K3" "$S3" --agent-id "$W7")"
check "LU3c --agent-id for the resumed session's own worker: settled" "$(st "$R")" settled

# ---- LU4: still fail-CLOSED ----------------------------------------------------------------------------------
WL=a1111111111111111; WO=a2222222222222222; WG=a3333333333333333; WN=a4444444444444444
rows "$K3/logs/cc-l3.jsonl" cc-l3 "$WL" lost
R="$(join "$CCS" "$L3" "$K3" "$S3" --all --expect-id "$W5" --expect-id "$WL")"
check "LU4 a worker with only working rows (lost) stays unsettled; the rest settle" "$(st "$R"):$(uns "$R")" "unsettled:$WL"
R="$(join "$CCS" "$L3" "$K3" "$S3" --agent-id "$WL")"
check "LU4b … --agent-id: unsettled" "$(st "$R")" unsettled
OL="$(pdir "$STH/session-366/lane-$RUN-L2")"; rows "$OL/logs/$S3.jsonl" "$S3" "$WO" done
R="$(join "$CCS" "$L3" "$K3" "$S3" --all --expect-id "$WO")"
check "LU4c a terminal row only in ANOTHER lane's dir does not settle" "$(st "$R"):$(uns "$R")" "unsettled:$WO"
GW="$(pdir "$STH/session-399")"; rows "$GW/logs/$S3.jsonl" "$S3" "$WG" done; chmod 770 "$GW"
R="$(join "$CCS" "$L3" "$K3" "$S3" --all --expect-id "$WG")"
check "LU4d a terminal row only in a group-writable coordinator dir does not settle" "$(st "$R"):$(uns "$R")" "unsettled:$WG"
rows "$OLD2/logs/cc-someone-else.jsonl" cc-someone-else "$WN" done
R="$(join "$CCS" "$L3" "$K3" "$S3" --all --expect-id "$WN")"
check "LU4e a coordinator dir's log that is not this session's does not settle (it may be any lane's)" "$(st "$R"):$(uns "$R")" "unsettled:$WN"
R="$(join "$CCS" "$L3" "$STH/session-378" "$S3" --all --expect-id "$W7")"
check "LU4f a gate dir not named for the lane (a coordinator's own dir) reads only its own log" "$(st "$R"):$(uns "$R")" "unsettled:$W7"
mv "$L3/.supervisor/lane.json" "$T/l3-lane.json"
R="$(join "$CCS" "$L3" "$K3" "$S3" --all --expect-id "$W7")"
check "LU4g a checkout that is not a lane (no lane.json): no lane read; only its gate dir's logs naming the expected id (job_logs)" \
  "$(st "$R"):$(printf '%s' "$R" | jq -r '(.lane_logs // 0|tostring) + "/" + (.job_logs // 0|tostring)')" "settled:0/1"
mv "$T/l3-lane.json" "$L3/.supervisor/lane.json"
# the id set never grows: a child with only an identity row in another log is not added to --all
rows "$K3/logs/cc-other.jsonl" cc-other a5555555555555555 lost
jq -nc '{event: "agent_identity", agent_id: "a5555555555555555"}' >> "$K3/logs/cc-other.jsonl"
R="$(join "$CCS" "$L3" "$K3" "$S3" --all --expect-id "$W7")"
check "LU4h the checked ids are the session log's identity rows + the expected ids, never another log's" "$(st "$R"):$(uns "$R")" "settled:"

# ---- LU5: host mode off, a lane clone ------------------------------------------------------------------------
L5="$(lane 5)"; S5=55555555-0000-0000-0000-000000000005; W9=a9999999999999999
( jq -nc --arg s "$S5" '{event: "session_end", session_id: $s, cc_session_id: $s}' > "$L5/.supervisor/logs/$S5.jsonl" )
rows "$L5/.supervisor/logs/cc-off.jsonl" cc-off "$W9" done
R="$(join "$CCS" "$L5" "" "$S5" --all --expect-id "$W9")"
check "LU5 host mode off: the resumed session's Claude-session log in the lane's .supervisor/logs settles" "$(st "$R")" settled
rm "$L5/.supervisor/lane.json"
R="$(join "$CCS" "$L5" "" "$S5" --all --expect-id "$W9")"
check "LU5b … a checkout that is not a lane: no lane read; the sibling log naming the expected id is a job log" \
  "$(st "$R"):$(printf '%s' "$R" | jq -r '(.lane_logs // 0|tostring) + "/" + (.job_logs // 0|tostring)')" "settled:0/1"

# ---- LU7: the session log itself never written; only the lane's other logs hold the rows ----------------------
# (the run's first session died before its first row; the resumed session logged under its own Claude session id)
L7="$(lane 7)"; S7=77777777-0000-0000-0000-000000000007; W70=a7070707070707070; W71=a7171717171717171
K7="$(pdir "$STH/session-378/lane-$RUN-L7")"
rows "$K7/logs/cc-l7.jsonl" cc-l7 "$W70" done
rows "$OLD2/logs/$S7.jsonl" "$S7" "$W71" done
R="$(join "$CCS" "$L7" "$K7" "$S7" --all --expect-id "$W70" --expect-id "$W71")"
check "LU7 no session log at all: --all --expect-id settles from the lane's other logs alone" \
  "$([ -e "$K7/logs/$S7.jsonl" ] && echo present || echo absent):$(st "$R"):$(uns "$R")" "absent:settled:"
R="$(join "$CCS" "$L7" "$K7" "$S7" --agent-id "$W70")"
check "LU7b … --agent-id settles from them too" "$(st "$R")" settled
R="$(join "$CCS" "$L7" "$K7" "$S7" --all)"
check "LU7c … --all with no --expect-id: no_identity_rows, as before (the ids come from the session log only)" "$(st "$R")" no_identity_rows
# write-marker on the same lane: its session_log_missing refusal yields to the lane's logs the check read
state "$L7/.supervisor/state.md" "$S7" running "" "$W70" "$W71"
marker "$L7" "$K7"
check "LU7g write-marker with no session log: settles from the lane's other logs (no session_log_missing)" \
  "$M_RC:$(printf '%s' "$M_OUT" | jq -r '.children_check // .reason')" "0:settled"
state "$L7/.supervisor/state.md" "$S7" running "" "$W70" "$W71" a7272727272727272
marker "$L7" "$K7"
check "LU7h … a recorded worker with no terminal row anywhere still refuses children_unsettled" \
  "$M_RC:$(printf '%s' "$M_OUT" | jq -r '.reason')" "1:children_unsettled"
mv "$L7/.supervisor/lane.json" "$T/l7-lane.json"
marker "$L7" "$K7"
check "LU7i … not a lane, no session log: write-marker refuses session_log_missing, unchanged" \
  "$M_RC:$(printf '%s' "$M_OUT" | jq -r '.reason')" "1:session_log_missing"
R="$(join "$CCS" "$L7" "$K7" "$S7" --agent-id "$W70")"
check "LU7d inverse — no session log and no lane: no lane read; --agent-id settles from the job log naming it" \
  "$(st "$R"):$(printf '%s' "$R" | jq -r '(.lane_logs // 0|tostring) + "/" + (.job_logs // 0|tostring)')" "settled:0/1"
R="$(join "$CCS" "$L7" "$K7" "$S7" --all --expect-id "$W70")"
check "LU7e … --all --expect-id: no lane read, the job log settles it (test-resumed-session-children-union.sh)" \
  "$(st "$R"):$(printf '%s' "$R" | jq -r '(.lane_logs // 0|tostring) + "/" + (.job_logs // 0|tostring)')" "settled:0/1"
R="$(join "$CCS" "$L7" "$K7" "$S7" --all)"
check "LU7f … --all alone: no_identity_rows, unchanged" "$(st "$R")" no_identity_rows
mv "$T/l7-lane.json" "$L7/.supervisor/lane.json"

# ---- LU6: MUTATION CONTROL -------------------------------------------------------------------------------------
LINE='cs_lane_logs   # the lane'"'"'s other logs (header THE LANE'"'"'S LOGS)'
check "LU6 the checker reads the lane's logs on one line" "$(grep -cxF -- "$LINE" "$CCS" | tr -d ' ')" 1
mkdir -p "$T/mut"; cp "$HERE/host-mode.sh" "$HERE/run-root.sh" "$T/mut/"
awk -v l="$LINE" '$0 == l { print ":"; next } { print }' "$CCS" > "$T/mut/check-children-settled.sh"
if [ -s "$T/mut/check-children-settled.sh" ] && ! cmp -s "$CCS" "$T/mut/check-children-settled.sh" && bash -n "$T/mut/check-children-settled.sh"; then
  R="$(join "$T/mut/check-children-settled.sh" "$L3" "$K3" "$S3" --all --expect-id "$W5" --expect-id "$W7")"
  check "LU6b mutant (no union) ⇒ LU3's split workers read unsettled — LU3 would be red" "$(st "$R"):$(uns "$R")" "unsettled:$W7,$W5"
else bad "LU6b mutant not built"; fi

echo "RESULT: $PASS passed, $FAIL failed"
[ "$FAIL" -eq 0 ]
