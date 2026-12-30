#!/usr/bin/env bash
# reviewer-score.sh — what each of the two self-heal reviewers found, what held up, what it cost.
#
# With multi-voter self-heal on, two reviewers read the same diff in every Phase 4.5 round
# (skills/self-heal-advisory/multi-voter.md). This script keeps one record per reviewer per round and
# does ALL the counting: a model hands over the raw findings, never a total. It only measures. Nothing
# here gates, routes, switches a reviewer on or off, or calls a model.
#
# USAGE
#   reviewer-score.sh record [--second-out <lens-run.sh --out file>] [--root <dir>]     stdin: one JSON object
#   reviewer-score.sh run --run-id <id> [--pr <number|url>] [--json] [--root <dir>]     one run's table
#   reviewer-score.sh report [--json] [--root <dir>]                                    every run added up
#   reviewer-score.sh prs <n>[,<n>…] --json [--root <dir>]                              one table per PR, for a host
#   --root defaults to the run root (run-root.sh), else the current directory.
#
# record — FAIL-SAFE: always exit 0, no network, no lock, no wait. On any failure it writes nothing and
#   prints one stderr line `reviewer_score_record_failed: <reason>`. stdin:
#     {"run_id": "…", "pr": <number|url>, "iteration": N, "reviewed_sha": "…",
#      "started_at": "YYYY-MM-DDTHH:MM:SSZ", "ended_at": "…",        # around the review call(s)
#      "first":  {"ran": true, "findings": [F…]},
#      "second": {"ran": true|false, "reason": "<code when it did not run>", "findings": [F…]}}
#     F = {"file", "line", "severity", "description", "verdict", "fixed"} for each finding at or above the
#     fix floor. verdict = the OTHER reviewer's: survived | refuted | not_checked (anything else reads
#     not_checked). fixed = it went to a fix task whose commit was pushed; a refuted finding is never fixed.
#   first/second may carry "provider" and "model"; both default to claude / what the transcript names.
#   --second-out: the routed second reviewer's answer file. Its lens_status, provider, model and usage win
#   over stdin; a missing or unreadable file means it did not run.
#
# RECORD  <root>/.supervisor/reviewer-scores/<run_id>.jsonl — two lines per round, first then second:
#   {"kind":"reviewer_round","schema_version":1,"run_id","pr","iteration","reviewed_sha","role":"first"|"second",
#    "provider","model","loomwright_version","ran","reason","seconds","tokens","findings"}
#   tokens = "unknown" | {"input","output","cache_read","cache_creation","total"}, each a number or "unknown".
#   findings = null when it did not run, else [{file, line, severity, rule, verdict, fixed, shared}]. `rule` is
#   heal-review-scope.sh's hash of the description; the description itself is never stored. shared = the
#   other reviewer raised the same problem in this round.
#   Local only: the folder is git-ignored and outside meta-sync.sh's managed set, so branch mode never
#   publishes it.
#   Claude reviewers: tokens and end time come from the token ledger (.supervisor/logs) when exactly one
#   agent of that type stopped between started_at and ended_at, the model from that agent's transcript.
#   Routed reviewer: tokens from its own usage report, end time from the answer file's mtime.
#   Anything not found is "unknown", never 0.
#
# WHERE THE READS LOOK (run, report, prs): the root's own folder, and the parallel lanes of that root, because a
#   lane keeps its records in its own clone: <root>-lanes/<parent run>/L<n>/.supervisor/reviewer-scores while the
#   lane exists, and .../salvage/<copy>/supervisor/reviewer-scores once it is removed. A record found twice counts
#   once. Not read: a wave the janitor moved into its archive.
#
# THE SAME PROBLEM (RULE_TEXT / LIMIT_TEXT below are the printed wording): same file, and either the same
#   normalised description or lines at most LINE_WINDOW apart. Pairs are matched one to one, closest first,
#   so two findings of one reviewer in one round never merge.
#
# COUNTING, per run (a run = run_id + pr; a repeated record of one round+commit+role: the last wins)
#   Findings of all rounds are grouped into problems, so one seen again counts once. A problem's `fixed`
#   comes from the last round it was seen in; a reviewer's verdict on it from that reviewer's last sighting;
#   a problem refuted for a reviewer never counts as fixed for it. "Only this reviewer" is counted only over
#   problems seen in a round where both ran. `report` counts findings, tokens and time over rounds where
#   both ran, and nothing else: a round without a second reviewer is reported as such, not as "found nothing".
#
# report --json — docs/result-schemas/reviewer-scores-json.md. Always exit 0, writes nothing.
# prs --json — docs/result-schemas/reviewer-scores-by-pr-json.md. Always exit 0, writes nothing: input that is not
#   a list of PR numbers is `status: "unknown"` with a reason. All runs recorded for one PR are read as one, so a
#   problem two runs saw counts once.
# Exit: 0 always for record / report / prs; run and report print an `error` object or line on failure; 2 = usage.
# bash 3.2 + jq + git; no stat(1) (`date -u -r <file>` reads an mtime on BSD and GNU).

set -uo pipefail

LINE_WINDOW=5
MIN_RUNS=10
SCHEMA_VERSION=1
RULE_TEXT="Two findings are the same problem when they name the same file and either have the same wording or point at lines at most $LINE_WINDOW apart."
LIMIT_TEXT="Two different problems on nearby lines can count as one. One problem described in other words and more than $LINE_WINDOW lines apart, moved that far by a fix, or given without a line number, can count as two."

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
JQ_BIN="${JQ:-jq}"

usage_error() { printf 'reviewer-score: %s\n' "$1" >&2; exit 2; }
have_jq() { command -v "$JQ_BIN" >/dev/null 2>&1; }

resolve_root() {
  local r=""
  if [ -n "${ROOT:-}" ]; then printf '%s\n' "$ROOT"; return 0; fi
  r="$(bash "$HERE/run-root.sh" resolve 2>/dev/null)" || r=""
  printf '%s\n' "${r:-.}"
}

# ------------------------------------------------------------------------------- shared jq
# match_new($known; $new): one-to-one pairs [index into $new, index into $known], closest first. An entry of
# $known is a list of sightings {file, line, rule}. A same-wording pair scores 0, else 1 + the line distance.
JQ_MATCH='
  def distance($a; $b):
    if $a.file != $b.file then null
    elif $a.rule != null and $a.rule == $b.rule then 0
    elif ($a.line | type) == "number" and ($b.line | type) == "number"
         and (($a.line - $b.line) | fabs) <= $window then 1 + (($a.line - $b.line) | fabs)
    else null end;
  def match_new($known; $new):
    [ range(0; $new | length) as $n | range(0; $known | length) as $k
      | ([ $known[$k][] | distance(.; $new[$n]) | select(. != null) ] | min) as $d
      | select($d != null) | [$d, $n, $k] ]
    | sort
    | reduce .[] as $p ([]; if any(.[]; .[0] == $p[1] or .[1] == $p[2]) then . else . + [[$p[1], $p[2]]] end);
'

# ------------------------------------------------------------------------------- record
record_fail() { printf 'reviewer_score_record_failed: %s\n' "$1" >&2; exit 0; }

# claude_facts <root> <run_id> <agent type> <started> <ended> — {tokens, ended_at, model} from the one agent of
# that type that stopped in the window; prints nothing when there is none, more than one, or no ledger.
claude_facts() {
  local root="$1" run_id="$2" agent="$3" from="$4" to="$5" f row cc id t model="" files
  files=()
  for f in "$run_id" "${CLAUDE_CODE_SESSION_ID:-}"; do
    [ -n "$f" ] && [ -f "$root/.supervisor/logs/$f.jsonl" ] && files+=("$root/.supervisor/logs/$f.jsonl")
  done
  [ "${#files[@]}" -gt 0 ] || return 0
  row="$(grep -h '"token_ledger"' "${files[@]}" 2>/dev/null | "$JQ_BIN" -R -n -c --arg agent "$agent" --arg from "$from" --arg to "$to" '
    def n: if type == "number" and . >= 0 then . else 0 end;
    def u: if (.input_tokens | type) == "number" then . else (.usage | objects) // {} end;
    [ inputs | try fromjson catch null | select(type == "object" and .event == "token_ledger")
      | select((.agent_type | type) == "string" and (.agent_type | split(":") | last) == $agent)
      | select((.ts | type) == "string" and .ts >= $from and .ts <= $to) ] | unique
    | ([ .[].agent_id ] | unique) as $ids
    | if ($ids | length) != 1 or ($ids[0] | type) != "string" then empty
      else {id: $ids[0], cc: (.[0].cc_session_id // ""), ended_at: ([ .[].ts ] | max),
            tokens: (if any(.[]; .proxy != false or (u.input_tokens | type) != "number" or (u.output_tokens | type) != "number") then "unknown"
                     else {input: ([ .[] | u.input_tokens | n ] | add), output: ([ .[] | u.output_tokens | n ] | add),
                           cache_read: ([ .[] | u.cache_read_input_tokens | n ] | add),
                           cache_creation: ([ .[] | u.cache_creation_input_tokens | n ] | add)}
                          | .total = (.input + .output + .cache_read + .cache_creation) end)} end' 2>/dev/null)" || row=""
  [ -n "$row" ] || return 0
  id="$(printf '%s' "$row" | "$JQ_BIN" -r '.id')"; cc="$(printf '%s' "$row" | "$JQ_BIN" -r '.cc')"
  case "$id$cc" in *[!A-Za-z0-9_-]*) id="" ;; esac
  if [ -n "$id" ] && [ -n "$cc" ]; then
    for t in "${LOOMWRIGHT_CC_PROJECTS_DIR:-${HOME:-}/.claude/projects}"/*/"$cc"/subagents/agent-"$id".jsonl; do
      [ -f "$t" ] || continue
      model="$(grep '"assistant"' "$t" 2>/dev/null | "$JQ_BIN" -R -n -r '
        [ inputs | try fromjson catch null | select(type == "object" and .type == "assistant") | .message.model?
          | select(type == "string" and . != "<synthetic>") ] | unique | if length == 1 then .[0] else empty end' 2>/dev/null)" || model=""
      [ -z "$model" ] || break
    done
  fi
  printf '%s' "$row" | "$JQ_BIN" -c --arg m "$model" '{tokens, ended_at, model: (if $m == "" then "unknown" else $m end)}' 2>/dev/null
}

cmd_record() {
  local second_out="" second_given=0 input root run_id from to fps="[]" fp issue lens="null" lens_end=""
  local f1="null" f2="null" version="unknown" lines dir file
  while [ $# -gt 0 ]; do
    case "$1" in
      --second-out) [ $# -ge 2 ] || record_fail "--second-out needs a value"; second_out="$2"; second_given=1; shift 2 ;;
      --root) [ $# -ge 2 ] || record_fail "--root needs a value"; ROOT="$2"; shift 2 ;;
      *) record_fail "unknown argument: $1" ;;
    esac
  done
  have_jq || record_fail "jq not found"
  input="$("$JQ_BIN" -c -s 'if length == 1 then .[0] else empty end
    | select(type == "object" and (.run_id | type) == "string" and (.iteration | type) == "number"
             and .iteration >= 1 and .iteration == (.iteration | floor)
             and (.first | type) == "object" and (.second | type) == "object")
    | .first.findings = [ .first.findings[]? | select(type == "object") ]
    | .second.findings = [ .second.findings[]? | select(type == "object") ]' 2>/dev/null)" || input=""
  [ -n "$input" ] || record_fail "stdin is not one valid round object"
  run_id="$(printf '%s' "$input" | "$JQ_BIN" -r '.run_id')"
  case "$run_id" in ''|.*|*[!A-Za-z0-9._-]*) record_fail "run_id is not a plain file name" ;; esac
  root="$(resolve_root)"
  [ -d "$root" ] || record_fail "root is not a directory"

  from="$(printf '%s' "$input" | "$JQ_BIN" -r '.started_at // "" | tostring')"
  to="$(printf '%s' "$input" | "$JQ_BIN" -r '.ended_at // "" | tostring')"
  if [ -n "$from" ] && [ -n "$to" ]; then
    f1="$(claude_facts "$root" "$run_id" code-reviewer "$from" "$to")"
    [ "$second_given" -eq 1 ] || f2="$(claude_facts "$root" "$run_id" red-team-reviewer "$from" "$to")"
  fi
  if [ "$second_given" -eq 1 ]; then
    lens="$("$JQ_BIN" -c -s 'if length == 1 and (.[0] | type) == "object" and (.[0].lens_status | type) == "string"
      then .[0] | {lens_status, provider, model, usage} else empty end' "$second_out" 2>/dev/null)" || lens=""
    [ -n "$lens" ] || lens='{"lens_status":"no_result_file"}'
    [ -f "$second_out" ] && lens_end="$(date -u -r "$second_out" +%Y-%m-%dT%H:%M:%SZ 2>/dev/null)"
  fi
  version="$("$JQ_BIN" -r '.version // "unknown"' "$HERE/../.claude-plugin/plugin.json" 2>/dev/null)" || version="unknown"

  # One wording hash per finding, first's then second's, from the one fingerprint authority.
  while IFS= read -r issue; do
    [ -n "$issue" ] || continue
    fp=""
    [ "$issue" = null ] || fp="$(printf '%s' "$issue" | JQ="$JQ_BIN" bash "$HERE/heal-review-scope.sh" fingerprint 2>/dev/null | "$JQ_BIN" -r '.rule // empty' 2>/dev/null)"
    fps="$(printf '%s' "$fps" | "$JQ_BIN" -c --arg r "$fp" '. + [if $r == "" then null else $r end]')"
  done <<EOF
$(printf '%s' "$input" | "$JQ_BIN" -c '(.first.findings + .second.findings)[]
    | if (.description | type) == "string" and (.description | test("\\S")) then {file: (.file | tostring), category: "new", description} else null end')
EOF

  lines="$(printf '%s' "$input" | "$JQ_BIN" -c --argjson window "$LINE_WINDOW" --argjson sv "$SCHEMA_VERSION" \
      --argjson fps "$fps" --argjson lens "$lens" --arg lens_end "$lens_end" --arg version "${version:-unknown}" \
      --argjson f1 "${f1:-null}" --argjson f2 "${f2:-null}" "$JQ_MATCH"'
    def known: if type == "string" and test("^[A-Za-z0-9][A-Za-z0-9._/@+:-]{0,127}$") then . else "unknown" end;
    def first_known(a; b): (a | known) as $a | if $a != "unknown" then $a else (b | known) end;
    def secs($a; $b): (try (($b | fromdateiso8601) - ($a | fromdateiso8601)) catch null)
      | if type == "number" and . >= 0 then . else "unknown" end;
    def tok($u): if ($u | type) != "object" then "unknown" else
      {input: $u.input_tokens, output: $u.output_tokens, cache_read: $u.cache_read_input_tokens,
       cache_creation: $u.cache_creation_input_tokens, total: $u.total_tokens}
      | map_values(if type == "number" and . >= 0 then . else "unknown" end)
      | if all(.[]; . == "unknown") then "unknown" else . end end;
    def clean($rules): [ to_entries[] | .key as $i | .value | (.verdict as $v
        | if any("survived", "refuted"; . == $v) then $v else "not_checked" end) as $verdict
      | {file: (.file | if type == "string" and . != "" then ltrimstr("./") else "unknown" end),
         line: (.line | if type == "number" and . >= 1 then . else null end),
         severity: (.severity as $s | if any("BLOCKING", "HIGH", "MEDIUM", "LOW"; . == $s) then $s else "unknown" end),
         rule: $rules[$i], verdict: $verdict, fixed: (.fixed == true and $verdict != "refuted")} ];
    . as $in | (.first.findings | length) as $n1
    | ($in.first.ran == true) as $ran1
    | (if $lens != null then $lens.lens_status == "ok" else $in.second.ran == true end) as $ran2
    | (if $ran1 then $in.first.findings | clean($fps[:$n1]) else null end) as $a
    | (if $ran2 then $in.second.findings | clean($fps[$n1:]) else null end) as $b
    | (if $ran1 and $ran2 then match_new([ $a[] | [.] ]; $b) else [] end) as $pairs
    | def rec($role; $ran; $reason; $provider; $model; $seconds; $tokens; $findings; $shared):
        {kind: "reviewer_round", schema_version: $sv, run_id: $in.run_id,
         pr: ($in.pr | tostring | (capture("(?<n>[0-9]+)/?$") | .n | tonumber) // null),
         iteration: $in.iteration, reviewed_sha: ($in.reviewed_sha | known), role: $role,
         provider: $provider, model: $model, loomwright_version: $version, ran: $ran,
         reason: (if $ran then null else ($reason | if type == "string" and test("^[a-z][a-z0-9_]{0,63}$") then . else "not_given" end) end),
         seconds: (if $ran then $seconds else "unknown" end), tokens: (if $ran then $tokens else "unknown" end),
         findings: (if $findings == null then null
                    else [ $findings | to_entries[] | .key as $i | .value + {shared: any($shared[]; . == $i)} ] end)};
      rec("first"; $ran1; $in.first.reason; ($in.first.provider // "claude" | known);
          first_known($f1.model; $in.first.model); secs($in.started_at; $f1.ended_at); $f1.tokens // "unknown"; $a; [ $pairs[][1] ]),
      (if $lens != null
       then rec("second"; $ran2; $lens.lens_status; first_known($lens.provider; $in.second.provider);
                first_known((($lens.usage | objects | .model) // null); $lens.model // $in.second.model); secs($in.started_at; $lens_end); tok($lens.usage); $b; [ $pairs[][0] ])
       else rec("second"; $ran2; $in.second.reason; ($in.second.provider // "claude" | known);
                first_known($f2.model; $in.second.model); secs($in.started_at; $f2.ended_at); $f2.tokens // "unknown"; $b; [ $pairs[][0] ]) end)
  ' 2>/dev/null)" || lines=""
  [ "$(printf '%s\n' "$lines" | grep -c '^{')" -eq 2 ] || record_fail "could not build the records"
  dir="$root/.supervisor/reviewer-scores"; file="$dir/$run_id.jsonl"
  mkdir -p "$dir" 2>/dev/null || record_fail "cannot create the records folder"
  { printf '%s\n' "$lines" >> "$file"; } 2>/dev/null || record_fail "cannot write the record"
  exit 0
}

# ------------------------------------------------------------------------------- reading and counting
# Input: a JSON array of raw records. runs: one object per run; score($r; $all): one reviewer role of a run.
JQ_SCORE="$JQ_MATCH"'
  def sum_known($key): [ .[] | $key as $k | if $k == "tokens" then (.tokens | if type == "object" then .total else null end) else .[$k] end
      | select(type == "number") ] as $n
    | {total: (if ($n | length) == 0 then "unknown" else ($n | add) end), rounds_known: ($n | length), rounds: length};
  # The run as rounds in the order they were written; the last record of a round + commit + role wins.
  def to_runs:
    [ to_entries[] | .value + {_i: .key} ] | group_by([.run_id, .pr])
    | map(sort_by(._i) | . as $recs
      | ([ group_by([.iteration, .reviewed_sha])[] | {at: ([ .[]._i ] | min),
            first: ([ .[] | select(.role == "first") ] | last), second: ([ .[] | select(.role == "second") ] | last)} ]
         | sort_by(.at)) as $rounds
      | ([ $rounds[] | .first.ran == true and .second.ran == true ]) as $both
      | {run_id: $recs[0].run_id, pr: $recs[0].pr, at: $recs[-1]._i, rounds: $rounds, both: $both,
         problems: (reduce range(0; $rounds | length) as $r ([];
           reduce ("first", "second") as $role (.;
             . as $known
             | [ $rounds[$r][$role].findings[]? + {round: $r, role: $role} ] as $new
             # A problem this role already has in this round is taken: hide it from the matcher.
             | match_new([ $known[] | if any(.[]; .round == $r and .role == $role) then [] else . end ]; $new) as $pairs
             | reduce range(0; $new | length) as $n ($known;
                 ([ $pairs[] | select(.[0] == $n) | .[1] ][0]) as $k
                 | if $k == null then . + [[$new[$n]]] else .[$k] += [$new[$n]] end))))});
  # What one role did in one run. $scope "all" = every round it ran; "both" = rounds where both ran.
  def tally($run; $role; $scope):
    [ $run.problems[]
      | . as $s | ([ .[].round ] | max) as $lastround
      | [ .[] | select(.role == $role) ] as $mine
      | select($mine | length > 0)
      | select($scope == "all" or any($mine[]; $run.both[.round]))
      | {verdict: $mine[-1].verdict,
         fixed: ($mine[-1].verdict != "refuted" and any(.[]; .round == $lastround and .fixed)),
         only: (any($s[]; $run.both[.round]) and all($s[]; .role == $role))} ]
    | {raised: length,
       survived: (map(select(.verdict == "survived")) | length),
       refuted: (map(select(.verdict == "refuted")) | length),
       not_checked: (map(select(.verdict == "not_checked")) | length),
       fixed: (map(select(.fixed)) | length),
       only_this_reviewer: (map(select(.only)) | length),
       only_survived_and_fixed: (map(select(.only and .verdict == "survived" and .fixed)) | length)};
  def unknown_tally: {raised: "unknown", survived: "unknown", refuted: "unknown", not_checked: "unknown", fixed: "unknown",
    only_this_reviewer: "unknown", only_survived_and_fixed: "unknown"};
  def reasons: [ .[] | select(.ran != true) | .reason // "not_given" ] | group_by(.) | map({key: .[0], value: length}) | from_entries;
  def why: {provider_unavailable: "its command-line tool is not available on this machine",
            provider_not_granted: "this project has no permission to send code to it",
            lens_mutated_tree: "it changed files, so its answer was thrown away",
            lens_unparseable: "its answer could not be read",
            no_result_file: "it left no answer",
            strict_seat: "the chosen provider was unavailable and no replacement is allowed",
            task_error: "it stopped with an error"}[.] // "no known reason was recorded";
  def dur: if type != "number" then "unknown" elif . < 60 then "\(floor)s" else "\(. / 60 | floor)m \(. % 60)s" end;
  def partial(f): if .total == "unknown" then "unknown"
    else (.total | f) + (if .rounds_known < .rounds then " (\(.rounds_known) of \(.rounds) rounds)" else "" end) end;
  def plural($n; $one; $many): "\($n) \(if $n == 1 then $one else $many end)";
  # The two reviewers of one run (an object of to_runs), over every round each of them ran.
  def reviewer_rows: . as $run
    | [ ("first", "second") as $role | [ $run.rounds[][$role] | select(. != null) ] as $recs
        | [ $recs[] | select(.ran) ] as $ran
        | {role: $role,
           providers: ([ (if ($ran | length) > 0 then $ran else $recs end)[] | {provider, model} ] | unique),
           rounds_ran: ($ran | length), rounds_did_not_run: (($run.rounds | length) - ($ran | length)), did_not_run_reasons: ($recs | reasons)}
          + (if ($ran | length) == 0 then unknown_tally else tally($run; $role; "all")
             | if any($run.both[]; .) then . else .only_this_reviewer = "unknown" | .only_survived_and_fixed = "unknown" end end)
          + {tokens: ($ran | sum_known("tokens")), seconds: ($ran | sum_known("seconds"))} ];
  # What the second reviewer added, as one sentence: over {rounds, rounds_both_ran, reviewers}.
  def closing: .reviewers[1] as $s
    | (if $s.rounds_ran == 0 then
        "The second reviewer did not run: \([ $s.did_not_run_reasons | keys[] | "\(why) (`\(.)`)" ] | join("; ") | if . == "" then "no known reason was recorded" else . end)."
      elif .rounds_both_ran == 0 then "The two reviewers never ran in the same round, so they cannot be compared."
      elif $s.only_survived_and_fixed > 0 then
        "The second reviewer added \(plural($s.only_survived_and_fixed; "problem"; "problems")) that only it raised, that the first did not refute, and that went to a fix."
      elif $s.only_this_reviewer > 0 then
        "The second reviewer raised \(plural($s.only_this_reviewer; "problem"; "problems")) the first did not, but none of them both survived the check and was fixed."
      else "The second reviewer added nothing the first did not also raise." end)
     + (if $s.rounds_ran > 0 and $s.rounds_did_not_run > 0 then
        " It did not run in \($s.rounds_did_not_run) of \(.rounds) rounds: \([ $s.did_not_run_reasons | keys[] | "\(why) (`\(.)`)" ] | join("; ") | if . == "" then "no known reason was recorded" else . end)."
        else "" end);
'

# score_dirs <root> — the record folders of the root and of its parallel lanes, one per line; the root's comes last,
# so its copy of a record wins.
score_dirs() {
  local abs d
  abs="$(cd "$1" 2>/dev/null && pwd)" || abs=""
  if [ -n "$abs" ]; then
    for d in "$abs-lanes"/*/salvage/*/supervisor/reviewer-scores "$abs-lanes"/*/L*/.supervisor/reviewer-scores; do
      [ -e "$d" ] && printf '%s\n' "$d"
    done
  fi
  printf '%s\n' "$1/.supervisor/reviewer-scores"
}

# load_records <root> — sets RECORDS (a JSON array), SKIPPED (lines that are not a readable record) and
# UNREADABLE (files that could not be read).
load_records() {
  local dir f all files
  RECORDS="[]"; SKIPPED=0; UNREADABLE=0; files=()
  while IFS= read -r dir; do
    [ -e "$dir" ] || continue
    if [ ! -d "$dir" ] || [ ! -r "$dir" ] || [ ! -x "$dir" ]; then UNREADABLE=$((UNREADABLE + 1)); continue; fi
    for f in "$dir"/*.jsonl; do
      [ -e "$f" ] || continue
      if [ -f "$f" ] && [ -r "$f" ]; then files+=("$f"); else UNREADABLE=$((UNREADABLE + 1)); fi
    done
  done < <(score_dirs "$1")
  [ "${#files[@]}" -gt 0 ] || return 0
  # awk 1 ends a torn last line, so it can never swallow the next file's first record.
  all="$(for f in "${files[@]}"; do awk 1 "$f"; done 2>/dev/null | "$JQ_BIN" -R -n -c --argjson sv "$SCHEMA_VERSION" '
    [ inputs | select(test("\\S")) | (try fromjson catch null)
      | if type == "object" and .kind == "reviewer_round" and .schema_version == $sv and (.run_id | type) == "string"
           and (.role == "first" or .role == "second") and (.ran | type) == "boolean" and (.iteration | type) == "number"
           and (.ran == false or ((.findings | type) == "array" and all(.findings[]; type == "object")))
        then . else null end ]
    | {ok: map(select(. != null)), bad: (map(select(. == null)) | length)}' 2>/dev/null)" || all=""
  if [ -z "$all" ]; then UNREADABLE=$((UNREADABLE + 1)); return 0; fi
  RECORDS="$(printf '%s' "$all" | "$JQ_BIN" -c '.ok')"; SKIPPED="$(printf '%s' "$all" | "$JQ_BIN" '.bad')"
}

# ------------------------------------------------------------------------------- run
cmd_run() {
  local run_id="" pr="" json=0 out
  while [ $# -gt 0 ]; do
    case "$1" in
      --run-id) [ $# -ge 2 ] || usage_error "--run-id needs a value"; run_id="$2"; shift 2 ;;
      --pr) [ $# -ge 2 ] || usage_error "--pr needs a value"; pr="$2"; shift 2 ;;
      --root) [ $# -ge 2 ] || usage_error "--root needs a value"; ROOT="$2"; shift 2 ;;
      --json) json=1; shift ;;
      *) usage_error "run: unknown argument: $1" ;;
    esac
  done
  [ -n "$run_id" ] || usage_error "run: --run-id is required"
  have_jq || { echo "Reviewer scores: unknown (jq is not installed)."; exit 0; }
  load_records "$(resolve_root)"
  out="$(printf '%s' "$RECORDS" | "$JQ_BIN" -c --argjson window "$LINE_WINDOW" --argjson sv "$SCHEMA_VERSION" --arg id "$run_id" --arg pr "$pr" "$JQ_SCORE"'
    ($pr | (capture("(?<n>[0-9]+)/?$") | .n | tonumber) // null) as $want
    | [ .[] | select(.run_id == $id and ($want == null or .pr == $want)) ] | to_runs | sort_by(.at) | last as $run
    | if $run == null then {schema_version: $sv, status: "no_data", run_id: $id, reviewers: []}
      else {schema_version: $sv, status: "ok", run_id: $id, pr: $run.pr,
        rounds: ($run.rounds | length), rounds_both_ran: ([ $run.both[] | select(.) ] | length),
        reviewers: ($run | reviewer_rows)} end' 2>/dev/null)" || out=""
  if [ -z "$out" ]; then echo "Reviewer scores: unknown (the records could not be read)."; exit 0; fi
  if [ "$json" -eq 1 ]; then printf '%s\n' "$out"; exit 0; fi
  printf '%s' "$out" | "$JQ_BIN" -r --argjson window "$LINE_WINDOW" --arg rule "$RULE_TEXT" --arg limit "$LIMIT_TEXT" "$JQ_SCORE"'
    if .status == "no_data" then "Reviewer scores: no data was recorded for this run."
    else . as $run
    | "| Reviewer | Rounds run | Raised | Survived | Refuted | Not checked | Fixed | Only this reviewer | Tokens | Time |",
      "|---|---|---|---|---|---|---|---|---|---|",
      (.reviewers[]
        | "| \(if .role == "first" then "First" else "Second" end): \([ .providers[] | "\(.provider) (\(if .model == "unknown" then "model unknown" else .model end))" ] | join(", ")) | "
          + (if .rounds_ran == 0 then "did not run | - | - | - | - | - | - | - | - |"
             else "\(.rounds_ran) of \($run.rounds) | \(.raised) | \(.survived) | \(.refuted) | \(.not_checked) | \(.fixed) | \(.only_this_reviewer) | \(.tokens | partial(tostring)) | \(.seconds | partial(dur)) |" end)),
      "",
      closing,
      "",
      "\"Survived\" means the other reviewer did not refute it; it is not proof that the problem was real. Tokens and time cover the review itself, not the check of the other reviewer. \($rule) \($limit)"
    end' 2>/dev/null || echo "Reviewer scores: unknown (the records could not be read)."
  exit 0
}

# ------------------------------------------------------------------------------- report
cmd_report() {
  local json=0 root setting="unknown" cfg out
  while [ $# -gt 0 ]; do
    case "$1" in
      --json) json=1; shift ;;
      --root) [ $# -ge 2 ] || usage_error "--root needs a value"; ROOT="$2"; shift 2 ;;
      *) usage_error "report: unknown argument: $1" ;;
    esac
  done
  if ! have_jq; then
    if [ "$json" -eq 1 ]; then printf '{"schema_version":%s,"error":"jq not found"}\n' "$SCHEMA_VERSION"
    else echo "Reviewer scores: unknown (jq is not installed)."; fi
    exit 0
  fi
  root="$(resolve_root)"; cfg="$root/.supervisor/config.json"
  if [ ! -e "$cfg" ]; then setting="off"
  else setting="$("$JQ_BIN" -r 'if type != "object" then "unknown" elif .multi_voter_heal == true then "on"
      elif .multi_voter_heal == null or .multi_voter_heal == false then "off" else "unknown" end' "$cfg" 2>/dev/null)" || setting="unknown"; fi
  load_records "$root"
  out="$(printf '%s' "$RECORDS" | "$JQ_BIN" -c --argjson window "$LINE_WINDOW" --argjson sv "$SCHEMA_VERSION" --argjson min "$MIN_RUNS" \
      --arg setting "${setting:-unknown}" --argjson skipped "$SKIPPED" --argjson unreadable "$UNREADABLE" \
      --arg rule "$RULE_TEXT" --arg limit "$LIMIT_TEXT" "$JQ_SCORE"'
    # $runs = [{n: only_survived_and_fixed}] of the compared runs behind one verdict
    def verdict($found): ($found | length) as $n | ([ $found[] | select(. > 0) ] | length) as $with | ($found | add // 0) as $total
      | {runs: $n, min_runs: $min} + (if $n < $min then
          {status: "not_enough_runs", runs_with_added_problems: null, text: "Not enough runs yet: both reviewers ran in \(plural($n; "run"; "runs")), and \($min) are needed."}
        elif $total > 0 then
          {status: "added_problems", runs_with_added_problems: $with, text: "In \($with) of \($n) runs the second reviewer raised at least one problem that only it raised, that the first did not refute, and that went to a fix (\($total) in total)."}
        else {status: "added_nothing", runs_with_added_problems: 0, text: "In \($n) runs the second reviewer added no problem that only it raised, that the first did not refute, and that went to a fix."} end);
    to_runs as $runs
    | [ $runs[] | select(any(.both[]; .)) ] as $compared
    | {schema_version: $sv,
       status: (if ($runs | length) > 0 then "ok" elif $unreadable > 0 or $skipped > 0 then "unreadable" else "no_data" end),
       setting: $setting, unreadable_files: $unreadable, skipped_records: $skipped,
       same_problem: {rule: $rule, limit: $limit},
       notes: ["Survived means the other reviewer did not refute it. It is not proof that the problem was real.",
               "Fixed means it went to a fix that was pushed and was not raised again as open.",
               "Findings, tokens and time cover only rounds where both reviewers ran. Tokens and time cover the review itself, not the check of the other reviewer.",
               "Providers count tokens in their own way, so token totals of two providers are not an exact comparison."]}
      + (if ($runs | length) == 0 then
          {runs: {recorded: "unknown", both_ran: "unknown", second_did_not_run: "unknown"},
           rounds: {recorded: "unknown", both_ran: "unknown", second_did_not_run: "unknown"},
           verdict: {status: "no_data", runs: "unknown", min_runs: $min, runs_with_added_problems: null, text: "No data: no run has recorded its two reviewers here."},
           reviewers: []}
        else
          {runs: {recorded: ($runs | length), both_ran: ($compared | length),
                  second_did_not_run: ([ $runs[] | select(all(.rounds[]; .second.ran != true)) ] | length)},
           rounds: {recorded: ([ $runs[].rounds[] ] | length), both_ran: ([ $runs[].both[] | select(.) ] | length),
                    second_did_not_run: ([ $runs[].rounds[] | select(.second.ran != true) ] | length)},
           verdict: verdict([ $compared[] | tally(.; "second"; "both").only_survived_and_fixed ]),
           reviewers: [ ("first", "second") as $role
             | ([ $runs[].rounds[][$role] | select(. != null) | {provider, model} ] | unique)[] as $who
             | def is_who: .provider == $who.provider and .model == $who.model;
               # One group = the runs in which this provider and model held the seat in a round where both ran. A run
               # whose seat changed hands is counted under the last one, so no problem is counted twice.
               [ $compared[] | . as $run
                 | [ range(0; .rounds | length) as $i | select($run.both[$i]) | $run.rounds[$i][$role] ] as $recs
                 | select($recs[-1] | is_who) | {tally: tally($run; $role; "both"), recs: $recs} ] as $mine
             | [ $runs[].rounds[][$role] | select(. != null and is_who) ] as $all
             | ($mine | length) as $n
             | {role: $role, provider: $who.provider, model: $who.model, runs: $n,
                rounds_ran: ([ $all[] | select(.ran) ] | length), rounds_did_not_run: ([ $all[] | select(.ran | not) ] | length),
                did_not_run_reasons: ($all | reasons)}
               + (if $n == 0 then unknown_tally + {average_per_run: unknown_tally}
                  else (reduce $mine[].tally as $t ({}; reduce ($t | keys[]) as $k (.; .[$k] += $t[$k]))) as $sum
                  | $sum + {average_per_run: ($sum | map_values(. * 100 / $n | round / 100))} end)
               + {tokens: ([ $mine[].recs[] ] | sum_known("tokens")), seconds: ([ $mine[].recs[] ] | sum_known("seconds"))}
               + (if $role == "second" then {verdict: verdict([ $mine[].tally.only_survived_and_fixed ])} else {} end) ]} end)' 2>/dev/null)" || out=""
  if [ -z "$out" ]; then
    if [ "$json" -eq 1 ]; then printf '{"schema_version":%s,"error":"the records could not be read"}\n' "$SCHEMA_VERSION"
    else echo "Reviewer scores: unknown (the records could not be read)."; fi
    exit 0
  fi
  if [ "$json" -eq 1 ]; then printf '%s\n' "$out"; exit 0; fi
  printf '%s' "$out" | "$JQ_BIN" -r --argjson window "$LINE_WINDOW" "$JQ_SCORE"'
    "# Reviewer scores", "",
    .verdict.text,
    (if .setting == "off" then "The second reviewer is switched off in this project'"'"'s settings." elif .setting == "unknown" then "Whether the second reviewer is switched on here could not be read." else empty end),
    (if .status == "unreadable" then "Records exist but could not be read." else empty end),
    (if .skipped_records > 0 or .unreadable_files > 0 then "Left out: \(.skipped_records) unreadable records, \(.unreadable_files) unreadable files." else empty end),
    (if .status == "ok" then
      "Runs recorded: \(.runs.recorded). Both reviewers ran: \(.runs.both_ran). Second reviewer did not run: \(.runs.second_did_not_run).", "",
      "| Reviewer | Runs | Raised | Survived | Refuted | Not checked | Fixed | Only this reviewer | Only this one, survived and fixed | Tokens | Time | Rounds it did not run |",
      "|---|---|---|---|---|---|---|---|---|---|---|---|",
      (.reviewers[] | "| \(if .role == "first" then "First" else "Second" end): \(.provider) (\(if .model == "unknown" then "model unknown" else .model end)) | \(.runs) | \(.raised) | \(.survived) | \(.refuted) | \(.not_checked) | \(.fixed) | \(.only_this_reviewer) | \(.only_survived_and_fixed) | \(.tokens | partial(tostring)) | \(.seconds | partial(dur)) | \(.rounds_did_not_run)\(if .rounds_did_not_run > 0 then " (" + (.did_not_run_reasons | to_entries | map("\(.key): \(.value)") | join(", ")) + ")" else "" end) |"),
      "", (.reviewers[] | select(.role == "second") | "- \(.provider) (\(if .model == "unknown" then "model unknown" else .model end)): \(.verdict.text)")
    else empty end),
    "", (.notes[] | "- \(.)"), "- \(.same_problem.rule) \(.same_problem.limit)"' 2>/dev/null \
    || echo "Reviewer scores: unknown (the records could not be read)."
  exit 0
}

# ------------------------------------------------------------------------------- prs
MAX_PRS=100
prs_unknown() { printf '{"schema_version":%s,"status":"unknown","reason":"%s","prs":[]}\n' "$SCHEMA_VERSION" "$1"; exit 0; }

cmd_prs() {
  local list="" json=0 out
  while [ $# -gt 0 ]; do
    case "$1" in
      --json) json=1; shift ;;
      --root) [ $# -ge 2 ] || usage_error "--root needs a value"; ROOT="$2"; shift 2 ;;
      --*) usage_error "prs: unknown argument: $1" ;;
      *) [ -z "$list" ] || usage_error "prs: one comma-separated list of PR numbers"; list="$1"; shift ;;
    esac
  done
  [ "$json" -eq 1 ] || usage_error "prs: --json is required"
  [[ "$list" =~ ^[1-9][0-9]{0,8}(,[1-9][0-9]{0,8})*$ ]] || prs_unknown "the input is not a comma-separated list of PR numbers"
  have_jq || prs_unknown "jq not found"
  load_records "$(resolve_root)"
  out="$(printf '%s' "$RECORDS" | "$JQ_BIN" -c --argjson window "$LINE_WINDOW" --argjson sv "$SCHEMA_VERSION" --argjson max "$MAX_PRS" --argjson want "[$list]" \
      --argjson skipped "$SKIPPED" --argjson unreadable "$UNREADABLE" --arg rule "$RULE_TEXT" --arg limit "$LIMIT_TEXT" "$JQ_SCORE"'
    . as $records
    | (reduce $want[] as $n ([]; if any(.[]; . == $n) then . else . + [$n] end)) as $prs
    | if ($prs | length) > $max then {schema_version: $sv, status: "unknown", reason: "more than \($max) PRs in one call", prs: []}
      else {schema_version: $sv, status: "ok", reason: null, unreadable_files: $unreadable, skipped_records: $skipped,
        same_problem: {rule: $rule, limit: $limit},
        notes: ["Survived means the other reviewer did not refute it. It is not proof that the problem was real.",
                "Fixed means it went to a fix that was pushed and was not raised again as open.",
                "Tokens and time cover the review itself, not the check of the other reviewer.",
                "Providers count tokens in their own way, so token totals of two providers are not an exact comparison."],
        prs: [ $prs[] as $n
          | [ $records[] | select(.pr == $n) ] as $mine
          # One PR is one unit here: every run recorded for it, its rounds told apart by run.
          | ([ $mine[] | .iteration = [.run_id, .iteration] | .run_id = "" ] | to_runs | .[0]) as $run
          | if $run == null then
              {pr: $n, runs: "unknown", rounds: "unknown", rounds_both_ran: "unknown", reviewers: []}
              + (if $unreadable > 0 or $skipped > 0
                 then {status: "unknown", line: "Not known", text: "Some records could not be read, so it is not known whether this PR has any."}
                 else {status: "no_data", line: "No data", text: "No reviewer record exists for this PR. Reviewers are recorded only in runs with the second reviewer switched on."} end)
            else
              {pr: $n, runs: ([ $mine[].run_id ] | unique | length), rounds: ($run.rounds | length),
               rounds_both_ran: ([ $run.both[] | select(.) ] | length), reviewers: ($run | reviewer_rows)}
              | .reviewers[1] as $s
              | . + {text: (closing | gsub("`"; ""))}
              + (if $s.rounds_ran == 0 then {status: "one_reviewer", line: "One reviewer; the second did not run"}
                 elif .rounds_both_ran == 0 then {status: "not_compared", line: "The two cannot be compared"}
                 elif $s.only_survived_and_fixed > 0 then {status: "added_problems", line: "The second one added \(plural($s.only_survived_and_fixed; "problem"; "problems"))"}
                 elif $s.only_this_reviewer > 0 then {status: "none_held", line: "The second one raised \(plural($s.only_this_reviewer; "problem"; "problems")) of its own, none held up and fixed"}
                 else {status: "added_nothing", line: "The second one added nothing"} end)
            end ]} end' 2>/dev/null)" || out=""
  [ -n "$out" ] || prs_unknown "the records could not be read"
  printf '%s\n' "$out"
  exit 0
}

SUB="${1:-}"
[ $# -gt 0 ] && shift
case "$SUB" in
  record) cmd_record "$@" ;;
  run) cmd_run "$@" ;;
  report) cmd_report "$@" ;;
  prs) cmd_prs "$@" ;;
  *) usage_error "usage: reviewer-score.sh record|run|report|prs ..." ;;
esac
