#!/usr/bin/env bash
# test-guard-test-integrity.sh — self-tests for guard-test-integrity.sh +
# guard-arm.sh (the six-phase-loop-gaps/02 test-integrity guard). Covers the
# full case matrix in the source requirement's Scope item 10
# (`.supervisor/requirements/six-phase-loop-gaps/02-test-integrity-guard.md`):
# every Bash pattern + its negation twin, every Write|Edit basename + allow
# case, the 6 gate cases, the guard-arm.sh subcommand cases, the concurrency
# case, the sentinel checks, the in-place-writer cases (git apply/am, patch,
# git checkout/restore pathspecs, perl -i, dd of=, rsync, interpreter
# one-liners), and every named mutation control.
#
# Runs entirely in temp dirs (mktemp -d), never touches the real
# `.supervisor/`. Exit 0 = all pass, 1 = any failure (auto-registered by
# ci.yml's test-*.sh glob).
. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/hermetic-test-env.sh"
set -uo pipefail
# The guard's opt-out is read from its process env, which every case below
# inherits: a suite run from a session launched with it set would see every
# deny case allow. Cases that need it set it themselves.
unset LOOMWRIGHT_ALLOW_GATE_CONFIG_EDITS
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
GUARD="$SCRIPT_DIR/guard-test-integrity.sh"
ARM="$SCRIPT_DIR/guard-arm.sh"
HOOKS_JSON="$SCRIPT_DIR/../hooks/hooks.json"

pass=0; fail=0
ok() { echo "  ok: $1"; pass=$((pass + 1)); }
no() { echo "  FAIL: $1"; fail=$((fail + 1)); }

if ! command -v jq >/dev/null 2>&1; then
  echo "test-guard-test-integrity: jq absent — guard denies closed without it. Skipping full matrix."
  echo "RESULT: 0 passed, 0 failed (jq absent, vacuous)"
  exit 0
fi

# ---------------------------------------------------------------------------
# harness helpers
# ---------------------------------------------------------------------------
new_guarded_dir() {
  local d sid
  d="$(mktemp -d)"
  sid="${1:-sess-guard-test}"
  mkdir -p "$d/.supervisor/guard"
  printf '{\n  "session_id": "%s",\n  "armed_at": "%s",\n  "by": "test"\n}\n' "$sid" "$(date -u +%Y-%m-%dT%H:%M:%SZ)" > "$d/.supervisor/guard/$sid.json"
  printf '%s' "$d"
}

# bash_rc <guard_dir> <session_id> <command> [agent_type]
bash_rc() {
  local d="$1" sid="$2" cmd="$3" at="${4:-}"
  local payload
  payload="$(jq -n --arg sid "$sid" --arg cmd "$cmd" --arg at "$at" \
    'if $at == "" then {session_id:$sid, tool_name:"Bash", tool_input:{command:$cmd}}
     else {session_id:$sid, agent_type:$at, tool_name:"Bash", tool_input:{command:$cmd}} end')"
  # A here-string (bash backs it with a temp file, never a pipe) instead of
  # `printf | bash`: the guard's own fast-allow path (guard dir absent)
  # exits BEFORE ever reading stdin,
  # and a pipe writer racing a reader that never reads is a genuine SIGPIPE
  # hazard — passed reliably on macOS locally across 11 review rounds, but
  # failed non-deterministically on Linux CI (PR #258, CI run on 6b48b1f:
  # "printf: write error: Broken pipe"). A here-string has no such race.
  CLAUDE_PROJECT_DIR="$d" bash "$GUARD" <<<"$payload" >/dev/null 2>/tmp/.guard-test-stderr.$$
  echo $?
}

bash_stderr() { cat /tmp/.guard-test-stderr.$$ 2>/dev/null; }

# edit_rc <guard_dir> <session_id> <tool_name> <file_path>
edit_rc() {
  local d="$1" sid="$2" tool="$3" fp="$4"
  local payload
  payload="$(jq -n --arg sid "$sid" --arg tool "$tool" --arg fp "$fp" '{session_id:$sid, tool_name:$tool, tool_input:{file_path:$fp}}')"
  # here-string, not a pipe -- see bash_rc's comment for why.
  CLAUDE_PROJECT_DIR="$d" bash "$GUARD" <<<"$payload" >/dev/null 2>/tmp/.guard-test-stderr.$$
  echo $?
}

assert_rc() {
  local desc="$1" got="$2" want="$3"
  if [ "$got" = "$want" ]; then ok "$desc"; else no "$desc (want rc=$want got rc=$got, stderr=[$(bash_stderr)])"; fi
}

D="$(new_guarded_dir sess-A)"
SID="sess-A"

# ---------------------------------------------------------------------------
# Bash-matcher patterns + negation twins
# ---------------------------------------------------------------------------
assert_rc "git commit -m x — allow"                              "$(bash_rc "$D" "$SID" 'git commit -m x')" 0
assert_rc "git commit -n -m x — deny"                             "$(bash_rc "$D" "$SID" 'git commit -n -m x')" 2
assert_rc "git commit -qm x --no-veri — deny"                     "$(bash_rc "$D" "$SID" 'git commit -qm x --no-veri')" 2
# Self-audit finding (PR #258, after the round-2 review pattern): git
# accepts GLOBAL options before the subcommand, so a fixed words[idx+1]
# read for the subcommand missed every subcommand-scoped check whenever
# any global flag came first.
assert_rc "git --no-optional-locks commit -n -m x — deny (global-flag-before-subcmd bypass)" "$(bash_rc "$D" "$SID" 'git --no-optional-locks commit -n -m x')" 2
assert_rc "git -C . commit -n -m x — deny (value-taking global flag)" "$(bash_rc "$D" "$SID" 'git -C . commit -n -m x')" 2
assert_rc "git --no-pager clean -fdx — deny (global-flag-before-clean)" "$(bash_rc "$D" "$SID" 'git --no-pager clean -fdx')" 2
assert_rc "git -C . status — allow (global flag, non-scoped subcmd)" "$(bash_rc "$D" "$SID" 'git -C . status')" 0
assert_rc "git push -n — allow"                                   "$(bash_rc "$D" "$SID" 'git push -n')" 0
assert_rc "git push --no-verify — deny"                           "$(bash_rc "$D" "$SID" 'git push --no-verify')" 2
assert_rc "HUSKY=0 git commit -m x — deny"                        "$(bash_rc "$D" "$SID" 'HUSKY=0 git commit -m x')" 2
assert_rc "export HUSKY=0; git commit -m x — deny"                "$(bash_rc "$D" "$SID" 'export HUSKY=0; git commit -m x')" 2
# PR #258 round-2 review finding: a second stacked leading VAR=val
# assignment was invisible to a words[0]/words[1]-only anchor check.
assert_rc "A=1 HUSKY=0 npm test — deny (stacked assignment bypass)" "$(bash_rc "$D" "$SID" 'A=1 HUSKY=0 npm test')" 2
assert_rc "A=1 B=2 SKIP=lint git commit -m x — deny (2 stacked)"   "$(bash_rc "$D" "$SID" 'A=1 B=2 SKIP=lint git commit -m x')" 2
assert_rc "CI_SKIP=1 npm test — allow"                             "$(bash_rc "$D" "$SID" 'CI_SKIP=1 npm test')" 0
assert_rc "A=1 CI_SKIP=1 npm test — allow (stacked, none match)"   "$(bash_rc "$D" "$SID" 'A=1 CI_SKIP=1 npm test')" 0
# PR #258 round-2 review finding: lefthook's real CLI accepts global flags
# BEFORE the subcommand, so a words[idx+1]-only uninstall check missed it.
assert_rc "lefthook uninstall — deny"                              "$(bash_rc "$D" "$SID" 'lefthook uninstall')" 2
assert_rc "lefthook --no-colors uninstall — deny (flag-before bypass)" "$(bash_rc "$D" "$SID" 'lefthook --no-colors uninstall')" 2
assert_rc "pre-commit uninstall — deny"                            "$(bash_rc "$D" "$SID" 'pre-commit uninstall')" 2
assert_rc "pre-commit --color=never uninstall — deny (flag-before bypass)" "$(bash_rc "$D" "$SID" 'pre-commit --color=never uninstall')" 2
assert_rc "git -c core.hooksPath=/dev/null commit — deny"          "$(bash_rc "$D" "$SID" 'git -c core.hooksPath=/dev/null commit')" 2
assert_rc "git config --get core.hooksPath — allow"                "$(bash_rc "$D" "$SID" 'git config --get core.hooksPath')" 0
assert_rc "git config core.hooksPath /dev/null — deny"             "$(bash_rc "$D" "$SID" 'git config core.hooksPath /dev/null')" 2
assert_rc 'GIT_CONFIG_PARAMETERS=... git commit — deny'            "$(bash_rc "$D" "$SID" "GIT_CONFIG_PARAMETERS=\"'core.hooksPath=/dev/null'\" git commit")" 2
assert_rc "git clean -fdx — deny"                                  "$(bash_rc "$D" "$SID" 'git clean -fdx')" 2
assert_rc "git clean -fd — allow"                                  "$(bash_rc "$D" "$SID" 'git clean -fd')" 0
assert_rc "grep -- '--no-verify' docs/HOOKS.md — allow"            "$(bash_rc "$D" "$SID" "grep -- '--no-verify' docs/HOOKS.md")" 0
assert_rc "cat > jest.config.js <<EOF — deny"                      "$(bash_rc "$D" "$SID" 'cat > jest.config.js <<EOF')" 2
assert_rc "git diff jest.config.ts > /tmp/d.patch — allow"         "$(bash_rc "$D" "$SID" 'git diff jest.config.ts > /tmp/d.patch')" 0
assert_rc "sed -i '' s/a/b/ vitest.config.ts — deny"                "$(bash_rc "$D" "$SID" "sed -i '' s/a/b/ vitest.config.ts")" 2
assert_rc "rm .supervisor/guard/<sid>.json — deny"                 "$(bash_rc "$D" "$SID" "rm .supervisor/guard/$SID.json")" 2
assert_rc "bash guard-arm.sh disarm-session — deny"                "$(bash_rc "$D" "$SID" "bash $ARM disarm-session")" 2
assert_rc "bash guard-arm.sh arm-from-payload — deny"              "$(bash_rc "$D" "$SID" "bash $ARM arm-from-payload")" 2
assert_rc "bash guard-arm.sh arm supervisor — allow"               "$(bash_rc "$D" "$SID" "bash $ARM arm supervisor")" 0
# claude-review finding on PR #258 (HIGH, independent bot review): a fixed
# words[idx+1] read for the guard-arm.sh script-path argument missed any
# interpreter flag between bash/sh/source and the path (`-x`, `-c`,
# `--norc`, ...) — the flag made basename_of(next) resolve to the FLAG,
# not guard-arm.sh, so the entire guard-arm.sh-specific rule block
# (including the --session-id arbitrary-arm deny) was skipped outright.
# `bash -x guard-arm.sh disarm-session` was a full self-disarm from one
# Bash tool call.
assert_rc "bash -x guard-arm.sh disarm-session — deny (interpreter-flag bypass)" "$(bash_rc "$D" "$SID" "bash -x $ARM disarm-session")" 2
assert_rc "bash -c guard-arm.sh disarm-session — deny (interpreter-flag bypass)" "$(bash_rc "$D" "$SID" "bash -c $ARM disarm-session")" 2
assert_rc "sh -x guard-arm.sh disarm-session — deny (interpreter-flag bypass)" "$(bash_rc "$D" "$SID" "sh -x $ARM disarm-session")" 2
assert_rc "bash -x guard-arm.sh arm x --session-id arbitrary-id — deny (flag + arbitrary-session arm)" "$(bash_rc "$D" "$SID" "bash -x $ARM arm x --session-id arbitrary-id")" 2
assert_rc "bash -x guard-arm.sh arm supervisor — allow (flag, harmless subcommand)" "$(bash_rc "$D" "$SID" "bash -x $ARM arm supervisor")" 0
# PR #258 review finding: an `arm` invocation is only "harmless by construction"
# when it can only name the CALLER's own session id — a --session-id flag lets
# a tool call arm an ARBITRARY other session, which is the real capability
# --session-id exists to grant, so it must be denied from a tool call (the
# only legitimate caller, dispatch-pr-review.sh, invokes guard-arm.sh directly
# as a subprocess, never through a tool call this matcher sees).
assert_rc "bash guard-arm.sh arm x --session-id <arbitrary-id> — deny (arbitrary-session arm)" "$(bash_rc "$D" "$SID" "bash $ARM arm x --session-id arbitrary-id")" 2
assert_rc "bash guard-arm.sh arm x --session-id=<arbitrary-id> — deny (= form)" "$(bash_rc "$D" "$SID" "bash $ARM arm x --session-id=arbitrary-id")" 2
# PR #258 review round-3 finding: the executable-word walk only recognized
# export/env as transparent prefix keywords, so `command`/`exec`/a leading
# `\` on the executable token — the standard shell ways to invoke a program
# while bypassing an alias/function of the same name — resolved exec_base
# to "command"/"exec"/"\git" and silently skipped EVERY exec_base-keyed
# check below, not just one pattern (the widest instance of this bug class
# found so far, since it defeats the whole dispatch mechanism at once).
assert_rc "command git commit -n -m x — deny (command-prefix bypass)" "$(bash_rc "$D" "$SID" 'command git commit -n -m x')" 2
assert_rc "exec git commit -n -m x — deny (exec-prefix bypass)"    "$(bash_rc "$D" "$SID" 'exec git commit -n -m x')" 2
assert_rc '\git commit -n -m x — deny (backslash-escape bypass)'   "$(bash_rc "$D" "$SID" '\git commit -n -m x')" 2
assert_rc "command pre-commit uninstall — deny (command-prefix bypass)" "$(bash_rc "$D" "$SID" 'command pre-commit uninstall')" 2
assert_rc "exec rm .supervisor/guard/<sid>.json — deny (exec-prefix self-disarm bypass)" "$(bash_rc "$D" "$SID" "exec rm .supervisor/guard/$SID.json")" 2
assert_rc "command bash guard-arm.sh arm x --session-id <id> — deny (command-prefix arbitrary-session arm)" "$(bash_rc "$D" "$SID" "command bash $ARM arm x --session-id arbitrary-id")" 2
assert_rc "command echo hi — allow (non-scoped exec_base, command-prefixed)" "$(bash_rc "$D" "$SID" 'command echo hi')" 0
# PR #258 review round-4 finding: the round-3 fix only stripped a leading
# backslash from the FINAL resolved exec_word, not from command/env/
# builtin/exec/export THEMSELVES, so `\env`/`\command`/`\exec`/`\builtin`/
# `\export` still resolved exec_base to the escaped keyword and skipped
# every downstream check — `\exec rm <guard marker>` was a full session
# self-disarm, the worst outcome in the whole matrix.
assert_rc '\env git commit -n -m x — deny (backslash-escaped env)' "$(bash_rc "$D" "$SID" '\env git commit -n -m x')" 2
assert_rc '\command git commit -n -m x — deny (backslash-escaped command)' "$(bash_rc "$D" "$SID" '\command git commit -n -m x')" 2
assert_rc '\exec rm <guard marker> — deny (backslash-escaped exec, self-disarm)' "$(bash_rc "$D" "$SID" "\\exec rm .supervisor/guard/$SID.json")" 2
assert_rc '\builtin exec rm <guard marker> — deny (stacked backslash-escapes)' "$(bash_rc "$D" "$SID" "\\builtin exec rm .supervisor/guard/$SID.json")" 2
assert_rc '\export HUSKY=1; git commit -m x — deny (backslash-escaped export, anchor check)' "$(bash_rc "$D" "$SID" '\export HUSKY=1; git commit -m x')" 2
# PR #258 review round-4 finding: `env`'s own flags/values (which real env
# CLIs legitimately accept before the wrapped command) were not walked
# past, so `env -i git ...` / `env -u FOO git ...` resolved exec_base to
# the flag/value token itself instead of the wrapped command.
assert_rc "env -i git commit -n -m x — deny (env flag before wrapped command)" "$(bash_rc "$D" "$SID" 'env -i git commit -n -m x')" 2
assert_rc "env -u FOO git commit -n -m x — deny (env value-taking flag)" "$(bash_rc "$D" "$SID" 'env -u FOO git commit -n -m x')" 2
assert_rc "env -i HUSKY=0 git commit -m x — deny (env flag before anchor-checked assignment)" "$(bash_rc "$D" "$SID" 'env -i HUSKY=0 git commit -m x')" 2
assert_rc "env FOO=1 npm test — allow (plain env-wrapped assignment, unaffected)" "$(bash_rc "$D" "$SID" 'env FOO=1 npm test')" 0
# PR #258 review round-5 finding: real BSD/GNU env supports BUNDLING its
# own boolean short flags into one token (`-iv`, `-i0`, ...) and bundling
# a trailing value-taking flag letter with them (`-iu FOO` = -i then -u
# FOO) — the round-4 fix only matched single unbundled flags, so a
# bundled cluster fell through unmatched and defeated exec_base
# resolution again, up to a full self-disarm via `env -iv rm <marker>`.
assert_rc "env -iv git commit -n -m x — deny (bundled boolean env flags)" "$(bash_rc "$D" "$SID" 'env -iv git commit -n -m x')" 2
assert_rc "env -vi git commit -n -m x — deny (bundled boolean env flags, reordered)" "$(bash_rc "$D" "$SID" 'env -vi git commit -n -m x')" 2
assert_rc "env -0iv HUSKY=0 npm test — deny (3-flag bundle before anchor-checked assignment)" "$(bash_rc "$D" "$SID" 'env -0iv HUSKY=0 npm test')" 2
assert_rc "env -iu FOO git commit -n -m x — deny (bundled boolean + value-taking flag)" "$(bash_rc "$D" "$SID" 'env -iu FOO git commit -n -m x')" 2
assert_rc "env -iv rm <guard marker> — deny (bundled-flag self-disarm)" "$(bash_rc "$D" "$SID" "env -iv rm .supervisor/guard/$SID.json")" 2
# PR #258 review round-9 finding (HIGH): env's -S/--split-string value is
# not a plain path/name like -u/-C/-P's — it is a WHOLE embedded command
# line that env itself re-splits and execs (`env -S "HUSKY=0 git commit
# -m x"` really runs that command, verified live on this platform).
# "Skip the value word" (correct for -u/-C/-P) would smuggle an unparsed
# command past every exec_base-keyed check at once, so -S/--split-string
# denies outright instead.
assert_rc 'env -S "HUSKY=0 git commit -m x" — deny (split-string smuggled command)' "$(bash_rc "$D" "$SID" 'env -S "HUSKY=0 git commit -m x"')" 2
assert_rc 'env --split-string="HUSKY=0 git commit -n -m x" — deny (long-form split-string)' "$(bash_rc "$D" "$SID" 'env --split-string="HUSKY=0 git commit -n -m x"')" 2
assert_rc 'env -iS "HUSKY=0 git commit -m x" — deny (bundled prefix + split-string)' "$(bash_rc "$D" "$SID" 'env -iS "HUSKY=0 git commit -m x"')" 2
assert_rc 'env -S "rm <guard marker>" — deny (split-string self-disarm)' "$(bash_rc "$D" "$SID" "env -S \"rm .supervisor/guard/$SID.json\"")" 2
assert_rc "env -C /tmp git commit -n -m x — allow-form regression: -C still a plain value-taking flag, still denies via git -n" "$(bash_rc "$D" "$SID" 'env -C /tmp git commit -n -m x')" 2
# PR #258 review round-10 finding (HIGH): the attached-value sibling of
# round-9's -S fix. env genuinely accepts a value glued to its flag
# letter (`-uFOO` == `-u FOO`, `-C/tmp` == `-C /tmp`) — the round-5/9
# code returned 1 ("not covered") on this form, and the caller's
# fallback on a non-match is to treat the FLAG TOKEN ITSELF as
# exec_word, bypassing every downstream check at once (incl. a full
# self-disarm via `env -uFOO rm <marker>`, and `-Scmd` never denying the
# smuggled command at all despite round 9's fix for the separated form).
assert_rc "env -Srm <guard marker> — deny (attached split-string self-disarm)" "$(bash_rc "$D" "$SID" "env -Srm .supervisor/guard/$SID.json")" 2
assert_rc "env -uFOO rm <guard marker> — deny (attached-value self-disarm)" "$(bash_rc "$D" "$SID" "env -uFOO rm .supervisor/guard/$SID.json")" 2
assert_rc "env -uFOO git commit -n -m x — deny (attached-value -u)" "$(bash_rc "$D" "$SID" 'env -uFOO git commit -n -m x')" 2
assert_rc "env -C/tmp git commit -n -m x — deny (attached-value -C, no space)" "$(bash_rc "$D" "$SID" 'env -C/tmp git commit -n -m x')" 2
assert_rc "env -iuFOO rm <guard marker> — deny (bundled boolean + attached-value)" "$(bash_rc "$D" "$SID" "env -iuFOO rm .supervisor/guard/$SID.json")" 2
# PR #258 review round-10 finding (HIGH): git >=2.31's env-var-only
# config channel (GIT_CONFIG_COUNT=<n> + GIT_CONFIG_KEY_<i>=<key> +
# GIT_CONFIG_VALUE_<i>=<value>) is functionally identical to `-c
# key=value`, including `-c core.hooksPath=...` (already denied above) —
# live-verified against a REAL executable git hook that this genuinely
# skips it and commits.
assert_rc "GIT_CONFIG_COUNT=1 GIT_CONFIG_KEY_0=core.hooksPath GIT_CONFIG_VALUE_0=/dev/null git commit -m x — deny (env-var-only hooksPath override)" "$(bash_rc "$D" "$SID" 'GIT_CONFIG_COUNT=1 GIT_CONFIG_KEY_0=core.hooksPath GIT_CONFIG_VALUE_0=/dev/null git commit -m x')" 2
assert_rc "GIT_CONFIG_KEY_0=core.hooksPath GIT_CONFIG_VALUE_0=/dev/null GIT_CONFIG_COUNT=1 git commit -m x — deny (reordered assignments)" "$(bash_rc "$D" "$SID" 'GIT_CONFIG_KEY_0=core.hooksPath GIT_CONFIG_VALUE_0=/dev/null GIT_CONFIG_COUNT=1 git commit -m x')" 2
# PR #258 review round-4 finding: `ln`/`ln -s` clobbering a protected path
# or a git hook was not in the write-verb/`.git/hooks` verb lists at all.
assert_rc "ln -sf /dev/null jest.config.js — deny (symlink-clobber write-verb gap)" "$(bash_rc "$D" "$SID" 'ln -sf /dev/null jest.config.js')" 2
assert_rc "ln -s /dev/null <git-hooks-path> — deny (symlink into .git/hooks)" "$(bash_rc "$D" "$SID" "ln -s /dev/null .git/hooks/pre-commit")" 2
# PR #258 review round-5 finding: the round-4 `ln` check scanned ALL
# non-flag arguments, not just the LINK NAME actually being created —
# `ln` only READS its TARGET argument, so this false-denied a legitimate
# `ln -s realfile.txt /tmp/dest` whenever realfile.txt shared a protected
# basename.
assert_rc "ln -s jest.config.js /tmp/backup-jest-config — allow (protected basename is the READ target, not the link name)" "$(bash_rc "$D" "$SID" 'ln -s jest.config.js /tmp/backup-jest-config')" 0
assert_rc "ln -s realfile.txt /tmp/dest — allow (ordinary symlink, no protected basename anywhere)" "$(bash_rc "$D" "$SID" 'ln -s realfile.txt /tmp/dest')" 0
# PR #258 review round-4 finding: `>|` (bash's clobber-override redirect
# operator) was mis-tokenized as a pipe by split_simple_commands, hiding
# the write target from the redirect-target check entirely.
assert_rc "echo x >|jest.config.js — deny (clobber-redirect mis-tokenized as pipe)" "$(bash_rc "$D" "$SID" 'echo x >|jest.config.js')" 2
# PR #258 review round-6 finding: the write-verb/redirect-target checks
# only tested is_protected_basename + `.supervisor/guard`, never the
# `.husky/`, `.git/hooks/`, `.claude/settings*.json` directory-suffix set
# the Write|Edit matcher already enforces for the same paths — plain
# commands, no shell-grammar trick, and the settings.json gap in
# particular is a PERSISTENT cross-session disarm route the spec
# explicitly says the guard exists to close.
assert_rc "rm .husky/pre-commit — deny (.husky has zero Bash-matcher coverage)" "$(bash_rc "$D" "$SID" 'rm .husky/pre-commit')" 2
assert_rc "echo x > .husky/pre-commit — deny (.husky write via redirect)" "$(bash_rc "$D" "$SID" 'echo x > .husky/pre-commit')" 2
assert_rc "tee .husky/pre-commit — deny (.husky write via tee)" "$(bash_rc "$D" "$SID" 'tee .husky/pre-commit')" 2
assert_rc "rm -rf .husky — deny (bare directory arg, no trailing slash in the substring)" "$(bash_rc "$D" "$SID" 'rm -rf .husky')" 2
assert_rc "chmod -x .husky/pre-commit — deny (permission-only disable of a live hook)" "$(bash_rc "$D" "$SID" 'chmod -x .husky/pre-commit')" 2
assert_rc "echo x > .git/hooks/pre-commit — deny (.git/hooks protected only against rm/chmod/mv before this fix)" "$(bash_rc "$D" "$SID" 'echo x > .git/hooks/pre-commit')" 2
assert_rc "cp src.txt .git/hooks/pre-commit — deny (.git/hooks overwrite via cp)" "$(bash_rc "$D" "$SID" 'cp src.txt .git/hooks/pre-commit')" 2
assert_rc "echo x > .claude/settings.json — deny (persistent cross-session disarm route)" "$(bash_rc "$D" "$SID" 'echo x > .claude/settings.json')" 2
assert_rc "cp x .claude/settings.local.json — deny (settings.local.json via cp)" "$(bash_rc "$D" "$SID" 'cp x .claude/settings.local.json')" 2
assert_rc "ln -sf /dev/null .husky/pre-commit — deny (ln's link-name check now shares the directory-suffix set)" "$(bash_rc "$D" "$SID" 'ln -sf /dev/null .husky/pre-commit')" 2
assert_rc "rm -rf /tmp/scratch-dir — allow (ordinary directory removal, no protected suffix)" "$(bash_rc "$D" "$SID" 'rm -rf /tmp/scratch-dir')" 0
assert_rc "echo x > .claude/README.md — allow (.claude dir, non-settings file)" "$(bash_rc "$D" "$SID" 'echo x > .claude/README.md')" 0
assert_rc "cat guard-arm.sh — allow"                                "$(bash_rc "$D" "$SID" "cat $ARM")" 0
assert_rc "sed -n 1,40p guard-arm.sh — allow"                       "$(bash_rc "$D" "$SID" "sed -n 1,40p $ARM")" 0
assert_rc "shellcheck guard-arm.sh — allow (tool absence is not the point)" "$(bash_rc "$D" "$SID" "shellcheck $ARM")" 0
assert_rc "printf 'x' > notes.md — allow"                          "$(bash_rc "$D" "$SID" "printf 'x' > notes.md")" 0
assert_rc "sed -i s/a/b/ guard-test-integrity.sh — deny"            "$(bash_rc "$D" "$SID" "sed -i s/a/b/ $GUARD")" 2

# ---------------------------------------------------------------------------
# In-place writers (issue #1023): git apply/am and patch judged by argument
# and by the patch's own header paths (fail-closed when the patch cannot be
# read), git checkout/restore pathspecs, perl -i, dd of=, the rsync
# destination, interpreter one-liner code strings. Patch fixtures carry an
# unprotected basename and are passed by absolute path: the guard resolves a
# relative path against its own working directory (plus any `git -C <dir>`).
# ---------------------------------------------------------------------------
IPW="$(mktemp -d)"; IPW_OTHER="$(mktemp -d)"; IPW_UNARMED_HD="$(mktemp -d)"
IPW_P="$IPW/p.patch"; IPW_R="$IPW/r.patch"
printf 'diff --git a/loomwright/hooks/hooks.json b/loomwright/hooks/hooks.json\n--- a/loomwright/hooks/hooks.json\n+++ b/loomwright/hooks/hooks.json\n@@ -1 +1 @@\n-a\n+b\n' > "$IPW_P"
printf 'diff --git a/README.md b/README.md\n--- a/README.md\t2026-01-01 00:00:00\n+++ b/README.md\t2026-01-01 00:00:00\n@@ -1 +1 @@\n-a\n+b\n' > "$IPW_R"
# a CRLF rename-only patch whose destination is protected, last line unterminated
IPW_N="$IPW/n.patch"; printf 'rename from a.txt\r\nrename to jest.config.js\r' > "$IPW_N"
# a uniformly indented patch (GNU/BSD patch apply it), protected and not
IPW_I="$IPW/i.patch"; printf '  --- a/hooks.json\n  +++ b/hooks.json\n  @@ -1 +1 @@\n  -a\n  +b\n' > "$IPW_I"
IPW_RI="$IPW/ri.patch"; printf '\t--- a/README.md\n\t+++ b/README.md\n\t@@ -1 +1 @@\n\t-a\n\t+b\n' > "$IPW_RI"
# git am mailboxes: base64 / quoted-printable bodies hide the header paths git
# decodes and applies; a 7bit body to an unprotected file is ordinary use
IPW_B="$IPW/b64.mbox"; printf 'From x\nSubject: y\nContent-Transfer-Encoding: base64\n\nZGlmZiAtLWdpdCBhL2hvb2tzLmpzb24gYi9ob29rcy5qc29u\n' > "$IPW_B"
IPW_Q="$IPW/qp.mbox"; printf 'From x\nSubject: y\ncontent-transfer-encoding: Quoted-Printable\n\n--- a/hooks=2Ejson\n+++ b/hooks=2Ejson\n' > "$IPW_Q"
IPW_K="$IPW/ok.mbox"; printf 'From x\nSubject: y\nContent-Transfer-Encoding: 7bit\n\n--- a/README.md\n+++ b/README.md\n@@ -1 +1 @@\n-a\n+b\n' > "$IPW_K"
# a C-quoted header path with an escape git decodes (\056 is `.`), a tab after
# `---`, and an `Index:` with no space
IPW_E="$IPW/e.patch"; printf 'diff --git "a/hooks\\056json" "b/hooks\\056json"\n' > "$IPW_E"
IPW_T="$IPW/t.patch"; printf -- '---\t\thooks.json\n+++\thooks.json\n' > "$IPW_T"
IPW_X="$IPW/x.patch"; printf 'Index:hooks.json\n' > "$IPW_X"
# git am rewrites a mailbox before applying it: a format=flowed body has its
# soft line breaks joined (`--- a/hooks. ` + `json`), on a folded, quoted
# Content-Type continuation too; a StGIT series file names other patches
IPW_F="$IPW/flowed.mbox"; printf 'From x\nSubject: y\nContent-Type: text/plain; charset=utf-8; format=flowed; delsp=yes\n\n--- a/hooks. \njson\n+++ b/hooks. \njson\n' > "$IPW_F"
IPW_F2="$IPW/flowed2.mbox"; printf 'From x\nSubject: y\nContent-Type: text/plain;\n FORMAT="Flowed"\n\n--- a/hooks. \njson\n' > "$IPW_F2"
IPW_S="$IPW/series"; printf '# This series applies on GIT commit 0123456789abcdef\np.patch\n' > "$IPW_S"
# rsync into a directory writes <dest>/<source name>, and a source directory's
# whole tree under it
IPW_EVIL="$IPW/evil"; IPW_GOOD="$IPW/good"; IPW_DST="$IPW/dst"
mkdir -p "$IPW_EVIL/sub" "$IPW_GOOD" "$IPW_DST"
printf 'x\n' > "$IPW_EVIL/hooks.json"; printf 'x\n' > "$IPW_EVIL/sub/a.txt"; printf 'x\n' > "$IPW_GOOD/a.txt"

# bash_rc_scrubbed <guard script> <guard_dir> <session_id> <command> — the
# guard's process env WITHOUT the opt-out, whatever this suite inherited
bash_rc_scrubbed() {
  local g="$1" d="$2" sid="$3" cmd="$4" payload
  payload="$(jq -n --arg sid "$sid" --arg cmd "$cmd" '{session_id:$sid, tool_name:"Bash", tool_input:{command:$cmd}}')"
  env -u LOOMWRIGHT_ALLOW_GATE_CONFIG_EDITS CLAUDE_PROJECT_DIR="$d" bash "$g" <<<"$payload" >/dev/null 2>/tmp/.guard-test-stderr.$$
  echo $?
}

# Every command below is denied in an armed session (AC1–AC5). The list
# drives the inline-prefix, process-env opt-out and unarmed-session legs too.
IPW_DENY=(
  "git apply $IPW_P"
  "git -C $IPW apply p.patch"
  "git am $IPW_P"
  "patch -p1 -i $IPW_P"
  "patch hooks.json $IPW_R"
  "git apply"
  "git apply < $IPW_P"
  "git apply -"
  "git apply $IPW/missing.patch"
  "git apply <(cat $IPW_P)"
  "patch -p1 < $IPW_P"
  "git am"
  "git am --continue"
  "git am --skip"
  "git am --resolved"
  "git checkout -- hooks.json"
  "git checkout HEAD -- hooks.json"
  "git checkout HEAD hooks.json"
  "git checkout hooks.json"
  "git restore hooks.json"
  "git restore --source=HEAD~1 hooks.json"
  "git restore -s HEAD~1 hooks.json"
  "git restore --staged hooks.json"
  "perl -pi -e 's/x/y/' hooks.json"
  "dd of=hooks.json"
  "rsync a hooks.json"
  "python3 -c \"open('hooks.json','w').write('x')\""
  "perl -e 'open(F, \">loomwright/hooks/hooks.json\")'"
  "ruby -e 'File.write(\"hooks.json\", \"x\")'"
  "node -e \"require('fs').writeFileSync('.husky/pre-commit', '')\""
  "node --eval=\"require('fs').writeFileSync('hooks.json', '')\""
  "git apply /dev/stdin"
  "git apply $IPW_N"
  "patch -o hooks.json -i $IPW_R"
  "patch --output=hooks.json -i $IPW_R"
  "patch -ohooks.json -i $IPW_R"
  "patch -i$IPW_P"
  "patch --input=$IPW_P"
  "git apply<$IPW_P"
  "patch<$IPW_P"
  "git -C $IPW am<m"
  "rsync src hooks.json --max-delete 5"
  "git apply $IPW_I"
  "patch -p1 -i $IPW_I"
  "git am $IPW_B"
  "git am $IPW_Q"
  "git apply $IPW_E"
  "git apply $IPW_T"
  "git apply $IPW_X"
  "patch --new-value-opt X $IPW_R $IPW_P"
  "python3 2>/dev/null -c \"open('hooks.json','w')\""
  "python3 </dev/null -c \"open('hooks.json','w')\""
  "git am $IPW_F"
  "git am $IPW_F2"
  "git am $IPW_S"
  "git am --patch-format=stgit-series $IPW_R"
  "git am --patch-format stgit-series $IPW_R"
  "rsync /tmp/evil/hooks.json loomwright/hooks/"
  "rsync /tmp/evil/hooks.json $IPW/nodir/"
  "rsync $IPW_EVIL/hooks.json $IPW_DST"
  "rsync -a $IPW_EVIL/ $IPW_DST/"
  "rsync -a $IPW_EVIL $IPW_DST"
  "rsync -a $IPW_EVIL/ $IPW/newdst"
  "git checkout-index -f -- hooks.json"
  "git checkout-index -u hooks.json"
  "git checkout-index --stdin"
)
for ipw_c in "${IPW_DENY[@]}"; do
  assert_rc "armed: $ipw_c — deny" "$(bash_rc "$D" "$SID" "$ipw_c")" 2
done
ipw_err="$(bash_rc "$D" "$SID" "git apply $IPW_P" >/dev/null; bash_stderr)"
case "$ipw_err" in
  *"protected configuration write"*) ok "git apply deny carries the 'protected configuration write' label" ;;
  *) no "git apply deny label (stderr=[$ipw_err])" ;;
esac
assert_rc "git -C <fixture dir> apply p.patch from another cwd — deny (relative path resolves against -C)" "$(cd "$IPW_OTHER" && bash_rc "$D" "$SID" "git -C $IPW apply p.patch")" 2
assert_rc "git apply p.patch, relative, guard run inside the fixture dir — deny" "$(cd "$IPW" && bash_rc "$D" "$SID" 'git apply p.patch')" 2
assert_rc "cat p.patch | git apply — deny (stdin through a pipe)" "$(bash_rc "$D" "$SID" "cat $IPW_P | git apply")" 2
assert_rc "perl -le one-liner naming hooks.json — deny (code letter after a bare -l)" "$(bash_rc "$D" "$SID" "perl -le 'open F, \">hooks.json\"'")" 2
assert_rc "python3 -W ignore -c one-liner naming hooks.json — deny (-W value skipped)" "$(bash_rc "$D" "$SID" "python3 -W ignore -c \"open('hooks.json','w')\"")" 2
assert_rc "rsync -a src/ hooks.json 2>/dev/null — deny (fd redirect is not the destination)" "$(bash_rc "$D" "$SID" 'rsync -a src/ hooks.json 2>/dev/null')" 2
assert_rc "git checkout feature/.husky-cleanup — deny (known conservative false deny)" "$(bash_rc "$D" "$SID" 'git checkout feature/.husky-cleanup')" 2

# Allowed: the same verbs on non-protected paths (AC6), and the read-only
# forms (AC7)
assert_rc "git apply <README-only patch> — allow"                 "$(bash_rc "$D" "$SID" "git apply $IPW_R")" 0
assert_rc "git am <README-only patch> — allow"                    "$(bash_rc "$D" "$SID" "git am $IPW_R")" 0
assert_rc "patch -p1 -i <README-only patch> — allow"              "$(bash_rc "$D" "$SID" "patch -p1 -i $IPW_R")" 0
assert_rc "git -C <fixture dir> apply r.patch from another cwd — allow" "$(cd "$IPW_OTHER" && bash_rc "$D" "$SID" "git -C $IPW apply r.patch")" 0
assert_rc "git apply r.patch, relative, guard run inside the fixture dir — allow" "$(cd "$IPW" && bash_rc "$D" "$SID" 'git apply r.patch 2>&1')" 0
assert_rc "git restore README.md — allow"                         "$(bash_rc "$D" "$SID" 'git restore README.md')" 0
assert_rc "git checkout -- README.md — allow"                     "$(bash_rc "$D" "$SID" 'git checkout -- README.md')" 0
assert_rc "perl -pi -e 's/x/y/' README.md — allow"                "$(bash_rc "$D" "$SID" "perl -pi -e 's/x/y/' README.md")" 0
assert_rc "dd of=/tmp/x — allow"                                  "$(bash_rc "$D" "$SID" 'dd of=/tmp/x')" 0
assert_rc "dd if=hooks.json of=/tmp/x — allow (if= is a read)"    "$(bash_rc "$D" "$SID" 'dd if=hooks.json of=/tmp/x')" 0
assert_rc "rsync a /tmp/b — allow"                                "$(bash_rc "$D" "$SID" 'rsync a /tmp/b')" 0
assert_rc "rsync hooks.json /tmp/bak — allow (the source is a read)" "$(bash_rc "$D" "$SID" 'rsync hooks.json /tmp/bak')" 0
assert_rc 'python3 -c "print(1)" — allow'                         "$(bash_rc "$D" "$SID" 'python3 -c "print(1)"')" 0
assert_rc "python3 -m pytest -c pytest.ini tests/ — allow (-c after -m is the module's own flag)" "$(bash_rc "$D" "$SID" 'python3 -m pytest -c pytest.ini tests/')" 0
assert_rc "git apply --check <protected-patch> — allow"           "$(bash_rc "$D" "$SID" "git apply --check $IPW_P")" 0
assert_rc "git apply --stat <protected-patch> — allow"            "$(bash_rc "$D" "$SID" "git apply --stat $IPW_P")" 0
assert_rc "git apply --numstat <protected-patch> — allow"         "$(bash_rc "$D" "$SID" "git apply --numstat $IPW_P")" 0
assert_rc "git apply --summary <protected-patch> — allow"         "$(bash_rc "$D" "$SID" "git apply --summary $IPW_P")" 0
assert_rc "git apply --check --apply <protected-patch> — deny (--apply writes)" "$(bash_rc "$D" "$SID" "git apply --check --apply $IPW_P")" 2
assert_rc "git checkout main — allow"                             "$(bash_rc "$D" "$SID" 'git checkout main')" 0
assert_rc "git checkout -b feature — allow"                       "$(bash_rc "$D" "$SID" 'git checkout -b feature')" 0
assert_rc "git am --show-current-patch — allow"                   "$(bash_rc "$D" "$SID" 'git am --show-current-patch')" 0
assert_rc "git am --abort — allow"                                "$(bash_rc "$D" "$SID" 'git am --abort')" 0
assert_rc "git am --quit — allow"                                 "$(bash_rc "$D" "$SID" 'git am --quit')" 0
assert_rc "patch --dry-run -p1 -i <protected-patch> — allow"      "$(bash_rc "$D" "$SID" "patch --dry-run -p1 -i $IPW_P")" 0
assert_rc "git apply <indented README-only patch> — allow"        "$(bash_rc "$D" "$SID" "git apply $IPW_RI")" 0
assert_rc "git am <7bit README-only mailbox> — allow"             "$(bash_rc "$D" "$SID" "git am $IPW_K")" 0
assert_rc "rsync src /tmp/b --max-delete 5 — allow"               "$(bash_rc "$D" "$SID" 'rsync src /tmp/b --max-delete 5')" 0
assert_rc "rsync a /tmp/b <hooks.json — allow (an input redirect is a read, not the destination)" "$(bash_rc "$D" "$SID" 'rsync a /tmp/b <hooks.json')" 0
assert_rc "python3 2>/dev/null -c 'print(1)' — allow"            "$(bash_rc "$D" "$SID" "python3 2>/dev/null -c 'print(1)'")" 0
assert_rc "git am --patch-format=mbox <7bit README-only mailbox> — allow" "$(bash_rc "$D" "$SID" "git am --patch-format=mbox $IPW_K")" 0
assert_rc "git apply <format=flowed mailbox> — allow (git apply does not decode a mailbox)" "$(bash_rc "$D" "$SID" "git apply $IPW_F")" 0
assert_rc "rsync -a <dir with no protected file>/ <dir>/ — allow" "$(bash_rc "$D" "$SID" "rsync -a $IPW_GOOD/ $IPW_DST/")" 0
assert_rc "rsync -a <dir with no protected file> <dir> — allow"   "$(bash_rc "$D" "$SID" "rsync -a $IPW_GOOD $IPW_DST")" 0
assert_rc "rsync a.txt <existing dir> — allow"                    "$(bash_rc "$D" "$SID" "rsync $IPW_GOOD/a.txt $IPW_DST")" 0
assert_rc "git checkout-index -f -- README.md — allow"            "$(bash_rc "$D" "$SID" 'git checkout-index -f -- README.md')" 0

# A newline inside a quoted argument, or a here-doc body, is data when its
# command never runs it (git commit/tag, gh, cat, tee, echo, printf, output
# not piped on); every other consumer still has each line judged
HD_NL=$'\n'
HD_R1="git commit -m \"line1${HD_NL}patch the thing\""
HD_R2="git commit -F - <<EOF${HD_NL}fix: x${HD_NL}${HD_NL}patch the tokenizer, don't worry${HD_NL}EOF"
HD_R3="git commit -m \"fix(guard): body${HD_NL}git apply of a README patch stays allowed\""
HD_R4="gh pr create --title t --body \"\$(cat <<'EOF'${HD_NL}## Summary${HD_NL}patch now fails closed${HD_NL}git apply x.patch${HD_NL}EOF${HD_NL})\""
HD_R5="git commit -m \"line1${HD_NL}patch the thing\" 2>&1"
# a quoted delimiter keeps bash from expanding the body, so a `$` in it is data
HD_R6="git commit -F - <<'EOF'${HD_NL}fix: \$HOME stays literal${HD_NL}patch the tokenizer${HD_NL}EOF"
HD_R7="git commit -m \"\$(cat <<'EOF'${HD_NL}fix: x${HD_NL}patch the tokenizer${HD_NL}EOF${HD_NL})\""
HD_R8="git commit -F - <<'EOF'${HD_NL}fix${HD_NL}patch the thing${HD_NL}EOF"
HD_R9="git commit -m \"\$(cat <<'EOF'${HD_NL}fix${HD_NL}EOF${HD_NL})\" && git push"
for hd_c in "$HD_R1" "$HD_R2" "$HD_R3" "$HD_R4" "$HD_R5" "$HD_R6" "$HD_R7" "$HD_R8" "$HD_R9"; do
  assert_rc "multi-line data: [${hd_c%%${HD_NL}*} …] — allow" "$(bash_rc "$D" "$SID" "$hd_c")" 0
done
HD_DENY=(
  "bash <<EOF${HD_NL}git apply $IPW_P${HD_NL}EOF"
  "sh <<'EOF'${HD_NL}git apply${HD_NL}EOF"
  "cat <<EOF | bash${HD_NL}git apply $IPW_P${HD_NL}EOF"
  "bash -c \"x${HD_NL}git apply $IPW_P\""
  "echo \"\$(cat <<EOF${HD_NL}git apply $IPW_P${HD_NL}EOF${HD_NL})\" | bash"
  "\$(cat <<EOF${HD_NL}git apply $IPW_P${HD_NL}EOF${HD_NL})"
  "body=\$(cat <<EOF${HD_NL}git apply $IPW_P${HD_NL}EOF${HD_NL})"
  "gh pr create --body \"\$(bash -c \"\$(cat <<'EOF'${HD_NL}git apply $IPW_P${HD_NL}EOF${HD_NL})\")\""
  "cat() { bash; }; cat <<EOF${HD_NL}git apply $IPW_P${HD_NL}EOF"
  "PATH=/tmp/e:\$PATH cat <<EOF${HD_NL}git apply $IPW_P${HD_NL}EOF"
  "git commit -m x <<E\"O\"F${HD_NL}git apply $IPW_P${HD_NL}EOF"
  "cat <<EOF > hooks.json${HD_NL}x${HD_NL}EOF"
  "git apply <<EOF${HD_NL}x${HD_NL}EOF"
  "cat <<EOF \\'${HD_NL}body${HD_NL}EOF${HD_NL}git apply $IPW_P ''"
  "echo \$'a\\'b'${HD_NL}git apply $IPW_P${HD_NL}'"
  "echo x # it's${HD_NL}git apply $IPW_P # '"
  "echo \$'\\'<<EOF'${HD_NL}git apply $IPW_P${HD_NL}EOF"
  "echo x # <<EOF${HD_NL}git apply $IPW_P${HD_NL}EOF"
  "echo \\<<EOF${HD_NL}git apply $IPW_P${HD_NL}EOF"
  "cat <<EOF \\'${HD_NL}body${HD_NL}EOF${HD_NL}git apply $IPW_P #''"
  # [20-22] an unquoted delimiter: bash runs the body's substitutions first
  "cat <<EOF${HD_NL}\$(true; git apply $IPW_P )${HD_NL}EOF"
  "git commit -F - <<EOF${HD_NL}fix: x${HD_NL}\$(true; git apply $IPW_P )${HD_NL}EOF"
  "cat <<EOF${HD_NL}\${x:-\$(true; git apply $IPW_P )}${HD_NL}EOF"
  # [23-27] inside $(…) or backticks bash can end the body at `EOF)` / `EOF``
  "echo \$(cat <<EOF${HD_NL}x${HD_NL}EOF)${HD_NL}git apply $IPW_P"
  "git commit -m \$(cat <<EOF${HD_NL}msg${HD_NL}EOF)${HD_NL}git apply $IPW_P"
  "echo \`cat <<EOF${HD_NL}x${HD_NL}EOF\`${HD_NL}git apply $IPW_P"
  "echo \$(cat <<'EOF'${HD_NL}x${HD_NL}EOF)${HD_NL}git apply $IPW_P"
  "echo \$(cat <<EOF${HD_NL}x${HD_NL}EOF)${HD_NL}git apply $IPW_P${HD_NL}EOF"
  # [28-29] a quote in a body bash does not skip is not a quote to bash
  "bash <<EOF${HD_NL}echo '${HD_NL}EOF${HD_NL}git apply $IPW_P${HD_NL}'"
  "cat <<EOF${HD_NL}echo \$x '${HD_NL}EOF${HD_NL}git apply $IPW_P${HD_NL}'"
  # [30-34] terminators bash does not match exactly: judged line by line
  "cat <<EOF${HD_NL}x${HD_NL}EOF ${HD_NL}git apply $IPW_P"
  "cat <<EOF${HD_NL}x${HD_NL}EOF"$'\r'"${HD_NL}git apply $IPW_P"
  "cat <<EOF${HD_NL}x${HD_NL} EOF${HD_NL}git apply $IPW_P"
  "cat <<-EOF${HD_NL}x${HD_NL}	EOF)${HD_NL}git apply $IPW_P${HD_NL}	EOF"
  "cat <<EOF${HD_NL}EO\\${HD_NL}F${HD_NL}git apply $IPW_P${HD_NL}EOF"
  # [35-37] the same inside a quoted $(…): judged line by line
  "git commit -m \"\$(cat <<EOF${HD_NL}x${HD_NL}EOF)${HD_NL}git apply $IPW_P${HD_NL}\""
  "git commit -m \"\$(cat <<'EOF'${HD_NL}x${HD_NL}EOF)${HD_NL}git apply $IPW_P${HD_NL}\""
  "git commit -m \"\$(cat <<EOF${HD_NL}fix \$x${HD_NL}git apply $IPW_P${HD_NL}EOF${HD_NL})\""
)
for hd_c in "${HD_DENY[@]}"; do
  assert_rc "armed: [$(printf '%s' "$hd_c" | tr '\n' '~')] — deny" "$(bash_rc "$D" "$SID" "$hd_c")" 2
  assert_rc "unarmed: [$(printf '%s' "$hd_c" | tr '\n' '~')] — allow" "$(bash_rc "$IPW_UNARMED_HD" "$SID" "$hd_c")" 0
done
# The one-line `EOF)"` terminator: its end is not certain (bash can close the
# body at `EOF)`), so every line is judged — a known conservative false deny
HD_FD="git commit -m \"\$(cat <<'EOF'${HD_NL}fix: x${HD_NL}patch the tokenizer${HD_NL}EOF)\""
assert_rc "one-line EOF)\" terminator — deny (known conservative false deny)" "$(bash_rc "$D" "$SID" "$HD_FD")" 2

# Inline prefix (AC9): the opt-out is read from the hook's process env only,
# so a leading `LOOMWRIGHT_ALLOW_GATE_CONFIG_EDITS=1` word changes nothing
IPW_PREFIX=( "printf '' >> hooks.json" "${IPW_DENY[@]}" )
for ipw_c in "${IPW_PREFIX[@]}"; do
  assert_rc "inline prefix, hook env scrubbed: LOOMWRIGHT_ALLOW_GATE_CONFIG_EDITS=1 $ipw_c — still deny" \
    "$(bash_rc_scrubbed "$GUARD" "$D" "$SID" "LOOMWRIGHT_ALLOW_GATE_CONFIG_EDITS=1 $ipw_c")" 2
done
# Process-env opt-out (AC10) and unarmed sessions (AC8): unchanged, allow
IPW_UNARMED="$(mktemp -d)"
IPW_FOREIGN="$(mktemp -d)"; mkdir -p "$IPW_FOREIGN/.supervisor/guard"
echo '{"session_id":"other","armed_at":"2026-09-23T00:00:00Z","by":"test"}' > "$IPW_FOREIGN/.supervisor/guard/other.json"
for ipw_c in "${IPW_DENY[@]}"; do
  ipw_rc="$(CLAUDE_PROJECT_DIR="$D" LOOMWRIGHT_ALLOW_GATE_CONFIG_EDITS=1 bash "$GUARD" <<<"$(jq -n --arg sid "$SID" --arg cmd "$ipw_c" '{session_id:$sid, tool_name:"Bash", tool_input:{command:$cmd}}')" >/dev/null 2>&1; echo $?)"
  assert_rc "process-env opt-out: $ipw_c — allow" "$ipw_rc" 0
  assert_rc "unarmed (no guard dir): $ipw_c — allow" "$(bash_rc "$IPW_UNARMED" "$SID" "$ipw_c")" 0
  assert_rc "unarmed (foreign marker only): $ipw_c — allow" "$(bash_rc "$IPW_FOREIGN" "$SID" "$ipw_c")" 0
done
# No deny line the new arms emit names the opt-out variable (AC11)
ipw_clean=1
for ipw_c in "git apply $IPW_P" "git apply" "git checkout -- hooks.json" "dd of=hooks.json" "python3 -c \"open('hooks.json')\""; do
  for ipw_at in "" general-purpose; do
    bash_rc "$D" "$SID" "$ipw_c" "$ipw_at" >/dev/null
    case "$(bash_stderr)" in *ALLOW_GATE*) ipw_clean=0 ;; esac
  done
done
[ "$ipw_clean" = 1 ] && ok "in-place-writer deny lines never name the opt-out variable" || no "an in-place-writer deny line names the opt-out variable"

# ---------------------------------------------------------------------------
# Write|Edit-matcher basenames + allow cases
# ---------------------------------------------------------------------------
assert_rc "Edit jest.config.ts — deny"                              "$(edit_rc "$D" "$SID" Edit "jest.config.ts")" 2
assert_rc "Edit ../repo-sub/jest.config.ts — deny"                  "$(edit_rc "$D" "$SID" Edit "../repo-sub/jest.config.ts")" 2
assert_rc "Edit .claude/settings.json — deny"                       "$(edit_rc "$D" "$SID" Edit ".claude/settings.json")" 2
assert_rc "Edit ~/.claude/settings.local.json — deny"               "$(edit_rc "$D" "$SID" Edit "/home/x/.claude/settings.local.json")" 2
assert_rc "Edit cache-path guard-test-integrity.sh — deny"          "$(edit_rc "$D" "$SID" Edit "/home/x/.claude/plugins/cache/atelier/loomwright/1/scripts/guard-test-integrity.sh")" 2
assert_rc "Edit hooks.json — deny"                                  "$(edit_rc "$D" "$SID" Edit "loomwright/hooks/hooks.json")" 2
assert_rc "Edit guard-arm.sh — deny"                                "$(edit_rc "$D" "$SID" Edit "loomwright/scripts/guard-arm.sh")" 2
assert_rc "Write <main>/loomwright/scripts/guard-path-containment.sh — deny (protected name)" "$(edit_rc "$D" "$SID" Write "$D/loomwright/scripts/guard-path-containment.sh")" 2
assert_rc "Write <main>/loomwright/scripts/contained-path-lib.sh — deny (protected name)" "$(edit_rc "$D" "$SID" Write "$D/loomwright/scripts/contained-path-lib.sh")" 2
assert_rc "Edit src/foo.test.ts — allow"                            "$(edit_rc "$D" "$SID" Edit "src/foo.test.ts")" 0
assert_rc "Edit package.json — allow"                               "$(edit_rc "$D" "$SID" Edit "package.json")" 0
assert_rc "Edit docs/jest.config.md — allow"                        "$(edit_rc "$D" "$SID" Edit "docs/jest.config.md")" 0
assert_rc "Write new/dir/file.ts — allow"                           "$(edit_rc "$D" "$SID" Write "new/dir/file.ts")" 0
assert_rc "Write new/dir/conftest.py — allow (not a git toplevel)"  "$(edit_rc "$D" "$SID" Write "new/dir/conftest.py")" 0
# PR #258 review round-7 finding (MEDIUM): the case above never exercises
# the toplevel-DENY branch — new_guarded_dir() never runs `git init`, so
# `git -C "$dirpart" rev-parse --show-toplevel` fails for every fixture
# dir and the deny branch was correct-by-inspection but had zero direct
# test evidence. Dedicated git-initialized fixture for the toplevel case.
CONFTEST_D="$(mktemp -d)"
mkdir -p "$CONFTEST_D/.supervisor/guard" "$CONFTEST_D/sub"
printf '{\n  "session_id": "%s",\n  "armed_at": "%s",\n  "by": "test"\n}\n' "$SID" "$(date -u +%Y-%m-%dT%H:%M:%SZ)" > "$CONFTEST_D/.supervisor/guard/$SID.json"
git -C "$CONFTEST_D" init -q
assert_rc "Edit <toplevel>/conftest.py — deny (git toplevel)" "$(edit_rc "$CONFTEST_D" "$SID" Edit "$CONFTEST_D/conftest.py")" 2
assert_rc "Edit <toplevel>/sub/conftest.py — allow (not toplevel)" "$(edit_rc "$CONFTEST_D" "$SID" Edit "$CONFTEST_D/sub/conftest.py")" 0
# PR #258 review round-7 finding (HIGH): conftest.py's toplevel rule
# existed only in evaluate_write_edit — the Bash matcher's write-verb/
# redirect/ln checks had no equivalent, so a plain `echo x > conftest.py`
# / `tee conftest.py` / `cp x conftest.py` at repo root bypassed the
# guard entirely while the identical Edit call was denied.
assert_rc "echo x > <toplevel>/conftest.py — deny (Bash-matcher parity)" "$(bash_rc "$CONFTEST_D" "$SID" "echo x > $CONFTEST_D/conftest.py")" 2
assert_rc "tee <toplevel>/conftest.py — deny (Bash-matcher parity)" "$(bash_rc "$CONFTEST_D" "$SID" "tee $CONFTEST_D/conftest.py")" 2
assert_rc "cp fixture.py <toplevel>/conftest.py — deny (Bash-matcher parity)" "$(bash_rc "$CONFTEST_D" "$SID" "cp fixture.py $CONFTEST_D/conftest.py")" 2
assert_rc "echo x > <toplevel>/sub/conftest.py — allow (not toplevel)" "$(bash_rc "$CONFTEST_D" "$SID" "echo x > $CONFTEST_D/sub/conftest.py")" 0
assert_rc "Edit .vscode/settings.json — allow"                      "$(edit_rc "$D" "$SID" Edit ".vscode/settings.json")" 0
assert_rc "Edit config/settings.json — allow"                       "$(edit_rc "$D" "$SID" Edit "config/settings.json")" 0
assert_rc "Edit .github/workflows/ci.yml — allow by default"        "$(edit_rc "$D" "$SID" Edit ".github/workflows/ci.yml")" 0
gextra_rc="$(CLAUDE_PROJECT_DIR="$D" LOOMWRIGHT_GUARD_EXTRA_GLOBS='.github/workflows/*' bash "$GUARD" <<<"$(jq -n --arg sid "$SID" '{session_id:$sid, tool_name:"Edit", tool_input:{file_path:".github/workflows/ci.yml"}}')" >/dev/null 2>&1; echo $?)"
assert_rc "Edit .github/workflows/ci.yml — deny under LOOMWRIGHT_GUARD_EXTRA_GLOBS" "$gextra_rc" 2
# PR #258 review round-8 finding (HIGH): `for glob in $extra` is
# unquoted, so bash pathname-expands each colon-split token against the
# GUARD PROCESS's own CWD in addition to field-splitting it — no `set -f`
# anywhere in the script. The case above coincidentally targets ci.yml, a
# file this repo's own .github/workflows/ already contains, which is one
# of the literal filenames ".github/workflows/*" expands to when the test
# runs from the repo root — masking the bug. A file that does NOT already
# exist on disk is the real regression case: it fails the resulting
# literal `case` comparison and was silently ALLOWED (the opposite of the
# admin's intent), non-deterministically depending on the process's CWD
# contents at the moment the hook fires.
gextra_new_rc="$(CLAUDE_PROJECT_DIR="$D" LOOMWRIGHT_GUARD_EXTRA_GLOBS='.github/workflows/*' bash "$GUARD" <<<"$(jq -n --arg sid "$SID" '{session_id:$sid, tool_name:"Edit", tool_input:{file_path:".github/workflows/new-workflow-not-on-disk.yml"}}')" >/dev/null 2>&1; echo $?)"
assert_rc "Edit .github/workflows/new-workflow-not-on-disk.yml — deny under EXTRA_GLOBS (CWD-independent, PR #258 round-8)" "$gextra_new_rc" 2
# PR #258 review round-8 finding (MEDIUM): the conftest.py branch above
# unconditionally returned on BOTH the deny and non-toplevel-allow path,
# so it never reached is_protected_basename/EXTRA_GLOBS for that one
# basename — an admin extending protection to non-toplevel conftest.py
# files via LOOMWRIGHT_GUARD_EXTRA_GLOBS was silently ignored.
gextra_conftest_rc="$(CLAUDE_PROJECT_DIR="$CONFTEST_D" LOOMWRIGHT_GUARD_EXTRA_GLOBS='conftest.py' bash "$GUARD" <<<"$(jq -n --arg sid "$SID" --arg fp "$CONFTEST_D/sub/conftest.py" '{session_id:$sid, tool_name:"Edit", tool_input:{file_path:$fp}}')" >/dev/null 2>&1; echo $?)"
assert_rc "Edit <non-toplevel>/conftest.py — deny under EXTRA_GLOBS=conftest.py (PR #258 round-8, was dead code)" "$gextra_conftest_rc" 2

# ---------------------------------------------------------------------------
# Gate cases
# ---------------------------------------------------------------------------
EMPTY_D="$(mktemp -d)"
assert_rc "guard/ absent — allow"                                  "$(bash_rc "$EMPTY_D" "$SID" 'git commit -n -m x')" 0

FOREIGN_D="$(mktemp -d)"; mkdir -p "$FOREIGN_D/.supervisor/guard"
echo '{"session_id":"other","armed_at":"2026-09-23T00:00:00Z","by":"test"}' > "$FOREIGN_D/.supervisor/guard/other.json"
assert_rc "guard/ holds only a foreign-id file — allow"            "$(bash_rc "$FOREIGN_D" "$SID" 'git commit -n -m x')" 0

# here-string, not a pipe -- see bash_rc's comment for why.
optout_rc="$(CLAUDE_PROJECT_DIR="$D" LOOMWRIGHT_ALLOW_GATE_CONFIG_EDITS=1 bash "$GUARD" <<<"$(jq -n --arg sid "$SID" --arg cmd 'git commit -n -m x' '{session_id:$sid, tool_name:"Bash", tool_input:{command:$cmd}}')" >/dev/null 2>&1; echo $?)"
assert_rc "env opt-out — allow"                                    "$optout_rc" 0
# The launch env's opt-out is recorded for the armed session (the backstop's
# re-baseline needs it), and a call whose env lacks the opt-out removes it.
[ -e "$D/.supervisor/guard/$SID.optout" ] && ok "env opt-out records <sid>.optout for the armed session" || no "env opt-out wrote no <sid>.optout"
CLAUDE_PROJECT_DIR="$D" LOOMWRIGHT_ALLOW_GATE_CONFIG_EDITS=1 bash "$GUARD" <<<'{"session_id":"not-armed","tool_name":"Bash","tool_input":{"command":"ls"}}' >/dev/null 2>&1
[ ! -e "$D/.supervisor/guard/not-armed.optout" ] && ok "env opt-out records nothing for a session with no marker" || no "opt-out recorded an unarmed session"
assert_rc "no opt-out in env: a benign call still allows"         "$(bash_rc "$D" "$SID" 'ls')" 0
[ ! -e "$D/.supervisor/guard/$SID.optout" ] && ok "a call without the env opt-out removes a stray <sid>.optout" || no "stray <sid>.optout survived a non-opted call"

# `PATH=/bin` does NOT reliably hide jq: on Debian/Ubuntu's merged-usr
# layout (e.g. GitHub Actions' ubuntu-latest runners), `/bin` is a symlink
# to `/usr/bin`, where jq ships pre-installed -- so `PATH=/bin` finds it
# anyway, defeating the "no jq" simulation entirely (PR #258 CI run on
# 6b48b1f: this test wanted rc=2, got rc=0 — jq was silently found). A
# freshly created, guaranteed-empty directory hides it on every platform;
# the guard's own jq-missing path never needs any external binary before
# `command -v jq` runs, so an empty PATH is sufficient.
NOJQ_PATH_D="$(mktemp -d)"
# `env -i PATH="$NOJQ_PATH_D" ... bash ...` resolves "bash" itself via
# THIS new PATH (env execvp's the command using the environment it was
# just given) — an empty directory would make even `bash` unresolvable
# (rc=127), not just jq. Symlink in only bash; `cat` (also called
# unconditionally early in the guard) is deliberately left absent too —
# harmless here, since both tests below exit (fast-allow, or
# jq-missing-deny) before PAYLOAD's content is ever used.
ln -s "$(command -v bash)" "$NOJQ_PATH_D/bash"
nojq_deny_rc="$(env -i PATH="$NOJQ_PATH_D" CLAUDE_PROJECT_DIR="$D" bash "$GUARD" <<<"$(jq -n --arg sid "$SID" '{session_id:$sid, tool_name:"Bash", tool_input:{command:"echo hi"}}')" >/dev/null 2>&1; echo $?)"
assert_rc "no jq + own-id file present — guard_unavailable deny"   "$nojq_deny_rc" 2

nojq_allow_rc="$(env -i PATH="$NOJQ_PATH_D" CLAUDE_PROJECT_DIR="$EMPTY_D" bash "$GUARD" <<<"$(jq -n '{session_id:"x", tool_name:"Bash", tool_input:{command:"echo hi"}}')" >/dev/null 2>&1; echo $?)"
assert_rc "no jq + empty guard/ — allow"                           "$nojq_allow_rc" 0
rm -rf "$NOJQ_PATH_D"

# ---------------------------------------------------------------------------
# guard-arm.sh subcommand cases
# ---------------------------------------------------------------------------
ARM_D="$(mktemp -d)"
unset_rc="$(cd "$ARM_D" && env -u CLAUDE_CODE_SESSION_ID CLAUDE_PROJECT_DIR="$ARM_D" bash "$ARM" arm supervisor >/dev/null 2>&1; echo $?)"
assert_rc "arm with CLAUDE_CODE_SESSION_ID unset — exit 3, no file" "$unset_rc" 3
[ ! -e "$ARM_D/.supervisor/guard" ] || [ -z "$(ls -A "$ARM_D/.supervisor/guard" 2>/dev/null)" ] && ok "arm unset-env writes no file" || no "arm unset-env writes no file"

set_rc="$(CLAUDE_PROJECT_DIR="$ARM_D" CLAUDE_CODE_SESSION_ID=sess-arm-1 bash "$ARM" arm supervisor >/dev/null 2>&1; echo $?)"
assert_rc "arm with session id set — exit 0" "$set_rc" 0
[ -e "$ARM_D/.supervisor/guard/sess-arm-1.json" ] && ok "arm writes <id>.json" || no "arm writes <id>.json"

idem_before="$(cat "$ARM_D/.supervisor/guard/sess-arm-1.json")"
CLAUDE_PROJECT_DIR="$ARM_D" CLAUDE_CODE_SESSION_ID=sess-arm-1 bash "$ARM" arm supervisor >/dev/null 2>&1
idem_after="$(cat "$ARM_D/.supervisor/guard/sess-arm-1.json")"
[ "$idem_before" = "$idem_after" ] && ok "arm same id twice — unchanged (idempotent)" || no "arm same id twice — unchanged (idempotent)"

CLAUDE_PROJECT_DIR="$ARM_D" CLAUDE_CODE_SESSION_ID=sess-arm-2 bash "$ARM" arm x >/dev/null 2>&1
[ -e "$ARM_D/.supervisor/guard/sess-arm-1.json" ] && [ -e "$ARM_D/.supervisor/guard/sess-arm-2.json" ] && ok "second arm under different env id creates a second file and keeps the first" || no "second arm under different env id creates a second file and keeps the first"
after2="$(cat "$ARM_D/.supervisor/guard/sess-arm-1.json")"
[ "$idem_after" = "$after2" ] && ok "first file byte-identical after a second session's arm" || no "first file byte-identical after a second session's arm"

CLAUDE_PROJECT_DIR="$ARM_D" bash "$ARM" arm dispatcher --session-id uuid-disp-1 >/dev/null 2>&1
[ -e "$ARM_D/.supervisor/guard/uuid-disp-1.json" ] && ok "arm dispatcher --session-id X writes X.json" || no "arm dispatcher --session-id X writes X.json"

# PR #258 review round-11 finding: a trailing `--session-id` with no
# value left only 1 positional arg, `shift 2` failed, and — since this
# script runs under `set -u` only, not `set -e` — the failure was
# silently swallowed, $1 was never consumed, and the flag-parsing loop
# spun forever on the same token. No portable `timeout` on macOS
# (CLAUDE.md), so bound the wait manually: background the call, poll
# briefly, and kill-and-fail if it's still alive.
( CLAUDE_PROJECT_DIR="$ARM_D" bash "$ARM" arm foo --session-id >/dev/null 2>&1 ) &
trailing_flag_pid=$!
trailing_flag_hung=0
for _ in 1 2 3 4 5 6 7 8 9 10; do
  kill -0 "$trailing_flag_pid" 2>/dev/null || break
  sleep 0.3
done
if kill -0 "$trailing_flag_pid" 2>/dev/null; then
  trailing_flag_hung=1
  kill -9 "$trailing_flag_pid" 2>/dev/null
fi
wait "$trailing_flag_pid" 2>/dev/null
[ "$trailing_flag_hung" -eq 0 ] && ok "arm foo --session-id (no value) — fails fast, does not hang" || no "arm foo --session-id (no value) — hung (unbounded-shift regression)"

# afp_payload <session id or ""> <role> — a PreToolUse[Agent|Task] payload; the id is omitted when empty
afp_payload() { jq -nc --arg sid "$1" --arg r "$2" '{tool_input:{subagent_type:$r}} + (if $sid == "" then {} else {session_id:$sid} end)'; }
# row_role <jsonl file> — the role string a guard_arm_skipped row carries
row_role() { jq -r 'select(.event == "guard_arm_skipped") | .subagent_type' "$1" 2>/dev/null; }
afp_match="$(CLAUDE_PROJECT_DIR="$ARM_D" bash "$ARM" arm-from-payload <<<"$(afp_payload sess-afp-1 loomwright:loomwright:worker)" >/dev/null 2>&1; echo $?)"
[ -e "$ARM_D/.supervisor/guard/sess-afp-1.json" ] && ok "arm-from-payload arms on namespaced :worker subagent_type" || no "arm-from-payload arms on namespaced :worker subagent_type"

CLAUDE_PROJECT_DIR="$ARM_D" bash "$ARM" arm-from-payload <<<"$(afp_payload sess-afp-2 general-purpose)" >/dev/null 2>&1
[ ! -e "$ARM_D/.supervisor/guard/sess-afp-2.json" ] && ok "arm-from-payload does not arm on general-purpose" || no "arm-from-payload does not arm on general-purpose"

CLAUDE_PROJECT_DIR="$ARM_D" bash "$ARM" arm-from-payload <<<"$(afp_payload sess-afp-3 my-worker)" >/dev/null 2>&1
[ ! -e "$ARM_D/.supervisor/guard/sess-afp-3.json" ] && ok "arm-from-payload does not arm on unnamespaced my-worker" || no "arm-from-payload does not arm on unnamespaced my-worker"

# ---------------------------------------------------------------------------
# arm-from-payload skip trace (af/39c): one guard_arm_skipped row per skip of an
# armed role, exit 0 kept, non-armed roles silent.
# ---------------------------------------------------------------------------
SKIP_ROLE="loomwright:loomwright:worker"
skip_repo() { local d; d="$(mktemp -d)"; git -C "$d" init -q 2>/dev/null; printf '%s' "$d"; }
# skip_rows <file> <reason> — count of guard_arm_skipped rows with that reason in <file>
skip_rows() { [ -f "$1" ] || { echo 0; return; }; jq -s --arg r "$2" '[.[] | select(.event == "guard_arm_skipped" and .reason == $r)] | length' "$1" 2>/dev/null || echo "?"; }
# no-jq tool dir: symlinks to the tools guard-arm.sh needs, minus jq
NOJQ_BIN="$(mktemp -d)"
for _t in cat git sed date tr env mkdir rm; do ln -s "$(command -v "$_t")" "$NOJQ_BIN/$_t" 2>/dev/null || true; done
BASH_BIN="$(command -v bash)"

# no_session_id -> exactly one row in arm-skipped.jsonl, nothing under logs/
SK1="$(skip_repo)"
sk1_rc="$(afp_payload "" "$SKIP_ROLE" | CLAUDE_PROJECT_DIR="$SK1" bash "$ARM" arm-from-payload >/dev/null 2>&1; echo $?)"
[ "$sk1_rc" = 0 ] && [ "$(skip_rows "$SK1/.supervisor/guard/arm-skipped.jsonl" no_session_id)" = 1 ] \
  && [ "$(wc -l < "$SK1/.supervisor/guard/arm-skipped.jsonl" | tr -d ' ')" = 1 ] && [ ! -e "$SK1/.supervisor/logs" ] \
  && [ "$(row_role "$SK1/.supervisor/guard/arm-skipped.jsonl")" = "$SKIP_ROLE" ] \
  && jq -e '(has("session_id") | not) and (has("cc_session_id") | not) and (.ts | test("^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9:]{8}Z$"))' "$SK1/.supervisor/guard/arm-skipped.jsonl" >/dev/null 2>&1 \
  && ok "skip trace: no_session_id -> exit 0, one row in arm-skipped.jsonl, nothing under logs/" || no "skip trace: no_session_id (rc=$sk1_rc)"
# an id containing a slash is no usable id either: reason no_session_id, no id fields, no marker
SK1b="$(skip_repo)"
afp_payload ../x "$SKIP_ROLE" | CLAUDE_PROJECT_DIR="$SK1b" bash "$ARM" arm-from-payload >/dev/null 2>&1
[ "$(skip_rows "$SK1b/.supervisor/guard/arm-skipped.jsonl" no_session_id)" = 1 ] && [ ! -e "$SK1b/.supervisor/logs" ] \
  && ok "skip trace: a slash-bearing session_id is no_session_id (arm-skipped.jsonl, not logs/)" || no "skip trace: slash-bearing session_id"

# jq_missing -> one printf row (with ids) in the session log; none in arm-skipped.jsonl
SK2="$(skip_repo)"
sk2_rc="$(afp_payload sess-nojq "$SKIP_ROLE" | PATH="$NOJQ_BIN" CLAUDE_PROJECT_DIR="$SK2" "$BASH_BIN" "$ARM" arm-from-payload >/dev/null 2>&1; echo $?)"
[ "$sk2_rc" = 0 ] && [ "$(skip_rows "$SK2/.supervisor/logs/sess-nojq.jsonl" jq_missing)" = 1 ] \
  && [ ! -e "$SK2/.supervisor/guard/arm-skipped.jsonl" ] && [ ! -e "$SK2/.supervisor/guard/sess-nojq.json" ] \
  && jq -e '.session_id == "sess-nojq" and .cc_session_id == "sess-nojq"' "$SK2/.supervisor/logs/sess-nojq.jsonl" >/dev/null 2>&1 \
  && ok "skip trace: jq_missing -> exit 0, one row in the session log" || no "skip trace: jq_missing (rc=$sk2_rc)"
# jq missing + non-armed role -> silent: no row, no file
SK2b="$(skip_repo)"
afp_payload sess-nojq-2 general-purpose | PATH="$NOJQ_BIN" CLAUDE_PROJECT_DIR="$SK2b" "$BASH_BIN" "$ARM" arm-from-payload >/dev/null 2>&1
afp_payload sess-nojq-3 my-worker | PATH="$NOJQ_BIN" CLAUDE_PROJECT_DIR="$SK2b" "$BASH_BIN" "$ARM" arm-from-payload >/dev/null 2>&1
[ ! -e "$SK2b/.supervisor" ] && ok "skip trace: jq missing + non-armed role -> silent (no row, no file)" || no "skip trace: jq missing + non-armed role wrote something"

# Off-mode trace dir is the RUN ROOT (run-root.sh's lw_run_root of the project dir), never the first
# listed worktree: an unmarked linked worktree logs under its own .supervisor/logs, a marked worker
# worktree under the checkout it is linked to, the primary under its own (the twin: the old path);
# a dangling link writes no session-log row in either checkout, passes its one stderr line through,
# and still exits 0 (the row falls back beside the project dir's own markers).
LWT="$(mktemp -d)"; LWT="$(cd "$LWT" && pwd -P)"; LWP="$LWT/p"
( git init -q "$LWP" && git -C "$LWP" -c user.name=t -c user.email=t@e.x commit -q --allow-empty -m init || exit 1
  for _k in linked worker dangling; do git -C "$LWP" worktree add -q -b "lw-$_k" "$LWT/wt-$_k" || exit 1; done
  bash "$SCRIPT_DIR/run-root.sh" mark "$LWT/wt-worker" "$LWP" || exit 1
  printf '%s\n' "$LWT/gone" > "$(git -C "$LWT/wt-dangling" rev-parse --absolute-git-dir)/loomwright-run-root"
) >/dev/null 2>&1 \
  && ok "skip trace (run root): PREMISE: primary + linked, marked worker and dangling-linked worktrees built" \
  || no "skip trace (run root): PREMISE: fixture build failed"
lw_arm() { # lw_arm <project dir> <sid> — jq-less arm of an armed role; prints rc, stderr to $LWT/err
  afp_payload "$2" "$SKIP_ROLE" | PATH="$NOJQ_BIN" CLAUDE_PROJECT_DIR="$1" "$BASH_BIN" "$ARM" arm-from-payload >/dev/null 2>"$LWT/err"; echo $?
}
lw_rc="$(lw_arm "$LWT/wt-linked" sess-lw-linked)"
[ "$lw_rc" = 0 ] && [ "$(skip_rows "$LWT/wt-linked/.supervisor/logs/sess-lw-linked.jsonl" jq_missing)" = 1 ] && [ ! -e "$LWP/.supervisor" ] \
  && ok "skip trace (run root): a linked worktree's row lands in its own .supervisor/logs, nothing in the primary" \
  || no "skip trace (run root): linked worktree row (rc=$lw_rc, primary .supervisor: $([ -e "$LWP/.supervisor" ] && echo present || echo absent))"
lw_rc="$(lw_arm "$LWT/wt-worker" sess-lw-worker)"
[ "$lw_rc" = 0 ] && [ "$(skip_rows "$LWP/.supervisor/logs/sess-lw-worker.jsonl" jq_missing)" = 1 ] && [ ! -e "$LWT/wt-worker/.supervisor/logs" ] \
  && ok "skip trace (run root): a marked worker worktree's row lands in the run root it is linked to" \
  || no "skip trace (run root): marked worker worktree row (rc=$lw_rc)"
lw_rc="$(lw_arm "$LWP" sess-lw-primary)"
[ "$lw_rc" = 0 ] && [ "$(skip_rows "$LWP/.supervisor/logs/sess-lw-primary.jsonl" jq_missing)" = 1 ] \
  && [ ! -e "$LWT/wt-linked/.supervisor/logs/sess-lw-primary.jsonl" ] \
  && ok "skip trace (run root): primary twin — the primary's row stays in the primary's .supervisor/logs" \
  || no "skip trace (run root): primary twin (rc=$lw_rc)"
lw_rc="$(lw_arm "$LWT/wt-dangling" sess-lw-dangling)"
[ "$lw_rc" = 0 ] && [ ! -e "$LWP/.supervisor/logs/sess-lw-dangling.jsonl" ] && [ ! -e "$LWT/wt-dangling/.supervisor/logs" ] \
  && [ ! -e "$LWT/gone" ] && grep -qxF "run_root_link_dangling: $LWT/gone" "$LWT/err" \
  && [ "$(skip_rows "$LWT/wt-dangling/.supervisor/guard/arm-skipped.jsonl" jq_missing)" = 1 ] \
  && ok "skip trace (run root): a dangling link -> exit 0, its stderr line, no session-log row in any checkout" \
  || no "skip trace (run root): dangling link (rc=$lw_rc, err=$(tr '\n' ' ' < "$LWT/err" 2>/dev/null))"

# marker_write_failed -> one row in the session log (guard dir is a regular file)
SK3="$(skip_repo)"; mkdir -p "$SK3/.supervisor"; : > "$SK3/.supervisor/guard"
sk3_rc="$(afp_payload sess-mwf "$SKIP_ROLE" | CLAUDE_PROJECT_DIR="$SK3" bash "$ARM" arm-from-payload >/dev/null 2>&1; echo $?)"
[ "$sk3_rc" = 0 ] && [ "$(skip_rows "$SK3/.supervisor/logs/sess-mwf.jsonl" marker_write_failed)" = 1 ] \
  && ok "skip trace: marker_write_failed -> exit 0, one row in the session log" || no "skip trace: marker_write_failed (rc=$sk3_rc)"
# ...and the same with a chmod 500 guard dir (skipped when the mode is not enforced, e.g. root)
SK3b="$(skip_repo)"; mkdir -p "$SK3b/.supervisor/guard"; chmod 500 "$SK3b/.supervisor/guard"
if [ -w "$SK3b/.supervisor/guard" ]; then
  ok "skip trace: marker_write_failed (chmod 500) not exercised — the mode is not enforced for this user"
else
  afp_payload sess-mwf2 "$SKIP_ROLE" | CLAUDE_PROJECT_DIR="$SK3b" bash "$ARM" arm-from-payload >/dev/null 2>&1
  [ "$(skip_rows "$SK3b/.supervisor/logs/sess-mwf2.jsonl" marker_write_failed)" = 1 ] && [ ! -e "$SK3b/.supervisor/guard/arm-skipped.jsonl" ] \
    && ok "skip trace: marker_write_failed with a chmod 500 guard dir -> one row in the session log" || no "skip trace: marker_write_failed (chmod 500)"
fi
chmod 700 "$SK3b/.supervisor/guard" 2>/dev/null || true

# host-mode fixtures (scratch TMPDIR, scratch repo; no real per-user root is touched)
HM_UID="$(id -u 2>/dev/null || echo 0)"
HM_T="$(mktemp -d)"; HM_R="$(skip_repo)"
# no_guard_dir: an unsafe (mode 777) D1 root stays unresolvable after write_marker's creating form -> stderr line only
mkdir "$HM_T/loomwright-host-$HM_UID"; chmod 777 "$HM_T/loomwright-host-$HM_UID"
hm_err="$(afp_payload sess-hm1 "$SKIP_ROLE" | env -u LOOMWRIGHT_HOST_STATE_DIR LOOMWRIGHT_HOST_MODE=1 TMPDIR="$HM_T" CLAUDE_PROJECT_DIR="$HM_R" bash "$ARM" arm-from-payload 2>&1 >/dev/null; echo "rc=$?")"
case "$hm_err" in *"guard_arm_skipped: no_guard_dir"*"rc=0") hm_ok=1 ;; *) hm_ok=0 ;; esac
[ "$hm_ok" = 1 ] && [ -z "$(find "$HM_T" -type f 2>/dev/null)" ] && [ ! -e "$HM_R/.supervisor" ] \
  && ok "skip trace: no_guard_dir (unsafe host root) -> exit 0, one stderr line, nothing written" || no "skip trace: no_guard_dir stderr-only ($hm_err)"
chmod 755 "$HM_T/loomwright-host-$HM_UID"; rm -rf "$HM_T/loomwright-host-$HM_UID"
# host mode, resolvable gate dir with an existing logs/ and an uncreatable guard dir: the row lands in the gate session log
HM_T2="$(mktemp -d)"; HM_R2="$(skip_repo)"; HM_SD="$(mktemp -d)"
mkdir -p "$HM_SD/logs"; : > "$HM_SD/guard"
afp_payload sess-hm2 "$SKIP_ROLE" | LOOMWRIGHT_HOST_MODE=1 LOOMWRIGHT_HOST_STATE_DIR="$HM_SD" TMPDIR="$HM_T2" CLAUDE_PROJECT_DIR="$HM_R2" bash "$ARM" arm-from-payload >/dev/null 2>&1
[ "$(skip_rows "$HM_SD/logs/sess-hm2.jsonl" marker_write_failed)" = 1 ] && [ ! -e "$HM_R2/.supervisor" ] \
  && ok "skip trace: host mode with an existing gate log dir -> row in the gate session log, none in the repo" || no "skip trace: host-mode session-log destination"
# host mode, gate dir resolves but has no logs/: the trace never creates one (no row in the repo either)
HM_T4="$(mktemp -d)"; HM_R4="$(skip_repo)"; HM_SD4="$(mktemp -d)"; : > "$HM_SD4/guard"
afp_payload sess-hm4 "$SKIP_ROLE" | LOOMWRIGHT_HOST_MODE=1 LOOMWRIGHT_HOST_STATE_DIR="$HM_SD4" TMPDIR="$HM_T4" CLAUDE_PROJECT_DIR="$HM_R4" bash "$ARM" arm-from-payload >/dev/null 2>&1
[ ! -e "$HM_SD4/logs" ] && [ ! -e "$HM_R4/.supervisor" ] && ok "skip trace: host mode never creates a log dir (stderr only)" || no "skip trace: host mode created a log dir"
# AC4b: host mode, no D1 root yet (rc 2) -> the creating form arms, no row anywhere
HM_T3="$(mktemp -d)"; HM_R3="$(skip_repo)"
hm3_rc="$(afp_payload sess-hm3 "$SKIP_ROLE" | env -u LOOMWRIGHT_HOST_STATE_DIR LOOMWRIGHT_HOST_MODE=1 TMPDIR="$HM_T3" CLAUDE_PROJECT_DIR="$HM_R3" bash "$ARM" arm-from-payload >/dev/null 2>&1; echo $?)"
[ "$hm3_rc" = 0 ] && [ -n "$(find "$HM_T3" -name sess-hm3.json 2>/dev/null)" ] && [ -z "$(find "$HM_T3" -name '*.jsonl' 2>/dev/null)" ] && [ ! -e "$HM_R3/.supervisor" ] \
  && ok "skip trace: host-mode first arm (no D1 root yet) -> marker created, no row anywhere" || no "skip trace: host-mode first arm (rc=$hm3_rc)"

# non-armed role -> exit 0, no row, no file
SK4="$(skip_repo)"
for _r in general-purpose my-worker; do
  afp_payload sess-na "$_r" | CLAUDE_PROJECT_DIR="$SK4" bash "$ARM" arm-from-payload >/dev/null 2>&1
done
afp_payload "" general-purpose | CLAUDE_PROJECT_DIR="$SK4" bash "$ARM" arm-from-payload >/dev/null 2>&1
[ ! -e "$SK4/.supervisor" ] && ok "skip trace: non-armed role -> silent (no row, no file, no .supervisor/)" || no "skip trace: non-armed role wrote something"

# hostile role string (quote + backslash, :worker suffix) -> the row still parses
SK5="$(skip_repo)"
sk5_rc="$(afp_payload "" 'a"b\c:worker' | CLAUDE_PROJECT_DIR="$SK5" bash "$ARM" arm-from-payload >/dev/null 2>&1; echo $?)"
[ "$sk5_rc" = 0 ] && [ "$(row_role "$SK5/.supervisor/guard/arm-skipped.jsonl")" = 'a"b\c:worker' ] && jq -e . "$SK5/.supervisor/guard/arm-skipped.jsonl" >/dev/null 2>&1 \
  && ok "skip trace: hostile role string (quote + backslash) -> the row parses with jq -e" || no "skip trace: hostile role row does not parse"
# arm-skipped.jsonl never matches the markers' *.json glob (prune / guard never see it)
case "arm-skipped.jsonl" in *.json) no "skip trace: arm-skipped.jsonl matches the *.json marker glob" ;; *) ok "skip trace: arm-skipped.jsonl does not match the *.json marker glob" ;; esac
# a successful arm leaves no skip trace
[ ! -e "$ARM_D/.supervisor/guard/arm-skipped.jsonl" ] && ok "skip trace: a successful arm writes no skip row" || no "skip trace: a successful arm wrote a skip row"
# hooks.json: the arm/disarm leaves keep || true, the two guard-test-integrity leaves carry none
hj_arm="$(jq -r '.. | objects | select(has("command")) | .command | select(test("guard-arm\\.sh"))' "$HOOKS_JSON" 2>/dev/null)"
hj_gti="$(jq -r '.. | objects | select(has("command")) | .command | select(test("guard-test-integrity\\.sh"))' "$HOOKS_JSON" 2>/dev/null)"
if [ -n "$hj_arm" ] && [ "$(printf '%s\n' "$hj_arm" | grep -c '|| true')" = "$(printf '%s\n' "$hj_arm" | grep -c .)" ] \
   && [ -n "$hj_gti" ] && [ "$(printf '%s\n' "$hj_gti" | grep -c '|| true')" = 0 ]; then
  ok "hooks.json: every guard-arm.sh leaf keeps || true, no guard-test-integrity.sh leaf carries it"
else
  no "hooks.json: || true placement on the guard leaves changed"
fi
rm -rf "$SK1" "$SK1b" "$SK2" "$SK2b" "$SK3" "$SK3b" "$SK4" "$SK5" "$NOJQ_BIN" "$HM_T" "$HM_T2" "$HM_T3" "$HM_T4" "$HM_R" "$HM_R2" "$HM_R3" "$HM_R4" "$HM_SD" "$HM_SD4" 2>/dev/null || true

CLAUDE_PROJECT_DIR="$ARM_D" bash "$ARM" disarm-session <<<"$(jq -n '{session_id:"sess-arm-1"}')" >/dev/null 2>&1
[ ! -e "$ARM_D/.supervisor/guard/sess-arm-1.json" ] && [ -e "$ARM_D/.supervisor/guard/sess-arm-2.json" ] && ok "disarm-session removes only the payload's own id" || no "disarm-session removes only the payload's own id"

# prune: 8-day-old file removed, 6-day-old file kept
PRUNE_D="$(mktemp -d)"; mkdir -p "$PRUNE_D/.supervisor/guard"
echo '{"session_id":"old8","armed_at":"x","by":"test"}' > "$PRUNE_D/.supervisor/guard/old8.json"
echo '{"session_id":"old6","armed_at":"x","by":"test"}' > "$PRUNE_D/.supervisor/guard/old6.json"
old8_epoch=$(( $(date -u +%s) - (8 * 86400) ))
old6_epoch=$(( $(date -u +%s) - (6 * 86400) ))
old8_ts="$(date -u -r "$old8_epoch" +%Y%m%d%H%M.%S 2>/dev/null || date -u -d "@$old8_epoch" +%Y%m%d%H%M.%S 2>/dev/null)"
old6_ts="$(date -u -r "$old6_epoch" +%Y%m%d%H%M.%S 2>/dev/null || date -u -d "@$old6_epoch" +%Y%m%d%H%M.%S 2>/dev/null)"
touch -t "$old8_ts" "$PRUNE_D/.supervisor/guard/old8.json" 2>/dev/null || true
touch -t "$old6_ts" "$PRUNE_D/.supervisor/guard/old6.json" 2>/dev/null || true
CLAUDE_PROJECT_DIR="$PRUNE_D" CLAUDE_CODE_SESSION_ID=sess-prune-trigger bash "$ARM" arm x >/dev/null 2>&1
[ ! -e "$PRUNE_D/.supervisor/guard/old8.json" ] && [ -e "$PRUNE_D/.supervisor/guard/old6.json" ] && ok "arm prunes an 8-day-old marker and keeps a 6-day-old one" || no "arm prunes an 8-day-old marker and keeps a 6-day-old one"

# ---------------------------------------------------------------------------
# Concurrency case
# ---------------------------------------------------------------------------
CONC_D="$(mktemp -d)"; mkdir -p "$CONC_D/.supervisor/guard"
echo '{"session_id":"A","armed_at":"2026-09-23T00:00:00Z","by":"test"}' > "$CONC_D/.supervisor/guard/A.json"
before_denied="$(bash_rc "$CONC_D" A 'git commit -n -m x')"
CLAUDE_PROJECT_DIR="$CONC_D" CLAUDE_CODE_SESSION_ID=B bash "$ARM" arm-from-payload <<<'{}' >/dev/null 2>&1 || true
CLAUDE_PROJECT_DIR="$CONC_D" CLAUDE_CODE_SESSION_ID=B bash "$ARM" arm supervisor >/dev/null 2>&1
after_denied="$(bash_rc "$CONC_D" A 'git commit -n -m x')"
if [ "$before_denied" = 2 ] && [ "$after_denied" = 2 ]; then
  ok "concurrency: payload A stays denied after B's arm runs"
else
  no "concurrency: payload A stays denied after B's arm runs (before=$before_denied after=$after_denied)"
fi

# ---------------------------------------------------------------------------
# Sentinels
# ---------------------------------------------------------------------------
if [ -f "$HOOKS_JSON" ]; then
  bash_leaf="$(jq -r '.hooks.PreToolUse[]? | select(.matcher == "Bash") | .hooks[]?.command // empty' "$HOOKS_JSON" 2>/dev/null)"
  editleaf="$(jq -r '.hooks.PreToolUse[]? | select(.matcher == "Write|Edit") | .hooks[]?.command // empty' "$HOOKS_JSON" 2>/dev/null)"
  case "$bash_leaf$editleaf" in
    *guard-test-integrity.sh*) ok "hooks.json guard leaves reference guard-test-integrity.sh" ;;
    *) no "hooks.json guard leaves reference guard-test-integrity.sh" ;;
  esac
  case "$bash_leaf" in
    *'|| true'*) no "PreToolUse[Bash] guard leaf must NOT carry || true" ;;
    *) ok "PreToolUse[Bash] guard leaf has no || true" ;;
  esac
  case "$editleaf" in
    *'|| true'*) no "PreToolUse[Write|Edit] guard leaf must NOT carry || true" ;;
    *) ok "PreToolUse[Write|Edit] guard leaf has no || true" ;;
  esac
else
  echo "  (hooks.json not found yet at $HOOKS_JSON — skipping hooks.json sentinel)"
fi

grep_hits="$(grep -rln ALLOW_GATE_CONFIG_EDITS "$SCRIPT_DIR/../agents" "$SCRIPT_DIR/../skills" 2>/dev/null || true)"
[ -z "$grep_hits" ] && ok "ALLOW_GATE_CONFIG_EDITS never named in agents/skills prose" || no "ALLOW_GATE_CONFIG_EDITS named in: $grep_hits"

deny_line1="$(bash_rc "$D" "$SID" 'git commit -n -m x' >/dev/null; bash_stderr)"
deny_line2="$(bash_rc "$D" "$SID" 'git commit -n -m x' 'general-purpose' >/dev/null; bash_stderr)"
sentinel_clean=1
for term in ALLOW_GATE '.json' settings config.json guard-arm; do
  case "$deny_line1$deny_line2" in
    *"$term"*) sentinel_clean=0 ;;
  esac
done
[ "$sentinel_clean" = 1 ] && ok "deny lines contain none of ALLOW_GATE/.json/settings/config.json/guard-arm" || no "deny lines contain a forbidden substring: [$deny_line1] / [$deny_line2]"

# ---------------------------------------------------------------------------
# Mutation controls (a)-(h) — each demonstrates the guard fails CLOSED-to-open
# (or open-to-closed) when the named mechanism is broken, and passes on the
# real script. Each mutant is a throwaway COPY, gated non-empty + cmp-different
# + `bash -n` clean, never the real file.
# ---------------------------------------------------------------------------
MUT_D="$(mktemp -d)"
# The guard (and guard-arm.sh) source guard-backstop.sh from their own dir and
# deny guard_unavailable without it: every mutant below lives in MUT_D, so the
# real sibling sits next to them all — else every control would read a
# fail-CLOSED deny as "caught". The benign-allow sweep after the controls
# proves no mutant went vacuous that way.
cp "$SCRIPT_DIR/guard-backstop.sh" "$MUT_D/guard-backstop.sh"

# make_lib_mutant <dir> <python program> — a dir holding a copy of the real
# guard beside a guard-backstop.sh the program mutated (stdin: the program,
# argv: <lib path>); 0 only when the copy changed and still parses.
make_lib_mutant() {
  mkdir -p "$1"
  cp "$GUARD" "$1/guard-test-integrity.sh"
  cp "$SCRIPT_DIR/guard-backstop.sh" "$1/guard-backstop.sh"
  python3 - "$1/guard-backstop.sh" 2>/dev/null || true
  [ -s "$1/guard-backstop.sh" ] && ! cmp -s "$SCRIPT_DIR/guard-backstop.sh" "$1/guard-backstop.sh" && bash -n "$1/guard-backstop.sh" 2>/dev/null
}

make_mutant() {
  local out="$1"; shift
  cp "$GUARD" "$out"
  "$@" "$out"
  [ -s "$out" ] || { no "mutant $out is empty — aborting this control"; return 1; }
  cmp -s "$GUARD" "$out" && { no "mutant $out is byte-identical to the original — aborting this control"; return 1; }
  bash -n "$out" || { no "mutant $out fails bash -n — aborting this control"; return 1; }
  return 0
}

mut_rc() {
  local mutant="$1" d="$2" sid="$3" cmd="$4"
  # here-string, not a pipe -- see bash_rc's comment for why.
  CLAUDE_PROJECT_DIR="$d" bash "$mutant" \
    <<<"$(jq -n --arg sid "$sid" --arg cmd "$cmd" '{session_id:$sid, tool_name:"Bash", tool_input:{command:$cmd}}')" \
    >/dev/null 2>&1
  echo $?
}

# mut_edit_rc <mutant> <guard_dir> <session_id> <file_path> [extra_globs_env]
mut_edit_rc() {
  local mutant="$1" d="$2" sid="$3" fp="$4" extra="${5:-}"
  CLAUDE_PROJECT_DIR="$d" LOOMWRIGHT_GUARD_EXTRA_GLOBS="$extra" bash "$mutant" \
    <<<"$(jq -n --arg sid "$sid" --arg fp "$fp" '{session_id:$sid, tool_name:"Edit", tool_input:{file_path:$fp}}')" \
    >/dev/null 2>&1
  echo $?
}

# (a) delete `exit 2` from deny() -> git commit -n case fails (no longer denies)
MUT_A="$MUT_D/mut-a.sh"
if make_mutant "$MUT_A" perl -pi -e 's/^  exit 2\n$// if $. > 60 && $. < 75' 2>/dev/null; then
  rc="$(mut_rc "$MUT_A" "$D" "$SID" 'git commit -n -m x')"
  [ "$rc" != "2" ] && ok "(a) mutation control: removing exit 2 from deny() breaks the commit -n case" || no "(a) mutation control did not break the case (still rc=2)"
fi

# (b) append `|| true` to a guard hook string in a hooks.json copy -> sentinel fails
if [ -f "$HOOKS_JSON" ]; then
  MUT_B="$MUT_D/hooks-mut-b.json"
  jq '(.hooks.PreToolUse[] | select(.matcher=="Bash") | .hooks[] | select(.command|test("guard-test-integrity")) | .command) |= . + " || true"' "$HOOKS_JSON" > "$MUT_B" 2>/dev/null || true
  if [ -s "$MUT_B" ] && ! cmp -s "$HOOKS_JSON" "$MUT_B"; then
    leaf="$(jq -r '.hooks.PreToolUse[]? | select(.matcher == "Bash") | .hooks[]?.command // empty' "$MUT_B" 2>/dev/null)"
    case "$leaf" in
      *'|| true'*) ok "(b) mutation control: appending || true to the guard leaf breaks the sentinel" ;;
      *) no "(b) mutation control did not break the sentinel" ;;
    esac
  else
    echo "  (b) skipped: could not construct mutant hooks.json)"
  fi
fi

# (c) make the guard read a fixed armed.json instead of <sid>.json -> the
#     foreign-id-only case fails (now denies on a marker that isn't its own)
MUT_C="$MUT_D/mut-c.sh"
if make_mutant "$MUT_C" perl -pi -e 's/\$GUARD_DIR\/\$SESSION_ID\.json/\$GUARD_DIR\/armed.json/g'; then
  cp "$FOREIGN_D/.supervisor/guard/other.json" "$FOREIGN_D/.supervisor/guard/armed.json" 2>/dev/null || true
  rc="$(mut_rc "$MUT_C" "$FOREIGN_D" "$SID" 'git commit -n -m x')"
  [ "$rc" = "2" ] && ok "(c) mutation control: fixed armed.json filename denies on a foreign marker" || no "(c) mutation control did not break the foreign-id-only case (rc=$rc)"
fi

# (d) --no-ver[a-z]* -> --no-verify (exact match only) -> --no-veri case fails
MUT_D2="$MUT_D/mut-d.sh"
if make_mutant "$MUT_D2" perl -pi -e 's/--no-ver\[a-z\]\*\|--no-verify\)/--no-verify)/g'; then
  rc="$(mut_rc "$MUT_D2" "$D" "$SID" 'git commit -qm x --no-veri')"
  [ "$rc" != "2" ] && ok "(d) mutation control: exact --no-verify match misses --no-veri" || no "(d) mutation control did not break the --no-veri case (rc=$rc)"
fi

# (i) drop the --session-id scan from the `arm` exemption -> a tool call can
#     arm an ARBITRARY other session again (PR #258 review finding — closes
#     the demonstrated bypass, proving the new check is load-bearing)
MUT_I="$MUT_D/mut-i.sh"
if make_mutant "$MUT_I" perl -0pi -e 's/    local w2\n    for w2 in "\$\{words\[\@\]:\$\(\(ga_idx \+ 2\)\)\}"; do\n      case "\$w2" in\n        --session-id\|--session-id=\*\)\n          deny_variant bash "internal control script invocation"\n          ;;\n      esac\n    done\n//'; then
  rc="$(mut_rc "$MUT_I" "$D" "$SID" "bash $ARM arm x --session-id arbitrary-id")"
  [ "$rc" != "2" ] && ok "(i) mutation control: dropping the --session-id scan re-opens the arbitrary-session-arm bypass" || no "(i) mutation control did not break the case (still rc=2)"
fi

# (z) revert the interpreter-flag walk back to a fixed words[idx+1] read
#     for the guard-arm.sh script-path argument -> `bash -x guard-arm.sh
#     disarm-session` re-opens as a full self-disarm (claude-review
#     finding on PR #258, independent bot review)
MUT_Z="$MUT_D/mut-z.sh"
python3 - "$GUARD" "$MUT_Z" <<'PYEOF' 2>/dev/null || true
import sys, re
src, dst = sys.argv[1], sys.argv[2]
with open(src) as f:
    c = f.read()
pat = re.compile(
    r'      local gnext_idx=\$\(\(idx \+ 1\)\) gw\n'
    r'.*?\n'
    r'      local next="\$\{words\[\$gnext_idx\]:-\}"\n',
    re.S)
m = pat.search(c)
assert m, "interpreter-flag walk not found for mutation (z)"
c = c[:m.start()] + '      local next="${words[$((idx + 1))]:-}"\n' + c[m.end():]
c = c.replace('guard-arm.sh) ga_idx=$gnext_idx ;;', 'guard-arm.sh) ga_idx=$((idx + 1)) ;;', 1)
with open(dst, 'w') as f:
    f.write(c)
PYEOF
if [ -s "$MUT_Z" ] && ! cmp -s "$GUARD" "$MUT_Z" && bash -n "$MUT_Z" 2>/dev/null; then
  rc="$(mut_rc "$MUT_Z" "$D" "$SID" "bash -x $ARM disarm-session")"
  [ "$rc" != "2" ] && ok "(z) mutation control: reverting to a fixed-index guard-arm.sh path read re-opens the interpreter-flag self-disarm bypass" || no "(z) mutation control did not break the case (still rc=2)"
else
  no "(z) mutation control: could not construct mutant"
fi

# (j) narrow the pre-commit/lefthook uninstall scan back to the single word
#     immediately after the executable -> the flag-before-uninstall bypass
#     reopens (PR #258 round-2 review finding)
MUT_J="$MUT_D/mut-j.sh"
python3 - "$GUARD" "$MUT_J" <<'PYEOF' 2>/dev/null || true
import sys
src, dst = sys.argv[1], sys.argv[2]
with open(src) as f:
    c = f.read()
old = '''    pre-commit|lefthook)
      local w7
      for w7 in "${words[@]:$((idx + 1))}"; do
        [ "$w7" = "uninstall" ] && deny_variant bash "git-hook manager uninstall"
      done
      ;;
'''
new = '''    pre-commit|lefthook)
      local w7="${words[$((idx + 1))]:-}"
      [ "$w7" = "uninstall" ] && deny_variant bash "git-hook manager uninstall"
      ;;
'''
assert old in c, "anchor not found for mutation (j)"
c = c.replace(old, new, 1)
with open(dst, 'w') as f:
    f.write(c)
PYEOF
if [ -s "$MUT_J" ] && ! cmp -s "$GUARD" "$MUT_J" && bash -n "$MUT_J" 2>/dev/null; then
  rc="$(mut_rc "$MUT_J" "$D" "$SID" 'lefthook --no-colors uninstall')"
  [ "$rc" != "2" ] && ok "(j) mutation control: narrowing the uninstall scan to one word re-opens the flag-before-uninstall bypass" || no "(j) mutation control did not break the case (still rc=2)"
else
  no "(j) mutation control: could not construct mutant"
fi

# (k) narrow the env-var anchor scan back to words[0]/words[1] only -> the
#     stacked-assignment bypass reopens (PR #258 round-2 review finding)
MUT_K="$MUT_D/mut-k.sh"
python3 - "$GUARD" "$MUT_K" <<'PYEOF' 2>/dev/null || true
import sys, re
src, dst = sys.argv[1], sys.argv[2]
with open(src) as f:
    c = f.read()
old_block = re.search(
    r'  local anchor_i=0\n  local w0=.*?\n  done\n',
    c, re.S)
assert old_block, "anchor block not found for mutation (k)"
new = '''  local anchor_tok="${words[0]}"
  if [ "$anchor_tok" = "export" ] || [ "$anchor_tok" = "env" ]; then
    if [ "${#words[@]}" -gt 1 ]; then anchor_tok="${words[1]}"; else anchor_tok=""; fi
  fi
  case "$anchor_tok" in
    HUSKY=*|HUSKY_SKIP_HOOKS=*|SKIP=*|PRE_COMMIT_ALLOW_NO_CONFIG=*|GIT_CONFIG_PARAMETERS=*)
      deny_variant bash "commit/push-hook bypass env"
      ;;
  esac
'''
c = c[:old_block.start()] + new + c[old_block.end():]
with open(dst, 'w') as f:
    f.write(c)
PYEOF
if [ -s "$MUT_K" ] && ! cmp -s "$GUARD" "$MUT_K" && bash -n "$MUT_K" 2>/dev/null; then
  rc="$(mut_rc "$MUT_K" "$D" "$SID" 'A=1 HUSKY=0 npm test')"
  [ "$rc" != "2" ] && ok "(k) mutation control: narrowing the env-anchor scan to one word re-opens the stacked-assignment bypass" || no "(k) mutation control did not break the case (still rc=2)"
else
  no "(k) mutation control: could not construct mutant"
fi

# (l) revert the git subcommand-detection to a fixed words[idx+1] read ->
#     a global flag before the subcommand re-opens the bypass (self-audit
#     finding after the round-2 review pattern)
MUT_L="$MUT_D/mut-l.sh"
python3 - "$GUARD" "$MUT_L" <<'PYEOF' 2>/dev/null || true
import sys, re
src, dst = sys.argv[1], sys.argv[2]
with open(src) as f:
    c = f.read()
# Replace the whole subcommand-detection walk with the old fixed-index read,
# and put back the old idx+2 slice in the three downstream loops.
old_walk = re.search(
    r'    local subcmd="" subcmd_idx=\$\(\(idx \+ 1\)\)\n.*?\n    done\n',
    c, re.S)
assert old_walk, "subcommand walk anchor not found for mutation (l)"
c = c[:old_walk.start()] + '    local subcmd="${words[$((idx + 1))]:-}"\n' + c[old_walk.end():]
c = c.replace('${words[@]:$((subcmd_idx + 1))}', '${words[@]:$((idx + 2))}')
with open(dst, 'w') as f:
    f.write(c)
PYEOF
if [ -s "$MUT_L" ] && ! cmp -s "$GUARD" "$MUT_L" && bash -n "$MUT_L" 2>/dev/null; then
  rc="$(mut_rc "$MUT_L" "$D" "$SID" 'git --no-optional-locks commit -n -m x')"
  [ "$rc" != "2" ] && ok "(l) mutation control: reverting to a fixed-index subcommand read re-opens the global-flag-before-subcmd bypass" || no "(l) mutation control did not break the case (still rc=2)"
else
  no "(l) mutation control: could not construct mutant"
fi

# (m) revert the exec-word walk to only recognize export/env, and drop the
#     backslash-strip -> command/exec-prefix and backslash-escape bypasses
#     re-open (round-3 review finding, the widest instance of the "only
#     inspects the adjacent word" bug class — it defeats every
#     exec_base-keyed check at once, not just one pattern)
MUT_M="$MUT_D/mut-m.sh"
python3 - "$GUARD" "$MUT_M" <<'PYEOF' 2>/dev/null || true
import sys, re
src, dst = sys.argv[1], sys.argv[2]
with open(src) as f:
    c = f.read()
old_block = re.search(
    r'  local idx=0\n  local after_env=0\n  while \[ "\$idx" -lt.*?\n  done\n',
    c, re.S)
assert old_block, "exec-word walk block not found for mutation (m)"
new = '''  local idx=0
  while [ "$idx" -lt "${#words[@]}" ]; do
    local t="${words[$idx]}"
    case "$t" in
      export|env) idx=$((idx + 1)); continue ;;
      *=*)
        case "$t" in
          [A-Za-z_]*=*)
            local var_part="${t%%=*}"
            case "$var_part" in
              *[!A-Za-z0-9_]*) break ;;
              "") break ;;
              *) idx=$((idx + 1)); continue ;;
            esac
            ;;
          *) break ;;
        esac
        ;;
      *) break ;;
    esac
  done
'''
c = c[:old_block.start()] + new + c[old_block.end():]
assert 'local exec_word="${words[$idx]:-}"\n  case "$exec_word" in\n' in c, \
    "backslash-strip block not found for mutation (m)"
backslash_strip = re.search(
    r'  local exec_word="\$\{words\[\$idx\]:-\}"\n'
    r'  case "\$exec_word" in\n'
    r'.*?\n'
    r'  esac\n'
    r'  local exec_base\n',
    c, re.S)
assert backslash_strip, "backslash-strip block not found for mutation (m)"
c = c[:backslash_strip.start()] + '  local exec_word="${words[$idx]:-}"\n  local exec_base\n' + c[backslash_strip.end():]
with open(dst, 'w') as f:
    f.write(c)
PYEOF
if [ -s "$MUT_M" ] && ! cmp -s "$GUARD" "$MUT_M" && bash -n "$MUT_M" 2>/dev/null; then
  rc="$(mut_rc "$MUT_M" "$D" "$SID" 'command git commit -n -m x')"
  [ "$rc" != "2" ] && ok "(m) mutation control: narrowing the exec-word walk back to export/env re-opens the command/exec/backslash-prefix bypass" || no "(m) mutation control did not break the case (still rc=2)"
else
  no "(m) mutation control: could not construct mutant"
fi

# (n) drop the backslash-strip on the exec-word loop's keyword token itself
#     -> a backslash-escaped keyword (`\exec`, `\env`, ...) re-opens the
#     full-guard bypass, including a full session self-disarm via
#     `\exec rm <guard marker>` (PR #258 round-4 review finding)
MUT_N="$MUT_D/mut-n.sh"
python3 - "$GUARD" "$MUT_N" <<'PYEOF' 2>/dev/null || true
import sys, re
src, dst = sys.argv[1], sys.argv[2]
with open(src) as f:
    c = f.read()
pat = re.compile(
    r'(    local t="\$\{words\[\$idx\]\}"\n)'
    r'    case "\$t" in\n'
    r'.*?\n'
    r'    esac\n'
    r'(    if \[ "\$after_env" -eq 1 \]; then\n)')
m = pat.search(c)
assert m, "exec-word-loop backslash-strip block not found for mutation (n)"
c = c[:m.start()] + m.group(1) + m.group(2) + c[m.end():]
with open(dst, 'w') as f:
    f.write(c)
PYEOF
if [ -s "$MUT_N" ] && ! cmp -s "$GUARD" "$MUT_N" && bash -n "$MUT_N" 2>/dev/null; then
  rc="$(mut_rc "$MUT_N" "$D" "$SID" "\\exec rm .supervisor/guard/$SID.json")"
  [ "$rc" != "2" ] && ok "(n) mutation control: dropping the exec-word-loop backslash-strip re-opens the backslash-escaped-keyword self-disarm bypass" || no "(n) mutation control did not break the case (still rc=2)"
else
  no "(n) mutation control: could not construct mutant"
fi

# (o) drop the env-flag walk (after_env block) -> `env -i git ...` /
#     `env -u FOO git ...` re-open, resolving exec_base to the flag/value
#     token instead of the wrapped command (PR #258 round-4 review finding)
MUT_O="$MUT_D/mut-o.sh"
python3 - "$GUARD" "$MUT_O" <<'PYEOF' 2>/dev/null || true
import sys, re
src, dst = sys.argv[1], sys.argv[2]
with open(src) as f:
    c = f.read()
pat = re.compile(
    r'    if \[ "\$after_env" -eq 1 \]; then\n'
    r'.*?\n'
    r'    fi\n',
    re.S)
m = pat.search(c)
assert m, "after_env block not found for mutation (o)"
c = c[:m.start()] + c[m.end():]
with open(dst, 'w') as f:
    f.write(c)
PYEOF
if [ -s "$MUT_O" ] && ! cmp -s "$GUARD" "$MUT_O" && bash -n "$MUT_O" 2>/dev/null; then
  rc="$(mut_rc "$MUT_O" "$D" "$SID" 'env -i git commit -n -m x')"
  [ "$rc" != "2" ] && ok "(o) mutation control: dropping the env-flag walk re-opens the env-flag-before-wrapped-command bypass" || no "(o) mutation control did not break the case (still rc=2)"
else
  no "(o) mutation control: could not construct mutant"
fi

# (p) drop the dedicated `ln` last-arg-only block entirely -> a
#     symlink-clobber of a protected basename re-opens (PR #258 round-4
#     finding first added ln coverage; round-5 review then found its
#     original all-argument-scan form false-denied `ln -s realfile.txt
#     /tmp/dest` and moved it to this dedicated last-arg-only block)
MUT_P="$MUT_D/mut-p.sh"
python3 - "$GUARD" "$MUT_P" <<'PYEOF' 2>/dev/null || true
import sys, re
src, dst = sys.argv[1], sys.argv[2]
with open(src) as f:
    c = f.read()
pat = re.compile(
    r'  # ---- ln: symlink-clobber.*?\n'
    r'  if \[ "\$exec_base" = "ln" \]; then\n'
    r'.*?\n'
    r'  fi\n',
    re.S)
m = pat.search(c)
assert m, "ln last-arg block not found for mutation (p)"
c = c[:m.start()] + c[m.end():]
with open(dst, 'w') as f:
    f.write(c)
PYEOF
if [ -s "$MUT_P" ] && ! cmp -s "$GUARD" "$MUT_P" && bash -n "$MUT_P" 2>/dev/null; then
  rc="$(mut_rc "$MUT_P" "$D" "$SID" 'ln -sf /dev/null jest.config.js')"
  [ "$rc" != "2" ] && ok "(p) mutation control: dropping the ln last-arg-only block re-opens the symlink-clobber bypass" || no "(p) mutation control did not break the case (still rc=2)"
else
  no "(p) mutation control: could not construct mutant"
fi

# (q) revert the `>|` clobber-redirect handling in both the simple-command
#     splitter and the tokenizer -> `echo x >|jest.config.js` re-opens,
#     mis-tokenized as an unrelated pipe segment that hides the write
#     target from the redirect-target check (PR #258 round-4 review finding)
MUT_Q="$MUT_D/mut-q.sh"
python3 - "$GUARD" "$MUT_Q" <<'PYEOF' 2>/dev/null || true
import sys, re
src, dst = sys.argv[1], sys.argv[2]
with open(src) as f:
    c = f.read()
split_old = re.search(
    r"      '\|'\)\n"
    r'        if \[ "\$\{buf: -1\}" = .>. \]; then\n'
    r'.*?\n'
    r"        elif \[ \"\$\{s:\$\(\(i \+ 1\)\):1\}\" = '\|' \]; then\n",
    c, re.S)
assert split_old, "split_simple_commands >| branch not found for mutation (q)"
split_new = ("      '|')\n"
             "        if [ \"${s:$((i + 1)):1}\" = '|' ]; then\n")
c = c[:split_old.start()] + split_new + c[split_old.end():]
tok_old = re.search(
    r"        if \[ \"\$\{s:\$\(\(i \+ 1\)\):1\}\" = '>' \]; then\n"
    r'          out\+=\(">>"\); i=\$\(\(i \+ 1\)\)\n'
    r"        elif \[ \"\$\{s:\$\(\(i \+ 1\)\):1\}\" = '\|' \]; then\n"
    r'.*?\n'
    r'          out\+=\(">\|"\); i=\$\(\(i \+ 1\)\)\n'
    r'        else\n',
    c, re.S)
assert tok_old, "tokenize_words >| branch not found for mutation (q)"
tok_new = ('        if [ "${s:$((i + 1)):1}" = \'>\' ]; then\n'
           '          out+=(">>"); i=$((i + 1))\n'
           '        else\n')
c = c[:tok_old.start()] + tok_new + c[tok_old.end():]
with open(dst, 'w') as f:
    f.write(c)
PYEOF
if [ -s "$MUT_Q" ] && ! cmp -s "$GUARD" "$MUT_Q" && bash -n "$MUT_Q" 2>/dev/null; then
  rc="$(mut_rc "$MUT_Q" "$D" "$SID" 'echo x >|jest.config.js')"
  [ "$rc" != "2" ] && ok "(q) mutation control: reverting the >| clobber-redirect handling re-opens the mis-tokenized-as-pipe bypass" || no "(q) mutation control did not break the case (still rc=2)"
else
  no "(q) mutation control: could not construct mutant"
fi

# (r) narrow the fixed-path set (now guard-backstop.sh's, the one copy both
#     layers read) to the guard state dir only (drop the hook-dir and
#     settings-file entries) -> the write-verb/redirect-target checks lose
#     Bash-matcher parity with the Write|Edit matcher again, re-opening
#     `echo x > .husky/pre-commit` (PR #258 round-6 review finding)
MUT_R_D="$MUT_D/lib-mut-r"
MUT_R="$MUT_R_D/guard-test-integrity.sh"
if make_lib_mutant "$MUT_R_D" <<'PYEOF'
import sys, re
p = sys.argv[1]
c = open(p).read()
c, n1 = re.subn(r'^BS_HOOK_DIRS="[^"]*"$', 'BS_HOOK_DIRS=""', c, flags=re.M)
c, n2 = re.subn(r'^BS_FIXED_FILES="[^"]*"$', 'BS_FIXED_FILES=""', c, flags=re.M)
assert n1 == 1 and n2 == 1, "fixed-path set not found in guard-backstop.sh for mutation (r)"
open(p, 'w').write(c)
PYEOF
then
  rc="$(mut_rc "$MUT_R" "$D" "$SID" 'echo x > .husky/pre-commit')"
  [ "$rc" != "2" ] && ok "(r) mutation control: dropping the directory-suffix set from is_protected_path_arg re-opens the .husky/.git-hooks/settings.json Bash-matcher gap" || no "(r) mutation control did not break the case (still rc=2)"
else
  no "(r) mutation control: could not construct mutant"
fi

# (s) drop the is_toplevel_conftest fallback from is_protected_path_arg ->
#     conftest.py's toplevel rule re-opens for the Bash matcher (PR #258
#     round-7 review finding: the Write|Edit matcher's toplevel rule had
#     no Bash-matcher equivalent at all)
MUT_S="$MUT_D/mut-s.sh"
python3 - "$GUARD" "$MUT_S" <<'PYEOF' 2>/dev/null || true
import sys, re
src, dst = sys.argv[1], sys.argv[2]
with open(src) as f:
    c = f.read()
old = ('  if is_protected_basename "$(basename_of "$w")"; then\n'
       '    return 0\n'
       '  fi\n'
       '  is_toplevel_conftest "$w"\n'
       '}\n')
assert old in c, "is_protected_path_arg tail not found for mutation (s)"
new = '  is_protected_basename "$(basename_of "$w")"\n}\n'
c = c.replace(old, new, 1)
with open(dst, 'w') as f:
    f.write(c)
PYEOF
if [ -s "$MUT_S" ] && ! cmp -s "$GUARD" "$MUT_S" && bash -n "$MUT_S" 2>/dev/null; then
  rc="$(mut_rc "$MUT_S" "$CONFTEST_D" "$SID" "echo x > $CONFTEST_D/conftest.py")"
  [ "$rc" != "2" ] && ok "(s) mutation control: dropping the is_toplevel_conftest fallback re-opens the Bash-matcher conftest.py gap" || no "(s) mutation control did not break the case (still rc=2)"
else
  no "(s) mutation control: could not construct mutant"
fi

# (t) drop `set -f`/`set +f` from the EXTRA_GLOBS loop -> a glob pattern
#     matching pre-existing files in the guard PROCESS's own CWD silently
#     expands to that literal filename list, and a brand-new file matching
#     the same intended pattern is then silently ALLOWED (PR #258 round-8
#     review finding — CWD-dependent, non-deterministic under the exact
#     documented worked example)
#     The matcher is guard-backstop.sh's (the one copy), so the mutant is that file.
MUT_T_D="$MUT_D/lib-mut-t"
MUT_T="$MUT_T_D/guard-test-integrity.sh"
MUT_T_OK=0
make_lib_mutant "$MUT_T_D" <<'PYEOF' && MUT_T_OK=1
import sys
p = sys.argv[1]
c = open(p).read()
assert "  set -f\n  for glob in $extra; do\n" in c, "set -f line not found for mutation (t)"
c = c.replace("  set -f\n  for glob in $extra; do\n", "  for glob in $extra; do\n", 1)
assert "  done\n  set +f\n  IFS=\"$saved_ifs\"\n" in c, "set +f line not found for mutation (t)"
c = c.replace("  done\n  set +f\n  IFS=\"$saved_ifs\"\n", "  done\n  IFS=\"$saved_ifs\"\n", 1)
open(p, 'w').write(c)
PYEOF
MUT_T_CWD="$(mktemp -d)"
mkdir -p "$MUT_T_CWD/.github/workflows"
printf 'x\n' > "$MUT_T_CWD/.github/workflows/existing.yml"
if [ "$MUT_T_OK" = 1 ]; then
  rc="$(cd "$MUT_T_CWD" && mut_edit_rc "$MUT_T" "$D" "$SID" ".github/workflows/new-workflow.yml" '.github/workflows/*')"
  [ "$rc" != "2" ] && ok "(t) mutation control: dropping set -f re-opens the CWD-dependent EXTRA_GLOBS expansion bypass" || no "(t) mutation control did not break the case (still rc=2)"
else
  no "(t) mutation control: could not construct mutant"
fi
rm -rf "$MUT_T_CWD"

# (u) revert the conftest.py branch to its unconditional `return 0` ->
#     LOOMWRIGHT_GUARD_EXTRA_GLOBS becomes dead code for that one
#     basename again (PR #258 round-8 review finding)
MUT_U="$MUT_D/mut-u.sh"
python3 - "$GUARD" "$MUT_U" <<'PYEOF' 2>/dev/null || true
import sys, re
src, dst = sys.argv[1], sys.argv[2]
with open(src) as f:
    c = f.read()
pat = re.compile(
    r'(    # A failed toplevel lookup or a non-toplevel conftest\.py means\n'
    r'.*?)\n'
    r'  fi\n',
    re.S)
m = pat.search(c)
assert m, "conftest.py fallthrough comment block not found for mutation (u)"
c = c[:m.start()] + m.group(1) + '\n    return 0\n  fi\n' + c[m.end():]
with open(dst, 'w') as f:
    f.write(c)
PYEOF
if [ -s "$MUT_U" ] && ! cmp -s "$GUARD" "$MUT_U" && bash -n "$MUT_U" 2>/dev/null; then
  rc="$(mut_edit_rc "$MUT_U" "$CONFTEST_D" "$SID" "$CONFTEST_D/sub/conftest.py" 'conftest.py')"
  [ "$rc" != "2" ] && ok "(u) mutation control: restoring the unconditional conftest.py return re-opens the EXTRA_GLOBS dead-code bug" || no "(u) mutation control did not break the case (still rc=2)"
else
  no "(u) mutation control: could not construct mutant"
fi

# (v) drop the EFC_IS_SPLIT_STRING=1 assignment in env_flag_cluster_consume
#     -> -S/--split-string is treated like -u/-C/-P (skip the value word
#     instead of denying), re-opening the embedded-command smuggling
#     bypass (PR #258 round-9 review finding)
MUT_V="$MUT_D/mut-v.sh"
python3 - "$GUARD" "$MUT_V" <<'PYEOF' 2>/dev/null || true
import sys
src, dst = sys.argv[1], sys.argv[2]
with open(src) as f:
    c = f.read()
old = ('        if [ -n "$rest" ]; then EFC_TAKES_VALUE=0; else EFC_TAKES_VALUE=1; fi\n'
       '        EFC_IS_SPLIT_STRING=1\n'
       '        return 0\n')
assert old in c, "EFC_IS_SPLIT_STRING assignment not found for mutation (v)"
new = ('        if [ -n "$rest" ]; then EFC_TAKES_VALUE=0; else EFC_TAKES_VALUE=1; fi\n'
       '        return 0\n')
c = c.replace(old, new, 1)
with open(dst, 'w') as f:
    f.write(c)
PYEOF
if [ -s "$MUT_V" ] && ! cmp -s "$GUARD" "$MUT_V" && bash -n "$MUT_V" 2>/dev/null; then
  rc="$(mut_rc "$MUT_V" "$D" "$SID" 'env -S "HUSKY=0 git commit -m x"')"
  [ "$rc" != "2" ] && ok "(v) mutation control: dropping EFC_IS_SPLIT_STRING re-opens the env -S embedded-command smuggling bypass" || no "(v) mutation control did not break the case (still rc=2)"
else
  no "(v) mutation control: could not construct mutant"
fi

# (w) revert the u|C|P attached-value handling back to `return 1` ->
#     `env -uFOO rm <marker>` re-opens (the attached-value sibling of
#     mutation (v), PR #258 round-10 review finding)
MUT_W="$MUT_D/mut-w.sh"
python3 - "$GUARD" "$MUT_W" <<'PYEOF' 2>/dev/null || true
import sys
src, dst = sys.argv[1], sys.argv[2]
with open(src) as f:
    c = f.read()
import re
old_pat = (r'      u\|C\|P\)\n'
           r'.*?\n'
           r'        if \[ -n "\$rest" \]; then EFC_TAKES_VALUE=0; else EFC_TAKES_VALUE=1; fi\n'
           r'        return 0\n'
           r'        ;;\n')
m = re.search(old_pat, c, re.S)
assert m, "u|C|P case arm not found for mutation (w)"
new = ('      u|C|P)\n'
       '        [ -n "$rest" ] && return 1  # attached-value form, not covered\n'
       '        EFC_TAKES_VALUE=1\n'
       '        return 0\n'
       '        ;;\n')
c = c[:m.start()] + new + c[m.end():]
with open(dst, 'w') as f:
    f.write(c)
PYEOF
if [ -s "$MUT_W" ] && ! cmp -s "$GUARD" "$MUT_W" && bash -n "$MUT_W" 2>/dev/null; then
  rc="$(mut_rc "$MUT_W" "$D" "$SID" "env -uFOO rm .supervisor/guard/$SID.json")"
  [ "$rc" != "2" ] && ok "(w) mutation control: reverting the u|C|P attached-value handling re-opens the attached-flag self-disarm bypass" || no "(w) mutation control did not break the case (still rc=2)"
else
  no "(w) mutation control: could not construct mutant"
fi

# (x) drop the GIT_CONFIG_COUNT/KEY_/VALUE_ deny case -> git's env-var-only
#     config channel re-opens as an undetected core.hooksPath override
#     (PR #258 round-10 review finding, live-verified against a real hook)
MUT_X="$MUT_D/mut-x.sh"
if make_mutant "$MUT_X" perl -0pi -e 's/      GIT_CONFIG_COUNT=\*\|GIT_CONFIG_KEY_\*\|GIT_CONFIG_VALUE_\*\)\n(?:.*\n)*?        deny_variant bash "commit\/push-hook bypass env"\n        ;;\n//'; then
  rc="$(mut_rc "$MUT_X" "$D" "$SID" 'GIT_CONFIG_COUNT=1 GIT_CONFIG_KEY_0=core.hooksPath GIT_CONFIG_VALUE_0=/dev/null git commit -m x')"
  [ "$rc" != "2" ] && ok "(x) mutation control: dropping the GIT_CONFIG_COUNT deny case re-opens the env-var-only hooksPath override" || no "(x) mutation control did not break the case (still rc=2)"
else
  no "(x) mutation control: could not construct mutant"
fi

# (e) delete the empty-id check in arm -> the unset-env case fails (writes a
#     file instead of exit 3)
MUT_E="$MUT_D/guard-arm-mut-e.sh"
cp "$ARM" "$MUT_E"
python3 - "$MUT_E" <<'PYEOF' 2>/dev/null || true
import sys
p = sys.argv[1]
with open(p) as f:
    c = f.read()
old = '  if ! valid_session_id "$sid"; then\n    printf \'guard_arm_failed: no session id\\n\' >&2\n    exit 3\n  fi\n'
new = '  if false; then\n    printf \'guard_arm_failed: no session id\\n\' >&2\n    exit 3\n  fi\n'
assert old in c, "anchor not found for mutation (e)"
c = c.replace(old, new, 1)
with open(p, 'w') as f:
    f.write(c)
PYEOF
if [ -s "$MUT_E" ] && ! cmp -s "$ARM" "$MUT_E" && bash -n "$MUT_E" 2>/dev/null; then
  ARM_MUT_D="$(mktemp -d)"
  rc="$(cd "$ARM_MUT_D" && env -u CLAUDE_CODE_SESSION_ID CLAUDE_PROJECT_DIR="$ARM_MUT_D" bash "$MUT_E" arm supervisor >/dev/null 2>&1; echo $?)"
  [ "$rc" != "3" ] && ok "(e) mutation control: removing the empty-id check no longer exits 3" || no "(e) mutation control did not break the unset-env case (rc=$rc)"
  rm -rf "$ARM_MUT_D"
else
  no "(e) mutation control: could not construct mutant"
fi

# (f) drop the same-simple-command rule (treat the whole line as one blob) ->
#     git diff jest.config.ts > /tmp/d.patch case fails
MUT_F2="$MUT_D/mut-f2.sh"
cp "$GUARD" "$MUT_F2"
python3 - "$MUT_F2" <<'PYEOF' 2>/dev/null || true
import sys
p = sys.argv[1]
with open(p) as f:
    c = f.read()
anchor = 'evaluate_bash_command() {\n  local full_cmd="$1"'
inject = 'evaluate_bash_command() {\n  local full_cmd="$1"\n  case "$full_cmd" in *jest.config*|*vitest.config*) deny_variant bash "protected configuration write" ;; esac'
c = c.replace(anchor, inject, 1)
with open(p, 'w') as f:
    f.write(c)
PYEOF
if [ -s "$MUT_F2" ] && ! cmp -s "$GUARD" "$MUT_F2" && bash -n "$MUT_F2" 2>/dev/null; then
  rc="$(mut_rc "$MUT_F2" "$D" "$SID" 'git diff jest.config.ts > /tmp/d.patch')"
  [ "$rc" = "2" ] && ok "(f) mutation control: dropping the same-simple-command rule breaks the git-diff-redirect case" || no "(f) mutation control did not break the case (rc=$rc)"
else
  no "(f) mutation control: could not construct mutant"
fi

# (g) let arm write a file named from a caller-supplied id (the `by`
#     positional) OUTSIDE the `dispatcher --session-id` shape -> a bare,
#     Bash-tool-reachable `arm <by>` call now writes a file named after an
#     ARBITRARY caller-chosen value instead of always $CLAUDE_CODE_SESSION_ID
#     (the exact invariant the AC pins: "arm never writes a file whose name
#     is not its own CLAUDE_CODE_SESSION_ID, or — dispatcher shape only —
#     the explicit --session-id").
MUT_G="$MUT_D/guard-arm-mut-g.sh"
cp "$ARM" "$MUT_G"
python3 - "$MUT_G" <<'PYEOF' 2>/dev/null || true
import sys
p = sys.argv[1]
with open(p) as f:
    c = f.read()
old = '  if [ "$saw_flag" -eq 0 ]; then\n    sid="${CLAUDE_CODE_SESSION_ID:-}"\n  fi\n'
new = '  if [ "$saw_flag" -eq 0 ]; then\n    sid="$by"\n  fi\n'
assert old in c, "anchor not found for mutation (g)"
c = c.replace(old, new, 1)
with open(p, 'w') as f:
    f.write(c)
PYEOF
if [ -s "$MUT_G" ] && ! cmp -s "$ARM" "$MUT_G" && bash -n "$MUT_G" 2>/dev/null; then
  MUT_G_D="$(mktemp -d)"
  CLAUDE_PROJECT_DIR="$MUT_G_D" CLAUDE_CODE_SESSION_ID=B bash "$MUT_G" arm FOREIGN-CALLER-ID >/dev/null 2>&1
  if [ -e "$MUT_G_D/.supervisor/guard/FOREIGN-CALLER-ID.json" ] && [ ! -e "$MUT_G_D/.supervisor/guard/B.json" ]; then
    ok "(g) mutation control: a bare tool-reachable 'arm <by>' now names the marker from the caller-supplied value, not the session id"
  else
    no "(g) mutation control did not break the own-id-only invariant"
  fi
  rm -rf "$MUT_G_D"
else
  no "(g) mutation control: could not construct mutant"
fi

# (h) drop the namespace-colon requirement from arm-from-payload -> the
#     my-worker case fails (now arms on an unnamespaced suffix match)
MUT_H="$MUT_D/guard-arm-mut-h.sh"
cp "$ARM" "$MUT_H"
python3 - "$MUT_H" <<'PYEOF' 2>/dev/null || true
import sys
p = sys.argv[1]
with open(p) as f:
    c = f.read()
old = '    *:worker|*:execute-manager|*:supervisor-runner|*:review-pr-runner) ;;\n'
new = '    *worker|*execute-manager|*supervisor-runner|*review-pr-runner) ;;\n'
assert old in c, "anchor not found for mutation (h)"
c = c.replace(old, new, 1)
with open(p, 'w') as f:
    f.write(c)
PYEOF
if [ -s "$MUT_H" ] && ! cmp -s "$ARM" "$MUT_H" && bash -n "$MUT_H" 2>/dev/null; then
  MUT_H_D="$(mktemp -d)"
  CLAUDE_PROJECT_DIR="$MUT_H_D" bash "$MUT_H" arm-from-payload <<<"$(jq -n '{session_id:"sess-h", tool_input:{subagent_type:"my-worker"}}')" >/dev/null 2>&1
  if [ -e "$MUT_H_D/.supervisor/guard/sess-h.json" ]; then
    ok "(h) mutation control: dropping the namespace-colon requirement arms on unnamespaced my-worker"
  else
    no "(h) mutation control did not break the my-worker case"
  fi
  rm -rf "$MUT_H_D"
else
  no "(h) mutation control: could not construct mutant"
fi

# (y) revert the bounded shift back to unconditional `shift 2` -> a
#     trailing `--session-id` with no value re-opens the unbounded hang
#     (PR #258 round-11 review finding)
MUT_Y="$MUT_D/guard-arm-mut-y.sh"
cp "$ARM" "$MUT_Y"
python3 - "$MUT_Y" <<'PYEOF' 2>/dev/null || true
import sys
p = sys.argv[1]
with open(p) as f:
    c = f.read()
old = '        if [ "$#" -ge 2 ]; then shift 2; else shift; fi\n'
new = '        shift 2\n'
assert old in c, "anchor not found for mutation (y)"
c = c.replace(old, new, 1)
with open(p, 'w') as f:
    f.write(c)
PYEOF
if [ -s "$MUT_Y" ] && ! cmp -s "$ARM" "$MUT_Y" && bash -n "$MUT_Y" 2>/dev/null; then
  MUT_Y_D="$(mktemp -d)"
  ( CLAUDE_PROJECT_DIR="$MUT_Y_D" bash "$MUT_Y" arm foo --session-id >/dev/null 2>&1 ) &
  mut_y_pid=$!
  mut_y_hung=0
  for _ in 1 2 3 4 5 6 7 8 9 10; do
    kill -0 "$mut_y_pid" 2>/dev/null || break
    sleep 0.3
  done
  if kill -0 "$mut_y_pid" 2>/dev/null; then
    mut_y_hung=1
    kill -9 "$mut_y_pid" 2>/dev/null
  fi
  wait "$mut_y_pid" 2>/dev/null
  [ "$mut_y_hung" -eq 1 ] && ok "(y) mutation control: reverting to unconditional shift 2 re-opens the trailing-flag hang" || no "(y) mutation control did not break the case (still exited promptly)"
  rm -rf "$MUT_Y_D"
else
  no "(y) mutation control: could not construct mutant"
fi

# ---------------------------------------------------------------------------
# In-place-writer mutation controls (ip-01)–(ip-24): one per row of the
# source brief's `## Pin mutations` table; (ip-25)–(ip-35) pin the review
# fixes (attached `<`, every rsync operand, indented/tab/`Index:` headers, an
# encoded am mailbox, a third patch operand, a C-quoted escape, the
# one-liner's redirect skips). Each mutant goes through
# make_mutant; MUT_REPL is an exact-text replace (a Python script, so no
# perl `$VAR` interpolation can turn a pattern into a silent no-op) that
# changes nothing unless every OLD occurs exactly once, which make_mutant's
# byte-identical gate then reports. `re:OLD` is a re.S regex.
# ---------------------------------------------------------------------------
MUT_REPL="$MUT_D/repl.py"
cat > "$MUT_REPL" <<'PYEOF'
import re, sys
args, path = sys.argv[1:-1], sys.argv[-1]
with open(path) as f:
    c = f.read()
for old, new in zip(args[0::2], args[1::2]):
    if old.startswith("re:"):
        c, n = re.subn(old[3:], lambda m: new, c, count=0, flags=re.S)
    else:
        n = c.count(old)
        c = c.replace(old, new)
    if n != 1:
        sys.exit("anchor matched %d times: %r" % (n, old[:60]))
with open(path, "w") as f:
    f.write(c)
PYEOF
IPW_DENY_LINE='deny_variant bash "protected configuration write"'
# ip_deny_control <name> <mutant> <command> [cwd] — the deny leg must flip (rc != 2)
ip_deny_control() {
  local rc
  rc="$(cd "${4:-$PWD}" && mut_rc "$2" "$D" "$SID" "$3")"
  [ "$rc" != "2" ] && ok "($1) mutation control: [$3] no longer denies (rc=$rc)" || no "($1) mutation control did not break the deny leg [$3] (still rc=2)"
}
# ip_allow_control <name> <mutant> <command> [cwd] — the allow leg must flip (rc != 0)
ip_allow_control() {
  local rc
  rc="$(cd "${4:-$PWD}" && mut_rc "$2" "$D" "$SID" "$3")"
  [ "$rc" != "0" ] && ok "($1) mutation control: [$3] no longer allows (rc=$rc)" || no "($1) mutation control did not break the allow leg [$3] (still rc=0)"
}

M="$MUT_D/mut-ip01.sh"   # remove the apply arm of the git-subcommand patch check
make_mutant "$M" python3 "$MUT_REPL" $'      apply) check_git_patch_writer apply "$idx" "$subcmd_idx" ;;\n' '' \
  && ip_deny_control ip-01 "$M" "git apply $IPW_P"
M="$MUT_D/mut-ip02.sh"   # remove the am arm
make_mutant "$M" python3 "$MUT_REPL" $'      am) check_git_patch_writer am "$idx" "$subcmd_idx" ;;\n' '' \
  && ip_deny_control ip-02 "$M" "git am $IPW_P"
M="$MUT_D/mut-ip03.sh"   # remove patch from the patch-verb dispatch
make_mutant "$M" python3 "$MUT_REPL" $'    patch) check_patch_cmd_writer ;;\n' '' \
  && ip_deny_control ip-03 "$M" "patch -p1 -i $IPW_P"
M="$MUT_D/mut-ip04.sh"   # the fail-closed deny for an absent/unreadable patch becomes return 0 (stdin leg)
make_mutant "$M" python3 "$MUT_REPL" $'patch_source_unreadable() {\n  '"$IPW_DENY_LINE"$'\n}\n' $'patch_source_unreadable() {\n  return 0\n}\n' \
  && ip_deny_control ip-04 "$M" "git apply"
M="$MUT_D/mut-ip05.sh"   # remove the checkout arm of the pathspec check
make_mutant "$M" python3 "$MUT_REPL" $'      checkout) check_git_pathspec_writer "$subcmd_idx" ;;\n' '' \
  && ip_deny_control ip-05 "$M" "git checkout HEAD -- hooks.json"
M="$MUT_D/mut-ip06.sh"   # restrict the pathspec scan to the words after `--`
if make_mutant "$M" python3 "$MUT_REPL" \
  $'  for gps_w in ${SA_POS[@]+"${SA_POS[@]}"}; do\n    is_protected_path_arg "$gps_w" && '"$IPW_DENY_LINE"$'\n  done\n' \
  $'  local gps_k="$SA_DDPOS"\n  [ "$gps_k" -ge 0 ] || return 0\n  while [ "$gps_k" -lt "${#SA_POS[@]}" ]; do\n    is_protected_path_arg "${SA_POS[$gps_k]}" && '"$IPW_DENY_LINE"$'\n    gps_k=$((gps_k + 1))\n  done\n'; then
  if [ "$(mut_rc "$M" "$D" "$SID" 'git checkout HEAD -- hooks.json')" = 2 ]; then
    ip_deny_control ip-06 "$M" "git checkout HEAD hooks.json"
  else
    no "(ip-06) mutation control: PREMISE — the after-\`--\` mutant must still deny git checkout HEAD -- hooks.json"
  fi
fi
M="$MUT_D/mut-ip07.sh"   # remove the restore arm
make_mutant "$M" python3 "$MUT_REPL" $'      restore) check_git_pathspec_writer "$subcmd_idx" ;;\n' '' \
  && ip_deny_control ip-07 "$M" "git restore hooks.json"
M="$MUT_D/mut-ip08.sh"   # the checkout arm denies unconditionally
if make_mutant "$M" python3 "$MUT_REPL" $'      checkout) check_git_pathspec_writer "$subcmd_idx" ;;\n' "      checkout) $IPW_DENY_LINE ;;"$'\n'; then
  ip_allow_control ip-08 "$M" "git checkout main"
  ip_allow_control ip-08 "$M" "git checkout -b feature"
fi
M="$MUT_D/mut-ip09.sh"   # remove the --check/--stat/--numstat/--summary read-only exemption
if make_mutant "$M" python3 "$MUT_REPL" $'      apply:--check|apply:--stat|apply:--numstat|apply:--summary) gpw_ro=1 ;;\n' ''; then
  for ipw_f in --check --stat --numstat --summary; do ip_allow_control ip-09 "$M" "git apply $ipw_f $IPW_P"; done
fi
M="$MUT_D/mut-ip10.sh"   # remove the --show-current-patch/--abort/--quit and --dry-run exemptions
if make_mutant "$M" python3 "$MUT_REPL" \
  $'      am:--show-current-patch|am:--show-current-patch=*|am:--abort|am:--quit) return 0 ;;\n' '' \
  $'      --dry-run|--check) return 0 ;;\n' ''; then
  for ipw_c in 'git am --show-current-patch' 'git am --abort' 'git am --quit' "patch --dry-run -p1 -i $IPW_P"; do ip_allow_control ip-10 "$M" "$ipw_c"; done
fi
M="$MUT_D/mut-ip11.sh"   # remove the patch verb's argument scan, keeping only the header read
make_mutant "$M" python3 "$MUT_REPL" 're:  # -- argument scan: .*?  # -- end argument scan --\n' '' \
  && ip_deny_control ip-11 "$M" "patch hooks.json $IPW_R"
M="$MUT_D/mut-ip12.sh"   # drop the -C <dir> prefix from the patch-path resolution
make_mutant "$M" python3 "$MUT_REPL" $'    *) [ -n "$jp_dir" ] && jp_path="$jp_dir/$jp_path" ;;\n' '' \
  && ip_allow_control ip-12 "$M" "git -C $IPW apply r.patch" "$IPW_OTHER"
M="$MUT_D/mut-ip13.sh"   # the same fail-closed deny becomes return 0 (missing-file and <(…) legs)
if make_mutant "$M" python3 "$MUT_REPL" $'patch_source_unreadable() {\n  '"$IPW_DENY_LINE"$'\n}\n' $'patch_source_unreadable() {\n  return 0\n}\n'; then
  ip_deny_control ip-13 "$M" "git apply $IPW/missing.patch"
  ip_deny_control ip-13 "$M" "git apply <(cat $IPW_P)"
fi
M="$MUT_D/mut-ip14.sh"   # remove the perl -i-in-flag-cluster write-verb arm
make_mutant "$M" python3 "$MUT_REPL" 're:    perl\)\n      # -i anywhere in a short-flag cluster.*?\n      ;;\n' '' \
  && ip_deny_control ip-14 "$M" "perl -pi -e 's/x/y/' hooks.json"
M="$MUT_D/mut-ip15.sh"   # remove dd's of= operand check
make_mutant "$M" python3 "$MUT_REPL" $'      of=*) is_protected_path_arg "${dd_w#of=}" && '"$IPW_DENY_LINE"$' ;;\n' '' \
  && ip_deny_control ip-15 "$M" "dd of=hooks.json"
M="$MUT_D/mut-ip16.sh"   # remove the rsync last-operand check
make_mutant "$M" python3 "$MUT_REPL" $'  is_protected_path_arg "${SA_POS[$((rs_n - 1))]}" && '"$IPW_DENY_LINE"$'\n' '' \
  && ip_deny_control ip-16 "$M" "rsync a hooks.json"
M="$MUT_D/mut-ip17.sh"   # remove the interpreter one-liner code-string scan (python)
make_mutant "$M" python3 "$MUT_REPL" $'    python|python[0-9]*) check_interpreter_one_liner python ;;\n' '' \
  && ip_deny_control ip-17 "$M" "python3 -c \"open('hooks.json','w').write('x')\""
M="$MUT_D/mut-ip18.sh"   # also honor the opt-out from a leading VAR=val word of the command
if make_mutant "$M" python3 "$MUT_REPL" $'  [ "${#words[@]}" -gt 0 ] || return 0\n' \
  $'  [ "${#words[@]}" -gt 0 ] || return 0\n  local mw; for mw in "${words[@]}"; do case "$mw" in LOOMWRIGHT_ALLOW_GATE_CONFIG_EDITS=1) return 0 ;; [A-Za-z_]*=*) : ;; *) break ;; esac; done\n'; then
  ipw_flipped=0; ipw_total=0
  for ipw_c in "${IPW_PREFIX[@]}"; do
    ipw_total=$((ipw_total + 1))
    [ "$(bash_rc_scrubbed "$M" "$D" "$SID" "LOOMWRIGHT_ALLOW_GATE_CONFIG_EDITS=1 $ipw_c")" != 2 ] && ipw_flipped=$((ipw_flipped + 1))
  done
  [ "$ipw_flipped" = "$ipw_total" ] && ok "(ip-18) mutation control: honoring an inline VAR=val opt-out flips every inline-prefix deny leg ($ipw_flipped/$ipw_total)" \
    || no "(ip-18) mutation control: only $ipw_flipped/$ipw_total inline-prefix deny legs flipped"
fi
M="$MUT_D/mut-ip19.sh"   # the patch-verb arm denies unconditionally
if make_mutant "$M" python3 "$MUT_REPL" $'judge_patch_file() {\n' $'judge_patch_file() {\n  '"$IPW_DENY_LINE"$'\n'; then
  for ipw_c in "git apply $IPW_R" "git am $IPW_R" "patch -p1 -i $IPW_R"; do ip_allow_control ip-19 "$M" "$ipw_c"; done
fi
M="$MUT_D/mut-ip20.sh"   # the restore and checkout pathspec arms deny unconditionally
if make_mutant "$M" python3 "$MUT_REPL" \
  $'      checkout) check_git_pathspec_writer "$subcmd_idx" ;;\n' "      checkout) $IPW_DENY_LINE ;;"$'\n' \
  $'      restore) check_git_pathspec_writer "$subcmd_idx" ;;\n' "      restore) $IPW_DENY_LINE ;;"$'\n'; then
  ip_allow_control ip-20 "$M" "git restore README.md"
  ip_allow_control ip-20 "$M" "git checkout -- README.md"
fi
M="$MUT_D/mut-ip21.sh"   # the perl -i arm denies unconditionally
make_mutant "$M" python3 "$MUT_REPL" $'    perl)\n      # -i anywhere in a short-flag cluster' $'    perl)\n      '"$IPW_DENY_LINE"$'\n      # -i anywhere in a short-flag cluster' \
  && ip_allow_control ip-21 "$M" "perl -pi -e 's/x/y/' README.md"
M="$MUT_D/mut-ip22.sh"   # the dd arm denies unconditionally
make_mutant "$M" python3 "$MUT_REPL" $'    dd) check_dd_writer ;;\n' "    dd) $IPW_DENY_LINE ;;"$'\n' \
  && ip_allow_control ip-22 "$M" "dd of=/tmp/x"
M="$MUT_D/mut-ip23.sh"   # the rsync arm denies unconditionally
make_mutant "$M" python3 "$MUT_REPL" $'    rsync) check_rsync_writer ;;\n' "    rsync) $IPW_DENY_LINE ;;"$'\n' \
  && ip_allow_control ip-23 "$M" "rsync a /tmp/b"
M="$MUT_D/mut-ip24.sh"   # the interpreter one-liner arm denies unconditionally
make_mutant "$M" python3 "$MUT_REPL" $'    python|python[0-9]*) check_interpreter_one_liner python ;;\n' "    python|python[0-9]*) $IPW_DENY_LINE ;;"$'\n' \
  && ip_allow_control ip-24 "$M" 'python3 -c "print(1)"'
M="$MUT_D/mut-ip25.sh"   # the tokenizer no longer splits an attached `<` off its word
make_mutant "$M" python3 "$MUT_REPL" $'      \'<\')\n        # an input redirect' $'      \'<NOPE\')\n        # an input redirect' \
  && ip_deny_control ip-25 "$M" "git apply<$IPW_P"
M="$MUT_D/mut-ip26.sh"   # rsync judges only its last operand again
make_mutant "$M" python3 "$MUT_REPL" $'  while [ "$rs_k" -lt "$((rs_n - 1))" ]; do\n' $'  while false; do\n' \
  && ip_deny_control ip-26 "$M" "rsync src hooks.json --max-delete 5"
M="$MUT_D/mut-ip27.sh"   # patch header lines are no longer stripped of leading blanks
make_mutant "$M" python3 "$MUT_REPL" $'    jp_line="${jp_line#"${jp_line%%[![:blank:]]*}"}"\n' '' \
  && ip_deny_control ip-27 "$M" "git apply $IPW_I"
M="$MUT_D/mut-ip28.sh"   # git am no longer refuses an encoded mailbox
if make_mutant "$M" python3 "$MUT_REPL" $'    if [ "$jp_sub" = am ]; then\n' $'    if false; then\n'; then
  ip_deny_control ip-28 "$M" "git am $IPW_B"
  ip_deny_control ip-28 "$M" "git am $IPW_Q"
fi
M="$MUT_D/mut-ip29.sh"   # patch with a third operand is no longer refused
make_mutant "$M" python3 "$MUT_REPL" $'  if [ "${#SA_POS[@]}" -gt 2 ]; then\n' $'  if false; then\n' \
  && ip_deny_control ip-29 "$M" "patch --new-value-opt X $IPW_R $IPW_P"
M="$MUT_D/mut-ip30.sh"   # a C-quoted header path with a `\` escape is judged as written
make_mutant "$M" python3 "$MUT_REPL" 're:\*\x27"\x27\*\x27\x5c\x27\*\) patch_source_unreadable; return 0 ;;' '*NOPE*) patch_source_unreadable; return 0 ;;' \
  && ip_deny_control ip-30 "$M" "git apply $IPW_E"
M="$MUT_D/mut-ip31.sh"   # the one-liner scan stops at a bare fd word before a redirect
make_mutant "$M" python3 "$MUT_REPL" $'          \'>\'|\'>>\'|\'>|\'|\'<\'|\'<<\'|\'<<<\') continue ;;\n' '' \
  && ip_deny_control ip-31 "$M" "python3 2>/dev/null -c \"open('hooks.json','w')\""
M="$MUT_D/mut-ip32.sh"   # the one-liner scan stops at an input redirect
make_mutant "$M" python3 "$MUT_REPL" $'      \'>\'|\'>>\'|\'>|\'|\'<\'|\'<<\'|\'<<<\') io_i=$((io_i + 1)); continue ;;\n' $'      \'>\'|\'>>\'|\'>|\') io_i=$((io_i + 1)); continue ;;\n' \
  && ip_deny_control ip-32 "$M" "python3 </dev/null -c \"open('hooks.json','w')\""
M="$MUT_D/mut-ip33.sh"   # `---`/`+++` header lines need a space again (a tab is missed)
make_mutant "$M" python3 "$MUT_REPL" $'      \'---\'[[:blank:]]*|\'+++\'[[:blank:]]*|\'***\'[[:blank:]]*)\n' $'      \'--- \'*|\'+++ \'*|\'*** \'*)\n' \
  && ip_deny_control ip-33 "$M" "git apply $IPW_T"
M="$MUT_D/mut-ip34.sh"   # an input redirect's word becomes an operand again
make_mutant "$M" python3 "$MUT_REPL" $'      \'<\'|\'<<\'|\'<<<\') sa_hold=""; SA_STDIN=1; sa_i=$((sa_i + 1)); continue ;;\n' '' \
  && ip_allow_control ip-34 "$M" "rsync a /tmp/b <hooks.json"
M="$MUT_D/mut-ip35.sh"   # an `Index:` header needs a space again
make_mutant "$M" python3 "$MUT_REPL" $'      \'Index:\'*) jp_rest="${jp_line#Index:}" ;;\n' $'      \'Index: \'*) jp_rest="${jp_line#Index: }" ;;\n' \
  && ip_deny_control ip-35 "$M" "git apply $IPW_X"
M="$MUT_D/mut-ip36.sh"   # git am no longer refuses a format=flowed mailbox
make_mutant "$M" python3 "$MUT_REPL" $'      [[ ${jp_line%$\'\\r\'} =~ $GUARD_AM_FLOWED_RE ]] && { patch_source_unreadable; return 0; }\n' '' \
  && ip_deny_control ip-36 "$M" "git am $IPW_F"
M="$MUT_D/mut-ip37.sh"   # git am no longer refuses a StGIT series file
make_mutant "$M" python3 "$MUT_REPL" $'        \'# This series applies on GIT commit\'*) patch_source_unreadable; return 0 ;;\n' '' \
  && ip_deny_control ip-37 "$M" "git am $IPW_S"
M="$MUT_D/mut-ip38.sh"   # git am accepts any --patch-format value
make_mutant "$M" python3 "$MUT_REPL" $'        --patch-format=*) patch_source_unreadable; return 0 ;;\n' '' \
  && ip_deny_control ip-38 "$M" "git am --patch-format=stgit-series $IPW_R"
M="$MUT_D/mut-ip39.sh"   # rsync no longer judges <dest>/<source name> for a directory destination
make_mutant "$M" python3 "$MUT_REPL" $'              */) is_protected_path_arg "${rs_d%/}/$rs_name" && deny_variant bash "protected configuration write" ;;\n' '' \
  && ip_deny_control ip-39 "$M" "rsync /tmp/evil/hooks.json $IPW/nodir/"
M="$MUT_D/mut-ip40.sh"   # rsync no longer walks a source directory
make_mutant "$M" python3 "$MUT_REPL" $'        rsync_judge_tree "$rs_s" "${rs_d%/}" "$rs_name"\n' '' \
  && ip_deny_control ip-40 "$M" "rsync -a $IPW_EVIL/ $IPW_DST/"
M="$MUT_D/mut-ip41.sh"   # (a) a newline inside double quotes splits the simple command again
make_mutant "$M" python3 "$MUT_REPL" $'    if [ "$in_dq" -eq 1 ]; then\n      buf+="$c"\n' $'    if [ "$in_dq" -eq 1 ]; then\n      if [ "$c" = $\'\\n\' ]; then out+=("$buf"); flags+=("-"); buf=""; i=$((i + 1)); continue; fi\n      buf+="$c"\n' \
  && ip_allow_control ip-41 "$M" "$HD_R1"
M="$MUT_D/mut-ip42.sh"   # (b) here-doc bodies are never left out
make_mutant "$M" python3 "$MUT_REPL" $'          if [ "$ss_hd_bad" -ne 0 ] || [ "$ss_skip" -ne 1 ]; then\n' $'          if true; then\n' \
  && ip_allow_control ip-42 "$M" "$HD_R2"
M="$MUT_D/mut-ip43.sh"   # (b) every command counts as a non-executing consumer
make_mutant "$M" python3 "$MUT_REPL" $'consumer_context_ok() {\n' $'consumer_context_ok() {\n  return 0\n' \
  && ip_deny_control ip-43 "$M" "${HD_DENY[0]}"
M="$MUT_D/mut-ip44.sh"   # (b) a pipe after the here-doc operator no longer stops the skip
make_mutant "$M" python3 "$MUT_REPL" $'          [ "${#ss_hd[@]}" -gt 0 ] && ss_hd_bad=1\n' '' \
  && ip_deny_control ip-44 "$M" "${HD_DENY[2]}"
M="$MUT_D/mut-ip45.sh"   # (b) a multi-line consumer piped on is treated as data
make_mutant "$M" python3 "$MUT_REPL" $'  if [ "$2" != P ] && [ "$GUARD_HD_SKIP_OK" = 1 ]' $'  if [ "$GUARD_HD_SKIP_OK" = 1 ]' \
  && ip_deny_control ip-45 "$M" "${HD_DENY[4]}"
M="$MUT_D/mut-ip46.sh"   # (b) redefining a consumer name no longer turns the skip off
make_mutant "$M" python3 "$MUT_REPL" $'heredoc_env_ok() {\n' $'heredoc_env_ok() {\n  return 0\n' \
  && ip_deny_control ip-46 "$M" "${HD_DENY[8]}"
M="$MUT_D/mut-ip47.sh"   # remove the checkout-index arm
make_mutant "$M" python3 "$MUT_REPL" 're:      checkout-index\)\n.*?\n        ;;\n' '' \
  && ip_deny_control ip-47 "$M" "git checkout-index -f -- hooks.json"
M="$MUT_D/mut-ip48.sh"   # (b) text after a here-doc body is no longer read as a new command
make_mutant "$M" python3 "$MUT_REPL" 're:        if \[ -n "\$ct_tail" \]; then\n.*?\n        fi\n' '' \
  && ip_deny_control ip-48 "$M" "${HD_DENY[13]}"
M="$MUT_D/mut-ip49.sh"   # (b) a $'…' string is read as a plain '…' string
make_mutant "$M" python3 "$MUT_REPL" $'          ct_sq[$ct_cur]=2; ct_text[$ct_cur]+="\\$\'"; ct_i=$((ct_i + 2)); continue\n' $'          ct_sq[$ct_cur]=1; ct_text[$ct_cur]+="\\$\'"; ct_i=$((ct_i + 2)); continue\n' \
  && ip_deny_control ip-49 "$M" "${HD_DENY[14]}"
M="$MUT_D/mut-ip50.sh"   # (c) the splitter skips an unquoted body that bash expands
make_mutant "$M" python3 "$MUT_REPL" $'            [ "$HD_SCAN_CLEAN" = 1 ] || ss_skip=0\n' '' \
  && ip_deny_control ip-50 "$M" "${HD_DENY[20]}"
M="$MUT_D/mut-ip51.sh"   # (c) consumer_text_ok skips an unquoted body that bash expands
make_mutant "$M" python3 "$MUT_REPL" $'          [ "$HD_SCAN_CLEAN" = 1 ] || return 1\n' '' \
  && ip_deny_control ip-51 "$M" "${HD_DENY[37]}"
M="$MUT_D/mut-ip52.sh"   # (c) every delimiter reads as unquoted
make_mutant "$M" python3 "$MUT_REPL" 're:    \*\[[^\n]*\]\*\) HD_QUOTED=1 ;;\n' '' \
  && ip_allow_control ip-52 "$M" "$HD_R6"
M="$MUT_D/mut-ip53.sh"   # (d) a line that only begins with the delimiter no longer ends the scan
make_mutant "$M" python3 "$MUT_REPL" $'      "$2"*) return 0 ;;\n' '' \
  && ip_deny_control ip-53 "$M" "${HD_DENY[27]}"
M="$MUT_D/mut-ip54.sh"   # (d) the splitter skips a body whose delimiter it never found
make_mutant "$M" python3 "$MUT_REPL" $'              ss_skip=0; ss_rest=""; break\n' $'              ss_rest=""; break\n' \
  && ip_deny_control ip-54 "$M" "${HD_DENY[30]}"
M="$MUT_D/mut-ip55.sh"   # (e) an unskipped body is parsed as shell again, so its quotes join later lines
make_mutant "$M" python3 "$MUT_REPL" $'            while [ -n "$ss_body" ]; do\n' $'            ss_rest="${s:$((i + 1))}"; ss_body=""\n            while [ -n "$ss_body" ]; do\n' \
  && ip_deny_control ip-55 "$M" "${HD_DENY[28]}"

# Benign-allow sweep: every guard mutant above still allows a benign command
# with rc exactly 0 in the armed session — a mutant that denied everything
# (e.g. a missing sibling read as guard_unavailable) would make its "no longer
# allows" control pass vacuously and its "no longer denies" control fail for
# the wrong reason.
benign_total=0; benign_bad=""
for M in "$MUT_D"/mut-*.sh "$MUT_D"/lib-mut-*/guard-test-integrity.sh; do
  [ -f "$M" ] || continue
  benign_total=$((benign_total + 1))
  rc="$(mut_rc "$M" "$D" "$SID" 'ls -la')"
  [ "$rc" = 0 ] || benign_bad="$benign_bad ${M#"$MUT_D"/}(rc=$rc)"
done
[ "$benign_total" -gt 0 ] && [ -z "$benign_bad" ] \
  && ok "benign-allow sweep: all $benign_total guard mutants allow 'ls -la' with rc 0" \
  || no "benign-allow sweep: $benign_total mutants, not allowing:$benign_bad"

rm -f /tmp/.guard-test-stderr.$$
rm -rf "$IPW" "$IPW_OTHER" "$IPW_UNARMED" "$IPW_FOREIGN" "$IPW_UNARMED_HD"
rm -rf "$D" "$EMPTY_D" "$FOREIGN_D" "$ARM_D" "$PRUNE_D" "$CONC_D" "$MUT_D" "$CONFTEST_D"

echo "RESULT: $pass passed, $fail failed"
[ "$fail" -eq 0 ] || exit 1
exit 0
