#!/usr/bin/env bash
. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/hermetic-test-env.sh"
# MARKER-FREE ENV: a run started inside an /automate session inherits LOOMWRIGHT_RUN_ID / LOOMWRIGHT_UNATTENDED,
# and every leg here expects neither unless it sets one itself. No file blanks a marker (AN37), so this file
# re-runs itself once under env -i with a whitelist: the base env, hermetic-test-env.sh's exports, the pool's
# settings (ci-local.sh's leak-gate marker, run-self-tests.sh's knobs) and the suites' own knobs.
if [ -n "${LOOMWRIGHT_RUN_ID+x}${LOOMWRIGHT_UNATTENDED+x}" ]; then
  _mf_env=()
  for _mf_v in HOME PATH TMPDIR USER LOGNAME SHELL LANG LC_ALL LC_CTYPE TZ TERM CI \
      HERMETIC_SHIM_DIR HERMETIC_EGRESS_LOG HERMETIC_TEST_ENV LOOMWRIGHT_DESKTOP_NOTIFICATIONS LOOMWRIGHT_SCRIPT_EVENTS \
      LOOMWRIGHT_CI_LOCAL_RUN SELF_TEST_TIMEOUT SELF_TEST_OUT SELF_TEST_JOBS \
      RH_CASES RH_SKIP_MUTANTS RH_GOLDEN_ACTUAL NS_CASES NS_SKIP_MUTANTS; do
    [ -z "${!_mf_v+x}" ] || _mf_env+=("$_mf_v=${!_mf_v}")
  done
  exec env -i "${_mf_env[@]}" "${BASH:-bash}" "${BASH_SOURCE[0]}" "$@"
fi
# test-launch-pad-phase.sh — pins launch-pad-phase.sh's output lines.
# Exit 0 = all pass, 1 = any failure. UNCOUNTED by the doc-currency gate (test-*.sh).
#
# Covers:
#   L.  the exact marker line for every phase id in the table.
#   W.  verdict handling: multi-arg join, whitespace collapse, a literal `*`.
#   R.  refusals (exit 2, empty stdout): unknown id, no verdict, blank
#       verdict, an over-long verdict, no args.
#   T.  the table: `--list` prints exactly the ten phases in run order.
#   P.  prompt wiring: every phase the table names is called with its id from
#       agents/launch-pad.md (assembled) AND commands/launch-pad.md, so a phase the
#       prompt drops (or an id the table lacks) turns this red; each file's
#       rule runs the script through the install root, never a bare
#       relative scripts/ path.
#   H.  the unknown-id refusal's hint names every id `--list` prints.
#   B.  usage budget B, phase 7's `launch-pad` record (AC3, AC7, AC18) against a
#       stub budget CLI: the argv (--session, --files, --ok true only for
#       saved), no call under LOOMWRIGHT_RUN_ID / budget_deferred /
#       configured=no / the kill switch / the run lock held by a live /automate
#       run of this session (an --inline-phases Launch Pad; another session, no
#       session id, another owner's or a stale lock still records), the ERROR
#       and failed lines on stderr, and the marker line and exit 0 unchanged in
#       every case; --files refusals. B16 (PIN): against a copy beside a
#       call-logging stub automate-budget.sh, LOOMWRIGHT_RUN_ID set ⇒ the stub
#       is never invoked, and deleting the script's guard line turns it red.
#   K.  MUTATION CONTROLS against COPIES: a dropped table row; an unknown id
#       printed instead of refused; the em-dash separator changed.

set -uo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SCRIPT="$HERE/launch-pad-phase.sh"
CMD="$HERE/../commands/launch-pad.md"
TMP="$(mktemp -d "${TMPDIR:-/tmp}/test-lpp.XXXXXX")"
trap 'rm -rf "$TMP"' EXIT

# THE BUDGET: phase 7 records through automate-budget.sh. Every leg but B runs with the kill switch on, so no
# leg reaches a real budget source on the machine running this test. The setting NAMES and the stub CLI's
# relative path come from `adapters/usage-budget.sh seams`, so this file names no vendor string.
SEAMS="$(bash "$HERE/adapters/usage-budget.sh" seams)"
seam() { printf '%s\n' "$SEAMS" | sed -n "s/^$1=//p"; }
SW_VAR="$(seam env_switch)"; CK_VAR="$(seam env_checkout)"; WD_VAR="$(seam env_watchdog)"; REL="$(seam budget_rel)"
[ -n "$SW_VAR" ] && [ -n "$CK_VAR" ] && [ -n "$WD_VAR" ] && [ -n "$REL" ] \
  || { echo "  FAIL: adapters/usage-budget.sh seams is incomplete — cannot keep the budget off"; exit 1; }
export "$SW_VAR=off"
# the host's session-id setting launch-pad-phase.sh reads for --session (named once here)
SID_VAR=CLAUDE_CODE_SESSION_ID
# agents/launch-pad.md is an index: Phases 2.5-6 live in skills/supervisor-readiness/launch-pad/*.md.
# Read the ASSEMBLED text (index + split files, fixtures/automate-loop-split/assemble.sh), never the
# index alone; it is written under an agents/ dir so every label still names agents/launch-pad.md.
mkdir -p "$TMP/agents"
AGENT="$TMP/agents/launch-pad.md"
bash "$HERE/fixtures/automate-loop-split/assemble.sh" "$HERE/../agents/launch-pad.md" "$AGENT" \
  || { echo "  FAIL: cannot assemble agents/launch-pad.md (index + split files)"; exit 1; }

pass=0; fail=0
ok() { echo "  ok: $1"; pass=$((pass+1)); }
no() { echo "  FAIL: $1"; fail=$((fail+1)); }

# expect <script> <desc> <want-stdout> <args...> — exit 0 and exact stdout.
expect() {
  local s="$1" desc="$2" want="$3"; shift 3
  local got rc
  got="$(bash "$s" "$@" 2>/dev/null)"; rc=$?
  if [ "$rc" -eq 0 ] && [ "$got" = "$want" ]; then ok "$desc"; else no "$desc — rc=$rc got [$got] want [$want]"; fi
}

# refuse <script> <desc> <args...> — exit 2, empty stdout, non-empty stderr.
refuse() {
  local s="$1" desc="$2"; shift 2
  local got err rc
  got="$(bash "$s" "$@" 2>"$TMP/err")"; rc=$?
  err="$(cat "$TMP/err")"
  if [ "$rc" -eq 2 ] && [ -z "$got" ] && [ -n "$err" ]; then ok "$desc"; else no "$desc — rc=$rc out [$got] err [$err]"; fi
}

run_table() {
  local s="$1"
  echo "L. marker lines"
  expect "$s" "L 1"   '## Phase 1: VALIDATE — 0 blockers, 1 warning'  1 '0 blockers, 1 warning'
  expect "$s" "L 2"   '## Phase 2: DISCOVER — 3 criteria'             2 '3 criteria'
  expect "$s" "L 2.5" '## Phase 2.5: FEASIBILITY — CAUTION'           2.5 CAUTION
  expect "$s" "L 2.7" '## Phase 2.7: APPROACH — no trigger'           2.7 no trigger
  expect "$s" "L 3"   '## Phase 3: ANALYZE — 2 modify, 1 create'      3 '2 modify, 1 create'
  expect "$s" "L 4"   '## Phase 4: DECOMPOSE — 1 subtask'             4 '1 subtask'
  expect "$s" "L 5"   '## Phase 5: PACKAGE — brief assembled'         5 'brief assembled'
  expect "$s" "L 5.5" '## Phase 5.5: PLAN REVIEW — PASS (attempt 1/3)' 5.5 'PASS (attempt 1/3)'
  expect "$s" "L 6"   '## Phase 6: SAVE — saved .supervisor/jobs/pending/x.md' 6 saved .supervisor/jobs/pending/x.md
  expect "$s" "L 7"   '## Phase 7: RESULT — status saved'             7 status saved

  echo "W. verdict handling"
  expect "$s" "W args joined"        '## Phase 2.5: FEASIBILITY — GO with notes' 2.5 GO with notes
  expect "$s" "W whitespace collapsed" '## Phase 4: DECOMPOSE — 1 subtask, LAUNCHABLE' 4 "$(printf '  1 subtask,\n\tLAUNCHABLE  ')"
  expect "$s" "W literal star kept"  '## Phase 3: ANALYZE — src/* files' 3 'src/* files'

  echo "R. refusals"
  refuse "$s" "R unknown id"      2.9 'no trigger'
  refuse "$s" "R id with suffix"  1a ok
  refuse "$s" "R no verdict"      3
  refuse "$s" "R blank verdict"   3 "$(printf ' \n\t ')"
  refuse "$s" "R over-long"       3 "$(printf '%0161d' 0)"
  refuse "$s" "R no args"
  expect "$s" "R 160 chars is allowed" "## Phase 3: ANALYZE — $(printf '%0160d' 0)" 3 "$(printf '%0160d' 0)"
  refuse "$s" "R --files on a phase other than 7" 3 --files 2 '2 modify'
  refuse "$s" "R --files not a whole number"      7 --files x saved
  refuse "$s" "R --files with no value"           7 --files
  refuse "$s" "R --files but no verdict"          7 --files 4
  expect "$s" "R --files is not part of the verdict" '## Phase 7: RESULT — saved x.md' 7 --files 4 saved x.md

  echo "T. table"
  expect "$s" "T --list" "$(printf '1 VALIDATE\n2 DISCOVER\n2.5 FEASIBILITY\n2.7 APPROACH\n3 ANALYZE\n4 DECOMPOSE\n5 PACKAGE\n5.5 PLAN REVIEW\n6 SAVE\n7 RESULT')" --list
  refuse "$s" "T --list takes no args" --list extra
}

run_table "$SCRIPT"

echo "P. prompt wiring"
ids="$(bash "$SCRIPT" --list | cut -d' ' -f1)"
for f in "$AGENT" "$CMD"; do
  for id in $ids; do
    # The call must name this exact id: `launch-pad-phase.sh 2.5 `, never 2.5x.
    if grep -qF "launch-pad-phase.sh $id " "$f"; then
      ok "P $(basename "$(dirname "$f")")/$(basename "$f") calls phase $id"
    else
      no "P $(basename "$(dirname "$f")")/$(basename "$f") has no \`launch-pad-phase.sh $id \` call"
    fi
  done
  # The rule runs the script through the install root: a bare relative
  # `scripts/launch-pad-phase.sh` does not resolve from a user's project.
  # The variable name is assembled so this file carries no install-root token.
  root_call="\${CLAUDE""_PLUGIN_ROOT}/scripts/launch-pad-phase.sh"
  if grep -qF "bash \"$root_call\" <id> <verdict>" "$f"; then
    ok "P $(basename "$(dirname "$f")")/$(basename "$f") runs the script through the install root"
  else
    no "P $(basename "$(dirname "$f")")/$(basename "$f") has no install-root call of launch-pad-phase.sh"
  fi
  bare="$(grep -nE '(^|[^/])scripts/launch-pad-phase\.sh' "$f" | grep -vF "$root_call" || true)"
  if [ -z "$bare" ]; then ok "P $(basename "$f") has no bare scripts/ path"; else no "P $(basename "$f") bare path: $bare"; fi
  # Every id the prompt passes must be one the table knows.
  for used in $(grep -oE 'launch-pad-phase\.sh [0-9][0-9.]*' "$f" | cut -d' ' -f2 | sort -u); do
    if grep -qxF "$used" <<<"$ids"; then ok "P $(basename "$f") id $used is in the table"; else no "P $(basename "$f") passes unknown id $used"; fi
  done
done

echo "H. unknown-id hint names every table id"
hint="$(bash "$SCRIPT" 9.9 x 2>&1 >/dev/null)"
for id in $ids; do
  if grep -qE "[ :]${id//./\\.}( |\\))" <<<"$hint"; then ok "H hint names $id"; else no "H hint [$hint] lacks $id"; fi
done

echo "B. phase 7 budget record (usage budget B)"
# A scratch project with an origin remote (--repo), a stub checkout holding an empty CLI file at the seams path,
# and a `node` stub first on PATH answering as the CLI: it logs `budget <argv>` and exits with the code in rc.
BD="$TMP/budget"
mkdir -p "$BD/ck/$(dirname "$REL")" "$BD/bin" "$BD/proj" "$BD/state" "$BD/home"
: > "$BD/ck/$REL"
cat > "$BD/bin/node" <<'NODE'
#!/usr/bin/env bash
S="${LPP_STATE:?}"; shift
printf 'budget %s\n' "$*" >> "$S/argv.log"
rc="$(cat "$S/rc" 2>/dev/null || echo 0)"
case "$rc" in 0) echo '{"v":1,"ok":true}' ;; 2) echo 'budget: bad --kind' >&2 ;; 7) echo 'TypeError: boom' >&2 ;; esac
exit "$rc"
NODE
chmod +x "$BD/bin/node"
git -C "$BD/proj" init -q 2>/dev/null && git -C "$BD/proj" remote add origin https://github.com/acme/widgets.git 2>/dev/null \
  || no "B setup: cannot make the scratch project"
# brun <cli rc> [VAR=value…] -- <script args…> — the script in the scratch project with the budget ON against the
# stub (LOOMWRIGHT_RUN_ID and the session-id setting unset unless given); sets BOUT, BERR, BRC and BARGV
brun() {
  local rc="$1" envs=(); shift
  while [ "$#" -gt 0 ] && [ "$1" != -- ]; do envs+=("$1"); shift; done
  shift
  : > "$BD/state/argv.log"; printf '%s\n' "$rc" > "$BD/state/rc"
  BOUT="$(cd "$BD/proj" && env -u "$SID_VAR" "$SW_VAR=" "$CK_VAR=$BD/ck" "$WD_VAR=5" \
    HOME="$BD/home" LPP_STATE="$BD/state" PATH="$BD/bin:$PATH" ${envs[@]+"${envs[@]}"} bash "$SCRIPT" "$@" 2>"$BD/err")"
  BRC=$?
  BERR="$(cat "$BD/err")"; BARGV="$(cat "$BD/state/argv.log")"
}
# bwant <desc> <want marker> <want argv ('' = no call)> [<stderr substring> | '' (empty stderr)]
bwant() {
  local d="$1" mk="$2" av="$3"
  if [ "$BRC" -ne 0 ] || [ "$BOUT" != "$mk" ]; then no "$d — rc=$BRC stdout [$BOUT] want [$mk]"; return; fi
  if [ "$BARGV" != "$av" ]; then no "$d — argv [$BARGV] want [$av]"; return; fi
  if [ "$#" -ge 4 ]; then
    if [ -z "$4" ] && [ -n "$BERR" ]; then no "$d — stderr not empty [$BERR]"; return; fi
    if [ -n "$4" ] && [ "$(grep -cF -- "$4" <<<"$BERR")" != 1 ]; then no "$d — stderr [$BERR] lacks exactly one [$4]"; return; fi
  fi
  ok "$d"
}
SAVED='## Phase 7: RESULT — saved .supervisor/jobs/pending/x.md'
brun 0 "$SID_VAR=sess-1" -- 7 --files 5 saved .supervisor/jobs/pending/x.md
bwant "B1 (AC3) saved: one record with --session, --files and --ok true; the recorded line on stderr" "$SAVED" \
  'budget record --kind launch-pad --repo acme/widgets --session sess-1 --files 5 --ok true' \
  'budget record launch-pad recorded (ok=true)'
brun 0 "$SID_VAR=sess-1" -- 7 status saved
bwant "B2 (AC3) a leading \`status\` word is skipped: \`status saved\` records --ok true, no --files when none passed" \
  '## Phase 7: RESULT — status saved' 'budget record --kind launch-pad --repo acme/widgets --session sess-1 --ok true'
brun 0 "$SID_VAR=sess-1" -- 7 blocked
bwant "B3 (AC3) any status but saved ⇒ --ok false" '## Phase 7: RESULT — blocked' \
  'budget record --kind launch-pad --repo acme/widgets --session sess-1 --ok false'
brun 0 -- 7 discarded
bwant "B4 (AC3) no session id in the environment ⇒ no --session" '## Phase 7: RESULT — discarded' \
  'budget record --kind launch-pad --repo acme/widgets --ok false'
brun 0 LOOMWRIGHT_RUN_ID=automate-2026-12-05-000000 "$SID_VAR=sess-1" -- 7 --files 5 saved .supervisor/jobs/pending/x.md
bwant "B5 (AC3) LOOMWRIGHT_RUN_ID set (a Launch Pad phase inside /automate) ⇒ no record call, no line" "$SAVED" '' ''
brun 0 "$SID_VAR=sess-1" -- 7 aborted budget_deferred: resume after 2026-12-06 06:00 UTC
bwant "B6 (AC3, AC5) a verdict carrying budget_deferred ⇒ no record call, no line" \
  '## Phase 7: RESULT — aborted budget_deferred: resume after 2026-12-06 06:00 UTC' '' ''
brun 0 "$SID_VAR=sess-1" -- 7 saved .supervisor/jobs/pending/x-budget_deferred.md
bwant "B6b (AC3) a saved path merely containing budget_deferred still records" \
  '## Phase 7: RESULT — saved .supervisor/jobs/pending/x-budget_deferred.md' \
  'budget record --kind launch-pad --repo acme/widgets --session sess-1 --ok true'
brun 0 "$CK_VAR=" "$SID_VAR=sess-1" -- 7 saved
bwant "B7 (AC7) configured=no (no checkout set, no settings file) ⇒ no record call, no line" \
  '## Phase 7: RESULT — saved' '' ''
brun 0 "$SW_VAR=off" "$SID_VAR=sess-1" -- 7 saved
bwant "B8 (AC7) the kill switch ⇒ no record call, no line" '## Phase 7: RESULT — saved' '' ''
brun 2 "$SID_VAR=sess-1" -- 7 saved
bwant "B9 (AC7) CLI exit 2 ⇒ the ERROR line once on stderr; marker and exit 0 unchanged" '## Phase 7: RESULT — saved' \
  'budget record --kind launch-pad --repo acme/widgets --session sess-1 --ok true' \
  'budget record ERROR (exit 2): budget: bad --kind'
brun 7 "$SID_VAR=sess-1" -- 7 saved
bwant "B10 (AC7) CLI exit 7 ⇒ the failed line on stderr; marker and exit 0 unchanged" '## Phase 7: RESULT — saved' \
  'budget record --kind launch-pad --repo acme/widgets --session sess-1 --ok true' \
  'budget record failed (7): TypeError: boom'
brun 0 "$SID_VAR=agent-a1b2c3" -- 7 saved
bwant "B11 (AC1) a subagent transcript id is refused by record: no call, a refusal on stderr, marker and exit 0 unchanged" \
  '## Phase 7: RESULT — saved' '' 'launch-pad-phase: budget record refused (exit 2)'
brun 0 "$SID_VAR=sess-1" -- 6 saved .supervisor/jobs/pending/x.md
bwant "B12 only phase 7 records: phase 6's save line makes no call" \
  '## Phase 6: SAVE — saved .supervisor/jobs/pending/x.md' '' ''
# the project's run lock (automate-budget.sh RUNNING STEP): held by an /automate run, the Launch Pad is the
# --inline-phases /autonomous's, run in the coordinator's own session with no LOOMWRIGHT_RUN_ID
block() { LOOMWRIGHT_HOLDER_PID=$$ bash "$HERE/run-lock.sh" acquire --owner "$1" --session-id coord-1 --root "$BD/proj" >/dev/null 2>&1; }
bunlock() { rm -rf "$BD/proj/.supervisor/run.lock"; }
block automate:automate-2026-12-05-000000 || no "B13 setup: cannot take the run lock"
brun 0 "$SID_VAR=coord-1" -- 7 --files 5 saved .supervisor/jobs/pending/x.md
bwant "B13 (AC3, AC18) the run lock held by a live /automate run of this session (an --inline-phases Launch Pad, no run id) ⇒ no record call, no line" \
  "$SAVED" '' ''
brun 0 "$SID_VAR=sess-1" -- 7 saved
bwant "B13b (AC3) the same live /automate lock, another session (a standalone /launch-pad in a second terminal) ⇒ the record is made" \
  '## Phase 7: RESULT — saved' 'budget record --kind launch-pad --repo acme/widgets --session sess-1 --ok true'
brun 0 -- 7 saved
bwant "B13c (AC3) the same live /automate lock, no session id in the environment ⇒ the record is made (fail toward recording)" \
  '## Phase 7: RESULT — saved' 'budget record --kind launch-pad --repo acme/widgets --ok true'
bunlock; block autonomous || no "B14 setup: cannot take the run lock"
brun 0 "$SID_VAR=sess-1" -- 7 saved
bwant "B14 (AC3) a lock held by a standalone /autonomous is no /automate step ⇒ the record is made" '## Phase 7: RESULT — saved' \
  'budget record --kind launch-pad --repo acme/widgets --session sess-1 --ok true'
bunlock; bash -c 'exit 0' & BDEAD=$!; wait "$BDEAD"
mkdir -p "$BD/proj/.supervisor/run.lock"
printf 'pid\t%s\nowner\tautomate:automate-x\nsession_id\tcoord-1\nts\t%s\npid_source\tholder_env\n' "$BDEAD" "$(( $(date +%s) - 4000 ))" \
  > "$BD/proj/.supervisor/run.lock/meta"
brun 0 "$SID_VAR=sess-1" -- 7 saved
bwant "B15 (AC3) a stale /automate lock (dead holder, past the TTL) is no running step ⇒ the record is made" '## Phase 7: RESULT — saved' \
  'budget record --kind launch-pad --repo acme/widgets --session sess-1 --ok true'
bunlock
# B16 (PIN) — the LOOMWRIGHT_RUN_ID guard itself, not automate-budget.sh's own running-step rule: a copy of the script
# beside a call-logging stub automate-budget.sh (it answers outcome=recorded to every call), so only the script's own
# guard can keep the call from happening; the mutation control deletes that guard line in a second copy
BSTUB="$TMP/bstub"; mkdir -p "$BSTUB/ok" "$BSTUB/mut"
for bd in ok mut; do
  cat > "$BSTUB/$bd/automate-budget.sh" <<'STUB'
#!/usr/bin/env bash
printf '%s\n' "$*" >> "${LPP_STUB_LOG:?}"
echo outcome=recorded
STUB
done
cp "$SCRIPT" "$BSTUB/ok/launch-pad-phase.sh"
B16_GUARD='[ -z "${LOOMWRIGHT_RUN_ID:-}" ] || exit 0'
grep -vxF -- "$B16_GUARD" "$SCRIPT" > "$BSTUB/mut/launch-pad-phase.sh"
# bstub <dir> [VAR=value…] — phase 7 `saved` from that copy in the scratch project; sets BOUT and BSTUBLOG
bstub() {
  local d="$1"; shift
  : > "$BSTUB/stub.log"
  BOUT="$(cd "$BD/proj" && env -u "$SID_VAR" LPP_STUB_LOG="$BSTUB/stub.log" "$@" bash "$BSTUB/$d/launch-pad-phase.sh" 7 saved 2>/dev/null)"
  BSTUBLOG="$(cat "$BSTUB/stub.log")"
}
bstub ok
if [ "$BOUT" = '## Phase 7: RESULT — saved' ] && [ "$BSTUBLOG" = 'record --kind launch-pad --ok true' ]; then
  ok "B16 control: the copy beside the stub calls automate-budget.sh record once with no run id"
else no "B16 control — stdout [$BOUT] stub [$BSTUBLOG]"; fi
bstub ok LOOMWRIGHT_RUN_ID=automate-2026-12-05-000000
if [ "$BOUT" = '## Phase 7: RESULT — saved' ] && [ -z "$BSTUBLOG" ]; then
  ok "B16 (AC3, PIN) LOOMWRIGHT_RUN_ID set ⇒ automate-budget.sh is never invoked (the script's own guard, not the policy module's)"
else no "B16 LOOMWRIGHT_RUN_ID — automate-budget.sh was invoked [$BSTUBLOG]"; fi
if cmp -s "$BSTUB/mut/launch-pad-phase.sh" "$SCRIPT"; then no "B16 MUTATION CONTROL — the guard line was not found, mutant not built"
else
  bstub mut LOOMWRIGHT_RUN_ID=automate-2026-12-05-000000
  if [ -n "$BSTUBLOG" ]; then ok "B16 MUTATION CONTROL: the LOOMWRIGHT_RUN_ID guard deleted ⇒ automate-budget.sh is invoked — the pin goes red"
  else no "B16 MUTATION CONTROL — deleting the guard went unnoticed"; fi
fi

echo "K. mutation controls"
mutant() {
  local name="$1" expr="$2" m="$TMP/mut-$1.sh"
  sed -E "$expr" "$SCRIPT" > "$m"
  if cmp -s "$m" "$SCRIPT"; then no "K $name — sed changed nothing"; return 1; fi
  printf '%s' "$m"
}
for spec in \
  'drop-row|/^2\.5\|FEASIBILITY$/d' \
  'print-unknown|/^  printf .launch-pad-phase: unknown phase/,/^  exit 2$/s/^  exit 2$/  :/' \
  'separator|s/^printf .## Phase %s: %s — %s\\n.*/printf "## Phase %s: %s - %s\\n" "$phase" "$name" "$verdict"/'; do
  name="${spec%%|*}"; expr="${spec#*|}"
  m="$(mutant "$name" "$expr")" || continue
  saved_pass=$pass; saved_fail=$fail
  mout="$(run_table "$m")"
  pass=$saved_pass; fail=$saved_fail
  reds="$(printf '%s\n' "$mout" | grep -c '  FAIL: ' || true)"
  if [ "${reds:-0}" -ge 1 ]; then ok "K $name — mutant turns $reds case(s) red"; else no "K $name — mutant SURVIVED the table"; fi
done

echo "RESULT: $pass passed, $fail failed"
[ "$fail" -eq 0 ]
