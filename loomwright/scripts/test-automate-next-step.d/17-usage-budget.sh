# test-automate-next-step.d/17-usage-budget.sh — part of test-automate-next-step.sh (TNS_PARTS / TNS_GROUPS / its
# `pg_want 17-usage-budget` line): usage budget A — the start-boundary policy (automate-budget.sh) and the driver's
# `budget` step before `picked`. Sourced by the runner (its setup, helpers and counters); run directly — e.g. by
# run-pin-mutations.sh — it re-enters the runner for this part alone.
if [ "${BASH_SOURCE[0]}" = "$0" ]; then
  exec "${BASH:-bash}" "$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)/test-automate-next-step.sh" --part 17-usage-budget
fi
#
# GOLDENS STAY BYTE-IDENTICAL BY ONE RULE — the new line is asserted explicitly, never written into a fixture: the
# runner's shared setup turns the budget OFF for every part (the kill switch, its NAME read from the shim's `seams`
# as env_switch — so no part reaches a budget command from the developer's env), and a golden case whose PICK
# reaches the `budget` step (reconcile-closeout-merged) writes the per-run `budget: off (…)` line, which the runner's
# golden_budget_line asserts — exactly one, directly before `picked` — and drops before the byte comparison. This
# part alone turns the switch back on (an empty seam value unsets it) for its own calls, with a stub command.
# THE STUB: every setting NAME (the budget command's env_cmd, the switch's env_switch, the watchdog's env_watchdog)
# comes from the core reader's `usage-budget.sh seams`, so this file spells none of them. The budget command is a
# bash stub (P17_CMD, named by env_cmd in the case's seams file — no `node` stub, no stub checkout) that answers as
# the documented command protocol from a state dir (P17_STATE: `est`, `fit`, `plan` — one exit code per line,
# consumed one a call, the last one kept; `hang` sleeps past the watchdog) and logs every argv as `budget <argv>` to
# argv.log — the capture log. The reader runs it with the argv directly, so the stub reads `$1` as the command.
# LEGS (each names its acceptance criterion; PIN turns red under the brief's Pin mutations rows):
#   U1    (AC7, AC9) fits ⇒ estimate --kind automate-item --size M --repo <o/r>, fit --estimate 0.8; the pinned
#         estimate line, then picked
#   U2    (AC10, AC12, AC23, PIN budget_deferred) does-not-fit ⇒ the budget-deferred park: no picked line, the
#         pinned park message (resumeAt in TZ=UTC), the lock released, `budget plan` argv; current-set accepts the
#         new pause_reason (the writer's CURRENT_PAUSE_ENUM);
#         `## Current` carries `- budget_resume_at: <resumeAt> | binding: <binding>` right after pause_reason
#   U3    (AC14) the deferred run resumed with the stub flipped to 0 (the stub's clock is past resumeAt) ⇒ fit is
#         asked again and the first Queue item is picked; picked's current-set removes the budget_resume_at line
#   U4    (AC15, PIN fail-open, starting 1) exit 20, a crash code, the watchdog ⇒ the pinned unknown line,
#         the session-log row, picked
#   U15   no budget source configured (env_cmd set empty: no command) ⇒ the kill switch's form: no call, ONE
#         `budget: off (no budget source configured)` line per run, picked; a 3-item wave starts all 3
#   U5    (AC16) exit 2 ⇒ the ERROR line on ## Progress and stderr, the error row, picked
#   U14   (AC6, AC10, AC16) a free-text reason holding ` verdict=fits … reason=…` cannot flip the verdict: exit 10
#         still parks, exit 2 still writes the ERROR line
#   U6    (AC8) a Touches-unknown item ⇒ no estimate call, `fit --estimate 0`: 10 ⇒ deferred, 0 ⇒ unknown, starting 1
#   U7    (AC5) the switch off ⇒ no budget call, ONE `budget: off (…)` line per run, picked
#   U8    (AC13, PIN ns_lane) inside a lane (.supervisor/lane.json) ⇒ no call and no budget line, picked
#   U9    (AC11, PIN break) the wave: 3 planned, fit answers 0, 0, 10 ⇒ start=2 and plan --queued names the third;
#         unknown on the first ⇒ start=1; --max caps the prefix
#   U10   (AC6) empty reader output ⇒ unknown, reason empty_output, start=1 (a policy copy beside a silent reader)
#   U13   (AC12, AC16) the policy's other branches: an estimate's exit 2, a failing `budget plan`, no origin
#         remote (no estimate); a later item's unknown, error or missing estimate ⇒ at most ONE lane (start=1
#         even after two items fit) and one budget_check row for that answer
#   U11   (AC13, AC29(c), PIN then NEXT=plan;) a fresh-phase item: PICK's one fit (0), the stub then answering 10 —
#         the Launch Pad, Supervisor and drain phases all still run and no `budget` argv is logged after `picked`
echo "-- UB. usage budget A: the start-boundary check before picked"

P17_SEAMS="$(bash "$HERE/usage-budget.sh" seams)"
p17_seam() { printf '%s\n' "$P17_SEAMS" | sed -n "s/^$1=//p"; }
P17_CMD_VAR="$(p17_seam env_cmd)"; P17_SW_VAR="$(p17_seam env_switch)"; P17_WD_VAR="$(p17_seam env_watchdog)"
if [ -z "$P17_CMD_VAR" ] || [ -z "$P17_SW_VAR" ] || [ -z "$P17_WD_VAR" ]; then
  no "UB: usage-budget.sh seams is incomplete (env_cmd / env_switch / env_watchdog) — cannot stub the budget command"
  P17_CMD_VAR=P17_NO_SEAM; P17_SW_VAR=P17_NO_SEAM; P17_WD_VAR=P17_NO_SEAM
fi
unset "$P17_CMD_VAR"   # a developer's own budget command never runs here; each case names the stub below
P17_A=.supervisor/requirements/p17/a.md; P17_B=.supervisor/requirements/p17/b.md; P17_C=.supervisor/requirements/p17/c.md
P17_STUB='#!/usr/bin/env bash
S="${P17_STATE:?}"
printf "budget %s\n" "$*" >> "$S/argv.log"
pop() { local f="$S/$1" v; [ -s "$f" ] || { echo "$2"; return; }; v="$(head -n 1 "$f")"
  if [ "$(grep -c . "$f")" -gt 1 ]; then tail -n +2 "$f" > "$f.t"; mv "$f.t" "$f"; fi; echo "$v"; }
case "$1" in
  estimate) rc="$(pop est 0)"
    case "$rc" in 0) echo "{\"v\":1,\"estimatePct\":0.8,\"confidence\":\"medium\",\"samples\":12}" ;;
      none) echo "{\"v\":1,\"estimatePct\":null,\"confidence\":\"none\",\"samples\":0}"; rc=0 ;; 2) echo "budget: bad --size" >&2 ;; esac
    exit "$rc" ;;
  fit) rc="$(pop fit 0)"
    case "$rc" in
      0) echo "{\"v\":1,\"verdict\":\"fits\",\"fitCount\":1,\"remainingTodayPct\":3.1,\"reason\":\"fits\"}" ;;
      10) why="daily cap reached"; [ -s "$S/why" ] && why="$(cat "$S/why")"
          echo "{\"v\":1,\"verdict\":\"does-not-fit\",\"fitCount\":0,\"binding\":\"daily_cap\",\"resumeAt\":\"2026-12-03T06:00:00.000Z\",\"remainingTodayPct\":0.2,\"reason\":\"$why\"}" ;;
      20) echo "{\"v\":1,\"verdict\":\"unknown\",\"reason\":\"stale reading\"}" ;;
      2) if [ -s "$S/why" ]; then cat "$S/why" >&2; else echo "budget: --estimate must be a number" >&2; fi ;;
      7) echo "TypeError: boom" >&2 ;;
      hang) sleep 30; rc=0 ;;   # fixed-sleep-ok: the stub command hanging IS the fixture (the reader watchdog kills it), not a wait
    esac
    exit "$rc" ;;
  plan) rc="$(pop plan 0)"; echo "{\"v\":1,\"ok\":true}"; exit "$rc" ;;
esac
exit 2
'
P17_CMD="$WORK/p17-budget-cmd"; printf '%s' "$P17_STUB" > "$P17_CMD"; chmod +x "$P17_CMD"
P17_FITS_LINE='budget: estimate 0.8% (M, medium, 12 samples) — fits (remaining today 3.1%)'

# p17_case [touches 1|0] — a run of three Queue items (a, b, c; four Touches files each ⇒ size M, or none), an
# origin remote and a seams file turning the budget on against the stub command; P17_ST is the stub's state dir,
# P17_SF the seams file
p17_case() {
  local t="${1:-1}" n
  new_scratch "$FIX/pick-current-set-then-picked" || return 1
  P17_ST="$CASE_DIR/p17-state"; mkdir -p "$P17_ST" "$CASE_ROOT/.supervisor/requirements/p17"; : > "$P17_ST/argv.log"
  for n in a b c; do
    if [ "$t" = 1 ]; then printf '# %s\n\n## Touches\nx/%s1.sh\nx/%s2.sh\nx/%s3.sh\nx/%s4.sh\n' "$n" "$n" "$n" "$n" "$n"
    else printf '# %s\n\nno touches section\n' "$n"; fi > "$CASE_ROOT/.supervisor/requirements/p17/$n.md"
  done
  printf '# Automate Run: p17 budget\n## Status: running\n## Source\n- backlog p17\n## Run Config\n- mode: safe | limit: 5 | trust_unprotected: false\n## Queue\n- [ ] %s\n- [ ] %s\n- [ ] %s\n## Current\n- item: null | status: null | pr: null | branch: null\n- pause_reason: null\n\n## Progress\n- 2026-12-02T00:00:00Z run created\n' \
    "$P17_A" "$P17_B" "$P17_C" > "$CASE_RF"
  git -C "$CASE_ROOT" remote add origin https://github.com/acme/widgets.git >/dev/null 2>&1 || return 1
  printf '0\tpr list --state open *\t[]\n0\tpr list *\t[]\n0\tauth status*\t\n' >> "$CASE_GH"   # the trail gate reads clear
  P17_SF="$CASE_DIR/seams.p17"
  printf '%s\n' "$P17_SW_VAR=" "$P17_CMD_VAR=$P17_CMD" "$P17_WD_VAR=2" "P17_STATE=$P17_ST" TZ=UTC > "$P17_SF"
}
p17_pick() { # <driver> [args…] — `--start pick` under the case's seams
  local drv="$1"; shift
  p_seamed "$P17_SF" "$drv" --start pick --non-interactive --session-id "$P_SID" "$@"
}
p17_argv() { grep -c "^budget $1" "$P17_ST/argv.log"; }
p17_line() { grep -qE -- "^- [0-9TZ:-]+ $(printf '%s' "$1" | sed 's/[][\.*^$()+?{}|]/\\&/g')\$" "$CASE_RF"; }
p17_picked() { grep -qE "^- [0-9TZ:-]+ picked $1\$" "$CASE_RF"; }
p17_log_row() { # <verdict> — one budget_check row of that verdict in this session's log
  [ "$(jq -c --arg v "$1" 'select(.event == "budget_check" and .verdict == $v)' "$CASE_ROOT/.supervisor/logs/$P_SID.jsonl" 2>/dev/null | grep -c .)" = 1 ]
}

# U1 — fits
leg_p17_fits() {
  local drv="$1"
  p17_case || { LEG_MSG="scratch"; return 1; }
  p17_pick "$drv"
  [ "$NC_RC" = 0 ] && printf '%s' "$NC_OUT" | jq -e '.do == "spawn"' >/dev/null 2>&1 \
    && [ "$(cat "$P17_ST/argv.log")" = "$(printf 'budget estimate --kind automate-item --size M --repo acme/widgets\nbudget fit --estimate 0.8')" ] \
    && in_order "$CASE_RF" "$P17_FITS_LINE" "picked $P17_A" && p17_line "$P17_FITS_LINE" && p17_picked "$P17_A" \
    || { LEG_MSG="exit $NC_RC '${NC_OUT:0:160}' argv '$(tr '\n' '|' < "$P17_ST/argv.log")' ${NC_ERR:0:200} $(sed -n '/^## Progress/,$p' "$CASE_RF" | tr '\n' '|')"; return 1; }
}
# U2 + U3 — does-not-fit ⇒ the park; then the resume with the stub flipped
P17_PARK="budget: daily_cap — $P17_A and 2 more queued; resumes 2026-12-03 06:00 UTC — run /automate --resume $P_RUN then"
leg_p17_defer() {
  local drv="$1"
  p17_case || { LEG_MSG="scratch"; return 1; }
  echo 10 > "$P17_ST/fit"
  p17_pick "$drv"
  [ "$NC_RC" = 0 ] && printf '%s' "$NC_OUT" | jq -e --arg m "$P17_PARK" '.do == "park" and .step == "budget" and .pause_reason == "budget_deferred" and .message == $m' >/dev/null 2>&1 \
    && ! grep -q ' picked ' "$CASE_RF" && grep -qx '## Status: paused' "$CASE_RF" && grep -qxF -- '- pause_reason: budget_deferred' "$CASE_RF" \
    && grep -qxF -- '- item: null | status: null | pr: null | branch: null' "$CASE_RF" \
    && [ "$(awk '/^- pause_reason:/ { getline n; print n; exit }' "$CASE_RF")" = '- budget_resume_at: 2026-12-03T06:00:00.000Z | binding: daily_cap' ] \
    && p17_line "budget: estimate 0.8% (M, medium, 12 samples) — does not fit (remaining today 0.2%)" && p17_line "$P17_PARK" \
    && grep -q '^lock release' "$CASE_DIR/rec.log" \
    && grep -qxF "budget plan --run $P_RUN --queued $P17_A $P17_B $P17_C --reason budget: daily_cap, resumes 2026-12-03T06:00:00.000Z" "$P17_ST/argv.log" \
    || { LEG_MSG="deferred: exit $NC_RC '${NC_OUT:0:240}' ${NC_ERR:0:200} $(sed -n '/^## Current/,$p' "$CASE_RF" | tr '\n' '|')"; return 1; }
  # U3: the next day — the stub's clock is past resumeAt and it answers 0; --resume asks fit again, picks a
  echo 0 > "$P17_ST/fit"; : > "$P17_ST/argv.log"
  NC_OUT="$(in_case "$drv" "$P17_SF" bash "$drv" --resume "$CASE_ROOT/.supervisor/automate" --run "$P_RUN" --non-interactive --session-id "$P_SID" 2>"$CASE_DIR/nc.err")"; NC_RC=$?
  [ "$NC_RC" = 0 ] && [ "$(p17_argv 'fit --estimate 0.8')" = 1 ] && p17_picked "$P17_A" && [ "$(grep -c "$P17_FITS_LINE" "$CASE_RF")" = 1 ] \
    && ! grep -q '^- budget_resume_at: ' "$CASE_RF" \
    || { LEG_MSG="resume: exit $NC_RC '${NC_OUT:0:200}' $(head -c 300 "$CASE_DIR/nc.err") argv '$(tr '\n' '|' < "$P17_ST/argv.log")'"; return 1; }
}
# U4 + U5 — unknown answers and the exit-2 error: the one-unit rule
leg_p17_unknown() {
  local drv="$1" f want
  for f in 20 7 hang; do
    p17_case || { LEG_MSG="scratch"; return 1; }
    case "$f" in
      20) want="budget: unknown (stale reading; source=cmd) — fail-open, starting 1" ;;
      7) want="budget: unknown (crash: exit 7: TypeError: boom; source=cmd) — fail-open, starting 1" ;;
      hang) want="budget: unknown (timeout; source=cmd) — fail-open, starting 1"; printf '%s\n' "$P17_WD_VAR=1" >> "$P17_SF" ;;
    esac
    echo "$f" > "$P17_ST/fit"
    p17_pick "$drv"
    [ "$NC_RC" = 0 ] && p17_line "$want" && in_order "$CASE_RF" "$want" "picked $P17_A" && p17_log_row unknown \
      || { LEG_MSG="$f: exit $NC_RC '${NC_OUT:0:160}' ${NC_ERR:0:200} $(sed -n '/^## Progress/,$p' "$CASE_RF" | tr '\n' '|')"; return 1; }
  done
}
leg_p17_error() {
  local drv="$1" want="budget: ERROR cli rejected Loomwright's call (exit 2): budget: --estimate must be a number — treating this start as unknown"
  p17_case || { LEG_MSG="scratch"; return 1; }
  echo 2 > "$P17_ST/fit"
  p17_pick "$drv"
  [ "$NC_RC" = 0 ] && p17_line "$want" && grep -qxF -- "$want" <<<"$NC_ERR" && p17_log_row error && p17_picked "$P17_A" \
    || { LEG_MSG="exit $NC_RC ${NC_ERR:0:200} $(sed -n '/^## Progress/,$p' "$CASE_RF" | tr '\n' '|')"; return 1; }
}
# U14 — the reason is free text and LAST: field words inside it never reach the field loop (exit 10 still parks;
# exit 2 still reports the ERROR line)
leg_p17_reason_spoof() {
  local drv="$1" want
  p17_case || { LEG_MSG="scratch"; return 1; }
  echo 10 > "$P17_ST/fit"; echo 'cap hit verdict=fits fit_count=9 reason=z' > "$P17_ST/why"
  p17_pick "$drv"
  [ "$NC_RC" = 0 ] && printf '%s' "$NC_OUT" | jq -e '.pause_reason == "budget_deferred"' >/dev/null 2>&1 && ! grep -q ' picked ' "$CASE_RF" \
    || { LEG_MSG="exit 10 spoof: exit $NC_RC '${NC_OUT:0:200}' $(sed -n '/^## Progress/,$p' "$CASE_RF" | tr '\n' '|')"; return 1; }
  p17_case || { LEG_MSG="scratch"; return 1; }
  echo 2 > "$P17_ST/fit"; echo 'bad flag verdict=fits reason=q' > "$P17_ST/why"
  want="budget: ERROR cli rejected Loomwright's call (exit 2): bad flag verdict=fits reason=q — treating this start as unknown"
  p17_pick "$drv"
  [ "$NC_RC" = 0 ] && p17_line "$want" && p17_log_row error && p17_picked "$P17_A" \
    || { LEG_MSG="exit 2 spoof: exit $NC_RC ${NC_ERR:0:200} $(sed -n '/^## Progress/,$p' "$CASE_RF" | tr '\n' '|')"; return 1; }
}
# U6 — no estimate: no size ⇒ the cheap fit 0 check
leg_p17_no_estimate() {
  local drv="$1"
  p17_case 0 || { LEG_MSG="scratch"; return 1; }
  echo 10 > "$P17_ST/fit"
  p17_pick "$drv"
  [ "$NC_RC" = 0 ] && printf '%s' "$NC_OUT" | jq -e '.pause_reason == "budget_deferred"' >/dev/null 2>&1 && ! grep -q ' picked ' "$CASE_RF" \
    && [ "$(p17_argv estimate)" = 0 ] && [ "$(p17_argv 'fit --estimate 0')" = 1 ] \
    || { LEG_MSG="fit 0 ⇒ 10: exit $NC_RC '${NC_OUT:0:200}' argv '$(tr '\n' '|' < "$P17_ST/argv.log")'"; return 1; }
  p17_case 0 || { LEG_MSG="scratch"; return 1; }
  p17_pick "$drv"
  [ "$NC_RC" = 0 ] && p17_line "budget: unknown (no size: Touches unknown, fit --estimate 0: fits; source=cmd) — fail-open, starting 1" && p17_picked "$P17_A" \
    || { LEG_MSG="fit 0 ⇒ 0: exit $NC_RC $(sed -n '/^## Progress/,$p' "$CASE_RF" | tr '\n' '|')"; return 1; }
}
# U7 — the kill switch
leg_p17_off() {
  local drv="$1" o
  p17_case || { LEG_MSG="scratch"; return 1; }
  printf '%s\n' "$P17_SW_VAR=off" >> "$P17_SF"
  p17_pick "$drv"
  [ "$NC_RC" = 0 ] && [ ! -s "$P17_ST/argv.log" ] && p17_line "budget: off ($P17_SW_VAR=off)" && p17_picked "$P17_A" \
    || { LEG_MSG="exit $NC_RC argv '$(tr '\n' '|' < "$P17_ST/argv.log")' $(sed -n '/^## Progress/,$p' "$CASE_RF" | tr '\n' '|')"; return 1; }
  # one line per run: a second boundary of the same run writes none
  o="$(in_case "$drv" "$P17_SF" bash "$HERE/automate-budget.sh" fit --run-file "$CASE_RF" --run-id "$P_RUN" --write -- "$P17_B")"
  [ "$(grep -c "budget: off (" "$CASE_RF")" = 1 ] && grep -qx 'start=1' <<<"$o" && [ ! -s "$P17_ST/argv.log" ] \
    || { LEG_MSG="second boundary: '$o' $(grep -c 'budget: off (' "$CASE_RF") off lines"; return 1; }
}
# U15 — no budget source configured: off, not unknown (a user who never installed one is never throttled)
leg_p17_no_source() {
  local drv="$1" o line="budget: off (no budget source configured)"
  p17_case || { LEG_MSG="scratch"; return 1; }
  printf '%s\n' "$P17_CMD_VAR=" >> "$P17_SF"
  p17_pick "$drv"
  [ "$NC_RC" = 0 ] && [ ! -s "$P17_ST/argv.log" ] && p17_line "$line" && p17_picked "$P17_A" \
    && ! grep -q 'fail-open' "$CASE_RF" && ! p17_log_row unknown \
    || { LEG_MSG="pick: exit $NC_RC argv '$(tr '\n' '|' < "$P17_ST/argv.log")' $(sed -n '/^## Progress/,$p' "$CASE_RF" | tr '\n' '|')"; return 1; }
  # the wave: every planned lane starts, and the run already carries its one line
  o="$(p17_wave --max 3 -- "$P17_A" "$P17_B" "$P17_C")"
  grep -qx 'start=3' <<<"$o" && grep -qx 'verdict=off' <<<"$o" && [ "$(grep -cF "$line" "$CASE_RF")" = 1 ] && [ ! -s "$P17_ST/argv.log" ] \
    || { LEG_MSG="wave: '$(tr '\n' '|' <<<"$o")' $(grep -cF "$line" "$CASE_RF") off lines"; return 1; }
}
# U8 — a lane's PICK
leg_p17_lane() {
  local drv="$1"
  p17_case || { LEG_MSG="scratch"; return 1; }
  printf '{"parent_run_id":"automate-parent","parallel":1}\n' > "$CASE_ROOT/.supervisor/lane.json"
  echo 10 > "$P17_ST/fit"
  p17_pick "$drv"
  [ "$NC_RC" = 0 ] && [ ! -s "$P17_ST/argv.log" ] && ! grep -q ' budget: ' "$CASE_RF" && p17_picked "$P17_A" \
    || { LEG_MSG="exit $NC_RC '${NC_OUT:0:200}' ${NC_ERR:0:200} argv '$(tr '\n' '|' < "$P17_ST/argv.log")'"; return 1; }
}
# U9 — the wave's prefix (the policy as the coordinator calls it, --write)
p17_wave() { in_case "$DRIVER" "$P17_SF" bash "$P17_POLICY" fit --run-file "$CASE_RF" --run-id "$P_RUN" --session-log "$CASE_DIR/wave.jsonl" --write "$@"; }
leg_p17_wave() {
  local o
  p17_case || { LEG_MSG="scratch"; return 1; }
  printf '0\n0\n10\n' > "$P17_ST/fit"
  o="$(p17_wave --max 3 -- "$P17_A" "$P17_B" "$P17_C")"
  grep -qx 'start=2' <<<"$o" && grep -qx 'verdict=does-not-fit' <<<"$o" && ! grep -q '^park=' <<<"$o" \
    && [ "$(p17_argv fit)" = 3 ] && grep -qxF 'budget fit --estimate 2.4' "$P17_ST/argv.log" \
    && grep -qxF "budget plan --run $P_RUN --queued $P17_C --reason budget: daily_cap, resumes 2026-12-03T06:00:00.000Z" "$P17_ST/argv.log" \
    && p17_line "budget: daily_cap — $P17_C and 0 more queued; resumes 2026-12-03 06:00 UTC" \
    && p17_line "budget: estimate 0.8% (M, medium, 12 samples) for $P17_B — fits (remaining today 3.1%)" \
    || { LEG_MSG="fitCount 2: '$(tr '\n' '|' <<<"$o")' argv '$(tr '\n' '|' < "$P17_ST/argv.log")'"; return 1; }
  p17_case || { LEG_MSG="scratch"; return 1; }
  echo 20 > "$P17_ST/fit"
  o="$(p17_wave --max 3 -- "$P17_A" "$P17_B" "$P17_C")"
  grep -qx 'start=1' <<<"$o" && [ "$(p17_argv fit)" = 1 ] && p17_line "budget: unknown (stale reading; source=cmd) — fail-open, starting 1" \
    && [ "$(jq -c 'select(.event == "budget_check" and .verdict == "unknown")' "$CASE_DIR/wave.jsonl" | grep -c .)" = 1 ] \
    || { LEG_MSG="unknown wave: '$(tr '\n' '|' <<<"$o")'"; return 1; }
  p17_case || { LEG_MSG="scratch"; return 1; }
  o="$(p17_wave --max 2 -- "$P17_A" "$P17_B" "$P17_C")"
  grep -qx 'start=2' <<<"$o" && grep -qx 'verdict=fits' <<<"$o" && [ "$(p17_argv fit)" = 2 ] \
    || { LEG_MSG="--max 2: '$(tr '\n' '|' <<<"$o")'"; return 1; }
}
# U13 — the policy's other branches: an estimate's exit 2, a failing `budget plan`, no origin remote, a later
# item's unknown answer
leg_p17_branches() {
  local o
  p17_case || { LEG_MSG="scratch"; return 1; }
  echo 2 > "$P17_ST/est"
  o="$(p17_wave -- "$P17_A" 2>"$CASE_DIR/p17.err")"
  grep -qx 'start=1' <<<"$o" && grep -qx 'verdict=error' <<<"$o" && [ "$(p17_argv fit)" = 0 ] \
    && p17_line "budget: ERROR cli rejected Loomwright's call (exit 2): budget: bad --size — treating this start as unknown" \
    && grep -qF "budget: bad --size" "$CASE_DIR/p17.err" \
    || { LEG_MSG="estimate exit 2: '$(tr '\n' '|' <<<"$o")'"; return 1; }
  p17_case || { LEG_MSG="scratch"; return 1; }
  echo 10 > "$P17_ST/fit"; echo 1 > "$P17_ST/plan"
  o="$(p17_wave -- "$P17_A")"
  grep -qx 'start=0' <<<"$o" && p17_line "budget plan failed (1)" && [ "$(p17_argv plan)" = 1 ] \
    || { LEG_MSG="plan exit 1: '$(tr '\n' '|' <<<"$o")'"; return 1; }
  p17_case || { LEG_MSG="scratch"; return 1; }
  git -C "$CASE_ROOT" remote remove origin >/dev/null 2>&1
  o="$(p17_wave -- "$P17_A")"
  grep -qx 'start=1' <<<"$o" && [ "$(p17_argv estimate)" = 0 ] && grep -qxF 'budget fit --estimate 0' "$P17_ST/argv.log" \
    && p17_line "budget: unknown (no repo: no origin remote, fit --estimate 0: fits; source=cmd) — fail-open, starting 1" \
    || { LEG_MSG="no origin: '$(tr '\n' '|' <<<"$o")' argv '$(tr '\n' '|' < "$P17_ST/argv.log")'"; return 1; }
  p17_case || { LEG_MSG="scratch"; return 1; }
  printf '0\n20\n' > "$P17_ST/fit"
  o="$(p17_wave --max 3 -- "$P17_A" "$P17_B" "$P17_C")"
  grep -qx 'start=1' <<<"$o" && grep -qx 'verdict=unknown' <<<"$o" && [ "$(p17_argv fit)" = 2 ] \
    && p17_line "budget: unknown for $P17_B (stale reading; source=cmd) — at most one lane, starting 1" && [ "$(p17_argv plan)" = 0 ] \
    || { LEG_MSG="later unknown: '$(tr '\n' '|' <<<"$o")'"; return 1; }
  # two items fit, the third answers unknown / error / has no estimate ⇒ ONE lane, never the fitted prefix of 2,
  # and exactly one budget_check row for that answer
  p17_case || { LEG_MSG="scratch"; return 1; }
  printf '0\n0\n20\n' > "$P17_ST/fit"
  o="$(p17_wave --max 3 -- "$P17_A" "$P17_B" "$P17_C")"
  grep -qx 'start=1' <<<"$o" && grep -qx 'verdict=unknown' <<<"$o" && [ "$(p17_argv fit)" = 3 ] \
    && p17_line "budget: unknown for $P17_C (stale reading; source=cmd) — at most one lane, starting 1" \
    && [ "$(jq -c 'select(.event == "budget_check" and .verdict == "unknown")' "$CASE_DIR/wave.jsonl" | grep -c .)" = 1 ] \
    || { LEG_MSG="third unknown after two fit: '$(tr '\n' '|' <<<"$o")'"; return 1; }
  p17_case || { LEG_MSG="scratch"; return 1; }
  printf '0\n0\n2\n' > "$P17_ST/fit"
  o="$(p17_wave --max 3 -- "$P17_A" "$P17_B" "$P17_C" 2>/dev/null)"
  grep -qx 'start=1' <<<"$o" && grep -qx 'verdict=error' <<<"$o" \
    && [ "$(jq -c 'select(.event == "budget_check" and .verdict == "error")' "$CASE_DIR/wave.jsonl" | grep -c .)" = 1 ] \
    || { LEG_MSG="third error after two fit: '$(tr '\n' '|' <<<"$o")'"; return 1; }
  p17_case || { LEG_MSG="scratch"; return 1; }
  printf '0\n0\nnone\n' > "$P17_ST/est"
  o="$(p17_wave --max 3 -- "$P17_A" "$P17_B" "$P17_C")"
  grep -qx 'start=1' <<<"$o" && grep -qx 'verdict=unknown' <<<"$o" && [ "$(p17_argv fit)" = 2 ] \
    && p17_line "budget: no estimate for $P17_C (no estimate: confidence none) — at most one lane, starting 1" \
    && [ "$(jq -c 'select(.event == "budget_check" and .verdict == "unknown")' "$CASE_DIR/wave.jsonl" | grep -c .)" = 1 ] \
    || { LEG_MSG="third no-estimate after two fit: '$(tr '\n' '|' <<<"$o")'"; return 1; }
}
# U10 — empty reader output (a policy copy beside a reader that answers nothing)
leg_p17_empty() {
  local d="$WORK/p17-silent" o
  rm -rf "$d"; mkdir -p "$d"
  cp "$P17_POLICY" "$d/automate-budget.sh"
  printf '#!/usr/bin/env bash\n[ "${1:-}" = seams ] && exec bash %q seams\nexit 0\n' "$HERE/usage-budget.sh" > "$d/usage-budget.sh"
  printf '#!/usr/bin/env bash\nexec bash %q "$@"\n' "$HERE/automate-helpers.sh" > "$d/automate-helpers.sh"
  p17_case || { LEG_MSG="scratch"; return 1; }
  o="$(in_case "$DRIVER" "$P17_SF" bash "$d/automate-budget.sh" fit --run-file "$CASE_RF" --run-id "$P_RUN" -- "$P17_A")"
  grep -qx 'start=1' <<<"$o" && grep -qx 'verdict=unknown' <<<"$o" && grep -qE '^progress=[0-9TZ:-]+ budget: unknown \(empty_output; source=none\) — fail-open, starting 1$' <<<"$o" \
    && grep -qF '"reason":"empty_output"' <<<"$o" \
    || { LEG_MSG="'$(tr '\n' '|' <<<"$o")'"; return 1; }
}
# U11 — running steps never ask: the fresh walk with PICK's fit answering 0 and every later fit 10
leg_p17_running() {
  local drv="$1" r0 n0
  r0="$(cat "$R_SEAMS")"
  [ -z "$r0" ] || { LEG_MSG="the shared seams file is not empty"; return 1; }
  P17_ST="$WORK/p17-walk"; rm -rf "$P17_ST"; mkdir -p "$P17_ST"; : > "$P17_ST/argv.log"; printf '0\n10\n' > "$P17_ST/fit"
  # the walk's own case (leg_fresh_walk builds it): the shared seams file names the stub command for its calls
  printf '%s\n' "$P17_SW_VAR=" "$P17_CMD_VAR=$P17_CMD" "P17_STATE=$P17_ST" TZ=UTC > "$R_SEAMS"
  leg_fresh_walk "$drv"; n0=$?
  : > "$R_SEAMS"
  [ "$n0" = 0 ] || return 1
  [ "$(p17_argv fit)" = 1 ] && grep -q 'fail-open, starting 1\| — fits (' "$CASE_RF" \
    || { LEG_MSG="argv after the walk: '$(tr '\n' '|' < "$P17_ST/argv.log")'"; return 1; }
}

P17_POLICY="$HERE/automate-budget.sh"
LEG_MSG=""; if leg_p17_fits "$DRIVER"; then ok "UB-U1 (AC7, AC9): fits ⇒ estimate --kind automate-item --size M --repo acme/widgets, fit --estimate 0.8; the pinned estimate line before picked"; else no "UB-U1: $LEG_MSG"; fi
LEG_MSG=""; if leg_p17_defer "$DRIVER"; then ok "UB-U2/U3 (AC10, AC12, AC14): does-not-fit ⇒ the budget_deferred park (no picked line, the pinned message, lock released, budget plan argv); --resume with the stub flipped asks fit again and picks the first Queue item"; else no "UB-U2/U3: $LEG_MSG"; fi
LEG_MSG=""; if leg_p17_unknown "$DRIVER"; then ok "UB-U4 (AC15): exit 20 / crash / watchdog ⇒ the pinned fail-open line, one budget_check unknown row, picked"; else no "UB-U4: $LEG_MSG"; fi
LEG_MSG=""; if leg_p17_no_source "$DRIVER"; then ok "UB-U15: no budget source configured ⇒ no budget call, ONE budget: off (no budget source configured) line per run, picked; a 3-item wave starts 3"; else no "UB-U15: $LEG_MSG"; fi
LEG_MSG=""; if leg_p17_error "$DRIVER"; then ok "UB-U5 (AC16): exit 2 ⇒ the ERROR line on ## Progress and stderr, one error row, picked"; else no "UB-U5: $LEG_MSG"; fi
LEG_MSG=""; if leg_p17_reason_spoof "$DRIVER"; then ok "UB-U14 (AC6, AC10, AC16): a reason holding ' verdict=fits … reason=' — exit 10 still parks budget_deferred, exit 2 still writes the ERROR line"; else no "UB-U14: $LEG_MSG"; fi
LEG_MSG=""; if leg_p17_no_estimate "$DRIVER"; then ok "UB-U6 (AC8): Touches unknown ⇒ no estimate call; fit --estimate 0 answering 10 defers, 0 starts one"; else no "UB-U6: $LEG_MSG"; fi
LEG_MSG=""; if leg_p17_off "$DRIVER"; then ok "UB-U7 (AC5): the switch off ⇒ no budget call, ONE budget: off line per run, picked"; else no "UB-U7: $LEG_MSG"; fi
LEG_MSG=""; if leg_p17_lane "$DRIVER"; then ok "UB-U8 (AC13): inside a lane ⇒ no budget call and no budget line, picked"; else no "UB-U8: $LEG_MSG"; fi
LEG_MSG=""; if leg_p17_wave; then ok "UB-U9 (AC11): the wave — fit 0, 0, 10 ⇒ start=2, plan --queued names the third; unknown first ⇒ start=1; --max caps the prefix"; else no "UB-U9: $LEG_MSG"; fi
LEG_MSG=""; if leg_p17_branches; then ok "UB-U13 (AC12, AC16): an estimate's exit 2 ⇒ the ERROR line, no fit; budget plan failing ⇒ budget plan failed (1); no origin ⇒ no estimate, fit --estimate 0; a later item's unknown, error or missing estimate ⇒ at most one lane plus its budget_check row"; else no "UB-U13: $LEG_MSG"; fi
LEG_MSG=""; if leg_p17_empty; then ok "UB-U10 (AC6): empty reader output ⇒ unknown (empty_output), start=1"; else no "UB-U10: $LEG_MSG"; fi
LEG_MSG=""; if leg_p17_running "$DRIVER"; then ok "UB-U11 (AC13, AC29(c)): PICK's one fit, then the stub answering 10 — every fresh phase still runs and no budget argv follows picked"; else no "UB-U11: $LEG_MSG"; fi
# AC23 (writer): current-set accepts the new pause_reason, run-level form
p17_case && in_case "$DRIVER" "$P17_SF" bash "$H" current-set "$CASE_RF" --pause-reason budget_deferred >/dev/null 2>&1 \
  && grep -qxF -- '- pause_reason: budget_deferred' "$CASE_RF" && ok "UB-U12 (AC23): current-set --pause-reason budget_deferred is accepted (CURRENT_PAUSE_ENUM)" \
  || no "UB-U12: current-set refused budget_deferred"
