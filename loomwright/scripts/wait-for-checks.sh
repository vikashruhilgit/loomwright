#!/usr/bin/env bash
# wait-for-checks.sh — foreground, BLOCKING, bounded wait for a PR's scoped CI
# checks to settle for a SPECIFIC sha. Mechanizes skills/review-heal/SKILL.md
# §U2 (required-check discovery, fail-closed) + §U2.5 (scoped wait, bounded) —
# read those sections before changing this script; do not re-derive the loop
# logic, this script exists so the prose can point at it instead of restating
# it as `sleep(poll_interval)` pseudocode.
#
# WHY THIS EXISTS (red-team-hardening item 04)
# ---------------------------------------------------------------------------
# Before this script, the wait was pseudocode the MODEL executed directly.
# Under `claude -p` (a headless, non-interactive session) the model's habit
# was to start a background poll and end its turn — but under `-p`, turn-end
# IS process exit. The drain process died mid-wait, and the dispatcher's
# cleanup trap salvaged + removed the worktree/lock as if the run had
# completed normally, leaving no record that no result was ever produced.
# Foreground, blocking script calls the model cannot background (and
# cannot "wait for a notification" on, because there is no other turn left to
# receive one) close that hole. See the call sites in
# skills/review-heal/SKILL.md and agents/review-pr.md, each marked with:
#   "Never run this wait in the background and never end the turn while
#    waiting — under `claude -p` ending the turn ends the process and the
#    drain dies with no result."
#
# USAGE
#   wait-for-checks.sh <pr_url> --sha <sha> --bound <seconds> \
#       [--interval <s>] [--required-only | --review-check-pattern <glob>] \
#       [--all-checks [--ignore-checks <json array>]] \
#       [--names] [--named-required <json array>] [--call-max <s> [--continue | --restart]] \
#       [--running-bound <s>]
#
#   <pr_url>       the PR being waited on (any bare positional argument).
#   --sha <sha>    the commit the caller is waiting for. A rollup reported
#                  for a DIFFERENT sha is NEVER treated as settled — this was
#                  implicit in the prior pseudocode (see §"Termination-only
#                  severity floor"'s `headRefOid` guard) and is now explicit
#                  and load-bearing for BOTH call-site shapes (§U2.5's scoped
#                  wait and the confirming pass).
#   --bound <s>    hard wall-clock ceiling on the wait, in seconds.
#   --running-bound <s>
#                  OPT-IN (drain-slow-ci). A second, longer ceiling, counted from
#                  the same start as --bound, that applies ONLY while CI at the
#                  sha is still moving: when --bound is reached and ANY check in
#                  the WHOLE rollup at the sha (scope or not, bar --ignore-checks
#                  names) is queued or running (status QUEUED / IN_PROGRESS /
#                  WAITING / PENDING / REQUESTED, or a status context in state
#                  PENDING / EXPECTED), the wait goes on until the checks settle,
#                  nothing runs any more, or this ceiling — whichever is first.
#                  Whole rollup, not the scope: an aggregate required check
#                  (`ci` that `needs:` the suites) does not EXIST in the rollup
#                  until the suites finish, so only the suites show the CI is
#                  still running (run automate-2026-12-17-202218: three lanes
#                  parked check_pending at the 1800 s bound while `ci` was queued
#                  or its suites ran; each went green minutes later). A required
#                  check that never starts, with nothing else running, still ends
#                  the wait at --bound. A value <= --bound changes nothing. Under
#                  --call-max the extended total is the persisted deadline minus
#                  --bound plus this value, so every call must pass the same pair.
#                  A non-numeric value ⇒ `pending=bad_usage`. WITHOUT the flag the
#                  output is byte-unchanged.
#   --interval <s> poll interval, in seconds (default 15, matching
#                  review-heal/SKILL.md's documented poll_interval).
#   --required-only
#                  scope = required checks ONLY — it never waits on review-producing
#                  checks (the confirming pass uses --all-checks instead,
#                  per §"Termination-only severity floor").
#   --review-check-pattern <glob>[,<glob>...]
#                  scope = required checks (always) UNION checks whose name
#                  matches any of these comma-separated globs (used by
#                  §U2.5's scoped wait). Default when NEITHER flag is passed:
#                  `*review*,claude*` (skills/review-heal/SKILL.md's own
#                  documented default).
#   --all-checks   OPT-IN. Widens the scope to the WHOLE rollup: every check
#                  at the sha (plus the required contexts — an absent one is
#                  pending), minus the --ignore-checks names (a DISCOVERED
#                  required context — protection, rulesets, --named-required
#                  — is never ignored; under the paid-plan refusal the
#                  rollup-derived required set drops the ignored names, as
#                  the merge gate does). A non-required check is judged
#                  by checks-rollup.sh's `checks_rollup_judge` (the one state
#                  table): still running ⇒ not settled, red ⇒ red. `required=`
#                  then reports that WHOLE scope's verdict: green only when
#                  every non-ignored check is green, `red` when any is red. A
#                  non-required pending check is named in `pending=` too, and
#                  --names covers the whole scope. With no
#                  --review-check-pattern the review-producing scope is empty
#                  (the whole rollup is already the scope); with one, those
#                  checks are still waited on to post, ignored or not.
#                  --all-checks with --required-only is a usage error: exit 2
#                  (the one non-zero exit), one `ELAPSED … pending=bad_usage`
#                  line. A judgement this script cannot compute (the library
#                  missing, an unreadable judgement) reads `required=unknown`.
#                  WITHOUT the flag the output line is byte-unchanged.
#   --ignore-checks <json array>
#                  the owner's `ignore_checks` names (the caller reads them
#                  with checks-rollup.sh `checks_rollup_ignore_list`), taken
#                  only under --all-checks. A value that is not a JSON array
#                  of strings is ignored (logged): nothing is ignored.
#   --names        OPT-IN (automate-followups/31). Appends two trailing fields
#                  to the ONE output line, covering the SAME scoped set
#                  (required ∪ review-producing, or required only):
#                    pending_names=<comma-list|none>  every scoped check not
#                      yet completed — required checks INCLUDED (today's
#                      `pending=` lists review-pattern checks only), and a
#                      required context absent from the rollup counts as
#                      pending; `sha_mismatch` when the rollup's sha differs.
#                    red_names=<name@run_id,...|none>  every scoped check
#                      completed non-success/non-neutral/non-skipped; run_id
#                      parsed from `detailsUrl` with the `/actions/runs/(N)/`
#                      regex skills/review-heal/SKILL.md §U4 uses, `-` absent.
#                  WITHOUT the flag the output line is byte-unchanged. Names are
#                  free text (may hold spaces): consumers read this line ONLY
#                  through wait-for-checks-line.sh (`wfc_line_parse`), never by
#                  word splitting — `automate-helpers.sh escalation-cause` and
#                  drain-subfloor-decision.sh `decide`. A change to this
#                  output grammar changes that reader in the same commit.
#   --named-required <json array>
#                  OPT-IN. A named required set (review-heal-next-step.sh passes
#                  it only under its `required_mode named`). It stands in for
#                  the required contexts ONLY where this script's own protection
#                  read yields no list: GitHub's paid-plan refusal, an unreadable
#                  read (every `required=unknown` cause bar the one below), and a verified 404 with
#                  no ruleset check. A readable read — a 200 (even an empty list,
#                  a reviews-only protection) or a 404 + ruleset list — always
#                  wins. A named check absent from the rollup is pending, as any
#                  required context. A readable classic read whose ruleset read
#                  failed is a protection, not "no list": it stays
#                  required=unknown. A value that is not a non-empty array of
#                  check names (required-checks-named.sh, the drain's own rule)
#                  is ignored (logged). WITHOUT the flag the output is
#                  byte-unchanged.
#   --call-max <s> OPT-IN RESUMABLE MODE (implementation-quality/02 T03). A
#                  per-CALL ceiling (positive integer, clamped to 570; a poll
#                  sleep is shortened to end at it; --bound and --call-max may
#                  be zero-padded and read as decimal) so no
#                  single foreground call outlives the host's 600 s foreground
#                  cap, while --bound stays the TOTAL budget across calls. The
#                  total is a persisted absolute deadline (epoch seconds,
#                  `date +%s`) in ${CHECK_WAIT_DIR:-.supervisor/check-wait}/
#                  <key-hash>.json, key = (pr_url, --sha, scope), hashed like
#                  drain-rounds.sh's pr_hash. A call WITHOUT --continue starts a
#                  fresh deadline (now + --bound) — UNLESS an unexpired deadline
#                  for the same key is already persisted: then it KEEPS that
#                  deadline and warns on stderr (a caller that drops --continue
#                  mid-loop must never earn a fresh total; fail-CLOSED toward
#                  the bound). --restart deliberately replaces an unexpired
#                  deadline; an expired or unreadable one is always replaced. A
#                  call WITH --continue reads the deadline and NEVER rewrites it
#                  (--restart is ignored there) — missing/garbage state there is
#                  fail-CLOSED: `ELAPSED … pending=unreadable_deadline`, never a
#                  fresh budget. A different --sha is a different key. The state
#                  file is removed on SETTLED/ELAPSED. A non-numeric --call-max
#                  or --bound in this mode ⇒ `pending=bad_usage`.
#                  WITHOUT --call-max: output byte-unchanged, no state written,
#                  CONTINUE never printed.
#
# CONTRACT
#   - Foreground and BLOCKING. This script NEVER backgrounds itself — that is
#     the entire point (see "WHY THIS EXISTS" above).
#   - Bash 3.2 / BSD-safe: NO `timeout` binary dependency (per this repo's
#     documented macOS/BSD portability convention — `timeout` may be absent).
#     The bound is tracked via the bash builtin `$SECONDS` (reset to 0 at
#     script start), never a `date`-diff or a subprocess timer. Exception:
#     under --call-max the per-call ceiling uses `$SECONDS` and the TOTAL
#     bound is the persisted `date +%s` deadline (it must survive calls).
#   - ALWAYS exits 0 — mirrors dispatch-pr-review.sh / send-webhook.sh's
#     fire-and-forget convention. A malformed invocation or an unreadable `gh`
#     read degrades to an ELAPSED-shaped line, never a non-zero exit the
#     caller would have to special-case. The one exception: --all-checks
#     with --required-only exits 2 (still printing the bad_usage line).
#   - Prints EXACTLY ONE final line to stdout:
#       SETTLED sha=<sha> required=<green|red|unknown> review_producing=<settled|elapsed>
#       ELAPSED sha=<sha> required=<green|red|pending|unknown> review_producing=<settled|elapsed> pending=<comma-list|none>
#       CONTINUE sha=<sha> remaining=<s> pending=<comma-list|none>   (--call-max only)
#     CONTINUE is NOT a result: the per-call ceiling was reached with total
#     budget left — the caller calls again at once, same --sha, with
#     --continue, as a new foreground call, and never ends its turn on it.
#     The caller (the model, per the skill prose) is responsible for turning
#     this line into a READY/ESCALATED decision — this script only reports
#     scoped-settlement fact, it never decides drain readiness itself.
#     `required=unknown` means the branch-protection read that would name the
#     required contexts FAILED for a reason other than a verified "genuinely
#     unprotected" 404 or GitHub's paid-plan refusal (other 403/5xx/network/
#     garbage), or the ruleset read (required-checks-rulesets.sh — rulesets'
#     required checks are unioned with classic protection's) failed — per skills/review-heal/SKILL.md §U2's fail-CLOSED rule, the
#     caller MUST treat `unknown` exactly like an unresolved/in-flight check,
#     never like `green`.
#     The paid-plan refusal (protection-paid-plan.sh) means the repo cannot have
#     a required list, so every check in the rollup except NEUTRAL/SKIPPED is
#     treated as required: `required=` then reads the repo's real CI, under
#     --required-only too. With no list to compare against, a check not queued
#     yet is invisible, so nothing settles before a grace (WFC_NO_LIST_GRACE,
#     default 60 s, at most half of --bound). A check that first appears after
#     the grace is still missed.
#
# GH STUB SEAM (tests)
#   The `gh` binary is invoked via "${GH:-gh}" throughout — a test exports
#   GH=/path/to/stub-gh to script a deterministic sequence of rollup
#   responses across polls without any network call. See
#   test-wait-for-checks.sh.

set -u
# Intentionally NO `set -e` / pipefail — every gh/jq read is individually
# guarded so a single unreadable poll degrades gracefully instead of
# aborting the whole bounded wait.

log() { printf 'wait-for-checks: %s\n' "$1" >&2; }

GH_BIN="${GH:-gh}"
JQ_BIN="${JQ:-jq}"
WFC_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" 2>/dev/null && pwd)"
# A missing library reads the refusal as any other 403: required=unknown, fail CLOSED.
. "$WFC_DIR/protection-paid-plan.sh" 2>/dev/null || protection_paid_plan_refusal() { return 1; }
# Rulesets are a second protection store (issue #874). A missing library reads every ruleset as
# unreadable: required=unknown, fail CLOSED.
. "$WFC_DIR/required-checks-rulesets.sh" 2>/dev/null \
  || rulesets_required_read() { RSR_STATE=unreadable; RSR_CONTEXTS='[]'; RSR_REVIEWS=0; RSR_ERR=missing; }
# The named required set's validation, shared with the drain (--named-required). A missing library refuses
# every named set: the output with no flag.
. "$WFC_DIR/required-checks-named.sh" 2>/dev/null || named_required_valid() { return 1; }
# The whole-rollup judgement (--all-checks), shared with the drain and the merge gate. A missing library reads
# every judgement as unreadable: required=unknown, fail CLOSED.
. "$WFC_DIR/checks-rollup.sh" 2>/dev/null \
  || checks_rollup_judge() { printf '{"verdict":"unreadable","red":[],"pending":[],"ignored":[],"judged":[]}\n'; return 3; }

# ---- Parse args --------------------------------------------------------------
PR_URL=""
SHA=""
BOUND=""
INTERVAL="15"
REQUIRED_ONLY=0
REVIEW_PATTERN=""
HAVE_PATTERN=0
NAMES=0
CALL_MAX=""
CONTINUE=0
RESTART=0
NAMED_REQ=""
HAVE_NAMED=0
ALL_CHECKS=0
IGNORE_JSON="[]"
HAVE_IGNORE=0
RUNNING_BOUND=""

while [ $# -gt 0 ]; do
  case "$1" in
    --sha)
      SHA="${2:-}"; shift; [ $# -gt 0 ] && shift ;;
    --sha=*)
      SHA="${1#--sha=}"; shift ;;
    --bound)
      BOUND="${2:-}"; shift; [ $# -gt 0 ] && shift ;;
    --bound=*)
      BOUND="${1#--bound=}"; shift ;;
    --interval)
      INTERVAL="${2:-}"; shift; [ $# -gt 0 ] && shift ;;
    --interval=*)
      INTERVAL="${1#--interval=}"; shift ;;
    --required-only)
      REQUIRED_ONLY=1; shift ;;
    --all-checks)
      ALL_CHECKS=1; shift ;;
    --ignore-checks)
      IGNORE_JSON="${2:-}"; HAVE_IGNORE=1; shift; [ $# -gt 0 ] && shift ;;
    --ignore-checks=*)
      IGNORE_JSON="${1#--ignore-checks=}"; HAVE_IGNORE=1; shift ;;
    --names)
      NAMES=1; shift ;;
    --named-required)
      NAMED_REQ="${2:-}"; HAVE_NAMED=1; shift; [ $# -gt 0 ] && shift ;;
    --named-required=*)
      NAMED_REQ="${1#--named-required=}"; HAVE_NAMED=1; shift ;;
    --call-max)
      CALL_MAX="${2:-}"; shift; [ $# -gt 0 ] && shift ;;
    --call-max=*)
      CALL_MAX="${1#--call-max=}"; shift ;;
    --continue)
      CONTINUE=1; shift ;;
    --running-bound)
      RUNNING_BOUND="${2:-}"; shift; [ $# -gt 0 ] && shift ;;
    --running-bound=*)
      RUNNING_BOUND="${1#--running-bound=}"; shift ;;
    --restart)
      RESTART=1; shift ;;
    --review-check-pattern)
      REVIEW_PATTERN="${2:-}"; HAVE_PATTERN=1; shift; [ $# -gt 0 ] && shift ;;
    --review-check-pattern=*)
      REVIEW_PATTERN="${1#--review-check-pattern=}"; HAVE_PATTERN=1; shift ;;
    --*)
      # Unknown flag — ignore (forward compat, mirrors dispatch-pr-review.sh).
      shift ;;
    *)
      [ -z "$PR_URL" ] && PR_URL="$1"
      shift ;;
  esac
done

# --all-checks widens the scope; --required-only narrows it: both at once is a contradiction, never guessed.
if [ "$ALL_CHECKS" -eq 1 ] && [ "$REQUIRED_ONLY" -eq 1 ]; then
  log "--all-checks and --required-only are mutually exclusive"
  printf 'ELAPSED sha=%s required=pending review_producing=elapsed pending=bad_usage\n' "${SHA:-unknown}"
  exit 2
fi
# --ignore-checks is taken under --all-checks only, and only as a JSON array of strings (else nothing is ignored).
if [ "$HAVE_IGNORE" -eq 1 ]; then
  if [ "$ALL_CHECKS" -eq 0 ]; then
    log "--ignore-checks is taken with --all-checks only — ignored"
    IGNORE_JSON="[]"
  elif ! printf '%s' "$IGNORE_JSON" | "${JQ:-jq}" -e 'type == "array" and all(.[]; type == "string")' >/dev/null 2>&1; then
    log "--ignore-checks is not a JSON array of check names — nothing ignored"
    IGNORE_JSON="[]"
  fi
fi

# Default scope (§U2.5): required ∪ *review*/claude* when neither
# --required-only nor --review-check-pattern was passed (nor --all-checks: the whole rollup is its scope).
if [ "$REQUIRED_ONLY" -eq 0 ] && [ "$HAVE_PATTERN" -eq 0 ] && [ "$ALL_CHECKS" -eq 0 ]; then
  REVIEW_PATTERN='*review*,claude*'
  HAVE_PATTERN=1
fi

if [ -z "$PR_URL" ] || [ -z "$SHA" ] || [ -z "$BOUND" ]; then
  log "usage: wait-for-checks.sh <pr_url> --sha <sha> --bound <seconds> [--interval <s>] [--required-only | --review-check-pattern <glob>]"
  printf 'ELAPSED sha=%s required=pending review_producing=elapsed pending=bad_usage\n' "${SHA:-unknown}"
  exit 0
fi
# Zero-padded numbers are decimal: `$((… + BOUND))` read `08` as a bad octal literal, and the error
# aborted the deadline block, so the run silently fell back to the non-resumable path.
case "$BOUND" in *[!0-9]*) ;; *) BOUND=$((10#$BOUND)) ;; esac   # BOUNDDEC
# --running-bound: a decimal integer, else bad usage (never a silent unbounded wait); <= --bound is no extension.
if [ -n "$RUNNING_BOUND" ]; then
  case "$RUNNING_BOUND$BOUND" in
    *[!0-9]*)
      log "--running-bound and --bound must be non-negative integers"
      printf 'ELAPSED sha=%s required=pending review_producing=elapsed pending=bad_usage\n' "$SHA"
      exit 0 ;;
  esac
  RUNNING_BOUND=$((10#$RUNNING_BOUND))
  [ "$RUNNING_BOUND" -gt "$BOUND" ] || RUNNING_BOUND=""
fi

if ! command -v "$JQ_BIN" >/dev/null 2>&1; then
  log "jq not found — cannot parse gh output"
  printf 'ELAPSED sha=%s required=pending review_producing=elapsed pending=no_jq\n' "$SHA"
  exit 0
fi

# ---- Resumable mode (--call-max): validate, then resolve the TOTAL deadline.
# Everything here is skipped without --call-max (byte-unchanged default path).
DEADLINE=""
STATE_FILE=""
if [ -n "$CALL_MAX" ]; then
  case "$CALL_MAX" in ''|*[!0-9]*) CALL_MAX="bad" ;; esac
  case "$BOUND" in ''|*[!0-9]*) CALL_MAX="bad" ;; esac
  if [ "$CALL_MAX" = "bad" ] || [ "$CALL_MAX" -lt 1 ] 2>/dev/null; then
    log "--call-max and --bound must be non-negative integers (call-max >= 1)"
    printf 'ELAPSED sha=%s required=pending review_producing=elapsed pending=bad_usage\n' "$SHA"
    exit 0
  fi
  CALL_MAX=$((10#$CALL_MAX))   # decimal, like BOUND: the ceiling arithmetic below must not read 08 as octal
  [ "$CALL_MAX" -gt 570 ] && CALL_MAX=570   # stay under the host's 600 s foreground cap
  _scope="required"
  [ "$REQUIRED_ONLY" -eq 0 ] && _scope="review:$REVIEW_PATTERN"
  # a different scope is a different wait: never resume a narrower wait's deadline (and the reverse)
  [ "$ALL_CHECKS" -eq 1 ] && _scope="all:$REVIEW_PATTERN|ignore:$IGNORE_JSON"
  _key="$PR_URL|$SHA|$_scope"
  _h=""
  if command -v shasum >/dev/null 2>&1; then
    _h="$(printf '%s' "$_key" | shasum 2>/dev/null | cut -d' ' -f1 || true)"
  elif command -v sha1sum >/dev/null 2>&1; then
    _h="$(printf '%s' "$_key" | sha1sum 2>/dev/null | cut -d' ' -f1 || true)"
  elif command -v cksum >/dev/null 2>&1; then
    _h="$(printf '%s' "$_key" | cksum 2>/dev/null | cut -d' ' -f1 || true)"
  fi
  [ -n "$_h" ] || _h="$(printf '%s' "$_key" | tr -c 'A-Za-z0-9' '-')"
  _dir="${CHECK_WAIT_DIR:-.supervisor/check-wait}"
  STATE_FILE="$_dir/$_h.json"
  _now="$(date +%s)"
  if [ "$CONTINUE" -eq 1 ]; then
    # Continuation: read the persisted deadline, NEVER rewrite it. Missing or
    # garbage state is fail-CLOSED — never a fresh (unbounded) budget.
    DEADLINE="$("$JQ_BIN" -r '.deadline | select(type == "number" and . == floor) | tostring' "$STATE_FILE" 2>/dev/null || true)"
    case "$DEADLINE" in
      ''|*[!0-9]*)
        log "no readable deadline for this (pr, sha, scope) — refusing a fresh budget"
        printf 'ELAPSED sha=%s required=pending review_producing=elapsed pending=unreadable_deadline\n' "$SHA"
        exit 0 ;;
    esac
  else
    # A first call. An UNEXPIRED deadline already persisted for this key means
    # a resumable wait is in flight (most likely the caller dropped --continue):
    # keep it — a fresh total would make the wait unbounded. Only --restart
    # replaces it; an expired or unreadable one is replaced as before.
    _kept=""
    if [ "$RESTART" -eq 0 ]; then
      _kept="$("$JQ_BIN" -r '.deadline | select(type == "number" and . == floor) | tostring' "$STATE_FILE" 2>/dev/null || true)"
      case "$_kept" in ''|*[!0-9]*) _kept="" ;; esac
      # an expired base deadline whose --running-bound extension is still open stays in flight too
      [ -n "$_kept" ] && [ "$_kept" -le "$_now" ] \
        && { [ -z "$RUNNING_BOUND" ] || [ $((_kept - BOUND + RUNNING_BOUND)) -le "$_now" ]; } && _kept=""
    fi
    if [ -n "$_kept" ]; then
      DEADLINE="$_kept"
      log "an unexpired deadline for this (pr, sha, scope) is in flight — keeping it ($((DEADLINE - _now)) s left); pass --continue to resume, --restart to replace it"
    else
      DEADLINE=$((_now + BOUND))
      mkdir -p "$_dir" 2>/dev/null || true
      # jq -n --arg, never printf: --sha and the review pattern are free text, and a quote or
      # backslash in either made the file unreadable — every --continue then failed closed and the
      # TOTAL budget shrank to a single call.
      "$JQ_BIN" -nc --argjson d "$DEADLINE" --arg sha "$SHA" --arg scope "$_scope" \
          '{deadline: $d, sha: $sha, scope: $scope}' > "$STATE_FILE" 2>/dev/null \
        || log "could not persist the deadline to $STATE_FILE (a --continue call will fail closed)"
    fi
  fi
fi

# ---- owner/repo from the PR URL ----------------------------------------------
OWNER=""
REPO=""
case "$PR_URL" in
  *github.com/*/*/pull/*)
    _rest="${PR_URL#*github.com/}"
    _ownerrepo="${_rest%%/pull/*}"
    OWNER="${_ownerrepo%%/*}"
    REPO="${_ownerrepo#*/}"
    ;;
esac

# review_pattern_match <name> <comma-separated-globs> — bash-native glob
# matching (no jq/regex glob-translation reinvented). Returns 0 on any match.
#
# `set -f` (noglob) is LOAD-BEARING around the `set --` word-split below: an
# unquoted `set -- $patterns` is ALSO subject to pathname expansion, so a
# pattern like `*review*` would silently glob-expand against whatever the
# CURRENT WORKING DIRECTORY happens to contain (e.g. run from
# loomwright/scripts/ itself, `*review*` matches real files like
# `dispatch-pr-review.sh`) INSTEAD of staying the literal glob string this
# function means to match check NAMES against. Without `set -f` this breaks
# silently and non-deterministically depending on the caller's cwd — caught
# by a full-suite run where the caller `cd`'d into loomwright/scripts/ first.
review_pattern_match() {
  local name="$1" patterns="$2" p oldIFS
  [ -n "$patterns" ] || return 1
  oldIFS="$IFS"
  IFS=','
  set -f
  set -- $patterns
  set +f
  IFS="$oldIFS"
  for p in "$@"; do
    case "$name" in
      $p) return 0 ;;
    esac
  done
  return 1
}

# ---- Required-check discovery (§U2, fail-CLOSED — PR #251 review finding 2)
# A protection read that fails MUST be distinguished from a branch that is
# genuinely unprotected: only a real 404 ("Branch not protected") is a
# VERIFIED empty required set. Any other failure (403/5xx/network/garbage —
# a realistic case for a PR-review bot token lacking admin-level branch-read
# access) sets protection_unknown=1, which forces the `required=` field to
# `unknown` in this script's own output below — never a vacuous `green` — so
# the caller can apply §U2's existing fail-CLOSED rule ("required-check
# metadata unavailable ⇒ MUST NOT claim READY ⇒ ESCALATED") off THIS script's
# line alone, without depending on a later re-scan to catch the gap.
required_contexts_json="[]"
protection_unknown=0
no_required_list=0   # 1 = GitHub's paid-plan refusal: every non-neutral rollup check counts as required
verified_none=0      # 1 = a verified 404 with no ruleset check: no list exists (the named set may stand in)
classic_readable=0   # 1 = the classic read answered 200: a protection exists, a named set never replaces its list
if [ -n "$OWNER" ] && [ -n "$REPO" ]; then
  _base="$("$GH_BIN" pr view "$PR_URL" --json baseRefName 2>/dev/null || true)"
  BASE_REF="$(printf '%s' "$_base" | "$JQ_BIN" -r '.baseRefName // empty' 2>/dev/null || true)"
  # The PR's own baseRefName stays first; resolve-base-branch.sh (the current
  # repo's configured / origin/HEAD base) is only the fallback. With neither
  # the base is UNKNOWN: protection is not read at all (a 404 for an empty
  # branch would pass for "verified unprotected"), so required= reads
  # `unknown` below — never a guessed `main`.
  [ -n "$BASE_REF" ] || BASE_REF="$(bash "$WFC_DIR/resolve-base-branch.sh" </dev/null 2>/dev/null || true)"
  # Single call, stdout+stderr merged: on success stdout is the JSON body; on
  # failure gh writes its error (including "HTTP 404"/"Branch not protected"
  # for a genuinely unprotected branch) to stderr and stdout is empty, so the
  # merged capture carries whichever one actually happened.
  _prot=""; _prot_rc=1
  if [ -n "$BASE_REF" ]; then
    _prot="$("$GH_BIN" api "repos/$OWNER/$REPO/branches/$BASE_REF/protection" 2>&1)"
    _prot_rc=$?
  fi
  if [ -z "$BASE_REF" ]; then
    log "base branch unresolved (no PR baseRefName, and resolve-base-branch.sh named none) — required checks unknown"
    protection_unknown=1
    required_contexts_json="[]"
  elif [ "$_prot_rc" -eq 0 ] && printf '%s' "$_prot" | "$JQ_BIN" -e . >/dev/null 2>&1; then
    required_contexts_json="$(printf '%s' "$_prot" | "$JQ_BIN" -c '
      ((.required_status_checks.contexts // []) + ((.required_status_checks.checks // []) | map(.context))) | unique
    ' 2>/dev/null || echo '[]')"
    [ -n "$required_contexts_json" ] || required_contexts_json="[]"
    classic_readable=1
    # Classic protection and rulesets can both apply to one branch: the union is required.
    rulesets_required_read "$GH_BIN" "$JQ_BIN" "$OWNER" "$REPO" "$BASE_REF"
    if [ "$RSR_STATE" = unreadable ]; then
      log "ruleset read failed for $BASE_REF — required checks unknown"
      protection_unknown=1
    else
      required_contexts_json="$(printf '%s' "$required_contexts_json" | "$JQ_BIN" -c --argjson r "$RSR_CONTEXTS" '(. + $r) | unique' 2>/dev/null || echo "$required_contexts_json")"
    fi
  elif [ "$_prot_rc" -ne 0 ] && protection_paid_plan_refusal "$_prot"; then
    no_required_list=1
  else
    case "$_prot" in
      *"Branch not protected"*|*"HTTP 404"*)
        # No classic protection — the branch may still be protected by a ruleset (issue #874).
        rulesets_required_read "$GH_BIN" "$JQ_BIN" "$OWNER" "$REPO" "$BASE_REF"
        case "$RSR_STATE" in
          list) required_contexts_json="$RSR_CONTEXTS" ;;
          none) required_contexts_json="[]"     # verified: no classic protection, no ruleset check
                verified_none=1 ;;
          *)    log "ruleset read failed for $BASE_REF — required checks unknown"
                protection_unknown=1
                required_contexts_json="[]" ;;  # unreadable — NOT verified empty
        esac ;;
      *)
        protection_unknown=1
        required_contexts_json="[]" ;;  # unreadable — NOT verified empty
    esac
  fi
fi

# The caller's named required set stands in ONLY where the read above yields no list (the paid-plan refusal,
# every unreadable arm, the verified 404 with no ruleset check); a readable read always wins over it — a readable
# classic read included when only the ruleset read failed (that stays required=unknown, never the named set).
if [ "$HAVE_NAMED" -eq 1 ]; then
  _named="$(printf '%s' "$NAMED_REQ" | named_required_valid "$JQ_BIN" | "$JQ_BIN" -c unique 2>/dev/null || true)"
  if [ -z "$_named" ]; then
    log "--named-required is not a non-empty JSON array of check names — ignored"
  elif [ "$classic_readable" -eq 0 ] \
       && { [ "$no_required_list" -eq 1 ] || [ "$protection_unknown" -eq 1 ] || [ "$verified_none" -eq 1 ]; }; then
    required_contexts_json="$_named"; no_required_list=0; protection_unknown=0
  fi
fi

# compute_names — (--names only) fill names_pending / names_red over the
# scoped set: required contexts (by exact name) ∪ review-pattern matches
# (unless --required-only). A required context ABSENT from the rollup is
# pending (not yet materialized for this sha — never read as green).
names_pending=""
names_red=""
compute_names() {
  local _n _st _sta _con _url _req _ig _up_st _up_sta _up_con _rid _in _nrows _missing _g
  names_pending=""
  names_red=""
  _nrows="$(printf '%s' "$rollup" | "$JQ_BIN" -r --argjson req "$required_contexts_json" --argjson ig "$IGNORE_JSON" '
    .[] | (.name // .context // "") as $n
    | [ $n, (.status // ""), (.state // ""), (.conclusion // ""),
        (.detailsUrl // .targetUrl // ""),
        (if ($req | index($n)) != null then "1" else "0" end),
        (if ($ig | index($n)) != null then "1" else "0" end) ] | join("\u001f")
  ' 2>/dev/null || true)"
  # \x1f, not a tab: IFS whitespace (tab) would COLLAPSE empty fields and shift columns.
  while IFS=$'\x1f' read -r _n _st _sta _con _url _req _ig; do
    [ -n "$_n" ] || continue
    _in=0
    [ "$_req" = "1" ] && _in=1
    if [ "$_in" -eq 0 ] && [ "$REQUIRED_ONLY" -eq 0 ] && review_pattern_match "$_n" "$REVIEW_PATTERN"; then
      _in=1
    fi
    # --all-checks: every rollup check is in scope, bar an ignored one (a required context is never ignored)
    if [ "$_in" -eq 0 ] && [ "$ALL_CHECKS" -eq 1 ] && [ "$_ig" != "1" ]; then
      _in=1
    fi
    [ "$_in" -eq 1 ] || continue
    _up_st="$(printf '%s' "$_st" | tr '[:lower:]' '[:upper:]')"
    _up_sta="$(printf '%s' "$_sta" | tr '[:lower:]' '[:upper:]')"
    _up_con="$(printf '%s' "$_con" | tr '[:lower:]' '[:upper:]')"
    # (--all-checks adds checks-rollup.sh's wider pending rule — any status but COMPLETED, an EXPECTED state —
    # so these names agree with the verdict that judge gives)
    if [ "$_up_st" = "QUEUED" ] || [ "$_up_st" = "IN_PROGRESS" ] || [ "$_up_sta" = "PENDING" ] \
       || { [ -z "$_up_st$_up_sta$_up_con" ]; } \
       || { [ "$ALL_CHECKS" -eq 1 ] && { [ "$_up_sta" = "EXPECTED" ] || { [ -n "$_up_st" ] && [ "$_up_st" != "COMPLETED" ]; }; }; }; then
      names_pending="${names_pending:+$names_pending,}$_n"
      continue
    fi
    # green only when EACH field is exactly a green value (or empty) and one is
    # set — never a prefix of the concatenation (`SUCCESS`+`FAILURE` is red)
    case "$_up_con" in ''|SUCCESS|NEUTRAL|SKIPPED) _g=1 ;; *) _g=0 ;; esac
    case "$_up_sta" in ''|SUCCESS) ;; *) _g=0 ;; esac
    [ -n "$_up_con$_up_sta" ] || _g=0
    if [ "$_g" -eq 0 ]; then
        _rid="$(printf '%s' "$_url" | sed -nE 's#.*/actions/runs/([0-9]+)/.*#\1#p')"
        [ -n "$_rid" ] || _rid="-"
        names_red="${names_red:+$names_red,}$_n@$_rid"
    fi
  done <<EOF_NROWS
$_nrows
EOF_NROWS
  # Required contexts absent from the rollup entirely => pending.
  _missing="$(printf '%s' "$rollup" | "$JQ_BIN" -r --argjson req "$required_contexts_json" '
    [ .[] | (.name // .context // "") ] as $have | $req[] as $r | select(($have | index($r)) == null) | $r
  ' 2>/dev/null || true)"
  while IFS= read -r _n; do
    [ -n "$_n" ] || continue
    names_pending="${names_pending:+$names_pending,}$_n"
  done <<EOF_NMISS
$_missing
EOF_NMISS
}

# names_suffix — the trailing ` pending_names=… red_names=…` fields, or ""
# when --names was not passed (default output byte-unchanged).
names_suffix() {
  [ "$NAMES" -eq 1 ] || return 0
  printf ' pending_names=%s red_names=%s' "${names_pending:-none}" "${names_red:-none}"
}

# ---- Bounded, foreground poll loop (§U2.5 + confirming-pass, mechanized) ----
SECONDS=0   # bash builtin wall-clock counter — reset here so $SECONDS is the
            # elapsed time since THIS script started, never a `date`-diff
            # (bash 3.2 / BSD safe; no `timeout` binary dependency).

# How long nothing settles when there is no required list: the rollup is the only record of which checks
# exist, and just after a push it can be empty or partial. Kept under the bound, so a repo with no CI settles
# rather than elapsing, and --bound 0 (a one-shot read) never waits.
NO_LIST_GRACE="${WFC_NO_LIST_GRACE:-60}"
case "$NO_LIST_GRACE" in ''|*[!0-9]*) NO_LIST_GRACE=60 ;; esac
NO_LIST_GRACE=$((10#$NO_LIST_GRACE))
case "$BOUND" in
  ''|*[!0-9]*) NO_LIST_GRACE=0 ;;
  *) [ "$NO_LIST_GRACE" -gt $((BOUND / 2)) ] && NO_LIST_GRACE=$((BOUND / 2)) ;;
esac
# $SECONDS restarts with each --continue call, so resumable mode takes off what earlier calls already spent.
if [ -n "$DEADLINE" ]; then
  NO_LIST_GRACE=$((NO_LIST_GRACE - ($(date +%s) - (DEADLINE - BOUND))))
fi

while :; do
  _view="$("$GH_BIN" pr view "$PR_URL" --json headRefOid,statusCheckRollup 2>/dev/null || true)"
  live_sha=""
  rollup='[]'
  if [ -n "$_view" ] && printf '%s' "$_view" | "$JQ_BIN" -e . >/dev/null 2>&1; then
    live_sha="$(printf '%s' "$_view" | "$JQ_BIN" -r '.headRefOid // empty' 2>/dev/null || true)"
    rollup="$(printf '%s' "$_view" | "$JQ_BIN" -c '.statusCheckRollup // []' 2>/dev/null || echo '[]')"
  fi

  required_settled=0
  required_green=1
  running_any=0       # --running-bound: some check at the sha is still queued or running
  rp_settled=1        # vacuously settled when not tracked (--required-only)
  pending_names=""
  all_unknown=0       # --all-checks: the whole-rollup judgement could not be computed ⇒ required=unknown (a red required check stays red)
  all_pending_names=""

  if [ "$live_sha" = "$SHA" ]; then
    # No required list can exist: this poll's rollup IS the required set. A DERIVED set never shields a check from
    # --ignore-checks (only a discovered list does, as at the merge gate): under --all-checks the ignored names drop
    # out of it (IGNORE_JSON is `[]` without --all-checks)
    if [ "$no_required_list" -eq 1 ]; then
      required_contexts_json="$(printf '%s' "$rollup" | "$JQ_BIN" -c --argjson ig "$IGNORE_JSON" '
        [ .[] | select(((.conclusion // "") | ascii_upcase) as $c | $c != "NEUTRAL" and $c != "SKIPPED")
          | (.name // .context // "") | select(. != "") | select(. as $n | $ig | index($n) | not) ] | unique
      ' 2>/dev/null || echo '[]')"
      [ -n "$required_contexts_json" ] || required_contexts_json="[]"
    fi
    # Required-check stats: total/materialized/in-flight/not-green, computed
    # in ONE jq pass. Materialization is checked SEPARATELY from in-flight —
    # a required context absent from the rollup entirely (not yet created for
    # this sha) is NOT-settled, never silently read as the prior commit's
    # green (the exact race skills/review-heal/SKILL.md's confirming pass
    # names: "an absent entry is indistinguishable from 'not yet queued'").
    _req_stats="$(printf '%s' "$rollup" | "$JQ_BIN" -r --argjson req "$required_contexts_json" '
      ($req | length) as $total
      | [ .[] | select( (( .name // .context // "" ) as $n | ($req | index($n))) != null ) ] as $rows
      | ($rows | length) as $materialized
      | ( [ $rows[] | select(
            (((.status // "") | ascii_upcase) as $st | ($st=="QUEUED" or $st=="IN_PROGRESS"))
            or (((.state // "") | ascii_upcase) == "PENDING")
          ) ] | length ) as $inflight
      | ( [ $rows[] | select(
            ( ((.conclusion // "") | ascii_upcase) as $c | ((.state // "") | ascii_upcase) as $s
              | ($c=="SUCCESS" or $c=="NEUTRAL" or $s=="SUCCESS") | not )
          ) ] | length ) as $notgreen
      | "\($total)\t\($materialized)\t\($inflight)\t\($notgreen)"
    ' 2>/dev/null || printf '0\t0\t0\t0')"
    IFS=$'\t' read -r _req_total _req_materialized _req_inflight _req_notgreen <<EOF_STATS
$_req_stats
EOF_STATS
    _req_total="${_req_total:-0}"; _req_materialized="${_req_materialized:-0}"
    _req_inflight="${_req_inflight:-0}"; _req_notgreen="${_req_notgreen:-0}"

    if [ "$_req_materialized" -ge "$_req_total" ] 2>/dev/null && [ "$_req_inflight" -eq 0 ] 2>/dev/null; then
      required_settled=1
    fi
    # --running-bound: is CI at this sha still moving? The WHOLE rollup bar the ignored names (see the header).
    if [ -n "$RUNNING_BOUND" ]; then
      running_any="$(printf '%s' "$rollup" | "$JQ_BIN" -r --argjson ig "$IGNORE_JSON" '
        [ .[] | select((.name // .context // "") as $n | $ig | index($n) | not)
          | select(
              (((.status // "") | ascii_upcase) | IN("QUEUED","IN_PROGRESS","WAITING","PENDING","REQUESTED"))
              or ((has("status") | not) and (((.state // "") | ascii_upcase) | IN("PENDING","EXPECTED")))) ]
        | if length > 0 then 1 else 0 end' 2>/dev/null || echo 0)"
      [ "$running_any" = 1 ] || running_any=0
    fi
    if [ "$no_required_list" -eq 1 ] && [ "$SECONDS" -lt "$NO_LIST_GRACE" ]; then
      required_settled=0
    fi
    if [ "$_req_notgreen" -gt 0 ] 2>/dev/null; then
      required_green=0
    fi

    # --all-checks: every NON-required check at the sha joins the verdict, judged by checks-rollup.sh (the required
    # contexts keep the stats above; they are the never-ignore set, so an exception never drops one). Still running
    # ⇒ not settled (named in pending=); red ⇒ required=red; an unreadable judgement ⇒ required=unknown, unless a required check is already red
    # (the required stats above are computed independently, so their red stands).
    if [ "$ALL_CHECKS" -eq 1 ]; then
      _all_j="$(checks_rollup_judge "$JQ_BIN" "$rollup" "$IGNORE_JSON" "$required_contexts_json")"
      _all_rc=$?
      if [ "$_all_rc" -eq 3 ]; then
        all_unknown=1
      else
        _all_nr="$(printf '%s' "$_all_j" | "$JQ_BIN" -r --argjson req "$required_contexts_json" '
          [(.pending // [])[] | select(. as $n | $req | index($n) | not)] as $p
          | [(.red // [])[] | .name | select(. as $n | $req | index($n) | not)] as $r
          | "\($p | length)\t\($r | length)\t\($p | join(","))"' 2>/dev/null || printf 'x\tx\t')"
        IFS=$'\t' read -r _all_np _all_nrd _all_pnames <<EOF_ALL
$_all_nr
EOF_ALL
        case "$_all_np$_all_nrd" in
          *[!0-9]*|'') all_unknown=1 ;;
          *)
            [ "$_all_np" -gt 0 ] && { required_settled=0; all_pending_names="$_all_pnames"; }
            [ "$_all_nrd" -gt 0 ] && required_green=0 ;;
        esac
      fi
    fi

    # Review-producing scope (§U2.5) — bash-native glob match over the FULL
    # rollup (union with required is harmless: a required check that also
    # matches the pattern is already covered by the required stats above).
    if [ "$REQUIRED_ONLY" -eq 0 ]; then
      rp_settled=1
      _rows_tsv="$(printf '%s' "$rollup" | "$JQ_BIN" -r '
        .[] | [ (.name // .context // ""), (.status // ""), (.state // "") ] | @tsv
      ' 2>/dev/null || true)"
      while IFS=$'\t' read -r _c_name _c_status _c_state; do
        [ -n "$_c_name" ] || continue
        review_pattern_match "$_c_name" "$REVIEW_PATTERN" || continue
        _up_status="$(printf '%s' "$_c_status" | tr '[:lower:]' '[:upper:]')"
        _up_state="$(printf '%s' "$_c_state" | tr '[:lower:]' '[:upper:]')"
        if [ "$_up_status" = "QUEUED" ] || [ "$_up_status" = "IN_PROGRESS" ] || [ "$_up_state" = "PENDING" ]; then
          rp_settled=0
          pending_names="${pending_names:+$pending_names,}$_c_name"
        fi
      done <<EOF_ROWS
$_rows_tsv
EOF_ROWS
    fi
    # --all-checks: the non-required checks still running join pending= (a name already listed is not repeated)
    if [ -n "$all_pending_names" ]; then
      _old_ifs="$IFS"; IFS=','; set -f   # noglob: a check name is never expanded against the cwd's files
      for _c_name in $all_pending_names; do
        case ",$pending_names," in *",$_c_name,"*) ;; *) pending_names="${pending_names:+$pending_names,}$_c_name" ;; esac
      done
      set +f; IFS="$_old_ifs"
    fi
    [ "$NAMES" -eq 1 ] && compute_names
  else
    # Unknown/mismatched sha — never settled. Surface it plainly.
    pending_names="sha_mismatch"
    names_pending="sha_mismatch"
    names_red=""
  fi

  if [ "$required_settled" -eq 1 ] && [ "$rp_settled" -eq 1 ]; then
    _req_field="red"
    [ "$required_green" -eq 1 ] && _req_field="green"
    [ "$protection_unknown" -eq 1 ] && _req_field="unknown"
    [ "$all_unknown" -eq 1 ] && [ "$required_green" -eq 1 ] && _req_field="unknown"   # a known red required check stays red
    [ -n "$STATE_FILE" ] && rm -f "$STATE_FILE" 2>/dev/null   # terminal ⇒ a later --continue fails closed
    printf 'SETTLED sha=%s required=%s review_producing=settled%s\n' "$SHA" "$_req_field" "$(names_suffix)"
    exit 0
  fi

  _elapsed=0
  _deadline_eff="$DEADLINE"
  if [ -n "$DEADLINE" ]; then
    [ "$(date +%s)" -ge "$DEADLINE" ] && _elapsed=1
  elif [ "$SECONDS" -ge "$BOUND" ] 2>/dev/null; then
    _elapsed=1
  fi
  # --running-bound: past --bound, CI still moving at the sha ⇒ keep waiting up to the longer ceiling
  if [ -n "$RUNNING_BOUND" ] && [ "$running_any" -eq 1 ]; then
    if [ -n "$DEADLINE" ]; then
      # only PAST the plain deadline: before it, the reported total (CONTINUE remaining=) is the plain bound's
      if [ "$_elapsed" -eq 1 ]; then
        _deadline_eff=$((DEADLINE - BOUND + RUNNING_BOUND))
        [ "$(date +%s)" -lt "$_deadline_eff" ] && _elapsed=0
      fi
    elif [ "$_elapsed" -eq 1 ] && [ "$SECONDS" -lt "$RUNNING_BOUND" ]; then
      _elapsed=0
    fi
    if [ "$_elapsed" -eq 0 ] && [ "${_ext_logged:-0}" -eq 0 ]; then
      if { [ -n "$DEADLINE" ] && [ "$(date +%s)" -ge "$DEADLINE" ]; } || { [ -z "$DEADLINE" ] && [ "$SECONDS" -ge "$BOUND" ]; }; then
        log "--bound ${BOUND}s reached with checks still queued or running at $SHA — waiting up to --running-bound ${RUNNING_BOUND}s"
        _ext_logged=1
      fi
    fi
  fi
  if [ "$_elapsed" -eq 1 ]; then
    _req_field="pending"
    if [ "$required_settled" -eq 1 ]; then
      _req_field="red"
      [ "$required_green" -eq 1 ] && _req_field="green"
    fi
    [ "$protection_unknown" -eq 1 ] && _req_field="unknown"
    [ "$all_unknown" -eq 1 ] && [ "$required_green" -eq 1 ] && _req_field="unknown"   # a known red required check stays red
    _rp_field="elapsed"
    [ "$rp_settled" -eq 1 ] && _rp_field="settled"
    [ -n "$pending_names" ] || pending_names="none"
    [ -n "$STATE_FILE" ] && rm -f "$STATE_FILE" 2>/dev/null
    printf 'ELAPSED sha=%s required=%s review_producing=%s pending=%s%s\n' "$SHA" "$_req_field" "$_rp_field" "$pending_names" "$(names_suffix)"
    exit 0
  fi

  # Resumable mode: per-call ceiling reached with total budget left ⇒ CONTINUE
  # (not a result — the caller calls again with --continue on the same sha).
  if [ -n "$DEADLINE" ] && [ "$SECONDS" -ge "$CALL_MAX" ]; then
    [ -n "$pending_names" ] || pending_names="none"
    printf 'CONTINUE sha=%s remaining=%s pending=%s%s\n' "$SHA" "$((_deadline_eff - $(date +%s)))" "$pending_names" "$(names_suffix)"
    exit 0
  fi

  # Resumable mode: the last sleep of a call ends AT the per-call ceiling, never up to one interval
  # past it. The next pass then prints CONTINUE (or a result), so the shortened INTERVAL is not reused.
  if [ -n "$DEADLINE" ]; then
    _left=$((CALL_MAX - SECONDS))
    case "$INTERVAL" in ''|*[!0-9]*) ;; *) [ "$((10#$INTERVAL))" -gt "$_left" ] && INTERVAL="$_left" ;; esac   # CEILCAP
  fi
  sleep "$INTERVAL" 2>/dev/null || sleep 1
done
