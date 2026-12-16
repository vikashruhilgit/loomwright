# test-automate-next-step.d/19-tier-route.sh — part of test-automate-next-step.sh (TNS_PARTS / TNS_GROUPS / its
# `pg_want 19-tier-route` line): the driver's `tier` step routes each item by the script-made verdict of
# automate-helpers.sh tier (trivial / standard / risky), only in a run whose ## Run Config says `- tiering: on`.
# Sourced by the runner (its setup, helpers and counters); run directly it re-enters the runner for this part alone.
if [ "${BASH_SOURCE[0]}" = "$0" ]; then
  exec "${BASH:-bash}" "$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)/test-automate-next-step.sh" --part 19-tier-route
fi
#
# Every leg builds the run-config-suppress-restore scratch (its last line is the item's `picked` line), writes the
# item's requirement with a ## Touches set, commits the tree (origin/main pointing at it, so tier-brief resolves its
# base) and re-picks with the REAL fresh-phase driver (`--start pick`).
# LEGS:
#   TG1  (AC12, AC14)  trivial ⇒ the ## Current tier line, ONE `tier: trivial (…)` line, `tier brief written <b>`, the
#                      brief on disk, the Supervisor phase spawn on `job: <b>`, no Launch Pad spawn or session line
#   TG2  (AC13, AC21)  a standard item with `- tiering: on` prints the instruction a run with no tiering line prints,
#                      and writes only the tier step's two writes more
#   TG3  (AC17)        a trivial Supervisor phase reporting `error: tier_exceeded: <why>` ⇒ the pinned no-PR line,
#                      `tier: trivial → standard (<why>)`, ## Current's tier standard, then the Launch Pad spawn; any
#                      other error takes today's path (the no-PR line, no re-route)
#   TG4  (AC18)        `- tier: trivial` on a risky item ⇒ `tier_override_refused: … — tier stays risky`, the Launch Pad
#   TG5  (AC13, AC19)  `- tiering: off` runs no tier step (nothing tier-shaped written), the Launch Pad spawn
#   TG6  (AC15)        risky ⇒ the Launch Pad, then the Supervisor phase invocation carries --red-team; the gate's own
#                      code reads no tier (condition 6 re-classifies the diff with classify-risk.sh)
#   TG7  (AC14)        a trivial Supervisor phase that died with no PR re-picks onto `died phase resumed <the -trivial
#                      brief>` and its `job:` spawn, never a Launch Pad
#   TG8  (Task)        --inline-phases: the tier recorded with `route: standard — --inline-phases`, /autonomous spawned
#   TG9  (AC21)        a lane run file (.supervisor/lane.json) with `- tiering: on` runs no tier step
#   TG10 (AC15)        a risky item's died-phase resume keeps --red-team (the item's last tier record, not the segment's)
#   TG11 (AC17)        a died-resumed trivial phase reporting tier_exceeded is still re-planned
#   TG12               the re-plan returns the primary from the trivial feature/ branch to main first (trail-gate
#                      --from); an uncommitted tracked change refuses it: no re-plan, the pinned tier_exceeded no-PR
#                      line, then ONE `tier_exceeded not re-planned: <why>` line, then the no-PR stop
#   TG13               a checkpoint re-pick skips the tier step; its --continue spawn keeps a risky item's --red-team
#   TG-M               the brief's Pin mutations: each one-line edit turns its leg red
echo "-- TG. the tier step routes each item (automate-routes-each-item-by-tier)"
TG_SLUG=39b-run-lock-and-guard-arm
tg_new() { # <Run Config line or ""> <Touches body (printf %b)> — a fresh case; TG_ITEM set, the tree committed
  new_scratch "$FIX/run-config-suppress-restore" || { LEG_MSG="scratch"; return 1; }
  f_claude 1
  TG_ITEM="$(np_item)"
  if [ -n "$1" ]; then
    awk -v l="$1" '{ print } /^- auto_review_original: / { print l }' "$CASE_RF" > "$CASE_RF.t" && mv "$CASE_RF.t" "$CASE_RF"
  fi
  mkdir -p "$CASE_ROOT/${TG_ITEM%/*}" "$CASE_ROOT/src" "$CASE_ROOT/tests" "$CASE_ROOT/migrations"
  {
    echo "# Run lock and guard arm"; echo; echo "## Status: pending"; echo
    echo "**As an** owner,"; echo "**I want** the run lock armed,"; echo "**so that** it ships."; echo
    echo "## Acceptance Criteria"; echo "- [ ] it works"; echo
    echo "## Depends on"; echo "none"; echo; echo "## Touches"; printf '%b\n' "$2"
  } > "$CASE_ROOT/$TG_ITEM"
  printf 'a\n' > "$CASE_ROOT/src/a.ts"; printf 'b\n' > "$CASE_ROOT/src/b.ts"; printf 'c\n' > "$CASE_ROOT/src/c.ts"
  printf 'd\n' > "$CASE_ROOT/src/d.ts"; printf 't\n' > "$CASE_ROOT/tests/a.test.ts"; printf 'm\n' > "$CASE_ROOT/migrations/1.sql"
  ( cd "$CASE_ROOT" || exit 1; export HOME="$CASE_HOME"; eval "export $GIT_ENV"
    printf '.supervisor/\n' >> .git/info/exclude && git add -A && git commit -qm base \
      && git update-ref refs/remotes/origin/main HEAD && git symbolic-ref refs/remotes/origin/HEAD refs/remotes/origin/main ) >/dev/null 2>&1 \
    || { LEG_MSG="commit"; return 1; }
  TG_B=".supervisor/jobs/pending/$(date -u +%Y-%m-%d)-$TG_SLUG-trivial.md"
}
tg_pick() { # <driver> [flags…] — the --start pick re-pick (PICK's trail-gate reads no open trail PR)
  local d="$1"; shift
  printf '0\tpr list --state open *\t[]\n0\tpr list *\t[]\n' >> "$CASE_GH"
  f_call "$d" --start pick --non-interactive --session-id coord-1 "$@"
}
tg_seg() { awk -v p=" picked $TG_ITEM" 'index($0, p) { n = NR } { l[NR] = $0 } END { for (i = n + 1; i in l; i++) print l[i] }' "$CASE_RF"; }
tg_dump() { printf "exit %s '%s' %s | %s" "$NC_RC" "${NC_OUT:0:240}" "${NC_ERR:0:200}" "$(sed -n '/^## Current/,$p' "$CASE_RF" | tail -n 8 | tr '\n' '|')"; }
tg_inv() { printf '%s' "$NC_OUT" | jq -r '.invocation // empty' 2>/dev/null; }
tg_sup_report() { # <driver> <status> <error> — the Supervisor phase's report (no PR), through its result file
  local ad="$CASE_ROOT/.supervisor/automate"
  printf 'SUPERVISOR_RESULT:\n  schema_version: 1\n  task_id: x\n  status: %s\n  pr_url: null\n  error: "%s"\n  subtasks_completed: 1\n  subtasks_failed: 0\n  heal_loop_ran: false\n  summary: "tg"\n' "$2" "$3" > "$ad/$CASE_RUN.supervisor-result.md"
  f_call "$1" --session-id coord-1 --result "$(jq -cn --arg f "$ad/$CASE_RUN.supervisor-result.md" '{supervisor_result_file: $f, session_id: "sup-tg-1", status_reason: "failed", no_pr_why: "Supervisor failed at FINALIZE"}')"
}
TG_TRIV='src/a.ts\ntests/a.test.ts'

# TG1 — AC12 / AC14: trivial ⇒ tier-brief, then ONE Supervisor phase on it, no Launch Pad
leg_tg1() {
  local drv="$1"
  tg_new "- tiering: on" "$TG_TRIV" || return 1
  tg_pick "$drv"
  [ "$NC_RC" = 0 ] && f_spawn_ok "$NC_OUT" run supervisor && [ "$(tg_inv)" = "/loomwright:supervisor job: $TG_B --non-interactive" ] \
    && [ -f "$CASE_ROOT/$TG_B" ] && grep -qx -- '- tier: trivial | tier_reasons: 1 source, 1 test, 2 total; low risk' "$CASE_RF" \
    && [ "$(tg_seg | grep -cE '^- [0-9TZ:-]+ tier: trivial \(1 source, 1 test, 2 total; low risk\)$')" = 1 ] \
    && [ "$(tg_seg | grep -cxE -- "- [0-9TZ:-]+ tier brief written $TG_B")" = 1 ] \
    && ! grep -q 'phase=launch-pad\|launch-pad saved' "$CASE_RF" && ! grep -q 'launch-pad' <<<"$NC_OUT" \
    || { LEG_MSG="trivial ⇒ $(tg_dump)"; return 1; }
}
# TG2 — AC13: a standard item's instruction is today's; the only new writes are the tier step's two
tg_norm() { sed -e "s#$CASE_DIR#<case>#g" -e 's/[0-9]\{4\}-[0-9][0-9]-[0-9][0-9]T[0-9:]*Z/<ts>/g'; }
leg_tg2() {
  local drv="$1" o1 r1 o2 r2
  tg_new "" 'src/a.ts\nsrc/b.ts\nsrc/c.ts\nsrc/d.ts' || return 1
  tg_pick "$drv"; o1="$(printf '%s' "$NC_OUT" | tg_norm)"; r1="$(tg_norm < "$CASE_RF")"
  f_spawn_ok "$NC_OUT" plan launch-pad || { LEG_MSG="no tiering line ⇒ $(tg_dump)"; return 1; }
  tg_new "- tiering: on" 'src/a.ts\nsrc/b.ts\nsrc/c.ts\nsrc/d.ts' || return 1
  tg_pick "$drv"; o2="$(printf '%s' "$NC_OUT" | tg_norm)"
  r2="$(grep -v -e '^- tiering: on$' -e '^- tier: standard | tier_reasons: 4 source > 3$' -e '^- <ts> tier: standard (4 source > 3)$' < <(tg_norm < "$CASE_RF"))"
  [ -n "$o1" ] && [ "$o1" = "$o2" ] && [ "$r1" = "$r2" ] \
    && [ "$(grep -c '^- tier: standard | tier_reasons: 4 source > 3$' "$CASE_RF")" = 1 ] && [ "$(tg_seg | grep -c ' tier: standard (4 source > 3)$')" = 1 ] \
    || { LEG_MSG="standard differs: '${o1:0:120}' vs '${o2:0:120}' / run file $(diff <(printf '%s\n' "$r1") <(printf '%s\n' "$r2") | head -n 6 | tr '\n' '|')"; return 1; }
}
# TG3 — AC17: tier_exceeded ⇒ re-planned as standard (a fresh Launch Pad); any other error ⇒ today's no-PR path
leg_tg3() {
  local drv="$1" err="${2:-tier_exceeded: outside Touches: other.ts}" w
  tg_new "- tiering: on" "$TG_TRIV" || return 1
  tg_pick "$drv"; f_spawn_ok "$NC_OUT" run supervisor || { LEG_MSG="no Supervisor spawn ⇒ $(tg_dump)"; return 1; }
  tg_sup_report "$drv" failed "$err"
  if [ "${err#tier_exceeded}" != "$err" ]; then
    w="${err#tier_exceeded: }"
    [ "$NC_RC" = 0 ] && f_spawn_ok "$NC_OUT" plan launch-pad \
      && [ "$(tg_seg | grep -cxF -- "$(tg_seg | grep -F ' ran /autonomous — no PR: ' | head -n 1)")" = 1 ] \
      && grep -qE -- "^- [0-9TZ:-]+ ran /autonomous — no PR: tier_exceeded \\($w\\)\$" < <(tg_seg) \
      && [ "$(tg_seg | grep -cE -- "^- [0-9TZ:-]+ tier: trivial → standard \\($w\\)\$")" = 1 ] \
      && grep -qxF -- "- tier: standard | tier_reasons: trivial → standard ($w)" "$CASE_RF" \
      && [ "$(tg_seg | awk '/ ran \/autonomous — no PR: / { r = NR } / tier: trivial → standard / { t = NR } END { print (r && t == r + 1) }')" = 1 ] \
      || { LEG_MSG="tier_exceeded ⇒ $(tg_dump)"; return 1; }
  else
    ! f_spawn_ok "$NC_OUT" plan launch-pad && ! grep -q 'tier: trivial → standard' "$CASE_RF" \
      && grep -qE -- '^- [0-9TZ:-]+ ran /autonomous — no PR: failed \(' < <(tg_seg) \
      || { LEG_MSG="another error ⇒ $(tg_dump)"; return 1; }
  fi
}
# TG4 — AC18: --tier trivial (## Run Config `- tier: trivial`) never lowers a risky verdict
leg_tg4() {
  local drv="$1"
  tg_new "- tiering: on" 'src/auth/login.ts' || return 1
  awk '{ print } /^- tiering: on$/ { print "- tier: trivial" }' "$CASE_RF" > "$CASE_RF.t" && mv "$CASE_RF.t" "$CASE_RF"
  tg_pick "$drv"
  [ "$NC_RC" = 0 ] && f_spawn_ok "$NC_OUT" plan launch-pad \
    && [ "$(tg_seg | grep -cE '^- [0-9TZ:-]+ tier_override_refused: classify-risk: .*auth.* — tier stays risky$')" = 1 ] \
    && grep -qE '^- tier: risky \| tier_reasons: tier_override_refused: ' "$CASE_RF" && [ ! -e "$CASE_ROOT/$TG_B" ] \
    || { LEG_MSG="refused override ⇒ $(tg_dump)"; return 1; }
}
# TG5 — AC13 / AC19: `- tiering: off` ⇒ no tier step
leg_tg5() {
  local drv="$1"
  tg_new "- tiering: off" "$TG_TRIV" || return 1
  tg_pick "$drv"
  [ "$NC_RC" = 0 ] && f_spawn_ok "$NC_OUT" plan launch-pad && ! grep -qE '^- tier: |^- [0-9TZ:-]+ tier' "$CASE_RF" && [ ! -e "$CASE_ROOT/$TG_B" ] \
    || { LEG_MSG="tiering off ⇒ $(tg_dump)"; return 1; }
}
# TG6 — AC15: risky ⇒ today's route plus --red-team on the Supervisor phase; the gate reads no tier
leg_tg6() {
  local drv="$1" ad b=".supervisor/jobs/pending/2026-12-15-tg-risky.md"
  tg_new "- tiering: on" 'migrations/1.sql\nsrc/a.ts' || return 1
  tg_pick "$drv"; ad="$CASE_ROOT/.supervisor/automate"
  f_spawn_ok "$NC_OUT" plan launch-pad && grep -qE '^- [0-9TZ:-]+ tier: risky \(classify-risk: .*migrations/' < <(tg_seg) \
    || { LEG_MSG="risky ⇒ no Launch Pad: $(tg_dump)"; return 1; }
  mkdir -p "$CASE_ROOT/.supervisor/jobs/pending" && printf '# Brief\n\n## Task\ntg\n' > "$CASE_ROOT/$b"
  printf 'LAUNCH_PAD_RESULT:\n  schema_version: 1\n  status: saved\n  saved_brief_path: %s\n  summary: PASS\n' "$b" > "$ad/$CASE_RUN.launch-pad-result.md"
  f_call "$drv" --session-id coord-1 --result "$(jq -cn --arg f "$ad/$CASE_RUN.launch-pad-result.md" '{launch_pad_result_file: $f, session_id: "lp-tg-1"}')"
  [ "$NC_RC" = 0 ] && f_spawn_ok "$NC_OUT" run supervisor && [ "$(tg_inv)" = "/loomwright:supervisor job: $b --non-interactive --red-team" ] \
    && printf '%s' "$NC_OUT" | jq -e '.prompt | contains("--red-team")' >/dev/null 2>&1 \
    && [ "$(awk '/^ns_gate_eval\(\) \{/,/^}/' "$drv" | grep -c 'tier')" = 0 ] \
    || { LEG_MSG="risky Supervisor phase ⇒ $(tg_dump)"; return 1; }
}
# TG7 — AC14: a trivial Supervisor phase that died with no PR resumes on the -trivial brief
leg_tg7() {
  local drv="$1"
  tg_new "- tiering: on" "$TG_TRIV" || return 1
  tg_pick "$drv"; f_spawn_ok "$NC_OUT" run supervisor || { LEG_MSG="no Supervisor spawn ⇒ $(tg_dump)"; return 1; }
  f_call "$drv" --session-id coord-1 --result '{"status_reason":"phase_died","no_pr_why":"phase-wait: died — the session ended without writing its result sidecar","session_id":"sup-tg-2"}'
  grep -q 'ran /autonomous — no PR: phase_died (' "$CASE_RF" || { LEG_MSG="no died line ⇒ $(tg_dump)"; return 1; }
  tg_pick "$drv"
  [ "$NC_RC" = 0 ] && f_spawn_ok "$NC_OUT" run supervisor && [ "$(tg_inv)" = "/loomwright:supervisor job: $TG_B --non-interactive" ] \
    && grep -qE -- "^- [0-9TZ:-]+ died phase resumed $(printf '%s' "$TG_B" | sed 's/[.]/\\./g') — job: " < <(tg_seg) \
    && ! grep -q 'launch-pad' <<<"$NC_OUT" && [ "$(tg_seg | grep -c ' tier')" = 0 ] \
    || { LEG_MSG="died trivial re-pick ⇒ $(tg_dump)"; return 1; }
}
# TG8 — the --inline-phases limit: the tier recorded, today's route
leg_tg8() {
  local drv="$1"
  tg_new "- tiering: on" "$TG_TRIV" || return 1
  printf '0\tpr list --state open *\t[]\n0\tpr list *\t[]\n' >> "$CASE_GH"
  NC_OUT="$(NS_REAL_LOCK=1 in_case "$drv" "$R_SEAMS" bash "$drv" "$CASE_RF" --start pick --non-interactive --session-id coord-1 2>"$CASE_DIR/nc.err")"; NC_RC=$?
  [ "$NC_RC" = 0 ] && [ "$(printf '%s' "$NC_OUT" | jq -r '.step // empty' 2>/dev/null)" = run ] && grep -q '^/autonomous --single-iteration' < <(tg_inv) \
    && [ "$(tg_seg | grep -cE '^- [0-9TZ:-]+ tier: trivial \(.*\); route: standard — --inline-phases$')" = 1 ] && [ ! -e "$CASE_ROOT/$TG_B" ] \
    || { LEG_MSG="inline ⇒ $(tg_dump) $(head -c 200 "$CASE_DIR/nc.err")"; return 1; }
}

# TG9 — AC21: a lane run file (.supervisor/lane.json) carrying `- tiering: on` runs no tier step (ns_tiering_on's
# `! ns_lane` guard): no tier line, no ## Current tier line, no tier brief, the Launch Pad spawn
leg_tg9() {
  local drv="$1"
  tg_new "- tiering: on" "$TG_TRIV" || return 1
  jq -n '{schema_version: 1, lane: "L1", run_id: "x", parent_run_id: "y", primary: "/nonexistent", parallel: 1}' > "$CASE_ROOT/.supervisor/lane.json"
  tg_pick "$drv"
  [ "$NC_RC" = 0 ] && f_spawn_ok "$NC_OUT" plan launch-pad && ! grep -qE '^- tier: |^- [0-9TZ:-]+ tier' "$CASE_RF" && [ ! -e "$CASE_ROOT/$TG_B" ] \
    || { LEG_MSG="lane with tiering on ⇒ $(tg_dump)"; return 1; }
}
# TG10 — AC15 across a resume: a risky item's Supervisor phase that died with no PR re-picks onto `died phase
# resumed` (no tier line in that segment) and its spawn still carries --red-team (the item's last tier record)
leg_tg10() {
  local drv="$1" ad b=".supervisor/jobs/pending/2026-12-15-tg-risky.md"
  tg_new "- tiering: on" 'migrations/1.sql\nsrc/a.ts' || return 1
  tg_pick "$drv"; ad="$CASE_ROOT/.supervisor/automate"
  f_spawn_ok "$NC_OUT" plan launch-pad || { LEG_MSG="risky ⇒ no Launch Pad: $(tg_dump)"; return 1; }
  mkdir -p "$CASE_ROOT/.supervisor/jobs/pending" && printf '# Brief\n\n## Task\ntg\n' > "$CASE_ROOT/$b"
  printf 'LAUNCH_PAD_RESULT:\n  schema_version: 1\n  status: saved\n  saved_brief_path: %s\n  summary: PASS\n' "$b" > "$ad/$CASE_RUN.launch-pad-result.md"
  f_call "$drv" --session-id coord-1 --result "$(jq -cn --arg f "$ad/$CASE_RUN.launch-pad-result.md" '{launch_pad_result_file: $f, session_id: "lp-tg-1"}')"
  [ "$(tg_inv)" = "/loomwright:supervisor job: $b --non-interactive --red-team" ] || { LEG_MSG="first spawn ⇒ $(tg_dump)"; return 1; }
  f_call "$drv" --session-id coord-1 --result '{"status_reason":"phase_died","no_pr_why":"phase-wait: died — the session ended without writing its result sidecar","session_id":"sup-tg-3"}'
  tg_pick "$drv"
  [ "$NC_RC" = 0 ] && f_spawn_ok "$NC_OUT" run supervisor && [ "$(tg_inv)" = "/loomwright:supervisor job: $b --non-interactive --red-team" ] \
    && grep -qE -- "^- [0-9TZ:-]+ died phase resumed " < <(tg_seg) && [ "$(tg_seg | grep -c ' tier')" = 0 ] \
    || { LEG_MSG="died risky re-pick ⇒ $(tg_dump)"; return 1; }
}
# TG11 — AC17 across a resume: a died-resumed trivial Supervisor phase reporting tier_exceeded is re-planned (plan),
# never the plain no-PR stop
leg_tg11() {
  local drv="$1" w="outside Touches: other.ts"
  tg_new "- tiering: on" "$TG_TRIV" || return 1
  tg_pick "$drv"; f_spawn_ok "$NC_OUT" run supervisor || { LEG_MSG="no Supervisor spawn ⇒ $(tg_dump)"; return 1; }
  f_call "$drv" --session-id coord-1 --result '{"status_reason":"phase_died","no_pr_why":"phase-wait: died — the session ended without writing its result sidecar","session_id":"sup-tg-4"}'
  tg_pick "$drv"; grep -qE -- "^- [0-9TZ:-]+ died phase resumed " < <(tg_seg) || { LEG_MSG="no died resume ⇒ $(tg_dump)"; return 1; }
  printf '0\tpr list --state open *\t[]\n' >> "$CASE_GH"
  tg_sup_report "$drv" failed "tier_exceeded: $w"
  [ "$NC_RC" = 0 ] && f_spawn_ok "$NC_OUT" plan launch-pad \
    && [ "$(tg_seg | grep -cE -- "^- [0-9TZ:-]+ tier: trivial → standard \\($w\\)\$")" = 1 ] \
    && grep -qxF -- "- tier: standard | tier_reasons: trivial → standard ($w)" "$CASE_RF" \
    || { LEG_MSG="died-resumed tier_exceeded ⇒ $(tg_dump)"; return 1; }
}
# TG12 — the re-plan starts from the base: the trivial phase left the primary on its unpublished feature/ branch;
# the re-route runs PICK's sync (trail-gate --from that branch) and Launch Pad is spawned on main. With an
# uncommitted tracked change the sync refuses (never a reset or a stash): no re-plan — the pinned `ran /autonomous —
# no PR: tier_exceeded (<why>)` line still lands, the reason on the next line — then the no-PR stop (arg 2 = dirty)
leg_tg12() {
  local drv="$1" mode="${2:-clean}" fb="feature/$TG_SLUG-trivial" cur
  tg_new "- tiering: on" "$TG_TRIV" || return 1
  ( cd "$CASE_ROOT" || exit 1; export HOME="$CASE_HOME"; eval "export $GIT_ENV"
    git init -q --bare "$CASE_DIR/origin.git" && git remote add origin "$CASE_DIR/origin.git" && git push -q origin HEAD:refs/heads/main \
      && git fetch -q origin && git symbolic-ref refs/remotes/origin/HEAD refs/remotes/origin/main ) >/dev/null 2>&1 || { LEG_MSG="origin"; return 1; }
  tg_pick "$drv"; f_spawn_ok "$NC_OUT" run supervisor || { LEG_MSG="no Supervisor spawn ⇒ $(tg_dump)"; return 1; }
  ( cd "$CASE_ROOT" || exit 1; export HOME="$CASE_HOME"; eval "export $GIT_ENV"
    git checkout -qb "$fb" && printf 'o\n' > other.ts && git add other.ts && git commit -qm trivial ) >/dev/null 2>&1 || { LEG_MSG="feature branch"; return 1; }
  [ "$mode" = dirty ] && printf 'dirty\n' >> "$CASE_ROOT/src/a.ts"
  printf '0\tpr list --state open *\t[]\n' >> "$CASE_GH"
  tg_sup_report "$drv" failed "tier_exceeded: outside Touches: other.ts"
  cur="$(git -C "$CASE_ROOT" symbolic-ref -q --short HEAD 2>/dev/null)"
  if [ "$mode" = clean ]; then
    [ "$NC_RC" = 0 ] && f_spawn_ok "$NC_OUT" plan launch-pad && [ "$cur" = main ] \
      && git -C "$CASE_ROOT" rev-parse -q --verify "refs/heads/$fb" >/dev/null \
      && [ "$(tg_seg | grep -cE -- '^- trail-gate: clear — no open trail PR; (synced — main at |sync skipped — already synced)')" = 1 ] \
      || { LEG_MSG="clean ⇒ on '$cur' $(tg_dump)"; return 1; }
  else
    [ "$NC_RC" = 0 ] && ! f_spawn_ok "$NC_OUT" plan launch-pad && [ "$cur" = "$fb" ] && ! grep -q 'tier: trivial → standard' "$CASE_RF" \
      && [ "$(grep -cxE -- "- [0-9TZ:-]+ ran /autonomous — no PR: tier_exceeded \(outside Touches: other\.ts\)" < <(tg_seg))" = 1 ] \
      && [ "$(grep -c ' ran /autonomous — no PR: ' < <(tg_seg))" = 1 ] \
      && grep -qE -- "^- [0-9TZ:-]+ tier_exceeded not re-planned: the checkout is on $fb, not main \(.*uncommitted changes.*\); the Supervisor phase reported failed \(Supervisor failed at FINALIZE\)\$" < <(tg_seg) \
      && [ "$(tg_seg | awk '/ ran \/autonomous — no PR: / { r = NR } / tier_exceeded not re-planned: / { t = NR } END { print (r && t == r + 1) }')" = 1 ] \
      && grep -qx 'dirty' <(tail -n 1 "$CASE_ROOT/src/a.ts") \
      || { LEG_MSG="dirty ⇒ on '$cur' $(tg_dump)"; return 1; }
  fi
}
# TG13 — a checkpointed pass bypasses the tier step (ns_picked's checkpoint guard) and its --continue spawn keeps the
# risky item's --red-team
leg_tg13() {
  local drv="$1" ad tid=tgcp b=".supervisor/jobs/pending/2026-12-15-tg-risky.md"
  tg_new "- tiering: on" 'migrations/1.sql\nsrc/a.ts' || return 1
  tg_pick "$drv"; ad="$CASE_ROOT/.supervisor/automate"
  f_spawn_ok "$NC_OUT" plan launch-pad || { LEG_MSG="risky ⇒ no Launch Pad: $(tg_dump)"; return 1; }
  mkdir -p "$CASE_ROOT/.supervisor/jobs/pending" && printf '# Brief\n\n## Task\ntg\n' > "$CASE_ROOT/$b"
  printf 'LAUNCH_PAD_RESULT:\n  schema_version: 1\n  status: saved\n  saved_brief_path: %s\n  summary: PASS\n' "$b" > "$ad/$CASE_RUN.launch-pad-result.md"
  f_call "$drv" --session-id coord-1 --result "$(jq -cn --arg f "$ad/$CASE_RUN.launch-pad-result.md" '{launch_pad_result_file: $f, session_id: "lp-tg-2"}')"
  f_spawn_ok "$NC_OUT" run supervisor || { LEG_MSG="no Supervisor spawn ⇒ $(tg_dump)"; return 1; }
  mkdir -p "$CASE_ROOT/.supervisor/jobs/in-progress" && mv "$CASE_ROOT/$b" "$CASE_ROOT/.supervisor/jobs/in-progress/$tid.md"
  f_call "$drv" --session-id coord-1 --result "$(jq -cn --arg t "$tid" '{status_reason: "checkpoint", no_pr_why: ("Supervisor checkpointed at Phase 3 EXECUTE; resume with /supervisor --continue task: " + $t), session_id: "sup-tg-5"}')"
  tg_pick "$drv"
  [ "$NC_RC" = 0 ] && f_spawn_ok "$NC_OUT" run supervisor && [ "$(tg_inv)" = "/loomwright:supervisor --continue task: $tid --non-interactive --red-team" ] \
    && [ "$(tg_seg | grep -c ' tier')" = 0 ] \
    || { LEG_MSG="checkpoint re-pick ⇒ $(tg_dump)"; return 1; }
}

LEG_MSG=""; if leg_tg1 "$DRIVER"; then ok "TG1 (AC12/AC14): trivial ⇒ ## Current tier line, ONE tier line, 'tier brief written <b>', the brief on disk, ONE Supervisor phase spawn on job: <b>, no Launch Pad"
else no "TG1: $LEG_MSG"; fi
LEG_MSG=""; if leg_tg2 "$DRIVER"; then ok "TG2 (AC13): a standard item with '- tiering: on' prints the instruction a run with no tiering line prints; the run file differs only by the tier step's two writes"
else no "TG2: $LEG_MSG"; fi
LEG_MSG=""; if leg_tg3 "$DRIVER"; then ok "TG3 (AC17): a tier_exceeded report ⇒ the pinned no-PR line, then ONE 'tier: trivial → standard (<why>)' line, ## Current tier standard, the Launch Pad spawn"
else no "TG3: $LEG_MSG"; fi
LEG_MSG=""; if leg_tg3 "$DRIVER" "write_seat_tampered"; then ok "TG3b (AC17): any other SUPERVISOR_RESULT error on a trivial item ⇒ today's no-PR path, no re-route"
else no "TG3b: $LEG_MSG"; fi
LEG_MSG=""; if leg_tg4 "$DRIVER"; then ok "TG4 (AC18): '- tier: trivial' on a risky item ⇒ 'tier_override_refused: … — tier stays risky', the Launch Pad spawn, no tier brief"
else no "TG4: $LEG_MSG"; fi
LEG_MSG=""; if leg_tg5 "$DRIVER"; then ok "TG5 (AC13/AC19): '- tiering: off' ⇒ no tier step, nothing tier-shaped written, the Launch Pad spawn"
else no "TG5: $LEG_MSG"; fi
LEG_MSG=""; if leg_tg6 "$DRIVER"; then ok "TG6 (AC15): risky ⇒ the Launch Pad, then the Supervisor phase invocation ends --red-team; ns_gate_eval reads no tier"
else no "TG6: $LEG_MSG"; fi
LEG_MSG=""; if leg_tg7 "$DRIVER"; then ok "TG7 (AC14): a trivial Supervisor phase that died with no PR ⇒ the re-pick resumes 'died phase resumed <the -trivial brief>' with its job: spawn, no Launch Pad, no second tier step"
else no "TG7: $LEG_MSG"; fi
LEG_MSG=""; if leg_tg8 "$DRIVER"; then ok "TG8: --inline-phases ⇒ the tier recorded with 'route: standard — --inline-phases', /autonomous spawned, no tier brief"
else no "TG8: $LEG_MSG"; fi
LEG_MSG=""; if leg_tg9 "$DRIVER"; then ok "TG9 (AC21): a lane run file (.supervisor/lane.json) with '- tiering: on' ⇒ no tier step, nothing tier-shaped written, the Launch Pad spawn"
else no "TG9: $LEG_MSG"; fi
LEG_MSG=""; if leg_tg10 "$DRIVER"; then ok "TG10 (AC15): a risky item's died-phase resume (no tier line in its segment) ⇒ the resumed Supervisor spawn still carries --red-team"
else no "TG10: $LEG_MSG"; fi
LEG_MSG=""; if leg_tg11 "$DRIVER"; then ok "TG11 (AC17): a died-resumed trivial phase reporting tier_exceeded ⇒ 'tier: trivial → standard (<why>)', the Launch Pad spawn"
else no "TG11: $LEG_MSG"; fi
LEG_MSG=""; if leg_tg12 "$DRIVER"; then ok "TG12: tier_exceeded with the primary on the trivial feature/ branch ⇒ trail-gate --from returns it to main (the branch kept), then the Launch Pad spawn"
else no "TG12: $LEG_MSG"; fi
LEG_MSG=""; if leg_tg12 "$DRIVER" dirty; then ok "TG12b: the same with an uncommitted tracked change ⇒ the sync refuses (the change kept), no re-plan, the no-PR stop names why"
else no "TG12b: $LEG_MSG"; fi
LEG_MSG=""; if leg_tg13 "$DRIVER"; then ok "TG13: a risky item's checkpoint re-pick ⇒ no tier step, the --continue task: spawn still carries --red-team"
else no "TG13: $LEG_MSG"; fi

tg_mutant() { # <name> <leg> <anchor> <replacement> [<leg arg>] — each pin is load-bearing: its mutant turns its leg red
  local m n="$1" leg="$2" a="$3" r="$4"; shift 4
  if m="$(build_mutant "tg-$n" "$a" "$r" 2>"$WORK/tg.err")"; then
    LEG_MSG=""
    if "$leg" "$m" "$@"; then no "TG-M ($n): the mutant still passes $leg — the pin is vacuous"
    else ok "TG-M ($n): the mutant turns $leg red (${LEG_MSG:0:120})"; fi
  else no "TG-M ($n): mutant not built: $(cat "$WORK/tg.err")"; fi
}
if [ "${NS_SKIP_MUTANTS:-}" != 1 ]; then
  tg_mutant picked-to-plan leg_tg1 'if ns_tiering_on && [ -z "$(ns_checkpoint_task)" ]; then NEXT=tier; return 0; fi' 'if ns_tiering_on && [ -z "$(ns_checkpoint_task)" ]; then NEXT=plan; return 0; fi'
  tg_mutant red-team leg_tg6 '[ "$(ns_seg_tier)" = risky ] && inv="$inv --red-team"' ':'
  tg_mutant tier-exceeded leg_tg3 'case "$tid" in tier_exceeded*)' 'case "$tid" in never_tier_exceeded*)'
  tg_mutant off-reads-on leg_tg5 'ns_tiering_on() { ! ns_lane && [ "$(ns_cfg_get tiering)" = on ]; }' 'ns_tiering_on() { ! ns_lane && [ -n "$(ns_cfg_get tiering)" ]; }'
  tg_mutant lane-guard leg_tg9 'ns_tiering_on() { ! ns_lane && [ "$(ns_cfg_get tiering)" = on ]; }' 'ns_tiering_on() { [ "$(ns_cfg_get tiering)" = on ]; }'
  tg_mutant seg-tier-per-segment leg_tg10 'cur = (p == i); next }  # by item: t is never reset at a picked line' 'cur = 1; t = ""; next }'
  tg_mutant seg-tier-per-segment-tx leg_tg11 'cur = (p == i); next }  # by item: t is never reset at a picked line' 'cur = 1; t = ""; next }'
  tg_mutant checkpoint-bypass leg_tg13 'if ns_tiering_on && [ -z "$(ns_checkpoint_task)" ]; then NEXT=tier; return 0; fi' 'if ns_tiering_on; then NEXT=tier; return 0; fi'
  tg_mutant no-from leg_tg12 'tl="$(bash "$H" trail-gate "$RF" ${cb:+--from "$cb"} </dev/null' 'tl="$(bash "$H" trail-gate "$RF" </dev/null'
  tg_mutant died-brief-record leg_tg7 'else if (index(x, "tier brief written ") == 1) { b = substr(x, 20); n = 0; sup = 0; pend = 0; later = 1 }' 'else if (0) { }'
fi
