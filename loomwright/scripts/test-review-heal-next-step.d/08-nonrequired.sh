declare -F setup_case >/dev/null && [ -n "${WORK:-}" ] && [ -d "$WORK" ] || { echo "${BASH_SOURCE[0]##*/}: run via test-review-heal-next-step.sh, never standalone (its cases need the suite's \$WORK)" >&2; exit 2; }
# --------------------------------------------------------------------------------------
# N — READY means every check at the head is green (ready-means-every-check-green): a non-required check (the
# `e2e` below — neither required nor review-producing) is waited on, blocks READY when red (a fix round, or ESCALATED
# non_required_check_failed when the probe says it never ran), and only the owner's `ignore_checks` exempts it
# --------------------------------------------------------------------------------------
echo "N: non-required checks and ignore_checks"
N_E2E_OK='{"__typename":"CheckRun","name":"e2e","status":"COMPLETED","conclusion":"SUCCESS","detailsUrl":"https://github.com/acme/widgets/actions/runs/3003/job/4003"}'
N_E2E_RED='{"__typename":"CheckRun","name":"e2e","status":"COMPLETED","conclusion":"FAILURE","detailsUrl":"https://github.com/acme/widgets/actions/runs/3003/job/4003"}'
n_core() { # <e2e entry json> — core-green.json with the e2e check appended
  jq -c --argjson e "$1" '.statusCheckRollup += [$e]' "$FIX/_common/core-green.json"
}
n_case() { # <e2e entry json> [config json] — a converged-ready sandbox whose rollup carries e2e
  setup_case "$FIX/converged-ready"
  gh_row 'pr view * --json statusCheckRollup*' 0 "$(n_core "$1")"
  [ "$#" -lt 2 ] || nr_cfg "$2"
}
n_side() { jq -c --arg k "$1" '.[$k] // "absent"' "$C_ROOT"/.supervisor/review-heal/*.next-step.json 2>/dev/null; }
N_HUMAN='{"findings":[{"id":"r1-1","verdict":"confirmed","finding":"load_config ignores the exit status of jq","auto_fixable":false}]}'
# AC1 — a non-required check still running is WAITED on (the wait gets --all-checks, before --call-max) and is listed
# in checks_waited once it settles
n_case "$N_E2E_OK"
printf '%s\n' "CONTINUE sha=$SHA_A remaining=600 pending=e2e" "SETTLED sha=$SHA_A required=green review_producing=settled" > "$C/seq/wait.lines"
drv "$DRIVER" --start drain; n_rc="$RCV"; drv "$DRIVER"
drv "$DRIVER" --result-file "$FIX/converged-ready/report-1.json"
if [ "$n_rc" = 3 ] && grep -q "^wait $PR --sha $SHA_A .*--review-check-pattern \*review\*,claude\* --all-checks --ignore-checks \[\] --running-bound 3600 --call-max 540$" "$C/calls.log" \
   && grep -q "^wait $PR --sha $SHA_A .*--all-checks --ignore-checks \[\] --running-bound 3600 --call-max 540 --continue$" "$C/calls.log" \
   && [ "$(printf '%s' "$OUT" | jq -r '.decision')" = READY ] && grep -qx '  checks_waited: \[ci, claude-review, e2e\]' < <(b_block); then
  ok "N: AC1 a running non-required check is waited on (--all-checks, resumed) and listed in checks_waited"
else no "N: AC1 waited ⇒ rc $n_rc, $(nr_what), waits: $(grep '^wait ' "$C/calls.log" | tr '\n' '|') $(b_block | grep checks_waited)"; fi
# AC2 (converged path) — a red non-required check never lets the round reach READY: it joins required_failing
# (required: false) and goes to the fix worker like a red required check; its output is never read (not scoped)
n_case "$N_E2E_RED"
drv "$DRIVER" --start drain; drv "$DRIVER" --result-file "$FIX/converged-ready/report-1.json"
if [ "$(printf '%s' "$OUT" | jq -r '.what')" = "fix worker" ] && [ "$(printf '%s' "$OUT" | jq -c '.required_failing')" = '["e2e"]' ] \
   && [ "$(n_side required_failing | jq -c 'map(select(.name == "e2e") | .required)')" = '[false]' ] \
   && ! grep -q 'check-runs/4003' "$C/calls.log"; then
  ok "N: AC2 a red non-required check ⇒ not READY: the fix worker gets it (required: false), its output never read"
else no "N: AC2 red non-required ⇒ $(nr_what) failing $(n_side required_failing)"; fi
# AC2 / AC10 — the probe says it never ran (a startup failure, untrusted_infra) ⇒ ESCALATED non_required_check_failed
# naming it and the owner's lever (check-driven cause, termination_reason unset), never a fix worker; the required
# twin (ci-untrusted-escalated golden) still ends ci_untrusted
n_case "$N_E2E_RED"
echo '{"check":"e2e","verdict":"untrusted_infra","reason":"startup_failure","steps_count":0,"runner_assigned":false,"annotation_match":null,"run_id":"3003"}' > "$C/seq/probe.lines"
echo "escalation_cause: check_red check=e2e run_id=3003 attempt=1 sha=$SHA_A" > "$C/seq/escalation.lines"
drv "$DRIVER" --start drain; drv "$DRIVER" --result-file "$FIX/converged-ready/report-1.json"
if [ "$(printf '%s' "$OUT" | jq -r '.decision')" = ESCALATED ] && [ "$(printf '%s' "$OUT" | jq -r '.message')" = non_required_check_failed ] \
   && grep -q '^non_required_check_failed e2e — ' "$C/comments.log" && grep -q 'ignore_checks' "$C/comments.log" \
   && grep -q 'gh run rerun 3003 --failed' "$C/comments.log" && grep -qx '  escalation_cause: check_red' < <(b_block) \
   && grep -qx '  escalation_check: "e2e"' < <(b_block) && ! grep -q termination_reason < <(b_block) \
   && grep -q '{check: "e2e", reason: startup_failure, run_id: "3003"}' < <(b_block) \
   && grep -qx "escalation escalation-cause $PR --sha $SHA_A" "$C/calls.log" && ! grep -q '"what":"fix worker"' "$C/last.out"; then
  ok "N: AC10 a non-required check probed untrusted_infra ⇒ ESCALATED non_required_check_failed e2e (check-driven, names ignore_checks)"
else no "N: AC10 untrusted non-required ⇒ $(nr_what) comment: $(head -n 1 "$C/comments.log")"; fi
# AC2 (sub-floor confirm path, the REAL wait) — the confirming pass judges the whole rollup at the pushed sha: a red
# non-required check there ⇒ ESCALATED confirming_pass_failed, never READY sub_floor_converged; green ⇒ READY (control)
n_subfloor() { # <e2e entry json at the pushed sha>
  setup_case "$FIX/sub-floor-converged-ready"; rm -f "$C/seq/wait.lines"
  {
    printf '0\t*\tpr view * --json baseRefName\t{"baseRefName":"main"}\n'
    printf '0\t*\tapi repos/acme/widgets/branches/main/protection\t{"required_status_checks":{"contexts":["ci"]}}\n'
    printf '0\t1\tpr view * --json headRefOid,statusCheckRollup\t%s\n' "$(jq -c --arg h "$SHA_A" '{headRefOid: $h, statusCheckRollup}' "$FIX/_common/core-green.json")"
    printf '0\t*\tpr view * --json headRefOid,statusCheckRollup\t%s\n' "$(n_core "$1" | jq -c --arg h "$SHA_B" '{headRefOid: $h, statusCheckRollup}')"
  } >> "$C/gh.table"
  DRV_WAIT_CMD="" drv "$DRIVER" --start drain; DRV_WAIT_CMD="" drv "$DRIVER" --result-file "$FIX/sub-floor-converged-ready/report-1.json"
  DRV_WAIT_CMD="" drv "$DRIVER" --result-file "$FIX/sub-floor-converged-ready/report-2.json"
}
n_subfloor "$N_E2E_RED"
if [ "$(printf '%s' "$OUT" | jq -r '.message')" = confirming_pass_failed ] && ! grep -q sub_floor_fixed < <(b_block) \
   && grep -qx '  escalation_cause: check_red' < <(b_block); then
  ok "N: AC2 sub-floor confirm with a red non-required check (real wait, --all-checks) ⇒ ESCALATED confirming_pass_failed, never READY"
else no "N: AC2 sub-floor red non-required ⇒ $(printf '%s' "$OUT" | jq -c '{do, what, decision, message, termination_reason}' 2>/dev/null) $(head -c 300 "$C/last.err")"; fi
n_subfloor "$N_E2E_OK"
[ "$(printf '%s' "$OUT" | jq -r '.termination_reason')" = sub_floor_converged ] \
  && ok "N: AC2 control — the same confirm with e2e green ⇒ READY sub_floor_converged" \
  || no "N: AC2 sub-floor control ⇒ $(printf '%s' "$OUT" | jq -c '{do, what, decision, message, termination_reason}' 2>/dev/null)"
# AC6 — ignore_checks honoured: the wait is handed the names, the ignored red check neither blocks nor is waited on,
# and the block reports it (checks_ignored); an ESCALATED comment carries one `ignored: <name>` line
n_case "$N_E2E_RED" '{"ignore_checks": ["e2e"]}'
drv "$DRIVER" --start drain; drv "$DRIVER" --result-file "$FIX/converged-ready/report-1.json"
if [ "$(printf '%s' "$OUT" | jq -r '.decision')" = READY ] && grep -qx '  checks_ignored: \[e2e\]' < <(b_block) \
   && grep -qx '  checks_waited: \[ci, claude-review\]' < <(b_block) \
   && grep -q "^wait $PR --sha $SHA_A .*--all-checks --ignore-checks \[\"e2e\"\] --running-bound 3600 --call-max 540$" "$C/calls.log"; then
  ok "N: AC6 ignore_checks [e2e] ⇒ the red e2e is not judged, READY converged, checks_ignored: [e2e]"
else no "N: AC6 ignored ⇒ $(nr_what) $(b_block | grep 'checks_')"; fi
n_case "$N_E2E_RED" '{"ignore_checks": ["e2e"]}'
drv "$DRIVER" --start drain; drv "$DRIVER" --result "$N_HUMAN"
[ "$(printf '%s' "$OUT" | jq -r '.message')" = findings ] && grep -qx 'ignored: e2e' "$C/comments.log" \
  && ok "N: AC6 an ESCALATED run's PR comment carries ignored: e2e (never silently dropped)" \
  || no "N: AC6 comment ⇒ $(nr_what) comment: $(tr '\n' '|' < "$C/comments.log")"
# a required check is never ignored: ignore_checks naming the red required ci still fails the round
n_case "$N_E2E_OK" '{"ignore_checks": ["ci"]}'; gh_row 'pr view * --json statusCheckRollup*' 0 "$(jq -c '.statusCheckRollup[0].conclusion = "FAILURE"' "$FIX/_common/core-green.json")"
drv "$DRIVER" --start drain; drv "$DRIVER" --result-file "$FIX/converged-ready/report-1.json"
[ "$(printf '%s' "$OUT" | jq -c '.required_failing')" = '["ci"]' ] && [ "$(n_side checks_ignored)" = '[]' ] \
  && ok "N: AC8 ignore_checks naming the REQUIRED ci never narrows the required set: ci still fails the round" \
  || no "N: AC8 required ignored ⇒ $(nr_what) ignored $(n_side checks_ignored)"
# AC7 — a malformed ignore_checks ignores nothing (fail toward judging): the wait gets [], the red e2e still fails the
# round, the advisory line is on stderr and in the ESCALATED comment, and no checks_ignored is reported
for n_bad in '"e2e"' '[""]' '[1]' 'null'; do
  n_case "$N_E2E_RED" "{\"ignore_checks\": $n_bad}"
  drv "$DRIVER" --start drain; n_err="$ERR"; drv "$DRIVER" --result "$N_HUMAN"
  if [ "$(printf '%s' "$OUT" | jq -r '.message')" = findings ] && grep -q '^review-heal-next-step: ignore_checks_malformed — ' <<<"$n_err" \
     && grep -q '^ignore_checks_malformed — .supervisor/config.json ignore_checks must be an array' "$C/comments.log" \
     && grep -q "^wait .*--all-checks --ignore-checks \[\] --running-bound 3600 --call-max 540$" "$C/calls.log" \
     && [ "$(n_side required_failing | jq -c 'map(.name)')" = '["e2e"]' ] && ! grep -q checks_ignored < <(b_block); then
    ok "N: AC7 ignore_checks $n_bad ⇒ nothing ignored (e2e still failing), the advisory on stderr and in the comment"
  else no "N: AC7 malformed $n_bad ⇒ $(nr_what) err '${n_err:0:120}' failing $(n_side required_failing)"; fi
done
# a required AND a non-required check both probed untrusted_infra ⇒ ci_untrusted as before (non_required_check_failed
# only when EVERY untrusted blocker is non-required)
setup_case "$FIX/converged-ready"
gh_row 'pr view * --json statusCheckRollup*' 0 "$(jq -c --argjson e "$N_E2E_RED" '.statusCheckRollup += [$e]' "$FIX/_common/core-ci-red.json")"
printf '%s\n' '{"check":"ci","verdict":"untrusted_infra","reason":"zero_steps","run_id":"1001"}' \
  '{"check":"e2e","verdict":"untrusted_infra","reason":"startup_failure","run_id":"3003"}' > "$C/seq/probe.lines"
drv "$DRIVER" --start drain; drv "$DRIVER" --result-file "$FIX/converged-ready/report-1.json"
[ "$(printf '%s' "$OUT" | jq -r '.message')" = ci_untrusted ] && grep -qx '  termination_reason: ci_untrusted' < <(b_block) \
  && ok "N: a required + a non-required untrusted blocker ⇒ ci_untrusted (unchanged), not non_required_check_failed" \
  || no "N: mixed untrusted ⇒ $(nr_what)"
# the library missing beside the driver ⇒ the whole-rollup judgement is unreadable ⇒ ESCALATED channel_unknown (fail CLOSED)
N_NOLIB="$WORK/nolib"; rm -rf "$N_NOLIB"; mkdir -p "$N_NOLIB" && cp -R "$HERE/." "$N_NOLIB/" && rm -f "$N_NOLIB/checks-rollup.sh"
setup_case "$FIX/converged-ready"; drv "$N_NOLIB/review-heal-next-step.sh" --start drain
[ "$(printf '%s' "$OUT" | jq -r '.message')" = channel_unknown ] && grep -q 'checks-rollup.sh' "$C/comments.log" \
  && ok "N: checks-rollup.sh missing ⇒ ESCALATED channel_unknown, never READY" || no "N: no library ⇒ $(nr_what)"
rm -rf "$N_NOLIB"
# AC3 — the named-required-ready golden with NO ignore entry: the red deployment status blocks READY (the golden itself,
# with ignore_checks, stays READY converged and prints checks_ignored)
setup_case "$FIX/named-required-ready"; nr_cfg '{"auto_review": true, "required_checks": ["Unit Tests"]}'
drv "$DRIVER" --start drain; drv "$DRIVER" --result-file "$FIX/named-required-ready/report-1.json"
[ "$(printf '%s' "$OUT" | jq -r '.decision // "none"')" != READY ] && [ "$(printf '%s' "$OUT" | jq -c '.required_failing')" = '["Vercel – widgets"]' ] \
  && grep -q 'checks_ignored: \["Vercel – widgets"\]' "$FIX/named-required-ready/expected.result.md" \
  && ok "N: AC3 named-required-ready with no ignore entry ⇒ not READY (the red Vercel – widgets goes to the fix round)" \
  || no "N: AC3 named control ⇒ $(nr_what)"
