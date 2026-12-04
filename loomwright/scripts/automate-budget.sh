#!/usr/bin/env bash
# automate-budget.sh — the usage-budget policy at /automate's START BOUNDARIES (usage budget A): the
# sequential driver's PICK (automate-next-step.sh's `budget` step, one item) and the --parallel
# coordinator's wave launch (skills/automate-loop/lanes.md, the planned items in Queue order). It sizes
# each item, asks for its estimate, finds the largest Queue-order prefix that fits, applies the fail-open
# one-unit rule, writes nothing it was not asked to, and runs `budget plan` on a deferral. It reaches the
# budget CLI ONLY through the vendor-neutral shim scripts/adapters/usage-budget.sh (that shim's
# implementation header is the authority for the CLI, its normalized answer line and the settings it
# reads; docs/ARCHITECTURE_CONTRACTS.md names the env contract). Running steps — phase launches, the
# fix-now re-drain, heal rounds, anything inside a lane — never call this (the start boundary was their
# check).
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
# Honest limits: the resume time is rendered by jq's strflocaltime (TZ decides), else raw.
# bash 3.2 + BSD userland + jq.

set -uo pipefail
set -f   # no globbing: the adapter's fields are word-split below
export LC_ALL=C

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SHIM="$HERE/adapters/usage-budget.sh"
H="$HERE/automate-helpers.sh"

ab_usage() { echo "usage: automate-budget.sh fit --run-file <rf> --run-id <id> [--root <checkout>] [--max <n>] [--session-log <jsonl>] [--write] [--] <item>..." >&2; exit 2; }
ab_ts() { date -u +%Y-%m-%dT%H:%M:%SZ; }

[ "${1:-}" = fit ] || ab_usage
shift
RF="" RUN_ID="" ROOT="" MAX="" SLOG="" WRITE=0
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
SWITCH="$(bash "$SHIM" seams 2>/dev/null | sed -n 's/^env_switch=//p' | head -n 1)"
if [ -n "$SWITCH" ] && [ "${!SWITCH:-}" = off ]; then
  OFF_LINE="budget: off ($SWITCH=off)"
  grep -qF -- " $OFF_LINE" < <(awk '/^## /{ s = ($0 == "## Progress"); next } s' "$RF" 2>/dev/null) || progress "$OFF_LINE"
  finish off "$MAX"
fi

# ---- no budget source configured: no CLI call at all (the kill switch's form) ----------------------------
if grep -qm1 '^configured=no' < <(bash "$SHIM" configured 2>/dev/null </dev/null); then
  OFF_LINE="budget: off (no budget source configured)"
  grep -qF -- " $OFF_LINE" < <(awk '/^## /{ s = ($0 == "## Progress"); next } s' "$RF" 2>/dev/null) || progress "$OFF_LINE"
  finish off "$MAX"
fi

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
  case "$A_VERDICT" in fits|does-not-fit|unknown|error) ;; *) A_VERDICT=unknown; A_REASON="unreadable adapter line" ;; esac
}

num_ok() { [[ "$1" =~ ^[0-9]+(\.[0-9]+)?$ ]]; }

# the contract's size bucket from right-size's file count; empty when there is no count
size_of() {
  local n
  n="$(cd "$ROOT" 2>/dev/null && bash "$H" right-size "$1" --json --root "$ROOT" 2>/dev/null </dev/null | jq -r '.[0].files // empty' 2>/dev/null)"
  [[ "$n" =~ ^[0-9]+$ ]] || return 0
  if [ "$n" -le 3 ]; then echo S; elif [ "$n" -le 10 ]; then echo M; else echo L; fi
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

error_line() { # <adapter reason> — the exit-2 report: Progress line, log row, stderr
  local l="budget: ERROR cli rejected Loomwright's call (exit 2): $1 — treating this start as unknown"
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
