# ==================================================================================================
# fill.sh — why a lane fill runs fewer lanes than `--parallel N` (rolling-pool plan item 3): lanes_fill
# (`lane-fill`), its run-file record and sidecar (_lanes_fill_write), the sidecar reader lane-status --json
# shows as `fill` (_lanes_fill_json) and the run-end line the parent finalize appends (_lanes_fill_summary).
# The planning half is the planner's own: `plan-waves <parent_runfile> --max N --fill --running <items>`
# (automate-helpers.d/plan-waves.sh) — one parser, one intersection rule, one companion expansion — so a
# reason printed here can never disagree with what the planner did.
# In a per-PR run (`- wave_mode: off`) that includes the owner's `append_files` (automation-profile.sh): the planner
# leaves those files out of the intersection, so `same_files` never names one, and the scope re-gate agrees.
# ---- the fill reasons ------------------------------------------------------------------------------
#
# lane-fill <parent_runfile> [--max N] [--write | --starts | --json] — one line `lane-fill: running K of N lanes`, then ONE
# `lane-fill: slot <s> — <reason> (<fixable: … | clears when …>)` line per slot that does not run a lane:
#   * an occupied slot whose lane is not running (in lane order): `hold` (held for load, or under a hold),
#     `owner_card` (an unanswered question — its id is the card — or a PR parked for the owner's merge),
#     `closing` (merged; the next fleet-closeout frees it) or `lane_parked` (escalated, died, stalled, …);
#   * then each free slot (N minus the lanes in the table that are not removed or abandoned), in the planner's
#     order: an item the planner would start that holds no lane (`hold` when the last `budget:` line held
#     it back, else `not_started`), then the first reason of each next item: `same_files` (the first path it
#     shares with a running or starting item, a path both DECLARE named first, with the companion rule that
#     added it or the declared directory that holds it), `waiting_on_item` (an unmerged dependency, a missing
#     `## Depends on`), `owner_card` (that dependency's lane waits on the owner), `deferred` (a scope re-gate deferred it for sharing
#     files with a lane that still holds its slot — _lanes_defer_holds; not fixable, it clears when that lane goes),
#     `no_touches` (it, or a
#     running item, has no usable `## Touches`, so it runs alone), and once no item is left `few_items`
#     (`only <k> item(s) left in the Queue`). A paused run, or a run under a hold, gives every free slot ONE
#     `hold` reason instead (nothing starts).
# `running` counts the lanes in state running, created or answer_pending. N is --max, else `## Run Config`'s
# `- parallel: N`; N must be 1 or more, and a refusal names whichever of the two is wrong.
# --starts (read-only, never with --write) prints only `lane-fill: start <item>` for each `not_started` slot — an
# item the planner would start now that holds no lane and no budget line holds back — in the planner's order, and
# nothing when there is none (a planner failure still prints its `unknown —` line). fleet-closeout's `refill —`
# line and guard-lane-wait-armed.sh's REFILL DUE block read it (run automate-2026-12-17-202218, 2026-12-19).
# Read-only without --write. --write appends ONE `## Progress` line `<ts> fill: running K of N lanes[ — slot 1:
# …; slot 2: …][ — <W> more wait: <short item> — <reason>; …]` (the tail: every other waiting item, _lanes_fill_tail)
# through progress-append when that line differs from the last one
# recorded (a re-run with nothing new writes nothing: `lane-fill: unchanged`), and rewrites the sidecar
# <primary>/.supervisor/automate/<run_id>.fill.json (docs/result-schemas/lane-status-json.md, `fill`).
# --json (read-only, never with --write or --starts): the fill-plan report, the paragraph above _lanes_fill_unknown.
# Called by the coordinator after every fill (lanes.md step 6, per-PR mode's Refill). Exit 0; 1 when the
# parent run file is refused or N cannot be read; a planner failure, or a planner answer with no `fill <K> <N>`
# first line, prints `lane-fill: unknown — …` and records nothing, exit 0.

# _lanes_fill_n <parent_runfile> — `## Run Config`'s `- parallel: N` (the first such line), or nothing.
_lanes_fill_n() {
  awk '/^## / { c = ($0 ~ /^## Run Config[[:space:]]*$/); next }
       c && /^-[[:space:]]*parallel:[[:space:]]*[0-9]+/ { v = $0; sub(/^-[[:space:]]*parallel:[[:space:]]*/, "", v); sub(/[^0-9].*/, "", v); print v; exit }' \
    "${1:-/dev/null}" 2>/dev/null
}

# _lanes_fill_budget <parent_runfile> — the last `## Progress` `budget:` line that started fewer items than it
# was given (`… queued`, `at most one lane`, `starting 1`), the line's text from `budget:` on; else nothing.
_lanes_fill_budget() {
  awk '/^## / { p = ($0 ~ /^## Progress[[:space:]]*$/); next }
       p && /budget: / { l = $0; sub(/^.*budget: /, "budget: ", l); last = l }
       END { if (last ~ /queued|at most one lane|starting 1/) print last }' "${1:-/dev/null}" 2>/dev/null
}

# _lanes_defer_holds <parent_runfile> <live lanes file> — the items a scope re-gate deferred for sharing files with
# another lane while that lane still holds its slot: one `<item>\t<at>\t<deferred lane>\t<files>\t<lane (state), …>`
# row each, nothing when none. The record is the defer's own `## Progress` line (scope.sh _lanes_sg_defer):
#   `<ts> scope re-gate: L<k> defer to next wave — <item> left unchecked for the next plan-waves (shared <files> with L<m>, …)`
# The LAST defer line of an item decides (a later defer with no `(shared …)` — a no-PR stop's — holds nothing). The
# hold stands while ANY lane it names, other than the item's own lanes, is in <live lanes file> (`<lane>\t<item>\t<state>`
# rows: every lane not removed or abandoned), so it clears once that lane's PR merges and fleet-closeout removes it,
# or the lane is abandoned. Run automate-2026-12-17-202218, 2026-12-22: L19 deferred review-loop-honours-the-repos-
# routing for sharing loomwright/scripts/test-dispatch-pr-review.sh with L15 (PR #1284 open), and the next fill
# relaunched it as L20 into the same overlap three minutes later — `plan-waves --fill` compares the DECLARED Touches,
# and the shared file was only in the two lanes' widened plans. Read by lane-fill (`deferred` slots, never a
# `start`) and lane-create (a refusal), so "Defer to next wave" waits for the overlap to clear.
_lanes_defer_holds() {
  local rf="$1" live="$2"
  [ -f "$rf" ] && [ -f "$live" ] || return 0
  awk '/^## / { p = ($0 ~ /^## Progress[[:space:]]*$/); next }
    p && / scope re-gate: L[0-9]+ defer to next wave — / {
      l = $0; at = l; sub(/^-[[:space:]]*/, "", at); sub(/[[:space:]].*$/, "", at)
      sub(/^.* scope re-gate: /, "", l); dl = l; sub(/ .*$/, "", dl)
      sub(/^L[0-9]+ defer to next wave — /, "", l); it = l; sub(/ left unchecked for the next plan-waves.*$/, "", it)
      if (it == "" || it == l) next
      files = "-"; lanes = "-"
      if (match(l, / \(shared .* with L[0-9]+(, L[0-9]+)*\)$/)) {
        s = substr(l, RSTART + 9, RLENGTH - 10); w = s
        while ((k = index(w, " with ")) > 0) { pre = pre substr(w, 1, k + 5); w = substr(w, k + 6) }
        lanes = w; files = substr(pre, 1, length(pre) - 6); pre = ""
      }
      rec[it] = at "\t" dl "\t" files "\t" lanes; if (!(it in seen)) { seen[it] = 1; ord[++n] = it }
    }
    END { for (i = 1; i <= n; i++) print ord[i] "\t" rec[ord[i]] }' "$rf" 2>/dev/null \
  | while IFS="$(printf '\t')" read -r it at dl files lanes; do
      [ "$lanes" != - ] || continue
      LDH_I="$it" LDH_L="$lanes" awk -F'\t' -v at="$at" -v dl="$dl" -v files="$files" '
        BEGIN { n = split(ENVIRON["LDH_L"], w, /, */); for (i = 1; i <= n; i++) want[w[i]] = i }
        ($1 in want) && $2 != ENVIRON["LDH_I"] { st[$1] = $3 }
        END { o = ""; for (i = 1; i <= n; i++) if (w[i] in st) o = o (o == "" ? "" : ", ") w[i] " (" st[w[i]] ")"
              if (o != "") print ENVIRON["LDH_I"] "\t" at "\t" dl "\t" files "\t" o }' "$live"
    done
}

# _lanes_defer_lanes_words <lanes field> — the ONE wording of a defer hold's lanes field (field 5 of
# _lanes_defer_holds, `L<m> (state), L<n> (state), …`), so lane-fill's `deferred` slot and lane-create's refusal can
# never word one hold two ways. Sets LDW_N (how many lanes), LDW_HOLD (`holds its slot` | `hold their slots`) and
# LDW_WHO (the one bare lane, `L3`, or `each of L3, L4` for several: what must merge before the item starts).
_lanes_defer_lanes_words() {
  case "$1" in
    *", "*)
      LDW_WHO="each of $(printf '%s\n' "$1" | sed 's/ ([^)]*)//g')"; LDW_HOLD="hold their slots"
      LDW_N=$(printf '%s\n' "$1" | awk -F', ' '{ print NF }') ;;
    *) LDW_WHO="${1%% (*}"; LDW_HOLD="holds its slot"; LDW_N=1 ;;
  esac
}

# _lanes_fill_sidecar <primary> <parent> — the sidecar path.
_lanes_fill_sidecar() { printf '%s/.supervisor/automate/%s.fill.json' "$1" "$2"; }

# _lanes_fill_json <parent_runfile> — the sidecar's object for lane-status --json's `fill`, or `null`
# (no sidecar, unreadable, or not schema_version 1). Fail-SAFE: always prints one JSON value.
_lanes_fill_json() {
  local f="${1:-}" sc j
  case "$f" in *.md) ;; *) printf 'null'; return 0 ;; esac
  sc="${f%.md}.fill.json"
  [ -f "$sc" ] || { printf 'null'; return 0; }
  j="$(jq -c 'if type == "object" and .schema_version == 1 and (.slots | type) == "array" then . else null end' "$sc" 2>/dev/null)"
  printf '%s' "${j:-null}"
}

# _lanes_fill_summary <parent_runfile> — the run-end line (the parent finalize appends it): `fill summary: <n>
# fill(s) recorded; slots not running a lane, by reason: <kind> <count>, …; last: <line>`, or nothing when the
# run never recorded a fill.
_lanes_fill_summary() {
  local j; j="$(_lanes_fill_json "${1:-}")"
  [ "$j" != null ] || return 0
  jq -r '"fill summary: \(.fills // 0) fill(s) recorded; slots not running a lane, by reason: "
    + (if ((.counts // {}) | length) == 0 then "none" else ([(.counts // {}) | to_entries[] | "\(.key) \(.value)"] | join(", ")) end)
    + "; last: \(.line)"' <<<"$j" 2>/dev/null
}

# _lanes_fill_slot <kind> <text> <fixable 0|1> <fix> <item> <lane> <card> — one slot row on $LF_ROWS (TSV).
_lanes_fill_slot() {
  local t="${2//$LF_TAB/ }" x="${4//$LF_TAB/ }"
  t="${t//$LF_NL/ }"; x="${x//$LF_NL/ }"
  LF_N=$((LF_N + 1))
  printf '%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\n' "$LF_N" "$1" "$t" "$3" "$x" "${5:--}" "${6:--}" "${7:--}" >> "$LF_ROWS"
}

# _lanes_fill_lane_of <item> — the lane (`L<n>`) the status document gives that item, or nothing.
# ($LF_LANES holds `-` for an empty field: a tab IFS collapses empty fields in `read`.)
_lanes_fill_lane_of() {
  LF_K="$1" awk -F'\t' '$2 == ENVIRON["LF_K"] { print $1; exit }' "$LF_LANES" 2>/dev/null
}

# _lanes_fill_reason <item> <planner kind> <b> <c> <d> <e> <f> <g> — ONE planner `wait` row as a reason, set in
# LR_KIND LR_TEXT LR_FIXABLE LR_FIX LR_ITEM (the item the reason is about: the other item for `alone_other`) LR_LANE
# (the other lane the reason names, if any) LR_CARD. Both readings use it: the free slots, and lane-fill --json's
# row per queued item, so a slot and that item's row can never word one reason two ways. Returns 1 for a kind
# that is not a reason (`full`, or one this reader does not know). Reads $LF_LANES.
_lanes_fill_reason() {
  local item="$1" kind="$2" b="$3" c="$4" d="$5" e="$6" g="$8" lane q line fx LDW_N LDW_HOLD LDW_WHO
  LR_KIND=""; LR_TEXT=""; LR_FIXABLE=0; LR_FIX=""; LR_ITEM="$item"; LR_LANE=""; LR_CARD=""
  case "$kind" in
    conflict)
      lane="$(_lanes_fill_lane_of "$b")"
      if [ -n "$lane" ]; then line="same files as $lane ($b): $c"; else line="same files as $b, which starts in this fill: $c"; fi
      [ "${e:-1}" -le 1 ] 2>/dev/null || line="$line and $((e - 1)) more"
      case "$d" in
        declared)
          if [ "${g:--}" != - ]; then line="$line, held by the declared directory $g"; fx="one of the two items declares the whole directory $g in ## Touches — name its own files instead"
          else fx=""; fi ;;
        "companion: "*) line="$line, added by the companion rule ${d#companion: } in .agent/companions.json"
          fx="narrow that rule in .agent/companions.json (for example \"new\": true, so it reserves those files only when an item adds a new file)" ;;
        *) fx="" ;;
      esac
      LR_KIND=same_files; LR_LANE="$lane"
      if [ -n "$fx" ]; then LR_TEXT="$item: $line"; LR_FIXABLE=1; LR_FIX="$fx"
      else LR_TEXT="$item: $line (both items declare it)"; LR_FIX="it frees once ${lane:-$b} merges"; fi ;;
    depends)
      lane="$(_lanes_fill_lane_of "$b")"; LR_LANE="$lane"
      q="$(LF_K="$b" awk -F'\t' '$2 == ENVIRON["LF_K"] && $6 != "-" { print $6; exit }' "$LF_LANES")"
      if [ -n "$q" ]; then LR_KIND=owner_card; LR_TEXT="$item: waiting on $b, whose lane $lane waits on the owner's card $q"; LR_FIXABLE=1
        LR_FIX="answer $q — lane-status <parent_runfile> --inbox lists it"; LR_CARD="$q"
      else LR_KIND=waiting_on_item; LR_TEXT="$item: waiting on $b${lane:+ ($lane)}"; LR_FIX="it starts once $b merges"; fi ;;
    depends_missing) LR_KIND=waiting_on_item; LR_TEXT="$item: it has no ## Depends on, so it waits on every earlier item (first: $b)"; LR_FIXABLE=1
      LR_FIX="add ## Depends on to the item: none, or its real dependencies" ;;
    blocked)
      case "$b" in
        *"never landed"*) LR_KIND=waiting_on_item; LR_TEXT="$item: $b"; LR_FIXABLE=1; LR_FIX="drop or replace that dependency in its ## Depends on" ;;
        "depends on parked "*) LR_KIND=owner_card; LR_TEXT="$item: waiting on ${b#depends on parked }, parked for the owner"; LR_FIXABLE=1; LR_FIX="the owner settles the parked item" ;;
        *) LR_KIND=waiting_on_item; LR_TEXT="$item: ${b/waits on /waiting on }"; LR_FIX="it starts once that dependency merges" ;;
      esac ;;
    alone) LR_KIND=no_touches; LR_TEXT="$item has no usable ## Touches ($b), so it runs alone"; LR_FIXABLE=1
      LR_FIX="add a ## Touches section (plan-waves $item --lint shows what is wrong)" ;;
    alone_other)
      lane="$(_lanes_fill_lane_of "$b")"
      LR_KIND=no_touches; LR_TEXT="$b${lane:+ ($lane)} has no usable ## Touches, so it runs alone"; LR_FIXABLE=1
      LR_FIX="add a ## Touches section to $b (plan-waves --lint)"; LR_ITEM="$b"; LR_LANE="$lane" ;;
    deferred)
      q="$(LF_K="$item" awk -F'\t' '$1 == ENVIRON["LF_K"] { print; exit }' "$LF_TMP/defer" 2>/dev/null)"
      [ -n "$q" ] || return 1
      IFS="$LF_TAB" read -r line b c d e <<<"$q"
      # $e is `L<m> (state), L<n> (state), …` (_lanes_defer_holds): LR_LANE (--json companion_lane) is the first;
      # with several, the text and the fix name every one of them.
      LR_KIND=deferred; LR_LANE="${e%% (*}"; LR_FIXABLE=0
      _lanes_defer_lanes_words "$e"
      LR_TEXT="$item: deferred to the next wave by $c's scope re-gate at $b for sharing $d with $e, which still $LDW_HOLD"
      if [ "$LDW_N" -gt 1 ]; then LR_FIX="it starts once $LDW_WHO merges and fleet-closeout removes it, or is abandoned"
      else LR_FIX="it starts once $LDW_WHO merges and fleet-closeout removes it, or its lane is abandoned"; fi ;;
    *) return 1 ;;
  esac
  return 0
}

# ---- lane-fill --json: the read-only fill-plan report ------------------------------------------------------------
# lane-fill <parent_runfile> [--max N] --json — ONE JSON object (docs/result-schemas/lane-fill-json.md, schema_version
# 1), computed now from the same lane-status document and the same planner the text reading uses, never from the
# <run_id>.fill.json record: `running`/`max`, the free-slot rows `slots[]` (byte-for-byte the rows --write would
# record) and ONE row per unchecked `## Queue` item, `items[]`, in Queue order, each with its current reason. The
# rows past the free slots come from a second planner reading, `plan-waves --fill --each`, that checks each item the
# first one read as `full` against the running and starting items alone: its own reason (`same_files`,
# `no_touches`), or `no_free_slot` when nothing but a free slot keeps it. Writes nothing (no run file, no sidecar, no
# `## Progress`, no lane state); a refused run file, an unreadable --max / parallel line, an unreadable lane-status
# or a planner failure prints `status: "unknown"` with `reason` and empty rows, exit 0 (fail-SAFE: never "clean").

# _lanes_fill_unknown <reason> [parent] [running] [max] — the one `unknown` object.
_lanes_fill_unknown() {
  jq -n -c --arg why "$1" --arg p "${2:-}" --arg run "${3:-}" --arg max "${4:-}" --arg at "$(now_utc 2>/dev/null)" '
    def num: if test("\\A[0-9]+\\z") then tonumber else null end;
    {schema_version: 1, status: "unknown", reason: $why, parent_run_id: (if $p == "" then null else $p end),
     at: (if $at == "" then null else $at end), running: ($run | num), max: ($max | num), occupied: null, free: null,
     queued: null, line: null, slots: [], items: [], counts: {}}'
}

# _lanes_fill_row <item> <lane> <kind> <text> <fixable 0|1> <fix> [companion_lane] [card] — one items[] row (TSV) on stdout.
_lanes_fill_row() {
  local t="${4//$LF_TAB/ }" x="${6//$LF_TAB/ }"
  t="${t//$LF_NL/ }"; x="${x//$LF_NL/ }"
  printf '%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\n' "$1" "${2:--}" "$3" "$t" "$5" "$x" "${7:--}" "${8:--}"
}

# _lanes_fill_items <planner answer> <rf> <max> <running list> <held text> <budget line> <running K> <occupied> —
# $LF_TMP/items: one row per plan-set item (the planner's `run` / `start` / `wait` lines), in Queue order. Returns 1
# with LFI_WHY when the second (--each) planner reading fails.
_lanes_fill_items() {
  local pout="$1" rf="$2" max="$3" list="$4" held="$5" bud="$6" run="$7" occ="$8" tab="$LF_TAB" full held2 p2 w x item kind b c d e f g own r
  LFI_WHY=""; : > "$LF_TMP/items.u"; : > "$LF_TMP/plan2"
  [ -f "$LF_TMP/lrows" ] || : > "$LF_TMP/lrows"
  printf '%s\n' "$pout" | awk '/^run / { print "run\t" substr($0, 5) } /^start / { print "start\t" substr($0, 7) } /^wait / { print "wait\t" substr($0, 6) }' > "$LF_TMP/plan1"
  full="$(awk -F'\t' '$1 == "wait" && $3 == "full"' "$LF_TMP/plan1")"
  if [ -n "$full" ]; then
    # the held set of the second reading: the running items plus the items this fill starts
    held2="$(printf '%s\n%s\n' "$(printf '%s' "$list" | tr ',' '\n')" "$(awk -F'\t' '$1 == "start" { print $2 }' "$LF_TMP/plan1")" | sed '/^$/d' | paste -sd ',' -)"
    if ! p2="$(bash "$HELPERS" plan-waves "$rf" --max "$max" --fill --each --running "$held2" --deferred "${LF_DEFERRED:-}" --root "$LP_PRIMARY" 2>"$LF_TMP/perr2" </dev/null)"; then
      LFI_WHY="plan-waves --fill --each failed: $(sed '/^$/d' "$LF_TMP/perr2" | head -1)"; return 1
    fi
    case "${p2%%$LF_NL*}" in "fill "[0-9]*" "[0-9]*) ;; *) LFI_WHY="plan-waves --fill --each printed no 'fill <K> <N>' line"; return 1 ;; esac
    printf '%s\n' "$p2" | awk '/^start / { print "start\t" substr($0, 7) } /^wait / { print "wait\t" substr($0, 6) }' > "$LF_TMP/plan2"
  fi
  while IFS="$tab" read -r w item kind b c d e f g; do
    [ -n "$item" ] || continue
    own="$(_lanes_fill_lane_of "$item")"
    case "$w" in
      run)
        r="$(LF_K="$item" awk -F'\t' '$1 == ENVIRON["LF_K"] { print; exit }' "$LF_TMP/lrows")"
        if [ -n "$r" ]; then printf '%s\n' "$r" >> "$LF_TMP/items.u"
        else _lanes_fill_row "$item" "$own" unknown "$item holds a slot, but no lane row names it" 0 "nothing to fix here: lane-status <parent_runfile> shows its lanes" >> "$LF_TMP/items.u"; fi
        continue ;;
      start) kind=start ;;
    esac
    if [ "$kind" = full ]; then
      # the second reading's answer for this item, as the first reading's fields
      r="$(LF_K="$item" awk -F'\t' '$2 == ENVIRON["LF_K"] { print; exit }' "$LF_TMP/plan2")"
      if [ -z "$r" ]; then kind=missing
      else IFS="$tab" read -r w x kind b c d e f g <<<"$r"; [ "$w" != start ] || kind=free; fi
    fi
    case "$kind" in
      start|free)
        if [ -n "$held" ]; then _lanes_fill_row "$item" "$own" hold "nothing starts: $held" 0 "it clears once the run resumes or the hold is released"
        elif [ "$kind" = free ]; then _lanes_fill_row "$item" "$own" no_free_slot "$item: nothing but a free slot keeps it (all $max slots are taken, counting the items this fill starts)" 0 "it starts at the next fill that has a free slot"
        elif [ -n "$bud" ]; then _lanes_fill_row "$item" "$own" hold "$item can start but the usage budget held it back ($bud)" 0 "it starts once the budget allows (the next fill re-checks)"
        else _lanes_fill_row "$item" "$own" not_started "$item can start now and holds no lane yet" 1 "the next fill starts it with lane-create and lane-launch"; fi ;;
      missing) _lanes_fill_row "$item" "$own" unknown "$item: the second planner reading gave it no row" 0 "nothing to fix here: re-run the report" ;;
      *)
        if _lanes_fill_reason "$item" "$kind" "$b" "$c" "$d" "$e" "$f" "$g"; then
          _lanes_fill_row "$item" "$own" "$LR_KIND" "$LR_TEXT" "$LR_FIXABLE" "$LR_FIX" "$LR_LANE" "$LR_CARD"
        else _lanes_fill_row "$item" "$own" unknown "$item: the planner gave a reason this reader does not know ($kind)" 0 "nothing to fix here: plan-waves <parent_runfile> --max N --fill shows it"; fi ;;
    esac >> "$LF_TMP/items.u"
  done < "$LF_TMP/plan1"
  # Queue order: the unchecked rows exactly as the planner reads them (a trailing `# …` note and spaces dropped)
  env LC_ALL=C awk '/^## Queue[ \t]*$/ { q = 1; next } /^## / { q = 0 } !q { next }
    /^- \[ \] / { p = substr($0, 7); sub(/[ \t]+#.*$/, "", p); sub(/[ \t]+$/, "", p); print p }' "$rf" > "$LF_TMP/qorder"
  awk -F'\t' 'NR == FNR { if (!($0 in o)) o[$0] = FNR; next } { k = ($1 in o) ? o[$1] : 1000000 + FNR; printf "%09d\t%s\n", k, $0 }' \
    "$LF_TMP/qorder" "$LF_TMP/items.u" | sort -t "$tab" -k1,1n | cut -f2- > "$LF_TMP/items"
  return 0
}

# _lanes_fill_tail — the recorded line's tail: ` — <W> more wait: <short> — <reason>; …[; and <m> more (lane-fill
# --json lists every item)]`, or nothing. Its rows are the --json items[] rows ($LF_TMP/items, _lanes_fill_items), never
# re-derived: every queued item that holds no lane and no slot row of this fill, in Queue order, at most
# LF_TAIL_CAP named, the rest counted. <short> is the item's file name without `.md`; the reason is the
# row's text without its leading `<item>: ` (or, for the reasons that name the item with no colon — no_touches
# `<item> has no usable ## Touches …` and the budget hold `<item> can start but …` — its leading `<item> `), each
# Queue item path in it shortened the same way. Run
# automate-2026-12-17-202218, fill 2026-12-23T02:12:02Z: two free slots named 08a and 08b, and the line stopped
# there, so the routing item (sharing dispatch-pr-review.sh with L22) and 08c (waiting on 08b) went unnamed.
LF_TAIL_CAP=5
_lanes_fill_tail() {
  local tab="$LF_TAB" nl="$LF_NL" item own kind text n=0 k=0 out="" p s t slots
  [ -s "$LF_TMP/items" ] || return 0
  # the items this fill's slot rows already name, read once (newline-framed, so a lookup is one `case`)
  slots="$nl$(awk -F'\t' '$6 != "-" { print $6 }' "$LF_ROWS")$nl"
  while IFS="$tab" read -r item own kind text _; do
    [ -n "$item" ] && [ "$own" = - ] || continue
    case "$slots" in *"$nl$item$nl"*) continue ;; esac
    n=$((n + 1)); [ "$n" -le "$LF_TAIL_CAP" ] || continue
    case "$text" in "$item: "*) t="${text#"$item: "}" ;; "$item "*) t="${text#"$item "}" ;; *) t="$text" ;; esac
    while IFS= read -r p; do
      [ -n "$p" ] || continue
      s="${p##*/}"; s="${s%.md}"; t="${t//"$p"/$s}"
    done < "$LF_TMP/qorder"
    s="${item##*/}"; s="${s%.md}"
    out="${out:+$out; }$s — $t"; k=$((k + 1))
  done < "$LF_TMP/items"
  [ "$n" -gt 0 ] || return 0
  [ "$n" -le "$k" ] || out="$out; and $((n - k)) more (lane-fill --json lists every item)"
  printf ' — %s more wait: %s' "$n" "$out"
}

# _lanes_fill_report <parent> <running> <max> <occupied> <line> — the `ok` object from $LF_ROWS and $LF_TMP/items.
_lanes_fill_report() {
  local nd='def nd: if . == "-" then null else . end;'
  jq -n -c --arg p "$1" --arg at "$(now_utc 2>/dev/null)" --argjson run "$2" --argjson max "$3" --argjson occ "$4" --arg line "$5" \
    --rawfile rows "$LF_ROWS" --rawfile items "$LF_TMP/items" "$nd"'
    ([$rows | split("\n")[] | select(. != "") | split("\t")
      | {slot: (.[0] | tonumber), kind: .[1], text: .[2], fixable: (.[3] == "1"), fix: .[4],
         item: (.[5] | nd), lane: (.[6] | nd), card: (.[7] | nd)}]) as $s
    | ([$items | split("\n")[] | select(. != "") | split("\t")
      | {item: .[0], lane: (.[1] | nd), kind: .[2], text: .[3], fixable: (.[4] == "1"), fix: .[5],
         companion_lane: (.[6] | nd), card: (.[7] | nd)}]) as $i
    | {schema_version: 1, status: "ok", reason: null, parent_run_id: $p, at: (if $at == "" then null else $at end),
       running: $run, max: $max, occupied: $occ, free: ([$max - $occ, 0] | max), queued: ($i | length), line: $line,
       slots: $s, items: $i, counts: (reduce $i[] as $x ({}; .[$x.kind] = ((.[$x.kind] // 0) + 1)))}'
}

lanes_fill() {
  local rf="" max="" write=0 starts=0 doc tab nl n occ=0 run=0 free planner pout line kind a b c d e f g item lane st
  local q hdr pr why hj rstat park bud left sc prev ts out k fx json=0 docok=1 held="" x tail="" pfree=0
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --max) [ "$#" -ge 2 ] || die "usage: lane-fill <parent_runfile> [--max N] [--write | --starts | --json]"; max="$2"; shift 2 ;;
      --write) write=1; shift ;;
      --starts) starts=1; shift ;;
      --json) json=1; shift ;;
      -*) die "usage: lane-fill <parent_runfile> [--max N] [--write | --starts | --json] — unknown option $1" ;;
      *) [ -z "$rf" ] || die "usage: lane-fill <parent_runfile> [--max N] [--write | --starts | --json]"; rf="$1"; shift ;;
    esac
  done
  [ -n "$rf" ] || die "usage: lane-fill <parent_runfile> [--max N] [--write | --starts | --json]"
  [ "$write" = 0 ] || [ "$starts" = 0 ] || die "usage: lane-fill <parent_runfile> [--max N] [--write | --starts | --json] — --starts is read-only, never with --write"
  [ "$json" = 0 ] || { [ "$write" = 0 ] && [ "$starts" = 0 ]; } || die "usage: lane-fill <parent_runfile> [--max N] --json — --json is a read-only report on its own, never with --write or --starts"
  # --json is a fail-SAFE observation: every refusal and every unreadable source is ONE `status: "unknown"` object, exit 0
  _lanes_parent_of "$rf" || { [ "$json" = 0 ] || { _lanes_fill_unknown "refused — $LP_WHY"; return 0; }; echo "lane-fill: refused — $LP_WHY"; return 1; }
  rf="$LP_PRIMARY/.supervisor/automate/$LP_PARENT.md"
  # each refusal names the value that is wrong: an explicit --max is the caller's, never the run file's
  if [ -n "$max" ]; then
    case "$max" in *[!0-9]*|0*) [ "$json" = 0 ] || { _lanes_fill_unknown "refused — --max must be a whole number of 1 or more, got '$max'" "$LP_PARENT"; return 0; }; echo "lane-fill: refused — --max must be a whole number of 1 or more, got '$max'"; return 1 ;; esac
  else
    max="$(_lanes_fill_n "$rf")"
    case "$max" in
      '') [ "$json" = 0 ] || { _lanes_fill_unknown "refused — no --max and no '- parallel: N' in ## Run Config" "$LP_PARENT"; return 0; }; echo "lane-fill: refused — no --max and no '- parallel: N' in ## Run Config"; return 1 ;;
      0*) [ "$json" = 0 ] || { _lanes_fill_unknown "refused — ## Run Config says '- parallel: $max', not a lane count of 1 or more" "$LP_PARENT"; return 0; }; echo "lane-fill: refused — ## Run Config says '- parallel: $max', not a lane count of 1 or more"; return 1 ;;
    esac
  fi
  tab="$(printf '\t')"; nl="
"
  LF_TAB="$tab"; LF_NL="$nl"; LF_N=0; LF_DEFERRED=""
  LF_TMP="$(mktemp -d "${TMPDIR:-/tmp}/lane-fill.XXXXXX")" || { [ "$json" = 0 ] || { _lanes_fill_unknown "mktemp failed" "$LP_PARENT" "" "$max"; return 0; }; echo "lane-fill: unknown — mktemp failed"; return 0; }
  LF_ROWS="$LF_TMP/rows"; LF_LANES="$LF_TMP/lanes"; : > "$LF_ROWS"
  # test seam LOOMWRIGHT_LANES_FILL_STATUS: a file holding the lane-status --json document to read instead
  if [ -n "${LOOMWRIGHT_LANES_FILL_STATUS:-}" ]; then doc="$(cat "$LOOMWRIGHT_LANES_FILL_STATUS" 2>/dev/null)"
  else doc="$(bash "$SELF" lane-status "$rf" --json 2>/dev/null </dev/null)"; fi
  jq -e '(.lanes | type) == "array"' >/dev/null 2>&1 <<<"$doc" || { doc='{"lanes":[]}'; docok=0; }
  # the text reading treats an unreadable lane-status as no lanes; the report never reads it as "0 running"
  if [ "$json" = 1 ] && [ "$docok" = 0 ]; then _lanes_fill_unknown "lane-status --json was unreadable" "$LP_PARENT" "" "$max"; rm -rf "$LF_TMP"; return 0; fi
  # every lane row not removed or abandoned holds a slot: lane, item, state, reason, pr, first question id + header, hold
  jq -r 'def v: if . == null or . == "" then "-" else tostring | gsub("[\t\n]"; " ") end;
    .lanes[] | select(.state != "removed" and .state != "abandoned")
    | [(.lane | v), (.item | v), (.state | v), (.reason | v), (.pr | v), ((.questions // [])[0].id | v), ((.questions // [])[0].items[0].header | v),
       ((.held_for_load // (if .hold != null then "hold by \(.hold.by) since \(.hold.since): \(.hold.reason)" else null end)) | v)] | join("\t")' \
    <<<"$doc" 2>/dev/null > "$LF_LANES"
  occ="$(awk 'END { print NR }' "$LF_LANES")"
  # occupied slots whose lane is not running
  while IFS="$tab" read -r lane item st why pr q hdr hj; do
    [ -n "$lane" ] || continue
    [ "$why" != - ] || why=""; [ "$pr" != - ] || pr=""; [ "$q" != - ] || q=""; [ "$hdr" != - ] || hdr=""; [ "$hj" != - ] || hj=""
    case "$st" in
      running|created|answer_pending) run=$((run + 1))
        [ "$json" = 0 ] || _lanes_fill_row "$item" "$lane" running "$lane ($item) is $st" 0 "nothing to fix: it holds its slot" >> "$LF_TMP/lrows" ;;
      held_for_load) _lanes_fill_slot hold "$lane ($item) is held: ${hj:-held for load}" 0 "it starts itself once the load drops or the hold is released" "$item" "$lane" ;;
      awaiting_input|scope_hold)
        if [ -n "$q" ]; then _lanes_fill_slot owner_card "$lane ($item) waits on the owner's card $q${hdr:+ ($hdr)}" 1 "answer it — lane-status <parent_runfile> --inbox lists it" "$item" "$lane" "$q"
        else _lanes_fill_slot owner_card "$lane ($item) waits on the owner (${why:-$st})" 1 "answer it — lane-status <parent_runfile> --inbox lists it" "$item" "$lane"; fi ;;
      awaiting_merge) _lanes_fill_slot owner_card "$lane ($item) waits on the owner to merge ${pr:-its PR}" 1 "merge ${pr:-the PR} (lane-base-check keeps it current)" "$item" "$lane" ;;
      ready_for_release) _lanes_fill_slot owner_card "$lane ($item) is ready and waits for the wave PR" 1 "build and merge the wave (wave-build)" "$item" "$lane" ;;
      merged|done) _lanes_fill_slot closing "$lane ($item) is merged; its slot frees at the next fleet-closeout" 1 "run /automate --resume <run_id>" "$item" "$lane" ;;
      no_pr_stop) _lanes_fill_slot lane_parked "$lane ($item) is no_pr_stop${why:+: $why}" 1 "answer its Defer / Drop question (AUT-NOPR) — lane-status <parent_runfile> --inbox lists it" "$item" "$lane" ;;
      *) if [ -n "$hj" ]; then _lanes_fill_slot hold "$lane ($item) is held: $hj" 0 "it starts itself once the hold is released" "$item" "$lane"
         else _lanes_fill_slot lane_parked "$lane ($item) is $st${why:+: $why}" 1 "the coordinator's step for $st (lanes.md \"Lane states\")" "$item" "$lane"; fi ;;
    esac
  done < "$LF_LANES"
  # --json: every lane's own row (its slot row when it is not running), keyed by item
  [ "$json" = 0 ] || awk -F'\t' '{ print $6 "\t" $7 "\t" $2 "\t" $3 "\t" $4 "\t" $5 "\t-\t" $8 }' "$LF_ROWS" >> "$LF_TMP/lrows"
  free=$((max - occ)); [ "$free" -ge 0 ] || free=0
  if [ "$free" -gt 0 ] || [ "$json" = 1 ]; then
    rstat="$(jq -r '.run_status // ""' <<<"$doc" 2>/dev/null)"; park="$(jq -r '.park_reason // ""' <<<"$doc" 2>/dev/null)"
    hj="$(jq -r 'if .hold != null then "hold by \(.hold.by) since \(.hold.since): \(.hold.reason)" else "" end' <<<"$doc" 2>/dev/null)"
    if [ -n "$hj" ] || [ "$rstat" = paused ]; then
      [ -n "$hj" ] || hj="the run is paused (${park:-no pause reason})"
      held="$hj"
      k=0; while [ "$k" -lt "$free" ]; do
        _lanes_fill_slot hold "nothing starts: $hj" 0 "it clears once the run resumes or the hold is released"; k=$((k + 1)); done
      free=0
    fi
  fi
  pfree="$free"
  if [ "$free" -gt 0 ] || [ "$json" = 1 ]; then
    planner="$(awk -F'\t' '{ print $2 }' "$LF_LANES" | paste -sd ',' -)"
    # the items a scope re-gate deferred while its overlap still holds a slot: the planner reads them as `deferred`
    _lanes_defer_holds "$rf" "$LF_LANES" > "$LF_TMP/defer"
    LF_DEFERRED="$(cut -f1 "$LF_TMP/defer" | paste -sd ',' -)"
    if ! pout="$(bash "$HELPERS" plan-waves "$rf" --max "$max" --fill --running "$planner" --deferred "$LF_DEFERRED" --root "$LP_PRIMARY" 2>"$LF_TMP/perr" </dev/null)"; then
      x="plan-waves --fill failed: $(sed '/^$/d' "$LF_TMP/perr" | head -1)"
      if [ "$json" = 1 ]; then _lanes_fill_unknown "$x" "$LP_PARENT" "$run" "$max"; else echo "lane-fill: unknown — $x"; fi
      rm -rf "$LF_TMP"; return 0
    fi
    # an empty or headerless answer is not "no item left": it is unknown (a fail-SAFE reader never reads as clean)
    case "${pout%%$nl*}" in
      "fill "[0-9]*" "[0-9]*) ;;
      *) x="plan-waves --fill printed no 'fill <K> <N>' line"
         if [ "$json" = 1 ]; then _lanes_fill_unknown "$x" "$LP_PARENT" "$run" "$max"; else echo "lane-fill: unknown — $x"; fi
         rm -rf "$LF_TMP"; return 0 ;;
    esac
    bud="$(_lanes_fill_budget "$rf")"
    # the planner's starts that hold no lane FIRST (each would take a slot), then its waits, each in the
    # planner's order (a full-wave wait is not a reason)
    printf '%s\n' "$pout" | awk -F'\t' '/^start / { print "0\t" substr($0, 7) }' > "$LF_TMP/cand"
    printf '%s\n' "$pout" | awk -F'\t' '/^wait / && $2 != "full" { print "1\t" substr($0, 6) }' >> "$LF_TMP/cand"
    left="$(grep -c '^- \[ \] ' "$rf" 2>/dev/null)"; left="${left:-0}"
    while [ "$free" -gt 0 ] && IFS="$tab" read -r a item kind b c d e f g; do
      if [ "$a" = 0 ]; then
        [ -z "$(_lanes_fill_lane_of "$item")" ] || continue
        if [ -n "$bud" ]; then _lanes_fill_slot hold "$item can start but the usage budget held it back ($bud)" 0 "it starts once the budget allows (the next fill re-checks)" "$item"
        else _lanes_fill_slot not_started "$item can start now and holds no lane yet" 1 "the next fill starts it with lane-create and lane-launch" "$item"; fi
      else
        _lanes_fill_reason "$item" "$kind" "$b" "$c" "$d" "$e" "$f" "$g" || continue
        _lanes_fill_slot "$LR_KIND" "$LR_TEXT" "$LR_FIXABLE" "$LR_FIX" "$LR_ITEM" "$LR_LANE" "$LR_CARD"
      fi
      free=$((free - 1))
    done < "$LF_TMP/cand"
    while [ "$free" -gt 0 ]; do
      _lanes_fill_slot few_items "only $left item(s) left in the Queue" 0 "nothing to fix: every unchecked item already runs or waits"; free=$((free - 1))
    done
  fi
  # --starts: only the items this fill would start that hold no lane yet (the `not_started` slots), one
  # `lane-fill: start <item>` line each, in the planner's order — the machine-readable "a refill is due" reading
  # fleet-closeout's refill line and the coordinator's Stop guard share (one reading, never re-derived)
  if [ "$starts" = 1 ]; then
    awk -F'\t' '$2 == "not_started" && $6 != "-" { print "lane-fill: start " $6 }' "$LF_ROWS"
    rm -rf "$LF_TMP"; return 0
  fi
  # the record: the plain line, the slot lines, and (--write) the Progress line + the sidecar
  line="fill: running $run of $max lanes"
  out="$(awk -F'\t' '{ printf "%sslot %s: %s (%s: %s)", (NR > 1 ? "; " : ""), $1, $3, ($4 == 1 ? "fixable" : "clears when"), $5 }' "$LF_ROWS")"
  [ -z "$out" ] || line="$line — $out"
  # the items[] rows: --json's report, and (when this fill had a free slot to plan) the line's tail of every other
  # waiting item. A text-mode failure of the second planner reading leaves the line as it was (no tail).
  tail=""
  if [ "$json" = 1 ]; then
    _lanes_fill_items "$pout" "$rf" "$max" "$planner" "$held" "$bud" "$run" "$occ" || {
      _lanes_fill_unknown "$LFI_WHY" "$LP_PARENT" "$run" "$max"; rm -rf "$LF_TMP"; return 0; }
    [ "$pfree" = 0 ] || tail="$(_lanes_fill_tail)"
  elif [ "$pfree" -gt 0 ] && [ "$write" = 1 ] && _lanes_fill_items "$pout" "$rf" "$max" "$planner" "$held" "$bud" "$run" "$occ"; then
    tail="$(_lanes_fill_tail)"
  fi
  line="$line$tail"
  if [ "$json" = 1 ]; then
    _lanes_fill_report "$LP_PARENT" "$run" "$max" "$occ" "$line"
    rm -rf "$LF_TMP"; return 0
  fi
  echo "lane-fill: running $run of $max lanes"
  awk -F'\t' '{ printf "lane-fill: slot %s — %s (%s: %s)\n", $1, $3, ($4 == 1 ? "fixable" : "clears when"), $5 }' "$LF_ROWS"
  if [ "$write" = 1 ]; then
    sc="$(_lanes_fill_sidecar "$LP_PRIMARY" "$LP_PARENT")"
    prev="$(jq -r '.line // ""' "$sc" 2>/dev/null)"
    if [ "$prev" = "$line" ]; then echo "lane-fill: unchanged"
    else
      ts="$(now_utc)"
      if ! bash "$HELPERS" progress-append "$rf" "$ts $line" >/dev/null 2>&1 </dev/null; then
        echo "lane-fill: FAILED — the ## Progress line could not be appended (nothing recorded)"; rm -rf "$LF_TMP"; return 0
      fi
      jq -R -s -c --arg p "$LP_PARENT" --arg at "$ts" --arg line "$line" --argjson run "$run" --argjson max "$max" \
        --argjson old "$(jq -c 'if type == "object" then . else {} end' "$sc" 2>/dev/null || echo '{}')" '
        [split("\n")[] | select(. != "") | split("\t")
          | {slot: (.[0] | tonumber), kind: .[1], text: .[2], fixable: (.[3] == "1"), fix: .[4],
             item: (if .[5] == "-" then null else .[5] end), lane: (if .[6] == "-" then null else .[6] end),
             card: (if .[7] == "-" then null else .[7] end)}] as $s
        | {schema_version: 1, parent_run_id: $p, at: $at, running: $run, max: $max, line: $line, slots: $s,
           fills: (($old.fills // 0) + 1),
           counts: (reduce $s[] as $x (($old.counts // {}); .[$x.kind] = ((.[$x.kind] // 0) + 1)))}' "$LF_ROWS" \
        > "$sc.tmp.$$" 2>/dev/null && mv -f "$sc.tmp.$$" "$sc" \
        || { rm -f "$sc.tmp.$$"; echo "lane-fill: WARNING — the ## Progress line is written but $sc could not be"; rm -rf "$LF_TMP"; return 0; }
      echo "lane-fill: written"
    fi
  fi
  rm -rf "$LF_TMP"
  return 0
}

# _lanes_refill_line <rf> <single> <self> — fleet-closeout's refill line, or nothing. Per-PR and single-lane mode
# only (a wave run's lanes integrate through one wave PR, so a wave's free slots wait for its close): when a read-only
# fill finds items that can start now and hold no lane (`lane-fill --starts`), it names them and the refill this same
# --resume owes (lanes.md "Per-PR mode" Refill). Run automate-2026-12-17-202218, 2026-12-19: after L5's PR #1252
# merged, seven woken coordinators closed L5 out, read `waiting — lane(s) not removed yet: L6, L7 (re-run
# fleet-closeout …)` as the last word and ended with 2 of 5 lanes running while archive-approved/02 could start;
# nothing in fleet-closeout said a refill was due.
_lanes_refill_line() {
  local rf="$1" single="$2" self="$3" st k
  [ "$single" = 1 ] || _lanes_wave_off "$rf" || return 0
  st="$(bash "$self" lane-fill "$rf" --starts 2>/dev/null </dev/null | sed -n 's/^lane-fill: start //p')"
  [ -n "$st" ] || return 0
  k="$(printf '%s\n' "$st" | awk 'END { print NR }')"
  printf '%s\n' "refill — $k item(s) can start now and hold no lane: $(printf '%s\n' "$st" | paste -sd ',' - | sed 's/,/, /g') — this --resume starts them before it ends (lanes.md \"Per-PR mode\" Refill): plan-waves $rf --max $(_lanes_fill_n "$rf"), the budget fit, then lane-create and lane-launch --owner-command '<cmd>' for each item this line names (lane-create refuses one that has a live lane), then lane-fill $rf --write"
}

# ---- the lane count: the owner's default and a live change -----------------------------------------
#
# parallel-resolve [--flag <N>] [--root <dir>] — READ-ONLY. The lane count a NEW `/automate` run takes: the run's own
# `--parallel N` (passed as --flag) first, else the owner's per-project default (automation-profile.sh key `parallel`).
# ONE stdout line, exit 0 (2 on a usage error):
#   parallel-resolve: <N> (source: flag)      --flag given: the explicit flag wins, for that run only, and the profile
#                                             is not read (init-check still validates N)
#   parallel-resolve: none — --parallel 0 asks for a sequential run (source: flag)
#                                             --flag 0: the run's own "sequential for this run"; the profile is not read
#   parallel-resolve: <N> (source: profile)   no --flag, the profile's `parallel` is 2..10 AND its `wave` is `off` (a
#                                             per-PR run): the driver runs exactly as if `--parallel <N>` was passed
#   parallel-resolve: none — <why>            anything else, so the run is sequential, as before: the key is 0 (its
#                                             default) or unreadable, `wave` is not `off`, or this checkout is a lane
#                                             (`.supervisor/lane.json`, or LOOMWRIGHT_LANE_RUN_KIND set: a lane runs one
#                                             item and must never start lanes of its own)
# Fail toward today's behaviour: any doubt reads `none`.
lanes_parallel_resolve() {
  local root="" flag="" hasflag=0 n wv
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --flag) [ "$#" -ge 2 ] || { echo "usage: parallel-resolve [--flag <N>] [--root <dir>]" >&2; return 2; }; flag="$2"; hasflag=1; shift 2 ;;
      --root) [ "$#" -ge 2 ] || { echo "usage: parallel-resolve [--flag <N>] [--root <dir>]" >&2; return 2; }; root="$2"; shift 2 ;;
      *) echo "usage: parallel-resolve [--flag <N>] [--root <dir>]" >&2; return 2 ;;
    esac
  done
  if [ "$hasflag" = 1 ]; then
    case "$flag" in ''|*[!0-9]*) echo "usage: parallel-resolve [--flag <N>] [--root <dir>] — --flag takes the --parallel value" >&2; return 2 ;; esac
    if [ "$((10#$flag))" = 0 ]; then
      echo "parallel-resolve: none — --parallel 0 asks for a sequential run (source: flag)"; return 0
    fi
    echo "parallel-resolve: $flag (source: flag)"; return 0
  fi
  [ -n "$root" ] || root="$(git rev-parse --show-toplevel 2>/dev/null || pwd)"
  if [ -n "${LOOMWRIGHT_LANE_RUN_KIND:-}" ] || [ -e "$root/.supervisor/lane.json" ]; then
    echo "parallel-resolve: none — this checkout is a lane: a lane runs one item and never reads the default"; return 0
  fi
  n="$(bash "$HERE/automation-profile.sh" get "$root" parallel --value 2>/dev/null </dev/null | head -n 1)"
  case "$n" in
    [2-9]|10) ;;
    *) echo "parallel-resolve: none — the profile sets no lanes-at-once default (parallel: ${n:-unreadable}), so a run without --parallel is sequential"; return 0 ;;
  esac
  wv="$(bash "$HERE/automation-profile.sh" get "$root" wave --value 2>/dev/null </dev/null | head -n 1)"
  if [ "$wv" != off ]; then
    echo "parallel-resolve: none — the profile's parallel: $n applies only to per-PR runs (wave: off), and wave is ${wv:-unreadable}; pass --parallel $n for a wave run"
    return 0
  fi
  echo "parallel-resolve: $n (source: profile)"
}

# lane-parallel <parent_runfile> --lanes <N> --owner-command '<cmd>' [--via <client>] [--lock-wait S] — the OWNER changes a
# LIVE per-PR run's lane count without stopping it (the one declared way to change `## Run Config`'s `- parallel: N`
# once a run started; a hand edit is never the owner's path). On success it rewrites ONLY that line's number, appends
# ONE `## Progress` line through progress-append:
#   `<ts> lane-parallel: <old> → <new> by owner[ via <client>] — raised: up to <k> more lane(s) can start at the next fill`
#   `<ts> lane-parallel: <old> → <new> by owner[ via <client>] — lowered: running lanes keep running; no new lane starts
#    while <new> or more lanes hold a slot`
# prints `lane-parallel: changed <run_id> from <old> to <new> — <the same effect words>`, and on a RAISE fires
# `automate-auto-resume.sh fire <parent_runfile> --trigger parallel_raised` (the queue_added resume: a coordinator
# `--resume` when no driver is live, else that driver's lane-wait reports the raise as a `queue parallel <n>` event and
# it runs the Refill), printing its last line as `lane-parallel: <line>`. A LOWER stops nothing: every fill reads N
# again (_lanes_fill_n), a slot count at or above N starts nothing (plan-waves `full`), so new starts wait until fewer
# than N lanes hold a slot. The same N ⇒ `lane-parallel: unchanged — <run_id> already runs <N> lanes at once`, exit 0,
# nothing written.
# Refusals — ONE line `lane-parallel: refused <code> — <words>`, exit 3, the run file byte-unchanged, nothing fired:
#   owner_command_missing  no --owner-command, or a blank one (printed `lane-parallel: BLOCKED — no owner command — need
#                          the owner`): the owner's own words, never a peer message, a hook or lane output
#   in_run                 this process runs inside an /automate run, lane or phase (LOOMWRIGHT_RUN_ID,
#                          LOOMWRIGHT_LANE_RUN_KIND or LOOMWRIGHT_UNATTENDED set): only the owner changes it
#   not_a_run_file         not a parent run file under <primary>/.supervisor/automate/
#   invalid_count          N is not a whole number 2..10 (`--parallel`'s bound; 1 is single-lane mode, a different mode)
#   run_finished           `## Status` is not running or paused (done, done_with_escalation, …)
#   not_lanes_run          no `- parallel: N` line in `## Run Config` (a sequential run)
#   single_lane_run        `- parallel: 1` (single-lane mode runs one lane per item by design)
#   wave_run               no `- wave_mode: off` line (a wave run's N shapes its waves: refused, like queue-add)
#   run_busy               the run lock stayed held past --lock-wait (default 60; LOOMWRIGHT_LANES_PARALLEL_LOCK_WAIT_S),
#                          or the run file write was refused
# Locking: as automate-queue.sh add — every check first, then `run-lock.sh acquire --owner automate-lane-parallel` (no
# --session-id, never --force-unlock) retried every 2 s, the checks once more if `## Status` or `## Run Config` changed
# meanwhile, the write and the Progress line, then the release at once (an EXIT-style cleanup on every path).
# Exit: 0 changed or unchanged; 2 usage; 3 refused or BLOCKED. Never called from a lane, a hook or a run's own code.
# Seams (tests): LOOMWRIGHT_LANES_RUN_LOCK, LOOMWRIGHT_LANES_PARALLEL_RESUMER, LOOMWRIGHT_LANES_PARALLEL_NOW.
_lanes_pp_usage() {
  echo "usage: lane-parallel <parent_runfile> --lanes <N> --owner-command '<cmd>' [--via <client>] [--lock-wait S]" >&2
  return 2
}
_lanes_pp_refuse() { echo "lane-parallel: refused $1 — $2"; return 3; }
_lanes_pp_section() { awk -v h="## $2" '/^## / { s = ($0 == h); next } s' "$1" 2>/dev/null; }
_lanes_pp_status() { awk '/^## Status:/ { v = $0; sub(/^## Status:[[:space:]]*/, "", v); sub(/[[:space:]].*$/, "", v); print v; exit }' "$1" 2>/dev/null; }
_lanes_pp_digest() { { _lanes_pp_status "$1"; _lanes_pp_section "$1" "Run Config"; } | cksum; }

# _lanes_pp_check <runfile> — 0 when the change may be written (sets LPP_OLD), else prints the refusal, returns 3
_lanes_pp_check() {
  local rf="$1" st
  LPP_OLD=""
  st="$(_lanes_pp_status "$rf")"
  case "$st" in
    running|paused) ;;
    *) _lanes_pp_refuse run_finished "the run's status is ${st:-unreadable}, not running or paused — a finished run takes no new lane count"; return 3 ;;
  esac
  LPP_OLD="$(_lanes_fill_n "$rf")"
  case "$LPP_OLD" in
    '') _lanes_pp_refuse not_lanes_run "## Run Config has no '- parallel: N' line, so this is a sequential run, not a lanes run"; return 3 ;;
    *[!0-9]*|0*) _lanes_pp_refuse not_lanes_run "## Run Config says '- parallel: $LPP_OLD', not a lane count"; return 3 ;;
    1) _lanes_pp_refuse single_lane_run "this is a single-lane run (- parallel: 1): it runs one lane per item by design"; return 3 ;;
  esac
  _lanes_wave_off "$rf" \
    || { _lanes_pp_refuse wave_run "a wave run's lane count shapes its waves: only a per-PR run (wave_mode: off) can change it live"; return 3; }
  return 0
}

# _lanes_pp_rewrite <runfile> <N> — the run file with the first `- parallel: <old>` line of ## Run Config set to N (stdout)
_lanes_pp_rewrite() {
  LPP_N="$2" awk '
    /^## / { c = ($0 ~ /^## Run Config[[:space:]]*$/); print; next }
    c && !d && /^-[[:space:]]*parallel:[[:space:]]*[0-9]+/ {
      match($0, /^-[[:space:]]*parallel:[[:space:]]*[0-9]+/)
      print "- parallel: " ENVIRON["LPP_N"] substr($0, RLENGTH + 1); d = 1; next }
    { print }' "$1"
}

lanes_parallel_set() {
  local rf="" n="" cmd="" via="" wait="${LOOMWRIGHT_LANES_PARALLEL_LOCK_WAIT_S:-60}" v root run d0 t0 out rc effect line ts woke w
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --lanes) [ "$#" -ge 2 ] || { _lanes_pp_usage; return 2; }; n="$2"; shift 2 ;;
      --owner-command) [ "$#" -ge 2 ] || { _lanes_pp_usage; return 2; }; cmd="$2"; shift 2 ;;
      --via) [ "$#" -ge 2 ] || { _lanes_pp_usage; return 2; }; via="$2"; shift 2 ;;
      --lock-wait) [ "$#" -ge 2 ] || { _lanes_pp_usage; return 2; }; wait="$2"; shift 2 ;;
      -*) _lanes_pp_usage; return 2 ;;
      *) [ -z "$rf" ] || { _lanes_pp_usage; return 2; }; rf="$1"; shift ;;
    esac
  done
  [ -n "$rf" ] && [ -n "$n" ] || { _lanes_pp_usage; return 2; }
  case "$wait" in ''|*[!0-9]*) _lanes_pp_usage; return 2 ;; esac
  case "$via" in *[!A-Za-z0-9._-]*) _lanes_pp_usage; return 2 ;; esac
  if [ -z "$(printf '%s' "$cmd" | tr -d '[:space:]')" ]; then echo "lane-parallel: BLOCKED — no owner command — need the owner"; return 3; fi
  for v in LOOMWRIGHT_RUN_ID LOOMWRIGHT_LANE_RUN_KIND LOOMWRIGHT_UNATTENDED; do
    if [ -n "${!v:-}" ]; then
      _lanes_pp_refuse in_run "this process runs inside an /automate run or lane ($v is set); only the owner changes a run's lane count"; return 3
    fi
  done
  { [ -f "$rf" ] && bash "$HELPERS" is-run-file "$rf" >/dev/null 2>&1 && _lanes_parent_of "$rf"; } \
    || { _lanes_pp_refuse not_a_run_file "${LP_WHY:-not an /automate run file: $rf}"; return 3; }
  root="$LP_PRIMARY"; run="$LP_PARENT"; rf="$root/.supervisor/automate/$run.md"
  case "$n" in [2-9]|10) ;; *) _lanes_pp_refuse invalid_count "the lane count must be a whole number 2..10 (--parallel's bound; 1 is single-lane mode), got '$n'"; return 3 ;; esac
  _lanes_pp_check "$rf" || return 3
  if [ "$LPP_OLD" = "$n" ]; then echo "lane-parallel: unchanged — $run already runs $n lanes at once"; return 0; fi
  d0="$(_lanes_pp_digest "$rf")"
  t0="$(date +%s)"
  while :; do
    out="$(LOOMWRIGHT_HOLDER_PID=$$ bash "$RUN_LOCK" acquire --owner automate-lane-parallel --root "$root" 2>/dev/null </dev/null)"; rc=$?
    [ "$rc" = 0 ] && break
    if [ "$(( $(date +%s) - t0 ))" -ge "$wait" ]; then
      _lanes_pp_refuse run_busy "the run is busy (${out:-run lock held}) — nothing changed; try again in a moment"; return 3
    fi
    sleep 2
  done
  # under the lock: the checks once more when the run moved meanwhile; every return below releases it
  if [ "$(_lanes_pp_digest "$rf")" != "$d0" ]; then
    if ! _lanes_pp_check "$rf"; then bash "$RUN_LOCK" release --owner automate-lane-parallel --root "$root" >/dev/null 2>&1; return 3; fi
    if [ "$LPP_OLD" = "$n" ]; then
      bash "$RUN_LOCK" release --owner automate-lane-parallel --root "$root" >/dev/null 2>&1
      echo "lane-parallel: unchanged — $run already runs $n lanes at once"; return 0
    fi
  fi
  if ! w="$(_lanes_pp_rewrite "$rf" "$n" | bash "$HELPERS" runfile-write "$rf" 2>&1)"; then
    bash "$RUN_LOCK" release --owner automate-lane-parallel --root "$root" >/dev/null 2>&1
    _lanes_pp_refuse run_busy "the run file write was refused: $(printf '%s' "$w" | head -n 1) — nothing changed"; return 3
  fi
  if [ "$n" -gt "$LPP_OLD" ]; then effect="raised: up to $((n - LPP_OLD)) more lane(s) can start at the next fill"
  else effect="lowered: running lanes keep running; no new lane starts while $n or more lanes hold a slot"; fi
  ts="${LOOMWRIGHT_LANES_PARALLEL_NOW:-$(now_utc)}"
  line="$ts lane-parallel: $LPP_OLD → $n by owner${via:+ via $via} — $effect"
  bash "$HELPERS" progress-append "$rf" "$line" >/dev/null 2>&1 \
    || echo "lane-parallel: WARNING — the ## Progress line could not be appended to $rf" >&2
  bash "$RUN_LOCK" release --owner automate-lane-parallel --root "$root" >/dev/null 2>&1
  echo "lane-parallel: changed $run from $LPP_OLD to $n — $effect"
  if [ "$n" -gt "$LPP_OLD" ]; then
    woke="$(bash "${LOOMWRIGHT_LANES_PARALLEL_RESUMER:-$HERE/automate-auto-resume.sh}" fire "$rf" --trigger parallel_raised 2>/dev/null </dev/null | tail -n 1)"
    [ -z "$woke" ] || echo "lane-parallel: $woke"
  fi
  return 0
}
