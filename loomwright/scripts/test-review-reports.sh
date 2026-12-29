#!/usr/bin/env bash
# test-review-reports.sh — self-tests for the two read-only review reports, build-self-review-misses.sh and
# build-review-rounds.sh (engine: review_reports.py). Every record, ledger row and commit is made up, under one
# `mktemp -d` root. No network, no gh.
#
# Covers (M = misses report, R = rounds report):
#   M1–M9  a pass with later problems, a clean pass, no PR review result, an escalated run, two results naming
#          different PRs, automatic and hand-made ledger rows kept apart, the after-merge states, too few runs,
#          an unreadable file
#   M10    did not run / switched off / not finished / PR review put off are words, never a 0
#   R1–R5  newest row per PR, a merged PR with no row, an automatic row's unknown cause, self-review rounds shown
#          apart, a retracted row
#   R6     number 0 beside a good link, another project's row, a broken line, a group merge, no git history
#   X      months add up to the totals; no free text reaches the output; nothing is written; an empty checkout and
#          a machine without python3 still get one object and exit 0
. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/hermetic-test-env.sh"
set -uo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
MISSES="$HERE/build-self-review-misses.sh"; ROUNDS="$HERE/build-review-rounds.sh"
command -v jq >/dev/null 2>&1 || { echo "test-review-reports: jq required" >&2; exit 1; }
command -v python3 >/dev/null 2>&1 || { echo "test-review-reports: python3 required" >&2; exit 1; }

pass=0; fail=0
ok() { pass=$((pass + 1)); echo "ok   $1"; }
no() { fail=$((fail + 1)); echo "FAIL $1"; }
# is <label> <file> <jq filter> <want, compact JSON>
is() {
  local got; got="$(jq -c "$3" "$2" 2>&1)"
  if [ "$got" = "$4" ]; then ok "$1"; else no "$1: got $got, want $4"; fi
}

ROOT="$(mktemp -d "${TMPDIR:-/tmp}/test-review-reports.XXXXXX")"
trap 'rm -rf "$ROOT"' EXIT
NOW=1767225600                       # 2026-01-01T00:00:00Z
DAY=86400
export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_SYSTEM=/dev/null

# commit <repo> <days before NOW> <subject> [file] — one commit; a file gets one new line
commit() {
  local when=$((NOW - $2 * DAY))
  [ -z "${4:-}" ] || { printf '%s\n' "$3" > "$1/$4"; git -C "$1" add "$4"; }
  GIT_AUTHOR_DATE="@$when +0000" GIT_COMMITTER_DATE="@$when +0000" \
    git -C "$1" -c user.name=t -c user.email=t@example.invalid commit -q --allow-empty -m "$3"
}
# new_repo <dir> — a checkout of the made-up project acme/app
new_repo() {
  mkdir -p "$1/.supervisor/automate" "$1/.supervisor/postmortem"
  git -C "$1" init -q; git -C "$1" symbolic-ref HEAD refs/heads/main
  git -C "$1" remote add origin https://user:hunter2@github.com/Acme/app.git
  echo .supervisor > "$1/.gitignore"; git -C "$1" add .gitignore
}
# mine <repo> <run> <pr|null> <decision> <loop ran> <status>   — a self-review result (indented form)
mine() {
  local url=null; [ "$3" = null ] || url="https://github.com/acme/app/pull/$3"
  printf '```yaml\nSUPERVISOR_RESULT:\n  schema_version: 1\n  task_id: item-%s\n  status: %s\n  pr_url: %s\n  heal_loop_ran: %s\n  heal_decision: %s\n  summary: "SECRET finding text"\n```\n' \
    "$2" "${6:-completed}" "$url" "${5:-true}" "$4" > "$1/.supervisor/automate/$2.supervisor-result.md"
}
# theirs <repo> <run> <pr> <decision> <confirmed> <fixed>      — a PR review result (bullet form)
theirs() {
  printf '## REVIEW_HEAL_RESULT\n- schema_version: 2\n- decision: %s\n- pr_url: "https://github.com/acme/app/pull/%s"\n- findings_validated: %s\n- issues_fixed: %s\n- summary: "SECRET finding text"\n' \
    "$4" "$3" "$5" "$6" > "$1/.supervisor/automate/$2.review-heal-result.md"
}
# row <pr> <ts> <rounds> <self rounds|-> <misses> <causes, comma list> [source] [number] [repo]
row() {
  jq -cn --argjson pr "$1" --arg ts "$2" --argjson r "$3" --arg s "$4" --argjson m "$5" --arg c "$6" \
         --arg src "${7:-}" --argjson n "${8:-$1}" --arg repo "${9:-acme/app}" '
    {schema_version: 1, ts: $ts, repo: $repo, number: $n, review_rounds: $r, self_heal_misses: $m,
     pr_url: "https://github.com/\($repo)/pull/\($pr)", summary: "SECRET finding text",
     categories: [$c | split(",")[] | {class: ., evidence: (if . == "drain_churn" then "until-mergeable drain, decision=ESCALATED, fix_cycles=1" else "SECRET finding text" end)}]}
    + (if $s == "-" then {} else {self_heal_rounds: ($s | tonumber)} end)
    + (if $src == "" then {} else {source: $src} end)
    + (if $src == "automate_drain" then {automate_key: "automate-2025-12-01-000000\u001freq/q/item-\($pr).md\u001furl\u001f\($src)\u001fcomplete"} else {} end)'
}

echo "== one checkout with every case =="
A="$ROOT/a"; new_repo "$A"
commit "$A" 60 "init"
commit "$A" 40 "feat: one (#1)" one.txt
commit "$A" 39 "feat: two (#2)" two.txt
commit "$A" 38 "fix: two again (#50)" two.txt
commit "$A" 37 "feat: three (#3)" three.txt
commit "$A" 36 "Merge lane L4 (req/q/item-4.md) PR #4"
commit "$A" 5 "feat: five (#5)" five.txt
commit "$A" 4 "Revert \"feat: three (#3)\" (#51)"
i=1; for spec in "1 PASS 2 1" "2 PASS 0 0" "3 PASS 1 1" "4 PASS 0 0" "5 PASS 0 0" "6 ESCALATED 3 3"; do
  # shellcheck disable=SC2086
  set -- $spec; run="automate-2025-12-0$i-000000"; i=$((i + 1))
  mine "$A" "$run" "$1" "$2"; theirs "$A" "$run" "$1" READY "$3" "$4"
done
mine "$A" automate-2025-11-01-000000 7 PASS                              # no PR review result
mine "$A" automate-2025-11-02-000000 8 PASS; theirs "$A" automate-2025-11-02-000000 9 READY 4 4   # another PR
mine "$A" automate-2025-11-03-000000 null null false completed           # skipped on purpose
mine "$A" automate-2025-11-04-000000 null null false failed              # stopped before it
mine "$A" automate-2025-11-05-000000 10 null true failed                 # never came to a decision
mine "$A" automate-2025-11-06-000000 11 PASS; theirs "$A" automate-2025-11-06-000000 11 budget_deferred 0 0
printf 'not a result\n' > "$A/.supervisor/automate/automate-2025-11-07-000000.supervisor-result.md"
printf '\377\376\000' > "$A/.supervisor/automate/automate-2025-11-08-000000.review-heal-result.md"
{
  row 1 2025-12-01T00:00:00Z 1 3 1 self_heal_churn,drain_churn automate_drain
  row 2 2025-12-02T00:00:00Z 0 3 0 self_heal_churn automate_drain
  row 3 2025-12-03T00:00:00Z 1 - 0 quality_gap
  row 3 2025-12-04T00:00:00Z 3 - 2 quality_gap,plan_gap                  # the newest row of #3
  row 4 2025-12-04T00:00:00Z 2 0 0 drain_escalation automate_drain 0     # number 0 beside a good link
  row 60 2025-12-05T00:00:00Z 9 - 9 plan_gap                             # retracted below
  row 61 2025-12-05T00:00:00Z 9 - 9 plan_gap "" 61 other/app
  echo '{"broken'
  jq -cn '{schema_version: 1, source: "curation", curation_action: "retract", target_key: "https://github.com/acme/app/pull/60"}'
} > "$A/.supervisor/postmortem/results.jsonl"

snap() { ( cd "$A" && git status --porcelain --ignored; find . "$HERE" -type f -print | env LC_ALL=C sort | while IFS= read -r f; do cksum "$f"; done ); }
before="$(snap)"
m="$ROOT/m.json"; r="$ROOT/r.json"
bash "$MISSES" --json --state-dir "$A/.supervisor" --now "$NOW" > "$m" 2>"$ROOT/m.err" & p1=$!
bash "$ROUNDS" --json --state-dir "$A/.supervisor" --now "$NOW" > "$r" 2>"$ROOT/r.err" & p2=$!
wait "$p1"; rc1=$?; wait "$p2"; rc2=$?
[ "$rc1$rc2" = 00 ] && ok "X  both exit 0" || no "X  exit codes $rc1 $rc2"
[ ! -s "$ROOT/m.err" ] && [ ! -s "$ROOT/r.err" ] && ok "X  nothing on stderr" || no "X  stderr: $(cat "$ROOT/m.err" "$ROOT/r.err")"
[ "$before" = "$(snap)" ] && ok "X  nothing in the checkout or the plugin's scripts folder changed" || no "X  a file changed"

one() { printf '.run_list[] | select(.pr == %s) | %s' "$1" "$2"; }
is "M1 a pass with 2 confirmed problems is 1 run and 2 problems" "$m" "$(one 1 '[.self_review, .pr_review, .confirmed, .fixed]')" '["pass","ran",2,1]'
is "M1 totals: 2 of 5 passes had a later problem, 3 confirmed, 2 fixed" "$m" '.passed | [.runs, .runs_with_later_problem, .problems_confirmed, .problems_fixed]' '[5,2,3,2]'
is "M2 a clean pass has no later problem" "$m" "$(one 2 '[.pr_review, .confirmed]')" '["ran",0]'
is "M3 no PR review result is no_data with no count" "$m" "$(one 7 '[.pr_review, .confirmed, .fixed]')" '["no_data",null,null]'
is "M3 it is left out of the runs behind the share, and counted" "$m" '[.passed.no_data, .passed.not_run]' '[2,1]'
is "M4 an escalated run is a known leftover, never a miss" "$m" '.escalated | [.meaning, .runs, .runs_with_later_problem, .problems_confirmed]' '["known_leftovers",1,1,3]'
is "M5 results naming different PRs are not joined" "$m" "[($(one 8 .pr_review)), .runs.unmatched]" '["unmatched",1]'
is "M6 ledger: hand-made and automatic apart, retracted and other projects out" "$m" '.ledger | [.hand_made.prs, .hand_made.misses, .automatic.prs, .automatic.misses]' '[1,2,3,1]'
is "M7 inside its 14 days a PR is pending" "$m" "$(one 5 .after_merge)" '"pending"'
is "M7 a later fix to the same lines" "$m" "$(one 2 .after_merge)" '"followed_by_fix"'
is "M7 neither, group-merged, not merged" "$m" "[($(one 1 .after_merge)), ($(one 4 .after_merge)), ($(one 6 .after_merge))]" '["neither","merged_in_group","not_merged_here"]'
is "M7 a revert after the window does not count" "$m" "$(one 3 .after_merge)" '"neither"'
is "M7 the totals say so, and too few are settled" "$m" '.passed.after_merge | [.state, .settled, .reverted, .followed_by_fix, .neither, .pending, .no_data.merged_in_group]' '["not_enough_runs",3,0,1,2,1,1]'
is "M8 below 10 passes there is no share" "$m" '.passed | [.state, .runs, .share_percent]' '["not_enough_runs",5,null]'
is "M9 two unreadable files are skipped and counted" "$m" '.runs.unreadable_files' '2'
is "M10 did not run, switched off and not finished each have a word" "$m" '.self_review' '{"pass":8,"escalated":1,"not_run":1,"switched_off":1,"not_finished":1}'
is "M10 a PR review the budget put off did not run" "$m" "$(one 11 '[.pr_review, .confirmed]')" '["not_run",null]'
is "X  misses: the months add up" "$m" '[([.by_month[].passed.runs] | add), ([.by_month[].passed.no_data] | add)] == [.passed.runs, .passed.no_data]' true
is "X  misses: the id is the hashed record path the feature scorecard uses" "$m" "$(one 1 .id)" \
  "\"$(printf 'automate/automate-2025-12-01-000000.supervisor-result.md' | python3 -c 'import hashlib,sys; print(hashlib.sha256(sys.stdin.buffer.read()).hexdigest()[:12])')\""

rr() { printf '.pr_list[] | select(.pr == %s) | %s' "$1" "$2"; }
is "R1 two rows for one PR count once, by the newest" "$r" "[($(rr 3 .rounds)), .records.prs]" '[3,4]'
is "R2 a merged PR with no row is no_data, never 0 rounds" "$r" '[.merged.prs, .merged.with_record, .merged.no_data, .merged_without_record, .rounds.zero]' '[7,4,3,[5,50,51],1]'
is "R3 an automatic row's rounds have no known cause" "$r" '.causes | [.rounds_with_cause, .cause_unknown, .by_cause.quality_gap, .by_cause.plan_gap, .by_cause.execution_bug]' '[2,4,1,1,0]'
is "R3 too few known causes name no most common one" "$r" '[.causes.state, .causes.most_common, .rounds.average]' '["not_enough_runs",null,null]'
is "R4 3 self-review rounds and 0 PR review rounds stay apart" "$r" "$(rr 2 '[.rounds, .self_rounds]')" '[0,3]'
is "R4 totals apart; a row without the count is no_data" "$r" '[.rounds.total, .self_review_rounds.total, .self_review_rounds.no_data]' '[6,6,1]'
is "R5 a retracted row is left out" "$r" '[.records.retracted_rows, ([.pr_list[].pr] | index(60))]' '[1,null]'
is "R6 the link wins over number 0" "$r" "$(rr 4 '[.rounds, .merged, .item]')" '[2,true,"item-4"]'
is "R6 other projects and broken lines are counted, not shown" "$r" '[.records.other_project_rows, .records.unreadable_rows]' '[1,1]'
is "R6 a PR merged inside a group counts as merged" "$r" '.merged.merged_in_group' 1
is "R6 escalated: read from automatic rows only" "$r" '.escalated | [.prs, .escalated, .no_data]' '[3,2,1]'
is "X  rounds: the months add up" "$r" '[([.by_month[].merged.prs] | add), ([.by_month[].rounds.total | values] | add), ([.by_month[].rounds.prs] | add)] == [.merged.prs, .rounds.total, .rounds.prs]' true
is "X  both name the project, without the credential in the remote" "$r" .project '"acme/app"'
if grep -E 'SECRET|hunter2|req/q' "$m" "$r" >/dev/null; then no "X  free text, a path or a credential reached the output"; else ok "X  no free text, path or credential in the output"; fi

echo "== enough runs =="
B="$ROOT/b"; new_repo "$B"; commit "$B" 1 init
i=0; while [ "$i" -lt 10 ]; do
  mine "$B" "automate-2025-12-01-00000$i" "$((i + 1))" PASS; theirs "$B" "automate-2025-12-01-00000$i" "$((i + 1))" READY "$((i < 4 ? 1 : 0))" 0
  row "$((i + 1))" 2025-12-01T00:00:00Z 1 - 0 "$([ "$i" -lt 6 ] && echo execution_bug || echo plan_gap)"; i=$((i + 1))
done > "$B/.supervisor/postmortem/results.jsonl"
bash "$MISSES" --state-dir "$B/.supervisor" --now "$NOW" > "$m"; bash "$ROUNDS" --state-dir "$B/.supervisor" --now "$NOW" > "$r"
is "M8 at 10 passes the share is given" "$m" '.passed | [.state, .runs, .share_percent]' '["ok",10,40]'
is "R3 at 10 known causes the most common one is named" "$r" '[.causes.state, .causes.most_common, (.rounds.average == 1)]' '["ok",["execution_bug"],true]'
is "R2 no PR is on this history: no_data, not 0 of 0" "$r" '[.merged.state, .records.not_merged_here]' '["no_data",10]'

echo "== nothing to read =="
C="$ROOT/c"; mkdir -p "$C/.supervisor"
bash "$MISSES" --state-dir "$C/.supervisor" > "$m"; bash "$ROUNDS" --state-dir "$C/.supervisor" > "$r"
is "X  misses on an empty checkout" "$m" '[.status, .passed.state, .passed.runs_with_later_problem, .ledger.automatic.misses, .run_list]' '["no_data","no_data",null,null,[]]'
is "R6 rounds with no git history" "$r" '[.status, .history.state, .merged.prs, .rounds.zero, .causes.by_cause]' '["no_data","no_data",null,null,null]'
mkdir "$ROOT/bin"; for t in bash dirname env; do ln -s "$(command -v "$t")" "$ROOT/bin/$t"; done
PATH="$ROOT/bin" bash "$MISSES" --state-dir "$C/.supervisor" > "$m" 2>/dev/null; rc=$?
[ "$rc" = 0 ] && is "X  without python3: one object, exit 0" "$m" . '{"schema_version":1,"status":"unreadable"}' || no "X  without python3: exit $rc"

echo "test-review-reports: $pass passed, $fail failed"
[ "$fail" -eq 0 ]
