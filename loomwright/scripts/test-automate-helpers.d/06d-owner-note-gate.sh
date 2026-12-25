# Run alone (`bash <this file>`), this part re-runs the suite for itself and nothing else (see 01-config.sh).
if [ "${BASH_SOURCE[0]}" = "$0" ]; then exec bash "$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)/test-automate-helpers.sh" 06d-owner-note-gate; fi
echo "== ONG. condition 10 — an open owner note holds a lane PR's merge; queueing and the merge share the merge lock =="
# Reuses Section E's harness (gate(), pass_ctx, merges, reset_live) and 06c's shape for the lock. Every case runs on an
# otherwise ALL-GREEN PR, so the notes and the lock are the only variables. The --root is a LANE here: the harness
# checkout plus a lane.json, its run file (naming the PR) and its note inbox, all under .supervisor/ (engine-owned,
# excluded from the clean-tree check).
ONG_BOX="$E_ROOT/.supervisor/inbox/owner-notes"
ONG_RUN="automate-2026-12-25-120000-L1"
ONG_RF="$E_ROOT/.supervisor/automate/$ONG_RUN.md"
ong_lane() { # [<pr or null>] — the harness checkout becomes a lane with no notes
  rm -rf "$E_ROOT/.supervisor/inbox"; mkdir -p "$E_ROOT/.supervisor/automate"
  printf '{"schema_version":1,"lane":"L1","run_id":"%s"}\n' "$ONG_RUN" > "$E_ROOT/.supervisor/lane.json"
  printf '# Automate Run: %s\n\n## Status: running\n\n## Current\n- item: reqs/x.md | status: running | pr: %s | branch: f/x\n- pause_reason: null\n\n## Progress\n' "$ONG_RUN" "${1:-$PR}" > "$ONG_RF"
}
ong_unlane() { rm -rf "$E_ROOT/.supervisor/inbox" "$E_ROOT/.supervisor/lane.json" "$ONG_RF"; }
ong_note() { # <path of the note file>
  mkdir -p "$(dirname "$1")"
  jq -n --arg r "$ONG_RUN" --arg id "$(basename "$1" .json)" '{schema_version: 1, id: $id, run_id: $r, note: "look at the tests", at: "2026-12-25T12:00:00Z", via: "lane-note"}' > "$1"
}
ong_verdict() { # [<root>] — merge-verdict's condition row `<status>|<reason>` and its park_reason
  printf '%s' "$(pass_ctx)" > "$WD/ctx-v.json"
  e_git_env env PATH="$BIN:$PATH" GH_STUB_DIR="$GH_STUB_DIR" HOME="$WD/nohome" GIT_CEILING_DIRECTORIES="$WD" \
    bash "$GWD/automate-helpers.sh" merge-verdict "$PR" --ctx "$WD/ctx-v.json" --root "${1:-$E_ROOT}" 2>/dev/null \
    | jq -r '(.conditions[] | select(.id == "cond10_owner_notes") | .status + "|" + (.reason // "-")) + "|" + (.park_reason // "-")'
}
ong_queue() { # [env…] — owner-note-queue of one prepared note into the lane; prints `<exit>|<output>`
  local p="$WD/note-20261225T120001Z-0000000a.json" o rc=0
  ong_note "$p"
  o="$(e_git_env env PATH="$BIN:$PATH" GH_STUB_DIR="$GH_STUB_DIR" HOME="$WD/nohome" GIT_CEILING_DIRECTORIES="$WD" "$@" \
    bash "$GWD/automate-helpers.sh" owner-note-queue "$E_ROOT" "$p" 2>/dev/null)" || rc=$?
  printf '%s|%s' "$rc" "$o"
}
ong_waiting() { find "$ONG_BOX" -maxdepth 1 -name '*.json' 2>/dev/null | grep -c . | tr -d ' '; }
ong_bg() { # <out file> [env…] — one gate-eval in the background (06c's gate_bg, own copy); ONG_PID its pid
  local out="$1"; shift
  printf '%s' "$(pass_ctx)" > "$WD/ctx-bg.json"
  ( e_git_env env PATH="$BIN:$PATH" GH_STUB_DIR="$GH_STUB_DIR" HOME="$WD/nohome" GIT_CEILING_DIRECTORIES="$WD" "$@" \
      bash "$GWD/automate-helpers.sh" gate-eval "$PR" "$WD/ctx-bg.json" --root "$E_ROOT" 2>/dev/null | tail -n 1 > "$out" ) &
  ONG_PID=$!
}
ong_wait_compare() { local i=0; while [ "$i" -lt 80 ]; do [ -s "$GH_STUB_DIR/compare.log" ] && return 0; sleep 0.1; i=$((i + 1)); done; return 1; }
: > "$GH_STUB_DIR/pr-state-live"   # the stub answers `pr view --json state` from merge.log (OPEN / MERGED)

# ONG1 — no notes: a lane merges as before, and a checkout that is no lane reads not_applicable
reset_live; ong_unlane; gate "$(pass_ctx)"; g1a="$RUN_OUT|$(merges)"; v1a="$(ong_verdict)"
ong_lane; gate "$(pass_ctx)"; g1b="$RUN_OUT|$(merges)"; v1b="$(ong_verdict)"
case "$v1a" in "not_applicable|"*"|-") g1c=1 ;; *) g1c=0 ;; esac
if [ "$g1a" = "MERGE|1" ] && [ "$g1b" = "MERGE|1" ] && [ "$g1c" = 1 ] && [ "$v1b" = "pass|-|-" ]; then
  ok "ONG1 cond 10: no note ⇒ MERGE once, in a lane and outside one; the verdict reads pass / not_applicable"
else no "ONG1 a gate with no notes changed (no lane='$g1a' verdict='$v1a'; lane='$g1b' verdict='$v1b')"; fi

# ONG2 — a waiting note, and one handed over but not reported back on, each hold the merge; the verdict says the same
ong2=""
for w in "" handed/; do
  reset_live; ong_lane; ong_note "$ONG_BOX/${w}note-20261225T120000Z-00000001.json"
  gate "$(pass_ctx)"; v="$(ong_verdict)"
  case "$RUN_OUT" in "PARK: owner_note_unread (1 "*) ;; *) ong2="$ong2 [${w:-queued}: '$RUN_OUT']" ;; esac
  [ "$(merges)" = 0 ] && [ "$v" = "fail|${RUN_OUT#PARK: }|${RUN_OUT#PARK: }" ] || ong2="$ong2 [${w:-queued}: merges=$(merges) verdict='$v']"
done
if [ -z "$ong2" ]; then ok "ONG2 cond 10: a waiting note and a handed-over one ⇒ PARK: owner_note_unread, 0 merges; merge-verdict carries the same reason"
else no "ONG2 an open note did not hold the merge:$ong2"; fi

# ONG3 — a note the lane has reported back on, one closed unread and a rejected file hold nothing
reset_live; ong_lane; for w in consumed closed rejected; do ong_note "$ONG_BOX/$w/note-20261225T120000Z-00000001.json"; done
gate "$(pass_ctx)"
if [ "$RUN_OUT|$(merges)" = "MERGE|1" ]; then ok "ONG3 cond 10: read-and-reported, closed and rejected notes hold nothing ⇒ MERGE"
else no "ONG3 a settled note held the merge ('$RUN_OUT' merges=$(merges))"; fi

# ONG4 — notes that cannot be read: a file where the inbox / the handed folder should be ⇒ fail CLOSED
ong4=""
for w in inbox inbox/owner-notes inbox/owner-notes/handed; do
  reset_live; ong_lane; rm -rf "$E_ROOT/.supervisor/$w"; mkdir -p "$(dirname "$E_ROOT/.supervisor/$w")"; : > "$E_ROOT/.supervisor/$w"
  gate "$(pass_ctx)"; v="$(ong_verdict)"
  case "$RUN_OUT" in "PARK: owner_notes_unreadable ("*) ;; *) ong4="$ong4 [$w: '$RUN_OUT']" ;; esac
  [ "$(merges)" = 0 ] && [ "$v" = "unreadable|${RUN_OUT#PARK: }|${RUN_OUT#PARK: }" ] || ong4="$ong4 [$w: merges=$(merges) verdict='$v']"
done
if [ -z "$ong4" ]; then ok "ONG4 cond 10: an inbox, note folder or handed folder that cannot be read ⇒ PARK: owner_notes_unreadable, 0 merges"
else no "ONG4 unreadable notes did not hold the merge:$ong4"; fi

# ONG5 — the condition is read AGAIN inside the merge lock: a note that lands during condition 9's compare is seen
reset_live; ong_lane; echo 3 > "$GH_STUB_DIR/compare-sleep"; rm -f "$GH_STUB_DIR/merge.log"
ong_bg "$WD/ong5.out"; ong_wait_compare; ong_note "$ONG_BOX/note-20261225T120000Z-00000001.json"
wait "$ONG_PID" 2>/dev/null; g5="$(cat "$WD/ong5.out" 2>/dev/null)"
case "$g5|$(merges)" in "PARK: owner_note_unread ("*"|0") ok "ONG5 cond 10: a note that lands after the first read, while the gate holds the lock ⇒ PARK, 0 merges" ;;
  *) no "ONG5 the note was not re-read inside the lock ('$g5' merges=$(merges))" ;; esac

# ONG6 — the race, merge first: queueing waits for the lock, then finds the PR merged ⇒ nothing queued
reset_live; ong_lane; echo 3 > "$GH_STUB_DIR/compare-sleep"; rm -f "$GH_STUB_DIR/merge.log"
ong_bg "$WD/ong6.out"; ong_wait_compare
q6="$(ong_queue)"; wait "$ONG_PID" 2>/dev/null; g6="$(cat "$WD/ong6.out" 2>/dev/null)"
if [ "$g6|$(merges)" = "MERGE|1" ] && [ "$q6" = "3|merged $PR" ] && [ "$(ong_waiting)" = 0 ]; then
  ok "ONG6 race, merge first: owner-note-queue waits for the merge lock, reads the PR merged ⇒ 'merged', nothing queued"
else no "ONG6 merge-first race wrong (gate='$g6' merges=$(merges) queue='$q6' waiting=$(ong_waiting))"; fi
# ONG6b — GitHub still reads the PR open right after the merge (a lagging read): the gate's own record decides
printf 'OPEN\n' > "$GH_STUB_DIR/pr-state-force"; rm -f "$GH_STUB_DIR/compare-sleep"
q6b="$(ong_queue)"; rm -f "$GH_STUB_DIR/pr-state-force"
if [ "$q6b" = "3|merged $PR" ] && [ "$(ong_waiting)" = 0 ]; then ok "ONG6b … also while GitHub still reads the PR open: the merge the gate made in this lane is on record"
else no "ONG6b a lagging PR read queued a note after the merge ('$q6b' waiting=$(ong_waiting))"; fi

# ONG7 — the race, note first ⇒ that merge does not happen
reset_live; ong_lane; rm -f "$GH_STUB_DIR/merge.log"; q7="$(ong_queue)"; gate "$(pass_ctx)"
case "$q7|$RUN_OUT|$(merges)|$(ong_waiting)" in "0|queued "*"|PARK: owner_note_unread ("*"|0|1") ok "ONG7 race, note first: queued ⇒ the gate parks owner_note_unread, 0 merges" ;;
  *) no "ONG7 note-first race wrong (queue='$q7' gate='$RUN_OUT' merges=$(merges) waiting=$(ong_waiting))" ;; esac

# ONG8 — cannot tell ⇒ nothing queued: a busy lock, an unreadable PR, no lock at all
reset_live; ong_lane; echo 4 > "$GH_STUB_DIR/compare-sleep"; rm -f "$GH_STUB_DIR/merge.log"
ong_bg "$WD/ong8.out"; ong_wait_compare
q8a="$(ong_queue LOOMWRIGHT_MERGE_LOCK_WAIT=1)"; wait "$ONG_PID" 2>/dev/null
reset_live; rm -f "$GH_STUB_DIR/merge.log"; ong_lane; : > "$GH_STUB_DIR/pr-state-fail"; q8b="$(ong_queue)"; rm -f "$GH_STUB_DIR/pr-state-fail"
q8c="$(ong_queue HOME=)"
case "$q8a@$q8b@$q8c@$(ong_waiting)" in "4|busy "*"@5|unreadable "*"@5|unreadable "*"@0") ok "ONG8 owner-note-queue: a busy merge lock, an unreadable PR state and no lock ⇒ nothing queued, each named" ;;
  *) no "ONG8 not-queued answers wrong (busy='$q8a' pr='$q8b' lock='$q8c' waiting=$(ong_waiting))" ;; esac

# ONG9 — a lane with no PR yet still takes the lock (named from origin), and queues without a PR read
reset_live; ong_lane null; rm -f "$GH_STUB_DIR/merge.log"; : > "$GH_STUB_DIR/pr-state-fail"
git -C "$E_ROOT" config remote.origin.url https://github.com/acme/widgets.git
find "$WD/nohome" -path "*/merge-locks/*" -type f -delete; q9="$(ong_queue)"; w9="$(ong_waiting)"
git -C "$E_ROOT" config --unset remote.origin.url
ong_lane null; q9b="$(ong_queue)"; rm -f "$GH_STUB_DIR/pr-state-fail"; w9b="$(ong_waiting)"
case "$q9b|$w9b" in "5|unreadable the lane's repository|0") ok "ONG9b no PR and no origin ⇒ unreadable, named; nothing queued" ;; *) no "ONG9b wrong ('$q9b' waiting=$w9b)" ;; esac
case "$q9|$w9|$([ -n "$(find "$WD/nohome" -path "*/merge-locks/acme__widgets__main.lock")" ] && echo locked)" in
  "0|queued "*"|1|locked") ok "ONG9 no PR yet: queued under the same per-base merge lock" ;;
  *) no "ONG9 a lane with no PR wrong ('$q9' waiting=$(ong_waiting) locks=$(find "$WD/nohome" -path "*/merge-locks/*" | tr '\n' ' '))" ;; esac

# ONG10 — asked from the parent's checkout: the lane is found through its lane table; unreadable there ⇒ says so
reset_live; ong_unlane; ONG_L="$WD/ong-lanes/L1"
mkdir -p "$ONG_L/.supervisor/automate" "$ONG_L/.supervisor/inbox/owner-notes"
printf '{"schema_version":1,"lane":"L1","run_id":"%s"}\n' "$ONG_RUN" > "$ONG_L/.supervisor/lane.json"
printf '## Current\n- item: reqs/x.md | status: running | pr: %s | branch: f/x\n' "$PR" > "$ONG_L/.supervisor/automate/$ONG_RUN.md"
printf '#lane\tpath\nL1\t%s\treqs/x.md\t%s\t-\t-\t-\trunning\t-\t-\n' "$ONG_L" "$ONG_RUN" > "$E_ROOT/.supervisor/automate/automate-2026-12-25-120000.lanes"
v10a="$(ong_verdict)"; ong_note "$ONG_L/.supervisor/inbox/owner-notes/note-20261225T120000Z-00000001.json"
v10b="$(ong_verdict)"; rm -rf "$ONG_L/.supervisor/inbox/owner-notes"; : > "$ONG_L/.supervisor/inbox/owner-notes"
v10c="$(ong_verdict)"; rm -f "$E_ROOT/.supervisor/automate/automate-2026-12-25-120000.lanes"
case "$v10a@$v10b@$v10c" in "pass|-|-@fail|owner_note_unread (1 "*"@unreadable|owner_notes_unreadable ("*) ok "ONG10 merge-verdict from the parent's checkout finds the PR's lane: pass, then the unread note, then unreadable" ;;
  *) no "ONG10 verdict outside the lane wrong (none='$v10a' note='$v10b' unreadable='$v10c')" ;; esac
rm -f "$GH_STUB_DIR/pr-state-live"; ong_unlane; reset_live
