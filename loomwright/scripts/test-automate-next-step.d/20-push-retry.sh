# test-automate-next-step.d/20-push-retry.sh — part of test-automate-next-step.sh (TNS_PARTS / TNS_GROUPS / its
# `pg_want 20-push-retry` line): RECONCILE's push retry. A drain that ESCALATED only because its fix push was
# refused (escalation_cause push_failed — or a pre-fix `other` park whose drain state file records esc_reason
# push_failed) left a fix commit on the lane's checkout that the PR never received. A --resume whose checkout is on
# the PR's branch with HEAD strictly ahead of the PR head prints ONE `push retry` spawn (the guarded push, then the
# drain's next round) instead of the terminal open-PR park; a denied retry re-parks escalated push_failed; a review
# escalation, or nothing to push, parks exactly as before; a live merge watcher of the PR is never doubled.
# Sourced by the runner; run directly it re-enters the runner for this part alone.
if [ "${BASH_SOURCE[0]}" = "$0" ]; then
  exec "${BASH:-bash}" "$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)/test-automate-next-step.sh" --part 20-push-retry
fi
echo "-- PR. RECONCILE's push retry of a push-denied escalated park"
PRR_PR=https://github.com/vikashruhilgit/loomwright/pull/555
PRR_BR=feature/af39a-sweep
PRR_ITEM=.supervisor/requirements/automate-followups/39a-sweep-and-janitor.md
# prr_setup <cause|-> <ahead: 1|0> — the resume-glob-finalize run, its ## Current item parked escalated with <cause>
# (`-` = no escalation line), the scratch checkout on the PR's branch: commit A (the PR head) and, when <ahead> is 1,
# commit B on top (the unpushed fix). Sets PRR_A PRR_B (PRR_B = PRR_A when not ahead)
prr_setup() {
  local cause="$1" ahead="$2"
  new_scratch "$FIX/resume-glob-finalize" || { LEG_MSG="scratch"; return 1; }
  ( cd "${CASE_ROOT:?}" || exit 1; export HOME="$CASE_HOME" && eval "export $GIT_ENV" \
      && git checkout -q -b "$PRR_BR" && printf 'a\n' > f && git add f && git commit -qm A \
      && if [ "$ahead" = 1 ]; then printf 'b\n' >> f && git commit -qam B; fi ) >/dev/null 2>&1 || { LEG_MSG="git setup"; return 1; }
  PRR_B="$(git -C "$CASE_ROOT" rev-parse HEAD)"; PRR_A="$(git -C "$CASE_ROOT" rev-parse "HEAD~$ahead")"
  printf '0\tpr view %s --json state,mergedAt\t{"state":"OPEN","mergedAt":null}\n0\tpr view %s --json state,headRefOid\t{"state":"OPEN","headRefOid":"%s"}\n0\tpr list --state open *\t[]\n0\tpr list *\t[]\n0\tauth status*\t\n' \
    "$PRR_PR" "$PRR_PR" "$PRR_A" >> "$CASE_GH"
  in_case "$DRIVER" "$R_SEAMS" bash "$H" current-set "$CASE_RF" --item "$PRR_ITEM" --status escalated --pr "$PRR_PR" \
    --branch "$PRR_BR" --pause-reason escalated >/dev/null 2>&1 || { LEG_MSG="current-set seed refused"; return 1; }
  if [ "$cause" != - ]; then
    in_case "$DRIVER" "$R_SEAMS" bash "$H" current-escalation "$CASE_RF" --cause "$cause" >/dev/null 2>&1 \
      || { LEG_MSG="current-escalation --cause $cause refused (the cause enum does not take it)"; return 1; }
  fi
  return 0
}
# prr_watcher — a live stand-in merge watcher of the PR (marker + a process named automate-merge-watch.sh); PRR_WP
prr_watcher() {
  local i=0
  mkdir -p "$CASE_DIR/w"; printf 'while :; do sleep 1; done\n' > "$CASE_DIR/w/automate-merge-watch.sh"
  bash "$CASE_DIR/w/automate-merge-watch.sh" "$CASE_RF" item "$PRR_PR" </dev/null >/dev/null 2>&1 &
  PRR_WP=$!
  while [ "$i" -lt 50 ]; do case "$(ps -ww -p "$PRR_WP" -o command= 2>/dev/null)" in *automate-merge-watch.sh*) break ;; esac; sleep 0.1; i=$((i + 1)); done
  printf 'pid\t%s\npr_url\t%s\nstarted\t2026-10-17T09:00:00Z\n' "$PRR_WP" "$PRR_PR" > "$CASE_ROOT/.supervisor/automate/$P_RUN.merge-watch"
}
prr_kill() { [ -n "${PRR_WP:-}" ] && { kill "$PRR_WP" 2>/dev/null; wait "$PRR_WP" 2>/dev/null; }; PRR_WP=""; }
prr_is_spawn() { printf '%s' "$NC_OUT" | jq -e --arg b "$PRR_BR" --arg l "$PRR_B" --arg h "$PRR_A" \
  '.do == "spawn" and .step == "push-retry" and .what == "push retry" and .branch == $b and .local_sha == $l and .pr_head_sha == $h
   and (.push[-1] == ("git push origin HEAD:" + $b)) and (.drain_invocation | startswith("/review-pr "))' >/dev/null 2>&1; }
prr_is_park() { printf '%s' "$NC_OUT" | jq -e '.do == "park" and .step == "reconcile" and .pause_reason == "escalated"' >/dev/null 2>&1; }
PRR_ESC_DRAIN="$(jq -cn --arg pr "$PRR_PR" '{review_heal_result: ("REVIEW_HEAL_RESULT:\n  schema_version: 2\n  decision: ESCALATED\n  iterations: 1\n  issues_fixed: 0\n  remaining_issues: 1\n  pr_url: \"" + $pr + "\"\n  notified: true\n  rounds: 2\n  max_rounds: 5\n  fix_cycles: 0\n  repeat_check_failure: false\n  unresolved_bot_feedback: false\n  rules_gate: none\n  escalation_cause: findings"), head_sha: "0000000000000000000000000000000000000001"}')"

# PR1: escalated push_failed + HEAD ahead of the PR head + a LIVE watcher ⇒ the push retry spawn (no park, no second
# watcher); its DRAIN report runs the drain's next round to a park — the watcher still not doubled
leg_prr_retry() {
  local drv="$1" w
  prr_setup push_failed 1 || return 1
  prr_watcher
  ns_call "$drv" --start pick --session-id "$P_SID" --non-interactive
  prr_is_spawn || { prr_kill; LEG_MSG="push_failed + ahead ⇒ not the push retry spawn: exit $NC_RC '${NC_OUT:0:220}' ${NC_ERR:0:160}"; return 1; }
  grep -q "^- item: $PRR_ITEM | status: running " "$CASE_RF" && ! grep -q '^- escalation_cause: ' "$CASE_RF" \
    || { prr_kill; LEG_MSG="at the spawn: ## Current is not running / the escalation line stayed: $(sed -n '/^## Current/,/^## Progress/p' "$CASE_RF" | tr '\n' ';')"; return 1; }
  grep -qE "^- [0-9TZ:-]+ push retry: $PRR_PR escalated push_failed \(${PRR_B} ahead of PR head ${PRR_A}; escalation_cause push_failed\) — retrying the push" "$CASE_RF" \
    || { prr_kill; LEG_MSG="no push retry Progress line: $(grep -n 'push retry' "$CASE_RF" | tr '\n' ';')"; return 1; }
  ns_call "$drv" --result "$PRR_ESC_DRAIN"
  w="$(grep -c '^watch ' "$CASE_DIR/rec.log")"
  prr_kill
  printf '%s' "$NC_OUT" | jq -e '.do == "park"' >/dev/null 2>&1 \
    || { LEG_MSG="the re-drain's DRAIN report did not run to a park: exit $NC_RC '${NC_OUT:0:220}' ${NC_ERR:0:200}"; return 1; }
  grep -qE "^- [0-9TZ:-]+ owned drain started \(push retry\) — /review-pr $PRR_PR " "$CASE_RF" \
    && grep -qE "^- [0-9TZ:-]+ push retry re-drain ESCALATED " "$CASE_RF" && grep -q '^- escalation_cause: findings' "$CASE_RF" \
    || { LEG_MSG="re-drain lines / cause missing: $(grep -nE 'drain|escalation_cause' "$CASE_RF" | tail -n 5 | tr '\n' ';')"; return 1; }
  [ "$w" = 0 ] || { LEG_MSG="a second merge watcher was armed ($w watch call(s)) while one was live"; return 1; }
  return 0
}
# PR2: escalated findings (a review escalation) + HEAD ahead ⇒ the open-PR park, exactly as before (no retry)
leg_prr_review_terminal() {
  local drv="$1"
  prr_setup findings 1 || return 1
  ns_call "$drv" --start pick --session-id "$P_SID" --non-interactive
  prr_is_park && ! grep -q 'push retry' "$CASE_RF" \
    || { LEG_MSG="findings ⇒ exit $NC_RC '${NC_OUT:0:200}' ${NC_ERR:0:160}"; return 1; }
  return 0
}
# PR3: the retried push denied again ⇒ re-parked escalated push_failed (sha = the unpushed commit), one line naming
# the refusal, no watcher armed while the live one runs, lock released
leg_prr_denied_again() {
  local drv="$1" w
  prr_setup push_failed 1 || return 1
  prr_watcher
  ns_call "$drv" --start pick --session-id "$P_SID" --non-interactive
  prr_is_spawn || { prr_kill; LEG_MSG="no spawn: '${NC_OUT:0:200}' ${NC_ERR:0:160}"; return 1; }
  ns_call "$drv" --result '{"pushed": false, "push_failed": "finalize_publish_guard: denied — children_unsettled"}'
  w="$(grep -c '^watch ' "$CASE_DIR/rec.log")"
  prr_kill
  printf '%s' "$NC_OUT" | jq -e '.do == "park" and .step == "push-retry" and .pause_reason == "escalated"' >/dev/null 2>&1 \
    || { LEG_MSG="denied again ⇒ exit $NC_RC '${NC_OUT:0:200}' ${NC_ERR:0:160}"; return 1; }
  grep -q "^- item: $PRR_ITEM | status: escalated " "$CASE_RF" && grep -qxF -- "- escalation_cause: push_failed | check: null | run_id: null | attempt: null | sha: $PRR_B" "$CASE_RF" \
    && grep -qE "^- [0-9TZ:-]+ push retry refused: $PRR_PR — finalize_publish_guard: denied — children_unsettled; parked escalated push_failed \(${PRR_B} still unpushed\)" "$CASE_RF" \
    || { LEG_MSG="re-park state: $(sed -n '/^## Current/,/^## Progress/p' "$CASE_RF" | tr '\n' ';') $(grep 'push retry refused' "$CASE_RF")"; return 1; }
  [ "$w" = 0 ] || { LEG_MSG="a second merge watcher was armed at the re-park"; return 1; }
  grep -q "^lock release --owner automate:$P_RUN" "$CASE_DIR/rec.log" || { LEG_MSG="the run lock was not released"; return 1; }
  return 0
}
# PR4: a pre-fix `other` park — retried only when the drain's OWN state file records esc_reason push_failed (not a
# write-seat failure); `other` without that record, or push_failed with nothing ahead, parks as before
leg_prr_legacy_and_nothing() {
  local drv="$1" h sd
  h="$(printf '%s' "$PRR_PR" | shasum | cut -d' ' -f1)"
  prr_setup other 1 || return 1
  sd="$CASE_ROOT/.supervisor/review-heal"; mkdir -p "$sd"
  printf '{"decision":"ESCALATED","esc_reason":"push_failed","esc_mode":"other","esc_detail":"push_failed — finalize_publish_guard denied git push"}\n' > "$sd/$h.next-step.json"
  ns_call "$drv" --start pick --session-id "$P_SID" --non-interactive
  prr_is_spawn || { LEG_MSG="legacy other + drain record push_failed ⇒ not the spawn: '${NC_OUT:0:200}' ${NC_ERR:0:160}"; return 1; }
  prr_setup other 1 || return 1
  sd="$CASE_ROOT/.supervisor/review-heal"; mkdir -p "$sd"
  printf '{"decision":"ESCALATED","esc_reason":"push_failed","esc_mode":"other","esc_detail":"push_failed — write_seat_failed:x — y"}\n' > "$sd/$h.next-step.json"
  ns_call "$drv" --start pick --session-id "$P_SID" --non-interactive
  prr_is_park || { LEG_MSG="legacy write-seat push_failed ⇒ '${NC_OUT:0:200}' (want the park)"; return 1; }
  prr_setup other 1 || return 1
  ns_call "$drv" --start pick --session-id "$P_SID" --non-interactive
  prr_is_park || { LEG_MSG="legacy other, no drain record ⇒ '${NC_OUT:0:200}' (want the park)"; return 1; }
  prr_setup push_failed 0 || return 1
  ns_call "$drv" --start pick --session-id "$P_SID" --non-interactive
  prr_is_park || { LEG_MSG="push_failed with nothing ahead ⇒ '${NC_OUT:0:200}' (want the park)"; return 1; }
  return 0
}
LEG_MSG=""
if leg_prr_retry "$DRIVER"; then ok "PR1: escalated push_failed + HEAD ahead of the PR head ⇒ the push retry spawn (## Current running, one Progress line), its DRAIN report runs the drain's next round to a park; a live watcher is never doubled"
else no "PR1: $LEG_MSG"; fi
LEG_MSG=""
if leg_prr_review_terminal "$DRIVER"; then ok "PR2: a review escalation (findings) with HEAD ahead stays the terminal open-PR park"
else no "PR2: $LEG_MSG"; fi
LEG_MSG=""
if leg_prr_denied_again "$DRIVER"; then ok "PR3: the retried push denied again ⇒ re-parked escalated push_failed (sha = the unpushed commit), the refusal named, no second watcher, lock released"
else no "PR3: $LEG_MSG"; fi
LEG_MSG=""
if leg_prr_legacy_and_nothing "$DRIVER"; then ok "PR4: a pre-fix other park is retried only on the drain's own push_failed record (not a write-seat failure); no record, or nothing ahead ⇒ the park as before"
else no "PR4: $LEG_MSG"; fi

# ---- the check_pending settle (lane L3, PR #1135): the drain's check wait elapsed with a required check still
# running; that check went green at the same head after the park. A resume re-reads the PR's rollup at the recorded
# sha and, when the head is unchanged and every check there is completed and green, re-enters the drain (the
# `settle re-drain` spawn) instead of the terminal park. Pending / red / a moved head ⇒ the park as before.
# prs_setup <rollup json> [head override] — check_pending | check: ci | sha: <A>, checkout on the branch at A
prs_setup() {
  local rollup="$1" head
  prr_setup - 0 || return 1
  head="${2:-$PRR_A}"
  in_case "$DRIVER" "$R_SEAMS" bash "$H" current-escalation "$CASE_RF" --cause check_pending --check ci --sha "$PRR_A" >/dev/null 2>&1 \
    || { LEG_MSG="current-escalation check_pending refused"; return 1; }
  printf '0\tpr view %s --json state,headRefOid,statusCheckRollup\t{"state":"OPEN","headRefOid":"%s","statusCheckRollup":%s}\n' "$PRR_PR" "$head" "$rollup" > "$CASE_DIR/gh.pre"
  cat "$CASE_GH" >> "$CASE_DIR/gh.pre" && mv "$CASE_DIR/gh.pre" "$CASE_GH"
}
PRS_GREEN='[{"name":"ci","status":"COMPLETED","conclusion":"SUCCESS"},{"name":"claude-review","status":"COMPLETED","conclusion":"SUCCESS"},{"context":"legacy","state":"SUCCESS"}]'
PRS_PEND='[{"name":"ci","status":"IN_PROGRESS","conclusion":""},{"name":"claude-review","status":"COMPLETED","conclusion":"SUCCESS"}]'
PRS_RED='[{"name":"ci","status":"COMPLETED","conclusion":"SUCCESS"},{"name":"static","status":"COMPLETED","conclusion":"FAILURE"}]'
prs_is_spawn() { printf '%s' "$NC_OUT" | jq -e --arg h "$PRR_A" '.do == "spawn" and .step == "settle" and .what == "settle re-drain"
  and .head_sha == $h and (.drain_invocation | startswith("/review-pr "))' >/dev/null 2>&1; }
# PS1: green at the unchanged head + a live watcher ⇒ the settle re-drain spawn; its READY DRAIN report runs to a
# park through GATE (the re-drain lines pinned), no second watcher
leg_prs_settle() {
  local drv="$1" w rd
  prs_setup "$PRS_GREEN" || return 1
  prr_watcher
  ns_call "$drv" --start pick --session-id "$P_SID" --non-interactive
  prs_is_spawn || { prr_kill; LEG_MSG="green ⇒ not the settle spawn: exit $NC_RC '${NC_OUT:0:220}' ${NC_ERR:0:160}"; return 1; }
  grep -q "^- item: $PRR_ITEM | status: running " "$CASE_RF" && ! grep -q '^- escalation_cause: ' "$CASE_RF" \
    && grep -qE "^- [0-9TZ:-]+ settle: $PRR_PR escalated check_pending \(ci\) — every check at ${PRR_A} is completed and green; re-entering the drain" "$CASE_RF" \
    || { prr_kill; LEG_MSG="at the spawn: $(sed -n '/^## Current/,/^## Progress/p' "$CASE_RF" | tr '\n' ';') $(grep 'settle:' "$CASE_RF")"; return 1; }
  rd="$(jq -cn --arg pr "$PRR_PR" --arg h "$PRR_A" '{review_heal_result: ("REVIEW_HEAL_RESULT:\n  schema_version: 2\n  decision: READY\n  iterations: 1\n  issues_fixed: 0\n  remaining_issues: 0\n  pr_url: \"" + $pr + "\"\n  notified: true\n  rounds: 3\n  max_rounds: 5\n  fix_cycles: 0\n  repeat_check_failure: false\n  unresolved_bot_feedback: false\n  termination_reason: converged\n  rules_gate: none"), head_sha: $h, ready_sha: $h}')"
  ns_call "$drv" --result "$rd"
  w="$(grep -c '^watch ' "$CASE_DIR/rec.log")"
  prr_kill
  printf '%s' "$NC_OUT" | jq -e '.do == "park"' >/dev/null 2>&1 \
    || { LEG_MSG="the settle re-drain's report did not reach a park: exit $NC_RC '${NC_OUT:0:220}' ${NC_ERR:0:200}"; return 1; }
  grep -qE "^- [0-9TZ:-]+ owned drain started \(settle re-drain\) — /review-pr $PRR_PR " "$CASE_RF" \
    && grep -qE "^- [0-9TZ:-]+ settle re-drain READY \(converged" "$CASE_RF" \
    || { LEG_MSG="settle re-drain lines missing: $(grep -nE 'drain' "$CASE_RF" | tail -n 4 | tr '\n' ';')"; return 1; }
  [ "$w" = 0 ] || { LEG_MSG="a second merge watcher was armed ($w)"; return 1; }
  return 0
}
# PS2: still pending, a red other check, or a head that moved past the recorded sha ⇒ the terminal park as before
leg_prs_terminal() {
  local drv="$1" c
  for c in pend red moved; do
    case "$c" in
      pend) prs_setup "$PRS_PEND" || return 1 ;;
      red) prs_setup "$PRS_RED" || return 1 ;;
      moved) prs_setup "$PRS_GREEN" 0123456789abcdef0123456789abcdef01234567 || return 1 ;;
    esac
    ns_call "$drv" --start pick --session-id "$P_SID" --non-interactive
    prr_is_park && ! grep -q ' settle: ' "$CASE_RF" || { LEG_MSG="$c ⇒ '${NC_OUT:0:200}' ${NC_ERR:0:120} (want the park)"; return 1; }
  done
  return 0
}
LEG_MSG=""
if leg_prs_settle "$DRIVER"; then ok "PS1: escalated check_pending, every check green at the unchanged head ⇒ the settle re-drain spawn, its READY report runs through GATE to a park; a live watcher is never doubled"
else no "PS1: $LEG_MSG"; fi
LEG_MSG=""
if leg_prs_terminal "$DRIVER"; then ok "PS2: check_pending still pending, another check red, or the head moved ⇒ the terminal park as before"
else no "PS2: $LEG_MSG"; fi

# ---- the settle at a MOVED head (lane L1, PR #1130): escalated check_pending at sha A; the lane then merged main and
# pushed B, and the drain's own state file records READY at B. A resume re-reads the PR now: head still B, MERGEABLE,
# every check green ⇒ that READY goes to GATE (no re-drain spawn) and the item parks as after any READY drain. A READY
# at B with the head now C, a red check, a PR that is not MERGEABLE, or a state that is not READY ⇒ the park as before.
# psm_setup <rollup json> [pr head] [mergeable] [drain decision] — check_pending | check: ci | sha: A, checkout at B
psm_setup() {
  local rollup="$1" head mg="${3:-MERGEABLE}" dec="${4:-READY}" hash f
  prr_setup - 1 || return 1
  head="${2:-$PRR_B}"
  # PSM_CAUSE / PSM_CHECK (default check_pending / ci; PSM_CHECK=null writes the line with `check: null`)
  local cz="${PSM_CAUSE:-check_pending}" ck="${PSM_CHECK:-ci}" ca
  ca=(--cause "$cz" --sha "$PRR_A"); [ "$ck" = null ] || ca+=(--check "$ck")
  in_case "$DRIVER" "$R_SEAMS" bash "$H" current-escalation "$CASE_RF" "${ca[@]}" >/dev/null 2>&1 \
    || { LEG_MSG="current-escalation $cz refused"; return 1; }
  mkdir -p "$CASE_ROOT/${PRR_ITEM%/*}"; printf '# 39a sweep\n\n## Acceptance Criteria\n- [ ] the sweep runs\n' > "$CASE_ROOT/$PRR_ITEM"
  hash="$(printf '%s' "$PRR_PR" | shasum | cut -d' ' -f1)"
  mkdir -p "$CASE_ROOT/.supervisor/review-heal"; f="$CASE_ROOT/.supervisor/review-heal/$hash.next-step.json"
  jq -cn --arg d "$dec" --arg h "$PRR_B" --arg pr "$PRR_PR" '{decision: $d, head_sha: $h, result_text: ("```yaml\nREVIEW_HEAL_RESULT:\n  schema_version: 2\n  decision: " + $d + "\n  iterations: 2\n  issues_fixed: 0\n  remaining_issues: 0\n  pr_url: \"" + $pr + "\"\n  notified: true\n  rounds: 2\n  max_rounds: 5\n  fix_cycles: 0\n  repeat_check_failure: false\n  unresolved_bot_feedback: false\n  termination_reason: converged\n  rules_gate: none\n```")}' > "$f"
  printf '0\tpr view %s --json state,headRefOid,mergeable,statusCheckRollup\t{"state":"OPEN","headRefOid":"%s","mergeable":"%s","statusCheckRollup":%s}\n' \
    "$PRR_PR" "$head" "$mg" "$rollup" > "$CASE_DIR/gh.pre"
  cat "$CASE_GH" >> "$CASE_DIR/gh.pre" && mv "$CASE_DIR/gh.pre" "$CASE_GH"
}
# PS3: READY at the moved head B, every check green, MERGEABLE ⇒ no spawn: the settle line, the settle re-drain lines
# at B, ready_sha B, and GATE's awaiting_merge park — the escalation line gone
leg_psm_settle() {
  local drv="$1"
  psm_setup "$PRS_GREEN" || return 1
  ns_call "$drv" --start pick --session-id "$P_SID" --non-interactive
  printf '%s' "$NC_OUT" | jq -e '.do == "park"' >/dev/null 2>&1 && ! printf '%s' "$NC_OUT" | jq -e '.do == "spawn"' >/dev/null 2>&1 \
    || { LEG_MSG="READY at the moved head ⇒ not a park: exit $NC_RC '${NC_OUT:0:240}' ${NC_ERR:0:200}"; return 1; }
  grep -qE "^- [0-9TZ:-]+ settle: $PRR_PR escalated check_pending \(ci\) at ${PRR_A}; the head moved to ${PRR_B}, where the drain's own state records READY" "$CASE_RF" \
    && grep -qE "^- [0-9TZ:-]+ owned drain started \(settle re-drain\) — /review-pr $PRR_PR .* @ ${PRR_B}$" "$CASE_RF" \
    && grep -qE "^- [0-9TZ:-]+ settle re-drain READY \(converged" "$CASE_RF" \
    && grep -q "^- ready_sha: ${PRR_B} " "$CASE_RF" \
    || { LEG_MSG="settle lines missing: $(grep -nE 'settle|drain|ready_sha' "$CASE_RF" | tail -n 6 | tr '\n' ';')"; return 1; }
  grep -q "^- item: $PRR_ITEM | status: awaiting_merge " "$CASE_RF" && ! grep -q '^- escalation_cause: ' "$CASE_RF" \
    || { LEG_MSG="not parked awaiting_merge / escalation kept: $(sed -n '/^## Current/,/^## Progress/p' "$CASE_RF" | tr '\n' ';')"; return 1; }
  return 0
}
# PS4: the same in an N > 1 lane ⇒ GATE's lane rule parks ready_for_release (what wave-build needs)
leg_psm_lane() {
  local drv="$1"
  psm_setup "$PRS_GREEN" || return 1
  printf '{"parallel": 2}\n' > "$CASE_ROOT/.supervisor/lane.json"
  f_claude 1   # a lane runs fresh phases: phase-guard reads this `claude` stub's --help, never the host's own claude
  NS_FRESH=1 ns_call "$drv" --start pick --session-id "$P_SID" --non-interactive
  grep -q "^- item: $PRR_ITEM | status: ready_for_release " "$CASE_RF" && grep -qE "^- [0-9TZ:-]+ settle re-drain READY " "$CASE_RF" \
    || { LEG_MSG="lane ⇒ not ready_for_release: exit $NC_RC '${NC_OUT:0:200}' ${NC_ERR:0:200} $(sed -n '/^## Current/,/^## Progress/p' "$CASE_RF" | tr '\n' ';')"; return 1; }
  return 0
}
# PS5: READY at B but the head is now C, a red check at B, B not MERGEABLE, or the drain state not READY ⇒ the
# terminal park as before: no settle line, the escalation kept
leg_psm_terminal() {
  local drv="$1" c
  for c in head-c red conflicting escalated; do
    case "$c" in
      head-c) psm_setup "$PRS_GREEN" 0123456789abcdef0123456789abcdef01234567 || return 1 ;;
      red) psm_setup "$PRS_RED" || return 1 ;;
      conflicting) psm_setup "$PRS_GREEN" "" CONFLICTING || return 1 ;;
      escalated) psm_setup "$PRS_GREEN" "" MERGEABLE ESCALATED || return 1 ;;
    esac
    ns_call "$drv" --start pick --session-id "$P_SID" --non-interactive
    prr_is_park && ! grep -q ' settle: ' "$CASE_RF" && grep -q '^- escalation_cause: check_pending ' "$CASE_RF" \
      || { LEG_MSG="$c ⇒ '${NC_OUT:0:200}' ${NC_ERR:0:120} (want the escalated park)"; return 1; }
  done
  return 0
}
# PS6: the other head-tied causes and an escalation line with `check: null` (the rollup filter's no-named-check
# branch) — check_red with a named check settles; check_red_unrelated with check: null settles; check: null with a
# red rollup does not (the escalation kept, no settle line)
leg_psm_causes() {
  local drv="$1" c cz ck rollup want
  for c in red-named unrelated-null null-red; do
    case "$c" in
      red-named) cz=check_red; ck=ci; rollup="$PRS_GREEN"; want=settle ;;
      unrelated-null) cz=check_red_unrelated; ck=null; rollup="$PRS_GREEN"; want=settle ;;
      null-red) cz=check_red_unrelated; ck=null; rollup="$PRS_RED"; want=park ;;
    esac
    PSM_CAUSE="$cz" PSM_CHECK="$ck" psm_setup "$rollup" || return 1
    grep -q "^- escalation_cause: $cz | check: $ck | " "$CASE_RF" \
      || { LEG_MSG="$c: the seeded escalation line is not '$cz | check: $ck': $(grep escalation_cause "$CASE_RF")"; return 1; }
    ns_call "$drv" --start pick --session-id "$P_SID" --non-interactive
    if [ "$want" = settle ]; then
      grep -qE "^- [0-9TZ:-]+ settle: $PRR_PR escalated $cz \($ck\) at ${PRR_A}; the head moved to ${PRR_B}" "$CASE_RF" \
        && grep -qE "^- [0-9TZ:-]+ settle re-drain READY \(converged" "$CASE_RF" \
        && grep -q "^- item: $PRR_ITEM | status: awaiting_merge " "$CASE_RF" && ! grep -q '^- escalation_cause: ' "$CASE_RF" \
        || { LEG_MSG="$c ⇒ not settled to awaiting_merge: exit $NC_RC '${NC_OUT:0:200}' ${NC_ERR:0:160} $(grep -nE 'settle|escalation_cause|status:' "$CASE_RF" | tr '\n' ';')"; return 1; }
    else
      prr_is_park && ! grep -q ' settle: ' "$CASE_RF" && grep -q "^- escalation_cause: $cz " "$CASE_RF" \
        || { LEG_MSG="$c ⇒ '${NC_OUT:0:200}' ${NC_ERR:0:120} (want the escalated park)"; return 1; }
    fi
  done
  return 0
}
LEG_MSG=""
if leg_psm_settle "$DRIVER"; then ok "PS3: escalated check_pending at A, head moved to B with the drain's READY at B, MERGEABLE, every check green ⇒ that READY runs through GATE to the awaiting_merge park, no re-drain spawn"
else no "PS3: $LEG_MSG"; fi
LEG_MSG=""
if leg_psm_lane "$DRIVER"; then ok "PS4: the same in an N > 1 lane ⇒ parked ready_for_release"
else no "PS4: $LEG_MSG"; fi
LEG_MSG=""
if leg_psm_terminal "$DRIVER"; then ok "PS5: READY at B but the head now C, a red check, not MERGEABLE, or the drain state not READY ⇒ the escalated park as before"
else no "PS5: $LEG_MSG"; fi
LEG_MSG=""
if leg_psm_causes "$DRIVER"; then ok "PS6: check_red with a named check and check_red_unrelated with check: null settle at the moved head; check: null with a red rollup keeps the escalated park"
else no "PS6: $LEG_MSG"; fi

# ---- the settle at a MOVED head with NO drain there (lane L6, PR #1155): escalated check_pending at sha A (the
# drain's own state ESCALATED at A, esc_reason check_wait_elapsed); the owner then merged main into the branch and
# pushed B. No drain has run at B, so neither settle above matches. A resume re-reads the PR: head B, a descendant of
# A, the checkout at B, MERGEABLE, every check green ⇒ the `settle re-drain` spawn at B (the drain decides READY;
# nothing is declared here). A rewrite, an unpushed HEAD, a conflict, a pending / red / empty rollup, a status that
# is not escalated or a cause that is not head-tied ⇒ not this settle; READY recorded at B ⇒ settle-ready instead.
# pmv_setup <mode> — modes: l6 (the live shape) rewrite unpushed conflicting pend red empty running cause ready-at-b
pmv_setup() {
  local mode="$1" rollup="$PRS_GREEN" mg=MERGEABLE cz=check_pending hash f head ca
  prr_setup - 1 || return 1
  case "$mode" in
    rewrite) ( cd "$CASE_ROOT" && export HOME="$CASE_HOME" && eval "export $GIT_ENV" && git checkout -q --orphan pmv-rw \
                 && git commit -qm rewritten && git branch -q -f "$PRR_BR" pmv-rw && git checkout -q "$PRR_BR" ) >/dev/null 2>&1 \
               || { LEG_MSG="rewrite setup"; return 1; }
             PRR_B="$(git -C "$CASE_ROOT" rev-parse HEAD)" ;;
    conflicting) mg=CONFLICTING ;;
    pend) rollup="$PRS_PEND" ;;
    red) rollup="$PRS_RED" ;;
    empty) rollup='[]' ;;
    cause) cz=findings ;;
  esac
  head="$PRR_B"
  if [ "$mode" = unpushed ]; then
    ( cd "$CASE_ROOT" && export HOME="$CASE_HOME" && eval "export $GIT_ENV" && printf 'c\n' >> f && git commit -qam C ) >/dev/null 2>&1 \
      || { LEG_MSG="unpushed setup"; return 1; }
  fi
  if [ "$mode" = running ]; then
    in_case "$DRIVER" "$R_SEAMS" bash "$H" current-set "$CASE_RF" --item "$PRR_ITEM" --status awaiting_merge --pr "$PRR_PR" \
      --branch "$PRR_BR" --pause-reason awaiting_merge >/dev/null 2>&1 || { LEG_MSG="current-set awaiting_merge refused"; return 1; }
  fi
  # every mode carries a check and a sha, so each case is refused by its own guard alone; `empty` records no
  # named check (check: null), so the empty-rollup guard is the one that refuses it, not the missing `ci` entry
  ca=(--cause "$cz" --sha "$PRR_A"); [ "$mode" = empty ] || ca+=(--check ci)
  in_case "$DRIVER" "$R_SEAMS" bash "$H" current-escalation "$CASE_RF" "${ca[@]}" >/dev/null 2>&1 \
    || { LEG_MSG="current-escalation $cz refused"; return 1; }
  mkdir -p "$CASE_ROOT/${PRR_ITEM%/*}"; printf '# 39a sweep\n\n## Acceptance Criteria\n- [ ] the sweep runs\n' > "$CASE_ROOT/$PRR_ITEM"
  hash="$(printf '%s' "$PRR_PR" | shasum | cut -d' ' -f1)"
  mkdir -p "$CASE_ROOT/.supervisor/review-heal"; f="$CASE_ROOT/.supervisor/review-heal/$hash.next-step.json"
  if [ "$mode" = ready-at-b ]; then
    jq -cn --arg h "$PRR_B" --arg pr "$PRR_PR" '{decision: "READY", head_sha: $h, result_text: ("REVIEW_HEAL_RESULT:\n  schema_version: 2\n  decision: READY\n  iterations: 2\n  issues_fixed: 0\n  remaining_issues: 0\n  pr_url: \"" + $pr + "\"\n  notified: true\n  rounds: 2\n  max_rounds: 5\n  fix_cycles: 0\n  repeat_check_failure: false\n  unresolved_bot_feedback: false\n  termination_reason: converged\n  rules_gate: none")}' > "$f"
  else
    jq -cn --arg h "$PRR_A" '{decision: "ESCALATED", esc_reason: "check_wait_elapsed", head_sha: $h}' > "$f"
  fi
  printf '0\tpr view %s --json state,headRefOid,mergeable,statusCheckRollup\t{"state":"OPEN","headRefOid":"%s","mergeable":"%s","statusCheckRollup":%s}\n' \
    "$PRR_PR" "$head" "$mg" "$rollup" > "$CASE_DIR/gh.pre"
  cat "$CASE_GH" >> "$CASE_DIR/gh.pre" && mv "$CASE_DIR/gh.pre" "$CASE_GH"
}
# PS7: L6's exact shape ⇒ the settle re-drain spawn at B, ## Current running, ONE settle line naming the move; its
# READY DRAIN report runs through GATE to the awaiting_merge park with ready_sha B
leg_pmv_settle() {
  local drv="$1" rd
  pmv_setup l6 || return 1
  ns_call "$drv" --start pick --session-id "$P_SID" --non-interactive
  printf '%s' "$NC_OUT" | jq -e --arg h "$PRR_B" '.do == "spawn" and .step == "settle" and .what == "settle re-drain"
    and .head_sha == $h and (.drain_invocation | startswith("/review-pr "))' >/dev/null 2>&1 \
    || { LEG_MSG="L6 shape ⇒ not the settle spawn at B: exit $NC_RC '${NC_OUT:0:240}' ${NC_ERR:0:200}"; return 1; }
  grep -q "^- item: $PRR_ITEM | status: running " "$CASE_RF" && ! grep -q '^- escalation_cause: ' "$CASE_RF" \
    && [ "$(grep -c ' settle: ' "$CASE_RF")" = 1 ] \
    && grep -qE "^- [0-9TZ:-]+ settle: $PRR_PR escalated check_pending \(ci\) at ${PRR_A}; the head moved to ${PRR_B} \(owner fix\), MERGEABLE and every check completed and green — re-entering the drain at ${PRR_B}$" "$CASE_RF" \
    || { LEG_MSG="at the spawn: $(sed -n '/^## Current/,/^## Progress/p' "$CASE_RF" | tr '\n' ';') $(grep 'settle:' "$CASE_RF")"; return 1; }
  rd="$(jq -cn --arg pr "$PRR_PR" --arg h "$PRR_B" '{review_heal_result: ("REVIEW_HEAL_RESULT:\n  schema_version: 2\n  decision: READY\n  iterations: 1\n  issues_fixed: 0\n  remaining_issues: 0\n  pr_url: \"" + $pr + "\"\n  notified: true\n  rounds: 3\n  max_rounds: 5\n  fix_cycles: 0\n  repeat_check_failure: false\n  unresolved_bot_feedback: false\n  termination_reason: converged\n  rules_gate: none"), head_sha: $h, ready_sha: $h}')"
  ns_call "$drv" --result "$rd"
  printf '%s' "$NC_OUT" | jq -e '.do == "park"' >/dev/null 2>&1 \
    || { LEG_MSG="the settle re-drain's report did not reach a park: exit $NC_RC '${NC_OUT:0:220}' ${NC_ERR:0:200}"; return 1; }
  grep -qE "^- [0-9TZ:-]+ owned drain started \(settle re-drain\) — /review-pr $PRR_PR .* @ ${PRR_B}$" "$CASE_RF" \
    && grep -qE "^- [0-9TZ:-]+ settle re-drain READY \(converged" "$CASE_RF" && grep -q "^- ready_sha: ${PRR_B} " "$CASE_RF" \
    && grep -q "^- item: $PRR_ITEM | status: awaiting_merge " "$CASE_RF" \
    || { LEG_MSG="after the report: $(grep -nE 'settle|drain|ready_sha|status:' "$CASE_RF" | tail -n 6 | tr '\n' ';')"; return 1; }
  return 0
}
# PS8: each guard ⇒ not this settle — no spawn, no settle line; escalated ⇒ the escalated open-PR park with the cause
# kept; awaiting_merge ⇒ no settle; READY recorded at B ⇒ settle-ready (no spawn, its own READY line)
leg_pmv_guards() {
  local drv="$1" c
  for c in rewrite unpushed conflicting pend red empty running cause ready-at-b; do
    pmv_setup "$c" || return 1
    ns_call "$drv" --start pick --session-id "$P_SID" --non-interactive
    ! printf '%s' "$NC_OUT" | jq -e '.do == "spawn"' >/dev/null 2>&1 \
      || { LEG_MSG="$c ⇒ a spawn: '${NC_OUT:0:200}'"; return 1; }
    case "$c" in
      ready-at-b)
        grep -qE "^- [0-9TZ:-]+ settle: $PRR_PR escalated check_pending \(ci\) at ${PRR_A}; the head moved to ${PRR_B}, where the drain's own state records READY" "$CASE_RF" \
          && ! grep -q '(owner fix)' "$CASE_RF" \
          || { LEG_MSG="$c ⇒ not settle-ready: exit $NC_RC '${NC_OUT:0:200}' $(grep 'settle:' "$CASE_RF")"; return 1; } ;;
      running)
        ! grep -q ' settle: ' "$CASE_RF" || { LEG_MSG="$c ⇒ a settle line: $(grep 'settle:' "$CASE_RF")"; return 1; } ;;
      cause)
        prr_is_park && ! grep -q ' settle: ' "$CASE_RF" && grep -q '^- escalation_cause: findings' "$CASE_RF" \
          || { LEG_MSG="$c ⇒ '${NC_OUT:0:200}' ${NC_ERR:0:120} (want the escalated park)"; return 1; } ;;
      *)
        prr_is_park && ! grep -q ' settle: ' "$CASE_RF" && grep -q '^- escalation_cause: check_pending ' "$CASE_RF" \
          || { LEG_MSG="$c ⇒ '${NC_OUT:0:200}' ${NC_ERR:0:120} (want the escalated park)"; return 1; } ;;
    esac
  done
  return 0
}
LEG_MSG=""
if leg_pmv_settle "$DRIVER"; then ok "PS7: escalated check_pending at A, the owner moved the head to B (A its ancestor) with no drain at B, MERGEABLE, every check green ⇒ the settle re-drain spawn at B, its READY report through GATE to the park"
else no "PS7: $LEG_MSG"; fi
LEG_MSG=""
if leg_pmv_guards "$DRIVER"; then ok "PS8: a rewrite, an unpushed HEAD, CONFLICTING, pending / red / empty rollup, a status not escalated or a cause not head-tied ⇒ no settle; READY at B ⇒ settle-ready"
else no "PS8: $LEG_MSG"; fi

# PS9: the moved settle's sidecar keys never label a LATER settle. The settle step deletes settle_moved / settle_from
# once its line is written (asserted right after the spawn); the re-drain then ESCALATED and the item re-parked
# check_pending at B itself; the next pick at the unchanged head ⇒ the plain settle line, never a second "(owner fix)"
leg_pmv_stale() {
  local drv="$1" sc ed
  pmv_setup l6 || return 1
  ns_call "$drv" --start pick --session-id "$P_SID" --non-interactive
  printf '%s' "$NC_OUT" | jq -e '.do == "spawn" and .step == "settle"' >/dev/null 2>&1 || { LEG_MSG="no first settle spawn: '${NC_OUT:0:200}'"; return 1; }
  sc="$CASE_ROOT/.supervisor/automate/$P_RUN.next-step.json"
  jq -e 'has("settle_moved") or has("settle_from") | not' "$sc" >/dev/null 2>&1 \
    || { LEG_MSG="the moved settle's keys outlived its line: $(jq -c '{settle_moved, settle_from}' "$sc" 2>&1)"; return 1; }
  ed="$(jq -cn --arg pr "$PRR_PR" --arg h "$PRR_B" '{review_heal_result: ("REVIEW_HEAL_RESULT:\n  schema_version: 2\n  decision: ESCALATED\n  iterations: 1\n  issues_fixed: 0\n  remaining_issues: 1\n  pr_url: \"" + $pr + "\"\n  notified: true\n  rounds: 2\n  max_rounds: 5\n  fix_cycles: 0\n  repeat_check_failure: false\n  unresolved_bot_feedback: false\n  rules_gate: none\n  escalation_cause: findings"), head_sha: $h}')"
  ns_call "$drv" --result "$ed"
  printf '%s' "$NC_OUT" | jq -e '.do == "park"' >/dev/null 2>&1 || { LEG_MSG="the ESCALATED re-drain did not park: '${NC_OUT:0:200}' ${NC_ERR:0:160}"; return 1; }
  [ "$(grep -c '(owner fix)' "$CASE_RF")" = 1 ] || { LEG_MSG="precondition: no moved settle line recorded"; return 1; }
  in_case "$DRIVER" "$R_SEAMS" bash "$H" current-escalation "$CASE_RF" --cause check_pending --check ci --sha "$PRR_B" >/dev/null 2>&1 \
    || { LEG_MSG="re-seed check_pending at B refused"; return 1; }
  printf '0\tpr view %s --json state,headRefOid,statusCheckRollup\t{"state":"OPEN","headRefOid":"%s","statusCheckRollup":%s}\n' "$PRR_PR" "$PRR_B" "$PRS_GREEN" > "$CASE_DIR/gh.pre"
  cat "$CASE_GH" >> "$CASE_DIR/gh.pre" && mv "$CASE_DIR/gh.pre" "$CASE_GH"
  ns_call "$drv" --start pick --session-id "$P_SID" --non-interactive
  printf '%s' "$NC_OUT" | jq -e --arg h "$PRR_B" '.do == "spawn" and .step == "settle" and .head_sha == $h' >/dev/null 2>&1 \
    || { LEG_MSG="the later settle at B is not a settle spawn: exit $NC_RC '${NC_OUT:0:200}' ${NC_ERR:0:160}"; return 1; }
  [ "$(grep -c '(owner fix)' "$CASE_RF")" = 1 ] \
    && grep -qE "^- [0-9TZ:-]+ settle: $PRR_PR escalated check_pending \(ci\) — every check at ${PRR_B} is completed and green; re-entering the drain" "$CASE_RF" \
    || { LEG_MSG="the later settle was mislabeled: $(grep ' settle: ' "$CASE_RF" | tr '\n' ';')"; return 1; }
  return 0
}
LEG_MSG=""
if leg_pmv_stale "$DRIVER"; then ok "PS9: a later plain settle at the same head, in the same session, writes the plain settle line — the moved settle's keys never relabel it"
else no "PS9: $LEG_MSG"; fi

# ---- the push retry through the REAL publish guard (lane L1, PR #1130): the lane's Supervisor run still reads
# running, so the guard gates the retried push and wants a finalize-gate marker for that run's plugin session at
# HEAD. The spawn's push lines are run here exactly as the model runs them — each one first through the real
# PreToolUse[Bash] guard (guard-finalize-publish.sh on a hook payload), then as a plain command; only the network
# is stubbed (origin is a local bare repo). A spawn whose push list writes no marker is denied by the guard.
PRG_SID=sup-prg-live
# prg_live <settled|unsettled|-> — a live Supervisor run at the case root on the PR's branch (`-` = no run: the
# guard is inert), its session log settled (one child with a terminal row) or not (a child with none); origin =
# a bare repo holding commit A as the PR's branch
prg_live() {
  local mode="$1"
  git init -q --bare "$CASE_DIR/origin.git" && git -C "$CASE_ROOT" remote add origin "$CASE_DIR/origin.git" \
    && ( cd "$CASE_ROOT" && export HOME="$CASE_HOME" && eval "export $GIT_ENV" && git push -q origin "$PRR_A:refs/heads/$PRR_BR" ) >/dev/null 2>&1 \
    || { LEG_MSG="origin setup"; return 1; }
  [ "$mode" = - ] && return 0
  mkdir -p "$CASE_ROOT/.supervisor/logs"
  printf '# State\n\n## Session\n- session_id: %s\n- status: running\n- branch: %s\n' "$PRG_SID" "$PRR_BR" > "$CASE_ROOT/.supervisor/state.md"
  # the log is the PARKING session's (its owner cc-parking); the resume below is a different Claude Code session
  printf '{"event":"session_start","session_id":"%s","cc_session_id":"cc-parking"}\n{"event":"agent_identity","agent_id":"c1"}\n' "$PRG_SID" > "$CASE_ROOT/.supervisor/logs/$PRG_SID.jsonl"
  [ "$mode" = settled ] && printf '{"event":"agent_lifecycle","state":"ended","agent_id":"c1","seam":"subagent_stop"}\n' >> "$CASE_ROOT/.supervisor/logs/$PRG_SID.jsonl"
  return 0
}
# prg_fresh — the resume runs from a FRESH session: no finalize-gate marker, no guard state and no session log of
# its own on disk (only the parking run's state.md + log); the driver call and the hook payload carry ids the
# parking session never used (PRG_RESUME_SID / cc-lane-resume ≠ cc-parking)
PRG_RESUME_SID=sess-fresh-resume
prg_fresh() {
  local f
  for f in "$CASE_ROOT"/.supervisor/logs/*.finalize-gate "$CASE_ROOT"/.supervisor/logs/cc-lane-resume.jsonl \
      "$CASE_ROOT"/.supervisor/logs/"$PRG_RESUME_SID".jsonl "$CASE_ROOT/.supervisor/guard"; do
    [ -e "$f" ] && { LEG_MSG="not a fresh session: $f exists before the resume"; return 1; }
  done
  return 0
}
# prg_run_push — run the spawn's push list in order, each line through the real guard hook first. Sets PRG_REFUSED
# (the refusing line + its output, one line; empty when every line ran) and PRG_LINES (the lines run)
prg_run_push() {
  local n i line pl o rc
  PRG_REFUSED=""; PRG_LINES=""
  n="$(printf '%s' "$NC_OUT" | jq -r '.push | length' 2>/dev/null)"; case "$n" in ''|*[!0-9]*) PRG_REFUSED="no push list"; return 1 ;; esac
  i=0
  while [ "$i" -lt "$n" ]; do
    line="$(printf '%s' "$NC_OUT" | jq -r --argjson i "$i" '.push[$i]')"; i=$((i + 1))
    pl="$CASE_DIR/payload.$i.json"
    jq -cn --arg c "$line" --arg d "$CASE_ROOT" '{session_id: "cc-lane-resume", hook_event_name: "PreToolUse", tool_name: "Bash", tool_input: {command: $c}, cwd: $d}' > "$pl"
    o="$(in_case "$DRIVER" "$R_SEAMS" env -u LOOMWRIGHT_HOST_MODE CLAUDE_PROJECT_DIR="$CASE_ROOT" bash -c 'bash "$1" < "$2"' _ "$HERE/guard-finalize-publish.sh" "$pl" 2>&1)"; rc=$?
    [ "$rc" = 0 ] || { PRG_REFUSED="$line — denied by PreToolUse finalize_publish_guard: $(printf '%s' "$o" | tr '\n' ' ' | cut -c1-300)"; return 1; }
    o="$(in_case "$DRIVER" "$R_SEAMS" env -u LOOMWRIGHT_HOST_MODE CLAUDE_PROJECT_DIR="$CASE_ROOT" bash -c "$line" 2>&1)"; rc=$?
    PRG_LINES="$PRG_LINES$line$NL_PRG"
    [ "$rc" = 0 ] || { PRG_REFUSED="$line — exit $rc: $(printf '%s' "$o" | tr '\n' ' ' | cut -c1-300)"; return 1; }
  done
  return 0
}
NL_PRG='
'
prg_origin_head() { git -C "$CASE_DIR/origin.git" rev-parse -q --verify "refs/heads/$PRR_BR" 2>/dev/null; }
# PR5: a resumed lane session with NO marker, its Supervisor run live and settled ⇒ the push list writes the marker
# for that run's plugin session at HEAD, and the real guard allows the push (origin moves to the fix commit). With
# no live run (the guard inert) the same push list still pushes — the marker step writes nothing and refuses nothing
leg_prg_marker_then_push() {
  local drv="$1" m
  for m in settled -; do
    prr_setup push_failed 1 || return 1
    prg_live "$m" || return 1
    prg_fresh || return 1
    ns_call "$drv" --start pick --session-id "$PRG_RESUME_SID" --non-interactive
    prr_is_spawn || { LEG_MSG="[$m] not the push retry spawn: exit $NC_RC '${NC_OUT:0:200}' ${NC_ERR:0:160}"; return 1; }
    prg_run_push || { LEG_MSG="[$m] the retried push was refused: $PRG_REFUSED"; return 1; }
    [ "$(prg_origin_head)" = "$PRR_B" ] || { LEG_MSG="[$m] origin's $PRR_BR is $(prg_origin_head), not the fix commit $PRR_B"; return 1; }
    if [ "$m" = settled ]; then
      jq -e --arg h "$PRR_B" '.head_sha == $h and .children_check == "settled"' "$CASE_ROOT/.supervisor/logs/$PRG_SID.finalize-gate" >/dev/null 2>&1 \
        || { LEG_MSG="no settled marker at the pushed head for $PRG_SID: $(cat "$CASE_ROOT/.supervisor/logs/$PRG_SID.finalize-gate" 2>&1)"; return 1; }
    else
      [ ! -e "$CASE_ROOT/.supervisor/logs" ] || { LEG_MSG="[-] a marker / log dir was written with no live run"; return 1; }
    fi
  done
  return 0
}
# PR6: the marker writer refuses (a child with no terminal row) ⇒ the push is never run (origin stays at the PR
# head), and the refusal reported back re-parks escalated push_failed with write-marker's reason recorded
leg_prg_marker_refused() {
  local drv="$1" why
  prr_setup push_failed 1 || return 1
  prg_live unsettled || return 1
  prg_fresh || return 1
  ns_call "$drv" --start pick --session-id "$PRG_RESUME_SID" --non-interactive
  prr_is_spawn || { LEG_MSG="not the push retry spawn: exit $NC_RC '${NC_OUT:0:200}' ${NC_ERR:0:160}"; return 1; }
  prg_run_push && { LEG_MSG="every push line ran with a child unsettled (lines: $(printf '%s' "$PRG_LINES" | tr '\n' ';'))"; return 1; }
  case "$PRG_REFUSED" in *"guard-finalize-publish.sh write-marker"*children_unsettled*) ;;
    *) LEG_MSG="the refusing line is not write-marker's children_unsettled: $PRG_REFUSED"; return 1 ;; esac
  [ "$(prg_origin_head)" = "$PRR_A" ] || { LEG_MSG="origin moved to $(prg_origin_head) though the marker was refused"; return 1; }
  [ ! -e "$CASE_ROOT/.supervisor/logs/$PRG_SID.finalize-gate" ] || { LEG_MSG="a marker was written for an unsettled run"; return 1; }
  why="$(printf '%s' "$PRG_REFUSED" | tr -d '"\\' | cut -c1-240)"
  ns_call "$drv" --result "$(jq -cn --arg w "$why" '{pushed: false, push_failed: $w}')"
  printf '%s' "$NC_OUT" | jq -e '.do == "park" and .step == "push-retry" and .pause_reason == "escalated"' >/dev/null 2>&1 \
    && grep -qxF -- "- escalation_cause: push_failed | check: null | run_id: null | attempt: null | sha: $PRR_B" "$CASE_RF" \
    && grep -qE "^- [0-9TZ:-]+ push retry refused: $PRR_PR — .*children_unsettled.*; parked escalated push_failed \(${PRR_B} still unpushed\)" "$CASE_RF" \
    || { LEG_MSG="re-park: exit $NC_RC '${NC_OUT:0:200}' $(grep 'push retry refused' "$CASE_RF")"; return 1; }
  return 0
}
# PR7: a review escalation (findings) with a live run and HEAD ahead is still the terminal park — no spawn, so no
# marker is written and nothing is pushed
leg_prg_review_terminal() {
  local drv="$1"
  prr_setup findings 1 || return 1
  prg_live settled || return 1
  ns_call "$drv" --start pick --session-id "$P_SID" --non-interactive
  prr_is_park && ! grep -q 'push retry' "$CASE_RF" && [ ! -e "$CASE_ROOT/.supervisor/logs/$PRG_SID.finalize-gate" ] \
    && [ "$(prg_origin_head)" = "$PRR_A" ] || { LEG_MSG="findings + live run ⇒ exit $NC_RC '${NC_OUT:0:200}' ${NC_ERR:0:160}"; return 1; }
  return 0
}
LEG_MSG=""
if leg_prg_marker_then_push "$DRIVER"; then ok "PR5: a FRESH resumed session (new ids, no marker, guard state or own log) and a live settled run ⇒ the push list writes the marker at HEAD and the REAL guard allows the push; with no live run the same list still pushes, writing nothing"
else no "PR5: $LEG_MSG"; fi
LEG_MSG=""
if leg_prg_marker_refused "$DRIVER"; then ok "PR6: write-marker refuses (a child unsettled) ⇒ no push (origin unchanged, no marker), and the reported refusal re-parks escalated push_failed naming it"
else no "PR6: $LEG_MSG"; fi
LEG_MSG=""
if leg_prg_review_terminal "$DRIVER"; then ok "PR7: a review escalation with a live run stays the terminal park — no marker written, nothing pushed"
else no "PR7: $LEG_MSG"; fi
