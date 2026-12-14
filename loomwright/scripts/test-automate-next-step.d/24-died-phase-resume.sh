# test-automate-next-step.d/24-died-phase-resume.sh — part of test-automate-next-step.sh (TNS_PARTS / TNS_GROUPS / its
# `pg_want 24-died-phase-resume` line): a re-pick after a Supervisor phase that died with no PR resumes that run on
# the brief it already has instead of re-planning. Sourced by the runner (its setup, helpers and counters); run directly
# it re-enters the runner for this part alone.
if [ "${BASH_SOURCE[0]}" = "$0" ]; then
  exec "${BASH:-bash}" "$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)/test-automate-next-step.sh" --part 24-died-phase-resume
fi
#
# Every leg writes the run file's ## Progress as the driver writes it (the run-config-suppress-restore fixture: its
# last line is the item's `picked` line), places the brief, then re-picks with the REAL fresh-phase driver
# (`--start pick`, or `--resume` where a park or a lane is involved) and reads the instruction and the run file.
# A died SUPERVISOR phase is one whose own `picked` segment holds the RUN line ns_run writes before every fresh
# Supervisor spawn (`auto_review suppressed (backup …) — running the supervisor phase (fresh session…`).
# LEGS:
#   DP1  (AC1, AC3)  brief in jobs/in-progress/ ⇒ `/loomwright:supervisor --continue task: <id>`, no Launch Pad, ONE
#                    `died phase resumed <brief> — --continue task: <id> …; died resume 1 of 2` line in the new segment
#   DP2  (AC2)       brief still in jobs/pending/ ⇒ `/loomwright:supervisor job: <brief>` on that saved brief, ONE
#                    `died phase resumed <brief> — job: <brief> …` line; a stale plan_brief in the sidecar is never read
#                    (the --start pick entry resets the driver state)
#   DP3  (AC6)       checkpoint → `--continue` re-pick → that phase died ⇒ `--continue task: <id>` again + `died resume 1 of 2`
#   DP4  (AC5)       a died LAUNCH PAD phase (no Supervisor RUN line in its segment), an earlier segment's brief in
#                    in-progress/ or pending/ ⇒ the Launch Pad spawn, no died-resume line
#   DP5  (AC8)       a `launch-pad saved` (or `scope re-gate released (revise`) line after the died line ⇒ the newer
#                    plan wins: the Launch Pad spawn, no died-resume line
#   DP6  (AC9)       the brief in done/, failed/, or no jobs folder ⇒ the Launch Pad spawn + ONE `died phase not resumed —
#                    <brief> is <where>; re-planning with Launch Pad` line
#   DP7  (AC10)      2 died resumes that died again ⇒ nothing spawned, parked no_pr_stop `phase_died_resume_limit`, the
#                    run lock released, `_lanes_no_pr_stop_cause` prints exactly that token; the next --resume re-pick
#                    re-plans (the brief still in in-progress/, so ns_checkpoint_task returns empty too)
#   DP8  (AC4)       a lane resumed either way ⇒ the save's requirement version carried into the new segment; unchanged
#                    ⇒ the Supervisor spawn, changed ⇒ the scope_hold drift park and nothing spawned
#   DP9  (AC10)      a resume line whose segment stopped before the Supervisor RUN line (a scope_hold, an exit-2
#                    RUN refusal) is not counted: one resume that spawned and died ⇒ `died resume 2 of 2`, never the park
#   DP10 (AC10)      a resume killed after its spawn (its RUN line, no `ran /autonomous` line) is counted by the label
#                    as by the bound: the --resume re-pick says `died resume 2 of 2`; when that one dies, the park
#   DP-M             the brief's Pin mutations: each one-line edit turns its leg red
echo "-- DP. a died Supervisor phase resumes its saved brief (killed-supervisor-phase-resumes)"
DP_TID=2026-12-14-died-x
DP_DIED='ran /autonomous — no PR: phase_died (phase-wait: died — the session ended without writing its result sidecar (supervisor session ended on api_error))'
DP_WHY='phase-wait: died — the session ended without writing its result sidecar (supervisor session ended on api_error)'
dp_new() { # <driver> — a fresh case; DP_ITEM / DP_RUNL (the Supervisor RUN line) set
  new_scratch "$FIX/run-config-suppress-restore" || { LEG_MSG="scratch"; return 1; }
  f_claude 1
  DP_ITEM="$(np_item)"
  DP_RUNL="auto_review suppressed (backup $CASE_RUN.config-backup.json) — running the supervisor phase"
}
dp_p() { printf -- '- 2026-12-08T0%s:00:00Z %s\n' "$1" "$2" >> "$CASE_RF"; }   # <hour digit> <line>
dp_died_seg1() { # the first pass: saved, the Supervisor phase spawned, died with no PR
  dp_p 1 "launch-pad saved .supervisor/jobs/pending/$DP_TID.md"
  dp_p 1 "$DP_RUNL (fresh session)"
  dp_p 2 "auto_review restored (config-restore: original absent)"
  dp_p 2 "$DP_DIED"
}
dp_brief() { # <folder|none> — the brief file in that jobs folder
  [ "$1" = none ] && return 0
  mkdir -p "$CASE_ROOT/.supervisor/jobs/$1" && printf '# Brief\n' > "$CASE_ROOT/.supervisor/jobs/$1/$DP_TID.md"
}
dp_pick() { # <driver> — the --start pick re-pick (PICK's trail-gate reads no open trail PR)
  printf '0\tpr list --state open *\t[]\n0\tpr list *\t[]\n' >> "$CASE_GH"
  f_call "$1" --start pick --non-interactive --session-id coord-1
}
dp_resume() { # <driver> <seams> [<session id>] — the --resume re-pick (coord-2 unless named)
  printf '0\tpr list --state open *\t[]\n0\tpr list *\t[]\n' >> "$CASE_GH"
  NC_OUT="$(NS_FRESH=1 NS_REAL_LOCK=1 in_case "$1" "$2" bash "$1" --resume "$CASE_ROOT/.supervisor/automate" --run "$CASE_RUN" \
    --session-id "${3:-coord-2}" --non-interactive 2>"$CASE_DIR/nc.err")"; NC_RC=$?; NC_ERR="$(cat "$CASE_DIR/nc.err")"
}
dp_n() { grep -cE -- "^- [0-9TZ:-]+ $1" "$CASE_RF"; }   # <ERE after the timestamp> — matching ## Progress lines
dp_after_last_pick() { awk -v p=" picked $DP_ITEM" 'index($0, p) { n = NR } { l[NR] = $0 } END { for (i = n + 1; i in l; i++) print l[i] }' "$CASE_RF"; }
dp_dump() { printf "exit %s '%s' %s | %s" "$NC_RC" "${NC_OUT:0:220}" "${NC_ERR:0:200}" "$(sed -n '/^## Progress/,$p' "$CASE_RF" | tail -n 6 | tr '\n' '|')"; }
dp_plan_ok() { [ "$NC_RC" = 0 ] && f_spawn_ok "$NC_OUT" plan launch-pad; }
dp_inv_ok() { [ "$NC_RC" = 0 ] && f_spawn_ok "$NC_OUT" run supervisor && printf '%s' "$NC_OUT" | jq -e --arg i "$1" '.invocation == $i' >/dev/null 2>&1; }
dp_esc() { printf '%s' "$1" | sed 's/[][\.*^$()+?{}|]/\\&/g'; }   # an ERE matching the text literally

# DP1 — AC1 / AC3: the brief in in-progress/ ⇒ Supervisor's own --continue resume (the driver adds no bookkeeping)
leg_dp1() {
  local drv="$1" b=".supervisor/jobs/in-progress/$DP_TID.md" l
  dp_new "$drv" || return 1; dp_died_seg1; dp_brief in-progress
  dp_pick "$drv"
  l="died phase resumed $b — --continue task: $DP_TID (brief in .supervisor/jobs/in-progress/); the Supervisor phase died with no PR ($DP_WHY); died resume 1 of 2"
  dp_inv_ok "/loomwright:supervisor --continue task: $DP_TID --non-interactive" \
    && [ "$(dp_n "$(dp_esc "$l")\$")" = 1 ] && [ "$(dp_n 'died phase')" = 1 ] \
    && grep -qF -- " $l" < <(dp_after_last_pick) && ! grep -q 'session_id .* phase=launch-pad' "$CASE_RF" \
    && grep -qF -- "$DP_RUNL (fresh session, --continue task: $DP_TID — " < <(dp_after_last_pick) \
    || { LEG_MSG="in-progress ⇒ $(dp_dump)"; return 1; }
}
# DP2 — AC2: the brief still in pending/ ⇒ `job: <that brief>`; the sidecar's stale plan_brief is wiped by the entry
leg_dp2() {
  local drv="$1" b=".supervisor/jobs/pending/$DP_TID.md" l
  dp_new "$drv" || return 1; dp_died_seg1; dp_brief pending
  printf '# Stale\n' > "$CASE_ROOT/.supervisor/jobs/pending/stale.md"
  printf '{"plan_brief":".supervisor/jobs/pending/stale.md"}\n' > "$CASE_ROOT/.supervisor/automate/$CASE_RUN.next-step.json"
  dp_pick "$drv"
  l="died phase resumed $b — job: $b (brief still in .supervisor/jobs/pending/); the Supervisor phase died with no PR ($DP_WHY); died resume 1 of 2"
  dp_inv_ok "/loomwright:supervisor job: $b --non-interactive" \
    && [ "$(dp_n "$(dp_esc "$l")\$")" = 1 ] && [ "$(dp_n 'died phase')" = 1 ] && grep -qF -- " $l" < <(dp_after_last_pick) \
    && grep -qF -- "$DP_RUNL (fresh session)" < <(dp_after_last_pick) \
    || { LEG_MSG="pending ⇒ $(dp_dump)"; return 1; }
}
# DP3 — AC6: checkpoint → the --continue re-pick (no brief record in its segment) → that resumed phase died
leg_dp3() {
  local drv="$1"
  dp_new "$drv" || return 1
  dp_p 1 "launch-pad saved .supervisor/jobs/pending/$DP_TID.md"
  dp_p 1 "$DP_RUNL (fresh session)"
  dp_p 2 "auto_review restored (config-restore: original absent)"
  dp_p 2 "ran /autonomous — no PR: checkpoint (Supervisor checkpointed at Phase 3 EXECUTE; resume with /supervisor --continue task: $DP_TID)"
  dp_p 3 "picked $DP_ITEM"
  dp_p 3 "$DP_RUNL (fresh session, --continue task: $DP_TID — the checkpointed run, no fresh Launch Pad)"
  dp_p 4 "auto_review restored (config-restore: original absent)"
  dp_p 4 "$DP_DIED"
  dp_brief in-progress
  dp_pick "$drv"
  dp_inv_ok "/loomwright:supervisor --continue task: $DP_TID --non-interactive" \
    && [ "$(dp_n "died phase resumed \\.supervisor/jobs/in-progress/$DP_TID\\.md — --continue task: $DP_TID .*; died resume 1 of 2\$")" = 1 ] \
    || { LEG_MSG="checkpoint → --continue → died ⇒ $(dp_dump)"; return 1; }
}
# DP4 — AC5: the died line's own segment has no Supervisor RUN line (a Launch Pad phase died), while an EARLIER
# segment's brief is in in-progress/ (or pending/) ⇒ re-planned as before, no died-resume line
leg_dp4() {
  local drv="$1" c cases="${*:2}"
  for c in ${cases:-in-progress pending}; do
    dp_new "$drv" || return 1
    dp_p 1 "launch-pad saved .supervisor/jobs/pending/$DP_TID.md"
    dp_p 1 "$DP_RUNL (fresh session)"
    dp_p 2 "auto_review restored (config-restore: original absent)"
    dp_p 2 "ran /autonomous — no PR: supervisor_failed_other (Supervisor failed at Phase 3 EXECUTE)"
    dp_p 3 "picked $DP_ITEM"
    dp_p 3 "session_id lp-died-1 ($DP_ITEM) phase=launch-pad"
    dp_p 4 "ran /autonomous — no PR: phase_died (phase-wait: died — the launch pad session ended without writing its result sidecar)"
    dp_brief "$c"
    dp_pick "$drv"
    dp_plan_ok && [ "$(dp_n 'died phase')" = 0 ] || { LEG_MSG="died Launch Pad ($c) ⇒ $(dp_dump)"; return 1; }
  done
}
# DP5 — AC8: a newer plan after the died line wins (a later save; the owner's Revise)
leg_dp5() {
  local drv="$1" c
  for c in save revise; do
    dp_new "$drv" || return 1; dp_died_seg1; dp_brief in-progress
    dp_p 3 "picked $DP_ITEM"
    if [ "$c" = save ]; then dp_p 3 "launch-pad saved .supervisor/jobs/pending/newer.md"
    else dp_p 3 "scope re-gate released (revise) — keep off: x.sh"; fi
    dp_pick "$drv"
    dp_plan_ok && [ "$(dp_n 'died phase')" = 0 ] || { LEG_MSG="later $c ⇒ $(dp_dump)"; return 1; }
  done
}
# DP6 — AC9: the brief is in done/, failed/ or no jobs folder ⇒ the Launch Pad spawn and the reason line
leg_dp6() {
  local drv="$1" c w cases="${*:2}"
  for c in ${cases:-done failed none}; do
    dp_new "$drv" || return 1; dp_died_seg1; dp_brief "$c"
    case "$c" in
      none) w="in neither .supervisor/jobs/pending/ nor .supervisor/jobs/in-progress/" ;;
      *) w="in .supervisor/jobs/$c/" ;;
    esac
    dp_pick "$drv"
    dp_plan_ok && [ "$(dp_n "$(dp_esc "died phase not resumed — $DP_TID.md is $w; re-planning with Launch Pad")\$")" = 1 ] \
      && [ "$(dp_n 'died phase')" = 1 ] || { LEG_MSG="brief $c ⇒ $(dp_dump)"; return 1; }
  done
}
# DP7 — AC10: two died resumes of the brief, both died ⇒ the third re-pick parks phase_died_resume_limit; the next
# --resume re-pick re-plans (the brief still in in-progress/)
leg_dp7() {
  local drv="$1" b=".supervisor/jobs/in-progress/$DP_TID.md" k cause last
  dp_new "$drv" || return 1; dp_died_seg1; dp_brief in-progress
  for k in 1 2; do
    dp_p $((k + 2)) "picked $DP_ITEM"
    dp_p $((k + 2)) "died phase resumed $b — --continue task: $DP_TID (brief in .supervisor/jobs/in-progress/); the Supervisor phase died with no PR ($DP_WHY); died resume $k of 2"
    dp_p $((k + 2)) "$DP_RUNL (fresh session, --continue task: $DP_TID — the checkpointed run, no fresh Launch Pad)"
    dp_p $((k + 3)) "auto_review restored (config-restore: original absent)"
    dp_p $((k + 3)) "$DP_DIED"
  done
  dp_pick "$drv"
  last="$(sed -n '/^## Progress/,$p' "$CASE_RF" | grep '^- ' | tail -n 1 | sed 's/^- [^ ]* //')"
  [ "$NC_RC" = 0 ] && printf '%s' "$NC_OUT" | jq -e '.do == "park" and .status == "paused" and .pause_reason == "no_pr_stop" and (.message | contains("phase_died_resume_limit"))' >/dev/null 2>&1 \
    && [ "$last" = "parked no_pr_stop — phase_died_resume_limit; $b died again after 2 died resumes" ] \
    && grep -qx '## Status: paused' "$CASE_RF" && grep -qx -- '- pause_reason: no_pr_stop' "$CASE_RF" \
    && [ ! -d "$CASE_ROOT/.supervisor/run.lock" ] && [ "$(dp_n 'died phase resumed')" = 2 ] \
    || { LEG_MSG="third died re-pick ⇒ $(dp_dump)"; return 1; }
  cause="$( (. "$HERE/automate-lanes.d/common.sh" && _lanes_no_pr_stop_cause "$CASE_RF") 2>/dev/null)"
  [ "$cause" = phase_died_resume_limit ] || { LEG_MSG="_lanes_no_pr_stop_cause printed '$cause'"; return 1; }
  dp_resume "$drv" "$R_SEAMS"
  dp_plan_ok && [ "$(dp_n 'died phase resumed')" = 2 ] && [ -f "$CASE_ROOT/$b" ] \
    || { LEG_MSG="the re-pick after the limit park ⇒ $(dp_dump)"; return 1; }
}
# DP9 — AC10: only a resume that reached the Supervisor spawn counts toward the bound — seg2 wrote its resume line and
# stopped before the RUN line (a lane's scope_hold, released Continue anyway); seg3 resumed again, spawned and died
leg_dp9() {
  local drv="$1" b=".supervisor/jobs/in-progress/$DP_TID.md" k
  dp_new "$drv" || return 1; dp_died_seg1; dp_brief in-progress
  k="died phase resumed $b — --continue task: $DP_TID (brief in .supervisor/jobs/in-progress/); the Supervisor phase died with no PR ($DP_WHY); died resume"
  dp_p 3 "picked $DP_ITEM"
  dp_p 3 "$k 1 of 2"
  dp_p 3 "scope_hold — requirement drift aaaaaaaaaaaa..bbbbbbbbbbbb (${DP_ITEM#./}); held for the owner"
  dp_p 4 "picked $DP_ITEM"
  dp_p 4 "$k 1 of 2"
  dp_p 4 "$DP_RUNL (fresh session, --continue task: $DP_TID — the checkpointed run, no fresh Launch Pad)"
  dp_p 5 "auto_review restored (config-restore: original absent)"
  dp_p 5 "$DP_DIED"
  dp_pick "$drv"
  dp_inv_ok "/loomwright:supervisor --continue task: $DP_TID --non-interactive" \
    && grep -qF -- " $k 2 of 2" < <(dp_after_last_pick) && [ "$(dp_n 'parked no_pr_stop')" = 0 ] \
    || { LEG_MSG="an unspawned resume counted ⇒ $(dp_dump)"; return 1; }
}
# DP10 — AC10: the label and the bound count the same resumes — seg2's resume spawned (its RUN line printed) and the
# session was killed before any `ran /autonomous` line; the --resume re-pick counts that spawn: `died resume 2 of 2`
# (never a second `1 of 2`), and once that resume dies too the next re-pick parks phase_died_resume_limit
leg_dp10() {
  local drv="$1" b=".supervisor/jobs/in-progress/$DP_TID.md" k seg last
  dp_new "$drv" || return 1; dp_died_seg1; dp_brief in-progress
  k="died phase resumed $b — --continue task: $DP_TID (brief in .supervisor/jobs/in-progress/); the Supervisor phase died with no PR ($DP_WHY); died resume"
  dp_pick "$drv"
  seg="$(dp_after_last_pick)"
  dp_inv_ok "/loomwright:supervisor --continue task: $DP_TID --non-interactive" && grep -qF -- " $k 1 of 2" <<<"$seg" \
    && grep -qF -- "$DP_RUNL (fresh session, --continue task: $DP_TID — " <<<"$seg" \
    || { LEG_MSG="first died re-pick ⇒ $(dp_dump)"; return 1; }
  dp_resume "$drv" "$R_SEAMS" coord-1   # the coordinator's own --resume (it holds the PICK lock the pick took)
  seg="$(dp_after_last_pick)"
  dp_inv_ok "/loomwright:supervisor --continue task: $DP_TID --non-interactive" && grep -qF -- " $k 2 of 2" <<<"$seg" \
    && [ "$(dp_n "$(dp_esc "$k 1 of 2")\$")" = 1 ] && [ "$(dp_n 'parked no_pr_stop')" = 0 ] \
    || { LEG_MSG="the --resume re-pick after a killed spawn ⇒ $(dp_dump)"; return 1; }
  dp_p 7 "auto_review restored (config-restore: original absent)"
  dp_p 7 "$DP_DIED"
  dp_resume "$drv" "$R_SEAMS" coord-1
  last="$(sed -n '/^## Progress/,$p' "$CASE_RF" | grep '^- ' | tail -n 1 | sed 's/^- [^ ]* //')"
  [ "$NC_RC" = 0 ] && [ "$last" = "parked no_pr_stop — phase_died_resume_limit; $b died again after 2 died resumes" ] \
    && [ "$(dp_n 'died phase resumed')" = 2 ] || { LEG_MSG="the died re-pick after '2 of 2' ⇒ $(dp_dump)"; return 1; }
}
# DP8 — AC4: a lane — the real reader (lane-req-carry / lane-req-drift), the run file renamed to the lane's run id,
# lane.json, the primary's lane table, the requirement in the lane and in the primary (branch mode off)
DP_PAR=automate-2026-12-14-000000
dp_lane() { # <driver> — sets DP_SEAMS DP_PRIM DP_V; CASE_RF / CASE_RUN name the lane's run file
  local ad
  dp_new "$1" || return 1; ad="$CASE_ROOT/.supervisor/automate"
  sed "1s/^# Automate Run: .*/# Automate Run: $DP_PAR-L1 — lane L1/" "$CASE_RF" > "$ad/$DP_PAR-L1.md" && rm -f "$CASE_RF" || { LEG_MSG="rename"; return 1; }
  CASE_RUN="$DP_PAR-L1"; CASE_RF="$ad/$CASE_RUN.md"
  DP_RUNL="auto_review suppressed (backup $CASE_RUN.config-backup.json) — running the supervisor phase"
  DP_PRIM="$CASE_DIR/primary"; mkdir -p "$DP_PRIM/.supervisor/automate" "$DP_PRIM/$(dirname "$DP_ITEM")" "$CASE_ROOT/$(dirname "$DP_ITEM")"
  printf '# 39b run lock\n\n## Status: open\n\n## Goal\nThe run lock and the guard arm.\n' > "$CASE_ROOT/$DP_ITEM"
  cp "$CASE_ROOT/$DP_ITEM" "$DP_PRIM/$DP_ITEM"
  { printf '#lane\tpath\titem\trun_id\tpid\tpid_start\tsession_id\tstate\tlast_launch_utc\tblocked_reason\n'
    printf 'L1\t%s\t%s\t%s\t-\t-\t-\trunning\t-\t-\n' "$CASE_ROOT" "$DP_ITEM" "$CASE_RUN"; } > "$DP_PRIM/.supervisor/automate/$DP_PAR.lanes"
  jq -n --arg r "$CASE_RUN" --arg pa "$DP_PAR" --arg pr "$DP_PRIM" \
    '{schema_version: 1, lane: "L1", run_id: $r, parent_run_id: $pa, primary: $pr, parallel: 1}' > "$CASE_ROOT/.supervisor/lane.json"
  printf '#!/usr/bin/env bash\necho off\n' > "$CASE_BIN/sm"; chmod +x "$CASE_BIN/sm"
  DP_SEAMS="$CASE_DIR/seams.dp"; printf '%s\n' NEXT_STEP_LANES_CMD= "LOOMWRIGHT_LANES_SETUP_MEMORY=$CASE_BIN/sm" > "$DP_SEAMS"
  DP_V="$(grep -v '^## Status:' "$CASE_ROOT/$DP_ITEM" | git hash-object --stdin | cut -c1-12)"
}
leg_dp8() {
  local drv="$1" c f inv cases="${*:2}" v2 seg
  for c in ${cases:-in-progress pending in-progress-drift pending-drift}; do
    dp_lane "$drv" || return 1
    dp_p 1 "launch-pad saved .supervisor/jobs/pending/$DP_TID.md"
    dp_p 1 "requirement version $DP_V planned from ${DP_ITEM#./}"
    dp_p 1 "$DP_RUNL (fresh session)"
    dp_p 2 "auto_review restored (config-restore: original absent)"
    dp_p 2 "$DP_DIED"
    f="${c%-drift}"; dp_brief "$f"
    case "$c" in *-drift) printf 'Also: the guard arm names the holder.\n' >> "$DP_PRIM/$DP_ITEM" ;; esac
    dp_resume "$drv" "$DP_SEAMS"
    seg="$(dp_after_last_pick)"
    grep -qE -- "^- [0-9TZ:-]+ requirement version $DP_V planned from $(dp_esc "${DP_ITEM#./}")\$" <<<"$seg" \
      || { LEG_MSG="lane $c: no carried version line in the re-pick's segment: $(dp_dump)"; return 1; }
    case "$c" in
      *-drift)
        v2="$(grep -v '^## Status:' "$DP_PRIM/$DP_ITEM" | git hash-object --stdin | cut -c1-12)"
        [ "$NC_RC" = 0 ] && printf '%s' "$NC_OUT" | jq -e '.do == "park" and .pause_reason == "scope_hold"' >/dev/null 2>&1 \
          && grep -qF -- " scope_hold — requirement drift $DP_V..$v2 (${DP_ITEM#./}); " <<<"$seg" \
          && ! grep -qF -- "$DP_RUNL" <<<"$seg" \
          || { LEG_MSG="lane $c ⇒ not the drift park: $(dp_dump)"; return 1; } ;;
      *)
        inv="/loomwright:supervisor --continue task: $DP_TID --non-interactive"
        [ "$f" = pending ] && inv="/loomwright:supervisor job: .supervisor/jobs/pending/$DP_TID.md --non-interactive"
        dp_inv_ok "$inv" && grep -qF -- " died phase resumed " <<<"$seg" \
          || { LEG_MSG="lane $c ⇒ not the resume: $(dp_dump)"; return 1; } ;;
    esac
  done
}

LEG_MSG=""; if leg_dp1 "$DRIVER"; then ok "DP1 (AC1/AC3): died Supervisor phase, brief in in-progress/ ⇒ /loomwright:supervisor --continue task: <id> (Supervisor's own resume skips finished subtasks), no Launch Pad, ONE died-resume line naming --continue and 'died resume 1 of 2' in the new segment"
else no "DP1: $LEG_MSG"; fi
LEG_MSG=""; if leg_dp2 "$DRIVER"; then ok "DP2 (AC2): the brief still in pending/ (died before Supervisor INIT) ⇒ /loomwright:supervisor job: <that brief>, ONE died-resume line naming job:; a stale sidecar plan_brief is never read"
else no "DP2: $LEG_MSG"; fi
LEG_MSG=""; if leg_dp3 "$DRIVER"; then ok "DP3 (AC6): checkpoint → --continue re-pick → died ⇒ --continue task: <id> again + 'died resume 1 of 2' (the brief from the earlier segment's save), never a Launch Pad"
else no "DP3: $LEG_MSG"; fi
LEG_MSG=""; if leg_dp4 "$DRIVER"; then ok "DP4 (AC5): a died Launch Pad phase (no Supervisor RUN line in its segment), an earlier segment's brief in in-progress/ or pending/ ⇒ the Launch Pad spawn, no died-resume line"
else no "DP4: $LEG_MSG"; fi
LEG_MSG=""; if leg_dp5 "$DRIVER"; then ok "DP5 (AC8): a later launch-pad saved / scope re-gate released (revise) line ⇒ the newer plan wins, no died-resume line"
else no "DP5: $LEG_MSG"; fi
LEG_MSG=""; if leg_dp6 "$DRIVER"; then ok "DP6 (AC9): the brief in done/, failed/ or no jobs folder ⇒ the Launch Pad spawn + ONE 'died phase not resumed — <brief> is <where>; re-planning with Launch Pad' line"
else no "DP6: $LEG_MSG"; fi
LEG_MSG=""; if leg_dp7 "$DRIVER"; then ok "DP7 (AC10): a third died re-pick ⇒ parked no_pr_stop phase_died_resume_limit, nothing spawned, run lock released, _lanes_no_pr_stop_cause = phase_died_resume_limit; the next --resume re-plans (brief still in in-progress/)"
else no "DP7: $LEG_MSG"; fi
LEG_MSG=""; if leg_dp9 "$DRIVER"; then ok "DP9 (AC10): a resume line whose segment never reached the Supervisor RUN line is not counted ⇒ one spawned-and-died resume re-picks as 'died resume 2 of 2', not the phase_died_resume_limit park"
else no "DP9: $LEG_MSG"; fi
LEG_MSG=""; if leg_dp10 "$DRIVER"; then ok "DP10 (AC10): a resume killed after its spawn (RUN line, no ran line) is counted by the --resume re-pick's label too ⇒ 'died resume 2 of 2', and when that one dies the next re-pick parks phase_died_resume_limit"
else no "DP10: $LEG_MSG"; fi
LEG_MSG=""; if leg_dp8 "$DRIVER"; then ok "DP8 (AC4): a lane resumed either way carries the save's requirement version into the new segment; unchanged ⇒ the Supervisor spawn, changed ⇒ the scope_hold drift park, nothing spawned"
else no "DP8: $LEG_MSG"; fi

dp_mutant() { # <name> <leg> <anchor> <replacement> [<case>…] — each new guard is load-bearing: its mutant turns its leg red
  local m n="$1" leg="$2" a="$3" r="$4"; shift 4
  if m="$(build_mutant "dp-$n" "$a" "$r" 2>"$WORK/dp.err")"; then
    LEG_MSG=""
    if "$leg" "$m" "$@"; then no "DP-M ($n): the mutant still passes $leg — the pin is vacuous"
    else ok "DP-M ($n): the mutant turns $leg red (${LEG_MSG:0:120})"; fi
  else no "DP-M ($n): mutant not built: $(cat "$WORK/dp.err")"; fi
}
if [ "${NS_SKIP_MUTANTS:-}" != 1 ]; then
  dp_mutant pending-class leg_dp2 '  elif [ -f "$ROOT/.supervisor/jobs/pending/$nm.md" ]; then c=pending;' '  elif false; then c=pending;'
  dp_mutant supervisor-run-line leg_dp4 '      if (!rs) exit' '      if (0) exit' in-progress
  dp_mutant brief-per-segment leg_dp3 'cur = (p == i); sup = 0; pend = 0; next }' 'cur = (p == i); sup = 0; pend = 0; b = ""; next }'
  dp_mutant segment-brief leg_dp2 '{ b = substr(x, 20); sub(/ .*/, "", b) } }' '{ } }'
  dp_mutant not-resumed-line leg_dp6 'ns_once once_pk_died ns_progress "$(ns_ts) died phase not resumed — $db is ${dc#gone:}; re-planning with Launch Pad" || return 1' ':' done
  dp_mutant bound leg_dp7 'NS_DIED_RESUMES=2' 'NS_DIED_RESUMES=9'
  dp_mutant limit-supersedes leg_dp7 'else if (index(x, "parked no_pr_stop — phase_died_resume_limit") == 1) later = 1' 'else if (0) later = 1'
  dp_mutant count-spawned-only leg_dp9 '{ b = substr(x, 20); sub(/ .*/, "", b); pend = 1 }' '{ b = substr(x, 20); sub(/ .*/, "", b); n++ }'
  # the label read at the last `ran /autonomous` line (the count frozen there) while the bound counts on: DP10 red
  if m="$(build_mutant2 dp-label-at-ran '{ last = x; rb = b; rs = sup; sup = 0; later = 0 }' '{ last = x; rb = b; rs = sup; rn = n; sup = 0; later = 0 }' \
      'printf "%s\t%s\t%d\t%s\n", rb, t, n, w }' 'printf "%s\t%s\t%d\t%s\n", rb, t, rn, w }' 2>"$WORK/dp.err")"; then
    LEG_MSG=""
    if leg_dp10 "$m"; then no "DP-M (label-at-ran): the mutant still passes leg_dp10 — the pin is vacuous"
    else ok "DP-M (label-at-ran): the mutant turns leg_dp10 red (${LEG_MSG:0:120})"; fi
  else no "DP-M (label-at-ran): mutant not built: $(cat "$WORK/dp.err")"; fi
  dp_mutant lane-carry leg_dp8 'if ns_lane; then ns_once once_pk_died_reqver ns_req_version_carry || return 1; fi' ':' pending
  dp_mutant resume-line leg_dp1 'ns_once once_pk_died ns_progress "$(ns_ts) died phase resumed $db — $dc; the Supervisor phase died with no PR ($dw); died resume $((dn + 1)) of $NS_DIED_RESUMES" || return 1' ':'
fi
