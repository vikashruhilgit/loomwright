declare -F setup_case >/dev/null && [ -n "${WORK:-}" ] && [ -d "$WORK" ] || { echo "${BASH_SOURCE[0]##*/}: run via test-review-heal-next-step.sh, never standalone (its cases need the suite's \$WORK)" >&2; exit 2; }
# --------------------------------------------------------------------------------------
# B — branches the goldens do not reach
# --------------------------------------------------------------------------------------
echo "B: other terminal branches"
setup_case "$FIX/converged-ready"
drv "$DRIVER" --start drain
drv "$DRIVER" --result '{"findings":[{"id":"r1-1","verdict":"confirmed","finding":"load_config ignores the exit status of jq","auto_fixable":false}]}'
if [ "$(printf '%s' "$OUT" | jq -r '.decision')" = ESCALATED ] && grep -qx '  escalation_cause: findings' < <(printf '%s' "$OUT" | jq -r '.review_heal_result') \
   && grep -qx '  remaining_issues: 1' < <(printf '%s' "$OUT" | jq -r '.review_heal_result'); then
  ok "B: confirmed-not-auto-fixable ⇒ ESCALATED findings, remaining 1"
else no "B: needs-human ⇒ $(printf '%s' "$OUT" | jq -c '{do, decision}' 2>/dev/null)"; fi
setup_case "$FIX/fallback-no-review-lens"
printf '%s\n' '{"verdict":"unresolved","selected":["R1"],"countable":["R1"],"advisory":[],"passed":[],"failing":[],"unresolved":["R1"],"checks_passed":null}' > "$C/seq/rules.lines"
drv "$DRIVER" --start drain
blk="$(printf '%s' "$OUT" | jq -r '.review_heal_result' 2>/dev/null)"
if [ "$(printf '%s' "$OUT" | jq -r '.do')" = done ] && grep -qx '  rules_gate: unresolved' <<<"$blk" \
   && ! grep -q 'termination_reason' <<<"$blk" && grep -qx '  escalation_cause: other' <<<"$blk"; then
  ok "B: rules gate unresolved ⇒ ESCALATED other, termination_reason unset, no fallback"
else no "B: rules unresolved ⇒ $(printf '%s' "$OUT" | jq -c '{do, what, decision}' 2>/dev/null)"; fi
setup_case "$FIX/converged-ready"
sed 's#@../_common/meta.json#{"baseRefName":"main","headRefName":"feature/widget-config","isCrossRepository":true}#' "$C/gh.table" > "$C/gh.t" && mv "$C/gh.t" "$C/gh.table"
drv "$DRIVER" --start drain
drv "$DRIVER" --result "$GOOD"
if [ "$(printf '%s' "$OUT" | jq -r '.decision')" = ESCALATED ] && [ "$(printf '%s' "$OUT" | jq -r '.message')" = fork_no_push ] \
   && ! grep -q '"what":"fix worker"' "$C/last.out"; then
  ok "B: a fork PR ⇒ no fix spawn, ESCALATED fork_no_push"
else no "B: fork ⇒ $(printf '%s' "$OUT" | jq -c '{do, what, decision, message}' 2>/dev/null)"; fi
# the launcher's review-only signal (dispatch-pr-review.sh, permissive regime ⇒ LOOMWRIGHT_PR_IS_FORK=1) on a
# SAME-repo PR takes the fork branch: no fix worker, ESCALATED fork_no_push; `0` and unset are the controls
b_review_only() { # <LOOMWRIGHT_PR_IS_FORK value or empty> — one same-repo drain to the decide step
  setup_case "$FIX/converged-ready"
  DRV_PR_IS_FORK="$1" drv "$DRIVER" --start drain
  DRV_PR_IS_FORK="$1" drv "$DRIVER" --result "$GOOD"
}
b_review_only 1
if [ "$(printf '%s' "$OUT" | jq -r '.decision')" = ESCALATED ] && [ "$(printf '%s' "$OUT" | jq -r '.message')" = fork_no_push ] \
   && ! grep -q '"what":"fix worker"' "$C/last.out" \
   && [ "$(jq -r '.fork_source // empty' "$C_ROOT"/.supervisor/review-heal/*.next-step.json 2>/dev/null)" = launcher ] \
   && grep -q 'launched review-only' "$C/comments.log"; then
  ok "B: LOOMWRIGHT_PR_IS_FORK=1 on a same-repo PR ⇒ no fix spawn, ESCALATED fork_no_push (review-only launch)"
else no "B: review-only launch ⇒ $(printf '%s' "$OUT" | jq -c '{do, what, decision, message}' 2>/dev/null) fork_source=$(jq -r '.fork_source // "absent"' "$C_ROOT"/.supervisor/review-heal/*.next-step.json 2>/dev/null)"; fi
# a REAL fork dispatched normally also carries LOOMWRIGHT_PR_IS_FORK=1 (dispatch-pr-review.sh sets it for both causes):
# GitHub's flag names the cause — the comment says the head is not on origin, and no `fork_source: launcher`
setup_case "$FIX/converged-ready"
sed 's#@../_common/meta.json#{"baseRefName":"main","headRefName":"feature/widget-config","isCrossRepository":true}#' "$C/gh.table" > "$C/gh.t" && mv "$C/gh.t" "$C/gh.table"
DRV_PR_IS_FORK=1 drv "$DRIVER" --start drain
DRV_PR_IS_FORK=1 drv "$DRIVER" --result "$GOOD"
if [ "$(printf '%s' "$OUT" | jq -r '.message')" = fork_no_push ] && ! grep -q '"what":"fix worker"' "$C/last.out" \
   && [ "$(jq -r '.fork_source // "absent"' "$C_ROOT"/.supervisor/review-heal/*.next-step.json 2>/dev/null)" = absent ] \
   && grep -q 'head is not on origin' "$C/comments.log" && ! grep -q 'launched review-only' "$C/comments.log"; then
  ok "B: a real fork with LOOMWRIGHT_PR_IS_FORK=1 ⇒ fork_no_push labelled by GitHub's flag, not the launcher"
else no "B: real fork + env ⇒ $(printf '%s' "$OUT" | jq -c '{do, what, message}' 2>/dev/null) fork_source=$(jq -r '.fork_source // "absent"' "$C_ROOT"/.supervisor/review-heal/*.next-step.json 2>/dev/null)"; fi
for b_v in 0 ''; do
  b_review_only "$b_v"
  if [ "$(printf '%s' "$OUT" | jq -r '.do')" = spawn ] && [ "$(printf '%s' "$OUT" | jq -r '.what')" = "fix worker" ]; then
    ok "B: control LOOMWRIGHT_PR_IS_FORK='${b_v:-unset}' on a same-repo PR ⇒ the fix worker spawn"
  else no "B: control '${b_v:-unset}' ⇒ $(printf '%s' "$OUT" | jq -c '{do, what, decision, message}' 2>/dev/null)"; fi
done
# the scoped wait elapsed ⇒ ESCALATED, the classifier's line copied field by field
setup_case "$FIX/converged-ready"
echo "ELAPSED sha=$SHA_A required=green review_producing=elapsed pending=claude-review" > "$C/seq/wait.lines"
echo "escalation_cause: check_pending check=claude-review run_id=1002 attempt=1 sha=$SHA_A" > "$C/seq/escalation.lines"
drv "$DRIVER" --start drain
if [ "$(printf '%s' "$OUT" | jq -r '.message')" = check_wait_elapsed ] && grep -qx '  escalation_cause: check_pending' < <(b_block) \
   && grep -qx '  escalation_check: "claude-review"' < <(b_block) && grep -qx '  escalation_run_id: "1002"' < <(b_block) \
   && grep -qx '  escalation_attempt: 1' < <(b_block) && ! grep -q termination_reason < <(b_block) \
   && grep -qx "escalation escalation-cause $PR --sha $SHA_A" "$C/calls.log"; then
  ok "B: the scoped wait ELAPSED ⇒ ESCALATED with the classifier's cause, check, run id and attempt"
else no "B: wait elapsed ⇒ $(printf '%s' "$OUT" | jq -c '{do, decision, message}' 2>/dev/null)"; fi
# a truncated thread read is UNKNOWN
setup_case "$FIX/converged-ready"
sed 's#@../_common/threads-empty.json#{"data":{"repository":{"pullRequest":{"reviewThreads":{"pageInfo":{"hasNextPage":true},"nodes":[]}}}}}#' "$C/gh.table" > "$C/gh.t" && mv "$C/gh.t" "$C/gh.table"
drv "$DRIVER" --start drain
[ "$(printf '%s' "$OUT" | jq -r '.message')" = channel_unknown ] && grep -qx '  escalation_cause: other' < <(b_block) \
  && ok "B: reviewThreads hasNextPage ⇒ UNKNOWN ⇒ ESCALATED" || no "B: truncated threads ⇒ $(printf '%s' "$OUT" | jq -c '{do, what, message}' 2>/dev/null)"
# the release re-fold refused ⇒ no push ⇒ ESCALATED other
setup_case "$FIX/converged-ready"
drv "$DRIVER" --start drain; drv "$DRIVER" --result "$GOOD"
drv "$DRIVER" --result '{"pushed":false,"refold_refused":"CHANGELOG.md was hand-edited"}'
[ "$(printf '%s' "$OUT" | jq -r '.message')" = release_refold_refused ] && grep -qx '  escalation_cause: other' < <(b_block) \
  && grep -qx '  fix_cycles: 0' < <(b_block) && grep -q 'CHANGELOG.md was hand-edited' "$C/comments.log" \
  && ok "B: refold_refused ⇒ ESCALATED other, its reason posted, no fix cycle counted" || no "B: refold refused ⇒ $(printf '%s' "$OUT" | jq -c '{do, message}' 2>/dev/null)"
# the sub-floor confirming pass red on the pushed sha ⇒ ESCALATED, the ledger still bumped
setup_case "$FIX/sub-floor-converged-ready"
{ head -n 1 "$FIX/sub-floor-converged-ready/wait.lines"; echo "SETTLED sha=$SHA_B required=red review_producing=settled pending_names=none red_names=ci@1003"; } > "$C/seq/wait.lines"
echo "escalation_cause: check_red check=ci run_id=1003 attempt=1 sha=$SHA_B" > "$C/seq/escalation.lines"
drv "$DRIVER" --start drain; drv "$DRIVER" --result-file "$FIX/sub-floor-converged-ready/report-1.json"
drv "$DRIVER" --result-file "$FIX/sub-floor-converged-ready/report-2.json"
if [ "$(printf '%s' "$OUT" | jq -r '.message')" = confirming_pass_failed ] && grep -qx '  escalation_cause: check_red' < <(b_block) \
   && grep -qx '  rounds: 1' < <(b_block) && ! grep -q 'termination_reason' < <(b_block) && ! grep -q sub_floor_fixed < <(b_block) \
   && grep -q "^wait $PR --sha $SHA_B .*--all-checks --ignore-checks \[\] --names" "$C/calls.log"; then
  ok "B: a red confirming pass ⇒ ESCALATED check_red, never READY, the ledger bumped"
else no "B: red confirming pass ⇒ $(printf '%s' "$OUT" | jq -c '{do, decision, message}' 2>/dev/null)"; fi
# a rules gate `fail` ⇒ a rules_replay finding goes to the fix worker (and the fallback is not earned)
setup_case "$FIX/fallback-no-review-lens"
printf '%s\n' '{"verdict":"fail","selected":["R7"],"countable":["R7"],"advisory":[],"passed":[],"failing":["R7"],"unresolved":[],"checks_passed":"0/1"}' > "$C/seq/rules.lines"
drv "$DRIVER" --start drain
[ "$(printf '%s' "$OUT" | jq -r '.what')" = "fix worker" ] && [ "$(printf '%s' "$OUT" | jq -r '.findings[0].source')" = rules_replay ] \
  && [ "$(printf '%s' "$OUT" | jq -r '.findings[0].severity')" = BLOCKING ] \
  && ok "B: rules gate fail ⇒ one BLOCKING rules_replay finding to the fix worker, no fallback" \
  || no "B: rules fail ⇒ $(printf '%s' "$OUT" | jq -c '{do, what}' 2>/dev/null)"

# b_unknown <label> — the last call ended ESCALATED channel_unknown (cause other) with no spawn printed
b_unknown() {
  [ "$(printf '%s' "$OUT" | jq -r '.do')" = done ] && [ "$(printf '%s' "$OUT" | jq -r '.message')" = channel_unknown ] \
    && grep -qx '  escalation_cause: other' < <(b_block) && ok "B: $1 ⇒ UNKNOWN ⇒ ESCALATED before any finding" \
    || no "B: $1 ⇒ $(printf '%s' "$OUT" | jq -c '{do, what, message}' 2>/dev/null)"
}
# an errored GraphQL thread read, and an errored annotation fetch on a scoped (claude-review / required) check
setup_case "$FIX/converged-ready"; gh_row 'api graphql *' 1; drv "$DRIVER" --start drain; b_unknown "a GraphQL thread read that errors"
setup_case "$FIX/converged-ready"; gh_row 'api --method GET repos/acme/widgets/check-runs/*/annotations' 1
drv "$DRIVER" --start drain; b_unknown "an errored annotation fetch on a scoped check"
setup_case "$FIX/converged-ready"; gh_row 'api --method GET repos/acme/widgets/check-runs/[0-9]*[0-9]' 1
drv "$DRIVER" --start drain; b_unknown "an errored check-run output read on a scoped check"
# a check run's output.{title,summary,text} is read: a review-producing check whose output carries text is a
# posted lens (no fallback), the same PR with that output empty earns it
setup_case "$FIX/fallback-no-review-lens"
gh_row 'api --method GET repos/acme/widgets/check-runs/[0-9]*[0-9]' 0 '{"id":2002,"output":{"title":"Review","summary":"MEDIUM: widget.sh line 9 quotes nothing","text":null}}'
drv "$DRIVER" --start drain
[ "$(printf '%s' "$OUT" | jq -r '.decision')" = READY ] && ! grep -q '"what":"fallback review"' "$C/last.out" \
  && ok "B: a review check with output text (check-run output) is a posted lens ⇒ no fallback" \
  || no "B: check-run output ⇒ $(printf '%s' "$OUT" | jq -c '{do, what, decision}' 2>/dev/null)"
# file-less annotations (path `.github`): GitHub files a step's `::error::msg` there beside the runner's own
# lines, so an allow-listed check's `.github` finding stays a candidate — but, being ambiguous (it may be the
# review job's own failure line), never a posted lens: dismissed, the fallback still runs. The runner's
# exit-code line and runner-images notice are dropped and read as no lens; a file-anchored annotation is firm.
B_ALLOW_REL=".claude/loomwright/drain-allowlist.json"   # the driver's user-scope review_producing_checks[] list, under the sandbox HOME
b_allow() { mkdir -p "$(dirname "$C_HOME/$B_ALLOW_REL")" && printf '%s\n' '{"review_producing_checks":["claude-review"]}' > "$C_HOME/$B_ALLOW_REL"; }
B_DISMISS='{"findings":[{"id":"r1-1","verdict":"dismissed","finding":"widget.sh line 9 quotes nothing","reason":"invalid","evidence":"src/widget.sh:9 quotes $cfg"}]}'
setup_case "$FIX/fallback-no-review-lens"; b_allow
gh_row 'api --method GET repos/acme/widgets/check-runs/*/annotations' 0 '[{"path":".github","start_line":12,"end_line":12,"annotation_level":"failure","title":"","message":"MEDIUM: widget.sh line 9 quotes nothing"}]'
drv "$DRIVER" --start drain
[ "$(printf '%s' "$OUT" | jq -r '.what')" = "validate findings" ] && [ "$(printf '%s' "$OUT" | jq -r '[.findings[] | .source] | join(",")')" = check_outputs ] \
  && printf '%s' "$OUT" | jq -e '.findings[0].text | contains("widget.sh line 9 quotes nothing")' >/dev/null \
  && ok "B: an allow-listed check's file-less (.github) annotation finding stays a check_outputs candidate" \
  || no "B: .github finding ⇒ $(printf '%s' "$OUT" | jq -c '{what, sources: [.findings[]?.source]}' 2>/dev/null)"
drv "$DRIVER" --result "$B_DISMISS"
[ "$(printf '%s' "$OUT" | jq -r '.what')" = "fallback review" ] \
  && ok "B: that .github-only candidate dismissed ⇒ never a posted lens ⇒ the fallback still spawns" \
  || no "B: .github-only dismissed ⇒ $(printf '%s' "$OUT" | jq -c '{do, what, decision}' 2>/dev/null)"
setup_case "$FIX/fallback-no-review-lens"; b_allow
gh_row 'api --method GET repos/acme/widgets/check-runs/*/annotations' 0 '[{"path":".github","start_line":42,"end_line":42,"annotation_level":"failure","title":"","message":"Process completed with exit code 1."},{"path":".github","start_line":1,"end_line":1,"annotation_level":"notice","title":"","message":"The ubuntu-latest label will migrate to Ubuntu 26. For more information, see https://github.com/actions/runner-images/issues/14748"}]'
drv "$DRIVER" --start drain
[ "$(printf '%s' "$OUT" | jq -r '.what')" = "fallback review" ] \
  && ok "B: the runner's exit-code line and runner-images notice (allow-listed check) are no candidate, no lens ⇒ fallback" \
  || no "B: runner plumbing ⇒ $(printf '%s' "$OUT" | jq -c '{do, what, sources: [.findings[]?.source]}' 2>/dev/null)"
setup_case "$FIX/fallback-no-review-lens"; b_allow
gh_row 'api --method GET repos/acme/widgets/check-runs/*/annotations' 0 '[{"path":"src/widget.sh","start_line":9,"end_line":9,"annotation_level":"warning","title":"","message":"MEDIUM: widget.sh line 9 quotes nothing"}]'
drv "$DRIVER" --start drain
[ "$(printf '%s' "$OUT" | jq -r '[.findings[]? | .source] | join(",")')" = check_outputs ] || no "B: file-anchored annotation not a candidate"
drv "$DRIVER" --result "$B_DISMISS"
[ "$(printf '%s' "$OUT" | jq -r '.decision')" = READY ] && ! grep -q '"what":"fallback review"' "$C/last.out" \
  && ok "B: a file-anchored annotation is a firm posted lens ⇒ dismissed, no fallback, READY" \
  || no "B: file-anchored ⇒ $(printf '%s' "$OUT" | jq -c '{do, what, decision}' 2>/dev/null)"
# the earned-fallback gate on the sub-floor path (SKILL.md AC12, reinstated): every READY exit evaluates the
# fallback while no_review_lens_posted is true and it has not run. The converged READY is preceded by the
# `fallback` step in the same round (pinned by the fallback-* goldens); the sub-floor READY is pinned here —
# an aux-only round (its one candidate a file-less `.github` annotation, confirmed MEDIUM below the HIGH
# floor, fixed) never reaches `confirm`: it churns, round 2 re-reads, and its READY evaluation runs the fallback.
b_aux_subfloor() { # <extra --start drain flags…> — through the round-1 fix report
  setup_case "$FIX/sub-floor-converged-ready"; b_allow
  gh_row 'api --method GET repos/acme/widgets/issues/7/comments*' 0 '[]'
  gh_row 'api --method GET repos/acme/widgets/check-runs/*/annotations' 0 '[{"path":".github","start_line":42,"end_line":42,"annotation_level":"warning","title":"","message":"MEDIUM: load_config ignores the exit status of jq"}]'
  drv "$DRIVER" --start drain "$@"
  [ "$(printf '%s' "$OUT" | jq -r '[.findings[]? | .source] | join(",")')" = check_outputs ] || no "B: aux-only sub-floor — round 1 candidate not check_outputs"
  drv "$DRIVER" --result-file "$FIX/sub-floor-converged-ready/report-1.json"
  [ "$(printf '%s' "$OUT" | jq -r '.what')" = "fix worker" ] || no "B: aux-only sub-floor — no fix worker"
  drv "$DRIVER" --result-file "$FIX/sub-floor-converged-ready/report-2.json"
}
b_aux_subfloor
if [ "$(printf '%s' "$OUT" | jq -r '.what')" = "validate findings" ] && [ "$(printf '%s' "$OUT" | jq -r '.round')" = 2 ] \
   && ! grep -q -- ' --names' "$C/calls.log"; then
  ok "B: aux-only sub-floor round ⇒ no sub-floor stop (confirm never runs), round 2 re-reads"
else no "B: aux-only sub-floor ⇒ $(printf '%s' "$OUT" | jq -c '{do, what, round, decision, termination_reason}' 2>/dev/null)"; fi
drv "$DRIVER" --result '{"findings":[{"id":"r2-1","verdict":"dismissed","finding":"load_config ignores the exit status of jq","reason":"already-addressed","evidence":"src/widget.sh:42 checks it"}]}'
[ "$(printf '%s' "$OUT" | jq -r '.what')" = "fallback review" ] \
  && ok "B: aux-only sub-floor ⇒ round 2's READY evaluation spawns the earned fallback" \
  || no "B: aux-only sub-floor round 2 ⇒ $(printf '%s' "$OUT" | jq -c '{do, what, decision}' 2>/dev/null)"
drv "$DRIVER" --result '{"findings":[]}'
[ "$(printf '%s' "$OUT" | jq -r '.decision')" = READY ] && grep -qx '  termination_reason: converged' < <(b_block) \
  && grep -qx '  rounds: 2' < <(b_block) \
  && ok "B: aux-only sub-floor ⇒ READY converged only after the fallback, the ledger bumped once per round (2)" \
  || no "B: aux-only sub-floor end ⇒ $(printf '%s' "$OUT" | jq -c '{do, decision, termination_reason}' 2>/dev/null)"
drv "$DRIVER" --start fallback
[ "$RCV" = 2 ] && [ -z "$OUT" ] && grep -q fallback_already_spawned <<<"$ERR" \
  && ok "B: aux-only sub-floor ⇒ the fallback stays once per run (fallback_already_spawned)" \
  || no "B: aux-only sub-floor second fallback ⇒ rc $RCV"
# the bound: on the final allowed round the withheld sub-floor stop churns into BOUND_HIT ⇒ ESCALATED, its
# comment naming the unrun fallback — the drain stays bounded and never ends READY without a review
b_aux_subfloor --max-rounds 1
if [ "$(printf '%s' "$OUT" | jq -r '.decision')" = ESCALATED ] && grep -qx '  termination_reason: bound_hit' < <(b_block) \
   && grep -qx '  rounds: 1' < <(b_block) && grep -q 'earned fallback review never ran' "$C/comments.log" \
   && ! grep -q -- ' --names' "$C/calls.log"; then
  ok "B: aux-only sub-floor at --max-rounds 1 ⇒ ESCALATED bound_hit naming the unrun fallback, never READY"
else no "B: aux-only sub-floor bound ⇒ $(printf '%s' "$OUT" | jq -c '{do, decision, message}' 2>/dev/null)"; fi
# required-check metadata unavailable: ESCALATED (cause other) by default; --required-checks all-non-neutral proceeds
setup_case "$FIX/converged-ready"; gh_row 'api --method GET repos/acme/widgets/branches/main/protection/required_status_checks' 1
drv "$DRIVER" --start drain
[ "$(printf '%s' "$OUT" | jq -r '.message')" = required_checks_unavailable ] && grep -qx '  escalation_cause: other' < <(b_block) \
  && ! grep -q '^wait ' "$C/calls.log" && ok "B: unreadable required-check metadata ⇒ ESCALATED other before the wait (fail closed)" \
  || no "B: required metadata unavailable ⇒ $(printf '%s' "$OUT" | jq -c '{do, what, message}' 2>/dev/null)"
setup_case "$FIX/converged-ready"; gh_row 'api --method GET repos/acme/widgets/branches/main/protection/required_status_checks' 1
drv "$DRIVER" --start drain --required-checks all-non-neutral
[ "$(printf '%s' "$OUT" | jq -r '.what')" = "validate findings" ] \
  && ok "B: --required-checks all-non-neutral proceeds without the metadata" || no "B: all-non-neutral ⇒ $(printf '%s' "$OUT" | jq -c '{do, what, message}' 2>/dev/null)"
# a ruleset-protected base (issue #874): classic protection 404s, the rules endpoint names the required check ⇒
# required_mode protected and the drain goes on; a 404 with no ruleset check still escalates, unchanged
RS_ROW='api --method GET repos/acme/widgets/rules/branches/main*'
setup_case "$FIX/converged-ready"
gh_row 'api --method GET repos/acme/widgets/branches/main/protection/required_status_checks' 1 '{"message":"Branch not protected","status":"404"}'
printf 'gh: Branch not protected (HTTP 404)\n' > "$C/gh.stderr"
gh_row "$RS_ROW" 0 '[{"type":"required_status_checks","parameters":{"required_status_checks":[{"context":"ci"}]}}]'
drv "$DRIVER" --start drain
[ "$(printf '%s' "$OUT" | jq -r '.what')" = "validate findings" ] && grep -q '^wait ' "$C/calls.log" \
  && ok "B: classic 404 + ruleset requiring ci ⇒ required list read from the ruleset, the drain waits and reads (no escalation)" \
  || no "B: ruleset-only protection ⇒ $(printf '%s' "$OUT" | jq -c '{do, what, message}' 2>/dev/null)"
setup_case "$FIX/converged-ready"
gh_row 'api --method GET repos/acme/widgets/branches/main/protection/required_status_checks' 1 '{"message":"Branch not protected","status":"404"}'
printf 'gh: Branch not protected (HTTP 404)\n' > "$C/gh.stderr"
drv "$DRIVER" --start drain
[ "$(printf '%s' "$OUT" | jq -r '.message')" = required_checks_unavailable ] && ! grep -q '^wait ' "$C/calls.log" \
  && ok "B: classic 404 + no ruleset check ⇒ required_checks_unavailable, unchanged (never 'every check required')" \
  || no "B: classic 404 + empty rulesets ⇒ $(printf '%s' "$OUT" | jq -c '{do, what, message}' 2>/dev/null)"
setup_case "$FIX/converged-ready"; gh_row "$RS_ROW" 1
drv "$DRIVER" --start drain
[ "$(printf '%s' "$OUT" | jq -r '.message')" = required_checks_unavailable ] && ! grep -q '^wait ' "$C/calls.log" \
  && ok "B: classic readable + unreadable ruleset read ⇒ required_checks_unavailable before the wait (fail closed)" \
  || no "B: unreadable rulesets ⇒ $(printf '%s' "$OUT" | jq -c '{do, what, message}' 2>/dev/null)"
# a SETTLED wait line carrying required=unknown still escalates (unless all-non-neutral)
setup_case "$FIX/converged-ready"
echo "SETTLED sha=$SHA_A required=unknown review_producing=settled" > "$C/seq/wait.lines"
drv "$DRIVER" --start drain
[ "$(printf '%s' "$OUT" | jq -r '.message')" = required_checks_unavailable ] && grep -qx '  escalation_cause: other' < <(b_block) \
  && ok "B: SETTLED with required=unknown ⇒ ESCALATED, never READY" || no "B: required=unknown ⇒ $(printf '%s' "$OUT" | jq -c '{do, what, message}' 2>/dev/null)"
setup_case "$FIX/converged-ready"
echo "SETTLED sha=$SHA_A required=unknown review_producing=settled" > "$C/seq/wait.lines"
drv "$DRIVER" --start drain --required-checks all-non-neutral
[ "$(printf '%s' "$OUT" | jq -r '.what')" = "validate findings" ] \
  && ok "B: required=unknown under all-non-neutral proceeds to the read" || no "B: required=unknown + all-non-neutral ⇒ $(printf '%s' "$OUT" | jq -c '{do, what, message}' 2>/dev/null)"
# GitHub's paid-plan refusal on a private Free repo: no flag needed, and every non-neutral check blocks READY.
# These legs run the REAL wait-for-checks.sh (DRV_WAIT_CMD empty) against the same gh stub, so they cover the
# path from the 403 to the drain's result, which is what the merge gate's condition 1 reads.
REQ_ROW='api --method GET repos/acme/widgets/branches/main/protection/required_status_checks'
PAID_REQ_OUT='{"message":"Upgrade to GitHub Pro or make this repository public to enable this feature.","documentation_url":"https://docs.github.com/rest/branches/branch-protection#get-status-checks-protection","status":"403"}'
PAID_ERR_LINE='gh: Upgrade to GitHub Pro or make this repository public to enable this feature. (HTTP 403)'
# paid_case <core fixture> [<the wait's protection output>] — a converged-ready sandbox whose required read refuses
# with the paid-plan 403 and whose wait reads the rollup of <core>. The stub's stderr file is shared by every failing
# row, so a case that gives the wait a different refusal drops it (stdout alone still names the paid-plan 403).
paid_case() {
  local core="$FIX/_common/$1" wait_prot="${2:-$PAID_REQ_OUT}"
  setup_case "$FIX/converged-ready"
  gh_row "$REQ_ROW" 1 "$PAID_REQ_OUT"
  gh_row 'pr view * --json statusCheckRollup*' 0 "@../_common/$1"
  if [ "$#" -lt 2 ]; then printf '%s\n' "$PAID_ERR_LINE" > "$C/gh.stderr"; fi
  {
    printf '0\t*\tpr view * --json baseRefName\t{"baseRefName":"main"}\n'
    printf '0\t*\tpr view * --json headRefOid,statusCheckRollup\t%s\n' \
      "$(jq -c --arg h "$SHA_A" '{headRefOid: $h, statusCheckRollup}' "$core")"
    printf '1\t*\tapi repos/acme/widgets/branches/main/protection\t%s\n' "$wait_prot"
  } >> "$C/gh.table"
  rm -f "$C/seq/wait.lines"
}
paid_case core-green.json
DRV_WAIT_CMD="" WFC_NO_LIST_GRACE=0 drv "$DRIVER" --start drain
[ "$(printf '%s' "$OUT" | jq -r '.what')" = "validate findings" ] \
  && ok "B: paid-plan 403 is not required_checks_unavailable: the real wait settles and the drain reads the channels" \
  || no "B: paid-plan 403 ⇒ $(printf '%s' "$OUT" | jq -c '{do, what, message}' 2>/dev/null) $(cat "$C/last.err" | head -n 3)"
DRV_WAIT_CMD="" WFC_NO_LIST_GRACE=0 drv "$DRIVER" --result-file "$FIX/converged-ready/report-1.json"
[ "$(printf '%s' "$OUT" | jq -r '.decision')" = READY ] && grep -qx '  termination_reason: converged' < <(b_block) \
  && ok "B: paid-plan 403 with green CI ⇒ READY converged, the result the merge gate reads" \
  || no "B: paid-plan 403 green ⇒ $(printf '%s' "$OUT" | jq -c '{do, what, decision, message}' 2>/dev/null)"
paid_case core-ci-red.json
DRV_WAIT_CMD="" WFC_NO_LIST_GRACE=0 drv "$DRIVER" --start drain
DRV_WAIT_CMD="" WFC_NO_LIST_GRACE=0 drv "$DRIVER" --result-file "$FIX/converged-ready/report-1.json"
[ "$(printf '%s' "$OUT" | jq -r '.decision // "none"')" != READY ] && [ "$(printf '%s' "$OUT" | jq -r '.required_failing // [] | join(",")')" = ci ] \
  && ok "B: paid-plan 403 with red CI ⇒ never READY: the check nothing lists as required goes to the fix round" \
  || no "B: paid-plan 403 red ⇒ $(printf '%s' "$OUT" | jq -c '{do, what, decision, message, required_failing}' 2>/dev/null)"
# every other refusal still escalates, at the required step and before any wait
for bad in 'gh: Resource not accessible by integration (HTTP 403)|{"message":"Resource not accessible by integration","status":"403"}|token-scope 403' \
           'gh: Server Error (HTTP 500)|{"message":"Server Error","status":"500"}|5xx' \
           'gh: Upgrade to GitHub Pro (HTTP 500)|{"message":"Upgrade to GitHub Pro","status":"500"}|5xx quoting the upgrade text'; do
  bad_err="${bad%%|*}"; bad_rest="${bad#*|}"; bad_out="${bad_rest%%|*}"; bad_label="${bad_rest#*|}"
  setup_case "$FIX/converged-ready"; gh_row "$REQ_ROW" 1 "$bad_out"; printf '%s\n' "$bad_err" > "$C/gh.stderr"
  drv "$DRIVER" --start drain
  [ "$(printf '%s' "$OUT" | jq -r '.message')" = required_checks_unavailable ] && grep -qx '  escalation_cause: other' < <(b_block) \
    && ! grep -q '^wait ' "$C/calls.log" && ok "B: $bad_label on the required read ⇒ ESCALATED before the wait" \
    || no "B: $bad_label ⇒ $(printf '%s' "$OUT" | jq -c '{do, what, message}' 2>/dev/null)"
done
# the wait makes its own protection read: a different refusal there still escalates, past a paid-plan required read
paid_case core-green.json '{"message":"API rate limit exceeded","status":"403"}'
DRV_WAIT_CMD="" WFC_NO_LIST_GRACE=0 drv "$DRIVER" --start drain
[ "$(printf '%s' "$OUT" | jq -r '.message')" = required_checks_unavailable ] && grep -qx '  escalation_cause: other' < <(b_block) \
  && ok "B: a rate-limit 403 on the wait's own read ⇒ required=unknown ⇒ ESCALATED, past a paid-plan required read" \
  || no "B: wait's rate-limit 403 ⇒ $(printf '%s' "$OUT" | jq -c '{do, what, message}' 2>/dev/null)"
# AC 9 — no readable protection, no --required-checks, no config key: the observable outcome is byte-identical to
# the driver before the named required set existed (base 40b3f49), for each of the three no-list reads. The
# bundle is every printed instruction with its exit code, the result block, the PR comments, the notify /
# postmortem recorder and the stub call log (so a wait handed an extra argument shows), normalised; the cksums
# were taken on base. On a mismatch the bundle is printed for the diff. The out-of-scope claim line
# (`claim: skipped_out_of_scope`, in the block and in the `done` instruction's copy of it) is the one line the PR
# claim adds to an out-of-scope run (B6); it is removed before the cksum, so every other byte still pins base. So is
# the read's `,changedFiles` field (usage budget B: it only sizes the round's drain-round record, leg U), and the
# wait's `--all-checks --ignore-checks []` (READY means every check at the head is green: the N leg pins it). So are
# a READY's `reviewed_sha` line and the READY decision's own head read, the last `headRefOid` call (READY names the
# live head: the H leg pins both).
ac9_drv() { drv "$@"; { printf '%s\n' "$OUT"; printf '= %s\n' "$RCV"; } >> "$C/ac9.out"; }
ac9_bundle() {
  local rf
  rf="$(ls "$C_ROOT"/.supervisor/review-heal/*.review-heal-result.md 2>/dev/null | head -n 1)"
  { cat "$C/ac9.out"; echo '-- result'; [ -n "$rf" ] && cat "$rf"; echo '-- comments'; cat "$C/comments.log"
    echo '-- side'; cat "$C/side.log"; echo '-- calls'; cat "$C/calls.log"; } | norm_text "$HERE" \
    | sed -e 's/\\n  claim: skipped_out_of_scope//' -e '/^  claim: skipped_out_of_scope$/d' -e 's/,mergeStateStatus,changedFiles$/,mergeStateStatus/' \
          -e 's/ --all-checks --ignore-checks \[\]//' \
          -e 's/\\n  reviewed_sha: [0-9a-f]*//' -e '/^  reviewed_sha: [0-9a-f]*$/d' \
    | if grep -q 'reviewed_sha' "$rf" 2>/dev/null; then
        awk '{ l[NR] = $0 } / --json headRefOid$/ { last = NR } END { for (i = 1; i <= NR; i++) if (i != last) print l[i] }'
      else cat; fi
}
ac9_check() { # <label> <expected cksum>
  local b got
  b="$(ac9_bundle)"
  got="$(printf '%s\n' "$b" | cksum | tr -d ' \t')"
  [ "$got" = "$2" ] && ok "B: AC 9 $1 — outcome byte-identical to base" \
    || no "B: AC 9 $1 — outcome changed (cksum $got, base $2):
$b"
}
ac9_rules_stderr() { # <stderr line> — the rules row's own stderr (the stub's per-row gh.stderr.<row>)
  local n; n="$(awk -F'\t' -v p="$RS_ROW" '$3 == p {print NR; exit}' "$C/gh.table")"
  printf '%s\n' "$1" > "$C/gh.stderr.$n"
}
setup_case "$FIX/converged-ready"; : > "$C/ac9.out"
gh_row "$REQ_ROW" 1 '{"message":"Branch not protected","status":"404"}'; printf 'gh: Branch not protected (HTTP 404)\n' > "$C/gh.stderr"
ac9_drv "$DRIVER" --start drain
ac9_check "plain 404, no ruleset" 10769817513098
paid_case core-green.json; : > "$C/ac9.out"
DRV_WAIT_CMD="" WFC_NO_LIST_GRACE=0 ac9_drv "$DRIVER" --start drain
DRV_WAIT_CMD="" WFC_NO_LIST_GRACE=0 ac9_drv "$DRIVER" --result-file "$FIX/converged-ready/report-1.json"
ac9_check "paid-plan 403" 27510862826159
# the mode is sidecar-only (an unset required_names reads as null, so the bundle alone cannot tell): base's mode
[ "$(jq -r '.required_mode // "absent"' "$C_ROOT"/.supervisor/review-heal/*.next-step.json 2>/dev/null)" = no_required_list ] \
  && ok "B: AC 9 paid-plan 403 — required_mode no_required_list, as on base" \
  || no "B: AC 9 paid-plan 403 — required_mode $(jq -r '.required_mode // "absent"' "$C_ROOT"/.supervisor/review-heal/*.next-step.json 2>/dev/null)"
setup_case "$FIX/converged-ready"; : > "$C/ac9.out"
gh_row "$REQ_ROW" 1 '{"message":"Branch not protected","status":"404"}'; printf 'gh: Branch not protected (HTTP 404)\n' > "$C/gh.stderr"
gh_row "$RS_ROW" 1 "$PAID_REQ_OUT"; ac9_rules_stderr "$PAID_ERR_LINE"
ac9_drv "$DRIVER" --start drain
ac9_check "classic 404 + rulesets paid-plan 403" 10769817513098
# drain-named-required-checks — a named required set (`--required-checks name:<a>,<b>` or the ROOT config's
# `required_checks`) stands in ONLY when the base's protection read leaves no list; a readable list always wins.
# Precedence: protected > the flag (all-non-neutral | name:) > the config key > the paid-plan refusal > ESCALATED.
# the red deployment status outside the named set is exempt by the owner (READY means every check at the head is
# green, so without the exception it blocks — the AC 1 control below and the N leg's named control)
NR_UT_CFG='{"auto_review": true, "required_checks": ["Unit Tests"], "ignore_checks": ["Vercel – widgets"]}'
NR_CORE="../named-required-ready/core.json"   # Unit Tests green, claude-review green, a red deployment status
nr_side() { jq -c --arg k "$1" '.[$k] // "absent"' "$C_ROOT"/.supervisor/review-heal/*.next-step.json 2>/dev/null; }
# AC 1 — config set + paid-plan 403, through the REAL wait: only Unit Tests is required, the red deployment status
# is ignored, READY converged; the same sandbox with no config key never reaches READY (the deployment blocks)
paid_case "$NR_CORE"; nr_cfg "$NR_UT_CFG"
DRV_WAIT_CMD="" WFC_NO_LIST_GRACE=0 drv "$DRIVER" --start drain
[ "$(printf '%s' "$OUT" | jq -r '.what')" = "validate findings" ] && [ "$(nr_side required_mode)" = '"named"' ] \
  && [ "$(nr_side required_names)" = '["Unit Tests"]' ] \
  && ok "B: AC 1 config required_checks + paid-plan 403 ⇒ required_mode named, required_names [Unit Tests], the real wait settles" \
  || no "B: AC 1 named start ⇒ $(nr_what) mode $(nr_side required_mode) names $(nr_side required_names)"
DRV_WAIT_CMD="" WFC_NO_LIST_GRACE=0 drv "$DRIVER" --result-file "$FIX/converged-ready/report-1.json"
[ "$(printf '%s' "$OUT" | jq -r '.decision')" = READY ] && grep -qx '  termination_reason: converged' < <(b_block) \
  && ok "B: AC 1 the red deployment status outside the named set never blocks ⇒ READY converged" \
  || no "B: AC 1 named READY ⇒ $(nr_what)"
paid_case "$NR_CORE"
DRV_WAIT_CMD="" WFC_NO_LIST_GRACE=0 drv "$DRIVER" --start drain
DRV_WAIT_CMD="" WFC_NO_LIST_GRACE=0 drv "$DRIVER" --result-file "$FIX/converged-ready/report-1.json"
[ "$(printf '%s' "$OUT" | jq -r '.decision // "none"')" != READY ] && [ "$(nr_side required_mode)" = '"no_required_list"' ] \
  && ok "B: AC 1 control — no config key: no_required_list, the red deployment status blocks READY (unchanged)" \
  || no "B: AC 1 control ⇒ $(nr_what) mode $(nr_side required_mode)"
# AC6 with NO discovered list (paid-plan 403 ⇒ no_required_list, and --required-checks all-non-neutral), through the
# REAL wait: the rollup-derived required set never shields a check from ignore_checks, so the ignored red deployment
# status is skipped and reported (checks_ignored) — the same judgement the merge gate gives that config
for n_flag in "" all-non-neutral; do
  paid_case "$NR_CORE"; nr_cfg '{"auto_review": true, "ignore_checks": ["Vercel – widgets"]}'
  DRV_WAIT_CMD="" WFC_NO_LIST_GRACE=0 drv "$DRIVER" --start drain ${n_flag:+--required-checks "$n_flag"}
  DRV_WAIT_CMD="" WFC_NO_LIST_GRACE=0 drv "$DRIVER" --result-file "$FIX/converged-ready/report-1.json"
  if [ "$(printf '%s' "$OUT" | jq -r '.decision')" = READY ] && grep -qx '  termination_reason: converged' < <(b_block) \
     && grep -qx '  checks_ignored: \["Vercel – widgets"\]' < <(b_block) \
     && [ "$(nr_side required_mode)" = "\"${n_flag:-no_required_list}\"" ]; then
    ok "B: AC6 ${n_flag:-no_required_list} + ignore_checks [Vercel – widgets] ⇒ the red status is ignored (checks_ignored), READY converged"
  else no "B: AC6 ${n_flag:-no_required_list} ignore ⇒ $(nr_what) mode $(nr_side required_mode) $(b_block | grep checks_)"; fi
done
# AC 1 — the scoped wait is handed the named set (and only under named)
setup_case "$FIX/named-required-ready"; drv "$DRIVER" --start drain
grep -q '^wait .* --call-max 540 --named-required \["Unit Tests"\]$' "$C/calls.log" \
  && ok "B: AC 1 under named the scoped wait gets --named-required [\"Unit Tests\"]" \
  || no "B: AC 1 wait args ⇒ $(grep '^wait ' "$C/calls.log")"
# AC 2 — the flag's set wins over the config's; Lint is required (absent from the rollup ⇒ failing, never READY)
setup_case "$FIX/named-required-ready"; drv "$DRIVER" --start drain --required-checks "name:Unit Tests,Lint"
[ "$(nr_side required_names)" = '["Unit Tests","Lint"]' ] && [ "$(nr_side required_mode)" = '"named"' ] \
  && [ "$(nr_side flag_required_checks)" = '"name:Unit Tests,Lint"' ] \
  && grep -q '^wait .*--named-required \["Unit Tests","Lint"\]$' "$C/calls.log" \
  && ok "B: AC 2 --required-checks name:Unit Tests,Lint wins over the config ⇒ required_names [Unit Tests, Lint]" \
  || no "B: AC 2 flag over config ⇒ names $(nr_side required_names) flag $(nr_side flag_required_checks)"
drv "$DRIVER" --result-file "$FIX/named-required-ready/report-1.json"
[ "$(printf '%s' "$OUT" | jq -r '.decision // "none"')" != READY ] && [ "$(nr_side required_failing | jq -r 'map(.name) | join(",")')" = Lint ] \
  && ok "B: AC 2 Lint is required: absent from the rollup it is failing, never READY" \
  || no "B: AC 2 Lint ⇒ $(nr_what) failing $(nr_side required_failing)"
# AC 3 — the confirming pass under named takes the set; under protected it never does
setup_case "$FIX/sub-floor-converged-ready"; nr_cfg '{"required_checks": ["ci"]}'; gh_row "$REQ_ROW" 1 "$PAID_REQ_OUT"
drv "$DRIVER" --start drain; drv "$DRIVER" --result-file "$FIX/sub-floor-converged-ready/report-1.json"
drv "$DRIVER" --result-file "$FIX/sub-floor-converged-ready/report-2.json"
grep -q "^wait $PR --sha $SHA_B .*--all-checks --ignore-checks \[\] --names --running-bound 3600 --call-max 540 --named-required \[\"ci\"\]$" "$C/calls.log" \
  && [ "$(printf '%s' "$OUT" | jq -r '.decision')" = READY ] \
  && ok "B: AC 3 under named the SHA-bound confirming pass confirms only the named set (--named-required)" \
  || no "B: AC 3 confirm args ⇒ $(grep "^wait $PR --sha $SHA_B" "$C/calls.log") $(nr_what)"
setup_case "$FIX/sub-floor-converged-ready"
drv "$DRIVER" --start drain; drv "$DRIVER" --result-file "$FIX/sub-floor-converged-ready/report-1.json"
drv "$DRIVER" --result-file "$FIX/sub-floor-converged-ready/report-2.json"
grep -q "^wait $PR --sha $SHA_B .*--all-checks --ignore-checks \[\] --names" "$C/calls.log" && ! grep -q -- '--named-required' "$C/calls.log" \
  && ok "B: AC 3 control — under protected neither wait carries --named-required" \
  || no "B: AC 3 control ⇒ $(grep '^wait ' "$C/calls.log")"
# AC 4 — readable protection requiring ci wins: the config set is neither added nor substituted
setup_case "$FIX/converged-ready"; nr_cfg "$NR_UT_CFG"; drv "$DRIVER" --start drain
[ "$(nr_side required_mode)" = '"protected"' ] && [ "$(nr_side required_names)" = '["ci"]' ] && ! grep -q -- '--named-required' "$C/calls.log" \
  && ok "B: AC 4 readable protection [ci] + config [Unit Tests] ⇒ protected, exactly [ci], the wait gets no named set" \
  || no "B: AC 4 protected wins ⇒ mode $(nr_side required_mode) names $(nr_side required_names)"
# AC 5 — a reviews-only protected base (404 "Required status checks not enabled" on the required read — the drain's
# read; the wait's own /protection read answers 200, pinned in test-wait-for-checks.sh 56): the config set is
# ignored, the outcome byte-identical to the same base with no config key; a `name:` flag is ignored there too
NR_404_ON='{"message":"Required status checks not enabled","documentation_url":"https://docs.github.com/rest/branches/branch-protection#get-status-checks-protection","status":"404"}'
nr_reviews_only() { setup_case "$FIX/converged-ready"; : > "$C/ac9.out"; gh_row "$REQ_ROW" 1 "$NR_404_ON"
  printf 'gh: Required status checks not enabled (HTTP 404)\n' > "$C/gh.stderr"; }
nr_reviews_only; ac9_drv "$DRIVER" --start drain; NR_B0="$(ac9_bundle)"
nr_reviews_only; nr_cfg "$NR_UT_CFG"; ac9_drv "$DRIVER" --start drain; NR_B1="$(ac9_bundle)"
[ "$NR_B0" = "$NR_B1" ] && [ "$(printf '%s' "$OUT" | jq -r '.message')" = required_checks_unavailable ] \
  && ok "B: AC 5 reviews-only protection (404 not enabled) + config ⇒ the config ignored, outcome byte-identical to no key" \
  || no "B: AC 5 reviews-only ⇒ $(nr_what); differs: $(diff <(printf '%s\n' "$NR_B0") <(printf '%s\n' "$NR_B1") | head -n 5)"
nr_reviews_only; drv "$DRIVER" --start drain --required-checks "name:Unit Tests"
[ "$(printf '%s' "$OUT" | jq -r '.message')" = required_checks_unavailable ] && ! grep -q '^wait ' "$C/calls.log" \
  && ok "B: AC 5 reviews-only protection + --required-checks name: ⇒ not named (protection exists), required_checks_unavailable" \
  || no "B: AC 5 reviews-only + name: ⇒ $(nr_what)"
# a 404 that cannot see the protection ("Not Found" — a token without admin read) is an unreadable read ⇒ named
setup_case "$FIX/converged-ready"; nr_cfg "$NR_UT_CFG"
gh_row "$REQ_ROW" 1 '{"message":"Not Found","documentation_url":"https://docs.github.com/rest/branches/branch-protection#get-status-checks-protection","status":"404"}'
printf 'gh: Not Found (HTTP 404)\n' > "$C/gh.stderr"; drv "$DRIVER" --start drain
[ "$(nr_side required_mode)" = '"named"' ] && ok "B: a 404 Not Found (no admin read) + config ⇒ named (an unreadable read)" \
  || no "B: 404 Not Found + config ⇒ $(nr_what) mode $(nr_side required_mode)"
# classic protection READABLE ([ci]) with only the ruleset read failing (a 502) is a protection, not "no list": the
# config set and a `name:` flag are both ignored, the outcome byte-identical to the same read with no key —
# ESCALATED required_checks_unavailable before the wait, as with no named set
nr_classic_rs_fail() { setup_case "$FIX/converged-ready"; : > "$C/ac9.out"; gh_row "$RS_ROW" 1 '{"message":"Server Error","status":"502"}'
  ac9_rules_stderr 'gh: Server Error (HTTP 502)'; }
nr_classic_rs_fail; ac9_drv "$DRIVER" --start drain; NR_B0="$(ac9_bundle)"
nr_classic_rs_fail; nr_cfg "$NR_UT_CFG"; ac9_drv "$DRIVER" --start drain; NR_B1="$(ac9_bundle)"
[ "$NR_B0" = "$NR_B1" ] && [ "$(printf '%s' "$OUT" | jq -r '.message')" = required_checks_unavailable ] \
  && [ "$(nr_side required_mode)" != '"named"' ] && ! grep -q '^wait ' "$C/calls.log" \
  && ok "B: classic readable [ci] + rulesets 502 + config ⇒ never named, ESCALATED required_checks_unavailable, byte-identical to no key" \
  || no "B: classic readable + rulesets 502 + config ⇒ $(nr_what) mode $(nr_side required_mode); differs: $(diff <(printf '%s\n' "$NR_B0") <(printf '%s\n' "$NR_B1") | head -n 5)"
nr_classic_rs_fail; drv "$DRIVER" --start drain --required-checks "name:Unit Tests"
[ "$(printf '%s' "$OUT" | jq -r '.message')" = required_checks_unavailable ] && [ "$(nr_side required_mode)" != '"named"' ] \
  && ok "B: classic readable [ci] + rulesets 502 + --required-checks name: ⇒ never named, required_checks_unavailable" \
  || no "B: classic readable + rulesets 502 + name: ⇒ $(nr_what) mode $(nr_side required_mode)"
# classic 404 "Branch not protected" + rulesets 502: no list was read at all ⇒ the config set stands in
setup_case "$FIX/converged-ready"; nr_cfg "$NR_UT_CFG"
gh_row "$REQ_ROW" 1 '{"message":"Branch not protected","status":"404"}'; printf 'gh: Branch not protected (HTTP 404)\n' > "$C/gh.stderr"
gh_row "$RS_ROW" 1 '{"message":"Server Error","status":"502"}'; ac9_rules_stderr 'gh: Server Error (HTTP 502)'
drv "$DRIVER" --start drain
[ "$(nr_side required_mode)" = '"named"' ] && ok "B: classic 404 + rulesets 502 + config ⇒ named (no list was read)" \
  || no "B: classic 404 + rulesets 502 + config ⇒ $(nr_what) mode $(nr_side required_mode)"
# reviews-only protection (classic 404 "Required status checks not enabled") + rulesets 500: the 404's body still
# says a protection exists (drain-gh-read carries it as `(classic: …)`; the wait's /protection read answers 200 and
# ignores --named-required) ⇒ never named, ESCALATED required_checks_unavailable, byte-identical to no key
nr_reviews_only_rs_fail() { nr_reviews_only; gh_row "$RS_ROW" 1 '{"message":"Server Error","status":"500"}'
  ac9_rules_stderr 'gh: Server Error (HTTP 500)'; }
nr_reviews_only_rs_fail; ac9_drv "$DRIVER" --start drain; NR_B0="$(ac9_bundle)"
nr_reviews_only_rs_fail; nr_cfg "$NR_UT_CFG"; ac9_drv "$DRIVER" --start drain; NR_B1="$(ac9_bundle)"
[ "$NR_B0" = "$NR_B1" ] && [ "$(printf '%s' "$OUT" | jq -r '.message')" = required_checks_unavailable ] \
  && [ "$(nr_side required_mode)" != '"named"' ] && ! grep -q '^wait ' "$C/calls.log" \
  && ok "B: reviews-only 404 + rulesets 500 + config ⇒ never named, required_checks_unavailable, byte-identical to no key" \
  || no "B: reviews-only 404 + rulesets 500 + config ⇒ $(nr_what) mode $(nr_side required_mode); differs: $(diff <(printf '%s\n' "$NR_B0") <(printf '%s\n' "$NR_B1") | head -n 5)"
nr_reviews_only_rs_fail; drv "$DRIVER" --start drain --required-checks "name:Unit Tests"
[ "$(printf '%s' "$OUT" | jq -r '.message')" = required_checks_unavailable ] && [ "$(nr_side required_mode)" != '"named"' ] \
  && ok "B: reviews-only 404 + rulesets 500 + --required-checks name: ⇒ never named, required_checks_unavailable" \
  || no "B: reviews-only 404 + rulesets 500 + name: ⇒ $(nr_what) mode $(nr_side required_mode)"
# a 404 that cannot see the protection ("Not Found") + rulesets 500: no list was read at all ⇒ named
setup_case "$FIX/converged-ready"; nr_cfg "$NR_UT_CFG"
gh_row "$REQ_ROW" 1 '{"message":"Not Found","status":"404"}'; printf 'gh: Not Found (HTTP 404)\n' > "$C/gh.stderr"
gh_row "$RS_ROW" 1 '{"message":"Server Error","status":"500"}'; ac9_rules_stderr 'gh: Server Error (HTTP 500)'
drv "$DRIVER" --start drain
[ "$(nr_side required_mode)" = '"named"' ] && ok "B: classic 404 Not Found + rulesets 500 + config ⇒ named (no list was read)" \
  || no "B: classic 404 Not Found + rulesets 500 + config ⇒ $(nr_what) mode $(nr_side required_mode)"
# a blank name is not a check name (required-checks-named.sh): config ["  "] is malformed
setup_case "$FIX/named-required-ready"; nr_cfg '{"required_checks": ["  "]}'; drv "$DRIVER" --start drain
[ "$(printf '%s' "$OUT" | jq -r '.message')" = required_checks_unavailable ] && grep -q "config.json's required_checks is malformed" "$C/comments.log" \
  && ok "B: config [\"  \"] ⇒ malformed (a blank name), ESCALATED required_checks_unavailable" \
  || no "B: config [\"  \"] ⇒ $(nr_what)"
# AC 6 — --required-checks all-non-neutral wins over the config key
setup_case "$FIX/converged-ready"; nr_cfg "$NR_UT_CFG"
gh_row "$REQ_ROW" 1 '{"message":"Resource not accessible by integration","status":"403"}'
printf 'gh: Resource not accessible by integration (HTTP 403)\n' > "$C/gh.stderr"
drv "$DRIVER" --start drain --required-checks all-non-neutral
[ "$(nr_side required_mode)" = '"all-non-neutral"' ] && [ "$(nr_side required_names)" = '"absent"' ] && ! grep -q -- '--named-required' "$C/calls.log" \
  && ok "B: AC 6 unreadable + config + --required-checks all-non-neutral ⇒ the flag wins (all-non-neutral)" \
  || no "B: AC 6 ⇒ mode $(nr_side required_mode) names $(nr_side required_names)"
# AC 7 — a named check that never shows in the rollup: ELAPSED ⇒ ESCALATED required_check_absent naming it (a
# check-driven escalation through the classifier), never READY; a named check present but in flight stays check_wait_elapsed
setup_case "$FIX/named-required-ready"; gh_row 'pr view * --json statusCheckRollup*' 0 '@../_common/core-green.json'
echo "ELAPSED sha=$SHA_A required=pending review_producing=settled pending=none" > "$C/seq/wait.lines"
echo "escalation_cause: check_pending check=Unit Tests run_id=- attempt=1 sha=$SHA_A" > "$C/seq/escalation.lines"
drv "$DRIVER" --start drain
[ "$(printf '%s' "$OUT" | jq -r '.decision')" = ESCALATED ] && [ "$(printf '%s' "$OUT" | jq -r '.message')" = required_check_absent ] \
  && grep -q '^required_check_absent Unit Tests — ' "$C/comments.log" \
  && grep -qx "escalation escalation-cause $PR --sha $SHA_A" "$C/calls.log" && grep -qx '  escalation_cause: check_pending' < <(b_block) \
  && ok "B: AC 7 a named check never in the rollup ⇒ ESCALATED required_check_absent naming Unit Tests (check-driven cause)" \
  || no "B: AC 7 absent ⇒ $(nr_what) comment: $(grep -m1 required_check "$C/comments.log")"
setup_case "$FIX/named-required-ready"
echo "ELAPSED sha=$SHA_A required=pending review_producing=settled pending=none" > "$C/seq/wait.lines"
drv "$DRIVER" --start drain
[ "$(printf '%s' "$OUT" | jq -r '.message')" = check_wait_elapsed ] \
  && ok "B: AC 7 control — the named check present in the rollup ⇒ check_wait_elapsed (not absent)" \
  || no "B: AC 7 control ⇒ $(nr_what)"
# AC 8 — a malformed config key with protection unreadable ⇒ ESCALATED required_checks_unavailable naming the key
for nr_bad in '{"required_checks": []}' '{"required_checks": "Unit Tests"}' '{"required_checks": [1]}'; do
  setup_case "$FIX/named-required-ready"; nr_cfg "$nr_bad"; drv "$DRIVER" --start drain
  [ "$(printf '%s' "$OUT" | jq -r '.message')" = required_checks_unavailable ] && grep -q "config.json's required_checks is malformed" "$C/comments.log" \
    && ! grep -q '^wait ' "$C/calls.log" \
    && ok "B: AC 8 config $nr_bad ⇒ ESCALATED required_checks_unavailable naming required_checks, before the wait" \
    || no "B: AC 8 $nr_bad ⇒ $(nr_what)"
done
# AC 10 — an empty name list or an empty name ⇒ exit 2, nothing printed, nothing written
for nr_arg in 'name:' 'name:,a' 'name:a,' 'everything'; do
  setup_case "$FIX/named-required-ready"; rm -rf "$C_ROOT/.supervisor"
  drv "$DRIVER" --start drain --required-checks "$nr_arg"
  [ "$RCV" = 2 ] && [ -z "$OUT" ] && [ ! -e "$C_ROOT/.supervisor" ] && [ ! -s "$C/calls.log" ] && grep -q -- '--required-checks' <<<"$ERR" \
    && ok "B: AC 10 --required-checks '$nr_arg' ⇒ exit 2 usage error, nothing printed, nothing written" \
    || no "B: AC 10 '$nr_arg' ⇒ rc $RCV out '$OUT' err '$ERR'"
done
# AC 11 — the driver reads --root's .supervisor/config.json, never the cwd's
setup_case "$FIX/named-required-ready"; mkdir -p "$C/elsewhere/.supervisor"
printf '%s\n' '{"required_checks": ["Other Check"]}' > "$C/elsewhere/.supervisor/config.json"
DRV_CWD="$C/elsewhere" drv "$DRIVER" --start drain --root "$C_ROOT"
[ "$(nr_side required_names)" = '["Unit Tests"]' ] && [ ! -d "$C/elsewhere/.supervisor/review-heal" ] \
  && ok "B: AC 11 the named set comes from --root's .supervisor/config.json, not the cwd's" \
  || no "B: AC 11 --root config ⇒ names $(nr_side required_names)"
# AC 12 — every drain invocation automate-next-step.sh builds (inline, fresh-phase, fix-now) passes no
# --required-checks, so the config key applies; a later passthrough would shadow it silently
NR_INV="$(grep -E '(inv|dinv)="/review-pr \$PR --until-mergeable' "$HERE/automate-next-step.sh")"
[ "$(printf '%s\n' "$NR_INV" | grep -c .)" -ge 3 ] && ! grep -q -- '--required-checks' "$HERE/automate-next-step.sh" \
  && ok "B: AC 12 automate-next-step.sh builds $(printf '%s\n' "$NR_INV" | grep -c .) drain invocations, none with --required-checks" \
  || no "B: AC 12 drain invocations ⇒ $(grep -n -- '--required-checks\|until-mergeable --no-auto' "$HERE/automate-next-step.sh" | head -n 5)"
# thread classification: a human-authored unresolved thread and a RESOLVED bot thread are no candidates
setup_case "$FIX/converged-ready"
gh_row 'api graphql *' 0 '{"data":{"repository":{"pullRequest":{"reviewThreads":{"pageInfo":{"hasNextPage":false},"nodes":[{"isResolved":false,"comments":{"nodes":[{"author":{"login":"alice","__typename":"User"},"body":"Reviewed: one finding, please rename load_config"}]}},{"isResolved":true,"comments":{"nodes":[{"author":{"login":"claude[bot]","__typename":"Bot"},"body":"Reviewed a1b2c3d. One finding: widget.sh line 9 quotes nothing"}]}}]}}}}}'
drv "$DRIVER" --start drain
[ "$(printf '%s' "$OUT" | jq -r '.what')" = "validate findings" ] && [ "$(printf '%s' "$OUT" | jq -r '[.findings[] | .source] | join(",")')" = issue_comments ] \
  && ok "B: a human-authored unresolved thread and a resolved bot thread are never candidates (only the issue comment is)" \
  || no "B: thread classification ⇒ $(printf '%s' "$OUT" | jq -c '{what, sources: [.findings[]?.source]}' 2>/dev/null)"
drv "$DRIVER" --result-file "$FIX/converged-ready/report-1.json"
[ "$(printf '%s' "$OUT" | jq -r '.decision')" = READY ] && ok "B: an unresolved human thread never blocks READY" \
  || no "B: human thread ⇒ $(printf '%s' "$OUT" | jq -c '{do, decision, message}' 2>/dev/null)"
grep -q '^webhook .*surfaced, never awaited: 1 unresolved human/unknown-author thread(s), reviewDecision REVIEW_REQUIRED$' "$C/side.log" \
  && grep -q '^notify READY .*surfaced, never awaited: 1 unresolved human/unknown-author thread(s)' "$C/side.log" \
  && ok "B: the human thread and REVIEW_REQUIRED are surfaced in the notification (desktop + webhook), never awaited" \
  || no "B: human signals not surfaced: $(cat "$C/side.log")"
# a countable rule FAILS in round 1, then reads `unstamped` in round 2 ⇒ ESCALATED rules_fail_then_unstamped
setup_case "$FIX/fallback-no-review-lens"
{ printf '%s\n' '{"verdict":"fail","selected":["R7"],"countable":["R7"],"advisory":[],"passed":[],"failing":["R7"],"unresolved":[],"checks_passed":"0/1"}'
  printf '%s\n' '{"verdict":"unstamped","selected":["R7"],"countable":["R7"],"advisory":[],"passed":[],"failing":[],"unresolved":[],"checks_passed":null}'; } > "$C/seq/rules.lines"
drv "$DRIVER" --start drain
drv "$DRIVER" --result "{\"pushed\":true,\"pushed_sha\":\"$SHA_B\",\"self_review\":\"self_review: ordering, run-once guards — clean\"}"
[ "$(printf '%s' "$OUT" | jq -r '.message')" = rules_fail_then_unstamped ] && grep -qx '  rules_gate: unstamped' < <(b_block) \
  && ! grep -q termination_reason < <(b_block) && grep -q 'rules_fail_then_unstamped: R7 failed earlier, now unstamped' "$C/comments.log" \
  && ok "B: a remembered countable fail turning unstamped ⇒ ESCALATED rules_fail_then_unstamped, termination_reason unset" \
  || no "B: fail-then-unstamped ⇒ $(printf '%s' "$OUT" | jq -c '{do, what, decision, message}' 2>/dev/null)"
# two countable rules FAIL in round 1, then the gate reads `unresolved` naming one rule ⇒ the unresolved
# branch counts its own unresolved rules (1), never the remembered failures (2)
setup_case "$FIX/fallback-no-review-lens"
{ printf '%s\n' '{"verdict":"fail","selected":["R7","R8"],"countable":["R7","R8"],"advisory":[],"passed":[],"failing":["R7","R8"],"unresolved":[],"checks_passed":"0/2"}'
  printf '%s\n' '{"verdict":"unresolved","selected":["R1"],"countable":["R1"],"advisory":[],"passed":[],"failing":[],"unresolved":["R1"],"checks_passed":null}'; } > "$C/seq/rules.lines"
drv "$DRIVER" --start drain
drv "$DRIVER" --result "{\"pushed\":true,\"pushed_sha\":\"$SHA_B\",\"self_review\":\"self_review: ordering, run-once guards — clean\"}"
[ "$(printf '%s' "$OUT" | jq -r '.do')" = done ] && grep -qx '  rules_gate: unresolved' < <(b_block) && grep -qx '  remaining_issues: 1' < <(b_block) \
  && ok "B: rules gate unresolved after two remembered failures ⇒ remaining_issues counts the unresolved rule only" \
  || no "B: unresolved remaining_issues ⇒ $(printf '%s' "$OUT" | jq -c '{do, message}' 2>/dev/null) $(b_block | grep remaining_issues)"
# the confirming pass reads an off-list verdict ⇒ stored and reported as `unreadable`, never the raw string
setup_case "$FIX/sub-floor-converged-ready"
{ cat "$FIX/_common/rules.lines"; printf '%s\n' '{"verdict":"totally-fine","selected":[],"countable":[],"advisory":[],"passed":[],"failing":[],"unresolved":[],"checks_passed":null}'; } > "$C/seq/rules.lines"
drv "$DRIVER" --start drain; drv "$DRIVER" --result-file "$FIX/sub-floor-converged-ready/report-1.json"
drv "$DRIVER" --result-file "$FIX/sub-floor-converged-ready/report-2.json"
# (the verdict is not passable either way, so the round churns on; the raw string must never be stored)
[ -d "$C_ROOT/.supervisor" ] && ! grep -q 'totally-fine' "$C/last.out" && ! grep -rq 'totally-fine' "$C_ROOT/.supervisor" \
  && grep -rq '"rules_gate": *"unreadable"' "$C_ROOT/.supervisor" \
  && ok "B: an off-list rules verdict at the confirming pass reads unreadable (the shared allow-list)" \
  || no "B: confirm off-list verdict ⇒ $(grep -rho '"rules_gate": *"[^"]*"' "$C_ROOT/.supervisor" | tr '\n' ' ')"
# a bot-authored unresolved thread with no review marker is not a human thread
setup_case "$FIX/converged-ready"
gh_row 'api graphql *' 0 '{"data":{"repository":{"pullRequest":{"reviewThreads":{"pageInfo":{"hasNextPage":false},"nodes":[{"isResolved":false,"comments":{"nodes":[{"author":{"login":"claude[bot]","__typename":"Bot"},"body":"Thanks, that looks right now"}]}}]}}}}}'
drv "$DRIVER" --start drain; drv "$DRIVER" --result-file "$FIX/converged-ready/report-1.json"
[ "$(printf '%s' "$OUT" | jq -r '.decision')" = READY ] && ! grep -q 'unresolved human' "$C/side.log" \
  && ok "B: a marker-less bot thread is never counted as an unresolved human thread" \
  || no "B: marker-less bot thread ⇒ $(grep -o 'surfaced[^,]*' "$C/side.log" | head -n 1)"
# a non-Actions detailsUrl carrying /job/<digits> is never read as a check-run id
setup_case "$FIX/converged-ready"
gh_row 'pr view * --json statusCheckRollup*' 0 "$(sed 's#https://github.com/acme/widgets/actions/runs/1002/job/2002#https://ci.example.invalid/acme/job/2002#' "$FIX/_common/core-green.json")"
drv "$DRIVER" --start drain
! grep -q 'check-runs/2002' "$C/calls.log" && grep -q 'check-runs/2001' "$C/calls.log" \
  && ok "B: a /job/<digits> URL outside the Actions shape is not read as a check-run id (an Actions one is)" \
  || no "B: non-Actions job URL ⇒ $(grep -o 'check-runs/[0-9]*' "$C/calls.log" | sort -u | tr '\n' ' ')"
