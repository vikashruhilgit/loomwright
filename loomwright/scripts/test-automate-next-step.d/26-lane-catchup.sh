# test-automate-next-step.d/26-lane-catchup.sh — part of test-automate-next-step.sh (TNS_PARTS / TNS_GROUPS / its
# `pg_want 26-lane-catchup` line): the lane catch-up before a lane's READY park (rolling-pool plan item 4,
# lanes.md "Catch up before the READY park"). Live case: run automate-2026-12-09-005520, wave 7 (2026-12-16) —
# lane L19 parked ready with loop-inventory id AL-660 while main took its own AL-660; the clash surfaced only in the
# wave build's 70-minute local CI, twice. Here a lane's READY drain report, its head checks green, reaches the
# catch-up (the REAL automate-lanes.sh lane-catchup on a scratch repo with an origin, or a fixed verdict):
#   LC1 two branches took the same next id ⇒ NO ready_for_release park: ONE `lane catch-up` fix-round spawn, the
#       Progress line naming the clash (fails before the fix: the lane parked ready_for_release);
#   LC2 the base merge conflicts ⇒ the same fix-round spawn, the conflicted file named, the checkout untouched;
#   LC3 behind, clean and green ⇒ the base re-pass route: the driver's merge of origin/main, the `base re-pass` spawn;
#   LC4 current ⇒ the ready_for_release park as before, with its catch-up line;
#   LC5 after the fix round, red again ⇒ parked escalated (other), the verdict on the park line; the round's FAIL
#       answer ⇒ the same park; unknown ⇒ escalated at once (fail CLOSED).
#   LC8 (loomwright#1229) a base commit lands between the catch-up and the base re-pass merge ⇒ the merge takes it
#       unchecked, and the GATE's catch-up after the re-pass drain reads red on that head ⇒ a fix round, never READY.
# Sourced by the runner; run directly it re-enters the runner for this part alone.
if [ "${BASH_SOURCE[0]}" = "$0" ]; then
  exec "${BASH:-bash}" "$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)/test-automate-next-step.sh" --part 26-lane-catchup
fi
echo "-- LC. the lane catch-up before a lane's READY park"
LC_PR=https://github.com/vikashruhilgit/loomwright/pull/555
LC_BR=feature/af39a-sweep
LC_GREEN="{\"headRefOid\":\"028cbed6b8e3588f93731d6b862f0bc334de1d96\",\"statusCheckRollup\":[{\"name\":\"ci\",\"status\":\"COMPLETED\",\"conclusion\":\"SUCCESS\"}]}"
# lc_setup <clash|conflict|behind|current> — the park-first-ready-park run (39a running on PR 555, its drain READY
# just reported), the scratch checkout a lane (lane.json) and a git repo with a bare origin: base O (inventory.md,
# notes.md, the fixture's scripts/ci-local.sh whose --list names scripts/check-ids.sh as its early set), the lane
# branch's commit A (checked out), then origin/main's commit M:
#   clash    A and M each add a row with the SAME next id AL-661, in different sections (a clean merge, red check)
#   conflict A and M edit the same line of notes.md
#   behind   M adds an unrelated file
#   current  no M
lc_setup() {
  new_scratch "$FIX/park-first-ready-park" || { LEG_MSG="scratch"; return 1; }
  printf '{}\n' > "$CASE_ROOT/.supervisor/lane.json"
  ( cd "${CASE_ROOT:?}" || exit 1; export HOME="$CASE_HOME" && eval "export $GIT_ENV" \
      && git init -q && printf '.supervisor/\n' >> .git/info/exclude \
      && git init -q --bare "$CASE_DIR/origin.git" && git remote add origin "$CASE_DIR/origin.git" && mkdir -p scripts \
      && printf '#!/usr/bin/env bash\ncase "${1:-}" in --list) echo "early: scripts/check-ids.sh" ;; *) exit 1 ;; esac\n' > scripts/ci-local.sh \
      && printf '#!/usr/bin/env bash\nd="$(grep -oE "^AL-[0-9]+" inventory.md | sort | uniq -d)"\n[ -z "$d" ] || { for i in $d; do echo "FAIL $i: duplicate id (automate-loop and automate-loop)"; done; exit 1; }\n' > scripts/check-ids.sh \
      && printf '## a\nAL-659 a\n\n## b\nAL-660 b\n' > inventory.md && printf 'n\nx\n' > notes.md \
      && git add -A && git commit -qm O && git push -q origin HEAD:main \
      && git checkout -q -b "$LC_BR" \
      && case "$1" in
           clash) sed 's/^AL-659 a$/AL-659 a\
AL-661 lane/' inventory.md > i.t && mv i.t inventory.md ;;
           conflict) printf 'n\nlane\n' > notes.md ;;
           *) printf 'lane\n' > lane.txt && git add lane.txt ;;
         esac && git commit -qam A \
      && if [ "$1" != current ]; then
           git checkout -q main \
             && case "$1" in
                  clash) sed 's/^AL-660 b$/AL-660 b\
AL-661 main/' inventory.md > i.t && mv i.t inventory.md ;;
                  conflict) printf 'n\nmain\n' > notes.md ;;
                  behind) printf 'm\n' > main.txt && git add main.txt ;;
                esac && git commit -qam M && git push -q origin HEAD:main && git reset -q --hard HEAD~1 && git checkout -q "$LC_BR"
         fi ) >/dev/null 2>&1 || { LEG_MSG="git setup ($1)"; return 1; }
  LC_A="$(git -C "$CASE_ROOT" rev-parse HEAD)"
  printf '0\tpr view %s --json headRefOid,statusCheckRollup\t%s\n0\tpr view %s --json baseRefName\t{"baseRefName":"main"}\n' \
    "$LC_PR" "$LC_GREEN" "$LC_PR" >> "$CASE_GH"
  printf 'NEXT_STEP_CATCHUP_CMD=bash %s lane-catchup\n' "$HERE/automate-lanes.sh" > "$CASE_DIR/seams.lc"
}
lc_call() { NC_OUT="$(in_case "$DRIVER" "$CASE_DIR/seams.lc" bash "$DRIVER" "$CASE_RF" --inline-phases "$@" 2>"$CASE_DIR/nc.err")"; NC_RC=$?; NC_ERR="$(cat "$CASE_DIR/nc.err")"; }
LC_READY='{"drain_result":"READY","termination_reason":"converged","ready_sha":"028cbed6b8e3588f93731d6b862f0bc334de1d96"}'
lc_no_ready_park() { ! grep -qE ' parked (awaiting_merge|ready_for_release) ' "$CASE_RF" && ! grep -q '| status: ready_for_release ' "$CASE_RF"; }
lc_is_fix_spawn() { printf '%s' "$NC_OUT" | jq -e --arg b "$LC_BR" '.do == "spawn" and .step != "catchup"
  and (.step | IN("validation", "validation-run-result", "base-repass")) and .what == "lane catch-up"
  and .branch == $b and .base == "main" and (.check | test("automate-lanes.sh lane-catchup .* --base main$"))
  and (.push[-1] == ("git push origin HEAD:" + $b)) and (.drain_invocation | startswith("/review-pr "))' >/dev/null 2>&1; }

# LC1: the AL-660 class — two branches, one next id; each green alone, the merge clean, the merged tree red
leg_lc_clash() {
  lc_setup clash || return 1
  lc_call --non-interactive --result "$LC_READY"
  lc_is_fix_spawn || { LEG_MSG="want the lane catch-up spawn: exit $NC_RC '${NC_OUT:0:300}' ${NC_ERR:0:200} $(grep -E 'catch-up|parked' "$CASE_RF" | tr '\n' ';')"; return 1; }
  printf '%s' "$NC_OUT" | jq -e '.verdict_untrusted | test("FAIL AL-661: duplicate id")' >/dev/null 2>&1 || { LEG_MSG="the spawn does not name the clash: ${NC_OUT:0:300}"; return 1; }
  grep -qE "^- [0-9TZ:-]+ lane catch-up: red — the merge with origin/main \([0-9a-f]{12}\): scripts/check-ids.sh — FAIL AL-661: duplicate id" "$CASE_RF" \
    && grep -qE "^- [0-9TZ:-]+ lane catch-up fix: $LC_PR does not park ready — red — " "$CASE_RF" && lc_no_ready_park \
    && grep -q "^- item: .* | status: running " "$CASE_RF" \
    || { LEG_MSG="run file: $(sed -n '/^## Current/,$p' "$CASE_RF" | tail -n 8 | tr '\n' ';')"; return 1; }
  [ "$(git -C "$CASE_ROOT" rev-parse HEAD)" = "$LC_A" ] || { LEG_MSG="the driver moved the lane's branch"; return 1; }
}
# LC2: a conflict with the base
leg_lc_conflict() {
  lc_setup conflict || return 1
  lc_call --non-interactive --result "$LC_READY"
  lc_is_fix_spawn || { LEG_MSG="want the lane catch-up spawn: exit $NC_RC '${NC_OUT:0:300}' ${NC_ERR:0:200}"; return 1; }
  grep -qE "^- [0-9TZ:-]+ lane catch-up: conflict — merging origin/main \([0-9a-f]{12}\) conflicts in notes.md$" "$CASE_RF" && lc_no_ready_park \
    || { LEG_MSG="run file: $(grep -E 'catch-up|parked' "$CASE_RF" | tr '\n' ';')"; return 1; }
  [ "$(git -C "$CASE_ROOT" rev-parse HEAD)" = "$LC_A" ] && [ ! -e "$CASE_ROOT/.git/MERGE_HEAD" ] && [ -z "$(git -C "$CASE_ROOT" status --porcelain)" ] \
    || { LEG_MSG="the lane checkout changed: $(git -C "$CASE_ROOT" status --porcelain | tr '\n' ';')"; return 1; }
}
# LC3: behind, the merge clean and green ⇒ the base re-pass route (the driver's merge, then push + the drain)
leg_lc_behind() {
  local l
  lc_setup behind || return 1
  lc_call --non-interactive --result "$LC_READY"
  printf '%s' "$NC_OUT" | jq -e '.do == "spawn" and .what == "base re-pass" and .base == "main"' >/dev/null 2>&1 \
    || { LEG_MSG="want the base re-pass spawn: exit $NC_RC '${NC_OUT:0:300}' ${NC_ERR:0:200} $(grep -E 'catch-up|parked' "$CASE_RF" | tr '\n' ';')"; return 1; }
  l="$(git -C "$CASE_ROOT" rev-parse HEAD)"
  [ "$(git -C "$CASE_ROOT" rev-parse HEAD^1)" = "$LC_A" ] && [ "$(git -C "$CASE_ROOT" rev-parse HEAD^2)" = "$(git -C "$CASE_ROOT" rev-parse refs/remotes/origin/main)" ] \
    || { LEG_MSG="HEAD is not the merge of A and origin/main"; return 1; }
  grep -qE "^- [0-9TZ:-]+ lane catch-up: behind — 1 commit\(s\) behind origin/main \([0-9a-f]{12}\); the merge is clean; cheap checks green \(1 early entries\)$" "$CASE_RF" \
    && grep -qE "^- [0-9TZ:-]+ base re-pass \(lane catch-up\): $LC_PR was READY at $LC_A, 1 commit\(s\) behind main — merged origin/main \([0-9a-f]{40}\) as $l before the READY park" "$CASE_RF" \
    && lc_no_ready_park || { LEG_MSG="run file: $(grep -E 'catch-up|base re-pass|parked' "$CASE_RF" | tr '\n' ';')"; return 1; }
}
# LC4: current ⇒ the READY park as before, its catch-up line first
leg_lc_current() {
  lc_setup current || return 1
  lc_call --non-interactive --result "$LC_READY"
  printf '%s' "$NC_OUT" | jq -e '.do == "park"' >/dev/null 2>&1 && grep -q "| status: ready_for_release " "$CASE_RF" \
    && in_order "$CASE_RF" "lane catch-up: current — HEAD contains origin/main (" " parked ready_for_release — PR $LC_PR READY" \
    || { LEG_MSG="want the ready_for_release park: exit $NC_RC '${NC_OUT:0:200}' ${NC_ERR:0:200} $(grep -E 'catch-up|parked' "$CASE_RF" | tr '\n' ';')"; return 1; }
}
# LC5: a second red after the fix round, the round's FAIL answer, and unknown ⇒ the escalated park, never READY
leg_lc_escalate() {
  local rd it=.supervisor/requirements/automate-followups/39a-sweep-and-janitor.md
  lc_setup clash || return 1
  # the item file, so the second GATE pass's validation gate reads `none` and the catch-up runs again
  mkdir -p "$CASE_ROOT/${it%/*}" && printf '# 39a sweep\n\n## Acceptance Criteria\n- [ ] the sweep runs\n' > "$CASE_ROOT/$it"
  lc_call --non-interactive --result "$LC_READY"
  lc_is_fix_spawn || { LEG_MSG="no fix spawn: '${NC_OUT:0:200}' ${NC_ERR:0:200}"; return 1; }
  rd="$(jq -cn --arg pr "$LC_PR" '{review_heal_result: ("REVIEW_HEAL_RESULT:\n  schema_version: 2\n  decision: READY\n  iterations: 1\n  issues_fixed: 0\n  remaining_issues: 0\n  pr_url: \"" + $pr + "\"\n  notified: true\n  rounds: 1\n  max_rounds: 5\n  fix_cycles: 0\n  repeat_check_failure: false\n  unresolved_bot_feedback: false\n  termination_reason: converged\n  rules_gate: none"), head_sha: "028cbed6b8e3588f93731d6b862f0bc334de1d96", ready_sha: "028cbed6b8e3588f93731d6b862f0bc334de1d96"}')"
  lc_call --non-interactive --result "$rd"   # the round "fixed" nothing: the catch-up still reads red
  printf '%s' "$NC_OUT" | jq -e '.do == "park"' >/dev/null 2>&1 && grep -q "| status: escalated " "$CASE_RF" \
    && grep -q '^- escalation_cause: other ' "$CASE_RF" \
    && grep -qE "^- [0-9TZ:-]+ lane catch-up re-drain READY \(converged" "$CASE_RF" \
    && grep -qE " parked escalated $LC_PR — other — lane_catchup red — .*FAIL AL-661: duplicate id .*\(after one lane catch-up fix round\)" "$CASE_RF" && lc_no_ready_park \
    || { LEG_MSG="red after the round ⇒ exit $NC_RC '${NC_OUT:0:200}' ${NC_ERR:0:200} $(sed -n '/^## Current/,$p' "$CASE_RF" | tail -n 8 | tr '\n' ';')"; return 1; }
  lc_setup conflict || return 1
  lc_call --non-interactive --result "$LC_READY"
  lc_is_fix_spawn || { LEG_MSG="no fix spawn (FAIL leg)"; return 1; }
  lc_call --non-interactive --result '{"lane_catchup": {"verdict": "FAIL", "note": "both sides rewrote the same line with opposite intent"}}'
  printf '%s' "$NC_OUT" | jq -e '.do == "park"' >/dev/null 2>&1 && grep -q "| status: escalated " "$CASE_RF" \
    && grep -qE "^- [0-9TZ:-]+ lane catch-up fix FAIL: both sides rewrote the same line with opposite intent$" "$CASE_RF" \
    && grep -qE " parked escalated $LC_PR — other — lane_catchup fix round FAIL — both sides" "$CASE_RF" && lc_no_ready_park \
    || { LEG_MSG="FAIL answer ⇒ exit $NC_RC '${NC_OUT:0:200}' ${NC_ERR:0:200} $(grep -E 'catch-up|parked' "$CASE_RF" | tr '\n' ';')"; return 1; }
  lc_setup current || return 1
  git -C "$CASE_ROOT" remote remove origin
  lc_call --non-interactive --result "$LC_READY"
  printf '%s' "$NC_OUT" | jq -e '.do == "park"' >/dev/null 2>&1 && grep -q "| status: escalated " "$CASE_RF" \
    && grep -qE " parked escalated $LC_PR — other — lane_catchup unknown — git fetch origin main failed" "$CASE_RF" && lc_no_ready_park \
    || { LEG_MSG="unknown ⇒ exit $NC_RC '${NC_OUT:0:200}' ${NC_ERR:0:200} $(grep -E 'catch-up|parked' "$CASE_RF" | tr '\n' ';')"; return 1; }
}
LEG_MSG=""
if leg_lc_clash; then ok "LC1: two branches took the same next id AL-661 ⇒ no ready_for_release park; one lane catch-up fix-round spawn, the Progress line naming 'FAIL AL-661: duplicate id'; the branch untouched"
else no "LC1: $LEG_MSG"; fi
LEG_MSG=""
if leg_lc_conflict; then ok "LC2: the base merge conflicts in notes.md ⇒ the fix-round spawn, the file named, no READY park, the checkout clean"
else no "LC2: $LEG_MSG"; fi
LEG_MSG=""
if leg_lc_behind; then ok "LC3: behind, the merge clean and green ⇒ the driver's merge of origin/main and the base re-pass spawn, no READY park yet"
else no "LC3: $LEG_MSG"; fi
LEG_MSG=""
if leg_lc_current; then ok "LC4: current ⇒ the ready_for_release park as before, after its catch-up line"
else no "LC4: $LEG_MSG"; fi
LEG_MSG=""
if leg_lc_escalate; then ok "LC5: red again after the fix round, the round's FAIL answer, or unknown (no origin) ⇒ parked escalated (other), the verdict on the park line, never READY"
else no "LC5: $LEG_MSG"; fi
# LC6: the re-check when the base moves (RECONCILE's base re-pass of a per-PR lane parked awaiting_merge, its PR now
# behind a base that took the same next id): the catch-up reads red BEFORE the driver's merge ⇒ nothing merged, nothing
# pushed, ## Current back to running and the fix-round spawn (never a red merge pushed to the PR)
LC6_PR=https://github.com/vikashruhilgit/loomwright/pull/556
LC6_BR=feature/a-per-pr
LC6_ITEM=.supervisor/requirements/automate-followups/39a-sweep-and-janitor.md
# lc_repass_setup <clash|conflict> — the per-PR lane parked awaiting_merge on LC6_PR (its drain READY), the checkout a
# git repo with a bare origin whose main moved past the lane's commit A: `clash` the same next id AL-661 (a clean
# merge, red check), `conflict` the same line of notes.md. Sets LC6_A (the lane head) and seams.lc
lc_repass_setup() {
  new_scratch "$FIX/resume-glob-finalize" || { LEG_MSG="scratch"; return 1; }
  f_claude 1
  ( cd "${CASE_ROOT:?}" || exit 1; export HOME="$CASE_HOME" && eval "export $GIT_ENV" \
      && printf '.supervisor/\n' > .gitignore \
      && git init -q --bare "$CASE_DIR/origin.git" && git remote add origin "$CASE_DIR/origin.git" && mkdir -p scripts \
      && printf '#!/usr/bin/env bash\ncase "${1:-}" in --list) echo "early: scripts/check-ids.sh" ;; *) exit 1 ;; esac\n' > scripts/ci-local.sh \
      && printf '#!/usr/bin/env bash\nd="$(grep -oE "^AL-[0-9]+" inventory.md | sort | uniq -d)"\n[ -z "$d" ] || { for i in $d; do echo "FAIL $i: duplicate id (automate-loop and automate-loop)"; done; exit 1; }\n' > scripts/check-ids.sh \
      && printf '## a\nAL-659 a\n\n## b\nAL-660 b\n' > inventory.md && printf 'n\nx\n' > notes.md \
      && git add .gitignore scripts inventory.md notes.md && git commit -qm O && git push -q origin HEAD:main \
      && git checkout -q -b "$LC6_BR" \
      && case "$1" in
           clash) sed 's/^AL-659 a$/AL-659 a\
AL-661 lane/' inventory.md > i.t && mv i.t inventory.md ;;
           conflict) printf 'n\nlane\n' > notes.md ;;
         esac && git commit -qam A \
      && git checkout -q main \
      && case "$1" in
           clash) sed 's/^AL-660 b$/AL-660 b\
AL-661 main/' inventory.md > i.t && mv i.t inventory.md ;;
           conflict) printf 'n\nmain\n' > notes.md ;;
         esac && git commit -qam M && git push -q origin HEAD:main \
      && git reset -q --hard HEAD~1 && git checkout -q "$LC6_BR" ) >/dev/null 2>&1 || { LEG_MSG="git setup ($1)"; return 1; }
  a="$(git -C "$CASE_ROOT" rev-parse HEAD)"; LC6_A="$a"
  printf '{"lane":"L1","parallel":2,"per_pr":true}\n' > "$CASE_ROOT/.supervisor/lane.json"
  printf '0\tpr view %s --json state,headRefOid,baseRefName\t{"state":"OPEN","headRefOid":"%s","baseRefName":"main"}\n0\tapi repos/vikashruhilgit/loomwright/compare/main...%s\t{"behind_by":1,"ahead_by":1}\n0\tpr view %s --json state,mergedAt\t{"state":"OPEN","mergedAt":null}\n0\tpr view %s --json state,headRefOid\t{"state":"OPEN","headRefOid":"%s"}\n0\tpr list --state open *\t[]\n0\tpr list *\t[]\n0\tauth status*\t\n' \
    "$LC6_PR" "$a" "$a" "$LC6_PR" "$LC6_PR" "$a" >> "$CASE_GH"
  in_case "$DRIVER" "$R_SEAMS" bash "$H" current-set "$CASE_RF" --item "$LC6_ITEM" --status awaiting_merge --pr "$LC6_PR" \
    --branch "$LC6_BR" --pause-reason awaiting_merge >/dev/null 2>&1 || { LEG_MSG="current-set seed refused"; return 1; }
  awk '{ print } /^- pause_reason: / && !d { print "- owned_drain_started: 2026-12-15T09:00:00Z | owned_drain_result: READY | suppressed_default_dispatch: true"; d = 1 }' \
    "$CASE_RF" > "$CASE_DIR/rf.t" && mv "$CASE_DIR/rf.t" "$CASE_RF"
  printf 'NEXT_STEP_CATCHUP_CMD=bash %s lane-catchup\n' "$HERE/automate-lanes.sh" > "$CASE_DIR/seams.lc"
}
lc_repass_call() {
  NC_OUT="$(NS_FRESH=1 in_case "$DRIVER" "$CASE_DIR/seams.lc" bash "$DRIVER" "$CASE_RF" --start pick --session-id "$P_SID" --non-interactive 2>"$CASE_DIR/nc.err")"; NC_RC=$?
  NC_ERR="$(cat "$CASE_DIR/nc.err")"
}
leg_lc_repass_clash() {
  local a
  lc_repass_setup clash || return 1
  a="$LC6_A"
  lc_repass_call
  printf '%s' "$NC_OUT" | jq -e --arg b "$LC6_BR" '.do == "spawn" and .step == "base-repass" and .what == "lane catch-up" and .branch == $b and .base == "main"
    and (.verdict_untrusted | test("FAIL AL-661: duplicate id"))' >/dev/null 2>&1 \
    || { LEG_MSG="want the lane catch-up spawn: exit $NC_RC '${NC_OUT:0:300}' ${NC_ERR:0:200} $(grep -E 'catch-up|base re-pass|parked' "$CASE_RF" | tr '\n' ';')"; return 1; }
  [ "$(git -C "$CASE_ROOT" rev-parse HEAD)" = "$a" ] && [ ! -e "$CASE_ROOT/.git/MERGE_HEAD" ] \
    || { LEG_MSG="the driver merged anyway: $(git -C "$CASE_ROOT" log --oneline -2 | tr '\n' ';')"; return 1; }
  grep -qE "^- [0-9TZ:-]+ lane catch-up \(base re-pass\): red — the merge with origin/main \([0-9a-f]{12}\): scripts/check-ids.sh — FAIL AL-661: duplicate id" "$CASE_RF" \
    && grep -q "^- item: $LC6_ITEM | status: running " "$CASE_RF" && ! grep -qE ' base re-pass: .* merged origin/main' "$CASE_RF" \
    || { LEG_MSG="run file: $(sed -n '/^## Current/,$p' "$CASE_RF" | tail -n 6 | tr '\n' ';')"; return 1; }
}
LEG_MSG=""
if leg_lc_repass_clash; then ok "LC6: RECONCILE's base re-pass of a per-PR lane whose base took the same next id ⇒ the catch-up reads red before the merge: nothing merged or pushed, ## Current running, the fix-round spawn naming the clash"
else no "LC6: $LEG_MSG"; fi
# LC7: the same re-check when a lane catch-up fix round ALREADY ran in this pick segment (its `lane catch-up fix: `
# Progress line after the item's `picked` line) and the catch-up still reads red or conflict ⇒ parked escalated
# (other), the verdict on the park line "(after one lane catch-up fix round)", as the GATE's catch-up does (LC5):
# nothing merged, nothing pushed, no second fix round and no `base re-pass` spawn (fails before the fix: the driver
# fell through to its own merge — red's merge is clean, so it was pushed with the drain's next round)
leg_lc_repass_after_round() {
  local m
  for m in clash conflict; do
    lc_repass_setup "$m" || return 1
    printf -- '- 2026-12-15T09:10:00Z lane catch-up fix: %s does not park ready — red — an earlier verdict; the lane merges origin/main, fixes it, re-checks, pushes, then the drain'"'"'s next round\n' "$LC6_PR" >> "$CASE_RF"
    lc_repass_call
    printf '%s' "$NC_OUT" | jq -e '.do == "park"' >/dev/null 2>&1 && grep -q "^- item: $LC6_ITEM | status: escalated " "$CASE_RF" \
      && grep -q '^- escalation_cause: other ' "$CASE_RF" \
      && grep -qE " parked escalated $LC6_PR — other — lane_catchup (red|conflict) — .*\(after one lane catch-up fix round\)" "$CASE_RF" \
      || { LEG_MSG="$m: want the escalated park: exit $NC_RC '${NC_OUT:0:300}' ${NC_ERR:0:200} $(sed -n '/^## Current/,$p' "$CASE_RF" | tail -n 6 | tr '\n' ';')"; return 1; }
    [ "$(git -C "$CASE_ROOT" rev-parse HEAD)" = "$LC6_A" ] && [ ! -e "$CASE_ROOT/.git/MERGE_HEAD" ] \
      && [ "$(git -C "$CASE_ROOT" rev-list --merges --count HEAD)" = 0 ] \
      || { LEG_MSG="$m: the driver merged anyway: $(git -C "$CASE_ROOT" log --oneline -2 | tr '\n' ';')"; return 1; }
    ! grep -qE ' base re-pass: .* merged origin/main' "$CASE_RF" && [ "$(grep -c ' lane catch-up fix: ' "$CASE_RF")" = 1 ] \
      || { LEG_MSG="$m: a merge or a second fix round was written: $(grep -E 'catch-up|base re-pass' "$CASE_RF" | tr '\n' ';')"; return 1; }
  done
}
LEG_MSG=""
if leg_lc_repass_after_round; then ok "LC7: RECONCILE's base re-pass re-check reads red or conflict after a fix round already ran in this pick ⇒ parked escalated (other) '(after one lane catch-up fix round)': nothing merged or pushed, no second round, no base re-pass spawn"
else no "LC7: $LEG_MSG"; fi
# LC8 (loomwright#1229): the catch-up verdict goes stale before the base re-pass merge. The GATE's catch-up reads
# `behind` against origin/main at M (clean, green); a base commit X lands right after it, taking the same next id
# AL-661 the lane added; the driver's merge then re-fetches and merges X, which no catch-up checked. What the lane
# does: the drain's next round reports READY on the merged head, and the GATE's catch-up runs again on that head
# BEFORE any park — it reads red (the duplicate id) and the lane keeps working (the fix-round spawn). So the stale
# window costs one fix round, never a READY park on unchecked code. The seam is the REAL lane-catchup, wrapped to
# push X to origin once, right after its first verdict.
leg_lc_stale_verdict() {
  local it=.supervisor/requirements/automate-followups/39a-sweep-and-janitor.md m x rd
  lc_setup behind || return 1
  mkdir -p "$CASE_ROOT/${it%/*}" && printf '# 39a sweep\n\n## Acceptance Criteria\n- [ ] the sweep runs\n' > "$CASE_ROOT/$it"
  ( cd "${CASE_ROOT:?}" || exit 1; export HOME="$CASE_HOME" && eval "export $GIT_ENV" \
      && sed 's/^AL-659 a$/AL-659 a\
AL-661 lane/' inventory.md > i.t && mv i.t inventory.md && git commit -qam A2 ) >/dev/null 2>&1 || { LEG_MSG="git setup (A2)"; return 1; }
  LC_A="$(git -C "$CASE_ROOT" rev-parse HEAD)"
  m="$(git --git-dir="$CASE_DIR/origin.git" rev-parse main)"
  cat > "$CASE_DIR/catchup-then-x.sh" <<SH
#!/usr/bin/env bash
bash "$HERE/automate-lanes.sh" lane-catchup "\$@"
[ -e "$CASE_DIR/x.pushed" ] && exit 0
: > "$CASE_DIR/x.pushed"
( export HOME="$CASE_HOME"; eval "export $GIT_ENV"; git clone -q -b main "$CASE_DIR/origin.git" "$CASE_DIR/x" && cd "$CASE_DIR/x" \\
    && sed 's/^AL-660 b\$/AL-660 b\\
AL-661 main/' inventory.md > i.t && mv i.t inventory.md && git commit -qam X && git push -q origin HEAD:main ) >"$CASE_DIR/x.err" 2>&1
exit 0
SH
  printf 'NEXT_STEP_CATCHUP_CMD=bash %s\n' "$CASE_DIR/catchup-then-x.sh" > "$CASE_DIR/seams.lc"
  lc_call --non-interactive --result "$LC_READY"
  x="$(git --git-dir="$CASE_DIR/origin.git" rev-parse main)"
  printf '%s' "$NC_OUT" | jq -e '.do == "spawn" and .what == "base re-pass"' >/dev/null 2>&1 \
    || { LEG_MSG="want the base re-pass spawn: exit $NC_RC '${NC_OUT:0:300}' ${NC_ERR:0:200} $(grep -E 'catch-up|base re-pass|parked' "$CASE_RF" | tr '\n' ';')"; return 1; }
  # the window is real: the catch-up checked M, the driver merged X (an unchecked base commit) into the branch
  [ "$x" != "$m" ] && [ "$(git -C "$CASE_ROOT" rev-parse HEAD^2)" = "$x" ] \
    && grep -qE "^- [0-9TZ:-]+ lane catch-up: behind — 1 commit\(s\) behind origin/main \(${m:0:12}\); the merge is clean; cheap checks green" "$CASE_RF" \
    && grep -qE "^- [0-9TZ:-]+ base re-pass \(lane catch-up\): .* merged origin/main \($x\) as " "$CASE_RF" \
    || { LEG_MSG="x.err: $(cat "$CASE_DIR/x.err" 2>/dev/null | tr "\n" ";") the stale window did not reproduce (M ${m:0:12}, X ${x:0:12}, HEAD^2 $(git -C "$CASE_ROOT" rev-parse --short=12 HEAD^2)): $(grep -E 'catch-up|base re-pass' "$CASE_RF" | tr '\n' ';')"; return 1; }
  # the drain's next round reports READY on the merged head: the GATE's catch-up reads it again before any park
  rd="$(jq -cn --arg pr "$LC_PR" '{review_heal_result: ("REVIEW_HEAL_RESULT:\n  schema_version: 2\n  decision: READY\n  iterations: 1\n  issues_fixed: 0\n  remaining_issues: 0\n  pr_url: \"" + $pr + "\"\n  notified: true\n  rounds: 1\n  max_rounds: 5\n  fix_cycles: 0\n  repeat_check_failure: false\n  unresolved_bot_feedback: false\n  termination_reason: converged\n  rules_gate: none"), head_sha: "028cbed6b8e3588f93731d6b862f0bc334de1d96", ready_sha: "028cbed6b8e3588f93731d6b862f0bc334de1d96"}')"
  lc_call --non-interactive --result "$rd"
  lc_is_fix_spawn || { LEG_MSG="want the lane catch-up fix spawn after the re-pass drain: exit $NC_RC '${NC_OUT:0:300}' ${NC_ERR:0:200} $(sed -n '/^## Current/,$p' "$CASE_RF" | tail -n 8 | tr '\n' ';')"; return 1; }
  printf '%s' "$NC_OUT" | jq -e '.verdict_untrusted | test("FAIL AL-661: duplicate id")' >/dev/null 2>&1 \
    && grep -qE "^- [0-9TZ:-]+ lane catch-up: red — HEAD: scripts/check-ids.sh — FAIL AL-661: duplicate id" "$CASE_RF" && lc_no_ready_park \
    || { LEG_MSG="want the red re-check on the merged head, no READY park: ${NC_OUT:0:200} $(grep -E 'catch-up|parked' "$CASE_RF" | tr '\n' ';')"; return 1; }
}
LEG_MSG=""
if leg_lc_stale_verdict; then ok "LC8 (#1229): a base commit lands between the catch-up (behind, at M) and the base re-pass merge (X, the same next id) ⇒ the driver merges the unchecked X, and the GATE's catch-up after the re-pass drain reads red on that head ⇒ the fix-round spawn, never a READY park"
else no "LC8 (#1229): $LEG_MSG"; fi
