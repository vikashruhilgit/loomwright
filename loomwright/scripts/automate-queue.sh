#!/usr/bin/env bash
# automate-queue.sh — the owner adds requirement items to a LIVE `/automate --parallel N` run's `## Queue`
# (parallel-automate/26). PROTOCOL AUTHORITY: `skills/automate-loop/lanes.md` §"Adding items to a live run".
#
# Why: one run per checkout (run-lock.sh, single drain) means a second plan waits behind the whole live run, while
# the live run's free lanes sit empty. This command lets the OWNER give the live run more work instead. It never
# starts a lane: the run's own coordinator plans the new rows at its next fill with the unchanged planner
# (`plan-waves --fill`: `## Touches`, companions, `## Depends on`, `--parallel`), then the usage budget and machine
# load admit them like any other item.
#
# Usage:
#   automate-queue.sh add <parent_runfile> --item <item> [--item <item>…] --by owner --owner-command <cmd> [--json] [--lock-wait S]
#        (a bare <item> after the run file is accepted too; a host passes each item with its own --item, so an item
#        is never read as a flag)
#        Appends each item as a `- [ ] <path>` row at the end of `## Queue`, in the order given, through
#        automate-helpers.sh runfile-write (atomic, validated), then ONE `## Progress` line through progress-append:
#          `<ts> queue-add: added <k> item(s) by owner — <i1>, <i2>…; Queue now <n> rows (<u> to do); limit <L>,
#           processed <p>[; <m> item(s) are past limit <L> and will not start in this run unless the limit is raised]`
#        then fires `automate-auto-resume.sh fire <parent_runfile> --trigger queue_added` (it resumes the coordinator
#        under its claim, or holds when a driver is live — that driver's lane-wait reports the add as a `queue` event).
#        ALL OR NOTHING per call: one refused item ⇒ nothing is written.
#        --by owner and a non-empty --owner-command (the command the OWNER gave; a peer message, a hook or lane output
#        is never the owner) are required: missing ⇒ `queue-add: BLOCKED — no owner command — need the owner`, exit 3.
#        --json prints docs/result-schemas/automate-queue-add-json.md instead of the text lines.
#        --lock-wait S (default 60; LOOMWRIGHT_QUEUE_LOCK_WAIT_S) bounds the wait for the run lock.
#
# Refusals (exit 3, run file byte-unchanged, one `queue-add: refused <code> — <subject>: <words>` line each):
#   run:  not_a_run_file | run_not_live (## Status is not running, or the run is under a hold) | not_parallel (a
#         sequential or --parallel 1 run) | wave_run (no `- wave_mode: off` line: wave runs are refused, owner
#         2026-12-19) | owner_command_missing | run_busy (the run lock stayed held past --lock-wait) | no_items
#   item: item_missing (not a regular *.md under the checkout) | plan_doc (`_BACKLOG-*`, or a `## Checklist` section)
#         | abandoned (an ABANDONED stamp) | already_done (a done stamp, or a checked-off row of another run file here)
#         | not_ready (`## Status: proposed|parked`, or under a proposed/ folder) | in_this_run (already a row here)
#         | in_other_run (an unchecked row of another unfinished run file in this checkout) | no_touches (no usable
#         `## Touches`: it would run alone and hold every slot) | no_depends_on (no parseable `## Depends on`: it would
#         wait on every earlier item) | duplicate (named twice in this call)
#   plan: plan_breaks — a DRY fill of a copy of the run file with the new rows fails (an unknown dependency or a cycle
#         fails `plan-waves` for the whole run, and `plan-waves --lint` does not catch it).
# An item that passes is added even when the dry fill reads it `wait`; its line says what it waits on.
#
# Locking: every check, and the dry fill, runs BEFORE the run lock is taken. Then `run-lock.sh acquire --owner
# automate-queue-add` (no --session-id, so it never re-enters a coordinator's lock; never --force-unlock), retried
# every 2 s up to --lock-wait while a driver holds it. Under the lock the run file is re-read: when its `## Status`,
# `## Run Config` or `## Queue` changed since the checks, the checks run once more on the new copy. The write and the
# Progress line follow, and the lock is released at once (an EXIT trap too), so a coordinator that starts meanwhile
# meets a lock held for well under a second.
#
# Honest limits: `already_done` reads stamps and run files in this checkout, not GitHub — an item whose PR merged with
# no stamp yet is caught later by the pick-time skip (backlog-for-clients/2026-12-18-182433). `processed` is the
# count of checked-off (`- [x]`) rows.
#
# Exit: 0 added; 2 usage; 3 refused or BLOCKED.
# Seams (tests): LOOMWRIGHT_QUEUE_RUN_LOCK, LOOMWRIGHT_QUEUE_AUTO_RESUME, LOOMWRIGHT_QUEUE_STATUS_JSON (a file holding
#   lane-status --json), LOOMWRIGHT_QUEUE_LOCK_WAIT_S, LOOMWRIGHT_QUEUE_NOW (the Progress timestamp).
# bash 3.2 / BSD-userland safe; needs jq.

set -uo pipefail
export LC_ALL=C
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" 2>/dev/null && pwd -P)"
JQ="${LOOMWRIGHT_JQ_BIN:-jq}"
HELPERS="$HERE/automate-helpers.sh"
LANES="$HERE/automate-lanes.sh"
RUN_LOCK="${LOOMWRIGHT_QUEUE_RUN_LOCK:-$HERE/run-lock.sh}"
AUTO_RESUME="${LOOMWRIGHT_QUEUE_AUTO_RESUME:-$HERE/automate-auto-resume.sh}"
HOLD="$HERE/automate-hold.sh"
# shellcheck source=automate-helpers.d/status-stamp.sh
. "$HERE/automate-helpers.d/status-stamp.sh"
TAB="$(printf '\t')"

_q_usage() {
  echo "usage: automate-queue.sh add <parent_runfile> --item <item> [--item <item>…] --by owner --owner-command <cmd> [--json] [--lock-wait S]" >&2
  exit 2
}

# _q_section <file> <heading> — the lines of `## <heading>` (exact heading, up to the next `## `)
_q_section() {
  awk -v h="## $2" '/^## / { s = ($0 == h || index($0, h " ") == 1 || index($0, h ":") == 1); next } s' "$1" 2>/dev/null
}
_q_status() { awk '/^## Status:/ { v = $0; sub(/^## Status:[[:space:]]*/, "", v); sub(/[[:space:]].*$/, "", v); print v; exit }' "$1" 2>/dev/null; }
_q_rc() { # <file> <key> — the first `- <key>: v` value in ## Run Config (up to a space or `|`)
  _q_section "$1" "Run Config" | awk -v k="$2" '
    { n = split($0, f, /\|/); for (i = 1; i <= n; i++) { x = f[i]; sub(/^[-[:space:]]+/, "", x)
        if (index(x, k ":") == 1) { v = substr(x, length(k) + 2); sub(/^[[:space:]]+/, "", v); sub(/[[:space:]|].*$/, "", v); print v; exit } } }'
}
# _q_rows <file> — one `<mark>\t<path>` per Queue row: mark x (checked, no skip/abandon comment), s (skipped or
# abandoned), or space (to do); the path without its trailing `# …` comment
_q_rows() {
  _q_section "$1" Queue | awk -v OFS='\t' '
    /^- \[[ xX]\] / { m = substr($0, 4, 1); p = substr($0, 7); c = ""
      if (match(p, /[[:space:]]+#/)) { c = substr(p, RSTART); p = substr(p, 1, RSTART - 1) }
      sub(/[[:space:]]+$/, "", p)
      if (m != " ") m = (c ~ /# *(skipped|abandoned)/) ? "s" : "x"
      print m, p }'
}
_q_digest() { { _q_status "$1"; _q_section "$1" "Run Config"; _q_section "$1" Queue; } | cksum; }

# _q_abs <path> <root> — the physical absolute path of a file (relative paths are read from <root>), or nothing
_q_abs() {
  local p="$1" d
  case "$p" in /*) ;; *) p="$2/$p" ;; esac
  [ -f "$p" ] || return 1
  d="$(cd "$(dirname "$p")" 2>/dev/null && pwd -P)" || return 1
  printf '%s/%s' "$d" "$(basename "$p")"
}
_q_abandoned() { awk 'index($0, "## Status:") == 1 && index($0, "done_with_escalation — ABANDONED") { f = 1 } END { exit f ? 0 : 1 }' "$1" 2>/dev/null; }

Q_REFUSED=""    # lines `<code>\t<subject>\t<words>`
_q_refuse() { Q_REFUSED="$Q_REFUSED$1$TAB$2$TAB$3
"; }

# _q_check <runfile> <root> <items…> — fills Q_REFUSED, Q_ADD (rel paths, one per line), Q_FILL (`<item>\t<start|wait>\t<reason>`)
_q_check() {
  local rf="$1" root="$2" st par wm it abs rel seen="" lint tv dv other ost row runs tmp pout perr j running
  shift 2
  Q_REFUSED=""; Q_ADD=""; Q_FILL=""
  st="$(_q_status "$rf")"
  if [ "$st" != running ]; then _q_refuse run_not_live run "the run's status is ${st:-unreadable}, not running — it takes no more items"; return 0; fi
  if bash "$HOLD" check "$rf" >/dev/null 2>&1; then _q_refuse run_not_live run "the run is held ($(bash "$HOLD" check "$rf" 2>/dev/null)) — release it first"; return 0; fi
  par="$(_q_rc "$rf" parallel)"
  case "$par" in ''|*[!0-9]*|0|1) _q_refuse not_parallel run "only a --parallel run of 2 or more lanes takes added items (this run's parallel is ${par:-not set})"; return 0 ;; esac
  wm="$(_q_section "$rf" "Run Config" | awk '/^-[[:space:]]*wave_mode:[[:space:]]*off/ { print "off"; exit }')"
  [ "$wm" = off ] || { _q_refuse wave_run run "a wave run takes no added items (only a per-PR run, wave_mode: off, does)"; return 0; }
  _q_rows "$rf" > "$Q_TMP/rows.this"
  for it in "$@"; do
    abs="$(_q_abs "$it" "$root")" || { _q_refuse item_missing "$it" "no such file under the checkout"; continue; }
    case "$abs" in "$root"/*.md) ;; *) _q_refuse item_missing "$it" "not a requirement .md file under the checkout"; continue ;; esac
    rel="${abs#"$root"/}"
    if printf '%s\n' "$seen" | grep -qxF -- "$rel"; then _q_refuse duplicate "$rel" "named twice in this call"; continue; fi
    seen="$seen$rel
"
    case "$(basename "$rel")" in _BACKLOG-*) _q_refuse plan_doc "$rel" "a plan doc is never a Queue item: add its items"; continue ;; esac
    if grep -q '^## Checklist' "$abs" 2>/dev/null; then _q_refuse plan_doc "$rel" "it has a ## Checklist, so it is a plan doc: add its items"; continue; fi
    if _q_abandoned "$abs"; then _q_refuse abandoned "$rel" "it is stamped ABANDONED"; continue; fi
    if status_is_done "$abs"; then _q_refuse already_done "$rel" "it is stamped done"; continue; fi
    if status_is_not_ready "$abs"; then _q_refuse not_ready "$rel" "it is stamped proposed or parked"; continue; fi
    case "/$rel" in */proposed/*) _q_refuse not_ready "$rel" "it is a proposal (under proposed/)"; continue ;; esac
    if awk -F'\t' -v p="$rel" '$2 == p { f = 1 } END { exit f ? 0 : 1 }' "$Q_TMP/rows.this"; then
      _q_refuse in_this_run "$rel" "it is already in this run's Queue"; continue
    fi
    runs=""; other=""
    for other in "$root"/.supervisor/automate/*.md; do
      [ -f "$other" ] && [ "$other" != "$rf" ] || continue
      bash "$HELPERS" is-run-file "$other" 2>/dev/null || continue
      row="$(_q_rows "$other" | awk -F'\t' -v p="$rel" '$2 == p { print $1; exit }')"
      [ -n "$row" ] || continue
      ost="$(_q_status "$other")"
      if [ "$row" = x ]; then runs="done $(basename "$other" .md)"; break; fi
      if [ "$row" = " " ] && [ "$ost" != done ]; then runs="open $(basename "$other" .md)"; break; fi
    done
    case "$runs" in
      done\ *) _q_refuse already_done "$rel" "run ${runs#done } already finished it"; continue ;;
      open\ *) _q_refuse in_other_run "$rel" "it is queued in the unfinished run ${runs#open } — retire it there first"; continue ;;
    esac
    lint="$(bash "$HELPERS" plan-waves "$abs" --lint --root "$root" 2>/dev/null </dev/null | head -n 1)"
    tv="${lint#*: Touches }"; tv="${tv%%; Depends on *}"; dv="${lint##*; Depends on }"
    case "$lint" in *": Touches "*"; Depends on "*) ;; *) tv="unreadable"; dv="unreadable" ;; esac
    case "$tv" in ok*) ;; *) _q_refuse no_touches "$rel" "its ## Touches reads '$tv', so it would run alone and hold every lane — add a ## Touches section (plan-waves --lint)"; continue ;; esac
    case "$dv" in ok*) ;; *) _q_refuse no_depends_on "$rel" "its ## Depends on reads '$dv', so it would wait on every earlier item — add a ## Depends on section (none, or the items it needs)"; continue ;; esac
    Q_ADD="$Q_ADD$rel
"
  done
  [ -z "$Q_REFUSED" ] || return 0
  [ -n "$Q_ADD" ] || { _q_refuse no_items run "no item was given"; return 0; }
  # the dry fill: a copy of the run file with the new rows, planned against the lanes that hold a slot
  tmp="$Q_TMP/dry.md"
  _q_append "$rf" > "$tmp" || { _q_refuse plan_breaks run "the run file could not be copied for the dry fill"; return 0; }
  if [ -n "${LOOMWRIGHT_QUEUE_STATUS_JSON:-}" ]; then j="$(cat "$LOOMWRIGHT_QUEUE_STATUS_JSON" 2>/dev/null)"
  else j="$(bash "$LANES" lane-status "$rf" --json 2>/dev/null </dev/null)"; fi
  running="$("$JQ" -r '[.lanes[]? | select(.state != "removed" and .state != "abandoned") | .item // empty] | join(",")' <<<"$j" 2>/dev/null)"
  perr="$Q_TMP/perr"
  if ! pout="$(bash "$HELPERS" plan-waves "$tmp" --max "$par" --fill --running "$running" --root "$root" 2>"$perr" </dev/null)"; then
    _q_refuse plan_breaks run "with these items the run's plan fails: $(sed '/^$/d' "$perr" | grep -v 'no companion expansion' | head -n 1 | sed "s#$root/##g")"
    return 0
  fi
  while IFS= read -r rel; do
    [ -n "$rel" ] || continue
    printf '%s\n' "$pout" | awk -F'\t' -v p="$rel" -v OFS='\t' '
      $0 == "start " p { print p, "start", "can start at the next fill"; f = 1; exit }
      index($1, "wait " p) == 1 && $1 == "wait " p { r = $2; for (i = 3; i <= NF; i++) if ($i != "-") r = r " " $i; print p, "wait", r; f = 1; exit }
      END { if (!f) print p, "wait", "not planned in this fill" }'
  done <<<"$Q_ADD" > "$Q_TMP/fill"
  Q_FILL="$(cat "$Q_TMP/fill")"
}

# _q_append <runfile> — the run file with Q_ADD's rows after the last line of ## Queue (stdout)
_q_append() {
  Q_ROWS="$(printf '%s' "$Q_ADD" | sed '/^$/d; s/^/- [ ] /')" awk '
    function flush() { if (q && !done) { printf "%s", body; print ENVIRON["Q_ROWS"]; printf "%s", gap; done = 1 } }
    /^## / { if (q) flush(); q = ($0 == "## Queue"); print; body = ""; gap = ""; next }
    q { if ($0 ~ /^[[:space:]]*$/) { gap = gap $0 "\n" } else { body = body gap $0 "\n"; gap = "" } next }
    { print }
    END { if (q) flush() }' "$1"
}

_q_now() { if [ -n "${LOOMWRIGHT_QUEUE_NOW:-}" ]; then printf '%s' "$LOOMWRIGHT_QUEUE_NOW"; else date -u +%Y-%m-%dT%H:%M:%SZ; fi; }

_q_report_refused() { # <json> <run_id>
  if [ "$1" = 1 ]; then
    printf '%s' "$Q_REFUSED" | "$JQ" -R -s --arg run "$2" '
      {schema_version: 1, run_id: $run, added: [], refused: [split("\n")[] | select(. != "") | split("\t") | {item: .[1], code: .[0], words: .[2]}],
       limit: null, woke: null}'
  else
    printf '%s' "$Q_REFUSED" | while IFS="$TAB" read -r c s w; do [ -n "$c" ] && echo "queue-add: refused $c — $s: $w"; done
  fi
}

q_add() {
  local rf="" by="" cmd="" json=0 wait="${LOOMWRIGHT_QUEUE_LOCK_WAIT_S:-60}" items=() root run d0 d1 out rc t0 n u p lim past k line woke list
  [ "$#" -gt 0 ] || _q_usage
  rf="$1"; shift
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --by) [ "$#" -ge 2 ] || _q_usage; by="$2"; shift 2 ;;
      --owner-command) [ "$#" -ge 2 ] || _q_usage; cmd="$2"; shift 2 ;;
      --item) [ "$#" -ge 2 ] || _q_usage; items+=("$2"); shift 2 ;;
      --json) json=1; shift ;;
      --lock-wait) [ "$#" -ge 2 ] || _q_usage; wait="$2"; shift 2 ;;
      --*) echo "queue-add: unknown option $1" >&2; _q_usage ;;
      *) items+=("$1"); shift ;;
    esac
  done
  case "$wait" in ''|*[!0-9]*) _q_usage ;; esac
  [ -f "$rf" ] && bash "$HELPERS" is-run-file "$rf" 2>/dev/null || { Q_REFUSED="not_a_run_file${TAB}${rf}${TAB}not an /automate run file
"; _q_report_refused "$json" ""; return 3; }
  d0="$(cd "$(dirname "$rf")" && pwd -P)"; rf="$d0/$(basename "$rf")"; run="$(basename "$rf" .md)"
  root="$(cd "$d0/../.." 2>/dev/null && pwd -P)"
  if [ "$by" != owner ] || [ -z "$(printf '%s' "$cmd" | tr -d '[:space:]')" ]; then
    if [ "$json" = 1 ]; then Q_REFUSED="owner_command_missing${TAB}run${TAB}no owner command — need the owner
"; _q_report_refused 1 "$run"; else echo "queue-add: BLOCKED — no owner command — need the owner"; fi
    return 3
  fi
  Q_TMP="$(mktemp -d)" || { echo "queue-add: mktemp failed" >&2; return 2; }
  Q_ROOT="$root"
  trap 'rm -rf "$Q_TMP"; [ "${Q_LOCKED:-0}" = 1 ] && bash "$RUN_LOCK" release --owner automate-queue-add --root "$Q_ROOT" >/dev/null 2>&1' EXIT
  _q_check "$rf" "$root" ${items[@]+"${items[@]}"}
  [ -z "$Q_REFUSED" ] || { _q_report_refused "$json" "$run"; return 3; }
  d0="$(_q_digest "$rf")"
  # the lock, for the write only
  t0="$(date +%s)"
  while :; do
    out="$(LOOMWRIGHT_HOLDER_PID=$$ bash "$RUN_LOCK" acquire --owner automate-queue-add --root "$root" 2>/dev/null </dev/null)"; rc=$?
    [ "$rc" = 0 ] && { Q_LOCKED=1; break; }
    if [ "$(( $(date +%s) - t0 ))" -ge "$wait" ]; then
      Q_REFUSED="run_busy${TAB}run${TAB}the run is busy (${out:-run lock held}) — nothing was added; try again in a moment
"; _q_report_refused "$json" "$run"; return 3
    fi
    sleep 2
  done
  d1="$(_q_digest "$rf")"
  if [ "$d1" != "$d0" ]; then
    _q_check "$rf" "$root" ${items[@]+"${items[@]}"}
    [ -z "$Q_REFUSED" ] || { _q_report_refused "$json" "$run"; return 3; }
  fi
  if ! _q_append "$rf" | bash "$HELPERS" runfile-write "$rf" >"$Q_TMP/w" 2>&1; then
    Q_REFUSED="run_busy${TAB}run${TAB}the run file write was refused: $(head -n 1 "$Q_TMP/w") — nothing was added
"; _q_report_refused "$json" "$run"; return 3
  fi
  _q_rows "$rf" > "$Q_TMP/rows.after"
  n="$(awk 'END { print NR }' "$Q_TMP/rows.after")"; u="$(awk -F'\t' '$1 == " "' "$Q_TMP/rows.after" | awk 'END { print NR }')"
  p="$(awk -F'\t' '$1 == "x"' "$Q_TMP/rows.after" | awk 'END { print NR }')"
  lim="$(_q_rc "$rf" limit)"; case "$lim" in ''|*[!0-9]*) lim="" ;; esac
  k="$(printf '%s' "$Q_ADD" | sed '/^$/d' | awk 'END { print NR }')"
  past=0
  if [ -n "$lim" ] && [ $((p + u)) -gt "$lim" ]; then past=$((p + u - lim)); [ "$past" -le "$k" ] || past="$k"; fi
  list="$(printf '%s' "$Q_ADD" | sed '/^$/d' | paste -sd ',' - | sed 's/,/, /g')"
  line="$(_q_now) queue-add: added $k item(s) by owner — $list; Queue now $n rows ($u to do); limit ${lim:-none}, processed $p"
  [ "$past" -eq 0 ] || line="$line; $past item(s) are past limit $lim and will not start in this run unless the limit is raised"
  bash "$HELPERS" progress-append "$rf" "$line" --unpath >/dev/null 2>&1
  bash "$RUN_LOCK" release --owner automate-queue-add --root "$root" >/dev/null 2>&1; Q_LOCKED=0
  woke="$(bash "$AUTO_RESUME" fire "$rf" --trigger queue_added 2>/dev/null </dev/null | tail -n 1)"
  if [ "$json" = 1 ]; then
    printf '%s\n' "$Q_FILL" | "$JQ" -R -s --arg run "$run" --arg lim "$lim" --argjson p "$p" --argjson u "$u" --argjson past "$past" --arg woke "$woke" '
      {schema_version: 1, run_id: $run,
       added: [split("\n")[] | select(. != "") | split("\t") | {item: .[0], fill: .[1], reason: .[2]}],
       refused: [],
       limit: {value: (if $lim == "" then null else ($lim | tonumber) end), processed: $p, unchecked_after: $u, past_limit: $past},
       woke: (if $woke == "" then null else $woke end)}'
  else
    echo "queue-add: added $k item(s) to $run"
    printf '%s\n' "$Q_FILL" | while IFS="$TAB" read -r it f why; do [ -n "$it" ] && echo "queue-add: $it — $f: $why"; done
    [ "$past" -eq 0 ] || echo "queue-add: $past item(s) are past limit $lim and will not start in this run unless the limit is raised"
    [ -z "$woke" ] || echo "queue-add: $woke"
  fi
  return 0
}

case "${1:-}" in
  add) shift; q_add "$@"; exit $? ;;
  -h|--help) sed -n '2,52p' "$0"; exit 0 ;;
  *) _q_usage ;;
esac
