# test-automate-next-step.d/22-closeout-settle.sh — part of test-automate-next-step.sh (TNS_PARTS / TNS_GROUPS /
# its `pg_want 22-closeout-settle` line): every sequential close-out caller hands its `closeout` output to the ONE
# leftover handler, `automate-helpers.sh closeout-settle`, and the leftover gate shows settle's class and command.
# Sourced by the runner (its setup, helpers and counters); run directly it re-enters the runner for this part alone.
if [ "${BASH_SOURCE[0]}" = "$0" ]; then
  exec "${BASH:-bash}" "$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)/test-automate-next-step.sh" --part 22-closeout-settle
fi
#
# CS1–CS6 — one leg per driver seam, each green on the real driver and red on a driver copy whose seam calls
#   `bash "$H" <runfile> …` instead of `bash "$H" closeout-settle <runfile> …` (cs_mut, gated: the edit lands
#   inside that function, the copy differs and passes bash -n):
#   CS1 ns_sync            SYNC: the fixed closeout output's `stamp` leftover ⇒ the AUT-LEFTOVER question names
#                          `[unsafe — the requirement is not stamped done] to salvage: bash automate-helpers.sh
#                          closeout …`, Keep and continue / Stop only (closeout-leftover-gate-non-interactive)
#   CS2 ns_reconcile_merged RECONCILE's merged close-out: the same row, the same question (reconcile-closeout-merged)
#   CS3 ns_superseded      the superseded-by-merge close-out, --non-interactive: the closeout_leftover park line
#                          carries the class and the salvage command (drain-superseded-by-merge)
#   CS4 ns_merge_closeout  `--merge-parked` on a MERGED PR (13-merge-parked-lib's spy: closeout prints one unknown
#                          line) ⇒ the question names `[unsafe — an unclassified close-out leftover] to salvage:`
#   CS5 ns_leftover        the gate's Clean up now re-run (closeout + `closeout-settle --cleanup auto`) on the
#                          shared fixture's stale-branch case: the branch is deleted, one `closeout: cleaned branch`
#                          Progress line, the gate goes on to CHECK OFF (no second ask)
#   CS6 ns_reconcile_marker a `## Current` item at done with a `<run_id>.closeout-leftover` marker: RECONCILE
#                          re-settles it (--record-marker) and asks ONCE; Keep and continue removes the marker,
#                          Stop parks closeout_leftover and keeps it; no marker ⇒ no ask
# CS7 (AC5) — every row of the shared fixture set fixtures/closeout-leftover/cases.tsv (make-state.sh builds the
#   state; the REAL closeout and closeout-settle run through the driver's SYNC): the AUT-LEFTOVER ask names each
#   leftover step of the row with its class, the first question's command matches the row's glob, Clean up now is
#   offered iff the class is safe; then the row's own action — `auto: cleaned` ⇒ Clean up now on each safe row and
#   Keep and continue on the rest cleans ONLY the safe rows (one `closeout: cleaned` Progress line each, that git
#   state cleaned, every kept row's state untouched, no second ask); `kept` ⇒ cant_ask parks closeout_leftover with
#   one line per row carrying the class and the command (nothing cleaned).
# CS8 — the owner's Keep wins over a same-close-out Clean up now: clean-worktree under ask, answers [Clean up now
#   (the safe worktree row), Keep and continue (the branch row, presented unsafe — held by that worktree)] ⇒ the
#   worktree is removed, feature/x still exists (the re-run's settle is `--only-step worktree`), no second ask.
# Honest limit: the merge watcher and lane-convert-ready drive the same cases in their own suites
# (test-automate-trail.sh, test-automate-lanes.sh); this part covers the sequential callers only.
echo "-- CS. closeout-settle: the sequential close-out callers (one leftover handler)"
. "$TNS_D/13-merge-parked-lib.sh"
CS_FXD="$HERE/fixtures/closeout-leftover"
CS_STAMP=' [unsafe — the requirement is not stamped done] to salvage: bash automate-helpers.sh closeout '
CS_UNK=' [unsafe — an unclassified close-out leftover] to salvage: bash automate-helpers.sh closeout '

# cs_mut <name> <function> — a driver copy beside symlinks to every other scripts/ entry whose <function> calls
# `bash "$H" <args>` in place of its first `bash "$H" closeout-settle <args>`; prints its path
cs_mut() {
  local d="$WORK/mut-cs-$1" e _ln=()
  rm -rf "$d"; mkdir -p "$d"
  for e in "$HERE"/*; do [ "$e" = "$DRIVER" ] || _ln+=("$e"); done; ln -s "${_ln[@]}" "$d/"
  CS_F="$2" awk 'BEGIN { f = ENVIRON["CS_F"] } index($0, f "() {") == 1 { s = 1 }
    s && !x && index($0, "bash \"$H\" closeout-settle ") { sub(/bash "\$H" closeout-settle /, "bash \"$H\" "); x = 1 }
    s && /^\}/ { s = 0 } { print }' "$DRIVER" > "$d/automate-next-step.sh"
  [ -s "$d/automate-next-step.sh" ] && ! cmp -s "$DRIVER" "$d/automate-next-step.sh" && bash -n "$d/automate-next-step.sh" 2>/dev/null \
    || { echo "cs_mut $1: mutant gates failed" >&2; return 1; }
  [ "$(diff "$DRIVER" "$d/automate-next-step.sh" | grep -c '^>')" = 1 ] || { echo "cs_mut $1: not exactly one line changed" >&2; return 1; }
  echo "$d/automate-next-step.sh"
}
cs_seams() { printf '%s\n' "$@" > "$CASE_DIR/seams.cs"; }
cs_q_all() { printf '%s' "$NC_OUT" | jq -e --arg t "$1" '.do == "ask" and .gate == "AUT-LEFTOVER"
    and all(.questions[]; .options == ["Keep and continue","Stop"] and (.question | contains($t)))' >/dev/null 2>&1; }

leg_cs1_sync() {
  local drv="$1"
  new_scratch "$FIX/closeout-leftover-gate-non-interactive" || { LEG_MSG="scratch"; return 1; }
  cs_seams "NEXT_STEP_FROM=sync" "NEXT_STEP_CLOSEOUT_OUT=$CASE_ROOT/closeout.out"
  p_seamed "$CASE_DIR/seams.cs" "$drv" --session-id "$P_SID"
  [ "$NC_RC" = 0 ] && cs_q_all "stamp — skipped — no done brief$CS_STAMP" \
    || { LEG_MSG="sync: not the classed AUT-LEFTOVER ask: exit $NC_RC '${NC_OUT:0:240}' ${NC_ERR:0:160}"; return 1; }
}
leg_cs2_reconcile() {
  local drv="$1"
  new_scratch "$FIX/reconcile-closeout-merged" || { LEG_MSG="scratch"; return 1; }
  printf 'closeout: skipped — no done brief\n' > "$CASE_DIR/co.out"
  cs_seams "NEXT_STEP_FROM=reconcile" "NEXT_STEP_CLOSEOUT_OUT=$CASE_DIR/co.out"
  p_seamed "$CASE_DIR/seams.cs" "$drv" --session-id "$P_SID"
  [ "$NC_RC" = 0 ] && cs_q_all "stamp — skipped — no done brief$CS_STAMP" \
    || { LEG_MSG="reconcile: not the classed AUT-LEFTOVER ask: exit $NC_RC '${NC_OUT:0:240}' ${NC_ERR:0:160}"; return 1; }
}
leg_cs3_superseded() {
  local drv="$1"
  new_scratch "$FIX/drain-superseded-by-merge" || { LEG_MSG="scratch"; return 1; }
  printf 'closeout: skipped — no done brief\n' > "$CASE_DIR/co.out"
  cs_seams "NEXT_STEP_FROM=drain-result" "NEXT_STEP_CLOSEOUT_OUT=$CASE_DIR/co.out"
  p_seamed "$CASE_DIR/seams.cs" "$drv" --session-id bec3aeba-75d5-447b-9d54-88f8a6d4593c --non-interactive --result '{"no_terminal_block":true}'
  [ "$NC_RC" = 0 ] && printf '%s' "$NC_OUT" | jq -e '.do == "park" and .pause_reason == "closeout_leftover"' >/dev/null 2>&1 \
    && grep -qF -- " closeout leftover: $CASE_RUN stamp skipped — no done brief$CS_STAMP" "$CASE_RF" \
    || { LEG_MSG="superseded: not the classed closeout_leftover park: exit $NC_RC '${NC_OUT:0:200}' ${NC_ERR:0:160}"; return 1; }
}
leg_cs4_merge_closeout() {
  local drv; drv="$(mp_spy "$1")" && mp_new || { LEG_MSG="scratch"; return 1; }
  mp_gh "$MP_HEAD" MERGED '[]' '[]' 0
  mp_seam MP_CLOSEOUT_LEFTOVER=1
  mp_call "$drv"
  [ "$MP_RC" = 0 ] && mp_j --arg t "bogus — left behind$CS_UNK" '.do == "ask" and .gate == "AUT-LEFTOVER" and .options == ["Keep and continue","Stop"]
      and (.question | contains($t))' && [ "$(mp_n '^helper closeout ')" = 1 ] \
    || { mp_fail "merge-closeout: not the classed AUT-LEFTOVER ask"; return 1; }
}
# cs_case <case> — a shared-fixture case (make-state.sh) set up as this suite's case sandbox: CASE_ROOT is its
# primary clone, CASE_RF its run file, and its stub gh is the first `gh` on the case's PATH
cs_case() {
  local cw kv
  cw="$(mktemp -d "$WORK/case.XXXXXX")" || return 1
  kv="$(bash "$CS_FXD/make-state.sh" "$1" "$cw/state" 2>"$cw/ms.err")" || { LEG_MSG="make-state $1: $(head -c 200 "$cw/ms.err")"; return 1; }
  eval "$kv"
  CASE_DIR="$cw"; CASE_ROOT="$CL_ROOT"; CASE_RF="$CL_RF"; CASE_RUN="$CL_RUN_ID"; CASE_BIN="$cw/bin"; CASE_HOME="$cw/home"
  CASE_ROOT_P="$CASE_ROOT"; CASE_DIR_P="$(cd "$cw" && pwd -P)"; CASE_GH="$cw/gh.table"; : > "$CASE_GH"; : > "$cw/rec.log"
  mkdir -p "$CASE_BIN" "$CASE_HOME" || return 1
  ln -s "$CL_GH" "$CASE_BIN/gh"
  printf '%s' "$REC_BODY" > "$CASE_BIN/rec"; chmod +x "$CASE_BIN/rec"
  printf '%s' "$REQ_SAME_BODY" > "$CASE_BIN/req-same"; chmod +x "$CASE_BIN/req-same"
}
# the leftover state a Clean up now cleaned is gone: the PR head branch, the worktree, the base synced
cs_gone() { # <rows csv>
  case ",$1," in *,branch,*) ! git -C "$CL_ROOT" rev-parse -q --verify "refs/heads/$CL_HEAD_REF" >/dev/null || return 1 ;; esac
  case ",$1," in *,worktree,*) [ ! -d "$CL_WT" ] || return 1 ;; esac
  case ",$1," in *,sync,*) [ "$(git -C "$CL_ROOT" rev-parse main)" = "$(git -C "$CL_ROOT" rev-parse origin/main)" ] || return 1 ;; esac
  return 0
}
leg_cs5_cleanup() {
  local drv="$1"
  cs_case stale-branch || return 1
  cs_seams "NEXT_STEP_FROM=sync"
  p_seamed "$CASE_DIR/seams.cs" "$drv" --session-id "$P_SID"
  [ "$NC_RC" = 0 ] && printf '%s' "$NC_OUT" | jq -e '.do == "ask" and .gate == "AUT-LEFTOVER" and .options == ["Clean up now","Keep and continue","Stop"]
      and (.question | endswith(" [safe] would run: git branch -D feature/x"))' >/dev/null 2>&1 \
    || { LEG_MSG="cleanup: not the safe AUT-LEFTOVER ask: exit $NC_RC '${NC_OUT:0:240}' ${NC_ERR:0:160}"; return 1; }
  cs_seams "NEXT_STEP_UNTIL=checkoff"
  p_seamed "$CASE_DIR/seams.cs" "$drv" --session-id "$P_SID" --result '{"answers":["Clean up now"]}'
  [ "$NC_RC" = 0 ] && [ -z "$NC_OUT" ] && cs_gone branch \
    && [ "$(grep -cE '^- [^ ]+ closeout: cleaned branch feature/x — ' "$CASE_RF")" = 1 ] && grep -qxF -- "- [x] $CL_ITEM" "$CASE_RF" \
    || { LEG_MSG="cleanup: Clean up now did not clean the safe branch and go on to CHECK OFF: exit $NC_RC '${NC_OUT:0:200}' ${NC_ERR:0:200}"; return 1; }
}
leg_cs6_marker() {
  local drv="$1" mk ans
  for ans in "Keep and continue" Stop none; do
    new_scratch "$FIX/reconcile-closeout-merged" || { LEG_MSG="scratch"; return 1; }
    sed 's/^\(- item: .*\) | status: awaiting_merge | /\1 | status: done | /' "$CASE_RF" > "$CASE_RF.t" && mv "$CASE_RF.t" "$CASE_RF"
    grep -q '^- item: .* | status: done | ' "$CASE_RF" || { LEG_MSG="marker: ## Current not set done"; return 1; }
    mk="$CASE_ROOT/.supervisor/automate/$CASE_RUN.closeout-leftover"
    [ "$ans" = none ] || printf 'stamp x — recorded by the watcher\n' > "$mk"
    printf 'closeout: skipped — no done brief\n' > "$CASE_DIR/co.out"
    if [ "$ans" = none ]; then
      cs_seams "NEXT_STEP_FROM=reconcile" "NEXT_STEP_UNTIL=reconcile" "NEXT_STEP_CLOSEOUT_OUT=$CASE_DIR/co.out"
      p_seamed "$CASE_DIR/seams.cs" "$drv" --session-id "$P_SID"
      [ "$NC_RC" = 0 ] && [ -z "$NC_OUT" ] && grep -qE 'stopped after reconcile .* next: (trail-gate|reconcile-status)' <<<"$NC_ERR" && [ ! -e "$mk" ] \
        || { LEG_MSG="marker: no marker, yet RECONCILE did not go straight on: exit $NC_RC '${NC_OUT:0:200}' ${NC_ERR:0:200}"; return 1; }
      continue
    fi
    cs_seams "NEXT_STEP_FROM=reconcile" "NEXT_STEP_CLOSEOUT_OUT=$CASE_DIR/co.out"
    p_seamed "$CASE_DIR/seams.cs" "$drv" --session-id "$P_SID"
    [ "$NC_RC" = 0 ] && cs_q_all "stamp — skipped — no done brief$CS_STAMP" && [ "$(sed -n 1p "$mk")" != 'stamp x — recorded by the watcher' ] \
      || { LEG_MSG="marker: RECONCILE did not re-settle the marked item (one classed ask, the marker rewritten): exit $NC_RC '${NC_OUT:0:240}' ${NC_ERR:0:160}"; return 1; }
    cs_seams "NEXT_STEP_UNTIL=trail-gate"
    p_seamed "$CASE_DIR/seams.cs" "$drv" --session-id "$P_SID" --result "$(jq -cn --arg a "$ans" '{answers: [$a]}')"
    if [ "$ans" = Stop ]; then
      [ "$NC_RC" = 0 ] && printf '%s' "$NC_OUT" | jq -e '.do == "park" and .pause_reason == "closeout_leftover"' >/dev/null 2>&1 && [ -f "$mk" ] \
        || { LEG_MSG="marker: Stop is not the closeout_leftover park keeping the marker: exit $NC_RC '${NC_OUT:0:200}'"; return 1; }
    else
      [ "$NC_RC" = 0 ] && [ -z "$NC_OUT" ] && [ ! -e "$mk" ] && grep -qF " closeout leftover kept: $CASE_RUN stamp skipped — no done brief" "$CASE_RF" \
        || { LEG_MSG="marker: Keep and continue did not remove the marker and go on: exit $NC_RC '${NC_OUT:0:200}' marker $( [ -e "$mk" ] && echo kept || echo gone)"; return 1; }
    fi
  done
}

CS_LEGS="cs1:ns_sync:leg_cs1_sync cs2:ns_reconcile_merged:leg_cs2_reconcile cs3:ns_superseded:leg_cs3_superseded
cs4:ns_merge_closeout:leg_cs4_merge_closeout cs5:ns_leftover:leg_cs5_cleanup cs6:ns_reconcile_marker:leg_cs6_marker"
for cs_l in $CS_LEGS; do
  cs_n="${cs_l%%:*}"; cs_r="${cs_l#*:}"; cs_fn="${cs_r%%:*}"; cs_leg="${cs_r#*:}"
  LEG_MSG=""
  if "$cs_leg" "$DRIVER"; then ok "$(printf '%s' "$cs_n" | tr a-z A-Z): $cs_fn pipes its closeout to closeout-settle; the gate shows its class and command"
  else no "$(printf '%s' "$cs_n" | tr a-z A-Z) ($cs_fn): $LEG_MSG"; fi
  if cs_m="$(cs_mut "$cs_n" "$cs_fn")"; then
    LEG_MSG=""
    if "$cs_leg" "$cs_m"; then no "$(printf '%s' "$cs_n" | tr a-z A-Z) mutant: $cs_fn without its closeout-settle call stayed green"
    else ok "$(printf '%s' "$cs_n" | tr a-z A-Z) mutant: $cs_fn without its closeout-settle call ⇒ red (${LEG_MSG:0:120})"; fi
  else no "$(printf '%s' "$cs_n" | tr a-z A-Z) mutant: not built"; fi
done

# CS7 (AC5) — the shared fixture set through sequential SYNC. cases.tsv's class is one value for every row or a
# comma list, one per row; each question carries its own row's class, and Clean up now only on a safe row.
cs_row_class() { printf '%s\n' "$1" | awk -F, -v i="$2" '{ print (NF > 1 ? $i : $1) }'; }
while IFS="$(printf '\t')" read -r c_case c_rows c_class c_auto c_ask c_cmd; do
  case "$c_case" in ''|'#'*) continue ;; esac
  LEG_MSG=""
  cs_case "$c_case" || { no "CS7 $c_case: ${LEG_MSG:-case not built}"; continue; }
  cs_seams "NEXT_STEP_FROM=sync"
  p_seamed "$CASE_DIR/seams.cs" "$DRIVER" --session-id "$P_SID"
  n_rows="$(printf '%s\n' "$c_rows" | tr ',' '\n' | grep -c .)"
  cls_json="$(ci=0; while [ "$ci" -lt "$n_rows" ]; do ci=$((ci + 1)); cs_row_class "$c_class" "$ci"; done | jq -Rsc 'split("\n") | map(select(length > 0))')"
  steps="$(printf '%s' "$NC_OUT" | jq -r '[.questions[]?.question | capture("^Close-out left something behind: [^ ]+ (?<s>[^ ]+) — ").s] | join(",")' 2>/dev/null)"
  first_cmd="$(printf '%s' "$NC_OUT" | jq -r '.question // ""' | sed -E 's/.*\] (would run|to salvage): //')"
  # shellcheck disable=SC2254
  case "$first_cmd" in $c_cmd) cmd_ok=1 ;; *) cmd_ok=0 ;; esac
  if [ "$NC_RC" = 0 ] && [ "$steps" = "$c_rows" ] && [ "$cmd_ok" = 1 ] \
     && printf '%s' "$NC_OUT" | jq -e --argjson c "$cls_json" '(.questions | length) == ($c | length) and all(range($c | length) as $i | {q: .questions[$i], c: $c[$i]};
          if .c == "safe" then (.q.question | contains(" [safe] would run: ")) and .q.options == ["Clean up now","Keep and continue","Stop"]
          else (.q.question | contains(" [unsafe — ")) and .q.options == ["Keep and continue","Stop"] end)' >/dev/null 2>&1; then
    ok "CS7 $c_case: SYNC asks AUT-LEFTOVER — rows $c_rows, $c_class, the first command matching cases.tsv's glob"
  else
    no "CS7 $c_case: want rows $c_rows ($c_class, command $c_cmd) — exit $NC_RC steps '$steps' command '$first_cmd' '${NC_OUT:0:300}' ${NC_ERR:0:160}"; continue
  fi
  if [ "$c_auto" = cleaned ]; then
    # Clean up now on every safe row, Keep and continue on the rest: the one re-run cleans ONLY the safe rows
    # (--only-step), so a kept row's state survives it
    cs_seams "NEXT_STEP_UNTIL=checkoff"
    p_seamed "$CASE_DIR/seams.cs" "$DRIVER" --session-id "$P_SID" --result "$(jq -cn --argjson c "$cls_json" '{answers: [$c[] | if . == "safe" then "Clean up now" else "Keep and continue" end]}')"
    n_cl="$(grep -cE '^- [^ ]+ closeout: cleaned (branch|worktree|sync) ' "$CASE_RF")"
    safe_rows="$(ci=0; printf '%s\n' "$c_rows" | tr ',' '\n' | while IFS= read -r cr; do ci=$((ci + 1)); [ "$(cs_row_class "$c_class" "$ci")" = safe ] && printf '%s\n' "$cr"; done | paste -sd, -)"
    n_safe="$(printf '%s\n' "$safe_rows" | tr ',' '\n' | grep -c .)"
    kept_ok=1
    case ",$c_rows,:,$safe_rows," in *,branch,*:*,branch,*) ;; *,branch,*:*) git -C "$CL_ROOT" rev-parse -q --verify "refs/heads/$CL_HEAD_REF" >/dev/null || kept_ok=0 ;; esac
    if [ "$NC_RC" = 0 ] && [ -z "$NC_OUT" ] && [ "$n_cl" = "$n_safe" ] && cs_gone "$safe_rows" && [ "$kept_ok" = 1 ]; then
      ok "CS7 $c_case: Clean up now cleaned the $n_safe safe row(s) ($safe_rows) only — one 'closeout: cleaned' line each, kept rows untouched, no second ask"
    else no "CS7 $c_case: Clean up now did not clean only the safe rows: exit $NC_RC cleaned-lines $n_cl/$n_safe kept_ok=$kept_ok '${NC_OUT:0:240}' ${NC_ERR:0:200}"; fi
  else
    ns_call "$DRIVER" --result '{"cant_ask":true}'
    pk="$(grep -F -- " closeout leftover: $CL_RUN_ID " "$CASE_RF")"
    n_pk="$(printf '%s\n' "$pk" | grep -c .)"
    n_cls="$(printf '%s\n' "$pk" | CS_C="$cls_json" awk '{ i++; c = ENVIRON["CS_C"]; gsub(/^\[|\]$|"/, "", c); n = split(c, a, ",")
      w = (a[i] == "safe") ? " [safe] would run: " : " [unsafe — "; if (index($0, w)) k++ } END { print k + 0 }')"
    if [ "$NC_RC" = 0 ] && printf '%s' "$NC_OUT" | jq -e '.do == "park" and .pause_reason == "closeout_leftover"' >/dev/null 2>&1 \
       && [ "$n_pk" = "$n_rows" ] && [ "$n_cls" = "$n_rows" ] && ! grep -q ' closeout: cleaned ' "$CASE_RF"; then
      ok "CS7 $c_case: kept — cant_ask parks closeout_leftover, $n_rows line(s) carrying the class and command, nothing cleaned"
    else no "CS7 $c_case: not the classed park: exit $NC_RC lines $n_pk/$n_rows classed $n_cls '${NC_OUT:0:200}'"; fi
  fi
done < "$CS_FXD/cases.tsv"

# CS8 — Clean up now on the worktree row, Keep and continue on the branch row of the SAME close-out
LEG_MSG=""
if cs_case clean-worktree; then
  cs_seams "NEXT_STEP_FROM=sync"
  p_seamed "$CASE_DIR/seams.cs" "$DRIVER" --session-id "$P_SID"
  cs_seams "NEXT_STEP_UNTIL=checkoff"
  p_seamed "$CASE_DIR/seams.cs" "$DRIVER" --session-id "$P_SID" --result '{"answers":["Clean up now","Keep and continue"]}'
  if [ "$NC_RC" = 0 ] && [ -z "$NC_OUT" ] && [ ! -d "$CL_WT" ] && git -C "$CL_ROOT" rev-parse -q --verify "refs/heads/$CL_HEAD_REF" >/dev/null \
     && [ "$(grep -cE '^- [^ ]+ closeout: cleaned worktree ' "$CASE_RF")" = 1 ] && ! grep -qE '^- [^ ]+ closeout: cleaned branch ' "$CASE_RF" \
     && grep -qF " closeout leftover kept: $CL_RUN_ID branch " "$CASE_RF"; then
    ok "CS8 clean-worktree [Clean up now, Keep and continue]: the worktree removed, feature/x kept (the owner's Keep wins), no second ask"
  else
    no "CS8 clean-worktree [Clean up now, Keep and continue]: exit $NC_RC wt=$([ -d "$CL_WT" ] && echo kept || echo gone) branch=$(git -C "$CL_ROOT" rev-parse -q --verify "refs/heads/$CL_HEAD_REF" >/dev/null && echo kept || echo gone) '${NC_OUT:0:200}' ${NC_ERR:0:200}"
  fi
else no "CS8 clean-worktree: ${LEG_MSG:-case not built}"; fi
