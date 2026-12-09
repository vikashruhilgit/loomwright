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
