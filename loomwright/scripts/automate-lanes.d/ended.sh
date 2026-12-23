# ==================================================================================================
# ---- why an ended lane ended: the end record and lane-status --json's `end` -----------------------
# A lane leaves the run in one of two table states, `removed` or `abandoned`. Neither says WHY, nor
# what became of its item, so a client could only show "abandoned" for a lane deferred to a later
# wave whose item a later lane then finished (run automate-2026-12-17-202218: L16 deferred after its
# no-PR stop, its item merged by L17 as #1286; L18-L21 deferred one after another on one item while
# L15's PR #1284 held a shared file). This module records the why at the moment a lane ends, and
# lane-status --json derives the rest from facts LW already keeps. Contract: lane-status-json.md `end`.
#
# THE RECORD — `<lanes root>/<lane>.ended.json`, beside the lane's `.died` marker and stream log, written
# by _lanes_end_record from the three places a lane ends:
#   lane-scope-decide defer  via `defer`,   outcome `deferred`, reason_code the gate (AUT-OVERLAP | LP-SCOPE |
#                            AUT-DRIFT | no_pr_stop), blocker the lanes and files the re-check shared
#   lane-scope-decide drop   via `drop`,    outcome `stopped`,  reason_code the gate (LP-SCOPE | no_pr_stop)
#   lane-remove --abandon    via `abandon`, outcome `stopped`,  reason_code `pr_closed` (the lane read gone)
#   lane-remove [--stop]     via `remove`,  outcome `stopped` (`owner_stop` when --stop stopped a live process;
#                            else the state it read, e.g. `awaiting_merge`) or `failed` (it read escalated,
#                            failed, died, drain_died, lost_to_reset, stalled, missing or no_pr_stop); a lane
#                            reading merged / awaiting_go / done gets no record (it landed)
# `{schema_version: 1, lane, item, at, via, outcome, reason_code, blocker: {lanes: [L<n>…], paths: […]}, salvage}`.
# Writing it never fails the end: a write error is one stderr WARNING, and the reader falls back.
#
# THE READER — _lanes_end_doc adds `end` to every lanes[] object of the status document: null unless
# the lane's table state is removed or abandoned and its `outcome` is not `done`. A lane ended before
# the record existed is read from the parent run file's own lines (the `lane abandoned: <lane> …` and
# `scope re-gate: <lane> defer to next wave — … (shared <files> with <lanes>)` / `… drop — …` lines,
# which lane-scope-decide and lane-remove have always written), else from its salvaged run file's park;
# `source` says which. Cross-lane facts are read at read time, so they stay true as the run moves on:
# each blocker lane's PR and whether it still blocks, and the item's fate (the parent's Queue row and
# the run's other lanes on the same item). Fail-SAFE: any unreadable input gives the fallback or a null.

# _lanes_end_record <via> <outcome> <reason_code> <blocker lanes, ", "-joined> <blocker paths, ", "-joined> <salvage dir>
# — in a lane context (_lane_ctx: LN_ROOT LN_LANE LN_TABLE); writes the record atomically.
_lanes_end_record() {
  local f="$LN_ROOT/$LN_LANE.ended.json" item
  item="$(_lt_get "$LN_TABLE" "$LN_LANE" 3 2>/dev/null)"
  jq -n -c --arg lane "$LN_LANE" --arg item "$(_lanes_dash "$item")" --arg at "$(now_utc)" --arg via "$1" --arg oc "$2" \
    --arg rc "$3" --arg bl "$4" --arg bp "$5" --arg sv "$6" \
    'def csv: if . == "" then [] else split(", ") | map(select(. != "")) end;
     {schema_version: 1, lane: $lane, item: $item, at: $at, via: $via, outcome: $oc,
      reason_code: (if $rc == "" then null else $rc end),
      blocker: {lanes: ($bl | csv), paths: ($bp | csv)}, salvage: (if $sv == "" then null else $sv end)}' \
    > "$f.tmp.$$" 2>/dev/null && mv -f "$f.tmp.$$" "$f" 2>/dev/null && return 0
  rm -f "$f.tmp.$$" 2>/dev/null
  echo "automate-lanes: WARNING — $LN_LANE's end record could not be written ($f); lane-status reads its run-file lines instead" >&2
  return 0
}

# _lanes_end_remove_kind <rstate> <stopped a live process 0|1> — `<outcome>\t<reason_code>` for a plain lane-remove,
# or nothing for a lane that landed (no record) — landed wins over --stop, since rstate is re-read after the stop.
_lanes_end_remove_kind() {
  case "$1" in merged|awaiting_go|done) return 0 ;; esac
  [ "$2" = 1 ] && { printf 'stopped\towner_stop'; return 0; }
  case "$1" in
    escalated|failed|died|drain_died|lost_to_reset|stalled|missing|no_pr_stop) printf 'failed\t%s' "$1" ;;
    '') printf 'stopped\tremoved' ;;
    *) printf 'stopped\t%s' "$1" ;;
  esac
}

# _lanes_end_facts <parent runfile> — {progress: [<line without "- " and its timestamp>…], queue: {<item>: {checked, tag}}}
# from the parent run file's `## Progress` and `## Queue`; empty lists when unreadable.
_lanes_end_facts() {
  [ -f "${1:-}" ] && [ -r "$1" ] || { printf '{"progress":[],"queue":{}}'; return 0; }
  awk '/^## / { sec = $0; next }
    sec == "## Progress" && /^- / { x = substr($0, 3); if (x ~ /^[0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9]T/) sub(/^[^ ]+ /, "", x)
      if (x ~ /^(lane abandoned|scope re-gate): L[0-9]+ /) print "P\t" x }
    sec == "## Queue" && /^- \[[ xX]\] / { c = (substr($0, 4, 1) != " "); x = substr($0, 7); t = ""
      if (match(x, /[[:space:]]+# [a-z_]+:/)) { t = substr(x, RSTART, RLENGTH); sub(/^[[:space:]]+# /, "", t); sub(/:$/, "", t); x = substr(x, 1, RSTART - 1) }
      sub(/[[:space:]]+$/, "", x); print "Q\t" c "\t" t "\t" x }' "$1" 2>/dev/null \
    | jq -R -s -c 'split("\n") | map(select(. != "") | split("\t")) as $r
      | {progress: [$r[] | select(.[0] == "P") | .[1]],
         queue: ([$r[] | select(.[0] == "Q") | {key: .[3], value: {checked: (.[1] == "1"), tag: (if .[2] == "" then null else .[2] end)}}] | from_entries)}' 2>/dev/null \
    || printf '{"progress":[],"queue":{}}'
}

# _lanes_end_doc <status JSON> <primary> <parent> — the document with `end` added to every lanes[] object
# (lane-status-json.md). Prints the input unchanged when it cannot add it (fail-SAFE).
_lanes_end_doc() {
  local doc="$1" primary="$2" parent="$3" recs="{}" nr facts lane path st f out
  while IFS="$(printf '\t')" read -r lane path st; do
    case "$st" in removed|abandoned) ;; *) continue ;; esac
    f="$(dirname "$path")/$lane.ended.json"
    [ -s "$f" ] && jq -e 'type == "object" and .schema_version == 1' "$f" >/dev/null 2>&1 || continue
    nr="$(jq -c --arg l "$lane" --slurpfile r "$f" '. + {($l): $r[0]}' <<<"$recs" 2>/dev/null)" && [ -n "$nr" ] && recs="$nr"  # a bad one skips only its lane
  done <<<"$(jq -r '.lanes[]? | [.lane, .path, .state] | @tsv' <<<"$doc" 2>/dev/null)"
  facts="$(_lanes_end_facts "$primary/.supervisor/automate/$parent.md")"
  out="$(jq -c --argjson recs "$recs" --argjson facts "$facts" --arg primary "$primary" "$_LANES_END_JQ" <<<"$doc" 2>/dev/null)" \
    && [ -n "$out" ] && [ "$(jq '.lanes | length' <<<"$out" 2>/dev/null)" = "$(jq '.lanes | length' <<<"$doc" 2>/dev/null)" ] \
    && { printf '%s' "$out"; return 0; }   # never a lane lost: an expression that yields nothing keeps the input
  printf '%s' "$doc"
}

# _LANES_END_JQ — _lanes_end_doc's program (no single quote in it, so it stays one heredoc)
read -r -d '' _LANES_END_JQ <<'JQ' || true
def landed: (.state == "merged" and .hand_merged != "held" and .hand_merged != "kept") or .state == "awaiting_go" or .state == "done" or .outcome == "done";
def gone: .state == "removed" or .state == "abandoned";
def num: (.[1:] | tonumber? // 0);
def csv: split(", ") | map(select(. != ""));
def andjoin: if length <= 1 then (.[0] // "") else (.[0:-1] | join(", ")) + " and " + .[-1] end;
# gate: one answer naming several gates ("LP-SCOPE, AUT-OVERLAP") reads as the most specific one
def gate: if . == null then null else (csv) as $g | ([("AUT-OVERLAP", "AUT-DRIFT", "LP-SCOPE", "no_pr_stop") as $c | select($g | index($c)) | $c] + $g | .[0]) end;
def failing: test("^(escalated|failed|died|drain_died|lost_to_reset|stalled|missing|no_pr_stop)$");
. as $doc | ($doc.lanes // []) as $L
| ($L | map({key: .lane, value: .}) | from_entries) as $by
| .lanes = [ $L[] | . as $l
  | if (gone | not) or .outcome == "done" then . + {end: null}
    else
      ($recs[$l.lane]) as $rec
      | ([$facts.progress[] | select(startswith("lane abandoned: " + $l.lane + " "))] | last
         | if . == null then null else sub("^[^—]*— "; "") end) as $ab
      | ([$facts.progress[] | select(startswith("scope re-gate: " + $l.lane + " defer to next wave — "))] | last) as $df
      | ([$facts.progress[] | select(startswith("scope re-gate: " + $l.lane + " drop — "))] | last) as $dr
      | (if $df == null then null else (($df | capture("\\(shared (?<p>.*) with (?<l>L[0-9]+(, L[0-9]+)*)\\)$")?) // null) end) as $sh
      | (($l.pause_reason // "-") as $p | if $p != "-" and $p != "null" and $p != "" then $p else ($l.run_status // "") end) as $park
      # the base reading: the record, else the parent's own lines, else the salvaged run file's park
      | (if $rec != null then {via: $rec.via, outcome: $rec.outcome, code: ($rec.reason_code | gate), source: "record",
            bl: ($rec.blocker.lanes // []), bp: ($rec.blocker.paths // []), sv: $rec.salvage, at: $rec.at}
         elif $ab != null and ($ab | startswith("deferred to the next wave by ")) then
           {via: (if $dr != null then "drop" else "defer" end), outcome: (if $dr != null then "stopped" else "deferred" end),
            code: (if ($ab | test("after its no-PR stop")) then "no_pr_stop" else ((($ab | capture("by the scope re-gate \\((?<g>[^)]+)\\)").g)? // null) | gate) end),
            source: "progress", bl: (if $sh == null then [] else ($sh.l | csv) end), bp: (if $sh == null then [] else ($sh.p | csv) end)}
         elif $ab != null and ($ab | startswith("state ")) then
           (($ab | capture("^state (?<s>[^;]+);").s)? // "unknown") as $s
           | {via: "abandon", outcome: "stopped", code: (if $s == "gone" then "pr_closed" else $s end), source: "progress", bl: [], bp: []}
         elif ($park | failing) then {via: "remove", outcome: "failed", code: $park, source: "run_file", bl: [], bp: []}
         else {via: "remove", outcome: "stopped", code: (if $park == "" then null else $park end), source: "run_file", bl: [], bp: []} end) as $b
      | (if $b.sv != null then $b.sv
         elif $ab != null then (($ab | capture("salvage kept at (?<s>[^ ;]+)").s)? // null) | if . == null then null else sub("^<primary>"; $primary) end
         else null end) as $sv
      | ($facts.queue[$l.item] // null) as $q
      | [$L[] | select(.lane != $l.lane and .item == $l.item and $l.item != "")] as $others
      | ([$others[] | select(landed)] | last) as $lander
      # another lane landing the item wins: the work landed even when this lane was dropped or abandoned
      | (if $lander != null then {state: "done_by", lane: $lander.lane, pr: $lander.pr}
         elif $b.via == "drop" or $b.via == "abandon" or (($q.tag // "") | test("^(skipped|abandoned)$")) then {state: "dropped", lane: null, pr: null}
         elif ($q.checked // false) then {state: "done_by", lane: null, pr: null}
         else {state: "requeued", lane: ([$others[] | select((.lane | num) > ($l.lane | num))] | last | .lane? // null), pr: null} end) as $fate
      # a plain removal (no owner decision) of a lane whose item another lane landed was superseded by it
      | (if $b.via == "remove" and $fate.state == "done_by" and $fate.lane != null then "superseded" else $b.outcome end) as $oc
      | (if ($b.bl | length) == 0 and ($b.bp | length) == 0 then null
         else {lanes: [$b.bl[] | {lane: ., pr: ($by[.].pr // null)}], paths: $b.bp,
               cleared: all($b.bl[]; ($by[.] // {state: "removed"}) | (gone or landed))} end) as $blk
      | (if ($b.bl | length) > 0 then "it frees once " + ($b.bl | andjoin) + (if ($b.bl | length) > 1 then " merge" else " merges" end)
         elif $b.code == "no_pr_stop" and $oc == "deferred" then "the owner refines the requirement; the next plan-waves plans it again"
         else null end) as $cw
      | (if $oc == "deferred" then
           (if $b.code == "AUT-OVERLAP" or ($b.bl | length) > 0 then
              "Deferred to a later wave: it changes the same files as " + ($b.bl | andjoin)
              + (if ($b.bp | length) > 0 then " (" + $b.bp[0] + (if ($b.bp | length) > 1 then " and \(($b.bp | length) - 1) more" else "" end) + ")" else "" end)
            elif $b.code == "no_pr_stop" then "Deferred to a later wave after its plan stopped with no PR"
            elif $b.code == "AUT-DRIFT" then "Deferred to a later wave: its requirement changed while it ran"
            elif $b.code == "LP-SCOPE" then "Deferred to a later wave by the answer to its scope question"
            else "Deferred to a later wave" end)
         elif $oc == "superseded" then "Removed: " + $fate.lane + " finished the same item"
         elif $oc == "failed" then "Removed after it stopped " + ($b.code // "with no result") + ", without a merged PR"
         elif $b.via == "drop" then
           (if $fate.state == "done_by" and $fate.lane != null then "Stopped by the owner, but " + $fate.lane + " finished the same item"
            else "Stopped by the owner; the item is checked off as skipped" end)
         elif $b.code == "pr_closed" then "Stopped: its PR was closed without merging, and the lane was abandoned"
         elif $b.code == "owner_stop" then "Stopped by the owner while it ran"
         else "Removed before it finished" + (if $b.code != null then " (it read " + $b.code + ")" else "" end) end) as $why
      | . + {end: {outcome: $oc, reason_code: $b.code, reason: $why, blocker: $blk, item_fate: $fate,
                   clears_when: $cw, salvage: $sv, source: $b.source}}
    end ]
JQ
