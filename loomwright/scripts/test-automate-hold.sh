#!/usr/bin/env bash
# test-automate-hold.sh — self-tests for automate-hold.sh (Studio D70: hold a run or a lane under load, release it).
# Hermetic: every run file, lane, rule file and stub lives under one mktemp -d root; the machine sample, the
# notifiers, the coordinator launcher, automate-lanes.sh and run-lock.sh are stubs; no network, no claude.
#
# Groups (D70 acceptance tests in brackets):
#   (a) authority: an owner hold or release without the owner's command is BLOCKED (exit 3), nothing written; a value
#       flag with no value is a usage error (exit 2), never a hang; --by
#       rule without a rule is refused
#   (b) hold [AT1]: the Run Config `hold:` line and ONE `hold: entered` Progress line; a second hold is a no-op;
#       nothing is signalled (the running pid lives); check / check-runfile / check-checkout read it from the
#       primary, from a lane's run file and from a lane clone; a lane hold holds that lane alone
#   (c) ci-slot [AT1]: `ci-slot.sh acquire` from a held lane's clone waits `held for load: hold: owner since …`
#   (d) the rule's no-flap evaluation [AT4]: enter 3×CPUs for 600 s, exit 1.5× with calm_s 900
#   (e) an owner hold is never released by tick; `release --after-calm` hands it to the rule [AT5]
#   (f) no rule / a malformed rule [AT6]: tick prints `hold: no rule`; `rule set` of a malformed rule exits 2 and
#       keeps the old rule
#   (g) decide on a held run [AT7]: `hold — run held by …` for install, answer and wave_closed
#   (h) release [AT3]: the pending answer delivered, the held_for_load lane continued, the coordinator resumed through
#       the launcher seam only with the probe clear, one `auto-resume: hold_released —` line per action; a second
#       concurrent release reads `held — claimed by pid …` and acts on nothing
#   (i) status --json [AT11]: every key documented in docs/result-schemas/automate-hold-json.md with its type; the
#       schema is listed in capabilities.json
#   (j) the lane-sampler calls tick-run each sample (source pin)
. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/hermetic-test-env.sh"
set -uo pipefail
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
. "$SCRIPT_DIR/wait-lib.sh"
SUT="$SCRIPT_DIR/automate-hold.sh"
AR="$SCRIPT_DIR/automate-auto-resume.sh"

pass=0; fail=0
ok() { echo "  ok: $1"; pass=$((pass+1)); }
no() { echo "  FAIL: $1"; fail=$((fail+1)); }
check() { if eval "$2"; then ok "$1"; else no "$1"; fi; }

command -v jq >/dev/null 2>&1 || { echo "test-automate-hold: jq absent — skipping"; echo "RESULT: 0 passed, 0 failed (jq absent, vacuous)"; exit 0; }
[ -f "$SUT" ] || { echo "  FAIL: $SUT does not exist"; echo "RESULT: 0 passed, 1 failed"; exit 1; }

ROOT="$(mktemp -d)"; ROOT="$(cd "$ROOT" && pwd -P)"
KILL_PIDS=""
cleanup() { for p in $KILL_PIDS; do kill "$p" 2>/dev/null; done; rm -rf "$ROOT" 2>/dev/null; }
trap cleanup EXIT
TAB="$(printf '\t')"

# ---- stubs ----
BIN="$ROOT/bin"; mkdir -p "$BIN"
cat > "$BIN/lanes" <<'EOF'
#!/usr/bin/env bash
printf '%s\n' "$*" >> "$STUB_REC/lanes.calls"
sleep "${STUB_LANES_SLEEP:-0}"
echo "$1: done (stub)"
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
cat > "$BIN/notify" <<'EOF'
#!/usr/bin/env bash
printf '%s\t%s\n' "$1" "$2" >> "$STUB_REC/notify.calls"
EOF
cat > "$BIN/sample" <<'EOF'
#!/usr/bin/env bash
cat "$STUB_REC/sample.json"
EOF
chmod +x "$BIN"/*
export LOOMWRIGHT_AUTO_RESUME_LANES="$BIN/lanes" LOOMWRIGHT_AUTO_RESUME_LAUNCHER="$BIN/launcher" \
  LOOMWRIGHT_AUTO_RESUME_RUN_LOCK="$BIN/runlock" LOOMWRIGHT_HOLD_NOTIFY_CMD="$BIN/notify" \
  LOOMWRIGHT_HOLD_SAMPLE_CMD="bash '$BIN/sample'" LOOMWRIGHT_HOLD_RULE_FILE="$ROOT/rule/hold-rule.json"
OWN=(--owner-command "/automate hold")

# fixture <name> [parallel] — a primary with a running run; sets P, RF, RUN, AD, STUB_REC
fixture() {
  P="$ROOT/$1/primary"; RUN="automate-2026-12-10-000001"; AD="$P/.supervisor/automate"; RF="$AD/$RUN.md"
  mkdir -p "$AD" "$ROOT/$1/rec"
  STUB_REC="$ROOT/$1/rec"; export STUB_REC
  git init -q "$P" 2>/dev/null
  { printf '# Automate Run: %s — test\n## Status: running\n## Source\n- backlog x.md\n## Run Config\n' "$RUN"
    printf -- '- mode: safe | limit: 9 | trust_unprotected: false\n'
    [ "${2:-}" = parallel ] && printf -- '- parallel: 3\n'
    printf '## Queue\n- [ ] a.md\n## Current\n- item: null | status: running | pr: null | branch: null\n- pause_reason: null\n## Progress\n- 2026-12-10T00:00:01Z run created\n'
  } > "$RF"
  : > "$AD/$RUN.lanes"
  printf '{"schema_version":1,"lanes":[]}\n' > "$ROOT/$1/status.json"
  export LOOMWRIGHT_AUTO_RESUME_STATUS_JSON="$ROOT/$1/status.json"
  rm -f "$LOOMWRIGHT_HOLD_RULE_FILE"
}
# lane <fixture> <L> <state> [<pause_reason>] — a lane clone (lane.json, its run file) + its lane-status entry
lane() {
  local fx="$1" l="$2" st="$3" pr="${4:-null}" lp rid
  lp="$ROOT/$fx/lanes/$l"; rid="$RUN-$l"
  mkdir -p "$lp/.supervisor/automate"; git init -q "$lp" 2>/dev/null
  jq -n --arg l "$l" --arg r "$rid" --arg p "$RUN" --arg pr "$P" '{schema_version: 1, lane: $l, run_id: $r, parent_run_id: $p, primary: $pr}' > "$lp/.supervisor/lane.json"
  printf '# Automate Run: %s\n## Status: running\n## Current\n- item: x.md | status: running | pr: null | branch: b\n- pause_reason: %s\n## Progress\n' "$rid" "$pr" > "$lp/.supervisor/automate/$rid.md"
  printf '%s\t%s\tx.md\t%s\t-\t%s\t-\t-\t-\t-\n' "$l" "$lp" "$rid" "$st" >> "$AD/$RUN.lanes"
  jq --arg l "$l" --arg p "$lp" --arg r "$rid" --arg s "$st" --arg pr "$pr" \
    '.lanes += [{lane: $l, path: $p, run_id: $r, state: $s, run_status: "running", pause_reason: $pr, questions: [], reason: ""}]' \
    "$ROOT/$fx/status.json" > "$ROOT/$fx/status.tmp" && mv "$ROOT/$fx/status.tmp" "$ROOT/$fx/status.json"
}
prog() { awk '/^## Progress/{p=1;next} /^## /{p=0} p' "$RF"; }
hold_line() { awk '/^## Run Config/{c=1;next} /^## /{c=0} c && /^- hold: /' "$RF"; }
calls() { cat "$STUB_REC/$1.calls" 2>/dev/null; }
ncalls() { calls "$1" | grep -c . | tr -d ' '; }
sample() { printf '{"load":{"load1":%s},"cpus":4,"memory":{"pressure":"ok","swap_used_mb":0},"disks":[]}\n' "$1" > "$STUB_REC/sample.json"; }
tick_at() { LOOMWRIGHT_HOLD_NOW="$1" bash "$SUT" tick-run "$RF"; }

echo "(a) authority"
fixture a
out="$(bash "$SUT" hold "$RF" --reason busy)"; rc=$?
check "a1 an owner hold without the owner's command is BLOCKED, exit 3" '[ "$rc" = 3 ] && [ "$out" = "automate-hold: BLOCKED — no owner command — need the owner" ]'
check "a2 … and writes nothing" '[ -z "$(hold_line)" ] && [ "$(prog | grep -c hold)" = 0 ]'
out="$(bash "$SUT" hold "$RF" --by rule --reason busy)"; rc=$?
check "a3 --by rule without a rule is refused (exit 1, hold: no rule)" '[ "$rc" = 1 ] && grep -q "hold: no rule" <<<"$out" && [ -z "$(hold_line)" ]'
bash "$SUT" hold "$RF" --reason busy "${OWN[@]}" >/dev/null
out="$(bash "$SUT" release "$RF")"; rc=$?
check "a4 a release without the owner's command is BLOCKED and the hold stays" '[ "$rc" = 3 ] && [ -n "$(hold_line)" ]'
# A value flag given last with no value is a usage error, never a loop (`shift 2` with one argument left shifts
# nothing). perl's alarm bounds the run, so the old hang fails the check (exit 142) instead of the suite.
for vf in --owner-command --reason; do
  perl -e 'alarm 10; exec @ARGV' bash "$SUT" release "$RF" "$vf" >/dev/null 2>&1; rc=$?
  check "a5 release … $vf with no value is a usage error (exit 2), not a hang" '[ "$rc" = 2 ]'
done
perl -e 'alarm 10; exec @ARGV' bash "$SUT" tick --root >/dev/null 2>&1; rc=$?
check "a6 tick --root with no value is a usage error (exit 2), not a hang" '[ "$rc" = 2 ]'

echo "(b) hold"
fixture b parallel
sleep 300 & LIVE=$!; KILL_PIDS="$KILL_PIDS $LIVE"
out="$(bash "$SUT" hold "$RF" --reason "machine busy" "${OWN[@]}")"; rc=$?
check "b1 an owner hold exits 0 and says held" '[ "$rc" = 0 ] && grep -q "^automate-hold: held — run $RUN — owner since 20" <<<"$out"'
check "b2 the Run Config hold line" 'grep -qE "^- hold: held \| by: owner \| since: [0-9TZ:-]+ \| reason: machine busy$" <<<"$(hold_line)"'
check "b3 ONE hold: entered Progress line" '[ "$(prog | grep -c "hold: entered — owner — machine busy")" = 1 ]'
check "b4 ONE run_hold_entered notification" '[ "$(calls notify | grep -c "^run_hold_entered")" = 1 ]'
out="$(bash "$SUT" hold "$RF" --reason again "${OWN[@]}")"
check "b5 a second hold is a no-op (already held, no new line, no new notification)" \
  'grep -q "already held" <<<"$out" && [ "$(prog | grep -c "hold: entered")" = 1 ] && [ "$(calls notify | grep -c .)" = 1 ]'
check "b6 nothing signalled: the running pid lives" 'kill -0 "$LIVE" 2>/dev/null'
check "b7 check reads hold: owner since …" 'grep -qE "^hold: owner since [0-9TZ:-]+$" <<<"$(bash "$SUT" check "$RF")"'
lane b L1 running; lane b L2 running
check "b8 check-runfile from a lane's run file reads its parent's hold" 'bash "$SUT" check-runfile "$ROOT/b/lanes/L1/.supervisor/automate/$RUN-L1.md" >/dev/null'
check "b9 check-checkout from a lane clone and from the primary" 'bash "$SUT" check-checkout "$ROOT/b/lanes/L2" >/dev/null && bash "$SUT" check-checkout "$P" >/dev/null'
fixture b2 parallel; lane b2 L1 running; lane b2 L2 running
bash "$SUT" hold "$RF" --lane L2 --reason "this lane" "${OWN[@]}" >/dev/null
check "b10 a lane hold holds that lane alone" '! bash "$SUT" check "$RF" >/dev/null && ! bash "$SUT" check "$RF" --lane L1 >/dev/null && bash "$SUT" check "$RF" --lane L2 >/dev/null && [ -f "$AD/$RUN.L2.hold" ] && [ -z "$(hold_line)" ]'
check "b11 hold-json: run null, only L2 held" '[ "$(bash "$SUT" hold-json "$RF" | jq -c "[.run, (.lanes | keys), .lanes.L2.by]")" = "[null,[\"L2\"],\"owner\"]" ]'
bash "$SUT" hold "$RF" --reason "the run" "${OWN[@]}" >/dev/null
check "b12 a run hold is inherited by every lane in hold-json" '[ "$(bash "$SUT" hold-json "$RF" | jq -c "[.run.scope, .lanes.L1.scope, .lanes.L2.reason]")" = "[\"run\",\"run\",\"this lane\"]" ]'

echo "(c) ci-slot from a held lane"
fixture c parallel; lane c L1 running
bash "$SUT" hold "$RF" --reason busy "${OWN[@]}" >/dev/null
printf '#!/usr/bin/env bash\necho load1=1.00; echo state=ok\n' > "$BIN/load-ok"; chmod +x "$BIN/load-ok"
err="$( cd "$ROOT/c/lanes/L1" && XDG_STATE_HOME="$ROOT/c/state" LOOMWRIGHT_MACHINE_STATE_DIR="$ROOT/c/machine" LOOMWRIGHT_MACHINE_LOAD_CMD="$BIN/load-ok" \
  LOOMWRIGHT_CI_SLOT_POLL=0.1 LOOMWRIGHT_CI_SLOT_PRINT_EVERY=1 bash "$SCRIPT_DIR/ci-slot.sh" acquire held-test --pid $$ --wait 1 2>&1 >/dev/null)"; rc=$?
check "c1 acquire from the held lane's clone is refused at --wait, reading held for load: hold: owner since …" \
  '[ "$rc" != 0 ] && grep -q "held for load: hold: owner since 20" <<<"$err"'
LOOMWRIGHT_HOLD_AUTO_RESUME="$BIN/notify" bash "$SUT" release "$RF" "${OWN[@]}" >/dev/null
out="$( cd "$ROOT/c/lanes/L1" && XDG_STATE_HOME="$ROOT/c/state" LOOMWRIGHT_MACHINE_STATE_DIR="$ROOT/c/machine" LOOMWRIGHT_MACHINE_LOAD_CMD="$BIN/load-ok" \
  bash "$SCRIPT_DIR/ci-slot.sh" acquire held-test --pid $$ --wait 2 2>/dev/null)"; rc=$?
check "c2 released ⇒ the slot is granted" '[ "$rc" = 0 ]'
( cd "$ROOT/c/lanes/L1" && XDG_STATE_HOME="$ROOT/c/state" LOOMWRIGHT_MACHINE_STATE_DIR="$ROOT/c/machine" bash "$SCRIPT_DIR/ci-slot.sh" release --pid $$ >/dev/null 2>&1 )

echo "(d) the rule, no flapping"
fixture d
printf '{"enter":{"load_per_cpu_at_least":3},"enter_for_s":600,"exit":{"load_per_cpu_at_least":1.5},"calm_s":900}\n' > "$ROOT/d/rule.json"
bash "$SUT" rule set "$ROOT/d/rule.json" >/dev/null
export LOOMWRIGHT_HOLD_AUTO_RESUME="$BIN/notify"   # the way back recorded, not run
T0=1000000
sample 13; tick_at $T0 >/dev/null; tick_at $((T0 + 599)) >/dev/null
check "d1 599 s above 3×CPUs does not hold" '[ -z "$(hold_line)" ]'
sample 2; tick_at $((T0 + 600)) >/dev/null
check "d2 … and a drop at 600 s restarts the streak" '[ -z "$(hold_line)" ]'
sample 13; tick_at $((T0 + 1000)) >/dev/null; out="$(tick_at $((T0 + 1600)))"
check "d3 600 s above 3×CPUs holds, by the rule" 'grep -q "held by the rule" <<<"$out" && grep -qE "^- hold: held \| by: rule \| " <<<"$(hold_line)"'
tick_at $((T0 + 1700)) >/dev/null
check "d4 exactly one enter notification and one Progress line" \
  '[ "$(calls notify | grep -c "^run_hold_entered")" = 1 ] && [ "$(prog | grep -c "hold: entered — rule")" = 1 ]'
sample 5; tick_at $((T0 + 1800)) >/dev/null; tick_at $((T0 + 2699)) >/dev/null
sample 7; tick_at $((T0 + 2700)) >/dev/null
check "d5 899 s of calm then a rise does not release" '[ -n "$(hold_line)" ] && [ "$(calls notify | grep -c "^run_hold_released")" = 0 ]'
sample 5; tick_at $((T0 + 2800)) >/dev/null; out="$(tick_at $((T0 + 3700)))"
check "d6 900 s of calm releases" 'grep -q "released by the rule" <<<"$out" && [ -z "$(hold_line)" ]'
tick_at $((T0 + 3800)) >/dev/null
check "d7 exactly one release notification, one release Progress line, one way back" \
  '[ "$(calls notify | grep -c "^run_hold_released")" = 1 ] && [ "$(prog | grep -c "hold: released — rule")" = 1 ] && [ "$(calls notify | grep -c "^fire")" = 1 ]'
check "d8 the way back is auto-resume fire on this run" 'grep -qxF "fire${TAB}$RF" <<<"$(calls notify)"'

echo "(e) an owner hold and the rule"
fixture e
bash "$SUT" rule set "$ROOT/d/rule.json" >/dev/null
bash "$SUT" hold "$RF" --reason mine "${OWN[@]}" >/dev/null
sample 1; tick_at $T0 >/dev/null; out="$(tick_at $((T0 + 5000)))"
check "e1 tick never releases an owner hold, however calm" 'grep -q "held by the owner" <<<"$out" && grep -q "by: owner" <<<"$(hold_line)"'
out="$(bash "$SUT" release "$RF" --after-calm "${OWN[@]}")"
check "e2 release --after-calm hands it to the rule (still held, by: rule, since kept)" \
  'grep -q "handed to the rule" <<<"$out" && grep -q "^- hold: held | by: rule | " <<<"$(hold_line)" && [ "$(prog | grep -c "hold: handed to the rule")" = 1 ]'
tick_at $((T0 + 6000)) >/dev/null; tick_at $((T0 + 6900)) >/dev/null
check "e3 … then the rule's calm period releases it" '[ -z "$(hold_line)" ]'

echo "(f) no rule / a malformed rule"
fixture f
out="$(bash "$SUT" tick --root "$P")"
check "f1 no rule ⇒ tick prints hold: no rule and holds nothing" '[ "$out" = "hold: no rule" ] && [ -z "$(hold_line)" ]'
printf '{"enter":{"load_per_cpu_at_least":3},"enter_for_s":60,"exit":{"load_per_cpu_at_least":2},"calm_s":60}\n' > "$ROOT/f/good.json"
bash "$SUT" rule set "$ROOT/f/good.json" >/dev/null; before="$(cat "$LOOMWRIGHT_HOLD_RULE_FILE")"
for bad in '{"enter":{},"enter_for_s":1,"exit":{"load_per_cpu_at_least":1},"calm_s":1}' \
           '{"enter":{"load_per_cpu_at_least":-1},"enter_for_s":1,"exit":{"load_per_cpu_at_least":1},"calm_s":1}' \
           '{"enter":{"free_disk_mb_below":100},"enter_for_s":1,"exit":{"load_per_cpu_at_least":1},"calm_s":1}' \
           '{"enter":{"load_per_cpu_at_least":3},"enter_for_s":1.5,"exit":{"load_per_cpu_at_least":1},"calm_s":1}' \
           '{"enter":{"load_per_cpu_at_least":3},"enter_for_s":1,"exit":{"load_per_cpu_at_least":1},"calm_s":1,"bogus":1}' \
           'not json'; do
  printf '%s\n' "$bad" > "$ROOT/f/bad.json"
  bash "$SUT" rule set "$ROOT/f/bad.json" >/dev/null 2>&1; rc=$?
  [ "$rc" = 2 ] && [ "$(cat "$LOOMWRIGHT_HOLD_RULE_FILE")" = "$before" ] || { no "f2 a malformed rule was not refused with exit 2 / the old rule changed: $bad (rc $rc)"; continue; }
done
check "f2 every malformed rule exits 2 and keeps the old rule" '[ "$(cat "$LOOMWRIGHT_HOLD_RULE_FILE")" = "$before" ]'
printf 'garbage' > "$LOOMWRIGHT_HOLD_RULE_FILE"
out="$(bash "$SUT" tick --root "$P")"
check "f3 an unreadable rule file reads as no rule" '[ "$out" = "hold: no rule" ] && [ -z "$(hold_line)" ]'

echo "(g) decide on a held run"
fixture g parallel; lane g L1 answer_pending
bash "$SUT" hold "$RF" --reason busy "${OWN[@]}" >/dev/null
for t in install answer wave_closed hold_released load_cleared; do
  case "$t" in install) x=(--installed 99.0.0) ;; wave_closed) x=(--pr https://github.com/o/r/pull/1) ;; load_cleared) x=(--lane L1) ;; *) x=() ;; esac
  out="$(bash "$AR" decide "$RF" --trigger "$t" "${x[@]}")"
  check "g-$t decide prints hold — run held by owner since …" 'grep -qE "^hold — run held by owner since [0-9TZ:-]+$" <<<"$out" && [ "$(grep -c . <<<"$out")" = 1 ]'
done

echo "(h) release brings held work back"
fixture h parallel
lane h L1 answer_pending; lane h L2 held_for_load; lane h L3 running
unset LOOMWRIGHT_HOLD_AUTO_RESUME
bash "$SUT" hold "$RF" --reason busy "${OWN[@]}" >/dev/null
( STUB_LANES_SLEEP=2 STUB_LAUNCH_SLEEP=8 bash "$SUT" release "$RF" "${OWN[@]}" > "$ROOT/h/a.out" 2>&1 ) & pa=$!
wait_for_cmd 10 test -s "$STUB_REC/lanes.calls"
( bash "$SUT" release "$RF" "${OWN[@]}" > "$ROOT/h/b.out" 2>&1 ) & pb=$!
wait "$pa" "$pb"
wait_for_cmd 5 test -s "$STUB_REC/launcher.calls"
p="$(awk -F'\t' '$1=="pid"{print $2}' "$AD/$RUN.auto-resume.claim" 2>/dev/null)"; [ -n "$p" ] && KILL_PIDS="$KILL_PIDS $p"
check "h1 L1's held answer delivered (--deliver-pending) and L2 continued, L3 untouched" \
  '[ "$(calls lanes | grep -c "lane-answer $ROOT/h/lanes/L1 --deliver-pending")" = 1 ] && [ "$(calls lanes | grep -c "lane-launch $ROOT/h/lanes/L2 .*--continue")" = 1 ] && [ "$(ncalls lanes)" = 2 ]'
check "h2 the coordinator resumed once through the launcher seam" '[ "$(ncalls launcher)" = 1 ] && grep -q "|/loomwright:automate --resume $RUN|hold_released" <<<"$(calls launcher)"'
check "h3 one auto-resume: hold_released line per action (3)" '[ "$(prog | grep -c "auto-resume: hold_released — ")" = 3 ]'
check "h4 the second concurrent release read held — claimed by pid … and acted on nothing" \
  'grep -q "held — claimed by pid" < <(cat "$ROOT/h/a.out" "$ROOT/h/b.out") && [ "$(ncalls launcher)" = 1 ]'
fixture h2 parallel; lane h2 L1 held_for_load
bash "$SUT" hold "$RF" --reason busy "${OWN[@]}" >/dev/null
STUB_RUNLOCK="run_lock_held pid 4242" bash "$SUT" release "$RF" "${OWN[@]}" >/dev/null 2>&1
check "h5 a live driver (probe not clear) ⇒ no coordinator start; the lane still continued" \
  '[ "$(ncalls launcher)" = 0 ] && [ "$(ncalls lanes)" = 1 ] && [ -z "$(hold_line)" ]'
fixture h3 parallel; lane h3 L1 held_for_load; lane h3 L2 held_for_load
bash "$SUT" hold "$RF" --lane L2 --reason "only L2" "${OWN[@]}" >/dev/null
bash "$SUT" release "$RF" --lane L2 "${OWN[@]}" >/dev/null 2>&1
check "h6 a lane release continues that lane only, never the coordinator" \
  '[ "$(ncalls lanes)" = 1 ] && grep -q "lane-launch $ROOT/h3/lanes/L2 .*--continue" <<<"$(calls lanes)" && [ "$(ncalls launcher)" = 0 ]'

echo "(i) status --json against its schema"
fixture i parallel; lane i L1 held_for_load
bash "$SUT" rule set "$ROOT/d/rule.json" >/dev/null
sample 13; bash "$SUT" hold "$RF" --reason busy "${OWN[@]}" >/dev/null
doc="$(bash "$SUT" status "$RF" --json)"
DOC="$SCRIPT_DIR/../docs/result-schemas/automate-hold-json.md"
check "i1 status --json is one JSON object with schema_version 1" '[ "$(jq -r .schema_version <<<"$doc")" = 1 ]'
undoc=""
for k in $(jq -r 'keys[]' <<<"$doc") $(jq -r '.hold | keys[] | "hold.\(.)"' <<<"$doc") $(jq -r '.lanes[0] | keys[] | "lanes[].\(.)"' <<<"$doc") \
         $(jq -r '.streak | keys[] | "streak.\(.)"' <<<"$doc"); do
  grep -qF "| \`$k\` |" "$DOC" 2>/dev/null || undoc="$undoc $k"
done
check "i2 every status key is documented in automate-hold-json.md (missing:${undoc:- none})" '[ -z "$undoc" ]'
check "i3 types: hold object, lanes array, rule object, streak object, warnings array" \
  'jq -e "(.hold | type) == \"object\" and (.lanes | type) == \"array\" and (.rule | type) == \"object\" and (.streak | type) == \"object\" and (.warnings | type) == \"array\" and (.run_id | type) == \"string\"" >/dev/null <<<"$doc"'
check "i4 capabilities.json lists AUTOMATE_HOLD_JSON and MACHINE_HEALTH_JSON" \
  '[ "$(jq -r "[.result_schemas[] | select(.name == \"AUTOMATE_HOLD_JSON\" or .name == \"MACHINE_HEALTH_JSON\") | .schema_version] | join(\",\")" "$SCRIPT_DIR/../capabilities.json")" = "1,1" ]'
out="$(bash "$SUT" status "$ROOT/nope.md" --json)"
check "i5 status of no run file is fail-SAFE JSON (exit 0)" '[ "$(jq -r .error <<<"$out")" = "not a run file" ]'

echo "(j) the sampler evaluates the rule"
check "j1 lane-sampler.sh runs automate-hold.sh tick-run on each sample" 'grep -q "tick-run" "$SCRIPT_DIR/lane-sampler.sh"'
check "j2 automate-hold.sh never signals a process (code lines; kill -0 liveness probes aside)" '[ -z "$(grep -v "^[[:space:]]*#" "$SUT" | grep -E "kill -(STOP|TERM|KILL|CONT|9)|pkill|killall")" ]'

echo "RESULT: $pass passed, $fail failed"
[ "$fail" -eq 0 ]
