# ==================================================================================================
# lane-status [<parent_runfile>] [--json] [--watch] [--leaks [--snapshot]] [--resources [--json]] [--tokens]
#             [--refresh-readiness] [--keep-awake] [--inbox [--json]] [--verbose]
# lane-status --list [--json] [--root <dir>] [--all]
# The plain view (no mode flag) is terse: the header line plus each lane's first line
# (_lanes_render_terse); `--verbose` prints the full _lanes_render view, which `--watch` always shows.
# Both plain views (so every `--watch` frame) end with ONE pointer line to the backlog board:
# `backlog: every requirement item's state — run /backlog`.
# Mode flags (--json, --inbox, --leaks, --resources, --tokens, --list) ignore --verbose and print no pointer.
# `--json` adds run_status / active / park_reason / hold / fill (_lanes_run_state_json) after `lanes`; with --inbox or
# --resources it selects that view's JSON form (_lanes_inbox_json, _lanes_resources_json); --tokens ignores it.
# `--list` needs no lane table (_lanes_list); `--root` / `--all` without `--list`, or `--list` with a
# <parent_runfile>, is a usage error (exit 2).
lanes_status() {
  local rf="" json=0 scope=0 watch=0 leaks=0 snap=0 res=0 tok=0 ka=0 refresh=0 inbox=0 verbose=0 list=0 root="" rootset=0 all=0
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --inbox) inbox=1 ;;
      --json) json=1 ;; --scope) scope=1 ;; --watch) watch=1 ;; --leaks) leaks=1 ;; --snapshot) leaks=1; snap=1 ;;
      --resources) res=1 ;; --tokens) tok=1 ;; --keep-awake) ka=1 ;; --refresh-readiness) refresh=1 ;;
      --verbose) verbose=1 ;;
      --list) list=1 ;; --all) all=1 ;;
      --root) [ "$#" -ge 2 ] || { echo "usage: lane-status --list [--json] [--root <dir>] [--all] — --root needs a value" >&2; return 2; }
              root="$2"; rootset=1; shift ;;
      -*) echo "lane-status: unknown flag '$1'" >&2; return 2 ;;
      *) [ -z "$rf" ] || { echo "lane-status: unexpected argument '$1'" >&2; return 2; }; rf="$1" ;;
    esac
    shift
  done
  if [ "$list" = 1 ]; then
    case "$rf" in ?*) echo "usage: lane-status --list [--json] [--root <dir>] [--all]" >&2; return 2; ;; esac
    [ "$rootset" = 1 ] || root="$PWD"
    _lanes_list "$root" "$all" "$json"; return 0
  fi
  if [ "$rootset" = 1 ] || [ "$all" = 1 ]; then
    echo "usage: lane-status --list [--json] [--root <dir>] [--all] — --root and --all need --list" >&2; return 2
  fi
  if [ "$watch" = 1 ]; then _lanes_watch "$rf"; return 0; fi
  local table parent primary doc tab lane path ts rst out
  if ! table="$(_lanes_table_for "$rf")"; then
    if [ "$leaks" = 1 ]; then
      # §14 step 5 takes the wave-start snapshot BEFORE step 6's first lane-create, so no lane table
      # exists yet: the parent run id and the primary come from <parent_runfile> itself (F1).
      if ! _lanes_parent_of "$rf"; then
        if [ "$snap" = 1 ]; then echo "leaks: snapshot not written — $LP_WHY"; return 1; fi
        echo "leaks: unknown — $LP_WHY"; return 0
      fi
      lanes_leaks "$LP_PRIMARY" "$LP_PARENT" "$snap"; return $?
    fi
    if [ "$json" = 1 ] && [ "$res" = 1 ]; then _lanes_resources_json "" ""
    # `$tok = 0`: --tokens outranks --inbox (as on the table path below), so `--tokens --inbox --json` keeps the --tokens behavior
    elif [ "$json" = 1 ] && [ "$tok" = 0 ] && [ "$inbox" = 1 ]; then printf '%s\n' '{"schema_version":1,"parent_run_id":null,"questions":[]}'
    elif [ "$json" = 1 ]; then
      jq -n -c --argjson m "$(_lanes_machine_json)" '{schema_version: 1, parent_run_id: null, machine: $m, lanes: []}' \
        | jq -c --argjson rst "$(_lanes_run_state_json "$rf")" '. + $rst'
    else echo "lane-status: no lane table (${rf:-none found}) — no lanes"; fi
    return 0
  fi
  parent="$(basename "$table" .lanes)"; primary="$(cd "$(dirname "$table")/../.." && pwd -P)"
  [ "$leaks" = 1 ] && { lanes_leaks "$primary" "$parent" "$snap"; return $?; }
  [ "$res" = 1 ] && [ "$json" = 1 ] && { _lanes_resources_json "$primary" "$parent"; return 0; }
  [ "$res" = 1 ] && { _lanes_resources "$primary" "$parent"; return 0; }
  [ "$tok" = 1 ] && { _lanes_tokens "$table" "$primary" "$parent"; return 0; }
  [ "$inbox" = 1 ] && [ "$json" = 1 ] && { _lanes_inbox_json "$table" "$parent"; return 0; }
  [ "$inbox" = 1 ] && { _lanes_inbox "$table"; return 0; }
  [ "$ka" = 1 ] && _lanes_keep_awake_start
  if [ "$refresh" = 1 ]; then
    tab="$(printf '\t')"
    while IFS="$tab" read -r lane path _; do
      case "$lane" in L[0-9]|L[0-9][0-9]) ;; *) continue ;; esac
      [ -d "$path" ] && _lane_ctx "$path" || continue
      ts="$(_lanes_runfile_fields "$path/.supervisor/automate/$LN_RUN.md" | cut -f1-2)"
      case "$ts" in *ready_for_release*|*awaiting_merge*|done*) lanes_readiness "$path" >/dev/null ;; esac
    done < "$table"
  fi
  doc="$(_lanes_status_doc "$table" "$parent" "$primary")"
  if [ -z "$doc" ]; then echo "lane-status: unknown — status unreadable"; return 0; fi
  if [ "$json" = 1 ]; then
    rst="$(_lanes_run_state_json "$primary/.supervisor/automate/$parent.md")"
    out="$(jq -c --argjson rst "$rst" '. + $rst' <<<"$doc" 2>/dev/null)"
    out="$(_lanes_end_doc "${out:-$doc}" "$primary" "$parent")"   # ended.sh: each ended lane's `end`
    out="$(_lanes_notes_doc "${out:-$doc}")"   # notes.sh: each lane's `notes`
    [ "$scope" = 0 ] || out="$(_lanes_ov_scope_doc "${out:-$doc}" "$table" "$primary")"
    printf '%s\n' "${out:-$doc}"
  elif [ "$verbose" = 1 ]; then _lanes_render "$doc"; else _lanes_render_terse "$doc"; fi
  # The backlog pointer: printed HERE, after the renderer (never inside _lanes_render / _lanes_render_terse,
  # whose byte goldens stay untouched), on the two plain views only — `--json` stays byte-identical for its
  # machine readers. A pointer, not a read: it makes no backlog call.
  [ "$json" = 1 ] || printf '%s\n' "backlog: every requirement item's state — run /backlog"
  return 0
}

# _lanes_rf_status <runfile> — its first `## Status:` line's value, trimmed; nothing when absent / unreadable.
_lanes_rf_status() {
  awk '/^## Status:/ { v = $0; sub(/^## Status:[[:space:]]*/, "", v); sub(/[[:space:]]+$/, "", v); print v; exit }' "${1:-/dev/null}" 2>/dev/null
}

# _lanes_run_state_json <parent_runfile> — {run_status, active, park_reason, hold, fill, parallel}: run_status = its `## Status`
# value when running | done | paused, else null (not a readable *.md, or any other value — never guessed);
# active iff running; park_reason = `## Current`'s pause_reason while paused (`-` / null ⇒ null), else null;
# hold = the run's automate-hold.sh hold object {state, by, since, reason, scope} or null; fill = the last
# lane-fill record (<run_id>.fill.json, fill.sh _lanes_fill_json) or null; parallel = `## Run Config`'s `- parallel: N` as
# a number (fill.sh _lanes_fill_n — what the next fill reads, so a lane-parallel change shows at once) or null.
# Always prints one object (fail-SAFE).
_lanes_run_state_json() {
  local f="${1:-}" st="" rsj=null pa=- hj pn=""
  case "$f" in *.md) [ -f "$f" ] && [ -r "$f" ] && { st="$(_lanes_rf_status "$f")"; pn="$(_lanes_fill_n "$f")"; } ;; esac
  case "$pn" in ''|*[!0-9]*|0*) pn=null ;; esac
  case "$st" in running|done|paused) rsj="\"$st\""; pa="$(_lanes_runfile_fields "$f" | cut -f2)" ;; esac
  hj="$(_lanes_hold_json "$f")"
  jq -n -c --argjson rsj "$rsj" --arg pa "$pa" --argjson hj "$hj" --argjson fj "$(_lanes_fill_json "$f")" --argjson pn "$pn" '{run_status: $rsj, active: ($rsj == "running"),
    park_reason: (if $rsj == "paused" and $pa != "-" and $pa != "null" and $pa != "" then $pa else null end), hold: $hj.run, fill: $fj,
    parallel: $pn}' 2>/dev/null \
    || printf '%s' '{"run_status":null,"active":false,"park_reason":null,"hold":null,"fill":null,"parallel":null}'
}
# _lanes_hold_json <parent_runfile> — automate-hold.sh hold-json: {run, lanes: {L<n>: hold}} (fail SAFE: empty)
_lanes_hold_json() {
  local j; j="$(bash "${LOOMWRIGHT_HOLD_CMD:-$HERE/automate-hold.sh}" hold-json "${1:-}" 2>/dev/null </dev/null)"
  jq -e 'type == "object" and has("run") and (.lanes | type) == "object"' >/dev/null 2>&1 <<<"$j" || j='{"run":null,"lanes":{}}'
  printf '%s' "$j"
}

# _lanes_run_started_at <runfile> — the time of its first timestamped `## Progress` line (the status document's
# run_started_at, and `lane-status --list`'s), or nothing.
_lanes_run_started_at() {
  awk '/^## / { sec = $0; next } sec == "## Progress" && /^- [0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9]T[0-9:]*Z / { print substr($0, 3, 20); exit }' \
    "$1" 2>/dev/null
}

# _lanes_list <root> <all 0|1> <json 0|1> — `lane-status --list`: one {parent_run_id, run_file, status,
# run_started_at} per coordinator run file under <root>/.supervisor/automate/ (an `# Automate Run:` title AND a
# `- parallel: <N>` line inside `## Run Config`), newest run_started_at first (nulls last, ties by id
# descending); running / paused runs only unless <all>. status: its `## Status` value (outside the enum ⇒
# null); run_started_at: _lanes_run_started_at, the value `lane-status --json` reports, else null. Text form:
# `<parent_run_id> <status|-> <run_started_at|-> <run_file>` per run. Fail-SAFE: no / unreadable dir ⇒ `[]`.
_lanes_list() {
  local d="" f rows="" st rs allj=false out
  [ "$2" = 1 ] && allj=true
  [ -n "$1" ] && d="$(cd "$1" 2>/dev/null && pwd -P)" && d="$d/.supervisor/automate"
  [ -n "$d" ] && [ -d "$d" ] || { [ "$3" = 1 ] && printf '[]\n'; return 0; }
  for f in "$d"/*.md; do
    [ -f "$f" ] || continue
    env LC_ALL=C awk '{ l = $0; if (NR == 1 && substr(l, 1, 3) == "\357\273\277") l = substr(l, 4) }
      l ~ /^ ? ? ?#[[:blank:]]*[Aa][Uu][Tt][Oo][Mm][Aa][Tt][Ee][[:blank:]]+[Rr][Uu][Nn][[:blank:]]*:/ { t = 1 }
      /^## / { c = ($0 ~ /^## Run Config[[:space:]]*$/); next }
      c && /^- parallel:[[:space:]]*[0-9]+([[:space:]]|$)/ { p = 1 }
      END { exit !(t && p) }' "$f" 2>/dev/null || continue
    st="$(_lanes_rf_status "$f")"; case "$st" in running|done|paused) ;; *) st="" ;; esac
    rs="$(_lanes_run_started_at "$f")"
    rows="$rows$(jq -n -c --arg id "$(basename "$f" .md)" --arg f "$f" --arg st "$st" --arg rs "$rs" '{parent_run_id: $id,
      run_file: $f, status: (if $st == "" then null else $st end), run_started_at: (if $rs == "" then null else $rs end)}' 2>/dev/null)
"
  done
  out="$(printf '%s' "$rows" | jq -s -c --argjson all "$allj" '[.[] | select($all or .status == "running" or .status == "paused")]
    | sort_by(.run_started_at // "", .parent_run_id) | reverse' 2>/dev/null)"
  [ -n "$out" ] || out='[]'
  if [ "$3" = 1 ]; then printf '%s\n' "$out"
  else jq -r '.[] | "\(.parent_run_id) \(.status // "-") \(.run_started_at // "-") \(.run_file)"' <<<"$out" 2>/dev/null; fi
  return 0
}

# _lanes_inbox_rows <table> — the inbox's ONE row source (text view and `--inbox --json`): one JSON object
# per pending HUMAN question call, {at, lane, id, qs}, plus every lane held scope_hold (scope.sh) and
# every lane stopped with no PR (stop-question.sh).
_lanes_inbox_rows() {
  local tab lane path q id rows=""
  tab="$(printf '\t')"
  while IFS="$tab" read -r lane path _; do
    case "$lane" in L[0-9]|L[0-9][0-9]) ;; *) continue ;; esac
    while IFS= read -r id; do
      [ -n "$id" ] || continue
      q="$path/.supervisor/inbox/questions/$id.json"
      rows="$rows$(jq -c --arg l "$lane" --arg id "$id" '{at: ((.asked_at // "unknown") | tostring), lane: $l, id: $id,
          qs: (if (.questions | type) == "array" then .questions else [] end)}' "$q" 2>/dev/null \
        || jq -n -c --arg l "$lane" --arg id "$id" '{at: "unknown", lane: $l, id: $id, qs: []}')
"
    done <<EOF
$(_lanes_pending_questions "$path/.supervisor/inbox")
EOF
  done < "$1"; rows="$rows$(_lanes_scope_inbox_rows "$1" 2>/dev/null)"   # + every lane held scope_hold (scope.sh)
  rows="$rows
$(_lanes_stop_inbox_rows "$1" 2>/dev/null)"   # + every lane stopped no_pr_stop (stop-question.sh)
  printf '%s' "$rows"
}

# _lanes_inbox_json <table> <parent> — `lane-status --inbox --json`: {schema_version: 1, parent_run_id,
# questions: [{lane, tool_use_id, question, asked_at, header, options, multiSelect, owner_only, option_ids}]}, one entry per question from the text
# view's rows (_lanes_inbox_rows) in its order; an unreadable question file is ONE entry with question / header
# null and options []; asked_at null where the text prints `unknown`; options = the label strings; multiSelect =
# true exactly when the question file's own `multiSelect` is the JSON true (lane-answer then takes comma-joined
# labels — the same reading as lane-status --json `items[].multiSelect`), appended last so no key moves. Each
# question fails on its own: one that is not an object (or whose fields are malformed) is ONE entry with
# question / header null and options [] (non-object options skipped), so other lanes' questions survive; a
# question or header that is not a string is null (the schema's string | null).
# Then, appended last, the two keys a host acts on without reading label text, from the gate catalog
# (`lane-policy.sh catalog --json`, keyed by the entry's header; `(Recommended)` stripped before the lookup):
# owner_only = the entry's options no automatic answer may pick (`[]` for most gates; every option of AUT-OPTOUT),
# option_ids = one fixed id or null per option, in `options` order (`[]` with no options). An unreadable catalog
# reads as no marks (`[]` / nulls) — the catalog itself is the authority, and lane-answer still refuses on its own.
# Fail-SAFE: rows that do not parse at all ⇒ `questions: null` (unknown), exit 0.
_lanes_inbox_json() {
  local rows cat; rows="$(_lanes_inbox_rows "$1")"
  cat="$(bash "$HERE/lane-policy.sh" catalog --json 2>/dev/null)"; jq -e 'type == "object"' >/dev/null 2>&1 <<<"$cat" || cat='{}'
  printf '%s' "$rows" | jq -s -c --arg p "$2" --argjson cat "$cat" 'def str: if type == "string" then . else null end;
    def bare: sub(" *\\(Recommended\\)$"; "");
    sort_by(.at, .lane, .id)
    | {schema_version: 1, parent_run_id: $p, questions: [.[] | . as $r
        | ($r.qs | if length == 0 then [{question: null, header: null, options: []}] else . end)[]
        | (try {question: ((.question? // null) | str), header: ((.header? // null) | str),
                options: [.options[]? | (.label? // empty) | tostring], multiSelect: (.multiSelect? == true)}
           catch {question: null, header: null, options: [], multiSelect: false}) as $q
        | ((if $q.header == null then null else $cat[$q.header] end) // {}) as $row
        | {lane: $r.lane, tool_use_id: $r.id, question: $q.question,
           asked_at: (if $r.at == "unknown" then null else $r.at end), header: $q.header,
           options: $q.options, multiSelect: $q.multiSelect,
           owner_only: [$q.options[] | select(bare as $o | ($row.owner_only // []) | index($o))],
           option_ids: [$q.options[] | (($row.option_ids // {})[bare] // null)]}]}' 2>/dev/null \
    || jq -n -c --arg p "$2" '{schema_version: 1, parent_run_id: $p, questions: null}'
  return 0
}

# _lanes_resources_peak <fleet.log> — the wave's per-key peak, one `<key><TAB><value>` line per key in first-seen
# order: the ONE peak rule of both `--resources` views (text `peak:` line, `--resources --json`'s `peak`), so the
# two can never disagree — a value counts when it starts with a number, and the larger one wins under awk's own
# numeric reading (`v + 0`).
_lanes_resources_peak() {
  awk '{ for (i = 2; i <= NF; i++) { k = $i; v = $i; sub(/=.*/, "", k); sub(/^[^=]*=/, "", v)
          if (v ~ /^[0-9]+(\.[0-9]+)?/ && (!(k in pk) || v + 0 > pk[k] + 0)) { if (!(k in pk)) ord[++n] = k; pk[k] = v } } }
       END { for (j = 1; j <= n; j++) printf "%s\t%s\n", ord[j], pk[ord[j]] }' "$1"
}

# _lanes_resources_json <primary> <parent> — `lane-status --resources --json`: {schema_version: 1,
# parent_run_id, latest: {ts, machine: {k: v}, lanes: {"L<n>": {k: v}}}, peak: {k: v}} split exactly as
# _lanes_resources splits its text (the same lane-key regex; the peak from the text view's own helper,
# _lanes_resources_peak); a value is a JSON number only when its TEXT is a plain decimal (`8`, `2.5`, `2.50`,
# `-3`), decided by a regex so every jq version types it the same, else the string (`1e3`, `007`, `+4`,
# `200M`). No / empty fleet.log ⇒ latest / peak null + `reason` (the text's wording); an empty <parent> (no lane table) ⇒ parent_run_id null, reason "no lane
# table". Fail-SAFE: exit 0.
_lanes_resources_json() {
  local f="" why="" last="" pk="" out
  if [ -z "$2" ]; then why="no lane table"
  else f="$1/.supervisor/automate/$2.fleet.log"; [ -s "$f" ] || why="no fleet.log ($f)"
    [ -n "$why" ] || [ -r "$f" ] || why="fleet.log unreadable ($f)"; fi
  if [ -z "$why" ]; then
    last="$(tail -1 "$f")"; pk="$(_lanes_resources_peak "$f")"
    out="$(jq -n -c --arg p "$2" --arg last "$last" --arg pk "$pk" '
      def num: if test("^-?(0|[1-9][0-9]*)(\\.[0-9]+)?$") then tonumber else . end;
      def lanekey: test("(^|[_.])L[0-9]+([_.]|$)");
      def toks: [splits("[ \t]+") | select(. != "")];
      def kv: {k: sub("=.*"; ""), v: sub("^[^=]*="; "")};
      ($last | toks) as $t | [$t[1:][] | kv] as $kvs
      | {schema_version: 1, parent_run_id: $p,
         latest: {ts: ($t[0] // null),
           machine: (reduce ($kvs[] | select(.k | lanekey | not)) as $x ({}; .[$x.k] = ($x.v | num))),
           lanes: (reduce ($kvs[] | select(.k | lanekey)) as $x ({}; .[$x.k | capture("(?<l>L[0-9]+)").l][$x.k] = ($x.v | num)))},
         peak: (reduce ($pk | split("\n")[] | select(. != "") | capture("^(?<k>[^\t]*)\t(?<v>.*)$")) as $x ({};
             .[$x.k] = ($x.v | num)))}' 2>/dev/null)"
    [ -n "$out" ] && { printf '%s\n' "$out"; return 0; }
    why="fleet.log unreadable ($f)"
  fi
  jq -n -c --arg p "$2" --arg why "$why" '{schema_version: 1, parent_run_id: (if $p == "" then null else $p end),
    latest: null, peak: null, reason: $why}'
  return 0
}

# _lanes_watch [<parent_runfile>] — the full plain view (`--verbose`) every LOOMWRIGHT_LANES_WATCH_INTERVAL_S (default 15)
# seconds; LOOMWRIGHT_LANES_WATCH_ITERATIONS (default 0 = until interrupted) is the test seam.
_lanes_watch() {
  local n="${LOOMWRIGHT_LANES_WATCH_ITERATIONS:-0}" iv="${LOOMWRIGHT_LANES_WATCH_INTERVAL_S:-15}" i=0
  case "$n" in ''|*[!0-9]*) n=0 ;; esac
  case "$iv" in ''|*[!0-9]*) iv=15 ;; esac
  while :; do
    [ -t 1 ] && printf '\033[H\033[2J'
    echo "lane-status --watch — $(now_utc) — every ${iv}s (interrupt to stop)"
    if [ -n "${1:-}" ]; then lanes_status "$1" --verbose; else lanes_status --verbose; fi
    i=$((i + 1)); [ "$n" -gt 0 ] && [ "$i" -ge "$n" ] && return 0
    sleep "$iv"
  done
}

# _lanes_wait_print — stdin "<key>\t<line>" rows ⇒ `lane-wait: <line>`; a question row's text (after its
# first ` — `; the `question <lane> <id> asked <at>` prefix never holds one) is clipped with _lanes_clip 160.
_lanes_wait_print() {
  local key body
  while IFS="$(printf '\t')" read -r key body; do
    [ -n "$key" ] || continue
    case "$key" in
      question\ *) body="${body%% — *} — $(printf '%s' "${body#* — }" | _lanes_clip 160)" ;;
    esac
    printf 'lane-wait: %s\n' "$body"
  done
}

# lane-wait <parent_runfile> [--interval S] [--timeout S] — the coordinator's lane watcher (§14 "The
# per-wave loop" step 8). A lane that needs the owner records it and goes quiet (relay-hook defers and the
# lane exits; a park is a run-file line): nothing else tells the coordinator session, so a question sat
# unseen until the owner happened to look (W3, 2026-10-11 — two lanes waited 22–24 min). This blocks,
# token-free (a `sleep` loop over `lane-status --json`), until an ATTENTION event appears that its seen
# ledger has not reported, prints it and exits 0 — the coordinator runs it as a BACKGROUND command, so the
# host re-invokes the coordinator when it exits, and re-arms it after relaying. Events, one line each:
#   lane-wait: question <lane> <tool_use_id> asked <asked_at> — <question, clipped by _lanes_clip 160>
#   lane-wait: state <lane> <state> — pr <url|->   (state ∉ _LANES_WAIT_LIVE and ∉ _LANES_WAIT_QUIET)
#   lane-wait: deliver <lane> <tool_use_id> — …     (an answer_pending lane whose HELD answer admission would now let
#                                                    through: _lanes_wait_deliverable; keyed like a state)
#   lane-wait: queue <k> added — <run_id> …         (the owner added <k> item(s) to the run's Queue with
#                                                    `automate-queue.sh add`: one event per `queue-add:` Progress line,
#                                                    keyed by its ordinal and reported once for good, like a question)
#   lane-wait: parallel raised <old> → <new> — <run_id> …  (the owner raised the run's lane count with `lane-parallel`:
#                                                    one event per raising `lane-parallel:` Progress line, keyed
#                                                    `queue parallel <ordinal>`, reported once for good; a lower is
#                                                    no event — the next fill already starts fewer)
#   lane-wait: relaunch <lane> — …                   (a held_for_load lane — no held answer — whose launch admission would
#                                                    now let through, ONLY when lane-wait cannot relaunch it itself: the
#                                                    owner set auto_resume off, or LOOMWRIGHT_AUTO_RESUME_ARM=0; keyed like
#                                                    a state. Otherwise lane-wait relaunches it — _lanes_wait_relaunch)
# A state is an event unless it is LIVE (the lane is working) or QUIET (a state the coordinator itself
# drives and needs no wake-up for: awaiting_merge, awaiting_go, done, removed, abandoned). This is a
# deny-list on purpose: `_lanes_parked` reports ANY non-empty run-file `pause_reason` as the lane's state
# (token_ceiling, run_lock_held, trail_pr_open, closeout_leftover, …) and an attention ALLOW-list kept
# missing them (round 3 found `failed`) — a lane in a missed state was invisible and `idle` fired past
# it. A new or unknown state (incl. a fail-safe `unknown`) now fails TOWARD notifying, once per entry.
# then one hint line per event kind present: state events ⇒ `lane-wait: act — …` (handle the lane per
# SKILL §14 "Lane states", then re-arm); deliveries ⇒ `lane-wait: deliver — …` (run each --deliver-pending under the
# session's owner command, then re-arm); relaunches ⇒ `lane-wait: relaunch — …` (only the owner's own session can relaunch
# them: run each named lane-launch under the command the owner typed, then re-arm); questions ⇒ `lane-wait: relay — …` (last when present). No live
# lane left (none created / running / held / answer_pending) and nothing new ⇒ `lane-wait: idle — no
# lane is running; nothing changes until the owner acts`, exit 0 (never a forever-poll of parked lanes). `--timeout S` (default 0 = none) ⇒
# `lane-wait: timeout after <S>s — nothing new`, exit 0. Unreadable status ⇒ retried next interval.
# Seen ledger: `<automate dir>/<parent_run_id>.lane-wait-seen`, one key per line — a question key is kept
# for good (tool_use_ids never repeat), a state key only while that lane is still in that state, so a
# lane that stalls, is resumed and stalls again is reported again. Keys are recorded when PRINTED: a
# coordinator that dies after the exit and before relaying does not see them again from lane-wait (its
# next `--resume` runs `lane-status --inbox`, which lists every pending question regardless).
# Liveness marker: once it has a lane table to watch, lane-wait writes `<automate dir>/<parent_run_id>.
# lane-wait.pid` = `<its pid> <start epoch>` (tmp+mv) and an EXIT trap (TERM / INT / HUP exit through it)
# removes it ONLY while the file still names ITS pid — a second lane-wait armed meanwhile owns the file
# and keeps it. The coordinator's Stop hook (guard-lane-wait-armed.sh) reads it: a coordinator turn that
# ends with a live wave and no live watcher is sent back to arm one. A stale marker (pid gone, or reused
# by a process that is not a lane-wait) reads as no watcher.
# A HELD launch is the one thing it starts (_lanes_wait_relaunch): once admission would let a held_for_load lane through,
# it hands that lane to automate-auto-resume.sh `fire --trigger load_cleared --lane <lane>` — the deterministic resumer,
# under the owner's standing launch authority for a run the owner started — and lane-launch's own gate decides. A
# launch that goes through is a running lane (live, no event); one HELD again stays held_for_load and is a NON-event:
# nothing is printed, lane-wait does not exit (so no coordinator is woken), and that lane is not tried again for
# LOOMWRIGHT_LANES_WAIT_RELAUNCH_BACKOFF_S seconds (default 120), doubled on each re-hold up to 16x, reset by a launch.
# Otherwise it never answers, launches, resumes or writes into a lane. Exits 0 except a usage error (2).
_LANES_WAIT_QUIET='["awaiting_merge","awaiting_go","done","removed","abandoned"]'
_LANES_WAIT_LIVE='["created","running","held_for_load","answer_pending"]'
_LANES_WAIT_MARK=""
# _lanes_wait_unmark — remove lane-wait's liveness marker iff it still names this process.
_lanes_wait_unmark() {
  [ -n "$_LANES_WAIT_MARK" ] || return 0
  [ "$(awk 'NR == 1 { print $1 }' "$_LANES_WAIT_MARK" 2>/dev/null)" = "$$" ] && rm -f "$_LANES_WAIT_MARK" 2>/dev/null
  _LANES_WAIT_MARK=""
  return 0
}

# _lanes_quick_state <path> <pid> <pid_start> <table_state> <answer-pending file> — a lane's state as
# _lanes_lane_json classifies it, in its first-match order, but only as far as the live / attention
# split needs and with NO gh or ci-slot read and no full stream-log read (the coordinator's Stop hook runs
# it at every turn end): answer_pending · blocked_launch · held_for_load · created · missing · running ·
# awaiting_input · running again in the answer-relaunch gap (_lanes_resume_in_flight, a log-tail read) · `other` (removed / abandoned and every state past awaiting_input: a park, died,
# lost_to_reset, stalled — none of them live, none an unanswered question). Membership in
# _LANES_WAIT_LIVE stays the caller's: this never restates that set.
_lanes_quick_state() {
  local path="$1" pid="$2" st="$3" ts="$4" apf="${5:-}" pend="" alive=0 nq=0
  case "$ts" in removed|abandoned) printf 'other'; return 0 ;; esac
  lanes_proc_alive "$pid" "$st" "$path" && alive=1
  [ -d "$path/.supervisor/inbox" ] && _lanes_pending_question "$path/.supervisor/inbox" >/dev/null && nq=1
  if [ "$alive" = 0 ] && [ "$nq" = 1 ] && [ -n "$apf" ] && [ -s "$apf" ]; then
    pend="$(jq -r '.tool_use_id // empty' "$apf" 2>/dev/null)"
    case "$pend" in ''|*[!A-Za-z0-9_-]*) pend="" ;; esac
    if [ -n "$pend" ] && { [ ! -f "$path/.supervisor/inbox/questions/$pend.json" ] || [ -e "$path/.supervisor/inbox/answers/$pend.json" ]; }; then pend=""; fi
  fi
  [ -n "$pend" ] && { printf 'answer_pending'; return 0; }
  case "$ts" in
    blocked_launch) printf 'blocked_launch' ;;
    held_for_load) if [ "$nq" = 1 ] && [ -d "$path" ] && [ "$alive" = 0 ]; then printf 'awaiting_input'; else printf 'held_for_load'; fi ;;
    created) printf 'created' ;;
    *) if [ ! -d "$path" ]; then printf 'missing'
       elif [ "$alive" = 1 ]; then printf 'running'
       elif [ "$nq" = 1 ]; then printf 'awaiting_input'
       elif [ ! -e "$path.died" ] && _lanes_resume_in_flight "$path.stream.log" "$path/.supervisor/inbox" "$(date -u +%s)" >/dev/null; then
         printf 'running'   # the answer-relaunch gap, as _lanes_lane_json reads it (a stream-log tail only)
       else printf 'other'; fi ;;
  esac
}
# _lanes_wait_deliverable <status doc> <automate dir> <parent> — one "<key>\t<line>" row per lane that admission
# (_lanes_admission, launch.sh — the check that HELD it) would now let through, else nothing:
#   deliver <lane> <tool_use_id> — an answer_pending lane: lane-answer <path> --deliver-pending --owner-command '<cmd>'
#   relaunch <lane> — a held_for_load lane (no held answer: that one reads answer_pending, and one holding a question
#     reads awaiting_input): lane-launch <path> [--continue] --owner-command '<cmd>' — --continue when the lane has a
#     recorded session (the form auto-resume's hold release uses), the plain launch when it never started one
# The machine half of admission (the memory trip and the ONE load read) is read once per poll, only when a lane reads
# answer_pending or held_for_load. The owner-hold half: deliveries keep their single check (the first answer_pending
# lane's); each held_for_load lane's own hold is checked for it, so a lane the owner held is never reported, and one
# held lane never silences another. Read-only: it delivers and launches nothing and writes nothing (that is the
# coordinator's, under its owner command).
# _lanes_wait_queue_adds <parent_runfile> <parent_run_id> — one `\nqueue <n>\tqueue <k> added — …` event per
# `queue-add: added` line in the parent's ## Progress (n = its ordinal among those lines; Progress is append-only, so
# the ordinal is stable), then one `\nqueue parallel <n>\tparallel raised <old> → <new> — …` event per `lane-parallel:`
# Progress line that RAISED the lane count (n = its ordinal among the lane-parallel lines). The coordinator's answer
# to either is a fill (lanes.md "Refill"); nothing here starts a lane.
_lanes_wait_queue_adds() {
  local f="$1"; case "$f" in *.lanes) f="${f%.lanes}.md" ;; esac
  awk -v run="$2" '
    /^## / { p = ($0 ~ /^## Progress[[:space:]]*$/); next }
    p && / queue-add: added [0-9]+ item/ {
      n++; l = $0; sub(/^.* queue-add: added /, "", l); k = l; sub(/ .*$/, "", k)
      printf "\nqueue %d\tqueue %s added — %s — run lane-fill and the Refill now (lanes.md \"Refill\")", n, k, run
    }
    p && / lane-parallel: [0-9]+ → [0-9]+ by / {
      m++; l = $0; sub(/^.* lane-parallel: /, "", l); a = l; sub(/ .*$/, "", a); b = l; sub(/^[0-9]+ → /, "", b); sub(/ .*$/, "", b)
      if (b + 0 > a + 0) printf "\nqueue parallel %d\tparallel raised %s → %s — %s — run lane-fill and the Refill now (lanes.md \"Refill\")", m, a, b, run
    }' "$f" 2>/dev/null
}

_lanes_wait_deliverable() {
  local ap hl tab
  tab="$(printf '\t')"
  ap="$(jq -r '.lanes[]? | select(.state == "answer_pending") | [.lane, .path] | @tsv' <<<"$1" 2>/dev/null)"
  hl="$(jq -r '.lanes[]? | select(.state == "held_for_load") | [.lane, .path, (.session_id // "")] | @tsv' <<<"$1" 2>/dev/null)"
  [ -n "$ap$hl" ] || return 0
  (
    local lane path id sid cont
    _lane_ctx "$(printf '%s\n' "${ap:-$hl}" | head -1 | cut -f2)" >/dev/null 2>&1 || exit 0
    _lanes_admission_machine >/dev/null 2>&1 || exit 0
    if [ -n "$ap" ] && _lanes_admission_hold >/dev/null 2>&1; then
      while IFS="$tab" read -r lane path; do
        id="$(jq -r '.tool_use_id // empty' "$2/$3.$lane.answer-pending.json" 2>/dev/null)"
        case "$id" in ''|*[!A-Za-z0-9_-]*) continue ;; esac
        printf '\ndeliver %s %s\tdeliver %s %s — load allows the held answer now: lane-answer %s --deliver-pending --owner-command '"'"'<cmd>'"'"'' \
          "$lane" "$id" "$lane" "$id" "$path"
      done <<<"$ap"
    fi
    [ -n "$hl" ] || exit 0
    while IFS="$tab" read -r lane path sid; do
      case "$lane" in ''|*[!A-Za-z0-9_-]*) continue ;; esac
      LN_LANE="$lane"; _lanes_admission_hold >/dev/null 2>&1 || continue
      cont=""; [ -n "$sid" ] && cont=" --continue"
      printf '\nrelaunch %s\trelaunch %s — admission allows its HELD launch now: lane-launch %s%s --owner-command '"'"'<cmd>'"'"'' \
        "$lane" "$lane" "$path" "$cont"
    done <<<"$hl"
  )
}
# _lanes_wait_relaunch <parent_runfile> — reads lane-wait's current "<key>\t<line>" rows on stdin (sets _LANES_WAIT_KEPT
# to every row that is still an event). A `relaunch <lane>` row is acted on here, not reported (run
# automate-2026-12-09-005520, 2026-12-15: five coordinator wakes, ~$5, and none launched L20 — one had its call refused
# by the host for a `$(…)` argument; the rest never saw the line (a host wakes a coordinator with `/automate --resume
# <run>` alone) and read lane-status, whose held_for_load reason is the one recorded at the HOLD ("load busy"); then the
# seen ledger kept the `relaunch L20` key and the lane was never offered again for 7.5h). A relaunch never goes
# through the ledger, so no stale key can suppress it. The resumer runs in its
# own process group (`set -m`; macOS has no setsid), so the lane it starts never shares this watcher's group — a host
# that kills the watcher's group kills no lane. Backoff state is this process's own (_LANES_WAIT_BACKOFF lines
# `<lane> <next epoch> <delay>`): a re-armed watcher may try once at once, never more often than its interval.
_LANES_WAIT_KEPT=""; _LANES_WAIT_BACKOFF=""
_lanes_wait_relaunch() {
  local rf="$1" row lane out now next delay base tab
  tab="$(printf '\t')"; _LANES_WAIT_KEPT=""
  base="${LOOMWRIGHT_LANES_WAIT_RELAUNCH_BACKOFF_S:-120}"; case "$base" in ''|*[!0-9]*|0) base=120 ;; esac
  while IFS= read -r row; do
    [ -n "$row" ] || continue
    case "$row" in
      "relaunch "*"$tab"*) ;;
      *) _LANES_WAIT_KEPT="$_LANES_WAIT_KEPT$row"$'\n'; continue ;;
    esac
    if [ "${LOOMWRIGHT_AUTO_RESUME_ARM:-1}" = 0 ]; then _LANES_WAIT_KEPT="$_LANES_WAIT_KEPT$row"$'\n'; continue; fi
    lane="${row%%"$tab"*}"; lane="${lane#relaunch }"
    case "$lane" in L[0-9]|L[0-9][0-9]) ;; *) continue ;; esac
    now="$(date +%s)"
    next="$(awk -v l="$lane" '$1 == l { print $2 }' <<<"$_LANES_WAIT_BACKOFF")"; case "$next" in ''|*[!0-9]*) next=0 ;; esac
    [ "$now" -ge "$next" ] || continue
    out="$( set -m 2>/dev/null; bash "${LOOMWRIGHT_LANES_WAIT_RESUMER:-$HERE/automate-auto-resume.sh}" fire "$rf" --trigger load_cleared \
      --lane "$lane" </dev/null 2>&1 & wait $! )"
    delay="$(awk -v l="$lane" '$1 == l { print $3 }' <<<"$_LANES_WAIT_BACKOFF")"
    _LANES_WAIT_BACKOFF="$(awk -v l="$lane" '$1 != l' <<<"$_LANES_WAIT_BACKOFF")"
    case "$out" in
      *"load_cleared — $lane "*"(exit 0)"*) ;;                     # launched: a running lane, nothing to report
      *"auto_resume: off"*) _LANES_WAIT_KEPT="$_LANES_WAIT_KEPT$row"$'\n' ;;   # the owner stopped auto-resume: their session relaunches
      *)                                                            # HELD again, a busy claim, a refusal: quiet, back off
        case "$delay" in ''|*[!0-9]*) delay="$base" ;; *) delay=$((delay * 2)); [ "$delay" -le $((base * 16)) ] || delay=$((base * 16)) ;; esac
        _LANES_WAIT_BACKOFF="$_LANES_WAIT_BACKOFF"$'\n'"$lane $((now + delay)) $delay" ;;
    esac
  done
  return 0
}
lanes_wait() {
  local rf="" iv="${LOOMWRIGHT_LANES_WAIT_INTERVAL_S:-15}" to=0 start doc parent ledger cur keep new live
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --interval) iv="${2:-}"; shift ;;
      --timeout) to="${2:-}"; shift ;;
      -*) echo "lane-wait: unknown flag '$1'" >&2; return 2 ;;
      *) [ -z "$rf" ] || { echo "lane-wait: unexpected argument '$1'" >&2; return 2; }; rf="$1" ;;
    esac
    shift
  done
  [ -n "$rf" ] || { echo "usage: lane-wait <parent_runfile> [--interval S] [--timeout S]" >&2; return 2; }
  case "$iv" in ''|*[!0-9]*|0) echo "lane-wait: --interval must be a positive integer" >&2; return 2 ;; esac
  case "$to" in ''|*[!0-9]*) echo "lane-wait: --timeout must be a non-negative integer" >&2; return 2 ;; esac
  _lanes_table_for "$rf" >/dev/null 2>&1 || { echo "lane-wait: idle — no lane table for ${rf} (nothing to watch)"; return 0; }
  start="$(date +%s)"
  _LANES_WAIT_MARK="$(basename "$rf")"; _LANES_WAIT_MARK="${_LANES_WAIT_MARK%.md}"
  _LANES_WAIT_MARK="$(dirname "$rf")/${_LANES_WAIT_MARK%.lanes}.lane-wait.pid"
  { printf '%s %s\n' "$$" "$start" > "$_LANES_WAIT_MARK.tmp.$$" && mv "$_LANES_WAIT_MARK.tmp.$$" "$_LANES_WAIT_MARK"; } 2>/dev/null \
    || rm -f "$_LANES_WAIT_MARK.tmp.$$" 2>/dev/null
  trap '_lanes_wait_unmark' EXIT
  trap '_lanes_wait_unmark; exit 143' TERM
  trap '_lanes_wait_unmark; exit 130' INT
  trap '_lanes_wait_unmark; exit 129' HUP
  while :; do
    doc="$(lanes_status "$rf" --json 2>/dev/null)"
    parent="$(jq -r '.parent_run_id // empty' <<<"$doc" 2>/dev/null)"
    if [ -n "$parent" ]; then
      ledger="$(dirname "$rf")/$parent.lane-wait-seen"
      # Current attention events: "<key>\t<line>"; the key is what the ledger dedupes on.
      # The `awaiting_input` guard below drops that state line when its questions already
      # report it; its question-less branch is belt-and-suspenders — today _lanes_lane_json
      # sets state=awaiting_input only when a question exists, so that branch is unreachable,
      # but it keeps a question-less awaiting_input reported if that invariant ever changes.
      # The question text is emitted whole (one line) and clipped by _lanes_clip when PRINTED.
      cur="$(jq -r --argjson live "$_LANES_WAIT_LIVE" --argjson quiet "$_LANES_WAIT_QUIET" '
        .lanes[]? as $l
        | ( ($l.questions // [])[]
            | "question \($l.lane) \(.id)\tquestion \($l.lane) \(.id) asked \(.asked_at // "unknown") — \((.question // "") | gsub("[\\r\\n\\t]+"; " "))" ),
          ( select(($live | index($l.state)) == null and ($quiet | index($l.state)) == null)
            | select($l.state != "awaiting_input" or (($l.questions // []) | length) == 0)
            | "state \($l.lane) \($l.state)\tstate \($l.lane) \($l.state) — pr \($l.pr // "-")\(if $l.state == "stalled" and $l.reason then " — \($l.reason)" else "" end)" )' <<<"$doc" 2>/dev/null)"
      # A HELD answer (answer_pending) is live, so it alone never woke the coordinator, and only the coordinator — under
      # the owner command typed in its session — delivers it (L6, 2026-12-10 13:42Z: it sat pending while lane-wait
      # ran). Once admission would let the delivery through, it is a `deliver` event (keyed like a state: reported
      # again after a delivery that was HELD once more). A lane HELD at launch (held_for_load, no held answer) is live
      # too, and nothing relaunched it while the coordinator sat here (run automate-2026-12-09-005520, 2026-12-13: L10
      # held 80+ min after its scope re-gate relaunch, load long since back under the bar): once admission would let
      # its launch through, it is a `relaunch` event, keyed and reported again the same way. Admission's machine half
      # is per machine: one read per poll, only when a lane reads answer_pending or held_for_load.
      cur="$cur$(_lanes_wait_deliverable "$doc" "$(dirname "$rf")" "$parent")"
      # An owner's `automate-queue.sh add` (queue-add: Progress line), or an owner's raise of the lane count
      # (`lane-parallel`), wakes a live coordinator to fill now.
      cur="$cur$(_lanes_wait_queue_adds "$rf" "$parent")"
      # …and a lane HELD at launch is relaunched here, through the resumer, not reported (_lanes_wait_relaunch): only
      # lane-launch's own gate decides, and a launch HELD again is a non-event, so a load hovering at the bar never
      # wakes a coordinator. The `relaunch` event remains for a run whose owner stopped auto-resume.
      _lanes_wait_relaunch "$rf" <<<"$cur"; cur="$_LANES_WAIT_KEPT"
      # Ledger pruned to what is still true: every question key, and state / deliver / relaunch keys still current.
      keep="$( { [ -f "$ledger" ] && cat "$ledger"; } 2>/dev/null | while IFS= read -r k; do
        case "$k" in
          question\ *|queue\ *) printf '%s\n' "$k" ;;
          state\ *|deliver\ *|relaunch\ *) grep -qxF -- "$k" <<<"$(cut -f1 <<<"$cur")" && printf '%s\n' "$k" ;;
        esac
      done)"
      new="$(printf '%s\n' "$cur" | while IFS= read -r ln; do
        [ -n "$ln" ] || continue
        grep -qxF -- "$(cut -f1 <<<"$ln")" <<<"$keep" || printf '%s\n' "$ln"
      done)"
      if [ -n "$new" ]; then
        { [ -n "$keep" ] && printf '%s\n' "$keep"; printf '%s\n' "$new" | cut -f1; } > "$ledger.tmp.$$" 2>/dev/null \
          && mv "$ledger.tmp.$$" "$ledger" 2>/dev/null || rm -f "$ledger.tmp.$$" 2>/dev/null
        printf '%s\n' "$new" | _lanes_wait_print
        grep -q '^state ' <<<"$new" \
          && echo "lane-wait: act — handle each state line per the automate-loop skill §14 \"Lane states and what the coordinator does\" (report it to the owner; resume a stalled lane once, by the command its reason names; ready_for_release ⇒ wave-end handling; scope_hold ⇒ the scope re-gate: lane-status --inbox shows its question (clear with no widening ⇒ lane-scope-decide <lane> continue; otherwise relay its LP-SCOPE / AUT-OVERLAP / AUT-DRIFT question — AUT-DRIFT when its requirement changed, an unreadable requirement refusing continue until it reads — and record the answer with lane-answer <lane_dir> scope_hold — cannot ask ⇒ leave it, the inbox holds it for the owner); no_pr_stop ⇒ never resume it: relay its AUT-NOPR question (Defer / Drop) from lane-status --inbox and record the answer with lane-answer <lane_dir> no_pr_stop — cannot ask ⇒ leave it, the inbox holds it — while the other lanes go on; any other state — died / lost_to_reset / escalated / failed / gone or a run-file park such as token_ceiling — the owner decides), then re-arm lane-wait"
        grep -q '^deliver ' <<<"$new" \
          && echo "lane-wait: deliver — load allows each held answer above now: run its lane-answer <lane_dir> --deliver-pending --owner-command '<the /automate --resume command the owner typed in this session>' (a HELD reply keeps it pending; it is reported again once load allows), then re-arm lane-wait"
        grep -q '^relaunch ' <<<"$new" \
          && echo "lane-wait: relaunch — admission allows each HELD lane above now, and lane-wait does not relaunch it itself (auto-resume is off for this run, or LOOMWRIGHT_AUTO_RESUME_ARM=0): in the owner's own session, run its lane-launch exactly as named with --owner-command set to the /automate command the owner typed there (a host-woken session has none: leave it for the owner); HELD again keeps it held_for_load and it is reported again once admission allows; then re-arm lane-wait"
        grep -q '^queue ' <<<"$new" \
          && echo "lane-wait: fill — the owner added items to the Queue or raised the lane count: run fleet-closeout, then the Refill (plan-waves <parent_runfile> --max N, lane-create for each item lane-fill <parent_runfile> --starts names, lane-fill <parent_runfile> --write), then re-arm lane-wait"
        grep -q '^question ' <<<"$new" \
          && echo "lane-wait: relay — show each question to the owner verbatim (lane-status $rf --inbox), deliver only the owner's answer with lane-answer, then re-arm lane-wait"
        return 0
      fi
      # Nothing new: the ledger is rewritten to exactly `keep` — removed when keep is empty, so a lone
      # stale state key (L1 stalled → running) is pruned too and the re-entered state reports again.
      if [ -f "$ledger" ]; then
        if [ -n "$keep" ]; then
          { printf '%s\n' "$keep" > "$ledger.tmp.$$" 2>/dev/null && mv "$ledger.tmp.$$" "$ledger" 2>/dev/null; } || rm -f "$ledger.tmp.$$" 2>/dev/null
        else
          rm -f "$ledger" 2>/dev/null
        fi
      fi
      live="$(jq -r --argjson live "$_LANES_WAIT_LIVE" '[.lanes[]? | .state as $s | select($live | index($s))] | length' <<<"$doc" 2>/dev/null)"
      if [ "${live:-1}" = 0 ]; then
        echo "lane-wait: idle — no lane is running; nothing changes until the owner acts"
        return 0
      fi
    fi
    if [ "$to" -gt 0 ] && [ "$(( $(date +%s) - start ))" -ge "$to" ]; then
      echo "lane-wait: timeout after ${to}s — nothing new"
      return 0
    fi
    sleep "$iv"
  done
}

# ==================================================================================================
# lane-feed <lane_dir|L<n>> [--follow] — a readable narration of the lane's stream log.
_LANES_FEED_JQ='fromjson? |
  if .type == "system" and .subtype == "init" then "[init] session \(.session_id // "?")"
  elif .type == "assistant" then (.message.content[]? |
    if .type == "text" then ((.text // "") | gsub("[\\r\\n\\t]+"; " ") | gsub("^ +| +$"; "")) as $t
      | select($t != "") | "[say] \($t[0:200])"
    elif .type == "tool_use" then
      if (.name == "Task" or .name == "Agent") then "[spawn] \(.input.subagent_type // "agent"): \((.input.description // "") | tostring | .[0:120])"
      elif .name == "AskUserQuestion" then "[ask] \(((.input.questions // [])[0].question // "") | tostring | .[0:160])"
      elif .name == "Bash" and ((.input.command // "") | test("current-set")) and ((.input.command // "") | test("ready_for_release|awaiting_merge|escalated"))
        then "[park] \((.input.command // "") | gsub("[\\r\\n\\t]+"; " ") | .[0:160])"
      else "[tool] \(.name) \((.input.command // .input.description // .input.file_path // .input.pattern // "") | tostring | gsub("[\\r\\n\\t]+"; " ") | .[0:120])" end
    else empty end)
  elif .type == "result" then
    if .stop_reason == "tool_deferred" then "[park] deferred \(.deferred_tool_use.id // "?") — awaiting input"
    else "[end] \(.subtype // "?") stop_reason=\(.stop_reason // "?")" end
  else empty end'

lanes_feed() {
  local target="" follow=0 dir
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --follow) follow=1 ;;
      *) [ -z "$target" ] || die "lane-feed: unexpected argument '$1'"; target="$1" ;;
    esac
    shift
  done
  dir="$(_lanes_resolve "$target")"
  _lane_ctx "$dir" || die "lane-feed: not a lane: ${target:-<none>}"
  if [ ! -f "$LN_LOG" ] && [ "$follow" = 0 ]; then echo "lane-feed: $LN_LANE — no stream log yet ($LN_LOG)"; return 0; fi
  echo "lane-feed: $LN_LANE ($LN_RUN) — $LN_LOG"
  if [ "$follow" = 1 ]; then
    touch "$LN_LOG" 2>/dev/null
    # The pipeline never ends by itself (`tail -f`), so it runs in the BACKGROUND and this process
    # blocks on `wait`: bash defers a trapped signal until a FOREGROUND command returns, but a trapped
    # signal interrupts `wait`. On TERM / INT / HUP the trap kills the pipeline it started — `jobs -p`
    # names its first process (tail), `$!` its last (jq); grep then reads EOF — and exits, so killing
    # the lane-feed process alone leaves nothing behind (parallel-automate/24 F12). Async children of a
    # non-interactive bash start with SIGINT ignored, hence TERM to them whatever signal arrived here.
    _LANES_FEED_PIDS=""
    trap 'kill -TERM $(jobs -p) $_LANES_FEED_PIDS 2>/dev/null; exit 0' TERM INT HUP
    tail -n +1 -f "$LN_LOG" | grep --line-buffered '^{' | jq --unbuffered -r -R "$_LANES_FEED_JQ" 2>/dev/null &
    _LANES_FEED_PIDS="$(jobs -p) $!"
    wait
    trap - TERM INT HUP
    return 0
  fi
  grep '^{' "$LN_LOG" 2>/dev/null | jq -r -R "$_LANES_FEED_JQ" 2>/dev/null
  [ -f "$LN_DIED" ] && echo "[died] $(awk -F'\t' '$1 == "died_at" { print $2 }' "$LN_DIED" 2>/dev/null) — no terminal result"
  return 0
}

