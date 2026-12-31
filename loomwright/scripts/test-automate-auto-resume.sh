#!/usr/bin/env bash
# test-automate-auto-resume.sh — self-tests for automate-auto-resume.sh (a run the owner started is resumed
# without a click, by deterministic code). Hermetic: every run file, lane and stub lives under one mktemp -d
# root; gh, the coordinator launcher, automate-lanes.sh and run-lock.sh are stubs; no network, no claude.
#
# Groups:
#   (t1) trigger wave_closed — a merged wave PR starts ONE coordinator `/loomwright:automate --resume <run>`;
#        one `auto-resume: wave_closed —` Progress line names the trigger; the claim names the coordinator
#   (t2) trigger wave_closed via watch-wave — the wave watcher reads MERGED and resumes the run
#   (t3) trigger wave_closed via the single-lane merge watcher — after its closeout, it fires the parent run
#   (t4) trigger install — a lane parked escalated push_failed under 18.11.9, installed 18.11.11 (fixed in
#        18.11.10) ⇒ `lane-launch <lane> --resume-run <lane run>`; parked under a version that had the fix,
#        a cause no row covers, an install older than the fix ⇒ nothing; an unreadable park version ⇒ no
#        resume, ONE notify (latched); check-cause parks 18.13.0 wrote ⇒ resumed by 18.13.1 (moved-head settle)
#   (t5) trigger answer — a HELD answer older than the bound ⇒ --deliver-pending; a stalled lane answered
#        after its last launch ⇒ --continue; inside the bound ⇒ nothing
#   (t6) a refused --deliver-pending is recorded once per reason, not once per scan
#   (n1) never: a question to the owner is open (the answer trigger: in that lane only)        (n2) never: the token ceiling (run and lane)
#   (n3) never: the owner stopped (auto_resume: off) / the run is not running
#   (n4) never: another driver holds the run lock (wave_closed)
#   (cs) trigger checks_settled (drain-slow-ci, run automate-2026-12-17-202218) — ONE lane parked escalated
#        check_pending whose PR head is still the parked sha with every check green ⇒ `lane-launch <lane>
#        --resume-run <lane run>` (the lane's RECONCILE settle re-drains and its GATE parks); a moved head, a red or
#        still-running check, the named check absent, another cause, a question in that lane, an owner hold, the
#        run not running ⇒ hold; --lane required; the merge watcher fires it at `now mergeable` for a lane only
#   (o1) opt-out: pause_after_wave on holds wave_closed (with a Progress line) and only wave_closed
#   (q1) trigger queue_added — the owner's add starts ONE coordinator `--resume`, with one Progress line; a live
#        driver holds it (its lane-wait reports the add) with a `held — queue_added:` line; the never-conditions apply
#   (q2) trigger parallel_raised (automate-lanes.sh lane-parallel) — the same coordinator `--resume` as queue_added,
#        its own Progress words; a live driver holds it with a `held — parallel_raised:` line; a held run holds it
#   (r1) two resumers race: exactly ONE coordinator start; the other reads `held — claimed by`
#   (r2) a claim whose holder died is reclaimed
#   (s1) set writes the Run Config lines; scan fires only running coordinator runs, never in a lane clone, and
#        its SessionStart form (--detach) does nothing under host mode
#   (sp) the DEFAULT spawn (no launcher seam): the exact argv a PATH-stub `claude` receives, `--strict-mcp-config`
#        included and never `--mcp-config` / `--setting-sources`; with the seam set, the launcher's four arguments
#        and no `claude` start; mutation control: the flag removed ⇒ the argv check fails
#   (c1) contracts: the cause table's causes are current-escalation causes and its versions released;
#        the headless coordinator's tool policy equals the lane's; the lane-status keys read are documented
. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/hermetic-test-env.sh"
set -uo pipefail
unset LOOMWRIGHT_PHASE_DIR
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
. "$SCRIPT_DIR/wait-lib.sh"
AR="$SCRIPT_DIR/automate-auto-resume.sh"

pass=0; fail=0
ok() { echo "  ok: $1"; pass=$((pass+1)); }
no() { echo "  FAIL: $1"; fail=$((fail+1)); }
check() { if eval "$2"; then ok "$1"; else no "$1"; fi; }

if ! command -v jq >/dev/null 2>&1; then
  echo "test-automate-auto-resume: jq absent — skipping"; echo "RESULT: 0 passed, 0 failed (jq absent, vacuous)"; exit 0
fi
[ -f "$AR" ] || { echo "  FAIL: $AR does not exist"; echo "RESULT: 0 passed, 1 failed"; exit 1; }

ROOT="$(mktemp -d)"
KILL_PIDS=""
cleanup() { for p in $KILL_PIDS; do kill "$p" 2>/dev/null; done; rm -rf "$ROOT" 2>/dev/null; }
trap cleanup EXIT
TAB="$(printf '\t')"
iso_ago() { local s="$1"; date -u -r $(( $(date +%s) - s )) +%Y-%m-%dT%H:%M:%SZ 2>/dev/null || date -u -d "@$(( $(date +%s) - s ))" +%Y-%m-%dT%H:%M:%SZ; }

# ---- stubs ----
BIN="$ROOT/bin"; mkdir -p "$BIN"
cat > "$BIN/gh" <<'EOF'
#!/usr/bin/env bash
# gh pr view <url> --json state --jq .state ⇒ $STUB_GH_STATE
echo "${STUB_GH_STATE:-OPEN}"
EOF
cat > "$BIN/lanes" <<'EOF'
#!/usr/bin/env bash
printf '%s\n' "$*" >> "$STUB_REC/lanes.calls"
echo "${STUB_LANES_OUT:-$1: launched (stub)}"
exit "${STUB_LANES_RC:-0}"
EOF
cat > "$BIN/launcher" <<'EOF'
#!/usr/bin/env bash
printf '%s|%s|%s|%s\n' "$1" "$2" "$3" "$4" >> "$STUB_REC/launcher.calls"
exec sleep "${STUB_LAUNCH_SLEEP:-0}"
EOF
cat > "$BIN/runlock" <<'EOF'
#!/usr/bin/env bash
echo "${STUB_RUNLOCK:-run_lock_clear}"
EOF
chmod +x "$BIN"/*
export LOOMWRIGHT_GH_BIN="$BIN/gh" LOOMWRIGHT_AUTO_RESUME_LANES="$BIN/lanes" \
  LOOMWRIGHT_AUTO_RESUME_LAUNCHER="$BIN/launcher" LOOMWRIGHT_AUTO_RESUME_RUN_LOCK="$BIN/runlock"

# fixture <name> — a primary with a running parallel coordinator run; sets P, RF, RUN, STUB_REC
fixture() {
  P="$ROOT/$1/primary"; RUN="automate-2026-12-09-000001"; RF="$P/.supervisor/automate/$RUN.md"
  mkdir -p "$P/.supervisor/automate" "$ROOT/$1/rec"
  STUB_REC="$ROOT/$1/rec"; export STUB_REC
  cat > "$RF" <<EOF
# Automate Run: $RUN — test (parallel 3)
## Status: running
## Source
- backlog x.md
## Run Config
- mode: safe | limit: 9 | trust_unprotected: false
- parallel: 3
## Queue
- [ ] a.md
- [ ] b.md
## Current
- item: null | status: running | pr: null | branch: null
- pause_reason: null
- wave: 1 | items: 1, 2
## Progress
- 2026-12-09T00:00:01Z run created
EOF
  : > "$P/.supervisor/automate/$RUN.lanes"
  printf '{"schema_version":1,"lanes":[]}\n' > "$ROOT/$1/status.json"
  export LOOMWRIGHT_AUTO_RESUME_STATUS_JSON="$ROOT/$1/status.json"
}
# lane <fixture> <L> <state> <pause_reason> [<cause>] [<park version>] [<extra json>] — one lane: its clone with
# a run file (and the escalation line), its stream log with a system/init of <park version>, its status entry
lane() {
  local fx="$1" l="$2" st="$3" pr="$4" cause="${5:-}" pv="${6:-}" extra="${7:-{\}}" lp rid
  lp="$ROOT/$fx/lanes/$l"; rid="$RUN-$l"
  mkdir -p "$lp/.supervisor/automate" "$lp/.supervisor/inbox/answers"
  { printf '# Automate Run: %s\n## Status: paused\n## Current\n- item: x.md | status: %s | pr: https://github.com/o/r/pull/9 | branch: b\n- pause_reason: %s\n' "$rid" "$st" "$pr"
    [ -n "$cause" ] && printf -- '- escalation_cause: %s | check: null | run_id: null | attempt: null | sha: null\n' "$cause"
    printf '## Progress\n'; } > "$lp/.supervisor/automate/$rid.md"
  [ -n "$pv" ] && printf '{"type":"system","subtype":"init","session_id":"s","plugins":[{"name":"loomwright","version":"%s"}]}\n' "$pv" > "$ROOT/$fx/lanes/$l.stream.log"
  jq --arg l "$l" --arg p "$lp" --arg r "$rid" --arg s "$st" --arg pr "$pr" --argjson x "$extra" \
    '.lanes += [{lane: $l, path: $p, run_id: $r, state: $s, run_status: $s, pause_reason: $pr, questions: [], reason: ""} + $x]' \
    "$ROOT/$fx/status.json" > "$ROOT/$fx/status.tmp" && mv "$ROOT/$fx/status.tmp" "$ROOT/$fx/status.json"
}
calls() { cat "$STUB_REC/$1.calls" 2>/dev/null; }
ncalls() { calls "$1" | grep -c . | tr -d ' '; }
prog() { awk '/^## Progress/{p=1;next} /^## /{p=0} p' "$RF"; }
kill_claim() { local p; p="$(awk -F'\t' '$1=="pid"{print $2}' "$P/.supervisor/automate/$RUN.auto-resume.claim" 2>/dev/null)"; [ -n "$p" ] && KILL_PIDS="$KILL_PIDS $p"; }

echo "(t1) trigger wave_closed"
fixture t1
out="$(STUB_GH_STATE=MERGED bash "$AR" fire "$RF" --trigger wave_closed --pr https://github.com/o/r/pull/50)"
wait_for_cmd 5 test -s "$STUB_REC/launcher.calls"
check "t1a one coordinator start with the resume prompt" '[ "$(ncalls launcher)" = 1 ] && grep -qF "|$RUN|/loomwright:automate --resume $RUN|wave_closed" < <(calls launcher)'
check "t1b the started primary is the run's checkout" 'grep -q "^$(cd "$P" && pwd -P)|" < <(calls launcher)'
check "t1c one Progress line names the trigger" '[ "$(prog | grep -c "auto-resume: wave_closed — https://github.com/o/r/pull/50 merged — resumed the coordinator")" = 1 ]'
check "t1d fire reports it" 'grep -q "auto-resume: wave_closed — resumed the coordinator" < <(printf "%s" "$out")'
check "t1e the claim names the coordinator, not the resumer" '[ -f "$P/.supervisor/automate/$RUN.auto-resume.claim" ]'
check "t1f no lane command ran" '[ "$(ncalls lanes)" = 0 ]'
out="$(STUB_GH_STATE=OPEN bash "$AR" decide "$RF" --trigger wave_closed --pr https://github.com/o/r/pull/50)"
check "t1g an unmerged wave PR holds" 'grep -q "^hold — .* is not merged (OPEN)" < <(printf "%s" "$out")'

echo "(t2) trigger wave_closed via watch-wave"
fixture t2
out="$(STUB_GH_STATE=MERGED LOOMWRIGHT_AUTO_RESUME_WAVE_INTERVAL=1 bash "$AR" watch-wave "$RF" https://github.com/o/r/pull/51)"
wait_for_cmd 5 test -s "$STUB_REC/launcher.calls"
check "t2a the watcher resumed the run once" '[ "$(ncalls launcher)" = 1 ] && grep -q "auto-resume: wave_closed — https://github.com/o/r/pull/51 merged" < <(prog)'
check "t2b its marker is gone after it exits" '[ ! -f "$P/.supervisor/automate/$RUN.wave-watch" ]'
fixture t2b
out="$(STUB_GH_STATE=CLOSED bash "$AR" watch-wave "$RF" https://github.com/o/r/pull/52)"
check "t2c a wave PR closed unmerged resumes nothing" '[ "$(ncalls launcher)" = 0 ] && grep -q "closed unmerged — the run is not resumed" < <(prog)'
out="$(LOOMWRIGHT_AUTO_RESUME_ARM=0 bash "$AR" arm-wave-watch "$RF" https://github.com/o/r/pull/52)"
check "t2d arm-wave-watch is disarmed by LOOMWRIGHT_AUTO_RESUME_ARM=0" 'grep -q "not armed" < <(printf "%s" "$out") && [ ! -f "$P/.supervisor/automate/$RUN.wave-watch" ]'
check "t2e wave-build arms the wave watcher" 'grep -q "automate-auto-resume.sh\" arm-wave-watch" "$SCRIPT_DIR/automate-wave.sh"'

echo "(t3) trigger wave_closed via the single-lane merge watcher"
fixture t3
# a single-lane lane checkout whose run file the merge watcher closes out; copies of the watcher with stub
# helpers so the closeout and the auto-resume fire are both observed
LC="$ROOT/t3/lanes/L1"; mkdir -p "$LC/.supervisor/automate" "$ROOT/t3/mw"
( cd "$LC" && git init -q ) >/dev/null 2>&1
printf '{"schema_version":1,"lane":"L1","run_id":"%s-L1","parent_run_id":"%s","primary":"%s","parallel":1,"single_lane":true}\n' "$RUN" "$RUN" "$P" > "$LC/.supervisor/lane.json"
printf '# Automate Run: %s-L1\n## Status: paused\n## Progress\n' "$RUN" > "$LC/.supervisor/automate/$RUN-L1.md"
cp "$SCRIPT_DIR/automate-merge-watch.sh" "$ROOT/t3/mw/"
cat > "$ROOT/t3/mw/automate-helpers.sh" <<'EOF'
#!/usr/bin/env bash
[ "$1" = closeout ] && { echo "closeout: done — item closed out"; echo "closeout: trail — ok"; }
exit 0
EOF
printf '#!/usr/bin/env bash\nprintf "%%s\\n" "$*" >> "%s/auto-resume.calls"\n' "$STUB_REC" > "$ROOT/t3/mw/automate-auto-resume.sh"
for s in notify-desktop.sh send-webhook.sh proc-registry.sh; do printf '#!/usr/bin/env bash\nexit 0\n' > "$ROOT/t3/mw/$s"; done
STUB_GH_STATE='{"state":"MERGED","headRefOid":"abc"}'
cat > "$BIN/gh-json" <<'EOF'
#!/usr/bin/env bash
echo '{"state":"MERGED","headRefOid":"abcdef1"}'
EOF
chmod +x "$BIN/gh-json"
out="$(LOOMWRIGHT_GH_BIN="$BIN/gh-json" LOOMWRIGHT_MERGE_WATCH_INTERVAL=1 LOOMWRIGHT_AUTO_RESUME_ARM=1 bash "$ROOT/t3/mw/automate-merge-watch.sh" "$LC/.supervisor/automate/$RUN-L1.md" x.md https://github.com/o/r/pull/53 2>&1)"
check "t3a the merge watcher closed out, then fired the PARENT run's wave_closed" 'grep -qF "fire $P/.supervisor/automate/$RUN.md --trigger wave_closed --pr https://github.com/o/r/pull/53" < <(calls auto-resume)'
rm -f "$STUB_REC/auto-resume.calls"
out="$(LOOMWRIGHT_GH_BIN="$BIN/gh-json" LOOMWRIGHT_MERGE_WATCH_INTERVAL=1 LOOMWRIGHT_AUTO_RESUME_ARM=0 bash "$ROOT/t3/mw/automate-merge-watch.sh" "$LC/.supervisor/automate/$RUN-L1.md" x.md https://github.com/o/r/pull/53 2>&1)"
check "t3b disarmed (LOOMWRIGHT_AUTO_RESUME_ARM=0) it fires nothing" '[ "$(ncalls auto-resume)" = 0 ]'
# per-PR mode (the profile's `wave: off`): an N > 1 lane whose lane.json carries per_pr: true fires the parent
# the same way — its merge closes its own item, and the coordinator re-passes the others and starts the next
printf '{"schema_version":1,"lane":"L1","run_id":"%s-L1","parent_run_id":"%s","primary":"%s","parallel":3,"per_pr":true}\n' "$RUN" "$RUN" "$P" > "$LC/.supervisor/lane.json"
rm -f "$STUB_REC/auto-resume.calls" "$LC/.supervisor/automate/$RUN-L1.merge-watch"
out="$(LOOMWRIGHT_GH_BIN="$BIN/gh-json" LOOMWRIGHT_MERGE_WATCH_INTERVAL=1 LOOMWRIGHT_AUTO_RESUME_ARM=1 bash "$ROOT/t3/mw/automate-merge-watch.sh" "$LC/.supervisor/automate/$RUN-L1.md" x.md https://github.com/o/r/pull/54 2>&1)"
check "t3c a per_pr lane's merge watcher closed out, then fired the PARENT run's wave_closed" 'grep -qF "fire $P/.supervisor/automate/$RUN.md --trigger wave_closed --pr https://github.com/o/r/pull/54" < <(calls auto-resume)'
# a wave lane (N > 1, neither key) fires nothing: its merge is the wave PR's, watched by wave-build's watcher
printf '{"schema_version":1,"lane":"L1","run_id":"%s-L1","parent_run_id":"%s","primary":"%s","parallel":3}\n' "$RUN" "$RUN" "$P" > "$LC/.supervisor/lane.json"
rm -f "$STUB_REC/auto-resume.calls" "$LC/.supervisor/automate/$RUN-L1.merge-watch"
out="$(LOOMWRIGHT_GH_BIN="$BIN/gh-json" LOOMWRIGHT_MERGE_WATCH_INTERVAL=1 LOOMWRIGHT_AUTO_RESUME_ARM=1 bash "$ROOT/t3/mw/automate-merge-watch.sh" "$LC/.supervisor/automate/$RUN-L1.md" x.md https://github.com/o/r/pull/55 2>&1)"
check "t3d a wave lane (neither single_lane nor per_pr) fires nothing" '[ "$(ncalls auto-resume)" = 0 ]'

echo "(t4) trigger install"
fixture t4
lane t4 L1 escalated escalated push_failed 18.11.9
lane t4 L2 escalated escalated push_failed 18.11.10
lane t4 L3 escalated escalated other 18.11.9
lane t4 L4 ready_for_release ready_for_release "" 18.11.9
out="$(bash "$AR" fire "$RF" --trigger install --installed 18.11.11)"
check "t4a ONLY L1 is resumed: lane-launch --resume-run its own run" '[ "$(ncalls lanes)" = 1 ] && grep -qE "^lane-launch $ROOT/t4/lanes/L1 --owner-command auto-resume install of run $RUN \(started by the owner\) --resume-run $RUN-L1$" < <(calls lanes)'
check "t4b one Progress line names the cause, both versions and the fix" 'grep -q "auto-resume: install — L1 parked escalated (push_failed) under 18.11.9; 18.11.11 handles it (fixed in 18.11.10) — resume-run" < <(prog)'
check "t4c no coordinator start" '[ "$(ncalls launcher)" = 0 ]'
check "t4d the claim is released after a lane action" '[ ! -f "$P/.supervisor/automate/$RUN.auto-resume.claim" ]'
fixture t4b
lane t4b L1 escalated escalated push_failed 18.11.9
out="$(bash "$AR" decide "$RF" --trigger install --installed 18.11.9)"
check "t4e an install older than the fix resumes nothing" 'grep -q "^hold — nothing to resume (install)" < <(printf "%s" "$out")'
fixture t4c
lane t4c L1 escalated escalated check_pending ""
out="$(bash "$AR" fire "$RF" --trigger install --installed 18.13.1)"
check "t4f unsure (park version unreadable): no resume, one notify line" '[ "$(ncalls lanes)" = 0 ] && grep -q "auto-resume: held — install: L1 parked escalated (check_pending); 18.13.1 handles it from 18.13.1, but the version that parked it is unreadable — not resumed" < <(prog)'
out="$(bash "$AR" fire "$RF" --trigger install --installed 18.13.1)"
check "t4g the notify is latched (said once)" '[ "$(prog | grep -c "version that parked it is unreadable")" = 1 ]'
# t4h the moved-head settle (run automate-2026-12-09-005520, L1): check-cause parks written by 18.13.0 are resumed
# by an 18.13.1 install (each cause's row is 18.13.1); a park 18.13.1 itself wrote is not
fixture t4h
lane t4h L1 escalated escalated check_pending 18.13.0
lane t4h L2 escalated escalated check_red_unrelated 18.13.0
lane t4h L3 escalated escalated check_red 18.13.0
lane t4h L4 escalated escalated check_pending 18.13.1
out="$(bash "$AR" decide "$RF" --trigger install --installed 18.13.1)"
check "t4h install 18.13.1 resumes the check_pending / check_red_unrelated / check_red parks 18.13.0 wrote, not the one 18.13.1 wrote" 'grep -q "L1 parked escalated (check_pending) under 18.13.0; 18.13.1 handles it (fixed in 18.13.1)" <<<"$out" && grep -q "L2 parked escalated (check_red_unrelated) under 18.13.0" <<<"$out" && grep -q "L3 parked escalated (check_red) under 18.13.0" <<<"$out" && ! grep -q "L4 parked" <<<"$out"'

echo "(t5) trigger answer"
fixture t5
lane t5 L1 answer_pending escalated "" 18.11.9
printf '{"schema_version":1,"lane":"L1","tool_use_id":"toolu_1","answers":{"0":"Go"},"held_at":"%s"}\n' "$(iso_ago 900)" > "$P/.supervisor/automate/$RUN.L1.answer-pending.json"
lane t5 L2 stalled escalated "" 18.11.9 "{\"reason\":\"resume with lane-launch --continue\",\"last_launch_utc\":\"$(iso_ago 2000)\"}"
printf '{"answers":{},"source":"human","via":"cli","at":"%s"}\n' "$(iso_ago 1000)" > "$ROOT/t5/lanes/L2/.supervisor/inbox/answers/toolu_2.json"
lane t5 L3 stalled escalated "" 18.11.9 "{\"reason\":\"resume with lane-launch --continue\",\"last_launch_utc\":\"$(iso_ago 2000)\"}"
printf '{"answers":{},"source":"human","via":"cli","at":"%s"}\n' "$(iso_ago 30)" > "$ROOT/t5/lanes/L3/.supervisor/inbox/answers/toolu_3.json"
lane t5 L4 stalled escalated "" 18.11.9 "{\"reason\":\"resume with lane-launch --continue\",\"last_launch_utc\":\"$(iso_ago 100)\"}"
printf '{"answers":{},"source":"human","via":"cli","at":"%s"}\n' "$(iso_ago 1000)" > "$ROOT/t5/lanes/L4/.supervisor/inbox/answers/toolu_4.json"
out="$(LOOMWRIGHT_AUTO_RESUME_ANSWER_WAIT=300 bash "$AR" fire "$RF" --trigger answer)"
check "t5a a HELD answer past the bound is delivered" 'grep -qE "^lane-answer $ROOT/t5/lanes/L1 --deliver-pending --owner-command auto-resume answer of run $RUN" < <(calls lanes)'
check "t5b an answered lane that did not relaunch is continued" 'grep -qE "^lane-launch $ROOT/t5/lanes/L2 --owner-command .* --continue$" < <(calls lanes)'
check "t5c inside the bound, and a lane launched after its answer: nothing" '! grep -q "lanes/L3 \|lanes/L4 " < <(calls lanes) && [ "$(ncalls lanes)" = 2 ]'
check "t5d each resume wrote its own Progress line" '[ "$(prog | grep -c "auto-resume: answer — ")" = 2 ]'
check "t5e the held-answer line names its lane and the wait" 'grep -qE "^- .*auto-resume: answer — L1 answer held [0-9]+s without a relaunch — " < <(prog)'
check "t5f the continue line names its lane and how long ago it was answered" 'grep -qE "^- .*auto-resume: answer — L2 answered (99[0-9]|10[0-9][0-9])s ago and has not run since — " < <(prog)'

echo "(t6) a refused delivery is recorded once per reason"
fixture t6
lane t6 L1 answer_pending escalated "" 18.11.9
t6_pend() { printf '{"schema_version":1,"lane":"L1","tool_use_id":"%s","answers":{"0":"Go"},"held_at":"%s"}\n' "$1" "$(iso_ago 900)" > "$P/.supervisor/automate/$RUN.L1.answer-pending.json"; }
t6_pend toolu_1
KEPT="lane-answer: pending answer kept for L1 — not delivered"
t6_fire() { STUB_LANES_RC="$1" STUB_LANES_OUT="$2" bash "$AR" fire "$RF" --trigger ${3:-answer}; }
t6_lines() { prog | grep -c "auto-resume: .* — deliver-pending: " | tr -d ' '; }
out="$(t6_fire 3 "lane-launch: BLOCKED — L1 — load at 91 — need the owner
$KEPT")"
check "t6a the first refusal is recorded, with its own reason" '[ "$(t6_lines)" = 1 ] && grep -q "deliver-pending: lane-launch: BLOCKED — L1 — load at 91 — need the owner (exit 3)" < <(prog)'
out="$(t6_fire 3 "lane-launch: BLOCKED — L1 — load at 92 — need the owner
$KEPT")"
check "t6b the next scan's same refusal (another number in it) writes nothing more, and says so on stdout" '[ "$(t6_lines)" = 1 ] && grep -q "refused again for the same reason" <<<"$out"'
check "t6c … the delivery itself was tried both times" '[ "$(ncalls lanes)" = 2 ]'
out="$(t6_fire 4 "lane-launch: HELD — L1 — memory_pressure
$KEPT")"
check "t6d another reason is recorded" '[ "$(t6_lines)" = 2 ] && grep -q "memory_pressure" < <(prog)'
out="$(t6_fire 3 "lane-launch: BLOCKED — L1 — load at 91 — need the owner
$KEPT")"
check "t6e the first reason come back is a change too" '[ "$(t6_lines)" = 3 ]'
t6_pend toolu_2
out="$(t6_fire 3 "lane-launch: BLOCKED — L1 — load at 91 — need the owner
$KEPT")"
check "t6f a newer answer refused for that reason is recorded" '[ "$(t6_lines)" = 4 ]'
out="$(t6_fire 3 "lane-launch: BLOCKED — L1 — load at 91 — need the owner
$KEPT" "hold_released --lane L1")"
check "t6g the owner's own release is always answered" '[ "$(t6_lines)" = 5 ]'
out="$(t6_fire 0 "lane-launch: launched L1")"; out="$(t6_fire 0 "lane-launch: launched L1")"
check "t6h a delivery that works is recorded each time" '[ "$(t6_lines)" = 7 ]'
out="$(t6_fire 3 "lane-launch: BLOCKED — L1 — load at 91 — need the owner
$KEPT")"
check "t6i … and the refusal after it is new again" '[ "$(t6_lines)" = 8 ]'

echo "(n1) never: a question to the owner is open"
fixture n1
lane n1 L1 escalated escalated push_failed 18.11.9
lane n1 L2 awaiting_input null "" 18.11.11 '{"questions":[{"id":"toolu_q"}]}'
out="$(bash "$AR" fire "$RF" --trigger install --installed 18.11.11)"
check "n1a install holds while L2 asks" '[ "$(ncalls lanes)" = 0 ] && grep -q "held — a question to the owner is open (L2 toolu_q)" < <(printf "%s" "$out")'
out="$(STUB_GH_STATE=MERGED bash "$AR" fire "$RF" --trigger wave_closed --pr https://github.com/o/r/pull/54)"
check "n1b wave_closed holds too" '[ "$(ncalls launcher)" = 0 ]'

# n1c-n1e the answer trigger starts lanes only, so a question in ANOTHER lane never keeps an answered one waiting
fixture n1c
lane n1c L1 answer_pending escalated "" 18.11.9
printf '{"schema_version":1,"lane":"L1","tool_use_id":"toolu_1","answers":{"0":"Go"},"held_at":"%s"}\n' "$(iso_ago 900)" > "$P/.supervisor/automate/$RUN.L1.answer-pending.json"
lane n1c L2 awaiting_input null "" 18.11.11 '{"questions":[{"id":"toolu_q"}]}'
for l in L3 L4; do
  q='[]'; [ "$l" = L3 ] || q='[{"id":"toolu_own"}]'
  lane n1c "$l" stalled escalated "" 18.11.9 "{\"reason\":\"resume with lane-launch --continue\",\"last_launch_utc\":\"$(iso_ago 2000)\",\"questions\":$q}"
  printf '{"answers":{},"source":"human","via":"cli","at":"%s"}\n' "$(iso_ago 1000)" > "$ROOT/n1c/lanes/$l/.supervisor/inbox/answers/toolu_3.json"
done
out="$(bash "$AR" fire "$RF" --trigger answer)"
check "n1c the answered lanes are resumed while L2 asks" 'grep -q "^lane-answer $ROOT/n1c/lanes/L1 --deliver-pending" < <(calls lanes) && grep -q "^lane-launch $ROOT/n1c/lanes/L3 .*--continue$" < <(calls lanes)'
check "n1d … the asking lane is not, nor a lane with a question of its own still open" '! grep -q "lanes/L2 \|lanes/L4 " < <(calls lanes) && [ "$(ncalls lanes)" = 2 ]'
check "n1e … and no coordinator starts (it would find no owner to ask)" '[ "$(ncalls launcher)" = 0 ]'

echo "(n2) never: the token ceiling was hit"
fixture n2
sed -i.bak 's/^- pause_reason: null$/- pause_reason: token_ceiling/' "$RF"; rm -f "$RF.bak"
out="$(STUB_GH_STATE=MERGED bash "$AR" fire "$RF" --trigger wave_closed --pr https://github.com/o/r/pull/55)"
check "n2a the run's token ceiling holds" '[ "$(ncalls launcher)" = 0 ] && grep -q "held — the run token ceiling was hit" < <(printf "%s" "$out")'
fixture n2b
lane n2b L1 escalated escalated push_failed 18.11.9
lane n2b L2 escalated token_ceiling "" 18.11.9
out="$(bash "$AR" fire "$RF" --trigger install --installed 18.11.11)"
check "n2b a lane's token ceiling holds" '[ "$(ncalls lanes)" = 0 ] && grep -q "held — the token ceiling was hit (L2)" < <(printf "%s" "$out")'

echo "(n3) never: the owner stopped or paused the run"
fixture n3
bash "$AR" set "$RF" auto_resume off >/dev/null
out="$(STUB_GH_STATE=MERGED bash "$AR" fire "$RF" --trigger wave_closed --pr https://github.com/o/r/pull/56)"
check "n3a auto_resume: off holds" '[ "$(ncalls launcher)" = 0 ] && grep -q "held — the owner stopped auto-resume" < <(printf "%s" "$out")'
fixture n3b
sed -i.bak 's/^## Status: running$/## Status: paused/' "$RF"; rm -f "$RF.bak"
lane n3b L1 escalated escalated push_failed 18.11.9
out="$(bash "$AR" fire "$RF" --trigger install --installed 18.11.11)"
check "n3b a paused run holds" '[ "$(ncalls lanes)" = 0 ] && grep -q "held — run status is paused" < <(printf "%s" "$out")'

echo "(n4) never: another driver holds the run lock"
fixture n4
out="$(STUB_RUNLOCK='run_lock_held owner=automate-lanes:x pid=1 age=5' STUB_GH_STATE=MERGED bash "$AR" fire "$RF" --trigger wave_closed --pr https://github.com/o/r/pull/57)"
check "n4a a live driver holds the coordinator resume" '[ "$(ncalls launcher)" = 0 ] && grep -q "held — another driver is live (run_lock_held" < <(printf "%s" "$out")'

echo "(q1) trigger queue_added"
fixture q1
out="$(bash "$AR" fire "$RF" --trigger queue_added)"
check "q1a one coordinator start with the resume prompt" '[ "$(ncalls launcher)" = 1 ] && grep -qF "|$RUN|/loomwright:automate --resume $RUN|queue_added" < <(calls launcher)'
check "q1b one Progress line names the trigger" '[ "$(prog | grep -c "auto-resume: queue_added — the owner added items to the Queue — resumed the coordinator")" = 1 ]'
kill_claim
fixture q1b
out="$(STUB_RUNLOCK='run_lock_held owner=automate-lanes:x pid=1 age=5' bash "$AR" fire "$RF" --trigger queue_added)"
check "q1c a live driver holds it, and the run file says why" '[ "$(ncalls launcher)" = 0 ] && grep -q "held — another driver is live (run_lock_held" < <(printf "%s" "$out") && [ "$(prog | grep -c "auto-resume: held — queue_added: another driver is live")" = 1 ]'
fixture q1c
bash "$AR" set "$RF" pause_after_wave on >/dev/null
out="$(bash "$AR" decide "$RF" --trigger queue_added)"
check "q1d pause_after_wave does not hold queue_added (no wave closed)" 'grep -q "^resume coordinator — the owner added items" < <(printf "%s" "$out")'
fixture q1d
bash "$AR" set "$RF" auto_resume off >/dev/null
out="$(bash "$AR" decide "$RF" --trigger queue_added)"
check "q1e auto_resume off holds queue_added" 'grep -q "^hold — the owner stopped auto-resume" < <(printf "%s" "$out")'
fixture q1e
lane q1e L1 awaiting_input awaiting_input "" "" '{"questions":[{"id":"q-1"}]}'
out="$(bash "$AR" decide "$RF" --trigger queue_added)"
check "q1f an open owner question holds queue_added" 'grep -q "^hold — a question to the owner is open" < <(printf "%s" "$out")'

echo "(q2) trigger parallel_raised"
kill_claim
fixture q2
out="$(bash "$AR" fire "$RF" --trigger parallel_raised)"
check "q2a one coordinator start with the resume prompt" '[ "$(ncalls launcher)" = 1 ] && grep -qF "|$RUN|/loomwright:automate --resume $RUN|parallel_raised" < <(calls launcher)'
check "q2b one Progress line names the trigger and the raise" '[ "$(prog | grep -c "auto-resume: parallel_raised — the owner raised how many items run at once — resumed the coordinator")" = 1 ]'
kill_claim
fixture q2b
out="$(STUB_RUNLOCK='run_lock_held owner=automate-lanes:x pid=1 age=5' bash "$AR" fire "$RF" --trigger parallel_raised)"
check "q2c a live driver holds it (its lane-wait reports the raise), and the run file says why" '[ "$(ncalls launcher)" = 0 ] && grep -q "held — another driver is live (run_lock_held.*reports the raised count of items run at once" < <(printf "%s" "$out") && [ "$(prog | grep -c "auto-resume: held — parallel_raised: another driver is live")" = 1 ]'
fixture q2c
bash "$AR" set "$RF" auto_resume off >/dev/null
out="$(bash "$AR" decide "$RF" --trigger parallel_raised)"
check "q2d auto_resume off holds parallel_raised" 'grep -q "^hold — the owner stopped auto-resume" < <(printf "%s" "$out")'

echo "(o1) opt-out: pause after each wave"
fixture o1
lane o1 L1 escalated escalated push_failed 18.11.9
bash "$AR" set "$RF" pause_after_wave on >/dev/null
check "o1a set writes the Run Config line" 'grep -qx -- "- pause_after_wave: on" < <(awk "/^## Run Config/{c=1;next} /^## /{c=0} c" "$RF")'
out="$(STUB_GH_STATE=MERGED bash "$AR" fire "$RF" --trigger wave_closed --pr https://github.com/o/r/pull/58)"
check "o1b wave_closed holds and says why on the run file" '[ "$(ncalls launcher)" = 0 ] && grep -q "auto-resume: held — wave_closed (https://github.com/o/r/pull/58): pause_after_wave is on" < <(prog)'
out="$(bash "$AR" fire "$RF" --trigger install --installed 18.11.11)"
check "o1c the opt-out is per wave only: install still resumes the lane" '[ "$(ncalls lanes)" = 1 ]'
bash "$AR" set "$RF" pause_after_wave off >/dev/null
check "o1d set replaces the line (one line)" '[ "$(grep -c "^- pause_after_wave:" "$RF")" = 1 ] && grep -qx -- "- pause_after_wave: off" "$RF"'
fixture o1e
sed -i.bak 's/^- parallel: 3$/-  parallel :  3/' "$RF" && rm -f "$RF.bak"
printf -- '-  pause_after_wave :  on\n' > "$ROOT/o1e/pl"; awk -v l="$(cat "$ROOT/o1e/pl")" '{ print } /^-  parallel :/ { print l }' "$RF" > "$RF.t" && mv "$RF.t" "$RF"
out="$(STUB_GH_STATE=MERGED bash "$AR" fire "$RF" --trigger wave_closed --pr https://github.com/o/r/pull/59 2>&1)"
check "o1e a loosely spaced Run Config is still read (parallel, pause_after_wave)" '[ "$(ncalls launcher)" = 0 ] && grep -q "pause_after_wave is on" < <(printf "%s" "$out")'
bash "$AR" set "$RF" pause_after_wave off >/dev/null 2>&1
check "o1f set replaces a loosely spaced line instead of adding one" '[ "$(awk "/^## Run Config/{c=1;next} /^## /{c=0} c" "$RF" | grep -c "pause_after_wave")" = 1 ] && grep -qx -- "- pause_after_wave: off" "$RF"'

echo "(r1) two resumers race"
fixture r1
( STUB_LAUNCH_SLEEP=6 STUB_GH_STATE=MERGED bash "$AR" fire "$RF" --trigger wave_closed --pr https://github.com/o/r/pull/59 > "$ROOT/r1/a.out" 2>&1 ) &
pa=$!
( STUB_LAUNCH_SLEEP=6 STUB_GH_STATE=MERGED bash "$AR" fire "$RF" --trigger wave_closed --pr https://github.com/o/r/pull/59 > "$ROOT/r1/b.out" 2>&1 ) &
pb=$!
wait "$pa" "$pb"; wait_for_cmd 5 test -s "$STUB_REC/launcher.calls"
kill_claim
check "r1a exactly ONE coordinator start" '[ "$(ncalls launcher)" = 1 ]'
check "r1b the other resumer was held by the claim" 'grep -q "auto-resume: held — claim" < <(cat "$ROOT/r1/a.out" "$ROOT/r1/b.out")'
check "r1c one Progress line" '[ "$(prog | grep -c "auto-resume: wave_closed")" = 1 ]'
out="$(STUB_GH_STATE=MERGED bash "$AR" fire "$RF" --trigger wave_closed --pr https://github.com/o/r/pull/59)"
check "r1d a third resumer while that coordinator lives is held" '[ "$(ncalls launcher)" = 1 ] && grep -q "held — claimed by pid" < <(printf "%s" "$out")'

fixture r1e
out="$(STUB_GH_STATE=MERGED bash "$AR" fire "$RF" --trigger wave_closed --pr https://github.com/o/r/pull/61)"; wait_for_cmd 5 test -s "$STUB_REC/launcher.calls"
out="$(STUB_GH_STATE=MERGED bash "$AR" fire "$RF" --trigger wave_closed --pr https://github.com/o/r/pull/61)"
check "r1e a launcher that returned at once still holds the claim for the grace window" '[ "$(ncalls launcher)" = 1 ] && grep -q "held — claimed by pid" < <(printf "%s" "$out")'
sed -i.bak "s/^grace_until${TAB}.*/grace_until${TAB}1/" "$P/.supervisor/automate/$RUN.auto-resume.claim"; rm -f "$P/.supervisor/automate/$RUN.auto-resume.claim.bak"
out="$(STUB_GH_STATE=MERGED bash "$AR" fire "$RF" --trigger wave_closed --pr https://github.com/o/r/pull/61)"; wait_for_cmd 5 test "$(ncalls launcher)" = 2
check "r1f past the grace window (and the launcher gone) the claim is reclaimed" '[ "$(ncalls launcher)" = 2 ]'
echo "(r2) a dead holder's claim is reclaimed"
fixture r2
printf 'pid\t999999\npid_start\tx\ntrigger\twave_closed\nsince\t2026-01-01T00:00:00Z\n' > "$P/.supervisor/automate/$RUN.auto-resume.claim"
out="$(STUB_GH_STATE=MERGED bash "$AR" fire "$RF" --trigger wave_closed --pr https://github.com/o/r/pull/60)"
wait_for_cmd 5 test -s "$STUB_REC/launcher.calls"; kill_claim
check "r2a reclaimed and resumed" '[ "$(ncalls launcher)" = 1 ]'

echo "(s1) scan"
fixture s1
lane s1 L1 escalated escalated push_failed 18.11.9
out="$(bash "$AR" scan --root "$P" --installed 18.11.11)"
check "s1a scan fires install for a running coordinator run" '[ "$(ncalls lanes)" = 1 ]'
mkdir -p "$ROOT/s1/clone/.supervisor/automate"; cp "$RF" "$ROOT/s1/clone/.supervisor/automate/"; : > "$ROOT/s1/clone/.supervisor/automate/$RUN.lanes"
echo '{}' > "$ROOT/s1/clone/.supervisor/lane.json"
out="$(bash "$AR" scan --root "$ROOT/s1/clone" --installed 18.11.11)"
check "s1b scan in a lane clone does nothing" '[ "$(ncalls lanes)" = 1 ]'
check "s1c the SessionStart hook runs scan --detach" 'grep -q "automate-auto-resume.sh\" scan --detach" < <(jq -r ".hooks.SessionStart[]?.hooks[]?.command" "$SCRIPT_DIR/../hooks/hooks.json")'
check "s1d lane-answer arms the bounded answer check" 'grep -q "automate-auto-resume.sh\" arm-answer" "$SCRIPT_DIR/automate-lanes.d/relay.sh"'
fixture s1e
lane s1e L1 escalated escalated push_failed 18.11.9
LOOMWRIGHT_HOST_MODE=1 LOOMWRIGHT_AUTO_RESUME_ARM=1 bash "$AR" scan --root "$P" --installed 18.11.11 --detach   # host mode returns before anything is backgrounded
check "s1e under host mode the SessionStart scan does nothing (the host scans)" '[ "$(ncalls lanes)" = 0 ]'
LOOMWRIGHT_AUTO_RESUME_ARM=1 bash "$AR" scan --root "$P" --installed 18.11.11 --detach; wait_for_cmd 10 test -s "$STUB_REC/lanes.calls"
check "s1f without host mode the detached scan resumes the lane" '[ "$(ncalls lanes)" = 1 ]'

echo "(lc) load_cleared — lane-wait hands a lane HELD at launch back once admission allows (run"
echo "     automate-2026-12-09-005520, 2026-12-15: five coordinator wakes for L20, none launched it)"
fixture lc
lane lc L1 held_for_load null "" "" '{"session_id":"sess-1"}'
lane lc L2 held_for_load null
lane lc L3 running null
out="$(bash "$AR" decide "$RF" --trigger load_cleared 2>&1)"; rc=$?
check "lc1 load_cleared without --lane is a usage error (exit 2)" '[ "$rc" = 2 ] && grep -q "needs --lane" <<<"$out"'
out="$(bash "$AR" decide "$RF" --trigger load_cleared --lane L1)"
check "lc2 a held lane with a recorded session continues" '[ "$out" = "resume L1 continue — L1 was held_for_load and admission allows it now" ]'
out="$(bash "$AR" decide "$RF" --trigger load_cleared --lane L2)"
check "lc3 a lane HELD before it ever started is the plain launch (--continue refuses: no recorded session)" \
  '[ "$out" = "resume L2 launch — L2 was held_for_load and admission allows it now" ]'
out="$(bash "$AR" decide "$RF" --trigger load_cleared --lane L3)"
check "lc4 a lane that is not held_for_load (already relaunched) is left alone" '[ "$out" = "hold — L3 is not held_for_load" ]'
n0="$(prog | grep -c .)"
out="$(bash "$AR" fire "$RF" --trigger load_cleared --lane L2)"
check "lc5 fire runs the plain lane-launch under the run's owner command, never --continue" \
  '[ "$(calls lanes)" = "lane-launch $ROOT/lc/lanes/L2 --owner-command auto-resume load_cleared of run $RUN (started by the owner)" ]'
check "lc5b … says it launched (exit 0) and writes ONE Progress line" \
  'grep -q "auto-resume: load_cleared — L2 launch (exit 0)" <<<"$out" && [ "$(prog | grep -c .)" = $((n0 + 1)) ] && grep -q "auto-resume: load_cleared — L2 was held_for_load" < <(prog | tail -n 1)'
check "lc5c … and never starts a coordinator, and releases the claim" '[ "$(ncalls launcher)" = 0 ] && [ ! -f "$P/.supervisor/automate/$RUN.auto-resume.claim" ]'
n0="$(prog | grep -c .)"
out="$(STUB_LANES_RC=4 STUB_LANES_OUT="lane-launch: HELD — L1 — load busy" bash "$AR" fire "$RF" --trigger load_cleared --lane L1)"
check "lc6 a launch HELD again (exit 4) is quiet: no Progress line" \
  'grep -q "auto-resume: load_cleared — L1 continue (exit 4) — HELD again, kept held_for_load" <<<"$out" && [ "$(prog | grep -c .)" = "$n0" ]'
check "lc6b … and it used --continue for the lane with a session" 'grep -q "lane-launch $ROOT/lc/lanes/L1 --owner-command .* --continue$" < <(calls lanes | tail -n 1)'
n0="$(prog | grep -c .)"
out="$(STUB_LANES_RC=3 STUB_LANES_OUT="lane-launch: BLOCKED — L1 — no pinnable permission regime — need the owner" bash "$AR" fire "$RF" --trigger load_cleared --lane L1)"
check "lc6c a refusal that is not HELD is recorded (one Progress line)" '[ "$(prog | grep -c .)" = $((n0 + 1)) ] && grep -q "BLOCKED" < <(prog | tail -n 1)'
jq '(.lanes[] | select(.lane == "L3") | .questions) = [{"id":"toolu_q","question":"x?"}] | (.lanes[] | select(.lane == "L3") | .state) = "awaiting_input"' \
  "$ROOT/lc/status.json" > "$ROOT/lc/s.t" && mv "$ROOT/lc/s.t" "$ROOT/lc/status.json"
out="$(bash "$AR" decide "$RF" --trigger load_cleared --lane L2)"
check "lc7 a question open in ANOTHER lane does not stop it (it starts a lane, never a coordinator)" '[ "$out" = "resume L2 launch — L2 was held_for_load and admission allows it now" ]'
printf 'held | owner | since 2026-12-15T00:00:00Z\n' > "$P/.supervisor/automate/$RUN.L2.hold"
out="$(bash "$AR" decide "$RF" --trigger load_cleared --lane L2)"
check "lc8 a lane the owner held stays held" '[ "$out" = "hold — L2 is held by the owner" ]'
rm -f "$P/.supervisor/automate/$RUN.L2.hold"
bash "$AR" set "$RF" auto_resume off >/dev/null
out="$(bash "$AR" decide "$RF" --trigger load_cleared --lane L2)"
check "lc9 the owner's auto_resume off stops it (lane-wait then reports the relaunch instead)" \
  '[ "$out" = "hold — the owner stopped auto-resume for this run (auto_resume: off)" ]'
bash "$AR" set "$RF" auto_resume on >/dev/null
sed -i.bak 's/^## Status: running/## Status: paused/' "$RF"; rm -f "$RF.bak"
out="$(bash "$AR" decide "$RF" --trigger load_cleared --lane L2)"
check "lc10 a run that is not running starts nothing" '[ "$out" = "hold — run status is paused, not running" ]'
sed -i.bak 's/^## Status: paused/## Status: running/' "$RF"; rm -f "$RF.bak"
out="$(bash "$AR" decide "$RF" --trigger answer --lane L2 2>&1)"; rc=$?
check "lc11 --lane stays refused for the run-wide triggers" '[ "$rc" = 2 ]'

echo "(cs) trigger checks_settled — a lane parked check_pending whose checks went green at the parked head"
CS_SHA=f9efecf7c5feddaffa394f55e54639c1bade3b7a
# cs_lane <fixture> <L> <cause> — a lane parked escalated with a full escalation line (check `ci`, CS_SHA)
cs_lane() {
  lane "$1" "$2" escalated escalated "" 18.28.0
  printf -- '- escalation_cause: %s | check: ci | run_id: 50220422246 | attempt: 1 | sha: %s\n' "$3" "$CS_SHA" > "$ROOT/$1/esc.line"
  awk -v f="$ROOT/$1/esc.line" '{ print } /^- pause_reason: / { while ((getline l < f) > 0) print l }' \
    "$ROOT/$1/lanes/$2/.supervisor/automate/$RUN-$2.md" > "$ROOT/$1/rf.t" && mv "$ROOT/$1/rf.t" "$ROOT/$1/lanes/$2/.supervisor/automate/$RUN-$2.md"
}
cs_view() { # <head> <ci status> <ci conclusion> [<extra rollup entry json>] — the PR view checks_settled reads
  printf '{"state":"OPEN","headRefOid":"%s","statusCheckRollup":[{"name":"suite (1)","status":"COMPLETED","conclusion":"SUCCESS"},{"name":"ci","status":"%s","conclusion":"%s"}%s]}' \
    "$1" "$2" "$3" "${4:+,$4}"
}
fixture cs
cs_lane cs L1 check_pending
cs_lane cs L2 check_red
out="$(bash "$AR" decide "$RF" --trigger checks_settled 2>&1)"; rc=$?
check "cs1 checks_settled without --lane is a usage error (exit 2)" '[ "$rc" = 2 ] && grep -q "needs --lane" <<<"$out"'
out="$(STUB_GH_STATE="$(cs_view "$CS_SHA" COMPLETED SUCCESS)" bash "$AR" fire "$RF" --trigger checks_settled --lane L1)"
check "cs2 every check green at the parked head ⇒ ONE lane-launch --resume-run of that lane's run" \
  '[ "$(calls lanes)" = "lane-launch $ROOT/cs/lanes/L1 --owner-command auto-resume checks_settled of run $RUN (started by the owner) --resume-run $RUN-L1" ]'
check "cs3 one Progress line names the lane, the check and the head" \
  '[ "$(prog | grep -c "auto-resume: checks_settled — L1 parked escalated check_pending (ci) at f9efecf7c5fe; every check there is green now — resume-run")" = 1 ]'
check "cs4 no coordinator start" '[ "$(ncalls launcher)" = 0 ]'
cs_hold() { # <name> <lane> <view json> <expected hold text>
  local o; o="$(STUB_GH_STATE="$3" bash "$AR" decide "$RF" --trigger checks_settled --lane "$2")"
  check "$1" "[ \"\$(printf '%s' '$o')\" = 'hold — $4' ]"
}
cs_hold "cs5 a head that moved is never resumed here" L1 "$(cs_view 1111111111111111111111111111111111111111 COMPLETED SUCCESS)" \
  "https://github.com/o/r/pull/9 head moved ($CS_SHA → 111111111111): not the parked head"
cs_hold "cs6 a check still running ⇒ hold" L1 "$(cs_view "$CS_SHA" IN_PROGRESS "")" "https://github.com/o/r/pull/9: not every check at f9efecf7c5fe is green yet"
cs_hold "cs7 a red check anywhere in the rollup ⇒ hold" L1 "$(cs_view "$CS_SHA" COMPLETED SUCCESS '{"name":"claude-review","status":"COMPLETED","conclusion":"FAILURE"}')" \
  "https://github.com/o/r/pull/9: not every check at f9efecf7c5fe is green yet"
cs_hold "cs8 the named check absent from the rollup ⇒ hold" L1 '{"state":"OPEN","headRefOid":"'"$CS_SHA"'","statusCheckRollup":[{"name":"suite (1)","status":"COMPLETED","conclusion":"SUCCESS"}]}' \
  "https://github.com/o/r/pull/9: not every check at f9efecf7c5fe is green yet"
cs_hold "cs9 a PR that is not OPEN ⇒ hold" L1 '{"state":"MERGED","headRefOid":"'"$CS_SHA"'","statusCheckRollup":[]}' "https://github.com/o/r/pull/9 is not OPEN"
cs_hold "cs10 another cause (check_red) is not this trigger's" L2 "$(cs_view "$CS_SHA" COMPLETED SUCCESS)" "L2 escalation_cause is check_red, not check_pending"
cs_hold "cs11 an unreadable PR view ⇒ hold (fail closed)" L1 "not json" "https://github.com/o/r/pull/9 is not OPEN"
# a rerun at the parked head: the first ci attempt failed, a later attempt of the SAME (workflow, name) passed —
# checks-rollup.sh reads the old attempt as superseded, so this head is green, as the drain and the merge gate read it
CS_RERUN='{"state":"OPEN","headRefOid":"'"$CS_SHA"'","statusCheckRollup":[{"name":"suite (1)","status":"COMPLETED","conclusion":"SUCCESS"},{"name":"ci","workflowName":"CI","status":"COMPLETED","conclusion":"FAILURE","startedAt":"2026-12-18T01:00:00Z","completedAt":"2026-12-18T01:05:00Z"},{"name":"ci","workflowName":"CI","status":"COMPLETED","conclusion":"SUCCESS","startedAt":"2026-12-18T01:10:00Z","completedAt":"2026-12-18T01:15:00Z"}]}'
out="$(STUB_GH_STATE="$CS_RERUN" bash "$AR" decide "$RF" --trigger checks_settled --lane L1)"
check "cs11b a superseded red attempt of a rerun check does not hold (checks-rollup.sh judges the rollup)" \
  'grep -q "every check there is green now" <<<"$out" && ! grep -q "^hold" <<<"$out"'
# the shared library missing next to the script ⇒ every rollup reads unreadable ⇒ hold, never a resume
mkdir -p "$ROOT/cs-nolib"; cp "$AR" "$ROOT/cs-nolib/"
out="$(LOOMWRIGHT_AUTO_RESUME_LANES="${LOOMWRIGHT_AUTO_RESUME_LANES:-$SCRIPT_DIR/automate-lanes.sh}" STUB_GH_STATE="$(cs_view "$CS_SHA" COMPLETED SUCCESS)" \
  bash "$ROOT/cs-nolib/automate-auto-resume.sh" decide "$RF" --trigger checks_settled --lane L1 2>&1)"
check "cs11c checks-rollup.sh missing ⇒ hold (fail closed), no resume" \
  '[ "$out" = "hold — https://github.com/o/r/pull/9: not every check at f9efecf7c5fe is green yet" ]'
jq '(.lanes[] | select(.lane == "L1") | .questions) = [{"id":"toolu_q"}]' "$ROOT/cs/status.json" > "$ROOT/cs/s.t" && mv "$ROOT/cs/s.t" "$ROOT/cs/status.json"
cs_hold "cs12 a question open in that lane ⇒ hold" L1 "$(cs_view "$CS_SHA" COMPLETED SUCCESS)" "L1 is not parked escalated with no open question"
jq '(.lanes[] | select(.lane == "L1") | .questions) = []' "$ROOT/cs/status.json" > "$ROOT/cs/s.t" && mv "$ROOT/cs/s.t" "$ROOT/cs/status.json"
printf 'held | owner | since 2026-12-18T00:00:00Z\n' > "$P/.supervisor/automate/$RUN.L1.hold"
cs_hold "cs13 a lane the owner held stays held" L1 "$(cs_view "$CS_SHA" COMPLETED SUCCESS)" "L1 is held by the owner"
rm -f "$P/.supervisor/automate/$RUN.L1.hold"
bash "$AR" set "$RF" auto_resume off >/dev/null
cs_hold "cs14 the owner's auto_resume off stops it" L1 "$(cs_view "$CS_SHA" COMPLETED SUCCESS)" "the owner stopped auto-resume for this run (auto_resume: off)"
bash "$AR" set "$RF" auto_resume on >/dev/null
# the merge watcher: at `now mergeable` on a lane's check_pending line it fires checks_settled for that lane, once
fixture csw
CW="$ROOT/csw/lanes/L3"; mkdir -p "$CW/.supervisor/automate" "$ROOT/csw/mw"
( cd "$CW" && git init -q ) >/dev/null 2>&1
printf '{"schema_version":1,"lane":"L3","run_id":"%s-L3","parent_run_id":"%s","primary":"%s","parallel":5,"per_pr":true}\n' "$RUN" "$RUN" "$P" > "$CW/.supervisor/lane.json"
printf '# Automate Run: %s-L3\n## Status: paused\n## Current\n- item: x.md | status: escalated | pr: https://github.com/o/r/pull/60 | branch: b\n- pause_reason: escalated\n- escalation_cause: check_pending | check: ci | run_id: 50220422246 | attempt: 1 | sha: %s\n## Progress\n' "$RUN" "$CS_SHA" > "$CW/.supervisor/automate/$RUN-L3.md"
cp "$SCRIPT_DIR/automate-merge-watch.sh" "$ROOT/csw/mw/"
printf '#!/usr/bin/env bash\n[ "$1" = progress-append ] && printf "%%s\\n" "$3" >> "%s/progress.calls"\nexit 0\n' "$STUB_REC" > "$ROOT/csw/mw/automate-helpers.sh"
printf '#!/usr/bin/env bash\nprintf "%%s\\n" "$*" >> "%s/auto-resume.calls"\n' "$STUB_REC" > "$ROOT/csw/mw/automate-auto-resume.sh"
for s in notify-desktop.sh send-webhook.sh proc-registry.sh; do printf '#!/usr/bin/env bash\nexit 0\n' > "$ROOT/csw/mw/$s"; done
# gh: OPEN at the parked head while the settle re-check reads; the run view reads ci completed green; after
# CSW_POLLS state reads, MERGED (so the watcher exits)
cat > "$BIN/gh-csw" <<EOF
#!/usr/bin/env bash
case "\$*" in
  "run view"*) echo '{"attempt":1,"status":"completed","conclusion":"success","headSha":"$CS_SHA"}'; exit 0 ;;
  *statusCheckRollup*) echo '{"headRefOid":"$CS_SHA","statusCheckRollup":[{"name":"ci","status":"COMPLETED","conclusion":"SUCCESS"},{"name":"suite (1)","status":"COMPLETED","conclusion":"SUCCESS"}]}'; exit 0 ;;
esac
n=\$(cat "$ROOT/csw/n" 2>/dev/null || echo 0); n=\$((n + 1)); echo "\$n" > "$ROOT/csw/n"
if [ "\$n" -ge 3 ]; then echo '{"state":"CLOSED","headRefOid":"$CS_SHA"}'; else echo '{"state":"OPEN","headRefOid":"$CS_SHA"}'; fi
EOF
chmod +x "$BIN/gh-csw"
out="$(LOOMWRIGHT_GH_BIN="$BIN/gh-csw" LOOMWRIGHT_MERGE_WATCH_INTERVAL=1 LOOMWRIGHT_AUTO_RESUME_ARM=1 bash "$ROOT/csw/mw/automate-merge-watch.sh" "$CW/.supervisor/automate/$RUN-L3.md" x.md https://github.com/o/r/pull/60 2>&1)"
check "cs15 the merge watcher's now mergeable on a lane's check_pending line fires checks_settled for that lane, once" \
  '[ "$(calls auto-resume)" = "fire $P/.supervisor/automate/$RUN.md --trigger checks_settled --lane L3" ]'
rm -f "$STUB_REC/auto-resume.calls" "$ROOT/csw/n" "$CW/.supervisor/automate/$RUN-L3.merge-watch-reported" "$CW/.supervisor/automate/$RUN-L3.merge-watch"
out="$(LOOMWRIGHT_GH_BIN="$BIN/gh-csw" LOOMWRIGHT_MERGE_WATCH_INTERVAL=1 LOOMWRIGHT_AUTO_RESUME_ARM=0 bash "$ROOT/csw/mw/automate-merge-watch.sh" "$CW/.supervisor/automate/$RUN-L3.md" x.md https://github.com/o/r/pull/60 2>&1)"
check "cs16 disarmed (LOOMWRIGHT_AUTO_RESUME_ARM=0) it fires nothing" '[ "$(ncalls auto-resume)" = 0 ]'
rm -f "$ROOT/csw/n" "$CW/.supervisor/automate/$RUN-L3.merge-watch-reported" "$CW/.supervisor/automate/$RUN-L3.merge-watch"
rm -f "$CW/.supervisor/lane.json"
out="$(LOOMWRIGHT_GH_BIN="$BIN/gh-csw" LOOMWRIGHT_MERGE_WATCH_INTERVAL=1 LOOMWRIGHT_AUTO_RESUME_ARM=1 bash "$ROOT/csw/mw/automate-merge-watch.sh" "$CW/.supervisor/automate/$RUN-L3.md" x.md https://github.com/o/r/pull/60 2>&1)"
check "cs17 not a lane (a sequential run) ⇒ the now mergeable line only, nothing fired" '[ "$(ncalls auto-resume)" = 0 ] && grep -q "now mergeable: ci green" <<<"$out"'

echo "(nb) trigger network_back — a lane parked escalated network whose PR reads again (automate-followups/41, L6)"
fixture nb
lane nb L1 escalated escalated network 18.31.0
lane nb L2 escalated escalated check_pending 18.31.0
NB_RF1="$ROOT/nb/lanes/L1/.supervisor/automate/$RUN-L1.md"
sed -i.bak 's/^- escalation_cause: network | check: null /- escalation_cause: network | check: pr-claim.sh renew-if-due /' "$NB_RF1"; rm -f "$NB_RF1.bak"
NB_OPEN='{"state":"OPEN","headRefOid":"4270a90bb457db80d29ea0121d0e8efb2b336166"}'
nb_retry_line() { # <k> — one RECONCILE network retry line in L1's run file
  printf -- '- 2026-12-19T1%s:00:00Z network retry %s: https://github.com/o/r/pull/9 parked escalated network (pr-claim.sh renew-if-due) — GitHub answers again; the claim is retaken, re-entering the drain at 4270a90b\n' "$1" "$1" >> "$NB_RF1"
}
out="$(bash "$AR" decide "$RF" --trigger network_back 2>&1)"; rc=$?
check "nb1 network_back without --lane is a usage error (exit 2)" '[ "$rc" = 2 ] && grep -q "needs --lane" <<<"$out"'
out="$(STUB_GH_STATE="$NB_OPEN" bash "$AR" fire "$RF" --trigger network_back --lane L1)"
check "nb2 L6 — parked escalated network, the PR reads OPEN again ⇒ ONE lane-launch --resume-run of that lane's run" \
  '[ "$(calls lanes)" = "lane-launch $ROOT/nb/lanes/L1 --owner-command auto-resume network_back of run $RUN (started by the owner) --resume-run $RUN-L1" ]'
check "nb3 one Progress line names the lane, the failing step and the retry count" \
  '[ "$(prog | grep -c "auto-resume: network_back — L1 parked escalated network (pr-claim.sh renew-if-due); https://github.com/o/r/pull/9 reads again — automatic network retry 1 of 3 — resume-run")" = 1 ]'
check "nb4 no coordinator start" '[ "$(ncalls launcher)" = 0 ]'
nb_hold() { # <name> <lane> <view json> <expected hold text>
  local o; o="$(STUB_GH_STATE="$3" bash "$AR" decide "$RF" --trigger network_back --lane "$2")"
  check "$1" "[ \"\$(printf '%s' '$o')\" = 'hold — $4' ]"
}
nb_hold "nb5 GitHub still unreachable (no readable PR view) ⇒ hold" L1 "not json" "https://github.com/o/r/pull/9 does not read OPEN (GitHub may still be unreachable)"
nb_hold "nb6 a PR that is not OPEN ⇒ hold" L1 '{"state":"MERGED","headRefOid":"x"}' "https://github.com/o/r/pull/9 does not read OPEN (GitHub may still be unreachable)"
nb_hold "nb7 another cause (check_pending) is not this trigger's" L2 "$NB_OPEN" "L2 escalation_cause is check_pending, not network"
nb_retry_line 1; nb_retry_line 2
out="$(STUB_GH_STATE="$NB_OPEN" bash "$AR" decide "$RF" --trigger network_back --lane L1)"
check "nb8 two automatic retries already ⇒ still resumes, numbered 3 of 3" 'grep -q "automatic network retry 3 of 3" <<<"$out" && ! grep -q "^notify" <<<"$out"'
nb_retry_line 3
rm -f "$STUB_REC/lanes.calls"
out="$(STUB_GH_STATE="$NB_OPEN" bash "$AR" fire "$RF" --trigger network_back --lane L1)"
check "nb9 the bound — 3 of 3 retries used ⇒ no lane-launch, ONE notify naming the manual re-drain" \
  '[ "$(ncalls lanes)" = 0 ] && grep -q "notify — L1 network retries used up (3 of 3) for https://github.com/o/r/pull/9" <<<"$out" && [ "$(prog | grep -c "held — network_back: L1 network retries used up (3 of 3)")" = 1 ] && grep -q "lane-launch L1 --resume-run $RUN-L1" <<<"$out"'
out="$(STUB_GH_STATE="$NB_OPEN" bash "$AR" fire "$RF" --trigger network_back --lane L1)"
check "nb10 the used-up notice is said once per park (a second fire adds no line)" '[ "$(prog | grep -c "network retries used up")" = 1 ] && [ "$(ncalls lanes)" = 0 ]'
out="$(STUB_GH_STATE="$NB_OPEN" LOOMWRIGHT_NETWORK_RETRY_MAX=5 bash "$AR" decide "$RF" --trigger network_back --lane L1)"
check "nb11 LOOMWRIGHT_NETWORK_RETRY_MAX raises the bound (3 used of 5 ⇒ resumes, retry 4 of 5)" 'grep -q "automatic network retry 4 of 5" <<<"$out"'
# mutation control: a trigger that ignores the retry count resumes forever — the bound test must fail against it
mkdir -p "$ROOT/nb-mut"; sed 's/if \[ "\$used" -ge "\$NET_RETRY_MAX" \]; then/if false; then/' "$AR" > "$ROOT/nb-mut/automate-auto-resume.sh"
cp "$SCRIPT_DIR/checks-rollup.sh" "$ROOT/nb-mut/" 2>/dev/null
out="$(LOOMWRIGHT_AUTO_RESUME_LANES="${LOOMWRIGHT_AUTO_RESUME_LANES:-$SCRIPT_DIR/automate-lanes.sh}" STUB_GH_STATE="$NB_OPEN" bash "$ROOT/nb-mut/automate-auto-resume.sh" decide "$RF" --trigger network_back --lane L1 2>&1)"
check "nb12 mutation: with no retry count the trigger resumes past the bound (the nb9 check would fail)" \
  '! cmp -s "$AR" "$ROOT/nb-mut/automate-auto-resume.sh" && grep -q "^resume L1 resume-run" <<<"$out"'
# the trigger's own PR read retries a transient network error (review of #1258: GitHub flapping again seconds after
# the watcher's poll must not cost the lane its resume) — and never retries a refusal
cat > "$BIN/gh-nbr" <<NBR
#!/usr/bin/env bash
[ "\$*" = "pr view https://github.com/o/r/pull/9 --json state,headRefOid" ] || exec "$BIN/gh" "\$@"
n=\$(cat "$ROOT/nb/r" 2>/dev/null || echo 0); n=\$((n + 1)); echo "\$n" > "$ROOT/nb/r"
case "\${NBR_MODE:-net}" in
  net) if [ "\$n" -le 2 ]; then echo 'error connecting to api.github.com' >&2; exit 1; fi ;;
  refuse) echo 'HTTP 404: Not Found' >&2; exit 1 ;;
esac
echo '$NB_OPEN'
NBR
chmod +x "$BIN/gh-nbr"; rm -f "$ROOT/nb/r"
out="$(LOOMWRIGHT_GH_BIN="$BIN/gh-nbr" AR_NET_RETRY_DELAYS="0 0 0" LOOMWRIGHT_NETWORK_RETRY_MAX=5 bash "$AR" decide "$RF" --trigger network_back --lane L1)"
check "nb16 the trigger's PR read fails twice on the network, then answers ⇒ it still resumes (3 reads)" \
  'grep -q "^resume L1 resume-run" <<<"$out" && [ "$(cat "$ROOT/nb/r")" = 3 ]'
rm -f "$ROOT/nb/r"
out="$(LOOMWRIGHT_GH_BIN="$BIN/gh-nbr" NBR_MODE=refuse AR_NET_RETRY_DELAYS="0 0 0" LOOMWRIGHT_NETWORK_RETRY_MAX=5 bash "$AR" decide "$RF" --trigger network_back --lane L1)"
check "nb17 a refusal (HTTP 404) is read once and holds" 'grep -q "does not read OPEN" <<<"$out" && [ "$(cat "$ROOT/nb/r")" = 1 ]'
rm -f "$ROOT/nb/r"
out="$(LOOMWRIGHT_GH_BIN="$BIN/gh-nbr" AR_NET_RETRY_DELAYS="" LOOMWRIGHT_NETWORK_RETRY_MAX=5 bash "$AR" decide "$RF" --trigger network_back --lane L1)"
check "nb18 AR_NET_RETRY_DELAYS empty ⇒ one read, hold (the hermetic default)" 'grep -q "does not read OPEN" <<<"$out" && [ "$(cat "$ROOT/nb/r")" = 1 ]'
NB_UNREAD="$(bash -c '. "$1/net-transient.sh"; printf %s "$NET_PR_UNREAD"' _ "$SCRIPT_DIR")"
check "nb18b the real trigger's PR-read hold carries net-transient.sh's NET_PR_UNREAD, the text the merge watcher matches" \
  '[ -n "$NB_UNREAD" ] && grep -qF -- "$NB_UNREAD" <<<"$out"'
# the merge watcher: a poll that READS the PR on a lane's network line fires network_back for that lane, once
fixture nbw
NW="$ROOT/nbw/lanes/L6"; mkdir -p "$NW/.supervisor/automate" "$ROOT/nbw/mw"
( cd "$NW" && git init -q ) >/dev/null 2>&1
printf '{"schema_version":1,"lane":"L6","run_id":"%s-L6","parent_run_id":"%s","primary":"%s","parallel":7,"per_pr":true}\n' "$RUN" "$RUN" "$P" > "$NW/.supervisor/lane.json"
printf '# Automate Run: %s-L6\n## Status: paused\n## Current\n- item: x.md | status: escalated | pr: https://github.com/o/r/pull/1253 | branch: b\n- pause_reason: escalated\n- escalation_cause: network | check: pr-claim.sh renew-if-due | run_id: null | attempt: null | sha: null | error: claim_lost — unreadable reason=error connecting to api.github.com\n## Progress\n' "$RUN" > "$NW/.supervisor/automate/$RUN-L6.md"
cp "$SCRIPT_DIR/automate-merge-watch.sh" "$ROOT/nbw/mw/"
printf '#!/usr/bin/env bash\n[ "$1" = progress-append ] && printf "%%s\\n" "$3" >> "%s/progress.calls"\nexit 0\n' "$STUB_REC" > "$ROOT/nbw/mw/automate-helpers.sh"
printf '#!/usr/bin/env bash\nprintf "%%s\\n" "$*" >> "%s/auto-resume.calls"\n' "$STUB_REC" > "$ROOT/nbw/mw/automate-auto-resume.sh"
for s in notify-desktop.sh send-webhook.sh proc-registry.sh; do printf '#!/usr/bin/env bash\nexit 0\n' > "$ROOT/nbw/mw/$s"; done
# gh: the first poll fails (GitHub unreachable), then two OPEN reads, then CLOSED (so the watcher exits)
cat > "$BIN/gh-nbw" <<NBW
#!/usr/bin/env bash
n=\$(cat "$ROOT/nbw/n" 2>/dev/null || echo 0); n=\$((n + 1)); echo "\$n" > "$ROOT/nbw/n"
if [ "\$n" = 1 ]; then echo 'error connecting to api.github.com' >&2; exit 1; fi
if [ "\$n" -ge 4 ]; then echo '{"state":"CLOSED","headRefOid":"4270a90bb457db80d29ea0121d0e8efb2b336166"}'; else echo '{"state":"OPEN","headRefOid":"4270a90bb457db80d29ea0121d0e8efb2b336166"}'; fi
NBW
chmod +x "$BIN/gh-nbw"
out="$(LOOMWRIGHT_GH_BIN="$BIN/gh-nbw" LOOMWRIGHT_MERGE_WATCH_INTERVAL=1 LOOMWRIGHT_AUTO_RESUME_ARM=1 bash "$ROOT/nbw/mw/automate-merge-watch.sh" "$NW/.supervisor/automate/$RUN-L6.md" x.md https://github.com/o/r/pull/1253 2>&1)"
check "nb13 the merge watcher: a failed poll fires nothing; the first poll that reads the PR fires network_back for L6, once" \
  '[ "$(calls auto-resume)" = "fire $P/.supervisor/automate/$RUN.md --trigger network_back --lane L6" ]'
rm -f "$STUB_REC/auto-resume.calls" "$ROOT/nbw/n" "$NW/.supervisor/automate/$RUN-L6.merge-watch"
out="$(LOOMWRIGHT_GH_BIN="$BIN/gh-nbw" LOOMWRIGHT_MERGE_WATCH_INTERVAL=1 LOOMWRIGHT_AUTO_RESUME_ARM=1 bash "$ROOT/nbw/mw/automate-merge-watch.sh" "$NW/.supervisor/automate/$RUN-L6.md" x.md https://github.com/o/r/pull/1253 2>&1)"
check "nb14 a watcher restart on the same park line fires nothing again (the -net-reported latch)" '[ "$(ncalls auto-resume)" = 0 ]'
rm -f "$ROOT/nbw/n" "$NW/.supervisor/automate/$RUN-L6.merge-watch" "$NW/.supervisor/automate/$RUN-L6.merge-watch-net-reported" "$STUB_REC/progress.calls"
out="$(LOOMWRIGHT_GH_BIN="$BIN/gh-nbw" LOOMWRIGHT_MERGE_WATCH_INTERVAL=1 LOOMWRIGHT_AUTO_RESUME_ARM=0 bash "$ROOT/nbw/mw/automate-merge-watch.sh" "$NW/.supervisor/automate/$RUN-L6.md" x.md https://github.com/o/r/pull/1253 2>&1)"
check "nb15 disarmed (LOOMWRIGHT_AUTO_RESUME_ARM=0) it fires nothing and writes ONE network back line naming the re-drain" \
  '[ "$(ncalls auto-resume)" = 0 ] && [ "$(grep -c "merge-watch: network back: https://github.com/o/r/pull/1253 reads again" "$STUB_REC/progress.calls")" = 1 ]'

# the watcher's latch goes on only once the trigger reached an outcome: a fire that held on its own PR read is retried
# on the next poll that reads the PR (review of #1258)
# the stub holds with the library's own text (NET_PR_UNREAD), and the watcher copy gets the library beside it
NB_UNREAD="$(bash -c '. "$1/net-transient.sh"; printf %s "$NET_PR_UNREAD"' _ "$SCRIPT_DIR")"
cp "$SCRIPT_DIR/net-transient.sh" "$ROOT/nbw/mw/"
printf '#!/usr/bin/env bash\nprintf "%%s\\n" "$*" >> "%s/auto-resume.calls"\nc=$(grep -c . "%s/auto-resume.calls")\n[ "$c" = 1 ] && echo "auto-resume: held — https://github.com/o/r/pull/1253 %s"\nexit 0\n' "$STUB_REC" "$STUB_REC" "$NB_UNREAD" > "$ROOT/nbw/mw/automate-auto-resume.sh"
rm -f "$STUB_REC/auto-resume.calls" "$ROOT/nbw/n" "$NW/.supervisor/automate/$RUN-L6.merge-watch" "$NW/.supervisor/automate/$RUN-L6.merge-watch-net-reported"
out="$(LOOMWRIGHT_GH_BIN="$BIN/gh-nbw" LOOMWRIGHT_MERGE_WATCH_INTERVAL=1 LOOMWRIGHT_AUTO_RESUME_ARM=1 bash "$ROOT/nbw/mw/automate-merge-watch.sh" "$NW/.supervisor/automate/$RUN-L6.md" x.md https://github.com/o/r/pull/1253 2>&1)"
check "nb19 the first fire held on its own PR read ⇒ no latch, the next OPEN poll fires again (2 fires), then latched" \
  '[ "$(ncalls auto-resume)" = 2 ] && [ -s "$NW/.supervisor/automate/$RUN-L6.merge-watch-net-reported" ]'
# mutation control: the latch written before the fire (the reviewed ordering) ⇒ one fire only, nb19 would fail
sed 's/^  \[ "\$(cat "\$NET_REPORTED" 2>\/dev\/null)" = "\$key" \] \&\& return 0$/&\n  printf "%s\\n" "$key" > "$NET_REPORTED"/' "$SCRIPT_DIR/automate-merge-watch.sh" > "$ROOT/nbw/mw/automate-merge-watch.sh"
rm -f "$STUB_REC/auto-resume.calls" "$ROOT/nbw/n" "$NW/.supervisor/automate/$RUN-L6.merge-watch" "$NW/.supervisor/automate/$RUN-L6.merge-watch-net-reported"
out="$(LOOMWRIGHT_GH_BIN="$BIN/gh-nbw" LOOMWRIGHT_MERGE_WATCH_INTERVAL=1 LOOMWRIGHT_AUTO_RESUME_ARM=1 bash "$ROOT/nbw/mw/automate-merge-watch.sh" "$NW/.supervisor/automate/$RUN-L6.md" x.md https://github.com/o/r/pull/1253 2>&1)"
check "nb20 mutation: the latch written before the fire ⇒ the held fire is never retried (nb19 would fail)" \
  '! cmp -s "$SCRIPT_DIR/automate-merge-watch.sh" "$ROOT/nbw/mw/automate-merge-watch.sh" && [ "$(ncalls auto-resume)" = 1 ]'
cp "$SCRIPT_DIR/automate-merge-watch.sh" "$ROOT/nbw/mw/"
# a re-drain that hit the same network error re-parks with a byte-identical escalation line; the `network retry <k>:`
# line RECONCILE wrote in between makes it a new park, so the watcher hands it over again (review of #1258 at 23c44229)
printf '#!/usr/bin/env bash\nprintf "%%s\\n" "$*" >> "%s/auto-resume.calls"\nexit 0\n' "$STUB_REC" > "$ROOT/nbw/mw/automate-auto-resume.sh"
NBW_RF="$NW/.supervisor/automate/$RUN-L6.md"
nbw_run() { rm -f "$ROOT/nbw/n" "$NW/.supervisor/automate/$RUN-L6.merge-watch"
  LOOMWRIGHT_GH_BIN="$BIN/gh-nbw" LOOMWRIGHT_MERGE_WATCH_INTERVAL=1 LOOMWRIGHT_AUTO_RESUME_ARM=1 bash "$ROOT/nbw/mw/automate-merge-watch.sh" "$NBW_RF" x.md https://github.com/o/r/pull/1253 >/dev/null 2>&1; }
rm -f "$STUB_REC/auto-resume.calls" "$NW/.supervisor/automate/$RUN-L6.merge-watch-net-reported"
nbw_run
printf -- '- 2026-12-20T07:00:00Z network retry 1: https://github.com/o/r/pull/1253 parked escalated network (pr-claim.sh renew-if-due) — GitHub answers again; the claim is retaken, re-entering the drain at 4270a90b\n' >> "$NBW_RF"
nbw_run
check "nb21 the same network line again after one re-drain (a retry line between) ⇒ handed over again (2 fires)" '[ "$(ncalls auto-resume)" = 2 ]'
nbw_run
check "nb22 … and a restart on that same park still fires nothing more (still 2)" '[ "$(ncalls auto-resume)" = 2 ]'
# mutation control: the key without the retry count ⇒ the second park reads as the first, nb21 would fail
sed 's/^  key="\$(printf .%s\\t%s\\t%s\\t%s. "\$item" "\$pr_url" "\$l" "\$(net_retry_count "\$rf_abs" "\$pr_url")")"$/  key="$(printf "%s\\t%s\\t%s" "$item" "$pr_url" "$l")"/' "$SCRIPT_DIR/automate-merge-watch.sh" > "$ROOT/nbw/mw/automate-merge-watch.sh"
grep -v '^- 2026-12-20T07:00:00Z network retry 1:' "$NBW_RF" > "$NBW_RF.t" && mv "$NBW_RF.t" "$NBW_RF"
rm -f "$STUB_REC/auto-resume.calls" "$NW/.supervisor/automate/$RUN-L6.merge-watch-net-reported"
nbw_run
printf -- '- 2026-12-20T07:00:00Z network retry 1: https://github.com/o/r/pull/1253 parked escalated network (pr-claim.sh renew-if-due) — GitHub answers again; the claim is retaken, re-entering the drain at 4270a90b\n' >> "$NBW_RF"
nbw_run
check "nb23 mutation: the key without the retry count ⇒ the second park is never handed over (nb21 would fail)" \
  '! cmp -s "$SCRIPT_DIR/automate-merge-watch.sh" "$ROOT/nbw/mw/automate-merge-watch.sh" && [ "$(ncalls auto-resume)" = 1 ]'
cp "$SCRIPT_DIR/automate-merge-watch.sh" "$ROOT/nbw/mw/"

echo "(sp) the default spawn's argv"
# the only group that leaves LOOMWRIGHT_AUTO_RESUME_LAUNCHER unset; `claude` is a PATH stub, one argument per line
# (newlines never occur in this argv), published by rename so a reader never sees half of it
mkdir -p "$ROOT/spbin"
cat > "$ROOT/spbin/claude" <<'EOF'
#!/usr/bin/env bash
printf '%s\n' "$@" > "$STUB_REC/claude.tmp" && mv "$STUB_REC/claude.tmp" "$STUB_REC/claude.argv"
exec sleep 2
EOF
chmod +x "$ROOT/spbin/claude"
sp_const() { sed -n "s/^$1=\"\(.*\)\"\$/\1/p" "$AR"; }
# sp_fire <automate-auto-resume.sh> — one wave_closed resume through the default launcher
sp_fire() {
  ( unset LOOMWRIGHT_AUTO_RESUME_LAUNCHER
    PATH="$ROOT/spbin:$PATH" STUB_GH_STATE=MERGED bash "$1" fire "$RF" --trigger wave_closed --pr https://github.com/o/r/pull/50 ) >/dev/null 2>&1
  wait_for_cmd 5 test -s "$STUB_REC/claude.argv"; kill_claim
}
# sp_want <plugin root> — the whole expected argv
sp_want() {
  printf '%s\n' -p "/loomwright:automate --resume $RUN" --output-format stream-json --verbose --strict-mcp-config \
    --permission-mode acceptEdits --allowedTools "$(sp_const AR_ALLOWED_TOOLS)" --disallowedTools "$(sp_const AR_DISALLOWED_FIXED)" \
    --plugin-dir "$1" --append-system-prompt "$(sp_const AR_SYS)"
}
fixture sp1
sp_fire "$AR"
check "sp1 claude receives exactly the pinned argv, --strict-mcp-config included" \
  '[ -s "$STUB_REC/claude.argv" ] && [ "$(cat "$STUB_REC/claude.argv")" = "$(sp_want "$(cd "$SCRIPT_DIR/.." && pwd -P)")" ]'
check "sp2 no connector set and no settings filter is passed (project settings still load)" \
  '[ -s "$STUB_REC/claude.argv" ] && ! grep -qxE -e "--mcp-config|--setting-sources" "$STUB_REC/claude.argv"'
fixture sp3
PATH="$ROOT/spbin:$PATH" STUB_GH_STATE=MERGED bash "$AR" fire "$RF" --trigger wave_closed --pr https://github.com/o/r/pull/50 >/dev/null 2>&1
wait_for_cmd 5 test -s "$STUB_REC/launcher.calls"
check "sp3 with the launcher seam set: its four arguments, and claude is never started" \
  '[ "$(calls launcher)" = "$(cd "$P" && pwd -P)|$RUN|/loomwright:automate --resume $RUN|wave_closed" ] && [ ! -e "$STUB_REC/claude.argv" ]'
# mutation control: the flag deleted from a copy of the script tree ⇒ sp1's comparison fails
mkdir -p "$ROOT/spmut"; cp -R "$SCRIPT_DIR" "$ROOT/spmut/scripts"
sed 's/ --strict-mcp-config / /' "$AR" > "$ROOT/spmut/scripts/automate-auto-resume.sh"
fixture sp4
sp_fire "$ROOT/spmut/scripts/automate-auto-resume.sh"
check "sp4 mutation: without the flag the argv differs from the pinned one (sp1 would fail)" \
  '! cmp -s "$AR" "$ROOT/spmut/scripts/automate-auto-resume.sh" && [ -s "$STUB_REC/claude.argv" ] && [ "$(cat "$STUB_REC/claude.argv")" != "$(sp_want "$(cd "$ROOT/spmut" && pwd -P)")" ]'

echo "(c1) contracts"
enum="$(sed -n 's/.*cause enum \([a-z_|]*\).*/\1/p' "$SCRIPT_DIR/automate-helpers.d/runfile.sh" | head -n 1)"
cur="$(jq -r .version "$SCRIPT_DIR/../.claude-plugin/plugin.json")"
bad=""
while IFS="$TAB" read -r c v _; do
  case "$c" in ''|'#'*) continue ;; esac
  case "|$enum|" in *"|$c|"*) ;; *) bad="$bad $c(not a cause)" ;; esac
  grep -qx "$v" < <(printf '%s\n%s\n' "$v" "$cur" | sort -t. -k1,1n -k2,2n -k3,3n | head -n 1) || bad="$bad $c($v unreleased)"
done < "$SCRIPT_DIR/../docs/escalation-cause-fixes.tsv"
check "c1a every cause-table row is a current-escalation cause at a released version" '[ -n "$enum" ] && [ -z "$bad" ]'
lane_dis="$(sed -n 's/^LANE_DISALLOWED_FIXED="\(.*\)"$/\1/p' "$SCRIPT_DIR/automate-lanes.sh")"
lane_all="$(sed -n 's/^LANE_ALLOWED_TOOLS="\(.*\)"$/\1/p' "$SCRIPT_DIR/automate-lanes.sh")"
check "c1b the headless coordinator's tool policy equals the lane's" 'grep -qxF "AR_DISALLOWED_FIXED=\"$lane_dis\"" "$AR" && grep -qxF "AR_ALLOWED_TOOLS=\"$lane_all\"" "$AR"'
undoc=""
for k in lane path run_id state reason run_status pause_reason questions last_launch_utc; do
  grep -q "^| \`$k\` |" "$SCRIPT_DIR/../docs/result-schemas/lane-status-json.md" || undoc="$undoc $k"
done
check "c1c every lane-status key read is documented" '[ -z "$undoc" ]'

echo
echo "RESULT: $pass passed, $fail failed"
[ "$fail" -eq 0 ] || exit 1
exit 0
