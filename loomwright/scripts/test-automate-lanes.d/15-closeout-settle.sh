declare -F tal_pgrep >/dev/null && [ -n "${T:-}" ] && [ -d "$T" ] || { echo "${BASH_SOURCE[0]##*/}: run via test-automate-lanes.sh, never standalone (its kills need the suite's \$T)" >&2; exit 2; }
# test-automate-lanes.d/15-closeout-settle.sh — sourced by test-automate-lanes.sh (group 6; reads only what
# 00-shared.sh sets: $SC the real scripts copy, $SB the bundle, $MUT).
#
# CL — lane-convert-ready hands its in-lane closeout to closeout-settle, the ONE close-out leftover handler
# (automate-trail.d/closeout-settle.sh), with --record-marker and its own --cleanup (default ask). Every
# cases.tsv row of the shared fixture set (fixtures/closeout-leftover/) is built by make-state.sh, turned into
# a lane clone (lane.json + the run file renamed `<parent>-L1.md`), and driven through the REAL
# lane-convert-ready (real helpers / trail; the suite's mode stub reads metadata mode off, so nothing is pushed; the gh is
# make-state's stub reading the PR MERGED): the same class and action as the helper suite, the merge watcher
# and the sequential SYNC — cleaned under --cleanup auto, else recorded in the marker and named in the last line.
echo "-- CL. lane-convert-ready → closeout-settle (one leftover handler; --record-marker; --cleanup auto|ask)"
CL_FX="$SC/fixtures/closeout-leftover"
CL_T="$T/cl"; mkdir -p "$CL_T"; CL_N=0
CL_TAB=$'\t'; CL_PARENT=automate-2026-12-12-000000; CL_LRUN="$CL_PARENT-L1"
# cl_lane <case> — a fresh make-state case turned into lane L1 of a coordinator dir of its own.
cl_lane() {
  CL_N=$((CL_N + 1)); local d="$CL_T/s$CL_N" kv
  kv="$(bash "$CL_FX/make-state.sh" "$1" "$d" 2>"$CL_T/ms.err")" || { bad "CL make-state $1 failed" "$(cat "$CL_T/ms.err")"; return 1; }
  eval "$kv"
  mkdir -p "$d/coord/.supervisor/automate"
  jq -n --arg r "$CL_LRUN" --arg p "$CL_PARENT" --arg c "$d/coord" '{lane: "L1", run_id: $r, parent_run_id: $p, primary: $c}' > "$CL_ROOT/.supervisor/lane.json"
  CL_LRF="$CL_ROOT/.supervisor/automate/$CL_LRUN.md"; mv "$CL_RF" "$CL_LRF"
  CL_MK="$CL_ROOT/.supervisor/automate/$CL_LRUN.closeout-leftover"
}
# cl_run <lanes script> [flags…] — lane-convert-ready on the case's lane: the real helpers / trail (closeout,
# closeout-settle, finalize-empty) behind its seams; the suite's mode stub reads metadata mode off (no push).
cl_run() {
  local s="$1"; shift
  STUB_MODE_LINE=off LOOMWRIGHT_GH_BIN="$CL_GH" LOOMWRIGHT_LANES_HELPERS="$SC/automate-helpers.sh" LOOMWRIGHT_LANES_TRAIL="$SC/automate-helpers.sh" \
    LOOMWRIGHT_LANES_SETUP_MEMORY="$T/setup-memory.sh" \
    bash "$s" lane-convert-ready "$CL_ROOT" "$@" 2>&1
}
cl_rows() { grep "^leftover$CL_TAB" "$1" 2>/dev/null || true; }
# cl_row_class <class> <n> — cases.tsv's class for row <n>: one value for every row, or a comma list per row
cl_row_class() { printf '%s\n' "$1" | awk -F, -v i="$2" '{ print (NF > 1 ? $i : $1) }'; }
# cl_sum <rows> — what a settle cleanup of those rows could touch (the head branch, the worktrees, the local
# base), read BEFORE the call, so closeout's own completed steps are outside it.
cl_sum() {
  case ",$1," in *,branch,*) git -C "$CL_ROOT" for-each-ref --format='%(refname) %(objectname)' "refs/heads/$CL_HEAD_REF" 2>/dev/null ;; esac
  case ",$1," in *,worktree,*) git -C "$CL_ROOT" worktree list --porcelain 2>/dev/null | grep '^worktree ' ;; esac
  case ",$1," in *,sync,*) git -C "$CL_ROOT" rev-parse -q --verify refs/heads/main 2>/dev/null ;; esac
}

# CL0 static: lane-convert-ready's one leftover seam is closeout-settle (AC1)
grep -q 'closeout-settle "\$rf" "\${item#./}"' "$SB" && grep -q -- '--pr "\$pr" --cleanup "\$cleanup" --record-marker' "$SB" \
  && ! grep -q 'closeout-classify' < <(grep -v '^[[:space:]]*#' "$SC/automate-lanes.d/remove.sh") \
  && ! grep -q '\.closeout-leftover" *2>/dev/null' < <(grep -v '^[[:space:]]*#' "$SC/automate-lanes.d/remove.sh") \
  && ok "CL0 lane-convert-ready pipes its closeout to closeout-settle … --record-marker, never classifies, never writes the marker itself" \
  || bad "CL0 lane-convert-ready still classifies or writes the marker itself, or its settle call is missing"

# CL1 every cases.tsv row through lane-convert-ready, under --cleanup auto and the default (ask) (AC5)
while IFS="$CL_TAB" read -r c_case c_rows c_class c_auto c_ask c_cmd; do
  case "$c_case" in ''|'#'*) continue ;; esac
  for mode in auto ask; do
    cl_lane "$c_case" || continue
    before="$(cl_sum "$c_rows")"
    # ask is the default: the ask legs pass NO --cleanup flag
    if [ "$mode" = auto ]; then out="$(cl_run "$S" --cleanup auto)"; rc=$?; else out="$(cl_run "$S")"; rc=$?; fi
    last="$(printf '%s\n' "$out" | tail -n 1)"
    want_act="$c_auto"; [ "$mode" = ask ] && want_act="$c_ask"
    if [ "$want_act" = cleaned ]; then
      n_rows="$(printf '%s\n' "$c_rows" | tr ',' '\n' | grep -c .)"
      n_prog="$(grep -cE '^- [^ ]+ closeout: cleaned (branch|worktree|sync) ' "$CL_LRF")"
      n_out="$(printf '%s\n' "$out" | grep -c '^  closeout-settle: cleaned ')"
      gone=1
      case ",$c_rows," in *,branch,*) git -C "$CL_ROOT" rev-parse -q --verify "refs/heads/$CL_HEAD_REF" >/dev/null && gone=0 ;; esac
      case ",$c_rows," in *,worktree,*) [ -d "$CL_WT" ] && gone=0 ;; esac
      case ",$c_rows," in *,sync,*) [ "$(git -C "$CL_ROOT" rev-parse main)" = "$(git -C "$CL_ROOT" rev-parse origin/main)" ] || gone=0 ;; esac
      case "$rc:$last" in "0:"*"; closeout complete") lok=1 ;; *) lok=0 ;; esac
      if [ "$lok" = 1 ] && [ "$n_prog" = "$n_rows" ] && [ "$n_out" = "$n_rows" ] && [ "$gone" = 1 ] && [ ! -e "$CL_MK" ]; then
        ok "CL1 $c_case --cleanup $mode: $c_class ⇒ cleaned in the lane ($n_rows cleaned line(s) + Progress line(s), closeout complete, no marker)"
      else
        bad "CL1 $c_case --cleanup $mode: want cleaned" "rc=$rc prog=$n_prog out=$n_out/$n_rows gone=$gone marker=$([ -e "$CL_MK" ] && echo set || echo none) last=$last"
      fi
    else
      rows="$(cl_rows "$CL_MK")"
      steps="$(printf '%s\n' "$rows" | cut -f5 | paste -sd, -)"
      cls_ok=1; named=1; ri=0
      while IFS= read -r r; do
        [ -n "$r" ] || continue
        ri=$((ri + 1)); rcl="$(cl_row_class "$c_class" "$ri")"
        case "$rcl:$(printf '%s' "$r" | cut -f7)" in safe:safe|"unsafe:unsafe — "?*) ;; *) cls_ok=0 ;; esac
        case "$last" in *"$(printf '%s' "$r" | cut -f5) — $(printf '%s' "$r" | cut -f6) [$rcl]"*) ;; *) named=0 ;; esac
      done <<EOF
$rows
EOF
      cmd1="$(printf '%s\n' "$rows" | head -n1 | cut -f8)"; cmd_ok=0
      # shellcheck disable=SC2254 # cases.tsv's command column is a glob
      case "$cmd1" in $c_cmd) cmd_ok=1 ;; esac
      l1="$(head -n 1 "$CL_MK" 2>/dev/null)"; l1_ok=0
      case "$l1" in "${c_rows%%,*} "*" — "*) [ "${#l1}" -le 200 ] && l1_ok=1 ;; esac
      case "$rc:$last" in "0:"*"; closeout leftover: "*) ;; *) named=0 ;; esac
      if [ "$steps" = "$c_rows" ] && [ "$cls_ok" = 1 ] && [ "$cmd_ok" = 1 ] && [ "$named" = 1 ] && [ "$l1_ok" = 1 ] \
         && [ "$(cl_sum "$c_rows")" = "$before" ] && ! grep -q 'closeout: cleaned' "$CL_LRF"; then
        ok "CL1 $c_case --cleanup $mode: rows $steps, class $c_class ⇒ recorded (marker line 1 '<kind> <name> — …', settle's rows; the last line names each with its class; nothing cleaned)"
      else
        bad "CL1 $c_case --cleanup $mode: want recorded $c_rows/$c_class/'$c_cmd'" "rc=$rc steps=$steps cls_ok=$cls_ok cmd='$cmd1' named=$named l1='$l1' state=$([ "$(cl_sum "$c_rows")" = "$before" ] && echo same || echo changed) last=$last"
      fi
    fi
  done
done < "$CL_FX/cases.tsv"

# CL2 --cleanup values: an invalid value is ask; an unknown argument is refused before anything runs
cl_lane stale-branch && {
  out="$(cl_run "$S" --cleanup bogus)"; rc=$?
  check "CL2 --cleanup bogus reads ask: exit 0, the safe branch kept and recorded" \
    "$rc:$(git -C "$CL_ROOT" rev-parse -q --verify "refs/heads/$CL_HEAD_REF" >/dev/null && echo kept):$(cl_rows "$CL_MK" | cut -f7)" "0:kept:safe"
  # the marker's settle wrote it, and a later `--cleanup auto` re-park that ends complete removes it
  sed -e 's/| status: done |/| status: awaiting_merge |/' -e 's/^- pause_reason: .*/- pause_reason: awaiting_merge/' -e 's/^## Status: done$/## Status: paused/' "$CL_LRF" > "$CL_T/rf.tmp" && mv "$CL_T/rf.tmp" "$CL_LRF"
  out="$(cl_run "$S" --cleanup auto)"; rc=$?
  check "CL2b the owner re-parks it and re-runs with --cleanup auto: the branch is cleaned, the marker removed, closeout complete" \
    "$rc:$(git -C "$CL_ROOT" rev-parse -q --verify "refs/heads/$CL_HEAD_REF" >/dev/null && echo kept || echo gone):$([ -e "$CL_MK" ] && echo set || echo none):$(printf '%s\n' "$out" | tail -n 1 | grep -c '; closeout complete$' | tr -d ' ')" \
    "0:gone:none:1"
}
out="$(cl_run "$S" --bogus 2>&1)"; rc=$?
check "CL2c an unknown lane-convert-ready argument is refused (non-zero), naming it" "$([ "$rc" -ne 0 ] && echo refused):$(printf '%s\n' "$out" | grep -c "unexpected argument '--bogus'" | tr -d ' ')" "refused:1"

# CL3 mutation control (Pin mutations: delete closeout-settle in remove.sh) — the lane's safe leftover is then
# never cleaned under auto, so CL1's stale-branch auto leg would go red.
CLM="$MUT/cl-no-settle.sh"
sed 's/bash "\$HELPERS" closeout-settle "\$rf"/bash "$HELPERS" "$rf"/' "$SB" > "$CLM"
if cmp -s "$SB" "$CLM" || ! bash -n "$CLM"; then bad "CL3 mutant: the closeout-settle call was not found in the bundle (identical / bash -n)"
else
  cl_lane stale-branch && {
    out="$(cl_run "$CLM" --cleanup auto)"; rc=$?
    check "CL3 mutation control: with closeout-settle deleted the lane's safe branch is NOT cleaned under auto (CL1 would fail)" \
      "$rc:$(git -C "$CL_ROOT" rev-parse -q --verify "refs/heads/$CL_HEAD_REF" >/dev/null && echo kept || echo gone):$(grep -c 'closeout: cleaned' "$CL_LRF" | tr -d ' ')" "0:kept:0"
    # CL4 the same mutant IS a settle that prints nothing (no verdict): fail CLOSED — finalize-empty is not run, so
    # the lane stays done / awaiting_go (never `## Status: done`, which fleet-closeout would close out), no marker
    # is written by anyone but settle, and the finalize line names why.
    check "CL4 a silent settle: finalize skipped (named), ## Status not done, no marker, the last line names the no-verdict leftover" \
      "$(printf '%s\n' "$out" | grep -cxF 'lane-convert-ready: finalize skipped — closeout-settle gave no verdict; re-run lane-convert-ready to settle the close-out again' | tr -d ' '):$(grep -c '^## Status: done' "$CL_LRF" | tr -d ' '):$([ -e "$CL_MK" ] && echo set || echo none):$(printf '%s\n' "$out" | tail -n 1 | grep -c '; closeout leftover: settle — closeout-settle gave no verdict' | tr -d ' ')" \
      "1:0:none:1"
    # CL4b the retry (fleet-closeout's next backstop): the done / awaiting_go lane runs closeout + settle again — the
    # real settle now records the safe branch (ask) in the marker, and only then does finalize-empty run.
    out="$(cl_run "$S")"; rc=$?
    check "CL4b the re-run on the unfinalized lane re-settles: the marker is written (settle's), then the lane is finalized" \
      "$rc:$(printf '%s\n' "$out" | grep -c '^  closeout-settle: marker written — ' | tr -d ' '):$(cl_rows "$CL_MK" | cut -f5,7 | tr '\t' ' '):$(grep -c '^## Status: done' "$CL_LRF" | tr -d ' ')" \
      "0:1:branch safe:1"
  }
fi

# CL5 positive evidence: a closed-out-but-unfinalized lane (done / awaiting_go, its closeout never settled)
# whose re-run's closeout reads `pr not merged` (a transient `gh pr view` failure) is NOT finalized — the merge
# wait is not a settle. The control re-run (gh reads again) records the unsafe branch, then finalizes.
cl_lane unpushed-branch && {
  (cd "$CL_ROOT" && LOOMWRIGHT_GH_BIN="$CL_GH" bash "$SC/automate-helpers.sh" closeout "$CL_LRF" "$CL_ITEM" "$CL_PR" --no-trail >/dev/null 2>&1)
  : > "$CL_GH_DIR/pr-view-fail"
  out="$(cl_run "$S")"; rc=$?
  rm -f "$CL_GH_DIR/pr-view-fail"
  check "CL5 done / awaiting_go + gh pr view failing: finalize skipped (the merge wait named), ## Status not done, no marker, feature/x kept" \
    "$rc:$(printf '%s\n' "$out" | grep -c '^lane-convert-ready: finalize skipped — closeout could not re-read the PR as merged ' | tr -d ' '):$(grep -c '^## Status: done' "$CL_LRF" | tr -d ' '):$([ -e "$CL_MK" ] && echo set || echo none):$(git -C "$CL_ROOT" rev-parse -q --verify "refs/heads/$CL_HEAD_REF" >/dev/null && echo kept)" \
    "0:1:0:none:kept"
  out="$(cl_run "$S")"; rc=$?
  check "CL5b control: gh reads again ⇒ settle records the unsafe branch in the marker, then the lane is finalized" \
    "$rc:$(cl_rows "$CL_MK" | cut -f5 | paste -sd, -):$(grep -c '^## Status: done' "$CL_LRF" | tr -d ' ')" "0:branch:1"
}
# CL6 the repo profile's `cleanup` (automation-profile.sh, through the LOOMWRIGHT_LANES_PROFILE seam) is the
# default when no --cleanup is given — the coordinator's backstop (fleet-closeout) and the driver's instruction
# text pass none. Live case: lane L4 of run automate-2026-12-17-202218, profile `cleanup: auto`, kept a safe
# branch leftover because lane-convert-ready defaulted to ask. Fail toward ask: anything but `auto` is ask.
cat > "$CL_T/profile.sh" <<'EOF'
#!/usr/bin/env bash
echo "profile $*" >> "$CL_PROF_LOG"
[ "$1 $3 $4" = "get cleanup --value" ] || exit 2
case "${CL_PROF:-}" in fail) exit 2 ;; '') ;; *) echo "$CL_PROF" ;; esac
EOF
chmod +x "$CL_T/profile.sh"; export CL_PROF_LOG="$CL_T/profile.log"; : > "$CL_PROF_LOG"
cl_prof() { local p="$1"; shift; CL_PROF="$p" LOOMWRIGHT_LANES_PROFILE="$CL_T/profile.sh" cl_run "$@"; }
cl_branch() { git -C "$CL_ROOT" rev-parse -q --verify "refs/heads/$CL_HEAD_REF" >/dev/null && echo kept || echo gone; }
cl_lane stale-branch && {
  : > "$CL_PROF_LOG"
  out="$(cl_prof auto "$S")"; rc=$?
  check "CL6 no --cleanup, the profile reads cleanup: auto ⇒ the safe branch is cleaned, no marker, closeout complete" \
    "$rc:$(cl_branch):$([ -e "$CL_MK" ] && echo set || echo none):$(printf '%s\n' "$out" | grep -c '; closeout complete$' | tr -d ' ')" "0:gone:none:1"
  check "CL6a … the profile was read from the lane root" "$(grep -c "^profile get $CL_ROOT cleanup --value$" "$CL_PROF_LOG" | tr -d ' ')" 1
}
for cl_p in ask fail bogus ''; do
  cl_lane stale-branch && {
    out="$(cl_prof "$cl_p" "$S")"; rc=$?
    check "CL6b no --cleanup, the profile reads '${cl_p:-<nothing>}' ⇒ ask: the safe branch kept and recorded in the marker" \
      "$rc:$(cl_branch):$(cl_rows "$CL_MK" | cut -f5,7 | tr '\t' ' ')" "0:kept:branch safe"
  }
done
cl_lane stale-branch && {
  : > "$CL_PROF_LOG"
  out="$(cl_prof auto "$S" --cleanup ask)"; rc=$?
  check "CL6c an explicit --cleanup ask beats the profile's auto, and the profile is not read" \
    "$rc:$(cl_branch):$(cl_rows "$CL_MK" | cut -f5,7 | tr '\t' ' '):$(wc -l < "$CL_PROF_LOG" | tr -d ' ')" "0:kept:branch safe:0"
}
# CL7 the L4 shape: the marker was written under ask and the lane then FINALIZED (## Status: done); the profile
# now reads auto. The backstop's re-run settles the marker again on live state (closeout + closeout-settle under
# auto), never a metadata-push-only retry, so the safe branch is cleaned and the marker removed; the lane stays done.
cl_lane stale-branch && {
  out="$(cl_prof ask "$S")"
  check "CL7 setup: under ask the marker is written and the lane finalized" \
    "$([ -e "$CL_MK" ] && echo set):$(grep -c '^## Status: done' "$CL_LRF" | tr -d ' ')" "set:1"
  out="$(cl_prof auto "$S")"; rc=$?
  check "CL7b a finalized lane with a marker, profile auto ⇒ closeout re-settled: branch cleaned, marker removed, ## Status still done" \
    "$rc:$(cl_branch):$([ -e "$CL_MK" ] && echo set || echo none):$(grep -c '^## Status: done' "$CL_LRF" | tr -d ' '):$(printf '%s\n' "$out" | grep -c '; closeout complete$' | tr -d ' ')" "0:gone:none:1:1"
  out="$(cl_prof auto "$S")"; rc=$?
  check "CL7c … a further re-run (no marker) is the metadata-push-only retry again, nothing re-settled" \
    "$rc:$(printf '%s\n' "$out" | grep -c 'already closed out and finalized (## Status: done) — retrying the metadata push only' | tr -d ' ')" "0:1"
}
cl_lane stale-branch && {
  out="$(cl_prof ask "$S")"
  out="$(cl_prof ask "$S")"; rc=$?
  check "CL7d a finalized lane with a marker under ask ⇒ unchanged: the metadata-push-only retry, the marker and branch kept" \
    "$rc:$(cl_branch):$([ -e "$CL_MK" ] && echo set):$(printf '%s\n' "$out" | grep -c 'retrying the metadata push only' | tr -d ' ')" "0:kept:set:1"
}
rm -rf "$CL_T"
