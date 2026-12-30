#!/usr/bin/env bash
. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/hermetic-test-env.sh"
# test-reviewer-score.sh — self-tests for reviewer-score.sh (scores of the two self-heal reviewers).
# Exit 0 = all pass, 1 = any failure. Fixtures only: no model call, no provider CLI, no network.
#
#   1  one finding each plus one both raised: the right reviewer for each, the third shared (+ mutation control)
#   2  a refuted finding counts as refuted for its reviewer and never as fixed
#   3  a second reviewer that did not run: the reason is shown, the report leaves the round out, never a 0
#   4  a problem seen again in a later round counts once; the last sighting decides; a repeated record is one
#   5  no usage reported ⇒ tokens unknown, everywhere
#   6  Claude as second reviewer: tokens, time and model from the ledger and transcript; ambiguity ⇒ unknown
#   7  multi-voter off: only the multi-voter steps name the script, and the reads create nothing
#   8  a record that cannot be written exits 0 with one line; bad input writes nothing
#   9  the minimum of 10 runs, both verdicts, providers kept apart
#  10  matching: one to one, closest first, the edge of the window, no line number
# 10b  the closing sentence of the run table, each remaining wording
#  11  local only: no description on disk, git-ignored, never published by meta-sync
#  12  no data, off and unreadable are told apart and none reads as 0
#  13  by PR: each state's words, two runs of one PR, input that is not a list, nothing written
#  14  the reads find a parallel lane's records, in its clone and in its salvage copy, and count a copy once

set -uo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SCRIPT="$HERE/reviewer-score.sh"
PLUGIN="$(cd "$HERE/.." && pwd)"
TMP="$(mktemp -d "${TMPDIR:-/tmp}/test-reviewer-score.XXXXXX")"
trap 'chmod -R u+rwx "$TMP" 2>/dev/null; rm -rf "$TMP"' EXIT
export HOME="$TMP/home"; mkdir -p "$HOME"
export LOOMWRIGHT_CC_PROJECTS_DIR="$TMP/projects"

pass=0; fail=0
ok() { echo "  ok: $1"; pass=$((pass+1)); }
no() { echo "  FAIL: $1"; fail=$((fail+1)); }
eq() { if [ "$2" = "$3" ]; then ok "$1"; else no "$1 — want [$2], got [$3]"; fi; }
has() { if grep -qF -- "$2" <<<"$3"; then ok "$1"; else no "$1 — [$2] not in: $3"; fi; }
hasnt() { if grep -qF -- "$2" <<<"$3"; then no "$1 — [$2] is in the output"; else ok "$1"; fi; }

N=0
fresh() { N=$((N+1)); R="$TMP/root$N"; mkdir -p "$R"; }
# f FILE LINE DESCRIPTION VERDICT FIXED — one finding
f() { jq -cn --arg f "$1" --argjson l "$2" --arg d "$3" --arg v "$4" --argjson x "$5" '{file:$f,line:$l,severity:"HIGH",description:$d,verdict:$v,fixed:$x}'; }
arr() { if [ $# -eq 0 ]; then echo '[]'; else printf '%s\n' "$@" | jq -cs .; fi; }
# rec RUN ITERATION FIRST_FINDINGS SECOND_OBJECT [record args…]
rec() {
  local run="$1" it="$2" a="$3" b="$4"; shift 4
  jq -cn --arg r "$run" --argjson i "$it" --argjson a "$a" --argjson b "$b" \
    '{run_id:$r, pr:7, iteration:$i, reviewed_sha:"sha\($i)", started_at:"2026-01-01T10:00:00Z", ended_at:"2026-01-01T10:10:00Z",
      first:{ran:true,findings:$a}, second:$b}' | bash "$SCRIPT" record --root "$R" "$@"
}
ran() { jq -cn --argjson f "$1" --arg m "${2:-model-a}" --arg p "${3:-claude}" '{ran:true,provider:$p,model:$m,findings:$f}'; }
runj() { bash "$SCRIPT" run --run-id "$1" --root "$R" --json; }
repj() { bash "$SCRIPT" report --root "$R" --json; }
q() { jq -c "$2" <<<"$1"; }
FIRST='.reviewers[0]'; SECOND='.reviewers[1]'

echo "== 1 =="
fresh
A="$(arr "$(f a.sh 10 'only first' survived true)" "$(f c.sh 30 'first words' survived true)")"
B="$(arr "$(f b.sh 20 'only second' survived true)" "$(f ./c.sh 33 'quite other words' survived true)")"
rec r1 1 "$A" "$(ran "$B")"
J="$(runj r1)"
eq "1 first: raised 2, one of them its own" '[2,1]' "$(q "$J" "[$FIRST.raised,$FIRST.only_this_reviewer]")"
eq "1 second: raised 2, one of them its own, survived and fixed" '[2,1,1]' "$(q "$J" "[$SECOND.raised,$SECOND.only_this_reviewer,$SECOND.only_survived_and_fixed]")"
eq "1 the record names the reviewer and marks only the third as shared" \
  '[["first","a.sh",false],["first","c.sh",true],["second","b.sh",false],["second","c.sh",true]]' \
  "$(jq -cs '[.[] | .role as $r | .findings[] | [$r, .file, .shared]]' "$R/.supervisor/reviewer-scores/r1.jsonl")"
has "1 the sentence says what the second one added" "The second reviewer added 1 problem that only it raised" "$(bash "$SCRIPT" run --run-id r1 --root "$R")"
# Mutation control: with no line window the shared problem must stop being shared.
mkdir -p "$TMP/mut/scripts"; sed 's/^LINE_WINDOW=5$/LINE_WINDOW=0/' "$SCRIPT" > "$TMP/mut/scripts/reviewer-score.sh"
if cmp -s "$SCRIPT" "$TMP/mut/scripts/reviewer-score.sh"; then no "1 mutant equals the original"
else eq "1 mutant (window 0) counts the shared problem apart" 2 "$(bash "$TMP/mut/scripts/reviewer-score.sh" run --run-id r1 --root "$R" --json | jq "$SECOND.only_this_reviewer")"; fi

echo "== 2 =="
fresh
rec r1 1 "$(arr "$(f a.sh 10 x refuted true)")" "$(ran "$(arr "$(f b.sh 20 y survived true)" "$(f d.sh 5 z refuted true)" "$(f e.sh 5 w bogus false)")")"
J="$(runj r1)"
eq "2 first: refuted 1, fixed 0" '[1,1,0,0]' "$(q "$J" "[$FIRST.raised,$FIRST.refuted,$FIRST.survived,$FIRST.fixed]")"
eq "2 second: one survived, one refuted, an unknown verdict reads not_checked, one fixed" '[3,1,1,1,1]' \
  "$(q "$J" "[$SECOND.raised,$SECOND.survived,$SECOND.refuted,$SECOND.not_checked,$SECOND.fixed]")"

echo "== 3 =="
fresh
A="$(arr "$(f a.sh 10 x survived true)")"
for s in provider_unavailable provider_not_granted lens_unparseable; do
  jq -n --arg s "$s" '{lens_status:$s,provider:"grok",model:"m1",issues:[],cost:"unknown",usage:"unknown"}' > "$TMP/lens.json"
  # stdin claims it ran and found something: the answer file wins.
  rec "$s" 1 "$A" "$(ran "$A")" --second-out "$TMP/lens.json"
  T="$(bash "$SCRIPT" run --run-id "$s" --root "$R")"
  has "3 $s: the table says did not run" "| Second: grok (m1) | did not run |" "$T"
  has "3 $s: the sentence gives the reason" "The second reviewer did not run: " "$T"; has "3 $s: and its code" "\`$s\`" "$T"
  eq "3 $s: figures are unknown, never 0" '["unknown","unknown","unknown"]' "$(q "$(runj "$s")" "[$SECOND.raised,$SECOND.tokens.total,$FIRST.only_this_reviewer]")"
done
rec nofile 1 "$A" '{"ran":true,"findings":[]}' --second-out "$TMP/absent.json"
eq "3 a missing answer file is did not run" '{"no_result_file":1}' "$(q "$(runj nofile)" "$SECOND.did_not_run_reasons")"
rec err 1 "$A" '{"ran":false,"reason":"Some / free text"}'
eq "3 a free-text reason is not stored" '{"not_given":1}' "$(q "$(runj err)" "$SECOND.did_not_run_reasons")"
J="$(repj)"
eq "3 report: five runs, none compared" '{"recorded":5,"both_ran":0,"second_did_not_run":5}' "$(q "$J" .runs)"
eq "3 report: no row has a count" '["unknown"]' "$(q "$J" '[.reviewers[].raised] | unique')"
# A run with one round of each kind: only the round where both ran feeds the report.
fresh
rec mix 1 "$A" "$(ran "$(arr "$(f b.sh 1 y survived true)")")"
rec mix 2 "$(arr "$(f z.sh 90 late survived true)")" '{"ran":false,"reason":"task_error"}'
J="$(repj)"
eq "3 report: first counts its both-ran round only" 1 "$(q "$J" '.reviewers[] | select(.role=="first") | .raised')"
eq "3 report: average over the one compared run" 1 "$(q "$J" '.reviewers[] | select(.role=="first") | .average_per_run.raised')"
eq "3 report: the round without a second reviewer is counted as such" '{"recorded":2,"both_ran":1,"second_did_not_run":1}' "$(q "$J" .rounds)"
eq "3 run view: first shows both of its rounds" 2 "$(q "$(runj mix)" "$FIRST.raised")"
has "3 run view: names the round it missed" "It did not run in 1 of 2 rounds: it stopped with an error" "$(bash "$SCRIPT" run --run-id mix --root "$R")"

echo "== 4 =="
fresh
rec r1 1 '[]' "$(ran "$(arr "$(f a.sh 10 x survived true)" "$(f b.sh 5 'same words' survived true)")")"
rec r1 2 '[]' "$(ran "$(arr "$(f a.sh 12 'x again' survived false)" "$(f b.sh 400 'Same   words' survived true)")")"
J="$(runj r1)"
eq "4 two problems seen twice are two" 2 "$(q "$J" "$SECOND.raised")"
eq "4 raised again and left open is not fixed" 1 "$(q "$J" "$SECOND.fixed")"
rec r1 2 '[]' "$(ran "$(arr "$(f a.sh 12 'x again' survived true)")")"
J="$(runj r1)"
eq "4 a repeated record of a round replaces it" '[2,2]' "$(q "$J" "[.rounds,$SECOND.fixed]")"
rec r1 3 "$(arr "$(f a.sh 11 'first sees it late' survived true)")" "$(ran '[]')"
eq "4 a problem the first raises later is no longer only the second's" 1 "$(q "$(runj r1)" "$SECOND.only_this_reviewer")"

echo "== 5 =="
fresh
echo '{"lens_status":"ok","provider":"grok","model":"m1","issues":[],"cost":"unknown","usage":"unknown"}' > "$TMP/lens.json"
rec r1 1 '[]' '{"findings":[]}' --second-out "$TMP/lens.json"
eq "5 no usage: unknown" '"unknown"' "$(q "$(runj r1)" "$SECOND.tokens.total")"
eq "5 no usage: unknown in the report" '["unknown"]' "$(q "$(repj)" '[.reviewers[].tokens.total] | unique')"
eq "5 a reviewer that ran and found nothing is a real 0" 0 "$(q "$(runj r1)" "$SECOND.raised")"
echo '{"lens_status":"ok","provider":"grok","model":"m1","issues":[],"usage":{"model":"m1-build","input_tokens":100,"output_tokens":5,"total_tokens":105}}' > "$TMP/lens.json"
rec r1 2 '[]' '{"findings":[]}' --second-out "$TMP/lens.json"
eq "5 the model that ran wins over the one asked for" '["m1","m1-build"]' "$(q "$(runj r1)" "[$SECOND.providers[].model]")"
has "5 a partial total says so" "105 (1 of 2 rounds)" "$(bash "$SCRIPT" run --run-id r1 --root "$R")"

echo "== 6 =="
fresh
mkdir -p "$R/.supervisor/logs" "$LOOMWRIGHT_CC_PROJECTS_DIR/p/cc1/subagents"
led() { # AGENT ID TS INPUT OUTPUT PROXY
  jq -cn --arg a "$1" --arg i "$2" --arg t "$3" --argjson n "$4" --argjson o "$5" --argjson p "$6" \
    '{event:"token_ledger",cc_session_id:"cc1",agent_type:"loomwright:loomwright:\($a)",agent_id:$i,ts:$t,proxy:$p}
     + (if $p then {} else {input_tokens:$n,output_tokens:$o,cache_read_input_tokens:1000,cache_creation_input_tokens:10} end)' >> "$R/.supervisor/logs/r1.jsonl"; }
led code-reviewer aaa 2026-01-01T10:04:00Z 50 5 false
led red-team-reviewer bbb 2026-01-01T10:06:00Z 60 6 false
led red-team-reviewer bbb 2026-01-01T10:07:00Z 40 4 false
led red-team-reviewer later 2026-01-01T11:00:00Z 9 9 false
echo '{"type":"assistant","message":{"model":"claude-x"}}' > "$LOOMWRIGHT_CC_PROJECTS_DIR/p/cc1/subagents/agent-bbb.jsonl"
rec r1 1 '[]' '{"ran":true,"findings":[]}'
J="$(runj r1)"
eq "6 Claude's tokens, summed over the agent's own stops" '[1065,2130]' "$(q "$J" "[$FIRST.tokens.total,$SECOND.tokens.total]")"
eq "6 time runs to each reviewer's own end" '[240,420]' "$(q "$J" "[$FIRST.seconds.total,$SECOND.seconds.total]")"
eq "6 the model comes from the transcript, unknown without one" '["unknown","claude-x"]' "$(q "$J" "[$FIRST.providers[0].model,$SECOND.providers[0].model]")"
led code-reviewer other 2026-01-01T10:05:00Z 1 1 false
led red-team-reviewer bbb 2026-01-01T10:08:00Z 0 0 true
rec r1 2 '[]' '{"ran":true,"findings":[]}'
eq "6 two agents of a type, or a size stand-in, read unknown" '["unknown","unknown"]' \
  "$(jq -cs '[.[2:][].tokens]' "$R/.supervisor/reviewer-scores/r1.jsonl")"

echo "== 7 =="
hits="$(cd "$PLUGIN" && grep -rl 'reviewer-score\.sh' agents commands skills hooks | env LC_ALL=C sort | tr '\n' ' ')"
eq "7 only the multi-voter doc and the completion tail name the script" "skills/self-heal-advisory/completion-tail.md skills/self-heal-advisory/multi-voter.md " "$hits"
eq "7 the completion-tail step runs with multi-voter on only" 1 \
  "$(grep 'reviewer-score\.sh' "$PLUGIN/skills/self-heal-advisory/completion-tail.md" | grep -c 'MULTI_VOTER_HEAL == true. only; otherwise skip')"
fresh; bash "$SCRIPT" run --run-id r1 --root "$R" >/dev/null; bash "$SCRIPT" report --root "$R" >/dev/null; repj >/dev/null
eq "7 reading creates nothing" "" "$(ls -A "$R")"

echo "== 8 =="
fresh; mkdir -p "$R/.supervisor"; : > "$R/.supervisor/reviewer-scores"
E="$(rec r1 1 '[]' "$(ran '[]')" 2>&1)"; rc=$?
eq "8 an unusable folder: exit 0" 0 "$rc"; eq "8 and one line" 1 "$(grep -c '^reviewer_score_record_failed: ' <<<"$E")"
fresh
for bad in '' 'not json' '{}' '[]' '{"run_id":"../x","iteration":1,"first":{},"second":{}}' '{"run_id":"r","iteration":0,"first":{},"second":{}}'; do
  E="$(printf '%s' "$bad" | bash "$SCRIPT" record --root "$R" 2>&1)"; rc=$?
  eq "8 refused [$bad]: exit 0, one line, nothing written" "0 1 " "$rc $(grep -c '^reviewer_score_record_failed: ' <<<"$E") $(ls -A "$R")"
done
E="$(rec r1 1 '[]' "$(ran '[]')" --bogus 2>&1)"; eq "8 an unknown argument still exits 0" 0 "$?"
E="$(printf '{}' | JQ=no-such-jq bash "$SCRIPT" record --root "$R" 2>&1)"; eq "8 without jq still exits 0" 0 "$?"
has "8 report without jq is an error object" '"error":"jq not found"' "$(JQ=no-such-jq bash "$SCRIPT" report --json --root "$R")"

echo "== 9 =="
fresh
i=1; while [ $i -le 9 ]; do rec "run$i" 1 '[]' "$(ran "$(arr "$(f a.sh 10 x survived true)")")"; i=$((i+1)); done
rec skipped 1 '[]' '{"ran":false,"reason":"provider_unavailable"}'
J="$(repj)"
eq "9 nine compared runs and one without a second reviewer: no verdict" '["not_enough_runs",9,10,null]' "$(q "$J" '[.verdict.status,.verdict.runs,.verdict.min_runs,.verdict.runs_with_added_problems]')"
has "9 and the text says so" "Not enough runs yet" "$(bash "$SCRIPT" report --root "$R")"
rec run10 1 '[]' "$(ran '[]')"
J="$(repj)"
eq "9 the tenth gives one" '["added_problems",10,9]' "$(q "$J" '[.verdict.status,.verdict.runs,.verdict.runs_with_added_problems]')"
eq "9 average per run" 0.9 "$(q "$J" '.reviewers[] | select(.role=="second" and .runs==10) | .average_per_run.only_survived_and_fixed')"
rec other 1 '[]' "$(ran '[]' m1 grok)"
eq "9 another provider has its own row and its own minimum" '[["claude",10,"added_problems"],["grok",1,"not_enough_runs"]]' \
  "$(q "$(repj)" '[.reviewers[] | select(.role=="second" and .runs>0) | [.provider,.runs,.verdict.status]] | sort')"
fresh
i=1; while [ $i -le 10 ]; do rec "run$i" 1 '[]' "$(ran "$(arr "$(f a.sh 10 x refuted false)")")"; i=$((i+1)); done
eq "9 ten runs of refuted findings add nothing" '"added_nothing"' "$(q "$(repj)" .verdict.status)"

echo "== 10 =="
only2() { fresh; rec r1 1 "$1" "$(ran "$2")"; q "$(runj r1)" "$SECOND.only_this_reviewer"; }
eq "10 five lines apart is the same problem" 0 "$(only2 "$(arr "$(f a 10 x survived true)")" "$(arr "$(f a 15 y survived true)")")"
eq "10 six lines apart is not" 1 "$(only2 "$(arr "$(f a 10 x survived true)")" "$(arr "$(f a 16 y survived true)")")"
eq "10 the same line in another file is not" 1 "$(only2 "$(arr "$(f a 10 x survived true)")" "$(arr "$(f b 10 x survived true)")")"
eq "10 one finding cannot match two" 1 "$(only2 "$(arr "$(f a 10 x survived true)")" "$(arr "$(f a 11 y survived true)" "$(f a 12 z survived true)")")"
eq "10 the closest pair is taken first, whatever the order" 0 \
  "$(only2 "$(arr "$(f a 8 p survived true)" "$(f a 14 q survived true)")" "$(arr "$(f a 11 y survived true)" "$(f a 14 z survived true)")")"
eq "10 no line number: other words are two problems" 1 "$(only2 "$(arr "$(f a null x survived true)")" "$(arr "$(f a null y survived true)")")"
eq "10 no line number: the same words are one" 0 "$(only2 "$(arr "$(f a null x survived true)")" "$(arr "$(f a null X survived true)")")"

echo "== 10b =="
# The run table's closing sentence, one case per wording not covered in 1 and 3.
last() { bash "$SCRIPT" run --run-id "$1" --root "$R"; }
fresh
rec apart 1 "$(arr "$(f a 10 x survived true)")" '{"ran":false,"reason":"task_error"}'
jq -cn --argjson b "$(arr "$(f b 20 y survived true)")" '{run_id:"apart",pr:7,iteration:2,reviewed_sha:"sha2",
  first:{ran:false,reason:"task_error"}, second:{ran:true,findings:$b}}' | bash "$SCRIPT" record --root "$R"
T="$(last apart)"
has "10b never in the same round: not compared" "The two reviewers never ran in the same round, so they cannot be compared." "$T"
hasnt "10b never in the same round: no claim that it added something" "The second reviewer added" "$T"
rec refuted 1 '[]' "$(ran "$(arr "$(f b 20 y refuted false)" "$(f c 20 z survived false)")")"
T="$(last refuted)"
has "10b its own problems, none survived and fixed" "The second reviewer raised 2 problems the first did not, but none of them both survived the check and was fixed." "$T"
hasnt "10b and no claim that it added something" "The second reviewer added" "$T"
rec same 1 "$(arr "$(f a 10 x survived true)")" "$(ran "$(arr "$(f a 11 y survived true)")")"
has "10b only shared problems: it added nothing" "The second reviewer added nothing the first did not also raise." "$(last same)"

echo "== 11 =="
fresh
G() { git -C "$R" -c user.name=t -c user.email=t@example.invalid -c commit.gpgsign=false "$@"; }
git init -q --bare "$TMP/origin.git"; git -c init.defaultBranch=main init -q "$R"; cp "$PLUGIN/../.gitignore" "$R/.gitignore"
G add .gitignore; G commit -q -m init; G branch -M main; G remote add origin "$TMP/origin.git"; G push -q origin main
export GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@example.invalid GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@example.invalid
rec r1 1 "$(arr "$(f a.sh 1 'SECRETPROSE quoted code' survived true)")" "$(ran '[]')"
mkdir -p "$R/.supervisor/requirements/q"; echo "# x" > "$R/.supervisor/requirements/q/x.md"
hasnt "11 the description is never stored" SECRETPROSE "$(cat "$R/.supervisor/reviewer-scores/r1.jsonl")"
eq "11 git ignores the record" "" "$(G status --porcelain)"
MB=loomwright-meta
bash "$HERE/meta-sync.sh" init --root "$R" --branch "$MB" --allow-branch-mismatch >/dev/null 2>&1
O="$(bash "$HERE/meta-sync.sh" push --root "$R" --branch "$MB" --allow-branch-mismatch 2>&1)"
P="$(git --git-dir="$TMP/origin.git" ls-tree -r --name-only "$MB" 2>/dev/null)"
has "11 control: the push did publish run history ($O)" ".supervisor/requirements/q/x.md" "$P"
hasnt "11 branch mode does not publish the record" reviewer-scores "$P"
hasnt "11 nor does the code branch" reviewer-scores "$(git --git-dir="$TMP/origin.git" ls-tree -r --name-only main)"

echo "== 12 =="
fresh
J="$(repj)"
eq "12 no data: said so, and no figure is a number" '["no_data","off","unknown","unknown","no_data",[]]' "$(q "$J" '[.status,.setting,.runs.recorded,.rounds.both_ran,.verdict.status,.reviewers]')"
has "12 the text says no data and switched off" "switched off" "$(bash "$SCRIPT" report --root "$R")"
mkdir -p "$R/.supervisor/reviewer-scores"; echo '{"multi_voter_heal":true}' > "$R/.supervisor/config.json"
eq "12 switched on" '"on"' "$(q "$(repj)" .setting)"
echo 'nonsense' > "$R/.supervisor/config.json"; eq "12 a config that cannot be read is unknown" '"unknown"' "$(q "$(repj)" .setting)"
printf 'torn {' > "$R/.supervisor/reviewer-scores/a.jsonl"
eq "12 only broken records: unreadable, not no data" '["unreadable",1,"unknown"]' "$(q "$(repj)" '[.status,.skipped_records,.runs.recorded]')"
rec b 1 '[]' "$(ran '[]')"
eq "12 a torn line costs only itself" '["ok",1,1]' "$(q "$(repj)" '[.status,.skipped_records,.runs.recorded]')"
eq "12 a run nobody recorded" "Reviewer scores: no data was recorded for this run." "$(bash "$SCRIPT" run --run-id nope --root "$R")"

echo "== 13 =="
# prrec PR RUN FIRST_FINDINGS SECOND_OBJECT
prrec() {
  jq -cn --argjson p "$1" --arg r "$2" --argjson a "$3" --argjson b "$4" '{run_id:$r, pr:$p, iteration:1, first:{ran:true,findings:$a}, second:$b}' \
    | bash "$SCRIPT" record --root "$R"
}
prs() { bash "$SCRIPT" prs "$1" --root "$R" --json; }
fresh
eq "13 nothing recorded: no data, and no figure is a number" '["ok",[7,"no_data","No data","unknown","unknown",[]]]' "$(q "$(prs 7)" '[.status,(.prs[0]|[.pr,.status,.line,.runs,.rounds,.reviewers])]')"
eq "13 the read created nothing" "" "$(ls -A "$R")"
prrec 1 a "$(arr "$(f a 10 x survived true)")" "$(ran "$(arr "$(f b 20 y survived true)" "$(f c 20 z survived true)")")"
prrec 2 b "$(arr "$(f a 10 x survived true)")" '{"ran":false,"reason":"task_error"}'
prrec 3 c '[]' "$(ran "$(arr "$(f b 20 y refuted false)")")"
prrec 4 d "$(arr "$(f a 10 x survived true)")" "$(ran "$(arr "$(f a 11 y survived true)")")"
J="$(prs 4,1,2,3,9,1)"
eq "13 one row per PR asked for, in that order, a repeat once" '[4,1,2,3,9]' "$(q "$J" '[.prs[].pr]')"
eq "13 each state in words" '["The second one added nothing","The second one added 2 problems","One reviewer; the second did not run","The second one raised 1 problem of its own, none held up and fixed","No data"]' "$(q "$J" '[.prs[].line]')"
eq "13 a reviewer that did not run has no figures" '["one_reviewer",0,"unknown","unknown",{"task_error":1}]' "$(q "$J" '.prs[2]|[.status,.reviewers[1].rounds_ran,.reviewers[1].raised,.reviewers[1].tokens.total,.reviewers[1].did_not_run_reasons]')"
has "13 with the reason in words" "The second reviewer did not run: it stopped with an error (task_error)." "$(q "$J" '.prs[2].text')"
eq "13 the row is the run's own table" "$(q "$(runj a)" '.reviewers')" "$(q "$J" '.prs[1].reviewers')"
prrec 1 a2 '[]' "$(ran "$(arr "$(f b 21 y survived true)")")"
eq "13 two runs of one PR: both rounds, a problem both saw once" '[2,2,2]' "$(q "$(prs 1)" '.prs[0]|[.runs,.rounds,.reviewers[1].only_survived_and_fixed]')"
jq -cn '{run_id:"e",pr:5,iteration:1,first:{ran:false,reason:"task_error"},second:{ran:true,findings:[]}}' | bash "$SCRIPT" record --root "$R"
prrec 5 e2 '[]' '{"ran":false,"reason":"task_error"}'
eq "13 two that never ran together are not compared" '["not_compared","The two cannot be compared"]' "$(q "$(prs 5)" '.prs[0]|[.status,.line]')"
for bad in '<prs>' '' 'x' '1,' '0' '1 2' 'https://example.invalid/pull/1'; do
  J="$(prs "$bad")"; eq "13 input [$bad]: unknown with a reason, exit 0" '0 ["unknown",true,[]]' "$? $(q "$J" '[.status,(.reason|length>0),.prs]')"
done
eq "13 more PRs than one call takes" '["unknown",[]]' "$(q "$(prs "$(seq -s, 1 101 | sed 's/,$//')")" '[.status,.prs]')"
printf 'torn {' > "$R/.supervisor/reviewer-scores/zz.jsonl"
eq "13 with a broken record, a PR not found is not known, not no data" '["unknown","Not known","added_problems"]' "$(q "$(prs 9,1)" '[.prs[0].status,.prs[0].line,.prs[1].status]')"

echo "== 14 =="
fresh; MAIN="$R"
prrec 1 main '[]' "$(ran '[]')"
R="$MAIN-lanes/automate-x/L1"; mkdir -p "$R"; prrec 2 lane1 '[]' "$(ran "$(arr "$(f b 20 y survived true)")")"
R="$TMP/gone"; mkdir -p "$R"; prrec 3 lane2 '[]' "$(ran "$(arr "$(f b 20 y survived true)")")"
S="$MAIN-lanes/automate-x/salvage/L2-removed-20260101T000000Z-1/supervisor"; mkdir -p "$S"; cp -R "$R/.supervisor/reviewer-scores" "$S/"
R="$MAIN"
eq "14 a live lane and a removed one are both found by PR" '["added_nothing","added_problems","added_problems"]' "$(q "$(prs 1,2,3)" '[.prs[].status]')"
eq "14 and both count in the report" '[3,3]' "$(q "$(repj)" '[.runs.recorded,.runs.both_ran]')"
eq "14 and one run is found by its id" '"ok"' "$(q "$(runj lane2)" .status)"
cp "$S/reviewer-scores/lane2.jsonl" "$R/.supervisor/reviewer-scores/"
eq "14 the same record in two places counts once" '[3,1]' "$(jq -cn --argjson a "$(repj)" --argjson b "$(prs 3)" '[$a.runs.recorded,$b.prs[0].rounds]')"
R="$MAIN-lanes/automate-x/L1"; eq "14 a lane reads only its own" '[1,"no_data"]' "$(jq -cn --argjson a "$(repj)" --argjson b "$(prs 1)" '[$a.runs.recorded,$b.prs[0].status]')"

echo
echo "test-reviewer-score: $pass passed, $fail failed"
[ "$fail" -eq 0 ]
