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
# for its own calls, through its seams file (an empty value unsets a setting). THE STUB: every vendor string (the
# checkout setting's NAME, the CLI's relative path, the switch and watchdog NAMES) comes from
# `adapters/usage-budget.sh seams`, so this file names none of them. A stub checkout holds an empty CLI file at
# budget_rel; a `node` stub first on the case's PATH answers as the CLI from P19_STATE (`fit`, `record` — one exit
# code per line, consumed one a call, the last one kept; `hang` sleeps past the watchdog) and logs every argv as
# `budget <argv>` to argv.log. p19_case / p19_ab / p19_argv are the harness the driver's automate-item legs reuse.
# LEGS (each names its acceptance criterion; PIN turns red under the brief's Pin mutations rows):
#   R1  (AC1, AC9, PIN recorded) exit 0 ⇒ outcome=recorded, the argv in order (--repo from origin, a repeated
#       session sent once, --ok last), the recorded line ending ` — <tag>`, no skipped line
#   R2  (AC1, AC5, PIN worker) usage, exit 2 and no call: --kind worker / another kind, --ok missing or not
#       true|false, an agent-* or malformed --session, a non-numeric --files, a malformed --started
#   R3  (AC7, AC8, PIN configured=no) configured=no or the kill switch ⇒ outcome=off, no call, no line
#   R4  (AC7) no runnable CLI / the watchdog ⇒ the skipped line, once per run (--run-file already holding one ⇒ none)
#   R5  (AC7, PIN failed) exit 2 ⇒ the ERROR line, also on stderr; exit 7 ⇒ `budget record failed (7): …`; exit 0
#   C1  (AC10) LOOMWRIGHT_RUN_ID set ⇒ decision=start and no call; configured=no or the switch ⇒ start, no line
#   C2  (AC11) a requirement with four Touches ⇒ fit --estimate auto --kind launch-pad --size M; none ⇒ --estimate 0
#   C3  (AC12) exit 10 attended ⇒ decision=ask with reason / resume_at / binding / hint; --cant-ask or
#       LOOMWRIGHT_UNATTENDED ⇒ decision=defer
#   C4  (AC14) drain-round: the PR's changedFiles ⇒ the size bucket, the /review-pr hint; unreadable ⇒ --estimate 0
#   C5  (AC13) exit 20 ⇒ start with the pinned unknown line; exit 2 ⇒ the ERROR line (stdout and stderr), then it
echo "-- UB2. usage budget B: automate-budget.sh record and check"

P19_SEAMS="$(bash "$HERE/adapters/usage-budget.sh" seams)"
p19_seam() { printf '%s\n' "$P19_SEAMS" | sed -n "s/^$1=//p"; }
P19_CK_VAR="$(p19_seam env_checkout)"; P19_REL="$(p19_seam budget_rel)"
P19_SW_VAR="$(p19_seam env_switch)"; P19_WD_VAR="$(p19_seam env_watchdog)"
P19_CK="$WORK/p19-checkout"; mkdir -p "$P19_CK/$(dirname "$P19_REL")"; : > "$P19_CK/$P19_REL"
P19_POLICY="$HERE/automate-budget.sh"
P19_REQ=.supervisor/requirements/p19/a.md
P19_PR=https://github.com/acme/widgets/pull/7
P19_NODE='#!/usr/bin/env bash
S="${P19_STATE:?}"; shift
printf "budget %s\n" "$*" >> "$S/argv.log"
pop() { local f="$S/$1" v; [ -s "$f" ] || { echo "$2"; return; }; v="$(head -n 1 "$f")"
  if [ "$(grep -c . "$f")" -gt 1 ]; then tail -n +2 "$f" > "$f.t"; mv "$f.t" "$f"; fi; echo "$v"; }
case "$1" in
  record) rc="$(pop record 0)"
    case "$rc" in 0) echo "{\"v\":1,\"ok\":true}" ;; 2) echo "budget: bad --kind" >&2 ;; 7) echo "TypeError: boom" >&2 ;;
      hang) sleep 30; rc=0 ;;   # fixed-sleep-ok: the stub CLI hanging IS the fixture (the adapter watchdog kills it), not a wait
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

# p19_case — a scratch checkout with an origin remote, a requirement of four Touches files (size M), a run file,
# the node stub and a seams file turning the budget on against the stub checkout (LOOMWRIGHT_RUN_ID and
# LOOMWRIGHT_UNATTENDED unset); P19_ST is the stub's state dir, P19_SF the seams file
p19_case() {
  new_scratch "$FIX/pick-current-set-then-picked" || return 1
  P19_ST="$CASE_DIR/p19-state"; mkdir -p "$P19_ST" "$CASE_ROOT/.supervisor/requirements/p19"; : > "$P19_ST/argv.log"
  printf '# a\n\n## Touches\nx/a1.sh\nx/a2.sh\nx/a3.sh\nx/a4.sh\n' > "$CASE_ROOT/$P19_REQ"
  printf '# Automate Run: p19 budget\n## Status: running\n## Queue\n- [ ] %s\n## Progress\n- 2026-12-05T00:00:00Z run created\n' "$P19_REQ" > "$CASE_RF"
  git -C "$CASE_ROOT" remote add origin https://github.com/acme/widgets.git >/dev/null 2>&1 || return 1
  printf '%s' "$P19_NODE" > "$CASE_BIN/node"; chmod +x "$CASE_BIN/node"
  P19_SF="$CASE_DIR/seams.p19"
  printf '%s\n' "$P19_SW_VAR=" "$P19_CK_VAR=$P19_CK" "$P19_WD_VAR=2" "P19_STATE=$P19_ST" TZ=UTC \
    LOOMWRIGHT_RUN_ID= LOOMWRIGHT_UNATTENDED= > "$P19_SF"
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
  printf '%s\n' "$P19_CK_VAR=" "LOOMWRIGHT_CLAUDE_SETTINGS=$CASE_DIR/no-settings.json" >> "$P19_SF"
  o="$(p19_ab record --kind automate-item --session s1 --ok true --run-file "$CASE_RF" --tag t)"
  [ "$o" = outcome=off ] && [ ! -s "$P19_ST/argv.log" ] && [ ! -s "$CASE_DIR/p19.err" ] \
    || { LEG_MSG="configured=no: '$(tr '\n' '|' <<<"$o")'"; return 1; }
  p19_case || { LEG_MSG="scratch"; return 1; }
  printf '%s\n' "$P19_SW_VAR=off" >> "$P19_SF"
  o="$(p19_ab record --kind automate-item --session s1 --ok true)"
  [ "$o" = outcome=off ] && [ ! -s "$P19_ST/argv.log" ] || { LEG_MSG="switch off: '$(tr '\n' '|' <<<"$o")'"; return 1; }
}
# R4 — skipped: no runnable CLI, the watchdog; one line per run
leg_p19_skipped() {
  local o
  p19_case || { LEG_MSG="scratch"; return 1; }
  mkdir -p "$CASE_DIR/empty-ck"; printf '%s\n' "$P19_CK_VAR=$CASE_DIR/empty-ck" >> "$P19_SF"
  o="$(p19_ab record --kind drain-round --session s1 --ok true --run-file "$CASE_RF")"
  p19_has outcome=skipped "$o" && p19_progress "budget record skipped (no_cli: the budget CLI is not a regular file)" "$o" \
    || { LEG_MSG="no cli: '$(tr '\n' '|' <<<"$o")'"; return 1; }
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
  echo 10 > "$P19_ST/fit"; printf '%s\n' "$P19_CK_VAR=" "LOOMWRIGHT_CLAUDE_SETTINGS=$CASE_DIR/no-settings.json" >> "$P19_SF"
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
  [ "$o" = "$(printf 'decision=start\nline=budget: unknown (stale reading; source=env) — fail-open, starting 1')" ] \
    || { LEG_MSG="exit 20: '$(tr '\n' '|' <<<"$o")'"; return 1; }
  echo 2 > "$P19_ST/fit"
  o="$(p19_ab check --kind launch-pad --requirement "$P19_REQ")"
  [ "$o" = "$(printf 'decision=start\nline=%s\nline=budget: unknown (exit 2: budget: --estimate must be a number; source=env) — fail-open, starting 1' "$err")" ] \
    && grep -qxF -- "$err" "$CASE_DIR/p19.err" \
    || { LEG_MSG="exit 2: '$(tr '\n' '|' <<<"$o")' err '$(cat "$CASE_DIR/p19.err")'"; return 1; }
}

LEG_MSG=""; if leg_p19_recorded; then ok "UB2-R1 (AC1, AC9): record exit 0 ⇒ outcome=recorded, the argv in order (--repo from origin, one copy per session, --ok last), the recorded line with its tag, no skipped line"; else no "UB2-R1: $LEG_MSG"; fi
LEG_MSG=""; if leg_p19_usage; then ok "UB2-R2 (AC1, AC5): --kind worker or another kind, a missing or bad --ok, an agent-* or malformed --session, a bad --files / --started ⇒ exit 2, no call"; else no "UB2-R2: $LEG_MSG"; fi
LEG_MSG=""; if leg_p19_off; then ok "UB2-R3 (AC7, AC8): configured=no or the kill switch ⇒ outcome=off, no record call, no line"; else no "UB2-R3: $LEG_MSG"; fi
LEG_MSG=""; if leg_p19_skipped; then ok "UB2-R4 (AC7): no runnable CLI or the watchdog ⇒ the skipped line, once per run"; else no "UB2-R4: $LEG_MSG"; fi
LEG_MSG=""; if leg_p19_error_failed; then ok "UB2-R5 (AC7): record exit 2 ⇒ the ERROR line on stdout and stderr; exit 7 ⇒ budget record failed (7); exit 0 both times"; else no "UB2-R5: $LEG_MSG"; fi
LEG_MSG=""; if leg_p19_check_nocall; then ok "UB2-C1 (AC10): LOOMWRIGHT_RUN_ID, configured=no or the switch ⇒ decision=start, no fit call, no line"; else no "UB2-C1: $LEG_MSG"; fi
LEG_MSG=""; if leg_p19_check_size; then ok "UB2-C2 (AC11): four Touches ⇒ fit --estimate auto --kind launch-pad --size M; no requirement ⇒ fit --estimate 0"; else no "UB2-C2: $LEG_MSG"; fi
LEG_MSG=""; if leg_p19_check_nofit; then ok "UB2-C3 (AC12): exit 10 attended ⇒ decision=ask with reason, resume_at, binding, hint; --cant-ask or LOOMWRIGHT_UNATTENDED ⇒ decision=defer"; else no "UB2-C3: $LEG_MSG"; fi
LEG_MSG=""; if leg_p19_check_pr; then ok "UB2-C4 (AC14): changedFiles 12 ⇒ --size L and the /review-pr hint; an unreadable PR ⇒ fit --estimate 0"; else no "UB2-C4: $LEG_MSG"; fi
LEG_MSG=""; if leg_p19_check_unknown; then ok "UB2-C5 (AC13): exit 20 ⇒ start with the pinned unknown line; exit 2 ⇒ the ERROR line (stdout and stderr), then the unknown line"; else no "UB2-C5: $LEG_MSG"; fi
