#!/usr/bin/env bash
# test-worktree-salvage.sh — self-tests for worktree-salvage.sh (salvage before
# removal) and its wiring into dispatch-pr-review.sh + the FINALIZE prose. Runs in
# temp dirs only (never touches the real .supervisor/). Exit 0 = all pass, 1 = any
# failure. UNCOUNTED by the doc-currency gate (test-*.sh).
#
# Groups (one per acceptance criterion of the salvage-before-removal brief):
#   AC-1  dirty tracked file → modified/<rel> byte-identical (cmp)
#   AC-2  untracked file (nested path) → untracked/<rel> byte-identical
#   AC-3  BASE_SHA == HEAD; tracked.patch APPLIES on a fresh detached checkout at
#         BASE_SHA and the result equals modified/; a staged new file round-trips
#   AC-3b unborn HEAD (fresh `git init`, no commit, one untracked file): README
#         `status: partial (BASE_SHA failed)` + `BASE_SHA: unknown`, no BASE_SHA
#         file, the untracked file still captured, exit 0 — `git rev-parse HEAD`
#         prints the literal `HEAD` there and must not be recorded as a base
#   AC-4  clean worktree → no directory, no stdout, no stderr, exit 0 (dest absent
#         stays absent; an existing dest gains no entry)
#   AC-5  gitignored .supervisor/ content is not "uncommitted work": ignored-only
#         tree is clean; mixed tree salvages only the real file; README says so
#   AC-6  removal still happens on salvage failure — (a) direct: unwritable --dest
#         (a FILE; a 0555 parent) on a DIRTY tree → exit 0, ONE stderr line, nothing
#         created, `git worktree remove --force` still succeeds; (b) FINALIZE-shaped:
#         salvage statement ABSENT (127) then a SEPARATE `git worktree remove` still
#         removes a clean tree; (c) trap path: .supervisor/salvage pre-created as a
#         FILE + the dirtying stub → real dispatcher's trap still removes the sibling,
#         marker exists, lock gone, no salvage dir; (d) absent tool: a dispatcher copy
#         WITHOUT worktree-salvage.sh still dispatches and its trap still removes
#   AC-7  REAL dispatcher + a stub `claude` that dirties the sibling → after the trap:
#         sibling gone, .supervisor/salvage/<name>-<ts>/ holds modified/ + untracked/
#         byte-identical, BASE_SHA == PR head SHA, README `reason: review-drain teardown`
#   AC-7b pre-add cleanup site: a pre-existing DIRTY sibling at the deterministic path
#         (a prior dispatch that hard-crashed) is salvaged with `reason: dispatch
#         pre-add cleanup` and the dispatch still completes (marker + stub ran) — the
#         only assertion that distinguishes SALVAGE_BIN resolved ABOVE site 1 from
#         one resolved below it under `set -u`
#   AC-7c trap path with RUN_LOG's directory DELETED by the stub before it exits ⇒
#         the salvage STILL runs (capture-then-append; a failed `>>"$_log"` on the
#         call itself would make bash skip it), sibling + lock gone, marker present;
#         in-suite mutant re-applies the pre-fix redirect form ⇒ AC-7c RED, AC-7 GREEN;
#         the arm syncs on the trap's TERMINAL action (lock dir gone), not on the
#         worktree — a second in-suite mutant deletes the trap's `rm -rf "$_lock"` ⇒
#         AC-7c RED with reason=lock_present
#   AC-7d AC-7c with the teardown window WIDENED: a `rm` stub on the wrapper's PATH
#         stalls 2s on `*.lock` ⇒ after the worktree is gone the lock is STILL present
#         (pre-condition — pins "lock released LAST"), then the lock-synced AC-7c
#         assertions all hold. Deterministic form of the CI-only `lock_present` flake
#         (run 35596258321) that the pre-fix worktree sync point produced
#   AC-8  README: literal BASE_SHA, "will NOT apply to current" + "main", the
#         `git checkout -b salvage-` … `git apply tracked.patch` incantation, and
#         modified/ mentioned at a lower line than tracked.patch
#   AC-9  no collision: two worktrees → distinct dirs; TS pinned + <name>-<ts> and
#         -2 pre-created → lands in -3; TS='../../evil' ignored (lands under the
#         normal name, nothing at <dest>/../../evil*); 999-cap fall-through → exit 0,
#         one stderr line, no new entry
#   AC-10 mutation control: a COPY of worktree-salvage.sh with the capture
#         short-circuited (`exit 0` after the SALVAGE_MUTANT_ANCHOR line), gated
#         non-empty + cmp-different + `bash -n`, copied WITH its two `dirname "$0"`
#         siblings (dispatch-pr-review.sh, worktree-audit.sh): AC-1, AC-2, AC-7 and
#         AC-7b go RED against it; AC-4 stays GREEN (positive control)
#   AC-11 static seams: exactly 4 NON-COMMENT `worktree remove --force` lines in the
#         dispatcher, each preceded within 5 lines by a non-comment `bash "$…` call
#         carrying that site's `--reason "…"` literal; every `git worktree remove` in
#         async-orchestration (SKILL.md + finalize.md) + workflow-management has a salvage line directly above;
#         the FINALIZE step-4 salvage line sits above its remove; in-suite mutant
#         comments out the trap's salvage call in a scratch copy ⇒ dispatcher seam RED
#   AC-12 untracked NESTED REPOSITORY (`?? nested/` — an untracked dir reaches the
#         stream only when git refuses to descend into it): copied verbatim to
#         untracked/nested/ — file.txt cmp-identical, its own .git present, README
#         "Nested repositories" item, `status: complete`; in-suite mutant re-applies
#         the pre-fix silent `continue` ⇒ AC-12 RED, AC-1 GREEN (positive control)
#   AC-13 MODIFIED SUBMODULE (real `git submodule add` of a local repo committed on
#         BASE, then a commit inside it ⇒ ` M sub_mod`): NOT under modified/, the patch
#         carries `Subproject commit`, README item names the submodule, `status:
#         complete`
#   AC-14 RENAME entries in the -z stream (`R  new\0old\0`): `git mv a.txt b.txt` +
#         `git mv ab/sub/b.txt c.txt` FOLLOWED by a modified z.txt ⇒ modified/b.txt,
#         modified/c.txt, modified/z.txt present; modified/a.txt absent; and NO phantom
#         modified/sub/b.txt (the second origin is shaped so that, read as a record of
#         its own, it names a real UNMODIFIED file — the only observable trace of an
#         unconsumed origin field; z.txt alone does not discriminate); in-suite mutant
#         drops the origin read ⇒ AC-14 RED (phantom appears), AC-1 GREEN
#   AC-16 (af/39a) `--ignored`: a CLEAN tree holding `.supervisor/logs/`,
#         `.supervisor/postmortem/` and the host settings file (IGN_HS) ⇒ salvage dir
#         first, `ignored: ok 3` LAST, each entry cmp-identical under ignored/<rel>,
#         README section; without the flag the same tree stays silent (default
#         unchanged); no entry ⇒ exactly `ignored: ok 0`, no directory; a dirty tree
#         gets both captures; an unreadable entry / unwritable dest ⇒ `ignored: failed
#         <rel> — <reason>`, exit 0; pin mutation (the copy deleted) ⇒ AC-16a RED
#   AC-17 (af/39a review) coverage, FAIL CLOSED: a gitignored `.env` ⇒ `--ignored`
#         ends `ignored: failed .env — unsalvaged ignored content` and the read-only
#         `--check-ignored` prints `ignored-check: unsalvaged .env` (no directory);
#         `.supervisor/state.md` beside the salvaged logs is named through the
#         collapsed `.supervisor/`; only a top-level `node_modules/` beside its
#         package.json ⇒ `ignored: ok 3` and `ignored-check: ok`; `--allow-unsalvaged`
#         drops only that verdict; pin mutation (the coverage verdict deleted) ⇒ the
#         `.env` leg RED. The regenerable rule is ANCHORED: `src/build/notes.md` (no
#         manifest beside src/build/), a manifest-less `node_modules/` and a FILE named
#         node_modules are all named; pin mutation (the manifest check removed) ⇒ RED.
#         AC-17j pins every other arm via --check-ignored: a SYMLINKED node_modules beside
#         package.json ⇒ named; a deep __pycache__/ and a deep .DS_Store ⇒ ok; build/ beside
#         requirements-dev.txt, target/ beside Cargo.toml, .venv/ beside pyproject.toml and
#         a nested pkg/node_modules/ beside pkg/package.json ⇒ ok; AC-17k pin mutation (the
#         manifest glob quoted, so requirements*.txt stops expanding) ⇒ the requirements leg RED
#   AC-18 (af/39a review) the coverage listing fails (git ls-files refused, or mktemp
#         under a missing TMPDIR) ⇒ `ignored-check: failed — cannot list …` and
#         `ignored: failed - — …` with no directory; pin mutations on the caller's
#         `|| fail` and on ign_unsalvaged's ls-files return ⇒ RED
#   AC-19 a DRAINED PR worktree (the 2026-10-21 layout, under `.supervisor/*`): one
#         drain-rounds ledger, two logs, two review-heal sidecars and an EMPTY
#         check-wait/ ⇒ `ignored: ok 3`, every record cmp-identical, `ignored-check: ok`,
#         and the same under `--allow-unsalvaged` (closeout) — on main the empty dir
#         failed the verdict and the drain records were never copied; only empty dirs ⇒
#         `ignored: ok 0`; three unsalvaged entries beside an empty dir ⇒ all three
#         named; an unreadable dir ⇒ named (never read as empty); pin mutations (the
#         empty skip, find's failure arm, the name-every-entry join, the drain records
#         on the list) ⇒ each leg RED
#   AC-20 a salvage-list entry that is a SYMLINK (`.supervisor/postmortem` ⇒ an
#         absolute link into the worktree) ⇒ `ignored: failed .supervisor/postmortem —
#         symlinked entry …`, exit 0, no link copied — on main `cp -pR` copied the
#         link, `diff -r` followed both and the verdict read `ignored: ok 3`; pin
#         mutation (the symlink refusal deleted) ⇒ RED
#
# Bash-3.2/BSD-safe: no `timeout`, no `${var//…}` on large strings, `"$@"` under
# `set -u`. The Bash tool's shell is zsh — run this as `bash test-worktree-salvage.sh`.

. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/hermetic-test-env.sh"
set -u
HERE="$(cd "$(dirname "$0")" && pwd)"
SALVAGE="$HERE/worktree-salvage.sh"
DISPATCH="$HERE/dispatch-pr-review.sh"
AUDIT="$HERE/worktree-audit.sh"
# copy_guard_siblings <dir> — a scratch dispatcher copy also needs the test-integrity guard's
# arm script and the three files it sources: the dispatcher REFUSES a dispatch whose guard
# pre-arm fails (`refused: test_guard_unarmed`, no marker), so a copy without them would
# never reach the marker / launch / trap under test and every arm run against it would go
# RED for that reason instead of the one it pins. It also needs session-isolation-lib.sh: the
# dispatcher takes ISOLATION_FLAGS from it and, without it, launches nothing
# (`ISOLATION_UNRESOLVED`, no marker) — the same wrong-reason RED.
copy_guard_siblings() {
  local f
  for f in guard-arm.sh run-root.sh host-mode.sh guard-backstop.sh classify-risk.sh session-isolation-lib.sh; do cp "$HERE/$f" "$1/$f"; done
}
ASYNC_SKILL="$HERE/../skills/async-orchestration/SKILL.md"
ASYNC_FINALIZE="$HERE/../skills/async-orchestration/finalize.md"   # FINALIZE step 4 (split out, automate-speed/15)
WORKFLOW_SKILL="$HERE/../skills/workflow-management/SKILL.md"

pass=0; fail=0
ok() { echo "  ok: $1"; pass=$((pass+1)); }
no() { echo "  FAIL: $1"; fail=$((fail+1)); }

PR="https://github.com/acme/widgets/pull/42"
SCRATCH="$(mktemp -d)"
trap 'rm -rf "$SCRATCH"' EXIT
# Every dispatcher copy below sits at $SCRATCH/<dir>/, so $SCRATCH is its plugin root: the real
# launch refuses PLUGIN_ROOT_UNRESOLVED unless that root carries a loomwright manifest (step ②c).
mkdir -p "$SCRATCH/.claude-plugin"; printf '{\n  "name": "loomwright"\n}\n' > "$SCRATCH/.claude-plugin/plugin.json"

# ----------------------------------------------------------------------------
# Direct-call fixtures
# ----------------------------------------------------------------------------

# fresh_wt <tag> — a temp repo with a gitignored .supervisor/, two tracked files
# (a.txt, sub/b.txt), and a detached worktree `wt` at HEAD. Sets FX_D, FX_REPO,
# FX_WT. All paths canonicalized via pwd -P (macOS /var vs /private/var).
fresh_wt() {
  local tag="${1:-wt}"
  FX_D="$(mktemp -d)"
  FX_D="$(cd "$FX_D" && pwd -P)"
  FX_REPO="$FX_D/repo"
  FX_WT="$FX_D/$tag"
  mkdir -p "$FX_REPO"
  ( cd "$FX_REPO"
    git init -q
    git config user.email t@t.t; git config user.name t
    git config commit.gpgsign false
    printf '.supervisor/\n' > .gitignore
    printf 'a\n' > a.txt
    mkdir -p sub; printf 'b\n' > sub/b.txt
    git add -A; git commit -qm base
    git worktree add -q --detach "$FX_WT" HEAD
  ) >/dev/null 2>&1
}

# dirty_wt <wt> — one modified tracked file (a.txt) + one nested untracked file
# (new/dir/f.txt). Writes the expected contents to FX_D/exp-*.
dirty_wt() {
  local wt="$1"
  printf 'changed %%s $x `y` "z"\n' > "$wt/a.txt"
  mkdir -p "$wt/new/dir"; printf 'untracked content\n' > "$wt/new/dir/f.txt"
  cp "$wt/a.txt" "$FX_D/exp-a.txt"; cp "$wt/new/dir/f.txt" "$FX_D/exp-f.txt"
}

# run_salvage <script> <args...> — capture stdout/stderr/rc separately.
run_salvage() {
  local s="$1"; shift
  S_OUT="$(bash "$s" "$@" 2>"$SCRATCH/stderr")"
  S_RC=$?
  S_ERR="$(cat "$SCRATCH/stderr")"
  S_ERR_LINES="$(grep -c . "$SCRATCH/stderr" 2>/dev/null)"
  S_ERR_LINES="${S_ERR_LINES:-0}"
}

# first_salvage_dir <dest> — the single salvage dir under <dest> (or empty).
first_salvage_dir() {
  ls -1d "$1"/*/ 2>/dev/null | head -1 | sed 's:/$::'
}

# ----------------------------------------------------------------------------
# Real-dispatcher harness (copied in shape from test-dispatch-pr-review.sh, not
# sourced): isolated git repo, stub gh answering `pr view`, stub claude pointed at
# via LOOMWRIGHT_CLAUDE_BIN that (by default) DIRTIES its cwd before exiting.
# Every stub-claude variant special-cases `--help` (answered WITHOUT logging to
# FX_CLAUDE_LOG) so the dispatcher's step-②b permission-regime-pinnable PROBE
# sees the same flags a real `claude --help` advertises — without it the probe
# fails closed (PERMISSION_REGIME_UNPINNABLE, no marker, dispatch never reached)
# against every "REAL dispatcher" case here, same fix as test-dispatch-pr-review.sh.
# HOME is also isolated per run (never the real developer/CI-runner $HOME) so the
# regime probe's user-scope settings-file tier (under HOME) reads a controlled,
# absent file instead of whatever the invoking machine happens to have.
# ----------------------------------------------------------------------------

# fresh_git_repo [--clean-stub|--logs-killing-stub] — sets FX_REPO, FX_BIN,
# FX_HEAD_SHA, FX_CLAUDE_LOG, FX_EXP_HEAD (content the stub writes into head.txt),
# FX_EXP_NOTE (notes/new.md). --logs-killing-stub = the dirtying stub that ALSO
# renames <repo>/.supervisor/logs away (RUN_LOG's directory) before exiting, so
# the wrapper's trap fires with an unwritable $_log (AC-7c).
fresh_git_repo() {
  local clean_stub=0 kill_logs=0
  [ "${1:-}" = "--clean-stub" ] && clean_stub=1
  [ "${1:-}" = "--logs-killing-stub" ] && kill_logs=1
  local d; d="$(mktemp -d)"; d="$(cd "$d" && pwd -P)"
  FX_REPO="$d/repo"
  FX_BIN="$d/bin"
  FX_CLAUDE_LOG="$d/claude-calls.log"
  FX_EXP_HEAD="$d/exp-head.txt"
  FX_EXP_NOTE="$d/exp-note.md"
  mkdir -p "$FX_REPO" "$FX_BIN"
  ( cd "$FX_REPO"
    git init -q
    git config user.email t@t.t; git config user.name t
    git config commit.gpgsign false
    printf '.supervisor/\n' > .gitignore
    printf 'base\n' > base.txt
    git add -A; git commit -qm base
    git symbolic-ref --short HEAD > "$d/base-ref"
    git checkout -q -b feature/x
    printf 'head\n' > head.txt
    git add -A; git commit -qm head
    # its own origin: the dispatcher's trusted-root step fetches `origin <base>` (a clean head reads clean)
    git remote add origin "$FX_REPO"
  ) >/dev/null 2>&1
  FX_HEAD_SHA="$( cd "$FX_REPO" && git rev-parse HEAD )"
  FX_BASE_REF="$(cat "$d/base-ref")"
  mkdir -p "$FX_REPO/.supervisor"
  printf 'fixed by the drain\n' > "$FX_EXP_HEAD"
  printf 'scratch note\n' > "$FX_EXP_NOTE"
  cat > "$FX_BIN/gh" <<GHEOF
#!/usr/bin/env bash
if [ "\$1" = "pr" ] && [ "\$2" = "view" ]; then
  printf '{"headRefOid":"%s","headRefName":"feature/x","isCrossRepository":false,"baseRefName":"%s","headRepositoryOwner":{"login":"o"}}\n' "$FX_HEAD_SHA" "$FX_BASE_REF"
  exit 0
fi
exit 0
GHEOF
  chmod +x "$FX_BIN/gh"
  if [ "$clean_stub" -eq 1 ]; then
    cat > "$FX_BIN/stub-claude" <<CLEOF
#!/usr/bin/env bash
if [ "\$1" = "--help" ]; then
  printf -- '--permission-mode <mode> (choices: "acceptEdits", "auto", "bypassPermissions", "manual", "dontAsk", "plan")\n'
  printf -- '--allowedTools, --allowed-tools <tools...>\n'
  printf -- '--disallowedTools, --disallowed-tools <tools...>\n'
  exit 0
fi
printf 'cwd=%s args=%s\n' "\$(pwd)" "\$*" >> "$FX_CLAUDE_LOG"
exit 0
CLEOF
  elif [ "$kill_logs" -eq 1 ]; then
    # The DIRTYING stub that then removes RUN_LOG's directory: models a runner (or
    # a concurrent cleanup) that deleted .supervisor/logs/ before the trap runs.
    # Close our stdout/stderr (the wrapper redirected them onto the drain log) and
    # RENAME logs/ away rather than `rm -rf`. `rm -rf` of a directory that still
    # contains the wrapper's open drain-log fd is EBUSY on some CI filesystems,
    # which left .supervisor/logs in place and made AC-7c's "directory absent"
    # check flake (PRs #235 and #240, same salvage code that is green on other
    # runs). `mv` makes the path gone while the open fd follows the inode; the
    # trap's capture-then-append still salvages, and a later `>>"$_log"` against
    # the old path fails — the class under test. Fall back to `rm -rf` if `mv`
    # cannot (dest exists).
    cat > "$FX_BIN/stub-claude" <<CLEOF
#!/usr/bin/env bash
if [ "\$1" = "--help" ]; then
  printf -- '--permission-mode <mode> (choices: "acceptEdits", "auto", "bypassPermissions", "manual", "dontAsk", "plan")\n'
  printf -- '--allowedTools, --allowed-tools <tools...>\n'
  printf -- '--disallowedTools, --disallowed-tools <tools...>\n'
  exit 0
fi
printf 'cwd=%s args=%s\n' "\$(pwd)" "\$*" >> "$FX_CLAUDE_LOG"
cp "$FX_EXP_HEAD" head.txt
mkdir -p notes && cp "$FX_EXP_NOTE" notes/new.md
exec >/dev/null 2>&1
mv "$FX_REPO/.supervisor/logs" "$FX_REPO/.supervisor/logs.gone" 2>/dev/null \
  || rm -rf "$FX_REPO/.supervisor/logs"
exit 0
CLEOF
  else
    # The DIRTYING stub: one modified tracked file + one untracked file in its cwd.
    cat > "$FX_BIN/stub-claude" <<CLEOF
#!/usr/bin/env bash
if [ "\$1" = "--help" ]; then
  printf -- '--permission-mode <mode> (choices: "acceptEdits", "auto", "bypassPermissions", "manual", "dontAsk", "plan")\n'
  printf -- '--allowedTools, --allowed-tools <tools...>\n'
  printf -- '--disallowedTools, --disallowed-tools <tools...>\n'
  exit 0
fi
printf 'cwd=%s args=%s\n' "\$(pwd)" "\$*" >> "$FX_CLAUDE_LOG"
cp "$FX_EXP_HEAD" head.txt
mkdir -p notes && cp "$FX_EXP_NOTE" notes/new.md
exit 0
CLEOF
  fi
  chmod +x "$FX_BIN/stub-claude"
}

# run_real <dispatcher> <repo> <args...> — run a dispatcher for real from the repo.
# HOME is isolated to a per-repo, always-empty dir — never the invoking machine's
# real $HOME — so the dispatcher's regime probe sees no user-scope settings-file
# tier at all (absent, not unreadable) regardless of what the developer or CI
# runner happens to have configured there (same isolation as run_real() in
# test-dispatch-pr-review.sh).
run_real() {
  local disp="$1" repo="$2"; shift 2
  local fakehome="$repo/.fakehome"
  mkdir -p "$fakehome"
  ( cd "$repo" && PATH="$FX_BIN:$PATH" HOME="$fakehome" LOOMWRIGHT_CLAUDE_BIN="$FX_BIN/stub-claude" \
      bash "$disp" "$@" >/dev/null 2>&1 )
  RUN_RC=$?
}

# worktree_gone <repo> <wt> — the sibling is gone from disk AND from the admin list.
worktree_gone() {
  local repo="$1" wt="$2"
  [ ! -d "$wt" ] && ! ( cd "$repo" && git worktree list 2>/dev/null | grep -qF "$wt" )
}

# wait_for_no_worktree <repo> <wt> — poll until the sibling worktree is gone (or
# 10s). Returns 0 if gone. This is an INTERMEDIATE state of the detached trap:
# `git worktree remove --force` unlinks the dir, then the admin entry, and the
# wrapper still has to fork `rm -rf "$_wt"` and `rm -rf "$_lock"` after git returns.
# Use it only when nothing later in the arm asserts on the lock.
wait_for_no_worktree() {
  local repo="$1" wt="$2" i
  for i in $(seq 1 50); do
    worktree_gone "$repo" "$wt" && return 0
    sleep 0.2
  done
  return 1
}

# wait_for_teardown <repo> <wt> <lock_dir> — poll until the trap's TERMINAL action
# has happened: the lock dir is gone (released LAST, deliberately — it covers the
# worktree's whole lifetime, see the dispatcher's wrapper comment) AND the sibling
# is gone. Any arm that asserts "lock gone" must sync here, not on the worktree:
# syncing on the worktree and then reading the lock observes a window of a few
# forks (deterministically widened by AC-7d) — that is the CI-only
# `AC-7c … reason=lock_present` flake (run 35596258321). Returns 0 when both are
# gone within 10s; a trap that never releases the lock times out ⇒ 1.
wait_for_teardown() {
  local repo="$1" wt="$2" lock="$3" i
  for i in $(seq 1 50); do
    if [ ! -d "$lock" ] && worktree_gone "$repo" "$wt"; then return 0; fi
    sleep 0.2
  done
  return 1
}

pr_hash() {
  if command -v shasum >/dev/null 2>&1; then
    printf '%s' "$PR" | shasum | cut -d' ' -f1
  else
    printf '%s' "$PR" | sha1sum | cut -d' ' -f1
  fi
}

expected_wt_path() {
  local repo="$1" short top
  short="$(pr_hash | cut -c1-12)"
  top="$( cd "$repo" && git rev-parse --show-toplevel 2>/dev/null || printf '%s' "$repo" )"
  printf '%s/%s-review-%s' "$(dirname "$top")" "$(basename "$top")" "$short"
}

# salvage_dir_with_reason <repo> <reason> — the salvage dir whose README carries
# `reason: <reason>` (or empty).
salvage_dir_with_reason() {
  local repo="$1" reason="$2" d
  for d in "$repo"/.supervisor/salvage/*/; do
    [ -f "$d/README.md" ] || continue
    if grep -qF "reason: $reason" "$d/README.md"; then printf '%s' "${d%/}"; return 0; fi
  done
  return 1
}

# ----------------------------------------------------------------------------
# Parameterized checks (return 0 = the AC holds) — reused by the mutant group.
# ----------------------------------------------------------------------------

check_ac1() {  # <script>
  local s="$1" dir
  fresh_wt; dirty_wt "$FX_WT"
  run_salvage "$s" "$FX_WT" --dest "$FX_D/dest" --reason "AC-1"
  dir="$(first_salvage_dir "$FX_D/dest")"
  [ "$S_RC" -eq 0 ] && [ -n "$dir" ] && [ -f "$dir/modified/a.txt" ] \
    && cmp -s "$dir/modified/a.txt" "$FX_D/exp-a.txt" \
    && [ "$S_OUT" = "$dir" ]
}

check_ac2() {  # <script>
  local s="$1" dir
  fresh_wt; dirty_wt "$FX_WT"
  run_salvage "$s" "$FX_WT" --dest "$FX_D/dest" --reason "AC-2"
  dir="$(first_salvage_dir "$FX_D/dest")"
  [ "$S_RC" -eq 0 ] && [ -n "$dir" ] && [ -f "$dir/untracked/new/dir/f.txt" ] \
    && cmp -s "$dir/untracked/new/dir/f.txt" "$FX_D/exp-f.txt"
}

check_ac4() {  # <script> — clean tree ⇒ nothing, silent, exit 0
  local s="$1" before after
  fresh_wt
  run_salvage "$s" "$FX_WT" --dest "$FX_D/dest-absent" --reason "AC-4"
  [ "$S_RC" -eq 0 ] && [ -z "$S_OUT" ] && [ -z "$S_ERR" ] && [ ! -e "$FX_D/dest-absent" ] || return 1
  mkdir -p "$FX_D/dest-exists/keep"
  before="$(ls -1 "$FX_D/dest-exists" | wc -l | tr -d ' ')"
  run_salvage "$s" "$FX_WT" --dest "$FX_D/dest-exists"
  after="$(ls -1 "$FX_D/dest-exists" | wc -l | tr -d ' ')"
  [ "$S_RC" -eq 0 ] && [ -z "$S_OUT" ] && [ -z "$S_ERR" ] && [ "$before" = "$after" ]
}

check_ac7() {  # <dispatcher> — real trap path with the dirtying stub
  local disp="$1" wt dir h
  fresh_git_repo
  run_real "$disp" "$FX_REPO" "$PR"
  wt="$(expected_wt_path "$FX_REPO")"
  h="$(pr_hash)"
  wait_for_no_worktree "$FX_REPO" "$wt" || return 1
  [ "$RUN_RC" -eq 0 ] || return 1
  [ -f "$FX_REPO/.supervisor/review-dispatch/$h" ] || return 1
  grep -qF "cwd=$wt" "$FX_CLAUDE_LOG" 2>/dev/null || return 1
  dir="$(salvage_dir_with_reason "$FX_REPO" "review-drain teardown")" || return 1
  [ -f "$dir/modified/head.txt" ] && cmp -s "$dir/modified/head.txt" "$FX_EXP_HEAD" \
    && [ -f "$dir/untracked/notes/new.md" ] && cmp -s "$dir/untracked/notes/new.md" "$FX_EXP_NOTE" \
    && [ "$(cat "$dir/BASE_SHA")" = "$FX_HEAD_SHA" ] \
    && [ "$(basename "$dir" | cut -d- -f1-3)" = "$(basename "$wt")" ]
}

check_ac7b() {  # <dispatcher> — pre-add cleanup site with a pre-existing DIRTY sibling
  local disp="$1" wt dir h
  fresh_git_repo --clean-stub
  wt="$(expected_wt_path "$FX_REPO")"
  ( cd "$FX_REPO" && git worktree add -q --detach "$wt" HEAD ) >/dev/null 2>&1 || return 1
  cp "$FX_EXP_HEAD" "$wt/head.txt"
  mkdir -p "$wt/notes" && cp "$FX_EXP_NOTE" "$wt/notes/new.md"
  run_real "$disp" "$FX_REPO" "$PR"
  h="$(pr_hash)"
  wait_for_no_worktree "$FX_REPO" "$wt" || return 1
  [ "$RUN_RC" -eq 0 ] || return 1
  [ -f "$FX_REPO/.supervisor/review-dispatch/$h" ] || return 1
  grep -qF "cwd=$wt" "$FX_CLAUDE_LOG" 2>/dev/null || return 1
  dir="$(salvage_dir_with_reason "$FX_REPO" "dispatch pre-add cleanup")" || return 1
  [ -f "$dir/modified/head.txt" ] && cmp -s "$dir/modified/head.txt" "$FX_EXP_HEAD" \
    && [ -f "$dir/untracked/notes/new.md" ] && cmp -s "$dir/untracked/notes/new.md" "$FX_EXP_NOTE"
}

# assert_ac7c_state <wt> <hash> — the post-teardown assertions shared by AC-7c and
# AC-7d (sets AC7C_FAIL on the first miss). Caller has already synced on the trap.
assert_ac7c_state() {
  local wt="$1" h="$2" dir
  if [ "$RUN_RC" -ne 0 ]; then AC7C_FAIL="run_rc=$RUN_RC"; return 1; fi
  if ! worktree_gone "$FX_REPO" "$wt"; then AC7C_FAIL="wt_present"; return 1; fi
  if [ ! -f "$FX_REPO/.supervisor/review-dispatch/$h" ]; then AC7C_FAIL="no_marker"; return 1; fi
  if [ -d "$FX_REPO/.supervisor/review-dispatch/$h.lock" ]; then AC7C_FAIL="lock_present"; return 1; fi
  if ! grep -qF "cwd=$wt" "$FX_CLAUDE_LOG" 2>/dev/null; then AC7C_FAIL="stub_not_run"; return 1; fi
  # The stub really removed the log dir (else the arm is not exercising the class).
  if [ -e "$FX_REPO/.supervisor/logs" ]; then AC7C_FAIL="logs_present"; return 1; fi
  dir="$(salvage_dir_with_reason "$FX_REPO" "review-drain teardown")" || { AC7C_FAIL="no_salvage"; return 1; }
  if [ ! -f "$dir/modified/head.txt" ] || ! cmp -s "$dir/modified/head.txt" "$FX_EXP_HEAD"; then AC7C_FAIL="head_mismatch"; return 1; fi
  if [ ! -f "$dir/untracked/notes/new.md" ] || ! cmp -s "$dir/untracked/notes/new.md" "$FX_EXP_NOTE"; then AC7C_FAIL="note_mismatch"; return 1; fi
  return 0
}

check_ac7c() {  # <dispatcher> — trap path with RUN_LOG's directory DELETED before the trap
  local disp="$1" wt h lock
  AC7C_FAIL=""
  fresh_git_repo --logs-killing-stub
  run_real "$disp" "$FX_REPO" "$PR"
  wt="$(expected_wt_path "$FX_REPO")"
  h="$(pr_hash)"
  lock="$FX_REPO/.supervisor/review-dispatch/$h.lock"
  # Sync on the trap's TERMINAL action (lock release), never on the worktree alone.
  if ! wait_for_teardown "$FX_REPO" "$wt" "$lock"; then
    if worktree_gone "$FX_REPO" "$wt"; then AC7C_FAIL="lock_present"; else AC7C_FAIL="wait_wt"; fi
    return 1
  fi
  assert_ac7c_state "$wt" "$h"
}

check_ac7d() {  # <dispatcher> — AC-7c under a deterministically WIDENED teardown window
  # A `rm` stub first on the wrapper's PATH stalls 2s when asked to remove a `*.lock`
  # (the trap calls `rm` unqualified and inherits FX_BIN:$PATH). git has already
  # unlinked the worktree + admin entry by then, so the pre-fix sync point (worktree
  # gone) returns while the lock is still present — the CI flake, made certain.
  # Pre-condition of the class: that window IS observed (else the arm is not
  # exercising it — e.g. a trap reordered to release the lock before the worktree,
  # which is the invariant this arm also pins). Then the real sync + full assertions.
  local disp="$1" wt h lock
  AC7C_FAIL=""
  fresh_git_repo --logs-killing-stub
  cat > "$FX_BIN/rm" <<'RMEOF'
#!/usr/bin/env bash
case " $* " in *.lock*) sleep 2 ;; esac
exec /bin/rm "$@"
RMEOF
  chmod +x "$FX_BIN/rm"
  run_real "$disp" "$FX_REPO" "$PR"
  wt="$(expected_wt_path "$FX_REPO")"
  h="$(pr_hash)"
  lock="$FX_REPO/.supervisor/review-dispatch/$h.lock"
  if ! wait_for_no_worktree "$FX_REPO" "$wt"; then AC7C_FAIL="wait_wt"; return 1; fi
  if [ ! -d "$lock" ]; then AC7C_FAIL="window_not_observed"; return 1; fi
  if ! wait_for_teardown "$FX_REPO" "$wt" "$lock"; then AC7C_FAIL="lock_present"; return 1; fi
  assert_ac7c_state "$wt" "$h"
}

check_ac12() {  # <script> — untracked nested repository copied verbatim, .git included
  local s="$1" dir
  fresh_wt
  ( cd "$FX_WT" && mkdir nested && cd nested && git init -q \
      && git config user.email t@t.t && git config user.name t && git config commit.gpgsign false \
      && printf 'inner\n' > file.txt && git add -A && git commit -qm inner ) >/dev/null 2>&1 || return 1
  cp "$FX_WT/nested/file.txt" "$FX_D/exp-nested.txt"
  # Pre-condition of the class: git lists the nested repo as ONE `?? nested/` entry.
  ( cd "$FX_WT" && git status --porcelain=v1 -z --untracked-files=all | tr '\0' '\n' | grep -qx '?? nested/' ) || return 1
  run_salvage "$s" "$FX_WT" --dest "$FX_D/dest" --reason "AC-12"
  dir="$(first_salvage_dir "$FX_D/dest")"
  [ "$S_RC" -eq 0 ] && [ -n "$dir" ] && [ -z "$S_ERR" ] \
    && [ -f "$dir/untracked/nested/file.txt" ] && cmp -s "$dir/untracked/nested/file.txt" "$FX_D/exp-nested.txt" \
    && [ -d "$dir/untracked/nested/.git" ] && [ -f "$dir/untracked/nested/.git/HEAD" ] \
    && grep -q '^status: complete$' "$dir/README.md" \
    && grep -q 'Nested repositories' "$dir/README.md" && grep -qF '`.git` included' "$dir/README.md"
}

check_ac14() {  # <script> — staged renames followed by a later modified file; no desync
  local s="$1" dir
  fresh_wt
  # Two more tracked files committed in the worktree itself (detached commit is fine):
  # z.txt (modified AFTER the renames in stream order) and ab/sub/b.txt, whose path
  # read as a record of its own (X='a', Y='b', REL=`sub/b.txt`) names the fixture's
  # real, UNMODIFIED sub/b.txt — a phantom modified/sub/b.txt is the observable
  # trace of an unconsumed origin field.
  ( cd "$FX_WT" && printf 'z\n' > z.txt && mkdir -p ab/sub && printf 'q\n' > ab/sub/b.txt \
      && git add -A && git commit -qm more \
      && git mv a.txt b.txt && git mv ab/sub/b.txt c.txt ) >/dev/null 2>&1 || return 1
  printf 'zz\n' > "$FX_WT/z.txt"
  cp "$FX_WT/z.txt" "$FX_D/exp-z.txt"; cp "$FX_WT/b.txt" "$FX_D/exp-b.txt"
  # Pre-condition of the class: the stream really carries the two-field rename records
  # and the modified z.txt sits AFTER them.
  ( cd "$FX_WT" && git status --porcelain=v1 -z --untracked-files=all | tr '\0' '|' ) > "$SCRATCH/ac14-stream"
  grep -qF 'R  b.txt|a.txt|R  c.txt|ab/sub/b.txt| M z.txt|' "$SCRATCH/ac14-stream" || return 1
  run_salvage "$s" "$FX_WT" --dest "$FX_D/dest" --reason "AC-14"
  dir="$(first_salvage_dir "$FX_D/dest")"
  [ "$S_RC" -eq 0 ] && [ -n "$dir" ] \
    && [ -f "$dir/modified/b.txt" ] && cmp -s "$dir/modified/b.txt" "$FX_D/exp-b.txt" \
    && [ -f "$dir/modified/c.txt" ] \
    && [ ! -e "$dir/modified/a.txt" ] && [ ! -e "$dir/modified/ab" ] \
    && [ -f "$dir/modified/z.txt" ] && cmp -s "$dir/modified/z.txt" "$FX_D/exp-z.txt" \
    && [ ! -e "$dir/modified/sub" ] \
    && [ "$(find "$dir/modified" -type f | wc -l | tr -d ' ')" = "3" ] \
    && grep -q '^status: complete$' "$dir/README.md"
}

# dispatcher_seam_ok <dispatcher> — the AC-11 dispatcher half: every NON-COMMENT
# `worktree remove --force` line has its own NON-COMMENT `bash "$…" … --reason "<site>"`
# call within the 5 lines above it, and there are exactly 4 such sites. Sets N_SITES
# and FOUND_REASONS for the report line; returns 0 when the seam holds.
dispatcher_seam_ok() {
  local disp="$1" SITES N i L
  SITES="$(grep -n 'worktree remove --force' "$disp" | grep -v ':[[:space:]]*#' | cut -d: -f1)"
  N_SITES="$(printf '%s\n' "$SITES" | grep -c . )"
  FOUND_REASONS=""
  for N in $SITES; do
    i=$((N-5))
    while [ "$i" -lt "$N" ]; do
      L="$(sed -n "${i}p" "$disp")"
      # NON-COMMENT lines only: a commented-out call (leading `#`, with or without
      # indentation) must not satisfy the seam. grep -E, not a `case` glob — bash 3.2
      # has no extglob, and `" "*\#*` would also skip a code line with a trailing comment.
      if grep -qE '^[[:space:]]*#' < <(printf '%s' "$L"); then i=$((i+1)); continue; fi
      case "$L" in
        *'bash "$'*'--reason "dispatch pre-add cleanup"'*)      FOUND_REASONS="$FOUND_REASONS pre-add" ;;
        *'bash "$'*'--reason "dispatch header-write teardown"'*) FOUND_REASONS="$FOUND_REASONS header-write" ;;
        *'bash "$'*'--reason "dispatch test_guard_unarmed teardown"'*) FOUND_REASONS="$FOUND_REASONS guard-refusal" ;;
        *'bash "$'*'--reason "review-drain teardown"'*)         FOUND_REASONS="$FOUND_REASONS trap" ;;
      esac
      i=$((i+1))
    done
  done
  case "$FOUND_REASONS" in
    *pre-add*header-write*guard-refusal*trap*) [ "$N_SITES" -eq 4 ] && return 0 ;;
  esac
  return 1
}

# ============================================================================

echo "== AC-1. dirty tracked file → modified/<rel> byte-identical =="
if check_ac1 "$SALVAGE"; then ok "AC-1: modified/a.txt cmp-identical; stdout is the salvage dir"
else no "AC-1 (rc=$S_RC out='$S_OUT' err='$S_ERR')"; fi

echo "== AC-2. untracked nested file → untracked/<rel> byte-identical =="
if check_ac2 "$SALVAGE"; then ok "AC-2: untracked/new/dir/f.txt cmp-identical, relative path preserved"
else no "AC-2 (rc=$S_RC out='$S_OUT' err='$S_ERR')"; fi

echo "== AC-3. BASE_SHA == HEAD; tracked.patch applies on a fresh checkout at BASE_SHA; staged new file round-trips =="
fresh_wt; dirty_wt "$FX_WT"
printf 'staged but uncommitted\n' > "$FX_WT/staged.txt"
( cd "$FX_WT" && git add staged.txt ) >/dev/null 2>&1
run_salvage "$SALVAGE" "$FX_WT" --dest "$FX_D/dest" --reason "AC-3"
DIR="$(first_salvage_dir "$FX_D/dest")"
HEAD_SHA="$( cd "$FX_WT" && git rev-parse HEAD )"
BASE_OK=0; [ -n "$DIR" ] && [ "$(cat "$DIR/BASE_SHA" 2>/dev/null)" = "$HEAD_SHA" ] && BASE_OK=1
APPLY_OK=0; STAGED_OK=0
if [ -n "$DIR" ] && ( cd "$FX_REPO" && git worktree add -q --detach "$FX_D/apply" "$(cat "$DIR/BASE_SHA")" ) >/dev/null 2>&1 \
   && ( cd "$FX_D/apply" && git apply "$DIR/tracked.patch" ) >/dev/null 2>&1; then
  cmp -s "$FX_D/apply/a.txt" "$DIR/modified/a.txt" && APPLY_OK=1
  [ -f "$FX_D/apply/staged.txt" ] && cmp -s "$FX_D/apply/staged.txt" "$DIR/modified/staged.txt" && STAGED_OK=1
fi
if [ "$S_RC" -eq 0 ] && [ "$BASE_OK" -eq 1 ] && [ "$APPLY_OK" -eq 1 ] && [ "$STAGED_OK" -eq 1 ]; then
  ok "AC-3: BASE_SHA == HEAD; patch applied on detached checkout == modified/; staged new file round-trips"
else no "AC-3 (rc=$S_RC base=$BASE_OK apply=$APPLY_OK staged=$STAGED_OK dir='$DIR' err='$S_ERR')"; fi

echo "== AC-3b. unborn HEAD: status partial (BASE_SHA failed), no BASE_SHA file, untracked file still captured =="
UB_D="$(mktemp -d)"; UB_D="$(cd "$UB_D" && pwd -P)"
mkdir -p "$UB_D/repo"
( cd "$UB_D/repo" && git init -q && git config user.email t@t.t && git config user.name t ) >/dev/null 2>&1
printf 'never committed\n' > "$UB_D/repo/orphan.txt"
run_salvage "$SALVAGE" "$UB_D/repo" --dest "$UB_D/dest" --reason "AC-3b"
DIR="$(first_salvage_dir "$UB_D/dest")"
UB_STATUS=0; [ -n "$DIR" ] && grep -q '^status: partial (BASE_SHA failed)$' "$DIR/README.md" 2>/dev/null && UB_STATUS=1
UB_BASE=0; [ -n "$DIR" ] && [ ! -e "$DIR/BASE_SHA" ] && grep -q '^BASE_SHA: unknown$' "$DIR/README.md" 2>/dev/null && UB_BASE=1
UB_FILE=0; [ -n "$DIR" ] && cmp -s "$DIR/untracked/orphan.txt" "$UB_D/repo/orphan.txt" && UB_FILE=1
if [ "$S_RC" -eq 0 ] && [ "$UB_STATUS" -eq 1 ] && [ "$UB_BASE" -eq 1 ] && [ "$UB_FILE" -eq 1 ]; then
  ok "AC-3b: unborn HEAD ⇒ status: partial (BASE_SHA failed), BASE_SHA: unknown, no BASE_SHA file, untracked/orphan.txt captured, exit 0"
else no "AC-3b (rc=$S_RC status=$UB_STATUS base=$UB_BASE file=$UB_FILE dir='$DIR' err='$S_ERR')"; fi
rm -rf "$UB_D"

echo "== AC-4. clean worktree ⇒ no directory, no stdout, no stderr, exit 0 =="
if check_ac4 "$SALVAGE"; then ok "AC-4: clean tree — absent dest stays absent, existing dest gains no entry, silent, exit 0"
else no "AC-4 (rc=$S_RC out='$S_OUT' err='$S_ERR')"; fi

echo "== AC-5. gitignored .supervisor/ runtime state is not uncommitted work =="
fresh_wt
mkdir -p "$FX_WT/.supervisor/logs" "$FX_WT/.supervisor/scratch"
printf '{}\n' > "$FX_WT/.supervisor/logs/x.jsonl"; printf 'y\n' > "$FX_WT/.supervisor/scratch/y"
run_salvage "$SALVAGE" "$FX_WT" --dest "$FX_D/dest5a"
IGN_ONLY_OK=0; [ "$S_RC" -eq 0 ] && [ -z "$S_OUT" ] && [ -z "$S_ERR" ] && [ ! -e "$FX_D/dest5a" ] && IGN_ONLY_OK=1
printf 'real\n' > "$FX_WT/real.txt"
run_salvage "$SALVAGE" "$FX_WT" --dest "$FX_D/dest5b"
DIR="$(first_salvage_dir "$FX_D/dest5b")"
MIXED_OK=0
if [ -n "$DIR" ] && [ -f "$DIR/untracked/real.txt" ] && [ ! -e "$DIR/untracked/.supervisor" ] \
   && [ "$(find "$DIR/untracked" -type f | wc -l | tr -d ' ')" = "1" ]; then MIXED_OK=1; fi
NOTCAP_OK=0; [ -n "$DIR" ] && grep -q '^## Not captured' "$DIR/README.md" 2>/dev/null \
  && grep -q 'not uncommitted work' "$DIR/README.md" && NOTCAP_OK=1
if [ "$IGN_ONLY_OK" -eq 1 ] && [ "$MIXED_OK" -eq 1 ] && [ "$NOTCAP_OK" -eq 1 ]; then
  ok "AC-5: ignored-only tree is clean; mixed tree salvages only real.txt; README has 'Not captured'"
else no "AC-5 (ignored_only=$IGN_ONLY_OK mixed=$MIXED_OK notcap=$NOTCAP_OK dir='$DIR')"; fi

echo "== AC-6(a). direct: unwritable --dest on a DIRTY tree ⇒ exit 0, ONE stderr line, nothing created, --force still removes =="
fresh_wt; dirty_wt "$FX_WT"
: > "$FX_D/destfile"
run_salvage "$SALVAGE" "$FX_WT" --dest "$FX_D/destfile" --reason "AC-6a"
FILE_OK=0; [ "$S_RC" -eq 0 ] && [ "$S_ERR_LINES" -eq 1 ] && [ -z "$S_OUT" ] && [ -f "$FX_D/destfile" ] \
  && [ ! -s "$FX_D/destfile" ] && FILE_OK=1
RO_OK=1
if [ "$(id -u)" -ne 0 ]; then
  RO_OK=0
  mkdir -p "$FX_D/ro"; chmod 0555 "$FX_D/ro"
  run_salvage "$SALVAGE" "$FX_WT" --dest "$FX_D/ro/salvage" --reason "AC-6a"
  [ "$S_RC" -eq 0 ] && [ "$S_ERR_LINES" -eq 1 ] && [ -z "$S_OUT" ] && [ ! -e "$FX_D/ro/salvage" ] && RO_OK=1
  chmod 0755 "$FX_D/ro"
fi
RM_OK=0; ( cd "$FX_REPO" && git worktree remove --force "$FX_WT" ) >/dev/null 2>&1 && [ ! -d "$FX_WT" ] && RM_OK=1
if [ "$FILE_OK" -eq 1 ] && [ "$RO_OK" -eq 1 ] && [ "$RM_OK" -eq 1 ]; then
  ok "AC-6(a): dest=FILE and dest under 0555 parent — exit 0, one stderr line, nothing created; --force removal still succeeds"
else no "AC-6(a) (file=$FILE_OK ro=$RO_OK rm=$RM_OK err='$S_ERR' lines=$S_ERR_LINES)"; fi

echo "== AC-6(b). FINALIZE-shaped: absent salvage script (127) as a SEPARATE statement, then plain remove still removes a clean tree =="
fresh_wt
ABSENT="$FX_D/no-such-dir/worktree-salvage.sh"
( cd "$FX_REPO"
  bash "$ABSENT" "$FX_WT" --reason "FINALIZE step 4"
  git worktree remove "$FX_WT"
) >/dev/null 2>&1
if [ ! -d "$FX_WT" ] && ! ( cd "$FX_REPO" && git worktree list | grep -qF "$FX_WT" ); then
  ok "AC-6(b): salvage absent (exit 127) did not prevent the separate-statement remove"
else no "AC-6(b): worktree still present after the documented sequence"; fi

echo "== AC-6(c). trap path: .supervisor/salvage is a FILE + dirtying stub ⇒ trap still removes sibling, marker exists, lock gone, no salvage dir =="
fresh_git_repo
: > "$FX_REPO/.supervisor/salvage"
run_real "$DISPATCH" "$FX_REPO" "$PR"
WT="$(expected_wt_path "$FX_REPO")"; H="$(pr_hash)"
LOCK="$FX_REPO/.supervisor/review-dispatch/$H.lock"
wait_for_teardown "$FX_REPO" "$WT" "$LOCK" || true
REMOVED=0; worktree_gone "$FX_REPO" "$WT" && REMOVED=1
MARKER=0; [ -f "$FX_REPO/.supervisor/review-dispatch/$H" ] && MARKER=1
LOCK_GONE=0; [ ! -d "$LOCK" ] && LOCK_GONE=1
NO_SALV=0; [ -f "$FX_REPO/.supervisor/salvage" ] && [ ! -d "$FX_REPO/.supervisor/salvage" ] && NO_SALV=1
RAN=0; grep -qF "cwd=$WT" "$FX_CLAUDE_LOG" 2>/dev/null && RAN=1
if [ "$RUN_RC" -eq 0 ] && [ "$REMOVED" -eq 1 ] && [ "$MARKER" -eq 1 ] && [ "$LOCK_GONE" -eq 1 ] && [ "$NO_SALV" -eq 1 ] && [ "$RAN" -eq 1 ]; then
  ok "AC-6(c): salvage failed against the FILE, trap still removed the sibling; marker present, lock gone, no salvage dir"
else no "AC-6(c) (rc=$RUN_RC removed=$REMOVED marker=$MARKER lock_gone=$LOCK_GONE no_salvage=$NO_SALV ran=$RAN)"; fi

echo "== AC-6(d). absent tool: dispatcher copy WITHOUT worktree-salvage.sh still dispatches and its trap still removes =="
NOTOOL="$SCRATCH/notool"; mkdir -p "$NOTOOL"
cp "$DISPATCH" "$NOTOOL/dispatch-pr-review.sh"; cp "$AUDIT" "$NOTOOL/worktree-audit.sh"; copy_guard_siblings "$NOTOOL"
fresh_git_repo
run_real "$NOTOOL/dispatch-pr-review.sh" "$FX_REPO" "$PR"
WT="$(expected_wt_path "$FX_REPO")"; H="$(pr_hash)"
LOCK="$FX_REPO/.supervisor/review-dispatch/$H.lock"
wait_for_teardown "$FX_REPO" "$WT" "$LOCK" || true
REMOVED=0; worktree_gone "$FX_REPO" "$WT" && REMOVED=1
MARKER=0; [ -f "$FX_REPO/.supervisor/review-dispatch/$H" ] && MARKER=1
LOCK_GONE=0; [ ! -d "$LOCK" ] && LOCK_GONE=1
NO_SALV=0; [ ! -e "$FX_REPO/.supervisor/salvage" ] && NO_SALV=1
if [ "$RUN_RC" -eq 0 ] && [ "$REMOVED" -eq 1 ] && [ "$MARKER" -eq 1 ] && [ "$LOCK_GONE" -eq 1 ] && [ "$NO_SALV" -eq 1 ]; then
  ok "AC-6(d): no worktree-salvage.sh sibling (127 inside || true) — dispatched, marker present, trap removed, lock gone"
else no "AC-6(d) (rc=$RUN_RC removed=$REMOVED marker=$MARKER lock_gone=$LOCK_GONE no_salvage=$NO_SALV)"; fi

echo "== AC-7. REAL dispatcher trap path: dirtying stub ⇒ sibling gone, salvage holds both files, BASE_SHA == PR head, reason: review-drain teardown =="
if check_ac7 "$DISPATCH"; then ok "AC-7: trap salvaged modified/head.txt + untracked/notes/new.md (cmp), BASE_SHA == head SHA, reason: review-drain teardown"
else no "AC-7: trap-path salvage missing or wrong (repo=$FX_REPO)"; fi

echo "== AC-7b. pre-add cleanup site: pre-existing DIRTY sibling salvaged with reason: dispatch pre-add cleanup; dispatch completes =="
if check_ac7b "$DISPATCH"; then ok "AC-7b: stale dirty sibling salvaged (reason: dispatch pre-add cleanup), marker written, stub ran"
else no "AC-7b: pre-add cleanup salvage missing or dispatch did not complete (repo=$FX_REPO)"; fi

echo "== AC-7c. trap path with RUN_LOG's directory DELETED: salvage still runs (capture-then-append), sibling + lock gone, marker present =="
if check_ac7c "$DISPATCH"; then ok "AC-7c: .supervisor/logs gone at trap time — salvage dir still holds both files; worktree removed, lock gone, marker present"
else no "AC-7c: salvage skipped or teardown incomplete with RUN_LOG's directory absent (repo=$FX_REPO reason=${AC7C_FAIL:-unknown})"; fi
# Mutation control for AC-7c: re-apply the pre-fix `… >>"$_log" 2>&1 || true` form
# (a failed redirect makes bash SKIP the simple command) in a scratch copy and
# assert the arm goes RED — otherwise the arm is not discriminating on the class.
MUT7_DIR="$SCRATCH/mutant-ac7c"; mkdir -p "$MUT7_DIR"
cp "$SALVAGE" "$MUT7_DIR/worktree-salvage.sh"; cp "$AUDIT" "$MUT7_DIR/worktree-audit.sh"; copy_guard_siblings "$MUT7_DIR"
awk -v old='  [ -n "$_salvage" ] && bash "$_salvage" "$_wt" --dest "$_mg/.supervisor/salvage" --reason "review-drain teardown" >>"$_log" 2>&1 || true' \
  'index($0, "_out=\"$(bash \"$_salvage\"") > 0 { print old; next } { print }' "$DISPATCH" > "$MUT7_DIR/dispatch-pr-review.sh"
MUT7="$MUT7_DIR/dispatch-pr-review.sh"
MUT7_GATE=0
if [ -s "$MUT7" ] && ! cmp -s "$MUT7" "$DISPATCH" && bash -n "$MUT7" 2>/dev/null \
   && grep -qF -e '--reason "review-drain teardown" >>"$_log" 2>&1 || true' "$MUT7"; then MUT7_GATE=1; fi
if [ "$MUT7_GATE" -eq 1 ]; then
  ok "AC-7c mutant gate: pre-fix redirect form re-applied, non-empty, cmp-different, bash -n clean"
  if check_ac7c "$MUT7"; then no "AC-7c survived the pre-fix redirect form (vacuous: arm does not discriminate)"; else ok "AC-7c RED against the pre-fix redirect form (salvage skipped when \$_log is unwritable)"; fi
  if check_ac7 "$MUT7"; then ok "AC-7 GREEN against the AC-7c mutant (positive control: the mutant only breaks the unwritable-log path)"; else no "AC-7 went red against the AC-7c mutant — mutant broke more than the redirect, not discriminating"; fi
else
  no "AC-7c mutant gate: mutant not usable (empty, identical, syntax error, or old form not re-applied) — control skipped"
fi

echo "== AC-7d. teardown window WIDENED (rm stalls on *.lock): worktree gone while lock pending, AC-7c still holds =="
if check_ac7d "$DISPATCH"; then ok "AC-7d: lock observed present after the worktree vanished (window real, lock released LAST); synced on the lock — salvage, marker, lock all correct"
else no "AC-7d: widened teardown window (repo=$FX_REPO reason=${AC7C_FAIL:-unknown})"; fi
# Mutation control for the lock assertion: a trap that never releases the lock must
# turn AC-7c RED with reason=lock_present (the sync point times out, ~10s) — else the
# lock half of the arm is vacuous. Scratch copy with the trap's `rm -rf "$_lock"`
# line deleted, gated non-empty + cmp-different + bash -n + line really gone.
MUT7L_DIR="$SCRATCH/mutant-ac7c-lock"; mkdir -p "$MUT7L_DIR"
cp "$SALVAGE" "$MUT7L_DIR/worktree-salvage.sh"; cp "$AUDIT" "$MUT7L_DIR/worktree-audit.sh"; copy_guard_siblings "$MUT7L_DIR"
# Whole-line match (-x): the dispatcher's comments also spell `rm -rf "$_lock"`.
grep -vxF '  rm -rf "$_lock" 2>/dev/null || true' "$DISPATCH" > "$MUT7L_DIR/dispatch-pr-review.sh"
MUT7L="$MUT7L_DIR/dispatch-pr-review.sh"
if [ -s "$MUT7L" ] && ! cmp -s "$MUT7L" "$DISPATCH" && bash -n "$MUT7L" 2>/dev/null \
   && ! grep -qxF '  rm -rf "$_lock" 2>/dev/null || true' "$MUT7L"; then
  ok "AC-7c lock-mutant gate: trap's lock release deleted, non-empty, cmp-different, bash -n clean"
  if check_ac7c "$MUT7L"; then no "AC-7c survived a trap that never releases the lock (vacuous: lock half does not discriminate)"
  elif [ "${AC7C_FAIL:-}" = "lock_present" ]; then ok "AC-7c RED with reason=lock_present against the lock-keeping trap"
  else no "AC-7c RED against the lock-keeping trap but for the wrong reason (${AC7C_FAIL:-unknown}) — arm not isolating the lock"; fi
  # The stranded lock must not leak past the suite: the fixture dir is temp, but be explicit.
  rm -rf "$FX_REPO/.supervisor/review-dispatch/$(pr_hash).lock" 2>/dev/null || true
else
  no "AC-7c lock-mutant gate: mutant not usable (empty, identical, syntax error, or line still present) — control skipped"
fi

echo "== AC-8. README is accurate =="
fresh_wt; dirty_wt "$FX_WT"
run_salvage "$SALVAGE" "$FX_WT" --dest "$FX_D/dest" --reason "AC-8"
DIR="$(first_salvage_dir "$FX_D/dest")"
README="$DIR/README.md"
R_SHA=0; [ -f "$README" ] && grep -qF "$(cat "$DIR/BASE_SHA")" "$README" && R_SHA=1
R_MAIN=0; grep -qF 'will NOT apply to current' "$README" 2>/dev/null && grep -qF 'main' "$README" && R_MAIN=1
R_INC=0; grep -qF 'git checkout -b salvage-' "$README" 2>/dev/null && grep -qF 'git apply tracked.patch' "$README" && R_INC=1
L_MOD="$(grep -nF 'modified/' "$README" 2>/dev/null | head -1 | cut -d: -f1)"
L_PATCH="$(grep -nF 'tracked.patch' "$README" 2>/dev/null | head -1 | cut -d: -f1)"
R_ORDER=0; [ -n "$L_MOD" ] && [ -n "$L_PATCH" ] && [ "$L_MOD" -lt "$L_PATCH" ] && R_ORDER=1
R_FIELDS=0; grep -q '^reason: AC-8$' "$README" 2>/dev/null && grep -q '^status: complete$' "$README" && grep -q '^branch: ' "$README" && R_FIELDS=1
if [ "$R_SHA" -eq 1 ] && [ "$R_MAIN" -eq 1 ] && [ "$R_INC" -eq 1 ] && [ "$R_ORDER" -eq 1 ] && [ "$R_FIELDS" -eq 1 ]; then
  ok "AC-8: README has BASE_SHA literal, 'will NOT apply to current' + main, the checkout/apply incantation, modified/ (line $L_MOD) before tracked.patch (line $L_PATCH), reason/status/branch fields"
else no "AC-8 (sha=$R_SHA main=$R_MAIN incantation=$R_INC order=$R_ORDER fields=$R_FIELDS readme='$README')"; fi

echo "== AC-9. no collision: distinct dirs; pinned TS with -ts and -2 taken ⇒ -3; hostile TS ignored; 999 cap falls through =="
fresh_wt one; dirty_wt "$FX_WT"; D9="$FX_D"; WT1="$FX_WT"
( cd "$FX_REPO" && git worktree add -q --detach "$FX_D/two" HEAD ) >/dev/null 2>&1
printf 'two\n' > "$FX_D/two/a.txt"
run_salvage "$SALVAGE" "$WT1" --dest "$D9/dest"
run_salvage "$SALVAGE" "$FX_D/two" --dest "$D9/dest"
N_DIRS="$(ls -1d "$D9/dest"/*/ 2>/dev/null | wc -l | tr -d ' ')"
DISTINCT_OK=0
if [ "$N_DIRS" = "2" ] && cmp -s "$D9/dest"/one-*/modified/a.txt "$D9/exp-a.txt" \
   && [ "$(cat "$D9/dest"/two-*/modified/a.txt)" = "two" ]; then DISTINCT_OK=1; fi
# pinned TS, <name>-<ts> and <name>-<ts>-2 pre-created ⇒ lands in -3
PIN="20200101T000000Z"
mkdir -p "$D9/pin/one-$PIN" "$D9/pin/one-$PIN-2"
LOOMWRIGHT_SALVAGE_TS="$PIN" run_salvage "$SALVAGE" "$WT1" --dest "$D9/pin"
SUFFIX_OK=0; [ "$S_OUT" = "$D9/pin/one-$PIN-3" ] && [ -f "$D9/pin/one-$PIN-3/modified/a.txt" ] && SUFFIX_OK=1
# hostile TS ignored: lands under the normal name inside --dest; nothing escapes
mkdir -p "$D9/h/dest"
LOOMWRIGHT_SALVAGE_TS='../../evil' run_salvage "$SALVAGE" "$WT1" --dest "$D9/h/dest"
HOSTILE_OK=0
case "$(basename "$S_OUT")" in
  one-[0-9][0-9][0-9][0-9][0-9][0-9][0-9][0-9]T[0-9][0-9][0-9][0-9][0-9][0-9]Z)
    [ "$(dirname "$S_OUT")" = "$D9/h/dest" ] && [ -d "$S_OUT" ] && ! ls -d "$D9"/evil* "$D9/h"/evil* >/dev/null 2>&1 && HOSTILE_OK=1 ;;
esac
# 999 cap: <name>-<ts> plus -2 … -999 pre-created ⇒ exit 0, one stderr line, no new entry
mkdir -p "$D9/cap/one-$PIN"
i=2; ARGS=""
while [ "$i" -le 999 ]; do mkdir "$D9/cap/one-$PIN-$i"; i=$((i+1)); done
CAP_BEFORE="$(ls -1 "$D9/cap" | wc -l | tr -d ' ')"
LOOMWRIGHT_SALVAGE_TS="$PIN" run_salvage "$SALVAGE" "$WT1" --dest "$D9/cap"
CAP_AFTER="$(ls -1 "$D9/cap" | wc -l | tr -d ' ')"
CAP_OK=0; [ "$S_RC" -eq 0 ] && [ "$S_ERR_LINES" -eq 1 ] && [ -z "$S_OUT" ] && [ "$CAP_BEFORE" = "999" ] && [ "$CAP_AFTER" = "999" ] && CAP_OK=1
if [ "$DISTINCT_OK" -eq 1 ] && [ "$SUFFIX_OK" -eq 1 ] && [ "$HOSTILE_OK" -eq 1 ] && [ "$CAP_OK" -eq 1 ]; then
  ok "AC-9: two worktrees → 2 dirs intact; pinned TS lands in -3; '../../evil' TS ignored; 999 cap → exit 0, one stderr line, no new entry"
else no "AC-9 (distinct=$DISTINCT_OK suffix=$SUFFIX_OK hostile=$HOSTILE_OK cap=$CAP_OK out='$S_OUT' err='$S_ERR' before=$CAP_BEFORE after=$CAP_AFTER)"; fi

echo "== AC-10. mutation control: capture short-circuited ⇒ AC-1/AC-2/AC-7/AC-7b RED, AC-4 GREEN =="
MUT_DIR="$SCRATCH/mutant"; mkdir -p "$MUT_DIR"
cp "$DISPATCH" "$MUT_DIR/dispatch-pr-review.sh"; cp "$AUDIT" "$MUT_DIR/worktree-audit.sh"; copy_guard_siblings "$MUT_DIR"
awk '{print} /SALVAGE_MUTANT_ANCHOR/{print "exit 0"}' "$SALVAGE" > "$MUT_DIR/worktree-salvage.sh"
MUT="$MUT_DIR/worktree-salvage.sh"
GATE_OK=0
if [ -s "$MUT" ] && ! cmp -s "$MUT" "$SALVAGE" && bash -n "$MUT" 2>/dev/null \
   && [ -f "$MUT_DIR/dispatch-pr-review.sh" ] && [ -f "$MUT_DIR/worktree-audit.sh" ]; then GATE_OK=1; fi
if [ "$GATE_OK" -eq 1 ]; then
  ok "AC-10 gate: mutant non-empty, cmp-different, bash -n clean, copied with both dirname-siblings"
  if check_ac1 "$MUT"; then no "AC-10: AC-1 survived the mutant (vacuous)"; else ok "AC-10: AC-1 RED against the mutant"; fi
  if check_ac2 "$MUT"; then no "AC-10: AC-2 survived the mutant (vacuous)"; else ok "AC-10: AC-2 RED against the mutant"; fi
  if check_ac4 "$MUT"; then ok "AC-10: AC-4 GREEN against the mutant (positive control: harness ran)"; else no "AC-10: AC-4 went red against the mutant — harness broken, not discriminating"; fi
  if check_ac7 "$MUT_DIR/dispatch-pr-review.sh"; then no "AC-10: AC-7 survived the mutant (vacuous)"; else ok "AC-10: AC-7 RED against the mutant"; fi
  if check_ac7b "$MUT_DIR/dispatch-pr-review.sh"; then no "AC-10: AC-7b survived the mutant (vacuous)"; else ok "AC-10: AC-7b RED against the mutant"; fi
else
  no "AC-10 gate: mutant not usable (empty, identical, or syntax error) — mutation group skipped"
fi

echo "== AC-11. static seams: 4 non-comment --force sites each preceded by its --reason call; every prose remove has a salvage line above =="
SEAM_OK=0; dispatcher_seam_ok "$DISPATCH" && SEAM_OK=1
# every `git worktree remove` line in the two skills has a salvage line directly above
PROSE_OK=1; PROSE_MISS=""
for F in "$ASYNC_SKILL" "$ASYNC_FINALIZE" "$WORKFLOW_SKILL"; do
  for N in $(grep -n '^[[:space:]]*git worktree remove' "$F" | cut -d: -f1); do
    # The line directly above must be a NON-COMMENT salvage call (same rule as the
    # dispatcher seam — a `# … worktree-salvage.sh …` comment does not satisfy it).
    if ! sed -n "$((N-1))p" "$F" | grep -vE '^[[:space:]]*#' | grep -q 'worktree-salvage.sh'; then PROSE_OK=0; PROSE_MISS="$PROSE_MISS $(basename "$(dirname "$F")"):$N"; fi
  done
done
L_SALV="$(grep -n 'worktree-salvage.sh ../{project}-{subtask_id}' "$ASYNC_FINALIZE" | head -1 | cut -d: -f1)"
L_RM="$(grep -n 'git worktree remove ../{project}-{subtask_id}' "$ASYNC_FINALIZE" | head -1 | cut -d: -f1)"
FIN_OK=0; [ -n "$L_SALV" ] && [ -n "$L_RM" ] && [ "$L_SALV" -lt "$L_RM" ] && FIN_OK=1
if [ "$SEAM_OK" -eq 1 ] && [ "$PROSE_OK" -eq 1 ] && [ "$FIN_OK" -eq 1 ]; then
  ok "AC-11 seams: $N_SITES non-comment --force sites each preceded by its --reason call; every prose remove has a salvage line above; FINALIZE salvage (line $L_SALV) precedes remove (line $L_RM)"
else no "AC-11 seams (sites=$N_SITES reasons='$FOUND_REASONS' prose_ok=$PROSE_OK missing='$PROSE_MISS' finalize_salvage=$L_SALV finalize_remove=$L_RM)"; fi
# Mutation control for the comment-skip: comment out the trap's salvage call in a
# scratch copy (siblings beside it) and assert the dispatcher seam goes RED. A seam
# that still reports the commented line as a live call is not a seam.
MUT11_DIR="$SCRATCH/mutant-ac11"; mkdir -p "$MUT11_DIR"
cp "$SALVAGE" "$MUT11_DIR/worktree-salvage.sh"; cp "$AUDIT" "$MUT11_DIR/worktree-audit.sh"; copy_guard_siblings "$MUT11_DIR"
awk 'index($0, "--reason \"review-drain teardown\"") > 0 && $0 !~ /^[[:space:]]*#/ { print "#" $0; next } { print }' \
  "$DISPATCH" > "$MUT11_DIR/dispatch-pr-review.sh"
MUT11="$MUT11_DIR/dispatch-pr-review.sh"
MUT11_GATE=0
if [ -s "$MUT11" ] && ! cmp -s "$MUT11" "$DISPATCH" && bash -n "$MUT11" 2>/dev/null \
   && [ "$(grep -c '^#.*--reason "review-drain teardown"' "$MUT11")" -eq 1 ]; then MUT11_GATE=1; fi
if [ "$MUT11_GATE" -eq 1 ]; then
  ok "AC-11 mutant gate: trap salvage line commented out in a scratch copy (exactly one), non-empty, cmp-different, bash -n clean"
  if dispatcher_seam_ok "$MUT11"; then no "AC-11 seam survived the commented-out trap salvage (comment-skip vacuous; reasons='$FOUND_REASONS')"
  else ok "AC-11 seam RED against the commented-out trap salvage (sites=$N_SITES reasons='$FOUND_REASONS')"; fi
else
  no "AC-11 mutant gate: mutant not usable (empty, identical, syntax error, or not exactly one line commented) — control skipped"
fi

echo "== AC-12. untracked nested repository ⇒ untracked/nested/ verbatim (.git included), README names it, status: complete =="
if check_ac12 "$SALVAGE"; then ok "AC-12: untracked/nested/file.txt cmp-identical, .git/HEAD present, README 'Nested repositories' + '.git included', status: complete, silent"
else no "AC-12 (rc=$S_RC out='$S_OUT' err='$S_ERR')"; fi
# Mutation control: re-apply the pre-fix silent `continue` for an untracked directory
# in a scratch copy and assert AC-12 goes RED while AC-1 stays GREEN.
MUT12_DIR="$SCRATCH/mutant-ac12"; mkdir -p "$MUT12_DIR"
cp "$DISPATCH" "$MUT12_DIR/dispatch-pr-review.sh"; cp "$AUDIT" "$MUT12_DIR/worktree-audit.sh"; copy_guard_siblings "$MUT12_DIR"
awk 'index($0, "IS_NESTED_REPO=1") > 0 && $0 !~ /^[[:space:]]*#/ { print "    continue"; next } { print }' \
  "$SALVAGE" > "$MUT12_DIR/worktree-salvage.sh"
MUT12="$MUT12_DIR/worktree-salvage.sh"
MUT12_GATE=0
if [ -s "$MUT12" ] && ! cmp -s "$MUT12" "$SALVAGE" && bash -n "$MUT12" 2>/dev/null \
   && ! grep -q '^[^#]*IS_NESTED_REPO=1' "$MUT12"; then MUT12_GATE=1; fi
if [ "$MUT12_GATE" -eq 1 ]; then
  ok "AC-12 mutant gate: pre-fix silent continue re-applied, non-empty, cmp-different, bash -n clean"
  if check_ac12 "$MUT12"; then no "AC-12 survived the silent-continue mutant (vacuous)"; else ok "AC-12 RED against the silent-continue mutant (nested repo dropped, status still complete)"; fi
  if check_ac1 "$MUT12"; then ok "AC-1 GREEN against the AC-12 mutant (positive control: only the untracked-directory path is broken)"; else no "AC-1 went red against the AC-12 mutant — mutant broke more than the untracked-directory path"; fi
else
  no "AC-12 mutant gate: mutant not usable (empty, identical, syntax error, or line not replaced) — control skipped"
fi

echo "== AC-13. modified submodule ⇒ not under modified/, patch has Subproject commit, README item, status: complete =="
SM_D="$(mktemp -d)"; SM_D="$(cd "$SM_D" && pwd -P)"
( git init -q "$SM_D/subrepo" && cd "$SM_D/subrepo" \
    && git config user.email t@t.t && git config user.name t && git config commit.gpgsign false \
    && printf 's\n' > s.txt && git add -A && git commit -qm s ) >/dev/null 2>&1
( git init -q "$SM_D/repo" && cd "$SM_D/repo" \
    && git config user.email t@t.t && git config user.name t && git config commit.gpgsign false \
    && printf '.supervisor/\n' > .gitignore && printf 'a\n' > a.txt && git add -A && git commit -qm base \
    && git -c protocol.file.allow=always submodule add -q "$SM_D/subrepo" sub_mod && git commit -qm addsub \
    && cd sub_mod && git config user.email t@t.t && git config user.name t && git config commit.gpgsign false \
    && printf 't\n' > t.txt && git add -A && git commit -qm inner ) >/dev/null 2>&1
SM_PRE=0; ( cd "$SM_D/repo" && git status --porcelain=v1 -z --untracked-files=all | tr '\0' '\n' | grep -qx ' M sub_mod' ) && SM_PRE=1
run_salvage "$SALVAGE" "$SM_D/repo" --dest "$SM_D/dest" --reason "AC-13"
DIR="$(first_salvage_dir "$SM_D/dest")"
SM_NOT_COPIED=0; [ -n "$DIR" ] && [ ! -e "$DIR/modified/sub_mod" ] && SM_NOT_COPIED=1
SM_PATCH=0; [ -n "$DIR" ] && grep -q '^+Subproject commit ' "$DIR/tracked.patch" 2>/dev/null && SM_PATCH=1
SM_README=0; [ -n "$DIR" ] && grep -q 'submodule is a directory and is not copied' "$DIR/README.md" 2>/dev/null \
  && grep -qF '`Subproject commit` line' "$DIR/README.md" && grep -q '^status: complete$' "$DIR/README.md" && SM_README=1
if [ "$S_RC" -eq 0 ] && [ "$SM_PRE" -eq 1 ] && [ "$SM_NOT_COPIED" -eq 1 ] && [ "$SM_PATCH" -eq 1 ] && [ "$SM_README" -eq 1 ]; then
  ok "AC-13: ' M sub_mod' in the stream; nothing under modified/sub_mod; tracked.patch carries '+Subproject commit'; README submodule item present; status: complete"
else no "AC-13 (rc=$S_RC pre=$SM_PRE not_copied=$SM_NOT_COPIED patch=$SM_PATCH readme=$SM_README dir='$DIR' err='$S_ERR')"; fi
rm -rf "$SM_D"

echo "== AC-14. rename records in the -z stream: origin field consumed exactly once, later entries stay in register =="
if check_ac14 "$SALVAGE"; then ok "AC-14: modified/b.txt + c.txt + z.txt (cmp) present, a.txt absent, no phantom sub/b.txt, exactly 3 files, status: complete"
else no "AC-14 (rc=$S_RC out='$S_OUT' err='$S_ERR' stream='$(cat "$SCRATCH/ac14-stream" 2>/dev/null)')"; fi
# Mutation control: drop the origin-field read in a scratch copy — the stream desyncs
# by one record after each rename; the second rename's origin then lands on the
# real, unmodified sub/b.txt as a phantom copy. AC-14 must go RED; AC-1 stays GREEN.
MUT14_DIR="$SCRATCH/mutant-ac14"; mkdir -p "$MUT14_DIR"
cp "$DISPATCH" "$MUT14_DIR/dispatch-pr-review.sh"; cp "$AUDIT" "$MUT14_DIR/worktree-audit.sh"; copy_guard_siblings "$MUT14_DIR"
awk 'index($0, "_ORIGIN || true ;;") > 0 && $0 !~ /^[[:space:]]*#/ { print "    R?|C?|?R|?C) : ;;"; next } { print }' \
  "$SALVAGE" > "$MUT14_DIR/worktree-salvage.sh"
MUT14="$MUT14_DIR/worktree-salvage.sh"
MUT14_GATE=0
if [ -s "$MUT14" ] && ! cmp -s "$MUT14" "$SALVAGE" && bash -n "$MUT14" 2>/dev/null \
   && ! grep -q '^[^#]*_ORIGIN' "$MUT14"; then MUT14_GATE=1; fi
if [ "$MUT14_GATE" -eq 1 ]; then
  ok "AC-14 mutant gate: origin-field read dropped, non-empty, cmp-different, bash -n clean"
  if check_ac14 "$MUT14"; then no "AC-14 survived the dropped-origin-read mutant (vacuous: arm does not discriminate)"; else ok "AC-14 RED against the dropped-origin-read mutant (phantom modified/sub/b.txt from the desynced stream)"; fi
  if check_ac1 "$MUT14"; then ok "AC-1 GREEN against the AC-14 mutant (positive control: a stream without renames is unaffected)"; else no "AC-1 went red against the AC-14 mutant — mutant broke more than rename parsing"; fi
else
  no "AC-14 mutant gate: mutant not usable (empty, identical, syntax error, or line not replaced) — control skipped"
fi

echo "== AC-15. (six-phase-loop-gaps/02) .supervisor/guard/ marker files never appear under untracked/ =="
# Verify-first per the source requirement's own File Impact Map: worktree-salvage.sh's
# `git status --porcelain=v1 -z --untracked-files=all` call (line ~170) carries NO
# `--ignored` flag, so gitignored paths never reach the untracked scan at all — no
# path-denylist needed. `.gitignore:86` (`.supervisor/*`) covers `.supervisor/guard/`
# with no negating `!.supervisor/guard/` line anywhere. This test PINS that fact as a
# regression guard; it is expected to pass with ZERO code change to worktree-salvage.sh.
fresh_wt ac15
dirty_wt "$FX_WT"
mkdir -p "$FX_WT/.supervisor/guard"
printf '{"session_id":"sess-ac15","armed_at":"2026-09-23T00:00:00Z","by":"test"}\n' > "$FX_WT/.supervisor/guard/sess-ac15.json"
DEST="$FX_D/salvage-ac15"
run_salvage "$SALVAGE" "$FX_WT" --dest "$DEST" --reason "AC-15 guard exclusion"
SDIR="$(first_salvage_dir "$DEST")"
if [ "$S_RC" -eq 0 ] && [ -n "$SDIR" ] && [ -f "$SDIR/untracked/new/dir/f.txt" ] \
   && ! find "$SDIR" -iname '*guard*' 2>/dev/null | grep -q . \
   && ! find "$SDIR/untracked" -path '*.supervisor*' 2>/dev/null | grep -q .; then
  ok "AC-15: real untracked file salvaged, .supervisor/guard/ never appears anywhere under the salvage dir"
else
  no "AC-15 (rc=$S_RC sdir='$SDIR' f_txt=$([ -f "$SDIR/untracked/new/dir/f.txt" ] && echo present || echo absent) guard_hits='$(find "$SDIR" -iname '*guard*' 2>/dev/null)')"
fi

echo "== AC-16. (af/39a) --ignored: gitignored runtime entries copied byte-identical; verdict line last; default unchanged =="
# The host's local settings file — the one harness-specific path these legs need,
# named once (vendor-coupling ratchet); its directory is ${IGN_HS%/*}.
IGN_HS=".claude/settings.local.json"
# ign_wt — fresh_wt with the host settings dir ignored too (info/exclude lives in the common
# dir, so it covers the worktree) and the three runtime entries present; expected copies kept
# in FX_D/exp-ign.
ign_wt() {
  fresh_wt "${1:-wt}"
  printf '%s/\n' "${IGN_HS%/*}" >> "$FX_REPO/.git/info/exclude"
  mkdir -p "$FX_WT/.supervisor/logs" "$FX_WT/.supervisor/postmortem" "$FX_WT/${IGN_HS%/*}"
  printf '{"event":"session_start"}\n' > "$FX_WT/.supervisor/logs/s1.jsonl"
  printf '{"automate_key":"k"}\n' > "$FX_WT/.supervisor/postmortem/results.jsonl"
  printf '{"permissions":{"allow":[]}}\n' > "$FX_WT/$IGN_HS"
  mkdir -p "$FX_D/exp-ign"; cp -pR "$FX_WT/.supervisor" "$FX_WT/${IGN_HS%/*}" "$FX_D/exp-ign/"
}
# check_ac16a <script> — clean tree + 3 entries: first stdout line the salvage dir, LAST line
# `ignored: ok 3`, every entry cmp-identical under <dir>/ignored/<rel>, exit 0.
check_ac16a() {
  ign_wt ac16a
  run_salvage "$1" "$FX_WT" --dest "$FX_D/d16a" --ignored --reason "AC-16a"
  local dir last e
  dir="$(printf '%s\n' "$S_OUT" | head -n1)"; last="$(printf '%s\n' "$S_OUT" | tail -n1)"
  [ "$S_RC" -eq 0 ] && [ -d "$dir" ] && [ "$last" = "ignored: ok 3" ] || return 1
  for e in .supervisor/logs/s1.jsonl .supervisor/postmortem/results.jsonl "$IGN_HS"; do
    cmp -s "$FX_D/exp-ign/$e" "$dir/ignored/$e" || return 1
  done
  return 0
}
if check_ac16a "$SALVAGE"; then ok "AC-16a: clean tree, 3 gitignored entries ⇒ salvage dir first, 'ignored: ok 3' last, each byte-identical under ignored/"
else no "AC-16a (rc=$S_RC out='$S_OUT' err='$S_ERR')"; fi
DIR16="$(printf '%s\n' "$S_OUT" | head -n1)"
grep -q '^## Gitignored runtime content (--ignored)' "$DIR16/README.md" 2>/dev/null && grep -qF 'Verdict: ignored: ok 3' "$DIR16/README.md" \
  && ok "AC-16a: README names the --ignored section and its verdict" || no "AC-16a README: $(cat "$DIR16/README.md" 2>/dev/null | tail -n4 | tr '\n' '|')"
run_salvage "$SALVAGE" "$FX_WT" --dest "$FX_D/d16c"
[ "$S_RC" -eq 0 ] && [ -z "$S_OUT" ] && [ -z "$S_ERR" ] && [ ! -e "$FX_D/d16c" ] \
  && ok "AC-16c: WITHOUT --ignored the same tree is clean — silent, no directory, exit 0 (default byte-unchanged)" || no "AC-16c (out='$S_OUT' err='$S_ERR')"
fresh_wt ac16b
run_salvage "$SALVAGE" "$FX_WT" --dest "$FX_D/d16b" --ignored
[ "$S_RC" -eq 0 ] && [ "$S_OUT" = "ignored: ok 0" ] && [ -z "$S_ERR" ] && [ ! -e "$FX_D/d16b" ] \
  && ok "AC-16b: clean tree, no entry present ⇒ stdout exactly 'ignored: ok 0', no directory" || no "AC-16b (out='$S_OUT' err='$S_ERR')"
ign_wt ac16d; dirty_wt "$FX_WT"; rm -f "$FX_WT/$IGN_HS"
run_salvage "$SALVAGE" "$FX_WT" --dest "$FX_D/d16d" --ignored
DIR16="$(printf '%s\n' "$S_OUT" | head -n1)"
[ "$S_RC" -eq 0 ] && [ "$(printf '%s\n' "$S_OUT" | tail -n1)" = "ignored: ok 2" ] && cmp -s "$FX_D/exp-a.txt" "$DIR16/modified/a.txt" \
  && cmp -s "$FX_D/exp-ign/.supervisor/logs/s1.jsonl" "$DIR16/ignored/.supervisor/logs/s1.jsonl" && [ ! -e "$DIR16/ignored/${IGN_HS%/*}" ] \
  && ok "AC-16d: dirty tree ⇒ the normal capture AND the 2 present entries; an absent entry is not counted" || no "AC-16d (out='$S_OUT')"
if [ "$(id -u)" -ne 0 ]; then
  ign_wt ac16e; chmod 000 "$FX_WT/.supervisor/logs/s1.jsonl"
  run_salvage "$SALVAGE" "$FX_WT" --dest "$FX_D/d16e" --ignored
  chmod 644 "$FX_WT/.supervisor/logs/s1.jsonl"
  [ "$S_RC" -eq 0 ] && [ "$(printf '%s\n' "$S_OUT" | tail -n1)" = "ignored: failed .supervisor/logs — copy failed" ] \
    && ok "AC-16e: an entry that cannot be copied ⇒ last line 'ignored: failed .supervisor/logs — copy failed', exit 0" || no "AC-16e (rc=$S_RC out='$S_OUT')"
  ign_wt ac16f; mkdir -p "$FX_D/ro16"; chmod 0555 "$FX_D/ro16"
  run_salvage "$SALVAGE" "$FX_WT" --dest "$FX_D/ro16/salvage" --ignored
  chmod 0755 "$FX_D/ro16"
  [ "$S_RC" -eq 0 ] && [ "$S_ERR_LINES" -eq 1 ] && [ "$S_OUT" = "ignored: failed .supervisor/logs — cannot create destination $FX_D/ro16/salvage" ] \
    && ok "AC-16f: unwritable destination ⇒ verdict names the first pending entry, one stderr line, exit 0" || no "AC-16f (rc=$S_RC out='$S_OUT' err='$S_ERR')"
else
  echo "  note: running as root — AC-16e/f (unreadable / unwritable) skipped"
fi
# AC-16g pin mutation: the copy of the ignored entries deleted ⇒ AC-16a RED.
MUT16="$SCRATCH/mut16/worktree-salvage.sh"; mkdir -p "$SCRATCH/mut16"
sed 's/! cp -pR "\$WT_TOP\/\$IGN_REL" "\$IGN_DST" 2>\/dev\/null/! true/' "$SALVAGE" > "$MUT16"
if [ -s "$MUT16" ] && ! cmp -s "$MUT16" "$SALVAGE" && bash -n "$MUT16" 2>/dev/null; then
  if check_ac16a "$MUT16"; then no "AC-16g: AC-16a survived the copy-deleted mutant (vacuous)"; else ok "AC-16g: AC-16a RED against the mutant without the ignored-entry copy ($(printf '%s\n' "$S_OUT" | tail -n1))"; fi
else
  no "AC-16g gate: mutant not usable (empty, identical, or syntax error)"
fi

echo "== AC-17. (af/39a review) --ignored / --check-ignored: gitignored content the list does not cover fails CLOSED =="
# ign_extra <pattern> — one more ignore pattern for the fixture (info/exclude covers the worktree).
ign_extra() { printf '%s\n' "$1" >> "$FX_REPO/.git/info/exclude"; }
# check_ac17a <script> — the AC-16 tree plus a gitignored `.env` (a secret no list covers):
# --ignored's LAST line names it; the salvaged entries are still copied.
check_ac17a() {
  ign_wt ac17a; ign_extra .env; printf 'SECRET=1\n' > "$FX_WT/.env"
  run_salvage "$1" "$FX_WT" --dest "$FX_D/d17a" --ignored --reason "AC-17a"
  [ "$S_RC" -eq 0 ] && [ "$(printf '%s\n' "$S_OUT" | tail -n1)" = "ignored: failed .env — unsalvaged ignored content" ]
}
if check_ac17a "$SALVAGE"; then ok "AC-17a: a gitignored .env ⇒ last line 'ignored: failed .env — unsalvaged ignored content', exit 0 (the caller keeps the worktree)"
else no "AC-17a (rc=$S_RC out='$S_OUT' err='$S_ERR')"; fi
run_salvage "$SALVAGE" "$FX_WT" --check-ignored
[ "$S_RC" -eq 0 ] && [ "$S_OUT" = "ignored-check: unsalvaged .env" ] && [ -z "$S_ERR" ] && [ "$(cat "$FX_WT/.env")" = "SECRET=1" ] \
  && ok "AC-17b: --check-ignored (read-only) prints exactly 'ignored-check: unsalvaged .env'" || no "AC-17b (out='$S_OUT' err='$S_ERR')"
run_salvage "$SALVAGE" "$FX_WT" --dest "$FX_D/d17c" --ignored --allow-unsalvaged
[ "$S_RC" -eq 0 ] && [ "$(printf '%s\n' "$S_OUT" | tail -n1)" = "ignored: ok 3" ] \
  && ok "AC-17c: --allow-unsalvaged drops only the coverage verdict ('ignored: ok 3')" || no "AC-17c (out='$S_OUT')"
fresh_wt ac17d; ign_extra .env; printf 'SECRET=1\n' > "$FX_WT/.env"
run_salvage "$SALVAGE" "$FX_WT" --dest "$FX_D/d17d" --ignored
[ "$S_RC" -eq 0 ] && [ "$S_OUT" = "ignored: failed .env — unsalvaged ignored content" ] && [ ! -e "$FX_D/d17d" ] \
  && ok "AC-17d: a clean tree with no salvage-list entry but a .env ⇒ only the failed verdict, no directory" || no "AC-17d (out='$S_OUT')"
ign_wt ac17e; printf 'state\n' > "$FX_WT/.supervisor/state.md"
run_salvage "$SALVAGE" "$FX_WT" --check-ignored
[ "$S_OUT" = "ignored-check: unsalvaged .supervisor/state.md" ] \
  && ok "AC-17e: .supervisor/state.md beside the salvaged logs is named (the collapsed .supervisor/ is descended)" || no "AC-17e (out='$S_OUT')"
# ac17_pkg — a committed package.json at the worktree top (the tree stays clean): the
# manifest that makes a top-level node_modules/ regenerable.
ac17_pkg() { printf '{}\n' > "$FX_WT/package.json"; ( cd "$FX_WT" && git add package.json && git commit -qm pkg ) >/dev/null 2>&1; }
ign_wt ac17f; ac17_pkg; ign_extra node_modules/; mkdir -p "$FX_WT/node_modules/pkg"; printf 'x\n' > "$FX_WT/node_modules/pkg/i.js"
run_salvage "$SALVAGE" "$FX_WT" --check-ignored; ck17="$S_OUT"
run_salvage "$SALVAGE" "$FX_WT" --dest "$FX_D/d17f" --ignored
[ "$ck17" = "ignored-check: ok" ] && [ "$(printf '%s\n' "$S_OUT" | tail -n1)" = "ignored: ok 3" ] && [ ! -e "$(printf '%s\n' "$S_OUT" | head -n1)/ignored/node_modules" ] \
  && ok "AC-17f: only a top-level node_modules/ beside its package.json beyond the list ⇒ 'ignored-check: ok' and 'ignored: ok 3' (regenerable, not copied)" || no "AC-17f (check='$ck17' out='$S_OUT')"
# check_ac17h <script> — `build/` ignored, a tracked src/main.c (so git names src/build/ itself,
# not a collapsed src/), untracked work in src/build/notes.md: a nested dir NAMED like build
# output, with no manifest beside it, is not regenerable ⇒ named, never ok.
check_ac17h() {
  fresh_wt ac17h; ac17_pkg; ign_extra build/; mkdir -p "$FX_WT/src/build"; printf 'int main;\n' > "$FX_WT/src/main.c"
  ( cd "$FX_WT" && git add src/main.c && git commit -qm src ) >/dev/null 2>&1
  printf 'hand-written\n' > "$FX_WT/src/build/notes.md"
  run_salvage "$1" "$FX_WT" --check-ignored
  [ "$S_RC" -eq 0 ] && [ "$S_OUT" = "ignored-check: unsalvaged src/build/" ]
}
if check_ac17h "$SALVAGE"; then ok "AC-17h: src/build/notes.md (no manifest beside src/build/) ⇒ 'ignored-check: unsalvaged src/build/' (a name match at depth is not regenerable)"
else no "AC-17h (out='$S_OUT' err='$S_ERR')"; fi
run_salvage "$SALVAGE" "$FX_WT" --dest "$FX_D/d17h" --ignored
[ "$S_OUT" = "ignored: failed src/build/ — unsalvaged ignored content" ] && [ "$(cat "$FX_WT/src/build/notes.md")" = "hand-written" ] \
  && ok "AC-17h: --ignored on the same tree ⇒ 'ignored: failed src/build/ — unsalvaged ignored content', notes.md intact" || no "AC-17h --ignored (out='$S_OUT')"
fresh_wt ac17h2; ign_extra node_modules/; mkdir -p "$FX_WT/node_modules/pkg"; printf 'x\n' > "$FX_WT/node_modules/pkg/i.js"
run_salvage "$SALVAGE" "$FX_WT" --check-ignored
[ "$S_OUT" = "ignored-check: unsalvaged node_modules/" ] \
  && ok "AC-17h: a top-level node_modules/ with NO package.json beside it ⇒ named (the manifest anchors the rule)" || no "AC-17h no-manifest (out='$S_OUT')"
fresh_wt ac17h3; ign_extra node_modules; printf 'not a dir\n' > "$FX_WT/node_modules"; ac17_pkg
run_salvage "$SALVAGE" "$FX_WT" --check-ignored
[ "$S_OUT" = "ignored-check: unsalvaged node_modules" ] \
  && ok "AC-17h: a FILE named node_modules (even beside package.json) ⇒ named (directories only)" || no "AC-17h file (out='$S_OUT')"
# AC-17i pin mutation: the manifest check short-circuited (the old name-at-any-depth rule) ⇒ AC-17h RED.
MUT17H="$SCRATCH/mut17h/worktree-salvage.sh"; mkdir -p "$SCRATCH/mut17h"
sed 's/for f in "\$dir"\/\$m; do \[ -f "\$f" \] \&\& return 0; done/return 0/' "$SALVAGE" > "$MUT17H"
if [ -s "$MUT17H" ] && ! cmp -s "$MUT17H" "$SALVAGE" && bash -n "$MUT17H" 2>/dev/null; then
  if check_ac17h "$MUT17H"; then no "AC-17i: AC-17h survived the manifest-check-removed mutant (vacuous)"; else ok "AC-17i: AC-17h RED against the mutant matching by name at any depth ($S_OUT)"; fi
else
  no "AC-17i gate: mutant not usable (empty, identical, or syntax error)"
fi
# AC-17j — one --check-ignored leg per remaining ign_regenerable arm (pinning the
# behaviour its comment states). ac17_track <rel> — commit a manifest at <rel> (the tree
# stays clean, and its parent is named per-entry rather than collapsed by --directory).
ac17_track() { mkdir -p "$FX_WT/$(dirname "$1")"; printf 'x\n' > "$FX_WT/$1"; ( cd "$FX_WT" && git add "$1" && git commit -qm "track $1" ) >/dev/null 2>&1; }
# ac17j <label> <expected stdout> — run --check-ignored on the current FX_WT and assert.
ac17j() {
  run_salvage "$SALVAGE" "$FX_WT" --check-ignored
  [ "$S_RC" -eq 0 ] && [ "$S_OUT" = "$2" ] && ok "AC-17j: $1 ⇒ '$2'" || no "AC-17j $1 (rc=$S_RC out='$S_OUT' err='$S_ERR')"
}
fresh_wt ac17j1; ac17_pkg; mkdir -p "$FX_D/nm-target"; ln -s "$FX_D/nm-target" "$FX_WT/node_modules"; ign_extra node_modules
ac17j "a SYMLINKED node_modules beside package.json (not a real directory)" "ignored-check: unsalvaged node_modules"
fresh_wt ac17j2; ign_extra __pycache__/; mkdir -p "$FX_WT/sub/__pycache__"; printf 'pyc\n' > "$FX_WT/sub/__pycache__/m.pyc"
ac17j "a deep sub/__pycache__/ (any depth, no manifest)" "ignored-check: ok"
fresh_wt ac17j3; ign_extra .DS_Store; printf 'ds\n' > "$FX_WT/sub/.DS_Store"
ac17j "a deep sub/.DS_Store FILE (any depth)" "ignored-check: ok"
# check_ac17j_req <script> — build/ beside a tracked requirements-dev.txt: only the UNQUOTED
# `requirements*.txt` glob expands to it.
check_ac17j_req() {
  fresh_wt ac17j4; ac17_track requirements-dev.txt; ign_extra build/; mkdir -p "$FX_WT/build"; printf 'o\n' > "$FX_WT/build/out.o"
  run_salvage "$1" "$FX_WT" --check-ignored
  [ "$S_RC" -eq 0 ] && [ "$S_OUT" = "ignored-check: ok" ]
}
if check_ac17j_req "$SALVAGE"; then ok "AC-17j: build/ beside a tracked requirements-dev.txt (the requirements*.txt glob) ⇒ 'ignored-check: ok'"
else no "AC-17j requirements-dev (rc=$S_RC out='$S_OUT' err='$S_ERR')"; fi
fresh_wt ac17j5; ac17_track Cargo.toml; ign_extra target/; mkdir -p "$FX_WT/target/debug"; printf 'bin\n' > "$FX_WT/target/debug/app"
ac17j "target/ beside Cargo.toml" "ignored-check: ok"
fresh_wt ac17j6; ac17_track pyproject.toml; ign_extra .venv/; mkdir -p "$FX_WT/.venv/bin"; printf 'py\n' > "$FX_WT/.venv/bin/python"
ac17j ".venv/ beside pyproject.toml" "ignored-check: ok"
fresh_wt ac17j7; ac17_track pkg/package.json; ign_extra node_modules/; mkdir -p "$FX_WT/pkg/node_modules/dep"; printf 'x\n' > "$FX_WT/pkg/node_modules/dep/i.js"
ac17j "a nested pkg/node_modules/ beside pkg/package.json (manifest in the SAME parent)" "ignored-check: ok"
# AC-17k pin mutation: the manifest glob QUOTED ("$m") so requirements*.txt no longer expands ⇒ the requirements-dev leg RED.
MUT17K="$SCRATCH/mut17k/worktree-salvage.sh"; mkdir -p "$SCRATCH/mut17k"
sed 's/for f in "\$dir"\/\$m; do/for f in "$dir"\/"$m"; do/' "$SALVAGE" > "$MUT17K"
if [ -s "$MUT17K" ] && ! cmp -s "$MUT17K" "$SALVAGE" && bash -n "$MUT17K" 2>/dev/null; then
  if check_ac17j_req "$MUT17K"; then no "AC-17k: the requirements-dev leg survived the quoted-glob mutant (vacuous)"; else ok "AC-17k: the requirements-dev leg RED against the quoted-glob mutant ($S_OUT)"; fi
else
  no "AC-17k gate: mutant not usable (empty, identical, or syntax error)"
fi
# AC-17g pin mutation: the coverage verdict deleted ⇒ AC-17a RED.
MUT17="$SCRATCH/mut17/worktree-salvage.sh"; mkdir -p "$SCRATCH/mut17"
sed 's/IGN_VERDICT="ignored: failed \$IGN_UNSALV — unsalvaged ignored content"/:/' "$SALVAGE" > "$MUT17"
if [ -s "$MUT17" ] && ! cmp -s "$MUT17" "$SALVAGE" && bash -n "$MUT17" 2>/dev/null; then
  if check_ac17a "$MUT17"; then no "AC-17g: AC-17a survived the coverage-verdict-deleted mutant (vacuous)"; else ok "AC-17g: AC-17a RED against the mutant without the coverage verdict ($(printf '%s\n' "$S_OUT" | tail -n1))"; fi
else
  no "AC-17g gate: mutant not usable (empty, identical, or syntax error)"
fi


echo "== AC-18. (af/39a review) the coverage check cannot list the entries ⇒ fail CLOSED ('ignored-check: failed — …') =="
# ac18_gitstub — a git on PATH that fails ONLY `ls-files … --ignored` (everything else is
# the real git), so the coverage listing — and nothing before it — fails.
AC18_REAL_GIT="$(command -v git)"; export AC18_REAL_GIT
AC18_BIN="$SCRATCH/ac18-bin"; mkdir -p "$AC18_BIN"
cat > "$AC18_BIN/git" <<'STUB'
#!/usr/bin/env bash
case " $* " in *" ls-files "*" --ignored "*) echo "stub: ls-files refused" >&2; exit 128 ;; esac
exec "$AC18_REAL_GIT" "$@"
STUB
chmod +x "$AC18_BIN/git"
# check_ac18 <script> — both forced failures (git ls-files refused; mktemp under a TMPDIR that
# does not exist) end --check-ignored with the failed line, and --ignored with the failed
# verdict naming `-`, no salvage directory; exit 0 throughout.
check_ac18() {
  ign_wt ac18; ign_extra .env; printf 'SECRET=1\n' > "$FX_WT/.env"
  local want="ignored-check: failed — cannot list the gitignored entries of $FX_WT"
  PATH="$AC18_BIN:$PATH" run_salvage "$1" "$FX_WT" --check-ignored
  [ "$S_RC" -eq 0 ] && [ "$S_OUT" = "$want" ] || return 1
  TMPDIR="$SCRATCH/no-such-tmpdir" run_salvage "$1" "$FX_WT" --check-ignored
  [ "$S_RC" -eq 0 ] && [ "$S_OUT" = "$want" ] || return 1
  PATH="$AC18_BIN:$PATH" run_salvage "$1" "$FX_WT" --dest "$FX_D/d18" --ignored
  [ "$S_RC" -eq 0 ] && [ "$S_OUT" = "ignored: failed - — cannot list the gitignored entries of $FX_WT" ] && [ ! -e "$FX_D/d18" ]
}
if check_ac18 "$SALVAGE"; then ok "AC-18a: git ls-files refused / mktemp failing ⇒ exactly 'ignored-check: failed — cannot list the gitignored entries of <wt>'; --ignored ⇒ 'ignored: failed - — …', no directory, exit 0"
else no "AC-18a (rc=$S_RC out='$S_OUT' err='$S_ERR')"; fi
# AC-18b pin mutations: each failure arm neutralized ⇒ AC-18a RED.
#   sink    — the caller's `|| fail` dropped (a listing failure reads as all-covered)
#   lsfiles — ign_unsalvaged's ls-files failure no longer returns 1
for m18 in 'sink:s/IGN_UNSALV="\$(ign_unsalvaged)" || fail "cannot list the gitignored entries of \$WT_TOP"/IGN_UNSALV="$(ign_unsalvaged)" || :/' \
           'lsfiles:/--directory > "\$q" 2>\/dev\/null; then$/{n;s/rm -f "\$q" "\$nq"; return 1/: > "$q"/;}'; do
  MUT18="$SCRATCH/mut18-${m18%%:*}/worktree-salvage.sh"; mkdir -p "${MUT18%/*}"
  sed "${m18#*:}" "$SALVAGE" > "$MUT18"
  if [ -s "$MUT18" ] && ! cmp -s "$MUT18" "$SALVAGE" && bash -n "$MUT18" 2>/dev/null; then
    if check_ac18 "$MUT18"; then no "AC-18b: AC-18a survived the ${m18%%:*} mutant (vacuous)"; else ok "AC-18b: AC-18a RED against the ${m18%%:*} mutant ($S_OUT)"; fi
  else
    no "AC-18b gate: ${m18%%:*} mutant not usable (empty, identical, or syntax error)"
  fi
done

echo "== AC-19. a drained PR worktree: drain records salvaged, an empty dir never fails, every unsalvaged entry named =="
# drained_wt <tag> — the layout two drained PR worktrees held on 2026-10-21, under this repo's
# own ignore shape (`.supervisor/*`, so --directory names each child, not a collapsed
# `.supervisor/`): one drain-rounds ledger, two session logs, two review-heal sidecars and an
# EMPTY check-wait/ (wait-for-checks.sh's deadline dir once its file is gone). Expected copies
# kept in FX_D/exp-drain.
DRAIN_FILES=".supervisor/drain-rounds/h1.json .supervisor/logs/.notify-debounce .supervisor/logs/notifications.log .supervisor/review-heal/h1.next-step.json .supervisor/review-heal/h1.review-heal-result.md"
drained_wt() {
  local f
  fresh_wt "$1"
  printf '.supervisor/*\n!.supervisor/memory/\n' > "$FX_WT/.gitignore"
  ( cd "$FX_WT" && git commit -qam "ignore shape" ) >/dev/null 2>&1
  mkdir -p "$FX_WT/.supervisor/check-wait"
  for f in $DRAIN_FILES; do mkdir -p "$FX_WT/${f%/*}"; printf '%s\n' "record $f" > "$FX_WT/$f"; done
  mkdir -p "$FX_D/exp-drain"; cp -pR "$FX_WT/.supervisor" "$FX_D/exp-drain/"
}
# check_ac19a <script> [extra flag] — `--ignored` on that tree ⇒ the salvage dir first,
# `ignored: ok 3` last, every record cmp-identical under ignored/, the worktree untouched.
check_ac19a() {
  local dir f
  drained_wt ac19a
  run_salvage "$1" "$FX_WT" --dest "$FX_D/d19a" --ignored ${2:+"$2"}
  dir="$(printf '%s\n' "$S_OUT" | head -n1)"
  [ "$S_RC" -eq 0 ] && [ -d "$dir" ] && [ "$(printf '%s\n' "$S_OUT" | tail -n1)" = "ignored: ok 3" ] || return 1
  for f in $DRAIN_FILES; do cmp -s "$FX_D/exp-drain/$f" "$dir/ignored/$f" || return 1; done
  return 0
}
if check_ac19a "$SALVAGE"; then ok "AC-19a: drained PR worktree ⇒ 'ignored: ok 3', drain-rounds/, logs/ and review-heal/ each byte-identical under ignored/"
else no "AC-19a (rc=$S_RC out='$S_OUT')"; fi
run_salvage "$SALVAGE" "$FX_WT" --check-ignored
[ "$S_RC" -eq 0 ] && [ "$S_OUT" = "ignored-check: ok" ] \
  && ok "AC-19a: --check-ignored on the same tree ⇒ 'ignored-check: ok' (the empty check-wait/ is not content)" || no "AC-19a check (out='$S_OUT')"
if check_ac19a "$SALVAGE" --allow-unsalvaged; then ok "AC-19b: --allow-unsalvaged (closeout step 3a) ⇒ the drain records are still copied — 'ignored: ok 3', not 'ok 1' with them deleted"
else no "AC-19b (out='$S_OUT')"; fi
# check_ac19c <script> — a clean tree whose only gitignored content is empty directories
# (one nested) ⇒ exactly `ignored: ok 0`, no directory; --check-ignored ⇒ ok.
check_ac19c() {
  fresh_wt ac19c; mkdir -p "$FX_WT/.supervisor/check-wait" "$FX_WT/.supervisor/scratch/a/b"
  run_salvage "$1" "$FX_WT" --check-ignored
  [ "$S_RC" -eq 0 ] && [ "$S_OUT" = "ignored-check: ok" ] || return 1
  run_salvage "$1" "$FX_WT" --dest "$FX_D/d19c" --ignored
  [ "$S_RC" -eq 0 ] && [ "$S_OUT" = "ignored: ok 0" ] && [ ! -e "$FX_D/d19c" ]
}
if check_ac19c "$SALVAGE"; then ok "AC-19c: only empty directories (check-wait/, scratch/a/b/) ⇒ 'ignored-check: ok' and exactly 'ignored: ok 0', no directory"
else no "AC-19c (out='$S_OUT')"; fi
# check_ac19d <script> — three unsalvaged entries beside an empty dir: the verdict names ALL
# three, never only the first (and never the empty dir).
AC19D_ALL=".env, .supervisor/jobs/, .supervisor/state.md"
check_ac19d() {
  ign_wt ac19d; ign_extra .env; printf 'SECRET=1\n' > "$FX_WT/.env"
  printf 'state\n' > "$FX_WT/.supervisor/state.md"; mkdir -p "$FX_WT/.supervisor/jobs/pending" "$FX_WT/.supervisor/check-wait"
  printf 'brief\n' > "$FX_WT/.supervisor/jobs/pending/b.md"
  run_salvage "$1" "$FX_WT" --check-ignored
  [ "$S_RC" -eq 0 ] && [ "$S_OUT" = "ignored-check: unsalvaged $AC19D_ALL" ] || return 1
  run_salvage "$1" "$FX_WT" --dest "$FX_D/d19d" --ignored
  [ "$S_RC" -eq 0 ] && [ "$(printf '%s\n' "$S_OUT" | tail -n1)" = "ignored: failed $AC19D_ALL — unsalvaged ignored content" ]
}
if check_ac19d "$SALVAGE"; then ok "AC-19d: .env + .supervisor/jobs/ + .supervisor/state.md + an empty check-wait/ ⇒ all three named, the empty dir not"
else no "AC-19d (out='$S_OUT')"; fi
# check_ac19e <script> — an UNREADABLE directory is not empty: find cannot prove it holds
# nothing, so it is named (fail closed).
check_ac19e() {
  local out
  fresh_wt ac19e; mkdir -p "$FX_WT/.supervisor/locked/in"; printf 'x\n' > "$FX_WT/.supervisor/locked/in/f"; chmod 000 "$FX_WT/.supervisor/locked"
  run_salvage "$1" "$FX_WT" --check-ignored; out="$S_OUT"
  chmod 755 "$FX_WT/.supervisor/locked"
  [ "$S_RC" -eq 0 ] && [ "$out" = "ignored-check: unsalvaged .supervisor/locked/" ]
}
if [ "$(id -u)" -ne 0 ]; then
  if check_ac19e "$SALVAGE"; then ok "AC-19e: an unreadable .supervisor/locked/ ⇒ named, never read as empty"
  else no "AC-19e (out='$S_OUT')"; fi
else
  echo "  note: running as root — AC-19e (unreadable dir) skipped"
fi
# AC-19f pin mutations, each ⇒ its leg RED:
#   emptyskip — the empty-directory skip deleted ⇒ AC-19c RED
#   findfail  — ign_empty_dir's `|| return 1` on a failing find dropped ⇒ AC-19e RED
#   firstonly — the coverage list stops at the first entry ⇒ AC-19d RED
#   droplist  — the drain records taken off the salvage list ⇒ AC-19a RED
for m19 in 'emptyskip:check_ac19c:s/^      ign_empty_dir "\$e" \&\& continue$/      :/' \
           'findfail:check_ac19e:s/hit="\$(find "\$WT_TOP\/\$p" ! -type d -print -quit 2>\/dev\/null)" || return 1/hit="$(find "$WT_TOP\/$p" ! -type d -print -quit 2>\/dev\/null)"/' \
           'firstonly:check_ac19d:s/^      out="\${out:+\$out, }\$e"$/      out="${out:-$e}"/' \
           'droplist:check_ac19a:s/ \.supervisor\/drain-rounds \.supervisor\/review-heal / /'; do
  n19="${m19%%:*}"; r19="${m19#*:}"; c19="${r19%%:*}"
  MUT19="$SCRATCH/mut19-$n19/worktree-salvage.sh"; mkdir -p "${MUT19%/*}"
  sed "${r19#*:}" "$SALVAGE" > "$MUT19"
  if [ -s "$MUT19" ] && ! cmp -s "$MUT19" "$SALVAGE" && bash -n "$MUT19" 2>/dev/null; then
    if [ "$n19" = findfail ] && [ "$(id -u)" -eq 0 ]; then echo "  note: running as root — AC-19f findfail skipped"
    elif "$c19" "$MUT19"; then no "AC-19f: $c19 survived the $n19 mutant (vacuous)"
    else ok "AC-19f: $c19 RED against the $n19 mutant ($(printf '%s\n' "$S_OUT" | tail -n1))"; fi
  else
    no "AC-19f gate: $n19 mutant not usable (empty, identical, or syntax error)"
  fi
done

echo "== AC-20. --ignored: a symlinked salvage-list entry fails the verdict naming it (never a copied link that dangles) =="
# check_ac20 <script> — ign_wt with `.supervisor/postmortem` replaced by an ABSOLUTE link to the
# tracked sub/ dir of the same worktree: `cp -pR` would copy the link and `diff -r` follow both, so
# the copy "verifies" and then dangles once the worktree is removed. Want: the verdict names the link.
check_ac20() {
  local dir last
  ign_wt ac20
  rm -rf "$FX_WT/.supervisor/postmortem"; ln -s "$FX_WT/sub" "$FX_WT/.supervisor/postmortem"
  run_salvage "$1" "$FX_WT" --dest "$FX_D/d20" --ignored --reason "AC-20"
  dir="$(printf '%s\n' "$S_OUT" | head -n1)"; last="$(printf '%s\n' "$S_OUT" | tail -n1)"
  [ "$S_RC" -eq 0 ] || return 1
  case "$last" in "ignored: failed .supervisor/postmortem — symlinked entry"*) ;; *) return 1 ;; esac
  [ ! -L "$dir/ignored/.supervisor/postmortem" ]
}
if check_ac20 "$SALVAGE"; then ok "AC-20: a symlinked entry ⇒ '$(printf '%s\n' "$S_OUT" | tail -n1)', exit 0, no link copied"
else no "AC-20 (rc=$S_RC out='$S_OUT' err='$S_ERR')"; fi
MUT20="$SCRATCH/mut20/worktree-salvage.sh"; mkdir -p "$SCRATCH/mut20"
grep -v '# IGNLINK$' "$SALVAGE" > "$MUT20"
if [ -s "$MUT20" ] && ! cmp -s "$MUT20" "$SALVAGE" && bash -n "$MUT20" 2>/dev/null; then
  if check_ac20 "$MUT20"; then no "AC-20b: AC-20 survived the symlink-refusal-deleted mutant (vacuous)"
  else ok "AC-20b: AC-20 RED against the mutant without the symlink refusal ($(printf '%s\n' "$S_OUT" | tail -n1))"; fi
else
  no "AC-20b gate: mutant not usable (empty, identical, or syntax error)"
fi

echo
echo "RESULT: $pass passed, $fail failed"
[ "$fail" -eq 0 ]
