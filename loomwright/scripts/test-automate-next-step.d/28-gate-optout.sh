# test-automate-next-step.d/28-gate-optout.sh — part of test-automate-next-step.sh (TNS_PARTS / TNS_GROUPS / its
# `pg_want 28-gate-optout` line): the driver's AUT-OPTOUT step. At RUN entry, before the suppress and the Supervisor
# spawn, an item whose saved brief (File Impact Map) or Touches names a file the test-integrity guard protects, in a
# launch whose environment lacks LOOMWRIGHT_ALLOW_GATE_CONFIG_EDITS=1, asks the owner ONCE with the fixed catalog code
# and labels (lane-policy.sh catalog: AUT-OPTOUT, owner-only). Live case: run automate-2026-12-17-202218, lane L7 —
# item 11 (hooks.json, guard-backstop.sh) asked in free text, nothing could carry out "relaunch with the opt-out",
# and the host's Manager auto-answered the uncoded re-ask.
# Every leg is a real N = 1 lane (no scope hold, so the save goes straight to RUN) or a sequential run, the real
# guard predicate (guard-backstop.sh, sourced by the driver) and the real Touches reader (automate-helpers.sh
# plan-waves --touches). The env is set only through the case's seam file (hermetic-test-env.sh unsets it).
# Sourced by the runner; run directly it re-enters the runner for this part alone.
if [ "${BASH_SOURCE[0]}" = "$0" ]; then
  exec "${BASH:-bash}" "$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)/test-automate-next-step.sh" --part 28-gate-optout
fi
# Legs:
#   OO1  a lane item whose Touches names loomwright/hooks/hooks.json, no opt-out ⇒ the AUT-OPTOUT ask (its three
#        catalog labels, the file named), and nothing of RUN written (no suppress, no driver line, no backup)
#   OO2  Relaunch with the opt-out answered in a launch WITHOUT it ⇒ asked again, nothing written; answered in the
#        relaunched one (the env set) ⇒ `gate opt-out: set for this launch only` and the Supervisor phase spawn
#   OO3  the launch already carries the opt-out ⇒ no ask: `gate opt-out: set in this launch's environment`, RUN runs
#   OO4  Go on without it ⇒ the `going on without it` line and the Supervisor phase; an unoffered label is refused
#   OO5  Abort the item ⇒ the pinned no-PR line `user_aborted_at_gate_optout`, parked no_pr_stop, nothing suppressed
#   OO6  no guarded file (Touches docs only) ⇒ no ask, no `gate opt-out` line
#   OO7  the brief's File Impact Map names .husky/pre-commit (the Touches do not) ⇒ asked, the file named
#   OO8  a sequential run (no lane.json) ⇒ only Go on without it · Abort the item (relaunch is a lane's: lane-answer)
#   OO9  --non-interactive ⇒ no ask: the `going on without it (no one to ask: --non-interactive)` line, RUN runs
#   OO10 a LOOMWRIGHT_GUARD_EXTRA_GLOBS entry anchored to the repo's absolute toplevel ⇒ asked: the predicate is
#        judged against the toplevel git reports, as the guard judges it (review round 2: it was given "")
#   OO-M mutants: the gate call deleted (OO1), the env check inverted (OO3), the declined-pass read deleted (OO4b)
echo "-- OO. AUT-OPTOUT: the test-integrity guard's opt-out asked once, before the build"
OO_PAR=automate-2026-12-19-000000
OO_BRIEF=.supervisor/jobs/pending/oo.md
OO_LABELS='["Relaunch with the opt-out","Go on without it","Abort the item"]'
# oo_case <lane: 1|0> <touches path> [<brief File Impact Map path>] — a scratch run (a real N = 1 lane L1 of $OO_PAR
# when <lane> is 1) whose item's Touches lists <touches path>. Sets OO_ITEM OO_SEAMS; CASE_RF / CASE_RUN name the run
oo_case() {
  local ad
  new_scratch "$FIX/run-config-suppress-restore" || { LEG_MSG="scratch"; return 1; }
  f_claude 1; ad="$CASE_ROOT/.supervisor/automate"
  OO_ITEM="$(sed -n 's/^- item: \([^ ]*\) .*/\1/p' "$CASE_RF" | head -n 1)"
  mkdir -p "$CASE_ROOT/$(dirname "$OO_ITEM")"
  printf '# Write-path guard\n\n## Status: pending\n\n## Goal\nWire the new hook.\n\n## Touches\n%s\ndocs/notes.md\n' "$2" > "$CASE_ROOT/$OO_ITEM"
  OO_FIM="${3:-}"
  if [ "$1" = 1 ]; then
    sed "1s/^# Automate Run: .*/# Automate Run: $OO_PAR-L1 — lane L1/" "$CASE_RF" > "$ad/$OO_PAR-L1.md" && rm -f "$CASE_RF" || { LEG_MSG="rename"; return 1; }
    CASE_RUN="$OO_PAR-L1"; CASE_RF="$ad/$CASE_RUN.md"
    mkdir -p "$CASE_DIR/primary/.supervisor/automate"
    jq -n --arg r "$CASE_RUN" --arg pa "$OO_PAR" --arg pr "$CASE_DIR/primary" \
      '{schema_version: 1, lane: "L1", run_id: $r, parent_run_id: $pa, primary: $pr, parallel: 1}' > "$CASE_ROOT/.supervisor/lane.json"
  fi
  OO_SEAMS="$CASE_DIR/seams.oo"; : > "$OO_SEAMS"
}
oo_env() { printf '%s\n' LOOMWRIGHT_ALLOW_GATE_CONFIG_EDITS=1 > "$OO_SEAMS"; }   # the relaunched launch's own env
oo_noenv() { : > "$OO_SEAMS"; }
oo_call() { # <driver> <args…> — one fresh-phase driver call; sets NC_OUT NC_RC NC_ERR
  local drv="$1"; shift
  NC_OUT="$(NS_FRESH=1 in_case "$drv" "$OO_SEAMS" bash "$drv" "$CASE_RF" "$@" 2>"$CASE_DIR/nc.err")"; NC_RC=$?
  NC_ERR="$(cat "$CASE_DIR/nc.err")"
}
oo_save() { # <driver> [<extra flag>] — --start run (the Launch Pad spawn), then a saved Launch Pad report naming $OO_BRIEF
  local ad="$CASE_ROOT/.supervisor/automate"
  oo_call "$1" --start run --session-id coord-1 ${2:+"$2"}
  [ "$NC_RC" = 0 ] && f_spawn_ok "$NC_OUT" plan launch-pad || { LEG_MSG="--start run ⇒ exit $NC_RC '${NC_OUT:0:160}' ${NC_ERR:0:160}"; return 1; }
  mkdir -p "$CASE_ROOT/.supervisor/jobs/pending"
  if [ -n "$OO_FIM" ]; then
    printf '# Brief\n\n## File Impact Map\n\n| Modify | Create |\n|---|---|\n| `%s` (the hook) | |\n' "$OO_FIM" > "$CASE_ROOT/$OO_BRIEF"
  else printf '# Brief\n' > "$CASE_ROOT/$OO_BRIEF"; fi
  printf 'LAUNCH_PAD_RESULT:\n  schema_version: 1\n  status: saved\n  saved_brief_path: %s\n  summary: PASS\n' "$OO_BRIEF" > "$ad/$CASE_RUN.launch-pad-result.md"
  oo_call "$1" --result "$(jq -cn --arg f "$ad/$CASE_RUN.launch-pad-result.md" '{launch_pad_result_file: $f, session_id: "lp-sess-1"}')" ${2:+"$2"}
}
oo_asked() { # <options json> <file it must name> — the AUT-OPTOUT ask, RUN not started
  [ "$NC_RC" = 0 ] && printf '%s' "$NC_OUT" | jq -e --argjson o "$1" --arg f "$2" '.do == "ask" and .step == "optout" and .gate == "AUT-OPTOUT"
      and .header == "AUT-OPTOUT" and .options == $o and (.questions | length) == 1 and (.question | contains($f))
      and (.question | contains("Nothing has been built yet")) and (.question | contains("ALLOW_GATE") | not)' >/dev/null 2>&1 \
    && ! grep -q 'auto_review suppressed' "$CASE_RF" && [ ! -e "$CASE_ROOT/.supervisor/automate/$CASE_RUN.config-backup.json" ]
}
oo_sup_ok() { # the Supervisor phase spawn on $OO_BRIEF, RUN's suppress line written
  [ "$NC_RC" = 0 ] && f_spawn_ok "$NC_OUT" run supervisor && grep -q 'auto_review suppressed' "$CASE_RF"
}
oo_answer() { oo_call "$1" --result "$(jq -cn --arg l "$2" '{answers: [$l]}')"; }
oo_dump() { printf "exit %s '%s' %s | %s" "$NC_RC" "${NC_OUT:0:220}" "${NC_ERR:0:200}" "$(sed -n '/^## Progress/,$p' "$CASE_RF" | tail -n 4 | tr '\n' '|')"; }

leg_oo1() {
  oo_case 1 loomwright/hooks/hooks.json || return 1
  oo_save "$1" || return 1
  oo_asked "$OO_LABELS" loomwright/hooks/hooks.json || { LEG_MSG="no AUT-OPTOUT ask before RUN: $(oo_dump)"; return 1; }
  printf '%s' "$NC_OUT" | jq -e '.question | contains("docs/notes.md") | not' >/dev/null 2>&1 || { LEG_MSG="an unguarded file was named: $(oo_dump)"; return 1; }
  ! grep -q 'gate opt-out:' "$CASE_RF" || { LEG_MSG="a gate opt-out line before any answer: $(oo_dump)"; return 1; }
}
leg_oo2() {
  leg_oo1 "$1" || return 1
  oo_answer "$1" "Relaunch with the opt-out"
  oo_asked "$OO_LABELS" loomwright/hooks/hooks.json && printf '%s' "$NC_OUT" | jq -e '.question | startswith("Your answer Relaunch with the opt-out reached this lane without the opt-out")' >/dev/null 2>&1 \
    && ! grep -q 'gate opt-out:' "$CASE_RF" || { LEG_MSG="relaunch answered without the env: $(oo_dump)"; return 1; }
  oo_env; oo_answer "$1" "Relaunch with the opt-out"
  oo_sup_ok && grep -q ' gate opt-out: set for this launch only (owner answered AUT-OPTOUT: Relaunch with the opt-out) — guarded: loomwright/hooks/hooks.json$' "$CASE_RF" \
    && in_order "$CASE_RF" 'gate opt-out: set for this launch only' 'auto_review suppressed' \
    || { LEG_MSG="relaunch answered in the relaunched launch: $(oo_dump)"; return 1; }
}
leg_oo3() {
  oo_case 1 loomwright/scripts/guard-backstop.sh || return 1
  oo_env; oo_save "$1" || return 1
  oo_sup_ok && grep -q " gate opt-out: set in this launch's environment — guarded: loomwright/scripts/guard-backstop.sh\$" "$CASE_RF" \
    || { LEG_MSG="the env set at launch: $(oo_dump)"; return 1; }
}
leg_oo4() {
  leg_oo1 "$1" || return 1
  oo_answer "$1" "Proceed anyway"
  [ "$NC_RC" = 2 ] && grep -q "is not an option of the AUT-OPTOUT question" <<<"$NC_ERR" && ! grep -q 'gate opt-out:' "$CASE_RF" \
    || { LEG_MSG="an unoffered label: $(oo_dump)"; return 1; }
  oo_answer "$1" "Go on without it"
  oo_sup_ok && grep -q ' gate opt-out: not set — going on without it (owner answered AUT-OPTOUT: Go on without it); a denied edit of a guarded file stops the item — guarded: loomwright/hooks/hooks.json$' "$CASE_RF" \
    || { LEG_MSG="go on without it: $(oo_dump)"; return 1; }
}
# OO4b — the declined answer holds for the pass: a later RUN entry in the same `picked` segment does not ask again
leg_oo4b() {
  local drv="$1"
  oo_case 1 loomwright/hooks/hooks.json || return 1
  oo_save "$drv" || return 1
  oo_asked "$OO_LABELS" loomwright/hooks/hooks.json || { LEG_MSG="first ask: $(oo_dump)"; return 1; }
  printf -- '- %s gate opt-out: not set — going on without it (owner answered AUT-OPTOUT: Go on without it); a denied edit of a guarded file stops the item — guarded: loomwright/hooks/hooks.json\n' "2026-12-19T00:00:00Z" >> "$CASE_RF"
  rm -f "$CASE_ROOT/.supervisor/automate/$CASE_RUN.next-step.json"
  oo_call "$drv" --start run --session-id coord-1
  oo_sup_ok || { LEG_MSG="re-entry after the recorded decline asked again: $(oo_dump)"; return 1; }
}
leg_oo5() {
  leg_oo1 "$1" || return 1
  oo_answer "$1" "Abort the item"
  [ "$NC_RC" = 0 ] && printf '%s' "$NC_OUT" | jq -e '.do == "park" and .pause_reason == "no_pr_stop"' >/dev/null 2>&1 \
    && grep -q ' ran /autonomous — no PR: user_aborted_at_gate_optout (the owner chose Abort the item at AUT-OPTOUT; guarded: loomwright/hooks/hooks.json)$' "$CASE_RF" \
    && grep -q ' parked no_pr_stop — user_aborted_at_gate_optout$' "$CASE_RF" && grep -qx -- '- pause_reason: no_pr_stop' "$CASE_RF" \
    && ! grep -q 'auto_review suppressed' "$CASE_RF" && [ ! -e "$CASE_ROOT/.supervisor/automate/$CASE_RUN.config-backup.json" ] \
    || { LEG_MSG="abort: $(oo_dump)"; return 1; }
}
leg_oo6() {
  oo_case 1 docs/other.md || return 1
  oo_save "$1" || return 1
  oo_sup_ok && ! grep -q 'gate opt-out:' "$CASE_RF" || { LEG_MSG="no guarded file: $(oo_dump)"; return 1; }
}
leg_oo7() {
  oo_case 1 docs/other.md .husky/pre-commit || return 1
  oo_save "$1" || return 1
  oo_asked "$OO_LABELS" .husky/pre-commit || { LEG_MSG="a guarded brief file: $(oo_dump)"; return 1; }
}
leg_oo10() {
  local top
  oo_case 1 config/oo-secret.txt || return 1
  top="$(git -C "$CASE_ROOT" rev-parse --show-toplevel 2>/dev/null)" || { LEG_MSG="toplevel"; return 1; }
  printf 'LOOMWRIGHT_GUARD_EXTRA_GLOBS=%s/config/*\n' "$top" > "$OO_SEAMS"
  oo_save "$1" || return 1
  oo_asked "$OO_LABELS" config/oo-secret.txt || { LEG_MSG="an absolute extra glob: $(oo_dump)"; return 1; }
}
leg_oo8() {
  oo_case 0 loomwright/hooks/hooks.json || return 1
  oo_save "$1" || return 1
  oo_asked '["Go on without it","Abort the item"]' loomwright/hooks/hooks.json \
    && printf '%s' "$NC_OUT" | jq -e '.question | contains("resume the run from a shell that sets the guard'"'"'s opt-out for that one launch")' >/dev/null 2>&1 \
    || { LEG_MSG="sequential run: $(oo_dump)"; return 1; }
}
leg_oo9() {
  oo_case 1 loomwright/hooks/hooks.json || return 1
  oo_save "$1" --non-interactive || return 1
  oo_sup_ok && grep -q ' gate opt-out: not set — going on without it (no one to ask: --non-interactive)' "$CASE_RF" \
    || { LEG_MSG="--non-interactive: $(oo_dump)"; return 1; }
}
for oo_l in oo1:"OO1: a lane item whose Touches names a guarded file, no opt-out in the launch ⇒ the AUT-OPTOUT ask with its three catalog labels naming the file, before RUN writes anything" \
            oo2:"OO2: Relaunch with the opt-out reaching a launch without it ⇒ asked again, nothing written; in the relaunched launch (env set) ⇒ \`gate opt-out: set for this launch only\` then the Supervisor phase" \
            oo3:"OO3: the launch already carries the opt-out ⇒ no ask, \`gate opt-out: set in this launch's environment\`, RUN runs" \
            oo4:"OO4: Go on without it ⇒ the going-on line and the Supervisor phase; an unoffered label is refused (exit 2, nothing written)" \
            oo4b:"OO4b: a Go on without it recorded in the pass ⇒ a later RUN entry does not ask again" \
            oo5:"OO5: Abort the item ⇒ the no-PR line user_aborted_at_gate_optout and the no_pr_stop park, nothing suppressed" \
            oo6:"OO6: no guarded file ⇒ no ask and no gate opt-out line" \
            oo7:"OO7: a guarded file named only by the brief's File Impact Map ⇒ asked, the file named" \
            oo8:"OO8: a sequential run ⇒ only Go on without it · Abort the item, the question says how to resume with the opt-out" \
            oo9:"OO9: --non-interactive ⇒ no ask, Go on without it recorded, RUN runs" \
            oo10:"OO10: an extra glob anchored to the absolute toplevel ⇒ asked, the file named"; do
  LEG_MSG=""
  if "leg_${oo_l%%:*}" "$DRIVER"; then ok "${oo_l#*:}"; else no "${oo_l#*:} — $LEG_MSG"; fi
done

# OO-M — each one-line edit turns its leg red
oo_mutant() { # <name> <leg> <mutant driver path or ""> <build error>
  if [ -z "$3" ]; then no "OO-M ($1): mutant not built: $4"; return; fi
  local leg; leg="$(printf '%s' "$2" | tr '[:lower:]' '[:upper:]')"
  LEG_MSG=""
  if "leg_$2" "$3"; then no "OO-M ($1): the mutant still passes $leg — the pin is vacuous"
  else ok "OO-M ($1): the mutant turns $leg red (${LEG_MSG:0:120})"; fi
}
oo_m="$(build_mutant oo-nogate '    ns_optout_gate "$brief"; rc=$?' '    rc=0' 2>"$WORK/oo.err")"
oo_mutant "delete the AUT-OPTOUT gate call in ns_run" oo1 "$oo_m" "$(cat "$WORK/oo.err")"
oo_m="$(build_mutant oo-envinv 'ns_optout_env_set() { [ "$(printenv "$NS_OPTOUT_ENV" 2>/dev/null)" = 1 ]; }' 'ns_optout_env_set() { false; }' 2>"$WORK/oo.err")"
oo_mutant "never read the launch's opt-out in ns_optout_env_set" oo3 "$oo_m" "$(cat "$WORK/oo.err")"
oo_m="$(build_mutant oo-nodecline '  ns_optout_declined && return 0' '  :' 2>"$WORK/oo.err")"
oo_mutant "drop the pass's recorded decline in ns_optout_gate" oo4b "$oo_m" "$(cat "$WORK/oo.err")"
