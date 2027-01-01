#!/usr/bin/env bash
# test-run-self-tests.sh — self-test for run-self-tests.sh, the concurrent runner behind CI's
# "Run full deterministic self-test suite" step. Every arm drives the runner against FIXTURE tests
# in a mktemp dir, never the real suite (the real suite includes this file). Exit 0 = all pass,
# 1 = any failure (auto-registered by the runner's own test-*.sh glob).
#
# Arms:
#   (P)  all fixtures pass                         → exit 0, "all N self-tests passed"
#   (F)  one fixture fails among passes            → exit 1, the FAIL banner names it, its output is
#                                                    printed, and a test AFTER it in the list still
#                                                    ran (a red test must not hide the rest)
#   (K)  a fixture kills its own worker            → exit 1 (a missing result is a failure, never a pass)
#   (C)  concurrency is real: A waits for a file B writes → passes 2-way;
#        MUTATION CONTROL: the same pair 1-way     → exit 1 (A runs alone and times out) — proves (C)
#                                                    can tell a parallel runner from a serial one
#   (S)  a `# run-self-tests: serial` fixture runs AFTER the concurrent batch (it sees the file a
#        slow concurrent fixture writes last) → exit 0;
#        MUTATION CONTROL: the same fixture WITHOUT the marker runs alongside it → exit 1
#   (J)  SELF_TEST_JOBS not a positive integer     → exit 1
#   (G)  no-argument glob, in a fake repo layout   → runs flat test-*.sh AND adapters/*/test-*.sh;
#        an empty layout                           → exit 1, "matched nothing"
#   (G2) hermetic-test-env.sh missing beside the runner → exit 1, "refusing", no fixture test ran
#   (G3) the helper present but mktemp failing everywhere (it leaves HERMETIC_SHIM_DIR empty)
#                                                  → exit 1, "left no shim dir", no fixture test ran
#   (H)  egress-hermetic runner layer: a worker sees the helper's effect though the parent exported
#        LOOMWRIGHT_WEBHOOK_URL
#   (T)  a fixture that never exits (with a background child) under SELF_TEST_TIMEOUT=2
#                                                  → exit 1, TIMEOUT banner, stderr names the test
#                                                    and prints its process tree, the child is
#                                                    killed, and a passing fixture still passes;
#        MUTATION CONTROL: a slow fixture that FINISHES inside the limit → exit 0 (no false timeout)
#   (TG) a timed-out fixture that leaves a DOUBLE-FORKED child (`( nohup sleep 300 & … )`, re-parented
#        outside the test's ppid tree, so the descendant walk cannot see it) under SELF_TEST_TIMEOUT=2
#                                                  → exit 1, TIMEOUT banner, and the child is dead (the
#                                                    watchdog signalled the test's own process group);
#        MUTATION CONTROL: a runner copy with its `set -m` line deleted → the child SURVIVES, while the
#        mutant runner still exits 1 normally with the TIMEOUT banner (not killed by a signal: the
#        group guard never signalled the runner's own group); the survivor is killed afterwards
#   (TF) a TERM delivered to a running worker is relayed to its test's process group: the test and its
#        double-forked child are gone, and the worker still records a verdict (FAIL exit 143);
#        MUTATION CONTROL: a runner copy without the worker's forwarding traps → the group survives
#   (TL) the load-adjusted budget (fixture load reader: load per CPU 3.00): a 4 s test under
#        SELF_TEST_TIMEOUT=2 passes with the default stretch (4 wall s = 1.33 budget s);
#        MUTATION CONTROL: the same test with SELF_TEST_TIMEOUT_STRETCH=1 times out (exit 124);
#        a never-exiting test under the same load still times out, no earlier than 2 x 3 wall s and
#        well before that doubled (the stretch is capped: a hang is never hidden), its report naming
#        the load-adjusted budget and the peak factor; an unreadable load reading is the strict
#        side (the 4 s test times out); SELF_TEST_TIMEOUT_STRETCH / SELF_TEST_LOAD_SAMPLE_S not a
#        positive integer ⇒ exit 1
#   (TJ) SELF_TEST_TIMEOUT not a positive integer  → exit 1
#   (W)  wiring: ci.yml's self-test step invokes run-self-tests.sh, and the ci job is capped
#        with timeout-minutes, and the suite step sets SELF_TEST_TIMEOUT_STRETCH: 1
#   (AD) machine admission through ci-slot.sh (12 CPUs, 2 slots ⇒ 6 jobs a suite): with two live
#        6-job holders in two OTHER repos, a bare runner gives up after SELF_TEST_SLOT_WAIT=1
#        (exit 1, nothing ran); with a longer wait it is queued ("held for load: committed") and
#        runs nothing until a holder releases, then passes with the slot's job share; under a live
#        parent holder of its own pool (N=1, load overloaded — ci-local.sh's shape) it FOLDS: runs
#        at once, adds no slot or machine record.
#        MUTATION CONTROL: the admission call replaced by a fake grant ⇒ the wait check fails.
#   (AD2) ci-slot.sh missing beside the runner → exit 1, "refusing", no fixture test ran
#   (FS) iq02 T05: a red test is STREAMED — `run-self-tests: FAIL (exit <rc>, <secs>s): <test>` is in
#        the output while a slow green test is still running (it waits, bounded, for that line) and
#        precedes its PASS line; the end-of-run banner + summary are unchanged;
#        MUTATION CONTROL: a runner copy without the streamed line ⇒ the slow test never sees it
#   (SH) iq02 T08 --shard K/N / --list: in a fake layout and on the REAL suite, the union of shards
#        1..N equals --list with no duplicate (N = 1..4); a test absent from the weights file is still
#        scheduled; malformed K/N, a bare --shard and --shard with test arguments ⇒ exit 1; more shards
#        than tests ⇒ an empty shard exits 0; SELF_TEST_MANIFEST names every selected test with its rc
#        (a red one too); MUTATION CONTROL: a split that drops one test breaks the union check
#   (AG) iq02 T08: the REAL ci.yml `ci` job's inline aggregation block, extracted and run against
#        manifests built from the real shards: all green ⇒ 0; a dropped manifest, a test no shard
#        ran, a test run twice (named once — never also as outside the suite), a test outside the
#        suite, a non-zero rc, a failed or skipped needed job ⇒ exit 1, each named; a frame-only change
#        passes on the early tests alone, and no other change does
#   (FR) the scope job's decision, extracted and run: only frame/ (and its own marketplace entry) ⇒ the
#        short run; anything mixed, unreadable or empty ⇒ everything
#   (EM) `# run-self-tests: early`: --select-marked early prints the marked subset in input order and
#        runs nothing; in a default run the marker is inert (the test stays concurrent); a test
#        marked both early and serial ⇒ exit 1, named (default run and --select-marked)
#   (LT) the plugin root the tests share must not change during a run (a fixture plugin root): a test that
#        adds a file there and removes it again ⇒ exit 1 under SELF_TEST_LIVE_TREE=fail, naming the folder
#        and that test; GITHUB_ACTIONS=true alone ⇒ the same; `warn` ⇒ exit 0 with the same report; a test
#        that writes only its own temp dir ⇒ exit 0, no report; any other value ⇒ exit 1;
#        MUTATION CONTROL: a runner copy without the worker's find ⇒ the writer goes unseen
#
# Admission sandbox: every runner call here takes its ci-slot.sh slot from a sandboxed pool and
# machine list, with a fixture load reader, so neither a real holder nor a loaded machine holds it.
. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/hermetic-test-env.sh"
set -uo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
. "$HERE/wait-lib.sh"   # bounded condition waits (iq02 T07)
RUNNER="$HERE/run-self-tests.sh"
REPO_ROOT="$(cd "$HERE/../.." && pwd)"
CI_YML="$REPO_ROOT/.github/workflows/ci.yml"

pass=0; fail=0
ok() { echo "  ok: $1"; pass=$((pass+1)); }
no() { echo "  FAIL: $1"; fail=$((fail+1)); }

T="$(mktemp -d "${TMPDIR:-/tmp}/test-run-self-tests.XXXXXX")" || { echo "mktemp failed" >&2; exit 1; }
trap 'rm -rf "$T"' EXIT
export XDG_STATE_HOME="$T/state" LOOMWRIGHT_MACHINE_STATE_DIR="$T/machine" LOOMWRIGHT_MACHINE_LOAD_CMD="$T/load.sh"
export LOOMWRIGHT_CI_SLOT_POLL=0.2 LOOMWRIGHT_MACHINE_LOAD_RECHECK=1
# The watchdog knobs come from each leg, never from the caller: CI's suite step exports
# SELF_TEST_TIMEOUT_STRETCH=1, which every nested run here inherited, so the (TL) legs that need the
# default stretch ran unstretched and failed on CI only.
unset SELF_TEST_TIMEOUT SELF_TEST_TIMEOUT_STRETCH SELF_TEST_LOAD_SAMPLE_S
unset LOOMWRIGHT_CI_SLOTS LOOMWRIGHT_CI_CPUS SELF_TEST_SLOT_WAIT
cat > "$T/load.sh" <<'EOF'
echo "load1=1.00"; echo "state=$(cat "$(dirname "$0")/load.state" 2>/dev/null || echo ok)"
EOF

# run <outfile> <runner args...> — runs the runner with GitHub grouping OFF, returns its exit code
run() {
  local o="$1"; shift
  GITHUB_ACTIONS= bash "$RUNNER" "$@" > "$o" 2>&1
}

cat > "$T/pass1.sh" <<'EOF'
echo "pass1 says hi"
EOF
cat > "$T/pass2.sh" <<'EOF'
echo ran > "$(dirname "$0")/pass2.ran"
EOF
cat > "$T/fail.sh" <<'EOF'
echo "fail-marker-output"
exit 3
EOF
cat > "$T/killer.sh" <<'EOF'
kill -9 "$PPID"
sleep 5
EOF
# rendezvous: A waits (bounded) for the file B writes. Serially A runs first and times out.
cat > "$T/rv-a.sh" <<'EOF'
d="$(dirname "$0")"; n=0
while [ ! -f "$d/rv.flag" ]; do sleep 0.1; n=$((n+1)); [ "$n" -ge 50 ] && { echo "rendezvous timed out"; exit 1; }; done
rm -f "$d/rv.flag"
EOF
cat > "$T/rv-b.sh" <<'EOF'
touch "$(dirname "$0")/rv.flag"
EOF

echo "== (P) all pass =="
run "$T/p.out" "$T/pass1.sh" "$T/pass2.sh"; rc=$?
[ "$rc" -eq 0 ] && grep -q "all 2 self-tests passed" "$T/p.out" \
  && ok "(P) two passing fixtures → exit 0 and the pass summary" \
  || no "(P) rc=$rc: $(cat "$T/p.out")"

echo "== (F) a failure is reported, and does not hide later tests =="
rm -f "$T/pass2.ran"
SELF_TEST_JOBS=1 run "$T/f.out" "$T/pass1.sh" "$T/fail.sh" "$T/pass2.sh"; rc=$?
[ "$rc" -eq 1 ] && ok "(F) exit 1 when one fixture fails" || no "(F) expected exit 1, got $rc"
grep -q "FAIL (exit 3): $T/fail.sh" "$T/f.out" && ok "(F) the FAIL banner names the failing test and its exit code" \
  || no "(F) no FAIL banner for fail.sh: $(cat "$T/f.out")"
grep -q "fail-marker-output" "$T/f.out" && ok "(F) the failing test's own output is printed" \
  || no "(F) failing test's output missing"
[ -f "$T/pass2.ran" ] && ok "(F) the test listed AFTER the failure still ran (serial set -e loop hid these)" \
  || no "(F) pass2.sh never ran after the failure"

echo "== (K) a worker that dies leaves no result → failure =="
run "$T/k.out" "$T/killer.sh" "$T/pass1.sh"; rc=$?
[ "$rc" -eq 1 ] && ok "(K) a killed worker fails the run (exit 1), never counted as a pass" \
  || no "(K) expected exit 1, got $rc: $(cat "$T/k.out")"

echo "== (C) concurrency is real, with a serial mutation control =="
rm -f "$T/rv.flag"
SELF_TEST_JOBS=2 run "$T/c.out" "$T/rv-a.sh" "$T/rv-b.sh"; rc=$?
[ "$rc" -eq 0 ] && ok "(C) 2-way: A and B overlap, the rendezvous completes" \
  || no "(C) 2-way rendezvous failed (rc=$rc): $(cat "$T/c.out")"
rm -f "$T/rv.flag"
SELF_TEST_JOBS=1 run "$T/c1.out" "$T/rv-a.sh" "$T/rv-b.sh"; rc=$?
rm -f "$T/rv.flag"
[ "$rc" -eq 1 ] && grep -q "rendezvous timed out" "$T/c1.out" \
  && ok "(C) MUTATION CONTROL: 1-way, the same pair deadlocks and fails — (C) distinguishes parallel from serial" \
  || no "(C) MUTATION CONTROL: 1-way expected exit 1 + timeout, got $rc"

echo "== (S) serial-marked tests run after the concurrent batch, with a mutation control =="
cat > "$T/slow-par.sh" <<'EOF'
sleep 1; touch "$(dirname "$0")/slow-par.done"
EOF
{ echo '# run-self-tests: serial'; echo '[ -f "$(dirname "$0")/slow-par.done" ] || { echo "ran before the concurrent batch finished"; exit 1; }'; } > "$T/ser.sh"
grep -v '^# run-self-tests: serial$' "$T/ser.sh" > "$T/ser-unmarked.sh"
rm -f "$T/slow-par.done"
SELF_TEST_JOBS=4 run "$T/s.out" "$T/ser.sh" "$T/slow-par.sh"; rc=$?
[ "$rc" -eq 0 ] && grep -q "1 concurrently (4 at a time), then 1 serially" "$T/s.out" \
  && ok "(S) the marked test ran alone AFTER the concurrent batch, though listed first" \
  || no "(S) rc=$rc: $(cat "$T/s.out")"
rm -f "$T/slow-par.done"
SELF_TEST_JOBS=4 run "$T/s2.out" "$T/ser-unmarked.sh" "$T/slow-par.sh"; rc=$?
[ "$rc" -eq 1 ] && grep -q "ran before the concurrent batch finished" "$T/s2.out" \
  && ok "(S) MUTATION CONTROL: without the marker the same test runs concurrently and fails — the marker is load-bearing" \
  || no "(S) MUTATION CONTROL: unmarked expected exit 1, got $rc"

echo "== (J) SELF_TEST_JOBS validation =="
for bad in abc 0 -2; do
  SELF_TEST_JOBS="$bad" run "$T/j.out" "$T/pass1.sh"; rc=$?
  [ "$rc" -eq 1 ] && ok "(J) SELF_TEST_JOBS='$bad' refused (exit 1)" || no "(J) SELF_TEST_JOBS='$bad' → rc=$rc"
done

echo "== (G) no-argument glob covers flat AND adapter tests; empty fails closed =="
G="$T/fake-repo"
mkdir -p "$G/loomwright/scripts/adapters/tool"
cp "$RUNNER" "$G/loomwright/scripts/run-self-tests.sh"
cp "$HERE/hermetic-test-env.sh" "$G/loomwright/scripts/hermetic-test-env.sh"
cp "$HERE/ci-slot.sh" "$G/loomwright/scripts/ci-slot.sh"; git init -q "$G"   # machine admission needs both
printf 'echo flat > "%s/flat.ran"\n' "$T" > "$G/loomwright/scripts/test-flat.sh"
printf 'echo adapter > "%s/adapter.ran"\n' "$T" > "$G/loomwright/scripts/adapters/tool/test-adapter.sh"
( cd / && GITHUB_ACTIONS= bash "$G/loomwright/scripts/run-self-tests.sh" > "$T/g.out" 2>&1 ); rc=$?
[ "$rc" -eq 0 ] && [ -f "$T/flat.ran" ] && [ -f "$T/adapter.ran" ] \
  && ok "(G) no args, run from an unrelated cwd: both the flat and the adapters/*/ test ran" \
  || no "(G) rc=$rc flat=$([ -f "$T/flat.ran" ] && echo y) adapter=$([ -f "$T/adapter.ran" ] && echo y): $(cat "$T/g.out")"
E="$T/empty-repo"
mkdir -p "$E/loomwright/scripts"
cp "$RUNNER" "$E/loomwright/scripts/run-self-tests.sh"
cp "$HERE/hermetic-test-env.sh" "$E/loomwright/scripts/hermetic-test-env.sh"
GITHUB_ACTIONS= bash "$E/loomwright/scripts/run-self-tests.sh" > "$T/e.out" 2>&1; rc=$?
[ "$rc" -eq 1 ] && grep -q "matched nothing" "$T/e.out" \
  && ok "(G) an empty layout fails LOUDLY (exit 1, 'matched nothing') — never green on zero tests" \
  || no "(G) empty layout: rc=$rc $(cat "$T/e.out")"

echo "== (G2) helper missing: the runner refuses to run un-hermetic =="
G2="$T/no-helper-repo"
mkdir -p "$G2/loomwright/scripts"
cp "$RUNNER" "$G2/loomwright/scripts/run-self-tests.sh"
printf 'echo ran > "%s/g2.ran"\n' "$T" > "$G2/loomwright/scripts/test-g2.sh"
[ ! -e "$G2/loomwright/scripts/hermetic-test-env.sh" ] || no "(G2) precondition: the fixture must NOT carry the helper"
GITHUB_ACTIONS= bash "$G2/loomwright/scripts/run-self-tests.sh" > "$T/g2.out" 2>&1; rc=$?
[ "$rc" -eq 1 ] && grep -q "refusing to run the suite without the egress-hermetic layer" "$T/g2.out" && [ ! -f "$T/g2.ran" ] \
  && ok "(G2) no hermetic-test-env.sh beside the runner → exit 1, 'refusing', and the fixture test never ran" \
  || no "(G2) rc=$rc ran=$([ -f "$T/g2.ran" ] && echo y || echo n): $(cat "$T/g2.out")"

echo "== (G3) helper present but no shim dir (mktemp fails everywhere): the runner fails closed =="
# A failing `mktemp` shadows the real one, and this test's own shim dir is stripped from the
# environment so the helper cannot reuse it — both of its mktemp attempts fail and it leaves
# HERMETIC_SHIM_DIR empty (it only warns; it never exits). The runner must refuse, not run bare.
G3="$T/no-shim-repo"
mkdir -p "$G3/loomwright/scripts" "$T/g3-bin"
cp "$RUNNER" "$G3/loomwright/scripts/run-self-tests.sh"
cp "$HERE/hermetic-test-env.sh" "$G3/loomwright/scripts/hermetic-test-env.sh"
printf 'echo ran > "%s/g3.ran"\n' "$T" > "$G3/loomwright/scripts/test-g3.sh"
printf '#!/bin/sh\nexit 1\n' > "$T/g3-bin/mktemp"; chmod +x "$T/g3-bin/mktemp"
( PATH="$T/g3-bin:$(hermetic_path_without_shims)"
  unset HERMETIC_SHIM_DIR HERMETIC_EGRESS_LOG HERMETIC_TEST_ENV
  GITHUB_ACTIONS= bash "$G3/loomwright/scripts/run-self-tests.sh" > "$T/g3.out" 2>&1 ); rc=$?
[ "$rc" -eq 1 ] && grep -q "left no shim dir" "$T/g3.out" && grep -q "WARNING: mktemp failed" "$T/g3.out" && [ ! -f "$T/g3.ran" ] \
  && ok "(G3) helper warned (mktemp failed twice) → runner exit 1, 'left no shim dir', fixture test never ran" \
  || no "(G3) rc=$rc ran=$([ -f "$T/g3.ran" ] && echo y || echo n): $(cat "$T/g3.out")"

echo "== (H) egress-hermetic runner layer: workers see the helper's effect even when the parent exports the egress env =="
# The fixture test deliberately does NOT source the helper, so what it observes is the RUNNER's layer.
# The parent is re-dangered first: this test's own helper state is stripped (shim dir off PATH,
# markers unset) and LOOMWRIGHT_WEBHOOK_URL is exported, exactly like an owner's terminal.
cat > "$T/hermetic-probe.sh" <<'EOF'
printf '%s|%s|%s|%s\n' "${HERMETIC_TEST_ENV:-unset}" "${LOOMWRIGHT_WEBHOOK_URL:-unset}" \
  "${LOOMWRIGHT_DESKTOP_NOTIFICATIONS:-unset}" "$(command -v osascript 2>/dev/null)" > "$(dirname "$0")/hermetic-probe.seen"
EOF
( PATH="$(hermetic_path_without_shims)"
  unset HERMETIC_TEST_ENV HERMETIC_SHIM_DIR HERMETIC_EGRESS_LOG LOOMWRIGHT_DESKTOP_NOTIFICATIONS
  export LOOMWRIGHT_WEBHOOK_URL="http://127.0.0.1:9/parent-exported"
  [ "${LOOMWRIGHT_WEBHOOK_URL:-}" = "http://127.0.0.1:9/parent-exported" ] && [ -z "${HERMETIC_TEST_ENV:-}" ] \
    && echo "parent-dangered" > "$T/hermetic-parent.state"
  run "$T/h.out" "$T/hermetic-probe.sh" ); rc=$?
seen="$(cat "$T/hermetic-probe.seen" 2>/dev/null || true)"
IFS='|' read -r h_marker h_url h_desk h_osa <<<"$seen"
if [ "$rc" -eq 0 ] && [ -f "$T/hermetic-parent.state" ] && [ "$h_marker" = "1" ] && [ "$h_url" = "unset" ] \
   && [ "$h_desk" = "0" ] && [ -n "$h_osa" ] && [ -f "$(dirname "$h_osa")/.hermetic-shim-dir" ]; then
  ok "(H) worker saw HERMETIC_TEST_ENV=1, LOOMWRIGHT_WEBHOOK_URL unset, notifications=0, osascript -> a hermetic stub, though the parent exported the URL"
else
  no "(H) runner layer missing: rc=$rc parent=$(cat "$T/hermetic-parent.state" 2>/dev/null) seen='$seen' $(cat "$T/h.out")"
fi

echo "== (T) per-test watchdog: a test that never exits is killed and named =="
# The hung fixture mimics the CI hang's footprint: a background python-like child plus a
# foreground wait that never returns. Its pid file lets us prove the child was killed too.
cat > "$T/hang.sh" <<'EOF'
d="$(dirname "$0")"
sleep 300 & echo $! > "$d/hang-child.pid"
echo "hang-marker-before-wait"
sleep 300
EOF
cat > "$T/slow-ok.sh" <<'EOF'
sleep 1; echo done
EOF
rm -f "$T/hang-child.pid"
t0=$(date +%s)
SELF_TEST_TIMEOUT=2 run "$T/t.out" "$T/hang.sh" "$T/pass1.sh"; rc=$?
el=$(( $(date +%s) - t0 ))
[ "$rc" -eq 1 ] && ok "(T) a never-exiting test fails the run (exit 1)" || no "(T) expected exit 1, got $rc: $(cat "$T/t.out")"
[ "$el" -lt 30 ] && ok "(T) the run ended in ${el}s (limit 2s + kill grace) instead of waiting on the hung test" || no "(T) run took ${el}s"
grep -q "FAIL (exit 124 — TIMEOUT after 2s): $T/hang.sh" "$T/t.out" && ok "(T) the FAIL banner says TIMEOUT and names the test" \
  || no "(T) no TIMEOUT banner: $(cat "$T/t.out")"
grep -q "run-self-tests: TIMEOUT after 2s: $T/hang.sh" "$T/t.out" && grep -q "sleep 300" "$T/t.out" \
  && ok "(T) the live stderr report names the test and lists its process tree (the hung 'sleep 300')" \
  || no "(T) live report missing test name or process tree: $(cat "$T/t.out")"
grep -q "hang-marker-before-wait" "$T/t.out" && ok "(T) the hung test's own output tail is printed" || no "(T) output tail missing"
grep -q "PASS .* $T/pass1.sh" "$T/t.out" && ok "(T) the passing fixture alongside it still passed" || no "(T) pass1.sh not reported PASS"
cpid="$(cat "$T/hang-child.pid" 2>/dev/null || true)"
if [ -n "$cpid" ] && ! kill -0 "$cpid" 2>/dev/null; then ok "(T) the hung test's background child was killed with it"
else no "(T) background child ${cpid:-<no pid>} survived the watchdog"; kill "$cpid" 2>/dev/null; fi
SELF_TEST_TIMEOUT=5 run "$T/t2.out" "$T/slow-ok.sh"; rc=$?
[ "$rc" -eq 0 ] && ! grep -q TIMEOUT "$T/t2.out" \
  && ok "(T) MUTATION CONTROL: a 1s test under a 5s limit passes — the watchdog fires only on a real overrun" \
  || no "(T) MUTATION CONTROL: slow-but-finishing test rc=$rc: $(cat "$T/t2.out")"

# proc_alive PID — a live, non-zombie process (a killed orphan stays a zombie until its new parent
# reaps it, and `kill -0` still succeeds on a zombie). group_live PGID — any live member of the group.
proc_alive() {
  local s; s="$(ps -o stat= -p "$1" 2>/dev/null | tr -d '[:space:]')"
  case "$s" in ''|Z*) return 1 ;; esac
}
proc_dead() { ! proc_alive "$1"; }
group_live() { ps -A -o pgid= -o stat= 2>/dev/null | awk -v g="$1" '$1 == g && $2 !~ /^Z/ { f = 1 } END { exit !f }'; }
group_gone() { ! group_live "$1"; }
# mutant_dir DIR — a flat git dir holding the helpers a runner copy needs beside it (as (FS) does).
mutant_dir() { rm -rf "$1"; mkdir -p "$1"; git init -q "$1"; cp "$HERE/hermetic-test-env.sh" "$HERE/ci-slot.sh" "$HERE/machine-load.sh" "$1/" 2>/dev/null; }

echo "== (TG) the watchdog stops a timed-out test's whole process group: a double-forked child dies =="
# The subshell exits at once, so the nohup'd sleep is re-parented (pid 1 or a subreaper) — outside
# the test's ppid tree, where the descendant walk cannot reach it. The fixture records its own pid
# and the child's new ppid, so the leg can prove the child really left the tree.
cat > "$T/dfork.sh" <<'EOF'
d="$(dirname "$0")"
( nohup sleep 300 > /dev/null 2>&1 < /dev/null & echo $! > "$d/dfork-child.pid" )
printf '%s %s\n' "$$" "$(ps -o ppid= -p "$(cat "$d/dfork-child.pid")" | tr -d '[:space:]')" > "$d/dfork-lineage"
echo "dfork-marker-before-wait"
sleep 300
EOF
# dfork_run RUNNER OUT — dfork.sh under SELF_TEST_TIMEOUT=2; sets DF_RC, DF_CPID (the double-forked
# child) and DF_TPID / DF_PPID (the test's pid, the child's parent after the double fork).
dfork_run() {
  rm -f "$T/dfork-child.pid" "$T/dfork-lineage"
  SELF_TEST_TIMEOUT=2 GITHUB_ACTIONS= bash "$1" "$T/dfork.sh" > "$2" 2>&1; DF_RC=$?
  DF_CPID="$(cat "$T/dfork-child.pid" 2>/dev/null)"
  read -r DF_TPID DF_PPID < "$T/dfork-lineage" 2>/dev/null || { DF_TPID=""; DF_PPID=""; }
}
dfork_run "$RUNNER" "$T/tg.out"
if [ -n "$DF_CPID" ] && [ -n "$DF_TPID" ] && [ -n "$DF_PPID" ] && [ "$DF_PPID" != "$DF_TPID" ]; then
  ok "(TG) precondition: the child $DF_CPID was re-parented to $DF_PPID, outside the test's ($DF_TPID) ppid tree"
else no "(TG) precondition: child=${DF_CPID:-?} test=${DF_TPID:-?} child's ppid=${DF_PPID:-?} — not a double-forked child"; fi
[ "$DF_RC" -eq 1 ] && grep -q "FAIL (exit 124 — TIMEOUT after 2s): $T/dfork.sh" "$T/tg.out" \
  && ok "(TG) the timed-out test fails the run (exit 1) with the TIMEOUT banner" \
  || no "(TG) rc=$DF_RC: $(cat "$T/tg.out")"
if [ -n "$DF_CPID" ] && wait_for_cmd 10 proc_dead "$DF_CPID"; then
  ok "(TG) the double-forked child is dead once the runner finishes (the test's process group was signalled)"
else no "(TG) double-forked child ${DF_CPID:-<no pid>} survived the watchdog"; [ -n "$DF_CPID" ] && kill -KILL "$DF_CPID" 2>/dev/null; fi
# MUTATION CONTROL: the same leg against a runner copy with its `set -m` line deleted.
MG="$T/tg-mutant"; mutant_dir "$MG"
grep -v '^set -m$' "$RUNNER" > "$MG/run-self-tests.sh"
if [ -s "$MG/run-self-tests.sh" ] && bash -n "$MG/run-self-tests.sh" \
   && [ "$(diff "$RUNNER" "$MG/run-self-tests.sh" | grep -c '^<')" = 1 ] && ! grep -q '^set -m$' "$MG/run-self-tests.sh"; then
  dfork_run "$MG/run-self-tests.sh" "$T/tg-mut.out"
  if [ -n "$DF_CPID" ] && proc_alive "$DF_CPID"; then
    ok "(TG) MUTATION CONTROL: without \`set -m\` the double-forked child survives — (TG) can fail"
  else no "(TG) MUTATION CONTROL: without \`set -m\` the child ${DF_CPID:-<no pid>} still died — (TG) proves nothing"; fi
  [ "$DF_RC" -eq 1 ] && grep -q "FAIL (exit 124 — TIMEOUT after 2s): $T/dfork.sh" "$T/tg-mut.out" \
    && ok "(TG) MUTATION CONTROL: the mutant runner itself exited 1 normally with the TIMEOUT banner — the group guard left its own group alone" \
    || no "(TG) MUTATION CONTROL: mutant runner rc=$DF_RC (not a normal exit 1 + TIMEOUT banner): $(cat "$T/tg-mut.out")"
  [ -n "$DF_CPID" ] && kill -KILL "$DF_CPID" 2>/dev/null
else no "(TG) MUTATION CONTROL: mutant not built (empty, invalid, or not exactly the one \`set -m\` line removed)"; fi

echo "== (TF) a TERM delivered to a worker is relayed to its test's process group =="
# The fixture records its pid and $PPID (= the worker that forked it) once its double-forked child
# exists. The limit is far above the leg's waits, so a dead group here is the relay, not the watchdog.
cat > "$T/fwd.sh" <<'EOF'
d="$(dirname "$0")"
( nohup sleep 300 > /dev/null 2>&1 < /dev/null & echo $! > "$d/fwd-child.pid" )
echo "$$ $PPID" > "$d/fwd-ids.tmp"; mv "$d/fwd-ids.tmp" "$d/fwd-ids"
sleep 300
EOF
# fwd_run RUNNER OUT SECS — starts RUNNER on fwd.sh, TERMs the worker once the child exists, then waits
# (up to SECS) for the test's group to be gone; sets FW_WHY ("" = the group died), FW_TPID, FW_RC.
fwd_run() {
  local rp cpid wpid
  FW_WHY=""; FW_TPID=""; FW_RC=""; rm -f "$T/fwd-ids" "$T/fwd-child.pid" "$T/fwd.rc"
  ( SELF_TEST_TIMEOUT=120 GITHUB_ACTIONS= bash "$1" "$T/fwd.sh" > "$2" 2>&1; echo "$?" > "$T/fwd.rc" ) &
  rp=$!
  if ! wait_for_cmd 30 test -s "$T/fwd-ids"; then FW_WHY="the fixture never started: $(cat "$2")"; kill "$rp" 2>/dev/null; wait "$rp" 2>/dev/null; return; fi
  read -r FW_TPID wpid < "$T/fwd-ids"; cpid="$(cat "$T/fwd-child.pid" 2>/dev/null)"
  if [ "$(ps -o pgid= -p "$FW_TPID" 2>/dev/null | tr -d '[:space:]')" != "$FW_TPID" ] || ! proc_alive "$cpid"; then
    FW_WHY="precondition: test $FW_TPID does not lead its own group, or child ${cpid:-?} is not alive"
  fi
  kill -TERM "$wpid" 2>/dev/null
  if [ -z "$FW_WHY" ] && ! wait_for_cmd "$3" group_gone "$FW_TPID"; then FW_WHY="the test's group $FW_TPID is still alive after TERM to worker $wpid"; fi
  wait_for_cmd 30 test -s "$T/fwd.rc"; FW_RC="$(cat "$T/fwd.rc" 2>/dev/null)"
  wait "$rp" 2>/dev/null
}
fwd_run "$RUNNER" "$T/tf.out" 15
if [ -z "$FW_WHY" ]; then ok "(TF) TERM to the worker: the test's whole group (double-forked child included) is gone"
else no "(TF) $FW_WHY"; [ -n "$FW_TPID" ] && kill -KILL -- "-$FW_TPID" 2>/dev/null; fi
[ "$FW_RC" = 1 ] && grep -q "FAIL (exit 143): $T/fwd.sh" "$T/tf.out" && ! grep -q TIMEOUT "$T/tf.out" \
  && ok "(TF) the worker carried on and recorded the relayed TERM as the test's verdict (FAIL exit 143, no TIMEOUT)" \
  || no "(TF) runner rc=${FW_RC:-?}: $(cat "$T/tf.out")"
# MUTATION CONTROL: a runner copy without the worker's three forwarding traps.
MF="$T/tf-mutant"; mutant_dir "$MF"
grep -v "^trap 'forward [A-Z]*' [A-Z]*\$" "$RUNNER" > "$MF/run-self-tests.sh"
if [ -s "$MF/run-self-tests.sh" ] && bash -n "$MF/run-self-tests.sh" && [ "$(diff "$RUNNER" "$MF/run-self-tests.sh" | grep -c '^<')" = 3 ]; then
  fwd_run "$MF/run-self-tests.sh" "$T/tf-mut.out" 3 2>/dev/null
  if [ -n "$FW_TPID" ] && group_live "$FW_TPID"; then
    ok "(TF) MUTATION CONTROL: without the forwarding traps the test's group survives a TERM to its worker — (TF) can fail"
  else no "(TF) MUTATION CONTROL: without the traps the group still died (${FW_WHY:-gone}) — (TF) proves nothing"; fi
  [ -n "$FW_TPID" ] && kill -KILL -- "-$FW_TPID" 2>/dev/null
else no "(TF) MUTATION CONTROL: mutant not built (empty, invalid, or not exactly the three trap lines removed)"; fi

echo "== (TL) the per-test budget is load-adjusted, and capped: a slow test under load passes, a hang still dies =="
cat > "$T/loaded.sh" <<'EOF'
echo "load1=3.00"; echo "cpus=1"; echo "load_per_cpu=3.00"; echo "state=ok"
EOF
cat > "$T/noload.sh" <<'EOF'
echo "load1=unknown"; echo "load_per_cpu=unknown"; echo "state=unknown"
EOF
cat > "$T/four.sh" <<'EOF'
sleep 4; echo four-done
EOF
LOOMWRIGHT_MACHINE_LOAD_CMD="$T/loaded.sh" SELF_TEST_TIMEOUT=2 run "$T/tl1.out" "$T/four.sh"; rc=$?
[ "$rc" -eq 0 ] && ! grep -q TIMEOUT "$T/tl1.out" \
  && ok "(TL) a 4 s test under a 2 s budget passes at load 3.00 per CPU (4 wall s = 1.33 load-adjusted s)" \
  || no "(TL) the 4 s test under load rc=$rc: $(cat "$T/tl1.out")"
LOOMWRIGHT_MACHINE_LOAD_CMD="$T/loaded.sh" SELF_TEST_TIMEOUT=2 SELF_TEST_TIMEOUT_STRETCH=1 run "$T/tl2.out" "$T/four.sh"; rc=$?
[ "$rc" -eq 1 ] && grep -q "FAIL (exit 124 — TIMEOUT after 2s): $T/four.sh" "$T/tl2.out" \
  && ok "(TL) MUTATION CONTROL: the same test with SELF_TEST_TIMEOUT_STRETCH=1 times out — the stretch is what passed it" \
  || no "(TL) MUTATION CONTROL: stretch 1 rc=$rc: $(cat "$T/tl2.out")"
LOOMWRIGHT_MACHINE_LOAD_CMD="$T/noload.sh" SELF_TEST_TIMEOUT=2 run "$T/tl3.out" "$T/four.sh"; rc=$?
[ "$rc" -eq 1 ] && grep -q "FAIL (exit 124 — TIMEOUT after 2s): $T/four.sh" "$T/tl3.out" \
  && ok "(TL) an unreadable load reading is the strict side: the 4 s test times out at 2 s" \
  || no "(TL) unreadable load rc=$rc: $(cat "$T/tl3.out")"
rm -f "$T/hang-child.pid"
t0=$(date +%s)
LOOMWRIGHT_MACHINE_LOAD_CMD="$T/loaded.sh" SELF_TEST_TIMEOUT=2 run "$T/tl4.out" "$T/hang.sh"; rc=$?
el=$(( $(date +%s) - t0 ))
[ "$rc" -eq 1 ] && grep -q "FAIL (exit 124 — TIMEOUT after 2s): $T/hang.sh" "$T/tl4.out" && [ "$el" -ge 6 ] && [ "$el" -lt 30 ] \
  && ok "(TL) a never-exiting test under the same load still times out (after ${el}s: the 2 s budget stretched at most 3x, never hidden)" \
  || no "(TL) the hang under load rc=$rc after ${el}s: $(cat "$T/tl4.out")"
grep -q "budget 2s load-adjusted, peak load factor 3.00x, stretch cap 3x" "$T/tl4.out" \
  && ok "(TL) the timeout report names the load-adjusted budget, the peak load factor and the cap" \
  || no "(TL) the timeout report lacks the budget line: $(grep TIMEOUT "$T/tl4.out" | head -2)"
tl_cpid="$(cat "$T/hang-child.pid" 2>/dev/null || true)"; [ -z "$tl_cpid" ] || kill "$tl_cpid" 2>/dev/null
for bad in 0 x -1; do
  SELF_TEST_TIMEOUT_STRETCH="$bad" run "$T/tl5.out" "$T/pass1.sh"; rc=$?
  [ "$rc" -eq 1 ] && grep -q "SELF_TEST_TIMEOUT_STRETCH must be a positive integer" "$T/tl5.out" \
    && ok "(TL) SELF_TEST_TIMEOUT_STRETCH='$bad' refused (exit 1)" || no "(TL) SELF_TEST_TIMEOUT_STRETCH='$bad' → rc=$rc"
  SELF_TEST_LOAD_SAMPLE_S="$bad" run "$T/tl6.out" "$T/pass1.sh"; rc=$?
  [ "$rc" -eq 1 ] && grep -q "SELF_TEST_LOAD_SAMPLE_S must be a positive integer" "$T/tl6.out" \
    && ok "(TL) SELF_TEST_LOAD_SAMPLE_S='$bad' refused (exit 1)" || no "(TL) SELF_TEST_LOAD_SAMPLE_S='$bad' → rc=$rc"
done

echo "== (TJ) SELF_TEST_TIMEOUT validation =="
for bad in abc 0 -5; do
  SELF_TEST_TIMEOUT="$bad" run "$T/tj.out" "$T/pass1.sh"; rc=$?
  [ "$rc" -eq 1 ] && grep -q "SELF_TEST_TIMEOUT must be a positive integer" "$T/tj.out" \
    && ok "(TJ) SELF_TEST_TIMEOUT='$bad' refused (exit 1)" || no "(TJ) SELF_TEST_TIMEOUT='$bad' → rc=$rc"
done

echo "== (W) wiring: ci.yml invokes the runner =="
if [ -f "$CI_YML" ]; then
  grep -q 'bash loomwright/scripts/run-self-tests.sh' "$CI_YML" \
    && ok "(W) ci.yml's self-test step invokes run-self-tests.sh" \
    || no "(W) ci.yml does not invoke loomwright/scripts/run-self-tests.sh"
  grep -qE '^    timeout-minutes: [0-9]+' "$CI_YML" \
    && ok "(W) the ci job carries a timeout-minutes cap (backstop for the per-test watchdog)" \
    || no "(W) ci.yml's ci job has no timeout-minutes — a hung step would run to GitHub's 6-hour default"
  grep -qE '^          SELF_TEST_TIMEOUT_STRETCH: 1$' "$CI_YML" \
    && ok "(W) the suite step runs the watchdog unstretched (SELF_TEST_TIMEOUT_STRETCH: 1) — inside its job cap" \
    || no "(W) ci.yml's suite step does not set SELF_TEST_TIMEOUT_STRETCH: 1 — a load-stretched hang could outlast the job cap unnamed"
else
  no "(W) ci.yml not found at $CI_YML"
fi

echo "== (AD) machine admission: a bare run waits behind two live 6-job holders, folds under a live parent =="
# adm_layout DIR RUNNER — a git checkout holding RUNNER with the helpers it needs beside it.
adm_layout() {
  rm -rf "$1"; mkdir -p "$1/loomwright/scripts"
  cp "$2" "$1/loomwright/scripts/run-self-tests.sh"
  cp "$HERE/hermetic-test-env.sh" "$HERE/ci-slot.sh" "$1/loomwright/scripts/"
  git init -q "$1"
}
cat > "$T/adm-probe.sh" <<'EOF'
echo ran >> "$(dirname "$0")/adm.ran"
EOF
git init -q "$T/adm-other1"; git init -q "$T/adm-other2"
# admission_holds RUNNER — exit 0 iff RUNNER waits for machine admission; ADWHY says what failed.
admission_holds() {
  local d="$T/adm-run" h1 h2 rp i rc
  ADWHY=""; rm -f "$T/adm.ran" "$T/adm.rc" "$T/load.state"; rm -rf "$T/machine" "$T/state"
  adm_layout "$d" "$1"
  sleep 120 & h1=$!; sleep 120 & h2=$!
  ( cd "$T/adm-other1" && LOOMWRIGHT_CI_CPUS=12 LOOMWRIGHT_CI_SLOTS=2 bash "$HERE/ci-slot.sh" acquire h1 --pid "$h1" ) >/dev/null 2>&1
  ( cd "$T/adm-other2" && LOOMWRIGHT_CI_CPUS=12 LOOMWRIGHT_CI_SLOTS=2 bash "$HERE/ci-slot.sh" acquire h2 --pid "$h2" ) >/dev/null 2>&1
  [ "$(ls "$T/machine/holders" 2>/dev/null | wc -l | tr -d ' ')" = 2 ] || ADWHY="precondition: two machine holders not recorded"
  if [ -z "$ADWHY" ]; then
    LOOMWRIGHT_CI_CPUS=12 LOOMWRIGHT_CI_SLOTS=2 SELF_TEST_SLOT_WAIT=1 GITHUB_ACTIONS= \
      bash "$d/loomwright/scripts/run-self-tests.sh" "$T/adm-probe.sh" > "$T/adm1.out" 2>&1; rc=$?
    if [ "$rc" -ne 1 ] || [ -f "$T/adm.ran" ] || ! grep -q "no CI slot after 1s" "$T/adm1.out"; then
      ADWHY="SELF_TEST_SLOT_WAIT=1 behind two 6-job holders: rc=$rc ran=$([ -f "$T/adm.ran" ] && echo y || echo n): $(cat "$T/adm1.out")"
    fi
  fi
  if [ -z "$ADWHY" ]; then
    rm -f "$T/adm.ran"
    ( LOOMWRIGHT_CI_CPUS=12 LOOMWRIGHT_CI_SLOTS=2 SELF_TEST_SLOT_WAIT=30 GITHUB_ACTIONS= \
        bash "$d/loomwright/scripts/run-self-tests.sh" "$T/adm-probe.sh" > "$T/adm2.out" 2>&1; echo "$?" > "$T/adm.rc" ) &
    rp=$!
    i=0
    while ! grep -q '"waiters":\[{' <<<"$(cd "$d" && bash loomwright/scripts/ci-slot.sh status --json 2>/dev/null)" && [ "$i" -lt 50 ]; do
      sleep 0.1; i=$((i + 1))
    done
    sleep 1
    if [ "$i" -ge 50 ]; then ADWHY="the runner never queued for a slot (ran=$([ -f "$T/adm.ran" ] && echo y || echo n)): $(cat "$T/adm2.out")"
    elif [ -f "$T/adm.ran" ] || [ -f "$T/adm.rc" ]; then ADWHY="the runner did not wait while both holders lived: $(cat "$T/adm2.out")"
    fi
    ( cd "$T/adm-other1" && bash "$HERE/ci-slot.sh" release --pid "$h1" )
    i=0; while [ ! -f "$T/adm.rc" ] && [ "$i" -lt 200 ]; do sleep 0.1; i=$((i + 1)); done
    if [ -z "$ADWHY" ]; then
      if [ "$(cat "$T/adm.rc" 2>/dev/null)" != 0 ] || [ ! -f "$T/adm.ran" ]; then
        ADWHY="after a holder released the runner did not pass: rc=$(cat "$T/adm.rc" 2>/dev/null): $(cat "$T/adm2.out")"
      elif ! grep -q "held for load: committed 12+6 jobs > 12 CPUs" "$T/adm2.out" || ! grep -q "(6 at a time)" "$T/adm2.out"; then
        ADWHY="no committed-work hold line, or not the slot's 6-job share: $(cat "$T/adm2.out")"
      fi
    fi
    kill "$rp" 2>/dev/null; wait "$rp" 2>/dev/null
  fi
  ( cd "$T/adm-other2" && bash "$HERE/ci-slot.sh" release --pid "$h2" )
  kill "$h1" "$h2" 2>/dev/null; wait "$h1" "$h2" 2>/dev/null
  [ -z "$ADWHY" ]
}
if admission_holds "$RUNNER"; then
  ok "(AD) behind two live 6-job holders: gives up at SELF_TEST_SLOT_WAIT=1 (nothing ran); queued and idle until a holder releases, then passes 6-way"
else no "(AD) $ADWHY"; fi
mut="$T/mut-run-self-tests.sh"
sed 's|^( cd "$here" \&\& exec bash "$slot_helper" acquire .*# ADMISSION$|echo "slot=0 jobs=2" > "$out/slot" \&|' "$RUNNER" > "$mut"
if [ -s "$mut" ] && ! cmp -s "$mut" "$RUNNER" && bash -n "$mut" && ! grep -q '# ADMISSION$' "$mut"; then
  if admission_holds "$mut"; then no "(AD) MUTATION CONTROL: without the admission call the runner still waited — (AD) proves nothing"
  else ok "(AD) MUTATION CONTROL: the admission call replaced by a fake grant fails (AD) ($ADWHY)"; fi
else no "(AD) MUTATION CONTROL: mutant not built (empty, unchanged or invalid)"; fi

# Fold: a parent holding the ONLY slot of the runner's own pool runs the runner as its child, at load
# overloaded — without the fold the child would wait on its own parent until SELF_TEST_SLOT_WAIT.
adm_layout "$T/adm-fold" "$RUNNER"; rm -rf "$T/machine" "$T/state"; rm -f "$T/adm.ran" "$T/load.state"
cat > "$T/adm-parent.sh" <<'EOF'
cd "$1" || exit 1
export LOOMWRIGHT_CI_CPUS=12 LOOMWRIGHT_CI_SLOTS=1
bash loomwright/scripts/ci-slot.sh acquire parent --pid $$ >/dev/null 2>&1 || { echo "parent-not-granted"; exit 1; }
echo overloaded > "$2/load.state"
GITHUB_ACTIONS= SELF_TEST_SLOT_WAIT=3 bash loomwright/scripts/run-self-tests.sh "$2/adm-probe.sh" > "$2/fold.out" 2>&1; rc=$?
echo ok > "$2/load.state"
slots="$(ls "$(bash loomwright/scripts/ci-slot.sh dir)/slots" | wc -l | tr -d ' ')"
mrecs="$(ls "$2/machine/holders" | wc -l | tr -d ' ')"
bash loomwright/scripts/ci-slot.sh release --pid $$
echo "rc=$rc slots=$slots mrecs=$mrecs"
EOF
fold="$(bash "$T/adm-parent.sh" "$T/adm-fold" "$T")"
if [ "$fold" = "rc=0 slots=1 mrecs=1" ] && [ -f "$T/adm.ran" ] && grep -q "CI slot 1$" "$T/fold.out"; then
  ok "(AD) under a live parent holder of its own pool (N=1, overloaded) the runner folds: ran at once, parent's slot 1, no second slot or machine record"
else no "(AD) fold: $fold ran=$([ -f "$T/adm.ran" ] && echo y || echo n): $(cat "$T/fold.out" 2>/dev/null)"; fi

echo "== (AD2) ci-slot.sh missing beside the runner: refuses to run without admission =="
A2="$T/no-slot-repo"
mkdir -p "$A2/loomwright/scripts"
cp "$RUNNER" "$HERE/hermetic-test-env.sh" "$A2/loomwright/scripts/"
rm -f "$T/adm.ran"
GITHUB_ACTIONS= bash "$A2/loomwright/scripts/run-self-tests.sh" "$T/adm-probe.sh" > "$T/a2.out" 2>&1; rc=$?
[ "$rc" -eq 1 ] && grep -q "refusing to run the suite without machine admission" "$T/a2.out" && [ ! -f "$T/adm.ran" ] \
  && ok "(AD2) no ci-slot.sh beside the runner → exit 1, 'refusing', the fixture test never ran" \
  || no "(AD2) rc=$rc ran=$([ -f "$T/adm.ran" ] && echo y || echo n): $(cat "$T/a2.out")"

echo "== (FS) a red test is streamed the moment it finishes =="
cat > "$T/fs-slow.sh" <<'EOF'
# bounded wait (FS_WAIT seconds) for the streamed FAIL line in the runner's own output
n=0
while ! grep -q "^run-self-tests: FAIL (exit 3, [0-9]*s): .*/fail.sh$" "$FS_OUT" 2>/dev/null; do
  n=$((n + 1)); [ "$n" -le $((FS_WAIT * 10)) ] || { echo notseen > "$FS_OUT.seen"; exit 0; }
  sleep 0.1
done
echo seen > "$FS_OUT.seen"
EOF
rm -f "$T/fs.out.seen"
FS_OUT="$T/fs.out" FS_WAIT=30 SELF_TEST_JOBS=2 run "$T/fs.out" "$T/fs-slow.sh" "$T/fail.sh"; rc=$?
fl="$(grep -n '^run-self-tests: FAIL (exit 3, ' "$T/fs.out" | head -1 | cut -d: -f1)"
pl="$(grep -n "^PASS [0-9]*s $T/fs-slow.sh\$" "$T/fs.out" | cut -d: -f1)"
if [ "$rc" -eq 1 ] && [ "$(cat "$T/fs.out.seen" 2>/dev/null)" = seen ] && [ -n "$fl" ] && [ -n "$pl" ] && [ "$fl" -lt "$pl" ] \
   && grep -q "FAIL (exit 3): $T/fail.sh" "$T/fs.out" && grep -q "1 of 2 self-tests FAILED" "$T/fs.out"; then
  ok "(FS) the FAIL line was in the output while the slow test still ran, before its PASS line; the end report is unchanged"
else no "(FS) rc=$rc seen=$(cat "$T/fs.out.seen" 2>/dev/null) fail_line=$fl pass_line=$pl: $(cat "$T/fs.out")"; fi
# MUTATION CONTROL: a runner copy without the streamed FAIL line (beside its helpers, same layout).
FSM="$T/fs-mutant"; mkdir -p "$FSM"; git init -q "$FSM"   # ci-slot.sh keys admission by repo
cp "$HERE/hermetic-test-env.sh" "$HERE/ci-slot.sh" "$HERE/machine-load.sh" "$FSM/" 2>/dev/null
grep -v 'then echo "run-self-tests: FAIL (exit \$rc, \${secs}s): \$t"; fi$' "$RUNNER" > "$FSM/run-self-tests.sh"
if [ -s "$FSM/run-self-tests.sh" ] && ! cmp -s "$RUNNER" "$FSM/run-self-tests.sh" && bash -n "$FSM/run-self-tests.sh"; then
  rm -f "$T/fsm.out.seen"
  FS_OUT="$T/fsm.out" FS_WAIT=3 SELF_TEST_JOBS=2 GITHUB_ACTIONS= bash "$FSM/run-self-tests.sh" "$T/fs-slow.sh" "$T/fail.sh" > "$T/fsm.out" 2>&1
  [ "$(cat "$T/fsm.out.seen" 2>/dev/null)" = notseen ] \
    && ok "(FS) MUTATION CONTROL: without the streamed line the slow test never sees a FAIL — (FS) can fail" \
    || no "(FS) MUTATION CONTROL: seen=$(cat "$T/fsm.out.seen" 2>/dev/null): $(cat "$T/fsm.out")"
else no "(FS) MUTATION CONTROL: mutant not built"; fi

echo "== (SH) --shard K/N and --list: the union of the shards is the suite =="
SH="$T/shard-repo"; mkdir -p "$SH/loomwright/scripts/fixtures" "$SH/loomwright/scripts/adapters/tool"
cp "$RUNNER" "$HERE/hermetic-test-env.sh" "$HERE/ci-slot.sh" "$HERE/machine-load.sh" "$SH/loomwright/scripts/"
git init -q "$SH"
for n in a b c d e f g; do printf '%s\n' "exit 0" > "$SH/loomwright/scripts/test-$n.sh"; done
printf '%s\n' 'echo red-out; exit 4' > "$SH/loomwright/scripts/test-red.sh"
printf '%s\n' 'exit 0' > "$SH/loomwright/scripts/adapters/tool/test-ad.sh"
printf '# w\n50\tloomwright/scripts/test-a.sh\n40\tloomwright/scripts/test-b.sh\n5\tloomwright/scripts/test-c.sh\n' > "$SH/loomwright/scripts/fixtures/self-test-weights.tsv"
SHR="$SH/loomwright/scripts/run-self-tests.sh"
# union_ok <runner> <N> — every shard's --list concatenated equals --list exactly once each
union_ok() {
  local r="$1" n="$2" k=1
  bash "$r" --list | env LC_ALL=C sort > "$T/u.want" || return 1
  : > "$T/u.got"
  while [ "$k" -le "$n" ]; do bash "$r" --shard "$k/$n" --list >> "$T/u.got" || return 1; k=$((k + 1)); done
  env LC_ALL=C sort "$T/u.got" > "$T/u.sorted"
  [ -s "$T/u.want" ] && cmp -s "$T/u.want" "$T/u.sorted"
}
uok=1; for n in 1 2 3 4; do union_ok "$SHR" "$n" || uok=0; done
[ "$uok" = 1 ] && [ "$(bash "$SHR" --list | wc -l | tr -d ' ')" = 9 ] \
  && ok "(SH) fake layout: shards 1..N union to the 9-test --list with no duplicate, N = 1..4 (flat + adapter tests, weighted and default-weight)" \
  || no "(SH) fake-layout union broken"
grep -qx 'loomwright/scripts/test-g.sh' <(bash "$SHR" --shard 1/2 --list; bash "$SHR" --shard 2/2 --list) \
  && ok "(SH) a test absent from the weights file is still scheduled" || no "(SH) unweighted test-g.sh dropped"
uok=1; for n in 1 2 3 4; do union_ok "$RUNNER" "$n" || uok=0; done
[ "$uok" = 1 ] && ok "(SH) REAL suite: shards 1..N union to run-self-tests.sh --list exactly, N = 1..4" || no "(SH) real-suite union broken"
for badarg in "0/2" "3/2" "x" "2/0" "1/2/3"; do
  bash "$SHR" --shard "$badarg" --list > "$T/sh.bad" 2>&1; rc=$?
  { [ "$rc" -eq 1 ] && grep -q "wants K/N" "$T/sh.bad"; } || no "(SH) --shard $badarg: rc=$rc $(cat "$T/sh.bad")"
done; ok "(SH) malformed K/N (0/2, 3/2, x, 2/0, 1/2/3) ⇒ exit 1, named"
bash "$SHR" --shard > "$T/sh.bare" 2>&1; rc=$?
[ "$rc" -eq 1 ] && ok "(SH) a bare --shard ⇒ exit 1" || no "(SH) bare --shard rc=$rc"
bash "$SHR" --shard 1/2 "$T/pass1.sh" > "$T/sh.args" 2>&1; rc=$?
[ "$rc" -eq 1 ] && grep -q "take no test arguments" "$T/sh.args" && ok "(SH) --shard with test arguments ⇒ exit 1" || no "(SH) args+shard rc=$rc $(cat "$T/sh.args")"
[ -z "$(bash "$SHR" --shard 12/12 --list)" ] && SELF_TEST_MANIFEST="$T/m.empty" GITHUB_ACTIONS= bash "$SHR" --shard 12/12 > "$T/sh.e" 2>&1 \
  && [ -f "$T/m.empty" ] && [ ! -s "$T/m.empty" ] && ok "(SH) more shards than tests: the empty shard exits 0 with an empty manifest" || no "(SH) empty shard: $(cat "$T/sh.e")"
redk=""; for k in 1 2 3; do grep -qx 'loomwright/scripts/test-red.sh' <(bash "$SHR" --shard "$k/3" --list) && redk="$k"; done
SELF_TEST_MANIFEST="$T/m.red" GITHUB_ACTIONS= bash "$SHR" --shard "$redk/3" > "$T/sh.r" 2>&1; rc=$?
want_n="$(bash "$SHR" --shard "$redk/3" --list | wc -l | tr -d ' ')"
if [ "$rc" -eq 1 ] && [ "$(wc -l < "$T/m.red" | tr -d ' ')" = "$want_n" ] && grep -q $'^4\t[0-9]*\tloomwright/scripts/test-red.sh$' "$T/m.red" \
   && [ -z "$(awk -F'\t' '$3 != "loomwright/scripts/test-red.sh" && $1 != "0"' "$T/m.red")" ]; then
  ok "(SH) a red shard still writes a manifest naming every selected test with its rc (test-red.sh = 4)"
else no "(SH) manifest: rc=$rc want=$want_n $(cat "$T/m.red" 2>/dev/null)"; fi
# Longest first: with one shard the 50 s test leads, then the 40 s one, and the 5 s one is last.
[ "$(bash "$SHR" --shard 1/1 --list | sed -n '1p;2p;$p' | tr '\n' ' ')" = "loomwright/scripts/test-a.sh loomwright/scripts/test-b.sh loomwright/scripts/test-c.sh " ] \
  && ok "(SH) a shard starts its longest tests first" || no "(SH) order: $(bash "$SHR" --shard 1/1 --list | tr '\n' ' ')"
# MUTATION CONTROL: a split that never assigns the heaviest test.
sed 's/for (i = 1; i <= m; i++) if (own\[o\[i\]\] == k) print t\[o\[i\]\]/for (i = 1; i <= m; i++) if (own[o[i]] == k \&\& i != 1) print t[o[i]]/' "$SHR" > "$SH/loomwright/scripts/run-mut.sh"
if [ -s "$SH/loomwright/scripts/run-mut.sh" ] && ! cmp -s "$SHR" "$SH/loomwright/scripts/run-mut.sh" && bash -n "$SH/loomwright/scripts/run-mut.sh"; then
  union_ok "$SH/loomwright/scripts/run-mut.sh" 2 && no "(SH) MUTATION CONTROL: a split dropping a test passed the union check" \
    || ok "(SH) MUTATION CONTROL: a split that drops one test fails the union check"
else no "(SH) MUTATION CONTROL: mutant not built"; fi

echo "== (SC) ci.yml names one shard count everywhere =="
shard_counts() {  # shard_counts <ci.yml> — "<matrix size, 0 unless it is 1..n> <N of --shard k/N> <SHARDS>"
  awk '
    /^        shard: \[/ { l = $0; gsub(/.*\[|\].*/, "", l); m = split(l, a, /, */); for (i = 1; i <= m; i++) if (a[i] != i) m = 0 }
    /^        run: bash .*run-self-tests\.sh --shard / { n = $0; sub(/.*\//, "", n) }
    /^          SHARDS: "/ { s = $2; gsub(/"/, "", s) }
    END { print m + 0, n + 0, s + 0 }' "$1"
}
read -r sc_m sc_n sc_s < <(shard_counts "$CI_YML")
[ "$sc_m" -gt 0 ] && [ "$sc_m" = "$sc_n" ] && [ "$sc_m" = "$sc_s" ] && ok "(SC) matrix, --shard k/N and SHARDS agree ($sc_m)" \
  || no "(SC) shard counts disagree: matrix=$sc_m --shard=$sc_n SHARDS=$sc_s"
# MUTATION CONTROL: one of the three left behind.
sed 's/^          SHARDS: ".*"/          SHARDS: "99"/' "$CI_YML" > "$T/sc.yml"
read -r mc_m mc_n mc_s < <(shard_counts "$T/sc.yml")
[ "$mc_m" = "$sc_m" ] && [ "$mc_s" = 99 ] && ok "(SC) MUTATION CONTROL: a SHARDS left behind is seen" || no "(SC) MUTATION CONTROL: $mc_m $mc_n $mc_s"

echo "== (CN) a new push cancels only that PR's older run, never a run on main =="
cn_ok() {  # cn_ok <workflow> — the group is the PR number, else the run's own id, and older runs are cancelled
  local b; b="$(awk '/^concurrency:/ {p=1; next} p && /^[^ ]/ {exit} p' "$1")"
  grep -qxF '  group: ci-${{ github.event.pull_request.number || github.run_id }}' <<<"$b" && grep -qxF '  cancel-in-progress: true' <<<"$b"
}
cn_ok "$CI_YML" && ok "(CN) grouped by PR number, a main run by its own id" || no "(CN) ci.yml's concurrency block is missing or changed"
sed 's/|| github.run_id/|| github.ref/' "$CI_YML" > "$T/cn.yml"
if cmp -s "$CI_YML" "$T/cn.yml"; then no "(CN) MUTATION CONTROL: mutant not built"
elif cn_ok "$T/cn.yml"; then no "(CN) MUTATION CONTROL: main runs sharing one group passed"
else ok "(CN) MUTATION CONTROL: main runs sharing one group are caught"; fi

echo "== (SV) ci.yml runs the selvedge tests whenever a change could reach them =="
awk '/- name: Decide whether the selvedge tests are needed/ { f = 1 } f && /^        run: \|$/ { r = 1; next } r && /^          / { sub(/^          /, ""); print; next } r { exit }' "$CI_YML" > "$T/sv.sh"
sv() {  # sv <event> <changed file>... — the step's answer for a two-commit repo whose last commit changes the files
  local ev="$1" d="$T/sv-repo" f; shift
  rm -rf "$d"; mkdir -p "$d"; : > "$T/sv.out"
  ( cd "$d" && git init -q . && git config user.email t@example.com && git config user.name t && git commit -q --allow-empty -m base || exit 1
    for f in "$@"; do mkdir -p "$(dirname "$f")" && echo x > "$f" || exit 1; done
    git add -A && git commit -q --allow-empty -m change && EVENT="$ev" GITHUB_OUTPUT="$T/sv.out" bash -e "$T/sv.sh" ) > /dev/null 2>&1
  sed -n 's/^run=//p' "$T/sv.out"
}
if [ -s "$T/sv.sh" ] && bash -n "$T/sv.sh"; then
  [ "$(sv pull_request loomwright/scripts/a.sh docs/b.md)" = false ] && ok "(SV) a PR outside selvedge skips its tests" || no "(SV) loomwright-only PR: $(cat "$T/sv.out")"
  for f in selvedge/src/a.ts .claude-plugin/marketplace.json .github/workflows/ci.yml; do
    [ "$(sv pull_request loomwright/a.sh "$f")" = true ] && ok "(SV) a PR changing $f runs them" || no "(SV) $f: $(cat "$T/sv.out")"
  done
  [ "$(sv push loomwright/a.sh)" = true ] && ok "(SV) a push to main always runs them" || no "(SV) push: $(cat "$T/sv.out")"
  [ "$(sv pull_request)" = true ] && ok "(SV) an empty diff runs them" || no "(SV) empty diff: $(cat "$T/sv.out")"
  mkdir -p "$T/sv-nogit"; : > "$T/sv.out"
  ( cd "$T/sv-nogit" && GIT_DIR="$T/none" EVENT=pull_request GITHUB_OUTPUT="$T/sv.out" bash -e "$T/sv.sh" ) > /dev/null 2>&1
  grep -qx 'run=true' "$T/sv.out" && ok "(SV) an unreadable diff runs them" || no "(SV) unreadable diff: $(cat "$T/sv.out")"
else no "(SV) could not extract the selvedge decision from $CI_YML"; fi

echo "== (FR) ci.yml runs frame's tests only for frame, and little else for a frame-only change =="
awk '/- name: Decide what this change needs/ { f = 1 } f && /^        run: \|$/ { r = 1; next } r && /^          / { sub(/^          /, ""); print; next } r { exit }' "$CI_YML" > "$T/fr.sh"
FRD="$T/fr-repo"
fr() {  # fr <event> <before> <marketplace after> <changed file>... — "<frame> <only_frame>"
  local ev="$1" bf="$2" mk="$3" f; shift 3
  rm -rf "$FRD"; mkdir -p "$FRD/.claude-plugin"; : > "$T/fr.out"
  ( cd "$FRD" && git init -q . && git config user.email t@example.com && git config user.name t || exit 1
    echo '{"plugins":[{"name":"a","version":"1"},{"name":"frame","version":"1"}]}' > .claude-plugin/marketplace.json
    git add -A && git commit -q -m base || exit 1
    [ -z "$mk" ] || printf '%s\n' "$mk" > .claude-plugin/marketplace.json
    for f in "$@"; do mkdir -p "$(dirname "$f")" && echo x > "$f" || exit 1; done
    git add -A && git commit -q --allow-empty -m change || exit 1
    [ "$bf" != parent ] || bf="$(git rev-parse HEAD^1)"
    EVENT="$ev" BEFORE="$bf" GITHUB_OUTPUT="$T/fr.out" bash -e "$T/fr.sh" ) > /dev/null 2>&1
  printf '%s %s' "$(sed -n 's/^frame=//p' "$T/fr.out")" "$(sed -n 's/^only_frame=//p' "$T/fr.out")"
}
fr_is() {  # fr_is <want> <label> <fr args>...
  local want="$1" label="$2" got; shift 2; got="$(fr "$@")"
  [ "$got" = "$want" ] && ok "(FR) $label ⇒ $want" || no "(FR) $label: got [$got], want [$want]"
}
if [ -s "$T/fr.sh" ] && bash -n "$T/fr.sh"; then
  fr_is "true true" "only frame/" pull_request "" "" frame/a.py
  fr_is "true true" "frame/ and its own marketplace entry" pull_request "" '{"plugins":[{"name":"a","version":"1"},{"name":"frame","version":"2"}]}' frame/a.py
  fr_is "true false" "frame/ and another plugin's marketplace entry" pull_request "" '{"plugins":[{"name":"a","version":"2"},{"name":"frame","version":"2"}]}' frame/a.py
  fr_is "true false" "frame/ and a marketplace file that isn't JSON" pull_request "" 'broken' frame/a.py
  fr_is "true false" "frame/ and loomwright/" pull_request "" "" frame/a.py loomwright/b.sh
  fr_is "true false" "frame/ and the workflow" pull_request "" "" frame/a.py .github/workflows/ci.yml
  fr_is "false false" "only loomwright/" pull_request "" "" loomwright/b.sh
  fr_is "false false" "a folder whose name only starts like frame" pull_request "" "" framework/b.sh
  fr_is "true true" "a one-commit push of frame/" push parent "" frame/a.py
  fr_is "true false" "a push of several commits" push 0000000000000000000000000000000000000000 "" frame/a.py
  fr_is "true false" "an empty diff" pull_request "" ""
else no "(FR) could not extract the scope decision from $CI_YML"; fi

echo "== (AG) ci.yml's aggregating ci job fails closed =="
awk '/- name: Aggregate static, selvedge, frame \+ every shard/ { f = 1 } f && /^        run: \|$/ { r = 1; next } r && /^          / { sub(/^          /, ""); print; next } r && !/^          / && NF { exit }' "$CI_YML" > "$T/agg.sh"
AGT="$T/agg-temp"; AGM="$T/agg-m"
agg_setup() {
  rm -rf "$AGT" "$AGM"; mkdir -p "$AGT"
  local k
  for k in 1 2 3; do
    mkdir -p "$AGM/self-test-manifest-$k"
    ( cd "$REPO_ROOT" && bash "$RUNNER" --shard "$k/3" --list ) | awk '{ printf "0\t1\t%s\n", $0 }' > "$AGM/self-test-manifest-$k/self-test-manifest.tsv"
  done
}
agg_run() {  # agg_run <static> <suite> [<selvedge>] [<frame>] [<scope>] [<only_frame>] — runs the extracted block from the repo root
  ( cd "$REPO_ROOT" && STATIC_RESULT="$1" SUITE_RESULT="$2" SELVEDGE_RESULT="${3:-success}" FRAME_RESULT="${4:-success}" SCOPE_RESULT="${5:-success}" ONLY_FRAME="${6:-false}" MDIR="$AGM" SHARDS=3 RUNNER_TEMP="$AGT" bash "$T/agg.sh" ) > "$T/agg.out" 2>&1
}
if [ -s "$T/agg.sh" ] && grep -q 'comm -23' "$T/agg.sh" && bash -n "$T/agg.sh"; then
  agg_setup; agg_run success success; rc=$?
  [ "$rc" -eq 0 ] && ok "(AG) every shard green + every manifest present ⇒ ci passes" || no "(AG) green: rc=$rc $(cat "$T/agg.out")"
  agg_setup; rm -rf "$AGM/self-test-manifest-2"; agg_run success success; rc=$?
  [ "$rc" -eq 1 ] && grep -q "shard 2 left no result manifest" "$T/agg.out" && ok "(AG) a dropped manifest ⇒ ci fails, naming the shard" || no "(AG) dropped: rc=$rc $(cat "$T/agg.out")"
  agg_setup; m1="$AGM/self-test-manifest-1/self-test-manifest.tsv"; gone="$(head -1 "$m1" | cut -f3)"; sed -i.bak '1d' "$m1"
  agg_run success success; rc=$?
  [ "$rc" -eq 1 ] && grep -q "tests no shard ran" "$T/agg.out" && grep -qxF "$gone" "$T/agg.out" && ok "(AG) a test no shard ran ⇒ ci fails, naming it ($gone)" || no "(AG) missing: rc=$rc $(cat "$T/agg.out")"
  agg_setup; head -1 "$m1" >> "$AGM/self-test-manifest-2/self-test-manifest.tsv"; agg_run success success; rc=$?
  [ "$rc" -eq 1 ] && grep -q "more than one shard" "$T/agg.out" && ok "(AG) a test run by two shards ⇒ ci fails" || no "(AG) duplicate: rc=$rc $(cat "$T/agg.out")"
  grep -q "outside the suite" "$T/agg.out" && no "(AG) a duplicate is ALSO misreported as a test outside the suite: $(cat "$T/agg.out")" || ok "(AG) a duplicate is reported once (never also as 'outside the suite')"
  agg_setup; printf '0\t1\tloomwright/scripts/test-not-in-suite.sh\n' >> "$m1"; agg_run success success; rc=$?
  [ "$rc" -eq 1 ] && grep -q "outside the suite" "$T/agg.out" && grep -qxF "loomwright/scripts/test-not-in-suite.sh" "$T/agg.out" && ok "(AG) a manifest test outside the suite ⇒ ci fails, naming it" || no "(AG) extra: rc=$rc $(cat "$T/agg.out")"
  agg_setup; sed -i.bak '1s/^0/3/' "$m1"; agg_run success success; rc=$?
  [ "$rc" -eq 1 ] && grep -q "non-zero results" "$T/agg.out" && ok "(AG) a non-zero rc in a manifest ⇒ ci fails" || no "(AG) red rc: rc=$rc $(cat "$T/agg.out")"
  agg_setup; agg_run success failure; rc=$?
  [ "$rc" -eq 1 ] && grep -q "job suite: failure" "$T/agg.out" && ok "(AG) a failed suite job ⇒ ci fails (not skipped)" || no "(AG) suite failure: rc=$rc"
  agg_setup; agg_run skipped success; rc=$?
  [ "$rc" -eq 1 ] && grep -q "job static: skipped" "$T/agg.out" && ok "(AG) a skipped static job ⇒ ci fails (skipped is not success)" || no "(AG) static skipped: rc=$rc"
  agg_setup; agg_run success success failure; rc=$?
  [ "$rc" -eq 1 ] && grep -q "job selvedge: failure" "$T/agg.out" && ok "(AG) a failed selvedge job ⇒ ci fails" || no "(AG) selvedge failure: rc=$rc"
  agg_setup; agg_run success success success failure; rc=$?
  [ "$rc" -eq 1 ] && grep -q "job frame: failure" "$T/agg.out" && ok "(AG) a failed frame job ⇒ ci fails" || no "(AG) frame failure: rc=$rc"
  agg_setup; agg_run success success success success failure; rc=$?
  [ "$rc" -eq 1 ] && grep -q "job scope: failure" "$T/agg.out" && ok "(AG) a failed scope job ⇒ ci fails" || no "(AG) scope failure: rc=$rc"
  # A frame-only change: shard 1 holds the early tests, the other manifests are empty.
  agg_early() {
    agg_setup; : > "$AGM/self-test-manifest-2/self-test-manifest.tsv"; : > "$AGM/self-test-manifest-3/self-test-manifest.tsv"
    ( cd "$REPO_ROOT" && bash "$RUNNER" --list | xargs bash "$RUNNER" --select-marked early ) | awk '{ printf "0\t1\t%s\n", $0 }' > "$m1"
  }
  agg_early; agg_run success success success success success true; rc=$?
  [ "$rc" -eq 0 ] && ok "(AG) a frame-only change passes on the early tests alone" || no "(AG) frame-only: rc=$rc $(cat "$T/agg.out")"
  agg_run success success success success success false; rc=$?
  [ "$rc" -eq 1 ] && grep -q "tests no shard ran" "$T/agg.out" && ok "(AG) the early tests alone never pass any other change" || no "(AG) early on a full change: rc=$rc"
  agg_early; sed -i.bak '1d' "$m1"; agg_run success success success success success true; rc=$?
  [ "$rc" -eq 1 ] && grep -q "tests no shard ran" "$T/agg.out" && ok "(AG) a missing early test fails a frame-only change" || no "(AG) early missing: rc=$rc"
  grep -qx '    needs: \[scope, static, selvedge, frame, suite\]' "$CI_YML" && ok "(AG) ci needs scope, static, selvedge, frame and suite" || no "(AG) ci's needs line changed"
else no "(AG) could not extract the ci job's aggregation block from $CI_YML"; fi
if grep -qx '  ci:' "$CI_YML" && [ "$(grep -c '^  [a-z][a-z_-]*:$' "$CI_YML")" -ge 3 ] && grep -q '^    if: always()$' "$CI_YML" \
   && grep -q '^      fail-fast: false$' "$CI_YML" && ! grep -q . < <(awk '/^  ci:$/ { f = 1 } f && /bash scripts\//' "$CI_YML"); then
  ok "(AG) exactly one job named ci, with if: always(), the suite matrix fail-fast: false, and no bash scripts/<x>.sh line in ci"
else no "(AG) ci.yml job shape"; fi

echo "== (EM) the early marker: --select-marked, inert in a default run, early+serial conflict =="
printf '%s\n' '# run-self-tests: early' 'echo early-ran > "$(dirname "$0")/em.ran"' > "$T/em-early.sh"
printf '%s\n' '# run-self-tests: earlyish' 'exit 0' > "$T/em-near.sh"
printf '%s\n' '# run-self-tests: early' '# run-self-tests: serial' 'exit 0' > "$T/em-both.sh"
sel="$(bash "$RUNNER" --select-marked early "$T/pass1.sh" "$T/em-early.sh" "$T/em-near.sh" "$T/em-early.sh" 2>&1)"; rc=$?
[ "$rc" -eq 0 ] && [ "$sel" = "$T/em-early.sh"$'\n'"$T/em-early.sh" ] \
  && ok "(EM) --select-marked early prints exactly the marked tests, in input order (exact-line match only)" \
  || no "(EM) select: rc=$rc out=[$sel]"
sel="$(bash "$RUNNER" --select-marked serial "$T/em-early.sh" 2>&1)"; rc=$?
[ "$rc" -eq 0 ] && [ -z "$sel" ] && ok "(EM) --select-marked serial does not match an early test" || no "(EM) serial select: rc=$rc out=[$sel]"
rm -f "$T/em.ran"
run "$T/em.out" "$T/em-early.sh" "$T/pass1.sh"; rc=$?
[ "$rc" -eq 0 ] && [ -f "$T/em.ran" ] && grep -q "2 concurrently (.* at a time), then 0 serially" "$T/em.out" \
  && ok "(EM) a default run treats the early marker as inert: the test stays in the concurrent batch" \
  || no "(EM) default run: rc=$rc: $(cat "$T/em.out")"
run "$T/emb.out" "$T/em-both.sh" "$T/pass1.sh"; rc=$?
[ "$rc" -eq 1 ] && grep -q "$T/em-both.sh carries both" "$T/emb.out" \
  && ok "(EM) early+serial on one test: default run exits 1, naming it" || no "(EM) both: rc=$rc: $(cat "$T/emb.out")"
sel="$(bash "$RUNNER" --select-marked early "$T/em-both.sh" 2>&1)"; rc=$?
[ "$rc" -eq 1 ] && grep -q "em-both.sh carries both" <<<"$sel" \
  && ok "(EM) early+serial on one test: --select-marked exits 1, naming it" || no "(EM) both select: rc=$rc out=[$sel]"
bash "$RUNNER" --select-marked bogus "$T/pass1.sh" > "$T/emu.out" 2>&1; rc=$?
[ "$rc" -eq 1 ] && grep -q "usage: run-self-tests.sh --select-marked" "$T/emu.out" && ok "(EM) an unknown marker name is a usage error" \
  || no "(EM) unknown marker: rc=$rc: $(cat "$T/emu.out")"

echo "== (LT) a test that writes into the shared plugin root fails the run, even when it cleans up =="
LT="$T/lt"; LS="$LT/loomwright/scripts"; mkdir -p "$LS/sub" "$LT/loomwright/.claude-plugin"; git init -q "$LT"
printf '{"name":"fixture"}\n' > "$LT/loomwright/.claude-plugin/plugin.json"
cp "$RUNNER" "$HERE/hermetic-test-env.sh" "$HERE/ci-slot.sh" "$HERE/machine-load.sh" "$LS/"
printf '%s\n' 'd="$(cd "$(dirname "$0")" && pwd)/sub"; sleep 0.2; echo x > "$d/stray"; rm -f "$d/stray"' > "$LS/test-writer.sh"
printf '%s\n' 't="$(mktemp -d)"; echo x > "$t/own"; rm -rf "$t"' > "$LS/test-clean.sh"
# lt <mode> <github> <runner> <test...> — one serial run; output in $T/lt.out
lt() { local m="$1" g="$2" r="$3"; shift 3; SELF_TEST_LIVE_TREE="$m" GITHUB_ACTIONS="$g" SELF_TEST_JOBS=1 bash "$r" "$@" > "$T/lt.out" 2>&1; }
lt_named() { grep -q "LIVE TREE CHANGED ($1)" "$T/lt.out" && grep -q "loomwright/scripts/sub — while running:" "$T/lt.out" \
  && [ "$(grep -c '^    .*test-writer\.sh$' "$T/lt.out")" = 1 ] && ! grep -q '^    .*test-clean\.sh$' "$T/lt.out"; }
lt fail "" "$LS/run-self-tests.sh" "$LS/test-clean.sh" "$LS/test-writer.sh"; rc=$?
[ "$rc" -eq 1 ] && lt_named fail && ok "(LT) a file added and removed again ⇒ exit 1, the folder and the one test named" || no "(LT) fail: rc=$rc: $(cat "$T/lt.out")"
lt "" true "$LS/run-self-tests.sh" "$LS/test-writer.sh"; rc=$?
[ "$rc" -eq 1 ] && lt_named fail && ok "(LT) under GitHub Actions the default is fail" || no "(LT) CI default: rc=$rc: $(cat "$T/lt.out")"
lt "" "" "$LS/run-self-tests.sh" "$LS/test-writer.sh"; rc=$?
[ "$rc" -eq 0 ] && lt_named warn && ok "(LT) a local run reports it and stays green" || no "(LT) warn: rc=$rc: $(cat "$T/lt.out")"
lt fail "" "$LS/run-self-tests.sh" "$LS/test-clean.sh"; rc=$?
[ "$rc" -eq 0 ] && ! grep -q "LIVE TREE" "$T/lt.out" && ok "(LT) a test that writes only its own temp dir ⇒ exit 0, no report" || no "(LT) clean: rc=$rc: $(cat "$T/lt.out")"
lt maybe "" "$LS/run-self-tests.sh" "$LS/test-clean.sh"; rc=$?
[ "$rc" -eq 1 ] && grep -q "SELF_TEST_LIVE_TREE must be fail or warn" "$T/lt.out" && ok "(LT) an unknown value ⇒ exit 1" || no "(LT) value: rc=$rc: $(cat "$T/lt.out")"
awk '/^  find "\$SELF_TEST_LIVE_ROOT" -newer/ { print "  :"; next } { print }' "$RUNNER" > "$LS/mutant-runner.sh"
if ! cmp -s "$RUNNER" "$LS/mutant-runner.sh" && bash -n "$LS/mutant-runner.sh"; then
  lt fail "" "$LS/mutant-runner.sh" "$LS/test-writer.sh"; rc=$?
  [ "$rc" -eq 0 ] && ok "(LT) MUTATION CONTROL: without the worker's find the writer goes unseen (the leg is falsifiable)" || no "(LT) mutant: rc=$rc: $(cat "$T/lt.out")"
else no "(LT) MUTATION CONTROL invalid (did not apply)"; fi

echo
echo "test-run-self-tests: $pass passed, $fail failed"
[ "$fail" -eq 0 ]
