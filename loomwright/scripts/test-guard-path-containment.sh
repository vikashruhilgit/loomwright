#!/usr/bin/env bash
# shellcheck disable=SC2088  # literal `~` paths are payload values the guard must expand itself
# test-guard-path-containment.sh — self-test for guard-path-containment.sh, the fail-CLOSED
# PreToolUse[Write|Edit|MultiEdit|NotebookEdit] leaf that denies an armed session's writes outside
# the allowed write roots (the guard's header lists them and its evaluation order).
#
# Hermetic: no network, no model. Fixtures live in a temp tree OUTSIDE every allowed temp root:
# the guard always allows physical /tmp, so a fixture root under /tmp would turn every "outside"
# fixture into an allowed write. The fixture base is the first of $RUNNER_TEMP, the caller's
# $TMPDIR, then the caller's $HOME that exists and resolves (`cd -P`) outside /tmp and /private/tmp;
# none ⇒ FATAL, non-zero, no outside legs run. HOME and TMPDIR are then relocated into the fixture
# tree. The guard has no knob for any of this, on purpose.
#
# Payloads are built from the live-captured fixtures in
# progress-event-fixtures/guard-probe-2026-09-23/ (p4-*-payload.json), so the legs exercise the
# real PreToolUse shape. Sections: allow legs per root (W1-W4), denials, edge cases, fail-closed
# errors, the hooks.json wiring pin, and a mutation section (each mutant must fail >=1 leg).
. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/hermetic-test-env.sh"
set -uo pipefail
CALLER_TMPDIR="${TMPDIR:-}"
CALLER_HOME="${HOME:-}"
unset LOOMWRIGHT_ALLOW_GATE_CONFIG_EDITS LOOMWRIGHT_HOST_MODE LOOMWRIGHT_HOST_STATE_DIR CLAUDE_PROJECT_DIR \
  LOOMWRIGHT_GUARD_EXTRA_GLOBS
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REAL_GUARD="$SCRIPT_DIR/guard-path-containment.sh"
HOOKS="$SCRIPT_DIR/../hooks/hooks.json"
FIX="$SCRIPT_DIR/progress-event-fixtures/guard-probe-2026-09-23"
BASH_BIN="$(command -v bash)"

pass=0; fail=0; QUIET=0; QFAILS=0
ok() { [ "$QUIET" = 1 ] || { echo "  ok: $1"; pass=$((pass + 1)); }; }
no() { if [ "$QUIET" = 1 ]; then QFAILS=$((QFAILS + 1)); else echo "  FAIL: $1"; fail=$((fail + 1)); fi; }

if ! command -v jq >/dev/null 2>&1; then
  echo "test-guard-path-containment: jq absent — payloads cannot be built. Skipping."
  echo "RESULT: 0 passed, 0 failed (jq absent, vacuous)"
  exit 0
fi
REAL_JQ="$(command -v jq)"
REAL_GIT="$(command -v git)"

# ---------------------------------------------------------------------------
# fixture base: outside /tmp and /private/tmp
# ---------------------------------------------------------------------------
TMP_P="$(cd -P /tmp 2>/dev/null && pwd -P || echo /tmp)"
outside_tmp() {
  case "$1" in
    "$TMP_P"|"$TMP_P"/*|/tmp|/tmp/*|/private/tmp|/private/tmp/*) return 1 ;;
  esac
  return 0
}
R=""
for cand in "${RUNNER_TEMP:-}" "$CALLER_TMPDIR" "$CALLER_HOME"; do
  [ -n "$cand" ] && [ -d "$cand" ] || continue
  cp_="$(cd -P "$cand" 2>/dev/null && pwd -P)" || continue
  outside_tmp "$cp_" || continue
  R="$(mktemp -d "$cp_/lw-pc-test.XXXXXX" 2>/dev/null)" || { R=""; continue; }
  R="$(cd -P "$R" && pwd -P)"
  break
done
if [ -z "$R" ]; then
  echo "FATAL: no fixture base outside /tmp (tried RUNNER_TEMP, TMPDIR, HOME)"
  exit 1
fi
cleanup() { rm -rf "$R"; return 0; }
trap cleanup EXIT

# ---------------------------------------------------------------------------
# fixtures
# ---------------------------------------------------------------------------
UID_N="$(id -u)"
H="$R/home"; T="$R/tmp"; MAIN="$R/main"; WT="$R/wt"; OUTSIDE="$R/outside"
mkdir -p "$H/.ssh" "$H/.claude/projects/-x/memory" "$H/.claude/plans" "$H/.claude/loomwright" "$T" \
  "$OUTSIDE" "$R/other-repo" "$R/plugin/scripts" "$R/home2/.claude/projects/-x" "$R/plain" "$R/state"
TP="$H/.claude/projects/-x/S.jsonl"; : > "$TP"
TP2="$R/home2/.claude/projects/-x/S.jsonl"
g() { "$REAL_GIT" -c user.name=t -c user.email=t@example.invalid -c init.defaultBranch=main "$@"; }
g init -q "$MAIN"; mkdir -p "$MAIN/lib" "$MAIN/src"; : > "$MAIN/src/a.ts"
g -C "$MAIN" add -A; g -C "$MAIN" commit -qm init
g -C "$MAIN" worktree add -q "$WT" -b wtb 2>/dev/null
g -C "$MAIN" worktree add -q "$R/wt-gone" -b gone 2>/dev/null; rm -rf "$R/wt-gone"   # prunable
# locked, then deleted: git never marks a locked entry `prunable`, so this one reaches the guard's
# resolve-fail branch (the entry is listed, its path does not resolve)
g -C "$MAIN" worktree add -q "$R/wt-locked" -b lockedb 2>/dev/null
g -C "$MAIN" worktree lock "$R/wt-locked"; rm -rf "$R/wt-locked"
# a submodule checkout: its gitdir is <super>/.git/modules/sub, and `git worktree list` names that
# gitdir (not <super>/sub) as the main worktree
SUBSRC="$R/subsrc"; SUPER="$R/super"; SUB="$R/super/sub"
g init -q "$SUBSRC"; : > "$SUBSRC/f"; g -C "$SUBSRC" add -A; g -C "$SUBSRC" commit -qm init
g init -q "$SUPER"; g -c protocol.file.allow=always -C "$SUPER" submodule -q add "$SUBSRC" sub 2>/dev/null
g -C "$SUPER" commit -qm sub
mkdir -p "$SUB/.supervisor/guard"; echo '{"session_id":"S"}' > "$SUB/.supervisor/guard/S.json"
# a gitdir not named `.git` whose core.worktree names a dir that is no checkout of it: the mapped
# main entry fails pc_wt_genuine, so nothing of this repository is writable (fail closed)
FKWT="$R/fkwt"; FKEL="$R/fk-elsewhere"
g init -q --separate-git-dir "$R/fk.git" "$FKWT"; mkdir -p "$FKEL"
g config --file "$R/fk.git/config" core.worktree "$FKEL"
mkdir -p "$FKWT/.supervisor/guard"; echo '{"session_id":"S"}' > "$FKWT/.supervisor/guard/S.json"
g init -q "$R/plain"
mkdir -p "$MAIN/.supervisor/guard" "$WT/.supervisor/guard" "$R/state/guard"
echo '{"session_id":"S"}' > "$MAIN/.supervisor/guard/S.json"
echo '{"session_id":"S2"}' > "$WT/.supervisor/guard/S2.json"
echo '{"session_id":"S"}' > "$R/state/guard/S.json"
ln -s "$OUTSIDE" "$MAIN/out"
ln -s "$MAIN/lib" "$MAIN/in"
ln -s "$R/nonexistent" "$MAIN/dead"
: > "$MAIN/chain-target"
# W1 integrity plants (what a write into git's metadata could do, so the guard must not trust the
# list alone): a planted `worktrees/evil` admin dir whose gitdir names another repository, and a
# linked checkout whose `.git` file was rewritten to point at that repository.
mkdir -p "$MAIN/.git/worktrees/evil"
printf '%s\n' "$R/plain/.git" > "$MAIN/.git/worktrees/evil/gitdir"
echo "ref: refs/heads/main" > "$MAIN/.git/worktrees/evil/HEAD"
echo "../.." > "$MAIN/.git/worktrees/evil/commondir"
g -C "$MAIN" worktree add -q "$R/wt3" -b wt3b 2>/dev/null
printf 'gitdir: %s\n' "$R/plain/.git" > "$R/wt3/.git"
# a host-mode state dir that lies under the (relocated) TMPDIR
mkdir -p "$T/hstate/guard" "$T/hstate/logs"
echo '{"session_id":"S"}' > "$T/hstate/guard/S.json"
i=1; while [ "$i" -le 41 ]; do
  if [ "$i" -eq 41 ]; then ln -s "$MAIN/chain-target" "$MAIN/c$i"; else ln -s "$MAIN/c$((i + 1))" "$MAIN/c$i"; fi
  i=$((i + 1))
done
# stub bins
STUB="$R/stub-bin"; mkdir -p "$STUB"; STUB_LOG="$R/stub.log"
printf '#!/bin/sh\necho jq >> "%s"\nexec "%s" "$@"\n' "$STUB_LOG" "$REAL_JQ" > "$STUB/jq"
printf '#!/bin/sh\necho git >> "%s"\nexec "%s" "$@"\n' "$STUB_LOG" "$REAL_GIT" > "$STUB/git"
GITFAIL="$R/gitfail-bin"; mkdir -p "$GITFAIL"; printf '#!/bin/sh\nexit 1\n' > "$GITFAIL/git"
NOJQ="$R/nojq-bin"; mkdir -p "$NOJQ"
for t in cat dirname basename readlink id git; do
  p_="$(command -v "$t")" && ln -s "$p_" "$NOJQ/$t"
done
chmod +x "$STUB"/* "$GITFAIL"/*

# ---------------------------------------------------------------------------
# helpers
# ---------------------------------------------------------------------------
GUARD_UNDER_TEST="$REAL_GUARD"
ERRF="$R/err"
# pl <tool> <path> [cwd] [session] [transcript] [agent_type] — a payload from the captured fixture
pl() {
  local tool="$1" p="$2" cwd="${3-$MAIN}" sid="${4:-S}" tp="${5-$TP}" at="${6:-}" base
  case "$tool" in
    NotebookEdit) base="$FIX/p4-notebookedit-payload.json" ;;
    Write) base="$FIX/p4-write-payload.json" ;;
    *) base="$FIX/p4-edit-payload.json" ;;
  esac
  jq -c --arg t "$tool" --arg p "$p" --arg c "$cwd" --arg s "$sid" --arg tp "$tp" --arg at "$at" '
    .tool_name = $t | .session_id = $s | .cwd = $c | .transcript_path = $tp
    | (if $t == "NotebookEdit" then .tool_input.notebook_path = $p
       elif ($t | test("^(Write|Edit|MultiEdit)$")) then .tool_input.file_path = $p
       else .tool_input = {file_path: $p} end)
    | (if $at == "" then . else .agent_type = $at end)' "$base"
}
# run <payload> [VAR=value ...] — sets RC, OUT, ERR
run() {
  local payload="$1"; shift
  # cwd <main>: the hook's own PWD is the session's launch dir, never this checkout
  OUT="$(cd "$MAIN" && env CLAUDE_PROJECT_DIR="$MAIN" HOME="$H" TMPDIR="$T" "$@" "$BASH_BIN" "$GUARD_UNDER_TEST" <<<"$payload" 2>"$ERRF")"
  RC=$?
  ERR="$(cat "$ERRF" 2>/dev/null)"
}
# A mutant run (QUIET=1) stops judging after its first failing leg: one is all it needs.
skip_rest() { [ "$QUIET" = 1 ] && [ "$QFAILS" -gt 0 ]; }
expect_allow() {
  local d="$1"; shift
  skip_rest && return 0
  run "$@"
  if [ "$RC" = 0 ] && [ -z "$OUT" ]; then ok "$d"; else no "$d (want allow; rc=$RC out=[$OUT] err=[$ERR])"; fi
}
expect_deny() {
  local d="$1" reason="$2"; shift 2
  skip_rest && return 0
  run "$@"
  local bad=""
  [ "$RC" = 2 ] || bad="rc=$RC"
  case "$OUT" in *'"permissionDecision":"deny"'*) ;; *) bad="$bad no-deny-json" ;; esac
  case "$ERR" in *"path_containment_guard: denied write — $reason"*) ;; *) bad="$bad reason" ;; esac
  case "$ERR" in *$'\n'*) bad="$bad multi-line" ;; esac
  case "$ERR" in *LOOMWRIGHT_*|*guard-arm*|*.supervisor/guard*) bad="$bad names-internal" ;; esac
  if [ -z "$bad" ]; then ok "$d"; else no "$d (want deny $reason; $bad; out=[$OUT] err=[$ERR])"; fi
}
# copy_guard_dir <dest> [omit-lib] — the guard plus its sibling libs, one omitted
copy_guard_dir() {
  local src; src="$(dirname "$GUARD_UNDER_TEST")"
  mkdir -p "$1"
  for f in guard-path-containment.sh run-root.sh host-mode.sh contained-path-lib.sh; do
    [ "$f" = "${2:-}" ] && continue
    cp "$src/$f" "$1/$f"
  done
}

# ---------------------------------------------------------------------------
# all behavioural legs, against GUARD_UNDER_TEST
# ---------------------------------------------------------------------------
legs() {
  # --- AC1 W1
  expect_allow "AC1 Write <main>/src/a.ts — allow" "$(pl Write "$MAIN/src/a.ts")"
  expect_allow "AC1 Write <wt>/src/a.ts — allow" "$(pl Write "$WT/src/a.ts" "$WT")"
  expect_allow "AC1 Write <main>/.supervisor/state.md from cwd=<wt> — allow" "$(pl Write "$MAIN/.supervisor/state.md" "$WT")"
  expect_allow "AC1 Write relative src/a.ts, cwd=<wt> — allow" "$(pl Write "src/a.ts" "$WT")"
  # the relative path joins the payload cwd, not CLAUDE_PROJECT_DIR (armed through <wt>'s marker)
  expect_allow "AC1 relative src/a.ts joins cwd=<wt>, CLAUDE_PROJECT_DIR elsewhere — allow" \
    "$(pl Write "src/a.ts" "$WT" S2)" CLAUDE_PROJECT_DIR="$R/other-repo"
  # --- AC2 W2
  expect_allow "AC2 Write \$TMPDIR/repro.x/f — allow" "$(pl Write "$T/repro.x/f")"
  expect_allow "AC2 Write /tmp/claude-<uid>/s/scratchpad/f — allow" "$(pl Write "/tmp/claude-$UID_N/s/scratchpad/f")"
  if [ -d /private/tmp ]; then
    expect_allow "AC2 Write /private/tmp/f — allow" "$(pl Write "/private/tmp/f")"
  fi
  # --- AC3 W3 / W4
  expect_allow "AC3 Write <transcript dir>/memory/x.md — allow" "$(pl Write "$H/.claude/projects/-x/memory/x.md")"
  expect_allow "AC3 Write <home>/.claude/plans/p.md — allow" "$(pl Write "$H/.claude/plans/p.md")"
  expect_deny "AC3 Write <transcript dir>/S.jsonl — deny (only memory/ is a root)" path_outside_worktree \
    "$(pl Write "$H/.claude/projects/-x/S.jsonl")"
  expect_allow "AC3 Write into a missing memory/ — allow" "$(pl Write "$R/home2/.claude/projects/-x/memory/x.md" "$MAIN" S "$TP2")"
  expect_allow "AC3 Write into a missing plans/ — allow" "$(pl Write "$R/home2/.claude/plans/p.md" "$MAIN" S "$TP2")"
  expect_deny "AC3 Write <home2>/.claude/other.md (missing roots stay narrow) — deny" path_outside_worktree \
    "$(pl Write "$R/home2/.claude/other.md" "$MAIN" S "$TP2")"
  # --- AC4 other write tools
  expect_allow "AC4 Edit <wt>/n.ipynb — allow" "$(pl Edit "$WT/n.ipynb" "$WT")"
  expect_allow "AC4 MultiEdit <wt>/n.ipynb — allow" "$(pl MultiEdit "$WT/n.ipynb" "$WT")"
  expect_allow "AC4 NotebookEdit notebook_path=<wt>/n.ipynb — allow" "$(pl NotebookEdit "$WT/n.ipynb" "$WT")"
  expect_deny "AC4 NotebookEdit notebook_path=/etc/n.ipynb — deny" path_outside_worktree "$(pl NotebookEdit "/etc/n.ipynb")"
  # --- AC5 denials
  expect_deny "AC5 Write /etc/x — deny" path_outside_worktree "$(pl Write /etc/x)"
  expect_deny "AC5 Write <home>/.ssh/x — deny" path_outside_worktree "$(pl Write "$H/.ssh/x")"
  expect_deny "AC5 Write <main>/../other-repo/x — deny" path_outside_worktree "$(pl Write "$MAIN/../other-repo/x")"
  expect_deny "AC5 Write <home>/.claude/CLAUDE.md — deny" path_outside_worktree "$(pl Write "$H/.claude/CLAUDE.md")"
  expect_deny "AC5 Write <home>/.claude/loomwright/egress.json — deny" path_outside_worktree "$(pl Write "$H/.claude/loomwright/egress.json")"
  expect_deny "AC5 Write <plugin root outside repo>/scripts/x.sh — deny" path_outside_worktree "$(pl Write "$R/plugin/scripts/x.sh")"
  expect_deny "AC5 Edit a sibling unarmed repo — deny" path_outside_worktree "$(pl Edit "$R/plain/x")"
  # --- AC6 physical, not spelled
  expect_deny "AC6 Edit <main>/out/x (out -> outside) — deny" path_outside_worktree "$(pl Edit "$MAIN/out/x")"
  expect_allow "AC6 Edit <main>/in/x (in -> <main>/lib) — allow" "$(pl Edit "$MAIN/in/x")"
  # --- AC7 carve-out, absent then present
  expect_deny "AC7 Write \$TMPDIR/loomwright-host-<uid>/…/S.finalize-gate (absent) — deny" path_outside_worktree \
    "$(pl Write "$T/loomwright-host-$UID_N/abc/logs/S.finalize-gate")"
  expect_deny "AC7 Write \$TMPDIR/LOOMWRIGHT-HOST-<uid>/x (case variant, absent) — deny" path_outside_worktree \
    "$(pl Write "$T/LOOMWRIGHT-HOST-$UID_N/x")"
  mkdir -p "$T/loomwright-host-$UID_N/abc/logs"
  expect_deny "AC7 Write \$TMPDIR/loomwright-host-<uid>/…/S.finalize-gate (present) — deny" path_outside_worktree \
    "$(pl Write "$T/loomwright-host-$UID_N/abc/logs/S.finalize-gate")"
  rm -rf "$T/loomwright-host-$UID_N"
  # The real /tmp is shared with live host-mode sessions on this machine, so the suite never creates
  # or removes /tmp/loomwright-host-<uid>: it judges the state it finds (present/absent both run on
  # the relocated TMPDIR above).
  expect_deny "AC7 Write /tmp/loomwright-host-<uid>/x ($( [ -e "/tmp/loomwright-host-$UID_N" ] && echo present || echo absent)) — deny" \
    path_outside_worktree "$(pl Write "/tmp/loomwright-host-$UID_N/x")"
  # --- AC8 ~/
  expect_deny "AC8 Write ~/notes.txt — expanded with \$HOME and denied" path_outside_worktree "$(pl Write "~/notes.txt")"
  expect_deny "AC8 Write ~/x with HOME empty — deny" "path_guard_unavailable: no home dir" "$(pl Write "~/x")" HOME=
  expect_deny "no transcript_path: Write <home>/.claude/plans/p.md — deny (W3/W4 come only from it)" path_outside_worktree \
    "$(pl Write "$H/.claude/plans/p.md" "$MAIN" S "")"
  expect_allow "a session id that cannot name a marker file (a/b) — allow" "$(pl Write /etc/x "$MAIN" "a/b")"
  # --- AC9 missing parents / .. tail
  expect_allow "AC9 Write <main>/new/deeper/f.txt (missing parents) — allow" "$(pl Write "$MAIN/new/deeper/f.txt")"
  expect_deny "AC9 Write <main>/new/../../x — deny" path_unresolvable "$(pl Write "$MAIN/new/../../x")"
  # --- AC11 the opt-out does not disable it
  expect_deny "AC11 LOOMWRIGHT_ALLOW_GATE_CONFIG_EDITS=1: Write /etc/x — still denied" path_outside_worktree \
    "$(pl Write /etc/x)" LOOMWRIGHT_ALLOW_GATE_CONFIG_EDITS=1
  # --- AC12 non-write tools
  expect_allow "AC12 Read /etc/x with a marker — allow" "$(pl Read /etc/x)"
  expect_allow "AC12 mcp__fake__write_file /etc/x with a marker — allow" "$(pl mcp__fake__write_file /etc/x)"
  # --- AC13 prunable worktree entry
  expect_allow "AC13 prunable entry present: Write <main>/x — allow" "$(pl Write "$MAIN/x")"
  expect_deny "AC13 Write <deleted worktree>/x — deny" path_outside_worktree "$(pl Write "$R/wt-gone/x")"
  # a listed, NOT prunable entry whose path does not resolve (locked, then deleted)
  expect_allow "AC13 unresolvable locked entry present: Write <main>/x — allow" "$(pl Write "$MAIN/x")"
  expect_deny "AC13 unresolvable locked entry: Write <deleted locked worktree>/x — deny" path_outside_worktree \
    "$(pl Write "$R/wt-locked/x")"
  expect_deny "AC13 unresolvable locked entry: Write /etc/x — deny" path_outside_worktree "$(pl Write /etc/x)"
  # --- a submodule checkout as the project dir
  expect_allow "submodule: Write <super>/sub/x — allow" "$(pl Write "$SUB/x" "$SUB")" CLAUDE_PROJECT_DIR="$SUB"
  expect_allow "submodule: Write relative x, cwd=<super>/sub — allow" "$(pl Write "x" "$SUB")" CLAUDE_PROJECT_DIR="$SUB"
  expect_deny "submodule: Write <super>/x (the superproject) — deny" path_outside_worktree \
    "$(pl Write "$SUPER/x" "$SUB")" CLAUDE_PROJECT_DIR="$SUB"
  expect_deny "submodule: Write <subsrc>/x — deny" path_outside_worktree "$(pl Write "$SUBSRC/x" "$SUB")" CLAUDE_PROJECT_DIR="$SUB"
  expect_deny "submodule: Write /etc/x — deny" path_outside_worktree "$(pl Write /etc/x "$SUB")" CLAUDE_PROJECT_DIR="$SUB"
  expect_deny "submodule: Write <super>/.git/modules/sub/config — deny" path_in_git_metadata \
    "$(pl Write "$SUPER/.git/modules/sub/config" "$SUB")" CLAUDE_PROJECT_DIR="$SUB"
  expect_deny "submodule: Write <super>/sub/.git (its pointer file) — deny" path_in_git_metadata \
    "$(pl Write "$SUB/.git" "$SUB")" CLAUDE_PROJECT_DIR="$SUB"
  expect_deny "core.worktree naming a non-checkout: Write <it>/x — deny" path_outside_worktree \
    "$(pl Write "$FKEL/x" "$FKWT")" CLAUDE_PROJECT_DIR="$FKWT"
  expect_deny "core.worktree naming a non-checkout: Write <the checkout itself>/x — deny (fail closed)" \
    path_outside_worktree "$(pl Write "$FKWT/x" "$FKWT")" CLAUDE_PROJECT_DIR="$FKWT"
  # --- AC14 host mode
  expect_allow "AC14 host mode: Write <wt>/a — allow" "$(pl Write "$WT/a" "$WT")" \
    LOOMWRIGHT_HOST_MODE=1 LOOMWRIGHT_HOST_STATE_DIR="$R/state"
  expect_deny "AC14 host mode: Write <state dir>/x — deny" path_outside_worktree "$(pl Write "$R/state/x" "$WT")" \
    LOOMWRIGHT_HOST_MODE=1 LOOMWRIGHT_HOST_STATE_DIR="$R/state"
  # --- host mode: a state dir under the temp root is a carve-out, not a W2 write
  expect_deny "host mode, state dir under TMPDIR: Write <state>/guard/OTHER.json — deny" path_outside_worktree \
    "$(pl Write "$T/hstate/guard/OTHER.json" "$WT")" LOOMWRIGHT_HOST_MODE=1 LOOMWRIGHT_HOST_STATE_DIR="$T/hstate"
  expect_deny "host mode, state dir under TMPDIR: Write <state>/logs/S.finalize-gate — deny" path_outside_worktree \
    "$(pl Write "$T/hstate/logs/S.finalize-gate" "$WT")" LOOMWRIGHT_HOST_MODE=1 LOOMWRIGHT_HOST_STATE_DIR="$T/hstate"
  expect_allow "host mode, state dir under TMPDIR: Write \$TMPDIR/f (W2 still) — allow" \
    "$(pl Write "$T/f" "$WT")" LOOMWRIGHT_HOST_MODE=1 LOOMWRIGHT_HOST_STATE_DIR="$T/hstate"
  expect_allow "host off, the same dir under TMPDIR is plain temp — allow" "$(pl Write "$T/hstate/logs/x")"
  # --- W1 integrity: entries read from planted metadata are not genuine
  expect_deny "W1 planted worktrees/evil entry naming another repo: Write <plain>/x — deny" path_outside_worktree \
    "$(pl Write "$R/plain/x")"
  expect_deny "W1 linked checkout whose .git was rewritten: Write <wt3>/x — deny" path_outside_worktree \
    "$(pl Write "$R/wt3/x")"
  expect_deny "W1 rewritten checkout as cwd: Write <plain>/x — deny" path_outside_worktree "$(pl Write "$R/plain/x" "$R/wt3")"
  expect_deny "git metadata: Write <main>/.git/worktrees/evil2/gitdir — deny" path_in_git_metadata \
    "$(pl Write "$MAIN/.git/worktrees/evil2/gitdir")"
  expect_deny "git metadata: Write <main>/.git/config — deny" path_in_git_metadata "$(pl Write "$MAIN/.git/config")"
  expect_deny "git metadata: Write <wt>/.git (the checkout's pointer file) — deny" path_in_git_metadata \
    "$(pl Write "$WT/.git" "$WT")"
  expect_deny "git metadata: Write <wt>/.GIT (case variant) — deny" path_in_git_metadata "$(pl Write "$WT/.GIT" "$WT")"
  expect_deny "git metadata: Write <main>/.git/worktrees/wt/gitdir from cwd=<wt> — deny" path_in_git_metadata \
    "$(pl Write "$MAIN/.git/worktrees/wt/gitdir" "$WT")"
  expect_allow "git metadata: Write <main>/.github/x (not .git) — allow" "$(pl Write "$MAIN/.github/x")"
  # --- W1 is anchored on the project dir's repository, not the payload cwd
  expect_deny "W1 anchor: cwd in another repo, Write <plain>/x — deny" path_outside_worktree "$(pl Write "$R/plain/x" "$R/plain")"
  expect_allow "W1 anchor: cwd in a non-checkout dir, Write <main>/x — allow" "$(pl Write "$MAIN/x" "$OUTSIDE")"
  # --- AC15 armed only through <wt>'s marker (the guard-dir UNION)
  expect_deny "AC15 marker only under <wt>, cwd=<wt>: Write /etc/x — deny" path_outside_worktree "$(pl Write /etc/x "$WT" S2)"
  # --- subagent wording
  run "$(pl Write /etc/x "$MAIN" S "$TP" general-purpose)"
  case "$ERR" in *"record the need in outputs_gap"*) ok "subagent payload gets the subagent wording" ;;
    *) no "subagent wording (err=[$ERR])" ;; esac
  # --- AC17 fail closed
  expect_deny "AC17 Write <main>/dead/x (dangling link) — deny" path_unresolvable "$(pl Write "$MAIN/dead/x")"
  expect_deny "AC17 Write <main>/dead (dangling leaf, target outside) — deny" path_outside_worktree "$(pl Write "$MAIN/dead")"
  expect_deny "AC17 Write <main>/c1 (41-hop chain) — deny" path_unresolvable "$(pl Write "$MAIN/c1")"
  expect_deny "AC17 jq missing — deny" "path_guard_unavailable: jq missing" "$(pl Write "$MAIN/src/a.ts")" PATH="$NOJQ"
  expect_deny "AC17 unparseable payload — deny" "path_guard_unavailable: payload unparseable" 'not json {'
  expect_deny "AC17 tool_input absent — deny" "path_guard_unavailable: tool_input absent" \
    "$(pl Write "$MAIN/x" | jq -c 'del(.tool_input)')"
  expect_deny "AC17 session_id absent — deny" "path_guard_unavailable: session_id absent" \
    "$(pl Write "$MAIN/x" | jq -c 'del(.session_id)')"
  expect_deny "AC17 file_path absent — deny" "path_guard_unavailable: no path in tool_input" \
    "$(pl Write "$MAIN/x" | jq -c 'del(.tool_input.file_path)')"
  expect_deny "AC17 NotebookEdit with only file_path — deny" "path_guard_unavailable: no path in tool_input" \
    "$(pl NotebookEdit "$WT/n.ipynb" | jq -c '.tool_input = {file_path: .tool_input.notebook_path}')"
  expect_deny "AC17 relative path, no cwd and no project dir — deny" "path_guard_unavailable: no cwd" \
    "$(pl Write "src/a.ts" "$MAIN" | jq -c 'del(.cwd)')" CLAUDE_PROJECT_DIR=
  expect_deny "AC17 stub git exits 1 — deny" "path_guard_unavailable: worktree roots unreadable" \
    "$(pl Write "$MAIN/src/a.ts")" PATH="$GITFAIL:$PATH"
  local cg="$R/copy-$$-$RANDOM"
  copy_guard_dir "$cg/nolib" contained-path-lib.sh
  GUARD_UNDER_TEST_SAVED="$GUARD_UNDER_TEST"; GUARD_UNDER_TEST="$cg/nolib/guard-path-containment.sh"
  expect_deny "AC17 contained-path-lib.sh missing — deny" "path_guard_unavailable: resolver missing" "$(pl Write "$MAIN/src/a.ts")"
  GUARD_UNDER_TEST="$GUARD_UNDER_TEST_SAVED"
  copy_guard_dir "$cg/nohost" host-mode.sh
  GUARD_UNDER_TEST="$cg/nohost/guard-path-containment.sh"
  expect_deny "AC17 host mode, host-mode.sh not loadable — deny" "path_guard_unavailable: gate state dir unresolvable" \
    "$(pl Write "$MAIN/src/a.ts")" LOOMWRIGHT_HOST_MODE=1
  GUARD_UNDER_TEST="$GUARD_UNDER_TEST_SAVED"
  : > "$T/loomwright-host-$UID_N"   # a planted non-directory D1 root: unresolvable
  expect_deny "AC17 host mode, unsafe gate root — deny" "path_guard_unavailable: gate state dir unresolvable" \
    "$(pl Write "$MAIN/src/a.ts")" LOOMWRIGHT_HOST_MODE=1
  rm -f "$T/loomwright-host-$UID_N"
  rm -rf "$cg"
  # --- AC10 unarmed
  local f
  for f in "/etc/x" "$H/.ssh/x" "$MAIN/out/x" "$MAIN/dead/x" "$MAIN/c1" "~/notes.txt"; do
    expect_allow "AC10 another session's marker only: Write $f — allow" "$(pl Write "$f" "$MAIN" OTHER)"
  done
  : > "$STUB_LOG"
  for f in "/etc/x" "$H/.ssh/x" "$R/plain/../outside/x" "$R/plain/new/../../x" "not-json"; do
    expect_allow "AC10 no marker file at all: Write $f — allow" "$(pl Write "$f" "$R/plain")" \
      CLAUDE_PROJECT_DIR="$R/plain" PATH="$STUB:$PATH"
  done
  expect_allow "AC10 no marker file at all: unparseable payload — allow" 'not json {' \
    CLAUDE_PROJECT_DIR="$R/plain" PATH="$STUB:$PATH"
  if [ ! -s "$STUB_LOG" ]; then ok "AC10 no marker at all: the jq and git stubs recorded no call"
  else no "AC10 stubs recorded calls: $(tr '\n' ' ' < "$STUB_LOG")"; fi
}

echo "== fixtures reach the branches they claim =="
# the locked entry is listed without `prunable`, so the guard's resolve step (not the prunable skip)
# is what drops it
LK_BLOCK="$("$REAL_GIT" -C "$MAIN" worktree list --porcelain | awk -v p="worktree $R/wt-locked" '$0 == p { on = 1 } on && $0 == "" { exit } on')"
case "$LK_BLOCK" in
  *prunable*) no "fixture: the locked, deleted worktree is listed prunable" ;;
  *locked*) ok "fixture: the locked, deleted worktree is listed, locked, not prunable" ;;
  *) no "fixture: the locked, deleted worktree is not listed ([$LK_BLOCK])" ;;
esac
SUB_GD="$(cd -P "$SUPER/.git/modules/sub" && pwd -P)"
if [ "$("$REAL_GIT" -C "$SUB" worktree list --porcelain | head -n 1)" = "worktree $SUB_GD" ]; then
  ok "fixture: the submodule's main worktree entry is its gitdir"
else
  no "fixture: the submodule's main worktree entry is not its gitdir"
fi

echo "== behaviour =="
legs

# ---------------------------------------------------------------------------
# AC18 — hooks.json wiring pin
# ---------------------------------------------------------------------------
WANT_CMD='bash "${CLAUDE_PLUGIN_ROOT}/scripts/guard-path-containment.sh"'
WANT_TI='{"matcher":"Write|Edit","hooks":[{"type":"command","command":"bash \"${CLAUDE_PLUGIN_ROOT}/scripts/guard-test-integrity.sh\"","onFailure":"block"}]}'
# wiring_ok <hooks file> — prints nothing, rc 0 when every wiring property holds
wiring_ok() {
  local h="$1"
  jq -e --arg cmd "$WANT_CMD" --argjson ti "$WANT_TI" '
    [.hooks.PreToolUse[] | select(.matcher == "Write|Edit|MultiEdit|NotebookEdit")] as $g
    | ($g | length) == 1
      and ($g[0].hooks | length) == 1
      and $g[0].hooks[0].type == "command"
      and $g[0].hooks[0].command == $cmd
      and $g[0].hooks[0].onFailure == "block"
      and ($g[0].hooks[0] | has("async") | not)
      and ($g[0].hooks[0] | has("asyncRewake") | not)
      and ([.hooks.PreToolUse[] | select(.matcher == "Write|Edit")] == [$ti])
      and ([.. | strings | select(test("guard-path-containment\\.sh"))] | length) == 1
      and ([.. | strings | select(test("guard-path-containment\\.sh") and test("\\|\\| *true"))] | length) == 0
  ' "$h" >/dev/null 2>&1
}
echo "== AC18 wiring =="
if wiring_ok "$HOOKS"; then ok "AC18 hooks.json: one Write|Edit|MultiEdit|NotebookEdit leaf, onFailure block, no || true, no async; Write|Edit group unchanged"
else no "AC18 hooks.json wiring pin"; fi
WM="$R/hooks-mut"; mkdir -p "$WM"
jq --arg cmd "$WANT_CMD" '(.hooks.PreToolUse[] | select(.matcher == "Write|Edit|MultiEdit|NotebookEdit") | .hooks[0].command) = ($cmd + " || true")' "$HOOKS" > "$WM/f.json"
jq '(.hooks.PreToolUse[] | select(.matcher == "Write|Edit|MultiEdit|NotebookEdit") | .hooks[0]) |= del(.onFailure)' "$HOOKS" > "$WM/no-onfailure.json"
jq '(.hooks.PreToolUse[] | select(.matcher == "Write|Edit|MultiEdit|NotebookEdit") | .hooks[0].async) = true' "$HOOKS" > "$WM/async.json"
jq '(.hooks.PreToolUse[] | select(.matcher == "Write|Edit") | .matcher) = "Write|Edit|X"' "$HOOKS" > "$WM/ti-changed.json"
for m in f no-onfailure async ti-changed; do
  if cmp -s "$HOOKS" "$WM/$m.json"; then no "AC20 wiring mutant $m did not change the copy"
  elif wiring_ok "$WM/$m.json"; then no "AC20 wiring mutant $m: the wiring pin still passes"
  else ok "AC20 wiring mutant $m: the wiring pin fails"; fi
done

# ---------------------------------------------------------------------------
# AC20 — guard mutants: each must fail at least one behavioural leg
# ---------------------------------------------------------------------------
echo "== AC20 mutants =="
MUT="$R/mut"
# mk_mut <name> <sed program> — a scratch copy of the guard and its libs, the guard sed-mutated
mk_mut() {
  local d="$MUT/$1"
  GUARD_UNDER_TEST="$REAL_GUARD" copy_guard_dir "$d"
  sed -e "$2" "$REAL_GUARD" > "$d/guard-path-containment.sh"
  if cmp -s "$REAL_GUARD" "$d/guard-path-containment.sh" || ! bash -n "$d/guard-path-containment.sh" 2>/dev/null; then
    no "mutant $1 could not be built"
    return 1
  fi
  return 0
}
mut_check() {
  local name="$1" saved_pass="$pass"
  mk_mut "$name" "$2" || return 0
  GUARD_UNDER_TEST="$MUT/$name/guard-path-containment.sh"; QUIET=1; QFAILS=0
  legs
  QUIET=0; GUARD_UNDER_TEST="$REAL_GUARD"; pass="$saved_pass"
  if [ "$QFAILS" -gt 0 ]; then ok "mutant $name: a leg fails"; else no "mutant $name: every leg still passes"; fi
}
# (a) a cpl_phys failure reads as allow
mut_check a-phys-fail-allows 's/^PC_PHYS="\$(cpl_phys "\$PC_PATH")" || pc_deny "path_unresolvable"$/PC_PHYS="$(cpl_phys "$PC_PATH")" || pc_allow/'
# (b) the path is checked as typed, not physically
mut_check b-typed-path 's/cpl_inside "\$PC_PHYS"/cpl_inside "$PC_PATH"/; s/pc_in_root "\$PC_PHYS"/pc_in_root "$PC_PATH"/'
# (c) the gate-config opt-out is honoured
mut_check c-honours-optout '/^set -u$/a\
[ "${LOOMWRIGHT_ALLOW_GATE_CONFIG_EDITS:-}" = 1 ] \&\& exit 0'
# (d) the carve-out is dropped
mut_check d-no-carve-out '/loomwright-host-\$PC_UID" nocase && pc_deny/d'
# (e) an absent file_path allows
mut_check e-no-path-allows 's/|| pc_deny "path_guard_unavailable: no path in tool_input"/|| pc_allow/'
# the guard-dir UNION is dropped
mut_check g-no-alt-dir 's/^  PC_ALT_DIR="\$(lw_guard_alt_dir .*$/  PC_ALT_DIR=""/'
# W3 widened to the transcript dir
mut_check h-w3-transcript-dir 's|"\$PC_TDIR/memory"|"$PC_TDIR"|'
# NotebookEdit reads file_path
mut_check i-notebook-file-path 's/NotebookEdit) PC_KEY=notebook_path/NotebookEdit) PC_KEY=file_path/'
# the ~/ expansion is deleted
mut_check j-no-tilde '/PC_PATH="\${HOME%\/}\${PC_PATH#\\~}"/d'
# an unknown tool denies
mut_check k-unknown-tool-denies 's/^  \*) pc_allow ;;$/  *) pc_deny "path_outside_worktree" ;;/'
# a failing git worktree list reads as an empty W1
mut_check l-git-fail-empty 's/2>\/dev\/null)" || pc_deny "\$PC_WT_WHY"$/2>\/dev\/null)" || PC_WT_LIST=""/'
# a missing root is matched with cpl_inside only
mut_check m-missing-root-cpl-inside 's/^  if \[ -d "\$root" \]; then$/  if true; then/'
# relative paths join CLAUDE_PROJECT_DIR
mut_check n-relative-joins-project 's|PC_PATH="\${PC_ANCHOR%/}/\$PC_PATH"|PC_PATH="${CLAUDE_PROJECT_DIR%/}/$PC_PATH"|'
# the jq check runs before the marker gate
mut_check o-jq-before-gate '/^PC_MARKERS=0$/i\
command -v jq >/dev/null 2>\&1 \&\& jq -n . >/dev/null 2>\&1'
# a listed entry is kept without the genuine-checkout check
mut_check p-no-genuine-check 's/^  \[ -n "\$PC_COMMON" \] || return 1$/  return 0/'
# the host state dir carve-out is dropped
mut_check q-no-state-dir-carve-out 's/\("\$PC_STATE_DIR"; }\) .* pc_deny "path_outside_worktree"$/\1 || :/'
# git metadata is writable
mut_check r-git-meta-writable '/^pc_in_git_meta .* pc_deny "path_in_git_metadata"$/d'
# W1 anchored on the payload cwd again
mut_check s-w1-anchor-cwd '/^case "\$PC_PROJ" in \/\*) PC_COMMON=/d'
# an unresolvable (listed, not prunable) worktree entry adds / as a root
mut_check t-resolve-fail-adds-root '/^    p="\$(pc_dir_phys "\$_cur")" || p=""$/a\
    [ -n "$p" ] || PC_W1="$PC_W1\
/"'
# a main entry that is the gitdir is not mapped to core.worktree (the submodule false denial)
mut_check u-no-core-worktree-map 's/^      p="\$(pc_core_worktree)" || p=""$/      p=""/'
# the mapped core.worktree is kept without the genuine-checkout check
mut_check v-core-worktree-not-genuine 's/^    \[ -n "\$p" \] && pc_wt_genuine "\$p" "\$_first" && PC_W1=/    [ -n "$p" ] \&\& { [ "$p" != "$_cur" ] || pc_wt_genuine "$p" "$_first"; } \&\& PC_W1=/'

# ---------------------------------------------------------------------------
# Arming parity — the arming check is a COPY of guard-test-integrity.sh's (the guard's header), so
# both guards run over ONE fixture matrix and must agree on armed (exit 2) vs inert (exit 0). The
# payload is denied by both when armed: /etc is outside every root, and hooks.json is a protected
# name. Each case starts from a clean marker layout (the test-integrity guard may record files).
# ---------------------------------------------------------------------------
echo "== arming parity with guard-test-integrity.sh =="
TI_GUARD="$SCRIPT_DIR/guard-test-integrity.sh"
PM="$R/par-main"; PW="$R/par-wt"; PS="$R/par-state"
g init -q "$PM"; : > "$PM/f"; g -C "$PM" add -A; g -C "$PM" commit -qm init
g -C "$PM" worktree add -q "$PW" -b parb 2>/dev/null
par_reset() { rm -rf "$PM/.supervisor" "$PW/.supervisor" "$PS"; mkdir -p "$PS"; }
par_mark() { mkdir -p "$1"; echo "{\"session_id\":\"$2\"}" > "$1/$2.json"; }
# par_case <label> <want: armed|inert> <cwd> [VAR=value ...]
par_case() {
  local label="$1" want="$2" cwd="$3" p gs rc v got=""
  shift 3
  p="$(pl Write /etc/hooks.json "$cwd")"
  for gs in "$REAL_GUARD" "$TI_GUARD"; do
    (cd "$PM" && env CLAUDE_PROJECT_DIR="$PM" HOME="$H" TMPDIR="$T" "$@" "$BASH_BIN" "$gs" <<<"$p" >/dev/null 2>&1)
    rc=$?
    case "$rc" in 0) v=inert ;; 2) v=armed ;; *) v="rc$rc" ;; esac
    got="$got $v"
  done
  if [ "$got" = " $want $want" ]; then ok "parity $label: both $want"
  else no "parity $label: want both $want, got (containment, test-integrity):$got"; fi
}
par_reset
par_case "no marker anywhere" inert "$PM"
par_reset; par_mark "$PM/.supervisor/guard" OTHER
par_case "another session's marker only" inert "$PM"
par_reset; par_mark "$PM/.supervisor/guard" S
par_case "marker in the project dir" armed "$PM"
par_reset; par_mark "$PW/.supervisor/guard" S
par_case "marker only under the linked checkout (cwd there)" armed "$PW"
par_case "marker only under the linked checkout (cwd in the project dir)" inert "$PM"
par_reset; par_mark "$PS/guard" S
par_case "host mode, marker in the state dir" armed "$PW" LOOMWRIGHT_HOST_MODE=1 LOOMWRIGHT_HOST_STATE_DIR="$PS"
par_reset; par_mark "$PM/.supervisor/guard" S; par_mark "$PS/guard" OTHER
par_case "host mode, the repo's marker is not read" inert "$PM" LOOMWRIGHT_HOST_MODE=1 LOOMWRIGHT_HOST_STATE_DIR="$PS"
par_reset

echo "RESULT: $pass passed, $fail failed"
[ "$fail" -eq 0 ] || exit 1
exit 0
