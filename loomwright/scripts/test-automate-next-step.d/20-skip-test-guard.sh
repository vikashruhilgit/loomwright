# test-automate-next-step.d/20-skip-test-guard.sh — part of test-automate-next-step.sh (TNS_PARTS / TNS_GROUPS / its
# `pg_want 20-skip-test-guard` line): `/automate --skip-test-guard` — the owner's explicit override of the unattended
# test-integrity guard gate — reaches every Supervisor, `/autonomous` and drain invocation the driver builds, and only
# when given. Outside a lane the record is `## Run Config`'s `- skip_test_guard: true` line (the flag writes it under
# the run lock, a bare call reads it); inside a lane the lane session's own command line is the only source. Sourced by
# the runner (its setup, helpers and counters); run directly — e.g. by run-pin-mutations.sh — it re-enters the runner.
if [ "${BASH_SOURCE[0]}" = "$0" ]; then
  exec "${BASH:-bash}" "$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)/test-automate-next-step.sh" --part 20-skip-test-guard
fi
#
# THE CASES: run-config-suppress-restore (--start run: the inline /autonomous spawn, the fresh Supervisor phase, the
# inline --continue of a checkpointed run), drain-owned-drain-started (--start drain: the owned drain inline and fresh),
# dismissed-fix-now-re-drain (the fix-now hand-off) and pick-time-token-ceiling-park (a PICK that parks before any
# spawn: the write under the lock). A `- skip_test_guard:` line is put into ## Run Config (sg_inject) where a leg needs one.
# Honest limit: a `/automate --resume` is modelled by deleting the driver's sidecar (what every --resume does to it).
# LEGS (AC9 of the unattended-runs-refuse-unarmed-test-guard brief; its Pin mutation turns SG-A red):
#   A1  --skip-test-guard on --start run ⇒ the inline /autonomous spawn ends --skip-test-guard; ONE
#       `- skip_test_guard: true` line, the last of ## Run Config
#   A2  that run, the sidecar wiped, no flag ⇒ the spawn still carries it, and no second line is written
#   A3  no flag, no line ⇒ the invocation is exactly today's and the run file names no skip_test_guard
#   A4  --cheap --skip-test-guard ⇒ `… --cheap --skip-test-guard` (the flag rides every --cheap site, after it)
#   A5  `- skip_test_guard: yes` ⇒ off, exactly ONE stderr warning naming the value
#   A6  the fresh Supervisor phase spawn (`/loomwright:supervisor job: <brief>`) carries it with the line, not without
#   A7  the inline `/loomwright:supervisor --continue task: <id>` of a checkpointed run carries it with the line, not without
#   B   the owned drain (inline and fresh) and the fix-now re-drain's drain_invocation end --skip-test-guard with the
#       line, and are exactly today's `/review-pr <pr> --until-mergeable --no-auto-postmortem` without it
#   L   a lane: a `- skip_test_guard: true` line in its ## Run Config is not read; its own command-line flag puts it on
#       the RUN spawn, ## Run Config untouched, and the RUN report's call without the flag still puts it on the drain
#   K   --start pick --skip-test-guard that parks token_ceiling: the line is in the run file the lock's release saw
#   R   --resume --skip-test-guard asks AUT-RESUME, writes no run file; the bare Continue answer writes the line
#   G   no line of the driver that names the override reads a config file or an environment variable
echo "-- SG. --skip-test-guard forwarded to every Supervisor, /autonomous and drain invocation; ## Run Config record"

SG_DRAIN_BASE="/review-pr https://github.com/vikashruhilgit/loomwright/pull/542 --until-mergeable --no-auto-postmortem"
sg_inject() { # <line> — <line> becomes the last line of the scratch run file's ## Run Config
  awk -v l="$1" '/^## / { if (c) print l; c = ($0 == "## Run Config") } { print } END { if (c) print l }' "$CASE_RF" > "$CASE_RF.t" \
    && mv "$CASE_RF.t" "$CASE_RF"
}
sg_cfg() { awk '/^## / { c = ($0 == "## Run Config"); next } c' "$CASE_RF"; }
sg_call() { # <driver> <args…> — one --inline-phases driver call (the real run-lock.sh); sets NC_OUT NC_RC NC_ERR
  local drv="$1"; shift
  NC_OUT="$(NS_REAL_LOCK=1 in_case "$drv" "$R_SEAMS" bash "$drv" "$CASE_RF" "$@" 2>"$CASE_DIR/nc.err")"; NC_RC=$?
  NC_ERR="$(cat "$CASE_DIR/nc.err")"
}
sg_inv() { printf '%s' "$NC_OUT" | jq -r '.invocation // .drain_invocation // empty' 2>/dev/null; }
sg_lines() { sg_cfg | grep -c '^- skip_test_guard:'; }
sg_wipe() { rm -f "$CASE_ROOT/.supervisor/automate/$CASE_RUN.next-step.json" "$CASE_ROOT/.supervisor/automate/$CASE_RUN.config-backup.json" "$CASE_ROOT/.supervisor/config.json"; }
SG_RUN_REPORT="$(sed -n "s/^call: --result '\(.*\)'\$/\1/p" "$FIX/run-config-suppress-restore/next-step.results" | head -n 1)"

# leg_sg_run <driver> — A1–A7 on the RUN spawn
leg_sg_run() {
  local drv="$1" it base n ad lp c want tid=2026-10-14-af39b
  # A1 — the flag writes the line once; the spawn carries it
  new_scratch "$FIX/run-config-suppress-restore" || { LEG_MSG="scratch"; return 1; }
  it="$(sed -n 's/^- item: \([^ ]*\) .*/\1/p' "$CASE_RF" | head -n 1)"; base="/autonomous --single-iteration --requirement $it"
  sg_call "$drv" --start run --session-id coord-1 --skip-test-guard
  [ "$NC_RC" = 0 ] && [ "$(sg_inv)" = "$base --skip-test-guard" ] || { LEG_MSG="A1 spawn ⇒ exit $NC_RC '$(sg_inv)' ${NC_ERR:0:200}"; return 1; }
  [ "$(sg_lines)" = 1 ] && [ "$(sg_cfg | grep -v '^[[:space:]]*$' | tail -n 1)" = "- skip_test_guard: true" ] \
    || { LEG_MSG="A1 ## Run Config: $(sg_cfg | tr '\n' '|')"; return 1; }
  # A2 — the sidecar wiped (a --resume), no flag: read back from ## Run Config, never written twice
  sg_wipe
  sg_call "$drv" --start run --session-id coord-2
  [ "$NC_RC" = 0 ] && [ "$(sg_inv)" = "$base --skip-test-guard" ] || { LEG_MSG="A2 bare resume ⇒ exit $NC_RC '$(sg_inv)' ${NC_ERR:0:200}"; return 1; }
  [ "$(sg_lines)" = 1 ] || { LEG_MSG="A2 a second skip_test_guard line: $(sg_cfg | tr '\n' '|')"; return 1; }
  # A3 — never given: today's invocation, nothing written
  new_scratch "$FIX/run-config-suppress-restore" || { LEG_MSG="scratch"; return 1; }
  sg_call "$drv" --start run --session-id coord-1
  [ "$NC_RC" = 0 ] && [ "$(sg_inv)" = "$base" ] && ! grep -q 'skip_test_guard\|skip-test-guard' "$CASE_RF" \
    || { LEG_MSG="A3 ⇒ exit $NC_RC '$(sg_inv)' cfg $(sg_cfg | tr '\n' '|')"; return 1; }
  # A4 — beside --cheap, after it
  new_scratch "$FIX/run-config-suppress-restore" || { LEG_MSG="scratch"; return 1; }
  sg_call "$drv" --start run --session-id coord-1 --cheap --skip-test-guard
  [ "$NC_RC" = 0 ] && [ "$(sg_inv)" = "$base --cheap --skip-test-guard" ] || { LEG_MSG="A4 ⇒ exit $NC_RC '$(sg_inv)' ${NC_ERR:0:200}"; return 1; }
  # A5 — an unrecognised value: off, one warning naming it
  new_scratch "$FIX/run-config-suppress-restore" || { LEG_MSG="scratch"; return 1; }
  sg_inject "- skip_test_guard: yes"
  sg_call "$drv" --start run --session-id coord-1
  n="$(printf '%s\n' "$NC_ERR" | grep -c "skip_test_guard_value_unrecognised: 'yes'")"
  [ "$NC_RC" = 0 ] && [ "$(sg_inv)" = "$base" ] && [ "$n" = 1 ] && [ "$(printf '%s\n' "$NC_OUT" | grep -c .)" = 1 ] \
    || { LEG_MSG="A5 ⇒ exit $NC_RC '$(sg_inv)' warnings $n ${NC_ERR:0:200}"; return 1; }
  # A6 — the fresh Supervisor phase spawn, after a saved Launch Pad report
  for c in on off; do
    want="/loomwright:supervisor job: .supervisor/jobs/pending/h.md"; [ "$c" = on ] && want="$want --skip-test-guard"
    new_scratch "$FIX/run-config-suppress-restore" || { LEG_MSG="scratch"; return 1; }
    [ "$c" = on ] && sg_inject "- skip_test_guard: true"
    f_claude 1; ad="$CASE_ROOT/.supervisor/automate"
    f_call "$drv" --start run --session-id coord-1
    [ "$NC_RC" = 0 ] && f_spawn_ok "$NC_OUT" plan launch-pad || { LEG_MSG="A6 $c fresh plan ⇒ exit $NC_RC '${NC_OUT:0:200}' ${NC_ERR:0:200}"; return 1; }
    mkdir -p "$CASE_ROOT/.supervisor/jobs/pending" && printf '# Brief\n' > "$CASE_ROOT/.supervisor/jobs/pending/h.md"
    lp="$(printf 'LAUNCH_PAD_RESULT:\n  schema_version: 1\n  status: saved\n  saved_brief_path: .supervisor/jobs/pending/h.md\n  summary: PASS\n')"
    printf '%s' "$lp" > "$ad/$CASE_RUN.launch-pad-result.md"
    f_call "$drv" --result "$(jq -cn --arg f "$ad/$CASE_RUN.launch-pad-result.md" '{launch_pad_result_file: $f, session_id: "lp-sess-1"}')"
    [ "$NC_RC" = 0 ] && f_spawn_ok "$NC_OUT" run supervisor && [ "$(sg_inv)" = "$want" ] \
      && printf '%s' "$NC_OUT" | jq -e --arg p "$want — When Supervisor finishes" '.prompt | startswith($p)' >/dev/null 2>&1 \
      || { LEG_MSG="A6 $c fresh supervisor ⇒ exit $NC_RC '$(sg_inv)' ${NC_ERR:0:200}"; return 1; }
  done
  # A7 — the inline --continue of a checkpointed Supervisor run
  for c in on off; do
    want="/loomwright:supervisor --continue task: $tid"; [ "$c" = on ] && want="$want --skip-test-guard"
    new_scratch "$FIX/run-config-suppress-restore" || { LEG_MSG="scratch"; return 1; }
    [ "$c" = on ] && sg_inject "- skip_test_guard: true"
    { printf -- '- 2026-10-14T09:20:00Z launch-pad saved .supervisor/jobs/pending/%s.md\n' "$tid"
      printf -- '- 2026-10-14T11:00:01Z ran /autonomous — no PR: checkpoint (Supervisor checkpointed; resume with /supervisor --continue task: %s)\n' "$tid"; } >> "$CASE_RF"
    mkdir -p "$CASE_ROOT/.supervisor/jobs/in-progress" && printf '# Brief\n' > "$CASE_ROOT/.supervisor/jobs/in-progress/$tid.md"
    sg_call "$drv" --start run --session-id coord-1
    [ "$NC_RC" = 0 ] && [ "$(sg_inv)" = "$want" ] || { LEG_MSG="A7 $c --continue ⇒ exit $NC_RC '$(sg_inv)' ${NC_ERR:0:200}"; return 1; }
  done
  return 0
}

# leg_sg_drain <driver> — B on the owned drain (inline and fresh) and the fix-now re-drain
leg_sg_drain() {
  local drv="$1" c want
  for c in on off; do
    want="$SG_DRAIN_BASE"; [ "$c" = on ] && want="$SG_DRAIN_BASE --skip-test-guard"
    new_scratch "$FIX/drain-owned-drain-started" || { LEG_MSG="scratch"; return 1; }
    [ "$c" = on ] && sg_inject "- skip_test_guard: true"
    sg_call "$drv" --start drain
    [ "$NC_RC" = 0 ] && printf '%s' "$NC_OUT" | jq -e '.what == "owned drain"' >/dev/null 2>&1 && [ "$(sg_inv)" = "$want" ] \
      || { LEG_MSG="$c inline drain ⇒ exit $NC_RC '$(sg_inv)' ${NC_ERR:0:200}"; return 1; }
    new_scratch "$FIX/drain-owned-drain-started" || { LEG_MSG="scratch"; return 1; }
    [ "$c" = on ] && sg_inject "- skip_test_guard: true"
    f_claude 1
    f_call "$drv" --start drain --session-id coord-1
    [ "$NC_RC" = 0 ] && f_spawn_ok "$NC_OUT" drain drain && [ "$(sg_inv)" = "$want" ] \
      && printf '%s' "$NC_OUT" | jq -e --arg p "$want — When the drain ends" '.prompt | startswith($p)' >/dev/null 2>&1 \
      || { LEG_MSG="$c fresh drain ⇒ exit $NC_RC '$(sg_inv)' ${NC_ERR:0:200}"; return 1; }
    new_scratch "$FIX/dismissed-fix-now-re-drain" || { LEG_MSG="scratch"; return 1; }
    [ "$c" = on ] && sg_inject "- skip_test_guard: true"
    grep -v '^call: --result\|^expect: none\|^env: NEXT_STEP_FROM= ' "$FIX/dismissed-fix-now-re-drain/next-step.results" > "$CASE_DIR/sg.results"
    drive "$FIX/dismissed-fix-now-re-drain" "$drv" "$CASE_DIR/sg.results"
    [ -z "$DRIVE_ERR" ] && printf '%s' "$LAST_OUT" | jq -e --arg i "${want/pull\/542/pull/555}" '.what == "fix-now re-drain" and .drain_invocation == $i' >/dev/null 2>&1 \
      || { LEG_MSG="$c fix-now ⇒ ${DRIVE_ERR:-} '$(printf '%s' "$LAST_OUT" | jq -r '.drain_invocation // .' 2>/dev/null | head -c 200)'"; return 1; }
  done
  return 0
}

# leg_sg_lane <driver> — L: inside a lane the lane session's own command line is the only source
leg_sg_lane() {
  local drv="$1" it base cfg0
  new_scratch "$FIX/run-config-suppress-restore" || { LEG_MSG="scratch"; return 1; }
  printf '{"schema_version":1,"lane":"L1"}\n' > "$CASE_ROOT/.supervisor/lane.json"
  it="$(sed -n 's/^- item: \([^ ]*\) .*/\1/p' "$CASE_RF" | head -n 1)"; base="/autonomous --single-iteration --requirement $it"
  sg_inject "- skip_test_guard: true"; cfg0="$(sg_cfg)"
  sg_call "$drv" --start run --session-id coord-1
  [ "$NC_RC" = 0 ] && [ "$(sg_inv)" = "$base" ] || { LEG_MSG="lane Run Config line read ⇒ exit $NC_RC '$(sg_inv)' ${NC_ERR:0:200}"; return 1; }
  new_scratch "$FIX/run-config-suppress-restore" || { LEG_MSG="scratch"; return 1; }
  printf '{"schema_version":1,"lane":"L1"}\n' > "$CASE_ROOT/.supervisor/lane.json"; cfg0="$(sg_cfg)"
  sg_call "$drv" --start run --session-id coord-1 --skip-test-guard
  [ "$NC_RC" = 0 ] && [ "$(sg_inv)" = "$base --skip-test-guard" ] && [ "$(sg_cfg)" = "$cfg0" ] \
    || { LEG_MSG="lane flag ⇒ exit $NC_RC '$(sg_inv)' cfg $(sg_cfg | tr '\n' '|') ${NC_ERR:0:200}"; return 1; }
  # the RUN report's call, no flag on it: the tail keeps the lane session's flag for the owned drain
  sg_call "$drv" --session-id coord-1 --result "$SG_RUN_REPORT"
  [ "$NC_RC" = 0 ] && printf '%s' "$NC_OUT" | jq -e '.what == "owned drain"' >/dev/null 2>&1 \
    && [ "$(sg_inv)" = "$SG_DRAIN_BASE --skip-test-guard" ] && [ "$(sg_cfg)" = "$cfg0" ] \
    || { LEG_MSG="lane drain after the RUN report ⇒ exit $NC_RC '$(sg_inv)' ${NC_ERR:0:200}"; return 1; }
  return 0
}

# leg_sg_lock <driver> — K: the line is written before the run lock's release on a PICK that parks before any spawn
leg_sg_lock() {
  local drv="$1"
  new_scratch "$FIX/pick-time-token-ceiling-park" || { LEG_MSG="scratch"; return 1; }
  printf '#!/usr/bin/env bash\n[ "$1" = release ] && cp "$RF" "%s"\nexit 0\n' "$CASE_DIR/at-release.md" > "$CASE_BIN/sglock" && chmod +x "$CASE_BIN/sglock"
  printf 'NEXT_STEP_LOCK_CMD=%s\n' "$CASE_BIN/sglock" > "$CASE_DIR/seams.sg"
  NC_OUT="$(in_case "$drv" "$CASE_DIR/seams.sg" bash "$drv" "$CASE_RF" --start pick --session-id auto-2026-10-15-040641 --skip-test-guard 2>"$CASE_DIR/nc.err")"; NC_RC=$?
  [ "$NC_RC" = 0 ] && printf '%s' "$NC_OUT" | jq -e '.do == "park" and .pause_reason == "token_ceiling"' >/dev/null 2>&1 \
    && [ -f "$CASE_DIR/at-release.md" ] && [ "$(grep -c '^- skip_test_guard: true$' "$CASE_DIR/at-release.md")" = 1 ] && [ "$(sg_lines)" = 1 ] \
    || { LEG_MSG="pick --skip-test-guard ⇒ exit $NC_RC '${NC_OUT:0:120}' at release: $(grep -c skip_test_guard "$CASE_DIR/at-release.md" 2>/dev/null) $(head -c 200 "$CASE_DIR/nc.err")"; return 1; }
  return 0
}

# leg_sg_resume <driver> — R: --resume --skip-test-guard asks AUT-RESUME and writes no run file; the bare Continue
# answer writes the line (the flag carried in the sidecar)
leg_sg_resume() {
  local drv="$1" ad
  new_scratch "$FIX/resume-glob-finalize" || { LEG_MSG="scratch"; return 1; }
  printf '%s\n' "$P_PR_MERGED" >> "$CASE_GH"; ad="$CASE_ROOT/.supervisor/automate"
  p_call "$drv" --resume "$ad" --session-id "$P_SID" --skip-test-guard
  [ "$NC_RC" = 0 ] && printf '%s' "$NC_OUT" | jq -e '.do == "ask" and .gate == "AUT-RESUME"' >/dev/null 2>&1 \
    && cmp -s "$FIX/resume-glob-finalize/input.md" "$CASE_RF" \
    || { LEG_MSG="--resume --skip-test-guard ⇒ exit $NC_RC '${NC_OUT:0:160}' run file $(cmp -s "$FIX/resume-glob-finalize/input.md" "$CASE_RF" && echo unchanged || echo WRITTEN)"; return 1; }
  ns_call "$drv" --result '{"answers":["Continue"]}'
  [ "$NC_RC" = 0 ] && [ "$(sg_cfg | grep -c '^- skip_test_guard: true$')" = 1 ] \
    || { LEG_MSG="bare Continue after --resume --skip-test-guard ⇒ exit $NC_RC '${NC_OUT:0:160}' cfg $(sg_cfg | tr '\n' '|') ${NC_ERR:0:200}"; return 1; }
  return 0
}

# leg_sg_grep — G: the override comes from the command line only (the brief's AC12, this driver's half)
leg_sg_grep() {
  local hits
  hits="$(grep -nE 'skip_test_guard|skip-test-guard|SKIPTG|NS_STG_REQ' "$DRIVER" | grep -E 'config\.json|\.supervisor/config|\$\{?LOOMWRIGHT_|getenv|ENVIRON|printenv' || true)"
  [ -z "$hits" ] || { LEG_MSG="a line naming the override reads a config file or the environment: ${hits:0:300}"; return 1; }
  return 0
}

LEG_MSG=""
if leg_sg_run "$DRIVER"; then ok "SG-A (A1–A7): --skip-test-guard writes ONE '- skip_test_guard: true' line and ends the inline /autonomous spawn; a bare call after a sidecar wipe still carries it; no flag ⇒ today's invocation and nothing written; it follows --cheap; '- skip_test_guard: yes' ⇒ off + ONE warning; the fresh Supervisor phase and the inline --continue carry it with the line and not without"
else no "SG-A: $LEG_MSG"; fi
LEG_MSG=""
if leg_sg_drain "$DRIVER"; then ok "SG-B: with the line the inline and fresh owned drain and the fix-now re-drain's drain_invocation end --skip-test-guard; without it they are exactly '/review-pr <pr> --until-mergeable --no-auto-postmortem'"
else no "SG-B: $LEG_MSG"; fi
LEG_MSG=""
if leg_sg_lane "$DRIVER"; then ok "SG-L: in a lane a '- skip_test_guard: true' Run Config line is not read; the lane session's own --skip-test-guard reaches the RUN spawn and, kept for the tail, the owned drain after it; Run Config untouched"
else no "SG-L: $LEG_MSG"; fi
LEG_MSG=""
if leg_sg_lock "$DRIVER"; then ok "SG-K: --start pick --skip-test-guard parking token_ceiling writes the line before the run lock's release"
else no "SG-K: $LEG_MSG"; fi
LEG_MSG=""
if leg_sg_resume "$DRIVER"; then ok "SG-R: --resume --skip-test-guard asks AUT-RESUME and writes no run file; the bare Continue answer writes '- skip_test_guard: true'"
else no "SG-R: $LEG_MSG"; fi
LEG_MSG=""
if leg_sg_grep; then ok "SG-G: no driver line naming the override reads a config file or an environment variable"
else no "SG-G: $LEG_MSG"; fi
