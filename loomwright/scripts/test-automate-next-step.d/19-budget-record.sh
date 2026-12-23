# test-automate-next-step.d/19-budget-record.sh — part of test-automate-next-step.sh (TNS_PARTS / TNS_GROUPS / its
# `pg_want 19-budget-record` line): usage budget B — automate-budget.sh `record` (one line per finished top-level
# unit, through the shim) and `check` (the start check of a standalone Launch Pad or /review-pr). Sourced by the
# runner (its setup, helpers and counters); run directly — e.g. by run-pin-mutations.sh — it re-enters the runner
# for this part alone.
if [ "${BASH_SOURCE[0]}" = "$0" ]; then
  exec "${BASH:-bash}" "$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)/test-automate-next-step.sh" --part 19-budget-record
fi
#
# The runner's shared setup turns the budget OFF for every part (part 17's header); this part turns it back on only
# for its own calls, through its seams file (an empty value unsets a setting). THE STUB: every setting NAME (the
# budget command's env_cmd, the switch's env_switch, the watchdog's env_watchdog) comes from the core reader's
# `usage-budget.sh seams`, so this file spells none of them. The budget command is a bash stub (P19_CMD, named by
# env_cmd in the case's seams file — no `node` stub, no stub checkout) that answers from P19_STATE (`fit`, `record`
# — one exit code per line, consumed one a call, the last one kept; `hang` sleeps past the watchdog) and logs every
# argv as `budget <argv>` to argv.log. p19_case / p19_ab / p19_argv are the harness the driver's automate-item legs reuse.
# LEGS (each names its acceptance criterion; PIN turns red under the brief's Pin mutations rows):
#   R1  (AC1, AC9, PIN recorded) exit 0 ⇒ outcome=recorded, the argv in order (--repo from origin, a repeated
#       session sent once, --ok last), the recorded line ending ` — <tag>`, no skipped line
#   R2  (AC1, AC5, PIN worker) usage, exit 2 and no call: --kind worker / another kind, --ok missing or not
#       true|false, an agent-* or malformed --session, a non-numeric --files, a malformed --started
#   R3  (AC7, AC8, PIN configured=no) configured=no or the kill switch ⇒ outcome=off, no call, no line
#   R4  (AC7) no runnable command / the watchdog ⇒ the skipped line, once per run (--run-file already holding one ⇒ none)
#   R5  (AC7, PIN failed) exit 2 ⇒ the ERROR line, also on stderr; exit 7 ⇒ `budget record failed (7): …`; exit 0
#   C1  (AC10) LOOMWRIGHT_RUN_ID set ⇒ decision=start and no call; configured=no or the switch ⇒ start, no line
#   C2  (AC11) a requirement with four Touches ⇒ fit --estimate auto --kind launch-pad --size M; none ⇒ --estimate 0
#   C3  (AC12) exit 10 attended ⇒ decision=ask with reason / resume_at / binding / hint; --cant-ask or
#       LOOMWRIGHT_UNATTENDED ⇒ decision=defer
#   C4  (AC14) drain-round: the PR's changedFiles ⇒ the size bucket, the /review-pr hint; unreadable ⇒ --estimate 0
#   C5  (AC13) exit 20 ⇒ start with the pinned unknown line; exit 2 ⇒ the ERROR line (stdout and stderr), then it
# THE DRIVER'S automate-item LEGS (automate-next-step.sh ns_budget_record) run golden cases through the
# NEXT_STEP_FROM / NEXT_STEP_UNTIL seams with the budget on; the pass gains phase-tagged session lines after its
# `picked` line (a repeated id, an `agent-*` id, another item's id) and one before it:
#   D1  (AC2, AC7) SYNC after a merge ⇒ ONE record: --run, the pass's distinct top-level sessions in order, --files
#       from changedFiles, --phases 3, --ok true; the line tagged with the pass; the rest of the run file is the
#       golden's; configured=no ⇒ no record argv, no line, the run file exactly the golden's
#   D2  (AC2) an escalated park ⇒ --ok false, after the park line; the park instruction and exit identical to a
#       budget-off run
#   D3  (AC2, AC7) a ready_for_release park ⇒ --ok true; the record's exit 7 ⇒ `budget record failed (7)`, the park
#       still printed, exit 0
#   D4  (AC6, PIN pass-key dedup) an awaiting_merge park, the sidecar gone, then SYNC ⇒ ONE record (count 1)
#   D5  (AC2) RECONCILE finding the PR merged ⇒ --ok true, --files omitted (changedFiles unreadable)
#   D6  (AC2) the --merge-parked close-out (merge-closeout) ⇒ --ok true
#   D7  (AC2, AC6) no key for the pass (no ISO `picked` line, or the last one names another item) ⇒ no record
#   every D leg: no `--kind launch-pad` / `--kind drain-round` record inside the pass
# RUNNING STEPS IN THE COORDINATOR'S SESSION (automate-budget.sh RUNNING STEP — the run lock is the marker):
#   I1  (AC10, AC18) the pass's `automate:<run>` lock held (--inline-phases: /autonomous's Launch Pad and the owned
#       drain run in the coordinator's session, no LOOMWRIGHT_RUN_ID) ⇒ check starts with no fit, the launch-pad /
#       drain-round records and launch-pad-phase.sh 7 make no call and no gh read; automate-item still records;
#       a lock held by another owner (a standalone /autonomous) or a stale /automate lock ⇒ checked as before
#   I2  (AC10, AC18) the real driver (NS_REAL_LOCK) prints the fix-now re-drain spawn with the lock held ⇒ the same
#   I5  (AC3, AC4, AC11, AC14) the lock exempts the coordinator's OWN session only (the caller's host session id equal
#       to the lock's session_id): another session's caller, no session id, or a lock with no session_id ⇒ checked
#       (fit called) and recorded
#   I3  (AC1, AC2, AC19) an --inline-phases pass (no ` phase=` session line, no Launch Pad line of its own) ⇒
#       --session from its plain `session_id <sid> (<item>)` line only, --phases 3; an inline --continue pass ⇒ 2
#   I4  (AC7) configured=no or the kill switch ⇒ the driver's record makes no gh changedFiles read; on ⇒ one
echo "-- UB2. usage budget B: automate-budget.sh record and check"

P19_SEAMS="$(bash "$HERE/usage-budget.sh" seams)"
p19_seam() { printf '%s\n' "$P19_SEAMS" | sed -n "s/^$1=//p"; }
P19_CMD_VAR="$(p19_seam env_cmd)"; P19_SW_VAR="$(p19_seam env_switch)"; P19_WD_VAR="$(p19_seam env_watchdog)"
if [ -z "$P19_CMD_VAR" ] || [ -z "$P19_SW_VAR" ] || [ -z "$P19_WD_VAR" ]; then
  no "UB2: usage-budget.sh seams is incomplete (env_cmd / env_switch / env_watchdog) — cannot stub the budget command"
  P19_CMD_VAR=P19_NO_SEAM; P19_SW_VAR=P19_NO_SEAM; P19_WD_VAR=P19_NO_SEAM
fi
unset "$P19_CMD_VAR"   # a developer's own budget command never runs here; each case names the stub below
# the host's session-id setting automate-budget.sh reads for the RUNNING STEP rule (named once here; unset by
# default in every case, set only by the running-step legs)
P19_SID_VAR=CLAUDE_CODE_SESSION_ID
P19_POLICY="$HERE/automate-budget.sh"
P19_REQ=.supervisor/requirements/p19/a.md
P19_PR=https://github.com/acme/widgets/pull/7
P19_STUB='#!/usr/bin/env bash
S="${P19_STATE:?}"
printf "budget %s\n" "$*" >> "$S/argv.log"
pop() { local f="$S/$1" v; [ -s "$f" ] || { echo "$2"; return; }; v="$(head -n 1 "$f")"
  if [ "$(grep -c . "$f")" -gt 1 ]; then tail -n +2 "$f" > "$f.t"; mv "$f.t" "$f"; fi; echo "$v"; }
case "$1" in
  record) rc="$(pop record 0)"
    case "$rc" in 0) echo "{\"v\":1,\"ok\":true}" ;; 2) echo "budget: bad --kind" >&2 ;; 7) echo "TypeError: boom" >&2 ;;
      hang) sleep 30; rc=0 ;;   # fixed-sleep-ok: the stub command hanging IS the fixture (the reader watchdog kills it), not a wait
    esac
    exit "$rc" ;;
  fit) rc="$(pop fit 0)"
    case "$rc" in
      0) echo "{\"v\":1,\"verdict\":\"fits\",\"fitCount\":1,\"remainingTodayPct\":3.1,\"reason\":\"fits\"}" ;;
      10) echo "{\"v\":1,\"verdict\":\"does-not-fit\",\"fitCount\":0,\"binding\":\"daily_cap\",\"resumeAt\":\"2026-12-03T06:00:00.000Z\",\"remainingTodayPct\":0.2,\"reason\":\"daily cap reached\"}" ;;
      20) echo "{\"v\":1,\"verdict\":\"unknown\",\"reason\":\"stale reading\"}" ;;
      2) echo "budget: --estimate must be a number" >&2 ;;
    esac
    exit "$rc" ;;
esac
exit 2
'
P19_CMD="$WORK/p19-budget-cmd"; printf '%s' "$P19_STUB" > "$P19_CMD"; chmod +x "$P19_CMD"

# p19_case — a scratch checkout with an origin remote, a requirement of four Touches files (size M), a run file,
# and a seams file turning the budget on against the stub command (neither LOOMWRIGHT_RUN_ID
# nor LOOMWRIGHT_UNATTENDED: the runner re-runs itself marker-free); P19_ST is the stub's state dir, P19_SF the seams file
p19_case() {
  new_scratch "$FIX/pick-current-set-then-picked" || return 1
  P19_ST="$CASE_DIR/p19-state"; mkdir -p "$P19_ST" "$CASE_ROOT/.supervisor/requirements/p19"; : > "$P19_ST/argv.log"
  printf '# a\n\n## Touches\nx/a1.sh\nx/a2.sh\nx/a3.sh\nx/a4.sh\n' > "$CASE_ROOT/$P19_REQ"
  printf '# Automate Run: p19 budget\n## Status: running\n## Queue\n- [ ] %s\n## Progress\n- 2026-12-05T00:00:00Z run created\n' "$P19_REQ" > "$CASE_RF"
  git -C "$CASE_ROOT" remote add origin https://github.com/acme/widgets.git >/dev/null 2>&1 || return 1
  P19_SF="$CASE_DIR/seams.p19"
  printf '%s\n' "$P19_SW_VAR=" "$P19_CMD_VAR=$P19_CMD" "$P19_WD_VAR=2" "P19_STATE=$P19_ST" TZ=UTC \
    "$P19_SID_VAR=" > "$P19_SF"
}
p19_ab() { in_case "$DRIVER" "$P19_SF" bash "$P19_POLICY" "$@" 2>"$CASE_DIR/p19.err"; }   # sets nothing; stdout
p19_argv() { grep -c "^budget $1" "$P19_ST/argv.log"; }
p19_has() { grep -qxF -- "$1" <<<"$2"; }
p19_progress() { grep -qE -- "^progress=[0-9TZ:-]+ $(printf '%s' "$1" | sed 's/[][\.*^$()+?{}|]/\\&/g')\$" <<<"$2"; }

# R1 — recorded
leg_p19_recorded() {
  local o
  p19_case || { LEG_MSG="scratch"; return 1; }
  o="$(p19_ab record --kind drain-round --run r1 --session s-1 --session s2 --session s-1 --files 4 --phases 2 \
    --started 2026-12-05T10:00:00Z --ended 2026-12-05T10:30:00Z --ok false --run-file "$CASE_RF" --tag "drain-round round 1")"
  [ "$?" = 0 ] && p19_has outcome=recorded "$o" \
    && [ "$(cat "$P19_ST/argv.log")" = "budget record --kind drain-round --repo acme/widgets --run r1 --session s-1 --session s2 --files 4 --phases 2 --started 2026-12-05T10:00:00Z --ended 2026-12-05T10:30:00Z --ok false" ] \
    && p19_progress "budget record drain-round recorded (ok=false) — drain-round round 1" "$o" && ! grep -q 'skipped' <<<"$o" \
    && [ "$(grep -c '^progress=' <<<"$o")" = 1 ] \
    || { LEG_MSG="'$(tr '\n' '|' <<<"$o")' argv '$(tr '\n' '|' < "$P19_ST/argv.log")'"; return 1; }
  # --repo given wins; nothing optional ⇒ only --kind, --repo and --ok
  : > "$P19_ST/argv.log"
  o="$(p19_ab record --kind launch-pad --repo o/r --ok true)"
  p19_has outcome=recorded "$o" && [ "$(cat "$P19_ST/argv.log")" = "budget record --kind launch-pad --repo o/r --ok true" ] \
    || { LEG_MSG="minimal: '$(tr '\n' '|' <<<"$o")' argv '$(tr '\n' '|' < "$P19_ST/argv.log")'"; return 1; }
}
# R2 — usage refusals: exit 2, no call
leg_p19_usage() {
  local a bad=""
  p19_case || { LEG_MSG="scratch"; return 1; }
  for a in "--kind worker --ok true" "--kind subagent --ok true" "--kind drain-round" "--kind drain-round --ok yes" \
    "--kind drain-round --ok true --session agent-a1b2" "--kind drain-round --ok true --session a/b" \
    "--kind drain-round --ok true --files x" "--kind drain-round --ok true --started yesterday" "--kind drain-round --ok"; do
    # shellcheck disable=SC2086  # each case is a flag list
    p19_ab record $a >/dev/null; [ "$?" = 2 ] || bad="$bad [$a]"
  done
  [ -z "$bad" ] && [ ! -s "$P19_ST/argv.log" ] || { LEG_MSG="not refused:$bad argv '$(tr '\n' '|' < "$P19_ST/argv.log")'"; return 1; }
}
# R3 — off: configured=no, the kill switch
leg_p19_off() {
  local o
  p19_case || { LEG_MSG="scratch"; return 1; }
  printf '%s\n' "$P19_CMD_VAR=" >> "$P19_SF"
  o="$(p19_ab record --kind automate-item --session s1 --ok true --run-file "$CASE_RF" --tag t)"
  [ "$o" = outcome=off ] && [ ! -s "$P19_ST/argv.log" ] && [ ! -s "$CASE_DIR/p19.err" ] \
    || { LEG_MSG="configured=no: '$(tr '\n' '|' <<<"$o")'"; return 1; }
  p19_case || { LEG_MSG="scratch"; return 1; }
  printf '%s\n' "$P19_SW_VAR=off" >> "$P19_SF"
  o="$(p19_ab record --kind automate-item --session s1 --ok true)"
  [ "$o" = outcome=off ] && [ ! -s "$P19_ST/argv.log" ] || { LEG_MSG="switch off: '$(tr '\n' '|' <<<"$o")'"; return 1; }
}
# R4 — skipped: no runnable command, the watchdog; one line per run
leg_p19_skipped() {
  local o
  p19_case || { LEG_MSG="scratch"; return 1; }
  mkdir -p "$CASE_DIR/a-dir"; printf '%s\n' "$P19_CMD_VAR=$CASE_DIR/a-dir" >> "$P19_SF"
  o="$(p19_ab record --kind drain-round --session s1 --ok true --run-file "$CASE_RF")"
  p19_has outcome=skipped "$o" && p19_progress "budget record skipped (no budget command: $P19_CMD_VAR names a directory)" "$o" \
    || { LEG_MSG="no command: '$(tr '\n' '|' <<<"$o")'"; return 1; }
  printf '%s\n' "${o#*progress=}" | sed 's/^/- /' >> "$CASE_RF"
  o="$(p19_ab record --kind drain-round --session s1 --ok true --run-file "$CASE_RF")"
  [ "$o" = outcome=skipped ] || { LEG_MSG="second skip in the run wrote a line: '$(tr '\n' '|' <<<"$o")'"; return 1; }
  p19_case || { LEG_MSG="scratch"; return 1; }
  echo hang > "$P19_ST/record"; printf '%s\n' "$P19_WD_VAR=1" >> "$P19_SF"
  o="$(p19_ab record --kind drain-round --session s1 --ok true)"
  p19_has outcome=skipped "$o" && p19_progress "budget record skipped (timeout)" "$o" \
    || { LEG_MSG="watchdog: '$(tr '\n' '|' <<<"$o")'"; return 1; }
}
# R5 — error and failed
leg_p19_error_failed() {
  local o rc want="budget record ERROR (exit 2): budget: bad --kind — automate-item a (pass x)"
  p19_case || { LEG_MSG="scratch"; return 1; }
  echo 2 > "$P19_ST/record"
  o="$(p19_ab record --kind automate-item --session s1 --ok true --tag "automate-item a (pass x)")"; rc=$?
  [ "$rc" = 0 ] && p19_has outcome=error "$o" && p19_progress "$want" "$o" && grep -qxF -- "$want" "$CASE_DIR/p19.err" \
    || { LEG_MSG="exit 2: rc=$rc '$(tr '\n' '|' <<<"$o")' err '$(cat "$CASE_DIR/p19.err")'"; return 1; }
  echo 7 > "$P19_ST/record"
  o="$(p19_ab record --kind automate-item --session s1 --ok true)"; rc=$?
  [ "$rc" = 0 ] && p19_has outcome=failed "$o" && p19_progress "budget record failed (7): TypeError: boom" "$o" \
    && ! grep -q 'skipped' <<<"$o" \
    || { LEG_MSG="exit 7: rc=$rc '$(tr '\n' '|' <<<"$o")'"; return 1; }
}
# C1 — no call: a running step, no source, the switch
leg_p19_check_nocall() {
  local o
  p19_case || { LEG_MSG="scratch"; return 1; }
  echo 10 > "$P19_ST/fit"; printf '%s\n' "LOOMWRIGHT_RUN_ID=automate-x" >> "$P19_SF"
  o="$(p19_ab check --kind launch-pad --requirement "$P19_REQ")"
  [ "$o" = decision=start ] && [ ! -s "$P19_ST/argv.log" ] || { LEG_MSG="run id: '$(tr '\n' '|' <<<"$o")'"; return 1; }
  p19_case || { LEG_MSG="scratch"; return 1; }
  echo 10 > "$P19_ST/fit"; printf '%s\n' "$P19_CMD_VAR=" >> "$P19_SF"
  o="$(p19_ab check --kind drain-round --pr "$P19_PR")"
  [ "$o" = decision=start ] && [ ! -s "$P19_ST/argv.log" ] || { LEG_MSG="configured=no: '$(tr '\n' '|' <<<"$o")'"; return 1; }
  p19_case || { LEG_MSG="scratch"; return 1; }
  echo 10 > "$P19_ST/fit"; printf '%s\n' "$P19_SW_VAR=off" >> "$P19_SF"
  o="$(p19_ab check --kind drain-round --pr "$P19_PR" --cant-ask)"
  [ "$o" = decision=start ] && [ ! -s "$P19_ST/argv.log" ] || { LEG_MSG="switch off: '$(tr '\n' '|' <<<"$o")'"; return 1; }
}
# C2 — the launch-pad size
leg_p19_check_size() {
  local o
  p19_case || { LEG_MSG="scratch"; return 1; }
  o="$(p19_ab check --kind launch-pad --requirement "$P19_REQ")"
  p19_has decision=start "$o" && [ "$(cat "$P19_ST/argv.log")" = "budget fit --estimate auto --kind launch-pad --size M" ] \
    && p19_has "line=budget: launch-pad, M — fits (remaining today 3.1%)" "$o" \
    || { LEG_MSG="requirement: '$(tr '\n' '|' <<<"$o")' argv '$(tr '\n' '|' < "$P19_ST/argv.log")'"; return 1; }
  : > "$P19_ST/argv.log"
  o="$(p19_ab check --kind launch-pad)"
  p19_has decision=start "$o" && [ "$(cat "$P19_ST/argv.log")" = "budget fit --estimate 0" ] \
    || { LEG_MSG="no requirement: '$(tr '\n' '|' <<<"$o")' argv '$(tr '\n' '|' < "$P19_ST/argv.log")'"; return 1; }
}
# C3 — does-not-fit: ask attended, defer when it cannot ask
leg_p19_check_nofit() {
  local o
  p19_case || { LEG_MSG="scratch"; return 1; }
  echo 10 > "$P19_ST/fit"
  o="$(p19_ab check --kind launch-pad --requirement "$P19_REQ")"
  p19_has decision=ask "$o" && p19_has "reason=daily cap reached" "$o" && p19_has "resume_at=2026-12-03T06:00:00.000Z" "$o" \
    && p19_has binding=daily_cap "$o" && p19_has "hint=/launch-pad $P19_REQ after 2026-12-03 06:00 UTC" "$o" \
    && p19_has "line=budget: daily_cap — launch-pad, M does not fit (remaining today 0.2%); resumes 2026-12-03 06:00 UTC" "$o" \
    || { LEG_MSG="attended: '$(tr '\n' '|' <<<"$o")'"; return 1; }
  o="$(p19_ab check --kind launch-pad --requirement "$P19_REQ" --cant-ask)"
  p19_has decision=defer "$o" && p19_has binding=daily_cap "$o" || { LEG_MSG="--cant-ask: '$(tr '\n' '|' <<<"$o")'"; return 1; }
  printf '%s\n' "LOOMWRIGHT_UNATTENDED=worker" >> "$P19_SF"
  o="$(p19_ab check --kind launch-pad --requirement "$P19_REQ")"
  p19_has decision=defer "$o" || { LEG_MSG="unattended: '$(tr '\n' '|' <<<"$o")'"; return 1; }
}
# C4 — drain-round: the PR's changedFiles
leg_p19_check_pr() {
  local o
  p19_case || { LEG_MSG="scratch"; return 1; }
  printf '0\tpr view %s --json changedFiles\t{"changedFiles":12}\n' "$P19_PR" >> "$CASE_GH"
  echo 10 > "$P19_ST/fit"
  o="$(p19_ab check --kind drain-round --pr "$P19_PR" --cant-ask)"
  p19_has decision=defer "$o" && [ "$(cat "$P19_ST/argv.log")" = "budget fit --estimate auto --kind drain-round --size L" ] \
    && p19_has "hint=/review-pr $P19_PR after 2026-12-03 06:00 UTC" "$o" \
    || { LEG_MSG="changedFiles 12: '$(tr '\n' '|' <<<"$o")' argv '$(tr '\n' '|' < "$P19_ST/argv.log")'"; return 1; }
  p19_case || { LEG_MSG="scratch"; return 1; }
  o="$(p19_ab check --kind drain-round --pr "$P19_PR")"
  p19_has decision=start "$o" && [ "$(cat "$P19_ST/argv.log")" = "budget fit --estimate 0" ] \
    || { LEG_MSG="unreadable PR: '$(tr '\n' '|' <<<"$o")' argv '$(tr '\n' '|' < "$P19_ST/argv.log")'"; return 1; }
}
# C5 — unknown and the exit-2 error ⇒ start
leg_p19_check_unknown() {
  local o err="budget: ERROR cli rejected Loomwright's call (exit 2): budget: --estimate must be a number — treating this start as unknown"
  p19_case || { LEG_MSG="scratch"; return 1; }
  echo 20 > "$P19_ST/fit"
  o="$(p19_ab check --kind launch-pad --requirement "$P19_REQ")"
  [ "$o" = "$(printf 'decision=start\nline=budget: unknown (stale reading; source=cmd) — fail-open, starting 1')" ] \
    || { LEG_MSG="exit 20: '$(tr '\n' '|' <<<"$o")'"; return 1; }
  echo 2 > "$P19_ST/fit"
  o="$(p19_ab check --kind launch-pad --requirement "$P19_REQ")"
  [ "$o" = "$(printf 'decision=start\nline=%s\nline=budget: unknown (exit 2: budget: --estimate must be a number; source=cmd) — fail-open, starting 1' "$err")" ] \
    && grep -qxF -- "$err" "$CASE_DIR/p19.err" \
    || { LEG_MSG="exit 2: '$(tr '\n' '|' <<<"$o")' err '$(cat "$CASE_DIR/p19.err")'"; return 1; }
}

LEG_MSG=""; if leg_p19_recorded; then ok "UB2-R1 (AC1, AC9): record exit 0 ⇒ outcome=recorded, the argv in order (--repo from origin, one copy per session, --ok last), the recorded line with its tag, no skipped line"; else no "UB2-R1: $LEG_MSG"; fi
LEG_MSG=""; if leg_p19_usage; then ok "UB2-R2 (AC1, AC5): --kind worker or another kind, a missing or bad --ok, an agent-* or malformed --session, a bad --files / --started ⇒ exit 2, no call"; else no "UB2-R2: $LEG_MSG"; fi
LEG_MSG=""; if leg_p19_off; then ok "UB2-R3 (AC7, AC8): configured=no or the kill switch ⇒ outcome=off, no record call, no line"; else no "UB2-R3: $LEG_MSG"; fi
LEG_MSG=""; if leg_p19_skipped; then ok "UB2-R4 (AC7): no runnable command or the watchdog ⇒ the skipped line, once per run"; else no "UB2-R4: $LEG_MSG"; fi
LEG_MSG=""; if leg_p19_error_failed; then ok "UB2-R5 (AC7): record exit 2 ⇒ the ERROR line on stdout and stderr; exit 7 ⇒ budget record failed (7); exit 0 both times"; else no "UB2-R5: $LEG_MSG"; fi
LEG_MSG=""; if leg_p19_check_nocall; then ok "UB2-C1 (AC10): LOOMWRIGHT_RUN_ID, configured=no or the switch ⇒ decision=start, no fit call, no line"; else no "UB2-C1: $LEG_MSG"; fi
LEG_MSG=""; if leg_p19_check_size; then ok "UB2-C2 (AC11): four Touches ⇒ fit --estimate auto --kind launch-pad --size M; no requirement ⇒ fit --estimate 0"; else no "UB2-C2: $LEG_MSG"; fi
LEG_MSG=""; if leg_p19_check_nofit; then ok "UB2-C3 (AC12): exit 10 attended ⇒ decision=ask with reason, resume_at, binding, hint; --cant-ask or LOOMWRIGHT_UNATTENDED ⇒ decision=defer"; else no "UB2-C3: $LEG_MSG"; fi
LEG_MSG=""; if leg_p19_check_pr; then ok "UB2-C4 (AC14): changedFiles 12 ⇒ --size L and the /review-pr hint; an unreadable PR ⇒ fit --estimate 0"; else no "UB2-C4: $LEG_MSG"; fi
LEG_MSG=""; if leg_p19_check_unknown; then ok "UB2-C5 (AC13): exit 20 ⇒ start with the pinned unknown line; exit 2 ⇒ the ERROR line (stdout and stderr), then the unknown line"; else no "UB2-C5: $LEG_MSG"; fi

# ---- the driver: one automate-item record per pass (ns_budget_record) ----------------------------------------
P19_ITEM=.supervisor/requirements/automate-followups/39a-sweep-and-janitor.md
P19_DPR=https://github.com/vikashruhilgit/loomwright/pull/555
P19_TAG="automate-item $P19_ITEM (pass 2026-10-15T04:06:28Z)"
P19_SESS="--session auto-2026-10-15-040641 --session lp-1 --session sup-1"   # the fixture's own RUN-report line first; never the phase=driver coord-1 / old-1
# p19_drv_case <fixture> [changedFiles] — the golden case's scratch checkout with the budget on (P19_SF) and the
# stub command; the pass's session lines added (one before `picked`, never sent); changedFiles given ⇒ a gh row
p19_drv_case() {
  local s="2026-10-15T04:06:2" t="2026-10-15T09:5"
  new_scratch "$FIX/$1" || return 1
  P19_ST="$CASE_DIR/p19-state"; mkdir -p "$P19_ST"; : > "$P19_ST/argv.log"
  P19_SF="$CASE_DIR/seams.p19"
  printf '%s\n' "$P19_SW_VAR=" "$P19_CMD_VAR=$P19_CMD" "$P19_WD_VAR=2" "P19_STATE=$P19_ST" TZ=UTC \
    "$P19_SID_VAR=" > "$P19_SF"
  [ -z "${2:-}" ] || printf '0\tpr view %s --json changedFiles\t{"changedFiles":%s}\n' "$P19_DPR" "$2" >> "$CASE_GH"
  awk -v b="- ${s}0Z session_id old-1 ($P19_ITEM) phase=driver" 'index($0, " picked ") && !d { print b; d = 1 } { print }' \
    "$CASE_RF" > "$CASE_RF.t" && mv "$CASE_RF.t" "$CASE_RF" || return 1
  printf -- '- %s %s\n' "${t}0:01Z" "session_id coord-1 ($P19_ITEM) phase=driver" "${t}0:02Z" "session_id lp-1 ($P19_ITEM) phase=launch-pad" \
    "${t}0:03Z" "session_id sup-1 ($P19_ITEM) phase=supervisor" "${t}0:04Z" "session_id agent-a1b2 ($P19_ITEM) phase=drain" \
    "${t}0:05Z" "session_id coord-1 ($P19_ITEM) phase=driver" "${t}0:06Z" "session_id other-1 (.supervisor/requirements/other.md) phase=driver" \
    >> "$CASE_RF"
}
p19_drv() { # <extra seam lines (NAME=value …)> -- <driver args…> — one driver call under P19_SF + the extra seams
  local sf="$CASE_DIR/seams.p19x"; cp "$P19_SF" "$sf"
  while [ "$#" -gt 0 ] && [ "$1" != -- ]; do printf '%s\n' "$1" >> "$sf"; shift; done
  shift
  p_seamed "$sf" "$DRIVER" "$@"
}
p19_sidecar() { printf '%s\n' "$1" > "$CASE_ROOT/.supervisor/automate/$CASE_RUN.next-step.json"; }
p19_rec_lines() { grep -c -- " budget record .* — $P19_TAG\$" "$CASE_RF"; }
p19_no_other_kind() { ! grep -qE '^budget record --kind (launch-pad|drain-round)' "$P19_ST/argv.log"; }
p19_dmsg() { LEG_MSG="$1: exit $NC_RC '${NC_OUT:0:160}' argv '$(tr '\n' '|' < "$P19_ST/argv.log")' err '${NC_ERR:0:200}' $(sed -n '/^## Progress/,$p' "$CASE_RF" | tail -n 6 | tr '\n' '|')"; }
# the run file minus the added session lines and the record line, against the golden's expected.md
p19_golden_rest() {
  norm "$CASE_RF" | grep -v -e ' session_id [a-z0-9-]* (.*) phase=' -e '^- <TS> budget record ' > "$CASE_DIR/p19.a"
  norm "$FIX/$1/expected.md" > "$CASE_DIR/p19.x"
  cmp -s "$CASE_DIR/p19.a" "$CASE_DIR/p19.x"
}

# D1 — SYNC after a merge; configured=no ⇒ nothing
leg_p19_drv_sync() {
  p19_drv_case sync-closeout-no-trail 5 || { LEG_MSG="scratch"; return 1; }
  p19_drv NEXT_STEP_FROM=sync NEXT_STEP_UNTIL=sync -- --session-id auto-2026-10-15-040641
  [ "$NC_RC" = 0 ] \
    && [ "$(cat "$P19_ST/argv.log")" = "budget record --kind automate-item --run $CASE_RUN $P19_SESS --files 5 --phases 3 --ok true" ] \
    && [ "$(p19_rec_lines)" = 1 ] && grep -qE -- "^- [0-9TZ:-]+ budget record automate-item recorded \(ok=true\) — " "$CASE_RF" \
    && in_order "$CASE_RF" "closeout: reconciled" "budget record automate-item" && p19_no_other_kind \
    && p19_golden_rest sync-closeout-no-trail \
    || { p19_dmsg sync; [ -s "$CASE_DIR/p19.a" ] && LEG_MSG="$LEG_MSG diff: $(diff "$CASE_DIR/p19.x" "$CASE_DIR/p19.a" | head -n 6 | tr '\n' '|')"; return 1; }
  p19_drv_case sync-closeout-no-trail 5 || { LEG_MSG="scratch"; return 1; }
  printf '%s\n' "$P19_CMD_VAR=" >> "$P19_SF"
  p19_drv NEXT_STEP_FROM=sync NEXT_STEP_UNTIL=sync -- --session-id auto-2026-10-15-040641
  [ "$NC_RC" = 0 ] && [ ! -s "$P19_ST/argv.log" ] && ! grep -q ' budget ' "$CASE_RF" && ! grep -q 'budget' <<<"$NC_ERR" \
    && sed -i.bak '/ session_id [a-z0-9-]* (.*) phase=/d' "$CASE_RF" && rm -f "$CASE_RF.bak" \
    && [ "$(norm "$CASE_RF")" = "$(norm "$FIX/sync-closeout-no-trail/expected.md")" ] \
    || { p19_dmsg "configured=no"; return 1; }
}
# D2 — an escalated park ⇒ --ok false; the instruction and exit as with the budget off
leg_p19_drv_escalated() {
  local off_out off_rc sc='{"park_kind":"escalated","escalation_cause":"check_red_unrelated"}'
  p19_drv_case sync-closeout-no-trail 5 || { LEG_MSG="scratch"; return 1; }
  p19_sidecar "$sc"; printf '%s\n' "$P19_SW_VAR=off" >> "$P19_SF"
  p19_drv NEXT_STEP_FROM=park NEXT_STEP_UNTIL=park -- --session-id auto-2026-10-15-040641
  off_out="$NC_OUT"; off_rc="$NC_RC"
  [ ! -s "$P19_ST/argv.log" ] || { p19_dmsg "switch off"; return 1; }
  p19_drv_case sync-closeout-no-trail 5 || { LEG_MSG="scratch"; return 1; }
  p19_sidecar "$sc"
  p19_drv NEXT_STEP_FROM=park NEXT_STEP_UNTIL=park -- --session-id auto-2026-10-15-040641
  [ "$NC_RC" = 0 ] && [ "$NC_RC" = "$off_rc" ] && [ "$NC_OUT" = "$off_out" ] && printf '%s' "$NC_OUT" | jq -e '.do == "park"' >/dev/null 2>&1 \
    && [ "$(cat "$P19_ST/argv.log")" = "budget record --kind automate-item --run $CASE_RUN $P19_SESS --files 5 --phases 3 --ok false" ] \
    && [ "$(p19_rec_lines)" = 1 ] && in_order "$CASE_RF" " parked escalated $P19_DPR" "budget record automate-item recorded (ok=false) — $P19_TAG" \
    && p19_no_other_kind \
    || { p19_dmsg escalated; return 1; }
}
# D3 — a ready_for_release park ⇒ --ok true; a failing record (exit 7) changes nothing
leg_p19_drv_release() {
  p19_drv_case sync-closeout-no-trail 5 || { LEG_MSG="scratch"; return 1; }
  p19_sidecar '{"park_kind":"ready_for_release"}'; echo 7 > "$P19_ST/record"
  p19_drv NEXT_STEP_FROM=park NEXT_STEP_UNTIL=park -- --session-id auto-2026-10-15-040641
  [ "$NC_RC" = 0 ] && printf '%s' "$NC_OUT" | jq -e '.do == "park"' >/dev/null 2>&1 \
    && [ "$(cat "$P19_ST/argv.log")" = "budget record --kind automate-item --run $CASE_RUN $P19_SESS --files 5 --phases 3 --ok true" ] \
    && in_order "$CASE_RF" " parked ready_for_release " "budget record failed (7): TypeError: boom — $P19_TAG" \
    && grep -qxF -- '## Status: paused' "$CASE_RF" && p19_no_other_kind \
    || { p19_dmsg ready_for_release; return 1; }
}
# D4 — awaiting_merge park, then a later closeout of the same pass (the sidecar gone: a new invocation) ⇒ ONE record
leg_p19_drv_once() {
  p19_drv_case sync-closeout-no-trail 5 || { LEG_MSG="scratch"; return 1; }
  p19_sidecar '{"park_kind":"awaiting_merge"}'
  p19_drv NEXT_STEP_FROM=park NEXT_STEP_UNTIL=park -- --session-id auto-2026-10-15-040641
  [ "$NC_RC" = 0 ] && [ "$(p19_argv 'record --kind automate-item')" = 1 ] && grep -q -- '--ok true$' "$P19_ST/argv.log" \
    || { p19_dmsg "awaiting_merge park"; return 1; }
  rm -f "$CASE_ROOT/.supervisor/automate/$CASE_RUN.next-step.json"
  p19_drv NEXT_STEP_FROM=sync NEXT_STEP_UNTIL=sync -- --session-id auto-2026-10-15-040641
  [ "$NC_RC" = 0 ] && grep -q 'closeout: reconciled' "$CASE_RF" && [ "$(p19_argv record)" = 1 ] && [ "$(p19_rec_lines)" = 1 ] \
    && p19_no_other_kind \
    || { p19_dmsg "park → closeout"; return 1; }
}
# D5 — RECONCILE finds the parked PR merged ⇒ --ok true; changedFiles unreadable ⇒ no --files
leg_p19_drv_reconcile() {
  p19_drv_case reconcile-closeout-merged || { LEG_MSG="scratch"; return 1; }
  p19_drv NEXT_STEP_FROM=reconcile NEXT_STEP_UNTIL=reconcile -- --session-id auto-2026-10-15-040641 --non-interactive
  [ "$NC_RC" = 0 ] && grep -q 'closeout: reconciled' "$CASE_RF" \
    && [ "$(cat "$P19_ST/argv.log")" = "budget record --kind automate-item --run $CASE_RUN $P19_SESS --phases 3 --ok true" ] \
    && [ "$(p19_rec_lines)" = 1 ] && p19_no_other_kind \
    || { p19_dmsg reconcile; return 1; }
}
# D6 — the --merge-parked close-out ⇒ --ok true
leg_p19_drv_merge_closeout() {
  p19_drv_case reconcile-closeout-merged 9 || { LEG_MSG="scratch"; return 1; }
  p19_drv NEXT_STEP_FROM=merge-closeout NEXT_STEP_UNTIL=merge-closeout -- --session-id auto-2026-10-15-040641 --non-interactive
  [ "$NC_RC" = 0 ] && grep -q 'closeout: reconciled' "$CASE_RF" \
    && [ "$(cat "$P19_ST/argv.log")" = "budget record --kind automate-item --run $CASE_RUN $P19_SESS --files 9 --phases 3 --ok true" ] \
    && [ "$(p19_rec_lines)" = 1 ] && p19_no_other_kind \
    || { p19_dmsg merge-closeout; return 1; }
}
# D7 — no key for the pass (no ISO `picked` line, or the last one names another item) ⇒ no record; the park as ever
leg_p19_drv_nokey() {
  local v
  for v in 's/^- 2026-10-15T04:06:28Z picked /- 2026-10-15 04:06 picked /' \
           's#^- 2026-10-15T04:06:28Z picked .*#- 2026-10-15T04:06:28Z picked .supervisor/requirements/other.md#'; do
    p19_drv_case sync-closeout-no-trail 5 || { LEG_MSG="scratch"; return 1; }
    sed "$v" "$CASE_RF" > "$CASE_RF.t" && mv "$CASE_RF.t" "$CASE_RF" || { LEG_MSG="sed"; return 1; }
    p19_sidecar '{"park_kind":"awaiting_merge"}'
    p19_drv NEXT_STEP_FROM=park NEXT_STEP_UNTIL=park -- --session-id auto-2026-10-15-040641
    [ "$NC_RC" = 0 ] && printf '%s' "$NC_OUT" | jq -e '.do == "park"' >/dev/null 2>&1 && grep -q ' parked awaiting_merge ' "$CASE_RF" \
      && [ ! -s "$P19_ST/argv.log" ] && ! grep -q ' budget record ' "$CASE_RF" \
      || { p19_dmsg "no pass key ($v)"; return 1; }
  done
}

# ---- running steps in the coordinator's own session: the run lock is the marker (automate-budget.sh RUNNING STEP) ----
# p19_lock <owner> — take <root>'s run lock as the driver's PICK does (run-lock.sh acquire), held by this test's own
# live process; p19_stale_lock — an `automate:` lock whose holder is dead and older than the 1800s TTL
p19_lock() {
  in_case "$DRIVER" "$P19_SF" bash -c 'LOOMWRIGHT_HOLDER_PID='"$$"' bash "'"$HERE"'/run-lock.sh" acquire --owner "'"$1"'" --session-id coord-1' >/dev/null 2>&1
}
p19_stale_lock() {
  local dp; bash -c 'exit 0' & dp=$!; wait "$dp"
  mkdir -p "$CASE_ROOT/.supervisor/run.lock" \
    && printf 'pid\t%s\nowner\tautomate:%s\nsession_id\tcoord-1\nts\t%s\npid_source\tholder_env\n' "$dp" "$CASE_RUN" "$(( $(date +%s) - 4000 ))" \
       > "$CASE_ROOT/.supervisor/run.lock/meta"
}
# p19_ghlog — every later gh call of the case (through LOOMWRIGHT_GH_BIN) logged to $CASE_DIR/gh.argv, then answered by the stub
p19_ghlog() {
  printf '#!/usr/bin/env bash\nprintf "%%s\\n" "$*" >> "%s"\nexec "%s" "$@"\n' "$CASE_DIR/gh.argv" "$CASE_BIN/gh" > "$CASE_DIR/ghlog"
  chmod +x "$CASE_DIR/ghlog"; : > "$CASE_DIR/gh.argv"; printf '%s\n' "LOOMWRIGHT_GH_BIN=$CASE_DIR/ghlog" >> "$P19_SF"
}
# p19_unit_calls <tag> — the four unit-level budget calls an inline step makes, in the case root, no run id in the env;
# 0 when none reached the budget command or gh: check (launch-pad, drain-round) ⇒ start alone; record (launch-pad, drain-round
# --pr) ⇒ outcome=off; launch-pad-phase.sh 7 ⇒ the marker alone, nothing on stderr
p19_unit_calls() {
  local o
  o="$(p19_ab check --kind launch-pad --requirement "$P19_REQ")"; [ "$o" = decision=start ] || { LEG_MSG="$1: check launch-pad '$(tr '\n' '|' <<<"$o")'"; return 1; }
  o="$(p19_ab check --kind drain-round --pr "$P19_PR")"; [ "$o" = decision=start ] || { LEG_MSG="$1: check drain-round '$(tr '\n' '|' <<<"$o")'"; return 1; }
  o="$(p19_ab record --kind launch-pad --session coord-1 --ok true)"; [ "$o" = outcome=off ] || { LEG_MSG="$1: record launch-pad '$(tr '\n' '|' <<<"$o")'"; return 1; }
  o="$(p19_ab record --kind drain-round --session coord-1 --ok true --pr "$P19_PR")"; [ "$o" = outcome=off ] || { LEG_MSG="$1: record drain-round '$(tr '\n' '|' <<<"$o")'"; return 1; }
  o="$(in_case "$DRIVER" "$P19_SF" bash "$HERE/launch-pad-phase.sh" 7 --files 4 saved x.md 2>"$CASE_DIR/lpp.err")"
  [ "$o" = '## Phase 7: RESULT — saved x.md' ] && [ ! -s "$CASE_DIR/lpp.err" ] || { LEG_MSG="$1: launch-pad-phase 7 '$o' err '$(cat "$CASE_DIR/lpp.err")'"; return 1; }
  [ ! -s "$P19_ST/argv.log" ] && ! grep -q changedFiles "$CASE_DIR/gh.argv" \
    || { LEG_MSG="$1: a call reached the budget command or gh: argv '$(tr '\n' '|' < "$P19_ST/argv.log")' gh '$(tr '\n' '|' < "$CASE_DIR/gh.argv")'"; return 1; }
}
# I1 — the --inline-phases pass: /autonomous (its Launch Pad) and the owned drain run in the coordinator's session under
# the pass's run lock ⇒ no fit, no launch-pad / drain-round record; the driver's own automate-item record still made.
# Controls: a lock another owner holds (a standalone /autonomous) and a stale /automate lock are no running step.
leg_p19_inline_lock() {
  local o
  p19_case || { LEG_MSG="scratch"; return 1; }
  echo 10 > "$P19_ST/fit"; p19_ghlog; printf '0\tpr view %s --json changedFiles\t{"changedFiles":12}\n' "$P19_PR" >> "$CASE_GH"
  p19_lock "automate:$CASE_RUN" || { LEG_MSG="acquire"; return 1; }
  printf '%s\n' "$P19_SID_VAR=coord-1" >> "$P19_SF"   # the coordinator's own session, the lock's session_id
  p19_unit_calls "inline" || return 1
  o="$(p19_ab record --kind automate-item --run "$CASE_RUN" --session coord-1 --ok true)"
  p19_has outcome=recorded "$o" && [ "$(p19_argv 'record --kind automate-item')" = 1 ] \
    || { LEG_MSG="the driver's automate-item record under its own lock: '$(tr '\n' '|' <<<"$o")'"; return 1; }
  p19_case || { LEG_MSG="scratch"; return 1; }
  echo 10 > "$P19_ST/fit"; p19_lock autonomous || { LEG_MSG="acquire autonomous"; return 1; }
  printf '%s\n' "$P19_SID_VAR=coord-1" >> "$P19_SF"
  o="$(p19_ab check --kind launch-pad --requirement "$P19_REQ")"
  p19_has decision=ask "$o" && [ "$(p19_argv fit)" = 1 ] || { LEG_MSG="a standalone /autonomous lock: '$(tr '\n' '|' <<<"$o")'"; return 1; }
  p19_case || { LEG_MSG="scratch"; return 1; }
  echo 10 > "$P19_ST/fit"; p19_stale_lock || { LEG_MSG="stale lock"; return 1; }
  printf '%s\n' "$P19_SID_VAR=coord-1" >> "$P19_SF"
  o="$(p19_ab check --kind launch-pad --requirement "$P19_REQ")"
  p19_has decision=ask "$o" && [ "$(p19_argv fit)" = 1 ] || { LEG_MSG="a stale /automate lock: '$(tr '\n' '|' <<<"$o")'"; return 1; }
}
# I2 — the fix-now re-drain: the real driver prints the re-drain spawn (run inline by the coordinator) holding the run
# lock (NS_REAL_LOCK) ⇒ that re-drain's start check and round records make no call
leg_p19_fixnow_lock() {
  local line st lsid RF ROOT AD RUN_ID
  p19_drv_case dismissed-fix-now-re-drain || { LEG_MSG="scratch"; return 1; }
  RF="$CASE_RF" ROOT="$CASE_ROOT" AD="$CASE_ROOT/.supervisor/automate" RUN_ID="$CASE_RUN"
  line="$(grep -m1 '^sidecar: ' "$FIX/dismissed-fix-now-re-drain/next-step.results")"; eval "set -- ${line#sidecar: }"
  printf '%s\n' "$1" > "$AD/$RUN_ID.next-step.json" || { LEG_MSG="sidecar"; return 1; }
  echo 10 > "$P19_ST/fit"; p19_ghlog; printf '0\tpr view %s --json changedFiles\t{"changedFiles":12}\n' "$P19_PR" >> "$CASE_GH"
  NS_REAL_LOCK=1 p19_drv NEXT_STEP_FROM=fix-now -- --session-id coord-1   # the coordinator's session id, as PICK stores it
  st="$(in_case "$DRIVER" "$P19_SF" bash "$HERE/run-lock.sh" status 2>/dev/null)"
  [ "$NC_RC" = 0 ] && printf '%s' "$NC_OUT" | jq -e '.do == "spawn" and .what == "fix-now re-drain"' >/dev/null 2>&1 \
    && case "$st" in "LOCKED owner=automate:$CASE_RUN "*) true ;; *) false ;; esac \
    || { p19_dmsg "fix-now spawn (lock: $st)"; return 1; }
  : > "$P19_ST/argv.log"
  # the inline re-drain runs in the coordinator's session: the one the driver acquired the lock with
  lsid="$(awk -F'\t' '$1 == "session_id" { print $2 }' "$CASE_ROOT/.supervisor/run.lock/meta" 2>/dev/null)"
  [ "$lsid" = coord-1 ] || { LEG_MSG="the driver's lock records session_id '$lsid', not coord-1"; return 1; }
  printf '%s\n' "$P19_SID_VAR=coord-1" >> "$P19_SF"
  p19_unit_calls "fix-now re-drain"
}
# I5 — the lock exempts the coordinator's OWN session only: a standalone /launch-pad or /review-pr in another session on
# the same checkout while /automate holds a live lock (another session id), a caller with no session id, and a lock
# with no recorded session_id are all standalone units ⇒ check calls fit, launch-pad / drain-round records are made
leg_p19_other_session() {
  local o v
  for v in other none lockless; do
    p19_case || { LEG_MSG="scratch"; return 1; }
    echo 10 > "$P19_ST/fit"; p19_ghlog; printf '0\tpr view %s --json changedFiles\t{"changedFiles":12}\n' "$P19_PR" >> "$CASE_GH"
    p19_lock "automate:$CASE_RUN" || { LEG_MSG="$v: acquire"; return 1; }
    case "$v" in
      other) printf '%s\n' "$P19_SID_VAR=other-sess" >> "$P19_SF" ;;
      lockless) printf '%s\n' "$P19_SID_VAR=coord-1" >> "$P19_SF"
        grep -v '^session_id' "$CASE_ROOT/.supervisor/run.lock/meta" > "$CASE_DIR/meta.t" \
          && mv "$CASE_DIR/meta.t" "$CASE_ROOT/.supervisor/run.lock/meta" || { LEG_MSG="$v: meta"; return 1; } ;;
    esac
    o="$(p19_ab check --kind launch-pad --requirement "$P19_REQ")"
    p19_has decision=ask "$o" && [ "$(p19_argv fit)" = 1 ] || { LEG_MSG="$v: check launch-pad '$(tr '\n' '|' <<<"$o")'"; return 1; }
    o="$(p19_ab record --kind launch-pad --session other-sess --ok true)"
    p19_has outcome=recorded "$o" || { LEG_MSG="$v: record launch-pad '$(tr '\n' '|' <<<"$o")'"; return 1; }
    o="$(p19_ab record --kind drain-round --session other-sess --ok true --pr "$P19_PR")"
    p19_has outcome=recorded "$o" && [ "$(p19_argv 'record --kind drain-round')" = 1 ] \
      || { LEG_MSG="$v: record drain-round '$(tr '\n' '|' <<<"$o")'"; return 1; }
  done
}
# I3 — an --inline-phases pass writes no ` phase=` session line: its one id is the RUN report's plain
# `session_id <sid> (<item>)` line (the fixture's own), which is sent; a plain agent-* id, a plain repeat, another
# item's plain line and a plain line before `picked` are not. --phases: /autonomous --single-iteration ran Launch Pad
# before Supervisor (no Launch Pad line of its own) ⇒ 3; a --continue pass (no fresh Launch Pad) ⇒ 2
p19_inline_case() { # [extra sed expression] — the driver case as a real inline pass writes it
  local pre="- 2026-10-15T04:06:20Z session_id old-2 ($P19_ITEM)"
  p19_drv_case sync-closeout-no-trail 5 || return 1
  sed -e '/ session_id [a-z0-9-]* (.*) phase=/d' ${1:+-e "$1"} "$CASE_RF" \
    | awk -v b="$pre" 'index($0, " picked ") && !d { print b; d = 1 } { print }' > "$CASE_RF.t" && mv "$CASE_RF.t" "$CASE_RF" || return 1
  printf -- '- %s %s\n' "2026-10-15T09:50:01Z" "session_id agent-a1b2 ($P19_ITEM)" "2026-10-15T09:50:02Z" "session_id auto-2026-10-15-040641 ($P19_ITEM)" \
    "2026-10-15T09:50:03Z" "session_id other-2 (.supervisor/requirements/other.md)" >> "$CASE_RF"
  ! grep -q ' phase=' "$CASE_RF" && grep -q " session_id old-2 " "$CASE_RF"
}
leg_p19_drv_inline_phases() {
  p19_inline_case || { LEG_MSG="scratch"; return 1; }
  p19_drv NEXT_STEP_FROM=sync NEXT_STEP_UNTIL=sync -- --session-id auto-2026-10-15-040641
  [ "$NC_RC" = 0 ] \
    && [ "$(cat "$P19_ST/argv.log")" = "budget record --kind automate-item --run $CASE_RUN --session auto-2026-10-15-040641 --files 5 --phases 3 --ok true" ] \
    || { p19_dmsg "inline pass"; return 1; }
  p19_inline_case 's/ — running \/autonomous --single-iteration$/ — running \/loomwright:supervisor --continue task: t-1 (inline — the checkpointed run, no fresh Launch Pad)/' \
    || { LEG_MSG="scratch"; return 1; }
  p19_drv NEXT_STEP_FROM=sync NEXT_STEP_UNTIL=sync -- --session-id auto-2026-10-15-040641
  [ "$NC_RC" = 0 ] && grep -q -- ' --session auto-2026-10-15-040641 --files 5 --phases 2 --ok true$' "$P19_ST/argv.log" \
    || { p19_dmsg "inline --continue pass"; return 1; }
}
# I4 — the driver's changedFiles read comes after the off guards: configured=no or the kill switch ⇒ no gh changedFiles
# call at all; on ⇒ exactly one
leg_p19_drv_nogh() {
  local v
  for v in configured=no switch on; do
    p19_drv_case sync-closeout-no-trail 5 || { LEG_MSG="scratch"; return 1; }
    p19_ghlog
    case "$v" in
      configured=no) printf '%s\n' "$P19_CMD_VAR=" >> "$P19_SF" ;;
      switch) printf '%s\n' "$P19_SW_VAR=off" >> "$P19_SF" ;;
    esac
    p19_drv NEXT_STEP_FROM=sync NEXT_STEP_UNTIL=sync -- --session-id auto-2026-10-15-040641
    if [ "$v" = on ]; then
      [ "$NC_RC" = 0 ] && [ "$(grep -c changedFiles "$CASE_DIR/gh.argv")" = 1 ] && grep -q -- ' --files 5 ' "$P19_ST/argv.log" \
        || { p19_dmsg "on: gh '$(tr '\n' '|' < "$CASE_DIR/gh.argv")'"; return 1; }
    else
      [ "$NC_RC" = 0 ] && ! grep -q changedFiles "$CASE_DIR/gh.argv" && [ ! -s "$P19_ST/argv.log" ] \
        || { p19_dmsg "$v: gh '$(tr '\n' '|' < "$CASE_DIR/gh.argv")'"; return 1; }
    fi
  done
}

LEG_MSG=""; if leg_p19_drv_sync; then ok "UB2-D1 (AC2, AC7): SYNC after a merge ⇒ one automate-item record (--run, the pass's distinct top-level sessions, --files 5, --phases 3, --ok true), its tagged line, the rest of the run file the golden's; configured=no ⇒ no record, the run file the golden's"; else no "UB2-D1: $LEG_MSG"; fi
LEG_MSG=""; if leg_p19_drv_escalated; then ok "UB2-D2 (AC2): an escalated park ⇒ --ok false after the park line; the park instruction and exit as with the budget off"; else no "UB2-D2: $LEG_MSG"; fi
LEG_MSG=""; if leg_p19_drv_release; then ok "UB2-D3 (AC2, AC7): a ready_for_release park ⇒ --ok true; record exit 7 ⇒ the failed line, the park still printed, exit 0"; else no "UB2-D3: $LEG_MSG"; fi
LEG_MSG=""; if leg_p19_drv_once; then ok "UB2-D4 (AC6): an awaiting_merge park then a closeout of the same pass (new invocation) ⇒ exactly one automate-item record"; else no "UB2-D4: $LEG_MSG"; fi
LEG_MSG=""; if leg_p19_drv_reconcile; then ok "UB2-D5 (AC2): RECONCILE finding the PR merged ⇒ --ok true, --files omitted when changedFiles is unreadable"; else no "UB2-D5: $LEG_MSG"; fi
LEG_MSG=""; if leg_p19_drv_merge_closeout; then ok "UB2-D6 (AC2): the --merge-parked close-out ⇒ --ok true"; else no "UB2-D6: $LEG_MSG"; fi
LEG_MSG=""; if leg_p19_drv_nokey; then ok "UB2-D7 (AC2, AC6): no key for the pass (no ISO picked line, or the last one names another item) ⇒ no record call, no line; the park printed as ever"; else no "UB2-D7: $LEG_MSG"; fi
LEG_MSG=""; if leg_p19_inline_lock; then ok "UB2-I1 (AC10, AC18): under the pass's /automate run lock (--inline-phases: /autonomous's Launch Pad and the owned drain in the coordinator's session, no run id) ⇒ check starts with no fit, launch-pad / drain-round records and launch-pad-phase.sh 7 make no call, no gh read; the driver's automate-item record still made; another owner's or a stale lock ⇒ checked as before"; else no "UB2-I1: $LEG_MSG"; fi
LEG_MSG=""; if leg_p19_fixnow_lock; then ok "UB2-I2 (AC10, AC18): the real driver prints the fix-now re-drain spawn holding the run lock ⇒ that inline re-drain's check and records make no call"; else no "UB2-I2: $LEG_MSG"; fi
LEG_MSG=""; if leg_p19_other_session; then ok "UB2-I5 (AC3, AC4, AC11, AC14): a live /automate lock exempts only the coordinator's own session ⇒ another session's standalone /launch-pad or /review-pr, a caller with no session id, and a lock with no recorded session_id are checked (fit called) and recorded"; else no "UB2-I5: $LEG_MSG"; fi
LEG_MSG=""; if leg_p19_drv_inline_phases; then ok "UB2-I3 (AC1, AC2, AC19): an --inline-phases pass (no phase= session line, no Launch Pad line of its own) ⇒ --session from its plain RUN-report line only (no agent-*, repeat, other-item or pre-pass id), --phases 3; an inline --continue pass ⇒ the same --session, --phases 2"; else no "UB2-I3: $LEG_MSG"; fi
LEG_MSG=""; if leg_p19_drv_nogh; then ok "UB2-I4 (AC7): configured=no or the kill switch ⇒ the driver's record makes no gh changedFiles read; on ⇒ exactly one"; else no "UB2-I4: $LEG_MSG"; fi
