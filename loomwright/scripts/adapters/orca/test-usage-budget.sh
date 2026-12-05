#!/usr/bin/env bash
# test-usage-budget.sh — usage-budget.sh (through the vendor-neutral shim adapters/usage-budget.sh)
# against a stub `node` on PATH and a stub budget CLI under a temp checkout, so every leg is offline and
# no real node or CLI ever runs. Every vendor string (the checkout setting's NAME, the CLI and claim-step
# paths, the guard marker, the settings this adapter reads) comes from `usage-budget.sh seams` /
# `pr-claim.sh seams`, so this file names none of them (test-pr-claim.sh B10 scans it).
#
# Covers:
#   S.  seams: six lines; budget_rel is the BUDGET_REL constant; env_checkout, claim_step_rel and
#       guard_marker are pr-claim.sh's own; the shim prints the same.
#   V.  the normalized line per CLI exit (0 fits, 10 does-not-fit, 20 unknown, 2 error, 7 crash ⇒ unknown),
#       the JSON fields, flattened reasons, argv passed verbatim, stdin closed.
#   RC. record: exit 0 ⇒ recorded (never fits), 2 ⇒ error, 7 and 10 ⇒ unknown with exit=; a missing
#       adapter answers its no_adapter unknown line.
#   W.  the watchdog: a hung CLI ⇒ unknown, reason timeout, exit 124, its process tree gone; TERM to the
#       adapter mid-call ⇒ exit 143, the CLI's tree and the temp dir gone; an invalid watchdog value falls
#       back to the default (a 2 s CLI is not killed).
#   R.  resolution: source=env / claim_guard / none; a non-regular-file CLI and no node count as no CLI.
#   K.  the kill switch (`off` only): no CLI call.
#   E.  every call: exit 0, exactly one stdout line, no temp dir left; no command, an unloadable lib, no
#       pr-claim.sh beside it, no temp dir and no jq still answer one line.
#   L.  pr-claim.sh loads orca-lib.sh when run by a bare name, and without it stays fail-SAFE on release
#       (release_failed, exit 0) and fails CLOSED elsewhere (unreadable, exit 12).
#   P.  pr-claim.sh and the adapter resolve the SAME checkout from the same env and the same settings
#       fixture (the shared orca-lib.sh resolver), and only orca-lib.sh defines the shared helpers.
#   C.  the checkouts were never written.
#   G.  the retired budget source: no file under loomwright/ names the retired script, its data dir or its
#       env name (needles built here, so this file does not match itself), with a fixture control.
#
# Exit 0 = all pass, 1 = any failure.
. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/../../hermetic-test-env.sh"
set -uo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SUT="$HERE/usage-budget.sh"
SHIM="$HERE/../usage-budget.sh"
PRC="$HERE/pr-claim.sh"
PLUGIN="$(cd "$HERE/../../.." && pwd)"
REPO_ROOT="$(cd "$PLUGIN/.." && pwd)"
pass=0; fail=0
ok() { echo "  ok: $1"; pass=$((pass+1)); }
no() { echo "  FAIL: $1"; fail=$((fail+1)); }
check() { if [ "$1" = 0 ]; then ok "$2"; else no "$2${3:+ — $3}"; fi; }

T="$(mktemp -d)"; trap 'rm -rf "$T"' EXIT
S="$T/state"; BIN="$T/bin"; mkdir -p "$S" "$BIN" "$T/home" "$T/tmpd"
. "$PLUGIN/scripts/wait-lib.sh"

echo "== S: seams =="
SEAMS="$(bash "$SUT" seams)"; RC=$?
seam() { printf '%s\n' "$SEAMS" | sed -n "s/^$1=//p"; }
PSEAMS="$(bash "$PRC" seams)"
pseam() { printf '%s\n' "$PSEAMS" | sed -n "s/^$1=//p"; }
bad=""
for k in env_checkout budget_rel claim_step_rel guard_marker env_watchdog env_switch; do
  [ "$(printf '%s\n' "$SEAMS" | grep -c "^$k=.")" = 1 ] || bad="$bad missing:$k"
done
for k in env_checkout claim_step_rel guard_marker; do
  [ "$(seam "$k")" = "$(pseam "$k")" ] || bad="$bad differs_from_pr_claim:$k"
done
[ "$(seam budget_rel)" = "$(sed -n "s/^BUDGET_REL='\(.*\)'$/\1/p" "$SUT")" ] || bad="$bad budget_rel_not_the_constant"
check $([ "$RC" = 0 ] && [ "$(printf '%s\n' "$SEAMS" | grep -c .)" = 6 ] && [ -z "$bad" ]; echo $?) \
  "seams: exit 0, six lines; budget_rel is BUDGET_REL; env_checkout / claim_step_rel / guard_marker are pr-claim.sh's" "rc=$RC$bad"
check $([ "$(bash "$SHIM" seams)" = "$SEAMS" ]; echo $?) "the shim execs the adapter (same seams)"
ENV_CK="$(seam env_checkout)"; BREL="$(seam budget_rel)"; CSREL="$(seam claim_step_rel)"
GMARK="$(seam guard_marker)"; ENV_WD="$(seam env_watchdog)"; ENV_SW="$(seam env_switch)"
ENV_CLI="$(pseam env_cli)"; ENV_DEV="$(pseam env_dev_bot)"; ENV_MERGE="$(pseam env_merge_bot)"

# ---------------------------------------------------------------- stubs
# node: logs its argv to node.log, then runs the checkout script with bash (the stub CLI is a bash file).
cat > "$BIN/node" <<'EOF'
#!/usr/bin/env bash
printf '%s\n' "$*" >> "${STUB_DIR:?}/node.log"
exec bash "$@"
EOF
# gh, for the claim park in leg P only: the head read answers a fixed sha, every API call an empty list.
cat > "$BIN/gh" <<'EOF'
#!/usr/bin/env bash
if [ "${1:-}" = pr ]; then printf '{"headRefOid":"0123456789abcdef0123456789abcdef01234567"}\n'; exit 0; fi
echo '[]'
EOF
cat > "$BIN/park-cli" <<'EOF'
#!/usr/bin/env bash
cat >/dev/null
exit 0
EOF
chmod +x "$BIN/node" "$BIN/gh" "$BIN/park-cli"

CKROOT="$T/checkouts"; CK="$CKROOT/ck"; CK2="$CKROOT/ck-two"; CKD="$CKROOT/ck-dir"
mkdir -p "$CK/${BREL%/*}" "$CK/${CSREL%/*}" "$CK2/${BREL%/*}" "$CKD/$BREL"
# The stub budget CLI: STUB_BUDGET_OUT on stdout, STUB_BUDGET_ERR on stderr, exit STUB_BUDGET_RC (default
# 0), STUB_BUDGET_SLEEP seconds first (its pid and its sleep child's pid in budget.pids). Its stdin is
# recorded, so a leg can show the adapter closed it.
cat > "$CK/$BREL" <<'EOF'
S="${STUB_DIR:?}"
cat > "$S/budget.stdin"
if [ -n "${STUB_BUDGET_SLEEP:-}" ]; then sleep "$STUB_BUDGET_SLEEP" & echo "$$ $!" > "$S/budget.pids"; wait; fi
[ -z "${STUB_BUDGET_ERR:-}" ] || printf '%s\n' "$STUB_BUDGET_ERR" >&2
[ -z "${STUB_BUDGET_OUT:-}" ] || printf '%s\n' "$STUB_BUDGET_OUT"
exit "${STUB_BUDGET_RC:-0}"
EOF
# The park's checkout script: accepts and succeeds (one ok:true object), so the park reaches its end.
printf '%s\n' 'printf '"'"'{"ok":true}\n'"'"'' > "$CK/$CSREL"
cp "$CK/$BREL" "$CK2/$BREL"

SET="$T/settings"; mkdir -p "$SET"
guard_cmd() { printf "'/usr/local/bin/node' '%s/hooks/claim-guard/lib/hooks/claim-guard/src/main.js' # %s" "$1" "$GMARK"; }
settings() { # <file> <command>…
  local f="$1"; shift
  jq -n '{hooks: {PreToolUse: [$ARGS.positional[] | {matcher: "Bash", hooks: [{type: "command", command: .}]}]}}' --args "$@" > "$f"
}
settings "$SET/none.json" "echo hi" "node /x/hooks/claim-guard/main.js # another-tag"
settings "$SET/guard.json" "echo hi" "$(guard_cmd "$CK")"
settings "$SET/two-diff.json" "$(guard_cmd "$CK")" "$(guard_cmd "$CK2")"

# C: old mtimes plus a later reference file; any write, create or delete in a checkout shows (no stat).
find "$CKROOT" -exec touch -t 202001010000 {} +
touch -t 202001020000 "$T/ck.ref"
ck_snapshot() { find "$CKROOT" | env LC_ALL=C sort; find "$CKROOT" -type f -exec cksum {} + | env LC_ALL=C sort; }
ck_snapshot > "$T/ck.before"

# Every setting this suite drives is scrubbed per call (names from seams), so an inherited value cannot
# turn a leg green.
SCRUB=(-u "$ENV_CK" -u "$ENV_WD" -u "$ENV_SW" -u "$ENV_CLI" -u "$ENV_DEV" -u "$ENV_MERGE"
       -u LOOMWRIGHT_CLAUDE_SETTINGS -u LOOMWRIGHT_CLAIM_WATCHDOG_S -u LOOMWRIGHT_CLAIM_OWNERS
       -u LOOMWRIGHT_CLAIM_HOLDER -u LOOMWRIGHT_CLAIM_NOW -u LOOMWRIGHT_GH_BIN -u LOOMWRIGHT_ORCA_PARK_HANDOFF
       -u STUB_BUDGET_OUT -u STUB_BUDGET_ERR -u STUB_BUDGET_RC -u STUB_BUDGET_SLEEP)

# ub [VAR=val …] -- <args…>: the shim with the stubs, the env checkout and a settings file with no guard
# entry; a leg's own assignments come later and win. Sets OUT ERR RC; E-checks every call.
E_BAD=""; E_N=0
ub() {
  local a=()
  while [ "$#" -gt 0 ] && [ "$1" != "--" ]; do a+=("$1"); shift; done
  shift
  : > "$S/node.log"; rm -f "$S/budget.stdin"
  env "${SCRUB[@]}" PATH="$BIN:$PATH" STUB_DIR="$S" HOME="$T/home" TMPDIR="$T/tmpd" \
    LOOMWRIGHT_CLAUDE_SETTINGS="$SET/none.json" "$ENV_CK=$CK" ${a[@]+"${a[@]}"} \
    "$BASH" "$SHIM" "$@" >"$T/o" 2>"$T/e"
  RC=$?; OUT="$(cat "$T/o")"; ERR="$(cat "$T/e")"
  E_N=$((E_N + 1))
  [ "$RC" = 0 ] || E_BAD="$E_BAD rc=$RC:$*"
  [ "$(wc -l < "$T/o" | tr -d ' ')" = 1 ] && [ -n "$OUT" ] || E_BAD="$E_BAD lines:$*"
  [ -z "$(ls -A "$T/tmpd")" ] || { E_BAD="$E_BAD tmp_left:$*"; rm -rf "$T/tmpd"/*; }
}
# want <verdict> <fit> <binding> <resume> <source> <est> <conf> <samples> <remaining> <exit> <reason>
want() {
  printf 'verdict=%s fit_count=%s binding=%s resume_at=%s source=%s estimate_pct=%s confidence=%s samples=%s remaining_pct=%s exit=%s reason=%s' "$@"
}
nolog() { [ ! -s "$S/node.log" ]; }

echo "== V: one normalized line per CLI exit =="
FIT='{"v":1,"verdict":"fits","estimatePct":0.8,"count":1,"fitCount":1,"remainingTodayPct":3.1,"remainingWeekPct":15,"binding":null,"resumeAt":null,"readingAgeMin":6,"stale":false,"confidence":null,"reason":"1 × 0.8% fits in 3.1% left today"}'
ub STUB_BUDGET_OUT="$FIT" -- fit --estimate 0.8
check $([ "$OUT" = "$(want fits 1 null null env 0.8 null null 3.1 0 '1 × 0.8% fits in 3.1% left today')" ] \
  && [ "$(cat "$S/node.log")" = "$CK/$BREL fit --estimate 0.8" ] && [ -f "$S/budget.stdin" ] && [ ! -s "$S/budget.stdin" ]; echo $?) \
  "exit 0 ⇒ verdict=fits with the JSON fields; node runs <checkout>/<budget_rel> with the argv verbatim, stdin empty" "out=$OUT log=$(cat "$S/node.log")"
NOFIT='{"v":1,"verdict":"does-not-fit","estimatePct":1,"count":5,"fitCount":3,
 "remainingTodayPct":3,"remainingWeekPct":15,"binding":"daily",
 "resumeAt":"2026-11-30T17:00:00.000Z","readingAgeMin":6,"stale":false,"confidence":null,
 "reason":"3 of 5 × 1% fit in 3% left today"}'
ub STUB_BUDGET_OUT="$NOFIT" STUB_BUDGET_RC=10 -- fit --estimate 1 --count 5
check $([ "$OUT" = "$(want does-not-fit 3 daily 2026-11-30T17:00:00.000Z env 1 null null 3 10 '3 of 5 × 1% fit in 3% left today')" ]; echo $?) \
  "exit 10 ⇒ verdict=does-not-fit, fit_count / binding / resume_at from a multi-line JSON answer" "out=$OUT"
EST='{"v":1,"kind":"automate-item","size":"M","repo":null,"basis":"last 30 days, all repos","estimatePct":0.6,"p50Pct":0.6,"p90Pct":1.4,"samples":12,"confidence":"medium"}'
ub STUB_BUDGET_OUT="$EST" -- estimate --kind automate-item --size M --repo o/r
check $([ "$OUT" = "$(want fits null null null env 0.6 medium 12 null 0 'exit 0')" ] \
  && [ "$(cat "$S/node.log")" = "$CK/$BREL estimate --kind automate-item --size M --repo o/r" ]; echo $?) \
  "estimate exit 0 ⇒ estimate_pct / confidence / samples; absent fields null; no JSON reason ⇒ reason=exit 0" "out=$OUT"
ub STUB_BUDGET_OUT='{"v":1,"verdict":"unknown","estimatePct":0,"count":1,"fitCount":null,"stale":true,"reason":"last good reading is 45 min old"}' STUB_BUDGET_RC=20 -- fit --estimate 0
check $([ "$OUT" = "$(want unknown null null null env 0 null null null 20 'last good reading is 45 min old')" ]; echo $?) "exit 20 ⇒ verdict=unknown, the CLI's reason" "out=$OUT"
ub STUB_BUDGET_ERR="usage: budget fit --estimate <pct|auto>
second line" STUB_BUDGET_RC=2 -- fit --estimate x
check $([ "$OUT" = "$(want error null null null env null null null null 2 'usage: budget fit --estimate <pct|auto>')" ]; echo $?) \
  "exit 2 ⇒ verdict=error, reason = the first stderr line" "out=$OUT"
ub STUB_BUDGET_RC=2 -- fit
check $([ "$OUT" = "$(want error null null null env null null null null 2 'exit 2')" ]; echo $?) "exit 2 with no stderr ⇒ reason=exit 2" "out=$OUT"
ub STUB_BUDGET_ERR="TypeError: boom" STUB_BUDGET_RC=7 -- fit --estimate 0
check $([ "$OUT" = "$(want unknown null null null env null null null null 7 'crash: exit 7: TypeError: boom')" ]; echo $?) \
  "exit 7 (a crash) ⇒ verdict=unknown, reason crash: exit 7: <first stderr line>" "out=$OUT"
ub STUB_BUDGET_OUT="not json" -- fit --estimate 0
check $([ "$OUT" = "$(want fits null null null env null null null null 0 'exit 0')" ]; echo $?) \
  "exit 0 with an unparseable answer ⇒ still fits (the exit code decides), every field null" "out=$OUT"
ub STUB_BUDGET_OUT='{"v":1,"fitCount":0,"binding":"weekly floor","resumeAt":"","reason":"  week\n at  its floor reason=x  "}
{"v":1}' STUB_BUDGET_RC=10 -- fit --estimate 1
check $([ "$OUT" = "$(want does-not-fit null null null env null null null null 10 'exit 10')" ]; echo $?) \
  "two JSON objects on stdout ⇒ no field is read from either" "out=$OUT"
ub STUB_BUDGET_OUT='{"v":1,"fitCount":0,"binding":"weekly floor","resumeAt":"","estimatePct":{"x":1},"reason":"  week\n at  its floor reason=x  "}' STUB_BUDGET_RC=10 -- fit --estimate 1
check $([ "$OUT" = "$(want does-not-fit 0 weekly_floor null env null null null null 10 'week at its floor reason=x')" ]; echo $?) \
  "values are one token (whitespace ⇒ _, empty or non-scalar ⇒ null); the reason is flattened to one line and stays last" "out=$OUT"

echo "== RC: record — exit 0 ⇒ recorded, exit 2 ⇒ error, anything else ⇒ unknown =="
ub STUB_BUDGET_OUT='{"v":1,"ok":true}' -- record --kind drain-round --repo o/r --session s1 --files 4 --ok true
check $([ "$OUT" = "$(want recorded null null null env null null null null 0 'exit 0')" ] \
  && [ "$(cat "$S/node.log")" = "$CK/$BREL record --kind drain-round --repo o/r --session s1 --files 4 --ok true" ]; echo $?) \
  "record exit 0 ⇒ verdict=recorded (never fits), the argv verbatim" "out=$OUT log=$(cat "$S/node.log")"
ub STUB_BUDGET_ERR="budget record: --kind must be one of the closed list" STUB_BUDGET_RC=2 -- record --kind x --ok true
check $([ "$OUT" = "$(want error null null null env null null null null 2 'budget record: --kind must be one of the closed list')" ]; echo $?) \
  "record exit 2 ⇒ verdict=error, reason = the first stderr line" "out=$OUT"
ub STUB_BUDGET_ERR="EACCES: history" STUB_BUDGET_RC=7 -- record --kind launch-pad --ok false
check $([ "$OUT" = "$(want unknown null null null env null null null null 7 'crash: exit 7: EACCES: history')" ]; echo $?) \
  "record exit 7 ⇒ verdict=unknown with exit=7" "out=$OUT"
ub STUB_BUDGET_RC=10 -- record --kind launch-pad --ok true
check $([ "$OUT" = "$(want unknown null null null env null null null null 10 'exit 10')" ]; echo $?) \
  "record exit 10 ⇒ verdict=unknown (exit=10), never does-not-fit" "out=$OUT"
ub LOOMWRIGHT_BUDGET_ADAPTER=nope -- record --kind drain-round --ok true
check $([[ "$OUT" == "verdict=unknown "*" exit=null reason=no_adapter: nope" ]] && nolog; echo $?) \
  "a record to a missing adapter ⇒ the no_adapter unknown line, no CLI call" "out=$OUT"

echo "== W: the watchdog =="
t0="$(date +%s)"
ub "$ENV_WD=1" STUB_BUDGET_SLEEP=30 STUB_BUDGET_OUT="$FIT" -- fit --estimate 0.8
t1="$(date +%s)"
check $([ "$OUT" = "$(want unknown null null null env null null null null 124 timeout)" ] && [ $((t1 - t0)) -lt 15 ]; echo $?) \
  "a CLI hung past the watchdog ⇒ verdict=unknown exit=124, the timeout reason, well under the stub's 30 s" "out=$OUT took=$((t1 - t0))s"
gone=1; pids="$(cat "$S/budget.pids" 2>/dev/null)"
[ -n "$pids" ] || gone=0
for p in $pids; do wait_for_pid_gone "$p" 5 || gone=0; done
check $([ "$gone" = 1 ]; echo $?) "the hung CLI and its sleep child are gone" "pids=$pids"
rm -f "$S/budget.pids"
env "${SCRUB[@]}" PATH="$BIN:$PATH" STUB_DIR="$S" HOME="$T/home" TMPDIR="$T/tmpd" LOOMWRIGHT_CLAUDE_SETTINGS="$SET/none.json" \
  "$ENV_CK=$CK" STUB_BUDGET_SLEEP=30 "$BASH" "$SUT" fit --estimate 0 >"$T/o" 2>"$T/e" &
apid=$!
wait_for_cmd 10 test -s "$S/budget.pids" >/dev/null 2>&1
kill -TERM "$apid" 2>/dev/null; wait "$apid"; RC=$?
gone=1; pids="$(cat "$S/budget.pids" 2>/dev/null)"
[ -n "$pids" ] || gone=0
for p in $pids; do wait_for_pid_gone "$p" 5 || gone=0; done
check $([ "$RC" = 143 ] && [ ! -s "$T/o" ] && [ "$gone" = 1 ] && [ -z "$(ls -A "$T/tmpd")" ]; echo $?) \
  "TERM to the adapter mid-call ⇒ exit 143, no line, the CLI's tree gone and no temp dir left" "rc=$RC out=$(cat "$T/o") pids=$pids gone=$gone tmp=$(ls -A "$T/tmpd")"
rm -rf "$T/tmpd"/*
ub "$ENV_WD=0" STUB_BUDGET_SLEEP=2 STUB_BUDGET_OUT="$FIT" -- fit --estimate 0.8
check $([ "$OUT" = "$(want fits 1 null null env 0.8 null null 3.1 0 '1 × 0.8% fits in 3.1% left today')" ]; echo $?) \
  "an invalid watchdog value (0) falls back to the default: a 2 s CLI is not killed" "out=$OUT"

echo "== R: resolution =="
ub "$ENV_CK=" LOOMWRIGHT_CLAUDE_SETTINGS="$SET/guard.json" STUB_BUDGET_OUT="$FIT" -- fit --estimate 0.8
check $([ "$OUT" = "$(want fits 1 null null claim_guard 0.8 null null 3.1 0 '1 × 0.8% fits in 3.1% left today')" ] \
  && [ "$(cat "$S/node.log")" = "$CK/$BREL fit --estimate 0.8" ]; echo $?) \
  "setting empty + a guard hook entry ⇒ that checkout, source=claim_guard" "out=$OUT log=$(cat "$S/node.log")"
ub LOOMWRIGHT_CLAUDE_SETTINGS="$SET/guard.json" "$ENV_CK=$CK2" STUB_BUDGET_OUT="$FIT" -- fit --estimate 0.8
check $([ "$(cat "$S/node.log")" = "$CK2/$BREL fit --estimate 0.8" ] && [[ "$OUT" == *" source=env "* ]]; echo $?) \
  "the setting wins over a guard entry naming another checkout (source=env)" "out=$OUT log=$(cat "$S/node.log")"
for fx in none two-diff missing; do
  ub "$ENV_CK=" LOOMWRIGHT_CLAUDE_SETTINGS="$SET/$fx.json" STUB_BUDGET_OUT="$FIT" -- fit --estimate 0
  check $([ "$OUT" = "$(want off null null null none null null null null null 'no budget source: no checkout')" ] && nolog; echo $?) \
    "setting unset + settings '$fx' ⇒ source=none, verdict=off (no budget source), no node call" "out=$OUT"
  ub "$ENV_CK=" LOOMWRIGHT_CLAUDE_SETTINGS="$SET/$fx.json" -- configured
  check $([ "$OUT" = "configured=no source=none reason=no checkout" ] && nolog; echo $?) \
    "setting unset + settings '$fx' ⇒ configured=no, no node call" "out=$OUT"
done
ub -- configured
check $([ "$OUT" = "configured=yes source=env reason=checkout resolved" ] && nolog; echo $?) "the setting names a checkout ⇒ configured=yes, no node call" "out=$OUT"
ub "$ENV_CK=" LOOMWRIGHT_CLAUDE_SETTINGS="$SET/guard.json" -- configured
check $([ "$OUT" = "configured=yes source=claim_guard reason=checkout resolved" ] && nolog; echo $?) "a guard hook entry ⇒ configured=yes (source=claim_guard)" "out=$OUT"
ub "$ENV_CK=$T/no-such-checkout" -- configured
check $([ "$OUT" = "configured=yes source=env reason=checkout resolved" ] && nolog; echo $?) \
  "a resolved checkout with no CLI is still configured=yes (a broken install reads unknown, never silently off)" "out=$OUT"
ub "$ENV_CK=$CKD" -- fit --estimate 0
check $([ "$OUT" = "$(want unknown null null null env null null null null null 'no_cli: the budget CLI is not a regular file')" ] && nolog; echo $?) \
  "the CLI path is a directory ⇒ no CLI (unknown, source=env), no node call" "out=$OUT"
ub "$ENV_CK=$T/no-such-checkout" -- fit --estimate 0
check $([ "$OUT" = "$(want unknown null null null env null null null null null 'no_cli: the budget CLI is not a regular file')" ] && nolog; echo $?) \
  "a checkout without the CLI ⇒ no CLI" "out=$OUT"
NONODE="$T/nonode"; mkdir -p "$NONODE"
for tool in bash jq tr sed mktemp rm grep env date ps awk sleep cat mv cut dirname; do
  p="$(command -v "$tool")" && ln -s "$p" "$NONODE/$tool"
done
: > "$S/node.log"
env "${SCRUB[@]}" PATH="$NONODE" STUB_DIR="$S" HOME="$T/home" TMPDIR="$T/tmpd" LOOMWRIGHT_CLAUDE_SETTINGS="$SET/none.json" \
  "$ENV_CK=$CK" "$BASH" "$SHIM" fit --estimate 0 >"$T/o" 2>"$T/e"; RC=$?; OUT="$(cat "$T/o")"
check $([ "$RC" = 0 ] && [ "$OUT" = "$(want unknown null null null env null null null null null 'no_cli: no node')" ] && nolog; echo $?) \
  "no node on PATH ⇒ no CLI (unknown, source=env), exit 0" "rc=$RC out=$OUT"

echo "== A: adapter selection (the shim) =="
ub LOOMWRIGHT_BUDGET_ADAPTER=orca STUB_BUDGET_OUT="$FIT" -- fit --estimate 0.8
check $([[ "$OUT" == "verdict=fits "*" source=env "* ]] && [ -s "$S/node.log" ]; echo $?) "LOOMWRIGHT_BUDGET_ADAPTER=orca ⇒ the same adapter as the default" "out=$OUT"
for bad in nope 'x/../orca' 'Orca'; do
  ub LOOMWRIGHT_BUDGET_ADAPTER="$bad" STUB_BUDGET_OUT="$FIT" -- fit --estimate 0.8
  check $([[ "$OUT" == "verdict=unknown "*" source=none "*" exit=null reason=no_adapter: "* ]] && nolog; echo $?) \
    "an adapter name '$bad' that is not [a-z0-9-] or has no usage-budget.sh ⇒ unknown (no_adapter), no CLI call" "out=$OUT"
done
ub LOOMWRIGHT_BUDGET_ADAPTER=nope -- configured
check $([ "$OUT" = "configured=yes source=none reason=no_adapter: nope" ]; echo $?) "an unknown adapter is configured=yes, so the caller asks and logs it (never silently off)" "out=$OUT"
check $([ "$(env "${SCRUB[@]}" LOOMWRIGHT_BUDGET_ADAPTER=nope "$BASH" "$SHIM" seams)" = "env_switch=LOOMWRIGHT_BUDGET" ]; echo $?) \
  "an unknown adapter's seams still name the kill switch"

echo "== K: the kill switch =="
ub "$ENV_SW=off" STUB_BUDGET_OUT="$FIT" -- fit --estimate 0.8
check $([ "$OUT" = "$(want unknown null null null none null null null null null "off ($ENV_SW=off)")" ] && nolog; echo $?) \
  "the switch set to off ⇒ no CLI call, verdict=unknown" "out=$OUT"
ub "$ENV_SW=on" STUB_BUDGET_OUT="$FIT" -- fit --estimate 0.8
check $([[ "$OUT" == "verdict=fits "* ]] && [ -s "$S/node.log" ]; echo $?) "any other switch value asks the CLI" "out=$OUT"

echo "== E: one line, exit 0, on every path =="
ub --
check $([[ "$OUT" == "verdict=error "*" exit=null reason=usage: "* ]] && nolog; echo $?) "no command ⇒ verdict=error usage line, no CLI call" "out=$OUT"
LONE="$T/lone"; mkdir -p "$LONE"; cp "$SUT" "$LONE/usage-budget.sh"
env "${SCRUB[@]}" PATH="$BIN:$PATH" STUB_DIR="$S" HOME="$T/home" "$ENV_CK=$CK" "$BASH" "$LONE/usage-budget.sh" fit --estimate 0 >"$T/o" 2>"$T/e"
RC=$?; OUT="$(cat "$T/o")"
check $([ "$RC" = 0 ] && [ "$OUT" = "$(want unknown null null null none null null null null null 'no_cli: orca-lib.sh did not load')" ]; echo $?) \
  "the adapter without its orca-lib.sh ⇒ one unknown line, exit 0" "rc=$RC out=$OUT"
LONE2="$T/lone2"; mkdir -p "$LONE2"; cp "$SUT" "$HERE/orca-lib.sh" "$LONE2/"
: > "$S/node.log"
env "${SCRUB[@]}" PATH="$BIN:$PATH" STUB_DIR="$S" HOME="$T/home" "$ENV_CK=$CK" "$BASH" "$LONE2/usage-budget.sh" fit --estimate 0 >"$T/o" 2>"$T/e"
RC=$?; OUT="$(cat "$T/o")"
check $([ "$RC" = 0 ] && [ "$OUT" = "$(want unknown null null null none null null null null null 'no_cli: pr-claim.sh seams unreadable')" ] && nolog; echo $?) \
  "the adapter without pr-claim.sh beside it (no setting name to read) ⇒ one unknown line, no CLI call" "rc=$RC out=$OUT"
ub TMPDIR="$T/no-such-dir" STUB_BUDGET_OUT="$FIT" -- fit --estimate 0.8
check $([ "$OUT" = "$(want unknown null null null env null null null null null 'no temp dir')" ] && nolog; echo $?) \
  "no temp dir ⇒ one unknown line, no CLI call" "out=$OUT"
NOJQ="$T/nojq"; mkdir -p "$NOJQ"
for tool in bash tr sed mktemp rm grep env date ps awk sleep cat mv cut dirname; do
  p="$(command -v "$tool")" && ln -s "$p" "$NOJQ/$tool"
done
ln -s "$BIN/node" "$NOJQ/node"
: > "$S/node.log"
env "${SCRUB[@]}" PATH="$NOJQ" STUB_DIR="$S" HOME="$T/home" TMPDIR="$T/tmpd" LOOMWRIGHT_CLAUDE_SETTINGS="$SET/none.json" \
  "$ENV_CK=$CK" STUB_BUDGET_OUT="$FIT" STUB_BUDGET_RC=10 "$BASH" "$SHIM" fit --estimate 0.8 >"$T/o" 2>"$T/e"; RC=$?; OUT="$(cat "$T/o")"
check $([ "$RC" = 0 ] && [ "$OUT" = "$(want does-not-fit null null null env null null null null 10 'exit 10')" ] && [ -s "$S/node.log" ] \
  && [ -z "$(ls -A "$T/tmpd")" ]; echo $?) \
  "no jq on PATH ⇒ the exit code still decides (does-not-fit), every JSON field null, exit 0" "rc=$RC out=$OUT"
check $([ -z "$E_BAD" ] && [ "$E_N" -gt 15 ]; echo $?) "all $E_N shim calls: exit 0, exactly one non-empty stdout line, no temp dir left" "$E_BAD"

echo "== L: pr-claim.sh finds its orca-lib.sh =="
check $([ "$(cd "$HERE" && "$BASH" pr-claim.sh seams)" = "$PSEAMS" ]; echo $?) "run by a bare name from its own directory, pr-claim.sh still loads the lib"
LONE3="$T/lone3"; mkdir -p "$LONE3"; cp "$PRC" "$LONE3/"
env "${SCRUB[@]}" PATH="$BIN:$PATH" HOME="$T/home" "$BASH" "$LONE3/pr-claim.sh" release https://github.com/o/r/pull/1 >"$T/o" 2>"$T/e"
RC=$?; OUT="$(cat "$T/o")"
check $([ "$RC" = 0 ] && [ "$OUT" = "release_failed reason=cannot load $LONE3/orca-lib.sh" ]; echo $?) \
  "pr-claim.sh without its lib: release stays fail-SAFE (release_failed, exit 0)" "rc=$RC out=$OUT"
env "${SCRUB[@]}" PATH="$BIN:$PATH" HOME="$T/home" "$BASH" "$LONE3/pr-claim.sh" take https://github.com/o/r/pull/1 >"$T/o" 2>"$T/e"
RC=$?; OUT="$(cat "$T/o")"
check $([ "$RC" = 12 ] && [ "$OUT" = "unreadable reason=cannot load $LONE3/orca-lib.sh" ]; echo $?) \
  "pr-claim.sh without its lib: take fails CLOSED (unreadable, exit 12)" "rc=$RC out=$OUT"

echo "== P: pr-claim.sh and the adapter resolve the same checkout =="
URL="https://github.com/vikashruhilgit/sandbox/pull/7"
# park <VAR=val …>: pr-claim.sh's park with every external call stubbed; the checkout it used is read from
# the first node call (<checkout>/<claim_step_rel> receiver …), its source from the result line.
park() {
  : > "$S/node.log"
  env "${SCRUB[@]}" PATH="$BIN:$PATH" STUB_DIR="$S" HOME="$T/home" TMPDIR="$T/tmpd" LOOMWRIGHT_CLAIM_NOW=1795867200 \
    "$ENV_CLI=$BIN/park-cli" "$@" "$BASH" "$PRC" release "$URL" --parked --holder loomwright@test-host/run-1 >"$T/o" 2>"$T/e"
  OUT="$(cat "$T/o")"
}
ck_of() { awk -v r="/$1 " 'NR == 1 { i = index($0, r); if (i) print substr($0, 1, i - 1) }' "$S/node.log"; }
same_leg() { # <desc> <VAR=val …>
  local desc="$1" pc_ck pc_src ub_ck ub_src; shift
  park "$@"
  pc_ck="$(ck_of "$CSREL")"; pc_src="$(printf '%s' "$OUT" | sed -n 's/.* checkout=\([a-z_]*\).*/\1/p')"
  ub STUB_BUDGET_OUT="$FIT" "$@" -- fit --estimate 0.8
  ub_ck="$(ck_of "$BREL")"; ub_src="$(printf '%s' "$OUT" | sed -n 's/.* source=\([a-z_]*\) .*/\1/p')"
  check $([ -n "$pc_ck" ] && [ "$pc_ck" = "$ub_ck" ] && [ -n "$pc_src" ] && [ "$pc_src" = "$ub_src" ]; echo $?) \
    "$desc ⇒ pr-claim.sh: $pc_src $pc_ck — adapter: $ub_src $ub_ck" "pr-claim=$pc_src:$pc_ck adapter=$ub_src:$ub_ck out=$OUT"
}
same_leg "the setting names the checkout" LOOMWRIGHT_CLAUDE_SETTINGS="$SET/none.json" "$ENV_CK=$CK"
same_leg "setting empty, the settings fixture's guard entry" LOOMWRIGHT_CLAUDE_SETTINGS="$SET/guard.json" "$ENV_CK="
bad=""
for fn in resolve_checkout run_watched kill_tree descendants one_line first_line; do
  defs="$(grep -rlE "^$fn\(\)" "$PLUGIN/scripts/adapters" 2>/dev/null | env LC_ALL=C sort | tr '\n' ' ')"
  [ "$defs" = "$HERE/orca-lib.sh " ] || bad="$bad $fn:[$defs]"
done
for fn in resolve_checkout run_watched; do
  defs="$(grep -rlE "^$fn\(\)" "$PLUGIN/scripts" 2>/dev/null | tr '\n' ' ')"
  [ "$defs" = "$HERE/orca-lib.sh " ] || bad="$bad scripts:$fn:[$defs]"
done
# the source line names the lib, or a variable holding its path (pr-claim.sh locates it without dirname)
for f in "$PRC" "$SUT"; do
  grep -qE '^\. .*orca-lib\.sh' "$f" || { grep -qE '^\. "\$ORCA_LIB"' "$f" && grep -qE '^[^#]*ORCA_LIB=.*orca-lib\.sh' "$f"; } \
    || bad="$bad no_source:${f##*/}"
done
check $([ -z "$bad" ]; echo $?) "one copy: only orca-lib.sh defines the shared helpers under adapters/ (and the checkout resolver and watchdog in scripts/); pr-claim.sh and the adapter both source it" "$bad"

echo "== C: the checkouts were never written =="
check $([ -z "$(find "$CKROOT" -newer "$T/ck.ref")" ] && [ "$(ck_snapshot)" = "$(cat "$T/ck.before")" ]; echo $?) \
  "file listing, contents and mtimes identical before and after every leg"

echo "== G: the retired budget source is named nowhere under loomwright/ =="
# The needles are built, so this file never contains them.
N1="usage-ok"; N1="$N1.sh"
N2="USAGE_BUDGET"; N2="${N2}_DIR"
N3=".local/share"; N3="$N3/usage-budget"
# retired_scan <repo root>: prints `scanned=<n>` then every file under loomwright/ (what CI sees: tracked
# plus untracked-unignored) naming a needle. Outside a git work tree it greps the directory itself.
retired_scan() {
  local root="$1" n
  if git -C "$root" rev-parse --is-inside-work-tree >/dev/null 2>&1; then
    n="$(git -C "$root" ls-files -z -co --exclude-standard -- loomwright | tr -cd '\0' | wc -c | tr -d ' ')"
    echo "scanned=$n"
    (cd "$root" && git ls-files -z -co --exclude-standard -- loomwright | xargs -0 grep -lF -e "$N1" -e "$N2" -e "$N3" -- 2>/dev/null) || true
  else
    n="$(find "$root/loomwright" -type f | wc -l | tr -d ' ')"
    echo "scanned=$n"
    grep -rlF -e "$N1" -e "$N2" -e "$N3" "$root/loomwright" 2>/dev/null || true
  fi
}
RS="$(retired_scan "$REPO_ROOT")"
n="$(printf '%s\n' "$RS" | sed -n 's/^scanned=//p')"; hits="$(printf '%s\n' "$RS" | grep -v '^scanned=')"
check $([ "${n:-0}" -gt 100 ] && [ -z "$hits" ]; echo $?) "no file under loomwright/ names the retired script, its data dir or its env name ($n files scanned)" "$hits"
FX="$T/rfx"; mkdir -p "$FX/loomwright/scripts"
git init -q "$FX" 2>/dev/null
for i in 1 2 3; do echo "clean $i" > "$FX/loomwright/scripts/c$i.sh"; done
git -C "$FX" add -A >/dev/null 2>&1
clean="$(retired_scan "$FX" | grep -v '^scanned=')"
printf 'run %s\n' "$N1" > "$FX/loomwright/scripts/c2.sh"
printf 'dir=$%s\n' "$N2" > "$FX/loomwright/scripts/new.sh"
printf 'd=~/%s\n' "$N3" > "$FX/loomwright/scripts/c3.sh"
planted="$(retired_scan "$FX" | grep -v '^scanned=' | env LC_ALL=C sort | tr '\n' ' ')"
check $([ -z "$clean" ] && [ "$planted" = "loomwright/scripts/c2.sh loomwright/scripts/c3.sh loomwright/scripts/new.sh " ]; echo $?) \
  "control: the scan is clean on a clean fixture and reports each planted needle (tracked and untracked files)" "clean=$clean planted=$planted"

echo
echo "test-usage-budget: $pass passed, $fail failed"
[ "$fail" -eq 0 ]
