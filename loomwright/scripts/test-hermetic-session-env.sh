#!/usr/bin/env bash
# test-hermetic-session-env.sh — a self-test gives the same verdict inside a Loomwright session as outside one.
#
# WHY: Loomwright Studio starts every Loomwright session with the host switch on (capabilities.json
# `host_switch`: LOOMWRIGHT_HOST_MODE=1 + LOOMWRIGHT_HOST_STATE_DIR), and the plugin's own launchers put more
# routing state into the sessions they spawn (a lane's run id, claim holder, phase dir, ...). A `ci-local` run
# from such a session's Bash inherited all of it, so the hook helpers under test wrote to the host state dir
# while the tests asserted on `<fixture>/.supervisor/`. Run automate-2026-12-09-005520's wave 2 build failed
# locally with 32 red self-tests while GitHub CI was green on the same commits. hermetic-test-env.sh now unsets
# that session environment (its layer (a2)); every test sources it first and run-self-tests.sh sources it for
# its workers, so a test that needs host mode sets the switch itself, after the source line.
#
# Cases:
#   (R)  the regression: test-agent-identity.sh (host-mode-sensitive: its hook writes to the host state dir
#        under the switch) run with the switch EXPORTED by the caller passes, and writes nothing into the
#        caller's host state dir.
#   (M)  mutation control: the same run against a copy whose helper lacks layer (a2) fails — so (R) detects.
#   (W)  the runner layer: run-self-tests.sh, run with the session env exported, hands its workers none of it
#        (a fixture test that does NOT source the helper itself sees none of the variables).
#   (S)  the list is complete: every LOOMWRIGHT_* variable the host contract or a plugin launcher puts into a
#        session's environment is read mechanically from its source and must be unset by sourcing the helper.
#        A new launcher variable fails here until the helper scrubs it.
. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/hermetic-test-env.sh"
set -uo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
HELPER="$HERE/hermetic-test-env.sh"
pass=0; fail=0
ok() { echo "  ok: $1"; pass=$((pass+1)); }
no() { echo "  FAIL: $1"; fail=$((fail+1)); }

command -v jq >/dev/null 2>&1 || { echo "test-hermetic-session-env: FATAL jq is required" >&2; exit 1; }

T="$(mktemp -d "${TMPDIR:-/tmp}/test-hermetic-session-env.XXXXXX")" || { echo "mktemp failed" >&2; exit 1; }
trap 'rm -rf "$T"' EXIT
HS="$T/host-state"; mkdir -p "$HS"

# in_session <cmd...> — run <cmd> with the environment a Studio-hosted session's Bash hands its children:
# the host switch on, a valid host state dir outside every checkout, and a lane's routing variables.
in_session() {
  env LOOMWRIGHT_HOST_MODE=1 LOOMWRIGHT_HOST_STATE_DIR="$HS" \
    LOOMWRIGHT_UNATTENDED=automate LOOMWRIGHT_RUN_ID=automate-2099-01-01-000000 LOOMWRIGHT_LANE_RUN_KIND=lane \
    LOOMWRIGHT_CLAIM_HOLDER=probe-holder LOOMWRIGHT_PHASE_DIR="$T/phase" LOOMWRIGHT_RUN_LOCK_SESSION_ID=probe-session \
    "$@"
}
empty_dir() { [ -z "$(find "$1" -mindepth 1 -print 2>/dev/null | head -n 1)" ]; }

echo "== (R) a host-mode-sensitive test passes with the host switch exported by its caller =="
in_session bash "$HERE/test-agent-identity.sh" > "$T/r.out" 2>&1; rc=$?
[ "$rc" -eq 0 ] && grep -q 'fail=0' "$T/r.out" \
  && ok "(R) test-agent-identity.sh exits 0 with LOOMWRIGHT_HOST_MODE=1 + LOOMWRIGHT_HOST_STATE_DIR exported" \
  || no "(R) rc=$rc: $(grep -E 'FAIL|RESULT' "$T/r.out" | head -5)"
empty_dir "$HS" \
  && ok "(R) and nothing was written into the caller's host state dir" \
  || no "(R) the caller's host state dir was written: $(find "$HS" -mindepth 1 | head -3)"

echo "== (M) mutation control: without layer (a2) the same run fails =="
M="$T/mut"
cp -R "$HERE" "$M"
sed '/^# >>> session-env-scrub/,/^# <<< session-env-scrub/d' "$HELPER" > "$M/hermetic-test-env.sh"
if [ "$(grep -c 'session-env-scrub' "$HELPER")" -eq 2 ] && ! grep -q 'session-env-scrub' "$M/hermetic-test-env.sh" \
   && bash -n "$M/hermetic-test-env.sh"; then
  ok "(M) the mutant is the helper minus exactly the fenced layer (a2), and parses"
else
  no "(M) the layer (a2) fence did not match exactly once in $HELPER — the mutant proves nothing"
fi
rm -rf "$HS"; mkdir -p "$HS"
in_session bash "$M/test-agent-identity.sh" > "$T/m.out" 2>&1; rc=$?
[ "$rc" -ne 0 ] && ! empty_dir "$HS" \
  && ok "(M) the mutant's run fails (rc=$rc) and writes into the host state dir — (R) is a real detector" \
  || no "(M) the mutant's run did not fail (rc=$rc) or wrote nothing to the host state dir — (R) cannot tell the fix apart"
rm -rf "$HS"; mkdir -p "$HS"

echo "== (W) run-self-tests.sh hands its workers none of the session environment =="
W="$T/fake-repo"
mkdir -p "$W/loomwright/scripts"
cp "$HERE/run-self-tests.sh" "$HERE/hermetic-test-env.sh" "$HERE/ci-slot.sh" "$W/loomwright/scripts/"
git init -q "$W"   # machine admission needs a repo
# The fixture deliberately does NOT source the helper: what it sees is what the runner handed it.
cat > "$W/loomwright/scripts/test-sees-env.sh" <<'EOF'
env | grep -E '^LOOMWRIGHT_(HOST_MODE|HOST_STATE_DIR|UNATTENDED|RUN_ID|LANE_RUN_KIND|CLAIM_HOLDER|PHASE_DIR|RUN_LOCK_SESSION_ID)=' && exit 1
exit 0
EOF
( export XDG_STATE_HOME="$T/state" LOOMWRIGHT_MACHINE_STATE_DIR="$T/machine" LOOMWRIGHT_MACHINE_LOAD_CMD="$T/load.sh"
  unset LOOMWRIGHT_CI_SLOTS LOOMWRIGHT_CI_CPUS SELF_TEST_SLOT_WAIT
  printf 'echo "load1=1.00"; echo "state=ok"\n' > "$T/load.sh"
  cd / && in_session env GITHUB_ACTIONS= bash "$W/loomwright/scripts/run-self-tests.sh" ) > "$T/w.out" 2>&1; rc=$?
[ "$rc" -eq 0 ] && grep -q 'test-sees-env.sh' "$T/w.out" \
  && ok "(W) a worker that does not source the helper sees no session variable (runner exit 0)" \
  || no "(W) rc=$rc: $(tail -15 "$T/w.out")"

echo "== (S) every session variable the host contract or a launcher sets is scrubbed =="
# names_from <label> <file> <ERE line filter> — the LOOMWRIGHT_* names on <file>'s matching lines. A filter that
# matches nothing fails closed: a moved launcher must not turn this ratchet into a silent zero-name pass.
names=""
names_from() {
  local got
  got="$(grep -E "$3" "$2" 2>/dev/null | grep -oE 'LOOMWRIGHT_[A-Z][A-Z0-9_]*[A-Z0-9]' | sort -u)"
  if [ -z "$got" ]; then no "(S) $1: no LOOMWRIGHT_* variable read from $2 (filter /$3/) — the source moved; re-point this ratchet"; return; fi
  names="$names $got"
}
CAP="$HERE/../capabilities.json"
hs_env="$(jq -r '.host_switch.env // empty, .host_switch.state_dir_env // empty' "$CAP" 2>/dev/null | tr '\n' ' ')"
case "$hs_env" in
  *LOOMWRIGHT_*' '*LOOMWRIGHT_*) names="$names $hs_env" ;;
  *) no "(S) capabilities.json host_switch: expected env + state_dir_env, got '$hs_env'" ;;
esac
names_from "lane spawn"  "$HERE/automate-lanes.d/launch.sh"   'envu|_lane-run|claude "\$\{flags'
names_from "phase spawn" "$HERE/automate-lanes.d/phase.sh"    'envu|_lane-run|claude "\$\{flags'
names_from "auto-resume coordinator spawn" "$HERE/automate-auto-resume.sh" '^[[:space:]]*(exec env |LOOMWRIGHT_[A-Z_]+=)'
names_from "drain runner spawn" "$HERE/dispatch-pr-review.sh" 'export LOOMWRIGHT_|env LOOMWRIGHT_[A-Z_]+='
names_from "postmortem runner spawn" "$HERE/dispatch-pr-postmortem.sh" 'env LOOMWRIGHT_[A-Z_]+='
names="$(printf '%s\n' $names | sort -u)"
n=0; missed=""
for v in $names; do
  n=$((n + 1))
  # shellcheck disable=SC1090
  still="$(env "$v=probe-value" bash -c '. "$1" >/dev/null 2>&1; [ -n "${!2+x}" ] && printf set' _ "$HELPER" "$v")"
  [ -z "$still" ] || missed="$missed $v"
done
[ "$n" -ge 10 ] && [ -z "$missed" ] \
  && ok "(S) all $n session variables are unset by sourcing the helper" \
  || no "(S) $n variables read; still set after sourcing the helper:${missed:- (none — but fewer than 10 read)}"

echo
echo "RESULT  pass=$pass fail=$fail"
[ "$fail" -eq 0 ]
