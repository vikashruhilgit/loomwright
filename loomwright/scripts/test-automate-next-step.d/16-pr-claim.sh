# test-automate-next-step.d/16-pr-claim.sh — part of test-automate-next-step.sh (TNS_PARTS / TNS_GROUPS / its
# `pg_want 16-pr-claim` line): pr-claim 03 — the run's claim holder, the take before every drain and merge gate,
# the assert before gate-eval and the park's release (`--parked` only after a gate-eval PARK). Sourced by the
# runner (its setup, helpers and counters); run directly — e.g. by run-pin-mutations.sh — it re-enters the runner
# for this part alone.
if [ "${BASH_SOURCE[0]}" = "$0" ]; then
  exec "${BASH:-bash}" "$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)/test-automate-next-step.sh" --part 16-pr-claim
fi
#
# THE CASES: golden fixtures given a github.com origin and opted IN to the claim scope (the runner's shared setup
# keeps every other part out of it). The REAL core claim helper (scripts/pr-claim.sh) runs against a claim gh stub —
# a comment store plus a call log, handing every other gh call to the fixture's table stub. Every case names the
# on-park hook stub `park-hook` in LOOMWRIGHT_CLAIM_ON_PARK (a leg that wants no hook unsets it); the hook logs its
# env words, argv count, stdin and the holder env to one shared log beside the gh calls, so one log gives the order
# of hook, marker delete and parked label. `gate-eval` is a SPY (argv + its env's holder to rec.log, prints
# P16_GATE): the real gate has its own suites and stays unchanged.
# LEGS (each names its acceptance criterion; PIN turns red under the brief's Pin mutations rows):
#   H1–H5  holder: written once in scope (generated, or the session's); invalid ⇒ the stop, nothing written, no
#          lock; --inline-phases unset ⇒ the stop before any claim read; fresh phases ⇒ coordinator_holder
#   H6/H6b the same stop on a resume (holder recorded, open PR) ⇒ the plain release under a free run lock; a held
#          lock ⇒ no release
#   D1–D4  drain: take before the spawn, `--claim-outer --claim-holder` in both modes; held ⇒ `claimed`, unreadable
#          ⇒ `claim_unreadable` (run-level, the item keeps its status, lock released, no spawn)
#   F1–F3  fix-now: take before the re-drain spawn, its drain_invocation flagged; held ⇒ claimed; fresh phases with
#          coordinator_holder absent ⇒ `fix-now unavailable: holder not in this session`
#   R1     the G1 park resumed: RECONCILE takes the claim again and re-enters gate-eval (no stop, no second drain)
#   G1     gate: assert first (failed ⇒ claimed, gate-eval not called); gate-eval with the holder in its env
#   G2–G10 the park line read back (E3): the hook `{"ok": true}` ⇒ label, no marker deleted, Progress 'claim handed
#          over by the on-park hook (handover: done, parked label: added)', no session-log line; every other
#          answer ⇒ release, then label, Progress 'claim released (handover: <h>, parked label: <p>, <reason>)' and
#          one pr_claim_handoff line (its key set unchanged, handoff "none"): no hook; hook failed; not executable;
#          head unreadable; not ok; no answer; timeout; a failed delete's release note kept beside the reason
#   E1–E3  MERGE, safe awaiting_merge, escalated ⇒ plain release, no hook run
#   M1     --merge-parked: take before its gate; PARK ⇒ the same single hook run
#   M2/M2c --merge-parked, no claim_holder line, in scope: a refused session holder ⇒ claim_unreadable, no gate-eval
#          (fail CLOSED); control: a valid one ⇒ the in-memory holder takes, gate-eval runs
#   P1     no push to the base from the done termination's trail and SYNC's closeout (wave-build's push: W1z of
#          test-wave-build.sh, which drives wave-build end to end against a bare origin)
#   P2     no push to the base from the metadata push (the real meta-sync.sh init / meta-publish / push --paths-from,
#          from checkouts on main, against a scratch bare origin); P1, P2 and W1z share push-log-lib.sh
#   O1     out of scope (no origin) ⇒ no claim call, no claim_holder line, the drain invocation today's
#   L1     prompt-lint: no instruction printed by this part carries a holder command prefix
echo "-- PC. pr-claim 03: the run's claim across the drain and the gate"

P16_SUT="$HERE/pr-claim.sh"
P16_NOW=1795867200   # 2026-11-28T12:00:00Z
P16_NOW_ISO="$(jq -nr --argjson t "$P16_NOW" '$t | todate')"
P16_ME="loomwright@pc16-host/run-1"
P16_RIVAL="other-bot@pc16/run-9"
P16_INSTR="$WORK/p16-instructions.log"; : > "$P16_INSTR"

# the claim gh stub: the comment store (claims), the park's head read; anything else ⇒ the case's table stub
P16_GH_BODY='#!/usr/bin/env bash
S="${STUB_DIR:?}"; C="$S/comments.json"
if [ "${1:-}" = pr ] && [ "${2:-}" = view ] && [ "${4:-}" = -R ]; then
  printf "PRVIEW %s\n" "$*" >> "$S/gh.log"
  printf "{\"headRefOid\":\"%s\"}\n" "${STUB_HEAD:-0123456789abcdef0123456789abcdef01234567}"; exit 0
fi
[ "${1:-}" = api ] || exec "${P16_TABLE_GH:?}" "$@"
method=GET; path=""; field=""; args="$*"
shift
while [ "$#" -gt 0 ]; do case "$1" in --paginate) shift ;; -X) method="$2"; shift 2 ;; -f) field="$2"; shift 2 ;; *) path="$1"; shift ;; esac; done
case "$method $path" in
  "GET "*"/comments?per_page=100"|"POST "*"/issues/"*"/comments"|"PATCH "*"/issues/comments/"*|"DELETE "*"/issues/comments/"*|*"/labels"|*"/labels/"*) ;;
  *) exec "${P16_TABLE_GH:?}" $args ;;
esac
n=$(( $(cat "$S/count.$method" 2>/dev/null || echo 0) + 1 )); echo "$n" > "$S/count.$method"
printf "%s %s %s\n" "$method" "$path" "${field#*=}" >> "$S/gh.log"; printf "gh %s %s\n" "$method" "$path" >> "$S/shared.log"
for f in ${STUB_FAIL:-}; do [ "$f" = "$method#$n" ] && { echo "gh: HTTP 502: Bad Gateway" >&2; exit 1; }; done
upd() { jq "$@" "$C" > "$C.t" && mv "$C.t" "$C"; }
case "$method $path" in
  "GET "*) jq -c . "$C" ;;
  "POST "*"/comments")
    id="$(cat "$S/nextid")"; echo $((id + 1)) > "$S/nextid"
    upd --argjson id "$id" --arg b "${field#body=}" --arg at "${STUB_CREATED_AT:?}" \
      ". + [{id: \$id, body: \$b, created_at: \$at, author_association: \"OWNER\", user: {login: \"me\"}}]"
    jq -c --argjson id "$id" ".[] | select(.id == \$id)" "$C" ;;
  "PATCH "*) id="${path##*/}"; upd --argjson id "$id" --arg b "${field#body=}" "map(if .id == \$id then .body = \$b else . end)"
    jq -c --argjson id "$id" ".[] | select(.id == \$id)" "$C" ;;
  "DELETE "*"/comments/"*) id="${path##*/}"; upd --argjson id "$id" "map(select(.id != \$id))"; printf "delete\n" >> "$S/shared.log" ;;
  "POST "*"/labels") printf "%s\n" "${field#*=}" >> "$S/labels"; echo "[]" ;;
  "DELETE "*"/labels/"*) echo "[]" ;;
esac
exit 0
'
# the on-park hook stub: logs its env words, argv count, stdin and the holder env; answers STUB_HOOK_OUT (default
# {"ok": true}; `none` = no output) after STUB_HOOK_SLEEP seconds, exit STUB_HOOK_RC
P16_HOOK_BODY='#!/usr/bin/env bash
S="${STUB_DIR:?}"; in="$(cat)"
{ echo ">>> hook"; printf "env: repo=%s pr=%s holder=%s head=%s reason=%s\n" "${repo-unset}" "${pr-unset}" "${holder-unset}" "${head-unset}" "${reason-unset}"
  printf "argc: %s\nstdin: %s\nholder-env: %s\n" "$#" "$in" "${LOOMWRIGHT_CLAIM_HOLDER-unset}"; echo "<<< hook"; } >> "$S/shared.log"
printf "hook %s\n" "${reason-unset}" >> "$S/hook.log"
[ -z "${STUB_HOOK_SLEEP:-}" ] || sleep "$STUB_HOOK_SLEEP"
case "${STUB_HOOK_OUT:-}" in none) ;; "") printf "{\"ok\": true}\n" ;; *) printf "%s\n" "$STUB_HOOK_OUT" ;; esac
exit "${STUB_HOOK_RC:-0}"
'

# p16_spy — a scripts/ dir: the real driver + a helper spy whose gate-eval logs and prints $P16_GATE
p16_spy() {
  local d e; d="$(mktemp -d "$WORK/p16-spy.XXXXXX")" || return 1
  local _ln; _ln=(); for e in "$HERE"/*; do case "${e##*/}" in automate-helpers.sh) ;; *) _ln+=("$e") ;; esac; done; [ "${#_ln[@]}" -eq 0 ] || ln -s "${_ln[@]}" "$d/"
  { printf '#!/usr/bin/env bash\nREAL_DIR=%q\n' "$HERE"; cat <<'SPY'
if [ "${1:-}" = gate-eval ]; then
  printf 'helper gate-eval %s holder=%s\n' "$*" "${LOOMWRIGHT_CLAIM_HOLDER-unset}" >> "$NS_REC_LOG"
  printf '%s\n' "${P16_GATE:-MERGE}"; exit 0
fi
exec bash "$REAL_DIR/automate-helpers.sh" "$@"
SPY
  } > "$d/automate-helpers.sh" && printf '%s/automate-next-step.sh' "$d"
}
P16_D="$(p16_spy)"

# p16_case <fixture> [holder line 1|0] — a scratch case in scope; sets P16_S (the stub dir) and R_SEAMS
p16_case() {
  new_scratch "$FIX/$1" || return 1
  git -C "$CASE_ROOT" remote add origin https://github.com/vikashruhilgit/loomwright.git >/dev/null 2>&1
  P16_S="$CASE_DIR/claim"; mkdir -p "$P16_S"
  echo '[]' > "$P16_S/comments.json"; : > "$P16_S/labels"; : > "$P16_S/gh.log"; : > "$P16_S/shared.log"
  : > "$P16_S/hook.log"; echo 2000 > "$P16_S/nextid"
  printf '%s' "$P16_GH_BODY" > "$CASE_BIN/claim-gh"; printf '%s' "$P16_HOOK_BODY" > "$CASE_BIN/park-hook"
  chmod +x "$CASE_BIN/claim-gh" "$CASE_BIN/park-hook"
  R_SEAMS="$CASE_DIR/p16.seams"
  printf '%s\n' "LOOMWRIGHT_CLAIM_OWNERS=vikashruhilgit" "LOOMWRIGHT_GH_BIN=$CASE_BIN/claim-gh" "P16_TABLE_GH=$CASE_BIN/gh" \
    "STUB_DIR=$P16_S" "STUB_CREATED_AT=$P16_NOW_ISO" "LOOMWRIGHT_CLAIM_NOW=$P16_NOW" "LOOMWRIGHT_CLAIM_HOLDER=" \
    "LOOMWRIGHT_CLAIM_WATCHDOG_S=5" "LOOMWRIGHT_CLAIM_TRUSTED_BOTS=" \
    "LOOMWRIGHT_CLAIM_ON_PARK=$CASE_BIN/park-hook" > "$R_SEAMS"
  if [ "${2:-1}" = 1 ]; then p16_holder_line "$P16_ME"; fi
  return 0
}
p16_seam_set() { printf '%s\n' "$@" >> "$R_SEAMS"; }   # later lines win (the seams loop exports in order)
p16_holder_line() { # <holder> — ## Run Config's claim_holder line, as PICK writes it
  awk -v l="- claim_holder: $1" '{ print } /^## Run Config/ { c = 1; next } c && /^- mode: / { print l; c = 0 }' "$CASE_RF" > "$CASE_RF.t" && mv "$CASE_RF.t" "$CASE_RF"
}
p16_marker() { # <holder> <lease epoch> — a live claim comment in the store
  jq --arg b "<!-- loomwright-claim v1 holder=$1 kind=loomwright lease_until=$(jq -nr --argjson t "$2" '$t | todate') -->" \
    --arg at "$(jq -nr --argjson t $((P16_NOW - 600)) '$t | todate')" \
    '. + [{id: 50, body: $b, created_at: $at, author_association: "OWNER", user: {login: "u"}}]' "$P16_S/comments.json" > "$P16_S/c.t" \
    && mv "$P16_S/c.t" "$P16_S/comments.json"
}
p16_call() { ns_call "$@"; printf '%s\n' "$NC_OUT" >> "$P16_INSTR"; }
p16_prog() { sed -n '/^## Progress/,$p' "$CASE_RF"; }
p16_cur() { sed -n '/^## Current/,/^## /p' "$CASE_RF"; }
p16_quiet() { [ ! -s "$P16_S/hook.log" ]; }   # no hook run (every case names one, so a stray --parked would run it)
p16_takes() { grep -c '^POST repos/vikashruhilgit/loomwright/issues/[0-9]*/comments ' "$P16_S/gh.log" || true; }
# the order of the park's effects: `hook` (the hook ran), `delete` (a marker deleted), `label` (a label added)
p16_order() { awk '/^>>> / { print $2 } /^delete$/ { print "delete" } /^gh POST .*\/labels$/ { print "label" }' "$P16_S/shared.log" | tr '\n' ' '; }
p16_hook() { awk '/^>>> hook/ { on = 1; next } /^<<< / { on = 0 } on { printf "%s|", $0 }' "$P16_S/shared.log"; }   # the hook's log, one line
p16_log() { tail -n 1 "$CASE_ROOT/.supervisor/logs/auto-2026-11-29-120000.jsonl" 2>/dev/null | jq -c '[.event, .handover, .handoff, .reason, .pr]' 2>/dev/null; }

GE_PR=https://github.com/vikashruhilgit/loomwright/pull/555
GE_READY='{"drain_result":"READY","termination_reason":"converged","ready_sha":"eb0e123e1584184cca438b53ed5145da79825acc"}'

# ---- H: the holder -------------------------------------------------------------------------------------------
if p16_case pick-current-set-then-picked 0; then
  P16_GEN="$(env -u LOOMWRIGHT_CLAIM_HOLDER bash "$P16_SUT" holder --run-id "$CASE_RUN")"
  NS_FRESH=1 p16_seam_set "NEXT_STEP_UNTIL=pick"
  NS_FRESH=1 p16_call "$P16_D" --start pick --session-id auto-2026-10-14-091517
  c="$(grep -c '^- claim_holder: ' "$CASE_RF")"
  if [ "$NC_RC" = 0 ] && [ "$c" = 1 ] && grep -qxF -- "- claim_holder: $P16_GEN" "$CASE_RF" && grep -qx -- '- coordinator_holder: absent' "$CASE_RF"; then
    ok "H1 (AC Holder) fresh phases, session env unset: claim_holder generated loomwright@<host>/<run_id> once, coordinator_holder: absent"
  else no "H1 claim_holder / coordinator_holder (rc=$NC_RC c=$c): $(sed -n '/^## Run Config/,/^## Queue/p' "$CASE_RF") $NC_ERR"; fi
  p16_seam_set "LOOMWRIGHT_CLAIM_HOLDER=$P16_GEN"
  NS_FRESH=1 p16_call "$P16_D" --start pick --session-id auto-2026-10-14-091517
  if grep -qx -- '- coordinator_holder: present' "$CASE_RF" && [ "$(grep -c '^- coordinator_holder: ' "$CASE_RF")" = 1 ]; then
    ok "H2 (AC Holder) a later PICK with the holder in the session env refreshes coordinator_holder: present in place"
  else no "H2 coordinator_holder not refreshed: $(grep coordinator_holder "$CASE_RF")"; fi
else no "H1 case not built"; fi

if p16_case pick-current-set-then-picked 0; then
  p16_seam_set "LOOMWRIGHT_CLAIM_HOLDER=bogus-holder" "NEXT_STEP_UNTIL=pick"
  before="$(cksum < "$CASE_RF")"
  p16_call "$P16_D" --start pick --session-id auto-2026-10-14-091517
  st_="$(printf '%s' "$NC_OUT" | jq -r '.stop // empty' 2>/dev/null)"; msg="$(printf '%s' "$NC_OUT" | jq -r '.message // empty' 2>/dev/null)"
  case "$msg" in *"claim holder invalid: pr-claim: LOOMWRIGHT_CLAIM_HOLDER must start with loomwright@"*) m=1 ;; *) m=0 ;; esac
  if [ "$NC_RC" = 0 ] && [ "$st_" = claim_holder_not_in_session ] && [ "$m" = 1 ] && [ "$(cksum < "$CASE_RF")" = "$before" ] \
     && ! grep -q '^lock acquire' "$CASE_DIR/rec.log" && [ ! -s "$P16_S/gh.log" ] && [ ! -e "$CASE_ROOT/.supervisor/automate/$CASE_RUN.next-step.json" ]; then
    ok "H3 (AC Holder) an invalid session holder ⇒ stop claim_holder_not_in_session ('claim holder invalid: <helper stderr>'), run file unchanged, no lock, no sidecar"
  else no "H3 invalid holder: rc=$NC_RC stop=$st_ msg=$msg lock=$(grep -c '^lock acquire' "$CASE_DIR/rec.log")"; fi
else no "H3 case not built"; fi

if p16_case pick-current-set-then-picked 1; then
  p16_seam_set "NEXT_STEP_UNTIL=pick"
  before="$(cksum < "$CASE_RF")"
  p16_call "$P16_D" --start pick --session-id auto-2026-10-14-091517
  st_="$(printf '%s' "$NC_OUT" | jq -r '.stop // empty' 2>/dev/null)"; msg="$(printf '%s' "$NC_OUT" | jq -r '.message // empty' 2>/dev/null)"
  case "$msg" in *"start Claude Code with LOOMWRIGHT_CLAIM_HOLDER=loomwright@<host>/<label> in its env, or drop --inline-phases"*) m=1 ;; *) m=0 ;; esac
  if [ "$st_" = claim_holder_not_in_session ] && [ "$m" = 1 ] && [ "$(cksum < "$CASE_RF")" = "$before" ] && [ ! -s "$P16_S/gh.log" ] \
     && ! grep -q '^lock acquire' "$CASE_DIR/rec.log" && ! grep -q coordinator_holder "$CASE_RF"; then
    ok "H4 (AC Holder, PIN inline stop) --inline-phases, session env unset ⇒ INIT stops claim_holder_not_in_session naming the fix, before any claim read or lock"
  else no "H4 inline stop: stop=$st_ msg=$msg gh=$(wc -l < "$P16_S/gh.log")"; fi
  p16_seam_set "LOOMWRIGHT_CLAIM_HOLDER=$P16_ME"
  p16_call "$P16_D" --start pick --session-id auto-2026-10-14-091517
  if [ "$NC_RC" = 0 ] && [ -z "$(printf '%s' "$NC_OUT" | jq -r '.stop // empty' 2>/dev/null)" ] && grep -q '^lock acquire' "$CASE_DIR/rec.log" \
     && [ "$(grep -c '^- claim_holder: ' "$CASE_RF")" = 1 ] && ! grep -q coordinator_holder "$CASE_RF"; then
    ok "H5 (AC Holder) --inline-phases with the holder in the session env ⇒ PICK goes on (no coordinator_holder line inline)"
  else no "H5 inline match: rc=$NC_RC out=$NC_OUT"; fi
else no "H4 case not built"; fi

# H6/H6b: the same stop on a --resume of a run that already recorded its holder, its item running with an open PR
# and our live claim on it ⇒ the plain release (ours-only), while the run lock is free; a held lock (a live session
# of this run) ⇒ no release. The run file stays unchanged either way
h6_case() {
  p16_case drain-owned-drain-started 1 || return 1
  p16_marker "$P16_ME" $((P16_NOW + 1800))
  printf '#!/usr/bin/env bash\nprintf "%%s\\n" "lockno $*" >> "$NS_REC_LOG"\n[ "${1:-}" = acquire ] && exit 1\nexit 0\n' > "$CASE_BIN/lockno"; chmod +x "$CASE_BIN/lockno"
  H6_BEFORE="$(cksum < "$CASE_RF")"
}
if h6_case; then
  p16_call "$P16_D" --start pick --session-id auto-2026-11-29-120000
  rl="$(printf '%s' "$NC_OUT" | jq -r '.claim_release // empty' 2>/dev/null)"
  if [ "$(printf '%s' "$NC_OUT" | jq -r '.stop // empty')" = claim_holder_not_in_session ] && case "$rl" in released*) true ;; *) false ;; esac \
     && grep -q '^DELETE repos/vikashruhilgit/loomwright/issues/comments/50 ' "$P16_S/gh.log" && [ "$(jq length "$P16_S/comments.json")" = 0 ] \
     && grep -q '^lock acquire ' "$CASE_DIR/rec.log" && grep -q '^lock release ' "$CASE_DIR/rec.log" && [ "$(cksum < "$CASE_RF")" = "$H6_BEFORE" ] && p16_quiet; then
    ok "H6 (AC Holder stop releases) --inline-phases resume, holder recorded, open PR, our live claim ⇒ the stop runs the plain release (no --parked) under a free run lock; run file unchanged"
  else no "H6 stop release: out=$NC_OUT gh=$(cat "$P16_S/gh.log") rec=$(cat "$CASE_DIR/rec.log")"; fi
else no "H6 case not built"; fi
if h6_case; then
  p16_seam_set "NEXT_STEP_LOCK_CMD=$CASE_BIN/lockno"
  p16_call "$P16_D" --start pick --session-id auto-2026-11-29-120000
  rl="$(printf '%s' "$NC_OUT" | jq -r '.claim_release // empty' 2>/dev/null)"
  if [ "$(printf '%s' "$NC_OUT" | jq -r '.stop // empty')" = claim_holder_not_in_session ] && case "$rl" in "not released: the run lock is held"*) true ;; *) false ;; esac \
     && [ "$(jq length "$P16_S/comments.json")" = 1 ] && ! grep -q '^DELETE ' "$P16_S/gh.log" && [ "$(cksum < "$CASE_RF")" = "$H6_BEFORE" ]; then
    ok "H6b … the run lock held (a live session of this run) ⇒ no release, the claim kept; the stop says so"
  else no "H6b held lock: out=$NC_OUT gh=$(cat "$P16_S/gh.log")"; fi
else no "H6b case not built"; fi

# ---- D: the owned drain --------------------------------------------------------------------------------------
D_PR=https://github.com/vikashruhilgit/loomwright/pull/542
if p16_case drain-owned-drain-started; then
  p16_call "$P16_D" --start drain
  inv="$(printf '%s' "$NC_OUT" | jq -r '.invocation // empty' 2>/dev/null)"
  if [ "$inv" = "/review-pr $D_PR --until-mergeable --no-auto-postmortem --claim-outer --claim-holder $P16_ME" ] && [ "$(p16_takes)" = 1 ] \
     && [ "$(jq '[.[] | select(.body | contains("holder='"$P16_ME"' "))] | length' "$P16_S/comments.json")" = 1 ]; then
    ok "D1 (AC take, PIN --claim-outer) inline: pr-claim.sh take before the owned-drain spawn; its invocation carries --claim-outer --claim-holder <claim_holder>"
  else no "D1 inline drain: inv=$inv takes=$(p16_takes) $NC_ERR"; fi
else no "D1 case not built"; fi
if p16_case drain-owned-drain-started; then
  NS_FRESH=1 p16_call "$P16_D" --start drain --session-id auto-2026-11-29-120000
  inv="$(printf '%s' "$NC_OUT" | jq -r '.invocation // empty' 2>/dev/null)"
  if [ "$inv" = "/review-pr $D_PR --until-mergeable --no-auto-postmortem --claim-outer --claim-holder $P16_ME" ] && [ "$(p16_takes)" = 1 ] \
     && [ "$(printf '%s' "$NC_OUT" | jq -r '.session // empty')" = fresh ]; then
    ok "D2 (AC take) fresh phases: the drain phase's invocation carries --claim-outer --claim-holder, the claim taken first"
  else no "D2 fresh drain: inv=$inv takes=$(p16_takes) $NC_ERR"; fi
else no "D2 case not built"; fi
if p16_case drain-owned-drain-started; then
  p16_marker "$P16_RIVAL" $((P16_NOW + 1800))
  p16_call "$P16_D" --start drain
  lease="$(jq -nr --argjson t $((P16_NOW + 1800)) '$t | todate')"
  msg="$(printf '%s' "$NC_OUT" | jq -r '.message // empty' 2>/dev/null)"
  if [ "$(printf '%s' "$NC_OUT" | jq -r '.do')" = park ] && [ "$(printf '%s' "$NC_OUT" | jq -r '.pause_reason')" = claimed ] \
     && case "$msg" in "claimed by $P16_RIVAL (lease until $lease)"*) true ;; *) false ;; esac \
     && grep -q '^- pause_reason: claimed$' "$CASE_RF" && grep -q '^- item: .* | status: running | ' "$CASE_RF" && grep -q '^## Status: paused' "$CASE_RF" \
     && grep -q '^lock release' "$CASE_DIR/rec.log" && ! grep -q 'owned drain started' <(p16_prog | tail -n 2) && p16_quiet; then
    ok "D3 (AC held, PIN claimed enum) held by another ⇒ run-level park claimed ('claimed by <holder> (lease until <ts>)'), item still running, lock released, no drain, no handover"
  else no "D3 held park: out=$NC_OUT err=$NC_ERR"; fi
  # the claimed park ended: the plain release ran (no --parked: the hook log stays empty) — then a
  # later take, once the rival is gone, clears the run-level reason
  jq '[]' "$P16_S/comments.json" > "$P16_S/c.t" && mv "$P16_S/c.t" "$P16_S/comments.json"
  bash "$H" current-set "$CASE_RF" --status running >/dev/null 2>&1; sed -i.b 's/^## Status: paused/## Status: running/' "$CASE_RF"
  p16_call "$P16_D" --start drain
  if [ "$(printf '%s' "$NC_OUT" | jq -r '.what // empty')" = "owned drain" ] && grep -q '^- pause_reason: null$' "$CASE_RF"; then
    ok "D3b a take after the claim is free ⇒ the drain spawns and the run-level pause_reason claimed is cleared"
  else no "D3b re-take: out=$NC_OUT $(grep pause_reason "$CASE_RF")"; fi
else no "D3 case not built"; fi
if p16_case drain-owned-drain-started; then
  p16_seam_set "STUB_FAIL=GET#1"
  p16_call "$P16_D" --start drain
  if [ "$(printf '%s' "$NC_OUT" | jq -r '.pause_reason // empty')" = claim_unreadable ] && grep -q '^- pause_reason: claim_unreadable$' "$CASE_RF" \
     && grep -q '^- item: .* | status: running | ' "$CASE_RF" && [ "$(printf '%s' "$NC_OUT" | jq -r '.do')" = park ]; then
    ok "D4 (AC unreadable) an unreadable claim (exit 12) ⇒ the same run-level park with claim_unreadable, no drain"
  else no "D4 unreadable: out=$NC_OUT"; fi
else no "D4 case not built"; fi
if new_scratch "$FIX/drain-owned-drain-started"; then
  R_SEAMS="$CASE_DIR/o.seams"; printf '%s\n' "LOOMWRIGHT_CLAIM_OWNERS=vikashruhilgit" > "$R_SEAMS"   # in-scope owner, no origin
  ns_call "$DRIVER" --start drain
  inv="$(printf '%s' "$NC_OUT" | jq -r '.invocation // empty' 2>/dev/null)"
  if [ "$inv" = "/review-pr $D_PR --until-mergeable --no-auto-postmortem" ] && ! grep -q 'claim_holder' "$CASE_RF"; then
    ok "O1 (AC out of scope) no GitHub origin / no claim_holder line ⇒ no claim call, today's drain invocation"
  else no "O1 out of scope: inv=$inv"; fi
fi

# ---- G: the gate ---------------------------------------------------------------------------------------------
# g_park <leg extra seams…> — gate-eval-merge driven to a gate-eval PARK (non-interactive: decide-first), our live claim
g_park() {
  p16_case gate-eval-merge || return 1
  p16_marker "$P16_ME" $((P16_NOW + 1800))
  p16_seam_set "P16_GATE=PARK: checks not green (ci pending; claude-review queued)" "$@"
  p16_call "$P16_D" --non-interactive --session-id auto-2026-11-29-120000 --result "$GE_READY"
}
if p16_case gate-eval-merge; then
  p16_seam_set "NEXT_STEP_UNTIL=gate-eval"
  p16_call "$P16_D" --result "$GE_READY"
  if [ "$(printf '%s' "$NC_OUT" | jq -r '.pause_reason // empty')" = claimed ] && ! grep -q 'helper gate-eval' "$CASE_DIR/rec.log" \
     && grep -q '^- pause_reason: claimed$' "$CASE_RF" && grep -q 'parked claimed — .*(assert before gate-eval, exit 11)' "$CASE_RF"; then
    ok "G1 (AC Gate, PIN assert) no live claim of ours ⇒ the assert fails, parked claimed, gate-eval NOT called"
  else no "G1 assert park: out=$NC_OUT rec=$(cat "$CASE_DIR/rec.log")"; fi
  case "$(printf '%s' "$NC_OUT" | jq -r '.message // empty' 2>/dev/null)" in *"--resume once it is free: RECONCILE takes the claim again and re-enters the gate"*) G1_MSG=1 ;; *) G1_MSG=0 ;; esac
  # R1: the --resume G1's park message promises — RECONCILE (the sidecar wiped, as a --resume does; the drain's
  # READY head recorded) routes the running item back to the gate: the claim taken again, then gate-eval — never
  # the owner-decides stop, never a second drain
  awk -v l="- ready_sha: eb0e123e1584184cca438b53ed5145da79825acc | ready_at: 2026-10-15T09:53:21Z | termination_reason: converged" '{ print } /^- owned_drain_started: / { print l }' "$CASE_RF" > "$CASE_RF.t" && mv "$CASE_RF.t" "$CASE_RF"
  rm -f "$CASE_ROOT/.supervisor/automate/$CASE_RUN.next-step.json"
  { printf '0\tpr view %s --json state,mergedAt\t{"state":"OPEN","mergedAt":null}\n' "$GE_PR"; cat "$CASE_GH"; } > "$CASE_GH.t" && mv "$CASE_GH.t" "$CASE_GH"
  : > "$CASE_DIR/rec.log"; : > "$P16_S/gh.log"
  p16_seam_set "NEXT_STEP_FROM=reconcile" "NEXT_STEP_UNTIL=gate-eval" "P16_GATE=MERGE"
  p16_call "$P16_D" --session-id auto-2026-11-29-120000
  if [ "$G1_MSG" = 1 ] && [ "$(p16_takes)" = 1 ] && grep -q "^helper gate-eval gate-eval $GE_PR .* holder=$P16_ME\$" "$CASE_DIR/rec.log" \
     && grep -qF "claim taken again for $GE_PR — re-entering the gate after the READY drain (ready_sha eb0e123e1584184cca438b53ed5145da79825acc)" "$CASE_RF" \
     && grep -q '^- pause_reason: null$' "$CASE_RF" && grep -q 'gate-eval: MERGE' "$CASE_RF" \
     && [ "$(printf '%s' "$NC_OUT" | jq -r '.what // empty' 2>/dev/null)" != "owned drain" ] \
     && ! grep -q 'the owner decides' <<<"$NC_OUT"; then
    ok "R1 (AC Gate resume) the G1 park ⇒ --resume's RECONCILE takes the claim again and re-enters gate-eval (holder in its env), pause_reason cleared — no owner-decides stop, no second drain"
  else no "R1 resume after the assert park: msg=$G1_MSG takes=$(p16_takes) out=$NC_OUT rec=$(cat "$CASE_DIR/rec.log") err=$NC_ERR prog=$(p16_prog | tail -n 3)"; fi
else no "G1 case not built"; fi
if p16_case gate-eval-merge; then
  p16_marker "$P16_ME" $((P16_NOW + 1800))
  p16_seam_set "NEXT_STEP_UNTIL=gate-eval" "P16_GATE=MERGE"
  p16_call "$P16_D" --result "$GE_READY"
  if grep -q "^helper gate-eval gate-eval $GE_PR .* holder=$P16_ME\$" "$CASE_DIR/rec.log" && [ "$(jq length "$P16_S/comments.json")" = 0 ] \
     && grep -q '^DELETE repos/vikashruhilgit/loomwright/issues/comments/50 ' "$P16_S/gh.log" && p16_quiet && ! grep -q 'claim handed\|claim released' "$CASE_RF"; then
    ok "E1 (AC MERGE) gate-eval runs with LOOMWRIGHT_CLAIM_HOLDER set to the run's holder in its env; MERGE ⇒ plain release, no hook run"
  else no "E1 MERGE: rec=$(cat "$CASE_DIR/rec.log") gh=$(cat "$P16_S/gh.log") hook=$(cat "$P16_S/hook.log")"; fi
else no "E1 case not built"; fi

P16_HEAD=0123456789abcdef0123456789abcdef01234567
P16_REASON="checks not green (ci pending; claude-review queued)"
if g_park; then
  G2_CUR="$(p16_cur)"; G2_RC="$NC_RC"
  if [ "$(wc -l < "$P16_S/hook.log" | tr -d ' ')" = 1 ] && [ "$(p16_order)" = "hook label " ] && [ "$(jq length "$P16_S/comments.json")" = 1 ] \
     && [ "$(p16_hook)" = "env: repo=vikashruhilgit/loomwright pr=555 holder=$P16_ME head=$P16_HEAD reason=$P16_REASON|argc: 0|stdin: |holder-env: $P16_ME|" ] \
     && grep -qF 'claim handed over by the on-park hook (handover: done, parked label: added)' "$CASE_RF" \
     && grep -q '^- item: .* | status: awaiting_merge | ' "$CASE_RF" && grep -q 'parked awaiting_merge .* — gate-eval PARK: checks not green' "$CASE_RF" \
     && [ ! -s "$CASE_ROOT/.supervisor/logs/auto-2026-11-29-120000.jsonl" ]; then
    ok "G2 (AC E3, PIN hook takeover) gate-eval PARK, the hook answers {\"ok\": true} ⇒ one hook run as the run's holder (env words: repo, pr, holder, head, reason verbatim; no argv, no stdin), the label, no marker deleted; Progress 'claim handed over by the on-park hook (handover: done, parked label: added)', no session-log line"
  else no "G2 hook takeover: order=$(p16_order) hook=$(p16_hook) comments=$(jq length "$P16_S/comments.json") prog=$(p16_prog | tail -n 3)"; fi
else no "G2 case not built"; fi
# g_refused <leg> <handover> <reason> <want order> <label> — a non-done park: the Progress line, then release before
# the label, and one pr_claim_handoff line with the key set unchanged and handoff "none"
g_refused() {
  local w="claim released (handover: $2, parked label: added, $3)" lg
  lg="$(p16_log)"
  if grep -qF "$w" "$CASE_RF" && [ "$(p16_order)" = "$4" ] && [ "$(jq length "$P16_S/comments.json")" = 0 ] \
     && [ "$lg" = "[\"pr_claim_handoff\",\"$2\",\"none\",\"$3\",\"$GE_PR\"]" ] \
     && grep -q '^- item: .* | status: awaiting_merge | ' "$CASE_RF" && [ "$(p16_cur)" = "${G2_CUR:-x}" ] && [ "$NC_RC" = "${G2_RC:-x}" ]; then
    ok "$1 (AC E3${6:-}) $5 ⇒ release, then label (order '$4'); Progress '$w'; one pr_claim_handoff line (handoff \"none\"); the park block and exit code identical to G2's"
  else no "$1 $5: order=$(p16_order) comments=$(jq length "$P16_S/comments.json") log=$lg prog=$(p16_prog | tail -n 2) cur-same=$([ "$(p16_cur)" = "${G2_CUR:-x}" ] && echo y)"; fi
}
if g_park "LOOMWRIGHT_CLAIM_ON_PARK="; then
  g_refused G3 skipped no_hook "delete label " "no hook set" ", PIN handoff none"
  if [ -s "$P16_S/hook.log" ] || grep -q '^PRVIEW ' "$P16_S/gh.log"; then no "G3b no hook: the hook ran or the head was read: $(cat "$P16_S/hook.log") $(grep PRVIEW "$P16_S/gh.log")"
  else ok "G3b … with no hook set nothing runs and the head is not read"; fi
else no "G3 case not built"; fi
if g_park 'STUB_HOOK_OUT={"ok":false}' "STUB_HOOK_RC=1"; then
  g_refused G4 refused hook_failed "hook delete label " "the hook exits 1 with {\"ok\":false}"
else no "G4 case not built"; fi
if p16_case gate-eval-merge && printf '#!/bin/sh\n' > "$CASE_DIR/not-exec"; then
  p16_marker "$P16_ME" $((P16_NOW + 1800))
  p16_seam_set "P16_GATE=PARK: $P16_REASON" "LOOMWRIGHT_CLAIM_ON_PARK=$CASE_DIR/not-exec"
  p16_call "$P16_D" --non-interactive --session-id auto-2026-11-29-120000 --result "$GE_READY"
  g_refused G5 skipped hook_not_executable "delete label " "the hook setting names a file that is not executable"
else no "G5 case not built"; fi
if g_park "STUB_HEAD=not-a-sha"; then
  g_refused G6 skipped head_unreadable "delete label " "the head read is not 40 hex"
  [ ! -s "$P16_S/hook.log" ] && ok "G6b … the hook never ran" || no "G6b the hook ran on an unreadable head: $(cat "$P16_S/hook.log")"
else no "G6 case not built"; fi
if g_park 'STUB_HOOK_OUT={"ok":"true"}'; then
  g_refused G7 refused hook_not_ok "hook delete label " "the hook answers {\"ok\":\"true\"} (a string, not the boolean)"
else no "G7 case not built"; fi
if g_park "STUB_HOOK_OUT=none"; then
  g_refused G8 refused hook_no_answer "hook delete label " "the hook exits 0 with no output"
else no "G8 case not built"; fi
if g_park "LOOMWRIGHT_CLAIM_WATCHDOG_S=1" "STUB_HOOK_SLEEP=6"; then
  g_refused G9 refused timeout "hook delete label " "the hook outlives the watchdog"
else no "G9 case not built"; fi
# G10: a marker delete that fails (twice: its one retry, with no delay, too) ⇒ the release note stays beside the reason
if g_park "LOOMWRIGHT_CLAIM_ON_PARK=" "LOOMWRIGHT_CLAIM_NET_RETRY_DELAYS=0" "STUB_FAIL=DELETE#1 DELETE#2"; then
  lg="$(p16_log)"
  if grep -qF 'claim released (handover: skipped, parked label: added, no_hook delete_failed=1)' "$CASE_RF" \
     && [ "$lg" = "[\"pr_claim_handoff\",\"skipped\",\"none\",\"no_hook delete_failed=1\",\"$GE_PR\"]" ]; then
    ok "G10 (AC E3) a failed marker delete ⇒ Progress 'claim released (handover: skipped, parked label: added, no_hook delete_failed=1)': the release note kept beside the reason, in the log line too"
  else no "G10 release note: log=$lg prog=$(p16_prog | tail -n 2)"; fi
else no "G10 case not built"; fi

# ---- E: every other ending releases plainly ------------------------------------------------------------------
if p16_case park-first-ready-park; then
  p16_marker "$P16_ME" $((P16_NOW + 1800))
  p16_call "$P16_D" --non-interactive --result '{"drain_result":"READY","termination_reason":"converged","ready_sha":"028cbed6b8e3588f93731d6b862f0bc334de1d96"}'
  if grep -q '^- item: .* | status: awaiting_merge | ' "$CASE_RF" && [ "$(jq length "$P16_S/comments.json")" = 0 ] && p16_quiet; then
    ok "E2 (AC safe mode) a safe-mode awaiting_merge park ⇒ plain release, no hook run"
  else no "E2 safe park: $(p16_cur) comments=$(jq length "$P16_S/comments.json") $NC_ERR"; fi
fi
if p16_case escalated-park; then
  p16_marker "$P16_ME" $((P16_NOW + 1800))
  p16_call "$P16_D" --non-interactive --result '{"drain_result":"ESCALATED","termination_reason":"bound_hit","escalation_cause":"check_red_unrelated","escalation_check":"ci","escalation_sha":"247e203","progress_note":"owned drain ESCALATED (pause_reason: escalated) — required check ci cannot execute"}'
  if grep -q '^- item: .* | status: escalated | ' "$CASE_RF" && [ "$(jq length "$P16_S/comments.json")" = 0 ] && p16_quiet; then
    ok "E3 (AC escalated) an escalated park ⇒ plain release, no hook run"
  else no "E3 escalated: $(p16_cur) $NC_ERR"; fi
fi

# ---- F: the fix-now re-drain ---------------------------------------------------------------------------------
FX_ANS="{\"answers\":[{\"draft\":\"<ROOT>/.supervisor/requirements/proposed/automate-2026-10-13-181331--39a-sweep-and-janitor-1c7166--dismissed-d90c587e.md\",\"name\":\"automate-2026-10-13-181331--39a-sweep-and-janitor-1c7166--dismissed-d90c587e.md\",\"title\":\"Dismissed finding\",\"decision\":\"fix-now\"}]}"
f_case() {
  p16_case dismissed-fix-now-re-drain || return 1
  printf '%s\n' "${FX_ANS//<ROOT>/$CASE_ROOT}" > "$CASE_ROOT/.supervisor/automate/$CASE_RUN.next-step.json"
  p16_seam_set "NEXT_STEP_FROM=fix-now"
}
if f_case; then
  p16_call "$P16_D"
  di="$(printf '%s' "$NC_OUT" | jq -r '.drain_invocation // empty' 2>/dev/null)"
  if [ "$di" = "/review-pr $GE_PR --until-mergeable --no-auto-postmortem --claim-outer --claim-holder $P16_ME" ] && [ "$(p16_takes)" = 1 ]; then
    ok "F1 (AC re-drain) the fix-now re-drain takes the claim first; its drain_invocation carries --claim-outer --claim-holder"
  else no "F1 fix-now: di=$di takes=$(p16_takes) out=$NC_OUT $NC_ERR"; fi
fi
if f_case; then
  p16_marker "$P16_RIVAL" $((P16_NOW + 1800))
  p16_call "$P16_D"
  if [ "$(printf '%s' "$NC_OUT" | jq -r '.pause_reason // empty')" = claimed ] && grep -q '^- item: .* | status: awaiting_merge | ' "$CASE_RF" \
     && [ "$(printf '%s' "$NC_OUT" | jq -r '.what // empty')" != "fix-now re-drain" ]; then
    ok "F2 (AC re-drain held) held ⇒ parked claimed before the re-drain (the item keeps awaiting_merge), no spawn"
  else no "F2 fix-now held: out=$NC_OUT"; fi
fi

# F3: fresh phases with the holder absent from the coordinator session ⇒ no fix-now offer (the re-drain runs inline,
# where the claim guard would refuse its PR writes); the control (present) still offers it
f3_run() { # <present|absent>
  p16_case park-first-ready-park || return 1
  awk -v l="- coordinator_holder: $1" '{ print } /^- claim_holder: / { print l }' "$CASE_RF" > "$CASE_RF.t" && mv "$CASE_RF.t" "$CASE_RF"
  p16_marker "$P16_ME" $((P16_NOW + 1800))
  NS_FRESH=1 p16_call "$P16_D" --session-id auto-2026-11-29-120000 --result '{"drain_result":"READY","termination_reason":"converged","ready_sha":"028cbed6b8e3588f93731d6b862f0bc334de1d96"}'
}
if f3_run present; then F3_CTL="$(printf '%s' "$NC_OUT" | jq -r '.do // empty')"; fi
if f3_run absent; then
  if grep -qF 'fix-now unavailable: holder not in this session' "$CASE_RF" && [ "$(printf '%s' "$NC_OUT" | jq -r '.do // empty')" != ask ] \
     && [ "${F3_CTL:-}" = ask ]; then
    ok "F3 (AC fresh fix-now) fresh phases, coordinator_holder: absent ⇒ 'fix-now unavailable: holder not in this session', the findings followed up, no ask (control: present ⇒ the ask)"
  else no "F3 fresh fix-now: ctl=${F3_CTL:-none} out=$NC_OUT prog=$(p16_prog | tail -n 3)"; fi
fi

# ---- P: no push to the base ----------------------------------------------------------------------------------
# the driver's trail / close-out steps (the done termination's trail-pr, SYNC's closeout) under a stub git that logs
# every push argv (and refuses it: nothing leaves the sandbox); every other git call is the real one. wave-build is
# not drivable from a single-checkout golden case (it needs lanes, their pushed branches and a bare origin): its
# pushes are logged and judged the same way by W1z in test-wave-build.sh. The stub and the matcher are the shared
# ones (push-log-lib.sh), so P1, P2 and W1z judge one way
. "$HERE/push-log-lib.sh"
P16_GIT="$(command -v git)"
p1_case() { # <fixture>
  p16_case "$1" || return 1
  pl_git_stub "$CASE_BIN/git" "$CASE_DIR/push.log" refuse "$P16_GIT" || return 1
  : > "$CASE_DIR/push.log"
}
p1_bad() { pl_base_pushes "$CASE_DIR/push.log" main; }   # the push lines to the base (main), or bare from it
P1_PUSHES=0; P1_BAD=""
if p1_case termination-queue-resolved; then
  bash "$H" queue-checkoff "$CASE_RF" .supervisor/requirements/parallel-automate/18-backlog-board-and-right-size.md >/dev/null 2>&1
  p16_seam_set "NEXT_STEP_FROM=terminate" "LOOMWRIGHT_PROC_REGISTRY_DIR=$CASE_ROOT/.procs"
  p16_call "$P16_D" --session-id auto-2026-11-29-120000
  P1_PUSHES=$((P1_PUSHES + $(grep -c . "$CASE_DIR/push.log" || true))); P1_BAD="$P1_BAD$(p1_bad)"
fi
if p1_case sync-closeout-no-trail; then
  p16_seam_set "NEXT_STEP_FROM=sync" "NEXT_STEP_UNTIL=sync"
  p16_call "$P16_D" --session-id auto-2026-10-15-040641
  P1_PUSHES=$((P1_PUSHES + $(grep -c . "$CASE_DIR/push.log" || true))); P1_BAD="$P1_BAD$(p1_bad)"
fi
# control: the matcher flags each base form (among them a bare `-C <dir> push` from main) and leaves the clean
# forms alone — a vacuous or over-eager matcher would decide every leg
P1_CTL="$(pl_matcher_control main "$WORK/p16-push.ctl")"
if [ -z "$P1_BAD" ] && [ "${P1_CTL%/*}" = "${P1_CTL#*/}" ]; then
  ok "P1 (AC no push to base) the done termination's trail and SYNC's closeout under a push-logging git: $P1_PUSHES push(es), none landing on main (destination resolved per refspec) (matcher control $P1_CTL)"
else no "P1 a push to the base: $P1_BAD (matcher control: $P1_CTL)"; fi

# P2: the metadata push. The REAL meta-sync.sh (init on the seed, then meta-publish's push and the trail-style
# `meta-sync.sh push --branch … --paths-from` lane-convert-ready / lane-remove --abandon run) from checkouts ON main,
# under a PASS-THROUGH push-logging git, against a scratch bare origin: every remote is a local path in $WORK, so
# nothing reaches the network or the real metadata branch. Judged by the same matcher; the pushes must land on
# loomwright-meta and main must not move
P2_W="$WORK/p16-meta"; P2_O="$P2_W/origin.git"; P2_LOG="$P2_W/push.log"; P2_RQ=".supervisor/requirements"
p2_env() { env PATH="$P2_W/bin:$PATH" HOME="$P2_W/home" GIT_CONFIG_NOSYSTEM=1 GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@test.invalid \
  GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@test.invalid "$@"; }
mkdir -p "$P2_W/bin" "$P2_W/home"; : > "$P2_LOG"
pl_git_stub "$P2_W/bin/git" "$P2_LOG" pass "$P16_GIT"
P2_OK=0; P2_MAIN0=""
if p2_env git init -q --bare "$P2_O" && p2_env git --git-dir="$P2_O" symbolic-ref HEAD refs/heads/main \
   && p2_env git init -q "$P2_W/seed" && p2_env git -C "$P2_W/seed" symbolic-ref HEAD refs/heads/main \
   && printf '.supervisor/\n' > "$P2_W/seed/.gitignore" \
   && p2_env bash "$HERE/setup-memory.sh" --root "$P2_W/seed" apply --branch-mode loomwright-meta >/dev/null 2>&1 \
   && rm -f "$P2_W/seed"/.gitignore.backup.* && echo code > "$P2_W/seed/app.txt" \
   && p2_env git -C "$P2_W/seed" add .gitignore app.txt && p2_env git -C "$P2_W/seed" commit -qm code \
   && p2_env git -C "$P2_W/seed" remote add origin "$P2_O" && p2_env git -C "$P2_W/seed" push -q origin main:main \
   && : > "$P2_LOG" \
   && P2_MAIN0="$(p2_env git --git-dir="$P2_O" rev-parse -q --verify refs/heads/main 2>/dev/null)" \
   && P2_INIT="$(p2_env bash "$HERE/meta-sync.sh" init --root "$P2_W/seed" 2>&1)" \
   && p2_env git clone -q "$P2_O" "$P2_W/work" >/dev/null 2>&1; then P2_OK=1; fi
# (the log is emptied after the seed's own `push origin main:main`: that is fixture setup, not an engine step; the
# metadata branch's init push from the seed, on main, is the first logged one). P2_MAIN0 is read right after the seed
# push, before `meta-sync.sh init`, so the main-unmoved check below covers init too
if [ "$P2_OK" = 1 ]; then
  mkdir -p "$P2_W/work/$P2_RQ"; echo "story" > "$P2_W/work/$P2_RQ/p2-a.md"; printf '%s\n' "$P2_RQ/p2-a.md" > "$P2_W/list"
  P2_PUB="$(cd "$P2_W/work" && p2_env bash "$H" meta-publish --paths-from "$P2_W/list" --root "$P2_W/work" 2>/dev/null)"
  echo "story, revised" > "$P2_W/work/$P2_RQ/p2-a.md"
  P2_RAW="$(cd "$P2_W/work" && p2_env bash "$HERE/meta-sync.sh" push --branch loomwright-meta --root "$P2_W/work" --paths-from "$P2_W/list" 2>&1)"; P2_RC=$?
fi
P2_N="$(grep -c . "$P2_LOG" 2>/dev/null || true)"; P2_BAD="$(pl_base_pushes "$P2_LOG" main)"
P2_ON="$(git --git-dir="$P2_O" show "loomwright-meta:$P2_RQ/p2-a.md" 2>/dev/null)"
P2_BR="$(sed -n 's/.* | branch=//p' "$P2_LOG" | sort -u | tr '\n' ' ')"
if [ "$P2_OK" = 1 ] && case "$P2_PUB" in "meta-publish: pushed loomwright-meta "*) true ;; *) false ;; esac && [ "${P2_RC:-1}" = 0 ] \
   && [ "${P2_N:-0}" -ge 3 ] && [ -z "$P2_BAD" ] && [ "$P2_BR" = "main " ] && [ "$P2_ON" = "story, revised" ] \
   && [ -n "$P2_MAIN0" ] && [ "$(git --git-dir="$P2_O" rev-parse -q --verify refs/heads/main 2>/dev/null)" = "$P2_MAIN0" ] \
   && [ "${P1_CTL%/*}" = "${P1_CTL#*/}" ]; then
  ok "P2 (AC no push to base) the metadata push (meta-sync.sh init, meta-publish, then meta-sync.sh push --paths-from) from checkouts on main under a push-logging git: $P2_N push(es), all to loomwright-meta, none to main, no bare push; main unmoved (matcher control $P1_CTL)"
else no "P2 metadata push: ok=$P2_OK pub=$P2_PUB rc=${P2_RC:-unset} n=$P2_N branches=$P2_BR bad=$P2_BAD on=$P2_ON init=${P2_INIT:-} raw=${P2_RAW:-} log=$(cat "$P2_LOG")"; fi

# ---- M: --merge-parked takes before its gate, and its gate PARK runs the hook once ---------------------------
# m_case <holder line 1|0> — reconcile-closeout-merged parked awaiting_merge after a READY drain (its head recorded),
# its PR OPEN: the --merge-parked fixture; m_run runs the entry. The fixture's setup adds a local bare origin (so
# p16_case's github.com one is not added): with no holder line the scope probe must read a github.com origin, so the
# FETCH url is set to it and the push url kept on the bare repo — and those legs stop at the gate (a PARK, or the
# claim park), so nothing reads the network
m_case() {
  local head
  p16_case reconcile-closeout-merged "$1" || return 1
  if [ "$1" = 0 ]; then
    git -C "$CASE_ROOT" remote set-url --push origin "$(git -C "$CASE_ROOT" remote get-url origin)" \
      && git -C "$CASE_ROOT" remote set-url origin https://github.com/vikashruhilgit/loomwright.git || return 1
  fi
  head="$(git -C "$CASE_ROOT" rev-parse HEAD 2>/dev/null)"
  awk -v l="- ready_sha: $head | ready_at: 2026-10-15T09:53:21Z | termination_reason: converged" '{ print } /^- owned_drain_started: / { print l }' "$CASE_RF" > "$CASE_RF.t" && mv "$CASE_RF.t" "$CASE_RF"
  mv "$CASE_GH" "$CASE_GH.fixture"
  { printf '0\tpr view %s --json state,mergedAt\t{"state":"OPEN","mergedAt":null}\n' "$GE_PR"
    printf '0\tpr view %s --json headRefOid,headRefName,baseRefName\t{"headRefOid":"%s","headRefName":"feature/af39a-sweep","baseRefName":"main"}\n' "$GE_PR" "$head"
    printf '0\tapi repos/vikashruhilgit/loomwright/issues/555/comments --paginate\t[]\n0\tapi repos/vikashruhilgit/loomwright/pulls/555/reviews --paginate\t[]\n'
    printf '0\tapi repos/vikashruhilgit/loomwright/pulls/555/comments --paginate\t[]\n0\tapi repos/vikashruhilgit/loomwright/compare/main...*\t{"behind_by":0}\n'; cat "$CASE_GH.fixture"; } > "$CASE_GH"
}
m_run() {
  NC_OUT="$(in_case "$P16_D" "$R_SEAMS" bash "$P16_D" --merge-parked "$CASE_ROOT/.supervisor/automate" --run "$CASE_RUN" --session-id auto-2026-11-29-120000 2>"$CASE_DIR/nc.err")"; NC_RC=$?
  printf '%s\n' "$NC_OUT" >> "$P16_INSTR"
}
if m_case 1; then
  p16_seam_set "P16_GATE=PARK: review decision blocking"
  m_run
  # the take's own claimed label comes first, then the park's hook and parked label
  if [ "$(p16_takes)" = 1 ] && [ "$(p16_order)" = "label hook label " ] && grep -q 'helper gate-eval' "$CASE_DIR/rec.log" \
     && grep -qxF 'hook review decision blocking' "$P16_S/hook.log" && grep -q '^- item: .* | status: awaiting_merge | ' "$CASE_RF" \
     && grep -qF 'claim handed over by the on-park hook (handover: done, parked label: added)' "$CASE_RF"; then
    ok "M1 (AC merge-parked) --merge-parked takes the claim before its gate; the gate's PARK ⇒ the same single hook run, Progress 'claim handed over by the on-park hook'"
  else no "M1 merge-parked: rc=$NC_RC takes=$(p16_takes) order=$(p16_order) out=$NC_OUT err=$(head -c 400 "$CASE_DIR/nc.err")"; fi
else no "M1 case not built"; fi
# M2: --merge-parked on a run with NO claim_holder line, in scope (github.com origin), the session's holder one the
# helper refuses and a rival's live claim ⇒ claim_unreadable, no take, no gate-eval (fail CLOSED, never unclaimed).
# M2c control: the same run with a valid session holder ⇒ the in-memory holder takes and gate-eval runs with it
if m_case 0; then
  p16_marker "$P16_RIVAL" $((P16_NOW + 1800))
  p16_seam_set "LOOMWRIGHT_CLAIM_HOLDER=bogus-holder" "P16_GATE=MERGE"
  m_run
  if ! grep -q 'helper gate-eval' "$CASE_DIR/rec.log" && [ "$(p16_takes)" = 0 ] && [ "$(jq length "$P16_S/comments.json")" = 1 ] \
     && [ "$(printf '%s' "$NC_OUT" | jq -r '.pause_reason // empty' 2>/dev/null)" = claim_unreadable ] && grep -q '^- pause_reason: claim_unreadable$' "$CASE_RF" \
     && grep -q 'parked claim_unreadable — .*claim holder invalid: .*(take before merge-gate, no claim call)' "$CASE_RF" \
     && grep -q '^- item: .* | status: awaiting_merge | ' "$CASE_RF" && ! grep -q '^- claim_holder: ' "$CASE_RF"; then
    ok "M2 (AC merge-parked fail CLOSED) no claim_holder line, holder refused, a rival's claim ⇒ parked claim_unreadable, no take, gate-eval NOT called, ## Run Config untouched"
  else no "M2 unresolved holder: rc=$NC_RC takes=$(p16_takes) out=$NC_OUT rec=$(cat "$CASE_DIR/rec.log") err=$(head -c 400 "$CASE_DIR/nc.err")"; fi
else no "M2 case not built"; fi
if m_case 0; then
  p16_seam_set "LOOMWRIGHT_CLAIM_HOLDER=$P16_ME" "P16_GATE=PARK: review decision blocking"
  m_run
  if [ "$(p16_takes)" = 1 ] && grep -q "^helper gate-eval gate-eval $GE_PR .* holder=$P16_ME\$" "$CASE_DIR/rec.log" && ! grep -q '^- claim_holder: ' "$CASE_RF"; then
    ok "M2c (control) the same run with a valid session holder ⇒ the in-memory holder takes the claim and gate-eval runs with it (## Run Config untouched)"
  else no "M2c control: rc=$NC_RC takes=$(p16_takes) out=$NC_OUT rec=$(cat "$CASE_DIR/rec.log") err=$(head -c 400 "$CASE_DIR/nc.err")"; fi
else no "M2c case not built"; fi

# ---- L: no holder command prefix in any instruction ----------------------------------------------------------
bad="$(jq -r 'select(.stop != "claim_holder_not_in_session") | tostring' "$P16_INSTR" 2>/dev/null | grep -F 'LOOMWRIGHT_CLAIM_HOLDER=' || true)"
cmd="$(jq -r '[.invocation, .drain_invocation, .launch, .prompt, .then] | map(select(. != null)) | .[]' "$P16_INSTR" 2>/dev/null | grep -F 'LOOMWRIGHT_CLAIM_HOLDER=' || true)"
n="$(grep -c . "$P16_INSTR" || true)"
if [ -z "$bad" ] && [ -z "$cmd" ] && [ "$n" -gt 10 ]; then
  ok "L1 (AC no prefix) prompt-lint: none of the $n instructions this part printed carries a holder command prefix (the INIT stop's message names the env setting as the fix, nowhere a command)"
else no "L1 prompt-lint: $bad $cmd (n=$n)"; fi
R_SEAMS="$WORK/seams.none"   # the shared no-seams file (and so the shared out-of-scope owner) for every later leg
