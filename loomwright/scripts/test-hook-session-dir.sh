#!/usr/bin/env bash
# test-hook-session-dir.sh — a hook resolves the checkout the SESSION works in, not its launch dir.
#
# Claude Code runs every hook process in the session's LAUNCH dir (CLAUDE_PROJECT_DIR). A session
# working in a linked git worktree (a desktop-app worktree session, an Orca workspace) launched from the
# primary checkout therefore ran its hooks in the PRIMARY, while its Bash tool — the driver, FINALIZE's
# children check, `guard-arm.sh arm` — ran in the worktree. Writers and readers split (2026-12-05,
# PR #1115): FINALIZE read both workers unsettled, the publish guard judged the primary's unrelated run,
# and that run recorded the worktree session's id. The fix is one rule, run-root.sh's lw_session_dir /
# lw_session_run_root: the payload's `.cwd` wins inside the same repository.
#
# Every repo is a scratch repo under one mktemp dir (HOME and git config isolated). Each hook runs
# with its process cwd AND CLAUDE_PROJECT_DIR set to the primary P, the way the host launches it, and
# a payload whose `.cwd` is the linked worktree W.
#
# Covers:
#   1. lw_session_dir: W accepted (a subdir of W prints W's toplevel); absent / relative / missing /
#      non-string `.cwd`, unparseable payload, a `.cwd` in ANOTHER repo, and a fallback outside any repo
#      all print the fallback unchanged; always rc 0. Executed form `session-dir`.
#   2. lw_session_run_root: W -> W; a worker worktree marked from W -> W; a dangling link -> fallback.
#   3. the worker lifecycle: emit-agent-identity (PostToolUse[Task]), emit-progress-event and
#      emit-token-ledger (the worker stop hook) and emit-lifecycle write under W's `.supervisor/logs`
#      only, nothing under P's; the event carries W's branch.
#   4. check-children-settled.sh, run from W the way FINALIZE runs it, reads the worker settled.
#   5. guard-finalize-publish.sh: a live run in P owned by this session denies a payload with no
#      `.cwd` (the control), and allows the same `git push` when `.cwd` is W (W holds no run).
#   6. guard-test-integrity.sh: a session armed in W (`guard-arm.sh arm` from W) is armed for its own
#      hook: an Edit of a protected file is denied; with no `.cwd` the hook reads P (unarmed, control).
#      guard-arm.sh disarm-session with `.cwd` W removes W's marker.
#   7. static: every hook-invoked script under hooks.json that resolves a root (`lw_run_root`, or a
#      `CLAUDE_PROJECT_DIR:-$PWD` project dir) also passes through lw_session_dir /
#      lw_session_run_root; a mutant without it turns the check red.
#   8. behavioural legs for the four hooks §7 could only grep — reproject-state-on-terminal.sh,
#      send-telemetry.sh, session-resume.sh, hook-dispatch-on-pr-create.sh: with `.cwd` = W and W/sub
#      each reads/writes W's `.supervisor/` (state projected, telemetry log, resume context, the
#      pr_created row + the dispatch gate), never P's; a `.cwd` in another repo is not adopted (P, as
#      before); and each leg FAILS against a mutant copy with that script's session-dir call reverted.
. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/hermetic-test-env.sh"
set -u
HERE="$(cd "$(dirname "$0")" && pwd)"
PLUGIN="$(cd "$HERE/.." && pwd)"
RR="$HERE/run-root.sh"
PASS=0; FAIL=0
ok() { echo "  ok: $1"; PASS=$((PASS+1)); }
no() { echo "  FAIL: $1"; FAIL=$((FAIL+1)); }
eq() { if [ "$2" = "$3" ]; then ok "$1"; else no "$1  expected='$2' actual='$3'"; fi; }

command -v git >/dev/null 2>&1 || { echo "FATAL: git required"; exit 1; }
command -v jq >/dev/null 2>&1 || { echo "FATAL: jq required"; exit 1; }
[ -f "$RR" ] || { echo "FATAL: $RR missing"; exit 1; }

SB="$(mktemp -d)" || exit 1
SB="$(cd "$SB" && pwd -P)"
trap 'rm -rf "$SB" 2>/dev/null || true' EXIT INT TERM
unset GIT_DIR GIT_WORK_TREE GIT_COMMON_DIR GIT_INDEX_FILE GIT_OBJECT_DIRECTORY GIT_CEILING_DIRECTORIES
unset LOOMWRIGHT_HOST_MODE LOOMWRIGHT_AGENT_TYPE LOOMWRIGHT_ALLOW_GATE_CONFIG_EDITS LOOMWRIGHT_GUARD_EXTRA_GLOBS
export HOME="$SB/home" GIT_CONFIG_NOSYSTEM=1
mkdir -p "$HOME"
g() { git -c user.name=t -c user.email=t@t.invalid -c init.defaultBranch=main -c commit.gpgsign=false "$@"; }
new_repo() { mkdir -p "$SB/$1" && g -C "$SB/$1" init -q && g -C "$SB/$1" commit -q --allow-empty -m init && printf '%s' "$SB/$1"; }

P="$(new_repo primary)" || { echo "FATAL: scratch repo"; exit 1; }
W="$SB/wt"; g -C "$P" worktree add -q -b feat-w "$W" >/dev/null 2>&1 || { echo "FATAL: worktree add"; exit 1; }
WK="$SB/wk"; g -C "$P" worktree add -q -b feat-wk "$WK" >/dev/null 2>&1 || { echo "FATAL: worker worktree add"; exit 1; }
WD="$SB/wd"; g -C "$P" worktree add -q -b feat-wd "$WD" >/dev/null 2>&1 || { echo "FATAL: dangling worktree add"; exit 1; }
O="$(new_repo other)" || { echo "FATAL: other repo"; exit 1; }
NR="$SB/not-a-repo"; mkdir -p "$NR" "$W/sub/deep"
( cd "$W" && bash "$RR" mark "$WK" . >/dev/null 2>&1 ) || { echo "FATAL: mark worker worktree"; exit 1; }
printf '%s\n' "$SB/gone" > "$(git -C "$WD" rev-parse --absolute-git-dir)/loomwright-run-root"

pay() { jq -nc --arg c "$1" '{session_id:"cc-1", cwd:$c}'; }
sd() { ( . "$RR"; lw_session_dir "$@" ); }
srr() { ( . "$RR"; lw_session_run_root "$@" ) 2>/dev/null; }

echo "== 1. lw_session_dir =="
eq "linked worktree of the same repo: accepted" "$W" "$(sd "$(pay "$W")" "$P")"
eq "a subdir of it: that checkout's toplevel" "$W" "$(sd "$(pay "$W/sub/deep")" "$P")"
eq "the fallback itself: unchanged" "$P" "$(sd "$(pay "$P")" "$P")"
eq "no .cwd: fallback" "$P" "$(sd '{"session_id":"cc-1"}' "$P")"
eq "relative .cwd: fallback" "$P" "$(sd "$(pay "wt")" "$P")"
eq "missing dir: fallback" "$P" "$(sd "$(pay "$SB/nope")" "$P")"
eq "non-string .cwd: fallback" "$P" "$(sd '{"cwd":7}' "$P")"
eq "unparseable payload: fallback" "$P" "$(sd 'not json' "$P")"
eq "empty payload: fallback" "$P" "$(sd '' "$P")"
eq "a .cwd in ANOTHER repository: fallback (nothing moves across repos)" "$P" "$(sd "$(pay "$O")" "$P")"
eq "a .cwd outside any repo: fallback" "$P" "$(sd "$(pay "$NR")" "$P")"
eq "a fallback outside any repo: fallback (no cross-repo adoption)" "$NR" "$(sd "$(pay "$W")" "$NR")"
eq "default fallback is the process cwd" "$W" "$(cd "$P" && sd "$(pay "$W")")"
( . "$RR"; lw_session_dir "$(pay "$SB/nope")" "$P" >/dev/null ); eq "always rc 0" "0" "$?"
eq "executed form session-dir reads the payload on stdin" "$W" "$(cd "$P" && pay "$W" | bash "$RR" session-dir)"

echo "== 2. lw_session_run_root =="
eq "W: its own run root" "$W" "$(srr "$(pay "$W")" "$P")"
eq "a worker worktree marked from W: W's run" "$W" "$(srr "$(pay "$WK")" "$P")"
eq "a dangling link: fallback" "$P" "$(srr "$(pay "$WD")" "$P")"
eq "another repo: fallback" "$P" "$(srr "$(pay "$O")" "$P")"

echo "== 2b. lw_guard_alt_dir (the guards' builtin-only second dir) =="
gad() { ( . "$RR"; lw_guard_alt_dir "$@" ); }
eq "W: W's guard dir" "$W/.supervisor/guard" "$(gad "$(pay "$W/sub/deep")" "$P")"
eq "spaced JSON (\"cwd\": \"…\") parses too" "$W/.supervisor/guard" "$(gad "{\"cwd\": \"$W\"}" "$P")"
eq "a worker worktree marked from W: W's guard dir (one link hop)" "$W/.supervisor/guard" "$(gad "$(pay "$WK")" "$P")"
eq "the project dir itself: nothing" "" "$(gad "$(pay "$P")" "$P")"
eq "no .cwd: nothing" "" "$(gad '{"session_id":"cc-1"}' "$P")"
eq "relative .cwd: nothing" "" "$(gad "$(pay "wt")" "$P")"
eq "a .cwd holding a JSON escape is not decoded: nothing" "" "$(gad '{"cwd":"/a\"b"}' "$P")"
OUT="$(PATH=/nonexistent; . "$RR" 2>/dev/null; lw_guard_alt_dir "$(printf '{"cwd":"%s"}' "$W")" "$P")"
eq "no jq, no git on PATH: still resolves (builtins only)" "$W/.supervisor/guard" "$OUT"

# seed <dir> — a running Supervisor state.md for plugin session cc-1 (the CC session id, as the
# a1b33d90 log had it), on that checkout's own branch, with an empty logs dir.
seed() {
  rm -rf "$1/.supervisor"; mkdir -p "$1/.supervisor/logs"
  printf '## Session\n- session_id: cc-1\n- status: running\n- phase: EXECUTE\n- branch: %s\n' \
    "$(git -C "$1" branch --show-current)" > "$1/.supervisor/state.md"
}
logs_of() { ( cd "$1/.supervisor/logs" 2>/dev/null && ls -1 2>/dev/null | sort | tr '\n' ' ' ); }
# hook <script> [args] — run a hook as the host does from a worktree session: process cwd and
# CLAUDE_PROJECT_DIR are the primary; the payload comes on stdin.
hook() { ( cd "$P" && CLAUDE_PROJECT_DIR="$P" bash "$@" ); }

echo "== 3. the worker lifecycle writes under the worktree the session works in =="
seed "$P"; seed "$W"
TR="$SB/transcript.jsonl"; printf 'ABCDEFGHIJ' > "$TR"
TASK_FIX="$HERE/progress-event-fixtures/spawn-probe-2026-09-02/posttooluse-task-1.json"
STOP_FIX="$HERE/progress-event-fixtures/subagentstop-full.json"
[ -f "$TASK_FIX" ] && [ -f "$STOP_FIX" ] || { echo "FATAL: payload fixtures missing"; exit 1; }
PAY_TASK="$(jq -c --arg c "$W" '.session_id = "cc-1" | .cwd = $c | .tool_response.agentId = "agent-w1" | .tool_input.subagent_type = "loomwright:worker"' "$TASK_FIX")"
PAY_STOP="$(jq -c --arg c "$W" --arg t "$TR" '.session_id = "cc-1" | .cwd = $c | .agent_id = "agent-w1" | .agent_transcript_path = $t' "$STOP_FIX")"
P_BEFORE="$(logs_of "$P")"
printf '%s' "$PAY_TASK" | hook "$HERE/emit-agent-identity.sh"
printf '%s' "$PAY_STOP" | hook "$HERE/emit-progress-event.sh"
printf '%s' "$PAY_STOP" | hook "$HERE/emit-token-ledger.sh"
jq -nc --arg c "$W" '{session_id:"cc-1", cwd:$c, agent_id:"agent-w1", agent_type:"loomwright:worker"}' | hook "$HERE/emit-lifecycle.sh" waiting ask_user
WLOG="$W/.supervisor/logs/cc-1.jsonl"
eq "nothing written under the primary's logs" "$P_BEFORE" "$(logs_of "$P")"
eq "the primary's state.md untouched (no projection there)" "running" "$(sed -n 's/^- status: //p' "$P/.supervisor/state.md")"
[ -f "$WLOG" ] && ok "the session log is in the worktree" || no "no session log at $WLOG"
EVENTS="$(jq -r '.event' "$WLOG" 2>/dev/null | sort -u | tr '\n' ' ')"
for e in agent_identity subtask_complete token_ledger agent_lifecycle; do
  case " $EVENTS" in *" $e "*) ok "worktree log has $e" ;; *) no "worktree log lacks $e (has: $EVENTS)" ;; esac
done
eq "subtask_complete carries the worktree's branch" "feat-w" \
  "$(jq -r 'select(.event == "subtask_complete") | .branch // empty' "$WLOG" 2>/dev/null | tail -1)"

echo "== 4. check-children-settled.sh from the worktree reads the worker settled =="
CCS_OUT="$(cd "$W" && bash "$HERE/check-children-settled.sh" --log .supervisor/logs/cc-1.jsonl --all --expect-id agent-w1 2>/dev/null)"
eq "FINALIZE's --all join: settled" "settled" "$(printf '%s' "$CCS_OUT" | jq -r '.status' 2>/dev/null)"

echo "== 5. guard-finalize-publish.sh judges the worktree's run, not the primary's =="
# The incident's shape: an unrelated /automate run in the primary waits on its run spawn (sidecar
# `next: run-result`); the worktree session — no run of its own in W — pushes W's branch. With the
# session root taken from the launch dir, the primary was in scope and the push was denied
# `automate_run_unrun`.
rm -rf "$P/.supervisor" "$W/.supervisor"; mkdir -p "$P/.supervisor/automate"
printf '{"next": "run-result", "item": "item-1", "run_spawn_state_sid": "other-sid"}\n' > "$P/.supervisor/automate/automate-r1.next-step.json"
push_pay() { jq -nc --arg c "$1" '{session_id:"cc-1", hook_event_name:"PreToolUse", tool_name:"Bash", tool_input:{command:"git push"}} + (if $c == "" then {} else {cwd:$c} end)'; }
GOUT="$(push_pay "" | hook "$HERE/guard-finalize-publish.sh" 2>/dev/null)"; RC=$?
eq "control: no .cwd -> the push is the primary's, denied (exit 2)" "2" "$RC"
case "$GOUT" in *automate_run_unrun*) ok "control: named automate_run_unrun" ;; *) no "control: deny reason '$GOUT'" ;; esac
push_pay "$W" | hook "$HERE/guard-finalize-publish.sh" >/dev/null 2>&1; RC=$?
eq ".cwd = W: the primary's spawn is not this session's run, the push is allowed" "0" "$RC"
mkdir -p "$W/.supervisor/automate"; cp "$P/.supervisor/automate/automate-r1.next-step.json" "$W/.supervisor/automate/"
GOUT="$(push_pay "$W" | hook "$HERE/guard-finalize-publish.sh" 2>/dev/null)"; RC=$?
eq ".cwd = W with a spawn pending in W itself: still denied" "2" "$RC"
case "$GOUT" in *automate_run_unrun*) ok "W's own pending spawn: named automate_run_unrun" ;; *) no "W's spawn: deny reason '$GOUT'" ;; esac

echo "== 6. guard-test-integrity.sh reads the markers the worktree session armed =="
rm -rf "$P/.supervisor" "$W/.supervisor"; mkdir -p "$W/sub"
( cd "$W" && unset CLAUDE_PROJECT_DIR && bash "$HERE/guard-arm.sh" arm supervisor --session-id cc-1 >/dev/null 2>&1 )
[ -f "$W/.supervisor/guard/cc-1.json" ] && ok "PREMISE: arm from W writes W's marker" || no "PREMISE: no marker under W"
edit_pay() { jq -nc --arg c "$1" --arg fp "$W/sub/vitest.config.ts" '{session_id:"cc-1", hook_event_name:"PreToolUse", tool_name:"Edit", tool_input:{file_path:$fp}} + (if $c == "" then {} else {cwd:$c} end)'; }
edit_pay "" | hook "$HERE/guard-test-integrity.sh" >/dev/null 2>&1; RC=$?
eq "control: no .cwd -> reads the primary, nothing armed, allowed" "0" "$RC"
edit_pay "$W" | hook "$HERE/guard-test-integrity.sh" >/dev/null 2>&1; RC=$?
eq ".cwd = W: armed, the protected Edit is denied (exit 2)" "2" "$RC"
bs_pay() { jq -nc --arg c "$1" '{session_id:"cc-1", hook_event_name:"PostToolUse", tool_name:"Bash", tool_input:{command:"true"}, cwd:$c}'; }
bs_pay "$W" | hook "$HERE/guard-backstop.sh" >/dev/null 2>&1; RC=$?
eq "guard-backstop.sh with .cwd = W: finds W's marker and baselines W (exit 0)" "0" "$RC"
[ -n "$(ls "$W/.supervisor/guard" 2>/dev/null | grep -v '^cc-1\.json$')" ] && ok "the backstop recorded its state beside W's marker" || no "the backstop recorded nothing under W"
jq -nc --arg c "$W" '{session_id:"cc-1", hook_event_name:"SessionEnd", reason:"other", cwd:$c}' | hook "$HERE/guard-arm.sh" disarm-session
[ ! -e "$W/.supervisor/guard/cc-1.json" ] && ok "disarm-session with .cwd = W removes W's marker" || no "W's marker survived disarm-session"
# The other direction must not weaken: a session armed in its LAUNCH checkout (arm-from-payload, a
# Supervisor spawn) stays guarded while it works in W — the union, never a replacement.
rm -rf "$P/.supervisor" "$W/.supervisor"
jq -nc --arg c "$W" '{session_id:"cc-1", hook_event_name:"PreToolUse", tool_name:"Agent", tool_input:{subagent_type:"loomwright:worker"}, cwd:$c}' | hook "$HERE/guard-arm.sh" arm-from-payload
[ -f "$P/.supervisor/guard/cc-1.json" ] && ok "PREMISE: arm-from-payload writes the launch checkout's marker" || no "PREMISE: no marker under P"
edit_pay "$W" | hook "$HERE/guard-test-integrity.sh" >/dev/null 2>&1; RC=$?
eq "armed in P, working in W: the protected Edit is still denied (exit 2)" "2" "$RC"
jq -nc --arg c "$W" '{session_id:"cc-1", hook_event_name:"SessionEnd", reason:"other", cwd:$c}' | hook "$HERE/guard-arm.sh" disarm-session
[ ! -e "$P/.supervisor/guard/cc-1.json" ] && ok "disarm-session clears the launch checkout's marker too" || no "P's marker survived disarm-session"

echo "== 7. static: every hook-invoked root resolver goes through the session dir =="
# hook_scripts <hooks.json> — the scripts/*.sh named in any hook command.
hook_scripts() { jq -r '.. | objects | .command? // empty' "$1" | grep -oE 'scripts/[A-Za-z0-9_.-]+\.sh' | sed 's#^scripts/##' | sort -u; }
# offenders <scripts dir> — hook scripts that resolve a root but neither call lw_session_dir /
# lw_session_run_root nor read the payload's `.cwd` themselves (guard-lane-wait-armed.sh and
# worktree-audit.sh take `.cwd` directly and fall back to the process dir only without one).
offenders() {
  local d="$1" s code out=""
  for s in $(hook_scripts "$PLUGIN/hooks/hooks.json"); do
    [ -f "$d/$s" ] || continue
    [ "$s" = run-root.sh ] && continue
    code="$(grep -v '^[[:space:]]*#' "$d/$s")"
    if grep -qE 'lw_run_root|CLAUDE_PROJECT_DIR:-\$PWD' <<<"$code" && ! grep -qE 'lw_session_(dir|run_root)|lw_guard_alt_dir|\.cwd //' <<<"$code"; then
      out="${out:+$out }$s"
    fi
  done
  printf '%s' "$out"
}
N_HOOK="$(hook_scripts "$PLUGIN/hooks/hooks.json" | wc -l | tr -d ' ')"
[ "$N_HOOK" -gt 10 ] && ok "PREMISE: hooks.json names $N_HOOK scripts" || no "PREMISE: only $N_HOOK hook scripts found"
eq "no hook script resolves a root from its bare process dir" "" "$(offenders "$HERE")"
MUT="$SB/mut"; mkdir -p "$MUT"; cp "$HERE"/*.sh "$MUT/" 2>/dev/null
sed 's/lw_run_root "\$(lw_session_dir "\$INPUT")"/lw_run_root/' "$HERE/emit-progress-event.sh" > "$MUT/emit-progress-event.sh"
eq "mutant: emit-progress-event without lw_session_dir is caught" "emit-progress-event.sh" "$(offenders "$MUT")"

echo "== 8. the four cwd-relative / projector hooks, run, from the primary with .cwd in the worktree =="
# Each leg runs one script the way the host does (process cwd + CLAUDE_PROJECT_DIR = P) with a payload
# whose `.cwd` is W, then W/sub (a subdirectory), then a checkout of ANOTHER repo (never adopted: the
# hook works in P as before). Both P and W hold a decoy `.supervisor/` so a read of the wrong checkout
# is visible. Every leg also runs against a mutant scripts dir whose script has the session-dir call
# reverted to the bare process dir, and must FAIL there — the leg tests the redirect, not a vacuum.
O_WT="$SB/other-wt"; g -C "$O" worktree add -q -b o-w "$O_WT" >/dev/null 2>&1 || { echo "FATAL: other worktree"; exit 1; }
# seed8 <dir> <sid> <kind> — a running state.md for <sid> on that checkout's branch; kind `ended`
# also writes a log whose last end-relevant row is session_end (what reproject reacts to); kind
# `job` adds an in-progress brief (what the PR-create dispatch gate needs).
seed8() {
  rm -rf "$1/.supervisor"; mkdir -p "$1/.supervisor/logs"
  printf '## Session\n- session_id: %s\n- status: running\n- phase: EXECUTE\n- branch: %s\n' "$2" "$(git -C "$1" branch --show-current)" > "$1/.supervisor/state.md"
  case "$3" in
    ended) printf '%s\n' "{\"event\":\"subtask_complete\",\"type\":\"subtask_complete\",\"session_id\":\"$2\",\"cc_session_id\":\"cc-1\",\"ts\":\"2026-11-29T00:00:00Z\"}" \
             "{\"event\":\"session_end\",\"type\":\"session_end\",\"session_id\":\"$2\",\"status\":\"completed\",\"ts\":\"2026-11-29T00:01:00Z\"}" > "$1/.supervisor/logs/$2.jsonl" ;;
    job) mkdir -p "$1/.supervisor/jobs/in-progress"; echo brief > "$1/.supervisor/jobs/in-progress/brief.md" ;;
  esac
}
status_of() { sed -n 's/^- status: //p' "$1/.supervisor/state.md" 2>/dev/null | head -1; }
mkdir -p "$O_WT/sub"
# A real fixture, its `.cwd` pointed at the case's dir (the fixture's own `.cwd` does not exist).
PR_FIX="$HERE/fixtures/posttooluse-gh-pr-create.json"
[ -f "$PR_FIX" ] || { echo "FATAL: $PR_FIX missing"; exit 1; }

# leg_<script> <scripts dir> <cwd> — run once; prints the checkout name whose `.supervisor/` the hook
# used (W, P or O), or `none`.
leg_reproject() {
  seed8 "$P" sid-P ended; seed8 "$W" sid-W ended; seed8 "$O_WT" sid-O ended
  jq -nc --arg c "$2" '{session_id:"cc-1", hook_event_name:"PostToolUse", tool_name:"Bash", tool_input:{command:"true"}, cwd:$c}' \
    | hook "$1/reproject-state-on-terminal.sh" >/dev/null 2>&1
  local hit=""
  [ "$(status_of "$W")" = completed ] && hit="${hit}W"
  [ "$(status_of "$P")" = completed ] && hit="${hit}P"
  [ "$(status_of "$O_WT")" = completed ] && hit="${hit}O"
  printf '%s' "${hit:-none}"
}
leg_send_telemetry() {
  seed8 "$P" sid-P base; seed8 "$W" sid-W base; seed8 "$O_WT" sid-O base
  jq -nc --arg c "$2" '{session_id:"cc-1", cwd:$c}' \
    | hook "$1/send-telemetry.sh" >/dev/null 2>&1
  local hit=""
  [ -s "$W/.supervisor/logs/telemetry.log" ] && hit="${hit}W"
  [ -s "$P/.supervisor/logs/telemetry.log" ] && hit="${hit}P"
  [ -s "$O_WT/.supervisor/logs/telemetry.log" ] && hit="${hit}O"
  printf '%s' "${hit:-none}"
}
leg_session_resume() {
  seed8 "$P" sid-P base; seed8 "$W" sid-W base; seed8 "$O_WT" sid-O base
  local out hit=""
  out="$(jq -nc --arg c "$2" '{source:"resume", session_id:"cc-1", hook_event_name:"SessionStart", cwd:$c}' \
    | hook "$1/session-resume.sh" 2>/dev/null)"
  case "$out" in *"session_id: sid-W"*) hit="${hit}W" ;; esac
  case "$out" in *"session_id: sid-P"*) hit="${hit}P" ;; esac
  case "$out" in *"session_id: sid-O"*) hit="${hit}O" ;; esac
  printf '%s' "${hit:-none}"
}
leg_hook_dispatch() {
  seed8 "$P" sid-P job; seed8 "$W" sid-W job; seed8 "$O_WT" sid-O job
  local out hit=""
  out="$(jq -c --arg c "$2" '.cwd = $c | .session_id = "cc-1"' "$PR_FIX" \
    | ( export LOOMWRIGHT_REVIEW_DISPATCH_DRY_RUN=1; hook "$1/hook-dispatch-on-pr-create.sh" ) 2>&1)"
  # the pr_created row (the hook's own write) and the dispatch gate (its own reads) must agree
  grep -q '"pr_created"' "$W/.supervisor/logs/sid-W.jsonl" 2>/dev/null && hit="${hit}W"
  grep -q '"pr_created"' "$P/.supervisor/logs/sid-P.jsonl" 2>/dev/null && hit="${hit}P"
  grep -q '"pr_created"' "$O_WT/.supervisor/logs/sid-O.jsonl" 2>/dev/null && hit="${hit}O"
  case "$out" in *DRY_RUN_DISPATCH*) hit="${hit}+dispatch" ;; esac
  printf '%s' "${hit:-none}"
}

# The mutants: a full copy of the scripts dir (siblings included), one script's session-dir call
# reverted to the bare process dir. `sed` that changes nothing is itself a failure.
MUT8="$SB/mut8"
mk_mutant() { # mk_mutant <script> <sed expr>
  rm -rf "$MUT8/$1.d"; mkdir -p "$MUT8/$1.d"; cp -R "$HERE/." "$MUT8/$1.d/" 2>/dev/null
  sed "$2" "$HERE/$1" > "$MUT8/$1.d/$1"
  if cmp -s "$HERE/$1" "$MUT8/$1.d/$1"; then no "mutant $1: the sed changed nothing"; return 1; fi
  ok "mutant $1: built (session-dir call reverted)"
}
mk_mutant reproject-state-on-terminal.sh 's/lw_run_root "\$(lw_session_dir "\$_rp_input")"/lw_run_root/'
mk_mutant send-telemetry.sh 's/_st_sd="\$(lw_session_run_root "\$INPUT")"/_st_sd="$PWD"/'
mk_mutant session-resume.sh 's/_sr_dir="\$(lw_session_run_root "\$INPUT")"/_sr_dir="$PWD"/'
mk_mutant hook-dispatch-on-pr-create.sh 's/_hd_dir="\$(lw_session_run_root "\$INPUT")"/_hd_dir="$PWD"/'

# expectations: W (and W/sub) -> the worktree; another repo -> the primary, unchanged
for spec in "reproject-state-on-terminal.sh:leg_reproject:W:P" \
            "send-telemetry.sh:leg_send_telemetry:W:P" \
            "session-resume.sh:leg_session_resume:W:P" \
            "hook-dispatch-on-pr-create.sh:leg_hook_dispatch:W+dispatch:P+dispatch"; do
  s="${spec%%:*}"; rest="${spec#*:}"; fn="${rest%%:*}"; rest="${rest#*:}"; want_w="${rest%%:*}"; want_o="${rest#*:}"
  eq "$s: .cwd = W -> works in the worktree" "$want_w" "$($fn "$HERE" "$W")"
  eq "$s: .cwd = W/sub -> works in the worktree" "$want_w" "$($fn "$HERE" "$W/sub")"
  eq "$s: .cwd in ANOTHER repo -> not adopted (the primary, as before)" "$want_o" "$($fn "$HERE" "$O_WT/sub")"
  got="$($fn "$MUT8/$s.d" "$W")"
  if [ "$got" != "$want_w" ]; then ok "$s: the reverted mutant FAILS the W leg (got '$got')"; else no "$s: the reverted mutant still passes the W leg — the leg does not test the redirect"; fi
done

echo ""
echo "passed: $PASS  failed: $FAIL"
[ "$FAIL" -eq 0 ]
