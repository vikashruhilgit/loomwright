if [ "${BASH_SOURCE[0]}" = "$0" ]; then exec "${BASH:-bash}" "$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)/test-automate-next-step.sh" --part 06-running-system; fi
echo "-- V7. running system (Validation 3 of automate-speed/07): PICK → RUN → DRAIN → the tail, one item"
V7="$WORK/v7"; mkdir -p "$V7/fx"
V7_PR=https://github.com/example/scratch/pull/9
cat > "$V7/fx/input.md" <<'EOF'
# Automate Run: v7 scratch backlog
## Status: running
## Source
- backlog .supervisor/requirements/v7/_BACKLOG.md
## Run Config
- mode: safe | limit: 5 | trust_unprotected: false
- auto_review_original: absent | config_backup: automate-2026-10-17-000000.config-backup.json
## Queue
- [ ] .supervisor/requirements/v7/01-scratch-item.md
- [ ] .supervisor/requirements/v7/02-next-item.md
## Current
- item: .supervisor/requirements/v7/01-scratch-item.md | status: running | pr: null | branch: null
- pause_reason: null
## Progress
- 2026-10-17T09:00:00Z picked .supervisor/requirements/v7/01-scratch-item.md
EOF
printf 'run: automate-2026-10-17-000000\nscratch: Validation 3 of automate-speed/07\n' > "$V7/fx/source"
mkdir -p "$V7/fx/tree/dot-supervisor/requirements/v7"
printf '# Scratch item\n\n## Status: pending\n\n## Task\nA one-line doc change.\n' > "$V7/fx/tree/dot-supervisor/requirements/v7/01-scratch-item.md"
printf '0\tpr view %s --json headRefOid\t{"headRefOid":"2222222222222222222222222222222222222222"}\n0\tpr view %s --json files,additions,deletions,changedFiles\t{"files":[{"path":"README.md"}],"additions":1,"deletions":0,"changedFiles":1}\n0\tpr view %s --json state\t{"state":"OPEN"}\n' "$V7_PR" "$V7_PR" "$V7_PR" > "$V7/fx/gh.stub"
V7_SUP="$(printf 'SUPERVISOR_RESULT:\n  schema_version: 1\n  task_id: v7\n  status: completed\n  pr_url: %s\n  branch: feature/v7-scratch\n  subtasks_completed: 1\n  subtasks_failed: 0\n  heal_loop_ran: true\n  heal_iterations: 1\n  heal_decision: PASS\n  heal_fixable_issues_fixed: 0\n  heal_remaining_issues: 0\n  summary: "one-line doc change"\n' "$V7_PR")"
V7_RH="$(printf 'REVIEW_HEAL_RESULT:\n  schema_version: 2\n  decision: READY\n  iterations: 1\n  issues_fixed: 0\n  remaining_issues: 0\n  pr_url: "%s"\n  notified: true\n  rounds: 1\n  fix_cycles: 0\n  repeat_check_failure: false\n  unresolved_bot_feedback: false\n  termination_reason: converged\n' "$V7_PR")"
if new_scratch "$V7/fx"; then
  hold="$(NS_REAL_LOCK=1 in_case "$DRIVER" /dev/null bash -c 'LOOMWRIGHT_HOLDER_PID='"$$"' bash "'"$HERE"'/run-lock.sh" acquire --owner "automate:'"$CASE_RUN"'" 2>&1')"; hrc=$?
  o1="$(NS_REAL_LOCK=1 in_case "$DRIVER" /dev/null bash "$DRIVER" "$CASE_RF" --start run --non-interactive --session-id v7-loop 2>"$V7/e1")"; r1=$?
  c1="$([ -f "$CASE_ROOT/.supervisor/config.json" ] && jq -c . "$CASE_ROOT/.supervisor/config.json")"
  o2="$(NS_REAL_LOCK=1 in_case "$DRIVER" /dev/null bash "$DRIVER" "$CASE_RF" \
    --result "$(jq -cn --arg t "$V7_SUP" '{supervisor_result: $t, session_id: "auto-2026-10-17-090001", run_note: "SUPERVISOR_RESULT completed: heal PASS, 1 review"}')" 2>"$V7/e2")"; r2=$?
  c2="$([ -f "$CASE_ROOT/.supervisor/config.json" ] && echo present || echo absent)"
  o3="$(NS_REAL_LOCK=1 in_case "$DRIVER" /dev/null bash "$DRIVER" "$CASE_RF" \
    --result "$(jq -cn --arg t "$V7_RH" '{review_heal_result: $t, ready_sha: "2222222222222222222222222222222222222222", progress_notes: ["drain round 1: 0 validated findings; ci green on 2222222"], drain_note: "converged, 1 round, 0 fix cycles; ci green on 2222222"}')" 2>"$V7/e3")"; r3=$?
  st_after="$(NS_REAL_LOCK=1 in_case "$DRIVER" /dev/null bash "$HERE/run-lock.sh" status 2>&1)"
  echo "V3-07> acquire (PICK's lock, real run-lock.sh): exit $hrc"
  echo "V3-07> call 1 --start run: exit $r1, $(printf '%s' "$o1" | jq -c '{do, step, what, invocation}' 2>/dev/null); config.json at the spawn: $c1"
  echo "V3-07> call 2 RUN report: exit $r2, $(printf '%s' "$o2" | jq -c '{do, step, what, invocation, head_sha}' 2>/dev/null); config.json at the drain spawn: $c2"
  echo "V3-07> call 3 DRAIN report: exit $r3, $(printf '%s' "$o3" | jq -c '{do, step, pause_reason, message}' 2>/dev/null)"
  echo "V3-07> ## Progress, auto_review suppressed .. drain READY:"
  sed -n '/auto_review suppressed/,/ drain READY /p' "$CASE_RF" | sed 's/^/V3-07>   /'
  echo "V3-07> ## Progress after it:"; sed -n '/ drain READY /,$p' "$CASE_RF" | sed '1d; s/^/V3-07>   /'
  echo "V3-07> run-lock.sh status after: $st_after"
  if [ "$hrc$r1$r2$r3" = 0000 ] && [ "$c1" = '{"auto_review":false}' ] && [ "$c2" = absent ] \
     && printf '%s' "$o1" | jq -e '.what == "/autonomous run" and .invocation == "/autonomous --single-iteration --requirement .supervisor/requirements/v7/01-scratch-item.md --non-interactive-fallback"' >/dev/null 2>&1 \
     && printf '%s' "$o2" | jq -e --arg p "$V7_PR" '.what == "owned drain" and .invocation == ("/review-pr " + $p + " --until-mergeable --no-auto-postmortem") and .head_sha == "2222222222222222222222222222222222222222"' >/dev/null 2>&1 \
     && printf '%s' "$o3" | jq -e '.do == "park" and .pause_reason == "awaiting_merge"' >/dev/null 2>&1 \
     && in_order "$CASE_RF" "auto_review suppressed (backup automate-2026-10-17-000000.config-backup.json)" "auto_review restored (config-restore: original absent)" \
          "session_id auto-2026-10-17-090001" "ran /autonomous → PR $V7_PR (SUPERVISOR_RESULT completed" \
          "owned drain started — /review-pr $V7_PR --until-mergeable --no-auto-postmortem @ 2222222222222222222222222222222222222222" \
          "drain round 1: 0 validated findings" "drain READY (converged, 1 round, 0 fix cycles" "validation-gate: none" "parked awaiting_merge $V7_PR" \
     && grep -qE -- '^- owned_drain_started: [0-9]{4}-[0-9TZ:-]+ \| owned_drain_result: READY \| suppressed_default_dispatch: true$' "$CASE_RF" \
     && grep -qF -- "- item: .supervisor/requirements/v7/01-scratch-item.md | status: awaiting_merge | pr: $V7_PR | branch: feature/v7-scratch" "$CASE_RF" \
     && [ -s "$CASE_ROOT/.supervisor/automate/$CASE_RUN.review-heal-result.md" ] && [ -s "$CASE_ROOT/.supervisor/automate/$CASE_RUN.supervisor-result.md" ] \
     && grep -q '"source":"automate_drain"' "$CASE_ROOT/.supervisor/postmortem/results.jsonl" \
     && ! grep -q "automate:$CASE_RUN" <<<"$st_after"; then
    ok "V7: PICK → RUN (suppress, /autonomous spawn, restore) → DRAIN (owned-drain spawn, pinned lines, sidecars, learning line) → awaiting_merge park; the real run lock released"
  else
    no "V7: drive wrong (acquire $hrc, calls $r1/$r2/$r3: $(cat "$V7/e1" "$V7/e2" "$V7/e3" | head -n 4 | tr '\n' ' '))"
  fi
else
  no "V7: scratch repo not built"
fi

echo "-- V8. running system (Validation 3 of automate-speed/08): a run parked awaiting_merge whose PR merged, through the resume entry"
if new_scratch "$FIX/reconcile-closeout-merged"; then
  o8="$(NS_REAL_LOCK=1 in_case "$DRIVER" /dev/null bash "$DRIVER" --resume "$CASE_ROOT/.supervisor/automate" --run "$CASE_RUN" \
    --non-interactive --session-id auto-2026-10-17-080000 2>"$WORK/v8.err")"; r8=$?
  st8="$(NS_REAL_LOCK=1 in_case "$DRIVER" /dev/null bash "$HERE/run-lock.sh" status 2>&1)"
  echo "V3-08> --resume <automate_dir> --run $CASE_RUN --non-interactive (gh stub: PR #555 MERGED): exit $r8, $(printf '%s' "$o8" | jq -c '{do, step, what, invocation}' 2>/dev/null)"
  echo "V3-08> ## Progress, the closeout lines through the next picked line:"
  sed -n '/ closeout https:\/\/github.com\/vikashruhilgit\/loomwright\/pull\/555: /,/ picked /p' "$CASE_RF" | sed 's/^/V3-08>   /'
  echo "V3-08> ## Status / ## Current after it:"; grep -E '^## Status: |^- item: |^- pause_reason: ' "$CASE_RF" | sed 's/^/V3-08>   /'
  echo "V3-08> run-lock.sh status (PICK holds it through RUN): $(printf '%s' "$st8" | head -n 1)"
  if [ "$r8" = 0 ] && printf '%s' "$o8" | jq -e '.do == "spawn" and .what == "/autonomous run" and .invocation == "/autonomous --single-iteration --requirement .supervisor/requirements/parallel-automate/18-backlog-board-and-right-size.md --non-interactive-fallback"' >/dev/null 2>&1 \
     && in_order "$CASE_RF" "closeout https://github.com/vikashruhilgit/loomwright/pull/555: closeout: reconciled" "trail-unstage: unstaged" \
          "picked .supervisor/requirements/parallel-automate/18-backlog-board-and-right-size.md" \
     && [ "$(grep -c '^- trail-gate: clear' "$CASE_RF")" = 2 ] && grep -q ' auto_review suppressed (backup ' < <(tail -n 1 "$CASE_RF") \
     && grep -qx '## Status: running' "$CASE_RF" \
     && grep -qxF -- '- [x] .supervisor/requirements/automate-followups/39a-sweep-and-janitor.md' "$CASE_RF" \
     && grep -qF -- '- item: .supervisor/requirements/parallel-automate/18-backlog-board-and-right-size.md | status: running | pr: null | branch: null' "$CASE_RF" \
     && grep -q "automate:$CASE_RUN" <<<"$st8"; then
    ok "V8: resume → PICK (real run lock) → RECONCILE closeout of the merged PR → trail gate / un-stage → current-set + picked → the /autonomous spawn"
  else
    no "V8: drive wrong (exit $r8: $(head -n 3 "$WORK/v8.err" | tr '\n' ' '))"
  fi
else
  no "V8: scratch repo not built"
fi

# ---- VR — the validation gate runs a running-system step that can run before merge (run automate-2026-12-09-005520
# L3: `validation-gate: unrun — V2 Running system — tuning run` asked AUT-WAIVE for `node selvedge/eval/harness.mjs
# run --set tuning`, which runs on the PR branch). The owner's rule: validate before merge when possible; waive, merge,
# then validate only when it is not. The step's own text decides: a local command and no deploy / production /
# after-merge words ⇒ the `validation run` spawn, never AUT-WAIVE; a FAIL is fixed on the PR (escalated park, no
# waiver offered); a step that names a deploy / staging, or no command at all, still asks AUT-WAIVE.
echo "-- VR. validation gate: a pre-merge-runnable running-system step runs, never AUT-WAIVE"
VR_PR=https://github.com/vikashruhilgit/loomwright/pull/537
VR_READY='{"drain_result":"READY","termination_reason":"converged","ready_sha":"8f8a52d"}'
VR_ITEM_REL=.supervisor/requirements/automate-speed/01-question-gates-dont-stall.md
vr_case() { # <V3 text> — the AUT-WAIVE fixture with its V3 entry replaced; seams none
  new_scratch "$FIX/gate-validation-waive" || return 1
  VR_V3="$1" awk 'BEGIN { t = ENVIRON["VR_V3"] } /^3\. Running system: / { print t; next } { print }' "$CASE_ROOT/$VR_ITEM_REL" > "$CASE_DIR/item.t" \
    && mv "$CASE_DIR/item.t" "$CASE_ROOT/$VR_ITEM_REL" && : > "$CASE_DIR/seams.none"
}
vr_call() { VR_OUT="$(in_case "$DRIVER" "$CASE_DIR/seams.none" bash "$DRIVER" "$CASE_RF" "$@" 2>"$CASE_DIR/vr.err")"; VR_RC=$?; }
vr_jq() { printf '%s' "$VR_OUT" | jq "$@" 2>/dev/null; }

# VR1 — runnable ⇒ the spawn (step, command, evidence file), no ask; its FAIL ⇒ the escalated park, still no ask
if vr_case '3. **Running system — tuning run:** `node selvedge/eval/harness.mjs run --set tuning` on the new engine version writes a report in which false-PASS is 0 of 12.'; then
  vr_call --result "$VR_READY"; o1="$VR_OUT"; r1=$VR_RC
  vr_call --result '{"validation_run":{"step":3,"verdict":"FAIL","note":"the report shows 2 false-PASS of 12"}}'; o2="$VR_OUT"; r2=$VR_RC
  if [ "$r1" = 0 ] && printf '%s' "$o1" | jq -e '.do == "spawn" and .what == "validation run" and .step == "validation" and .validation_step == 3
         and .command_untrusted == "node selvedge/eval/harness.mjs run --set tuning" and .title_untrusted == "Running system — tuning run"
         and .evidence_file == "docs/evidence/01-question-gates-dont-stall-validation-3.md"' >/dev/null 2>&1 \
     && ! grep -q 'AUT-WAIVE' <<<"$o1$o2" \
     && [ "$r2" = 0 ] && printf '%s' "$o2" | jq -e '.do == "park" and .escalation_cause == "validation_unrun"' >/dev/null 2>&1 \
     && grep -qF -- 'validation-runnable: yes — V3 Running system — tuning run' "$CASE_RF" \
     && grep -qE -- '^- [0-9T:Z-]+ validation run V3: FAIL — the report shows 2 false-PASS of 12' "$CASE_RF" \
     && ! grep -q 'validation waived' "$CASE_RF"; then
    ok "VR1: a pre-merge-runnable step ⇒ the validation run spawn (step, command, evidence file), never AUT-WAIVE; its FAIL ⇒ escalated validation_unrun, no waiver offered"
  else no "VR1: runnable step wrong: rc $r1/$r2, spawn $(printf '%s' "$o1" | jq -c '{do, what, step, command_untrusted, evidence_file, gate}' 2>/dev/null), then $(printf '%s' "$o2" | jq -c '{do, gate, escalation_cause}' 2>/dev/null) $(head -c 300 "$CASE_DIR/vr.err")"; fi
else no "VR1: scratch not built"; fi

# VR2 — the step needs a deploy / staging ⇒ not runnable before merge ⇒ AUT-WAIVE asked, the reason recorded
if vr_case '3. **Running system:** `node scripts/smoke.mjs` against the deployed staging site shows the new banner.'; then
  vr_call --result "$VR_READY"
  if [ "$VR_RC" = 0 ] && [ "$(vr_jq -r .gate)" = AUT-WAIVE ] \
     && grep -qE 'cannot run before merge \(V3 Running system: needs (a deploy|staging)' < <(vr_jq -r '.questions[0].question') \
     && ! grep -q 'validation-runnable' "$CASE_RF"; then
    ok "VR2: a step that needs a deploy / staging ⇒ AUT-WAIVE is still asked, its question names why it cannot run before merge"
  else no "VR2: deploy step: rc $VR_RC, $(vr_jq -c '{do, gate, what}') $(vr_jq -r '.questions[0].question' | head -c 300)"; fi
else no "VR2: scratch not built"; fi

# VR3 — unsure (no command in the step's own text) ⇒ keep asking
if vr_case '3. Running system: watch one real run in this repo and paste the lines.'; then
  vr_call --result "$VR_READY"
  if [ "$VR_RC" = 0 ] && [ "$(vr_jq -r .gate)" = AUT-WAIVE ] && grep -qF 'no command a local runner can run is named in the step' < <(vr_jq -r '.questions[0].question'); then
    ok "VR3: no command in the step's text ⇒ unsure ⇒ AUT-WAIVE still asked, the question says why"
  else no "VR3: unsure step: rc $VR_RC, $(vr_jq -c '{do, gate, what}') $(vr_jq -r '.questions[0].question' | head -c 300)"; fi
else no "VR3: scratch not built"; fi

# VR4 — PASS: the spawn's DRAIN report (the run committed its evidence and ran the drain's next round) ⇒ the pinned
# `validation re-drain` line, the gate re-reads `ok` from the PR body, the park — never asked, never waived
if vr_case '3. **Running system — tuning run:** `node selvedge/eval/harness.mjs run --set tuning` writes a report with 0 false-PASS.'; then
  vr_call --result "$VR_READY"; o1="$VR_OUT"
  { printf '0\tpr view %s --json body\t%s\n' "$VR_PR" "$(jq -cn '{body: "## Validation\n\nValidation 3 — Running system — tuning run:\n\n```\nfalse-PASS: 0 of 12\n```\n"}')"; cat "$CASE_GH"; } > "$CASE_GH.t" && mv "$CASE_GH.t" "$CASE_GH"
  vr_rh="$(printf 'REVIEW_HEAL_RESULT:\n  schema_version: 2\n  decision: READY\n  iterations: 1\n  issues_fixed: 0\n  remaining_issues: 0\n  pr_url: "%s"\n  notified: true\n  rounds: 1\n  fix_cycles: 0\n  repeat_check_failure: false\n  unresolved_bot_feedback: false\n  termination_reason: converged\n' "$VR_PR")"
  vr_call --result "$(jq -cn --arg t "$vr_rh" '{review_heal_result: $t, head_sha: "9a9a9a9", ready_sha: "9a9a9a9"}')"; o2="$VR_OUT"; r2=$VR_RC
  if printf '%s' "$o1" | jq -e '.what == "validation run"' >/dev/null 2>&1 && [ "$r2" = 0 ] \
     && printf '%s' "$o2" | jq -e '.do == "park" and (.escalation_cause // "") != "validation_unrun"' >/dev/null 2>&1 \
     && in_order "$CASE_RF" "validation-runnable: yes — V3" "owned drain started (validation run) — /review-pr $VR_PR" "validation re-drain READY" "validation-gate: ok — " \
     && ! grep -q 'AUT-WAIVE' <<<"$o1$o2" && ! grep -q 'validation waived' "$CASE_RF"; then
    ok "VR4: PASS ⇒ the run's DRAIN report writes the validation re-drain lines, the gate reads ok, the park — no AUT-WAIVE, no waiver"
  else no "VR4: PASS path: rc $r2, $(printf '%s' "$o2" | jq -c '{do, gate, escalation_cause, message}' 2>/dev/null | head -c 400) $(head -c 300 "$CASE_DIR/vr.err")"; fi
else no "VR4: scratch not built"; fi
