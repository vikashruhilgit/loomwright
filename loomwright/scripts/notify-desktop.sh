#!/usr/bin/env bash
# notify-desktop.sh — OS-native notification helper for plugin pause events.
#
# INVARIANT: ALWAYS exits 0. The hook must never see a non-zero exit. All
# failure modes (missing jq, missing osascript/notify-send, malformed payload,
# unknown event) are absorbed silently.
#
# Triggers (wired in hooks/hooks.json):
#   - PreToolUse[AskUserQuestion]: plugin is about to block on a user question
#     (Supervisor adjudication, rubric gate, Plan Reviewer NEEDS_HUMAN,
#     Launch Pad Phase 6, /autonomous merge-and-continue, etc.).
#   - Notification: Claude Code itself signals attention (permission_prompt,
#     idle_prompt, elicitation_*).
#
# Behaviour:
#   1. If LOOMWRIGHT_DESKTOP_NOTIFICATIONS=0 → silent no-op (opt-out).
#   2. Read JSON payload from stdin.
#   3. Scope gate (PreToolUse only — see below).
#   4. Replay de-duplication (PreToolUse[AskUserQuestion] only): a resumed
#      session replays the SAME tool call (same `tool_use_id`) to deliver the
#      answer, and this hook fires again. An id already listed in
#      `.supervisor/logs/.notified-ids` → append `<ts> skip replay
#      tool_use_id=<id>` to notifications.log and exit 0 (no banner, debounce
#      untouched). A new id is recorded at FIRST SIGHT — before the debounce —
#      so a question whose banner the debounce suppressed still counts as
#      handled and its replay cannot raise a late banner. The ledger keeps the
#      newest 200 ids. Missing/empty id or a missing/unreadable ledger → "not
#      seen" → notify (fail toward notifying). `Notification` events carry no
#      `tool_use_id` and are never de-duplicated. emit-lifecycle.sh keeps its
#      OWN ledger (`.lifecycle-asked-ids`) — never share one file: both run in
#      sequence on the same payload in one hook command, so a shared ledger
#      would make the second script drop the FIRST ask.
#   5. Debounce (window LOOMWRIGHT_NOTIFY_DEBOUNCE, default 5s).
#   6. Build a (title, body) pair per event type. Unknown events → exit 0.
#      Inside an `/automate --parallel` LANE clone (lane-guardrails part 2 — see
#      "Lane banner" below) the user-question banner names the lane
#      and the one command that answers it: title `Lane <L> needs your answer`,
#      body `<question header, else its first 80 chars> — answer in the
#      coordinator session: /loomwright:automate --resume <parent_run_id>`.
#      Outside a lane every byte is unchanged.
#      An `automate_park` Notification whose body would pass the 200-char cap
#      and ends with its payload's `why` (the park's plain sentence) shows that
#      sentence first, so the cap trims the route rather than the reason.
#   7. Append one audit line `<ts> notify group=<TN_GROUP> tool_use_id=<id|->`
#      (plus ` lane=<L>` inside a lane) to notifications.log (every host), then
#      fire the OS-native notification
#      (best-effort, never blocking):
#        macOS  → terminal-notifier (clickable, `-group loomwright-<key>`) or
#                 osascript display notification
#        Linux  → notify-send
#      <key> = first 8 sanitised chars of the session id (one group per Claude
#      Code session, so parallel lanes never replace each other's banners), or
#      `p<cksum of the checkout path>` when no session id resolves.
#   8. ALWAYS exit 0.
#
# Accepted LOW risk: two asks fired at the same instant can race the ledger
# trim (append → tail → mv) and lose one id. A lost id only means a later
# replay of it notifies again — the failure is toward notifying.
#
# Why a `type: command` wrapper instead of `type: http` or `type: prompt`:
#   - Need access to local OS notification facilities (osascript/notify-send).
#   - Hook must never block the agent loop.
#
# Style/structure mirrors send-webhook.sh and send-telemetry.sh (sibling
# fire-and-forget wrappers).

set -u
# Intentionally NO `set -e` / pipefail — wrapper must absorb every child failure.

# ---- Opt-out gate -----------------------------------------------------------
if [ "${LOOMWRIGHT_DESKTOP_NOTIFICATIONS:-1}" = "0" ]; then
  exit 0
fi

# ---- Read stdin -------------------------------------------------------------
INPUT="$(cat 2>/dev/null || true)"
if [ -z "$INPUT" ]; then
  exit 0
fi

# ---- jq availability --------------------------------------------------------
# jq is required to safely parse Claude Code hook payloads. Without it we
# cannot reliably distinguish event types, so we silent-exit rather than guess.
if ! command -v jq >/dev/null 2>&1; then
  printf 'notify-desktop: jq not on PATH — skipping\n' >&2
  exit 0
fi

# ---- Field extraction -------------------------------------------------------
HOOK_EVENT="$(printf '%s' "$INPUT" | jq -r '.hook_event_name // empty' 2>/dev/null || true)"
TRANSCRIPT_PATH="$(printf '%s' "$INPUT" | jq -r '.transcript_path // empty' 2>/dev/null || true)"
TOOL_NAME="$(printf '%s' "$INPUT" | jq -r '.tool_name // empty' 2>/dev/null || true)"

# utc_ts — ISO-8601 UTC timestamp for notifications.log audit lines.
utc_ts() { date -u +%Y-%m-%dT%H:%M:%SZ 2>/dev/null || echo "-"; }

# ---- Lane banner (lane-guardrails part 2) ------------------------------------
# A lane is a headless clone run by `/automate --parallel`: its
# question is relayed, and ONLY the coordinator session (the one that typed
# `/automate --parallel`) can answer it, so a generic "Claude needs your input"
# sent the owner to the wrong session. The lane is detected the way
# automate-lanes.sh's relay-hook finds it: the first of the payload cwd's MAIN
# checkout (a worker's linked worktree lives outside the lane dir; the main
# checkout is the parent of the git common dir), the cwd itself,
# CLAUDE_PROJECT_DIR and PWD that holds a VALID `.supervisor/lane.json` —
# `lane` L<1-2 digits>, a path-safe `parent_run_id`, and `run_id` equal to
# `<parent_run_id>-<lane>` (automate-lanes.sh `_lane_ctx`'s own checks). Any
# failure ⇒ not a lane ⇒ the unchanged generic banner. A lane is plugin context
# by definition, so the scope gate below never suppresses its banner. Honest
# limit: the banner fires even when the lane's stamped policy answers the
# question itself (relay-hook runs as a separate hook; this one cannot see its
# decision) — the same over-notify the generic banner had.
LANE_ID=""
LANE_PARENT=""
# (Only PreToolUse is read here: this script is wired on PreToolUse for the
# user-question tool alone, and every other tool exits at the event switch below.)
if [ "$HOOK_EVENT" = "PreToolUse" ]; then
  _nd_cwd="$(printf '%s' "$INPUT" | jq -r '.cwd // empty' 2>/dev/null || true)"
  _nd_lmain=""
  if [ -n "$_nd_cwd" ] && command -v git >/dev/null 2>&1; then
    _nd_gcd="$(git -C "$_nd_cwd" rev-parse --path-format=absolute --git-common-dir 2>/dev/null | head -1 || true)"
    case "$_nd_gcd" in /*/.git) _nd_lmain="${_nd_gcd%/.git}" ;; esac
  fi
  for _nd_c in "$_nd_lmain" "$_nd_cwd" "${CLAUDE_PROJECT_DIR:-}" "${PWD:-}"; do
    [ -n "$_nd_c" ] && [ -s "$_nd_c/.supervisor/lane.json" ] || continue
    _nd_lane="$(jq -r 'select((.lane | type) == "string" and (.lane | test("^L[0-9]{1,2}$"))
        and (.parent_run_id | type) == "string" and (.parent_run_id | test("^[A-Za-z0-9_][A-Za-z0-9._-]*$"))
        and .run_id == (.parent_run_id + "-" + .lane))
      | .lane + " " + .parent_run_id' "$_nd_c/.supervisor/lane.json" 2>/dev/null | head -1 || true)"
    if [ -n "$_nd_lane" ]; then
      LANE_ID="${_nd_lane%% *}"
      LANE_PARENT="${_nd_lane#* }"
    fi
    break
  done
fi

# ---- Scope gate -------------------------------------------------------------
# LOOMWRIGHT_NOTIFY_SCOPE controls whether non-plugin AskUserQuestion
# events fire notifications. Default `plugin` suppresses noise from unrelated
# Claude Code work; set to `all` to fire on every AskUserQuestion regardless of
# origin (the v13.1.0 initial-release behavior, retained as an opt-in for
# operators who genuinely want host-wide notification coverage).
#
# Plugin-context detection is intentionally permissive — false negatives only
# cost a missed notification (the AskUserQuestion still fires in-conversation).
# A false positive costs at most one spurious banner. The three markers are
# independent ORs:
#   (1) .supervisor/jobs/in-progress/ holds a brief the offline reconciler does
#       NOT prove stranded — Supervisor may be active (inprogress_has_live_brief)
#   (2) .supervisor/autonomous/*/state.json mtime within last 2h — autonomous loop active
#   (3) transcript_path readable AND contains a plugin marker in the last 200 lines
# Markers 2 and 3 are evaluated FIRST: they are plain file reads, while marker 1
# may run the reconciler (a subprocess) — so a live run, whose own transcript
# almost always satisfies marker 3, rarely pays for it.
# Notification hook events (permission_prompt, idle_prompt, elicitation_*) are
# exempt from the scope gate — those events ARE inherently Claude-Code-wide and
# the user expects them.

# inprogress_has_live_brief — marker 1. A brief in in-progress/ used to read as
# "Supervisor is active" on sight, but the completion tail's in-progress/ →
# done/ move is prompt-instructed, so a run that dies before it STRANDS its
# brief there, and every later question in that repo looked like plugin
# context. A brief now counts only when the sibling reconcile-jobs.sh (offline
# by construction: files and local git refs only, no forge call, no network)
# does NOT prove it stranded — `--not-stranded-count` prints how many
# in-progress briefs are anything but stranded_merged / stranded_closed / stranded_split; its
# `unknown` counts as live (UNVERIFIED is not stale). Fail direction is TOWARD
# notifying, i.e. the old behaviour: an unreadable reconciler or an empty /
# non-numeric answer means "live" — a fail-safe reader's empty output is never
# read as "nothing is running". Cost: one reconciler run (measured ~170ms per
# in-progress brief against a 300-merge local history), paid only when
# in-progress/ is non-empty AND markers 2 and 3 both missed. send-webhook.sh's
# paused-event gate carries the same function — keep the two in step.
# MUTATION_CONTROL_BEGIN: inprogress-live-brief-gate
inprogress_has_live_brief() {
  # compgen returns 0 when at least one match; nullglob would be cleaner but
  # pulls in shopt side effects. No brief ⇒ no reconciler call at all.
  compgen -G ".supervisor/jobs/in-progress/*.md" > /dev/null 2>&1 || return 1
  local rj n
  rj="$(cd "$(dirname "$0")" 2>/dev/null && pwd)/reconcile-jobs.sh"
  [ -r "$rj" ] || return 0
  n="$(bash "$rj" --not-stranded-count 2>/dev/null)"
  n="${n%%$'\n'*}"
  case "$n" in ""|*[!0-9]*) return 0 ;; esac
  [ "$n" -gt 0 ]
}
# MUTATION_CONTROL_END: inprogress-live-brief-gate

is_plugin_context() {
  local transcript_path="${1:-}"

  # Marker 2: recent autonomous-loop state file. -mmin -120 is "modified in
  # the last 120 minutes" — 2h is wide enough to span Phase 4.5 self-heal +
  # rubric-grader latency but short enough to expire stale runs.
  local state_file
  for state_file in .supervisor/autonomous/*/state.json; do
    [ -f "$state_file" ] || continue
    if [ -n "$(find "$state_file" -mmin -120 2>/dev/null)" ]; then
      return 0
    fi
  done

  # Marker 3: transcript scan. The transcript_path field is documented in
  # Claude Code hook payloads. Grep for canonical plugin agent / command
  # references in the last 200 lines (cheap; bounded). Patterns:
  #   - loomwright:<agent>  — Task-spawn references
  #   - /launch-pad, /supervisor, /autonomous, /code-reviewer,
  #     /red-team-reviewer, /product-owner, /agent-help, /telemetry,
  #     /dreaming — plugin slash commands (commands/ is the authority)
  if [ -n "$transcript_path" ] && [ -r "$transcript_path" ]; then
    if tail -200 "$transcript_path" 2>/dev/null | grep -qE 'loomwright:|/launch-pad|/supervisor|/autonomous|/code-reviewer|/red-team-reviewer|/product-owner|/agent-help|/telemetry|/dreaming'; then
      return 0
    fi
  fi

  # Marker 1, last on purpose (see the scope-gate comment above).
  if inprogress_has_live_brief; then
    return 0
  fi

  return 1
}

SCOPE="${LOOMWRIGHT_NOTIFY_SCOPE:-plugin}"
# Notification hook event is exempt: it represents Claude Code itself signalling
# the user (permission prompts, idle, elicitation) — always relevant regardless
# of plugin origin. Only PreToolUse[AskUserQuestion] gets the scope gate.
if [ "$SCOPE" = "plugin" ] && [ "$HOOK_EVENT" = "PreToolUse" ] && [ -z "$LANE_ID" ]; then
  if ! is_plugin_context "$TRANSCRIPT_PATH"; then
    exit 0
  fi
fi

# ---- Host mode (host-mode.sh — the one resolver) ----------------------------
# ND_LOGS holds notifications.log, .notified-ids and .notify-debounce. Off: the
# cwd-relative `.supervisor/logs`, byte-identical. On: <lw_state_dir>/logs, or
# EMPTY when no valid state dir exists — then the audit log goes to /dev/null and
# the replay ledger + debounce are skipped (fail toward notifying, as everywhere
# else in this file). A helper that fails to load with the switch on exits 0.
# The root handed to lw_state_dir is the run root (run-root.sh's lw_run_root, never
# the first listed worktree); unresolvable (no repo, a dangling link — its one
# stderr line — or run-root.sh absent) => $PWD.
ND_LOGS=".supervisor/logs"
if . "$(dirname "$0")/host-mode.sh" 2>/dev/null; then
  if lw_host_mode; then
    _nd_main=""
    if . "$(dirname "$0")/run-root.sh" 2>/dev/null; then _nd_main="$(lw_run_root "$(lw_session_dir "$INPUT")")" || _nd_main=""; fi
    if _nd_dir="$(lw_state_dir "${_nd_main:-$PWD}")"; then ND_LOGS="$_nd_dir/logs"; else ND_LOGS=""; fi
  fi
elif [ "${LOOMWRIGHT_HOST_MODE:-}" = "1" ]; then
  exit 0
fi

NOTIFY_LOG=/dev/null
if [ -n "$ND_LOGS" ]; then
  mkdir -p "$ND_LOGS" 2>/dev/null || true
  NOTIFY_LOG="$ND_LOGS/notifications.log"
fi

# ---- Replay de-duplication (per tool_use_id) --------------------------------
# A resumed session replays the same AskUserQuestion tool call (same
# tool_use_id) to deliver the answer, which re-fires this hook. Sits AFTER the
# scope gate (an out-of-scope ask is never recorded) and BEFORE the debounce (a
# replay never touches .notify-debounce). Every step fails toward notifying.
NOTIFIED_IDS_FILE=""
[ -n "$ND_LOGS" ] && NOTIFIED_IDS_FILE="$ND_LOGS/.notified-ids"
LEDGER_MAX=200
TOOL_USE_ID=""
if [ -n "$NOTIFIED_IDS_FILE" ] && [ "$HOOK_EVENT" = "PreToolUse" ] && [ "$TOOL_NAME" = "AskUserQuestion" ]; then
  TOOL_USE_ID="$(printf '%s' "$INPUT" | jq -r '.tool_use_id // empty' 2>/dev/null | tr -cd 'A-Za-z0-9_-' 2>/dev/null || true)"
fi
if [ -n "$TOOL_USE_ID" ]; then
  if [ -f "$NOTIFIED_IDS_FILE" ] && grep -qxF -e "$TOOL_USE_ID" "$NOTIFIED_IDS_FILE" 2>/dev/null; then
    { printf '%s skip replay tool_use_id=%s\n' "$(utc_ts)" "$TOOL_USE_ID" >> "$NOTIFY_LOG"; } 2>/dev/null || true
    exit 0
  fi
  # Record at first sight, then bound to the newest LEDGER_MAX ids ($$-suffixed
  # temp file in the same dir, so the mv is a same-filesystem rename).
  # Each fallible redirect is brace-grouped: a command-level `2>/dev/null` is
  # applied only AFTER the shell opens `>>`/`>`, so a directory or unwritable
  # ledger would leak bash's own `line N: …: Is a directory` / `Permission
  # denied` to hook stderr. The group's redirect covers the failing open itself
  # (same convention as build-floor.sh's floor.json write).
  if { printf '%s\n' "$TOOL_USE_ID" >> "$NOTIFIED_IDS_FILE"; } 2>/dev/null; then
    if { tail -n "$LEDGER_MAX" "$NOTIFIED_IDS_FILE" > "$NOTIFIED_IDS_FILE.tmp.$$"; } 2>/dev/null; then
      { mv -f "$NOTIFIED_IDS_FILE.tmp.$$" "$NOTIFIED_IDS_FILE"; } 2>/dev/null || true
    fi
    { rm -f "$NOTIFIED_IDS_FILE.tmp.$$"; } 2>/dev/null || true
  fi
fi

# ---- Debounce (v14.2.2) -----------------------------------------------------
# Coalesce rapid notification bursts (several gates in quick succession, or
# parallel hook fires) into a single banner: if one fired within the last
# DEBOUNCE_WINDOW seconds, suppress this one. State is a single epoch timestamp
# in a gitignored file under .supervisor/. Best-effort — any failure → no
# debounce (we'd rather over-notify than drop a real pause). Set
# LOOMWRIGHT_NOTIFY_DEBOUNCE=0 to disable.
DEBOUNCE_WINDOW="${LOOMWRIGHT_NOTIFY_DEBOUNCE:-5}"
case "$DEBOUNCE_WINDOW" in *[!0-9]*|"") DEBOUNCE_WINDOW=5 ;; esac
DEBOUNCE_FILE=""
if [ -n "$ND_LOGS" ]; then
  DEBOUNCE_FILE="$ND_LOGS/.notify-debounce"
  mkdir -p "$ND_LOGS" 2>/dev/null || true
fi
NOW_EPOCH="$(date +%s 2>/dev/null || echo 0)"
if [ -n "$DEBOUNCE_FILE" ] && [ "$DEBOUNCE_WINDOW" -gt 0 ] && [ "$NOW_EPOCH" != "0" ] && [ -f "$DEBOUNCE_FILE" ]; then
  LAST_EPOCH="$(cat "$DEBOUNCE_FILE" 2>/dev/null || echo 0)"
  case "$LAST_EPOCH" in *[!0-9]*|"") LAST_EPOCH=0 ;; esac
  if [ "$LAST_EPOCH" -gt 0 ] && [ "$((NOW_EPOCH - LAST_EPOCH))" -lt "$DEBOUNCE_WINDOW" ]; then
    exit 0
  fi
fi
[ -n "$DEBOUNCE_FILE" ] && [ "$NOW_EPOCH" != "0" ] && printf '%s' "$NOW_EPOCH" > "$DEBOUNCE_FILE" 2>/dev/null || true

TITLE=""
BODY=""
# clip($n): drop whole characters from the end until the string fits $n UTF-8 BYTES — a cut that never splits a
# multi-byte character. Shared by the lane banner and the automate_park reorder below.
JQ_CLIP='def clip($n): if utf8bytelength <= $n or length == 0 then . else .[0:(length - 1)] | clip($n) end;'

case "$HOOK_EVENT" in
  PreToolUse)
    # TOOL_NAME is read once in the field-extraction block above.
    if [ "$TOOL_NAME" != "AskUserQuestion" ]; then
      # Only fire for AskUserQuestion. Other PreToolUse events are noise.
      exit 0
    fi
    TITLE="Claude needs your input"
    # AskUserQuestion schema: tool_input.questions[].question / .header.
    # Prefer the first question text; fall back to header; else generic.
    BODY="$(printf '%s' "$INPUT" \
      | jq -r '.tool_input.questions[0].question // .tool_input.questions[0].header // "Plugin is paused on a user question"' \
      2>/dev/null || true)"
    if [ -n "$LANE_ID" ]; then
      # Lane banner: the head (header, else the question's first 80 chars) is
      # clipped so head + suffix fit MAX_BODY (200) in BYTES — the generic
      # truncation below must never cut the resume command off.
      TITLE="Lane $LANE_ID needs your answer"
      LANE_BODY="$(printf '%s' "$INPUT" | jq -r --arg p "$LANE_PARENT" "$JQ_CLIP"'
        (" — answer in the coordinator session: /loomwright:automate --resume " + $p) as $sfx
        | ((.tool_input.questions[0].header // "") | tostring | gsub("[\\r\\n\\t]+"; " ")) as $h
        | (if $h != "" then $h else ((.tool_input.questions[0].question // "a question") | tostring | gsub("[\\r\\n\\t]+"; " ")) end)
        | .[0:80] | clip(200 - ($sfx | utf8bytelength)) | . + $sfx' 2>/dev/null || true)"
      [ -n "$LANE_BODY" ] && BODY="$LANE_BODY"
    fi
    ;;
  Notification)
    NOTIF_TYPE="$(printf '%s' "$INPUT" | jq -r '.notification_type // empty' 2>/dev/null || true)"
    MSG="$(printf '%s' "$INPUT" | jq -r '.message // empty' 2>/dev/null || true)"
    case "$NOTIF_TYPE" in
      permission_prompt)
        TITLE="Claude wants permission"
        ;;
      idle_prompt)
        TITLE="Claude is waiting on you"
        ;;
      elicitation_*)
        TITLE="MCP server needs input"
        ;;
      *)
        TITLE="Claude Code"
        ;;
    esac
    BODY="${MSG:-Claude Code event}"
    ;;
  *)
    # Unknown / not-wired-here event. Stay silent.
    exit 0
    ;;
esac

# ---- Defensive bounds -------------------------------------------------------
# macOS Notification Center silently truncates very long bodies; cap explicitly
# so the displayed message stays readable. NOTE: `head -c` truncates by BYTES
# (BSD), so a multi-byte UTF-8 code point at the boundary may be split — cosmetic
# only at these small caps (a possibly-garbled trailing char before the ellipsis).
MAX_BODY=200
MAX_TITLE=60

# Park reason first (automate_park only): /automate's park message ends with ` — <why>`, the owner's plain
# sentence, and carries that sentence again as the payload's `why`. When the whole would pass MAX_BODY the cut
# below would drop exactly that sentence, so the body is rebuilt as `<why> — <the message's own words>` and the
# cut then trims the route instead. Any other type, no `why`, a message that does not end with it, or a body
# within the cap: every byte unchanged. The rebuilt body puts an em-dash (and the route's own) where a raw byte
# cut can land mid-character, so it is cut here through `clip` on a character boundary, then `...` — for an
# ASCII-only cut point exactly the bytes the generic `head -c` below would give, and short enough that it no
# longer fires.
if [ "$HOOK_EVENT" = "Notification" ] && [ "${NOTIF_TYPE:-}" = "automate_park" ] && [ "${#BODY}" -gt "$MAX_BODY" ]; then
  PARK_WHY="$(printf '%s' "$INPUT" | jq -r '.why // empty | strings' 2>/dev/null || true)"
  case "$BODY" in
    ?*" — $PARK_WHY")
      if [ -n "$PARK_WHY" ]; then
        BODY="$PARK_WHY — ${BODY% — "$PARK_WHY"}"
        PARK_CUT="$(jq -rn --arg b "$BODY" --argjson n "$((MAX_BODY - 3))" "$JQ_CLIP"' $b | .[0:$n] | clip($n)' 2>/dev/null || true)"
        [ -n "$PARK_CUT" ] && [ "$PARK_CUT" != "$BODY" ] && BODY="$PARK_CUT..."
      fi ;;
  esac
fi

if [ "${#BODY}" -gt "$MAX_BODY" ]; then
  BODY="$(printf '%s' "$BODY" | head -c "$((MAX_BODY - 3))")..."
fi
if [ "${#TITLE}" -gt "$MAX_TITLE" ]; then
  TITLE="$(printf '%s' "$TITLE" | head -c "$((MAX_TITLE - 3))")..."
fi

if [ -z "$BODY" ]; then BODY="Claude Code event"; fi
if [ -z "$TITLE" ]; then TITLE="Claude Code"; fi

# ---- Click target (clickable banner) ---------------------------------------
# Decide what clicking the banner should do. The pure decision logic lives in
# the sibling notify-click-target.sh (self-tested by test-notify-click-target.sh)
# so the UUID validation + claude:// deep-link construction can be unit-tested
# without installing terminal-notifier or firing a real notification.
#
# This only has an EFFECT when terminal-notifier is installed (see the Darwin
# branch below). macOS's built-in `osascript display notification` cannot carry
# a click action at all, so without terminal-notifier the banner is the same
# non-clickable banner as before — zero regression.
#
#   LOOMWRIGHT_NOTIFY_CLICK = activate (default) | resume | auto | off
#     activate → click brings the Claude desktop app to the foreground.
#                RELIABLE on modern macOS (incl. macOS 26) — this is the default.
#                For a single active session, focusing the app lands on it.
#     resume   → click opens claude://claude.ai/resume?session=<uuid> to jump
#                back to THIS exact session. Works only where terminal-notifier's
#                -open click still fires (older macOS); on macOS 26 the click
#                callback is dead, so the banner won't navigate. Opt-in.
#     auto     → activate when already inside the desktop app; else resume.
#     off      → no click action; plain banner only.
#
# Session id: the hook payload's .session_id is authoritative (same field
# send-telemetry.sh reads); fall back to the CLAUDE_CODE_SESSION_ID env var.
SCRIPT_DIR="$(cd "$(dirname "$0")" 2>/dev/null && pwd || echo .)"
CLICK_MODE="${LOOMWRIGHT_NOTIFY_CLICK:-activate}"
SESSION_ID="$(printf '%s' "$INPUT" | jq -r '.session_id // empty' 2>/dev/null || true)"
[ -z "$SESSION_ID" ] && SESSION_ID="${CLAUDE_CODE_SESSION_ID:-}"
CLICK_ACTION="none"
CLICK_TARGET=""
if [ "$CLICK_MODE" != "off" ] && [ -r "$SCRIPT_DIR/notify-click-target.sh" ]; then
  CLICK_OUT="$(bash "$SCRIPT_DIR/notify-click-target.sh" "$CLICK_MODE" "$SESSION_ID" "${CLAUDE_CODE_ENTRYPOINT:-}" 2>/dev/null || true)"
  CLICK_ACTION="$(printf '%s\n' "$CLICK_OUT" | sed -n 's/^ACTION=//p' | head -1)"
  CLICK_TARGET="$(printf '%s\n' "$CLICK_OUT" | sed -n 's/^TARGET=//p' | head -1)"
  [ -z "$CLICK_ACTION" ] && CLICK_ACTION="none"
fi

# ---- Notification group (one per Claude Code session) -----------------------
# terminal-notifier's -group coalesces banners: a new one replaces the prior
# banner in the SAME group. A single fixed group made every parallel lane's
# banner remove every other lane's, so the group is per session:
# `loomwright-<first 8 sanitised chars of SESSION_ID>`. With no session id the
# key is `p<cksum of the checkout path>` (cksum, not shasum/md5 — present on
# every Linux too). Computed on every host because the audit line names it.
GROUP_KEY="$(printf '%s' "$SESSION_ID" | tr -cd 'A-Za-z0-9_-' 2>/dev/null || true)"
GROUP_KEY="${GROUP_KEY:0:8}"
if [ -z "$GROUP_KEY" ]; then
  CHECKOUT_PATH="$(pwd -P 2>/dev/null || true)"
  [ -z "$CHECKOUT_PATH" ] && CHECKOUT_PATH="${PWD:-}"
  CKSUM_OUT="$(printf '%s' "$CHECKOUT_PATH" | cksum 2>/dev/null || true)"
  CKSUM_CRC="${CKSUM_OUT%% *}"
  case "$CKSUM_CRC" in *[!0-9]*|"") CKSUM_CRC=0 ;; esac
  GROUP_KEY="p$CKSUM_CRC"
fi
TN_GROUP="loomwright-$GROUP_KEY"

# ---- Dispatch ---------------------------------------------------------------
# Per-platform native notification. Each branch is best-effort and never
# allowed to bubble a non-zero exit. (A terminal-bell tier was evaluated and
# intentionally omitted in v14.2.2: a bell from a non-TTY hook subprocess goes
# nowhere useful and would emit a raw 0x07 into a log; the webhook is the
# headless channel instead — see docs/TELEMETRY.md §"Webhook Notifications".)

# osascript_escape: escape backslashes and double-quotes for embedding inside
# a double-quoted AppleScript string literal. Order matters: backslash first.
osascript_escape() {
  printf '%s' "$1" | sed 's/\\/\\\\/g; s/"/\\"/g'
}

# Audit line (every host): the decision to notify, the group it lands in and
# the question id — the observable evidence for the group and replay logic,
# testable without any notifier installed. NOTIFY_LOG is set above the replay
# de-duplication block. Brace-grouped so an unwritable/directory log cannot
# leak the shell's own redirect diagnostic (see the ledger write above).
if [ -n "$LANE_ID" ]; then
  { printf '%s notify group=%s tool_use_id=%s lane=%s\n' "$(utc_ts)" "$TN_GROUP" "${TOOL_USE_ID:--}" "$LANE_ID" >> "$NOTIFY_LOG"; } 2>/dev/null || true
else
  { printf '%s notify group=%s tool_use_id=%s\n' "$(utc_ts)" "$TN_GROUP" "${TOOL_USE_ID:--}" >> "$NOTIFY_LOG"; } 2>/dev/null || true
fi

# Portable timeout guard (v14.1.0 hardening — red-team W4). A wedged notification
# daemon or a first-run permission interaction must never block the agent loop.
# GNU `timeout` is not on stock macOS; `gtimeout` ships with coreutils. If neither
# is present we run the notifier directly — identical to pre-v14.1.0 behavior, so
# this is purely additive protection with zero regression risk.
TIMEOUT_BIN=""
if command -v timeout >/dev/null 2>&1; then
  TIMEOUT_BIN="timeout"
elif command -v gtimeout >/dev/null 2>&1; then
  TIMEOUT_BIN="gtimeout"
fi
# run_bounded <cmd...> — run with a 3s ceiling if a timeout binary exists, else
# run directly. A function (not a `$TIMEOUT` string) avoids SC2086 word-splitting
# AND the bash-3.2 `"${arr[@]}"`-under-`set -u` pitfall on stock macOS.
run_bounded() {
  if [ -n "$TIMEOUT_BIN" ]; then
    "$TIMEOUT_BIN" 3 "$@"
  else
    "$@"
  fi
}

# fire_detached <cmd...> — run a notifier FULLY DETACHED so this hook returns
# immediately. terminal-notifier does NOT exit while a clickable notification
# (-sender / -open) is on screen — it lingers to service the click — which would
# otherwise BLOCK the agent loop (and `run_bounded` can't help on stock macOS,
# which ships neither `timeout` nor `gtimeout`). Backgrounding in a subshell
# with ALL stdio redirected away from the hook's inherited pipes is what lets
# the hook finish: a backgrounded child still holding the hook's stdout pipe
# would keep the hook "running" until that child exits. The orphaned notifier is
# harmless and is reaped when the user clicks/clears it (or when the next
# notification in the same -group replaces it).
fire_detached() {
  ( "$@" >>"$NOTIFY_LOG" 2>&1 </dev/null & ) >/dev/null 2>&1
}

case "$(uname -s 2>/dev/null || echo unknown)" in
  Darwin)
    # Preferred path: terminal-notifier produces a CLICKABLE banner.
    #   -open <claude:// url> runs the resume deep link on click (jump back to
    #     THIS session); -activate <bundle id> just focuses the desktop app.
    #
    # IMPORTANT — do NOT use -sender here. Impersonating another app's bundle id
    # (e.g. com.anthropic.claudefordesktop, to borrow its icon) is silently
    # REJECTED by the macOS 26 notification service: the banner never appears.
    # Verified empirically — a bare terminal-notifier delivers fine, the same
    # call with -sender delivers nothing. Omitting -sender also means
    # terminal-notifier owns the notification, so the -open click callback fires
    # reliably instead of being hijacked into a plain sender-activate. The only
    # cost is cosmetic: the banner shows terminal-notifier's icon, not Claude's.
    #
    # Built-in `osascript display notification` (the fallback when
    # terminal-notifier is absent) cannot carry any click action — that is the
    # whole reason terminal-notifier is preferred here. Install it with
    # `brew install terminal-notifier` to enable clickable banners.
    CLAUDE_BUNDLE_ID="com.anthropic.claudefordesktop"
    # -group coalesces banners (a new one replaces the prior in the group, which
    # also reaps the prior lingering terminal-notifier process — bounding pileup).
    # TN_GROUP is per session (`loomwright-<key>`, computed in the
    # "Notification group" block above), so a burst within one session still
    # coalesces while parallel sessions keep their own banners.
    if command -v terminal-notifier >/dev/null 2>&1 && [ "$CLICK_ACTION" != "none" ]; then
      if [ "$CLICK_ACTION" = "open" ] && [ -n "$CLICK_TARGET" ]; then
        fire_detached terminal-notifier \
          -title "$TITLE" -message "$BODY" -sound Glass \
          -group "$TN_GROUP" \
          -open "$CLICK_TARGET"
      else
        # activate (CLICK_TARGET is the bundle id; default to Claude's).
        fire_detached terminal-notifier \
          -title "$TITLE" -message "$BODY" -sound Glass \
          -group "$TN_GROUP" \
          -activate "${CLICK_TARGET:-$CLAUDE_BUNDLE_ID}"
      fi
    elif command -v osascript >/dev/null 2>&1; then
      ESC_TITLE="$(osascript_escape "$TITLE")"
      ESC_BODY="$(osascript_escape "$BODY")"
      # Glass is a system-supplied sound; safe on every macOS install.
      # stderr captured to .supervisor/logs/notifications.log so the user has a
      # signal when notifications silently stop working (Finding #11 in the
      # v13.1.0 red-team audit). The `|| true` keeps the script exit code at 0.
      run_bounded osascript -e "display notification \"$ESC_BODY\" with title \"$ESC_TITLE\" sound name \"Glass\"" \
        >/dev/null 2>>"$NOTIFY_LOG" || true
    fi
    ;;
  Linux)
    # Channel-detect (v14.2.2): only attempt notify-send when a display server is
    # present (DISPLAY or WAYLAND_DISPLAY). On a headless Linux box notify-send
    # errors with no notification daemon — there's no banner to show, so skip
    # cleanly (the webhook covers headless). run_bounded still caps any hang.
    if command -v notify-send >/dev/null 2>&1 && [ -n "${DISPLAY:-}${WAYLAND_DISPLAY:-}" ]; then
      run_bounded notify-send -a "Claude Code" "$TITLE" "$BODY" >/dev/null 2>>"$NOTIFY_LOG" || true
    fi
    ;;
  *)
    # Windows / unknown — no built-in notifier we can rely on. Skip silently.
    :
    ;;
esac

exit 0
