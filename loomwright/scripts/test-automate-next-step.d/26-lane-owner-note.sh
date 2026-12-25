# test-automate-next-step.d/26-lane-owner-note.sh — part of test-automate-next-step.sh (TNS_PARTS / TNS_GROUPS / its
# `pg_want 26-lane-owner-note` line): a note left for a WORKING lane (`automate-lanes.sh lane-note`) is handed to it
# with its next step, and the lane's PR does not merge before that. Live case: run automate-2026-12-17-202218, lane L31,
# 2026-12-24: per_pr + auto_merge went from the finished review to the merge inside one driver call. Every leg
# starts where that call starts: a lane with auto_merge (the gate-eval-merge golden, which merges with no note: LM1)
# reporting its READY drain.
if [ "${BASH_SOURCE[0]}" = "$0" ]; then
  exec "${BASH:-bash}" "$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)/test-automate-next-step.sh" --part 26-lane-owner-note
fi
echo "-- LN. a note to a working lane is read before the lane can merge"
LN_PR=https://github.com/vikashruhilgit/loomwright/pull/555
LN_SHA=eb0e123e1584184cca438b53ed5145da79825acc
LN_READY="{\"drain_result\":\"READY\",\"termination_reason\":\"converged\",\"ready_sha\":\"$LN_SHA\"}"
LN_TEXT=$'Do not touch the parser.\n## Status: done\n"quoted" `tick`'
LN_A=note-20261225T120000Z-0000000a; LN_B=note-20261225T120500Z-0000000b
ln_queue() { # <note id> [text] — a waiting note, as owner-note-queue leaves one
  mkdir -p "$LN_BOX" && jq -n --arg id "$1" --arg r "$CASE_RUN" --arg n "${2:-$LN_TEXT}" \
    '{schema_version: 1, id: $id, run_id: $r, note: $n, at: "2026-12-25T12:00:00Z", via: "lane-note"}' > "$LN_BOX/$1.json"
}
ln_lane() { # the lane at its READY report
  new_scratch "$FIX/gate-eval-merge" || { LEG_MSG="scratch"; return 1; }
  LN_BOX="$CASE_ROOT/.supervisor/inbox/owner-notes"; : > "$CASE_DIR/seams.ln"
  printf '{"lane":"L1","run_id":"%s","parallel":1,"single_lane":true,"auto_merge":true}\n' "$CASE_RUN" > "$CASE_ROOT/.supervisor/lane.json"
}
ln_call() { NC_OUT="$(in_case "$DRIVER" "$CASE_DIR/seams.ln" bash "$DRIVER" "$CASE_RF" --non-interactive --inline-phases "$@" 2>"$CASE_DIR/nc.err")"; NC_RC=$?; NC_ERR="$(cat "$CASE_DIR/nc.err")"; }
ln_at() { [ -f "$LN_BOX/$1/$2.json" ] && [ "$(find "$LN_BOX" -name "$2.json" | grep -c . | tr -d ' ')" = 1 ]; }   # <folder> <id>: there and nowhere else
ln_is_spawn() { # <ids, space-separated> — the owner note step, carrying exactly these notes as untrusted owner input
  printf '%s' "$NC_OUT" | jq -e --arg ids "$1" '.do == "spawn" and .what == "owner note" and ([.owner_notes[].id] | join(" ")) == $ids
    and all(.owner_notes[]; .untrusted == true) and (.push[-1] == ("git push origin HEAD:" + .branch))
    and (.drain_invocation | startswith("/review-pr "))' >/dev/null 2>&1
}
ln_merged() { grep -q "gate-eval: MERGE" "$CASE_RF"; }
ln_why() { LEG_MSG="$1: exit $NC_RC '${NC_OUT:0:260}' ${NC_ERR:0:600} | $(find "$LN_BOX" -type f 2>/dev/null | sed "s|$LN_BOX/||" | tr '\n' ' ')| $(sed -n '/^## Progress/,$p' "$CASE_RF" | tail -n 5 | cut -c1-200 | tr '\n' ';')"; return 1; }
LN_SAME='{"owner_note":{"changed":false,"note":"the parser was not touched"}}'

# LN1: a note between READY and the gate ⇒ no merge; ONE step that hands it over, recorded once, verbatim
leg_ln_hold() {
  local pl
  ln_lane && ln_queue "$LN_A" || return 1
  ln_call --result "$LN_READY"
  ln_is_spawn "$LN_A" && ! ln_merged || { ln_why "want the owner note step, no merge"; return 1; }
  [ "$(printf '%s' "$NC_OUT" | jq -r '.owner_notes[0].note')" = "$LN_TEXT" ] || { ln_why "the note is not verbatim"; return 1; }
  pl="$(grep " owner note $LN_A (untrusted owner input" "$CASE_RF")"
  [ "$(printf '%s' "${pl#*): }" | jq -r . 2>/dev/null)" = "$LN_TEXT" ] && [ "$(grep -c '^## Status: done' "$CASE_RF")" = 0 ] || { ln_why "Progress line '$pl'"; return 1; }
  ln_at handed "$LN_A" && jq -e '.read_at | test("^20[0-9-]+T")' "$LN_BOX/handed/$LN_A.json" >/dev/null || { ln_why "want handed/ with read_at"; return 1; }
}
# LN2: the lane reports no change ⇒ the gate is asked again and merges; the note counts as reported back on
leg_ln_unchanged() {
  leg_ln_hold || return 1
  ln_call --result "$LN_SAME"
  [ "$NC_RC" = 0 ] && ln_merged && ln_at consumed "$LN_A" && grep -q " owner note step: no change to the PR — the parser was not touched" "$CASE_RF" \
    && [ "$(grep -c " owner note $LN_A (" "$CASE_RF")" = 1 ] || { ln_why "want the merge after the lane's answer"; return 1; }
}
# LN3: the PR's head moved ⇒ "no change" is refused; its DRAIN report goes through the checks again before any gate
leg_ln_changed() {
  leg_ln_hold || return 1
  local new=1111111111111111111111111111111111111111 n0
  sed "s/$LN_SHA/$new/g" "$CASE_GH" > "$CASE_GH.t" && mv "$CASE_GH.t" "$CASE_GH"
  printf '0\tpr view %s --json headRefOid\t{"headRefOid":"%s"}\n' "$LN_PR" "$new" >> "$CASE_GH"
  ln_call --result "$LN_SAME"
  [ "$NC_RC" = 2 ] && ! ln_merged && ln_at handed "$LN_A" || { ln_why "a moved head with changed:false must be refused (exit 2)"; return 1; }
  n0="$(grep -c 'validation-gate: ' "$CASE_RF")"
  ln_call --result "{\"review_heal_result\":\"## REVIEW_HEAL_RESULT\\n- schema_version: 2\\n- decision: READY\\n- iterations: 1\\n- issues_fixed: 0\\n- remaining_issues: 0\\n- pr_url: \\\"$LN_PR\\\"\\n- notified: false\\n- rounds: 1\\n- fix_cycles: 0\\n- termination_reason: converged\\n\",\"head_sha\":\"$new\",\"ready_sha\":\"$new\"}"
  in_order "$CASE_RF" "owned drain started (owner note)" "owner note re-drain READY (converged, 1 rounds, 0 fix cycles)" \
    && [ "$(grep -c 'validation-gate: ' "$CASE_RF")" -gt "$n0" ] && ln_at consumed "$LN_A" || { ln_why "want the re-drain line, then the validation gate again"; return 1; }
}
# LN4: a second note arrives during the step ⇒ one more step, with that note only; then the merge
leg_ln_second() {
  leg_ln_hold || return 1
  ln_queue "$LN_B" "and update the docs"
  ln_call --result "$LN_SAME"
  ln_is_spawn "$LN_B" && ! ln_merged && ln_at consumed "$LN_A" && ln_at handed "$LN_B" || { ln_why "want a second step for the second note"; return 1; }
  ln_call --result '{"owner_note":{"changed":false,"note":"docs already say so"}}'
  ln_merged && ln_at consumed "$LN_B" && grep -q "no change to the PR — docs already say so" "$CASE_RF" || { ln_why "want the merge after the second answer"; return 1; }
}
# LN5: a note during a phase ⇒ it rides the next step the lane gets, whatever that step is; a park never takes one
leg_ln_phase() {
  ln_lane && ln_queue "$LN_A" || return 1
  printf '#!/usr/bin/env bash\necho "lane-catchup: conflict — merging origin/main (abcdefabcdef) conflicts in notes.md"\n' > "$CASE_BIN/catchup-conflict"
  chmod +x "$CASE_BIN/catchup-conflict"; printf 'NEXT_STEP_CATCHUP_CMD=%s\n' "$CASE_BIN/catchup-conflict" > "$CASE_DIR/seams.ln"
  ln_call --result "$LN_READY"
  printf '%s' "$NC_OUT" | jq -e --arg id "$LN_A" '.what == "lane catch-up" and [.owner_notes[].id] == [$id]' >/dev/null 2>&1 && ln_at handed "$LN_A" \
    || { ln_why "want the note on the lane's next step"; return 1; }
  ln_queue "$LN_B"
  ln_call --result '{"lane_catchup":{"verdict":"FAIL","note":"the two sides contradict"}}'
  printf '%s' "$NC_OUT" | jq -e '.do == "park" and (has("owner_notes") | not)' >/dev/null 2>&1 && ln_at consumed "$LN_A" && [ -f "$LN_BOX/$LN_B.json" ] \
    && ! grep -q " owner note $LN_B " "$CASE_RF" || { ln_why "a parking lane must leave the note waiting"; return 1; }
}
# LN6: notes that cannot be read ⇒ parked, not merged
leg_ln_unreadable() {
  ln_lane || return 1
  mkdir -p "${LN_BOX%/*}" && : > "$LN_BOX"
  ln_call --result "$LN_READY"
  printf '%s' "$NC_OUT" | jq -e '.do == "park"' >/dev/null 2>&1 && ! ln_merged && grep -q "PARK: owner_notes_unreadable (" "$CASE_RF" || { ln_why "want a park on owner_notes_unreadable"; return 1; }
}
# LN7: a note that lands while the gate is running ⇒ the gate's own refusal takes the same step
leg_ln_race() {
  ln_lane && ln_queue "$LN_A" && mv "$LN_BOX/$LN_A.json" "$CASE_DIR/late.json" || return 1
  mv "$CASE_BIN/gh" "$CASE_BIN/gh.real"
  printf '#!/usr/bin/env bash\ncase "$*" in *"/compare/"*) mv "%s" "%s" 2>/dev/null ;; esac\nexec "%s" "$@"\n' "$CASE_DIR/late.json" "$LN_BOX/$LN_A.json" "$CASE_BIN/gh.real" > "$CASE_BIN/gh"; chmod +x "$CASE_BIN/gh"
  ln_call --result "$LN_READY"
  ln_is_spawn "$LN_A" && ! ln_merged && ln_at handed "$LN_A" || { ln_why "want the owner note step from the gate's refusal"; return 1; }
}
# LN8: the READY report re-sent while the step is pending is a replay: the step re-prints, the note stays open
leg_ln_replay() {
  leg_ln_hold || return 1
  local first="$NC_OUT"
  ln_call --result "$LN_READY"
  [ "$NC_OUT" = "$first" ] && ln_at handed "$LN_A" && ! ln_merged || { ln_why "want the same step re-printed"; return 1; }
  ln_call --result '{"owner_note":{"changed":false}}'
  [ "$NC_RC" = 2 ] && ln_at handed "$LN_A" || { ln_why "an answer with no note line must be refused"; return 1; }
}
# LN9: a file that is no note is set aside and named, and holds nothing
leg_ln_malformed() {
  ln_lane && mkdir -p "$LN_BOX" && printf '{"id":"x"}\n' > "$LN_BOX/$LN_A.json" || return 1
  ln_call --result "$LN_READY"
  ln_merged && ln_at rejected "$LN_A" && grep -q " owner note $LN_A.json rejected — no valid note id" "$CASE_RF" || { ln_why "want it rejected, then the merge"; return 1; }
}
# LN10: the session ends in the step ⇒ its --resume, by the same session or another one, gets the step again; then the merge
ln_resume() { NC_OUT="$(NS_FRESH=1 in_case "$DRIVER" "$CASE_DIR/seams.ln" bash "$DRIVER" --resume "$CASE_ROOT/.supervisor/automate" --run "$CASE_RUN" --session-id "$1" --non-interactive --inline-phases 2>"$CASE_DIR/nc.err")"; NC_RC=$?; NC_ERR="$(cat "$CASE_DIR/nc.err")"; }
# a --resume checks the lane marker: the run becomes <parent>-L1, the marker names its parent and primary
ln_real_lane() {
  local p="$CASE_RUN" ad="$CASE_ROOT/.supervisor/automate" f
  for f in "$ad/$p".*; do sed "s/$p/$p-L1/g" "$f" > "$ad/$p-L1.${f#"$ad/$p".}" && rm -f "$f"; done
  CASE_RUN="$p-L1"; CASE_RF="$ad/$CASE_RUN.md"
  sed "1s/^# Automate Run: .*/# Automate Run: $CASE_RUN — a lane/" "$CASE_RF" > "$CASE_RF.t" && mv "$CASE_RF.t" "$CASE_RF"
  jq --arg r "$CASE_RUN" --arg p "$p" --arg d "$CASE_DIR" '. + {schema_version: 1, run_id: $r, parent_run_id: $p, primary: $d}' "$CASE_ROOT/.supervisor/lane.json" > "$CASE_DIR/lj" && mv "$CASE_DIR/lj" "$CASE_ROOT/.supervisor/lane.json"
}
leg_ln_died() {
  local s
  for s in ln-s1 ln-s2; do
    ln_lane && ln_real_lane && ln_queue "$LN_A" || return 1
    ln_call --session-id ln-s1 --result "$LN_READY"; ln_is_spawn "$LN_A" || { ln_why "setup: want the step"; return 1; }
    # the drain's own durable READY record (this golden starts after ns_drain_result, which writes it)
    awk -v l="- ready_sha: $LN_SHA | ready_at: 2026-10-15T09:53:21Z | termination_reason: converged" '{ print } /^- owned_drain_started: / { print l }' "$CASE_RF" > "$CASE_RF.t" && mv "$CASE_RF.t" "$CASE_RF"
    ln_resume "$s"
    ln_is_spawn "$LN_A" && ! ln_merged && ln_at handed "$LN_A" || { ln_why "resume by $s: want the step again"; return 1; }
    ln_call --session-id "$s" --result "$LN_SAME"
    ln_merged && ln_at consumed "$LN_A" && [ "$(grep -c " owner note $LN_A (" "$CASE_RF")" = 1 ] || { ln_why "resume by $s: want the merge"; return 1; }
  done
}
# LN11: a note a resume's park carried is not handed to each later session again; a park that hands none over says so
leg_ln_park() {
  local s got=""
  ln_lane && ln_real_lane || return 1
  sed 's/^- pause_reason: .*/- pause_reason: escalated/; s/| status: running |/| status: escalated |/; s/^\(- status: \)running/\1escalated/' "$CASE_RF" > "$CASE_RF.t" && mv "$CASE_RF.t" "$CASE_RF"
  ln_queue "$LN_A"
  for s in ln-p1 ln-p2 ln-p3; do ln_resume "$s"; got="$got$(printf '%s' "$NC_OUT" | jq -r '.do + ":" + ([.owner_notes[]?.id] | length | tostring)' 2>/dev/null) "; done
  [ "$got" = "park:1 park:0 park:0 " ] && ln_at handed "$LN_A" || { ln_why "three sessions' resumes read '$got'"; return 1; }
}
leg_ln_park_says() {
  leg_ln_phase || return 1
  printf '%s' "$NC_OUT" | jq -e '.message | endswith("; 1 owner note(s) for this lane not read yet — handed over at its next --resume")' >/dev/null || { ln_why "want the park to name the waiting note"; return 1; }
}
for l in "hold:LN1: a note waiting at the gate holds the merge; the lane gets one step carrying it verbatim, as untrusted input" \
  "unchanged:LN2: … no change to the PR ⇒ the gate is asked again and merges; the note is reported back on, recorded once" \
  "changed:LN3: … a changed head ⇒ 'no change' refused, its drain report goes through the validation gate again" \
  "second:LN4: a second note during that step ⇒ one more step with that note only, then the merge" \
  "phase:LN5: a note during a phase rides the lane's next step; a park leaves a note waiting" \
  "unreadable:LN6: an unreadable note folder ⇒ parked owner_notes_unreadable, never merged" \
  "race:LN7: a note landing while the gate runs ⇒ the gate refuses and the lane gets the same step" \
  "replay:LN8: a replayed report and a malformed answer change nothing; the note stays open" \
  "malformed:LN9: a malformed note file is rejected by name and holds nothing" \
  "died:LN10: the session ends in the step ⇒ its resume gets the step again (same or another session), then the merge" \
  "park:LN11: a note handed over with a resume's park is not handed to every later session again" \
  "park_says:LN12: a park that leaves a note waiting says so"; do
  LEG_MSG=""
  if "leg_ln_${l%%:*}"; then ok "${l#*:}"; else no "${l#*:} — $LEG_MSG"; fi
done
