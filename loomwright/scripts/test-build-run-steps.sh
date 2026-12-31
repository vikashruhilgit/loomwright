#!/usr/bin/env bash
# test-build-run-steps.sh — self-tests for build-run-steps.sh / run_steps.py / docs/run-steps.json.
# Hermetic: made-up run records and transcripts under a fresh mktemp -d. Exit 0 = all pass.
#
#   R1  a project with no runs: eight steps in order, every one no_data, no number (AC 1)
#   R2  a complete run: outcome, repeats, questions of every step; time and tokens (AC 5)
#   R3  skipped, switched off, no entry and a build with a failed part are told apart (AC 2, 3)
#   R4  runs that stopped: plan blocked, build died, plan aborted, still working, closed without a word
#   R5  a parallel item counts in its lane, never again in the parent (AC 8)
#   R6  a run with two items: the one result file belongs to the item whose PR it names, and so does a close-out
#   R7  10 judged runs are needed; the share decides; the last plan review decides (AC 4)
#   R8  a changed rule changes the answer; no rule, a broken rule and unreadable rules (AC 7)
#   R9  an unreadable run file, result file and transcript are counted, exit 0 (AC 9)
#   R10 python3 absent, a failed report and unknown arguments: one valid object, exit 0
#   R11 nothing is written (AC 11), and no question or review text is printed
#   R12 the shipped rules file: every step has a usable rule, says its limits are a judgement, and names
#       only question codes docs/LANE_GATES.md has

. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/hermetic-test-env.sh"
set -uo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
SUT="$HERE/build-run-steps.sh"
RULES="$HERE/../docs/run-steps.json"
command -v jq >/dev/null 2>&1 || { echo "jq required" >&2; exit 1; }
export PYTHONDONTWRITEBYTECODE=1
pass=0; fail=0
is() { # is <label> <got> <want>
  if [ "$2" = "$3" ]; then echo "  ok: $1"; pass=$((pass+1)); else echo "  FAIL: $1"; echo "    got:  $2"; echo "    want: $3"; fail=$((fail+1)); fi
}
T="$(cd "$(mktemp -d)" && pwd -P)"; trap 'chmod -R u+rw "$T" 2>/dev/null; rm -rf "$T"' EXIT
STATE=""; OUT=""; RC=0
project() { STATE="$T/$1/.supervisor"; PROJ="$T/$1-projects"; mkdir -p "$STATE/automate" "$STATE/logs" "$PROJ/-x"; }
report() { OUT="$(bash "$SUT" --json --state-dir "$STATE" --projects-dir "$PROJ" --measure-runs 0 "$@" 2>"$T/err")"; RC=$?; }
j() { printf '%s' "$OUT" | jq -r "$1" 2>/dev/null; }
# st <run id> [<item>] — "requirement=… planning=…" as listed; a step with no record is left out
st() { printf '%s' "$OUT" | jq -r --arg r "$1" --arg i "${2:-i.md}" '.runs as $runs
  | [.steps[] | .id as $s | .runs[] | select($runs[.run].run_id == $r and $runs[.run].item == $i) | "\($s)=\(.outcome)"] | join(" ")'; }
count() { j ".steps[] | select(.id == \"$1\") | .outcomes.$2"; }
step() { j ".steps[] | select(.id == \"$1\") | $2"; }
PR=https://github.com/acme/w/pull

# run <run id> <progress lines on stdin> — a one-item run file with a Status (default done)
run() { { printf '# Automate Run: %s\n## Status: %s\n## Queue\n- [x] i.md\n## Progress\n' "$1" "${2:-done}"; cat; } > "$STATE/automate/$1.md"; }
# built <run id> <pr n> <status> <failed> <heal lines> [<ground truth status>]
built() { { printf '```yaml\nSUPERVISOR_RESULT:\n  schema_version: 1\n  status: %s\n  pr_url: %s/%s\n  subtasks_failed: %s\n%s\n' "$3" "$PR" "$2" "$4" "$5"
  [ -z "${6:-}" ] || printf '  ground_truth:\n    checked: true\n    status: %s\n    checks_total: 1\n    checks_passed: 1\n' "$6"; printf '```\n'; } > "$STATE/automate/$1.supervisor-result.md"; }
PASSED=$'  heal_loop_ran: true\n  heal_iterations: 2\n  heal_decision: PASS'
ESC=$'  heal_loop_ran: true\n  heal_iterations: 3\n  heal_decision: ESCALATED'
OFF=$'  heal_loop_ran: false\n  heal_iterations: null\n  heal_decision: null'
# session <sid> [<question header>...] — a main transcript asking those questions (each row written twice)
session() { local sid="$1" h n=0; shift; echo '{"type":"user"}' > "$PROJ/-x/$sid.jsonl"
  for h in "$@"; do n=$((n+1))
    printf '{"type":"assistant","message":{"content":[{"type":"tool_use","id":"q%s","name":"AskUserQuestion","input":{"questions":[{"header":"%s","question":"SECRET TEXT"}]}}]}}\n' "$n" "$h" | tee -a "$PROJ/-x/$sid.jsonl" >> "$PROJ/-x/$sid.jsonl"
  done; }
# review <sid> <n> <minute> <verdict> — a plan reviewer of that session, 90 seconds long
review() { local d="$PROJ/-x/$1/subagents"; mkdir -p "$d"; echo '{"agentType":"loomwright:loomwright:plan-reviewer"}' > "$d/agent-$2.meta.json"
  printf '{"type":"user","timestamp":"2026-01-01T01:%s:00.000Z","message":"the last decision: FAIL"}\n{"type":"assistant","timestamp":"2026-01-01T01:%s:30.000Z","message":"PLAN_REVIEW_RESULT:\\n  decision: %s SECRET TEXT"}\n' "$3" "$(printf '%02d' $((10#$3 + 1)))" "$4" > "$d/agent-$2.jsonl"; }
# whole <run id> <n> — the Progress lines of a run that went all the way; its session ids are lp<n>, sup<n>
whole() { cat <<EOF
- 2026-01-01T01:00:00Z picked i.md
- 2026-01-01T02:00:00Z session_id lp$2 (i.md) phase=launch-pad
- 2026-01-01T02:00:00Z launch-pad saved b.md
- 2026-01-01T02:00:01Z auto_review suppressed — running the supervisor phase (fresh session)
- 2026-01-01T03:00:00Z session_id sup$2 (i.md) phase=supervisor
- 2026-01-01T03:00:00Z ran /autonomous → PR $PR/$2 (completed)
- 2026-01-01T03:00:01Z owned drain started — /review-pr $PR/$2
- 2026-01-01T04:00:00Z drain READY (converged)
- 2026-01-01T04:00:01Z parked awaiting_merge $PR/$2
- 2026-01-01T05:00:00Z closeout $PR/$2: closeout: stamped — i.md
EOF
}

echo "== R1. no runs =="
STATE="$T/none/.supervisor"; PROJ="$T/none-projects"; report
is "eight steps in order" "$RC $(j '[.steps[].id] | join(" ")')" "0 requirement planning plan_review build checks self_review pr_review merge"
is "every answer is no_data" "$(j '[.steps[].answer] | unique | @json')" '["no_data"]'
is "no figure reads 0" "$(j '[.steps[] | .met, .share, .outcomes.finished, .outcomes.skipped, .repeats.total, .asked_owner.total, .seconds.median, .tokens.context.total] | unique | @json')" "[null]"
is "each step still says what it is for" "$(j '[.steps[].what_for | length > 0] | all')" "true"

echo "== R2. a complete run =="
project full; R=automate-2026-01-01-010000
{ whole x 1 | sed '/closeout/d'
  echo "- 2026-01-01T04:10:00Z owned drain started (base re-pass) — /review-pr $PR/1"
  echo "- 2026-01-01T04:20:00Z base re-pass re-drain READY (converged)"
  echo "- 2026-01-01T05:00:00Z closeout $PR/1: closeout: stamped — i.md"; } | run $R
built $R 1 completed 0 "$PASSED" pass
session lp1 LP-RULE-OVR LP-SCOPE LP-CLARIFY; session sup1 SUP-CHILDREN SUP-ADJ-GAP SUP-ADJ-LANE; review lp1 2 10 PASS; review lp1 1 05 FAIL
report
is "all eight finished" "$(st $R)" "requirement=finished planning=finished plan_review=finished build=finished checks=finished self_review=finished pr_review=finished merge=finished"
is "one run, and its repeats" "$(j '[.steps[] | "\(.recorded)/\(.repeats.total)"] | join(" ")')" "1/null 1/0 1/1 1/0 1/null 1/2 1/1 1/null"
is "each question under its step, once" "$(j '[.steps[].asked_owner.total] | @json')" "[1,1,1,3,null,null,null,null]"
is "a step with no question code says so" "$(step self_review '.asked_owner | "\(.status) \(.runs_with_record) \(.runs_that_asked)"')" "no_data 0 null"
is "plan review's own time" "$(step plan_review '"\(.seconds.status) \(.seconds.runs) \(.seconds.total)"')" "recorded 1 180"
is "time and tokens not measured read unknown" "$(step build '"\(.seconds.status) \(.seconds.median) \(.tokens.context.status) \(.tokens.context.total)"')" "unknown null unknown null"
is "run, item, PR and record id" "$(j '.runs[0] | "\(.run_id) \(.item) \(.pr) \(.record_id)"')" "$R i.md $PR/1 $(printf 'automate/%s.supervisor-result.md' $R | { shasum -a 256 2>/dev/null || sha256sum; } | cut -c1-12)"
# with measuring on, the numbers are read-token-ledger.sh's own
printf '{"event":"pr_created","ts":"2026-01-01T02:50:00Z","session_id":"sup1"}\n' > "$STATE/logs/sup1.jsonl"
printf '{"type":"assistant","timestamp":"2026-01-01T02:30:00.000Z","message":{"id":"m1","stop_reason":"end_turn","usage":{"input_tokens":7,"output_tokens":3}}}\n' >> "$PROJ/-x/sup1.jsonl"
report --measure-runs 5
led="$(bash "$HERE/read-token-ledger.sh" --per-item $R --root "$T/full" --projects-dir "$PROJ" --json 2>/dev/null | jq -c '[.items[0].phases[] | select(.step == "build") | .wall_seconds, .tokens.context, .tokens.output]')"
is "Build time and tokens" "$(step build '[.seconds.total, .tokens.context.total, .tokens.output.total] | @json')" "$led"
is "…are 3000 s, 7 and 3" "$led" "[3000,7,3]"
is "how many run files were measured" "$(j .coverage.measured_run_files)" "1"

echo "== R3. skipped, switched off, no entry, a failed part =="
project words
for n in 1 2 3 4 5 6; do whole x $n | run automate-2026-01-01-01000$n; done
built automate-2026-01-01-010001 1 completed 0 "$ESC" skipped
built automate-2026-01-01-010002 2 completed 0 "$OFF" unverified
built automate-2026-01-01-010003 3 completed 0 "$PASSED"
built automate-2026-01-01-010004 4 completed 1 "$PASSED" advisory_failures
printf 'SUPERVISOR_RESULT:\n  status: completed\n  subtasks_failed: 0\n  heal_loop_ran: true\n  heal_iterations: 1\n  heal_decision: PASS\n  pr_url: %s/5\n  ground_truth: {checked: false, status: skipped}\n' "$PR" > "$STATE/automate/automate-2026-01-01-010005.supervisor-result.md"
report
is "checks" "$(step checks '.outcomes | "\(.finished) \(.failed) \(.skipped) \(.no_data)"')" "0 1 3 2"
is "…a check that failed did run; no entry is not in the sum" "$(step checks '"\(.met)/\(.judged)"')" "1/4"
is "self-review" "$(step self_review '.outcomes | "\(.finished) \(.failed) \(.switched_off) \(.no_data)"')" "3 1 1 1"
is "build" "$(step build '.outcomes | "\(.finished) \(.failed) \(.no_data)"')" "4 1 1"

project spelling
for n in 1 2 3; do whole x $n | run automate-2026-01-01-01100$n; done
built automate-2026-01-01-011001 1 completed 0 "${OFF/ran: false/ran: False}" pass
built automate-2026-01-01-011002 2 completed +0 "${OFF/ran: false/ran: FALSE}" pass
built automate-2026-01-01-011003 3 failed 1 "${OFF/ran: false/ran: False}" pass
report
is "every spelling of false and of 0 is read" "$(step build '"\(.outcomes.finished) \(.outcomes.failed)"') $(step self_review '"\(.outcomes.switched_off) \(.outcomes.not_run) \(.outcomes.no_data)"')" "2 1 2 1 0"

echo "== R4. runs that stopped =="
project stopped
P='- 2026-01-01T01:00:00Z picked i.md'; L='- 2026-01-01T02:00:00Z session_id lpz (i.md) phase=launch-pad'
S=$'- 2026-01-01T02:00:00Z launch-pad saved b.md\n- 2026-01-01T02:00:01Z auto_review suppressed — running the supervisor phase'
printf '%s\n' "$P" "$L" '- 2026-01-01T02:00:00Z ran /autonomous — no PR: launch_pad_blocked (x)' '- 2026-01-01T02:00:00Z parked no_pr_stop — x' | run automate-2026-01-01-000001 paused
printf '%s\n' "$P" "$L" "$S" '- 2026-01-01T03:00:00Z ran /autonomous — no PR: phase_died (x)' | run automate-2026-01-01-000002 running
printf '%s\n' "$P" "$L" "$S" '- 2026-01-01T03:00:00Z ran /autonomous — no PR: phase_died (x)' '- 2026-01-01T03:10:00Z auto_review suppressed — running the supervisor phase' | run automate-2026-01-01-000003 running
printf '%s\n' "$P" | run automate-2026-01-01-000004 running
printf '%s\n' "$P" | run automate-2026-01-01-000005
printf '%s\n' "$P" '- 2026-01-01T01:01:00Z parked no_pr_stop — x' | run automate-2026-01-01-000006 paused
printf '%s\n' "$P" "$L" | run automate-2026-01-01-000007 running
printf 'LAUNCH_PAD_RESULT:\n  schema_version: 1\n  status: aborted\n' > "$STATE/automate/automate-2026-01-01-000007.launch-pad-result.md"
report
is "plan blocked" "$(st automate-2026-01-01-000001)" "requirement=finished planning=failed"
is "build died" "$(st automate-2026-01-01-000002)" "requirement=finished planning=finished build=failed"
is "build started again: in progress" "$(st automate-2026-01-01-000003)" "requirement=finished planning=finished"
is "stopped before planning" "$(st automate-2026-01-01-000006)" "requirement=failed"
is "plan aborted" "$(st automate-2026-01-01-000007)" "requirement=finished planning=failed"
is "just picked: in progress; closed without a word: no_data" "$(count requirement in_progress) $(count requirement no_data)" "1 1"
is "build: 1 in progress, 2 no_data, 3 not run, 1 failed" "$(step build '.outcomes | "\(.in_progress) \(.no_data) \(.not_run) \(.failed)"')" "1 1 4 1"

echo "== R5. a parallel run =="
project lanes; R=automate-2026-01-01-020000
printf '%s\n' "$P" '- 2026-01-01T01:00:00Z picked own.md' | run $R
whole x 1 | run $R-L1
printf '%s\n' '- picked i.md' | run automate-2026-01-01-020001
printf '%s\n' '- 2026-01-01T01:00:00Z wave 1 started' | run automate-2026-01-01-020002; whole x 2 | run automate-2026-01-01-020002-L1
report
is "a run file with no dated pick is counted, a parent of lanes is not" "$(j .coverage.run_files_without_dated_pick)" "1"
is "the lane's item once, the parent's own item kept" "$(j '[.runs[] | "\(.run_id | ltrimstr("automate-2026-01-01-")) \(.item) \(.lane)"] | sort | @json')" '["020000 own.md null","020000-L1 i.md L1","020002-L1 i.md L1"]'

echo "== R6. two items, one result file =="
project two; R=automate-2026-01-01-030000
{ whole x 1; whole x 2 | sed 's/i\.md/k.md/'; } | run $R
built $R 2 completed 0 "$ESC" pass; report
is "the last item has the result" "$(st $R k.md)" "requirement=finished planning=finished build=finished checks=finished self_review=failed pr_review=finished merge=finished"
is "the first has none" "$(st $R i.md)" "requirement=finished planning=finished pr_review=finished merge=finished"

# a close-out comes when the owner merges, which may be after the next item was picked
project late; R=automate-2026-01-01-031000
{ whole x 1 | sed '/closeout/d'; whole x 2 | sed 's/i\.md/k.md/; /ran \/autonomous/,$d'
  echo "- 2026-01-01T05:00:00Z closeout $PR/1: closeout: stamped — i.md"; } | run $R running; report
is "a late close-out is its own item's merge" "$(st $R i.md | tr ' ' '\n' | grep ^merge) $(j '.runs[] | select(.item == "i.md") | .pr')" "merge=finished $PR/1"
is "…and not the item being built by then" "$(st $R k.md) $(count merge finished) $(j '.runs[] | select(.item == "k.md") | .pr')" "requirement=finished planning=finished 1 null"
{ whole x 1 | sed '/closeout/d'; whole x 2 | sed 's/i\.md/k.md/; /closeout/d'
  echo "- 2026-01-01T05:00:00Z closeout $PR/1: closeout: stamped — i.md"; } | run $R running; report
is "…nor one that waits for its own merge" "$(st $R i.md | tr ' ' '\n' | grep ^merge) $(st $R k.md | tr ' ' '\n' | grep ^merge)" "merge=finished merge=waiting"

echo "== R7. enough runs, and the share =="
project ten
for n in 1 2 3 4 5 6 7 8 9; do whole x $n | run automate-2026-01-01-04000$n; built automate-2026-01-01-04000$n $n completed 0 "$PASSED" pass; session lp$n; review lp$n 1 05 FAIL; review lp$n 2 10 PASS; done
report
is "9 judged runs" "$(j '[.steps[].answer] | unique | @json') $(step build .judged)" '["not_enough_runs"] 9'
whole x 10 | run automate-2026-01-01-040010; built automate-2026-01-01-040010 10 completed 0 "$ESC" pass; session lp10 LP-CLARIFY; review lp10 1 05 PASS; review lp10 2 10 FAIL
report
is "10 judged runs" "$(j '[.steps[] | "\(.answer) \(.met)/\(.judged)"] | join(", ")')" "as_expected 9/10, as_expected 10/10, not_as_expected 9/10, as_expected 10/10, as_expected 10/10, as_expected 9/10, as_expected 10/10, as_expected 10/10"
is "the listed runs carry the verdict" "$(step plan_review '[.runs[].rule] | group_by(.) | map("\(.[0]) \(length)") | join(" ")')" "met 9 not_met 1"
session lp10 LP-CLARIFY "Some words"; session lp9 "Some words"; report
is "a question without a code: not judged, unless one with a code counts" "$(step requirement '"\(.answer) \(.met)/\(.judged)"')" "not_enough_runs 8/9"

echo "== R8. rules are data =="
jq '.version = 7 | (.steps[] | select(.id == "self_review") | .rule.at_least) = 0.95 | (.steps[] | select(.id == "build") | .rule) = null
  | (.steps[] | select(.id == "merge") | .rule.met) = ["nonsense"] | .steps |= map(select(.id != "checks"))' "$RULES" > "$T/rules.json"
report --rules "$T/rules.json"
is "limit raised, rule removed, rule broken, step missing" "$(j '[.rules.version, (.steps[] | select(.id == "self_review" or .id == "build" or .id == "merge" or .id == "checks") | .answer)] | @json')" '[7,"no_rule","no_rule","not_as_expected","no_rule"]'
echo '{broken' > "$T/rules.json"; report --rules "$T/rules.json"
is "unreadable rules" "$RC $(j '[.rules.status, ([.steps[].answer] | unique)] | @json') $(step build .outcomes.finished)" '0 ["unreadable",["no_rule"]] 10'

echo "== R9. unreadable records =="
if [ "$(id -u)" -ne 0 ]; then
  chmod 000 "$STATE/automate/automate-2026-01-01-040001.md" "$PROJ/-x/lp2.jsonl"
  echo 'no block here' > "$STATE/automate/automate-2026-01-01-040003.supervisor-result.md"
  report
  is "skipped and counted" "$RC $(j '.coverage | "\(.run_files) \(.runs) \(.unreadable_run_files) \(.unreadable_result_files) \(.unreadable_transcripts)"')" "0 10 9 1 1 1"
  chmod 644 "$STATE/automate/automate-2026-01-01-040001.md" "$PROJ/-x/lp2.jsonl"
fi

echo "== R10. it always answers =="
mkdir -p "$T/bin" "$T/copy"; for c in bash dirname cat sed; do ln -s "$(command -v $c)" "$T/bin/$c"; done
OUT="$(PATH="$T/bin" bash "$SUT" --json 2>/dev/null)"; is "python3 absent" "$? $(j '[.status, .error, .steps] | @json')" '0 ["error","python3_unavailable",[]]'
cp "$SUT" "$T/copy/"; OUT="$(bash "$T/copy/build-run-steps.sh" --json 2>/dev/null)"; is "report failed" "$? $(j '[.schema_version, .status, .error] | @json')" '0 [1,"error","report_failed"]'
report --nonsense --measure-runs x; is "unknown arguments" "$RC $(j .status)" "0 ok"

echo "== R11. nothing written, no text printed =="
before="$(cd "$T" && find ten ten-projects | sort | cksum)"; report --measure-runs 3
is "same files" "$(cd "$T" && find ten ten-projects | sort | cksum)" "$before"
is "no question or review text" "$(printf '%s' "$OUT" | grep -c 'SECRET')" "0"

echo "== R12. the shipped rules =="
report
is "every step has a rule, a name and a purpose" "$(j '[.steps[] | .rule != null and (.name | length > 0) and (.what_for | length > 0)] | all') $(cat "$T/err")" "true "
is "the limits are named a judgement" "$(j '.rules | "\(.status) \(.limits_are) \(.min_runs)"')" "ok judgement 10"
# unknown_codes <rules file> — its question codes that docs/LANE_GATES.md's table does not have (`X-*` needs one X- row)
unknown_codes() {
  jq -r '.steps[].questions[]' "$1" | while read -r code; do
    case "$code" in *'*') want="| \`${code%\*}" ;; *) want="| \`$code\` |" ;; esac
    grep -q '^|' < <(grep -F -- "$want" "$HERE/../docs/LANE_GATES.md") || printf '%s ' "$code"
  done
}
is "every question code is in docs/LANE_GATES.md" "$(jq '[.steps[].questions[]] | length > 0' "$RULES") $(unknown_codes "$RULES")" "true "
jq '.steps[0].questions += ["SUP-HEAL", "NONE-*"]' "$RULES" > "$T/bad-codes.json"
is "…and one that is not there is named" "$(unknown_codes "$T/bad-codes.json")" "SUP-HEAL NONE-* "

echo; echo "RESULT: $pass passed, $fail failed"
[ "$fail" -eq 0 ]
