declare -F tal_pgrep >/dev/null && [ -n "${T:-}" ] && [ -d "$T" ] || { echo "${BASH_SOURCE[0]##*/}: run via test-automate-lanes.sh, never standalone (its kills need the suite's \$T)" >&2; exit 2; }
# ---- Z: Validation 4/5 fixes (parallel-automate/23) ---------------------------------------------------
# Each leg fails against the pre-fix lane code at 91adff5 (identical to #426's head 8226dfe) and passes here.
# Z-F5 lane-readiness writes its report when the Validation names no repro (empty erows / vrows)
run lane-create "$RF" "$(tal_item 12)" 12 --parallel 2 >/dev/null; LZ5="$LR/L12"; RDZ="$LZ5/.supervisor/automate/$PARENT-L12.merge-readiness.md"
out="$(LOOMWRIGHT_GH_BIN="$T/absent-gh" run lane-readiness "$LZ5")"; rc=$?
check "Z-F5a no named repro (empty erows) ⇒ the report IS written" "$rc:$([ -f "$RDZ" ] && echo written || echo missing)" "0:written"
has "Z-F5b … with the headline-repro n/a line (not scored)" "$(cat "$RDZ" 2>/dev/null)" "headline-repro: N/A — the Validation names no repro (not scored)"
hasnt "Z-F5c … and never says unwritable" "$out" "report not written"
check "Z-F5d no stray temp file left" "$(ls "$LZ5/.supervisor/automate/" | grep -c '\.tmp\.' | tr -d ' ')" 0
chmod 555 "$LZ5/.supervisor/automate"
out="$(LOOMWRIGHT_GH_BIN="$T/absent-gh" run lane-readiness "$LZ5")"; rc=$?
chmod 755 "$LZ5/.supervisor/automate"
check "Z-F5e a genuine write failure still says unwritable (exit 0, observation)" "$rc:$(printf '%s' "$out" | grep -c 'report not written (unwritable)' | tr -d ' ')" "0:1"
check "Z-F5f … leaving no temp file" "$(ls "$LZ5/.supervisor/automate/" | grep -c '\.tmp\.' | tr -d ' ')" 0

# Z-F9 a clean wave whose lanes were all removed reads `leaks: none`; salvage + stream logs are kept.
# The wave-start snapshot is taken through lanes_leaks directly (same signature before and after the
# fix) so this leg isolates F9 from F1.
PARENT4=automate-2026-10-08-090000; RF4="$P/.supervisor/automate/$PARENT4.md"; LR4="$T/work/primary-lanes/$PARENT4"
printf '# Automate Run: %s\n\n## Progress\n' "$PARENT4" > "$RF4"
( . "$S"; lanes_leaks "$P" "$PARENT4" 1 ) >/dev/null
run lane-create "$RF4" "$(tal_item 1)" 1 --parallel 2 >/dev/null; run lane-create "$RF4" "$(tal_item 2)" 2 --parallel 2 >/dev/null
LOOMWRIGHT_LANE_RECHECK_S=0 run lane-launch "$LR4/L1" --owner-command "$OWN" >/dev/null; wait_gone "$LR4/L1"
LOOMWRIGHT_LANE_RECHECK_S=0 run lane-launch "$LR4/L2" --owner-command "$OWN" >/dev/null; wait_gone "$LR4/L2"
out="$(run lane-remove "$LR4/L1")$(run lane-remove "$LR4/L2")"
check "Z-F9a both lanes removed" "$([ -e "$LR4/L1" ] || [ -e "$LR4/L2" ] && echo present || echo absent)" absent
out="$(run lane-status "$RF4" --leaks)"
check "Z-F9b after a clean wave lane-status --leaks reads none" "$(printf '%s\n' "$out" | head -1 | cut -c1-11)" "leaks: none"
hasnt "Z-F9c … and lanes-dir is not changed" "$out" "lanes-dir: changed"
check "Z-F9d salvage kept at <primary>-lanes/<run_id>/salvage/" "$(ls -d "$LR4"/salvage/L1-removed-* "$LR4"/salvage/L2-removed-* 2>/dev/null | wc -l | tr -d ' ')" 2
check "Z-F9e stream logs kept at <primary>-lanes/<run_id>/L<n>.stream.log" "$([ -s "$LR4/L1.stream.log" ] && [ -s "$LR4/L2.stream.log" ] && echo kept)" kept
mkdir -p "$LR4/L3"; : > "$LR4/stray.txt"
out="$(run lane-status "$RF4" --leaks)"
has "Z-F9f a lane directory left behind is still a leak" "$out" "  + $PARENT4/L3"
has "Z-F9g … and so is any other file in the run directory (exact names only)" "$out" "  + $PARENT4/stray.txt"
rm -rf "$LR4/L3" "$LR4/stray.txt"

# Z-F1 §14 step 5 (snapshot) runs BEFORE step 6 (first lane-create): no <run_id>.lanes table yet
PARENT3=automate-2026-10-08-080000; RF3="$P/.supervisor/automate/$PARENT3.md"
SF3="$P/.supervisor/automate/$PARENT3.leaks-snapshot"
printf '# Automate Run: %s\n\n## Progress\n' "$PARENT3" > "$RF3"
check "Z-F1a fixture: no lane table yet" "$([ -e "$P/.supervisor/automate/$PARENT3.lanes" ] && echo table || echo none)" none
out="$(run lane-status "$RF3" --leaks --snapshot)"; rc=$?
check "Z-F1b snapshot with no lane table is written (exit 0)" "$rc:$([ -s "$SF3" ] && echo written || echo missing)" "0:written"
has "Z-F1c … and says so (never a silent 'no lanes')" "$out" "leaks: snapshot written — $SF3"
hasnt "Z-F1d … no 'no lanes' line" "$out" "no lanes"
run lane-create "$RF3" "$(tal_item 1)" 1 >/dev/null
check "Z-F1e the snapshot is the baseline the end-of-wave check reads" "$(run lane-status "$RF3" --leaks | head -1 | cut -c1-6)" "leaks:"
rm -f "$SF3"; chmod 555 "$P/.supervisor/automate"
out="$(run lane-status "$RF3" --leaks --snapshot)"; rc=$?
chmod 755 "$P/.supervisor/automate"
check "Z-F1f an unwritable snapshot exits non-zero (the one fail-SAFE exception)" "$([ "$rc" != 0 ] && echo nonzero || echo zero)" nonzero
has "Z-F1g … naming why" "$out" "leaks: snapshot not written (unwritable)"
rm -rf "$T/work/primary-lanes/$PARENT3/L1"; rm -f "$P/.supervisor/automate/$PARENT3.lanes"
chmod 555 "$P/.supervisor/automate"
out="$(run lane-status "$RF3" --leaks --snapshot)"; rc=$?
chmod 755 "$P/.supervisor/automate"
check "Z-F1h … with no lane table too" "$([ "$rc" != 0 ] && echo nonzero || echo zero):$(printf '%s' "$out" | grep -c 'snapshot not written' | tr -d ' ')" "nonzero:1"
out="$(run lane-status "$P/.supervisor/automate/absent-run.md" --leaks --snapshot)"; rc=$?
check "Z-F1i a parent run file that does not exist ⇒ non-zero, named" "$([ "$rc" != 0 ] && echo nonzero || echo zero):$(printf '%s' "$out" | grep -c 'parent run file not found' | tr -d ' ')" "nonzero:1"

# Z-F10 lane-remove --abandon writes no absolute path into the parent run file, and reports the lane's
# REAL state (lane-status's reader: a parked lane whose PR closed unmerged reads `gone`). progress-append
# is the real helper; HOME is set to the fixture root so every absolute fixture path is a $HOME path.
PARENT5=automate-2026-10-08-100000; RF5="$P/.supervisor/automate/$PARENT5.md"; LR5="$T/work/primary-lanes/$PARENT5"
printf '# Automate Run: %s\n\n## Progress\n' "$PARENT5" > "$RF5"
cat > "$T/helpers-gone.sh" <<'EOF'
#!/usr/bin/env bash
case "$1" in reconcile-item) echo gone ;; *) exec bash "$REAL_HELPERS" "$@" ;; esac
EOF
chmod +x "$T/helpers-gone.sh"; export REAL_HELPERS="$HERE/automate-helpers.sh"
run lane-create "$RF5" "$(tal_item 1)" 1 >/dev/null; L51="$LR5/L1"
LOOMWRIGHT_LANE_RECHECK_S=0 run lane-launch "$L51" --owner-command "$OWN" >/dev/null; wait_gone "$L51"
printf '# Automate Run: %s-L1\n\n## Current\n- item: reqs/a.md | status: awaiting_merge | pr: https://github.com/o/r/pull/51 | branch: f\n- pause_reason: awaiting_merge\n\n## Progress\n' "$PARENT5" > "$L51/.supervisor/automate/$PARENT5-L1.md"
check "Z-F10a fixture: lane-status reads the lane gone" \
  "$(LOOMWRIGHT_LANES_HELPERS="$T/helpers-gone.sh" bash "$S" lane-status "$RF5" --json 2>/dev/null | jq -r '.lanes[] | select(.lane == "L1") | .state')" gone
out="$(HOME="$T" LOOMWRIGHT_LANES_HELPERS="$T/helpers-gone.sh" run lane-remove "$L51" --abandon)"; rc=$?
check "Z-F10b lane-remove --abandon removes the gone lane" "$rc:$([ -d "$L51" ] && echo kept || echo removed)" "0:removed"
ABL="$(grep 'lane abandoned: L1' "$RF5")"
has "Z-F10c the abandoned line reports the real state (gone, not the table's launched)" "$ABL" "— state gone;"
has "Z-F10d … and names the salvage in the <primary>-lanes/… form" "$ABL" "salvage kept at <primary>-lanes/$PARENT5/salvage/L1-removed-"
check "Z-F10e no line in the parent run file contains \$HOME" "$(grep -cF "$T" "$RF5" | tr -d ' ')" 0
check "Z-F10f no token in the parent run file starts with /" "$(grep -cE '(^|[[:space:]])/' "$RF5" | tr -d ' ')" 0

# Z-F4 a lane that died after its PICK resumes in its LAST session (its run.lock is session-id
# re-entrant), never a fresh one that waits out the dead session's lock; fresh only as the fallback
run lane-create "$RF5" "$(tal_item 2)" 2 >/dev/null; L52="$LR5/L2"
STUB_MODE=die LOOMWRIGHT_LANE_RECHECK_S=0 run lane-launch "$L52" --owner-command "$OWN" >/dev/null; wait_gone "$L52"
printf '# Automate Run: %s-L2\n\n## Progress\n- picked reqs/b.md\n' "$PARENT5" > "$L52/.supervisor/automate/$PARENT5-L2.md"
check "Z-F4a fixture: the lane reads died with a recorded session" \
  "$(bash "$S" lane-status "$RF5" --json 2>/dev/null | jq -r '.lanes[] | select(.lane == "L2") | .state + " " + .session_id')" "died sess-123"
SUM52="$(lane_sum "$L52")"; n4="$(claude_calls)"
out="$(LOOMWRIGHT_LANE_RECHECK_S=0 run lane-launch "$L52" --owner-command "/automate --resume $PARENT5" --resume-run "$PARENT5-L2")"; rc=$?
wait_gone "$L52"
check "Z-F4b --resume-run launches once (exit 0)" "$rc:$(( $(claude_calls) - n4 ))" "0:1"
has "Z-F4c … resuming the lane's last session (the run lock's re-entrant path)" "$(grep '^ARGS' "$STUB_LOG" | tail -1)" "[--resume] [sess-123]"
has "Z-F4d … with the lane's own resume command" "$(grep '^STDIN' "$STUB_LOG" | tail -1)" "/loomwright:automate --resume $PARENT5-L2"
check "Z-F4e … telling the lane which path it is on (it records it in ## Progress itself)" "$(grep '^RESUMEPATH' "$STUB_LOG" | tail -1)" "RESUMEPATH session sess-123"
check "Z-F4f the coordinator wrote nothing into the lane (run file, lock)" "$(lane_sum "$L52")" "$SUM52"
n4="$(claude_calls)"
out="$(STUB_RESUME_FAIL=1 LOOMWRIGHT_LANE_RECHECK_S=0 run lane-launch "$L52" --owner-command "/automate --resume $PARENT5" --resume-run "$PARENT5-L2")"; rc=$?
wait_gone "$L52"
check "Z-F4g an unresumable session falls back to ONE fresh session (two spawns)" "$rc:$(( $(claude_calls) - n4 ))" "0:2"
has "Z-F4h … saying so" "$out" "could not be resumed"
hasnt "Z-F4i … the fallback carries no --resume" "$(grep '^ARGS' "$STUB_LOG" | tail -1)" "[--resume]"
check "Z-F4j … and tells the lane it is on the fresh path" "$(grep '^RESUMEPATH' "$STUB_LOG" | tail -1)" "RESUMEPATH fresh session (last session sess-123 not resumable)"
has "Z-F4k a normal launch carries an empty resume path" "$(grep '^RESUMEPATH' "$STUB_LOG" | head -1)" "RESUMEPATH "

# Z-CH the coordinator's --cheap reaches the lane and survives every respawn: lane-create --cheap records
# `"cheap": true` in lane.json (absent without it), and lane-launch adds --cheap to every /loomwright:automate
# command it sends — launch, --resume-run in the last session, and the fresh-session fallback
PARENTC=automate-2026-10-08-110000; RFC="$P/.supervisor/automate/$PARENTC.md"; LRC="$T/work/primary-lanes/$PARENTC"
printf '# Automate Run: %s\n\n## Progress\n' "$PARENTC" > "$RFC"
out="$(run lane-create "$RFC" "$(tal_item 1)" 1 --parallel 2 --cheap)"; LC1="$LRC/L1"
check "Z-CHa lane-create --cheap records cheap in lane.json" "$(jq -c '.cheap' "$LC1/.supervisor/lane.json")" true
has "Z-CHb … and says so" "$out" "cheap=on"
run lane-create "$RFC" "$(tal_item 2)" 2 --parallel 2 >/dev/null; LC2="$LRC/L2"
check "Z-CHc without --cheap lane.json has no cheap key" "$(jq -c 'has("cheap")' "$LC2/.supervisor/lane.json")" false
STUB_MODE=die LOOMWRIGHT_LANE_RECHECK_S=0 run lane-launch "$LC1" --owner-command "$OWN" >/dev/null; wait_gone "$LC1"
check "Z-CHd the launch command carries --cheap" "$(grep '^STDIN' "$STUB_LOG" | tail -1)" "STDIN {\"type\":\"user\",\"message\":{\"role\":\"user\",\"content\":\"/loomwright:automate --backlog .supervisor/lane-backlog.md --cheap\"}}"
STUB_MODE=die LOOMWRIGHT_LANE_RECHECK_S=0 run lane-launch "$LC2" --owner-command "$OWN" >/dev/null; wait_gone "$LC2"
hasnt "Z-CHe a lane created without --cheap launches without it" "$(grep '^STDIN' "$STUB_LOG" | tail -1)" "--cheap"
printf '# Automate Run: %s-L1\n\n## Progress\n- picked reqs/a.md\n' "$PARENTC" > "$LC1/.supervisor/automate/$PARENTC-L1.md"
LOOMWRIGHT_LANE_RECHECK_S=0 run lane-launch "$LC1" --owner-command "/automate --resume $PARENTC" --resume-run "$PARENTC-L1" >/dev/null; wait_gone "$LC1"
has "Z-CHf --resume-run resumes the last session …" "$(grep '^ARGS' "$STUB_LOG" | tail -1)" "[--resume] [sess-123]"
has "Z-CHg … with --cheap on the resume command (no coordinator re-pass)" "$(grep '^STDIN' "$STUB_LOG" | tail -1)" "/loomwright:automate --resume $PARENTC-L1 --cheap"
STUB_RESUME_FAIL=1 LOOMWRIGHT_LANE_RECHECK_S=0 run lane-launch "$LC1" --owner-command "/automate --resume $PARENTC" --resume-run "$PARENTC-L1" >/dev/null; wait_gone "$LC1"
hasnt "Z-CHh the fresh-session fallback …" "$(grep '^ARGS' "$STUB_LOG" | tail -1)" "[--resume]"
has "Z-CHi … keeps --cheap too" "$(grep '^STDIN' "$STUB_LOG" | tail -1)" "/loomwright:automate --resume $PARENTC-L1 --cheap"
printf '# Automate Run: %s-L2\n\n## Progress\n- picked reqs/b.md\n' "$PARENTC" > "$LC2/.supervisor/automate/$PARENTC-L2.md"
LOOMWRIGHT_LANE_RECHECK_S=0 run lane-launch "$LC2" --owner-command "/automate --resume $PARENTC" --resume-run "$PARENTC-L2" >/dev/null; wait_gone "$LC2"
hasnt "Z-CHj a lane without cheap resumes without --cheap" "$(grep '^STDIN' "$STUB_LOG" | tail -1)" "--cheap"
# --continue sends no new command: the lane's session already holds its launch command (Z-CHd), and the
# in-lane driver reads lane.json itself (test-automate-next-step.sh)
LOOMWRIGHT_LANE_RECHECK_S=0 run lane-launch "$LC1" --owner-command "/automate --resume $PARENTC" --continue >/dev/null; wait_gone "$LC1"
has "Z-CHk --continue sends only the fixed continue message" "$(grep '^STDIN' "$STUB_LOG" | tail -1)" "continue where you left off"
# --no-cheap (the coordinator resumed with it) removes cheap from lane.json before the spawn — every lane-launch
# form — so the command it sends carries no --cheap; a lane without the key keeps lane.json byte-unchanged
out="$(LOOMWRIGHT_LANE_RECHECK_S=0 run lane-launch "$LC1" --owner-command "/automate --resume $PARENTC --no-cheap" --resume-run "$PARENTC-L1" --no-cheap)"; wait_gone "$LC1"
check "Z-CHl lane-launch --no-cheap removes cheap from lane.json" "$(jq -c 'has("cheap")' "$LC1/.supervisor/lane.json")" false
has "Z-CHm … says so" "$out" "cheap removed from lane.json (--no-cheap)"
hasnt "Z-CHn … and the resume command it sends carries no --cheap" "$(grep '^STDIN' "$STUB_LOG" | tail -1)" "--cheap"
has "Z-CHo … the lane's own resume command" "$(grep '^STDIN' "$STUB_LOG" | tail -1)" "/loomwright:automate --resume $PARENTC-L1"
LOOMWRIGHT_LANE_RECHECK_S=0 run lane-launch "$LC1" --owner-command "/automate --resume $PARENTC" --resume-run "$PARENTC-L1" >/dev/null; wait_gone "$LC1"
hasnt "Z-CHp a later lane-launch without --no-cheap stays off (lane.json is the record)" "$(grep '^STDIN' "$STUB_LOG" | tail -1)" "--cheap"
jq '. + {cheap: true}' "$LC1/.supervisor/lane.json" > "$T/lc1.json" && mv "$T/lc1.json" "$LC1/.supervisor/lane.json"
LOOMWRIGHT_LANE_RECHECK_S=0 run lane-launch "$LC1" --owner-command "/automate --resume $PARENTC --no-cheap" --continue --no-cheap >/dev/null; wait_gone "$LC1"
check "Z-CHq --continue --no-cheap removes it too" "$(jq -c 'has("cheap")' "$LC1/.supervisor/lane.json")" false
SUMC2="$(cksum < "$LC2/.supervisor/lane.json")"
LOOMWRIGHT_LANE_RECHECK_S=0 run lane-launch "$LC2" --owner-command "/automate --resume $PARENTC --no-cheap" --resume-run "$PARENTC-L2" --no-cheap >/dev/null; wait_gone "$LC2"
check "Z-CHr --no-cheap on a lane without cheap leaves lane.json byte-unchanged" "$(cksum < "$LC2/.supervisor/lane.json")" "$SUMC2"
# a REFUSED launch (here: --resume-run of another run — the own-run check) never clears it: the clear runs only once
# the form's refusals have passed
jq '. + {cheap: true}' "$LC1/.supervisor/lane.json" > "$T/lc1.json" && mv "$T/lc1.json" "$LC1/.supervisor/lane.json"
out="$(LOOMWRIGHT_LANE_RECHECK_S=0 run lane-launch "$LC1" --owner-command "/automate --resume $PARENTC --no-cheap" --resume-run "$PARENTC-L9" --no-cheap)"
has "Z-CHs a refused --no-cheap launch is refused" "$out" "resumes only its own run"
check "Z-CHt … and leaves cheap in lane.json" "$(jq -c '.cheap' "$LC1/.supervisor/lane.json")" true

# Z-F2 a HELD answer is kept coordinator-side (validated answers + note + via, never an owner command),
# shown as answer_pending, and delivered ONLY by the delivery form under a current-session owner command
t5set() { awk -F'\t' -v OFS='\t' -v l="$1" -v c="$2" -v v="$3" '$1 == l { $c = v } { print }' "$P/.supervisor/automate/$PARENT5.lanes" > "$T/t5" && mv "$T/t5" "$P/.supervisor/automate/$PARENT5.lanes"; }
run lane-create "$RF5" "$(tal_item 3)" 3 >/dev/null; L53="$LR5/L3"; zq "$L53" toolu_z2 sess-z2
t5set L3 8 launched; t5set L3 9 "$(date -u +%Y-%m-%dT%H:%M:%SZ)"
PF53="$P/.supervisor/automate/$PARENT5.L3.answer-pending.json"; AF53="$L53/.supervisor/inbox/answers/toolu_z2.json"
z2() { printf '%s' "$1" | bash "$S" lane-answer "$L53" toolu_z2 "${@:2}" 2>&1; }
n2="$(claude_calls)"
out="$(STUB_LOAD=busy z2 '{"answers":{"0":"Red","1":"A,B"},"note":"small diff"}' --owner-command "$OWN" --via test)"; rc=$?
check "Z-F2a load busy ⇒ HELD (exit 4)" "$rc:$(printf '%s\n' "$out" | head -1)" "4:lane-launch: HELD — L3 — load busy"
check "Z-F2b the validated answer is KEPT coordinator-side (answers, note, via)" \
  "$(jq -c '[.tool_use_id, .answers["0"], .answers["1"], .note, .via]' "$PF53" 2>/dev/null)" '["toolu_z2","Red","A,B","small diff","test"]'
check "Z-F2c … and the pending file holds no owner command" "$(grep -cF "$OWN" "$PF53" 2>/dev/null | tr -d ' '):$(jq -r 'keys | map(select(test("owner"))) | length' "$PF53" 2>/dev/null)" "0:0"
check "Z-F2d nothing written into the lane, nothing spawned" "$([ -e "$AF53" ] && echo written || echo none):$(( $(claude_calls) - n2 ))" "none:0"
J="$(bash "$S" lane-status "$RF5" --json 2>/dev/null)"
check "Z-F2e lane-status shows the lane as answer_pending" "$(jq -r '.lanes[] | select(.lane == "L3") | .state' <<<"$J")" answer_pending
out="$(run lane-status "$RF5")"
has "Z-F2f … plain view names the delivery form" "$out" "L3  answer_pending"
check "Z-F2g lane-status (observation) delivered nothing, spawned nothing" "$([ -e "$AF53" ] && echo written || echo none):$(( $(claude_calls) - n2 ))" "none:0"
out="$(LOOMWRIGHT_LANE_RECHECK_S=0 run lane-answer "$L53" --deliver-pending)"; rc=$?
check "Z-F2h a pending file with NO current-session owner command is NOT delivered (BLOCKED, exit 3)" "$rc:$(printf '%s\n' "$out" | head -1)" "3:lane-launch: BLOCKED — L3 — no owner-invoked command — need the owner"
check "Z-F2i … nothing written into the lane, nothing spawned, the answer still pending" \
  "$([ -e "$AF53" ] && echo written || echo none):$(( $(claude_calls) - n2 )):$([ -s "$PF53" ] && echo kept || echo gone)" "none:0:kept"
out="$(STUB_LOAD=busy run lane-answer "$L53" --deliver-pending --owner-command "/automate --resume $PARENT5")"; rc=$?
check "Z-F2j still busy at delivery ⇒ HELD again, pending kept" "$rc:$([ -s "$PF53" ] && echo kept || echo gone):$([ -e "$AF53" ] && echo written || echo none)" "4:kept:none"
out="$(LOOMWRIGHT_LANE_RECHECK_S=0 run lane-answer "$L53" --deliver-pending --owner-command "/automate --resume $PARENT5")"; rc=$?
check "Z-F2k the delivery form under the poll's owner command delivers (exit 0)" "$rc:$(( $(claude_calls) - n2 ))" "0:1"
check "Z-F2l … the answer file carries the stored labels and note" "$(jq -c '[.answers["Which color?"], .answers["Which extras?"], .note]' "$AF53" 2>/dev/null)" '["Red","A,B","small diff"]'
check "Z-F2m … the pending file is gone" "$([ -e "$PF53" ] && echo kept || echo gone)" gone
has "Z-F2n … and resumes the deferred session" "$(grep '^ARGS' "$STUB_LOG" | tail -1)" "[--resume] [sess-z2]"
wait_gone "$L53"
# a planted pending file (any process that can write the primary's .supervisor/automate/) is re-checked
run lane-create "$RF5" "$(tal_item 4)" 4 >/dev/null; L54="$LR5/L4"; zq "$L54" toolu_z3 sess-z3
PF54="$P/.supervisor/automate/$PARENT5.L4.answer-pending.json"; n2="$(claude_calls)"
printf '{"lane":"L4","tool_use_id":"toolu_z3","answers":{"0":"Purple","1":"A"},"note":null,"via":"x"}\n' > "$PF54"
out="$(LOOMWRIGHT_LANE_RECHECK_S=0 run lane-answer "$L54" --deliver-pending --owner-command "$OWN")"; rc=$?
check "Z-F2o a stored answer that is not one of the question's labels is refused" "$rc:$(printf '%s' "$out" | grep -c 'no longer matches' | tr -d ' ')" "1:1"
check "Z-F2p … nothing written into the lane, nothing spawned, the stale file discarded" \
  "$([ -e "$L54/.supervisor/inbox/answers/toolu_z3.json" ] && echo written || echo none):$(( $(claude_calls) - n2 )):$([ -e "$PF54" ] && echo kept || echo gone)" "none:0:gone"
printf '{"lane":"L4","tool_use_id":"toolu_zz","answers":{"0":"Red","1":"A"},"note":null,"via":"x"}\n' > "$PF54"
out="$(LOOMWRIGHT_LANE_RECHECK_S=0 run lane-answer "$L54" --deliver-pending --owner-command "$OWN")"; rc=$?
check "Z-F2q a stored answer for a tool_use_id the lane is not deferred on is refused" "$rc:$([ -e "$L54/.supervisor/inbox/answers/toolu_zz.json" ] && echo written || echo none):$(( $(claude_calls) - n2 ))" "1:none:0"
# Z-F2r..w (fix-now F-1/F-4) a HELD answer sets the table's state column to held_for_load; after its
# pending file is DISCARDED the lane's question is unanswered again, so lane-status must read
# awaiting_input (the question relayed), never held_for_load (which hides it and invites a fresh launch).
t5set L4 8 launched; t5set L4 9 "$(date -u +%Y-%m-%dT%H:%M:%SZ)"; n2="$(claude_calls)"
z4() { printf '%s' "$1" | bash "$S" lane-answer "$L54" toolu_z3 "${@:2}" 2>&1; }
out="$(STUB_LOAD=busy z4 '{"answers":{"0":"Red","1":"A"}}' --owner-command "$OWN" --via 'a b;c')"; rc=$?
check "Z-F2r fixture: HELD keeps the answer; a via that is not a short client token is stored as cli" "$rc:$(jq -r '.via' "$PF54" 2>/dev/null)" "4:cli"
out="$(STUB_LOAD=busy z4 '{"answers":{"0":"Blue","1":"B"}}' --owner-command "$OWN")"; rc=$?
check "Z-F2s a second HELD answer for the same question replaces the kept one (last write wins)" "$rc:$(jq -c '[.answers["0"], .answers["1"]]' "$PF54" 2>/dev/null)" '4:["Blue","B"]'
check "Z-F2t fixture: the table's state column reads held_for_load" "$(awk -F'\t' '$1 == "L4" { print $8 }' "$P/.supervisor/automate/$PARENT5.lanes")" held_for_load
jq -c '.answers["0"] = "Purple"' "$PF54" > "$PF54.t" && mv "$PF54.t" "$PF54"
out="$(LOOMWRIGHT_LANE_RECHECK_S=0 run lane-answer "$L54" --deliver-pending --owner-command "$OWN")"; rc=$?
check "Z-F2u fixture: the stale pending answer is discarded" "$rc:$([ -e "$PF54" ] && echo kept || echo gone):$(( $(claude_calls) - n2 ))" "1:gone:0"
J="$(bash "$S" lane-status "$RF5" --json 2>/dev/null)"
check "Z-F2v after the discard lane-status reads awaiting_input (the question shows again), not held_for_load" \
  "$(jq -r '.lanes[] | select(.lane == "L4") | .state + " " + (.questions | map(.id) | join(","))' <<<"$J")" "awaiting_input toolu_z3"
has "Z-F2w … the reason still names the last launch's hold" "$(jq -r '.lanes[] | select(.lane == "L4") | .reason' <<<"$J")" "last launch held for load: load busy"

# Z-F11 wave end with an UNMERGED done stamp: convert → PR closed unmerged → lane-remove --abandon.
# The lane is removable with no hand step, and the metadata branch (a fake remote the meta-sync stub
# keeps) never receives a done claim or a jobs/done/ brief for the unmerged work. trail-pr and its
# evidence gate are the REAL scripts (a copy whose setup-memory.sh reads branch mode on).
# SC (the real scripts copy, branch mode on), REMOTE11, meta-f11.sh and gh-f11 are set in 00-shared.sh.
f11() { LOOMWRIGHT_LANES_META_SYNC="$T/meta-f11.sh" LOOMWRIGHT_LANES_HELPERS="$SC/automate-helpers.sh" LOOMWRIGHT_LANES_TRAIL="$SC/automate-helpers.sh" \
  LOOMWRIGHT_GH_BIN="$T/gh-f11" bash "$S" "$@" 2>&1; }
run lane-create "$RF5" "$(tal_item 5)" 5 >/dev/null; L55="$LR5/L5"; R11=".supervisor/requirements/t/x.md"; PR11="https://github.com/o/r/pull/55"
LOOMWRIGHT_LANE_RECHECK_S=0 run lane-launch "$L55" --owner-command "$OWN" >/dev/null; wait_gone "$L55"
mkdir -p "$L55/.supervisor/requirements/t" "$L55/.supervisor/jobs/done"
printf '# x\n\n## Status: pending\n\n## Status: done\n<!-- loomwright:requirement-closeout -->\n- **PR:** %s\n' "$PR11" > "$L55/$R11"
printf '# brief\n- **Source requirement:** %s\n\n## Outcome\n- **PR:** %s\n' "$R11" "$PR11" > "$L55/.supervisor/jobs/done/2026-10-08-x.md"
printf '# Automate Run: %s-L5\n\n## Status: paused\n\n## Queue\n- [ ] %s\n\n## Current\n- item: %s | status: ready_for_release | pr: %s | branch: f\n- pause_reason: ready_for_release\n\n## Progress\n- drain READY\n' \
  "$PARENT5" "$R11" "$R11" "$PR11" > "$L55/.supervisor/automate/$PARENT5-L5.md"
printf '# Merge readiness\n- score: 3/5\n' > "$L55/.supervisor/automate/$PARENT5-L5.merge-readiness.md"
out="$(STUB_PR_STATE=OPEN f11 lane-convert-ready "$L55")"; rc=$?
check "Z-F11a wave-end conversion with the PR still open exits 0" "$rc" 0
has "Z-F11b … the gated trail names the unmerged done stamp as excluded" "$out" "excluded $R11 — pr not merged"
check "Z-F11c … and nothing on the metadata branch carries it or a done/ brief" \
  "$([ -e "$REMOTE11/$R11" ] && echo req || echo noreq):$(ls "$REMOTE11/.supervisor/jobs/done" 2>/dev/null | wc -l | tr -d ' ')" "noreq:0"
check "Z-F11d … the run file and the readiness report were pushed" \
  "$([ -f "$REMOTE11/.supervisor/automate/$PARENT5-L5.md" ] && [ -f "$REMOTE11/.supervisor/automate/$PARENT5-L5.merge-readiness.md" ] && echo pushed)" pushed
out="$(STUB_PR_STATE=OPEN f11 lane-remove "$L55")"
has "Z-F11e an open PR's lane still refuses removal (its done stamp is unpushed by design)" "$out" "metadata not pushed"
out="$(STUB_PR_STATE=CLOSED f11 lane-remove "$L55" --abandon)"; rc=$?
check "Z-F11f PR closed unmerged ⇒ lane-remove --abandon removes the lane with no hand step" "$rc:$([ -d "$L55" ] && echo kept || echo removed)" "0:removed"
check "Z-F11f2 the end record (ended.sh): a closed PR abandoned reads stopped / pr_closed" \
  "$(jq -c '[.via, .outcome, .reason_code]' "$LR5/L5.ended.json" 2>&1)" '["abandon","stopped","pr_closed"]'
EMD="$(printf '\342\200\224')"
check "Z-F11g the metadata branch holds the reconcile-status ABANDONED stamp shape" \
  "$(grep -c "^## Status: done_with_escalation $EMD ABANDONED (- \[x\] $R11  # abandoned: " "$REMOTE11/$R11" 2>/dev/null | tr -d ' ')" 1
check "Z-F11h … and no other done heading (no done claim for the unmerged PR)" \
  "$(grep -E '^## Status:[[:space:]]*done' "$REMOTE11/$R11" 2>/dev/null | grep -vc "ABANDONED (- \[x\] " | tr -d ' ')" 0
check "Z-F11i … no jobs/done/ brief; the brief rides under jobs/failed/" \
  "$(ls "$REMOTE11/.supervisor/jobs/done" 2>/dev/null | wc -l | tr -d ' '):$(ls "$REMOTE11/.supervisor/jobs/failed" 2>/dev/null | tr '\n' ' ')" "0:2026-10-08-x.md "
has "Z-F11j the parent run file records the abandon with the real state" "$(cat "$RF5")" "lane abandoned: L5 ($PARENT5-L5) — state gone;"

# ---- AB: a merged lane is closed out by lane-convert-ready's re-run (automate-followups/38) ----------
# lane-convert-ready on `ready_for_release` converts with NO closeout; its `awaiting_merge` re-run runs
# `closeout <run file> <item> <## Current pr> --no-trail` inside the lane, under the launch lock and
# BEFORE the pushes (evidence-gated: an OPEN PR ⇒ nothing written); a MERGED re-run stamps the
# requirement, checks the item off, reconciles ## Current to done / awaiting_go and the wave-end push
# carries all of it; a re-run after that (`done` / `awaiting_go`) retries only the pushes. The scripts
# are the REAL copy $SC (branch mode on, Z-F11); a spy dispatcher in front of it records every call.
# The AB spies (ab-gh, ab-spy.sh, the abh/ holder shim) and T_ABGH / T_ABSPY / T_ABENV / T_ABHOLD are set in 00-shared.sh.
# holder_pinned <label> — every recorded HOLDER is numeric and equals that process's own SELF pid.
holder_pinned() { awk -v l="$1" '$1 == l { n++; h = $2; s = $3; sub(/^HOLDER=/, "", h); sub(/^SELF=/, "", s); if (h !~ /^[0-9]+$/ || h != s) bad++ }
  END { print ((n > 0 && !bad) ? "pinned" : "unpinned(" n + 0 "," bad + 0 ")") }' "$T_ABHOLD" 2>/dev/null; }
ab() { REMOTE11="$T/remote-ab" LOOMWRIGHT_LANES_META_SYNC="$T/meta-f11.sh" LOOMWRIGHT_LANES_HELPERS="${AB_HELPERS:-$SC/automate-helpers.sh}" \
  LOOMWRIGHT_LANES_TRAIL="$T/ab-spy.sh" LOOMWRIGHT_GH_BIN="$T/ab-gh" bash "$S" "$@" 2>&1; }
# ab_lane <n> <item> <pr> — a launched-then-exited lane holding <item> pending (its af/37-shaped prose
# quotes the sentinel inline) and a jobs/done/ brief pointing at it.
ab_lane() {
  run lane-create "$RF5" "$(tal_item "$1")" "$1" >/dev/null; ABL="$LR5/L$1"; ABRF="$ABL/.supervisor/automate/$PARENT5-L$1.md"
  LOOMWRIGHT_LANE_RECHECK_S=0 run lane-launch "$ABL" --owner-command "$OWN" >/dev/null; wait_gone "$ABL"
  mkdir -p "$ABL/$(dirname "$2")" "$ABL/.supervisor/jobs/done"
  printf '# ab\n\n## Status: pending\n\n## Problem\nThe old guard matched `<!-- loomwright:requirement-closeout -->` quoted in prose.\n' > "$ABL/$2"
  printf '# brief\n- **Source requirement:** %s\n\n## Outcome\n- **PR:** %s\n' "$2" "$3" > "$ABL/.supervisor/jobs/done/2026-10-10-L$1.md"
}
ab_rf() { # <runfile> <lane n> <item> <pr> <status> <pause_reason>
  printf '# Automate Run: %s-L%s\n\n## Status: paused\n\n## Source\n- backlog: lane\n\n## Run Config\n- limit: 1\n\n## Queue\n- [ ] %s\n\n## Current\n- item: %s | status: %s | pr: %s | branch: feature/ab\n- pause_reason: %s\n\n## Progress\n- 2026-10-10T00:00:00Z drain READY\n' \
    "$PARENT5" "$2" "$3" "$3" "$5" "$4" "$6" > "$1"
}
RAB=".supervisor/requirements/t/ab.md"; PRAB="https://github.com/o/r/pull/57"
ab_lane 7 "$RAB" "$PRAB"; L57="$ABL"; RFAB="$ABRF"
ab_rf "$RFAB" 7 "$RAB" "$PRAB" ready_for_release ready_for_release
: > "$T_ABSPY"; QAB="$(cksum < "$L57/$RAB")"
out="$(STUB_PR_STATE=OPEN ab lane-convert-ready "$L57")"; rc=$?
check "AB1 ready_for_release converts (exit 0) to awaiting_merge" "$rc:$(cur_line "$RFAB")" \
  "0:- item: $RAB | status: awaiting_merge | pr: $PRAB | branch: feature/ab|- pause_reason: awaiting_merge|"
check "AB1b … with NO closeout call (spy) and no done stamp" "$(grep -c '^closeout ' "$T_ABSPY" | tr -d ' '):$(cksum < "$L57/$RAB")" "0:$QAB"
SAB="$(cksum < "$RFAB")"; : > "$T_ABENV"
out="$(CLAUDECODE=1 CLAUDE_PID=$$ STUB_PR_STATE=OPEN ab lane-convert-ready "$L57")"; rc=$?
check "AB2 awaiting_merge re-run, PR still OPEN: exit 0, closeout called once with --no-trail inside the lane" \
  "$rc:$(grep -cxF "closeout $RFAB $RAB $PRAB --no-trail" "$T_ABSPY" | tr -d ' ')" "0:1"
has "AB2b … its evidence gate line echoed indented" "$out" "  closeout: skipped — pr not merged (awaiting_merge)"
check "AB2c … nothing written (requirement + run file byte-unchanged)" "$(cksum < "$L57/$RAB"):$(cksum < "$RFAB")" "$QAB:$SAB"
has "AB2d … the push still names the unmerged exclusion" "$out" "/2026-10-10-L7.md — pr not merged"
has "AB2e … and the last line says the closeout waits for the merge (not a leftover)" "$(printf '%s\n' "$out" | tail -n1)" "; closeout waits for the merge — pr not merged (awaiting_merge)"
# AB2f the lane closeout is a FRESH run-lock acquire (no --session-id), so it runs with the host identity
# unset, as the merge watcher does — else a crashed closeout's lock would name the coordinator as holder.
check "AB2f … and that closeout ran with the host identity vars unset (coordinator had them set)" "$(cat "$T_ABENV")" "CC=unset PID=unset"
check "AB2g … and its LOOMWRIGHT_HOLDER_PID is the closeout process's own pid (the run-lock holder pin)" "$(holder_pinned closeout)" pinned
# AB2h (#659) the unmerged re-run is the documented wait, not a close-out leftover: run from a git
# checkout (the coordinator's primary) with script events on, it reports no automate-closeout event —
# the old code classified the gate skip and sent a `leftover_gate` warn every time it was retried.
T_ABEV="$T/ab-events.jsonl"; : > "$T_ABEV"
out="$(cd "$L57" && LOOMWRIGHT_SCRIPT_EVENTS=1 LOOMWRIGHT_SCRIPT_EVENT_TEE="$T_ABEV" STUB_PR_STATE=OPEN ab lane-convert-ready "$L57")"; rc=$?
check "AB2h … exit 0, last line says the closeout waits for the merge, and no automate-closeout event was sent" \
  "$rc:$(printf '%s\n' "$out" | tail -n1 | grep -c '; closeout waits for the merge — pr not merged (awaiting_merge)$' | tr -d ' '):$(grep -c '"automate-closeout"' "$T_ABEV" | tr -d ' ')" "0:1:0"
: > "$T_ABHOLD"
out="$(AB_HELPERS="$T/abh/automate-helpers.sh" STUB_PR_STATE=MERGED ab lane-convert-ready "$L57")"; rc=$?
printf '%s\n' "$out" | sed 's/^/       | /'
check "AB3 merged re-run exits 0 and its last line reads closeout complete" "$rc:$(printf '%s\n' "$out" | tail -n1 | grep -c '; closeout complete$' | tr -d ' ')" "0:1"
has "AB3b … closeout stamped the lane's requirement (a quoted sentinel is not a stamp)" "$out" "  closeout: stamped — $RAB"
has "AB3c … ran with --no-trail" "$out" "  trail-pr: skipped — --no-trail"
hasnt "AB3d … and the wave-end push no longer excludes the requirement" "$out" "excluded $RAB — pr not merged"
# ab_blocks <file> — sentinel-led done headings. closeout also rewrites the first heading, which is not a stamp block.
ab_blocks() { grep -A1 -xF '<!-- loomwright:requirement-closeout -->' "$1" | grep -cE '^## Status:[[:space:]]*done' | tr -d ' '; }
check "AB3e the lane requirement carries ONE sentinel-led ## Status: done" \
  "$(grep -A1 -xF '<!-- loomwright:requirement-closeout -->' "$L57/$RAB" | tr '\n' '|'):$(ab_blocks "$L57/$RAB")" \
  "<!-- loomwright:requirement-closeout -->|## Status: done|:1"
# AB3f/AB3g/AB4b — parallel-automate/21 A1: the merged re-run now also runs finalize-empty (branch mode),
# which writes `## Status: done` and `pause_reason: null`; before A1 the lane stayed done / awaiting_go.
check "AB3f the lane run file reads - [x] <item> and ## Current done (no current-set after closeout; A1 finalize ⇒ pause_reason null)" \
  "$(grep -cxF -- "- [x] $RAB" "$RFAB" | tr -d ' '):$(cur_line "$RFAB")" "1:- item: $RAB | status: done | pr: $PRAB | branch: feature/ab|- pause_reason: null|"
check "AB3g the PUSHED run file carries both" \
  "$(grep -cxF -- "- [x] $RAB" "$T/remote-ab/.supervisor/automate/$PARENT5-L7.md" 2>/dev/null | tr -d ' '):$(cur_line "$T/remote-ab/.supervisor/automate/$PARENT5-L7.md" 2>/dev/null)" \
  "1:- item: $RAB | status: done | pr: $PRAB | branch: feature/ab|- pause_reason: null|"
check "AB3h the PUSHED requirement carries the done stamp" "$(ab_blocks "$T/remote-ab/$RAB" 2>/dev/null | tr -d ' ')" 1
check "AB3k the merged re-run's closeout AND its NAME=VALUE-led finalize-empty each ran with LOOMWRIGHT_HOLDER_PID = their own pid" \
  "$(holder_pinned closeout):$(holder_pinned finalize-empty)" "pinned:pinned"
ab_co="$(grep -n '^closeout ' "$T_ABSPY" | tail -n1 | cut -d: -f1)"; ab_tp="$(grep -n '^trail-pr ' "$T_ABSPY" | tail -n1 | cut -d: -f1)"
check "AB3i closeout ran BEFORE the wave-end trail push (spy order)" "$([ -n "$ab_co" ] && [ -n "$ab_tp" ] && [ "$ab_co" -lt "$ab_tp" ] && echo before)" before
check "AB3j no launch lock left behind" "$(ls -d "$P/.supervisor/automate/$PARENT5.lanes".L7.launch.lock 2>/dev/null | wc -l | tr -d ' ')" 0
SAB="$(cksum < "$RFAB")"; nco="$(grep -c '^closeout ' "$T_ABSPY" | tr -d ' ')"; : > "$META_LOG"
out="$(STUB_PR_STATE=MERGED ab lane-convert-ready "$L57")"; rc=$?
check "AB4 a re-run on a closed-out (A1: finalized) lane is NOT refused (exit 0)" "$rc" 0
has "AB4b … it names that state and retries only the pushes" "$out" "already closed out and finalized (## Status: done) — retrying the metadata push only"
check "AB4c … no second closeout, no current-set (run file byte-unchanged), the pushes ran" \
  "$(grep -c '^closeout ' "$T_ABSPY" | tr -d ' '):$(cksum < "$RFAB"):$(grep -c ' push ' "$META_LOG" | tr -d ' ')" "$nco:$SAB:2"
out="$(ab lane-status "$RF5")"; rc=$?
check "AB5 lane-status reads the closed-out lane without error" "$rc:$(printf '%s\n' "$out" | grep -c 'L7' | tr -d ' ' | sed 's/^[1-9][0-9]*$/seen/')" "0:seen"
out="$(ab lane-park-notify "$RFAB")"; rc=$?
check "AB5b lane-park-notify keeps skipping a non-ready_for_release file" "$rc:$(printf '%s' "$out" | grep -c '^lane-park-notify: skipped — ' | tr -d ' ')" "0:1"
out="$(ab lane-remove "$L57")"; rc=$?
check "AB5c lane-remove passes after the closed-out lane's push and removes it" "$rc:$([ -d "$L57" ] && echo kept || echo removed)" "0:removed"
# AB6 a closeout leftover inside the lane (its sync refused: the lane clone is on another branch) is
# echoed and named in the last line, and never changes the exit code; the stamp still lands.
RAB8=".supervisor/requirements/t/ab8.md"; PRAB8="https://github.com/o/r/pull/58"
ab_lane 8 "$RAB8" "$PRAB8"; L58="$ABL"; RFAB8="$ABRF"
git -C "$L58" checkout -q -b scratch
ab_rf "$RFAB8" 8 "$RAB8" "$PRAB8" awaiting_merge awaiting_merge
out="$(STUB_PR_STATE=MERGED ab lane-convert-ready "$L58")"; rc=$?
check "AB6 a closeout sync leftover in the lane keeps exit 0" "$rc" 0
has "AB6b … the sync skip is echoed indented" "$out" "  closeout: skipped — primary checkout is on scratch (neither main nor the PR head)"
has "AB6c … and named in the last line" "$(printf '%s\n' "$out" | tail -n1)" "; closeout leftover: sync — skipped — primary checkout is on scratch (neither main nor the PR head)"
check "AB6d … the requirement is still stamped" "$(ab_blocks "$L58/$RAB8")" 1

# AB7 an awaiting_merge re-run whose ## Current carries no pr: closeout is not run, and the last line says so.
RAB9=".supervisor/requirements/t/ab9.md"
ab_lane 9 "$RAB9" "-"; L59="$ABL"; RFAB9="$ABRF"
ab_rf "$RFAB9" 9 "$RAB9" null awaiting_merge awaiting_merge
nco="$(grep -c '^closeout ' "$T_ABSPY" | tr -d ' ')"
out="$(STUB_PR_STATE=MERGED ab lane-convert-ready "$L59")"; rc=$?
check "AB7 no ## Current pr ⇒ exit 0, no closeout call" "$rc:$(grep -c '^closeout ' "$T_ABSPY" | tr -d ' ')" "0:$nco"
has "AB7b … and the last line says closeout was not run" "$(printf '%s\n' "$out" | tail -n1)" "; closeout not run (## Current has no pr)"
# AB8 metadata mode off: the merged re-run still closes the lane out; the mode-off line gains only the summary.
RAB10=".supervisor/requirements/t/ab10.md"; PRAB10="https://github.com/o/r/pull/60"
ab_lane 10 "$RAB10" "$PRAB10"; L510="$ABL"; RFAB10="$ABRF"
ab_rf "$RFAB10" 10 "$RAB10" "$PRAB10" awaiting_merge awaiting_merge
mkdir -p "$L510/.supervisor/inbox/owner-notes"   # an owner note the lane never read (13b-lane-note.sh LN10 is the helper alone)
printf '{"schema_version":1,"id":"note-20261225T120000Z-00000001","run_id":"r","note":"a","at":"2026-12-25T12:00:00Z"}\n' > "$L510/.supervisor/inbox/owner-notes/note-20261225T120000Z-00000001.json"
out="$(STUB_MODE_LINE=off STUB_PR_STATE=MERGED ab lane-convert-ready "$L510")"; rc=$?
check "AB8 mode off: the merged re-run exits 0 with the mode-off line (naming the state it reads) + the closeout summary" "$rc:$(printf '%s\n' "$out" | tail -n1)" \
  "0:lane-convert-ready: L10 reads done / awaiting_go (a re-run converts nothing) (metadata mode off — no metadata branch to push); closeout complete"
check "AB8c … and the owner note it never read is named closed unread and moved to closed/" \
  "$(printf '%s\n' "$out" | grep -c '^lane-convert-ready: L10 — owner note note-20261225T120000Z-00000001 closed unread')|$(ls "$L510/.supervisor/inbox/owner-notes/closed" 2>/dev/null)" "1|note-20261225T120000Z-00000001.json"
check "AB8b … and the lane requirement is stamped" "$(ab_blocks "$L510/$RAB10")" 1

# ---- E890: a lane parked escalated / failed / drain_died whose PR was closed unmerged reads `gone` ----
# Issue #890: lane-status ran its PR check only for the READY parks, so an escalated lane whose PR the
# owner closed kept reading `escalated`, and lane-remove --abandon (which records only a `gone` lane)
# refused it `metadata not pushed` forever. Same real scripts ($SC, branch mode on) and fake metadata
# remote as Z-F11/AB, on a remote of its own.
mkdir -p "$T/remote-e890"
cat > "$T/e9-gh-fail" <<'EOF'
#!/usr/bin/env bash
echo "gh $*" >> "$T_ABGH"; exit 1
EOF
chmod +x "$T/e9-gh-fail"
PARENT9E=automate-2026-11-11-120000; RF9E="$P/.supervisor/automate/$PARENT9E.md"; LR9E="$T/work/primary-lanes/$PARENT9E"
printf '# Automate Run: %s\n\n## Progress\n' "$PARENT9E" > "$RF9E"
# e9_lane <n> <item> <pr> — ab_lane's shape under this section's own parent (lane numbers are 1..10 per parent)
e9_lane() {
  run lane-create "$RF9E" "$(tal_item "$1")" "$1" >/dev/null; ABL="$LR9E/L$1"; ABRF="$ABL/.supervisor/automate/$PARENT9E-L$1.md"
  LOOMWRIGHT_LANE_RECHECK_S=0 run lane-launch "$ABL" --owner-command "$OWN" >/dev/null; wait_gone "$ABL"
  mkdir -p "$ABL/$(dirname "$2")" "$ABL/.supervisor/jobs/done"
  printf '# e890\n\n## Status: pending\n' > "$ABL/$2"
  printf '# brief\n- **Source requirement:** %s\n\n## Outcome\n- **PR:** %s\n' "$2" "$3" > "$ABL/.supervisor/jobs/done/2026-11-11-L$1.md"
}
e9_rf() { # <runfile> <lane n> <item> <pr> <status> <pause_reason> — ab_rf's shape under this parent
  printf '# Automate Run: %s-L%s\n\n## Status: paused\n\n## Source\n- backlog: lane\n\n## Run Config\n- limit: 1\n\n## Queue\n- [ ] %s\n\n## Current\n- item: %s | status: %s | pr: %s | branch: feature/e890\n- pause_reason: %s\n\n## Progress\n- 2026-11-11T00:00:00Z drain ESCALATED\n' \
    "$PARENT9E" "$2" "$3" "$3" "$5" "$4" "$6" > "$1"
}
e9() { REMOTE11="$T/remote-e890" LOOMWRIGHT_LANES_META_SYNC="$T/meta-f11.sh" LOOMWRIGHT_LANES_HELPERS="$SC/automate-helpers.sh" \
  LOOMWRIGHT_LANES_TRAIL="$SC/automate-helpers.sh" LOOMWRIGHT_GH_BIN="${E9_GH:-$T/ab-gh}" bash "${E9_S:-$S}" "$@"; }
# e9_read <lane> — "<state>|<pr_state>|<reason>" as lane-status --json reports that lane
e9_read() { e9 lane-status "$RF9E" --json 2>/dev/null | jq -r --arg l "$1" '.lanes[] | select(.lane == $l) | "\(.state)|\(.pr_state // "null")|\(.reason)"'; }
e9_views() { grep -c '^gh pr view' "$T_ABGH" 2>/dev/null | tr -d ' '; }

RE9=".supervisor/requirements/t/e890.md"; PRE9="https://github.com/o/r/pull/890"
e9_lane 1 "$RE9" "$PRE9"; LE9="$ABL"; RFE9="$ABRF"
e9_rf "$RFE9" 1 "$RE9" "$PRE9" escalated escalated
check "E890a escalated + PR OPEN ⇒ still escalated, PR read as awaiting_merge" \
  "$(STUB_PR_STATE=OPEN e9_read L1 | cut -d'|' -f1-2)" "escalated|awaiting_merge"
out="$(STUB_PR_STATE=MERGED e9_read L1)"
check "E890b escalated + PR merged by hand ⇒ reads merged (the next fleet-closeout closes it out)" "$(printf '%s' "$out" | cut -d'|' -f1-2)" "merged|merged"
check "E890c … and the reason names the park and the close-out, never a human check" "$(printf '%s' "$out" | cut -d'|' -f3-)" \
  "PR merged outside the run while parked escalated — the next fleet-closeout closes the lane out"
check "E890d escalated + PR unreadable ⇒ fails toward escalated, never gone" \
  "$(E9_GH="$T/e9-gh-fail" e9_read L1 | cut -d'|' -f1)" "escalated"
check "E890e escalated + PR CLOSED unmerged ⇒ gone" "$(STUB_PR_STATE=CLOSED e9_read L1)" "gone|gone|PR closed unmerged"
out="$(STUB_PR_STATE=CLOSED e9 lane-remove "$LE9" 2>&1)"; rc=$?
check "E890f plain lane-remove still refuses the gone lane (abandon is the owner's call)" \
  "$rc:$([ -d "$LE9" ] && echo kept || echo removed):$(printf '%s' "$out" | grep -c 'gone (PR closed unmerged)' | tr -d ' ')" "1:kept:1"
# E890f2 mutation control: without the derived-state read the refusal misdirects (the pre-fix message).
sed 's/ || \[ "\$rstate" = gone \]//' "$SB" > "$MUT/automate-lanes.sh"
out="$(E9_S="$MUT/automate-lanes.sh" STUB_PR_STATE=CLOSED e9 lane-remove "$LE9" 2>&1)"
check "E890f2 mutation: the derived-state read dropped ⇒ the refusal no longer names gone" \
  "$(grep -cF '|| [ "$rstate" = gone ] ||' "$MUT/automate-lanes.sh" | tr -d ' '):$(printf '%s' "$out" | grep -c 'gone (PR closed unmerged)' | tr -d ' ')" "0:0"
out="$(STUB_PR_STATE=CLOSED e9 lane-remove "$LE9" --stop --abandon 2>&1)"; rc=$?
check "E890g lane-remove --stop --abandon (the issue's repro command) removes the lane" "$rc:$([ -d "$LE9" ] && echo kept || echo removed)" "0:removed"
hasnt "E890h … with no 'metadata not pushed' refusal" "$out" "metadata not pushed"
check "E890i the metadata branch holds the ABANDONED stamp and no other done heading" \
  "$(grep -c "^## Status: done_with_escalation $EMD ABANDONED (- \[x\] $RE9  # abandoned: " "$T/remote-e890/$RE9" 2>/dev/null | tr -d ' '):$(grep -E '^## Status:[[:space:]]*done' "$T/remote-e890/$RE9" 2>/dev/null | grep -vc "ABANDONED (- \[x\] " | tr -d ' ')" "1:0"
check "E890j … the brief rides under jobs/failed/, none under jobs/done/" \
  "$(ls "$T/remote-e890/.supervisor/jobs/done" 2>/dev/null | wc -l | tr -d ' '):$(ls "$T/remote-e890/.supervisor/jobs/failed" 2>/dev/null | tr '\n' ' ')" "0:2026-11-11-L1.md "
has "E890k the parent run file records the abandon with the real state" "$(cat "$RF9E")" "lane abandoned: L1 ($PARENT9E-L1) — state gone;"

# E890l the other PR-carrying non-READY parks read gone the same way; a resumable rate_limit park does not.
RE92=".supervisor/requirements/t/e890b.md"; PRE92="https://github.com/o/r/pull/891"
e9_lane 2 "$RE92" "$PRE92"; LE92="$ABL"; RFE92="$ABRF"
for pk in failed drain_died; do
  e9_rf "$RFE92" 2 "$RE92" "$PRE92" "$pk" "$pk"
  check "E890l $pk + PR CLOSED unmerged ⇒ gone" "$(STUB_PR_STATE=CLOSED e9_read L2 | cut -d'|' -f1)" gone
  check "E890m $pk + PR OPEN ⇒ keeps the $pk park" "$(STUB_PR_STATE=OPEN e9_read L2 | cut -d'|' -f1)" "$pk"
  check "E890m2 $pk + PR merged by hand ⇒ merged, the park named" "$(STUB_PR_STATE=MERGED e9_read L2)" \
    "merged|merged|PR merged outside the run while parked $pk — the next fleet-closeout closes the lane out"
done
e9_rf "$RFE92" 2 "$RE92" "$PRE92" rate_limit rate_limit
check "E890n rate_limit (resumable, not ended) + PR CLOSED ⇒ keeps rate_limit" "$(STUB_PR_STATE=CLOSED e9_read L2 | cut -d'|' -f1)" rate_limit
# E890o an escalated park with no PR makes no gh call and keeps its park.
e9_rf "$RFE92" 2 "$RE92" null escalated escalated
v0="$(e9_views)"; st="$(STUB_PR_STATE=CLOSED e9_read L2 | cut -d'|' -f1-2)"
check "E890o escalated with no PR ⇒ escalated, no pr_state, no gh pr view" "$st:$(( $(e9_views) - v0 ))" "escalated|null:0"

# E890p mutation control: the pre-fix PR check (READY parks only) reproduces the issue — an escalated
# lane whose PR closed unmerged keeps reading escalated, so --abandon cannot take its abandon branch.
sed 's/awaiting_merge|ready_for_release|escalated|failed|drain_died)/awaiting_merge|ready_for_release)/' "$SB" > "$MUT/automate-lanes.sh"
check "E890p mutation narrowed the PR check to the READY parks" \
  "$(grep -c 'awaiting_merge|ready_for_release|escalated|failed|drain_died)' "$MUT/automate-lanes.sh" | tr -d ' ')" 0
e9_rf "$RFE92" 2 "$RE92" "$PRE92" escalated escalated
check "E890q mutation: escalated + PR CLOSED reads escalated (the #890 bug)" \
  "$(E9_S="$MUT/automate-lanes.sh" STUB_PR_STATE=CLOSED e9_read L2 | cut -d'|' -f1)" escalated
out="$(E9_S="$MUT/automate-lanes.sh" STUB_PR_STATE=CLOSED e9 lane-remove "$LE92" --abandon 2>&1)"; rc=$?
check "E890r mutation: lane-remove --abandon refuses and keeps the lane" "$rc:$([ -d "$LE92" ] && echo kept || echo removed)" "1:kept"
# E890s a dead lane (process gone, run file still running) reads its recorded PR: MERGED ⇒ merged naming the
# dead state; OPEN ⇒ today's died classification and reason, unchanged.
printf '# Automate Run: %s-L2\n\n## Status: running\n\n## Queue\n- [ ] %s\n\n## Current\n- item: %s | status: running | pr: %s | branch: feature/e890\n- pause_reason: null\n\n## Progress\n' \
  "$PARENT9E" "$RE92" "$RE92" "$PRE92" > "$RFE92"
printf 'died_at\t2026-11-11T00:00:00Z\n' > "$LR9E/L2.died"
check "E890s died + PR merged by hand ⇒ merged, the dead state named" "$(STUB_PR_STATE=MERGED e9_read L2)" \
  "merged|merged|PR merged outside the run while the lane was died — the next fleet-closeout closes the lane out"
check "E890t died + PR OPEN ⇒ still died, today's reason" "$(STUB_PR_STATE=OPEN e9_read L2 | cut -d'|' -f1-2)" "died|null"
has "E890u … reason unchanged" "$(STUB_PR_STATE=OPEN e9_read L2)" "process exited with no terminal result (2026-11-11T00:00:00Z)"
rm -f "$LR9E/L2.died"
