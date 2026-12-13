# test-automate-next-step.d/23-automation-profile.sh — part of test-automate-next-step.sh (TNS_PARTS / TNS_GROUPS /
# its `pg_want 23-automation-profile` line): what the driver does with the per-repo automation profile
# (automation-profile.sh). Sourced by the runner (its setup, helpers and counters); run directly it re-enters the
# runner for this part alone.
if [ "${BASH_SOURCE[0]}" = "$0" ]; then
  exec "${BASH:-bash}" "$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)/test-automate-next-step.sh" --part 23-automation-profile
fi
#
# THE PROFILE: every case plants its OWN store (ap_plant: `<case>/ap/automation.json`, handed to the driver through
# LOOMWRIGHT_AUTOMATION_PROFILE_DIR in the case's seams file) and gives its checkout the origin
# https://github.com/acme/widgets.git, so the slug resolves to acme/widgets. The developer's real profile is never
# read or written (the runner is hermetic: HERMETIC_TEST_ENV=1, HOME sandboxed per case).
# LEGS (each names its acceptance criterion; the brief's Pin mutations rows turn them red):
#   AP1  (AC6)  merge: auto + `- mode: safe (source: default)` ⇒ PICK rewrites it `- mode: auto-merge (source: profile)`;
#               trust_unprotected: true raises `false (source: default)` to `true (source: profile)` (AC11)
#   AP2  (AC6, AC7) merge: auto + `(source: flag)` (no flag on the call) ⇒ never raised; `--mode safe` (and
#               `--trust-unprotected`) on a `(source: default|profile)` line ⇒ rewritten `(source: flag)`, and a later
#               flag-less PICK keeps it; a later different --mode replaces a `(source: flag)` mode (both ways), kept by
#               a later flag-less PICK; a legacy line with no marker ⇒ ## Run Config byte-unchanged (AC21)
#   AP3  a `(source: profile)` field the profile no longer backs (merge: ask, merge: never) goes back to its default
#   AP4  (AC20) keys planted only in `.supervisor/config.json` (flat and store-shaped) ⇒ nothing raised, the same-session
#               stop unchanged
#   AP5  (AC7, AC8) a `(source: flag)` safe run READY under merge: auto / ask / never ⇒ parks awaiting_merge, no gate-eval
#   AP6  (AC7) --merge-parked under merge: ask and merge: auto ⇒ merged through gate-eval (13-merge-parked-lib's spy)
#   AP7  (AC8) merge: never ⇒ --merge-parked refused merge_disabled_by_profile (exit 2, nothing written, no lock); an
#               auto-merge run (--mode auto-merge, a `(source: flag)` or legacy auto-merge line) refused at PICK the same way
#   AP8  (AC12) after_merge: continue + a merged previous item in its own session ⇒ picked + ONE `(profile after_merge:
#               continue)` line; a skipped / abandoned previous item, after_merge: stop, or no entry ⇒ the same_session stop
#   AP9  (AC13) cleanup: auto ⇒ sync, RECONCILE's merged close-out, its --record-marker re-settle, superseded and
#               merge-closeout each call `closeout-settle … --cleanup auto`, and the merge watcher's launch carries
#               `--cleanup auto`; no entry ⇒ `--cleanup ask` and the launch line unchanged
#   AP10 (AC6a) the doc mirror: the INIT template line names `(source: default)` / `(source: flag|profile|default)` and
#               SKILL.md step 3 says to pass --mode / --trust-unprotected only when the owner gave them
echo "-- AP. the per-repo automation profile: mode / trust source, merge: never, after_merge, cleanup"
. "$TNS_D/13-merge-parked-lib.sh"

AP_ORIGIN=https://github.com/acme/widgets.git
AP_A=.supervisor/requirements/ap/a.md; AP_B=.supervisor/requirements/ap/b.md
AP_SID=coord-ap-1
AP_DEF='- mode: safe (source: default) | limit: 5 | trust_unprotected: false (source: default)'
AP_LEGACY='- mode: safe | limit: 5 | trust_unprotected: false'

# ap_plant <entry json | -> [seams file] — origin acme/widgets on the case checkout (a fixture's local bare origin is
# re-pointed: no leg here fetches or pushes, and GIT_ALLOW_PROTOCOL=file in the seams makes any that did fail at once,
# never reach the network), the case's own store holding <entry> for acme/widgets (`-` ⇒ a store with no entry for
# it), and the store dir appended to the seams file
ap_plant() {
  local e="$1" sf="${2:-}"
  if git -C "$CASE_ROOT" remote get-url origin >/dev/null 2>&1; then git -C "$CASE_ROOT" remote set-url origin "$AP_ORIGIN" >/dev/null 2>&1 || return 1
  else git -C "$CASE_ROOT" remote add origin "$AP_ORIGIN" >/dev/null 2>&1 || return 1; fi
  AP_DIR="$CASE_DIR/ap"; mkdir -p "$AP_DIR"
  if [ "$e" = - ]; then printf '{"schema_version":1,"repos":{"other/repo":{"merge":"auto"}}}\n' > "$AP_DIR/automation.json"
  else printf '{"schema_version":1,"repos":{"acme/widgets":%s}}\n' "$e" > "$AP_DIR/automation.json"; fi
  [ -z "$sf" ] || printf '%s\n' "LOOMWRIGHT_AUTOMATION_PROFILE_DIR=$AP_DIR" GIT_ALLOW_PROTOCOL=file >> "$sf"
}
ap_cfg() { sed -n '/^## Run Config$/,/^## Queue$/p' "$CASE_RF"; }
ap_mode_line() { ap_cfg | grep -m1 '^- mode: '; }

# ap_pick_case <Run Config mode line> — a first-item run (A, B), inline phases, the seams file AP_SF stopping after `picked`
ap_pick_case() {
  new_scratch "$FIX/pick-current-set-then-picked" || return 1
  printf '# Automate Run: ap pick\n## Status: running\n## Source\n- backlog ap\n## Run Config\n%s\n## Queue\n- [ ] %s\n- [ ] %s\n## Current\n- item: null | status: null | pr: null | branch: null\n- pause_reason: null\n## Progress\n- 2026-12-02T00:00:00Z run created\n' \
    "$1" "$AP_A" "$AP_B" > "$CASE_RF"
  printf '0\tpr list --state open *\t[]\n0\tpr list *\t[]\n0\tauth status*\t\n' >> "$CASE_GH"
  AP_SF="$CASE_DIR/seams.ap"; printf 'NEXT_STEP_UNTIL=picked\n' > "$AP_SF"
}
ap_pick() { p_seamed "$AP_SF" "$1" --start pick --non-interactive --session-id "$AP_SID" "${@:2}"; }
ap_picked() { grep -qE "^- [0-9TZ:-]+ picked $1\$" "$CASE_RF"; }
ap_dump() { printf 'exit %s out %s err %s cfg %s' "$NC_RC" "${NC_OUT:0:160}" "${NC_ERR:0:240}" "$(ap_cfg | tr '\n' '|')"; }

# AP1 — the raise
leg_ap_raise() {
  local drv="$1"
  ap_pick_case "$AP_DEF" && ap_plant '{"merge":"auto"}' "$AP_SF" || { LEG_MSG="scratch"; return 1; }
  ap_pick "$drv"
  [ "$NC_RC" = 0 ] && ap_picked "$AP_A" && [ "$(ap_mode_line)" = '- mode: auto-merge (source: profile) | limit: 5 | trust_unprotected: false (source: default)' ] \
    || { LEG_MSG="merge: auto ⇒ $(ap_dump)"; return 1; }
  ap_pick_case "$AP_DEF" && ap_plant '{"merge":"auto","trust_unprotected":true}' "$AP_SF" || { LEG_MSG="scratch"; return 1; }
  ap_pick "$drv"
  [ "$NC_RC" = 0 ] && ap_picked "$AP_A" && [ "$(ap_mode_line)" = '- mode: auto-merge (source: profile) | limit: 5 | trust_unprotected: true (source: profile)' ] \
    || { LEG_MSG="merge: auto + trust_unprotected: true ⇒ $(ap_dump)"; return 1; }
}
# AP2 — never raised: a flag field, a flag on the call, a legacy line
leg_ap_noraise() {
  local drv="$1" l c0
  for l in '- mode: safe (source: flag) | limit: 5 | trust_unprotected: false (source: flag)' "$AP_LEGACY"; do
    ap_pick_case "$l" && ap_plant '{"merge":"auto","trust_unprotected":true}' "$AP_SF" || { LEG_MSG="scratch"; return 1; }
    c0="$(ap_cfg)"
    ap_pick "$drv"
    [ "$NC_RC" = 0 ] && ap_picked "$AP_A" && [ "$(ap_cfg)" = "$c0" ] || { LEG_MSG="'$l' ⇒ $(ap_dump)"; return 1; }
  done
  # an owner flag on a later call (a --resume) is written as the owner's: `(source: flag)`, so the next flag-less PICK
  # does not raise it back (AC6)
  local w='- mode: safe (source: flag) | limit: 5 | trust_unprotected: false (source: default)'
  ap_pick_case "$AP_DEF" && ap_plant '{"merge":"auto"}' "$AP_SF" || { LEG_MSG="scratch"; return 1; }
  ap_pick "$drv" --mode safe
  [ "$NC_RC" = 0 ] && ap_picked "$AP_A" && [ "$(ap_mode_line)" = "$w" ] || { LEG_MSG="--mode safe ⇒ $(ap_dump)"; return 1; }
  ap_pick_case "$w" && ap_plant '{"merge":"auto"}' "$AP_SF" || { LEG_MSG="scratch"; return 1; }
  ap_pick "$drv"
  [ "$NC_RC" = 0 ] && ap_picked "$AP_A" && [ "$(ap_mode_line)" = "$w" ] || { LEG_MSG="flag-less PICK after --mode safe ⇒ $(ap_dump)"; return 1; }
  # the same over a profile-raised line, and --trust-unprotected over a default trust field
  ap_pick_case '- mode: auto-merge (source: profile) | limit: 5 | trust_unprotected: false (source: default)' && ap_plant '{"merge":"auto"}' "$AP_SF" || { LEG_MSG="scratch"; return 1; }
  ap_pick "$drv" --mode safe --trust-unprotected
  [ "$NC_RC" = 0 ] && ap_picked "$AP_A" && [ "$(ap_mode_line)" = '- mode: safe (source: flag) | limit: 5 | trust_unprotected: true (source: flag)' ] \
    || { LEG_MSG="--mode safe --trust-unprotected over a profile line ⇒ $(ap_dump)"; return 1; }
  # a later different --mode replaces a (source: flag) mode (the owner's latest word), and a flag-less PICK keeps it
  local f t
  for f in 'safe|auto-merge' 'auto-merge|safe'; do
    t="- mode: ${f#*|} (source: flag) | limit: 5 | trust_unprotected: false (source: default)"
    ap_pick_case "- mode: ${f%%|*} (source: flag) | limit: 5 | trust_unprotected: false (source: default)" && ap_plant '{"merge":"ask"}' "$AP_SF" || { LEG_MSG="scratch"; return 1; }
    ap_pick "$drv" --mode "${f#*|}"
    [ "$NC_RC" = 0 ] && ap_picked "$AP_A" && [ "$(ap_mode_line)" = "$t" ] || { LEG_MSG="--mode ${f#*|} over a ${f%%|*} (source: flag) line ⇒ $(ap_dump)"; return 1; }
    ap_pick_case "$t" && ap_plant '{"merge":"ask"}' "$AP_SF" || { LEG_MSG="scratch"; return 1; }
    ap_pick "$drv"
    [ "$NC_RC" = 0 ] && ap_picked "$AP_A" && [ "$(ap_mode_line)" = "$t" ] || { LEG_MSG="flag-less PICK after --mode ${f#*|} ⇒ $(ap_dump)"; return 1; }
  done
}
# AP3 — a profile-raised field goes back once the profile no longer backs it (merge: never included: lowered, not refused)
leg_ap_lower() {
  local drv="$1" e
  for e in '{"merge":"ask"}' '{"merge":"never"}'; do
    ap_pick_case '- mode: auto-merge (source: profile) | limit: 5 | trust_unprotected: true (source: profile)' && ap_plant "$e" "$AP_SF" || { LEG_MSG="scratch"; return 1; }
    ap_pick "$drv"
    [ "$NC_RC" = 0 ] && ap_picked "$AP_A" && [ "$(ap_mode_line)" = "$AP_DEF" ] || { LEG_MSG="$e ⇒ $(ap_dump)"; return 1; }
  done
}

# the same-session case: A merged (`- [x] A`) in session P_SID, B next; fresh phases (the check runs there only)
ap_ss_case() { # <A's queue row suffix> <entry json | ->
  new_scratch "$FIX/pick-current-set-then-picked" || return 1
  printf '# Automate Run: ap same session\n## Status: paused\n## Source\n- backlog ap\n## Run Config\n%s\n## Queue\n- [x] %s%s\n- [ ] %s\n## Current\n- item: %s | status: done | pr: https://github.com/acme/widgets/pull/7 | branch: feature/a\n- pause_reason: awaiting_go\n## Progress\n- 2026-12-02T00:00:00Z run created\n- 2026-12-02T00:00:01Z picked %s\n- 2026-12-02T00:00:02Z session_id %s (%s) phase=driver\n- 2026-12-02T01:00:00Z closeout https://github.com/acme/widgets/pull/7: closeout: checked — - [x] %s\n' \
    "$AP_DEF" "$AP_A" "$1" "$AP_B" "$AP_A" "$AP_A" "$P_SID" "$AP_A" "$AP_A" > "$CASE_RF"
  printf '0\tpr list --state open *\t[]\n0\tpr list *\t[]\n0\tauth status*\t\n' >> "$CASE_GH"
  f_claude 1
  AP_SF="$CASE_DIR/seams.ap"; printf 'NEXT_STEP_UNTIL=picked\n' > "$AP_SF"
  [ "$2" = none ] || ap_plant "$2" "$AP_SF"
}
ap_ss_call() { local drv="$1"; shift; NC_OUT="$(NS_FRESH=1 in_case "$drv" "$AP_SF" bash "$drv" "$CASE_RF" "$@" 2>"$CASE_DIR/nc.err")"; NC_RC=$?; NC_ERR="$(cat "$CASE_DIR/nc.err")"; }
ap_ss_stop() { # the same_session stop at pick, .supervisor/ byte-unchanged
  [ "$NC_RC" = 0 ] && printf '%s' "$NC_OUT" | jq -e '.do == "done" and .step == "pick" and .stop == "same_session"' >/dev/null 2>&1 && [ "$1" = "$(snapshot)" ] && ! ap_picked "$AP_B"
}
# AP8 — after_merge: continue
leg_ap_after_merge() {
  local drv="$1" want s0 c
  want="same-session: continuing $AP_B in session $P_SID (profile after_merge: continue)"
  ap_ss_case "" '{"after_merge":"continue"}' || { LEG_MSG="scratch"; return 1; }
  ap_ss_call "$drv" --start pick --non-interactive --session-id "$P_SID"
  [ "$NC_RC" = 0 ] && ap_picked "$AP_B" && [ "$(grep -c ' same-session' "$CASE_RF")" = 1 ] \
    && grep -qE -- "^- [0-9TZ:-]+ $(printf '%s' "$want" | sed 's/[][\.*^$()+?{}|]/\\&/g')\$" "$CASE_RF" && in_order "$CASE_RF" "$want" "picked $AP_B" \
    || { LEG_MSG="continue ⇒ $(ap_dump) $(sed -n '/^## Progress/,$p' "$CASE_RF" | tr '\n' '|' | cut -c1-500)"; return 1; }
  for c in "  # skipped: owner dropped it|{\"after_merge\":\"continue\"}" "  # abandoned: superseded|{\"after_merge\":\"continue\"}" \
           "|{\"after_merge\":\"stop\"}" "|-" "|none"; do
    ap_ss_case "${c%%|*}" "${c#*|}" || { LEG_MSG="scratch"; return 1; }
    s0="$(snapshot)"
    ap_ss_call "$drv" --start pick --non-interactive --session-id "$P_SID"
    ap_ss_stop "$s0" || { LEG_MSG="'${c%%|*}' / ${c#*|} ⇒ not the same_session stop: $(ap_dump)"; return 1; }
  done
}
# AP4 — repo-relative keys are never read
leg_ap_repo_relative() {
  local drv="$1" s0 cj='{"merge":"auto","after_merge":"continue","cleanup":"auto","required_reviews":2,"trust_unprotected":true,"schema_version":1,"repos":{"acme/widgets":{"merge":"auto","after_merge":"continue","cleanup":"auto","trust_unprotected":true}}}'
  ap_pick_case "$AP_DEF" && ap_plant - "$AP_SF" || { LEG_MSG="scratch"; return 1; }
  printf '%s\n' "$cj" > "$CASE_ROOT/.supervisor/config.json"
  ap_pick "$drv"
  [ "$NC_RC" = 0 ] && ap_picked "$AP_A" && [ "$(ap_mode_line)" = "$AP_DEF" ] || { LEG_MSG="config.json merge: auto raised the mode: $(ap_dump)"; return 1; }
  ap_ss_case "" - || { LEG_MSG="scratch"; return 1; }
  printf '%s\n' "$cj" > "$CASE_ROOT/.supervisor/config.json"
  s0="$(snapshot)"
  ap_ss_call "$drv" --start pick --non-interactive --session-id "$P_SID"
  ap_ss_stop "$s0" || { LEG_MSG="config.json after_merge: continue went on: $(ap_dump)"; return 1; }
}
# AP5 — READY under a (source: flag) safe run parks awaiting_merge whatever the profile's merge reads
leg_ap_ready_park() {
  local drv="$1" e sf
  for e in auto ask never; do
    new_scratch "$FIX/park-first-ready-park" || { LEG_MSG="scratch"; return 1; }
    sed 's/^- mode: safe | limit: 5 | trust_unprotected: false$/- mode: safe (source: flag) | limit: 5 | trust_unprotected: false (source: default)/' "$CASE_RF" > "$CASE_RF.t" && mv "$CASE_RF.t" "$CASE_RF"
    grep -qx -- '- mode: safe (source: flag) | limit: 5 | trust_unprotected: false (source: default)' "$CASE_RF" || { LEG_MSG="fixture: mode line not seeded"; return 1; }
    sf="$CASE_DIR/seams.ap"; : > "$sf"; ap_plant "{\"merge\":\"$e\"}" "$sf" || { LEG_MSG="scratch"; return 1; }
    p_seamed "$sf" "$drv" --non-interactive --result '{"drain_result":"READY","termination_reason":"converged","ready_sha":"028cbed6b8e3588f93731d6b862f0bc334de1d96"}'
    [ "$NC_RC" = 0 ] && grep -qx -- '- pause_reason: awaiting_merge' "$CASE_RF" && grep -q ' parked awaiting_merge ' "$CASE_RF" && ! grep -q 'gate-eval' "$CASE_RF" \
      && grep -qx -- '- mode: safe (source: flag) | limit: 5 | trust_unprotected: false (source: default)' "$CASE_RF" \
      || { LEG_MSG="merge: $e ⇒ $(ap_dump)"; return 1; }
  done
}
# AP6 — --merge-parked under merge: ask / auto merges through gate-eval
leg_ap_merge_parked() {
  local drv e; drv="$(mp_spy "$1")" || { LEG_MSG="spy"; return 1; }
  for e in ask auto; do
    mp_new && ap_plant "{\"merge\":\"$e\"}" "$MP_SEAMS" || { LEG_MSG="scratch"; return 1; }
    mp_call "$drv"
    [ "$MP_RC" = 0 ] && mp_j --arg m "$MP_MSG_GATE" '.do == "park" and .step == "awaiting-go" and .message == $m' && [ "$(mp_n '^helper gate-eval')" = 1 ] \
      && grep -q ' gate-eval: MERGE$' "$CASE_RF" && [ "$(grep -cxF -- "- [x] $MP_ITEM" "$CASE_RF")" = 1 ] && mp_safe \
      || { mp_fail "merge: $e — not merged through gate-eval"; return 1; }
  done
}
# AP7 — merge: never refusals
leg_ap_never() {
  local drv l; drv="$(mp_spy "$1")" && mp_new && ap_plant '{"merge":"never"}' "$MP_SEAMS" || { LEG_MSG="scratch"; return 1; }
  MP_SNAP="$(snapshot)"; mp_call "$drv"; mp_refused "--merge-parked under merge: never" "merge_disabled_by_profile — " || return 1
  [ "$(mp_n '^helper ')" = 0 ] || { mp_fail "a helper ran"; return 1; }
  for l in "--mode auto-merge|$AP_DEF" "|- mode: auto-merge (source: flag) | limit: 5 | trust_unprotected: false (source: default)" "|- mode: auto-merge | limit: 5 | trust_unprotected: false"; do
    ap_pick_case "${l#*|}" && ap_plant '{"merge":"never"}' "$AP_SF" || { LEG_MSG="scratch"; return 1; }
    MP_SNAP="$(snapshot)"
    # shellcheck disable=SC2086
    ap_pick "$1" ${l%%|*}
    [ "$NC_RC" = 2 ] && [ -z "$NC_OUT" ] && grep -qF 'merge_disabled_by_profile — ' <<<"$NC_ERR" && [ "$(snapshot)" = "$MP_SNAP" ] \
      && ! grep -q '^lock ' "$CASE_DIR/rec.log" && [ ! -e "$CASE_ROOT/.supervisor/automate/$CASE_RUN.next-step.json" ] \
      || { LEG_MSG="PICK '${l%%|*}' '${l#*|}' under merge: never ⇒ $(ap_dump)"; return 1; }
  done
  # the same run on a repo whose profile does not say never: picked as before
  ap_pick_case "$AP_DEF" && ap_plant '{"merge":"ask"}' "$AP_SF" || { LEG_MSG="scratch"; return 1; }
  ap_pick "$1" --mode auto-merge
  [ "$NC_RC" = 0 ] && ap_picked "$AP_A" || { LEG_MSG="--mode auto-merge under merge: ask ⇒ $(ap_dump)"; return 1; }
}
# AP9 — cleanup: auto reaches every plain closeout-settle call and the watcher's launch
# ap_spy <driver> — 13-merge-parked-lib's spy, plus a `helper closeout-settle <args>` record before the real settle
ap_spy() {
  local drv; drv="$(mp_spy "$1")" || return 1
  awk '{ print } /^case "\$\{1:-\}" in$/ && !d { print "  closeout-settle) printf '"'"'helper closeout-settle %s\\n'"'"' \"$*\" >> \"$NS_REC_LOG\"; exec bash \"$REAL_DIR/automate-helpers.sh\" \"$@\" ;;"; d = 1 }' \
    "$(dirname "$drv")/automate-helpers.sh" > "$(dirname "$drv")/h.t" && mv "$(dirname "$drv")/h.t" "$(dirname "$drv")/automate-helpers.sh" \
    && grep -q 'helper closeout-settle' "$(dirname "$drv")/automate-helpers.sh" && printf '%s' "$drv"
}
# ap_settled <want auto|ask> <label> — ≥ 1 closeout-settle record, every one `--cleanup <want>`
ap_settled() {
  local n w
  n="$(grep -c '^helper closeout-settle ' "$CASE_DIR/rec.log")"; w="$(grep -c "^helper closeout-settle .* --cleanup $1\( \|\$\)" "$CASE_DIR/rec.log")"
  [ "$n" -ge 1 ] && [ "$n" = "$w" ] || { LEG_MSG="$2: closeout-settle records $n, --cleanup $1 on $w: $(grep '^helper closeout-settle' "$CASE_DIR/rec.log" | tr '\n' ';' | cut -c1-400) ${NC_ERR:0:160}"; return 1; }
}
leg_ap_cleanup() {
  local drv want e sf; drv="$(ap_spy "$1")" || { LEG_MSG="spy"; return 1; }
  for want in auto ask; do
    if [ "$want" = auto ]; then e='{"cleanup":"auto"}'; else e=-; fi
    # sync
    new_scratch "$FIX/closeout-leftover-gate-non-interactive" || { LEG_MSG="scratch"; return 1; }
    sf="$CASE_DIR/seams.ap"; printf '%s\n' "NEXT_STEP_FROM=sync" "NEXT_STEP_CLOSEOUT_OUT=$CASE_ROOT/closeout.out" > "$sf"; ap_plant "$e" "$sf"
    p_seamed "$sf" "$drv" --session-id "$P_SID"; ap_settled "$want" "sync" || return 1
    # RECONCILE's merged close-out
    new_scratch "$FIX/reconcile-closeout-merged" || { LEG_MSG="scratch"; return 1; }
    printf 'closeout: skipped — no done brief\n' > "$CASE_DIR/co.out"
    sf="$CASE_DIR/seams.ap"; printf '%s\n' "NEXT_STEP_FROM=reconcile" "NEXT_STEP_CLOSEOUT_OUT=$CASE_DIR/co.out" > "$sf"; ap_plant "$e" "$sf"
    p_seamed "$sf" "$drv" --session-id "$P_SID"; ap_settled "$want" "reconcile-merged" || return 1
    # RECONCILE's --record-marker re-settle (a done item with a marker)
    new_scratch "$FIX/reconcile-closeout-merged" || { LEG_MSG="scratch"; return 1; }
    sed 's/^\(- item: .*\) | status: awaiting_merge | /\1 | status: done | /' "$CASE_RF" > "$CASE_RF.t" && mv "$CASE_RF.t" "$CASE_RF"
    printf 'stamp x — recorded by the watcher\n' > "$CASE_ROOT/.supervisor/automate/$CASE_RUN.closeout-leftover"
    printf 'closeout: skipped — no done brief\n' > "$CASE_DIR/co.out"
    sf="$CASE_DIR/seams.ap"; printf '%s\n' "NEXT_STEP_FROM=reconcile" "NEXT_STEP_CLOSEOUT_OUT=$CASE_DIR/co.out" > "$sf"; ap_plant "$e" "$sf"
    p_seamed "$sf" "$drv" --session-id "$P_SID"; ap_settled "$want" "record-marker" || return 1
    grep -q '^helper closeout-settle .* --record-marker' "$CASE_DIR/rec.log" || { LEG_MSG="record-marker: no --record-marker settle"; return 1; }
    # superseded
    new_scratch "$FIX/drain-superseded-by-merge" || { LEG_MSG="scratch"; return 1; }
    printf 'closeout: skipped — no done brief\n' > "$CASE_DIR/co.out"
    sf="$CASE_DIR/seams.ap"; printf '%s\n' "NEXT_STEP_FROM=drain-result" "NEXT_STEP_CLOSEOUT_OUT=$CASE_DIR/co.out" > "$sf"; ap_plant "$e" "$sf"
    p_seamed "$sf" "$drv" --session-id bec3aeba-75d5-447b-9d54-88f8a6d4593c --non-interactive --result '{"no_terminal_block":true}'
    ap_settled "$want" "superseded" || return 1
    # merge-closeout (--merge-parked on a MERGED PR)
    mp_new && mp_gh "$MP_HEAD" MERGED '[]' '[]' 0 && ap_plant "$e" "$MP_SEAMS" || { LEG_MSG="scratch"; return 1; }
    mp_call "$drv"; NC_ERR="$MP_ERR"; ap_settled "$want" "merge-closeout" || return 1
    # the merge watcher's launch (a guard park arms one)
    mp_new && mp_gh "$MP_HEAD" OPEN '[]' '[]' 4 && ap_plant "$e" "$MP_SEAMS" || { LEG_MSG="scratch"; return 1; }
    mp_call "$drv"
    if [ "$want" = auto ]; then
      [ "$MP_RC" = 0 ] && [ "$(grep -cxF -- "watch $CASE_RF $MP_ITEM $MP_PR --cleanup auto" "$CASE_DIR/rec.log")" = 1 ] \
        || { mp_fail "the watcher's launch under cleanup: auto: $(grep '^watch' "$CASE_DIR/rec.log" | tr '\n' ';')"; return 1; }
    else
      [ "$MP_RC" = 0 ] && [ "$(grep -cxF -- "watch $CASE_RF $MP_ITEM $MP_PR" "$CASE_DIR/rec.log")" = 1 ] \
        || { mp_fail "the watcher's launch with no cleanup entry: $(grep '^watch' "$CASE_DIR/rec.log" | tr '\n' ';')"; return 1; }
    fi
  done
}
# AP10 — the INIT template and the coordinator's flag rule (no script writes the INIT line)
leg_ap_doc() {
  local rf="$HERE/../skills/automate-loop/run-file.md" sch="$HERE/../docs/result-schemas/automate-run.md" sk="$HERE/../skills/automate-loop/SKILL.md" f l s3
  for f in "$rf" "$sch"; do
    l="$(grep -m1 '^- mode: ' "$f")"
    case "$l" in "- mode: safe (source: default) | limit: 5 | trust_unprotected: false (source: default) "*) ;; *) LEG_MSG="${f##*/}: the template line is not the default INIT line: ${l:0:120}"; return 1 ;; esac
    grep -qF '(source: flag|profile|default)' <<<"$l" && grep -qF '(source: flag)' <<<"$l" || { LEG_MSG="${f##*/}: the template line does not name the sources"; return 1; }
  done
  s3="$(grep -m1 '^3\. \*\*Flags\.\*\* ' "$sk")"
  grep -qF 'Pass `--mode` (`--auto-merge` ⇒ `--mode auto-merge`) and `--trust-unprotected` ONLY when the owner gave them' <<<"$s3" \
    && grep -qF 'never a default `--mode safe`' <<<"$s3" && grep -qF '(source: flag)' <<<"$s3" && grep -qF '(source: default)' <<<"$s3" \
    || { LEG_MSG="SKILL.md step 3 does not carry the only-when-given rule: ${s3:0:120}"; return 1; }
}

for ap_l in leg_ap_raise:"AP1 (AC6, AC11): merge: auto raises a (source: default) mode to auto-merge (source: profile); trust_unprotected: true raises its default field too" \
    leg_ap_noraise:"AP2 (AC6, AC7, AC21): a (source: flag) line or a legacy line ⇒ never raised (legacy byte-unchanged); --mode safe / --trust-unprotected on a default or profile line ⇒ (source: flag), a later --mode replaces a (source: flag) mode, each kept by a later flag-less PICK" \
    leg_ap_lower:"AP3: a (source: profile) field the profile no longer backs (ask, never) goes back to its default; never is not refused there" \
    leg_ap_repo_relative:"AP4 (AC20): merge / after_merge / trust keys planted only in .supervisor/config.json ⇒ nothing raised, the same_session stop kept" \
    leg_ap_ready_park:"AP5 (AC7, AC8): a (source: flag) safe run READY under merge: auto / ask / never ⇒ parked awaiting_merge, no gate-eval" \
    leg_ap_merge_parked:"AP6 (AC7): --merge-parked under merge: ask and merge: auto ⇒ merged through gate-eval" \
    leg_ap_never:"AP7 (AC8): merge: never ⇒ --merge-parked and an auto-merge PICK refused merge_disabled_by_profile, exit 2, nothing written" \
    leg_ap_after_merge:"AP8 (AC12): after_merge: continue after a merged item ⇒ picked + ONE (profile after_merge: continue) line; skipped / abandoned / stop / unset ⇒ same_session" \
    leg_ap_cleanup:"AP9 (AC13): cleanup: auto ⇒ the five plain closeout-settle calls pass --cleanup auto and the watcher launch carries it; unset ⇒ --cleanup ask, launch unchanged" \
    leg_ap_doc:"AP10 (AC6a): the INIT template line and SKILL.md step 3's only-when-given flag rule"; do
  ap_fn="${ap_l%%:*}"; LEG_MSG=""
  if "$ap_fn" "$DRIVER"; then ok "${ap_l#*:}"; else no "${ap_l#*:} — $LEG_MSG"; fi
done
