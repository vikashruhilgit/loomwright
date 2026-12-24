#!/usr/bin/env bash
# hermetic-test-env.sh — make the CURRENT shell hermetic for egress. SOURCE it, never execute it:
#
#   . "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/hermetic-test-env.sh"
#
# Every self-test (loomwright/scripts/test-*.sh, loomwright/scripts/adapters/*/test-*.sh,
# scripts/test-*.sh) sources this as its first executable line, and run-self-tests.sh sources it
# again for its workers. scripts/check-test-hermetic.sh fails CI on any covered test that does not.
#
# WHY: tests fake HOME but inherit the caller's ENVIRONMENT and PATH. A terminal whose shell exports
# LOOMWRIGHT_WEBHOOK_URL (highest precedence in resolve-egress-config.sh) made fixture events reach
# a real ntfy topic, and a test that staged the real notify-desktop.sh fired a real macOS banner.
# Fixing the two known sites alone leaves the next test free to do the same; sourcing this in every
# test (with a lint ratchet) closes the defect class.
#
# What sourcing it does:
#   (a) unsets every env var that routes data OUT (list derived below, next to the `unset`);
#   (a2) unsets every env var a Loomwright host or launcher puts into a SESSION's environment — the host
#       switch and a lane's / phase's / drain's routing state — so a test run from inside a Loomwright
#       session gives the verdict it gives outside one (list and why below, next to its `unset`);
#   (b) exports LOOMWRIGHT_DESKTOP_NOTIFICATIONS=0 — notify-desktop.sh's own "Opt-out gate";
#   (c) defaults LOOMWRIGHT_SCRIPT_EVENTS=0 — script events off unless a test turns them on (#618);
#   (c2) exports LOOMWRIGHT_AUTO_RESUME_ARM=0 — auto-resume's automatic callers start no detached process;
#   (c2b) defaults LOOMWRIGHT_CLAIM_NET_RETRY_DELAYS, RH_NET_RETRY_DELAYS and AR_NET_RETRY_DELAYS to empty — no network backoff;
#   (d) prepends a per-process shim dir to PATH whose osascript / notify-send / terminal-notifier /
#       curl / wget stubs append "<name> <argv>" to $HERMETIC_EGRESS_LOG and exit 0. `gh` is
#       deliberately NOT stubbed: tests stub gh themselves, and a global stub could mask a test's
#       own stub ordering (test-hermetic-egress.sh probes the telemetry route instead);
#   (d2) points pr-claim.sh's liveness record (LOOMWRIGHT_CLAIM_LOCAL_DIR) into the shim dir, off $HOME;
#   (e) exports HERMETIC_TEST_ENV=1 (the marker test-run-self-tests.sh and the probe read);
#   (f) never touches HOME — tests keep their own HOME isolation where they have it.
#
# SCOPE LIMIT — what this does NOT cover: egress configured OUTSIDE the environment. The user-scope
# $HOME-rooted egress.json (resolve-egress-config.sh, keyed by repo slug) still supplies
# webhook_url, telemetry consent and telemetry_repo, and telemetry files its issue through the
# unstubbed `gh`. The curl stub also stops being a backstop wherever a test restores the real curl.
# So a test that exercises webhook or telemetry RESOLUTION must additionally run under a sandbox
# HOME (as test-telemetry.sh, test-send-telemetry-core.sh and test-hermetic-egress.sh do). This
# helper stays HOME-neutral on purpose: forcing a HOME here would silently change every test's git
# config, caches and tool state.
#
# Shim-dir lifecycle (idempotent — sourcing twice, e.g. runner then test, is safe):
#   - an exported HERMETIC_SHIM_DIR is REUSED only if it exists, carries this helper's marker file,
#     and every stub in it is present and executable; otherwise a fresh dir is made, so a stray
#     user-shell export or a half-built dir can never silently drop the stubs;
#   - the fresh dir is made under ${TMPDIR:-/tmp}, retried ONCE under /tmp if that fails (a stale
#     or unwritable TMPDIR must not silently cost the stubs); if both fail HERMETIC_SHIM_DIR is left
#     EMPTY with a warning — this file never exits, so run-self-tests.sh checks for that and fails
#     closed;
#   - the dir is prepended to PATH unless it is ALREADY the first entry, so these stubs always win
#     over shims placed earlier;
#   - each stub resolves its log at RUN time as ${HERMETIC_EGRESS_LOG:-<its own dir>/egress.log},
#     and an already-set HERMETIC_EGRESS_LOG is never overwritten — a test that asserts on the log
#     sets its OWN private HERMETIC_EGRESS_LOG first (under run-self-tests.sh the parallel workers
#     share one dir and one default log, which is fine for diagnostics but not for assertions);
#   - the dir is NEVER deleted and no EXIT trap is installed: tests install their own traps, and
#     dispatch-pr-review.sh's detached `nohup bash -c` child can outlive the test and still resolve
#     `curl` through PATH. A standalone run leaving one small temp dir behind is accepted.
#
# A test that genuinely needs the REAL curl (its subject is its own 127.0.0.1 server) either runs
# that one command under PATH="$(hermetic_path_without_shims)", or — when the curl call happens deep
# inside the script under test — calls `hermetic_allow_real curl` once, which puts ONLY the real
# curl back ahead of the stubs (the notifier stubs and the env scrub stay in force). Either way the
# test says why in a comment.
#
# Contract: safe under `set -euo pipefail` and `set -u` (every expansion is ${VAR:-} guarded), no
# `exit`, no `set` changes, bash 3.2 compatible. The stubs are POSIX sh using only parameter
# expansion (no dirname/basename), so they work even when a test narrows PATH around them.

# (a) Egress env vars. Derived from their readers — keep this list in sync with them:
#   LOOMWRIGHT_WEBHOOK_URL    — resolve-egress-config.sh "Process-env overrides" block (overrides the
#                               user-scope webhook_url) and send-webhook.sh "Resolve webhook URL";
#   LOOMWRIGHT_WEBHOOK_FORMAT — send-webhook.sh ntfy payload shaping (selects the request body form);
#   LOOMWRIGHT_TELEMETRY_REPO — resolve-egress-config.sh env override and send-telemetry-core.sh
#                               "Resolve target repo" (picks the repo a telemetry issue is filed in).
# Consent itself can never come from env (resolve-egress-config.sh: "there is no env var that can
# grant consent"), so there is no consent variable to scrub. LOOMWRIGHT_NOTIFY_* and
# LOOMWRIGHT_WEBHOOK_DRY_RUN only shape or suppress a send — they route nothing out.
unset LOOMWRIGHT_WEBHOOK_URL LOOMWRIGHT_WEBHOOK_FORMAT LOOMWRIGHT_TELEMETRY_REPO

# >>> session-env-scrub
# (a2) Session env. A Loomwright host (Loomwright Studio) starts every session with the host switch on
# (capabilities.json `host_switch`: LOOMWRIGHT_HOST_MODE + LOOMWRIGHT_HOST_STATE_DIR), and the plugin's own
# launchers put routing state into the sessions they spawn: the lane and phase spawns (automate-lanes.d/launch.sh,
# phase.sh), the auto-resume coordinator spawn (automate-auto-resume.sh), and the drain and postmortem runner
# spawns (dispatch-pr-review.sh, dispatch-pr-postmortem.sh). That session's Bash hands all of it to `ci-local`
# and from there to every test, where it changes the code under test: under the switch the hook helpers wrote to
# the host state dir while the tests asserted on the fixture's `.supervisor/` (run automate-2026-12-09-005520,
# wave 2: 32 red self-tests locally, green on GitHub). A test that exercises one of these sets it itself, AFTER
# this file is sourced. test-hermetic-session-env.sh reads every name the host contract and those launchers set
# from their source and fails when one is missing here — add the new name here, never a skip there.
unset LOOMWRIGHT_HOST_MODE LOOMWRIGHT_HOST_STATE_DIR \
  LOOMWRIGHT_UNATTENDED LOOMWRIGHT_RUN_ID LOOMWRIGHT_LANE_RUN_KIND LOOMWRIGHT_LANE_RESUME_PATH \
  LOOMWRIGHT_PHASE_DIR LOOMWRIGHT_RUN_LOCK_SESSION_ID LOOMWRIGHT_CLAIM_HOLDER LOOMWRIGHT_HOLDER_PID \
  LOOMWRIGHT_AUTO_RESUME_TRIGGER LOOMWRIGHT_ALLOW_GATE_CONFIG_EDITS \
  LOOMWRIGHT_UNTIL_MERGEABLE LOOMWRIGHT_FIX_FLOOR LOOMWRIGHT_PR_IS_FORK LOOMWRIGHT_PR_HEAD_REF LOOMWRIGHT_DRAIN_SEAT_DIR \
  LOOMWRIGHT_CHECK_WAIT_TIMEOUT LOOMWRIGHT_REVIEW_CHECK_PATTERN
# <<< session-env-scrub

# (b) The OS-notifier opt-out that notify-desktop.sh already honours as its first gate.
export LOOMWRIGHT_DESKTOP_NOTIFICATIONS=0

# (c) Script events (emit-script-event.sh) default OFF in tests (#618): the /automate engine seams
# emit on ordinary fail/pass paths, and an emit runs the telemetry wrapper, which writes
# <root>/.supervisor/logs/ into fixture roots. A test that asserts on events sets
# LOOMWRIGHT_SCRIPT_EVENTS=1 itself (or unsets it after sourcing this file); a caller's explicit value wins.
export LOOMWRIGHT_SCRIPT_EVENTS="${LOOMWRIGHT_SCRIPT_EVENTS:-0}"

# (c2) Auto-resume's AUTOMATIC callers (wave-build's wave watcher, lane-answer's bounded answer check, the
# SessionStart scan, the single-lane merge watcher's fire) start detached processes that would outlive a test and
# trip ci-local's leak gate. Disarmed in tests; a test that exercises one sets LOOMWRIGHT_AUTO_RESUME_ARM=1 itself.
export LOOMWRIGHT_AUTO_RESUME_ARM=0

# (c2b) The network backoff (automate-followups/41): pr-claim.sh retries a transient GitHub error for about two
# minutes and the drain's PR reads add a longer backoff after their own retries. Test stubs fail with transient-
# looking errors (`HTTP 502: Bad Gateway`) and expect the one-try answer, and minutes of sleep would stall the
# suite, so both are off in tests (an empty value: no extra try). A test of the backoff sets its own delays.
export LOOMWRIGHT_CLAIM_NET_RETRY_DELAYS="${LOOMWRIGHT_CLAIM_NET_RETRY_DELAYS-}"
export RH_NET_RETRY_DELAYS="${RH_NET_RETRY_DELAYS-}"
export AR_NET_RETRY_DELAYS="${AR_NET_RETRY_DELAYS-}"

# (c3) lane-launch starts the wave's run-scoped fleet sampler (lane-sampler.sh --run-scoped) detached after each
# N > 1 spawn; it would outlive a test the same way. Off in tests (an empty value); a test that exercises it names
# the script itself.
export LOOMWRIGHT_LANES_SAMPLER="${LOOMWRIGHT_LANES_SAMPLER-}"

# (d) Recording stubs.
_hermetic_stub_names="osascript notify-send terminal-notifier curl wget"

_hermetic_shim_dir_ok() {
  local d="${1:-}" s
  [ -n "$d" ] && [ -d "$d" ] && [ -f "$d/.hermetic-shim-dir" ] || return 1
  for s in $_hermetic_stub_names; do
    [ -f "$d/$s" ] && [ -x "$d/$s" ] || return 1
  done
  return 0
}

if ! _hermetic_shim_dir_ok "${HERMETIC_SHIM_DIR:-}"; then
  HERMETIC_SHIM_DIR="$(mktemp -d "${TMPDIR:-/tmp}/hermetic-shims.XXXXXX" 2>/dev/null)" || HERMETIC_SHIM_DIR=""
  if [ -z "$HERMETIC_SHIM_DIR" ] || [ ! -d "$HERMETIC_SHIM_DIR" ]; then
    HERMETIC_SHIM_DIR="$(mktemp -d "/tmp/hermetic-shims.XXXXXX" 2>/dev/null)" || HERMETIC_SHIM_DIR=""
  fi
  if [ -n "$HERMETIC_SHIM_DIR" ]; then
    for _hermetic_s in $_hermetic_stub_names; do
      cat > "$HERMETIC_SHIM_DIR/$_hermetic_s" <<'HERMETIC_STUB'
#!/bin/sh
# hermetic-test-env.sh recording stub: log the call, touch nothing, succeed.
printf '%s %s\n' "${0##*/}" "$*" >> "${HERMETIC_EGRESS_LOG:-${0%/*}/egress.log}" 2>/dev/null
exit 0
HERMETIC_STUB
      chmod +x "$HERMETIC_SHIM_DIR/$_hermetic_s"
    done
    unset _hermetic_s
    : > "$HERMETIC_SHIM_DIR/.hermetic-shim-dir"
  else
    HERMETIC_SHIM_DIR=""
    printf 'hermetic-test-env.sh: WARNING: mktemp failed under %s and /tmp — egress env scrubbed but no PATH stubs installed\n' "${TMPDIR:-/tmp}" >&2
  fi
fi

if [ -n "${HERMETIC_SHIM_DIR:-}" ]; then
  export HERMETIC_SHIM_DIR
  case "${PATH:-}" in
    "$HERMETIC_SHIM_DIR"|"$HERMETIC_SHIM_DIR":*) : ;;
    *) PATH="$HERMETIC_SHIM_DIR${PATH:+:$PATH}" ;;
  esac
  export PATH
  export HERMETIC_EGRESS_LOG="${HERMETIC_EGRESS_LOG:-$HERMETIC_SHIM_DIR/egress.log}"
  # (d2) pr-claim.sh's host-local liveness record (its LIVENESS RECORD) lives under $HOME by default; a test
  # that takes a claim through a stub gh from inside a harness session (whose session pid is in the env)
  # would write one there. Always the shim dir in tests; a test of the record sets its own dir.
  export LOOMWRIGHT_CLAIM_LOCAL_DIR="$HERMETIC_SHIM_DIR/pr-claim-holders"
fi
unset -f _hermetic_shim_dir_ok
unset _hermetic_stub_names

# (e) Marker.
export HERMETIC_TEST_ENV=1

# hermetic_path_without_shims — print $PATH minus every hermetic shim dir (any entry carrying the
# marker file, so a stale outer shim dir is dropped too). For the rare command that needs the real
# binary, e.g.:  PATH="$(hermetic_path_without_shims)" curl -s "http://127.0.0.1:$port/"
hermetic_path_without_shims() {
  local out="" entry rest="${PATH:-}"
  while [ -n "$rest" ]; do
    case "$rest" in
      *:*) entry="${rest%%:*}"; rest="${rest#*:}" ;;
      *)   entry="$rest"; rest="" ;;
    esac
    if [ -n "$entry" ] && [ -f "$entry/.hermetic-shim-dir" ]; then continue; fi
    out="${out:+$out:}$entry"
  done
  printf '%s' "$out"
}

# hermetic_allow_real <cmd>... — for a test whose SUBJECT is a local server: prepend a private dir
# holding symlinks to the REAL <cmd> binaries (resolved with the shims removed), so only those
# commands escape the stubs. Scoped to the calling shell and its children. The egress env stays
# scrubbed, but the curl backstop is gone for this shell: a webhook_url in the user-scope
# $HOME-rooted egress.json would now be reachable, so a caller that can drive
# send-webhook.sh / send-telemetry-core.sh must ALSO sandbox HOME (or say in its comment why its
# code path never resolves one). Returns 1 if a <cmd> has no real binary (the caller's own "tool
# missing" handling then applies as before).
hermetic_allow_real() {
  local d c real rc=0
  d="$(mktemp -d "${TMPDIR:-/tmp}/hermetic-real.XXXXXX" 2>/dev/null)" \
    || d="$(mktemp -d "/tmp/hermetic-real.XXXXXX" 2>/dev/null)" || return 1
  for c in "$@"; do
    real="$(PATH="$(hermetic_path_without_shims)" command -v "$c" 2>/dev/null)" || real=""
    case "$real" in /*) ln -s "$real" "$d/$c" ;; *) rc=1 ;; esac
  done
  PATH="$d:${PATH:-}"; export PATH
  return "$rc"
}
