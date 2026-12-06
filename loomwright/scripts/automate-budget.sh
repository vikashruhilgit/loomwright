#!/usr/bin/env bash
# automate-budget.sh — the usage-budget policy at /automate's START BOUNDARIES (usage budget A): the
# sequential driver's PICK (automate-next-step.sh's `budget` step, one item) and the --parallel
# coordinator's wave launch (skills/automate-loop/lanes.md, the planned items in Queue order). It sizes
# each item, asks for its estimate, finds the largest Queue-order prefix that fits, applies the fail-open
# one-unit rule, writes nothing it was not asked to, and runs `budget plan` on a deferral. It reaches the
# budget CLI ONLY through the vendor-neutral shim scripts/adapters/usage-budget.sh (that shim's
# implementation header is the authority for the CLI, its normalized answer line and the settings it
# reads; docs/ARCHITECTURE_CONTRACTS.md names the env contract). Running steps — phase launches, the
# fix-now re-drain, heal rounds, anything inside a lane — never call `fit` (the start boundary was their
# check). Usage budget B adds `record` (one line per finished top-level unit: the /automate driver's
# automate-item, a standalone Launch Pad, a standalone drain round) and `check` (the one start check of a
# standalone Launch Pad or /review-pr, or a detached drain); both are below `fit`'s policy.
#
# USAGE
#   automate-budget.sh fit --run-file <rf> --run-id <id> [--root <checkout>] [--max <n>]
#                          [--session-log <jsonl>] [--write] [--] <item>...
#     <item>...      the candidate Queue items, in Queue order (the driver passes one; the wave passes its
#                    planned items). At most --max (default: every item given) are started.
#     --run-file     the run file: read for its unchecked Queue rows (the park message's count, `budget
#                    plan --queued`) and for the per-run kill-switch line; written only with --write.
#     --write        the coordinator's form: append every `progress=` line to <rf> (automate-helpers.sh
#                    progress-append) and every `log=` row to --session-log. Without it nothing is written
#                    (the driver writes the lines itself, each once, through its own idempotent writer).
#
# OUTPUT (stdout, exit 0 on every path but a usage error, exit 2): `key=value` lines —
#   verdict=<off|fits|does-not-fit|unknown|error>   the boundary's outcome (error = the CLI's exit 2)
#   start=<k>          how many of the given items to start: the first <k>, Queue order (0 ⇒ park)
#   progress=<line>    a complete `## Progress` line, timestamp first (0..n, in order)
#   log=<json>         one session-log row, built with jq (0..n)
#   park=<message>     only when start=0: the budget-deferred park message
#   binding=<b>        only when start=0: the deferral's binding limit (`does-not-fit` when the CLI named none)
#   resume_at=<iso>    only when start=0: the CLI's resumeAt, raw (`null` when absent) — the caller records
#                      both in `## Current` (current-set --pause-reason budget_deferred --resume-at --binding)
# A caller that reads no `start=` line treats the boundary as unknown (fail-open, one unit).
#
# THE POLICY
#   kill switch  the setting named by the shim's `seams` (env_switch) set to `off`: no CLI call at all,
#                start every given item (up to --max), and ONE `budget: off (<NAME>=off)` line per run (none
#                when the run file already carries one).
#   no source    the shim's `configured` answers `configured=no` (no budget source is set up on this machine):
#                the same as the kill switch — no CLI call, every given item starts (up to --max), ONE
#                `budget: off (no budget source configured)` line per run. A user who never installed a budget
#                is never throttled: no budget is not an unknown reading. A source that is configured but
#                broken (its CLI missing or crashing) is still unknown (below), and an answer with no
#                `configured=` line (an older or faulty adapter) asks as before.
#   size         `automate-helpers.sh right-size <item> --json`'s file count ⇒ the contract's S (≤ 3) /
#                M (4–10) / L (> 10); right-size's own small/ok/large labels are never used. No count
#                (Touches unknown, item unreadable) ⇒ no size, and no estimate is asked: a size is never
#                guessed. The repo for `--repo` is the origin remote's `<owner>/<repo>` (none ⇒ no estimate).
#   estimate     `budget estimate --kind automate-item --size <S|M|L> --repo <owner/repo>`; an estimate is
#                exit 0 with a numeric estimate_pct and a confidence other than `none`.
#   fit          item j: `budget fit --estimate <sum of the first j estimates>`; the prefix grows while it
#                fits and stops at the first does-not-fit (Queue order kept: a later, smaller item never
#                jumps ahead). Line: `budget: estimate <p>% (<S>, <confidence>, <n> samples) — fits
#                (remaining today <r>%)` (a wave names the item: `… samples) for <item> — fits …`).
#   no estimate  for the FIRST item: `budget fit --estimate 0` — does-not-fit ⇒ defer; fits or unknown ⇒
#                the fail-open rule (no estimate to size a batch by). A later item: see `later item` below.
#   unknown      the first item's answer is unknown (exit 20, a crash code, the watchdog, no CLI, empty
#                adapter output): start ONE, one line `budget: unknown (<reason>; source=<src>) — fail-open,
#                starting 1` and one row {"event":"budget_check","verdict":"unknown","reason":…,"source":…}.
#   error        the CLI's exit 2 (caller misuse): `budget: ERROR cli rejected Loomwright's call (exit 2):
#                <first stderr line> — treating this start as unknown`, a row with "verdict":"error", the
#                same line on stderr; then the one-unit rule. A run never stops on a budget answer.
#   defer        a does-not-fit: `budget plan --run <run_id> --queued <item>… --reason "budget: <binding>,
#                resumes <resumeAt>"` (a non-zero CLI exit ⇒ one `budget plan failed (<exit>)` line and
#                nothing else), then the reason line `budget: <binding> — <item> and <k> more queued;
#                resumes <resumeAt in local time>`; with nothing started that line (and `park=`) ends
#                ` — run /automate --resume <run_id> then` and the caller parks the run budget-deferred.
#   later item   a LATER wave item's unknown / error / missing estimate is the same one-unit rule, not the
#                prefix that fitted so far: the wave starts ONE lane (start=1, never more), one line
#                `budget: unknown for <item> (<reason>; source=<src>) — at most one lane, starting 1` (a
#                missing estimate reads `budget: no estimate for <item> (<why>) — …`; an error keeps its ERROR
#                line) and one budget_check row for that answer (skills/automate-loop/lanes.md step 6: "Unknown
#                or a CLI error ⇒ at most ONE lane").
#
# RECORD — automate-budget.sh record --kind <automate-item|launch-pad|drain-round> --ok <true|false>
#   [--run <id>] [--session <id>]… [--files <n>] [--phases <n>] [--started <iso>] [--ended <iso>]
#   [--repo <o/r>] [--root <dir>] [--run-file <rf>] [--tag <text>] [--pr <url>]
#   One `usage-budget.sh record` call, its flags in that order (--repo defaults to the origin remote of
#   --root; an omitted flag is left out; --ok always sent; repeated session ids sent once; --pr, local only,
#   fills --files from the PR's changedFiles — one `gh pr view`, read only AFTER the off guards below, so an
#   unconfigured machine or the kill switch makes no gh call; an unreadable count omits --files). Writes nothing:
#   the history file is the adapter's, the Progress line the caller's. Usage (exit 2): another kind (`worker`
#   and every subagent included), --ok missing or not true|false, a non-numeric --files / --phases, a
#   malformed --started / --ended, a --session outside ^[A-Za-z0-9_-]{1,128}$ or starting `agent-` (a
#   subagent transcript id: only top-level session ids are recorded).
#   Output: `outcome=<recorded|skipped|error|failed|off>`, then at most one `progress=<ts> <line>`, the
#   line ending ` — <tag>` when --tag is given (the driver's exactly-once check greps it):
#     off       the kill switch, or `configured=no`, or (launch-pad / drain-round only) a RUNNING STEP of
#               /automate (below): no call, no line
#     recorded  the adapter's verdict=recorded (the CLI's exit 0): `budget record <kind> recorded (ok=<b>)`
#     error     exit 2: `budget record ERROR (exit 2): <first stderr line>`, the same line on stderr
#     failed    any other CLI exit: `budget record failed (<exit>): <first stderr line>`
#     skipped   no CLI exit (no runnable CLI, the watchdog, an unreadable answer): `budget record skipped
#               (<reason>)` — with --run-file, only when its ## Progress holds no such line yet (one per run)
#
# CHECK — automate-budget.sh check --kind <launch-pad|drain-round> [--requirement <path>] [--pr <url>]
#   [--root <dir>] [--cant-ask]
#   The start check of a unit Loomwright starts outside /automate. Output: `decision=<start|ask|defer>`,
#   then `line=<budget line>` (0..2, print each in order), and for ask / defer `reason=` (the CLI's),
#   `resume_at=` (raw, `null` when absent), `binding=` and `hint=` (`/review-pr <url>` or `/launch-pad …`
#   after the local resume time).
#     A RUNNING STEP of /automate (below), the kill switch, or `configured=no` ⇒ start, no call, no line.
#     Size: --requirement's Touches count (launch-pad) or the PR's changedFiles (drain-round,
#     `gh pr view`) ⇒ S/M/L ⇒ `fit --estimate auto --kind <k> --size <S|M|L>`; no count ⇒ `fit --estimate 0`.
#     fits ⇒ start. does-not-fit ⇒ ask, or defer when LOOMWRIGHT_UNATTENDED is set or --cant-ask is given.
#     unknown ⇒ start with `budget: unknown (<reason>; source=<src>) — fail-open, starting 1`; exit 2 ⇒ the
#     ERROR line (also on stderr), then that unknown line.
#
# RUNNING STEP (in_running_step; read by `check` and by `record` for launch-pad / drain-round — never for
#   automate-item, which the driver records while it holds the lock): LOOMWRIGHT_RUN_ID set (a phase session
#   or a lane: the engine exports it), OR — in the coordinator's OWN session only — the checkout's run lock
#   (`run-lock.sh status --root <root>`) held by an /automate run (owner `automate:<run_id>`) whose recorded
#   `session_id` (the PICK acquire's --session-id: the coordinator's session id) EQUALS the caller's host
#   session id (HOST_SID below), and that is not reclaimable (`run-lock.sh liveness` alive, or younger than
#   the lock's 1800s TTL). The second form covers the steps the coordinator runs in its own session, which
#   carries no run id: the --inline-phases /autonomous (its Launch Pad) and owned drain, and the fix-now
#   re-drain (inline even with fresh phases). The driver holds that lock from PICK through the pass's park,
#   and across the fix-now re-pass, so a deterministic file read decides — no prose to follow. Every other
#   caller is a standalone unit and is checked and recorded: a /launch-pad or /review-pr in a second session
#   on the same checkout while /automate runs (another session id), and any caller with no host session id
#   or a lock with no recorded session_id (fail toward checking — the inline coordinator always has its id).
#   Honest limit: a standalone /launch-pad or /review-pr typed into the coordinator's OWN session while its
#   /automate pass holds the lock reads as a running step (start, no record) — fail-open, never a stall.
# Honest limits: the resume time is rendered by jq's strflocaltime (TZ decides), else raw.
# bash 3.2 + BSD userland + jq.

set -uo pipefail
set -f   # no globbing: the adapter's fields are word-split below
export LC_ALL=C

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SHIM="$HERE/adapters/usage-budget.sh"
H="$HERE/automate-helpers.sh"

ab_usage() {
  echo "usage: automate-budget.sh fit --run-file <rf> --run-id <id> [--root <checkout>] [--max <n>] [--session-log <jsonl>] [--write] [--] <item>..." >&2
  echo "       automate-budget.sh record --kind <automate-item|launch-pad|drain-round> --ok <true|false> [--run <id>] [--session <id>]... [--files <n>] [--phases <n>] [--started <iso>] [--ended <iso>] [--repo <o/r>] [--root <dir>] [--run-file <rf>] [--tag <text>] [--pr <url>]" >&2
  echo "       automate-budget.sh check --kind <launch-pad|drain-round> [--requirement <path>] [--pr <url>] [--root <dir>] [--cant-ask]" >&2
  exit 2
}
ab_ts() { date -u +%Y-%m-%dT%H:%M:%SZ; }
ROOT=""

# the kill switch: its NAME from the shim's seams; true when that setting is `off` (sets SWITCH)
switched_off() {
  SWITCH="$(bash "$SHIM" seams 2>/dev/null | sed -n 's/^env_switch=//p' | head -n 1)"
  [ -n "$SWITCH" ] && [ "${!SWITCH:-}" = off ]
}
# no budget source on this machine: the shim's `configured` answers configured=no (no line ⇒ ask as before)
unconfigured() { grep -qm1 '^configured=no' < <(bash "$SHIM" configured 2>/dev/null </dev/null); }
# the caller's top-level session id, read once from the host's session-id variable ("" when unset)
HOST_SID="${CLAUDE_CODE_SESSION_ID:-}"
# a running step of /automate (RUNNING STEP in the header): the run id in the env, or this checkout's run lock
# held by a live /automate run of THIS session — the coordinator's own session runs the inline phases and the
# fix-now re-drain; another session, or no session id on either side, is a standalone unit (checked, recorded)
in_running_step() {
  local st age lv lk
  [ -z "${LOOMWRIGHT_RUN_ID:-}" ] || return 0
  [ -n "$HOST_SID" ] || return 1
  st="$(bash "$HERE/run-lock.sh" status --root "${ROOT:-.}" 2>/dev/null </dev/null | head -n 1)"
  case "$st" in "LOCKED owner=automate:"*) ;; *) return 1 ;; esac
  # the holder's session (run-lock.sh's TSV meta, the key `status` does not print)
  lk="$(awk -F'\t' '$1 == "session_id" { print $2; exit }' "${ROOT:-.}/.supervisor/run.lock/meta" 2>/dev/null)"
  [ -n "$lk" ] && [ "$lk" = "$HOST_SID" ] || return 1
  lv="$(bash "$HERE/run-lock.sh" liveness --root "${ROOT:-.}" 2>/dev/null </dev/null | head -n 1)"
  [ "$lv" != alive ] || return 0
  age="${st##* age=}"   # a dead or unknown holder still holds the lock until its TTL (run-lock.sh's reclaim rule)
  [[ "$age" =~ ^[0-9]+$ ]] && [ "$age" -lt 1800 ]
}

# ---- one adapter question: A_<field> from its normalized line ----------------------------------------------
ask() { # <command> [flags…] — sets A_VERDICT A_EXIT A_REASON A_SOURCE A_FIT A_BINDING A_RESUME A_EST A_CONF A_SAMPLES A_REM
  local line f
  line="$(bash "$SHIM" "$@" 2>/dev/null </dev/null | grep -m1 '^verdict=' || true)"
  A_VERDICT="" A_EXIT=null A_REASON="" A_SOURCE=none A_FIT=null A_BINDING=null A_RESUME=null A_EST=null A_CONF=null A_SAMPLES=null A_REM=null
  if [ -z "$line" ]; then A_VERDICT=unknown; A_REASON=empty_output; return 0; fi
  # reason= is the LAST field and free text: split at its FIRST occurrence, so words inside the reason
  # (` verdict=fits …`) never reach the field loop; every field before it is one whitespace-free token
  A_REASON="${line#* reason=}"; [ "$A_REASON" != "$line" ] || A_REASON=""
  for f in ${line%% reason=*}; do
    case "$f" in
      verdict=*) A_VERDICT="${f#*=}" ;; exit=*) A_EXIT="${f#*=}" ;; source=*) A_SOURCE="${f#*=}" ;;
      fit_count=*) A_FIT="${f#*=}" ;; binding=*) A_BINDING="${f#*=}" ;; resume_at=*) A_RESUME="${f#*=}" ;;
      estimate_pct=*) A_EST="${f#*=}" ;; confidence=*) A_CONF="${f#*=}" ;; samples=*) A_SAMPLES="${f#*=}" ;;
      remaining_pct=*) A_REM="${f#*=}" ;;
    esac
  done
  case "$A_VERDICT" in fits|does-not-fit|unknown|error|recorded) ;; *) A_VERDICT=unknown; A_REASON="unreadable adapter line" ;; esac
}

num_ok() { [[ "$1" =~ ^[0-9]+(\.[0-9]+)?$ ]]; }

# the contract's size bucket from a file count (S ≤ 3, M 4–10, L > 10); empty when there is no count
bucket_of() {
  [[ "${1:-}" =~ ^[0-9]+$ ]] || return 0
  if [ "$1" -le 3 ]; then echo S; elif [ "$1" -le 10 ]; then echo M; else echo L; fi
}
# the bucket from right-size's file count; empty when there is no count
size_of() {
  bucket_of "$(cd "$ROOT" 2>/dev/null && bash "$H" right-size "$1" --json --root "$ROOT" 2>/dev/null </dev/null | jq -r '.[0].files // empty' 2>/dev/null)"
}

# <owner>/<repo> of the origin remote; empty when none
repo_of() {
  git -C "$ROOT" remote get-url origin 2>/dev/null \
    | sed -n -E 's#^(https?://[^/]+/|[^@/]+@[^:/]+:|ssh://[^/]+/)([^/]+)/([^/]+)$#\2/\3#p' | sed 's/\.git$//' | head -n 1
}

local_time() { # <iso> — the time in this machine's local zone (TZ), else the raw value
  local t
  case "$1" in null|'') echo "at an unknown time"; return 0 ;; esac
  t="$(jq -nr --arg t "$1" '$t | sub("\\.[0-9]+Z$"; "Z") | fromdateiso8601 | strflocaltime("%Y-%m-%d %H:%M %Z")' 2>/dev/null)"
  [ -n "$t" ] && echo "$t" || echo "$1"
}
err_text() { echo "budget: ERROR cli rejected Loomwright's call (exit 2): $1 — treating this start as unknown"; }

# ---- record: one finished top-level unit, one adapter call (RECORD above) ----------------------------------
ab_record() {
  local kind="" okv="" run="" files="" phases="" started="" ended="" repo="" rf="" tag="" pr="" n s dup out line err
  local sess=() argv=() sid_re='^[A-Za-z0-9_-]{1,128}$' iso_re='^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9:.]+(Z|[+-][0-9:]+)$'
  while [ "$#" -gt 0 ]; do
    [ "$#" -ge 2 ] || ab_usage
    case "$1" in
      --kind) kind="$2" ;; --ok) okv="$2" ;; --run) run="$2" ;; --files) files="$2" ;; --phases) phases="$2" ;;
      --started) started="$2" ;; --ended) ended="$2" ;; --repo) repo="$2" ;; --root) ROOT="$2" ;;
      --run-file) rf="$2" ;; --tag) tag="$2" ;; --pr) pr="$2" ;;
      --session) case "$2" in agent-*) ab_usage ;; esac   # a subagent transcript is never its own unit
        [[ "$2" =~ $sid_re ]] || ab_usage
        dup=0; for s in ${sess[@]+"${sess[@]}"}; do [ "$s" != "$2" ] || dup=1; done
        [ "$dup" = 1 ] || sess+=("$2") ;;
      *) ab_usage ;;
    esac
    shift 2
  done
  case "$kind" in automate-item|launch-pad|drain-round) ;; *) ab_usage ;; esac
  case "$okv" in true|false) ;; *) ab_usage ;; esac
  case "$files$phases" in *[!0-9]*) ab_usage ;; esac
  for s in "$started" "$ended"; do [ -z "$s" ] || [[ "$s" =~ $iso_re ]] || ab_usage; done
  ! switched_off || { echo "outcome=off"; exit 0; }
  ! unconfigured || { echo "outcome=off"; exit 0; }   # no budget source: no call, no line
  [ -n "$ROOT" ] || ROOT="$(git rev-parse --show-toplevel 2>/dev/null || pwd)"
  # a Launch Pad or drain round run as a step of /automate: the driver records the whole item, never this unit
  case "$kind" in launch-pad|drain-round) ! in_running_step || { echo "outcome=off"; exit 0; } ;; esac
  # --pr: the changed-file count, read only now that every off guard has passed
  if [ -z "$files" ] && [ -n "$pr" ]; then
    n="$("${LOOMWRIGHT_GH_BIN:-gh}" pr view "$pr" --json changedFiles </dev/null 2>/dev/null | jq -r '.changedFiles // empty' 2>/dev/null)"
    [[ "$n" =~ ^[0-9]{1,9}$ ]] && files="$n"
  fi
  [ -n "$repo" ] || repo="$(repo_of)"
  argv=(record --kind "$kind")
  [ -z "$repo" ] || argv+=(--repo "$repo")
  [ -z "$run" ] || argv+=(--run "$run")
  for s in ${sess[@]+"${sess[@]}"}; do argv+=(--session "$s"); done
  [ -z "$files" ] || argv+=(--files "$files")
  [ -z "$phases" ] || argv+=(--phases "$phases")
  [ -z "$started" ] || argv+=(--started "$started")
  [ -z "$ended" ] || argv+=(--ended "$ended")
  ask "${argv[@]}" --ok "$okv"
  case "$A_VERDICT:$A_EXIT" in
    recorded:*) out=recorded; line="budget record $kind recorded (ok=$okv)" ;;
    error:*) out=error; line="budget record ERROR (exit 2): $A_REASON" ;;
    *:null|*:124|*:0|*:2) out=skipped; line="budget record skipped (${A_REASON:-$A_VERDICT})" ;;
    *) out=failed; err="${A_REASON#crash: exit "$A_EXIT"}"; err="${err#: }"; [ "$err" != "exit $A_EXIT" ] || err=""
       line="budget record failed ($A_EXIT)${err:+: $err}" ;;
  esac
  if [ "$out" = skipped ] && [ -n "$rf" ] \
    && grep -qF -- " budget record skipped (" < <(awk '/^## /{ s = ($0 == "## Progress"); next } s' "$rf" 2>/dev/null); then
    line=""
  fi
  tag="$(printf '%s' "$tag" | tr '\r\n' '  ')"
  [ -z "$line" ] || line="$line${tag:+ — $tag}"
  echo "outcome=$out"
  [ -z "$line" ] || echo "progress=$(ab_ts) $line"
  [ "$out" != error ] || echo "$line" >&2
  exit 0
}

# ---- check: the start check of a standalone unit (CHECK above) ---------------------------------------------
ab_check() {
  local kind="" req="" pr="" cant=0 n sz desc binding cmd hint d rem
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --cant-ask) cant=1; shift; continue ;;
      --kind|--requirement|--pr|--root) [ "$#" -ge 2 ] || ab_usage ;;
      *) ab_usage ;;
    esac
    case "$1" in --kind) kind="$2" ;; --requirement) req="$2" ;; --pr) pr="$2" ;; --root) ROOT="$2" ;; esac
    shift 2
  done
  case "$kind" in launch-pad|drain-round) ;; *) ab_usage ;; esac
  # a running step of /automate (the run id in the env): its start boundary was the check — no call at all
  [ -z "${LOOMWRIGHT_RUN_ID:-}" ] || { echo "decision=start"; exit 0; }
  ! switched_off || { echo "decision=start"; exit 0; }
  ! unconfigured || { echo "decision=start"; exit 0; }   # no budget source: no call, no line
  [ -n "$ROOT" ] || ROOT="$(git rev-parse --show-toplevel 2>/dev/null || pwd)"
  # an inline step of /automate (the run lock's form, RUNNING STEP in the header): no fit, no gh read
  ! in_running_step || { echo "decision=start"; exit 0; }
  sz=""
  if [ "$kind" = launch-pad ] && [ -n "$req" ]; then sz="$(size_of "$req")"
  elif [ "$kind" = drain-round ] && [ -n "$pr" ]; then
    n="$("${LOOMWRIGHT_GH_BIN:-gh}" pr view "$pr" --json changedFiles </dev/null 2>/dev/null | jq -r '.changedFiles // empty' 2>/dev/null)"
    sz="$(bucket_of "$n")"
  fi
  if [ -n "$sz" ]; then ask fit --estimate auto --kind "$kind" --size "$sz"; desc="$kind, $sz"
  else ask fit --estimate 0; desc="$kind, no size"; fi
  rem=""; [ "$A_REM" = null ] || rem=" (remaining today $A_REM%)"
  case "$A_VERDICT" in
    fits) printf 'decision=start\nline=budget: %s — fits%s\n' "$desc" "$rem" ;;
    does-not-fit)
      d=ask; { [ -z "${LOOMWRIGHT_UNATTENDED:-}" ] && [ "$cant" = 0 ]; } || d=defer
      binding="$A_BINDING"; [ "$binding" != null ] || binding=does-not-fit
      if [ "$kind" = drain-round ]; then cmd="/review-pr ${pr:-<url>}"; else cmd="/launch-pad ${req:-…}"; fi
      if [ "$A_RESUME" = null ]; then hint="$cmd later (resume time unknown)"; else hint="$cmd after $(local_time "$A_RESUME")"; fi
      printf 'decision=%s\nline=budget: %s — %s does not fit%s; resumes %s\n' \
        "$d" "$binding" "$desc" "$rem" "$(local_time "$A_RESUME")"
      printf 'reason=%s\nresume_at=%s\nbinding=%s\nhint=%s\n' "${A_REASON:-does not fit}" "$A_RESUME" "$binding" "$hint" ;;
    error)
      printf 'decision=start\nline=%s\n' "$(err_text "$A_REASON")"; err_text "$A_REASON" >&2
      printf 'line=budget: unknown (exit 2: %s; source=%s) — fail-open, starting 1\n' "$A_REASON" "$A_SOURCE" ;;
    *) printf 'decision=start\nline=budget: unknown (%s; source=%s) — fail-open, starting 1\n' "$A_REASON" "$A_SOURCE" ;;
  esac
  exit 0
}

case "${1:-}" in
  fit) shift ;;
  record) shift; ab_record "$@" ;;
  check) shift; ab_check "$@" ;;
  *) ab_usage ;;
esac
RF="" RUN_ID="" MAX="" SLOG="" WRITE=0
ITEMS=()
while [ "$#" -gt 0 ]; do
  case "$1" in
    --run-file) [ "$#" -ge 2 ] || ab_usage; RF="$2"; shift 2 ;;
    --run-id) [ "$#" -ge 2 ] || ab_usage; RUN_ID="$2"; shift 2 ;;
    --root) [ "$#" -ge 2 ] || ab_usage; ROOT="$2"; shift 2 ;;
    --max) [ "$#" -ge 2 ] || ab_usage; MAX="$2"; shift 2 ;;
    --session-log) [ "$#" -ge 2 ] || ab_usage; SLOG="$2"; shift 2 ;;
    --write) WRITE=1; shift ;;
    --) shift; while [ "$#" -gt 0 ]; do ITEMS+=("$1"); shift; done ;;
    -*) ab_usage ;;
    *) ITEMS+=("$1"); shift ;;
  esac
done
[ -n "$RF" ] && [ -n "$RUN_ID" ] && [ "${#ITEMS[@]}" -ge 1 ] || ab_usage
case "$MAX" in '') MAX="${#ITEMS[@]}" ;; *[!0-9]*|0) ab_usage ;; esac
[ "$MAX" -le "${#ITEMS[@]}" ] || MAX="${#ITEMS[@]}"
[ -n "$ROOT" ] || ROOT="$(git rev-parse --show-toplevel 2>/dev/null || pwd)"
command -v jq >/dev/null 2>&1 || { echo "automate-budget: jq is required" >&2; exit 2; }

OUT_LINES=()
emit() { OUT_LINES+=("$1"); }
progress() { emit "progress=$(ab_ts) $1"; }
logrow() { # <verdict> <reason> <source>
  emit "log=$(jq -cn --arg v "$1" --arg r "$2" --arg s "$3" '{event: "budget_check", verdict: $v, reason: $r, source: $s}')"
}
finish() { # <verdict> <start> — print, then (--write) append; always exit 0
  local l
  printf 'verdict=%s\nstart=%s\n' "$1" "$2"
  for l in ${OUT_LINES[@]+"${OUT_LINES[@]}"}; do printf '%s\n' "$l"; done
  if [ "$WRITE" = 1 ]; then
    for l in ${OUT_LINES[@]+"${OUT_LINES[@]}"}; do
      case "$l" in
        progress=*) bash "$H" progress-append "$RF" "${l#progress=}" >/dev/null || echo "automate-budget: progress-append failed: ${l#progress=}" >&2 ;;
        log=*) [ -z "$SLOG" ] || { mkdir -p "$(dirname "$SLOG")" 2>/dev/null; printf '%s\n' "${l#log=}" >> "$SLOG"; } || true ;;
      esac
    done
  fi
  exit 0
}

# the unchecked Queue rows, top-down (the driver's ns_next_item rule)
queue_rows() {
  awk '/^## /{ s = ($0 == "## Queue") ; next } s' "$RF" 2>/dev/null | sed -n 's/^- \[ \] //p' \
    | sed 's/[[:space:]][[:space:]]*#.*$//; s/[[:space:]]*$//'
}

# ---- the kill switch: no CLI call at all ----------------------------------------------------------------
if switched_off; then
  OFF_LINE="budget: off ($SWITCH=off)"
  grep -qF -- " $OFF_LINE" < <(awk '/^## /{ s = ($0 == "## Progress"); next } s' "$RF" 2>/dev/null) || progress "$OFF_LINE"
  finish off "$MAX"
fi

# ---- no budget source configured: no CLI call at all (the kill switch's form) ----------------------------
if unconfigured; then
  OFF_LINE="budget: off (no budget source configured)"
  grep -qF -- " $OFF_LINE" < <(awk '/^## /{ s = ($0 == "## Progress"); next } s' "$RF" 2>/dev/null) || progress "$OFF_LINE"
  finish off "$MAX"
fi

error_line() { # <adapter reason> — the exit-2 report: Progress line, log row, stderr
  local l; l="$(err_text "$1")"
  progress "$l"; logrow error "$1" "$A_SOURCE"
  echo "$l" >&2
}

# defer <first deferred index (0-based)> — budget plan, its failure line, the reason line; prints the
# reason message into DEFER_MSG
defer() {
  local i="$1" q=() r rest=() seen it binding when k
  for ((r = i; r < ${#ITEMS[@]}; r++)); do q+=("${ITEMS[$r]}"); done
  while IFS= read -r it; do
    [ -n "$it" ] || continue
    seen=0; for r in "${q[@]}"; do [ "${r#./}" = "${it#./}" ] && seen=1; done
    for ((r = 0; r < i; r++)); do [ "${ITEMS[$r]#./}" = "${it#./}" ] && seen=1; done
    [ "$seen" = 1 ] || rest+=("$it")
  done < <(queue_rows)
  q+=(${rest[@]+"${rest[@]}"})
  binding="$A_BINDING"; [ "$binding" != null ] || binding=does-not-fit
  when="$A_RESUME"
  DEFER_BINDING="$binding" DEFER_RESUME="$when"
  ask plan --run "$RUN_ID" --queued "${q[@]}" --reason "budget: $binding, resumes $when"
  [ "$A_VERDICT" = fits ] && [ "$A_EXIT" = 0 ] || progress "budget plan failed ($A_EXIT)"
  k=$(( ${#q[@]} - 1 ))
  DEFER_MSG="budget: $binding — ${q[0]} and $k more queued; resumes $(local_time "$when")"
}

# unknown_at <reason> — the fail-open one-unit rule, its line and its session-log row: the first item starts
# alone; a later item caps the whole wave at ONE lane (never the prefix that fitted so far)
unknown_at() {
  if [ "$J" = 1 ]; then progress "budget: unknown ($1; source=$A_SOURCE) — fail-open, starting 1"
  else progress "budget: unknown$FOR ($1; source=$A_SOURCE) — at most one lane, starting 1"; fi
  logrow unknown "$1" "$A_SOURCE"; K=1; STOP=unknown
}

# ---- the prefix: estimate, fit, stop at the first does-not-fit ----------------------------------------------
REPO="$(repo_of)"
K=0 SUM=0 STOP="" J=0 WAVE=0 E_CONF="" E_SAMPLES=""
[ "${#ITEMS[@]}" -gt 1 ] && WAVE=1
for IT in "${ITEMS[@]}"; do
  [ -z "$STOP" ] || continue
  [ "$J" -lt "$MAX" ] || { STOP=max; continue; }
  J=$((J + 1))
  FOR=""; [ "$WAVE" = 1 ] && FOR=" for $IT"
  SZ="$(size_of "$IT")" EST="" WHY=""
  if [ -z "$SZ" ]; then WHY="no size: Touches unknown"
  elif [ -z "$REPO" ]; then WHY="no repo: no origin remote"
  else
    ask estimate --kind automate-item --size "$SZ" --repo "$REPO"
    case "$A_VERDICT" in
      error) error_line "$A_REASON"; K=1; STOP=error; continue ;;
      fits) if num_ok "$A_EST" && [ "$A_CONF" != none ] && [ "$A_CONF" != null ]; then EST="$A_EST"; E_CONF="$A_CONF" E_SAMPLES="$A_SAMPLES"
            else WHY="no estimate: confidence $A_CONF"; fi ;;
      *)
        # the CLI never ran (no CLI), or it timed out / crashed: that IS the unknown answer
        case "$A_EXIT" in 20|10) WHY="no estimate: exit $A_EXIT" ;;
          *) unknown_at "$A_REASON"; continue ;;
        esac ;;
    esac
  fi
  if [ -z "$EST" ]; then
    # no estimate: only the first item asks the cheap "may I start anything?" check
    [ "$J" = 1 ] || { progress "budget: no estimate$FOR ($WHY) — at most one lane, starting 1"; logrow unknown "$WHY" "$A_SOURCE"; K=1; STOP=no_estimate; continue; }
    ask fit --estimate 0
    case "$A_VERDICT" in
      does-not-fit) progress "budget: no estimate$FOR ($WHY) — fit --estimate 0 does not fit"; defer 0; STOP=does-not-fit; continue ;;
      error) error_line "$A_REASON"; K=1; STOP=error; continue ;;
      *) unknown_at "$WHY, fit --estimate 0: ${A_REASON:-$A_VERDICT}"; continue ;;
    esac
  fi
  SUM="$(jq -nr --arg a "$SUM" --arg b "$EST" '($a | tonumber) + ($b | tonumber) | . * 1000 | round / 1000')"
  ask fit --estimate "$SUM"
  DESC="budget: estimate $EST% ($SZ, $E_CONF, $E_SAMPLES samples)$FOR"
  if [ "$A_VERDICT" = fits ] || [ "$A_VERDICT" = does-not-fit ]; then
    if [ "$A_VERDICT" = does-not-fit ]; then
      progress "$DESC — does not fit (remaining today $A_REM%)"; defer $((J - 1)); STOP=does-not-fit; break
    fi
    progress "$DESC — fits (remaining today $A_REM%)"; K="$J"
  elif [ "$A_VERDICT" = error ]; then
    error_line "$A_REASON"; K=1; STOP=error
  else unknown_at "$A_REASON"; fi
done

case "$STOP" in
  does-not-fit)
    if [ "$K" = 0 ]; then
      DEFER_MSG="$DEFER_MSG — run /automate --resume $RUN_ID then"
      progress "$DEFER_MSG"; emit "park=$DEFER_MSG"; emit "binding=$DEFER_BINDING"; emit "resume_at=$DEFER_RESUME"
    else progress "$DEFER_MSG"; fi
    finish does-not-fit "$K" ;;
  unknown|no_estimate) finish unknown "$K" ;;
  error) finish error "$K" ;;
  *) finish fits "$K" ;;
esac
