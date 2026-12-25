#!/usr/bin/env bash
# test-ci-local.sh — offline self-test for scripts/ci-local.sh. Every arm drives a COPY of the
# script inside a fixture git repo in a mktemp dir (fixture ci.yml, fixture gates, the real
# run-self-tests.sh + hermetic-test-env.sh); the real repo and its suite are never run.
#
# Arms:
#   (P)  green fixture                → exit 0, every ci.yml gate (with its argument), the extra root
#                                       test and the loomwright test ran; "stamped"
#   (C)  same tree again              → exit 0 "PASS (cached)", NOTHING ran
#   (U)  an UNTRACKED file appears    → cache miss, re-runs; the vendor-coupling gate sees the file
#                                       via the temp index; the REAL index is left untouched;
#        MUTATION CONTROL: the same gate run against the real index → exit 1 (it can tell)
#   (F)  a gate fails under --force   → exit 1, and the old PASS stamp is removed: the next plain
#                                       run re-runs instead of reporting cached
#   (O)  origin/main moves            → cache miss (check-doc-currency reads the merge-base)
#   (M)  the tree changes mid-run     → PASS reported but "NOT cached"; the next run re-runs
#   (X)  another CLONE, same origin   → "PASS (cached)" from the shared repo-keyed pass dir, nothing
#                                       ran; the same clone re-pointed at another origin re-runs
#   (L)  every CI slot held by a live pid → waits (progress line), exit 1 after CI_LOCAL_LOCK_WAIT,
#                                       nothing ran; held by a dead pid → taken over ("is gone"), run
#                                       proceeds, slot released after
#   (J)  job share                    → SELF_TEST_JOBS = the slot's share; an explicit SELF_TEST_JOBS
#                                       is passed through unchanged
#   (Q)  waiter queued behind a holder that stamps the same tree → "PASS (cached)", nothing ran
#   (T)  TERM to a run queued for a slot → exit 143 within seconds (not after CI_LOCAL_LOCK_WAIT),
#                                       no ticket and no slot left under its pid, nothing ran
#   (B)  broken slot helper (stub)    → `dir` exits non-zero or prints nothing: exit 1 with the
#                                       dir-failure message, no acquire, nothing ran; a malformed
#                                       acquire answer: exit 1 "unexpected answer from", nothing ran,
#                                       the EXIT trap still calls `release --pid`; real helper restored
#   (LS) --list                       → key + cache status, exactly the ci.yml gates (with args) and the
#                                       plain tests in order, no temp wrapper paths, nothing ran;
#                                       a changed tree lists "cache: miss"
#   (H)  --help                       → the whole header de-commented, no code; still correct when the
#                                       first code line after the header changes
#   (LOC) caller has LANG=C.UTF-8 and no LC_ALL → a gate (early phase) and a pool test both see
#        LC_ALL=C; MUTATION CONTROL: a copy without the pin leaves LC_ALL unset in both
#   (Z)  ci.yml names no gates        → exit 1 (no green on zero gates)
#   (A)  unknown argument             → exit 2
#   (W)  wiring: ci-local.sh's loomwright glob line is the one run-self-tests.sh uses, and the real
#        ci.yml runs this self-test
#   (SD) static-gate drift (automate-speed/02): the REAL ci.yml, copied into a fixture whose every named
#        script is a stub — each `bash scripts/check-*.sh` line of its `static` job is an `early:` entry
#        of `--affected --list` (so a background worker's `--affected` run includes every static CI
#        gate); --list runs nothing, takes no slot, writes no stamp; MUTATION CONTROL: a copy that
#        excludes check-locale-prefix.sh from the early-set derivation is caught
# Run logs, --last, --affected:
#   (LG) a run's first and last output line name its log (PASS, FAIL, TERM while queued); the log
#        ends with its verdict line; a FAIL log holds the runner's FAIL banner (stderr captured)
#   (LA1) after a full run, --last prints that log + "PASS <log>", exit 0
#   (LA2) the tree changed → --last says stale-key, exit 1, and writes no git object, log or ticket
#   (LA3) a newer --affected log on the same tree is never what --last prints
#   (IN) a log cut off without a verdict (the TERMed queued run of (T)) → --last INCOMPLETE, exit 1
#   (QC) the (Q) waiter's post-slot cache hit leaves a log --last reports as PASS
#   (AF1) a changed loomwright/scripts/<x>.sh → --affected runs test-<x>.sh + the cheap gates
#        (check-* and validate-version, with arguments) and NOT the other tests nor test-check-*
#   (AF2) an unmapped change and a deleted test are listed under "not covered by --affected:"
#   (EA1) --early with a changed file runs the early set only (no mapped suite), never stamps, prints
#        `ci-local --early:` lines and the affected-only marker; (EA2) --early --list: early entries
#        only, nothing ran; (EA3) a red early entry ⇒ `ci-local --early: FAIL`, exit 1
#   (AF9) a parted suite: a changed <x>.sh or test-<x>.d/ part maps to test-<x>.sh AND its
#        test-<x>.<g>.sh pool entries; a changed pool entry maps to itself; MUTATION CONTROL: a copy
#        without the sibling expansion skips test-<x>.2.sh
#   (AF3) --affected never creates or removes a pass stamp (PASS and FAIL); MUTATION CONTROL: a copy
#        that stamps on PASS is caught by the same check
#   (AF4) a changed scripts/check-<x>.sh → its ci.yml-named test-check-<x>.sh runs
#   (E*) iq02 T05 early phase: (EL) the early set is DERIVED — non-test-*.sh ci.yml gates (a new
#        check-new.sh and a loomwright gen.sh --check join with no ci-local edit) + `# run-self-tests:
#        early` tests; a test-*.sh gate stays in the pool; (EM) MUTATION CONTROL: the marker removed ⇒
#        that test is in the pool; (ER) two early gates red ⇒ exit 1, every red early entry named, no
#        pool entry ran, the existing stamp removed, verdict `ci-local: FAIL … early gates failed`
#        last, --last says FAIL; (EG) green ⇒ every entry ran exactly once, early before pool,
#        stamped; (EX) MUTATION CONTROL: a copy that skips the early-red exit is caught; (AFC)
#        --affected runs the --check gate and the early-marked test; (AF8) early set and mapped set
#        both empty ⇒ the empty-plan refusal
#   (MJ) iq02 T08: the same gates written as a static / suite-matrix / aggregating-`ci` multi-job
#        ci.yml derive the SAME gate list; the shard and --list runner lines are never gates; an
#        aggregator `bash scripts/agg.sh` line WOULD be derived (the hazard the real file avoids)
#   (AF5) empty changed set → says so, still runs the cheap gates; (AF7) no origin/main → says so,
#        diffs against HEAD; (AF6) --affected --list: the plan, nothing ran, no log;
#        (AX) conflicting flags → exit 2
#   (UV) the (M) run's tree restored (its touched file removed) → --last reads that run's "NOT
#        cached" verdict as UNVERIFIED, exit 1 — never PASS
#   (RG) in a copy of the real tree, a changed doc and a new script: --affected runs every repo-wide gate
#   (PR) 25 seeded logs + one run → 20 remain, the run's own log survives, the oldest are gone;
#        no logs at all → --last says so, exit 1
#   (PA) 25 newer finished --affected logs never push the one full-run log out; --last still finds it
#   (PI) an in-flight log (no verdict, live owner pid) older than 20+ finished logs survives a run's
#        prune and the total is still 20 (one more finished log goes instead); a verdict-less log
#        with a dead owner is pruned
#   (PG) the run's own log removed mid-run → no verdict-only stub recreated, the removal is reported
#   (LM) --last never waits on the machine gate: a held machine mutex and a hanging load reader do
#        not slow it (still PASS, within 2 s)
#   (WT) --wait: nothing in flight → --last's answer at once; this tree's newest log in flight (live
#        owner pid, no verdict) → STILL-RUNNING exit 3 at CI_LOCAL_WAIT_MAX; the verdict lands while
#        it waits → that PASS, exit 0; the owner dies with no verdict → INCOMPLETE exit 1, no hang;
#        a bad CI_LOCAL_WAIT_MAX → exit 2; ci-local.sh never waits by process name (no pgrep/pkill)
# Leak gate (af/39g AC6) — a fixture test that can leave a process behind:
#   (LK1) no leak → "leak gate — clean (0 new processes survived)", PASS, stamped, armed with the
#        environment marker visible and the inherited-fd marker on
#   (LK2) leg (i), the real leaker's shape (detached `python3 <repo script> --port 0` listener) → FAIL,
#        survivor line, leak-gate verdict last, old stamp removed, survivor still alive (never signalled)
#   (LK3) leg (ii), a nohup'd grandchild whose command line is only `sleep 271` → FAIL, exactly that
#        survivor, and the verdict reaches the capturing caller within seconds (fds 3/4 closed)
#   (LK4) an unrelated listener started by the harness mid-run → "not attributable … (not failed)", PASS
#   (LK5) lsof absent → "listeners unchecked (lsof absent)", the environment marker still FAILs leg (i);
#        MUTATION CONTROL: the LOOMWRIGHT_CI_LOCAL_RUN export deleted ⇒ the leak passes
#   (LK6) every leak-gate `ps` snapshot fails (PATH stub) → FAIL closed before the suite, stamp removed
#   (LK7) env-blind `ps` (stub) + no lsof → "leak gate — unverifiable (ps cannot show the environment)",
#        not failed (the one documented fail-open)
#   (LK8) env-blind `ps` + lsof → the inherited-fd marker alone FAILs leg (ii) (macOS hides a platform
#        binary's environment); MUTATION CONTROL: the fd-9 open deleted ⇒ the leak passes
#   (LK9) a bad CI_LOCAL_LEAK_SETTLE → exit 2
#   (LK10) the early phase red → the gate still reports, the early-red verdict stands
#   (LK11) only the AFTER-suite snapshot fails (PATH stub armed by the suite) → FAIL, stamp removed
#   (LK12) --affected with leg (ii) leaking → the --affected leak verdict, no stamp
#   (LK13) --affected, every leak-gate snapshot fails → FAIL closed before the suite, nothing ran
#   (LK14) --affected, only the after-suite snapshot fails → the --affected snapshot-failed verdict
#   (LK15-LK17) an lsof stub that hangs (`exec sleep 30`) on every call / only the after-suite listener
#        read / only the `-t` fd-holder probe → the run returns within CI_LOCAL_LSOF_BOUND per call,
#        names the unchecked half, no survivor, no leak verdict, PASS
#   (LK18) CI_LOCAL_LSOF_BOUND=0 → exit 2
#   Every leaked pid is recorded and stopped by kill_leaks (also on EXIT).
# Slot state lives under a sandboxed XDG_STATE_HOME: an inner fixture run must never queue on the
# real shared pool that an outer ci-local.sh run is holding (that would deadlock it). The machine
# gate is sandboxed the same way (LOOMWRIGHT_MACHINE_STATE_DIR) and its reader pinned to a fixture
# that answers ok (LOOMWRIGHT_MACHINE_LOAD_CMD), so a loaded dev machine never holds these fixture
# runs and they never touch the real machine-wide holders list.
. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/../loomwright/scripts/hermetic-test-env.sh"
set -uo pipefail
# Every fixture git call (incl. the static-gate drift leg's commit) must hit the fixture repo, never a
# repo a caller's exported GIT_DIR / GIT_INDEX_FILE names.
unset GIT_DIR GIT_WORK_TREE GIT_INDEX_FILE GIT_COMMON_DIR GIT_OBJECT_DIRECTORY GIT_ALTERNATE_OBJECT_DIRECTORIES GIT_NAMESPACE

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$HERE/.." && pwd)"
SUT="$HERE/ci-local.sh"
[ -f "$SUT" ] || { echo "test-ci-local: $SUT not found" >&2; exit 1; }

tmp="$(mktemp -d "${TMPDIR:-/tmp}/ci-local-test.XXXXXX")"
sleeper=""
# The leak-gate legs record every process they leave behind in $LK/pids; kill_leaks stops them all
# (TERM, a bounded wait, then KILL), so no leg leaves a stray process on the machine.
LK="$tmp/leak"
kill_leaks() {
  local p i alive
  [ -s "$LK/pids" ] || return 0
  while IFS= read -r p; do if [ -n "$p" ]; then kill "$p" 2>/dev/null; fi; done < "$LK/pids"
  i=0
  while [ "$i" -lt 50 ]; do
    alive=0
    while IFS= read -r p; do if [ -n "$p" ] && kill -0 "$p" 2>/dev/null; then alive=1; fi; done < "$LK/pids"
    if [ "$alive" -eq 0 ]; then break; fi
    sleep 0.1; i=$((i + 1))
  done
  while IFS= read -r p; do if [ -n "$p" ]; then kill -KILL "$p" 2>/dev/null; fi; done < "$LK/pids"
  : > "$LK/pids"
}
trap '[ -n "$sleeper" ] && kill "$sleeper" 2>/dev/null; kill_leaks; rm -rf "$tmp"' EXIT
export XDG_STATE_HOME="$tmp/state"
# The outer run exports its own job share / slot knobs; every arm here starts from a clean slate.
unset SELF_TEST_JOBS LOOMWRIGHT_CI_SLOTS LOOMWRIGHT_CI_CPUS LOOMWRIGHT_CI_SLOT_PRINT_EVERY CI_LOCAL_LOCK_WAIT \
  CI_LOCAL_WAIT_MAX CI_LOCAL_WAIT_POLL
export LOOMWRIGHT_CI_SLOT_POLL=0.2
export LOOMWRIGHT_MACHINE_STATE_DIR="$tmp/machine" LOOMWRIGHT_MACHINE_LOAD_CMD="$tmp/load.sh"
printf '%s\n' 'if [ -f "$(dirname "$0")/load.hang" ]; then sleep 8; fi' 'echo load1=1.00' 'echo state=ok' > "$tmp/load.sh"
ORIGIN_URL="https://example.invalid/fixture/repo.git"

pass=0; fail=0
ok() { pass=$((pass + 1)); echo "ok   $1"; }
no() { fail=$((fail + 1)); echo "FAIL $1"; }

R="$tmp/repo"
export FIXTURE_LOG="$tmp/ran.log"

# build_fixture — a minimal repo shaped like this one.
build_fixture() {
  rm -rf "$R"; mkdir -p "$R/.github/workflows" "$R/scripts" "$R/loomwright/scripts"
  cp "$SUT" "$R/scripts/ci-local.sh"
  cp "$REPO_ROOT/loomwright/scripts/run-self-tests.sh" "$REPO_ROOT/loomwright/scripts/hermetic-test-env.sh" \
     "$REPO_ROOT/loomwright/scripts/ci-slot.sh" "$REPO_ROOT/loomwright/scripts/machine-load.sh" "$R/loomwright/scripts/"
  cat > "$R/.github/workflows/ci.yml" <<'YML'
jobs:
  ci:
    steps:
      - run: |
          bash scripts/check-a.sh --self-test
          bash scripts/check-a.sh
      - run: bash scripts/check-vendor-coupling.sh
YML
  cat > "$R/scripts/check-a.sh" <<'SH'
echo "check-a ${1:-plain}" >> "$FIXTURE_LOG"
exit "${FIXTURE_FAIL_A:-0}"
SH
  # Mirrors the real gate's blind spot: it only sees what `git ls-files` lists.
  cat > "$R/scripts/check-vendor-coupling.sh" <<'SH'
echo "vendor" >> "$FIXTURE_LOG"
[ ! -f scripts/new-untracked.txt ] || grep -qx scripts/new-untracked.txt < <(git ls-files)
SH
  echo 'echo "extra" >> "$FIXTURE_LOG"' > "$R/scripts/test-extra.sh"
  cat > "$R/loomwright/scripts/test-one.sh" <<'SH'
echo "one" >> "$FIXTURE_LOG"
[ -z "${FIXTURE_TOUCH:-}" ] || echo "changed $$" > "$(dirname "$0")/../../touched.txt"
[ -z "${FIXTURE_RMLOGS:-}" ] || rm -f "$FIXTURE_RMLOGS"/*.log
exit 0
SH
  ( cd "$R" && git init -q && git config user.email t@t && git config user.name t \
      && git add -A && git commit -qm fixture && git update-ref refs/remotes/origin/main HEAD \
      && git remote add origin "$ORIGIN_URL" )
}

run() { : > "$FIXTURE_LOG"; out="$(cd "$R" && bash scripts/ci-local.sh "$@" 2>&1)"; rc=$?; }
ran() { grep -qx "$1" "$FIXTURE_LOG"; }
slot() { (cd "$R" && bash loomwright/scripts/ci-slot.sh "$@"); }
# has PAT — `grep -q` on a here-string, never a pipe (test-no-pipefail-grep-q.sh).
has() { grep -q "$1" <<<"$out"; }
hasf() { grep -qF -- "$1" <<<"$out"; }
# Run-log helpers: the log path a run named on its first line; its first/last output lines; the
# log's own last content line (its verdict).
first_line() { sed -n '1p' <<<"$out"; }
last_line() { sed -n '$p' <<<"$out"; }
logpath() { first_line | sed -n 's/^ci-local: log //p'; }
names_log() { local p; p="$(logpath)"; [ -n "$p" ] && [ -f "$p" ] && [ "$(last_line)" = "ci-local: log $p" ]; }
log_verdict() { awk 'NF { l = $0 } END { print l }' "$1"; }
nlogs() { ls "$state/runs" 2>/dev/null | wc -l | tr -d ' '; }

build_fixture
state="$(slot dir)"
case "$state" in "$tmp/state/"*) ok "(S) slot state is inside the sandboxed XDG_STATE_HOME" ;;
  *) no "(S) slot state escaped the sandbox: $state"; exit 1 ;; esac

# (P)
run
if [ "$rc" -eq 0 ] && ran "check-a --self-test" && ran "check-a plain" && ran vendor && ran extra && ran one \
   && has "stamped"; then ok "(P) green: every gate + test ran, stamped"
else no "(P) rc=$rc log=[$(tr '\n' ' ' < "$FIXTURE_LOG")] out=$out"; fi
if [ -z "$(sort "$FIXTURE_LOG" | uniq -d)" ] && [ "$(wc -l < "$FIXTURE_LOG" | tr -d ' ')" = 5 ]; then
  ok "(P) every full-plan entry ran exactly once across the early phase and the pool"
else no "(P) duplicate or missing entries: [$(tr '\n' ' ' < "$FIXTURE_LOG")]"; fi

# (LG) — the (P) run named its log first and last; the log ends with the verdict line.
plog="$(logpath)"
case "$plog" in "$state/runs/"*-[0-9]*T[0-9]*Z-[0-9]*.log) pname_ok=1 ;; *) pname_ok=0 ;; esac
if names_log && [ "$pname_ok" -eq 1 ] && [ "$(log_verdict "$plog")" = "$(grep '^ci-local: PASS after' <<<"$out")" ] \
   && grep -q '^ci-local: PASS after .* stamped' "$plog"; then
  ok "(LG) PASS run: first + last line name <state>/runs/<key>-<ts>-<pid>.log; it ends with the verdict"
else no "(LG) pass: log=[$plog] verdict=[$( [ -f "$plog" ] && log_verdict "$plog")] out=$out"; fi
# (3D) iq02 T04 3d: the run log's line 2 names HEAD sha + branch; stdout never carries it
_hsha="$(cd "$R" && git rev-parse HEAD 2>/dev/null)"; _hbr="$(cd "$R" && git symbolic-ref --short -q HEAD 2>/dev/null || echo detached)"
if [ "$(sed -n '2p' "$plog" 2>/dev/null)" = "ci-local: head $_hsha $_hbr" ] && ! has '^ci-local: head '; then
  ok "(3D) run log line 2 = 'ci-local: head <HEAD sha> <branch>'; not on stdout"
else no "(3D) head line: [$(sed -n '2p' "$plog" 2>/dev/null)] want [ci-local: head $_hsha $_hbr]"; fi

# (LA1) — --last reads that log back, runs nothing.
run --last
if [ "$rc" -eq 0 ] && [ "$(last_line)" = "ci-local --last: PASS $plog" ] && hasf "stamped; re-running" && [ ! -s "$FIXTURE_LOG" ]; then
  ok "(LA1) --last after a full run: that log + 'PASS <log>', exit 0, nothing ran"
else no "(LA1) rc=$rc plog=$plog out=$out"; fi

# (LM) — --last never waits on the machine gate.
sleep 60 & lm_holder=$!
mkdir -p "$tmp/machine"; ln -s "$lm_holder" "$tmp/machine/mutex.lnk"; touch "$tmp/load.hang"
t0=$(date +%s); run --last; el=$(( $(date +%s) - t0 ))
if [ "$rc" -eq 0 ] && [ "$el" -le 2 ] && [ "$(last_line)" = "ci-local --last: PASS $plog" ]; then
  ok "(LM) --last with the machine mutex held and a hanging reader: PASS in ${el}s"
else no "(LM) rc=$rc ${el}s out=$out"; fi
rm -f "$tmp/machine/mutex.lnk" "$tmp/load.hang"; kill "$lm_holder" 2>/dev/null; wait "$lm_holder" 2>/dev/null

# (WT) --wait. A seeded log for the (P) tree's key, newer than every real log, plays a run still in
# flight: its owner pid is a live sleeper and it has no verdict line yet.
b="${plog##*/}"; b="${b%.log}"; b="${b%-*}"; pkey="${b%-*}"
t0=$(date +%s); run --wait; el=$(( $(date +%s) - t0 ))
if [ "$rc" -eq 0 ] && [ "$el" -le 2 ] && [ "$(last_line)" = "ci-local --last: PASS $plog" ] && ! has "waiting" \
   && [ ! -s "$FIXTURE_LOG" ]; then ok "(WT) --wait with nothing in flight: --last's PASS at once, nothing ran"
else no "(WT) idle: rc=$rc ${el}s out=$out"; fi
sleep 60 & sleeper=$!
wlog="$state/runs/$pkey-29990101T000000Z-$sleeper.log"
echo "ci-local: log $wlog" > "$wlog"
t0=$(date +%s); CI_LOCAL_WAIT_MAX=1 CI_LOCAL_WAIT_POLL=0.2 run --wait; el=$(( $(date +%s) - t0 ))
if [ "$rc" -eq 3 ] && [ "$el" -le 4 ] && [ "$(last_line)" = "ci-local --wait: STILL-RUNNING after 1s — call --wait again $wlog" ]; then
  ok "(WT) --wait on an in-flight run: STILL-RUNNING, exit 3 at the deadline (${el}s)"
else no "(WT) deadline: rc=$rc ${el}s out=$out"; fi
( sleep 1; echo "ci-local: PASS after 1s — stamped; re-running on this exact tree is instant" >> "$wlog" ) &
wt_writer=$!
CI_LOCAL_WAIT_MAX=20 CI_LOCAL_WAIT_POLL=0.2 run --wait
wait "$wt_writer" 2>/dev/null
if [ "$rc" -eq 0 ] && has "^ci-local --wait: waiting" && [ "$(last_line)" = "ci-local --last: PASS $wlog" ]; then
  ok "(WT) --wait while the verdict lands: waits, then that run's PASS, exit 0"
else no "(WT) lands: rc=$rc out=$out"; fi
echo "ci-local: log $wlog" > "$wlog"
( sleep 1; kill "$sleeper" ) &
wt_killer=$!
t0=$(date +%s); CI_LOCAL_WAIT_MAX=20 CI_LOCAL_WAIT_POLL=0.2 run --wait; el=$(( $(date +%s) - t0 ))
wait "$wt_killer" 2>/dev/null; wait "$sleeper" 2>/dev/null; sleeper=""
if [ "$rc" -eq 1 ] && [ "$el" -le 6 ] && [ "$(last_line)" = "ci-local --last: INCOMPLETE $wlog" ]; then
  ok "(WT) --wait when the owner dies with no verdict: INCOMPLETE, exit 1, no hang (${el}s)"
else no "(WT) owner died: rc=$rc ${el}s out=$out"; fi
rm -f "$wlog"
CI_LOCAL_WAIT_MAX=soon run --wait
if [ "$rc" -eq 2 ] && has "CI_LOCAL_WAIT_MAX must be"; then ok "(WT) a non-integer CI_LOCAL_WAIT_MAX: exit 2"
else no "(WT) bad deadline: rc=$rc out=$out"; fi
# Code lines only: the header names the `pgrep -f` trap it avoids.
if ! grep -qE 'pgrep|pkill' <<<"$(grep -v '^[[:space:]]*#' "$SUT")"; then ok "(WT) ci-local.sh never waits on a process name (no pgrep/pkill in code)"
else no "(WT) ci-local.sh uses pgrep/pkill — a name match can match its own waiter"; fi

# (LA2) — the tree changed: stale-key, and --last writes no git object (its key hashing goes to a
# temp object dir), no log and no slot ticket.
echo stale > "$R/stale-probe.txt"
objs_before="$(find "$R/.git/objects" -type f | wc -l | tr -d ' ')"; logs_before="$(nlogs)"
run --last
objs_after="$(find "$R/.git/objects" -type f | wc -l | tr -d ' ')"
if [ "$rc" -eq 1 ] && grep -q "^ci-local --last: stale-key (log key [^ ]*, current key [^ ]*) $plog\$" <<<"$(last_line)" \
   && [ ! -s "$FIXTURE_LOG" ]; then ok "(LA2) changed tree: --last says stale-key, exit 1, nothing ran"
else no "(LA2) rc=$rc out=$out"; fi
if [ "$objs_before" = "$objs_after" ] && [ "$logs_before" = "$(nlogs)" ] && [ -z "$(ls "$state/tickets")" ]; then
  ok "(LA2) --last wrote no git object, no log, no ticket"
else no "(LA2) writes: objects $objs_before→$objs_after logs $logs_before→$(nlogs) tickets=[$(ls "$state/tickets")]"; fi
rm -f "$R/stale-probe.txt"

# (C)
run
if [ "$rc" -eq 0 ] && has "PASS (cached)" && [ ! -s "$FIXTURE_LOG" ]; then ok "(C) unchanged tree: cached, nothing ran"
else no "(C) rc=$rc log=[$(tr '\n' ' ' < "$FIXTURE_LOG")] out=$out"; fi
if [ "$(nlogs)" = 1 ] && ! has "^ci-local: log "; then ok "(LG) a cached PASS found before the slot writes no log"
else no "(LG) cached run: logs=$(nlogs) out=$out"; fi

# (X) — a second clone of the same origin on the identical tree shares the pass stamp.
R2="$tmp/clone"
git clone -q "$R" "$R2" && ( cd "$R2" && git remote set-url origin "$ORIGIN_URL" \
  && git update-ref refs/remotes/origin/main "$(git -C "$R" rev-parse refs/remotes/origin/main)" )
: > "$FIXTURE_LOG"; out="$(cd "$R2" && bash scripts/ci-local.sh 2>&1)"; rc=$?
if [ "$rc" -eq 0 ] && has "PASS (cached)" && [ ! -s "$FIXTURE_LOG" ]; then ok "(X) another clone, same origin: PASS (cached), nothing ran"
else no "(X) rc=$rc log=[$(tr '\n' ' ' < "$FIXTURE_LOG")] out=$out"; fi
( cd "$R2" && git remote set-url origin "https://example.invalid/other/repo.git" )
: > "$FIXTURE_LOG"; out="$(cd "$R2" && bash scripts/ci-local.sh 2>&1)"; rc=$?
if [ "$rc" -eq 0 ] && ran one && ! has "cached"; then ok "(X) same clone, different origin: own cache, re-ran"
else no "(X) other origin: rc=$rc out=$out"; fi
rm -rf "$R2"

# (U)
echo new > "$R/scripts/new-untracked.txt"
run
if [ "$rc" -eq 0 ] && ran vendor && ! has "cached"; then ok "(U) untracked file: cache miss, vendor gate saw it via the temp index"
else no "(U) rc=$rc out=$out"; fi
if ( cd "$R" && git diff --cached --quiet && ! git ls-files --error-unmatch scripts/new-untracked.txt >/dev/null 2>&1 ); then
  ok "(U) real index untouched (file still untracked, nothing staged)"
else no "(U) the real index was modified"; fi
if ( cd "$R" && bash scripts/check-vendor-coupling.sh ) >/dev/null 2>&1; then
  no "(U) MUTATION CONTROL: fixture gate passed against the real index — (U) proves nothing"
else ok "(U) MUTATION CONTROL: same gate against the real index fails"; fi

# (F)
FIXTURE_FAIL_A=1 run --force
if [ "$rc" -eq 1 ] && has "FAIL"; then ok "(F) failing gate under --force: exit 1"
else no "(F) rc=$rc out=$out"; fi
flog="$(logpath)"
if names_log && grep -q '^ci-local: FAIL after' <<<"$(log_verdict "$flog")" \
   && grep -q '^================ FAIL (exit 1): .*check-a' "$flog"; then
  ok "(LG) FAIL run: first + last line name the log; it holds the runner's FAIL banner and ends with the FAIL verdict"
else no "(LG) fail: log=[$flog] out=$out"; fi
run
if [ "$rc" -eq 0 ] && ran "check-a plain" && ! has "cached"; then ok "(F) the failure removed the old PASS stamp: next run re-ran"
else no "(F) next run: rc=$rc out=$out"; fi

# (O)
( cd "$R" && git add -A && git commit -qm more && git update-ref refs/remotes/origin/main HEAD )
run; run
if [ "$rc" -eq 0 ] && has "PASS (cached)"; then :; else no "(O) setup: second run not cached: $out"; fi
# A never-seen base (not HEAD~1: an earlier arm already stamped that tree against it).
( cd "$R" && git update-ref refs/remotes/origin/main "$(git commit-tree 'HEAD^{tree}' -p HEAD -m side)" )
run
if [ "$rc" -eq 0 ] && ran one && ! has "cached"; then ok "(O) origin/main moved: cache miss, re-ran"
else no "(O) rc=$rc out=$out"; fi

# (M)
FIXTURE_TOUCH=1 run --force
if [ "$rc" -eq 0 ] && has "NOT cached"; then ok "(M) tree changed mid-run: PASS not cached"
else no "(M) rc=$rc out=$out"; fi
mlog="$(logpath)"
run
if [ "$rc" -eq 0 ] && ran one && ! has "PASS (cached)"; then ok "(M) next run re-ran"
else no "(M) next run: rc=$rc out=$out"; fi
# (UV) — back on the (M) run's starting tree (the next run above logged the touched tree, so the (M)
# log is the newest for this key): its "NOT cached" verdict is not a PASS --last may report.
rm -f "$R/touched.txt"
run --last
if [ "$rc" -eq 1 ] && [ "$(last_line)" = "ci-local --last: UNVERIFIED (tree changed during the run — result not cached) $mlog" ] \
   && ! has "last: PASS" && [ ! -s "$FIXTURE_LOG" ]; then ok "(UV) --last on a tree-moved run's log: UNVERIFIED, exit 1"
else no "(UV) rc=$rc mlog=$mlog out=$out"; fi

# (L) — one slot, held by a live process whose own acquire call has already exited.
sleep 30 & sleeper=$!
LOOMWRIGHT_CI_SLOTS=1 slot acquire holder --pid "$sleeper" >/dev/null
LOOMWRIGHT_CI_SLOTS=1 CI_LOCAL_LOCK_WAIT=1 run --force
if [ "$rc" -eq 1 ] && has "giving up" && has "waiting for a CI slot — position 1, holders: holder (" \
   && [ ! -s "$FIXTURE_LOG" ]; then ok "(L) live holder: waited with a progress line, then exit 1, nothing ran"
else no "(L) live: rc=$rc out=$out"; fi
kill "$sleeper" 2>/dev/null; wait "$sleeper" 2>/dev/null; sleeper=""
LOOMWRIGHT_CI_SLOTS=1 run --force
held="$(ls "$state/slots")"
if [ "$rc" -eq 0 ] && has "is gone" && ran one && [ -z "$held" ]; then ok "(L) dead holder: slot taken over, run passed, slot released"
else no "(L) dead: rc=$rc slots_left=[$held] out=$out"; fi
if [ ! -e "$R/.git/loomwright-ci-local" ]; then ok "(L) no per-clone loomwright-ci-local dir is created"
else no "(L) the per-clone loomwright-ci-local dir still exists"; fi

# (LS) — the (L) run above stamped the current tree.
ls_logs="$(nlogs)"
run --list
if [ "$rc" -eq 0 ] && has "^key: " && has "^cache: PASS stamped" && [ ! -s "$FIXTURE_LOG" ]; then ok "(LS) --list: key + cached status, nothing ran"
else no "(LS) rc=$rc log=[$(tr '\n' ' ' < "$FIXTURE_LOG")] out=$out"; fi
want_gates=$'gate: scripts/check-a.sh --self-test\ngate: scripts/check-a.sh\ngate: scripts/check-vendor-coupling.sh'
want_tests=$'test: scripts/test-extra.sh\ntest: loomwright/scripts/test-one.sh'
if [ "$(grep '^gate: ' <<<"$out")" = "$want_gates" ] && [ "$(grep '^test: ' <<<"$out")" = "$want_tests" ]; then
  ok "(LS) --list: exactly the ci.yml gates (with arguments) and the plain tests, in order"
else no "(LS) plan lines: $out"; fi
if has "/gates/"; then no "(LS) --list leaked a temp gate-wrapper path: $out"; else ok "(LS) --list hides the temp gate wrappers"; fi
if [ "$(nlogs)" = "$ls_logs" ] && ! has "^ci-local: log "; then ok "(LS) --list writes no run log"
else no "(LS) --list wrote a log: $ls_logs→$(nlogs)"; fi
echo x > "$R/list-probe.txt"
run --list
if [ "$rc" -eq 0 ] && has "^cache: miss" && [ ! -s "$FIXTURE_LOG" ]; then ok "(LS) --list on a changed tree: cache miss, nothing ran"
else no "(LS) changed tree: rc=$rc out=$out"; fi
rm -f "$R/list-probe.txt"

# (J)
LOOMWRIGHT_CI_SLOTS=2 LOOMWRIGHT_CI_CPUS=12 run --force
if [ "$rc" -eq 0 ] && has "CI slot 1, 6 jobs" && has "(6 at a time)"; then ok "(J) SELF_TEST_JOBS = the slot's share (12 CPUs / 2 slots = 6)"
else no "(J) share: rc=$rc out=$out"; fi
SELF_TEST_JOBS=3 LOOMWRIGHT_CI_SLOTS=2 LOOMWRIGHT_CI_CPUS=12 run --force
if [ "$rc" -eq 0 ] && has "(3 at a time)" && ! has "(6 at a time)"; then ok "(J) an explicit SELF_TEST_JOBS is passed through unchanged"
else no "(J) explicit: rc=$rc out=$out"; fi

# (Q) — a waiter whose holder stamps the very tree it is waiting to verify.
echo q > "$R/q-probe.txt"
qkey="$(cd "$R" && bash scripts/ci-local.sh --list 2>/dev/null | sed -n 's/^key: //p')"
sleep 30 & sleeper=$!
LOOMWRIGHT_CI_SLOTS=1 slot acquire holder --pid "$sleeper" >/dev/null
: > "$FIXTURE_LOG"
( cd "$R" && LOOMWRIGHT_CI_SLOTS=1 CI_LOCAL_LOCK_WAIT=30 bash scripts/ci-local.sh > "$tmp/q.out" 2>&1; echo "$?" > "$tmp/q.rc" ) &
qpid=$!
i=0
while ! grep -q '"waiters":\[{' <<<"$(slot status --json)" && [ "$i" -lt 150 ]; do sleep 0.1; i=$((i + 1)); done
[ -n "$qkey" ] && date '+%Y-%m-%dT%H:%M:%S%z' > "$state/pass/$qkey"
slot release --pid "$sleeper"
wait "$qpid"
kill "$sleeper" 2>/dev/null; wait "$sleeper" 2>/dev/null; sleeper=""
out="$(cat "$tmp/q.out")"
if [ -n "$qkey" ] && [ "$(cat "$tmp/q.rc")" = 0 ] && has "waiting for a CI slot" && has "PASS (cached)" && [ ! -s "$FIXTURE_LOG" ]; then
  ok "(Q) waiter behind a holder that stamped the same tree: PASS (cached), nothing ran"
else no "(Q) key=$qkey rc=$(cat "$tmp/q.rc") log=[$(tr '\n' ' ' < "$FIXTURE_LOG")] out=$out"; fi
# (QC) — that waiter's log ends with the cached verdict, which --last reports as PASS.
qlog="$(logpath)"
if names_log && grep -q '^ci-local: PASS (cached)' <<<"$(log_verdict "$qlog")"; then
  run --last
  if [ "$rc" -eq 0 ] && [ "$(last_line)" = "ci-local --last: PASS $qlog" ]; then
    ok "(QC) post-slot cache hit: log ends 'PASS (cached)', --last reports PASS"
  else no "(QC) --last: rc=$rc out=$out"; fi
else no "(QC) waiter log=[$qlog] out=$out"; fi
rm -f "$R/q-probe.txt"

# (T) — TERM to a run queued for a slot exits at once (not after CI_LOCAL_LOCK_WAIT), leaves no ticket.
echo t > "$R/t-probe.txt"
sleep 60 & sleeper=$!
LOOMWRIGHT_CI_SLOTS=1 slot acquire holder --pid "$sleeper" >/dev/null
: > "$FIXTURE_LOG"
( cd "$R" && LOOMWRIGHT_CI_SLOTS=1 CI_LOCAL_LOCK_WAIT=60 exec bash scripts/ci-local.sh > "$tmp/t.out" 2>&1 ) &
tpid=$!
i=0
while ! grep -q "\"waiters\":\[{\"ticket\":[0-9]*,\"pid\":$tpid," <<<"$(slot status --json)" && [ "$i" -lt 150 ]; do sleep 0.1; i=$((i + 1)); done
queued=$i
kill -TERM "$tpid" 2>/dev/null
i=0
while kill -0 "$tpid" 2>/dev/null && [ "$i" -lt 50 ]; do sleep 0.1; i=$((i + 1)); done
if kill -0 "$tpid" 2>/dev/null; then trc="still-running"; kill -KILL "$tpid" 2>/dev/null; wait "$tpid" 2>/dev/null
else wait "$tpid"; trc=$?; fi
tickets="$(ls "$state/tickets")"
tslots="$(grep -lx "$tpid" "$state"/slots/*/info 2>/dev/null || true)"
slot release --pid "$sleeper"
kill "$sleeper" 2>/dev/null; wait "$sleeper" 2>/dev/null; sleeper=""
if [ "$queued" -lt 150 ] && [ "$trc" = 143 ] && [ -z "$tickets" ] && [ -z "$tslots" ] && [ ! -s "$FIXTURE_LOG" ]; then
  ok "(T) TERM to a queued run: exit 143 within 5s, no ticket or slot left, nothing ran"
else no "(T) queued_polls=$queued rc=$trc tickets=[$tickets] slots=[$tslots] out=$(cat "$tmp/t.out")"; fi
# (LG)/(IN) — the TERMed run still named its log first and last; that log has no verdict line, so
# --last (same tree) reports it INCOMPLETE, never PASS.
out="$(cat "$tmp/t.out")"
tlog="$(logpath)"
if names_log && ! grep -qE '^ci-local: (PASS|FAIL)' "$tlog"; then ok "(LG) TERM while queued: first + last line name the log; no verdict in it"
else no "(LG) term: log=[$tlog] out=$out"; fi
run --last
if [ "$rc" -eq 1 ] && [ "$(last_line)" = "ci-local --last: INCOMPLETE $tlog" ] && ! has "last: PASS"; then
  ok "(IN) a log cut off without a verdict: --last INCOMPLETE, exit 1"
else no "(IN) rc=$rc tlog=$tlog out=$out"; fi
rm -f "$R/t-probe.txt"

# (B) — a broken slot helper: the fixture's ci-slot.sh is swapped for a stub that logs every call.
stub_log="$tmp/stub.log"
cat > "$R/loomwright/scripts/ci-slot.sh" <<'SH'
echo "$*" >> "$STUB_LOG"
case "$1:$STUB_MODE" in
  dir:dir-fail)  exit 3 ;;
  dir:dir-empty) exit 0 ;;
  dir:*)         echo "$STUB_STATE" ;;
  acquire:*)     echo "slot=1 jobs=abc"; exit 0 ;;
esac
exit 0
SH
for mode in dir-fail dir-empty; do
  : > "$stub_log"
  STUB_LOG="$stub_log" STUB_MODE="$mode" run --force
  if [ "$rc" -eq 1 ] && has "ci-slot.sh dir failed" && [ ! -s "$FIXTURE_LOG" ] && ! grep -q '^acquire' "$stub_log"; then
    ok "(B) slot helper 'dir' $mode: exit 1, dir-failure message, nothing ran, no acquire"
  else no "(B) $mode: rc=$rc calls=[$(tr '\n' ' ' < "$stub_log")] out=$out"; fi
done
: > "$stub_log"
STUB_LOG="$stub_log" STUB_MODE=bad-acquire STUB_STATE="$tmp/stub-state" run --force
if [ "$rc" -eq 1 ] && has "unexpected answer from loomwright/scripts/ci-slot.sh: 'slot=1 jobs=abc'" \
   && [ ! -s "$FIXTURE_LOG" ] && grep -qE '^release --pid [0-9]+$' "$stub_log"; then
  ok "(B) malformed acquire answer: exit 1 'unexpected answer from', nothing ran, EXIT trap released"
else no "(B) bad-acquire: rc=$rc calls=[$(tr '\n' ' ' < "$stub_log")] out=$out"; fi
cp "$REPO_ROOT/loomwright/scripts/ci-slot.sh" "$R/loomwright/scripts/ci-slot.sh"
rm -rf "$tmp/stub-state" "$stub_log"
if ( cd "$R" && git diff --quiet -- loomwright/scripts/ci-slot.sh ); then ok "(B) real slot helper restored for later arms"
else no "(B) the fixture's ci-slot.sh was not restored"; fi

# (H)
run --help
if [ "$rc" -eq 0 ] && has "^ci-local.sh — " && has "^usage: ci-local.sh" && has "^Self-test: scripts/test-ci-local.sh" \
   && ! has "^#" && ! has "set -euo"; then ok "(H) --help: the whole header, de-commented, no code"
else no "(H) rc=$rc out=$out"; fi
if has "^  --affected  " && has "^  --early  " && has "^  --last  " && has "^usage: ci-local.sh .*--affected.*--last"; then ok "(H) --help documents --affected and --last"
else no "(H) --affected/--last missing from --help: $out"; fi
# The header ends at the first non-comment line, whatever that line is — not at a literal `set -euo`.
sed 's/^set -euo pipefail$/set -eu -o pipefail/' "$R/scripts/ci-local.sh" > "$R/scripts/ci-local-variant.sh"
out="$(cd "$R" && bash scripts/ci-local-variant.sh --help 2>&1)"; rc=$?
if [ "$rc" -eq 0 ] && has "^Self-test: scripts/test-ci-local.sh" && ! has "set -eu" && ! has "shopt"; then ok "(H) --help survives a changed first code line"
else no "(H) variant: rc=$rc out=$out"; fi
rm -f "$R/scripts/ci-local-variant.sh"

# --- --affected, --last selection, pruning ------------------------------------------------------------
# Setup: a library script with its own suite, an unrelated suite, a cheap validate-version gate and a
# ci.yml-named test-check-a.sh — committed, and origin/main moved there, so the changed set is empty.
cat >> "$R/.github/workflows/ci.yml" <<'YML'
      - run: bash scripts/test-check-a.sh
      - run: bash scripts/validate-version.sh
YML
echo 'echo "test-check-a" >> "$FIXTURE_LOG"' > "$R/scripts/test-check-a.sh"
echo 'echo "validate" >> "$FIXTURE_LOG"' > "$R/scripts/validate-version.sh"
echo ': library' > "$R/loomwright/scripts/one.sh"
echo 'echo "two" >> "$FIXTURE_LOG"' > "$R/loomwright/scripts/test-two.sh"
( cd "$R" && git add -A && git commit -qm affected-fixture && git update-ref refs/remotes/origin/main HEAD )
marker="affected-only — not a CI result; GitHub CI runs the full suite on the PR"
cheap_ran() { ran "check-a --self-test" && ran "check-a plain" && ran vendor && ran validate; }
# The marker is the line right before the closing log-path line.
marker_last() { [ "$(awk '{ p = c; c = $0 } END { print p }' <<<"$out")" = "$marker" ] && names_log; }
stamp_free() { [ -z "$(ls "$state/pass")" ]; }

# (AF5)
run --affected
if [ "$rc" -eq 0 ] && has "the changed set is empty" && cheap_ran && ! ran one && ! ran two && ! ran extra \
   && ! ran test-check-a && marker_last; then ok "(AF5) empty changed set: says so, ran the cheap gates only"
else no "(AF5) rc=$rc log=[$(tr '\n' ' ' < "$FIXTURE_LOG")] out=$out"; fi

# (AF1)
echo ': edited' >> "$R/loomwright/scripts/one.sh"
run --affected
alog="$(logpath)"
if [ "$rc" -eq 0 ] && hasf "loomwright/scripts/one.sh ⇒ loomwright/scripts/test-one.sh" && ran one && cheap_ran \
   && ! ran two && ! ran extra && ! ran test-check-a && ! has "not covered by --affected:" && marker_last; then
  ok "(AF1) changed loomwright script: its test + check-*/validate-version gates ran, no other test"
else no "(AF1) rc=$rc log=[$(tr '\n' ' ' < "$FIXTURE_LOG")] out=$out"; fi
case "$alog" in "$state/runs/"*-affected.log) ok "(AF1) the run log is named …-affected.log" ;;
  *) no "(AF1) affected log name: [$alog]" ;; esac

# (AF6) — same changed tree, --list: the plan only.
logs_before="$(nlogs)"
run --affected --list
want_aplan=$'gate: scripts/check-a.sh --self-test\ngate: scripts/check-a.sh\ngate: scripts/check-vendor-coupling.sh\ngate: scripts/validate-version.sh\ntest: loomwright/scripts/test-one.sh'
if [ "$rc" -eq 0 ] && hasf "loomwright/scripts/one.sh ⇒ loomwright/scripts/test-one.sh" \
   && [ "$(grep -E '^(gate|test): ' <<<"$out")" = "$want_aplan" ] && [ ! -s "$FIXTURE_LOG" ] \
   && [ "$(nlogs)" = "$logs_before" ] && ! has "^ci-local: log "; then
  ok "(AF6) --affected --list: changed file, mapped plan in full-plan order; nothing ran, no log"
else no "(AF6) rc=$rc logs=$logs_before→$(nlogs) out=$out"; fi

# (AF7) — no origin/main: says so and diffs against HEAD (the uncommitted edit is still found).
om="$(cd "$R" && git rev-parse refs/remotes/origin/main)"
( cd "$R" && git update-ref -d refs/remotes/origin/main )
run --affected --list
if [ "$rc" -eq 0 ] && hasf "HEAD (origin/main is absent)" && hasf "loomwright/scripts/one.sh ⇒ loomwright/scripts/test-one.sh"; then
  ok "(AF7) origin/main absent: says so, falls back to HEAD"
else no "(AF7) rc=$rc out=$out"; fi
( cd "$R" && git update-ref refs/remotes/origin/main "$om" )

# (AF3) — never creates (PASS) nor removes (FAIL) a pass stamp.
rm -f "$state/pass/"*
run --affected
if [ "$rc" -eq 0 ] && stamp_free && marker_last; then ok "(AF3) green --affected: no pass stamp written"
else no "(AF3) green: rc=$rc pass=[$(ls "$state/pass")] out=$out"; fi
akey="$(cd "$R" && bash scripts/ci-local.sh --list 2>/dev/null | sed -n 's/^key: //p')"
echo seeded > "$state/pass/$akey"
FIXTURE_FAIL_A=1 run --affected
if [ -n "$akey" ] && [ "$rc" -eq 1 ] && [ "$(ls "$state/pass")" = "$akey" ] && [ "$(cat "$state/pass/$akey")" = seeded ] \
   && has "^ci-local --affected: FAIL" && marker_last; then
  ok "(AF3) failing --affected: exit 1, the existing stamp left exactly as it was"
else no "(AF3) fail: key=$akey rc=$rc pass=[$(ls "$state/pass")] out=$out"; fi
rm -f "$state/pass/"*
# MUTATION CONTROL: a copy that stamps on an --affected PASS must fail the same stamp_free check.
awk '/^  verdict="ci-local \$amode: PASS after/ { print "  date > \"$stamp\""; n++ } { print } END { exit n != 1 }' \
  "$R/scripts/ci-local.sh" > "$R/scripts/ci-local-mutant.sh"
mut_rc=$?
: > "$FIXTURE_LOG"; out="$(cd "$R" && bash scripts/ci-local-mutant.sh --affected 2>&1)"; rc=$?
if [ "$mut_rc" -eq 0 ] && [ "$rc" -eq 0 ] && ! stamp_free; then ok "(AF3) MUTATION CONTROL: a stamping --affected is caught"
else no "(AF3) MUTATION CONTROL: anchor_found=$((1 - mut_rc)) rc=$rc pass=[$(ls "$state/pass")] — the never-stamps check proves nothing"; fi
rm -f "$R/scripts/ci-local-mutant.sh" "$state/pass/"*

# (AF2) — an untracked unmapped file and a deleted test are uncovered.
echo readme > "$R/README.md"; rm "$R/loomwright/scripts/test-two.sh"
run --affected
if [ "$rc" -eq 0 ] && has "^not covered by --affected:\$" && has "^  README.md\$" \
   && has "^  loomwright/scripts/test-two.sh\$" && ran one && ! ran two && marker_last; then
  ok "(AF2) unmapped + deleted files listed under 'not covered by --affected:'"
else no "(AF2) rc=$rc out=$out"; fi
rm -f "$R/README.md"; ( cd "$R" && git checkout -q -- loomwright/scripts/test-two.sh loomwright/scripts/one.sh )

# (AF9) — a parted suite (part-groups-lib.sh): test-four.sh is group 1, test-four.2.sh group 2, and its
# legs live in test-four.d/. A changed four.sh or part maps to BOTH pool entries; a changed group entry
# maps to itself only. Committed (origin/main moved there), then removed again, so later legs are unchanged.
mkdir -p "$R/loomwright/scripts/test-four.d"
echo ': library' > "$R/loomwright/scripts/four.sh"
echo 'echo "four" >> "$FIXTURE_LOG"' > "$R/loomwright/scripts/test-four.sh"
echo 'echo "four2" >> "$FIXTURE_LOG"' > "$R/loomwright/scripts/test-four.2.sh"
echo ': a leg' > "$R/loomwright/scripts/test-four.d/01-x.sh"
( cd "$R" && git add -A && git commit -qm parted-fixture && git update-ref refs/remotes/origin/main HEAD )
echo ': edited' >> "$R/loomwright/scripts/four.sh"
run --affected
if [ "$rc" -eq 0 ] && hasf "loomwright/scripts/four.sh ⇒ loomwright/scripts/test-four.sh" \
   && hasf "loomwright/scripts/four.sh ⇒ loomwright/scripts/test-four.2.sh" && ran four && ran four2 && ! ran one; then
  ok "(AF9) changed four.sh: test-four.sh AND its pool entry test-four.2.sh ran"
else no "(AF9) four.sh: rc=$rc log=[$(tr '\n' ' ' < "$FIXTURE_LOG")] out=$out"; fi
# MUTATION CONTROL: a copy without the sibling expansion must miss test-four.2.sh.
awk '/^      case "\$t" in \*\/test-\*\.\[0-9\]\*\.sh\) ts="\$t" ;;/ { print "      ts=\"$t\""; n++; next } { print } END { exit n != 1 }' \
  "$R/scripts/ci-local.sh" > "$R/scripts/ci-local-mutant.sh"; mut_rc=$?
: > "$FIXTURE_LOG"; out="$(cd "$R" && bash scripts/ci-local-mutant.sh --affected 2>&1)"; rc=$?
if [ "$mut_rc" -eq 0 ] && ran four && ! ran four2; then ok "(AF9) MUTATION CONTROL: without the sibling expansion test-four.2.sh is skipped"
else no "(AF9) MUTATION CONTROL: mut_rc=$mut_rc rc=$rc log=[$(tr '\n' ' ' < "$FIXTURE_LOG")]"; fi
rm -f "$R/scripts/ci-local-mutant.sh"
( cd "$R" && git checkout -q -- loomwright/scripts/four.sh )
echo ': edited' >> "$R/loomwright/scripts/test-four.d/01-x.sh"
run --affected
if [ "$rc" -eq 0 ] && hasf "loomwright/scripts/test-four.d/01-x.sh ⇒ loomwright/scripts/test-four.sh" \
   && hasf "loomwright/scripts/test-four.d/01-x.sh ⇒ loomwright/scripts/test-four.2.sh" && ran four && ran four2 \
   && ! has "not covered by --affected:"; then
  ok "(AF9) changed part test-four.d/01-x.sh: both pool entries ran"
else no "(AF9) part: rc=$rc log=[$(tr '\n' ' ' < "$FIXTURE_LOG")] out=$out"; fi
( cd "$R" && git checkout -q -- loomwright/scripts/test-four.d/01-x.sh )
echo '# edited' >> "$R/loomwright/scripts/test-four.2.sh"
run --affected
if [ "$rc" -eq 0 ] && hasf "loomwright/scripts/test-four.2.sh ⇒ loomwright/scripts/test-four.2.sh" && ran four2 && ! ran four; then
  ok "(AF9) changed group entry test-four.2.sh: itself only"
else no "(AF9) group entry: rc=$rc log=[$(tr '\n' ' ' < "$FIXTURE_LOG")] out=$out"; fi
( cd "$R" && git rm -rqf loomwright/scripts/four.sh loomwright/scripts/test-four.sh loomwright/scripts/test-four.2.sh loomwright/scripts/test-four.d \
    && git commit -qm parted-fixture-gone && git update-ref refs/remotes/origin/main HEAD )

# (AF4) — a changed root check-*.sh brings in its ci.yml-named test-check-*.sh.
echo '# edited' >> "$R/scripts/check-a.sh"
run --affected
if [ "$rc" -eq 0 ] && hasf "scripts/check-a.sh ⇒ scripts/test-check-a.sh" && ran test-check-a && cheap_ran \
   && ! ran one && ! ran extra; then ok "(AF4) changed scripts/check-a.sh: test-check-a.sh ran"
else no "(AF4) rc=$rc log=[$(tr '\n' ' ' < "$FIXTURE_LOG")] out=$out"; fi
( cd "$R" && git checkout -q -- scripts/check-a.sh )

# (EA) --early — the cheap checks alone (wave-build's ci_gate github form): the early set, no changed-file
# map even with a changed file, never stamps, its own `ci-local --early:` verdict, the affected-only marker.
echo ': edited' >> "$R/loomwright/scripts/one.sh"
rm -f "$state/pass/"*
run --early
if [ "$rc" -eq 0 ] && has "^ci-local --early: the early set only" && cheap_ran && ! ran one && ! ran two \
   && ! ran extra && ! ran test-check-a && has "^ci-local --early: PASS after" && ! has "^ci-local --affected:" \
   && stamp_free && marker_last; then ok "(EA1) --early with a changed file: the cheap gates only, no stamp"
else no "(EA1) rc=$rc log=[$(tr '\n' ' ' < "$FIXTURE_LOG")] out=$out"; fi
run --early --list
if [ "$rc" -eq 0 ] && [ ! -s "$FIXTURE_LOG" ] && ! hasf "loomwright/scripts/one.sh ⇒" \
   && [ "$(grep -c '^early: ' <<<"$out")" -ge 4 ] && ! has "^test: loomwright/scripts/test-one.sh"; then
  ok "(EA2) --early --list: the early set only, nothing ran"
else no "(EA2) rc=$rc out=$out"; fi
FIXTURE_FAIL_A=1 run --early
if [ "$rc" -eq 1 ] && has "^ci-local --early: FAIL after" && stamp_free && marker_last; then
  ok "(EA3) a red cheap check: --early exits 1 with its own FAIL verdict"
else no "(EA3) rc=$rc out=$out"; fi
( cd "$R" && git checkout -q -- loomwright/scripts/one.sh )

# (LA3) — a full run, then a newer --affected run on the same tree: --last still prints the full log.
run --force
full_log="$(logpath)"
run --affected
run --last
if [ "$rc" -eq 0 ] && [ "$(last_line)" = "ci-local --last: PASS $full_log" ] && ! hasf "-affected.log" \
   && ! hasf "$marker"; then ok "(LA3) --last skips a newer --affected log"
else no "(LA3) rc=$rc full_log=$full_log out=$out"; fi

# (AX)
for combo in "--early --affected" "--early --force" "--last --early" "--affected --force" "--last --affected" "--last --force" "--last --list" "--force --last" \
             "--wait --force" "--wait --list" "--affected --wait"; do
  run $combo
  if [ "$rc" -eq 2 ] && has "conflicting options" && [ ! -s "$FIXTURE_LOG" ]; then ok "(AX) $combo: exit 2"
  else no "(AX) $combo: rc=$rc out=$out"; fi
done

# (PR) — no logs: --last says so; 25 seeded finished logs + one run: the newest 20 remain.
rm -f "$state/runs/"*
run --last
if [ "$rc" -eq 1 ] && has "no saved full-run log"; then ok "(PR) no logs at all: --last says so, exit 1"
else no "(PR) empty: rc=$rc out=$out"; fi
i=0
# Seeds are FINISHED logs (verdict line): prunable whatever their name's pid is doing.
seed_finished() {
  i=0
  while [ "$i" -lt 25 ]; do
    echo "ci-local: PASS after 1s" > "$state/runs/seedkey-x-Linux-20200101T0000$(printf '%02d' "$i")Z-1.log"; i=$((i + 1))
  done
}
seed_finished
run --force
prlog="$(logpath)"
gone=0; i=0
while [ "$i" -lt 6 ]; do [ -e "$state/runs/seedkey-x-Linux-20200101T0000$(printf '%02d' "$i")Z-1.log" ] || gone=$((gone + 1)); i=$((i + 1)); done
if [ "$rc" -eq 0 ] && [ "$(nlogs)" = 20 ] && [ -f "$prlog" ] && [ "$gone" = 6 ] \
   && [ -e "$state/runs/seedkey-x-Linux-20200101T000006Z-1.log" ]; then ok "(PR) 25 + 1 logs pruned to 20: the 6 oldest gone, the run's own log kept"
else no "(PR) logs=$(nlogs) gone=$gone prlog=$prlog"; fi

# (PI) — an in-flight run's log (no verdict yet, owner pid alive) survives another run's prune even
# with 20+ newer logs present, and the total stays 20 (own + live + 18 newest finished): the cap
# gives way to live logs only, never to extra finished ones; a verdict-less log whose owner is dead
# is pruned as usual.
rm -f "$state/runs/"*
sleep 60 & sleeper=$!
deadpid="$(sh -c 'echo $$')"
live_log="$state/runs/seedkey-x-Linux-20190101T000000Z-$sleeper.log"
dead_log="$state/runs/seedkey-x-Linux-20190101T000001Z-$deadpid.log"
echo "ci-local: log $live_log" > "$live_log"
echo "ci-local: log $dead_log" > "$dead_log"
seed_finished
run --force
kill "$sleeper" 2>/dev/null; wait "$sleeper" 2>/dev/null; sleeper=""
kept_seeds=0; i=0
while [ "$i" -lt 25 ]; do [ ! -e "$state/runs/seedkey-x-Linux-20200101T0000$(printf '%02d' "$i")Z-1.log" ] || kept_seeds=$((kept_seeds + 1)); i=$((i + 1)); done
if [ "$rc" -eq 0 ] && [ -f "$live_log" ] && [ "$(cat "$live_log")" = "ci-local: log $live_log" ] && [ ! -e "$dead_log" ] \
   && [ "$(nlogs)" = 20 ] && [ "$kept_seeds" = 18 ] && [ -e "$state/runs/seedkey-x-Linux-20200101T000024Z-1.log" ]; then
  ok "(PI) in-flight log kept untouched, total still 20 (own + live + 18 newest finished), dead-owner verdict-less log pruned"
else no "(PI) rc=$rc logs=$(nlogs) seeds_kept=$kept_seeds live=$([ -f "$live_log" ] && echo kept || echo GONE) dead=$([ -e "$dead_log" ] && echo KEPT || echo gone)"; fi

# (PA) — --affected logs never push the full-run log out (S3 wave-1 review of #397): one full run,
# then 25 NEWER finished --affected logs and another --affected run; the full log survives, the total
# is still 20, and --last still finds it.
rm -f "$state/runs/"*
run --force
pa_full="$(logpath)"
i=0
while [ "$i" -lt 25 ]; do
  echo "ci-local --affected: PASS after 1s" > "$state/runs/seedkey-x-Linux-20990101T0000$(printf '%02d' "$i")Z-1-affected.log"; i=$((i + 1))
done
run --affected
pa_aff="$(logpath)"
run --last
if [ -f "$pa_full" ] && [ -f "$pa_aff" ] && [ "$(nlogs)" = 20 ] && [ "$rc" -eq 0 ] \
   && [ "$(last_line)" = "ci-local --last: PASS $pa_full" ]; then
  ok "(PA) 25 newer --affected logs + an --affected run: the full-run log survives, total 20, --last finds it"
else no "(PA) full=$([ -f "$pa_full" ] && echo kept || echo GONE) logs=$(nlogs) rc=$rc last=$(last_line)"; fi

# (PG) — the run's own log removed mid-run: no verdict-only stub is recreated, the run says so.
rm -f "$state/runs/"*
FIXTURE_RMLOGS="$state/runs" run --force
if [ "$rc" -eq 0 ] && [ "$(nlogs)" = 0 ] && has "was removed while this run wrote it" && has "^ci-local: PASS after"; then
  ok "(PG) log removed mid-run: no stub recreated, verdict still printed, removal reported"
else no "(PG) rc=$rc logs=$(nlogs) out=$out"; fi

# --- early phase (iq02 T05) -----------------------------------------------------------------------------
build_fixture
cat >> "$R/.github/workflows/ci.yml" <<'YML'
      - run: bash scripts/test-check-a.sh
      - run: bash scripts/check-new.sh
      - run: bash loomwright/scripts/gen.sh --check
YML
echo 'echo "test-check-a" >> "$FIXTURE_LOG"' > "$R/scripts/test-check-a.sh"
echo 'echo "check-new" >> "$FIXTURE_LOG"' > "$R/scripts/check-new.sh"
printf '%s\n' 'echo "gen ${1:-plain}" >> "$FIXTURE_LOG"' 'exit "${FIXTURE_FAIL_GEN:-0}"' > "$R/loomwright/scripts/gen.sh"
printf '%s\n' '#!/usr/bin/env bash' '# run-self-tests: early' 'echo "mark" >> "$FIXTURE_LOG"' > "$R/loomwright/scripts/test-mark.sh"
( cd "$R" && git add -A && git commit -qm early-fixture && git update-ref refs/remotes/origin/main HEAD )
early_lines() { grep '^early: ' <<<"$out"; }
want_early=$'early: scripts/check-a.sh --self-test\nearly: scripts/check-a.sh\nearly: scripts/check-vendor-coupling.sh\nearly: scripts/check-new.sh\nearly: loomwright/scripts/gen.sh --check\nearly: loomwright/scripts/test-mark.sh'

# (EL)
run --list
if [ "$rc" -eq 0 ] && [ "$(early_lines)" = "$want_early" ] && has "^phases: 6 early, 3 in the pool$" && ! has "/gates/"; then
  ok "(EL) early set derived: new check-new.sh + gen.sh --check + the marked test; test-check-a.sh gate stays in the pool"
else no "(EL) rc=$rc out=$out"; fi
# (EM) MUTATION CONTROL — the same test without its marker line runs in the pool.
cp "$R/loomwright/scripts/test-mark.sh" "$tmp/mark.bak"
grep -vx '# run-self-tests: early' "$tmp/mark.bak" > "$R/loomwright/scripts/test-mark.sh"
run --list
if ! cmp -s "$tmp/mark.bak" "$R/loomwright/scripts/test-mark.sh" && [ "$rc" -eq 0 ] && ! has "^early: loomwright/scripts/test-mark.sh$" \
   && has "^phases: 5 early, 4 in the pool$"; then ok "(EM) MUTATION CONTROL: marker removed ⇒ the test moves to the pool"
else no "(EM) the early set ignores the marker: rc=$rc out=$out"; fi
cp "$tmp/mark.bak" "$R/loomwright/scripts/test-mark.sh"

# (ER) — two early gates red (check-a, gen --check): early phase only, all named, stamp removed.
run --list; ekey="$(sed -n 's/^key: //p' <<<"$out")"
[ -n "$ekey" ] && echo seeded > "$state/pass/$ekey"
FIXTURE_FAIL_A=1 FIXTURE_FAIL_GEN=1 run --force
elog="$(logpath)"
if [ "$rc" -eq 1 ] && [ -n "$ekey" ] && [ ! -e "$state/pass/$ekey" ] && ran mark && ran vendor && ran "check-new" \
   && ! ran one && ! ran extra && ! ran test-check-a && has "FAIL (exit 1): .*/gates/[0-9]*-check-a.sh" \
   && has "FAIL (exit 1): .*/gates/[0-9]*-gen.sh" && has "run-self-tests: FAIL (exit 1, " \
   && case "$(log_verdict "$elog")" in "ci-local: FAIL after "*"early gates failed; pool skipped"*) true ;; *) false ;; esac \
   && names_log; then ok "(ER) early red: exit 1, every red early gate named, no pool entry ran, stamp removed, FAIL verdict last"
else no "(ER) rc=$rc stamp=$([ -e "$state/pass/$ekey" ] && echo kept || echo gone) log=[$(tr '\n' ' ' < "$FIXTURE_LOG")] out=$out"; fi
run --last
if [ "$rc" -eq 1 ] && hasf "ci-local --last: FAIL $elog"; then ok "(ER) --last reports the early-red run as FAIL"
else no "(ER) --last: rc=$rc out=$out"; fi

# (EG) — green: every entry exactly once, the early set first, stamped.
run --force
want_all=$'check-a --self-test\ncheck-a plain\ncheck-new\nextra\ngen --check\nmark\none\ntest-check-a\nvendor'
want_first=$'check-a --self-test\ncheck-a plain\ncheck-new\ngen --check\nmark\nvendor'
if [ "$rc" -eq 0 ] && has "stamped" && [ "$(sort "$FIXTURE_LOG")" = "$want_all" ] \
   && [ "$(sed -n '1,6p' "$FIXTURE_LOG" | sort)" = "$want_first" ] && has "early phase green after"; then
  ok "(EG) green: every full-plan entry exactly once, the early set before the pool, stamped"
else no "(EG) rc=$rc log=[$(tr '\n' ' ' < "$FIXTURE_LOG")] out=$out"; fi

# (EX) MUTATION CONTROL — a copy that skips the early-red exit runs the pool on a red early phase.
awk '/^    exit 1   # early-red exit$/ { print "    :"; n++; next } { print } END { exit n != 1 }' \
  "$R/scripts/ci-local.sh" > "$R/scripts/ci-local-mutant.sh"
mut_rc=$?
if [ "$mut_rc" -eq 0 ] && [ -s "$R/scripts/ci-local-mutant.sh" ] && ! cmp -s "$R/scripts/ci-local.sh" "$R/scripts/ci-local-mutant.sh" \
   && bash -n "$R/scripts/ci-local-mutant.sh"; then
  : > "$FIXTURE_LOG"; out="$(cd "$R" && FIXTURE_FAIL_A=1 bash scripts/ci-local-mutant.sh --force 2>&1)"; rc=$?
  if ran one; then ok "(EX) MUTATION CONTROL: a copy skipping the early-red exit starts the pool — (ER)'s ! ran one catches it"
  else no "(EX) the mutant did not reach the pool — (ER) proves nothing: out=$out"; fi
else no "(EX) MUTATION CONTROL: mutant not built (anchor_found=$((1 - mut_rc)))"; fi
rm -f "$R/scripts/ci-local-mutant.sh"

# (AFC) — --affected on an empty changed set runs the whole early set (the --check gate included).
run --affected
if [ "$rc" -eq 0 ] && has "the early set only" && ran "gen --check" && ran mark && ran "check-new" && ran vendor \
   && ! ran one && ! ran extra && ! ran test-check-a; then ok "(AFC) --affected runs the --check gate and the early-marked test"
else no "(AFC) rc=$rc log=[$(tr '\n' ' ' < "$FIXTURE_LOG")] out=$out"; fi

# (AF8) — no early entry and nothing mapped ⇒ the empty-plan refusal still fires.
printf 'jobs:\n  ci:\n    steps:\n      - run: bash scripts/test-check-a.sh\n' > "$R/.github/workflows/ci.yml"
rm -f "$R/loomwright/scripts/test-mark.sh"
( cd "$R" && git add -A && git commit -qm only-test-gate && git update-ref refs/remotes/origin/main HEAD )
run --affected
if [ "$rc" -eq 1 ] && has "refusing to report green on an empty plan" && [ ! -s "$FIXTURE_LOG" ]; then
  ok "(AF8) early set and mapped set both empty: --affected refuses an empty plan"
else no "(AF8) rc=$rc out=$out"; fi

# (MJ) — iq02 T08: one job vs. the static / suite-matrix / aggregating-ci shape: identical gate lines.
printf '%s\n' 'jobs:' '  ci:' '    steps:' '      - run: |' '          bash scripts/check-a.sh --self-test' '          bash scripts/check-a.sh' \
  '      - run: bash scripts/test-check-a.sh' '      - run: bash loomwright/scripts/gen.sh --check' \
  '      - run: bash loomwright/scripts/run-self-tests.sh' > "$R/.github/workflows/ci.yml"
run --list; mj_one="$(grep '^gate: ' <<<"$out")"
printf '%s\n' 'jobs:' '  static:' '    timeout-minutes: 20' '    steps:' '      - run: |' '          bash scripts/check-a.sh --self-test' '          bash scripts/check-a.sh' \
  '      - run: bash scripts/test-check-a.sh' '      - run: bash loomwright/scripts/gen.sh --check' \
  '  suite:' '    strategy:' '      fail-fast: false' '      matrix:' '        shard: [1, 2, 3]' '    steps:' \
  '      - run: bash loomwright/scripts/run-self-tests.sh --shard ${{ matrix.shard }}/3' \
  '  ci:' '    needs: [static, suite]' '    if: always()' '    steps:' '      - run: |' \
  '          bash loomwright/scripts/run-self-tests.sh --list | env LC_ALL=C sort > want.lst' > "$R/.github/workflows/ci.yml"
run --list; mj_multi="$(grep '^gate: ' <<<"$out")"
want_mj=$'gate: scripts/check-a.sh --self-test\ngate: scripts/check-a.sh\ngate: scripts/test-check-a.sh\ngate: loomwright/scripts/gen.sh --check'
if [ "$rc" -eq 0 ] && [ "$mj_one" = "$want_mj" ] && [ "$mj_multi" = "$mj_one" ] && ! has "run-self-tests"; then
  ok "(MJ) the multi-job ci.yml derives exactly the single-job gate lines; shard/--list runner lines are not gates"
else no "(MJ) one=[$mj_one] multi=[$mj_multi] out=$out"; fi
printf '%s\n' '      - run: bash scripts/agg.sh' >> "$R/.github/workflows/ci.yml"; echo 'exit 0' > "$R/scripts/agg.sh"
run --list
if [ "$rc" -eq 0 ] && has "^gate: scripts/agg.sh$"; then ok "(MJ) HAZARD shown: an aggregator \`bash scripts/agg.sh\` line becomes a ci-local gate — the real ci job stays inline"
else no "(MJ) agg line not derived: $out"; fi
rm -f "$R/scripts/agg.sh"

# (Z)
printf 'jobs:\n  ci:\n    steps:\n      - run: echo nothing\n' > "$R/.github/workflows/ci.yml"
run
if [ "$rc" -eq 1 ] && has "zero gates"; then ok "(Z) no gates in ci.yml: exit 1"
else no "(Z) rc=$rc out=$out"; fi

# (LC) — a `bash loomwright/scripts/<x>.sh --check` line is a gate; other loomwright lines are not.
printf 'jobs:\n  ci:\n    steps:\n      - run: bash scripts/check-a.sh\n      - run: bash loomwright/scripts/check-l.sh --check\n      - run: bash loomwright/scripts/run-self-tests.sh\n' > "$R/.github/workflows/ci.yml"
printf 'echo "check-l ${1:-plain}" >> "$FIXTURE_LOG"\n' > "$R/loomwright/scripts/check-l.sh"
run --list
want_lc=$'gate: scripts/check-a.sh\ngate: loomwright/scripts/check-l.sh --check'
if [ "$rc" -eq 0 ] && [ "$(grep '^gate: ' <<<"$out")" = "$want_lc" ]; then ok "(LC) a loomwright --check line is a gate; the suite runner line is not"
else no "(LC) rc=$rc out=$out"; fi
rm -f "$R/loomwright/scripts/check-l.sh"

# (SD) — the real ci.yml's static gates are all in the --affected early set.
build_fixture
cp "$REPO_ROOT/.github/workflows/ci.yml" "$R/.github/workflows/ci.yml"
while IFS= read -r s; do
  [ -f "$R/$s" ] || { mkdir -p "$R/$(dirname "$s")"; printf 'echo "%s" >> "$FIXTURE_LOG"\n' "$s" > "$R/$s"; }
done < <(grep -oE 'bash (scripts|loomwright/scripts)/[A-Za-z0-9_.-]+\.sh' "$R/.github/workflows/ci.yml" | sed 's/^bash //' | sort -u)
( cd "$R" && git add -A && git commit -qm real-ci-yml && git update-ref refs/remotes/origin/main HEAD )
static_checks="$(awk '/^  static:$/ { f = 1; next } f && /^  [A-Za-z0-9_-]+:$/ { exit } f' "$R/.github/workflows/ci.yml" \
  | grep -oE 'bash scripts/check-[A-Za-z0-9_.-]+\.sh( --self-test)?' | sed 's/^bash //' | awk '!seen[$0]++')"
# drift_gaps — the static check lines with no `early: <line>` in $out (empty = no drift).
drift_gaps() { local c; while IFS= read -r c; do [ -n "$c" ] && ! grep -qxF "early: $c" <<<"$out" && echo "$c"; done <<<"$static_checks"; }
stamps_before="$(ls "$state/pass" 2>/dev/null | wc -l | tr -d ' ')"
run --affected --list
if [ "$rc" -eq 0 ] && grep -qxF 'scripts/check-locale-prefix.sh' <<<"$static_checks" && [ "$(grep -c . <<<"$static_checks")" -ge 5 ] \
   && [ -z "$(drift_gaps)" ] && [ ! -s "$FIXTURE_LOG" ] && [ "$(ls "$state/pass" 2>/dev/null | wc -l | tr -d ' ')" = "$stamps_before" ]; then
  ok "(SD) every static-job check-*.sh line of the real ci.yml ($(grep -c . <<<"$static_checks")) is an --affected early: entry; --list ran nothing, no stamp"
else no "(SD) rc=$rc gaps=[$(drift_gaps | tr '\n' ' ')] ran=[$(tr '\n' ' ' < "$FIXTURE_LOG")] out=$out"; fi
# MUTATION CONTROL — exclude check-locale-prefix.sh from the early-set derivation.
awk '/^    \*\) plan_phase\+=\(early\) ;;$/ { print "    check-locale-prefix.sh) plan_phase+=(pool) ;;"; n++ } { print } END { exit n != 1 }' \
  "$R/scripts/ci-local.sh" > "$R/scripts/ci-local-mutant.sh"
mut_rc=$?
if [ "$mut_rc" -eq 0 ] && ! cmp -s "$R/scripts/ci-local.sh" "$R/scripts/ci-local-mutant.sh" && bash -n "$R/scripts/ci-local-mutant.sh"; then
  : > "$FIXTURE_LOG"; out="$(cd "$R" && bash scripts/ci-local-mutant.sh --affected --list 2>&1)"; rc=$?
  if [ "$rc" -eq 0 ] && [ "$(drift_gaps)" = "scripts/check-locale-prefix.sh" ]; then
    ok "(SD) MUTATION CONTROL: check-locale-prefix.sh dropped from the early set ⇒ the drift check names exactly it"
  else no "(SD) MUTATION CONTROL: the drift check missed the mutant: rc=$rc gaps=[$(drift_gaps | tr '\n' ' ')]"; fi
else no "(SD) MUTATION CONTROL: mutant not built (anchor_found=$((1 - mut_rc)))"; fi
rm -f "$R/scripts/ci-local-mutant.sh"

# --- leak gate (af/39g AC6) ------------------------------------------------------------------------------
# A fresh fixture whose test-one.sh can leave a process behind (FIXTURE_LEAK): `python` is the real
# leaker's shape (a suite that starts a fixture app: a detached `python3 <repo script> --port <N>`
# listener, the test exits 0 once it answers), `nohup` a detached grandchild whose command line is
# only `sleep 271`, `wait` a suite that holds still until the harness has started an UNRELATED listener.
# Every leaked pid lands in $LK/pids and kill_leaks stops it at the end of its leg.
build_fixture
mkdir -p "$LK"; : > "$LK/pids"
export FIXTURE_LEAK_DIR="$LK"
REAL_PS="$(command -v ps)"
cat > "$R/loomwright/scripts/fixture-app.py" <<'PY'
import argparse, os, socket, time
ap = argparse.ArgumentParser()
ap.add_argument("--port", type=int, default=0)
ap.add_argument("--portfile")
ap.add_argument("--ttl", type=float, default=120.0)
a = ap.parse_args()
s = socket.socket(socket.AF_INET, socket.SOCK_STREAM)
s.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
s.bind(("127.0.0.1", a.port))
s.listen(5)
s.settimeout(0.5)
if a.portfile:
    with open(a.portfile + ".tmp", "w") as f:
        f.write("%d\n" % s.getsockname()[1])
    os.rename(a.portfile + ".tmp", a.portfile)
end = time.time() + a.ttl
while time.time() < end:
    try:
        c, _ = s.accept()
        c.close()
    except socket.timeout:
        pass
PY
cat > "$R/loomwright/scripts/leak-nohup.sh" <<'SH'
nohup sleep 271 >/dev/null 2>&1 &
echo "$!" >> "$FIXTURE_LEAK_DIR/pids"
exit 0
SH
cat > "$R/loomwright/scripts/test-one.sh" <<'SH'
echo "one" >> "$FIXTURE_LOG"
case "${FIXTURE_LEAK:-}" in
  python)
    rm -f "$FIXTURE_LEAK_DIR/app.port"
    python3 "$(dirname "$0")/fixture-app.py" --port 0 --portfile "$FIXTURE_LEAK_DIR/app.port" >/dev/null 2>&1 &
    echo "$!" >> "$FIXTURE_LEAK_DIR/pids"
    i=0; while [ ! -s "$FIXTURE_LEAK_DIR/app.port" ] && [ "$i" -lt 100 ]; do sleep 0.1; i=$((i + 1)); done ;;
  nohup) bash "$(dirname "$0")/leak-nohup.sh" ;;
  psfail) : > "$FIXTURE_LEAK_DIR/ps.fail" ;;   # every leak-gate snapshot from now on fails (psfailafter stub)
  wait)
    : > "$FIXTURE_LEAK_DIR/suite.started"
    i=0; while [ ! -f "$FIXTURE_LEAK_DIR/listener.up" ] && [ "$i" -lt 200 ]; do sleep 0.1; i=$((i + 1)); done ;;
esac
exit 0
SH
echo ': library' > "$R/loomwright/scripts/one.sh"   # (LK10-LK12) edit it so --affected maps test-one.sh
( cd "$R" && git add -A && git commit -qm leak-fixture && git update-ref refs/remotes/origin/main HEAD )
# PATH stubs: `ps` that fails every leak-gate snapshot, and `ps` that cannot show the environment
# (drops -E / e); any other call (the runner's own `ps -A -o pid= -o ppid=` …) goes to the real ps.
mkdir -p "$LK/psfail" "$LK/envblind" "$LK/psfailafter"
printf '%s\n' '#!/bin/sh' 'case "$*" in *uid=,lstart=,command=*) exit 1 ;; esac' "exec \"$REAL_PS\" \"\$@\"" > "$LK/psfail/ps"
# psfailafter: leak-gate snapshots succeed until the suite (FIXTURE_LEAK=psfail) creates $LK/ps.fail, so
# only the AFTER-suite snapshot fails.
printf '%s\n' '#!/bin/sh' "case \"\$*\" in *uid=,lstart=,command=*) [ ! -e \"$LK/ps.fail\" ] || exit 1 ;; esac" \
  "exec \"$REAL_PS\" \"\$@\"" > "$LK/psfailafter/ps"
printf '%s\n' '#!/bin/sh' "case \"\$1\" in -axE) shift; exec \"$REAL_PS\" -ax \"\$@\" ;; axeww) shift; exec \"$REAL_PS\" axww \"\$@\" ;; esac" \
  "exec \"$REAL_PS\" \"\$@\"" > "$LK/envblind/ps"
chmod +x "$LK/psfail/ps" "$LK/envblind/ps" "$LK/psfailafter/ps"
NO_LSOF="lsof-absent-$$"   # CI_LOCAL_LSOF naming no command = lsof absent
lk_verdict() { grep -q "^ci-local: FAIL after [0-9]*s — leak gate: $1 process(es) survived the suite (nothing cached)\$" <<<"$out" \
  && grep -q "^ci-local: FAIL after [0-9]*s — leak gate: $1 process(es) survived" <<<"$(log_verdict "$(logpath)")"; }
lk_key() { (cd "$R" && bash scripts/ci-local.sh --list 2>/dev/null | sed -n 's/^key: //p'); }
lk_leaked() { sed -n '1p' "$LK/pids"; }
# lk_mutant AWK-PROGRAM — writes scripts/ci-local-mutant.sh; 0 only when the anchor matched once and the
# mutant is non-empty, differs from the original and parses (a mutant that silently no-ops proves nothing).
lk_mutant() {
  awk "$1" "$R/scripts/ci-local.sh" > "$R/scripts/ci-local-mutant.sh" && [ -s "$R/scripts/ci-local-mutant.sh" ] \
    && ! cmp -s "$R/scripts/ci-local.sh" "$R/scripts/ci-local-mutant.sh" && bash -n "$R/scripts/ci-local-mutant.sh"
}

# (LK1) clean: the same fixture without a leak passes, says so, stamps.
CI_LOCAL_LEAK_SETTLE=1 run --force
if [ "$rc" -eq 0 ] && hasf "ci-local: leak gate — clean (0 new processes survived)" && has "stamped" \
   && has "^ci-local: leak gate — armed (run ci-local\.[A-Za-z0-9]*-[0-9]*; environment marker visible; inherited-fd marker on)"; then
  ok "(LK1) clean fixture: 'leak gate — clean (0 new processes survived)', PASS, stamped"
else no "(LK1) rc=$rc out=$out"; fi

# (LK2) leg (i), the real leaker's shape: FAIL, a survivor line naming the listener, the leak-gate
# verdict last, the old stamp removed — and the survivor still alive (the gate never signals it).
lkey="$(lk_key)"; [ -n "$lkey" ] && echo seeded > "$state/pass/$lkey"
FIXTURE_LEAK=python CI_LOCAL_LEAK_SETTLE=1 run --force
lp="$(lk_leaked)"
if [ "$rc" -eq 1 ] && [ -n "$lp" ] && [ -n "$lkey" ] && has "^ci-local: leak gate — survivor pid=$lp .*fixture-app\.py --port 0" \
   && lk_verdict 1 && [ ! -e "$state/pass/$lkey" ] && kill -0 "$lp" 2>/dev/null && names_log; then
  ok "(LK2) leg (i) detached python3 <repo script> --port listener: FAIL, survivor named, verdict last, stamp removed, survivor not signalled"
else no "(LK2) rc=$rc leaked=[$lp] key=$lkey stamp=$([ -e "$state/pass/$lkey" ] && echo kept || echo gone) out=$out"; fi
kill_leaks

# (LK3) leg (ii), a detached grandchild whose command line is only `sleep 271`: FAIL. The capture
# returns within seconds: the suite runs with fds 3/4 (the caller's stdout/stderr) closed, so the
# survivor cannot hold `$(…)` open for its 271 s.
t0=$(date +%s); FIXTURE_LEAK=nohup CI_LOCAL_LEAK_SETTLE=1 run --force; el=$(( $(date +%s) - t0 ))
np="$(lk_leaked)"
if [ "$rc" -eq 1 ] && [ -n "$np" ] && [ "$(grep '^ci-local: leak gate — survivor ' <<<"$out")" = "ci-local: leak gate — survivor pid=$np sleep 271" ] \
   && lk_verdict 1 && kill -0 "$np" 2>/dev/null && [ "$el" -le 60 ]; then
  ok "(LK3) leg (ii) nohup'd grandchild 'sleep 271' (re-parented): FAIL, exactly that survivor, verdict in ${el}s"
else no "(LK3) rc=$rc ${el}s leaked=[$np] out=$out"; fi
kill_leaks

# (LK4) an UNRELATED listener started by the harness while the suite runs: a note, never a FAIL.
if command -v lsof >/dev/null 2>&1; then
  rm -f "$LK/suite.started" "$LK/listener.up" "$LK/listener.port"
  ( cd "$R" && FIXTURE_LEAK=wait CI_LOCAL_LEAK_SETTLE=1 bash scripts/ci-local.sh --force > "$LK/w.out" 2>&1; echo "$?" > "$LK/w.rc" ) &
  wpid=$!
  i=0; while [ ! -f "$LK/suite.started" ] && [ "$i" -lt 300 ]; do sleep 0.1; i=$((i + 1)); done
  python3 "$R/loomwright/scripts/fixture-app.py" --port 0 --portfile "$LK/listener.port" >/dev/null 2>&1 &
  lsn=$!; echo "$lsn" >> "$LK/pids"
  i=0; while [ ! -s "$LK/listener.port" ] && [ "$i" -lt 100 ]; do sleep 0.1; i=$((i + 1)); done
  : > "$LK/listener.up"
  wait "$wpid"
  out="$(cat "$LK/w.out")"
  if [ "$(cat "$LK/w.rc")" = 0 ] && [ -s "$LK/listener.port" ] && ! has "survivor pid=" && has "^ci-local: PASS after" \
     && hasf "ci-local: leak gate — note: new listener pid=$lsn not attributable to this run (not failed)"; then
    ok "(LK4) a concurrent unrelated listener: 'not attributable to this run (not failed)' note, PASS"
  else no "(LK4) rc=$(cat "$LK/w.rc") listener=$lsn out=$out"; fi
  kill_leaks
else no "(LK4) lsof is not installed — the listener half cannot be exercised here"; fi

# (LK5) lsof absent: the listener half says so, the process half (environment marker) still FAILs leg (i).
FIXTURE_LEAK=python CI_LOCAL_LSOF="$NO_LSOF" CI_LOCAL_LEAK_SETTLE=1 run --force
lp="$(lk_leaked)"
if [ "$rc" -eq 1 ] && [ -n "$lp" ] && hasf "ci-local: leak gate — listeners unchecked (lsof absent)" \
   && hasf "inherited-fd marker off (lsof absent)" && has "^ci-local: leak gate — survivor pid=$lp " && lk_verdict 1; then
  ok "(LK5) lsof absent: 'listeners unchecked (lsof absent)', the environment marker still FAILs the leak"
else no "(LK5) rc=$rc leaked=[$lp] out=$out"; fi
kill_leaks
# MUTATION CONTROL — the export deleted: no process carries the variable, so (LK5) can no longer FAIL.
if lk_mutant '/^  export LOOMWRIGHT_CI_LOCAL_RUN="\$leak_id"$/ { n++; next } { print } END { exit n != 1 }'; then
  : > "$FIXTURE_LOG"; out="$(cd "$R" && FIXTURE_LEAK=python CI_LOCAL_LSOF="$NO_LSOF" CI_LOCAL_LEAK_SETTLE=1 bash scripts/ci-local-mutant.sh --force 2>&1)"; rc=$?
  if [ "$rc" -eq 0 ] && ! has "survivor pid="; then ok "(LK5) MUTATION CONTROL: without the LOOMWRIGHT_CI_LOCAL_RUN export the leak passes — (LK5) pins the marker"
  else no "(LK5) MUTATION CONTROL: the export-less mutant still failed — (LK5) proves nothing: rc=$rc out=$out"; fi
else no "(LK5) MUTATION CONTROL: mutant not built"; fi
kill_leaks; rm -f "$R/scripts/ci-local-mutant.sh"

# (LK6) the snapshot fails: FAIL CLOSED before the suite runs, the old stamp removed.
lkey="$(lk_key)"; [ -n "$lkey" ] && echo seeded > "$state/pass/$lkey"
PATH="$LK/psfail:$PATH" run --force
if [ "$rc" -eq 1 ] && [ -n "$lkey" ] && [ ! -e "$state/pass/$lkey" ] && [ ! -s "$FIXTURE_LOG" ] \
   && [ "$(log_verdict "$(logpath)")" = "ci-local: FAIL after 0s — leak gate: ps snapshot failed (nothing cached)" ]; then
  ok "(LK6) ps snapshot fails: 'leak gate: ps snapshot failed (nothing cached)', exit 1, nothing ran, stamp removed"
else no "(LK6) rc=$rc stamp=$([ -e "$state/pass/$lkey" ] && echo kept || echo gone) ran=[$(tr '\n' ' ' < "$FIXTURE_LOG")] out=$out"; fi

# (LK7) the documented fail-open: a ps that cannot show the environment AND no lsof — 'unverifiable', no
# FAIL, even with leg (i) leaking (the wording is pinned; the leak is stopped below).
FIXTURE_LEAK=python PATH="$LK/envblind:$PATH" CI_LOCAL_LSOF="$NO_LSOF" CI_LOCAL_LEAK_SETTLE=1 run --force
if [ "$rc" -eq 0 ] && hasf "ci-local: leak gate — unverifiable (ps cannot show the environment)" \
   && hasf "environment marker unverifiable" && ! has "survivor pid=" && has "^ci-local: PASS after"; then
  ok "(LK7) env-blind ps + no lsof: 'leak gate — unverifiable (ps cannot show the environment)', not failed"
else no "(LK7) rc=$rc out=$out"; fi
kill_leaks

# (LK8) env-blind ps WITH lsof: the inherited-fd marker alone still FAILs leg (ii) — the case macOS
# presents for every Apple platform binary such as /bin/sleep, whose environment ps -E never shows.
FIXTURE_LEAK=nohup PATH="$LK/envblind:$PATH" CI_LOCAL_LEAK_SETTLE=1 run --force
np="$(lk_leaked)"
if [ "$rc" -eq 1 ] && [ -n "$np" ] && hasf "attributing by the inherited fd marker only" \
   && hasf "ci-local: leak gate — survivor pid=$np sleep 271" && lk_verdict 1; then
  ok "(LK8) env-blind ps + lsof: the inherited fd marker FAILs the nohup'd 'sleep 271'"
else no "(LK8) rc=$rc leaked=[$np] out=$out"; fi
kill_leaks
# MUTATION CONTROL — the marker fd never opened: (LK8) can no longer FAIL.
if lk_mutant '/^  exec 9< "\$tmpd\/leak\.fd"$/ { n++; next } { print } END { exit n != 1 }'; then
  : > "$FIXTURE_LOG"; out="$(cd "$R" && FIXTURE_LEAK=nohup PATH="$LK/envblind:$PATH" CI_LOCAL_LEAK_SETTLE=1 bash scripts/ci-local-mutant.sh --force 2>&1)"; rc=$?
  if [ "$rc" -eq 0 ] && ! has "survivor pid="; then ok "(LK8) MUTATION CONTROL: without the fd-9 marker the env-blind leak passes — (LK8) pins the fd half"
  else no "(LK8) MUTATION CONTROL: the fd-less mutant still failed — (LK8) proves nothing: rc=$rc out=$out"; fi
else no "(LK8) MUTATION CONTROL: mutant not built"; fi
kill_leaks; rm -f "$R/scripts/ci-local-mutant.sh"

# (LK9) a bad CI_LOCAL_LEAK_SETTLE is a usage error.
CI_LOCAL_LEAK_SETTLE=soon run --force
if [ "$rc" -eq 2 ] && has "CI_LOCAL_LEAK_SETTLE must be" && [ ! -s "$FIXTURE_LOG" ]; then ok "(LK9) a non-integer CI_LOCAL_LEAK_SETTLE: exit 2, nothing ran"
else no "(LK9) rc=$rc out=$out"; fi

# (LK10) the early phase red: the gate still reports (report-only), the early-red verdict stands.
FIXTURE_FAIL_A=1 CI_LOCAL_LEAK_SETTLE=1 run --force
if [ "$rc" -eq 1 ] && hasf "ci-local: leak gate — clean (0 new processes survived)" \
   && grep -q "^ci-local: FAIL after [0-9]*s — early gates failed; pool skipped (nothing cached)\$" <<<"$(log_verdict "$(logpath)")" \
   && ! ran one && ! has "leak gate: "; then
  ok "(LK10) early phase red: the leak gate reports, the early-red verdict stands"
else no "(LK10) rc=$rc out=$out"; fi

# (LK11) the after-suite snapshot fails (full run): FAIL, the old stamp removed.
lkey="$(lk_key)"; [ -n "$lkey" ] && echo seeded > "$state/pass/$lkey"
rm -f "$LK/ps.fail"
FIXTURE_LEAK=psfail PATH="$LK/psfailafter:$PATH" CI_LOCAL_LEAK_SETTLE=1 run --force
if [ "$rc" -eq 1 ] && [ -n "$lkey" ] && [ ! -e "$state/pass/$lkey" ] && ran one \
   && hasf "ci-local: leak gate — the ps snapshot after the suite failed" \
   && has "^ci-local: FAIL after [0-9]*s — leak gate: ps snapshot failed (nothing cached)\$"; then
  ok "(LK11) the after-suite snapshot fails: 'leak gate: ps snapshot failed (nothing cached)', stamp removed"
else no "(LK11) rc=$rc stamp=$([ -e "$state/pass/$lkey" ] && echo kept || echo gone) out=$out"; fi
rm -f "$LK/ps.fail"

# --affected runs the same gate (LK12-LK14): one.sh edited, so test-one.sh is in the plan. --affected
# never reads, writes or removes a pass stamp, so the pass dir stays exactly as it was.
echo ': edited' >> "$R/loomwright/scripts/one.sh"
rm -f "$state/pass/"*
# (LK12) --affected, leg (ii) leaking: FAIL with the --affected leak verdict.
FIXTURE_LEAK=nohup CI_LOCAL_LEAK_SETTLE=1 run --affected
np="$(lk_leaked)"
if [ "$rc" -eq 1 ] && [ -n "$np" ] && ran one && hasf "ci-local: leak gate — survivor pid=$np sleep 271" \
   && has "^ci-local --affected: FAIL after [0-9]*s — leak gate: 1 process(es) survived the suite\$" \
   && [ -z "$(ls "$state/pass")" ]; then
  ok "(LK12) --affected with a leak: 'ci-local --affected: FAIL … leak gate: 1 process(es) survived the suite', no stamp"
else no "(LK12) rc=$rc leaked=[$np] pass=[$(ls "$state/pass")] out=$out"; fi
kill_leaks
# (LK13) --affected, every leak-gate snapshot fails: FAIL closed before the suite runs.
PATH="$LK/psfail:$PATH" run --affected
if [ "$rc" -eq 1 ] && [ ! -s "$FIXTURE_LOG" ] && [ -z "$(ls "$state/pass")" ] \
   && has "^ci-local --affected: FAIL after 0s — leak gate: ps snapshot failed\$"; then
  ok "(LK13) --affected, ps snapshot fails: 'ci-local --affected: FAIL after 0s — leak gate: ps snapshot failed', nothing ran"
else no "(LK13) rc=$rc ran=[$(tr '\n' ' ' < "$FIXTURE_LOG")] out=$out"; fi
# (LK14) --affected, the after-suite snapshot fails: FAIL.
rm -f "$LK/ps.fail"
FIXTURE_LEAK=psfail PATH="$LK/psfailafter:$PATH" CI_LOCAL_LEAK_SETTLE=1 run --affected
if [ "$rc" -eq 1 ] && ran one && [ -z "$(ls "$state/pass")" ] \
   && hasf "ci-local: leak gate — the ps snapshot after the suite failed" \
   && has "^ci-local --affected: FAIL after [0-9]*s — leak gate: ps snapshot failed\$"; then
  ok "(LK14) --affected, the after-suite snapshot fails: 'ci-local --affected: FAIL … leak gate: ps snapshot failed'"
else no "(LK14) rc=$rc out=$out"; fi
rm -f "$LK/ps.fail"
( cd "$R" && git checkout -q -- loomwright/scripts/one.sh )

# (LK15-LK17) a hung lsof (a stale network mount) is bounded: the stub `exec sleep 30`s on the named
# call, else answers like the real lsof (or with nothing when lsof is absent). Each run returns well
# inside the hang, says which read went unchecked, and reports no survivor and no leak verdict.
REAL_LSOF="$(command -v lsof || true)"
mkdir -p "$LK/lsofhang"
{
  echo '#!/bin/sh'
  echo 'case "$*" in'
  echo "  *-sTCP:LISTEN*) n=\$(( \$(cat \"$LK/lsof.lsn.n\" 2>/dev/null || echo 0) + 1 )); echo \"\$n\" > \"$LK/lsof.lsn.n\""
  echo '    case "$LSOF_HANG" in all) hang=1 ;; after) [ "$n" -lt 2 ] || hang=1 ;; esac ;;'
  echo '  *" -t "*) case "$LSOF_HANG" in all|fd) hang=1 ;; esac ;;'
  echo 'esac'
  echo "if [ -n \"\${hang:-}\" ]; then echo \"\$\$\" >> \"$LK/pids\"; exec sleep 30; fi"
  if [ -n "$REAL_LSOF" ]; then echo "exec \"$REAL_LSOF\" \"\$@\""; else echo 'exit 1'; fi
} > "$LK/lsofhang/lsof"
chmod +x "$LK/lsofhang/lsof"
lk_hang() { # lk_hang all|after|fd — one full run against the hanging stub; sets out, rc, el
  rm -f "$LK/lsof.lsn.n"
  local t0; t0=$(date +%s)
  LSOF_HANG="$1" CI_LOCAL_LSOF="$LK/lsofhang/lsof" CI_LOCAL_LSOF_BOUND=1 CI_LOCAL_LEAK_SETTLE=1 run --force
  el=$(( $(date +%s) - t0 ))
}
LSN_CUT="ci-local: leak gate — listeners unchecked (lsof timed out after 1s)"
FD_CUT="ci-local: leak gate — inherited-fd marker unchecked (lsof timed out after 1s)"
# (LK15) every lsof call hangs: both halves reported unchecked.
lk_hang all
if [ "$rc" -eq 0 ] && [ "$el" -lt 20 ] && hasf "$LSN_CUT" && hasf "$FD_CUT" && ! has "survivor pid=" && ! has "leak gate: " \
   && has "^ci-local: PASS after"; then
  ok "(LK15) lsof hangs on every call: bounded (${el}s), listeners and inherited-fd marker unchecked, no survivor, PASS"
else no "(LK15) rc=$rc ${el}s out=$out"; fi
kill_leaks
# (LK16) only the after-suite listener read hangs.
lk_hang after
if [ "$rc" -eq 0 ] && [ "$el" -lt 20 ] && hasf "$LSN_CUT" && ! hasf "$FD_CUT" && ! has "survivor pid=" && ! has "leak gate: " \
   && has "^ci-local: PASS after"; then
  ok "(LK16) only the after-suite listener read hangs: bounded (${el}s), listeners unchecked, no survivor, PASS"
else no "(LK16) rc=$rc ${el}s out=$out"; fi
kill_leaks
# (LK17) only the -t fd-holder probe hangs.
lk_hang fd
if [ "$rc" -eq 0 ] && [ "$el" -lt 20 ] && hasf "$FD_CUT" && ! hasf "$LSN_CUT" && ! has "survivor pid=" && ! has "leak gate: " \
   && has "^ci-local: PASS after"; then
  ok "(LK17) only the -t fd-holder probe hangs: bounded (${el}s), inherited-fd marker unchecked, no survivor, PASS"
else no "(LK17) rc=$rc ${el}s out=$out"; fi
kill_leaks
# (LK18) a bad CI_LOCAL_LSOF_BOUND is a usage error.
CI_LOCAL_LSOF_BOUND=0 run --force
if [ "$rc" -eq 2 ] && has "CI_LOCAL_LSOF_BOUND must be" && [ ! -s "$FIXTURE_LOG" ]; then ok "(LK18) CI_LOCAL_LSOF_BOUND=0: exit 2, nothing ran"
else no "(LK18) rc=$rc out=$out"; fi

# (LOC) — the caller's UTF-8 locale never reaches a gate or a test (see LOCALE in ci-local.sh).
build_fixture
export FIXTURE_LC="$tmp/lc.log"
echo 'echo "gate ${LC_ALL:-unset}" >> "$FIXTURE_LC"' > "$R/scripts/check-a.sh"
echo 'echo "test ${LC_ALL:-unset}" >> "$FIXTURE_LC"' > "$R/scripts/test-extra.sh"
sed '/^export LC_ALL=C$/d' "$R/scripts/ci-local.sh" > "$R/scripts/ci-local-mutant.sh"
# lc_seen SCRIPT — run it as a C.UTF-8 caller would; prints the distinct "<kind> <LC_ALL>" lines.
lc_seen() {
  : > "$FIXTURE_LC"
  ( cd "$R" && unset LC_ALL && export LANG=C.UTF-8 && bash "scripts/$1" --force ) > "$tmp/lc.out" 2>&1 || true
  env LC_ALL=C sort -u "$FIXTURE_LC" | tr '\n' ','
}
seen="$(lc_seen ci-local.sh)"
if [ "$seen" = "gate C,test C," ]; then ok "(LOC) LANG=C.UTF-8 caller: the gate and the test both run under LC_ALL=C"
else no "(LOC) seen=[$seen] out=$(cat "$tmp/lc.out")"; fi
seen="$(lc_seen ci-local-mutant.sh)"
if ! cmp -s "$R/scripts/ci-local.sh" "$R/scripts/ci-local-mutant.sh" && [ "$seen" = "gate unset,test unset," ]; then
  ok "(LOC) MUTATION CONTROL: without the pin neither sees LC_ALL"
else no "(LOC) mutation control: seen=[$seen] out=$(cat "$tmp/lc.out")"; fi
rm -f "$R/scripts/ci-local-mutant.sh"
unset FIXTURE_LC

# (A)
run --bogus
if [ "$rc" -eq 2 ]; then ok "(A) unknown argument: exit 2"; else no "(A) rc=$rc"; fi

# (W)
glob='loomwright/scripts/test-\*.sh loomwright/scripts/adapters/\*/test-\*.sh'
if grep -q "($glob)" "$SUT" && grep -q "($glob)" "$REPO_ROOT/loomwright/scripts/run-self-tests.sh"; then ok "(W) suite glob matches run-self-tests.sh"
else no "(W) ci-local.sh's loomwright glob drifted from run-self-tests.sh's"; fi
if grep -q 'bash scripts/test-ci-local.sh' "$REPO_ROOT/.github/workflows/ci.yml"; then ok "(W) ci.yml runs this self-test"
else no "(W) .github/workflows/ci.yml does not run scripts/test-ci-local.sh"; fi
if grep -q 'bash loomwright/scripts/build-capabilities.sh --check' "$REPO_ROOT/.github/workflows/ci.yml"; then ok "(W) ci.yml runs the capability-contract staleness gate (so ci-local does too)"
else no "(W) .github/workflows/ci.yml does not run loomwright/scripts/build-capabilities.sh --check"; fi

# (RG) — the real tree's repo-wide gates run under --affected: a changed doc plus a NEW untracked script (nothing maps
# to either) in a copy of this checkout. Each gate reads every script or doc, so its own name never maps to the file
# that breaks it: only the early set reaches it. A new gate of this kind carries the marker and joins this list.
RG="$tmp/rg"; mkdir -p "$RG"
( cd "$REPO_ROOT" && git ls-files -z -co --exclude-standard | while IFS= read -r -d '' f; do [ ! -f "$f" ] || printf '%s\0' "$f"; done \
    | tar --null -T - -cf - ) | tar -xf - -C "$RG"
( cd "$RG" && git init -q . && git add -A && git -c user.name=t -c user.email=t@t commit -qm base && git update-ref refs/remotes/origin/main HEAD \
    && echo ': new' > loomwright/scripts/rg-new.sh && echo 'edited' >> loomwright/docs/HOOKS.md )
rg_out="$(cd "$RG" && bash scripts/ci-local.sh --affected --list 2>&1)"; rg_rc=$?
rg_miss=""
for g in scripts/check-plain-language.sh scripts/test-check-plain-language.sh loomwright/scripts/test-no-pipefail-grep-q.sh \
         loomwright/scripts/test-no-fixed-sleep-race.sh loomwright/scripts/test-no-junk-tracked-files.sh \
         loomwright/scripts/test-no-self-matching-wait.sh loomwright/scripts/test-park-plain.sh loomwright/scripts/test-hook-payload-contract.sh \
         loomwright/scripts/test-committed-twin-scrub.sh; do
  grep -qxF "early: $g" <<<"$rg_out" || rg_miss="$rg_miss $g"
done
if [ "$rg_rc" -eq 0 ] && grep -qxF "  loomwright/scripts/rg-new.sh" <<<"$rg_out" && [ -z "$rg_miss" ]; then
  ok "(RG) a changed doc and a new script: --affected runs every repo-wide gate"
else no "(RG) rc=$rg_rc — --affected skips:$rg_miss"; fi
rm -rf "$RG"

echo
echo "test-ci-local: $pass passed, $fail failed"
[ "$fail" -eq 0 ]
