declare -F tal_pgrep >/dev/null && [ -n "${T:-}" ] && [ -d "$T" ] || { echo "${BASH_SOURCE[0]##*/}: run via test-automate-lanes.sh, never standalone (its kills need the suite's \$T)" >&2; exit 2; }
# ---- HS: each lane gets its own host state dir (host mode) -------------------------------------------------------
# Run automate-2026-12-09-005520: the coordinator's LOOMWRIGHT_HOST_STATE_DIR reached all three lanes, so they read and
# wrote ONE state.md and guard/ dir, and the finalize-publish guard denied L2's push (automate_run_unrun) after reading
# L1's session. Here two lanes are launched under one parent host state dir. Each must get its own private
# `<parent>/lane-<lane run id>`, and a state write by one lane must not change what the other lane's guard reads. That
# read is checked through the resolver the guard itself uses (host-mode.sh's lw_gate_state_dir_existing / lw_state_md_read),
# in each lane's own launched env. The stub records that env through STUB_ENV_NAMES. One mutation control per launcher.
: "${MUT:=$T/mut}"; mkdir -p "$MUT"
cp "$HERE/host-mode.sh" "$MUT/host-mode.sh"   # the mutants run from $MUT; _lanes_host_state sources host-mode.sh beside them
: "${LOOMWRIGHT_LANES_RESOLVE_BASE:=$HERE/resolve-base-branch.sh}"; export LOOMWRIGHT_LANES_RESOLVE_BASE   # part 01 sets it; kept if already set
PARENTH=automate-2026-12-09-005520; RFH="$P/.supervisor/automate/$PARENTH.md"
printf '# Automate Run: %s\n\n## Progress\n' "$PARENTH" > "$RFH"
for n in 1 2; do run lane-create "$RFH" "$(tal_item "$n")" "$n" --parallel 2 >/dev/null; done
LH1="$T/work/primary-lanes/$PARENTH/L1"; LH2="$T/work/primary-lanes/$PARENTH/L2"
HSD="$T/host-state/session-341"; mkdir -p "$HSD"
HSOWN='/automate --parallel 2'; HSN="$T/hs.names"; printf 'LOOMWRIGHT_HOST_STATE_DIR\nLOOMWRIGHT_HOST_MODE\n' > "$HSN"
D1="$HSD/lane-$PARENTH-L1"; D2="$HSD/lane-$PARENTH-L2"
check "HS0 fixture: two lanes of a fresh parent run, a parent host state dir outside the repo, no lane dir yet" \
  "$([ -s "$LH1/.supervisor/lane.json" ] && [ -s "$LH2/.supervisor/lane.json" ] && [ -d "$HSD" ] && [ ! -e "$D1" ] && [ ! -e "$D2" ] && echo ok)" ok

# hs_env — the LOOMWRIGHT_HOST_STATE_DIR the last stub session saw (`unset` when none)
hs_env() { sed -n 's/^SETENV LOOMWRIGHT_HOST_STATE_DIR=//p' "$STUB_LOG" | tail -1; }
# hs_lane <lane dir> [<launcher>] [<parent dir>] [<mode>] — lane-launch under host mode <mode> (default 1); output and rc in HS_OUT / HS_RC
hs_lane() {
  HS_OUT="$(STUB_ENV_NAMES="$HSN" LOOMWRIGHT_HOST_MODE="${4:-1}" LOOMWRIGHT_HOST_STATE_DIR="${3:-$HSD}" LOOMWRIGHT_LANE_RECHECK_S=0 \
    bash "${2:-$S}" lane-launch "$1" --owner-command "$HSOWN" 2>&1)"; HS_RC=$?
  wait_gone "$1"
}
# hs_perm <dir> — the mode column of `ls -ld`
hs_perm() { ls -ld "$1" 2>/dev/null | cut -c1-10; }

# HS1-HS2: two lanes under ONE parent dir ⇒ two distinct private dirs, each in its own session's env only
hs_lane "$LH1"; e1="$(hs_env)"
check "HS1 L1 launched (exit 0) with its own host state dir" "$HS_RC:$e1" "0:$D1"
hs_lane "$LH2"; e2="$(hs_env)"
check "HS1b L2 launched (exit 0) with its own host state dir" "$HS_RC:$e2" "0:$D2"
check "HS1c the two lanes' dirs differ, and neither is the parent's" \
  "$([ "$e1" != "$e2" ] && [ "$e1" != "$HSD" ] && [ "$e2" != "$HSD" ] && echo ok)" ok
check "HS2 both dirs created private (drwx------, owned by this user, not a symlink)" \
  "$(hs_perm "$D1"):$(hs_perm "$D2"):$([ -O "$D1" ] && [ ! -L "$D1" ] && [ -O "$D2" ] && [ ! -L "$D2" ] && echo own)" "drwx------:drwx------:own"
check "HS2b nothing of the lanes' host state is inside either lane clone" \
  "$(find "$LH1" "$LH2" -name "lane-$PARENTH-*" 2>/dev/null | wc -l | tr -d ' ')" 0

# HS3: one lane's state write never reaches what the OTHER lane's publish guard reads. L2 seeds its own run (repo state.md
# + its gate copy, as Context-Keeper + build-state.sh do); then L1 writes its state.md and a guard marker in ITS dir.
# L2's reads, resolved in L2's launched env exactly as guard-finalize-publish.sh resolves them, still see only L2.
hs_state() { printf '# Supervisor State\n\n## Session\n- session_id: %s\n- branch: %s\n- status: running\n' "$2" "$3" > "$1"; }
mkdir -p "$LH2/.supervisor" "$D2/guard"
hs_state "$LH2/.supervisor/state.md" sess-L2 feature/l2; hs_state "$D2/state.md" sess-L2 feature/l2
printf '{}\n' > "$D2/guard/sess-L2.json"
mkdir -p "$D1/guard"; hs_state "$D1/state.md" f4b7d0cb feature/ready-means-every-check-green
printf '{}\n' > "$D1/guard/f4b7d0cb.json"
# hs_read <lane dir> <state dir> — `<gate dir>|<state.md read>|<its session_id>|<guard markers>` as that lane's guard resolves them
hs_read() {
  LOOMWRIGHT_HOST_MODE=1 LOOMWRIGHT_HOST_STATE_DIR="$2" bash -c '. "$1/host-mode.sh"; g="$(lw_gate_state_dir_existing "$2")"; m="$(lw_state_md_read "$2")"
    printf "%s|%s|%s|%s" "$g" "$m" "$(sed -n "s/^- session_id: //p" "$m" 2>/dev/null | head -1)" "$(cd "$g/guard" 2>/dev/null && ls | tr "\n" " ")"' _ "$HERE" "$1"
}
check "HS3 after L1's write, L2's guard reads L2's own gate dir, state.md, session and marker" \
  "$(hs_read "$LH2" "$e2")" "$D2|$D2/state.md|sess-L2|sess-L2.json "
check "HS3b … and L1's guard reads L1's" "$(hs_read "$LH1" "$e1")" "$D1|$D1/state.md|f4b7d0cb|f4b7d0cb.json "
check "HS3c control: the shared parent dir (the bug) hands L2's guard L1's session" \
  "$(hs_state "$HSD/state.md" f4b7d0cb feature/ready-means-every-check-green; rm -f "$LH2/.supervisor/state.md"; hs_read "$LH2" "$HSD" | cut -d'|' -f3)" f4b7d0cb
hs_state "$LH2/.supervisor/state.md" sess-L2 feature/l2; rm -f "$HSD/state.md"

# HS4: lane-status reads a live lane's Supervisor state from its own dir (_lanes_state_sup), the lw_state_md_read rule
hs_sup() { LOOMWRIGHT_HOST_MODE=1 LOOMWRIGHT_HOST_STATE_DIR="$2" bash -c '. "$1"; _lanes_state_sup "$2"' _ "$S" "$1"; }
check "HS4 lane-status: L2's state is read from its host dir (gate copy's session = the repo seed's)" "$(hs_sup "$LH2" "$HSD")" "$D2"
mkdir -p "$LH1/.supervisor"; hs_state "$LH1/.supervisor/state.md" sess-newer feature/l1
check "HS4b … the repo .supervisor when the gate copy is another run's (session differs)" "$(hs_sup "$LH1" "$HSD")" "$LH1/.supervisor"
rm -f "$LH1/.supervisor/state.md"
check "HS4c … the repo .supervisor with host mode off" "$(LOOMWRIGHT_HOST_STATE_DIR="$HSD" bash -c '. "$1"; _lanes_state_sup "$2"' _ "$S" "$LH2")" "$LH2/.supervisor"

# HS5: relaunch / --continue keep the lane's own dir, never nested
hs_lane "$LH1"; check "HS5 relaunch of L1: the same dir" "$HS_RC:$(hs_env)" "0:$D1"
HS_OUT="$(STUB_ENV_NAMES="$HSN" LOOMWRIGHT_HOST_MODE=1 LOOMWRIGHT_HOST_STATE_DIR="$HSD" LOOMWRIGHT_LANE_RECHECK_S=0 \
  bash "$S" lane-launch "$LH1" --continue --owner-command "$HSOWN" 2>&1)"; HS_RC=$?; wait_gone "$LH1"
check "HS5b --continue of L1: the same dir" "$HS_RC:$(hs_env)" "0:$D1"
check "HS5c no nested lane dir" "$(find "$HSD" -mindepth 2 -type d -name 'lane-*' | wc -l | tr -d ' ')" 0

# HS6: phase sessions on a lane checkout — from the coordinator's env, and from the lane's own (already its dir)
RFH1="$LH1/.supervisor/automate/$PARENTH-L1.md"; mkdir -p "$(dirname "$RFH1")"
printf '# Automate Run: %s-L1 — reqs/a.md\n\n## Progress\n' "$PARENTH" > "$RFH1"
hs_phase() {
  HS_OUT="$(STUB_ENV_NAMES="$HSN" LOOMWRIGHT_HOST_MODE=1 LOOMWRIGHT_HOST_STATE_DIR="$1" bash "${2:-$S}" phase-launch "$RFH1" supervisor \
    --owner-command '/automate --resume' --coordinator-session sess-coord -- '/loomwright:supervisor --continue' 2>&1)"; HS_RC=$?
  wait_gone "$LH1"
}
hs_phase "$HSD"; check "HS6 phase-launch on L1 from the coordinator's env: L1's dir" "$HS_RC:$(hs_env)" "0:$D1"
hs_phase "$D1"; check "HS6b phase-launch on L1 from L1's own env: the same dir, not nested" "$HS_RC:$(hs_env)" "0:$D1"
hs_phase "$D1/"; check "HS6c … a trailing slash on the lane's own dir reads the same" "$HS_RC:$(hs_env)" "0:$D1"

# HS7: fail CLOSED — refused, no process, never the shared dir
# These legs are a lane's FIRST launch, the only one that reads the parent dir: a lane already launched reuses its
# recorded dir from any coordinator session (part 12). Their records are cleared so L1 and L2 launch as new again.
rm -f "$P/.supervisor/automate/$PARENTH.L1.host-state" "$P/.supervisor/automate/$PARENTH.L2.host-state"
n0="$(claude_calls)"
hs_lane "$LH2" "$S" "$T/host-state/missing"
has "HS7 parent dir missing: refused naming the reason" "$HS_OUT" "lane-launch: refused — L2 — host_state_dir_unavailable: LOOMWRIGHT_HOST_STATE_DIR unusable"
check "HS7b … exit 1, no session started" "$HS_RC:$(( $(claude_calls) - n0 ))" "1:0"
hs_lane "$LH2" "$S" "$LH2/.supervisor"
check "HS7c parent dir inside the lane clone: refused, no session, nothing created in the clone" \
  "$HS_RC:$(( $(claude_calls) - n0 )):$(printf '%s' "$HS_OUT" | grep -c host_state_dir_unavailable | tr -d ' '):$(find "$LH2/.supervisor" -name "lane-$PARENTH-*" | wc -l | tr -d ' ')" "1:0:1:0"
# an env already NAMED for the lane but inside the lane clone: refused before anything is created (review of #1131)
hs_lane "$LH2" "$S" "$LH2/.supervisor/lane-$PARENTH-L2"
check "HS7c2 an already-named dir inside the lane clone: refused, no session, nothing created in the clone" \
  "$HS_RC:$(( $(claude_calls) - n0 )):$(printf '%s' "$HS_OUT" | grep -c host_state_dir_unavailable | tr -d ' '):$(find "$LH2/.supervisor" -name "lane-$PARENTH-*" | wc -l | tr -d ' ')" "1:0:1:0"
# a fresh lane whose dir is pre-planted: a symlink elsewhere, then a group-writable dir
PARENTJ=automate-2026-12-09-010000; RFJ="$P/.supervisor/automate/$PARENTJ.md"
printf '# Automate Run: %s\n\n## Progress\n' "$PARENTJ" > "$RFJ"
run lane-create "$RFJ" "$(tal_item 1)" 1 --parallel 2 >/dev/null; LJ1="$T/work/primary-lanes/$PARENTJ/L1"; DJ="$HSD/lane-$PARENTJ-L1"
mkdir -p "$T/elsewhere"; ln -s "$T/elsewhere" "$DJ"
hs_lane "$LJ1"
check "HS7d a pre-planted symlink: refused, no session, nothing written through it" \
  "$HS_RC:$(( $(claude_calls) - n0 )):$(printf '%s' "$HS_OUT" | grep -c 'cannot create a private lane host state dir' | tr -d ' '):$(ls -A "$T/elsewhere" | wc -l | tr -d ' ')" "1:0:1:0"
rm -f "$DJ"; mkdir "$DJ"; chmod 0775 "$DJ"
hs_lane "$LJ1"
check "HS7e a group-writable pre-existing dir: refused, no session" "$HS_RC:$(( $(claude_calls) - n0 ))" "1:0"
chmod 0700 "$DJ"
PHO="$(STUB_ENV_NAMES="$HSN" LOOMWRIGHT_HOST_MODE=1 LOOMWRIGHT_HOST_STATE_DIR="$T/host-state/missing" bash "$S" phase-launch "$RFH1" supervisor \
  --owner-command '/automate --resume' --coordinator-session sess-coord -- '/loomwright:supervisor --continue' 2>&1)"; PHR=$?
check "HS7f phase-launch on a lane with an unusable parent: refused, no session" \
  "$PHR:$(( $(claude_calls) - n0 )):$(printf '%s' "$PHO" | grep -c 'phase-launch: refused — supervisor — host_state_dir_unavailable' | tr -d ' ')" "1:0:1"

# HS8: host mode off ⇒ unchanged: the variable passes through as before and no lane dir is made
rm -rf "$DJ"
hs_lane "$LJ1" "$S" "$HSD" 0
check "HS8 host mode off: launched, the inherited value unchanged, no lane dir created" "$HS_RC:$(hs_env):$([ -e "$DJ" ] && echo made || echo none)" "0:$HSD:none"

# Mutation controls: the env word dropped from one launcher ⇒ that launcher's session sees the SHARED parent dir
L_LANE='  [ -n "$hs" ] && envu+=("LOOMWRIGHT_HOST_STATE_DIR=$hs")'
check "HS9 the bundle carries the env word once per launcher (lane + phase)" "$(grep -cxF -- "$L_LANE" "$SB" | tr -d ' ')" 2
awk -v l="$L_LANE" '$0 == l && !d { d = 1; next } { print }' "$SB" > "$MUT/hs-lane.sh"
awk -v l="$L_LANE" '$0 == l { c++; if (c == 2) next } { print }' "$SB" > "$MUT/hs-phase.sh"
if [ -s "$MUT/hs-lane.sh" ] && ! cmp -s "$SB" "$MUT/hs-lane.sh" && bash -n "$MUT/hs-lane.sh"; then
  hs_lane "$LH2" "$MUT/hs-lane.sh"
  check "HS9b mutant (lane-launch word dropped) ⇒ L2 sees the shared parent dir — HS1b would be red" "$HS_RC:$(hs_env)" "0:$HSD"
else bad "HS9b lane mutant not built"; fi
if [ -s "$MUT/hs-phase.sh" ] && ! cmp -s "$SB" "$MUT/hs-phase.sh" && bash -n "$MUT/hs-phase.sh"; then
  hs_phase "$HSD" "$MUT/hs-phase.sh"
  check "HS9c mutant (phase-launch word dropped) ⇒ the phase sees the shared parent dir — HS6 would be red" "$HS_RC:$(hs_env)" "0:$HSD"
else bad "HS9c phase mutant not built"; fi
