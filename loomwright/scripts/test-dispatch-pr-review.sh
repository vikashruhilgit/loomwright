#!/usr/bin/env bash
# test-dispatch-pr-review.sh — self-tests for the post-/supervisor auto-review
# dispatcher (review-heal). Runs in an isolated temp dir (never touches the real
# .supervisor/). Exit 0 = all pass, 1 = any failure. Mirrors test-twin-graph.sh
# convention. UNCOUNTED by the doc-currency gate (test-*.sh).
#
# The dispatcher's ALWAYS-exit-0 invariant means every case below also asserts
# rc == 0; the behavioral assertion is the gating SIDE EFFECT (did/didn't write a
# marker, did/didn't emit DRY_RUN_DISPATCH). The real `claude` process is NEVER
# launched: LOOMWRIGHT_REVIEW_DISPATCH_DRY_RUN=1 short-circuits the launch
# path while still exercising all the gating + marker logic.
#
# Covers:
#   1. ENABLED-by-default dispatch (no config, no flag) -> marker + DRY_RUN, exit 0
#      (AC7 — the review drain now dispatches by default after PR creation).
#   2. missing-config dispatch (no config file at all) -> still dispatches (default ON).
#   3. config auto_review:true -> dispatch (DRY_RUN line emitted, marker written).
#   4. --auto-review flag -> dispatch even without config.
#   5. marker-prevents-re-dispatch: 2nd call on same PR -> no new dispatch.
#   6. --no-auto-review suppression wins even with config auto_review:true -> no dispatch.
#   6b. config auto_review:false suppresses the default-ON dispatch -> no dispatch.
#   7. --auto-review + --no-auto-review -> suppression wins (no dispatch).
#   8. missing PR url -> graceful no-op, exit 0.
#   9. launch-form contract: emitted command is headless `nohup claude -p --agent <runner> <url>`
#      (regression guard — `claude --agent <runner> "<prompt>"` WITHOUT -p starts an
#      interactive session that hangs when detached; --agent does NOT imply headless).
#   9b. the runner loads the copy the allowlist admits: `--plugin-dir` is the folder above the
#      dispatcher's scripts/ and every `Bash(bash <dir>/...)` rule sits under it (29 checks the real args).
#  10. until-mergeable signal present BY DEFAULT (AC7): LOOMWRIGHT_UNTIL_MERGEABLE=1
#      is exported into the dispatched invocation by default.
#  11. --no-until-mergeable opt-out: the signal env var is NOT set (plain diff-only run).
#  11b. config auto_until_mergeable:false opt-out: the signal env var is NOT set.
#  12. optional tuning forwarded only when set: --check-wait-timeout / --review-check-pattern
#      thread LOOMWRIGHT_CHECK_WAIT_TIMEOUT / LOOMWRIGHT_REVIEW_CHECK_PATTERN.
#  13. real-launch RUN_LOG header: a stubbed-claude (non-dry-run) launch writes a
#      synchronous, non-empty, self-documenting header (DISPATCHED + url + until_mergeable)
#      BEFORE detaching — so an in-flight drain no longer looks like a 0-byte no-op.
#  --- Isolated-worktree dispatch lifecycle (G1 lifecycle units / G2 real launch /
#      G3 failure-injection matrix) — these run against a REAL git-repo fixture with
#      stubbed gh+claude on PATH (fresh_git_repo / run_real), NEVER a real claude: ---
#  14. G2 real launch: sibling worktree REMOVED by trap, marker EXISTS, lock GONE,
#      RUN_LOG header present, inline repo CLEAN, claude ran INSIDE the worktree,
#      and the worktree was LINKED (`run-root.sh mark`) to the dispatching checkout's
#      run root before the launch. 14b: a missing run-root.sh / a refused mark is one
#      named stderr line and the dispatch still proceeds (fail-safe).
#  15. G1/AC2 same-branch detached-HEAD: worktree created at head SHA even when the
#      repo is parked ON the head branch (no 'branch already checked out').
#  16. G3 a head SHA absent locally (bad head SHA) => skipped at step ③b before `git worktree add`: exit 0,
#      NO marker, lock released, no launch.
#  17. G3 missing claude => exit 0, NO marker, NO lock (binary check precedes both).
#  18. G3 existing marker => exit 0, no lock, no worktree, no gh, no second launch.
#  19. G3 `gh pr view` failure => exit 0, NO marker, lock released.
#  20. G3/AC2a fork PR => fork-status queried + threaded, still dispatches, exit 0.
#  21. G1 lock lost to a LIVE concurrent dispatch (fresh lock, live pid) => no relaunch.
#  22. G1 NON-reclaim: dead pid but within-TTL fresh lock => lock kept, no relaunch.
#  23. G1 stale-lock RECLAIM: pid-dead + no-marker + past-TTL => proceeds, marker written.
#  24. G1 marker wins over a stale lock: marker present => short-circuit before lock.
#  25. G1/G2 READ-ONLY toward the inline checkout: working tree+index+HEAD unchanged.
#  36. regime probe: defaultMode 'acceptEdits' also classifies as permissive
#      (PR #248 review finding #1 — acceptEdits auto-approves file edits without
#      prompting and was missing from the permissive case, a fail-open gap).
#  45. (af/39e) process registry: a real launch registers ONE wrapper `drain` entry for
#      the detached wrapper's own pid (repo, runner session id, stop hint, default cap);
#      an unwritable registry still launches with exit/stdout unchanged; a mutant with
#      the launcher's one registration line deleted registers no drain entry at all. The suite exports
#      its own LOOMWRIGHT_PROC_REGISTRY_DIR, so a standalone run never touches the real home.
#  46. (af/39e review) `proc-registry.sh reap --apply` of an overdue drain entry: the
#      wrapper passes the TERM on to its background runner and tears down only after
#      it exits (the stub sees its worktree + lock still present at exit; .died then
#      recorded, entries removed); a mutant without the wrapper's TERM pass-on tears
#      down under the live runner.
#      46b (review 3): a salvage slower than the short grace is waited out (the wrapper
#      entry's WRAPPER grace): lock released, .died recorded; a proc-registry.sh without
#      that GRACE row KILLs the wrapper mid-teardown.
#  47. (af/39e review 2) the wrapper registers its runner session as a SECOND drain
#      entry (pid = the runner, owner_pid = the wrapper, hashed after the exec: running);
#      a mutant with the launcher's one registration line deleted registers no session entry.
#  48. (af/39e review 2) a TERM that lands before the runner starts (during the wrapper's
#      own registration): the runner never runs, the exit is 143, teardown completes and
#      .died records it; a mutant without the pre-launch `_term` check starts the runner.
#  51. (usage budget A5) spawn markers: the real runner's env carries LOOMWRIGHT_UNATTENDED
#      with the kind worker (an inherited kind never wins) and the dispatching session's
#      LOOMWRIGHT_RUN_ID by inheritance; from a clean (env -i) dispatching env the run id
#      stays unset (never invented); mutation controls: `env -i` on the runner spawn drops
#      the inherited run id, a flipped kind word reaches the runner.
#  52. (usage budget B) step ①b against a stub budget command: fits ⇒ one `fit --estimate auto --kind drain-round
#      --size M` and the dispatch as before; does-not-fit ⇒ no dispatch, nothing under .supervisor/review-dispatch/
#      (Supervisor's awk finds no match), the .supervisor/review-dispatch-deferred/<pr_hash> file and a
#      REVIEW_HEAL_RESULT budget_deferred, and a later dispatch is not blocked; LOOMWRIGHT_RUN_ID, no budget
#      source or the kill switch ⇒ no fit, no gh pr view; unknown ⇒ the fail-open line and the dispatch. Mutation
#      controls (a copy beside a deferring stub automate-budget.sh): the deferral directory flipped, the early
#      exit deleted, the LOOMWRIGHT_RUN_ID guard deleted. Every other section runs with the kill switch on.
#  53. step ②c: a real launch from a dispatcher copy whose parent has no loomwright manifest (none, or
#      another plugin's) refuses PLUGIN_ROOT_UNRESOLVED with no marker, lock, worktree or claude run;
#      control: a loomwright manifest launches with `--plugin-dir <that root>`.
#  54. step ⑤b, test_guard_unarmed: the PR head tracks a FILE named `.supervisor`, so the real guard-arm.sh
#      cannot create the sibling's guard dir and the pre-arm fails. The detached drain is always unattended:
#      the stub claude is never invoked, the worktree and lock are torn down, no dispatch marker is written,
#      stderr and the RUN_LOG carry `refused: test_guard_unarmed (<reason>)`, the notification and the webhook
#      (recording stand-ins) name it, exit 0; a dispatch after the cause is fixed launches (not blocked).
#      Mutation control: `>/dev/null 2>&1 || true` restored on the pre-arm (falling through to the launch)
#      launches the runner and writes the marker.
#  54b. host mode with an unsafe gate root (LOOMWRIGHT_HOST_MODE=1, TMPDIR's per-user root world-writable): the
#      real pre-arm fails, but the reading is the Supervisor driver's not_applicable (the guard fails closed on
#      that dir), so the dispatch launches, writes its marker and logs it. Mutation control: the refusal deciding
#      on the exit code alone refuses it.
#  55. step ③b, the trusted-root refusal: a PR head adding CLAUDE.md (the REAL classify-risk.sh --trusted-root)
#      ⇒ `refused: trusted_root_refused (trusted_root_changed: claude.md)`, marker regime=trusted_root_refused,
#      exit 0, claude never invoked, no worktree, no lock, no `.died`, no RUN_LOG, no `gh pr comment`, the
#      notification and the `drain_refused` webhook. A classifier answering nothing or `unclassifiable`, and a
#      `gh pr view` naming no base branch, ⇒ the same with regime=trusted_root_unreadable; a clean head still
#      launches (regime=pinned). Mutation controls: the refusal's `exit 0` deleted, an empty answer read as
#      clean, a refusal writing $DIED_MARKER — each turns its leg red. A head absent at the read but present by
#      `git worktree add` (a concurrent fetch, modelled by a git wrapper failing only `cat-file -e`) ⇒ skipped:
#      exit 0, NO marker, no lock, no worktree, no claude; mutation control: that else branch's `exit 0` deleted
#      launches the runner unjudged. 55i: a present head with a clean answer whose `git worktree add` alone
#      fails (a PATH git wrapper) ⇒ the step-④ skip line, exit 0, no claude, no marker, no lock, no RUN_LOG;
#      mutation control: that branch's `exit 0` deleted falls through to the RUN_LOG header — 55i goes red.
#  56. ISOLATION_FLAGS: the DRY_RUN_DISPATCH line and the real launch both carry `--setting-sources user
#      --strict-mcp-config` and no `--mcp-config`. Mutation controls: either flag removed from (or
#      `--mcp-config {}` appended to) the shared constant, or the constant dropped from either site. The flags
#      come from session-isolation-lib.sh: a dispatcher with no library beside it launches nothing
#      (ISOLATION_UNRESOLVED on stderr, exit 0, no DRY_RUN_DISPATCH line, no marker); mutation control: that
#      check disabled prints a DRY_RUN_DISPATCH line with no isolation flags — 56b goes red.
#  57. routed seats + review-only (DRY_RUN and REAL): a review-only drain's allow list holds no git push/commit/add,
#      no Edit(./**), no write-run.sh and no seat dir rule (lens-run.sh stays) and its deny list carries
#      Bash(git push:*); a normal one admits write-run.sh, lens-run.sh and resolve-routing.sh by absolute path
#      and the exact Bash(git rev-parse HEAD) (the routed fix worker's pre-launch commit); a
#      routed REAL launch (drain_fix -> a granted stub CLI) carries `Edit(//<seat dir>/**)` for the
#      LOOMWRIGHT_DRAIN_SEAT_DIR that exists at launch, the trap removes the dir, and the RUN_LOG header holds one
#      `seat_routing drain_fix provider=<p> source=<s> cwd=<worktree>` line. Mutation controls per Pin mutations row.
#      57e: a failed seat scratch dir mktemp and no resolver beside the dispatcher still launch, one log line
#      each, no seat dir.
#      57f: DRY_RUN with an ambient IS_FORK=true or SEAT_DIR (/etc, or injected rule text) prints the clean
#      preview's lists; mutation control: the early `IS_FORK=""; SEAT_DIR=""` blanking deleted goes red.
#  58. the CI reads and the default test entry points (DRY_RUN and REAL): every drain's `Bash(gh ` rules are exactly
#      gh pr view/diff/comment plus Bash(gh run view:*) and Bash(gh pr checks:*) (no other gh run rule, no raw gh api,
#      no gh pr merge); a normal drain's ci-local.sh / scripts/test- rules are exactly the --affected prefix rule and
#      the two loomwright/scripts/test-*.sh forms, a review-only drain has none. Set comparisons, never substring
#      absence. Mutation controls per Pin mutations row (a flipped, widened or added rule turns its leg red).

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
set -uo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
DISPATCH="$HERE/dispatch-pr-review.sh"
. "$HERE/wait-lib.sh"
# af/39e: the suite's own process registry (every real launch registers its wrapper); removed on exit
PROC_REG_TMP="$(mktemp -d)"
export LOOMWRIGHT_PROC_REGISTRY_DIR="$PROC_REG_TMP/procs"
trap 'rm -rf "$PROC_REG_TMP"' EXIT
# a dispatcher mutant written straight into PROC_REG_TMP sources the isolation flags from beside it (step ①c
# launches nothing without them), so the shared library is linked there once
ln -s "$HERE/session-isolation-lib.sh" "$PROC_REG_TMP/session-isolation-lib.sh"
# plugin_copy_dir — a fresh `<root>/scripts` folder whose `<root>` carries a loomwright
# .claude-plugin/plugin.json, so a dispatcher copied into it passes step ②c (the real launch
# refuses PLUGIN_ROOT_UNRESOLVED from any other folder). Lives under PROC_REG_TMP, so the
# root left behind after a leg's own `rm -rf <scripts>` goes with the EXIT trap.
plugin_copy_dir() {
  local r; r="$(mktemp -d "$PROC_REG_TMP/plugin.XXXXXX")"
  mkdir -p "$r/.claude-plugin" "$r/scripts"
  printf '{\n  "name": "loomwright"\n}\n' > "$r/.claude-plugin/plugin.json"
  printf '%s' "$r/scripts"
}
# plugin_link_siblings <scripts dir> — symlink every other scripts/ entry beside a dispatcher copy (never over a name
# the leg already put there), so a mutant resolves guard-arm.sh, the salvage and the notifiers as the real one does
# (step ⑤b refuses a dispatch whose guard pre-arm cannot run, so a lone copy would stop there, not at its mutation)
plugin_link_siblings() {
  local e
  for e in "$HERE"/*; do
    [ "${e##*/}" = dispatch-pr-review.sh ] || [ -e "$1/${e##*/}" ] || [ -L "$1/${e##*/}" ] || ln -s "$e" "$1/"
  done
}
PLUGIN_ROOT="$(cd "$HERE/.." && pwd)"

pass=0; fail=0
ok() { echo "  ok: $1"; pass=$((pass+1)); }
no() { echo "  FAIL: $1"; fail=$((fail+1)); }

# THE BUDGET: the dispatcher's step ①b runs automate-budget.sh check. Every section but 52 runs with the kill switch
# on, so no section reaches a real budget source on the machine running this test, and the budget command setting is
# unset (52 names its own stub). The setting NAMES come from the core reader's `usage-budget.sh seams`.
SEAMS="$(bash "$HERE/usage-budget.sh" seams)"
seam() { printf '%s\n' "$SEAMS" | sed -n "s/^$1=//p"; }
SW_VAR="$(seam env_switch)"; BC_VAR="$(seam env_cmd)"; WD_VAR="$(seam env_watchdog)"
[ -n "$SW_VAR" ] && [ -n "$BC_VAR" ] && [ -n "$WD_VAR" ] \
  || { echo "  FAIL: usage-budget.sh seams is incomplete — cannot keep the budget off"; exit 1; }
export "$SW_VAR=off"
unset "$BC_VAR"

PR="https://github.com/acme/widgets/pull/42"
PR2="https://github.com/acme/widgets/pull/99"

# fresh_repo — make an isolated temp working dir with a .supervisor/ skeleton.
fresh_repo() {
  local d; d="$(mktemp -d)"
  mkdir -p "$d/.supervisor"
  printf '%s' "$d"
}

# run_dispatch <workdir> <args...> — run the dispatcher in DRY_RUN mode from
# inside <workdir>. Captures stdout in RUN_OUT, rc in RUN_RC. HOME is ISOLATED
# to a per-workdir dir that does NOT exist unless a test populates it — the
# regime probe (permissions.defaultMode) must never read the real operator's
# ~/.claude/settings.json. A test that wants to exercise the regime probe sets
# RUN_HOME to a fixture dir before calling; unset (the default) after.
run_dispatch() {
  local wd="$1"; shift
  local h="${RUN_HOME:-$wd/.fakehome}"
  RUN_OUT="$( cd "$wd" && HOME="$h" LOOMWRIGHT_REVIEW_DISPATCH_DRY_RUN=1 bash "$DISPATCH" "$@" 2>/dev/null )"
  RUN_RC=$?
}

# marker_count <workdir> — number of marker files written under review-dispatch.
# Excludes lock dirs (*.lock) and their meta — only true markers count.
marker_count() {
  local wd="$1"
  ls -1 "$wd/.supervisor/review-dispatch" 2>/dev/null | grep -v '\.lock$' | grep -c . || true
}

# ----------------------------------------------------------------------------
# Real-launch harness (G1/G2/G3): the isolated-worktree dispatch path needs a
# REAL git repo (for `git worktree add`) and a stubbed `gh` + `claude` on PATH.
# These helpers build an isolated git-repo fixture with a `.supervisor/` skeleton,
# a feature branch + head commit, a stub `gh` that answers `gh pr view --json`,
# and put the stub bin dir on PATH. NEVER spawns a real claude; the stub claude is
# pointed at via LOOMWRIGHT_CLAUDE_BIN. All under temp dirs.
# ----------------------------------------------------------------------------

# fresh_git_repo [--fork] [--head-ref REF] — create an isolated git repo fixture.
# Echoes the repo path. Sets globals: FX_REPO, FX_BIN, FX_HEAD_SHA, FX_HEAD_REF,
# FX_GH_LOG (records gh calls), FX_CLAUDE_LOG (records claude calls + cwd).
fresh_git_repo() {
  local is_fork="false" head_ref="feature/x" parent_suffix=""
  while [ $# -gt 0 ]; do
    case "$1" in
      --fork) is_fork="true"; shift ;;
      --head-ref) head_ref="$2"; shift 2 ;;
      --parent-suffix) parent_suffix="$2"; shift 2 ;;
      *) shift ;;
    esac
  done
  local d; d="$(mktemp -d)"
  local rbase="$d"
  # Optionally nest the repo under a parent dir whose name carries shell
  # metacharacters (space, $) — used to prove the detached-launch wrapper is
  # quote/$-safe (finding #1). FX_BIN + logs stay on the clean $d path.
  if [ -n "$parent_suffix" ]; then rbase="$d/$parent_suffix"; mkdir -p "$rbase"; fi
  FX_REPO="$rbase/repo"
  FX_BIN="$d/bin"
  FX_GH_LOG="$d/gh-calls.log"
  FX_CLAUDE_LOG="$d/claude-calls.log"
  mkdir -p "$FX_REPO" "$FX_BIN"
  ( cd "$FX_REPO"
    git init -q
    git config user.email t@t.t; git config user.name t
    git config commit.gpgsign false
    # Mirror the real repo: .supervisor/ is gitignored, so the dispatcher's markers,
    # locks, and logs never appear in `git status` (the READ-ONLY-toward-inline check).
    printf '.supervisor/\n' > .gitignore
    printf 'base\n' > base.txt
    git add -A; git commit -qm base
    git symbolic-ref --short HEAD > "$d/base-ref"
    git checkout -q -b "$head_ref"
    printf 'head\n' > head.txt
    git add -A; git commit -qm head
    # the repo is its own origin, so step ③b's base fetch (`origin <base>`) and its
    # trusted-root read succeed and a clean head reads clean (a PR the drain may run on)
    git remote add origin "$FX_REPO"
  )
  FX_HEAD_REF="$head_ref"
  FX_BASE_REF="$(cat "$d/base-ref")"
  FX_HEAD_SHA="$( cd "$FX_REPO" && git rev-parse HEAD )"
  mkdir -p "$FX_REPO/.supervisor"
  # Park the repo on the head branch so a real (non-isolated) checkout would
  # collide — the detached worktree must NOT need the branch.

  # Stub gh: answer `gh pr view <url> --json ...` with our fixture metadata.
  cat > "$FX_BIN/gh" <<GHEOF
#!/usr/bin/env bash
printf '%s\n' "\$*" >> "$FX_GH_LOG"
if [ "\$1" = "pr" ] && [ "\$2" = "view" ]; then
  printf '{"headRefOid":"%s","headRefName":"%s","isCrossRepository":%s,"baseRefName":"%s","headRepositoryOwner":{"login":"o"}}\n' \\
    "$FX_HEAD_SHA" "$FX_HEAD_REF" "$is_fork" "$FX_BASE_REF"
  exit 0
fi
exit 0
GHEOF
  chmod +x "$FX_BIN/gh"

  # Stub claude: record the cwd it was launched in + its args, then exit 0.
  # `--help` is special-cased and answered WITHOUT logging to FX_CLAUDE_LOG —
  # it is the dispatcher's step-②b permission-regime-pinnable PROBE, not a
  # real launch, and every existing "claude never really launched" assertion
  # (NO_CLAUDE / claude log empty) below depends on the probe staying silent
  # in that log. The fake help text advertises exactly the flags the
  # dispatcher's ②b check greps for, so the happy-path fixture stays pinnable.
  # DEFAULT SHAPE prints a terminal REVIEW_HEAL_RESULT line to its OWN stdout
  # (captured by the wrapper's RUN_LOG redirect, `$_log`) so every EXISTING
  # "real launch" case below is a COMPLETED drain, never a died one, by
  # default — death-detection cases (§ "death detection") override this file
  # with stub_claude_no_result() below.
  cat > "$FX_BIN/stub-claude" <<CLEOF
#!/usr/bin/env bash
if [ "\$1" = "--help" ]; then
  printf -- '--permission-mode <mode> (choices: "acceptEdits", "auto", "bypassPermissions", "manual", "dontAsk", "plan")\n'
  printf -- '--allowedTools, --allowed-tools <tools...>\n'
  printf -- '--disallowedTools, --disallowed-tools <tools...>\n'
  exit 0
fi
printf 'cwd=%s args=%s fork=%s holder=%s\n' "\$(pwd)" "\$*" "\${LOOMWRIGHT_PR_IS_FORK:-unset}" "\${LOOMWRIGHT_CLAIM_HOLDER:-unset}" >> "$FX_CLAUDE_LOG"
printf '## REVIEW_HEAL_RESULT\n- schema_version: 1\n- decision: PASS\n'
exit 0
CLEOF
  chmod +x "$FX_BIN/stub-claude"
  printf '%s' "$FX_REPO"
}

# stub_claude_no_result <bin_dir> — overwrite stub-claude so it exits WITHOUT
# ever printing a REVIEW_HEAL_RESULT block (a drain that died mid-run — e.g.
# a backgrounded wait the model ended its turn on under `claude -p`). Still
# logs cwd/args to FX_CLAUDE_LOG (unaffected — only its OWN stdout, the part
# the wrapper's RUN_LOG redirect captures, differs from the default fixture).
stub_claude_no_result() {
  local bin="$1"
  cat > "$bin/stub-claude" <<CLEOF
#!/usr/bin/env bash
if [ "\$1" = "--help" ]; then
  printf -- '--permission-mode <mode> (choices: "acceptEdits", "auto", "bypassPermissions", "manual", "dontAsk", "plan")\n'
  printf -- '--allowedTools, --allowed-tools <tools...>\n'
  printf -- '--disallowedTools, --disallowed-tools <tools...>\n'
  exit 0
fi
printf 'cwd=%s args=%s fork=%s holder=%s\n' "\$(pwd)" "\$*" "\${LOOMWRIGHT_PR_IS_FORK:-unset}" "\${LOOMWRIGHT_CLAIM_HOLDER:-unset}" >> "$FX_CLAUDE_LOG"
printf 'partial output, then the process just... stops (simulated background-wait death)\n'
exit 0
CLEOF
  chmod +x "$bin/stub-claude"
}

# run_real <repo> <args...> — run the dispatcher for real (NOT dry-run) from the
# repo, with the stub bin on PATH and LOOMWRIGHT_CLAUDE_BIN -> stub-claude.
# Captures rc in RUN_RC. Stub git fetch failures are tolerated (no origin remote).
# HOME is ISOLATED (see run_dispatch) — RUN_HOME overrides for regime-probe tests.
run_real() {
  local repo="$1"; shift
  local h="${RUN_HOME:-$repo/.fakehome}"
  ( cd "$repo" && PATH="$FX_BIN:$PATH" \
      HOME="$h" \
      LOOMWRIGHT_CLAUDE_BIN="$FX_BIN/stub-claude" \
      bash "$DISPATCH" "$@" >/dev/null 2>&1 )
  RUN_RC=$?
}

# worktree_gone <repo> <wt_path> — the sibling is gone from disk AND the admin list.
worktree_gone() {
  local repo="$1" wt="$2"
  [ ! -d "$wt" ] && ! ( cd "$repo" && grep -qF "$wt" < <(git worktree list 2>/dev/null) )
}

# wait_for_no_worktree <repo> <wt_path> — poll until the detached wrapper's trap
# removes the sibling worktree (or timeout). Returns 0 if removed. This is an
# INTERMEDIATE state of the trap (git unlinks dir + admin entry; the wrapper then
# still forks `rm -rf "$_wt"` and `rm -rf "$_lock"`) — fine for cases that only
# need the worktree gone; a case that also asserts on the lock syncs with
# wait_for_teardown below, or it reads the lock inside that window (the CI-only
# `lock_present` flake in test-worktree-salvage.sh AC-7c, run 35596258321).
wait_for_no_worktree() {
  local repo="$1" wt="$2" i
  for i in $(seq 1 50); do
    worktree_gone "$repo" "$wt" && return 0
    sleep 0.2
  done
  return 1
}

# wrapper_gone <wt_path> — true when no live process carries <wt_path> in its argv. The
# detached wrapper (`nohup bash -c "$WRAPPER" _ <gitdir> <wt_path> …`) exits only after
# trap_cleanup's LAST write, so this is the one signal that the whole trap has run. awk reads
# the path from ENVIRON, never argv, so the probe cannot match itself.
wrapper_gone() {
  ! ps -A -ww -o args= 2>/dev/null | W="$1" awk 'index($0, ENVIRON["W"]) { f = 1 } END { exit !f }'
}

# wait_for_teardown <repo> <wt_path> <lock_dir> — poll until the trap has FINISHED: lock dir
# gone and worktree gone (released before death detection) AND the wrapper exited, which
# happens only after death detection has written, or not written, the `.died` marker. The lock
# is the last of the teardown removals, not the trap's last action: a case that reads `.died`
# off the lock alone reads it before it exists. Returns 0 within 30s, 1 on timeout. A death-
# detection case must fail on 1, never `|| true` it: an absent-marker assertion would pass
# vacuously off an unfinished trap.
wait_for_teardown() {
  local repo="$1" wt="$2" lock="$3" i
  for i in $(seq 1 150); do
    if [ ! -d "$lock" ] && worktree_gone "$repo" "$wt" && wrapper_gone "$wt"; then return 0; fi
    sleep 0.2
  done
  return 1
}

# expected_wt_path <repo> — compute the deterministic sibling worktree path the
# dispatcher would create for $PR (mirrors the dispatcher's PR_HASH_SHORT logic).
# Canonicalize via `git rev-parse --show-toplevel` exactly like the dispatcher, so
# the path matches the dispatcher's (macOS /var vs /private/var symlink).
expected_wt_path() {
  local repo="$1" h short top
  if command -v shasum >/dev/null 2>&1; then
    h="$(printf '%s' "$PR" | shasum | cut -d' ' -f1)"
  else
    h="$(printf '%s' "$PR" | sha1sum | cut -d' ' -f1)"
  fi
  short="$(printf '%s' "$h" | cut -c1-12)"
  top="$( cd "$repo" && git rev-parse --show-toplevel 2>/dev/null || printf '%s' "$repo" )"
  printf '%s/%s-review-%s' "$(dirname "$top")" "$(basename "$top")" "$short"
}

# pr_hash — the full hash the dispatcher uses to key the marker/lock.
pr_hash() {
  if command -v shasum >/dev/null 2>&1; then
    printf '%s' "$PR" | shasum | cut -d' ' -f1
  else
    printf '%s' "$PR" | sha1sum | cut -d' ' -f1
  fi
}

echo "== 1. ENABLED by default (no config, no flag) -> dispatch (AC7) =="
WD="$(fresh_repo)"
run_dispatch "$WD" "$PR"
if [ "$RUN_RC" -eq 0 ] && grep -q 'DRY_RUN_DISPATCH' < <(printf '%s' "$RUN_OUT") && [ "$(marker_count "$WD")" -eq 1 ]; then
  ok "enabled-by-default: exit 0, dispatch emitted, 1 marker"
else
  no "enabled-by-default wrong (rc=$RUN_RC out='$RUN_OUT' markers=$(marker_count "$WD"))"
fi
rm -rf "$WD"

echo "== 2. missing config file -> still dispatches (default ON), exit 0 =="
WD="$(mktemp -d)"   # NO .supervisor at all
run_dispatch "$WD" "$PR"
if [ "$RUN_RC" -eq 0 ] && grep -q 'DRY_RUN_DISPATCH' < <(printf '%s' "$RUN_OUT"); then
  ok "missing-config: exit 0, dispatch emitted (default ON)"
else
  no "missing-config wrong (rc=$RUN_RC out='$RUN_OUT')"
fi
rm -rf "$WD"

echo "== 3. config auto_review:true -> dispatch =="
WD="$(fresh_repo)"
printf '{"auto_review": true}\n' > "$WD/.supervisor/config.json"
run_dispatch "$WD" "$PR"
if [ "$RUN_RC" -eq 0 ] && grep -q 'DRY_RUN_DISPATCH' < <(printf '%s' "$RUN_OUT") && [ "$(marker_count "$WD")" -eq 1 ]; then
  ok "config-enabled: dispatch emitted + 1 marker written"
else
  no "config-enabled wrong (rc=$RUN_RC out='$RUN_OUT' markers=$(marker_count "$WD"))"
fi
rm -rf "$WD"

echo "== 4. --auto-review flag (no config) -> dispatch =="
WD="$(fresh_repo)"
run_dispatch "$WD" "$PR" --auto-review
if [ "$RUN_RC" -eq 0 ] && grep -q 'DRY_RUN_DISPATCH' < <(printf '%s' "$RUN_OUT") && [ "$(marker_count "$WD")" -eq 1 ]; then
  ok "--auto-review: dispatch emitted + marker written without config"
else
  no "--auto-review wrong (rc=$RUN_RC out='$RUN_OUT' markers=$(marker_count "$WD"))"
fi
rm -rf "$WD"

echo "== 5. marker prevents re-dispatch (same PR twice) =="
WD="$(fresh_repo)"
printf '{"auto_review": true}\n' > "$WD/.supervisor/config.json"
run_dispatch "$WD" "$PR"                       # first dispatch
FIRST_RC=$RUN_RC
run_dispatch "$WD" "$PR"                        # second call, same PR
if [ "$FIRST_RC" -eq 0 ] && [ "$RUN_RC" -eq 0 ] \
   && ! grep -q 'DRY_RUN_DISPATCH' < <(printf '%s' "$RUN_OUT") \
   && [ "$(marker_count "$WD")" -eq 1 ]; then
  ok "re-dispatch blocked: 2nd call no-op, still exactly 1 marker"
else
  no "re-dispatch guard wrong (2nd rc=$RUN_RC out='$RUN_OUT' markers=$(marker_count "$WD"))"
fi
# sanity: a DIFFERENT PR still dispatches (marker is per-PR)
run_dispatch "$WD" "$PR2"
if grep -q 'DRY_RUN_DISPATCH' < <(printf '%s' "$RUN_OUT") && [ "$(marker_count "$WD")" -eq 2 ]; then
  ok "different PR dispatches independently (2 markers)"
else
  no "per-PR marker keying wrong (out='$RUN_OUT' markers=$(marker_count "$WD"))"
fi
rm -rf "$WD"

echo "== 6. --no-auto-review suppresses even with config auto_review:true =="
WD="$(fresh_repo)"
printf '{"auto_review": true}\n' > "$WD/.supervisor/config.json"
run_dispatch "$WD" "$PR" --no-auto-review
if [ "$RUN_RC" -eq 0 ] && ! grep -q 'DRY_RUN_DISPATCH' < <(printf '%s' "$RUN_OUT") && [ "$(marker_count "$WD")" -eq 0 ]; then
  ok "--no-auto-review: suppressed despite config, no dispatch, no marker"
else
  no "--no-auto-review wrong (rc=$RUN_RC out='$RUN_OUT' markers=$(marker_count "$WD"))"
fi
rm -rf "$WD"

echo "== 6b. config auto_review:false suppresses the default-ON dispatch =="
WD="$(fresh_repo)"
printf '{"auto_review": false}\n' > "$WD/.supervisor/config.json"
run_dispatch "$WD" "$PR"          # no flag — config false must suppress the default ON
if [ "$RUN_RC" -eq 0 ] && ! grep -q 'DRY_RUN_DISPATCH' < <(printf '%s' "$RUN_OUT") && [ "$(marker_count "$WD")" -eq 0 ]; then
  ok "config auto_review:false: suppressed despite default-ON, no dispatch, no marker"
else
  no "config-false-suppress wrong (rc=$RUN_RC out='$RUN_OUT' markers=$(marker_count "$WD"))"
fi
rm -rf "$WD"

echo "== 6c. legacy-path fallback: ONLY .supervisor/notify-config.json present -> read unchanged (AC1) =="
WD="$(fresh_repo)"
# Back-compat: an old install with ONLY the legacy file must still be read. Here
# the legacy file opts out via auto_review:false; if the legacy path were ignored
# the default-ON dispatch would fire (marker written). Suppression proves fallback.
printf '{"auto_review": false}\n' > "$WD/.supervisor/notify-config.json"
run_dispatch "$WD" "$PR"
if [ "$RUN_RC" -eq 0 ] && ! grep -q 'DRY_RUN_DISPATCH' < <(printf '%s' "$RUN_OUT") && [ "$(marker_count "$WD")" -eq 0 ]; then
  ok "legacy-fallback: legacy notify-config.json honored (suppressed), no dispatch, no marker"
else
  no "legacy-fallback wrong (rc=$RUN_RC out='$RUN_OUT' markers=$(marker_count "$WD"))"
fi
rm -rf "$WD"

echo "== 6d. both files present -> new .supervisor/config.json wins (AC2) =="
WD="$(fresh_repo)"
# New file opts out (auto_review:false); legacy file would enable (auto_review:true).
# If new-wins holds, the dispatch is suppressed (legacy true is ignored).
printf '{"auto_review": false}\n' > "$WD/.supervisor/config.json"
printf '{"auto_review": true}\n'  > "$WD/.supervisor/notify-config.json"
run_dispatch "$WD" "$PR"
if [ "$RUN_RC" -eq 0 ] && ! grep -q 'DRY_RUN_DISPATCH' < <(printf '%s' "$RUN_OUT") && [ "$(marker_count "$WD")" -eq 0 ]; then
  ok "both-present: new config.json wins (suppressed), legacy true ignored"
else
  no "both-present wrong — new file should win (rc=$RUN_RC out='$RUN_OUT' markers=$(marker_count "$WD"))"
fi
rm -rf "$WD"

echo "== 7. --no-auto-review beats --auto-review (suppress wins) =="
WD="$(fresh_repo)"
run_dispatch "$WD" "$PR" --auto-review --no-auto-review
if [ "$RUN_RC" -eq 0 ] && ! grep -q 'DRY_RUN_DISPATCH' < <(printf '%s' "$RUN_OUT") && [ "$(marker_count "$WD")" -eq 0 ]; then
  ok "suppress beats force: no dispatch"
else
  no "suppress-vs-force wrong (rc=$RUN_RC out='$RUN_OUT' markers=$(marker_count "$WD"))"
fi
rm -rf "$WD"

echo "== 8. missing PR url -> graceful no-op =="
WD="$(fresh_repo)"
printf '{"auto_review": true}\n' > "$WD/.supervisor/config.json"
run_dispatch "$WD" --auto-review            # enabled, but no PR url
if [ "$RUN_RC" -eq 0 ] && ! grep -q 'DRY_RUN_DISPATCH' < <(printf '%s' "$RUN_OUT") && [ "$(marker_count "$WD")" -eq 0 ]; then
  ok "missing-pr-url: exit 0, no dispatch"
else
  no "missing-pr-url wrong (rc=$RUN_RC out='$RUN_OUT' markers=$(marker_count "$WD"))"
fi
rm -rf "$WD"

echo "== 9. launch-form contract: headless 'nohup claude -p --agent <runner> <url>' (regression guard for the interactive-session bug) =="
WD="$(fresh_repo)"
run_dispatch "$WD" "$PR"          # default dispatch so the form is emitted
LINE="$(printf '%s' "$RUN_OUT" | grep 'DRY_RUN_DISPATCH' || true)"
# Must be the --agent runner form: headless (-p present) AND select the review-pr-runner
# agent AND carry the PR url AND NOT be a /review-pr slash string (the 11.1.1 spawn-depth
# trap). `claude --agent <runner> "<prompt>"` WITHOUT -p starts an interactive session
# (--agent only selects the agent, it does NOT switch to headless) that hangs when detached.
if [ "$RUN_RC" -eq 0 ] \
   && grep -Eq '(^| )-p( |$)|(^| )--print( |$)' < <(printf '%s' "$LINE") \
   && grep -q -- '--agent loomwright:review-pr-runner' < <(printf '%s' "$LINE") \
   && grep -q -- "$PR" < <(printf '%s' "$LINE") \
   && ! grep -q -- '/review-pr' < <(printf '%s' "$LINE"); then
  ok "launch-form: headless -p + --agent <runner> + <url>, no slash string ($LINE)"
else
  no "launch-form wrong (missing -p / --agent <runner> / url, or a /review-pr slash present) (line='$LINE')"
fi
# 9b. the runner loads the SAME plugin copy whose scripts the allowlist admits: `--plugin-dir`
# names the folder above the dispatcher's own scripts/, and every allowlisted script rule sits
# under that root. Without it the runner loads the installed copy and its prompt's
# `<plugin root>/scripts/...` calls name a folder the allowlist never admits.
PD9="$(printf '%s' "$LINE" | perl -ne 'print $1 if /--plugin-dir (\S+) /')"
AT9="$(printf '%s' "$LINE" | perl -ne 'print $1 if /--allowedTools (.*?) --disallowedTools /')"
F9=""
[ "$PD9" = "$PLUGIN_ROOT" ] || F9="$F9 plugin-dir:'$PD9'!='$PLUGIN_ROOT'"
case "$AT9" in *"Bash(bash $PD9/scripts/review-heal-next-step.sh *)"*) ;; *) F9="$F9 allowlist-not-under-plugin-dir" ;; esac
[ -n "$PD9" ] && [ "$(printf '%s' "$AT9" | grep -oE 'Bash\(bash /[^ ]+' | grep -vcF "Bash(bash $PD9/scripts/")" = 0 ] \
  || F9="$F9 a-script-rule-outside-the-plugin-dir"
# the evidence the shape rests on: under --plugin-dir the copy loads as <name>@inline, the runner
# resolves, and its prompt's plugin root is the --plugin-dir folder (fixtures/drain-plugin-dir-probe.json)
FX9="$HERE/fixtures/drain-plugin-dir-probe.json"
[ "$(jq -r '[.arms.inline.exit_code, .arms.inline.loomwright_plugins_loaded[0].source, .arms.inline.claude_plugin_root_expanded_to, .arms.unknown_agent.exit_code] | map(tostring) | join(" ")' "$FX9" 2>/dev/null)" \
  = "0 loomwright@inline <checkout>/loomwright 1" ] || F9="$F9 probe-fixture-missing-or-changed"
if [ -z "$F9" ]; then ok "launch-form: --plugin-dir pins the runner to the copy whose scripts the allowlist admits ($PD9)"
else no "launch-form plugin copy split:$F9 (line='$LINE')"; fi
rm -rf "$WD"

echo "== 10. until-mergeable signal present BY DEFAULT (AC7) =="
WD="$(fresh_repo)"
run_dispatch "$WD" "$PR"          # no flag — until-mergeable must be ON by default
LINE="$(printf '%s' "$RUN_OUT" | grep 'DRY_RUN_DISPATCH' || true)"
if [ "$RUN_RC" -eq 0 ] \
   && grep -q -- 'LOOMWRIGHT_UNTIL_MERGEABLE=1' < <(printf '%s' "$LINE"); then
  ok "default until-mergeable: LOOMWRIGHT_UNTIL_MERGEABLE=1 present ($LINE)"
else
  no "default until-mergeable signal missing (line='$LINE')"
fi
rm -rf "$WD"

echo "== 11. --no-until-mergeable opt-out: signal env var NOT set =="
WD="$(fresh_repo)"
run_dispatch "$WD" "$PR" --no-until-mergeable
LINE="$(printf '%s' "$RUN_OUT" | grep 'DRY_RUN_DISPATCH' || true)"
# Dispatch still fires (auto-review default ON) but WITHOUT the until-mergeable signal.
if [ "$RUN_RC" -eq 0 ] \
   && grep -q 'DRY_RUN_DISPATCH' < <(printf '%s' "$LINE") \
   && ! grep -q -- 'LOOMWRIGHT_UNTIL_MERGEABLE' < <(printf '%s' "$LINE"); then
  ok "--no-until-mergeable: dispatch fires, signal NOT set ($LINE)"
else
  no "--no-until-mergeable wrong (signal should be absent) (line='$LINE')"
fi
rm -rf "$WD"

echo "== 11b. config auto_until_mergeable:false opt-out: signal env var NOT set =="
WD="$(fresh_repo)"
printf '{"auto_until_mergeable": false}\n' > "$WD/.supervisor/config.json"
run_dispatch "$WD" "$PR"          # no flag — config opts out of until-mergeable only
LINE="$(printf '%s' "$RUN_OUT" | grep 'DRY_RUN_DISPATCH' || true)"
if [ "$RUN_RC" -eq 0 ] \
   && grep -q 'DRY_RUN_DISPATCH' < <(printf '%s' "$LINE") \
   && ! grep -q -- 'LOOMWRIGHT_UNTIL_MERGEABLE' < <(printf '%s' "$LINE"); then
  ok "config auto_until_mergeable:false: dispatch fires, signal NOT set ($LINE)"
else
  no "config-until-mergeable-false wrong (signal should be absent) (line='$LINE')"
fi
rm -rf "$WD"

echo "== 11c. fix floor resolved in the dispatching checkout and forwarded in BOTH loops =="
WD="$(fresh_repo)"
run_dispatch "$WD" "$PR"          # no config — the default floor
LINE="$(printf '%s' "$RUN_OUT" | grep 'DRY_RUN_DISPATCH' || true)"
if [ "$RUN_RC" -eq 0 ] && grep -q -- 'LOOMWRIGHT_FIX_FLOOR=MEDIUM ' < <(printf '%s' "$LINE"); then
  ok "fix floor default: LOOMWRIGHT_FIX_FLOOR=MEDIUM ($LINE)"
else
  no "fix floor default missing (line='$LINE')"
fi
rm -rf "$WD"
WD="$(fresh_repo)"
printf '{"fix_floor": "high", "auto_until_mergeable": false}\n' > "$WD/.supervisor/config.json"
run_dispatch "$WD" "$PR"          # configured floor + the plain diff-only loop
LINE="$(printf '%s' "$RUN_OUT" | grep 'DRY_RUN_DISPATCH' || true)"
if [ "$RUN_RC" -eq 0 ] && grep -q -- 'LOOMWRIGHT_FIX_FLOOR=HIGH ' < <(printf '%s' "$LINE") \
   && ! grep -q -- 'LOOMWRIGHT_UNTIL_MERGEABLE' < <(printf '%s' "$LINE"); then
  ok "fix floor from config, forwarded to the plain diff-only loop too ($LINE)"
else
  no "configured fix floor not forwarded in the plain loop (line='$LINE')"
fi
rm -rf "$WD"
WD="$(fresh_repo)"
printf '{"fix_floor": "bogus"}\n' > "$WD/.supervisor/config.json"
run_dispatch "$WD" "$PR"          # an invalid floor is forwarded as `invalid`, never defaulted
LINE="$(printf '%s' "$RUN_OUT" | grep 'DRY_RUN_DISPATCH' || true)"
if [ "$RUN_RC" -eq 0 ] && grep -q -- 'LOOMWRIGHT_FIX_FLOOR=invalid ' < <(printf '%s' "$LINE"); then
  ok "invalid fix floor forwarded as 'invalid' so the drain refuses visibly ($LINE)"
else
  no "invalid fix floor not forwarded as 'invalid' (line='$LINE')"
fi
rm -rf "$WD"

echo "== 12. optional tuning forwarded only when set (timeout + pattern) =="
WD="$(fresh_repo)"
run_dispatch "$WD" "$PR" --check-wait-timeout 300 --review-check-pattern 'claude*'
LINE="$(printf '%s' "$RUN_OUT" | grep 'DRY_RUN_DISPATCH' || true)"
if [ "$RUN_RC" -eq 0 ] \
   && grep -q -- 'LOOMWRIGHT_UNTIL_MERGEABLE=1' < <(printf '%s' "$LINE") \
   && grep -q -- 'LOOMWRIGHT_CHECK_WAIT_TIMEOUT=300' < <(printf '%s' "$LINE") \
   && grep -q -- 'LOOMWRIGHT_REVIEW_CHECK_PATTERN=claude\*' < <(printf '%s' "$LINE"); then
  ok "tuning forwarded: timeout + pattern present ($LINE)"
else
  no "tuning forwarding wrong (line='$LINE')"
fi
# sanity: tuning vars ABSENT by default (only forwarded when set)
WD2="$(fresh_repo)"
run_dispatch "$WD2" "$PR"
LINE2="$(printf '%s' "$RUN_OUT" | grep 'DRY_RUN_DISPATCH' || true)"
if ! grep -q -- 'LOOMWRIGHT_CHECK_WAIT_TIMEOUT' < <(printf '%s' "$LINE2") \
   && ! grep -q -- 'LOOMWRIGHT_REVIEW_CHECK_PATTERN' < <(printf '%s' "$LINE2"); then
  ok "tuning absent by default (only forwarded when set) ($LINE2)"
else
  no "tuning leaked when unset (line='$LINE2')"
fi
rm -rf "$WD" "$WD2"

echo "== 13. real-launch RUN_LOG header: synchronous, non-empty, self-documenting (0-byte-log fix) =="
# NOT dry-run: exercise the actual isolated-worktree launch path against a REAL git
# repo with stubbed gh+claude. The header is emitted BEFORE the detached launch, so
# it is present regardless of what the stub does — proving an in-flight drain no
# longer looks like a 0-byte no-op.
fresh_git_repo >/dev/null
run_real "$FX_REPO" "$PR"
RC13=$RUN_RC
HDR="$(cat "$FX_REPO"/.supervisor/logs/review-pr-dispatch-*.log 2>/dev/null || true)"
if [ "$RC13" -eq 0 ] \
   && [ -n "$HDR" ] \
   && grep -q 'DISPATCHED' < <(printf '%s' "$HDR") \
   && grep -q -- 'until_mergeable=1' < <(printf '%s' "$HDR") \
   && grep -qF "url=$PR" < <(printf '%s' "$HDR"); then
  ok "real-launch RUN_LOG header present + greppable (DISPATCHED + until_mergeable=1 + url)"
else
  no "real-launch RUN_LOG header missing/wrong (rc=$RC13 hdr='$HDR')"
fi
WT="$(expected_wt_path "$FX_REPO")"
wait_for_no_worktree "$FX_REPO" "$WT" || true
rm -rf "$(dirname "$FX_REPO")"

echo "== 14. (G2) real stubbed launch: sibling worktree removed, marker exists, lock gone, repo clean =="
fresh_git_repo >/dev/null
# Wrap the stub claude so, from INSIDE the drain worktree (before the teardown trap removes it),
# it records the run-root link `run-root.sh mark` wrote into the worktree's own git dir.
FX_LINK_LOG="$(dirname "$FX_REPO")/run-root-link.log"
mv "$FX_BIN/stub-claude" "$FX_BIN/stub-claude.inner"
cat > "$FX_BIN/stub-claude" <<CLEOF
#!/usr/bin/env bash
if [ "\$1" != "--help" ]; then
  cat "\$(git rev-parse --absolute-git-dir)/loomwright-run-root" >> "$FX_LINK_LOG" 2>/dev/null || printf 'NO_LINK\n' >> "$FX_LINK_LOG"
fi
exec "$FX_BIN/stub-claude.inner" "\$@"
CLEOF
chmod +x "$FX_BIN/stub-claude"
EXPECTED_ROOT="$(bash "$HERE/run-root.sh" resolve "$FX_REPO" 2>/dev/null || true)"
PRE_STATUS="$( cd "$FX_REPO" && git status --porcelain )"
run_real "$FX_REPO" "$PR"
RC14=$RUN_RC
WT="$(expected_wt_path "$FX_REPO")"
H="$(pr_hash)"
# Marker must exist immediately (written before launch).
MARKER_OK=0; [ -f "$FX_REPO/.supervisor/review-dispatch/$H" ] && MARKER_OK=1
# Wait for the detached wrapper's trap to finish (its LAST action is the lock
# release), then assert worktree-gone and lock-gone independently.
LOCK="$FX_REPO/.supervisor/review-dispatch/$H.lock"
wait_for_teardown "$FX_REPO" "$WT" "$LOCK" || true
REMOVED_OK=0; worktree_gone "$FX_REPO" "$WT" && REMOVED_OK=1
LOCK_GONE=0; [ ! -d "$LOCK" ] && LOCK_GONE=1
# Header present + non-empty.
HDR="$(cat "$FX_REPO"/.supervisor/logs/review-pr-dispatch-*.log 2>/dev/null || true)"
HDR_OK=0; grep -q 'DISPATCHED' < <(printf '%s' "$HDR") && HDR_OK=1
# Inline repo clean (no stray worktree pollution; status unchanged).
POST_STATUS="$( cd "$FX_REPO" && git status --porcelain )"
CLEAN_OK=0; [ "$PRE_STATUS" = "$POST_STATUS" ] && CLEAN_OK=1
# The stub claude recorded being launched from INSIDE the sibling worktree.
CLAUDE_CWD_OK=0; grep -qF "cwd=$WT" "$FX_CLAUDE_LOG" 2>/dev/null && CLAUDE_CWD_OK=1
# The drain worktree was linked to the dispatching checkout's run root (exactly one link line).
LINK_GOT="$(cat "$FX_LINK_LOG" 2>/dev/null || true)"
LINK_OK=0; [ -n "$EXPECTED_ROOT" ] && [ "$LINK_GOT" = "$EXPECTED_ROOT" ] && LINK_OK=1
if [ "$RC14" -eq 0 ] && [ "$MARKER_OK" -eq 1 ] && [ "$REMOVED_OK" -eq 1 ] \
   && [ "$LOCK_GONE" -eq 1 ] && [ "$HDR_OK" -eq 1 ] && [ "$CLEAN_OK" -eq 1 ] \
   && [ "$CLAUDE_CWD_OK" -eq 1 ] && [ "$LINK_OK" -eq 1 ]; then
  ok "G2: worktree removed, marker exists, lock gone, header present, repo clean, claude ran in worktree linked to the run root"
else
  no "G2 wrong (rc=$RC14 marker=$MARKER_OK removed=$REMOVED_OK lock_gone=$LOCK_GONE hdr=$HDR_OK clean=$CLEAN_OK claude_cwd=$CLAUDE_CWD_OK link='$LINK_GOT' expected='$EXPECTED_ROOT' wt=$WT)"
fi
rm -rf "$(dirname "$FX_REPO")"

echo "== 14b. (G2) run-root link is fail-safe: missing run-root.sh / refused mark => one named log line, dispatch proceeds =="
# A copied scripts dir whose run-root.sh is absent, then one whose run-root.sh refuses `mark`.
for RR_CASE in missing refused; do
  RRD="$(plugin_copy_dir)"
  _ln=(); for e in "$HERE"/*; do case "${e##*/}" in dispatch-pr-review.sh|run-root.sh) ;; *) _ln+=("$e") ;; esac; done; [ "${#_ln[@]}" -eq 0 ] || ln -s "${_ln[@]}" "$RRD/"
  cp "$DISPATCH" "$RRD/dispatch-pr-review.sh"
  if [ "$RR_CASE" = refused ]; then
    # Refuses `mark` only; sourced or any other verb delegates to the real run-root.sh (siblings source it).
    cat > "$RRD/run-root.sh" <<RREOF
#!/usr/bin/env bash
if [ "\${BASH_SOURCE[0]}" = "\$0" ] && [ "\${1:-}" = mark ]; then
  printf 'run-root: mark refused: test_refusal\n' >&2; exit 2
fi
. "$HERE/run-root.sh"
if [ "\${BASH_SOURCE[0]}" = "\$0" ]; then _lw_run_root_main "\$@"; exit \$?; fi
RREOF
    RR_WANT="run-root.sh mark failed for "
  else
    RR_WANT="run-root.sh missing — drain worktree "
  fi
  fresh_git_repo >/dev/null
  RR_ERR="$( cd "$FX_REPO" && PATH="$FX_BIN:$PATH" HOME="$FX_REPO/.fakehome" LOOMWRIGHT_CLAUDE_BIN="$FX_BIN/stub-claude" \
      bash "$RRD/dispatch-pr-review.sh" "$PR" 2>&1 >/dev/null )"
  RR_RC=$?
  WT="$(expected_wt_path "$FX_REPO")"
  H="$(pr_hash)"
  wait_for_teardown "$FX_REPO" "$WT" "$FX_REPO/.supervisor/review-dispatch/$H.lock" || true
  RR_LOGGED=0; grep -qF "$RR_WANT" <<<"$RR_ERR" && RR_LOGGED=1
  [ "$RR_CASE" = refused ] && { grep -qF "test_refusal" <<<"$RR_ERR" || RR_LOGGED=0; }
  RR_MARKER=0; [ -f "$FX_REPO/.supervisor/review-dispatch/$H" ] && RR_MARKER=1
  RR_RAN=0; grep -qF "cwd=$WT" "$FX_CLAUDE_LOG" 2>/dev/null && RR_RAN=1
  if [ "$RR_RC" -eq 0 ] && [ "$RR_LOGGED" -eq 1 ] && [ "$RR_MARKER" -eq 1 ] && [ "$RR_RAN" -eq 1 ]; then
    ok "run-root $RR_CASE: logged '$RR_WANT…', dispatch still proceeded (marker written, claude ran in worktree)"
  else
    no "run-root $RR_CASE not fail-safe (rc=$RR_RC logged=$RR_LOGGED marker=$RR_MARKER ran=$RR_RAN err='$RR_ERR')"
  fi
  rm -rf "$(dirname "$FX_REPO")" "$RRD"
done

echo "== 15. (G1/AC2) same-branch detached-HEAD: worktree created at head SHA even when repo is ON the head branch =="
# Repo is parked on the head branch (fresh_git_repo leaves us there). A non-detached
# checkout would fail 'branch already checked out'; --detach must succeed.
fresh_git_repo >/dev/null
ON_BRANCH="$( cd "$FX_REPO" && git rev-parse --abbrev-ref HEAD )"
run_real "$FX_REPO" "$PR"
RC15=$RUN_RC
H="$(pr_hash)"
MARKER_OK=0; [ -f "$FX_REPO/.supervisor/review-dispatch/$H" ] && MARKER_OK=1
# Confirm the launched worktree was detached at the head SHA (claude log proves the
# wrapper cd'd into it + ran; the marker proves worktree+header succeeded).
if [ "$RC15" -eq 0 ] && [ "$ON_BRANCH" = "$FX_HEAD_REF" ] && [ "$MARKER_OK" -eq 1 ]; then
  ok "same-branch: detached worktree created + dispatched while repo on head branch ($ON_BRANCH)"
else
  no "same-branch detached path wrong (rc=$RC15 on_branch=$ON_BRANCH head_ref=$FX_HEAD_REF marker=$MARKER_OK)"
fi
WT="$(expected_wt_path "$FX_REPO")"; wait_for_no_worktree "$FX_REPO" "$WT" || true
rm -rf "$(dirname "$FX_REPO")"

echo "== 16. (G3/AC4a) head SHA absent locally => skipped at step ③b, NO marker, lock released, exit 0 =="
fresh_git_repo >/dev/null
# Sabotage: stub gh returns a head SHA that does NOT exist in the repo, so step ③b
# finds no local head and skips before `git worktree add`. (The `git worktree add`
# failure branch itself is reached by case 55i, with a present head and a clean answer.)
cat > "$FX_BIN/gh" <<'GHEOF'
#!/usr/bin/env bash
if [ "$1" = "pr" ] && [ "$2" = "view" ]; then
  printf '{"headRefOid":"%s","headRefName":"feature/x","isCrossRepository":false,"headRepositoryOwner":{"login":"o"}}\n' \
    "deadbeefdeadbeefdeadbeefdeadbeefdeadbeef"
  exit 0
fi
exit 0
GHEOF
chmod +x "$FX_BIN/gh"
run_real "$FX_REPO" "$PR"
RC16=$RUN_RC
H="$(pr_hash)"
NO_MARKER=0; [ ! -e "$FX_REPO/.supervisor/review-dispatch/$H" ] && NO_MARKER=1
LOCK_GONE=0; [ ! -d "$FX_REPO/.supervisor/review-dispatch/$H.lock" ] && LOCK_GONE=1
NO_CLAUDE=0; [ ! -s "$FX_CLAUDE_LOG" ] && NO_CLAUDE=1
if [ "$RC16" -eq 0 ] && [ "$NO_MARKER" -eq 1 ] && [ "$LOCK_GONE" -eq 1 ] && [ "$NO_CLAUDE" -eq 1 ]; then
  ok "G3 absent-head skip: exit 0, NO marker, lock released, no launch (truthful marker state)"
else
  no "G3 absent-head skip wrong (rc=$RC16 no_marker=$NO_MARKER lock_gone=$LOCK_GONE no_claude=$NO_CLAUDE)"
fi
rm -rf "$(dirname "$FX_REPO")"

echo "== 17. (G3/AC4a) missing claude => exit 0, NO marker (binary check precedes marker) =="
fresh_git_repo >/dev/null
# Point CLAUDE_BIN at a non-existent binary; run with the stub bin on PATH for gh.
( cd "$FX_REPO" && PATH="$FX_BIN:$PATH" LOOMWRIGHT_CLAUDE_BIN="definitely-not-a-real-claude-xyz" \
    bash "$DISPATCH" "$PR" >/dev/null 2>&1 )
RC17=$?
H="$(pr_hash)"
NO_MARKER=0; [ ! -e "$FX_REPO/.supervisor/review-dispatch/$H" ] && NO_MARKER=1
NO_LOCK=0; [ ! -d "$FX_REPO/.supervisor/review-dispatch/$H.lock" ] && NO_LOCK=1
if [ "$RC17" -eq 0 ] && [ "$NO_MARKER" -eq 1 ] && [ "$NO_LOCK" -eq 1 ]; then
  ok "G3 missing-claude: exit 0, NO marker, NO lock (binary check precedes lock+marker)"
else
  no "G3 missing-claude wrong (rc=$RC17 no_marker=$NO_MARKER no_lock=$NO_LOCK)"
fi
rm -rf "$(dirname "$FX_REPO")"

echo "== 18. (G3/AC4a) existing marker => exit 0, no new worktree, no second launch =="
fresh_git_repo >/dev/null
H="$(pr_hash)"
mkdir -p "$FX_REPO/.supervisor/review-dispatch"
printf 'pre-existing\t%s\n' "$PR" > "$FX_REPO/.supervisor/review-dispatch/$H"
run_real "$FX_REPO" "$PR"
RC18=$RUN_RC
NO_LOCK=0; [ ! -d "$FX_REPO/.supervisor/review-dispatch/$H.lock" ] && NO_LOCK=1
NO_CLAUDE=0; [ ! -s "$FX_CLAUDE_LOG" ] && NO_CLAUDE=1
NO_GH=0; [ ! -s "$FX_GH_LOG" ] && NO_GH=1   # gh pr view never called (short-circuit before ④)
WT="$(expected_wt_path "$FX_REPO")"
NO_WT=0; [ ! -d "$WT" ] && NO_WT=1
if [ "$RC18" -eq 0 ] && [ "$NO_LOCK" -eq 1 ] && [ "$NO_CLAUDE" -eq 1 ] && [ "$NO_GH" -eq 1 ] && [ "$NO_WT" -eq 1 ]; then
  ok "G3 existing-marker: exit 0, no lock, no worktree, no gh, no second launch"
else
  no "G3 existing-marker wrong (rc=$RC18 no_lock=$NO_LOCK no_claude=$NO_CLAUDE no_gh=$NO_GH no_wt=$NO_WT)"
fi
rm -rf "$(dirname "$FX_REPO")"

echo "== 19. (G3/AC4a) gh pr view failure => exit 0, NO marker, lock released =="
fresh_git_repo >/dev/null
# Sabotage gh to fail (non-zero, empty output) for pr view.
cat > "$FX_BIN/gh" <<'GHEOF'
#!/usr/bin/env bash
[ "$1" = "pr" ] && [ "$2" = "view" ] && exit 7
exit 0
GHEOF
chmod +x "$FX_BIN/gh"
run_real "$FX_REPO" "$PR"
RC19=$RUN_RC
H="$(pr_hash)"
NO_MARKER=0; [ ! -e "$FX_REPO/.supervisor/review-dispatch/$H" ] && NO_MARKER=1
LOCK_GONE=0; [ ! -d "$FX_REPO/.supervisor/review-dispatch/$H.lock" ] && LOCK_GONE=1
if [ "$RC19" -eq 0 ] && [ "$NO_MARKER" -eq 1 ] && [ "$LOCK_GONE" -eq 1 ]; then
  ok "G3 gh-fail: exit 0, NO marker, lock released"
else
  no "G3 gh-fail wrong (rc=$RC19 no_marker=$NO_MARKER lock_gone=$LOCK_GONE)"
fi
rm -rf "$(dirname "$FX_REPO")"

echo "== 20. (G3/AC2a) fork PR => fork signal threaded, still dispatches, exit 0 =="
fresh_git_repo --fork >/dev/null
# Fork head SHA exists locally in this fixture (we reuse the same repo), so the
# worktree still creates; the AC2a degrade-to-review-only is the RUNNER's job — the
# dispatcher's contract is to DETECT + THREAD the fork signal. We assert the launch
# happened (marker) and the fork env var was set for the wrapper. The harder case —
# a fork head that is NOT local and must be fetched via refs/pull/<n>/head — is
# covered by case 27 (this case alone would mask that gap).
run_real "$FX_REPO" "$PR"
RC20=$RUN_RC
H="$(pr_hash)"
MARKER_OK=0; [ -f "$FX_REPO/.supervisor/review-dispatch/$H" ] && MARKER_OK=1
# gh was asked for isCrossRepository (proves fork detection path ran).
GH_FORK_QUERY=0; grep -q 'isCrossRepository' "$FX_GH_LOG" 2>/dev/null && GH_FORK_QUERY=1
if [ "$RC20" -eq 0 ] && [ "$MARKER_OK" -eq 1 ] && [ "$GH_FORK_QUERY" -eq 1 ]; then
  ok "G3 fork: exit 0, dispatched, fork-status queried via gh --json isCrossRepository"
else
  no "G3 fork wrong (rc=$RC20 marker=$MARKER_OK gh_fork_query=$GH_FORK_QUERY)"
fi
WT="$(expected_wt_path "$FX_REPO")"; wait_for_no_worktree "$FX_REPO" "$WT" || true
rm -rf "$(dirname "$FX_REPO")"

echo "== 21. (G1/AC4a-i) lock lost to a LIVE concurrent dispatch (fresh lock, pid alive) => exit 0, no second launch =="
fresh_git_repo >/dev/null
H="$(pr_hash)"
mkdir -p "$FX_REPO/.supervisor/review-dispatch/$H.lock"
# Record a LIVE pid (this test process) + a FRESH ts => no reclaim.
{
  printf 'pr_url\t%s\n' "$PR"
  printf 'pid\t%s\n' "$$"
  printf 'ts\t%s\n' "$(date -u +%s)"
  printf 'worktree\t/tmp/other\n'
} > "$FX_REPO/.supervisor/review-dispatch/$H.lock/meta"
run_real "$FX_REPO" "$PR"
RC21=$RUN_RC
NO_MARKER=0; [ ! -e "$FX_REPO/.supervisor/review-dispatch/$H" ] && NO_MARKER=1
LOCK_KEPT=0; [ -d "$FX_REPO/.supervisor/review-dispatch/$H.lock" ] && LOCK_KEPT=1
NO_CLAUDE=0; [ ! -s "$FX_CLAUDE_LOG" ] && NO_CLAUDE=1
if [ "$RC21" -eq 0 ] && [ "$NO_MARKER" -eq 1 ] && [ "$LOCK_KEPT" -eq 1 ] && [ "$NO_CLAUDE" -eq 1 ]; then
  ok "G1 lock-lost-live: exit 0, no marker, did NOT steal the live lock, no launch"
else
  no "G1 lock-lost-live wrong (rc=$RC21 no_marker=$NO_MARKER lock_kept=$LOCK_KEPT no_claude=$NO_CLAUDE)"
fi
rm -rf "$(dirname "$FX_REPO")"

echo "== 22. (G1/AC4a-i) lock lost to a FRESH lock (dead pid but within TTL) => no reclaim, exit 0 =="
fresh_git_repo >/dev/null
H="$(pr_hash)"
mkdir -p "$FX_REPO/.supervisor/review-dispatch/$H.lock"
# Dead pid (99999 unlikely alive) but FRESH ts => within TTL => must NOT reclaim.
{
  printf 'pr_url\t%s\n' "$PR"
  printf 'pid\t99999\n'
  printf 'ts\t%s\n' "$(date -u +%s)"
} > "$FX_REPO/.supervisor/review-dispatch/$H.lock/meta"
run_real "$FX_REPO" "$PR"
RC22=$RUN_RC
NO_MARKER=0; [ ! -e "$FX_REPO/.supervisor/review-dispatch/$H" ] && NO_MARKER=1
LOCK_KEPT=0; [ -d "$FX_REPO/.supervisor/review-dispatch/$H.lock" ] && LOCK_KEPT=1
if [ "$RC22" -eq 0 ] && [ "$NO_MARKER" -eq 1 ] && [ "$LOCK_KEPT" -eq 1 ]; then
  ok "G1 lock-fresh-dead-pid: within-TTL fresh lock NOT reclaimed (dead pid alone insufficient)"
else
  no "G1 lock-fresh-dead-pid wrong (rc=$RC22 no_marker=$NO_MARKER lock_kept=$LOCK_KEPT)"
fi
rm -rf "$(dirname "$FX_REPO")"

echo "== 23. (G1/AC4a-i) stale-lock RECLAIM (pid-dead + no-marker + past-TTL) => proceeds, marker written =="
fresh_git_repo >/dev/null
H="$(pr_hash)"
mkdir -p "$FX_REPO/.supervisor/review-dispatch/$H.lock"
# Dead pid + ts far in the past (> 1800s TTL) + NO marker => ALL THREE hold => reclaim.
{
  printf 'pr_url\t%s\n' "$PR"
  printf 'pid\t99999\n'
  printf 'ts\t%s\n' "$(( $(date -u +%s) - 4000 ))"
} > "$FX_REPO/.supervisor/review-dispatch/$H.lock/meta"
run_real "$FX_REPO" "$PR"
RC23=$RUN_RC
MARKER_OK=0; [ -f "$FX_REPO/.supervisor/review-dispatch/$H" ] && MARKER_OK=1
if [ "$RC23" -eq 0 ] && [ "$MARKER_OK" -eq 1 ]; then
  ok "G1 stale-reclaim: dead pid + past-TTL + no-marker => reclaimed, dispatched, marker written"
else
  no "G1 stale-reclaim wrong (rc=$RC23 marker=$MARKER_OK)"
fi
WT="$(expected_wt_path "$FX_REPO")"; wait_for_no_worktree "$FX_REPO" "$WT" || true
rm -rf "$(dirname "$FX_REPO")"

echo "== 24. (G1/AC4a-i) NO reclaim when a MARKER exists (even past-TTL + dead pid) — marker wins =="
fresh_git_repo >/dev/null
H="$(pr_hash)"
# Marker present => ① existing-marker-wins short-circuits BEFORE the lock is ever
# considered; the stale lock is irrelevant. Asserts the marker is never reclaimed-over.
mkdir -p "$FX_REPO/.supervisor/review-dispatch/$H.lock"
{
  printf 'pid\t99999\n'
  printf 'ts\t%s\n' "$(( $(date -u +%s) - 4000 ))"
} > "$FX_REPO/.supervisor/review-dispatch/$H.lock/meta"
printf 'pre-existing\t%s\n' "$PR" > "$FX_REPO/.supervisor/review-dispatch/$H"
run_real "$FX_REPO" "$PR"
RC24=$RUN_RC
NO_CLAUDE=0; [ ! -s "$FX_CLAUDE_LOG" ] && NO_CLAUDE=1
NO_GH=0; [ ! -s "$FX_GH_LOG" ] && NO_GH=1
if [ "$RC24" -eq 0 ] && [ "$NO_CLAUDE" -eq 1 ] && [ "$NO_GH" -eq 1 ]; then
  ok "G1 marker-wins-over-stale-lock: exit 0, no relaunch, no gh (marker short-circuits before lock)"
else
  no "G1 marker-wins wrong (rc=$RC24 no_claude=$NO_CLAUDE no_gh=$NO_GH)"
fi
rm -rf "$(dirname "$FX_REPO")"

echo "== 25. (G1/G2) READ-ONLY toward the inline checkout: working tree + index byte-identical before/after =="
fresh_git_repo >/dev/null
# Capture a fingerprint of the inline working tree + index BEFORE dispatch.
PRE_TREE="$( cd "$FX_REPO" && git status --porcelain && git rev-parse HEAD && git write-tree 2>/dev/null )"
run_real "$FX_REPO" "$PR"
RC25=$RUN_RC
WT="$(expected_wt_path "$FX_REPO")"
wait_for_no_worktree "$FX_REPO" "$WT" || true
POST_TREE="$( cd "$FX_REPO" && git status --porcelain && git rev-parse HEAD && git write-tree 2>/dev/null )"
if [ "$RC25" -eq 0 ] && [ "$PRE_TREE" = "$POST_TREE" ]; then
  ok "READ-ONLY: inline working tree + index + HEAD unchanged by the isolated drain"
else
  no "READ-ONLY violated (rc=$RC25) — pre/post tree differ"
fi
rm -rf "$(dirname "$FX_REPO")"

echo "== 26. (G3/finding#1) metacharacter in repo path: detached-launch wrapper is quote/\$-safe =="
# The repo lives under a parent dir containing a space AND a '$'. The OLD wrapper
# interpolated values into a `bash -c` string with the values inside double quotes —
# a single quote was safe, but a '$' silently expanded inside the inner shell and
# corrupted $WT_PATH (failed cd -> claude never ran in the worktree -> leaked worktree)
# AFTER the marker was written: a silent-drop. The positional-args wrapper is immune.
fresh_git_repo --parent-suffix 'we$ird dir' >/dev/null
DROOT="$(dirname "$(dirname "$FX_REPO")")"   # the mktemp root, for cleanup
run_real "$FX_REPO" "$PR"
RC26=$RUN_RC
WT="$(expected_wt_path "$FX_REPO")"
H="$(pr_hash)"
MARKER_OK=0; [ -f "$FX_REPO/.supervisor/review-dispatch/$H" ] && MARKER_OK=1
# Wait for the detached wrapper's trap to finish FIRST (claude runs before cleanup),
# so the claude log is guaranteed populated before we read it (mirrors case 14 — the
# detached wrapper is async, so checking the log before the wait is a race).
REMOVED_OK=0; wait_for_no_worktree "$FX_REPO" "$WT" && REMOVED_OK=1
# Proof the wrapper survived the metachar path: claude ran from INSIDE the worktree
# whose path contains the space + '$'. With the OLD interpolation this cwd would be
# wrong (the '$' expanded away inside the inner shell), so this grep would miss.
CLAUDE_CWD_OK=0; grep -qF "cwd=$WT" "$FX_CLAUDE_LOG" 2>/dev/null && CLAUDE_CWD_OK=1
if [ "$RC26" -eq 0 ] && [ "$MARKER_OK" -eq 1 ] && [ "$CLAUDE_CWD_OK" -eq 1 ] && [ "$REMOVED_OK" -eq 1 ]; then
  ok "metachar-path: wrapper quote/\$-safe — claude ran in the worktree, marker written, trap cleaned up"
else
  no "metachar-path wrong (rc=$RC26 marker=$MARKER_OK claude_cwd=$CLAUDE_CWD_OK removed=$REMOVED_OK wt=$WT)"
fi
rm -rf "$DROOT"

echo "== 27. (G3/AC2a) fork PR whose head is NOT local: dispatcher fetches refs/pull/<n>/head =="
# Faithful fork sim (unlike case 20, which keeps the fork SHA local): a bare "origin"
# holds the PR head ONLY under refs/pull/42/head (on NO branch); the working repo does
# NOT have that commit. The OLD fetch (`git fetch origin <sha>` / `git fetch origin`)
# cannot retrieve a non-branch ref, so the worktree-add would fail and the AC2a
# review-only-ESCALATED+comment path would be UNREACHABLE. The new
# `git fetch origin refs/pull/<n>/head` makes the head local => worktree creates =>
# runner launches (fork signal threaded) => marker written.
fork_root="$(mktemp -d)"
ORIGIN="$fork_root/origin.git"; git init -q --bare "$ORIGIN"
SEED="$fork_root/seed"; mkdir -p "$SEED"
( cd "$SEED"; git init -q; git config user.email t@t.t; git config user.name t; git config commit.gpgsign false
  printf 'base\n' > f; git add -A; git commit -qm base; git branch -M main
  git remote add origin "$ORIGIN"; git push -q origin main
  printf 'forkhead\n' > f; git commit -qam forkhead
  git push -q origin "HEAD:refs/pull/42/head" )   # PR head as a pull ref ONLY, not a branch
FORK_SHA="$( cd "$SEED" && git rev-parse HEAD )"
FX_REPO="$fork_root/repo"
# --no-local forces the real fetch transport: a LOCAL clone would hardlink the ENTIRE
# object DB (incl. the unreferenced forkhead), defeating the not-local premise. With
# --no-local only main's reachable objects transfer, so FORK_SHA stays absent until the
# dispatcher fetches refs/pull/42/head.
git clone -q --no-local --branch main "$ORIGIN" "$FX_REPO" 2>/dev/null
FX_BIN="$fork_root/bin"; FX_GH_LOG="$fork_root/gh.log"; FX_CLAUDE_LOG="$fork_root/claude.log"
mkdir -p "$FX_BIN" "$FX_REPO/.supervisor"
cat > "$FX_BIN/gh" <<GHEOF
#!/usr/bin/env bash
printf '%s\n' "\$*" >> "$FX_GH_LOG"
[ "\$1" = pr ] && [ "\$2" = view ] && printf '{"headRefOid":"%s","headRefName":"feature/forked","isCrossRepository":true,"baseRefName":"main"}\n' "$FORK_SHA"
exit 0
GHEOF
cat > "$FX_BIN/stub-claude" <<CLEOF
#!/usr/bin/env bash
if [ "\$1" = "--help" ]; then
  printf -- '--permission-mode <mode> (choices: "acceptEdits", "auto", "bypassPermissions", "manual", "dontAsk", "plan")\n'
  printf -- '--allowedTools, --allowed-tools <tools...>\n'
  printf -- '--disallowedTools, --disallowed-tools <tools...>\n'
  exit 0
fi
printf 'cwd=%s args=%s fork=%s holder=%s\n' "\$(pwd)" "\$*" "\${LOOMWRIGHT_PR_IS_FORK:-unset}" "\${LOOMWRIGHT_CLAIM_HOLDER:-unset}" >> "$FX_CLAUDE_LOG"
exit 0
CLEOF
chmod +x "$FX_BIN/gh" "$FX_BIN/stub-claude"
# Sanity: FORK_SHA must NOT be present locally before dispatch (proves the test is real).
PRESENT_BEFORE=1; ( cd "$FX_REPO" && git cat-file -e "${FORK_SHA}^{commit}" 2>/dev/null ) || PRESENT_BEFORE=0
run_real "$FX_REPO" "$PR"
RC27=$RUN_RC
H="$(pr_hash)"
MARKER_OK=0; [ -f "$FX_REPO/.supervisor/review-dispatch/$H" ] && MARKER_OK=1
WT="$(expected_wt_path "$FX_REPO")"
REMOVED_OK=0; wait_for_no_worktree "$FX_REPO" "$WT" && REMOVED_OK=1
RAN_OK=0; grep -qF "cwd=$WT" "$FX_CLAUDE_LOG" 2>/dev/null && RAN_OK=1
if [ "$RC27" -eq 0 ] && [ "$PRESENT_BEFORE" -eq 0 ] && [ "$MARKER_OK" -eq 1 ] && [ "$RAN_OK" -eq 1 ] && [ "$REMOVED_OK" -eq 1 ]; then
  ok "fork-not-local: refs/pull/N/head fetched => worktree created + runner launched (AC2a path reachable)"
else
  no "fork-not-local wrong (rc=$RC27 present_before=$PRESENT_BEFORE marker=$MARKER_OK ran=$RAN_OK removed=$REMOVED_OK)"
fi
rm -rf "$fork_root"

# =============================================================================
# Permission pin + regime probe (red-team-hardening item 01, decisions R1/R2)
# =============================================================================

echo "== 28. DRY_RUN permission pin (AC1): --permission-mode + full --allowedTools + --disallowedTools =="
WD="$(fresh_repo)"
run_dispatch "$WD" "$PR"
LINE="$(printf '%s' "$RUN_OUT" | grep 'DRY_RUN_DISPATCH' || true)"
if [ "$RUN_RC" -eq 0 ] \
   && grep -q -- '--permission-mode dontAsk' < <(printf '%s' "$LINE") \
   && grep -q -- 'Read,Grep,Glob,Task' < <(printf '%s' "$LINE") \
   && grep -q -- 'Bash(git fetch:\*)' < <(printf '%s' "$LINE") \
   && grep -q -- 'Bash(git checkout:\*)' < <(printf '%s' "$LINE") \
   && grep -q -- 'Bash(git add:\*)' < <(printf '%s' "$LINE") \
   && grep -q -- 'Bash(git commit:\*)' < <(printf '%s' "$LINE") \
   && grep -qF -- 'Read,Grep,Glob,Task,Edit(./**),' < <(printf '%s' "$LINE") \
   && grep -qF -- 'Bash(git push origin HEAD:HEAD_REF),' < <(printf '%s' "$LINE") \
   && grep -q -- 'Bash(gh pr view:\*)' < <(printf '%s' "$LINE") \
   && grep -q -- 'Bash(gh pr diff:\*)' < <(printf '%s' "$LINE") \
   && grep -q -- 'Bash(gh pr comment:\*)' < <(printf '%s' "$LINE") \
   && grep -qF -- "Bash(bash $HERE/drain-gh-read.sh *)" < <(printf '%s' "$LINE") \
   && grep -q -- '--disallowedTools WebFetch,WebSearch' < <(printf '%s' "$LINE"); then
  ok "DRY_RUN permission pin: --permission-mode dontAsk + full allowedTools list + disallowedTools present"
else
  no "DRY_RUN permission pin wrong (line='$LINE')"
fi

# 28b. (BLOCKING — F1) the allowlist's SHAPE is checked against what the real CLI
# honours (scripts/fixtures/drain-allowlist-probe.json), not against the string the
# code happens to build. Test 28 used to pin `Bash(gh api repos/*:*)` — a rule the
# runtime treats as matching nothing — so a passing suite proved only that the code
# chose that string. Each assertion below is a probed fact.
echo "== 28b. (BLOCKING) drain allowlist: no merge vector, only rule shapes the CLI honours, every drain script admitted =="
AT28="$(printf '%s' "$LINE" | perl -ne 'print $1 if /--allowedTools (.*?) --disallowedTools /')"
DT28="$(printf '%s' "$LINE" | perl -ne 'print $1 if /--disallowedTools (.*?) --agent /')"
f28=""
[ -n "$AT28" ] || f28="$f28 allowlist-unparsed"
# No raw GitHub API and no merge: `gh api graphql` admits mergePullRequest, `gh api
# repos/...` admits `-X PUT .../merge` (probe: current_list results).
case "$AT28" in *"gh api"*) f28="$f28 raw-gh-api" ;; esac
case "$AT28" in *"gh pr merge"*) f28="$f28 gh-pr-merge" ;; esac
# automate-helpers.sh also holds gate-eval (the merge executor): only escalation-cause.
AT28_LINES="$(printf '%s' "$AT28" | tr ',' '\n')"
grep -vqF 'automate-helpers.sh escalation-cause *)' < <(grep -F 'automate-helpers.sh' <<<"$AT28_LINES") && f28="$f28 automate-helpers-unscoped"
# A `*` before the legacy trailing `:*` is a literal character (probe: previous_list).
grep -Eq '\*.*:\*\)$' <<<"$AT28_LINES" && f28="$f28 literal-star-before-colon-star"
# A rule carrying `${...}` never matches (probe: rule_shape_checks).
case "$AT28" in *'${'*) f28="$f28 unexpanded-variable" ;; esac
# The push entry is exact — no wildcard after HEAD:<ref> (extra refspec / --force).
grep -vqxF 'Bash(git push origin HEAD:HEAD_REF)' < <(grep -F 'git push' <<<"$AT28_LINES") && f28="$f28 push-not-exact"
# Files that would re-point git or re-grant permissions mid-session stay denied.
# Path-scoped file rules must be Edit(<path>): the CLI ignores a path-scoped Write(<path>)
# rule (it warns at startup and matches nothing), while Edit rules cover every file-editing
# tool, Write included (probe: edit_rules_cover_write). A Write(...) deny entry is a fence
# that protects nothing, so none may appear in either list.
for d in 'Edit(./.git)' 'Edit(./.git/**)' 'Edit(./.claude/**)' 'Edit(./.mcp.json)'; do
  case ",$DT28," in *",$d,"*) ;; *) f28="$f28 not-denied:$d" ;; esac
done
case ",$AT28,$DT28," in *",Write("*) f28="$f28 path-scoped-write-rule" ;; esac
# Drift guard: every plugin script the drain prose names must be admitted. A new
# `scripts/<x>.sh` call in review-heal (every skills/review-heal/*.md) / the runner without an allowlist entry
# would be denied at runtime under dontAsk — the same silent breakage as F1.
# Exempt: scripts the prose names but the drain model never runs itself.
#   dispatch-pr-review.sh  — this dispatcher (the drain never re-dispatches itself)
#   worktree-salvage.sh    — run by this dispatcher's teardown trap, not the model
#   pr-postmortem-gather.sh, bump-version.sh — run INSIDE dispatch-pr-postmortem.sh /
#                            release-refold.sh, which are admitted
#   automate-helpers.sh    — admitted per subcommand (checked above)
#   pr-claim.sh            — admitted per subcommand, exactly seven (checked by test 49)
#   classify-risk.sh       — the inline Step 1 trusted-root check; a detached runner skips
#                            Step 1's checkout (this dispatcher already ran the check), and
#                            the driver's own per-round call is a script-internal exec
#   session-isolation-lib.sh — SOURCED by the two dispatchers for their isolation flags; never run
EXEMPT28=" dispatch-pr-review.sh worktree-salvage.sh pr-postmortem-gather.sh bump-version.sh automate-helpers.sh pr-claim.sh classify-risk.sh session-isolation-lib.sh "
for s28 in $(grep -ohE 'scripts/[a-z0-9_-]+\.(sh|py)' "$HERE/../skills/review-heal/"*.md "$HERE/../agents/review-pr.md" | sed 's#scripts/##' | sort -u); do
  case "$EXEMPT28" in *" $s28 "*) continue ;; esac
  case "$AT28" in *"Bash(bash $HERE/$s28 *)"*) ;; *) f28="$f28 script-not-admitted:$s28" ;; esac
done
# ...and the prose must not tell the drain to call raw `gh api` (it would be denied).
grep -nE '^(gh api|  *gh api)' "$HERE/../skills/review-heal/"*.md "$HERE/../agents/review-pr.md" >/dev/null && f28="$f28 prose-raw-gh-api"
if [ -z "$f28" ]; then
  ok "drain allowlist shape: no gh api / gh pr merge, gate-eval unreachable, exact push, no literal-star or \${} rules, .git/.claude denied, every drain script admitted"
else
  no "drain allowlist shape wrong:$f28"
fi
rm -rf "$WD"

echo "== 29. (BLOCKING — Real-path binding) real stubbed launch args= carries the SAME pinned flags, not just the DRY_RUN diagnostic =="
fresh_git_repo >/dev/null
run_real "$FX_REPO" "$PR"
RC29=$RUN_RC
# the launch is detached: wait for the stub's own log line before reading it (the wrapper's synchronous
# process-registry call runs before claude, so the line is never there the instant the dispatcher returns)
wait_for_file_content "$FX_CLAUDE_LOG" "cwd=$(expected_wt_path "$FX_REPO")" 15 || true
ARGS_LINE="$(grep -F "cwd=$(expected_wt_path "$FX_REPO")" "$FX_CLAUDE_LOG" 2>/dev/null || true)"
if [ "$RC29" -eq 0 ] \
   && grep -q -- '--permission-mode dontAsk' < <(printf '%s' "$ARGS_LINE") \
   && grep -q -- 'Read,Grep,Glob,Task' < <(printf '%s' "$ARGS_LINE") \
   && grep -q -- 'Bash(git push origin' < <(printf '%s' "$ARGS_LINE") \
   && grep -qF -- 'Read,Grep,Glob,Task,Edit(./**),' < <(printf '%s' "$ARGS_LINE") \
   && ! grep -qF -- 'Write(' < <(printf '%s' "$ARGS_LINE") \
   && grep -q -- '--disallowedTools WebFetch,WebSearch' < <(printf '%s' "$ARGS_LINE") \
   && grep -qF -- "-p --plugin-dir $PLUGIN_ROOT --setting-sources user --strict-mcp-config --permission-mode" < <(printf '%s' "$ARGS_LINE") \
   && grep -q -- '--agent loomwright:review-pr-runner' < <(printf '%s' "$ARGS_LINE"); then
  ok "real-path binding: captured args= carries --plugin-dir/--permission-mode/--allowedTools/--disallowedTools (not just DRY_RUN_DISPATCH) (args='$ARGS_LINE')"
else
  no "real-path binding wrong — the REAL WRAPPER invocation must carry the pinned flags too (rc=$RC29 args='$ARGS_LINE')"
fi
WT="$(expected_wt_path "$FX_REPO")"; wait_for_no_worktree "$FX_REPO" "$WT" || true
rm -rf "$(dirname "$FX_REPO")"

# permissive_home [mode] — build an isolated HOME with ~/.claude/settings.json
# resolving permissions.defaultMode to [mode] (default "auto" — the
# owner-machine live-evidence value from the requirement; also seeded with
# "acceptEdits" by the PR #248 review finding #1 regression test — acceptEdits
# auto-approves file edits without prompting and must classify permissive the
# same as auto/bypassPermissions). Echoes the HOME path.
permissive_home() {
  local mode="${1:-auto}"
  local h; h="$(mktemp -d)"
  mkdir -p "$h/.claude"
  printf '{"permissions":{"defaultMode":"%s"}}\n' "$mode" > "$h/.claude/settings.json"
  printf '%s' "$h"
}

# malformed_home — an isolated HOME whose ~/.claude/settings.json is invalid
# JSON — the "unreadable" (malformed) fail-CLOSED case. Echoes the HOME path.
malformed_home() {
  local h; h="$(mktemp -d)"
  mkdir -p "$h/.claude"
  printf '{not valid json' > "$h/.claude/settings.json"
  printf '%s' "$h"
}

echo "== 30. regime probe (DRY_RUN): permissive defaultMode + no opt-out => LOOMWRIGHT_PR_IS_FORK=1 + marker regime=permissive_refused =="
WD="$(fresh_repo)"
RUN_HOME="$(permissive_home)"
run_dispatch "$WD" "$PR"
LINE="$(printf '%s' "$RUN_OUT" | grep 'DRY_RUN_DISPATCH' || true)"
MARKER_CONTENT="$(cat "$WD/.supervisor/review-dispatch/$(pr_hash)" 2>/dev/null || true)"
if [ "$RUN_RC" -eq 0 ] \
   && grep -q -- 'LOOMWRIGHT_PR_IS_FORK=1' < <(printf '%s' "$LINE") \
   && grep -q 'regime=permissive_refused' < <(printf '%s' "$MARKER_CONTENT"); then
  ok "regime probe DRY_RUN permissive-refused: LOOMWRIGHT_PR_IS_FORK=1 + marker regime=permissive_refused (line='$LINE')"
else
  no "regime probe DRY_RUN permissive-refused wrong (line='$LINE' marker='$MARKER_CONTENT')"
fi
rm -rf "$WD" "$RUN_HOME"; unset RUN_HOME

echo "== 31. regime probe (DRY_RUN): permissive defaultMode + LOOMWRIGHT_DRAIN_ALLOW_PERMISSIVE=1 opt-out => dispatches normally =="
WD="$(fresh_repo)"
RUN_HOME="$(permissive_home)"
RUN_OUT="$( cd "$WD" && HOME="$RUN_HOME" LOOMWRIGHT_REVIEW_DISPATCH_DRY_RUN=1 LOOMWRIGHT_DRAIN_ALLOW_PERMISSIVE=1 bash "$DISPATCH" "$PR" 2>/dev/null )"
RUN_RC=$?
LINE="$(printf '%s' "$RUN_OUT" | grep 'DRY_RUN_DISPATCH' || true)"
MARKER_CONTENT="$(cat "$WD/.supervisor/review-dispatch/$(pr_hash)" 2>/dev/null || true)"
if [ "$RUN_RC" -eq 0 ] \
   && ! grep -q -- 'LOOMWRIGHT_PR_IS_FORK' < <(printf '%s' "$LINE") \
   && ! grep -q 'permissive_refused' < <(printf '%s' "$MARKER_CONTENT"); then
  ok "regime probe DRY_RUN opt-out: dispatches normally, no forced fork-degrade, marker not permissive_refused (line='$LINE')"
else
  no "regime probe DRY_RUN opt-out wrong (line='$LINE' marker='$MARKER_CONTENT')"
fi
rm -rf "$WD" "$RUN_HOME"; unset RUN_HOME

echo "== 32. regime probe: unreadable (malformed JSON) settings => treated as permissive => refused (fail CLOSED) =="
WD="$(fresh_repo)"
RUN_HOME="$(malformed_home)"
run_dispatch "$WD" "$PR"
LINE="$(printf '%s' "$RUN_OUT" | grep 'DRY_RUN_DISPATCH' || true)"
MARKER_CONTENT="$(cat "$WD/.supervisor/review-dispatch/$(pr_hash)" 2>/dev/null || true)"
if [ "$RUN_RC" -eq 0 ] \
   && grep -q -- 'LOOMWRIGHT_PR_IS_FORK=1' < <(printf '%s' "$LINE") \
   && grep -q 'regime=permissive_refused' < <(printf '%s' "$MARKER_CONTENT"); then
  ok "regime probe malformed-JSON: treated as unreadable => permissive => refused (never assumed safe)"
else
  no "regime probe malformed-JSON wrong (line='$LINE' marker='$MARKER_CONTENT') — unreadable settings must fail CLOSED"
fi
rm -rf "$WD" "$RUN_HOME"; unset RUN_HOME

echo "== 33. regime probe (REAL path): permissive settings propagate LOOMWRIGHT_PR_IS_FORK=1 into the actual launch env =="
fresh_git_repo >/dev/null
RUN_HOME="$(permissive_home)"
run_real "$FX_REPO" "$PR"
RC33=$RUN_RC
WT="$(expected_wt_path "$FX_REPO")"
wait_for_file_content "$FX_CLAUDE_LOG" "cwd=$WT" 15 || true   # detached launch (see case 29)
ARGS_LINE="$(grep -F "cwd=$WT" "$FX_CLAUDE_LOG" 2>/dev/null || true)"
H="$(pr_hash)"
MARKER_CONTENT="$(cat "$FX_REPO/.supervisor/review-dispatch/$H" 2>/dev/null || true)"
if [ "$RC33" -eq 0 ] \
   && grep -q 'fork=1' < <(printf '%s' "$ARGS_LINE") \
   && grep -q 'regime=permissive_refused' < <(printf '%s' "$MARKER_CONTENT"); then
  ok "regime probe REAL permissive-refused: launched env carries fork=1, marker regime=permissive_refused"
else
  no "regime probe REAL permissive-refused wrong (rc=$RC33 args='$ARGS_LINE' marker='$MARKER_CONTENT')"
fi
wait_for_no_worktree "$FX_REPO" "$WT" || true
rm -rf "$(dirname "$FX_REPO")" "$RUN_HOME"; unset RUN_HOME

echo "== 34. (AC — PERMISSION_REGIME_UNPINNABLE) claude build whose --help lacks --permission-mode => exit 0, NO marker, no real launch =="
fresh_git_repo >/dev/null
# Overwrite stub-claude so --help answers WITHOUT --permission-mode/dontAsk — simulates
# an incompatible/older claude build. The dispatcher must refuse rather than guess.
cat > "$FX_BIN/stub-claude" <<'CLEOF'
#!/usr/bin/env bash
if [ "$1" = "--help" ]; then
  printf -- '--some-other-flag <x>\n'
  exit 0
fi
printf 'cwd=%s args=%s\n' "$(pwd)" "$*" >> "$FX_CLAUDE_LOG_PATH"
exit 0
CLEOF
# Substitute the log path (avoids re-deriving the CLEOF-quoting dance above).
sed -i.bak "s#FX_CLAUDE_LOG_PATH#$FX_CLAUDE_LOG#" "$FX_BIN/stub-claude" && rm -f "$FX_BIN/stub-claude.bak"
chmod +x "$FX_BIN/stub-claude"
run_real "$FX_REPO" "$PR"
RC34=$RUN_RC
H="$(pr_hash)"
NO_MARKER=0; [ ! -e "$FX_REPO/.supervisor/review-dispatch/$H" ] && NO_MARKER=1
NO_LOCK=0; [ ! -d "$FX_REPO/.supervisor/review-dispatch/$H.lock" ] && NO_LOCK=1
NO_REAL_LAUNCH=0; [ ! -s "$FX_CLAUDE_LOG" ] && NO_REAL_LAUNCH=1
if [ "$RC34" -eq 0 ] && [ "$NO_MARKER" -eq 1 ] && [ "$NO_LOCK" -eq 1 ] && [ "$NO_REAL_LAUNCH" -eq 1 ]; then
  ok "PERMISSION_REGIME_UNPINNABLE: exit 0, no marker, no lock, no real launch (probe ran, refused to dispatch)"
else
  no "PERMISSION_REGIME_UNPINNABLE wrong (rc=$RC34 no_marker=$NO_MARKER no_lock=$NO_LOCK no_real_launch=$NO_REAL_LAUNCH)"
fi
rm -rf "$(dirname "$FX_REPO")"

echo "== 35. MUTATION CONTROL: deleting the regime-probe guard flips BOTH the DRY_RUN and REAL permissive-refused assertions =="
MUT="$(plugin_copy_dir)/dispatch-mutant.sh"   # under a plugin root, or step ②c refuses the real-path half before the guard
plugin_link_siblings "$(dirname "$MUT")"
# Neutralize the ONE condition that gates REGIME_REFUSED — force it permanently
# false, so a permissive/unreadable regime is never refused regardless of input.
sed 's/if \[ "\$PERMISSIVE" -eq 1 \]/if [ "0" -eq 1 ]/' "$DISPATCH" > "$MUT"
chmod +x "$MUT"
if cmp -s "$MUT" "$DISPATCH"; then
  no "mutation control: could not build the mutant — the guard line was not found, control inconclusive"
else
  # DRY_RUN half.
  WD="$(fresh_repo)"
  RUN_HOME="$(permissive_home)"
  MUT_OUT="$( cd "$WD" && HOME="$RUN_HOME" LOOMWRIGHT_REVIEW_DISPATCH_DRY_RUN=1 bash "$MUT" "$PR" 2>/dev/null )"
  MUT_LINE="$(printf '%s' "$MUT_OUT" | grep 'DRY_RUN_DISPATCH' || true)"
  DRY_FLIPPED=0
  grep -q -- 'LOOMWRIGHT_PR_IS_FORK' < <(printf '%s' "$MUT_LINE") || DRY_FLIPPED=1
  rm -rf "$WD"
  # Real-path half.
  fresh_git_repo >/dev/null
  ( cd "$FX_REPO" && PATH="$FX_BIN:$PATH" HOME="$RUN_HOME" LOOMWRIGHT_CLAUDE_BIN="$FX_BIN/stub-claude" bash "$MUT" "$PR" >/dev/null 2>&1 )
  WT="$(expected_wt_path "$FX_REPO")"
  wait_for_no_worktree "$FX_REPO" "$WT" || true
  H="$(pr_hash)"
  REAL_MARKER="$(cat "$FX_REPO/.supervisor/review-dispatch/$H" 2>/dev/null || true)"
  REAL_FLIPPED=0
  # flipped needs a marker that EXISTS (the mutant really dispatched) and lacks the refusal —
  # an absent marker means an earlier guard stopped the run, which proves nothing about this one
  [ -n "$REAL_MARKER" ] && ! grep -q 'permissive_refused' < <(printf '%s' "$REAL_MARKER") && REAL_FLIPPED=1
  rm -rf "$(dirname "$FX_REPO")" "$RUN_HOME"
  if [ "$DRY_FLIPPED" -eq 1 ] && [ "$REAL_FLIPPED" -eq 1 ]; then
    ok "mutation control: removing the regime-probe guard flips BOTH dry-run and real-path permissive-refused to non-refused — the guard is load-bearing"
  else
    no "mutation control: mutant still refused (dry_flipped=$DRY_FLIPPED real_flipped=$REAL_FLIPPED) — the guard may be vacuous or the mutant missed it"
  fi
fi
rm -rf "$(dirname "$MUT")"
unset RUN_HOME

echo "== 36. regime probe (DRY_RUN): acceptEdits defaultMode => LOOMWRIGHT_PR_IS_FORK=1 + marker regime=permissive_refused (PR #248 finding #1) =="
WD="$(fresh_repo)"
RUN_HOME="$(permissive_home acceptEdits)"
run_dispatch "$WD" "$PR"
LINE="$(printf '%s' "$RUN_OUT" | grep 'DRY_RUN_DISPATCH' || true)"
MARKER_CONTENT="$(cat "$WD/.supervisor/review-dispatch/$(pr_hash)" 2>/dev/null || true)"
if [ "$RUN_RC" -eq 0 ] \
   && grep -q -- 'LOOMWRIGHT_PR_IS_FORK=1' < <(printf '%s' "$LINE") \
   && grep -q 'regime=permissive_refused' < <(printf '%s' "$MARKER_CONTENT"); then
  ok "regime probe DRY_RUN acceptEdits-refused: LOOMWRIGHT_PR_IS_FORK=1 + marker regime=permissive_refused (line='$LINE')"
else
  no "regime probe DRY_RUN acceptEdits-refused wrong — acceptEdits must be treated as permissive, not fallen-through (line='$LINE' marker='$MARKER_CONTENT')"
fi
rm -rf "$WD" "$RUN_HOME"; unset RUN_HOME

echo "== 37. (death detection) real launch with NO REVIEW_HEAL_RESULT => .died marker (ts/pr_url/exit_code/last_log_line/attempt), DRAIN_DIED in log, marker still exists =="
fresh_git_repo >/dev/null
stub_claude_no_result "$FX_BIN"
run_real "$FX_REPO" "$PR"
RC37=$RUN_RC
WT="$(expected_wt_path "$FX_REPO")"
H="$(pr_hash)"
LOCK="$FX_REPO/.supervisor/review-dispatch/$H.lock"
wait_for_teardown "$FX_REPO" "$WT" "$LOCK"; TD37=$?
DIED="$FX_REPO/.supervisor/review-dispatch/$H.died"
D_TS="$(awk -F'\t' '$1=="ts"{print $2; exit}' "$DIED" 2>/dev/null || true)"
D_PR="$(awk -F'\t' '$1=="pr_url"{print $2; exit}' "$DIED" 2>/dev/null || true)"
D_EC="$(awk -F'\t' '$1=="exit_code"{print $2; exit}' "$DIED" 2>/dev/null || true)"
D_LAST="$(awk -F'\t' '$1=="last_log_line"{print $2; exit}' "$DIED" 2>/dev/null || true)"
D_ATT="$(awk -F'\t' '$1=="attempt"{print $2; exit}' "$DIED" 2>/dev/null || true)"
HDR="$(cat "$FX_REPO"/.supervisor/logs/review-pr-dispatch-*.log 2>/dev/null || true)"
DRAIN_DIED_OK=0; grep -q '^DRAIN_DIED' < <(printf '%s' "$HDR") && DRAIN_DIED_OK=1
MARKER_STILL_THERE=0; [ -f "$FX_REPO/.supervisor/review-dispatch/$H" ] && MARKER_STILL_THERE=1
if [ "$RC37" -eq 0 ] && [ "$TD37" -eq 0 ] && [ -f "$DIED" ] && [ -n "$D_TS" ] && [ "$D_PR" = "$PR" ] \
   && [ -n "$D_EC" ] && [ -n "$D_LAST" ] && [ "$D_ATT" = "1" ] \
   && [ "$DRAIN_DIED_OK" -eq 1 ] && [ "$MARKER_STILL_THERE" -eq 1 ]; then
  ok "death detection: .died written with all 4 fields + attempt=1, DRAIN_DIED in log, durable marker untouched"
else
  no "death detection wrong (rc=$RC37 teardown=$TD37 died_exists=$([ -f "$DIED" ] && echo 1 || echo 0) ts='$D_TS' pr='$D_PR' ec='$D_EC' last='$D_LAST' attempt='$D_ATT' drain_died=$DRAIN_DIED_OK marker=$MARKER_STILL_THERE)"
fi
rm -rf "$(dirname "$FX_REPO")"

echo "== 38. (death detection) real launch that DOES print REVIEW_HEAL_RESULT => NO .died marker written =="
fresh_git_repo >/dev/null
run_real "$FX_REPO" "$PR"
RC38=$RUN_RC
WT="$(expected_wt_path "$FX_REPO")"
H="$(pr_hash)"
LOCK="$FX_REPO/.supervisor/review-dispatch/$H.lock"
wait_for_teardown "$FX_REPO" "$WT" "$LOCK"; TD38=$?
DIED="$FX_REPO/.supervisor/review-dispatch/$H.died"
if [ "$RC38" -eq 0 ] && [ "$TD38" -eq 0 ] && [ ! -e "$DIED" ]; then
  ok "no .died marker written when the runner produced a real REVIEW_HEAL_RESULT"
else
  no "unexpected .died marker for a completed drain, or the trap never finished (rc=$RC38 teardown=$TD38 died_exists=$([ -e "$DIED" ] && echo 1 || echo 0))"
fi
rm -rf "$(dirname "$FX_REPO")"

echo "== 39/40/41. (bounded re-dispatch) exactly ONE automatic re-dispatch after a death; a SECOND death writes attempt=2; a THIRD dispatch is refused (bounded, never unbounded) =="
fresh_git_repo >/dev/null
stub_claude_no_result "$FX_BIN"
H="$(pr_hash)"
DIED="$FX_REPO/.supervisor/review-dispatch/$H.died"
WT="$(expected_wt_path "$FX_REPO")"
LOCK="$FX_REPO/.supervisor/review-dispatch/$H.lock"

# Attempt 1: dispatch dies -> .died written with attempt=1 (first death, default).
run_real "$FX_REPO" "$PR"; RC_A1=$RUN_RC
wait_for_teardown "$FX_REPO" "$WT" "$LOCK"; TD_A1=$?
ATTEMPT1="$(awk -F'\t' '$1=="attempt"{print $2; exit}' "$DIED" 2>/dev/null || true)"
CALLS_AFTER_1="$(wc -l < "$FX_CLAUDE_LOG" 2>/dev/null | tr -d ' ' || echo 0)"

# Attempt 2 (the ONE automatic re-dispatch, since marker+died-attempt=1 count as
# "not dispatched"): dies again -> .died OVERWRITTEN with attempt=2.
run_real "$FX_REPO" "$PR"; RC_A2=$RUN_RC
wait_for_teardown "$FX_REPO" "$WT" "$LOCK"; TD_A2=$?
ATTEMPT2="$(awk -F'\t' '$1=="attempt"{print $2; exit}' "$DIED" 2>/dev/null || true)"
CALLS_AFTER_2="$(wc -l < "$FX_CLAUDE_LOG" 2>/dev/null | tr -d ' ' || echo 0)"

# Attempt 3: marker + died-attempt=2 now count as GENUINELY dispatched/exhausted
# -> refused, NO third claude launch (bounded, never unbounded).
run_real "$FX_REPO" "$PR"; RC_A3=$RUN_RC
CALLS_AFTER_3="$(wc -l < "$FX_CLAUDE_LOG" 2>/dev/null | tr -d ' ' || echo 0)"

if [ "$RC_A1" -eq 0 ] && [ "$RC_A2" -eq 0 ] && [ "$RC_A3" -eq 0 ] && [ "$TD_A1" -eq 0 ] && [ "$TD_A2" -eq 0 ] \
   && [ "$ATTEMPT1" = "1" ] && [ "$ATTEMPT2" = "2" ] \
   && [ "$CALLS_AFTER_2" -gt "$CALLS_AFTER_1" ] \
   && [ "$CALLS_AFTER_3" -eq "$CALLS_AFTER_2" ]; then
  ok "bounded re-dispatch: 1st death attempt=1, exactly ONE automatic re-dispatch ran (2nd death attempt=2), 3rd dispatch refused (no 3rd launch) — bounded, never unbounded"
else
  no "bounded re-dispatch wrong (rc1=$RC_A1 rc2=$RC_A2 rc3=$RC_A3 teardown1=$TD_A1 teardown2=$TD_A2 attempt1='$ATTEMPT1' attempt2='$ATTEMPT2' calls1=$CALLS_AFTER_1 calls2=$CALLS_AFTER_2 calls3=$CALLS_AFTER_3)"
fi
rm -rf "$(dirname "$FX_REPO")"

echo "== 42. MUTATION CONTROL (BLOCKING): deleting the trap's REVIEW_HEAL_RESULT grep => the .died-marker assertion for the no-result case now FAILS =="
MUT42="$(plugin_copy_dir)/dispatch-mutant-death.sh"   # under a plugin root, or step ②c refuses before the trap exists
plugin_link_siblings "$(dirname "$MUT42")"
# Neutralize the ONE condition that gates death-detection: force the trap to
# ALWAYS take the "a result was produced" branch, regardless of what (if
# anything) the runner ever printed to $_log. If death detection is genuinely
# driven by this grep (not merely asserted in a comment), the mutant must
# NEVER write a .died marker even for the no-result stub — proving the
# .died-marker assertion in case 37 above is load-bearing, not vacuous.
sed 's#grep -q "REVIEW_HEAL_RESULT" "$_log" 2>/dev/null#true#' "$DISPATCH" > "$MUT42"
chmod +x "$MUT42"
if cmp -s "$MUT42" "$DISPATCH"; then
  no "MUTATION CONTROL (BLOCKING): could not build the mutant — the trap grep line was not found, control inconclusive"
elif ! bash -n "$MUT42" 2>/dev/null; then
  no "MUTATION CONTROL (BLOCKING): the mutant does not parse — cannot discriminate anything"
else
  fresh_git_repo >/dev/null
  stub_claude_no_result "$FX_BIN"
  H="$(pr_hash)"
  DIED="$FX_REPO/.supervisor/review-dispatch/$H.died"
  WT="$(expected_wt_path "$FX_REPO")"
  LOCK="$FX_REPO/.supervisor/review-dispatch/$H.lock"
  ( cd "$FX_REPO" && PATH="$FX_BIN:$PATH" HOME="$FX_REPO/.fakehome" \
      LOOMWRIGHT_CLAUDE_BIN="$FX_BIN/stub-claude" bash "$MUT42" "$PR" >/dev/null 2>&1 )
  wait_for_teardown "$FX_REPO" "$WT" "$LOCK"; TD42=$?
  if [ "$TD42" -ne 0 ]; then
    no "MUTATION CONTROL (BLOCKING): the mutant's trap never finished within the teardown budget — an absent .died proves nothing, control inconclusive"
  elif ! grep -qF "cwd=$WT" "$FX_CLAUDE_LOG" 2>/dev/null; then
    no "MUTATION CONTROL (BLOCKING): the mutant never launched the runner (an earlier guard stopped it) — an absent .died proves nothing, control inconclusive"
  elif [ ! -e "$DIED" ]; then
    ok "MUTATION CONTROL (BLOCKING) CONFIRMED: with the trap grep neutralized, the no-result case no longer writes .died (assertion 37 flips to FAIL against the mutant) — death detection IS driven by that grep, not merely asserted"
  else
    no "MUTATION CONTROL (BLOCKING) REFUTED: the mutant STILL wrote a .died marker for the no-result case — death detection may not actually be driven by the grep (or the mutation did not take effect at runtime)"
  fi
  rm -rf "$(dirname "$FX_REPO")"
fi
rm -rf "$(dirname "$MUT42")"

echo "== 43. (guard pre-arm, six-phase-loop-gaps/02) DRY_RUN names the guard uuid TWICE: --session-id flag + a DRY_RUN_GUARD_ARM line, same value =="
WD="$(fresh_repo)"
run_dispatch "$WD" "$PR"
SID_FLAG="$(printf '%s' "$RUN_OUT" | grep -o -- '--session-id [^ ]*' | head -1 | awk '{print $2}')"
SID_GUARD_LINE="$(printf '%s' "$RUN_OUT" | grep '^DRY_RUN_GUARD_ARM:' | awk '{print $2}')"
if [ -n "$SID_FLAG" ] && [ "$SID_FLAG" = "$SID_GUARD_LINE" ]; then
  ok "DRY_RUN names the guard uuid twice, identically (--session-id $SID_FLAG == DRY_RUN_GUARD_ARM $SID_GUARD_LINE)"
else
  no "DRY_RUN guard-uuid mismatch (--session-id='$SID_FLAG' DRY_RUN_GUARD_ARM='$SID_GUARD_LINE')"
fi
rm -rf "$WD"

echo "== 44. (guard pre-arm) real launch: <worktree>/.supervisor/guard/<uuid>.json exists BEFORE the launch, named by the SAME uuid passed via --session-id =="
fresh_git_repo >/dev/null
# A slow stub (captures args, sleeps briefly before exiting) gives this test a
# reliable window to inspect the sibling worktree BEFORE the trap's teardown
# removes it — the guard marker lives inside the worktree and is gone once
# teardown completes, unlike the durable `.supervisor/review-dispatch/` marker.
cat > "$FX_BIN/stub-claude" <<CLEOF
#!/usr/bin/env bash
if [ "\$1" = "--help" ]; then
  printf -- '--permission-mode <mode> (choices: "acceptEdits", "auto", "bypassPermissions", "manual", "dontAsk", "plan")\n'
  printf -- '--allowedTools, --allowed-tools <tools...>\n'
  printf -- '--disallowedTools, --disallowed-tools <tools...>\n'
  exit 0
fi
printf 'cwd=%s args=%s\n' "\$(pwd)" "\$*" >> "$FX_CLAUDE_LOG"
sleep 1.5
printf 'REVIEW_HEAL_RESULT\n'
exit 0
CLEOF
chmod +x "$FX_BIN/stub-claude"
run_real "$FX_REPO" "$PR"
WT="$(expected_wt_path "$FX_REPO")"
GUARD_SID=""
GUARD_FILE_FOUND=0
for _i in $(seq 1 20); do
  if [ -d "$WT/.supervisor/guard" ]; then
    GUARD_SID="$(ls "$WT/.supervisor/guard" 2>/dev/null | sed 's/\.json$//' | head -1)"
    [ -n "$GUARD_SID" ] && [ -f "$WT/.supervisor/guard/$GUARD_SID.json" ] && GUARD_FILE_FOUND=1 && break
  fi
  sleep 0.1
done
wait_for_file_content "$FX_CLAUDE_LOG" "--session-id" 15 || true   # detached launch (see case 29)
CAPTURED_ARGS="$(cat "$FX_CLAUDE_LOG" 2>/dev/null || true)"
ARG_SID="$(printf '%s' "$CAPTURED_ARGS" | grep -o -- '--session-id [^ ]*' | head -1 | awk '{print $2}')"
H="$(pr_hash)"
LOCK="$FX_REPO/.supervisor/review-dispatch/$H.lock"
wait_for_teardown "$FX_REPO" "$WT" "$LOCK" || true
if [ "$GUARD_FILE_FOUND" -eq 1 ] && [ -n "$ARG_SID" ] && [ "$GUARD_SID" = "$ARG_SID" ]; then
  ok "real launch: guard marker <worktree>/.supervisor/guard/$GUARD_SID.json existed pre-teardown, matches --session-id $ARG_SID passed to claude"
else
  no "real launch guard pre-arm wrong (guard_sid='$GUARD_SID' found=$GUARD_FILE_FOUND arg_sid='$ARG_SID' args='$CAPTURED_ARGS')"
fi
rm -rf "$(dirname "$FX_REPO")"

echo "== 45. (af/39e AC12/AC16) real launch => ONE drain entry for the detached wrapper's pid; an unwritable registry still launches; mutation control =="
# drain_reg_run <dispatcher> <registry dir> — a fresh G2 fixture, a real launch through <dispatcher> with a stub
# claude that also records its parent pid (the wrapper runs claude as a child, so that IS the wrapper's `$$`),
# then waits for teardown. Sets DR_RC DR_OUT DR_PPID DR_SID DR_TOP.
drain_reg_run() {
  local disp="$1" reg="$2" wt lock h
  fresh_git_repo >/dev/null
  cat > "$FX_BIN/stub-claude" <<CLEOF
#!/usr/bin/env bash
if [ "\$1" = "--help" ]; then
  printf -- '--permission-mode <mode> (choices: "acceptEdits", "auto", "bypassPermissions", "manual", "dontAsk", "plan")\n'
  printf -- '--allowedTools, --allowed-tools <tools...>\n'
  printf -- '--disallowedTools, --disallowed-tools <tools...>\n'
  exit 0
fi
printf 'ppid=%s args=%s\n' "\$PPID" "\$*" >> "$FX_CLAUDE_LOG"
printf '## REVIEW_HEAL_RESULT\n- schema_version: 1\n- decision: PASS\n'
exit 0
CLEOF
  chmod +x "$FX_BIN/stub-claude"
  DR_OUT="$( cd "$FX_REPO" && unset LOOMWRIGHT_PROC_MAX_S_DRAIN && PATH="$FX_BIN:$PATH" HOME="$FX_REPO/.fakehome" \
      LOOMWRIGHT_CLAUDE_BIN="$FX_BIN/stub-claude" LOOMWRIGHT_PROC_REGISTRY_DIR="$reg" bash "$disp" "$PR" 2>/dev/null )"
  DR_RC=$?
  wt="$(expected_wt_path "$FX_REPO")"; h="$(pr_hash)"; lock="$FX_REPO/.supervisor/review-dispatch/$h.lock"
  wait_for_teardown "$FX_REPO" "$wt" "$lock" || true
  DR_PPID="$(sed -n 's/^ppid=\([0-9]*\) .*/\1/p' "$FX_CLAUDE_LOG" 2>/dev/null | head -1)"
  DR_SID="$(grep -o -- '--session-id [^ ]*' "$FX_CLAUDE_LOG" 2>/dev/null | head -1 | awk '{print $2}')"
  DR_TOP="$( cd "$FX_REPO" && git rev-parse --show-toplevel 2>/dev/null )"
}
drain_entries() { { cat "$1"/*.json 2>/dev/null || true; } | jq -c -s '[.[] | select(.kind == "drain")]' 2>/dev/null || echo '[]'; }
# the wrapper's own entries (no owner_pid); its runner session's entry carries owner_pid = the wrapper (case 47)
wrapper_entries() { drain_entries "$1" | jq -c '[.[] | select(.owner_pid == null)]' 2>/dev/null || echo '[]'; }
REG45="$(mktemp -d)/procs"
drain_reg_run "$DISPATCH" "$REG45"
E45="$(wrapper_entries "$REG45")"
BAD45="$(jq -r --arg p "${DR_PPID:-0}" --arg top "$DR_TOP" --arg sid "$DR_SID" --arg pr "$PR" '
  if length != 1 then "\(length) drain entries (want 1)" else .[0] | [
    (if (.pid | tostring) != $p then "pid \(.pid) is not the wrapper pid \($p)" else empty end),
    (if .repo != $top then "repo \(.repo) (want \($top))" else empty end),
    (if .max_lifetime_s != 14400 then "max_lifetime_s \(.max_lifetime_s) (want the 4h default 14400)" else empty end),
    (if ((.stop_hint // "") | contains("kill -TERM \($p)")) | not then "stop_hint \(.stop_hint)" else empty end),
    (if .session_id != $sid then "session_id \(.session_id) (want the runner session \($sid))" else empty end),
    (if ((.purpose // "") | contains($pr)) | not then "purpose \(.purpose)" else empty end)
  ] | join("; ") end' <<<"$E45" 2>/dev/null)" || BAD45="unreadable entries: $E45"
if [ "$DR_RC" -eq 0 ] && [ -n "$DR_PPID" ] && [ -z "$BAD45" ]; then
  ok "real launch registered ONE drain entry: pid = the wrapper ($DR_PPID), repo, runner session id, stop hint, 4h default cap"
else
  no "drain registration wrong (rc=$DR_RC ppid='$DR_PPID': $BAD45)"
fi
OUT45_OK="$DR_OUT"
rm -rf "$(dirname "$FX_REPO")"
# AC16: the registry dir is a regular file (unwritable) — the drain still launches, exit and stdout unchanged
: > "$(dirname "$REG45")/not-a-dir"
drain_reg_run "$DISPATCH" "$(dirname "$REG45")/not-a-dir"
M45=0; [ -f "$FX_REPO/.supervisor/review-dispatch/$(pr_hash)" ] && M45=1
if [ "$DR_RC" -eq 0 ] && [ "$DR_OUT" = "$OUT45_OK" ] && [ -n "$DR_PPID" ] && [ "$M45" -eq 1 ]; then
  ok "unwritable registry: the drain still launched (claude ran, marker written), exit 0, stdout unchanged"
else
  no "unwritable registry changed the launch (rc=$DR_RC ran_ppid='$DR_PPID' marker=$M45 out='$DR_OUT' vs '$OUT45_OK')"
fi
rm -rf "$(dirname "$FX_REPO")"
# mutation control (AC16): a scripts/ dir whose dispatch-pr-review.sh lacks its ONE registration call line (the
# `_dreg` helper's; gated: the line occurs once in the file, the copy non-empty, differing, bash -n) ⇒ the launch
# still runs but registers nothing — neither the wrapper entry nor its runner session's
MUTD45="$(plugin_copy_dir)"
_ln=(); for e in "$HERE"/*; do [ "${e##*/}" = dispatch-pr-review.sh ] || _ln+=("$e"); done; [ "${#_ln[@]}" -eq 0 ] || ln -s "${_ln[@]}" "$MUTD45/"
C45="$(grep -c '"$_reg" register' "$DISPATCH")"
grep -v '"$_reg" register' "$DISPATCH" > "$MUTD45/dispatch-pr-review.sh"
if [ "$C45" != 1 ] || [ ! -s "$MUTD45/dispatch-pr-review.sh" ] || cmp -s "$DISPATCH" "$MUTD45/dispatch-pr-review.sh" \
   || ! bash -n "$MUTD45/dispatch-pr-review.sh" 2>/dev/null; then
  no "drain-registration mutant not built (registration lines=$C45)"
else
  REGM45="$(dirname "$REG45")/procs-mut"
  drain_reg_run "$MUTD45/dispatch-pr-review.sh" "$REGM45"
  if [ -n "$DR_PPID" ] && [ "$(drain_entries "$REGM45" | jq 'length' 2>/dev/null)" = 0 ]; then
    ok "MUTATION: the one registration line deleted ⇒ the launch ran but no drain entry at all, wrapper or session (the registration assertion goes red)"
  else
    no "MUTATION did not discriminate (ran_ppid='$DR_PPID' entries=$(drain_entries "$REGM45"))"
  fi
  rm -rf "$(dirname "$FX_REPO")"
fi
rm -rf "$MUTD45" "$(dirname "$REG45")"

echo "== 46. (af/39e review) reaping the drain entry stops the runner BEFORE teardown; mutation control =="
# The registered pid is the WRAPPER (a WRAPPER KIND, proc-registry.sh header): `reap --apply` TERMs it, the
# wrapper must pass the TERM on to its background runner and wait for it, so trap_cleanup (salvage, worktree
# removal, lock release) runs only once the runner is gone. The stub runner records, when it exits, whether its
# worktree and the lock still existed — `present` proves teardown waited for it.
# drain_reap_run <dispatcher> — sets DQ_PID (stub runner pid) DQ_OUT (reap output) DQ_EXIT (stub's exit line)
# DQ_WT DQ_LOCK DQ_MARKER DQ_REG
drain_overdue() { [ "$(LOOMWRIGHT_PROC_REGISTRY_DIR="$1" bash "$HERE/proc-registry.sh" list | awk -F'\t' '$2 == "drain" && $5 != "overdue" { n++ } $2 == "drain" { m++ } END { print (m > 0 && n == 0) ? "overdue" : "no" }')" = overdue ]; }
# dq_kill — stop a leftover stub runner (and its sleep) after an assertion; a no-op when it is gone
dq_kill() { [ -n "$DQ_PID" ] || return 0; pkill -KILL -P "$DQ_PID" 2>/dev/null; kill -KILL "$DQ_PID" 2>/dev/null; return 0; }
drain_reap_run() {
  local disp="$1" wt lock
  fresh_git_repo >/dev/null
  wt="$(expected_wt_path "$FX_REPO")"; lock="$FX_REPO/.supervisor/review-dispatch/$(pr_hash).lock"
  DQ_WT="$wt"; DQ_LOCK="$lock"; DQ_MARKER="$FX_REPO/.supervisor/review-dispatch/$(pr_hash)"; DQ_TD=1
  DQ_REG="$(dirname "$FX_REPO")/procs"; DQ_PID=""; DQ_OUT=""; DQ_EXIT=""
  cat > "$FX_BIN/stub-claude" <<CLEOF
#!/usr/bin/env bash
if [ "\$1" = "--help" ]; then
  printf -- '--permission-mode <mode> (choices: "acceptEdits", "auto", "bypassPermissions", "manual", "dontAsk", "plan")\n'
  printf -- '--allowedTools, --allowed-tools <tools...>\n'
  printf -- '--disallowedTools, --disallowed-tools <tools...>\n'
  exit 0
fi
printf '%s\n' "\$\$" > "$FX_REPO.stub.pid"
on_term() {
  kill "\$c" 2>/dev/null
  sleep 0.5   # fixed-sleep-ok: a simulated graceful shutdown, not a wait — teardown must not start under it
  printf 'exit wt=%s lock=%s\n' "\$([ -d "$wt" ] && echo present || echo gone)" "\$([ -d "$lock" ] && echo present || echo gone)" >> "$FX_CLAUDE_LOG"
  exit 0
}
trap on_term TERM
sleep 30 & c=\$!   # fixed-sleep-ok: the runner's long-lived body, ended by its TERM handler
wait "\$c"
CLEOF
  chmod +x "$FX_BIN/stub-claude"
  ( cd "$FX_REPO" && PATH="$FX_BIN:$PATH" HOME="$FX_REPO/.fakehome" LOOMWRIGHT_PROC_MAX_S_DRAIN=1 \
      LOOMWRIGHT_CLAUDE_BIN="$FX_BIN/stub-claude" LOOMWRIGHT_PROC_REGISTRY_DIR="$DQ_REG" bash "$disp" "$PR" >/dev/null 2>&1 )
  wait_for_cmd 15 test -s "$FX_REPO.stub.pid" && DQ_PID="$(cat "$FX_REPO.stub.pid")"
  [ -n "$DQ_PID" ] || return 0
  WAIT_LIB_WHAT="the drain entry to read overdue" wait_for_cmd 15 drain_overdue "$DQ_REG"
  DQ_OUT="$(LOOMWRIGHT_PROC_REGISTRY_DIR="$DQ_REG" bash "$HERE/proc-registry.sh" reap --apply 2>/dev/null)"
  wait_for_pid_gone "$DQ_PID" 10 || true
  wait_for_teardown "$FX_REPO" "$wt" "$lock"; DQ_TD=$?   # 1 on timeout: a .died read below must fail on it
  DQ_EXIT="$(grep '^exit wt=' "$FX_CLAUDE_LOG" 2>/dev/null | head -1)"
}
drain_reap_run "$DISPATCH"
DQ_ALIVE=0; [ -n "$DQ_PID" ] && kill -0 "$DQ_PID" 2>/dev/null && DQ_ALIVE=1
if [ -n "$DQ_PID" ] && [ "$DQ_TD" -eq 0 ] && [ "$DQ_ALIVE" -eq 0 ] && [ "$DQ_EXIT" = "exit wt=present lock=present" ] \
   && [ ! -d "$DQ_LOCK" ] && [ ! -d "$DQ_WT" ] && [ -f "$DQ_MARKER.died" ] \
   && [ "$(drain_entries "$DQ_REG" | jq 'length' 2>/dev/null)" = 0 ] && grep -q 'stopped (TERM' <<<"$DQ_OUT"; then
  ok "reap --apply of the drain entry: the runner got the TERM and exited while worktree + lock still existed; teardown then completed (.died recorded, entry removed)"
else
  no "drain reap orphaned or raced the runner (pid='$DQ_PID' teardown=$DQ_TD alive=$DQ_ALIVE exit_line='$DQ_EXIT' lock_left=$([ -d "$DQ_LOCK" ] && echo y || echo n) wt_left=$([ -d "$DQ_WT" ] && echo y || echo n) died=$([ -f "$DQ_MARKER.died" ] && echo y || echo n) reap='$DQ_OUT')"
fi
dq_kill
rm -rf "$(dirname "$FX_REPO")"
# mutation control: WRAPPER without its TERM pass-on (`trap _fwd TERM INT HUP` deleted; gated: exactly one such
# line, the copy non-empty, differing, bash -n) ⇒ the reap kills the wrapper alone and the runner is orphaned
MUTD46="$(plugin_copy_dir)"
_ln=(); for e in "$HERE"/*; do [ "${e##*/}" = dispatch-pr-review.sh ] || _ln+=("$e"); done; [ "${#_ln[@]}" -eq 0 ] || ln -s "${_ln[@]}" "$MUTD46/"
C46="$(grep -c '^trap _fwd TERM INT HUP$' "$DISPATCH")"
grep -v '^trap _fwd TERM INT HUP$' "$DISPATCH" > "$MUTD46/dispatch-pr-review.sh"
if [ "$C46" != 1 ] || [ ! -s "$MUTD46/dispatch-pr-review.sh" ] || cmp -s "$DISPATCH" "$MUTD46/dispatch-pr-review.sh" \
   || ! bash -n "$MUTD46/dispatch-pr-review.sh" 2>/dev/null; then
  no "drain TERM-forward mutant not built (trap lines=$C46)"
else
  drain_reap_run "$MUTD46/dispatch-pr-review.sh"
  DQ_ALIVE=0; [ -n "$DQ_PID" ] && kill -0 "$DQ_PID" 2>/dev/null && DQ_ALIVE=1
  if [ -n "$DQ_PID" ] && { [ "$DQ_ALIVE" -eq 1 ] || [ "$DQ_EXIT" != "exit wt=present lock=present" ]; }; then
    ok "MUTATION: the TERM pass-on deleted ⇒ the reaped wrapper tears down under its live runner (the leg goes red)"
  else
    no "MUTATION did not discriminate (pid='$DQ_PID' alive=$DQ_ALIVE exit_line='$DQ_EXIT')"
  fi
  dq_kill
  rm -rf "$(dirname "$FX_REPO")"
fi
rm -rf "$MUTD46"
# 46b (af/39e review 3): a SLOW teardown. The wrapper entry takes the WRAPPER grace of the proc-registry.sh GRACE
# table, so a reap waits out a salvage slower than the short default grace instead of KILLing the wrapper inside
# trap_cleanup: the lock is released and .died recorded. A scripts/ dir whose worktree-salvage.sh is a stub that
# sleeps past the short grace; its mutation control is the same dir with a proc-registry.sh lacking the GRACE
# WRAPPER row (gated: one line removed, non-empty, differing, bash -n) — the reproduced bug: KILLed mid-teardown,
# the lock left behind and no .died.
MUTD46B="$(plugin_copy_dir)"
_ln=(); for e in "$HERE"/*; do case "${e##*/}" in worktree-salvage.sh|dispatch-pr-review.sh|proc-registry.sh) ;; *) _ln+=("$e") ;; esac; done; [ "${#_ln[@]}" -eq 0 ] || ln -s "${_ln[@]}" "$MUTD46B/"
cp "$DISPATCH" "$MUTD46B/dispatch-pr-review.sh"
cp "$HERE/proc-registry.sh" "$MUTD46B/proc-registry.sh"
cat > "$MUTD46B/worktree-salvage.sh" <<'SALEOF'
#!/usr/bin/env bash
sleep 13   # fixed-sleep-ok: a teardown slower than the short reap grace (the condition under test, not a wait)
exit 0
SALEOF
drain_reap_run "$MUTD46B/dispatch-pr-review.sh"
if [ -n "$DQ_PID" ] && [ "$DQ_TD" -eq 0 ] && [ ! -d "$DQ_LOCK" ] && [ -f "$DQ_MARKER.died" ] && grep -q 'DRAIN_DIED' "$FX_REPO/.supervisor/logs/"* 2>/dev/null \
   && grep -q 'stopped (TERM)$' <<<"$DQ_OUT" && ! grep -q KILL <<<"$DQ_OUT"; then
  ok "slow teardown: reap --apply waited out the wrapper's 13 s salvage (stopped by TERM alone), the lock was released and .died recorded"
else
  no "slow teardown cut short (pid='$DQ_PID' teardown=$DQ_TD lock_left=$([ -d "$DQ_LOCK" ] && echo y || echo n) died=$([ -f "$DQ_MARKER.died" ] && echo y || echo n) reap='$DQ_OUT')"
fi
dq_kill
rm -rf "$(dirname "$FX_REPO")"
awk 'index($0, "phase:|lane:|drain:) printf '"'"'120'"'"' ;;") == 0' "$HERE/proc-registry.sh" > "$MUTD46B/proc-registry.sh"
if [ "$(( $(wc -l < "$HERE/proc-registry.sh") - $(wc -l < "$MUTD46B/proc-registry.sh") ))" != 1 ] || [ ! -s "$MUTD46B/proc-registry.sh" ] \
   || cmp -s "$HERE/proc-registry.sh" "$MUTD46B/proc-registry.sh" || ! bash -n "$MUTD46B/proc-registry.sh" 2>/dev/null; then
  no "WRAPPER-grace mutant not built"
else
  drain_reap_run "$MUTD46B/dispatch-pr-review.sh"
  # the wait times out by design here (KILLed mid-teardown): an absent .died counts only once the wrapper is gone
  if [ -n "$DQ_PID" ] && wrapper_gone "$DQ_WT" && { [ -d "$DQ_LOCK" ] || [ ! -f "$DQ_MARKER.died" ]; } && grep -q KILL <<<"$DQ_OUT"; then
    ok "MUTATION: without the WRAPPER grace the reap KILLs the wrapper mid-teardown (lock left or no .died — the leg goes red)"
  else
    no "MUTATION did not discriminate (pid='$DQ_PID' lock_left=$([ -d "$DQ_LOCK" ] && echo y || echo n) died=$([ -f "$DQ_MARKER.died" ] && echo y || echo n) reap='$DQ_OUT')"
  fi
  dq_kill
  rm -rf "$(dirname "$FX_REPO")"
fi
rm -rf "$MUTD46B"

echo "== 47. (af/39e review 2) the wrapper registers its runner session as its own drain entry; mutation control =="
# drain_session_run <dispatcher> — a real launch whose stub runner stays up (records its pid, sleeps until TERMed),
# then the registry read once the session entry is settled. Sets DS_PID DS_WRAP DS_E DS_CLS DS_REG.
drain_session_run() {
  local disp="$1" wt lock
  fresh_git_repo >/dev/null
  wt="$(expected_wt_path "$FX_REPO")"; lock="$FX_REPO/.supervisor/review-dispatch/$(pr_hash).lock"
  DS_REG="$(dirname "$FX_REPO")/procs"; DS_PID=""; DS_WRAP=""; DS_E="[]"; DS_CLS=""
  cat > "$FX_BIN/stub-claude" <<CLEOF
#!/usr/bin/env bash
if [ "\$1" = "--help" ]; then
  printf -- '--permission-mode <mode> (choices: "acceptEdits", "auto", "bypassPermissions", "manual", "dontAsk", "plan")\n'
  printf -- '--allowedTools, --allowed-tools <tools...>\n'
  printf -- '--disallowedTools, --disallowed-tools <tools...>\n'
  exit 0
fi
printf '%s %s\n' "\$\$" "\$PPID" > "$FX_REPO.stub.pid"
trap 'kill "\$c" 2>/dev/null; exit 0' TERM
sleep 30 & c=\$!   # fixed-sleep-ok: the runner's long-lived body, ended by its TERM handler
wait "\$c"
CLEOF
  chmod +x "$FX_BIN/stub-claude"
  ( cd "$FX_REPO" && PATH="$FX_BIN:$PATH" HOME="$FX_REPO/.fakehome" \
      LOOMWRIGHT_CLAUDE_BIN="$FX_BIN/stub-claude" LOOMWRIGHT_PROC_REGISTRY_DIR="$DS_REG" bash "$disp" "$PR" >/dev/null 2>&1 )
  wait_for_cmd 15 test -s "$FX_REPO.stub.pid" || return 0
  read -r DS_PID DS_WRAP < "$FX_REPO.stub.pid"
  # the session registration is backgrounded with a bounded (~2.5 s) --expect wait: settle on its entry, or time out
  WAIT_LIB_WHAT="the session entry" wait_for_cmd 8 eval '[ "$(drain_entries "$DS_REG" | jq --arg p "$DS_PID" "[.[] | select((.pid | tostring) == \$p)] | length" 2>/dev/null)" = 1 ]' || true
  DS_E="$(drain_entries "$DS_REG")"
  DS_CLS="$(LOOMWRIGHT_PROC_REGISTRY_DIR="$DS_REG" bash "$HERE/proc-registry.sh" list | awk -F'\t' -v p="$DS_PID" '$3 == p { print $5 }')"
  kill -TERM "$DS_WRAP" 2>/dev/null
  wait_for_pid_gone "$DS_PID" 10 || true
  wait_for_teardown "$FX_REPO" "$wt" "$lock" || true
}
drain_session_run "$DISPATCH"
BAD47="$(jq -r --arg p "${DS_PID:-0}" --arg w "${DS_WRAP:-0}" --arg pr "$PR" '
  [.[] | select((.pid | tostring) == $p)] | if length != 1 then "\(length) session entries (want 1)" else .[0] | [
    (if (.owner_pid | tostring) != $w then "owner_pid \(.owner_pid) is not the wrapper \($w)" else empty end),
    (if ((.purpose // "") | test("session")) and ((.purpose // "") | contains($pr)) | not then "purpose \(.purpose)" else empty end),
    (if .max_lifetime_s != 14400 then "max_lifetime_s \(.max_lifetime_s) (want the drain default)" else empty end)
  ] | join("; ") end' <<<"$DS_E" 2>/dev/null)" || BAD47="unreadable entries: $DS_E"
if [ -n "$DS_PID" ] && [ -z "$BAD47" ] && [ "$DS_CLS" = running ]; then
  ok "the wrapper registered its runner session: pid = the runner ($DS_PID), owner_pid = the wrapper ($DS_WRAP), hashed after the exec (running)"
else
  no "runner session registration wrong (pid='$DS_PID' wrapper='$DS_WRAP' class='$DS_CLS': $BAD47)"
fi
rm -rf "$(dirname "$FX_REPO")"
# mutation control: the launcher's ONE registration call line deleted (the `_dreg` helper's, which the session
# registration shares with the wrapper's; gated: one such line, the copy non-empty, differing, bash -n) ⇒ the runner
# runs but no session entry
MUTD47="$(plugin_copy_dir)"
_ln=(); for e in "$HERE"/*; do [ "${e##*/}" = dispatch-pr-review.sh ] || _ln+=("$e"); done; [ "${#_ln[@]}" -eq 0 ] || ln -s "${_ln[@]}" "$MUTD47/"
C47="$(grep -c '"$_reg" register' "$DISPATCH")"
grep -v '"$_reg" register' "$DISPATCH" > "$MUTD47/dispatch-pr-review.sh"
if [ "$C47" != 1 ] || [ ! -s "$MUTD47/dispatch-pr-review.sh" ] || cmp -s "$DISPATCH" "$MUTD47/dispatch-pr-review.sh" \
   || ! bash -n "$MUTD47/dispatch-pr-review.sh" 2>/dev/null; then
  no "session-registration mutant not built (lines=$C47)"
else
  drain_session_run "$MUTD47/dispatch-pr-review.sh"
  if [ -n "$DS_PID" ] && [ "$(jq --arg p "$DS_PID" '[.[] | select((.pid | tostring) == $p)] | length' <<<"$DS_E" 2>/dev/null)" = 0 ]; then
    ok "MUTATION: the one registration line deleted ⇒ the runner ran but no session entry (the leg goes red)"
  else
    no "MUTATION did not discriminate (pid='$DS_PID' entries=$DS_E)"
  fi
  rm -rf "$(dirname "$FX_REPO")"
fi
rm -rf "$MUTD47"

echo "== 48. (af/39e review 2) a TERM before the runner starts: the runner never runs, exit 143, teardown + .died; mutation control =="
# A scripts/ dir whose proc-registry.sh is a STUB that logs each call (with its parent — the wrapper) and sleeps
# through the wrapper's own registration; the TERM lands then, so bash runs the wrapper's trap only once that
# foreground call returns — before the launch line. The stub runner logs `ran` if it is ever started.
# drain_preterm_run <scripts dir> — sets DP_WRAP DP_CALLS DP_RAN DP_DIED_RC DP_WT DP_LOCK DP_MARKER
drain_preterm_run() {
  local dir="$1" calls
  fresh_git_repo >/dev/null
  DP_WT="$(expected_wt_path "$FX_REPO")"; DP_LOCK="$FX_REPO/.supervisor/review-dispatch/$(pr_hash).lock"
  DP_MARKER="$FX_REPO/.supervisor/review-dispatch/$(pr_hash)"; DP_WRAP=""; DP_CALLS=0; DP_RAN=0; DP_DIED_RC=""; DP_TD=1
  calls="$FX_REPO.reg.calls"
  cat > "$dir/proc-registry.sh" <<REGEOF
#!/usr/bin/env bash
printf '%s %s\n' "\$PPID" "\$*" >> "$calls"
case " \$* " in *" --owner-pid "*) ;; *) sleep 2 ;; esac   # fixed-sleep-ok: holds the wrapper inside its own registration
exit 0
REGEOF
  chmod +x "$dir/proc-registry.sh"
  cat > "$FX_BIN/stub-claude" <<CLEOF
#!/usr/bin/env bash
if [ "\$1" = "--help" ]; then
  printf -- '--permission-mode <mode> (choices: "acceptEdits", "auto", "bypassPermissions", "manual", "dontAsk", "plan")\n'
  printf -- '--allowedTools, --allowed-tools <tools...>\n'
  printf -- '--disallowedTools, --disallowed-tools <tools...>\n'
  exit 0
fi
echo ran >> "$FX_CLAUDE_LOG"
exit 0
CLEOF
  chmod +x "$FX_BIN/stub-claude"
  ( cd "$FX_REPO" && PATH="$FX_BIN:$PATH" HOME="$FX_REPO/.fakehome" \
      LOOMWRIGHT_CLAUDE_BIN="$FX_BIN/stub-claude" bash "$dir/dispatch-pr-review.sh" "$PR" >/dev/null 2>&1 )
  wait_for_cmd 15 test -s "$calls" || return 0
  DP_WRAP="$(head -1 "$calls" | cut -d' ' -f1)"
  kill -TERM "$DP_WRAP" 2>/dev/null
  wait_for_pid_gone "$DP_WRAP" 15 || true
  wait_for_teardown "$FX_REPO" "$DP_WT" "$DP_LOCK"; DP_TD=$?   # 1 on timeout: the .died exit_code read below must fail on it
  sleep 0.5   # fixed-sleep-ok: lets a (mutant) runner and its backgrounded session registration log, if they ever started
  DP_CALLS="$(awk 'END { print NR }' "$calls")"
  grep -qx ran "$FX_CLAUDE_LOG" 2>/dev/null && DP_RAN=1
  DP_DIED_RC="$(awk -F'\t' '$1 == "exit_code" { print $2 }' "$DP_MARKER.died" 2>/dev/null)"
}
MUTD48="$(plugin_copy_dir)"
_ln=(); for e in "$HERE"/*; do case "${e##*/}" in proc-registry.sh) ;; *) _ln+=("$e") ;; esac; done; [ "${#_ln[@]}" -eq 0 ] || ln -s "${_ln[@]}" "$MUTD48/"
drain_preterm_run "$MUTD48"
if [ -n "$DP_WRAP" ] && [ "$DP_TD" -eq 0 ] && [ "$DP_RAN" = 0 ] && [ "$DP_CALLS" = 1 ] && [ "$DP_DIED_RC" = 143 ] \
   && [ ! -d "$DP_LOCK" ] && [ ! -d "$DP_WT" ]; then
  ok "TERM during the wrapper's own registration: the runner never ran, exit 143 in .died, worktree + lock torn down"
else
  no "pre-launch TERM wrong (wrapper='$DP_WRAP' teardown=$DP_TD ran=$DP_RAN registry_calls=$DP_CALLS died_exit='$DP_DIED_RC' lock_left=$([ -d "$DP_LOCK" ] && echo y || echo n) wt_left=$([ -d "$DP_WT" ] && echo y || echo n))"
fi
rm -rf "$(dirname "$FX_REPO")"
# mutation control: the pre-launch `_term` check deleted (gated: one such line, the copy non-empty, differing,
# bash -n) ⇒ the runner is started (it runs, or at least its session registration is called) despite the TERM
rm -f "$MUTD48/dispatch-pr-review.sh"
C48="$(grep -c '^\[ -z "\$_term" \] || { _exit_code=143; exit 143; }$' "$DISPATCH")"
grep -v '^\[ -z "\$_term" \] || { _exit_code=143; exit 143; }$' "$DISPATCH" > "$MUTD48/dispatch-pr-review.sh"
if [ "$C48" != 1 ] || [ ! -s "$MUTD48/dispatch-pr-review.sh" ] || cmp -s "$DISPATCH" "$MUTD48/dispatch-pr-review.sh" \
   || ! bash -n "$MUTD48/dispatch-pr-review.sh" 2>/dev/null; then
  no "pre-launch TERM mutant not built (lines=$C48)"
else
  drain_preterm_run "$MUTD48"
  if [ -n "$DP_WRAP" ] && { [ "$DP_RAN" = 1 ] || [ "$DP_CALLS" != 1 ]; }; then
    ok "MUTATION: the pre-launch _term check deleted ⇒ the runner is started after the TERM (the leg goes red)"
  else
    no "MUTATION did not discriminate (wrapper='$DP_WRAP' ran=$DP_RAN registry_calls=$DP_CALLS)"
  fi
  rm -rf "$(dirname "$FX_REPO")"
fi
rm -rf "$MUTD48"

echo "== 49. PR claim holder: one per dispatch in the runner's env (DRY_RUN + real launch), forwarded as --claim-holder; exactly seven path-anchored pr-claim.sh allowlist entries =="
HOLDER_RE49='^loomwright@[^/ ]+/review-42-[0-9a-f]{6}$'
WD="$(fresh_repo)"; run_dispatch "$WD" "$PR"; L49A="$(printf '%s' "$RUN_OUT" | grep 'DRY_RUN_DISPATCH' || true)"; rm -rf "$WD"
# a second dispatch of the SAME PR (a fresh checkout, so no marker), from a session that carries its own holder
WD="$(fresh_repo)"; LOOMWRIGHT_CLAIM_HOLDER=loomwright@inline/session run_dispatch "$WD" "$PR"
L49B="$(printf '%s' "$RUN_OUT" | grep 'DRY_RUN_DISPATCH' || true)"; rm -rf "$WD"
H49A="$(printf '%s' "$L49A" | sed -n 's/^DRY_RUN_DISPATCH: .*LOOMWRIGHT_CLAIM_HOLDER=\([^ ]*\) .*nohup .*/\1/p')"
H49B="$(printf '%s' "$L49B" | sed -n 's/^DRY_RUN_DISPATCH: .*LOOMWRIGHT_CLAIM_HOLDER=\([^ ]*\) .*nohup .*/\1/p')"
if grep -Eq "$HOLDER_RE49" <<<"$H49A" && grep -Eq "$HOLDER_RE49" <<<"$H49B" && [ "$H49A" != "$H49B" ] \
   && [ "$H49B" != loomwright@inline/session ]; then
  ok "holder env: each DRY_RUN_DISPATCH carries LOOMWRIGHT_CLAIM_HOLDER=loomwright@<host>/review-42-<6 hex> before nohup; two dispatches of one PR differ ($H49A vs $H49B), never the inherited session holder"
else
  no "holder env wrong (A='$H49A' B='$H49B' lineA='$L49A')"
fi
AT49="$(printf '%s' "$L49A" | perl -ne 'print $1 if /--allowedTools (.*?) --disallowedTools /' | tr ',' '\n')"
f49=""
CLAIM_SUBS49="assert scope holder session-check take renew-if-due release"
[ "$(grep -c 'pr-claim.sh' <<<"$AT49")" = 7 ] || f49="$f49 claim-entries:$(grep -c 'pr-claim.sh' <<<"$AT49")"
for c49 in $CLAIM_SUBS49; do
  grep -qxF "Bash(bash $HERE/pr-claim.sh $c49 *)" <<<"$AT49" || f49="$f49 no-exact-$c49-entry"
done
grep -qxF 'Bash(git push origin HEAD:HEAD_REF)' <<<"$AT49" || f49="$f49 push-entry-changed"
grep -q 'LOOMWRIGHT_CLAIM_HOLDER' <<<"$AT49" && f49="$f49 prefixed-entry"
grep -q 'gh api' <<<"$AT49" && f49="$f49 raw-gh-api"
# the runner's env table forwards the one variable as --claim-holder (equal to the env by construction)
grep -qF '| `LOOMWRIGHT_CLAIM_HOLDER` set | `--claim-holder <value>`' "$HERE/../agents/review-pr.md" || f49="$f49 runner-row-missing"
if [ -z "$f49" ]; then
  ok "allowlist: exactly seven pr-claim.sh entries, Bash(bash <scripts>/pr-claim.sh <sub> *) (the core path) for $CLAIM_SUBS49; the push entry unchanged and unprefixed; the runner forwards LOOMWRIGHT_CLAIM_HOLDER as --claim-holder"
else
  no "claim allowlist / runner row wrong:$f49"
fi
# A test-local copy of Claude Code's Bash allowlist match rule: `Bash(<prefix> *)` matches a
# command equal to <prefix> or starting with "<prefix> "; an exact `Bash(<cmd>)` (and the
# legacy `Bash(<prefix>:*)`, the same prefix rule) matches only as stated. allowed49 <cmd>
# exits 0 iff some entry of the generated allowlist admits <cmd>.
allowed49() {
  local cmd="$1" e body
  while IFS= read -r e; do
    case "$e" in Bash\(*\)) ;; *) continue ;; esac
    body="${e#Bash(}"; body="${body%)}"
    case "$body" in
      *' *') [ "$cmd" = "${body% \*}" ] && return 0
             case "$cmd" in "${body% \*} "*) return 0 ;; esac ;;
      *':*') [ "$cmd" = "${body%:\*}" ] && return 0
             case "$cmd" in "${body%:\*} "*) return 0 ;; esac ;;
      *) [ "$cmd" = "$body" ] && return 0 ;;
    esac
  done <<<"$AT49"
  return 1
}
U49=https://github.com/acme/widgets/pull/42
f49m=""
for c49 in "assert $U49" "scope $U49" "holder --run-id review-42-abcdef" "session-check loomwright@h/x" \
           "take $U49" "renew-if-due $U49" "release $U49"; do
  allowed49 "bash $HERE/pr-claim.sh $c49" || f49m="$f49m allowed-form-denied:[$c49]"
done
# the old entry point scripts/adapters/pr-claim.sh (a one-line exec of the core helper) is not admitted:
# the allowlist names the core path only
for d49 in "bash $HERE/pr-claim.sh renew $U49" "bash $HERE/pr-claim.sh holder-x" \
           "bash $HERE/adapters/pr-claim.sh take $U49" "bash $HERE/adapters/pr-claim.sh assert $U49" \
           "bash ./scripts/pr-claim.sh take $U49" "bash /tmp/x/pr-claim.sh take $U49" \
           "bash pr-claim.sh take $U49" "gh api repos/acme/widgets/pulls/42/merge -X PUT" "gh api graphql -f query=x"; do
  allowed49 "$d49" && f49m="$f49m admitted:[$d49]"
done
# control: the matcher is not vacuous (an allowlisted drain script and the exact push are admitted)
allowed49 "bash $HERE/drain-gh-read.sh pr-state $U49" || f49m="$f49m control-script-denied"
allowed49 "git push origin HEAD:HEAD_REF" || f49m="$f49m control-push-denied"
allowed49 "git push origin HEAD:HEAD_REF --force" && f49m="$f49m control-push-force-admitted"
if [ -z "$f49m" ]; then
  ok "allowlist match rule: the seven core pr-claim.sh forms are admitted; renew, holder-x, the old adapters/pr-claim.sh path, a same-named pr-claim.sh at another path, and raw gh api are each denied"
else
  no "allowlist match rule wrong:$f49m"
fi
# prompt lint: the runner's dontAsk Bash rules — the first Bash call is the allowlisted driver call, one
# allowlisted command per call (no compound), and a denial is that command's, never "Bash is denied"
runner_bash_lint() { # <agents/review-pr.md> — prints each missing rule
  local sec
  sec="$(awk '/^### Bash under the dispatcher.s `dontAsk` allowlist/{f=1; next} /^#/{f=0} f' "$1")"
  grep -qF -- '- **First Bash call:** exactly the allowlisted driver call, `bash <scripts>/review-heal-next-step.sh <pr-url> --start drain …`' <<<"$sec" || echo first-call
  grep -qF -- '- **One allowlisted command per Bash call.** Never a compound command: no `;`, `&&`, `||` or pipe' <<<"$sec" || echo one-command
  grep -qF -- 'not `env | grep …`, not `pwd; git status`' <<<"$sec" || echo compound-examples
  grep -qF -- '- **One denial means that command is not allowed — never that Bash is denied.** Continue with the allowlisted commands.' <<<"$sec" || echo denial-scope
}
rl49="$(runner_bash_lint "$HERE/../agents/review-pr.md")"
M49="$(mktemp "${TMPDIR:-/tmp}/review-pr-mut.XXXXXX")"
sed 's/ — never that Bash is denied\.\*\*/.**/' "$HERE/../agents/review-pr.md" > "$M49"
if [ -z "$rl49" ] && ! cmp -s "$M49" "$HERE/../agents/review-pr.md" && grep -qx denial-scope <<<"$(runner_bash_lint "$M49")"; then
  ok "runner prompt lint: first Bash call = the driver call, one allowlisted command per call, a denial is never 'Bash is denied' (a mutant dropping the denial rule turns it red)"
else
  no "runner prompt lint: missing [$(printf '%s' "$rl49" | tr '\n' ' ')] mutant=$(runner_bash_lint "$M49" | tr '\n' ' ')"
fi
rm -f "$M49"
# the REAL launch: the detached claude process's env carries the generated holder (the wrapper's export)
fresh_git_repo >/dev/null
LOOMWRIGHT_CLAIM_HOLDER=loomwright@inline/session run_real "$FX_REPO" "$PR"
WT="$(expected_wt_path "$FX_REPO")"
wait_for_file_content "$FX_CLAUDE_LOG" "cwd=$WT" 15 || true
H49R="$(grep -F "cwd=$WT" "$FX_CLAUDE_LOG" 2>/dev/null | sed -n 's/.* holder=\([^ ]*\)$/\1/p' | head -n 1)"
if [ "$RUN_RC" -eq 0 ] && grep -Eq "$HOLDER_RE49" <<<"$H49R"; then
  ok "real launch: the runner's env carries the generated holder ($H49R), not the dispatching session's"
else
  no "real launch holder env wrong (rc=$RUN_RC holder='$H49R')"
fi
wait_for_no_worktree "$FX_REPO" "$WT" || true
rm -rf "$(dirname "$FX_REPO")"

echo "== 50. structural backstop: telemetry-on SessionStart runs BEFORE the pre-arm (no latch on the drain's first call); the restore command is allowlisted =="
# run50 <dispatcher> — a real launch with telemetry on. The stub claude plays the runner's
# SessionStart (set-otel-resource-attrs.sh, which creates the worktree's settings overlay) and
# then the backstop's PostToolUse leaf for its --session-id, recording the leaf's stdout + rc.
run50() {
  local disp="$1" h lock
  fresh_git_repo >/dev/null
  OUT50="$(dirname "$FX_REPO")/backstop50.out"
  cat > "$FX_BIN/stub-claude" <<CLEOF
#!/usr/bin/env bash
if [ "\$1" = "--help" ]; then
  printf -- '--permission-mode <mode> (choices: "acceptEdits", "auto", "bypassPermissions", "manual", "dontAsk", "plan")\n'
  printf -- '--allowedTools, --allowed-tools <tools...>\n'
  printf -- '--disallowedTools, --disallowed-tools <tools...>\n'
  exit 0
fi
sid=""; prev=""
for a in "\$@"; do [ "\$prev" = "--session-id" ] && sid="\$a"; prev="\$a"; done
env -u CLAUDE_ENV_FILE bash "$HERE/set-otel-resource-attrs.sh" </dev/null >/dev/null 2>&1
printf '{"session_id":"%s","cwd":"%s","tool_name":"Read","tool_input":{}}' "\$sid" "\$PWD" \\
  | env -u LOOMWRIGHT_ALLOW_GATE_CONFIG_EDITS CLAUDE_PROJECT_DIR="\$PWD" bash "$HERE/guard-backstop.sh" > "$OUT50.tmp" 2>&1
printf 'rc=%s armed=%s\n' "\$?" "\$([ -e ".supervisor/guard/\$sid.json" ] && echo yes || echo no)" >> "$OUT50.tmp"
mv "$OUT50.tmp" "$OUT50"
printf 'REVIEW_HEAL_RESULT\n'
exit 0
CLEOF
  chmod +x "$FX_BIN/stub-claude"
  ( cd "$FX_REPO" && PATH="$FX_BIN:$PATH" HOME="$FX_REPO/.fakehome" CLAUDE_CODE_ENABLE_TELEMETRY=1 \
      LOOMWRIGHT_CLAUDE_BIN="$FX_BIN/stub-claude" env -u LOOMWRIGHT_ALLOW_GATE_CONFIG_EDITS -u CLAUDE_ENV_FILE bash "$disp" "$PR" >/dev/null 2>&1 )
  wait_for_file_content "$OUT50" "rc=" 20 || true
  R50="$(cat "$OUT50" 2>/dev/null || true)"
  h="$(pr_hash)"; lock="$FX_REPO/.supervisor/review-dispatch/$h.lock"
  wait_for_teardown "$FX_REPO" "$(expected_wt_path "$FX_REPO")" "$lock" || true
  rm -rf "$(dirname "$FX_REPO")"
}
run50 "$DISPATCH"
if grep -q '^rc=0 armed=yes$' <<<"$R50" && ! grep -q '"decision"' <<<"$R50"; then
  ok "telemetry on: the runner's SessionStart overlay is already in the arm-time manifest — its first backstop call is clean (armed, no block; the mutant below shows the overlay is written)"
else
  no "telemetry-on drain latched or unarmed: [$R50]"
fi
# mutation control: a dispatcher without the SessionStart pre-run (in a scratch copy of the
# scripts dir, so its pre-arm still resolves) latches the drain on that same first call
MUTD50="$(dirname "$(plugin_copy_dir)")"   # <root>/scripts beside a loomwright manifest (step ②c)
cp "$HERE"/*.sh "$MUTD50/scripts/"; cp -R "$HERE/adapters" "$MUTD50/scripts/"
sed '/^( cd "\$WT_PATH" 2>\/dev\/null && env -u CLAUDE_ENV_FILE/d' "$DISPATCH" > "$MUTD50/scripts/dispatch-pr-review.sh"
if cmp -s "$DISPATCH" "$MUTD50/scripts/dispatch-pr-review.sh"; then
  no "mutation control (no SessionStart pre-run): inconclusive — the sed changed nothing"
else
  run50 "$MUTD50/scripts/dispatch-pr-review.sh"
  if grep -q '"decision":"block"' <<<"$R50" && grep -q 'settings.local.json' <<<"$R50"; then
    ok "mutation control: without the pre-run the drain's first call blocks on the new settings overlay — the ordering is load-bearing"
  else
    no "mutation control (no SessionStart pre-run): the mutant did not block [$R50]"
  fi
fi
rm -rf "$MUTD50"
# the escape hatch: one allowlist entry admits the restore subcommand only, and the exact command
# a block reason names (bare path words) matches it
WD="$(fresh_repo)"; run_dispatch "$WD" "$PR"; rm -rf "$WD"
AT49="$(printf '%s' "$RUN_OUT" | grep 'DRY_RUN_DISPATCH' | perl -ne 'print $1 if /--allowedTools (.*?) --disallowedTools /' | tr ',' '\n')"
f50=""
[ "$(grep -c 'guard-backstop.sh' <<<"$AT49")" = 1 ] || f50="$f50 entries:$(grep -c 'guard-backstop.sh' <<<"$AT49")"
grep -qxF "Bash(bash $HERE/guard-backstop.sh restore *)" <<<"$AT49" || f50="$f50 no-exact-restore-entry"
RC50="$(bash -c '. "$1"; bs_restore_command "$2" "$3" "$2"' _ "$HERE/guard-backstop.sh" "/tmp/repo-review-0123456789ab" "0f1e2d3c-aaaa-4bbb-8ccc-0123456789ab")"
allowed49 "$RC50" || f50="$f50 restore-command-denied:[$RC50]"
allowed49 "bash $HERE/guard-backstop.sh" && f50="$f50 hook-mode-admitted"
allowed49 "bash $HERE/guard-backstop.sh refresh x" && f50="$f50 other-subcommand-admitted"
# a shadow guard-backstop.sh anywhere but the plugin's own scripts dir is never admitted (owner condition 1a)
for sh50 in "bash ./guard-backstop.sh restore x" "bash guard-backstop.sh restore x" "bash /tmp/x/guard-backstop.sh restore x" \
            "bash $HERE/../guard-backstop.sh restore x" "bash $HERE/sub/guard-backstop.sh restore x" "bash ${HERE}x/guard-backstop.sh restore x"; do
  allowed49 "$sh50" && f50="$f50 shadow-admitted:[$sh50]"
done
if [ -z "$f50" ]; then
  ok "allowlist: exactly one guard-backstop.sh entry, Bash(bash <scripts>/guard-backstop.sh restore *); the block reason's restore command matches it, a bare or other-subcommand run does not, nor a restore of a shadow guard-backstop.sh at any other path"
else
  no "backstop restore allowlist wrong:$f50"
fi

echo "== 51. (usage budget A5) spawn markers: the detached runner carries LOOMWRIGHT_UNATTENDED=<worker kind> and inherits the dispatching session's LOOMWRIGHT_RUN_ID (never invented); mutation controls =="
# mk51_stub — a stub claude that logs the runner's two markers (one `markers cwd=… run=… kind=…` line) and finishes
mk51_stub() {
  cat > "$FX_BIN/stub-claude" <<CLEOF
#!/usr/bin/env bash
if [ "\$1" = "--help" ]; then
  printf -- '--permission-mode <mode> (choices: "acceptEdits", "auto", "bypassPermissions", "manual", "dontAsk", "plan")\n'
  printf -- '--allowedTools, --allowed-tools <tools...>\n'
  printf -- '--disallowedTools, --disallowed-tools <tools...>\n'
  exit 0
fi
printf 'markers cwd=%s run=%s kind=%s\n' "\$(pwd)" "\${LOOMWRIGHT_RUN_ID-unset}" "\${LOOMWRIGHT_UNATTENDED-unset}" >> "$FX_CLAUDE_LOG"
printf '## REVIEW_HEAL_RESULT\n- schema_version: 1\n- decision: PASS\n'
exit 0
CLEOF
  chmod +x "$FX_BIN/stub-claude"
}
# mk51_run <dispatcher> <with-run-id|clean> — one real launch from a fresh fixture; prints `run=<v> kind=<v>` (or
# nothing when the runner never logged). with-run-id: the dispatching env carries a run id and a foreign kind;
# clean: the dispatching env is built with env -i and an explicit whitelist, so it carries no marker at all.
mk51_run() {
  local disp="$1" mode="$2" wt seen
  fresh_git_repo >/dev/null; mk51_stub
  if [ "$mode" = clean ]; then
    ( cd "$FX_REPO" && env -i PATH="$FX_BIN:$PATH" HOME="$FX_REPO/.fakehome" TMPDIR="${TMPDIR:-/tmp}" \
        LOOMWRIGHT_DESKTOP_NOTIFICATIONS=0 LOOMWRIGHT_SCRIPT_EVENTS=0 LOOMWRIGHT_PROC_REGISTRY_DIR="$LOOMWRIGHT_PROC_REGISTRY_DIR" \
        LOOMWRIGHT_CLAUDE_BIN="$FX_BIN/stub-claude" bash "$disp" "$PR" >/dev/null 2>&1 )
  else
    ( cd "$FX_REPO" && PATH="$FX_BIN:$PATH" HOME="$FX_REPO/.fakehome" LOOMWRIGHT_CLAUDE_BIN="$FX_BIN/stub-claude" \
        LOOMWRIGHT_RUN_ID=automate-2026-12-02-090000 LOOMWRIGHT_UNATTENDED=foreign-kind \
        bash "$disp" "$PR" >/dev/null 2>&1 )
  fi
  wt="$(expected_wt_path "$FX_REPO")"
  wait_for_file_content "$FX_CLAUDE_LOG" "markers cwd=$wt" 15 >/dev/null 2>&1 || true
  seen="$(grep -F "markers cwd=$wt " "$FX_CLAUDE_LOG" 2>/dev/null | head -n 1 | sed -n 's/^markers cwd=[^ ]* //p')"
  wait_for_no_worktree "$FX_REPO" "$wt" || true
  rm -rf "$(dirname "$FX_REPO")"
  printf '%s' "$seen"
}
S51A="$(mk51_run "$DISPATCH" with-run-id)"
if [ "$S51A" = "run=automate-2026-12-02-090000 kind=worker" ]; then
  ok "runner env: the dispatching session's LOOMWRIGHT_RUN_ID passes through; LOOMWRIGHT_UNATTENDED is the dispatcher's own kind worker (an inherited kind never wins)"
else
  no "runner markers wrong with a dispatching run id ('$S51A')"
fi
S51B="$(mk51_run "$DISPATCH" clean)"
if [ "$S51B" = "run=unset kind=worker" ]; then
  ok "runner env from a clean (env -i) dispatching env: LOOMWRIGHT_RUN_ID stays unset (never invented), kind worker"
else
  no "runner markers wrong from a clean dispatching env ('$S51B')"
fi
# mutation controls = the brief's two Pin mutations rows for this file, each applied once to a copy (gated: the
# literal occurs exactly once, the copy differs, bash -n)
mk51_mutant() { # <from> <to> — echoes the mutant path, or nothing when it cannot be built
  local m; m="$(plugin_copy_dir)/dispatch-pr-review.sh"; plugin_link_siblings "$(dirname "$m")"
  [ "$(grep -cF -- "$1" "$DISPATCH")" = 1 ] || { rm -rf "$(dirname "$m")"; return 0; }
  F51="$1" T51="$2" awk 'n == 0 && (i = index($0, ENVIRON["F51"])) { $0 = substr($0, 1, i - 1) ENVIRON["T51"] substr($0, i + length(ENVIRON["F51"])); n = 1 } { print }' "$DISPATCH" > "$m"
  if [ -s "$m" ] && ! cmp -s "$m" "$DISPATCH" && bash -n "$m" 2>/dev/null; then printf '%s' "$m"; else rm -rf "$(dirname "$m")"; fi
}
M51="$(mk51_mutant 'env LOOMWRIGHT_UNATTENDED=worker' 'env -i LOOMWRIGHT_UNATTENDED=worker')"
if [ -z "$M51" ]; then
  no "MUTATION CONTROL (run id pass-through): mutant not built"
else
  S51M="$(mk51_run "$M51" with-run-id)"; rm -rf "$(dirname "$M51")"
  case "$S51M" in
    "run=automate-2026-12-02-090000 "*) no "MUTATION CONTROL (env -i on the runner spawn) did not discriminate: the run id still passed ('$S51M')" ;;
    *) ok "MUTATION CONTROL: env -i on the runner spawn drops the inherited LOOMWRIGHT_RUN_ID ('${S51M:-no runner line}') — the pass-through assertion goes red" ;;
  esac
fi
M51="$(mk51_mutant 'LOOMWRIGHT_UNATTENDED=worker' 'LOOMWRIGHT_UNATTENDED=automate')"
if [ -z "$M51" ]; then
  no "MUTATION CONTROL (worker kind): mutant not built"
else
  S51K="$(mk51_run "$M51" with-run-id)"; rm -rf "$(dirname "$M51")"
  if [ "$S51K" = "run=automate-2026-12-02-090000 kind=automate" ]; then
    ok "MUTATION CONTROL: the kind word flipped to automate reaches the runner — the kind assertion goes red"
  else
    no "MUTATION CONTROL (worker kind) did not discriminate ('$S51K')"
  fi
fi

echo "== 52. (usage budget B) step ①b: the start check before the lock — defer to review-dispatch-deferred/, never a marker; no check under LOOMWRIGHT_RUN_ID; mutation controls =="
# A stub budget command named by env_cmd (logs `budget <argv>`, exits with the code in rc; exit 10 answers a binding
# and a resume time) and a `gh` stub answering the PR's changedFiles (5 ⇒ size M; logs every call). Every run is a
# DRY_RUN dispatch in a fresh repo with the budget ON.
B52="$(mktemp -d)"
mkdir -p "$B52/bin" "$B52/state"
cat > "$B52/budget-cmd" <<'STUB'
#!/usr/bin/env bash
S="${B52_STATE:?}"
printf 'budget %s\n' "$*" >> "$S/argv.log"
rc="$(cat "$S/rc" 2>/dev/null || echo 0)"
case "$rc" in
  0) echo '{"v":1,"fits":true,"remainingTodayPct":40}' ;;
  10) echo '{"v":1,"fits":false,"binding":"daily","resumeAt":"2026-12-06T06:00:00Z","remainingTodayPct":2,"reason":"over the daily cap"}' ;;
  20) echo '{"v":1,"reason":"no readings yet"}' ;;
esac
exit "$rc"
STUB
cat > "$B52/bin/gh" <<'GH'
#!/usr/bin/env bash
printf 'gh %s\n' "$*" >> "${B52_STATE:?}/gh.log"
case "$*" in "pr view "*" --json changedFiles") echo '{"changedFiles":5}' ;; *) exit 1 ;; esac
GH
chmod +x "$B52/budget-cmd" "$B52/bin/gh"
# b52_run <command rc> <dispatcher> [VAR=value…] — sets RUN_OUT RUN_ERR RUN_RC B52_WD B52_ARGV B52_GH
b52_run() {
  local rc="$1" disp="$2" envs=(); shift 2
  envs=("$@")
  : > "$B52/state/argv.log"; : > "$B52/state/gh.log"; printf '%s\n' "$rc" > "$B52/state/rc"
  B52_WD="$(fresh_repo)"
  RUN_OUT="$( cd "$B52_WD" && env -u LOOMWRIGHT_CLAUDE_SETTINGS "$SW_VAR=" "$BC_VAR=$B52/budget-cmd" "$WD_VAR=5" \
      HOME="$B52_WD/.fakehome" B52_STATE="$B52/state" PATH="$B52/bin:$PATH" LOOMWRIGHT_REVIEW_DISPATCH_DRY_RUN=1 \
      ${envs[@]+"${envs[@]}"} bash "$disp" "$PR" 2>"$B52/state/err" )"
  RUN_RC=$?
  RUN_ERR="$(cat "$B52/state/err")"; B52_ARGV="$(cat "$B52/state/argv.log")"; B52_GH="$(cat "$B52/state/gh.log")"
}
b52_defer_file() { printf '%s' "$B52_WD/.supervisor/review-dispatch-deferred/$(pr_hash)"; }
b52_awk_finds() { # Supervisor's until_mergeable_dispatched check (commands/supervisor.md), verbatim but for the URL
  ( cd "$B52_WD" && awk -v url="$PR" '$0 == url || $2 == url { found=1; exit } END { exit(found ? 0 : 1) }' .supervisor/review-dispatch/* 2>/dev/null )
}
b52_dispatched() { case "$RUN_OUT" in *"DRY_RUN_DISPATCH:"*) [ "$(marker_count "$B52_WD")" = 1 ] ;; *) return 1 ;; esac; }

b52_run 0 "$DISPATCH"
if [ "$RUN_RC" -eq 0 ] && [ "$B52_ARGV" = "budget fit --estimate auto --kind drain-round --size M" ] && b52_dispatched \
   && grep -qF 'dispatch-pr-review: budget: drain-round, M — fits (remaining today 40%)' <<<"$RUN_ERR" && [ ! -e "$(b52_defer_file)" ]; then
  ok "fits: one fit call sized by the PR's changed files (5 ⇒ M), the budget line logged, the dispatch proceeds as before"
else no "fits — rc=$RUN_RC argv [$B52_ARGV] out [$RUN_OUT] err [$RUN_ERR]"; fi
rm -rf "$B52_WD"

b52_run 10 "$DISPATCH"
DF52="$(b52_defer_file)"
if [ "$RUN_RC" -eq 0 ] && [ "$B52_ARGV" = "budget fit --estimate auto --kind drain-round --size M" ] \
   && [ "$(marker_count "$B52_WD")" = 0 ] && [ -z "$(ls -A "$B52_WD/.supervisor/review-dispatch" 2>/dev/null)" ] && ! b52_awk_finds \
   && case "$RUN_OUT" in *DRY_RUN_DISPATCH*) false ;; *) true ;; esac \
   && [ "$(sed -n 's/^pr_url=//p' "$DF52" 2>/dev/null)" = "$PR" ] && grep -qx 'resume_at=2026-12-06T06:00:00Z' "$DF52" \
   && grep -qx 'binding=daily' "$DF52" && grep -qE '^ts=[0-9]{4}-[0-9]{2}-[0-9]{2}T' "$DF52" \
   && grep -qx -- '- decision: budget_deferred' <<<"$RUN_OUT" && grep -qF -- "- pr_url: \"$PR\"" <<<"$RUN_OUT" \
   && grep -qE -- "^- summary: \"budget_deferred: daily — the drain never started; run /review-pr $PR after " <<<"$RUN_OUT"; then
  ok "does-not-fit (exit 10): no dispatch, NOTHING under .supervisor/review-dispatch/ (Supervisor's awk check finds no match), the deferral file (pr_url, resume_at, binding, ts) and a REVIEW_HEAL_RESULT budget_deferred naming /review-pr <url>"
else no "does-not-fit — rc=$RUN_RC argv [$B52_ARGV] out [$RUN_OUT] dispatch dir [$(ls -A "$B52_WD/.supervisor/review-dispatch" 2>/dev/null)] deferral [$(cat "$DF52" 2>/dev/null)]"; fi
# a later dispatch of the same PR is not blocked by the deferral (existing-marker-wins reads only the marker)
: > "$B52/state/argv.log"; printf '0\n' > "$B52/state/rc"
RUN_OUT="$( cd "$B52_WD" && env "$SW_VAR=" "$BC_VAR=$B52/budget-cmd" "$WD_VAR=5" HOME="$B52_WD/.fakehome" \
    B52_STATE="$B52/state" PATH="$B52/bin:$PATH" LOOMWRIGHT_REVIEW_DISPATCH_DRY_RUN=1 bash "$DISPATCH" "$PR" 2>/dev/null )"
if b52_dispatched; then ok "a later dispatch of the deferred PR (now fitting) is not blocked: it dispatches and writes its marker"
else no "a later dispatch after the deferral did not dispatch (out [$RUN_OUT])"; fi
rm -rf "$B52_WD"

b52_run 10 "$DISPATCH" LOOMWRIGHT_RUN_ID=automate-2026-12-05-000000
if [ -z "$B52_ARGV" ] && [ -z "$B52_GH" ] && b52_dispatched && [ ! -e "$(b52_defer_file)" ]; then
  ok "LOOMWRIGHT_RUN_ID set (a dispatch inside /automate): no fit call, no gh pr view, dispatches as before"
else no "LOOMWRIGHT_RUN_ID — argv [$B52_ARGV] gh [$B52_GH] out [$RUN_OUT]"; fi
rm -rf "$B52_WD"

b52_run 10 "$DISPATCH" "$BC_VAR="
if [ -z "$B52_ARGV" ] && [ -z "$B52_GH" ] && b52_dispatched && ! grep -q 'budget' <<<"$RUN_ERR"; then
  ok "configured=no (no budget source): no fit call, no gh pr view, no budget line, dispatches as before"
else no "configured=no — argv [$B52_ARGV] gh [$B52_GH] err [$RUN_ERR]"; fi
rm -rf "$B52_WD"
b52_run 10 "$DISPATCH" "$SW_VAR=off"
if [ -z "$B52_ARGV" ] && [ -z "$B52_GH" ] && b52_dispatched; then ok "the kill switch: no fit call, no gh pr view, dispatches as before"
else no "kill switch — argv [$B52_ARGV] gh [$B52_GH]"; fi
rm -rf "$B52_WD"

b52_run 20 "$DISPATCH"
if b52_dispatched && grep -qF 'dispatch-pr-review: budget: unknown (no readings yet; source=cmd) — fail-open, starting 1' <<<"$RUN_ERR"; then
  ok "unknown (exit 20): the fail-open unknown line logged, the dispatch proceeds"
else no "unknown — out [$RUN_OUT] err [$RUN_ERR]"; fi
rm -rf "$B52_WD"

# MUTATION CONTROLS — the brief's three Pin mutations rows for this file, each applied once to a copy that sits beside
# a stub automate-budget.sh (logs each call; answers decision=defer), so the dispatcher's own step is what is tested
b52_copy() { # <from literal|""> <to> — a dir holding the (mutated) dispatcher and the stub; echoes the dir
  local d; d="$(plugin_copy_dir)"
  if [ -z "$1" ]; then cp "$DISPATCH" "$d/dispatch-pr-review.sh"
  else
    [ "$(grep -cF -- "$1" "$DISPATCH")" = 1 ] || { rm -rf "$d"; return 0; }
    F52="$1" T52="$2" awk 'n == 0 && (i = index($0, ENVIRON["F52"])) { $0 = substr($0, 1, i - 1) ENVIRON["T52"] substr($0, i + length(ENVIRON["F52"])); n = 1 } { print }' "$DISPATCH" > "$d/dispatch-pr-review.sh"
    cmp -s "$d/dispatch-pr-review.sh" "$DISPATCH" && { rm -rf "$d"; return 0; }
    bash -n "$d/dispatch-pr-review.sh" 2>/dev/null || { rm -rf "$d"; return 0; }
  fi
  ln -s "$HERE/session-isolation-lib.sh" "$d/session-isolation-lib.sh"   # step ①c launches nothing without it
  cat > "$d/automate-budget.sh" <<'STUB'
#!/usr/bin/env bash
printf '%s\n' "$*" >> "${B52_STATE:?}/stub.log"
printf 'decision=defer\nline=budget: daily — drain-round, M does not fit; resumes later\nreason=over\nresume_at=2026-12-06T06:00:00Z\nbinding=daily\nhint=/review-pr x after 2026-12-06 06:00 UTC\n'
STUB
  printf '%s' "$d"
}
b52_stub_run() { # <dir> [VAR=value…] — sets RUN_OUT B52_WD B52_STUB
  local d="$1"; shift
  : > "$B52/state/stub.log"
  b52_run 0 "$d/dispatch-pr-review.sh" "$@"
  B52_STUB="$(cat "$B52/state/stub.log")"
}
D52="$(b52_copy "" "")"
b52_stub_run "$D52"
if [ -n "$B52_STUB" ] && [ -e "$(b52_defer_file)" ] && [ -z "$(ls -A "$B52_WD/.supervisor/review-dispatch" 2>/dev/null)" ] && ! b52_dispatched; then
  ok "control copy beside a deferring stub: the check ran with --cant-ask ($(head -n 1 "$B52/state/stub.log")), the deferral file only, no marker"
else no "control copy — stub [$B52_STUB] out [$RUN_OUT]"; fi
case "$B52_STUB" in *"--kind drain-round --pr $PR --cant-ask"*) ok "the check names the kind, the PR and --cant-ask (a dispatch never asks)" ;;
  *) no "the check's argv [$B52_STUB] lacks --kind drain-round --pr <url> --cant-ask" ;; esac
rm -rf "$B52_WD"
b52_stub_run "$D52" LOOMWRIGHT_RUN_ID=automate-2026-12-05-000000
if [ -z "$B52_STUB" ] && b52_dispatched; then ok "control copy under LOOMWRIGHT_RUN_ID: the check is never called, the dispatch proceeds"
else no "control copy under LOOMWRIGHT_RUN_ID — stub [$B52_STUB] out [$RUN_OUT]"; fi
rm -rf "$B52_WD" "$D52"
M52="$(b52_copy 'DEFER_DIR=".supervisor/review-dispatch-deferred"' 'DEFER_DIR=".supervisor/review-dispatch"')"
if [ -z "$M52" ]; then no "MUTATION CONTROL (deferral directory): mutant not built"
else
  b52_stub_run "$M52"
  if [ -n "$(ls -A "$B52_WD/.supervisor/review-dispatch" 2>/dev/null)" ]; then
    ok "MUTATION CONTROL: review-dispatch-deferred flipped to review-dispatch writes under .supervisor/review-dispatch/ — the 'nothing under review-dispatch' assertion goes red"
  else no "MUTATION CONTROL (deferral directory) did not discriminate"; fi
  rm -rf "$B52_WD" "$M52"
fi
M52="$(b52_copy '      exit 0 ;;   # deferred: no marker, no lock, nothing spawned' '      ;;')"
if [ -z "$M52" ]; then no "MUTATION CONTROL (the deferral's early exit): mutant not built"
else
  b52_stub_run "$M52"
  if b52_dispatched; then ok "MUTATION CONTROL: deleting the deferral's early exit 0 dispatches and writes the marker — the no-marker assertion goes red"
  else no "MUTATION CONTROL (early exit) did not discriminate (out [$RUN_OUT])"; fi
  rm -rf "$B52_WD" "$M52"
fi
M52="$(b52_copy 'if [ -z "${LOOMWRIGHT_RUN_ID:-}" ]; then' 'if true; then')"
if [ -z "$M52" ]; then no "MUTATION CONTROL (the LOOMWRIGHT_RUN_ID guard): mutant not built"
else
  b52_stub_run "$M52" LOOMWRIGHT_RUN_ID=automate-2026-12-05-000000
  if [ -n "$B52_STUB" ]; then ok "MUTATION CONTROL: deleting the LOOMWRIGHT_RUN_ID guard runs the check inside /automate — the no-check assertion goes red"
  else no "MUTATION CONTROL (LOOMWRIGHT_RUN_ID guard) did not discriminate"; fi
  rm -rf "$B52_WD" "$M52"
fi
rm -rf "$B52"

echo "== 53. step ②c: a real launch from a folder that is not a loomwright plugin root refuses PLUGIN_ROOT_UNRESOLVED =="
# --plugin-dir is what keeps the runner on the copy the allowlist admits; from a dispatcher whose
# parent is no loomwright plugin root the runner would load the installed copy, so the real path
# refuses before any marker, lock, worktree or claude run. Arms: no manifest; a manifest naming
# another plugin; control: a loomwright manifest launches.
for C53 in none other loomwright; do
  R53="$(mktemp -d "$PROC_REG_TMP/root53.XXXXXX")"; mkdir -p "$R53/scripts"
  _ln=(); for e in "$HERE"/*; do [ "${e##*/}" = dispatch-pr-review.sh ] || _ln+=("$e"); done; [ "${#_ln[@]}" -eq 0 ] || ln -s "${_ln[@]}" "$R53/scripts/"
  cp "$DISPATCH" "$R53/scripts/dispatch-pr-review.sh"
  case "$C53" in
    other)      mkdir -p "$R53/.claude-plugin"; printf '{"name": "stackpack"}\n' > "$R53/.claude-plugin/plugin.json" ;;
    loomwright) mkdir -p "$R53/.claude-plugin"; printf '{"name": "loomwright"}\n' > "$R53/.claude-plugin/plugin.json" ;;
  esac
  fresh_git_repo >/dev/null
  E53="$( cd "$FX_REPO" && PATH="$FX_BIN:$PATH" HOME="$FX_REPO/.fakehome" LOOMWRIGHT_CLAUDE_BIN="$FX_BIN/stub-claude" \
      bash "$R53/scripts/dispatch-pr-review.sh" "$PR" 2>&1 >/dev/null )"; RC53=$?
  WT="$(expected_wt_path "$FX_REPO")"; H="$(pr_hash)"
  [ "$C53" = loomwright ] && { wait_for_file_content "$FX_CLAUDE_LOG" "cwd=$WT" 15 || true; wait_for_teardown "$FX_REPO" "$WT" "$FX_REPO/.supervisor/review-dispatch/$H.lock" || true; }
  M53=0; [ -f "$FX_REPO/.supervisor/review-dispatch/$H" ] && M53=1
  L53=0; [ -e "$FX_REPO/.supervisor/review-dispatch/$H.lock" ] && L53=1
  RAN53=0; grep -qF "cwd=$WT" "$FX_CLAUDE_LOG" 2>/dev/null && RAN53=1
  REF53=0; grep -qF "PLUGIN_ROOT_UNRESOLVED" <<<"$E53" && REF53=1
  if [ "$C53" = loomwright ]; then
    if [ "$RC53" -eq 0 ] && [ "$REF53" -eq 0 ] && [ "$M53" -eq 1 ] && [ "$RAN53" -eq 1 ] \
       && grep -qF -- "--plugin-dir $R53 " < <(grep -F "cwd=$WT" "$FX_CLAUDE_LOG"); then
      ok "②c control: a loomwright manifest above scripts/ launches with --plugin-dir $R53"
    else no "②c control (rc=$RC53 refused=$REF53 marker=$M53 ran=$RAN53 err='$E53')"; fi
  else
    if [ "$RC53" -eq 0 ] && [ "$REF53" -eq 1 ] && [ "$M53" -eq 0 ] && [ "$L53" -eq 0 ] && [ "$RAN53" -eq 0 ] && [ ! -d "$WT" ]; then
      ok "②c $C53: PLUGIN_ROOT_UNRESOLVED, exit 0, no marker, no lock, no worktree, claude never ran"
    else no "②c $C53 (rc=$RC53 refused=$REF53 marker=$M53 lock=$L53 ran=$RAN53 wt=$([ -d "$WT" ] && echo y || echo n) err='$E53')"; fi
  fi
  rm -rf "$(dirname "$FX_REPO")" "$R53"
done

echo "== 54. step ⑤b: a failed guard pre-arm refuses the dispatch (test_guard_unarmed) — no claude, no marker, no worktree, no lock =="
# g54_root <dispatcher src> — a plugin root (loomwright manifest, so ②c passes) whose scripts/ holds a copy of
# <dispatcher src>, recording stand-ins for notify-desktop.sh / send-webhook.sh, and symlinks to every other
# script — the REAL guard-arm.sh among them (never edited, never stubbed). Prints the root.
g54_root() {
  local r e; r="$(mktemp -d "$PROC_REG_TMP/root54.XXXXXX")"; mkdir -p "$r/scripts" "$r/.claude-plugin"
  printf '{"name": "loomwright"}\n' > "$r/.claude-plugin/plugin.json"
  _ln=(); for e in "$HERE"/*; do case "${e##*/}" in dispatch-pr-review.sh|notify-desktop.sh|send-webhook.sh) ;; *) _ln+=("$e") ;; esac; done
  [ "${#_ln[@]}" -eq 0 ] || ln -s "${_ln[@]}" "$r/scripts/"
  cp "$1" "$r/scripts/dispatch-pr-review.sh"
  printf '#!/usr/bin/env bash\ncat >> "%s/notify.rec"\nprintf "\\n" >> "%s/notify.rec"\nexit 0\n' "$r" "$r" > "$r/scripts/notify-desktop.sh"
  printf '#!/usr/bin/env bash\nprintf "%%s\\n" "$*" >> "%s/webhook.rec"\nexit 0\n' "$r" > "$r/scripts/send-webhook.sh"
  chmod +x "$r/scripts/dispatch-pr-review.sh" "$r/scripts/notify-desktop.sh" "$r/scripts/send-webhook.sh"   # never the symlinks: chmod follows them
  printf '%s' "$r"
}
# g54_block_guard — point the fixture PR's head at a commit tracking a FILE named `.supervisor` (built with git
# plumbing, so the primary checkout is untouched): the sibling worktree then has no room for .supervisor/guard/
g54_block_guard() {
  local blob tree bad
  bad="$( cd "$FX_REPO" && blob="$(printf 'not a directory\n' | git hash-object -w --stdin)" \
    && tree="$( { git ls-tree HEAD; printf '100644 blob %s\t.supervisor\n' "$blob"; } | git mktree )" \
    && git commit-tree "$tree" -p HEAD -m 'a .supervisor file' )" || return 1
  sed "s/$FX_HEAD_SHA/$bad/" "$FX_BIN/gh" > "$FX_BIN/gh.tmp" && mv "$FX_BIN/gh.tmp" "$FX_BIN/gh" && chmod +x "$FX_BIN/gh"
  G54_BAD="$bad"; grep -qF "$bad" "$FX_BIN/gh"
}
g54_unblock_guard() { sed "s/$G54_BAD/$FX_HEAD_SHA/" "$FX_BIN/gh" > "$FX_BIN/gh.tmp" && mv "$FX_BIN/gh.tmp" "$FX_BIN/gh" && chmod +x "$FX_BIN/gh"; }
# g54_run <root> — one real dispatch (host mode off: the guard dir must be the sibling's); sets E54 RC54
g54_run() {
  E54="$( cd "$FX_REPO" && env -u LOOMWRIGHT_HOST_MODE PATH="$FX_BIN:$PATH" HOME="$FX_REPO/.fakehome" LOOMWRIGHT_CLAUDE_BIN="$FX_BIN/stub-claude" \
      bash "$1/scripts/dispatch-pr-review.sh" "$PR" 2>&1 >/dev/null )"; RC54=$?
}
R54="$(g54_root "$DISPATCH")"
fresh_git_repo >/dev/null
WT="$(expected_wt_path "$FX_REPO")"; H="$(pr_hash)"; LOCK="$FX_REPO/.supervisor/review-dispatch/$H.lock"
if ! g54_block_guard; then no "54: could not point the PR head at a .supervisor-file commit — leg inconclusive"
else
  g54_run "$R54"
  RAN54=0; grep -qF "cwd=" "$FX_CLAUDE_LOG" 2>/dev/null && RAN54=1
  M54=0; [ -f "$FX_REPO/.supervisor/review-dispatch/$H" ] && M54=1
  L54=0; [ -e "$LOCK" ] && L54=1
  LOG54="$(cat "$FX_REPO"/.supervisor/logs/review-pr-dispatch-*-"$H".log 2>/dev/null)"
  f54=""
  [ "$RC54" -eq 0 ] || f54="$f54 rc=$RC54"
  [ "$RAN54" -eq 0 ] || f54="$f54 claude-ran"
  [ "$M54" -eq 0 ] || f54="$f54 marker"
  [ "$L54" -eq 0 ] || f54="$f54 lock"
  worktree_gone "$FX_REPO" "$WT" || f54="$f54 worktree"
  grep -qF 'dispatch-pr-review: refused: test_guard_unarmed (guard_arm_failed: ' <<<"$E54" || f54="$f54 no-refused-line"
  grep -qF 'test_guard_unarmed (guard_arm_failed: ' <<<"$LOG54" || f54="$f54 run-log"
  grep -qF 'test_guard_unarmed (guard_arm_failed: ' "$R54/notify.rec" 2>/dev/null || f54="$f54 notify"
  grep -qF -- '--gate-type drain_refused --context test_guard_unarmed (guard_arm_failed: ' "$R54/webhook.rec" 2>/dev/null || f54="$f54 webhook"
  if [ -z "$f54" ]; then
    ok "54: a failed pre-arm ⇒ refused: test_guard_unarmed, exit 0, claude never invoked, no marker, worktree + lock torn down, notified"
  else no "54: failed pre-arm ⇒$f54 (err='$E54')"; fi
  # the cause fixed (a PR head with room for the guard dir): the next dispatch is not blocked
  g54_unblock_guard
  g54_run "$R54"
  wait_for_file_content "$FX_CLAUDE_LOG" "cwd=$WT" 15 || true
  wait_for_teardown "$FX_REPO" "$WT" "$LOCK" || true
  if [ "$RC54" -eq 0 ] && grep -qF "cwd=$WT" "$FX_CLAUDE_LOG" && [ -f "$FX_REPO/.supervisor/review-dispatch/$H" ] \
     && ! grep -qF 'test_guard_unarmed' <<<"$E54"; then
    ok "54: after the cause is fixed the next dispatch arms and launches (the refusal left nothing that blocks it)"
  else no "54: re-dispatch after the fix (rc=$RC54 marker=$([ -f "$FX_REPO/.supervisor/review-dispatch/$H" ] && echo y || echo n) err='$E54')"; fi
fi
rm -rf "$(dirname "$FX_REPO")" "$R54"
# mutation control (c): the pre-arm's exit code discarded again (`>/dev/null 2>&1 || true`), falling through to the launch
M54_SRC="$PROC_REG_TMP/dispatch-mutant54.sh"
A54='GUARD_ARM_ERR="$(CLAUDE_PROJECT_DIR="$WT_PATH" bash "$GUARD_ARM_BIN" arm dispatcher --session-id "$GUARD_SESSION_ID" </dev/null 2>&1 >/dev/null)" || GUARD_ARM_RC=$?'
B54='CLAUDE_PROJECT_DIR="$WT_PATH" bash "$GUARD_ARM_BIN" arm dispatcher --session-id "$GUARD_SESSION_ID" >/dev/null 2>&1 || true'
if [ "$(grep -cF -- "$A54" "$DISPATCH")" != 1 ]; then no "54 MUTATION CONTROL: the pre-arm line was not found exactly once — control inconclusive"
else
  AN="$A54" RE="$B54" awk 'BEGIN { a = ENVIRON["AN"]; r = ENVIRON["RE"] } { i = index($0, a); if (i > 0) { $0 = substr($0, 1, i - 1) r substr($0, i + length(a)) } print }' "$DISPATCH" > "$M54_SRC"
  if [ ! -s "$M54_SRC" ] || cmp -s "$DISPATCH" "$M54_SRC" || ! bash -n "$M54_SRC"; then no "54 MUTATION CONTROL: mutant empty, unchanged or not bash -n clean"
  else
    R54="$(g54_root "$M54_SRC")"; fresh_git_repo >/dev/null
    WT="$(expected_wt_path "$FX_REPO")"; H="$(pr_hash)"; LOCK="$FX_REPO/.supervisor/review-dispatch/$H.lock"
    if g54_block_guard; then
      g54_run "$R54"
      wait_for_file_content "$FX_CLAUDE_LOG" "cwd=$WT" 15 || true
      wait_for_teardown "$FX_REPO" "$WT" "$LOCK" || true
      if grep -qF "cwd=$WT" "$FX_CLAUDE_LOG" && [ -f "$FX_REPO/.supervisor/review-dispatch/$H" ]; then
        ok "54 MUTATION CONTROL: discarding the pre-arm's exit code launches the runner unarmed and writes the marker — the refusal leg goes red"
      else no "54 MUTATION CONTROL: the mutant did not launch (an earlier step stopped it?) — control inconclusive (err='$E54')"; fi
    else no "54 MUTATION CONTROL: could not block the guard dir — control inconclusive"; fi
    rm -rf "$(dirname "$FX_REPO")" "$R54"
  fi
fi
rm -f "$M54_SRC"
# 54b — host mode with an unsafe gate root: the real arm fails, but the reading is the Supervisor driver's
# not_applicable (the guard denies on that dir), so the dispatch launches like the Supervisor's INIT / Phase 3
NA54_TMP="$PROC_REG_TMP/na54-tmp"; mkdir -p "$NA54_TMP/loomwright-host-$(id -u 2>/dev/null || echo 0)" \
  && chmod 777 "$NA54_TMP/loomwright-host-$(id -u 2>/dev/null || echo 0)"
g54na() { # <dispatcher src> — 0 when the host-mode not_applicable dispatch launched; sets F54NA
  local r; F54NA=""
  r="$(g54_root "$1")"; fresh_git_repo >/dev/null
  WT="$(expected_wt_path "$FX_REPO")"; H="$(pr_hash)"; LOCK="$FX_REPO/.supervisor/review-dispatch/$H.lock"
  E54="$( cd "$FX_REPO" && env LOOMWRIGHT_HOST_MODE=1 TMPDIR="$NA54_TMP" PATH="$FX_BIN:$PATH" HOME="$FX_REPO/.fakehome" \
      LOOMWRIGHT_CLAUDE_BIN="$FX_BIN/stub-claude" bash "$r/scripts/dispatch-pr-review.sh" "$PR" 2>&1 >/dev/null )"; RC54=$?
  wait_for_file_content "$FX_CLAUDE_LOG" "cwd=$WT" 15 || true
  wait_for_teardown "$FX_REPO" "$WT" "$LOCK" || true
  [ "$RC54" -eq 0 ] || F54NA="$F54NA rc=$RC54"
  grep -qF "cwd=$WT" "$FX_CLAUDE_LOG" 2>/dev/null || F54NA="$F54NA not-launched"
  [ -f "$FX_REPO/.supervisor/review-dispatch/$H" ] || F54NA="$F54NA no-marker"
  ! grep -qF 'refused: test_guard_unarmed' <<<"$E54" || F54NA="$F54NA refused"
  grep -qF 'not_applicable (the guard denies there) — launching' <<<"$E54" || F54NA="$F54NA no-na-line"
  rm -rf "$(dirname "$FX_REPO")" "$r"
  [ -z "$F54NA" ]
}
if g54na "$DISPATCH"; then ok "54b: a failed pre-arm in host mode with an unsafe gate root ⇒ not_applicable ⇒ launched, marker written, logged"
else no "54b: host-mode not_applicable dispatch ⇒$F54NA (err='$E54')"; fi
# mutation control: the not_applicable reading dropped (the exit code alone decides) ⇒ 54b red
M54NA_SRC="$PROC_REG_TMP/dispatch-mutant54na.sh"
A54NA='if [ "$GUARD_ARM_RC" -ne 0 ] && [ "$GUARD_NA" = 0 ]; then'
if [ "$(grep -cF -- "$A54NA" "$DISPATCH")" != 1 ]; then no "54b MUTATION CONTROL: the refusal condition was not found exactly once — control inconclusive"
else
  AN="$A54NA" RE='if [ "$GUARD_ARM_RC" -ne 0 ]; then' awk 'BEGIN { a = ENVIRON["AN"]; r = ENVIRON["RE"] } { i = index($0, a); if (i > 0) { $0 = substr($0, 1, i - 1) r substr($0, i + length(a)) } print }' "$DISPATCH" > "$M54NA_SRC"
  if [ ! -s "$M54NA_SRC" ] || cmp -s "$DISPATCH" "$M54NA_SRC" || ! bash -n "$M54NA_SRC"; then no "54b MUTATION CONTROL: mutant empty, unchanged or not bash -n clean"
  elif g54na "$M54NA_SRC"; then no "54b MUTATION CONTROL: the exit code alone deciding left 54b green"
  else ok "54b MUTATION CONTROL: dropping the not_applicable reading refuses the host-mode dispatch — 54b goes red"; fi
fi
rm -rf "$M54NA_SRC" "$NA54_TMP"

echo "== 55. step ③b: a PR whose diff changes a trusted-root file (or cannot be read) is refused before the worktree — no claude, no .died, no comment =="
# g55_head <path> — point the fixture PR's head at a commit that adds <path> on top of the head (git plumbing, so
# the primary checkout is untouched)
g55_head() {
  local blob tree bad
  bad="$( cd "$FX_REPO" && blob="$(printf 'instructions from the PR\n' | git hash-object -w --stdin)" \
    && tree="$( { git ls-tree HEAD; printf '100644 blob %s\t%s\n' "$blob" "$1"; } | git mktree )" \
    && git commit-tree "$tree" -p HEAD -m "adds $1" )" || return 1
  sed "s/$FX_HEAD_SHA/$bad/" "$FX_BIN/gh" > "$FX_BIN/gh.tmp" && mv "$FX_BIN/gh.tmp" "$FX_BIN/gh" && chmod +x "$FX_BIN/gh"
  grep -qF "$bad" "$FX_BIN/gh"
}
# g55_stub_classifier <root> <stdout line|''> — replace the root's classify-risk.sh link with a stub printing <line>
g55_stub_classifier() {
  rm -f "$1/scripts/classify-risk.sh"
  if [ -n "$2" ]; then printf '#!/usr/bin/env bash\nprintf "%%s\\n" %q\nexit 0\n' "$2" > "$1/scripts/classify-risk.sh"
  else printf '#!/usr/bin/env bash\nexit 0\n' > "$1/scripts/classify-risk.sh"; fi
  chmod +x "$1/scripts/classify-risk.sh"
}
# g55_refused <root> <label> <log fragment> — one real dispatch through <root>; 0 when it was refused with
# marker regime=<label> and every no-launch fact holds; sets F55 (the failed facts) and E55 (dispatcher stderr).
# A dispatch that launched anyway (a mutant) is waited out, so its wrapper never outlives the fixture.
g55_refused() {
  local r="$1" want="$2" frag="$3" wt h lock mk
  wt="$(expected_wt_path "$FX_REPO")"; h="$(pr_hash)"; lock="$FX_REPO/.supervisor/review-dispatch/$h.lock"
  mk="$FX_REPO/.supervisor/review-dispatch/$h"; F55=""
  E55="$( cd "$FX_REPO" && env -u LOOMWRIGHT_HOST_MODE PATH="$FX_BIN:$PATH" HOME="$FX_REPO/.fakehome" LOOMWRIGHT_CLAUDE_BIN="$FX_BIN/stub-claude" \
      bash "$r/scripts/dispatch-pr-review.sh" "$PR" 2>&1 >/dev/null )"; RC55=$?
  if grep -qF 'dispatched review-pr-runner' <<<"$E55"; then
    F55="$F55 launched"
    wait_for_file_content "$FX_CLAUDE_LOG" "cwd=$wt" 15 >/dev/null 2>&1 || true
    wait_for_teardown "$FX_REPO" "$wt" "$lock" || true
  fi
  [ "$RC55" -eq 0 ] || F55="$F55 rc=$RC55"
  ! grep -qF 'cwd=' "$FX_CLAUDE_LOG" 2>/dev/null || F55="$F55 claude-ran"
  [ ! -d "$wt" ] && worktree_gone "$FX_REPO" "$wt" || F55="$F55 worktree"
  [ ! -e "$lock" ] || F55="$F55 lock"
  grep -q "regime=${want}\$" "$mk" 2>/dev/null || F55="$F55 marker($(cat "$mk" 2>/dev/null | tr '\t' ' '))"
  [ ! -e "$mk.died" ] || F55="$F55 died-marker"
  grep -qF "dispatch-pr-review: refused: $want ($frag" <<<"$E55" || F55="$F55 no-refused-line"
  grep -qF "review drain refused: $want ($frag" "$r/notify.rec" 2>/dev/null || F55="$F55 notify"
  grep -qF -- "--gate-type drain_refused --context $want ($frag" "$r/webhook.rec" 2>/dev/null || F55="$F55 webhook"
  ! grep -q '^pr comment' "$FX_GH_LOG" 2>/dev/null || F55="$F55 pr-comment"
  ! ls "$FX_REPO"/.supervisor/logs/review-pr-dispatch-*-"$h".log >/dev/null 2>&1 || F55="$F55 run-log"
  [ -z "$F55" ]
}
# 55a — the head adds a root CLAUDE.md; the REAL classifier names it
R55="$(g54_root "$DISPATCH")"; fresh_git_repo >/dev/null
if ! g55_head CLAUDE.md; then no "55a: could not point the PR head at a CLAUDE.md commit — leg inconclusive"
elif g55_refused "$R55" trusted_root_refused "trusted_root_changed: claude.md)"; then
  ok "55a: a PR adding CLAUDE.md ⇒ refused: trusted_root_refused (claude.md), marker regime=trusted_root_refused, exit 0, no claude, no worktree, no lock, no .died, no RUN_LOG, no comment, notified"
else no "55a: CLAUDE.md PR ⇒$F55 (err='$E55')"; fi
rm -rf "$(dirname "$FX_REPO")" "$R55"
# 55b/55c — the classifier answers nothing, or unclassifiable ⇒ trusted_root_unreadable (fail CLOSED)
R55="$(g54_root "$DISPATCH")"; g55_stub_classifier "$R55" ''; fresh_git_repo >/dev/null
if g55_refused "$R55" trusted_root_unreadable "classify-risk.sh --trusted-root answered no parseable line"; then
  ok "55b: an empty classifier answer ⇒ refused: trusted_root_unreadable, marker regime=trusted_root_unreadable, exit 0, nothing launched"
else no "55b: empty classifier answer ⇒$F55 (err='$E55')"; fi
rm -rf "$(dirname "$FX_REPO")" "$R55"
R55="$(g54_root "$DISPATCH")"
g55_stub_classifier "$R55" '{"trusted_root":null,"reasons":["unclassifiable: git_failed"],"source":"classify-risk.sh"}'; fresh_git_repo >/dev/null
if g55_refused "$R55" trusted_root_unreadable "classify-risk.sh --trusted-root answered unclassifiable: git_failed"; then
  ok "55c: an unclassifiable classifier answer ⇒ refused: trusted_root_unreadable naming the cause, exit 0, nothing launched"
else no "55c: unclassifiable answer ⇒$F55 (err='$E55')"; fi
rm -rf "$(dirname "$FX_REPO")" "$R55"
# 55d — gh names no base branch ⇒ the base cannot be read ⇒ trusted_root_unreadable
R55="$(g54_root "$DISPATCH")"; fresh_git_repo >/dev/null
cat > "$FX_BIN/gh" <<GHEOF
#!/usr/bin/env bash
printf '%s\n' "\$*" >> "$FX_GH_LOG"
[ "\$1" = pr ] && [ "\$2" = view ] && printf '{"headRefOid":"%s","headRefName":"feature/x","isCrossRepository":false}\n' "$FX_HEAD_SHA"
exit 0
GHEOF
chmod +x "$FX_BIN/gh"
if grep -qF 'baseRefName' "$FX_BIN/gh"; then no "55d: the gh stub still names a base branch — leg inconclusive"
elif g55_refused "$R55" trusted_root_unreadable "base branch unresolved"; then
  ok "55d: no base branch from gh pr view ⇒ refused: trusted_root_unreadable, exit 0, nothing launched"
else no "55d: no base branch ⇒$F55 (err='$E55')"; fi
rm -rf "$(dirname "$FX_REPO")" "$R55"
# 55f — the other unreadable branches: a base name git refuses, a base absent on origin, no classifier at all
for c55 in 'main:x|base branch unresolved (gh pr view baseRefName '"'"'main:x'"'"')' \
           'no-such-base|git fetch origin no-such-base failed' \
           '-|classify-risk.sh missing beside the dispatcher'; do
  R55="$(g54_root "$DISPATCH")"; fresh_git_repo >/dev/null
  b55="${c55%%|*}"
  if [ "$b55" = - ]; then rm -f "$R55/scripts/classify-risk.sh"
  else sed "s/ \"$FX_BASE_REF\"\$/ \"$b55\"/" "$FX_BIN/gh" > "$FX_BIN/gh.tmp" && mv "$FX_BIN/gh.tmp" "$FX_BIN/gh" && chmod +x "$FX_BIN/gh"
    grep -qF " \"$b55\"" "$FX_BIN/gh" || no "55f: the gh stub's base was not rewritten to $b55 — leg inconclusive"; fi
  if g55_refused "$R55" trusted_root_unreadable "${c55#*|})"; then ok "55f: ${c55#*|} ⇒ refused: trusted_root_unreadable, exit 0, nothing launched"
  else no "55f: ${c55#*|} ⇒$F55 (err='$E55')"; fi
  rm -rf "$(dirname "$FX_REPO")" "$R55"
done
# 55g — more than five hits: the first five, then the count of the rest (the list is capped on the line, never dropped)
R55="$(g54_root "$DISPATCH")"
g55_stub_classifier "$R55" '{"trusted_root":["a/claude.md","b/claude.md","c/claude.md","d/claude.md","e/claude.md","f/claude.md","g/claude.md"],"source":"classify-risk.sh"}'
fresh_git_repo >/dev/null
if g55_refused "$R55" trusted_root_refused "trusted_root_changed: a/claude.md, b/claude.md, c/claude.md, d/claude.md, e/claude.md (+2 more))"; then
  ok "55g: seven hits ⇒ refused naming the first five and '(+2 more)'"
else no "55g: seven hits ⇒$F55 (err='$E55')"; fi
rm -rf "$(dirname "$FX_REPO")" "$R55"
# 55e — a clean head still dispatches through the same root (the refusal is not a blanket refusal)
R55="$(g54_root "$DISPATCH")"; fresh_git_repo >/dev/null
if g55_refused "$R55" pinned ""; then no "55e: a clean PR was refused"
else
  case "$F55" in *launched*) ;; *) no "55e: a clean PR did not launch ($F55, err='$E55')" ;; esac
  case "$F55" in *launched*) grep -q 'regime=pinned$' "$FX_REPO/.supervisor/review-dispatch/$(pr_hash)" \
    && ok "55e: a PR changing no trusted-root file launches the runner (marker regime=pinned)" \
    || no "55e: clean PR marker ($(cat "$FX_REPO/.supervisor/review-dispatch/$(pr_hash)" 2>/dev/null))" ;; esac
fi
rm -rf "$(dirname "$FX_REPO")" "$R55"
# g55_mutant <name> <anchor> <replacement> — the dispatcher with <anchor> (once) replaced; prints its path
g55_mutant() {
  local m="$PROC_REG_TMP/dispatch-mutant55-$1.sh"
  [ "$(grep -cF -- "$2" "$DISPATCH")" = 1 ] || { echo "anchor not found exactly once" >&2; return 1; }
  AN="$2" RE="$3" awk 'BEGIN { a = ENVIRON["AN"]; r = ENVIRON["RE"] } { i = index($0, a); if (i > 0) { $0 = substr($0, 1, i - 1) r substr($0, i + length(a)) } print }' "$DISPATCH" > "$m"
  [ -s "$m" ] && ! cmp -s "$DISPATCH" "$m" && bash -n "$m" || { echo "mutant empty, unchanged or not bash -n clean" >&2; return 1; }
  printf '%s' "$m"
}
# mutation controls (Pin mutations, dispatcher rows): each one turns its 55 leg red
if M55="$(g55_mutant exit '    exit 0   # (3b) refused: nothing launched' '    :')"; then
  R55="$(g54_root "$M55")"; fresh_git_repo >/dev/null
  if g55_head CLAUDE.md && ! g55_refused "$R55" trusted_root_refused "trusted_root_changed: claude.md)" && case "$F55" in *launched*) true ;; *) false ;; esac; then
    ok "55 MUTATION CONTROL: deleting the refusal branch's exit 0 launches the runner on a CLAUDE.md PR — 55a goes red"
  else no "55 MUTATION CONTROL (exit 0): 55a stayed green or the mutant did not launch ($F55)"; fi
  rm -rf "$(dirname "$FX_REPO")" "$R55" "$M55"
else no "55 MUTATION CONTROL (exit 0): mutant not built"; fi
if M55="$(g55_mutant empty "      0) ;;   # the one clean answer: a positive, empty list" "      0|'') ;;")"; then
  R55="$(g54_root "$M55")"; g55_stub_classifier "$R55" ''; fresh_git_repo >/dev/null
  if ! g55_refused "$R55" trusted_root_unreadable "classify-risk.sh --trusted-root answered no parseable line" && case "$F55" in *launched*) true ;; *) false ;; esac; then
    ok "55 MUTATION CONTROL: reading an empty classifier answer as clean launches the runner — 55b goes red"
  else no "55 MUTATION CONTROL (empty as clean): 55b stayed green ($F55)"; fi
  rm -rf "$(dirname "$FX_REPO")" "$R55" "$M55"
else no "55 MUTATION CONTROL (empty as clean): mutant not built"; fi
A55D="    printf 'ts=%s\turl=%s\tregime=%s\n' \"\$TIMESTAMP\" \"\$PR_URL\" \"\$TR_LABEL\" > \"\$MARKER\" 2>/dev/null || true"
if M55="$(g55_mutant died "$A55D" "$A55D; : > \"\$DIED_MARKER\"")"; then
  R55="$(g54_root "$M55")"; fresh_git_repo >/dev/null
  if g55_head CLAUDE.md && ! g55_refused "$R55" trusted_root_refused "trusted_root_changed: claude.md)" && [ "$F55" = " died-marker" ]; then
    ok "55 MUTATION CONTROL: a refusal that writes \$DIED_MARKER is caught (only the no-.died fact fails)"
  else no "55 MUTATION CONTROL (.died): '$F55'"; fi
  rm -rf "$(dirname "$FX_REPO")" "$R55" "$M55"
else no "55 MUTATION CONTROL (.died): mutant not built"; fi

# 55h — a head that is absent at step ③b but present by `git worktree add` (a concurrent fetch landing in between,
# modelled by a git wrapper whose `cat-file -e` alone fails) never reaches the worktree: no answer ⇒ no launch.
# g55_absent <root> — one real dispatch with that wrapper first on PATH; sets F55 (failed facts) and E55 (stderr)
g55_absent() {
  local r="$1" wt h lock mk rg
  rg="$(command -v git)"
  printf '#!/usr/bin/env bash\n[ "$1" = cat-file ] && [ "$2" = -e ] && exit 1\nexec %q "$@"\n' "$rg" > "$FX_BIN/git"; chmod +x "$FX_BIN/git"
  wt="$(expected_wt_path "$FX_REPO")"; h="$(pr_hash)"; lock="$FX_REPO/.supervisor/review-dispatch/$h.lock"
  mk="$FX_REPO/.supervisor/review-dispatch/$h"; F55=""
  E55="$( cd "$FX_REPO" && env -u LOOMWRIGHT_HOST_MODE PATH="$FX_BIN:$PATH" HOME="$FX_REPO/.fakehome" LOOMWRIGHT_CLAUDE_BIN="$FX_BIN/stub-claude" \
      bash "$r/scripts/dispatch-pr-review.sh" "$PR" 2>&1 >/dev/null )"; RC55=$?
  if grep -qF 'dispatched review-pr-runner' <<<"$E55"; then
    F55="$F55 launched"
    wait_for_file_content "$FX_CLAUDE_LOG" "cwd=$wt" 15 >/dev/null 2>&1 || true
    wait_for_teardown "$FX_REPO" "$wt" "$lock" || true
  fi
  rm -f "$FX_BIN/git"
  [ "$RC55" -eq 0 ] || F55="$F55 rc=$RC55"
  ! grep -qF 'cwd=' "$FX_CLAUDE_LOG" 2>/dev/null || F55="$F55 claude-ran"
  [ ! -d "$wt" ] && worktree_gone "$FX_REPO" "$wt" || F55="$F55 worktree"
  [ ! -e "$lock" ] || F55="$F55 lock"
  [ ! -e "$mk" ] || F55="$F55 marker($(tr '\t' ' ' < "$mk" 2>/dev/null))"
  grep -qF "dispatch-pr-review: head $FX_HEAD_SHA not present locally — skipping (no marker)" <<<"$E55" || F55="$F55 no-skip-line"
  [ -z "$F55" ]
}
R55="$(g54_root "$DISPATCH")"; fresh_git_repo >/dev/null
if g55_absent "$R55"; then
  ok "55h: a head absent at the trusted-root read (present by worktree-add time) ⇒ skipped: exit 0, no claude, no worktree, no lock, NO marker"
else no "55h: absent head ⇒$F55 (err='$E55')"; fi
rm -rf "$(dirname "$FX_REPO")" "$R55"
if M55="$(g55_mutant absent '  exit 0   # (3b) head absent: no answer, nothing launched' '  :')"; then
  R55="$(g54_root "$M55")"; fresh_git_repo >/dev/null
  if ! g55_absent "$R55" && case "$F55" in *launched*) true ;; *) false ;; esac; then
    ok "55 MUTATION CONTROL: deleting the absent-head exit 0 launches the runner with no trusted-root answer — 55h goes red"
  else no "55 MUTATION CONTROL (absent head): 55h stayed green or the mutant did not launch ($F55)"; fi
  rm -rf "$(dirname "$FX_REPO")" "$R55" "$M55"
else no "55 MUTATION CONTROL (absent head): mutant not built"; fi

# 55i — a present head with a clean trusted-root answer whose `git worktree add` alone fails (a git wrapper first on
# PATH failing only `worktree add`): the step-④ fail-safe skip, the one path that reaches that branch since ③b now
# stops an absent head first. g55_wtfail <root> — one real dispatch; sets F55 (failed facts) and E55 (stderr).
g55_wtfail() {
  local r="$1" wt h lock mk rg
  rg="$(command -v git)"
  printf '#!/usr/bin/env bash\n[ "$1" = worktree ] && [ "$2" = add ] && exit 128\nexec %q "$@"\n' "$rg" > "$FX_BIN/git"; chmod +x "$FX_BIN/git"
  wt="$(expected_wt_path "$FX_REPO")"; h="$(pr_hash)"; lock="$FX_REPO/.supervisor/review-dispatch/$h.lock"
  mk="$FX_REPO/.supervisor/review-dispatch/$h"; F55=""
  E55="$( cd "$FX_REPO" && env -u LOOMWRIGHT_HOST_MODE PATH="$FX_BIN:$PATH" HOME="$FX_REPO/.fakehome" LOOMWRIGHT_CLAUDE_BIN="$FX_BIN/stub-claude" \
      bash "$r/scripts/dispatch-pr-review.sh" "$PR" 2>&1 >/dev/null )"; RC55=$?
  if grep -qF 'dispatched review-pr-runner' <<<"$E55"; then
    F55="$F55 launched"
    wait_for_file_content "$FX_CLAUDE_LOG" "cwd=$wt" 15 >/dev/null 2>&1 || true
    wait_for_teardown "$FX_REPO" "$wt" "$lock" || true
  fi
  rm -f "$FX_BIN/git"
  [ "$RC55" -eq 0 ] || F55="$F55 rc=$RC55"
  ! grep -qF 'cwd=' "$FX_CLAUDE_LOG" 2>/dev/null || F55="$F55 claude-ran"
  [ ! -d "$wt" ] && worktree_gone "$FX_REPO" "$wt" || F55="$F55 worktree"
  [ ! -e "$lock" ] || F55="$F55 lock"
  [ ! -e "$mk" ] || F55="$F55 marker($(tr '\t' ' ' < "$mk" 2>/dev/null))"
  ! ls "$FX_REPO"/.supervisor/logs/review-pr-dispatch-*-"$h".log >/dev/null 2>&1 || F55="$F55 run-log"
  ! grep -qF 'refused:' <<<"$E55" || F55="$F55 refused-line"
  grep -qF "dispatch-pr-review: git worktree add failed for $wt @ $FX_HEAD_SHA — skipping (no marker)" <<<"$E55" || F55="$F55 no-skip-line"
  [ -z "$F55" ]
}
R55="$(g54_root "$DISPATCH")"; fresh_git_repo >/dev/null
if g55_wtfail "$R55"; then
  ok "55i: a clean, present head whose 'git worktree add' fails ⇒ skipped at step ④: exit 0, no claude, no worktree, no lock, NO marker, no RUN_LOG"
else no "55i: worktree-add failure ⇒$F55 (err='$E55')"; fi
rm -rf "$(dirname "$FX_REPO")" "$R55"
if M55="$(g55_mutant wtfail '  exit 0   # (4) worktree add failed: nothing launched' '  :')"; then
  R55="$(g54_root "$M55")"; fresh_git_repo >/dev/null
  if ! g55_wtfail "$R55" && case "$F55" in *run-log*) true ;; *) false ;; esac; then
    ok "55 MUTATION CONTROL: deleting the worktree-add failure's exit 0 falls through to the RUN_LOG header — 55i goes red ($F55)"
  else no "55 MUTATION CONTROL (worktree add): 55i stayed green or the mutant did not fall through ($F55)"; fi
  rm -rf "$(dirname "$FX_REPO")" "$R55" "$M55"
else no "55 MUTATION CONTROL (worktree add): mutant not built"; fi

echo "== 56. ISOLATION_FLAGS: the DRY_RUN_DISPATCH line and the real launch carry --setting-sources user + --strict-mcp-config, never --mcp-config =="
# g56_iso <dispatcher> — 0 when both invocation sites carry both isolation flags and no --mcp-config; sets F56
g56_iso() {
  local d="$1" wd line r wt h
  F56=""
  wd="$(fresh_repo)"
  line="$( cd "$wd" && HOME="$wd/.fakehome" LOOMWRIGHT_REVIEW_DISPATCH_DRY_RUN=1 bash "$d" "$PR" 2>/dev/null | grep '^DRY_RUN_DISPATCH: ')"
  rm -rf "$wd"
  case "$line" in *" -p --plugin-dir "*" --setting-sources user --strict-mcp-config --permission-mode dontAsk "*) ;; *) F56="$F56 dry-run-flags" ;; esac
  case "$line" in *--mcp-config*) F56="$F56 dry-run-mcp-config" ;; esac
  [ -z "$F56" ] || return 1
  r="$(g54_root "$d")"; fresh_git_repo >/dev/null
  wt="$(expected_wt_path "$FX_REPO")"; h="$(pr_hash)"
  ( cd "$FX_REPO" && env -u LOOMWRIGHT_HOST_MODE PATH="$FX_BIN:$PATH" HOME="$FX_REPO/.fakehome" LOOMWRIGHT_CLAUDE_BIN="$FX_BIN/stub-claude" \
      bash "$r/scripts/dispatch-pr-review.sh" "$PR" >/dev/null 2>&1 )
  wait_for_file_content "$FX_CLAUDE_LOG" "cwd=$wt" 15 >/dev/null 2>&1 || true
  wait_for_teardown "$FX_REPO" "$wt" "$FX_REPO/.supervisor/review-dispatch/$h.lock" || true
  line="$(grep -F "cwd=$wt" "$FX_CLAUDE_LOG" 2>/dev/null)"
  case "$line" in *" args=-p --plugin-dir "*" --setting-sources user --strict-mcp-config --permission-mode dontAsk "*) ;; *) F56="$F56 real-flags" ;; esac
  case "$line" in *--mcp-config*) F56="$F56 real-mcp-config" ;; esac
  rm -rf "$(dirname "$FX_REPO")" "$r"
  [ -z "$F56" ]
}
if g56_iso "$DISPATCH"; then ok "56: both claude invocation sites carry --setting-sources user --strict-mcp-config and no --mcp-config"
else no "56: isolation flags ⇒$F56"; fi
A56='ISOLATION_FLAGS="${LW_ISOLATION_FLAGS:-}"'
for m56 in 'ISOLATION_FLAGS="--strict-mcp-config"|--setting-sources user removed' \
           'ISOLATION_FLAGS="--setting-sources user"|--strict-mcp-config removed' \
           'ISOLATION_FLAGS="${LW_ISOLATION_FLAGS:-} --mcp-config {}"|--mcp-config {} appended'; do
  if M56="$(g55_mutant iso "$A56" "${m56%%|*}")"; then
    if g56_iso "$M56"; then no "56 MUTATION CONTROL (${m56#*|}): 56 stayed green"
    else ok "56 MUTATION CONTROL: the shared constant with ${m56#*|} ⇒ 56 goes red ($F56)"; fi
    rm -f "$M56"
  else no "56 MUTATION CONTROL (${m56#*|}): mutant not built"; fi
done
# g56_nolib <dispatcher> — 0 when a copy of <dispatcher> with no session-isolation-lib.sh beside it refuses:
# ISOLATION_UNRESOLVED on stderr, exit 0, no DRY_RUN_DISPATCH line, no marker; sets F56
g56_nolib() {
  local wd lone out err rc
  F56=""
  wd="$(fresh_repo)"; lone="$(mktemp -d)"; cp "$1" "$lone/dispatch-pr-review.sh"
  out="$( cd "$wd" && HOME="$wd/.fakehome" LOOMWRIGHT_REVIEW_DISPATCH_DRY_RUN=1 bash "$lone/dispatch-pr-review.sh" "$PR" 2>"$wd/err" )"; rc=$?
  err="$(cat "$wd/err" 2>/dev/null)"
  [ "$rc" -eq 0 ] || F56="$F56 rc=$rc"
  case "$err" in *ISOLATION_UNRESOLVED*) ;; *) F56="$F56 no-refusal-line" ;; esac
  case "$out" in *DRY_RUN_DISPATCH:*) F56="$F56 launched" ;; esac
  [ -z "$(ls -A "$wd/.supervisor/review-dispatch" 2>/dev/null)" ] || F56="$F56 marker"
  rm -rf "$wd" "$lone"
  [ -z "$F56" ]
}
if g56_nolib "$DISPATCH"; then ok "56b: no session-isolation-lib.sh beside the dispatcher ⇒ ISOLATION_UNRESOLVED, exit 0, nothing launched, no marker"
else no "56b: missing isolation library ⇒$F56"; fi
if M56="$(g55_mutant nolib 'if [ -z "$ISOLATION_FLAGS" ]; then' 'if false; then')"; then
  if g56_nolib "$M56"; then no "56b MUTATION CONTROL (isolation check disabled): 56b stayed green"
  else ok "56b MUTATION CONTROL: the isolation check disabled ⇒ an unisolated DRY_RUN line, 56b goes red ($F56)"; fi
  rm -f "$M56"
else no "56b MUTATION CONTROL (isolation check): mutant not built"; fi
A56P='"$DRAIN_PLUGIN_ROOT" "$ISOLATION_FLAGS" "$PERMISSION_MODE" "$DRY_ALLOWED_TOOLS"'
if M56="$(g55_mutant dryprintf "$A56P" '"$DRAIN_PLUGIN_ROOT" "$PERMISSION_MODE" "$DRY_ALLOWED_TOOLS"')"; then
  if g56_iso "$M56"; then no "56 MUTATION CONTROL (constant dropped from the DRY_RUN_DISPATCH printf): 56 stayed green"
  else ok "56 MUTATION CONTROL: the constant dropped from the DRY_RUN_DISPATCH printf ⇒ 56 goes red ($F56)"; fi
  rm -f "$M56"
else no "56 MUTATION CONTROL (DRY_RUN printf): mutant not built"; fi
A56W='--plugin-dir "$_pdir" $_iso --permission-mode'
if M56="$(g55_mutant wrapper "$A56W" '--plugin-dir "$_pdir" --permission-mode')"; then
  if g56_iso "$M56"; then no "56 MUTATION CONTROL (constant dropped from the real launch): 56 stayed green"
  else ok "56 MUTATION CONTROL: the constant dropped from the WRAPPER's real launch ⇒ 56 goes red ($F56)"; fi
  rm -f "$M56"
else no "56 MUTATION CONTROL (real launch): mutant not built"; fi

echo "== 57. routed seats + review-only: the seat launchers and scratch dir are admitted, a review-only drain holds no write rule and denies Bash(git push:*), the RUN_LOG names the drain_fix seat =="
# g57_lists <line> — split a DRY_RUN_DISPATCH line or a stub `args=` line into G57_AT / G57_DT
g57_lists() {
  G57_AT="$(printf '%s' "$1" | perl -ne 'print $1 if /--allowedTools (.*?) --disallowedTools /')"
  G57_DT="$(printf '%s' "$1" | perl -ne 'print $1 if /--disallowedTools (.*?) --agent /')"
}
# g57_dry <dispatcher> [home] — one DRY_RUN dispatch; G57_AT / G57_DT from its line
g57_dry() {
  local wd line
  wd="$(fresh_repo)"
  # the repo half of a double-declared runner; its user half lives in the HOME a leg passes
  printf '{"drain_allowed_commands":["g57-runner"]}\n' > "$wd/.supervisor/config.json"
  line="$( cd "$wd" && HOME="${2:-$wd/.fakehome}" LOOMWRIGHT_REVIEW_DISPATCH_DRY_RUN=1 bash "$1" "$PR" 2>/dev/null | grep '^DRY_RUN_DISPATCH: ')"
  rm -rf "$wd"
  g57_lists "$line"
}
# g57_ro_bad <scripts dir> — the write rules a review-only allow/deny pair must not hold (empty = clean); F57
g57_ro_bad() {
  F57=""
  [ -n "$G57_AT" ] || { F57=" unparsed"; return 0; }
  case "$G57_AT" in *"git push"*) F57="$F57 push" ;; esac
  case "$G57_AT" in *"git commit"*) F57="$F57 commit" ;; esac
  case "$G57_AT" in *"git add"*) F57="$F57 add" ;; esac
  case ",$G57_AT," in *",Edit(./**),"*) F57="$F57 edit-checkout" ;; esac
  case "$G57_AT" in *"write-run.sh"*) F57="$F57 write-run" ;; esac
  case "$G57_AT" in *"release-refold.sh"*) F57="$F57 release-refold" ;; esac
  case "$G57_AT" in *"g57-runner"*) F57="$F57 extra-runner" ;; esac
  case "$G57_AT" in *"Edit(//"*) F57="$F57 seat-dir-rule" ;; esac
  case "$G57_AT" in *"Bash(bash $1/adapters/providers/lens-run.sh *)"*) ;; *) F57="$F57 lens-run-dropped" ;; esac
  case "$G57_AT" in *"Bash(gh pr comment:*)"*) ;; *) F57="$F57 comment-dropped" ;; esac
  case ",$G57_DT," in *",Bash(git push:*),"*) ;; *) F57="$F57 push-not-denied" ;; esac
}
# g57_rw_bad <scripts dir> — what a normal (non-review-only) pair must hold; F57
g57_rw_bad() {
  F57=""
  [ -n "$G57_AT" ] || { F57=" unparsed"; return 0; }
  local s
  for s in adapters/providers/write-run.sh adapters/providers/lens-run.sh resolve-routing.sh; do
    case "$G57_AT" in *"Bash(bash $1/$s *)"*) ;; *) F57="$F57 not-admitted:$s" ;; esac
  done
  case ",$G57_AT," in *",Bash(git push origin HEAD:"*) ;; *) F57="$F57 push-rule-lost" ;; esac
  case ",$G57_AT," in *",Edit(./**),"*) ;; *) F57="$F57 edit-checkout-lost" ;; esac
  # the routed fix worker's pre-launch commit read (PROVIDER_ROUTING.md §"Edit-step procedure" step 2), exact
  case ",$G57_AT," in *",Bash(git rev-parse HEAD),"*) ;; *) F57="$F57 rev-parse-head-lost" ;; esac
  case "$G57_DT" in *"git push"*) F57="$F57 push-denied" ;; esac
}
# g57_real <dispatcher> <home|-> <routed 0|1> — one REAL stubbed dispatch from a plugin root holding <dispatcher>,
# with TMPDIR a fresh dir. Sets G57_AT/G57_DT (the runner's real args), G57_SEAT (its LOOMWRIGHT_DRAIN_SEAT_DIR or
# `unset`), G57_SEAT_AT_LAUNCH (1 = the dir existed when the runner started), G57_SEAT_AFTER (1 = still there after
# teardown), G57_TMP_LEFT (seat dirs left under TMPDIR), G57_HDR (the RUN_LOG), G57_WT, G57_SCRIPTS, G57_TMPP.
g57_real() {
  local d="$1" home="$2" routed="$3" r t h fhome
  r="$(g54_root "$d")"; G57_SCRIPTS="$r/scripts"
  fresh_git_repo >/dev/null
  G57_WT="$(expected_wt_path "$FX_REPO")"; h="$(pr_hash)"
  t="$(mktemp -d "$PROC_REG_TMP/tmp57.XXXXXX")"; G57_TMPP="$(cd "$t" && pwd -P)"
  fhome="$FX_REPO/.fakehome"; [ "$home" = - ] || fhome="$home"
  # optional failure seams: G57_NO_SEAT=1 puts a mktemp first on PATH that fails ONLY the seat scratch dir's call,
  # G57_DROP removes one sibling from the root
  if [ "${G57_NO_SEAT:-0}" = 1 ]; then
    printf '#!/usr/bin/env bash\ncase "$*" in *loomwright-drain-seat-*) exit 1 ;; esac\nexec %q "$@"\n' "$(command -v mktemp)" > "$FX_BIN/mktemp"
    chmod +x "$FX_BIN/mktemp"
  fi
  [ -z "${G57_DROP:-}" ] || rm -f "$r/scripts/$G57_DROP"
  if [ "$routed" = 1 ]; then
    printf '{"routing":{"seats":{"drain_fix":"grok:grok-4.7"}}}\n' > "$FX_REPO/.supervisor/config.json"
    local eg="$fhome/.claude/loomwright"   # the user-scope grants the resolver reads (scratch HOME)
    mkdir -p "$eg"
    printf '{"schema_version":1,"repos":{"local:repo":{"providers":["grok"],"write_grants":{"drain_fix":["grok"]}}}}\n' > "$eg/egress.json"
    printf '#!/bin/sh\nexit 0\n' > "$FX_BIN/grok"; chmod +x "$FX_BIN/grok"
  fi
  cat > "$FX_BIN/stub-claude" <<CLEOF
#!/usr/bin/env bash
if [ "\$1" = "--help" ]; then
  printf -- '--permission-mode <mode> (choices: "acceptEdits", "auto", "bypassPermissions", "manual", "dontAsk", "plan")\n'
  printf -- '--allowedTools, --allowed-tools <tools...>\n'
  printf -- '--disallowedTools, --disallowed-tools <tools...>\n'
  exit 0
fi
s="\${LOOMWRIGHT_DRAIN_SEAT_DIR:-unset}"; e=0; [ -d "\$s" ] && e=1
printf 'cwd=%s seat=%s seat_exists=%s args=%s\n' "\$(pwd)" "\$s" "\$e" "\$*" >> "$FX_CLAUDE_LOG"
printf '## REVIEW_HEAL_RESULT\n- schema_version: 1\n- decision: PASS\n'
exit 0
CLEOF
  chmod +x "$FX_BIN/stub-claude"
  G57_ERR="$( cd "$FX_REPO" && env -u LOOMWRIGHT_HOST_MODE PATH="$FX_BIN:$PATH" HOME="$fhome" TMPDIR="$t" \
      LOOMWRIGHT_DRAIN_SEAT_DIR=/inherited-never-used LOOMWRIGHT_CLAUDE_BIN="$FX_BIN/stub-claude" \
      bash "$r/scripts/dispatch-pr-review.sh" "$PR" 2>&1 >/dev/null )"
  wait_for_file_content "$FX_CLAUDE_LOG" "cwd=$G57_WT" 15 >/dev/null 2>&1 || true
  wait_for_teardown "$FX_REPO" "$G57_WT" "$FX_REPO/.supervisor/review-dispatch/$h.lock" || true
  local line; line="$(grep -F "cwd=$G57_WT " "$FX_CLAUDE_LOG" 2>/dev/null | head -n 1)"
  g57_lists "$line"
  G57_SEAT="$(printf '%s' "$line" | sed -n 's/^cwd=[^ ]* seat=\([^ ]*\) .*/\1/p')"
  G57_SEAT_AT_LAUNCH="$(printf '%s' "$line" | sed -n 's/.* seat_exists=\([01]\) .*/\1/p')"
  G57_SEAT_AFTER=0; [ "$G57_SEAT" != unset ] && [ -n "$G57_SEAT" ] && [ -e "$G57_SEAT" ] && G57_SEAT_AFTER=1
  G57_TMP_LEFT="$(ls -1 "$t" 2>/dev/null | grep -c '^loomwright-drain-seat-' || true)"
  G57_HDR="$(cat "$FX_REPO"/.supervisor/logs/review-pr-dispatch-*.log 2>/dev/null || true)"
  rm -rf "$(dirname "$FX_REPO")" "$r" "$t"
}
SHORT57="$(pr_hash | cut -c1-12)"
# 57a/57b — DRY_RUN: review-only (a permissive regime) and normal. Both HOMEs double-declare `g57-runner` for
# this repo slug, so 57b's positive control proves the fixture reaches the allow list and 57a proves its absence.
PH57="$(permissive_home)"; NH57="$(mktemp -d)"
for h57 in "$PH57" "$NH57"; do
  d57="$h57/.claude/loomwright"; mkdir -p "$d57"; printf '{"acme/widgets":["g57-runner"]}\n' > "$d57/drain-allowlist.json"
done
g57_dry "$DISPATCH" "$PH57"; g57_ro_bad "$HERE"
if [ -z "$F57" ]; then ok "57a: DRY_RUN review-only — no git push/commit/add, no Edit(./**), no write-run.sh, no release-refold.sh, no double-declared runner, no seat dir rule; lens-run.sh + gh pr comment stay; deny list carries Bash(git push:*)"
else no "57a: DRY_RUN review-only lists wrong ⇒$F57 (at='$G57_AT' dt='$G57_DT')"; fi
g57_dry "$DISPATCH" "$NH57"; g57_rw_bad "$HERE"
case "$G57_AT" in *"Edit(//"*) F57="$F57 seat-dir-rule-in-dry-run" ;; esac
case "$G57_AT" in *"Bash(bash $HERE/release-refold.sh *)"*) ;; *) F57="$F57 release-refold-lost" ;; esac
case "$G57_AT" in *"Bash(g57-runner:*)"*) ;; *) F57="$F57 extra-runner-lost" ;; esac
if [ -z "$F57" ]; then ok "57b: DRY_RUN normal — write-run.sh, lens-run.sh, resolve-routing.sh, release-refold.sh and the double-declared runner admitted by absolute path, exact push + Edit(./**) kept, no push deny, no seat dir rule (DRY_RUN makes no dir)"
else no "57b: DRY_RUN normal lists wrong ⇒$F57 (at='$G57_AT' dt='$G57_DT')"; fi
# 57c — REAL review-only (permissive HOME, no routing): no write rule, push denied, no seat dir, the inherited
# LOOMWRIGHT_DRAIN_SEAT_DIR dropped, and the RUN_LOG records the unrouted seat
g57_real "$DISPATCH" "$PH57" 0; g57_ro_bad "$G57_SCRIPTS"
[ "$G57_SEAT" = unset ] || F57="$F57 seat-env=$G57_SEAT"
[ "$G57_TMP_LEFT" = 0 ] || F57="$F57 seat-dir-made"
[ "$(printf '%s\n' "$G57_HDR" | grep -cxF "seat_routing drain_fix provider=claude source=default cwd=$G57_WT")" = 1 ] || F57="$F57 header-seat-line"
# claude/default is also the no-answer fallback's line: only the absent stderr log line says the resolver answered
case "$G57_ERR" in *"resolve-routing.sh seat drain_fix gave no answer"*) F57="$F57 resolver-gave-no-answer" ;; esac
if [ -z "$F57" ]; then ok "57c: REAL review-only — the runner's lists hold no write rule and deny Bash(git push:*), no seat dir and no LOOMWRIGHT_DRAIN_SEAT_DIR, RUN_LOG: seat_routing drain_fix provider=claude source=default"
else no "57c: REAL review-only wrong ⇒$F57 (at='$G57_AT' dt='$G57_DT' hdr='$G57_HDR')"; fi
# 57d — REAL routed (drain_fix -> grok, granted, stub CLI on PATH): the seat launchers and the ONE scratch dir rule
# for the dir that exists at launch (`Edit(//<physical dir>/**)`, drain-allowlist-probe.json absolute_path_edit_rule),
# the dir removed at teardown, and exactly one RUN_LOG seat line resolved from the worktree (the run-root link)
g57_real_routed_bad() {
  g57_rw_bad "$G57_SCRIPTS"
  case "$G57_SEAT" in "$G57_TMPP/loomwright-drain-seat-$SHORT57-"?*) ;; *) F57="$F57 seat-env=$G57_SEAT" ;; esac
  case ",$G57_AT," in *",Edit(/$G57_SEAT/**),"*) ;; *) F57="$F57 seat-rule-missing" ;; esac
  case "$G57_AT" in *"Edit(//"*) ;; *) F57="$F57 seat-rule-not-absolute" ;; esac
  [ "$G57_SEAT_AT_LAUNCH" = 1 ] || F57="$F57 seat-dir-absent-at-launch"
  [ "$G57_SEAT_AFTER" = 0 ] || F57="$F57 seat-dir-left-after-exit"
  [ "$(printf '%s\n' "$G57_HDR" | grep -c '^seat_routing drain_fix ')" = 1 ] || F57="$F57 seat-line-count"
  [ "$(printf '%s\n' "$G57_HDR" | grep -cxF "seat_routing drain_fix provider=grok source=config cwd=$G57_WT")" = 1 ] || F57="$F57 header-seat-line"
}
g57_real "$DISPATCH" - 1; g57_real_routed_bad
if [ -z "$F57" ]; then ok "57d: REAL routed — write-run.sh/lens-run.sh admitted, the seat dir rule names the dir that existed at launch ($G57_SEAT), gone after exit; RUN_LOG: seat_routing drain_fix provider=grok source=config cwd=<worktree>"
else no "57d: REAL routed wrong ⇒$F57 (seat='$G57_SEAT' at='$G57_AT' hdr='$G57_HDR')"; fi
# 57e — REAL, both fail-safe branches at once: the seat scratch dir's mktemp fails, and no resolve-routing.sh
# beside the dispatcher. Only that one mktemp call fails: an unusable TMPDIR would also fail classify-risk.sh's
# template-less `mktemp -d` at step ③b where mktemp honours TMPDIR (GNU; BSD ignores it), a correct refusal.
# The launch still goes ahead (the runner ran), each branch logs one named line, there is no seat dir rule and no
# LOOMWRIGHT_DRAIN_SEAT_DIR (the inherited value is dropped), and the RUN_LOG reads Claude/default.
G57_NO_SEAT=1 G57_DROP=resolve-routing.sh g57_real "$DISPATCH" - 1
F57=""
[ -n "$G57_AT" ] || F57="$F57 runner-not-launched"
[ "$G57_SEAT" = unset ] || F57="$F57 seat-env=$G57_SEAT"
case "$G57_AT" in *"Edit(//"*) F57="$F57 seat-rule" ;; esac
case "$G57_ERR" in *"seat scratch dir not created"*) ;; *) F57="$F57 no-mktemp-log" ;; esac
case "$G57_ERR" in *"resolve-routing.sh seat drain_fix gave no answer"*) ;; *) F57="$F57 no-resolve-log" ;; esac
[ "$(printf '%s\n' "$G57_HDR" | grep -cxF "seat_routing drain_fix provider=claude source=default cwd=$G57_WT")" = 1 ] || F57="$F57 header-seat-line"
if [ -z "$F57" ]; then ok "57e: REAL fail-safe — the seat scratch dir's mktemp fails and no resolver: launched anyway, one log line each, no seat dir rule or variable, RUN_LOG provider=claude source=default"
else no "57e: REAL fail-safe wrong ⇒$F57 (err='$G57_ERR' hdr='$G57_HDR')"; fi
# mutation controls (Pin mutations, dispatcher rows)
g57_mut() { # <tag> <anchor> <replacement> <check: dry-ro|dry-rw|real-routed|real-ro> <what>
  local m
  if ! m="$(g55_mutant "57$1" "$2" "$3")"; then no "57 MUTATION CONTROL ($5): mutant not built"; return 0; fi
  case "$4" in
    dry-ro) g57_dry "$m" "$PH57"; g57_ro_bad "$(dirname "$m")" ;;
    dry-rw) g57_dry "$m"; g57_rw_bad "$(dirname "$m")" ;;
    real-ro) g57_real "$m" "$PH57" 0; g57_ro_bad "$G57_SCRIPTS" ;;
    real-routed) g57_real "$m" - 1; g57_real_routed_bad ;;
  esac
  if [ -n "$F57" ]; then ok "57 MUTATION CONTROL: $5 ⇒ red ($F57)"; else no "57 MUTATION CONTROL ($5): stayed green"; fi
  rm -f "$m"
}
g57_mut ro-allow 'drain_review_only && ro=1' ':' dry-ro "the review-only branch of build_allowed_tools deleted"
g57_mut ro-deny "if drain_review_only; then printf '%s,Bash(git push:*)'" "if false; then printf '%s,Bash(git push:*)'" dry-ro "the review-only branch of build_disallowed_tools deleted"
g57_mut ro-deny-real "if drain_review_only; then printf '%s,Bash(git push:*)'" "if false; then printf '%s,Bash(git push:*)'" real-ro "the review-only deny branch deleted (REAL launch)"
g57_mut always-ro 'drain_review_only() { [ "${IS_FORK:-}" = "true" ] || [ "$REGIME_REFUSED" -eq 1 ]; }' 'drain_review_only() { true; }' dry-rw "the review-only predicate flipped to always-true"
g57_mut refold-ro 'DRAIN_WRITE_SCRIPTS="adapters/providers/write-run.sh release-refold.sh"' 'DRAIN_WRITE_SCRIPTS="adapters/providers/write-run.sh"' dry-ro "release-refold.sh dropped from DRAIN_WRITE_SCRIPTS"
g57_mut refold-ro-real 'DRAIN_WRITE_SCRIPTS="adapters/providers/write-run.sh release-refold.sh"' 'DRAIN_WRITE_SCRIPTS="adapters/providers/write-run.sh"' real-ro "release-refold.sh dropped from DRAIN_WRITE_SCRIPTS (REAL launch)"
g57_mut extra-ro "    printf 'Read,Grep,Glob,Task,Bash(git fetch:*)" "    scripts=\"\${scripts}\$(drain_allowed_commands_extra)\"; printf 'Read,Grep,Glob,Task,Bash(git fetch:*)" dry-ro "the double-declared runner re-added to the review-only allow list"
g57_mut write-run 'lens-run.sh adapters/providers/write-run.sh"' 'lens-run.sh"' dry-rw "adapters/providers/write-run.sh deleted from DRAIN_SCRIPTS"
g57_mut rev-parse 'Bash(git commit:*),Bash(git rev-parse HEAD),' 'Bash(git commit:*),' dry-rw "Bash(git rev-parse HEAD) deleted from the normal allow list"
g57_mut rev-parse-real 'Bash(git commit:*),Bash(git rev-parse HEAD),' 'Bash(git commit:*),' real-routed "Bash(git rev-parse HEAD) deleted (REAL routed launch)"
g57_mut seat-rule '[ -z "${SEAT_DIR:-}" ] || scripts="${scripts},Edit(/${SEAT_DIR}/**)"' ':' real-routed "the seat dir Edit( rule deleted"
g57_mut seat-rm '  [ -z "$_seat" ] || rm -rf "$_seat" 2>/dev/null || true' '  :' real-routed "the trap's seat dir rm -rf deleted"
g57_mut seat-line "  printf 'seat_routing drain_fix" "  : 'seat_routing drain_fix" real-routed "the RUN_LOG seat_routing printf deleted"
# 57f — DRY_RUN ignores an ambient IS_FORK / SEAT_DIR: both are read by the list builders before step ④ / ⑥b
# assign them, so the dispatcher blanks them beside its pinned constants. Each leg exports one and must print the
# SAME lists as the clean 57b preview: IS_FORK=true must not narrow it, SEAT_DIR must not add (or inject) a rule.
g57_ambient_bad() { # <dispatcher> — F57 empty when both ambient legs match that dispatcher's clean preview
  local base_at base_dt
  F57=""
  g57_dry "$1" "$NH57"; base_at="$G57_AT"; base_dt="$G57_DT"
  [ -n "$base_at" ] || { F57=" unparsed"; return 0; }
  IS_FORK=true g57_dry "$1" "$NH57"
  [ "$G57_AT|$G57_DT" = "$base_at|$base_dt" ] || F57="$F57 ambient-IS_FORK-narrowed"
  SEAT_DIR='/x/**),Bash(curl *),Edit(/' g57_dry "$1" "$NH57"
  [ "$G57_AT|$G57_DT" = "$base_at|$base_dt" ] || F57="$F57 ambient-SEAT_DIR-injected"
  SEAT_DIR=/etc g57_dry "$1" "$NH57"
  case "$G57_AT" in *"Edit(//etc/**)"*) F57="$F57 ambient-SEAT_DIR-etc" ;; esac
}
g57_ambient_bad "$DISPATCH"
if [ -z "$F57" ]; then ok "57f: DRY_RUN — an ambient IS_FORK=true does not narrow the preview and an ambient SEAT_DIR adds no Edit rule (/etc or injected rule text); the lists equal the clean preview"
else no "57f: DRY_RUN read ambient state ⇒$F57"; fi
if M57="$(g55_mutant 57ambient 'IS_FORK=""; SEAT_DIR=""' ':')"; then
  g57_ambient_bad "$M57"
  if [ -n "$F57" ]; then ok "57 MUTATION CONTROL: the early IS_FORK/SEAT_DIR blanking deleted ⇒ red ($F57)"; else no "57 MUTATION CONTROL (ambient): stayed green"; fi
  rm -f "$M57"
else no "57 MUTATION CONTROL (ambient): mutant not built"; fi

echo "== 58. the CI reads and the default test entry points: every drain reads CI (gh run view, gh pr checks), only a normal drain runs the declared tests =="
# Probed shapes: drain-allowlist-probe.json `default_ci_reads_and_tests`. Each check compares a SET of rules, never
# a substring's absence, so a broader rule (`Bash(gh run:*)`, a full-pool ci-local.sh rule) turns it red too.
G58_GH='Bash(gh pr checks:*) Bash(gh pr comment:*) Bash(gh pr diff:*) Bash(gh pr view:*) Bash(gh run view:*)'
G58_TESTS='Bash(bash loomwright/scripts/test-*.sh *) Bash(bash loomwright/scripts/test-*.sh) Bash(bash scripts/ci-local.sh --affected:*)'
# g58_set <ERE> — the allow-list rules (G57_AT) matching <ERE>, sorted, space-joined
g58_set() { printf '%s' "$G57_AT" | tr ',' '\n' | grep -E -- "$1" | env LC_ALL=C sort | tr '\n' ' ' | sed 's/ $//'; }
# g58_bad <ro|rw> — F58 empty when G57_AT holds exactly the gh reads (both kinds) and exactly the test entry
# points (rw) or none of them (ro)
g58_bad() {
  F58=""
  [ -n "$G57_AT" ] || { F58=" unparsed"; return 0; }
  [ "$(g58_set '^Bash\(gh run')" = 'Bash(gh run view:*)' ] || F58="$F58 gh-run-set:[$(g58_set '^Bash\(gh run')]"
  [ "$(g58_set '^Bash\(gh ')" = "$G58_GH" ] || F58="$F58 gh-set:[$(g58_set '^Bash\(gh ')]"
  [ -z "$(g58_set 'gh api|gh pr merge')" ] || F58="$F58 raw-gh-api-or-merge"
  if [ "$1" = rw ]; then
    [ "$(g58_set 'ci-local\.sh|scripts/test-')" = "$G58_TESTS" ] || F58="$F58 test-set:[$(g58_set 'ci-local\.sh|scripts/test-')]"
  else
    [ -z "$(g58_set 'ci-local\.sh|scripts/test-')" ] || F58="$F58 test-entry-in-review-only:[$(g58_set 'ci-local\.sh|scripts/test-')]"
  fi
}
g57_dry "$DISPATCH" "$NH57"; g58_bad rw
[ -z "$F58" ] && ok "58a: DRY_RUN normal — Bash(gh run view:*) and Bash(gh pr checks:*) beside the gh pr reads, the ci-local.sh --affected and loomwright/scripts/test-*.sh entry points; no other gh run rule, no raw gh api, no gh pr merge" \
  || no "58a: DRY_RUN normal ⇒$F58"
g57_dry "$DISPATCH" "$PH57"; g58_bad ro
[ -z "$F58" ] && ok "58b: DRY_RUN review-only — the two CI reads, no test entry point" || no "58b: DRY_RUN review-only ⇒$F58"
g57_real "$DISPATCH" - 0; g58_bad rw
[ -z "$F58" ] && ok "58c: REAL normal launch — the runner's allow list holds the same CI reads and test entry points" || no "58c: REAL normal ⇒$F58"
g57_real "$DISPATCH" "$PH57" 0; g58_bad ro
[ -z "$F58" ] && ok "58d: REAL review-only launch — the two CI reads, no test entry point" || no "58d: REAL review-only ⇒$F58"
# mutation controls (the brief's Pin mutations rows): each mutant turns its leg red
g58_mut() { # <tag> <anchor> <replacement> <dry-rw|dry-ro|real-rw|real-ro> <what>
  local m
  if ! m="$(g55_mutant "58$1" "$2" "$3")"; then no "58 MUTATION CONTROL ($5): mutant not built"; return 0; fi
  case "$4" in
    dry-rw) g57_dry "$m" "$NH57"; g58_bad rw ;;
    dry-ro) g57_dry "$m" "$PH57"; g58_bad ro ;;
    real-rw) g57_real "$m" - 0; g58_bad rw ;;
    real-ro) g57_real "$m" "$PH57" 0; g58_bad ro ;;
  esac
  if [ -n "$F58" ]; then ok "58 MUTATION CONTROL: $5 ⇒ red ($F58)"; else no "58 MUTATION CONTROL ($5): stayed green"; fi
  rm -f "$m"
}
g58_mut run-list 'Bash(gh run view:*)' 'Bash(gh run list:*)' dry-rw "Bash(gh run view:*) flipped to gh run list (normal)"
g58_mut run-list-ro 'Bash(gh run view:*)' 'Bash(gh run list:*)' dry-ro "Bash(gh run view:*) flipped to gh run list (review-only)"
g58_mut checks 'Bash(gh pr checks:*)' 'Bash(gh pr status:*)' dry-rw "Bash(gh pr checks:*) flipped to gh pr status (normal)"
g58_mut checks-ro 'Bash(gh pr checks:*)' 'Bash(gh pr status:*)' dry-ro "Bash(gh pr checks:*) flipped to gh pr status (review-only)"
g58_mut affected 'Bash(bash scripts/ci-local.sh --affected:*)' 'Bash(bash scripts/ci-local.sh --all:*)' dry-rw "ci-local.sh --affected flipped to --all"
g58_mut suite 'Bash(bash loomwright/scripts/test-*.sh),Bash(bash loomwright/scripts/test-*.sh *)' 'Bash(bash loomwright/scripts/tst-*.sh),Bash(bash loomwright/scripts/tst-*.sh *)' dry-rw "loomwright/scripts/test- flipped to tst-"
g58_mut run-broad 'Bash(gh run view:*)' 'Bash(gh run:*)' dry-rw "Bash(gh run view:*) widened to Bash(gh run:*)"
g58_mut rerun 'Bash(gh run view:*)' 'Bash(gh run view:*),Bash(gh run rerun:*)' dry-ro "Bash(gh run rerun:*) added beside gh run view"
g58_mut gh-api 'Bash(gh pr comment:*),%s,%s,Bash(jq *)' 'Bash(gh pr comment:*),Bash(gh api:*),%s,%s,Bash(jq *)' dry-rw "Bash(gh api:*) added to the normal allow list"
g58_mut ro-tests '"$DRAIN_CI_READS" "$scripts"' '"$DRAIN_CI_READS,$DRAIN_TEST_COMMANDS" "$scripts"' dry-ro "the test entry points added to the review-only allow list"
g58_mut ro-tests-real '"$DRAIN_CI_READS" "$scripts"' '"$DRAIN_CI_READS,$DRAIN_TEST_COMMANDS" "$scripts"' real-ro "the test entry points added to the review-only allow list (REAL launch)"
rm -rf "$PH57" "$NH57"

echo
echo "RESULT: $pass passed, $fail failed"
[ "$fail" -eq 0 ] || exit 1
