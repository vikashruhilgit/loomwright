# ==================================================================================================
# ---- a lane that stopped with no PR: the Defer / Drop question (AUT-NOPR) -------------------------
# A lane parked `pause_reason: no_pr_stop` (its plan stopped on purpose: Refine offline, an abort, Launch Pad's own
# blockers, a gate with nobody to ask) is never resumed. Someone chooses: `lane-scope-decide defer` (the item stays
# queued and is planned again) or `drop` (checked off # skipped:). That choice lived only in the coordinator's closing
# text, so whether a host saw a question hung on the model's wording (run automate-2026-12-17-202218, L27, 2026-12-24:
# parked 02:00Z; the 09:09Z pass named it under "there are no questions waiting on you" and nothing happened; the 09:29Z
# pass worded it as a question and was answered at once). It is now a structured question built here, by a script:
#   _lanes_stop_inbox_rows  one `lane-status --inbox` row per stopped lane, tool_use_id `no_pr_stop`, beside scope_hold's
#   _lanes_stop_answer      `lane-answer <lane_dir> no_pr_stop`: Defer ⇒ lane-scope-decide defer · Drop ⇒ drop
#   _lanes_stop_held        the stopped lanes; also read by guard-lane-wait-armed.sh, which holds the coordinator's turn
#                           end once per stop until the question is raised
# Nothing is ever decided without an answer: unanswered, the lane stays parked and its one row stays listed, and no
# other lane waits for it. The row leaves with the lane (both answers remove it), so a decided stop is not asked again.
# lane-scope-decide keeps every refusal it had (a live process, a dirty tree, a commit not on origin).

# _lanes_stop_held <table> — READ-ONLY, network-free: one `lane<TAB>path<TAB>stopped_at` row per lane whose run file
# parks no_pr_stop and that nothing else already speaks for (_lanes_quick_state `other`: no live process, no
# unanswered question, not removed or abandoned). stopped_at = its last `parked no_pr_stop —` line, else `unknown`.
_lanes_stop_held() {
  local tab lane path run pid st ts rf at ad="${1%.lanes}"
  tab="$(printf '\t')"
  awk -F'\t' '$1 ~ /^L[0-9][0-9]?$/ { if (!($1 in R)) O[++n] = $1; R[$1] = $0 } END { for (i = 1; i <= n; i++) print R[O[i]] }' "$1" 2>/dev/null \
    | while IFS="$tab" read -r lane path _ run pid st _ ts _; do
        rf="$path/.supervisor/automate/$run.md"
        grep -qE '^- pause_reason: *no_pr_stop[[:space:]]*$' "$rf" 2>/dev/null || continue
        [ "$(_lanes_quick_state "$path" "$pid" "$st" "$ts" "$ad.$lane.answer-pending.json" 2>/dev/null)" = other ] || continue
        at="$(awk '/^## / { sec = $0; next } sec == "## Progress" && / parked no_pr_stop — / { t = $2 } END { if (t ~ /^[0-9][0-9][0-9][0-9]-/) print t }' "$rf" 2>/dev/null)"
        printf '%s\t%s\t%s\n' "$lane" "$path" "${at:-unknown}"
      done
}

# _lanes_stop_why <runfile> — the stop's own words: the text after ` no PR: ` on the run's last `ran /autonomous` line
# when it names the parked cause (`<cause> (<what the phase reported>)`), else the cause token alone. Written by a phase,
# so it is data: control characters dropped, at most 600 characters.
_lanes_stop_why() {
  local c w
  c="$(_lanes_no_pr_stop_cause "$1")"
  w="$(awk '/^## / { sec = $0; next } sec == "## Progress" && / ran \/autonomous — no PR: / { x = $0; sub(/^.* ran \/autonomous [^ ]+ no PR: /, "", x); l = x } END { print l }' "$1" 2>/dev/null)"
  case "$w" in "$c"|"$c "*) ;; *) w="$c" ;; esac
  jq -n -r --arg w "$w" '$w | explode | map(select(. >= 32 and . != 127 and (. < 128 or . > 159))) | implode
    | sub("[. ]+$"; "") | if length > 600 then .[0:600] + "…" else . end' 2>/dev/null || printf '%s' "$c"
}

# _lanes_stop_question <lane> <item> <runfile> — the ONE builder of the question (the inbox row and lane-answer's label
# check both read it): {header, question, options}. Defer says what it does with the item, since an unchanged item is
# planned again as it is: whoever answers may want the requirement changed first.
_lanes_stop_question() {
  local item="$2"
  case "$item" in ''|-) item="no item" ;; esac
  jq -n -c --arg l "$1" --arg i "$item" --arg w "$(_lanes_stop_why "$3")" '{header: "AUT-NOPR",
    question: ($l + " (" + $i + ") stopped with no PR: " + $w + ". It cannot be resumed. Defer puts the item back in the queue, where it is planned again as it is, possibly at once: change its requirement first if the same stop would repeat. Drop checks the item off as skipped. Defer it or drop it?"),
    options: [{label: "Defer"}, {label: "Drop"}]}'
}

# _lanes_stop_inbox_rows <table> — the stopped lanes as `lane-status --inbox` rows ({at, lane, id, qs}, id `no_pr_stop`)
_lanes_stop_inbox_rows() {
  local tab lane path at q
  tab="$(printf '\t')"
  _lanes_stop_held "$1" | while IFS="$tab" read -r lane path at; do
    q="$(_lanes_stop_question "$lane" "$(_lt_get "$1" "$lane" 3 2>/dev/null)" "$path/.supervisor/automate/$(_lt_get "$1" "$lane" 4 2>/dev/null).md")"
    [ -n "$q" ] || continue
    jq -n -c --arg at "$at" --arg l "$lane" --argjson q "$q" '{at: $at, lane: $l, id: "no_pr_stop", qs: [$q]}'
  done
}

# lane-answer <lane_dir> no_pr_stop --owner-command '<cmd>' [--via <client>] [--answered-by <who>] [--answer <label> | --answers-file <path>]
#   (no flag: stdin {"answers": {"0": "<label>"}})
# _lanes_stop_answer <owner_cmd> <via> [<answered_by>] — accepts only the question's own labels and applies
# `lane-scope-decide defer | drop`, whose lines and exit code are returned. Once applied, ONE parent ## Progress line
# says who chose: `no-PR stop: <lane> answered AUT-NOPR: <label> (via <client>)`, `owner answered` only when the caller
# said --answered-by owner, `(by <who>, via <client>)` when it named another; nobody named ⇒ nobody claimed. A refused
# decision records no answer, and the question stays. Refused, exit 1, nothing written: a lane not stopped (or already
# decided), a label it does not offer, a bad --answered-by. No owner command ⇒ `BLOCKED`, exit 3.
_lanes_stop_answer() {
  local owner="$1" via="$2" by="${3:-}" in="$LN_ANSWER_IN" who="answered" paren qf out lab dec rc lane="$LN_LANE" prf
  prf="$LN_PRIMARY/.supervisor/automate/$LN_PARENT.md"
  case "$via" in ''|*[!A-Za-z0-9_.-]*) via=cli ;; esac
  paren="via $via"
  if [ -n "$by" ]; then
    case "${by// /}" in *[!A-Za-z0-9_.,-]*) who="" ;; *) case "$by" in owner) who="owner answered" ;; [A-Za-z0-9]*) paren="by $by, via $via" ;; *) who="" ;; esac ;; esac
    { [ -n "$who" ] && [ "${#by}" -le 48 ]; } || die "lane-answer: refused — --answered-by '$by': use owner, or 1-48 of letters, digits, space and _.,- starting with a letter or digit"
  fi
  jq -e 'type == "object"' >/dev/null 2>&1 <<<"$in" || die "lane-answer: refused — answers are not a JSON object"
  grep -qxF -- "$lane" <<<"$(_lanes_stop_held "$LN_TABLE" | cut -f1)" || die "lane-answer: refused — $lane is not a lane stopped with no PR (no no_pr_stop question)"
  qf="$(mktemp "${TMPDIR:-/tmp}/lane-stop-q.XXXXXX" 2>/dev/null)" || die "lane-answer: refused — no temp file"
  _lanes_stop_question "$lane" "$(_lt_get "$LN_TABLE" "$lane" 3)" "$LN_DIR/.supervisor/automate/$LN_RUN.md" | jq -c '{questions: [.]}' > "$qf"
  out="$(_lanes_validate_answers "$qf" "$in")" || { rm -f "$qf"; die "lane-answer: refused — $(sed -E 's/^jq: error \(at [^)]*\): //' <<<"$out")"; }
  rm -f "$qf"
  lab="$(jq -r 'to_entries[0].value // empty' <<<"$out" 2>/dev/null)"
  case "$lab" in Defer) dec=defer ;; Drop) dec=drop ;; *) die "lane-answer: refused — \"$lab\" maps to no decision" ;; esac
  [ -n "$owner" ] || { echo "lane-answer: BLOCKED — $lane — no owner-invoked command — need the owner"; return 3; }
  [ -z "$(jq -r '.note // empty' <<<"$in" 2>/dev/null)" ] || echo "lane-answer: note not delivered — a stopped lane has no session to carry it (change the item's requirement instead)"
  echo "lane-answer: $lane AUT-NOPR — $lab ⇒ lane-scope-decide $dec"
  lanes_scope_decide "$LN_DIR" "$dec" --owner-command "$owner"; rc=$?
  [ "$rc" = 0 ] || return "$rc"
  bash "$HELPERS" progress-append "$prf" "$(now_utc) no-PR stop: $lane $who AUT-NOPR: $lab ($paren)" >/dev/null 2>&1 </dev/null \
    || echo "lane-answer: WARNING — the parent ## Progress line could not be appended" >&2
  [ "$dec" != drop ] || echo "lane-answer: next — push the dropped item's trail: automate-helpers.sh trail-pr $prf --reason skipped"
}
