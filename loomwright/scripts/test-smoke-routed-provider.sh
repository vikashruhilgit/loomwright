#!/usr/bin/env bash
# test-smoke-routed-provider.sh — offline self-test of the routed-provider smoke judge
# (scripts/smoke-routed-provider-judge.sh) and of its driver (scripts/smoke-routed-provider.sh).
#
# Judge legs: one PASS fixture artefacts dir, built here to the artefacts-dir contract in the
# judge's header, then one leg per FAIL reason of the judge's closed list (each from a copy of the
# PASS fixture with ONE change, asserting that reason ALONE on the SMOKE_RESULT line), plus the
# report's per-seat facts, the --out-file / transcript fallback, the fail-closed readings, the
# usage errors, --list-outs, a git/gh stub PATH that records zero calls, and the static checks
# that every pinned emit literal appears exactly once in the judge.
#
# Driver legs (below the judge legs; their own banner says how the stubs are wired): the plan path
# with zero stub calls, the terminal gate (no terminal, piped input, wrong phrase), confirmed runs
# through a pseudo-terminal (PASS, a judge FAIL, the defect checks before and after the plant, the time
# limit on a session and on a hung gh call, SIGTERM, a failed close, a pre-existing PR branch, a
# SUPERVISOR_RESULT naming a PR the run did not open, a leftover the run may not act on (its branch
# diverged, or it existed before), a drain that rewrote the PR head, a concurrent lane's PR on a new
# branch, a failed clean-up lookup, a skewed GitHub clock, the preflight refusals, the plant failures,
# the step failures, an unusable judge), and the driver's pinned literals.
#
# Driver reasons: every name in the driver header's closed list is forced at least once. Where a name
# carries a value, these values are forced:
#   preflight_tool_missing  jq, git            preflight_grant_missing  read, heal_fix
#   plant_failed            checkout, no_fixture, no_function, commit, push (all of them)
#   step_failed             clone, supervisor, check_absent, drain (every step that names it itself)
#   time_limit_hit          supervisor         interrupted              TERM
#   cleanup_failed          the PR URL (a failed close), a branch (a failed PR lookup; a new branch
#                           diverged from the clone's copy; a pre-existing branch the run pushed to)
# NOT covered: step_failed from the two catch-alls (a step that stops with no reason of its own; a
# judge that exits 1 without a result line), time_limit_hit in any other step or in clean-up,
# interrupted:INT, and cleanup_failed for a failed branch delete, a held branch left on origin with
# no PR, or the origin repo. The transcript project-dir name is not proven either: the stub session
# builds it with the driver's own formula.
#
# ISOLATION: fixtures live in a scratch dir; HOME is a scratch dir; nothing touches the network,
# a provider CLI, a session or GitHub.
#
# EXIT: 0 on full pass, 1 on any failure.

. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/hermetic-test-env.sh"
set -u

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
JUDGE="$REPO_ROOT/scripts/smoke-routed-provider-judge.sh"

[ -f "$JUDGE" ] || { echo "FATAL  missing $JUDGE" >&2; exit 1; }
command -v jq >/dev/null 2>&1 || { echo "FATAL  jq required" >&2; exit 1; }

PASS_COUNT=0
FAIL_COUNT=0
pass() { echo "PASS  $1"; PASS_COUNT=$((PASS_COUNT + 1)); }
fail() { echo "FAIL  $1"; FAIL_COUNT=$((FAIL_COUNT + 1)); }
assert_eq() {
  if [ "$2" = "$3" ]; then pass "$1"; else fail "$1  expected='$2' actual='$3'"; fi
}
assert_contains() {
  case "$3" in *"$2"*) pass "$1" ;; *) fail "$1  missing='$2'" ;; esac
}
assert_not_contains() {
  case "$3" in *"$2"*) fail "$1  unexpected='$2'" ;; *) pass "$1" ;; esac
}

TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT INT TERM
export HOME="$TMP/home"
mkdir -p "$HOME"

# ---- fixture builders (transcript lines in the session-transcript shape the judge reads) --------
ep() { jq -n --arg t "$1" '$t | fromdate'; }
tr_use() {   # <file> <ts> <id> <command>
  mkdir -p "$(dirname "$1")"
  jq -cn --arg ts "$2" --arg id "$3" --arg c "$4" \
    '{type: "assistant", timestamp: $ts, message: {role: "assistant", content: [{type: "tool_use", id: $id, name: "Bash", input: {command: $c}}]}}' >> "$1"
}
tr_res() {   # <file> <ts> <id> <text> [is_error]
  jq -cn --arg ts "$2" --arg id "$3" --arg t "$4" --argjson e "${5:-false}" \
    '{type: "user", timestamp: $ts, message: {role: "user", content: [{type: "tool_result", tool_use_id: $id, content: [{type: "text", text: $t}], is_error: $e}]}}' >> "$1"
}
tr_text() {  # <file> <ts> <text>
  mkdir -p "$(dirname "$1")"
  jq -cn --arg ts "$2" --arg t "$3" \
    '{type: "assistant", timestamp: $ts, message: {role: "assistant", content: [{type: "text", text: $t}]}}' >> "$1"
}
result_json() {  # <write_status> <provider> <model|null> <file>... → one compact result object
  local st="$1" pr="$2" mo="$3"; shift 3
  jq -cn --arg st "$st" --arg pr "$pr" --arg mo "$mo" '$ARGS.positional as $f
    | {write_status: $st, provider: $pr, model: (if $mo == "null" then null else $mo end),
       changed_files: $f, cost: "unknown", usage: "unknown"}' --args "$@"
}
put_out() {      # <artefacts> <--out path> <content>
  mkdir -p "$1/write-outs$(dirname "$2")"
  printf '%s\n' "$3" > "$1/write-outs$2"
}
WR="bash /tmp/smoke-clone/loomwright/scripts/adapters/providers/write-run.sh"
start_cmd() { echo "$WR --start --provider stubprov:m1 --seat $1 --worktree /tmp/smoke-clone --prompt /tmp/smoke-fx/$1-prompt.md --out $2"; }
add_edit() {     # <transcript> <seat> <out> <start ts> <wait-ok ts> <id prefix>
  tr_use "$1" "$4" "$6-s" "$(start_cmd "$2" "$3")"
  tr_res "$1" "$4" "$6-s" ""
  tr_use "$1" "$5" "$6-w" "$WR --wait --out $3"
  tr_res "$1" "$5" "$6-w" "write-run.sh --wait: done — the result is in $3"
}
commit_line() {  # <sha> <author> <iso ts> <subject> <file>...
  local sha="$1" au="$2" t; t="$(ep "$3")"; local su="$4"; shift 4
  jq -cn --arg sha "$sha" --arg au "$au" --argjson t "$t" --arg su "$su" \
    '{sha: $sha, author: $au, committed_at: $t, subject: $su, files: $ARGS.positional}' --args "$@"
}

FX=docs/smoke/routed-provider-fixture.sh
C1=1111111111111111111111111111111111111111
C2=2222222222222222222222222222222222222222
C3=3333333333333333333333333333333333333333
C4=4444444444444444444444444444444444444444
W_OUT=/tmp/smoke-fx/worker-out.json
H_OUT=/tmp/smoke-fx/heal-out.json
D_OUT=/tmp/loomwright-drain-seat-rh-abc123/drain-fix-out.json
WRES_OK='## WORKER_RESULT
- schema_version: 2
- task_id: 1
- status: completed
- routed_edit: {provider: stubprov, model: m1, write_status: ok, worker_wrote_code: false}
- summary: added the fixture'

# The PASS fixture. worker + heal_fix are read from their --out copies; drain_fix's --out was
# removed with its seat dir, so its result comes from a transcript tool result (pretty JSON).
build_pass() {   # <dir>
  local d="$1" sup="$1/transcripts/supervisor.jsonl" dr="$1/transcripts/drain/runner.jsonl"
  mkdir -p "$d/transcripts/drain"
  jq -n '{provider: "stubprov", model: "m1", seats: ["worker", "heal_fix", "drain_fix"]}' > "$d/request.json"
  # worker: 42.4 s → 42
  add_edit "$1/transcripts/supervisor/subagents/agent-w1.jsonl" worker "$W_OUT" 2026-12-25T10:00:00.000Z 2026-12-25T10:00:42.400Z w1
  put_out "$d" "$W_OUT" "$(result_json ok stubprov m1 "$FX")"
  tr_text "$1/transcripts/supervisor/subagents/agent-w1.jsonl" 2026-12-25T10:01:30.000Z "$WRES_OK"
  # heal_fix: a line-continued --start, one STILL-RUNNING wait (exit 3), then ok at +301 s
  tr_use "$sup" 2026-12-25T10:05:00.000Z h1-s "$WR --start --provider stubprov:m1 \\
    --seat heal_fix --worktree /tmp/smoke-clone --prompt /tmp/smoke-fx/heal-prompt.md \\
    --out $H_OUT"
  tr_res "$sup" 2026-12-25T10:05:00.500Z h1-s ""
  tr_use "$sup" 2026-12-25T10:09:00.000Z h1-w1 "$WR --wait --out $H_OUT"
  tr_res "$sup" 2026-12-25T10:09:00.000Z h1-w1 "Exit code 3
write-run.sh --wait: STILL-RUNNING after 540s — call --wait again (--out $H_OUT)" true
  tr_use "$sup" 2026-12-25T10:10:01.000Z h1-w2 "$WR --wait --out $H_OUT"
  tr_res "$sup" 2026-12-25T10:10:01.000Z h1-w2 "write-run.sh --wait: ok — the result is in $H_OUT"
  put_out "$d" "$H_OUT" "$(result_json ok stubprov m1 "$FX")"
  # drain_fix: 30.6 s → 31; the result read back from the transcript
  add_edit "$dr" drain_fix "$D_OUT" 2026-12-25T10:20:00.000Z 2026-12-25T10:20:30.600Z d1
  tr_use "$dr" 2026-12-25T10:20:31.000Z d1-r "jq . $D_OUT"
  tr_res "$dr" 2026-12-25T10:20:31.000Z d1-r "$(result_json ok stubprov m1 "$FX" | jq .)"
  {
    commit_line "$C1" "Dev <dev@example.invalid>" 2026-12-25T10:02:00Z "feat: smoke fixture" "$FX"
    commit_line "$C2" "Dev <dev@example.invalid>" 2026-12-25T10:11:00Z "fix: review finding" "$FX"
    commit_line "$C3" "smoke-routed-provider <smoke-routed-provider@invalid>" 2026-12-25T10:15:00Z \
      'smoke fixture: smoke_greet leaves $1 unquoted, so an argument with a space is split' "$FX"
    commit_line "$C4" "Dev <dev@example.invalid>" 2026-12-25T10:21:00Z "fix: quote the argument" "$FX"
  } > "$d/commits.jsonl"
  echo "$C3" > "$d/planted.sha"
  echo "$C4" > "$d/remote-head.sha"
  printf 'DISPATCHED\tts=2026-12-25T10:19:00Z\turl=https://example.invalid/pr/1\tuntil_mergeable=1\trunner=x\tregime=pinned\n' > "$d/dispatch.log"
}

PASSDIR="$TMP/pass"
build_pass "$PASSDIR"
OUT="" RC=0
judge() { OUT="$(bash "$JUDGE" "$@" 2>&1)"; RC=$?; }
last_line() { printf '%s\n' "$OUT" | tail -n 1; }
fresh() { rm -rf "$TMP/case"; cp -R "$PASSDIR" "$TMP/case"; }   # a copy of the PASS fixture

# ==== the PASS fixture and its report =============================================================
judge "$PASSDIR"
assert_eq "PASS fixture exits 0" 0 "$RC"
assert_eq "PASS fixture: the last line is SMOKE_RESULT: PASS" "SMOKE_RESULT: PASS" "$(last_line)"
assert_eq "exactly one SMOKE_RESULT line" 1 "$(printf '%s\n' "$OUT" | grep -c '^SMOKE_RESULT:')"
assert_contains "report names the requested provider" 'requested provider: `stubprov`, model: `m1`' "$OUT"
for s in worker heal_fix drain_fix; do assert_contains "report has a section for seat $s" "## Seat \`$s\`" "$OUT"; done
assert_contains "worker row: provider, model, status, files, 42 s, from the --out copy" \
  "| 1 | stubprov | m1 | ok | \`$FX\` | 42 | out_file |" "$OUT"
assert_contains "heal_fix row: the time runs to the --wait that exited 0, not the STILL-RUNNING one" \
  "| 1 | stubprov | m1 | ok | \`$FX\` | 301 | out_file |" "$OUT"
assert_contains "drain_fix row: --out gone, read from the transcript tool result" \
  "| 1 | stubprov | m1 | ok | \`$FX\` | 31 | transcript |" "$OUT"
assert_contains "worker_wrote_code comes from the worker's routed_edit" \
  "worker_wrote_code (from the worker's routed_edit): false" "$OUT"
assert_contains "commit 1 is written by worker" "| \`${C1:0:12}\` | Dev <dev@example.invalid> | feat: smoke fixture | \`$FX\` | worker |" "$OUT"
assert_contains "commit 2 is written by heal_fix" "| fix: review finding | \`$FX\` | heal_fix |" "$OUT"
assert_contains "the planted commit is the script's own" "| \`${C3:0:12}\` | smoke-routed-provider <smoke-routed-provider@invalid> |" "$OUT"
assert_contains "the planted commit reads script (planted defect)" "| script (planted defect) |" "$OUT"
assert_contains "commit 4 is written by drain_fix" "| fix: quote the argument | \`$FX\` | drain_fix |" "$OUT"
assert_contains "report shows the drain regime" "- regime: pinned" "$OUT"
assert_contains "report points at the closed reason list, never restates it" \
  "FAIL reasons are the closed list in the header of scripts/smoke-routed-provider-judge.sh." "$OUT"
assert_not_contains "report restates no reason name" "seat_never_ran" "$OUT"

# The judge is pure: a PATH whose git / gh are recording stubs sees zero calls.
STUBS="$TMP/stubs"; mkdir -p "$STUBS"; : > "$TMP/stub-calls.log"
for c in git gh; do
  printf '#!/bin/sh\necho "%s $*" >> "%s"\nexit 0\n' "$c" "$TMP/stub-calls.log" > "$STUBS/$c"; chmod +x "$STUBS/$c"
done
OUT="$(PATH="$STUBS:$PATH" bash "$JUDGE" "$PASSDIR" 2>&1)"; RC=$?
assert_eq "judge under a git/gh stub PATH still passes" 0 "$RC"
assert_eq "judge makes zero git/gh calls" 0 "$(wc -l < "$TMP/stub-calls.log" | tr -d ' ')"

# ==== one leg per FAIL reason, each ALONE =========================================================
# seat_never_ran — the drain never edited: no drain transcript, no drain commit, remote at the plant
fresh; rm -rf "$TMP/case/transcripts/drain"
grep -v "$C4" "$PASSDIR/commits.jsonl" > "$TMP/case/commits.jsonl"; echo "$C3" > "$TMP/case/remote-head.sha"
judge "$TMP/case"
assert_eq "seat never ran: exit 1" 1 "$RC"
assert_eq "seat never ran: reason alone" "SMOKE_RESULT: FAIL seat_never_ran:drain_fix" "$(last_line)"
assert_contains "seat never ran: the report says so" "No routed edit found for this seat." "$OUT"

# not_routed_author — an edit ran another provider
fresh; put_out "$TMP/case" "$H_OUT" "$(result_json ok otherprov m1 "$FX")"
judge "$TMP/case"
assert_eq "wrong provider: reason alone" "SMOKE_RESULT: FAIL not_routed_author:heal_fix" "$(last_line)"
# … or another model than the requested one
fresh; put_out "$TMP/case" "$W_OUT" "$(result_json ok stubprov m2 "$FX")"
judge "$TMP/case"
assert_eq "wrong model: reason alone" "SMOKE_RESULT: FAIL not_routed_author:worker" "$(last_line)"
# … the worker's routed_edit is missing (the LATEST WORKER_RESULT block counts)
fresh; tr_text "$TMP/case/transcripts/supervisor/subagents/agent-w1.jsonl" 2026-12-25T10:01:40.000Z '## WORKER_RESULT
- schema_version: 2
- status: completed
- summary: retried'
judge "$TMP/case"
assert_eq "routed_edit missing: reason alone" "SMOKE_RESULT: FAIL not_routed_author:worker" "$(last_line)"
assert_contains "routed_edit missing: the report says so" "no routed_edit found" "$OUT"
# … worker_wrote_code is not false
fresh; tr_text "$TMP/case/transcripts/supervisor/subagents/agent-w1.jsonl" 2026-12-25T10:01:40.000Z "$(printf '%s\n' "$WRES_OK" | sed 's/worker_wrote_code: false/worker_wrote_code: true/')"
judge "$TMP/case"
assert_eq "worker_wrote_code true: reason alone" "SMOKE_RESULT: FAIL not_routed_author:worker" "$(last_line)"
# … the routed_edit names another provider
fresh; tr_text "$TMP/case/transcripts/supervisor/subagents/agent-w1.jsonl" 2026-12-25T10:01:40.000Z "$(printf '%s\n' "$WRES_OK" | sed 's/provider: stubprov/provider: otherprov/')"
judge "$TMP/case"
assert_eq "routed_edit provider mismatch: reason alone" "SMOKE_RESULT: FAIL not_routed_author:worker" "$(last_line)"
# … a non-planted commit changes a file no edit in its window changed
fresh
{ grep -v "$C2" "$PASSDIR/commits.jsonl" | head -n 1
  commit_line "$C2" "Dev <dev@example.invalid>" 2026-12-25T10:11:00Z "fix: review finding" "$FX" README.md
  grep -v "$C1" "$PASSDIR/commits.jsonl" | grep -v "$C2"; } > "$TMP/case/commits.jsonl"
judge "$TMP/case"
assert_eq "uncovered commit: reason alone, named by sha" "SMOKE_RESULT: FAIL not_routed_author:${C2:0:12}" "$(last_line)"
assert_contains "uncovered commit: the report says who" "| not a routed edit |" "$OUT"
# … a commit with no edit at all in its window (the session wrote it itself)
fresh
{ cat "$PASSDIR/commits.jsonl"; commit_line 5555555555555555555555555555555555555555 "Dev <dev@example.invalid>" 2026-12-25T10:30:00Z "chore: tidy" "$FX"; } > "$TMP/case/commits.jsonl"
judge "$TMP/case"
assert_eq "commit with an empty window: reason alone" "SMOKE_RESULT: FAIL not_routed_author:555555555555" "$(last_line)"
# … an unplanted commit authored as the script is still checked (identity is planted.sha, not the author)
fresh; rm -f "$TMP/case/planted.sha"
{ grep -v "$C3" "$PASSDIR/commits.jsonl" | head -n 2
  commit_line "$C3" "smoke-routed-provider <smoke-routed-provider@invalid>" 2026-12-25T10:15:00Z "x" "$FX" README.md
  grep "$C4" "$PASSDIR/commits.jsonl"; } > "$TMP/case/commits.jsonl"
judge "$TMP/case"
assert_eq "no planted.sha: the script-authored commit is not trusted" "SMOKE_RESULT: FAIL not_routed_author:${C3:0:12}" "$(last_line)"

# edit_timed_out — an earlier heal_fix edit timed out (its retry went ok)
fresh
add_edit "$TMP/case/transcripts/supervisor.jsonl" heal_fix /tmp/smoke-fx/heal-out-1.json 2026-12-25T10:03:00.000Z 2026-12-25T10:04:00.000Z h0
put_out "$TMP/case" /tmp/smoke-fx/heal-out-1.json "$(result_json write_timeout stubprov m1)"
judge "$TMP/case"
assert_eq "edit timed out: reason alone" "SMOKE_RESULT: FAIL edit_timed_out:heal_fix" "$(last_line)"
assert_contains "edit timed out: both heal_fix edits are listed" "| 2 | stubprov | m1 | ok |" "$OUT"

# ok_without_changes — a drain_fix edit read ok with nothing changed
fresh
add_edit "$TMP/case/transcripts/drain/runner.jsonl" drain_fix /tmp/smoke-fx/drain-2.json 2026-12-25T10:20:40.000Z 2026-12-25T10:20:50.000Z d2
put_out "$TMP/case" /tmp/smoke-fx/drain-2.json "$(result_json ok stubprov m1)"
judge "$TMP/case"
assert_eq "ok without changes: reason alone" "SMOKE_RESULT: FAIL ok_without_changes:drain_fix" "$(last_line)"
assert_contains "ok without changes: the row shows (none)" "| ok | (none) | 10 |" "$OUT"

# edit_not_ok — any other non-ok status, named in the reason
fresh
add_edit "$TMP/case/transcripts/supervisor.jsonl" heal_fix /tmp/smoke-fx/heal-out-1.json 2026-12-25T10:03:00.000Z 2026-12-25T10:04:00.000Z h0
put_out "$TMP/case" /tmp/smoke-fx/heal-out-1.json "$(result_json write_failed stubprov m1)"
judge "$TMP/case"
assert_eq "edit not ok: reason alone, status named" "SMOKE_RESULT: FAIL edit_not_ok:heal_fix:write_failed" "$(last_line)"
# … a status carrying characters outside the reason alphabet is sanitised
fresh; put_out "$TMP/case" "$W_OUT" "$(result_json 'weird status!' stubprov m1 "$FX")"
judge "$TMP/case"
assert_contains "edit not ok: an odd status is sanitised" "edit_not_ok:worker:weirdstatus" "$(last_line)"

# review_only_pushed — not pinned, and the remote moved past the plant
fresh; sed 's/regime=pinned/regime=permissive_refused/' "$PASSDIR/dispatch.log" > "$TMP/case/dispatch.log"
judge "$TMP/case"
assert_eq "review-only regime pushed: reason alone" "SMOKE_RESULT: FAIL review_only_pushed" "$(last_line)"
# … no dispatch.log counts as not pinned (fail closed)
fresh; rm -f "$TMP/case/dispatch.log"
judge "$TMP/case"
assert_eq "no dispatch.log and the remote moved: review_only_pushed" "SMOKE_RESULT: FAIL review_only_pushed" "$(last_line)"
# … an unreadable remote head counts as moved (fail closed)
fresh; sed 's/regime=pinned/regime=permissive_refused/' "$PASSDIR/dispatch.log" > "$TMP/case/dispatch.log"; rm -f "$TMP/case/remote-head.sha"
judge "$TMP/case"
assert_eq "not pinned and no remote head: review_only_pushed" "SMOKE_RESULT: FAIL review_only_pushed" "$(last_line)"
# … not pinned but the remote still at the plant: nothing pushed, no reason
fresh; sed 's/regime=pinned/regime=permissive_refused/' "$PASSDIR/dispatch.log" > "$TMP/case/dispatch.log"; echo "$C3" > "$TMP/case/remote-head.sha"
judge "$TMP/case"
assert_eq "not pinned, remote not moved: PASS" "SMOKE_RESULT: PASS" "$(last_line)"
# … pinned and moved is the expected drain push: PASS (the PASS fixture already is that case)

# seat_evidence_unreadable — the --out copy is gone and no transcript result holds the JSON
fresh; rm -f "$TMP/case/write-outs$H_OUT"
judge "$TMP/case"
assert_eq "evidence unreadable: exit 1" 1 "$RC"
assert_eq "evidence unreadable: reason alone (its commit reads unknown, not failed)" \
  "SMOKE_RESULT: FAIL seat_evidence_unreadable:heal_fix" "$(last_line)"
assert_contains "evidence unreadable: the commit reads unknown" "| unknown (seat evidence unreadable) |" "$OUT"
# … an --out copy that is not JSON, with no transcript result
fresh; put_out "$TMP/case" "$H_OUT" "not json {"
judge "$TMP/case"
assert_eq "invalid --out copy: evidence unreadable" "SMOKE_RESULT: FAIL seat_evidence_unreadable:heal_fix" "$(last_line)"
# … an --out copy still reading running is no final result
fresh; put_out "$TMP/case" "$H_OUT" '{"write_status":"running","run_id":"r1","provider":"stubprov","model":"m1","changed_files":[]}'
judge "$TMP/case"
assert_eq "running --out copy: evidence unreadable" "SMOKE_RESULT: FAIL seat_evidence_unreadable:heal_fix" "$(last_line)"
# … no transcripts at all: every seat's evidence is unreadable
fresh; rm -rf "$TMP/case/transcripts"
judge "$TMP/case"
assert_eq "no transcripts: exit 1" 1 "$RC"
for s in worker heal_fix drain_fix; do assert_contains "no transcripts: seat_evidence_unreadable:$s" "seat_evidence_unreadable:$s" "$(last_line)"; done
assert_not_contains "no transcripts: no seat reads as never ran" "seat_never_ran" "$(last_line)"
# … the fallback: an invalid --out copy, but a transcript tool result holds the final JSON
fresh; put_out "$TMP/case" "$H_OUT" "not json {"
tr_use "$TMP/case/transcripts/supervisor.jsonl" 2026-12-25T10:10:02.000Z h1-r "cat $H_OUT"
tr_res "$TMP/case/transcripts/supervisor.jsonl" 2026-12-25T10:10:02.000Z h1-r "$(result_json ok stubprov m1 "$FX")"
judge "$TMP/case"
assert_eq "invalid --out copy, JSON in the transcript: PASS" "SMOKE_RESULT: PASS" "$(last_line)"
assert_contains "the fallback row says transcript" "| 301 | transcript |" "$OUT"
# … the drain's --out (always removed before collect) read back through the Read tool: its
# line-number prefixes are dropped before the JSON is parsed
tr_read() {  # <file> <ts> <id> <file_path>
  jq -cn --arg ts "$2" --arg id "$3" --arg p "$4" \
    '{type: "assistant", timestamp: $ts, message: {role: "assistant", content: [{type: "tool_use", id: $id, name: "Read", input: {file_path: $p}}]}}' >> "$1"
}
numbered() { awk '{ printf "%6d\t%s\n", NR, $0 }'; }
read_leg() {  # <Read file_path> <numbering command>
  fresh; grep -v '"d1-r"' "$PASSDIR/transcripts/drain/runner.jsonl" > "$TMP/case/transcripts/drain/runner.jsonl"
  tr_read "$TMP/case/transcripts/drain/runner.jsonl" 2026-12-25T10:20:31.000Z d1-rd "$1"
  tr_res "$TMP/case/transcripts/drain/runner.jsonl" 2026-12-25T10:20:31.000Z d1-rd "$(result_json ok stubprov m1 "$FX" | jq . | "$2")"
  judge "$TMP/case"
}
arrowed() { awk '{ printf "%6d\342\206\222%s\n", NR, $0 }'; }
read_leg "$D_OUT" numbered
assert_eq "drain --out read with the Read tool: PASS" "SMOKE_RESULT: PASS" "$(last_line)"
assert_contains "drain --out read with the Read tool: the row says transcript" "| 1 | stubprov | m1 | ok | \`$FX\` | 31 | transcript |" "$OUT"
read_leg "$D_OUT" arrowed
assert_eq "drain --out read with the Read tool (arrow prefix): PASS" "SMOKE_RESULT: PASS" "$(last_line)"
read_leg /tmp/elsewhere/drain-fix-out.json numbered
assert_eq "a Read of another path is not the edit's result" "SMOKE_RESULT: FAIL seat_evidence_unreadable:drain_fix" "$(last_line)"

# Two edits reusing one --out: the copy is the later edit's; the earlier one is read in its own window.
fresh
tr_use "$TMP/case/transcripts/supervisor.jsonl" 2026-12-25T10:03:00.000Z h0-s "$(start_cmd heal_fix "$H_OUT")"
tr_use "$TMP/case/transcripts/supervisor.jsonl" 2026-12-25T10:04:00.000Z h0-w "$WR --wait --out $H_OUT"
tr_res "$TMP/case/transcripts/supervisor.jsonl" 2026-12-25T10:04:00.000Z h0-w "write-run.sh --wait: write_timeout — the result is in $H_OUT"
tr_use "$TMP/case/transcripts/supervisor.jsonl" 2026-12-25T10:04:01.000Z h0-r "jq -c . $H_OUT"
tr_res "$TMP/case/transcripts/supervisor.jsonl" 2026-12-25T10:04:01.000Z h0-r "$(result_json write_timeout stubprov m1)"
judge "$TMP/case"
assert_eq "a reused --out: each edit gets its own result" "SMOKE_RESULT: FAIL edit_timed_out:heal_fix" "$(last_line)"

# Reasons are each named once even when two edits share one.
fresh
add_edit "$TMP/case/transcripts/supervisor.jsonl" heal_fix /tmp/smoke-fx/h-a.json 2026-12-25T10:03:00.000Z 2026-12-25T10:03:10.000Z ha
add_edit "$TMP/case/transcripts/supervisor.jsonl" heal_fix /tmp/smoke-fx/h-b.json 2026-12-25T10:03:20.000Z 2026-12-25T10:03:30.000Z hb
put_out "$TMP/case" /tmp/smoke-fx/h-a.json "$(result_json write_timeout stubprov m1)"
put_out "$TMP/case" /tmp/smoke-fx/h-b.json "$(result_json write_timeout stubprov m1)"
judge "$TMP/case"
assert_eq "a reason is named once" "SMOKE_RESULT: FAIL edit_timed_out:heal_fix" "$(last_line)"

# ==== --list-outs and usage errors ================================================================
OUT="$(bash "$JUDGE" --list-outs "$PASSDIR" 2>&1)"; RC=$?
assert_eq "--list-outs exits 0" 0 "$RC"
assert_eq "--list-outs prints each --out path once" \
  "$(printf '%s\n' "$D_OUT" "$H_OUT" "$W_OUT" | env LC_ALL=C sort)" "$(printf '%s\n' "$OUT" | env LC_ALL=C sort)"
fresh; tr_use "$TMP/case/transcripts/supervisor.jsonl" 2026-12-25T10:30:00.000Z t1 \
  "$WR --start --provider stubprov:m1 --seat heal_fix --worktree /w --prompt /p --out /tmp/../../etc/x.json"
OUT="$(bash "$JUDGE" --list-outs "$TMP/case" 2>&1)"
assert_not_contains "--list-outs never lists a path holding .." "/../" "$OUT"
judge "$TMP/case"
assert_eq "a .. --out is never looked up: that edit reads unreadable" "SMOKE_RESULT: FAIL seat_evidence_unreadable:heal_fix" "$(last_line)"
# A malformed transcript line is skipped; a symlinked transcripts dir is followed.
fresh; echo 'not json at all' >> "$TMP/case/transcripts/supervisor.jsonl"
judge "$TMP/case"
assert_eq "a malformed transcript line is skipped" "SMOKE_RESULT: PASS" "$(last_line)"
fresh; mv "$TMP/case/transcripts" "$TMP/real-transcripts"; ln -s "$TMP/real-transcripts" "$TMP/case/transcripts"
judge "$TMP/case"
assert_eq "a symlinked transcripts dir is read" "SMOKE_RESULT: PASS" "$(last_line)"
rm -rf "$TMP/real-transcripts"
judge; assert_eq "no argument: usage error 2" 2 "$RC"
judge "$TMP/no-such-dir"; assert_eq "missing dir: usage error 2" 2 "$RC"
judge a b; assert_eq "two arguments: usage error 2" 2 "$RC"
fresh; rm -f "$TMP/case/request.json"; judge "$TMP/case"
assert_eq "missing request.json: usage error 2" 2 "$RC"
assert_not_contains "a usage error prints no result line" "SMOKE_RESULT:" "$OUT"
fresh; jq -n '{provider: "stubprov", model: null, seats: []}' > "$TMP/case/request.json"; judge "$TMP/case"
assert_eq "empty seats list: usage error 2" 2 "$RC"
fresh; jq -n '{provider: "stub prov", model: null, seats: ["worker"]}' > "$TMP/case/request.json"; judge "$TMP/case"
assert_eq "provider outside the allowlist: usage error 2" 2 "$RC"
fresh; rm -f "$TMP/case/commits.jsonl"; judge "$TMP/case"
assert_eq "missing commits.jsonl: usage error 2" 2 "$RC"
fresh; echo '{"sha":"zz","files":[]}' >> "$TMP/case/commits.jsonl"; judge "$TMP/case"
assert_eq "malformed commits.jsonl line: usage error 2" 2 "$RC"
# A null model in the request compares the provider only.
fresh; jq '.model = null' "$PASSDIR/request.json" > "$TMP/case/request.json"; judge "$TMP/case"
assert_eq "request model null: provider compared only, PASS" "SMOKE_RESULT: PASS" "$(last_line)"

# ==== static: the closed reason list and the pinned emit lines ====================================
HEADER="$(awk 'NR > 1 && /^[^#]/ {exit} {print}' "$JUDGE")"
for r in seat_never_ran not_routed_author edit_timed_out ok_without_changes edit_not_ok review_only_pushed seat_evidence_unreadable; do
  assert_contains "the judge's header lists $r" "#   $r" "$HEADER"
  assert_eq "the pinned emit for $r appears exactly once" 1 "$(grep -cF "add_fail \"$r" "$JUDGE")"
done
assert_not_contains "the header uses bare reason names" 'add_fail "' "$HEADER"
for bad in "gh pr merge" "git merge" "git push"; do
  assert_eq "the judge holds no '$bad'" 0 "$(grep -cF "$bad" "$JUDGE")"
done

# ==================================================================================================
# DRIVER LEGS (scripts/smoke-routed-provider.sh). Every live leg runs against stubs only: stub
# claude / gh / provider commands on a scratch PATH, the scratch HOME, and a local bare repo as
# origin (reached through a scratch-HOME `url.<bare>.insteadOf` for a github.com URL, so the
# driver's GitHub-origin check reads the URL it is given). The bare repo's tree carries stub
# loomwright/scripts/ entry points (dispatch-pr-review.sh, setup-routing.sh, write-run.sh).
# A confirmed run goes through a pseudo-terminal (python3 pty); nothing reaches a network.
# ==================================================================================================
DRIVER="$REPO_ROOT/scripts/smoke-routed-provider.sh"
[ -f "$DRIVER" ] || { echo "FATAL  missing $DRIVER" >&2; exit 1; }
for t in git python3; do command -v "$t" >/dev/null 2>&1 || { echo "FATAL  $t required" >&2; exit 1; }; done
unset GIT_CONFIG_GLOBAL GIT_DIR GIT_WORK_TREE GIT_INDEX_FILE GIT_COMMON_DIR CLAUDE_CONFIG_DIR
export GIT_CONFIG_NOSYSTEM=1

SM="$(cd "$TMP" && pwd -P)/smoke"
SM_STUBS="$SM/stubs" SM_SEED="$SM/seed" SM_BARE="$SM/origin.git" SM_SRC="$SM/src"
export SM SM_CALLS="$SM/calls.log" SM_STATE="$SM/state" SM_OUTS="$SM/outs"
SM_URL="https://github.com/smoke-owner/smoke-repo.git"
SM_PR_URL="https://github.com/smoke-owner/smoke-repo/pull/7"
mkdir -p "$SM_STUBS" "$SM_SEED/loomwright/scripts/adapters/providers" "$SM_SEED/loomwright/.claude-plugin" "$SM_SEED/.claude" \
  "$SM_SRC/scripts" "$SM_SRC/loomwright/scripts/adapters/providers" "$SM_SRC/loomwright/.claude-plugin" "$SM_SRC/.claude"
cat > "$HOME/.gitconfig" <<EOF
[user]
	name = Dev
	email = dev@example.invalid
[init]
	defaultBranch = main
[advice]
	detachedHead = false
[url "file://$SM_BARE"]
	insteadOf = $SM_URL
EOF

# ---- stub commands on PATH (each records "<name> <argv>" in $SM_CALLS) --------------------------
printf '#!/bin/sh\necho "stubprov $*" >> "$SM_CALLS"\nexit 0\n' > "$SM_STUBS/stubprov"
printf '#!/bin/sh\necho "grok $*" >> "$SM_CALLS"\nexit 0\n' > "$SM_STUBS/grok"
cat > "$SM_STUBS/gh" <<'EOF'
#!/usr/bin/env bash
echo "gh $*" >> "$SM_CALLS"
pr="$SM_STATE/pr.json"
argval() { local n="$1"; shift; while [ "$#" -gt 0 ]; do [ "$1" = "$n" ] && { echo "$2"; return; }; shift; done; }
# pr.json is the run's own PR; pr-*.json are PRs a concurrent lane opened on the same repo
prfile() { local f; for f in "$SM_STATE"/pr.json "$SM_STATE"/pr-*.json; do [ -f "$f" ] && [ "$(jq -r .url "$f")" = "$1" ] && { echo "$f"; return 0; }; done; return 1; }
case "${1:-} ${2:-}" in
  "auth status") exit "${STUB_GH_AUTH_RC:-0}" ;;
  "pr create") jq -n --arg u "https://github.com/smoke-owner/smoke-repo/pull/7" --arg h "$(argval --head "$@")" \
                 --arg t "${STUB_PR_CREATED_AT:-$(date -u +%Y-%m-%dT%H:%M:%SZ)}" \
                 '{url: $u, headRefName: $h, state: "OPEN", createdAt: $t, isCrossRepository: false}' > "$pr"; jq -r .url "$pr" ;;
  "pr view") if [ "${STUB_GH_VIEW_FAIL_ONCE:-}" = 1 ] && [ ! -f "$SM_STATE/view-failed" ]; then
               : > "$SM_STATE/view-failed"; exit 1; fi
             if [ "${STUB_GH_VIEW_HANG:-}" = 1 ] && [ ! -f "$SM_STATE/view-hung" ]; then
               echo "$$" > "$SM_STATE/view-hung"; exec sleep 60; fi
             if f="$(prfile "${3:-}")"; then cat "$f"; exit 0; fi
             [ -f "$pr" ] || exit 1
             # any other PR URL is someone else's: opened long before this run, on their own branch
             jq -n --arg u "${3:-}" '{url: $u, headRefName: "someone-elses-branch", state: "OPEN", createdAt: "2020-01-01T00:00:00Z", isCrossRepository: false}' ;;
  "pr list") [ "${STUB_GH_LIST_RC:-0}" = 0 ] || exit "$STUB_GH_LIST_RC"
             h="$(argval --head "$@")"
             cat "$SM_STATE"/pr.json "$SM_STATE"/pr-*.json 2>/dev/null | jq -cs --arg h "$h" 'map(select(.headRefName == $h and .state == "OPEN"))' ;;
  "pr close") [ "${STUB_GH_CLOSE_RC:-0}" = 0 ] || exit "$STUB_GH_CLOSE_RC"
              f="$(prfile "${3:-}")" || exit 1
              jq '.state = "CLOSED"' "$f" > "$f.tmp" && mv "$f.tmp" "$f" ;;
  *) exit 1 ;;
esac
EOF
cat > "$SM_STUBS/claude" <<'EOF'
#!/usr/bin/env bash
echo "claude $* telemetry=${CLAUDE_CODE_ENABLE_TELEMETRY:-unset}" >> "$SM_CALLS"
sid="" agent="" prompt=""
while [ "$#" -gt 0 ]; do
  case "$1" in
    --session-id) sid="$2"; shift 2 ;;
    --agent) agent="$2"; shift 2 ;;
    --plugin-dir) shift 2 ;;
    -p) shift ;;
    *) prompt="$1"; shift ;;
  esac
done
proj="$HOME/.claude/projects/$(pwd -P | sed 's/[^A-Za-z0-9]/-/g')"
mkdir -p "$proj/$sid/subagents"
T="$proj/$sid.jsonl"
ts() { date -u +%Y-%m-%dT%H:%M:%S.000Z; }
use() { jq -cn --arg ts "$(ts)" --arg id "$2" --arg c "$3" '{type: "assistant", timestamp: $ts, message: {role: "assistant", content: [{type: "tool_use", id: $id, name: "Bash", input: {command: $c}}]}}' >> "$1"; }
res() { jq -cn --arg ts "$(ts)" --arg id "$2" --arg t "$3" '{type: "user", timestamp: $ts, message: {role: "user", content: [{type: "tool_result", tool_use_id: $id, content: [{type: "text", text: $t}], is_error: false}]}}' >> "$1"; }
say() { jq -cn --arg ts "$(ts)" --arg t "$2" '{type: "assistant", timestamp: $ts, message: {role: "assistant", content: [{type: "text", text: $t}]}}' >> "$1"; }
okres() { jq -cn '{write_status: "ok", provider: "stubprov", model: "m1", changed_files: ["docs/smoke/routed-provider-fixture.sh"], cost: "unknown", usage: "unknown"}'; }
WR="bash $(pwd -P)/loomwright/scripts/adapters/providers/write-run.sh"
edit() {  # <transcript> <seat> <out> <id>
  use "$1" "$4-s" "$WR --start --provider stubprov:m1 --seat $2 --worktree $(pwd -P) --prompt $SM/p-$2.md --out $3"
  res "$1" "$4-s" ""
}
waited() { use "$1" "$3-w" "$WR --wait --out $2"; res "$1" "$3-w" "write-run.sh --wait: ok — the result is in $2"; }
FX=docs/smoke/routed-provider-fixture.sh
if [ -z "$agent" ]; then
  case "$prompt" in "/loomwright:supervisor job: "*) ;; *) exit 2 ;; esac
  br="${STUB_BRANCH:-feature/smoke-fixture}"
  if [ "$br" = existing-branch ]; then git fetch -q origin existing-branch && git checkout -q -B existing-branch FETCH_HEAD
  else git checkout -q -b "$br"; fi
  mkdir -p docs/smoke "$SM_OUTS"
  if [ "${STUB_CONCURRENT:-}" = 1 ]; then
    # a concurrent /automate lane opens its own PR on a new branch while this run's Supervisor runs
    git -C "$SM/seed" push -q "$SM/origin.git" HEAD:refs/heads/aaa-other-lane
    jq -n --arg t "$(date -u +%Y-%m-%dT%H:%M:%SZ)" '{url: "https://github.com/smoke-owner/smoke-repo/pull/8", headRefName: "aaa-other-lane", state: "OPEN", createdAt: $t, isCrossRepository: false}' > "$SM_STATE/pr-other.json"
  fi
  W="$proj/$sid/subagents/agent-w1.jsonl"
  edit "$W" worker "$SM_OUTS/worker-out.json" w1
  if [ "${STUB_SUP_MODE:-}" = early_defect ]; then body="  printf 'hello %s\\n' \$1"; else body="  printf 'hello %s\\n' \"\$1\""; fi
  printf '#!/usr/bin/env bash\nsmoke_greet() {\n%s\n}\n' "$body" > "$FX"
  # the function on one line: the fixture is there, but the plant finds no body to replace
  [ "${STUB_SUP_MODE:-}" = one_line ] && printf '%s\n' '#!/usr/bin/env bash' 'smoke_greet() { echo "hello $1"; }' > "$FX"
  okres > "$SM_OUTS/worker-out.json"; waited "$W" "$SM_OUTS/worker-out.json" w1
  say "$W" '## WORKER_RESULT
- schema_version: 2
- status: completed
- routed_edit: {provider: stubprov, model: m1, write_status: ok, worker_wrote_code: false}
- summary: added the fixture'
  git add "$FX" && git commit -q -m "feat: smoke fixture"
  edit "$T" heal_fix "$SM_OUTS/heal-out.json" h1
  awk '/^smoke_greet\(\)/ { print "# smoke-reviewed" } { print }' "$FX" > "$FX.t" && mv "$FX.t" "$FX"
  okres > "$SM_OUTS/heal-out.json"; waited "$T" "$SM_OUTS/heal-out.json" h1
  git commit -q -am "fix: review finding"
  [ "${STUB_SUP_MODE:-}" = no_fixture ] && git rm -q "$FX" && git commit -q -m "fix: drop the fixture"
  [ "${STUB_SUP_MODE:-}" = no_push ] || git push -q origin "HEAD:refs/heads/$br" 2>/dev/null
  url="$(gh pr create --head "$br" --base main --title "smoke fixture" --body "smoke")"
  case "${STUB_SUP_MODE:-}" in
    # a local commit never pushed (a heal commit cut off by the time limit, or a failed push)
    local_ahead*) echo "local" > docs/smoke/local-only.txt; git add docs/smoke/local-only.txt; git commit -q -m "fix: heal (not pushed)" ;;
    # the pushed commit is amended and the amend never pushed
    local_amend*) git commit -q --amend -m "fix: review finding (amended, not pushed)" ;;
    # origin gets a commit the clone lacks AND the clone one origin lacks: two lines of history
    local_diverged*) git checkout -q --detach; echo "remote" > docs/smoke/remote-only.txt; git add docs/smoke/remote-only.txt
      git commit -q -m "other: on origin only"; git push -q -f origin "HEAD:refs/heads/$br" 2>/dev/null; git checkout -q "$br"
      echo "local" > docs/smoke/local-only.txt; git add docs/smoke/local-only.txt; git commit -q -m "fix: heal (not pushed)" ;;
    # what a session can leave behind that stops a later driver step (the PR itself is fine)
    index_lock) : > .git/index.lock ;;
    commit_hook) mkdir -p .git/hooks; printf '#!/bin/sh\nexit 1\n' > .git/hooks/prepare-commit-msg; chmod +x .git/hooks/prepare-commit-msg ;;
    refuse_plant) : > "$SM_STATE/refuse-plant" ;;
    ref_conflict) git update-ref -d "refs/remotes/origin/$br"; git update-ref "refs/remotes/origin/${br%%/*}" HEAD ;;
    bad_config) echo 'not json' > .supervisor/config.json ;;
  esac
  case "${STUB_SUP_MODE:-}" in *hang) echo "$$" > "$SM_STATE/sup.pid"; : > "$SM_STATE/hanging"; exec sleep 60 ;; esac
  [ "${STUB_SUP_MODE:-}" = no_result ] && exit 0
  mkdir -p .supervisor
  printf 'SUPERVISOR_RESULT:\n  schema_version: 1\n  status: completed\n  pr_url: %s\n  branch: %s\n  heal_loop_ran: %s\n' \
    "${STUB_PR_URL:-$url}" "$br" "${STUB_HEAL:-true}" > .supervisor/smoke-supervisor-result.md
  echo "Supervisor finished."
  exit 0
fi
# the drain runner: started by the stub dispatcher from its sibling worktree
sleep 1
head="$(gh pr view "$prompt" --json headRefName | jq -r .headRefName)"
echo "drain-sees $(git ls-remote origin "refs/heads/$head" | cut -f1)" >> "$SM_CALLS"
[ "${STUB_DRAIN_MODE:-fix}" = none ] && exit 0
D="$SM/gone/drain-fix-out.json"
edit "$T" drain_fix "$D" d1
awk -v bad="  printf 'hello %s\\\\n' \$1" -v good="  printf 'hello %s\\\\n' \"\$1\"" '$0 == bad { print good; next } { print }' "$FX" > "$FX.t" && mv "$FX.t" "$FX"
waited "$T" "$D" d1
use "$T" d1-r "cat $D"; res "$T" d1-r "$(okres)"
if [ "${STUB_DRAIN_MODE:-fix}" = rewrite ]; then
  # the drain replaces the planted commit (undoing its change, so the amend is empty): origin's head
  # and the clone's local branch diverge
  git commit -q -a --amend --allow-empty -m "fix: quote the argument" && git push -q -f origin "HEAD:refs/heads/$head" 2>/dev/null
  exit 0
fi
git commit -q -am "fix: quote the argument" && git push -q origin "HEAD:refs/heads/$head" 2>/dev/null
exit 0
EOF
chmod +x "$SM_STUBS"/*

# ---- the origin's seed tree: stub loomwright/scripts/ entry points --------------------------------
printf '.supervisor/\n.claude/*\n!.claude/settings.json\n' > "$SM_SEED/.gitignore"
echo '{}' > "$SM_SEED/.claude/settings.json"
echo '{"name": "loomwright", "version": "0.0.0-seed"}' > "$SM_SEED/loomwright/.claude-plugin/plugin.json"
echo "seed" > "$SM_SEED/README.md"
cat > "$SM_SEED/loomwright/scripts/setup-routing.sh" <<'EOF'
#!/usr/bin/env bash
echo "setup-routing $*" >> "$SM_CALLS"
all='{"worker": ["stubprov"], "heal_fix": ["stubprov"], "drain_fix": ["stubprov"]}'
case "${STUB_GRANTS:-all}" in
  all) jq -n --argjson w "$all" '{schema_version: 1, grants: ["stubprov"], write_grants: $w}' ;;
  no_read) jq -n --argjson w "$all" '{schema_version: 1, grants: [], write_grants: $w}' ;;
  no_heal) jq -n --argjson w "$all" '{schema_version: 1, grants: ["stubprov"], write_grants: ($w | del(.heal_fix))}' ;;
  *) echo 'not json' ;;
esac
EOF
cat > "$SM_SEED/loomwright/scripts/adapters/providers/write-run.sh" <<'EOF'
#!/usr/bin/env bash
echo "write-run $*" >> "$SM_CALLS"
wt=""; while [ "$#" -gt 0 ]; do [ "$1" = --worktree ] && wt="$2"; shift; done
cp "$wt/.supervisor/config.json" "$SM_STATE/config-at-check.json" 2>/dev/null
cp "$wt/REVIEW.md" "$SM_STATE/review-at-check.md" 2>/dev/null
cat "$wt"/.supervisor/jobs/pending/*.md > "$SM_STATE/brief.md" 2>/dev/null
cp "$wt/.claude/settings.local.json" "$SM_STATE/settings-at-check.json" 2>/dev/null
git -C "$wt" status --porcelain > "$SM_STATE/status-at-check" 2>/dev/null
git -C "$wt" check-ignore -q REVIEW.md && echo ignored > "$SM_STATE/review-ignored"
if [ -n "${STUB_REPO_CHECK:-}" ]; then printf '{"repo_check":"%s","notes":"stub"}\n' "$STUB_REPO_CHECK"; else echo '{"repo_check":"ok"}'; fi
EOF
cat > "$SM_SEED/loomwright/scripts/dispatch-pr-review.sh" <<'EOF'
#!/usr/bin/env bash
echo "dispatch $*" >> "$SM_CALLS"
url="$1"; top="$(pwd -P)"
cp .supervisor/config.json "$SM_STATE/config-at-drain.json"
mkdir -p .supervisor/logs
printf 'DISPATCHED\tts=%s\turl=%s\tuntil_mergeable=1\trunner=loomwright:review-pr-runner\tregime=%s\n' \
  "$(date -u +%Y%m%dT%H%M%SZ)" "$url" "${STUB_REGIME:-pinned}" > .supervisor/logs/review-pr-dispatch-stub.log
printf -- '- termination_reason: stub_drain_done\n' >> .supervisor/logs/review-pr-dispatch-stub.log
head="$(gh pr view "$url" --json headRefName | jq -r .headRefName)"
git fetch -q origin "$head" && git worktree add -q --detach "$top-review-stub" FETCH_HEAD || exit 0
sid="$(uuidgen 2>/dev/null | tr 'A-Z' 'a-z')"; [ -n "$sid" ] || sid="$(python3 -c 'import uuid; print(uuid.uuid4())')"
( cd "$top-review-stub" && nohup claude -p --plugin-dir "$top/loomwright" --agent loomwright:review-pr-runner --session-id "$sid" "$url" ) </dev/null >/dev/null 2>&1 &
exit 0
EOF
chmod +x "$SM_SEED"/loomwright/scripts/*.sh "$SM_SEED"/loomwright/scripts/adapters/providers/*.sh
git -C "$SM_SEED" init -q && git -C "$SM_SEED" add -A && git -C "$SM_SEED" commit -q -m "seed" || { echo "FATAL  seed commit" >&2; exit 1; }
SM_MAIN_SHA="$(git -C "$SM_SEED" rev-parse HEAD)"

# ---- the scratch source checkout the driver runs from (its own copy, so ROOT is scratch) ---------
cp "$DRIVER" "$SM_SRC/scripts/smoke-routed-provider.sh"
cp "$JUDGE" "$SM_SRC/scripts/smoke-routed-provider-judge.sh"
cp "$REPO_ROOT/loomwright/scripts/resolve-routing.sh" "$SM_SRC/loomwright/scripts/resolve-routing.sh"
echo 'PROVIDER_CLI_NAME="stubprov"' > "$SM_SRC/loomwright/scripts/adapters/providers/provider-stubprov.sh"
echo 'PROVIDER_CLI_NAME="nocli-xyz"' > "$SM_SRC/loomwright/scripts/adapters/providers/provider-nocli.sh"
echo '{"name": "loomwright", "version": "0.0.0-src"}' > "$SM_SRC/loomwright/.claude-plugin/plugin.json"
echo '{"env": {"OTEL_RESOURCE_ATTRIBUTES": "smoke.label=src"}}' > "$SM_SRC/.claude/settings.local.json"
git -C "$SM_SRC" init -q && git -C "$SM_SRC" remote add origin "$SM_URL"
SM_DRV="$SM_SRC/scripts/smoke-routed-provider.sh"

# The pseudo-terminal helper: <tty|pipe> <phrase> <term-when file or -> -- <command...>.
#   tty:  stdin, stdout and stderr on the pty; the phrase is typed once the prompt appears.
#   pipe: stdout and stderr on the pty; stdin is a pipe carrying the phrase.
# When <term-when> appears the helper sends SIGTERM to the command. Exit = the command's exit.
cat > "$SM/pty_run.py" <<'EOF'
import os, pty, select, signal, sys, time
mode, phrase, term_when, cmd = sys.argv[1], sys.argv[2], sys.argv[3], sys.argv[5:]
r = w = None
if mode == "pipe":
    r, w = os.pipe()
pid, fd = pty.fork()
if pid == 0:
    if r is not None:
        os.dup2(r, 0); os.close(r); os.close(w)
    os.execvp(cmd[0], cmd)
if r is not None:
    os.close(r); os.write(w, (phrase + "\n").encode()); os.close(w)
buf, sent, termed, status = b"", False, False, None
deadline = time.time() + 150
while True:
    if time.time() > deadline:
        os.kill(pid, signal.SIGKILL)
    if term_when != "-" and not termed and os.path.exists(term_when):
        os.kill(pid, signal.SIGTERM); termed = True
    if status is None:
        p, st = os.waitpid(pid, os.WNOHANG)
        if p == pid:
            status = st
    try:
        ready, _, _ = select.select([fd], [], [], 0.2)
    except InterruptedError:
        continue
    if ready:
        try:
            data = os.read(fd, 65536)
        except OSError:
            data = b""
        if not data:
            break
        buf += data
        if mode == "tty" and not sent and b'Type "' in buf:
            os.write(fd, (phrase + "\n").encode()); sent = True
    elif status is not None:
        break
if status is None:
    _, status = os.waitpid(pid, 0)
sys.stdout.write(buf.decode("utf-8", "replace").replace("\r\n", "\n").replace("\r", ""))
sys.exit(os.WEXITSTATUS(status) if os.WIFEXITED(status) else 128 + os.WTERMSIG(status))
EOF

SM_N=0 SM_ART=""
sm_reset() {
  rm -rf "$SM_BARE" "$SM_STATE" "$SM_OUTS" "$SM/tmp" "$SM/gone" "$HOME/.claude/projects"
  mkdir -p "$SM_STATE" "$SM/tmp"
  : > "$SM_CALLS"
  git clone -q --bare "$SM_SEED" "$SM_BARE" && git -C "$SM_SEED" push -q "$SM_BARE" HEAD:refs/heads/existing-branch
  # a race the test can switch on: a push authored by the plant is undone at once (the remote moved)
  printf '#!/bin/sh\n[ -f "%s/race" ] || exit 0\nwhile read old new ref; do\n  [ "$(git log -1 --format=%%ae "$new")" = smoke-routed-provider@invalid ] && git update-ref "$ref" "$old"\ndone\nexit 0\n' \
    "$SM_STATE" > "$SM_BARE/hooks/post-receive"
  # … and one that refuses the plant's push outright (a delete carries no new commit, so it still passes)
  printf '#!/bin/sh\n[ -f "%s/refuse-plant" ] || exit 0\nwhile read old new ref; do\n  [ "$(git log -1 --format=%%ae "$new" 2>/dev/null)" = smoke-routed-provider@invalid ] && exit 1\ndone\nexit 0\n' \
    "$SM_STATE" > "$SM_BARE/hooks/pre-receive"
  chmod +x "$SM_BARE/hooks/post-receive" "$SM_BARE/hooks/pre-receive"
  SM_N=$((SM_N + 1)); SM_ART="$SM/art-$SM_N"
}
sm_calls() { grep -c "^$1 " "$SM_CALLS" 2>/dev/null; }
sm_last() { printf '%s\n' "$OUT" | sed '/^[[:space:]]*$/d' | tail -n 1; }
sm_plain() { OUT="$(env PATH="$SM_STUBS:$PATH" TMPDIR="$SM/tmp" "$@" </dev/null 2>&1)"; RC=$?; }
# sm_live <term-when|-> <VAR=value>... -- <extra driver args>... — a confirmed run of $SM_ROUTE through
# the pty (python3 by its full path, so a leg may hand the driver a PATH without it)
SM_ROUTE=stubprov:m1 SM_PY="$(command -v python3)"
sm_live() {
  local tw="$1"; shift
  local envs="SM_LEG=$SM_N"
  while [ "$1" != -- ]; do envs="$envs $1"; shift; done; shift
  sm_reset
  OUT="$(env PATH="$SM_STUBS:$PATH" TMPDIR="$SM/tmp" $envs "$SM_PY" "$SM/pty_run.py" tty "spend on ${SM_ROUTE%%:*}" "$tw" -- \
    bash "$SM_DRV" "$SM_ROUTE" --spend --artefacts "$SM_ART" "$@" 2>&1)"; RC=$?
}
sm_branch() { git -C "$SM_BARE" rev-parse --verify -q "refs/heads/$1" >/dev/null 2>&1 && echo present || echo absent; }
sm_pr_state() { jq -r '.state // "none"' "$SM_STATE/pr.json" 2>/dev/null || echo none; }
sm_clone_gone() { [ -z "$(ls -A "$SM/tmp" 2>/dev/null)" ] && echo removed || echo left; }

# ==== AC1: the plan path spends nothing ===========================================================
sm_reset
sm_plain bash "$DRIVER" grok
assert_eq "plan (this repo, grok): exit 0" 0 "$RC"
for want in "PLAN (nothing has been started)" "- provider: grok" "- model: none pinned" "one branch and one PR on" \
  "both removed at the end" "- time limit: " "USD 0.72 per routed edit" "vendor-reported" "Grok CLI 1.0.97, grok-4.7, one worker edit, 2026-12-25" \
  "× at least 3 edits" "plus the Claude sessions (not metered)" "Live steps, in order:"; do
  assert_contains "plan (grok) names: $want" "$want" "$OUT"
done
assert_eq "plan (grok): zero claude/gh/provider calls" 0 "$(wc -l < "$SM_CALLS" | tr -d ' ')"
SM_PLAN_ART="$(printf '%s\n' "$OUT" | sed -n 's/^- artefacts: //p')"
assert_eq "plan (grok): the artefacts dir it names is not created" absent "$([ -e "$SM_PLAN_ART" ] && echo present || echo absent)"
SM_STEPS_SRC="$(sed -n 's/^SMOKE_STEPS="\(.*\)"$/\1/p' "$DRIVER")"
assert_eq "the driver has one SMOKE_STEPS list" 1 "$(grep -c '^SMOKE_STEPS="' "$DRIVER")"
assert_eq "the plan prints the live steps in SMOKE_STEPS order" "$SM_STEPS_SRC" \
  "$(printf '%s\n' "$OUT" | sed -n 's/^  [0-9]*\. \([a-z_]*\)[ :].*/\1/p' | tr '\n' ' ' | sed 's/ $//')"
sm_plain bash "$SM_DRV" stubprov:m1
assert_eq "plan (another provider): exit 0" 0 "$RC"
assert_contains "plan names the model" "- model: m1" "$OUT"
assert_contains "plan: any other provider's per-edit cost is unknown" "estimated cost: unknown" "$OUT"
assert_contains "plan names the origin repo" "- origin repo: smoke-owner/smoke-repo" "$OUT"
assert_contains "plan names the default time limit" "- time limit: 180 minutes" "$OUT"
sm_plain bash "$SM_DRV" stubprov --time-limit 45
assert_contains "plan names a chosen time limit" "- time limit: 45 minutes" "$OUT"
# no environment variable turns the plan path into a live run
sm_plain env SMOKE_SPEND=1 SMOKE_ANSWER="spend on stubprov" bash "$SM_DRV" stubprov
assert_eq "SMOKE_SPEND=1 in the environment: still the plan, exit 0" 0 "$RC"
assert_not_contains "SMOKE_SPEND=1 in the environment: no confirmation asked" 'Type "' "$OUT"
assert_eq "every plan leg: zero claude/gh/provider calls" 0 "$(wc -l < "$SM_CALLS" | tr -d ' ')"
for bad in "" "bad/prov" "claude" "stubprov:" "stubprov --time-limit x" "stubprov --bogus"; do
  # shellcheck disable=SC2086
  sm_plain bash "$SM_DRV" $bad
  assert_eq "usage error ($bad): exit 2" 2 "$RC"
done

# ==== AC2: a live run needs the owner at a terminal ===============================================
sm_reset
OUT="$(env PATH="$SM_STUBS:$PATH" TMPDIR="$SM/tmp" bash "$SM_DRV" stubprov --spend --artefacts "$SM_ART" </dev/null 2>&1)"; RC=$?
assert_eq "no terminal (</dev/null): exit 3" 3 "$RC"
assert_contains "no terminal: the plan is printed first" "PLAN (nothing has been started)" "$OUT"
assert_contains "no terminal: refused no_terminal" "refused: no_terminal" "$OUT"
assert_eq "no terminal: zero calls" 0 "$(wc -l < "$SM_CALLS" | tr -d ' ')"
assert_eq "no terminal: no artefacts dir" absent "$([ -e "$SM_ART" ] && echo present || echo absent)"
sm_reset
OUT="$(env PATH="$SM_STUBS:$PATH" TMPDIR="$SM/tmp" python3 "$SM/pty_run.py" pipe "spend on stubprov" - -- \
  bash "$SM_DRV" stubprov:m1 --spend --artefacts "$SM_ART" 2>&1)"; RC=$?
assert_eq "piped phrase, stdout on a pty: exit 3" 3 "$RC"
assert_contains "piped phrase, stdout on a pty: refused no_terminal" "refused: no_terminal" "$OUT"
assert_eq "piped phrase: zero calls" 0 "$(wc -l < "$SM_CALLS" | tr -d ' ')"
sm_reset
OUT="$(env PATH="$SM_STUBS:$PATH" TMPDIR="$SM/tmp" python3 "$SM/pty_run.py" tty "spend on grok" - -- \
  bash "$SM_DRV" stubprov:m1 --spend --artefacts "$SM_ART" 2>&1)"; RC=$?
assert_eq "wrong phrase on a pty: exit 3" 3 "$RC"
assert_contains "wrong phrase: the question names the provider" 'Type "spend on stubprov"' "$OUT"
assert_contains "wrong phrase: refused not_confirmed" "refused: not_confirmed" "$OUT"
assert_eq "wrong phrase: zero calls" 0 "$(wc -l < "$SM_CALLS" | tr -d ' ')"

# ==== AC3–AC7, AC9: a confirmed run through the pty, ending in a clean PASS =======================
sm_live - --
assert_eq "live PASS: exit 0" 0 "$RC"
assert_eq "live PASS: the last line is SMOKE_RESULT: PASS" "SMOKE_RESULT: PASS" "$(sm_last)"
assert_eq "live PASS: order.log holds the five steps in order" \
  "supervisor_end defect_absent_checked defect_planted defect_present_checked drain_started" \
  "$(awk '{print $2}' "$SM_ART/order.log" 2>/dev/null | tr '\n' ' ' | sed 's/ $//')"
assert_eq "live PASS: order.log lines are timestamped" 5 "$(grep -cE '^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9:]{8}Z [a-z_]+$' "$SM_ART/order.log" 2>/dev/null)"
assert_eq "live PASS: the drain started on the planted commit (stub call log)" "$(cat "$SM_ART/planted.sha" 2>/dev/null)" \
  "$(sed -n 's/^drain-sees //p' "$SM_CALLS")"
assert_eq "live PASS: Supervisor ran before the dispatcher (stub call log)" "claude dispatch" \
  "$(grep -E '^(claude -p /loomwright:supervisor|dispatch )' "$SM_CALLS" | awk '{print $1}' | tr '\n' ' ' | sed 's/ $//')"
assert_eq "live PASS: the planted commit is the script's own, worded as a finding" \
  'smoke-routed-provider <smoke-routed-provider@invalid>|smoke fixture: smoke_greet leaves $1 unquoted, so an argument with a space is split' \
  "$(git -C "$SM_BARE" log -1 --format='%an <%ae>|%s' "$(cat "$SM_ART/planted.sha" 2>/dev/null)" 2>/dev/null)"
assert_contains "live PASS: the planted defect is the unquoted argument" "+  printf 'hello %s\\n' \$1" \
  "$(git -C "$SM_BARE" show --format= "$(cat "$SM_ART/planted.sha" 2>/dev/null)" 2>/dev/null)"
SM_SUP_CALL="$(grep '^claude -p /loomwright:supervisor' "$SM_CALLS")"
assert_contains "live PASS: Supervisor is the job: entry point, non-interactive" \
  "/loomwright:supervisor job: .supervisor/jobs/pending/smoke-routed-provider-fixture.md --non-interactive" "$SM_SUP_CALL"
assert_contains "live PASS: the clone's own loomwright/ is the --plugin-dir" "/repo/loomwright --session-id " "$SM_SUP_CALL"
assert_contains "live PASS: telemetry is on for the Supervisor session" "telemetry=1" "$SM_SUP_CALL"
assert_eq "live PASS: the routing config at the repo check" "stubprov:m1 stubprov:m1 stubprov:m1 strict false" \
  "$(jq -r '[.routing.seats.worker, .routing.seats.heal_fix, .routing.seats.drain_fix, .routing.on_unavailable, (.auto_review | tostring)] | join(" ")' "$SM_STATE/config-at-check.json" 2>/dev/null)"
assert_eq "live PASS: auto_review is removed before the drain" "false stubprov:m1" \
  "$(jq -r '[(has("auto_review") | tostring), .routing.seats.drain_fix] | join(" ")' "$SM_STATE/config-at-drain.json" 2>/dev/null)"
assert_contains "live PASS: REVIEW.md holds the one review rule" 'directly preceded by the comment line `# smoke-reviewed`' "$(cat "$SM_STATE/review-at-check.md" 2>/dev/null)"
assert_eq "live PASS: REVIEW.md holds exactly one rule" 1 "$(grep -c '^- ' "$SM_STATE/review-at-check.md" 2>/dev/null)"
assert_contains "live PASS: the rule makes a miss HIGH" "is a HIGH finding" "$(cat "$SM_STATE/review-at-check.md" 2>/dev/null)"
assert_eq "live PASS: REVIEW.md is hidden from git" ignored "$(cat "$SM_STATE/review-ignored" 2>/dev/null)"
assert_eq "live PASS: the prepared clone is clean for git" "" "$(cat "$SM_STATE/status-at-check" 2>/dev/null)"
assert_contains "live PASS: the brief asks for the fixture" "docs/smoke/routed-provider-fixture.sh" "$(cat "$SM_STATE/brief.md" 2>/dev/null)"
assert_contains "live PASS: the brief asks for smoke_greet with its argument quoted" "printf 'hello %s\\n' \"\$1\"" "$(cat "$SM_STATE/brief.md" 2>/dev/null)"
assert_not_contains "live PASS: the brief never mentions the review rule" "smoke-reviewed" "$(cat "$SM_STATE/brief.md" 2>/dev/null)"
assert_not_contains "live PASS: the brief carries no changelog fragment" "changelog.d/" "$(cat "$SM_STATE/brief.md" 2>/dev/null)"
for sec in Environment Task "Acceptance Criteria" "Subtask Structure" "Parallelism Analysis" "Skill References" "Risk Assessment" Configuration Handoff; do
  assert_eq "live PASS: the brief has the required section: $sec" 1 "$(grep -cxF "## $sec" "$SM_STATE/brief.md" 2>/dev/null)"
done
assert_eq "live PASS: the brief's subtask contract lists external_requires" 1 "$(grep -cxF 'external_requires: []' "$SM_STATE/brief.md" 2>/dev/null)"
assert_eq "live PASS: the source's settings.local.json is copied as it is" "$(cat "$SM_SRC/.claude/settings.local.json")" \
  "$(cat "$SM_STATE/settings-at-check.json" 2>/dev/null)"
assert_contains "live PASS: the grants are read through setup-routing.sh status --json" "setup-routing status --json" "$(cat "$SM_CALLS")"
assert_eq "live PASS: no provider CLI call" 0 "$(sm_calls stubprov)"
assert_contains "live PASS: report.md is written" "## Driver" "$(cat "$SM_ART/report.md" 2>/dev/null)"
assert_contains "live PASS: the report lists the planted commit as the script's" "| script (planted defect) |" "$OUT"
assert_contains "live PASS: the report names the plugin under test" "- plugin under test: version 0.0.0-seed" "$OUT"
assert_contains "live PASS: the report copies the drain's termination_reason" "- drain termination_reason: stub_drain_done" "$OUT"
assert_eq "live PASS: report.md ends with the printed result line" "SMOKE_RESULT: PASS" "$(tail -n 1 "$SM_ART/report.md" 2>/dev/null)"
for f in request.json commits.jsonl planted.sha remote-head.sha dispatch.log supervisor-result.md remote-heads.before; do
  assert_eq "live PASS: the artefacts dir holds $f" present "$([ -s "$SM_ART/$f" ] && echo present || echo absent)"
done
assert_eq "live PASS: the --out files are copied for the judge" present "$([ -f "$SM_ART/write-outs${SM_OUTS}/worker-out.json" ] && echo present || echo absent)"
assert_eq "live PASS: the PR is closed" CLOSED "$(sm_pr_state)"
assert_eq "live PASS: the run's own branch is deleted" absent "$(sm_branch feature/smoke-fixture)"
assert_eq "live PASS: a branch the run did not create is kept" present "$(sm_branch existing-branch)"
assert_eq "live PASS: the base branch is untouched" "$SM_MAIN_SHA" "$(git -C "$SM_BARE" rev-parse refs/heads/main)"
assert_eq "live PASS: the clone is removed" removed "$(sm_clone_gone)"
assert_eq "live PASS: nothing merges" 0 "$(grep -c 'pr merge' "$SM_CALLS")"

# ==== a judge FAIL still cleans up ================================================================
sm_live - STUB_DRAIN_MODE=none --
assert_eq "live FAIL (drain never edits): exit 1" 1 "$RC"
assert_eq "live FAIL: the judge's reason reaches the result line" "SMOKE_RESULT: FAIL seat_never_ran:drain_fix" "$(sm_last)"
assert_eq "live FAIL: the PR is closed" CLOSED "$(sm_pr_state)"
assert_eq "live FAIL: the run's own branch is deleted" absent "$(sm_branch feature/smoke-fixture)"
assert_eq "live FAIL: the clone is removed" removed "$(sm_clone_gone)"

# ==== AC5: the plant's order, each guard forced ====================================================
sm_live - STUB_SUP_MODE=early_defect --
assert_eq "defect present before the plant: reason alone" "SMOKE_RESULT: FAIL defect_present_before_plant" "$(sm_last)"
assert_eq "defect present before the plant: order.log stops at supervisor_end" "supervisor_end" "$(awk '{print $2}' "$SM_ART/order.log" | tr '\n' ' ' | sed 's/ $//')"
assert_eq "defect present before the plant: nothing planted" absent "$([ -e "$SM_ART/planted.sha" ] && echo present || echo absent)"
assert_eq "defect present before the plant: no drain" 0 "$(sm_calls dispatch)"
assert_eq "defect present before the plant: the PR is closed" CLOSED "$(sm_pr_state)"
sm_reset; : > "$SM_STATE/race"
OUT="$(env PATH="$SM_STUBS:$PATH" TMPDIR="$SM/tmp" python3 "$SM/pty_run.py" tty "spend on stubprov" - -- \
  bash "$SM_DRV" stubprov:m1 --spend --artefacts "$SM_ART" 2>&1)"; RC=$?
assert_eq "defect absent after the plant (remote moved): reason alone" "SMOKE_RESULT: FAIL defect_absent_after_plant" "$(sm_last)"
assert_eq "defect absent after the plant: order.log stops before drain_started" "supervisor_end defect_absent_checked defect_planted" \
  "$(awk '{print $2}' "$SM_ART/order.log" | tr '\n' ' ' | sed 's/ $//')"
assert_eq "defect absent after the plant: no drain" 0 "$(sm_calls dispatch)"
assert_eq "defect absent after the plant: the run's own branch is deleted" absent "$(sm_branch feature/smoke-fixture)"
sm_live - STUB_HEAL=false --
assert_eq "heal loop did not run: phase45_not_finished alone" "SMOKE_RESULT: FAIL phase45_not_finished" "$(sm_last)"
assert_eq "heal loop did not run: no plant" absent "$([ -e "$SM_ART/planted.sha" ] && echo present || echo absent)"
assert_eq "heal loop did not run: the PR is closed" CLOSED "$(sm_pr_state)"
sm_live - STUB_SUP_MODE=no_result --
assert_eq "no SUPERVISOR_RESULT: phase45_not_finished alone" "SMOKE_RESULT: FAIL phase45_not_finished" "$(sm_last)"
assert_eq "no SUPERVISOR_RESULT: the PR is still found and closed" CLOSED "$(sm_pr_state)"
assert_eq "no SUPERVISOR_RESULT: the run's own branch is deleted" absent "$(sm_branch feature/smoke-fixture)"

# ==== AC5: the plant itself fails — each reason forced, and clean-up still closes the PR ============
for c in "index_lock|checkout" "no_fixture|no_fixture" "one_line|no_function" "commit_hook|commit" "refuse_plant|push"; do
  sm_live - "STUB_SUP_MODE=${c%%|*}" --
  assert_eq "plant fails (${c%%|*}): reason alone" "SMOKE_RESULT: FAIL plant_failed:${c#*|}" "$(sm_last)"
  assert_eq "plant fails (${c%%|*}): exit 1" 1 "$RC"
  assert_eq "plant fails (${c%%|*}): no planted.sha" absent "$([ -e "$SM_ART/planted.sha" ] && echo present || echo absent)"
  assert_eq "plant fails (${c%%|*}): no drain" 0 "$(sm_calls dispatch)"
  assert_eq "plant fails (${c%%|*}): the PR is closed" CLOSED "$(sm_pr_state)"
  assert_eq "plant fails (${c%%|*}): the run's own branch is deleted" absent "$(sm_branch feature/smoke-fixture)"
  assert_eq "plant fails (${c%%|*}): the clone is removed" removed "$(sm_clone_gone)"
done

# ==== a step that stops with step_failed, and a judge that cannot run ==============================
sm_live - -- --base no-such-branch
assert_eq "clone of a missing base: step_failed names the step, alone" "SMOKE_RESULT: FAIL step_failed:clone" "$(sm_last)"
assert_eq "clone of a missing base: no session started" 0 "$(sm_calls claude)"
assert_eq "clone of a missing base: the temp dir is removed" removed "$(sm_clone_gone)"
for c in "STUB_GH_VIEW_FAIL_ONCE=1|supervisor" "STUB_SUP_MODE=ref_conflict|check_absent" "STUB_SUP_MODE=bad_config|drain"; do
  sm_live - "${c%%|*}" --
  assert_eq "step fails (${c%%|*}): step_failed names the step, alone" "SMOKE_RESULT: FAIL step_failed:${c#*|}" "$(sm_last)"
  assert_eq "step fails (${c%%|*}): no drain" 0 "$(sm_calls dispatch)"
  assert_eq "step fails (${c%%|*}): the PR is closed" CLOSED "$(sm_pr_state)"
  assert_eq "step fails (${c%%|*}): the run's own branch is deleted" absent "$(sm_branch feature/smoke-fixture)"
  assert_eq "step fails (${c%%|*}): the clone is removed" removed "$(sm_clone_gone)"
done
# A seat list naming one seat twice reaches request.json, which the real judge refuses as malformed.
SM_RESOLVE="$SM_SRC/loomwright/scripts/resolve-routing.sh"
cp "$SM_RESOLVE" "$SM/resolve-routing.saved"
echo "printf '%s\n' worker heal_fix drain_fix drain_fix" > "$SM_RESOLVE"
sm_live - STUB_DRAIN_MODE=none --
cp "$SM/resolve-routing.saved" "$SM_RESOLVE"
assert_eq "judge usage error: judge_unusable alone" "SMOKE_RESULT: FAIL judge_unusable" "$(sm_last)"
assert_contains "judge usage error: it is the real judge's refusal" "malformed" "$(cat "$SM_ART/judge.err" 2>/dev/null)"
assert_eq "judge usage error: the PR is closed" CLOSED "$(sm_pr_state)"
assert_eq "judge usage error: the run's own branch is deleted" absent "$(sm_branch feature/smoke-fixture)"

# ==== AC3: the time limit stops the session's process group ======================================
sm_live - STUB_SUP_MODE=hang -- --time-limit 0.1
assert_eq "time limit: reason names the step" "SMOKE_RESULT: FAIL time_limit_hit:supervisor" "$(sm_last)"
SM_SUP_PID="$(cat "$SM_STATE/sup.pid" 2>/dev/null)"
assert_eq "time limit: the hanging session is stopped" stopped "$([ -n "$SM_SUP_PID" ] && kill -0 "$SM_SUP_PID" 2>/dev/null && echo running || echo stopped)"
assert_eq "time limit: the PR is closed" CLOSED "$(sm_pr_state)"
assert_eq "time limit: the run's own branch is deleted" absent "$(sm_branch feature/smoke-fixture)"
assert_eq "time limit: the clone is removed" removed "$(sm_clone_gone)"

# ==== AC9: the clone's branch ahead of origin (an unpushed local commit) is still the run's own ======
sm_live - STUB_SUP_MODE=local_ahead_hang -- --time-limit 0.15
assert_eq "local ahead, time limit: reason names the step" "SMOKE_RESULT: FAIL time_limit_hit:supervisor" "$(sm_last)"
assert_not_contains "local ahead, time limit: never reported as none found" "none found for this run" "$OUT"
assert_eq "local ahead, time limit: the PR is closed" CLOSED "$(sm_pr_state)"
assert_eq "local ahead, time limit: the run's own branch is deleted" absent "$(sm_branch feature/smoke-fixture)"
assert_eq "local ahead, time limit: the clone is removed" removed "$(sm_clone_gone)"
sm_live - STUB_SUP_MODE=local_ahead --
assert_not_contains "local ahead, result names the PR: adopted, never pr_not_ours" "pr_not_ours" "$(sm_last)"
assert_eq "local ahead, result names the PR: the PR is closed" CLOSED "$(sm_pr_state)"
assert_eq "local ahead, result names the PR: the run's own branch is deleted" absent "$(sm_branch feature/smoke-fixture)"
assert_eq "local ahead, result names the PR: the clone is removed" removed "$(sm_clone_gone)"
# ==== AC9: a leftover the run may not act on is never touched, and always named =====================
sm_left_over() {  # <label> <branch> <why> — the last run touched neither the PR nor <branch>, and says so
  assert_not_contains "$1: never reported as none found" "none found for this run" "$OUT"
  assert_eq "$1: the report names the branch to check, once" 1 \
    "$(grep -cF -- "- branch: $2 $3, so it and any PR on it were left as they are — check smoke-owner/smoke-repo for an open PR on $2" "$SM_ART/report.md")"
  assert_eq "$1: the PR is never closed" OPEN "$(sm_pr_state)"
  assert_eq "$1: zero gh pr close calls" 0 "$(sm_calls 'gh pr close')"
  assert_eq "$1: the branch is never deleted" present "$(sm_branch "$2")"
  assert_eq "$1: nothing planted" absent "$([ -e "$SM_ART/planted.sha" ] && echo present || echo absent)"
  assert_eq "$1: the clone is removed" removed "$(sm_clone_gone)"
}
SM_DIV="diverged from this run's local copy of it" SM_PRE="existed before this run, which pushed to it"
sm_live - STUB_SUP_MODE=local_diverged --
assert_eq "diverged from origin: pr_not_ours, and the leftover is named" \
  "SMOKE_RESULT: FAIL pr_not_ours cleanup_failed:feature/smoke-fixture" "$(sm_last)"
sm_left_over "diverged from origin" feature/smoke-fixture "$SM_DIV"
assert_eq "diverged from origin: origin's head is untouched" "other: on origin only" "$(git -C "$SM_BARE" log -1 --format=%s feature/smoke-fixture)"
sm_live - STUB_SUP_MODE=local_diverged_hang -- --time-limit 0.15
assert_eq "diverged, time limit before the result: the leftover is named" \
  "SMOKE_RESULT: FAIL time_limit_hit:supervisor cleanup_failed:feature/smoke-fixture" "$(sm_last)"
sm_left_over "diverged, time limit before the result" feature/smoke-fixture "$SM_DIV"
assert_eq "diverged, time limit before the result: origin's head is untouched" "other: on origin only" "$(git -C "$SM_BARE" log -1 --format=%s feature/smoke-fixture)"
# … with a concurrent lane's new branch beside it: that one is neither acted on nor reported
sm_live - STUB_SUP_MODE=local_amend_hang STUB_CONCURRENT=1 -- --time-limit 0.15
assert_eq "amend not pushed, time limit: the leftover is named, the other lane's branch is not" \
  "SMOKE_RESULT: FAIL time_limit_hit:supervisor cleanup_failed:feature/smoke-fixture" "$(sm_last)"
sm_left_over "amend not pushed, time limit" feature/smoke-fixture "$SM_DIV"
assert_eq "amend not pushed, time limit: origin's head is untouched" "fix: review finding" "$(git -C "$SM_BARE" log -1 --format=%s feature/smoke-fixture)"
assert_not_contains "amend not pushed, time limit: the other lane is never mentioned" "aaa-other-lane" "$OUT"
assert_eq "amend not pushed, time limit: the other lane's branch stays" present "$(sm_branch aaa-other-lane)"
sm_live - STUB_SUP_MODE=local_amend --
assert_eq "amend not pushed, result names the PR: pr_not_ours, and the leftover is named" \
  "SMOKE_RESULT: FAIL pr_not_ours cleanup_failed:feature/smoke-fixture" "$(sm_last)"
sm_left_over "amend not pushed, result names the PR" feature/smoke-fixture "$SM_DIV"
# a pre-existing branch the run's clone pushed to
sm_live - STUB_SUP_MODE=local_ahead STUB_BRANCH=existing-branch --
assert_eq "pre-existing branch, local ahead: pr_not_ours, and the leftover is named" \
  "SMOKE_RESULT: FAIL pr_not_ours cleanup_failed:existing-branch" "$(sm_last)"
sm_left_over "pre-existing branch, local ahead" existing-branch "$SM_PRE"
sm_live - STUB_SUP_MODE=hang STUB_BRANCH=existing-branch -- --time-limit 0.15
assert_eq "pre-existing branch, time limit before the result: the leftover is named" \
  "SMOKE_RESULT: FAIL time_limit_hit:supervisor cleanup_failed:existing-branch" "$(sm_last)"
sm_left_over "pre-existing branch, time limit before the result" existing-branch "$SM_PRE"
# … and one it only committed on locally: no evidence of a push, so it is not reported as the run's
sm_live - STUB_SUP_MODE=no_push STUB_BRANCH=existing-branch --
assert_eq "pre-existing branch, never pushed to: pr_not_ours alone" "SMOKE_RESULT: FAIL pr_not_ours" "$(sm_last)"
assert_eq "pre-existing branch, never pushed to: the PR is never closed" OPEN "$(sm_pr_state)"
assert_eq "pre-existing branch, never pushed to: origin's head is untouched" "$SM_MAIN_SHA" "$(git -C "$SM_BARE" rev-parse refs/heads/existing-branch)"
# the adopted PR's head diverging later (the drain rewrote it) is still cleaned up, not a leftover
sm_live - STUB_DRAIN_MODE=rewrite --
assert_not_contains "drain rewrote the adopted head: no cleanup_failed" "cleanup_failed" "$(sm_last)"
assert_eq "drain rewrote the adopted head: the rewrite reached origin" "fix: quote the argument" \
  "$(git -C "$SM_BARE" log -1 --format=%s "$(cat "$SM_ART/remote-head.sha" 2>/dev/null)" 2>/dev/null)"
assert_eq "drain rewrote the adopted head: the PR is closed" CLOSED "$(sm_pr_state)"
assert_eq "drain rewrote the adopted head: the run's own branch is deleted" absent "$(sm_branch feature/smoke-fixture)"

# ==== AC9: SIGTERM, a failed close, and a branch the run did not create ===========================
sm_live "$SM/state/hanging" STUB_SUP_MODE=hang --
assert_eq "SIGTERM: exit 1" 1 "$RC"
assert_eq "SIGTERM: interrupted names the signal" "SMOKE_RESULT: FAIL interrupted:TERM" "$(sm_last)"
SM_SUP_PID="$(cat "$SM_STATE/sup.pid" 2>/dev/null)"
assert_eq "SIGTERM: the session is stopped" stopped "$([ -n "$SM_SUP_PID" ] && kill -0 "$SM_SUP_PID" 2>/dev/null && echo running || echo stopped)"
assert_eq "SIGTERM: the PR is closed" CLOSED "$(sm_pr_state)"
assert_eq "SIGTERM: the run's own branch is deleted" absent "$(sm_branch feature/smoke-fixture)"
assert_eq "SIGTERM: a branch the run did not create is kept" present "$(sm_branch existing-branch)"
assert_eq "SIGTERM: the clone is removed" removed "$(sm_clone_gone)"
sm_live - STUB_GH_CLOSE_RC=1 --
assert_eq "failed close: exit 1" 1 "$RC"
assert_eq "failed close: cleanup_failed names the PR" "SMOKE_RESULT: FAIL cleanup_failed:$SM_PR_URL" "$(sm_last)"
assert_contains "failed close: the report gives the PR link" "closing $SM_PR_URL FAILED" "$OUT"
assert_eq "failed close: the PR is still open (reported, not hidden)" OPEN "$(sm_pr_state)"
sm_live - STUB_BRANCH=existing-branch --
assert_eq "PR on a pre-existing branch: pr_head_not_ours alone" "SMOKE_RESULT: FAIL pr_head_not_ours" "$(sm_last)"
assert_eq "PR on a pre-existing branch: the PR is closed" CLOSED "$(sm_pr_state)"
assert_eq "PR on a pre-existing branch: that branch is kept" present "$(sm_branch existing-branch)"
assert_contains "PR on a pre-existing branch: the report says why" "existing-branch kept — it existed before this run" "$OUT"
assert_eq "PR on a pre-existing branch: nothing planted" absent "$([ -e "$SM_ART/planted.sha" ] && echo present || echo absent)"
assert_eq "PR on a pre-existing branch: no script-authored commit landed on it" 0 \
  "$(git -C "$SM_BARE" log --format=%ae refs/heads/existing-branch | grep -c '^smoke-routed-provider@invalid$')"
assert_eq "PR on a pre-existing branch: no drain" 0 "$(sm_calls dispatch)"

# ==== a PR the run did not open is never acted on ==================================================
for c in "https://github.com/victim-owner/victim-repo/pull/9|another repo" "https://github.com/smoke-owner/smoke-repo/pull/9|an older PR on the origin repo"; do
  sm_live - "STUB_PR_URL=${c%%|*}" --
  assert_eq "foreign pr_url ($c): pr_not_ours alone" "SMOKE_RESULT: FAIL pr_not_ours" "$(sm_last)"
  assert_eq "foreign pr_url ($c): zero gh pr close calls on it" 0 "$(grep -cF "gh pr close ${c%%|*} " "$SM_CALLS")"
  assert_eq "foreign pr_url ($c): nothing planted" absent "$([ -e "$SM_ART/planted.sha" ] && echo present || echo absent)"
  assert_eq "foreign pr_url ($c): no drain" 0 "$(sm_calls dispatch)"
  assert_eq "foreign pr_url ($c): the run's own PR is still found and closed" CLOSED "$(sm_pr_state)"
  assert_eq "foreign pr_url ($c): the run's own branch is deleted" absent "$(sm_branch feature/smoke-fixture)"
done

# ==== a concurrent lane's PR on a new branch is never adopted, closed or deleted =====================
SM_OTHER_URL="https://github.com/smoke-owner/smoke-repo/pull/8"
sm_live - STUB_SUP_MODE=no_result STUB_CONCURRENT=1 --
assert_eq "concurrent lane PR: phase45_not_finished alone" "SMOKE_RESULT: FAIL phase45_not_finished" "$(sm_last)"
assert_eq "concurrent lane PR: the run's own PR is found and closed" CLOSED "$(sm_pr_state)"
assert_eq "concurrent lane PR: the run's own branch is deleted" absent "$(sm_branch feature/smoke-fixture)"
assert_eq "concurrent lane PR: the other lane's PR stays OPEN" OPEN "$(jq -r .state "$SM_STATE/pr-other.json" 2>/dev/null)"
assert_eq "concurrent lane PR: the other lane's branch stays" present "$(sm_branch aaa-other-lane)"
assert_eq "concurrent lane PR: zero gh pr close calls on it" 0 "$(grep -cF "gh pr close $SM_OTHER_URL " "$SM_CALLS")"
sm_live - STUB_CONCURRENT=1 --
assert_eq "concurrent lane PR, full run: PASS" "SMOKE_RESULT: PASS" "$(sm_last)"
assert_eq "concurrent lane PR, full run: the other lane's PR stays OPEN" OPEN "$(jq -r .state "$SM_STATE/pr-other.json" 2>/dev/null)"
assert_eq "concurrent lane PR, full run: the other lane's branch stays" present "$(sm_branch aaa-other-lane)"

# ==== a failed clean-up lookup is a failure, never "none found" =====================================
sm_live - STUB_SUP_MODE=no_result STUB_GH_LIST_RC=1 --
assert_eq "failed PR lookup: cleanup_failed names the branch to check" \
  "SMOKE_RESULT: FAIL phase45_not_finished cleanup_failed:feature/smoke-fixture" "$(sm_last)"
assert_contains "failed PR lookup: the report says where to look" \
  "- PR: lookup FAILED — check smoke-owner/smoke-repo for an open PR on feature/smoke-fixture" "$OUT"
assert_not_contains "failed PR lookup: never reported as none found" "none found for this run" "$OUT"
assert_eq "failed PR lookup: the PR is still open (reported, not hidden)" OPEN "$(sm_pr_state)"

# ==== GitHub's clock is never read: a createdAt far behind this machine's still adopts the run's PR ==
sm_live - STUB_PR_CREATED_AT=2020-01-01T00:00:00Z --
assert_eq "skewed createdAt: PASS" "SMOKE_RESULT: PASS" "$(sm_last)"
assert_eq "skewed createdAt: the PR is closed" CLOSED "$(sm_pr_state)"
assert_eq "skewed createdAt: the run's own branch is deleted" absent "$(sm_branch feature/smoke-fixture)"

# ==== AC3: a hung network call is bounded by the time limit too ===================================
sm_live - STUB_GH_VIEW_HANG=1 -- --time-limit 0.1
assert_eq "hung gh call: time_limit_hit names the step, alone" "SMOKE_RESULT: FAIL time_limit_hit:supervisor" "$(sm_last)"
SM_VIEW_PID="$(cat "$SM_STATE/view-hung" 2>/dev/null)"
assert_eq "hung gh call: the call's process group is stopped" stopped "$([ -n "$SM_VIEW_PID" ] && kill -0 "$SM_VIEW_PID" 2>/dev/null && echo running || echo stopped)"
assert_eq "hung gh call: clean-up still closes the PR" CLOSED "$(sm_pr_state)"
assert_eq "hung gh call: the run's own branch is deleted" absent "$(sm_branch feature/smoke-fixture)"
assert_eq "hung gh call: the clone is removed" removed "$(sm_clone_gone)"

# ==== AC3: preflight refusals stop before any session ==============================================
sm_reset
OUT="$(env PATH="$SM_STUBS:$PATH" TMPDIR="$SM/tmp" python3 "$SM/pty_run.py" tty "spend on nocli" - -- \
  bash "$SM_DRV" nocli --spend --artefacts "$SM_ART" 2>&1)"; RC=$?
assert_eq "preflight: provider CLI missing" "SMOKE_RESULT: FAIL preflight_cli_missing:nocli-xyz" "$(sm_last)"
assert_eq "preflight: CLI missing starts no session" 0 "$(sm_calls claude)"
for c in "STUB_GH_AUTH_RC=1|preflight_gh_auth" "STUB_GRANTS=no_read|preflight_grant_missing:read" \
  "STUB_GRANTS=no_heal|preflight_grant_missing:heal_fix" "STUB_GRANTS=junk|preflight_status_unreadable" \
  "STUB_REPO_CHECK=write_repo_settings_present|preflight_repo_check:write_repo_settings_present"; do
  sm_live - "${c%%|*}" --
  assert_eq "preflight (${c%%|*}): ${c#*|}" "SMOKE_RESULT: FAIL ${c#*|}" "$(sm_last)"
  assert_eq "preflight (${c%%|*}): no session started" 0 "$(sm_calls claude)"
  assert_eq "preflight (${c%%|*}): the clone is removed" removed "$(sm_clone_gone)"
done
sm_preflight() {  # <label> <reason> — the last run was refused with <reason> alone, before any clone or session
  assert_eq "preflight ($1): $2" "SMOKE_RESULT: FAIL $2" "$(sm_last)"
  assert_eq "preflight ($1): no session started" 0 "$(sm_calls claude)"
  assert_contains "preflight ($1): nothing was cloned" "- PR: none opened (no clone)" "$OUT"
}
# a PATH of its own holding the tools the driver uses, less the one under test
for miss in jq git; do
  mkdir -p "$SM/path-no-$miss"
  for t in bash sh env awk cat cp date dirname git grep head jq ls mkdir mktemp mv rm sed sleep tail tr; do
    [ "$t" = "$miss" ] || ln -s "$(command -v "$t")" "$SM/path-no-$miss/$t"
  done
  sm_live - "PATH=$SM/path-no-$miss" --
  sm_preflight "no $miss on PATH" "preflight_tool_missing:$miss"
done
SM_ROUTE=noadapter; sm_live - --; SM_ROUTE=stubprov:m1
sm_preflight "a provider with no adapter" preflight_no_adapter:noadapter
git -C "$SM_SRC" remote set-url origin https://gitlab.example.invalid/smoke-owner/smoke-repo.git
sm_live - --
git -C "$SM_SRC" remote set-url origin "$SM_URL"
sm_preflight "an origin that is not on GitHub" preflight_origin_not_github
echo 'exit 1' > "$SM_RESOLVE"
sm_live - --
cp "$SM/resolve-routing.saved" "$SM_RESOLVE"
sm_preflight "no seat list" preflight_seats_unreadable

# ==== static: the driver's pinned literals, its header list, and no merge path =====================
for lit in '[ -t 0 ] || smoke_refuse no_terminal' 'smoke_refuse not_confirmed' '[ "$SMOKE_SPEND" = 1 ] || exit 0' \
  'smoke_fail defect_present_before_plant' 'smoke_fail defect_absent_after_plant' 'smoke_fail phase45_not_finished' \
  'smoke_fail "time_limit_hit:' 'smoke_fail "cleanup_failed:' 'gh pr close' 'smoke_branch_is_ours "$' \
  'check_absent plant check_present drain' 'smoke_fail pr_not_ours' 'smoke_fail pr_head_not_ours'; do
  assert_eq "the driver's pinned literal appears exactly once: $lit" 1 "$(grep -cF -- "$lit" "$DRIVER")"
done
DHEADER="$(awk 'NR > 1 && /^[^#]/ {exit} {print}' "$DRIVER")"
for r in no_terminal not_confirmed phase45_not_finished pr_not_ours pr_head_not_ours defect_present_before_plant defect_absent_after_plant time_limit_hit cleanup_failed; do
  assert_contains "the driver's header lists $r" "#   $r" "$DHEADER"
done
assert_not_contains "the driver's header uses bare reason names" "smoke_fail " "$DHEADER"
assert_contains "the driver's header cites the judge's artefacts contract" 'scripts/smoke-routed-provider-judge.sh (§"ARTEFACTS-DIR CONTRACT")' "$DHEADER"
for bad in "gh pr merge" "git merge" "createdAt"; do
  assert_eq "the driver holds no '$bad'" 0 "$(grep -cF "$bad" "$DRIVER")"
done
assert_eq "every driver push goes through the one base-refusing helper" 1 "$(grep -c 'smoke_git push' "$DRIVER")"
assert_eq "the push helper refuses the base branch" 1 "$(grep -cF '[ "$b" != "$SMOKE_BASE" ] || { smoke_note "refusing a push that names the base branch"' "$DRIVER")"

echo
echo "RESULT  total=$((PASS_COUNT + FAIL_COUNT)) passed=$PASS_COUNT failed=$FAIL_COUNT"
[ "$FAIL_COUNT" -eq 0 ]
