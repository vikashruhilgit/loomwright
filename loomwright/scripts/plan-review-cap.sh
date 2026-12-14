#!/usr/bin/env bash
# plan-review-cap.sh — the ONE rule for whether Launch Pad may spawn another
# Plan Review (skills/supervisor-readiness/launch-pad/plan-review.md, Phase 5.5,
# and every "consumes an attempt" re-review in refine-save.md, Phase 6).
#
# The cap: 3 reviews per session (MAX_ATTEMPTS), never reset. A plan is saved
# only after a review passes, so the cap is also how a session ends.
#
# The one exception, the CONFIRMING REVIEW: when the review that used the last
# attempt returned NEEDS_HUMAN only because it needs an OWNER decision — a
# Criterion 17c house-rule conflict (LP-RULE-OVR) or a Criterion 14 unstamped
# command (LP-EXEC-ACC) — and the owner has answered that question, the
# session gets ONE more review to confirm the edited brief. Without it the
# owner's answer could never be reviewed, so the session had to end unsaved
# after the owner had already decided (live run automate-2026-12-09-005520,
# lane L18: PASS, PASS, NEEDS_HUMAN on 17c, owner `record-override`, then
# LP-FAIL "Refine offline" and no PR). The owner answer is not an author
# refine: the plan author cannot write a `Rule override:` line or an
# Executable Acceptance stamp itself, so nothing the author does can earn it.
#
# Hard ceiling: MAX_ATTEMPTS + 1 = 4 reviews per session, whatever the inputs.
# The confirming review is at most one (it can only follow the third), and it
# is never granted when a BLOCKING or HIGH issue is open (those are FAILs the
# author must fix inside the cap) or after a FAIL or a PASS.
#
# USAGE
#   plan-review-cap.sh next --spent <n> [--last PASS|FAIL|NEEDS_HUMAN]
#                           [--owner-resolved LP-RULE-OVR|LP-EXEC-ACC]...
#                           [--max-severity BLOCKING|HIGH|MEDIUM|LOW|NONE]
#       --spent           reviews already spawned this session (0 before the first).
#       --last            the decision of the latest review (needed once --spent >= 1
#                         for the exception; omitted, no exception applies).
#       --owner-resolved  the gate whose OWNER answer resolved that NEEDS_HUMAN:
#                         LP-RULE-OVR answered `record-override` or `honor-rule`, or
#                         LP-EXEC-ACC answered `approve-and-stamp` or
#                         `strip-cmd-bullets` (interactive only: the non-interactive
#                         auto-strip is not an owner answer). Every 17c / Criterion 14
#                         issue of that review must be answered. Only with
#                         --last NEEDS_HUMAN. REPEATABLE: one review can fire both
#                         (refine-save.md action 2a, then 2b) before its one
#                         re-review, so pass one flag per gate the owner answered;
#                         a gate given twice counts once. Both still earn ONE
#                         confirming review, never one each.
#       --max-severity    the highest severity among that review's issues (NONE when
#                         it had none). Absent ⇒ unknown, which never earns the
#                         confirming review.
#     Prints ONE line:
#       review <n>/3                         attempt <n> is a normal one: spawn it.
#       confirm <n>/3 owner_resolved=<gates> the confirming review (<gates>: the answered
#                                            gates, sorted, comma-joined): spawn it; a FAIL or
#                                            NEEDS_HUMAN from it ends the session
#                                            (action 4), a PASS enables save.
#       exhausted <spent>/3                  spawn nothing: the cap is used up.
#
# EXIT CODES
#   0  a line was printed.
#   2  refused, nothing on stdout, reason on stderr: usage error, a --spent that
#      is not a whole number, an unknown decision / gate / severity, or
#      --owner-resolved without --last NEEDS_HUMAN. The caller fixes the call;
#      a refusal is never read as `review`.
#
# Bash 3.2 / BSD-safe; `set -u` only; no external tools.

set -u

MAX_ATTEMPTS=3
CONFIRMING_REVIEWS=1
CEILING=$((MAX_ATTEMPTS + CONFIRMING_REVIEWS))

refuse() { printf 'plan-review-cap: %s\n' "$1" >&2; exit 2; }

[ "$#" -ge 1 ] || refuse "usage: plan-review-cap.sh next --spent <n> [--last D] [--owner-resolved G] [--max-severity S]"
verb="$1"; shift
case "$verb" in
  next) ;;
  *) refuse "unknown verb '$verb' (only: next)" ;;
esac

spent="" last="" maxsev="" has_rule=0 has_exec=0
while [ "$#" -gt 0 ]; do
  case "$1" in
    --spent|--last|--owner-resolved|--max-severity)
      [ "$#" -ge 2 ] || refuse "$1 needs a value"
      case "$1" in
        --spent) spent="$2" ;;
        --last) last="$2" ;;
        --owner-resolved)
          case "$2" in
            LP-RULE-OVR) has_rule=1 ;;
            LP-EXEC-ACC) has_exec=1 ;;
            *) refuse "--owner-resolved must be LP-RULE-OVR or LP-EXEC-ACC, got '$2'" ;;
          esac ;;
        --max-severity) maxsev="$2" ;;
      esac
      shift 2 ;;
    *) refuse "unknown argument '$1'" ;;
  esac
done

case "$spent" in
  ''|*[!0-9]*) refuse "--spent must be a whole number, got '${spent}'" ;;
esac
spent=$((10#$spent))
case "$last" in
  ''|PASS|FAIL|NEEDS_HUMAN) ;;
  *) refuse "--last must be PASS, FAIL or NEEDS_HUMAN, got '$last'" ;;
esac
# owner = the answered gates, sorted and comma-joined (each once), empty when none
owner=""
[ "$has_exec" -eq 1 ] && owner="LP-EXEC-ACC"
[ "$has_rule" -eq 1 ] && owner="${owner:+$owner,}LP-RULE-OVR"
case "$maxsev" in
  ''|BLOCKING|HIGH|MEDIUM|LOW|NONE) ;;
  *) refuse "--max-severity must be BLOCKING, HIGH, MEDIUM, LOW or NONE, got '$maxsev'" ;;
esac
if [ -n "$owner" ] && [ "$last" != "NEEDS_HUMAN" ]; then
  refuse "--owner-resolved applies only to --last NEEDS_HUMAN (got '${last:-none}')"
fi

if [ "$spent" -lt "$MAX_ATTEMPTS" ]; then
  printf 'review %d/%d\n' "$((spent + 1))" "$MAX_ATTEMPTS"
  exit 0
fi

# spent >= MAX_ATTEMPTS: only the confirming review (spent < CEILING, so only
# right after the last regular attempt), only for an owner-resolved
# NEEDS_HUMAN with nothing BLOCKING/HIGH open.
if [ "$spent" -lt "$CEILING" ] && [ "$last" = "NEEDS_HUMAN" ] && [ -n "$owner" ]; then
  case "$maxsev" in
    MEDIUM|LOW|NONE)
      printf 'confirm %d/%d owner_resolved=%s\n' "$((spent + 1))" "$MAX_ATTEMPTS" "$owner"
      exit 0 ;;
  esac
fi

printf 'exhausted %d/%d\n' "$spent" "$MAX_ATTEMPTS"
exit 0
