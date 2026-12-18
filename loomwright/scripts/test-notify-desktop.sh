#!/usr/bin/env bash
# test-notify-desktop.sh — deterministic, sandboxed self-tests for notify-desktop.sh.
#
# Harness style mirrors test-webhook.sh / test-notify-click-target.sh (pass/fail
# helpers, RESULT summary line, exit 0 all-pass / 1 any-fail). Not counted by
# the doc-currency gate.
#
# Core assertion: notify-desktop.sh is a fail-safe emitter — it must exit 0 on
# EVERY path (missing jq, missing notifiers, malformed payload, unknown event,
# opt-out, scope-gate suppression, headless Linux, ...). Every case below
# asserts RC=0 in addition to its behavioral assertion.
#
# Sandboxing: the SUT is always run with PATH pointing at a temp bin dir that
# contains ONLY symlinks to the coreutils the script legitimately needs plus
# tiny stub scripts for the notifier / timeout binaries under test. The stubs
# record their invocation (name + args) to a per-test marker directory instead
# of touching the OS notification service — so NO real notification can ever
# fire, and absence/presence of a marker file is the observable behavior.
#
# Platform guard: dispatch-branch tests are host-guarded via `uname -s` —
# Darwin-branch tests run only on macOS, Linux-branch tests only on Linux; the
# other set is SKIPped green. Early-exit tests (opt-out, empty stdin, no jq,
# unknown event, scope gate, debounce) run on any host.
#
# bash-3.2 + Linux CI safe: no mapfile, no `stat`, numerics validated before
# arithmetic, no reliance on `timeout` existing on the host (the timeout /
# gtimeout binaries the SUT probes for are OUR stubs).
#
# EXIT: 0 on full pass, 1 on any failure.

. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/hermetic-test-env.sh"
set -u
set -o pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SUT="$SCRIPT_DIR/notify-desktop.sh"
BASH_BIN="$(command -v bash)"
HOST_OS="$(uname -s 2>/dev/null || echo unknown)"

if [ ! -f "$SUT" ]; then
  echo "FATAL  notify-desktop.sh not found: $SUT" >&2
  exit 1
fi
if ! command -v jq >/dev/null 2>&1; then
  echo "FATAL  jq required to run these self-tests" >&2
  exit 1
fi

PASS_COUNT=0
FAIL_COUNT=0
SKIP_COUNT=0
declare -a FAIL_LINES=()

pass() { echo "PASS  $1"; PASS_COUNT=$((PASS_COUNT + 1)); }
fail() { echo "FAIL  $1"; FAIL_LINES+=("FAIL  $1"); FAIL_COUNT=$((FAIL_COUNT + 1)); }
skip() { echo "SKIP  $1"; SKIP_COUNT=$((SKIP_COUNT + 1)); }

assert_eq() {
  local label="$1" expected="$2" actual="$3"
  if [ "$expected" = "$actual" ]; then pass "$label"; else fail "$label  expected='$expected' actual='$actual'"; fi
}
assert_file_absent() {
  local label="$1" f="$2"
  if [ ! -e "$f" ]; then pass "$label"; else fail "$label  unexpected file: $f ($(cat "$f" 2>/dev/null | tr '\n' '|'))"; fi
}
assert_file_present() {
  local label="$1" f="$2"
  if [ -e "$f" ]; then pass "$label"; else fail "$label  expected file missing: $f"; fi
}
assert_file_match() {
  local label="$1" needle="$2" f="$3"
  if [ -e "$f" ] && grep -qF -- "$needle" "$f" 2>/dev/null; then
    pass "$label"
  else
    fail "$label  needle='$needle' not in $f ($(cat "$f" 2>/dev/null | tr '\n' '|'))"
  fi
}

TMP_ROOT="$(mktemp -d)"
trap 'rm -rf "$TMP_ROOT"' EXIT INT TERM

# ---- Sandbox construction ----------------------------------------------------
# Base tools = every external binary notify-desktop.sh (and the pure
# notify-click-target.sh helper it shells out to) legitimately uses on its
# non-notifier paths. Notifiers (terminal-notifier / osascript / notify-send)
# and timeout / gtimeout are NEVER linked — only stubbed per-sandbox.
# tr/cksum/mv/rm serve the per-session group key and the bounded replay
# ledger — without them the SUT would silently skip both and the G*/R* cases
# below would pass vacuously.
BASE_TOOLS="bash cat date mkdir find tail grep sed head dirname uname tr cksum mv rm"

# build_sandbox <name> — creates $TMP_ROOT/<name>/ with base tools + jq linked.
# Echoes the sandbox bin dir path.
build_sandbox() {
  local dir="$TMP_ROOT/$1" t p
  mkdir -p "$dir"
  for t in $BASE_TOOLS jq; do
    p="$(command -v "$t" 2>/dev/null || true)"
    [ -n "$p" ] && ln -s "$p" "$dir/$t" 2>/dev/null
  done
  printf '%s' "$dir"
}

# add_stub <bindir> <name> — recording stub: appends "$*" to
# $LOOM_TEST_MARKER_DIR/<name>.invoked and exits 0. Never notifies.
add_stub() {
  local bindir="$1" name="$2"
  cat > "$bindir/$name" <<STUB
#!/usr/bin/env bash
printf '%s\n' "\$*" >> "\${LOOM_TEST_MARKER_DIR:?}/$name.invoked"
exit 0
STUB
  chmod +x "$bindir/$name"
}

# add_timeout_stub <bindir> <name> — records invocation, then drops the
# duration arg and execs the wrapped command (so the notifier stub downstream
# still runs, mirroring real timeout semantics without any waiting).
add_timeout_stub() {
  local bindir="$1" name="$2"
  cat > "$bindir/$name" <<STUB
#!/usr/bin/env bash
printf '%s\n' "\$*" >> "\${LOOM_TEST_MARKER_DIR:?}/$name.invoked"
shift
exec "\$@"
STUB
  chmod +x "$bindir/$name"
}

# ---- Sandboxes ----------------------------------------------------------------
SB_BARE="$(build_sandbox sb-bare)"                    # jq present, NO notifiers, NO timeout
SB_NOJQ="$(build_sandbox sb-nojq)"                    # jq REMOVED, notifier stubs present
rm -f "$SB_NOJQ/jq"
add_stub "$SB_NOJQ" osascript
add_stub "$SB_NOJQ" notify-send

SB_ALLSTUB="$(build_sandbox sb-allstub)"              # both notifier stubs (early-exit proofs)
add_stub "$SB_ALLSTUB" osascript
add_stub "$SB_ALLSTUB" notify-send

SB_OSA="$(build_sandbox sb-osa)"                      # Darwin: osascript only, no timeout
add_stub "$SB_OSA" osascript

SB_OSA_T="$(build_sandbox sb-osa-t)"                  # Darwin: osascript + timeout + gtimeout
add_stub "$SB_OSA_T" osascript
add_timeout_stub "$SB_OSA_T" timeout
add_timeout_stub "$SB_OSA_T" gtimeout

SB_OSA_GT="$(build_sandbox sb-osa-gt)"                # Darwin: osascript + gtimeout only
add_stub "$SB_OSA_GT" osascript
add_timeout_stub "$SB_OSA_GT" gtimeout

SB_TN="$(build_sandbox sb-tn)"                        # Darwin: terminal-notifier + osascript
add_stub "$SB_TN" terminal-notifier
add_stub "$SB_TN" osascript

SB_NS="$(build_sandbox sb-ns)"                        # Linux: notify-send only, no timeout
add_stub "$SB_NS" notify-send

SB_NS_T="$(build_sandbox sb-ns-t)"                    # Linux: notify-send + timeout + gtimeout
add_stub "$SB_NS_T" notify-send
add_timeout_stub "$SB_NS_T" timeout
add_timeout_stub "$SB_NS_T" gtimeout

SB_NS_GT="$(build_sandbox sb-ns-gt)"                  # Linux: notify-send + gtimeout only
add_stub "$SB_NS_GT" notify-send
add_timeout_stub "$SB_NS_GT" gtimeout

# ---- Payloads -----------------------------------------------------------------
P_NOTIFICATION='{"hook_event_name":"Notification","notification_type":"idle_prompt","message":"Claude is waiting on you now"}'
P_ASK='{"hook_event_name":"PreToolUse","tool_name":"AskUserQuestion","tool_input":{"questions":[{"question":"Proceed with the plan?"}]}}'
P_OTHER_TOOL='{"hook_event_name":"PreToolUse","tool_name":"Bash","tool_input":{"command":"ls"}}'
P_UNKNOWN='{"hook_event_name":"PostToolUse","tool_name":"Bash"}'
P_MALFORMED='{{{ not json at all'

# ---- Runner --------------------------------------------------------------------
# run_sut <bindir> <payload> [VAR=val ...]
#   Fresh working dir + fresh marker dir per call. Safe env defaults (debounce
#   off, click off, scope all, notifications on, headless-neutral DISPLAY);
#   trailing VAR=val args override the defaults (env: later wins).
#   Sets: RC, WD, MARKER, ERRFILE.
CASE_N=0
run_sut() {
  local bindir="$1" payload="$2"
  shift 2
  CASE_N=$((CASE_N + 1))
  WD="$TMP_ROOT/wd-$CASE_N"
  MARKER="$TMP_ROOT/markers-$CASE_N"
  ERRFILE="$TMP_ROOT/err-$CASE_N"
  mkdir -p "$WD" "$MARKER"
  RC=0
  ( cd "$WD" && printf '%s' "$payload" | env \
      PATH="$bindir" \
      LOOM_TEST_MARKER_DIR="$MARKER" \
      LOOMWRIGHT_DESKTOP_NOTIFICATIONS=1 \
      LOOMWRIGHT_NOTIFY_DEBOUNCE=0 \
      LOOMWRIGHT_NOTIFY_CLICK=off \
      LOOMWRIGHT_NOTIFY_SCOPE=all \
      DISPLAY= WAYLAND_DISPLAY= \
      CLAUDE_CODE_SESSION_ID= \
      CLAUDE_CODE_ENTRYPOINT= \
      "$@" "$BASH_BIN" "$SUT" ) >/dev/null 2>"$ERRFILE" || RC=$?
}

# rerun_sut_same_wd <bindir> <payload> [VAR=val ...] — like run_sut but reuses
# the CURRENT $WD and $MARKER (for the debounce coalescing case).
rerun_sut_same_wd() {
  local bindir="$1" payload="$2"
  shift 2
  RC=0
  ( cd "$WD" && printf '%s' "$payload" | env \
      PATH="$bindir" \
      LOOM_TEST_MARKER_DIR="$MARKER" \
      LOOMWRIGHT_DESKTOP_NOTIFICATIONS=1 \
      LOOMWRIGHT_NOTIFY_DEBOUNCE=0 \
      LOOMWRIGHT_NOTIFY_CLICK=off \
      LOOMWRIGHT_NOTIFY_SCOPE=all \
      DISPLAY= WAYLAND_DISPLAY= \
      CLAUDE_CODE_SESSION_ID= \
      CLAUDE_CODE_ENTRYPOINT= \
      "$@" "$BASH_BIN" "$SUT" ) >/dev/null 2>>"$ERRFILE" || RC=$?
}

# wait_for_file <path> — poll up to ~5s for a detached (fire_detached) stub to
# land its marker. Returns 0 if it appears.
wait_for_file() {
  local f="$1" i=0
  while [ "$i" -lt 50 ]; do
    [ -e "$f" ] && return 0
    sleep 0.1
    i=$((i + 1))
  done
  [ -e "$f" ]
}

# marker_lines <path> — line count (0 if absent); grep -c gives a clean number
# on both BSD and GNU (unlike wc -l's padded output).
marker_lines() {
  grep -c '' "$1" 2>/dev/null || echo 0
}

echo "==== Early-exit paths (platform-agnostic; run on any host) ===="

# Case A1: opt-out gate — LOOMWRIGHT_DESKTOP_NOTIFICATIONS=0 is a silent no-op
# even with notifier stubs on PATH.
run_sut "$SB_ALLSTUB" "$P_NOTIFICATION" LOOMWRIGHT_DESKTOP_NOTIFICATIONS=0
assert_eq          "A1 opt-out exit 0" "0" "$RC"
assert_file_absent "A1 opt-out: no notifier invoked (osascript)" "$MARKER/osascript.invoked"
assert_file_absent "A1 opt-out: no notifier invoked (notify-send)" "$MARKER/notify-send.invoked"

# Case A2: empty stdin → silent exit 0.
run_sut "$SB_ALLSTUB" ""
assert_eq          "A2 empty stdin exit 0" "0" "$RC"
assert_file_absent "A2 empty stdin: no notifier invoked" "$MARKER/osascript.invoked"

# Case A3: jq absent from PATH → graceful skip (stderr note), exit 0, no dispatch.
run_sut "$SB_NOJQ" "$P_NOTIFICATION"
assert_eq          "A3 no-jq exit 0" "0" "$RC"
assert_file_match  "A3 no-jq: skip note on stderr" "jq not on PATH" "$ERRFILE"
assert_file_absent "A3 no-jq: no notifier invoked" "$MARKER/osascript.invoked"

# Case A4: unknown hook event → silent exit 0.
run_sut "$SB_ALLSTUB" "$P_UNKNOWN"
assert_eq          "A4 unknown event exit 0" "0" "$RC"
assert_file_absent "A4 unknown event: no notifier invoked" "$MARKER/osascript.invoked"

# Case A5: malformed JSON payload → jq parse fails → treated as unknown → exit 0.
run_sut "$SB_ALLSTUB" "$P_MALFORMED"
assert_eq          "A5 malformed payload exit 0" "0" "$RC"
assert_file_absent "A5 malformed payload: no notifier invoked" "$MARKER/osascript.invoked"

# Case A6: PreToolUse for a tool other than AskUserQuestion → noise-filtered.
run_sut "$SB_ALLSTUB" "$P_OTHER_TOOL"
assert_eq          "A6 non-AskUserQuestion PreToolUse exit 0" "0" "$RC"
assert_file_absent "A6 non-AskUserQuestion: no notifier invoked" "$MARKER/osascript.invoked"

# Case A7: scope gate — default plugin scope + bare cwd (no .supervisor markers,
# no transcript) suppresses an AskUserQuestion notification.
run_sut "$SB_ALLSTUB" "$P_ASK" LOOMWRIGHT_NOTIFY_SCOPE=plugin
assert_eq          "A7 scope-gated AskUserQuestion exit 0" "0" "$RC"
assert_file_absent "A7 scope gate: no notifier invoked (osascript)" "$MARKER/osascript.invoked"
assert_file_absent "A7 scope gate: no notifier invoked (notify-send)" "$MARKER/notify-send.invoked"

echo ""
echo "==== Darwin dispatch branch (host-guarded) ===="
if [ "$HOST_OS" = "Darwin" ]; then
  # Case D1: notifiers ABSENT (no terminal-notifier, no osascript) → graceful
  # no-op: exit 0, no crash, nothing invoked. THE macOS no-notifier contract.
  run_sut "$SB_BARE" "$P_NOTIFICATION"
  assert_eq "D1 macOS no notifiers → graceful no-op exit 0" "0" "$RC"

  # Case D2: osascript fallback path (no terminal-notifier, no timeout binary
  # of any flavor → run_bounded runs the notifier DIRECTLY, still exit 0).
  run_sut "$SB_OSA" "$P_NOTIFICATION"
  assert_eq         "D2 osascript path exit 0" "0" "$RC"
  assert_file_match "D2 osascript invoked with notification body" "Claude is waiting on you now" "$MARKER/osascript.invoked"
  assert_file_match "D2 osascript invoked with title" "Claude is waiting on you" "$MARKER/osascript.invoked"

  # Case D3: timeout selection — BOTH timeout and gtimeout available →
  # `timeout` must win; gtimeout must NOT be invoked.
  run_sut "$SB_OSA_T" "$P_NOTIFICATION"
  assert_eq           "D3 both-timeouts exit 0" "0" "$RC"
  assert_file_present "D3 timeout selected when both available" "$MARKER/timeout.invoked"
  assert_file_absent  "D3 gtimeout NOT selected when timeout available" "$MARKER/gtimeout.invoked"
  assert_file_match   "D3 timeout wraps with 3s ceiling" "3 osascript" "$MARKER/timeout.invoked"
  assert_file_present "D3 notifier still runs through the timeout wrapper" "$MARKER/osascript.invoked"

  # Case D4: timeout selection — only gtimeout available → gtimeout chosen.
  run_sut "$SB_OSA_GT" "$P_NOTIFICATION"
  assert_eq           "D4 gtimeout-only exit 0" "0" "$RC"
  assert_file_present "D4 gtimeout selected as fallback" "$MARKER/gtimeout.invoked"
  assert_file_match   "D4 gtimeout wraps with 3s ceiling" "3 osascript" "$MARKER/gtimeout.invoked"

  # Case D5: terminal-notifier clickable path (click=activate). fire_detached
  # backgrounds the notifier, so poll for the marker instead of asserting
  # immediately (detached side effect — never assert before it lands).
  run_sut "$SB_TN" "$P_ASK" LOOMWRIGHT_NOTIFY_CLICK=activate
  assert_eq "D5 terminal-notifier path exit 0" "0" "$RC"
  if wait_for_file "$MARKER/terminal-notifier.invoked"; then
    pass "D5 terminal-notifier invoked (detached)"
    assert_file_match "D5 clickable banner uses -activate + Claude bundle id" "-activate com.anthropic.claudefordesktop" "$MARKER/terminal-notifier.invoked"
    assert_file_match "D5 banner carries the question text" "Proceed with the plan?" "$MARKER/terminal-notifier.invoked"
  else
    fail "D5 terminal-notifier invoked (detached)  marker never appeared"
  fi
  assert_file_absent "D5 osascript fallback NOT used when terminal-notifier handles it" "$MARKER/osascript.invoked"

  # Case D6: terminal-notifier present but click=off → CLICK_ACTION=none →
  # falls back to osascript; terminal-notifier must NOT be invoked.
  run_sut "$SB_TN" "$P_NOTIFICATION" LOOMWRIGHT_NOTIFY_CLICK=off
  assert_eq          "D6 click-off exit 0" "0" "$RC"
  assert_file_absent "D6 click-off: terminal-notifier not used" "$MARKER/terminal-notifier.invoked"
  assert_file_present "D6 click-off: osascript fallback used" "$MARKER/osascript.invoked"

  # Case D7: debounce coalescing — with a 60s window, a second fire in the same
  # working dir within the window is suppressed (single marker line).
  run_sut "$SB_OSA" "$P_NOTIFICATION" LOOMWRIGHT_NOTIFY_DEBOUNCE=60
  RC1="$RC"
  rerun_sut_same_wd "$SB_OSA" "$P_NOTIFICATION" LOOMWRIGHT_NOTIFY_DEBOUNCE=60
  assert_eq "D7 debounce first fire exit 0" "0" "$RC1"
  assert_eq "D7 debounce second fire exit 0" "0" "$RC"
  assert_eq "D7 second fire within window suppressed (1 invocation)" "1" "$(marker_lines "$MARKER/osascript.invoked")"
else
  skip "Darwin dispatch cases D1-D7 (host is $HOST_OS)"
fi

echo ""
echo "==== Linux dispatch branch (host-guarded) ===="
if [ "$HOST_OS" = "Linux" ]; then
  # Case L1: notify-send ABSENT → graceful no-op: exit 0, no crash.
  run_sut "$SB_BARE" "$P_NOTIFICATION"
  assert_eq "L1 Linux no notify-send → graceful no-op exit 0" "0" "$RC"

  # Case L2: notify-send present but HEADLESS (no DISPLAY/WAYLAND_DISPLAY) →
  # channel-detect skips cleanly; notify-send must NOT be invoked.
  run_sut "$SB_NS" "$P_NOTIFICATION"
  assert_eq          "L2 headless exit 0" "0" "$RC"
  assert_file_absent "L2 headless: notify-send not invoked" "$MARKER/notify-send.invoked"

  # Case L3: notify-send + display server present → dispatched (no timeout
  # binary of any flavor → run directly, still exit 0).
  run_sut "$SB_NS" "$P_NOTIFICATION" DISPLAY=:0
  assert_eq         "L3 notify-send path exit 0" "0" "$RC"
  assert_file_match "L3 notify-send invoked with body" "Claude is waiting on you now" "$MARKER/notify-send.invoked"
  assert_file_match "L3 notify-send app name" "Claude Code" "$MARKER/notify-send.invoked"

  # Case L4: timeout selection — BOTH available → `timeout` wins.
  run_sut "$SB_NS_T" "$P_NOTIFICATION" DISPLAY=:0
  assert_eq           "L4 both-timeouts exit 0" "0" "$RC"
  assert_file_present "L4 timeout selected when both available" "$MARKER/timeout.invoked"
  assert_file_absent  "L4 gtimeout NOT selected when timeout available" "$MARKER/gtimeout.invoked"
  assert_file_match   "L4 timeout wraps with 3s ceiling" "3 notify-send" "$MARKER/timeout.invoked"
  assert_file_present "L4 notifier still runs through the timeout wrapper" "$MARKER/notify-send.invoked"

  # Case L5: timeout selection — only gtimeout available → gtimeout chosen.
  run_sut "$SB_NS_GT" "$P_NOTIFICATION" DISPLAY=:0
  assert_eq           "L5 gtimeout-only exit 0" "0" "$RC"
  assert_file_present "L5 gtimeout selected as fallback" "$MARKER/gtimeout.invoked"
  assert_file_match   "L5 gtimeout wraps with 3s ceiling" "3 notify-send" "$MARKER/gtimeout.invoked"

  # Case L6: debounce coalescing on the Linux branch.
  run_sut "$SB_NS" "$P_NOTIFICATION" DISPLAY=:0 LOOMWRIGHT_NOTIFY_DEBOUNCE=60
  RC1="$RC"
  rerun_sut_same_wd "$SB_NS" "$P_NOTIFICATION" DISPLAY=:0 LOOMWRIGHT_NOTIFY_DEBOUNCE=60
  assert_eq "L6 debounce first fire exit 0" "0" "$RC1"
  assert_eq "L6 debounce second fire exit 0" "0" "$RC"
  assert_eq "L6 second fire within window suppressed (1 invocation)" "1" "$(marker_lines "$MARKER/notify-send.invoked")"
else
  skip "Linux dispatch cases L1-L6 (host is $HOST_OS)"
fi

# ---- Per-session group + per-tool_use_id replay de-duplication ---------------
# Host-independent assertions read the audit lines the SUT appends to
# $WD/.supervisor/logs/notifications.log before dispatch:
#   "<ts> notify group=<TN_GROUP> tool_use_id=<id|->" and
#   "<ts> skip replay tool_use_id=<id>".
# SB_BARE has no notifier on any host, so these cases never dispatch; the
# Darwin-only sub-assertions use the SB_TN / SB_OSA recording stubs.

# count_in <fixed-string> <file> — matching line count (0 if absent). grep -c
# prints "0" AND exits 1 on no match, so default the captured value instead of
# `|| echo 0` (which would yield "0\n0").
count_in() {
  local n
  n="$(grep -cF -- "$1" "$2" 2>/dev/null)"
  printf '%s' "${n:-0}"
}
# logged_group <file> — the group named by the LAST notify audit line.
logged_group() {
  grep -F ' notify group=' "$1" 2>/dev/null | tail -1 | sed -n 's/.* notify group=\([^ ]*\) .*/\1/p'
}
# ask_payload <session_id|""> <tool_use_id|""> — AskUserQuestion payload;
# an empty argument omits that key entirely.
ask_payload() {
  jq -nc --arg s "$1" --arg t "$2" \
    '{hook_event_name:"PreToolUse", tool_name:"AskUserQuestion",
      tool_input:{questions:[{question:"Proceed with the plan?"}]}}
     + (if $s == "" then {} else {session_id:$s} end)
     + (if $t == "" then {} else {tool_use_id:$t} end)'
}
# expected_path_group <dir> — what the SUT's cksum fallback must produce.
expected_path_group() {
  local out
  out="$(printf '%s' "$(cd "$1" && pwd -P)" | cksum)"
  printf 'loomwright-p%s' "${out%% *}"
}

echo ""
echo "==== Per-session notification group (audit line: any host) ===="

# Case G1: two different sessions → two different groups, each
# loomwright-<first 8 SANITISED chars>. Session A's raw id carries a '.' that
# sanitisation must drop ("ab.cd-ef_gh…" → "abcd-ef_").
P_G_A1="$(ask_payload "ab.cd-ef_gh-1111" "toolu_g1")"
P_G_B="$(ask_payload "zz99yy88-2222" "toolu_g2")"
P_G_A2="$(ask_payload "ab.cd-ef_gh-1111" "toolu_g3")"
run_sut "$SB_BARE" "$P_G_A1"
assert_eq "G1 session A exit 0" "0" "$RC"
G1_A="$(logged_group "$WD/.supervisor/logs/notifications.log")"
run_sut "$SB_BARE" "$P_G_B"
G1_B="$(logged_group "$WD/.supervisor/logs/notifications.log")"
run_sut "$SB_BARE" "$P_G_A2"
G1_A2="$(logged_group "$WD/.supervisor/logs/notifications.log")"
assert_eq "G1 session A group = loomwright-<first 8 sanitised chars>" "loomwright-abcd-ef_" "$G1_A"
assert_eq "G1 session B group = loomwright-<first 8 sanitised chars>" "loomwright-zz99yy88" "$G1_B"
if [ -n "$G1_A" ] && [ "$G1_A" != "$G1_B" ]; then
  pass "G1 two sessions land in two different groups"
else
  fail "G1 two sessions land in two different groups  A='$G1_A' B='$G1_B'"
fi
assert_eq "G1 a later payload from session A reuses A's group" "$G1_A" "$G1_A2"

# Case G2: the session-id env var is the fallback when the payload has none,
# and the payload's .session_id wins when both are set (run_sut blanks the
# env var by default, so each run sets it explicitly).
run_sut "$SB_BARE" "$(ask_payload "" "toolu_g4")" CLAUDE_CODE_SESSION_ID=envsess1-xyz
assert_eq "G2 env session id fallback group" "loomwright-envsess1" "$(logged_group "$WD/.supervisor/logs/notifications.log")"
run_sut "$SB_BARE" "$(ask_payload "paysess1-abc" "toolu_g4b")" CLAUDE_CODE_SESSION_ID=envsess1-xyz
assert_eq "G2 payload session id wins over the env var" "loomwright-paysess1" "$(logged_group "$WD/.supervisor/logs/notifications.log")"

# Case G3: no session id anywhere → loomwright-p<cksum of the checkout path>;
# two dirs differ, and re-running from the same dir is stable.
run_sut "$SB_BARE" "$(ask_payload "" "toolu_g5")"
G3_WD1="$WD"
G3_1="$(logged_group "$WD/.supervisor/logs/notifications.log")"
run_sut "$SB_BARE" "$(ask_payload "" "toolu_g6")"
G3_2="$(logged_group "$WD/.supervisor/logs/notifications.log")"
assert_eq "G3 dir 1 group = loomwright-p<cksum of path>" "$(expected_path_group "$G3_WD1")" "$G3_1"
assert_eq "G3 dir 2 group = loomwright-p<cksum of path>" "$(expected_path_group "$WD")" "$G3_2"
if [ -n "$G3_1" ] && [ "$G3_1" != "$G3_2" ]; then
  pass "G3 two checkout dirs → two different path-hash groups"
else
  fail "G3 two checkout dirs → two different path-hash groups  1='$G3_1' 2='$G3_2'"
fi
WD="$G3_WD1"
rerun_sut_same_wd "$SB_BARE" "$(ask_payload "" "toolu_g7")"
assert_eq "G3 re-run from the same dir → same group" "$G3_1" "$(logged_group "$WD/.supervisor/logs/notifications.log")"

if [ "$HOST_OS" = "Darwin" ]; then
  # Case G4: the terminal-notifier invocation itself carries the per-session
  # -group (detached → poll for the marker).
  run_sut "$SB_TN" "$P_G_A1" LOOMWRIGHT_NOTIFY_CLICK=activate
  G4_A_MARK="$MARKER/terminal-notifier.invoked"
  run_sut "$SB_TN" "$P_G_B" LOOMWRIGHT_NOTIFY_CLICK=activate
  G4_B_MARK="$MARKER/terminal-notifier.invoked"
  if wait_for_file "$G4_A_MARK" && wait_for_file "$G4_B_MARK"; then
    assert_file_match "G4 session A banner uses -group loomwright-abcd-ef_" "-group loomwright-abcd-ef_ " "$G4_A_MARK"
    assert_file_match "G4 session B banner uses -group loomwright-zz99yy88" "-group loomwright-zz99yy88 " "$G4_B_MARK"
  else
    fail "G4 terminal-notifier invoked for both sessions  marker never appeared"
  fi
else
  skip "G4 terminal-notifier -group stub assertion (host is $HOST_OS)"
fi

echo ""
echo "==== Replay de-duplication per tool_use_id ===="

# Case R1: the same ask (same tool_use_id) fed twice, debounce off → exactly
# one notify line + one skip-replay line; the ledger holds the id once.
P_R1="$(ask_payload "s2dtest-r1" "toolu_replay_1")"
run_sut "$SB_BARE" "$P_R1"
RC1="$RC"
rerun_sut_same_wd "$SB_BARE" "$P_R1"
R1_LOG="$WD/.supervisor/logs/notifications.log"
assert_eq "R1 first fire exit 0" "0" "$RC1"
assert_eq "R1 replay exit 0" "0" "$RC"
assert_eq "R1 same tool_use_id twice → exactly 1 notify line" "1" "$(count_in ' notify group=' "$R1_LOG")"
assert_eq "R1 same tool_use_id twice → exactly 1 skip replay line" "1" "$(count_in ' skip replay tool_use_id=toolu_replay_1' "$R1_LOG")"
assert_eq "R1 ledger holds the id once" "1" "$(count_in 'toolu_replay_1' "$WD/.supervisor/logs/.notified-ids")"

# Case R2: two different tool_use_ids → two notify lines, no skip.
run_sut "$SB_BARE" "$(ask_payload "s2dtest-r2" "toolu_r2_a")"
rerun_sut_same_wd "$SB_BARE" "$(ask_payload "s2dtest-r2" "toolu_r2_b")"
assert_eq "R2 two different tool_use_ids → 2 notify lines" "2" "$(count_in ' notify group=' "$WD/.supervisor/logs/notifications.log")"
assert_eq "R2 two different tool_use_ids → 0 skip lines" "0" "$(count_in 'skip replay' "$WD/.supervisor/logs/notifications.log")"

# Case R3: no tool_use_id → every call fires; nothing is recorded.
P_R3="$(ask_payload "s2dtest-r3" "")"
run_sut "$SB_BARE" "$P_R3"
rerun_sut_same_wd "$SB_BARE" "$P_R3"
rerun_sut_same_wd "$SB_BARE" "$P_R3"
assert_eq "R3 no tool_use_id → all 3 calls notify" "3" "$(count_in ' notify group=' "$WD/.supervisor/logs/notifications.log")"
assert_eq "R3 no tool_use_id → audit line says tool_use_id=-" "3" "$(count_in 'tool_use_id=-' "$WD/.supervisor/logs/notifications.log")"
assert_file_absent "R3 no tool_use_id → no ledger written" "$WD/.supervisor/logs/.notified-ids"

# Case R4: Notification events are never de-duplicated.
run_sut "$SB_BARE" "$P_NOTIFICATION"
rerun_sut_same_wd "$SB_BARE" "$P_NOTIFICATION"
assert_eq "R4 Notification event twice → 2 notify lines" "2" "$(count_in ' notify group=' "$WD/.supervisor/logs/notifications.log")"

# Case R5: an ask whose banner the DEBOUNCE suppressed is still recorded at
# first sight, so its replay is a skip — never a late banner.
run_sut "$SB_BARE" "$(ask_payload "s2dtest-r5" "toolu_r5_a")" LOOMWRIGHT_NOTIFY_DEBOUNCE=60
rerun_sut_same_wd "$SB_BARE" "$(ask_payload "s2dtest-r5" "toolu_r5_b")" LOOMWRIGHT_NOTIFY_DEBOUNCE=60
R5_LOG="$WD/.supervisor/logs/notifications.log"
assert_eq "R5 precondition: 2nd ask debounced (1 notify line so far)" "1" "$(count_in ' notify group=' "$R5_LOG")"
rerun_sut_same_wd "$SB_BARE" "$(ask_payload "s2dtest-r5" "toolu_r5_b")" LOOMWRIGHT_NOTIFY_DEBOUNCE=0
assert_eq "R5 replay of a debounced ask → skip replay" "1" "$(count_in 'skip replay tool_use_id=toolu_r5_b' "$R5_LOG")"
assert_eq "R5 replay of a debounced ask → still only 1 notify line" "1" "$(count_in ' notify group=' "$R5_LOG")"

# Case R6: the ledger is bounded to the newest 200 ids — seed 200, add one,
# the oldest rolls off, and a re-ask of it notifies again.
R6_WD="$TMP_ROOT/wd-$((CASE_N + 1))"
mkdir -p "$R6_WD/.supervisor/logs"
i=0
while [ "$i" -lt 200 ]; do
  printf 'toolu_old_%s\n' "$i" >> "$R6_WD/.supervisor/logs/.notified-ids"
  i=$((i + 1))
done
run_sut "$SB_BARE" "$(ask_payload "s2dtest-r6" "toolu_new_201")"
assert_eq "R6 runner reused the seeded dir" "$R6_WD" "$WD"
R6_IDS="$WD/.supervisor/logs/.notified-ids"
assert_eq "R6 ledger holds at most 200 ids" "200" "$(marker_lines "$R6_IDS")"
assert_eq "R6 newest id is recorded" "1" "$(count_in 'toolu_new_201' "$R6_IDS")"
R6_OLD0="$(grep -cxF 'toolu_old_0' "$R6_IDS" 2>/dev/null)"
assert_eq "R6 oldest id rolled off" "0" "${R6_OLD0:-0}"
R6_OLD1="$(grep -cxF 'toolu_old_1' "$R6_IDS" 2>/dev/null)"
assert_eq "R6 second-oldest id kept" "1" "${R6_OLD1:-0}"
assert_file_absent "R6 trim temp file cleaned up" "$(ls "$WD/.supervisor/logs/".notified-ids.tmp.* 2>/dev/null | head -1)"
rerun_sut_same_wd "$SB_BARE" "$(ask_payload "s2dtest-r6" "toolu_old_0")"
assert_eq "R6 re-ask of the rolled-off id notifies again" "1" "$(count_in 'tool_use_id=toolu_old_0' "$WD/.supervisor/logs/notifications.log")"
assert_eq "R6 re-ask of the rolled-off id is not a skip" "0" "$(count_in 'skip replay' "$WD/.supervisor/logs/notifications.log")"

if [ "$HOST_OS" = "Darwin" ]; then
  # Case R7: the stub itself fires once for a replayed id (osascript path is
  # synchronous — no polling), twice for two ids.
  run_sut "$SB_OSA" "$P_R1"
  rerun_sut_same_wd "$SB_OSA" "$P_R1"
  assert_eq "R7 Darwin stub: same tool_use_id twice → 1 notifier invocation" "1" "$(marker_lines "$MARKER/osascript.invoked")"
  run_sut "$SB_OSA" "$(ask_payload "s2dtest-r7" "toolu_r7_a")"
  rerun_sut_same_wd "$SB_OSA" "$(ask_payload "s2dtest-r7" "toolu_r7_b")"
  assert_eq "R7 Darwin stub: two tool_use_ids → 2 notifier invocations" "2" "$(marker_lines "$MARKER/osascript.invoked")"
else
  skip "R7 Darwin stub replay count (host is $HOST_OS)"
fi

echo ""
echo "==== Unwritable ledger / audit log: hook stderr stays clean ===="

# A command-level `cmd >> F 2>/dev/null` does NOT silence the shell's own
# redirect failure (bash opens `>> F` before applying `2>/dev/null` to cmd), so
# a directory/unwritable ledger or notifications.log leaked
# `line N: …: Is a directory` / `Permission denied` to hook stderr. The SUT
# brace-groups each fallible write; these cases pin that. SB_BARE (no notifier)
# keeps the pre-existing notifier stderr→notifications.log redirects out of play.
# assert_stderr_clean <label> — $ERRFILE carries no shell redirect diagnostic.
assert_stderr_clean() {
  if grep -qE 'Is a directory|Permission denied|line [0-9]+:' "$ERRFILE" 2>/dev/null; then
    fail "$1  stderr: $(tr '\n' ' ' < "$ERRFILE")"
  else
    pass "$1"
  fi
}

# Case U1: ledger AND notifications.log are directories → first-sight ledger
# append and the notify audit append both fail; exit 0, stderr clean.
U1_WD="$TMP_ROOT/wd-$((CASE_N + 1))"
mkdir -p "$U1_WD/.supervisor/logs/.notified-ids" "$U1_WD/.supervisor/logs/notifications.log"
run_sut "$SB_BARE" "$(ask_payload "s2dtest-u1" "toolu_u1")"
assert_eq "U1 runner reused the seeded dir" "$U1_WD" "$WD"
assert_eq "U1 directory ledger + directory audit log → exit 0" "0" "$RC"
assert_stderr_clean "U1 directory ledger + directory audit log → no redirect diagnostic on stderr"

# Case U2: the id IS in a readable ledger (replay path) but notifications.log
# is a directory → the skip-replay audit append fails; exit 0, stderr clean.
U2_WD="$TMP_ROOT/wd-$((CASE_N + 1))"
mkdir -p "$U2_WD/.supervisor/logs/notifications.log"
printf 'toolu_u2\n' > "$U2_WD/.supervisor/logs/.notified-ids"
run_sut "$SB_BARE" "$(ask_payload "s2dtest-u2" "toolu_u2")"
assert_eq "U2 runner reused the seeded dir" "$U2_WD" "$WD"
assert_eq "U2 replay with a directory audit log → exit 0" "0" "$RC"
assert_stderr_clean "U2 replay with a directory audit log → no redirect diagnostic on stderr"

# Case U3: the logs dir itself is unwritable (Permission denied on the new
# ledger and the new audit log). The pre-existing debounce file is seeded
# writable so its (out-of-scope) write cannot be the source. Root ignores the
# mode bits, so skip there.
if [ "$(id -u 2>/dev/null || echo 0)" = "0" ]; then
  skip "U3 unwritable logs dir (running as root — mode bits not enforced)"
else
  U3_WD="$TMP_ROOT/wd-$((CASE_N + 1))"
  mkdir -p "$U3_WD/.supervisor/logs"
  : > "$U3_WD/.supervisor/logs/.notify-debounce"
  chmod 555 "$U3_WD/.supervisor/logs"
  run_sut "$SB_BARE" "$(ask_payload "s2dtest-u3" "toolu_u3")"
  chmod 755 "$U3_WD/.supervisor/logs"
  assert_eq "U3 runner reused the seeded dir" "$U3_WD" "$WD"
  assert_eq "U3 unwritable logs dir → exit 0" "0" "$RC"
  assert_stderr_clean "U3 unwritable logs dir → no redirect diagnostic on stderr"
  assert_file_absent "U3 unwritable logs dir → no ledger written" "$WD/.supervisor/logs/.notified-ids"
fi

echo ""
echo "==== Lane banner (lane-guardrails part 2) ===="
# Inside an /automate --parallel lane clone (a valid .supervisor/lane.json) the
# user-question banner names the lane and the coordinator's resume command.
# Host-independent evidence: the audit line's ` lane=<L>` suffix. The banner
# text itself is read from the platform's recording notifier stub.
LANE_PARENT_ID="automate-2026-10-11-090000"
# seed_lane <dir> [<run_id>] — a lane.json the way lane-create writes it.
seed_lane() {
  mkdir -p "$1/.supervisor"
  jq -nc --arg p "$LANE_PARENT_ID" --arg r "${2:-$LANE_PARENT_ID-L2}" \
    '{schema_version: 1, lane: "L2", run_id: $r, parent_run_id: $p, primary: "/x/primary", parallel: 2, max_tokens: null, created: "2026-10-11T09:00:00Z", policy: null}' \
    > "$1/.supervisor/lane.json"
}
# lane_ask <tool_use_id> <header|""> <question> [<cwd>] — ask_payload's shape with
# the given question / header and an optional payload cwd.
lane_ask() {
  ask_payload lnsess01 "$1" | jq -c --arg h "$2" --arg q "$3" --arg c "${4:-}" \
    '(.tool_input.questions = [({question:$q} + (if $h == "" then {} else {header:$h} end))])
     + (if $c == "" then {} else {cwd:$c} end)'
}
LN_SFX=" — answer in the coordinator session: /loomwright:automate --resume $LANE_PARENT_ID"
# banner_file — the recording notifier stub for this host (empty when none is testable here).
case "$HOST_OS" in
  Darwin) LN_SB="$SB_OSA"; LN_STUB=osascript; LN_ENV="DISPLAY=" ;;
  Linux)  LN_SB="$SB_NS";  LN_STUB=notify-send; LN_ENV="DISPLAY=:0" ;;
  *)      LN_SB=""; LN_STUB=""; LN_ENV="DISPLAY=" ;;
esac

# N1: a lane — audit line carries lane=L2; the banner says which lane and which command.
seed_lane "$TMP_ROOT/wd-$((CASE_N + 1))"
run_sut "${LN_SB:-$SB_BARE}" "$(lane_ask toolu_ln1 "Way" "Which way should the lane take?")" "$LN_ENV"
assert_eq "N1 lane banner exit 0" "0" "$RC"
assert_file_match "N1 audit line names the lane" "notify group=loomwright-lnsess01 tool_use_id=toolu_ln1 lane=L2" "$WD/.supervisor/logs/notifications.log"
if [ -n "$LN_STUB" ]; then
  assert_file_match "N1 title: Lane L2 needs your answer" "Lane L2 needs your answer" "$MARKER/$LN_STUB.invoked"
  assert_file_match "N1 body: the question header + the coordinator's resume command" "Way$LN_SFX" "$MARKER/$LN_STUB.invoked"
else
  skip "N1 banner text (no testable notifier on $HOST_OS)"
fi

# N2: no header ⇒ the question's first 80 characters, then the command.
LN_Q="$(printf 'Q%.0s' $(seq 1 79))Z-the-81st-char-onwards-must-not-appear"
seed_lane "$TMP_ROOT/wd-$((CASE_N + 1))"
run_sut "${LN_SB:-$SB_BARE}" "$(lane_ask toolu_ln2 "" "$LN_Q")" "$LN_ENV"
if [ -n "$LN_STUB" ]; then
  assert_file_match "N2 body: first 80 chars of the question + the command" "$(printf '%s' "$LN_Q" | cut -c1-80)$LN_SFX" "$MARKER/$LN_STUB.invoked"
  if grep -qF -- "-the-81st-char" "$MARKER/$LN_STUB.invoked" 2>/dev/null; then fail "N2 the 81st character onwards is cut"; else pass "N2 the 81st character onwards is cut"; fi
else
  skip "N2 banner text (no testable notifier on $HOST_OS)"
fi

# N3: an oversized header never pushes the resume command out of the 200-byte body.
seed_lane "$TMP_ROOT/wd-$((CASE_N + 1))"
run_sut "${LN_SB:-$SB_BARE}" "$(lane_ask toolu_ln3 "$(printf 'é%.0s' $(seq 1 150))" "q")" "$LN_ENV"
if [ -n "$LN_STUB" ]; then
  assert_file_match "N3 an oversized header still ends with the full resume command" "$LN_SFX" "$MARKER/$LN_STUB.invoked"
else
  skip "N3 banner text (no testable notifier on $HOST_OS)"
fi

# N4: the lane is found through the payload cwd (the hook's own dir is elsewhere).
LN_DIR4="$TMP_ROOT/lane-by-cwd"; seed_lane "$LN_DIR4"
run_sut "${LN_SB:-$SB_BARE}" "$(lane_ask toolu_ln4 "Pick" "Pick one?" "$LN_DIR4")" "$LN_ENV"
assert_file_match "N4 lane found via the payload cwd" "tool_use_id=toolu_ln4 lane=L2" "$WD/.supervisor/logs/notifications.log"

# N5: a lane is plugin context — the default `plugin` scope never suppresses its banner.
seed_lane "$TMP_ROOT/wd-$((CASE_N + 1))"
run_sut "$SB_BARE" "$(lane_ask toolu_ln5 "Way" "Which way?")" LOOMWRIGHT_NOTIFY_SCOPE=plugin
assert_file_match "N5 lane banner fires under the default plugin scope" "tool_use_id=toolu_ln5 lane=L2" "$WD/.supervisor/logs/notifications.log"

# N6: an INVALID lane.json (run_id is not <parent>-<lane>) is not a lane ⇒ the generic banner.
seed_lane "$TMP_ROOT/wd-$((CASE_N + 1))" "something-else"
run_sut "${LN_SB:-$SB_BARE}" "$(lane_ask toolu_ln6 "Way" "Which way?")" "$LN_ENV"
if grep -qF -- "lane=" "$WD/.supervisor/logs/notifications.log" 2>/dev/null; then fail "N6 invalid lane.json ⇒ no lane= in the audit line"; else pass "N6 invalid lane.json ⇒ no lane= in the audit line"; fi
if [ -n "$LN_STUB" ]; then
  assert_file_match "N6 invalid lane.json ⇒ the generic title" "Claude needs your input" "$MARKER/$LN_STUB.invoked"
fi

# N7: outside a lane the audit line is byte-identical (no suffix) and the banner generic.
run_sut "${LN_SB:-$SB_BARE}" "$(lane_ask toolu_ln7 "Way" "Which way?")" "$LN_ENV"
assert_eq "N7 outside a lane: the audit line ends at the tool_use_id" "tool_use_id=toolu_ln7" \
  "$(grep -F ' notify group=' "$WD/.supervisor/logs/notifications.log" 2>/dev/null | tail -1 | sed 's/.* //')"
if [ -n "$LN_STUB" ]; then
  assert_file_match "N7 outside a lane: the generic title and the question text" "Which way?" "$MARKER/$LN_STUB.invoked"
  if grep -qF -- "coordinator session" "$MARKER/$LN_STUB.invoked" 2>/dev/null; then fail "N7 outside a lane: no resume command"; else pass "N7 outside a lane: no resume command"; fi
fi

# N8: a Notification event inside a lane is unchanged (only the ask banner is lane-aware).
seed_lane "$TMP_ROOT/wd-$((CASE_N + 1))"
run_sut "${LN_SB:-$SB_BARE}" "$P_NOTIFICATION" "$LN_ENV"
if grep -qF -- "lane=" "$WD/.supervisor/logs/notifications.log" 2>/dev/null; then fail "N8 Notification in a lane ⇒ no lane= suffix"; else pass "N8 Notification in a lane ⇒ no lane= suffix"; fi
if [ -n "$LN_STUB" ]; then
  assert_file_match "N8 Notification in a lane keeps its own title" "Claude is waiting on you" "$MARKER/$LN_STUB.invoked"
fi

# N9: a replayed ask inside a lane is still de-duplicated (replay ledger kept).
rerun_sut_same_wd "${LN_SB:-$SB_BARE}" "$(lane_ask toolu_ln8 "Way" "Which way?")" "$LN_ENV"
rerun_sut_same_wd "${LN_SB:-$SB_BARE}" "$(lane_ask toolu_ln8 "Way" "Which way?")" "$LN_ENV"
assert_eq "N9 a lane replay is skipped (one notify line, one skip line)" "1:1" \
  "$(count_in 'tool_use_id=toolu_ln8 lane=L2' "$WD/.supervisor/logs/notifications.log"):$(count_in 'skip replay tool_use_id=toolu_ln8' "$WD/.supervisor/logs/notifications.log")"

echo ""
echo "==== Stranded brief vs live run — marker 1 (stranded-brief residual gaps, Gap 1b) ===="
# Marker 1 used to read ANY brief in in-progress/ as "Supervisor is active", so a
# brief stranded there by a run that died before the completion tail's move made
# every later question in the repo look like plugin context. It now asks
# reconcile-jobs.sh --not-stranded-count. Fixtures: a brief whose source
# requirement is stamped `## Status: done` classifies stranded_closed (proven
# stranded); the same brief over an UNSTAMPED requirement classifies unknown
# (counts as live). The scope is the default `plugin`, there is no transcript and
# no state.json, so marker 1 is the only marker that can fire. Observable: the
# `notify group=` audit line, written on every host before any notifier runs.
SB_RJ="$(build_sandbox sb-rj)"
for t in git basename awk; do
  p="$(command -v "$t" 2>/dev/null || true)"
  [ -n "$p" ] && ln -s "$p" "$SB_RJ/$t" 2>/dev/null
done
# seed_brief <wd> <name> <stranded|live>
seed_brief() {
  local wd="$1" name="$2" kind="$3"
  mkdir -p "$wd/.supervisor/jobs/in-progress" "$wd/.supervisor/requirements"
  printf '# Supervisor Job: %s\n\n## Environment\n- **Source requirement:** .supervisor/requirements/%s.md\n' "$name" "$name" \
    > "$wd/.supervisor/jobs/in-progress/2026-01-01-$name.md"
  if [ "$kind" = stranded ]; then
    printf '# %s\n\n## Status: done\n' "$name" > "$wd/.supervisor/requirements/$name.md"
  else
    printf '# %s\n\n## Status: pending\n' "$name" > "$wd/.supervisor/requirements/$name.md"
  fi
}
notified() { grep -qF ' notify group=' "$1/.supervisor/logs/notifications.log" 2>/dev/null; }

# S1: a stranded-only in-progress/ is NOT plugin context.
seed_brief "$TMP_ROOT/wd-$((CASE_N + 1))" dead-run stranded
run_sut "$SB_RJ" "$P_ASK" LOOMWRIGHT_NOTIFY_SCOPE=plugin
assert_eq "S1 stranded-only in-progress/ exit 0" "0" "$RC"
if notified "$WD"; then fail "S1 a stranded-only in-progress/ is NOT read as Supervisor active (it notified)"; else pass "S1 a stranded-only in-progress/ is NOT read as Supervisor active"; fi

# S2 (control): a brief the reconciler cannot prove stranded — a genuinely live run — still is.
seed_brief "$TMP_ROOT/wd-$((CASE_N + 1))" live-run live
run_sut "$SB_RJ" "$P_ASK" LOOMWRIGHT_NOTIFY_SCOPE=plugin
assert_eq "S2 live in-progress/ exit 0" "0" "$RC"
if notified "$WD"; then pass "S2 (control) a live (unknown) brief still reads as Supervisor active"; else fail "S2 (control) a live brief was suppressed"; fi

# S3: one stranded + one live brief ⇒ live (any non-stranded brief counts).
seed_brief "$TMP_ROOT/wd-$((CASE_N + 1))" dead-run stranded
seed_brief "$TMP_ROOT/wd-$((CASE_N + 1))" live-run live
run_sut "$SB_RJ" "$P_ASK" LOOMWRIGHT_NOTIFY_SCOPE=plugin
if notified "$WD"; then pass "S3 a stranded brief beside a live one does not mask the live one"; else fail "S3 the live brief was masked by the stranded one"; fi

# S4: fail direction — no reconciler beside the script ⇒ toward notifying (old behaviour).
S4_DIR="$TMP_ROOT/sut-no-reconciler"; mkdir -p "$S4_DIR"; cp "$SUT" "$S4_DIR/notify-desktop.sh"
seed_brief "$TMP_ROOT/wd-$((CASE_N + 1))" dead-run stranded
SUT_SAVED="$SUT"; SUT="$S4_DIR/notify-desktop.sh"
run_sut "$SB_RJ" "$P_ASK" LOOMWRIGHT_NOTIFY_SCOPE=plugin
SUT="$SUT_SAVED"
assert_eq "S4 no reconciler exit 0" "0" "$RC"
if notified "$WD"; then pass "S4 an absent reconciler fails TOWARD notifying (a stranded brief still counts)"; else fail "S4 an absent reconciler suppressed the banner (fail-safe reader read as clean)"; fi

# S5 (mutation control, in-suite): splice the pre-fix bare-compgen marker back in
# between the MUTATION_CONTROL markers; the S1 fixture must then notify. Proves the
# reconciler-backed gate — not some other marker — is what keeps S1 silent.
MC_BEGIN='# MUTATION_CONTROL_BEGIN: inprogress-live-brief-gate'
MC_END='# MUTATION_CONTROL_END: inprogress-live-brief-gate'
S5_DIR="$TMP_ROOT/sut-mutant"; mkdir -p "$S5_DIR"
awk -v b="$MC_BEGIN" -v e="$MC_END" '
  $0 == b { print; print "inprogress_has_live_brief() { compgen -G \".supervisor/jobs/in-progress/*.md\" > /dev/null 2>&1; }"; skip = 1; next }
  $0 == e { skip = 0 }
  !skip { print }
' "$SUT" > "$S5_DIR/notify-desktop.sh"
cp "$SCRIPT_DIR/reconcile-jobs.sh" "$SCRIPT_DIR/brief-pointer.sh" "$S5_DIR/" 2>/dev/null
if grep -qF "$MC_END" "$S5_DIR/notify-desktop.sh" && ! grep -qF 'bash "$rj" --not-stranded-count' "$S5_DIR/notify-desktop.sh"; then
  seed_brief "$TMP_ROOT/wd-$((CASE_N + 1))" dead-run stranded
  SUT_SAVED="$SUT"; SUT="$S5_DIR/notify-desktop.sh"
  run_sut "$SB_RJ" "$P_ASK" LOOMWRIGHT_NOTIFY_SCOPE=plugin
  SUT="$SUT_SAVED"
  if notified "$WD"; then pass "S5 (mutant) the bare-compgen marker reproduces the bug on the S1 fixture"; else fail "S5 (mutant) bare-compgen mutant did not notify — S1 does not discriminate"; fi
else
  fail "S5 mutant construction (MUTATION_CONTROL markers missing or splice incomplete)"
fi

echo ""
echo "==== Host mode from a linked worktree: the host state dir is unchanged ===="
# The host-mode root handed to lw_state_dir is the run root (run-root.sh's lw_run_root), never the
# first listed worktree. Host-mode lw_state_dir returns LOOMWRIGHT_HOST_STATE_DIR whatever root it
# gets, so from the primary (the twin: the old path), an unmarked linked worktree and a worktree whose
# run-root link dangles the audit log lands in the SAME host state dir and nothing in any checkout;
# the dangling one still exits 0 and passes its one stderr line through.
SB_GIT="$(build_sandbox sb-git)"
for t in git id ls; do p="$(command -v "$t" 2>/dev/null || true)"; [ -n "$p" ] && ln -s "$p" "$SB_GIT/$t" 2>/dev/null; done
HM_T="$(cd "$TMP_ROOT" && pwd -P)/hm"; HM_P="$HM_T/p"; HM_SD="$HM_T/state"
mkdir -p "$HM_SD" "$HM_T/home"
if ( export HOME="$HM_T/home" GIT_CONFIG_NOSYSTEM=1; git init -q "$HM_P" && git -C "$HM_P" -c user.name=t -c user.email=t@e.x commit -q --allow-empty -m init || exit 1
     for k in linked dangling; do git -C "$HM_P" worktree add -q -b "hm-$k" "$HM_T/wt-$k" || exit 1; done
     printf '%s\n' "$HM_T/gone" > "$(git -C "$HM_T/wt-dangling" rev-parse --absolute-git-dir)/loomwright-run-root" ) >/dev/null 2>&1; then
  pass "H0 PREMISE: primary, linked and dangling-linked worktrees built"
  hm_run() { # hm_run <cwd> <tool_use_id> — the SUT in host mode from <cwd> (run_sut's env); RC, ERRFILE
    CASE_N=$((CASE_N + 1)); WD="$1"; ERRFILE="$TMP_ROOT/err-$CASE_N"; MARKER="$TMP_ROOT/markers-$CASE_N"
    mkdir -p "$MARKER"; : > "$ERRFILE"
    rerun_sut_same_wd "$SB_GIT" "$(ask_payload "hmsess-0001" "$2")" LOOMWRIGHT_HOST_MODE=1 LOOMWRIGHT_HOST_STATE_DIR="$HM_SD"
  }
  for w in p wt-linked wt-dangling; do
    case "$w" in p) d="$HM_P" ;; *) d="$HM_T/$w" ;; esac
    rm -rf "$HM_SD/logs"
    hm_run "$d" "toolu_hm_$w"
    assert_eq "H1 $w: exit 0" "0" "$RC"
    assert_eq "H1 $w: the audit line is in the host state dir" "1" "$(count_in "tool_use_id=toolu_hm_$w" "$HM_SD/logs/notifications.log")"
    for c in "$HM_P" "$HM_T/wt-linked" "$HM_T/wt-dangling"; do
      assert_file_absent "H1 $w: nothing written into ${c##*/}" "$c/.supervisor"
    done
  done
  assert_eq "H2 dangling: the one stderr line is passed through" "run_root_link_dangling: $HM_T/gone" "$(cat "$ERRFILE" 2>/dev/null)"
  assert_file_absent "H2 dangling: nothing created at the dangling target" "$HM_T/gone"
else
  fail "H0 PREMISE: host-mode worktree fixture build failed"
fi

echo ""
echo "==== automate_park: the park reason survives the body cap (both notifier paths, every host) ===="
# /automate's park notice is `<route words> — <plain sentence>` with the sentence again as the payload's `why`.
# P1: over the 200-char cap ⇒ the displayed body opens with the sentence (the cap trims the route instead).
# P2: no `why` field ⇒ today's bytes (the route first, the sentence cut). P3: within the cap ⇒ unchanged.
# P4: another notification type carrying a `why` ⇒ unchanged. P5: a `why` the message does not end with ⇒
# unchanged. P6: a 194-byte `why` puts the joining em-dash across the 197-byte cut ⇒ the displayed body is still
# valid UTF-8 (`<why> ...`). Every case exits 0. Each case runs on BOTH notifier paths on every host — a stub
# `uname` picks the SUT's Darwin (osascript) or Linux (notify-send) branch, and each stub records only its LAST
# argument (the osascript script / the notify-send body), so the assertion never depends on the host or on how
# the other arguments are joined. Mutation controls: the reorder gate off ⇒ P1 red; the clip cut off ⇒ P6 red.
P_WHY="The target branch has no protection on GitHub (no required reviews or checks), and Loomwright merges by itself only into a protected branch unless you allow it; merge it yourself."
P_ROUTE="PR https://github.com/example-owner/example-repo/pull/555 ready to merge — /automate parked awaiting_merge for .supervisor/requirements/auto/0001-a-rather-long-requirement-name.md"
P_WHY194="$(printf 'w%.0s' $(seq 1 193))."
park_payload() { # <type> <message> [why]
  jq -cn --arg t "$1" --arg m "$2" --arg w "${3:-}" '{hook_event_name: "Notification", notification_type: $t, message: $m}
    + (if $w != "" then {why: $w} else {} end)'
}
# p_sandbox <name> <uname -s output> <notifier> — base tools + jq, a fixed `uname`, a last-argument recording notifier
p_sandbox() {
  local d; d="$(build_sandbox "$1")"; rm -f "$d/uname"
  printf '#!/usr/bin/env bash\nprintf "%%s\\n" "%s"\n' "$2" > "$d/uname"
  printf '#!/usr/bin/env bash\nfor a; do l="$a"; done\nprintf "%%s\\n" "${l-}" >> "${LOOM_TEST_MARKER_DIR:?}/%s.invoked"\n' "$3" > "$d/$3"
  chmod +x "$d/uname" "$d/$3"; printf '%s' "$d"
}
P_SB_DARWIN="$(p_sandbox sb-p-darwin Darwin osascript)"
P_SB_LINUX="$(p_sandbox sb-p-linux Linux notify-send)"
p_shown() { # the body the notifier was handed (osascript: inside `display notification "…"`; notify-send: its last arg)
  # LC_ALL=C: the P6 mutant's body holds a split em-dash, and in a UTF-8 locale (CI's C.UTF-8) `.*` cannot match an
  # invalid byte, so sed would print nothing and an empty body would read as "valid UTF-8"; extract bytes, not chars
  if [ "$P_MK" = osascript ]; then env LC_ALL=C sed -n 's/.*display notification "\(.*\)" with title .*/\1/p' "$MARKER/osascript.invoked" 2>/dev/null | head -n 1
  else head -n 1 "$MARKER/notify-send.invoked" 2>/dev/null; fi
}
p_case() { # <label> <payload> <expected body prefix>
  run_sut "$P_SB" "$2" "$P_ENV"
  assert_eq "$1 [$P_OS] exit 0" "0" "$RC"
  case "$(p_shown)" in "$3"*) pass "$1 [$P_OS] displayed body opens with '${3:0:40}…'" ;;
    *) fail "$1 [$P_OS] displayed body: '$(p_shown)'" ;; esac
}
p_utf8() { # <label> — P6's displayed body is valid UTF-8 and is exactly `<194-byte why> ...`
  local b; b="$(p_shown)"
  if [ -n "$b" ] && printf '%s' "$b" | iconv -f UTF-8 -t UTF-8 >/dev/null 2>&1; then pass "$1 [$P_OS] displayed body is valid UTF-8"
  else fail "$1 [$P_OS] displayed body is not valid UTF-8: '$b'"; fi
  assert_eq "$1 [$P_OS] cut on the character boundary before the em-dash" "$P_WHY194 ..." "$b"
}
# p_mutant <name> <sed expr> — a SUT copy (siblings symlinked) with <sed expr> applied; prints its path, fails if unchanged
p_mutant() {
  local d="$TMP_ROOT/p-mut-$1" e
  mkdir -p "$d"
  for e in "$SCRIPT_DIR"/*.sh; do [ "${e##*/}" = notify-desktop.sh ] || ln -s "$e" "$d/" 2>/dev/null; done
  sed "$2" "$SUT" > "$d/notify-desktop.sh"
  cmp -s "$SUT" "$d/notify-desktop.sh" && return 1
  printf '%s' "$d/notify-desktop.sh"
}
P_MUT_GATE="$(p_mutant gate 's/\[ "\${NOTIF_TYPE:-}" = "automate_park" \]/[ "${NOTIF_TYPE:-}" = "automate_park_never" ]/' || true)"
P_MUT_CUT="$(p_mutant cut 's/\[ -n "\$PARK_CUT" \] && \[ "\$PARK_CUT" != "\$BODY" \] && BODY=/false \&\& BODY=/' || true)"
for P_OS in Darwin Linux; do
  case "$P_OS" in
    Darwin) P_SB="$P_SB_DARWIN"; P_MK=osascript; P_ENV="DISPLAY=" ;;
    Linux)  P_SB="$P_SB_LINUX";  P_MK=notify-send; P_ENV="DISPLAY=:0" ;;
  esac
  p_case "P1 automate_park over the cap ⇒ the reason first" "$(park_payload automate_park "$P_ROUTE — $P_WHY" "$P_WHY")" "The target branch has no protection on GitHub"
  case "$(p_shown)" in *"...") pass "P1 [$P_OS] the cap still applies (ellipsis)" ;; *) fail "P1 [$P_OS] no cap: '$(p_shown)'" ;; esac
  p_case "P2 automate_park with no why ⇒ today's bytes" "$(park_payload automate_park "$P_ROUTE — $P_WHY")" "PR https://github.com/example-owner"
  p_case "P3 automate_park within the cap ⇒ unchanged" "$(park_payload automate_park "PR 5 ready — short" "short")" "PR 5 ready — short"
  assert_eq "P3 [$P_OS] the whole body, no ellipsis" "PR 5 ready — short" "$(p_shown)"
  p_case "P4 another type with a why ⇒ unchanged" "$(park_payload idle_prompt "$P_ROUTE — $P_WHY" "$P_WHY")" "PR https://github.com/example-owner"
  p_case "P5 a why the message does not end with ⇒ unchanged" "$(park_payload automate_park "$P_ROUTE — $P_WHY" "something else")" "PR https://github.com/example-owner"
  p_case "P6 a 194-byte why ⇒ the reason first" "$(park_payload automate_park "$P_ROUTE — $P_WHY194" "$P_WHY194")" "$P_WHY194"
  p_utf8 "P6"
  # mutation controls: a SUT copy whose reorder gate names a type that never occurs ⇒ P1 red; one whose clip
  # cut never applies (the byte cut below takes over) ⇒ P6 red
  P_SUT_REAL="$SUT"
  if [ -n "$P_MUT_GATE" ]; then
    SUT="$P_MUT_GATE"; run_sut "$P_SB" "$(park_payload automate_park "$P_ROUTE — $P_WHY" "$P_WHY")" "$P_ENV"; SUT="$P_SUT_REAL"
    case "$(p_shown)" in "The target branch"*) fail "P mutation control [$P_OS]: P1 stayed green with the reorder gate off" ;;
      *) pass "P mutation control [$P_OS]: the reorder gate off ⇒ P1 red (shown '$(p_shown | head -c 40)…')" ;; esac
  else fail "P mutation control: reorder-gate mutant not built"; fi
  if [ -n "$P_MUT_CUT" ]; then
    SUT="$P_MUT_CUT"; run_sut "$P_SB" "$(park_payload automate_park "$P_ROUTE — $P_WHY194" "$P_WHY194")" "$P_ENV"; SUT="$P_SUT_REAL"
    P_MUT_SHOWN="$(p_shown)"
    if [ -z "$P_MUT_SHOWN" ]; then fail "P6 mutation control [$P_OS]: no displayed body extracted (an empty body proves nothing)"
    elif printf '%s' "$P_MUT_SHOWN" | iconv -f UTF-8 -t UTF-8 >/dev/null 2>&1; then fail "P6 mutation control [$P_OS]: the byte cut stayed valid UTF-8"
    else pass "P6 mutation control [$P_OS]: the clip cut off ⇒ a split em-dash (P6 red)"; fi
  else fail "P6 mutation control: clip-cut mutant not built"; fi
done

echo ""
TOTAL=$((PASS_COUNT + FAIL_COUNT))
echo "=========================================="
echo "RESULT  total=$TOTAL  passed=$PASS_COUNT  failed=$FAIL_COUNT  skipped=$SKIP_COUNT"
echo "=========================================="
if [ "$FAIL_COUNT" -gt 0 ]; then
  printf '  %s\n' "${FAIL_LINES[@]}"
  exit 1
fi
exit 0
