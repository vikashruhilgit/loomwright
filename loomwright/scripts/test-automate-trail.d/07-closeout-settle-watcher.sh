# =============================================================================
# 07-closeout-settle-watcher — CW: the merge watcher hands closeout's output to closeout-settle, the ONE
# close-out leftover handler (automate-trail.d/closeout-settle.sh), with --record-marker and its own
# --cleanup (default ask). Every cases.tsv row of the shared fixture set (fixtures/closeout-leftover/) is
# built by make-state.sh and driven through the REAL watcher copy ($WATCH, beside the notify spies; the
# scripts are real, the gh is make-state's stub reading the PR MERGED): the same class and action as the
# helper suite and the other callers — cleaned under auto, else recorded (the marker) and named.
declare -F tat_part >/dev/null && [ -n "${TOP:-}" ] && [ -d "$TOP" ] || { echo "${BASH_SOURCE[0]##*/}: run via test-automate-trail.sh, never standalone (its fixtures need the suite's \$TOP)" >&2; exit 2; }
echo "== CW. merge watcher → closeout-settle (one leftover handler; --record-marker; --cleanup auto|ask) =="
CW_FX="$HERE/fixtures/closeout-leftover"
CW_T="$TOP/cw"; mkdir -p "$CW_T"; CW_N=0
CW_TAB=$'\t'
# cw_state <case> — a fresh case dir; evals make-state.sh's CL_* lines.
cw_state() {
  CW_N=$((CW_N + 1))
  local kv; kv="$(bash "$CW_FX/make-state.sh" "$1" "$CW_T/s$CW_N" 2>"$CW_T/ms.err")" || { no "CW make-state $1 failed: $(cat "$CW_T/ms.err")"; return 1; }
  eval "$kv"; CW_MK="$CL_ROOT/.supervisor/automate/$CL_RUN_ID.closeout-leftover"
}
# cw_watch <watcher> [flags…] — one MERGED poll of <watcher> on the case: closeout, settle, notify, exit.
cw_watch() {
  local w="$1"; shift
  spy_reset
  ( cd "$CL_ROOT" || exit 1; LOOMWRIGHT_GH_BIN="$CL_GH" LOOMWRIGHT_MERGE_WATCH_INTERVAL=0 LOOMWRIGHT_AUTO_RESUME_ARM=0 \
      bash "$w" "$CL_RF_REL" "$CL_ITEM" "$CL_PR" "$@" </dev/null 2>&1 )
}
cw_rows() { grep "^leftover$CW_TAB" "$1" 2>/dev/null || true; }
# cw_row_class <class> <n> — cases.tsv's class for row <n>: one value for every row, or a comma list per row
cw_row_class() { printf '%s\n' "$1" | awk -F, -v i="$2" '{ print (NF > 1 ? $i : $1) }'; }
# cw_sum <rows> — what a settle cleanup of those leftover rows could touch: the PR head branch + its tip
# (a branch row), the linked worktrees (a worktree row), the local base tip (a sync row). Read BEFORE the
# watcher runs, so only state its closeout LEFT is compared — closeout's own completed steps (a
# `git pull --ff-only` sync, a tip == merged head branch delete) are outside it.
cw_sum() {
  case ",$1," in *,branch,*) git -C "$CL_ROOT" for-each-ref --format='%(refname) %(objectname)' "refs/heads/$CL_HEAD_REF" 2>/dev/null ;; esac
  case ",$1," in *,worktree,*) git -C "$CL_ROOT" worktree list --porcelain 2>/dev/null | grep '^worktree ' ;; esac
  case ",$1," in *,sync,*) git -C "$CL_ROOT" rev-parse -q --verify refs/heads/main 2>/dev/null ;; esac
}
cw_progress_left() { grep -F "merge-watch: closeout leftover for $CL_PR: " "$CL_RF" 2>/dev/null | tail -n 1; }

# --- CW0 static: the watcher's one seam is closeout-settle (AC1, AC6) ---------------------------------------
CW_SRC="$HERE/automate-merge-watch.sh"
grep -q 'closeout-settle "\$rf_abs" "\$item" --pr "\$pr_url" --cleanup "\$cleanup" --record-marker' "$CW_SRC" \
  && ! grep -q 'closeout-classify' < <(grep -v '^[[:space:]]*#' "$CW_SRC") \
  && ok "CW0a the watcher pipes closeout to closeout-settle … --cleanup \"\$cleanup\" --record-marker and never runs closeout-classify itself" \
  || no "CW0a the watcher's settle call is missing, or it still runs closeout-classify"
# the settle child carries the same holder pin as the closeout child (the run lock names the settle process)
[ "$(grep -c "bash -c 'LOOMWRIGHT_HOLDER_PID=\$\$; export LOOMWRIGHT_HOLDER_PID; exec env \"\$@\"' _" "$CW_SRC" | tr -d ' ')" = 2 ] \
  && ok "CW0b both the closeout child and the closeout-settle child run under the holder pin" || no "CW0b the holder pin is not on both children"

# --- CW1 every cases.tsv row through the watcher, under --cleanup auto and under the default (ask) (AC5, AC6)
while IFS="$CW_TAB" read -r c_case c_rows c_class c_auto c_ask c_cmd; do
  case "$c_case" in ''|'#'*) continue ;; esac
  for mode in auto ask; do
    cw_state "$c_case" || continue
    before="$(cw_sum "$c_rows")"
    # ask is the watcher's default: the ask legs pass NO --cleanup flag at all
    if [ "$mode" = auto ]; then wout="$(cw_watch "$WATCH" --cleanup auto)"; else wout="$(cw_watch "$WATCH")"; fi
    want_act="$c_auto"; [ "$mode" = ask ] && want_act="$c_ask"
    done_ok=0; case "$wout" in *"merge-watch: closeout done"*) done_ok=1 ;; esac
    if [ "$want_act" = cleaned ]; then
      n_rows="$(printf '%s\n' "$c_rows" | tr ',' '\n' | grep -c .)"
      n_prog="$(grep -cE '^- [^ ]+ closeout: cleaned (branch|worktree|sync) ' "$CL_RF")"
      gone=1
      case ",$c_rows," in *,branch,*) git -C "$CL_ROOT" rev-parse -q --verify "refs/heads/$CL_HEAD_REF" >/dev/null && gone=0 ;; esac
      case ",$c_rows," in *,worktree,*) [ -d "$CL_WT" ] && gone=0 ;; esac
      case ",$c_rows," in *,sync,*) [ "$(git -C "$CL_ROOT" rev-parse main)" = "$(git -C "$CL_ROOT" rev-parse origin/main)" ] || gone=0 ;; esac
      if [ "$done_ok" = 1 ] && [ "$n_prog" = "$n_rows" ] && [ "$gone" = 1 ] && [ ! -e "$CW_MK" ] && [ -z "$(cw_progress_left)" ] \
         && grep -q "closeout ran for $CL_ITEM (run $CL_RUN_ID); cleaned " "$SPYLOG.webhook" 2>/dev/null; then
        ok "CW1 $c_case --cleanup $mode: $c_class ⇒ cleaned by the watcher ($n_rows 'closeout: cleaned' Progress line(s), no marker, the notify names it)"
      else
        no "CW1 $c_case --cleanup $mode: want cleaned — done=$done_ok prog=$n_prog/$n_rows gone=$gone marker=$([ -e "$CW_MK" ] && echo set || echo none) webhook=$(cat "$SPYLOG.webhook" 2>/dev/null | tr '\n' '|') out=$(printf '%s' "$wout" | tr '\n\t' '|~')"
      fi
    else
      rows="$(cw_rows "$CW_MK")"
      steps="$(printf '%s\n' "$rows" | cut -f5 | paste -sd, -)"
      cls_ok=1; ri=0
      while IFS= read -r r; do
        [ -n "$r" ] || continue
        ri=$((ri + 1))
        case "$(cw_row_class "$c_class" "$ri"):$(printf '%s' "$r" | cut -f7)" in safe:safe|"unsafe:unsafe — "?*) ;; *) cls_ok=0 ;; esac
      done <<EOF
$rows
EOF
      cmd1="$(printf '%s\n' "$rows" | head -n1 | cut -f8)"; cmd_ok=0
      # shellcheck disable=SC2254 # cases.tsv's command column is a glob
      case "$cmd1" in $c_cmd) cmd_ok=1 ;; esac
      pl="$(cw_progress_left)"; named=1
      for s in $(printf '%s\n' "$c_rows" | tr ',' ' '); do case "$pl" in *"$s — "*) ;; *) named=0 ;; esac; done
      # the marker is named by its repo-relative path: the run file is pushed to the metadata branch, whose scrub
      # refuses an absolute home path (home_path) — runs automate-2026-12-17-202218 L1, L2, L4 stuck on it
      case "$pl" in *"; marker written — .supervisor/automate/$CL_RUN_ID.closeout-leftover") ;; *) named=0 ;; esac
      case "$pl" in *"$CL_ROOT"*|*"$(cd "$CL_ROOT" && pwd -P)"*) named=0 ;; esac
      if [ "$done_ok" = 1 ] && [ "$steps" = "$c_rows" ] && [ "$cls_ok" = 1 ] && [ "$cmd_ok" = 1 ] && [ "$named" = 1 ] \
         && [ "$(cw_sum "$c_rows")" = "$before" ] && ! grep -q 'closeout: cleaned' "$CL_RF" \
         && grep -q "closeout ran for $CL_ITEM (run $CL_RUN_ID); close-out leftover: " "$SPYLOG.webhook" 2>/dev/null; then
        ok "CW1 $c_case --cleanup $mode: rows $steps, class $c_class ⇒ recorded (marker rows = settle's, nothing cleaned; one Progress line + the notify name every row)"
      else
        no "CW1 $c_case --cleanup $mode: want recorded $c_rows/$c_class/'$c_cmd' — done=$done_ok steps=$steps cls_ok=$cls_ok cmd='$cmd1' named=$named state=$([ "$(cw_sum "$c_rows")" = "$before" ] && echo same || echo changed) progress='$pl' webhook=$(cat "$SPYLOG.webhook" 2>/dev/null | tr '\n' '|')"
      fi
    fi
  done
done < "$CW_FX/cases.tsv"

# --- CW2 --cleanup values: an invalid value is ask; a valueless --cleanup is ask (AC6) -----------------------
for cw_v in bogus ""; do
  cw_state stale-branch || continue
  if [ -n "$cw_v" ]; then wout="$(cw_watch "$WATCH" --cleanup "$cw_v")"; else wout="$(cw_watch "$WATCH" --cleanup)"; fi
  if git -C "$CL_ROOT" rev-parse -q --verify "refs/heads/$CL_HEAD_REF" >/dev/null && [ "$(cw_rows "$CW_MK" | cut -f7)" = safe ] \
     && ! grep -q 'closeout: cleaned' "$CL_RF"; then
    ok "CW2 --cleanup '${cw_v:-<no value>}' reads ask: the safe branch is kept and recorded, nothing cleaned"
  else
    no "CW2 --cleanup '${cw_v:-<no value>}': $(printf '%s' "$wout" | tr '\n\t' '|~')"
  fi
done

# --- CW3 ## Current not done after closeout: no marker, and the leftover is still named (AC4b, AC6) ---------
cw_state stale-branch && {
  # ## Current names another item, so closeout reconciles nothing: settle may not write the marker.
  sed 's#^- item: [^|]* |#- item: .supervisor/requirements/f/99-other.md |#' "$CL_RF" > "$CW_T/rf.tmp" && mv "$CW_T/rf.tmp" "$CL_RF"
  wout="$(cw_watch "$WATCH")"
  pl="$(cw_progress_left)"
  case "$pl" in
    *"branch — "*"[safe] would run: git branch -D $CL_HEAD_REF; marker not written — ## Current not done (the next closeout retries)")
      [ ! -e "$CW_MK" ] && ok "CW3 ## Current not done: no marker, the Progress line still names the leftover and says why it was not recorded" \
        || no "CW3 a marker was written while ## Current was not done" ;;
    *) no "CW3 Progress line: '$pl' :: $(printf '%s' "$wout" | tr '\n\t' '|~')" ;;
  esac
}

# --- CW5 no machine path in the pushed run file -------------------------------------------------------------
# The watcher's leftover ## Progress line lands in the run file, which meta-sync pushes and scrubs: an absolute
# path under the owner's home (`/Users/<u>/…`) is refused (home_path), so the lane's metadata push fails and
# lane-remove refuses the lane (run automate-2026-12-17-202218: L1, L2 and L4 all carried
# `marker written — /Users/<u>/studio-work/loomwright-lanes/…/<run>-L1.closeout-leftover`). Every path in that
# line is written relative to the repo root, and one outside it (a sibling worktree) under HOME as `~/…`.
cw_state dirty-worktree && {
  cw_home="$(cd "$CW_T" && pwd -P)"
  wout="$(HOME="$cw_home" cw_watch "$WATCH")"
  pl="$(cw_progress_left)"
  case "$pl" in
    *"$cw_home"*|*"$CW_T"*|*"$(cd "$CL_ROOT" && pwd -P)"*) no "CW5 the leftover Progress line still carries a machine path: '$pl'" ;;
    *"marker written — .supervisor/automate/$CL_RUN_ID.closeout-leftover"*"~/"*|*"~/"*"marker written — .supervisor/automate/$CL_RUN_ID.closeout-leftover"*)
      ok "CW5 the leftover Progress line names the marker repo-relative and the sibling worktree as ~/…, no absolute path" ;;
    *) no "CW5 Progress line: '$pl' :: $(printf '%s' "$wout" | tr '\n\t' '|~')" ;;
  esac
  # the marker itself is local (not *.md, never pushed): it keeps settle's absolute salvage command
  case "$(cw_rows "$CW_MK" | head -n1 | cut -f8)" in /*|*" /"*) ok "CW5b … the local marker keeps the absolute salvage command" ;;
    *) no "CW5b marker row: $(cw_rows "$CW_MK" | head -n1 | tr '\t' '~')" ;; esac
}

# --- CW4 mutation control (Pin mutations: delete --record-marker in automate-merge-watch.sh) ----------------
# Without --record-marker the unsafe leftover is never recorded, so CW1's unpushed-branch leg would go red.
CWM="$CW_T/mut"; mkdir -p "$CWM"
cp "$SPYD/notify-desktop.sh" "$SPYD/send-webhook.sh" "$CWM/"
sed 's/ --cleanup "\$cleanup" --record-marker 2>/ --cleanup "$cleanup" 2>/' "$WATCH" > "$CWM/automate-merge-watch.sh"
for f in "$SPYD"/*.sh "$SPYD"/*.py; do b="$(basename "$f")"; [ -e "$CWM/$b" ] || ln -s "$f" "$CWM/$b"; done
for d in automate-helpers.d automate-trail.d setup-memory.d meta-sync.d automate-lanes.d; do ln -s "$SPYD/$d" "$CWM/$d"; done
ln -s "$SPYD/automate-helpers.real.sh" "$CWM/automate-helpers.real.sh" 2>/dev/null
if cmp -s "$WATCH" "$CWM/automate-merge-watch.sh" || ! bash -n "$CWM/automate-merge-watch.sh"; then
  no "CW4 mutant: the watcher's --record-marker was not found (identical / bash -n)"
else
  cw_state unpushed-branch && {
    wout="$(cw_watch "$CWM/automate-merge-watch.sh")"
    [ ! -e "$CW_MK" ] && case "$wout" in *"merge-watch: closeout done"*) true ;; *) false ;; esac \
      && ok "CW4 mutation control: with --record-marker deleted the unsafe branch is not recorded (CW1 unpushed-branch would fail)" \
      || no "CW4 mutation control: the mutant still recorded a marker, or did not run: $(printf '%s' "$wout" | tr '\n\t' '|~')"
  }
fi
rm -rf "$CW_T"
