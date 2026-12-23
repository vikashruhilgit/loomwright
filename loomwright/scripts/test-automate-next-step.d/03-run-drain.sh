if [ "${BASH_SOURCE[0]}" = "$0" ]; then exec "${BASH:-bash}" "$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)/test-automate-next-step.sh" --part 03-run-drain; fi
echo "-- R. RUN and DRAIN (automate-speed/07)"
LEG_MSG=""
if leg_run_order "$DRIVER"; then ok "R1 (AC5): suppressed before the /autonomous spawn; restored byte-for-byte (backup deleted, original read backup-first) before the owned-drain spawn"
else no "R1 (AC5): $LEG_MSG"; fi
LEG_MSG=""
if leg_run_spawn_floor "$DRIVER"; then ok "R1b (#937): the run spawn's sidecar waits on run-result and records state.md's session at the spawn (bold form read); none, or a --continue spawn, ⇒ empty floor"
else no "R1b (#937): $LEG_MSG"; fi
LEG_MSG=""
if leg_drain_once "$DRIVER"; then ok "R2 (AC2): another owned-drain spawn for the pass ⇒ exit 2 drain_already_owned, nothing written (pending, after the report, sidecar gone)"
else no "R2 (AC2): $LEG_MSG"; fi
LEG_MSG=""
if leg_config_malformed "$DRIVER"; then ok "R3 (AC3): malformed config.json ⇒ exit 2 config_malformed before the spawn; config.json byte-unchanged, no backup, no line"
else no "R3 (AC3): $LEG_MSG"; fi
LEG_MSG=""
if leg_superseded "$DRIVER"; then ok "R4 (AC4): superseded_by_merge ⇒ byte-identical, no review-heal sidecar, no ledger line, awaiting_go park; an OPEN PR ⇒ nothing written"
else no "R4 (AC4): $LEG_MSG"; fi
LEG_MSG=""
if leg_bad_run_reports "$DRIVER"; then ok "R5: $(grep -c . <<<"$BAD_RUN") malformed RUN reports ⇒ exit 2, nothing written; a no-PR report ⇒ the pinned no-PR line, done/stopped, lock released"
else no "R5: $LEG_MSG"; fi
LEG_MSG=""
if leg_nested_run_reports "$DRIVER"; then ok "R5b (#616): $(grep -c . <<<"$NESTED_RUN") RUN reports with a nested object off its schema shape ⇒ exit 2 naming the key, nothing written; the GROUND_TRUTH_NESTED shape ⇒ accepted"
else no "R5b (#616): $LEG_MSG"; fi
LEG_MSG=""
if leg_bad_drain_reports "$DRIVER"; then ok "R6: $(grep -c . <<<"$BAD_DRAIN") malformed DRAIN reports (and a bare drain report) at the owned-drain spawn ⇒ exit 2, nothing written"
else no "R6: $LEG_MSG"; fi
LEG_MSG=""
if leg_run_idem "$DRIVER"; then ok "R7: the /autonomous and owned-drain spawns re-print, write nothing; the RUN report re-sent at the drain spawn / the no-PR done ⇒ re-print; a different one, or after the DRAIN report ⇒ exit 2; --start run at the drain spawn ⇒ exit 2"
else no "R7: $LEG_MSG"; fi
LEG_MSG=""
if leg_rate_hint "$DRIVER"; then ok "R8: unknown + a 429 STOP_FAILURE hint ⇒ rate_limit park with a separate reason_hint line; a row older than picked ⇒ no park"
else no "R8: $LEG_MSG"; fi
LEG_MSG=""
if leg_drain_replay "$DRIVER"; then ok "R9: the first DRAIN report re-sent at its tail's ask ⇒ the ask re-prints; re-sent at the fix-now spawn ⇒ the spawn re-prints, nothing written; the re-drain's own report proceeds"
else no "R9: $LEG_MSG"; fi
LEG_MSG=""
if leg_reserved_notes "$DRIVER"; then ok "R10: $(grep -c . <<<"$RESERVED_NOTES") reserved-prefix notes (progress_notes[] / progress_note) at the gate entry and the owned-drain spawn ⇒ exit 2 reserved_prefix, nothing written; mid-line ⇒ a note; still ONE owned drain"
else no "R10: $LEG_MSG"; fi
LEG_MSG=""
LEG_MSG=""
if leg_reader_prefixes "$DRIVER"; then ok "R12: all $RP_N ^-anchored ## Progress prefixes of the readers (phase-timing / read-token-ledger / /lanes cls / runfile / readiness / park-leaks) are reserved or a named exception; the doc names every reserved prefix"
else no "R12: $LEG_MSG"; fi
LEG_MSG=""
if leg_session_id "$DRIVER"; then ok "R11: --start run without / with a malformed --session-id ⇒ exit 2, nothing written; the loop's log parks rate_limit; no session id / no log at the check ⇒ ONE pinned skipped line"
else no "R11: $LEG_MSG"; fi
# leg_ready_sha_required <driver> — issue #1006: a READY report names the head it ended READY on. A READY DRAIN
# report without ready_sha (the first drain's, at the owned-drain spawn, and the fix-now re-drain's) and a READY
# legacy drain report without it (at the gate entry) ⇒ exit 2 naming ready_sha, nothing printed, .supervisor/
# byte-unchanged (run file, sidecars, review-heal sidecar); an ESCALATED DRAIN report, an ESCALATED legacy drain
# report and a no_terminal_block report without it are accepted as before
NS_RS_MSG_DRAIN='--result: a READY DRAIN report must carry ready_sha (the PR head the drain ended READY on) — nothing written'
NS_RS_MSG_LEGACY='--result: a READY drain report must carry ready_sha (the PR head the drain ended READY on) — nothing written'
ns_rs_refused() { # <what> <message> — the call just made was refused by the ready_sha rule, nothing written
  [ "$NC_RC" = 2 ] && [ -z "$NC_OUT" ] && grep -qF -- "$2" <<<"$NC_ERR" && [ "$s0" = "$(snapshot)" ] \
    || { LEG_MSG="$1 ⇒ exit $NC_RC '${NC_OUT:0:60}' ${NC_ERR:0:160} .supervisor/ $([ "$s0" = "$(snapshot)" ] && echo unchanged || echo CHANGED)"; return 1; }
}
leg_ready_sha_required() {
  local drv="$1" s0 sp a b sc
  # the first drain: R_DRAIN carries ready_sha; without it the owned-drain spawn refuses, and re-prints after
  new_scratch "$FIX/drain-owned-drain-started" || { LEG_MSG="scratch (first drain)"; return 1; }
  ns_call "$drv" --start drain; sp="$NC_OUT"; [ "$NC_RC" = 0 ] || { LEG_MSG="--start drain ⇒ exit $NC_RC"; return 1; }
  [ -n "$(printf '%s' "$R_DRAIN" | jq -r '.ready_sha // empty')" ] || { LEG_MSG="R_DRAIN carries no ready_sha — the leg's baseline is broken"; return 1; }
  s0="$(snapshot)"
  ns_call "$drv" --non-interactive --result "$(printf '%s' "$R_DRAIN" | jq -c 'del(.ready_sha)')"
  ns_rs_refused "a READY DRAIN report without ready_sha (first drain)" "$NS_RS_MSG_DRAIN" || return 1
  ns_call "$drv" --non-interactive --result "$(printf '%s' "$R_DRAIN" | jq -c '.ready_sha = ""')"
  ns_rs_refused "a READY DRAIN report with ready_sha \"\" (first drain)" "$NS_RS_MSG_DRAIN" || return 1
  ns_call "$drv"; [ "$NC_OUT" = "$sp" ] && [ "$s0" = "$(snapshot)" ] || { LEG_MSG="no-result call after the refusal did not re-print the spawn / wrote"; return 1; }
  # a malformed ready_sha keeps its own message (the new rule never masks it)
  ns_call "$drv" --non-interactive --result "$(printf '%s' "$R_DRAIN" | jq -c '.ready_sha = "not-hex"')"
  [ "$NC_RC" = 2 ] && grep -qF -- "malformed ready_sha 'not-hex'" <<<"$NC_ERR" && ! grep -qF 'must carry ready_sha' <<<"$NC_ERR" && [ "$s0" = "$(snapshot)" ] \
    || { LEG_MSG="a malformed ready_sha ⇒ exit $NC_RC ${NC_ERR:0:160}"; return 1; }
  # an ESCALATED DRAIN report without ready_sha is accepted as before
  ns_call "$drv" --non-interactive --result "$(printf '%s' "$R_DRAIN" | jq -c 'del(.ready_sha) | .review_heal_result |= sub("decision: READY"; "decision: ESCALATED")')"
  [ "$NC_RC" = 0 ] && ! grep -qF 'must carry ready_sha' <<<"$NC_ERR" && grep -qE -- '^- [0-9TZ:-]+ drain ESCALATED ' "$CASE_RF" \
    || { LEG_MSG="an ESCALATED DRAIN report without ready_sha ⇒ exit $NC_RC '${NC_OUT:0:80}' ${NC_ERR:0:160}"; return 1; }
  # the fix-now re-drain: its READY DRAIN report without ready_sha is refused at the fix-now spawn
  new_scratch "$FIX/dismissed-findings-decision-step" || { LEG_MSG="scratch (fix-now)"; return 1; }
  sc="$CASE_ROOT/.supervisor/automate/$CASE_RUN.review-heal-result.md"
  a="$(jq -cn --arg f "$sc" '{review_heal_result_file: $f, ready_sha: "0000000"}')"
  b="$(jq -cn --rawfile t "$sc" '{review_heal_result: $t}')"
  printf 'NEXT_STEP_FROM=drain-result\n' > "$CASE_DIR/seams.from"
  NC_OUT="$(in_case "$drv" "$CASE_DIR/seams.from" bash "$drv" "$CASE_RF" --result "$a" 2>"$CASE_DIR/nc.err")"; NC_RC=$?
  printf '%s' "$NC_OUT" | jq -e '.do == "ask"' >/dev/null 2>&1 || { LEG_MSG="first DRAIN report (fix-now case) ⇒ exit $NC_RC '${NC_OUT:0:100}' $(head -c 160 "$CASE_DIR/nc.err")"; return 1; }
  ns_call "$drv" --result '{"answers":["Fix all listed on this PR"]}'; sp="$NC_OUT"
  printf '%s' "$sp" | jq -e '.what == "fix-now re-drain"' >/dev/null 2>&1 || { LEG_MSG="Fix all listed ⇒ '${sp:0:100}'"; return 1; }
  s0="$(snapshot)"
  ns_call "$drv" --result "$b"
  ns_rs_refused "a READY re-drain DRAIN report without ready_sha (fix-now)" "$NS_RS_MSG_DRAIN" || return 1
  ns_call "$drv"; [ "$NC_OUT" = "$sp" ] && [ "$s0" = "$(snapshot)" ] || { LEG_MSG="no-result call after the fix-now refusal did not re-print the spawn / wrote"; return 1; }
  ns_call "$drv" --result "$(printf '%s' "$b" | jq -c '.ready_sha = "1111111"')"
  [ "$NC_RC" = 0 ] && grep -qE -- '^- [0-9TZ:-]+ fix-now re-drain READY ' "$CASE_RF" && grep -qE -- '^- ready_sha: 1111111 ' "$CASE_RF" \
    || { LEG_MSG="the re-drain's report with ready_sha ⇒ exit $NC_RC '${NC_OUT:0:100}' ${NC_ERR:0:120}"; return 1; }
  # a READY legacy drain report without ready_sha (absent / "") at the gate entry ⇒ refused; ESCALATED ⇒ accepted
  new_scratch "$FIX/park-first-ready-park" || { LEG_MSG="scratch (legacy)"; return 1; }
  : > "$CASE_DIR/seams.none"; s0="$(snapshot)"
  for r in '{"drain_result":"READY","termination_reason":"converged"}' '{"drain_result":"READY","termination_reason":"converged","ready_sha":""}'; do
    NC_OUT="$(in_case "$drv" "$CASE_DIR/seams.none" bash "$drv" "$CASE_RF" --result "$r" 2>"$CASE_DIR/nc.err")"; NC_RC=$?; NC_ERR="$(cat "$CASE_DIR/nc.err")"
    ns_rs_refused "the READY legacy drain report $r" "$NS_RS_MSG_LEGACY" || return 1
  done
  r='{"drain_result":"ESCALATED","termination_reason":"max_rounds"}'
  NC_OUT="$(in_case "$drv" "$CASE_DIR/seams.none" bash "$drv" "$CASE_RF" --non-interactive --result "$r" 2>"$CASE_DIR/nc.err")"; NC_RC=$?; NC_ERR="$(cat "$CASE_DIR/nc.err")"
  [ "$NC_RC" = 0 ] && ! grep -qF 'must carry ready_sha' <<<"$NC_ERR" && printf '%s' "$NC_OUT" | jq -e '.do == "park"' >/dev/null 2>&1 \
    || { LEG_MSG="an ESCALATED legacy drain report without ready_sha ⇒ exit $NC_RC '${NC_OUT:0:80}' ${NC_ERR:0:160}"; return 1; }
  # a no_terminal_block report (no ready_sha) is accepted as before: the PR reads OPEN ⇒ done stopped
  new_scratch "$FIX/drain-superseded-by-merge" || { LEG_MSG="scratch (no block)"; return 1; }
  printf '0\tpr view https://github.com/vikashruhilgit/loomwright/pull/305 --json state,mergedAt\t{"state":"OPEN","mergedAt":null}\n' > "$CASE_GH"
  printf 'NEXT_STEP_FROM=drain-result\n' > "$CASE_DIR/seams.from"
  NC_OUT="$(in_case "$drv" "$CASE_DIR/seams.from" bash "$drv" "$CASE_RF" --result '{"no_terminal_block":true}' 2>"$CASE_DIR/nc.err")"; NC_RC=$?
  [ "$NC_RC" = 0 ] && printf '%s' "$NC_OUT" | jq -e '.do == "done"' >/dev/null 2>&1 \
    || { LEG_MSG="a no_terminal_block report without ready_sha ⇒ exit $NC_RC '${NC_OUT:0:80}' $(head -c 160 "$CASE_DIR/nc.err")"; return 1; }
  return 0
}
LEG_MSG=""
if leg_ready_sha_required "$DRIVER"; then ok "R13 (#1006): a READY DRAIN report without ready_sha (first drain, fix-now re-drain) and a READY legacy drain report without it ⇒ exit 2 naming ready_sha, nothing written; malformed keeps its own message; ESCALATED / no_terminal_block without it ⇒ accepted"
else no "R13 (#1006): $LEG_MSG"; fi
# leg_trusted_root_escalated <driver> — drain refuses a trusted-root change (AC16): the owned drain's ESCALATED
# report with termination_reason trusted_root_changed parks the item through the existing escalated path (no new
# /automate code: the report's termination_reason only has to match the driver's acceptance regex) — the park
# instruction (pause_reason escalated), the run file's `drain ESCALATED (trusted_root_changed, …)` line, owned_drain_result
# ESCALATED and the `parked escalated` line
leg_trusted_root_escalated() {
  local drv="$1" r
  new_scratch "$FIX/drain-owned-drain-started" || { LEG_MSG="scratch"; return 1; }
  ns_call "$drv" --start drain; [ "$NC_RC" = 0 ] || { LEG_MSG="--start drain ⇒ exit $NC_RC"; return 1; }
  r="$(printf '%s' "$R_DRAIN" | jq -c 'del(.ready_sha) | .review_heal_result |= (sub("decision: READY"; "decision: ESCALATED") | sub("termination_reason: converged"; "termination_reason: trusted_root_changed"))')"
  case "$r" in *"decision: ESCALATED"*"termination_reason: trusted_root_changed"*) ;; *) LEG_MSG="the report was not rewritten — the leg's baseline is broken"; return 1 ;; esac
  ns_call "$drv" --non-interactive --result "$r"
  [ "$NC_RC" = 0 ] && printf '%s' "$NC_OUT" | jq -e '.do == "park" and .pause_reason == "escalated"' >/dev/null 2>&1 \
    || { LEG_MSG="the trusted_root_changed report ⇒ exit $NC_RC '${NC_OUT:0:120}' ${NC_ERR:0:160}"; return 1; }
  grep -qE -- '^- [0-9TZ:-]+ drain ESCALATED \(trusted_root_changed, ' "$CASE_RF" \
    && grep -qF -- 'owned_drain_result: ESCALATED' "$CASE_RF" \
    && grep -qE -- '^- [0-9TZ:-]+ parked escalated ' "$CASE_RF" \
    || { LEG_MSG="the run file does not show the reason / the escalated park: $(grep -E 'ESCALATED|parked' "$CASE_RF" | tr '\n' ' ' | head -c 300)"; return 1; }
  return 0
}
LEG_MSG=""
if leg_trusted_root_escalated "$DRIVER"; then ok "R14 (drain refuses a trusted-root change): an owned drain ESCALATED / trusted_root_changed parks through the escalated path; the run file shows the reason"
else no "R14: $LEG_MSG"; fi
# mutation control (Pin mutations): a scratch-copy driver whose termination_reason acceptance regex rejects `_root_`
# refuses the report, so R14 goes red (this brief never edits automate-next-step.sh)
if [ "${NS_SKIP_MUTANTS:-}" != 1 ]; then
  if M14="$(build_mutant tr-root '[[ "$v" =~ ^[A-Za-z0-9_-]{1,64}$ ]]' '[[ "$v" =~ ^[A-Za-z0-9_-]{1,64}$ && "$v" != *_root_* ]]')"; then
    LEG_MSG=""
    if leg_trusted_root_escalated "$M14"; then no "R14 MUTATION CONTROL: the regex rejecting _root_ left R14 green"
    else ok "R14 MUTATION CONTROL: a termination_reason regex rejecting _root_ ⇒ R14 red ($LEG_MSG)"; fi
  else no "R14 MUTATION CONTROL: mutant not built"; fi
fi
