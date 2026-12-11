declare -F setup_case >/dev/null && [ -n "${WORK:-}" ] && [ -d "$WORK" ] || { echo "${BASH_SOURCE[0]##*/}: run via test-review-heal-next-step.sh, never standalone (its cases need the suite's \$WORK)" >&2; exit 2; }
# 00-defs — the constants and helper functions more than one part reads, moved verbatim out of the sections
# that first defined them (2026-12-11), so a pool group runs any part without the parts before it. Sourced
# by the runner before every group.
# a_refusal <driver> <expected name> <label>
a_refusal() {
  local d="$1" want="$2" lbl="$3" s1 s2
  s1="$(snapshot)"; drv "$d" --start fallback; s2="$(snapshot)"
  if [ "$RCV" = 2 ] && [ -z "$OUT" ] && grep -q "^review-heal-next-step: $want — " <<<"$ERR" && [ "$s1" = "$s2" ]; then
    ok "A: $lbl ⇒ exit 2 $want, nothing printed or written"; return 0
  fi
  no "A: $lbl ⇒ rc $RCV, stdout '${OUT:0:60}', stderr '${ERR:0:120}', files $( [ "$s1" = "$s2" ] && echo same || echo changed)"; return 1
}
leg_a() { # <driver> — 0 when every refusal holds
  local d="$1" r=0
  setup_case "$FIX/fallback-no-review-lens"
  drv "$d" --start drain
  [ "$(printf '%s' "$OUT" | jq -r '.what' 2>/dev/null)" = "fallback review" ] || { no "A: the no-lens case did not print the fallback spawn first"; return 1; }
  a_refusal "$d" fallback_already_spawned "a second request while the spawn is pending" || r=1
  drv "$d" --result-file "$FIX/fallback-no-review-lens/report-1.json"
  a_refusal "$d" fallback_already_spawned "a second request after the run's done" || r=1
  setup_case "$FIX/converged-ready"
  drv "$d" --start drain
  a_refusal "$d" fallback_not_earned "a request before the run spawned it" || r=1
  return "$r"
}
MP_A="gh pr"; MP_B="merge"; MP_C="--squash"
leg_s() { # <driver> <instructions file> — 0 when clean
  local d="$1" f="$2" pos
  if grep -F -- "$MP_A $MP_B" "$f" >/dev/null 2>&1 || grep -F -- "--force" "$f" >/dev/null 2>&1; then
    LEG_MSG="an instruction carries a merge command or --force"; return 1; fi
  if grep -nF -- "$MP_A $MP_B" "$d" >/dev/null 2>&1; then LEG_MSG="the driver text holds a merge command"; return 1; fi
  if grep -nF -- "--force" "$d" >/dev/null 2>&1; then LEG_MSG="the driver text holds --force"; return 1; fi
  pos="$(grep -n -- "$MP_A $MP_B $MP_C" "$d" "$HERE/test-review-heal-next-step.sh" "$SCHEMA_DOC" 2>/dev/null | grep -viE "no |never |not ")"
  [ -z "$pos" ] || { LEG_MSG="a positive invariant-grep line: $pos"; return 1; }
  return 0
}
r_dis() { printf '{"findings":[{"id":"r1-1","verdict":"dismissed","finding":"x","reason":"stale"%s}]}' "$1"; }
GOOD='{"findings":[{"id":"r1-1","verdict":"confirmed","finding":"load_config ignores the exit status of jq","auto_fixable":true}]}'
SHA_A=a1b2c3d4e5f60718293a4b5c6d7e8f9012345678; SHA_B=b2c3d4e5f60718293a4b5c6d7e8f901234567890
b_block() { printf '%s' "$OUT" | jq -r '.review_heal_result' 2>/dev/null; }
# gh_row <glob> <rc> [output] — rewrite the case's stub row whose argv glob is <glob> (rc and output)
gh_row() {
  awk -F'\t' -v OFS='\t' -v p="$1" -v rc="$2" -v o="${3-}" '$3 == p { $1 = rc; $4 = o } { print }' "$C/gh.table" > "$C/gh.t" \
    && mv "$C/gh.t" "$C/gh.table"
}
nr_cfg() { mkdir -p "$C_ROOT/.supervisor" && printf '%s\n' "$1" > "$C_ROOT/.supervisor/config.json"; }
nr_what() { printf '%s' "$OUT" | jq -c '{do, what, decision, message, required_failing}' 2>/dev/null; }
HEAD_GLOB='pr view * --json headRefOid'
# t_insert_fail <times> — one failing head-read row, placed after the row that answers round 1's read
t_insert_fail() {
  awk -F'\t' -v OFS='\t' -v g="$HEAD_GLOB" -v t="$1" '
    { print } $3 == g && $2 == "1" && !d { print 1, t, g, ""; d = 1 }' "$C/gh.table" > "$C/gh.t" && mv "$C/gh.t" "$C/gh.table"
}
t_r1() { drv "$1" --start drain; drv "$1" --result-file "$FIX/fix-round-pushed/report-1.json"; drv "$1" --result-file "$FIX/fix-round-pushed/report-2.json"; }
leg_t_retry() { # <driver> — a head read that fails once right after the push does not end the drain
  setup_case "$FIX/fix-round-pushed"; t_insert_fail 1
  t_r1 "$1"
  [ "$(printf '%s' "$OUT" | jq -r '.what' 2>/dev/null)" = "validate findings" ] && [ ! -s "$C/comments.log" ]
}
T_BLOCK=""; T_DISMISS="$(sed 's/"r2-1"/"r1-1"/' "$FIX/fix-round-pushed/report-3.json")"
# #830: a run that pushed a fix then escalated, restarted over its own done: the block still reports the fix
# (the restarted run's round ordinal starts over, so its candidate id is r1-1)
leg_t_restart() { # <driver> — 0 when the second run's block carries the first run's work
  setup_case "$FIX/fix-round-pushed"; t_insert_fail '*'
  t_r1 "$1"
  [ "$(printf '%s' "$OUT" | jq -r '.message')" = pr_unreadable ] || return 1
  grep -qx '  fix_cycles: 1' < <(b_block) && ! grep -q 'prior_runs' < <(b_block) || return 1
  awk -F'\t' -v g="$HEAD_GLOB" '!($1 == "1" && $3 == g)' "$C/gh.table" > "$C/gh.t" && mv "$C/gh.t" "$C/gh.table"
  drv "$1" --start drain
  [ "$(cat "$C_ROOT/.supervisor/drain-rounds/"*.json | jq -r .rounds)" = 0 ] || return 1
  drv "$1" --result "$T_DISMISS"
  [ "$(printf '%s' "$OUT" | jq -r '.decision')" = READY ] || return 1
  T_BLOCK="$(b_block)"
  grep -qx '  issues_fixed: 1' <<<"$T_BLOCK" && grep -qx '  fix_cycles: 1' <<<"$T_BLOCK" && grep -qx '  rounds: 2' <<<"$T_BLOCK" \
    && grep -qx '  iterations: 2' <<<"$T_BLOCK" && grep -qx '  findings_validated: 1' <<<"$T_BLOCK" && grep -qx '  prior_runs: 1' <<<"$T_BLOCK" \
    && [ "$(cat "$C_ROOT/.supervisor/drain-rounds/"*.json | jq -r .rounds)" = 1 ]
}
leg_c() { # <driver> — 0 when the fix worker and fallback spawns carry model sonnet under --cheap and only then
  local d="$1" r=0 plain cheap side
  setup_case "$FIX/converged-ready"; drv "$d" --start drain; drv "$d" --result "$GOOD"; plain="$OUT"
  setup_case "$FIX/converged-ready"; drv "$d" --start drain --cheap; drv "$d" --result "$GOOD"; cheap="$OUT"
  if [ "$(printf '%s' "$cheap" | jq -r '.what' 2>/dev/null)" = "fix worker" ] && [ "$(printf '%s' "$cheap" | jq -r '.model // empty')" = sonnet ] \
     && [ "$(printf '%s' "$plain" | jq -r 'has("model")')" = false ] && [ "$(printf '%s' "$cheap" | jq -c 'del(.model, .marker)')" = "$(printf '%s' "$plain" | jq -c 'del(.marker)')" ]; then
    ok "C: --cheap ⇒ the fix worker spawn (printed by a no-flag --result call) carries model sonnet, nothing else differs"
  else no "C: --cheap fix worker ⇒ $(printf '%s' "$cheap" | jq -c '{what, model}' 2>/dev/null) vs plain $(printf '%s' "$plain" | jq -c '{what, model}' 2>/dev/null)"; r=1; fi
  side="$(cat "$C_ROOT"/.supervisor/review-heal/*.next-step.json 2>/dev/null | jq -r '.flag_cheap // empty' 2>/dev/null)"
  [ "$side" = 1 ] && ok "C: the sidecar carries flag_cheap 1 for the run" || { no "C: sidecar flag_cheap is '$side'"; r=1; }
  drv "$d"
  [ "$RCV" = 0 ] && [ "$OUT" = "$cheap" ] && ok "C: a no-result call re-prints the --cheap fix spawn byte for byte" || { no "C: re-print ⇒ rc $RCV"; r=1; }
  setup_case "$FIX/fallback-no-review-lens"; drv "$d" --start drain; plain="$OUT"
  setup_case "$FIX/fallback-no-review-lens"; drv "$d" --start drain --cheap; cheap="$OUT"
  if [ "$(printf '%s' "$cheap" | jq -r '.what' 2>/dev/null)" = "fallback review" ] && [ "$(printf '%s' "$cheap" | jq -r '.model // empty')" = sonnet ] \
     && [ "$(printf '%s' "$plain" | jq -r 'has("model")')" = false ] && [ "$(printf '%s' "$cheap" | jq -c 'del(.model)')" = "$plain" ]; then
    ok "C: --cheap ⇒ the fallback review spawn carries model sonnet, nothing else differs"
  else no "C: --cheap fallback ⇒ $(printf '%s' "$cheap" | jq -c '{what, model}' 2>/dev/null)"; r=1; fi
  return "$r"
}
U_CK="$WORK/budget-ck"; U_STATE="$WORK/budget-state"
mkdir -p "$U_CK/$(dirname "$BUDGET_REL")" "$U_STATE"; : > "$U_CK/$BUDGET_REL"
U_NODE='#!/usr/bin/env bash
S="${U_STATE:?}"; shift
printf "budget %s\n" "$*" >> "$S/argv.log"
rc="$(cat "$S/rc" 2>/dev/null || echo 0)"
case "$rc" in 0) echo "{\"v\":1,\"ok\":true}" ;; 2) echo "budget: bad --kind" >&2 ;; 7) echo "TypeError: boom" >&2 ;; esac
exit "$rc"
'
U_ISO='[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}Z'
# A stub checkout holding an empty CLI file at the seams path and a `node` stub in the case's bin answering as the
# CLI: it logs `budget <argv>` to $U_STATE/argv.log and exits with the code in $U_STATE/rc.
# u_on <cli rc> [<checkout>] — the budget ON against the stub for the next drv calls (u_off restores the switch)
u_on() {
  : > "$U_STATE/argv.log"; printf '%s\n' "$1" > "$U_STATE/rc"
  export "$SW_VAR=" "$CK_VAR=${2-$U_CK}" "$WD_VAR=5" U_STATE "$SID_VAR=sess-1"
  unset LOOMWRIGHT_CLAUDE_SETTINGS; U_RUN_ID=""
}
u_off() { export "$SW_VAR=off"; unset "$CK_VAR" "$WD_VAR" "$SID_VAR"; U_RUN_ID=""; }
# u_case <case> — setup_case plus the node stub and the read's changedFiles (5); U_ERR collects every call's stderr
u_case() {
  local row out json
  setup_case "$FIX/$1"; printf '%s' "$U_NODE" > "$C_BIN/node"; chmod +x "$C_BIN/node"
  out="$(awk -F'\t' '$3 == "pr view * --json statusCheckRollup*" { print $4 }' "$C/gh.table")"
  case "$out" in @*) json="$(jq -c '. + {changedFiles: 5}' "$FIX/$1/${out#@}")" ;; *) json="$(printf '%s' "$out" | jq -c '. + {changedFiles: 5}')" ;; esac
  gh_row 'pr view * --json statusCheckRollup*' 0 "$json"
  U_ERR=""; U_OUTS=""
}
# u_drive <case> [<driver>] — every `call:` of the case's drive file; U_OUTS = each call's stdout + rc, U_ERR = stderr
u_drive() {
  local line args d="${2:-$DRIVER}"
  while IFS= read -r line || [ -n "$line" ]; do
    case "$line" in "call: "*) ;; *) continue ;; esac
    args="${line#call: }"
    # shellcheck disable=SC2034  # CASE is read by the eval'd call line
    CASE="$FIX/$1"
    eval "drv \"\$d\" $args"
    U_OUTS="$U_OUTS$(printf '%s' "$OUT" | norm_text "$HERE") = $RCV
"
    U_ERR="$U_ERR$ERR
"
  done < "$FIX/$1/drive"
}
u_argv() { grep -c '^budget record ' "$U_STATE/argv.log" 2>/dev/null || true; }
u_rec_re() { printf '^budget record --kind drain-round --repo acme/widgets --session sess-1 --files 5 --started %s --ended %s --ok %s$' "$U_ISO" "$U_ISO" "$1"; }
# leg_u_rounds <driver> — 0 when a two-round drain made exactly two drain-round records (PIN: one per closed round)
leg_u_rounds() {
  u_on 0; u_case fix-round-pushed; u_drive fix-round-pushed "$1"; u_off
  [ "$(u_argv)" = 2 ] && [ "$(grep -cE "$(u_rec_re true)" "$U_STATE/argv.log")" = 2 ]
}
