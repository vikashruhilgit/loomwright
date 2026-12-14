#!/usr/bin/env bash
. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/hermetic-test-env.sh"
# test-plan-review-cap.sh — self-tests for plan-review-cap.sh, the Plan Review cap rule.
# Exit 0 = all pass, 1 = any failure. UNCOUNTED by the doc-currency gate (test-*.sh).
#
# Covers:
#   L.  LIVE REPLAY: lane L18 of run automate-2026-12-09-005520
#       (fixtures/plan-review-cap/l18-review-sequence.tsv). PASS, PASS, then NEEDS_HUMAN on
#       17c at attempt 3; the owner answered LP-RULE-OVR record-override. The session must
#       get ONE confirming review (it used to end in LP-FAIL with no PR), and nothing after it.
#   B.  both owner gates (LP-EXEC-ACC and LP-RULE-OVR) answered on one review: still exactly one
#       confirming review, and still a hard ceiling of 4.
#   N.  normal attempts 1..3 whatever the last decision.
#   E.  the confirming review is NOT granted: after a FAIL or a PASS at the cap; with no owner
#       answer; with a HIGH / BLOCKING / unknown severity; when an owner answer already used it.
#   H.  hard ceiling: no input spawns a 5th review, and a 4th only on the confirming path.
#   C.  refusals: exit 2, empty stdout, a reason.
#   P.  prose wiring: plan-review.md and refine-save.md decide through `plan-review-cap.sh next`, and
#       the Retry loop pseudocode spawns nothing when it prints `exhausted`.
#   K.  MUTATION CONTROLS against COPIES: dropping the severity guard, the ceiling guard, or
#       raising MAX_ATTEMPTS each turn a case red.

set -uo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SCRIPT="$HERE/plan-review-cap.sh"
FIX="$HERE/fixtures/plan-review-cap/l18-review-sequence.tsv"
LP_DIR="$HERE/../skills/supervisor-readiness/launch-pad"
TMP="$(mktemp -d "${TMPDIR:-/tmp}/test-prc.XXXXXX")"
trap 'rm -rf "$TMP"' EXIT

pass=0; fail=0
ok() { echo "  ok: $1"; pass=$((pass+1)); }
no() { echo "  FAIL: $1"; fail=$((fail+1)); }


# expect <script> <desc> <want-stdout> <args...> — exit 0 and exact stdout. The one argument
# `replay_l18_marker` compares the L18 replay trace instead.
expect() {
  local s="$1" desc="$2" want="$3"; shift 3
  local got rc
  if [ "${1:-}" = "replay_l18_marker" ]; then
    got="$(replay_l18 "$s")"
    if [ "$got" = "$want" ]; then ok "$desc"; else no "$desc — got [$got] want [$want]"; fi
    return
  fi
  got="$(bash "$s" "$@" 2>/dev/null)"; rc=$?
  if [ "$rc" -eq 0 ] && [ "$got" = "$want" ]; then ok "$desc"; else no "$desc — rc=$rc got [$got] want [$want]"; fi
}

# refused <script> <desc> <args...> — exit 2, empty stdout, a reason on stderr.
refused() {
  local s="$1" desc="$2"; shift 2
  local out err rc
  out="$(bash "$s" "$@" 2>"$TMP/err")"; rc=$?
  err="$(cat "$TMP/err")"
  if [ "$rc" -eq 2 ] && [ -z "$out" ] && [ -n "$err" ]; then ok "$desc"; else no "$desc — rc=$rc out [$out] err [$err]"; fi
}

# replay_l18 <script> — drive the real L18 sequence the way Launch Pad does: before each spawn
# ask `next`; after each review feed its decision (and the owner's answer) back in.
replay_l18() {
  local s="$1" spent=0 last="" owner="" sev="" line got trace=""
  local attempt decision max_sev answer rest
  got="$(bash "$s" next --spent 0 2>&1)"; trace="$got"
  while IFS="$(printf '\t')" read -r attempt decision max_sev answer rest; do
    case "$attempt" in ''|\#*) continue ;; esac
    spent="$attempt"; last="$decision"; sev="$max_sev"; owner=""
    case "$answer" in
      LP-RULE-OVR=record-override|LP-RULE-OVR=honor-rule) owner="LP-RULE-OVR" ;;
      LP-EXEC-ACC=approve-and-stamp|LP-EXEC-ACC=strip-cmd-bullets) owner="LP-EXEC-ACC" ;;
    esac
    if [ -n "$owner" ]; then
      line="$(bash "$s" next --spent "$spent" --last "$last" --owner-resolved "$owner" --max-severity "$sev" 2>&1)"
    else
      line="$(bash "$s" next --spent "$spent" --last "$last" --max-severity "$sev" 2>&1)"
    fi
    trace="$trace|$line"
  done < "$FIX"
  printf '%s' "$trace"
}

run_table() {
  local s="$1"
  # L — the live case
  expect "$s" "L1 L18 replay: reviews 1-3, then ONE confirming review after the owner's record-override" \
    "review 1/3|review 2/3|review 3/3|confirm 4/3 owner_resolved=LP-RULE-OVR" replay_l18_marker
  # the confirming review's own outcomes end the session, whatever they are
  expect "$s" "L2 after the confirming review PASSes, no further review (Refine/Edit not offered)" \
    "exhausted 4/3" next --spent 4 --last PASS --max-severity MEDIUM
  expect "$s" "L3 a second 17c NEEDS_HUMAN on the confirming review does not loop" \
    "exhausted 4/3" next --spent 4 --last NEEDS_HUMAN --owner-resolved LP-RULE-OVR --max-severity MEDIUM
  expect "$s" "L4 a FAIL on the confirming review ends the session (LP-FAIL)" \
    "exhausted 4/3" next --spent 4 --last FAIL --max-severity HIGH
  expect "$s" "L5 honor-rule earns the confirming review too" \
    "confirm 4/3 owner_resolved=LP-RULE-OVR" next --spent 3 --last NEEDS_HUMAN --owner-resolved LP-RULE-OVR --max-severity MEDIUM
  expect "$s" "L6 an owner LP-EXEC-ACC answer earns it" \
    "confirm 4/3 owner_resolved=LP-EXEC-ACC" next --spent 3 --last NEEDS_HUMAN --owner-resolved LP-EXEC-ACC --max-severity LOW
  # B — both owner gates fired on one review (refine-save.md action 2a, then 2b, one re-review)
  expect "$s" "B1 both answered: still exactly ONE confirming review, both gates named" \
    "confirm 4/3 owner_resolved=LP-EXEC-ACC,LP-RULE-OVR" next --spent 3 --last NEEDS_HUMAN --owner-resolved LP-RULE-OVR --owner-resolved LP-EXEC-ACC --max-severity MEDIUM
  expect "$s" "B2 flag order does not matter" \
    "confirm 4/3 owner_resolved=LP-EXEC-ACC,LP-RULE-OVR" next --spent 3 --last NEEDS_HUMAN --owner-resolved LP-EXEC-ACC --owner-resolved LP-RULE-OVR --max-severity LOW
  expect "$s" "B3 both answered again after the confirming review: no second one (hard 4 ceiling)" \
    "exhausted 4/3" next --spent 4 --last NEEDS_HUMAN --owner-resolved LP-RULE-OVR --owner-resolved LP-EXEC-ACC --max-severity MEDIUM
  expect "$s" "B4 both answered, a 5th review is never granted" \
    "exhausted 5/3" next --spent 5 --last NEEDS_HUMAN --owner-resolved LP-RULE-OVR --owner-resolved LP-EXEC-ACC --max-severity NONE
  expect "$s" "B5 both answered but a HIGH issue open" \
    "exhausted 3/3" next --spent 3 --last NEEDS_HUMAN --owner-resolved LP-RULE-OVR --owner-resolved LP-EXEC-ACC --max-severity HIGH
  expect "$s" "B6 a gate given twice counts once" \
    "confirm 4/3 owner_resolved=LP-RULE-OVR" next --spent 3 --last NEEDS_HUMAN --owner-resolved LP-RULE-OVR --owner-resolved LP-RULE-OVR --max-severity MEDIUM

  # N — normal attempts
  expect "$s" "N1 before the first review" "review 1/3" next --spent 0
  expect "$s" "N2 after a FAIL on 1" "review 2/3" next --spent 1 --last FAIL --max-severity HIGH
  expect "$s" "N3 after an at-floor PASS on 2" "review 3/3" next --spent 2 --last PASS --max-severity MEDIUM
  expect "$s" "N4 after an owner-resolved NEEDS_HUMAN below the cap: a normal attempt" \
    "review 3/3" next --spent 2 --last NEEDS_HUMAN --owner-resolved LP-RULE-OVR --max-severity MEDIUM
  expect "$s" "N5 leading zeros read as decimal" "review 3/3" next --spent 02

  # E — exception not granted
  expect "$s" "E1 FAIL at the cap" "exhausted 3/3" next --spent 3 --last FAIL --max-severity HIGH
  expect "$s" "E2 PASS at the cap (Refine/Edit not offered)" "exhausted 3/3" next --spent 3 --last PASS --max-severity MEDIUM
  expect "$s" "E3 NEEDS_HUMAN at the cap, no owner answer (generic LP-NEEDHUMAN / non-interactive)" \
    "exhausted 3/3" next --spent 3 --last NEEDS_HUMAN --max-severity MEDIUM
  expect "$s" "E4 owner-resolved but a HIGH issue is open" \
    "exhausted 3/3" next --spent 3 --last NEEDS_HUMAN --owner-resolved LP-RULE-OVR --max-severity HIGH
  expect "$s" "E5 owner-resolved but a BLOCKING issue is open" \
    "exhausted 3/3" next --spent 3 --last NEEDS_HUMAN --owner-resolved LP-EXEC-ACC --max-severity BLOCKING
  expect "$s" "E6 owner-resolved, severity unknown (absent) fails closed" \
    "exhausted 3/3" next --spent 3 --last NEEDS_HUMAN --owner-resolved LP-RULE-OVR
  expect "$s" "E7 no --last at the cap" "exhausted 3/3" next --spent 3

  # H — hard ceiling
  expect "$s" "H1 a 5th review is never granted" \
    "exhausted 5/3" next --spent 5 --last NEEDS_HUMAN --owner-resolved LP-RULE-OVR --max-severity NONE
  expect "$s" "H2 a large spent count" "exhausted 99/3" next --spent 99 --last PASS

  # C — refusals
  refused "$s" "C1 no verb"
  refused "$s" "C2 unknown verb" grant --spent 3
  refused "$s" "C3 no --spent" next
  refused "$s" "C4 non-numeric --spent" next --spent three
  refused "$s" "C5 negative --spent" next --spent -1
  refused "$s" "C6 unknown decision" next --spent 3 --last MAYBE
  refused "$s" "C7 unknown gate" next --spent 3 --last NEEDS_HUMAN --owner-resolved LP-NEEDHUMAN --max-severity MEDIUM
  refused "$s" "C8 owner gate on a FAIL" next --spent 3 --last FAIL --owner-resolved LP-RULE-OVR --max-severity MEDIUM
  refused "$s" "C9 unknown severity" next --spent 3 --last NEEDS_HUMAN --owner-resolved LP-RULE-OVR --max-severity CRITICAL
  refused "$s" "C10 flag missing its value" next --spent
  refused "$s" "C11 unknown argument" next --spent 1 --cap 5
  refused "$s" "C12 a bad second --owner-resolved" next --spent 3 --last NEEDS_HUMAN --owner-resolved LP-RULE-OVR --owner-resolved LP-SCOPE --max-severity MEDIUM
}


echo "plan-review-cap.sh:"
[ -s "$FIX" ] && ok "fixture present" || no "fixture missing: $FIX"
run_table "$SCRIPT"

# P — prose wiring: the cap is decided by the helper, never recounted in prose.
for f in plan-review.md refine-save.md; do
  if grep -q 'plan-review-cap.sh" next' "$LP_DIR/$f" 2>/dev/null || grep -q 'plan-review-cap.sh next' "$LP_DIR/$f" 2>/dev/null; then
    ok "P $f decides through plan-review-cap.sh next"
  else
    no "P $f does not call plan-review-cap.sh next"
  fi
done
if grep -q 'owner-resolved LP-EXEC-ACC --owner-resolved LP-RULE-OVR' "$LP_DIR/refine-save.md" 2>/dev/null; then
  ok "P refine-save.md wires the both-fire (2a then 2b) call"
else
  no "P refine-save.md does not wire the both-fire (2a then 2b) call"
fi
if grep -q 'confirming review' "$LP_DIR/refine-save.md" 2>/dev/null; then
  ok "P refine-save.md action 2b names the confirming review"
else
  no "P refine-save.md action 2b does not name the confirming review"
fi

# the Retry loop pseudocode gates the spawn on the cap line, never computes it and spawns anyway
loopblk="$(awk '/^loop:$/{on=1} on{print} on && /spawn_plan_reviewer\(/{exit}' "$LP_DIR/plan-review.md" 2>/dev/null)"
if printf '%s\n' "$loopblk" | grep -q 'if cap starts with "exhausted":' \
   && printf '%s\n' "$loopblk" | grep -q 'spawn nothing'; then
  ok "P plan-review.md Retry loop skips the spawn when the cap prints exhausted"
else
  no "P plan-review.md Retry loop does not gate spawn_plan_reviewer on the cap"
fi

# K — mutation controls against copies
mutant() {
  local name="$1" expr="$2" m="$TMP/mut-$1.sh"
  sed -e "$expr" "$SCRIPT" > "$m"
  if [ ! -s "$m" ] || cmp -s "$m" "$SCRIPT" || ! bash -n "$m" 2>/dev/null; then
    no "K $name — mutant did not apply"; return 1
  fi
  printf '%s' "$m"
}
for spec in \
  'no-severity-guard|s/    MEDIUM|LOW|NONE)$/    *)/' \
  'no-ceiling-guard|s/\[ "\$spent" -lt "\$CEILING" \]/[ "$spent" -le "$CEILING" ]/' \
  'raise-cap|s/^MAX_ATTEMPTS=3$/MAX_ATTEMPTS=4/' \
  'no-grant|s/^CONFIRMING_REVIEWS=1$/CONFIRMING_REVIEWS=0/'; do
  name="${spec%%|*}"; expr="${spec#*|}"
  m="$(mutant "$name" "$expr")" || continue
  saved_pass=$pass; saved_fail=$fail
  mout="$(run_table "$m")"
  pass=$saved_pass; fail=$saved_fail
  reds="$(printf '%s\n' "$mout" | grep -c '  FAIL: ' || true)"
  if [ "${reds:-0}" -ge 1 ]; then ok "K $name — mutant turns $reds case(s) red"; else no "K $name — mutant SURVIVED the table"; fi
done

echo "RESULT: $pass passed, $fail failed"
[ "$fail" -eq 0 ]
