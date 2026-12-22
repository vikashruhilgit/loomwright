declare -F tal_pgrep >/dev/null && [ -n "${T:-}" ] && [ -d "$T" ] || { echo "${BASH_SOURCE[0]##*/}: run via test-automate-lanes.sh, never standalone (its kills need the suite's \$T)" >&2; exit 2; }
# test-automate-lanes.d/17-live-step-pr.sh — sourced by test-automate-lanes.sh (its own lane dir and stand-in
# processes; needs only 00-shared's helpers).
#
# LV — a running lane's step and PR are live, not only what its run file learned when a phase handed back. Run
# automate-2026-12-09-005520 L7 (2026-12-12): lane-status read "Build · INIT", pr null, branch null from the
# Supervisor phase's start at 09:34Z while PR #1173 opened at 12:52Z and Phase 4.5 ran 3+ hours — the run file
# gets its PR line only when the phase session returns, the clone's state.md stays at `phase: INIT` and carries
# no `branch:`, and its session id is the PHASE session's, not the lane driver's. The fixture below is that shape:
# a lane driver and a supervisor phase wrapper (stand-ins whose command lines are the real `_lane-run` ones), the
# clone on the item's feature branch, and a `gh` that lists the branch's PR.
echo "-- LV. live step and PR for a running lane (the L7 shape)"
LVR="$T/lv/lanes"; LVD="$LVR/L7"; LVRUN=automate-2026-12-09-005520-L7; LVPSID=sess-phase-64a0; LVLSID=sess-driver-f7d6
mkdir -p "$LVD/.supervisor/automate/$LVRUN.phase/supervisor" "$T/lv/bin"
LVD="$(cd "$LVD" && pwd -P)"; LVPH="$LVD/.supervisor/automate/$LVRUN.phase/supervisor"; LVRF="$LVD/.supervisor/automate/$LVRUN.md"
git -C "$LVD" init -q -b trunk && git -C "$LVD" commit -q --allow-empty -m base && git -C "$LVD" checkout -q -b feature/x
printf '{"base_branch":"trunk"}\n' > "$LVD/.supervisor/config.json"   # the lane's base, read through resolve-base-branch.sh
: "${LOOMWRIGHT_LANES_RESOLVE_BASE:=$HERE/resolve-base-branch.sh}"; export LOOMWRIGHT_LANES_RESOLVE_BASE
printf '# Automate Run: %s\n\n## Current\n- item: reqs/a.md | status: running\n\n## Progress\n' "$LVRUN" > "$LVRF"
printf '%s\n' '- 2026-12-11T19:23:24Z run created (lane L7 of p)' '- 2026-12-11T19:23:36Z picked reqs/a.md' \
  '- 2026-12-11T19:48:54Z launch-pad saved .supervisor/jobs/pending/x.md' \
  '- 2026-12-12T09:34:31Z scope re-gate released (serialized after L9)' \
  '- 2026-12-12T09:34:47Z auto_review suppressed — running the supervisor phase (fresh session)' >> "$LVRF"
lv_state() { # [<branch line>] — the clone's state.md as L7's stood mid-run: the phase session's id, INIT, no branch
  { printf '# Supervisor State\n\n## Session\n- session_id: %s\n' "${LVSID_STATE:-$LVPSID}"; [ -n "${1:-}" ] && printf -- '- branch: %s\n' "$1"
    printf -- '- phase: INIT\n- status: running\n\n## Decisions Log\n| # | Phase | Decision | Rationale |\n| 1 | INIT | guard_armed: ok | r |\n| 2 | EXECUTE | execute_checkpoint | r |\n'; } > "$LVD/.supervisor/state.md"; }
lv_state
# gh stand-in: `pr list --head <b> …` prints $LV_GH_JSON (a JSON list), every call logged; LV_GH_FAIL ⇒ exit 1
cat > "$T/lv/bin/gh" <<'EOF'
#!/usr/bin/env bash
echo "gh $*" >> "$LV_GH_LOG"
[ -n "${LV_GH_FAIL:-}" ] && exit 1
case "$1 $2" in "pr list") printf '%s\n' "${LV_GH_JSON:-[]}" ;; *) exit 1 ;; esac
EOF
chmod +x "$T/lv/bin/gh"; export LV_GH_LOG="$T/lv/gh.log"; : > "$LV_GH_LOG"
LVPR=https://github.com/o/r/pull/1173
export LV_GH_JSON='[{"url":"https://github.com/o/r/pull/1173","createdAt":"2026-12-12T12:52:39Z"},{"url":"https://github.com/o/r/pull/900","createdAt":"2026-11-01T00:00:00Z"}]'
# lv_spawn <arg>… — a stand-in process whose command line carries `automate-lanes.sh _lane-run <arg>… x` (the
# ps match both liveness helpers make); prints `<pid>\t<lstart>`. It is ONE process: the subshell execs a sleep
# renamed with `exec -a` (bash 3.2), so the pid lv_kill signals is the sleep itself. A `bash -c 'sleep …; :'`
# stand-in forks its sleep, a kill reaches only the bash, and the sleep outlives the suite under PID 1 (LV11).
# It runs inside `$(…)`, so it can set no suite variable: lv_kill, and the cleanup's `_lane-run $T` match, reap it.
. "$HERE/wait-lib.sh"
lv_cmd_up() { case "$(ps -ww -o command= -p "$1" 2>/dev/null)" in *"_lane-run "*) return 0 ;; esac; return 1; }   # the renamed sleep is running
lv_spawn() { local p; ( exec -a "automate-lanes.sh _lane-run $* x" sleep 120 ) </dev/null >/dev/null 2>&1 & p=$!
  wait_for_cmd 5 lv_cmd_up "$p"; printf '%s\t%s' "$p" "$(lv_st "$p")"; }
# lv_kill <pid>… — SIGTERM each stand-in, first recording it and every child it has (`<pid>\t<lstart>` lines) in
# $LVKILLED, so LV11 can check that nothing the part spawned outlives it. The start time keeps a reused pid
# from reading as a survivor, and from being signalled by lv_reap_left.
LVKILLED="$T/lv/killed"; : > "$LVKILLED"
lv_st() { ps -o lstart= -p "$1" 2>/dev/null | tr -s ' ' | sed 's/^ //; s/ $//'; }
lv_kill() { local p c; for p in "$@"; do for c in "$p" $(pgrep -P "$p" 2>/dev/null); do printf '%s\t%s\n' "$c" "$(lv_st "$c")" >> "$LVKILLED"; done
  kill -TERM "$p" 2>/dev/null; done; }
lv_left() { local p s; while IFS='	' read -r p s; do [ -n "$s" ] && [ "$(lv_st "$p")" = "$s" ] && printf '%s\n' "$p"; done < "$1"; }   # recorded pids still alive
lv_reaped() { [ -z "$(lv_left "$1")" ]; }
lv_reap_left() { local p; for p in $(lv_left "$1"); do kill -TERM "$p" 2>/dev/null; done; }   # a red LV11 leaks nothing
LVDRV="$(lv_spawn "$LVD")"; LVDPID="${LVDRV%%	*}"; LVDST="${LVDRV#*	}"
LVPHP="$(lv_spawn "$LVD" "$LVPH/stream.log")"; printf '%s\n' "$LVPHP" > "$LVPH/pid"; printf '%s\n' "$LVPSID" > "$LVPH/session"
LVNOW="$(jq -n '"2026-12-12T13:30:00Z" | fromdateiso8601')"
# lv [<script>] — the lane's status object through _lanes_lane_json, as lane-status builds it (launch state
# `launched`, the lane table's own session id = the DRIVER's), with the gh stand-in on the seam
lv() { ( export LOOMWRIGHT_GH_BIN="$T/lv/bin/gh"; . "${1:-$S}"; _lanes_lane_json L7 "$LVD" reqs/a.md "$LVRUN" "$LVDPID" "$LVDST" "$LVLSID" launched \
  2026-12-11T19:23:20Z - "$LVNOW" "" ) 2>/dev/null; }
LVGOT='"\(.state)|\(.live_phase)|\(.pr)|\(.pr_source)|\(.branch)|\(.timeline.current)|\(.timeline.label)|\(.timeline.steps[3].started_at)"'
out="$(lv)"
check "LV1 the L7 shape: a running lane mid-review with an open PR reads Heal, with that PR (live), its branch and phase" \
  "$(jq -r "$LVGOT" <<<"$out")" "running|supervisor|$LVPR|live|feature/x|heal|Heal|2026-12-12T12:52:39Z"
check "LV1b … the lookup is gh pr list on the clone's branch, every state (a merged or closed item PR still counts)" \
  "$(cat "$LV_GH_LOG")" "gh pr list --head feature/x --state all --json url,createdAt --limit 20"
check "LV1c … the found PR is cached beside the lane's stream log (branch, pick, PR, its time)" \
  "$(cut -f1,2,4,5 "$LVR/L7.live-pr")" "feature/x	2026-12-11T19:23:36Z	$LVPR	2026-12-12T12:52:39Z"
lv >/dev/null
check "LV2 a second read reuses the found PR: no second gh call" "$(wc -l < "$LV_GH_LOG" | tr -d ' ')" 1
# LV3–LV5: never a guess
rm -f "$LVR/L7.live-pr"; : > "$LV_GH_LOG"
check "LV3 a PR created before the pick (a previous attempt on the branch name) never counts: Build · INIT, no PR" \
  "$(LV_GH_JSON='[{"url":"https://github.com/o/r/pull/900","createdAt":"2026-11-01T00:00:00Z"}]' lv | jq -r "$LVGOT")" \
  "running|supervisor|null|null|feature/x|build|Build · INIT|null"
: > "$LV_GH_LOG"; lv >/dev/null
check "LV3b … a miss is re-asked only after the TTL (default 60 s): the found PR waits for it" "$(wc -l < "$LV_GH_LOG" | tr -d ' ')" 0
rm -f "$LVR/L7.live-pr"
check "LV4 gh failing reads as before (fail SAFE): Build · INIT, no PR, nothing cached as found" \
  "$(LV_GH_FAIL=1 lv | jq -r "$LVGOT"):$([ -e "$LVR/L7.live-pr" ] && echo cached || echo none)" \
  "running|supervisor|null|null|feature/x|build|Build · INIT|null:none"
check "LV4b … and the read after it asks again (TTL 0) and finds the PR" \
  "$(LOOMWRIGHT_LANES_LIVE_PR_TTL_S=0 lv | jq -r '"\(.pr)|\(.timeline.current)"')" "$LVPR|heal"
rm -f "$LVR/L7.live-pr"; git -C "$LVD" checkout -q trunk; : > "$LV_GH_LOG"
check "LV5 the clone on its base branch (resolve-base-branch.sh: config) names no item branch: no gh call, no PR, Build · INIT" \
  "$(lv | jq -r "$LVGOT"):$(wc -l < "$LV_GH_LOG" | tr -d ' ')" "running|supervisor|null|null|null|build|Build · INIT|null:0"
git -C "$LVD" checkout -q feature/x; mv "$LVD/.supervisor/config.json" "$LVD/.supervisor/config.json.lv"
check "LV5a … and an unresolvable base names none either (the item's branch cannot be told from it): fail SAFE" \
  "$(PATH="$T/lv/bin:$PATH" LV_GH_FAIL=1 lv | jq -r '"\(.branch)|\(.pr)"')" "null|null"
mv "$LVD/.supervisor/config.json.lv" "$LVD/.supervisor/config.json"; git -C "$LVD" checkout -q trunk; : > "$LV_GH_LOG"
lv_state feature/from-state
: > "$LV_GH_LOG"
check "LV5b … the state's own branch (its session the live phase's) is read first, and is the branch gh is asked about" \
  "$(lv | jq -r '.branch'):$(cut -d' ' -f5 "$LV_GH_LOG")" "feature/from-state:feature/from-state"
rm -f "$LVR/L7.live-pr"
LVSID_STATE=sess-someone-else lv_state feature/from-state
check "LV5c … another session's state names no branch (its phase shows only through the older running-state rule)" \
  "$(lv | jq -r '"\(.branch)|\(.timeline.phase)"')" "null|INIT"
lv_state; git -C "$LVD" checkout -q feature/x; rm -f "$LVR/L7.live-pr"
# LV6: the run file's PR wins and costs no gh call
cp "$LVRF" "$LVRF.lv"; sed -i.bak "s#^- item: reqs/a.md | status: running#- item: reqs/a.md | status: running | pr: https://github.com/o/r/pull/1 | branch: feature/rf#" "$LVRF"
: > "$LV_GH_LOG"
check "LV6 a PR in the run file is the PR (source run_file), its branch the run file's; no gh call" \
  "$(lv | jq -r '"\(.pr)|\(.pr_source)|\(.branch)"'):$(wc -l < "$LV_GH_LOG" | tr -d ' ')" "https://github.com/o/r/pull/1|run_file|feature/rf:0"
mv "$LVRF.lv" "$LVRF"; rm -f "$LVRF.bak"
# LV7: a drain phase session running reaches Drain
mkdir -p "$LVD/.supervisor/automate/$LVRUN.phase/drain"; LVDR="$LVD/.supervisor/automate/$LVRUN.phase/drain"
LVDRP="$(lv_spawn "$LVD" "$LVDR/stream.log")"; printf '%s\n' "$LVDRP" > "$LVDR/pid"
check "LV7 a live drain phase session reaches Drain" "$(lv | jq -r '"\(.live_phase)|\(.timeline.current)"')" "drain|drain"
lv_kill "${LVDRP%%	*}"
# LV8: no live phase session ⇒ the old reading, no gh call
lv_kill "${LVPHP%%	*}"; wait_for_pid_gone "${LVPHP%%	*}" 5; rm -f "$LVR/L7.live-pr"; : > "$LV_GH_LOG"
check "LV8 no live phase session (its wrapper gone) ⇒ today's reading: no live phase, no PR, no gh call" \
  "$(lv | jq -r '"\(.state)|\(.live_phase)|\(.pr)|\(.timeline.label)"'):$(wc -l < "$LV_GH_LOG" | tr -d ' ')" "running|null|null|Build · INIT:0"
LVPHP="$(lv_spawn "$LVD" "$LVPH/stream.log")"; printf '%s\n' "$LVPHP" > "$LVPH/pid"
check "LV8b a pid file whose recorded start does not match the process is not a live phase" \
  "$(printf '%s\tMon Jan  1 00:00:00 2001\n' "${LVPHP%%	*}" > "$LVPH/pid"; lv | jq -r '.live_phase')" null
printf '%s\n' "$LVPHP" > "$LVPH/pid"
# Mutation controls: each live source removed turns LV1 red.
rm -f "$LVR/L7.live-pr"
sed 's/(select((.pr | type) == "string" and (.pr | startswith("https:\/\/")))/(select(false)/' "$SB" > "$MUT/lanes-lv1.sh"
if ! cmp -s "$SB" "$MUT/lanes-lv1.sh" && bash -n "$MUT/lanes-lv1.sh"; then
  check "LV9 mutation (the live PR is no Heal evidence) turns LV1 red: Build · INIT with the PR in hand" \
    "$(lv "$MUT/lanes-lv1.sh" | jq -r '"\(.pr)|\(.timeline.current)|\(.timeline.label)"')" "$LVPR|build|Build · INIT"
else bad "LV9 mutation did not apply (the live PR emitter moved)"; fi
sed 's/\[ "\${1:-}" = running \] && lv="\$(_lanes_live_json/[ "${1:-}" = never ] \&\& lv="$(_lanes_live_json/' "$SB" > "$MUT/lanes-lv1.sh"
if ! cmp -s "$SB" "$MUT/lanes-lv1.sh" && bash -n "$MUT/lanes-lv1.sh"; then
  check "LV10 mutation (no live reading) turns LV1 red: the L7 reading — Build · INIT, no PR, no branch" \
    "$(lv "$MUT/lanes-lv1.sh" | jq -r "$LVGOT")" "running|null|null|null|null|build|Build · INIT|null"
else bad "LV10 mutation did not apply (the live-reading call moved)"; fi
rm -f "$MUT/lanes-lv1.sh"
lv_kill "${LVDPID}" "${LVPHP%%	*}"
# LV11: nothing the part spawned outlives it — every stand-in it killed, and every child one had, is gone
check "LV11 every stand-in the part killed, and every child one had, is gone (no sleep left under PID 1)" \
  "$(wait_for_cmd 5 lv_reaped "$LVKILLED" 2>/dev/null && echo gone || echo "alive: $(for p in $(lv_left "$LVKILLED"); do ps -o pid=,command= -p "$p"; done | tr -s ' \n' ' ')")" gone
lv_reap_left "$LVKILLED"
# LV11m mutation control: the two-process stand-in (`bash -c 'sleep …; :'`) turns LV11 red — killing its bash
# leaves the forked sleep alive. Spawned the way lv_spawn is (inside `$(…)`, so no zombie of this shell).
LVMP="$(bash -c 'sleep 30; :' automate-lanes.sh _lane-run "$T/lv/mut" x </dev/null >/dev/null 2>&1 & echo $!)"
lv_has_child() { [ -n "$(pgrep -P "$1" 2>/dev/null)" ]; }
wait_for_cmd 5 lv_has_child "$LVMP"
check "LV11m mutation (a stand-in that forks its sleep) turns LV11 red: its sleep outlives the kill" \
  "$(LVKILLED="$T/lv/killed-mut"; : > "$LVKILLED"; lv_kill "$LVMP"; wait_for_pid_gone "$LVMP" 5 2>/dev/null
     wait_for_cmd 2 lv_reaped "$LVKILLED" 2>/dev/null && echo gone || echo red)" red
lv_reap_left "$T/lv/killed-mut"
