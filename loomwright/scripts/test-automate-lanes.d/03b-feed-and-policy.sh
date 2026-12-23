declare -F tal_pgrep >/dev/null && [ -n "${T:-}" ] && [ -d "$T" ] || { echo "${BASH_SOURCE[0]##*/}: run via test-automate-lanes.sh, never standalone (its kills need the suite's \$T)" >&2; exit 2; }
# 03b-feed-and-policy — the AA (Validation 4/5 fixes B) and AD (policy carry, relay-hook policy apply, digest +
# inbox) sections, moved verbatim out of 03-fixes-to-finalize.sh (2026-12-11). They read lanes 01-create-to-wait
# built (L6 under LR2, J2_DEFER), so they run in 01's pool group; the rest of 03 runs in its own.
# ---- AA: Validation 4/5 fixes B (parallel-automate/24) ------------------------------------------------
# Each leg fails against the pre-fix code at 9a65ecb and passes here.
# AA-F12 lane-feed --follow: signalling the lane-feed process ALONE leaves no tail | grep | jq behind.
# aa_tail — pids of the lane-feed tail on L6's stream log, by the ERE-escaped pattern (`\+`, never a bare `+`)
aa_tail() { tal_pgrep "$LR2/L6.stream.log" 'tail -n \+1 -f '; }
aa_feed() { # <signal> — prints "<seen|unseen> <none|survivor>"; kills any survivor afterwards
  local sig="$1" fp i=0 seen=unseen
  # An async child starts with SIGINT ignored, and a suite launched under `nohup` (a detached
  # ci-local / harness run) passes SIGHUP down ignored too — and bash cannot trap a signal that was
  # ignored on entry, so HUP then never reached lane-feed's trap and AA-F12b read "survivor" 50/50
  # (iq02 T07). Reset BOTH to default before exec, as a terminal would deliver them.
  python3 -c 'import os, signal, sys; signal.signal(signal.SIGINT, signal.SIG_DFL); signal.signal(signal.SIGHUP, signal.SIG_DFL); os.execvp(sys.argv[1], sys.argv[1:])' \
    bash "$S" lane-feed "$L6" --follow > "$T/aa-follow.$sig" 2>&1 & fp=$!
  # Clock-bounded (wait-lib), not count-bounded: AA-F12b went red under a loaded pool (iq02 T07).
  wait_for_cmd 15 aa_tail 2>/dev/null && seen=seen
  sleep 0.3; kill -"$sig" "$fp" 2>/dev/null   # fixed-sleep-ok: settle — the pipeline's traps installed before the signal (too short ⇒ a different, earlier-kill path is tested)
  wait_for_pid_gone "$fp" 10 2>/dev/null
  kill -KILL "$fp" 2>/dev/null; wait "$fp" 2>/dev/null   # bounded: a lane-feed that ignores the signal never hangs the suite
  _aa_no_tail() { ! aa_tail >/dev/null; }
  wait_for_cmd 10 _aa_no_tail 2>/dev/null
  if aa_tail >/dev/null; then echo "$seen survivor"; for i in $(aa_tail); do kill -TERM "$i" 2>/dev/null; done; else echo "$seen none"; fi
}
check "AA-F12a TERM to lane-feed --follow alone ⇒ its tail pipeline is gone (and the escaped pattern did see it)" "$(aa_feed TERM)" "seen none"
check "AA-F12b HUP ⇒ the same" "$(aa_feed HUP)" "seen none"
check "AA-F12c INT ⇒ the same" "$(aa_feed INT)" "seen none"
has "AA-F12d the follow still narrates" "$(cat "$T/aa-follow.TERM")" "[spawn] loomwright:worker"
check "AA-F12e the unescaped pattern T8 used never matched a live tail (the root cause, not the path)" \
  "$(bash "$S" lane-feed "$L6" --follow >/dev/null 2>&1 & fp=$!
     # first prove the tail IS up (the escaped pattern sees it), so `unmatched` cannot pass on a slow start
     if wait_for_cmd 15 aa_tail 2>/dev/null; then
       pgrep -f "tail -n +1 -f $LR2/L6.stream.log" >/dev/null 2>&1 && echo matched || echo unmatched   # raw-pgrep-ok: read-only, the unescaped form is the subject
     else echo "tail-never-up"; fi
     kill "$fp" 2>/dev/null; wait "$fp" 2>/dev/null; for p in $(aa_tail); do kill -TERM "$p" 2>/dev/null; done)" unmatched

# AA fixture: one lane (L1) of a fresh parent run, its run file at the ready_for_release park.
PARENT6=automate-2026-10-08-110000; RF6="$P/.supervisor/automate/$PARENT6.md"; LR6="$T/work/primary-lanes/$PARENT6"
printf '# Automate Run: %s\n\n## Progress\n' "$PARENT6" > "$RF6"
run lane-create "$RF6" "$(tal_item 1)" 1 --parallel 2 --max-tokens 200 >/dev/null; L61="$LR6/L1"; LRF6="$L61/.supervisor/automate/$PARENT6-L1.md"
PR6="https://github.com/o/r/pull/66"
printf '# Automate Run: %s-L1\n\n## Status: paused\n\n## Queue\n- [ ] reqs/a.md\n\n## Current\n- item: reqs/a.md | status: ready_for_release | pr: %s | branch: f\n- pause_reason: ready_for_release\n\n## Progress\n- 2026-10-08T11:00:00Z session_id sess-aa (reqs/a.md)\n' \
  "$PARENT6" "$PR6" > "$LRF6"
# AA-F8 a lane whose log holds a real (transcript-usage) ledger line reads a non-zero TOTAL, and its share parks.
mkdir -p "$T/subagents"; AAT="$T/subagents/agent-aa1.jsonl"   # the agent's OWN transcript name — the emitter sums only agent-<agent_id>.jsonl
{ for o in 8 8; do printf '{"type":"assistant","message":{"id":"msg_A","stop_reason":null,"usage":{"input_tokens":10,"output_tokens":%s,"cache_read_input_tokens":100,"cache_creation_input_tokens":50,"cache_creation":{"ephemeral_5m_input_tokens":50}}}}\n' "$o"; done
  echo '{"type":"assistant","message":{"id":"msg_A","stop_reason":"end_turn","usage":{"input_tokens":10,"output_tokens":263,"cache_read_input_tokens":100,"cache_creation_input_tokens":50}}}'
  echo '{"type":"assistant","message":{"id":"msg_B","stop_reason":null,"usage":{"input_tokens":7,"output_tokens":40,"cache_read_input_tokens":200,"cache_creation_input_tokens":0}}}'
} > "$AAT"
jq -n --arg a "$AAT" '{session_id: "sess-aa", agent_id: "aa1", agent_transcript_path: $a}' \
  | (cd "$L61" && env -u LOOMWRIGHT_ORIENTATION_SOURCE -u LOOMWRIGHT_SHARED_PREFIX -u LOOMWRIGHT_ADVISORY_TOTAL_BYTES bash "$HERE/emit-token-ledger.sh")
check "AA-F8a the real emitter wrote a transcript-usage line into the lane's log" \
  "$(jq -r '"\(.usage_source) \(.output_tokens)"' "$L61/.supervisor/logs/sess-aa.jsonl" 2>/dev/null)" "transcript 303"
out="$(run lane-status "$RF6" --tokens)"
check "AA-F8b lane-status --tokens: the lane's TOTAL is non-zero (the real reader)" \
  "$(printf '%s\n' "$out" | awk '$1 == "L1"' | grep -oE 'TOTAL=[0-9]+')" "TOTAL=670"
check "AA-F8c ceiling-check on the lane run file with a share below that total ⇒ PARK" \
  "$(cd "$L61" && bash "$HERE/automate-helpers.sh" ceiling-check "$LRF6" 100)" "PARK: token_ceiling total=670 max=100"


# AA-F6 lane-park-notify: desktop + automate_ready_for_release webhook, one truthful ## Progress line.
cat > "$T/aa-nd.sh" <<'EOF'
#!/usr/bin/env bash
printf '%s\n' "$(cat)" >> "$AA_ND_LOG"
[ -n "${STUB_ND_AUDIT:-}" ] && { mkdir -p .supervisor/logs; echo "2026-10-08T11:00:00Z notify group=loomwright-x tool_use_id=-" >> .supervisor/logs/notifications.log; }
exit 0
EOF
cat > "$T/aa-sw.sh" <<'EOF'
#!/usr/bin/env bash
echo "dry=${LOOMWRIGHT_WEBHOOK_DRY_RUN:-} $*" >> "$AA_SW_LOG"
case "${STUB_SW:-none}" in
  ignored) echo "repo_webhook_ignored slug=o/r" >&2 ;;
  configured) [ -n "${LOOMWRIGHT_WEBHOOK_DRY_RUN:-}" ] && echo '{"event_type":"gate"}' ;;
esac
exit 0
EOF
chmod +x "$T/aa-nd.sh" "$T/aa-sw.sh"; export AA_ND_LOG="$T/aa-nd.log" AA_SW_LOG="$T/aa-sw.log"
# `desktop: sent` also needs the platform notifier notify-desktop.sh dispatches to, so the host's own
# PATH must not decide these legs: pn pins the OS (AA_UNAME, default Darwin) and prepends a stub
# osascript + notify-send (never executed — only probed with `command -v`). AA_PATH replaces the
# whole PATH for the no-notifier leg (AA-F6m); AA_ND swaps the notifier stub (AA-F6r/s).
mkdir -p "$T/aa-bin"; printf '#!/usr/bin/env bash\nexit 0\n' > "$T/aa-bin/osascript"; cp "$T/aa-bin/osascript" "$T/aa-bin/notify-send"
chmod +x "$T/aa-bin/osascript" "$T/aa-bin/notify-send"
pn() { : > "$AA_ND_LOG"; : > "$AA_SW_LOG"; PATH="${AA_PATH:-$T/aa-bin:$PATH}" LOOMWRIGHT_LANES_UNAME="${AA_UNAME:-Darwin}" \
  LOOMWRIGHT_LANES_HELPERS="$HERE/automate-helpers.sh" LOOMWRIGHT_LANES_NOTIFY_DESKTOP="${AA_ND:-$T/aa-nd.sh}" \
  LOOMWRIGHT_LANES_SEND_WEBHOOK="$T/aa-sw.sh" bash "$S" lane-park-notify "$@" 2>&1; }
pcount() { grep -c 'lane park notify: ready_for_release' "$LRF6" | tr -d ' '; }
out="$(STUB_SW=ignored STUB_ND_AUDIT=1 LOOMWRIGHT_DESKTOP_NOTIFICATIONS=1 pn "$LRF6")"; rc=$?
check "AA-F6a webhook ignored ⇒ exit 0, ONE ## Progress line" "$rc:$(pcount)" "0:1"
has "AA-F6b … the line names the delivered desktop channel" "$(grep 'lane park notify' "$LRF6")" "desktop: sent;"
has "AA-F6c … and says the webhook was ignored, with the reason" "$(grep 'lane park notify' "$LRF6")" "webhook: ignored (repo_webhook_ignored slug=o/r — no user-scope egress grant)"
check "AA-F6d the desktop payload: automate_ready_for_release, the do-not-merge message" \
  "$(jq -r '"\(.hook_event_name) \(.notification_type) \(.message | test("^https://github.com/o/r/pull/66 READY — do not merge yet — wave open"))"' "$AA_ND_LOG")" \
  "Notification automate_ready_for_release true"
check "AA-F6e an ignored webhook is only probed (dry run), never posted" "$(grep -c '^dry= ' "$AA_SW_LOG" | tr -d ' ')" 0
has "AA-F6f … with gate type automate_ready_for_release" "$(cat "$AA_SW_LOG")" "--gate-type automate_ready_for_release --context https://github.com/o/r/pull/66 READY — do not merge yet — wave open"
out="$(STUB_SW=configured STUB_ND_AUDIT=1 LOOMWRIGHT_DESKTOP_NOTIFICATIONS=1 LOOMWRIGHT_NOTIFY_DEBOUNCE=0 pn "$LRF6")"
has "AA-F6g webhook configured ⇒ posted once, reported as attempted (never 'sent': its HTTP result is unreported)" \
  "$(grep -c '^dry= --event-type gate --gate-type automate_ready_for_release' "$AA_SW_LOG" | tr -d ' '):$out" "1:lane-park-notify: lane park notify: ready_for_release ($PARENT6-L1) — desktop: sent; webhook: attempted"
out="$(STUB_SW=none LOOMWRIGHT_DESKTOP_NOTIFICATIONS=0 pn "$LRF6")"
check "AA-F6h desktop opted out ⇒ disabled, the notifier not run; no webhook ⇒ not configured" \
  "$(wc -l < "$AA_ND_LOG" | tr -d ' '):${out#*— }" "0:desktop: disabled (LOOMWRIGHT_DESKTOP_NOTIFICATIONS=0); webhook: not configured"
out="$(STUB_SW=none LOOMWRIGHT_DESKTOP_NOTIFICATIONS=1 pn "$LRF6")"
has "AA-F6i the notifier wrote no audit line ⇒ suppressed, never sent" "$out" "desktop: suppressed (no audit line"
check "AA-F6j one ## Progress line per run (four runs, four lines)" "$(pcount)" 4
# AA-F6m..p `sent` is claimed only when a platform notifier exists: notify-desktop.sh writes its audit
# line on EVERY host before its platform dispatch, so the audit line alone proves no banner.
# The no-notifier PATH is a symlink farm of the host's PATH minus the three notifiers it can dispatch to.
mkdir -p "$T/aa-nonotify-bin"
_aa_ifs="$IFS"; IFS=:
for _aa_d in $PATH; do
  [ -d "$_aa_d" ] || continue
  for _aa_f in "$_aa_d"/*; do
    _aa_n="${_aa_f##*/}"
    case "$_aa_n" in osascript|terminal-notifier|notify-send) continue ;; esac
    [ -x "$_aa_f" ] && [ ! -e "$T/aa-nonotify-bin/$_aa_n" ] && ln -s "$_aa_f" "$T/aa-nonotify-bin/$_aa_n" 2>/dev/null
  done
done
IFS="$_aa_ifs"
out="$(AA_PATH="$T/aa-nonotify-bin" STUB_SW=none STUB_ND_AUDIT=1 LOOMWRIGHT_DESKTOP_NOTIFICATIONS=1 pn "$LRF6")"; rc=$?
check "AA-F6m audit line written but no OS notifier on PATH (Darwin) ⇒ failed, never sent; exit 0" \
  "$rc:${out#*— }" "0:desktop: failed (no OS notifier on PATH); webhook: not configured"
has "AA-F6n … and the ## Progress line says the same" "$(grep 'lane park notify' "$LRF6" | tail -1)" "desktop: failed (no OS notifier on PATH);"
out="$(AA_PATH="$T/aa-nonotify-bin" AA_UNAME=Linux STUB_SW=none STUB_ND_AUDIT=1 LOOMWRIGHT_DESKTOP_NOTIFICATIONS=1 pn "$LRF6")"
has "AA-F6o Linux without notify-send ⇒ failed (no OS notifier on PATH)" "$out" "desktop: failed (no OS notifier on PATH);"
out="$(AA_UNAME=Linux STUB_SW=none STUB_ND_AUDIT=1 LOOMWRIGHT_DESKTOP_NOTIFICATIONS=1 DISPLAY= WAYLAND_DISPLAY= pn "$LRF6")"
has "AA-F6p Linux notify-send present but no display ⇒ failed (no display for notify-send) — notify-desktop.sh skips it there" \
  "$out" "desktop: failed (no display for notify-send);"
out="$(AA_UNAME=Linux STUB_SW=none STUB_ND_AUDIT=1 LOOMWRIGHT_DESKTOP_NOTIFICATIONS=1 DISPLAY=:0 pn "$LRF6")"
has "AA-F6q Linux notify-send + DISPLAY ⇒ sent" "$out" "desktop: sent;"
# AA-F6r..t Darwin with terminal-notifier but NO osascript: notify-desktop.sh uses terminal-notifier only
# when its click action is not `none` (resolved by the notify-click-target.sh beside it), else falls
# through to the osascript branch — so terminal-notifier alone counts only with a click action.
mkdir -p "$T/aa-tn-bin" "$T/aa-ndc"; cp "$T/aa-bin/osascript" "$T/aa-tn-bin/terminal-notifier"
cp "$T/aa-nd.sh" "$T/aa-ndc/notify-desktop.sh"; ln -s "$HERE/notify-click-target.sh" "$T/aa-ndc/notify-click-target.sh"
chmod +x "$T/aa-tn-bin/terminal-notifier" "$T/aa-ndc/notify-desktop.sh"
out="$(AA_PATH="$T/aa-tn-bin:$T/aa-nonotify-bin" AA_ND="$T/aa-ndc/notify-desktop.sh" LOOMWRIGHT_NOTIFY_CLICK=off \
  STUB_SW=none STUB_ND_AUDIT=1 LOOMWRIGHT_DESKTOP_NOTIFICATIONS=1 pn "$LRF6")"
has "AA-F6r Darwin terminal-notifier only, click action none (LOOMWRIGHT_NOTIFY_CLICK=off) ⇒ failed (no OS notifier on PATH), never sent" \
  "$out" "desktop: failed (no OS notifier on PATH);"
out="$(AA_PATH="$T/aa-tn-bin:$T/aa-nonotify-bin" AA_ND="$T/aa-ndc/notify-desktop.sh" LOOMWRIGHT_NOTIFY_CLICK=activate \
  STUB_SW=none STUB_ND_AUDIT=1 LOOMWRIGHT_DESKTOP_NOTIFICATIONS=1 pn "$LRF6")"
has "AA-F6s Darwin terminal-notifier only, click action set (activate) ⇒ sent" "$out" "desktop: sent;"
out="$(AA_PATH="$T/aa-tn-bin:$T/aa-nonotify-bin" LOOMWRIGHT_NOTIFY_CLICK=activate \
  STUB_SW=none STUB_ND_AUDIT=1 LOOMWRIGHT_DESKTOP_NOTIFICATIONS=1 pn "$LRF6")"
has "AA-F6t Darwin terminal-notifier only, no notify-click-target.sh beside the notifier (action none) ⇒ failed" \
  "$out" "desktop: failed (no OS notifier on PATH);"
out="$(LOOMWRIGHT_LANES_NOTIFY_DESKTOP="$T/aa-nd.sh" LOOMWRIGHT_LANES_SEND_WEBHOOK="$T/aa-sw.sh" LOOMWRIGHT_DESKTOP_NOTIFICATIONS=0 \
  bash "$HERE/automate-helpers.sh" lane-park-notify "$LRF6" 2>&1)"; rc=$?
check "AA-F6k dispatched through automate-helpers.sh" "$rc:$(printf '%s' "$out" | grep -c '^lane-park-notify: lane park notify:' | tr -d ' ')" "0:1"
sed 's/status: ready_for_release/status: awaiting_merge/; s/pause_reason: ready_for_release/pause_reason: awaiting_merge/' "$LRF6" > "$T/aa-notpark.md"
mkdir -p "$L61/.supervisor/automate"; cp "$T/aa-notpark.md" "$L61/.supervisor/automate/aa-notpark.md"
out="$(STUB_SW=configured LOOMWRIGHT_DESKTOP_NOTIFICATIONS=1 pn "$L61/.supervisor/automate/aa-notpark.md")"; rc=$?
check "AA-F6l not at the ready_for_release park ⇒ skipped: exit 0, nothing sent, no line written" \
  "$rc:$(wc -l < "$AA_ND_LOG" | tr -d ' '):$(wc -l < "$AA_SW_LOG" | tr -d ' '):$(cmp -s "$T/aa-notpark.md" "$L61/.supervisor/automate/aa-notpark.md" && echo unchanged)" "0:0:0:unchanged"

# ---- AD: policy carry (B5), relay-hook policy apply (B6), no policy ⇒ unchanged (B10), digest + inbox (B7)
# lane-policy.sh is the REAL script (Subtask 1); the policies are a wave-policy file and a project policy
# file written in this suite's own temp primary. HELPERS is the logging stub (progress-append recorded).
PARENT8=automate-2026-10-10-100000; RF8="$P/.supervisor/automate/$PARENT8.md"; LR8="$T/work/primary-lanes/$PARENT8"
printf '# Automate Run: %s\n\n## Progress\n' "$PARENT8" > "$RF8"
out="$(run lane-create "$RF8" "$(tal_item 1)" 1)"; L81="$LR8/L1"
check "AD1 no project / wave policy ⇒ lane.json carries \"policy\": null (B10)" \
  "$(jq -c '[has("policy"), .policy]' "$L81/.supervisor/lane.json")" "[true,null]"
has "AD1b … and lane-create says policy=none" "$out" "policy=none"
printf '{"schema_version":1,"run_id":"%s","answers":{"AUT-QUEUE":"Process","AUT-RESUME":"Continue"},"set_at":"2026-10-10T00:00:00Z"}\n' \
  "$PARENT8" > "$P/.supervisor/automate/$PARENT8.wave-policy.json"
out="$(run lane-create "$RF8" "$(tal_item 2)" 2)"; L82="$LR8/L2"; SHA82="$(jq -r '.policy.policy_sha // empty' "$L82/.supervisor/lane.json")"
check "AD2 the owner's wave policy is carried into lane.json (answers, a sha256, its source)" \
  "$(jq -c '[.policy.answers, (.policy.policy_sha | test("^[0-9a-f]{64}$")), [.policy.sources[].kind]]' "$L82/.supervisor/lane.json")" \
  '[{"AUT-QUEUE":"Process","AUT-RESUME":"Continue"},true,["wave"]]'
check "AD2b … lane.json's other keys keep their meaning" \
  "$(jq -c '[.schema_version, .lane, .run_id, .parent_run_id, .primary, .parallel, .max_tokens]' "$L82/.supervisor/lane.json")" \
  "[1,\"L2\",\"$PARENT8-L2\",\"$PARENT8\",\"$P\",2,null]"
has "AD2c … lane-create names the carried policy" "$out" "policy=${SHA82:0:12}:2"
mkdir -p "$P/.agent"; printf '{"schema_version":1,"answers":{"AUT-QUEUE":"Stop"}}\n' > "$P/.agent/lane-policy.json"
out="$(run lane-create "$RF8" "$(tal_item 3)" 3)"
has "AD3 an unstamped project policy is reported on lane-create's stderr (never applied)" "$out" "lane-policy: project policy ignored — "
check "AD3b … the lane carries the wave policy only (Process, not the project's Stop)" \
  "$(jq -c '[.policy.answers["AUT-QUEUE"], [.policy.sources[].kind]]' "$LR8/L3/.supervisor/lane.json")" '["Process",["wave"]]'
rm -rf "$P/.agent"
QQ='[{"question":"Process the queue?","header":"AUT-QUEUE","multiSelect":false,"options":[{"label":"Process (Recommended)","description":"p"},{"label":"Stop","description":"s"}]}]'
QR='[{"question":"Resume the run?","header":"AUT-RESUME","multiSelect":false,"options":[{"label":"Continue","description":"c"},{"label":"Start new","description":"n"},{"label":"Archive","description":"a"}]}]'
QH='[{"question":"Clean up the leftover?","header":"AUT-LEFTOVER","multiSelect":false,"options":[{"label":"Clean up now","description":"c"},{"label":"Keep and continue","description":"k"},{"label":"Stop","description":"s"}]}]'
QM="$(jq -c -n --argjson a "$QQ" --argjson b "$Q2" '$a + [$b[0]]')"
DEFER="$J2_DEFER"
check "AD0 the defer reference (J2's output) is exactly one PreToolUse defer object" \
  "$(xdec "$DEFER"):$(jq -c '[length, (.[] | [.hookEventName, .permissionDecision, length])]' <<<"$DEFER")" 'defer:[1,["PreToolUse","defer",2]]'
qhook() { hook_in PreToolUse "$1" "$2" "$3"; }
ad_ans() { [ -e "$1/.supervisor/inbox/answers/$2.json" ] && echo answered || echo none; }
: > "$HELPERS_LOG"
out="$(qhook "$L82" toolu_p1 "$QQ" | bash "$S" relay-hook)"
check "AD4 an allowed coded gate with a carried policy answer ⇒ allow (no defer, no resume)" "$(xdec "$out")" allow
check "AD4b … updatedInput.answers carries the question's OWN label (marker kept)" \
  "$(hso .updatedInput.answers "$out")" '{"Process the queue?":"Process (Recommended)"}'
check "AD4c answer file: source policy, via policy, gate, the carried policy_sha, no note" \
  "$(jq -c --arg sha "$SHA82" '[.source, .via, .gate, (.policy_sha == $sha), .note, (.at | test("Z$")), .answers["Process the queue?"]]' "$L82/.supervisor/inbox/answers/toolu_p1.json")" \
  '["policy","policy","AUT-QUEUE",true,null,true,"Process (Recommended)"]'
check "AD4d … the question file is recorded as today" "$(jq -r '[.id, (.questions | length)] | map(tostring) | join(",")' "$L82/.supervisor/inbox/questions/toolu_p1.json")" "toolu_p1,1"
has "AD4e one lane ## Progress line through progress-append" "$(cat "$HELPERS_LOG")" \
  "progress-append $L82/.supervisor/automate/$PARENT8-L2.md policy answer: AUT-QUEUE → Process (Recommended) (policy_sha ${SHA82:0:12})"
has "AD4f … and the allow reason names the policy, not the owner" "$(hso .permissionDecisionReason "$out")" "answered by the stamped lane policy (gate AUT-QUEUE"
out="$(qhook "$L82" toolu_p2 "$Q2" | bash "$S" relay-hook)"
check "AD5 a question with no catalog code ⇒ exactly today's defer, no answer file" "$out:$(ad_ans "$L82" toolu_p2)" "$DEFER:none"
out="$(qhook "$L82" toolu_p3 "$QM" | bash "$S" relay-hook)"
check "AD6 a multi-question call with one human question ⇒ defer (never a partial answer)" "$out:$(ad_ans "$L82" toolu_p3)" "$DEFER:none"
out="$(qhook "$L82" toolu_p4 "$QH" | bash "$S" relay-hook)"
check "AD7 a human-only gate ⇒ defer" "$out:$(ad_ans "$L82" toolu_p4)" "$DEFER:none"
out="$(qhook "$L81" toolu_p5 "$QQ" | bash "$S" relay-hook)"
check "AD8 the same allowed gate in a lane carrying \"policy\": null ⇒ defer (B10)" "$out:$(ad_ans "$L81" toolu_p5)" "$DEFER:none"
cp "$L82/.supervisor/lane.json" "$T/ad-lane.json"
jq -c '.policy.answers["AUT-QUEUE"] = "Stop"' "$T/ad-lane.json" > "$L82/.supervisor/lane.json"
out="$(qhook "$L82" toolu_p6 "$QQ" | bash "$S" relay-hook)"
check "AD9 a carried policy edited inside the lane (sha no longer matches) ⇒ defer" "$out:$(ad_ans "$L82" toolu_p6)" "$DEFER:none"
cp "$T/ad-lane.json" "$L82/.supervisor/lane.json"
check "AD9b a lane with no lane.json policy key at all reads like null (pre-21 lane) ⇒ defer" \
  "$(jq -c 'del(.policy)' "$T/ad-lane.json" > "$L82/.supervisor/lane.json"; qhook "$L82" toolu_p7 "$QQ" | bash "$S" relay-hook):$(ad_ans "$L82" toolu_p7)" "$DEFER:none"
cp "$T/ad-lane.json" "$L82/.supervisor/lane.json"
out="$(qhook "$L82" toolu_p8 "$QR" | bash "$S" relay-hook)"
check "AD10 a second allowed gate is answered too" "$(hso '.updatedInput.answers["Resume the run?"]' "$out")" Continue
jq -c '.at = "2026-10-10T01:00:00Z"' "$L82/.supervisor/inbox/answers/toolu_p1.json" > "$T/ad.a" && mv "$T/ad.a" "$L82/.supervisor/inbox/answers/toolu_p1.json"
jq -c '.at = "2026-10-10T02:00:00Z"' "$L82/.supervisor/inbox/answers/toolu_p8.json" > "$T/ad.a" && mv "$T/ad.a" "$L82/.supervisor/inbox/answers/toolu_p8.json"
out="$(run lane-status "$RF8" --verbose)"
has "AD11 lane-status --verbose: one policy digest line for the lane with policy answers (B7)" "$out" \
  "    policy: 2 answered by policy since 2026-10-10T01:00:00Z — last AUT-RESUME → Continue 2026-10-10T02:00:00Z"
hasnt "AD11b … and no 'none answered' header while a lane has one" "$out" "policy: none answered"
check "AD11c --json carries the digest" "$(run lane-status "$RF8" --json | jq -c '.lanes[] | select(.lane == "L2") | .policy | [.answered, .first_at, .last_gate, .last_label]')" \
  '[2,"2026-10-10T01:00:00Z","AUT-RESUME","Continue"]'
check "AD11d no lane with a policy answer ⇒ the header line 'policy: none answered'" "$(run lane-status "$RF" --verbose | sed -n 2p)" "policy: none answered"
# A lane holds ONE pending call: L2 asked p2–p7 unanswered, then p8, and each newly recorded question
# superseded the one before it (a policy-answered p8 is still a newer question). The multi-question call is L3's own.
check "AD12g L2's unanswered p2–p7 were each superseded by the next question it asked (records kept)" \
  "$(jq -r '"\(.id)>\(.superseded_by)"' "$L82"/.supervisor/inbox/questions/superseded/*.json | tr '\n' ' ')" \
  "toolu_p2>toolu_p3 toolu_p3>toolu_p4 toolu_p4>toolu_p6 toolu_p6>toolu_p7 toolu_p7>toolu_p8 "
check "AD12h … one lane ## Progress line per supersede" "$(grep -c "^helpers progress-append $L82/.supervisor/automate/$PARENT8-L2.md [0-9TZ:-]* question superseded: toolu_p[0-9] by toolu_p[0-9] " "$HELPERS_LOG" | tr -d ' ')" 5
out="$(qhook "$LR8/L3" toolu_p9 "$QM" | bash "$S" relay-hook)"
check "AD12i a multi-question call with one human question in L3 ⇒ defer" "$out:$(ad_ans "$LR8/L3" toolu_p9)" "$DEFER:none"
i=0; for f in "$L82"/.supervisor/inbox/questions/*.json "$L81"/.supervisor/inbox/questions/*.json "$LR8/L3"/.supervisor/inbox/questions/*.json; do
  i=$((i + 1)); case "$f" in */toolu_p5.json) at="2026-10-10T00:00:01Z" ;; *) at="2026-10-10T00:00:1${i}Z" ;; esac
  jq -c --arg at "$at" '.asked_at = $at' "$f" > "$T/ad.q" && mv "$T/ad.q" "$f"
done
out="$(run lane-status "$RF8" --inbox)"
check "AD12 --inbox: ONE list of pending human questions, oldest asked_at first" "$(printf '%s\n' "$out" | sed -n '1,3p')" \
  "lane-status: inbox — 2 pending human question call(s), oldest first
2026-10-10T00:00:01Z L1 toolu_p5 AUT-QUEUE — Process the queue?
    options: Process (Recommended) | Stop"
hasnt "AD12b … a policy-answered question is not in the inbox" "$out" "toolu_p1"
hasnt "AD12c … nor the second one" "$out" "toolu_p8"
has "AD12d … a multi-question call lists each question" "$out" "L3 toolu_p9 Color — Which color?"
check "AD12e … every pending call appears, in asked_at order" "$(printf '%s\n' "$out" | awk '/^2026/ { print $3 }' | uniq | tr '\n' ' ')" \
  "toolu_p5 toolu_p9 "
check "AD12f a lane-status --inbox with no lane table is fail-SAFE (exit 0)" "$(run lane-status "$T/none.md" --inbox >/dev/null; echo $?)" 0
