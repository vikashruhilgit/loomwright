# test-automate-next-step.d/27-head-moved.sh — part of test-automate-next-step.sh (TNS_PARTS / TNS_GROUPS / its
# `pg_want 27-head-moved` line): RECONCILE's head-moved re-drain. A parked item (awaiting_merge on a READY drain, or
# escalated on a head-tied check cause) whose PR head moved on the forge PAST this checkout — an owner's "Update
# branch" merge of main, made on GitHub because strict branch protection needs the head current before a merge —
# has had no drain at its new head: the newest review there was never read. Before this route the --resume fell to
# the terminal open-PR park and the lane had no way back to a fix pass (run automate-2026-12-17-202218, lane L2,
# PR #1233: escalated check_pending at a19ea6e9, main merged in on GitHub as 11ae6c62, whose review raised a
# finding nobody routed back). Now: the checkout fast-forwards to the PR head (never a merge, never a push), ## Current
# goes back to running, ONE `head moved:` Progress line, and the settle re-drain spawn runs the drain's next round
# at the new head, whose DRAIN report goes through drain-result and GATE as any re-drain.
# Sourced by the runner; run directly it re-enters the runner for this part alone.
if [ "${BASH_SOURCE[0]}" = "$0" ]; then
  exec "${BASH:-bash}" "$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)/test-automate-next-step.sh" --part 27-head-moved
fi
echo "-- HM. RECONCILE's head-moved re-drain of a parked PR whose head moved on the forge past the checkout"
HM_PR=https://github.com/vikashruhilgit/loomwright/pull/1233
HM_BR=feature/ci-check-blocks-unexplained-jargon
HM_ITEM=.supervisor/requirements/automate-followups/39a-sweep-and-janitor.md
# hm_setup <park: escalated|awaiting_merge|escalated_other> <move: ff|none|diverged> <mergeable> — the
# resume-glob-finalize run, its ## Current parked as given; the scratch checkout a lane with an origin (a bare repo):
# base commit O on main, the PR branch's commit A (pushed, checked out here), then main gains M and — <move> ff — the
# forge's "Update branch" merge B = merge(A, M) lands on origin's PR branch only (this checkout stays at A). The PR
# reads OPEN at B (at A for none), <mergeable>, and GitHub's compare A...B reads `ahead` (`diverged` for diverged).
# Sets HM_A HM_B
hm_setup() {
  local park="$1" move="$2" mergeable="$3" st cmpst
  new_scratch "$FIX/resume-glob-finalize" || { LEG_MSG="scratch"; return 1; }
  f_claude 1
  ( cd "${CASE_ROOT:?}" || exit 1; export HOME="$CASE_HOME" && eval "export $GIT_ENV" \
      && git init -q --bare "$CASE_DIR/origin.git" && git remote add origin "$CASE_DIR/origin.git" \
      && printf '0\n' > f && git add f && git commit -qm O && git push -q origin HEAD:main \
      && git checkout -q -b "$HM_BR" && printf 'a\n' > g && git add g && git commit -qm A && git push -q origin "HEAD:$HM_BR" \
      && git clone -q -b main "$CASE_DIR/origin.git" "$CASE_DIR/forge" && cd "$CASE_DIR/forge" \
      && printf 'm\n' > h && git add h && git commit -qm M && git push -q origin HEAD:main \
      && git checkout -q "$HM_BR" && git merge -q --no-ff --no-edit -m "Merge branch 'main' into $HM_BR" main \
      && git push -q origin "HEAD:$HM_BR" ) >/dev/null 2>&1 || { LEG_MSG="git setup"; return 1; }
  HM_A="$(git -C "$CASE_ROOT" rev-parse HEAD)"; HM_B="$(git -C "$CASE_DIR/forge" rev-parse HEAD)"
  # HM_NOLANE=1: a plain (non-lane) run's checkout — no lane.json; the route is the same (HM7)
  [ "${HM_NOLANE:-}" = 1 ] || printf '{"lane":"L2","parallel":2,"per_pr":true}\n' > "$CASE_ROOT/.supervisor/lane.json"
  if [ "$move" = none ]; then st="$HM_A"; else st="$HM_B"; fi
  if [ "$move" = diverged ]; then cmpst=diverged; else cmpst=ahead; fi
  printf '0\tpr view %s --json state,headRefOid,mergeable\t{"state":"OPEN","headRefOid":"%s","mergeable":"%s"}\n0\tapi repos/vikashruhilgit/loomwright/compare/%s...%s\t{"status":"%s","behind_by":%s,"ahead_by":1}\n0\tpr view %s --json state,mergedAt\t{"state":"OPEN","mergedAt":null}\n0\tpr view %s --json state,headRefOid\t{"state":"OPEN","headRefOid":"%s"}\n0\tpr list --state open *\t[]\n0\tpr list *\t[]\n0\tauth status*\t\n' \
    "$HM_PR" "$st" "$mergeable" "$HM_A" "$st" "$cmpst" "$([ "$cmpst" = diverged ] && echo 1 || echo 0)" "$HM_PR" "$HM_PR" "$st" >> "$CASE_GH"
  case "$park" in
    awaiting_merge)
      in_case "$DRIVER" "$R_SEAMS" bash "$H" current-set "$CASE_RF" --item "$HM_ITEM" --status awaiting_merge --pr "$HM_PR" \
        --branch "$HM_BR" --pause-reason awaiting_merge >/dev/null 2>&1 || { LEG_MSG="current-set seed refused"; return 1; }
      awk '{ print } /^- pause_reason: / && !d { print "- owned_drain_started: 2026-12-17T20:30:00Z | owned_drain_result: READY | suppressed_default_dispatch: true"; d = 1 }' \
        "$CASE_RF" > "$CASE_DIR/rf.t" && mv "$CASE_DIR/rf.t" "$CASE_RF" ;;
    escalated|escalated_other)
      in_case "$DRIVER" "$R_SEAMS" bash "$H" current-set "$CASE_RF" --item "$HM_ITEM" --status escalated --pr "$HM_PR" \
        --branch "$HM_BR" --pause-reason escalated >/dev/null 2>&1 || { LEG_MSG="current-set seed refused"; return 1; }
      if [ "$park" = escalated ]; then
        in_case "$DRIVER" "$R_SEAMS" bash "$H" current-escalation "$CASE_RF" --cause check_pending --check ci --sha "$HM_A" >/dev/null 2>&1 \
          || { LEG_MSG="escalation seed refused"; return 1; }
      else
        in_case "$DRIVER" "$R_SEAMS" bash "$H" current-escalation "$CASE_RF" --cause other --sha "$HM_A" >/dev/null 2>&1 \
          || { LEG_MSG="escalation seed refused"; return 1; }
      fi ;;
  esac
  return 0
}
hm_call() { NS_FRESH=1 ns_call "$@"; }
hm_is_spawn() { printf '%s' "$NC_OUT" | jq -e --arg b "$HM_B" \
  '.do == "spawn" and .step == "settle" and .what == "settle re-drain" and .head_sha == $b
   and (.drain_invocation | startswith("/review-pr "))' >/dev/null 2>&1; }
hm_is_open_park() { printf '%s' "$NC_OUT" | jq -e '.do == "park" and .step == "reconcile"' >/dev/null 2>&1 && ! grep -q 'head moved:' "$CASE_RF"; }
hm_ready() { jq -cn --arg pr "$HM_PR" --arg h "$HM_B" '{review_heal_result: ("REVIEW_HEAL_RESULT:\n  schema_version: 2\n  decision: READY\n  iterations: 1\n  issues_fixed: 1\n  remaining_issues: 0\n  pr_url: \"" + $pr + "\"\n  notified: true\n  rounds: 2\n  max_rounds: 5\n  fix_cycles: 1\n  repeat_check_failure: false\n  unresolved_bot_feedback: false\n  termination_reason: converged\n  rules_gate: none"), head_sha: $h, ready_sha: $h}'; }

# HM1: the live gap — escalated check_pending at A, the forge merged main in as B ⇒ the checkout fast-forwards to B,
# the escalation cleared, ## Current running, ONE `head moved:` line, the settle re-drain spawn at B; its READY
# report runs through GATE to a park with the re-drain lines pinned
leg_hm_escalated() {
  local drv="$1"
  hm_setup escalated ff MERGEABLE || return 1
  hm_call "$drv" --start pick --session-id "$P_SID" --non-interactive
  hm_is_spawn || { LEG_MSG="escalated check_pending, head moved A→B on the forge ⇒ not the settle re-drain at B: exit $NC_RC '${NC_OUT:0:260}' ${NC_ERR:0:200}"; return 1; }
  [ "$(git -C "$CASE_ROOT" rev-parse HEAD)" = "$HM_B" ] || { LEG_MSG="the checkout was not fast-forwarded to B: HEAD $(git -C "$CASE_ROOT" rev-parse --short HEAD)"; return 1; }
  grep -q "^- item: $HM_ITEM | status: running " "$CASE_RF" && ! grep -q '^- escalation_cause: check_pending' "$CASE_RF" \
    && grep -qE "^- [0-9TZ:-]+ head moved: $HM_PR parked escalated check_pending at $HM_A; its head moved on the forge to $HM_B \(no drain has run there\) — fast-forwarded the checkout; re-entering the drain at $HM_B" "$CASE_RF" \
    || { LEG_MSG="at the spawn: $(sed -n '/^## Current/,/^## Progress/p' "$CASE_RF" | tr '\n' ';') $(grep 'head moved' "$CASE_RF")"; return 1; }
  [ "$(grep -c 'head moved:' "$CASE_RF")" = 1 ] || { LEG_MSG="want ONE head moved line"; return 1; }
  hm_call "$drv" --result "$(hm_ready)"
  printf '%s' "$NC_OUT" | jq -e '.do == "park"' >/dev/null 2>&1 \
    || { LEG_MSG="the re-drain's READY report did not reach a park: exit $NC_RC '${NC_OUT:0:220}' ${NC_ERR:0:200}"; return 1; }
  grep -qE "^- [0-9TZ:-]+ settle re-drain READY \(converged" "$CASE_RF" \
    || { LEG_MSG="re-drain line missing: $(sed -n '/^## Current/,$p' "$CASE_RF" | tail -n 12 | tr '\n' ';')"; return 1; }
  return 0
}
# HM2: an awaiting_merge park on a READY drain, the same forge-side move ⇒ the same route (the READY was read at A,
# never at B: the owner's rule "the newest review of the current head is clean" is unproven until a drain runs at B)
leg_hm_ready_park() {
  local drv="$1"
  hm_setup awaiting_merge ff MERGEABLE || return 1
  hm_call "$drv" --start pick --session-id "$P_SID" --non-interactive
  hm_is_spawn || { LEG_MSG="awaiting_merge READY, head moved ⇒ not the settle re-drain at B: exit $NC_RC '${NC_OUT:0:260}' ${NC_ERR:0:200}"; return 1; }
  [ "$(git -C "$CASE_ROOT" rev-parse HEAD)" = "$HM_B" ] \
    && grep -qE "^- [0-9TZ:-]+ head moved: $HM_PR parked awaiting_merge at $HM_A; its head moved on the forge to $HM_B" "$CASE_RF" \
    || { LEG_MSG="HEAD $(git -C "$CASE_ROOT" rev-parse --short HEAD); $(grep 'head moved' "$CASE_RF")"; return 1; }
  return 0
}
# HM3: never due ⇒ the open-PR park as before, the checkout untouched: the head did not move; the forge head is not a
# descendant of the checkout (diverged: a rewrite, or local commits); the PR not MERGEABLE; an escalated `other` park
# (the owner's call, never re-drained on a move)
leg_hm_not_due() {
  local drv="$1" c
  for c in "escalated none MERGEABLE" "escalated diverged MERGEABLE" "escalated ff CONFLICTING" "escalated_other ff MERGEABLE" "awaiting_merge none MERGEABLE"; do
    # shellcheck disable=SC2086
    hm_setup $c || return 1
    hm_call "$drv" --start pick --session-id "$P_SID" --non-interactive
    hm_is_open_park || { LEG_MSG="$c ⇒ '${NC_OUT:0:200}' ${NC_ERR:0:120} (want the open-PR park)"; return 1; }
    [ "$(git -C "$CASE_ROOT" rev-parse HEAD)" = "$HM_A" ] || { LEG_MSG="$c: the checkout was changed"; return 1; }
  done
  return 0
}
# HM4: the drain's own state file guards a second drain at the same head. Seeded with a decision at the forge head B,
# the route is not due (a drain already ran there): the open-PR park as before, the checkout untouched. Control: the
# same file recording the parked head A instead keeps it due, so the guard reads B only, never any state file.
hm_seed_state() { # <head_sha>
  local hash d="$CASE_ROOT/.supervisor/review-heal"
  hash="$(printf '%s' "$HM_PR" | shasum | cut -d' ' -f1)"; mkdir -p "$d"
  jq -cn --arg h "$1" '{decision: "ESCALATED", head_sha: $h}' > "$d/$hash.next-step.json"
}
leg_hm_drain_ran() {
  local drv="$1"
  hm_setup escalated ff MERGEABLE || return 1
  hm_seed_state "$HM_B"
  hm_call "$drv" --start pick --session-id "$P_SID" --non-interactive
  hm_is_open_park || { LEG_MSG="a drain state at B ⇒ '${NC_OUT:0:200}' ${NC_ERR:0:120} (want the open-PR park)"; return 1; }
  [ "$(git -C "$CASE_ROOT" rev-parse HEAD)" = "$HM_A" ] || { LEG_MSG="a drain state at B: the checkout was changed"; return 1; }
  hm_setup escalated ff MERGEABLE || return 1
  hm_seed_state "$HM_A"
  hm_call "$drv" --start pick --session-id "$P_SID" --non-interactive
  hm_is_spawn || { LEG_MSG="control: a drain state at A ⇒ not the re-drain at B: '${NC_OUT:0:200}' ${NC_ERR:0:120}"; return 1; }
  return 0
}
# HM6: a drain state whose head_sha is not a 7-40 char hex sha names no head, so it never reads as "a drain already
# ran at B": still due (the re-drain at B). Empty and non-hex values were already safe; a short hex value (B's own
# first 1 or 6 chars) is what a bare prefix match misreads as "ran at B" — those legs fail without the hex check.
leg_hm_bad_state_sha() {
  local drv="$1" bad
  for bad in "" "not-a-sha" "${HM_B:0:1}" "${HM_B:0:6}"; do
    hm_setup escalated ff MERGEABLE || return 1
    hm_seed_state "$bad"
    hm_call "$drv" --start pick --session-id "$P_SID" --non-interactive
    hm_is_spawn || { LEG_MSG="drain state head_sha '$bad' ⇒ not the re-drain at B: '${NC_OUT:0:200}' ${NC_ERR:0:120}"; return 1; }
  done
  return 0
}
# HM5: the route is due, but the step's own fast-forward cannot run — origin unreachable (the fetch fails), or an
# untracked file in the checkout that B adds (the --ff-only merge refuses). Either ⇒ a non-zero exit naming it and
# nothing written: still escalated check_pending, no head moved line, the checkout still at A; --resume retries
hm_unchanged() { grep -q "^- item: $HM_ITEM | status: escalated " "$CASE_RF" && grep -q '^- escalation_cause: check_pending ' "$CASE_RF" \
  && ! grep -q 'head moved:' "$CASE_RF" && [ "$(git -C "$CASE_ROOT" rev-parse HEAD)" = "$HM_A" ]; }
leg_hm_ff_fails() {
  local drv="$1"
  hm_setup escalated ff MERGEABLE || return 1
  git -C "$CASE_ROOT" remote set-url origin "$CASE_DIR/no-such-origin.git"
  hm_call "$drv" --start pick --session-id "$P_SID" --non-interactive
  [ "$NC_RC" != 0 ] && grep -q "git fetch origin $HM_BR failed" <<<"$NC_ERR" && hm_unchanged \
    || { LEG_MSG="fetch fails ⇒ rc $NC_RC err '${NC_ERR:0:200}' $(sed -n '/^## Current/,/^## Progress/p' "$CASE_RF" | tr '\n' ';')"; return 1; }
  hm_setup escalated ff MERGEABLE || return 1
  printf 'local\n' > "$CASE_ROOT/h"   # untracked; B adds h
  hm_call "$drv" --start pick --session-id "$P_SID" --non-interactive
  [ "$NC_RC" != 0 ] && grep -q "cannot fast-forward to $HM_B" <<<"$NC_ERR" && hm_unchanged \
    || { LEG_MSG="ff refused ⇒ rc $NC_RC err '${NC_ERR:0:200}' $(sed -n '/^## Current/,/^## Progress/p' "$CASE_RF" | tr '\n' ';')"; return 1; }
  return 0
}
LEG_MSG=""
if leg_hm_escalated "$DRIVER"; then ok "HM1: escalated check_pending at A, the forge merged main in as B (PR #1233's shape) ⇒ fast-forward to B, running, one head moved line, the settle re-drain at B; its READY report reaches a park"
else no "HM1: $LEG_MSG"; fi
LEG_MSG=""
if leg_hm_ready_park "$DRIVER"; then ok "HM2: an awaiting_merge READY park whose head moved on the forge ⇒ the same re-drain at the new head"
else no "HM2: $LEG_MSG"; fi
LEG_MSG=""
if leg_hm_not_due "$DRIVER"; then ok "HM3: head unmoved, diverged, not MERGEABLE, or escalated other ⇒ the open-PR park as before, the checkout untouched"
else no "HM3: $LEG_MSG"; fi
LEG_MSG=""
if leg_hm_drain_ran "$DRIVER"; then ok "HM4: the drain's own state records a decision at the forge head ⇒ not due (the open-PR park, checkout untouched); control: the state at the parked head ⇒ still due"
else no "HM4: $LEG_MSG"; fi
LEG_MSG=""
if leg_hm_bad_state_sha "$DRIVER"; then ok "HM6: a drain state whose head_sha names no head (empty, non-hex, or a 1/6-char prefix of B) ⇒ still due (the re-drain at B)"
else no "HM6: $LEG_MSG"; fi
# HM7: the route is not lane-only — a plain /automate run parked the same way (no .supervisor/lane.json) has the
# same gap when the owner updates the PR's branch on GitHub, and its --resume re-drains it exactly as HM1.
leg_hm_plain_run() {
  local rc=0
  HM_NOLANE=1 leg_hm_escalated "$1" || rc=1
  [ "$rc" = 0 ] && [ -f "$CASE_ROOT/.supervisor/lane.json" ] && { LEG_MSG="HM7 setup wrote a lane.json"; rc=1; }
  [ "$rc" = 0 ] || LEG_MSG="plain run: $LEG_MSG"
  return "$rc"
}
LEG_MSG=""
if leg_hm_plain_run "$DRIVER"; then ok "HM7: a plain (non-lane) run parked escalated check_pending, head moved on the forge ⇒ the same fast-forward and settle re-drain at B as HM1"
else no "HM7: $LEG_MSG"; fi
LEG_MSG=""
if leg_hm_ff_fails "$DRIVER"; then ok "HM5: due, but the fetch fails or the fast-forward is refused ⇒ a non-zero exit naming it, nothing written (still escalated, no head moved line, checkout at A)"
else no "HM5: $LEG_MSG"; fi
