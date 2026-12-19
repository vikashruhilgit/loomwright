# Run alone (`bash <this file>`), this part re-runs the suite for itself and nothing else (see 01-config.sh).
if [ "${BASH_SOURCE[0]}" = "$0" ]; then exec bash "$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)/test-automate-helpers.sh" 06-gate-eval-tail; fi
# --- Condition 5 with NO required context (a 404, GitHub's paid-plan 403, or reviews-only
# protection): never vacuously green — the gate reads the whole statusCheckRollup. A failing,
# pending or in-progress check parks checks_not_green; all success / neutral / skipped, or an
# empty rollup, holds. ---
e6_rollup() { printf '{"headRefOid":"%s","baseRefName":"main","statusCheckRollup":%s}\n' "$E_PR_HEAD" "$1" > "$GH_STUB_DIR/pr-view.json"; }
E6_RED='[{"__typename":"CheckRun","name":"ci","status":"COMPLETED","conclusion":"SUCCESS"},{"__typename":"CheckRun","name":"claude-review","status":"COMPLETED","conclusion":"FAILURE"}]'
printf '%s\n' "$E_PAID_403" > "$GH_STUB_DIR/protection-error"; e6_rollup "$E6_RED"
gate "$(pass_ctx | jq '.trust_unprotected=true')"
if [ "$RUN_OUT" = "PARK: checks_not_green — claude-review" ] && [ "$(merges)" -eq 0 ]; then
  ok "gate fail-closed: paid-plan 403 (no required list) + --trust-unprotected + one FAILURE in the rollup ⇒ PARK: checks_not_green — claude-review, no merge"
else
  no "gate paid-plan-403 empty-required + failing check FAILED OPEN (out='$RUN_OUT' merges=$(merges))"
fi
reset_live
touch "$GH_STUB_DIR/protection-404"; e6_rollup "$E6_RED"
gate "$(pass_ctx | jq '.trust_unprotected=true')"
if [ "$RUN_OUT" = "PARK: checks_not_green — claude-review" ] && [ "$(merges)" -eq 0 ]; then
  ok "gate fail-closed: 404 (no required list) + --trust-unprotected + one FAILURE in the rollup ⇒ PARK: checks_not_green — claude-review, no merge"
else
  no "gate 404 empty-required + failing check FAILED OPEN (out='$RUN_OUT' merges=$(merges))"
fi
reset_live
for E6_P in 'ci|[{"__typename":"CheckRun","name":"ci","status":"IN_PROGRESS","conclusion":""}]' \
            'ci/legacy|[{"__typename":"StatusContext","context":"ci/legacy","state":"PENDING"}]'; do
  E6_NAME="${E6_P%%|*}"; E6_PEND="${E6_P#*|}"
  printf '%s\n' "$E_PAID_403" > "$GH_STUB_DIR/protection-error"; e6_rollup "$E6_PEND"
  gate "$(pass_ctx | jq '.trust_unprotected=true')"
  if [ "$RUN_OUT" = "PARK: checks_not_green — $E6_NAME" ] && [ "$(merges)" -eq 0 ]; then
    ok "gate fail-closed: no required list + a check not finished ($E6_PEND) ⇒ PARK: checks_not_green — $E6_NAME, no merge"
  else
    no "gate empty-required + unfinished check FAILED OPEN ($E6_PEND; out='$RUN_OUT' merges=$(merges))"
  fi
  reset_live
done
printf '%s\n' "$E_PAID_403" > "$GH_STUB_DIR/protection-error"
e6_rollup '[{"__typename":"CheckRun","name":"ci","status":"COMPLETED","conclusion":"SUCCESS"},{"__typename":"CheckRun","name":"lint","status":"COMPLETED","conclusion":"NEUTRAL"},{"__typename":"CheckRun","name":"deploy","status":"COMPLETED","conclusion":"SKIPPED"},{"__typename":"StatusContext","context":"ci/legacy","state":"SUCCESS"}]'
gate "$(pass_ctx | jq '.trust_unprotected=true')"
if [ "$RUN_OUT" = "MERGE" ] && [ "$(merges)" -eq 1 ]; then
  ok "gate: no required list + every rollup check SUCCESS / NEUTRAL / SKIPPED ⇒ condition 5 holds ⇒ MERGE"
else
  no "gate empty-required all-green rollup wrong (out='$RUN_OUT' merges=$(merges))"
fi
reset_live
printf '%s\n' "$E_PAID_403" > "$GH_STUB_DIR/protection-error"; e6_rollup '[]'
gate "$(pass_ctx | jq '.trust_unprotected=true')"
if [ "$RUN_OUT" = "MERGE" ] && [ "$(merges)" -eq 1 ]; then
  ok "gate: no required list + an empty rollup (statusCheckRollup: []) ⇒ condition 5 holds ⇒ MERGE"
else
  no "gate empty-required empty rollup wrong (out='$RUN_OUT' merges=$(merges))"
fi
reset_live
printf '{"required_pull_request_reviews":{"required_approving_review_count":1}}\n' > "$GH_STUB_DIR/protection.json"; e6_rollup "$E6_RED"
gate "$(pass_ctx)"
if [ "$RUN_OUT" = "PARK: checks_not_green — claude-review" ] && [ "$(merges)" -eq 0 ]; then
  ok "gate fail-closed: reviews-only protection (no required status checks) + one FAILURE in the rollup ⇒ PARK: checks_not_green — claude-review, no merge"
else
  no "gate reviews-only + failing check FAILED OPEN (out='$RUN_OUT' merges=$(merges))"
fi
reset_live

# --- Condition 5 judges the WHOLE rollup on a PROTECTED branch too: the required `ci` is
# green, and a check protection does not list (an e2e suite, a deploy) that is red or
# still running parks checks_not_green naming it. `ignore_checks` in the --root's
# .supervisor/config.json skips a check and prints `ignored: <name>` before the verdict;
# a malformed key ignores nothing and prints its advisory line. ---
E6_CFG="$E_ROOT/.supervisor/config.json"
E6_NR_RED='[{"__typename":"CheckRun","name":"ci","status":"COMPLETED","conclusion":"SUCCESS"},{"__typename":"CheckRun","name":"e2e","status":"COMPLETED","conclusion":"FAILURE"},{"__typename":"StatusContext","context":"deploy","state":"ERROR"}]'
e6_rollup "$E6_NR_RED"
gate "$(pass_ctx)"
if [ "$RUN_OUT" = "PARK: checks_not_green — e2e, deploy" ] && [ "$(merges)" -eq 0 ]; then
  ok "gate fail-closed: protected branch, required ci green + non-required e2e FAILURE / deploy ERROR ⇒ PARK: checks_not_green — e2e, deploy, no merge"
else
  no "gate protected + red non-required check FAILED OPEN or unnamed (out='$RUN_OUT' merges=$(merges))"
fi
reset_live
e6_rollup '[{"__typename":"CheckRun","name":"ci","status":"COMPLETED","conclusion":"SUCCESS"},{"__typename":"CheckRun","name":"slow-e2e","status":"IN_PROGRESS","conclusion":""}]'
gate "$(pass_ctx)"
if [ "$RUN_OUT" = "PARK: checks_not_green — slow-e2e" ] && [ "$(merges)" -eq 0 ]; then
  ok "gate fail-closed: protected branch, required ci green + non-required slow-e2e IN_PROGRESS ⇒ PARK: checks_not_green — slow-e2e, no merge"
else
  no "gate protected + pending non-required check FAILED OPEN (out='$RUN_OUT' merges=$(merges))"
fi
reset_live
printf '{"ignore_checks":["e2e","deploy"]}\n' > "$E6_CFG"; e6_rollup "$E6_NR_RED"
gate "$(pass_ctx)"
if [ "$RUN_OUT" = "$(printf 'ignored: e2e\nignored: deploy\nMERGE')" ] && [ "$(merges)" -eq 1 ]; then
  ok "gate: ignore_checks [e2e, deploy] ⇒ both skipped, printed as 'ignored: <name>' lines before the one verdict line ⇒ MERGE"
else
  no "gate ignore_checks not honoured or not printed (out='$RUN_OUT' merges=$(merges))"
fi
reset_live
printf '{"ignore_checks":["e2e"]}\n' > "$E6_CFG"; e6_rollup "$E6_NR_RED"
gate "$(pass_ctx)"
if [ "$RUN_OUT" = "$(printf 'ignored: e2e\nPARK: checks_not_green — deploy')" ] && [ "$(merges)" -eq 0 ]; then
  ok "gate fail-closed: ignore_checks [e2e] skips e2e only ⇒ 'ignored: e2e' then PARK: checks_not_green — deploy, no merge"
else
  no "gate partial ignore_checks wrong (out='$RUN_OUT' merges=$(merges))"
fi
reset_live
printf '{"ignore_checks":["ci"]}\n' > "$E6_CFG"
e6_rollup '[{"__typename":"CheckRun","name":"ci","status":"COMPLETED","conclusion":"FAILURE"}]'
gate "$(pass_ctx)"
if [ "$RUN_OUT" = "PARK: checks_not_green — ci" ] && [ "$(merges)" -eq 0 ]; then
  ok "gate fail-closed: ignore_checks naming the REQUIRED ci never narrows what is required ⇒ PARK: checks_not_green — ci, no merge"
else
  no "gate ignore_checks narrowed a required check (out='$RUN_OUT' merges=$(merges))"
fi
reset_live
printf '{"ignore_checks":"e2e"}\n' > "$E6_CFG"; e6_rollup "$E6_NR_RED"
gate "$(pass_ctx)"
if [ "$RUN_OUT" = "$(printf 'ignore_checks_malformed — .supervisor/config.json ignore_checks must be an array of non-empty check names; nothing ignored\nPARK: checks_not_green — e2e, deploy')" ] && [ "$(merges)" -eq 0 ]; then
  ok "gate fail-closed: malformed ignore_checks (a string) ⇒ the advisory line, nothing ignored ⇒ PARK: checks_not_green — e2e, deploy, no merge"
else
  no "gate malformed ignore_checks wrong (out='$RUN_OUT' merges=$(merges))"
fi
reset_live
# an ARRAY-shaped malformed key: still nothing ignored. Then the same case against a scratch copy whose
# checks-rollup.sh prints the RAW malformed value on rc 1 (the reader's stdout must never be used on a
# non-zero read): gate-eval's own `[]` fallback keeps e2e judged — the mutant leaves the park unchanged.
E6_MAL="$(printf 'ignore_checks_malformed — .supervisor/config.json ignore_checks must be an array of non-empty check names; nothing ignored\nPARK: checks_not_green — e2e, deploy')"
printf '{"ignore_checks":["e2e", 1]}\n' > "$E6_CFG"; e6_rollup "$E6_NR_RED"
gate "$(pass_ctx)"
if [ "$RUN_OUT" = "$E6_MAL" ] && [ "$(merges)" -eq 0 ]; then
  ok "gate fail-closed: malformed ignore_checks [\"e2e\", 1] ⇒ the advisory line, nothing ignored ⇒ PARK: checks_not_green — e2e, deploy, no merge"
else
  no "gate malformed array ignore_checks wrong (out='$RUN_OUT' merges=$(merges))"
fi
reset_live
E6_MD="$(mktemp -d)"; cp -R "$GWD/." "$E6_MD/"
awk '$0 == "    printf '"'"'[]\\n'"'"'" { print "    \"$1\" -c .ignore_checks \"$2/.supervisor/config.json\""; next } { print }' \
  "$GWD/checks-rollup.sh" > "$E6_MD/checks-rollup.sh"
if cmp -s "$GWD/checks-rollup.sh" "$E6_MD/checks-rollup.sh"; then
  no "gate malformed-ignore mutation control: the mutation did not apply"
else
  printf '{"ignore_checks":["e2e", 1]}\n' > "$E6_CFG"; e6_rollup "$E6_NR_RED"
  rm -f "$GH_STUB_DIR/merge.log"; printf '%s' "$(pass_ctx)" > "$WD/ctx.json"
  E6_MO="$( e_git_env env PATH="$BIN:$PATH" GH_STUB_DIR="$GH_STUB_DIR" HOME="$WD/nohome" GIT_CEILING_DIRECTORIES="$WD" bash "$E6_MD/automate-helpers.sh" gate-eval "$PR" "$WD/ctx.json" --root "${E_GATE_ROOT:-$E_ROOT}" 2>/dev/null )"
  if [ "$E6_MO" = "$E6_MAL" ] && [ "$(merges)" -eq 0 ]; then
    ok "gate (mutant library printing the raw malformed value on rc 1) ⇒ still nothing ignored: PARK: checks_not_green — e2e, deploy"
  else
    no "gate kept the ignore reader's stdout on rc 1 (mutant out='$E6_MO' merges=$(merges))"
  fi
fi
rm -rf "$E6_MD"
rm -f "$E6_CFG"
reset_live

# --- TOCTOU: a push lands AFTER every condition read the head but BEFORE the
# merge. The stub, like GitHub, refuses a --match-head-commit that no longer
# matches and merges a flag-less call regardless — so a gate that drops the SHA
# pin MERGEs unchecked code here and this case goes red. ---
printf '%040d\n' 0 > "$GH_STUB_DIR/merge-time-head"   # a pushed commit ≠ $E_PR_HEAD
gate "$(pass_ctx)"
if [ "$RUN_OUT" = "PARK: merge_command_failed" ] \
   && ! grep -q MERGE_CALLED "$GH_STUB_DIR/merge.log" \
   && grep -q MERGE_REFUSED "$GH_STUB_DIR/merge.log"; then
  ok "gate fail-closed: head moved between the checks and the merge ⇒ GitHub refuses the SHA-pinned merge ⇒ PARK: merge_command_failed, nothing merged"
else
  no "gate head-moved-at-merge FAILED OPEN (out='$RUN_OUT' merges=$(merges) log='$(cat "$GH_STUB_DIR/merge.log" 2>/dev/null)')"
fi
rm -f "$GH_STUB_DIR/merge-time-head"

# --- merge command itself fails ---
touch "$GH_STUB_DIR/merge-fail"
gate "$(pass_ctx)"
if [ "$RUN_OUT" = "PARK: merge_command_failed" ]; then
  ok "gate fail-closed: gh pr merge fails ⇒ PARK: merge_command_failed (no successful merge)"
else
  no "gate merge-command-failed wrong (out='$RUN_OUT' merges=$(merges))"
fi
rm -f "$GH_STUB_DIR/merge-fail"
reset_live

# --- BLOCKING mutation control (AC — "Mutation control … proves condition 6 is
# load-bearing, not asserted"). Comment out the classify-risk.sh invocation
# inside a COPY of gate_eval (mirrors the pre-existing cond-6-deletion mutant
# pattern) — the all-green case must NOT merge: with the call never made,
# risk_json stays empty ⇒ hr="__MISSING__" ⇒ PARK: high_risk_diff. This proves
# the all-green MERGE case genuinely depends on the classify-risk.sh call
# happening, not on any value the ctx happened to carry (it can't — cond 6 has
# no ctx input at all any more). ---
MUT="$(mktemp -d)"
sed 's/^\(  if \[ -r "\$risk_bin" \]; then\)$/  if false \&\& [ -r "$risk_bin" ]; then/' "$GWD/automate-helpers.sh" > "$MUT/automate-helpers.sh"
if [ -s "$MUT/automate-helpers.sh" ] && ! cmp -s "$GWD/automate-helpers.sh" "$MUT/automate-helpers.sh" && bash -n "$MUT/automate-helpers.sh" 2>/dev/null \
   && grep -q 'if false && \[ -r "\$risk_bin" \]; then' "$MUT/automate-helpers.sh"; then
  cp "$GWD/classify-risk.sh" "$MUT/classify-risk.sh"
  cp "$GWD/rules-gate-verdict.sh" "$GWD/resolve-base-branch.sh" "$GWD/required-checks-rulesets.sh" "$GWD/gate-ruleset-bypass.sh" "$GWD/protection-paid-plan.sh" "$GWD/automate-lanes.sh" "$GWD/checks-rollup.sh" "$MUT/"
  # Instrument the stub classify-risk.sh to prove (positively) whether it was called.
  printf '#!/usr/bin/env bash\necho called >> "%s/classify-risk-called.log"\necho '"'"'{"high_risk": false, "reasons": [], "source": "classify-risk.sh"}'"'"'\n' "$WD" > "$MUT/classify-risk.sh"
  chmod +x "$MUT/classify-risk.sh"
  rm -f "$WD/classify-risk-called.log"
  rm -f "$GH_STUB_DIR/merge.log"
  printf '%s' "$(pass_ctx)" > "$WD/ctx.json"
  MUT_OUT="$( env PATH="$BIN:$PATH" GH_STUB_DIR="$GH_STUB_DIR" HOME="$WD/nohome" bash "$MUT/automate-helpers.sh" gate-eval "$PR" "$WD/ctx.json" --root "${E_GATE_ROOT:-$E_ROOT}" 2>/dev/null )"
  if [ "$MUT_OUT" != "MERGE" ] && [ "$(merges)" -eq 0 ] && [ ! -f "$WD/classify-risk-called.log" ]; then
    ok "gate (mutant) classify-risk.sh invocation commented out ⇒ the all-green case does NOT merge, and the stub log proves classify-risk.sh was never called — condition 6 is genuinely load-bearing on the call happening"
  else
    no "gate cond-6 mutation control FAILED to discriminate (mutant out='$MUT_OUT' merges=$(merges) called_log=$([ -f "$WD/classify-risk-called.log" ] && echo yes || echo no)) — the all-green MERGE case must depend on the classify-risk.sh call, not survive its removal"
  fi
  # Positive control: the REAL (non-mutant) harness, given the SAME instrumented
  # classify-risk.sh, DOES call it (the log proves it) and DOES merge — showing
  # the mutant's failure above is caused by the DELETED invocation, not by the
  # instrumentation itself (the harness under test differs by exactly one line).
  CTRL="$(mktemp -d)"
  cp "$GWD/automate-helpers.sh" "$CTRL/automate-helpers.sh"
  cp "$MUT/classify-risk.sh" "$CTRL/classify-risk.sh"
  cp "$GWD/rules-gate-verdict.sh" "$GWD/resolve-base-branch.sh" "$GWD/required-checks-rulesets.sh" "$GWD/gate-ruleset-bypass.sh" "$GWD/protection-paid-plan.sh" "$GWD/automate-lanes.sh" "$GWD/checks-rollup.sh" "$CTRL/"
  rm -f "$WD/classify-risk-called.log" "$GH_STUB_DIR/merge.log"
  printf '%s' "$(pass_ctx)" > "$WD/ctx.json"
  CTRL_OUT="$( env PATH="$BIN:$PATH" GH_STUB_DIR="$GH_STUB_DIR" HOME="$WD/nohome" bash "$CTRL/automate-helpers.sh" gate-eval "$PR" "$WD/ctx.json" --root "${E_GATE_ROOT:-$E_ROOT}" 2>/dev/null )"
  if [ "$CTRL_OUT" = "MERGE" ] && [ "$(merges)" -eq 1 ] && [ -f "$WD/classify-risk-called.log" ]; then
    ok "gate (positive control) the SAME instrumented classify-risk.sh, on the UN-mutated gate, IS called and DOES merge — the mutant's non-merge above is caused by the deleted invocation, not the instrumentation"
  else
    no "gate cond-6 mutation control's positive control failed (out='$CTRL_OUT' merges=$(merges) called_log=$([ -f "$WD/classify-risk-called.log" ] && echo yes || echo no)) — cannot trust the mutation result without this"
  fi
  rm -rf "$CTRL"
else
  no "gate cond-6 mutation control not gated (mutant empty, identical to original, bash -n failed, or the invocation guard was not injected)"
fi
rm -rf "$MUT"


# --- BLOCKING mutation controls for condition 4's ruleset detail read (gate-condition-4-rulesets AC17), the
# pattern above: each mutant is a gated copy of the gate dir (non-empty, differs from the original, passes
# bash -n, carries its injected marker) with ONE edit, run on the fixture that discriminates it; a positive
# control runs the SAME fixture on the un-mutated copy. (a) the ruleset read dropped ⇒ the ruleset-only
# MERGE fixture parks unprotected_branch; (b) a missing bypass_actors read as [] ⇒ MERGE instead of
# ruleset_bypass_unreadable; (c) trust_unprotected overriding protection_bypassable ⇒ MERGE; (d) an evaluate
# ruleset counted ⇒ MERGE instead of unprotected_branch; (e) every rules-read 403 read as "no rulesets" (the
# paid-plan classifier skipped) ⇒ MERGE instead of rulesets_unreadable. ---
M4_PR='[{"type":"pull_request","ruleset_id":201,"parameters":{"required_approving_review_count":1}}]'
m4_fixture() {  # m4_fixture a|b|c|d|e — the discriminating fixture; prints the ctx to run it with
  reset_live; touch "$GH_STUB_DIR/protection-404"; printf '%s\n' "$M4_PR" > "$GH_STUB_DIR/rulesets.json"
  case "$1" in
    b) printf '{"id":201,"enforcement":"active"}\n' > "$GH_STUB_DIR/ruleset-detail-201.json" ;;
    c) printf '{"id":201,"enforcement":"active","bypass_actors":[{"actor_id":1143301,"actor_type":"Integration","bypass_mode":"always"}]}\n' > "$GH_STUB_DIR/ruleset-detail-201.json" ;;
    d) printf '{"id":201,"enforcement":"evaluate","bypass_actors":[]}\n' > "$GH_STUB_DIR/ruleset-detail-201.json" ;;
    e) rm -f "$GH_STUB_DIR/rulesets.json"; printf 'gh: Resource not accessible by integration (HTTP 403)\n' > "$GH_STUB_DIR/rulesets-error" ;;
  esac
  case "$1" in c|e) pass_ctx | jq -c '.trust_unprotected=true' ;; *) pass_ctx ;; esac
}
m4_dir() {  # m4_dir <file> <sed-expr> <marker> — a gated mutant copy of the gate dir, or nothing
  local d; d="$(mktemp -d)"; cp -R "$GWD/." "$d/"
  sed "$2" "$GWD/$1" > "$d/$1"
  if [ -s "$d/$1" ] && ! cmp -s "$GWD/$1" "$d/$1" && bash -n "$d/$1" 2>/dev/null && grep -qF -- "$3" "$d/$1"; then
    printf '%s' "$d"
  else
    rm -rf "$d"
  fi
}
M4_CTRL="$(mktemp -d)"; cp -R "$GWD/." "$M4_CTRL/"
M4_BAD=""
m4_case() {  # m4_case <id> <file> <sed-expr> <marker> <control verdict> <mutant verdict>
  local d co mo wm
  d="$(m4_dir "$2" "$3" "$4")"
  if [ -z "$d" ]; then M4_BAD="$M4_BAD [($1) mutation control not gated (mutant empty, identical to original, bash -n failed, or its marker missing)]"; return 0; fi
  gate_in "$M4_CTRL" "$(m4_fixture "$1")"; co="$RUN_OUT|$(merges)"
  gate_in "$d" "$(m4_fixture "$1")"; mo="$RUN_OUT"
  case "$5" in MERGE) wm=1 ;; *) wm=0 ;; esac
  [ "$co" = "$5|$wm" ] || M4_BAD="$M4_BAD [($1) positive control gave '$co', want '$5']"
  [ "$mo" = "$6" ] || M4_BAD="$M4_BAD [($1) mutant gave '$mo', want '$6' — the fixture does not discriminate it]"
  rm -rf "$d"
}
m4_case a automate-helpers.sh \
  's/^  rulesets_required_read "\$GH" "\$JQ" "\$owner" "\$repo" "\$live_base"$/  RSR_STATE=none; RSR_RULES="[]"  # mutant a/' \
  'RSR_STATE=none; RSR_RULES="[]"  # mutant a' 'MERGE' 'PARK: unprotected_branch'
m4_case b gate-ruleset-bypass.sh \
  's/then \.bypass_actors else null end) }/then .bypass_actors else [] end) }/' \
  'then .bypass_actors else [] end) }' 'PARK: ruleset_bypass_unreadable' 'MERGE'
m4_case c automate-helpers.sh \
  's/^  if \[ -n "\$RSB_PARK" \]; then$/  if [ -n "$RSB_PARK" ] \&\& [ "$trust" != "true" ]; then/' \
  'if [ -n "$RSB_PARK" ] && [ "$trust" != "true" ]; then' 'PARK: protection_bypassable (copilot:always)' 'MERGE'
m4_case d gate-ruleset-bypass.sh \
  's#// {}).enforcement == "active") \] as \$counted#// {}).enforcement != null) ] as $counted#' \
  '// {}).enforcement != null) ] as $counted' 'PARK: unprotected_branch' 'MERGE'
m4_case e required-checks-rulesets.sh \
  's#|| protection_paid_plan_refusal "\$out \$err"; then#|| [ "$(gh_http_status "$err")" = 403 ]; then#' \
  '|| [ "$(gh_http_status "$err")" = 403 ]; then' 'PARK: rulesets_unreadable' 'MERGE'
rm -rf "$M4_CTRL"
reset_live
if [ -z "$M4_BAD" ]; then
  ok "gate cond-4 mutation controls (a)–(e): each one-line mutant flips its fixture away from the positive control's verdict — the ruleset read, the missing-list refusal, the no-override bypass park, the active-only count and the rules-read 403 classifier are load-bearing"
else
  no "gate cond-4 mutation controls wrong:$M4_BAD"
fi
