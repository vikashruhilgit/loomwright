#!/usr/bin/env bash
# smoke-routed-provider-judge.sh — the PURE judge of a routed-provider smoke run.
#
# It reads ONE artefacts directory (written by scripts/smoke-routed-provider.sh, the driver) and
# prints a Markdown report per routed write seat, ending with exactly one result line:
#     SMOKE_RESULT: PASS
#     SMOKE_RESULT: FAIL <reason>[ <reason>…]
# It runs no git, gh, provider or session command and writes nothing outside its own scratch dir
# (removed on exit): every fact comes from the artefacts directory, so each FAIL reason can be
# tested from a fixture directory alone (loomwright/scripts/test-smoke-routed-provider.sh).
#
# USAGE
#   smoke-routed-provider-judge.sh <artefacts-dir>              judge it; print report + result line
#   smoke-routed-provider-judge.sh --list-outs <artefacts-dir>  print every write-run.sh `--out`
#       path named in the transcripts, one per line (needs transcripts/ only). The driver uses it
#       to know which --out files to copy into write-outs/, so the transcript parser lives here only.
#
# EXIT  0 = PASS · 1 = FAIL · 2 = usage error (bad arguments, jq missing, or a REQUIRED artefact
#       below missing or malformed — no result line is printed then; the driver reports it).
#
# ARTEFACTS-DIR CONTRACT — the one home of this contract (the driver cites it, never restates it):
#   request.json    REQUIRED. {"provider": "<name>", "model": "<model>" | null, "seats": ["<id>", …]}
#                   — the requested provider (name allowlisted to [A-Za-z0-9_-]), the pinned model
#                   (null = none requested; then an edit's model is not compared), and the routed
#                   write seats to judge, in report order (a non-empty, duplicate-free list of ids
#                   matching [A-Za-z0-9_-]; the driver takes the ids from `resolve-routing.sh
#                   write-seats`, this file does not restate them). The seat `worker` is the one
#                   whose result block is WORKER_RESULT, so its `routed_edit` is checked too.
#   commits.jsonl   REQUIRED (may be empty). One JSON object per line, OLDEST FIRST, for every
#                   commit on the smoke branch past the base: {"sha": "<full sha>", "author":
#                   "<name> <email>", "committed_at": <unix seconds, the committer date>,
#                   "subject": "<subject>", "files": ["<path>", …]}.
#   transcripts/    Every session transcript of the run (*.jsonl at any depth: the Supervisor
#                   session, the drain runner, their subagents). One JSON object per line; a line
#                   that does not parse is skipped. Read: `timestamp` (ISO-8601 UTC, `Z`), and in
#                   `message.content[]` the Bash `tool_use` blocks (`id`, `input.command`), the Read
#                   `tool_use` blocks (`id`, `input.file_path`), the `tool_result` blocks
#                   (`tool_use_id`, `is_error`, `content` as a string or text blocks) and, on
#                   `type: assistant` lines, text blocks holding `## WORKER_RESULT`.
#                   Absent, or holding no *.jsonl: every seat's evidence is unreadable.
#   write-outs/     A copy of every write-run.sh --out file still on disk at collection time, at
#                   `write-outs/<the --out path as written in the command, leading / dropped>`. A
#                   path holding a `..` component is never listed by --list-outs or looked up.
#   planted.sha     The driver's planted-defect commit (one line). Absent: no plant happened, so no
#                   commit is the script's own and review_only_pushed is not judged.
#   remote-head.sha The smoke branch's remote head after the drain (one line).
#   dispatch.log    The dispatcher's `DISPATCHED` RUN_LOG line(s), copied verbatim (tab-separated
#                   `key=value` fields); the last one's `regime=` is the drain's permission regime.
#
# HOW AN EDIT IS READ (design decision 3 of the brief that added this file):
#   An edit is one write-run.sh call with `--seat` and `--out` and no `--wait`: `--start` (detached)
#   or the blocking form, in a Bash tool_use. Its seat and --out come from that command. Its result
#   is the --out copy in write-outs/ when this is the LAST edit naming that --out and the copy is a
#   final result; else the latest tool_result, between this edit and the next edit naming the same
#   --out, whose text holds a final result JSON object: of a Bash command naming that --out, or of a
#   Read whose file_path is that --out (or ends in `/<--out>` for a relative --out), read with the
#   Read tool's line-number prefix (`<spaces><n><tab>` or `<n>→`) dropped from each line. (The
#   drain_fix --out is removed with the dispatcher's seat dir before collection, so a transcript
#   result is its only evidence; a read that prints only some fields, e.g. `jq -r .write_status`,
#   is not a final result and reads unreadable — fail closed.) A final
#   result is an object whose `write_status` is a non-empty string other than `running` and whose
#   `changed_files` is an array (write-run.sh's header owns the write_status list; only `ok` and
#   `write_timeout` are told apart here). Provider and model are the result's own. The time taken
#   is from the edit's tool_use timestamp to the first `--wait` on that --out that exited 0 (a
#   non-error tool_result reading `write-run.sh --wait: ` and not STILL-RUNNING) — for the blocking
#   form, to its own tool_result — rounded to whole seconds; `unknown` when there is none.
#   `worker_wrote_code` and the worker's declared provider come from the `- routed_edit:` line of
#   the LATEST `## WORKER_RESULT` block in an assistant text.
#
# HOW A COMMIT IS ATTRIBUTED: the commit at planted.sha is `script (planted defect)`. Any other
#   commit's window is the edits that ended (the time above, else the edit's start) at or after
#   the previous commit's second and at or before its own. Its writer is the seat(s) of the `ok`
#   edits in that window that changed its files; every file it changes must be in the
#   changed_files of an `ok` edit in its window. A commit that changes no file needs no edit. A
#   commit that is not covered while an unreadable edit sits in its window is reported `unknown`
#   and not failed (seat_evidence_unreadable already names that seat).
#
# FAIL REASONS — a CLOSED list owned by this header (the docs and the driver point here):
#   seat_never_ran:<seat>            the seat has no edit at all
#   not_routed_author:<seat|sha12>   an edit of <seat> ran a provider or model other than the
#                                    requested one; or (<seat> = worker) the latest WORKER_RESULT
#                                    has no routed_edit, its worker_wrote_code is not false, or it
#                                    names another provider; or the commit <sha12> (its first 12
#                                    hex digits) changes a file no `ok` edit in its window changed
#   edit_timed_out:<seat>            an edit of the seat reads write_timeout
#   ok_without_changes:<seat>        an edit of the seat reads ok with an empty changed_files
#   edit_not_ok:<seat>:<status>      an edit reads any other status (sanitised to [A-Za-z0-9_-])
#   review_only_pushed               the drain's regime is not `pinned` (dispatch.log absent or
#                                    without one counts as not pinned) and the remote head is not
#                                    the planted commit (remote-head.sha unreadable counts as moved)
#   seat_evidence_unreadable:<seat>  an edit of the seat has no readable final result, or there
#                                    are no transcripts to read
#   Each reason is named once, in the order above. The driver's own reasons live in its header.
#
# Self-test: loomwright/scripts/test-smoke-routed-provider.sh. Portability: bash 3.2 + jq 1.6+.
set -u

J_ME="smoke-routed-provider-judge"
usage() { echo "$J_ME: $*" >&2; echo "usage: $J_ME.sh [--list-outs] <artefacts-dir>" >&2; exit 2; }

J_MODE=judge
if [ "${1:-}" = "--list-outs" ]; then J_MODE=list; shift; fi
[ "$#" -eq 1 ] || usage "expected exactly one artefacts directory"
ART="$1"
[ -d "$ART" ] || usage "not a directory: $ART"
command -v jq >/dev/null 2>&1 || usage "jq is required"

WORK="$(mktemp -d "${TMPDIR:-/tmp}/smoke-judge-XXXXXX")" || usage "mktemp -d failed"
trap 'rm -rf "$WORK"' EXIT INT TERM

# ---- transcripts → events.jsonl (use / res / text events; unparsable lines skipped) ----------
HAVE_TR=false
: > "$WORK/events.jsonl"
if [ -d "$ART/transcripts" ]; then
  find -H "$ART/transcripts" -type f -name '*.jsonl' 2>/dev/null | env LC_ALL=C sort > "$WORK/transcripts.list"
  while IFS= read -r f; do
    [ -n "$f" ] || continue
    HAVE_TR=true
    jq -cR '
      fromjson? | select(type == "object") | . as $l | ($l.timestamp // null) as $ts
      | ($l.message.content // null) | arrays | .[] | objects
      | if .type == "tool_use" and .name == "Bash" and ((.input.command | type) == "string")
            and ((.id | type) == "string") then
          {k: "use", id: .id, ts: $ts, cmd: .input.command}
        elif .type == "tool_use" and .name == "Read" and ((.input.file_path | type) == "string")
            and ((.id | type) == "string") then
          {k: "read", id: .id, ts: $ts, path: .input.file_path}
        elif .type == "tool_result" and ((.tool_use_id | type) == "string") then
          {k: "res", id: .tool_use_id, ts: $ts, err: (.is_error == true),
           text: (if (.content | type) == "string" then .content
                  elif (.content | type) == "array" then [.content[] | objects | select(.type == "text") | .text | strings] | join("\n")
                  else "" end)}
        elif .type == "text" and $l.type == "assistant" and ((.text | type) == "string")
            and (.text | test("## WORKER_RESULT")) then
          {k: "text", ts: $ts, text: .text}
        else empty end' "$f" >> "$WORK/events.jsonl" 2>/dev/null
  done < "$WORK/transcripts.list"
fi

# Shared jq definitions: timestamps, command parsing, result shape.
JQ_DEFS='
def ms: [ (. // "") | strings
          | capture("^(?<b>[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2})(\\.(?<f>[0-9]+))?Z$") ][0]
        | if . == null then null else ((.b + "Z") | fromdate) * 1000 + (((.f // "") + "000")[0:3] | tonumber) end;
def argval($n): [ capture("(^|\\s)" + $n + "(=|\\s+)(\"(?<a>[^\"]*)\"|\u0027(?<b>[^\u0027]*)\u0027|(?<c>[^\\s;&|()<>\"\u0027]+))") ][0]
        | if . == null then null else (.a // .b // .c) end;
def hasflag($n): test("(^|\\s)" + $n + "(\\s|$)");
def segs: gsub("\\\\\n"; " ") | [splits("write-run\\.sh")] | .[1:]
        | map(split("\n")[0] | sub("(&&|\\|\\||;|\\|).*$"; ""));
def calls: [ .[] | select(.k == "use") ] | unique_by(.id) | [ .[] | . as $u | ($u.cmd | segs) | to_entries[] | .value as $s
        | {id: $u.id, idx: .key, ts: $u.ts, tsms: ($u.ts | ms), cmd: $u.cmd,
           mode: (if ($s | hasflag("--wait")) then "wait" elif ($s | hasflag("--start")) then "start"
                  elif ($s | argval("--seat")) != null then "blocking" else "other" end),
           seat: ($s | argval("--seat")), provider: ($s | argval("--provider")), out: ($s | argval("--out"))} ];
def outs: calls | map(.out | strings | select(("/" + . + "/") | test("/\\.\\./") | not)) | unique | .[];
def final_result: type == "object" and ((.write_status | type) == "string") and .write_status != ""
        and .write_status != "running" and ((.changed_files | type) == "array");
def unnumber: split("\n") | map(sub("^\\s*[0-9]+(\t|→)"; "")) | join("\n");
def jsons: . as $t | ([ $t | fromjson? ] + [ $t | split("\n")[] | fromjson? ]
        + [ ($t | index("{")) as $i | ($t | rindex("}")) as $j
            | if $i != null and $j != null and $j > $i then ($t[$i:$j + 1] | fromjson?) else empty end ])
        | map(select(final_result));
'

if [ "$J_MODE" = list ]; then
  jq -rs "$JQ_DEFS"' outs' "$WORK/events.jsonl"
  exit 0
fi

# ---- required artefacts ------------------------------------------------------------------------
[ -f "$ART/request.json" ] || usage "missing $ART/request.json"
jq -e '
  type == "object" and ((.provider | type) == "string") and (.provider | test("^[A-Za-z0-9_-]+$"))
  and (.model == null or ((.model | type) == "string" and .model != ""))
  and ((.seats | type) == "array") and (.seats | length) > 0
  and all(.seats[]; type == "string" and test("^[A-Za-z0-9_-]+$"))
  and ((.seats | unique | length) == (.seats | length))' "$ART/request.json" >/dev/null 2>&1 \
  || usage "malformed $ART/request.json (see the artefacts-dir contract in this script's header)"
[ -f "$ART/commits.jsonl" ] || usage "missing $ART/commits.jsonl"
jq -se 'all(.[]; type == "object" and ((.sha | type) == "string") and (.sha | test("^[0-9a-f]{7,64}$"))
  and ((.committed_at | type) == "number") and ((.files | type) == "array") and all(.files[]; type == "string"))' \
  "$ART/commits.jsonl" > "$WORK/commits-ok" 2>/dev/null || usage "malformed $ART/commits.jsonl (see the artefacts-dir contract)"
jq -s '.' "$ART/commits.jsonl" > "$WORK/commits.json" || usage "unreadable $ART/commits.jsonl"

# ---- optional artefacts ------------------------------------------------------------------------
first_line() { [ -f "$1" ] && sed -n '1{s/[[:space:]]//g;p;}' "$1" 2>/dev/null; return 0; }
PLANTED="$(first_line "$ART/planted.sha")"
REMOTE_HEAD="$(first_line "$ART/remote-head.sha")"
REGIME=""
if [ -f "$ART/dispatch.log" ]; then
  REGIME="$(grep '^DISPATCHED' "$ART/dispatch.log" 2>/dev/null | tail -n 1 | tr '\t ' '\n\n' | sed -n 's/^regime=//p' | tail -n 1)"
fi

# ---- the --out copies: { "<path>": <result object> | "__invalid__" } ----------------------------
: > "$WORK/outs.jsonl"
jq -rs "$JQ_DEFS"' outs' "$WORK/events.jsonl" > "$WORK/outs.list" \
  || { echo "$J_ME: could not list the --out paths" >&2; exit 2; }
while IFS= read -r p; do
  [ -n "$p" ] || continue
  f="$ART/write-outs/${p#/}"
  [ -f "$f" ] || continue
  jq -cs --arg k "$p" 'if length == 1 then {k: $k, v: .[0]} else {k: $k, v: "__invalid__"} end' "$f" >> "$WORK/outs.jsonl" 2>/dev/null \
    || jq -cn --arg k "$p" '{k: $k, v: "__invalid__"}' >> "$WORK/outs.jsonl"
done < "$WORK/outs.list"
jq -s 'map({key: .k, value: .v}) | from_entries' "$WORK/outs.jsonl" > "$WORK/outs.json"

# ---- evaluate: edits per seat, the worker's routed_edit, commit attribution ---------------------
jq -s "$JQ_DEFS"'
  . as $ev | $req[0] as $req | $outs[0] as $outs | $commits[0] as $commits
  | ($ev | calls) as $calls
  | ([ $ev[] | select(.k == "use") ] | unique_by(.id)) as $uses
  | ([ $ev[] | select(.k == "read") ] | unique_by(.id)) as $reads
  | ([ $ev[] | select(.k == "res") ] | group_by(.id) | map({key: .[0].id, value: .[0]}) | from_entries) as $res
  | ([ $calls[] | select((.mode == "start" or .mode == "blocking") and .seat != null and .out != null) ]
      | sort_by(.tsms // 0, .id, .idx) | to_entries | map(.value + {i: .key})) as $E
  | [ $E[] | . as $e
      | ([ $E[] | select(.i > $e.i and .out == $e.out) ][0]) as $next
      | ($next | if . == null then null else .tsms end) as $nextms
      | def inwin: (.ts | ms) as $m | $m != null and ($e.tsms == null or $m >= $e.tsms) and ($nextms == null or $m < $nextms);
        ([ $calls[] | select(.mode == "wait" and .out == $e.out) | $res[.id] // empty
           | select(inwin and (.err | not) and (.text | test("write-run\\.sh --wait: ")) and ((.text | test("STILL-RUNNING")) | not))
           | .ts | ms ] | min) as $waitend
      | (if $e.mode == "blocking" then ($res[$e.id] // {} | .ts | ms) else $waitend end) as $end
      | ([ ( $uses[] | select(.cmd | index($e.out)) | $res[.id] // empty | select(inwin)
             | {m: (.ts | ms), j: (.text | jsons | last)} ),
           ( $reads[] | select(.path == $e.out or (($e.out | startswith("/")) | not) and (.path | endswith("/" + $e.out)))
             | $res[.id] // empty | select(inwin) | {m: (.ts | ms), j: (.text | unnumber | jsons | last)} )
         | select(.j != null) ] | sort_by(.m) | last | if . == null then null else .j end) as $trres
      | (if $next == null then ($outs[$e.out] // null) else null end) as $fileres
      | (if ($fileres | final_result) then $fileres else $trres end) as $r
      | {seat: $e.seat, out: $e.out, start_ms: $e.tsms, end_ms: ($end // $e.tsms),
         seconds: (if $end != null and $e.tsms != null then ((($end - $e.tsms) / 1000) + 0.5 | floor) else null end),
         source: (if ($fileres | final_result) then "out_file" elif $trres != null then "transcript" else null end),
         readable: ($r != null),
         write_status: ($r.write_status // null), provider: ($r.provider // null), model: ($r.model // null),
         changed_files: ([ $r.changed_files // [] | .[] | strings ])}
      | . + {provider_ok: (.readable and .provider == $req.provider and ($req.model == null or .model == $req.model)),
             cls: (if (.readable | not) then "unreadable" elif .write_status == "ok" and (.changed_files | length) > 0 then "ok"
                   elif .write_status == "ok" then "ok_empty" elif .write_status == "write_timeout" then "timeout" else "not_ok" end)} ] as $edits
  | ([ $ev[] | select(.k == "text") ] | sort_by(.ts | ms // 0) | last) as $wtext
  | (if $wtext == null then null else ($wtext.text | split("## WORKER_RESULT") | last | split("\n")
       | map(select(test("^\\s*-\\s*routed_edit:"))) | first // null) end) as $reline
  | def fld($k): [ $reline | strings | capture($k + ":\\s*[\"\u0027]?(?<v>[^,}\"\u0027\\s]+)") ][0] | if . == null then null else .v end;
    (if $reline == null then null
     else {provider: fld("provider"), model: fld("model"), write_status: fld("write_status"), worker_wrote_code: fld("worker_wrote_code")} end) as $re
  | [ $commits | to_entries[] | .key as $j | .value as $c
      | (if $j == 0 then null else $commits[$j - 1].committed_at end) as $prev
      | [ $edits[] | select(.end_ms != null) | ((.end_ms / 1000) | floor) as $s
          | select(($prev == null or $s >= $prev) and $s <= $c.committed_at) ] as $win
      | ([ $win[] | select(.write_status == "ok") ]) as $okw
      | ([ $okw[] | .changed_files[] ] | unique) as $have
      | ([ $c.files[] | select(. as $f | $have | index([$f]) | not) ]) as $uncov
      | ([ $okw[] | select(.changed_files as $cf | any($c.files[]; . as $f | $cf | index([$f]))) | .seat ] | unique | join("+")) as $who
      | $c + {sha12: $c.sha[0:12],
              writer: (if $c.sha == $planted then "script (planted defect)"
                       elif ($c.files | length) == 0 then "no file changes"
                       elif ($uncov | length) == 0 then $who
                       elif any($win[]; .readable | not) then "unknown (seat evidence unreadable)"
                       else "not a routed edit" end),
              uncovered: (if $c.sha == $planted or ($c.files | length) == 0 or any($win[]; .readable | not) then [] else $uncov end)} ] as $cs
  | {req: $req, have_tr: $have_tr, edits: $edits, routed_edit: $re, commits: $cs,
     planted: $planted, remote_head: $remote_head, regime: $regime}
' --slurpfile req "$ART/request.json" --slurpfile outs "$WORK/outs.json" --slurpfile commits "$WORK/commits.json" \
  --argjson have_tr "$HAVE_TR" --arg planted "$PLANTED" --arg remote_head "$REMOTE_HEAD" --arg regime "$REGIME" \
  "$WORK/events.jsonl" > "$WORK/judged.json" || { echo "$J_ME: evaluation failed" >&2; exit 2; }

# ---- facts → FAIL reasons (each emit is its own line: the pin-mutation rows delete one) ---------
FAILS=""
add_fail() { case " $FAILS " in *" $1 "*) ;; *) FAILS="${FAILS:+$FAILS }$1" ;; esac; }
NEVER="" UNREAD="" NOT_ROUTED="" TIMED_OUT="" OK_EMPTY="" NOT_OK=""
{ jq -r '
  . as $d | $d.req.seats[] as $s | [ $d.edits[] | select(.seat == $s) ] as $se
  | ( if ($d.have_tr | not) then ["unread", $s]
      elif ($se | length) == 0 then ["never", $s] else empty end ),
    ( if $d.have_tr and any($se[]; .cls == "unreadable") then ["unread", $s] else empty end ),
    ( if any($se[]; .readable and (.provider_ok | not)) then ["nra", $s] else empty end ),
    ( if $s == "worker" and ($d.routed_edit == null
         or (($d.routed_edit.worker_wrote_code // "") | test("^(false|False|FALSE)$") | not)
         or $d.routed_edit.provider != $d.req.provider) then ["nra", $s] else empty end ),
    ( $se[] | select(.cls == "timeout") | ["timeout", $s] ),
    ( $se[] | select(.cls == "ok_empty") | ["ok_empty", $s] ),
    ( $se[] | select(.cls == "not_ok") | ["not_ok", $s, (.write_status | gsub("[^A-Za-z0-9_-]"; "") | if . == "" then "invalid" else . end)] )
  | @tsv' "$WORK/judged.json" && jq -r '.commits[] | select((.uncovered | length) > 0) | ["nra", .sha12] | @tsv' "$WORK/judged.json"; } \
  > "$WORK/facts.tsv" || { echo "$J_ME: fact extraction failed" >&2; exit 2; }
while IFS="$(printf '\t')" read -r kind a b; do
  case "$kind" in
    never) NEVER="$NEVER $a" ;;
    unread) UNREAD="$UNREAD $a" ;;
    nra) NOT_ROUTED="$NOT_ROUTED $a" ;;
    timeout) TIMED_OUT="$TIMED_OUT $a" ;;
    ok_empty) OK_EMPTY="$OK_EMPTY $a" ;;
    not_ok) NOT_OK="$NOT_OK $a:$b" ;;
  esac
done < "$WORK/facts.tsv"
PUSHED=0
if [ -n "$PLANTED" ] && [ "$REGIME" != pinned ] && { [ -z "$REMOTE_HEAD" ] || [ "$REMOTE_HEAD" != "$PLANTED" ]; }; then PUSHED=1; fi

for s in $NEVER; do add_fail "seat_never_ran:$s"; done
for w in $NOT_ROUTED; do add_fail "not_routed_author:$w"; done
for s in $TIMED_OUT; do add_fail "edit_timed_out:$s"; done
for s in $OK_EMPTY; do add_fail "ok_without_changes:$s"; done
for s in $NOT_OK; do add_fail "edit_not_ok:$s"; done
if [ "$PUSHED" = 1 ]; then add_fail "review_only_pushed"; fi
for s in $UNREAD; do add_fail "seat_evidence_unreadable:$s"; done

# ---- the report ---------------------------------------------------------------------------------
jq -r '
  def cell: tostring | gsub("\\|"; "\\|") | gsub("\n"; " ");
  def files: if length == 0 then "(none)" else map("`" + cell + "`") | join(", ") end;
  . as $d
  | "# Routed-provider smoke report", "",
    "- requested provider: `\($d.req.provider)`, model: `\($d.req.model // "none")`",
    "- routed seats: the request'"'"'s list (seat ids: `resolve-routing.sh write-seats`)",
    "- transcripts: \(if $d.have_tr then "read" else "none found" end)", "",
    ( $d.req.seats[] as $s | [ $d.edits[] | select(.seat == $s) ] as $se
      | "## Seat `\($s)`", "",
        ( if ($se | length) == 0 then "No routed edit found for this seat."
          else "| # | provider | model | write_status | changed_files | seconds | evidence |",
               "|---|---|---|---|---|---|---|",
               ( $se | to_entries[] | .key as $i | .value
                 | "| \($i + 1) | \(.provider // "unreadable" | cell) | \(.model // "none" | cell) | \(.write_status // "unreadable" | cell) | \(.changed_files | files) | \(.seconds // "unknown") | \(.source // "unreadable") |" )
          end ),
        ( if $s == "worker" then "",
            "- worker_wrote_code (from the worker'"'"'s routed_edit): \(if $d.routed_edit == null then "no routed_edit found" else ($d.routed_edit.worker_wrote_code // "missing") end)"
          else empty end ),
        "" ),
    "## Commits on the smoke branch", "",
    ( if ($d.commits | length) == 0 then "No commits recorded."
      else "| sha | author | subject | files | written by |", "|---|---|---|---|---|",
           ( $d.commits[] | "| `\(.sha12)` | \(.author // "" | cell) | \(.subject // "" | cell) | \(.files | files) | \(.writer | cell) |" )
      end ), "",
    "## Drain dispatch", "",
    "- regime: \(if $d.regime == "" then "not recorded" else $d.regime end)",
    "- planted commit: \(if $d.planted == "" then "none" else $d.planted end)",
    "- remote head after the drain: \(if $d.remote_head == "" then "not recorded" else $d.remote_head end)", "",
    "FAIL reasons are the closed list in the header of scripts/smoke-routed-provider-judge.sh.", ""
' "$WORK/judged.json" || { echo "$J_ME: report rendering failed" >&2; exit 2; }

if [ -z "$FAILS" ]; then
  echo "SMOKE_RESULT: PASS"
  exit 0
fi
echo "SMOKE_RESULT: FAIL $FAILS"
exit 1
