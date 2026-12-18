#!/usr/bin/env bash
# pr-scorecard.sh — the PR scorecard: one card, on a Loomwright-opened PR, of the signals Loomwright
# already records (merge-gate outcome line, risk class, rubric, /verify, review rounds, tokens).
# It is NOT the feature scorecard (build-feature-scorecard.sh), which scores the plugin's own features.
# Contract (layout, machine block fields, statuses, attribution and join rules, the header rule):
# docs/result-schemas/pr-scorecard.md. This script owns only joining and rendering; every signal is
# read by its existing owner (classify-risk.sh, drain-rounds.sh, read-token-ledger.sh, run-root.sh).
#
# Usage:
#   bash "<plugin root>/scripts/pr-scorecard.sh" build <pr_url> [--root <dir>]
#   bash "<plugin root>/scripts/pr-scorecard.sh" post  <pr_url> [--root <dir>]
#
# build  READ-ONLY. Prints the card on stdout: line 1 the marker, line 2 the one-line header, then
#        the rows and the PR_SCORECARD machine block. Writes nothing. Its only `gh` call is the
#        `pr view` read of the PR's head and base.
# post   Builds the card, then upserts ONE comment: the oldest comment whose first line is the marker
#        AND whose author is the current `gh` identity is edited in place; with none, one is created.
#        Another author's marker comment is never edited. Nothing is ever deleted. It never edits
#        the PR itself (no title, body or state change) and never merges. Off-switch:
#        `.supervisor/config.json` `pr_scorecard_post` (absent or true ⇒ on; false ⇒ no write;
#        unreadable or malformed config ⇒ no write). Nothing calls `post` automatically.
#
# --root <dir>  The checkout whose `.supervisor/` is read and whose git repo the risk classifier
#        diffs. Default: run-root.sh's `lw_run_root` (as read-token-ledger.sh resolves it), else $PWD.
#
# Env: LOOMWRIGHT_GH_BIN (the `gh` to run), LOOMWRIGHT_JQ_BIN (the `jq` to run),
#      LOOMWRIGHT_HOST_MODE=1 ⇒ refused (`host_mode_unsupported`).
#
# Fail-SAFE: every refusal, `gh` failure, missing `jq` or render failure prints ONE stderr line
# `pr-scorecard: <code> — <detail>` and exits 0 with no card printed and nothing posted. A signal
# that cannot be read is rendered as its named status in the card, never as 0, false, pass or blank.
# Usage errors exit 2. bash 3.2 + BSD userland safe.

set -u

HERE="$(cd "$(dirname "${BASH_SOURCE[0]:-$0}")" && pwd)"
JQ="${LOOMWRIGHT_JQ_BIN:-jq}"
GH="${LOOMWRIGHT_GH_BIN:-gh}"

MARKER='<!-- loomwright:pr-scorecard -->'
HEADER_LABEL='Loomwright PR scorecard — internal, advisory, not a merge decision'
# The builder's ordered signal list (the code copy of docs/result-schemas/pr-scorecard.md
# §"Header line"). The header renders one slot per entry, in this order; the rows are this list
# plus `tokens`, which has no header slot.
HEADER_SLOT_ORDER="merge_gate risk_class rubric verify review_rounds"
ROW_ORDER="$HEADER_SLOT_ORDER tokens"
VERIFY_STATUS='unavailable (no PR-attributable verify source)'
CONDITIONS_REF='skills/automate-loop/SKILL.md §10'

note() { printf 'pr-scorecard: %s\n' "$*" >&2; }
# gh_why — the first line of the last gh call's stderr as " (<text>)", or nothing when it printed none.
gh_why() {
  local e=""
  [ -s "$TMP/gh.err" ] && e="$(head -n 1 "$TMP/gh.err" 2>/dev/null | tr -d '\r' | cut -c1-200)"
  [ -z "$e" ] || printf ' (%s)' "$e"
}
usage() {
  echo 'usage: pr-scorecard.sh build|post <pr_url> [--root <dir>]' >&2
  exit 2
}

# ---- arguments -------------------------------------------------------------------------------
CMD="${1:-}"
case "$CMD" in build|post) shift ;; *) usage ;; esac
URL=""; ROOT=""
while [ $# -gt 0 ]; do
  case "$1" in
    --root) [ $# -ge 2 ] || usage; ROOT="$2"; shift 2 ;;
    -h|--help) usage ;;
    -*) usage ;;
    *) [ -z "$URL" ] || usage; URL="$1"; shift ;;
  esac
done
[ -n "$URL" ] || usage

# ---- refusals that need nothing read ---------------------------------------------------------
if [ "${LOOMWRIGHT_HOST_MODE:-}" = 1 ]; then
  note "host_mode_unsupported — the PR scorecard reads a checkout's .supervisor/ (LOOMWRIGHT_HOST_MODE=1); nothing built or posted"
  exit 0
fi
if ! command -v "$JQ" >/dev/null 2>&1 || ! printf '{}' | "$JQ" -e . >/dev/null 2>&1; then
  note "jq_unavailable — '$JQ' is missing or not functional; nothing built or posted"
  exit 0
fi
URL="${URL%/}"
OWNER=""; REPO=""; PRNUM=""
if [[ "$URL" =~ ^https://github\.com/([A-Za-z0-9_.-]+)/([A-Za-z0-9_.-]+)/pull/([0-9]+)$ ]]; then
  OWNER="${BASH_REMATCH[1]}"; REPO="${BASH_REMATCH[2]}"; PRNUM="${BASH_REMATCH[3]}"
fi
if [ -z "${PRNUM:-}" ] || case "$OWNER/$REPO" in .*|*/.|*/..) true ;; *) false ;; esac; then
  note "bad_pr_url — '$(printf '%s' "$URL" | tr -d '\r\n' | cut -c1-200)' is not https://github.com/<owner>/<repo>/pull/<n>; nothing built or posted"
  exit 0
fi

# ---- root ------------------------------------------------------------------------------------
if [ -z "$ROOT" ]; then
  if . "$HERE/run-root.sh" 2>/dev/null; then
    ROOT="$(lw_run_root 2>/dev/null)"; _rr=$?
    if [ "$_rr" -eq 3 ]; then
      note "run_root_link_dangling — the run-root link of this checkout does not resolve; nothing built or posted"
      exit 0
    fi
    [ "$_rr" -eq 0 ] || ROOT=""
  fi
  [ -n "$ROOT" ] || ROOT="$PWD"
fi
if [ ! -d "$ROOT" ]; then
  note "root_unreadable — '$ROOT' is not a directory; nothing built or posted"
  exit 0
fi
ROOT="$(cd "$ROOT" && pwd)"
SUP="$ROOT/.supervisor"

TMP="$(mktemp -d 2>/dev/null)" || { note "tmpdir_unavailable — nothing built or posted"; exit 0; }
trap 'rm -rf "$TMP" 2>/dev/null' EXIT

# ---- post: the off-switch is read before anything else is ------------------------------------
if [ "$CMD" = post ]; then
  CFG="$SUP/config.json"
  if [ -e "$CFG" ]; then
    if [ ! -r "$CFG" ]; then
      note "config_unreadable — $CFG cannot be read; not posting"
      exit 0
    fi
    _pv="$("$JQ" -r 'if type == "object" then (if has("pr_scorecard_post") then (.pr_scorecard_post | if type == "boolean" then tostring else "bad" end) else "absent" end) else "bad" end' "$CFG" 2>/dev/null)" || _pv="bad"
    case "$_pv" in
      true|absent) ;;
      false) note "post_disabled — posting is off (.supervisor/config.json pr_scorecard_post is false); no comment written"; exit 0 ;;
      *) note "config_malformed — $CFG is not a JSON object with a boolean pr_scorecard_post; not posting"; exit 0 ;;
    esac
  fi
fi

# ---- join: session logs ----------------------------------------------------------------------
# Every session_end naming the PR (pr_url) and every pr_created event naming it (url), one compact
# record each. A log file that does not hold the URL text is never parsed.
EVENTS="$TMP/events.jsonl"; : > "$EVENTS"
_had_ng=0; shopt -q nullglob && _had_ng=1; shopt -s nullglob
LOG_FILES=()
for f in "$SUP"/logs/*.jsonl; do
  [ -f "$f" ] && [ -r "$f" ] && grep -qF -- "$URL" "$f" 2>/dev/null && LOG_FILES+=("$f")
done
RUN_FILES=()
for f in "$SUP"/automate/*.md; do
  [ -f "$f" ] && [ -r "$f" ] || continue
  env LC_ALL=C grep -qE '^ {0,3}#[[:blank:]]*[Aa][Uu][Tt][Oo][Mm][Aa][Tt][Ee][[:blank:]]+[Rr][Uu][Nn][[:blank:]]*:' "$f" 2>/dev/null || continue
  grep -qF -- "$URL" "$f" 2>/dev/null && RUN_FILES+=("$f")
done
[ "$_had_ng" -eq 1 ] || shopt -u nullglob

if [ "${#LOG_FILES[@]}" -gt 0 ]; then
  "$JQ" -R -c --arg u "$URL" '
    fromjson? | objects
    | select((.event == "session_end" and .pr_url == $u) or (.event == "pr_created" and .url == $u))
    | (input_filename | split("/") | last | sub("\\.jsonl$"; "")) as $base
    | {event, ts: ((.ts | strings) // ""),
       sid: ((if .event == "pr_created" then ((.session_id | strings) // $base) else $base end) | gsub("[^A-Za-z0-9_-]"; "")),
       rubric_score: (if has("rubric_score") then .rubric_score else null end),
       heal_iterations: (if has("heal_iterations") then .heal_iterations else null end)}
  ' "${LOG_FILES[@]}" >> "$EVENTS" 2>/dev/null || true
fi

# ---- join: /automate run files ---------------------------------------------------------------
# The gate-line matcher: the ONLY place the recorded gate-outcome line shapes live. A line is
# attributed to this PR only when its own text puts this PR's URL in the shape's URL slot, right
# after the Progress timestamp (docs/result-schemas/pr-scorecard.md §"Gate attribution").
GATE_LINE_MATCHER_JQ='
def gate_shapes($u): [
  {p: "parked awaiting_merge \($u) — gate-eval ", tail: true},
  {p: "merge-parked \($u) — ", tail: true},
  {p: "merged \($u) through the merge gate (gate-eval MERGE)", tail: false}
];'
RUNS="$TMP/runs.jsonl"; : > "$RUNS"
if [ "${#RUN_FILES[@]}" -gt 0 ]; then
  for f in "${RUN_FILES[@]}"; do
    "$JQ" -R -s -c --arg u "$URL" --arg file "$(basename "$f")" "$GATE_LINE_MATCHER_JQ"'
      def has_url($u): . as $s | ($u | length) as $n
        | [$s | indices($u)[] | $s[(. + $n):(. + $n + 1)]] | any(. == "" or (test("^[0-9]") | not));
      def strip_dot: sub("^\\./"; "");
      def outcome($r):
        if ($r | test("^MERGE([^A-Za-z0-9_]|$)")) then {outcome: "MERGE", reason_code: null}
        elif ($r | startswith("PARK: ")) then
          ($r | ltrimstr("PARK: ") | capture("^(?<c>[A-Za-z0-9_-]*)").c) as $c
          | if $c == "" then {outcome: null, reason_code: null} else {outcome: "PARK", reason_code: $c} end
        else {outcome: null, reason_code: null} end;
      def gate_of($u):
        . as $p
        | [gate_shapes($u)[] | . as $g | select($p.text | startswith($g.p))
           | if $g.tail then outcome($p.text | ltrimstr($g.p)) else {outcome: "MERGE", reason_code: null} end]
        | first // empty
        | {ts: $p.ts, line: "\($p.ts) \($p.text)"} + .;
      split("\n") | map(rtrimstr("\r")) as $L
      | (reduce $L[] as $l ({sec: "", cur: [], prog: []};
          if ($l | test("^## ")) then .sec = (([$l | capture("^## (?<n>[A-Za-z]+)")?] | first | .n) // "")
          elif .sec == "Current" and ($l | startswith("- ")) then .cur += [$l]
          elif .sec == "Progress" then
            (([$l | capture("^- (?<ts>[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}Z) (?<text>.*)$")?] | first)) as $m
            | if $m == null then . else .prog += [$m] end
          else . end)) as $S
      | ([$S.cur[] | select(has_url($u))
          | [ltrimstr("- ") | split(" | ")[] | ([capture("^(?<k>[a-z_]+): (?<v>.*)$")?] | first) | select(. != null) | {key: .k, value: .v}]
          | from_entries | select(.pr == $u) | .item | strings | strip_dot]) as $cur_items
      | (reduce $S.prog[] as $p ({item: null, tied: [], sess: [], gates: []};
          (if ($p.text | test("^picked [^ ]")) then .item = ($p.text | capture("^picked (?<i>[^ ]+)").i | strip_dot) else . end)
          | (if ($p.text | has_url($u)) then .tied += [.item] else . end)
          | (([$p.text | capture("^session_id (?<s>[A-Za-z0-9_-]+) \\((?<i>[^)]*)\\)")?] | first)) as $m
          | (if $m == null then . else .sess += [{sid: $m.s, item: ($m.i | strip_dot)}] end)
          | ([$p | gate_of($u)] | first) as $g
          | (if $g == null then . else .gates += [$g + {run_file: $file}] end))) as $P
      | (($cur_items + [$P.tied[] | strings]) | unique) as $items
      | {file: $file,
         tied: (([$S.cur[] | select(has_url($u))] | length) > 0 or ($P.tied | length) > 0),
         items: $items,
         sessions: [$P.sess[] | select(.item as $i | $items | index([$i])) | .sid],
         gates: $P.gates}
    ' "$f" >> "$RUNS" 2>/dev/null || true
  done
fi

JOIN="$("$JQ" -n -c --slurpfile ev "$EVENTS" --slurpfile runs "$RUNS" '
  def uniq: reduce .[] as $x ([]; if index([$x]) then . else . + [$x] end);
  ($ev | map(select(.event == "session_end")) | sort_by(.ts) | reverse) as $se
  | ($ev | map(select(.event == "pr_created"))) as $pc
  | {loomwright: (($se | length) > 0 or ($pc | length) > 0 or ([$runs[] | select(.tied)] | length) > 0),
     session_end: ($se | first),
     sessions: ([($se[].sid), ($pc[].sid), ($runs[].sessions[])] | map(select(type == "string" and . != "")) | uniq),
     gates: [$runs[].gates[]]}
' 2>/dev/null)" || JOIN=""
if [ -z "$JOIN" ]; then
  note "join_failed — the session logs and run files under $SUP could not be joined; nothing built or posted"
  exit 0
fi
if [ "$(printf '%s' "$JOIN" | "$JQ" -r '.loomwright')" != true ]; then
  note "not_loomwright_pr — no session_end, pr_created event or /automate run file under $SUP names $URL; nothing built or posted"
  exit 0
fi

# ---- the PR's live head and base (the only gh read build makes) ------------------------------
if ! command -v "$GH" >/dev/null 2>&1; then
  note "gh_unavailable — '$GH' is not on PATH; nothing built or posted"
  exit 0
fi
PRV="$("$GH" pr view "$URL" --json headRefOid,headRefName,baseRefName 2>"$TMP/gh.err" </dev/null)" || PRV=""
HEAD_SHA="$(printf '%s' "$PRV" | "$JQ" -r '.headRefOid | strings' 2>/dev/null)"
BASE_REF="$(printf '%s' "$PRV" | "$JQ" -r '.baseRefName | strings' 2>/dev/null)"
HEAD_REF="$(printf '%s' "$PRV" | "$JQ" -r '.headRefName | strings' 2>/dev/null)"
if ! [[ "$HEAD_SHA" =~ ^[0-9a-f]{7,64}$ ]] || ! [[ "$BASE_REF" =~ ^[A-Za-z0-9._/][A-Za-z0-9._/-]*$ ]]; then
  note "gh_pr_view_failed — gh pr view $URL gave no usable head/base$(gh_why); nothing built or posted"
  exit 0
fi

# ---- signals: each read by its owner ---------------------------------------------------------
RISK="$(bash "$HERE/classify-risk.sh" "origin/$BASE_REF" "$HEAD_SHA" --root "$ROOT" 2>/dev/null </dev/null)"
printf '%s' "$RISK" | "$JQ" -e 'type == "object" and has("high_risk")' >/dev/null 2>&1 || RISK='null'
DRAIN="$(cd "$ROOT" && bash "$HERE/drain-rounds.sh" read "$URL" 2>/dev/null </dev/null)" || DRAIN=""
LEDGER="$TMP/ledger.jsonl"; : > "$LEDGER"
while IFS= read -r sid; do
  [ -n "$sid" ] || continue
  line="$(bash "$HERE/read-token-ledger.sh" --session "$sid" --root "$ROOT" 2>/dev/null </dev/null | head -n 1)"
  "$JQ" -n -c --arg sid "$sid" --arg raw "$line" '{sid: $sid, raw: $raw}' >> "$LEDGER" 2>/dev/null
done <<EOF_SIDS
$(printf '%s' "$JOIN" | "$JQ" -r '.sessions[]' 2>/dev/null)
EOF_SIDS
NOW="$(date -u +%Y-%m-%dT%H:%M:%SZ 2>/dev/null)"

# ---- the machine block (jq --arg / --argjson only) -------------------------------------------
BLOCK="$("$JQ" -n \
  --arg u "$URL" --arg head "$HEAD_SHA" --arg base "$BASE_REF" --arg headref "$HEAD_REF" --arg now "$NOW" \
  --arg verify "$VERIFY_STATUS" --arg cond "$CONDITIONS_REF" --arg rows "$ROW_ORDER" --arg drain "$DRAIN" \
  --argjson join "$JOIN" --argjson risk "$RISK" --slurpfile ledger "$LEDGER" '
  def nonneg_int: type == "number" and . >= 0 and . == floor;
  $join.session_end as $se
  | ($join.gates | sort_by(.ts) | last) as $g
  | {merge_gate:
      (if $g == null then
         {status: "not_evaluated", line: null, outcome: null, reason_code: null, head_mark: null, run_file: null, conditions: $cond}
       elif $g.outcome == null then
         {status: "unavailable (unrecognised gate outcome)", line: $g.line, outcome: null, reason_code: null, head_mark: null, run_file: $g.run_file, conditions: $cond}
       else
         {status: "available", line: $g.line, outcome: $g.outcome, reason_code: $g.reason_code, head_mark: "head unpinned", run_file: $g.run_file, conditions: $cond}
       end),
     risk_class:
      (if $risk == null then
         {status: "unavailable (classifier output unreadable)", high_risk: null, reasons: [], base_ref: "origin/\($base)", head_ref: $head, source: "classify-risk.sh"}
       else
         {status: (if ($risk.high_risk | type) == "boolean" then "available" else "unclassifiable" end),
          high_risk: (if ($risk.high_risk | type) == "boolean" then $risk.high_risk else null end),
          reasons: [($risk.reasons // [])[]? | tostring],
          base_ref: "origin/\($base)", head_ref: $head, source: "classify-risk.sh"}
       end),
     rubric:
      (if $se == null then {status: "unavailable (no session_end)", score: null, session_id: null}
       elif $se.rubric_score == null then {status: "no rubric", score: null, session_id: $se.sid}
       elif ($se.rubric_score | type) == "string" and ($se.rubric_score | test("^[0-9]+/[1-9][0-9]*$"))
            and (($se.rubric_score | split("/") | map(tonumber)) as $nm | $nm[0] <= $nm[1]) then
         {status: "available", score: $se.rubric_score, session_id: $se.sid}
       else {status: "unavailable (malformed rubric_score)", score: null, session_id: $se.sid} end),
     verify: {status: $verify},
     review_rounds:
      ((if $se == null then {status: "unavailable (no session_end)", value: null, session_id: null}
        elif ($se.heal_iterations | nonneg_int) then {status: "available", value: $se.heal_iterations, session_id: $se.sid}
        else {status: "unavailable (no heal_iterations)", value: null, session_id: $se.sid} end) as $h
       | (($drain | fromjson?) // null) as $d
       | (if ($d | type) == "object" and ($d | length) == 0 then {status: "not_run", value: null}
          elif ($d | type) == "object" and ($d.rounds | nonneg_int) then {status: "available", value: $d.rounds}
          else {status: "unavailable (unreadable drain ledger)", value: null} end) as $r
       | {status: (if $h.status == "available" or $r.status == "available" then "available" else "unavailable (no review-round source)" end),
          phase45_iterations: $h, drain_rounds: $r}),
     tokens:
      (($ledger | map(. + {f: ([.raw | scan("([A-Z_]+)=([0-9]+)") | {key: .[0], value: (.[1] | tonumber)}] | from_entries)})) as $L
       | ($L | map(select((.f | has("TOTAL")) and (.f.LEDGER_UNREADABLE // 0) != 1))) as $ok
       | ($L | map(select(((.f | has("TOTAL")) and (.f.LEDGER_UNREADABLE // 0) != 1) | not) | .sid)) as $bad
       | ("usage the token ledger recorded for the joined sessions only (what their subagent-stop hooks saw); it leaves out the main thread, any CI-side review and any detached drain session the join cannot see; proxy lines count no usage" + (if ($bad | length) > 0 then "; \($bad | length) of \($L | length) joined session(s) had no readable ledger" else "" end)) as $cov
       | ($ok | map(.f.EVENTS) | add // 0) as $ev
       | ($ok | map(.f.TOTAL) | add // 0) as $tot
       | if ($L | length) == 0 then
           {status: "unavailable (no joined session)", total: null, input: null, output: null, cache_read: null, cache_create: null, events: null, sessions: [], unreadable_sessions: [], coverage: $cov}
         elif ($ok | length) == 0 then
           {status: "unavailable (ledger unreadable)", total: null, input: null, output: null, cache_read: null, cache_create: null, events: null, sessions: [], unreadable_sessions: $bad, coverage: $cov}
         elif $ev == 0 or $tot == 0 then
           {status: "not recorded", total: null, input: null, output: null, cache_read: null, cache_create: null, events: $ev, sessions: ($ok | map(.sid)), unreadable_sessions: $bad, coverage: $cov}
         else
           {status: "available", total: $tot,
            input: ($ok | map(.f.INPUT // 0) | add), output: ($ok | map(.f.OUTPUT // 0) | add),
            cache_read: ($ok | map(.f.CACHE_READ // 0) | add), cache_create: ($ok | map(.f.CACHE_CREATE // 0) | add),
            events: $ev, sessions: ($ok | map(.sid)), unreadable_sessions: $bad, coverage: $cov}
         end)} as $S
  | {schema_version: 1, pr_url: $u, head_sha: $head, head_ref: $headref, built_at: $now,
     joined_sessions: $join.sessions,
     signals: (reduce ($rows | split(" ")[]) as $k ({}; . + {($k): $S[$k]}))}
' 2>/dev/null)" || BLOCK=""
if [ -z "$BLOCK" ] || ! printf '%s' "$BLOCK" | "$JQ" -e '.schema_version == 1' >/dev/null 2>&1; then
  note "render_failed — the PR_SCORECARD block could not be built; nothing built or posted"
  exit 0
fi

# ---- the card: every visible token is rendered from the machine block -----------------------
CARD="$(printf '%s' "$BLOCK" | "$JQ" -r \
  --arg marker "$MARKER" --arg label "$HEADER_LABEL" --arg slots "$HEADER_SLOT_ORDER" --arg rows "$ROW_ORDER" '
  # Markdown/HTML-inert text: no tag, comment-close, link, image, code span, table cell break,
  # mention, emphasis, strikethrough or line break can be formed from a recorded value.
  # An entity alone does not stop an autolink: the renderer decodes it back into text before its
  # autolink, reference and mention passes run. So a zero-width space (&#8203;) is put inside each
  # trigger — after `#` before a digit (an issue reference), between `www` and `.` (a bare domain),
  # between `:` and `//` (a scheme URL), after `GH-` before a digit (an issue reference) and after
  # `@` (a mention or an email). The `#` break runs before any entity is written, so it never
  # splits an entity this filter wrote. An underscore run with an alphanumeric on both sides
  # (not_run) can neither open nor close emphasis and is kept; any other run (_x_, __x__, x_.)
  # becomes &#95; entities. A backslash becomes &#92; (written after the `#` break, which the entity
  # would otherwise trip), so it can never escape the next character and undo another step
  # (GH\-12, \_x\_).
  def md: tostring | gsub("[\r\n\t]+"; " ") | gsub("&"; "&amp;")
    | gsub("#(?<d>[0-9])"; "#&#8203;\(.d)") | gsub("(?<g>[Gg][Hh])-(?<d>[0-9])"; "\(.g)-&#8203;\(.d)") | gsub("\\\\"; "&#92;")
    | gsub("(?<w>[Ww]{3})\\."; "\(.w)&#8203;.") | gsub("://"; ":&#8203;//")
    | gsub("(?<![A-Za-z0-9_])(?<u>_+)"; .u | gsub("_"; "&#95;")) | gsub("(?<u>_+)(?![A-Za-z0-9_])"; .u | gsub("_"; "&#95;"))
    | gsub("<"; "&lt;") | gsub(">"; "&gt;")
    | gsub("\\["; "&#91;") | gsub("\\]"; "&#93;") | gsub("`"; "&#96;") | gsub("\\|"; "&#124;") | gsub("@"; "&#64;&#8203;")
    | gsub("\\*"; "&#42;") | gsub("~"; "&#126;");
  def part($p): if $p.status == "available" then ($p.value | tostring) else $p.status end;
  . as $B
  | def slot($k): $B.signals[$k] as $s
      | if $k == "merge_gate" then "gate " + (if $s.status == "available" then (if $s.outcome == "MERGE" then "MERGE" else "PARK: \($s.reason_code)" end) + " (\($s.head_mark))" else $s.status end)
        elif $k == "risk_class" then "risk " + (if $s.status == "available" then (if $s.high_risk == true then "high" else "not high" end) else $s.status end)
        elif $k == "rubric" then "rubric " + (if $s.status == "available" then $s.score else $s.status end)
        elif $k == "verify" then "/verify " + $s.status
        elif $k == "review_rounds" then "rounds phase 4.5 " + part($s.phase45_iterations) + ", drain " + part($s.drain_rounds)
        else error("unknown header slot \($k)") end;
    def row_label($k): ({merge_gate: "Merge gate", risk_class: "Risk class", rubric: "Rubric", verify: "/verify", review_rounds: "Review rounds", tokens: "Tokens"})[$k] // error("unknown row \($k)");
    def value($k): $B.signals[$k] as $s
      | if $k == "merge_gate" then
          (if $s.status == "not_evaluated" then "no recorded gate outcome line names this PR"
           else $s.line + (if $s.head_mark then " · \($s.head_mark)" else "" end) + " (run file \($s.run_file))" end)
          + " · the gate conditions: \($s.conditions)"
        elif $k == "risk_class" then
          "classify-risk.sh \($s.base_ref) \($s.head_ref[0:12]): high_risk \($s.high_risk | tojson); reasons: " + (if ($s.reasons | length) == 0 then "none" else ($s.reasons | join("; ")) end)
        elif $k == "rubric" then
          (if $s.status == "available" then "\($s.score) (session \($s.session_id))"
           elif $s.status == "no rubric" then "the joined session_end records rubric_score null (session \($s.session_id))"
           else "no recorded rubric score for this PR" end)
        elif $k == "verify" then "no verify run is attributable to a PR head; see the PR_SCORECARD schema doc"
        elif $k == "review_rounds" then
          "Phase 4.5 iterations: \(part($s.phase45_iterations)) · drain rounds: \(part($s.drain_rounds))"
        elif $k == "tokens" then
          (if $s.status == "available" then
             "TOTAL \($s.total) (input \($s.input), output \($s.output), cache read \($s.cache_read), cache create \($s.cache_create)) over \($s.sessions | length) joined session(s)"
           else "no token figure" end) + " · coverage: \($s.coverage)"
        else error("unknown row \($k)") end;
    $marker,
    ([$label, "head \($B.head_sha[0:7])"] + [$slots | split(" ")[] | slot(.)] | join(" · ") | md),
    "",
    "| Signal | Status | Value |",
    "|---|---|---|",
    ($rows | split(" ")[] | "| \(row_label(.)) | \($B.signals[.].status | md) | \(value(.) | md) |"),
    "",
    "<details><summary>PR_SCORECARD machine block (schema_version 1)</summary>",
    "",
    "```json",
    # JSON \u escapes (the parsed values are unchanged): these characters occur only inside JSON
    # strings, so the raw block text never holds a tag, comment-close, link, image or code span.
    ($B | tojson | gsub("<"; "\\u003c") | gsub(">"; "\\u003e") | gsub("`"; "\\u0060") | gsub("!"; "\\u0021")
      | gsub("\\]\\("; "]\\u0028") | gsub("@"; "\\u0040")),
    "```",
    "",
    "</details>"
' 2>/dev/null)" || CARD=""
if [ -z "$CARD" ] || [ "$(printf '%s\n' "$CARD" | head -n 1)" != "$MARKER" ]; then
  note "render_failed — the PR scorecard card could not be rendered; nothing built or posted"
  exit 0
fi

if [ "$CMD" = build ]; then
  printf '%s\n' "$CARD"
  exit 0
fi

# ---- post: upsert one own comment --------------------------------------------------------------
LOGIN="$("$GH" api user --jq '.login' 2>/dev/null </dev/null | head -n 1 | tr -d '\r')" || LOGIN=""
if ! [[ "$LOGIN" =~ ^[A-Za-z0-9][A-Za-z0-9-]*(\[bot\])?$ ]]; then
  note "gh_identity_unreadable — gh api user gave no login, so no comment can be proven own; nothing posted"
  exit 0
fi
if ! "$GH" api --paginate "repos/$OWNER/$REPO/issues/$PRNUM/comments" > "$TMP/comments.json" 2>"$TMP/gh.err" </dev/null; then
  note "gh_comments_unreadable — gh api repos/$OWNER/$REPO/issues/$PRNUM/comments failed$(gh_why); nothing posted"
  exit 0
fi
OWN="$("$JQ" -s -c --arg m "$MARKER" --arg login "$LOGIN" '
  if length > 0 and all(.[]; type == "array") then
    [.[][] | objects
     | select(((.body | strings) // "" | split("\n") | first // "" | rtrimstr("\r")) == $m)
     | select((((.user.login)? | strings) // "" | ascii_downcase) == ($login | ascii_downcase))
     | select((.id | type) == "number")
     | {id, created_at: ((.created_at | strings) // "")}]
    | sort_by(.created_at, .id) | map(.id)
  else error("not a comment list") end
' "$TMP/comments.json" 2>/dev/null)" || OWN=""
if [ -z "$OWN" ]; then
  note "gh_comments_unreadable — the PR comment list did not parse; nothing posted"
  exit 0
fi
TARGET="$(printf '%s' "$OWN" | "$JQ" -r 'first // empty')"
NOWN="$(printf '%s' "$OWN" | "$JQ" -r 'length')"
if ! "$JQ" -n -c --arg b "$CARD" '{body: $b}' > "$TMP/payload.json" 2>/dev/null; then
  note "render_failed — the comment payload could not be built; nothing posted"
  exit 0
fi
if [ -n "$TARGET" ]; then
  if [ "${NOWN:-1}" -gt 1 ]; then
    note "duplicate_card — own PR scorecard comments $(printf '%s' "$OWN" | "$JQ" -r '.[1:] | map(tostring) | join(", ")') also carry the marker; editing the oldest ($TARGET), deleting none"
  fi
  if "$GH" api -X PATCH "repos/$OWNER/$REPO/issues/comments/$TARGET" --input "$TMP/payload.json" >/dev/null 2>"$TMP/gh.err" </dev/null; then
    echo "pr-scorecard: edited comment $TARGET on $URL"
  else
    note "gh_write_failed — editing comment $TARGET failed$(gh_why)"
  fi
else
  if "$GH" api -X POST "repos/$OWNER/$REPO/issues/$PRNUM/comments" --input "$TMP/payload.json" >/dev/null 2>"$TMP/gh.err" </dev/null; then
    echo "pr-scorecard: created a comment on $URL"
  else
    note "gh_write_failed — creating the comment failed$(gh_why)"
  fi
fi
exit 0
