#!/usr/bin/env bash
# ci-local.sh — the ONE local test command (pre-push: `--affected`; GitHub CI runs the full suite on
# the PR): a full run is every gate the `ci` CI job runs, in one concurrent pool,
# safe to call from any number of sessions, and free to repeat on an unchanged tree.
#
# Why it exists: sessions kept hand-rolling `for t in …/test-*.sh; do bash "$t"; done` loops before
# each push — serial (1 of N cores), a shared fixed /tmp log, root gates forgotten (PR #217/#218),
# and the same unchanged tree re-tested several times a session while other sessions did the same,
# all contending for the same CPUs. This script fixes each of those by construction:
#
#   SAME GATES AS CI   every `bash scripts/<gate>.sh [--self-test]` line in .github/workflows/ci.yml
#                      and every `bash loomwright/scripts/<gate>.sh --check` line
#                      (derived, not hand-listed — a gate added to ci.yml is picked up automatically)
#                      + every root scripts/test-*.sh + the loomwright self-test suite. All of them
#                      run through loomwright/scripts/run-self-tests.sh (concurrency, per-test
#                      watchdog, `# run-self-tests: serial` marker, egress-hermetic layer, every
#                      failure's full log printed, fail-closed on a missing result) in two phases:
#                      the EARLY PHASE below, then ONE pool with every other entry.
#   EARLY PHASE        a full run first runs the EARLY SET, and starts the pool only when all of it
#                      passed. The early set is DERIVED, never hand-listed: (a) every ci.yml gate
#                      whose script basename is not test-*.sh (each scripts/check-*.sh /
#                      scripts/validate-version.sh line with its argument, and each
#                      `loomwright/scripts/<x>.sh --check` line), plus (b) every planned self-test
#                      carrying the exact line `# run-self-tests: early` (selected by
#                      `run-self-tests.sh --select-marked early` — one marker parser). A test that
#                      reads EVERY script or doc needs that line: no changed file's name maps to it, so
#                      without it --affected skips it (test-ci-local.sh (RG) lists them). A red early
#                      entry ends the run at once: every early failure is printed (all of them run),
#                      the PASS stamp for the key is removed, the verdict is `ci-local: FAIL … early
#                      gates failed; pool skipped`, exit 1 — in seconds instead of after the whole
#                      pool. A green early phase runs the pool with the remaining entries, so every
#                      entry still runs exactly once and a green run stamps exactly as before.
#   UNTRACKED FILES    check-vendor-coupling.sh scans `git ls-files`, so a NEW file was invisible
#                      to it until staged (PR #294). Here it runs against a throwaway index holding
#                      the whole working tree (`git add -A` into a temp GIT_INDEX_FILE — your real
#                      index and staging area are never touched), so local == what CI will see
#                      once you commit everything.
#   PASS CACHE         a full pass stamps a content key: the working tree's git tree hash (tracked
#                      + untracked, .gitignore'd files excluded) + origin/main's sha (check-doc-
#                      currency compares against the merge-base) + OS. The same key later — in
#                      this session, another session, or another worktree of this repo — returns
#                      instantly. Only PASSES are cached; a failure always re-runs. Stamps live in
#                      `<ci-slot.sh dir>/pass/` — the repo-keyed state dir every checkout of this
#                      repo shares (primary, linked worktrees, lane clones), so a tree that passed
#                      in any checkout is cached for all.
#   SHARED CI SLOTS    full runs take one of N machine-wide slots from loomwright/scripts/ci-slot.sh
#                      (default N = max(1, floor(CPUs / 6)); LOOMWRIGHT_CI_SLOTS overrides), keyed
#                      by the repo's normalised `origin` URL — the git-common-dir only as the
#                      no-origin fallback. A run with N starts only while fewer than N suites run
#                      across every checkout; the rest wait in ticket order and print their position.
#                      Each run gets SELF_TEST_JOBS = max(2, floor(CPUs / N)) unless SELF_TEST_JOBS is
#                      set (an explicit value wins). LOOMWRIGHT_CI_SLOTS=1 makes this run wait until no
#                      other suite runs, then use every CPU; strict one-at-a-time across sessions needs
#                      the same value in every session (a larger-N session may still start beside it,
#                      and a smaller-N waiter can be passed while the pool is at its cap — ci-slot.sh
#                      CLAIM BY COUNT). A waiter re-checks the cache after it gets a slot, so
#                      if a holder just verified the same tree it returns at once. A slot whose
#                      holder pid is dead is taken over. Sharing assumes every checkout's `origin`
#                      is the same remote URL; a clone whose `origin` is a local path does not share.
#   LOCALE             the script exports LC_ALL=C before anything runs, so every gate and self-test
#                      gets it whatever the caller's LANG / LC_* say. macOS awk aborts with `towc:
#                      multibyte conversion failure` on non-UTF-8 input under a UTF-8 locale such as
#                      LANG=C.UTF-8, which failed self-tests that pass under C. A test that needs
#                      another locale sets it itself. Honest limit: this covers ci-local only; a
#                      self-test run directly still gets the caller's locale.
#                      GitHub CI does not pin it, so a locale-dependent check can differ there:
#                      `${#var}` counts bytes here and characters under a UTF-8 locale.
#   TREE MOVED         the key is recomputed after the run; if the tree changed mid-run (a
#                      concurrent writer on this checkout), the verdict is reported but NOT cached.
#   RUN LOGS           every run that starts the pool (plain, --force, --affected) keeps its whole
#                      transcript (stdout + stderr, FAIL banners included) in
#                      `<ci-slot.sh dir>/runs/<key>-<YYYYmmddTHHMMSSZ>-<pid>[-affected].log` and
#                      prints that path as its first and its last line (on FAIL and INT/TERM too).
#                      A finished log ends with its verdict line (`ci-local: PASS …` / `ci-local:
#                      FAIL …`; an --affected log with the affected-only marker), so a result is
#                      read later with --last instead of re-running the suite to see it. At most 20
#                      logs are kept (shared by every checkout of the repo): every log still being
#                      written (no verdict line, owner pid alive) is kept — never pruned mid-run, so
#                      a long or queued run keeps its transcript however many runs start after it —
#                      and the newest finished logs fill the rest. Only when more than 20 runs are
#                      live at once do more than 20 (all live) remain (honest limit: a pid reused
#                      after a SIGKILL keeps that verdict-less log until the new owner exits). A
#                      cached PASS found before the slot acquire, and --list, write no log.
#   --affected         the inner-loop check while iterating — NOT a pre-push gate. The changed set is
#                      every file differing between `git merge-base origin/main HEAD` and the working
#                      tree, plus untracked non-ignored files (HEAD when origin/main is absent). Map:
#                      loomwright/scripts/<x>.sh ⇒ loomwright/scripts/test-<x>.sh; scripts/<x>.sh ⇒
#                      scripts/test-<x>.sh (each when it exists); a test-*.sh the full run would run
#                      ⇒ itself; a part test-<x>.d/<p>.sh ⇒ test-<x>.sh. A mapped test-<x>.sh also
#                      brings its test-<x>.<g>.sh pool entries (a parted suite, part-groups-lib.sh:
#                      the runner alone is only group 1). Plus, always, the EARLY SET (see EARLY PHASE: the non-test-*.sh
#                      ci.yml gates with their arguments, `--check` gates included, and the
#                      `# run-self-tests: early` tests).
#                      The plan is a subset of the full plan, run through the same pool under a CI
#                      slot. A changed file with no mapped suite is listed under "not covered by
#                      --affected:". It never reads, writes or removes a pass stamp, and always ends
#                      with the affected-only marker line. Honest limit: a file-name map only — a
#                      change that breaks a suite with a different name is caught by the full run.
#   --early            the CHEAP checks only: exactly the EARLY SET (the static ci.yml gates and the
#                      `# run-self-tests: early` tests), with no changed-file map — `--affected` with
#                      an empty changed set. The form a caller uses when another gate (GitHub's
#                      required checks on the PR) runs the full suite on the same head, so the slow
#                      pool is not run twice (automate-wave.sh `wave-build`, ci_gate). Same pool, slot,
#                      log, leak gate and affected-only marker as --affected; never stamps; its lines
#                      say `ci-local --early:`.
#   --last             prints the newest saved FULL-run log for the current content key and its
#                      verdict (`ci-local --last: PASS|FAIL <log>`); `stale-key` (newest full log of
#                      another tree) when none matches; `INCOMPLETE` for a log with no verdict line
#                      (interrupted, or still being written by another checkout); `UNVERIFIED` for a
#                      run that passed while the tree changed under it (its verdict says NOT cached —
#                      it vouches for no tree, so --last exits 1). Runs no gate.
#   --wait             --last that first BLOCKS while that log is still being written (its owner pid
#                      alive, no verdict line — the same in-flight test the prune uses), polling every
#                      CI_LOCAL_WAIT_POLL s for at most CI_LOCAL_WAIT_MAX s (default 540: under the 600 s
#                      a single agent tool call may block), then prints what --last prints. Still
#                      running at the deadline ⇒ `ci-local --wait: STILL-RUNNING …`, exit 3: call it
#                      again. This is the wait primitive for a run that outlived its caller's tool call
#                      (a full run takes ~10 min, so an agent's foreground call is moved to the
#                      background): it waits on the run's own pid, never on a process NAME — a
#                      `pgrep -f scripts/ci-local.sh` loop matches the waiting shell itself (the agent's
#                      Bash tool runs the whole command line as one `zsh -c "<command>"`), so it never
#                      exits. Honest limit: a run that has not yet printed its `ci-local: log` line has
#                      no log to wait on — --wait then reports the previous state at once.
#   LEAK GATE          a run that starts the suite (plain, --force, --affected) FAILS when a process
#                      the suite started is still alive after it. Before the early phase (--affected:
#                      before its runner call) it exports LOOMWRIGHT_CI_LOCAL_RUN=<unique run id>,
#                      opens a per-run marker file on fd 9 (both inherited by the runner and every
#                      descendant, nohup'd and re-parented ones included) and takes ONE env-showing
#                      `ps` snapshot (pid + lstart; the form is picked by a feature probe — the
#                      snapshot's own `ps` line must show the marker — never by `uname`: BSD
#                      `ps -axE -ww`, then procps `ps axeww`). After the suite it takes the same
#                      snapshot again. A SURVIVOR is a process that is absent from the before-snapshot
#                      (pid + lstart), owned by this user, carries this run's marker — the variable
#                      in its environment OR the marker file open on an inherited fd (`lsof`) — and
#                      is still alive after a settle poll of at most CI_LOCAL_LEAK_SETTLE s that ends
#                      as soon as no candidate is left. Each survivor prints `ci-local: leak gate —
#                      survivor pid=<p> <command>`; the verdict is `ci-local: FAIL after <N>s — leak
#                      gate: <K> process(es) survived the suite (nothing cached)`, the stamp is
#                      removed, exit 1. No survivor prints `ci-local: leak gate — clean (0 new
#                      processes survived)`. Attribution is by the inherited marker, never by a path,
#                      so a concurrent ci-local (its own run id) or another session's process never
#                      fails this run. New TCP listeners (`lsof -iTCP -sTCP:LISTEN`, before vs after)
#                      that are not survivors print `ci-local: leak gate — note: new listener pid=<p>
#                      not attributable to this run (not failed)`. A failing snapshot fails CLOSED
#                      (`… — leak gate: ps snapshot failed (nothing cached)`). The gate only reports:
#                      it never signals a survivor. A cached PASS, --list, --last and --wait never
#                      run it. The suite runs with this script's saved copies of the caller's
#                      stdout/stderr (fds 3/4, see RUN LOGS) closed, so a process it leaves behind
#                      cannot hold the caller's output open: a caller that captures this script's
#                      output (`out="$(ci-local.sh)"`) gets the verdict at once, not when the leaked
#                      process finally exits.
#                      Honest limits: (1) a process that scrubs its environment (`env -i`, a daemon
#                      that clears it) AND closes its inherited fds is invisible; (2) another user's
#                      process is never counted; (3) macOS hides the environment of Apple platform
#                      binaries (/bin/sleep, /bin/bash, /usr/bin/nc …) from `ps -E` — probed
#                      2026-10-24, a `nohup sleep` grandchild showed no environment — so there only
#                      the inherited fd attributes them; (4) without `lsof` the fd half and the
#                      listener half are off (`ci-local: leak gate — listeners unchecked (lsof
#                      absent)`) and only the environment half runs; (5) a platform whose `ps` cannot
#                      show the environment prints `ci-local: leak gate — environment unverifiable
#                      (ps cannot show the environment); attributing by the inherited fd marker only`,
#                      and with `lsof` absent too it prints `ci-local: leak gate — unverifiable (ps
#                      cannot show the environment)` and does not FAIL — the one documented fail-open
#                      case; (6) a nested ci-local run re-exports its own id and re-opens fd 9, so a
#                      process it leaves behind is attributed to the nested run only; (7) each `lsof`
#                      call (the two listener reads and the fd-holder probe) is bounded by
#                      CI_LOCAL_LSOF_BOUND s, then killed: a cut-off listener read prints `ci-local:
#                      leak gate — listeners unchecked (lsof timed out after <N>s)`, a cut-off probe
#                      `ci-local: leak gate — inherited-fd marker unchecked (lsof timed out after
#                      <N>s)` — only the environment half attributes then, and with the environment
#                      also hidden that run attributes nothing (report-only, never a FAIL). lsof runs
#                      without the marker variable and with fd 9 closed, so a hung lsof is never
#                      counted as a survivor. No `-b`: on macOS it makes the fd-holder probe fail
#                      with a status error on the marker path.
#
# usage: ci-local.sh [--force] [--list] | --affected [--list] | --early [--list] | --last | --wait
#   --force     ignore the pass cache and run everything
#   --list      print the planned gate/test list, the early set (`early:` lines) and the content
#               key, run nothing (with --affected: the changed files, the affected plan, its early
#               set and the uncovered files)
#   --affected  run only the suites mapped from the changed files + the early set (never stamps)
#   --early     run only the early set (the cheap checks; never stamps)
#   --last      show the newest saved full-run log for this tree and its verdict, run nothing
#   --wait      --last, after blocking while this tree's newest run is still in flight
#   --last/--wait take no other flag, --affected/--early do not take --force, and --affected and
#   --early exclude each other (exit 2)
# env:   SELF_TEST_JOBS / SELF_TEST_TIMEOUT   passed through to run-self-tests.sh
#        CI_LOCAL_LOCK_WAIT   seconds to wait for a CI slot before failing (default 1800)
#        CI_LOCAL_WAIT_MAX / CI_LOCAL_WAIT_POLL   --wait's deadline (default 540) and poll interval
#                             in seconds (default 5)
#        LOOMWRIGHT_CI_SLOTS  number of shared slots (see SHARED CI SLOTS; never raise it to "go faster")
#        CI_LOCAL_LEAK_SETTLE  seconds a leak candidate may take to exit before it counts (default 5)
#        CI_LOCAL_LSOF        the lsof command the leak gate runs (default `lsof`; a name that does
#                             not resolve is treated as lsof absent)
#        CI_LOCAL_LSOF_BOUND  seconds each leak-gate lsof call may take before it is killed (default 10)
#        LOOMWRIGHT_CI_LOCAL_RUN  SET by this script (the leak gate's run id), never read from the caller
# exit:  0 = every gate passed (fresh or cached) · 1 = a gate failed / fail-closed condition · 2 = usage
#        --last: 0 = PASS · 1 = FAIL / UNVERIFIED / INCOMPLETE / stale-key / no log
#        --wait: as --last, plus 3 = still running at the deadline (call --wait again)
#
# Honest limits: (1) .gitignore'd files are outside the key — a test that reads one is not
# re-run when only it changes (none should; tests build their fixtures in mktemp dirs).
# (2) NOT run here: ci.yml's sdk-spike step (npm ci + build + node suites) — CI still runs it.
# (3) This is macOS-green, not CI-green: the BSD/GNU userland differences in CLAUDE.md still apply.
# Self-test: scripts/test-ci-local.sh. Portability: bash 3.2 safe, no GNU-only flags.
set -euo pipefail
shopt -s nullglob
# See LOCALE in the header.
export LC_ALL=C

force=0; list=0; affected=0; early=0; last=0; wait=0
while [ "$#" -gt 0 ]; do
  case "$1" in
    --force) force=1; shift ;;
    --list)  list=1; shift ;;
    --affected) affected=1; shift ;;
    --early) early=1; shift ;;
    --last)  last=1; shift ;;
    --wait)  last=1; wait=1; shift ;;
    # --help = the header comment block: every line after the shebang up to the first line that is
    # not a comment. Anchored on comment-ness, not on whatever code follows the header.
    -h|--help) awk 'NR == 1 { next } !/^#/ { exit } { sub(/^# ?/, ""); print }' "${BASH_SOURCE[0]}"; exit 0 ;;
    *) echo "ci-local: unknown argument: $1 (try --help)" >&2; exit 2 ;;
  esac
done
# --affected and --last are modes of their own: neither consults the pass cache (so --force means
# nothing to them) and they exclude each other. Refuse a mix rather than guess which was meant.
# --wait is --last plus a blocking wait (it sets last=1), so it inherits --last's exclusions.
if { [ "$last" -eq 1 ] && [ $((force + list + affected + early)) -gt 0 ]; } \
   || { [ $((affected + early)) -gt 0 ] && [ "$force" -eq 1 ]; } || [ $((affected + early)) -gt 1 ]; then
  echo "ci-local: conflicting options — use [--force] [--list], --affected [--list], --early [--list], --last or --wait alone (try --help)" >&2
  exit 2
fi
# --early is --affected with an empty changed set: one plan filter, one run path. amode names the
# flag in every line the run prints, so an early-only result never reads as an --affected one.
amode=--affected
if [ "$early" -eq 1 ]; then affected=1; amode=--early; fi
wait_max="${CI_LOCAL_WAIT_MAX:-540}"; wait_poll="${CI_LOCAL_WAIT_POLL:-5}"
case "$wait_max" in ''|*[!0-9]*) echo "ci-local: CI_LOCAL_WAIT_MAX must be a non-negative integer, got '$wait_max'" >&2; exit 2 ;; esac
case "$wait_poll" in ''|.|*[!0-9.]*|*.*.*) echo "ci-local: CI_LOCAL_WAIT_POLL must be a positive number of seconds, got '$wait_poll'" >&2; exit 2 ;; esac
leak_settle="${CI_LOCAL_LEAK_SETTLE:-5}"
case "$leak_settle" in ''|*[!0-9]*) echo "ci-local: CI_LOCAL_LEAK_SETTLE must be a non-negative integer, got '$leak_settle'" >&2; exit 2 ;; esac
leak_lsof="${CI_LOCAL_LSOF:-lsof}"
leak_lsof_bound="${CI_LOCAL_LSOF_BOUND:-10}"
case "$leak_lsof_bound" in ''|0*|*[!0-9]*) echo "ci-local: CI_LOCAL_LSOF_BOUND must be a positive integer (no leading zero), got '$leak_lsof_bound'" >&2; exit 2 ;; esac

repo="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$repo"
runner="loomwright/scripts/run-self-tests.sh"
[ -f "$runner" ] || { echo "ci-local: $runner is missing — refusing to run" >&2; exit 1; }
[ -f .github/workflows/ci.yml ] || { echo "ci-local: .github/workflows/ci.yml is missing — cannot derive the CI gates" >&2; exit 1; }

slot_helper="loomwright/scripts/ci-slot.sh"
[ -f "$slot_helper" ] || { echo "ci-local: $slot_helper is missing — refusing to run" >&2; exit 1; }
lock_wait="${CI_LOCAL_LOCK_WAIT:-1800}"
case "$lock_wait" in ''|*[!0-9]*) echo "ci-local: CI_LOCAL_LOCK_WAIT must be a non-negative integer, got '$lock_wait'" >&2; exit 2 ;; esac
# The repo-keyed shared dir comes from the helper (never re-derived here): the PASS-cache check
# and --list need it before any slot is taken.
state="$(bash "$slot_helper" dir)" && [ -n "$state" ] \
  || { echo "ci-local: $slot_helper dir failed — cannot locate the shared state dir" >&2; exit 1; }
# --last only reads the shared dir; it creates nothing there.
[ "$last" -eq 1 ] || mkdir -p "$state/pass"
runs="$state/runs"
keep_runs=20
affected_marker="affected-only — not a CI result; GitHub CI runs the full suite on the PR"

tmpd="$(mktemp -d "${TMPDIR:-/tmp}/ci-local.XXXXXX")"
have_lock=0
acq_pid=""
log=""; log_open=0; tee_pids=""; verdict=""; verdict_fd=1

# finish_log — EXIT-trap half of the run log. Restores the real stdout/stderr, lets the two tee
# children drain (bounded: one still held open by a straggling grandchild is killed after ~5s, so a
# TERM still exits within seconds), then prints the verdict to the terminal AND appends it to the log
# — after the drain, so it is always the log's last content line — and ends with the log path.
finish_log() {
  local rc="$1" p i
  if [ "$log_open" -eq 1 ]; then
    exec 1>&3 2>&4 3>&- 4>&-
    for p in $tee_pids; do
      i=0
      while kill -0 "$p" 2>/dev/null && [ "$i" -lt 50 ]; do sleep 0.1; i=$((i + 1)); done
      kill -KILL "$p" 2>/dev/null || true
      wait "$p" 2>/dev/null || true
    done
  fi
  # A non-zero exit that set no verdict (slot timeout, malformed slot answer, a `set -e` abort) is a
  # FAIL; INT/TERM (130/143) leave the log without one, which --last reports as INCOMPLETE.
  if [ -z "$verdict" ] && [ "$rc" -ne 0 ] && [ "$rc" -ne 130 ] && [ "$rc" -ne 143 ]; then
    verdict="ci-local: FAIL (exit $rc) — see the message above"; verdict_fd=2
  fi
  # The log can only be gone if something outside the in-flight-aware prune removed it. Appending
  # would recreate it as a verdict-only stub that --last then trusts — say so instead.
  local log_gone=0
  [ -e "$log" ] || log_gone=1
  if [ -n "$verdict" ]; then
    if [ "$verdict_fd" -eq 2 ]; then printf '%s\n' "$verdict" >&2; else printf '%s\n' "$verdict"; fi
    [ "$log_gone" -eq 1 ] || printf '%s\n' "$verdict" >> "$log"
  fi
  if [ "$affected" -eq 1 ]; then
    printf '%s\n' "$affected_marker"
    [ "$log_gone" -eq 1 ] || printf '%s\n' "$affected_marker" >> "$log"
  fi
  if [ "$log_gone" -eq 1 ]; then
    printf 'ci-local: log %s was removed while this run wrote it — its transcript is lost (the verdict above is this run'\''s)\n' "$log" >&2
  else
    printf 'ci-local: log %s\n' "$log"
  fi
}

cleanup() {
  local rc=$?
  # A queued acquire still running (INT/TERM arrived mid-wait): stop it and reap it BEFORE the
  # release below, so it can neither claim a slot after that release nor write into $tmpd after the
  # rm. Its own TERM trap removes its ticket; the release then frees anything recorded under $$.
  if [ -n "$acq_pid" ]; then kill -TERM "$acq_pid" 2>/dev/null || true; wait "$acq_pid" 2>/dev/null || true; fi
  if [ "$have_lock" -eq 1 ]; then bash "$slot_helper" release --pid "$$" || true; fi
  if [ -n "$log" ]; then finish_log "$rc" || true; fi
  rm -rf "$tmpd"
}
trap cleanup EXIT
# Turn INT/TERM into a normal exit so the EXIT trap releases the slot (a SIGKILLed holder leaves a
# stale slot instead, which the next run takes over once that pid is gone).
trap 'exit 130' INT
trap 'exit 143' TERM

# runs_newest_first — the saved run logs (basenames), newest first: by the timestamp embedded in the
# name, ties (same second) by `ls -t` mtime order. Pure bash + POSIX sort, no stat/date flags.
runs_newest_first() {
  [ -d "$runs" ] || return 0
  local f s ts n=0
  ls -t "$runs" | while IFS= read -r f; do
    case "$f" in *.log) ;; *) continue ;; esac
    n=$((n + 1))
    s="${f%.log}"; s="${s%-affected}"; s="${s%-*}"; ts="${s##*-}"
    case "$ts" in [0-9][0-9][0-9][0-9][0-9][0-9][0-9][0-9]T[0-9][0-9][0-9][0-9][0-9][0-9]Z) ;; *) ts=00000000T000000Z ;; esac
    printf '%s %s %s\n' "$ts" "$n" "$f"
  done | env LC_ALL=C sort -k1,1r -k2,2n | cut -d' ' -f3-
}
# log_key NAME — the content key a log was written for (the name minus -<timestamp>-<pid>[-affected].log).
log_key() { local s="${1%.log}"; s="${s%-affected}"; s="${s%-*}"; printf '%s\n' "${s%-*}"; }
# log_in_flight NAME — true when that log is still being written: its owner pid (from the name) is
# alive AND the log has no verdict line yet. Liveness is checked FIRST: a dead owner has already run
# its EXIT trap (verdict written, or interrupted), so its log is finished either way; a live owner
# whose log already ends in a verdict is past finish_log and prunable too.
log_in_flight() {
  local s="${1%.log}" pid
  s="${s%-affected}"; pid="${s##*-}"
  case "$pid" in ''|*[!0-9]*) return 1 ;; esac
  kill -0 "$pid" 2>/dev/null || return 1
  case "$(awk 'NF { l = $0 } END { print l }' "$runs/$1" 2>/dev/null)" in
    "ci-local: PASS"*|"ci-local: FAIL"*|"$affected_marker") return 1 ;;
  esac
  return 0
}

# open_log — creates this run's log, prunes runs/ to at most $keep_runs logs in total, prints its
# path as the first output line, then routes stdout and stderr through one tee each: the terminal
# keeps its two streams and the log gets both. The tees ignore INT/TERM so a Ctrl-C cannot cut the
# transcript short; they end on EOF once finish_log restores the real descriptors.
# Prune rule: every in-flight log is kept (a live transcript is never cut, this run's own included);
# finished FULL-run logs fill the remaining room newest first, then finished --affected logs fill
# what is left, newest first; the rest go. A full-run log is what --last reads, so an --affected log
# never takes its place (S3 wave-1 review: 20 --affected runs used to push the only full log out and
# --last then reported `stale-key` for a tree that had passed). So the total is $keep_runs unless
# more than $keep_runs runs are live at once (then only the live logs remain). Each log is classified
# ONCE, before any rm: a log seen live may finish meanwhile (kept, harmless); a finished log never
# becomes live again.
open_log() {
  local sfx="" f line nlive=0 room
  [ "$affected" -eq 0 ] || sfx="-affected"
  mkdir -p "$runs"
  log="$runs/$key-$(date -u '+%Y%m%dT%H%M%SZ')-$$$sfx.log"
  printf 'ci-local: log %s\n' "$log" > "$log"
  # iq02 T04 3d: HEAD sha + branch, LOG FILE ONLY (stdout line 1 stays the log path) —
  # attributes a run on an uncommitted tree by HEAD, never by time window.
  printf 'ci-local: head %s %s\n' "$(git rev-parse HEAD 2>/dev/null || echo unknown)" \
    "$(git symbolic-ref --short -q HEAD 2>/dev/null || echo detached)" >> "$log"
  printf 'ci-local: log %s\n' "$log"
  : > "$tmpd/runs.lst"
  while IFS= read -r f; do
    if log_in_flight "$f"; then printf 'L %s\n' "$f"; nlive=$((nlive + 1))
    else case "$f" in *-affected.log) printf 'A %s\n' "$f" ;; *) printf 'F %s\n' "$f" ;; esac
    fi >> "$tmpd/runs.lst"
  done < <(runs_newest_first)
  room=$((keep_runs - nlive))
  # Two passes over the same newest-first list: full logs claim room first, --affected logs get the rest.
  while IFS= read -r line; do
    case "$line" in
      "F "*) if [ "$room" -gt 0 ]; then room=$((room - 1)); else rm -f "$runs/${line#F }"; fi ;;
    esac
  done < "$tmpd/runs.lst"
  while IFS= read -r line; do
    case "$line" in
      "A "*) if [ "$room" -gt 0 ]; then room=$((room - 1)); else rm -f "$runs/${line#A }"; fi ;;
    esac
  done < "$tmpd/runs.lst"
  mkfifo "$tmpd/out.fifo" "$tmpd/err.fifo"
  exec 3>&1 4>&2
  ( trap '' INT TERM; exec tee -a "$log" ) < "$tmpd/out.fifo" >&3 &
  tee_pids="$!"
  ( trap '' INT TERM; exec tee -a "$log" ) < "$tmpd/err.fifo" >&4 &
  tee_pids="$tee_pids $!"
  exec > "$tmpd/out.fifo" 2> "$tmpd/err.fifo"
  log_open=1
}

# content_key — writes the whole working tree (tracked + untracked, ignores honoured) into the
# throwaway index $tmpd/index and prints "<tree>-<origin/main sha>-<OS>". Seeding from the real
# index only reuses its stat cache (speed); the real index is never written.
content_key() {
  local real_idx
  real_idx="$(git rev-parse --git-path index)"
  rm -f "$tmpd/index"
  if [ -f "$real_idx" ]; then cp "$real_idx" "$tmpd/index"; fi
  GIT_INDEX_FILE="$tmpd/index" git add -A >/dev/null 2>&1 \
    || { echo "ci-local: could not snapshot the working tree into a temp index" >&2; return 1; }
  local tree base
  tree="$(GIT_INDEX_FILE="$tmpd/index" git write-tree)" || return 1
  base="$(git rev-parse -q --verify origin/main 2>/dev/null || echo no-origin-main)"
  printf '%s-%s-%s\n' "$tree" "$base" "$(uname -s)"
}

# --- leak gate (see LEAK GATE in the header) ----------------------------------------------------------
# Every helper the gate itself runs closes fd 9 (`9<&-`), so it never holds the marker file. A snapshot
# runs in the background and is awaited, so its pid is known ($leak_ps_pid) and excluded.
leak_id=""; leak_form=""; leak_env=0; leak_have_lsof=0; leak_k=0; leak_status=""; leak_ps_pid=""; leak_lsn_cut=0
# leak_ps FORM OUT — one snapshot (pid, uid, lstart, command + environment) in FORM (bsd | procps) to
# OUT, with the lstart TZ/locale pinned so two snapshots compare; returns ps's exit code.
leak_ps() {
  local rc=0
  if [ "$1" = bsd ]; then
    env TZ=UTC0 LC_ALL=C ps -axE -ww -o pid=,uid=,lstart=,command= > "$2" 2>/dev/null 9<&- &
  else
    env TZ=UTC0 LC_ALL=C ps axeww -o pid=,uid=,lstart=,command= > "$2" 2>/dev/null 9<&- &
  fi
  leak_ps_pid=$!
  wait "$leak_ps_pid" || rc=$?
  return "$rc"
}
# leak_records FILE — one line per process: an environment value holding a newline continues on
# the next output line, so a line that does not start "<pid> <uid> <lstart>" is joined to the one
# before it.
leak_records() {
  awk '/^ *[0-9]+ +[0-9]+ +[A-Z][a-z][a-z] +[A-Z][a-z][a-z] +[0-9]+ +[0-9][0-9]:[0-9][0-9]:[0-9][0-9] +[0-9][0-9][0-9][0-9]/ {
         if (r != "") print r; r = $0; next }
       { if (r != "") r = r " " $0 }
       END { if (r != "") print r }' "$1"
}
# leak_marked FILE PID — true when PID's record in FILE carries this run's marker variable.
leak_marked() {
  leak_records "$1" | awk -v p="$2" -v m=" LOOMWRIGHT_CI_LOCAL_RUN=$leak_id " \
    '$1 == p && index($0 " ", m) { f = 1 } END { exit !f }'
}
# leak_lsof_run OUT ARGS... — one lsof call into OUT, bounded the way finish_log bounds its tee drain:
# a kill -0 poll of CI_LOCAL_LSOF_BOUND s, then kill -KILL (a stale network mount can block lsof
# indefinitely, and macOS has no `timeout`). It runs with the run-marker variable removed and fd 9
# closed, so an lsof that outlives even the KILL (uninterruptible sleep) is never counted as a
# survivor; such a one is not waited for. Returns 1 when the call was cut off (OUT is then empty).
leak_lsof_run() {
  local out="$1" p i=0; shift
  env -u LOOMWRIGHT_CI_LOCAL_RUN "$leak_lsof" "$@" > "$out" 2>/dev/null 9<&- &
  p=$!
  while kill -0 "$p" 2>/dev/null && [ "$i" -lt $((leak_lsof_bound * 10)) ]; do sleep 0.1; i=$((i + 1)); done
  if kill -0 "$p" 2>/dev/null; then
    kill -KILL "$p" 2>/dev/null || true
    i=0
    while kill -0 "$p" 2>/dev/null && [ "$i" -lt 10 ]; do sleep 0.1; i=$((i + 1)); done
    kill -0 "$p" 2>/dev/null || wait "$p" 2>/dev/null || true
    : > "$out"
    return 1
  fi
  wait "$p" 2>/dev/null || true   # lsof exits 1 when nothing matches
  return 0
}
# leak_listeners OUT — the sorted pids holding a listening TCP socket. A cut-off read sets leak_lsn_cut.
leak_listeners() {
  leak_lsof_run "$1.raw" -nP -iTCP -sTCP:LISTEN -Fp || leak_lsn_cut=1
  sed -n 's/^p//p' "$1.raw" | env LC_ALL=C sort -u > "$1"
}

# leak_gate_start — exports the run id, opens the marker fd, probes the snapshot form and takes the
# before-snapshot. Returns 1 when no form of `ps` produced a snapshot (the caller fails closed).
leak_gate_start() {
  local f ok=""
  leak_id="$(basename "$tmpd")-$$"
  export LOOMWRIGHT_CI_LOCAL_RUN="$leak_id"
  : > "$tmpd/leak.fd"
  exec 9< "$tmpd/leak.fd"
  if command -v "$leak_lsof" >/dev/null 2>&1; then leak_have_lsof=1; leak_listeners "$tmpd/leak.lsn.before"; fi
  # The probe: the snapshot's own `ps` inherited the marker, so a form that shows the environment
  # shows it on that ps's own line. A form that ran but shows no environment is kept as the fallback.
  for f in bsd procps; do
    if leak_ps "$f" "$tmpd/leak.before.$f"; then
      [ -n "$ok" ] || ok="$f"
      if leak_marked "$tmpd/leak.before.$f" "$leak_ps_pid"; then leak_form="$f"; leak_env=1; break; fi
    fi
  done
  [ -n "$ok" ] || return 1
  [ -n "$leak_form" ] || leak_form="$ok"
  echo "ci-local: leak gate — armed (run $leak_id; environment marker $([ "$leak_env" -eq 1 ] && echo visible || echo unverifiable); inherited-fd marker $([ "$leak_have_lsof" -eq 1 ] && echo on || echo 'off (lsof absent)'))"
  return 0
}

# leak_gate_end — the after-snapshot, the settle poll, the survivor / listener lines. Sets leak_k (the
# survivor count) and leak_status (clean | survivors | unverifiable | snapfail). Prints only; the
# caller turns the result into a verdict.
leak_gate_end() {
  local before="$tmpd/leak.before.$leak_form" after="$tmpd/leak.after" cand="$tmpd/leak.cand" \
        surv="$tmpd/leak.surv" tab pid lst cmd polls alive csv line
  tab="$(printf '\t')"
  leak_k=0; leak_status=clean
  : > "$surv"
  if [ "$leak_have_lsof" -eq 1 ]; then leak_listeners "$tmpd/leak.lsn.after"; fi
  if ! leak_ps "$leak_form" "$after"; then
    leak_status=snapfail
    echo "ci-local: leak gate — the ps snapshot after the suite failed"
    return 0
  fi
  if [ "$leak_env" -eq 0 ] && [ "$leak_have_lsof" -eq 0 ]; then
    leak_status=unverifiable
    echo "ci-local: leak gate — unverifiable (ps cannot show the environment)"
    echo "ci-local: leak gate — listeners unchecked (lsof absent)"
    return 0
  fi
  [ "$leak_env" -eq 1 ] || echo "ci-local: leak gate — environment unverifiable (ps cannot show the environment); attributing by the inherited fd marker only"
  : > "$tmpd/leak.fdholders"
  if [ "$leak_have_lsof" -eq 1 ] && ! leak_lsof_run "$tmpd/leak.fdholders" -nP -t -- "$tmpd/leak.fd"; then
    echo "ci-local: leak gate — inherited-fd marker unchecked (lsof timed out after ${leak_lsof_bound}s)"
  fi
  leak_records "$before" > "$before.rec"
  # Candidates: new (pid + lstart not in the before-snapshot), mine, not this gate's own ps, and
  # carrying the marker (variable in the environment, or the marker file on an inherited fd).
  leak_records "$after" | awk -v me="$(id -u)" -v self="$leak_ps_pid" -v m=" LOOMWRIGHT_CI_LOCAL_RUN=$leak_id " \
      -v FD="$tmpd/leak.fdholders" -v BF="$before.rec" '
    BEGIN {
      while ((getline l < FD) > 0) fd[l + 0] = 1
      while ((getline l < BF) > 0) { split(l, a, " "); seen[a[1] " " a[3] " " a[4] " " a[5] " " a[6] " " a[7]] = 1 }
    }
    $2 != me || $1 == self { next }
    ($1 " " $3 " " $4 " " $5 " " $6 " " $7) in seen { next }
    index($0 " ", m) || (($1 + 0) in fd) { print $1 "\t" $3 " " $4 " " $5 " " $6 " " $7 }' > "$cand"
  # Settle: a condition poll, bounded by CI_LOCAL_LEAK_SETTLE, that ends once no candidate is alive.
  polls=0
  while [ -s "$cand" ]; do
    alive=0
    while IFS="$tab" read -r pid lst; do
      if kill -0 "$pid" 2>/dev/null; then alive=$((alive + 1)); fi
    done < "$cand"
    if [ "$alive" -eq 0 ] || [ "$polls" -ge $((leak_settle * 5)) ]; then break; fi
    sleep 0.2
    polls=$((polls + 1))
  done
  # Survivors: candidates still alive whose lstart still matches (a recycled pid is not one). The
  # command shown comes from a plain `ps` of those pids only (no environment in it).
  csv=""
  while IFS="$tab" read -r pid lst; do
    if kill -0 "$pid" 2>/dev/null; then csv="$csv${csv:+,}$pid"; fi
  done < "$cand"
  if [ -n "$csv" ]; then
    { env TZ=UTC0 LC_ALL=C ps -ww -o pid=,lstart=,command= -p "$csv" 2>/dev/null 9<&- || true; } > "$tmpd/leak.final"
    while IFS="$tab" read -r pid lst; do
      kill -0 "$pid" 2>/dev/null || continue
      line="$(awk -v p="$pid" -v l="$lst" '$1 == p {
          if ($2 " " $3 " " $4 " " $5 " " $6 != l) { print "recycled"; exit }
          $1 = $2 = $3 = $4 = $5 = $6 = ""; sub(/^ +/, ""); print "same " $0; exit }' "$tmpd/leak.final")"
      case "$line" in
        recycled) continue ;;
        "same "*) cmd="${line#same }" ;;
        *) cmd="(command unavailable)" ;;
      esac
      leak_k=$((leak_k + 1))
      printf '%s\n' "$pid" >> "$surv"
      echo "ci-local: leak gate — survivor pid=$pid $cmd"
    done < "$cand"
  fi
  if [ "$leak_k" -gt 0 ]; then leak_status=survivors
  else echo "ci-local: leak gate — clean (0 new processes survived)"; fi
  if [ "$leak_have_lsof" -eq 1 ] && [ "$leak_lsn_cut" -eq 1 ]; then
    echo "ci-local: leak gate — listeners unchecked (lsof timed out after ${leak_lsof_bound}s)"
  elif [ "$leak_have_lsof" -eq 1 ]; then
    env LC_ALL=C comm -13 "$tmpd/leak.lsn.before" "$tmpd/leak.lsn.after" | while IFS= read -r pid; do
      grep -qx "$pid" "$surv" && continue
      kill -0 "$pid" 2>/dev/null || continue
      echo "ci-local: leak gate — note: new listener pid=$pid not attributable to this run (not failed)"
    done
  else
    echo "ci-local: leak gate — listeners unchecked (lsof absent)"
  fi
  return 0
}

if [ "$last" -eq 1 ]; then
  # --last writes nothing outside $tmpd: the blobs/trees hashing the key creates go to a temp object
  # dir (the repo's own objects stay readable through the alternates). Same key either way.
  objs="$(cd "$(git rev-parse --git-path objects)" && pwd)"
  mkdir -p "$tmpd/objects"
  export GIT_OBJECT_DIRECTORY="$tmpd/objects" GIT_ALTERNATE_OBJECT_DIRECTORIES="$objs"
fi

key="$(content_key)"
stamp="$state/pass/$key"

# --- --last: the newest saved FULL-run log for this key, its verdict read from the log itself -------
if [ "$last" -eq 1 ]; then
  sel=""; newest=""
  while IFS= read -r f; do
    case "$f" in *-affected.log) continue ;; esac
    [ -n "$newest" ] || newest="$f"
    if [ "$(log_key "$f")" = "$key" ]; then sel="$f"; break; fi
  done < <(runs_newest_first)
  if [ -z "$newest" ]; then echo "ci-local --last: no saved full-run log in $runs"; exit 1; fi
  if [ -z "$sel" ]; then
    cat "$runs/$newest"
    echo "ci-local --last: stale-key (log key $(log_key "$newest"), current key $key) $runs/$newest"
    exit 1
  fi
  # --wait: block on the run's OWN pid via log_in_flight (never on a process name — see --wait in
  # the header), bounded so one call fits inside a single agent tool call.
  if [ "$wait" -eq 1 ] && log_in_flight "$sel"; then
    echo "ci-local --wait: waiting (at most ${wait_max}s) for the run writing $runs/$sel"
    wait_from=$SECONDS
    while log_in_flight "$sel"; do
      if [ $((SECONDS - wait_from)) -ge "$wait_max" ]; then
        echo "ci-local --wait: STILL-RUNNING after ${wait_max}s — call --wait again $runs/$sel"
        exit 3
      fi
      sleep "$wait_poll"
    done
  fi
  [ -f "$runs/$sel" ] || { echo "ci-local --last: $runs/$sel was removed before it could be read"; exit 1; }
  cat "$runs/$sel"
  vline="$(awk 'NF { l = $0 } END { print l }' "$runs/$sel")"
  # The tree-moved verdict starts with "ci-local: PASS" too, but that run refused to vouch for its
  # tree (nothing cached) — match it BEFORE the generic PASS so --last never reports it as PASS.
  case "$vline" in
    "ci-local: PASS"*"result NOT cached"*)
       echo "ci-local --last: UNVERIFIED (tree changed during the run — result not cached) $runs/$sel"; exit 1 ;;
    "ci-local: PASS"*) echo "ci-local --last: PASS $runs/$sel"; exit 0 ;;
    "ci-local: FAIL"*) echo "ci-local --last: FAIL $runs/$sel"; exit 1 ;;
    *) echo "ci-local --last: (no verdict line: the run was interrupted, or is still running in another checkout)"
       echo "ci-local --last: INCOMPLETE $runs/$sel"; exit 1 ;;
  esac
fi

# --- plan: ci.yml gates (as wrappers, so arguments survive the runner's `bash "$t"`), root tests
# ci.yml does not already name, then the loomwright suite (the same two globs run-self-tests.sh
# uses with no arguments — test-ci-local.sh pins that they match). A `bash loomwright/scripts/<x>.sh
# --check` line is a gate too (the capability-contract staleness check); other `bash loomwright/…`
# lines in ci.yml (the suite runner, the fitness report) are not, which is why
# only the `--check` form is matched. --------------------------------------------------------------
gates=()
while IFS= read -r g; do gates+=("$g"); done < <(
  grep -oE 'bash (scripts/[A-Za-z0-9_.-]+\.sh( --self-test)?|loomwright/scripts/[A-Za-z0-9_.-]+\.sh --check)' .github/workflows/ci.yml \
    | sed 's/^bash //' | awk '!seen[$0]++')
if [ "${#gates[@]}" -eq 0 ]; then
  echo "ci-local: found no \`bash scripts/<gate>.sh\` lines in .github/workflows/ci.yml — refusing to report green on zero gates" >&2
  exit 1
fi

# plan_src / plan_label run parallel to plan: the script each entry runs, and its --list line —
# --affected selects from this one plan, so it can never schedule a file the full run would not.
mkdir -p "$tmpd/gates"
plan=(); plan_src=(); plan_label=(); listed=" "; n=0
for g in "${gates[@]}"; do
  script="${g%% *}"
  [ -f "$script" ] || { echo "ci-local: ci.yml runs $script but it does not exist" >&2; exit 1; }
  listed="$listed$script "
  n=$((n + 1))
  name="$(basename "$script" .sh)"; case "$g" in *--self-test) name="$name--self-test" ;; esac
  w="$tmpd/gates/$(printf '%02d' "$n")-$name.sh"
  {
    printf 'cd %q || exit 1\n' "$repo"
    if [ "$(basename "$script")" = "check-vendor-coupling.sh" ]; then
      # see UNTRACKED FILES in the header
      printf 'GIT_INDEX_FILE=%q exec bash %s\n' "$tmpd/index" "$g"
    else
      printf 'exec bash %s\n' "$g"
    fi
  } > "$w"
  plan+=("$w"); plan_src+=("$script"); plan_label+=("gate: $g")
done
for t in scripts/test-*.sh; do
  case "$listed" in *" $t "*) ;; *) plan+=("$t"); plan_src+=("$t"); plan_label+=("test: $t") ;; esac
done
suite=(loomwright/scripts/test-*.sh loomwright/scripts/adapters/*/test-*.sh)
if [ "${#suite[@]}" -eq 0 ]; then
  echo "ci-local: the loomwright self-test globs matched nothing — refusing to report green" >&2
  exit 1
fi
for t in "${suite[@]}"; do plan+=("$t"); plan_src+=("$t"); plan_label+=("test: $t"); done

# --- early set (see EARLY PHASE in the header): plan_phase runs parallel to plan. A gate whose script
# is not a test-*.sh is early by shape; any test-*.sh entry (a test-* gate included) is early only when
# run-self-tests.sh --select-marked finds its `# run-self-tests: early` line. A test marked both early
# and serial makes the runner exit 1 (named) — fail closed, never guess a phase. ----------------------
cand=(); i=0
while [ "$i" -lt "${#plan[@]}" ]; do
  case "$(basename "${plan_src[$i]}")" in test-*.sh) cand+=("${plan_src[$i]}") ;; esac
  i=$((i + 1))
done
if ! bash "$runner" --select-marked early ${cand[@]+"${cand[@]}"} > "$tmpd/early.lst"; then
  echo "ci-local: $runner --select-marked early failed (see above) — refusing to guess the early set" >&2
  exit 1
fi
marked=" "
while IFS= read -r t; do marked="$marked$t "; done < "$tmpd/early.lst"
plan_phase=(); i=0
while [ "$i" -lt "${#plan[@]}" ]; do
  s="${plan_src[$i]}"
  case "$(basename "$s")" in
    test-*.sh) case "$marked" in *" $s "*) plan_phase+=(early) ;; *) plan_phase+=(pool) ;; esac ;;
    *) plan_phase+=(early) ;;
  esac
  i=$((i + 1))
done

# --- --affected: changed files ⇒ mapped suites; the plan entries kept are the early set + the
# mapped suites, in full-plan order (see --affected in the header). ---------------------------
if [ "$affected" -eq 1 ]; then
  if ! git rev-parse -q --verify origin/main >/dev/null 2>&1; then
    base="HEAD"; base_desc="HEAD (origin/main is absent)"
  elif base="$(git merge-base origin/main HEAD 2>/dev/null)"; then
    base_desc="the merge-base with origin/main ($(git rev-parse --short "$base"))"
  else
    base="HEAD"; base_desc="HEAD (origin/main shares no merge-base with HEAD)"
  fi
  changed=()
  [ "$early" -eq 1 ] || while IFS= read -r f; do if [ -n "$f" ]; then changed+=("$f"); fi; done < <(
    { git diff --name-only --no-renames "$base" --; git ls-files -o --exclude-standard; } | env LC_ALL=C sort -u)
  mapped=" "; map_lines=(); uncovered=()
  for f in ${changed[@]+"${changed[@]}"}; do
    d="${f%/*}"; [ "$d" != "$f" ] || d="."
    b="${f##*/}"; t=""
    case "$b" in
      test-*.sh)
        case "$d" in
          scripts|loomwright/scripts) t="$f" ;;
          loomwright/scripts/adapters/*) if [ "${d%/*}" = loomwright/scripts/adapters ]; then t="$f"; fi ;;
        esac ;;
      *.sh)
        case "$d" in
          scripts|loomwright/scripts) t="$d/test-$b" ;;
          scripts/test-*.d|loomwright/scripts/test-*.d) t="${d%.d}.sh" ;;
        esac ;;
    esac
    if [ -n "$t" ] && [ -f "$t" ]; then
      # A parted suite's other pool entries (loomwright/scripts/part-groups-lib.sh): test-<x>.sh runs only
      # group 1, so the test-<x>.<g>.sh siblings come with it, or most of the suite would be skipped.
      case "$t" in */test-*.[0-9]*.sh) ts="$t" ;; *) ts="$t $(printf '%s ' "${t%.sh}".[0-9]*.sh)" ;; esac
      for t in $ts; do mapped="$mapped$t "; map_lines+=("  $f ⇒ $t"); done
    else
      uncovered+=("$f")
    fi
  done
  aplan=(); alabel=(); aearly=(); n_early=0; n_mapped=0; i=0
  while [ "$i" -lt "${#plan[@]}" ]; do
    s="${plan_src[$i]}"
    if [ "${plan_phase[$i]}" = early ]; then
      aplan+=("${plan[$i]}"); alabel+=("${plan_label[$i]}"); aearly+=("${plan_label[$i]#*: }"); n_early=$((n_early + 1))
    else
      case "$mapped" in *" $s "*) aplan+=("${plan[$i]}"); alabel+=("${plan_label[$i]}"); n_mapped=$((n_mapped + 1)) ;; esac
    fi
    i=$((i + 1))
  done
  affected_report() {
    local l
    if [ "${#changed[@]}" -eq 0 ]; then
      if [ "$early" -eq 1 ]; then echo "ci-local --early: the early set only (no changed-file map)"
      else echo "ci-local --affected: the changed set is empty (against $base_desc) — the early set only"; fi
    else
      echo "ci-local --affected: ${#changed[@]} changed file(s) against $base_desc"
      for l in ${map_lines[@]+"${map_lines[@]}"}; do echo "$l"; done
    fi
    if [ "${#uncovered[@]}" -gt 0 ]; then
      echo "not covered by --affected:"
      for l in "${uncovered[@]}"; do echo "  $l"; done
    fi
  }
fi

if [ "$list" -eq 1 ]; then
  if [ "$affected" -eq 1 ]; then
    affected_report
    for l in ${alabel[@]+"${alabel[@]}"}; do echo "$l"; done
    for l in ${aearly[@]+"${aearly[@]}"}; do echo "early: $l"; done
    exit 0
  fi
  echo "key: $key"
  [ -f "$stamp" ] && echo "cache: PASS stamped $(cat "$stamp")" || echo "cache: miss"
  for g in "${gates[@]}"; do echo "gate: $g"; done
  for p in "${plan[@]}"; do case "$p" in "$tmpd"/*) ;; *) echo "test: $p" ;; esac; done
  # The early set (gate arguments kept, no temp wrapper paths): the phase each entry runs in.
  i=0; n_e=0
  while [ "$i" -lt "${#plan[@]}" ]; do
    if [ "${plan_phase[$i]}" = early ]; then echo "early: ${plan_label[$i]#*: }"; n_e=$((n_e + 1)); fi
    i=$((i + 1))
  done
  echo "phases: $n_e early, $(( ${#plan[@]} - n_e )) in the pool"
  exit 0
fi

cached_exit() {
  if [ -n "$log" ]; then
    # Logged (a waiter's post-slot re-check): the verdict must be the log's last content line.
    echo "ci-local: key $key  (use --force to re-run anyway)"
    verdict="ci-local: PASS (cached) — this exact tree already passed every gate at $(cat "$stamp")"; verdict_fd=1
  else
    echo "ci-local: PASS (cached) — this exact tree already passed every gate at $(cat "$stamp")"
    echo "ci-local: key $key  (use --force to re-run anyway)"
  fi
  exit 0
}
# --affected never consults the cache: it neither vouches for a tree nor is excused by a stamp.
if [ "$affected" -eq 0 ] && [ "$force" -eq 0 ] && [ -f "$stamp" ]; then cached_exit; fi

# From here on the pool will (try to) run: keep the transcript. Opened before the slot acquire, so a
# run interrupted while queued still names its log.
open_log
if [ "$affected" -eq 1 ]; then
  affected_report
  if [ "${#aplan[@]}" -eq 0 ]; then
    verdict="ci-local $amode: FAIL — the early set and the mapped set are both empty; refusing to report green on an empty plan"
    verdict_fd=2
    exit 1
  fi
fi

# --- shared CI slot (the helper prints progress on stderr, only `slot=<k> jobs=<j>` on stdout) -------
# have_lock is set BEFORE acquiring: a run interrupted mid-wait still has its queued ticket released.
# The acquire runs in the background and is awaited with the `wait` builtin, never inside `$(...)`:
# bash defers a trapped INT/TERM until a foreground child exits, so a `$(...)` acquire would ignore
# them for up to CI_LOCAL_LOCK_WAIT seconds, while `wait` returns at once and lets the trap run.
have_lock=1
bash "$slot_helper" acquire ci-local --pid "$$" --wait "$lock_wait" > "$tmpd/slot" &
acq_pid=$!
acq_rc=0
wait "$acq_pid" || acq_rc=$?
acq_pid=""
if [ "$acq_rc" -ne 0 ]; then
  echo "ci-local: no CI slot after ${lock_wait}s — giving up (FAIL). Holders: bash $slot_helper status" >&2
  exit 1
fi
got="$(cat "$tmpd/slot")"
slot="${got#slot=}"; slot="${slot%% *}"; slot_jobs="${got##*jobs=}"
case "$slot_jobs" in ''|*[!0-9]*) echo "ci-local: unexpected answer from $slot_helper: '$got'" >&2; exit 1 ;; esac
if [ -n "${SELF_TEST_JOBS:-}" ]; then
  echo "ci-local: CI slot $slot (SELF_TEST_JOBS=$SELF_TEST_JOBS set by the caller; slot share would be $slot_jobs)"
else
  export SELF_TEST_JOBS="$slot_jobs"
  echo "ci-local: CI slot $slot, $slot_jobs jobs"
fi

# --- --affected run: never reads, writes or removes a pass stamp --------------------------------------
if [ "$affected" -eq 1 ]; then
  echo "ci-local $amode: $n_early early-set entries + $n_mapped mapped suites, one pool (key ${key%%-*})"
  start=$(date +%s)
  if ! leak_gate_start; then
    verdict="ci-local $amode: FAIL after 0s — leak gate: ps snapshot failed"; verdict_fd=2
    exit 1
  fi
  rc=0
  bash "$runner" "${aplan[@]}" 3>&- 4>&- || rc=$?
  leak_gate_end
  wall=$(( $(date +%s) - start ))
  echo
  if [ "$rc" -ne 0 ]; then
    verdict="ci-local $amode: FAIL after ${wall}s — see the FAIL banners above"; verdict_fd=2
    exit 1
  fi
  if [ "$leak_status" = snapfail ]; then
    verdict="ci-local $amode: FAIL after ${wall}s — leak gate: ps snapshot failed"; verdict_fd=2
    exit 1
  fi
  if [ "$leak_k" -gt 0 ]; then
    verdict="ci-local $amode: FAIL after ${wall}s — leak gate: ${leak_k} process(es) survived the suite"; verdict_fd=2
    exit 1
  fi
  verdict="ci-local $amode: PASS after ${wall}s — ${#aplan[@]} of the full run's ${#plan[@]} entries"; verdict_fd=1
  exit 0
fi

# The holder we waited on may have just verified this same tree.
if [ "$force" -eq 0 ] && [ -f "$stamp" ]; then cached_exit; fi

# --- run: the early phase, then the pool (see EARLY PHASE in the header) ----------------------------
eplan=(); pplan=(); i=0
while [ "$i" -lt "${#plan[@]}" ]; do
  if [ "${plan_phase[$i]}" = early ]; then eplan+=("${plan[$i]}"); else pplan+=("${plan[$i]}"); fi
  i=$((i + 1))
done
echo "ci-local: ${#gates[@]} ci.yml gates + $(( ${#plan[@]} - ${#gates[@]} )) self-tests: ${#eplan[@]} early, then ${#pplan[@]} in one pool (key ${key%%-*})"
start=$(date +%s)
# The leak gate is armed before the early phase (see LEAK GATE in the header); no snapshot ⇒ fail closed.
if ! leak_gate_start; then
  rm -f "$stamp"
  verdict="ci-local: FAIL after 0s — leak gate: ps snapshot failed (nothing cached)"; verdict_fd=2
  exit 1
fi
# A runner called with NO arguments runs its whole default suite — so an empty phase is skipped, never
# passed to it.
if [ "${#eplan[@]}" -gt 0 ]; then
  echo "ci-local: early phase — ${#eplan[@]} entries; the pool starts only if every one passes"
  erc=0
  bash "$runner" "${eplan[@]}" 3>&- 4>&- || erc=$?
  if [ "$erc" -ne 0 ]; then
    leak_gate_end   # report-only here: the early-red verdict below stands
    wall=$(( $(date +%s) - start ))
    echo
    # Same rule as a pool failure: the cache never keeps vouching for a tree that just failed.
    rm -f "$stamp"
    verdict="ci-local: FAIL after ${wall}s — early gates failed; pool skipped (nothing cached)"; verdict_fd=2
    exit 1   # early-red exit
  fi
  echo
  echo "ci-local: early phase green after $(( $(date +%s) - start ))s — starting the pool"
fi
rc=0
if [ "${#pplan[@]}" -gt 0 ]; then bash "$runner" "${pplan[@]}" 3>&- 4>&- || rc=$?; fi
# Leak-gate lines print here, BEFORE any verdict, so a finished log still ends with its verdict line.
leak_gate_end
wall=$(( $(date +%s) - start ))

echo
echo "ci-local: not run locally — ci.yml's sdk-spike step (npm build + node suites); CI still runs it."
if [ "$rc" -ne 0 ]; then
  # A tree that just failed must not keep an older PASS stamp (e.g. a --force re-run exposing a
  # flaky or environment-dependent gate): the cache only ever vouches for the latest verdict.
  rm -f "$stamp"
  verdict="ci-local: FAIL after ${wall}s — see the FAIL banners above (nothing cached)"; verdict_fd=2
  exit 1
fi
if [ "$leak_status" = snapfail ]; then
  rm -f "$stamp"
  verdict="ci-local: FAIL after ${wall}s — leak gate: ps snapshot failed (nothing cached)"; verdict_fd=2
  exit 1
fi
if [ "$leak_k" -gt 0 ]; then
  rm -f "$stamp"
  verdict="ci-local: FAIL after ${wall}s — leak gate: ${leak_k} process(es) survived the suite (nothing cached)"; verdict_fd=2
  exit 1
fi
after="$(content_key)"
if [ "$after" != "$key" ]; then
  verdict="ci-local: PASS after ${wall}s, but the working tree changed during the run — result NOT cached; re-run before pushing"
  verdict_fd=1
  exit 0
fi
date '+%Y-%m-%dT%H:%M:%S%z' > "$stamp"
verdict="ci-local: PASS after ${wall}s — stamped; re-running on this exact tree is instant"; verdict_fd=1
exit 0
