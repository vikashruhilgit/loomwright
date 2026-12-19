# test-automate-next-step.d/29-network-redrain.sh — part of test-automate-next-step.sh (TNS_PARTS / TNS_GROUPS / its
# `pg_want 29-network-redrain` line): RECONCILE's network re-drain (automate-followups/41). Run
# automate-2026-12-17-202218, lane L6, PR #1253: the owned drain's `pr-claim.sh renew-if-due` exited 12 with
# `unreadable reason=error connecting to api.github.com`; the drain ended ESCALATED claim_lost, the lane parked
# escalated `other`, and nothing retried it for six hours. Now: a park whose cause is `network` (or an older `other`
# park whose drain state records that transient claim failure) is re-drained once the PR reads again at the same
# head — ## Current running, ONE `network retry <k>:` Progress line, the settle re-drain spawn at that head, its DRAIN
# report through drain-result and GATE as any re-drain. A head that moved, a PR that does not read, or any other
# escalation is the owner's (the open-PR park, as before).
# Sourced by the runner; run directly it re-enters the runner for this part alone.
if [ "${BASH_SOURCE[0]}" = "$0" ]; then
  exec "${BASH:-bash}" "$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)/test-automate-next-step.sh" --part 29-network-redrain
fi
echo "-- NR. RECONCILE's network re-drain of a lane parked escalated because GitHub was unreachable"
NR_PR=https://github.com/vikashruhilgit/loomwright/pull/1253
NR_BR=feature/gate-condition-4-rulesets-bypass-actors
NR_ITEM=.supervisor/requirements/archive-approved/04-gate-condition-4-reads-rulesets-and-flags-bypass-actors.md
NR_LINE='claim_lost — pr-claim.sh renew-if-due exit 12: unreadable reason=error connecting to api.github.com; nothing more is pushed'
# nr_setup <park: network|other_net|other_403|other_nostate|findings> <pr: same|moved|unreadable> — the
# resume-glob-finalize run, its ## Current parked escalated as given; the scratch checkout a lane on the PR branch at
# A (pushed to a bare origin). The PR reads OPEN at A (same), at another sha (moved), or not at all (unreadable: GitHub
# still down). other_*: an `other` park with the drain's own state file recording esc_reason claim_lost and L6's
# transient detail (other_net), an HTTP 403 detail (other_403), or no state file (other_nostate). Sets NR_A
nr_setup() {
  local park="$1" pr="$2" h f
  new_scratch "$FIX/resume-glob-finalize" || { LEG_MSG="scratch"; return 1; }
  f_claude 1
  ( cd "${CASE_ROOT:?}" || exit 1; export HOME="$CASE_HOME" && eval "export $GIT_ENV" \
      && git init -q --bare "$CASE_DIR/origin.git" && git remote add origin "$CASE_DIR/origin.git" \
      && printf '0\n' > f && git add f && git commit -qm O && git push -q origin HEAD:main \
      && git checkout -q -b "$NR_BR" && printf 'a\n' > g && git add g && git commit -qm A && git push -q origin "HEAD:$NR_BR" ) \
    >/dev/null 2>&1 || { LEG_MSG="git setup"; return 1; }
  NR_A="$(git -C "$CASE_ROOT" rev-parse HEAD)"
  printf '{"lane":"L6","parallel":7,"per_pr":true}\n' > "$CASE_ROOT/.supervisor/lane.json"
  case "$pr" in
    same) h="$NR_A" ;;
    moved) h="0123456789abcdef0123456789abcdef01234567" ;;
  esac
  if [ "$pr" = unreadable ]; then
    printf '1\tpr view %s --json state,headRefOid\t\n' "$NR_PR" >> "$CASE_GH"
  else
    printf '0\tpr view %s --json state,headRefOid\t{"state":"OPEN","headRefOid":"%s"}\n' "$NR_PR" "$h" >> "$CASE_GH"
  fi
  printf '0\tpr view %s --json state,headRefOid,mergeable\t{"state":"OPEN","headRefOid":"%s","mergeable":"MERGEABLE"}\n0\tpr view %s --json state,mergedAt\t{"state":"OPEN","mergedAt":null}\n0\tpr list --state open *\t[]\n0\tpr list *\t[]\n0\tauth status*\t\n' \
    "$NR_PR" "${h:-$NR_A}" "$NR_PR" >> "$CASE_GH"
  in_case "$DRIVER" "$R_SEAMS" bash "$H" current-set "$CASE_RF" --item "$NR_ITEM" --status escalated --pr "$NR_PR" \
    --branch "$NR_BR" --pause-reason escalated >/dev/null 2>&1 || { LEG_MSG="current-set seed refused"; return 1; }
  case "$park" in
    network) in_case "$DRIVER" "$R_SEAMS" bash "$H" current-escalation "$CASE_RF" --cause network --check "pr-claim.sh renew-if-due" \
               --error "${NR_LINE//|//}" >/dev/null 2>&1 || { LEG_MSG="network escalation seed refused"; return 1; } ;;
    findings) in_case "$DRIVER" "$R_SEAMS" bash "$H" current-escalation "$CASE_RF" --cause findings >/dev/null 2>&1 \
               || { LEG_MSG="findings seed refused"; return 1; } ;;
    other_*) in_case "$DRIVER" "$R_SEAMS" bash "$H" current-escalation "$CASE_RF" --cause other >/dev/null 2>&1 \
               || { LEG_MSG="other seed refused"; return 1; } ;;
  esac
  if [ "$park" = other_net ] || [ "$park" = other_403 ]; then
    mkdir -p "$CASE_ROOT/.supervisor/review-heal"
    f="$CASE_ROOT/.supervisor/review-heal/$(printf '%s' "$NR_PR" | shasum | cut -d' ' -f1).next-step.json"
    if [ "$park" = other_net ]; then
      jq -cn --arg d "$NR_LINE" --arg h "$NR_A" '{decision: "ESCALATED", esc_reason: "claim_lost", esc_detail: $d, head_sha: $h}' > "$f"
    else
      jq -cn --arg h "$NR_A" '{decision: "ESCALATED", esc_reason: "claim_lost", esc_detail: "claim_lost — pr-claim.sh renew-if-due exit 12: unreadable reason=gh: HTTP 403: Resource not accessible by integration; nothing more is pushed", head_sha: $h}' > "$f"
    fi
  fi
  return 0
}
nr_call() { NS_FRESH=1 ns_call "$@"; }
nr_is_spawn() { printf '%s' "$NC_OUT" | jq -e --arg a "$NR_A" \
  '.do == "spawn" and .step == "settle" and .what == "settle re-drain" and .head_sha == $a
   and (.drain_invocation | startswith("/review-pr "))' >/dev/null 2>&1; }
nr_is_open_park() { printf '%s' "$NC_OUT" | jq -e '.do == "park" and .step == "reconcile"' >/dev/null 2>&1 && ! grep -q ' network retry ' "$CASE_RF"; }
nr_ready() { jq -cn --arg pr "$NR_PR" --arg h "$NR_A" '{review_heal_result: ("REVIEW_HEAL_RESULT:\n  schema_version: 2\n  decision: READY\n  iterations: 1\n  issues_fixed: 0\n  remaining_issues: 0\n  pr_url: \"" + $pr + "\"\n  notified: true\n  rounds: 3\n  max_rounds: 5\n  fix_cycles: 1\n  repeat_check_failure: false\n  unresolved_bot_feedback: false\n  termination_reason: converged\n  rules_gate: none"), head_sha: $h, ready_sha: $h}'; }

# NR1: the L6 case under the fix — parked escalated network (renew-if-due, GitHub unreachable), the PR reads OPEN at the
# checkout's head again ⇒ ## Current running, the escalation cleared, ONE `network retry 1:` line naming the step, the
# settle re-drain spawn at that head; its READY report runs through GATE to a park
leg_nr_network() {
  local drv="$1"
  nr_setup network same || return 1
  grep -qF -- "- escalation_cause: network | check: pr-claim.sh renew-if-due | run_id: null | attempt: null | sha: null | error: claim_lost" "$CASE_RF" \
    || { LEG_MSG="the seeded park line: $(grep 'escalation_cause' "$CASE_RF")"; return 1; }
  nr_call "$drv" --start pick --session-id "$P_SID" --non-interactive
  nr_is_spawn || { LEG_MSG="network park, PR reads again at A ⇒ not the settle re-drain at A: exit $NC_RC '${NC_OUT:0:260}' ${NC_ERR:0:200}"; return 1; }
  grep -q "^- item: $NR_ITEM | status: running " "$CASE_RF" && ! grep -q '^- escalation_cause:' "$CASE_RF" \
    && grep -qE "^- [0-9TZ:-]+ network retry 1: $NR_PR parked escalated network \(pr-claim\.sh renew-if-due\) — GitHub answers again; the claim is retaken, re-entering the drain at $NR_A" "$CASE_RF" \
    || { LEG_MSG="at the spawn: $(sed -n '/^## Current/,/^## Progress/p' "$CASE_RF" | tr '\n' ';') $(grep 'network retry' "$CASE_RF")"; return 1; }
  [ "$(grep -c ' network retry ' "$CASE_RF")" = 1 ] || { LEG_MSG="want ONE network retry line"; return 1; }
  nr_call "$drv" --result "$(nr_ready)"
  printf '%s' "$NC_OUT" | jq -e '.do == "park"' >/dev/null 2>&1 \
    || { LEG_MSG="the re-drain's READY report did not reach a park: exit $NC_RC '${NC_OUT:0:220}' ${NC_ERR:0:200}"; return 1; }
  return 0
}
# NR2: L6's REAL park, written before `network` existed — cause `other`, the drain's own state recording claim_lost with
# the transient detail ⇒ the same re-drain; control: an HTTP 403 detail, or no state file ⇒ the open-PR park
leg_nr_legacy() {
  local drv="$1" c
  nr_setup other_net same || return 1
  nr_call "$drv" --start pick --session-id "$P_SID" --non-interactive
  nr_is_spawn && grep -qE " network retry 1: $NR_PR parked escalated other \(pr-claim\.sh renew-if-due\)" "$CASE_RF" \
    || { LEG_MSG="L6's other park + transient drain detail ⇒ not re-drained: exit $NC_RC '${NC_OUT:0:240}' $(grep 'network retry' "$CASE_RF")"; return 1; }
  for c in other_403 other_nostate; do
    nr_setup "$c" same || return 1
    nr_call "$drv" --start pick --session-id "$P_SID" --non-interactive
    nr_is_open_park && grep -q '^- escalation_cause: other' "$CASE_RF" \
      || { LEG_MSG="$c ⇒ not the open-PR park: exit $NC_RC '${NC_OUT:0:240}'"; return 1; }
  done
  return 0
}
# NR3: not due — GitHub still down (the PR read fails), the head moved meanwhile, or another escalation cause ⇒ the
# open-PR park as before, nothing written
leg_nr_not_due() {
  local drv="$1" c
  for c in "network unreadable" "network moved" "findings same"; do
    # shellcheck disable=SC2086
    nr_setup $c || return 1
    nr_call "$drv" --start pick --session-id "$P_SID" --non-interactive
    nr_is_open_park && grep -q '^- escalation_cause: ' "$CASE_RF" \
      || { LEG_MSG="$c ⇒ not the open-PR park: exit $NC_RC '${NC_OUT:0:240}' $(grep 'network retry' "$CASE_RF")"; return 1; }
  done
  return 0
}
# NR4: the count — a PR that was already re-drained once on the network numbers its next line 2 (the automatic bound,
# automate-auto-resume.sh network_back, counts these lines)
leg_nr_count() {
  local drv="$1"
  nr_setup network same || return 1
  in_case "$DRIVER" "$R_SEAMS" bash "$H" progress-append "$CASE_RF" "2026-12-19T10:00:00Z network retry 1: $NR_PR parked escalated network (pr-claim.sh renew-if-due) — GitHub answers again; the claim is retaken, re-entering the drain at $NR_A" >/dev/null 2>&1 \
    || { LEG_MSG="progress seed refused"; return 1; }
  nr_call "$drv" --start pick --session-id "$P_SID" --non-interactive
  nr_is_spawn && grep -qE " network retry 2: $NR_PR " "$CASE_RF" \
    || { LEG_MSG="second network re-drain ⇒ $(grep 'network retry' "$CASE_RF" | tr '\n' ';')"; return 1; }
  return 0
}
LEG_MSG=""
if leg_nr_network "$DRIVER"; then ok "NR1: L6 under the fix — parked escalated network (renew-if-due), the PR reads again at the same head ⇒ running, one network retry 1 line, the settle re-drain at that head; its READY report reaches a park"
else no "NR1: $LEG_MSG"; fi
LEG_MSG=""
if leg_nr_legacy "$DRIVER"; then ok "NR2: L6's real other park with the drain's transient claim_lost detail ⇒ the same re-drain; HTTP 403 detail or no drain state ⇒ the open-PR park"
else no "NR2: $LEG_MSG"; fi
LEG_MSG=""
if leg_nr_not_due "$DRIVER"; then ok "NR3: GitHub still down, the head moved, or a findings escalation ⇒ the open-PR park as before"
else no "NR3: $LEG_MSG"; fi
LEG_MSG=""
if leg_nr_count "$DRIVER"; then ok "NR4: a PR already re-drained once on the network numbers its next line network retry 2"
else no "NR4: $LEG_MSG"; fi
