#!/usr/bin/env bash
# test-usage-budget.sh — the core reader usage-budget.sh against a stub budget command (a bash script under
# this suite's temp dir, named by LOOMWRIGHT_BUDGET_CMD), so every leg is offline and no real budget command
# ever runs. The setting names come from `usage-budget.sh seams`.
#
# Covers:
#   S.  seams: exactly env_cmd / env_watchdog / env_switch; the one-line shim adapters/usage-budget.sh execs
#       the reader (same seams, same answer) and holds no logic of its own; automate-budget.sh's SHIM= names
#       the reader.
#   V.  the normalized line per command exit (0 fits, 10 does-not-fit, 20 unknown, 2 error, 1 and 7 crash ⇒
#       unknown); a fit answer read back field for field with source=cmd; argv passed verbatim (spaces and a
#       glob kept), the command run directly (a path with a space, a bare name is the file in the current
#       directory, never a PATH lookup), stdin empty; non-JSON or two JSON values on exit 0 / 10 ⇒ unknown
#       `unparseable output`; exit 2 ⇒ error whatever its stdout.
#   RC. record: exit 0 ⇒ recorded (never fits), 2 ⇒ error, 7 and 10 ⇒ unknown with exit=.
#   N.  no command: unset and empty ⇒ unknown source=none naming the setting, configured=no, nothing run; a
#       value that is not an executable regular file (a non-+x file, a directory, a missing path, a broken
#       symlink) ⇒ unknown
#       source=none naming the cause, configured=yes, nothing run; automate-budget.sh then still starts the
#       item (`budget: off (no budget source configured)` / the one-unit unknown line).
#   W.  the watchdog: a hung command ⇒ unknown, reason timeout, exit 124, its process tree gone; TERM to the
#       reader mid-call ⇒ exit 143, the command's tree and the temp dir gone; a group TERM mid-call ⇒ a
#       grandchild the command detached is gone too; an invalid watchdog value falls
#       back to the default (a 2 s command is not killed); a command that backgrounds a child and exits (1,
#       or 0 with one JSON object) leaves no child alive once the reader returns.
#   K.  the kill switch (`off` only): no call, from the reader and from automate-budget.sh.
#   E.  every call: exit 0, exactly one stdout line, no temp dir left; no command word, a reader without
#       run-watched-lib.sh beside it, no temp dir and no jq still answer one line.
#   O.  one copy: no file under adapters/ defines a watchdog helper; across scripts/ run_watched lives only in
#       run-watched-lib.sh, which the reader sources.
#   G.  the retired budget source: no file under loomwright/ names the retired script, its data dir or its
#       env name (needles built here, so this file does not match itself), with a fixture control.
#   VN. no vendor budget source: no file under loomwright/ that CI sees (tracked plus untracked-unignored),
#       docs/SPIKES/ and the changelog excepted, names the vendor checkout's budget path, its seams keys or
#       its resolver (needles built here); a fixture control turns the leg red on one planted needle, finds
#       every needle tracked or untracked, and keeps the two exclusions.
#
# Exit 0 = all pass, 1 = any failure.
. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/hermetic-test-env.sh"
unset LOOMWRIGHT_BUDGET_CMD LOOMWRIGHT_BUDGET LOOMWRIGHT_BUDGET_WATCHDOG_S
set -uo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SUT="$HERE/usage-budget.sh"
SHIM="$HERE/adapters/usage-budget.sh"
PLUGIN="$(cd "$HERE/.." && pwd)"
REPO_ROOT="$(cd "$PLUGIN/.." && pwd)"
pass=0; fail=0
ok() { echo "  ok: $1"; pass=$((pass+1)); }
no() { echo "  FAIL: $1"; fail=$((fail+1)); }
check() { if [ "$1" = 0 ]; then ok "$2"; else no "$2${3:+ — $3}"; fi; }

T="$(mktemp -d)"; trap 'rm -rf "$T"' EXIT
S="$T/state"; mkdir -p "$S" "$T/home" "$T/tmpd"
. "$PLUGIN/scripts/wait-lib.sh"

echo "== S: seams, the shim, the policy's path =="
SEAMS="$(bash "$SUT" seams)"; RC=$?
seam() { printf '%s\n' "$SEAMS" | sed -n "s/^$1=//p"; }
check $([ "$RC" = 0 ] && [ "$SEAMS" = "env_cmd=LOOMWRIGHT_BUDGET_CMD
env_watchdog=LOOMWRIGHT_BUDGET_WATCHDOG_S
env_switch=LOOMWRIGHT_BUDGET" ]; echo $?) "seams: exit 0, exactly env_cmd / env_watchdog / env_switch" "rc=$RC seams=$SEAMS"
ENV_CMD="$(seam env_cmd)"; ENV_WD="$(seam env_watchdog)"; ENV_SW="$(seam env_switch)"
check $([ "$(bash "$SHIM" seams)" = "$SEAMS" ]; echo $?) "the shim execs the reader (same seams)"
code="$(grep -vE '^[[:space:]]*(#|$)' "$SHIM")"
check $([ "$code" = 'exec bash "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/../usage-budget.sh" "$@"' ]; echo $?) \
  "the shim is one exec line of ../usage-budget.sh, no logic of its own" "code=$code"
check $([ "$(grep -c '^SHIM="\$HERE/usage-budget.sh"$' "$HERE/automate-budget.sh")" = 1 ]; echo $?) \
  "automate-budget.sh's SHIM= names the core reader"

# ---------------------------------------------------------------- the stub command
# STUB_BUDGET_OUT on stdout, STUB_BUDGET_ERR on stderr, exit STUB_BUDGET_RC (default 0), STUB_BUDGET_SLEEP
# seconds first (its pid and its sleep child's pid in budget.pids), and with STUB_BUDGET_ORPHAN set it
# backgrounds a 60 s sleep it never waits for (its pid in orphan.pid). It logs its argv one per line to
# argv.log (`--` between calls) and its stdin to budget.stdin, so a leg can show argv verbatim, stdin closed.
CMDDIR="$T/cmd dir"; mkdir -p "$CMDDIR"
STUB="$CMDDIR/budget stub"
cat > "$STUB" <<'EOF'
#!/usr/bin/env bash
S="${STUB_DIR:?}"
printf '%s\n' "$@" >> "$S/argv.log"; echo -- >> "$S/argv.log"
cat > "$S/budget.stdin"
if [ -n "${STUB_BUDGET_SLEEP:-}" ]; then sleep "$STUB_BUDGET_SLEEP" & echo "$$ $!" > "$S/budget.pids"; wait; fi
if [ -n "${STUB_BUDGET_ORPHAN:-}" ]; then sleep 60 & echo "$!" > "$S/orphan.pid"; fi
[ -z "${STUB_BUDGET_ERR:-}" ] || printf '%s\n' "$STUB_BUDGET_ERR" >&2
[ -z "${STUB_BUDGET_OUT:-}" ] || printf '%s\n' "$STUB_BUDGET_OUT"
exit "${STUB_BUDGET_RC:-0}"
EOF
chmod +x "$STUB"
NOX="$T/nox"; cp "$STUB" "$NOX"; chmod -x "$NOX"

# Every setting this suite drives is scrubbed per call, so an inherited value cannot turn a leg green.
SCRUB=(-u "$ENV_CMD" -u "$ENV_WD" -u "$ENV_SW"
       -u STUB_BUDGET_OUT -u STUB_BUDGET_ERR -u STUB_BUDGET_RC -u STUB_BUDGET_SLEEP -u STUB_BUDGET_ORPHAN)

# ub [VAR=val …] -- <args…>: the reader with the stub command; a leg's own assignments come later and win.
# Sets OUT ERR RC; E-checks every call.
E_BAD=""; E_N=0
ub() {
  local a=()
  while [ "$#" -gt 0 ] && [ "$1" != "--" ]; do a+=("$1"); shift; done
  shift
  : > "$S/argv.log"; rm -f "$S/budget.stdin"
  env "${SCRUB[@]}" STUB_DIR="$S" HOME="$T/home" TMPDIR="$T/tmpd" "$ENV_CMD=$STUB" ${a[@]+"${a[@]}"} \
    "$BASH" "$SUT" "$@" >"$T/o" 2>"$T/e"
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
nolog() { [ ! -s "$S/argv.log" ]; }
# argv_is <arg>…: the stub's logged argv for the one call is exactly these arguments
argv_is() { [ "$(cat "$S/argv.log")" = "$(printf '%s\n' "$@" --)" ]; }

echo "== V: one normalized line per command exit =="
FULL='{"v":1,"verdict":"fits","estimatePct":0.8,"fitCount":2,"remainingTodayPct":3.1,"binding":"daily","resumeAt":"2026-12-03T06:00:00.000Z","confidence":"medium","samples":12,"reason":"2 × 0.8% fit in 3.1% left today"}'
ub STUB_BUDGET_OUT="$FULL" -- fit --estimate 0.8 --note 'a  b *'
check $([ "$OUT" = "$(want fits 2 daily 2026-12-03T06:00:00.000Z cmd 0.8 medium 12 3.1 0 '2 × 0.8% fit in 3.1% left today')" ] \
  && argv_is fit --estimate 0.8 --note 'a  b *' && [ -f "$S/budget.stdin" ] && [ ! -s "$S/budget.stdin" ]; echo $?) \
  "fit exit 0 ⇒ verdict=fits, every field read back (fit_count binding resume_at estimate_pct confidence samples remaining_pct reason), source=cmd; argv verbatim; stdin empty" \
  "out=$OUT argv=$(tr '\n' '|' < "$S/argv.log")"
FIT='{"v":1,"verdict":"fits","estimatePct":0.8,"count":1,"fitCount":1,"remainingTodayPct":3.1,"remainingWeekPct":15,"binding":null,"resumeAt":null,"readingAgeMin":6,"stale":false,"confidence":null,"reason":"1 × 0.8% fits in 3.1% left today"}'
NOFIT='{"v":1,"verdict":"does-not-fit","estimatePct":1,"count":5,"fitCount":3,
 "remainingTodayPct":3,"remainingWeekPct":15,"binding":"daily",
 "resumeAt":"2026-11-30T17:00:00.000Z","readingAgeMin":6,"stale":false,"confidence":null,
 "reason":"3 of 5 × 1% fit in 3% left today"}'
ub STUB_BUDGET_OUT="$NOFIT" STUB_BUDGET_RC=10 -- fit --estimate 1 --count 5
check $([ "$OUT" = "$(want does-not-fit 3 daily 2026-11-30T17:00:00.000Z cmd 1 null null 3 10 '3 of 5 × 1% fit in 3% left today')" ]; echo $?) \
  "exit 10 ⇒ verdict=does-not-fit, fit_count / binding / resume_at from a multi-line JSON answer" "out=$OUT"
EST='{"v":1,"kind":"automate-item","size":"M","repo":null,"basis":"last 30 days, all repos","estimatePct":0.6,"p50Pct":0.6,"p90Pct":1.4,"samples":12,"confidence":"medium"}'
ub STUB_BUDGET_OUT="$EST" -- estimate --kind automate-item --size M --repo o/r
check $([ "$OUT" = "$(want fits null null null cmd 0.6 medium 12 null 0 'exit 0')" ] \
  && argv_is estimate --kind automate-item --size M --repo o/r; echo $?) \
  "estimate exit 0 ⇒ estimate_pct / confidence / samples; absent fields null; no JSON reason ⇒ reason=exit 0" "out=$OUT"
ub STUB_BUDGET_OUT='{"v":1,"verdict":"unknown","estimatePct":0,"count":1,"fitCount":null,"stale":true,"reason":"last good reading is 45 min old"}' STUB_BUDGET_RC=20 -- fit --estimate 0
check $([ "$OUT" = "$(want unknown null null null cmd 0 null null null 20 'last good reading is 45 min old')" ]; echo $?) "exit 20 ⇒ verdict=unknown, the command's reason" "out=$OUT"
ub STUB_BUDGET_ERR="usage: budget fit --estimate <pct|auto>
second line" STUB_BUDGET_RC=2 -- fit --estimate x
check $([ "$OUT" = "$(want error null null null cmd null null null null 2 'usage: budget fit --estimate <pct|auto>')" ]; echo $?) \
  "exit 2 ⇒ verdict=error, reason = the first stderr line" "out=$OUT"
ub STUB_BUDGET_OUT="not json" STUB_BUDGET_RC=2 -- fit
check $([ "$OUT" = "$(want error null null null cmd null null null null 2 'exit 2')" ]; echo $?) "exit 2 with non-JSON stdout and no stderr ⇒ still error, reason=exit 2" "out=$OUT"
ub STUB_BUDGET_ERR="Error: boom" STUB_BUDGET_RC=1 -- fit --estimate 0
check $([ "$OUT" = "$(want unknown null null null cmd null null null null 1 'crash: exit 1: Error: boom')" ]; echo $?) \
  "exit 1 ⇒ verdict=unknown, reason crash: exit 1: <first stderr line>" "out=$OUT"
ub STUB_BUDGET_ERR="TypeError: boom" STUB_BUDGET_RC=7 -- fit --estimate 0
check $([ "$OUT" = "$(want unknown null null null cmd null null null null 7 'crash: exit 7: TypeError: boom')" ]; echo $?) \
  "exit 7 (a crash) ⇒ verdict=unknown, reason crash: exit 7: <first stderr line>" "out=$OUT"
ub STUB_BUDGET_OUT="not json" -- fit --estimate 0
check $([ "$OUT" = "$(want unknown null null null cmd null null null null 0 'unparseable output')" ]; echo $?) \
  "exit 0 with non-JSON stdout ⇒ verdict=unknown, reason unparseable output, exit=0" "out=$OUT"
ub -- fit --estimate 0
check $([ "$OUT" = "$(want unknown null null null cmd null null null null 0 'unparseable output')" ]; echo $?) \
  "exit 0 with empty stdout ⇒ unparseable output (exactly one JSON object is required)" "out=$OUT"
ub STUB_BUDGET_OUT='{"v":1,"fitCount":0,"binding":"weekly floor","resumeAt":"","reason":"  week\n at  its floor reason=x  "}
{"v":1}' STUB_BUDGET_RC=10 -- fit --estimate 1
check $([ "$OUT" = "$(want unknown null null null cmd null null null null 10 'unparseable output')" ]; echo $?) \
  "two JSON objects on exit 10 ⇒ unknown, unparseable output, no field read from either" "out=$OUT"
ub STUB_BUDGET_OUT='[1]' -- fit --estimate 1
check $([ "$OUT" = "$(want unknown null null null cmd null null null null 0 'unparseable output')" ]; echo $?) \
  "one JSON value that is not an object ⇒ unparseable output" "out=$OUT"
ub STUB_BUDGET_OUT='{"v":1,"fitCount":0,"binding":"weekly floor","resumeAt":"","estimatePct":{"x":1},"reason":"  week\n at  its floor reason=x  "}' STUB_BUDGET_RC=10 -- fit --estimate 1
check $([ "$OUT" = "$(want does-not-fit 0 weekly_floor null cmd null null null null 10 'week at its floor reason=x')" ]; echo $?) \
  "values are one token (whitespace ⇒ _, empty or non-scalar ⇒ null); the reason is flattened to one line and stays last" "out=$OUT"
# a bare name is the file in the current directory, never a PATH lookup
BARE="$T/bare"; PATHDIR="$T/pathdir"; mkdir -p "$BARE" "$PATHDIR"
cp "$STUB" "$BARE/budget-cmd"
printf '#!/usr/bin/env bash\necho path-lookup >> "%s/path.log"\necho "{}"\n' "$S" > "$PATHDIR/budget-cmd"
chmod +x "$BARE/budget-cmd" "$PATHDIR/budget-cmd"
rm -f "$S/path.log"; : > "$S/argv.log"
(cd "$BARE" && env "${SCRUB[@]}" PATH="$PATHDIR:$PATH" STUB_DIR="$S" TMPDIR="$T/tmpd" "$ENV_CMD=budget-cmd" STUB_BUDGET_OUT="$FIT" \
  "$BASH" "$SUT" fit --estimate 0.8) >"$T/o" 2>"$T/e"; RC=$?; OUT="$(cat "$T/o")"
check $([ "$RC" = 0 ] && [[ "$OUT" == "verdict=fits "*" source=cmd "* ]] && [ ! -e "$S/path.log" ] && argv_is fit --estimate 0.8; echo $?) \
  "a bare command name runs the file in the current directory, never a PATH lookup" "rc=$RC out=$OUT path=$(cat "$S/path.log" 2>/dev/null)"

echo "== RC: record — exit 0 ⇒ recorded, exit 2 ⇒ error, anything else ⇒ unknown =="
ub STUB_BUDGET_OUT='{"v":1,"ok":true}' -- record --kind drain-round --repo o/r --session s1 --files 4 --ok true
check $([ "$OUT" = "$(want recorded null null null cmd null null null null 0 'exit 0')" ] \
  && argv_is record --kind drain-round --repo o/r --session s1 --files 4 --ok true; echo $?) \
  "record exit 0 ⇒ verdict=recorded (never fits), the argv verbatim" "out=$OUT argv=$(tr '\n' '|' < "$S/argv.log")"
ub STUB_BUDGET_ERR="budget record: --kind must be one of the closed list" STUB_BUDGET_RC=2 -- record --kind x --ok true
check $([ "$OUT" = "$(want error null null null cmd null null null null 2 'budget record: --kind must be one of the closed list')" ]; echo $?) \
  "record exit 2 ⇒ verdict=error, reason = the first stderr line" "out=$OUT"
ub STUB_BUDGET_ERR="EACCES: history" STUB_BUDGET_RC=7 -- record --kind launch-pad --ok false
check $([ "$OUT" = "$(want unknown null null null cmd null null null null 7 'crash: exit 7: EACCES: history')" ]; echo $?) \
  "record exit 7 ⇒ verdict=unknown with exit=7" "out=$OUT"
ub STUB_BUDGET_OUT='{"v":1,"ok":false}' STUB_BUDGET_RC=10 -- record --kind launch-pad --ok true
check $([ "$OUT" = "$(want unknown null null null cmd null null null null 10 'exit 10')" ]; echo $?) \
  "record exit 10 ⇒ verdict=unknown (exit=10), never does-not-fit" "out=$OUT"

echo "== N: no command, or one that is not an executable regular file =="
for how in unset empty; do
  if [ "$how" = unset ]; then set_cmd=(); else set_cmd=("$ENV_CMD="); fi
  : > "$S/argv.log"
  env "${SCRUB[@]}" STUB_DIR="$S" TMPDIR="$T/tmpd" ${set_cmd[@]+"${set_cmd[@]}"} "$BASH" "$SUT" fit --estimate 0 >"$T/o" 2>&1
  RC=$?; OUT="$(cat "$T/o")"
  check $([ "$RC" = 0 ] && [ "$OUT" = "$(want unknown null null null none null null null null null "no budget command: $ENV_CMD is not set")" ] && nolog; echo $?) \
    "$ENV_CMD $how ⇒ verdict=unknown source=none exit=null, the reason names the setting, nothing run" "rc=$RC out=$OUT"
  OUT="$(env "${SCRUB[@]}" STUB_DIR="$S" ${set_cmd[@]+"${set_cmd[@]}"} "$BASH" "$SUT" configured 2>&1)"
  check $([ "$OUT" = "configured=no source=none reason=no budget command: $ENV_CMD is not set" ] && nolog; echo $?) \
    "$ENV_CMD $how ⇒ configured=no source=none" "out=$OUT"
done
mkdir -p "$T/a-dir"; ln -s "$T/nowhere" "$T/broken-link"
for pair in "$NOX|is not executable" "$T/a-dir|names a directory" "$T/no-such-cmd|names no file" \
            "$T/broken-link|is not a regular file"; do
  p="${pair%%|*}"; why="${pair#*|}"
  ub "$ENV_CMD=$p" STUB_BUDGET_OUT="$FIT" -- fit --estimate 0
  check $([ "$OUT" = "$(want unknown null null null none null null null null null "no budget command: $ENV_CMD $why")" ] && nolog; echo $?) \
    "$ENV_CMD $why ⇒ verdict=unknown source=none exit=null naming the cause, nothing run" "out=$OUT"
  ub "$ENV_CMD=$p" -- configured
  check $([ "$OUT" = "configured=yes source=none reason=no budget command: $ENV_CMD $why" ] && nolog; echo $?) \
    "$ENV_CMD $why ⇒ configured=yes source=none (a mis-set command is loud, never silently off)" "out=$OUT"
done
ub -- configured
check $([ "$OUT" = "configured=yes source=cmd reason=budget command set" ] && nolog; echo $?) "an executable command ⇒ configured=yes source=cmd, no call" "out=$OUT"
# the policy over the reader: no command ⇒ the item starts with the off line; a mis-set one ⇒ the one-unit unknown
AR="$T/ab-repo"; mkdir -p "$AR"; git init -q "$AR" 2>/dev/null
RF="$T/run.md"; printf '# run\n\n## Queue\n\n- [ ] item-a\n\n## Progress\n' > "$RF"
ab_fit() { (cd "$AR" && env "${SCRUB[@]}" STUB_DIR="$S" HOME="$T/home" TMPDIR="$T/tmpd" "$@" \
  "$BASH" "$HERE/automate-budget.sh" fit --run-file "$RF" --run-id ub-run --root "$AR" -- item-a 2>/dev/null); }
: > "$S/argv.log"
AB="$(ab_fit)"
check $(printf '%s\n' "$AB" | grep -qx 'start=1' && printf '%s\n' "$AB" | grep -q '^progress=.* budget: off (no budget source configured)$' && nolog; echo $?) \
  "automate-budget.sh fit with no command ⇒ start=1, budget: off (no budget source configured), nothing run" "$(printf '%s' "$AB" | tr '\n' '|')"
AB="$(ab_fit "$ENV_CMD=$NOX")"
check $(printf '%s\n' "$AB" | grep -qx 'start=1' && printf '%s\n' "$AB" | grep -q "^progress=.* budget: unknown (.*no budget command: $ENV_CMD is not executable; source=none) — fail-open, starting 1$" && nolog; echo $?) \
  "automate-budget.sh fit with a non-executable command ⇒ start=1, the one-unit unknown line, nothing run" "$(printf '%s' "$AB" | tr '\n' '|')"

echo "== W: the watchdog =="
t0="$(date +%s)"
ub "$ENV_WD=1" STUB_BUDGET_SLEEP=30 STUB_BUDGET_OUT="$FIT" -- fit --estimate 0.8
t1="$(date +%s)"
check $([ "$OUT" = "$(want unknown null null null cmd null null null null 124 timeout)" ] && [ $((t1 - t0)) -lt 15 ]; echo $?) \
  "a command hung past the watchdog ($ENV_WD=1) ⇒ verdict=unknown exit=124, the timeout reason, well under the stub's 30 s" "out=$OUT took=$((t1 - t0))s"
gone=1; pids="$(cat "$S/budget.pids" 2>/dev/null)"
[ -n "$pids" ] || gone=0
for p in $pids; do wait_for_pid_gone "$p" 5 || gone=0; done
check $([ "$gone" = 1 ]; echo $?) "the hung command and its sleep child are gone" "pids=$pids"
rm -f "$S/budget.pids"
env "${SCRUB[@]}" STUB_DIR="$S" HOME="$T/home" TMPDIR="$T/tmpd" "$ENV_CMD=$STUB" STUB_BUDGET_SLEEP=30 \
  "$BASH" "$SUT" fit --estimate 0 >"$T/o" 2>"$T/e" &
apid=$!
wait_for_cmd 10 test -s "$S/budget.pids" >/dev/null 2>&1
kill -TERM "$apid" 2>/dev/null; wait "$apid"; RC=$?
gone=1; pids="$(cat "$S/budget.pids" 2>/dev/null)"
[ -n "$pids" ] || gone=0
for p in $pids; do wait_for_pid_gone "$p" 5 || gone=0; done
check $([ "$RC" = 143 ] && [ ! -s "$T/o" ] && [ "$gone" = 1 ] && [ -z "$(ls -A "$T/tmpd")" ]; echo $?) \
  "TERM to the reader mid-call ⇒ exit 143, no line, the command's tree gone and no temp dir left" "rc=$RC out=$(cat "$T/o") pids=$pids gone=$gone tmp=$(ls -A "$T/tmpd")"
rm -rf "$T/tmpd"/*
# A group TERM to the reader mid-call: the command leads its own group, so only the reader's EXIT-trap
# cleanup can end a grandchild the command backgrounded and left (re-parented).
DSTUB="$CMDDIR/detach stub"
cat > "$DSTUB" <<'EOF'
#!/usr/bin/env bash
S="${STUB_DIR:?}"
( sleep 40 & echo "$!" > "$S/detached.pid" )
echo "$$" > "$S/dstub.pid"
sleep 30
EOF
chmod +x "$DSTUB"
rm -f "$S/detached.pid" "$S/dstub.pid" "$T/gub.pid"
( set -m
  env "${SCRUB[@]}" STUB_DIR="$S" HOME="$T/home" TMPDIR="$T/tmpd" "$ENV_CMD=$DSTUB" "$ENV_WD=60" \
    "$BASH" "$SUT" fit --estimate 0 >"$T/go" 2>"$T/ge" </dev/null &
  echo "$!" > "$T/gub.pid" )
gub="$(cat "$T/gub.pid" 2>/dev/null)"
WAIT_LIB_WHAT="the command's detached grandchild pid file" wait_for_cmd 10 test -s "$S/detached.pid" >/dev/null 2>&1
dp="$(cat "$S/detached.pid" 2>/dev/null)"; hp="$(cat "$S/dstub.pid" 2>/dev/null)"
gpg="$(ps -o pgid= -p "$gub" 2>/dev/null | tr -d ' ')"
[ -n "$gub" ] && [ "$gpg" = "$gub" ] && kill -TERM -- "-$gub" 2>/dev/null
gone=0; [ -n "$dp" ] && wait_for_pid_gone "$dp" 5 >/dev/null 2>&1 && gone=1
hgone=0; [ -n "$hp" ] && wait_for_pid_gone "$hp" 5 >/dev/null 2>&1 && hgone=1
[ -n "$gub" ] && wait_for_pid_gone "$gub" 5 >/dev/null 2>&1
for p in $dp $hp $gub; do kill -KILL "$p" 2>/dev/null; done
check $([ "$gpg" = "$gub" ] && [ "$gone" = 1 ] && [ "$hgone" = 1 ] && [ -z "$(ls -A "$T/tmpd")" ]; echo $?) \
  "a group TERM to the reader (its own group leader) mid-call ⇒ the command and the grandchild it detached are gone, no temp dir left" \
  "reader=$gub pgid=$gpg cmd=$hp gone=$hgone detached=$dp gone=$gone tmp=$(ls -A "$T/tmpd")"
rm -rf "$T/tmpd"/*
ub "$ENV_WD=0" STUB_BUDGET_SLEEP=2 STUB_BUDGET_OUT="$FIT" -- fit --estimate 0.8
check $([ "$OUT" = "$(want fits 1 null null cmd 0.8 null null 3.1 0 '1 × 0.8% fits in 3.1% left today')" ]; echo $?) \
  "an invalid watchdog value (0) falls back to the default: a 2 s command is not killed" "out=$OUT"
# orphan_gone: the stub's backgrounded child is dead (2 s to be reaped); a survivor is killed here
orphan_gone() {
  local p; p="$(cat "$S/orphan.pid" 2>/dev/null)"; rm -f "$S/orphan.pid"
  [ -n "$p" ] || return 1
  wait_for_pid_gone "$p" 2 >/dev/null 2>&1 && return 0
  kill -KILL "$p" 2>/dev/null; return 1
}
ub STUB_BUDGET_ORPHAN=1 STUB_BUDGET_RC=1 STUB_BUDGET_ERR="boom" -- fit --estimate 0.8
check $([ "$OUT" = "$(want unknown null null null cmd null null null null 1 'crash: exit 1: boom')" ] && orphan_gone; echo $?) \
  "a command that backgrounds a child and exits 1 ⇒ unknown crash, and the child is gone once the reader returns" "out=$OUT"
ub STUB_BUDGET_ORPHAN=1 STUB_BUDGET_OUT="$FIT" -- fit --estimate 0.8
check $([[ "$OUT" == "verdict=fits "* ]] && orphan_gone; echo $?) \
  "a command that backgrounds a child and exits 0 with one JSON object ⇒ fits, and the child is gone once the reader returns" "out=$OUT"

echo "== K: the kill switch =="
ub "$ENV_SW=off" STUB_BUDGET_OUT="$FIT" -- fit --estimate 0.8
check $([ "$OUT" = "$(want unknown null null null none null null null null null "off ($ENV_SW=off)")" ] && nolog; echo $?) \
  "the switch set to off ⇒ no call, verdict=unknown" "out=$OUT"
ub "$ENV_SW=on" STUB_BUDGET_OUT="$FIT" -- fit --estimate 0.8
check $([[ "$OUT" == "verdict=fits "* ]] && [ -s "$S/argv.log" ]; echo $?) "any other switch value asks the command" "out=$OUT"
: > "$S/argv.log"
AB="$(ab_fit "$ENV_CMD=$STUB" "$ENV_SW=off")"
check $(printf '%s\n' "$AB" | grep -qx 'start=1' && printf '%s\n' "$AB" | grep -q "^progress=.* budget: off ($ENV_SW=off)$" && nolog; echo $?) \
  "automate-budget.sh fit with the switch off ⇒ start=1, its off line, the command never runs" "$(printf '%s' "$AB" | tr '\n' '|')"

echo "== E: one line, exit 0, on every path =="
ub --
check $([[ "$OUT" == "verdict=error "*" exit=null reason=usage: "* ]] && nolog; echo $?) "no command word ⇒ verdict=error usage line, no call" "out=$OUT"
LONE="$T/lone"; mkdir -p "$LONE"; cp "$SUT" "$LONE/usage-budget.sh"
: > "$S/argv.log"
env "${SCRUB[@]}" STUB_DIR="$S" HOME="$T/home" "$ENV_CMD=$STUB" "$BASH" "$LONE/usage-budget.sh" fit --estimate 0 >"$T/o" 2>"$T/e"
RC=$?; OUT="$(cat "$T/o")"
check $([ "$RC" = 0 ] && [ "$OUT" = "$(want unknown null null null none null null null null null 'no budget reader: run-watched-lib.sh did not load')" ] && nolog; echo $?) \
  "the reader without run-watched-lib.sh beside it ⇒ one unknown line, exit 0, no call" "rc=$RC out=$OUT"
ub TMPDIR="$T/no-such-dir" STUB_BUDGET_OUT="$FIT" -- fit --estimate 0.8
check $([ "$OUT" = "$(want unknown null null null cmd null null null null null 'no temp dir')" ] && nolog; echo $?) \
  "no temp dir ⇒ one unknown line, no call" "out=$OUT"
NOJQ="$T/nojq"; mkdir -p "$NOJQ"
for tool in bash tr sed mktemp rm grep env date ps awk sleep cat mv cut dirname; do
  p="$(command -v "$tool")" && ln -s "$p" "$NOJQ/$tool"
done
: > "$S/argv.log"
env "${SCRUB[@]}" PATH="$NOJQ" STUB_DIR="$S" HOME="$T/home" TMPDIR="$T/tmpd" \
  "$ENV_CMD=$STUB" STUB_BUDGET_OUT="$FIT" STUB_BUDGET_RC=10 "$BASH" "$SUT" fit --estimate 0.8 >"$T/o" 2>"$T/e"; RC=$?; OUT="$(cat "$T/o")"
check $([ "$RC" = 0 ] && [ "$OUT" = "$(want does-not-fit null null null cmd null null null null 10 'exit 10')" ] && [ -s "$S/argv.log" ] \
  && [ -z "$(ls -A "$T/tmpd")" ]; echo $?) \
  "no jq on PATH ⇒ the exit code alone decides (does-not-fit), every JSON field null, exit 0" "rc=$RC out=$OUT"
check $([ -z "$E_BAD" ] && [ "$E_N" -gt 15 ]; echo $?) "all $E_N reader calls: exit 0, exactly one non-empty stdout line, no temp dir left" "$E_BAD"
ub STUB_BUDGET_OUT="$FIT" -- fit --estimate 0.8
DIRECT="$OUT"
env "${SCRUB[@]}" STUB_DIR="$S" HOME="$T/home" TMPDIR="$T/tmpd" "$ENV_CMD=$STUB" STUB_BUDGET_OUT="$FIT" \
  "$BASH" "$SHIM" fit --estimate 0.8 >"$T/o" 2>"$T/e"; RC=$?
check $([ "$RC" = 0 ] && [ "$(cat "$T/o")" = "$DIRECT" ] && [[ "$DIRECT" == "verdict=fits "* ]]; echo $?) \
  "the shim answers exactly what the reader answers" "rc=$RC shim=$(cat "$T/o") direct=$DIRECT"

echo "== O: one copy of the watchdog helpers =="
bad=""
for fn in run_watched kill_tree descendants one_line first_line; do
  defs="$(grep -rlE "^$fn\(\)" "$PLUGIN/scripts/adapters" 2>/dev/null | env LC_ALL=C sort | tr '\n' ' ')"
  [ -z "$defs" ] || bad="$bad adapters:$fn:[$defs]"
done
defs="$(grep -rlE "^run_watched\(\)" "$PLUGIN/scripts" 2>/dev/null | tr '\n' ' ')"
[ "$defs" = "$PLUGIN/scripts/run-watched-lib.sh " ] || bad="$bad scripts:run_watched:[$defs]"
{ grep -qE '^\[ -f "\$RW_LIB" \] && \. "\$RW_LIB"' "$SUT" && grep -qE '^RW_LIB=.*/run-watched-lib\.sh"$' "$SUT"; } || bad="$bad no_source:${SUT##*/}"
check $([ -z "$bad" ]; echo $?) "one copy: no file under adapters/ defines a watchdog helper; run_watched lives only in scripts/run-watched-lib.sh, which the reader sources" "$bad"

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

echo "== VN: no vendor budget source is named under loomwright/ =="
# The needles are built, so this file never contains them.
VN=("BUDGET""_REL" "cli/lib/cli/src/""budget.js" "env""_checkout" "budget""_rel" "guard""_marker" "resolve""_checkout")
# vn_scan <repo root>: prints `scanned=<n>` then every file under loomwright/ that CI sees (`git ls-files -co
# --exclude-standard`), docs/SPIKES/ and any CHANGELOG.md excepted, naming a needle.
vn_scan() {
  local root="$1" e=() x files
  for x in "${VN[@]}"; do e+=(-e "$x"); done
  files="$(cd "$root" && git ls-files -co --exclude-standard -- loomwright | grep -vE '^loomwright/docs/SPIKES/|(^|/)CHANGELOG\.md$')"
  echo "scanned=$(printf '%s' "$files" | grep -c .)"
  [ -n "$files" ] || return 0
  (cd "$root" && printf '%s\n' "$files" | tr '\n' '\0' | xargs -0 grep -lF "${e[@]}" -- /dev/null 2>/dev/null) || true
}
# vn_leg <repo root>: 0 when more than <floor> files were scanned and none names a needle; VN_HITS lists the hits
vn_leg() {
  local rs n
  rs="$(vn_scan "$1")"
  n="$(printf '%s\n' "$rs" | sed -n 's/^scanned=//p')"; VN_HITS="$(printf '%s\n' "$rs" | grep -v '^scanned=' | env LC_ALL=C sort | tr '\n' ' ')"
  VN_N="${n:-0}"
  [ "$VN_N" -gt "${2:-100}" ] && [ -z "$VN_HITS" ]
}
vn_leg "$REPO_ROOT"; RC=$?
check "$RC" "no file under loomwright/ names a vendor budget source needle ($VN_N files scanned; docs/SPIKES/ and the changelog excepted)" "$VN_HITS"
FX="$T/vfx"; mkdir -p "$FX/loomwright/scripts" "$FX/loomwright/docs/SPIKES"
git init -q "$FX" 2>/dev/null
for i in 1 2 3; do echo "clean $i" > "$FX/loomwright/scripts/c$i.sh"; done
printf 'history: %s\n' "${VN[0]}" > "$FX/loomwright/docs/SPIKES/design.md"
printf 'history: %s\n' "${VN[1]}" > "$FX/loomwright/CHANGELOG.md"
git -C "$FX" add -A >/dev/null 2>&1
vn_leg "$FX" 0; clean_rc=$?; clean_n="$VN_N"
printf 'p=%s\n' "${VN[2]}" > "$FX/loomwright/scripts/c2.sh"
vn_leg "$FX" 0; one_rc=$?; one="$VN_HITS"
i=0; for x in "${VN[@]}"; do i=$((i + 1)); printf 'x=%s\n' "$x" > "$FX/loomwright/scripts/n$i.sh"; done
git -C "$FX" add loomwright/scripts/n1.sh loomwright/scripts/n2.sh loomwright/scripts/n3.sh >/dev/null 2>&1
vn_leg "$FX" 0; all="$VN_HITS"
check $([ "$clean_rc" = 0 ] && [ "$clean_n" = 3 ] && [ "$one_rc" = 1 ] && [ "$one" = "loomwright/scripts/c2.sh " ] \
  && [ "$all" = "loomwright/scripts/c2.sh loomwright/scripts/n1.sh loomwright/scripts/n2.sh loomwright/scripts/n3.sh loomwright/scripts/n4.sh loomwright/scripts/n5.sh loomwright/scripts/n6.sh " ]; echo $?) \
  "control: clean with needles only under docs/SPIKES/ and in the changelog; one planted needle turns the leg red; every needle found, tracked or untracked" \
  "clean_rc=$clean_rc clean_n=$clean_n one_rc=$one_rc one=$one all=$all"

echo
echo "test-usage-budget: $pass passed, $fail failed"
[ "$fail" -eq 0 ]
