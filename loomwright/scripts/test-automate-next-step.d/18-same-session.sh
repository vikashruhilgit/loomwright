# test-automate-next-step.d/18-same-session.sh — part of test-automate-next-step.sh (TNS_PARTS / TNS_GROUPS / its
# `pg_want 18-same-session` line): one item per coordinator session — the driver's `same_session` stop at PICK and its
# `--same-session` override. Sourced by the runner (its setup, helpers and counters); run directly — e.g. by
# run-pin-mutations.sh — it re-enters the runner for this part alone.
if [ "${BASH_SOURCE[0]}" = "$0" ]; then
  exec "${BASH:-bash}" "$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)/test-automate-next-step.sh" --part 18-same-session
fi
#
# THE FIXTURE: p18_case writes a three-item sequential run (A, B, C) whose item A was picked, driven by the coordinator
# session P_SID (its `session_id P_SID (A) phase=driver` line, plus a Launch Pad phase line of another session that must
# never count) and closed (`- [x] A`, ## Current done / awaiting_go). Every call runs the driver's default fresh phases
# (NS_FRESH=1, a `claude` stub for phase-check) with the recording lock stub, and a "proceeds" call stops after `picked`
# (NEXT_STEP_UNTIL=picked), so no phase is spawned.
# LEGS (each names its acceptance criterion; the brief's Pin mutations rows turn them red):
#   SS1  (AC1, AC4) same session ⇒ done / stopped same_session at step pick, the message naming a new session,
#        /automate --resume and --same-session; .supervisor/ byte-unchanged (no sidecar), no `lock acquire`, no picked
#   SS2  (AC4b) a human-merged open item closed out by THIS call's RECONCILE (reconcile-closeout-merged, P's driver line
#        naming P_SID) ⇒ same_session at step budget: the close-out's lines stand, no new picked line, ## Current still
#        names the closed item (awaiting_go), ## Status paused, the lock released, no budget line
#   SS3  (AC4c) the auto-merge `running` exit (CHECK OFF ⇒ done / running), then `--start pick` in the same session ⇒
#        same_session, nothing written; with --same-session ⇒ picked
#   SS4  (AC6b) the previous item closed `# skipped:` / `# abandoned:` ⇒ same_session
#   SS5  (AC7b) the LAST Queue item closed by RECONCILE in its own session ⇒ terminate's done / done, never same_session
#   SS6  (AC7c) --inline-phases and a lane (.supervisor/lane.json) ⇒ picked, no same-session line
#   SS7  (AC2, AC8) --same-session ⇒ picked + exactly ONE `same-session: continuing …` line, ## Run Config untouched;
#        the flag given on an AUT-RESUME-asking --resume carries to the answer call that reaches PICK
#   SS8  (AC3) a --resume from a different session id ⇒ picked, no same-session line
#   SS9  (AC5) the first item of a run (no picked line) ⇒ picked, no same-session line
#   SS10 (AC6) a parked (open) previous item re-picked in its own session ⇒ picked, no line; also when the owner put
#        another row first (P open, N ≠ P), or when the next row names P again (a duplicate row: N = P)
#   SS11 (AC9) no phase=driver line for the closed item ⇒ picked + exactly ONE `same-session check: skipped …` line
#   SS12 (AC7) a --parallel coordinator run ⇒ still the coordinator_run stop
#   SS13 a forged `same-session…` progress_note ⇒ exit 2 reserved_prefix, nothing written
#   SS14 A→B→A ⇒ driver lines [coord-1, coord-2, coord-1]; P closed, coord-1's --start pick ⇒ same_session. Two
#        returns: coord-1 back for the drain SPAWN (spawn), or back only to REPORT the drain coord-2 spawned (report)
echo "-- SS. one item per coordinator session: the same_session stop and --same-session"

P18_A=.supervisor/requirements/p18/a.md; P18_B=.supervisor/requirements/p18/b.md; P18_C=.supervisor/requirements/p18/c.md
P18_PR=https://github.com/acme/widgets/pull/7

# p18_case — the closed-A run described above, the trail gate's gh rows, the claude stub, the seams file P18_SF
p18_case() {
  new_scratch "$FIX/pick-current-set-then-picked" || return 1
  printf '# Automate Run: p18 same session\n## Status: paused\n## Source\n- backlog p18\n## Run Config\n- mode: safe | limit: 5 | trust_unprotected: false\n## Queue\n- [x] %s\n- [ ] %s\n- [ ] %s\n## Current\n- item: %s | status: done | pr: %s | branch: feature/a\n- pause_reason: awaiting_go\n## Progress\n- 2026-12-02T00:00:00Z run created\n- 2026-12-02T00:00:01Z picked %s\n- 2026-12-02T00:00:02Z session_id %s (%s) phase=driver\n- 2026-12-02T00:00:03Z session_id lp-sess-1 (%s) phase=launch-pad\n- 2026-12-02T01:00:00Z closeout %s: closeout: checked — - [x] %s\n' \
    "$P18_A" "$P18_B" "$P18_C" "$P18_A" "$P18_PR" "$P18_A" "$P_SID" "$P18_A" "$P18_A" "$P18_PR" "$P18_A" > "$CASE_RF"
  printf '0\tpr list --state open *\t[]\n0\tpr list *\t[]\n0\tauth status*\t\n' >> "$CASE_GH"
  f_claude 1
  P18_SF="$CASE_DIR/seams.p18"; printf 'NEXT_STEP_UNTIL=picked\n' > "$P18_SF"
}
p18_edit() { # <sed program> — edit the case's run file in place (BSD / GNU safe: through a temp file)
  sed "$1" "$CASE_RF" > "$CASE_RF.t" && mv "$CASE_RF.t" "$CASE_RF"
}
p18_call() { # <driver> <args…> — one fresh-phase driver call on the run file under P18_SF
  local drv="$1"; shift
  NC_OUT="$(NS_FRESH=1 in_case "$drv" "$P18_SF" bash "$drv" "$CASE_RF" "$@" 2>"$CASE_DIR/nc.err")"; NC_RC=$?
  NC_ERR="$(cat "$CASE_DIR/nc.err")"
}
p18_resume() { # <driver> <args…> — one fresh-phase `--resume <automate_dir>` call under P18_SF
  local drv="$1"; shift
  NC_OUT="$(NS_FRESH=1 in_case "$drv" "$P18_SF" bash "$drv" --resume "$CASE_ROOT/.supervisor/automate" "$@" 2>"$CASE_DIR/nc.err")"; NC_RC=$?
  NC_ERR="$(cat "$CASE_DIR/nc.err")"
}
p18_stop_ok() { # <step> — the printed instruction is the same_session stop at <step>
  printf '%s' "$NC_OUT" | jq -e --arg s "$1" --arg f "$CASE_RF" '.do == "done" and .step == $s and .status == "stopped" and .stop == "same_session"
      and .run_file == $f and (.message | contains("NEW Claude Code session") and contains("/automate --resume") and contains("--same-session"))' >/dev/null 2>&1
}
p18_ss_lines() { grep -c ' same-session' "$CASE_RF"; }
p18_picked() { grep -qE "^- [0-9TZ:-]+ picked $1\$" "$CASE_RF"; }
p18_dump() { sed -n '/^## Status/p; /^## Current/,$p' "$CASE_RF" | tr '\n' '|' | cut -c1-900; }

# SS1 — the refusal at PICK entry writes nothing
leg_p18_refuse() {
  local drv="$1" s0
  p18_case || { LEG_MSG="scratch"; return 1; }
  s0="$(snapshot)"
  p18_call "$drv" --start pick --non-interactive --session-id "$P_SID"
  [ "$NC_RC" = 0 ] && p18_stop_ok pick || { LEG_MSG="exit $NC_RC '${NC_OUT:0:300}' ${NC_ERR:0:200}"; return 1; }
  printf '%s' "$NC_OUT" | jq -e --arg a "$P18_A" --arg b "$P18_B" --arg s "$P_SID" '(.message | contains($a) and contains($b) and contains($s))' >/dev/null 2>&1 \
    || { LEG_MSG="the message does not name P, N and the session: ${NC_OUT:0:400}"; return 1; }
  [ "$s0" = "$(snapshot)" ] && [ ! -e "$CASE_ROOT/.supervisor/automate/$CASE_RUN.next-step.json" ] \
    || { LEG_MSG=".supervisor/ written: $(p18_dump)"; return 1; }
  ! grep -q '^lock acquire ' "$CASE_DIR/rec.log" || { LEG_MSG="the run lock was acquired: $(tr '\n' ';' < "$CASE_DIR/rec.log")"; return 1; }
  ! p18_picked "$P18_B" || { LEG_MSG="B was picked"; return 1; }
  grep -q 'same_session — ' <<<"$NC_ERR" || { LEG_MSG="no stderr line: ${NC_ERR:0:200}"; return 1; }
}
# SS2 — RECONCILE closes the human-merged item in this very call ⇒ the stop at `budget`
P18_39A=.supervisor/requirements/automate-followups/39a-sweep-and-janitor.md
p18_driver_39a() { # a golden 39a run file: its coordinator session P_SID's driver line, right after `picked 39a`
  awk -v l="- 2026-10-15T04:06:29Z session_id $P_SID ($P18_39A) phase=driver" -v i="$P18_39A" '{ print } index($0, " picked " i) { print l }' "$CASE_RF" > "$CASE_RF.t" \
    && mv "$CASE_RF.t" "$CASE_RF" && grep -qF "session_id $P_SID ($P18_39A) phase=driver" "$CASE_RF"
}
leg_p18_reconcile() {
  local drv="$1" np
  new_scratch "$FIX/reconcile-closeout-merged" || { LEG_MSG="scratch"; return 1; }
  f_claude 1
  p18_driver_39a || { LEG_MSG="driver line not seeded"; return 1; }
  np="$(grep -c ' picked ' "$CASE_RF")"
  printf 'NEXT_STEP_FROM=reconcile\n' > "$CASE_DIR/seams.rc"
  NC_OUT="$(NS_FRESH=1 in_case "$drv" "$CASE_DIR/seams.rc" bash "$drv" "$CASE_RF" --session-id "$P_SID" --non-interactive 2>"$CASE_DIR/nc.err")"; NC_RC=$?
  NC_ERR="$(cat "$CASE_DIR/nc.err")"
  [ "$NC_RC" = 0 ] && p18_stop_ok budget || { LEG_MSG="exit $NC_RC '${NC_OUT:0:300}' ${NC_ERR:0:300}"; return 1; }
  [ "$(grep -c ' picked ' "$CASE_RF")" = "$np" ] || { LEG_MSG="a picked line was written: $(p18_dump)"; return 1; }
  grep -qF -- "closeout: checked — - [x] $P18_39A" "$CASE_RF" && grep -qxF -- "- [x] $P18_39A" "$CASE_RF" \
    || { LEG_MSG="the close-out's own lines are gone: $(p18_dump)"; return 1; }
  grep -qE -- "^- item: $P18_39A \\|" "$CASE_RF" && grep -qxF -- '- pause_reason: awaiting_go' "$CASE_RF" && grep -qx '## Status: paused' "$CASE_RF" \
    || { LEG_MSG="## Current / ## Status not the awaiting_go stop: $(p18_dump)"; return 1; }
  grep -q '^lock release ' "$CASE_DIR/rec.log" || { LEG_MSG="the run lock was not released: $(tr '\n' ';' < "$CASE_DIR/rec.log")"; return 1; }
  ! grep -q ' budget: ' "$CASE_RF" || { LEG_MSG="the budget step ran"; return 1; }
  [ "$(p18_ss_lines)" = 0 ] || { LEG_MSG="a same-session line was written"; return 1; }
}
# SS3 — the `running` exit after CHECK OFF, then `--start pick` in the same session
leg_p18_running() {
  local drv="$1" s0 sf
  new_scratch "$FIX/check-off-progress" || { LEG_MSG="scratch"; return 1; }
  f_claude 1
  printf '0\tpr list --state open *\t[]\n0\tpr list *\t[]\n0\tauth status*\t\n' >> "$CASE_GH"
  p18_driver_39a || { LEG_MSG="driver line not seeded"; return 1; }
  sf="$CASE_DIR/seams.co"; printf 'NEXT_STEP_FROM=checkoff\n' > "$sf"
  NC_OUT="$(NS_FRESH=1 in_case "$drv" "$sf" bash "$drv" "$CASE_RF" --session-id "$P_SID" 2>"$CASE_DIR/nc.err")"; NC_RC=$?
  [ "$NC_RC" = 0 ] && printf '%s' "$NC_OUT" | jq -e '.do == "done" and .status == "running"' >/dev/null 2>&1 \
    || { LEG_MSG="CHECK OFF ⇒ exit $NC_RC '${NC_OUT:0:200}' $(head -c 200 "$CASE_DIR/nc.err")"; return 1; }
  # the precondition: CHECK OFF closed P — the item the check reads (the last picked line) — not some other row
  [ "$(sed -n 's/^- [0-9TZ:-]* picked //p' "$CASE_RF" | tail -n 1)" = "$P18_39A" ] && grep -qxF -- "- [x] $P18_39A" "$CASE_RF" \
    && grep -qE -- "^- [0-9TZ:-]+ checked off $P18_39A — " "$CASE_RF" \
    || { LEG_MSG="CHECK OFF did not close P ($P18_39A): $(p18_dump)"; return 1; }
  : > "$CASE_DIR/rec.log"; s0="$(snapshot)"
  P18_SF="$CASE_DIR/seams.p18"; printf 'NEXT_STEP_UNTIL=picked\n' > "$P18_SF"
  p18_call "$drv" --start pick --session-id "$P_SID"
  [ "$NC_RC" = 0 ] && p18_stop_ok pick && [ "$s0" = "$(snapshot)" ] && ! grep -q '^lock acquire ' "$CASE_DIR/rec.log" \
    || { LEG_MSG="--start pick after running ⇒ exit $NC_RC '${NC_OUT:0:300}' ${NC_ERR:0:200} .supervisor/ $([ "$s0" = "$(snapshot)" ] && echo unchanged || echo CHANGED)"; return 1; }
  p18_call "$drv" --start pick --session-id "$P_SID" --same-session
  [ "$NC_RC" = 0 ] && p18_picked .supervisor/requirements/parallel-automate/18-backlog-board-and-right-size.md && [ "$(p18_ss_lines)" = 1 ] \
    || { LEG_MSG="--same-session ⇒ exit $NC_RC '${NC_OUT:0:200}' ${NC_ERR:0:300} $(p18_dump)"; return 1; }
}
# SS4 — a `# skipped:` / `# abandoned:` close counts as closed
leg_p18_skipped() {
  local drv="$1" c s0
  for c in 'skipped: owner dropped it' 'abandoned: superseded'; do
    p18_case || { LEG_MSG="scratch"; return 1; }
    p18_edit "s|^- \\[x\\] $P18_A\$|- [x] $P18_A  # $c|"
    grep -qxF -- "- [x] $P18_A  # $c" "$CASE_RF" || { LEG_MSG="'$c' row not seeded"; return 1; }
    s0="$(snapshot)"
    p18_call "$drv" --start pick --non-interactive --session-id "$P_SID"
    [ "$NC_RC" = 0 ] && p18_stop_ok pick && [ "$s0" = "$(snapshot)" ] \
      || { LEG_MSG="'$c' ⇒ exit $NC_RC '${NC_OUT:0:200}' ${NC_ERR:0:200}"; return 1; }
  done
}
# SS5 — the last Queue item closed by RECONCILE in its own session ⇒ the done termination
leg_p18_last() {
  local drv="$1"
  new_scratch "$FIX/reconcile-closeout-merged" || { LEG_MSG="scratch"; return 1; }
  f_claude 1
  p18_driver_39a || { LEG_MSG="driver line not seeded"; return 1; }
  p18_edit 's|^- \[ \] \(\.supervisor/requirements/parallel-automate/18-backlog-board-and-right-size\.md\)$|- [x] \1  # skipped: test|'
  [ "$(grep -c '^- \[ \] ' "$CASE_RF")" = 1 ] || { LEG_MSG="fixture not seeded"; return 1; }
  printf 'NEXT_STEP_FROM=reconcile\n' > "$CASE_DIR/seams.rc"
  NC_OUT="$(NS_FRESH=1 in_case "$drv" "$CASE_DIR/seams.rc" bash "$drv" "$CASE_RF" --session-id "$P_SID" --non-interactive 2>"$CASE_DIR/nc.err")"; NC_RC=$?
  [ "$NC_RC" = 0 ] && printf '%s' "$NC_OUT" | jq -e '.do == "done" and .status == "done" and .step == "terminate"' >/dev/null 2>&1 && grep -qx '## Status: done' "$CASE_RF" \
    && grep -qxF -- "- [x] $P18_39A" "$CASE_RF" \
    || { LEG_MSG="exit $NC_RC '${NC_OUT:0:300}' $(head -c 300 "$CASE_DIR/nc.err")"; return 1; }
}
# SS6 — --inline-phases and a lane: no check, no line
leg_p18_inline_lane() {
  local drv="$1"
  p18_case || { LEG_MSG="scratch"; return 1; }
  NC_OUT="$(in_case "$drv" "$P18_SF" bash "$drv" "$CASE_RF" --start pick --non-interactive --session-id "$P_SID" 2>"$CASE_DIR/nc.err")"; NC_RC=$?
  [ "$NC_RC" = 0 ] && p18_picked "$P18_B" && [ "$(p18_ss_lines)" = 0 ] \
    || { LEG_MSG="--inline-phases ⇒ exit $NC_RC '${NC_OUT:0:200}' $(head -c 300 "$CASE_DIR/nc.err") $(p18_dump)"; return 1; }
  p18_case || { LEG_MSG="scratch"; return 1; }
  printf '{"parent_run_id":"automate-parent","parallel":1}\n' > "$CASE_ROOT/.supervisor/lane.json"
  p18_call "$drv" --start pick --non-interactive --session-id "$P_SID"
  [ "$NC_RC" = 0 ] && p18_picked "$P18_B" && [ "$(p18_ss_lines)" = 0 ] \
    || { LEG_MSG="lane ⇒ exit $NC_RC '${NC_OUT:0:200}' ${NC_ERR:0:300} $(p18_dump)"; return 1; }
}
# SS7 — the override: one line, never ## Run Config; carried from an asking --resume to its answer call
leg_p18_override() {
  local drv="$1" want rc0
  want="same-session: continuing $P18_B in session $P_SID (owner passed --same-session)"
  p18_case || { LEG_MSG="scratch"; return 1; }
  rc0="$(sed -n '/^## Run Config/,/^## Queue/p' "$CASE_RF")"
  p18_call "$drv" --start pick --non-interactive --session-id "$P_SID" --same-session
  [ "$NC_RC" = 0 ] && p18_picked "$P18_B" && [ "$(p18_ss_lines)" = 1 ] && grep -qE -- "^- [0-9TZ:-]+ $(printf '%s' "$want" | sed 's/[][\.*^$()+?{}|]/\\&/g')\$" "$CASE_RF" \
    && in_order "$CASE_RF" "$want" "picked $P18_B" \
    || { LEG_MSG="--same-session ⇒ exit $NC_RC '${NC_OUT:0:200}' ${NC_ERR:0:300} $(p18_dump)"; return 1; }
  [ "$(sed -n '/^## Run Config/,/^## Queue/p' "$CASE_RF")" = "$rc0" ] && ! grep -qi 'same.session' <<<"$rc0" \
    || { LEG_MSG="## Run Config changed: $(sed -n '/^## Run Config/,/^## Queue/p' "$CASE_RF" | tr '\n' '|')"; return 1; }
  # the flag on the --resume that asks AUT-RESUME (interactive, no --run), the answer call without it
  p18_case || { LEG_MSG="scratch"; return 1; }
  p18_resume "$drv" --session-id "$P_SID" --same-session
  [ "$NC_RC" = 0 ] && printf '%s' "$NC_OUT" | jq -e '.do == "ask" and .gate == "AUT-RESUME"' >/dev/null 2>&1 \
    || { LEG_MSG="--resume --same-session ⇒ exit $NC_RC '${NC_OUT:0:200}' ${NC_ERR:0:200}"; return 1; }
  p18_call "$drv" --result '{"answers":["Continue"]}'
  [ "$NC_RC" = 0 ] && p18_picked "$P18_B" && [ "$(p18_ss_lines)" = 1 ] && grep -qF -- "$want" "$CASE_RF" \
    || { LEG_MSG="Continue after --resume --same-session ⇒ exit $NC_RC '${NC_OUT:0:200}' ${NC_ERR:0:300} $(p18_dump)"; return 1; }
}
# SS8 — another session resumes: picked, no line
leg_p18_other_session() {
  local drv="$1"
  p18_case || { LEG_MSG="scratch"; return 1; }
  p18_resume "$drv" --run "$CASE_RUN" --non-interactive --session-id coord-new-2
  [ "$NC_RC" = 0 ] && p18_picked "$P18_B" && [ "$(p18_ss_lines)" = 0 ] \
    || { LEG_MSG="--resume as another session ⇒ exit $NC_RC '${NC_OUT:0:200}' ${NC_ERR:0:300} $(p18_dump)"; return 1; }
}
# SS9 — the first item of a new run
leg_p18_first() {
  local drv="$1"
  p18_case || { LEG_MSG="scratch"; return 1; }
  printf '# Automate Run: p18 first\n## Status: running\n## Source\n- backlog p18\n## Run Config\n- mode: safe | limit: 5 | trust_unprotected: false\n## Queue\n- [ ] %s\n- [ ] %s\n## Current\n- item: null | status: null | pr: null | branch: null\n- pause_reason: null\n## Progress\n- 2026-12-02T00:00:00Z run created\n' \
    "$P18_A" "$P18_B" > "$CASE_RF"
  p18_call "$drv" --start pick --non-interactive --session-id "$P_SID"
  [ "$NC_RC" = 0 ] && p18_picked "$P18_A" && [ "$(p18_ss_lines)" = 0 ] \
    || { LEG_MSG="first item ⇒ exit $NC_RC '${NC_OUT:0:200}' ${NC_ERR:0:300} $(p18_dump)"; return 1; }
}
# SS10 — the previous item parked open: re-picked in its own session; and when the owner put another row first
leg_p18_repick() {
  local drv="$1" first n0
  for first in "$P18_A" "$P18_C"; do
    p18_case || { LEG_MSG="scratch"; return 1; }
    p18_edit "s|^- \\[x\\] $P18_A\$|- [ ] $P18_A|; s|^- item: .*|- item: $P18_A \\| status: running \\| pr: null \\| branch: null|; s|^- pause_reason: .*|- pause_reason: rate_limit|; /closeout: checked/d"
    if [ "$first" = "$P18_C" ]; then
      awk -v c="- [ ] $P18_C" '$0 == c { next } $0 == "## Queue" { print; print c; next } { print }' "$CASE_RF" > "$CASE_RF.t" && mv "$CASE_RF.t" "$CASE_RF"
    fi
    [ "$(sed -n '/^## Queue/{n;p;}' "$CASE_RF")" = "- [ ] $first" ] || { LEG_MSG="fixture: first row is not $first"; return 1; }
    n0="$(grep -cE "^- [0-9TZ:-]+ picked $first\$" "$CASE_RF")"
    p18_call "$drv" --start pick --non-interactive --session-id "$P_SID"
    [ "$NC_RC" = 0 ] && [ "$(grep -cE "^- [0-9TZ:-]+ picked $first\$" "$CASE_RF")" = "$((n0 + 1))" ] && [ "$(p18_ss_lines)" = 0 ] \
      && [ "$(grep -m1 '^- item: ' "$CASE_RF" | sed 's/^- item: //; s/ |.*//')" = "$first" ] \
      || { LEG_MSG="P open, next $first ⇒ exit $NC_RC '${NC_OUT:0:200}' ${NC_ERR:0:300} $(p18_dump)"; return 1; }
  done
  # the next row names P itself (a duplicate Queue row after its checked one): N = P is a re-pick, never refused
  p18_case || { LEG_MSG="scratch"; return 1; }
  awk -v a="- [x] $P18_A" '{ print } $0 == a { print "- [ ] " substr(a, 7) }' "$CASE_RF" > "$CASE_RF.t" && mv "$CASE_RF.t" "$CASE_RF"
  [ "$(sed -n '/^## Queue/{n;n;p;}' "$CASE_RF")" = "- [ ] $P18_A" ] || { LEG_MSG="fixture: no duplicate row"; return 1; }
  p18_call "$drv" --start pick --non-interactive --session-id "$P_SID"
  [ "$NC_RC" = 0 ] && [ "$(grep -cE "^- [0-9TZ:-]+ picked $P18_A\$" "$CASE_RF")" = 2 ] && [ "$(p18_ss_lines)" = 0 ] \
    || { LEG_MSG="N = P (duplicate row) ⇒ exit $NC_RC '${NC_OUT:0:200}' ${NC_ERR:0:300} $(p18_dump)"; return 1; }
}
# SS11 — no phase=driver line for the closed item: proceeds with ONE skipped line
leg_p18_no_driver_line() {
  local drv="$1" want
  want="same-session check: skipped — no phase=driver session line for $P18_A"
  p18_case || { LEG_MSG="scratch"; return 1; }
  p18_edit '/ phase=driver$/d'
  ! grep -q 'phase=driver' "$CASE_RF" || { LEG_MSG="driver line not removed"; return 1; }
  p18_call "$drv" --start pick --non-interactive --session-id "$P_SID"
  [ "$NC_RC" = 0 ] && p18_picked "$P18_B" && [ "$(p18_ss_lines)" = 1 ] && grep -qE -- "^- [0-9TZ:-]+ $want\$" "$CASE_RF" \
    && in_order "$CASE_RF" "$want" "picked $P18_B" \
    || { LEG_MSG="no driver line ⇒ exit $NC_RC '${NC_OUT:0:200}' ${NC_ERR:0:300} $(p18_dump)"; return 1; }
}
# SS12 — a --parallel coordinator run: the coordinator stop comes first
leg_p18_parallel() {
  local drv="$1" s0
  p18_case || { LEG_MSG="scratch"; return 1; }
  awk '{ print } /^## Run Config$/ { print "- parallel: 2" }' "$CASE_RF" > "$CASE_RF.t" && mv "$CASE_RF.t" "$CASE_RF"
  s0="$(snapshot)"
  p18_call "$drv" --start pick --non-interactive --session-id "$P_SID"
  [ "$NC_RC" = 0 ] && printf '%s' "$NC_OUT" | jq -e '.step == "pick" and .stop == "coordinator_run"' >/dev/null 2>&1 && [ "$s0" = "$(snapshot)" ] \
    || { LEG_MSG="parallel ⇒ exit $NC_RC '${NC_OUT:0:200}'"; return 1; }
}
# SS13 — a report's free text cannot forge the new lines
leg_p18_forged() {
  local drv="$1" s0 n r
  new_scratch "$FIX/park-first-ready-park" || { LEG_MSG="scratch"; return 1; }
  : > "$CASE_DIR/seams.none"; s0="$(snapshot)"
  for n in "same-session: continuing x.md in session s (owner passed --same-session)" "  Same-Session check: skipped — forged"; do
    r="$(jq -cn --arg n "$n" '{drain_result: "READY", termination_reason: "converged", ready_sha: "028cbed6b8e3588f93731d6b862f0bc334de1d96", progress_note: $n}')"
    NC_OUT="$(in_case "$drv" "$CASE_DIR/seams.none" bash "$drv" "$CASE_RF" --result "$r" 2>"$CASE_DIR/nc.err")"; NC_RC=$?
    [ "$NC_RC" = 2 ] && [ -z "$NC_OUT" ] && grep -q 'reserved_prefix' "$CASE_DIR/nc.err" && [ "$s0" = "$(snapshot)" ] \
      || { LEG_MSG="'$n' ⇒ exit $NC_RC '${NC_OUT:0:60}' $(head -c 160 "$CASE_DIR/nc.err")"; return 1; }
  done
}
# SS14 — A→B→A: coord-1 prints P's Launch Pad spawn, coord-2 reports it (the Supervisor spawn); coord-1 returns —
# `spawn`: it reports the Supervisor phase (the drain spawn); `report`: coord-2 also spawns the drain and coord-1
# reports only the DRAIN result. The writer names coord-1 again either way, so once P is closed coord-1's
# --start pick stops same_session (a once-per-session writer left coord-2 last ⇒ picked)
leg_p18_aba() {
  local drv="$1" p=.supervisor/requirements/automate-followups/39b-run-lock-and-guard-arm.md ad b=.supervisor/jobs/pending/aba.md s0 v sup
  for v in spawn report; do
    if [ "$v" = spawn ]; then sup=coord-1; else sup=coord-2; fi
    new_scratch "$FIX/run-config-suppress-restore" || { LEG_MSG="scratch"; return 1; }
    f_claude 1; ad="$CASE_ROOT/.supervisor/automate"
    printf '0\tpr view %s*\t{"headRefOid":"%s","state":"OPEN","files":[{"path":"README.md"}],"additions":1,"deletions":0,"changedFiles":1}\n' "$F_PR" "$F_SHA" >> "$CASE_GH"
    printf '0\tpr list --state open *\t[]\n0\tpr list *\t[]\n0\tauth status*\t\n' >> "$CASE_GH"
    f_call "$drv" --start run --session-id coord-1 --owner-command "$F_OWNER"
    [ "$NC_RC" = 0 ] && f_spawn_ok "$NC_OUT" plan launch-pad || { LEG_MSG="coord-1 --start run ⇒ exit $NC_RC '${NC_OUT:0:200}' ${NC_ERR:0:200}"; return 1; }
    # a re-print in the session whose line is last writes nothing
    f_call "$drv" --session-id coord-1
    [ "$(grep -c ' phase=driver$' "$CASE_RF")" = 1 ] || { LEG_MSG="a same-session re-print wrote a driver line"; return 1; }
    mkdir -p "$CASE_ROOT/.supervisor/jobs/pending" && printf '# Brief\n\n## Task\naba\n' > "$CASE_ROOT/$b"
    printf 'LAUNCH_PAD_RESULT:\n  schema_version: 1\n  status: saved\n  saved_brief_path: %s\n  summary: PASS\n' "$b" > "$ad/$CASE_RUN.launch-pad-result.md"
    f_call "$drv" --session-id coord-2 --result "$(jq -cn --arg f "$ad/$CASE_RUN.launch-pad-result.md" '{launch_pad_result_file: $f, session_id: "lp-sess-1"}')"
    [ "$NC_RC" = 0 ] && f_spawn_ok "$NC_OUT" run supervisor || { LEG_MSG="coord-2 Launch Pad report ⇒ exit $NC_RC '${NC_OUT:0:200}' ${NC_ERR:0:200}"; return 1; }
    printf -- '- session_id: sup-sess-2\n' > "$CASE_ROOT/.supervisor/state.md"
    printf 'SUPERVISOR_RESULT:\n  schema_version: 1\n  task_id: f\n  status: completed\n  pr_url: %s\n  branch: feature/aba\n  subtasks_completed: 1\n  subtasks_failed: 0\n  heal_loop_ran: true\n  heal_iterations: 1\n  heal_decision: PASS\n  heal_fixable_issues_fixed: 0\n  heal_remaining_issues: 0\n  summary: "aba"\n' "$F_PR" > "$ad/$CASE_RUN.supervisor-result.md"
    f_call "$drv" --session-id "$sup" --result "$(jq -cn --arg f "$ad/$CASE_RUN.supervisor-result.md" '{supervisor_result_file: $f, session_id: "cc-sup-9", run_note: "aba"}')"
    [ "$NC_RC" = 0 ] && f_spawn_ok "$NC_OUT" drain drain || { LEG_MSG="$v: $sup Supervisor report ⇒ exit $NC_RC '${NC_OUT:0:200}' ${NC_ERR:0:200}"; return 1; }
    if [ "$v" = report ]; then
      [ "$(grep -c ' phase=driver$' "$CASE_RF")" = 2 ] || { LEG_MSG="report: coord-2's drain spawn wrote a second coord-2 line"; return 1; }
      printf 'REVIEW_HEAL_RESULT:\n  schema_version: 2\n  decision: READY\n  iterations: 1\n  issues_fixed: 0\n  remaining_issues: 0\n  pr_url: "%s"\n  notified: true\n  rounds: 1\n  fix_cycles: 0\n  repeat_check_failure: false\n  unresolved_bot_feedback: false\n  termination_reason: converged\n' "$F_PR" > "$ad/$CASE_RUN.review-heal-result.md"
      f_call "$drv" --session-id coord-1 --result "$(jq -cn --arg f "$ad/$CASE_RUN.review-heal-result.md" --arg h "$F_SHA" '{review_heal_result_file: $f, session_id: "dr-sess-3", ready_sha: $h, drain_note: "converged, 1 round"}')"
      [ "$NC_RC" = 0 ] && grep -qE " session_id dr-sess-3 \($p\) phase=drain\$" "$CASE_RF" \
        || { LEG_MSG="report: coord-1 DRAIN report ⇒ exit $NC_RC '${NC_OUT:0:200}' ${NC_ERR:0:200}"; return 1; }
    fi
    [ "$(sed -n 's/^- [0-9TZ:-]* session_id \([A-Za-z0-9_-]*\) (.*) phase=driver$/\1/p' "$CASE_RF" | tr '\n' ' ')" = "coord-1 coord-2 coord-1 " ] \
      && [ "$(grep -c " ($p) phase=driver\$" "$CASE_RF")" = 3 ] \
      || { LEG_MSG="$v: driver lines: $(grep 'phase=driver' "$CASE_RF" | tr '\n' '|' | head -c 400)"; return 1; }
    p18_edit "s|^- \\[ \\] $p\$|- [x] $p|"
    grep -qxF -- "- [x] $p" "$CASE_RF" || { LEG_MSG="P not closed"; return 1; }
    rm -f "$ad/$CASE_RUN.next-step.json"   # P's pass is over (its tail consumes the pending drain instruction)
    P18_SF="$CASE_DIR/seams.p18"; printf 'NEXT_STEP_UNTIL=picked\n' > "$P18_SF"; s0="$(snapshot)"
    p18_call "$drv" --start pick --non-interactive --session-id coord-1
    [ "$NC_RC" = 0 ] && p18_stop_ok pick && [ "$s0" = "$(snapshot)" ] \
      || { LEG_MSG="$v: coord-1 after A→B→A ⇒ exit $NC_RC '${NC_OUT:0:300}' ${NC_ERR:0:200} $(p18_dump)"; return 1; }
  done
}

LEG_MSG=""; if leg_p18_refuse "$DRIVER"; then ok "SS1 (AC1, AC4): the closing session at PICK ⇒ done/stopped same_session (new session, /automate --resume, --same-session named); .supervisor/ byte-unchanged, no lock acquire, nothing picked"; else no "SS1: $LEG_MSG"; fi
LEG_MSG=""; if leg_p18_reconcile "$DRIVER"; then ok "SS2 (AC4b): RECONCILE closes a human-merged item in its driving session ⇒ same_session at budget: close-out lines kept, no picked line, awaiting_go + paused, lock released"; else no "SS2: $LEG_MSG"; fi
LEG_MSG=""; if leg_p18_running "$DRIVER"; then ok "SS3 (AC4c): CHECK OFF's running exit, then --start pick in the same session ⇒ same_session, nothing written; --same-session ⇒ picked + one line"; else no "SS3: $LEG_MSG"; fi
LEG_MSG=""; if leg_p18_skipped "$DRIVER"; then ok "SS4 (AC6b): a '# skipped:' / '# abandoned:' close is closed ⇒ same_session"; else no "SS4: $LEG_MSG"; fi
LEG_MSG=""; if leg_p18_last "$DRIVER"; then ok "SS5 (AC7b): the last Queue item closed by RECONCILE in its own session ⇒ done/done through terminate, never same_session"; else no "SS5: $LEG_MSG"; fi
LEG_MSG=""; if leg_p18_inline_lane "$DRIVER"; then ok "SS6 (AC7c): --inline-phases and a lane ⇒ picked, no same-session line"; else no "SS6: $LEG_MSG"; fi
LEG_MSG=""; if leg_p18_override "$DRIVER"; then ok "SS7 (AC2, AC8): --same-session ⇒ picked + ONE continuing line, ## Run Config untouched; the flag on an asking --resume carries to its Continue call"; else no "SS7: $LEG_MSG"; fi
LEG_MSG=""; if leg_p18_other_session "$DRIVER"; then ok "SS8 (AC3): --resume from another session ⇒ picked, no same-session line"; else no "SS8: $LEG_MSG"; fi
LEG_MSG=""; if leg_p18_first "$DRIVER"; then ok "SS9 (AC5): the first item of a run ⇒ picked, no same-session line"; else no "SS9: $LEG_MSG"; fi
LEG_MSG=""; if leg_p18_repick "$DRIVER"; then ok "SS10 (AC6): a parked (open) previous item re-picked in its own session, or another row first, or a duplicate row naming it ⇒ picked, no line"; else no "SS10: $LEG_MSG"; fi
LEG_MSG=""; if leg_p18_no_driver_line "$DRIVER"; then ok "SS11 (AC9): no phase=driver line for the closed item ⇒ picked + ONE same-session check: skipped line"; else no "SS11: $LEG_MSG"; fi
LEG_MSG=""; if leg_p18_parallel "$DRIVER"; then ok "SS12 (AC7): a --parallel coordinator run ⇒ still coordinator_run, nothing written"; else no "SS12: $LEG_MSG"; fi
LEG_MSG=""; if leg_p18_forged "$DRIVER"; then ok "SS13: a forged same-session progress_note ⇒ exit 2 reserved_prefix, nothing written"; else no "SS13: $LEG_MSG"; fi
LEG_MSG=""; if leg_p18_aba "$DRIVER"; then ok "SS14: A→B→A — the returning session's driver line is written again, back for a spawn or only for the DRAIN report (a same-session re-print writes none), so its --start pick after the close ⇒ same_session"; else no "SS14: $LEG_MSG"; fi
