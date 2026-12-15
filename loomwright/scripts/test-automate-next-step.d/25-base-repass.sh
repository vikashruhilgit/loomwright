# test-automate-next-step.d/25-base-repass.sh — part of test-automate-next-step.sh (TNS_PARTS / TNS_GROUPS / its
# `pg_want 25-base-repass` line): RECONCILE's base re-pass — per-PR mode's merge queue (lanes.md "Per-PR mode").
# A lane of a `wave: off` run (lane.json `"per_pr": true`) parked awaiting_merge on a READY drain, whose PR head is
# behind the base after another lane PR merged, is never left ready on a stale base: a --resume merges
# origin/<base> into the branch (the driver's own merge, never a force push), prints ONE `base re-pass` spawn (the
# guarded push, then the drain's next round at the new head), and its DRAIN report goes through drain-result and
# GATE as any re-drain. A conflict aborts the merge and parks escalated (nothing pushed); a refused push re-parks
# escalated push_failed; a wave lane (no per_pr), a current PR, or a checkout off the PR head parks as before.
# Sourced by the runner; run directly it re-enters the runner for this part alone.
if [ "${BASH_SOURCE[0]}" = "$0" ]; then
  exec "${BASH:-bash}" "$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)/test-automate-next-step.sh" --part 25-base-repass
fi
echo "-- BP. RECONCILE's base re-pass of a per-PR lane whose ready PR fell behind its base"
BRP_PR=https://github.com/vikashruhilgit/loomwright/pull/556
BRP_BR=feature/a-per-pr
BRP_ITEM=.supervisor/requirements/automate-followups/39a-sweep-and-janitor.md
# brp_setup <conflict: 0|1> <per_pr: true|false> <behind> — the resume-glob-finalize run, its ## Current parked
# awaiting_merge on a READY owned drain; the scratch checkout a lane (lane.json, per_pr as given) with an origin
# (a bare repo): base commit O on main, the PR branch's commit A (the PR head, checked out), then one more commit
# M on origin/main — touching A's file when <conflict> is 1. The PR reads OPEN at A, based on main, <behind> behind.
# Sets BRP_A BRP_O
brp_setup() {
  local conflict="$1" perpr="$2" behind="$3"
  new_scratch "$FIX/resume-glob-finalize" || { LEG_MSG="scratch"; return 1; }
  f_claude 1   # the fresh form's PICK runs phase-check, which reads `claude --help`: never the machine's own claude (CI has none)
  ( cd "${CASE_ROOT:?}" || exit 1; export HOME="$CASE_HOME" && eval "export $GIT_ENV" \
      && git init -q --bare "$CASE_DIR/origin.git" && git remote add origin "$CASE_DIR/origin.git" \
      && printf '0\n' > f && git add f && git commit -qm O && git push -q origin HEAD:main \
      && git checkout -q -b "$BRP_BR" && printf 'a\n' > f && git commit -qam A \
      && git checkout -q main && if [ "$conflict" = 1 ]; then printf 'm\n' > f; else printf 'm\n' > g && git add g; fi \
      && git commit -qam M && git push -q origin HEAD:main && git reset -q --hard HEAD~1 && git checkout -q "$BRP_BR" ) \
    >/dev/null 2>&1 || { LEG_MSG="git setup"; return 1; }
  BRP_A="$(git -C "$CASE_ROOT" rev-parse HEAD)"; BRP_O="$(git -C "$CASE_ROOT" rev-parse HEAD~1)"
  printf '{"lane":"L1","parallel":2,"per_pr":%s}\n' "$perpr" > "$CASE_ROOT/.supervisor/lane.json"
  printf '0\tpr view %s --json state,headRefOid,baseRefName\t{"state":"OPEN","headRefOid":"%s","baseRefName":"main"}\n0\tapi repos/vikashruhilgit/loomwright/compare/main...%s\t{"behind_by":%s,"ahead_by":1}\n0\tpr view %s --json state,mergedAt\t{"state":"OPEN","mergedAt":null}\n0\tpr view %s --json state,headRefOid\t{"state":"OPEN","headRefOid":"%s"}\n0\tpr list --state open *\t[]\n0\tpr list *\t[]\n0\tauth status*\t\n' \
    "$BRP_PR" "$BRP_A" "$BRP_A" "$behind" "$BRP_PR" "$BRP_PR" "$BRP_A" >> "$CASE_GH"
  in_case "$DRIVER" "$R_SEAMS" bash "$H" current-set "$CASE_RF" --item "$BRP_ITEM" --status awaiting_merge --pr "$BRP_PR" \
    --branch "$BRP_BR" --pause-reason awaiting_merge >/dev/null 2>&1 || { LEG_MSG="current-set seed refused"; return 1; }
  awk '{ print } /^- pause_reason: / && !d { print "- owned_drain_started: 2026-12-15T09:00:00Z | owned_drain_result: READY | suppressed_default_dispatch: true"; d = 1 }' \
    "$CASE_RF" > "$CASE_DIR/rf.t" && mv "$CASE_DIR/rf.t" "$CASE_RF"
  grep -q '^- owned_drain_started: .*owned_drain_result: READY' "$CASE_RF" || { LEG_MSG="owned drain seed"; return 1; }
  return 0
}
# a lane of a --parallel N > 1 run refuses --inline-phases, so every driver call here runs the default (fresh) form
brp_call() { NS_FRESH=1 ns_call "$@"; }
brp_is_spawn() { printf '%s' "$NC_OUT" | jq -e --arg b "$BRP_BR" --arg l "$(git -C "$CASE_ROOT" rev-parse HEAD)" --arg h "$BRP_A" \
  '.do == "spawn" and .step == "base-repass" and .what == "base re-pass" and .branch == $b and .base == "main"
   and .local_sha == $l and .pr_head_sha == $h and $l != $h
   and (.push[-1] == ("git push origin HEAD:" + $b)) and (.push | any(test("guard-finalize-publish.sh write-marker --if-live")))
   and (.drain_invocation | startswith("/review-pr "))' >/dev/null 2>&1; }
brp_is_open_park() { printf '%s' "$NC_OUT" | jq -e '.do == "park" and .step == "reconcile"' >/dev/null 2>&1 && ! grep -q 'base re-pass' "$CASE_RF"; }

# BP1: per_pr, READY, 1 behind, a clean merge ⇒ the driver merges origin/main (a merge commit whose parents are
# A and origin/main), ## Current running, ONE Progress line, the base re-pass spawn; its READY DRAIN report runs
# through GATE to a park, the re-drain lines pinned (GATE itself is unchanged: this fixture's item file is absent,
# so its validation gate parks escalated validation_unrun — what GATE does with any re-drain here)
leg_brp_clean() {
  local drv="$1" l rd
  brp_setup 0 true 1 || return 1
  brp_call "$drv" --start pick --session-id "$P_SID" --non-interactive
  brp_is_spawn || { LEG_MSG="per_pr + behind ⇒ not the base re-pass spawn: exit $NC_RC '${NC_OUT:0:260}' ${NC_ERR:0:200}"; return 1; }
  l="$(git -C "$CASE_ROOT" rev-parse HEAD)"
  [ "$(git -C "$CASE_ROOT" rev-parse HEAD^1)" = "$BRP_A" ] && [ "$(git -C "$CASE_ROOT" rev-parse HEAD^2)" = "$(git -C "$CASE_ROOT" rev-parse refs/remotes/origin/main)" ] \
    || { LEG_MSG="HEAD is not the merge of A and origin/main: $(git -C "$CASE_ROOT" log --oneline -3 | tr '\n' ';')"; return 1; }
  grep -q "^- item: $BRP_ITEM | status: running " "$CASE_RF" \
    && grep -qE "^- [0-9TZ:-]+ base re-pass: $BRP_PR was ready at $BRP_A, 1 commit\(s\) behind main — merged origin/main \([0-9a-f]{40}\) as $l; pushing" "$CASE_RF" \
    || { LEG_MSG="at the spawn: $(sed -n '/^## Current/,/^## Progress/p' "$CASE_RF" | tr '\n' ';') $(grep 'base re-pass' "$CASE_RF")"; return 1; }
  rd="$(jq -cn --arg pr "$BRP_PR" --arg h "$l" '{review_heal_result: ("REVIEW_HEAL_RESULT:\n  schema_version: 2\n  decision: READY\n  iterations: 1\n  issues_fixed: 0\n  remaining_issues: 0\n  pr_url: \"" + $pr + "\"\n  notified: true\n  rounds: 2\n  max_rounds: 5\n  fix_cycles: 0\n  repeat_check_failure: false\n  unresolved_bot_feedback: false\n  termination_reason: converged\n  rules_gate: none"), head_sha: $h, ready_sha: $h}')"
  brp_call "$drv" --result "$rd"
  printf '%s' "$NC_OUT" | jq -e '.do == "park"' >/dev/null 2>&1 \
    || { LEG_MSG="the re-drain's READY report did not reach a park: exit $NC_RC '${NC_OUT:0:220}' ${NC_ERR:0:200}"; return 1; }
  grep -qE "^- [0-9TZ:-]+ owned drain started \(base re-pass\) — /review-pr $BRP_PR " "$CASE_RF" \
    && grep -qE "^- [0-9TZ:-]+ base re-pass re-drain READY \(converged" "$CASE_RF" \
    || { LEG_MSG="re-drain lines / park missing: OUT=${NC_OUT:0:400} RF=$(sed -n '/^## Current/,$p' "$CASE_RF" | tail -n 14 | tr '\n' ';')"; return 1; }
  return 0
}
# BP2: the base merge conflicts ⇒ merge aborted (HEAD still A, no MERGE_HEAD, tree clean), parked escalated
# `other` at A with ONE conflict line naming the file, lock released, nothing spawned
leg_brp_conflict() {
  local drv="$1"
  brp_setup 1 true 1 || return 1
  brp_call "$drv" --start pick --session-id "$P_SID" --non-interactive
  printf '%s' "$NC_OUT" | jq -e '.do == "park" and .step == "base-repass" and .pause_reason == "escalated"' >/dev/null 2>&1 \
    || { LEG_MSG="conflict ⇒ exit $NC_RC '${NC_OUT:0:220}' ${NC_ERR:0:200}"; return 1; }
  [ "$(git -C "$CASE_ROOT" rev-parse HEAD)" = "$BRP_A" ] && [ ! -e "$CASE_ROOT/.git/MERGE_HEAD" ] && [ -z "$(git -C "$CASE_ROOT" status --porcelain --untracked-files=no)" ] \
    || { LEG_MSG="the merge was not aborted cleanly: HEAD $(git -C "$CASE_ROOT" rev-parse --short HEAD) $(git -C "$CASE_ROOT" status --porcelain | tr '\n' ';')"; return 1; }
  grep -q "^- item: $BRP_ITEM | status: escalated " "$CASE_RF" && grep -q "^- escalation_cause: other | .* sha: $BRP_A" "$CASE_RF" \
    && grep -qE "^- [0-9TZ:-]+ base re-pass conflict: $BRP_PR — merging origin/main \([0-9a-f]{40}\) into $BRP_BR conflicts in f; merge aborted, nothing pushed; parked escalated \(base_conflict\)" "$CASE_RF" \
    || { LEG_MSG="conflict park state: $(sed -n '/^## Current/,/^## Progress/p' "$CASE_RF" | tr '\n' ';') $(grep 'base re-pass' "$CASE_RF")"; return 1; }
  grep -q "^lock release --owner automate:$P_RUN" "$CASE_DIR/rec.log" || { LEG_MSG="the run lock was not released"; return 1; }
  return 0
}
# BP3: the push of the merged head refused ⇒ re-parked escalated push_failed at the unpushed merge commit (RECONCILE's
# push retry then finishes it), the refusal named
leg_brp_push_refused() {
  local drv="$1" l
  brp_setup 0 true 1 || return 1
  brp_call "$drv" --start pick --session-id "$P_SID" --non-interactive
  brp_is_spawn || { LEG_MSG="no spawn: '${NC_OUT:0:200}' ${NC_ERR:0:160}"; return 1; }
  l="$(git -C "$CASE_ROOT" rev-parse HEAD)"
  brp_call "$drv" --result '{"pushed": false, "push_failed": "finalize_publish_guard: denied — children_unsettled"}'
  printf '%s' "$NC_OUT" | jq -e '.do == "park" and .pause_reason == "escalated"' >/dev/null 2>&1 \
    || { LEG_MSG="push refused ⇒ exit $NC_RC '${NC_OUT:0:200}' ${NC_ERR:0:160}"; return 1; }
  grep -q "^- item: $BRP_ITEM | status: escalated " "$CASE_RF" && grep -qxF -- "- escalation_cause: push_failed | check: null | run_id: null | attempt: null | sha: $l" "$CASE_RF" \
    && grep -q "finalize_publish_guard: denied — children_unsettled" "$CASE_RF" \
    || { LEG_MSG="re-park state: $(sed -n '/^## Current/,/^## Progress/p' "$CASE_RF" | tr '\n' ';')"; return 1; }
  return 0
}
# BP4: never due ⇒ the open-PR park exactly as before: a current PR (0 behind), a wave lane (per_pr false), a
# checkout that is not at the PR head
leg_brp_not_due() {
  local drv="$1"
  brp_setup 0 true 0 || return 1
  brp_call "$drv" --start pick --session-id "$P_SID" --non-interactive
  brp_is_open_park || { LEG_MSG="0 behind ⇒ '${NC_OUT:0:200}' ${NC_ERR:0:120} (want the open-PR park)"; return 1; }
  brp_setup 0 false 1 || return 1
  brp_call "$drv" --start pick --session-id "$P_SID" --non-interactive
  brp_is_open_park || { LEG_MSG="per_pr false ⇒ '${NC_OUT:0:200}' ${NC_ERR:0:120} (want the open-PR park)"; return 1; }
  [ "$(git -C "$CASE_ROOT" rev-parse HEAD)" = "$BRP_A" ] || { LEG_MSG="a wave lane's checkout was changed"; return 1; }
  brp_setup 0 true 1 || return 1
  git -C "$CASE_ROOT" checkout -q --detach HEAD >/dev/null 2>&1
  brp_call "$drv" --start pick --session-id "$P_SID" --non-interactive
  brp_is_open_park || { LEG_MSG="off the PR branch ⇒ '${NC_OUT:0:200}' ${NC_ERR:0:120} (want the open-PR park)"; return 1; }
  return 0
}
LEG_MSG=""
if leg_brp_clean "$DRIVER"; then ok "BP1: a per_pr lane parked READY with its PR 1 behind main ⇒ the driver's merge of origin/main, ## Current running, one Progress line, the base re-pass spawn; its READY report runs through GATE to a park"
else no "BP1: $LEG_MSG"; fi
LEG_MSG=""
if leg_brp_conflict "$DRIVER"; then ok "BP2: the base merge conflicts ⇒ merge aborted (HEAD unchanged, tree clean), parked escalated other at the PR head with one base re-pass conflict line, lock released"
else no "BP2: $LEG_MSG"; fi
LEG_MSG=""
if leg_brp_push_refused "$DRIVER"; then ok "BP3: the merged head's push refused ⇒ re-parked escalated push_failed at the unpushed merge commit"
else no "BP3: $LEG_MSG"; fi
LEG_MSG=""
if leg_brp_not_due "$DRIVER"; then ok "BP4: a current PR, a wave lane (per_pr false) or a checkout off the PR branch ⇒ the open-PR park as before, the checkout untouched"
else no "BP4: $LEG_MSG"; fi
