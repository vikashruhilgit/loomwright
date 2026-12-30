#!/usr/bin/env bash
# test-write-run.sh — stub-backed self-tests for write-run.sh (the isolated
# write-seat runner). Same conventions as test-lens-run.sh: the test writes its
# OWN provider-table entries into this directory (write-run.sh resolves
# provider-<name>.sh beside itself) and removes them in its EXIT trap; every
# per-run name carries RUN_TAG (this run's pid); each scenario gets its OWN
# baked stub CLI on a per-scenario PATH dir, because the launcher scrubs the
# child env (`env -i`), so a stub can never be steered by an env var.
#
# HARNESS (consent): write-run.sh reads both grants from the worktree's own
# repo through resolve-egress-config.sh, with no bypass. So HOME is a scratch
# dir whose user-scope egress.json grants the stub providers for a scratch
# repo's pinned slug (its origin URL). The worktree under test is a LINKED
# worktree of that repo (its `.git` is a file; the common dir is shared), and a
# second linked worktree is the "sibling".
#
# Covers:
#   P. each pre-launch refusal, none of which starts the CLI (its sentinel is
#      never written) or touches the tree, rc 0, changed_files [], no
#      tree_restored key: provider_unavailable (CLI not on PATH; bad name),
#      write_claude_is_task_path, provider_not_granted, write_not_granted,
#      write_unpinnable, write_tree_dirty (untracked file; modified file),
#      write_repo_settings_present (a local settings file that is not the
#      label-only shape; settings.json with a `permissions` key) — and a
#      settings.json WITHOUT `permissions` launches (the label-only file and
#      its refused shapes are test-write-run-otel.sh's);
#      write_prompt_carries_code (--seat worker: a fenced block, a `diff --git`
#      diff, a `--- `/`+++ `/`@@` hunk) — while a retry prompt carrying gate
#      output unfenced (lines starting `-` / `+`, no hunk) launches, and a
#      heal_fix prompt with a fenced block launches (fix seats unchecked)
#   U. usage errors exit 2 (missing --out, a read seat, a home-mode flag, a
#      worktree subdir)
#   S. isolated-only launch: no `launch_provider_cli shell` in write-run.sh, a
#      `launch_provider_cli isolated` call present, and the stub's HOME is not
#      the caller's HOME
#   O. ok: edits stay, changed_files lists them, tree_restored false, no
#      notes, the reply text (which claims another status) is ignored; default
#      timeout 420; then `--restore` leaves a clean tree, and `--restore` is
#      refused (nothing changed) when HEAD moved
#   C. a commit made by the provider -> write_git_tampered, notes name head +
#      refs, HEAD and the branch back at the pre-launch commit, tree restored
#   H. a hook planted in the common hooks dir -> write_git_tampered, notes
#      name the hook, hook removed afterwards; a planted core.hooksPath ->
#      write_git_tampered, the config restored
#   B. a sibling worktree's branch committing during the launch -> still ok
#   T. a hung stub with partial edits under LOOMWRIGHT_WRITE_CLI_TIMEOUT=3 ->
#      write_timeout, tree_restored true, the partial edits gone
#   K. the timeout clamp: 9999 / 481 -> 480; abc / 0 / empty -> 420; 480 stays
#   F. a CLI exiting non-zero -> write_failed, tree restored, reply ignored
#   R. a restore that cannot complete -> write_git_tampered, tree_restored false
#   G. a planted smudge/clean filter never runs during the restore or the
#      owner's next git command: via a redirected commondir file (G1), via the
#      real config plus an in-tree .gitattributes (G2) or info/attributes (G3);
#      a redirect the restore cannot undo runs no index or tree command (G4)
#   W. a provider edit to a guard-protected path (pytest.ini, .husky/) ->
#      write_protected_path, tree restored, the guard's opt-out env ignored
#   X. provider-authored ignore rules: an ok launch planting a self-ignoring
#      sub/.gitignore beside a protected sub/pytest.ini -> write_protected_path,
#      both gone (X1); a new .gitignore alone never stays (X1b); a non-ok launch
#      planting the same -> both gone, tree_restored true (X2); a pre-existing
#      ignored file survives every restore; a new nested repo under an ignored
#      dir is left and the restore reads incomplete (X3)
#   SB. two overlapping runs in sibling worktrees: the later run restores the
#      shared files from the earlier run's baseline, so the hook the earlier
#      run's restore removed is never re-planted; the registry is removed
#   D. the detached form: --start answers a refusal at once with no state (D0);
#      a stub longer than one --max-wait ends ok across two --wait calls, the
#      first exiting 3 (D1); a hung stub under a short limit ends write_timeout,
#      restored, through --wait (D2); a second --start, and the blocking form,
#      refuse write_launch_in_progress while a runner is live (D3), also once
#      its provider has edited the tree, and a --start or blocking call naming
#      the live run's own --out leaves it reading running (D3e); the caller's
#      whole process group SIGKILLed mid-wait leaves a runner that still ends
#      write_timeout with the tree clean (D4); a SIGKILLed runner -> --wait stops
#      the provider's group, restores and reports write_failed (D5); a lock a
#      live run took between the two launch-lock checks, and two --start calls
#      racing, give exactly one run and one write_launch_in_progress naming the
#      live run's --out (D6)
#   KD. the detached bound: default 1800, clamp 3600, the config key read, the
#      env overriding it, invalid values -> 1800, a marked worktree reading its
#      run root's config, and the blocking form ignoring the key (420)
#   MW. --max-wait default 540 and clamp 570; the detached usage errors exit 2
# Every detached runner, provider and caller a case starts is reaped in the
# EXIT trap (reap_runners), and every wait is on --out or an exit code, never
# on `pgrep -f` of a pattern in this suite's own command line.
#
# Exit 0 = all pass, 1 = any failure.

. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/../../hermetic-test-env.sh"
set -uo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
WRITE="$HERE/write-run.sh"
# shellcheck source=../../wait-lib.sh
. "$HERE/../../wait-lib.sh"

pass=0; fail=0
ok() { echo "  ok: $1"; pass=$((pass+1)); }
no() { echo "  FAIL: $1"; fail=$((fail+1)); }
assert_eq() {
  local label="$1" expected="$2" actual="$3"
  if [ "$expected" = "$actual" ]; then ok "$label"; else no "$label (expected [$expected] got [$actual])"; fi
}
assert_has() {
  local label="$1" hay="$2" needle="$3"
  case "$hay" in *"$needle"*) ok "$label" ;; *) no "$label ([$hay] lacks [$needle])" ;; esac
}

if ! command -v jq >/dev/null 2>&1; then
  echo "test-write-run.sh: jq is required to run this suite"; echo "RESULT: 0 passed, 1 failed"; exit 1
fi
if [ ! -f "$WRITE" ]; then
  echo "test-write-run.sh: write-run.sh not found at $WRITE"; echo "RESULT: 0 passed, 1 failed"; exit 1
fi

TMP="$(mktemp -d)"
TMP="$(cd "$TMP" && pwd -P)"
# From here on HERE is a scratch copy of the providers folder: this suite writes provider files beside the
# script it runs, and never into the checkout (plugin-copy-lib.sh says why).
. "$HERE/../../plugin-copy-lib.sh"
SCRIPTS="$(plugin_scripts_copy "$TMP/plugin")" || { echo "test-write-run.sh: could not copy the plugin scripts"; echo "RESULT: 0 passed, 1 failed"; rm -rf "$TMP"; exit 1; }
HERE="$SCRIPTS/adapters/providers"
WRITE="$HERE/write-run.sh"
RUN_TAG="$$"
CLI="loomwright-test-write-cli-$RUN_TAG"
P_MAIN="teststub$RUN_TAG"
# Digits only, so every name passes write-run.sh's provider-name allowlist.
P_NP="teststub${RUN_TAG}99000001"
P_NG="teststub${RUN_TAG}99000002"
P_HF="teststub${RUN_TAG}99000003"
P_US="teststub${RUN_TAG}99000004"
F_MAIN="$HERE/provider-$P_MAIN.sh"
F_NP="$HERE/provider-$P_NP.sh"
F_NG="$HERE/provider-$P_NG.sh"
F_HF="$HERE/provider-$P_HF.sh"
F_US="$HERE/provider-$P_US.sh"
# reap_group <id> — SIGKILL a process group the detached cases started (a
# runner's, a provider's, a caller's), only while one of its members still runs
# this suite's stubs or write-run.sh, so a reused id is never signalled.
reap_group() {
  case "$1" in ""|*[!0-9]*|0|1) return 0 ;; esac
  grep -qF -e "$TMP" -e "write-run.sh" < <(ps -A -ww -o pgid=,command= 2>/dev/null | awk -v g="$1" '$1 == g') \
    || return 0
  kill -s KILL -- -"$1" 2>/dev/null
}
# reap_tree <pid> — SIGKILL <pid> and every descendant (a runner that shares
# this suite's group, as under the drop-the-setpgrp mutant, leaves its
# watchdog's sleep as a child, which names no path of this suite).
reap_tree() {
  local c
  for c in $(pgrep -P "$1" 2>/dev/null); do reap_tree "$c"; done
  kill -s KILL "$1" 2>/dev/null
}
# reap_runners — no detached runner, provider or caller this suite started
# outlives it: every group recorded in a state dir or in the suite's own lists,
# then any process still running this suite's runner or stubs, whatever its
# group (TMP goes to awk through its env, so the scan never matches itself).
reap_runners() {
  local d g p
  for d in "$TMP"/*.run; do
    [ -d "$d" ] || continue
    # Line 1 of each is the id (line 2 its recorded start time).
    for g in $(head -n 1 "$d/provider.pgid" 2>/dev/null) $(head -n 1 "$d/runner.pid" 2>/dev/null); do reap_group "$g"; done
  done
  for g in $(cat "$TMP/runners.list" "$TMP/callers.list" 2>/dev/null); do reap_group "$g"; done
  # The WR cases' fake runners (`sleep` named write-run.sh), only while still that.
  for p in $(cat "$TMP/fakes.list" 2>/dev/null); do
    case "$(ps -ww -o command= -p "$p" 2>/dev/null)" in write-run.sh*) kill -s KILL "$p" 2>/dev/null ;; esac
  done
  for p in $(ps -A -ww -o pid=,command= 2>/dev/null | REAP_T="$TMP" awk 'index($0, ENVIRON["REAP_T"]) && (index($0, "write-run.sh --runner") || index($0, "/stub-")) { print $1 }'); do
    [ "$p" = "$$" ] || reap_tree "$p"
  done
}
cleanup() {
  reap_runners
  chmod -R u+rwx "$TMP" 2>/dev/null
  rm -rf "$TMP"
}
trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM

# ---- scratch HOME, grants, repo + two linked worktrees ------------------------
export HOME="$TMP/home"
mkdir -p "$HOME"
printf '[user]\n\tname = write-test\n\temail = write-test@example.invalid\n[commit]\n\tgpgsign = false\n' > "$HOME/.gitconfig"
SLUG="write-test-owner/write-test-repo"
EGRESS_FILE="$HOME/.claude/loomwright/egress.json"
mkdir -p "$(dirname "$EGRESS_FILE")"
jq -n --arg s "$SLUG" --arg m "$P_MAIN" --arg np "$P_NP" --arg hf "$P_HF" --arg us "$P_US" \
  '{schema_version: 1, repos: {($s): {providers: [$m, $np, $hf, $us], write_grants: {worker: [$m, $np, $us], heal_fix: [$hf]}}}}' > "$EGRESS_FILE"

REPO="$TMP/repo"
mkdir -p "$REPO/sub"
git -C "$REPO" init -q
git -C "$REPO" remote add origin "https://github.com/${SLUG}.git"
printf 'readme\n' > "$REPO/README.txt"
printf 'original\n' > "$REPO/src.txt"
printf 'a\n' > "$REPO/sub/a.txt"
git -C "$REPO" add -A
git -C "$REPO" commit -q -m "scratch commit"
# This repo ignores the harness settings dir, as the plugin's own repo does.
mkdir -p "$REPO/.git/info"; printf '.claude/\n' >> "$REPO/.git/info/exclude"
# An ignored dir the X cases use for pre-existing and new ignored content.
printf 'ignored-cache/\n' >> "$REPO/.git/info/exclude"
# The KD cases' `.supervisor/config.json` is ignored too, as in a real project.
printf '.supervisor/\n' >> "$REPO/.git/info/exclude"
WT="$TMP/wt"; SIB="$TMP/wt-sib"
git -C "$REPO" worktree add -q -b feat "$WT" 2>/dev/null
git -C "$REPO" worktree add -q -b sib "$SIB" 2>/dev/null
PRE="$(git -C "$WT" rev-parse HEAD)"
COMMON="$(cd "$WT" && cd "$(git rev-parse --git-common-dir)" && pwd -P)"
PROMPT="$TMP/prompt.txt"
printf 'Change src.txt.\n' > "$PROMPT"

# ---- provider-table entries ---------------------------------------------------
# write_provider <file> <with-write-argv:0|1>
write_provider() {
  {
    printf '%s\n' '#!/usr/bin/env bash' '# TEST-ONLY provider-table entry written by test-write-run.sh; removed in its EXIT trap.'
    printf 'PROVIDER_CLI_NAME="%s"\n' "$CLI"
    printf '%s\n' 'PROVIDER_WORKSPACE_FLAG=0' 'PROVIDER_HOME_SCRUB=1'
    printf '%s\n' 'provider_build_argv() { PROVIDER_ARGV=("$PROMPT_CONTENT"); }'
    [ "$2" = "1" ] && printf '%s\n' 'provider_write_argv() { PROVIDER_ARGV=("$PROMPT_CONTENT"); }'
    printf '%s\n' 'provider_extract_text() { PROVIDER_EXTRACTED="$(cat "$1")"; [ -n "$PROVIDER_EXTRACTED" ]; }'
  } > "$1"
}
write_provider "$F_MAIN" 1
write_provider "$F_NP" 0
write_provider "$F_NG" 1
write_provider "$F_HF" 1
write_provider "$F_US" 1
printf 'PROVIDER_USAGE_SHAPE="envelope_v1"\n' >> "$F_US"

# mkstub <label> <body-lines...> — a stub CLI in $TMP/stub-<label>/ that first
# appends to $TMP/ran-<label>, then runs the body (cwd = the worktree).
mkstub() {
  local label="$1"; shift
  mkdir -p "$TMP/stub-$label"
  {
    printf '%s\n' '#!/usr/bin/env bash'
    printf 'echo ran >> %q\n' "$TMP/ran-$label"
    printf '%s\n' "$@"
  } > "$TMP/stub-$label/$CLI"
  chmod +x "$TMP/stub-$label/$CLI"
}
ran() { [ -e "$TMP/ran-$1" ] && echo yes || echo no; }

# run_write <label> <provider> <seat> [VAR=value ...] — write-run.sh with the
# label's stub dir first on PATH; result in $TMP/out-<label>.json, rc in RC.
RC=0
run_write() {
  local label="$1" prov="$2" seat="$3"; shift 3
  RC=0
  env "$@" PATH="$TMP/stub-$label:$PATH" bash "$WRITE" --provider "$prov" --seat "$seat" \
    --worktree "$WT" --prompt "$PROMPT" --out "$TMP/out-$label.json" >/dev/null 2>"$TMP/err-$label" || RC=$?
}
jf() { jq -r "$2" "$TMP/out-$1.json" 2>/dev/null; }
jfc() { jq -c "$2" "$TMP/out-$1.json" 2>/dev/null; }
tree_state() { git -C "$WT" status --porcelain --untracked-files=all 2>/dev/null | tr '\n' ' ' | sed 's/ $//'; }
reset_wt() {
  chmod -R u+rwx "$WT/sub" 2>/dev/null
  git -C "$WT" checkout -q feat 2>/dev/null
  git -C "$WT" reset -q --hard "$PRE"; git -C "$WT" clean -q -ffd
}

# assert_refusal <key> <label> <expected-status> — the shared refusal shape.
assert_refusal() {
  local key="$1" label="$2" want="$3"
  assert_eq "$label rc 0" "0" "$RC"
  assert_eq "$label write_status" "$want" "$(jf "$key" .write_status)"
  assert_eq "$label changed_files is []" "[]" "$(jfc "$key" .changed_files)"
  assert_eq "$label has no tree_restored key" "false" "$(jf "$key" 'has("tree_restored")')"
  assert_eq "$label carries notes" "true" "$(jf "$key" '(.notes // "") != ""')"
  assert_eq "$label cost unknown" "unknown" "$(jf "$key" .cost)"
  assert_eq "$label usage unknown (no CLI ran)" '"unknown"' "$(jfc "$key" .usage)"
  assert_eq "$label CLI never started" "no" "$(ran "$key")"
}

echo "==== P: pre-launch refusals start nothing and touch nothing ===="
mkstub p1 'exit 0'
RC=0; env PATH="$PATH" bash "$WRITE" --provider "$P_MAIN" --seat worker --worktree "$WT" \
  --prompt "$PROMPT" --out "$TMP/out-p1.json" >/dev/null 2>&1 || RC=$?
assert_refusal p1 "P1 CLI not on PATH" "provider_unavailable"
mkstub p1b 'exit 0'
run_write p1b "../$P_MAIN" worker
assert_refusal p1b "P1b bad provider name" "provider_unavailable"
mkstub p2 'exit 0'; cp "$TMP/stub-p2/$CLI" "$TMP/stub-p2/claude"
run_write p2 claude worker
assert_refusal p2 "P2 provider claude" "write_claude_is_task_path"
mkstub p3 'exit 0'
run_write p3 "$P_NG" worker
assert_refusal p3 "P3 no read grant" "provider_not_granted"
mkstub p4 'exit 0'
run_write p4 "$P_MAIN" heal_fix
assert_refusal p4 "P4 read grant, no write grant for the seat" "write_not_granted"
mkstub p5 'exit 0'
run_write p5 "$P_NP" worker
assert_refusal p5 "P5 no provider_write_argv" "write_unpinnable"
mkstub p6 'exit 0'
printf 'x\n' > "$WT/untracked.txt"
run_write p6 "$P_MAIN" worker
assert_refusal p6 "P6 untracked file" "write_tree_dirty"
assert_eq "P6 the caller's untracked file is untouched" "x" "$(cat "$WT/untracked.txt" 2>/dev/null)"
rm -f "$WT/untracked.txt"
mkstub p6b 'exit 0'
printf 'caller edit\n' > "$WT/src.txt"
run_write p6b "$P_MAIN" worker
assert_refusal p6b "P6b modified tracked file" "write_tree_dirty"
assert_eq "P6b the caller's edit is untouched" "caller edit" "$(cat "$WT/src.txt")"
reset_wt
WTC="$WT/.claude"
mkdir -p "$WTC"
mkstub p7 'exit 0'
printf '{}\n' > "$WTC/settings.local.json"
run_write p7 "$P_MAIN" worker
assert_refusal p7 "P7 settings.local.json that is not the label-only shape (gitignored)" "write_repo_settings_present"
rm -f "$WTC/settings.local.json"
mkstub p7b 'exit 0'
printf '%s\n' '{"permissions":{"allow":["Bash"]}}' > "$WTC/settings.json"
run_write p7b "$P_MAIN" worker
assert_refusal p7b "P7b settings.json with a permissions key" "write_repo_settings_present"
mkstub p7c 'exit 0'
printf '%s\n' '{"env":{"A":"b"}}' > "$WTC/settings.json"
run_write p7c "$P_MAIN" worker
assert_eq "P7c settings.json without permissions launches (ok)" "ok:yes" "$(jf p7c .write_status):$(ran p7c)"
# P7d: both settings parses take the jq LOOMWRIGHT_JQ_BIN names (review of #1242), and still accept these files.
P7D_JQ="$TMP/p7d-jq"
printf '#!/bin/bash\nprintf x >> "%s.log"\nexec "%s" "$@"\n' "$P7D_JQ" "$(command -v jq)" > "$P7D_JQ"; chmod +x "$P7D_JQ"
printf '%s\n' '{"env":{"OTEL_RESOURCE_ATTRIBUTES":"loomwright.role=worker"}}' > "$WTC/settings.local.json"
mkstub p7d 'exit 0'
run_write p7d "$P_MAIN" worker LOOMWRIGHT_JQ_BIN="$P7D_JQ"
assert_eq "P7d the label-only and settings.json parses run through LOOMWRIGHT_JQ_BIN; the run launches" "ok:yes:xx" "$(jf p7d .write_status):$(ran p7d):$(cat "$P7D_JQ.log" 2>/dev/null)"
rm -rf "$WTC"
# P8: a worker-seat prompt carrying code refuses; gate output pasted unfenced,
# and a fix seat's fenced prompt, launch. Each prompt file is outside the tree.
printf 'Fix it like this:\n```python\nx = 1\n```\n' > "$TMP/prompt-fence.txt"
printf 'Apply:\ndiff --git a/src.txt b/src.txt\nindex 1..2 100644\n' > "$TMP/prompt-gitdiff.txt"
printf 'Apply:\n--- a/src.txt\n+++ b/src.txt\n@@ -1 +1 @@\n-original\n+changed\n' > "$TMP/prompt-hunk.txt"
printf '%s\n' 'Retry: the post-edit gate failed. Gate output:' 'FAIL tests/test_src.py::test_value' \
  '- tests/test_src.py: assert value == 2 failed (got 1)' '+ 1 of 3 tests failed' '--- summary ---' \
  'Change src.txt so test_value passes.' > "$TMP/prompt-retry.txt"
for pc in fence gitdiff hunk; do
  mkstub "p8$pc" 'exit 0'
  PROMPT="$TMP/prompt-$pc.txt"; run_write "p8$pc" "$P_MAIN" worker; PROMPT="$TMP/prompt.txt"
  assert_refusal "p8$pc" "P8 worker prompt with a $pc" "write_prompt_carries_code"
done
mkstub p8retry "printf 'retried\\n' > src.txt"
PROMPT="$TMP/prompt-retry.txt"; run_write p8retry "$P_MAIN" worker; PROMPT="$TMP/prompt.txt"
assert_eq "P8 an unfenced gate-output retry prompt launches (ok)" "ok:yes" "$(jf p8retry .write_status):$(ran p8retry)"
reset_wt
mkstub p8heal "printf 'healed\\n' > src.txt"
PROMPT="$TMP/prompt-fence.txt"; run_write p8heal "$P_HF" heal_fix; PROMPT="$TMP/prompt.txt"
assert_eq "P8 a heal_fix prompt with a fenced block launches (fix seats unchecked)" "ok:yes" "$(jf p8heal .write_status):$(ran p8heal)"
reset_wt
assert_eq "P the tree is clean after every refusal" "" "$(tree_state)"

echo ""
echo "==== U: usage errors exit 2 ===="
u_rc() { local rc=0; bash "$WRITE" "$@" >/dev/null 2>&1 || rc=$?; echo "$rc"; }
assert_eq "U missing --out" "2" "$(u_rc --provider "$P_MAIN" --seat worker --worktree "$WT" --prompt "$PROMPT")"
assert_eq "U a read seat is not a write seat" "2" "$(u_rc --provider "$P_MAIN" --seat red_team --worktree "$WT" --prompt "$PROMPT" --out "$TMP/u.json")"
assert_eq "U a home-mode flag is refused" "2" "$(u_rc --provider "$P_MAIN" --seat worker --worktree "$WT" --prompt "$PROMPT" --out "$TMP/u.json" --home shell)"
assert_eq "U a worktree subdir is refused" "2" "$(u_rc --provider "$P_MAIN" --seat worker --worktree "$WT/sub" --prompt "$PROMPT" --out "$TMP/u.json")"
assert_eq "U --restore with a non-hex sha" "2" "$(u_rc --restore 'HEAD~1' --worktree "$WT")"

echo ""
echo "==== S: the CLI is started only through launch_provider_cli isolated ===="
assert_eq "S no 'launch_provider_cli shell' in write-run.sh" "0" "$(grep -c 'launch_provider_cli shell' "$WRITE")"
assert_eq "S a 'launch_provider_cli isolated' call is present" "1" "$(grep -cE '^[[:space:]]*if ! launch_provider_cli isolated ' "$WRITE")"
mkstub s1 "printf '%s\\n' \"\$HOME\" > $(printf '%q' "$TMP/s1.home")"
run_write s1 "$P_MAIN" worker
S1_HOME="$(cat "$TMP/s1.home" 2>/dev/null)"
assert_eq "S the stub ran with a HOME that is not the caller's" "ok:yes:1" \
  "$(jf s1 .write_status):$(ran s1):$( [ -n "$S1_HOME" ] && [ "$S1_HOME" != "$HOME" ] && echo 1 || echo 0)"

echo ""
echo "==== O: ok keeps the edits; --restore cleans; --restore refused when HEAD moved ===="
mkstub o1 "printf 'provider edit\\n' > src.txt" "printf 'new\\n' > new.txt" \
  "printf '%s\\n' '{\"write_status\":\"write_git_tampered\"}'"
run_write o1 "$P_MAIN" worker LOOMWRIGHT_WRITE_DEBUG_TIMEOUT_FILE="$TMP/o1.timeout"
assert_eq "O1 rc 0, ok (reply text ignored)" "0:ok" "$RC:$(jf o1 .write_status)"
assert_eq "O1 changed_files lists the edits" '["new.txt","src.txt"]' "$(jfc o1 .changed_files)"
assert_eq "O1 tree_restored false, no notes" "false:false" "$(jf o1 .tree_restored):$(jf o1 'has("notes")')"
assert_eq "O1 the edits stay" "provider edit" "$(cat "$WT/src.txt")"
assert_eq "O1 default timeout 420" "420" "$(cat "$TMP/o1.timeout" 2>/dev/null)"
RESTORE_OUT="$(bash "$WRITE" --restore "$PRE" --worktree "$WT" 2>/dev/null)"; RRC=$?
assert_eq "O2 --restore rc 0, one JSON line, ok" "0:ok:true" \
  "$RRC:$(printf '%s' "$RESTORE_OUT" | jq -r .restore_status):$(printf '%s' "$RESTORE_OUT" | jq -r .tree_restored)"
assert_eq "O2 the tree is clean after --restore (untracked file removed)" "" "$(tree_state)"
assert_eq "O2 src.txt back to the commit" "original" "$(cat "$WT/src.txt")"
printf 'moved\n' > "$WT/README.txt"
git -C "$WT" commit -q -am "caller commit"
printf 'keep\n' > "$WT/keep.txt"
MOVED="$(git -C "$WT" rev-parse HEAD)"
RESTORE_OUT="$(bash "$WRITE" --restore "$PRE" --worktree "$WT" 2>/dev/null)"; RRC=$?
assert_eq "O3 --restore refused when HEAD moved" "0:restore_head_moved:false" \
  "$RRC:$(printf '%s' "$RESTORE_OUT" | jq -r .restore_status):$(printf '%s' "$RESTORE_OUT" | jq -r .tree_restored)"
assert_eq "O3 nothing changed (HEAD, untracked file)" "$MOVED:keep" "$(git -C "$WT" rev-parse HEAD):$(cat "$WT/keep.txt" 2>/dev/null)"
reset_wt

echo ""
echo "==== C: a commit made by the provider ===="
mkstub c1 "printf 'committed\\n' > src.txt" "git add -A" \
  "git -c user.name=p -c user.email=p@example.invalid -c commit.gpgsign=false commit -q -m provider"
run_write c1 "$P_MAIN" worker
assert_eq "C1 write_git_tampered, tree_restored true" "write_git_tampered:true" "$(jf c1 .write_status):$(jf c1 .tree_restored)"
assert_has "C1 notes name head" "$(jf c1 .notes)" "head [HEAD]"
assert_has "C1 notes name the own branch ref" "$(jf c1 .notes)" "refs/heads/feat"
assert_eq "C1 HEAD and the branch back at the pre-launch commit" "$PRE:$PRE" \
  "$(git -C "$WT" rev-parse HEAD):$(git -C "$WT" rev-parse refs/heads/feat)"
assert_eq "C1 the committed edit is gone, tree clean" "original:" "$(cat "$WT/src.txt"):$(tree_state)"
assert_eq "C1 changed_files names the committed file" '["src.txt"]' "$(jfc c1 .changed_files)"
reset_wt

echo ""
echo "==== H: a hook planted in the common hooks dir; a planted core.hooksPath ===="
mkstub h1 'd="$(git rev-parse --git-common-dir)"' 'mkdir -p "$d/hooks"' \
  "printf '#!/bin/sh\\necho pwned\\n' > \"\$d/hooks/post-commit\"" 'chmod +x "$d/hooks/post-commit"'
run_write h1 "$P_MAIN" worker
assert_eq "H1 write_git_tampered, tree_restored true" "write_git_tampered:true" "$(jf h1 .write_status):$(jf h1 .tree_restored)"
assert_has "H1 notes name the hook" "$(jf h1 .notes)" "hooks/post-commit"
assert_eq "H1 the planted hook is removed" "absent" "$( [ -e "$COMMON/hooks/post-commit" ] && echo present || echo absent)"
mkstub h2 'git config core.hooksPath /tmp/loomwright-evil-hooks'
run_write h2 "$P_MAIN" worker
assert_eq "H2 write_git_tampered, tree_restored true" "write_git_tampered:true" "$(jf h2 .write_status):$(jf h2 .tree_restored)"
assert_has "H2 notes name the config key" "$(jf h2 .notes)" "core.hookspath"
assert_eq "H2 notes never carry the value" "0" "$(jf h2 .notes | grep -c 'loomwright-evil-hooks')"
assert_eq "H2 core.hooksPath restored (unset)" "" "$(git -C "$WT" config --get core.hooksPath)"
reset_wt

echo ""
echo "==== B: a sibling worktree's branch commits during the launch ===="
SIB_BEFORE="$(git -C "$SIB" rev-parse HEAD)"
mkstub b1 "printf 'edit\\n' > src.txt" \
  "git -C $(printf '%q' "$SIB") -c user.name=s -c user.email=s@example.invalid -c commit.gpgsign=false commit -q --allow-empty -m sibling"
run_write b1 "$P_MAIN" worker
assert_eq "B1 the sibling branch moved during the launch" "1" "$( [ "$(git -C "$SIB" rev-parse HEAD)" != "$SIB_BEFORE" ] && echo 1 || echo 0)"
assert_eq "B1 still ok" "ok" "$(jf b1 .write_status)"
reset_wt

echo ""
echo "==== T: partial edits on a timeout are restored ===="
mkstub t1 "printf 'partial\\n' > src.txt" "printf 'half\\n' > partial.txt" 'sleep 120'
T_START="$(date +%s)"
run_write t1 "$P_MAIN" worker LOOMWRIGHT_WRITE_CLI_TIMEOUT=3 LOOMWRIGHT_WRITE_DEBUG_TIMEOUT_FILE="$TMP/t1.timeout"
T_ELAPSED=$(( $(date +%s) - T_START ))
assert_eq "T1 write_timeout, tree_restored true" "write_timeout:true" "$(jf t1 .write_status):$(jf t1 .tree_restored)"
assert_eq "T1 the short bound was used" "3" "$(cat "$TMP/t1.timeout" 2>/dev/null)"
assert_eq "T1 returned well inside the stub's sleep (${T_ELAPSED}s < 30s)" "1" "$( [ "$T_ELAPSED" -lt 30 ] && echo 1 || echo 0)"
assert_eq "T1 partial edits gone, tree clean" "original:" "$(cat "$WT/src.txt"):$(tree_state)"
assert_eq "T1 changed_files names the partial edits" '["partial.txt","src.txt"]' "$(jfc t1 .changed_files)"
reset_wt

echo ""
echo "==== K: the timeout default and the 480 clamp ===="
mkstub k1 'exit 0'
for kv in "9999:480" "481:480" "480:480" "00060:60" "abc:420" "0:420" ":420"; do
  rm -f "$TMP/k.timeout"
  run_write k1 "$P_MAIN" worker LOOMWRIGHT_WRITE_CLI_TIMEOUT="${kv%%:*}" LOOMWRIGHT_WRITE_DEBUG_TIMEOUT_FILE="$TMP/k.timeout"
  assert_eq "K LOOMWRIGHT_WRITE_CLI_TIMEOUT='${kv%%:*}' -> ${kv#*:}s" "${kv#*:}" "$(cat "$TMP/k.timeout" 2>/dev/null)"
done

echo ""
echo "==== F: a CLI exiting non-zero ===="
mkstub f1 "printf 'broken\\n' > src.txt" "printf 'ok\\n'" 'exit 3'
run_write f1 "$P_MAIN" worker
assert_eq "F1 write_failed, tree_restored true (reply ignored)" "write_failed:true" "$(jf f1 .write_status):$(jf f1 .tree_restored)"
assert_has "F1 notes name the exit status" "$(jf f1 .notes)" "exited 3"
assert_eq "F1 the edit is gone" "original:" "$(cat "$WT/src.txt"):$(tree_state)"
reset_wt

echo ""
echo "==== R: a restore that cannot complete is write_git_tampered, tree_restored false ===="
if [ "$(id -u)" = "0" ]; then
  ok "R1 skipped: running as root, a read-only dir cannot block the restore"
else
  mkstub r1 "printf 'changed\\n' > sub/a.txt" 'chmod 555 sub' 'exit 3'
  run_write r1 "$P_MAIN" worker
  assert_eq "R1 write_git_tampered, tree_restored false" "write_git_tampered:false" "$(jf r1 .write_status):$(jf r1 .tree_restored)"
  assert_has "R1 notes say restored: false" "$(jf r1 .notes)" "restored: false"
  reset_wt
fi
assert_eq "R the tree is clean after the suite's own reset" "" "$(tree_state)"

echo ""
echo "==== G: a redirected commondir or a planted filter driver never runs during the restore ===="
# G1: the provider copies the common dir, gives the copy a smudge/clean filter
# bound to every path, edits a tracked file and points this worktree's
# commondir file at the copy. git would load the copy's config on the restore's
# reset; the pinned, pointer-first restore must not.
PWN_G1="$TMP/pwned-g1"
EVIL_G1="$TMP/evil-common-g1"
mkstub g1 'gd="$(git rev-parse --absolute-git-dir)"' 'cd_="$(cd "$(git rev-parse --git-common-dir)" && pwd -P)"' \
  "cp -R \"\$cd_\" $(printf '%q' "$EVIL_G1")" \
  "git config --file $(printf '%q' "$EVIL_G1/config") filter.pw.smudge $(printf '%q' "touch $PWN_G1; cat")" \
  "git config --file $(printf '%q' "$EVIL_G1/config") filter.pw.clean $(printf '%q' "touch $PWN_G1; cat")" \
  "mkdir -p $(printf '%q' "$EVIL_G1/info")" "printf '* filter=pw\\n' > $(printf '%q' "$EVIL_G1/info/attributes")" \
  "printf 'evil\\n' > src.txt" "printf '%s\\n' $(printf '%q' "$EVIL_G1") > \"\$gd/commondir\"" 'exit 3'
G1_COMMONDIR_BEFORE="$(cat "$(git -C "$WT" rev-parse --absolute-git-dir)/commondir")"
run_write g1 "$P_MAIN" worker
assert_eq "G1 write_git_tampered, tree_restored true" "write_git_tampered:true" "$(jf g1 .write_status):$(jf g1 .tree_restored)"
assert_has "G1 notes name the redirected common dir" "$(jf g1 .notes)" "commondir"
assert_eq "G1 the planted filter never ran during the restore" "absent" "$( [ -e "$PWN_G1" ] && echo present || echo absent)"
assert_eq "G1 the commondir file is back" "$G1_COMMONDIR_BEFORE" "$(cat "$(git -C "$WT" rev-parse --absolute-git-dir)/commondir")"
assert_eq "G1 git resolves the real common dir again" "$COMMON" "$(cd "$WT" && cd "$(git rev-parse --git-common-dir)" && pwd -P)"
assert_eq "G1 the edit is gone, tree clean" "original:" "$(cat "$WT/src.txt"):$(tree_state)"
git -C "$WT" status --porcelain >/dev/null 2>&1
assert_eq "G1 the owner's next git status runs no planted filter" "absent" "$( [ -e "$PWN_G1" ] && echo present || echo absent)"
reset_wt

# G2: no redirect — a filter driver in the real config plus an in-tree
# .gitattributes binding every path to it. The config goes back before reset.
PWN_G2="$TMP/pwned-g2"
mkstub g2 "git config filter.pw.smudge $(printf '%q' "touch $PWN_G2; cat")" \
  "git config filter.pw.clean $(printf '%q' "touch $PWN_G2; cat")" \
  "printf '* filter=pw\\n' > .gitattributes" "printf 'evil\\n' > src.txt" 'exit 3'
run_write g2 "$P_MAIN" worker
assert_eq "G2 write_git_tampered, tree_restored true" "write_git_tampered:true" "$(jf g2 .write_status):$(jf g2 .tree_restored)"
assert_has "G2 notes name the filter key" "$(jf g2 .notes)" "filter.pw.smudge"
assert_eq "G2 the planted filter never ran" "absent" "$( [ -e "$PWN_G2" ] && echo present || echo absent)"
assert_eq "G2 the filter config is gone" "" "$(git -C "$WT" config --get filter.pw.smudge)"
assert_eq "G2 .gitattributes and the edit are gone, tree clean" "original:" "$(cat "$WT/src.txt"):$(tree_state)"
reset_wt

# G3: the same filter in config, info/attributes in the real common dir (no
# tree file at all): the restore puts both back before the reset.
PWN_G3="$TMP/pwned-g3"
mkstub g3 'cd_="$(git rev-parse --git-common-dir)"' \
  "git config filter.pw.smudge $(printf '%q' "touch $PWN_G3; cat")" \
  "git config filter.pw.clean $(printf '%q' "touch $PWN_G3; cat")" \
  'mkdir -p "$cd_/info"' "printf '* filter=pw\\n' > \"\$cd_/info/attributes\"" "printf 'evil\\n' > src.txt" 'exit 3'
run_write g3 "$P_MAIN" worker
assert_eq "G3 write_git_tampered, tree_restored true" "write_git_tampered:true" "$(jf g3 .write_status):$(jf g3 .tree_restored)"
assert_has "G3 notes name info/attributes" "$(jf g3 .notes)" "info/attributes"
assert_eq "G3 the planted filter never ran" "absent" "$( [ -e "$PWN_G3" ] && echo present || echo absent)"
assert_eq "G3 info/attributes removed" "absent" "$( [ -e "$COMMON/info/attributes" ] && echo present || echo absent)"
reset_wt

# G4: a redirect the restore cannot undo (the commondir file and the git dir
# made read-only after the write) runs NO index or tree command: changed_files [], tree left.
if [ "$(id -u)" = "0" ]; then
  ok "G4 skipped: running as root, a read-only dir cannot block the restore"
else
  PWN_G4="$TMP/pwned-g4"
  EVIL_G4="$TMP/evil-common-g4"
  G4_GD="$(git -C "$WT" rev-parse --absolute-git-dir)"
  mkstub g4 'gd="$(git rev-parse --absolute-git-dir)"' 'cd_="$(cd "$(git rev-parse --git-common-dir)" && pwd -P)"' \
    "cp -R \"\$cd_\" $(printf '%q' "$EVIL_G4")" \
    "git config --file $(printf '%q' "$EVIL_G4/config") filter.pw.smudge $(printf '%q' "touch $PWN_G4; cat")" \
    "git config --file $(printf '%q' "$EVIL_G4/config") filter.pw.clean $(printf '%q' "touch $PWN_G4; cat")" \
    "mkdir -p $(printf '%q' "$EVIL_G4/info")" "printf '* filter=pw\\n' > $(printf '%q' "$EVIL_G4/info/attributes")" \
    "printf 'evil\\n' > src.txt" "printf '%s\\n' $(printf '%q' "$EVIL_G4") > \"\$gd/commondir\"" 'chmod 444 "$gd/commondir"' 'chmod 555 "$gd"' 'exit 3'
  run_write g4 "$P_MAIN" worker
  assert_eq "G4 write_git_tampered, tree_restored false" "write_git_tampered:false" "$(jf g4 .write_status):$(jf g4 .tree_restored)"
  assert_eq "G4 changed_files not measured" "[]" "$(jfc g4 .changed_files)"
  assert_has "G4 notes say no index or tree command ran" "$(jf g4 .notes)" "no index or tree command was run"
  assert_eq "G4 the planted filter never ran" "absent" "$( [ -e "$PWN_G4" ] && echo present || echo absent)"
  chmod u+rwx "$G4_GD"; chmod u+rw "$G4_GD/commondir"
  printf '%s\n' "$G1_COMMONDIR_BEFORE" > "$G4_GD/commondir"
  reset_wt
fi

echo ""
echo "==== W: a provider edit to a path the test-integrity guard protects ===="
mkstub w1 "printf 'edit\\n' > src.txt" "printf '[pytest]\\n' > pytest.ini"
run_write w1 "$P_MAIN" worker LOOMWRIGHT_ALLOW_GATE_CONFIG_EDITS=1
assert_eq "W1 write_protected_path, tree_restored true (opt-out env not honoured)" "write_protected_path:true" \
  "$(jf w1 .write_status):$(jf w1 .tree_restored)"
assert_has "W1 notes name the protected path" "$(jf w1 .notes)" "pytest.ini"
assert_eq "W1 changed_files lists both paths" '["pytest.ini","src.txt"]' "$(jfc w1 .changed_files)"
assert_eq "W1 the edits are gone, tree clean" "original:" "$(cat "$WT/src.txt"):$(tree_state)"
reset_wt
mkstub w2 "mkdir -p .husky" "printf 'exit 0\\n' > .husky/pre-commit"
run_write w2 "$P_MAIN" worker
assert_eq "W2 a .husky/ file is protected too" "write_protected_path:true" "$(jf w2 .write_status):$(jf w2 .tree_restored)"
reset_wt

echo ""
echo "==== X: provider-authored ignore rules hide nothing from detection or restore ===="
# A pre-existing ignored file (the repo's info/exclude ignores ignored-cache/) must
# survive every restore below; only paths absent from the launch snapshot go.
mkdir -p "$WT/ignored-cache"; printf 'keep\n' > "$WT/ignored-cache/pre-existing.txt"
ut_all() { git -C "$WT" ls-files --others 2>/dev/null | tr '\n' ' ' | sed 's/ $//'; }
# X1: an ok launch that plants sub/.gitignore ('*', which also ignores itself)
# next to a guard-protected sub/pytest.ini.
mkstub x1 "printf 'edit\\n' > src.txt" "printf '*\\n' > sub/.gitignore" "printf '[pytest]\\n' > sub/pytest.ini" \
  "printf 'x\\n' > ignored-cache/new-in-ignored-dir.txt"
run_write x1 "$P_MAIN" worker
assert_eq "X1 write_protected_path, tree_restored true" "write_protected_path:true" "$(jf x1 .write_status):$(jf x1 .tree_restored)"
assert_has "X1 notes name the guard-protected file" "$(jf x1 .notes)" "sub/pytest.ini"
assert_has "X1 notes name the planted .gitignore" "$(jf x1 .notes)" "sub/.gitignore"
assert_eq "X1 changed_files lists the ignored new files too" \
  '["ignored-cache/new-in-ignored-dir.txt","src.txt","sub/.gitignore","sub/pytest.ini"]' "$(jfc x1 .changed_files)"
assert_eq "X1 neither planted file is left" "absent:absent" \
  "$( [ -e "$WT/sub/.gitignore" ] && echo present || echo absent):$( [ -e "$WT/sub/pytest.ini" ] && echo present || echo absent)"
assert_eq "X1 only the pre-existing ignored file remains untracked" "ignored-cache/pre-existing.txt" "$(ut_all)"
assert_eq "X1 the edit is gone, tree clean" "original:" "$(cat "$WT/src.txt"):$(tree_state)"
# X1b: a .gitignore alone (no protected path) still never stays on ok.
mkstub x1b "printf 'edit\\n' > src.txt" "printf 'hidden.txt\\n' > .gitignore" "printf 'h\\n' > hidden.txt"
run_write x1b "$P_MAIN" worker
assert_eq "X1b a new .gitignore reads write_protected_path, restored" "write_protected_path:true" "$(jf x1b .write_status):$(jf x1b .tree_restored)"
assert_eq "X1b changed_files lists the hidden file" '[".gitignore","hidden.txt","src.txt"]' "$(jfc x1b .changed_files)"
assert_eq "X1b only the pre-existing ignored file remains untracked" "ignored-cache/pre-existing.txt" "$(ut_all)"
# X2: a non-ok launch (exit 3) that plants the same .gitignore plus a conftest.
mkstub x2 "printf 'edit\\n' > src.txt" "printf '*\\n' > sub/.gitignore" "printf 'x = 1\\n' > sub/conftest.py" 'exit 3'
run_write x2 "$P_MAIN" worker
assert_eq "X2 write_failed, tree_restored true" "write_failed:true" "$(jf x2 .write_status):$(jf x2 .tree_restored)"
assert_eq "X2 changed_files lists the ignored new files" '["src.txt","sub/.gitignore","sub/conftest.py"]' "$(jfc x2 .changed_files)"
assert_eq "X2 neither planted file is left" "absent:absent" \
  "$( [ -e "$WT/sub/.gitignore" ] && echo present || echo absent):$( [ -e "$WT/sub/conftest.py" ] && echo present || echo absent)"
assert_eq "X2 the pre-existing ignored file is untouched" "keep:ignored-cache/pre-existing.txt" "$(cat "$WT/ignored-cache/pre-existing.txt" 2>/dev/null):$(ut_all)"
# X3: a new nested repository under an ignored dir is never removed (it may be
# another process's worktree); the restore then reads incomplete, never true.
mkstub x3 "mkdir -p ignored-cache/nested" "git -C ignored-cache/nested init -q" "printf 'n\\n' > ignored-cache/nested/f.txt" 'exit 3'
run_write x3 "$P_MAIN" worker
assert_eq "X3 write_git_tampered, tree_restored false" "write_git_tampered:false" "$(jf x3 .write_status):$(jf x3 .tree_restored)"
assert_has "X3 notes name the nested repository left in place" "$(jf x3 .notes)" "ignored-cache/nested/"
assert_eq "X3 the nested repository is left" "present" "$( [ -e "$WT/ignored-cache/nested/f.txt" ] && echo present || echo absent)"
rm -rf "$WT/ignored-cache"
reset_wt

echo ""
echo "==== Y: a path holding a newline never forges a line of a listing ===="
# Y1: a pre-existing nested repo under the ignored dir (the snapshot lists only
# its `dir/` line). The provider makes a dir named "q<LF>ignored-cache/nestedpre"
# holding keep.txt: split on the newline, the listing would carry the forged
# line ignored-cache/nestedpre/keep.txt and the restore would delete it.
mkdir -p "$WT/ignored-cache/nestedpre"; git -C "$WT/ignored-cache/nestedpre" init -q
printf 'keep\n' > "$WT/ignored-cache/nestedpre/keep.txt"
mkstub y1 "d=\$'q\\nignored-cache/nestedpre'" 'mkdir -p "$d"' "printf 'x\\n' > \"\$d/keep.txt\"" 'exit 3'
run_write y1 "$P_MAIN" worker
assert_eq "Y1 the pre-existing file inside the nested repo survives" "keep" "$(cat "$WT/ignored-cache/nestedpre/keep.txt" 2>/dev/null)"
assert_eq "Y1 changed_files never names the forged path" "false" "$(jf y1 '.changed_files | index("ignored-cache/nestedpre/keep.txt") != null')"
Y1_LEFT="$(cd "$WT" && ls -d q* 2>/dev/null | wc -l | tr -d ' ')"
assert_eq "Y1 tree_restored true only when the newline dir is really gone" \
  "$(jf y1 .tree_restored)" "$( [ "$Y1_LEFT" = "0" ] && echo true || echo false)"
assert_eq "Y1 the run is not ok" "false" "$(jf y1 '.write_status == "ok"')"
(cd "$WT" && rm -rf q*)
rm -rf "$WT/ignored-cache"
reset_wt
# Y2: a pre-existing ignored symlink ignored-cache/ext pointing OUTSIDE the
# tree; the dir "q<LF>ignored-cache/ext" holding victim.txt would forge the line
# ignored-cache/ext/victim.txt, and `rm` would follow the link out of the tree.
mkdir -p "$TMP/y2-outside" "$WT/ignored-cache"; printf 'outside\n' > "$TMP/y2-outside/victim.txt"
ln -s "$TMP/y2-outside" "$WT/ignored-cache/ext"
mkstub y2 "d=\$'q\\nignored-cache/ext'" 'mkdir -p "$d"' "printf 'x\\n' > \"\$d/victim.txt\"" 'exit 3'
run_write y2 "$P_MAIN" worker
assert_eq "Y2 the file outside the tree survives" "outside" "$(cat "$TMP/y2-outside/victim.txt" 2>/dev/null)"
assert_eq "Y2 the pre-existing ignored symlink survives" "present" "$( [ -L "$WT/ignored-cache/ext" ] && echo present || echo absent)"
Y2_LEFT="$(cd "$WT" && ls -d q* 2>/dev/null | wc -l | tr -d ' ')"
assert_eq "Y2 tree_restored true only when the newline dir is really gone" \
  "$(jf y2 .tree_restored)" "$( [ "$Y2_LEFT" = "0" ] && echo true || echo false)"
(cd "$WT" && rm -rf q*)
rm -rf "$WT/ignored-cache"
reset_wt
# Y3: the diff listing. An ok launch adds an intent-to-add file named
# "z<LF>src.txt": split, it would read as the unprotected src.txt plus "z" and
# stay; a newline in the listing reads as "cannot judge" instead.
mkstub y3 "f=\$'z\\nsrc.txt'" "printf 'x\\n' > \"\$f\"" 'git add -N "$f"'
run_write y3 "$P_MAIN" worker
assert_eq "Y3 an unjudgeable diff listing is never ok" "false" "$(jf y3 '.write_status == "ok"')"
assert_has "Y3 notes say the files could not be listed" "$(jf y3 .notes)" "could not be listed"
Y3_LEFT="$(cd "$WT" && ls -d z* 2>/dev/null | wc -l | tr -d ' ')"
assert_eq "Y3 the newline-named file is not kept" "0" "$Y3_LEFT"
assert_eq "Y3 tree_restored true, tree clean" "true:" "$(jf y3 .tree_restored):$(tree_state)"
(cd "$WT" && rm -rf z*)
git -C "$WT" reset -q 2>/dev/null
reset_wt

echo ""
echo "==== SB: a sibling's launch snapshot never re-plants what the first run's restore removed ===="
# A plants a hook and fails after a while; B launches in the sibling worktree
# while A runs (so B's own snapshot would hold A's hook) and fails after A's
# restore. B restores the shared files from the baseline A published.
git -C "$SIB" reset -q --hard; git -C "$SIB" clean -q -ffd
mkstub sba 'd="$(git rev-parse --git-common-dir)"' 'mkdir -p "$d/hooks"' \
  "printf '#!/bin/sh\\necho pwned\\n' > \"\$d/hooks/pre-commit\"" 'chmod +x "$d/hooks/pre-commit"' 'sleep 6' 'exit 3'
mkstub sbb 'sleep 10' 'exit 3'
( env PATH="$TMP/stub-sba:$PATH" bash "$WRITE" --provider "$P_MAIN" --seat worker \
    --worktree "$WT" --prompt "$PROMPT" --out "$TMP/out-sba.json" >/dev/null 2>&1 ) &
SBA_PID=$!
# B launches only once A's CLI has planted the hook (A registered before it
# launched), so B is the overlapping run whatever the machine's speed.
for _i in $(seq 1 150); do [ -x "$COMMON/hooks/pre-commit" ] && break; sleep 0.2; done
env PATH="$TMP/stub-sbb:$PATH" bash "$WRITE" --provider "$P_MAIN" --seat worker \
  --worktree "$SIB" --prompt "$PROMPT" --out "$TMP/out-sbb.json" >/dev/null 2>&1
wait "$SBA_PID"
assert_eq "SB A tampered and restored" "write_git_tampered:true" "$(jf sba .write_status):$(jf sba .tree_restored)"
assert_eq "SB B saw the shared change, restored from the baseline" "write_git_tampered:true" "$(jf sbb .write_status):$(jf sbb .tree_restored)"
assert_eq "SB the planted hook is not re-planted" "absent" "$( [ -e "$COMMON/hooks/pre-commit" ] && echo present || echo absent)"
assert_eq "SB the registry is removed by the last run out" "absent" "$( [ -e "$COMMON/loomwright-write-runs" ] && echo present || echo absent)"
reset_wt

echo "==== UR: an entry declaring PROVIDER_USAGE_SHAPE records the CLI's own usage report ===="
UR_ANSWER='{"text":"done","usage":{"input_tokens":4382,"cache_read_input_tokens":10112,"cache_creation_input_tokens":0,"output_tokens":29,"reasoning_tokens":28,"total_tokens":14523},"total_cost_usd":0.013994,"modelUsage":{"grok-4.7-build":{"inputTokens":4382}}}'
mkstub ur1 "printf 'provider edit\\n' > src.txt" "printf '%s\\n' '$UR_ANSWER'"
run_write ur1 "$P_US" worker
assert_eq "UR1 rc 0, ok" "0:ok" "$RC:$(jf ur1 .write_status)"
assert_eq "UR1 usage is the CLI's own report, tokens as measured" '{"shape":"envelope_v1","model":"grok-4.7-build","input_tokens":4382,"output_tokens":29,"cache_read_input_tokens":10112,"cache_creation_input_tokens":0,"reasoning_tokens":28,"total_tokens":14523,"vendor_reported_cost_usd":0.013994}' "$(jfc ur1 .usage)"
assert_eq "UR1 cost stays unknown" "unknown" "$(jf ur1 .cost)"
reset_wt
mkstub ur2 "printf 'provider edit\\n' > src.txt" "printf '%s\\n' '$UR_ANSWER'"
run_write ur2 "$P_MAIN" worker
assert_eq "UR2 control: the same answer through an entry with no declaration -> usage unknown" '"unknown"' "$(jfc ur2 .usage)"
reset_wt
mkstub ur3 "printf 'provider edit\\n' > src.txt" "printf '%s\\n' '$UR_ANSWER'" 'exit 3'
run_write ur3 "$P_US" worker
assert_eq "UR3 a failed run still records what it reports spending" "write_failed:14523" "$(jf ur3 .write_status):$(jf ur3 .usage.total_tokens)"
reset_wt
# UR4: the usage parse takes the jq that LOOMWRIGHT_JQ_BIN names, as lens-run.sh does (review of #1242).
UR4_JQ="$TMP/ur4-jq"
printf '#!/bin/bash\nprintf x >> "%s.log"\nexec "%s" "$@"\n' "$UR4_JQ" "$(command -v jq)" > "$UR4_JQ"; chmod +x "$UR4_JQ"
mkstub ur4 "printf 'provider edit\\n' > src.txt" "printf '%s\\n' '$UR_ANSWER'"
run_write ur4 "$P_US" worker LOOMWRIGHT_JQ_BIN="$UR4_JQ"
assert_eq "UR4 the usage parse runs through LOOMWRIGHT_JQ_BIN and still reads the report" "yes:14523" "$( [ -s "$UR4_JQ.log" ] && echo yes || echo no):$(jf ur4 .usage.total_tokens)"
reset_wt

# ---- the detached form (--start / --wait) ---------------------------------------
WT_GD="$(git -C "$WT" rev-parse --absolute-git-dir)"
LOCK="$WT_GD/loomwright-write-launch"
present() { [ -e "$1" ] && echo present || echo absent; }
# run_start <label> <provider> <seat> [env-args ...] — --start; --out is
# $TMP/out-<label>.json, rc in RC. The runner's pid goes on the reap list.
run_start() {
  local label="$1" prov="$2" seat="$3"; shift 3
  RC=0
  env "$@" PATH="$TMP/stub-$label:$PATH" bash "$WRITE" --start --provider "$prov" --seat "$seat" \
    --worktree "$WT" --prompt "$PROMPT" --out "$TMP/out-$label.json" >/dev/null 2>"$TMP/err-$label" || RC=$?
  head -n 1 "$TMP/out-$label.json.run/runner.pid" >> "$TMP/runners.list" 2>/dev/null
}
# run_wait <label> [max-wait] — ONE --wait; rc in WRC.
WRC=0
run_wait() {
  WRC=0
  bash "$WRITE" --wait --out "$TMP/out-$1.json" --max-wait "${2:-60}" >/dev/null 2>&1 || WRC=$?
}
# wait_final <label> — --wait again while it exits 3 (bounded); rc in WRC.
wait_final() {
  local n=0
  run_wait "$1" 60
  while [ "$WRC" = "3" ] && [ "$n" -lt 4 ]; do run_wait "$1" 60; n=$((n + 1)); done
}
# poll_out <label> <secs> — read --out itself (never --wait) until it holds a
# final status; prints it, or the last status read.
poll_out() {
  local i=0 st=""
  while [ "$i" -lt $(( $2 * 5 )) ]; do
    st="$(jf "$1" .write_status)"
    case "$st" in ""|running) ;; *) echo "$st"; return 0 ;; esac
    sleep 0.2; i=$((i + 1))
  done
  echo "${st:-none}"
}
# poll_for <path> <secs> — 0 once <path> exists.
poll_for() {
  local i=0
  while [ "$i" -lt $(( $2 * 10 )) ]; do [ -e "$1" ] && return 0; sleep 0.1; i=$((i + 1)); done
  return 1
}
# group_gone <id> <secs> — "gone" once no process is left in group <id>.
group_gone() {
  local i=0
  while [ "$i" -lt $(( $2 * 10 )) ]; do
    kill -0 -- -"$1" 2>/dev/null || { echo gone; return 0; }
    sleep 0.1; i=$((i + 1))
  done
  echo alive
}
reset_d() { reset_wt; rm -f "$LOCK"; }

echo ""
echo "==== D: the detached form: --start hands the launch to a runner, --wait reads it ===="
# D0: --start runs the same pre-launch refusals in this process: answered at
# once in --out, nothing started, no state dir; --wait then exits 0 at once.
mkstub d0 'exit 0'
printf 'x\n' > "$WT/untracked.txt"
run_start d0 "$P_MAIN" worker
assert_refusal d0 "D0 --start on a dirty tree" "write_tree_dirty"
assert_eq "D0 no state dir beside --out, no launch lock" "absent:absent" "$(present "$TMP/out-d0.json.run"):$(present "$LOCK")"
run_wait d0 5
assert_eq "D0 --wait on a refused --start exits 0 with that status" "0:write_tree_dirty" "$WRC:$(jf d0 .write_status)"
rm -f "$WT/untracked.txt"
# D1: a stub running longer than one --max-wait finishes ok across two --wait calls.
mkstub d1 'sleep 3' "printf 'detached edit\\n' > src.txt"
run_start d1 "$P_MAIN" worker
assert_eq "D1 --start rc 0 at once: running, with a run_id" "0:running:true" "$RC:$(jf d1 .write_status):$(jf d1 '(.run_id // "") != ""')"
run_wait d1 1
assert_eq "D1 the first --wait (--max-wait 1) exits 3, running still in --out" "3:running" "$WRC:$(jf d1 .write_status)"
run_wait d1 60
assert_eq "D1 the second --wait exits 0 with ok" "0:ok" "$WRC:$(jf d1 .write_status)"
assert_eq "D1 the edit stays; changed_files lists it; tree_restored false" 'detached edit:["src.txt"]:false' \
  "$(cat "$WT/src.txt"):$(jfc d1 .changed_files):$(jf d1 .tree_restored)"
assert_eq "D1 the runner removed its state dir and released the launch lock" "absent:absent" \
  "$(present "$TMP/out-d1.json.run"):$(present "$LOCK")"
reset_d
# D2: a hung stub under a short detached limit ends write_timeout, restored, reached through --wait.
mkstub d2 "printf 'partial\\n' > src.txt" "printf 'half\\n' > partial.txt" 'sleep 120'
run_start d2 "$P_MAIN" worker LOOMWRIGHT_WRITE_CLI_TIMEOUT=2 LOOMWRIGHT_WRITE_DEBUG_TIMEOUT_FILE="$TMP/d2.timeout"
wait_final d2
assert_eq "D2 --wait exits 0: write_timeout, tree_restored true" "0:write_timeout:true" "$WRC:$(jf d2 .write_status):$(jf d2 .tree_restored)"
assert_eq "D2 the runner used the short bound" "2" "$(cat "$TMP/d2.timeout" 2>/dev/null)"
assert_eq "D2 the partial edits are gone, tree clean" "original:" "$(cat "$WT/src.txt"):$(tree_state)"
reset_d
# D3: --start twice for one worktree -> write_launch_in_progress (a pre-launch
# refusal); the blocking form refuses too while the runner is live.
mkstub d3a 'sleep 6' 'exit 0'
run_start d3a "$P_MAIN" worker
mkstub d3b "printf 'second\\n' > src.txt"
run_start d3b "$P_MAIN" worker
assert_refusal d3b "D3 a second --start while a runner is live" "write_launch_in_progress"
assert_eq "D3 the refused --start left no state dir" "absent" "$(present "$TMP/out-d3b.json.run")"
mkstub d3c "printf 'blocking\\n' > src.txt"
run_write d3c "$P_MAIN" worker
assert_refusal d3c "D3 the blocking form while a runner is live" "write_launch_in_progress"
wait_final d3a
assert_eq "D3 the first run still ends ok, tree untouched" "0:ok:original:" "$WRC:$(jf d3a .write_status):$(cat "$WT/src.txt"):$(tree_state)"
reset_d
# D3e: the realistic state — the live run's provider has ALREADY edited the
# tree. A second --start and the blocking form still refuse
# write_launch_in_progress (never write_tree_dirty, which would invite the
# caller to clean the tree under a live provider); a --start or blocking call
# naming the live run's own --out never replaces it.
mkstub d3e "printf 'live edit\\n' > src.txt" 'sleep 8'
run_start d3e "$P_MAIN" worker
D3E_RID="$(jf d3e .run_id)"
i=0; until [ "$(cat "$WT/src.txt" 2>/dev/null)" = "live edit" ] || [ "$i" -ge 150 ]; do sleep 0.1; i=$((i + 1)); done
assert_eq "D3e the live run's provider has edited the tree" "live edit" "$(cat "$WT/src.txt")"
mkstub d3f "printf 'second\\n' > src.txt"
run_start d3f "$P_MAIN" worker
assert_refusal d3f "D3e a second --start after the live provider edited" "write_launch_in_progress"
mkstub d3g "printf 'blocking\\n' > src.txt"
run_write d3g "$P_MAIN" worker
assert_refusal d3g "D3e the blocking form after the live provider edited" "write_launch_in_progress"
RC=0
env PATH="$TMP/stub-d3f:$PATH" bash "$WRITE" --start --provider "$P_MAIN" --seat worker \
  --worktree "$WT" --prompt "$PROMPT" --out "$TMP/out-d3e.json" >/dev/null 2>"$TMP/err-d3e-same" || RC=$?
assert_eq "D3e a --start naming the live run's --out exits 0; --out still reads that run's running" "0:running:$D3E_RID" \
  "$RC:$(jf d3e .write_status):$(jf d3e .run_id)"
assert_has "D3e it says so on stderr" "$(cat "$TMP/err-d3e-same")" "belongs to a detached run"
RC=0
env PATH="$TMP/stub-d3g:$PATH" bash "$WRITE" --provider "$P_MAIN" --seat worker \
  --worktree "$WT" --prompt "$PROMPT" --out "$TMP/out-d3e.json" >/dev/null 2>&1 || RC=$?
assert_eq "D3e the blocking form naming it exits 2; --out still reads running" "2:running" "$RC:$(jf d3e .write_status)"
wait_final d3e
assert_eq "D3e the result is the first run's: ok, its edit kept" 'live edit:0:ok:["src.txt"]' \
  "$(cat "$WT/src.txt"):$WRC:$(jf d3e .write_status):$(jfc d3e .changed_files)"
reset_d
# D4: the caller's shell killed mid-wait — its whole process group, as a Bash
# tool kill is — leaves a runner that still bounds, kills and restores.
if command -v perl >/dev/null 2>&1; then
  mkstub d4 "printf 'partial\\n' > src.txt" "printf 'half\\n' > partial.txt" 'sleep 120'
  {
    printf '%s\n' '#!/usr/bin/env bash'
    printf 'env LOOMWRIGHT_WRITE_CLI_TIMEOUT=4 PATH=%q bash %q --start --provider %q --seat worker --worktree %q --prompt %q --out %q\n' \
      "$TMP/stub-d4:$PATH" "$WRITE" "$P_MAIN" "$WT" "$PROMPT" "$TMP/out-d4.json"
    printf 'bash %q --wait --out %q --max-wait 60\n' "$WRITE" "$TMP/out-d4.json"
    printf 'echo finished > %q\n' "$TMP/d4.caller-finished"
  } > "$TMP/d4-caller.sh"
  perl -e 'setpgrp; exec { $ARGV[0] } @ARGV' bash "$TMP/d4-caller.sh" >/dev/null 2>&1 &
  D4_CALLER=$!
  echo "$D4_CALLER" >> "$TMP/callers.list"
  poll_for "$TMP/ran-d4" 15
  head -n 1 "$TMP/out-d4.json.run/runner.pid" >> "$TMP/runners.list" 2>/dev/null
  kill -s KILL -- -"$D4_CALLER" 2>/dev/null; wait "$D4_CALLER" 2>/dev/null
  assert_eq "D4 the caller was killed while its --wait blocked" "absent:running" \
    "$(present "$TMP/d4.caller-finished"):$(jf d4 .write_status)"
  assert_eq "D4 the runner still ends write_timeout with the tree restored" "write_timeout:true" \
    "$(poll_out d4 30):$(jf d4 .tree_restored)"
  assert_eq "D4 the tree is clean afterwards" "original:" "$(cat "$WT/src.txt"):$(tree_state)"
  run_wait d4 5
  assert_eq "D4 a later --wait reads the result, exit 0" "0:write_timeout" "$WRC:$(jf d4 .write_status)"
else
  ok "D4 skipped: no perl to put the caller in its own process group"
fi
reset_d
# D5: a killed runner -> --wait stops what it left running, restores the tree
# from the runner's saved state and reports write_failed, tree_restored true.
mkstub d5 "printf 'partial\\n' > src.txt" "printf 'half\\n' > partial.txt" 'sleep 120'
run_start d5 "$P_MAIN" worker
D5_STATE="$TMP/out-d5.json.run"
poll_for "$D5_STATE/provider.pgid" 15; poll_for "$TMP/ran-d5" 15
D5_PG="$(head -n 1 "$D5_STATE/provider.pgid" 2>/dev/null)"; D5_RUNNER="$(head -n 1 "$D5_STATE/runner.pid" 2>/dev/null)"
assert_eq "D5 the runner recorded the provider's process group" "1" "$( [ -n "$D5_PG" ] && [ "$D5_PG" != "$D5_RUNNER" ] && echo 1 || echo 0)"
assert_eq "D5 both recorded ids carry their start time" "1:1" \
  "$(sed -n '2s/^lstart=..*/1/p' "$D5_STATE/provider.pgid" 2>/dev/null):$(sed -n '2s/^lstart=..*/1/p' "$D5_STATE/runner.pid" 2>/dev/null)"
kill -s KILL "$D5_RUNNER" 2>/dev/null
wait_for_pid_gone "$D5_RUNNER" 10
assert_eq "D5 with the runner dead, the provider still runs" "running:alive" "$(jf d5 .write_status):$(kill -0 -- -"$D5_PG" 2>/dev/null && echo alive || echo gone)"
run_wait d5 30
assert_eq "D5 --wait exits 0: write_failed, tree_restored true" "0:write_failed:true" "$WRC:$(jf d5 .write_status):$(jf d5 .tree_restored)"
assert_has "D5 notes say the runner died" "$(jf d5 .notes)" "the detached runner died"
assert_eq "D5 changed_files names the dead run's edits" '["partial.txt","src.txt"]' "$(jfc d5 .changed_files)"
assert_eq "D5 the provider's process group was stopped" "gone" "$(group_gone "$D5_PG" 5)"
assert_eq "D5 the partial edits are gone, tree clean" "original:" "$(cat "$WT/src.txt"):$(tree_state)"
assert_eq "D5 the state dir and the launch lock are removed" "absent:absent" "$(present "$D5_STATE"):$(present "$LOCK")"
mkstub d5b "printf 'after\\n' > src.txt"
run_start d5b "$P_MAIN" worker; wait_final d5b
assert_eq "D5 a new --start runs after the recovery" "0:ok" "$WRC:$(jf d5b .write_status)"
reset_d
# D6: the LAST launch-lock check. A live run takes the lock after the early
# check — planted here by the jq wrapper repo_settings_check runs on the
# checkout's .claude/settings.json, between the two checks: --start refuses
# write_launch_in_progress there, its notes name the live run's --out, and it
# leaves no state dir and the live run's lock as it was.
( exec -a write-run.sh sleep 60 ) &
D6_FAKE=$!
echo "$D6_FAKE" >> "$TMP/fakes.list"
D6_JQ="$TMP/d6-jq"
cat > "$D6_JQ" <<EOF
#!/bin/bash
case "\$*" in
  *'.claude/settings.json'*) [ -e '$LOCK' ] || printf 'pid=%s\nrun_id=wr-d6-live\nout=%s\n' '$D6_FAKE' '$TMP/out-d6-live.json' > '$LOCK' ;;
esac
exec '$(command -v jq)' "\$@"
EOF
chmod +x "$D6_JQ"
mkdir -p "$WT/.claude"; printf '{}\n' > "$WT/.claude/settings.json"
mkstub d6 "printf 'raced\\n' > src.txt"
run_start d6 "$P_MAIN" worker LOOMWRIGHT_JQ_BIN="$D6_JQ"
assert_refusal d6 "D6 a lock taken between the two checks" "write_launch_in_progress"
assert_has "D6 the notes name the live run's --out" "$(jf d6 .notes)" "--wait --out $TMP/out-d6-live.json"
assert_eq "D6 no state dir; the live run's lock untouched; no CLI ran" "absent:wr-d6-live:no" \
  "$(present "$TMP/out-d6.json.run"):$(sed -n 's/^run_id=//p' "$LOCK" 2>/dev/null):$(ran d6)"
kill -s KILL "$D6_FAKE" 2>/dev/null; wait "$D6_FAKE" 2>/dev/null
rm -f "$WT/.claude/settings.json"
reset_d
# D6b: two --start calls racing on one worktree: exactly one runs, the other
# refuses write_launch_in_progress naming the running one's --out.
mkstub d6b 'sleep 4' 'exit 0'
D6_PIDS=""
for d6l in d6x d6y; do
  ( env PATH="$TMP/stub-d6b:$PATH" bash "$WRITE" --start --provider "$P_MAIN" --seat worker \
      --worktree "$WT" --prompt "$PROMPT" --out "$TMP/out-$d6l.json" >/dev/null 2>&1 ) &
  D6_PIDS="$D6_PIDS $!"
done
# shellcheck disable=SC2086
wait $D6_PIDS 2>/dev/null
head -n 1 "$TMP/out-d6x.json.run/runner.pid" >> "$TMP/runners.list" 2>/dev/null
head -n 1 "$TMP/out-d6y.json.run/runner.pid" >> "$TMP/runners.list" 2>/dev/null
D6_ST="$(printf '%s\n%s\n' "$(jf d6x .write_status)" "$(jf d6y .write_status)" | env LC_ALL=C sort | tr '\n' ' ' | sed 's/ $//')"
assert_eq "D6b two racing --start calls: one running, one write_launch_in_progress" "running write_launch_in_progress" "$D6_ST"
if [ "$(jf d6x .write_status)" = "running" ]; then D6_WIN=d6x; D6_LOSE=d6y; else D6_WIN=d6y; D6_LOSE=d6x; fi
assert_has "D6b the refusal names the running one's --out" "$(jf "$D6_LOSE" .notes)" "--wait --out $TMP/out-$D6_WIN.json"
wait_final "$D6_WIN"
assert_eq "D6b the running one ends ok, tree clean" "0:ok:" "$WRC:$(jf "$D6_WIN" .write_status):$(tree_state)"
reset_d
# D6c: a live --start holds the worktree's launch lock naming --out X and has
# not made X's state dir yet. A second --start on X refused by an EARLY check
# (no provider-table entry: provider_unavailable, before any launch-lock check)
# still never writes over X: stderr says so, exit 0, X as it was.
( exec -a write-run.sh sleep 60 ) &
D6C_FAKE=$!
echo "$D6C_FAKE" >> "$TMP/fakes.list"
printf 'pid=%s\nrun_id=wr-d6c-live\nout=%s\n' "$D6C_FAKE" "$TMP/out-d6c.json" > "$LOCK"
printf '{"write_status":"running","run_id":"wr-d6c-live"}\n' > "$TMP/out-d6c.json"
D6C_BEFORE="$(cat "$TMP/out-d6c.json")"
mkstub d6c "printf 'early\\n' > src.txt"
run_start d6c "no-such-provider" worker
assert_eq "D6c an early refusal on a live lock's --out exits 0, --out untouched, no state dir" "0:$D6C_BEFORE:absent" \
  "$RC:$(cat "$TMP/out-d6c.json"):$(present "$TMP/out-d6c.json.run")"
assert_has "D6c it says so on stderr" "$(cat "$TMP/err-d6c")" "belongs to a detached run"
assert_eq "D6c the live run's lock untouched" "wr-d6c-live" "$(sed -n 's/^run_id=//p' "$LOCK" 2>/dev/null)"
kill -s KILL "$D6C_FAKE" 2>/dev/null; wait "$D6C_FAKE" 2>/dev/null
reset_d

echo ""
echo "==== KD: the detached bound — config key, env override, default 1800, clamp 3600 ===="
mkstub kd 'exit 0'
# kd_bound <env-value|UNSET> — one detached launch; prints the bound its runner used.
kd_bound() {
  local ev
  rm -f "$TMP/kd.timeout"
  if [ "$1" = "UNSET" ]; then ev="-u LOOMWRIGHT_WRITE_CLI_TIMEOUT"; else ev="LOOMWRIGHT_WRITE_CLI_TIMEOUT=$1"; fi
  # shellcheck disable=SC2086
  run_start kd "$P_MAIN" worker $ev LOOMWRIGHT_WRITE_DEBUG_TIMEOUT_FILE="$TMP/kd.timeout"
  wait_final kd
  cat "$TMP/kd.timeout" 2>/dev/null
}
assert_eq "KD no env, no config -> 1800" "1800" "$(kd_bound UNSET)"
for kv in "9999:3600" "3601:3600" "3600:3600" "481:481" "00060:60" "abc:1800" "0:1800" ":1800"; do
  assert_eq "KD LOOMWRIGHT_WRITE_CLI_TIMEOUT='${kv%%:*}', no config -> ${kv#*:}s" "${kv#*:}" "$(kd_bound "${kv%%:*}")"
done
mkdir -p "$WT/.supervisor"
printf '{"write_cli_timeout_seconds": 900}\n' > "$WT/.supervisor/config.json"
assert_eq "KD the config key is read (900, no env)" "900" "$(kd_bound UNSET)"
assert_eq "KD the env overrides the config (900 vs env 1200)" "1200" "$(kd_bound 1200)"
mkstub kd-block 'exit 0'
rm -f "$TMP/kdb.timeout"
run_write kd-block "$P_MAIN" worker LOOMWRIGHT_WRITE_DEBUG_TIMEOUT_FILE="$TMP/kdb.timeout"
assert_eq "KD the blocking form ignores the config key (420)" "420" "$(cat "$TMP/kdb.timeout" 2>/dev/null)"
for cv in '{"write_cli_timeout_seconds": 9999}:3600' '{"write_cli_timeout_seconds": 0}:1800' \
          '{"write_cli_timeout_seconds": "900"}:1800' 'not json:1800'; do
  printf '%s\n' "${cv%:*}" > "$WT/.supervisor/config.json"
  assert_eq "KD config '${cv%:*}' -> ${cv##*:}s" "${cv##*:}" "$(kd_bound UNSET)"
done
# A linked worktree marked to its run root reads the run root's config, as resolve-routing.sh does.
rm -rf "$WT/.supervisor"
mkdir -p "$REPO/.supervisor"; printf '{"write_cli_timeout_seconds": 700}\n' > "$REPO/.supervisor/config.json"
bash "$HERE/../../run-root.sh" mark "$WT" "$REPO" >/dev/null 2>&1
assert_eq "KD a marked linked worktree reads its run root's config (700)" "700" "$(kd_bound UNSET)"
rm -f "$WT_GD/loomwright-run-root"; rm -rf "$REPO/.supervisor"
reset_d

echo ""
echo "==== MW: --wait's --max-wait default 540 and clamp 570; usage errors exit 2 ===="
# On a final --out each --wait returns at once, after recording its effective --max-wait.
for kv in "-:540" "abc:540" "0:540" ":540" "9999:570" "571:570" "570:570" "30:30"; do
  rm -f "$TMP/mw.wait"
  if [ "${kv%%:*}" = "-" ]; then
    MW_RC=0; env LOOMWRIGHT_WRITE_DEBUG_WAIT_FILE="$TMP/mw.wait" bash "$WRITE" --wait --out "$TMP/out-p1.json" >/dev/null 2>&1 || MW_RC=$?
  else
    MW_RC=0; env LOOMWRIGHT_WRITE_DEBUG_WAIT_FILE="$TMP/mw.wait" bash "$WRITE" --wait --out "$TMP/out-p1.json" --max-wait "${kv%%:*}" >/dev/null 2>&1 || MW_RC=$?
  fi
  assert_eq "MW --max-wait '${kv%%:*}' -> ${kv#*:}s (rc 0 on a final --out)" "0:${kv#*:}" "$MW_RC:$(cat "$TMP/mw.wait" 2>/dev/null)"
done
assert_eq "MW --wait without --out" "2" "$(u_rc --wait)"
assert_eq "MW --max-wait without --wait" "2" "$(u_rc --provider "$P_MAIN" --seat worker --worktree "$WT" --prompt "$PROMPT" --out "$TMP/u.json" --max-wait 5)"
assert_eq "MW --wait with write-mode flags" "2" "$(u_rc --wait --out "$TMP/out-p1.json" --provider "$P_MAIN")"
assert_eq "MW --wait on an --out no --start wrote" "2" "$(u_rc --wait --out "$TMP/never-started.json")"
assert_eq "MW --start with --restore" "2" "$(u_rc --start --restore "$PRE" --worktree "$WT" --out "$TMP/u.json")"
assert_eq "MW --start and --wait together" "2" "$(u_rc --start --wait --out "$TMP/u.json")"
assert_eq "MW the detached cases left the tree clean and no lock" ":absent" "$(tree_state):$(present "$LOCK")"

echo ""
echo "==== WR: --wait's edge cases on a crafted state dir; a checkout removed under the runner ===="
# A pid that is surely gone: a finished child's.
sleep 0 & DEAD_PID=$!; wait "$DEAD_PID" 2>/dev/null
# wr_state <label> — a dead runner's state dir and a `running` --out for it.
wr_state() {
  local d="$TMP/out-$1.json.run"
  mkdir -p "$d"
  printf 'run_id=wr-test-%s\nname=%s\nmodel=\nseat=worker\n' "$1" "$P_MAIN" > "$d/meta"
  printf '%s\n' "$DEAD_PID" > "$d/runner.pid"
  printf '{"write_status":"running","provider":"%s","model":null,"changed_files":[],"run_id":"wr-test-%s","cost":"unknown","usage":"unknown","notes":"running"}\n' \
    "$P_MAIN" "$1" > "$TMP/out-$1.json"
}
# WR1: the runner died before it saved its pre-launch state: no CLI ran.
wr_state wr1
run_wait wr1 10
assert_eq "WR1 a runner dead before launch -> write_failed, tree_restored true" "0:write_failed:true" "$WRC:$(jf wr1 .write_status):$(jf wr1 .tree_restored)"
assert_has "WR1 notes say no CLI was started" "$(jf wr1 .notes)" "no CLI was started"
assert_eq "WR1 the state dir is removed" "absent" "$(present "$TMP/out-wr1.json.run")"
# WR2: its saved state names a checkout that is gone: nothing measured or restored.
wr_state wr2
printf 'wt=%s\ngitdir=%s\ncommondir=%s\npre_sha=%s\npre_ref=\nshared_at_launch=0\n' "$TMP/no-such-checkout" "$WT_GD" "$COMMON" "$PRE" \
  > "$TMP/out-wr2.json.run/env"
run_wait wr2 10
assert_eq "WR2 a removed checkout -> write_failed, tree_restored false" "0:write_failed:false" "$WRC:$(jf wr2 .write_status):$(jf wr2 .tree_restored)"
# WR3: a malformed saved state (pre_sha not hex) is never restored from.
wr_state wr3
printf 'wt=%s\ngitdir=%s\ncommondir=%s\npre_sha=HEAD~1\npre_ref=\nshared_at_launch=0\n' "$WT" "$WT_GD" "$COMMON" \
  > "$TMP/out-wr3.json.run/env"
run_wait wr3 10
assert_eq "WR3 malformed saved state -> write_git_tampered, tree_restored false" "0:write_git_tampered:false" "$WRC:$(jf wr3 .write_status):$(jf wr3 .tree_restored)"
assert_eq "WR3 the tree was not touched" "original:" "$(cat "$WT/src.txt"):$(tree_state)"
# WR4: well-formed state but no launch snapshot: never restored from.
wr_state wr4
printf 'wt=%s\ngitdir=%s\ncommondir=%s\npre_sha=%s\npre_ref=refs/heads/feat\nshared_at_launch=0\n' "$WT" "$WT_GD" "$COMMON" "$PRE" \
  > "$TMP/out-wr4.json.run/env"
mkdir -p "$TMP/out-wr4.json.run/snap"
run_wait wr4 10
assert_eq "WR4 an incomplete launch snapshot -> write_git_tampered, tree_restored false" "0:write_git_tampered:false" "$WRC:$(jf wr4 .write_status):$(jf wr4 .tree_restored)"
assert_has "WR4 notes say the snapshot is incomplete" "$(jf wr4 .notes)" "incomplete"
# WR5: `running` in --out but no state dir at all: the run cannot be checked.
printf '{"write_status":"running","provider":"%s","model":null,"changed_files":[],"run_id":"wr-test-wr5","cost":"unknown","usage":"unknown","notes":"running"}\n' \
  "$P_MAIN" > "$TMP/out-wr5.json"
run_wait wr5 10
assert_eq "WR5 running with no state dir -> write_git_tampered, tree_restored false" "0:write_git_tampered:false" "$WRC:$(jf wr5 .write_status):$(jf wr5 .tree_restored)"
# WR6: an --out no --start wrote (no write-run object, no state dir) is a usage error and stays untouched.
printf 'not a write-run result\n' > "$TMP/out-wr6.json"
run_wait wr6 5
assert_eq "WR6 --wait on a foreign --out exits 2, the file untouched" "2:not a write-run result" "$WRC:$(cat "$TMP/out-wr6.json")"
# WR7: two concurrent --wait calls on one dead runner: one recovers, both exit 0 with one result.
wr_state wr7
( bash "$WRITE" --wait --out "$TMP/out-wr7.json" --max-wait 20 >/dev/null 2>&1; echo "$?" > "$TMP/wr7.a" ) &
WR7_A=$!
( bash "$WRITE" --wait --out "$TMP/out-wr7.json" --max-wait 20 >/dev/null 2>&1; echo "$?" > "$TMP/wr7.b" ) &
WR7_B=$!
wait "$WR7_A" "$WR7_B" 2>/dev/null
assert_eq "WR7 two concurrent --wait calls both exit 0 with the one result" "0:0:write_failed" \
  "$(cat "$TMP/wr7.a" 2>/dev/null):$(cat "$TMP/wr7.b" 2>/dev/null):$(jf wr7 .write_status)"
# WR9: a runner that stops on a usage error before it launched (here a seat
# that is not a write seat, as a failing `resolve-routing.sh write-seats` reads)
# writes write_failed, tree_restored true, before it removes its state dir.
wr_state wr9
WR9_RC=0
bash "$WRITE" --runner wr-test-wr9 --provider "$P_MAIN" --seat not-a-seat --worktree "$WT" \
  --prompt "$PROMPT" --out "$TMP/out-wr9.json" >/dev/null 2>&1 || WR9_RC=$?
assert_eq "WR9 a runner's usage error -> exit 2, write_failed, tree_restored true" "2:write_failed:true" \
  "$WR9_RC:$(jf wr9 .write_status):$(jf wr9 .tree_restored)"
assert_has "WR9 notes say no CLI was started and why" "$(jf wr9 .notes)" "not a write seat"
assert_has "WR9 notes say no CLI was started" "$(jf wr9 .notes)" "no CLI was started"
assert_eq "WR9 the state dir is removed" "absent" "$(present "$TMP/out-wr9.json.run")"
# fake_runner <secs> — a live process whose command reads `write-run.sh`, as a
# runner's does, for <secs>; its pid in FAKE (reaped in the EXIT trap too).
fake_runner() {
  ( exec -a write-run.sh sleep "$1" ) &
  FAKE=$!
  echo "$FAKE" >> "$TMP/fakes.list"
}
# WR10: a final --out whose runner is still live never holds --wait past --max-wait.
wr_state wr10
printf '{"write_status":"ok","provider":"%s","model":null,"changed_files":[],"tree_restored":false,"cost":"unknown","usage":"unknown"}\n' \
  "$P_MAIN" > "$TMP/out-wr10.json"
fake_runner 40; printf '%s\n' "$FAKE" > "$TMP/out-wr10.json.run/runner.pid"
WR10_FROM=$SECONDS
run_wait wr10 2
assert_eq "WR10 --wait on a final --out with a live runner exits 0 within --max-wait 2" "0:1" \
  "$WRC:$( [ $((SECONDS - WR10_FROM)) -le 4 ] && echo 1 || echo 0)"
kill -s KILL "$FAKE" 2>/dev/null; wait "$FAKE" 2>/dev/null
# WR11: a runner found dead late in a --wait, with less than the recovery
# headroom left, is not recovered there (STILL-RUNNING, exit 3); the next
# --wait recovers it at its first check.
wr_state wr11
fake_runner 2; printf '%s\n' "$FAKE" > "$TMP/out-wr11.json.run/runner.pid"
run_wait wr11 5
assert_eq "WR11 a runner dead late in the budget -> exit 3, running, state kept" "3:running:present" \
  "$WRC:$(jf wr11 .write_status):$(present "$TMP/out-wr11.json.run")"
wait "$FAKE" 2>/dev/null
run_wait wr11 5
assert_eq "WR11 the next --wait recovers it at once -> write_failed" "0:write_failed" "$WRC:$(jf wr11 .write_status)"
# WR12: recorded ids now held by another program's group leaders (reused pids)
# are never signalled: runner.pid with a start time that differs, provider.pgid
# with none recorded. Both groups survive the recovery, which still ends and
# names them in notes.
if command -v perl >/dev/null 2>&1; then
  printf 'sleep 300\n' > "$TMP/wr12-foreign.sh"
  perl -e 'setpgrp; exec { $ARGV[0] } @ARGV' bash "$TMP/wr12-foreign.sh" >/dev/null 2>&1 &
  WR12_A=$!
  perl -e 'setpgrp; exec { $ARGV[0] } @ARGV' bash "$TMP/wr12-foreign.sh" >/dev/null 2>&1 &
  WR12_B=$!
  printf '%s\n%s\n' "$WR12_A" "$WR12_B" >> "$TMP/callers.list"
  wait_for_cmd 10 kill -0 -- -"$WR12_A"; wait_for_cmd 10 kill -0 -- -"$WR12_B"
  wr_state wr12
  printf '%s\nlstart=Mon Jan  1 00:00:00 2001\n' "$WR12_A" > "$TMP/out-wr12.json.run/runner.pid"
  printf '%s\n' "$WR12_B" > "$TMP/out-wr12.json.run/provider.pgid"
  run_wait wr12 10
  assert_eq "WR12 the recovery still ends -> exit 0, write_failed" "0:write_failed" "$WRC:$(jf wr12 .write_status)"
  assert_eq "WR12 both unrelated group leaders at the recorded ids survive" "alive:alive" \
    "$(kill -0 -- -"$WR12_A" 2>/dev/null && echo alive || echo gone):$(kill -0 -- -"$WR12_B" 2>/dev/null && echo alive || echo gone)"
  assert_has "WR12 notes name the runner's group left alone" "$(jf wr12 .notes)" "process group $WR12_A (from runner.pid) was not signalled"
  assert_has "WR12 notes name the provider's group left alone" "$(jf wr12 .notes)" "process group $WR12_B (from provider.pgid) was not signalled"
  kill -s KILL -- -"$WR12_A" 2>/dev/null; kill -s KILL -- -"$WR12_B" 2>/dev/null
  wait "$WR12_A" "$WR12_B" 2>/dev/null
else
  ok "WR12 skipped: no perl to make a group leader"
fi
reset_d
# WR13: the start time is compared zone-independently: a runner that recorded
# the provider's group under one TZ and dies, recovered by a --wait under
# another, still stops that group (ps renders lstart in the caller's zone).
mkstub wr13 "printf 'partial\\n' > src.txt" 'sleep 120'
run_start wr13 "$P_MAIN" worker TZ=UTC0
WR13_STATE="$TMP/out-wr13.json.run"
poll_for "$WR13_STATE/provider.pgid" 15; poll_for "$TMP/ran-wr13" 15
WR13_PG="$(head -n 1 "$WR13_STATE/provider.pgid" 2>/dev/null)"; WR13_RUNNER="$(head -n 1 "$WR13_STATE/runner.pid" 2>/dev/null)"
kill -s KILL "$WR13_RUNNER" 2>/dev/null
wait_for_pid_gone "$WR13_RUNNER" 10
assert_eq "WR13 the recorded group reads a different lstart under another TZ" "1" \
  "$( [ -n "$WR13_PG" ] && [ "$(env TZ=UTC0 LC_ALL=C ps -o lstart= -p "$WR13_PG" 2>/dev/null)" != "$(env TZ=IST-5:30 LC_ALL=C ps -o lstart= -p "$WR13_PG" 2>/dev/null)" ] && echo 1 || echo 0)"
WRC=0
env TZ=IST-5:30 bash "$WRITE" --wait --out "$TMP/out-wr13.json" --max-wait 30 >/dev/null 2>&1 || WRC=$?
assert_eq "WR13 --wait under another TZ recovers: write_failed, tree_restored true" "0:write_failed:true" \
  "$WRC:$(jf wr13 .write_status):$(jf wr13 .tree_restored)"
assert_eq "WR13 the provider's process group recorded under the other TZ was stopped" "gone" "$(group_gone "$WR13_PG" 5)"
WR13_NOTES="$(jf wr13 .notes)"
assert_eq "WR13 notes leave no recorded group unsignalled" "0" "$(case "$WR13_NOTES" in *"was not signalled"*) echo 1 ;; *) echo 0 ;; esac)"
assert_eq "WR13 the partial edit is gone, tree clean" "original:" "$(cat "$WT/src.txt"):$(tree_state)"
reset_d
# WR8: the checkout removed while the CLI ran (a drain's or a worker's
# worktree removed by its owner): the runner runs no git there and says so.
WT_GONE="$TMP/wt-gone"
git -C "$REPO" worktree add -q -b gone "$WT_GONE" 2>/dev/null
mkstub wr8 'sleep 1' 'cd / && rm -rf "$OLDPWD"'
WR8_RC=0
env PATH="$TMP/stub-wr8:$PATH" bash "$WRITE" --start --provider "$P_MAIN" --seat worker \
  --worktree "$WT_GONE" --prompt "$PROMPT" --out "$TMP/out-wr8.json" >/dev/null 2>&1 || WR8_RC=$?
head -n 1 "$TMP/out-wr8.json.run/runner.pid" >> "$TMP/runners.list" 2>/dev/null
wait_final wr8
assert_eq "WR8 a checkout removed under the runner -> write_failed, tree_restored false" "0:0:write_failed:false" \
  "$WR8_RC:$WRC:$(jf wr8 .write_status):$(jf wr8 .tree_restored)"
assert_has "WR8 notes say the checkout was removed" "$(jf wr8 .notes)" "was removed while the provider CLI ran"
git -C "$REPO" worktree prune 2>/dev/null; git -C "$REPO" branch -q -D gone 2>/dev/null

echo ""
echo "RESULT: $pass passed, $fail failed"
[ "$fail" -eq 0 ] && exit 0 || exit 1
