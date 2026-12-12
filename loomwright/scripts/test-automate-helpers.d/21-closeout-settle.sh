# =============================================================================
# CS. closeout-settle — the ONE close-out leftover handler (SETTLE_TABLE, --cleanup, --record-marker).
# Run alone (`bash <this file>`), this part re-runs the suite for itself and nothing else (see 01-config.sh).
if [ "${BASH_SOURCE[0]}" = "$0" ]; then exec bash "$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)/test-automate-helpers.sh" 21-closeout-settle; fi
echo "== CS. closeout-settle: one leftover handler — safe/unsafe from SETTLE_TABLE, auto cleans, ask cleans nothing =="
# Every leg builds a shared fixture case (fixtures/closeout-leftover/make-state.sh: a bare origin, the
# primary clone, a squash-merged PR and the case's git state, a stub gh) in mktemp, runs the REAL
# closeout (--no-trail) and pipes its output to the REAL closeout-settle — through the $H bundle, whose
# sibling automate-trail.sh sources the real automate-trail.d/ modules. Nothing reaches GitHub.
CS_FX="$HERE/fixtures/closeout-leftover"
CS_MOD="$HERE/automate-trail.d/closeout-settle.sh"
CS_T="$(mktemp -d)"; CS_T="$(cd "$CS_T" && pwd -P)"
CS_N=0
tab=$'\t'
# cs_state <case> — a fresh case dir; evals make-state.sh's CL_* lines and points LOOMWRIGHT_GH_BIN at its stub.
cs_state() {
  CS_N=$((CS_N + 1)); CS_D="$CS_T/s$CS_N"
  local kv; kv="$(bash "$CS_FX/make-state.sh" "$1" "$CS_D" 2>"$CS_T/ms.err")" || { no "CS make-state $1 failed: $(cat "$CS_T/ms.err")"; return 1; }
  eval "$kv"; export LOOMWRIGHT_GH_BIN="$CL_GH"
}
cs_closeout() { bash "$H" closeout "$CL_RF" "$CL_ITEM" "$CL_PR" --no-trail 2>/dev/null; }
cs_settle() { printf '%s\n' "$1" | bash "$H" closeout-settle "$CL_RF" "$CL_ITEM" "${@:2}" 2>/dev/null; }
cs_rows() { printf '%s\n' "$1" | grep "^leftover$tab" || true; }
# cl_row_class <class> <n> — cases.tsv's class for row <n>: one value for every row, or a comma list per row
cl_row_class() { printf '%s\n' "$1" | awk -F, -v i="$2" '{ print (NF > 1 ? $i : $1) }'; }
cs_state_sum() {  # the live git state a cleanup could touch: local branches + their tips, worktrees
  git -C "$CL_ROOT" for-each-ref --format='%(refname) %(objectname)' refs/heads 2>/dev/null
  git -C "$CL_ROOT" worktree list --porcelain 2>/dev/null | grep '^worktree '
}

# --- CS0 static: one table, one salvage gate, nothing pushed/merged/reset/stashed (AC2, AC7, AC8) ---
[ "$(grep -c '^SETTLE_TABLE=' "$CS_MOD")" = 1 ] && [ "$(grep -rc '^SETTLE_TABLE=' "$HERE/automate-trail.d" | awk -F: '{ s += $2 } END { print s }')" = 1 ] \
  && ok "CS0a SETTLE_TABLE is defined once, in automate-trail.d/closeout-settle.sh" || no "CS0a SETTLE_TABLE definitions: $(grep -rn '^SETTLE_TABLE=' "$HERE/automate-trail.d" | tr '\n' '|')"
cs_salv="$(grep -rn 'worktree-salvage.sh" "$wt" --reason "automate closeout"' "$HERE/automate-trail.d" | wc -l | tr -d ' ')"
[ "$cs_salv" = 1 ] && grep -q '^_co_wt_remove() {$' "$HERE/automate-trail.d/closeout.sh" \
  && grep -q 'if _co_wt_remove "\$wt"; then$' "$HERE/automate-trail.d/closeout.sh" && grep -q '_co_wt_remove "\$wt"; then _cs_cleaned' "$CS_MOD" \
  && ! grep -q 'git worktree remove "' "$CS_MOD" \
  && ok "CS0b one salvage gate: _co_wt_remove (closeout.sh) is the only salvage-then-remove; closeout 3a and settle both call it" \
  || no "CS0b salvage gate copies: $cs_salv salvage calls; _co_wt_remove callers: $(grep -rn '_co_wt_remove' "$HERE/automate-trail.d" | wc -l | tr -d ' ')"
# Every hit of the forbidden verbs is inside a double-quoted string (a printed salvage command): an odd
# number of `"` precedes it on its line. A comment hit, or a bare command, is a failure.
cs_bad="$(grep -nE 'gh pr merge|git push|git merge |git reset|git stash' "$CS_MOD" | awk '{
  l = $0; sub(/^[0-9]+:/, "", l); if (l ~ /^[ \t]*#/) { print; next }
  m = match(l, /gh pr merge|git push|git merge |git reset|git stash/); pre = substr(l, 1, m - 1)
  q = gsub(/"/, "", pre); if (q % 2 == 0) print }')"
[ -z "$cs_bad" ] && grep -qE 'git push origin' "$CS_MOD" \
  && ok "CS0c AC8: every push/merge/reset/stash text in closeout-settle.sh is a printed salvage string, never a command or comment" \
  || no "CS0c AC8 executed or commented forbidden verb: $cs_bad"
[ "$(grep -c 'closeout-classify' "$CS_MOD" | tr -d ' ')" -ge 1 ] && grep -q '"\$HERE/automate-helpers.sh" closeout-classify' "$CS_MOD" \
  && ok "CS0d settle reuses closeout-classify (CLOSEOUT_TABLE) for complete-vs-leftover" || no "CS0d settle does not call closeout-classify"

# --- CS1 every cases.tsv row, under --cleanup auto and under --cleanup ask (AC2, AC3, AC4, AC11) -------
while IFS="$tab" read -r c_case c_rows c_class c_auto c_ask c_cmd; do
  case "$c_case" in ''|'#'*) continue ;; esac
  for mode in auto ask; do
    cs_state "$c_case" || continue
    co="$(cs_closeout)"
    before="$(cs_state_sum)"
    ans="$(cs_settle "$co" --pr "$CL_PR" --cleanup "$mode")"
    want_act="$c_auto"; [ "$mode" = ask ] && want_act="$c_ask"
    if [ "$want_act" = cleaned ]; then
      n_rows="$(printf '%s\n' "$c_rows" | tr ',' '\n' | grep -c .)"
      n_out="$(printf '%s\n' "$ans" | grep -c '^closeout-settle: cleaned ')"
      n_prog="$(grep -cE '^- [^ ]+ closeout: cleaned (branch|worktree|sync) ' "$CL_RF")"
      gone=1
      case ",$c_rows," in *,branch,*) git -C "$CL_ROOT" rev-parse -q --verify "refs/heads/$CL_HEAD_REF" >/dev/null && gone=0 ;; esac
      case ",$c_rows," in *,worktree,*) [ -d "$CL_WT" ] && gone=0 ;; esac
      case ",$c_rows," in *,sync,*) [ "$(git -C "$CL_ROOT" rev-parse main)" = "$(git -C "$CL_ROOT" rev-parse origin/main)" ] || gone=0 ;; esac
      if [ "$(printf '%s\n' "$ans" | tail -n1)" = complete ] && [ -z "$(cs_rows "$ans")" ] && [ "$n_out" = "$n_rows" ] && [ "$n_prog" = "$n_rows" ] && [ "$gone" = 1 ]; then
        ok "CS1 $c_case --cleanup $mode: $c_class, cleaned ($n_rows row(s); one 'closeout: cleaned' Progress line each; ends complete)"
      else
        no "CS1 $c_case --cleanup $mode: want cleaned — out=$n_out prog=$n_prog/$n_rows gone=$gone ans=$(printf '%s' "$ans" | tr '\n\t' '|~')"
      fi
    else
      rows="$(cs_rows "$ans")"
      steps="$(printf '%s\n' "$rows" | cut -f5 | paste -sd, -)"
      cls_ok=1; ri=0
      while IFS= read -r r; do
        [ -n "$r" ] || continue
        ri=$((ri + 1)); k="$(printf '%s' "$r" | cut -f7)"
        case "$(cl_row_class "$c_class" "$ri"):$k" in safe:safe|"unsafe:unsafe — "?*) ;; *) cls_ok=0 ;; esac
      done <<EOF
$rows
EOF
      cmd1="$(printf '%s\n' "$rows" | head -n1 | cut -f8)"
      cmd_ok=0
      # shellcheck disable=SC2254 # cases.tsv's command column is a glob
      case "$cmd1" in $c_cmd) cmd_ok=1 ;; esac
      # columns 1–6 are closeout-classify's row byte for byte
      want6="$(printf '%s\n' "$co" | bash "$H" closeout-classify --run "$CL_RUN_ID" --item "$CL_ITEM" --pr "$CL_PR" 2>/dev/null | grep "^leftover$tab")"
      have6="$(printf '%s\n' "$rows" | cut -f1-6)"
      if [ "$steps" = "$c_rows" ] && [ "$cls_ok" = 1 ] && [ "$cmd_ok" = 1 ] && [ "$have6" = "$want6" ] \
         && [ "$(cs_state_sum)" = "$before" ] && ! grep -q '^closeout-settle: cleaned ' <<<"$ans" \
         && ! grep -q 'closeout: cleaned' "$CL_RF" && [ "$(printf '%s\n' "$ans" | tail -n1)" != complete ] \
         && [ "$(printf '%s\n' "$rows" | head -n1 | awk -F'\t' '{ print NF }')" = 8 ]; then
        ok "CS1 $c_case --cleanup $mode: rows $steps, class $c_class, kept (nothing cleaned; 8 columns, 1–6 = classify's; command '$cmd1')"
      else
        no "CS1 $c_case --cleanup $mode: want kept $c_rows/$c_class/'$c_cmd' — steps=$steps cls_ok=$cls_ok cmd='$cmd1' six=$([ "$have6" = "$want6" ] && echo same || echo differ) ans=$(printf '%s' "$ans" | tr '\n\t' '|~')"
      fi
    fi
  done
done < "$CS_FX/cases.tsv"

# --- CS2 --record-marker (AC4b): written only at ## Current done, removed on complete, never otherwise ---
cs_state stale-branch && {
  co="$(cs_closeout)"; MK="$CL_ROOT/.supervisor/automate/$CL_RUN_ID.closeout-leftover"
  ans="$(cs_settle "$co" --pr "$CL_PR" --record-marker)"
  l1="$(head -n1 "$MK" 2>/dev/null)"
  [ -f "$MK" ] && [ "$l1" = "branch $CL_HEAD_REF — safe, not cleaned under ask; to salvage: git branch -D $CL_HEAD_REF" ] \
    && [ "$(tail -n +2 "$MK")" = "$(cs_rows "$ans")" ] && grep -qxF "closeout-settle: marker written — $MK" <<<"$ans" \
    && ok "CS2a --record-marker at ## Current done (no --cleanup = ask): marker line 1 '<kind> <name> — safe, not cleaned under ask; to salvage: <command>', then the 8-column rows" \
    || no "CS2a marker: l1='$l1' ans=$(printf '%s' "$ans" | tr '\n\t' '|~')"
  ans="$(cs_settle "$(cs_closeout)" --pr "$CL_PR" --cleanup auto --record-marker)"
  [ ! -f "$MK" ] && grep -qxF "closeout-settle: marker removed — $MK" <<<"$ans" && [ "$(printf '%s\n' "$ans" | tail -n1)" = complete ] \
    && ok "CS2b a settle that ends complete removes the marker (complete stays the last line)" || no "CS2b marker not removed: $(printf '%s' "$ans" | tr '\n\t' '|~')"
}
cs_state unpushed-branch && {
  MK="$CL_ROOT/.supervisor/automate/$CL_RUN_ID.closeout-leftover"
  ans="$(cs_settle "$(cs_closeout)" --pr "$CL_PR" --cleanup auto --record-marker)"
  l1="$(head -n1 "$MK" 2>/dev/null)"
  case "$l1" in "branch $CL_HEAD_REF — tip "*" is not reachable from the merged head "*"; to salvage: git log --oneline "*"..$CL_HEAD_REF && git push origin $CL_HEAD_REF")
    [ "${#l1}" -le 200 ] && ok "CS2c an unsafe leftover under auto: marker line 1 names why and the salvage command (≤ 200 chars)" || no "CS2c line 1 over 200 chars" ;;
    *) no "CS2c marker line 1: '$l1'" ;; esac
}
cs_state stale-branch && {
  # ## Current still awaiting_merge (no closeout ran): nothing written, the reason printed.
  MK="$CL_ROOT/.supervisor/automate/$CL_RUN_ID.closeout-leftover"
  ans="$(cs_settle "closeout: skipped — no done brief" --pr "$CL_PR" --record-marker)"
  [ ! -f "$MK" ] && grep -qxF "closeout-settle: marker not written — ## Current not done (the next closeout retries)" <<<"$ans" \
    && ok "CS2d ## Current not done: no marker, 'marker not written — ## Current not done (the next closeout retries)'" || no "CS2d: $(printf '%s' "$ans" | tr '\n\t' '|~')"
}

# --- CS3 a live run-lock holder: run_lock_held passes through; nothing is cleaned under auto (AC3) -----
cs_state stale-branch && {
  held_in="closeout: skipped — run lock held by automate-pick:other (live pid 4242)"
  ans="$(cs_settle "$held_in" --pr "$CL_PR" --cleanup auto --record-marker)"
  want="$(printf '%s\n' "$held_in" | bash "$H" closeout-classify --run "$CL_RUN_ID" --item "$CL_ITEM" --pr "$CL_PR" 2>/dev/null)"
  [ "$ans" = "$want" ] && case "$want" in "run_lock_held$tab"*) true ;; *) false ;; esac \
    && ok "CS3a a run_lock_held row passes through unchanged (no complete, no marker line)" || no "CS3a: ans=$(printf '%s' "$ans" | tr '\n\t' '|~')"
  co="$(cs_closeout)"
  sleep 60 & cs_sp=$!
  ( cd "$CL_ROOT" || exit 1; LOOMWRIGHT_HOLDER_PID="$cs_sp" bash "$HERE/run-lock.sh" acquire --owner cs-test-holder >/dev/null 2>&1 )
  ans="$(cs_settle "$co" --pr "$CL_PR" --cleanup auto)"
  ( cd "$CL_ROOT" || exit 1; bash "$HERE/run-lock.sh" release --owner cs-test-holder >/dev/null 2>&1 )
  kill "$cs_sp" 2>/dev/null; wait "$cs_sp" 2>/dev/null
  git -C "$CL_ROOT" rev-parse -q --verify "refs/heads/$CL_HEAD_REF" >/dev/null && grep -q '^closeout-settle: not cleaned — run lock held' <<<"$ans" \
    && [ "$(cs_rows "$ans" | cut -f7)" = safe ] \
    && ok "CS3b --cleanup auto while a live process holds the run lock: nothing cleaned, the safe row printed" || no "CS3b: $(printf '%s' "$ans" | tr '\n\t' '|~')"
}

# --- CS4 fail CLOSED and the ask default (AC2, AC3) -------------------------------------------------------
cs_state stale-branch && {
  co="$(cs_closeout)"; before="$(cs_state_sum)"
  a1="$(cs_settle "$co" --cleanup auto)"
  case "$(cs_rows "$a1" | cut -f7)" in "unsafe — no --pr given"*) ok "CS4a no --pr ⇒ unsafe (fail closed), nothing cleaned" ;; *) no "CS4a: $(printf '%s' "$a1" | tr '\n\t' '|~')" ;; esac
  : > "$CL_GH_DIR/pr-view-fail"
  a2="$(cs_settle "$co" --pr "$CL_PR" --cleanup auto)"
  rm -f "$CL_GH_DIR/pr-view-fail"
  case "$(cs_rows "$a2" | cut -f7)" in "unsafe — gh pr view failed"*) ok "CS4b gh pr view failing ⇒ unsafe, nothing cleaned" ;; *) no "CS4b: $(printf '%s' "$a2" | tr '\n\t' '|~')" ;; esac
  a3="$(cs_settle "$co" --pr "$CL_PR" --cleanup yes)"; a4="$(cs_settle "$co" --pr "$CL_PR")"; a5="$(cs_settle "$co" --pr "$CL_PR" --cleanup --record-marker)"
  [ "$(cs_rows "$a3" | cut -f7)" = safe ] && [ "$(cs_rows "$a4" | cut -f7)" = safe ] && [ "$(cs_rows "$a5" | cut -f7)" = safe ] \
    && grep -q '^closeout-settle: marker ' <<<"$a5" && [ "$(cs_state_sum)" = "$before" ] \
    && ok "CS4c an invalid --cleanup, no --cleanup and a valueless --cleanup all read ask (nothing cleaned; the next flag is not swallowed)" \
    || no "CS4c: a3=$(printf '%s' "$a3" | tr '\n\t' '|~') a5=$(printf '%s' "$a5" | tr '\n\t' '|~')"
  a6="$(printf '' | bash "$H" closeout-settle 2>/dev/null)"
  case "$a6" in "leftover$tab-$tab-$tab-${tab}guard$tab"*"${tab}unsafe — "*) ok "CS4d no arguments ⇒ one guard row, unsafe" ;; *) no "CS4d: $a6" ;; esac
  a7="$(cs_settle "" --pr "$CL_PR" --cleanup auto)"
  case "$(cs_rows "$a7")" in "leftover$tab"*"${tab}none$tab"*"${tab}unsafe — "*) ok "CS4e no closeout: line in the input ⇒ the classify 'none' row, unsafe" ;; *) no "CS4e: $(printf '%s' "$a7" | tr '\n\t' '|~')" ;; esac
  a8="$(printf '%s\n' "$co" | bash "$H" closeout-settle "$CS_T/no-such-run.md" "$CL_ITEM" --pr "$CL_PR" --cleanup auto 2>/dev/null)"
  case "$(cs_rows "$a8" | cut -f7)" in "unsafe — run file not found"*) [ "$(cs_state_sum)" = "$before" ] && ok "CS4f a missing run file ⇒ every row unsafe, nothing cleaned" || no "CS4f cleaned with no run file" ;; *) no "CS4f: $(printf '%s' "$a8" | tr '\n\t' '|~')" ;; esac
}

# --- CS5 --only-step: --cleanup auto cleans ONLY the listed steps' rows (the rows an owner chose) ----------
cs_state clean-worktree && {
  co="$(cs_closeout)"
  a1="$(cs_settle "$co" --pr "$CL_PR" --cleanup auto --only-step worktree)"
  [ ! -d "$CL_WT" ] && git -C "$CL_ROOT" rev-parse -q --verify "refs/heads/$CL_HEAD_REF" >/dev/null \
    && [ "$(grep -c '^closeout-settle: cleaned worktree ' <<<"$a1" | tr -d ' ')" = 1 ] \
    && [ "$(cs_rows "$a1" | cut -f5,7 | tr '\t' ' ')" = "branch safe" ] && [ "$(printf '%s\n' "$a1" | tail -n 1)" != complete ] \
    && ok "CS5a --only-step worktree: the worktree removed, the branch (no holder now, safe) NOT cleaned and printed as a leftover" \
    || no "CS5a: $(printf '%s' "$a1" | tr '\n\t' '|~')"
}
cs_state stale-branch && {
  co="$(cs_closeout)"; before="$(cs_state_sum)"
  a1="$(cs_settle "$co" --pr "$CL_PR" --cleanup auto --only-step "")"
  [ "$(cs_state_sum)" = "$before" ] && [ "$(cs_rows "$a1" | cut -f7)" = safe ] \
    && ok "CS5b --only-step with an empty list cleans nothing" || no "CS5b: $(printf '%s' "$a1" | tr '\n\t' '|~')"
}
rm -rf "$CS_T"
