#!/usr/bin/env bash
# dispatch-pr-postmortem.sh — CHURN-GATED AUTO-POSTMORTEM DISPATCHER (review-heal)
#
# Fired from the review-heal loop's postmortem tail (skills/review-heal/dispatch.md
# §"Churn gate") AFTER the loop's decision is already computed + emitted. It conditionally
# launches the EXISTING read-only `/pr-postmortem <pr-url>` as a fresh detached
# `claude` process so a meaningful-churn PR captures a learning signal — but it can
# NEVER alter REVIEW_HEAL_RESULT.decision (the decision is finalized before this runs)
# and NEVER mutates a repo file (`/pr-postmortem` only APPENDS to
# .supervisor/postmortem/results.jsonl).
#
# Canonical names are coined in skills/review-heal/SKILL.md — consumed VERBATIM here:
#   opt-out flag        : --no-auto-postmortem   (or auto_postmortem: false in config)
#   churn-threshold flag: --postmortem-churn-threshold N (or .postmortem_churn_threshold)
#   dispatch target     : the EXISTING /pr-postmortem command (already present)
#
# CONTRACT
# --------
#   INVARIANT: ALWAYS exits 0 (AC12 — the hard guarantee). Called from a LOAD-BEARING
#   completion tail; it must NEVER hard-fail the loop. Every failure mode (missing
#   claude/jq/config, malformed config, already-dispatched, disabled, gate-not-tripped)
#   is absorbed: log exactly ONE line to stderr and exit 0. Fire-and-forget. It NEVER
#   alters REVIEW_HEAL_RESULT.decision — the decision is computed and emitted by the
#   loop BEFORE this script is ever invoked (AC12).
#
#   OPT-OUT (AC13). No postmortem is dispatched, regardless of churn, when EITHER:
#     1. --no-auto-postmortem was passed, OR
#     2. .supervisor/config.json (legacy .supervisor/notify-config.json still read
#        as a fallback) has `.auto_postmortem == false`.
#   Auto-postmortem is otherwise ON-by-default within --until-mergeable — but always
#   CHURN-GATED (below); a clean PR is a silent no-op (AC9).
#
#   CHURN GATE (AC9/AC10/AC11). Even when enabled, dispatch fires ONLY when the run
#   took MEANINGFUL churn — ANY of these OR-triggers (passed in by the loop as flags):
#     * --fix-cycles N      > threshold              (default threshold 2, AC11)
#     * --decision ESCALATED                         (escalated / timed-out)
#     * --repeat-check-failure                       (same required check failed after a fix)
#     * --unresolved-bot-feedback                    (bot feedback still open after >=1 fix)
#   If NONE trip, log one line and exit 0 with NO dispatch (the clean-PR no-op, AC9).
#   The threshold is read from .supervisor/config.json (legacy
#   .supervisor/notify-config.json still read as a fallback) `.postmortem_churn_threshold`
#   via jq (NOT an env var — same repo-local-config rationale as dispatch-pr-review.sh),
#   overridable by --postmortem-churn-threshold N; default 2.
#
#   COST / RUNAWAY GUARD. A per-PR dispatch marker file under
#   .supervisor/postmortem-dispatch/ (keyed by a hash of the PR URL) ensures a given PR
#   is postmortem-dispatched AT MOST ONCE PER CHECKOUT. The marker is persistent (never
#   auto-cleaned) and not session-scoped, so this is "once ever for this PR in this
#   working copy", not "once per run". If the marker already exists, log one line and
#   exit 0 — prevents a re-dispatch loop (e.g. a re-run of the tail on the same PR).
#   DELIBERATE TRADE-OFF: a PR that re-churns in a LATER session will NOT produce a second
#   trend record — accepted to bound postmortem cost (mirrors dispatch-pr-review.sh). To
#   force a re-dispatch, delete the PR's marker file under .supervisor/postmortem-dispatch/.
#
#   FRESH DETACHED PROCESS (R10). When enabled + gate-tripped + not yet dispatched,
#   launch a brand-new detached headless `claude -p "/loomwright:pr-postmortem
#   <pr-url>"` OS process (the slash command is NAMESPACED — see the launch site below for why
#   the bare `/pr-postmortem` form fails under detached `claude -p`)
#   (nohup + background + full stdio redirection to a log under .supervisor/logs/; `-p`
#   print-mode runs non-interactively and exits — plain `claude "<prompt>"` would open an
#   interactive REPL that hangs when detached). A fresh OS
#   process — NOT a nested Task spawn. The original reason (subagents cannot spawn
#   subagents) is stale: the host now allows nesting three layers deep by
#   default. The detached form also keeps the postmortem off the loop's path, and
#   it is retained pending owner review (see agnostic-phase1/06 and
#   docs/ARCHITECTURE_CONTRACTS.md "Subagent nesting").
#   See skills/review-heal/dispatch.md §"Churn gate".
#
#   ISOLATION (the same as the review runner's). The launch carries `--plugin-dir <plugin root>` and
#   `--setting-sources user --strict-mcp-config`, never `--mcp-config`. The drain calls this dispatcher from
#   its sibling worktree, a checkout of the PR head, so without the flags the session would load that
#   checkout's project settings (hooks, permissions) and MCP config. The plugin root is the folder above this
#   script's own scripts/, the copy the drain itself runs from; the real launch refuses
#   (`PLUGIN_ROOT_UNRESOLVED`, exit 0, no marker) when that folder has no loomwright
#   .claude-plugin/plugin.json, rather than letting the session load an installed copy. The DRY_RUN line
#   prints the same flags. The two isolation flags come from session-isolation-lib.sh (LW_ISOLATION_FLAGS),
#   the one definition every isolated launcher sources; with that library missing or empty nothing launches
#   (`ISOLATION_UNRESOLVED`, exit 0, no marker, DRY_RUN included).
#
#   PERMISSIONS (pinned, never taken from settings). `--setting-sources user` alone would leave the session's
#   tools to whatever the user's own settings allow (a permissive `defaultMode` included). So the launch also
#   carries `--permission-mode dontAsk` (deny anything not pre-approved, never prompt — the mode the review
#   runner gets), `--allowedTools` from build_pm_allowed_tools (exactly the tools and Bash shapes
#   /loomwright:pr-postmortem runs, its script calls anchored to this copy's absolute scripts/ path) and
#   `--disallowedTools WebFetch,WebSearch,Task`. The DRY_RUN line and the real launch read the same values.
#
# USAGE
#   dispatch-pr-postmortem.sh <pr-url> [gating flags...]
#   dispatch-pr-postmortem.sh --pr-url <pr-url> [gating flags...]
#     gating flags:
#       --no-auto-postmortem
#       --fix-cycles N
#       --decision PASS|ESCALATED|READY
#       --repeat-check-failure
#       --unresolved-bot-feedback
#       --postmortem-churn-threshold N
#
# ENV (test/escape hatches — all optional)
#   LOOMWRIGHT_POSTMORTEM_DISPATCH_DRY_RUN=1
#     When set non-empty, the gating decision runs to completion but the real `claude`
#     process is NOT launched; instead the would-be command is printed to stdout as
#     `DRY_RUN_DISPATCH: <cmd>` and the marker is still written. Used by
#     test-dispatch-pr-postmortem.sh so the self-test never spawns claude.
#   LOOMWRIGHT_CLAUDE_BIN
#     Override the claude binary name (default `claude`). Lets a test point at a stub.
#
# Style/structure mirrors dispatch-pr-review.sh (sibling fire-and-forget dispatcher).

set -u
# Intentionally NO `set -e` / pipefail — dispatcher must absorb every child failure.

log() { printf 'dispatch-pr-postmortem: %s\n' "$1" >&2; }

# Back-compatible config path: prefer the new .supervisor/config.json, fall back
# to the legacy .supervisor/notify-config.json (new path wins when both exist).
# Resolution is file-level, not a key merge: a partial config.json shadows the legacy file entirely, so migrate the whole file.
CONFIG_FILE=".supervisor/config.json"
[ -r "$CONFIG_FILE" ] || CONFIG_FILE=".supervisor/notify-config.json"
DISPATCH_DIR=".supervisor/postmortem-dispatch"
LOG_DIR=".supervisor/logs"
CLAUDE_BIN="${LOOMWRIGHT_CLAUDE_BIN:-claude}"
DRY_RUN="${LOOMWRIGHT_POSTMORTEM_DISPATCH_DRY_RUN:-}"
DEFAULT_THRESHOLD=2
# ISOLATION_FLAGS (header ISOLATION): word-split on purpose at the launch and DRY_RUN lines; no value holds a
# space or a glob. The value comes from session-isolation-lib.sh, the one definition every isolated launcher
# sources; a missing or empty library launches nothing (fail CLOSED: never an unisolated session).
ISOLATION_FLAGS=""
# shellcheck source=session-isolation-lib.sh disable=SC1091
. "$(dirname "$0")/session-isolation-lib.sh" 2>/dev/null && ISOLATION_FLAGS="${LW_ISOLATION_FLAGS:-}"
# PERMISSIONS (header PERMISSIONS): the session's tool regime is pinned, never taken from settings. The same
# headless mode the review runner gets (dontAsk: deny what the allowlist does not name, never prompt), with
# the allowlist built by ONE function that both the DRY_RUN line and the real launch read.
PM_PERMISSION_MODE="dontAsk"
PM_DISALLOWED_TOOLS="WebFetch,WebSearch,Task"
PM_SCRIPT_DIR="$(cd "$(dirname "$0")" 2>/dev/null && pwd)"
# build_pm_allowed_tools — exactly what /loomwright:pr-postmortem (commands/pr-postmortem.md and
# skills/pr-postmortem/SKILL.md) runs: Read / Grep / Glob for its protocol; its three plugin scripts — the gather,
# `curation-status.sh status` and the trend-line writer pr-postmortem-append.sh — each by this copy's absolute
# path (the session loads this copy with --plugin-dir, so its prompt names these paths), in both the bare and
# the double-quoted path form (the protocol writes `bash "<root>/scripts/<name>"`, and a rule matches only the
# form it spells); and jq, to read the gather object. Nothing else: no git, no gh (the gather runs gh itself),
# no Edit or Write (the append script writes the one trend file itself), no network tool. The CLI never
# pre-approves a command line carrying a `$` (a substitution, a variable, a jq `$var` in single quotes), which
# is why the protocol's append is a script and not an inline jq. Live probe (CLI 2.1.355, 2026-12-23):
# fixtures/postmortem-allowlist-probe.json.
PM_SCRIPTS="pr-postmortem-gather.sh pr-postmortem-append.sh"
build_pm_allowed_tools() {
  local d="$PM_SCRIPT_DIR" s out="Read,Grep,Glob"
  for s in $PM_SCRIPTS; do out="${out},Bash(bash ${d}/${s} *),Bash(bash \"${d}/${s}\" *)"; done
  printf '%s,Bash(bash %s/curation-status.sh status),Bash(bash "%s/curation-status.sh" status),Bash(jq *)' "$out" "$d" "$d"
}
PM_ALLOWED_TOOLS="$(build_pm_allowed_tools)"
# PM_PLUGIN_ROOT (header ISOLATION): the plugin copy the session loads, pinned with --plugin-dir — the folder
# above this script's own scripts/, resolved as dispatch-pr-review.sh resolves DRAIN_PLUGIN_ROOT.
PM_PLUGIN_ROOT="$(cd "$(dirname "$0")/.." 2>/dev/null && pwd)"

# ---- Parse args -------------------------------------------------------------
# First bare (non-flag) argument is treated as the PR URL. --pr-url <url> also
# supported. The gating flags carry the loop's churn signals.
PR_URL=""
SUPPRESS=0                 # --no-auto-postmortem seen
FIX_CYCLES=0               # --fix-cycles N
DECISION=""                # --decision PASS|ESCALATED|READY
REPEAT_CHECK_FAILURE=0     # --repeat-check-failure
UNRESOLVED_BOT_FEEDBACK=0  # --unresolved-bot-feedback
THRESHOLD_OVERRIDE=""      # --postmortem-churn-threshold N

while [ $# -gt 0 ]; do
  case "$1" in
    --pr-url)
      PR_URL="${2:-}"
      shift; [ $# -gt 0 ] && shift
      ;;
    --pr-url=*)
      PR_URL="${1#--pr-url=}"
      shift
      ;;
    --no-auto-postmortem)
      SUPPRESS=1
      shift
      ;;
    --fix-cycles)
      FIX_CYCLES="${2:-0}"
      shift; [ $# -gt 0 ] && shift
      ;;
    --fix-cycles=*)
      FIX_CYCLES="${1#--fix-cycles=}"
      shift
      ;;
    --decision)
      DECISION="${2:-}"
      shift; [ $# -gt 0 ] && shift
      ;;
    --decision=*)
      DECISION="${1#--decision=}"
      shift
      ;;
    --repeat-check-failure)
      REPEAT_CHECK_FAILURE=1
      shift
      ;;
    --unresolved-bot-feedback)
      UNRESOLVED_BOT_FEEDBACK=1
      shift
      ;;
    --postmortem-churn-threshold)
      THRESHOLD_OVERRIDE="${2:-}"
      shift; [ $# -gt 0 ] && shift
      ;;
    --postmortem-churn-threshold=*)
      THRESHOLD_OVERRIDE="${1#--postmortem-churn-threshold=}"
      shift
      ;;
    --*)
      # Unknown flag — ignore (forward compat).
      shift
      ;;
    *)
      # First bare argument is the PR URL; later bare args ignored.
      [ -z "$PR_URL" ] && PR_URL="$1"
      shift
      ;;
  esac
done

# ---- Sanitize numeric inputs (fail-safe: garbage => safe default) -----------
case "$FIX_CYCLES" in ''|*[!0-9]*) FIX_CYCLES=0 ;; esac
case "$THRESHOLD_OVERRIDE" in *[!0-9]*) THRESHOLD_OVERRIDE="" ;; esac

# ---- Opt-out short-circuit (AC13) -------------------------------------------
# CLI --no-auto-postmortem wins outright. Config auto_postmortem:false also opts out.
if [ "$SUPPRESS" -eq 1 ]; then
  log "--no-auto-postmortem passed — auto-postmortem suppressed"
  exit 0
fi
if [ -r "$CONFIG_FILE" ] && command -v jq >/dev/null 2>&1; then
  # NB: read the raw value, NOT `.auto_postmortem // empty` — the boolean `false`
  # is falsy in jq's `//`, so `false // empty` would collapse to empty and silently
  # defeat this opt-out (the canonical `||`/falsy-coercion self-heal miss-class).
  AUTO_PM="$(jq -r 'if has("auto_postmortem") then .auto_postmortem else empty end' "$CONFIG_FILE" 2>/dev/null || true)"
  if [ "$AUTO_PM" = "false" ]; then
    log "config .auto_postmortem == false — auto-postmortem suppressed"
    exit 0
  fi
fi

# ---- Require a PR URL -------------------------------------------------------
if [ -z "$PR_URL" ]; then
  log "no PR URL supplied — nothing to dispatch"
  exit 0
fi

# ---- Resolve churn threshold ------------------------------------------------
# Precedence: --postmortem-churn-threshold N > config .postmortem_churn_threshold >
# default 2. Config is read via jq (NOT env var) — same rationale as
# dispatch-pr-review.sh's auto_review resolution.
THRESHOLD="$DEFAULT_THRESHOLD"
if [ -n "$THRESHOLD_OVERRIDE" ]; then
  THRESHOLD="$THRESHOLD_OVERRIDE"
elif [ -r "$CONFIG_FILE" ] && command -v jq >/dev/null 2>&1; then
  CFG_THRESHOLD="$(jq -r '.postmortem_churn_threshold // empty' "$CONFIG_FILE" 2>/dev/null || true)"
  case "$CFG_THRESHOLD" in
    ''|*[!0-9]*) : ;;                 # absent or non-numeric => keep default
    *) THRESHOLD="$CFG_THRESHOLD" ;;
  esac
fi

# ---- Churn gate (AC9/AC10/AC11) ---------------------------------------------
# Dispatch fires when ANY OR-trigger is true. NONE => clean-PR no-op (AC9).
TRIGGERED=0
TRIGGER_REASON=""
if [ "$FIX_CYCLES" -gt "$THRESHOLD" ]; then
  TRIGGERED=1
  TRIGGER_REASON="fix_cycles($FIX_CYCLES) > threshold($THRESHOLD)"
elif [ "$DECISION" = "ESCALATED" ]; then
  TRIGGERED=1
  TRIGGER_REASON="decision == ESCALATED"
elif [ "$REPEAT_CHECK_FAILURE" -eq 1 ]; then
  TRIGGERED=1
  TRIGGER_REASON="repeat required-check failure after a fix"
elif [ "$UNRESOLVED_BOT_FEEDBACK" -eq 1 ]; then
  TRIGGERED=1
  TRIGGER_REASON="bot feedback unresolved after >=1 fix"
fi

if [ "$TRIGGERED" -ne 1 ]; then
  # Clean / low-churn PR — the silent no-op path (AC9).
  log "churn gate not tripped (fix_cycles=$FIX_CYCLES threshold=$THRESHOLD decision='${DECISION:-}' repeat_check=$REPEAT_CHECK_FAILURE unresolved_bot=$UNRESOLVED_BOT_FEEDBACK) — skipping postmortem"
  exit 0
fi

# ---- Per-PR dispatch marker (cost / runaway guard) --------------------------
# Key the marker by a hash of the PR URL so a given PR dispatches at most once.
mkdir -p "$DISPATCH_DIR" 2>/dev/null || true
PR_HASH=""
if command -v shasum >/dev/null 2>&1; then
  PR_HASH="$(printf '%s' "$PR_URL" | shasum 2>/dev/null | cut -d' ' -f1 || true)"
elif command -v sha1sum >/dev/null 2>&1; then
  PR_HASH="$(printf '%s' "$PR_URL" | sha1sum 2>/dev/null | cut -d' ' -f1 || true)"
fi
# Fallback to a sanitized URL if no hashing tool is present (still unique per PR).
if [ -z "$PR_HASH" ]; then
  PR_HASH="$(printf '%s' "$PR_URL" | tr -c 'A-Za-z0-9' '-' )"
fi
MARKER="$DISPATCH_DIR/$PR_HASH"

if [ -e "$MARKER" ]; then
  log "PR already postmortem-dispatched for this PR in this checkout (persistent marker exists: $MARKER) — skipping re-dispatch"
  exit 0
fi

# ---- Require the isolation flags (header ISOLATION) --------------------------
# session-isolation-lib.sh missing or empty: launch nothing, DRY_RUN included (no marker: a later dispatch from
# a whole copy may still run). Never a session that loads the checkout's settings and MCP config.
if [ -z "$ISOLATION_FLAGS" ]; then
  log "ISOLATION_UNRESOLVED — session-isolation-lib.sh beside this script is missing or sets no LW_ISOLATION_FLAGS; skipping (no marker)"
  exit 0
fi

# ---- Dry-run short-circuit (honored BEFORE requiring the claude binary) ------
# In dry-run the claude process is never launched, so its presence on PATH is
# irrelevant. Emit the would-be command + write the marker (so the marker-guard path
# is still exercised) WITHOUT requiring the binary — keeps the self-test
# (test-dispatch-pr-postmortem.sh) claude-independent on CI runners with no `claude`.
if [ -n "$DRY_RUN" ]; then
  printf 'DRY_RUN_DISPATCH: %s -p --plugin-dir %s %s --permission-mode %s --allowedTools %s --disallowedTools %s "/loomwright:pr-postmortem %s"\n' \
    "$CLAUDE_BIN" "$PM_PLUGIN_ROOT" "$ISOLATION_FLAGS" "$PM_PERMISSION_MODE" "$PM_ALLOWED_TOOLS" "$PM_DISALLOWED_TOOLS" "$PR_URL"
  printf '%s\n' "$PR_URL" > "$MARKER" 2>/dev/null || true
  exit 0
fi

# ---- Require the claude binary ----------------------------------------------
if ! command -v "$CLAUDE_BIN" >/dev/null 2>&1; then
  log "'$CLAUDE_BIN' not on PATH — cannot launch /pr-postmortem, skipping"
  exit 0
fi

# ---- Require a loomwright plugin root for --plugin-dir (header ISOLATION) ---
# Real path only, like dispatch-pr-review.sh step ②c: DRY_RUN stays independent of the folder layout. Without a
# root the session would load whatever copy is installed, so refuse (no marker: a later dispatch may still run).
if [ -z "$PM_PLUGIN_ROOT" ] || [ ! -r "$PM_PLUGIN_ROOT/.claude-plugin/plugin.json" ] \
   || ! grep -Eq '"name"[[:space:]]*:[[:space:]]*"loomwright"' "$PM_PLUGIN_ROOT/.claude-plugin/plugin.json" 2>/dev/null; then
  log "PLUGIN_ROOT_UNRESOLVED — '${PM_PLUGIN_ROOT:-<none>}' has no loomwright .claude-plugin/plugin.json, so --plugin-dir cannot pin the /pr-postmortem session to this copy; skipping (no marker)"
  exit 0
fi

# ---- Launch the fresh detached /pr-postmortem process -----------------------
mkdir -p "$LOG_DIR" 2>/dev/null || true
TIMESTAMP="$(date -u +%Y%m%dT%H%M%SZ 2>/dev/null || echo unknown)"
RUN_LOG="$LOG_DIR/pr-postmortem-dispatch-$TIMESTAMP-$PR_HASH.log"

# Write the marker BEFORE launching so a crash mid-launch still blocks re-dispatch
# (fail-closed against runaway). The marker records the PR URL + dispatch time.
printf '%s\t%s\n' "$TIMESTAMP" "$PR_URL" > "$MARKER" 2>/dev/null || true

# Fire-and-forget: fully detached so the loop's completion tail returns immediately.
# nohup + background subshell + all stdio redirected away from the caller's inherited
# pipes. The detached process is a fresh HEADLESS `claude -p` (print-mode) invocation of
# the EXISTING /pr-postmortem command (NOT a nested Task spawn — R10).
#
# `-p`/--print is REQUIRED: plain `claude "<prompt>"` (no -p) starts an INTERACTIVE REPL,
# which — detached with stdin from /dev/null and no TTY — never executes the slash command
# and never exits cleanly. `-p` runs the prompt non-interactively and exits.
#
# The slash command MUST be NAMESPACED (`/loomwright:pr-postmortem`), NOT the bare
# `/pr-postmortem`: under detached headless `claude -p` a bare plugin slash command is not
# resolved and the run dies immediately with "Unknown command: /pr-postmortem" (observed on
# PR #67 — the dispatch log held exactly that one line and NO trend record was appended to
# results.jsonl). The namespaced form resolves (empirically verified: a detached
# `claude -p "/loomwright:pr-postmortem <url>"` ran the skill end-to-end and
# appended a results.jsonl line). The sibling dispatch-pr-review.sh sidesteps this entirely by
# launching a REGISTERED agent (`--agent loomwright:review-pr-runner`); /pr-postmortem
# is inline-only (no runner agent), so namespacing the slash command is the equivalent fix.
#
# /pr-postmortem is read-only (gh reads + a single append to results.jsonl); the detached run gets
# a pinned regime (header PERMISSIONS: dontAsk + the build_pm_allowed_tools allowlist), and
# `--setting-sources user` keeps the checkout's project settings out (header ISOLATION).
#
# Process registry (af/39e): the launched process registers from INSIDE the detached subshell (`$!`), itself
# backgrounded and fully redirected, so neither its exec wait nor proc-registry.sh's bounded --expect wait ever
# delays this dispatcher, and a registry failure never changes the launch (proc-registry.sh's header is the
# contract; the 1h cap is its kind table's, never a number here). register's --expect waits past the `nohup` /
# `env` exec stages itself (their lines already carry the final arguments) — never a launcher-side copy.
# Spawn markers (usage budget A5): the session starts under `env` with the marker LOOMWRIGHT_UNATTENDED set to the
# kind `worker` (the session only — no helper subprocess); LOOMWRIGHT_RUN_ID reaches it by plain inheritance, so it
# carries the dispatching session's run id when that session has one and none otherwise (never invented or blanked).
PM_REGISTRY="$(cd "$(dirname "$0")" 2>/dev/null && pwd -P)/proc-registry.sh"
pm_register() {
  local p="$1"
  bash "$PM_REGISTRY" register --pid "$p" --kind postmortem --purpose "/pr-postmortem for $PR_URL" --repo "$PWD" --expect "/loomwright:pr-postmortem $PR_URL" --stop-hint "kill -TERM $p (the detached /pr-postmortem session for $PR_URL)"
}
# shellcheck disable=SC2086  # ISOLATION_FLAGS is word-split on purpose (header ISOLATION)
( nohup env LOOMWRIGHT_UNATTENDED=worker "$CLAUDE_BIN" -p --plugin-dir "$PM_PLUGIN_ROOT" $ISOLATION_FLAGS --permission-mode "$PM_PERMISSION_MODE" --allowedTools "$PM_ALLOWED_TOOLS" --disallowedTools "$PM_DISALLOWED_TOOLS" "/loomwright:pr-postmortem $PR_URL" >>"$RUN_LOG" 2>&1 </dev/null & pm_register "$!" </dev/null >/dev/null 2>&1 & ) >/dev/null 2>&1 || true

log "dispatched /pr-postmortem for $PR_URL ($TRIGGER_REASON; log: $RUN_LOG)"
exit 0
