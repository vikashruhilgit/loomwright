declare -F tal_pgrep >/dev/null && [ -n "${T:-}" ] && [ -d "$T" ] || { echo "${BASH_SOURCE[0]##*/}: run via test-automate-lanes.sh, never standalone (its kills need the suite's \$T)" >&2; exit 2; }
# ---- ST: a lane's host state dir is fixed for the lane's whole life (host mode) ------------------------------------
# Run automate-2026-12-09-005520: Loomwright Studio gives every coordinator TURN its own LOOMWRIGHT_HOST_STATE_DIR
# (`…/session-<coordinator session id>/`), so #1131's `<current parent>/lane-<lane run id>` gave each relaunch a new,
# empty dir (L1 and L3 had copies under four session dirs). L2, resumed as `/supervisor --continue` from a new
# coordinator session, read an empty dir and FINALIZE's push was denied automate_run_unrun. Here: the dir is chosen
# at the lane's first launch and recorded coordinator-side (<primary>/.supervisor/automate/<parent>.<lane>.host-state);
# every later launch, from any coordinator dir, reuses it after re-checking it; the launchers seed the dir's state.md
# (build-state.sh --seed) before the session starts; a lane with no record adopts the newest of its own earlier dirs.
: "${MUT:=$T/mut}"; mkdir -p "$MUT"
[ -f "$MUT/host-mode.sh" ] || cp "$HERE/host-mode.sh" "$MUT/host-mode.sh"
[ -f "$MUT/build-state.sh" ] || cp "$HERE/build-state.sh" "$MUT/build-state.sh"
[ -f "$MUT/run-root.sh" ] || cp "$HERE/run-root.sh" "$MUT/run-root.sh"
: "${LOOMWRIGHT_LANES_RESOLVE_BASE:=$HERE/resolve-base-branch.sh}"; export LOOMWRIGHT_LANES_RESOLVE_BASE
PST=automate-2026-12-09-020000; RFST="$P/.supervisor/automate/$PST.md"
printf '# Automate Run: %s\n\n## Progress\n' "$PST" > "$RFST"
for n in 1 2 3; do run lane-create "$RFST" "$(tal_item "$n")" "$n" --parallel 3 >/dev/null; done
SL1="$T/work/primary-lanes/$PST/L1"; SL2="$T/work/primary-lanes/$PST/L2"; SL3="$T/work/primary-lanes/$PST/L3"
STH="$T/studio-state"; HA="$STH/session-366"; HB="$STH/session-374"
( umask 077; mkdir -p "$HA" "$HB" )
SA1="$HA/lane-$PST-L1"; SA2="$HA/lane-$PST-L2"; SA3="$HA/lane-$PST-L3"
st_rec() { printf '%s' "$P/.supervisor/automate/$PST.$1.host-state"; }
STOWN='/automate --resume'; STN="$T/st.names"; printf 'LOOMWRIGHT_HOST_STATE_DIR\n' > "$STN"
check "ST0 fixture: three lanes of a fresh parent, two coordinator session dirs, no lane dir and no record yet" \
  "$([ -s "$SL3/.supervisor/lane.json" ] && [ -d "$HA" ] && [ -d "$HB" ] && [ ! -e "$SA1" ] && [ ! -e "$(st_rec L1)" ] && echo ok)" ok

st_env() { sed -n 's/^SETENV LOOMWRIGHT_HOST_STATE_DIR=//p' "$STUB_LOG" | tail -1; }
# st_launch <lane dir> <coordinator dir> [<script>] [<extra args>...] — lane-launch from that coordinator's env
st_launch() {
  local l="$1" h="$2" s="${3:-$S}"; shift 3 2>/dev/null || shift $#
  ST_OUT="$(STUB_ENV_NAMES="$STN" LOOMWRIGHT_HOST_MODE=1 LOOMWRIGHT_HOST_STATE_DIR="$h" LOOMWRIGHT_LANE_RECHECK_S=0 \
    bash "$s" lane-launch "$l" --owner-command "$STOWN" "$@" 2>&1)"; ST_RC=$?
  wait_gone "$l"
}
# st_state <file> <session> [<branch>] [<status>] — a state.md the way Context-Keeper seeds it (branch line optional)
st_state() {
  { printf '# Supervisor State\n\n## Config\n- max_workers: 1\n\n## Session\n- session_id: %s\n' "$2"
    [ -n "${3:-}" ] && printf -- '- branch: %s\n' "$3"
    printf -- '- task_id: t-%s\n- status: %s\n- phase: INIT\n\n## Decisions Log\n- keep me\n' "$2" "${4:-running}"; } > "$1"
}
# st_branch <lane> <branch> — the lane on its item's feature branch with one commit
st_branch() { git -C "$1" checkout -q -b "$2" 2>/dev/null || git -C "$1" checkout -q "$2"; git -C "$1" commit -q --allow-empty -m "subtask: s1 — $2"; }
# st_sidecar <lane> <floor> — the lane's driver waiting on its run spawn (floor '' = a --continue spawn)
st_sidecar() { jq -nc --arg f "$2" '{next: "run-result", run_spawn_state_sid: $f, item: "reqs/a.md"}' > "$1/.supervisor/automate/$(jq -r .run_id "$1/.supervisor/lane.json").next-step.json"; }
# st_log <dir> <session> — the session log the run's hooks append in its host state dir
st_log() { ( umask 077; mkdir -p "$1/logs" ); jq -nc --arg s "$2" '{event: "session_start", session_id: $s, cc_session_id: "cc-st"}' > "$1/logs/$2.jsonl"; }
# st_guard <lane> <host dir> <cmd> — guard-finalize-publish.sh as the hook runs it in that lane's session; G_RC / G_OUT
st_guard() {
  local p; p="$(jq -nc --arg c "$3" --arg cwd "$1" '{hook_event_name: "PreToolUse", session_id: "cc-st", cwd: $cwd, tool_name: "Bash", tool_use_id: "tu-st", tool_input: {command: $c}}')"
  G_OUT="$(cd "$1" && printf '%s' "$p" | env -u LOOMWRIGHT_ALLOW_GATE_CONFIG_EDITS LOOMWRIGHT_HOST_MODE=1 LOOMWRIGHT_HOST_STATE_DIR="$2" \
    CLAUDE_PROJECT_DIR="$1" bash "$HERE/guard-finalize-publish.sh" 2>&1)"; G_RC=$?
}
st_marker() {
  ( cd "$1" && env -u LOOMWRIGHT_ALLOW_GATE_CONFIG_EDITS LOOMWRIGHT_HOST_MODE=1 LOOMWRIGHT_HOST_STATE_DIR="$2" CLAUDE_PROJECT_DIR="$1" \
    bash "$HERE/guard-finalize-publish.sh" write-marker --skip-children-check ) >/dev/null 2>&1
}
st_sid() { sed -n 's/^- session_id: //p' "$1" 2>/dev/null | head -1; }
st_br() { sed -n 's/^- branch: //p' "$1" 2>/dev/null | head -1; }

# ST1: first launch from coordinator session A records the lane's dir; relaunches from session B reuse it
st_launch "$SL1" "$HA"
check "ST1 first launch of L1 from session A: its dir under A" "$ST_RC:$(st_env)" "0:$SA1"
check "ST1b … recorded coordinator-side, one line naming that dir" "$(cat "$(st_rec L1)" 2>/dev/null)" "$SA1"
# L1 checkpoints under A: its Supervisor ran there (gate copy projected with the branch, session log), repo seed has no branch
st_branch "$SL1" feature/st-l1; st_state "$SL1/.supervisor/state.md" sup-L1
st_state "$SA1/state.md" sup-L1 feature/st-l1; st_log "$SA1" sup-L1
st_launch "$SL1" "$HB" "$S" --continue
check "ST2 --continue of L1 from coordinator session B: the SAME dir (A's)" "$ST_RC:$(st_env)" "0:$SA1"
check "ST2b … nothing created under session B" "$(find "$HB" -mindepth 1 -maxdepth 1 -name "lane-$PST-*" | wc -l | tr -d ' ')" 0
RFS1="$SL1/.supervisor/automate/$PST-L1.md"; printf '# Automate Run: %s-L1 — reqs/a.md\n\n## Progress\n' "$PST" > "$RFS1"
st_launch "$SL1" "$HB" "$S" --resume-run "$PST-L1"
check "ST2c --resume-run of L1 from session B: the same dir" "$ST_RC:$(st_env)" "0:$SA1"
PHO="$(STUB_ENV_NAMES="$STN" LOOMWRIGHT_HOST_MODE=1 LOOMWRIGHT_HOST_STATE_DIR="$HB" bash "$S" phase-launch "$RFS1" supervisor \
  --owner-command "$STOWN" --coordinator-session sess-coord -- '/loomwright:supervisor --continue task: t-sup-L1' 2>&1)"; PHR=$?; wait_gone "$SL1"
check "ST2d phase-launch (supervisor --continue) on L1 from session B: the same dir" "$PHR:$(st_env)" "0:$SA1"
check "ST2e the recorded dir's state.md still names L1's session and branch (never reset)" "$(st_sid "$SA1/state.md")|$(st_br "$SA1/state.md")" "sup-L1|feature/st-l1"
# ST3: FINALIZE's push from the resumed session, in the dir the launcher gave it, is allowed
st_sidecar "$SL1" ""
st_marker "$SL1" "$SA1"; st_guard "$SL1" "$SA1" "git push -u origin feature/st-l1"
check "ST3 resumed L1's FINALIZE push (marker written) is allowed in its recorded dir" "$G_RC" 0
# control — the #1131 shape: a fresh, empty lane dir under session B ⇒ the repo seed has no branch ⇒ denied
FRESH="$HB/lane-$PST-L1-control"; ( umask 077; mkdir "$FRESH" )
st_guard "$SL1" "$FRESH" "git push -u origin feature/st-l1"
check "ST3b control: the same push from a fresh empty dir is denied automate_run_unrun (the live failure)" \
  "$G_RC:$(printf '%s' "$G_OUT" | grep -c automate_run_unrun | tr -d ' ')" "2:2"
rm -rf "$FRESH"

# ST4: a lane resumed with --continue whose dir holds no state.md gets one before its session starts
st_launch "$SL2" "$HA"
check "ST4 first launch of L2 from session A: its own dir, distinct from L1's" "$ST_RC:$(st_env):$([ "$(st_env)" != "$SA1" ] && echo distinct)" "0:$SA2:distinct"
st_branch "$SL2" feature/st-l2; st_state "$SL2/.supervisor/state.md" sup-L2
check "ST4b precondition: L2's dir has no state.md and no session log" "$([ ! -e "$SA2/state.md" ] && [ ! -e "$SA2/logs/sup-L2.jsonl" ] && echo empty)" empty
st_launch "$SL2" "$HB" "$S" --continue
check "ST4c --continue of L2 from session B: the same dir" "$ST_RC:$(st_env)" "0:$SA2"
check "ST4d … seeded state.md before the session: L2's session, the lane's live branch, live status" \
  "$(st_sid "$SA2/state.md")|$(st_br "$SA2/state.md")|$(sed -n 's/^- status: //p' "$SA2/state.md" 2>/dev/null)" "sup-L2|feature/st-l2|running"
check "ST4e … the repo seed's other sections and keys carried over" \
  "$(grep -c '^- keep me$' "$SA2/state.md" 2>/dev/null | tr -d ' '):$(grep -c '^- task_id: t-sup-L2$' "$SA2/state.md" 2>/dev/null | tr -d ' ')" "1:1"
check "ST4f … the repo seed itself untouched" "$(st_br "$SL2/.supervisor/state.md")|$(st_sid "$SL2/.supervisor/state.md")" "|sup-L2"
st_sidecar "$SL2" ""; st_log "$SA2" sup-L2; st_marker "$SL2" "$SA2"
st_guard "$SL2" "$SA2" "git push -u origin feature/st-l2"
check "ST4g … and its FINALIZE push is allowed" "$G_RC" 0
# a genuinely unrun session is still denied: the spawn's floor IS the seeded session (no Supervisor ran since)
st_sidecar "$SL2" sup-L2
st_guard "$SL2" "$SA2" "git push -u origin feature/st-l2"
check "ST4h a run spawn no Supervisor answered (floor = the seeded session) is still denied automate_run_unrun" \
  "$G_RC:$(printf '%s' "$G_OUT" | grep -c automate_run_unrun | tr -d ' ')" "2:2"
rm -f "$SL2/.supervisor/automate/$PST-L2.next-step.json"

# ST5: build-state.sh --seed writes only for a live repo seed naming that session, and never over a newer projection
STB="$T/st-bs"; rm -rf "$STB"; mkdir -p "$STB"
git -C "$STB" init -q && git -C "$STB" commit -q --allow-empty -m init && git -C "$STB" checkout -q -b feature/bs
STD="$T/st-bs-state"; rm -rf "$STD"; ( umask 077; mkdir "$STD" )
st_seed() { LOOMWRIGHT_HOST_MODE="${2:-1}" LOOMWRIGHT_HOST_STATE_DIR="$STD" bash "$HERE/build-state.sh" --seed "$1" "$STB" >/dev/null 2>&1; echo "rc=$?"; }
mkdir -p "$STB/.supervisor"; st_state "$STB/.supervisor/state.md" bs-1 "" completed
check "ST5 a terminal repo seed is never seeded (exit 0, nothing written)" "$(st_seed bs-1)|$([ -e "$STD/state.md" ] && echo w || echo none)" "rc=0|none"
st_state "$STB/.supervisor/state.md" bs-1
check "ST5b a repo seed naming ANOTHER session: nothing written" "$(st_seed bs-other)|$([ -e "$STD/state.md" ] && echo w || echo none)" "rc=0|none"
check "ST5c host mode off: nothing written (the repo seed is the state)" "$(st_seed bs-1 0)|$([ -e "$STD/state.md" ] && echo w || echo none)|$(st_br "$STB/.supervisor/state.md")" "rc=0|none|"
check "ST5d a live repo seed naming the session: seeded with the live branch" "$(st_seed bs-1)|$(st_sid "$STD/state.md")|$(st_br "$STD/state.md")" "rc=0|bs-1|feature/bs"
jq -nc '{event: "session_end", status: "failed", session_id: "bs-1", cc_session_id: "cc-st"}' > "$STD/logs/bs-1.jsonl" 2>/dev/null \
  || { ( umask 077; mkdir -p "$STD/logs" ); jq -nc '{event: "session_end", status: "failed", session_id: "bs-1", cc_session_id: "cc-st"}' > "$STD/logs/bs-1.jsonl"; }
st_seed bs-1 >/dev/null
check "ST5e with the session's log present, --seed re-projects from the log (never the seed's running)" "$(sed -n 's/^- status: //p' "$STD/state.md")" failed
check "ST5f no write in the repo checkout (host mode)" "$(git -C "$STB" status --porcelain -- . ':!.supervisor' | wc -l | tr -d ' ')" 0

# ST6: a tampered recorded dir is refused, never replaced and never the shared dir
n0="$(claude_calls)"
st_launch "$SL3" "$HA"; check "ST6 first launch of L3: recorded" "$ST_RC:$(cat "$(st_rec L3)" 2>/dev/null)" "0:$SA3"
n0="$(claude_calls)"
mv "$SA3" "$SA3.real"; mkdir -p "$T/st-elsewhere"; ln -s "$T/st-elsewhere" "$SA3"
st_launch "$SL3" "$HB" "$S" --continue
check "ST6b recorded dir replaced by a symlink: refused, no session, nothing written through it, nothing created under B" \
  "$ST_RC:$(( $(claude_calls) - n0 )):$(printf '%s' "$ST_OUT" | grep -c 'host_state_dir_unavailable' | tr -d ' '):$(ls -A "$T/st-elsewhere" | wc -l | tr -d ' '):$(find "$HB" -mindepth 1 -maxdepth 1 -name "lane-$PST-L3*" | wc -l | tr -d ' ')" "1:0:1:0:0"
rm -f "$SA3"; mv "$SA3.real" "$SA3"; chmod 0770 "$SA3"
st_launch "$SL3" "$HB" "$S" --continue
check "ST6c recorded dir made group-writable: refused, no session" "$ST_RC:$(( $(claude_calls) - n0 )):$(printf '%s' "$ST_OUT" | grep -c 'host_state_dir_unavailable' | tr -d ' ')" "1:0:1"
chmod 0700 "$SA3"
( umask 077; mkdir -p "$HB/lane-$PST-L9" ); printf '%s\n' "$HB/lane-$PST-L9" > "$(st_rec L3)"
st_launch "$SL3" "$HB" "$S" --continue
check "ST6d record names another lane's dir: refused, no session" "$ST_RC:$(( $(claude_calls) - n0 ))" "1:0"
printf 'lane-%s-L3\n' "$PST" > "$(st_rec L3)"
st_launch "$SL3" "$HB" "$S" --continue
check "ST6e record not an absolute path: refused, no session" "$ST_RC:$(( $(claude_calls) - n0 ))" "1:0"
printf '%s\n' "$SA3" > "$(st_rec L3)"; rm -rf "$SA3"
st_launch "$SL3" "$HB" "$S" --continue
check "ST6f recorded dir gone: refused, no session, never re-created (here or under B)" \
  "$ST_RC:$(( $(claude_calls) - n0 )):$([ -e "$SA3" ] && echo made || echo none):$(find "$HB" -mindepth 1 -maxdepth 1 -name "lane-$PST-L3" | wc -l | tr -d ' ')" "1:0:none:0"
PHO="$(STUB_ENV_NAMES="$STN" LOOMWRIGHT_HOST_MODE=1 LOOMWRIGHT_HOST_STATE_DIR="$HB" bash "$S" phase-launch "$RFS1" supervisor \
  --owner-command "$STOWN" --coordinator-session sess-coord -- '/loomwright:supervisor --continue' 2>&1)"; PHR=$?; wait_gone "$SL1"
check "ST6g phase-launch on an intact lane is unaffected by another lane's bad record" "$PHR:$(st_env)" "0:$SA1"
check "ST7 the three lanes' recorded dirs are distinct" "$(printf '%s\n' "$(cat "$(st_rec L1)")" "$(cat "$(st_rec L2)")" "$SA3" | sort -u | wc -l | tr -d ' ')" 3

# ST8: a lane launched before the record existed adopts the newest of its own earlier dirs that holds a state.md
PQ=automate-2026-12-09-030000; RFQ="$P/.supervisor/automate/$PQ.md"
printf '# Automate Run: %s\n\n## Progress\n' "$PQ" > "$RFQ"
for n in 1 2; do run lane-create "$RFQ" "$(tal_item "$n")" "$n" --parallel 2 >/dev/null; done
QL1="$T/work/primary-lanes/$PQ/L1"; QL2="$T/work/primary-lanes/$PQ/L2"
HQ="$T/studio-old"; ( umask 077; mkdir -p "$HQ/session-366" "$HQ/session-368" "$HQ/session-370" "$HQ/session-371" "$HQ/session-372" "$HQ/session-380" )
st_old() {
  ( umask 077; mkdir -p "$HQ/$1/lane-$PQ-L1" )
  [ "$2" = state ] && { st_state "$HQ/$1/lane-$PQ-L1/state.md" "sup-$1"; touch -t "$3" "$HQ/$1/lane-$PQ-L1/state.md"; }
  touch -t "$3" "$HQ/$1/lane-$PQ-L1"
}
st_old session-366 state 202612090841; st_old session-372 state 202612090909; st_old session-368 nostate 202612091000
st_old session-371 state 202612091001; chmod 0775 "$HQ/session-371/lane-$PQ-L1"       # newer but group-writable: skipped
mkdir -p "$T/st-q-elsewhere"; st_state "$T/st-q-elsewhere/state.md" sup-sym; touch -t 202612091002 "$T/st-q-elsewhere/state.md"
ln -s "$T/st-q-elsewhere" "$HQ/session-370/lane-$PQ-L1"                                     # newest but a symlink: skipped
check "ST8 fixture: no record for the pre-fix lane" "$([ ! -e "$P/.supervisor/automate/$PQ.L1.host-state" ] && echo none)" none
st_launch "$QL1" "$HQ/session-380" "$S"
check "ST8b no record: adopts the newest private sibling dir holding a state.md (session-372's), and records it" \
  "$(st_env)|$(cat "$P/.supervisor/automate/$PQ.L1.host-state" 2>/dev/null)" "$HQ/session-372/lane-$PQ-L1|$HQ/session-372/lane-$PQ-L1"
check "ST8c … nothing created under the current coordinator's dir" "$([ -e "$HQ/session-380/lane-$PQ-L1" ] && echo made || echo none)" none
st_launch "$QL2" "$HQ/session-380" "$S"
check "ST8d no record and no earlier dir: a new one under the current dir, recorded" \
  "$ST_RC:$(st_env)|$(cat "$P/.supervisor/automate/$PQ.L2.host-state" 2>/dev/null)" "0:$HQ/session-380/lane-$PQ-L2|$HQ/session-380/lane-$PQ-L2"

# ST10: the live L2 shape. A pre-record lane whose only earlier dir holds a state.md projected FAILED (its session's log
# ends in a session_end the SessionEnd hook wrote after the deny), and whose repo seed names that session, `running`,
# with no branch. Adopted, seeded (from the log: still `failed`), the run spawn pending as a --continue spawn: the
# publish guard still reads the run live (the union with the repo seed), the run-spawn gate matches the adopted copy's
# branch, so FINALIZE's push is allowed once its marker is written, from a NEW Claude session too
run lane-create "$RFQ" "$(tal_item 3)" 3 --parallel 3 >/dev/null; QL3="$T/work/primary-lanes/$PQ/L3"
QD3="$HQ/session-374/lane-$PQ-L3"; ( umask 077; mkdir -p "$HQ/session-374" "$HQ/session-381" "$QD3/logs" )
st_branch "$QL3" feature/st-q3; st_state "$QL3/.supervisor/state.md" sup-Q3
st_state "$QD3/state.md" sup-Q3 feature/st-q3 failed
jq -nc '{event: "session_end", status: "failed", session_id: "sup-Q3", cc_session_id: "cc-st"}' > "$QD3/logs/sup-Q3.jsonl"
st_launch "$QL3" "$HQ/session-381" "$S"
[ "$ST_RC" = 0 ] || printf '       ST10 launch output: %s\n' "$ST_OUT"
check "ST10 pre-record lane with a FAILED earlier state.md: adopted and recorded" "$ST_RC:$(st_env):$(cat "$P/.supervisor/automate/$PQ.L3.host-state" 2>/dev/null)" "0:$QD3:$QD3"
check "ST10b … the seed re-projects from its log: still failed, the branch kept" "$(sed -n 's/^- status: //p' "$QD3/state.md")|$(st_br "$QD3/state.md")" "failed|feature/st-q3"
st_sidecar "$QL3" ""
st_guard "$QL3" "$QD3" "git push origin feature/st-q3"
check "ST10c before FINALIZE's marker: denied for the marker, not automate_run_unrun" \
  "$G_RC:$(printf '%s' "$G_OUT" | grep -c automate_run_unrun | tr -d ' '):$(printf '%s' "$G_OUT" | grep -c 'no finalize-gate marker' | tr -d ' ')" "2:0:2"
st_marker "$QL3" "$QD3"; st_guard "$QL3" "$QD3" "git push origin feature/st-q3"
check "ST10d after the marker: FINALIZE's push is allowed" "$G_RC" 0
rm -f "$QL3/.supervisor/automate/$PQ-L3.next-step.json"

# Mutation controls. (a) the record never found (keyed per process, as if there were none) ⇒ ST2's relaunch from B
# gets B's dir — the #1131 rule
L_REC='_lanes_host_state_rec() { printf '"'"'%s'"'"' "$LN_PRIMARY/.supervisor/automate/$LN_PARENT.$LN_LANE.host-state"; }'
check "ST9 the bundle names the record on one line" "$(grep -cxF -- "$L_REC" "$SB" | tr -d ' ')" 1
awk -v l="$L_REC" '$0 == l { print "_lanes_host_state_rec() { printf '"'"'%s'"'"' \"$LN_PRIMARY/.supervisor/automate/$LN_PARENT.$LN_LANE.host-state.$$\"; }"; next } { print }' "$SB" > "$MUT/st-norec.sh"
if [ -s "$MUT/st-norec.sh" ] && ! cmp -s "$SB" "$MUT/st-norec.sh" && bash -n "$MUT/st-norec.sh"; then
  # L1's dir without its state.md (as L2's was before its first seed): only the record keeps the lane there
  mv "$SA1/state.md" "$T/st-sa1-state.md"
  st_launch "$SL1" "$HB" "$MUT/st-norec.sh" --continue
  check "ST9b mutant (record not found) ⇒ L1 relaunched from B gets B's dir — ST2 would be red" "$(st_env)" "$HB/lane-$PST-L1"
  rm -rf "$HB/lane-$PST-L1"; rm -f "$P/.supervisor/automate/$PST.L1.host-state."*; mv "$T/st-sa1-state.md" "$SA1/state.md"
else bad "ST9b record mutant not built"; fi
# (b) the seed call dropped ⇒ an empty dir stays empty on --continue
L_SEED='  _lanes_host_state_seed "$LN_DIR" "$hs"'
check "ST9c the lane launcher seeds on one line" "$(grep -cxF -- "$L_SEED" "$SB" | tr -d ' ')" 1
awk -v l="$L_SEED" '$0 == l { next } { print }' "$SB" > "$MUT/st-noseed.sh"
if [ -s "$MUT/st-noseed.sh" ] && ! cmp -s "$SB" "$MUT/st-noseed.sh" && bash -n "$MUT/st-noseed.sh"; then
  rm -f "$SA2/state.md"
  st_launch "$SL2" "$HB" "$MUT/st-noseed.sh" --continue
  check "ST9d mutant (no seed) ⇒ L2's dir has no state.md after --continue — ST4d would be red" "$ST_RC:$([ -e "$SA2/state.md" ] && echo seeded || echo none)" "0:none"
else bad "ST9d seed mutant not built"; fi
