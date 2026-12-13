# test-automate-next-step.d/21-held-lane-requirement-drift.sh — part of test-automate-next-step.sh (TNS_PARTS /
# TNS_GROUPS / its `pg_want 21-held-lane-requirement-drift` line): the driver's half of the held-lane requirement-drift
# check. At a lane's Launch Pad save the driver records `requirement version <v12> planned from <item>` right after
# the pinned `launch-pad saved` line; at every entry into RUN a lane building on that brief compares its requirement
# FIRST (before the driver line and the config suppress) through automate-lanes.sh lane-req-drift: `same` / an
# `accepted` pair runs, `drift` and `unreadable` start nothing and park `scope_hold` with the shared
# `scope_hold — requirement drift <old>..<new> (<item>); …` / `scope_hold — requirement unreadable — <why>; …` line.
# Every leg runs the REAL reader (the suite's NEXT_STEP_LANES_CMD stub unset) on a real lane: lane.json, the
# primary's lane table, the requirement in the lane and in the primary (branch mode off) or on a scratch bare
# origin's metadata branch (branch mode on, LOOMWRIGHT_LANES_SETUP_MEMORY a mode stub; never the network).
# Sourced by the runner; run directly it re-enters the runner for this part alone.
if [ "${BASH_SOURCE[0]}" = "$0" ]; then
  exec "${BASH:-bash}" "$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)/test-automate-next-step.sh" --part 21-held-lane-requirement-drift
fi
# Legs:
#   RD1  AC 1   save (N = 1) ⇒ the version line right after the saved line, equal to lane-req-version; RUN runs
#   RD2  AC 7   requirement changed in the primary, released ⇒ a bare call and a --start run entry each park
#               scope_hold with the drift line and write nothing else (no driver line, no suppress, no backup)
#   RD3  AC 8   the owner's Continue anyway recorded for that exact pair ⇒ RUN runs
#   RD4  AC 8   a further change after the accepted pair ⇒ parks again with the new pair
#   RD5  AC 9   branch mode on, the metadata branch unfetchable ⇒ parks `scope_hold — requirement unreadable`
#   RD6         branch mode on, the metadata branch carries the same requirement ⇒ RUN runs (the real fetch)
#   RD7         no lane.json, or an --inline-phases lane pass with no checkpoint ⇒ the reader is never called
#   RD8  AC 7   a checkpointed run resumed by a --resume re-pick: the save's version carried into the new segment
#   RD9  AC 9/10 the lane's copy unreadable at the save ⇒ no version line, RUN parks `drift unrecorded..<new>`; a
#               lane.json the reader refuses ⇒ RUN parks `requirement unreadable` (fail CLOSED, never `same`)
#   RD10 AC 4   a checkpointed run's re-pick parked on drift, then the owner's Revise ⇒ the checkpoint is dropped: a
#               NEW Launch Pad phase (never the same drift question again), whose save records the current version
#   RD11 AC 8   a checkpointed run's re-pick parked on drift, the owner's Continue anyway, a second checkpoint and
#               re-pick ⇒ the carried line keeps the accepted pair and RUN resumes the run without asking again
#   RD12        run automate-2026-12-09-005520, lane L10: a --resume re-pick after a released scope hold whose saved
#               brief still checks against a moved main ⇒ the Supervisor phase on that brief, never a second Launch Pad
#   RD13        the brief no longer checks (a file it modifies deleted, one it creates added) ⇒ the AUT-BRIEF ask;
#               Start Supervisor on the saved brief ⇒ the Supervisor phase on it
#   RD14        Re-plan with Launch Pad ⇒ the Launch Pad phase; an unoffered label refused; --non-interactive re-plans
#   RD15        the save hold released, RUN's drift hold answered Continue anyway, then a --resume re-pick ⇒ brief-resume
#               carries the version with the accepted pair; the Supervisor phase, no second AUT-DRIFT
#   RD-M        the brief's Pin mutations (`21-…` rows): each one-line edit turns its leg red
echo "-- RD. held-lane requirement drift: the save's version line and the RUN check"
RD_PAR=automate-2026-12-10-000000
RD_BRIEF=.supervisor/jobs/pending/h.md
RD_TAIL="; held before the Supervisor phase for the coordinator's drift question (lane-scope-check)"
# rd_lane <parallel> <mode: off|on> — a real lane L1 of $RD_PAR: the run-config-suppress-restore run file renamed to
# the lane's run id, lane.json, the primary's lane table, the item in the lane and in the primary (identical), a mode
# stub. Sets RD_ITEM RD_PRIM RD_SEAMS; CASE_RF / CASE_RUN name the lane's run file
rd_lane() {
  local ad
  new_scratch "$FIX/run-config-suppress-restore" || { LEG_MSG="scratch"; return 1; }
  f_claude 1; ad="$CASE_ROOT/.supervisor/automate"
  RD_ITEM="$(sed -n 's/^- item: \([^ ]*\) .*/\1/p' "$CASE_RF" | head -n 1)"
  # the title's run-id token is the lane's run id (a lane clone's resume-glob lists only its own run, by that token)
  sed "1s/^# Automate Run: .*/# Automate Run: $RD_PAR-L1 — lane L1/" "$CASE_RF" > "$ad/$RD_PAR-L1.md" && rm -f "$CASE_RF" || { LEG_MSG="rename"; return 1; }
  CASE_RUN="$RD_PAR-L1"; CASE_RF="$ad/$CASE_RUN.md"
  RD_PRIM="$CASE_DIR/primary"; mkdir -p "$RD_PRIM/.supervisor/automate" "$RD_PRIM/$(dirname "$RD_ITEM")" "$CASE_ROOT/$(dirname "$RD_ITEM")"
  printf '# 39b run lock\n\n## Status: open\n\n## Goal\nThe run lock and the guard arm.\n' > "$CASE_ROOT/$RD_ITEM"
  cp "$CASE_ROOT/$RD_ITEM" "$RD_PRIM/$RD_ITEM"
  { printf '#lane\tpath\titem\trun_id\tpid\tpid_start\tsession_id\tstate\tlast_launch_utc\tblocked_reason\n'
    printf 'L1\t%s\t%s\t%s\t-\t-\t-\trunning\t-\t-\n' "$CASE_ROOT" "$RD_ITEM" "$CASE_RUN"; } > "$RD_PRIM/.supervisor/automate/$RD_PAR.lanes"
  jq -n --arg r "$CASE_RUN" --arg pa "$RD_PAR" --arg pr "$RD_PRIM" --argjson n "$1" \
    '{schema_version: 1, lane: "L1", run_id: $r, parent_run_id: $pa, primary: $pr, parallel: $n}' > "$CASE_ROOT/.supervisor/lane.json"
  if [ "$2" = on ]; then printf '#!/usr/bin/env bash\necho "on loomwright-meta"\n' > "$CASE_BIN/sm"
  else printf '#!/usr/bin/env bash\necho off\n' > "$CASE_BIN/sm"; fi
  chmod +x "$CASE_BIN/sm"
  RD_SEAMS="$CASE_DIR/seams.rd"; printf '%s\n' NEXT_STEP_LANES_CMD= "LOOMWRIGHT_LANES_SETUP_MEMORY=$CASE_BIN/sm" > "$RD_SEAMS"
}
rd_call() { # <driver> <args…> — one fresh-phase driver call with the real reader; sets NC_OUT NC_RC NC_ERR
  local drv="$1"; shift
  NC_OUT="$(NS_FRESH=1 NS_REAL_LOCK=1 in_case "$drv" "$RD_SEAMS" bash "$drv" "$CASE_RF" "$@" 2>"$CASE_DIR/nc.err")"; NC_RC=$?
  NC_ERR="$(cat "$CASE_DIR/nc.err")"
}
rd_reader() { # <subcommand> — the real reader on the lane, under the case's mode stub
  in_case "$DRIVER" "$RD_SEAMS" bash "$HERE/automate-lanes.sh" "$1" "$CASE_ROOT" 2>/dev/null
}
rd_save() { # <driver> — --start run (the Launch Pad spawn), then a saved Launch Pad report naming $RD_BRIEF
  local ad="$CASE_ROOT/.supervisor/automate"
  rd_call "$1" --start run --session-id coord-1
  [ "$NC_RC" = 0 ] && f_spawn_ok "$NC_OUT" plan launch-pad || { LEG_MSG="--start run ⇒ exit $NC_RC '${NC_OUT:0:160}' ${NC_ERR:0:160}"; return 1; }
  mkdir -p "$CASE_ROOT/.supervisor/jobs/pending" && printf '# Brief\n' > "$CASE_ROOT/$RD_BRIEF"
  printf 'LAUNCH_PAD_RESULT:\n  schema_version: 1\n  status: saved\n  saved_brief_path: %s\n  summary: PASS\n' "$RD_BRIEF" > "$ad/$CASE_RUN.launch-pad-result.md"
  rd_call "$1" --result "$(jq -cn --arg f "$ad/$CASE_RUN.launch-pad-result.md" '{launch_pad_result_file: $f, session_id: "lp-sess-1"}')"
}
rd_release() { # <line> — what lane-scope-decide writes on a release: ## Status: running, pause_reason null, <line>
  awk '!d && /^## Status: / { print "## Status: running"; d = 1; next } { print }' "$CASE_RF" > "$CASE_RF.t" \
    && sed 's/^- pause_reason: scope_hold$/- pause_reason: null/' "$CASE_RF.t" > "$CASE_RF" && rm -f "$CASE_RF.t" \
    && printf -- '- 2026-12-10T10:00:00Z %s\n' "$1" >> "$CASE_RF"
}
# rd_ver <file> — the version, computed here: the fixture's requirement has one `## Status:` line, no close-out block,
# no fence and no trailing blank line, so its normalized text is the file without that line (drift.sh's rule)
rd_ver() { grep -v '^## Status:' "$1" | git hash-object --stdin | cut -c1-12; }
rd_progress_n() { sed -n '/^## Progress/,$p' "$CASE_RF" | grep -c '^- '; }
rd_sup_ok() { # the Supervisor phase spawn on $RD_BRIEF, RUN's suppress line written
  [ "$NC_RC" = 0 ] && f_spawn_ok "$NC_OUT" run supervisor \
    && printf '%s' "$NC_OUT" | jq -e --arg b "/loomwright:supervisor job: $RD_BRIEF" '.invocation == $b' >/dev/null 2>&1 \
    && grep -q 'auto_review suppressed' "$CASE_RF"
}
rd_parked() { # <the scope_hold line's text after "scope_hold — "> <progress lines before> — the RUN drift park, nothing else written
  [ "$NC_RC" = 0 ] && printf '%s' "$NC_OUT" | jq -e '.do == "park" and .step == "run" and .pause_reason == "scope_hold"' >/dev/null 2>&1 \
    && grep -qx '## Status: paused' "$CASE_RF" && grep -qx -- '- pause_reason: scope_hold' "$CASE_RF" \
    && [ "$(sed -n '/^## Progress/,$p' "$CASE_RF" | grep '^- ' | tail -n 1 | sed 's/^- [^ ]* //')" = "scope_hold — $1" ] \
    && [ "$(rd_progress_n)" = "$(( $2 + 1 ))" ] \
    && ! grep -q 'auto_review suppressed' "$CASE_RF" && [ ! -e "$CASE_ROOT/.supervisor/config.json" ] \
    && [ ! -e "$CASE_ROOT/.supervisor/automate/$CASE_RUN.config-backup.json" ]
}
rd_dump() { printf "exit %s '%s' %s | %s" "$NC_RC" "${NC_OUT:0:200}" "${NC_ERR:0:200}" "$(sed -n '/^## Progress/,$p' "$CASE_RF" | tail -n 4 | tr '\n' '|')"; }

# RD1 — AC 1: N = 1 (no scope hold) ⇒ the save writes the version line right after the pinned saved line, the version
# the real lane-req-version prints; RUN reads `same` and runs the Supervisor phase
leg_rd1() {
  local drv="$1" v l1 l2
  rd_lane 1 off || return 1
  v="$(rd_reader lane-req-version)"
  [[ "$v" =~ ^[0-9a-f]{12}$ ]] && [ "$v" = "$(rd_ver "$CASE_ROOT/$RD_ITEM")" ] \
    || { LEG_MSG="lane-req-version printed '$v', want $(rd_ver "$CASE_ROOT/$RD_ITEM")"; return 1; }
  rd_save "$drv" || return 1
  l1="$(grep -n -- " launch-pad saved $RD_BRIEF\$" "$CASE_RF" | head -n 1 | cut -d: -f1)"
  l2="$(grep -n -- " requirement version $v planned from ${RD_ITEM#./}\$" "$CASE_RF" | head -n 1 | cut -d: -f1)"
  [ -n "$l1" ] && [ -n "$l2" ] && [ "$l2" = "$((l1 + 1))" ] && [ "$(grep -c ' requirement version ' "$CASE_RF")" = 1 ] \
    || { LEG_MSG="saved line $l1, version line ${l2:-none} (want $v, directly after): $(rd_dump)"; return 1; }
  rd_sup_ok && ! grep -q 'scope_hold' "$CASE_RF" || { LEG_MSG="RUN on an unchanged requirement: $(rd_dump)"; return 1; }
  return 0
}
# rd_drift_park <driver> — N = 2: saved, held, then the primary's requirement changes and the hold is released; the
# bare call parks on the drift. Sets RD_V0 (recorded) RD_V1 (changed)
rd_drift_park() {
  local drv="$1" n
  rd_lane 2 off || return 1
  rd_save "$drv" || return 1
  [ "$NC_RC" = 0 ] && printf '%s' "$NC_OUT" | jq -e '.do == "park" and .pause_reason == "scope_hold"' >/dev/null 2>&1 \
    && in_order "$CASE_RF" "launch-pad saved $RD_BRIEF" ' requirement version ' "scope_hold — $RD_BRIEF saved" \
    || { LEG_MSG="the save's scope_hold park: $(rd_dump)"; return 1; }
  RD_V0="$(sed -n 's/^- [^ ]* requirement version \([0-9a-f]*\) planned from .*/\1/p' "$CASE_RF" | tail -n 1)"
  printf 'Also: the guard arm names the holder.\n' >> "$RD_PRIM/$RD_ITEM"
  RD_V1="$(rd_ver "$RD_PRIM/$RD_ITEM")"
  [[ "$RD_V0" =~ ^[0-9a-f]{12}$ ]] && [[ "$RD_V1" =~ ^[0-9a-f]{12}$ ]] && [ "$RD_V0" != "$RD_V1" ] \
    || { LEG_MSG="versions recorded '$RD_V0' changed '$RD_V1'"; return 1; }
  rd_release "scope re-gate released (continue)"; n="$(rd_progress_n)"
  rd_call "$drv" --session-id coord-1
  rd_parked "requirement drift $RD_V0..$RD_V1 (${RD_ITEM#./})$RD_TAIL" "$n" \
    || { LEG_MSG="released bare call on a changed requirement: $(rd_dump)"; return 1; }
}
# RD2 — AC 7: the bare call (an answer / stall resume, lane-launch --continue) and a --start run entry
# (lane-launch --resume-run's driver) each park on the drift and write nothing else
leg_rd2() {
  local drv="$1" n
  rd_drift_park "$drv" || return 1
  [ "$(rd_reader lane-req-drift)" = "drift $RD_V0..$RD_V1" ] || { LEG_MSG="the reader disagrees: $(rd_reader lane-req-drift)"; return 1; }
  rd_call "$drv" --start run --session-id coord-1
  [ "$NC_RC" = 2 ] && case "$NC_ERR" in *scope_hold*) true ;; *) false ;; esac || { LEG_MSG="held --start run ⇒ $(rd_dump)"; return 1; }
  rd_release "scope re-gate released (continue)"; n="$(rd_progress_n)"
  rd_call "$drv" --start run --session-id coord-1
  rd_parked "requirement drift $RD_V0..$RD_V1 (${RD_ITEM#./})$RD_TAIL" "$n" || { LEG_MSG="released --start run: $(rd_dump)"; return 1; }
  return 0
}
# RD3 — AC 8: the owner's Continue anyway for this exact pair (lane-scope-decide's release line) ⇒ RUN runs
leg_rd3() {
  local drv="$1"
  rd_drift_park "$drv" || return 1
  rd_release "scope re-gate released (continue — superseded requirement $RD_V0..$RD_V1)"
  rd_call "$drv" --session-id coord-1
  rd_sup_ok || { LEG_MSG="accepted pair ⇒ $(rd_dump)"; return 1; }
  return 0
}
# RD4 — AC 8: a further change after the accepted pair is new drift: parks again, naming the new pair
leg_rd4() {
  local drv="$1" v2 n
  rd_drift_park "$drv" || return 1
  printf 'And the sweep.\n' >> "$RD_PRIM/$RD_ITEM"
  v2="$(rd_ver "$RD_PRIM/$RD_ITEM")"
  [[ "$v2" =~ ^[0-9a-f]{12}$ ]] && [ "$v2" != "$RD_V1" ] || { LEG_MSG="second change version '$v2'"; return 1; }
  rd_release "scope re-gate released (continue — superseded requirement $RD_V0..$RD_V1)"; n="$(rd_progress_n)"
  rd_call "$drv" --session-id coord-1
  rd_parked "requirement drift $RD_V0..$v2 (${RD_ITEM#./})$RD_TAIL" "$n" || { LEG_MSG="a newer change after the accepted pair: $(rd_dump)"; return 1; }
  return 0
}
# RD5 — AC 9 (the owner's save direction): branch mode on, origin has no metadata branch to fetch (no origin at all)
# ⇒ RUN starts nothing and parks `scope_hold — requirement unreadable — …`
leg_rd5() {
  local drv="$1" n
  rd_lane 2 on || return 1
  rd_save "$drv" || return 1
  [ "$NC_RC" = 0 ] && printf '%s' "$NC_OUT" | jq -e '.pause_reason == "scope_hold"' >/dev/null 2>&1 || { LEG_MSG="the save's park: $(rd_dump)"; return 1; }
  rd_release "scope re-gate released (continue)"; n="$(rd_progress_n)"
  rd_call "$drv" --session-id coord-1
  rd_parked "requirement unreadable — requirement ${RD_ITEM#./}: origin/loomwright-meta cannot be fetched$RD_TAIL" "$n" \
    || { LEG_MSG="unfetchable metadata branch: $(rd_dump)"; return 1; }
  return 0
}
# RD6 — branch mode on with a real fetch: a scratch bare origin whose loomwright-meta carries the same requirement
leg_rd6() {
  local drv="$1" o
  rd_lane 2 on || return 1
  o="$CASE_DIR/origin.git"
  ( export HOME="$CASE_HOME" && eval "export $GIT_ENV" && git init -q --bare "$o" && git init -q "$CASE_DIR/meta" && cd "$CASE_DIR/meta" \
      && mkdir -p "$(dirname "$RD_ITEM")" && cp "$CASE_ROOT/$RD_ITEM" "$RD_ITEM" && git add -A && git commit -qm meta \
      && git push -q "$o" HEAD:refs/heads/loomwright-meta && git -C "$CASE_ROOT" remote add origin "$o" ) >/dev/null 2>&1 \
    || { LEG_MSG="origin setup"; return 1; }
  rd_save "$drv" || return 1
  rd_release "scope re-gate released (continue)"
  rd_call "$drv" --session-id coord-1
  rd_sup_ok && git -C "$CASE_ROOT" rev-parse -q --verify refs/loomwright/req-drift/loomwright-meta >/dev/null \
    || { LEG_MSG="the same requirement on the metadata branch: $(rd_dump)"; return 1; }
  return 0
}
# RD7 — the reader is never called outside a lane, nor by an --inline-phases lane pass with no checkpoint (it plans
# inside RUN from the current text). NEXT_STEP_LANES_CMD is a recorder: any call shows in rec.log
leg_rd7() {
  local drv="$1"
  rd_lane 1 off || return 1
  rm -f "$CASE_ROOT/.supervisor/lane.json"
  printf '%s\n' "NEXT_STEP_LANES_CMD=$CASE_BIN/rec lanes" > "$RD_SEAMS"
  rd_save "$drv" || return 1
  rd_sup_ok && ! grep -q ' requirement version ' "$CASE_RF" && ! grep -q '^lanes ' "$CASE_DIR/rec.log" \
    || { LEG_MSG="no lane.json: $(rd_dump) rec: $(tr '\n' '|' < "$CASE_DIR/rec.log")"; return 1; }
  rd_lane 1 off || return 1
  printf '%s\n' "NEXT_STEP_LANES_CMD=$CASE_BIN/rec lanes" > "$RD_SEAMS"
  rd_call "$drv" --inline-phases --start run --session-id coord-1
  [ "$NC_RC" = 0 ] && printf '%s' "$NC_OUT" | jq -e '.do == "spawn" and .step == "run" and (.invocation | startswith("/autonomous --single-iteration"))' >/dev/null 2>&1 \
    && ! grep -q '^lanes ' "$CASE_DIR/rec.log" || { LEG_MSG="--inline-phases lane, no checkpoint: $(rd_dump) rec: $(tr '\n' '|' < "$CASE_DIR/rec.log")"; return 1; }
  return 0
}
# RD8 — AC 7, a checkpointed Supervisor run resuming: N = 1, the save, the Supervisor phase checkpoints (its brief in
# in-progress/), and `--resume` re-picks the item (a new `picked` segment). The re-pick carries the checkpointed save's
# version into the new segment, so an unchanged requirement resumes the run (`--continue task:`); a requirement that
# changed meanwhile parks on the drift against that carried version
rd_cp() { # <driver> <change 1|0> — the checkpoint, then the --resume re-pick (NC_* = the resume's answer)
  local drv="$1" tid=h
  rd_lane 1 off || return 1
  rd_save "$drv" || return 1
  rd_sup_ok || { LEG_MSG="the first RUN: $(rd_dump)"; return 1; }
  mkdir -p "$CASE_ROOT/.supervisor/jobs/in-progress" && mv "$CASE_ROOT/$RD_BRIEF" "$CASE_ROOT/.supervisor/jobs/in-progress/$tid.md"
  rd_call "$drv" --result "$(jq -cn --arg t "$tid" '{status_reason: "checkpoint", no_pr_why: ("Supervisor checkpointed at Phase 3 EXECUTE; resume with /supervisor --continue task: " + $t), session_id: "sup-1"}')"
  [ "$NC_RC" = 0 ] && printf '%s' "$NC_OUT" | jq -e '.do == "done" and .status == "stopped"' >/dev/null 2>&1 || { LEG_MSG="the checkpoint report: $(rd_dump)"; return 1; }
  [ "$2" = 0 ] || printf 'Also: the guard arm names the holder.\n' >> "$RD_PRIM/$RD_ITEM"
  printf '0\tpr list *\t[]\n' >> "$CASE_GH"
  NC_OUT="$(NS_FRESH=1 NS_REAL_LOCK=1 in_case "$drv" "$RD_SEAMS" bash "$drv" --resume "$CASE_ROOT/.supervisor/automate" --run "$CASE_RUN" \
    --session-id coord-2 --non-interactive 2>"$CASE_DIR/nc.err")"; NC_RC=$?; NC_ERR="$(cat "$CASE_DIR/nc.err")"
}
leg_rd8() {
  local drv="$1" v n
  rd_cp "$drv" 0 || return 1
  v="$(rd_ver "$CASE_ROOT/$RD_ITEM")"
  [ "$NC_RC" = 0 ] && f_spawn_ok "$NC_OUT" run supervisor && printf '%s' "$NC_OUT" | jq -e '.invocation | contains("--continue task: h")' >/dev/null 2>&1 \
    && [ "$(grep -cF " picked $RD_ITEM" "$CASE_RF")" = 2 ] \
    && [ "$(awk -v p=" picked $RD_ITEM" 'index($0, p) { n = NR } { l[NR] = $0 } END { print l[n + 1] }' "$CASE_RF" | sed 's/^- [^ ]* //')" = "requirement version $v planned from ${RD_ITEM#./}" ] \
    || { LEG_MSG="unchanged requirement, checkpoint resume: $(rd_dump)"; return 1; }
  rd_cp "$drv" 1 || return 1
  [ "$NC_RC" = 0 ] && printf '%s' "$NC_OUT" | jq -e '.do == "park" and .pause_reason == "scope_hold"' >/dev/null 2>&1 \
    && [ "$(sed -n '/^## Progress/,$p' "$CASE_RF" | grep '^- ' | tail -n 1 | sed 's/^- [^ ]* //')" = "scope_hold — requirement drift $v..$(rd_ver "$RD_PRIM/$RD_ITEM") (${RD_ITEM#./})$RD_TAIL" ] \
    || { LEG_MSG="changed requirement, checkpoint resume: $(rd_dump)"; return 1; }
  return 0
}
rd_resume() { # <driver> <session> — the --resume re-pick (NC_* = its answer)
  printf '0\tpr list *\t[]\n' >> "$CASE_GH"
  NC_OUT="$(NS_FRESH=1 NS_REAL_LOCK=1 in_case "$1" "$RD_SEAMS" bash "$1" --resume "$CASE_ROOT/.supervisor/automate" --run "$CASE_RUN" \
    --session-id "$2" --non-interactive 2>"$CASE_DIR/nc.err")"; NC_RC=$?; NC_ERR="$(cat "$CASE_DIR/nc.err")"
}
rd_cp_park() { # <driver> — rd_cp with a change, asserted parked on the drift against the carried version; sets RD_V0 RD_V1
  rd_cp "$1" 1 || return 1
  RD_V0="$(rd_ver "$CASE_ROOT/$RD_ITEM")"; RD_V1="$(rd_ver "$RD_PRIM/$RD_ITEM")"
  [ "$NC_RC" = 0 ] && printf '%s' "$NC_OUT" | jq -e '.do == "park" and .pause_reason == "scope_hold"' >/dev/null 2>&1 \
    && [ "$(sed -n '/^## Progress/,$p' "$CASE_RF" | grep '^- ' | tail -n 1 | sed 's/^- [^ ]* //')" = "scope_hold — requirement drift $RD_V0..$RD_V1 (${RD_ITEM#./})$RD_TAIL" ] \
    || { LEG_MSG="checkpoint re-pick drift park: $(rd_dump)"; return 1; }
}
# RD10 — AC 4 on a checkpointed lane: Revise (lane-scope-decide's release line, the lane copy refreshed from the
# primary as revise does with branch mode off) drops the checkpoint, so the next call plans with a NEW Launch Pad phase
# instead of resuming the run and parking on `drift unrecorded..<new>`; that save records the current version and RUN
# runs the new brief
leg_rd10() {
  local drv="$1" ad b2=.supervisor/jobs/pending/h2.md
  rd_cp_park "$drv" || return 1
  cp "$RD_PRIM/$RD_ITEM" "$CASE_ROOT/$RD_ITEM"
  rd_release "scope re-gate released (revise)"
  rd_call "$drv" --session-id coord-2
  [ "$NC_RC" = 0 ] && f_spawn_ok "$NC_OUT" plan launch-pad || { LEG_MSG="revise after a checkpoint re-pick ⇒ $(rd_dump)"; return 1; }
  ad="$CASE_ROOT/.supervisor/automate"
  printf '# Brief 2\n' > "$CASE_ROOT/$b2"
  printf 'LAUNCH_PAD_RESULT:\n  schema_version: 1\n  status: saved\n  saved_brief_path: %s\n  summary: PASS\n' "$b2" > "$ad/$CASE_RUN.launch-pad-result.md"
  rd_call "$drv" --result "$(jq -cn --arg f "$ad/$CASE_RUN.launch-pad-result.md" '{launch_pad_result_file: $f, session_id: "lp-sess-2"}')"
  [ "$NC_RC" = 0 ] && f_spawn_ok "$NC_OUT" run supervisor \
    && printf '%s' "$NC_OUT" | jq -e --arg b "/loomwright:supervisor job: $b2" '.invocation | startswith($b)' >/dev/null 2>&1 \
    && [ "$(sed -n '/^## Progress/,$p' "$CASE_RF" | grep ' requirement version ' | tail -n 1 | sed 's/^- [^ ]* //')" = "requirement version $RD_V1 planned from ${RD_ITEM#./}" ] \
    || { LEG_MSG="the revised save and its RUN (want version $RD_V1, job $b2; got $(printf '%s' "$NC_OUT" | jq -r '.invocation' 2>/dev/null)): $(rd_dump)"; return 1; }
  return 0
}
# RD11 — AC 8 across a checkpoint: the owner's Continue anyway for the carried pair, the run checkpoints again and is
# re-picked ⇒ the carried line names the accepted pair, and RUN resumes the run (`--continue task:`), no park
leg_rd11() {
  local drv="$1" tid=h
  rd_cp_park "$drv" || return 1
  rd_release "scope re-gate released (continue — superseded requirement $RD_V0..$RD_V1)"
  rd_call "$drv" --session-id coord-2
  [ "$NC_RC" = 0 ] && f_spawn_ok "$NC_OUT" run supervisor || { LEG_MSG="accepted after a checkpoint re-pick ⇒ $(rd_dump)"; return 1; }
  rd_call "$drv" --result "$(jq -cn --arg t "$tid" '{status_reason: "checkpoint", no_pr_why: ("Supervisor checkpointed at Phase 3 EXECUTE; resume with /supervisor --continue task: " + $t), session_id: "sup-2"}')"
  [ "$NC_RC" = 0 ] && printf '%s' "$NC_OUT" | jq -e '.do == "done" and .status == "stopped"' >/dev/null 2>&1 || { LEG_MSG="the second checkpoint report: $(rd_dump)"; return 1; }
  rd_resume "$drv" coord-3
  [ "$NC_RC" = 0 ] && f_spawn_ok "$NC_OUT" run supervisor && printf '%s' "$NC_OUT" | jq -e '.invocation | contains("--continue task: h")' >/dev/null 2>&1 \
    && [ "$(grep -cF " picked $RD_ITEM" "$CASE_RF")" = 3 ] && ! grep -q 'scope_hold' < <(sed -n '/^## Progress/,$p' "$CASE_RF" | tail -n 3) \
    && [ "$(awk -v p=" picked $RD_ITEM" 'index($0, p) { n = NR } { l[NR] = $0 } END { print l[n + 1] }' "$CASE_RF" | sed 's/^- [^ ]* //')" = "requirement version $RD_V0 planned from ${RD_ITEM#./} — carried Continue anyway: $RD_V0..$RD_V1" ] \
    || { LEG_MSG="accepted pair across a second checkpoint re-pick: $(rd_dump)"; return 1; }
  return 0
}

# RD9 — fail CLOSED on the driver's own branches: the lane's copy unreadable at the save ⇒ no version line (stderr names
# it), so RUN reads `unrecorded` and parks on drift (AC 10's RUN side); a lane.json the reader refuses (no run_id:
# lane-req-drift exits 1) ⇒ RUN parks `scope_hold — requirement unreadable — automate-lanes.sh lane-req-drift exited 1: …`
leg_rd9() {
  local drv="$1" n
  rd_lane 1 off || return 1
  rm -f "$CASE_ROOT/$RD_ITEM"
  rd_save "$drv" || return 1
  [ "$NC_RC" = 0 ] && ! grep -q ' requirement version ' "$CASE_RF" && case "$NC_ERR" in *"requirement version not recorded"*) true ;; *) false ;; esac \
    && printf '%s' "$NC_OUT" | jq -e '.do == "park" and .step == "run" and .pause_reason == "scope_hold"' >/dev/null 2>&1 \
    && [ "$(sed -n '/^## Progress/,$p' "$CASE_RF" | grep '^- ' | tail -n 1 | sed 's/^- [^ ]* //')" = "scope_hold — requirement drift unrecorded..$(rd_ver "$RD_PRIM/$RD_ITEM") (${RD_ITEM#./})$RD_TAIL" ] \
    && ! grep -q 'auto_review suppressed' "$CASE_RF" || { LEG_MSG="lane copy unreadable at the save: $(rd_dump)"; return 1; }
  rd_lane 2 off || return 1
  rd_save "$drv" || return 1
  jq 'del(.run_id)' "$CASE_ROOT/.supervisor/lane.json" > "$CASE_DIR/lj" && cp "$CASE_DIR/lj" "$CASE_ROOT/.supervisor/lane.json"
  rd_release "scope re-gate released (continue)"; n="$(rd_progress_n)"
  rd_call "$drv" --session-id coord-1
  rd_parked "requirement unreadable — automate-lanes.sh lane-req-drift exited 1: automate-lanes: lane-req-drift: not a lane: $CASE_ROOT_P$RD_TAIL" "$n" \
    || rd_parked "requirement unreadable — automate-lanes.sh lane-req-drift exited 1: automate-lanes: lane-req-drift: not a lane: $CASE_ROOT$RD_TAIL" "$n" \
    || { LEG_MSG="a lane.json the reader refuses: $(rd_dump)"; return 1; }
  return 0
}

# RD12–RD14 — a lane re-picked after its scope hold was released (run automate-2026-12-09-005520, lane L10: the hold
# released with `continue`, then `lane-launch --resume-run` ⇒ /automate --resume re-picked the item and the driver
# asked for a second Launch Pad, about 2.5 hours, which held again). The brief records the Base commit it was planned
# at and a File Impact Map (src/a.sh, src/b.sh modified — b.sh's note names src/gone.sh in parentheses, which is not a
# file of the plan — and src/new.sh created); after the release main moves (rd_main), then `--resume --run` re-picks
rd_brief_lane() { # <driver> — N = 2: the base commit, the save with that brief, held, released `continue`
  local drv="$1" base
  rd_lane 2 off || return 1
  ( cd "$CASE_ROOT" && export HOME="$CASE_HOME" && eval "export $GIT_ENV" && mkdir -p src \
      && printf 'a\n' > src/a.sh && printf 'b\n' > src/b.sh && printf 'g\n' > src/gone.sh \
      && git add src && git commit -qm base ) >/dev/null 2>&1 || { LEG_MSG="base commit"; return 1; }
  base="$(git -C "$CASE_ROOT" rev-parse HEAD)"
  rd_save "$drv" || return 1
  [ "$NC_RC" = 0 ] && printf '%s' "$NC_OUT" | jq -e '.do == "park" and .pause_reason == "scope_hold"' >/dev/null 2>&1 \
    || { LEG_MSG="the save's scope_hold park: $(rd_dump)"; return 1; }
  printf '%s\n' '# Supervisor Job: brief' '## Environment' "- **Base commit:** $base" '## Subtask Structure' '### File Impact Map' '' \
    '| Group | Files to Modify (lines at base) | Files to Create | Confidence |' '|-------|----------------|-----------------|------------|' \
    '| one (1) | `src/a.sh` (1 — the body), `src/b.sh` (1 — beside `src/gone.sh` and `run_it`) | `src/new.sh` | HIGH |' '' '## Handoff' \
    > "$CASE_ROOT/$RD_BRIEF"
  rd_release "scope re-gate released (continue)"
}
rd_main() { # <shell commands> — one commit on main in the lane (what the PICK's trail-gate sync would bring in)
  ( cd "$CASE_ROOT" && export HOME="$CASE_HOME" && eval "export $GIT_ENV" && eval "$1" && git commit -qam main ) >/dev/null 2>&1
}
rd_resume_i() { # <driver> <session> [<flag>…] — the --resume re-pick, interactive unless a flag says so
  local drv="$1" s="$2"; shift 2
  printf '0\tpr list *\t[]\n' >> "$CASE_GH"
  NC_OUT="$(NS_FRESH=1 NS_REAL_LOCK=1 in_case "$drv" "$RD_SEAMS" bash "$drv" --resume "$CASE_ROOT/.supervisor/automate" --run "$CASE_RUN" \
    --session-id "$s" "$@" 2>"$CASE_DIR/nc.err")"; NC_RC=$?; NC_ERR="$(cat "$CASE_DIR/nc.err")"
}
rd_after_pick() { # <n> — the n-th line after this item's last `picked` line, timestamp stripped
  awk -v p=" picked $RD_ITEM" -v k="$1" 'index($0, p) { n = NR } { l[NR] = $0 } END { print l[n + k] }' "$CASE_RF" | sed 's/^- [^ ]* //'
}
# RD12 — the L10 case: main moved (src/a.sh changed, src/gone.sh — named only in a note — deleted), the check passes
# ⇒ the re-pick writes `brief resumed` naming the changed file, carries the save's version, and RUN starts the
# Supervisor phase on the saved brief: no Launch Pad spawn, no question
leg_rd12() {
  local drv="$1" v
  rd_brief_lane "$drv" || return 1
  rd_main 'printf "a2\n" > src/a.sh && git rm -q src/gone.sh' || { LEG_MSG="main commit"; return 1; }
  v="$(rd_ver "$CASE_ROOT/$RD_ITEM")"
  rd_resume_i "$drv" coord-2
  rd_sup_ok && [ "$(grep -cF " picked $RD_ITEM" "$CASE_RF")" = 2 ] \
    && case "$(rd_after_pick 1)" in "brief resumed $RD_BRIEF — scope re-gate released (continue); checked against main: "*" (1 commits) — every file it modifies is still there, none it creates was added; changed on main since: src/a.sh") true ;; *) false ;; esac \
    && [ "$(rd_after_pick 2)" = "requirement version $v planned from ${RD_ITEM#./}" ] \
    && ! grep -q 'brief not resumed' "$CASE_RF" \
    || { LEG_MSG="released hold, main moved, brief still checks: $(rd_dump) | after pick: $(rd_after_pick 1)"; return 1; }
  return 0
}
# RD13 — the check fails (main deleted src/b.sh, a file the plan modifies, and added src/new.sh, one it creates) ⇒ ONE
# AUT-BRIEF ask whose question says why and offers both ways on; Start Supervisor on the saved brief ⇒ the Supervisor
# phase on that brief, the owner's choice and the reason on the `brief resumed` line
rd_brief_ask() { # <driver> — rd_brief_lane, the failing main commit, the interactive re-pick asserted to ask
  rd_brief_lane "$1" || return 1
  rd_main 'git rm -q src/b.sh && printf "n\n" > src/new.sh && git add src/new.sh' || { LEG_MSG="main commit"; return 1; }
  rd_resume_i "$1" coord-2
  RD_WHY="main deleted or moved files it modifies since its Base commit $(git -C "$CASE_ROOT" rev-parse --short=8 HEAD~1): src/b.sh; main already has files it creates, added since its Base commit $(git -C "$CASE_ROOT" rev-parse --short=8 HEAD~1): src/new.sh"
  [ "$NC_RC" = 0 ] && printf '%s' "$NC_OUT" | jq -e --arg w "$RD_WHY" '.do == "ask" and .step == "brief-resume" and .gate == "AUT-BRIEF" and .header == "AUT-BRIEF"
      and .options == ["Start Supervisor on the saved brief", "Re-plan with Launch Pad"] and (.question | contains($w))' >/dev/null 2>&1 \
    && ! grep -q 'brief resumed\|brief not resumed\|auto_review suppressed' "$CASE_RF" \
    || { LEG_MSG="the failed check's ask: $(rd_dump)"; return 1; }
}
leg_rd13() {
  local drv="$1"
  rd_brief_ask "$drv" || return 1
  rd_call "$drv" --result '{"answers":["Start Supervisor on the saved brief"]}'
  rd_sup_ok && [ "$(rd_after_pick 1)" = "brief resumed $RD_BRIEF — scope re-gate released (continue); the owner chose Start Supervisor on the saved brief (AUT-BRIEF) although $RD_WHY" ] \
    || { LEG_MSG="Start Supervisor on the saved brief: $(rd_dump)"; return 1; }
  return 0
}
# RD14 — the same failed check: Re-plan with Launch Pad ⇒ the Launch Pad phase, `brief not resumed … owner chose …`;
# a label the question did not offer is refused, nothing written; --non-interactive ⇒ no ask, re-plans with the reason
leg_rd14() {
  local drv="$1" n
  rd_brief_ask "$drv" || return 1
  n="$(rd_progress_n)"
  rd_call "$drv" --result '{"answers":["Stop"]}'
  [ "$NC_RC" = 2 ] && [ "$(rd_progress_n)" = "$n" ] || { LEG_MSG="an unoffered label: $(rd_dump)"; return 1; }
  rd_call "$drv" --result '{"answers":["Re-plan with Launch Pad"]}'
  [ "$NC_RC" = 0 ] && f_spawn_ok "$NC_OUT" plan launch-pad \
    && [ "$(rd_after_pick 1)" = "brief not resumed $RD_BRIEF — the owner chose Re-plan with Launch Pad (AUT-BRIEF): $RD_WHY" ] \
    || { LEG_MSG="Re-plan with Launch Pad: $(rd_dump)"; return 1; }
  rd_brief_lane "$drv" || return 1
  rd_main 'git rm -q src/b.sh' || { LEG_MSG="main commit"; return 1; }
  rd_resume_i "$drv" coord-2 --non-interactive
  [ "$NC_RC" = 0 ] && f_spawn_ok "$NC_OUT" plan launch-pad \
    && case "$(rd_after_pick 1)" in "brief not resumed $RD_BRIEF — main deleted or moved files it modifies since its Base commit "*": src/b.sh; re-planning (--non-interactive: no one to ask)") true ;; *) false ;; esac \
    || { LEG_MSG="--non-interactive failed check: $(rd_dump)"; return 1; }
  return 0
}

# RD15 — the drift hold interleaved: the save-time hold released `continue`, then RUN's own drift check parks the
# lane again (`scope_hold — requirement drift …`, the coordinator's AUT-DRIFT), the owner's Continue anyway releases it,
# and the lane is resumed through `--resume` (a re-pick), not `--continue` ⇒ brief-resume carries the save's version
# WITH the accepted pair, so RUN runs the Supervisor phase on the saved brief and never asks AUT-DRIFT again
leg_rd15() {
  local drv="$1" v0 v1 n
  rd_brief_lane "$drv" || return 1
  v0="$(sed -n 's/^- [^ ]* requirement version \([0-9a-f]*\) planned from .*/\1/p' "$CASE_RF" | tail -n 1)"
  printf 'Also: the guard arm names the holder.\n' >> "$RD_PRIM/$RD_ITEM"
  v1="$(rd_ver "$RD_PRIM/$RD_ITEM")"
  n="$(rd_progress_n)"
  rd_call "$drv" --session-id coord-1
  rd_parked "requirement drift $v0..$v1 (${RD_ITEM#./})$RD_TAIL" "$n" || { LEG_MSG="RUN's drift park after the release: $(rd_dump)"; return 1; }
  rd_release "scope re-gate released (continue — superseded requirement $v0..$v1)"
  rd_resume_i "$drv" coord-2
  rd_sup_ok && [ "$(grep -cF " picked $RD_ITEM" "$CASE_RF")" = 2 ] \
    && case "$(rd_after_pick 1)" in "brief resumed $RD_BRIEF — scope re-gate released (continue); checked against main: unchanged since its Base commit "*) true ;; *) false ;; esac \
    && [ "$(rd_after_pick 2)" = "requirement version $v0 planned from ${RD_ITEM#./} — carried Continue anyway: $v0..$v1" ] \
    && [ "$(grep -c 'scope_hold — requirement drift' "$CASE_RF")" = 1 ] \
    || { LEG_MSG="--resume after an accepted drift hold: $(rd_dump) | after pick: $(rd_after_pick 1) / $(rd_after_pick 2)"; return 1; }
  return 0
}

for rd_l in rd1:"RD1 (AC 1): a lane's save writes \`requirement version <v12> planned from <item>\` directly after the pinned launch-pad saved line, <v12> = lane-req-version; an unchanged requirement runs the Supervisor phase" \
            rd2:"RD2 (AC 7): requirement changed since the save ⇒ a released bare call and a --start run entry each park scope_hold with \`scope_hold — requirement drift <old>..<new> (<item>); …\`, writing nothing else (no suppress, no backup, no driver line)" \
            rd3:"RD3 (AC 8): the owner's Continue anyway recorded for the same old..new pair ⇒ RUN runs the Supervisor phase" \
            rd4:"RD4 (AC 8): a further change after the accepted pair ⇒ parks again with the new old..new pair" \
            rd5:"RD5 (AC 9): RUN with an unfetchable meta branch starts nothing and parks \`scope_hold — requirement unreadable\`" \
            rd6:"RD6: branch mode on, the metadata branch fetched into the private ref carries the same requirement ⇒ RUN runs" \
            rd7:"RD7: no lane.json, or an --inline-phases lane pass with no checkpoint ⇒ the reader is never called, no version line" \
            rd8:"RD8 (AC 7): a checkpointed Supervisor run resumed by a --resume re-pick carries its save's version into the new segment: unchanged ⇒ the --continue task: run; changed ⇒ the drift park against the carried version" \
            rd9:"RD9 (fail closed): the lane's copy unreadable at the save ⇒ no version line, RUN parks on \`drift unrecorded..<new>\`; a lane.json the reader refuses (exit 1) ⇒ RUN parks \`requirement unreadable\`" \
            rd10:"RD10 (AC 4): Revise on a checkpointed lane parked on drift drops the checkpoint ⇒ a new Launch Pad phase, its save records the current version and RUN runs the new brief" \
            rd11:"RD11 (AC 8): Continue anyway on a checkpointed lane, then a second checkpoint and re-pick ⇒ the carried line keeps the accepted pair and RUN resumes the run, not asked again" \
            rd12:"RD12 (L10): a --resume re-pick after a released scope hold, main moved but the brief still checks ⇒ \`brief resumed\` + the save's version carried, the Supervisor phase on the saved brief (no second Launch Pad)" \
            rd13:"RD13: the brief no longer checks against main ⇒ one AUT-BRIEF ask saying why; Start Supervisor on the saved brief ⇒ the Supervisor phase on it" \
            rd14:"RD14: Re-plan with Launch Pad ⇒ a Launch Pad phase and \`brief not resumed\`; an unoffered label is refused; --non-interactive re-plans with the reason" \
            rd15:"RD15: a drift hold after the released save hold, answered Continue anyway, then a --resume re-pick ⇒ brief-resume carries the save's version with the accepted pair and RUN runs the Supervisor phase, AUT-DRIFT not asked again"; do
  LEG_MSG=""
  if "leg_${rd_l%%:*}" "$DRIVER"; then ok "${rd_l#*:}"; else no "${rd_l#*:} — $LEG_MSG"; fi
done

# RD-M — the brief's Pin mutations (rows `21-…`): each one-line edit turns its leg red
rd_mutant() { # <name> <leg> <mutant driver path or ""> <build error>
  if [ -z "$3" ]; then no "RD-M ($1): mutant not built: $4"; return; fi
  local leg; leg="$(printf '%s' "$2" | tr '[:lower:]' '[:upper:]')"
  LEG_MSG=""
  if "leg_$2" "$3"; then no "RD-M ($1): the mutant still passes $leg — the pin is vacuous"
  else ok "RD-M ($1): the mutant turns $leg red (${LEG_MSG:0:120})"; fi
}
# rd_drift_mutant <name> <anchor> <replacement> — a scripts/ dir whose automate-lanes.d/drift.sh carries the edit
# (every other scripts/ and automate-lanes.d/ entry a symlink, the driver too); prints its automate-next-step.sh path
rd_drift_mutant() {
  local d="$WORK/mut-$1" e f="$HERE/automate-lanes.d/drift.sh" c
  rm -rf "$d"; mkdir -p "$d/automate-lanes.d"
  for e in "$HERE"/*; do [ "${e##*/}" = automate-lanes.d ] || ln -s "$e" "$d/${e##*/}"; done
  for e in "$HERE/automate-lanes.d"/*; do [ "${e##*/}" = drift.sh ] || ln -s "$e" "$d/automate-lanes.d/${e##*/}"; done
  c="$(grep -cF -- "$2" "$f")"
  [ "$c" = 1 ] || { echo "anchor occurs $c time(s)" >&2; return 1; }
  AN="$2" RE="$3" awk 'BEGIN { a = ENVIRON["AN"]; r = ENVIRON["RE"] }
    { i = index($0, a); if (i > 0 && !d) { $0 = substr($0, 1, i - 1) r substr($0, i + length(a)); d = 1 } print }' "$f" > "$d/automate-lanes.d/drift.sh"
  [ -s "$d/automate-lanes.d/drift.sh" ] && ! cmp -s "$f" "$d/automate-lanes.d/drift.sh" && bash -n "$d/automate-lanes.d/drift.sh" \
    || { echo "mutant gates failed" >&2; return 1; }
  printf '%s/automate-next-step.sh' "$d"
}
rd_m="$(build_mutant rd-noversion 'if ns_lane; then ns_once once_pl_reqver ns_req_version_line || return 1; fi' ':' 2>"$WORK/rd.err")"
rd_mutant "delete the requirement version append in ns_plan_result" rd1 "$rd_m" "$(cat "$WORK/rd.err")"
rd_m="$(build_mutant rd-nocheck 'if ns_lane && { [ -n "$cont" ] || [ -n "$brief" ]; } && [ "$(st suppressed)" != true ]; then' 'if false; then' 2>"$WORK/rd.err")"
rd_mutant "delete the lane-req-drift check in ns_run" rd2 "$rd_m" "$(cat "$WORK/rd.err")"
rd_m="$(build_mutant rd-accepted-drift '"same "*|"accepted "*) ;;' '"same "*) ;;' 2>"$WORK/rd.err")"
rd_mutant "treat accepted like drift in ns_run" rd3 "$rd_m" "$(cat "$WORK/rd.err")"
rd_m="$(rd_drift_mutant rd-accept-old 'index(A, "\n" old ".." nw "\n") > 0' 'index(A, "\n" old "..") > 0' 2>"$WORK/rd.err")"
rd_mutant "match the accepted line on <old> only in drift.sh" rd4 "$rd_m" "$(cat "$WORK/rd.err")"
rd_m="$(build_mutant rd-unreadable-same '"same "*|"accepted "*) ;;' '"same "*|"accepted "*|"unreadable "*) ;;' 2>"$WORK/rd.err")"
rd_mutant "treat unreadable like same in ns_run" rd5 "$rd_m" "$(cat "$WORK/rd.err")"
rd_m="$(build_mutant rd-nocarry 'if ns_lane && [ -n "$(ns_checkpoint_task)" ]; then ns_once once_pk_reqver ns_req_version_carry || return 1; fi' ':' 2>"$WORK/rd.err")"
rd_mutant "drop the re-pick's version carry in ns_picked" rd8 "$rd_m" "$(cat "$WORK/rd.err")"
rd_m="$(build_mutant rd-revise-keeps-cp '      else if (index(x, "scope re-gate released (revise") == 1) later = 1 }' ' }' 2>"$WORK/rd.err")"
rd_mutant "a Revise keeps the checkpoint in ns_checkpoint_task" rd10 "$rd_m" "$(cat "$WORK/rd.err")"
rd_m="$(rd_drift_mutant rd-carry-noaccept '(o == "" ? "" : rc substr(o, 2))' '""' 2>"$WORK/rd.err")"
rd_mutant "drop the accepted pairs from the carried line in drift.sh" rd11 "$rd_m" "$(cat "$WORK/rd.err")"
rd_m="$(build_mutant rd-repick-plans 'if ns_lane && [ -n "$(ns_released_brief)" ]; then NEXT=brief-resume; else NEXT=plan; fi' 'NEXT=plan' 2>"$WORK/rd.err")"
rd_mutant "a re-pick after a released scope hold always re-plans in ns_picked (the L10 bug)" rd12 "$rd_m" "$(cat "$WORK/rd.err")"
rd_m="$(build_mutant rd-br-nocarry 'ns_once once_br_reqver ns_req_version_carry --saved || return 1' ':' 2>"$WORK/rd.err")"
rd_mutant "drop the save's version carry in ns_brief_carry" rd12 "$rd_m" "$(cat "$WORK/rd.err")"
rd_m="$(build_mutant rd-br-parens '        if (ch == "(") d++' '        if (0) d++' 2>"$WORK/rd.err")"
rd_mutant "read the parenthesized notes of the File Impact Map as files of the plan in ns_brief_files" rd12 "$rd_m" "$(cat "$WORK/rd.err")"
rd_m="$(build_mutant rd-br-nodeleted 'then mm="$mm$p"$'"'"'\n'"'"'; fi ;;' 'then :; fi ;;' 2>"$WORK/rd.err")"
rd_mutant "ignore a deleted file the plan modifies in ns_brief_check" rd13 "$rd_m" "$(cat "$WORK/rd.err")"
rd_m="$(build_mutant rd-br-nostart 'options: ["Start Supervisor on the saved brief", "Re-plan with Launch Pad"]' 'options: ["Re-plan with Launch Pad"]' 2>"$WORK/rd.err")"
rd_mutant "drop Start Supervisor on the saved brief from the AUT-BRIEF question" rd13 "$rd_m" "$(cat "$WORK/rd.err")"
rd_m="$(rd_drift_mutant rd-carry-nosaved 'if (sv != "") { rv = v; rA = A; ran = 1 }' '' 2>"$WORK/rd.err")"
rd_mutant "drop the --saved mode of lane-req-carry in drift.sh" rd15 "$rd_m" "$(cat "$WORK/rd.err")"
