if [ "${BASH_SOURCE[0]}" = "$0" ]; then exec "${BASH:-bash}" "$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)/test-automate-next-step.sh" --part 02-branches; fi
echo "-- B. branches the golden segments do not reach"
# B1 — the --auto-merge MERGE chain in one run: gate-eval → drafts + pending record → SYNC → leftover ask → CHECK OFF → next PICK
inline_run gate-eval-merge "$(printf '%s\n' "call: --result '{\"drain_result\":\"READY\",\"termination_reason\":\"converged\",\"ready_sha\":\"eb0e123e1584184cca438b53ed5145da79825acc\"}'" \
  "expect: ask" "call: --result '{\"answers\":[\"Keep and continue\"]}'" "expect: done")"
if [ -z "$DRIVE_ERR" ] && in_order "$CASE_RF" "gate-eval: MERGE" "— kept automatically (summary below the tracking threshold, no question)" "- dismissed-drafts: 1 per-finding + 1 summary" \
     "closeout leftover kept: $CASE_RUN guard skipped — gh unavailable" "checked off .supervisor/requirements/automate-followups/39a-sweep-and-janitor.md — merged" \
   && grep -qxF -- '- pending_decisions: 1 | fix_now_reentered: false' "$CASE_RF" \
   && grep -qxF -- '- [x] .supervisor/requirements/automate-followups/39a-sweep-and-janitor.md' "$CASE_RF" \
   && printf '%s' "$LAST_OUT" | jq -e '.status == "running" and .remaining == 1' >/dev/null; then
  ok "B1: MERGE ⇒ drafts (the summary kept automatically, before the count line) + pending_decisions recorded ⇒ SYNC leftover kept ⇒ checked off ⇒ {do: done, status: running}"
else no "B1: MERGE chain wrong: $DRIVE_ERR"; tail -n 8 "$CASE_RF" | sed 's/^/    /'; fi
# B2 — AUT-WAIVE answered Keep parked ⇒ the escalated park (validation_unrun, the step as --check)
inline_run gate-validation-waive "$(printf '%s\n' "call: --result '{\"drain_result\":\"READY\",\"termination_reason\":\"converged\",\"ready_sha\":\"8f8a52d\"}'" \
  "expect: ask" "call: --result '{\"answers\":[\"Keep parked\"]}'" "expect: park")"
if [ -z "$DRIVE_ERR" ] && printf '%s' "$LAST_OUT" | jq -e '.escalation_cause == "validation_unrun"' >/dev/null \
   && grep -qF -- '- escalation_cause: validation_unrun | check: V3 Running system | run_id: null | attempt: null | sha: 8f8a52d' "$CASE_RF" \
   && grep -qF -- 'validation-gate: unrun — V3 Running system' "$CASE_RF" && ! grep -q 'validation waived' "$CASE_RF"; then
  ok "B2: AUT-WAIVE Keep parked ⇒ escalated park, escalation_cause validation_unrun, no waiver written"
else no "B2: Keep parked wrong: $DRIVE_ERR"; grep -E 'escalation_cause|validation' "$CASE_RF" | sed 's/^/    /'; fi
# B2' — AUT-WAIVE answered Waive with words validation-gate --waive refuses ⇒ the same escalated park, the
# refusal named on stderr, no waiver written and no write-only sidecar key left behind
inline_run gate-validation-waive "$(printf '%s\n' "call: --result '{\"drain_result\":\"READY\",\"termination_reason\":\"converged\",\"ready_sha\":\"8f8a52d\"}'" \
  "expect: ask" "call: --result '{\"answers\":[\"Waive this step\"],\"note\":\"ran it by hand | looked fine\"}'" "expect: park")"
if [ -z "$DRIVE_ERR" ] && printf '%s' "$LAST_OUT" | jq -e '.escalation_cause == "validation_unrun"' >/dev/null \
   && grep -q 'validation-gate --waive refused (treated as Keep parked)' "$CASE_DIR"/call*.err && ! grep -q 'validation waived' "$CASE_RF" \
   && ! grep -rq 'waive_refusal' "$CASE_ROOT/.supervisor"; then
  ok "B2': a refused waiver ⇒ escalated park validation_unrun, the refusal on stderr, no waiver line, no write-only sidecar key"
else no "B2': refused waiver wrong: $DRIVE_ERR $(grep -rl waive_refusal "$CASE_ROOT/.supervisor" 2>/dev/null | head -n 1)"; fi
# B2'' — the superseded drain's close-out reads the NEXT_STEP_CLOSEOUT_OUT seam (a partial removal ⇒ leftover)
inline_run drain-superseded-by-merge "$(printf '%s\n' "file: \"\$ROOT/closeout.out\" 'closeout: removed — worktree /tmp/wt; kept branch feature/x'" \
  "env: NEXT_STEP_FROM=drain-result NEXT_STEP_CLOSEOUT_OUT=\$ROOT/closeout.out" \
  "call: --session-id bec3aeba-75d5-447b-9d54-88f8a6d4593c --non-interactive --result '{\"no_terminal_block\":true}'" "expect: park")"
if [ -z "$DRIVE_ERR" ] && grep -qF 'closeout leftover: ' "$CASE_RF" && grep -qF 'kept branch feature/x' "$CASE_RF" && grep -qx -- '- pause_reason: closeout_leftover' "$CASE_RF"; then
  ok "B2'': the superseded drain's close-out reads the closeout seam (its partial removal is a leftover)"
else no "B2'': superseded closeout seam not read: $DRIVE_ERR"; grep -E 'closeout|leftover' "$CASE_RF" | tail -n 3 | sed 's/^/    /'; fi
# B3 — a --result that answers nothing valid exits 2 and writes nothing; the ask stays pending
inline_run park-first-ready-park "$(printf '%s\n' "call: --result '{\"drain_result\":\"READY\",\"termination_reason\":\"converged\",\"ready_sha\":\"028cbed6b8e3588f93731d6b862f0bc334de1d96\"}'" "expect: ask")"
ask1="$LAST_OUT"; s0="$(snapshot)"; : > "$CASE_DIR/seams.none"
in_case "$DRIVER" "$CASE_DIR/seams.none" bash "$DRIVER" "$CASE_RF" --result '{"answers":["Merge it now"]}' > "$CASE_DIR/b3.out" 2> "$CASE_DIR/b3.err"; b3rc=$?
in_case "$DRIVER" "$CASE_DIR/seams.none" bash "$DRIVER" "$CASE_RF" --result 'not json' > /dev/null 2>&1; b3rc2=$?
s1="$(snapshot)"; again="$(in_case "$DRIVER" "$CASE_DIR/seams.none" bash "$DRIVER" "$CASE_RF" 2>/dev/null)"
if [ -z "$DRIVE_ERR" ] && [ "$b3rc" = 2 ] && [ "$b3rc2" = 2 ] && [ ! -s "$CASE_DIR/b3.out" ] && [ "$s0" = "$s1" ] && [ "$again" = "$ask1" ]; then
  ok "B3: a label that is not an option / a non-JSON --result ⇒ exit 2, nothing written, the ask re-prints"
else no "B3: invalid answer: rc $b3rc/$b3rc2, unchanged=$([ "$s0" = "$s1" ] && echo yes || echo no), $DRIVE_ERR $(head -n 2 "$CASE_DIR/b3.err" | tr '\n' ' ')"; fi
# B4 — a refused writer is surfaced (no instruction, non-zero exit), and the next call retries the step
new_scratch "$FIX/gate-validation-gate-unrun-escalated"
cp "$CASE_RF" "$CASE_DIR/rf.keep"; sed '1d' "$CASE_DIR/rf.keep" > "$CASE_RF"   # no `# Automate Run:` title ⇒ progress-append refuses
: > "$CASE_DIR/seams.none"
in_case "$DRIVER" "$CASE_DIR/seams.none" bash "$DRIVER" "$CASE_RF" --non-interactive \
  --result '{"drain_result":"READY","termination_reason":"converged","ready_sha":"06ce6f59617b3b515a1950dbeb8b13630b54525c"}' > "$CASE_DIR/b4.out" 2> "$CASE_DIR/b4.err"; b4rc=$?
cp "$CASE_DIR/rf.keep" "$CASE_RF"
retry="$(in_case "$DRIVER" "$CASE_DIR/seams.none" bash "$DRIVER" "$CASE_RF" --non-interactive 2>/dev/null)"
norm "$CASE_RF" > "$CASE_DIR/a.md"; norm "$FIX/gate-validation-gate-unrun-escalated/expected.md" > "$CASE_DIR/x.md"
if [ "$b4rc" -ne 0 ] && [ "$b4rc" -ne 2 ] && [ ! -s "$CASE_DIR/b4.out" ] && grep -q 'progress-append exited' "$CASE_DIR/b4.err" \
   && printf '%s' "$retry" | jq -e '.do == "park"' >/dev/null 2>&1 && cmp -s "$CASE_DIR/a.md" "$CASE_DIR/x.md"; then
  ok "B4: a refused progress-append ⇒ exit $b4rc, no instruction, stderr names it; the retry finishes the case byte-identically"
else no "B4: writer failure: rc $b4rc, out '$(cat "$CASE_DIR/b4.out")', retry '$retry'"; diff "$CASE_DIR/x.md" "$CASE_DIR/a.md" | sed 's/^/    /' | head -n 12; fi
# B5 — fix-now before the park (a lane: decide-then-park) ⇒ spawn ⇒ the re-drain report ⇒ re-park, fix-now never
# offered again: no fix-now is left, so nothing is asked after the re-drain. The re-dismissed draft is rewritten
# `undecided (fix-now unconfirmed)`; its `--auto` is refused (the ledger holds fix-now-unconfirmed), so it stays
# undecided (pending_decisions: 1) for the next PICK's AUT-PENDING fallback
inline_run dismissed-findings-decision-step "$(printf '%s\n' "call: --result '{\"drain_result\":\"READY\",\"termination_reason\":\"converged\",\"ready_sha\":\"0000000\"}'" \
  "expect: ask" "call: --result '{\"answers\":[\"Fix all listed on this PR\"]}'" "expect: spawn")"
spawn="$LAST_OUT"; b5err1="$DRIVE_ERR"
printf '%s\n' "call: --result '{\"drain_result\":\"READY\",\"termination_reason\":\"converged\",\"ready_sha\":\"1111111\"}'" "expect: park" > "$CASE_DIR/b5b.results"
: > "$WORK/asks.b5"; ASKS_SAVE="$ASKS"; ASKS="$WORK/asks.b5"
drive "$FIX/dismissed-findings-decision-step" "$DRIVER" "$CASE_DIR/b5b.results"; ASKS="$ASKS_SAVE"
if [ -z "$b5err1$DRIVE_ERR" ] && printf '%s' "$spawn" | jq -e '.what == "fix-now re-drain" and (.findings | length) == 1' >/dev/null \
   && grep -qF -- 'owner decisions (dismissed): 1 fix-now, 0 follow-up, 0 drop' "$CASE_RF" \
   && grep -qxF -- '- pending_decisions: 1 | fix_now_reentered: true' "$CASE_RF" \
   && grep -qxF -- '- **Decision:** undecided (fix-now unconfirmed)' "$CASE_ROOT"/.supervisor/requirements/proposed/*--dismissed-7de02129.md \
   && [ ! -s "$WORK/asks.b5" ]; then
  ok "B5: Fix all listed ⇒ {do: spawn} ⇒ re-drain report ⇒ nothing asked (no fix-now left; the fix-now-unconfirmed draft stays undecided) ⇒ re-park with fix_now_reentered: true"
else no "B5: fix-now re-pass wrong: $b5err1 $DRIVE_ERR asks: $(cut -f2- "$WORK/asks.b5" | head -c 200)"; tail -n 6 "$CASE_RF" | sed 's/^/    /'; fi
# B5b — a malformed re-drain report answering the spawn ⇒ exit 2, nothing written, the spawn re-prints
inline_run dismissed-findings-decision-step "$(printf '%s\n' "call: --result '{\"drain_result\":\"READY\",\"termination_reason\":\"converged\",\"ready_sha\":\"0000000\"}'" \
  "expect: ask" "call: --result '{\"answers\":[\"Fix all listed on this PR\"]}'" "expect: spawn")"
spawn="$LAST_OUT"; s0="$(snapshot)"; : > "$CASE_DIR/seams.none"
b5o="$(in_case "$DRIVER" "$CASE_DIR/seams.none" bash "$DRIVER" "$CASE_RF" --result '{"drain_result":"died"}' 2>/dev/null)"; b5rc=$?
again="$(in_case "$DRIVER" "$CASE_DIR/seams.none" bash "$DRIVER" "$CASE_RF" 2>/dev/null)"
if [ -z "$DRIVE_ERR" ] && [ "$b5rc" = 2 ] && [ -z "$b5o" ] && [ "$s0" = "$(snapshot)" ] && [ -n "$spawn" ] && [ "$again" = "$spawn" ]; then
  ok "B5b: a re-drain report with drain_result 'died' ⇒ exit 2, nothing written, the spawn re-prints"
else no "B5b: malformed re-drain report: rc $b5rc, out '$b5o', $DRIVE_ERR"; fi
# B6 — a malformed drain report (drain_result not READY|ESCALATED, a non-count items_processed, an unknown
# escalation_cause, a non-hex sha, a multi-line progress_note) ⇒ exit 2, nothing printed, nothing written
LEG_MSG=""
if leg_badreport "$DRIVER"; then ok "B6: $(grep -c . <<<"$BAD_REPORTS") malformed drain reports ⇒ exit 2, nothing printed, .supervisor/ byte-unchanged"
else no "B6: $LEG_MSG"; fi
# B7 — a different drain report after the terminal park (status no longer running) ⇒ exit 2, nothing written
LEG_MSG=""
if leg_reentry "$DRIVER"; then ok "B7: a different drain report after the escalated park ⇒ exit 2, nothing written, the park re-prints"
else no "B7: $LEG_MSG"; fi
# B8 — park-first order on the driver itself: watcher armed < run lock released < park-ask-gate
LEG_MSG=""
RECD="$WORK/rec-real"; mkdir -p "$RECD"
_ln=(); for e in "$HERE"/*; do [ "$e" = "$DRIVER" ] || _ln+=("$e"); done; [ "${#_ln[@]}" -eq 0 ] || ln -s "${_ln[@]}" "$RECD/"
cp "$DRIVER" "$RECD/automate-next-step.sh"; rec_helpers "$RECD/automate-next-step.sh"
if leg_order "$RECD/automate-next-step.sh"; then ok "B8: park-first READY park — watcher armed, then lock released, then park-ask-gate"
else no "B8: $LEG_MSG"; fi
# B9 — the sidecar's pending state is bound to ## Current's item + PR
LEG_MSG=""
if leg_binding "$DRIVER"; then ok "B9: A's pending ask never answers for B (exit 2, nothing written); B's report starts B's own tail at gate"
else no "B9: $LEG_MSG"; fi
# B10 — a count `[` cannot compare (20 digits, held in the sidecar) at terminate ⇒ the limit_reached park, never running
LEG_MSG=""
if leg_bigcount "$DRIVER"; then ok "B10: a 20-digit items_processed at terminate ⇒ limit_reached park (fail CLOSED)"
else no "B10: $LEG_MSG"; fi
# B11 — --non-interactive given on the first call only: the no-result retry of the failed step stays non-interactive
LEG_MSG=""
if leg_nonint_persist "$DRIVER"; then ok "B11: --non-interactive persists for the tail — the flagless retry parks (validation_unrun), never asks"
else no "B11: $LEG_MSG"; fi
# B12/B13 — dismissed-pending's documented `unknown` (another item's draft with no Decision line) is recorded,
# never a refusal: the escalated park completes, and the MERGE path goes on to SYNC
LEG_MSG=""
if leg_unknown_park "$DRIVER"; then ok "B12: a malformed draft (unknown) at an escalated park ⇒ pending_decisions: unknown, park line, watcher, notify, lock released"
else no "B12: $LEG_MSG"; fi
LEG_MSG=""
if leg_unknown_merge "$DRIVER"; then ok "B13: a malformed draft (unknown) after a MERGE ⇒ pending_decisions: unknown, SYNC reached"
else no "B13: $LEG_MSG"; fi
# B14 — a replayed drain report never stands in for a new one: the first report after a spawn re-prints the
# spawn (a new re-drain report proceeds); item A's report while B runs, or a foreign `pr`, ⇒ exit 2
LEG_MSG=""
if leg_spawn_replay "$DRIVER"; then ok "B14a: the first drain report re-sent after a spawn ⇒ the spawn re-prints, nothing written; a new re-drain report proceeds"
else no "B14a: $LEG_MSG"; fi
LEG_MSG=""
if leg_cross_replay "$DRIVER"; then ok "B14b: A's drain report while B runs / a foreign pr ⇒ exit 2, nothing written; B's own report (pr bound) starts B's tail"
else no "B14b: $LEG_MSG"; fi
# B15 — the done exit's registry line: ONE, directly before the sweep line; a silent summary ⇒ the skipped form
LEG_MSG=""
if leg_registry_line "$DRIVER"; then ok "B15: done exit ⇒ ONE '<ts> process registry: <summary>' line directly before the sweep line; a silent proc-registry.sh summary ⇒ 'proc-registry: summary — skipped: no output'"
else no "B15: $LEG_MSG"; fi
# B15b — the done exit's settle push: ONE `trail-pr --settle`, after the sweep line, its line on stderr only
LEG_MSG=""
if leg_settle_line "$DRIVER"; then ok "B15b: done exit ⇒ ONE 'trail-pr <runfile> --settle' after the sweep line; its line on stderr ('next-step: trail-pr: settled …'), never in the run file"
else no "B15b: $LEG_MSG"; fi
# B15b MUTATION CONTROL: a driver copy with the settle call deleted must turn the leg red
B15B_MUT="$WORK/b15b-mutant.sh"
grep -vF 'trail-pr "$RF" --settle' "$DRIVER" > "$B15B_MUT"
if cmp -s "$DRIVER" "$B15B_MUT"; then no "B15b mutation control: the settle call line was not found — inconclusive"
else
  LEG_MSG=""
  if ! leg_settle_line "$B15B_MUT"; then ok "B15b mutation control: the settle call deleted ⇒ the leg fails ($LEG_MSG)"
  else no "B15b mutation control: the leg passed with the settle call deleted"; fi
fi
# B16 — the GATE READY park re-reads statusCheckRollup at the head (ready-means-every-check-green): a check
# that turned red (or is still running) after a READY drain refuses the READY park ⇒ the escalated park with
# the EXISTING cause (check_red / check_pending), escalation_check = the first named check, the named reason on
# the park line. Sequential awaiting_merge, a lane's ready_for_release, and --auto-merge before gate-eval (whose
# conditions 1–4 can PARK before condition 5 judges any check); an unreadable read refuses too (fail CLOSED).
B16_PR="https://github.com/vikashruhilgit/loomwright/pull/555"
B16_SHA="028cbed6b8e3588f93731d6b862f0bc334de1d96"
B16_ROW="pr view $B16_PR --json headRefOid,statusCheckRollup"
B16_RED="{\"headRefOid\":\"$B16_SHA\",\"statusCheckRollup\":[{\"name\":\"ci\",\"status\":\"COMPLETED\",\"conclusion\":\"SUCCESS\"},{\"name\":\"e2e\",\"status\":\"COMPLETED\",\"conclusion\":\"FAILURE\"}]}"
B16_PEND="{\"headRefOid\":\"$B16_SHA\",\"statusCheckRollup\":[{\"name\":\"ci\",\"status\":\"COMPLETED\",\"conclusion\":\"SUCCESS\"},{\"name\":\"slow-e2e\",\"status\":\"IN_PROGRESS\",\"conclusion\":null}]}"
b16_results() { # <gh rc> <gh out> [directive…] — the head row, the extra directives, one non-interactive READY report
  local rc="$1" out="$2"; shift 2
  printf '%s\n' "gh: $rc$TAB$B16_ROW$TAB$out" "$@" \
    "call: --non-interactive --result '{\"drain_result\":\"READY\",\"termination_reason\":\"converged\",\"ready_sha\":\"$B16_SHA\"}'" "expect: park"
}
b16_refused() { # <cause> <check> <reason> — the run file holds the refusal, and no READY park line
  grep -qF -- "- escalation_cause: $1 | check: $2 |" "$CASE_RF" \
    && grep -qF -- " parked escalated $B16_PR — $1 — $3" "$CASE_RF" \
    && ! grep -qE ' parked (awaiting_merge|ready_for_release) ' "$CASE_RF"
}
inline_run park-first-ready-park "$(b16_results 0 "$B16_RED")"
if [ -z "$DRIVE_ERR" ] && b16_refused check_red e2e "check_red_after_ready e2e"; then
  ok "B16a: sequential READY ⇒ the head re-read sees non-required e2e FAILURE ⇒ escalated park (check_red, check e2e), 'check_red_after_ready e2e' on the park line, no awaiting_merge park"
else no "B16a: sequential red head not refused: $DRIVE_ERR"; grep -E 'escalation_cause|parked' "$CASE_RF" | sed 's/^/    /'; fi
inline_run park-first-ready-park "$(b16_results 0 "$B16_PEND" "file: \"\$ROOT/.supervisor/lane.json\" '{}'")"
if [ -z "$DRIVE_ERR" ] && b16_refused check_pending slow-e2e "check_pending_after_ready slow-e2e"; then
  ok "B16b: a lane's READY (ready_for_release) ⇒ the head re-read sees slow-e2e IN_PROGRESS ⇒ escalated park (check_pending), 'check_pending_after_ready slow-e2e', no ready_for_release park"
else no "B16b: lane pending head not refused: $DRIVE_ERR"; grep -E 'escalation_cause|parked' "$CASE_RF" | sed 's/^/    /'; fi
inline_run gate-eval-unprotected-branch-park "$(b16_results 0 "$B16_RED")"
if [ -z "$DRIVE_ERR" ] && b16_refused check_red e2e "check_red_after_ready e2e" && ! grep -q 'gate-eval' "$CASE_RF"; then
  ok "B16c: --auto-merge READY whose gate-eval would PARK unprotected_branch (before condition 5) + red e2e ⇒ refused at the head re-read, gate-eval never reached"
else no "B16c: --auto-merge red head not refused before gate-eval: $DRIVE_ERR"; grep -E 'escalation_cause|parked|gate-eval' "$CASE_RF" | sed 's/^/    /'; fi
inline_run gate-eval-unprotected-branch-park "$(printf '%s\n' "call: --non-interactive --result '{\"drain_result\":\"READY\",\"termination_reason\":\"converged\",\"ready_sha\":\"$B16_SHA\"}'" "expect: park")"
if [ -z "$DRIVE_ERR" ] && grep -qF " parked awaiting_merge $B16_PR — gate-eval PARK: unprotected_branch" "$CASE_RF"; then
  ok "B16c control: the same --auto-merge case with a green head ⇒ gate-eval runs and parks unprotected_branch (the refusal above is the red head's)"
else no "B16c control: green head did not reach gate-eval: $DRIVE_ERR"; grep -E 'parked|gate-eval' "$CASE_RF" | sed 's/^/    /'; fi
inline_run park-first-ready-park "$(b16_results 1 "")"
if [ -z "$DRIVE_ERR" ] && grep -qF -- "- escalation_cause: other" "$CASE_RF" \
   && grep -qF -- " parked escalated $B16_PR — other — head_checks_unreadable (gh pr view failed)" "$CASE_RF" \
   && ! grep -qE ' parked (awaiting_merge|ready_for_release) ' "$CASE_RF"; then
  ok "B16d: an unreadable head rollup (gh pr view fails) ⇒ the READY park refused (escalated, other, 'head_checks_unreadable') — fail CLOSED"
else no "B16d: unreadable head did not refuse the READY park: $DRIVE_ERR"; grep -E 'escalation_cause|parked' "$CASE_RF" | sed 's/^/    /'; fi
# the head re-read's required-set discovery (checks-rollup.sh: the PR's base, then classic protection ∪ rulesets),
# read only when an exception skipped a check: <required contexts JSON>
b16_req_rows() {
  printf '%s\n' "gh: 0${TAB}pr view * --json baseRefName,url${TAB}{\"baseRefName\":\"main\",\"url\":\"$B16_PR\"}" \
    "gh: 0${TAB}api --method GET repos/*/branches/main/protection/required_status_checks${TAB}{\"contexts\":$1}" \
    "gh: 0${TAB}api --method GET repos/*/rules/branches/main*${TAB}[]"
}
B16_IG="file: \"\$ROOT/.supervisor/config.json\" '{\"ignore_checks\":[\"e2e\"]}'"
inline_run park-first-ready-park "$(b16_results 0 "$B16_RED" "$B16_IG" "$(b16_req_rows '["ci"]')")"
if [ -z "$DRIVE_ERR" ] && grep -qE " parked awaiting_merge $B16_PR — .*; ignored: e2e\$" "$CASE_RF" && ! grep -q 'escalation_cause' "$CASE_RF"; then
  ok "B16e: ignore_checks [e2e] (protection requires only ci) ⇒ the red e2e is skipped, the READY park stands and its park line says 'ignored: e2e'"
else no "B16e: ignored check not honoured / not on the park line: $DRIVE_ERR"; grep -E 'parked|escalation' "$CASE_RF" | sed 's/^/    /'; fi
# B16f — an exception never drops a REQUIRED check at the head re-read (as at the drain, the wait and condition 5):
# protection requires e2e, ignore_checks names it, e2e is red ⇒ the READY park is refused, no 'ignored: e2e'
b16_check_f() {
  [ -z "$DRIVE_ERR" ] && b16_refused check_red e2e "check_red_after_ready e2e" && ! grep -q 'ignored: e2e' "$CASE_RF"
}
B16F_RES="$(b16_results 0 "$B16_RED" "$B16_IG" "$(b16_req_rows '["ci","e2e"]')")"
inline_run park-first-ready-park "$B16F_RES"
if b16_check_f; then
  ok "B16f: protection-required e2e named in ignore_checks + red ⇒ the READY park refused (check_red e2e), never 'ignored: e2e'"
else no "B16f: a required check was ignored at the head re-read: $DRIVE_ERR"; grep -E 'escalation_cause|parked' "$CASE_RF" | sed 's/^/    /'; fi
# B16g — the required set unreadable (the protection read fails) ⇒ nothing ignored: refused, fail CLOSED, the
# ignore_checks_unapplied advisory on the park line
inline_run park-first-ready-park "$(b16_results 0 "$B16_RED" "$B16_IG" "gh: 0${TAB}pr view * --json baseRefName,url${TAB}{\"baseRefName\":\"main\",\"url\":\"$B16_PR\"}")"
if [ -z "$DRIVE_ERR" ] && b16_refused check_red e2e "check_red_after_ready e2e" && grep -q '; ignore_checks_unapplied — ' "$CASE_RF" \
   && ! grep -q 'ignored: e2e' "$CASE_RF"; then
  ok "B16g: required set unreadable ⇒ ignore_checks not applied, the READY park refused (check_red e2e) with the ignore_checks_unapplied advisory — fail CLOSED"
else no "B16g: an unreadable required set still honoured ignore_checks: $DRIVE_ERR"; grep -E 'escalation_cause|parked' "$CASE_RF" | sed 's/^/    /'; fi
# B16 MUTATION CONTROLS: a driver copy (beside symlinked siblings) with the head re-read call deleted, and one
# whose unreadable arm passes through, must turn B16a / B16d red
B16M="$WORK/b16-mut"; mkdir -p "$B16M"
_ln=(); for e in "$HERE"/*; do [ "$e" = "$DRIVER" ] || _ln+=("$e"); done; [ "${#_ln[@]}" -eq 0 ] || ln -s "${_ln[@]}" "$B16M/"
b16_mutant() { # <sed program> <case> <results> <check fn> <label>
  sed "$1" "$DRIVER" > "$B16M/automate-next-step.sh"
  if cmp -s "$DRIVER" "$B16M/automate-next-step.sh"; then no "B16 mutation control ($5): the mutation did not apply — inconclusive"; return; fi
  new_scratch "$FIX/$2" || { no "B16 mutation control ($5): scratch not built"; return; }
  printf '%s\n' "$3" > "$CASE_DIR/mut.results"; drive "$FIX/$2" "$B16M/automate-next-step.sh" "$CASE_DIR/mut.results"
  if ! "$4"; then ok "B16 mutation control ($5): the leg fails on the mutant"; else no "B16 mutation control ($5): the leg passed on the mutant"; fi
}
b16_check_a() { [ -z "$DRIVE_ERR" ] && b16_refused check_red e2e "check_red_after_ready e2e"; }
b16_check_d() { [ -z "$DRIVE_ERR" ] && grep -qF -- " — head_checks_unreadable (gh pr view failed)" "$CASE_RF" && ! grep -qE ' parked (awaiting_merge|ready_for_release) ' "$CASE_RF"; }
b16_mutant '/^  ns_head_checks || return 0$/d' park-first-ready-park "$(b16_results 0 "$B16_RED")" b16_check_a "head re-read call deleted"
b16_mutant 's/^    \*) why="\$(printf/    *) return 0; why="$(printf/' park-first-ready-park "$(b16_results 1 "")" b16_check_d "unreadable arm passes through"
# B16f's control: a checks-rollup.sh copy beside the mutant driver whose head re-read drops the never-ignore set
# (the pre-fix CLI) must turn B16f red
cp "$DRIVER" "$B16M/automate-next-step.sh"; rm -f "$B16M/checks-rollup.sh"
sed 's/cr_j="\$(checks_rollup_judge "\$cr_jq" "\$cr_roll" "\$cr_ig" "\$cr_keep")"; cr_rc=\$?$/cr_j="$(checks_rollup_judge "$cr_jq" "$cr_roll" "$cr_ig")"; cr_rc=$?/' \
  "$HERE/checks-rollup.sh" > "$B16M/checks-rollup.sh"
if cmp -s "$HERE/checks-rollup.sh" "$B16M/checks-rollup.sh"; then no "B16 mutation control (never-ignore dropped): the mutation did not apply — inconclusive"
else
  new_scratch "$FIX/park-first-ready-park" || no "B16 mutation control (never-ignore dropped): scratch not built"
  printf '%s\n' "$B16F_RES" > "$CASE_DIR/mut.results"; drive "$FIX/park-first-ready-park" "$B16M/automate-next-step.sh" "$CASE_DIR/mut.results"
  if ! b16_check_f; then ok "B16 mutation control (never-ignore dropped): B16f fails on the mutant"; else no "B16 mutation control: B16f passed with the never-ignore set dropped"; fi
fi
rm -rf "$B16M"
# B17 — RECONCILE's validation re-check is a READY park too: once the owner's evidence commit makes
# validation-gate read ok, a red non-required check at the (moved) head refuses the awaiting_merge park — the item
# stays escalated, re-pointed at check_red / e2e, the refusal on its park line; no awaiting_merge write
B17_PR="https://github.com/vikashruhilgit/loomwright/pull/548"
B17_RES="$(printf '%s\n' \
  "gh: 0${TAB}pr view $B17_PR --json headRefOid,statusCheckRollup${TAB}{\"headRefOid\":\"06ce6f59617b3b515a1950dbeb8b13630b54525c\",\"statusCheckRollup\":[{\"name\":\"ci\",\"status\":\"COMPLETED\",\"conclusion\":\"SUCCESS\"},{\"name\":\"e2e\",\"status\":\"COMPLETED\",\"conclusion\":\"FAILURE\"}]}" \
  "gh: 0${TAB}pr view $B17_PR --json state,mergedAt${TAB}{\"state\":\"OPEN\",\"mergedAt\":null}" \
  "gh: 0${TAB}pr view $B17_PR --json state${TAB}{\"state\":\"OPEN\"}" \
  "env: NEXT_STEP_FROM=reconcile" "call: --session-id auto-2026-10-15-040641" "expect: park")"
b17_check() {
  [ -z "$DRIVE_ERR" ] && grep -qF -- "- validation-gate: ok — " "$CASE_RF" \
    && grep -qF -- "- escalation_cause: check_red | check: e2e |" "$CASE_RF" \
    && grep -qF -- " parked escalated $B17_PR — check_red — check_red_after_ready e2e" "$CASE_RF" \
    && grep -qE '^- item: .* \| status: escalated \|' "$CASE_RF" && ! grep -q 'status: awaiting_merge' "$CASE_RF"
}
inline_run gate-validation-recheck-at-reconcile "$B17_RES"
if b17_check; then
  ok "B17: RECONCILE validation re-check ok + red non-required e2e at the head ⇒ no awaiting_merge write; escalated check_red (check e2e), 'check_red_after_ready e2e' on the park line"
else no "B17: the reconcile READY park skipped the head re-read: $DRIVE_ERR"; grep -E 'status:|escalation_cause|parked|validation-gate' "$CASE_RF" | sed 's/^/    /'; fi
B17M="$WORK/b17-mut"; mkdir -p "$B17M"
_ln=(); for e in "$HERE"/*; do [ "$e" = "$DRIVER" ] || _ln+=("$e"); done; [ "${#_ln[@]}" -eq 0 ] || ln -s "${_ln[@]}" "$B17M/"
sed 's/&& ! ns_head_verdict; then lp=refused$/\&\& false; then lp=refused/' "$DRIVER" > "$B17M/automate-next-step.sh"
if cmp -s "$DRIVER" "$B17M/automate-next-step.sh"; then no "B17 mutation control: the mutation did not apply — inconclusive"
else
  new_scratch "$FIX/gate-validation-recheck-at-reconcile" && printf '%s\n' "$B17_RES" > "$CASE_DIR/mut.results" \
    && drive "$FIX/gate-validation-recheck-at-reconcile" "$B17M/automate-next-step.sh" "$CASE_DIR/mut.results"
  if ! b17_check; then ok "B17 mutation control (reconcile head re-read skipped): the leg fails on the mutant"
  else no "B17 mutation control: the leg passed with the reconcile head re-read skipped"; fi
fi
rm -rf "$B17M"
# B18 — the head re-read's park-line keys are per park: a refused park's reason and ignored names (the sidecar's
# head_refusal / checks_ignored) are forgotten by ns_drain_reset, so after the fix-now re-drain a green re-read's
# awaiting_merge park line never carries a stale ' — check_red_after_ready <name>' (the sidecar is item/PR-bound,
# so this is the one path that can carry them into a later park)
inline_run dismissed-fix-now-re-drain "$(sed 's/^sidecar: "{\\"answers\\"/sidecar: "{\\"head_refusal\\":\\"check_red_after_ready e2e\\",\\"checks_ignored\\":\\"ignored: stale-check\\",\\"answers\\"/' "$FIX/dismissed-fix-now-re-drain/next-step.results")"
B18_SC="$CASE_ROOT/.supervisor/automate/$CASE_RUN.next-step.json"
if [ -z "$DRIVE_ERR" ] && [ -f "$B18_SC" ] && ! grep -qE 'head_refusal|stale-check' "$B18_SC"; then
  ok "B18: the fix-now re-drain (ns_drain_reset) clears a refused park's head_refusal / checks_ignored from the sidecar"
else no "B18: the re-drain kept a head re-read key: $DRIVE_ERR"; [ -f "$B18_SC" ] && jq -c '{head_refusal, checks_ignored}' "$B18_SC" | sed 's/^/    /'; fi
# B19 — RECONCILE's validation re-check with a GREEN head re-read that skipped an ignore_checks name: the
# awaiting_merge park stands and one park line names the ignored check (never silently dropped); a mutant that
# drops the green-route line call must turn the leg red
B19_RES="$(printf '%s\n' "file: \"\$ROOT/.supervisor/config.json\" '{\"ignore_checks\":[\"e2e\"]}'" \
  "gh: 0${TAB}pr view * --json baseRefName,url${TAB}{\"baseRefName\":\"main\",\"url\":\"$B17_PR\"}" \
  "gh: 0${TAB}api --method GET repos/*/branches/main/protection/required_status_checks${TAB}{\"contexts\":[\"ci\"]}" \
  "gh: 0${TAB}api --method GET repos/*/rules/branches/main*${TAB}[]" "$B17_RES")"
b19_check() {
  [ -z "$DRIVE_ERR" ] && grep -qF -- "- validation-gate: ok — " "$CASE_RF" \
    && grep -qE "^- .* parked awaiting_merge $B17_PR — validation re-check passed at RECONCILE; ignored: e2e\$" "$CASE_RF" \
    && [ "$(grep -c '; ignored: e2e' "$CASE_RF")" = 1 ] \
    && grep -q 'status: awaiting_merge' "$CASE_RF" && ! grep -q 'check_red_after_ready' "$CASE_RF"
}
inline_run gate-validation-recheck-at-reconcile "$B19_RES"
if b19_check; then
  ok "B19: RECONCILE validation re-check ok + red e2e named in ignore_checks ⇒ awaiting_merge park, one park line '; ignored: e2e'"
else no "B19: the reconcile green route dropped the ignored name: $DRIVE_ERR"; grep -E 'status:|parked|ignored|validation-gate' "$CASE_RF" | sed 's/^/    /'; fi
B19M="$WORK/b19-mut"; mkdir -p "$B19M"
_ln=(); for e in "$HERE"/*; do [ "$e" = "$DRIVER" ] || _ln+=("$e"); done; [ "${#_ln[@]}" -eq 0 ] || ln -s "${_ln[@]}" "$B19M/"
sed '/^        \[ "\$lp" = refused \] || ns_rc_head_green_line "\$lp" || return 1$/d' "$DRIVER" > "$B19M/automate-next-step.sh"
if cmp -s "$DRIVER" "$B19M/automate-next-step.sh"; then no "B19 mutation control: the mutation did not apply — inconclusive"
else
  new_scratch "$FIX/gate-validation-recheck-at-reconcile" && printf '%s\n' "$B19_RES" > "$CASE_DIR/mut.results" \
    && drive "$FIX/gate-validation-recheck-at-reconcile" "$B19M/automate-next-step.sh" "$CASE_DIR/mut.results"
  if ! b19_check; then ok "B19 mutation control (green-route park line dropped): the leg fails on the mutant"
  else no "B19 mutation control: the leg passed with the green-route park line dropped"; fi
fi
rm -rf "$B19M"
# B20 — the owner's plain reason (park-plain.sh): a GATE park after a gate-eval `PARK: <code>` appends that code's
# sentence (skills/plain-language/park-reasons.json) to the `awaiting_merge` notification, after today's words, and
# its park instruction carries it as `why`; a park with no park code (safe mode: no gate line; a lane's gate-eval
# MERGE) sends exactly today's text and carries no `why`. Read through the suite's `rec notify` recorder
# (NEXT_STEP_NOTIFY_CMD ⇒ `notify <kind> <runfile> <message>` in rec.log). B20d: park-plain.sh absent from the
# scripts/ dir ⇒ the same park (instruction minus `why`, run file, message, stderr) and exactly today's notification.
# B20e: the REAL notify-desktop.sh (recorder unset, stub notifiers and a stub `uname -s` first on PATH, run once
# per notifier path — Darwin and Linux — on every host) displays the sentence's opening words, which its 200-char
# cap would otherwise cut. Mutation controls: the notify line's
# `${gw:+ — $gw}` append deleted ⇒ B20a red; the `st gate_line` fallback of ns_emit_park's `why` deleted ⇒ B20a red;
# ns_gate_why's `"PARK: "*)` guard flipped to `*)` ⇒ B20b red; ns_park_why's `2>/dev/null` dropped (a missing
# park-plain.sh leaks to stderr) ⇒ B20d red; the notify line's separate `"$gw"` argument dropped ⇒ B20e red.
B20_PR="https://github.com/vikashruhilgit/loomwright/pull/555"
B20_READY="call: --non-interactive --result '{\"drain_result\":\"READY\",\"termination_reason\":\"converged\",\"ready_sha\":\"028cbed6b8e3588f93731d6b862f0bc334de1d96\"}'"
B20_S="$(jq -r '.reasons.unprotected_branch // empty' "$HERE/../skills/plain-language/park-reasons.json" 2>/dev/null)"
b20_run() { # <case> <driver> <results> — a fresh scratch of <case> driven by <driver>
  new_scratch "$FIX/$1" || { DRIVE_ERR="scratch not built"; return 1; }
  printf '%s\n' "$3" > "$CASE_DIR/b20.results"; drive "$FIX/$1" "$2" "$CASE_DIR/b20.results"
}
b20_notify() { # the recorded awaiting_merge notification's message (one line, else empty)
  [ "$(grep -c '^notify awaiting_merge ' "$CASE_DIR/rec.log" 2>/dev/null)" = 1 ] || return 0
  sed -n "s#^notify awaiting_merge $CASE_RF ##p" "$CASE_DIR/rec.log"
}
b20_item() { sed -n 's/^- item: \([^ ]*\) | .*/\1/p' "$CASE_RF" | head -n 1; }
b20_a() { # <driver> — gate-eval PARK: unprotected_branch ⇒ today's words, then ` — <sentence>`; the park's why
  b20_run gate-eval-unprotected-branch-park "$1" "$(printf '%s\n' "$B20_READY" "expect: park")"
  local n; n="$(b20_notify)"
  [ -z "$DRIVE_ERR" ] && [ -n "$B20_S" ] && grep -qF " parked awaiting_merge $B20_PR — gate-eval PARK: unprotected_branch" "$CASE_RF" \
    || { LEG_MSG="not the gate-eval park: $DRIVE_ERR"; return 1; }
  [ "$n" = "PR $B20_PR ready to merge — /automate parked awaiting_merge for $(b20_item) — $B20_S" ] \
    || { LEG_MSG="notify text: '$n'"; return 1; }
  printf '%s' "$LAST_OUT" | jq -e --arg w "$B20_S" '.do == "park" and .why == $w and .pause_reason == "awaiting_merge"' >/dev/null 2>&1 \
    || { LEG_MSG="park instruction: ${LAST_OUT:0:240}"; return 1; }
}
b20_b() { # <driver> — safe mode, no gate line ⇒ exactly today's text, no why
  b20_run park-first-ready-park "$1" "$(printf '%s\n' "$B20_READY" "expect: park")"
  local n; n="$(b20_notify)"
  [ -z "$DRIVE_ERR" ] && ! grep -q 'gate-eval' "$CASE_RF" || { LEG_MSG="not a no-gate park: $DRIVE_ERR"; return 1; }
  [ "$n" = "PR $B20_PR ready to merge — /automate parked awaiting_merge for $(b20_item)" ] || { LEG_MSG="notify text: '$n'"; return 1; }
  printf '%s' "$LAST_OUT" | jq -e '.do == "park" and (has("why") | not)' >/dev/null 2>&1 || { LEG_MSG="park instruction: ${LAST_OUT:0:240}"; return 1; }
}
b20_c() { # <driver> — a lane's gate-eval MERGE ⇒ exactly today's merged text, no why
  b20_run gate-eval-merge "$1" "$(printf '%s\n' "file: \"\$ROOT/.supervisor/lane.json\" '{\"lane\":\"L1\",\"parallel\":1,\"single_lane\":true,\"auto_merge\":true}'" \
    "call: --non-interactive --result '{\"drain_result\":\"READY\",\"termination_reason\":\"converged\",\"ready_sha\":\"eb0e123e1584184cca438b53ed5145da79825acc\"}'" "expect: park")"
  local n; n="$(b20_notify)"
  [ -z "$DRIVE_ERR" ] && grep -q 'gate-eval: MERGE' "$CASE_RF" || { LEG_MSG="not the lane MERGE park: $DRIVE_ERR"; return 1; }
  [ "$n" = "PR $B20_PR merged by the merge gate — /automate closes the lane out for $(b20_item)" ] || { LEG_MSG="notify text: '$n'"; return 1; }
  printf '%s' "$LAST_OUT" | jq -e '.do == "park" and (has("why") | not)' >/dev/null 2>&1 || { LEG_MSG="park instruction: ${LAST_OUT:0:240}"; return 1; }
}
LEG_MSG=""
if b20_a "$DRIVER"; then ok "B20a: gate-eval PARK: unprotected_branch ⇒ the awaiting_merge notification keeps today's words and appends the code's plain sentence; the park carries it as why"
else no "B20a: $LEG_MSG"; fi
LEG_MSG=""
if b20_b "$DRIVER"; then ok "B20b: a safe-mode READY park (no gate line) ⇒ exactly today's notification, no why"
else no "B20b: $LEG_MSG"; fi
LEG_MSG=""
if b20_c "$DRIVER"; then ok "B20c: a lane's gate-eval MERGE ⇒ exactly today's merged notification, no why"
else no "B20c: $LEG_MSG"; fi
b20_pin() { # <name> <leg fn> <anchor> <replacement> <what>
  local m; LEG_MSG=""
  if m="$(build_mutant "b20$1" "$3" "$4")"; then
    if "$2" "$m"; then no "B20 mutation control ($5): the leg stayed green"
    else ok "B20 mutation control ($5): the leg fails on the mutant (${LEG_MSG:0:120})"; fi
  else no "B20 mutation control ($5): mutant not built"; fi
}
b20_pin tail b20_a ' for $ITEM${gw:+ — $gw}" "$gw" ;;' ' for $ITEM" "$gw" ;;' 'the notify append deleted'
b20_pin gate b20_a '  [ -n "$wy" ] || case "$(st gate_line)" in "PARK: "*) wy="$(ns_park_why "$(st gate_line)")" ;; esac' '  :' "why's gate-line fallback deleted"
b20_pin guard b20_b '  case "$1" in "PARK: "*) ns_park_why "$1" ;; esac' '  case "$1" in *) ns_park_why "$1" ;; esac' "the append guard always true"
# b20_noplain <driver file> — a scripts/ dir holding a copy of <driver file> and symlinks to every other scripts/
# entry EXCEPT park-plain.sh; prints the copy's path
b20_noplain() {
  local d="$WORK/b20-noplain" e
  rm -rf "$d"; mkdir -p "$d"
  local _ln; _ln=(); for e in "$HERE"/*; do case "${e##*/}" in automate-next-step.sh|park-plain.sh) ;; *) _ln+=("$e") ;; esac; done
  [ "${#_ln[@]}" -eq 0 ] || ln -s "${_ln[@]}" "$d/"
  cp "$1" "$d/automate-next-step.sh" && [ ! -e "$d/park-plain.sh" ] && echo "$d/automate-next-step.sh"
}
b20_norm() { # <file> <root> — timestamps and the scratch root normalised away
  sed -e 's/[0-9]\{4\}-[0-9]\{2\}-[0-9]\{2\}T[0-9]\{2\}:[0-9]\{2\}:[0-9]\{2\}Z/<TS>/g' -e "s#$2#<ROOT>#g" "$1" 2>/dev/null
}
b20_d() { # <driver file> — the gate-eval park with park-plain.sh missing ⇒ the same park, no why, today's notification
  local bo br be bn d n
  b20_run gate-eval-unprotected-branch-park "$DRIVER" "$(printf '%s\n' "$B20_READY" "expect: park")"
  [ -z "$DRIVE_ERR" ] || { LEG_MSG="baseline run: $DRIVE_ERR"; return 1; }
  bo="$(printf '%s' "$LAST_OUT" | jq -cS 'del(.why)' 2>/dev/null)"; bn="$(b20_notify)"
  br="$(b20_norm "$CASE_RF" "$CASE_ROOT")"; be="$(cat "$CASE_DIR/call1.err" 2>/dev/null)"
  d="$(b20_noplain "$1")" || { LEG_MSG="no-park-plain scripts/ dir not built"; return 1; }
  b20_run gate-eval-unprotected-branch-park "$d" "$(printf '%s\n' "$B20_READY" "expect: park")"
  n="$(b20_notify)"
  [ -z "$DRIVE_ERR" ] || { LEG_MSG="park-plain.sh missing broke the park: $DRIVE_ERR"; return 1; }
  [ -n "$bo" ] && [ "$(printf '%s' "$LAST_OUT" | jq -cS . 2>/dev/null)" = "$bo" ] \
    || { LEG_MSG="park instruction differs: ${LAST_OUT:0:200} vs ${bo:0:200}"; return 1; }
  [ "$(b20_norm "$CASE_RF" "$CASE_ROOT")" = "$br" ] || { LEG_MSG="run file differs from the baseline park"; return 1; }
  [ "$(cat "$CASE_DIR/call1.err" 2>/dev/null)" = "$be" ] || { LEG_MSG="stderr: $(head -c 160 "$CASE_DIR/call1.err")"; return 1; }
  [ "$n" = "PR $B20_PR ready to merge — /automate parked awaiting_merge for $(b20_item)" ] && [ "$bn" = "$n — $B20_S" ] \
    || { LEG_MSG="notify text: '$n'"; return 1; }
}
b20_e() { # <driver> [os] — the recorder unset: the real notify-desktop.sh's displayed body opens with the sentence.
  # [os] (default: the host's) is pinned through a stub `uname -s` first on PATH, so both notifier paths run on every
  # host. Each notifier stub records only its LAST argument (the osascript script / the notify-send body), and a
  # terminal-notifier stub shadows any real one, so no real banner fires and nothing depends on how the other
  # arguments are joined.
  local mk a w b os="${2:-$(uname -s)}" un
  new_scratch "$FIX/gate-eval-unprotected-branch-park" || { LEG_MSG="scratch not built"; return 1; }
  mk="$CASE_DIR/b20-banner.log"; un="$(command -v uname)"
  for a in osascript notify-send terminal-notifier; do
    printf '#!/bin/sh\nfor a; do l="$a"; done\nprintf "%%s\\n" "${l-}" >> "%s"\n' "$mk" > "$CASE_BIN/$a"; chmod +x "$CASE_BIN/$a"
  done
  printf '#!/bin/sh\n[ "$*" = -s ] && { echo %s; exit 0; }\nexec "%s" "$@"\n' "$os" "$un" > "$CASE_BIN/uname"; chmod +x "$CASE_BIN/uname"
  printf '%s\n' "env: NEXT_STEP_NOTIFY_CMD= LOOMWRIGHT_DESKTOP_NOTIFICATIONS=1 LOOMWRIGHT_NOTIFY_DEBOUNCE=0 LOOMWRIGHT_NOTIFY_CLICK=off LOOMWRIGHT_HOST_MODE= DISPLAY=:0" \
    "$B20_READY" "expect: park" > "$CASE_DIR/b20.results"
  drive "$FIX/gate-eval-unprotected-branch-park" "$1" "$CASE_DIR/b20.results"
  [ -z "$DRIVE_ERR" ] || { LEG_MSG="[$os] drive: $DRIVE_ERR"; return 1; }
  w="${B20_S:0:40}"
  [ -n "$w" ] && [ "$(grep -c '' "$mk" 2>/dev/null)" = 1 ] || { LEG_MSG="[$os] banner calls: $(grep -c '' "$mk" 2>/dev/null)"; return 1; }
  case "$os" in
    Darwin) b="$(sed -n 's/^display notification "\(.*\)" with title .*/\1/p' "$mk")" ;;
    *) b="$(head -n 1 "$mk")" ;;
  esac
  case "$b" in "$w"*) ;; *) LEG_MSG="[$os] displayed: $(head -c 200 "$mk")"; return 1 ;; esac
}
LEG_MSG=""
if b20_d "$DRIVER"; then ok "B20d: park-plain.sh missing ⇒ the same park instruction (no why), run file, stderr and exactly today's notification"
else no "B20d: $LEG_MSG"; fi
LEG_MSG=""
for B20_OS in Darwin Linux; do
  LEG_MSG=""
  if b20_e "$DRIVER" "$B20_OS"; then ok "B20e [$B20_OS]: the real notify-desktop.sh banner opens with the park's plain sentence (its length cap trims the route, not the reason)"
  else no "B20e [$B20_OS]: $LEG_MSG"; fi
done
b20_pin quiet b20_d 'bash "$HERE/park-plain.sh" "$1" </dev/null 2>/dev/null | head -n 1' 'bash "$HERE/park-plain.sh" "$1" </dev/null | head -n 1' 'a missing park-plain.sh leaks to stderr'
b20_e_darwin() { b20_e "$1" Darwin; }
b20_e_linux() { b20_e "$1" Linux; }
b20_pin sepd b20_e_darwin ' for $ITEM${gw:+ — $gw}" "$gw" ;;' ' for $ITEM${gw:+ — $gw}" ;;' "Darwin: the banner's separate why dropped"
b20_pin sepl b20_e_linux ' for $ITEM${gw:+ — $gw}" "$gw" ;;' ' for $ITEM${gw:+ — $gw}" ;;' "Linux: the banner's separate why dropped"
# B21 — condition 4's `FLAG: bypass_actor <name>` lines on the gate's stderr reach ## Progress as ONE
# `<ts> gate-eval: flags — …` line: right after the MERGE line (which stays byte-identical to the unflagged case),
# or right after a PARK's own park line (ns_park; ns_merge_park under --merge-parked); none when the gate flagged
# nothing; past 3 names the first 3 joined by `; `, then ` (+<n> more)`. The gate is the real automate-helpers.sh:
# the case's own `gh` rows (one ruleset rule + its detail) are put FIRST in the stub table, so they answer before
# the fixture's `rules/branches/* → []` row. Mutation controls: each write and the line's label deleted ⇒ red.
B21_RULE='[{"type":"pull_request","ruleset_id":7,"parameters":{"required_approving_review_count":1}}]'
b21_actor() { printf '{"actor_type":"RepositoryRole","actor_id":%s,"bypass_mode":"always"}' "$1"; }
b21_rows() { # <bypass_actors JSON> — the ruleset rows that make the gate print one FLAG line per human actor
  printf '%s\n' "0${TAB}api --method GET repos/*/rules/branches/*${TAB}$B21_RULE" \
    "0${TAB}api --method GET repos/*/rulesets/7${TAB}{\"id\":7,\"enforcement\":\"active\",\"bypass_actors\":$1}"
}
b21_run() { # <driver> <case> <rows ("" = none)> <results text> — a fresh scratch, <rows> first in its gh table
  new_scratch "$FIX/$2" || { DRIVE_ERR="scratch not built"; return 1; }
  if [ -n "$3" ]; then { printf '%s\n' "$3"; cat "$CASE_GH"; } > "$CASE_GH.t" && mv "$CASE_GH.t" "$CASE_GH"; fi
  printf '%s\n' "$4" > "$CASE_DIR/b21.results"; drive "$FIX/$2" "$1" "$CASE_DIR/b21.results"
}
b21_progress() { awk '/^## /{ p = ($0 == "## Progress") ; next } p && /^- /' "$CASE_RF"; }   # the ## Progress lines
b21_after() { # <fixed string> — the ## Progress line right after the first one holding it, timestamp stripped
  b21_progress | awk -v s="$1" 'f { sub(/^- [^ ]+ /, ""); print; exit } index($0, s) { f = 1 }'
}
b21_strip() { b21_progress | grep -F -- "$1" | head -n 1 | sed 's/^- [^ ]* //'; }
B21_MERGE_RES="$(grep -v '^#' "$FIX/gate-eval-merge/next-step.results")"
B21_PARK_RES="call: --non-interactive --result '{\"drain_result\":\"READY\",\"termination_reason\":\"converged\",\"ready_sha\":\"028cbed6b8e3588f93731d6b862f0bc334de1d96\"}'
expect: park"
B21_ML=""   # the unflagged case's MERGE line, timestamp stripped (b21_a's baseline)
b21_a() { # <driver> — one human actor ⇒ the MERGE line unchanged, then the flags line
  b21_run "$1" gate-eval-merge "" "$B21_MERGE_RES"
  [ -z "$DRIVE_ERR" ] && B21_ML="$(b21_strip 'gate-eval: MERGE')" && [ -n "$B21_ML" ] || { LEG_MSG="unflagged baseline: $DRIVE_ERR"; return 1; }
  b21_run "$1" gate-eval-merge "$(b21_rows "[$(b21_actor 5)]")" "$B21_MERGE_RES"
  [ -z "$DRIVE_ERR" ] || { LEG_MSG="flagged run: $DRIVE_ERR"; return 1; }
  [ "$(b21_strip 'gate-eval: MERGE')" = "$B21_ML" ] || { LEG_MSG="MERGE line '$(b21_strip 'gate-eval: MERGE')' differs from the unflagged '$B21_ML'"; return 1; }
  [ "$(b21_after 'gate-eval: MERGE')" = "gate-eval: flags — RepositoryRole:5:always" ] \
    || { LEG_MSG="line after MERGE: '$(b21_after 'gate-eval: MERGE')'"; return 1; }
  [ "$(b21_progress | grep -c 'gate-eval: flags')" = 1 ] || { LEG_MSG="flags lines: $(b21_progress | grep -c 'gate-eval: flags')"; return 1; }
  [ ! -e "$CASE_ROOT/.supervisor/automate/$CASE_RUN.gate-eval.err" ] || { LEG_MSG="the gate's stderr file was left behind"; return 1; }
}
b21_b() { # <driver> — no FLAG line on the gate's stderr ⇒ no flags line (the unflagged MERGE, and the unflagged PARK)
  b21_run "$1" gate-eval-merge "" "$B21_MERGE_RES"
  [ -z "$DRIVE_ERR" ] && grep -q 'gate-eval: MERGE' < <(b21_progress) && ! grep -q 'gate-eval: flags' "$CASE_RF" \
    || { LEG_MSG="unflagged MERGE: $DRIVE_ERR $(grep 'gate-eval' "$CASE_RF" | head -n 3 | tr '\n' ' ')"; return 1; }
  b21_run "$1" gate-eval-unprotected-branch-park "" "$B21_PARK_RES"
  [ -z "$DRIVE_ERR" ] && grep -qF ' — gate-eval PARK: unprotected_branch' "$CASE_RF" && ! grep -q 'gate-eval: flags' "$CASE_RF" \
    || { LEG_MSG="unflagged PARK: $DRIVE_ERR"; return 1; }
}
b21_c() { # <driver> — five human actors ⇒ the first 3 joined by `; `, then ` (+2 more)`
  b21_run "$1" gate-eval-merge "$(b21_rows "[$(b21_actor 1),$(b21_actor 2),$(b21_actor 3),$(b21_actor 4),$(b21_actor 6)]")" "$B21_MERGE_RES"
  [ -z "$DRIVE_ERR" ] || { LEG_MSG="drive: $DRIVE_ERR"; return 1; }
  [ "$(b21_after 'gate-eval: MERGE')" = "gate-eval: flags — RepositoryRole:1:always; RepositoryRole:2:always; RepositoryRole:3:always (+2 more)" ] \
    || { LEG_MSG="line after MERGE: '$(b21_after 'gate-eval: MERGE')'"; return 1; }
}
b21_d() { # <driver> — a gate PARK (unprotected_branch) whose stderr flags a ruleset it cannot read and does not
  # rely on ⇒ the flags line directly after the park's own line (decide-first: the dismissed step runs between)
  b21_run "$1" gate-eval-unprotected-branch-park "$(printf '%s\n' "0${TAB}api --method GET repos/*/rules/branches/*${TAB}[{\"type\":\"deletion\",\"ruleset_id\":9}]" \
    "1${TAB}api --method GET repos/*/rulesets/9${TAB}gh: Not Found (HTTP 404)")" "$B21_PARK_RES"
  [ -z "$DRIVE_ERR" ] || { LEG_MSG="drive: $DRIVE_ERR"; return 1; }
  [ "$(b21_after ' — gate-eval PARK: unprotected_branch')" = "gate-eval: flags — unreadable:9" ] \
    || { LEG_MSG="line after the park line: '$(b21_after ' — gate-eval PARK: unprotected_branch')'"; return 1; }
  [ "$(b21_progress | grep -c 'gate-eval: flags')" = 1 ] || { LEG_MSG="flags lines: $(b21_progress | grep -c 'gate-eval: flags')"; return 1; }
}
# --merge-parked: 13-merge-parked-lib's spy, its gate-eval also printing MP_GATE_ERR on stderr
. "$TNS_D/13-merge-parked-lib.sh"
b21_mp_spy() { # <driver> — mp_spy plus the stderr line
  local drv h; drv="$(mp_spy "$1")" || return 1; h="$(dirname "$drv")/automate-helpers.sh"
  awk '/^    printf .%s\\n. "\$\{MP_GATE_OUT:-MERGE\}"; exit 0 ;;$/ && !d { print "    [ -z \"${MP_GATE_ERR:-}\" ] || printf '"'"'%s\\n'"'"' \"$MP_GATE_ERR\" >&2"; d = 1 } { print }' \
    "$h" > "$h.t" && mv "$h.t" "$h" && grep -q 'MP_GATE_ERR' "$h" && printf '%s' "$drv"
}
b21_e() { # <driver> — --merge-parked: the gate's PARK ⇒ the flags line right after the merge-park line
  local drv; drv="$(b21_mp_spy "$1")" && mp_new || { LEG_MSG="spy / scratch"; return 1; }
  mp_seam "MP_GATE_OUT=PARK: checks_not_green" "MP_GATE_ERR=FLAG: bypass_actor User:octo:pull_request"
  mp_call "$drv"
  [ "$MP_RC" = 0 ] && grep -q " merge-parked $MP_PR — PARK: checks_not_green " "$CASE_RF" || { mp_fail "the merge-park"; return 1; }
  [ "$(b21_after " merge-parked $MP_PR — PARK: checks_not_green ")" = "gate-eval: flags — User:octo:pull_request" ] \
    || { LEG_MSG="line after the merge-park line: '$(b21_after " merge-parked $MP_PR — PARK: checks_not_green ")'"; return 1; }
}
for B21_L in "a:one human bypass actor ⇒ the MERGE line byte-identical to the unflagged case, then '<ts> gate-eval: flags — RepositoryRole:5:always'" \
  "b:no FLAG line on the gate's stderr ⇒ no flags line (MERGE and PARK)" \
  "c:five flags ⇒ the first 3 joined by '; ', then ' (+2 more)'" \
  "d:a gate PARK ⇒ the flags line directly after the park's own ## Progress line" \
  "e:--merge-parked's gate PARK ⇒ the flags line directly after the merge-park line"; do
  LEG_MSG=""
  if "b21_${B21_L%%:*}" "$DRIVER"; then ok "B21${B21_L%%:*}: ${B21_L#*:}"; else no "B21${B21_L%%:*}: $LEG_MSG"; fi
done
b21_pin() { # <name> <leg fn> <anchor> <replacement> <what>
  local m; LEG_MSG=""
  if m="$(build_mutant "b21$1" "$3" "$4")"; then
    if "$2" "$m"; then no "B21 mutation control ($5): the leg stayed green"
    else ok "B21 mutation control ($5): the leg fails on the mutant (${LEG_MSG:0:120})"; fi
  else no "B21 mutation control ($5): mutant not built"; fi
}
b21_pin label b21_a 'printf "gate-eval: flags — %s%s"' 'printf "%s%s"' "the line's 'gate-eval: flags — ' label deleted"
b21_pin merge b21_a '      ns_gate_flags_write "$gfl"' '      :' 'the MERGE path write deleted'
b21_pin park b21_d '  ns_gate_flags_write "$(st gate_flags)"' '  :' "ns_park's write deleted"
b21_pin mpark b21_e 'ns_once once_mp_flags ns_gate_flags_write "$(st gate_flags)"' ':' "ns_merge_park's write deleted"
b21_pin cap b21_c '(n <= 3)' '(n <= 9)' 'the 3-name cap lifted'
